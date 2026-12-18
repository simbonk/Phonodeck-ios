import Foundation
import NaturalLanguage
import Observation

/// The story engine: builds the world, runs each turn, keeps the clock, remembers what
/// happened, and writes the report card. Ported from the web app's engine.js and following the
/// same flow (see How the Phonodeck Works): recall before each reply, a short Game Master plan, the reply, a
/// memory pass after it, and housekeeping (the showrunner's notes, a bible rewrite) every ten
/// turns. Only one model call runs at a time and every prompt is held to the context size the
/// fit check planned for, so the extra steps never raise peak memory.
@Observable
@MainActor
final class StoryEngine {
    private(set) var adventure: Adventure? {
        // The room grid follows the story: whenever the world changes, the map catches up.
        didSet {
            guard !syncingGrid, var a = adventure else { return }
            syncingGrid = true
            if a.syncGrid() { adventure = a }
            syncingGrid = false
        }
    }
    @ObservationIgnored private var syncingGrid = false
    private(set) var streaming = ""
    private(set) var stage = ""
    /// Set when the player writes something that sounds like they may want to hurt themselves:
    /// the story shows a support card with the crisis line. The story itself carries on.
    var showSupport = false
    /// The question the rebuild after a reply is asking right now ("" when it is not running),
    /// so the World panel can show it live.
    private(set) var rebuildStep = ""
    /// A room drawn before the reply that is being written (the opening, or an arrival): the
    /// rebuild after that reply tops it up once with what the reply named.
    private var roomDrawnBeforeReply: UUID?
    private(set) var busy = false
    /// True while a new world is being designed (until the opening scene's first words).
    private(set) var building = false
    /// The build screen's progress, following the architect as it writes.
    private(set) var forge: Forge?
    /// True while a saved story is being picked back up (the storyteller loading into memory):
    /// the story screen shows the thinking animation instead of the reply box until it is ready.
    private(set) var resuming = false
    /// When the storyteller started on the current reply (for the "thinking" timer).
    private(set) var thinkingSince: Date?
    /// What the player just sent, shown in the transcript at once while the turn waits for the
    /// Game Master's review and recall (it joins the transcript proper when the reply starts).
    private(set) var pendingInput: String?
    /// If a user turn is cancelled (Stop) or rolls back before producing a reply, its text is
    /// handed back here so `StoryView` restores it to the composer instead of losing a dictated line.
    private(set) var restoredInput: String?
    func consumeRestoredInput() -> String? {
        defer { restoredInput = nil }
        return restoredInput
    }
    var error: String?

    /// Names learned this turn, for the world check.
    private var namesThisTurn: [String] = []
    /// Set while a new story is built, once the model has read the opening hour off the player's
    /// own words: that hour is the one source of truth for the clock, so the opening reply's
    /// painting ("the desert night") does not move it.
    @ObservationIgnored private var clockFromPremise = false
    /// Every small question put to the model, in order, for the export: "[turn 2 · rebuild] Where are you now? → {...} (1.3s)".
    @ObservationIgnored private var questionLog: [String] = []
    @ObservationIgnored private var questionLogFor: UUID?
    private func noteQ(_ phase: String, _ label: String, _ raw: String, since t0: Date) {
        guard let a = adventure else { return }
        if questionLogFor != a.id { questionLog = []; questionLogFor = a.id }
        let ans = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        let secs = Date().timeIntervalSince(t0)
        trace("ASK " + phase, label.replacingOccurrences(of: "\n", with: " ") + "\n│        ◀ ANSWER: " + clip(ans.isEmpty ? "(no answer)" : ans, 600) + String(format: "  (%.1fs)", secs), seconds: secs)
        questionLog.append("[turn \(a.playerTurns) · " + phase + "] " + label + " → " + clip(ans.isEmpty ? "(no answer)" : ans, 180) + String(format: " (%.1fs)", Date().timeIntervalSince(t0)))
        if questionLog.count > 900 { questionLog.removeFirst(questionLog.count - 900) }
    }

    /// The full trace: everything the engine does, in the order it happens, with the time since
    /// the story started. Always kept: it is the Live log tab.
    @ObservationIgnored private var traceLog: [String] = []
    @ObservationIgnored private var traceFor: UUID?
    @ObservationIgnored private var traceStart = Date()
    @ObservationIgnored private var traceSystem = ""
    static var tracing: Bool { true }
    /// The phase the trace is in (LOOK, PLAN, STORY, REBUILD, ROOM BUILD…), when it began, and how
    /// many model questions it has asked, so each phase closes with its count and time.
    @ObservationIgnored private var tracePhase = ""
    @ObservationIgnored private var tracePhaseStart = Date()
    @ObservationIgnored private var tracePhaseAsks = 0
    @ObservationIgnored private var tracePhaseModelTime = 0.0
    /// How much of each room's change log is already in the trace.
    @ObservationIgnored private var traceMapSeen: [UUID: Int] = [:]
    private func traceReset(_ a: Adventure) {
        traceLog = []; traceFor = a.id; traceStart = Date(); traceSystem = ""
        tracePhase = ""; tracePhaseAsks = 0; tracePhaseModelTime = 0
        traceMapSeen = Dictionary(uniqueKeysWithValues: a.rooms.map { ($0.id, $0.log.count) })
    }
    /// One line of the live log, with the line its entry began on (which sets its colour).
    struct LogLine { let text: String; let head: String }

    /// The trace as it stands, line by line, for the live log screen. A prompt or answer that
    /// spans lines keeps its first line as `head`, so every line of it gets the same colour.
    func liveLog() -> [LogLine] {
        guard let a = adventure, traceFor == a.id else { return [LogLine(text: "(nothing logged yet: the log starts with the next step)", head: "")] }
        var out: [LogLine] = []
        for entry in traceLog {
            let parts = entry.components(separatedBy: "\n")
            let head = parts.first ?? ""
            for p in parts { out.append(LogLine(text: p, head: head)) }
        }
        if !tracePhase.isEmpty {
            let l = String(format: "└── %@ still open: %d model question%@ so far", tracePhase, tracePhaseAsks, tracePhaseAsks == 1 ? "" : "s")
            out.append(LogLine(text: l, head: l))
        }
        if !stage.isEmpty { out.append(LogLine(text: "… " + stage, head: "⚙")) }
        if !streaming.isEmpty {
            let h = "############ STORY (writing) ############"
            out.append(LogLine(text: "", head: ""))
            for p in [h] + streaming.components(separatedBy: "\n") { out.append(LogLine(text: p, head: h)) }
        }
        return out
    }

    /// Empties the log; it starts again from now, and the story carries on.
    func clearLog() {
        guard let a = adventure else { return }
        traceReset(a)
        questionLog = []; questionLogFor = a.id
        traceLog.append("(log cleared; it starts again here)")
    }

    private func stamp() -> String {
        let t = Date().timeIntervalSince(traceStart)
        return String(format: "[%02d:%04.1f]", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
    }
    private func closePhase() {
        guard !tracePhase.isEmpty else { return }
        let took = Date().timeIntervalSince(tracePhaseStart)
        traceLog.append(String(format: "└── end of %@: %d model question%@ (%.1fs of model time), %.1fs in all", tracePhase, tracePhaseAsks, tracePhaseAsks == 1 ? "" : "s", tracePhaseModelTime, took))
        traceLog.append("")
        tracePhase = ""
    }
    private func openPhase(_ p: String) {
        guard p != tracePhase else { return }
        closePhase()
        tracePhase = p; tracePhaseStart = Date(); tracePhaseAsks = 0; tracePhaseModelTime = 0
        traceLog.append("┌── " + p + " " + String(repeating: "─", count: max(4, 40 - p.count)))
    }
    /// One line of the trace. Kinds: "ASK <phase>" (a question to the model), "CODE" (worked out in
    /// code), "FILED" (saved to a card), "MAP" (placed or moved on the map), "SENT TO STORYTELLER",
    /// "TURN NOTE", "FLAGGED".
    private func trace(_ kind: String, _ text: String, seconds: Double? = nil) {
        guard Self.tracing, let a = adventure else { return }
        if traceFor != a.id { traceReset(a) }
        let phaseNames = ["turn": "LOOK", "plan": "PLAN", "rebuild": "REBUILD (after the reply, while you listen)", "room": "ROOM BUILD",
                          "cards": "CARDS", "place": "PLACE"]
        if kind.hasPrefix("ASK ") { openPhase(phaseNames[String(kind.dropFirst(4))] ?? String(kind.dropFirst(4)).uppercased()) }
        else if kind == "SENT TO STORYTELLER" || kind == "TURN NOTE" { openPhase("STORY") }
        // Map changes since the last line, wherever they came from.
        for r in a.rooms {
            let seen = traceMapSeen[r.id] ?? 0
            if r.log.count > seen {
                for l in r.log.dropFirst(seen) { traceLog.append(stamp() + " 📍 MAP (" + r.name + "): " + RoomMapView.logText(l)) }
                traceMapSeen[r.id] = r.log.count
            }
        }
        let marker: String
        switch kind {
        case _ where kind.hasPrefix("ASK "): marker = "🤖 MODEL ASKED"
        case "CODE": marker = "⚙️ CODE"
        case "FILED": marker = "💾 SAVED TO CARD"
        case "MAP": marker = "📍 MAP"
        case "SENT TO STORYTELLER": marker = "📝 PROMPT SENT TO THE STORYTELLER"
        case "TURN NOTE": marker = "ℹ️ NOTE"
        case "VOICE": marker = "🎙️ VOICES"
        case "FLAGGED": marker = "🚩 FLAGGED"
        default: marker = kind
        }
        if kind.hasPrefix("ASK ") {
            tracePhaseAsks += 1
            tracePhaseModelTime += seconds ?? 0
        }
        traceLog.append("│ " + stamp() + " " + marker + ": " + text)
        if traceLog.count > 4000 { traceLog.removeFirst(traceLog.count - 4000) }
    }
    /// A loud block in the trace, for what the player said and what the story said.
    private func traceBlock(_ title: String, _ text: String) {
        guard Self.tracing, let a = adventure else { return }
        if traceFor != a.id { traceReset(a) }
        closePhase()
        let bar = String(repeating: "#", count: 12)
        traceLog += ["", bar + " " + title + " " + bar, text, bar + String(repeating: "#", count: title.count + 2) + bar, ""]
    }

    /// What the player put down or gave away this turn: the rebuild doesn't put it back in their hands.
    private var putDownThisTurn: [String] = []
    private var handedOverThisTurn: [(item: String, recipient: String)] = []
    /// The look heard the player move within the room this turn ("I walk over to Dolores").
    private var walkedThisTurn = false
    /// People here whom the player's message shows leaving without the player. The player stays,
    /// and after the reply those people go off the map.
    private var leaversThisTurn: [String] = []
    /// Existing cast members from elsewhere whom the player's message brings into the room now
    /// ("Nadia, Tala and Oren all show up"): placed on the map before the reply.
    private var returnersThisTurn: [String] = []
    /// Offscreen cast members speaking over comms/radio on this turn (exempt from PresenceFilter
    /// and included in VoiceCast attribution while remaining physically in their other room).
    private(set) var commsSpeakersThisTurn: [String] = []
    /// Most recent GridCheck report (with gated LLM away-presence verification) for the completed turn.
    private(set) var lastGridReport: GridCheck.Report? = nil
    /// Away cast member explicitly hailed by the player over comms/radio on this turn.
    private var commsToThisTurn = ""
    /// True when this turn summoned an away officer over radio/comms to walk to the player's room.
    private var commsSummonedThisTurn = false
    /// Everyday item name parsed by the gated plausibility check (e.g. "bottle of water") to attach
    /// to an NPC's errand when they leave to fetch it.
    private var pendingFetchItemThisTurn = ""
    /// The player asked who is here (or about the room): everyone here is in the moment, and the
    /// reply names them all.
    private var roomAskedThisTurn = false
    /// What the player asked for back this turn ("Can I have that back?"), in their hands again.
    private var gotBackThisTurn = ""
    /// The place someone is in after the story shows them leaving the room ("Everyone now?").
    static let goneOut = "gone out of the room"
    /// Authoritative AI decision for whether this turn stays in the current scene, returns to a
    /// previously visited room, or moves into a brand-new place (plus who comes along & closeness).
    struct SceneTransition: Equatable {
        enum Mode: String, Equatable {
            case stay
            case returning = "return"
            case newPlace = "new"
        }
        var mode: Mode
        var place: String = ""
        var roomType: String = ""
        var indoors: Bool? = nil
        var companions: [String] = []
        var together: Bool = false
    }
    /// True when the player arrived in a different place on this turn.
    private var arrivedThisTurn = false
    /// True when the player and a companion arrived/moved hand-in-hand or closely together this turn.
    private var arrivedTogetherThisTurn = false
    /// Room type & indoors/outdoors hints chosen by the AI scene-transition director for a new room.
    private var arrivedHintType: String? = nil
    private var arrivedHintIndoors: Bool? = nil
    /// This turn's plan, by person: true when they stay where they are, false when the plan moved them.
    /// The rebuild leaves a planned person where the plan put them.
    private var plannedThisTurn: [String: Bool] = [:]
    /// The one person the player turned to this turn. The rebuild only looks between you and them.
    private var focusThisTurn = ""
    /// A turn that is only you talking to one person, staying put: the reply and the rebuild look
    /// at nothing but the two of you (and the date, the city and the weather).
    private var talkThisTurn = false
    /// Who the player talked with this turn (a talk turn only), for the rebuild's talk summary.
    private var talkWithThisTurn = ""
    /// The plan's plain reading of what the player did ("turned toward Dolores and smiled at her"),
    /// so a dictation slip ("I turned it, Dolores") isn't taken literally by the reply.
    private var didThisTurn = ""
    /// The look heard the player stay in this place this turn (no going anywhere new).
    private var stayingThisTurn = false
    /// How much the person faced gives back this turn, as the plan form judged it.
    private var answerSizeThisTurn = ""
    /// The turn each story's person last asked the player something back.
    private var askedBackAt: [UUID: Int] = [:]
    /// The player's message picks something up, puts it down, walks somewhere or needs a thing
    /// fetched: only then is what lies within reach told to the storyteller.
    private var physicalThisTurn = true
    /// A second person the player addressed with the first ("both of you"): in the moment too.
    private var alsoThisTurn = ""
    /// The plan already put the player where they went this turn (sat them down, walked them over).
    private var placedByPlan = false
    /// Guided Inquiry Mode ran this turn (so `opensUp` uses AI intent instead of brittle `? + you`).
    private var inquiryRanThisTurn = false
    /// Guided Inquiry Mode determined the player asked about their current partner's own life/past.
    private var inquiryAskedPartnerLife = false
    /// Other cast members the player inquired about this turn (not the conversation partner).
    private var inquiryAskedAboutOthers: [String] = []
    /// Guided Inquiry Mode fetched `player_info` this turn.
    private var inquiryAskedPlayerInfo = false
    /// Unified AI Turn Router decision for this turn.
    private var routedThisTurn: TurnRouter.Decision? = nil
    /// Name / introduction specialist output for this turn.
    private var nameAskThisTurn: TurnRouter.NameAction.Kind = .none
    /// Cast event specialist output for this turn.
    private var castActionThisTurn = TurnRouter.CastAction()
    /// Item picked up this turn by the AI item resolver (kept so rebuild knows it wasn't just dropped).
    private var pickedThisTurn = ""
    /// Set when executingFinale ran on this turn; verified in background rebuild before marking `board.resolved = true`.
    private var pendingFinaleResolutionThisTurn = false
    /// Set when executingFinale ran as a blind/partial override (< readyThreshold), so prompt history drops the prior refusal turn.
    private var blindOverrideThisTurn = false
    /// Set when at least one companion traveled from the previous room with the player on an arrival turn.
    private var broughtCompanionThisTurn = false
    /// IDs of CaseBoard plot points unlocked this turn, checked in background rebuild so stalled "stand by" replies auto-redeliver.
    private var pendingDeliveryClueIDsThisTurn: [String] = []

    /// Read replies aloud as they are written.
    var narrate: Bool { didSet { UserDefaults.standard.set(narrate, forKey: "narrate") } }
    /// Non-persisted silence toggle used by automated tests so interrupting a test never mutes the user's setting.
    var suppressNarration = false
    private var shouldNarrate: Bool { narrate && !suppressNarration }
    /// Hands-free: the microphone opens after every reply, and the send phrase sends.
    private(set) var handsFree = false

    private let llm: LLMService
    private let narrator: Narrator
    private let dictation: Dictation
    private let library: Library
    private var memoryJob: Task<Void, Never>?
    private var undoSnapshot: Adventure?
    /// A turn the app had to stop because it left the foreground mid-reply; it runs again on return.
    /// Where the player was when the turn began, so the review knows which place people were left in.
    private var placeBeforeTurn = ""
    /// The look already moved the clock this turn ("a good two hours"): the rebuild does not add more.
    private var skippedThisTurn = false
    /// Who the player last asked to come along, so "we leave together" brings the right person.
    private var invited = ""
    /// How the grounded engine read the player's last message, for the export.
    private var lastRead = ""
    /// What the catch-up on a place found this turn, for the turn guide.
    private var catchUpNotes: [String] = []
    /// The last turn was foveated, and the kinds of card item it marked yes (the rebuild after it
    /// asks only about those, the people and the place).
    private var foveaUsed = false
    private var foveaYes: Set<String> = []
    private var interruptedTurn: (input: String, hidden: Bool, forceFinal: Bool)?
    private var currentTask: Task<Void, Never>?
    /// Monotonically increasing owner token for `currentTask`. Any cancelled or stale task whose
    /// captured generation no longer matches `taskGeneration` must never clear `busy`/`stage` or
    /// overwrite `adventure` of a newer story or turn.
    private var taskGeneration: Int = 0

    /// True while a turn interrupted by iOS backgrounding is queued to auto-resume on foreground return.
    var hasInterruptedTurn: Bool { interruptedTurn != nil }

    /// Pure task-ownership check: true iff a task started at `taskGen` still owns live engine flags.
    static func taskStillOwnsEngine(taskGen: Int, currentGen: Int) -> Bool {
        taskGen == currentGen
    }

    /// Pure rollback-safety check: a cancelled/unwinding turn may only restore `snapshot` when the
    /// same story is still open AND either this task still owns the engine or no newer task has started.
    static func canRollbackAdventure(
        snapshotID: UUID,
        currentAdventureID: UUID?,
        taskGen: Int,
        currentGen: Int,
        hasActiveTask: Bool
    ) -> Bool {
        guard let currentAdventureID, currentAdventureID == snapshotID else { return false }
        return taskGen == currentGen || !hasActiveTask
    }

    static let secPerTurn = 90.0
    static let maxGap = 300.0

    init(llm: LLMService, narrator: Narrator, dictation: Dictation, library: Library) {
        self.llm = llm
        self.narrator = narrator
        self.dictation = dictation
        self.library = library
        narrate = UserDefaults.standard.object(forKey: "narrate") as? Bool ?? true
        narrator.onFinished = { [weak self] in self?.narrationFinished() }
        dictation.onSend = { [weak self] text in self?.send(text) }
    }

    var canUndo: Bool { undoSnapshot != nil && !busy }

    // MARK: Opening and closing

    func open(_ a: Adventure) {
        stopAll()
        forge = nil
        var a = a
        // Stories saved before the review was checked in code may hold its example text: drop it.
        if Self.echoesPrompt(a.storyTime) { a.storyTime = "" }
        if Self.echoesPrompt(a.scene) { a.scene = "" }
        if Self.echoesPrompt(a.nextMove) { a.nextMove = "" }
        a.facts.removeAll { Self.echoesPrompt($0) }
        a.fixes.removeAll { Self.echoesPrompt($0) }
        a.timeline.removeAll { Self.echoesPrompt($0) }
        a.whereabouts.removeAll { Self.echoesPrompt($0.at) || Self.echoesPrompt($0.name) }
        Self.syncStaleWhereaboutAt(&a)
        adventure = a
        undoSnapshot = nil
        refreshVocabulary()
        error = nil
        // Get the storyteller into memory now, so the first reply isn't a long silent wait.
        busy = true
        resuming = true
        taskGeneration &+= 1
        let gen = taskGeneration
        currentTask = Task {
            defer {
                if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                    busy = false
                    resuming = false
                    currentTask = nil
                }
            }
            do { try await llm.load() } catch {
                if !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                    self.error = error.localizedDescription
                }
            }
            guard !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) else { return }
            busy = false
            resuming = false
            currentTask = nil
            listenIfReady()
        }
    }

    func close() {
        stopAll()
        AmbientSoundscape.shared.stop()
        handsFree = false
        if let a = adventure { library.save(a) }
        adventure = nil
    }

    func stopAll() {
        taskGeneration &+= 1
        currentTask?.cancel()
        currentTask = nil
        memoryJob?.cancel()
        memoryJob = nil
        interruptedTurn = nil
        narrator.stop()
        dictation.stop()
        streaming = ""
        pendingInput = nil
        pendingIntent = nil
        analyzingIntent = false
        busy = false
        building = false
        resuming = false
        thinkingSince = nil
        saying = false
        didPart = ""
        forge?.abort()
        ComputerSounds.shared.stopHum()
    }

    /// Turns hands-free on or off. On, the story is read aloud and the microphone opens
    /// whenever the narrator is quiet.
    func setHandsFree(_ on: Bool) {
        handsFree = on
        saying = false
        didPart = ""
        if on {
            narrate = true
            listenIfReady()
        } else {
            dictation.stop()
        }
    }

    private func listenIfReady() {
        guard handsFree, let a = adventure, !a.ended, !busy, !dictation.listening, !narrator.speaking, !narrator.preparing else { return }
        let two = Self.doThenSay && pendingIntent == nil
        let cue: ComputerSounds.Cue = two && saying ? .say : .listen
        Task { await dictation.start(cue: cue, allowEmpty: two) }
    }

    /// Settings > Controls & Hands-free > Separate Action & Say boxes (off by default: Smart Single Box
    /// lets you type or speak naturally in one box, or use `*action*` / `"quote"` in either order).
    static var doThenSay: Bool { UserDefaults.standard.object(forKey: "separateActionAndSay") as? Bool ?? false }
    /// Hands-free, between the two parts: what you do has been heard; now what you say.
    private(set) var saying = false
    private var didPart = ""
    /// The two parts of the turn just sent, kept apart for the whole turn: what the player did
    /// (a silent action: the only part that can move them, turn them or pick things up) and what
    /// they said aloud (words to the person they face, never an action).
    private var pendingParts: (did: String, said: String)?
    private var partsThisTurn: (did: String, said: String)?
    private var pendingSayThenDo = false
    private var sayThenDoThisTurn = false

    /// Smart Single-Box low-confidence intent waiting for a 1-tap or voice check-in before running.
    private(set) var pendingIntent: TurnRouter.ParsedTurnIntent? = nil
    /// True during the brief ~1s Gemma intent check on an ambiguous single-box turn.
    private(set) var analyzingIntent = false
    /// Automated overnight tests set this `true` so low-confidence single-box parses proceed without blocking UI.
    var suppressIntentConfirmation = false
    /// Compact diagnostic note from the last turn's single-box parse (included in Live Log & overnight X-Ray).
    private(set) var lastTurnIntentNote = ""
    /// Compact diagnostic summary of the last turn's VoiceCast quote speaker attributions.
    private(set) var lastTurnVoiceSummary = ""

    /// Confirms the pending low-confidence single-box parse (optionally overridden by a 1-tap swap) and runs the turn.
    func confirmPendingIntent(_ override: TurnRouter.ParsedTurnIntent? = nil) {
        guard let intent = override ?? pendingIntent, !busy, adventure?.ended == false else { return }
        pendingIntent = nil
        pendingParts = (intent.did, intent.said)
        pendingSayThenDo = (intent.order == .sayThenDo)
        lastTurnIntentNote = "ai:confirmed(\(intent.order.rawValue)) did=\(intent.hasDid) said=\(intent.hasSaid)"
        send(intent.engineInput)
    }

    /// Dismisses the pending clarification card and hands back `*action* "quote"` so the player can edit directly.
    @discardableResult
    func cancelPendingIntent() -> String {
        let text = pendingIntent?.formattedDisplay ?? ""
        pendingIntent = nil
        return text
    }

    /// What the microphone heard, hands-free. Supports both Smart Single-Box (including voice
    /// confirmation of a low-confidence intent card) and optional two-step Do-then-Say mode.
    func heard(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pending = pendingIntent {
            let low = trimmed.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if ["yes", "yeah", "yep", "send", "send it", "go ahead", "correct", "right", "ok", "okay", "sure", "confirm"].contains(low) {
                confirmPendingIntent(pending)
                return
            }
            if ["as speech", "speech", "say it", "just say it", "quote", "spoken", "dialogue"].contains(low) {
                confirmPendingIntent(pending.swappedToSpeech())
                return
            }
            if ["as action", "action", "do it", "just do it", "physical", "move"].contains(low) {
                confirmPendingIntent(pending.swappedToAction())
                return
            }
            if ["no", "nope", "cancel", "never mind", "nevermind", "edit", "stop"].contains(low) {
                _ = cancelPendingIntent()
                dictation.clear()
                if handsFree { listenIfReady() }
                return
            }
            // Any brand-new spoken sentence replaces the pending confirmation naturally.
            pendingIntent = nil
        }
        guard handsFree, Self.doThenSay else {
            if trimmed.isEmpty {
                dictation.clear()
                if handsFree {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        self.listenIfReady()
                    }
                }
                return
            }
            send(trimmed)
            return
        }
        part(trimmed)
    }

    /// What the player has said they do, held while they give their words.
    var heldDo: String { didPart }

    /// Back to the first step, with what was held handed back to be edited.
    func editDo() -> String {
        let held = didPart
        saying = false
        didPart = ""
        return held
    }

    /// One step of a two-step turn, typed or spoken: first what the player does, then what they
    /// say. An empty step (or "nothing") leaves that part out.
    func part(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, adventure?.ended == false else { return }
        // Saying just "nothing" or "skip" leaves that part out.
        let part = ["nothing", "skip", "pass", "none"].contains(t.lowercased().trimmingCharacters(in: .punctuationCharacters)) ? "" : t
        if !saying {
            didPart = part
            saying = true
            dictation.clear()
            // After the acknowledging chirp has played, so the two-note "say" chirp is heard on its own.
            if handsFree {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(700))
                    self.listenIfReady()
                }
            }
            return
        }
        saying = false
        let act = didPart
        didPart = ""
        let words = part.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” "))
        var turn = act
        if !turn.isEmpty, let last = turn.last, !".!?".contains(last) { turn += "." }
        if !words.isEmpty { turn += (turn.isEmpty ? "I say: \"" : " Then I say: \"") + words + "\"" }
        if turn.isEmpty { dictation.clear(); if handsFree { listenIfReady() }; return }
        pendingParts = (act, words)
        pendingSayThenDo = false
        send(turn)
    }

    /// Sends a typed turn with Action (`did`) and Spoken Dialogue (`said`) already cleanly separated
    /// in a single step — preserving full intent clarity without forcing a two-step modal flow.
    func send(did: String, said: String) {
        guard !busy, adventure?.ended == false else { return }
        let act = did.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = said.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” \n\t"))
        var turn = act
        if !turn.isEmpty, let last = turn.last, !".!?".contains(last) { turn += "." }
        if !words.isEmpty { turn += (turn.isEmpty ? "I say: \"" : " Then I say: \"") + words + "\"" }
        guard !turn.isEmpty else { return }
        saying = false
        didPart = ""
        pendingIntent = nil
        pendingParts = (act, words)
        pendingSayThenDo = false
        send(turn)
    }

    func narrationFinished() {
        ComputerSounds.shared.stopHum()
        listenIfReady()
    }

    // MARK: Building a world

    /// Continue: the next part of a finished story, a new story linked to it with the same player,
    /// cast and world. `link` is how it connects (one of `Prompts.continueLinks`), `hook` what
    /// happens next (may be empty).
    func continueStory(from src: Adventure, link: String, hook: String, minutes: Int) {
        var e = src.setup
        e.id = UUID()
        e.title = ""
        e.minutes = minutes
        e.hook = hook.trimmingCharacters(in: .whitespacesAndNewlines)
        e.beats = ""
        var player = PlayerDetails.saved
        if player.name.isEmpty { player.name = src.playerName }
        // The final reply's memory pass and review may still be running. Continue reads the ending
        // itself (see `readEnding`), so they are stopped rather than waited for: on a slow phone
        // model they could hold the next part up for a minute.
        memoryJob?.cancel()
        let latest = (adventure?.id == src.id ? adventure : nil) ?? library.adventures.first { $0.id == src.id } ?? src
        create(e, player: player, source: latest, link: link)
    }

    /// Where a finished story stands at its last line, read from the final scene.
    struct Ending {
        var place = ""
        var time = ""
        var withYou = ""
        var people: [Whereabout] = []
        var facts: [String] = []
        var recap = ""
    }

    /// One short call that reads the end of a finished story: where the player is, the time, who is
    /// where, what is true now, and a recap of the whole story. The earlier part's tracker can lag
    /// behind its final scene, so the next part takes its starting state from this instead. With a
    /// GGUF model the answer is held to `JSONGrammar.ending`; either way it is checked in code.
    private func readEnding(_ src: Adventure) async -> Ending? {
        guard let last = src.transcript.last(where: { $0.role == .gm }) else { return nil }
        let player = src.playerName.isEmpty ? "you" : src.playerName
        var prompt = Prompts.ending + "\n\nTHE PLAYER: " + player + " (\"you\")"
        let cast = src.cast.prefix(8).map(\.name)
        if !cast.isEmpty { prompt += "\nPEOPLE IN THE STORY: " + cast.joined(separator: ", ") }
        prompt += "\nHOW IT BEGAN: " + clip(src.bible, 500)
        var went: [String] = []
        if !src.chapters.isEmpty { went = src.chapters.suffix(3).map { clip($0, 220) } }
        else if !src.events.isEmpty { went = src.events.suffix(6).map { clip($0, 140) } }
        else { went = src.timeline.suffix(5).map { clip($0, 140) } }
        if !went.isEmpty { prompt += "\nHOW IT WENT:\n" + went.map { "- " + $0 }.joined(separator: "\n") }
        let turns = Array(src.transcript.suffix(4))
        if turns.count > 2 {
            prompt += "\n\nJUST BEFORE THE LAST SCENE:\n" + turns.dropLast(2).map { ($0.role == .player ? "The player: " : "The story: ") + clip($0.text, 400) }.joined(separator: "\n")
        }
        if let said = turns.dropLast().last(where: { $0.role == .player }) { prompt += "\n\nTHE LAST SCENE\nThe player: " + clip(said.text, 500) }
        else { prompt += "\n\nTHE LAST SCENE" }
        prompt += "\nThe story: " + clip(last.text, 1800) + "\n\nWhere things stand at the last line, as one JSON object:"
        let reply = (try? await llm.complete(system: nil, prompt: prompt,
                                             options: .init(maxTokens: 450, temperature: 0.2, repetitionPenalty: 1.1, grammar: JSONGrammar.ending))) ?? ""
        let m = JSONExtract.object(reply) ?? Self.salvageJSON(reply)
        // Real content only: no copies of the instructions' own words, no empty placeholders.
        func ok(_ v: String) -> Bool {
            let probe = v.lowercased().prefix(28)
            return v.count > 2 && !(probe.count >= 12 && Prompts.ending.lowercased().contains(probe)) && !Self.echoesPrompt(v)
        }
        func text(_ k: String, _ cap: Int) -> String {
            let v = ((m[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ok(v) ? clip(v, cap) : ""
        }
        var end = Ending()
        end.place = text("place", 60)
        end.time = text("time", 120)
        end.withYou = text("with_you", 160)
        end.recap = text("recap", 700)
        for f in ((m["facts"] as? [Any]) ?? []).compactMap({ ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) })
        where ok(f) && !end.facts.contains(where: { Self.similar($0, f) }) {
            end.facts.append(clip(f, 200))
            if end.facts.count >= 8 { break }
        }
        let names = src.cast.flatMap { p in [p.name, p.name.split(separator: " ").first.map(String.init) ?? p.name] }
        end.people = Self.whereabouts(m["people"]).filter { w in
            ok(w.at) && names.contains { $0.caseInsensitiveCompare(w.name) == .orderedSame }
        }.prefix(6).map { $0 }
        return end.place.isEmpty && end.people.isEmpty && end.recap.isEmpty ? nil : end
    }

    /// The earlier story, as the architect reads it for the next part, within `budget` tokens (the
    /// architect's call has a 4,096-token conversation with 1,500 kept for its answer, so an
    /// over-long message would be cut in the middle). The ending matters most, then the state the
    /// story was left in and how it went; the bible and the cast give way first.
    private func sourceWorld(_ src: Adventure, budget: Int, ending: Ending?) -> String {
        // Whether the review read the final reply (stories finished before it did may be stale).
        let reviewedEnd = src.transcript.last?.after?.contains("REVIEW:") == true
        func build(_ k: Double) -> String {
            func n(_ chars: Int) -> Int { max(80, Int(Double(chars) * k)) }
            var s = "EARLIER STORY: \"" + (src.report?.title ?? src.title) + "\"\nBIBLE (as it began):\n" + clip(src.bible, n(1200))
            let lore = src.lore.filter { !$0.isPlayer }.prefix(12)
            if !lore.isEmpty { s += "\nPEOPLE, PLACES AND THINGS:\n" + lore.map { "- \($0.name) (\($0.kind.rawValue)): " + clip($0.desc, n(140)) }.joined(separator: "\n") }
            var went: [String] = []
            if let r = src.report, !r.summary.isEmpty { went = [clip(r.summary, n(700))] }
            else if !src.chapters.isEmpty { went = src.chapters.suffix(3).map { clip($0, n(240)) } }
            else if !src.events.isEmpty { went = src.events.suffix(8).map { clip($0, n(140)) } }
            else { went = src.timeline.suffix(6).map { clip($0, n(140)) } }
            if !went.isEmpty { s += "\nHOW IT WENT:\n" + went.map { "- " + $0 }.joined(separator: "\n") }
            var state: [String] = []
            if let end = ending {
                // Read from the final scene itself, so it is current.
                if !end.place.isEmpty { state.append("Place: " + end.place) }
                if !end.time.isEmpty { state.append("Time: " + end.time) }
                if !end.withYou.isEmpty { state.append("With the player: " + end.withYou) }
                state += end.people.map { "\($0.name): \($0.at)" + ($0.doing.isEmpty ? "" : ", " + $0.doing) }
                state += end.facts.map { clip($0, n(140)) }
            } else if reviewedEnd {
                // The tracker read the final reply. A tracker that didn't is left out: it describes
                // the scene before the ending, and a small model copies it.
                if !src.location.isEmpty { state.append("Place: " + src.location) }
                if !src.storyTime.isEmpty { state.append("Time: " + clip(src.storyTime, 120)) }
                if !src.scene.isEmpty { state.append("Scene: " + clip(src.scene, n(360))) }
                state += src.whereabouts.prefix(5).map { "\($0.name): \($0.at)" + ($0.doing.isEmpty ? "" : ", " + $0.doing) }
                state += src.facts.prefix(10).map { clip($0, n(140)) }
            }
            if !state.isEmpty {
                s += "\nWHERE THINGS STAND AT THE LAST LINE:\n" + state.map { "- " + $0 }.joined(separator: "\n")
            }
            if let last = src.transcript.last(where: { $0.role == .gm }) { s += "\nHOW IT ENDED (the last scene, word for word):\n" + clip(last.text, n(1100)) }
            return s
        }
        var s = ""
        for k in [1.0, 0.8, 0.6, 0.45, 0.33, 0.25] {
            s = build(k)
            if Self.tokens(s) <= budget { break }
        }
        return s
    }

    /// The stories this one continues, nearest first (none for a fresh start or a prequel, whose
    /// earlier events haven't happened).
    private func earlierStories(_ a: Adventure) -> [Adventure] {
        guard a.link.range(of: "fresh|prequel", options: [.regularExpression, .caseInsensitive]) == nil else { return [] }
        var out: [Adventure] = []
        var seen: Set<UUID> = [a.id]
        var next = a.sequelOf
        while let id = next, !seen.contains(id), let s = library.adventures.first(where: { $0.id == id }) {
            out.append(s)
            seen.insert(id)
            next = s.link.range(of: "fresh|prequel", options: [.regularExpression, .caseInsensitive]) == nil ? s.sequelOf : nil
        }
        return out
    }

    func create(_ e: Experience, player: PlayerDetails, source: Adventure? = nil, link: String = "", usePrebuilt: Bool = false) {
        if usePrebuilt, source == nil, let ready = PrebuiltWorlds.adventure(for: e, player: player) {
            stopAll()
            busy = true
            building = false
            forge = nil
            error = nil
            adventure = ready
            undoSnapshot = nil
            clockFromPremise = true
            roomDrawnBeforeReply = nil
            refreshVocabulary()
            library.save(ready)
            stage = "Opening the scene"
            thinkingSince = Date()
            ComputerSounds.shared.startHum()
            taskGeneration &+= 1
            let gen = taskGeneration
            currentTask = Task {
                defer {
                    if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                        busy = false
                        stage = ""
                        thinkingSince = nil
                        currentTask = nil
                        if !AppActivity.shared.inBackground, interruptedTurn != nil {
                            Task { @MainActor in self.resumeAfterBackground() }
                        }
                    }
                }
                do { try await llm.load() } catch {
                    if !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                        self.error = error.localizedDescription
                        ComputerSounds.shared.stopHum()
                    }
                    return
                }
                guard !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) else { return }
                let opening = Prompts.openingInstruction(simulator: e.simulator, short: ready.isShort)
                await runTurn(input: opening, hidden: true, taskGen: gen)
            }
            return
        }
        stopAll()
        busy = true
        building = true
        error = nil
        let forge = Forge(name: e.title.isEmpty ? (source.map { $0.report?.title ?? $0.title } ?? "Your world") : e.title,
                          curated: CuratedExperiences.all.contains { $0.id == e.id }, onePlace: e.simulator)
        self.forge = forge
        ComputerSounds.shared.startHum()
        taskGeneration &+= 1
        let gen = taskGeneration
        currentTask = Task {
            defer {
                if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                    busy = false
                    stage = ""
                    building = false
                    currentTask = nil
                    if !AppActivity.shared.inBackground, interruptedTurn != nil {
                        Task { @MainActor in self.resumeAfterBackground() }
                    }
                }
            }
            do { try await llm.load() } catch {
                if !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                    self.error = error.localizedDescription
                    ComputerSounds.shared.stopHum()
                    building = false
                    forge.abort()
                }
                return
            }
            guard !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) else { return }

            var a = Adventure(setup: e, title: e.title.isEmpty ? "Untitled" : e.title, minutes: max(5, e.minutes))
            a.playerName = player.name
            a.playerPronouns = PrebuiltWorlds.resolvePlayerPronouns(player: player, setup: e)
            a.nameless = true
            // The architect asks only for what the opening needs: no secrets, beats or roadmap.
            var request = e.simulator ? Prompts.architectGrounded + "\n" + Prompts.architectSimulatorGrounded : Prompts.architectGrounded
            if source != nil { request += "\n" + Prompts.continuation }
            request += "\n" + Prompts.architectNameless(playerNamed: !player.name.isEmpty)
            request += "\n" + Prompts.hardLimits
            var prompt = "PLAYER'S ANSWERS\n" + e.answers(player: player)
                + "\n\nFEELING TO ACHIEVE: " + (e.feeling.isEmpty ? "surprise me" : e.feeling)
                + "\nPLAY MODE: " + (e.simulator ? "experience (no plot)" : "story")
            var ending: Ending?
            if let src = source {
                stage = "Reading how the last part ended"
                ending = await readEnding(src)
                guard !Task.isCancelled else { return }
                stage = ""
                // Room left in the architect's 4,096-token conversation once its answer and the rest are counted.
                let room = LLMService.contextBudget - 1500 - Self.safetyTokens - Self.tokens(request + "\n\n" + prompt) - 40
                prompt = sourceWorld(src, budget: max(300, room), ending: ending) + "\n\nCONNECTION TO THE EARLIER STORY: " + link + "\n\n" + prompt
            }
            var plan: [String: Any]?
            // Streamed, so the build screen can follow the architect section by section.
            var raw = ""
            do {
                for try await piece in llm.stream(system: nil, history: [ChatTurn(role: .user, text: request + "\n\n" + prompt)],
                                                  options: .init(maxTokens: 1500, temperature: 0.7)) {
                    raw += piece
                    forge.feed(piece)
                }
            } catch {}
            guard !Task.isCancelled else { return }
            noteQ("cards", "Build the world (the architect)", raw, since: forge.started)
            // A reply cut off before its last brace still holds the place and the people: what
            // can be read of it is kept rather than thrown away.
            @MainActor func readPlan(_ text: String) -> [String: Any]? {
                if let whole = JSONExtract.object(text) { return whole }
                let part = Self.salvageJSON(text)
                return part["lore"] != nil || part["location"] != nil ? part : nil
            }
            plan = readPlan(raw)
            if plan == nil {
                let t0 = Date()
                if let retry = try? await llm.complete(system: nil, prompt: request + "\n\n" + prompt, options: .init(maxTokens: 1500, temperature: 0.5)) {
                    noteQ("cards", "Build the world again (the first reply could not be read)", retry, since: t0)
                    plan = readPlan(retry)
                }
            }
            guard !Task.isCancelled else { return }
            apply(plan ?? [:], to: &a, setup: e, player: player)
            // Still nobody but the player (the architect's reply was lost): one small question
            // names the people the story the player picked puts here, so the map has them.
            if !a.cast.contains(where: { !$0.isPlayer }) {
                stage = "Who is here?"
                let story = [e.describe, e.place, e.allies, e.goal].filter { !$0.isEmpty }.joined(separator: "\n")
                let q = "THE STORY THE PLAYER PICKED:\n" + clip(story, 900)
                    + "\nQUESTION: Who is in this place as the story opens, apart from the player? Up to three people the story names or plainly needs (a bartender, a regular), each with a name true to its time and place, and their role in a few words.\nOutput ONLY one JSON object:\n{\"people\":[{\"name\":\"a first and last name\",\"role\":\"a few words\"}]}\nThe form:"
                let t0 = Date()
                let raw2 = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 120, temperature: 0.5, repetitionPenalty: 1.1,
                                                                                         grammar: JSONGrammar.namedPeople(max: 3)))) ?? ""
                noteQ("cards", "Who is here? (the architect's reply was lost)", raw2, since: t0)
                let m = JSONExtract.object(raw2) ?? Self.salvageJSON(raw2)
                for d in ((m["people"] as? [Any]) ?? []).compactMap({ $0 as? [String: Any] }).prefix(3) {
                    let n = Self.properName(((d["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                    let r = ((d["role"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard n.count > 2, !Self.echoesPrompt(n) else { continue }
                    guard !a.lore.contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) else { continue }
                    var card = LoreEntry(name: n, kind: .person, desc: r)
                    card.role = r
                    _ = addLore(&a, card)
                    a.whereabouts.append(Whereabout(name: n, at: a.location.isEmpty ? "here" : a.location, here: true, engaged: false))
                }
                stage = ""
            }
            if let src = source {
                // The returning cast and world come along; the architect's own entries stay on top.
                a.sequelOf = src.id
                a.link = link
                for old in src.lore where !old.isPlayer {
                    if let i = a.lore.firstIndex(where: { $0.name.caseInsensitiveCompare(old.name) == .orderedSame }) {
                        if old.byPlayer { a.lore[i] = old } else { a.lore[i].known = true }
                    } else if a.lore.count < 40 {
                        var returning = old
                        returning.known = true
                        returning.updatedTurn = nil
                        a.lore.append(returning)
                    }
                }
                carryOver(from: src, into: &a, link: link)
                if let ending, !link.lowercased().contains("later") { startAtEnding(ending, into: &a) }
            }
            adventure = a
            undoSnapshot = nil
            refreshVocabulary()
            library.save(a)
            // The first room is drawn after the opening is written, from what the story dreamed up;
            // it is never redrawn after.
            // The plan sometimes comes back with nobody placed. Whoever the premise or the opening
            // scene names is in the opening room (else the whole cast, up to three), so the map and
            // the storyteller both have them.
            let me1 = Cards.first(a.playerName).lowercased()
            let others = a.cast.filter { !$0.isPlayer && Cards.first($0.name).lowercased() != me1 }
            if !others.isEmpty, !a.whereabouts.contains(where: { $0.here != false }) {
                let text = a.bible + " " + a.scene + " " + a.setup.place
                let named = others.filter { Cards.mentions($0, in: text) }
                for c in (named.isEmpty ? Array(others.prefix(3)) : named) where !a.whereabouts.contains(where: { $0.name == c.name }) {
                    a.whereabouts.append(Whereabout(name: c.name, at: a.location.isEmpty ? "here" : a.location, here: true, engaged: false))
                }
                adventure = a
                library.save(a)
            }
            // The clock first, from one source of truth: the player's own words. One small
            // question reads the opening hour off them ("two in the morning" is 2:00, "a stormy
            // night" is its likeliest hour), before anything else is made, so every later question
            // (looks, lives, the check) and the opening are grounded on the same time, and the
            // check can catch a fact that names another.
            clockFromPremise = false
            if source == nil {
                let own = [e.describe, e.place].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
                if !own.isEmpty {
                    stage = "What time is it?"
                    let q = "THE STORY AS THE PLAYER WROTE IT:\n" + clip(own, 700)
                        + "\nQUESTION: At what time of day does this story open? Go by the player's own words above: a time they name ('half past nine', 'two in the morning') is exactly that time; a part of the day ('a stormy night', 'a Saturday morning') is its likeliest hour for what happens there. On a 24-hour clock: the hour from 0 to 23 (midnight is 0, 9 in the morning is 9, 9 in the evening is 21) and the minute from 0 to 59.\nOutput ONLY one JSON object:\n{\"hour\":\"a number\",\"minute\":\"a number\"}\nThe form:"
                    let q0 = Date()
                    let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 30, temperature: 0.1, repetitionPenalty: 1.0,
                                                                                         grammar: JSONGrammar.twoNumbers("hour", "minute")))) ?? ""
                    noteQ("cards", "What time does the story open?", raw, since: q0)
                    guard !Task.isCancelled else { return }
                    let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
                    if let h = Self.number(m, "hour"), h >= 0, h <= 23 {
                        let mm = min(59, max(0, Self.number(m, "minute") ?? 0))
                        a.clock = h * 60 + mm
                        a.storyTime = Continuity.storyTime(clock: h * 60 + mm, old: a.storyTime)
                        clockFromPremise = true
                    }
                    stage = ""
                    adventure = a
                    library.save(a)
                }
            }
            // The people here know each other somehow: one small question per pair (at most
            // three), so the bartender and the regular stay consistent about each other. Neither
            // tells the player unless asked.
            if source == nil {
                let here = a.cast.filter { c in !c.isPlayer && Cards.first(c.name).lowercased() != me1
                    && a.whereabouts.contains { $0.name == c.name && $0.here != false } }
                var pairs: [(LoreEntry, LoreEntry)] = []
                for i in here.indices { for j in here.indices where j > i { pairs.append((here[i], here[j])) } }
                for (x, y) in pairs.prefix(3) {
                    stage = "How do they know each other?"
                    func who(_ c: LoreEntry) -> String { c.name + (c.role.isEmpty ? "" : " (" + c.role + ")") }
                    let q = "THE STORY: " + clip(a.bible, 500) + Self.castAsWritten(a) + "\nPEOPLE: " + who(x) + ": " + clip(x.desc, 160) + "\n" + who(y) + ": " + clip(y.desc, 160)
                        + "\nQUESTION: How do " + x.name + " and " + y.name + " know each other? If WHO THEY ARE or THE STORY says how they are related (father and daughter, married, old friends), keep exactly to that. One short, concrete sentence of at most 30 words, true to the story and its feeling (how long, what they share, one small thing one does for the other). Something the player has not been told.\nOutput ONLY one JSON object:\n{\"tie\":\"one short line\"}\nThe form:"
                    let q0 = Date()
                    let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 110, temperature: 0.6, repetitionPenalty: 1.1,
                                                                                         grammar: JSONGrammar.text("tie", chars: 220)))) ?? ""
                    noteQ("cards", "How do " + Cards.first(x.name) + " and " + Cards.first(y.name) + " know each other?", raw, since: q0)
                    guard !Task.isCancelled else { return }
                    let tie = ((JSONExtract.object(raw) ?? Self.salvageJSON(raw))["tie"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard tie.count > 8 else { continue }
                    for (c, other) in [(x, y), (y, x)] {
                        guard let k = a.lore.firstIndex(where: { $0.id == c.id }), !a.lore[k].byPlayer else { continue }
                        a.lore[k].ties += (a.lore[k].ties.isEmpty ? "" : " ") + Cards.first(other.name) + ": " + clip(tie, 160)
                    }
                }
                stage = ""
                adventure = a
                library.save(a)
            }
            // Who each person is, made in one order so nothing is written before what it has to
            // fit: first their age and years here (two numbers: the anchor), then how they come
            // across (grounded on that age), then three things from their life (grounded on
            // both). A look written before the age was decided is how "a man in his late fifties"
            // came out 38 years old.
            // The settled numbers about one person, as code wrote them: every later question
            // about them is handed these, and the check holds the rest up against them.
            @MainActor func settled(_ c: LoreEntry) -> [String] {
                a.facts.filter { f in Cards.mentions(c, in: f) && f.hasPrefix(c.name) && (f.hasSuffix(" years old.") || f.contains(" has lived and worked here for ")) }
            }
            if source == nil {
                let here = a.cast.filter { c in !c.isPlayer && !c.byPlayer && Cards.first(c.name).lowercased() != me1
                    && a.whereabouts.contains { $0.name == c.name && $0.here != false } }
                let storyYear = Int(Fovea.year(a))
                for c in here.prefix(3) {
                    stage = "How old is " + Cards.first(c.name) + "?"
                    // Their age and their years here, as two whole numbers: the model picks them,
                    // code keeps them possible (nobody started work as a small child) and works
                    // out the year they began. The model never writes a calendar year itself.
                    let others = a.facts.filter { f in f.contains(" years old") }.suffix(4)
                    let aq = "THE STORY: " + clip(a.bible, 500) + Self.castAsWritten(a) + "\nWHEN: " + Fovea.whenWhere(a)
                        + "\nTHE PERSON: " + c.name + (c.role.isEmpty ? "" : " (" + c.role + ")") + ": " + clip(c.desc, 200)
                        + (c.ties.isEmpty ? "" : "\nHOW THEY KNOW THE OTHERS: " + clip(c.ties, 240))
                        + (others.isEmpty ? "" : "\nALREADY DECIDED:\n" + others.map { "- " + $0 }.joined(separator: "\n"))
                        + "\nQUESTION: How old is " + c.name + ", and for how many years have they lived or worked in this place? Keep to THE STORY (old, grown, young), to how they know the others, and to ALREADY DECIDED: a parent is at least 18 years older than their child; someone who hired or trained another has usually been there longer. Two whole numbers.\nOutput ONLY one JSON object:\n{\"age\":\"a number\",\"years_here\":\"a number\"}\nThe form:"
                    let a0 = Date()
                    let araw = (try? await llm.complete(system: nil, prompt: aq, options: .init(maxTokens: 30, temperature: 0.3, repetitionPenalty: 1.0,
                                                                                          grammar: JSONGrammar.twoNumbers("age", "years_here")))) ?? ""
                    noteQ("cards", "How old is " + Cards.first(c.name) + ", and how long here?", araw, since: a0)
                    guard !Task.isCancelled else { return }
                    let am = JSONExtract.object(araw) ?? Self.salvageJSON(araw)
                    if let age = Self.number(am, "age"), age >= 16, age <= 100 {
                        let years = max(0, min(Self.number(am, "years_here") ?? 0, age - 16))
                        // What the setup guessed about their age or years gives way to these numbers.
                        a.facts.removeAll { f in Cards.mentions(c, in: f) && !f.contains(" uses ") && f.range(of: #"(?i)\byears?\b"#, options: .regularExpression) != nil }
                        a.facts.append(c.name + " is \(age) years old.")
                        if years > 0 {
                            a.facts.append(c.name + " has lived and worked here for \(years) year\(years == 1 ? "" : "s")" + (storyYear.map { ", since \($0 - years)" } ?? "") + ".")
                        }
                    }
                }
                stage = ""
                adventure = a
                library.save(a)
            }
            // Each person here, once: one coherent portrait call (look, clothes, voice, habit, three
            // true life memories, and three layered private depths) written together against their
            // settled age and tenure — cuts 4-6 sequential startup calls (~20s) and keeps all details consistent.
            if source == nil {
                let here = a.cast.filter { c in !c.isPlayer && !c.byPlayer && c.looks.isEmpty && Cards.first(c.name).lowercased() != me1
                    && a.whereabouts.contains { $0.name == c.name && $0.here != false } }
                for c in here.prefix(3) {
                    stage = "Getting to know " + Cards.first(c.name)
                    let fixed = settled(c)
                    let known = a.facts.filter { f in a.cast.contains { Cards.mentions($0, in: f) } && !f.contains(" uses ") && !fixed.contains(f) }.suffix(8)
                    let q = "THE STORY: " + clip(a.bible, 500) + Self.castAsWritten(a) + "\nWHEN AND WHERE: " + Fovea.whenWhere(a)
                        + (a.setup.place.isEmpty ? "" : " " + clip(a.setup.place, 100))
                        + "\nTHE PERSON: " + c.name + (c.role.isEmpty ? "" : " (" + c.role + ")") + ": " + clip(c.desc, 200)
                        + (fixed.isEmpty ? "" : "\nSETTLED (true; everything must fit it):\n" + fixed.map { "- " + $0 }.joined(separator: "\n"))
                        + (c.ties.isEmpty ? "" : "\nHOW THEY KNOW THE OTHERS: " + clip(c.ties, 220))
                        + (c.wants.isEmpty ? "" : "\nWHAT THEY WANT: " + clip(c.wants, 160))
                        + (c.privateLife.isEmpty ? "" : "\nPRIVATE: " + clip(c.privateLife, 180))
                        + (known.isEmpty ? "" : "\nALREADY ON FILE (never repeat someone else's memory):\n" + known.map { "- " + clip($0, 150) }.joined(separator: "\n"))
                        + "\nQUESTION: Bring " + c.name + " to life as a real, specific, slightly imperfect human who fits SETTLED, WHEN AND WHERE, and their work. Give exactly 3 separate strings in \"life\" and 3 separate strings in \"depths\" (each sentence in third person starting with " + c.name + ", no calendar years or ages). Output ONLY one compact JSON object:\n"
                        + "{\"looks\":\"face, build, one striking detail matching their exact age (<=14 words)\","
                        + "\"wears\":\"what they wear (<=14 words)\","
                        + "\"voice\":\"cadence, tone, accent, or verbal tic (<=14 words)\","
                        + "\"habit\":\"one small physical habit (<=14 words)\","
                        + "\"life\":[\"where they were before\",\"a concrete memory here\",\"something here they are proud of\"],"
                        + "\"depths\":[\"a small worry or hope they might admit early\",\"a regret or loss that sits with them\",\"what they tell almost nobody\"]}\nThe form:"
                    let q0 = Date()
                    let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 560, temperature: 0.65, repetitionPenalty: 1.1))) ?? ""
                    noteQ("cards", "Portrait of " + Cards.first(c.name), raw, since: q0)
                    guard !Task.isCancelled else { return }
                    let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
                    @MainActor func v(_ k: String) -> String {
                        let t = ((m[k] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                        return t.count > 3 && !Self.echoesPrompt(t) ? t : ""
                    }
                    if let k = a.lore.firstIndex(where: { $0.id == c.id }), !a.lore[k].byPlayer {
                        a.lore[k].looks = v("looks")
                        a.lore[k].wears = v("wears")
                        a.lore[k].voice = v("voice")
                        a.lore[k].habit = v("habit")
                        let rawDepths = ((m["depths"] as? [Any]) ?? []).map { JSONExtract.text($0) }
                        let gotDepths = Self.unpackSentences(rawDepths, max: 3)
                            .filter { $0.count > 12 && !Self.echoesPrompt($0) }
                        if !gotDepths.isEmpty {
                            a.lore[k].depths = Array(gotDepths.prefix(3)).map { clip($0, 180) }
                        }
                    }
                    let rawLife = ((m["life"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    let life = Self.unpackSentences(rawLife, max: 3)
                    for l in life.prefix(3) where l.count > 12 && !Self.echoesPrompt(l) && !a.facts.contains(where: { Self.similar($0, l) }) {
                        a.facts.append(Cards.mentions(c, in: l) ? l : c.name + ": " + l)
                    }
                }
                stage = ""
                adventure = a
                library.save(a)
            }
            // Before the opening, the model reads back what was just made against the story as
            // the player wrote it, the clock and each person's settled numbers. The settled lines
            // are shown but can't be picked: they are the yardstick, not suspects. A line that
            // clashes ("a man in his late fifties" at 38, a boat in the desert, "early morning" at
            // 2 AM) is not simply dropped: the model writes it again with the reason in front of
            // it, a second short question confirms the new line fits, and only a line that still
            // fails is dropped.
            if source == nil {
                // One small check per person (everything written about them side by side: their
                // facts, their look, how they know the others, what they keep private), then one for
                // the rest. A short list is one a small model can actually hold up against itself.
                enum Line { case fact(Int), looks(Int), ties(Int), privateLife(Int), depth(Int, Int) }
                var groups: [(who: String, fixed: [String], lines: [(String, Line)])] = []
                var claimed: Set<Int> = []
                let pronoun = { (f: String) in f.hasSuffix(" uses he/him.") || f.hasSuffix(" uses she/her.") || f.hasSuffix(" uses they/them.") }
                for (k, c) in a.lore.enumerated() where c.kind == .person && !c.isPlayer && !c.byPlayer {
                    let fixed = settled(c)
                    var l: [(String, Line)] = []
                    for (i, f) in a.facts.enumerated() where !pronoun(f) && Cards.mentions(c, in: f) {
                        claimed.insert(i)
                        if !fixed.contains(f) { l.append((f, .fact(i))) }
                    }
                    if !c.looks.isEmpty { l.append((c.name + " looks: " + c.looks, .looks(k))) }
                    if !c.ties.isEmpty { l.append((c.name + ", how they know the others: " + c.ties, .ties(k))) }
                    if !c.privateLife.isEmpty { l.append((c.name + ", private: " + c.privateLife, .privateLife(k))) }
                    for (di, d) in c.depths.enumerated() where !d.isEmpty {
                        l.append((c.name + ", kept close: " + d, .depth(k, di)))
                    }
                    if !l.isEmpty { groups.append((c.name + (c.role.isEmpty ? "" : " (" + c.role + ")"), fixed, l)) }
                }
                // Even one line is checked: a lone "It is early morning" is exactly the kind that
                // disagrees with the clock.
                let rest: [(String, Line)] = a.facts.enumerated().filter { !claimed.contains($0.offset) && !pronoun($0.element) }.map { ($0.element, .fact($0.offset)) }
                if !rest.isEmpty { groups.append(("", [], rest)) }
                var dropFacts: Set<Int> = []
                for g in groups {
                    stage = "Checking the story holds together"
                    let numbered = g.lines.enumerated().map { "\($0.offset + 1). " + clip($0.element.0, 180) }.joined(separator: "\n")
                    let ground = "THE STORY: " + clip(a.bible, 500) + Self.castAsWritten(a) + "\nWHEN AND WHERE: " + Fovea.whenWhere(a)
                        + (a.setup.place.isEmpty ? "" : " " + clip(a.setup.place, 100))
                        + (g.who.isEmpty ? "" : "\nABOUT: " + g.who)
                        + (g.fixed.isEmpty ? "" : "\nSETTLED (true):\n" + g.fixed.map { "- " + $0 }.joined(separator: "\n"))
                    let q = ground + "\nLINES:\n" + numbered
                        + "\nQUESTION: Read the LINES together, as one life. Which LINES can't be true alongside THE STORY, WHEN AND WHERE, SETTLED or the other lines? Check: an age or a look that gives a different age than SETTLED; years at their work that don't fit; how two people are related; a time of day other than WHEN; something that could not be in this place or time (water, boats or snow where there are none, a thing not yet invented). Usually none.\nOutput ONLY one JSON object:\n{\"wrong\":[\"line numbers\"]}\nThe form:"
                    let q0 = Date()
                    let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 40, temperature: 0.1, repetitionPenalty: 1.1,
                                                                                         grammar: JSONGrammar.strings("wrong", max: 3, chars: 3)))) ?? ""
                    noteQ("cards", "Does anything clash" + (g.who.isEmpty ? "" : " about " + Cards.first(g.who)) + "?", raw, since: q0)
                    guard !Task.isCancelled else { return }
                    let picked = (((JSONExtract.object(raw) ?? Self.salvageJSON(raw))["wrong"] as? [Any]) ?? []).compactMap { Int("\($0)".trimmingCharacters(in: .whitespaces)) }
                    for n in Set(picked).sorted() where n >= 1 && n <= g.lines.count {
                        let line = g.lines[n - 1]
                        // What the line is, so the rewrite keeps its shape.
                        let (was, shape): (String, String) = {
                            switch line.1 {
                            case .fact(let i): return (a.facts[i], "one plain sentence that starts with the person's name, at most 20 words")
                            case .looks(let k): return (a.lore[k].looks, "how they look: face, build, one striking detail, at most 14 words")
                            case .ties(let k): return (a.lore[k].ties, "how they know the others: one short sentence")
                            case .privateLife(let k): return (a.lore[k].privateLife, "one concrete thing they keep to themselves, one sentence")
                            case .depth(let k, let di): return (a.lore[k].depths[di], "one private sentence starting with their name, no calendar years or ages, at most 22 words")
                            }
                        }()
                        stage = "Mending a line that didn't fit"
                        let rq = ground + "\nTHE LINE: " + clip(line.0, 200)
                            + "\nQUESTION: THE LINE was found not to fit: something in it can't be true alongside THE STORY, WHEN AND WHERE or SETTLED (an age, a time of day, a place, how people are related, something that doesn't belong here). Write it again so it fits all of them, keeping what it is about wherever that can be true. As " + shape + ".\nOutput ONLY one JSON object:\n{\"line\":\"the new line\"}\nThe form:"
                        let r0 = Date()
                        let rraw = (try? await llm.complete(system: nil, prompt: rq, options: .init(maxTokens: 80, temperature: 0.4, repetitionPenalty: 1.1,
                                                                                              grammar: JSONGrammar.text("line", chars: 180)))) ?? ""
                        noteQ("cards", "Write again: " + clip(was, 60), rraw, since: r0)
                        guard !Task.isCancelled else { return }
                        var fixedLine = (((JSONExtract.object(rraw) ?? Self.salvageJSON(rraw))["line"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if case .looks(let k) = line.1, fixedLine.hasPrefix(a.lore[k].name + " looks: ") { fixedLine = String(fixedLine.dropFirst((a.lore[k].name + " looks: ").count)) }
                        if case .depth(let k, _) = line.1, fixedLine.hasPrefix(a.lore[k].name + ", kept close: ") { fixedLine = String(fixedLine.dropFirst((a.lore[k].name + ", kept close: ").count)) }
                        var holds = false
                        if fixedLine.count > 8, !Self.echoesPrompt(fixedLine), !Self.similar(fixedLine, was) {
                            // The mended line is checked once on its own: a yes keeps it.
                            let vq = ground + "\nTHE LINE: " + clip(fixedLine, 200)
                                + "\nQUESTION: Can THE LINE be true alongside THE STORY, WHEN AND WHERE and SETTLED: the same age, the same time of day, something that really could be in this place and time?\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:"
                            let v0 = Date()
                            let vraw = (try? await llm.complete(system: nil, prompt: vq, options: .init(maxTokens: 12, temperature: 0.0, repetitionPenalty: 1.0,
                                                                                                  grammar: JSONGrammar.one("answer", from: ["yes", "no"])))) ?? ""
                            noteQ("cards", "Does the new line fit?", vraw, since: v0)
                            guard !Task.isCancelled else { return }
                            holds = (((JSONExtract.object(vraw) ?? Self.salvageJSON(vraw))["answer"] as? String) ?? "").lowercased() == "yes"
                        }
                        switch line.1 {
                        case .fact(let i): if holds { a.facts[i] = fixedLine } else { dropFacts.insert(i) }
                        case .looks(let k): a.lore[k].looks = holds ? fixedLine : ""
                        case .ties(let k): a.lore[k].ties = holds ? fixedLine : ""
                        case .privateLife(let k): a.lore[k].privateLife = holds ? fixedLine : ""
                        case .depth(let k, let di): a.lore[k].depths[di] = holds ? fixedLine : ""
                        }
                    }
                }
                if !groups.isEmpty {
                    a.facts = a.facts.enumerated().filter { !dropFacts.contains($0.offset) }.map(\.element)
                    for k in a.lore.indices where !a.lore[k].depths.isEmpty {
                        a.lore[k].depths.removeAll { $0.isEmpty }
                    }
                    stage = ""
                    adventure = a
                    library.save(a)
                }
            }
            if let importedBoard = e.caseBoard {
                let fresh = importedBoard.resetForExport()
                a.caseBoard = fresh
                a.setup.caseBoard = fresh
            } else if !e.simulator, source == nil, a.cast.contains(where: { !$0.isPlayer }) {
                stage = "Mapping the story poles"
                let bq = CaseBoard.blueprintPrompt(adventure: a)
                let bq0 = Date()
                let braw = (try? await llm.complete(system: nil, prompt: bq, options: .init(maxTokens: 700, temperature: 0.4, repetitionPenalty: 1.08))) ?? ""
                noteQ("cards", "Design the Story Poles Blueprint", braw, since: bq0)
                guard !Task.isCancelled else { return }
                if let generated = CaseBoard.parseBlueprint(braw, in: a) {
                    a.caseBoard = generated
                    a.setup.caseBoard = generated.resetForExport()
                    let extras = CaseBoard.parseBlueprintExtras(braw, at: a.clock)
                    if let cd = extras.countdown { a.ledger.countdown = cd }
                    if let fr = extras.frame { a.spatialFrame = fr }
                }
                stage = ""
            }
            if let bp = e.blueprint {
                let freshBP = bp.resetForExport()
                if let cfg = freshBP.clock {
                    a.clock = cfg.startMinute
                    a.storyTime = Continuity.storyTime(clock: cfg.startMinute, old: cfg.startDate)
                    a.spatialFrame = cfg.spatialFrame
                }
                a.ledger.load(blueprint: freshBP, baseClock: a.clock)
                a.setup.blueprint = freshBP
            }
            if let b = a.caseBoard {
                a.ledger.sync(with: b)
            }
            guard !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) else { return }
            adventure = a
            library.save(a)
            forge.reach(forge.stages.count - 1)

            var told = ending?.recap ?? ""
            if told.count <= 40 { told = ((plan?["recap"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            let opening = source.map { Prompts.continueOpening(link: link, recap: told.count > 40 ? clip(told, 700) : recap(of: $0),
                                                               ending: $0.transcript.last(where: { $0.role == .gm })?.text ?? "",
                                                               simulator: e.simulator, short: a.isShort) }
                ?? Prompts.openingInstruction(simulator: e.simulator, short: a.isShort)
            await runTurn(input: opening, hidden: true, taskGen: gen)
            if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                building = false
                forge.close()
            }
        }
    }

    /// The next part starts from the state the architect worked out from how the earlier story
    /// ended (place, time, who is where, facts, timeline): the earlier part's own tracker can lag
    /// behind its final scene, so it only fills what the architect left out. The mission map
    /// carries over, with the route from where the earlier part was to where this one opens.
    private func carryOver(from src: Adventure, into a: inout Adventure, link: String) {
        if a.timeline.isEmpty { a.timeline = Array(src.timeline.suffix(3)) }
        let later = link.lowercased().contains("later")
        let opening = a.location
        a.places = src.places
        a.links = src.links
        if !opening.isEmpty { a.visit(opening, from: src.location) }
        // Every place keeps its props from part to part, even after time passes; the new part's
        // own opening scene wins for the place it opens in.
        for (place, props) in src.placeThings where a.placeThings[place] == nil { a.placeThings[place] = props }
        guard !later else { return }
        if a.location.isEmpty, !src.location.isEmpty { a.location = src.location; a.visit(src.location, from: "") }
        if a.storyTime.isEmpty, let c = src.clock { a.clock = c; a.storyTime = src.storyTime }
        if a.whereabouts.isEmpty { a.whereabouts = src.whereabouts }
        if a.carrying.isEmpty { a.carrying = src.carrying }
        if a.things.isEmpty { a.things = src.things }
    }

    /// "Right where it left off": the new part opens where the final scene ended, set in code from
    /// `readEnding` so it never depends on the architect (a small model tends to copy the old
    /// bible's opening situation). The bible gets a first line saying where things stand now.
    private func startAtEnding(_ end: Ending, into a: inout Adventure) {
        if !end.place.isEmpty {
            let place = Self.placeName(end.place, known: a.lore.filter { $0.kind == .place }.map(\.name))
            if a.location.caseInsensitiveCompare(place) != .orderedSame { a.visit(place, from: a.location) }
            a.location = place
            if !a.lore.contains(where: { $0.name.caseInsensitiveCompare(place) == .orderedSame }) {
                addLore(&a, LoreEntry(name: place, kind: .place, desc: ""))
            }
        }
        if !end.time.isEmpty {
            if let m = Continuity.minutes(in: end.time) {
                a.clock = m
                a.storyTime = Continuity.storyTime(clock: m, old: end.time)
            } else {
                a.clock = nil
                a.storyTime = end.time
            }
        }
        if !end.people.isEmpty {
            // The ending says who was with the player at the last line; everyone else is elsewhere.
            let with = end.withYou.lowercased()
            a.whereabouts = end.people.map { p in
                var w = p
                if !with.isEmpty, let first = p.name.lowercased().split(separator: " ").first { w.here = with.contains(first) }
                return w
            }
        }
        if !end.facts.isEmpty {
            let people = a.cast.map(\.name) + [a.playerName]
            var facts = end.facts.compactMap { Continuity.lastingFact($0, people: people) }
            for f in a.facts where !facts.contains(where: { Self.similar($0, f) }) { facts.append(f) }
            a.facts = Array(facts.prefix(14))
        }
        var now: [String] = []
        if !a.location.isEmpty { now.append("you are at " + a.location) }
        if !end.withYou.isEmpty, end.withYou.lowercased() != "nobody" { now.append("with " + end.withYou) }
        if !a.storyTime.isEmpty { now.append(a.storyTime) }
        if !now.isEmpty { a.bible = "RIGHT NOW, where the last part ended: " + now.joined(separator: ", ") + ".\n\n" + a.bible }
        a.scene = ([a.location.isEmpty ? "" : "You are at " + a.location + "."]
                   + end.people.map { "\($0.name) is \($0.at)." }).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// What happened in the earlier part, for the "Last time" recap at the start of the next one.
    private func recap(of src: Adventure) -> String {
        if let r = src.report, !r.summary.isEmpty { return clip(r.summary, 600) }
        if !src.chapters.isEmpty { return src.chapters.suffix(3).map { clip($0, 220) }.joined(separator: " ") }
        if !src.events.isEmpty { return src.events.suffix(6).map { clip($0, 140) }.joined(separator: " ") }
        return src.timeline.suffix(5).map { clip($0, 140) }.joined(separator: " ")
    }

    private func apply(_ plan: [String: Any], to a: inout Adventure, setup e: Experience, player: PlayerDetails) {
        func str(_ k: String, _ d: [String: Any]? = nil) -> String { ((d ?? plan)[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        if !str("title").isEmpty, e.title.isEmpty { a.title = str("title") }
        a.bible = str("bible").isEmpty ? e.describe + "\n\n" + e.answers(player: player) : str("bible")
        let openingPlace = str("location").isEmpty ? e.place : str("location")

        // The player
        let p = plan["player"] as? [String: Any]
        let invented = !str("name", p).isEmpty ? str("name", p) : str("player_name")
        // Nameless: the player has no name until they say one in the story, so a name the
        // architect made up is taken back out of the bible.
        let playerName = !player.name.isEmpty ? player.name : a.nameless ? "" : invented
        if a.nameless, player.name.isEmpty, !invented.isEmpty {
            var t = a
            t.playerName = invented
            t.lore = []
            a.bible = Continuity.unnamed(a.bible, in: t, playerTold: false)
        }
        a.playerName = playerName
        a.lore = [LoreEntry(name: playerName.isEmpty ? "You" : playerName, kind: .person,
                            desc: [str("desc", p), e.who, e.traits].filter { !$0.isEmpty }.joined(separator: ". "), isPlayer: true)]

        // Places, people and things
        // An experience lives in the one place it opens in; places are added when the player goes somewhere.
        for place in e.simulator ? [] : (plan["places"] as? [Any]) ?? [] {
            let d = place as? [String: Any]
            let name = (place as? String) ?? str("name", d)
            if !name.isEmpty { addLore(&a, LoreEntry(name: name, kind: .place, desc: str("desc", d))) }
        }
        a.location = Self.placeName(openingPlace, known: a.lore.filter { $0.kind == .place }.map(\.name))
        a.visit(a.location, from: "")
        if !a.location.isEmpty, !a.lore.contains(where: { $0.name.caseInsensitiveCompare(a.location) == .orderedSame }) {
            addLore(&a, LoreEntry(name: a.location, kind: .place, desc: openingPlace == a.location ? "" : openingPlace))
        } else {
            Self.enrichPlace(&a, a.location, with: openingPlace)
        }
        let cap = (a.minutes >= 30 ? 3 : 2) + 1
        var people = 0
        for item in ((plan["lore"] as? [[String: Any]]) ?? []) + ((plan["cast"] as? [[String: Any]]) ?? []) {
            let name = Self.properName(str("name", item))
            guard !name.isEmpty, name.caseInsensitiveCompare(playerName) != .orderedSame else { continue }
            let kind = item["type"] is String ? LoreEntry.kind(from: str("type", item)) : .person
            // Places come only from "places": a place the architect slipped into the lore (the
            // flower shop the speakeasy hides behind) would put a second place on a one-place map.
            if kind == .place { continue }
            if kind == .person { people += 1; if people > cap + 1 { continue } }
            let pronouns = str("pronouns", item)
            if kind == .person, !pronouns.isEmpty { a.facts.append("\(name) uses \(pronouns).") }
            let wants = str("wants", item)
            let at = addLore(&a, LoreEntry(name: name, kind: kind, desc: str("desc", item), role: str("role", item),
                                           known: kind != .person || (!a.nameless && (JSONExtract.flag(item["known"]) ?? false)), wants: wants))
            if kind == .person {
                a.lore[at].privateLife = clip(str("private", item), 240)
                if !wants.isEmpty { a.wants[name.lowercased()] = clip(wants, 140) }
            }
        }

        a.beats = ((plan["beats"] as? [Any]) ?? []).compactMap { b in
            (b as? String) ?? ((b as? [String: Any])?["beat"] as? String)
        }.map { Beat(text: $0) }
        a.roadmap = ((plan["roadmap"] as? [[String: Any]]) ?? []).compactMap { r in
            guard let g = r["goal"] as? String else { return nil }
            return Act(from: (r["from"] as? NSNumber)?.doubleValue ?? 0, to: (r["to"] as? NSNumber)?.doubleValue ?? Double(a.minutes), goal: g)
        }
        // An experience has no acts: what the player does decides what happens next.
        if e.simulator {
            a.beats = []
            a.roadmap = []
        }
        a.facts += ((plan["facts"] as? [Any]) ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }.prefix(10)
        if !a.playerPronouns.isEmpty {
            let pf = "You use \(a.playerPronouns)."
            if !a.facts.contains(where: { $0.caseInsensitiveCompare(pf) == .orderedSame }) {
                a.facts.insert(pf, at: 0)
            }
        }
        a.facts = Array(a.facts.prefix(14))
        // Author-painted realism facts & character sheets from Story Studio (WorldDossier)
        // anchor fresh/custom worlds with exact historical or technical ground truth.
        PrebuiltWorlds.applyAuthorEdits(&a, from: e)
        a.storyTime = clip(str("time"), 160)
        if let m = Continuity.minutes(in: a.storyTime) {
            a.clock = m
            a.storyTime = Continuity.storyTime(clock: m, old: a.storyTime)
        }
        a.timeline = ((plan["timeline"] as? [Any]) ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }.prefix(5).map { clip($0, 200) }
        a.whereabouts = Self.whereabouts(plan["people"]).filter { w in
            w.name.caseInsensitiveCompare(playerName) != .orderedSame && w.name.caseInsensitiveCompare("you") != .orderedSame
        }.map { w in
            // Everyone the architect places is in the opening place (the regular in the corner booth
            // is in the room, not elsewhere); "with the player" only says who the player is dealing with.
            var w = w
            w.engaged = w.here
            w.here = true
            return w
        }
        // The opening scene: the room, its props and who is in it, set before the first line so
        // the globe and the storyteller start from the same place.
        a.scene = clip(str("scene"), 280)
        let props = ((plan["things"] as? [Any]) ?? []).compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        a.things = Array(props.prefix(6)).map { clip($0, 60) }
        if !a.location.isEmpty, !a.things.isEmpty { a.placeThings[a.location.lowercased()] = a.things }
        checkPronouns(&a, texts: [a.bible, a.scene])
        // A list with one odd entry (a number, an object) kept nothing; a lone string was lost too.
        a.secrets = ((plan["secrets"] as? [Any]) ?? (plan["secrets"].map { [$0] } ?? [])).map { JSONExtract.text($0) }.filter { !$0.isEmpty }
        if !e.beats.isEmpty { a.secrets.append("Story guide: " + e.beats) }
    }

    /// Everyone the player left behind at the place they are in now is here again (not someone
    /// who walked out of it). Returns their names.
    @discardableResult
    static func rejoin(_ a: inout Adventure) -> [String] {
        var back: [String] = []
        let stored = a.rooms.first { $0.name.caseInsensitiveCompare(a.location) == .orderedSame }
            ?? a.rooms.first { Continuity.names(place: $0.name, in: a.location) && Continuity.names(place: a.location, in: $0.name) }
        for i in a.whereabouts.indices where a.whereabouts[i].here == false {
            if case .offstage = a.whereabouts[i].place { continue }
            if a.whereabouts[i].place == nil && a.whereabouts[i].at == "gone out" { continue }
            let inHere = a.whereabouts[i].place?.isIn(a.location) == true
            let arrivingHere: Bool = {
                if case .inTransit(_, let to, _) = a.whereabouts[i].place {
                    return to.caseInsensitiveCompare(a.location) == .orderedSame
                }
                return false
            }()
            let at = a.whereabouts[i].leftAt ?? ""
            let leftHere = !at.isEmpty && (at.caseInsensitiveCompare(a.location) == .orderedSame || Continuity.names(place: at, in: a.location))
            let onMap = at.isEmpty && a.whereabouts[i].place == nil && stored?.named(a.whereabouts[i].name)?.isPerson == true
            guard inHere || arrivingHere || leftHere || onMap else { continue }
            a.whereabouts[i].place = .inRoom(a.location)
            a.whereabouts[i].heading = ""
            a.whereabouts[i].errand = nil
            a.whereabouts[i].here = true
            a.whereabouts[i].engaged = false
            a.whereabouts[i].leftAt = nil
            back.append(a.whereabouts[i].name)
        }
        return back
    }

    /// Repairs present characters whose descriptive `at` field still names a different room
    /// (e.g. a tour companion whose `at` still said "in Main Bridge" after traveling to Main Engineering).
    static func syncStaleWhereaboutAt(_ a: inout Adventure) {
        let current = a.location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty else { return }
        let otherRooms = Set(
            (a.rooms.map(\.name) + a.places)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && $0 != current.lowercased() }
        )
        guard !otherRooms.isEmpty else { return }
        for i in a.whereabouts.indices where a.whereabouts[i].here != false {
            let raw = a.whereabouts[i].at.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let stripped = raw.hasPrefix("in ") ? String(raw.dropFirst(3)).trimmingCharacters(in: .whitespaces) : raw
            if otherRooms.contains(stripped) {
                a.whereabouts[i].at = "in " + current
            }
        }
    }

    /// Resolves who the player is talking to right after arriving in a different room.
    /// 1) If the player's spoken words explicitly address a single person present in this room
    ///    (e.g. `"Jack, let's splice the Fullerphone leads"`), prioritize and engage THAT local NPC.
    /// 2) Drops any stale addressee left behind in the previous room (since `TurnRouter` ran before
    ///    the room transition).
    /// 3) If a companion arrived already engaged and nobody else was explicitly addressed, populate
    ///    `to` with that engaged companion so fast fovea fires instead of the slow yes/no card gate.
    /// 4) Otherwise engages a stationed local NPC (preferring `preferredSpecialist`).
    static func resolveArrivalAddressee(
        to: String,
        alsoTo: String,
        whereabouts: [Whereabout],
        preferredSpecialist: String = "",
        input: String = "",
        parts: (did: String, said: String)? = nil,
        cast: [LoreEntry] = []
    ) -> (to: String, alsoTo: String, autoEngageIndex: Int?, explicitLocalOverride: Bool) {
        let presentList = whereabouts.enumerated().filter { $0.element.here != false }
        let present = Set(presentList.map { $0.element.name.lowercased() })
        var nextTo = present.contains(to.lowercased()) ? to : ""
        var nextAlso = present.contains(alsoTo.lowercased()) ? alsoTo : ""
        if nextTo.isEmpty, !nextAlso.isEmpty {
            nextTo = nextAlso
            nextAlso = ""
        }

        // Check if the player's arrival speech explicitly addresses a single present person by name
        // (e.g. `"Jack, let's splice..."` while entering Signals & Aid Sap).
        let spoken = TurnRouter.splitTurn(input: input, parts: parts).said
        if !spoken.isEmpty {
            let surnameCounts: [String: Int] = presentList.reduce(into: [:]) { acc, entry in
                let last = entry.element.name.split(separator: " ").last.map { $0.lowercased() } ?? ""
                if last.count >= 3 { acc[last, default: 0] += 1 }
            }
            let spokenHits = presentList.filter { _, w in
                let full = w.name
                let first = Cards.first(full)
                let last = full.split(separator: " ").last.map(String.init) ?? ""
                let matchWord: (String) -> Bool = { word in
                    guard word.count >= 3 else { return false }
                    let pat = "(?i)\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b"
                    return spoken.range(of: pat, options: .regularExpression) != nil
                }
                if matchWord(full) || matchWord(first) { return true }
                if last.count >= 3, surnameCounts[last.lowercased()] == 1, matchWord(last) { return true }
                return false
            }
            if spokenHits.count == 1 {
                let hit = spokenHits[0]
                return (hit.element.name, "", hit.offset, true)
            }
        }

        let engagedHere = presentList.first { $0.element.engaged == true }
        var autoEngageIndex: Int? = nil
        if let engagedHere {
            if nextTo.isEmpty {
                nextTo = engagedHere.element.name
            }
        } else {
            if !nextTo.isEmpty, let idx = whereabouts.firstIndex(where: { $0.here != false && $0.name.caseInsensitiveCompare(nextTo) == .orderedSame }) {
                autoEngageIndex = idx
            } else if !preferredSpecialist.isEmpty,
                      let specIdx = whereabouts.firstIndex(where: { $0.here != false && $0.name.caseInsensitiveCompare(preferredSpecialist) == .orderedSame }) {
                autoEngageIndex = specIdx
                nextTo = whereabouts[specIdx].name
            } else if let firstLocal = whereabouts.firstIndex(where: { $0.here != false }) {
                autoEngageIndex = firstLocal
                nextTo = whereabouts[firstLocal].name
            }
        }
        return (nextTo, nextAlso, autoEngageIndex, false)
    }

    /// "walter pruitt" from a model that wrote names in lower case: "Walter Pruitt". A role used
    /// as a name ("the young man") and anything already capitalised stay as they are.
    static func properName(_ n: String) -> String {
        guard n == n.lowercased(), n.rangeOfCharacter(from: .letters) != nil, !n.hasPrefix("the "), !n.hasPrefix("a "), !n.hasPrefix("an ") else { return n }
        return n.split(separator: " ").map { w in w.prefix(1).uppercased() + w.dropFirst() }.joined(separator: " ")
    }

    /// Adds an entry, or updates the one with the same name (the player's own edits always win).
    /// `lately`: the entry is news from the latest exchange, not a new description of who a person is.
    @discardableResult
    private func addLore(_ a: inout Adventure, _ e: LoreEntry, lately: Bool = false) -> Int {
        var e = e
        if e.kind == .person { e.name = Self.properName(e.name) }
        let key = e.name.lowercased()
        if let i = a.lore.firstIndex(where: { $0.name.lowercased() == key || (e.kind == .person && !e.role.isEmpty && !$0.known && $0.role.lowercased() == e.role.lowercased()) }) {
            if !a.lore[i].byPlayer {
                if !e.desc.isEmpty {
                    if lately, a.lore[i].kind == .person, !a.lore[i].desc.isEmpty {
                        // Who someone is stays; what they are up to now is kept after it.
                        let base = a.lore[i].desc.components(separatedBy: " Lately: ").first ?? a.lore[i].desc
                        a.lore[i].desc = base + " Lately: " + e.desc
                    } else {
                        a.lore[i].desc = e.desc
                    }
                }
                if !e.wants.isEmpty { a.lore[i].wants = e.wants }
                if !e.role.isEmpty, a.lore[i].role.isEmpty { a.lore[i].role = e.role }
                if a.lore[i].kind == .other { a.lore[i].kind = e.kind }
            }
            return i
        }
        a.lore.append(e)
        return a.lore.count - 1
    }

    // MARK: Editing the world (the World panel)

    func saveLore(_ e: LoreEntry) {
        guard var a = adventure else { return }
        var e = e
        e.byPlayer = true
        if let i = a.lore.firstIndex(where: { $0.id == e.id }) { a.lore[i] = e } else { a.lore.append(e) }
        if e.isPlayer { a.playerName = e.name == "You" ? "" : e.name.trimmingCharacters(in: .whitespaces) }
        a.notesStale = a.notes != nil   // so the cast agendas stop describing the old version
        adventure = a
        library.save(a)
        refreshVocabulary()
    }

    /// A person or thing edited on the map. Your edit wins: what the story keeps about them (what
    /// they are doing, how they feel, their card) is updated to match, so the next turn uses it.
    func saveThing(_ t: Thing, in roomID: UUID) {
        guard var a = adventure, let ri = a.rooms.firstIndex(where: { $0.id == roomID }) else { return }
        var r = a.rooms[ri]
        guard let i = r.index(t.id) else { return }
        let old = r.things[i]
        r.things[i] = t
        r.log.append("edit: " + t.name + " (your edit)")
        a.rooms[ri] = r
        if t.kind == .person {
            if let w = a.whereabouts.firstIndex(where: { $0.name.caseInsensitiveCompare(old.name) == .orderedSame }) {
                a.whereabouts[w].doing = t.doing
                a.whereabouts[w].name = t.name
            }
            if !t.feeling.isEmpty { a.feelings[t.name.lowercased()] = t.feeling }
        } else if t.kind == .player {
            a.carrying = t.holding
            a.feels = t.feeling
        } else if old.name != t.name {
            let key = r.name.lowercased()
            if var list = a.placeThings[key], let k = list.firstIndex(of: old.name) { list[k] = t.name; a.placeThings[key] = list }
            if let k = a.things.firstIndex(of: old.name) { a.things[k] = t.name }
        }
        adventure = a
        library.save(a)
    }

    /// Your name in this story, set from the World panel (never kept for other stories). Empty
    /// leaves you nameless until you say a name in the story.
    func setPlayerName(_ name: String) {
        guard var a = adventure else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard n != a.playerName else { return }
        a.playerName = n
        if let i = a.lore.firstIndex(where: \.isPlayer) { a.lore[i].name = n.isEmpty ? "You" : n }
        adventure = a
        library.save(a)
        refreshVocabulary()
    }

    /// Your pronouns in this story, editable from the World panel (overrides story default).
    func setPlayerPronouns(_ raw: String) {
        guard var a = adventure else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let norm = trimmed.isEmpty ? "" : (PrebuiltWorlds.inferPronouns(explicit: trimmed, ownTexts: []) ?? trimmed)
        guard norm != a.playerPronouns else { return }
        a.playerPronouns = norm
        a.facts.removeAll { $0.hasPrefix("You use ") }
        a.coreFacts.removeAll { $0.hasPrefix("You use ") }
        if !norm.isEmpty {
            let pf = "You use \(norm)."
            a.facts.insert(pf, at: 0)
            a.coreFacts.insert(pf, at: 0)
        }
        adventure = a
        library.save(a)
    }

    /// Hide names until they are said in the story (on), or let everyone go by name (off).
    func setNameless(_ on: Bool) {
        guard var a = adventure, a.nameless != on else { return }
        a.nameless = on
        adventure = a
        library.save(a)
    }

    func deleteLore(_ id: UUID) {
        guard var a = adventure else { return }
        a.lore.removeAll { $0.id == id && !$0.isPlayer }
        adventure = a
        library.save(a)
    }

    /// The whole story as plain text, for copying out to refine it. Kept short: the world as the
    /// app holds it now, then every turn with what happened behind the scenes (how the message was read, what was fetched and why, the prompt's size, and what was
    /// filed afterwards).
    /// The prompt as sent, cut down for the export: the system rules once (then "same as before"),
    /// the earlier story turns as one line with their size, the yes/no pass as one line (its marks
    /// are under WHAT MATTERS), and the moment's own block in full. What the model was sent is unchanged.
    static func compactPrompt(_ p: String, lastSystem: inout String) -> String {
        let parts = p.components(separatedBy: "\n\n").reduce(into: [String]()) { acc, piece in
            let heads = ["SYSTEM:\n", "USER:\n", "ASSISTANT:\n", "YES/NO PASS"]
            if heads.contains(where: { piece.hasPrefix($0) }) || acc.isEmpty { acc.append(piece) } else { acc[acc.count - 1] += "\n\n" + piece }
        }
        var out: [String] = []
        var history: [String] = []
        let lastUser = parts.lastIndex { $0.hasPrefix("USER:\n") }
        for (i, part) in parts.enumerated() {
            if part.hasPrefix("YES/NO PASS") {
                let items = part.components(separatedBy: "\n").filter { $0.range(of: #"^\d+\. "#, options: .regularExpression) != nil }.count
                out.append("YES/NO PASS: asked first, over \(items) card items (\(tokens(part)) tokens); its marks are under WHAT MATTERS.")
            } else if part.hasPrefix("SYSTEM:\n") {
                if let cut = part.range(of: "\n\n## RIGHT NOW\n") {
                    let rules = String(part[..<cut.lowerBound])
                    let dynamic = String(part[cut.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if rules == lastSystem {
                        out.append("SYSTEM RULES: same as above (\(tokens(rules)) tokens).\n\n" + dynamic)
                    } else {
                        out.append(part)
                        lastSystem = rules
                    }
                } else if part == lastSystem {
                    out.append("SYSTEM: the same rules as before (\(tokens(part)) tokens).")
                } else {
                    out.append(part)
                    lastSystem = part
                }
            } else if i == lastUser {
                if !history.isEmpty {
                    out.append("PLUS THE LAST \(history.count) TURNS OF THE STORY, as written above (\(history.reduce(0) { $0 + tokens($1) }) tokens).")
                    history = []
                }
                out.append(part)
            } else {
                history.append(part)
            }
        }
        return out.joined(separator: "\n\n")
    }

    /// A turn's notes, cut down for the export: WHAT MATTERS keeps only what went in (with a count
    /// of what was left out), and the rebuild leaves out answers that changed nothing.
    static func compactNotes(_ b: String) -> String {
        var out: [String] = []
        var section = ""
        var leftOut = 0
        func flushLeftOut() {
            if leftOut > 0 { out.append("  (\(leftOut) more left out)"); leftOut = 0 }
        }
        // Each heading says where it came from: the model's answers, or code reading the map.
        let labels: [(String, String)] = [
            ("LOOK:", "[MODEL ANSWERED] "), ("WHAT MATTERS", "[MODEL ANSWERED] "), ("REBUILT", "[MODEL ANSWERED] "),
            ("NAME CHECK", "[CODE] "), ("SETTLED IN CODE", "[CODE] "), ("FILED", "[CODE] "), ("THE ROOM AS TOLD", "[CODE, from the map] "),
            ("NOTES", "[CODE] "), ("PROMPT:", "[CODE] size of what was sent: "), ("TIMES", "[CODE] "), ("REFUSED", "[CODE] "),
        ]
        for raw in b.components(separatedBy: "\n") {
            var line = raw
            if !line.hasPrefix(" "), let l = labels.first(where: { line.hasPrefix($0.0) }) { line = l.1 + line }
            if !raw.hasPrefix(" ") { flushLeftOut(); section = raw }
            if section.hasPrefix("WHAT MATTERS"), line.hasPrefix("  - ") { leftOut += 1; continue }
            if section.hasPrefix("REBUILT"), line.hasPrefix("  - ") {
                let answer = line.components(separatedBy: " → ").last?.lowercased() ?? ""
                if ["nothing new", "no", "nothing", "not this turn", ""].contains(answer.trimmingCharacters(in: .whitespaces)) { continue }
            }
            out.append(line)
        }
        flushLeftOut()
        return out.joined(separator: "\n")
    }

    /// Just the conversation: the title, then what the player said and what the story said, in
    /// order. Everything behind the scenes is in the log.
    func dialogueText() -> String {
        guard let a = adventure else { return "" }
        var out = ["# " + a.title, ""]
        for t in a.transcript {
            let text = t.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            out += [(t.role == .player ? "YOU: " : "") + text, ""]
        }
        return out.joined(separator: "\n")
    }

    func storyText(prompts: Bool = false) -> String {
        guard let a = adventure else { return "" }
        var out = ["# " + a.title, ""]
        if !a.setup.feeling.isEmpty { out.append("Feeling: " + a.setup.feeling) }
        if !a.setup.goal.isEmpty { out.append("Goal: " + a.setup.goal) }
        out.append("Foveated story (read, yes/no pass, paint, lean rebuild) · " + Self.build)
        let modelLabel = (llm.loadedID ?? UserDefaults.standard.string(forKey: "selectedModel") ?? "none").components(separatedBy: "/").last ?? "none"
        out.append("Model: \(modelLabel) · Voice: \(narrator.voiceSummary) · Read aloud: \(narrate ? "on" : "off") · Character voices: \(VoiceCast.enabled ? "on" : "off")")
        let qs: [String] = questionLogFor == a.id ? questionLog : []
        if !qs.isEmpty {
            var perTurn: [String: Int] = [:]
            var order: [String] = []
            for q in qs {
                let k = String(q.prefix { $0 != "·" }).replacingOccurrences(of: "[", with: "").trimmingCharacters(in: .whitespaces)
                if perTurn[k] == nil { order.append(k) }
                perTurn[k, default: 0] += 1
            }
            out.append("Questions asked this session: \(qs.count) (" + order.map { $0 + ": \(perTurn[$0] ?? 0)" }.joined(separator: ", ") + "); every one is listed at the end")
        }
        out += ["", "## Premise (the storyteller's only standing view of the story)", Cards.premise(a)]
        out += ["", "## The world the app holds"]
        let names = a.nameless
        for p in a.lore where p.kind == .person && !p.isPlayer {
            let w = a.whereabouts.first { Cards.card(for: $0, in: a)?.id == p.id }
            let state = w.map { $0.here == false ? "elsewhere" : $0.engaged == true ? "with you" : "in the room" } ?? "not placed"
            let facts = Cards.facts(about: p, in: a).count
            let role: String = p.role.isEmpty ? "" : " (\(p.role))"
            let hidden: String = names && !p.known && !p.byPlayer ? " [name not said yet]" : ""
            let spot: String = w.map { ww in
                if ww.here == false { return ", " + CastMap.locationDescription(for: ww, in: a) }
                return ", " + Continuity.placed(ww.at)
            } ?? ""
            let filed: String = facts == 0 ? "" : facts == 1 ? " · 1 fact on file" : " · \(facts) facts on file"
            out.append("- \(p.name)\(role)\(hidden): \(state)\(spot)\(filed)")
            if !p.privateLife.isEmpty { out.append("  kept from you until you ask: " + clip(p.privateLife, 160)) }
            if !p.ties.isEmpty { out.append("  how they know the others (unsaid): " + clip(p.ties, 200)) }
        }
        let placeCards = a.lore.filter { $0.kind == .place }.map(\.name)
        if !placeCards.isEmpty { out.append("- Place cards: " + placeCards.joined(separator: ", ")) }
        let items = a.lore.filter { $0.kind == .item || $0.kind == .faction || $0.kind == .other }.map(\.name)
        if !items.isEmpty { out.append("- Other cards: " + items.joined(separator: ", ")) }
        out.append("- Now: " + (a.location.isEmpty ? "on the move" : a.location) + (a.storyTime.isEmpty ? "" : " · " + a.storyTime))
        if !a.carrying.isEmpty { out.append("- You have: " + a.carrying.joined(separator: "; ")) }
        if !a.feels.isEmpty { out.append("- You feel: " + a.feels) }
        if !a.progress.isEmpty { out.append("- Toward the goal: " + a.progress.joined(separator: " · ")) }
        if !a.activeThreads.isEmpty { out.append("- Active threads: " + a.activeThreads.joined(separator: " · ")) }
        let here = Cards.props(a)
        if !here.isEmpty { out.append("- Props here: " + here.joined(separator: "; ")) }
        let ledgerLines = a.ledger.markdownLines(at: a.clock)
        if !ledgerLines.isEmpty {
            out += ["", "## Director's Ledger"] + ledgerLines
        }
        if let board = a.caseBoard {
            out += ["", "## Story Poles Blueprint", board.blueprintMarkdown(currentRoom: a.location)]
        }
        if !a.facts.isEmpty { out += ["", "## Facts on file (\(a.facts.count); each reply gets only the ones it needs)"] + a.facts.map { "- " + $0 } }
        let castMapLines = CastMap.exportLines(in: a)
        if !castMapLines.isEmpty {
            out += ["", "## Cast Map (above the rooms; every character is accounted for)"] + castMapLines
        }
        for r in a.rooms {
            out += ["", "## Room: " + r.name + " (\(r.type), \(r.width) × \(r.depth) m" + (r.id == a.roomID ? ", you are here" : "") + ")",
                    "```", RoomGrid.ascii(r), "```"]
            if !r.log.isEmpty { out += ["How it was built and changed:"] + r.log.suffix(30).map { "- " + RoomMapView.logText($0) } }
        }
        // The full trace, when it is on: one log, in order, with times, instead of the sections.
        if prompts, Self.tracing, traceFor == a.id, !traceLog.isEmpty {
            out += ["", "## Full trace", "",
                    "Every step in order, [mm:ss] from the start, grouped into phases (┌ … └ with each phase's model questions and time):",
                    "🤖 MODEL ASKED = a question to the on-device model, with ◀ ANSWER under it · ⚙️ CODE = worked out in code, no model",
                    "💾 SAVED TO CARD = written to a person's or the story's card · 📍 MAP = placed, moved or changed on the map",
                    "📝 PROMPT SENT TO THE STORYTELLER = exactly what the reply was written from · ℹ️ NOTE = what the turn settled · 🚩 FLAGGED = needs a look",
                    "############ = what you said and what the story said", ""]
            out += traceLog
            if !tracePhase.isEmpty { out.append(String(format: "└── %@ still open: %d model question%@ so far", tracePhase, tracePhaseAsks, tracePhaseAsks == 1 ? "" : "s")) }
            if let said = pendingInput, !said.isEmpty { out += ["", "(STILL RUNNING when copied" + (stage.isEmpty ? "" : ": " + stage) + ")"] }
            if !streaming.isEmpty { out += ["", "STORY (so far):", streaming] }
            if !rebuildStep.isEmpty { out += ["(rebuild still running when copied: " + rebuildStep + ")"] }
            return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        out += ["", "## The story", ""]
        let me = a.playerName.isEmpty ? "YOU" : a.playerName.uppercased()
        var lastSystem = ""
        for t in a.transcript {
            if let b = t.before, !b.isEmpty { out += [Self.compactNotes(b), ""] }
            out.append((t.role == .player ? me : "GAME MASTER") + ":\n" + t.text)
            out.append("")
            if let b = t.after, !b.isEmpty { out += [Self.compactNotes(b), ""] }
            if prompts, let p = t.prompt, !p.isEmpty {
                out += ["[SENT TO THE MODEL] the prompt for this reply (only what is new this turn):", "<<<", Self.compactPrompt(p, lastSystem: &lastSystem), ">>>", ""]
            }
        }
        // Copied while a turn is still running: what the player said, and how far it got, so the
        // export never silently stops a turn short.
        if let said = pendingInput, !said.isEmpty, a.transcript.last(where: { $0.role == .player })?.text != said {
            out += [me + ":\n" + said, ""]
            var now = "STILL RUNNING when copied"
            if !stage.isEmpty { now += ": " + stage }
            out.append("(" + now + ")")
            if !streaming.isEmpty { out += ["", "GAME MASTER (so far):\n" + streaming] }
            out.append("")
        }
        if !rebuildStep.isEmpty { out += ["(The rebuild after the last reply was still running when copied: " + rebuildStep + ")", ""] }
        if !qs.isEmpty { out += ["", "## Every question asked, in order (\(qs.count))"] + qs.enumerated().map { "\($0.offset + 1). " + $0.element } }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Playing

    func send(_ text: String) {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !busy, let a = adventure, !a.ended else { return }
        let storyID = a.id
        let countBefore = a.transcript.count
        dictation.stop()
        dictation.clear()
        restoredInput = nil
        pendingIntent = nil
        if Self.soundsLikeCrisis(input) { showSupport = true }

        // If parts were already split (Separate Action & Say boxes, two-step hands-free, or
        // confirmed intent card), proceed straight to the turn. Otherwise run Smart Single-Box
        // parsing: 0 ms deterministic fast-path first, escalating to the local model ONLY when
        // mixed or genuinely ambiguous.
        let needsAIAnalysis: Bool
        var preparedInput = input
        if pendingParts != nil {
            needsAIAnalysis = false
            if lastTurnIntentNote.isEmpty { lastTurnIntentNote = "split:explicit" }
        } else if let fast = TurnRouter.fastParseSingleTurn(input) {
            needsAIAnalysis = false
            pendingParts = (fast.did, fast.said)
            pendingSayThenDo = (fast.order == .sayThenDo)
            preparedInput = fast.engineInput
            lastTurnIntentNote = "fast:\(fast.confidence.rawValue)(\(fast.order.rawValue)) did=\(fast.hasDid) said=\(fast.hasSaid)"
            trace("CODE", "Single-box fast parse → \(fast.formattedDisplay) [\(fast.reason)]")
        } else {
            needsAIAnalysis = true
        }

        busy = true
        if !needsAIAnalysis {
            pendingInput = preparedInput   // shown at once, while the Game Master finishes its review
        } else {
            analyzingIntent = true
            stage = "Reading your turn"
        }
        taskGeneration &+= 1
        let gen = taskGeneration
        currentTask = Task {
            var turnInput = preparedInput
            var pausedForConfirm = false
            defer {
                if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                    busy = false
                    analyzingIntent = false
                    pendingInput = nil
                    currentTask = nil
                    if pausedForConfirm {
                        stage = ""
                        if handsFree {
                            Task { @MainActor in self.listenIfReady() }
                        }
                    } else if !AppActivity.shared.inBackground, interruptedTurn != nil {
                        // Race-free auto-resume: if the app already returned to foreground while `runTurn`
                        // was unwinding an `LLMError.interrupted`, resume right now.
                        Task { @MainActor in self.resumeAfterBackground() }
                    }
                }
            }
            if needsAIAnalysis {
                let intent = await analyzeSingleTurn(input, in: a)
                if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                    analyzingIntent = false
                }
                guard !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) else {
                    if Self.canRollbackAdventure(snapshotID: storyID, currentAdventureID: adventure?.id, taskGen: gen, currentGen: taskGeneration, hasActiveTask: currentTask != nil) {
                        restoredInput = input
                    }
                    return
                }
                lastTurnIntentNote = "ai:\(intent.confidence.rawValue)(\(intent.order.rawValue)) did=\(intent.hasDid) said=\(intent.hasSaid)"
                trace("CODE", "Single-box AI parse [\(intent.confidence.rawValue)] → \(intent.formattedDisplay)" + (intent.reason.isEmpty ? "" : " (\(intent.reason))"))
                if intent.confidence == .low && !suppressIntentConfirmation {
                    pendingIntent = intent
                    pausedForConfirm = true
                    return
                }
                pendingParts = (intent.did, intent.said)
                pendingSayThenDo = (intent.order == .sayThenDo)
                turnInput = intent.engineInput
                pendingInput = turnInput
            }
            await runTurn(input: turnInput, hidden: false, taskGen: gen)
            // If a user-visible turn cancelled or rolled back without queuing an auto-resume,
            // log why and hand their message back to the composer so dictated text is never lost.
            if Self.canRollbackAdventure(snapshotID: storyID, currentAdventureID: adventure?.id, taskGen: gen, currentGen: taskGeneration, hasActiveTask: currentTask != nil),
               let cur = adventure, cur.id == storyID, cur.transcript.count <= countBefore, interruptedTurn == nil {
                if Task.isCancelled {
                    trace("FLAGGED", "Turn cancelled before reply — restored your message to the composer")
                }
                restoredInput = turnInput
            }
        }
    }

    /// Tiny context-aware local LLM call used ONLY when a single-box turn mixes narration + speech
    /// or has genuinely ambiguous phrasing (e.g. `"I'm heading to engineering"`).
    private func analyzeSingleTurn(_ input: String, in a: Adventure) async -> TurnRouter.ParsedTurnIntent {
        let lastGM = a.transcript.last(where: { $0.role == .gm })?.text ?? ""
        let q = TurnRouter.singleTurnIntentPrompt(in: a, input: input, lastReply: lastGM)
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: q,
            options: .init(
                maxTokens: 280,
                temperature: 0.05,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.turnIntent
            )
        )) ?? ""
        noteQ("turn", "Single-box intent split", raw, since: q0)
        return TurnRouter.parseSingleTurnIntent(raw, originalInput: input)
    }

    /// Words that may mean the player themselves is thinking of suicide or self-harm (not a
    /// character in the story): "I want to kill myself", "I don't want to live anymore".
    static func soundsLikeCrisis(_ text: String) -> Bool {
        let p = #"(?i)\b(suicid\w*|kill(ing)? myself|hurt(ing)? myself|harm(ing)? myself|cut(ting)? myself|self[- ]harm\w*|end(ing)? (it all|my life|my own life)|take my (own )?life|want(ed)? to die|wish i (was|were) dead|better off dead|(don'?t|do not) want to (live|be alive|exist|be here)( any ?more)?|no reason to live|i can'?t go on (like this|any ?more))\b"#
        return text.range(of: p, options: .regularExpression) != nil
    }

    /// Back in the foreground: a reply that was cut off by leaving the app is written again.
    func resumeAfterBackground() {
        guard let t = interruptedTurn, let a = adventure, !busy else { return }
        let storyID = a.id
        let countBefore = a.transcript.count
        interruptedTurn = nil
        busy = true
        if !t.hidden { pendingInput = t.input }
        taskGeneration &+= 1
        let gen = taskGeneration
        currentTask = Task {
            defer {
                if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                    busy = false
                    pendingInput = nil
                    currentTask = nil
                    if !AppActivity.shared.inBackground, interruptedTurn != nil {
                        Task { @MainActor in self.resumeAfterBackground() }
                    }
                }
            }
            await runTurn(input: t.input, hidden: t.hidden, forceFinal: t.forceFinal, taskGen: gen)
            if t.hidden, Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                building = false
                forge?.close()
            }
            if !t.hidden,
               Self.canRollbackAdventure(snapshotID: storyID, currentAdventureID: adventure?.id, taskGen: gen, currentGen: taskGeneration, hasActiveTask: currentTask != nil),
               let cur = adventure, cur.id == storyID, cur.transcript.count <= countBefore, interruptedTurn == nil {
                restoredInput = t.input
            }
        }
    }

    /// Asks the Game Master to wrap up now, with a final reply (or marks complete immediately if the guided mission already resolved).
    func endNow() {
        guard var a = adventure, !a.ended, !busy else { return }
        a.minutes = max(1, Int(a.elapsed / 60))
        a.left = 0
        if a.caseBoard?.resolved == true {
            stopAll()
            a.ended = true
            adventure = a
            library.save(a)
            return
        }
        adventure = a
        busy = true
        taskGeneration &+= 1
        let gen = taskGeneration
        currentTask = Task {
            defer {
                if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                    busy = false
                    currentTask = nil
                }
            }
            await runTurn(input: "(The player wants to end the story now. Bring it to its ending in this reply.)", hidden: false, forceFinal: true, taskGen: gen)
        }
    }

    /// Marks a resolved guided mission as finished, saves it to the Library, and returns cleanly to Home.
    func completeAndClose() {
        memoryJob?.cancel()
        stopAll()
        AmbientSoundscape.shared.stop()
        handsFree = false
        if var a = adventure {
            a.minutes = max(1, Int(a.elapsed / 60))
            a.left = 0
            a.ended = true
            if a.caseBoard != nil { a.caseBoard?.resolved = true }
            library.save(a)
        }
        adventure = nil
    }

    func undo() {
        guard let snap = undoSnapshot, !busy else { return }
        stopAll()
        adventure = snap
        undoSnapshot = nil
        library.save(snap)
    }

    func editBible(_ text: String) {
        guard var a = adventure else { return }
        a.bible = text
        a.notesStale = a.notes != nil
        adventure = a
        library.save(a)
    }

    /// Live Director control: pushes the global clock forward, ticks deadlines, and queues any
    /// newly reached scheduled events for immediate reaction on the next turn.
    func advanceWorldClock(by minutes: Int) {
        guard minutes > 0, var a = adventure, let c = a.clock else { return }
        let next = c + minutes
        a.clock = next
        a.storyTime = Continuity.storyTime(clock: next, old: a.storyTime)
        _ = a.ledger.tick(at: next)
        adventure = a
        library.save(a)
    }

    /// Live Director control: arms/disarms a reactive NPC trigger during playtesting.
    func toggleTrigger(id: String) {
        guard var a = adventure,
              let idx = a.ledger.triggers.firstIndex(where: { $0.id == id }) else { return }
        a.ledger.triggers[idx].enabled.toggle()
        if a.ledger.triggers[idx].enabled {
            a.ledger.triggers[idx].fired = false
        }
        adventure = a
        library.save(a)
    }

    /// Kept free in every prompt, because token counts here are estimates.
    static let safetyTokens = 96
    /// A talk turn's word-for-word history: the last 8 messages (4 full exchanges), up to ~950 tokens.
    /// Older turns with that partner are folded into `Adventure.talkSummary` by the rebuild so 4B stays sharp.
    static let talkWindow = 8
    static let talkWindowTokens = 950
    /// In-room physical turns keep up to 6 messages so picking up a glass or shifting seats
    /// never wipes out the conversation without bloating the 4K context window.
    static let roomWindow = 6
    /// The most the rules, bible and briefing can be squeezed (see `systemPrompt` and `briefingText`).
    static let tightest = 3
    /// Shown in the story export, so a playthrough can be matched to the code that ran it.
    static let build = "build 2026-12-18-ai-polish-v64"

    /// Rejects bland, generic atmosphere filler that small models sometimes write into `between`
    /// (e.g., "You felt a shift in tone", "You experienced a quiet intensity") so `between` and
    /// `sharedMoments` store only concrete shared actions, confessions, promises, and turning points.
    static func isVagueBetweenFiller(_ s: String) -> Bool {
        let low = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fillerPat = #"^you\s+(?:felt|sensed|noticed|experienced|shared)\s+(?:a\s+|an\s+|the\s+)?(?:slight\s+|subtle\s+|quiet\s+|brief\s+|momentary\s+|palpable\s+)?(?:shift|change|tension|intensity|atmosphere|mood|silence|pause|undercurrent|air)\b"#
        return low.range(of: fillerPat, options: .regularExpression) != nil
    }

    /// Formats a concrete shared moment for `Adventure.sharedMoments`, prepending the room name
    /// when not already present so later recall remembers both what happened and where.
    static func formatSharedMoment(_ line: String, location: String) -> String {
        let clean = line.trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
        let loc = location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !loc.isEmpty, !clean.lowercased().contains(loc.lowercased()) else { return clean }
        return "In \(loc): \(clean)"
    }

    /// Resolves a `What changed?` `from`/`to` holder label tolerantly, stripping parenthetical notes
    /// like `"Commander T'Seva (resting on armrest)"` so a character adjusting their grip on a held
    /// prop never accidentally wipes it from their hands.
    static func resolvePropHolder(_ raw: String, holders: [String]) -> String? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let base = (clean.components(separatedBy: "(").first ?? clean)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let low = base.lowercased()
        if low == "you" || low == "player" || low == "the player" {
            return "you"
        }
        if let exact = holders.first(where: { $0.caseInsensitiveCompare(base) == .orderedSame }) {
            return exact
        }
        let baseFirst = Cards.first(base).lowercased()
        if !baseFirst.isEmpty,
           let byFirst = holders.first(where: {
               Cards.first($0).lowercased() == baseFirst || $0.lowercased().contains(low) || low.contains($0.lowercased())
           }) {
            return byFirst
        }
        return nil
    }

    /// True only when a `moved.to` label explicitly names the room or a physical surface (setting an item down).
    static func isRoomDropTarget(_ raw: String) -> Bool {
        let low = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !low.isEmpty else { return false }
        let exact: Set<String> = ["the room", "room", "floor", "ground", "table", "desk", "bar", "counter", "console", "shelf", "surface", "armrest", "seat", "chair", "bench"]
        if exact.contains(low) { return true }
        return low.hasPrefix("the ") || low.hasPrefix("on ") || low.hasPrefix("onto ")
    }

    /// Waits while a neural voice is still making speech, so background thinking never makes the
    /// narrator stop mid-sentence waiting for the GPU (at most a minute and a half).
    private func waitForVoice() async {
        var waited = 0.0
        while narrator.synthesizing, waited < 90, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            waited += 0.5
        }
    }

    /// The set-up's hard limits, for the Game Master and its reviews.
    private func limitsText(_ a: Adventure) -> String {
        var l: [String] = []
        if !a.setup.who.isEmpty { l.append("The player character: " + a.setup.who + (a.setup.traits.isEmpty ? "" : ". " + a.setup.traits)) }
        if !a.setup.avoid.isEmpty { l.append("The player asked: " + a.setup.avoid) }
        if a.setup.simulator { l.append("This is an experience with no threat, danger, villain or mystery.") }
        return l.map { "- " + $0 }.joined(separator: "\n")
    }

    private func factsText(_ a: Adventure) -> String {
        var s = ""
        // Facts tied to a place the player has left stay there, so its gramophone doesn't follow them.
        let facts = a.facts.filter { !Continuity.elsewhereFact($0, in: a) }
        if !facts.isEmpty { s += "FACTS (always true):\n" + facts.map { "- " + $0 }.joined(separator: "\n") }
        if !a.fixes.isEmpty { s += (s.isEmpty ? "" : "\n") + "SLIPS TO CORRECT FROM NOW ON (the true version):\n" + a.fixes.map { "- " + $0 }.joined(separator: "\n") }
        return s
    }

    // MARK: The grounded engine: read, fetch, paint, file

    /// How the player's new message was read: fixed choices, checked against what exists.
    struct PlayerRead {
        var to = ""          // a cast member's name, or "" for nobody
        var alsoTo = ""      // a second person addressed or invited with them ("both of you"), or ""
        var going = ""       // "" for staying, a known place, or "somewhere new"
        var newPlace = ""    // going somewhere new: its name, from the message
        var takes = ""       // what the player picks up or takes, in the read's words
        var putsDown = ""    // what the player puts down or gives away
        var spot = ""        // where in the place the player moves to
        var tells = ""       // what the player tells about themselves ("your name is Robert")
        var body = ""        // a change to the player's body ("sitting", "coat off")
        var feels = ""       // how the player says they feel
        var goalStep = ""    // what the player's own message does toward the goal
        /// The plan for the person faced, filled in by the same form as the look (one call, not two).
        var plan: [String: String] = [:]
        var looks: [Looks.Look] = []   // what the read asked to look up
        var answer = ""
        var beat = ""
        var does = ""        // the player's own action, restated: what the reply turns on
        var dropped = ""     // why the reader's next beat was not used, for the export
    }

    /// What both read questions see first (the same text, so llama.cpp reads it only once): the
    /// place, the names that exist, the end of the last reply and the player's new message.
    private func readContext(_ a: Adventure, input: String) -> String {
        let here = a.location
        let places = a.places.filter { $0.caseInsensitiveCompare(here) != .orderedSame }.suffix(5).map { $0 }
        let menu = Cards.menu(a, input: input)
        func state(_ name: String) -> String {
            guard let w = a.whereabouts.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return "" }
            return w.here == false ? " [elsewhere]" : w.engaged == true ? " [with the player]" : " [in the place]"
        }
        var prompt = Prompts.readIntro + "\n\nFEELING: " + (a.setup.feeling.isEmpty ? "what the player came for" : a.setup.feeling)
        prompt += "\nTHE PLAYER IS IN: " + (here.isEmpty ? "(unnamed place)" : here)
        if !places.isEmpty { prompt += "\nOTHER PLACES: " + places.joined(separator: "; ") }
        let people: [String] = a.cast.map { $0.name + ($0.role.isEmpty ? "" : " (\($0.role))") + state($0.name) }
        prompt += "\nPEOPLE: " + (people.isEmpty ? "(none)" : people.joined(separator: "; "))
        // Who the player was already talking to: the read keeps them unless the player turns away.
        let talking: [String] = a.whereabouts.filter { $0.here != false && $0.engaged == true }.compactMap { w in
            Cards.card(for: w, in: a).map { $0.name + ($0.role.isEmpty ? "" : " (" + $0.role + ")") }
        }
        prompt += "\nTALKING WITH NOW: " + (talking.isEmpty ? "nobody yet" : talking.joined(separator: ", "))
        if !menu.isEmpty { prompt += "\nCARDS: " + menu.joined(separator: "; ") }
        let played = a.elapsed / 60
        if let act = a.roadmap.first(where: { played >= $0.from && played <= $0.to }) ?? a.roadmap.first(where: { played < $0.to }) {
            prompt += "\nTHE STORY IS HEADING TOWARD (only if the player goes along): " + clip(act.goal, 220)
        }
        if let last = a.transcript.dropLast().last(where: { $0.role == .gm }) {
            prompt += "\n\nTHE STORY JUST SAID (already answered; context only):\n" + clip("…" + String(last.text.suffix(400)), 420)
        }
        if let p = partsThisTurn {
            prompt += "\n\nTHE PLAYER'S NEW MESSAGE, in two parts:"
            prompt += "\nACTION OR WHAT HAPPENS (silent: what they physically do, or something they say happens, like someone arriving; the only part that can move them, turn them to someone or pick something up): " + (p.did.isEmpty ? "(none: they stay as they are, facing who they face)" : clip(p.did, 400))
            prompt += "\nSAID ALOUD (spoken words to who they face, never an action): " + (p.said.isEmpty ? "(nothing)" : "\"" + clip(p.said, 400) + "\"")
        } else {
            prompt += "\n\nTHE PLAYER'S NEW MESSAGE: " + clip(input, 800)
        }
        return prompt
    }


    /// Parses the AI scene-transition director's JSON flexibly (MLX ignores GBNF grammars) and
    /// enforces hard invariants: never move to the room you're already in, never let a "return"
    /// invent an unvisited room (promote to `.newPlace`), and map `with_you` to real present cast.
    static func parseSceneTransition(_ raw: String, currentLocation: String, visitedPlaces: [String], presentPeople: [String], cast: [LoreEntry] = [], startingRoom: String = "") -> SceneTransition? {
        guard let obj = JSONExtract.object(raw) ?? {
            let s = Self.salvageJSON(raw)
            return s.isEmpty ? nil : s
        }() else { return nil }
        let m = JSONExtract.plainKeys(obj)
        let moveRaw = JSONExtract.text(m["move"]).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        var mode: SceneTransition.Mode
        if moveRaw.hasPrefix("ret") || moveRaw.hasPrefix("back") {
            mode = .returning
        } else if moveRaw.hasPrefix("new") || moveRaw == "leave" || moveRaw == "go" || moveRaw == "enter" {
            mode = .newPlace
        } else if moveRaw.hasPrefix("stay") || moveRaw == "no" || moveRaw == "here" || moveRaw.isEmpty {
            mode = .stay
        } else {
            mode = .stay
        }

        func bare(_ s: String) -> String {
            let l = s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,\"'\n"))
            return l.hasPrefix("the ") ? String(l.dropFirst(4)) : l
        }
        let trim = CharacterSet(charactersIn: " .,\"'\n")
        var place = JSONExtract.text(m["place"]).trimmingCharacters(in: trim)
        if let paren = place.range(of: " (") {
            place = String(place[..<paren.lowerBound]).trimmingCharacters(in: trim)
        }
        let junkPlaces: Set<String> = [
            "", "stay", "stays", "staying", "here", "none", "no", "empty", "n/a",
            "other", "somewhere", "somewhere new", "somewhere else", "elsewhere",
            "another place", "another room", "new place", "change of scenery",
            "current", "current scene"
        ]
        if junkPlaces.contains(place.lowercased()) || Self.echoesPrompt(place) { place = "" }

        // Resolve relative return placeholders ("STARTING ROOM", "PREVIOUS ROOM", "where I started", "back inside")
        // to the real visited/starting room so 4B never invents a blank phantom room literally named "STARTING ROOM".
        let lowPlace = bare(place)
        let startingPlaceholders: Set<String> = ["starting room", "start room", "first room", "original room", "where i started", "where we started", "where you started", "start", "beginning"]
        let previousPlaceholders: Set<String> = ["previous room", "last room", "prior room", "back inside", "inside", "back in"]
        if startingPlaceholders.contains(lowPlace) {
            let resolvedStart = !startingRoom.isEmpty && bare(startingRoom) != bare(currentLocation)
                ? startingRoom
                : (visitedPlaces.last ?? visitedPlaces.first ?? "")
            if !resolvedStart.isEmpty {
                place = resolvedStart
                mode = .returning
            } else {
                return SceneTransition(mode: .stay)
            }
        } else if previousPlaceholders.contains(lowPlace) {
            if let prev = visitedPlaces.first, !prev.isEmpty {
                place = prev
                mode = .returning
            } else if !startingRoom.isEmpty, bare(startingRoom) != bare(currentLocation) {
                place = startingRoom
                mode = .returning
            } else {
                return SceneTransition(mode: .stay)
            }
        }

        let hereBare = bare(currentLocation)
        if !place.isEmpty, bare(place) == hereBare {
            return SceneTransition(mode: .stay)
        }

        func matchVisited(_ candidate: String) -> String? {
            guard !candidate.isEmpty else { return nil }
            let exact = Looks.place(candidate, in: visitedPlaces)
            if !exact.isEmpty { return exact }
            let cb = bare(candidate)
            if let direct = visitedPlaces.first(where: { bare($0) == cb }) { return direct }
            return nil
        }

        switch mode {
        case .stay:
            place = ""
        case .returning:
            if let matched = matchVisited(place) {
                place = matched
            } else if !place.isEmpty {
                // Model said "return" but named a brand-new destination (e.g. "The Corner Restaurant")
                // that is NOT in visitedPlaces: treat as a new place rather than snapping back!
                mode = .newPlace
                place = Self.ownPlace(place)
            } else if visitedPlaces.count == 1 {
                place = visitedPlaces[0]
            } else {
                mode = .stay
                place = ""
            }
        case .newPlace:
            if place.isEmpty {
                mode = .stay
            } else if let matched = matchVisited(place) {
                // The destination actually matches an already-visited place on the map.
                mode = .returning
                place = matched
            } else {
                place = Self.ownPlace(place)
            }
        }

        var roomType = JSONExtract.text(m["type"]).lowercased().trimmingCharacters(in: trim)
        if !RoomBuilder.types.contains(roomType) {
            roomType = mode == .newPlace ? RoomBuilder.type(for: place) : ""
        }
        var indoors: Bool? = nil
        if mode == .newPlace {
            if let flag = JSONExtract.flag(m["indoors"]) {
                indoors = flag
            } else {
                let indRaw = JSONExtract.text(m["indoors"]).lowercased()
                if indRaw.contains("indoor") || indRaw.contains("inside") { indoors = true }
                else if indRaw.contains("outdoor") || indRaw.contains("outside") || indRaw.contains("open") { indoors = false }
            }
            let reconciled = RoomBuilder.reconcileIndoorOutdoor(place: place, roomType: roomType, indoors: indoors)
            roomType = reconciled.roomType
            indoors = reconciled.indoors
        }

        let rawList: [String]
        if let arr = m["with_you"] as? [Any] {
            rawList = arr.compactMap { ($0 as? String)?.trimmingCharacters(in: trim) }
        } else {
            let single = JSONExtract.text(m["with_you"])
            rawList = single.isEmpty ? [] : single.components(separatedBy: CharacterSet(charactersIn: ",;")).map { $0.trimmingCharacters(in: trim) }
        }
        let companions = Self.resolveCompanionEntries(rawList: rawList, presentPeople: presentPeople, cast: cast)
        let togetherFlag = JSONExtract.flag(m["together"]) ?? JSONExtract.text(m["together"]).lowercased().hasPrefix("y")
        let together = togetherFlag && !companions.isEmpty

        return SceneTransition(mode: mode, place: place, roomType: roomType, indoors: indoors, companions: companions, together: together)
    }

    /// Strips raw grid dimension strings ("12 by 8 meters", "about 6m x 4m", "a few metres wide")
    /// from AI-generated `place_desc` / `inside` lines so measurements never leak into story prose.
    static func stripMeasurements(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let patterns = [
            #"(?i),?\s*(?:measuring|roughly|about|around|approximately)?\s*\b\d+(?:\.\d+)?\s*(?:by|x|×)\s*\d+(?:\.\d+)?\s*(?:metres?|meters?|m|feet|ft)\b(?:[,\s]+(?:wide|long|deep|across))?"#,
            #"(?i)\b(?:a few|several|\d+(?:\.\d+)?)\s*(?:metres?|meters?)\b(?:\s*(?:wide|long|deep|across|away))?"#
        ]
        for pat in patterns {
            s = s.replacingOccurrences(of: pat, with: "", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+([,.;:])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #",\s*\."#, with: ".", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }

    /// Maps raw companion entries from LLM JSON (names, roles, titles, or group words like
    /// "everyone" / "the retired shipwright" / "my commanding officer") to canonical present cast names.
    static func resolveCompanionEntries(rawList: [String], presentPeople: [String], cast: [LoreEntry] = []) -> [String] {
        let trim = CharacterSet(charactersIn: " .,\"'\n")
        let presentCast = cast.filter { c in
            !c.isPlayer && presentPeople.contains(where: { $0.caseInsensitiveCompare(c.name) == .orderedSame })
        }
        func resolveOne(_ rawEntry: String) -> [String] {
            let clean = (rawEntry.components(separatedBy: "(").first ?? rawEntry).trimmingCharacters(in: trim)
            let low = clean.lowercased()
                .replacingOccurrences(of: #"^(?:the|a|an|my|your|our)\s+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !low.isEmpty, !["nobody", "none", "alone", "no one", "n/a", "null", "empty"].contains(low) else { return [] }
            if ["everyone", "everybody", "all", "all of us", "all of you", "both", "both of you", "crew", "whole crew"].contains(low) {
                return presentPeople
            }
            let byName = Looks.person(clean, in: presentPeople)
            if !byName.isEmpty {
                let tokens = low.split(separator: " ").map(String.init)
                let byFirst = Cards.first(byName).lowercased()
                let isMashup = tokens.count >= 2 && tokens[0].count >= 3 && tokens[0] != byFirst
                    && cast.contains { !$0.isPlayer && $0.name.caseInsensitiveCompare(byName) != .orderedSame && Cards.first($0.name).lowercased() == tokens[0] }
                if !isMashup { return [byName] }
                return []
            }
            if !presentCast.isEmpty, low.count >= 2 {
                let roleHits = presentCast.filter { c in
                    let role = Continuity.roleLabel(c.role).lowercased()
                        .replacingOccurrences(of: #"^(?:the|a|an|my|your|our)\s+"#, with: "", options: .regularExpression)
                    let roleHead = role.split(separator: " ").last.map(String.init) ?? ""
                    return (!role.isEmpty && (role == low || role.contains(low) || low.contains(role)))
                        || (roleHead.count >= 4 && (low == roleHead || low.hasSuffix(" " + roleHead)))
                }
                if roleHits.count == 1 { return [roleHits[0].name] }
                if low.contains("commanding officer") || low.contains("first officer") || low == "commander" || low == "xo" {
                    let officerHits = presentCast.filter { c in
                        c.name.lowercased().contains("commander") || c.role.lowercased().contains("first officer")
                    }
                    if let first = officerHits.first { return [first.name] }
                }
            }
            return []
        }
        var companions: [String] = []
        for entry in rawList {
            for matched in resolveOne(entry) where !companions.contains(where: { $0.caseInsensitiveCompare(matched) == .orderedSame }) {
                companions.append(matched)
            }
        }
        return companions
    }

    /// Dedicated tiny AI-first companion prompt (runs ONLY when leaving a room that has NPCs present):
    /// resolves who leaves WITH the player from any natural phrasing (name, role, pronoun, or group).
    /// True when a character card explicitly defines this NPC as a dedicated companion who walks
    /// beside the player from room to room throughout the tour/story (e.g. Commander Vesper Hale).
    static func isTourCompanion(_ card: LoreEntry) -> Bool {
        let tourPat = #"(?i)\b(walk(?:s|ing)?\s+(?:beside|at\s+your\s+side|with\s+(?:you|the\s+captain)\s+from\s+room)|at\s+your\s+side\s+through|through\s+the\s+whole\s+tour|entire\s+tour|tour\s+companion|accompan(?:y|ies|ying)\s+(?:you|the\s+captain))\b"#
        let bio = card.wants + " " + card.ties
        return bio.range(of: tourPat, options: .regularExpression) != nil
    }

    static func companionPrompt(currentLocation: String, destination: String, input: String, presentCards: [LoreEntry], engagedNames: [String], destinationPeople: [String] = [], lastReply: String = "") -> String {
        let roster = presentCards.map { c -> String in
            let role = c.role.isEmpty ? "" : " (\(Continuity.roleLabel(c.role)))"
            var tags: [String] = []
            if isTourCompanion(c) { tags.append("your tour companion") }
            if engagedNames.contains(where: { $0.caseInsensitiveCompare(c.name) == .orderedSame }) { tags.append("talking with you") }
            let tagStr = tags.isEmpty ? "" : " [" + tags.joined(separator: "; ") + "]"
            return "\(c.name)\(role)\(tagStr)"
        }.joined(separator: "; ")
        let destLine = destinationPeople.isEmpty ? "" : "\nPEOPLE ALREADY WAITING AT \(destination): \(destinationPeople.joined(separator: "; "))"
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentLine = recent.isEmpty ? "" : "\nPREVIOUS NPC LINE: …\(Fovea.clip(String(recent.suffix(200)), 200))"
        return """
        CURRENT ROOM: \(currentLocation)
        DESTINATION: \(destination)
        PEOPLE CURRENTLY HERE IN \(currentLocation): \(roster)\(destLine)\(recentLine)
        THE PLAYER SAYS/DOES: \(Fovea.clip(input, 320))

        QUESTION: Which people from PEOPLE CURRENTLY HERE actually leave \(currentLocation) WITH the player to go to \(destination) right now?
        - WHOLE GROUP / EVERYONE ORDER: Whenever the player orders, invites, or calls everyone present to go to \(destination) ("everyone, to the galley", "all right, everyone, to the galley, let's go have drinks! That's an order.", "both of you, come on", "all hands", "all of us step outside", "we head back together"), ALWAYS include EVERY person listed in PEOPLE CURRENTLY HERE in "with_you" and set "together": "yes"! An order or call to "everyone" ALWAYS moves all people in \(currentLocation) with you—NEVER return [] for "everyone"!
        - TOUR COMPANION: If someone is tagged [your tour companion] AND is [talking with you] (or just invited you in PREVIOUS NPC LINE, e.g. "awaits us there"), INCLUDE THEM in "with_you" by default whenever you move to \(destination), UNLESS the player explicitly tells them to stay behind ("stay here", "wait on the bridge") or explicitly says "alone" / "by myself"!
        - NARRATED CO-TRAVEL / ONE NAMED PERSON OR ROLE: Include that matching person from PEOPLE CURRENTLY HERE (matching either their name OR their role in parentheses!) whenever the player narrates moving together with them—no spoken invitation is needed! Examples: "The young poet and I walk into the café", "The retired shipwright and I walk into the café", "The bartender and I step outside together", "Margot and I walk to the café", "My commanding officer joins me", "bring Alfie along", "she takes my arm and we go", OR answering affirmatively ("Yes", "Sure", "Ready", "Okay") right after THAT person in PREVIOUS NPC LINE invited them to go to \(destination) together ("Are you ready to go down there with me?"). Leave every other unmentioned person behind in \(currentLocation): "X and I ..." means ONLY you + X, NEVER unmentioned bystanders!
        - MULTIPLE NAMED PEOPLE: If the player names multiple people ("Tala and Oren, come with me"), include each named person from PEOPLE CURRENTLY HERE.
        - MERELY TALKING / PARTING REMARK: For ordinary non-companion bystanders, turning to, greeting, praising, or asking someone a parting question right before saying "I'm heading to X", "I mean to make my way over to X", or "I'll go check X" is NOT co-travel—they stay in \(currentLocation) ([]).
        - SPLITTING UP / DIFFERENT DESTINATIONS: If the player tells someone to stay put OR go to a DIFFERENT room than \(destination) (e.g. "Chief, go to engineering and I'll head to the bridge", "you stay here"), they are NOT going to \(destination) with you—leave them out of "with_you" ([] if nobody goes to \(destination) with the player)!
        - SOLO WALK WITH TEAM TALK OR DESTINATION ADDRESSEE: If the player walks out alone ("I head east into \(destination)", "I turn and walk to Sensor Bay") and says team words ("Let's get that data") OR addresses someone ALREADY WAITING AT \(destination) ("Jack, let's splice the leads...", "Emil, what have you got?")—that "let's" is for the person at \(destination), NOT ordinary officers in \(currentLocation); return []!
        - SOLO MOVE: If the player leaves alone ("I head back inside", "I step outside alone") and no [your tour companion] is walking with them, return [].
        - Pick ONLY from PEOPLE CURRENTLY HERE (exact full names without parentheses)—never name someone already waiting at \(destination).

        Output ONLY one JSON object — first write 1 short sentence in "why" stating who (if anyone) travels with the player vs. stays behind, THEN fill in "with_you" and "together":
        {"why":"one short sentence","with_you":["exact full names or empty"],"together":"yes or no"}
        The form:
        """
    }

    static func parseCompanions(_ raw: String, presentPeople: [String], cast: [LoreEntry] = []) -> (companions: [String], together: Bool) {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        guard let obj = JSONExtract.object(plain) ?? {
            let s = Self.salvageJSON(plain)
            return s.isEmpty ? nil : s
        }() else { return ([], false) }
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\"'\n")
        let rawList: [String]
        if let arr = m["with_you"] as? [Any] {
            rawList = arr.compactMap { ($0 as? String)?.trimmingCharacters(in: trim) }
        } else {
            let single = JSONExtract.text(m["with_you"])
            rawList = single.isEmpty ? [] : single.components(separatedBy: CharacterSet(charactersIn: ",;")).map { $0.trimmingCharacters(in: trim) }
        }
        let companions = resolveCompanionEntries(rawList: rawList, presentPeople: presentPeople, cast: cast)
        let togetherFlag = JSONExtract.flag(m["together"]) ?? JSONExtract.text(m["together"]).lowercased().hasPrefix("y")
        return (companions, !companions.isEmpty && (togetherFlag || !companions.isEmpty))
    }

    /// Gated 2nd-pass AI double-check (runs ONLY when Pass 1 returned non-empty companions — 0 ms on solo moves):
    /// stops NPCs from tagging along uninvited just because the player spoke to them or split up to different rooms.
    static func verifyCompanionsPrompt(currentLocation: String, destination: String, input: String, proposedCompanions: [String], destinationPeople: [String] = [], lastReply: String = "", presentCards: [LoreEntry] = [], engagedNames: [String] = []) -> String {
        let proposedRoster = proposedCompanions.map { name -> String in
            var tags: [String] = []
            if let c = presentCards.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                if !c.role.isEmpty { tags.append(Continuity.roleLabel(c.role)) }
                if isTourCompanion(c) {
                    tags.append("your tour companion")
                }
            }
            if engagedNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                tags.append("currently talking with you")
            }
            return tags.isEmpty ? name : "\(name) (\(tags.joined(separator: "; ")))"
        }.joined(separator: "; ")
        let destLine = destinationPeople.isEmpty ? "" : "\nPEOPLE ALREADY WAITING AT \(destination) (NOT leaving \(currentLocation)): \(destinationPeople.joined(separator: "; "))"
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentLine = recent.isEmpty ? "" : "\nPREVIOUS NPC LINE: …\(Fovea.clip(String(recent.suffix(300)), 300))"
        return """
        CURRENT ROOM: \(currentLocation)
        PLAYER'S DESTINATION: \(destination)
        PROPOSED TO TAG ALONG WITH PLAYER TO \(destination): \(proposedRoster)\(destLine)\(recentLine)
        THE PLAYER SAYS/DOES: \(Fovea.clip(input, 320))

        DOUBLE-CHECK: Did the player narrate traveling with, bring, or invite the proposed person(s) (by name, rank/title like "commander", role in parentheses, OR plural "let's"/"we" while speaking to them) to \(destination) right now — OR is the proposed person tagged [your tour companion] who naturally accompanies the player unless explicitly told to stay behind?
        - Answer "yes" for ANY genuine co-travel to \(destination)—including any person tagged [your tour companion] (unless the player explicitly says "stay here", "wait here", or "alone"), "<name/role> and I walk/step/head into ...", "The young poet and I walk into the café", "The retired shipwright and I walk into the café", "we walk/head/step/go to ...", "joins me", "take <person> by the hand", "come with me", "bring <person> along", "everyone, to the galley, let's go!", ANY plural "Let's head to \(destination)" / "Let's go to \(destination)" / "Shall we head to \(destination)" spoken to someone tagged [currently talking with you] or [your tour companion], OR agreeing ("Yes", "Ready", "Sure") to that person's direct offer in PREVIOUS NPC LINE to go to \(destination) together. Put ONLY the co-traveling people in "keep" (exact full names without parentheses).
        - Answer "no" (and "keep": []) if the player is leaving ALONE ("I'll head to \(destination)", "I head over to \(destination)") without a [your tour companion] and without plural "let's"/"we" or inviting anyone, merely turned to/greeted/praised/asked an ordinary NPC a parting question before leaving alone, addressed someone ALREADY WAITING AT \(destination) upon arrival, sent them to a DIFFERENT room than \(destination), OR explicitly told them to stay put ("stay here", "alone").

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "invited" and "keep":
        {"why":"one short sentence","invited":"yes or no","keep":["exact names from PROPOSED or empty"]}
        The form:
        """
    }

    static func parseCompanionVerify(_ raw: String, proposed: [String], cast: [LoreEntry] = []) -> (companions: [String], together: Bool) {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        guard let obj = JSONExtract.object(plain) ?? {
            let s = Self.salvageJSON(plain)
            return s.isEmpty ? nil : s
        }() else { return (proposed, !proposed.isEmpty) }
        let m = JSONExtract.plainKeys(obj)
        let invitedFlag = JSONExtract.flag(m["invited"]) ?? JSONExtract.text(m["invited"]).lowercased().hasPrefix("y")
        if !invitedFlag {
            return ([], false)
        }
        let trim = CharacterSet(charactersIn: " .,\"'\n")
        let rawKeep: [String]
        if let arr = m["keep"] as? [Any] {
            rawKeep = arr.compactMap { ($0 as? String)?.trimmingCharacters(in: trim) }
        } else {
            let single = JSONExtract.text(m["keep"])
            rawKeep = single.isEmpty ? [] : single.components(separatedBy: CharacterSet(charactersIn: ",;")).map { $0.trimmingCharacters(in: trim) }
        }
        let resolvedKeep = resolveCompanionEntries(rawList: rawKeep, presentPeople: proposed, cast: cast)
        let final = resolvedKeep.isEmpty ? proposed : resolvedKeep
        return (final, !final.isEmpty)
    }

    /// True when spoken radio/comms dialogue summons an away teammate to walk to the player's room
    /// (tolerating voice dictation pluralization like "Reports to the bridge commander").
    static func hasCommsSummonCue(_ spoken: String) -> Bool {
        let summonCue = #"(?i)\b(reports?\s+(to|down|up|in\s+person)|come\s+(down|up|over|here|to)|get\s+(down|up|over|here|to)|join\s+(me|us)|head\s+(down|up|over|here|to)|meet\s+(me|us))\b"#
        return !spoken.isEmpty && spoken.range(of: summonCue, options: .regularExpression) != nil
    }

    /// Preserves the full reply when within `max` characters; if longer, keeps a brief lead plus
    /// the full tail so scene arrivals and final positions/people are never truncated away.
    nonisolated static func replyWindow(_ text: String, max limit: Int = 3200) -> String {
        guard text.count > limit, limit > 500 else { return text }
        let lead = 380
        let tail = limit - lead - 5
        return String(text.prefix(lead)) + "\n…\n" + String(text.suffix(tail))
    }

    /// Expected destination for the entrance door of a newly built room:
    /// - If the previous room had a direct door into this room (`wayInExists`), the door leads back to `from`.
    /// - If this is a separate building reached via the previous room's exit (`wayOutLeadsTo`, e.g. the street),
    ///   the door opens onto that street/exit, NEVER directly back into the previous building.
    static func expectedEntranceBack(from: String, wayInExists: Bool, wayOutLeadsTo: String?) -> String {
        if wayInExists { return from }
        if let out = wayOutLeadsTo?.trimmingCharacters(in: .whitespacesAndNewlines), !out.isEmpty { return out }
        return from
    }

    /// One local person (staff or patron) extracted from a newly entered scene by the AI redraw pass.
    struct RedrawPerson: Equatable {
        var name: String
        var role: String
        var pronouns: String
        var staff: Bool
        var doing: String
        var holding: String
        var whereHint: String = ""
        var sitting: Bool = false
    }

    /// Parses the JSON returned by `Redraw: who is in this new place?` into clean, validated local people.
    static func parseRedrawPeople(_ raw: String, playerName: String, existingCast: [String]) -> [RedrawPerson] {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        guard let got = JSONExtract.object(plain) ?? Optional(Self.salvageJSON(plain)), !got.isEmpty else { return [] }
        let m = JSONExtract.plainKeys(got)
        let items: [[String: Any]] = ((m["people"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        let existingLow = Set(existingCast.map { $0.lowercased() })
        let existingFirsts = Set(existingCast.map { Cards.first($0).lowercased() }.filter { $0.count > 2 })
        let vague: Set<String> = ["nobody", "none", "no one", "someone", "somebody", "everyone", "people", "crowd", "voices", "patrons", "diners", "guests", "staff"]
        var out: [RedrawPerson] = []
        for entry in items.prefix(4) {
            let e = JSONExtract.plainKeys(entry)
            var name = JSONExtract.text(e["name"]).trimmingCharacters(in: trim)
            let role = JSONExtract.text(e["role"]).trimmingCharacters(in: trim)
            if name.isEmpty && !role.isEmpty { name = role }
            guard name.count > 2, name.count <= 44, !Self.echoesPrompt(name), !Self.echoesPrompt(role) else { continue }
            guard !Self.isPlayerReference(name, playerName: playerName),
                  !Self.isPlayerReference(role, playerName: playerName) else { continue }
            if vague.contains(name.lowercased()) { continue }
            // Normalize leading articles to "The ..." for role-based labels ("a waiter" -> "The waiter").
            for art in ["the ", "a ", "an "] where name.lowercased().hasPrefix(art) && name.count > art.count + 2 {
                name = "The " + name.dropFirst(art.count)
                break
            }
            let low = name.lowercased()
            if existingLow.contains(low) || existingFirsts.contains(Cards.first(name).lowercased()) { continue }
            if out.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame || Self.similar($0.name, name) }) { continue }
            let prRaw = JSONExtract.text(e["pronouns"]).lowercased().trimmingCharacters(in: trim)
            let pronouns: String
            if prRaw.contains("she") || prRaw.contains("her") || prRaw.contains("female") { pronouns = "she/her" }
            else if prRaw.contains("he") || prRaw.contains("him") || prRaw.contains("male") { pronouns = "he/him" }
            else if prRaw.contains("they") || prRaw.contains("them") { pronouns = "they/them" }
            else { pronouns = "" }
            let staff = JSONExtract.flag(e["staff"]) ?? JSONExtract.text(e["staff"]).lowercased().hasPrefix("y")
            let hintRaw = JSONExtract.text(e["where_hint"]).trimmingCharacters(in: trim)
            let whereHint = (hintRaw.count > 2 && !Self.echoesPrompt(hintRaw) && !["none", "nothing", "n/a", "unknown"].contains(hintRaw.lowercased())) ? Fovea.clip(hintRaw, 50) : ""
            let sitting = JSONExtract.flag(e["sitting"]) ?? JSONExtract.text(e["sitting"]).lowercased().hasPrefix("y")
            let doingRaw = JSONExtract.text(e["doing"]).trimmingCharacters(in: trim)
            let doing = (doingRaw.count > 2 && !Self.echoesPrompt(doingRaw) && !["none", "nothing", "n/a"].contains(doingRaw.lowercased())) ? Fovea.clip(doingRaw, 80) : ""
            let holdRaw = JSONExtract.text(e["holding"]).trimmingCharacters(in: trim)
            let holding = (holdRaw.count > 2 && !Self.echoesPrompt(holdRaw) && !["none", "nothing", "empty", "n/a"].contains(holdRaw.lowercased()) && Self.holdable(holdRaw)) ? Fovea.clip(holdRaw, 40) : ""
            out.append(RedrawPerson(name: name, role: role.isEmpty ? name.lowercased() : role, pronouns: pronouns, staff: staff, doing: doing, holding: holding, whereHint: whereHint, sitting: sitting))
        }
        return out
    }

    /// Unified AI decision for in-room movement, seating, posture, and companion-togetherness.
    struct RoomArrangement: Equatable {
        enum Posture: String, Equatable { case sitting, standing, stays }
        var moves: Bool
        var whereText: String
        var posture: Posture
        var companionComes: Bool
        var companionPosture: Posture
        var facing: String
    }

    /// Parses the JSON returned by `Where do you move or sit?` loosely for MLX & GGUF models.
    static func parseRoomArrangement(_ raw: String) -> RoomArrangement? {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        guard let got = JSONExtract.object(plain) ?? Optional(Self.salvageJSON(plain)), !got.isEmpty else { return nil }
        let m = JSONExtract.plainKeys(got)
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        func posture(_ v: Any?) -> RoomArrangement.Posture {
            let s = JSONExtract.text(v).lowercased().trimmingCharacters(in: trim)
            if s.hasPrefix("sit") || s == "seated" { return .sitting }
            if s.hasPrefix("stand") || s == "up" { return .standing }
            return .stays
        }
        let rawWhere = JSONExtract.text(m["where"]).trimmingCharacters(in: trim)
        let cleanWhere = (rawWhere.lowercased() == "stays put" || rawWhere.lowercased() == "stays" || rawWhere.lowercased() == "none" || Self.echoesPrompt(rawWhere)) ? "" : rawWhere
        let pos = posture(m["posture"])
        let movesFlag = JSONExtract.flag(m["moves"]) ?? JSONExtract.text(m["moves"]).lowercased().hasPrefix("y")
        let moves = movesFlag || !cleanWhere.isEmpty
        let compComes = JSONExtract.flag(m["companion_comes"]) ?? JSONExtract.text(m["companion_comes"]).lowercased().hasPrefix("y")
        var compPos = posture(m["companion_posture"])
        if compComes && compPos == .stays && pos != .stays { compPos = pos }
        let rawFace = JSONExtract.text(m["facing"]).trimmingCharacters(in: trim)
        let facing = (rawFace.lowercased() == "stays" || rawFace.lowercased() == "none" || Self.echoesPrompt(rawFace)) ? "" : rawFace
        return RoomArrangement(moves: moves, whereText: cleanWhere, posture: pos, companionComes: compComes, companionPosture: compPos, facing: facing)
    }

    /// One corrective placement fix returned by `Redraw: check the room arrangement`.
    struct RedrawLayoutFix: Equatable {
        var name: String
        var whereText: String
        var sitting: Bool
        var facing: String
    }

    /// Parses up to 2 layout fixes returned by `Redraw: check the room arrangement`.
    static func parseRedrawLayoutFixes(_ raw: String) -> [RedrawLayoutFix] {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        guard let got = JSONExtract.object(plain) ?? Optional(Self.salvageJSON(plain)), !got.isEmpty else { return [] }
        let m = JSONExtract.plainKeys(got)
        let items: [[String: Any]] = ((m["fixes"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        var out: [RedrawLayoutFix] = []
        for entry in items.prefix(2) {
            let e = JSONExtract.plainKeys(entry)
            let name = JSONExtract.text(e["name"]).trimmingCharacters(in: trim)
            let whereText = JSONExtract.text(e["where"]).trimmingCharacters(in: trim)
            guard !name.isEmpty, !whereText.isEmpty, !Self.echoesPrompt(name), !Self.echoesPrompt(whereText) else { continue }
            let sitting = JSONExtract.flag(e["sitting"]) ?? JSONExtract.text(e["sitting"]).lowercased().hasPrefix("y")
            let facing = JSONExtract.text(e["facing"]).trimmingCharacters(in: trim)
            out.append(RedrawLayoutFix(name: name, whereText: whereText, sitting: sitting, facing: Self.echoesPrompt(facing) ? "" : facing))
        }
        return out
    }

    /// True when an `Everyone now?` holding answer says the person released what they held
    /// (handles quoted `'nothing'`, parenthetical notes like `"'nothing' (she set the novel down)"`,
    /// and separated phrases like `"she set the book down"`).
    static func releasedHolding(_ raw: String) -> Bool {
        let low = raw.lowercased()
        let bare = low.replacingOccurrences(of: #"\s*\([^)]*\)?"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .\n'\""))
        if ["nothing", "none", "empty", "empty hands"].contains(bare) { return true }
        let cue = #"\b(slipped back|set\s+(?:\w+\s+){0,3}down|put\s+(?:\w+\s+){0,3}down|laid\s+(?:\w+\s+){0,3}down|handed\s+(?:\w+\s+){0,3}over|placed\s+(?:\w+\s+){0,3}on|left\s+(?:\w+\s+){0,3}on|back on|dropped|no longer)\b"#
        return low.range(of: cue, options: .regularExpression) != nil
    }

    /// True when background `rebuild` can use the fast 1-call `What changed?` diff (~6s)
    /// instead of the heavy 12-question legacy rebuild (~40s).
    /// Covers ordinary talks, in-room steps (already arranged on the grid), AND arrivals/returns
    /// to pre-built or already-visited rooms — while preserving the full rebuild + `redrawNewScene`
    /// for opening turns, brand-new AI-drawn rooms, and cast/time/weather world events.
    static func shouldUseQuietRebuild(
        lean: Bool,
        pendingNewSceneRedraw: Bool,
        hadSpecialWorldEvent: Bool,
        playerSaid: String,
        focus: String,
        room: Room?,
        location: String
    ) -> Bool {
        guard lean, !pendingNewSceneRedraw, !hadSpecialWorldEvent, !playerSaid.isEmpty else { return false }
        guard let r = room, r.built, r.name.caseInsensitiveCompare(location) == .orderedSame else { return false }
        return true
    }

    /// True when the Opening turn (Turn 0, empty `playerSaid`) already starts in a ready-built room
    /// (`PrebuiltWorlds` with exact cast, seats, outfits, props, and ledger): skips the redundant
    /// 12-question legacy opening rebuild (~26s GPU savings + prevents Turn-0 prop/facing corruption).
    static func shouldSkipPrebuiltOpeningRebuild(
        playerSaid: String,
        room: Room?,
        location: String
    ) -> Bool {
        guard playerSaid.isEmpty, let r = room, r.built else { return false }
        return r.name.caseInsensitiveCompare(location) == .orderedSame
    }

    /// True when background `rebuild` should spend an LLM call checking `Did you give your name?`.
    /// Skips in 0 ms when a name is already set, when the player spoke nothing aloud (silent walks/actions),
    /// on bare 1-word acknowledgements ("Yes", "Engage"), or in a titled CaseBoard role unless the router flagged `.name`.
    static func shouldCheckPlayerName(
        playerName: String,
        playerSaid: String,
        parts: (did: String, said: String)?,
        hasCaseBoard: Bool,
        nameless: Bool,
        routedExtras: Set<TurnRouter.Decision.Extra>
    ) -> Bool {
        guard playerName.isEmpty, !playerSaid.isEmpty else { return false }
        if routedExtras.contains(.name) { return true }
        let split = TurnRouter.splitTurn(input: playerSaid, parts: parts)
        let spoken = split.said.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return false }
        if TurnRouter.isTrivialStaySpeech(input: playerSaid, parts: (did: "", said: spoken)) { return false }
        if hasCaseBoard && !nameless { return false }
        return true
    }

    /// Turn routing: Unified Context-Aware Director by default (1 compact 5-field call seeing the
    /// NPC's last lines, room exits, and elsewhere cast), or Individual fallback when selected.
    private func routeTurn(_ a: Adventure, input: String, parts: (did: String, said: String)?, lastReply: String) async -> TurnRouter.Decision? {
        let herePeople = a.whereabouts.filter { $0.here != false }.map(\.name)
        let elsewherePeople = a.whereabouts.filter { $0.here == false }.map(\.name)
        let allPeople = a.cast.filter { !$0.isPlayer }.map(\.name)
        let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)

        // 0 ms fast-path: bare pure-speech acknowledgements/orders with no action and a clear single
        // active partner — ONLY when context confirms it's not an affirmative reply to a move invitation.
        if TurnRouter.canFastStay(input: input, parts: parts, lastReply: lastReply, in: a) {
            let activeTarget: String? = engaged.count == 1 ? engaged[0] : (herePeople.count == 1 ? herePeople[0] : nil)
            if let activeTarget {
                return TurnRouter.Decision(move: .stay, to: activeTarget, alsoTo: "", about: "", inquiry: false, extras: [])
            }
        }

        if TurnRouter.usesCombined(isGGUF: llm.isGGUF) {
            let prompt = TurnRouter.routePrompt(in: a, input: input, parts: parts, lastReply: lastReply)
            let q0 = Date()
            let raw = (try? await llm.complete(
                system: nil,
                prompt: prompt,
                options: .init(
                    maxTokens: 170,
                    temperature: 0.05,
                    repetitionPenalty: 1.0,
                    grammar: JSONGrammar.turnRouter(people: herePeople, allPeople: allPeople)
                )
            )) ?? ""
            noteQ("turn", "Route turn", raw, since: q0)
            guard !Task.isCancelled else { return nil }
            var combined = TurnRouter.parseDecision(raw, in: a, input: input)
            if let pureComms = TurnRouter.isPureCommsCall(input: input, parts: parts, in: a) {
                var d = combined ?? TurnRouter.Decision()
                d.move = .stay
                d.commsTo = pureComms
                d.to = ""
                d.alsoTo = ""
                combined = d
            } else if var d = combined, d.move == .inRoom {
                let split = TurnRouter.splitTurn(input: input, parts: parts)
                let moveText = split.did.isEmpty ? split.said : split.did
                if TurnRouter.namedOtherRoom(in: moveText, adventure: a) != nil {
                    d.move = .leaveRoom
                    combined = d
                }
            }
            return combined
        }

        var decision = TurnRouter.Decision()
        let pureCommsTarget = TurnRouter.isPureCommsCall(input: input, parts: parts, in: a)

        // Q1: Movement / posture / room-exit check (think-first + context-aware via lastReply).
        if pureCommsTarget != nil || TurnRouter.canFastStay(input: input, parts: parts, lastReply: lastReply, in: a) {
            decision.move = .stay
        } else {
            let movePrompt = TurnRouter.movePrompt(in: a, input: input, parts: parts, lastReply: lastReply)
            let m0 = Date()
            let moveRaw = (try? await llm.complete(
                system: nil,
                prompt: movePrompt,
                options: .init(
                    maxTokens: 125,
                    temperature: 0.05,
                    repetitionPenalty: 1.0,
                    grammar: JSONGrammar.moveCheck
                )
            )) ?? ""
            noteQ("turn", "Did you move?", moveRaw, since: m0)
            guard !Task.isCancelled else { return nil }
            decision.move = TurnRouter.parseMove(moveRaw)
            // Hard spatial invariant: sitting at or walking to a fixture located in a DIFFERENT known room
            // ("I sit down in the captain's chair on the bridge" while in Observation Lounge) must leave this room.
            if decision.move == .inRoom {
                let split = TurnRouter.splitTurn(input: input, parts: parts)
                let moveText = split.did.isEmpty ? split.said : split.did
                if TurnRouter.namedOtherRoom(in: moveText, adventure: a) != nil {
                    decision.move = .leaveRoom
                }
            }
        }

        // Leaving the room skips Q2 (destination room auto-resolves who you meet) and Q3 (no inquiry in the old room).
        if decision.move == .leaveRoom {
            return decision
        }

        // Q2: Target / about check (think-first + context-aware; skip in 0 ms on pure radio calls, solo NPC,
        // or when alone in a room with no comms cue and no away cast member mentioned).
        let mentionsAwayPerson = elsewherePeople.contains { name in
            if let card = a.cast.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                return Cards.mentions(card, in: input)
            }
            return input.localizedCaseInsensitiveContains(Cards.first(name))
        }
        let omnipresentNames = a.omnipresentCast.map(\.name)
        let mentionsOmnipresent = a.omnipresentCast.contains { Cards.mentions($0, in: input) }
        if let pureCommsTarget {
            decision.commsTo = pureCommsTarget
        } else if herePeople.count == 1 && elsewherePeople.isEmpty && omnipresentNames.isEmpty {
            decision.to = herePeople[0]
        } else if herePeople.isEmpty && !TurnRouter.hasCommsCue(input) && !mentionsAwayPerson && !mentionsOmnipresent {
            // Alone in the room with no comms cue, nobody elsewhere named, and no omnipresent voice addressed: skip Q2 in 0 ms.
            decision.to = ""
        } else if !herePeople.isEmpty || !elsewherePeople.isEmpty || !omnipresentNames.isEmpty {
            let whoPrompt = TurnRouter.whoPrompt(in: a, input: input, parts: parts, lastReply: lastReply)
            let w0 = Date()
            let whoRaw = (try? await llm.complete(
                system: nil,
                prompt: whoPrompt,
                options: .init(
                    maxTokens: 130,
                    temperature: 0.05,
                    repetitionPenalty: 1.0,
                    grammar: JSONGrammar.whoCheck(people: herePeople + omnipresentNames, allPeople: allPeople + omnipresentNames)
                )
            )) ?? ""
            noteQ("turn", "Who are you talking to?", whoRaw, since: w0)
            guard !Task.isCancelled else { return nil }
            let who = TurnRouter.parseWho(whoRaw, in: a, input: input)
            decision.to = who.to
            decision.alsoTo = who.alsoTo
            decision.about = who.about
            decision.commsTo = who.commsTo
            // If the player physically moved ("I head over to see Sato") OR is alone in a non-comms
            // room and Q2 targeted someone in ANOTHER room, that is leaving the current room.
            // Hailing over comms while staying put keeps `move == .stay` and `commsTo` populated.
            let walkedToElsewhere = decision.commsTo.isEmpty
                && (decision.move == .inRoom || herePeople.isEmpty || TurnRouter.hasPlayerLocomotionAction(input: input, parts: parts))
            if walkedToElsewhere, TurnRouter.elsewherePerson(in: whoRaw, adventure: a) != nil {
                decision.move = .leaveRoom
                decision.to = ""
                decision.about = ""
                decision.commsTo = ""
                return decision
            }
        }

        // Q3: Inquiry & specialist flags check (think-first + context-aware).
        let flagsPrompt = TurnRouter.flagsPrompt(in: a, input: input, parts: parts, lastReply: lastReply)
        let f0 = Date()
        let flagsRaw = (try? await llm.complete(
            system: nil,
            prompt: flagsPrompt,
            options: .init(
                maxTokens: 130,
                temperature: 0.05,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.flagsCheck
            )
        )) ?? ""
        noteQ("turn", "Anything special in this turn?", flagsRaw, since: f0)
        guard !Task.isCancelled else { return nil }
        let flags = TurnRouter.parseFlags(flagsRaw)
        decision.inquiry = flags.inquiry
        decision.extras = flags.extras

        return decision
    }

    /// Gated AI Item Action Resolver: runs ONLY when `TurnRouter` tags `"item"` (0 ms otherwise).
    private func resolveItemAction(_ a: Adventure, input: String, lastReply: String) async -> TurnRouter.ItemAction {
        let herePeople = a.whereabouts.filter { $0.here != false }.map(\.name)
        let prompt = TurnRouter.itemPrompt(in: a, input: input, lastReply: lastReply)
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(
                maxTokens: 80,
                temperature: 0.1,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.itemAction(people: herePeople)
            )
        )) ?? ""
        noteQ("turn", "What object changes hands?", raw, since: q0)
        guard !Task.isCancelled else { return TurnRouter.ItemAction() }
        return TurnRouter.parseItemAction(raw, in: a)
    }

    /// Gated AI Cast Event Resolver: runs ONLY when `TurnRouter` tags `"cast_event"` (0 ms otherwise).
    private func resolveCastAction(_ a: Adventure, input: String) async -> TurnRouter.CastAction {
        let hereNames = a.whereabouts.filter { $0.here != false }.map(\.name)
        let elsewhereNames = a.whereabouts.filter { $0.here == false }.map(\.name)
        let prompt = TurnRouter.castPrompt(in: a, input: input)
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(
                maxTokens: 160,
                temperature: 0.1,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.castEvent(here: hereNames, elsewhere: elsewhereNames)
            )
        )) ?? ""
        noteQ("turn", "Did someone arrive, leave, or return?", raw, since: q0)
        guard !Task.isCancelled else { return TurnRouter.CastAction() }
        return TurnRouter.parseCastAction(raw, in: a)
    }

    /// Gated AI Name / Introduction Resolver: runs ONLY when `TurnRouter` tags `"name"` (0 ms otherwise).
    private func resolveNameAction(input: String) async -> TurnRouter.NameAction {
        let prompt = TurnRouter.namePrompt(input: input)
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(maxTokens: 40, temperature: 0.1, repetitionPenalty: 1.0, grammar: JSONGrammar.nameEvent)
        )) ?? ""
        noteQ("turn", "Are names asked or given?", raw, since: q0)
        guard !Task.isCancelled else { return TurnRouter.NameAction() }
        return TurnRouter.parseNameAction(raw)
    }

    /// Gated AI Time / Weather Resolver: runs ONLY when `TurnRouter` tags `"time_weather"` (0 ms otherwise).
    private func resolveTimeWeather(input: String) async -> TurnRouter.TimeWeatherAction {
        let prompt = TurnRouter.timeWeatherPrompt(input: input)
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(maxTokens: 40, temperature: 0.1, repetitionPenalty: 1.0, grammar: JSONGrammar.timeWeather)
        )) ?? ""
        noteQ("turn", "Did time or weather change?", raw, since: q0)
        guard !Task.isCancelled else { return TurnRouter.TimeWeatherAction() }
        return TurnRouter.parseTimeWeather(raw)
    }

    /// Builds the prompt for `decideSceneTransition` (which runs ONLY after `Did you move?` already
    /// detected `move == .leaveRoom`). Separates physical departure action from spoken dialogue so
    /// speaking a command/order/question on arrival never overrides walking to another room.
    static func sceneTransitionPrompt(
        in a: Adventure,
        input: String,
        parts: (did: String, said: String)? = nil,
        peopleHereLine: String,
        visitedLine: String,
        recentGM: String
    ) -> String {
        let split = TurnRouter.splitTurn(input: input, parts: parts)
        let actionBlock: String = {
            if !split.did.isEmpty && !split.said.isEmpty {
                return "PLAYER PHYSICAL ACTION (check this FIRST — always happens even if they also speak below): \(Fovea.clip(split.did, 220))\nPLAYER SPOKEN WORDS: \"\(Fovea.clip(split.said, 200))\""
            }
            if !split.did.isEmpty {
                return "PLAYER PHYSICAL ACTION: \(Fovea.clip(split.did, 300))"
            }
            if !split.said.isEmpty {
                return "PLAYER SPOKEN WORDS (voice mode — no separate narration): \"\(Fovea.clip(split.said, 300))\""
            }
            return "PLAYER INPUT: \(Fovea.clip(input, 360))"
        }()
        let trimmedRecent = recentGM.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentBlock = trimmedRecent.isEmpty
            ? ""
            : "\nPREVIOUS NPC LINE (context ONLY for resolving vague pronouns like \"there\" or \"Yes, let's go\" — NEVER let an NPC's earlier hesitation or refusal override an explicit departure in PLAYER PHYSICAL ACTION): …\(Fovea.clip(String(trimmedRecent.suffix(380)), 380))"
        let thingsHere = TurnRouter.thingsHereLine(in: a)
        let thingsLine = thingsHere.isEmpty
            ? ""
            : "\nTHINGS HERE IN \(a.location) (already inside THIS room — looking at, approaching, or inspecting these is ALWAYS \"stay\"!): \(thingsHere)"
        let currentSpaceTag = a.room.map { RoomBuilder.outdoor.contains($0.type) ? " (outdoors)" : " (indoors)" } ?? ""
        return """
        You direct scene changes in an interactive audio story. Verify whether the player is ACTUALLY leaving \(a.location) right now, and if so, where the next scene takes place.

        CURRENT SCENE: \(a.location)\(currentSpaceTag)
        PEOPLE HERE IN \(a.location): \(peopleHereLine)\(thingsLine)
        CONNECTED & VISITED PLACES (pick "return" ONLY when leaving \(a.location) for one of these; copy ONLY the room name before any parenthesis): \(visitedLine)\(recentBlock)

        \(actionBlock)

        FIRST CHECK: Is the player only ASKING/INVITING someone to go somewhere later ("Would you like to step outside for fresh air?", "Want to go to X?") with NO walking-out action, OR looking at/walking to/asking about something ALREADY in THINGS HERE IN \(a.location), OR accepting a multi-step tour that starts RIGHT HERE in \(a.location)? If yes—or if they gave no outside destination—pick "stay"!

        QUESTION: Where does the next moment take place? Check PLAYER PHYSICAL ACTION first!
        - "return": The player physically goes/walks/heads/hurries/steps/returns OUT of \(a.location) to a place in CONNECTED & VISITED PLACES—including heading back inside when CURRENT SCENE is `(outdoors)` ("I head back inside", "I step back inside", "I go back inside" ALWAYS means "return" to the indoor room marked `(direct exit)` or `(previous room)` or `(where you started)`, NEVER "stay"!) or back to where they started (copy the REAL room name before any parenthesis, NEVER write the words "STARTING ROOM" or "PREVIOUS ROOM" in `place`!), OR going to see someone listed inside one of those rooms (e.g. "head over to see Sato" -> "Sensor Bay")—EVEN IF they also speak a command, order, or question on the same turn. MULTI-HOP RULE: if the player passes through one room on the way to another (e.g. "I head back to the Mission Control Trench and climb north to the Flight Surgeon & Tracking Loft" + "Dr. Cho, ..."), ALWAYS put the FINAL destination in `place` ("Flight Surgeon & Tracking Loft"), NEVER the intermediate room they walked through! Copy ONLY the exact room name before any parenthesis. NEVER pick "return" for a place NOT on that list, NEVER pick a visited indoor bar/shop when the player is walking OUTDOORS toward a street, quay, river, or alley, and NEVER pick a room mentioned only as a later stop when the player is engaging with something right here in \(a.location).
        - "new": The player physically leaves \(a.location) (or orders everyone to move) to a specific place NOT in CONNECTED & VISITED PLACES—like a galley, back alley, street, quay, waterfront, corner café, shop, bar, or outside—EVEN IF they also order a drink, speak to someone, or sit down once there (e.g. "I head down to the galley and order a scotch" -> "new" "Galley"; "The bartender and I step outside to the rain-slicked back alley" -> "new" "Back Alley"; "I walk out toward the quay" -> "new" "The Quay", indoors="no"). Give it the exact short name (1-4 words) the player asked for, pick its type from TYPES, and say whether it is indoors ("yes" or "no").
        - "stay": The player is NOT leaving \(a.location) right now—e.g. politely asking/inviting ("Would you like to step outside for fresh air?") without physically walking out (NEVER invent "Open air" for an invitation!), looking at or walking over to something in THINGS HERE IN \(a.location) ("What did you want to show me about the inscription? Let's go take a look"), accepting a tour that starts right here before going elsewhere later, pure in-room talk, greeting, joking, merely looking/glancing toward or mentioning `(previous room)` in passing without walking back inside, vague general agreement naming NO destination ("OK, I'll do what we need to do next") when no immediate departure was just invited, OR pure ship/helm/tactical commands with NO walking action ("Take us out", "Engage!", "Go in blind!"). NEVER pick "stay" when PLAYER PHYSICAL ACTION explicitly walks/heads/hurries/steps/returns out of \(a.location) or heads back inside from an `(outdoors)` street, even if an NPC hesitated earlier!

        TYPES: \(RoomBuilder.types.joined(separator: "; "))

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN fill in the fields:
        {"why":"one short sentence","move":"return, new, or stay","place":"exact room name from CONNECTED & VISITED PLACES if return; short 1-4 word name if new; empty if stay","type":"one of TYPES if new; empty otherwise","indoors":"yes or no if new; empty otherwise","with_you":[],"together":"no"}
        The form:
        """
    }

    /// Step 2 of Scene Transitions (runs ONLY after `isLeavingPlace` confirms the player is leaving):
    /// decides whether they are returning to a visited place or entering a new place, its room
    /// type, indoors/outdoors, who comes along, and whether you move together.
    private func decideSceneTransition(_ a: Adventure, read: PlayerRead?, input: String, parts: (did: String, said: String)? = nil) async -> SceneTransition? {
        let me = Cards.first(a.playerName).lowercased()
        let presentCards: [LoreEntry] = a.whereabouts.filter { w in
            let f = Cards.first(w.name).lowercased()
            return w.here != false && !f.isEmpty && f != me && f != "you"
        }.compactMap { Cards.card(for: $0, in: a) }
        let presentNames = presentCards.map(\.name)
        let engagedNames = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
        func label(_ c: LoreEntry) -> String {
            let role = c.role.isEmpty ? "" : " (" + Continuity.roleLabel(c.role) + ")"
            let engaged = engagedNames.contains(where: { $0.caseInsensitiveCompare(c.name) == .orderedSame }) ? " [talking with you]" : ""
            return c.name + role + engaged
        }
        let peopleHereLine = presentCards.isEmpty ? "(nobody)" : presentCards.map(label).joined(separator: "; ")

        // Previously visited rooms, newest first, NEVER including the current room.
        // Badge direct exits, previous room, and where you started in natural lowercase so 4B
        // copies the real room name rather than an all-caps placeholder label.
        var visited: [String] = []
        let directDoors = Set((a.room?.doors ?? []).map { $0.leadsTo.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let recentFrames = a.frames.reversed().map(\.place)
        let recentOtherPlaces = recentFrames.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.caseInsensitiveCompare(a.location) != .orderedSame }
        for p in recentFrames + a.rooms.map(\.name) {
            let clean = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.caseInsensitiveCompare(a.location) != .orderedSame,
                  !visited.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) else { continue }
            visited.append(clean)
        }
        let startingRoom = a.rooms.first?.name ?? ""
        let visitedAnnotated: [String] = visited.enumerated().map { idx, placeName in
            var tags: [String] = []
            if directDoors.contains(placeName.lowercased()) { tags.append("direct exit") }
            if idx == 0, !recentOtherPlaces.isEmpty { tags.append("previous room") }
            if !startingRoom.isEmpty, placeName.caseInsensitiveCompare(startingRoom) == .orderedSame {
                tags.append("where you started")
            }
            let occupants = a.whereabouts.filter {
                $0.here == false && ($0.leftAt ?? "").caseInsensitiveCompare(placeName) == .orderedSame
            }.map(\.name)
            if !occupants.isEmpty {
                tags.append("where \(occupants.joined(separator: ", ")) is")
            }
            return tags.isEmpty ? placeName : "\(placeName) (\(tags.joined(separator: " · ")))"
        }
        let visitedLine = visitedAnnotated.isEmpty ? "(none)" : visitedAnnotated.joined(separator: "; ")
        let recentGM = a.transcript.last(where: { $0.role == .gm })?.text ?? ""
        let prompt = Self.sceneTransitionPrompt(
            in: a,
            input: input,
            parts: parts,
            peopleHereLine: peopleHereLine,
            visitedLine: visitedLine,
            recentGM: recentGM
        )
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(
                maxTokens: 200,
                temperature: 0.08,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.sceneTransition(types: RoomBuilder.types, people: presentNames)
            )
        )) ?? ""
        noteQ("turn", "Where does the next scene take place?", raw, since: q0)
        guard !Task.isCancelled else { return nil }
        guard var tr = Self.parseSceneTransition(raw, currentLocation: a.location, visitedPlaces: visited, presentPeople: presentNames, cast: a.cast, startingRoom: startingRoom) else {
            return nil
        }

        // Dedicated tiny AI-first companion question (runs ONLY when leaving a room with NPCs present,
        // ~5% of turns): cleanly resolves "<name or role> and I", "we", "together", "everyone", or solo moves.
        if tr.mode != .stay, !presentCards.isEmpty {
            let destPeople: [String] = tr.place.isEmpty ? [] : a.whereabouts.filter {
                $0.here == false && (($0.place?.roomName ?? $0.leftAt ?? "").caseInsensitiveCompare(tr.place) == .orderedSame)
            }.map(\.name)
            let cp = Self.companionPrompt(
                currentLocation: a.location,
                destination: tr.place.isEmpty ? "the next room" : tr.place,
                input: input,
                presentCards: presentCards,
                engagedNames: engagedNames,
                destinationPeople: destPeople,
                lastReply: recentGM
            )
            let cq0 = Date()
            let craw = (try? await llm.complete(
                system: nil,
                prompt: cp,
                options: .init(
                    maxTokens: 140,
                    temperature: 0.05,
                    repetitionPenalty: 1.0,
                    grammar: JSONGrammar.leavingCompanions(people: presentNames)
                )
            )) ?? ""
            noteQ("turn", "Who leaves with you?", craw, since: cq0)
            guard !Task.isCancelled else { return nil }
            let parsed = Self.parseCompanions(craw, presentPeople: presentNames, cast: a.cast)
            if !parsed.companions.isEmpty {
                let vp = Self.verifyCompanionsPrompt(
                    currentLocation: a.location,
                    destination: tr.place.isEmpty ? "the next room" : tr.place,
                    input: input,
                    proposedCompanions: parsed.companions,
                    destinationPeople: destPeople,
                    lastReply: recentGM,
                    presentCards: presentCards,
                    engagedNames: engagedNames
                )
                let vq0 = Date()
                let vraw = (try? await llm.complete(
                    system: nil,
                    prompt: vp,
                    options: .init(
                        maxTokens: 140,
                        temperature: 0.05,
                        repetitionPenalty: 1.0,
                        grammar: JSONGrammar.verifyCompanions(people: parsed.companions)
                    )
                )) ?? ""
                noteQ("turn", "Did you invite them to come with you?", vraw, since: vq0)
                guard !Task.isCancelled else { return nil }
                let verified = Self.parseCompanionVerify(vraw, proposed: parsed.companions, cast: a.cast)
                tr.companions = verified.companions
                tr.together = verified.together
            } else {
                tr.companions = []
                tr.together = false
            }
            // Safety invariant for dedicated tour companions (e.g. Commander Vesper Hale):
            // if a present tour companion was not explicitly told to stay behind (and the player didn't
            // explicitly say "alone"/"by myself"), keep them walking beside the player so the story's
            // tour never accidentally abandons its companion in the previous room.
            if tr.companions.isEmpty,
               let tourComp = presentCards.first(where: { Self.isTourCompanion($0) }) {
                let lowInput = input.lowercased()
                let askedSolo = lowInput.range(
                    of: #"\b(alone|by\s+myself|on\s+my\s+own|stay\s+here|wait\s+here|hold\s+the\s+bridge|remain\s+(?:here|on)|you\s+stay|stay\s+behind|without\s+(?:you|her|him|them))\b"#,
                    options: .regularExpression
                ) != nil
                if !askedSolo {
                    tr.companions = [tourComp.name]
                    tr.together = true
                    trace("CODE", "Tour companion accompanies you → \(tourComp.name)")
                }
            }
        }
        return tr
    }

    /// Guided 2-step AI Inquiry Mode: lets the on-device model pick from concrete categories
    /// (clothing, activity, relationship, backstory, room, object, outside, player_info,
    /// past_dialogue) and concrete targets (real people, real room objects, or recall keywords)
    /// so deterministic Swift fetches the exact ground truth before the storyteller speaks.
    private func runInquiry(_ a: Adventure, input: String, partner: String) async -> Inquiry.Result {
        stage = "Checking the room and cards"
        let p1 = Inquiry.categoryPrompt(in: a, input: input, partner: partner)
        let q0 = Date()
        let raw1 = (try? await llm.complete(
            system: nil,
            prompt: p1,
            options: .init(maxTokens: 140, temperature: 0.08, repetitionPenalty: 1.0, grammar: JSONGrammar.inquiryCategories)
        )) ?? ""
        noteQ("inquiry", "What is the player inquiring about?", raw1, since: q0)
        guard !Task.isCancelled else { return Inquiry.Result() }
        let categories = Inquiry.parseCategories(raw1)
        guard !categories.isEmpty else { return Inquiry.Result() }

        var targets = Inquiry.Targets()
        let needsStep2 = categories.contains(where: \.needsStep2)
        if needsStep2 {
            let roster = Inquiry.personRoster(in: a, partner: partner)
            let objects = Inquiry.objectMenu(in: a)
            let onlyPeople = categories.allSatisfy(\.needsPersonTarget)
            if onlyPeople && roster.count == 1 {
                targets.people = [roster[0].name]
            } else {
                let p2 = Inquiry.targetPrompt(in: a, input: input, partner: partner, categories: categories)
                let q1 = Date()
                let raw2 = (try? await llm.complete(
                    system: nil,
                    prompt: p2,
                    options: .init(
                        maxTokens: 165,
                        temperature: 0.08,
                        repetitionPenalty: 1.0,
                        grammar: JSONGrammar.inquiryTargets(people: roster.map(\.name), objects: objects)
                    )
                )) ?? ""
                noteQ("inquiry", "Which person, object, or past detail?", raw2, since: q1)
                guard !Task.isCancelled else { return Inquiry.Result() }
                targets = Inquiry.parseTargets(raw2, in: a, objects: objects)
            }
        }

        // If past_dialogue was requested, also search older turns & earlier parts via Recall.
        var recalled: [String] = []
        if categories.contains(.pastDialogue) {
            let query = targets.recallQuery.isEmpty ? clip(input, 60) : targets.recallQuery
            let recent = Set(a.transcript.suffix(2).map(\.id))
            let older = a.transcript.enumerated().filter { !recent.contains($0.element.id) }.map { ($0.offset + 1, $0.element) }
            let found = await Recall.memories(for: a, input: query, olderTurns: older, chaptersInPrompt: 0, budget: 700, earlier: earlierStories(a))
            guard !Task.isCancelled else { return Inquiry.Result() }
            let shut = Cards.locked(a, spoken: a.transcript.map(\.text).joined(separator: " "))
            recalled = found.filter { m in !shut.contains { m.lowercased().hasPrefix($0) } }.prefix(3).map { clip($0, 220) }
        }

        return Inquiry.assemble(in: a, partner: partner, categories: categories, targets: targets, recalledMemories: recalled, input: input)
    }

    /// Settles the scene before the reply is written: who the player is talking with, and (when the
    /// AI scene-transition director decided a move) where the player goes, who comes along, and who
    /// stays behind.
    private func settle(_ a: inout Adventure, read given: PlayerRead, input: String, transition: SceneTransition? = nil) {
        var read = given
        let said = Continuity.wordSet(input)
        let me = a.playerName.lowercased().split(separator: " ").first.map(String.init) ?? ""
        // Whether the message names someone here (by first name or role).
        let namesSomeone = a.cast.contains { c in
            let f = Cards.first(c.name).lowercased()
            return said.contains(f) || Continuity.wordSet(c.role).contains(where: { $0.count > 3 && said.contains($0) })
        }
        // Someone the player asked along ("would you like company walking home?") is who "we" means.
        let asksAlong = #"(?i)\b(walk(ing)? (you |her |him )?home|come (with|along)|join me|with me|company|go outside|step outside|go for a walk|walk with)\b"#
        if !read.to.isEmpty, input.range(of: asksAlong, options: .regularExpression) != nil { invited = read.to }
        let weGo = input.range(of: #"(?i)\b(we|us|together)\b"#, options: .regularExpression) != nil
        if weGo, !namesSomeone, !invited.isEmpty, a.whereabouts.contains(where: { $0.name.caseInsensitiveCompare(invited) == .orderedSame && $0.here != false }) {
            read.to = invited
        }
        let everyone = input.range(of: #"(?i)\b(both|everyone|everybody|each of you|all of you|you two|all three|the two of you)\b"#, options: .regularExpression) != nil
        let addressed = Cards.first(read.to).lowercased()
        let alsoAddressed = Cards.first(read.alsoTo).lowercased()
        let from = a.location

        // Someone else leaving, in the player's words: the player stays where they are.
        let effectiveTransition: SceneTransition? = leaversThisTurn.isEmpty ? transition : nil
        let leaving: Bool
        var targetPlace = ""
        var isNewPlace = false
        var comingSet: Set<String> = []

        if let tr = effectiveTransition {
            switch tr.mode {
            case .stay:
                leaving = false
                read.going = ""
                read.newPlace = ""
            case .returning:
                leaving = !tr.place.isEmpty
                targetPlace = tr.place
                isNewPlace = false
                read.going = tr.place
                read.newPlace = ""
                comingSet = Set(tr.companions.map { $0.lowercased() })
            case .newPlace:
                leaving = !tr.place.isEmpty
                targetPlace = tr.place
                isNewPlace = true
                read.going = "somewhere new"
                read.newPlace = tr.place
                comingSet = Set(tr.companions.map { $0.lowercased() })
            }
        } else {
            leaving = false
            read.going = ""
            read.newPlace = ""
        }

        CastMap.ensureInitialized(&a)
        // Someone the player turns to who isn't placed yet is in the room with them.
        if !read.to.isEmpty, !a.whereabouts.contains(where: { $0.name.caseInsensitiveCompare(read.to) == .orderedSame }) {
            a.whereabouts.append(Whereabout(name: read.to, at: "with you", here: true, engaged: true, place: a.location.isEmpty ? nil : .inRoom(a.location)))
        }
        let resolvedDest: String = {
            guard leaving, !targetPlace.isEmpty else { return "" }
            if isNewPlace {
                return Self.placeName(targetPlace, known: a.lore.filter { $0.kind == .place }.map(\.name) + a.places)
            }
            return CastMap.resolveRoomName(targetPlace, in: a) ?? targetPlace
        }()
        for i in a.whereabouts.indices {
            let fullName = a.whereabouts[i].name
            let first = Cards.first(fullName).lowercased()
            if first == me || first == "you" || first.isEmpty { continue }
            let isTarget = first == addressed || (!alsoAddressed.isEmpty && first == alsoAddressed)
            if leaving {
                let comes = comingSet.contains(fullName.lowercased())
                    || comingSet.contains(Cards.card(for: a.whereabouts[i], in: a)?.name.lowercased() ?? "")
                if comes {
                    a.whereabouts[i].place = .inRoom(resolvedDest)
                    a.whereabouts[i].at = resolvedDest.isEmpty ? "with you" : "in " + resolvedDest
                    a.whereabouts[i].heading = ""
                    a.whereabouts[i].doing = ""
                    a.whereabouts[i].errand = nil
                    a.whereabouts[i].here = true; a.whereabouts[i].engaged = true; a.whereabouts[i].leftAt = nil
                } else if a.whereabouts[i].here != false {
                    if !from.isEmpty { a.whereabouts[i].place = .inRoom(from) }
                    a.whereabouts[i].here = false; a.whereabouts[i].engaged = false; a.whereabouts[i].leftAt = from
                    let lowAt = a.whereabouts[i].at.lowercased()
                    if lowAt.contains("you") || lowAt.isEmpty {
                        a.whereabouts[i].at = from.isEmpty ? "elsewhere" : "in " + from
                    }
                } else if !isNewPlace {
                    let alreadyAtDest = a.whereabouts[i].place?.isIn(resolvedDest) == true
                    let inTransitToDest: Bool = {
                        if case .inTransit(_, let to, _) = a.whereabouts[i].place {
                            return to.caseInsensitiveCompare(resolvedDest) == .orderedSame
                        }
                        return false
                    }()
                    let legacyAtDest = (a.whereabouts[i].leftAt ?? "").caseInsensitiveCompare(resolvedDest) == .orderedSame
                        && a.whereabouts[i].at.caseInsensitiveCompare("gone out") != .orderedSame
                    if alreadyAtDest || inTransitToDest || legacyAtDest {
                        a.whereabouts[i].place = .inRoom(resolvedDest)
                        if inTransitToDest, !resolvedDest.isEmpty {
                            a.whereabouts[i].at = "in " + resolvedDest
                        }
                        a.whereabouts[i].heading = ""
                        a.whereabouts[i].errand = nil
                        a.whereabouts[i].here = true; a.whereabouts[i].leftAt = nil
                    }
                }
            } else if everyone, a.whereabouts[i].here != false {
                // "I ask them both": everyone in the room is part of it.
                a.whereabouts[i].engaged = true
            } else if !addressed.isEmpty {
                if isTarget {
                    a.whereabouts[i].engaged = true
                    if a.whereabouts[i].here == nil {
                        a.whereabouts[i].here = true
                        if !a.location.isEmpty { a.whereabouts[i].place = .inRoom(a.location) }
                    }
                } else if a.whereabouts[i].here != false {
                    a.whereabouts[i].engaged = false
                }
            }
        }
        if leaving, !isNewPlace, !resolvedDest.isEmpty {
            a.visit(resolvedDest, from: from)
            a.location = resolvedDest
            a.things = a.placeThings[resolvedDest.lowercased()] ?? []
            CastMap.reconcileRooms(&a)
        } else if leaving, isNewPlace, !resolvedDest.isEmpty {
            a.visit(resolvedDest, from: from)
            a.location = resolvedDest
            a.things = a.placeThings[resolvedDest.lowercased()] ?? []
            if !a.lore.contains(where: { $0.kind == .place && $0.name.caseInsensitiveCompare(resolvedDest) == .orderedSame }) {
                _ = addLore(&a, LoreEntry(name: resolvedDest, kind: .place))
            }
            CastMap.reconcileRooms(&a)
        }
        CastMap.pruneStaleFixes(&a)
        lastRead = "to " + (read.to.isEmpty ? "nobody" : read.to) + "; " + (leaving ? "going: " + a.location : "staying")
    }

    /// The moment the storyteller writes, from the settled scene and the plan: what the player
    /// does, the answer to their question, what happens next, and who is with them.
    private func momentText(_ a: Adventure, read: PlayerRead, input: String) -> String {
        let said = Continuity.wordSet(input)
        let me = a.playerName.lowercased().split(separator: " ").first.map(String.init) ?? ""
        let leaving = !read.going.isEmpty && (arrivedThisTurn || Continuity.leavesPlace(input) || a.location.isEmpty || !read.newPlace.isEmpty)
        let others = a.whereabouts.filter { w in
            let first = w.name.lowercased().split(separator: " ").first.map(String.init) ?? ""
            return first != me && first != "you"
        }
        let with = others.filter { $0.here != false && $0.engaged == true }.map(\.name)
        let back = others.filter { $0.here != false && $0.engaged == false }.map(\.name)
        var who = with.isEmpty ? "You are with nobody in particular." : "You are with " + with.joined(separator: " and ") + "."
        if !back.isEmpty, !with.isEmpty { who += " " + back.joined(separator: " and ") + (back.count == 1 ? " stays" : " stay") + " in the background and does not join in." }
        if leaving {
            let dest: String = read.going == "somewhere new" ? (a.location.isEmpty ? "somewhere new" : "to " + a.location) : "to " + read.going
            who += " You are going " + dest + "; anyone not named stays behind, out of sight."
        }
        // An answer is only kept when the player asked something, and never when it is the player's
        // own words handed back (an order or a request written as "I'll have...").
        // A beat that opens on someone in the background would pull them into the conversation.
        var beat = read.beat
        if !with.isEmpty, let lead = beat.lowercased().split(whereSeparator: { !$0.isLetter }).first.map(String.init),
           back.contains(where: { $0.lowercased().split(separator: " ").first.map(String.init) == lead }), !said.contains(lead) {
            beat = ""
        }
        let why = !beat.isEmpty ? "" : read.dropped.isEmpty ? "it opened on someone in the background" : read.dropped
        if !why.isEmpty { lastRead += "; next beat not used (" + why + (read.beat.isEmpty ? "" : ": " + clip(read.beat, 120)) + ")" }
        let low = read.answer.lowercased()
        let own = ["i ", "i'll ", "i'd ", "i'm ", "yes, i", "my "].contains { low.hasPrefix($0) }
        let answer = Self.asks(input) && !own ? read.answer : ""
        var lines: [String] = ["PLAYER: " + clip(input.replacingOccurrences(of: "\n", with: " "), 300)]
        if !read.does.isEmpty { lines.append("THE PLAYER DOES: " + read.does) }
        if answer.isEmpty, Self.asks(input) {
            lines.append("ANSWER: nothing on file, so the person answers plainly with something ordinary that fits the place and the time (never a refusal or a riddle)")
        } else {
            lines.append("ANSWER: " + (answer.isEmpty ? "none" : answer))
        }
        let then = beat.isEmpty ? "the person the player is with responds right away to exactly what the player said and did" : beat
        lines.append("THEN: " + then)
        lines.append("WHO: " + who)
        return lines.joined(separator: "\n")
    }

    /// How long a new turn lets the filing of the last reply finish before it is dropped.
    static let fileGrace = 10.0

    /// One turn of the grounded engine. The world lives in the app (the cards in the World panel);
    /// the storyteller sees only what the player's action touches.
    /// 1. Read: one short call reads the message into fixed choices (who, where, what about).
    /// 2. Fetch: code settles the scene and picks the cards for this moment.
    /// 3. Paint: the reply, from short rules, a premise and those cards.
    /// 4. File: while the reply is read aloud, one small call notes what it added; code keeps the
    ///    place, who is where and the clock itself. The next turn never waits long for it.
    private func runTurn(input: String, hidden: Bool, forceFinal: Bool = false, taskGen: Int? = nil) async {
        let gen = taskGen ?? taskGeneration
        guard !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: taskGeneration), var a = adventure else { return }
        partsThisTurn = hidden ? nil : pendingParts
        pendingParts = nil
        sayThenDoThisTurn = hidden ? false : pendingSayThenDo
        pendingSayThenDo = false
        lastTurnVoiceSummary = ""
        // The first turn the player plays: what is on file now is the core lore.
        if !hidden, a.coreFacts.isEmpty, !a.facts.isEmpty {
            a.coreFacts = a.facts
            adventure?.coreFacts = a.facts
        }
        let turnBegan = Date()
        // How long each step took, for the story export.
        var times: [String] = []
        var lapFrom = Date()
        func lap(_ label: String) {
            let now = Date()
            times.append(label + " " + String(format: "%.1fs", now.timeIntervalSince(lapFrom)))
            lapFrom = now
        }
        ComputerSounds.shared.startHum()
        if let job = memoryJob {
            stage = "Filing the last moment"
            let waiter = Task { await job.value }
            let grace = Self.fileGrace
            _ = await withTaskGroup(of: Void.self) { group in
                group.addTask { await waiter.value }
                group.addTask { try? await Task.sleep(for: .seconds(grace)) }
                await group.next()
                group.cancelAll()
            }
            job.cancel()
            if Self.taskStillOwnsEngine(taskGen: gen, currentGen: taskGeneration) { memoryJob = nil }
            guard !Task.isCancelled, Self.taskStillOwnsEngine(taskGen: gen, currentGen: taskGeneration),
                  let currentAdv = adventure, currentAdv.id == a.id else { return }
            a = currentAdv
            lap("waiting on the last rebuild")
        }
        let snapshot = a
        func isCurrentTurn() -> Bool {
            !Task.isCancelled && Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) && self.adventure?.id == snapshot.id
        }
        func rollbackIfOwned() {
            if Self.canRollbackAdventure(
                snapshotID: snapshot.id,
                currentAdventureID: self.adventure?.id,
                taskGen: gen,
                currentGen: self.taskGeneration,
                hasActiveTask: self.currentTask != nil
            ) {
                self.adventure = snapshot
            }
        }
        placeBeforeTurn = a.location
        skippedThisTurn = false
        lastRead = ""
        catchUpNotes = []
        // The opening place is built like any place the player arrives in, when the architect gave
        // it only a line.
        if hidden, a.transcript.isEmpty {
            // The premise's time of day is set before anything is painted, so the place and the
            // opening are written for it.
            let told = Self.premiseDayParts(a)
            if let lo = told.min(), let hi = told.max(), hi - lo <= 1 {
                if a.clock == nil || !told.contains(Continuity.part(of: a.clock!)) {
                    a.clock = Continuity.partStarts[hi]
                    a.storyTime = Continuity.storyTime(clock: Continuity.partStarts[hi], old: a.storyTime)
                }
            }
        }
        // The opening: the map is drawn first, straight from the story the player picked, and the
        // opening is then told from that map (the room, who is where, what is on the tables), so
        // the first words already match the grid. No separate description of the place is asked.
        if hidden, a.transcript.isEmpty, !a.location.isEmpty, !a.rooms.contains(where: { $0.name.caseInsensitiveCompare(a.location) == .orderedSame }) {
            stage = "Drawing " + a.location
            let premise = Cards.premise(a)
            var told: [String] = []
            if !premise.isEmpty { told.append("THE STORY: " + clip(premise, 600)) }
            let opens = [a.spot, a.scene].filter { !$0.isEmpty }.joined(separator: " ")
            if !opens.isEmpty { told.append("AS IT OPENS: " + clip(opens, 400)) }
            if !a.things.isEmpty { told.append("NAMED HERE: " + a.things.prefix(8).joined(separator: "; ")) }
            adventure = a
            await furnishRoom(story: told.joined(separator: "\n"))
            guard isCurrentTurn() else { rollbackIfOwned(); return }
            if let drawn = adventure, drawn.id == snapshot.id { a = drawn }
            // What each person wears, from their card, goes on them on the map.
            if var r = a.room, let i = a.rooms.firstIndex(where: { $0.id == r.id }) {
                for (j, t) in r.things.enumerated() where t.isPerson {
                    guard let c = a.lore.first(where: { $0.name == t.name }), !c.wears.isEmpty, !t.wearing.lowercased().contains(c.wears.lowercased().prefix(20)) else { continue }
                    r.things[j].wearing = t.wearing.isEmpty ? clip(c.wears, 110) : clip(c.wears, 110) + ", " + t.wearing
                }
                a.rooms[i] = r
                adventure = a
            }
            roomDrawnBeforeReply = a.room?.id
            lap("drawing the opening room")
        }
        let played = clockTick(&a, hidden: hidden, paused: Date().timeIntervalSince(turnBegan) + a.gmWait)
        let ticked = Date()
        // No time limit: the story runs until the player finishes it ("Finish the experience now").
        a.left = forceFinal ? 0 : nil
        // The story's time does not tick with the real minutes played: it moves only when the
        // player says so ("two hours later") or the story itself moves it on.
        _ = played
        if !hidden, let said = Continuity.statedTime(input, near: a.clock) {
            a.clock = said
            a.storyTime = Continuity.storyTime(clock: said, old: a.storyTime)
            if let exp = a.ledger.tick(at: said) { catchUpNotes.append(exp) }
        } else if !hidden, let c = a.clock, let skip = Continuity.laterBy(input, clock: c) {
            // "15 hours later": the clock jumps by what the player says.
            a.clock = c + skip
            a.storyTime = Continuity.storyTime(clock: c + skip, old: a.storyTime)
            catchUpNotes.append("Time skipped: " + Self.span(skip) + ", now " + Continuity.clockText(c + skip))
            if let exp = a.ledger.tick(at: c + skip) { catchUpNotes.append(exp) }
        }
        // The last turn the player was in this place, for a catch-up when they come back.
        if !a.location.isEmpty {
            a.placeSeen[a.location.lowercased()] = a.playerTurns
            if let c = a.clock { a.placeClock[a.location.lowercased()] = c }
        }
        let opening = hidden && a.transcript.isEmpty
        var maxOut = opening ? 520 : 300
        let playerNarrates = !hidden && Self.narrates(input)
        let playerAsks = !hidden && !playerNarrates && Self.asks(input)
        // Foveated: no lookups and no plan; one yes/no pass over the cards picks what the reply sees.
        let fov = !hidden && !playerNarrates
        foveaUsed = fov
        foveaYes = []
        var foveaTold = ""
        namesThisTurn = []
        putDownThisTurn = []
        handedOverThisTurn = []
        leaversThisTurn = []
        returnersThisTurn = []
        commsSpeakersThisTurn = []
        commsToThisTurn = ""
        commsSummonedThisTurn = false
        pendingFetchItemThisTurn = ""
        roomAskedThisTurn = false
        gotBackThisTurn = ""
        walkedThisTurn = false
        plannedThisTurn = [:]
        focusThisTurn = ""
        talkThisTurn = false
        talkWithThisTurn = ""
        alsoThisTurn = ""
        didThisTurn = ""
        stayingThisTurn = false
        placedByPlan = false
        inquiryRanThisTurn = false
        inquiryAskedPartnerLife = false
        inquiryAskedAboutOthers = []
        inquiryAskedPlayerInfo = false
        routedThisTurn = nil
        nameAskThisTurn = .none
        castActionThisTurn = TurnRouter.CastAction()
        pickedThisTurn = ""
        pendingFinaleResolutionThisTurn = false
        blindOverrideThisTurn = false
        broughtCompanionThisTurn = false
        pendingDeliveryClueIDsThisTurn = []
        arrivedThisTurn = false
        arrivedTogetherThisTurn = false
        arrivedHintType = nil
        arrivedHintIndoors = nil
        var introduced = hidden ? false : learnPlayerName(&a, input: input)
        var returningToVisitedRoom = false

        // Picking something up is validated against the actual scene & room map (hard invariant).
        var pickedNow: String? = nil
        let lastGMBefore: String = a.transcript.last(where: { $0.role == .gm })?.text ?? ""
        func take(_ raw: String) -> Bool {
            let item = raw.lowercased().hasPrefix("the ") ? String(raw.dropFirst(4)) : raw
            let names: Set<String> = Set(a.cast.flatMap { Continuity.wordSet($0.name) }.filter { $0.count > 2 })
            guard item.count > 2, Continuity.wordSet(item).isDisjoint(with: names),
                  Continuity.wordSet(item).isDisjoint(with: Self.personWords),
                  !a.carrying.contains(where: { Self.similar($0, item) }) else { return false }
            let props = Cards.props(a)
            let mapped: [String] = (a.room?.objects ?? []).map { Zone.short($0.name) }
            let npcHeld: [String] = (a.room?.people ?? []).filter { $0.kind == .person }.flatMap(\.holding)
            let scene: String = ([lastGMBefore, a.bible, Cards.premise(a), Cards.placeCard(a)?.desc ?? ""] + props + mapped + npcHeld + a.facts).joined(separator: " ")
            guard Continuity.grounded(item, in: Continuity.wordSet(scene)) else { return false }
            a.carrying = Array((a.carrying + [item]).suffix(8))
            pickedNow = item
            pickedThisTurn = item
            let key = a.location.lowercased()
            if !a.location.isEmpty, var here = a.placeThings[key] {
                here.removeAll { Self.similar($0, item) }
                a.placeThings[key] = here
            }
            a.things.removeAll { Self.similar($0, item) }
            // Also remove the taken item from whoever was holding it on the room map so the
            // storyteller never sees both the player and the NPC holding the same object.
            if var rm = a.room {
                let itemWords = Continuity.wordSet(item)
                let matchesItem: (String) -> Bool = { h in
                    Self.similar(h, item)
                        || Continuity.grounded(item, in: Continuity.wordSet(h), share: 0.6)
                        || Continuity.grounded(h, in: itemWords, share: 0.6)
                }
                var updatedRoom = false
                for idx in rm.things.indices where rm.things[idx].kind == .person {
                    let before = rm.things[idx].holding.count
                    rm.things[idx].holding.removeAll(where: matchesItem)
                    if rm.things[idx].holding.count != before { updatedRoom = true }
                }
                if updatedRoom {
                    a.room = rm
                    adventure?.room = rm
                }
            }
            return true
        }

        if !hidden { a.transcript.append(StoryTurn(role: .player, text: input)) }
        pendingInput = nil
        adventure = a
        streaming = ""
        thinkingSince = Date()
        var pre: [String] = []
        func step(_ line: String) {
            trace("CODE", line)
            pre.append(line)
            Self.updateFrame(&a, looked: [], asked: [], notes: catchUpNotes, steps: [], pre: pre)
            adventure?.frames = a.frames
        }
        if hidden { traceBlock("OPENING", "(no player words: the app asks for the opening scene)") } else { traceBlock("YOU SAID", input) }
        if !hidden { step("You said → " + clip(input.replacingOccurrences(of: "\n", with: " "), 140)) }

        // 1. Turn routing (Individual questions by default, or Combined when selected / GGUF auto).
        //    Specialists run ONLY when tagged (0 ms otherwise).
        var read: PlayerRead? = nil
        var extra: [String] = []
        let context = readContext(a, input: input)
        if !hidden, !playerNarrates {
            stage = "Reading your turn"
            lapFrom = Date()
            var decision = await routeTurn(a, input: input, parts: partsThisTurn, lastReply: lastGMBefore)
            guard isCurrentTurn() else { rollbackIfOwned(); return }
            lap("route")

            var r = PlayerRead()
            // Skip redundant 6 s `planMoment` LLM call on routed turns (0 ms grid rotation still runs!).
            r.plan = ["avoids": "no", "gets_up": "no", "needs": ""]
            if var d = decision {
                r.to = d.to
                r.alsoTo = d.alsoTo
                r.going = d.move == .leaveRoom ? "somewhere new" : ""
                let routeTags = [
                    "move=" + d.move.rawValue,
                    "to=" + (d.to.isEmpty ? "nobody" : d.to),
                    d.commsTo.isEmpty ? "" : "comms=" + d.commsTo,
                    d.alsoTo.isEmpty ? "" : "also=" + d.alsoTo,
                    d.about.isEmpty ? "" : "about=" + d.about,
                    d.inquiry ? "inquiry=yes" : "",
                    d.extras.isEmpty ? "" : "extra=" + d.extras.map(\.rawValue).sorted().joined(separator: "+"),
                ].filter { !$0.isEmpty }.joined(separator: ", ")
                step("Route → " + routeTags)

                // 1a-0. Record player-initiated remote comms target (exempt from PresenceFilter +
                // included in VoiceCast attribution; actual summon runs after `advanceErrands` so
                // they answer over comms on THIS turn and walk in on the NEXT turn).
                if !d.commsTo.isEmpty {
                    commsToThisTurn = d.commsTo
                    if !commsSpeakersThisTurn.contains(where: { $0.caseInsensitiveCompare(d.commsTo) == .orderedSame }) {
                        commsSpeakersThisTurn.append(d.commsTo)
                    }
                }

                // 1a-1. Gated Reality / Plausibility Check (0 ms on normal turns; fires ONLY when
                // the player orders/fetches/boards a place, person, or item NOT already in the world).
                if TurnRouter.needsPlausibilityCheck(input: input, in: a) {
                    let pq = TurnRouter.plausibilityPrompt(in: a, input: input)
                    let p0 = Date()
                    let praw = (try? await llm.complete(
                        system: nil,
                        prompt: pq,
                        options: .init(maxTokens: 170, temperature: 0.05, repetitionPenalty: 1.0, grammar: JSONGrammar.plausibility)
                    )) ?? ""
                    noteQ("turn", "Does this exist in the world?", praw, since: p0)
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    let pres = TurnRouter.parsePlausibility(praw)
                    if pres.verdict == .contradicts {
                        let truth = pres.pushback.isEmpty
                            ? "That does not exist in this story's reality."
                            : pres.pushback
                        extra.append("REALITY CHECK: \(truth) Have the character push back naturally and respectfully in-character based on what actually exists here—do NOT pretend it exists, do NOT agree to go there, and stay in the room.")
                        // Never let a false plausibility veto block walking to an actual known room in the world.
                        if d.move == .leaveRoom, TurnRouter.namedOtherRoom(in: input, adventure: a) == nil {
                            d.move = .stay
                            r.going = ""
                            r.newPlace = ""
                        }
                        step("Reality check → contradicts: " + truth)
                    } else if !pres.fetchItem.isEmpty {
                        pendingFetchItemThisTurn = pres.fetchItem
                        step("Plausibility → plausible (fetch: \(pres.fetchItem))")
                    } else {
                        step("Plausibility → plausible")
                    }
                }

                // 1a. Name / Introduction specialist (0 ms unless tagged).
                if d.extras.contains(.name) {
                    let na = await resolveNameAction(input: input)
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    nameAskThisTurn = na.kind
                    if na.kind == .selfIntro { introduced = true }
                    if !na.playerName.isEmpty, a.playerName.isEmpty {
                        a.playerName = na.playerName
                        if let i = a.lore.firstIndex(where: \.isPlayer) { a.lore[i].name = na.playerName }
                        namesThisTurn.append(na.playerName + " (you)")
                        introduced = true
                    }
                }

                // 1b. Time / Weather specialist (0 ms unless tagged).
                if d.extras.contains(.timeWeather) {
                    let tw = await resolveTimeWeather(input: input)
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    if let c = a.clock, Continuity.laterBy(input, clock: c) == nil, Continuity.statedTime(input, near: c) == nil,
                       tw.skipsHours > 0, tw.skipsHours <= 72 {
                        let jumped = c + tw.skipsHours * 60
                        a.clock = jumped
                        a.storyTime = Continuity.storyTime(clock: jumped, old: a.storyTime)
                        if let exp = a.ledger.tick(at: jumped) { catchUpNotes.append(exp) }
                        adventure?.clock = a.clock
                        adventure?.storyTime = a.storyTime
                        adventure?.ledger = a.ledger
                        skippedThisTurn = true
                        step("Time skipped → " + Self.span(tw.skipsHours * 60) + ", now " + Continuity.clockText(jumped))
                    }
                    if !tw.weather.isEmpty, Continuity.grounded(tw.weather, in: Continuity.wordSet(input), share: 0.45), var rm = a.room {
                        rm.outside = clip(tw.weather, 100)
                        a.room = rm
                        adventure?.room = rm
                        step("The weather now → " + tw.weather)
                    }
                }

                // 1c. Cast event specialist (0 ms unless tagged).
                if d.extras.contains(.castEvent) {
                    let ca = await resolveCastAction(a, input: input)
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    castActionThisTurn = ca
                    if !ca.joiningExisting.isEmpty {
                        returnersThisTurn = ca.joiningExisting
                        d.move = .stay
                        r.going = ""
                        r.newPlace = ""
                        for who in ca.joiningExisting {
                            bringBack(&a, who)
                        }
                        adventure?.whereabouts = a.whereabouts
                        adventure?.room = a.room
                        step("Who joined? → " + ca.joiningExisting.joined(separator: ", ") + " (comes in; you stay)")
                    }
                    if !ca.leaving.isEmpty {
                        leaversThisTurn = ca.leaving
                        d.move = .stay
                        r.going = ""
                        r.newPlace = ""
                        step("Who is leaving? → " + ca.leaving.joined(separator: ", ") + " (not you: you stay)")
                    }
                }

                // 1d. Item action specialist (0 ms unless tagged).
                if d.extras.contains(.item) {
                    stage = "Checking items"
                    lapFrom = Date()
                    let itemAct = await resolveItemAction(a, input: input, lastReply: lastGMBefore)
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    lap("items")
                    switch itemAct.kind {
                    case .none:
                        break
                    case .needCheck:
                        stage = "Could you do that?"
                        lapFrom = Date()
                        let have: String = a.carrying.isEmpty ? "nothing in particular" : a.carrying.joined(separator: "; ")
                        let props: String = Cards.props(a).prefix(8).joined(separator: "; ")
                        let q: String = context + "\n\nTHE PLAYER HAS: " + have + "\nAROUND THEM: " + (props.isEmpty ? "nothing notable" : props) + "\n\n" + Prompts.canDo + "\nThe form:"
                        let q0 = Date()
                        let raw = (try? await llm.complete(system: nil, prompt: q,
                                                           options: .init(maxTokens: 50, temperature: 0.2, repetitionPenalty: 1.1, grammar: JSONGrammar.yesNo("can", then: "missing", chars: 60)))) ?? ""
                        noteQ("turn", "Could you do that?", raw, since: q0)
                        guard isCurrentTurn() else { rollbackIfOwned(); return }
                        lap("could you do that")
                        let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
                        let can: String = (m["can"] as? String) ?? "yes"
                        let missing: String = ((m["missing"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                        if can == "no", missing.count > 2, !Self.echoesPrompt(missing) {
                            extra.append("THE PLAYER CANNOT DO THAT AS SAID: they have no " + missing + ". Show it not working, plainly and kindly; nothing appears from nowhere.")
                            step("Could you do that? → no, missing: " + missing)
                        } else {
                            step("Could you do that? → yes")
                        }
                    case .take:
                        if take(itemAct.item), let got = pickedNow {
                            adventure?.carrying = a.carrying
                            adventure?.things = a.things
                            adventure?.placeThings = a.placeThings
                            step("You pick up → " + got + " (in your hands now)")
                        }
                    case .putDown, .handOver:
                        if let held = a.carrying.first(where: {
                            Self.similar($0, itemAct.item)
                                || Continuity.grounded($0, in: Continuity.wordSet(itemAct.item), share: 0.5)
                                || Continuity.grounded(itemAct.item, in: Continuity.wordSet($0), share: 0.5)
                        }) {
                            let givenItem = itemAct.remaining.isEmpty ? held : itemAct.item
                            if !itemAct.remaining.isEmpty, let hi = a.carrying.firstIndex(of: held) {
                                a.carrying[hi] = clip(itemAct.remaining, 60)
                            } else {
                                a.carrying.removeAll { $0 == held }
                                putDownThisTurn.append(held)
                            }
                            if itemAct.kind == .handOver {
                                let rec = !itemAct.recipient.isEmpty ? itemAct.recipient : r.to
                                if var rm = a.room, !rec.isEmpty, let idx = rm.things.firstIndex(where: { $0.isPerson && $0.name.caseInsensitiveCompare(rec) == .orderedSame }) {
                                    if !rm.things[idx].holding.contains(where: { Self.similar($0, givenItem) }) {
                                        rm.things[idx].holding.append(clip(givenItem, 50))
                                        a.room = rm
                                        adventure?.room = rm
                                    }
                                }
                                if !rec.isEmpty { handedOverThisTurn.append((item: givenItem, recipient: rec)) }
                                step("Gone from your hands → " + givenItem + (rec.isEmpty ? "" : " (to " + rec + ")") + (itemAct.remaining.isEmpty ? "" : " · keeping " + itemAct.remaining))
                            } else {
                                let key = a.location.lowercased()
                                if !a.location.isEmpty { a.placeThings[key] = Array(((a.placeThings[key] ?? a.things) + [givenItem]).suffix(30)) }
                                a.things = Array((a.things + [givenItem]).suffix(30))
                                step("You put down → " + givenItem + (itemAct.remaining.isEmpty ? "" : " · keeping " + itemAct.remaining))
                            }
                            adventure?.carrying = a.carrying
                            adventure?.things = a.things
                            adventure?.placeThings = a.placeThings
                        }
                    case .askBack:
                        let backItem = itemAct.item
                        if !backItem.isEmpty, !a.carrying.contains(where: { Self.similar($0, backItem) }) {
                            let recentText = a.transcript.dropLast().suffix(6).map(\.text).joined(separator: " ")
                            let npcHas = a.room?.people.contains { $0.kind == .person && $0.holding.contains { Self.similar($0, backItem) } } ?? false
                            if npcHas || Continuity.grounded(backItem, in: Continuity.wordSet(recentText), share: 0.5) {
                                a.carrying = Array((a.carrying + [backItem]).suffix(8))
                                if var rm = a.room, let i = rm.things.firstIndex(where: { $0.isPerson && $0.holding.contains { Self.similar($0, backItem) } }) {
                                    rm.things[i].holding.removeAll { Self.similar($0, backItem) }
                                    a.room = rm
                                    adventure?.room = rm
                                }
                                adventure?.carrying = a.carrying
                                gotBackThisTurn = backItem
                                step("You get back → " + backItem + " (in your hands again)")
                            }
                        }
                    }
                }
                decision = d
            } else {
                let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }
                if engaged.count == 1 { r.to = engaged[0].name }
            }
            routedThisTurn = decision
            read = r
        }

        // 2. Settle scene transitions & cast arrivals (gated directly by AI TurnRouter).
        let moment = ""
        if let pickedNow {
            extra.append("THE PLAYER PICKS UP THE " + pickedNow.uppercased() + " and is holding it now: show them doing it in this reply.")
            let hereNow = a.whereabouts.filter { $0.here != false }.map { Cards.card(for: $0, in: a)?.name ?? $0.name }
            let itemRes = a.ledger.evaluateTriggers(when: .takesItem, target: pickedNow, room: a.location, presentPeople: hereNow, carrying: a.carrying)
            if !itemRes.directives.isEmpty {
                extra += itemRes.directives
                step("Rule fired → " + itemRes.firedTitles.joined(separator: ", "))
            }
        }
        for hand in handedOverThisTurn {
            let recCard = a.cast.first { $0.name.caseInsensitiveCompare(hand.recipient) == .orderedSame }
            let whoCall = recCard.map { (!a.nameless || $0.known || $0.byPlayer) ? $0.name : Continuity.roleLabel($0.role.isEmpty ? $0.name : $0.role) } ?? hand.recipient
            extra.append("THE PLAYER HANDS THE " + hand.item.uppercased() + " TO " + whoCall.uppercased() + ": show them accepting it and keeping it in hand or right beside them so it stays with them.")
        }
        if !leaversThisTurn.isEmpty {
            let whoList = leaversThisTurn.joined(separator: " and ").uppercased()
            extra.append(whoList + (leaversThisTurn.count == 1 ? " LEAVES NOW" : " LEAVE NOW") + ", as the player wrote: show them going out in this reply. The player stays where they are.")
        }
        if !gotBackThisTurn.isEmpty { extra.append("THE " + gotBackThisTurn.uppercased() + " IS HANDED BACK TO THE PLAYER NOW, as they asked: show it given back. It is in their hands again.") }
        if !returnersThisTurn.isEmpty {
            let whoList = returnersThisTurn.joined(separator: " and ").uppercased()
            extra.append(whoList + (returnersThisTurn.count == 1 ? " COMES IN NOW" : " COME IN NOW") + ", as the player wrote: show them arriving and joining you here (keep every person distinct by their own name and role). They are here now; the player stays where they are.")
        }
        let looked: [Looks.Answer] = []
        if !hidden, !playerNarrates {
            var transition: SceneTransition? = nil
            if leaversThisTurn.isEmpty, !a.location.isEmpty, routedThisTurn?.move == .leaveRoom {
                stage = "Deciding the next scene"
                transition = await decideSceneTransition(a, read: read, input: input, parts: partsThisTurn)
                guard isCurrentTurn() else { rollbackIfOwned(); return }
                // Evaluate deterministic standing exit rules (e.g., a guard blocking a doorway without a pass)
                // BEFORE moving the player out of the room.
                if var tr = transition, tr.mode != .stay {
                    let hereNow = a.whereabouts.filter { $0.here != false }.map { Cards.card(for: $0, in: a)?.name ?? $0.name }
                    let exitRes = a.ledger.evaluateTriggers(
                        when: .approachesExit,
                        target: tr.place + " " + input,
                        room: a.location,
                        presentPeople: hereNow,
                        carrying: a.carrying
                    )
                    if !exitRes.directives.isEmpty {
                        extra += exitRes.directives
                        step("Rule fired → " + exitRes.firedTitles.joined(separator: ", "))
                    }
                    if exitRes.blockedExit {
                        tr.mode = .stay
                        transition = tr
                    }
                }
                if let tr = transition {
                    switch tr.mode {
                    case .stay:
                        routedThisTurn?.move = .stay
                        let engagedHere = a.whereabouts.filter { $0.here != false && $0.engaged == true }
                        if var r = read {
                            r.going = ""
                            r.newPlace = ""
                            if r.to.isEmpty, let first = engagedHere.first {
                                r.to = first.name
                                routedThisTurn?.to = first.name
                                if focusThisTurn.isEmpty { focusThisTurn = first.name }
                            }
                            read = r
                        }
                        if routedThisTurn?.inquiry == false, Inquiry.shouldRun(input: input, parts: partsThisTurn) {
                            routedThisTurn?.inquiry = true
                        }
                        step("Where does the next scene take place? → staying in " + a.location)
                    case .returning:
                        if var r = read {
                            r.going = tr.place
                            r.newPlace = ""
                            if !r.alsoTo.isEmpty, !tr.companions.contains(where: { $0.caseInsensitiveCompare(r.alsoTo) == .orderedSame }) { r.alsoTo = "" }
                            if !r.spot.isEmpty, let room = a.room, Adventure.zone(from: r.spot, in: room) == nil { r.spot = "" }
                            read = r
                        }
                        let withNote = tr.companions.isEmpty ? "" : " (with " + tr.companions.joined(separator: ", ") + (tr.together ? ", together" : "") + ")"
                        step("Where does the next scene take place? → returning to " + tr.place + withNote)
                    case .newPlace:
                        if var r = read {
                            r.going = "somewhere new"
                            r.newPlace = tr.place
                            r.spot = ""
                            if !r.alsoTo.isEmpty, !tr.companions.contains(where: { $0.caseInsensitiveCompare(r.alsoTo) == .orderedSame }) { r.alsoTo = "" }
                            read = r
                        }
                        arrivedHintType = tr.roomType.isEmpty ? nil : tr.roomType
                        arrivedHintIndoors = tr.indoors
                        let kindTag = tr.roomType.isEmpty ? "" : " [" + tr.roomType + (tr.indoors == true ? ", indoors" : tr.indoors == false ? ", outdoors" : "") + "]"
                        let withNote = tr.companions.isEmpty ? "" : " (with " + tr.companions.joined(separator: ", ") + (tr.together ? ", together" : "") + ")"
                        step("Where does the next scene take place? → new scene: " + tr.place + kindTag + withNote)
                    }
                    arrivedTogetherThisTurn = tr.mode != .stay && tr.together
                }
            } else if !a.location.isEmpty {
                transition = SceneTransition(mode: .stay, place: "", roomType: "", indoors: nil, companions: [], together: false)
            }
            var departingPeople: [String: Thing] = [:]
            if let curRoom = a.room {
                for p in curRoom.people where p.kind == .person {
                    departingPeople[p.name.lowercased()] = p
                }
            }
            let prevHereNames = Set(a.whereabouts.filter { $0.here != false }.map { $0.name.lowercased() })
            let visitedPlacesBeforeTurn = Set(a.places.map { $0.lowercased() })
            settle(&a, read: read ?? PlayerRead(), input: input, transition: transition)
            if read == nil { lastRead = "no usable reading; " + lastRead }
            if !a.location.isEmpty, a.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame {
                for n in Self.rejoin(&a) { step("Back with you → " + n) }
            }
            let companionsNow: [String] = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
            let movedNow = a.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
            let arrived = !a.location.isEmpty && movedNow
            returningToVisitedRoom = arrived && visitedPlacesBeforeTurn.contains(a.location.lowercased())
            arrivedThisTurn = arrived
            let arrivedCompanionKeys = arrived
                ? Set(a.whereabouts.filter { $0.here != false && prevHereNames.contains($0.name.lowercased()) }.map { $0.name.lowercased() })
                : Set<String>()
            broughtCompanionThisTurn = !arrivedCompanionKeys.isEmpty
            if arrived {
                a.spot = ""
                let existingRoom = a.rooms.first { $0.name.caseInsensitiveCompare(a.location) == .orderedSame }
                for idx in a.whereabouts.indices where a.whereabouts[idx].here != false {
                    let isLocalStationed = existingRoom?.named(a.whereabouts[idx].name)?.isPerson == true
                    if !isLocalStationed {
                        a.whereabouts[idx].at = a.location
                        a.whereabouts[idx].doing = ""
                    }
                }
                // Clear any stale addressee left behind in the previous room (TurnRouter ran before
                // the transition), honor any explicitly addressed local NPC in arrival speech,
                // keep an engaged companion as `to` (enabling fast fovea), or engage a stationed local NPC.
                let poleSpecialist: String = {
                    guard let next = a.caseBoard?.nextClue,
                          next.sourceKind == .person,
                          next.room.caseInsensitiveCompare(a.location) == .orderedSame else { return "" }
                    return next.sourceName
                }()
                let resolved = Self.resolveArrivalAddressee(
                    to: read?.to ?? "",
                    alsoTo: read?.alsoTo ?? "",
                    whereabouts: a.whereabouts,
                    preferredSpecialist: poleSpecialist,
                    input: input,
                    parts: partsThisTurn,
                    cast: a.cast
                )
                if let idx = resolved.autoEngageIndex {
                    if resolved.explicitLocalOverride {
                        for j in a.whereabouts.indices where a.whereabouts[j].here != false {
                            a.whereabouts[j].engaged = (j == idx)
                        }
                    } else {
                        a.whereabouts[idx].engaged = true
                    }
                }
                if var r = read {
                    r.to = resolved.to
                    r.alsoTo = resolved.alsoTo
                    read = r
                }
                if !resolved.to.isEmpty {
                    focusThisTurn = resolved.to
                } else if !focusThisTurn.isEmpty, !a.whereabouts.contains(where: { $0.here != false && $0.name.caseInsensitiveCompare(focusThisTurn) == .orderedSame }) {
                    focusThisTurn = ""
                }
                lastRead = "to " + (resolved.to.isEmpty ? "nobody" : resolved.to) + "; going: " + a.location
                let travelers = a.whereabouts.filter { $0.here != false && arrivedCompanionKeys.contains($0.name.lowercased()) }.map(\.name)
                if !travelers.isEmpty {
                    let fromNote = placeBeforeTurn.isEmpty ? "" : " from \(placeBeforeTurn)"
                    extra.append("COMPANION TRANSIT: You and " + travelers.joined(separator: " and ") + " walk into \(a.location) together\(fromNote)—briefly show them stepping in beside you rather than popping in from nowhere.")
                } else if arrivedTogetherThisTurn, !companionsNow.isEmpty {
                    extra.append("You and " + companionsNow.joined(separator: " and ") + " arrive right beside each other, staying close together.")
                }
                // Resolve any errand targeting the room the player just walked into.
                _ = CastMap.advanceErrands(&a)
                // Evaluate any standing rules triggered on entering this room.
                let arrivedHereNames = a.whereabouts.filter { $0.here != false }.map { Cards.card(for: $0, in: a)?.name ?? $0.name }
                let castNames = a.cast.filter { !$0.isPlayer }.map(\.name)
                let enterRes = a.ledger.evaluateTriggers(
                    when: .entersRoom,
                    target: a.location,
                    room: a.location,
                    presentPeople: arrivedHereNames,
                    carrying: a.carrying,
                    knownCast: castNames
                )
                if !enterRes.directives.isEmpty {
                    extra += enterRes.directives
                    step("Rule fired → " + enterRes.firedTitles.joined(separator: ", "))
                }
            } else {
                // Player stayed in the same room: expire stale unacted headings and advance offscreen errands (0 LLM calls).
                CastMap.tickHeadings(&a)
                let pulse = CastMap.advanceErrands(&a)
                for hail in pulse.commsHails {
                    if !commsSpeakersThisTurn.contains(where: { $0.caseInsensitiveCompare(hail.name) == .orderedSame }) {
                        commsSpeakersThisTurn.append(hail.name)
                    }
                    let withColleagues = hail.colleagues.isEmpty ? "" : " alongside " + hail.colleagues.joined(separator: " and ")
                    extra.append("INCOMING COMMS (\(hail.fromRoom)): \(hail.name) hails you over ship/radio comms from \(hail.fromRoom) (VOICE ONLY—\(hail.name) is NOT physically in \(a.location); never describe them walking over or touching you here). \(hail.name) is in \(hail.fromRoom)\(withColleagues) and briefly tells you over the speaker why they need you down in \(hail.fromRoom) in person right now.")
                    step("Offscreen comms → \(hail.name) from \(hail.fromRoom)")
                }
                for ret in pulse.returningNow {
                    if !returnersThisTurn.contains(where: { $0.caseInsensitiveCompare(ret.name) == .orderedSame }) {
                        returnersThisTurn.append(ret.name)
                    }
                    if !ret.broughtAlong.isEmpty,
                       !returnersThisTurn.contains(where: { $0.caseInsensitiveCompare(ret.broughtAlong) == .orderedSame }) {
                        returnersThisTurn.append(ret.broughtAlong)
                    }
                    let doorPhrase = ret.doorWall.map { "through the \($0) door " } ?? ""
                    let fetchPhrase = ret.fetchedItem.isEmpty ? "" : " carrying \(ret.fetchedItem)"
                    let withPhrase = ret.broughtAlong.isEmpty ? "" : " together with \(ret.broughtAlong)"
                    extra.append("RETURNING: \(ret.name) walks back into \(a.location) \(doorPhrase)from \(ret.fromRoom)\(withPhrase)\(fetchPhrase) (now physically back in the room, standing near the entrance) to report back about: \(ret.task).")
                    step("Returned → \(ret.name)\(withPhrase)\(fetchPhrase) from \(ret.fromRoom)")
                }
                // Player-initiated outgoing comms: runs AFTER advanceErrands so a summoned officer
                // answers over comms on THIS turn and walks in on the NEXT turn (never teleporting).
                if !commsToThisTurn.isEmpty,
                   !returnersThisTurn.contains(where: { $0.caseInsensitiveCompare(commsToThisTurn) == .orderedSame }) {
                    let awayRoom: String = {
                        if let w = a.whereabouts.first(where: { $0.name.caseInsensitiveCompare(commsToThisTurn) == .orderedSame }) {
                            return w.place?.roomName ?? w.leftAt ?? "another room"
                        }
                        return "another room"
                    }()
                    let spokenWords = TurnRouter.splitTurn(input: input, parts: partsThisTurn).said
                    let commsBody = spokenWords.isEmpty ? input : spokenWords
                    if Self.hasCommsSummonCue(commsBody),
                       !a.location.isEmpty,
                       CastMap.summonOverComms(&a, name: commsToThisTurn, to: a.location, task: "reporting to \(a.location)") {
                        commsSummonedThisTurn = true
                        extra.append("OUTGOING COMMS (\(commsToThisTurn) is in \(awayRoom)): You hail \(commsToThisTurn) over ship/radio comms. \(commsToThisTurn) answers clearly over the speaker (VOICE ONLY—\(commsToThisTurn) is NOT physically in \(a.location) yet; never describe them standing beside you here), acknowledges your order, and says they are heading to \(a.location) right now.")
                        step("Comms summon → \(commsToThisTurn) heading to \(a.location)")
                    } else {
                        extra.append("OUTGOING COMMS (\(commsToThisTurn) is in \(awayRoom)): You hail \(commsToThisTurn) over ship/radio comms. \(commsToThisTurn) answers clearly over the speaker (VOICE ONLY—\(commsToThisTurn) is NOT physically in \(a.location); never describe them walking beside you or touching controls here).")
                        step("Outgoing comms → \(commsToThisTurn) (in \(awayRoom))")
                    }
                    adventure?.whereabouts = a.whereabouts
                    adventure?.rooms = a.rooms
                }
                if !pulse.commsHails.isEmpty || !pulse.returningNow.isEmpty {
                    adventure?.whereabouts = a.whereabouts
                    adventure?.rooms = a.rooms
                }
            }
            let facingNow: [String] = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
            step("Who are you talking to? → " + (facingNow.isEmpty ? "nobody in particular" : facingNow.joined(separator: ", ")))
            step("Are you going anywhere? → " + (movedNow ? (a.location.isEmpty ? "somewhere new" : a.location) : "staying"))
            if arrived, !a.rooms.contains(where: { $0.name.caseInsensitiveCompare(a.location) == .orderedSame }) {
                stage = "Drawing " + a.location
                lapFrom = Date()
                adventure = a
                await furnishRoom(story: "THE PLAYER: " + clip(input, 300) + "\nTHE PLAYER GOES TO: " + a.location,
                                  hintType: arrivedHintType,
                                  hintIndoors: arrivedHintIndoors,
                                  arrivingPeople: departingPeople,
                                  arrivedCompanions: arrivedCompanionKeys)
                guard isCurrentTurn() else { rollbackIfOwned(); return }
                if let drawn = adventure { a = drawn }
                if let r = a.room, r.name.caseInsensitiveCompare(a.location) == .orderedSame {
                    roomDrawnBeforeReply = r.id
                    step("What is this place like? → drawn: " + r.objects.prefix(6).map { Zone.short($0.name) }.joined(separator: ", "))
                }
                lap("drawing " + a.location)
            }
            let back = !a.location.isEmpty && a.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
            let seenClock: Int? = a.placeClock[a.location.lowercased()]
            var awayMinutes = 0
            if let c = a.clock, let then = seenClock { awayMinutes = max(0, c - then) }
            let activeCrisis = a.caseBoard != nil && a.caseBoard?.resolved != true
            let awayLongEnough: Bool = {
                if activeCrisis { return awayMinutes >= 45 }
                if a.clock != nil && seenClock != nil { return awayMinutes >= 20 }
                if let seen = a.placeSeen[a.location.lowercased()] { return a.playerTurns - seen >= Self.catchUpTurns }
                return false
            }()
            if back, let seen = a.placeSeen[a.location.lowercased()], awayLongEnough {
                let gap = a.playerTurns - seen
                stage = "Catching up on " + a.location
                lapFrom = Date()
                let changes = await catchUp(&a, turns: gap, minutes: awayMinutes, then: seenClock)
                guard isCurrentTurn() else { rollbackIfOwned(); return }
                lap("catching up")
                if !changes.isEmpty {
                    extra.append("SINCE YOU WERE LAST HERE: " + changes.joined(separator: " "))
                    catchUpNotes += changes.map { "While you were away: " + $0 }
                    lastRead += "; caught up on " + a.location + " after \(gap) turns away"
                    step("What changed while you were away? → " + changes.joined(separator: " "))
                }
            }
            // Newcomer arrival narrated by the player (gated by AI cast_event specialist; never fires
            // when all arriving people already matched existing cast members).
            if !castActionThisTurn.newcomers.isEmpty, !arrivedThisTurn {
                stage = "Is someone new coming in?"
                lapFrom = Date()
                let q0 = Date()
                let raw = (try? await llm.complete(system: nil, prompt: context + "\n\n" + Prompts.newcomer + "\nThe form:",
                                                   options: .init(maxTokens: 70, temperature: 0.2, repetitionPenalty: 1.1,
                                                                  grammar: JSONGrammar.yesNo("new", then: "name", 30, and: "role", 60)))) ?? ""
                noteQ("turn", "Is someone new coming in?", raw, since: q0)
                guard isCurrentTurn() else { rollbackIfOwned(); return }
                lap("someone new")
                let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
                var came: String? = nil
                let recent: String = a.transcript.suffix(6).map(\.text).joined(separator: " ")
                if (m["new"] as? String) == "yes" {
                    let role = (m["role"] as? String) ?? ""
                    let proposedName = (m["name"] as? String) ?? ""
                    came = addNewcomer(&a, name: proposedName, role: role, about: input + " " + recent, engaged: true)
                    if came == nil, let byRole = Self.roleName(role) {
                        came = addNewcomer(&a, name: byRole, role: role, about: input + " " + recent, engaged: true)
                    }
                    if came == nil, let firstHint = castActionThisTurn.newcomers.first, let byHint = Self.roleName(firstHint) {
                        came = addNewcomer(&a, name: byHint, role: firstHint, about: input + " " + recent, engaged: true)
                    }
                }
                if let came {
                    let others: String = a.cast.filter { $0.name != came }.map(\.name).joined(separator: " or ")
                    extra.append("A NEW PERSON COMES IN: " + came + ". They are their own person" + (others.isEmpty ? "" : ", not " + others)
                                 + ": show them arriving, and let them speak for themselves.")
                    lastRead += "; new person: " + came
                    step("Is someone new coming in? → " + came)
                } else {
                    step("Is someone new coming in? → no")
                }
            }
        }
        if fov {
            let inquiryAboutOther = (routedThisTurn?.inquiry == true) && !(routedThisTurn?.about ?? "").isEmpty
            foveaTold = revealName(&a, input: input, to: read?.to ?? "", introduced: introduced, nameAsk: nameAskThisTurn, about: routedThisTurn?.about ?? "", inquiryAboutOther: inquiryAboutOther)
            adventure = a
        } else if playerNarrates {
            let told = revealName(&a, input: input, to: "", introduced: introduced)
            if !told.isEmpty { extra.append("NAME: " + told + " Say it in this reply.") }
            adventure = a
        }
        stage = "Gathering the world"
        // Arriving somewhere paints the whole place: its card and what is in it.
        let arrivedNow = !hidden && !a.location.isEmpty && a.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
        let around = arrivedNow || looked.contains { $0.look.kind == .around }
        let pick = Cards.pick(a, input: hidden ? "" : input, opening: opening, around: around, asking: playerAsks)
        // What the briefing shows from the lookups: everything but what the scene already holds
        // (the place card, the full card of whoever the player is facing, the things around).
        let facing = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
        let lookedLines: [String] = looked.compactMap { ans in
            if ans.lines.isEmpty || ans.look.kind == .around { return nil }
            if ans.look.kind == .whereAmI, !a.location.isEmpty, ans.lines.count < 2 { return nil }
            if ans.look.kind == .lookAt, facing.contains(where: { $0.caseInsensitiveCompare(ans.look.target) == .orderedSame }) { return nil }
            if ans.look.kind == .lookAt, a.location.caseInsensitiveCompare(ans.look.target) == .orderedSame { return nil }
            let label: String = ans.look.text.prefix(1).uppercased() + String(ans.look.text.dropFirst())
            let said: String = clip(ans.text, 420)
            return label + ": " + said
        }
        extra += a.fixes.filter { $0.hasPrefix(Self.checked) }.suffix(2).map { "CORRECTION: " + String($0.dropFirst(Self.checked.count)) }
        if !a.playerName.isEmpty, !nameTold(a), !a.nameless {
            let knew = a.cast.filter(\.known).map(\.name)
            extra.append("Nobody here knows the player's name (\(a.playerName)) because the player has not said it"
                         + (knew.isEmpty ? "" : ", except " + knew.joined(separator: ", ") + ", who already knew them") + ". No one else says it.")
        }

        // 3. Paint.
        let going = arrivedNow
        var notes = groundedNotes(a, input: input, going: going, opening: opening, playerNarrates: playerNarrates, playerAsks: playerAsks)
        if arrivedNow {
            let publicPatronHint = a.caseBoard == nil
                ? " If this is a public place (a restaurant, café, bar, shop, bakery, or street), naturally include the ordinary local people who belong here at this hour—a waiter, host, bartender, or a few patrons at other tables."
                : ""
            notes.insert("THE PLAYER ARRIVES AT " + a.location.uppercased() + ": bring it to life from the place card and what is around, with sound, smell, light and texture." + publicPatronHint, at: 0)
        }
        var system = groundedSystem(a)
        let card = Cards.briefing(a, pick: pick, looked: lookedLines, extra: extra, notes: notes, moment: moment)
        // The yes/no pass's question and answer, for "Copy with prompts".
        var gateLog = ""
        // What the yes/no pass let in and left out, for the story export.
        var foveaView: [String] = []
        // The room as the grid holds it, in plain words (the opening and other briefings get it too).
        var roomSent: [String] = Fovea.roomView(a)
        let roomBlock: String = roomSent.isEmpty ? "" : "\n" + roomSent.joined(separator: "\n") + "\nKeep to this layout: who stands where, and what is between you."
        var lead = "[GAME MASTER BRIEFING: private, for this reply only]\n" + card + roomBlock + "\n[END OF BRIEFING]\n\n" + (hidden ? "INSTRUCTION: " : "THE PLAYER: ") + input
        var missionGuidanceThisTurn = false
        if fov {
            // 1. AI-first in-room locomotion & seating: runs ONLY when the unified AI TurnRouter
            // decided `move == .inRoom` (0 ms on pure chat and room departures; catches every
            // natural locomotion phrase like "I go up to the bartender" or "I sidle over to Dolores").
            // Runs BEFORE Fovea.items & Fovea.sceneContext so new coordinates, facing, focus,
            // and 3-point eye sightlines drive the storyteller's entire perspective redraw.
            if let r = a.room, !a.location.isEmpty, r.name.caseInsensitiveCompare(a.location) != .orderedSame { a.syncGrid() }
            let isBrandNewRoom = roomDrawnBeforeReply != nil && a.room?.id == roomDrawnBeforeReply
            let shouldCheckInRoom = !isBrandNewRoom && !arrivedNow && a.room?.player != nil
                && routedThisTurn?.move == .inRoom
            var arrangedLog = ""
            var moves = false
            var arrangedByAI = false
            var arrangedCompanions: Set<String> = []
            if shouldCheckInRoom {
                stage = "Arranging the room"
                lapFrom = Date()
                if let arr = await planRoomArrangement(a, input: input, read: read, lastReply: lastGMBefore) {
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    let applied = Self.applyRoomArrangement(&a, arr, targetName: read?.to ?? "")
                    arrangedByAI = true
                    if applied.changed {
                        moves = applied.relocated
                        walkedThisTurn = applied.relocated || applied.postureChanged
                        placedByPlan = true
                        arrangedLog = applied.log
                        arrangedCompanions = applied.movedCompanions
                        for cname in applied.movedCompanions { plannedThisTurn[cname] = true }
                        if let newTarget = applied.engagedPerson, !newTarget.isEmpty {
                            if var r = read {
                                r.to = newTarget
                                read = r
                            }
                            focusThisTurn = newTarget
                        }
                        if applied.relocated {
                            var safeLog = applied.log
                            if a.nameless {
                                for c in a.cast where !c.isPlayer && !c.known && !c.byPlayer {
                                    let role = Continuity.roleLabel(c.role.isEmpty ? c.name : c.role)
                                    safeLog = safeLog.replacingOccurrences(of: c.name, with: role, options: .caseInsensitive)
                                }
                            }
                            extra.append("You just moved on the room map (\(safeLog)): describe the scene from your NEW spot, distance, and line of sight in RIGHT NOW (what is now in front of you vs. behind you).")
                        }
                        adventure?.room = a.room
                        adventure?.spot = a.spot
                        adventure?.whereabouts = a.whereabouts
                        if !applied.log.isEmpty { step("Arrange → " + applied.log) }
                    }
                }
                lap("arrange")
            }

            // Every card item, marked yes or no for this moment; only the yeses reach the storyteller.
            stage = "What matters right now?"
            lapFrom = Date()
            let items: [Fovea.Item] = Fovea.items(a, input: input, asking: playerAsks)
            let going = read?.going ?? ""
            let talk = !arrivedNow && !(read?.to ?? "").isEmpty && (going.isEmpty || going == "staying")
                && (read?.newPlace ?? "").isEmpty && !moves
            let useFastFovea = talk || (!isBrandNewRoom && a.room?.built == true)
            talkThisTurn = talk
            talkWithThisTurn = talk ? (read?.to ?? "") : ""
            if useFastFovea { maxOut = max(maxOut, 500) }
            if arrivedNow { maxOut = max(maxOut, 650) }
            var keep: [Bool] = []
            if !items.isEmpty, !useFastFovea {
                var intent = Fovea.PlayerIntent()
                if let r = read {
                    intent.to = r.to; intent.going = r.going; intent.newPlace = r.newPlace
                    intent.takes = r.takes; intent.putsDown = r.putsDown; intent.tells = r.tells
                }
                let ask: String = Fovea.gatePrompt(a, input: input, intent: Fovea.intent(intent), lastReply: lastGMBefore, items: items)
                let q0 = Date()
                let raw = (try? await llm.complete(system: nil, prompt: ask,
                                                   options: .init(maxTokens: 12 + items.count * 9, temperature: 0.1, repetitionPenalty: 1.0,
                                                                  grammar: JSONGrammar.gate(count: items.count)))) ?? ""
                noteQ("turn", "Which cards does the reply need? (yes/no pass)", raw, since: q0)
                guard isCurrentTurn() else { rollbackIfOwned(); return }
                let m: [String: Any] = Fovea.parseGateAnswer(raw)
                keep = Fovea.chosen(items, answer: m, input: input)
                gateLog = ask + " " + raw
                lap("what matters")
            }
            var kept: [Fovea.Item] = []
            for (i, item) in items.enumerated() where i < keep.count && keep[i] { kept.append(item) }
            if useFastFovea {
                let first = Cards.first(read?.to ?? "").lowercased()
                if first.count > 1 {
                    let partnerPat = "\\b" + NSRegularExpression.escapedPattern(for: first) + "\\b"
                    kept = items.filter { item in
                        if item.kind == "other" || item.text.hasPrefix("Toward what you came for") { return false }
                        if item.text.lowercased().range(of: partnerPat, options: .regularExpression) != nil { return true }
                        if arrivedNow && (item.text.hasPrefix("Who you are:") || item.text.hasPrefix("How you feel:")) { return true }
                        return false
                    }
                } else {
                    // Solo room (e.g. Captain's Ready Room) or unaddressed turn in a built room:
                    // RIGHT NOW already gives the full room layout, fixtures, sightlines, and exits;
                    // deterministically pull carried items, arrival cues, and input-matched cards in 0 ms.
                    let inputKeys = Cards.keywords(input)
                    kept = items.filter { item in
                        if item.kind == "other" || item.text.hasPrefix("Toward what you came for") { return false }
                        if item.kind == "have" { return true }
                        if arrivedNow && (item.text.hasPrefix("Who you are:") || item.text.hasPrefix("How you feel:")
                                          || item.text.hasPrefix("Around you:") || item.text.hasPrefix("A door ")) {
                            return true
                        }
                        if !inputKeys.isEmpty && !Cards.keywords(item.text).isDisjoint(with: inputKeys) {
                            return true
                        }
                        return false
                    }
                }
            }
            let said = input.lowercased()
            for c in a.lore where c.kind == .person && !c.isPlayer && !c.byPlayer && c.name.caseInsensitiveCompare(read?.to ?? "") != .orderedSame {
                let first = Cards.first(c.name).lowercased()
                let role = c.role.lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
                func named(_ w: String) -> Bool { w.count > 2 && said.range(of: "\\b" + NSRegularExpression.escapedPattern(for: w) + "\\b", options: .regularExpression) != nil }
                let invited = !(read?.alsoTo ?? "").isEmpty && c.name.caseInsensitiveCompare(read?.alsoTo ?? "") == .orderedSame
                guard invited || named(first) || named(role) else { continue }
                for item in items where !kept.contains(where: { $0.text == item.text })
                    && item.text.lowercased().range(of: "\\b" + NSRegularExpression.escapedPattern(for: first) + "\\b", options: .regularExpression) != nil {
                    kept.append(item)
                }
            }
            foveaYes = Set(kept.map(\.kind))
            foveaView = []
            for item in items {
                let mark: String = kept.contains(where: { $0.text == item.text }) ? "  + " : "  - "
                foveaView.append(mark + Fovea.clip(item.text, 90))
            }
            var events: [String] = extra + notes
            if let aboutName = routedThisTurn?.about, !aboutName.isEmpty,
               let c = a.cast.first(where: { $0.name.caseInsensitiveCompare(aboutName) == .orderedSame }) {
                let call = (!a.nameless || c.known || c.byPlayer) ? Cards.first(c.name) : Continuity.roleLabel(c.role.isEmpty ? c.name : c.role)
                events.append("The player asks about " + call + ": answer about them clearly.")
            }
            if !foveaTold.isEmpty { events.insert(foveaTold, at: 0) }
            stage = "Planning the moment"
            let goingNow = (read?.going ?? "").lowercased()
            stayingThisTurn = !arrivedNow && (goingNow.isEmpty || goingNow == "staying") && (read?.newPlace ?? "").isEmpty
            answerSizeThisTurn = ""
            let needSaid = (read?.plan["needs"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .")).lowercased()
            physicalThisTurn = !talk || !(read?.takes ?? "").isEmpty || !(read?.putsDown ?? "").isEmpty || !(read?.spot ?? "").isEmpty
                || !pickedThisTurn.isEmpty || !putDownThisTurn.isEmpty || !gotBackThisTurn.isEmpty
                || (read?.plan["gets_up"] ?? "") == "yes" || !["", "empty", "none", "nothing", "n/a", "no"].contains(needSaid)
            let preMovePos = a.room?.player.map { Cell(x: $0.x, y: $0.y) }
            let preMoveSpot = a.spot
            let plan = await planMoment(&a, input: input, to: read?.to ?? "", pre: read?.plan ?? [:], arrangedByAI: arrangedByAI, arrangedCompanions: arrangedCompanions)
            guard isCurrentTurn() else { rollbackIfOwned(); return }
            let postMovePos = a.room?.player.map { Cell(x: $0.x, y: $0.y) }
            if preMovePos != postMovePos || preMoveSpot != a.spot {
                // Prune any stale pre-move location & nearby-object cards if planMoment moved someone.
                kept.removeAll { $0.text.hasPrefix("Where you are in the room:") || $0.text.hasPrefix("Around you:") }
                foveaYes = Set(kept.map(\.kind))
                foveaView = items.map { item in
                    (kept.contains(where: { $0.text == item.text }) ? "  + " : "  - ") + Fovea.clip(item.text, 90)
                }
            }
            adventure?.room = a.room
            adventure?.spot = a.spot
            adventure?.whereabouts = a.whereabouts
            let combinedLog = [arrangedLog, plan.log].filter { !$0.isEmpty }.joined(separator: "; ")
            if !combinedLog.isEmpty { step("Plan → " + combinedLog); lastRead += "; plan: " + combinedLog }
            lap("plan")
            events.insert(contentsOf: plan.brief, at: 0)
            // Guided AI Inquiry Mode: gated directly by the AI TurnRouter's `inquiry` flag (or
            // `Inquiry.shouldRun` fallback only if the router returned nil). Pulls exact ground
            // truth from room grid, outfits, sightlines, ties, objects, or earlier dialogue.
            var partnerNow = !(read?.to ?? "").isEmpty ? (read?.to ?? "") : focusThisTurn
            var inquiryResult = Inquiry.Result()
            let asksWhatNext: Bool = {
                guard a.caseBoard != nil else { return false }
                let low = input.lowercased()
                let pat = #"\b(?:what\s+(?:do|should|are)\s+(?:we|i)\s+(?:need\s+to\s+|supposed\s+to\s+)?do\s+(?:next|now)|what\s+we\s+need\s+to\s+do\s+(?:next|now)|what(?:'s|’s|\s+is|\s+comes)\s+next|where\s+(?:do|should)\s+(?:we|i)\s+go\s+(?:next|now)|wait\s+(?:until|till)\s+the\s+end)\b"#
                return low.range(of: pat, options: .regularExpression) != nil
            }()
            let shouldInquire = asksWhatNext || (routedThisTurn.map { $0.inquiry } ?? Inquiry.shouldRun(input: input, parts: partsThisTurn))
            if !arrivedNow, shouldInquire {
                lapFrom = Date()
                inquiryResult = await runInquiry(a, input: input, partner: partnerNow)
                guard isCurrentTurn() else { rollbackIfOwned(); return }
                inquiryRanThisTurn = true
                inquiryAskedPartnerLife = inquiryResult.askedPartnerLife
                inquiryAskedAboutOthers = inquiryResult.askedAboutOthers
                inquiryAskedPlayerInfo = inquiryResult.categories.contains(.playerInfo)
                if !inquiryResult.logSummary.isEmpty {
                    step("Inquiry fetched → " + inquiryResult.logSummary)
                    lastRead += "; inquiry: " + inquiryResult.logSummary
                }
                for otherName in inquiryResult.askedAboutOthers {
                    if let c = a.cast.first(where: { $0.name.caseInsensitiveCompare(otherName) == .orderedSame }) {
                        let call = (!a.nameless || c.known || c.byPlayer) ? Cards.first(c.name) : Continuity.roleLabel(c.role.isEmpty ? c.name : c.role)
                        let inSameRoom = a.whereabouts.first(where: { Cards.card(for: $0, in: a)?.id == c.id })?.here != false
                        let detailHint = (inquiryResult.categories.contains(.clothing) || inSameRoom)
                            ? "exact outfit, position, and relationship; invent nothing"
                            : "where they are and how you know them; invent nothing"
                        let cue = "The player is asking about \(call): answer concretely from GROUND TRUTH FOR THIS QUESTION above (\(detailHint))."
                        if !events.contains(where: { $0.contains(call) && $0.contains("asking about") }) {
                            events.append(cue)
                        }
                    }
                }
                lap("inquiry")
            }
            // Guided Multi-Room Adventure CaseBoard: deterministic unlock gates (open, item, and
            // targeted ~0.8s confrontation check ONLY when the partner holds an eligible locked clue).
            // Locked clue details are NEVER passed to the storyteller (anti-spoiler invariant).
            var executingFinaleThisTurn = false
            var warnEarlyActionThisTurn = false
            var unlockedMissionLeadThisTurn = false
            var newlyHookedThisTurn = false
            if var board = a.caseBoard {
                if arrivedNow, !board.isReadyForFinale,
                   let nextRoom = board.nextClue?.room, !nextRoom.isEmpty,
                   nextRoom.caseInsensitiveCompare(a.location) == .orderedSame {
                    board.warnedEarlyAction = false
                }
                var redelivered: [CaseClue] = []
                var freshlyUnlocked: [CaseClue] = []
                var newlyHooked: [CaseClue] = []
                var polePartner = partnerNow
                let presentNames = a.whereabouts.filter { $0.here != false }.map(\.name)
                let spokeOnArrival = !(partsThisTurn?.said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                if !(arrivedNow && !spokeOnArrival) {
                    redelivered += board.takeUndelivered(room: a.location, talkingTo: partnerNow)
                    freshlyUnlocked += board.unlockOpen(room: a.location, talkingTo: partnerNow, inspectedObjects: inquiryResult.targets.objects)
                } else if !inquiryResult.targets.objects.isEmpty {
                    freshlyUnlocked += board.unlockOpen(room: a.location, talkingTo: "", inspectedObjects: inquiryResult.targets.objects)
                }
                if !pickedThisTurn.isEmpty {
                    freshlyUnlocked += board.unlockByItem(pickedThisTurn)
                }
                for hand in handedOverThisTurn {
                    freshlyUnlocked += board.unlockByItem(hand.item, recipient: hand.recipient)
                }
                // Collaborative A→B→C→D Story Poles:
                // - Silent arrival hooks Stage A deterministically (0 ms) so the NPC greets and frames
                //   the local dilemma instead of pre-solving or shooing the player out the door.
                // - Speaking/acting while a local pole is unseen or hooked runs 1 fast think-first
                //   engagement check: off-topic/quirky banter (e.g. wearing a pirate hat) stays in
                //   Stage A with living presence; engaging the dilemma resolves Stage B→C → Stage D.
                if !board.resolved, !commsSummonedThisTurn, commsToThisTurn.isEmpty,
                   let localPole = board.activeLocalPole(room: a.location, talkingTo: partnerNow, presentPeople: presentNames) {
                    let isPersonPole = localPole.sourceKind == .person
                    let specialist = isPersonPole ? localPole.sourceName : ""
                    let voiceDepartureOnly = Self.isDepartureOnlyOnArrival(
                        arrivedNow: arrivedNow,
                        pole: localPole,
                        input: input,
                        parts: partsThisTurn,
                        inspectedObjects: inquiryResult.targets.objects,
                        adventure: a
                    )
                    if (arrivedNow && !spokeOnArrival) || voiceDepartureOnly {
                        let hooked = board.hookLocal(room: a.location, talkingTo: partnerNow, presentPeople: presentNames)
                        if !hooked.isEmpty, !specialist.isEmpty { polePartner = specialist }
                        newlyHooked += hooked
                    } else if localPole.matchesObjectInspection(in: input, inspectedObjects: inquiryResult.targets.objects),
                              let resolvedPole = board.discover(id: localPole.id) {
                        if !specialist.isEmpty { polePartner = specialist }
                        freshlyUnlocked.append(resolvedPole)
                    } else {
                        let cq = CaseBoard.collaborationPrompt(
                            clue: localPole,
                            partner: isPersonPole ? (specialist.isEmpty ? partnerNow : specialist) : "",
                            input: input,
                            alreadyHooked: localPole.stage == .hooked,
                            arrivedNow: arrivedNow,
                            parts: partsThisTurn,
                            lastReply: lastGMBefore
                        )
                        let cq0 = Date()
                        let craw = (try? await llm.complete(
                            system: nil,
                            prompt: cq,
                            options: .init(maxTokens: 120, temperature: 0.05, repetitionPenalty: 1.0, grammar: JSONGrammar.collaborationCheck)
                        )) ?? ""
                        noteQ("turn", "Did you trigger \(localPole.title)?", craw, since: cq0)
                        guard isCurrentTurn() else { rollbackIfOwned(); return }
                        if CaseBoard.parseCollaboration(craw), let resolvedPole = board.discover(id: localPole.id) {
                            if !specialist.isEmpty { polePartner = specialist }
                            freshlyUnlocked.append(resolvedPole)
                        } else if localPole.stage == .unseen {
                            let hooked = board.hookLocal(room: a.location, talkingTo: partnerNow, presentPeople: presentNames)
                            if !hooked.isEmpty, !specialist.isEmpty { polePartner = specialist }
                            newlyHooked += hooked
                        }
                    }
                    if isPersonPole, !polePartner.isEmpty, (!freshlyUnlocked.isEmpty || !newlyHooked.isEmpty),
                       polePartner.caseInsensitiveCompare(partnerNow) != .orderedSame,
                       let idx = a.whereabouts.firstIndex(where: { $0.here != false && $0.name.caseInsensitiveCompare(polePartner) == .orderedSame }) {
                        // Clean eye-contact handoff: when the pole specialist steps in and takes the
                        // floor (without an explicit multi-person group address), switch `engaged`
                        // and RoomGrid facing so the "With <Name>" pill matches who is speaking.
                        if (read?.alsoTo ?? "").isEmpty {
                            for j in a.whereabouts.indices where a.whereabouts[j].here != false {
                                a.whereabouts[j].engaged = (j == idx)
                            }
                        } else {
                            a.whereabouts[idx].engaged = true
                        }
                        if var r = a.room, let me = r.player {
                            Placer.turn(&r, me.id, toward: polePartner)
                            if let specThing = r.named(polePartner) {
                                Placer.turn(&r, specThing.id, toward: "you")
                            }
                            a.room = r
                            adventure?.rooms = a.rooms
                        }
                        adventure?.whereabouts = a.whereabouts
                        read?.to = polePartner
                        focusThisTurn = polePartner
                        partnerNow = polePartner
                        // Re-foveate card bullets for the new pole specialist so the previous
                        // addressee's bullets never appear under the specialist's header.
                        let refreshedItems = Fovea.items(a, input: input, asking: playerAsks)
                        let firstSpec = Cards.first(polePartner).lowercased()
                        if firstSpec.count > 1 {
                            let specPat = "\\b" + NSRegularExpression.escapedPattern(for: firstSpec) + "\\b"
                            kept = refreshedItems.filter { item in
                                if item.kind == "other" || item.text.hasPrefix("Toward what you came for") { return false }
                                return item.text.lowercased().range(of: specPat, options: .regularExpression) != nil
                            }
                            foveaYes = Set(kept.map(\.kind))
                            foveaView = refreshedItems.map { item in
                                (kept.contains(where: { $0.text == item.text }) ? "  + " : "  - ") + Fovea.clip(item.text, 90)
                            }
                        }
                    }
                }
                if !board.resolved, !(arrivedNow && !spokeOnArrival),
                   let candidate = board.eligibleConfrontations(talkingTo: partnerNow, room: a.location).first {
                    let q = CaseBoard.confrontationPrompt(clue: candidate, partner: partnerNow, input: input)
                    let q0 = Date()
                    let raw = (try? await llm.complete(
                        system: nil,
                        prompt: q,
                        options: .init(maxTokens: 120, temperature: 0.05, repetitionPenalty: 1.0, grammar: JSONGrammar.confrontationCheck)
                    )) ?? ""
                    noteQ("turn", "Did you ask about \(candidate.title)?", raw, since: q0)
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    if CaseBoard.parseConfrontation(raw), let unlocked = board.discover(id: candidate.id) {
                        freshlyUnlocked.append(unlocked)
                    }
                }
                for c in newlyHooked {
                    step("Story pole [Stage A] → " + c.title)
                }
                for c in freshlyUnlocked {
                    step("Story pole [Stage C] → " + c.title)
                }
                // Detect when the player gives the final order/action:
                // - When a local pole is still being redelivered on this turn (e.g. player answering an NPC's
                //   stall question "Are we ready to begin?"), finish delivering that pole instead of hijacking
                //   the turn into an early Finale!
                // - If ready (or already warned once about unchecked rooms): play out the complete finale.
                // - If acting early before key reports are in (first time): warn once in character
                //   about the unchecked rooms instead of looping or fake-starting a countdown.
                if newlyHooked.isEmpty,
                   CaseBoard.shouldCheckCommit(board: board, arrivedNow: arrivedNow, spokeOnArrival: spokeOnArrival, newlyUnlockedCount: freshlyUnlocked.count, pendingRedeliveryCount: redelivered.count, isCommsSummon: commsSummonedThisTurn, currentRoom: a.location, input: input) {
                    let fq = CaseBoard.finaleCommandPrompt(objective: board.objective, input: input, lastReply: lastGMBefore, ready: board.isReadyForFinale, finaleHint: board.finalePrompt)
                    let fq0 = Date()
                    let fraw = (try? await llm.complete(
                        system: nil,
                        prompt: fq,
                        options: .init(maxTokens: 120, temperature: 0.05, repetitionPenalty: 1.0, grammar: JSONGrammar.finaleCheck)
                    )) ?? ""
                    noteQ("turn", "Are you triggering the mission finale?", fraw, since: fq0)
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    if CaseBoard.parseFinaleCommand(fraw) {
                        if board.isReadyForFinale || board.warnedEarlyAction {
                            executingFinaleThisTurn = true
                            blindOverrideThisTurn = !board.isReadyForFinale
                            pendingFinaleResolutionThisTurn = true
                            redelivered = []
                            for idx in board.clues.indices { board.clues[idx].needsRedelivery = false }
                            // Only count genuine in-place commands toward the 2nd-attempt anti-loop fallback;
                            // combined arrival+command turns still resolve on attempt 1 via `verifyResolutionPrompt`,
                            // while accidental triggers on travel or radio turns can never force-resolve the mission.
                            if !arrivedNow && commsToThisTurn.isEmpty {
                                board.finaleAttempts += 1
                            }
                            maxOut = max(maxOut, 650)
                            events.removeAll {
                                $0.hasPrefix("THE PLAYER ASKED A QUESTION:")
                                    || $0.hasPrefix("THE PLAYER IS MOVING:")
                                    || $0.hasPrefix("The player asks about ")
                            }
                            step("Mission finale → executing resolution")
                        } else {
                            warnEarlyActionThisTurn = true
                            board.warnedEarlyAction = true
                            step("Mission early command → warning once about unchecked leads")
                        }
                    }
                }
                let newlyUnlocked = executingFinaleThisTurn ? [] : (redelivered + freshlyUnlocked)
                if !newlyUnlocked.isEmpty || !newlyHooked.isEmpty {
                    maxOut = max(maxOut, 650)
                }
                unlockedMissionLeadThisTurn = !newlyUnlocked.isEmpty
                newlyHookedThisTurn = !newlyHooked.isEmpty
                pendingDeliveryClueIDsThisTurn = freshlyUnlocked.map(\.id)
                a.caseBoard = board
                a.ledger.sync(with: board)
                adventure?.caseBoard = board
                adventure?.ledger = a.ledger
                if !freshlyUnlocked.isEmpty {
                    // Clear pre-discovery busy work & stale earlier-scene talk summaries for NPCs
                    // in this room so finished procedures never bleed into later turns.
                    let presentKeys = Set(a.whereabouts.filter { $0.here != false }.map { $0.name.lowercased() })
                    for idx in a.whereabouts.indices where a.whereabouts[idx].here != false {
                        a.whereabouts[idx].doing = ""
                    }
                    if var rm = a.room {
                        for idx in rm.things.indices where rm.things[idx].kind == .person {
                            rm.things[idx].doing = ""
                        }
                        a.room = rm
                        adventure?.room = rm
                    }
                    for k in presentKeys { a.talkSummary.removeValue(forKey: k) }
                    adventure?.whereabouts = a.whereabouts
                    adventure?.talkSummary = a.talkSummary
                }
                if !newlyUnlocked.isEmpty {
                    // Drop any stale "Doing right now:" line (e.g. "explaining the need for a bio-scan")
                    // from GROUND TRUTH so it never contradicts DISCOVERY UNLOCKED ("completes immediately").
                    inquiryResult.sections = inquiryResult.sections.map { sec in
                        sec.components(separatedBy: "\n")
                            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("- Doing right now:") }
                            .joined(separator: "\n")
                    }
                }
                if let mIdx = inquiryResult.sections.firstIndex(where: { $0.hasPrefix("Mission & clues status") }) {
                    inquiryResult.sections[mIdx] = "Mission & clues status (ground truth):\n  - " + board.statusSummary(in: a)
                }
                let missionInInquiry = inquiryResult.sections.contains(where: { $0.hasPrefix("Mission & clues status") })
                let nextInOtherRoom = board.nextClue.map { !$0.room.isEmpty && $0.room.caseInsensitiveCompare(a.location) != .orderedSame } ?? false
                if warnEarlyActionThisTurn || (missionInInquiry && newlyUnlocked.isEmpty && (board.isReadyForFinale || nextInOtherRoom)) {
                    missionGuidanceThisTurn = true
                }
                events += board.briefingLines(
                    in: a,
                    partner: polePartner,
                    room: a.location,
                    newlyUnlocked: newlyUnlocked,
                    newlyHooked: newlyHooked,
                    executingFinale: executingFinaleThisTurn,
                    warnEarlyAction: warnEarlyActionThisTurn,
                    missionInInquiry: missionInInquiry,
                    commsTo: commsToThisTurn,
                    lingering: freshlyUnlocked.isEmpty && !missionInInquiry && !arrivedNow
                )
            } else if !a.activeThreads.isEmpty {
                events.append("ACTIVE THREADS YOU SET IN MOTION (gentle background gravity—keep living presence first, never nag or force a checklist, and never invent distractions that derail what the player is pursuing): " + a.activeThreads.joined(separator: "; "))
            }
            if let cd = a.ledger.countdown, cd.isActive, let rem = cd.remaining(at: a.clock), rem <= 0, !executingFinaleThisTurn {
                let cons = cd.consequence.isEmpty ? "the window has closed" : cd.consequence
                events.append("DEADLINE PASSED (\(cd.remainingText(at: a.clock) ?? "time up")): \(cd.label) is already past—\(cons). Show the honest aftermath/consequence instead of pretending minutes are still left.")
            }
            // Scheduled world events & reactive NPC triggers (topic mentions, first meet).
            _ = a.ledger.advanceEvents(at: a.clock)
            // Defer draining scheduled world events off busy DISCOVERY UNLOCKED / FINALE turns so
            // they don't get buried under PRIORITY #1 and lost; they fire cleanly on the next open turn.
            let dueAlerts = (!unlockedMissionLeadThisTurn && !executingFinaleThisTurn)
                ? a.ledger.drainEventAlerts()
                : []
            if !dueAlerts.isEmpty {
                let placeNow = a.location.isEmpty ? "this room" : a.location
                events += dueAlerts.map { alert in
                    "\(alert) — MUST HAPPEN IN THIS REPLY: weave this concrete sensory moment or comm/intercom interruption clearly into the scene (using only what can be heard, seen, or received from \(placeNow), never showing people in another room directly)."
                }
                step("Scheduled event → " + dueAlerts.joined(separator: "; "))
            }
            let hereForTriggers = a.whereabouts.filter { $0.here != false }.map { Cards.card(for: $0, in: a)?.name ?? $0.name }
            if !hidden && !input.isEmpty {
                let topicRes = a.ledger.evaluateTriggers(
                    when: .mentionsTopic,
                    target: input,
                    room: a.location,
                    presentPeople: hereForTriggers,
                    carrying: a.carrying
                )
                if !topicRes.directives.isEmpty {
                    events += topicRes.directives
                    step("Rule fired → " + topicRes.firedTitles.joined(separator: ", "))
                }
            }
            if !partnerNow.isEmpty {
                let meetRes = a.ledger.evaluateTriggers(
                    when: .onFirstMeet,
                    target: partnerNow,
                    room: a.location,
                    presentPeople: hereForTriggers,
                    carrying: a.carrying
                )
                if !meetRes.directives.isEmpty {
                    events += meetRes.directives
                    step("Rule fired → " + meetRes.firedTitles.joined(separator: ", "))
                }
            }
            adventure?.ledger = a.ledger
            let hasActiveRuleThisTurn = events.contains { $0.hasPrefix("ACTIVE RULE (") }
            if arrivedNow, !executingFinaleThisTurn {
                if returningToVisitedRoom {
                    if !partnerNow.isEmpty {
                        events.append("ARRIVAL PACING: Keep stepping back into \(a.location) to 1 crisp sentence without re-describing the room or \(Cards.first(partnerNow))'s appearance, and move straight into their reaction and spoken words.")
                    } else {
                        events.append("ARRIVAL PACING: Keep stepping back into \(a.location) to 1 crisp sentence without re-describing the room from scratch.")
                    }
                } else if !partnerNow.isEmpty {
                    events.append("ARRIVAL PACING: Keep the opening sensory impression of \(a.location) crisp (2–3 vivid sentences) so \(Cards.first(partnerNow))'s reaction and spoken words land clearly and completely in this reply.")
                } else if hasActiveRuleThisTurn {
                    events.append("ARRIVAL PACING: Keep the opening sensory impression of \(a.location) vivid (3–5 sentences) and make sure the ACTIVE RULE moment happens clearly right as you step in.")
                } else {
                    events.append("ARRIVAL PACING: Keep the opening sensory impression of \(a.location) crisp and vivid (2–4 sentences) so the scene lands cleanly and completely.")
                }
            }
            // Room background chores: only generate in open-ended Experience Simulator scenes
            // (never during guided CaseBoard missions, intimate 1-on-1 talks, or arrivals).
            if !pickedThisTurn.isEmpty || !handedOverThisTurn.isEmpty, !a.location.isEmpty {
                // An object changed hands (e.g. player took Dolores's needle): drop cached chores
                // so a stale "stitching her dress" line doesn't contradict the new state.
                a.ambience.removeValue(forKey: a.location.lowercased() + " ~steps")
                adventure?.ambience = a.ambience
            }
            if a.caseBoard == nil, !talk, !arrivedNow, pickedThisTurn.isEmpty, handedOverThisTurn.isEmpty, let room = a.room, room.name.caseInsensitiveCompare(a.location) == .orderedSame {
                let key = a.location.lowercased() + " ~steps"
                let folk = room.people.filter { $0.kind == .person }.map(\.name)
                if a.ambience[key] == nil, !folk.isEmpty {
                    stage = "What goes on here"
                    let things = room.objects.filter { $0.icon != "rug" }.map { Fovea.bare($0.name) }.prefix(8).joined(separator: ", ")
                    let isOpeningRoom = a.rooms.first?.id == room.id
                    let placeContext = isOpeningRoom
                        ? "THE STORY: " + clip(a.bible, 400)
                        : "THIS PLACE: " + [room.inside, room.outside].filter { !$0.isEmpty }.joined(separator: " ")
                    let q = placeContext + "\nWHEN: " + Fovea.whenWhere(a) + "\nTHE ROOM: " + a.location + (things.isEmpty ? "" : " (" + things + ")")
                        + "\nTHE PEOPLE HERE: " + folk.map { n in
                            let role = a.cast.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.role ?? ""
                            return n + (role.isEmpty ? "" : " (" + role + ")")
                        }.joined(separator: ", ")
                        + "\nQUESTION: Name three small, ordinary things the people here get on with over the next while, in order. Each fits THIS PLACE and uses only what is in THE ROOM. Each one sentence starting with a person's name, at most 12 words. Never the player, never \"you\".\nOutput ONLY one JSON object:\n{\"steps\":[\"three sentences\"]}\nThe form:"
                    let q0 = Date()
                    let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 120, temperature: 0.6, repetitionPenalty: 1.1,
                                                                                         grammar: JSONGrammar.strings("steps", max: 3, chars: 90)))) ?? ""
                    noteQ("plan", "What goes on here?", raw, since: q0)
                    guard isCurrentTurn() else { rollbackIfOwned(); return }
                    let steps = (((JSONExtract.object(raw) ?? Self.salvageJSON(raw))["steps"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { $0.count > 8 && !Self.echoesPrompt($0) }
                        .filter { $0.range(of: #"(?i)\b(the player|you|your)\b"#, options: .regularExpression) == nil }
                    a.ambience[key] = steps.joined(separator: " | ")
                    adventure?.ambience = a.ambience
                }
                let steps = (a.ambience[key] ?? "").components(separatedBy: " | ").filter { !$0.isEmpty }
                let turn = a.playerTurns
                if !steps.isEmpty, turn >= 3, turn % 3 == 0 {
                    events.append("Meanwhile in the room (one passing touch, then back to the talk): " + steps[(turn / 3 - 1) % steps.count])
                }
            }
            let roomAsked = inquiryResult.forceDetailedRoom
            roomAskedThisTurn = roomAsked
            let lookedLines: [String] = looked.filter { l in
                !(roomAsked && [.whoIsHere, .around].contains(l.look.kind)) && !l.text.isEmpty
            }.map { $0.look.text + ": " + clip($0.text, 260) }
            if !lookedLines.isEmpty { events.append("Recalled / looked up: " + lookedLines.joined(separator: " | ")) }
            let inquiryHasRoomDetails = inquiryResult.sections.contains(where: { $0.hasPrefix("Room details") })
            if roomAsked && !inquiryHasRoomDetails {
                let view = Fovea.roomView(a).filter { !$0.hasPrefix("THE ROOM:") }
                if !view.isEmpty { events.append("The player asked about the room. Ground your answer in what is really here: " + view.joined(separator: " ")) }
            }
            let alsoTo = (read?.alsoTo ?? "").caseInsensitiveCompare(read?.to ?? "") == .orderedSame ? "" : (read?.alsoTo ?? "")
            alsoThisTurn = alsoTo
            if !alsoTo.isEmpty, !(read?.to ?? "").isEmpty {
                events.append("The player is addressing both " + Cards.first(read?.to ?? "") + " and " + Cards.first(alsoTo) + "; both can respond naturally in turn.")
            }
            if !partnerNow.isEmpty, !missionGuidanceThisTurn, let sum = a.talkSummary[partnerNow.lowercased()], !sum.isEmpty {
                events.insert("Earlier in your conversation with " + partnerNow + " (you have already been talking—build on this naturally without re-introducing themselves or repeating earlier fidgets/deadlines): " + sum, at: 0)
            }
            if talk {
                let y = Fovea.year(a)
                if !y.isEmpty {
                    events.append("It is " + y + ": everyday details, prices, and references belong to that time.")
                }
            }
            // Keep conversation naturally two-way (~every other turn): if someone is with you and
            // the previous reply didn't ask you a spoken question, nudge them to show real curiosity.
            // Skip during mission climax, early-action warning, or fresh mission lead briefings so
            // briefings stay crisp and finales resolve completely instead of stopping to chat.
            let addressingOmnipresent = a.omnipresentCast.contains {
                $0.name.caseInsensitiveCompare(read?.to ?? "") == .orderedSame
            }
            let someoneHere = (!partnerNow.isEmpty && !addressingOmnipresent) || a.whereabouts.contains(where: { $0.here != false })
            let aloneNoVoice = !someoneHere && !addressingOmnipresent && commsSpeakersThisTurn.isEmpty && returnersThisTurn.isEmpty
            if aloneNoVoice {
                let hasLocalObjectPole: Bool = {
                    guard let next = a.caseBoard?.nextClue, !next.discovered, next.sourceKind != .person else { return false }
                    return next.room.isEmpty || next.room.caseInsensitiveCompare(a.location) == .orderedSame
                }()
                events.removeAll {
                    $0.hasPrefix("THE PLAYER ASKED A QUESTION:")
                        || (!hasLocalObjectPole && ($0.hasPrefix("SCENE HERE:") || $0.hasPrefix("SCENE HERE (STILL OPEN):")))
                }
                let placeLabel = a.location.isEmpty ? "this room" : a.location
                events.append("YOU ARE ALONE IN \(placeLabel) RIGHT NOW: nobody else is physically in \(placeLabel) with you. Describe the quiet room and answer any question plainly from GROUND TRUTH without inventing anyone speaking or bursting through the door. End on a grounded sensory image of the room—NEVER add a meta prompt like 'What do you do?', 'What do you say or do next?', or 'Your turn to act.'")
            }
            if !executingFinaleThisTurn, !warnEarlyActionThisTurn, !unlockedMissionLeadThisTurn,
               !newlyHookedThisTurn, !hasActiveRuleThisTurn,
               someoneHere, let lastReply = a.transcript.last(where: { $0.role == .gm })?.text,
               !Self.hasSpokenQuestion(lastReply) {
                events.append("Keep the conversation two-way: after reacting, let them show genuine curiosity about you and ask one natural, specific question (never a list of options).")
            }
            // Place the grounding and character portrait cleanly in SYSTEM, and keep the final
            // user message as the player's actual words/action so the model stays in natural
            // conversational flow instead of form-filling mode.
            let sceneCtx = Fovea.sceneContext(a, arrived: arrivedNow, roomAsked: roomAsked, talk: talk,
                                              events: events, kept: kept, talkTo: talk ? (read?.to ?? "") : nil,
                                              also: alsoTo, reach: physicalThisTurn,
                                              inquirySections: inquiryResult.sections,
                                              executingFinale: executingFinaleThisTurn,
                                              aboutOther: routedThisTurn?.about ?? "",
                                              commsSpeakers: commsSpeakersThisTurn,
                                              returning: returningToVisitedRoom)
            system = Fovea.system(a, nameless: a.nameless, playerNamed: !a.nameless || nameTold(a), age: PlayerDetails.saved.age, talk: talk, executingFinale: executingFinaleThisTurn)
                + "\n\n" + sceneCtx
            lead = Fovea.playerTurn(
                input: input,
                parts: partsThisTurn,
                to: read?.to ?? "",
                also: alsoTo,
                arrivedFrom: arrivedNow ? placeBeforeTurn : "",
                arrivedTo: arrivedNow ? a.location : "",
                commsTo: commsToThisTurn,
                sayThenDo: sayThenDoThisTurn
            )
            roomSent = sceneCtx.components(separatedBy: "\n").filter { $0.hasPrefix("When and where:") || $0.hasPrefix("The room:") || $0.hasPrefix("You are ") || $0.hasPrefix("In view") }
            let shown: String = talk ? "conversation with " + (read?.to ?? "them") + (alsoTo.isEmpty ? "" : " and " + alsoTo) + " (light grid anchor)" : kept.isEmpty ? "room and who you face" : kept.map { Fovea.clip($0.text, 50) }.joined(separator: "; ")
            step("What matters right now? → " + shown + " (\(items.count - kept.count) of \(items.count) left out)")
            lastRead += "; foveated: \(kept.count) of \(items.count) card items in"
        } else if opening {
            let items: [Fovea.Item] = Fovea.items(a, input: "", asking: false)
            let kept: [Fovea.Item] = Array(items.filter { ["you", "other", "person", "have", "around"].contains($0.kind) && !$0.text.contains("out of sight") }.prefix(10))
            foveaView = items.map { it in (kept.contains(where: { $0.text == it.text }) ? "  + " : "  - ") + Fovea.clip(it.text, 90) }
            system = Fovea.system(a, nameless: a.nameless, playerNamed: !a.nameless || nameTold(a), age: PlayerDetails.saved.age)
            lead = Fovea.lead(a, input: input, arrived: true, events: extra + notes, kept: kept, instruction: true)
            roomSent = lead.components(separatedBy: "\n").filter { $0.hasPrefix("THE ROOM") || $0.hasPrefix("WHERE YOU ARE") || $0.contains(" Now: ") }
        }
        // Keep a rich word-for-word conversation thread: up to 14 messages on talk turns and up to
        // 10 messages on in-room physical turns, so moving or picking up a glass never wipes memory.
        // On explicit post-pole mission-guidance queries ("what do I do now?"), keep only the last
        // 2 turns so earlier finished-step drama never overrides GROUND TRUTH / NEXT STEP.
        let budget = LLMService.contextBudget - maxOut - Self.safetyTokens
        var used = Self.tokens(system) + Self.tokens(lead)
        var kept: [StoryTurn] = []
        let past = hidden ? a.transcript : Array(a.transcript.dropLast())
        let compactHistory = missionGuidanceThisTurn || pendingFinaleResolutionThisTurn
        let aloneInNewRoom = !a.whereabouts.contains(where: { $0.here != false })
            && commsSpeakersThisTurn.isEmpty && returnersThisTurn.isEmpty
        let switchedSpeakerRoom = arrivedNow && !broughtCompanionThisTurn
            && (aloneInNewRoom || !focusThisTurn.isEmpty || a.whereabouts.contains(where: { $0.here != false && $0.engaged == true }))
        let dropPriorVoice = blindOverrideThisTurn || switchedSpeakerRoom
        let windowCount = dropPriorVoice ? 0 : (compactHistory ? 2 : (talkThisTurn ? Self.talkWindow : (arrivedNow ? 2 : Self.roomWindow)))
        let windowTokens = compactHistory ? 320 : (talkThisTurn ? Self.talkWindowTokens : (arrivedNow ? 420 : 750))
        var talkUsed = 0
        for t in past.suffix(windowCount).reversed() {
            var t = t
            if t.text.count > 1400 { t.text = "…" + String(t.text.suffix(1400)) }
            let cost = Self.tokens(t.text) + 8
            if !kept.isEmpty, used + cost > budget || talkUsed + cost > windowTokens { break }
            talkUsed += cost
            kept.insert(t, at: 0)
            used += cost
        }
        var history = kept.map { ChatTurn(role: $0.role == .player ? .user : .assistant, text: $0.text) }
        if history.first?.role == .assistant { history.insert(ChatTurn(role: .user, text: "(The story begins.)"), at: 0) }
        history.append(ChatTurn(role: .user, text: lead))
        if a.nameless {
            let told = nameTold(a)
            system = Continuity.unnamed(system, in: a, playerTold: told)
            history = history.map { ChatTurn(role: $0.role, text: Continuity.unnamed($0.text, in: a, playerTold: told)) }
            // "the bartender (the bartender)" once the name is hidden: the role is said once.
            func once(_ t: String) -> String {
                t.replacingOccurrences(of: #"(?i)\b(the [a-z' -]{2,40}?) \(\1\)"#, with: "$1", options: .regularExpression)
            }
            system = once(system)
            history = history.map { ChatTurn(role: $0.role, text: once($0.text)) }
        }
        // Exactly what the storyteller was sent, for "Copy with prompts".
        var sent: [String] = ["SYSTEM:\n" + system]
        for t in history { sent.append((t.role == .user ? "USER" : "ASSISTANT") + ":\n" + t.text) }
        if !gateLog.isEmpty { sent.insert("YES/NO PASS (asked before the reply):\n" + gateLog, at: 0) }
        let sentPrompt: String = sent.joined(separator: "\n\n")
        stage = "The storyteller is writing"
        a.gmWait = Date().timeIntervalSince(ticked)
        lapFrom = Date()
        var firstWord = true
        let engagedName = a.whereabouts.first(where: { $0.here != false && $0.engaged == true })?.name ?? ""
        let defaultVoiceSpeaker = !(read?.to ?? "").isEmpty ? (read?.to ?? "") : (!focusThisTurn.isEmpty ? focusThisTurn : engagedName)
        // Per-paragraph Kokoro streaming:
        // - In 0–1 NPC rooms (or with Character Voices off), every finished paragraph streams straight to
        //   Kokoro while Gemma keeps generating the rest of the reply (via cooperative MLXGate yield).
        // - In 2+ NPC rooms with Character Voices on, pure-narration lead paragraphs (0 quotes) still stream
        //   immediately in the narrator voice; paragraphs from the first spoken quote onward wait for the
        //   single batched LLM `attributeQuoteSpeakers` pass so character voices stay 100% accurate.
        let commsNamesForVoice = Set(commsSpeakersThisTurn.map { $0.lowercased() })
        let hereNamesForVoice = Set(a.whereabouts.filter { $0.here != false }.map { $0.name.lowercased() }).union(commsNamesForVoice)
        let presentCastForVoice = a.cast.filter { !$0.isPlayer && ($0.omnipresent || hereNamesForVoice.contains($0.name.lowercased())) }
        let effectiveVoiceCastCount = presentCastForVoice.isEmpty ? a.cast.filter { !$0.isPlayer }.count : presentCastForVoice.count
        let needsMultiNPCVoicePass = shouldNarrate && VoiceCast.enabled && effectiveVoiceCastCount >= 2
        let hideUnnamedPlayer = !nameTold(a) && !a.cast.contains(where: \.known)
        let playerNameSnapshot = a.playerName
        var streamedParaOffset = 0
        var streamedParaCount = 0
        var hitQuotedParaInMultiNPC = false
        func flushCompletedParagraphs(_ currentReply: String) {
            guard self.shouldNarrate, !hitQuotedParaInMultiNPC else { return }
            while streamedParaOffset < currentReply.count {
                let startIdx = currentReply.index(currentReply.startIndex, offsetBy: streamedParaOffset)
                let tail = currentReply[startIdx...]
                guard let sep = tail.range(of: "\n\n") else { break }
                let paraRaw = String(currentReply[startIdx..<sep.lowerBound])
                let hasQuotes = paraRaw.contains("\"") || paraRaw.contains("“") || paraRaw.contains("”")
                let needsVoiceAttr = needsMultiNPCVoicePass || (VoiceCast.enabled && Self.hasExternalVoiceCue(in: paraRaw))
                if needsVoiceAttr && hasQuotes {
                    hitQuotedParaInMultiNPC = true
                    break
                }
                var cleanedPara = Self.tidy(paraRaw)
                if hideUnnamedPlayer { cleanedPara = Self.dropName(playerNameSnapshot, from: cleanedPara) }
                cleanedPara = Self.dropNameFromNarration(playerNameSnapshot, from: cleanedPara)
                cleanedPara = VoiceCast.repairQuotes(cleanedPara)
                if !cleanedPara.isEmpty {
                    self.narrator.feed(cleanedPara + "\n\n")
                    streamedParaCount += 1
                }
                streamedParaOffset = currentReply.distance(from: currentReply.startIndex, to: sep.upperBound)
            }
        }
        AmbientSoundscape.shared.setMood(AmbientSoundscape.mood(for: a))
        if shouldNarrate {
            narrator.setCast(a.cast, facts: a.facts, defaultSpeaker: defaultVoiceSpeaker, worldHint: VoiceCast.worldHint(for: a))
            narrator.begin()
        }
        var reply = ""
        var interrupted = false
        var presence: PresenceFilter? = nil
        var redrawn = false
        if !opening, !hidden {
            let f = PresenceFilter(absent: absentPeople(a, input: input, plan: moment),
                                   earlier: a.transcript.filter { $0.role == .gm }.suffix(3).map(\.text), player: input,
                                   answers: answerWords(a, input: input))
            if !f.idle { presence = f }
        }
        let streamTemp: Float = talkThisTurn ? 0.78 : 0.82
        do {
            for try await piece in llm.stream(system: system, history: history,
                                              options: .init(maxTokens: maxOut, temperature: streamTemp, topP: 0.92, repetitionPenalty: 1.06, yieldToUrgent: shouldNarrate)) {
                if firstWord {
                    firstWord = false
                    lap("first word of the reply")
                }
                if presence != nil {
                    _ = presence!.feed(piece)
                    reply = presence!.accepted
                    // Show only sentences that passed the filter (never unjudged pending text that
                    // might get slapped away and erased from the chat bubble mid-stream).
                    streaming = reply
                    if !reply.isEmpty, stage != "" {
                        stage = ""; thinkingSince = nil; forge?.close()
                        if !shouldNarrate { ComputerSounds.shared.stopHum() }
                    }
                    flushCompletedParagraphs(reply)
                } else {
                    if stage != "" {
                        stage = ""; thinkingSince = nil; forge?.close()
                        if !shouldNarrate { ComputerSounds.shared.stopHum() }
                    }
                    reply += piece
                    streaming = reply
                    flushCompletedParagraphs(reply)
                }
            }
            if presence != nil {
                _ = presence!.finish(restore: false)
                reply = presence!.accepted
                streaming = reply
                if !reply.isEmpty, stage != "" {
                    stage = ""; thinkingSince = nil; forge?.close()
                    if !shouldNarrate { ComputerSounds.shared.stopHum() }
                }
                flushCompletedParagraphs(reply)
            }
        } catch LLMError.interrupted {
            interrupted = true
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
        let lastGM = a.transcript.last { $0.role == .gm }?.text ?? ""
        let leftRepeats = !shouldNarrate && (presence?.echoes ?? 0) > 0 && !lastGM.isEmpty && !Self.tidy(reply).isEmpty && Self.similar(lastGM, Self.tidy(reply))
        if !interrupted, !Task.isCancelled, presence != nil, Self.tidy(reply).isEmpty || leftRepeats {
            redrawn = true
            streaming = ""
            streamedParaOffset = 0
            streamedParaCount = 0
            hitQuotedParaInMultiNPC = false
            if stage.isEmpty { stage = "The storyteller is writing" }
            var f = PresenceFilter(absent: absentPeople(a, input: input, plan: moment),
                                   earlier: a.transcript.filter { $0.role == .gm }.suffix(3).map(\.text), player: input,
                                   answers: answerWords(a, input: input))
            do {
                for try await piece in llm.stream(system: system, history: history,
                                                  options: .init(maxTokens: maxOut, temperature: 0.82, topP: 0.92, repetitionPenalty: 1.12, yieldToUrgent: shouldNarrate)) {
                    _ = f.feed(piece)
                    reply = f.accepted
                    streaming = reply
                    if !reply.isEmpty, stage != "" {
                        stage = ""; thinkingSince = nil; forge?.close()
                        if !shouldNarrate { ComputerSounds.shared.stopHum() }
                    }
                    flushCompletedParagraphs(reply)
                }
                _ = f.finish(restore: false)
                reply = f.accepted
                streaming = reply
                flushCompletedParagraphs(reply)
            } catch LLMError.interrupted {
                interrupted = true
            } catch {
                if !Task.isCancelled, isCurrentTurn() { self.error = error.localizedDescription }
            }
            presence = f
        }
        if interrupted || (reply.isEmpty && AppActivity.shared.inBackground) {
            if isCurrentTurn() {
                narrator.stop()
                ComputerSounds.shared.stopHum()
                stage = ""
                thinkingSince = nil
                streaming = ""
                rollbackIfOwned()
                interruptedTurn = (input, hidden, forceFinal)
                trace("FLAGGED", "Turn interrupted (app left foreground) — queued to resume automatically")
            } else {
                rollbackIfOwned()
            }
            return
        }
        guard isCurrentTurn() else {
            rollbackIfOwned()
            return
        }
        if !shouldNarrate { ComputerSounds.shared.stopHum() }
        stage = ""
        thinkingSince = nil
        reply = Self.tidy(reply)
        // Written twice and still nothing through the filter: the second draft as written beats no reply.
        if reply.isEmpty, redrawn, !interrupted, let p = presence { reply = Self.tidy(p.raw) }
        reply = Self.endAtSentence(reply)
        if !nameTold(a), !a.cast.contains(where: \.known) { reply = Self.dropName(a.playerName, from: reply) }
        reply = Self.dropNameFromNarration(a.playerName, from: reply)
        reply = VoiceCast.repairQuotes(reply)
        guard !reply.isEmpty, isCurrentTurn() else {
            let reason = Task.isCancelled ? "cancelled" : (self.error.map { "error: \($0)" } ?? "empty reply")
            if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) {
                trace("FLAGGED", "Turn rolled back (\(reason))")
                streaming = ""
            }
            rollbackIfOwned()
            return
        }
        if let now = adventure, now.id == a.id { a.takeMemory(from: now) }
        if opening { checkPronouns(&a, texts: [a.bible, reply]) }
        // A name the storyteller made up for the person the player is with is put right in code.
        var nameFix = ""
        if !hidden, !opening {
            let namey = nameAskThisTurn != .none || introduced
            if let fixed = Self.fixMadeUpName(&a, reply: reply, namey: namey, playerSaid: input) {
                reply = fixed.reply
                nameFix = fixed.note
                namesThisTurn.append(fixed.name)
            }
        }
        // Finish speaking any remaining paragraphs that weren't streamed early:
        // - Multi-NPC scenes run one batched LLM `attributeQuoteSpeakers` pass over the full reply for
        //   context and queue the remaining quoted paragraphs seamlessly behind the opening narration.
        // - 0–1 NPC scenes feed the final tail paragraph directly and close the stream.
        if shouldNarrate {
            let finalParas = reply
                .components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let remainingReply = finalParas.dropFirst(min(streamedParaCount, finalParas.count)).joined(separator: "\n\n")
            let finalNeedsVoiceAttr = needsMultiNPCVoicePass || (VoiceCast.enabled && Self.hasExternalVoiceCue(in: remainingReply))
            if finalNeedsVoiceAttr, !remainingReply.isEmpty {
                let allSpeakers = await attributeQuoteSpeakers(reply: reply, adventure: a, defaultSpeaker: defaultVoiceSpeaker)
                guard isCurrentTurn() else {
                    if Self.taskStillOwnsEngine(taskGen: gen, currentGen: self.taskGeneration) { streaming = "" }
                    rollbackIfOwned()
                    return
                }
                let streamedPrefix = finalParas.prefix(min(streamedParaCount, finalParas.count)).joined(separator: "\n\n")
                let skippedQuotes = streamedPrefix.isEmpty ? 0 : VoiceCast.extractQuotesWithContext(streamedPrefix).count
                let tailSpeakers = skippedQuotes < allSpeakers.count ? Array(allSpeakers.dropFirst(skippedQuotes)) : allSpeakers
                narrator.speakAttributed(remainingReply, quoteSpeakers: tailSpeakers)
            } else {
                if !remainingReply.isEmpty {
                    narrator.feed(remainingReply + "\n\n")
                }
                narrator.finish()
            }
            if !narrator.speaking { ComputerSounds.shared.stopHum() }
        }
        settleClock(&a, reply: reply, opening: opening)
        // Grid check pass: verify the prose against the room grid without choking the conversation.
        // If it passes, it flies untouched; any spatial slips become gentle grounding notes for next turn.
        var gridReport: GridCheck.Report? = nil
        lastGridReport = nil
        if !opening {
            var gr = GridCheck.check(reply: reply, in: a, focus: focusThisTurn, commsSpeakers: commsSpeakersThisTurn, skipAwayRegex: true)
            let suspectedAway = GridCheck.suspectedAwayIntrusions(reply: reply, in: a, commsSpeakers: commsSpeakersThisTurn)
            for hit in suspectedAway {
                let vp = GridCheck.verifyAwayPresencePrompt(
                    person: hit.name,
                    currentRoom: a.location,
                    elsewhereDesc: hit.locationDesc,
                    snippet: hit.snippet
                )
                let v0 = Date()
                let vraw = (try? await llm.complete(
                    system: nil,
                    prompt: vp,
                    options: .init(maxTokens: 125, temperature: 0.05, repetitionPenalty: 1.0, grammar: JSONGrammar.awayPresenceCheck)
                )) ?? ""
                noteQ("turn", "Is \(hit.name) mistakenly depicted in \(a.location)?", vraw, since: v0)
                if GridCheck.parseAwayPresence(vraw) {
                    gr.hardIssues.append("\(hit.name) is elsewhere (\(hit.locationDesc)).")
                }
            }
            gridReport = gr
            lastGridReport = gr
            trace("CODE", "Grid check → " + gr.summary)
            a.fixes.removeAll { $0.hasPrefix(Self.checked) }
            a.fixes += continuitySlips(a, reply: reply).map { Self.checked + $0 }
            for note in gr.hardIssues + gr.softNotes {
                if !a.fixes.contains(where: { $0.contains(note) }) {
                    a.fixes.append(Self.checked + note)
                }
            }
            for p in presence?.caught ?? [] {
                a.fixes.append(Self.checked + "\(p.name) is not with the player: \(p.name) is \(Continuity.placed(p.at)) and stays out of the scene until the story shows them arriving.")
            }
        }
        a.scene = Cards.sceneLine(a)

        lap(redrawn ? "rest of the reply (written twice)" : "rest of the reply")
        // Behind the scenes, for the story export: short, and every step shown.
        var before: [String] = []
        if !nameFix.isEmpty { before.append("NAME CHECK: " + nameFix) }
        if let gr = gridReport { before.append("GRID CHECK: " + gr.summary) }
        if !hidden {
            if let d = routedThisTurn {
                var parts = ["move: \(d.move.rawValue)", "to: \(d.to.isEmpty ? "nobody" : d.to)"]
                if !d.alsoTo.isEmpty { parts.append("also_to: \(d.alsoTo)") }
                if !d.about.isEmpty { parts.append("about: \(d.about)") }
                if d.inquiry { parts.append("inquiry: yes") }
                if !d.extras.isEmpty { parts.append("extra: " + d.extras.map(\.rawValue).sorted().joined(separator: ", ")) }
                if !castActionThisTurn.isEmpty { parts.append("cast: \(castActionThisTurn.summary)") }
                if nameAskThisTurn != .none { parts.append("asks_name: \(nameAskThisTurn.rawValue)") }
                before.append("ROUTE: " + parts.joined(separator: " · "))
            } else if read == nil, !playerNarrates {
                before.append("READ: nothing usable came back; code settled the scene alone")
            } else if let r = read {
                let to: String = r.to.isEmpty ? "nobody" : r.to
                let motion: String = r.going.isEmpty ? "staying" : "going: " + r.going
                before.append("LOOK: to \(to) · \(motion)")
            } else {
                before.append("READ: skipped (the player is narrating; their words are canon)")
            }
            if !lastRead.isEmpty { before.append("SETTLED IN CODE: " + lastRead) }
            if let pickedNow { before.append("IN YOUR HANDS NOW: " + pickedNow) }
        }
        if !looked.isEmpty {
            let lines: [String] = looked.map { ans in
                let who: String = ans.look.byCode ? " (added by code)" : ""
                return "  - " + ans.look.text + who + " → " + clip(ans.text.isEmpty ? "nothing" : ans.text, 160)
            }
            before.append("LOOKED UP:\n" + lines.joined(separator: "\n"))
        }
        if fov || opening {
            before.append("WHAT MATTERS (+ in, - left out):\n" + (foveaView.isEmpty ? "  (no card items)" : foveaView.joined(separator: "\n")))
        } else {
            let inView: [String] = pick.why.map { "  - " + $0 }
            before.append("IN VIEW:\n" + inView.joined(separator: "\n"))
        }
        if !roomSent.isEmpty { before.append("THE ROOM AS TOLD (from the map):\n" + roomSent.map { "  " + $0 }.joined(separator: "\n")) }
        let noteLines: [String] = extra.map { clip($0, 90) } + notes.map { clip($0, 90) }
        if !noteLines.isEmpty { before.append("NOTES: " + noteLines.joined(separator: " | ")) }
        let turnTokens = kept.reduce(0) { $0 + Self.tokens($1.text) + 8 }
        let systemTokens: Int = Self.tokens(system)
        let leadTokens: Int = Self.tokens(lead)
        let total: Int = systemTokens + leadTokens + turnTokens
        before.append("PROMPT: about \(total) of \(LLMService.contextBudget) tokens (system and scene \(systemTokens), player turn \(leadTokens), last \(kept.count) turns \(turnTokens)); \(maxOut) kept for the reply")
        if let f = presence, !f.dropped.isEmpty {
            var why: [String] = f.caught.map { "\($0.name) is \(Continuity.placed($0.at)), not with the player" }
            if f.echoes > 0 { why.append("\(f.echoes) sentence\(f.echoes == 1 ? "" : "s") copied from earlier replies") }
            if f.quieted > 0 { why.append("\(f.quieted) line\(f.quieted == 1 ? "" : "s") had someone in the background act") }
            if f.spokeForPlayer > 0 { why.append("the reply put words in the player's mouth") }
            let cut = clip(f.dropped.joined().trimmingCharacters(in: .whitespacesAndNewlines), 300)
            before.append("REPLY CHECK: " + (redrawn ? "too little was left, so the reply was written again. Left out first: " + cut
                                                : why.joined(separator: "; ") + ". Left out: " + cut))
        }
        let took = String(format: "%.1fs", Date().timeIntervalSince(turnBegan))
        before.append("TIMES: " + times.joined(separator: " · ") + " · total " + took + " before the rebuild")
        if Self.tracing {
            for b in before where !b.hasPrefix("THE ROOM AS TOLD") && !b.hasPrefix("NOTES:") {
                trace("TURN NOTE", b)
            }
            var sys = traceSystem
            trace("SENT TO STORYTELLER", "\n" + Self.compactPrompt(sentPrompt, lastSystem: &sys))
            traceSystem = sys
            traceBlock("STORY SAID", reply)
            if shouldNarrate, !narrator.lastCastLog.isEmpty {
                trace("VOICE", narrator.lastCastLog.joined(separator: " · "))
            }
        }
        let activePartner = (focusThisTurn.isEmpty ? (read?.to ?? "") : focusThisTurn).lowercased()
        let turnPartner: String? = activePartner.isEmpty ? nil : activePartner
        if !hidden, !a.transcript.isEmpty, a.transcript[a.transcript.count - 1].role == .player {
            a.transcript[a.transcript.count - 1].partner = turnPartner
        }
        a.transcript.append(StoryTurn(role: .gm, text: reply, before: before.joined(separator: "\n"), prompt: sentPrompt, partner: turnPartner))
        // What the person you faced said aloud goes on their card, word for word (read off the
        // reply's quotes; only the person the moment was planned for speaks in it).
        if !hidden, !focusThisTurn.isEmpty,
           let k = a.lore.firstIndex(where: { $0.kind == .person && !$0.isPlayer && Cards.first($0.name).caseInsensitiveCompare(Cards.first(focusThisTurn)) == .orderedSame }),
           let re = try? NSRegularExpression(pattern: #"["“]([^"“”]{3,500})["”]"#) {
            let ns = reply as NSString
            let lines = re.matches(in: reply, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
            if !lines.isEmpty {
                a.lore[k].said.append("turn \(a.playerTurns): " + lines.joined(separator: " … "))
                if a.lore[k].said.count > 60 { a.lore[k].said.removeFirst(a.lore[k].said.count - 60) }
            }
        }
        guard isCurrentTurn() else {
            rollbackIfOwned()
            return
        }
        streaming = ""
        if a.left == 0 && !hidden { a.ended = true }
        adventure = a
        undoSnapshot = hidden ? nil : snapshot
        library.save(a)
        refreshVocabulary()

        // The turn guide's snapshot of what was in view and looked up; the rebuild fills in the rest.
        let lookedNotes: [String] = looked.map { $0.look.text + ($0.look.byCode ? " (code)" : "") + " → " + clip($0.text.isEmpty ? "nothing" : $0.text, 140) }
        recordFrame(looked: lookedNotes)

        // 4. Rebuild, while the reply is read aloud: short questions, each saved as it comes back,
        // and dropped if the player is quicker.
        let exchange = "THE PLAYER: " + input + "\n\nTHE STORY: " + reply
        memoryJob = Task {
            await self.waitForVoice()
            // Housekeeping in code only (names the story has said, chapters), then the questions.
            if !hidden { await self.remember(exchange) }
            await self.rebuild()
        }
        if !a.ended && (!shouldNarrate || !narrator.speaking) {
            busy = false
            listenIfReady()
        }
    }

    /// The storyteller's standing rules for the grounded engine: short rules, the premise, the
    /// feeling, and the player's own limits. No bible, no notes, no lists: the cards come per turn.
    private func groundedSystem(_ a: Adventure) -> String {
        var s = Prompts.groundedRules
        if a.nameless { s += "\n- " + Prompts.namelessRule }
        if !a.playerName.isEmpty, !a.nameless || nameTold(a) {
            s += "\n- The player character is \(a.playerName), and that is \"you\". The name appears only in other characters' dialogue."
        }
        s += "\n\n" + Prompts.feelingRules(a.setup.feeling)
        let age = PlayerDetails.saved.age
        if age > 0 { s += "\n\n" + Prompts.ageRules(age) }
        var limits: [String] = []
        if !a.setup.avoid.isEmpty { limits.append("The player asked: " + a.setup.avoid) }
        if a.setup.simulator { limits.append("This is an experience with no threat, danger, villain or mystery.") }
        if !limits.isEmpty { s += "\n\n## SET-UP LIMITS (never break them)\n" + limits.map { "- " + $0 }.joined(separator: "\n") }
        s += "\n\n" + Prompts.hardLimits
        let premise = Cards.premise(a)
        if !premise.isEmpty { s += "\n\n## THE STORY\n" + premise }
        let pinned = a.lore.filter { $0.byPlayer && !$0.isPlayer }
        if !pinned.isEmpty {
            s += "\n\n## FACTS THE PLAYER SET (always true)\n" + pinned.prefix(6).map { "- \($0.name): " + clip($0.desc, 200) }.joined(separator: "\n")
        }
        return s
    }

    /// A first-person wish ("I take a stool at the bar") turned to the second person ("you take a
    /// stool at the bar"), word by word.
    static func asYou(_ text: String) -> String {
        var t = text
        for (from, to) in [(#"\bI am\b"#, "you are"), (#"\bI'm\b"#, "you're"), (#"\bI was\b"#, "you were"), (#"\bI've\b"#, "you've"),
                           (#"\bI'll\b"#, "you'll"), (#"\bI'd\b"#, "you'd"), (#"\bI\b"#, "you"), (#"\b[Mm]yself\b"#, "yourself"),
                           (#"\b[Mm]ine\b"#, "yours"), (#"\b[Mm]y\b"#, "your"), (#"\b[Mm]e\b"#, "you")] {
            t = t.replacingOccurrences(of: from, with: to, options: .regularExpression)
        }
        return t
    }

    /// How the opening ends: on the person the player is with, by their role, speaking to them
    /// (a vague "someone turns toward you" loses who the player is talking to).
    static func openingEnd(_ a: Adventure) -> String {
        let me = Cards.first(a.playerName).lowercased()
        let w = a.whereabouts.first { $0.here != false && $0.engaged == true && Cards.first($0.name).lowercased() != me && Cards.first($0.name).lowercased() != "you" }
        guard let w else { return "End on a sound or a small change in the room that invites the player to act." }
        let c = Cards.card(for: w, in: a)
        let role: String = c.map { Continuity.roleLabel($0.role) } ?? ""
        let who: String = role.isEmpty || (c?.known ?? false) ? w.name : role
        return "End with " + who + " speaking to the player: one short line of dialogue that leaves room to answer. Name them as " + who + ", never \"someone\"."
    }

    /// At most a few notes for this reply, only where they apply: the opening, a question, the
    /// player moving, narrating, the end of the session, and phrases that keep coming back.
    private func groundedNotes(_ a: Adventure, input: String, going: Bool, opening: Bool, playerNarrates: Bool, playerAsks: Bool) -> [String] {
        if opening {
            let me = a.lore.first(where: \.isPlayer)?.desc ?? ""
            var lines: [String] = []
            if !a.scene.isEmpty { lines.append("WHERE YOU ARE AS IT OPENS: " + clip(a.scene, 280)) }
            // The premise is the player's own wish, often written as "I": told back to them as "you",
            // so the storyteller never takes the "I" for its own voice (it spoke as the bartender).
            let premise = Self.asYou(Cards.premise(a))
            if !premise.isEmpty { lines.insert("THE STORY (the player's wish, told to them as \"you\"): " + clip(premise, 260), at: 0) }
            return lines + [
                "Paint the place: what you see, hear, smell and feel. People only from the outside; their hopes and past stay unsaid. You are the storyteller, never one of the people: they speak only in quotes.",
                me.isEmpty ? "Make clear who the player is." : "The player: " + clip(me, 120),
                Self.openingEnd(a),
            ]
        }
        var notes: [String] = []
        if playerNarrates {
            notes.append("THE PLAYER IS NARRATING: their passage is canon. Do not retell it; continue where it ends, in their voice. Keep it short.")
        } else if going {
            notes.append("THE PLAYER IS MOVING: show them going where they said and what they find when they arrive. Nobody left behind comes along.")
        }
        if playerAsks { notes.append("THE PLAYER ASKED A QUESTION: answer it plainly and concretely through their reaction and spoken quotes.") }
        // "What was that?" right after the player told something happening ("A dog barks outside."):
        // what they told is what happened, so the answer is about that, not a new cause.
        if playerAsks, input.hasPrefix("I say:"),
           let prev = a.transcript.last(where: { $0.role != .gm && $0.text != input })?.text {
            let act = prev.components(separatedBy: "I say:").first?.replacingOccurrences(of: " Then", with: "").trimmingCharacters(in: .whitespaces) ?? ""
            if act.count >= 8, !act.hasPrefix("I ") {
                notes.append("WHAT THE PLAYER LAST TOLD HAPPENING (canon; if the question is about it, answer about exactly that): " + clip(act, 120))
            }
        }
        if a.left == 0 {
            let feeling = a.setup.feeling.isEmpty ? "the feeling the player came for" : a.setup.feeling
            notes.append("THIS IS THE FINAL REPLY: bring it to a storybook ending that lands \(feeling), right where the player is and with whoever is there, using only what is already in the story. Do not ask what they do next.")
        } else if a.left == 1 {
            notes.append("One reply left after this: start bringing it home.")
        } else if (a.left ?? 99) <= 3 && secsLeft(a, live: false) < Double(a.minutes) * 60 * 0.4 {
            notes.append("The session is nearly over: no new threads.")
        }
        // A person's name or role is how the reply says who is here: never on the avoid list
        // ("avoid: the old barber" left him out of "Who all is here?").
        let whoWords: [String] = a.cast.flatMap { [$0.name.lowercased(), $0.role.lowercased(), "the " + Fovea.bare($0.role).lowercased()] }.filter { !$0.isEmpty }
        let repeats = repeatedPhrases(a).filter { p in
            let l = p.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            return !whoWords.contains { $0.count > 3 && ($0.contains(l) || l.contains($0)) }
        }
        if !repeats.isEmpty { notes.append("Avoid these phrases from recent replies: " + repeats.joined(separator: ", ")) }
        return notes
    }

    /// Rebuild: after a reply, while it is read aloud, short questions about the moment, one at a
    /// time and each with a locked answer: where the player is, who is with them, what each of
    /// them is doing, what the player has, what is around and what lasting facts came out. Every
    /// answer is checked against the story's own words and saved the moment it comes back, so the
    /// turn guide fills in live and a quick player only loses the questions not yet asked. They
    /// all start with the same moment, so llama.cpp reads it once.
    private func rebuild() async {
        guard !Task.isCancelled, let start = adventure, let last = start.transcript.last, last.role == .gm else { return }
        let lastID = last.id
        let reply = last.text
        let playerSaid = start.transcript.dropLast().last.flatMap { $0.role == .player ? $0.text : nil } ?? ""
        let me = Cards.first(start.playerName).lowercased()
        var filed: [String] = []
        var refused: [String] = []
        var asked: [String] = []
        var times: [String] = []
        // What each question changed, beside it, for the World panel's live feed.
        var stepChanges: [[String]] = []
        var filedSeen = 0
        let began = Date()
        // Notes the turn already made (a catch-up on a place) stay with the snapshot.
        let open: WorldFrame? = start.frames.last.flatMap { $0.turn == start.playerTurns ? $0 : nil }
        var notes: [String] = open?.notes ?? []
        defer { rebuildStep = "" }
        // After a foveated turn, questions about things that were out of view are skipped.
        let lean = foveaUsed
        var drawnNow = false
        var redrawnNow = false
        let wanted = foveaYes
        let plannedNow = plannedThisTurn
        // Foveated: after a turn spent with one person, only the space between you and them is
        // looked at again. Everyone else stays as they were (no questions spent on them).
        let focus = lean ? focusThisTurn : ""
        func inFocus(_ name: String) -> Bool {
            focus.isEmpty || Cards.first(name).lowercased() == Cards.first(focus).lowercased() || plannedNow[name] != nil
        }

        func roleOf(_ c: LoreEntry) -> String { c.role.isEmpty ? "" : " (the story may call them \"" + Continuity.roleLabel(c.role) + "\")" }
        var base = Prompts.rebuildIntro
        base += "\n\nPLACE BEFORE: " + (start.location.isEmpty ? "(not named yet: the player just went somewhere new)" : start.location)
        if arrivedThisTurn, !start.location.isEmpty {
            base += "\nNOTE: The player just arrived at " + start.location
                + (placeBeforeTurn.isEmpty ? "" : " (leaving " + placeBeforeTurn + ")")
                + ". Answer for WHERE THE SCENE ENDS inside " + start.location + "."
        }
        let peopleLines: [String] = start.cast.map { $0.name + roleOf($0) }
        base += "\nPEOPLE IN THE STORY: " + (peopleLines.isEmpty ? "(none)" : peopleLines.joined(separator: "; "))
        if !playerSaid.isEmpty { base += "\n\nTHE PLAYER: " + clip(playerSaid, 500) }
        base += "\n\nTHE STORY: " + Self.replyWindow(reply, max: 3200) + "\n\nQUESTION: "

        // A quiet turn (talking with one person, staying put) is booked from one state-diff call,
        // made below: each question it covers is answered from that object, the ones it doesn't
        // cover keep their old answer, and only a proposed fact still gets its own check.
        var diff: [String: Any]? = nil
        func ask(_ label: String, _ question: String, _ grammar: String, _ tokens: Int) async -> [String: Any]? {
            guard !Task.isCancelled else { return nil }
            // No longer asked after a turn: what is "still hanging", whether the player "got an
            // answer", and what someone "wants" now. A small model guessed at them and the guesses
            // stuck to the cards ("She said she would keep the books", a want that changed with
            // every story told). A person's wants are set once, when they are made.
            if ["What's still hanging?", "Did you get an answer?"].contains(label) || label.hasSuffix("want, and what did they learn?") {
                return [:]
            }
            if let d = diff, label != "Does it last?", label != "Did anyone give their name?", label != "Did you give your name?", !label.hasPrefix("What object is ") {
                switch label {
                case "How long did that take?", "Everyone now?", "What do you have?", "What's still hanging?", "Did you get an answer?", "Anything lasting?":
                    return (d[label] as? [String: Any]) ?? [:]
                default:
                    times.append(label + " skipped (state diff)")
                    return [:]
                }
            }
            // The new-scene AI redraw already read the full arrival prose and settled the room's
            // description, ambience, objects, local people/patrons, exits, and everyone's positions.
            if redrawnNow, ["Who is with you?", "Who does the moment show?", "Everyone now?", "What's the background like?", "What is around?", "Where are you in the room?"].contains(label) {
                times.append(label + " skipped (settled by scene redraw)")
                return [:]
            }
            // The room was drawn from this very reply a moment ago: what is in it and where you
            // are were just decided, so they are not asked again.
            if drawnNow, ["What is around?", "Where are you in the room?"].contains(label) {
                times.append(label + " skipped (room just drawn)")
                return [:]
            }
            // Once this place's room is drawn, the map says what is in it: the story's passing
            // words ("a sunlight smile", "warm glow behind you") don't become props.
            if label == "What is around?", let a = adventure, let r = a.room, r.name.caseInsensitiveCompare(a.location) == .orderedSame {
                times.append(label + " skipped (the room is drawn)")
                return [:]
            }
            if lean, foveaSkip(label, wanted: wanted, start: start, playerSaid: playerSaid) {
                times.append(label + " skipped (out of view)")
                return [:]
            }
            rebuildStep = label
            let t0 = Date()
            let q0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: base + question,
                                               options: .init(maxTokens: tokens, temperature: 0.2, repetitionPenalty: 1.1, grammar: grammar))) ?? ""
            noteQ("rebuild", label, raw, since: q0)
            let took: String = String(format: "%.1fs", Date().timeIntervalSince(t0))
            times.append(label + " " + took)
            guard !Task.isCancelled else { return nil }
            // The small model sometimes slips into another script mid-answer: those characters go.
            let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
            return JSONExtract.object(plain) ?? Self.salvageJSON(plain)
        }
        func strings(_ m: [String: Any]?, _ k: String, cap: Int) -> [String] {
            var out: [String] = []
            for item in ((m?[k] as? [Any]) ?? []) {
                guard let v = (item as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), v.count > 3, !Self.echoesPrompt(v),
                      !Self.brokenEntry(v) else { continue }
                if !out.contains(where: { Self.similar($0, v) }) { out.append(v) }
                if out.count >= cap { break }
            }
            return out
        }
        // Every entry must be in the story's own words (the bible and everything said so far).
        let story = Continuity.wordSet(start.bible + " " + start.transcript.map(\.text).joined(separator: " "))
        func checked(_ entries: [String], share: Double = 0.6) -> [String] {
            entries.filter { e in
                if Continuity.grounded(e, in: story, share: share) { return true }
                refused.append(e)
                return false
            }
        }
        func commit(_ change: (inout Adventure) -> Void) {
            guard var now = adventure, now.id == start.id else { return }
            change(&now)
            now.scene = Cards.sceneLine(now)
            for f in filed.dropFirst(filedSeen) { trace("FILED", f) }
            if !asked.isEmpty {
                while stepChanges.count < asked.count { stepChanges.append([]) }
                stepChanges[asked.count - 1] += filed.dropFirst(filedSeen)
            }
            filedSeen = filed.count
            if let i = now.transcript.firstIndex(where: { $0.id == lastID }) {
                var note = "REBUILT:" + (asked.isEmpty ? " nothing asked yet" : "\n" + asked.map { "  - " + $0 }.joined(separator: "\n"))
                if !filed.isEmpty { note += "\nFILED:\n" + filed.map { "  - " + $0 }.joined(separator: "\n") }
                if !refused.isEmpty { note += "\nREFUSED (not in the story's words): " + refused.prefix(6).joined(separator: "; ") }
                if !times.isEmpty {
                    let sofar: String = String(format: "%.1fs", Date().timeIntervalSince(began))
                    note += "\nTIMES: " + times.joined(separator: " · ") + " · " + sofar + " so far"
                }
                now.transcript[i].after = note
            }
            Self.updateFrame(&now, asked: asked, notes: notes, steps: stepChanges)
            adventure = now
        }

        // Post-verified mission resolution (runs ONLY on the turn where executingFinale fired,
        // in background rebuild with 0 ms player wait): confirms the story carried out the objective,
        // and guarantees resolution on a 2nd finale order (`finaleAttempts >= 2`) so no run ever loops forever.
        if pendingFinaleResolutionThisTurn {
            pendingFinaleResolutionThisTurn = false
            if let board = (adventure ?? start).caseBoard, !board.resolved, !reply.isEmpty {
                let vq = CaseBoard.verifyResolutionPrompt(
                    objective: board.objective,
                    reply: reply,
                    partialExecution: board.discoveredCount < board.readyThreshold,
                    finaleHint: board.finalePrompt
                )
                let v0 = Date()
                rebuildStep = "Did the mission resolve?"
                let vraw = (try? await llm.complete(
                    system: nil,
                    prompt: vq,
                    options: .init(maxTokens: 125, temperature: 0.05, repetitionPenalty: 1.0, grammar: JSONGrammar.resolutionCheck)
                )) ?? ""
                noteQ("rebuild", "Did the mission resolve?", vraw, since: v0)
                guard !Task.isCancelled else { return }
                let verified = CaseBoard.parseResolutionCheck(vraw)
                let didResolve = verified || board.finaleAttempts >= 2
                asked.append("Did the mission resolve? → " + (didResolve ? (verified ? "yes" : "yes (confirmed on 2nd finale command)") : "no (still active)"))
                if didResolve {
                    commit { now in
                        now.caseBoard?.resolved = true
                        if let b = now.caseBoard { now.ledger.sync(with: b) }
                        now.pending.removeAll()
                        for idx in now.whereabouts.indices { now.whereabouts[idx].doing = "" }
                        for ri in now.rooms.indices {
                            for ti in now.rooms[ri].things.indices where now.rooms[ri].things[ti].kind == .person {
                                now.rooms[ri].things[ti].doing = ""
                            }
                        }
                        filed.append("Mission resolved")
                    }
                    if let saved = adventure { library.save(saved) }
                }
            }
        }

        // Background discovery-delivery safety net (0 ms player wait): if an NPC dramatized
        // "Please stand by / running scan now" without actually revealing an unlocked discovery,
        // flag `needsRedelivery` so their very next reply delivers it automatically without prodding.
        if !pendingDeliveryClueIDsThisTurn.isEmpty {
            let checkIDs = pendingDeliveryClueIDsThisTurn
            pendingDeliveryClueIDsThisTurn = []
            if let board = (adventure ?? start).caseBoard, !board.resolved, !reply.isEmpty {
                for cid in checkIDs {
                    guard let clue = board.clue(id: cid) else { continue }
                    let dq = CaseBoard.verifyDeliveryPrompt(clue: clue, reply: reply)
                    let d0 = Date()
                    rebuildStep = "Was \(clue.title) shared?"
                    let draw = (try? await llm.complete(
                        system: nil,
                        prompt: dq,
                        options: .init(maxTokens: 125, temperature: 0.05, repetitionPenalty: 1.0, grammar: JSONGrammar.deliveryCheck)
                    )) ?? ""
                    noteQ("rebuild", "Was \(clue.title) shared?", draw, since: d0)
                    guard !Task.isCancelled else { return }
                    let delivered = CaseBoard.parseDeliveryCheck(draw)
                    asked.append("Was \(clue.title) shared? → " + (delivered ? "yes" : "not yet (queued for next reply)"))
                    if !delivered {
                        commit { now in
                            if let idx = now.caseBoard?.clues.firstIndex(where: { $0.id == cid }) {
                                now.caseBoard?.clues[idx].needsRedelivery = true
                            }
                        }
                    }
                }
            }
        }

        // AI-driven emotional opening up (0 ms wait: driven by Inquiry's `askedPartnerLife` or
        // background `What changed?` / `rebuildWants`'s `warms_up`, replacing brittle keyword regexes).
        func maybeOpenUp(_ c: LoreEntry, warmsUp: Bool) {
            let askedOtherOnly = !inquiryAskedAboutOthers.isEmpty && !inquiryAskedPartnerLife
            guard !askedOtherOnly, warmsUp || inquiryAskedPartnerLife else { return }
            if warmsUp {
                commit { now in
                    let unlocked = now.caseBoard?.unlockByTrust(person: c.name) ?? []
                    for u in unlocked { filed.append("Mission lead unlocked (\(c.name)): " + u.title) }
                    if !unlocked.isEmpty, let b = now.caseBoard { now.ledger.sync(with: b) }
                }
            }
            let key = c.name.lowercased()
            let already = (adventure ?? start).opened[key] ?? 0
            let cooldown = inquiryAskedPartnerLife ? 1 : 2
            guard already + 1 < c.depths.count,
                  start.playerTurns - ((adventure ?? start).openedAt[key] ?? -99) >= cooldown else { return }
            asked.append(c.name + " opens up? → yes, one step deeper (\(already + 2) of \(c.depths.count))")
            filed.append(c.name + " can now share: " + c.depths[already + 1])
            commit { now in
                now.opened[key] = already + 1
                now.openedAt[key] = start.playerTurns
            }
        }

        // Conversation memory: turns with THIS person that have aged out of the live window are
        // folded into their own running summary (never mixing in other characters).
        let talkedWith = !talkWithThisTurn.isEmpty ? talkWithThisTurn : focus
        if !talkedWith.isEmpty, let c = start.cast.first(where: { $0.name.caseInsensitiveCompare(talkedWith) == .orderedSame }) {
            let key = c.name.lowercased()
            if inquiryAskedPartnerLife { maybeOpenUp(c, warmsUp: true) }
            let partnerTurns = start.transcript.filter { $0.partner == key }
            let alreadySum = start.talkSummarised[key] ?? 0
            let cutoff = partnerTurns.count - Self.talkWindow
            if cutoff >= alreadySum + 6 {
                let endIdx = min(cutoff, alreadySum + 6)
                let gone = Array(partnerTurns[alreadySum..<endIdx])
                let old = start.talkSummary[key] ?? ""
                let lines: String = gone.map { ($0.role == .player ? "THE PLAYER: " : "THE STORY: ") + clip($0.text, 700) }.joined(separator: "\n")
                let label = "What has the talk with " + Cards.first(c.name) + " held so far?"
                let q = "You keep a short running summary of a conversation in an audio story, between the player (\"you\") and " + c.name + roleOf(c) + "."
                    + "\nTHE SUMMARY SO FAR: " + (old.isEmpty ? "(nothing yet)" : old)
                    + "\nWHAT CAME NEXT:\n" + lines
                    + "\nQUESTION: Rewrite the summary using ONLY facts and words explicitly present in THE SUMMARY SO FAR and WHAT CAME NEXT (1 to 3 short sentences, at most 70 words). NEVER invent topics, numbers, fuel, warnings, or questions not written above. Call the player \"you\".\nOutput ONLY one JSON object:\n{\"summary\":\"at most 70 words\"}\nThe form:"
                let q0 = Date()
                rebuildStep = label
                let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 150, temperature: 0.1, repetitionPenalty: 1.1,
                                                                                     grammar: JSONGrammar.text("summary", chars: 520)))) ?? ""
                noteQ("rebuild", label, raw, since: q0)
                guard !Task.isCancelled else { return }
                var sum = Self.cleanSummaryText(JSONExtract.text(JSONExtract.plainKeys(JSONExtract.object(raw) ?? Self.salvageJSON(raw))["summary"]))
                sum = sum.split(separator: " ").prefix(80).joined(separator: " ")
                let source = Continuity.wordSet(old + " " + lines + " you your yourself " + c.name + " " + c.role)
                if sum.count > 20, !Self.echoesPrompt(sum), Continuity.grounded(sum, in: source, share: 0.68) {
                    asked.append(label + " → " + sum)
                    commit { now in
                        now.talkSummary[key] = sum
                        now.talkSummarised[key] = endIdx
                    }
                } else {
                    asked.append(label + " → kept the old one" + (sum.isEmpty ? "" : " (not in the talk's words: " + clip(sum, 120) + ")"))
                    commit { now in now.talkSummarised[key] = endIdx }
                }
            }
        }

        // Prebuilt curated openings already ship with a hand-built room map, exact cast positions,
        // held props, and Director's Ledger: skip the heavy 12-question Turn-0 legacy rebuild (~26s GPU)
        // that otherwise clones NPC-held props into player hands or hallucinates facing targets.
        if Self.shouldSkipPrebuiltOpeningRebuild(playerSaid: playerSaid, room: start.room, location: start.location) {
            asked.append("Prebuilt opening → room, cast, props, and ledger already settled")
            commit { now in
                CastMap.reconcileRooms(&now)
                if let b = now.caseBoard { now.ledger.sync(with: b) }
            }
            if var now = adventure, now.id == start.id {
                if !now.location.isEmpty {
                    now.placeSeen[now.location.lowercased()] = now.playerTurns
                    if let c = now.clock { now.placeClock[now.location.lowercased()] = c }
                }
                now.checks = Self.worldChanges(from: start, to: now, refused: refused, named: namesThisTurn)
                adventure = now
                library.save(now)
            }
            return
        }

        // The state diff: one call for a quiet turn (ordinary talk, arranged in-room step, OR arrival/return
        // to an already-built room). Hands and clothes are sticky in code: they change only when the diff
        // names a thing changing hands, and never from a fresh "what do you have?" guess.
        let pendingNewSceneRedraw = !playerSaid.isEmpty && roomDrawnBeforeReply != nil && adventure?.room?.id == roomDrawnBeforeReply
        let hadSpecialWorldEvent = routedThisTurn?.extras.contains(.castEvent) == true || routedThisTurn?.extras.contains(.timeWeather) == true
        let quiet = Self.shouldUseQuietRebuild(
            lean: lean,
            pendingNewSceneRedraw: pendingNewSceneRedraw,
            hadSpecialWorldEvent: hadSpecialWorldEvent,
            playerSaid: playerSaid,
            focus: focus,
            room: start.room,
            location: start.location
        )
        if quiet, let room = start.room {
            let steps = Self.timeSteps.map(\.0)
            let others: [String] = room.people.filter { $0.kind == .person }.map(\.name)
            let holders: [String] = ["you"] + others + ["the room"]
            let hands: [String] = ["you: " + (start.carrying.isEmpty ? "nothing" : start.carrying.joined(separator: ", "))]
                + room.people.filter { $0.kind == .person }.map { $0.name + ": " + ($0.holding.isEmpty ? "nothing" : $0.holding.joined(separator: ", ")) }
            let postureList: [String] = room.people.map { p in
                let label = p.kind == .player ? "You" : p.name
                let post = p.on.flatMap { room.thing($0) }.map { "sitting on " + Fovea.bare($0.name) } ?? "standing"
                return "\(label) (\(post))"
            }
            let connectedRooms: [String] = {
                var out: [String] = []
                for d in room.doors where !d.leadsTo.isEmpty {
                    let s = "\(d.leadsTo) (\(d.wall.label(in: start.spatialFrame)) door)"
                    if !out.contains(s) { out.append(s) }
                }
                for r in start.rooms where r.name.caseInsensitiveCompare(room.name) != .orderedSame {
                    if !out.contains(where: { $0.localizedCaseInsensitiveContains(r.name) }) { out.append(r.name) }
                }
                return out
            }()
            let was = start.whereabouts.first { Cards.first($0.name).lowercased() == Cards.first(focus).lowercased() }?.doing ?? ""
            let activeThreadsHeader: String = (start.caseBoard == nil && !start.activeThreads.isEmpty)
                ? "\nACTIVE THREADS BEFORE: " + start.activeThreads.joined(separator: "; ")
                : ""
            let deadlineField: String = !start.ledger.hasActiveCountdown
                ? "\"deadline\":\"ONLY if THE PLAYER or THE STORY explicitly established a real concrete time limit in this turn (e.g. '20 min: last train leaves', '30 min: shop closes'), write '<minutes> min: <event>'; otherwise empty\"}"
                : "\"deadline\":\"always empty\"}"
            let threadSchema: String = start.caseBoard == nil
                ? "\"new_thread\":\"ONLY if the player clearly committed to a new concrete plan, errand, or investigation in this turn, one short phrase (at most 10 words); usually empty\","
                  + "\"closed_thread\":\"ONLY if one of ACTIVE THREADS BEFORE was just fulfilled or clearly dropped in this turn, repeat its short phrase; usually empty\","
                  + deadlineField
                : "\"new_thread\":\"always empty\",\"closed_thread\":\"always empty\"," + deadlineField
            let soloDiff = focus.isEmpty
            let q: String
            let diffGrammar: String
            let diffMaxTokens: Int
            if soloDiff {
                q = "HERE NOW: " + postureList.joined(separator: "; ")
                    + (connectedRooms.isEmpty ? "" : "\nCONNECTED ROOMS: " + connectedRooms.joined(separator: "; "))
                    + "\nIN HAND BEFORE: " + hands.joined(separator: "; ")
                    + activeThreadsHeader
                    + "\nFill in this form about the moment, only from what THE PLAYER and THE STORY plainly say. Output ONLY one JSON object:\n"
                    + "{\"passed\":\"how long the moment took: " + steps.prefix(4).joined(separator: ", ") + "…\","
                    + "\"moved\":[{\"item\":\"a thing that plainly changed hands or was set down\",\"from\":\"who had it\",\"to\":\"who has it now, or the room if it was set down\"}],"
                    + "\"posture_you\":\"stays unless the player explicitly sat down ('sitting') or stood up ('standing') in this reply\","
                    + "\"facts\":[\"ONLY a genuinely NEW lasting world fact revealed for the first time; NEVER invent false names or repeat what is already known; usually []\"],"
                    + threadSchema + "\n"
                    + "moved is [] unless an object plainly moved into your hands or was set down. facts is [] usually.\nThe form:"
                diffGrammar = JSONGrammar.soloStateDiff(steps: steps, holders: holders)
                diffMaxTokens = 220
            } else {
                q = "HERE NOW: " + postureList.joined(separator: "; ")
                    + (connectedRooms.isEmpty ? "" : "\nCONNECTED ROOMS: " + connectedRooms.joined(separator: "; "))
                    + "\nIN HAND BEFORE: " + hands.joined(separator: "; ")
                    + "\n" + focus + " WAS: " + (was.isEmpty ? "nothing in particular" : clip(was, 80))
                    + activeThreadsHeader
                    + "\nFill in this form about the moment, only from what THE PLAYER and THE STORY plainly say. Output ONLY one JSON object:\n"
                    + "{\"passed\":\"how long the moment took: " + steps.prefix(4).joined(separator: ", ") + "…\","
                    + "\"moved\":[{\"item\":\"a thing that plainly changed hands or was set down\",\"from\":\"who had it\",\"to\":\"who has it now, or the room if it was set down\"}],"
                    + "\"doing\":\"what " + focus + " is busy with at the end, a few words (never where they sit or stand: the map has that); 'nothing in particular' if only talking\","
                    + "\"mood\":\"" + focus + "'s mood toward the player, one or two words\","
                    + "\"between\":\"if something meaningful happened between you and " + focus + "—especially a concrete gesture, confession, promise, kindness, outing, or emotional turn—summarize it in one short past-tense line keeping who did what accurate ('You ...' ONLY for the player's own words/action; '" + Cards.first(focus) + " ...' for " + Cards.first(focus) + "'s words/action—NEVER credit " + Cards.first(focus) + "'s apology or gesture to 'You', and NEVER write vague filler like 'You felt a shift in tone'); otherwise empty\","
                    + "\"facts\":[\"ONLY a genuinely NEW lasting personal fact " + focus + " revealed for the first time (family, hometown, past event, secret dream); NEVER their job/role, weather, date, drink menu, or small talk; usually []\"],"
                    + "\"answered\":\"yes if the player's question got a real answer, or they asked nothing; no if it was dodged or ignored\","
                    + "\"warms_up\":\"yes if the player showed genuine curiosity, empathy, or personal sharing toward " + focus + " so they open up a little deeper; no for small talk, orders, or asking about someone else\","
                    + "\"player_shared\":\"only if the player shared a real personal detail, feeling, confession, or promise (hometown, work, family, past, love, loyalty), one short line starting 'You'; otherwise empty\","
                    + "\"npc_left\":\"exact name from HERE NOW ONLY if that character physically walked out of THIS room in this reply (never someone who already left earlier); otherwise empty\","
                    + "\"npc_to\":\"ONLY if npc_left is non-empty OR " + focus + " themselves is about to walk to another room (NEVER when " + focus + " tells or asks YOU to go somewhere, and NEVER a room YOU just arrived from); copy from CONNECTED ROOMS or a short place phrase, otherwise empty\","
                    + "\"npc_returning\":\"yes ONLY if npc_left is non-empty AND they left on an errand, fetch, or check to return or report back; no if they said goodnight, excused themselves, left you alone, or departed permanently\","
                    + "\"posture_you\":\"stays unless the player explicitly sat down ('sitting') or stood up ('standing') in this reply\","
                    + "\"posture_npc\":\"stays unless " + focus + " explicitly sat down ('sitting') or stood up ('standing') in this reply\","
                    + "\"gave_name\":\"exact name ONLY if a character plainly said their own name aloud in this reply; otherwise empty\","
                    + threadSchema + "\n"
                    + "moved is [] unless a thing plainly changed hands to another person or was set down on a surface (clipping/pocketing one's own item at their hip or belt is NOT a transfer—leave moved []). facts is [] unless a genuinely new biographical fact was revealed.\nThe form:"
                diffGrammar = JSONGrammar.stateDiff(steps: steps, holders: holders)
                diffMaxTokens = 420
            }
            rebuildStep = "What changed?"
            let t0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: base + q,
                                               options: .init(maxTokens: diffMaxTokens, temperature: 0.2, repetitionPenalty: 1.1,
                                                              grammar: diffGrammar))) ?? ""
            noteQ("rebuild", "What changed?", raw, since: t0)
            times.append("What changed? " + String(format: "%.1fs", Date().timeIntervalSince(t0)))
            guard !Task.isCancelled else { return }
            let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
            let m: [String: Any] = JSONExtract.object(plain) ?? Self.salvageJSON(plain)
            if !m.isEmpty {
                let words = Continuity.wordSet(reply + " " + playerSaid)
                var has: [String] = start.carrying
                var handsNow: [String: [String]] = [:]
                for t in room.people where t.kind == .person { handsNow[t.name] = t.holding }
                var movedNotes: [String] = []
                let holders = Array(handsNow.keys)
                for e in ((m["moved"] as? [Any]) ?? []).compactMap({ $0 as? [String: Any] }) {
                    let item = ((e["item"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                    let from = (e["from"] as? String) ?? "", to = (e["to"] as? String) ?? ""
                    let fromHolder = Self.resolvePropHolder(from, holders: holders)
                    let toHolder = Self.resolvePropHolder(to, holders: holders)
                    guard item.count > 2,
                          from != to,
                          !(fromHolder != nil && fromHolder == toHolder),
                          !Self.echoesPrompt(item),
                          Continuity.grounded(item, in: words, share: 0.6) else {
                        if item.count > 2 { refused.append(item + " (didn't plainly change hands)") }
                        continue
                    }
                    func same(_ h: String) -> Bool { Self.similar(h, item) || Continuity.grounded(item, in: Continuity.wordSet(h), share: 0.6) || Continuity.grounded(h, in: Continuity.wordSet(item), share: 0.6) }
                    // Enforce single-owner prop custody: a transferred item leaves every previous holder.
                    if toHolder == "you" {
                        for k in handsNow.keys { handsNow[k]?.removeAll(where: same) }
                        if !has.contains(where: same) { has.append(clip(item, 60)) }
                    } else if let th = toHolder, handsNow[th] != nil {
                        has.removeAll(where: same)
                        for k in handsNow.keys where k != th { handsNow[k]?.removeAll(where: same) }
                        if handsNow[th]?.contains(where: same) == false { handsNow[th]?.append(clip(item, 50)) }
                    } else if Self.isRoomDropTarget(to) {
                        if fromHolder == "you" { has.removeAll(where: same) }
                        else if let fh = fromHolder, handsNow[fh] != nil { handsNow[fh]?.removeAll(where: same) }
                    } else {
                        refused.append(item + " (unclear target '\(to)')")
                        continue
                    }
                    movedNotes.append(item + ": " + from + " → " + to)
                }
                asked.append("What changed hands? → " + (movedNotes.isEmpty ? "nothing" : movedNotes.joined(separator: "; ")))
                commit { now in
                    guard var r = now.room else { return }
                    for (name, list) in handsNow {
                        guard let t = r.named(name), t.holding != list else { continue }
                        var p = t
                        p.holding = list
                        Placer.put(&r, p)
                        filed.append(name + " holds: " + (list.isEmpty ? "nothing" : list.joined(separator: ", ")))
                    }
                    now.room = r
                }
                var recordedMilestone = ""
                let betweenSaid = JSONExtract.text(m["between"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                if !soloDiff, betweenSaid.count > 6, !Self.echoesPrompt(betweenSaid),
                   !Self.isVagueBetweenFiller(betweenSaid),
                   !betweenSaid.contains("?"), !betweenSaid.contains("\""), !betweenSaid.contains("“"),
                   !["nothing", "none", "n/a", "empty"].contains(betweenSaid.lowercased()),
                   Continuity.grounded(betweenSaid, in: Continuity.wordSet(playerSaid + " " + reply + " you your " + focus), share: 0.45) {
                    let loc = start.location
                    recordedMilestone = betweenSaid
                    commit { now in
                        let k = focus.lowercased()
                        var shared = now.between[k] ?? []
                        if !shared.contains(where: { Self.similar($0, betweenSaid) }) {
                            shared.append(clip(betweenSaid, 110))
                            now.between[k] = Array(shared.suffix(6))
                            filed.append("Between you and " + focus + ": " + betweenSaid)
                        }
                        var archive = now.sharedMoments[k] ?? []
                        let formatted = Self.formatSharedMoment(clip(betweenSaid, 130), location: loc)
                        if !archive.contains(where: { Self.similar($0, betweenSaid) || Self.similar($0, formatted) }) {
                            archive.append(formatted)
                            now.sharedMoments[k] = Array(archive.suffix(30))
                        }
                    }
                }
                // AI-detected personal sharing from the player (replaces `toldAboutSelf` regex).
                let sharedDetail = JSONExtract.text(m["player_shared"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                if !soloDiff, sharedDetail.count > 6, !Self.echoesPrompt(sharedDetail),
                   !Self.isVagueBetweenFiller(sharedDetail),
                   !["nothing", "none", "n/a", "empty"].contains(sharedDetail.lowercased()),
                   Continuity.grounded(sharedDetail, in: Continuity.wordSet(playerSaid + " you your " + start.playerName), share: 0.45) {
                    let loc = start.location
                    if recordedMilestone.isEmpty { recordedMilestone = sharedDetail }
                    commit { now in
                        let k = focus.lowercased()
                        var known = now.knows[k] ?? []
                        if !known.contains(where: { Self.similar($0, sharedDetail) }) {
                            known.append(clip(sharedDetail, 110))
                            now.knows[k] = Self.keepKnown(known)
                            filed.append(focus + " now knows: " + sharedDetail)
                        }
                        var archive = now.sharedMoments[k] ?? []
                        let formatted = Self.formatSharedMoment(clip(sharedDetail, 130), location: loc)
                        if !archive.contains(where: { Self.similar($0, sharedDetail) || Self.similar($0, formatted) }) {
                            archive.append(formatted)
                            now.sharedMoments[k] = Array(archive.suffix(30))
                        }
                    }
                }
                // AI-detected warmth → open the next layer of private depth (0 ms player wait)
                // and gently shift dynamic alliances when a genuine milestone passed between you.
                let warmsUp = !soloDiff && JSONExtract.text(m["warms_up"]).lowercased().hasPrefix("y")
                if warmsUp, let c = start.cast.first(where: { $0.name.caseInsensitiveCompare(focus) == .orderedSame }) {
                    maybeOpenUp(c, warmsUp: true)
                    if !recordedMilestone.isEmpty {
                        let reason = clip(recordedMilestone, 80)
                        commit { now in
                            if let shifted = now.ledger.shiftRelationship(from: focus, to: "You", delta: 1, reason: reason) {
                                filed.append("Alliance shifted: " + shifted)
                            }
                        }
                    }
                }
                // AI-detected NPC departure or heading on a quiet turn (routed through CastMap so
                // characters NEVER disappear into limbo and always land in their destination room!).
                let leftRaw = JSONExtract.text(m["npc_left"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                let toRaw = JSONExtract.text(m["npc_to"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                let returningRaw = JSONExtract.text(m["npc_returning"]).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                let npcReturning: Bool? = returningRaw.hasPrefix("y") ? true : (returningRaw.hasPrefix("n") ? false : nil)
                let passedRaw = JSONExtract.text(m["passed"]).lowercased()
                let elapsedMin = Self.timeSteps.first(where: { $0.0 == passedRaw })?.1 ?? 1
                let doingHint = JSONExtract.text(m["doing"]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let leftName = TurnRouter.resolvePerson(leftRaw, in: start, includeElsewhere: false),
                   let leftCard = start.cast.first(where: { $0.name.caseInsensitiveCompare(leftName) == .orderedSame }),
                   Cards.mentions(leftCard, in: reply) {
                    let fetchHint = pendingFetchItemThisTurn
                    let leaverTask = leftName.caseInsensitiveCompare(focus) == .orderedSame ? doingHint : ""
                    commit { now in
                        let note = CastMap.depart(
                            &now,
                            name: leftName,
                            to: toRaw.isEmpty ? nil : toRaw,
                            contextText: playerSaid + " " + reply,
                            task: leaverTask,
                            elapsedMinutes: elapsedMin,
                            fetchItem: fetchHint,
                            returning: npcReturning
                        )
                        if !note.isEmpty { filed.append("Cast map: " + note) }
                    }
                } else if !toRaw.isEmpty, !Self.echoesPrompt(toRaw), !focus.isEmpty,
                          Continuity.mentions(place: toRaw, in: reply) {
                    let declineCue = #"(?i)\b(can't leave|cannot leave|staying (here|put|at)|not going|doesn't exist|no such|isn't any|no alien)\b"#
                    if reply.range(of: declineCue, options: .regularExpression) == nil {
                        commit { now in
                            CastMap.setHeading(&now, name: focus, to: toRaw)
                        }
                    }
                }
                commit { now in
                    CastMap.pruneStaleFixes(&now)
                }
                // AI-detected sitting/standing posture changes on a quiet turn (0 ms player wait).
                let youPostRaw = JSONExtract.text(m["posture_you"]).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                let npcPostRaw = JSONExtract.text(m["posture_npc"]).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if youPostRaw == "sitting" || youPostRaw == "standing" {
                    let targetPosture: Posture = youPostRaw == "sitting" ? .sitting : .standing
                    commit { now in
                        if CastMap.setPosture(&now, personName: nil, posture: targetPosture) {
                            filed.append("Your posture: " + targetPosture.rawValue)
                        }
                    }
                }
                if (npcPostRaw == "sitting" || npcPostRaw == "standing"), !focus.isEmpty {
                    let targetPosture: Posture = npcPostRaw == "sitting" ? .sitting : .standing
                    commit { now in
                        if CastMap.setPosture(&now, personName: focus, posture: targetPosture) {
                            filed.append(focus + " posture: " + targetPosture.rawValue)
                        }
                    }
                }
                // AI-detected character self-introduction.
                let namedRaw = JSONExtract.text(m["gave_name"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                if let givenName = TurnRouter.resolvePerson(namedRaw, in: start, includeElsewhere: false) {
                    commit { now in
                        if let i = now.lore.firstIndex(where: { $0.kind == .person && !$0.isPlayer && !$0.known && $0.name.caseInsensitiveCompare(givenName) == .orderedSame }),
                           reply.localizedCaseInsensitiveContains(Cards.first(givenName)) {
                            now.lore[i].known = true
                            filed.append(givenName + " gave their name")
                        }
                    }
                }
                // Dynamic player-initiated gravity threads for open-ended Experience Simulator (0 ms wait).
                if start.caseBoard == nil {
                    let closedThread = JSONExtract.text(m["closed_thread"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                    if closedThread.count > 4, !["nothing", "none", "n/a", "empty", "always empty"].contains(closedThread.lowercased()) {
                        commit { now in
                            let before = now.activeThreads.count
                            now.activeThreads.removeAll {
                                Self.similar($0, closedThread)
                                    || Continuity.grounded(closedThread, in: Continuity.wordSet($0), share: 0.5)
                                    || Continuity.grounded($0, in: Continuity.wordSet(closedThread), share: 0.5)
                            }
                            if now.activeThreads.count < before {
                                filed.append("Thread closed: " + closedThread)
                            }
                        }
                    }
                    let newThread = JSONExtract.text(m["new_thread"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                    if newThread.count > 6, !Self.echoesPrompt(newThread),
                       !newThread.contains("?"), !newThread.contains("\""), !newThread.contains("“"),
                       !["nothing", "none", "n/a", "empty", "always empty"].contains(newThread.lowercased()),
                       Continuity.grounded(newThread, in: Continuity.wordSet(playerSaid + " " + reply + " you your " + focus), share: 0.45) {
                        commit { now in
                            if !now.activeThreads.contains(where: {
                                Self.similar($0, newThread)
                                    || Continuity.grounded(newThread, in: Continuity.wordSet($0), share: 0.55)
                            }) {
                                now.activeThreads.append(clip(newThread, 90))
                                if now.activeThreads.count > 2 {
                                    now.activeThreads = Array(now.activeThreads.suffix(2))
                                }
                                filed.append("Active thread: " + newThread)
                            }
                        }
                    }
                }
                // Optional dynamic countdown: starts as N/A (silent) and activates ONLY when the story
                // or player explicitly establishes a concrete time limit in this turn.
                if !start.ledger.hasActiveCountdown {
                    let rawDeadline = JSONExtract.text(m["deadline"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                    if !rawDeadline.isEmpty, !Self.echoesPrompt(rawDeadline),
                       let c = (adventure ?? start).clock,
                       let parsed = WorldLedger.parseDynamicDeadline(rawDeadline, at: c),
                       Continuity.grounded(parsed.label, in: words, share: 0.45) {
                        commit { now in
                            guard !now.ledger.hasActiveCountdown else { return }
                            now.ledger.countdown = parsed
                            filed.append("Countdown started: \(parsed.label) (\(parsed.dueAt - c) min)")
                        }
                    }
                }
                let mood = ((m["mood"] as? String) ?? "")
                let answered = ((m["answered"] as? String) ?? "yes")
                let rawDoing = ((m["doing"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanDoing = (rawDoing.contains("?") || rawDoing.contains("\"") || rawDoing.contains("“") || rawDoing.hasPrefix("'")) ? "" : rawDoing
                var d: [String: Any] = [:]
                d["How long did that take?"] = ["passed": (m["passed"] as? String) ?? ""] as [String: Any]
                if soloDiff {
                    d["Everyone now?"] = ["people": [[String: Any]]()] as [String: Any]
                } else {
                    let person: [String: Any] = ["name": focus, "doing": cleanDoing, "expression": mood, "holding": "", "dressed": "no",
                                                 "wearing": "", "moved": "no", "where": "", "facing": "", "feels": mood]
                    d["Everyone now?"] = ["people": [person]] as [String: Any]
                }
                d["What do you have?"] = ["has": has] as [String: Any]
                d["What's still hanging?"] = ["open": answered == "no" ? start.pending : []] as [String: Any]
                d["Did you get an answer?"] = ["answered": answered] as [String: Any]
                d["Anything lasting?"] = ["facts": (m["facts"] as? [Any]) ?? []] as [String: Any]
                diff = d
            }
        }
        let stickyHands = diff != nil

        // 1. Where is the player now? Skip when the AI scene-transition director already placed
        // us into a newly drawn scene (`roomDrawnBeforeReply`) that `redrawNewScene` is about to
        // enrich from the full arrival prose.
        if !pendingNewSceneRedraw {
            let known = start.places.filter { !$0.isEmpty }
            var options: [String] = start.location.isEmpty ? [] : [start.location]
            options += known.filter { $0.caseInsensitiveCompare(start.location) != .orderedSame }.suffix(6)
            options.append("somewhere new")
            // Asked as a change from where the player was: a short line that never names the place
            // ("I am sitting on the stool") keeps them there, it doesn't move them somewhere new.
            // On the way out, the room the player is still standing in on the map is where they are
            // unless the reply shows them arriving somewhere else.
            let lastIn = start.location.isEmpty ? (start.room?.name ?? "") : start.location
            let wasIn = lastIn.isEmpty ? "" : (start.location.isEmpty
                ? "The player set out to leave " + lastIn + ". Did this reply show them arrive somewhere else, or are they still in " + lastIn + "? Unless the reply shows them arriving somewhere, they are still there.\n"
                : "The player was in " + lastIn + ". Did this reply show them leave it and arrive somewhere else, or are they still in " + lastIn + "? Unless the reply shows them going, they are still there.\n")
            let pm = await ask("Where are you now?", wasIn + Prompts.rebuildPlace + "\nTHE LIST: " + options.joined(separator: "; "),
                               JSONGrammar.pickOne("where", from: options, free: "name", chars: 40), 40)
            guard pm != nil else { return }
            let whereSaid = (pm?["where"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let nameSaid = (pm?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var placeSaid = whereSaid == "somewhere new" ? nameSaid : whereSaid
            if Self.echoesPrompt(placeSaid) { placeSaid = "" }
            asked.append("Where are you? → " + (placeSaid.isEmpty ? whereSaid : placeSaid))
            commit { now in
                guard placeSaid.count > 2 else { return }
                let loc = Self.placeName(placeSaid, known: now.lore.filter { $0.kind == .place }.map(\.name) + now.places)
                // A new place counts when the player is on the move (code cleared the place), when no
                // place is known yet, or when the AI router signaled leaving and the reply moved there.
                let explicitPlayerGo = !playerSaid.isEmpty && Self.goesTo(loc, in: playerSaid)
                let missed = !now.location.isEmpty && loc.caseInsensitiveCompare(now.location) != .orderedSame
                    && (routedThisTurn?.move == .leaveRoom || (routedThisTurn?.move == .inRoom && explicitPlayerGo))
                    && Continuity.mentions(place: loc, in: reply)
                guard now.location.isEmpty || missed else { return }
                // On the way somewhere unnamed, a place already on the map counts only when the
                // exchange names it; otherwise the small model is reaching for the last name it knows.
                let knownLoc = (now.lore.filter { $0.kind == .place }.map(\.name) + now.places).contains { $0.caseInsensitiveCompare(loc) == .orderedSame }
                // The room still on the map is no reach: the player never got out of it.
                let stillIn = loc.caseInsensitiveCompare(now.room?.name ?? "") == .orderedSame
                if now.location.isEmpty, !missed, knownLoc, !stillIn, !now.transcript.isEmpty,
                   !Continuity.names(place: loc, in: playerSaid + " " + reply), !Self.goesTo(loc, in: playerSaid) {
                    refused.append(loc + " (the moment never goes there)")
                    return
                }
                let from = now.location.isEmpty ? placeBeforeTurn : now.location
                if missed {
                    // Whoever the reply does not show coming along stays where the player left them.
                    for i in now.whereabouts.indices where now.whereabouts[i].here != false {
                        let f = Cards.first(now.whereabouts[i].name)
                        if f.lowercased() == me || f.lowercased() == "you" || reply.contains(f) { continue }
                        now.whereabouts[i].here = false
                        now.whereabouts[i].engaged = false
                        now.whereabouts[i].leftAt = from
                    }
                    filed.append("Move the read missed: " + from + " to " + loc)
                }
                // Whoever was left at the place the player has come back to is there again.
                for i in now.whereabouts.indices where now.whereabouts[i].here == false && now.whereabouts[i].at != "gone out" {
                    guard let at = now.whereabouts[i].leftAt, !at.isEmpty,
                          at.caseInsensitiveCompare(loc) == .orderedSame || Continuity.names(place: at, in: loc) else { continue }
                    if missed, at.caseInsensitiveCompare(from) == .orderedSame { continue }
                    now.whereabouts[i].here = true
                    now.whereabouts[i].leftAt = nil
                    filed.append("Back in view: " + now.whereabouts[i].name)
                }
                now.visit(loc, from: from)
                now.location = loc
                now.things = now.placeThings[loc.lowercased()] ?? []
                if !now.lore.contains(where: { $0.kind == .place && $0.name.caseInsensitiveCompare(loc) == .orderedSame }) {
                    let look = PresenceFilter.sentences(reply).filter { !$0.contains("\"") && !$0.contains("“") }.suffix(2).joined(separator: " ")
                    _ = addLore(&now, LoreEntry(name: loc, kind: .place, desc: clip(look.trimmingCharacters(in: .whitespacesAndNewlines), 240)))
                    filed.append("New place card: " + loc)
                } else {
                    filed.append("Place: " + loc)
                }
            }
        }

        // A room the story has just entered is laid out now, while the reply is read aloud. People
        // it places from this same reply are not moved again by the questions below.
        let roomBefore = adventure?.rooms.count ?? 0
        await furnishRoom(story: (playerSaid.isEmpty ? "" : "THE PLAYER: " + clip(playerSaid, 300) + "\n") + "THE STORY: " + Self.replyWindow(reply, max: 2200),
                          hintType: arrivedHintType,
                          hintIndoors: arrivedHintIndoors)
        drawnNow = (adventure?.rooms.count ?? 0) > roomBefore
        // The opening, or a newly entered scene, was drawn before the reply painted it: run a
        // focused 4-step AI redraw over the FULL reply (scene description + objects, local staff
        // and patrons, onward doors/exits, and where everyone stands/sits).
        if !drawnNow, let id = roomDrawnBeforeReply, adventure?.room?.id == id {
            roomDrawnBeforeReply = nil
            let isOpeningScene = playerSaid.isEmpty
            let redrawStory = (isOpeningScene ? "THE OPENING: " : "THE PLAYER: " + clip(playerSaid, 300) + "\nTHE ARRIVAL: ") + Self.replyWindow(reply, max: 3200)
            redrawnNow = await redrawNewScene(story: redrawStory, from: placeBeforeTurn, together: arrivedTogetherThisTurn, isOpening: isOpeningScene)
            if redrawnNow { drawnNow = true }
            guard !Task.isCancelled else { return }
        }
        commit { now in
            // Fallback only if AI redraw did not already populate the new place card's description.
            guard let i = now.lore.firstIndex(where: { $0.kind == .place && !now.location.isEmpty && $0.name.caseInsensitiveCompare(now.location) == .orderedSame }),
                  now.lore[i].desc.isEmpty, !now.lore[i].byPlayer else { return }
            let sentences = PresenceFilter.sentences(reply).filter { !$0.contains("\"") && !$0.contains("“") }
            let look = (arrivedThisTurn ? Array(sentences.suffix(2)) : Array(sentences.prefix(2))).joined(separator: " ")
            let desc = look.trimmingCharacters(in: .whitespacesAndNewlines)
            if desc.count > 20 { now.lore[i].desc = clip(desc, 240); filed.append("Place card described: " + now.location) }
        }
        guard !Task.isCancelled else { return }

        // How long the moment took: the story clock moves by it (unless the player set the time).
        if start.clock != nil, !playerSaid.isEmpty, !skippedThisTurn, Continuity.statedTime(playerSaid, near: start.clock) == nil,
           Continuity.laterBy(playerSaid, clock: start.clock) == nil {
          // The player said how long it lasts ("for about an hour", "a good two hours", "the next
          // hour or so"): that is how long it took, with no question. (Nov 26: the question said
          // "an hour" for two hours, "a moment" for an hour, and once a choice not on its list.)
          if let lasted = Continuity.lastsFor(playerSaid) {
            asked.append("How long did that take? → " + Self.span(lasted) + " (in your words)")
            commit { now in
                guard let c = now.clock else { return }
                let next = c + lasted
                now.clock = next
                now.storyTime = Continuity.storyTime(clock: next, old: now.storyTime)
                if let exp = now.ledger.tick(at: next) { filed.append(exp) }
                let remTag: String = {
                    guard let cd = now.ledger.countdown, cd.isActive, let rem = cd.remaining(at: next) else { return "" }
                    return rem > 0 ? " (\(rem)m left)" : " (expired)"
                }()
                filed.append("Clock: +" + Self.span(lasted) + ", now " + Continuity.clockText(next) + remTag)
            }
          } else {
            let steps = Self.timeSteps
            let tm = await ask("How long did that take?", Prompts.rebuildTime + "\nTHE LIST: " + steps.map(\.0).joined(separator: "; "),
                               JSONGrammar.one("passed", from: steps.map(\.0)), 20)
            let said = (tm?["passed"] as? String) ?? ""
            if var minutes = steps.first(where: { $0.0 == said })?.1 {
                // Hours only pass when the words say so; moving between rooms takes at least ~2 minutes.
                let longWords = #"(?i)\b(hours?|sleep|slept|asleep|bed|night|morning|nap|wait(ed|ing)?|later|rest|all day)\b"#
                if minutes >= 60, playerSaid.range(of: longWords, options: .regularExpression) == nil { minutes = 30 }
                let moved = !placeBeforeTurn.isEmpty && (adventure?.location ?? "").caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
                if moved, minutes < 2 { minutes = 2 }
                asked.append("How long did that take? → " + said)
                commit { now in
                    guard let c = now.clock else { return }
                    let next = c + minutes
                    now.clock = next
                    now.storyTime = Continuity.storyTime(clock: next, old: now.storyTime)
                    if let exp = now.ledger.tick(at: next) { filed.append(exp) }
                    let remTag: String = {
                        guard let cd = now.ledger.countdown, cd.isActive, let rem = cd.remaining(at: next) else { return "" }
                        return rem > 0 ? " (\(rem)m left)" : " (expired)"
                    }()
                    filed.append("Clock: +" + Self.span(minutes) + ", now " + Continuity.clockText(next) + remTag)
                }
            }
          }
        }

        // 2. Who is with the player at the end? Someone counts as arriving or leaving only when the
        // reply itself shows them.
        let cast = start.cast
        if !cast.isEmpty {
            let wereHere: [String] = start.whereabouts.filter { $0.here != false }.compactMap { w in Cards.card(for: w, in: start)?.name }
            let wasWith = wereHere.isEmpty ? "" : wereHere.joined(separator: " and ") + (wereHere.count == 1 ? " was" : " were") + " here with the player. Did anyone leave or arrive in this reply, or are the same people still here? Unless the reply shows someone going or coming, they are still here.\n"
            let hm = await ask("Who is with you?", wasWith + Prompts.rebuildPeople + "\nTHE LIST: " + cast.map { $0.name + roleOf($0) }.joined(separator: "; "),
                               JSONGrammar.names("here", from: cast.map(\.name), max: 6), 80)
            guard hm != nil else { return }
            let listed = ((hm?["here"] as? [Any]) ?? []).compactMap { $0 as? String }
            // Skipped (a talk turn): nobody comes or goes on an answer that was never asked.
            if hm?.isEmpty == false {
            asked.append("Who is with you? → " + (listed.isEmpty ? "nobody" : listed.joined(separator: ", ")))
            commit { now in
                for c in cast {
                    let isListed = listed.contains { $0.caseInsensitiveCompare(c.name) == .orderedSame }
                    let shown = Cards.mentions(c, in: reply)
                    guard shown else { continue }
                    if let i = now.whereabouts.firstIndex(where: { Cards.card(for: $0, in: now)?.id == c.id }) {
                        let onCommsOnly = commsSpeakersThisTurn.contains { $0.caseInsensitiveCompare(c.name) == .orderedSame }
                        if isListed, !onCommsOnly, now.whereabouts[i].here == false, Self.showsArriving(c, in: reply) {
                            CastMap.arrive(&now, name: c.name, in: now.location, engaged: false, clearErrand: true)
                            filed.append("Came into view: " + c.name)
                        } else if !isListed, now.whereabouts[i].here != false {
                            let note = CastMap.depart(&now, name: c.name, contextText: playerSaid + " " + reply, elapsedMinutes: 3, fetchItem: pendingFetchItemThisTurn)
                            if !note.isEmpty { filed.append(note) }
                        }
                    } else if isListed {
                        CastMap.arrive(&now, name: c.name, in: now.location, engaged: false, clearErrand: true)
                        filed.append("Came into view: " + c.name)
                    }
                }
            }
            }
        }

        // Anyone new? The model lists everyone the moment shows here; anyone not already on file
        // is put to the model against the cast: one of them, or someone new.
        let lm = await ask("Who does the moment show?", Prompts.rebuildPeopleShown, JSONGrammar.strings("people", max: 6, chars: 60), 120)
        guard lm != nil else { return }
        let shown: [String] = ((lm?["people"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count > 2 }
        asked.append("Who does the moment show? → " + (shown.isEmpty ? "nobody" : shown.joined(separator: "; ")))
        let playerRoleWords = Continuity.wordSet(start.setup.who + " " + (start.cast.first(where: \.isPlayer)?.desc ?? ""))
        let distinctRoles: Set<String> = [
            "baker", "bartender", "waiter", "waitress", "cook", "chef", "barber", "clerk", "cashier",
            "shopkeeper", "proprietor", "innkeeper", "host", "hostess", "driver", "cabby", "officer",
            "policeman", "constable", "detective", "doctor", "nurse", "pharmacist", "tailor", "butcher",
            "florist", "grocer", "postman", "librarian", "concierge", "porter", "pianist", "musician",
            "singer", "priest", "captain", "sailor", "guard", "doorman", "barista", "server", "patroller"
        ]
        for who in shown {
            let l = who.lowercased()
            if Self.isPlayerReference(who, playerName: start.playerName) { continue }
            // Named as someone on file: nothing to ask.
            if start.cast.contains(where: { c in l.contains(c.name.lowercased()) || Continuity.wordSet(who).contains(Cards.first(c.name).lowercased()) }) { continue }
            let whoWords = Continuity.wordSet(who)
            // A distinct occupation not held by anyone on file (or the player) is unambiguously
            // someone new — never let a 4B model merge them into an existing character.
            let matchedDistinct = whoWords.intersection(distinctRoles)
            let hasDistinctRole = !matchedDistinct.isEmpty
                && matchedDistinct.isDisjoint(with: playerRoleWords)
                && !start.cast.contains { c in !matchedDistinct.isDisjoint(with: Continuity.wordSet(c.role + " " + c.name)) }
            var isNew = hasDistinctRole
            var roleSaid = hasDistinctRole ? who : ""
            if !hasDistinctRole {
                let castList = start.cast.filter { !$0.isPlayer }.map { $0.name + roleOf($0) }.joined(separator: "; ")
                let pm = await ask("Who is " + clip(who, 40) + "?",
                                   "In this moment the story shows \"" + who + "\". Is that the player (\"you\"), one of PEOPLE, or someone new?\nPEOPLE: " + castList
                                   + "\nAnswer \"the player\" if it refers to you, an exact name from PEOPLE if it matches one of them, or \"someone new\" if it is another person.\nOutput ONLY one JSON object:\n{\"who\":\"the player, someone new, or exact name from PEOPLE\",\"role\":\"2-3 plain words if someone new, else empty\"}",
                                   JSONGrammar.pickOne("who", from: ["the player", "someone new"] + start.cast.filter { !$0.isPlayer }.map(\.name), free: "role", chars: 40), 50)
                guard pm != nil else { return }
                let picked = ((pm?["who"] as? String) ?? (pm?["answer"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if picked.lowercased() != "someone new" {
                    asked.append("Who is " + who + "? → " + (picked.isEmpty ? "?" : picked))
                    continue
                }
                isNew = true
                roleSaid = ((pm?["role"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard isNew, !Self.isPlayerReference(roleSaid, playerName: start.playerName) else { continue }
            asked.append("Who is " + who + "? → someone new" + (roleSaid.isEmpty ? "" : " (" + roleSaid + ")"))
            // Their name if the story gives one ("Mr. Elias"), otherwise what they are ("The police inspector").
            let named = who.first?.isUppercase == true && !["the ", "a ", "an "].contains { who.lowercased().hasPrefix($0) }
            let name = named ? who : (Self.roleName(roleSaid) ?? Self.roleName(who) ?? "")
            commit { now in
                guard !name.isEmpty else { return }
                if let added = addNewcomer(&now, name: name, role: roleSaid.isEmpty ? who : roleSaid, about: reply + " " + playerSaid + " " + who, engaged: false) {
                    filed.append("New person card: " + added + (roleSaid.isEmpty ? "" : " (" + roleSaid + ")"))
                } else {
                    refused.append(name + " (could not add as someone new)")
                }
            }
        }


        // 3. What is each person in view doing? One short question each, for the ones the reply shows.
        let mid: Adventure = adventure ?? start
        var inView: [LoreEntry] = []
        for w in mid.whereabouts where w.here != false {
            let f = Cards.first(w.name).lowercased()
            guard f != me, f != "you", let c = Cards.card(for: w, in: mid), Cards.mentions(c, in: reply) else { continue }
            if !inFocus(c.name) { times.append(c.name + " skipped (outside the fovea)"); continue }
            inView.append(c)
        }
        // Each of them on the grid: what they are doing, their expression, what they hold, where
        // they are and what they face. One question each, only for people the moment shows (the
        // rest were out of view, so nothing the player saw could have changed them).
        let gridNow: Room? = mid.room
        let justDrawn = redrawnNow || (adventure?.rooms.count ?? 0) > roomBefore || (start.room == nil && mid.room != nil)
        let personZones: [String] = gridNow.map { Zone.menu($0, people: true) } ?? []
        var faceList: [String] = ["you", "the door"]
        if let g = gridNow {
            if !g.windows.isEmpty { faceList.append("the window") }
            faceList += g.people.filter { $0.kind == .person }.map(\.name)
            faceList += Array(g.objects.filter { !Rules.rule($0.icon).small && $0.icon != "rug" }.map(\.name).prefix(6))
        }
        // Everyone in view, and everyone the player is with, in one batch: what each is doing,
        // their expression, what they hold and wear, where they are and what they face, and (for
        // the ones the player is with) how they feel about the player. One flat object each.
        let facingNow: [LoreEntry] = mid.whereabouts.filter { $0.here != false && $0.engaged == true }.compactMap { Cards.card(for: $0, in: mid) }.filter { inFocus($0.name) }
        var batch: [LoreEntry] = Array(inView.prefix(3))
        for c in facingNow.prefix(2) where !batch.contains(where: { $0.id == c.id }) { batch.append(c) }
        var feelings: [(LoreEntry, String)] = []
        if !batch.isEmpty {
            let showsList = batch.map { c in
                let was = mid.whereabouts.first { Cards.card(for: $0, in: mid)?.id == c.id }?.doing ?? ""
                return "- " + c.name + roleOf(c) + (was.isEmpty ? "" : " (was: " + clip(was, 80) + ")") + (inView.contains { $0.id == c.id } ? "" : " (the story doesn't show them this moment: stays put, same as before)")
            }
            let q = "THE PLACES: " + (["stays put"] + personZones + [Self.goneOut]).joined(separator: "; ") + "\nTHE FACES: " + faceList.joined(separator: "; ")
                + "\nTHE PEOPLE:\n" + showsList.joined(separator: "\n")
                + "\n\nAbout each of THE PEOPLE at the end of the moment, only as the story shows it, one object each, in that order. Output ONLY one JSON object:\n{\"people\":[{\"name\":\"one of THE PEOPLE\",\"doing\":\"what they are doing now, a few words: something that goes on (knitting, polishing glasses, watching the fog). A quick action, theirs before (was) or in the story (setting a glass down, nodding), is over once shown: say what they do next, or nothing in particular. Their eyes decide it: eyes on the book is reading; eyes on you means they have paused (the book can still be in their hands, under holding)\",\"expression\":\"their face, one to three words (smiling warmly, tired, attentive): never their voice, hair or hands\",\"holding\":\"nothing if they set it down, handed it over, or released it; otherwise same as before or the exact held object\",\"dressed\":\"yes only if the story shows them putting something on or taking something off; otherwise no\",\"wearing\":\"if dressed is yes, the clothes they wear now (a coat, a hat), never hair, skin or hands; otherwise same\",\"moved\":\"yes only if the story shows them walking somewhere, or someone asked them to come over; otherwise no\",\"where\":\"one of THE PLACES; stays put if they didn't move; " + Self.goneOut + " only if the story shows them walking out of the place the player is in now, without the player\",\"facing\":\"one of THE FACES\",\"feels\":\"how they feel about you, one or two words\"}]}\nThe form:"
            let momentWords = Continuity.wordSet(reply + " " + playerSaid)
            let holdableRoomObjects: [String] = (gridNow?.objects ?? [])
                .filter { Rules.rule($0.icon).small && Self.holdable($0.name) && Continuity.grounded($0.name, in: momentWords, share: 0.5) }
                .map { Fovea.bare($0.name) }
            let alreadyHeld: [String] = (gridNow?.people.flatMap(\.holding) ?? []).filter { Self.holdable($0) }
            let realHolds: [String] = Array(Set(holdableRoomObjects + alreadyHeld)).sorted()
            let dm = await ask("Everyone now?", q, JSONGrammar.peopleNow(names: batch.map(\.name), zones: personZones + [Self.goneOut], faces: faceList, holds: realHolds), 60 + 75 * batch.count)
            guard let dm else { return }
            var seen: Set<UUID> = []
            for e in ((dm["people"] as? [Any]) ?? []).compactMap({ $0 as? [String: Any] }) {
                let said = ((e["name"] as? String) ?? "")
                guard let c = batch.first(where: { $0.name.caseInsensitiveCompare(said) == .orderedSame }), !seen.contains(c.id) else { continue }
                seen.insert(c.id)
                func field(_ k: String) -> String {
                    // A note in brackets ("(implied from the bartender)") is the model thinking aloud, not an answer.
                    let raw = ((e[k] as? String) ?? "").replacingOccurrences(of: #"\s*\([^)]*\)?"#, with: "", options: .regularExpression)
                    let v = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .\n'\""))
                    return v.count > 2 && !Self.echoesPrompt(v) && !["nothing", "none", "n/a", "same"].contains(v.lowercased()) ? v : ""
                }
                if facingNow.prefix(2).contains(where: { $0.id == c.id }) {
                    let feels = field("feels")
                    if feels.split(separator: " ").count <= 4, !feels.isEmpty { feelings.append((c, feels)) }
                }
                // Someone the story doesn't show this moment keeps what they were doing.
                guard inView.prefix(3).contains(where: { $0.id == c.id }) else { continue }
                // "Nothing in particular": the last thing they did is over, and they go back to just being there.
                let rawDoing = ((e["doing"] as? String) ?? "").lowercased()
                let doneNow = rawDoing.contains("nothing in particular")
                let doing = doneNow ? "" : field("doing")
                // A face, in a few words: a longer answer ("a deep rumble in his voice") is not one.
                let face0 = field("expression")
                let face = face0.split(separator: " ").count <= 4 ? face0 : ""
                var holds = field("holding")
                if holds.contains("(") || holds.lowercased().contains("hand") || holds.lowercased().contains("implied") { holds = "" }
                // Clothes change only when the model first says the story shows them dressing or
                // undressing: "over his glasses" in passing is not a new outfit.
                let dressedSaid = ((e["dressed"] as? String) ?? "").lowercased()
                let wears = dressedSaid.hasPrefix("y") ? field("wearing") : ""
                if !dressedSaid.hasPrefix("y"), !field("wearing").isEmpty { refused.append(c.name + " wearing " + field("wearing") + " (the story didn't show them dressing)") }
                // A move is made only when the model first says they moved, or were asked to: a place
                // picked from the list on its own ("at the bar") moved everyone in beside the player.
                let movedSaid = ((e["moved"] as? String) ?? "").lowercased()
                let whereSaid = movedSaid.hasPrefix("y") ? field("where") : ""
                if !movedSaid.hasPrefix("y"), !field("where").isEmpty, field("where") != "stays put" { refused.append(c.name + " → " + field("where") + " (they didn't move and weren't asked to)") }
                let facingSaid = field("facing")
                asked.append(c.name + " now? → " + [doing, face, whereSaid == "stays put" ? "" : whereSaid, facingSaid.isEmpty ? "" : "facing " + facingSaid, wears.isEmpty ? "" : "wearing " + wears]
                    .filter { !$0.isEmpty }.joined(separator: "; "))
                commit { now in
                    // Someone the story shows leaving goes off the map (they are no longer here).
                    // Arriving somewhere together, the story shows them leaving the last place with you:
                    // that is not leaving you. Only someone walking out of where you are now has gone.
                    let arrivedTogether = !placeBeforeTurn.isEmpty && now.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
                    if whereSaid == Self.goneOut, !arrivedTogether {
                        let note = CastMap.depart(&now, name: c.name, contextText: playerSaid + " " + reply, task: doing, elapsedMinutes: 3, fetchItem: pendingFetchItemThisTurn)
                        if !note.isEmpty { filed.append(note) }
                        return
                    }
                    if doneNow, let i = now.whereabouts.firstIndex(where: { Cards.card(for: $0, in: now)?.id == c.id }), !now.whereabouts[i].doing.isEmpty {
                        filed.append(c.name + " done: " + now.whereabouts[i].doing)
                        now.whereabouts[i].doing = ""
                        if var rr = now.room, let t = rr.named(c.name) { var q = t; q.doing = ""; Placer.put(&rr, q); now.room = rr }
                    }
                    if !doing.isEmpty, let i = now.whereabouts.firstIndex(where: { Cards.card(for: $0, in: now)?.id == c.id }), now.whereabouts[i].here != false {
                        if now.whereabouts[i].doing.caseInsensitiveCompare(doing) != .orderedSame { filed.append(c.name + " now: " + doing) }
                        now.whereabouts[i].doing = clip(doing, 100)
                    }
                    guard var r = now.room, let t = r.named(c.name), t.isPerson else { return }
                    var p = t
                    if !face.isEmpty, face != p.expression { p.expression = clip(face, 60); filed.append(c.name + " expression: " + face) }
                    // What someone holds is a holdable prop explicitly shown in this moment (or already in their hands).
                    if !stickyHands {
                        let rawHolds = ((e["holding"] as? String) ?? "")
                        if Self.releasedHolding(rawHolds) {
                            p.holding = []
                        } else if !holds.isEmpty, holds.lowercased() != "same as before" {
                            let real: [String] = r.objects.filter { Rules.rule($0.icon).small }.map { Fovea.bare($0.name) } + r.people.flatMap(\.holding)
                            let replyAndInput = Continuity.wordSet(reply + " " + playerSaid)
                            let alreadyTheirs = p.holding.contains { Self.similar($0, holds) || Continuity.grounded(holds, in: Continuity.wordSet($0), share: 0.6) }
                            if let match = real.first(where: { Self.similar($0, holds) || Continuity.grounded(holds, in: Continuity.wordSet($0), share: 0.7) }),
                               Self.holdable(match),
                               alreadyTheirs || Continuity.grounded(match, in: replyAndInput, share: 0.5) {
                                p.holding = [match]
                            } else if Self.holdable(holds), holds.split(separator: " ").count <= 4,
                                      Continuity.grounded(holds, in: replyAndInput, share: 0.6) {
                                p.holding = [holds]
                            } else {
                                refused.append(c.name + " holding " + holds + " (not shown in their hands)")
                            }
                        }
                        // Never erase an item the player just handed to this person on this turn
                        // (e.g. if they tucked it into an apron pocket, they still have it!).
                        for hand in handedOverThisTurn where hand.recipient.caseInsensitiveCompare(c.name) == .orderedSame {
                            if !p.holding.contains(where: { Self.similar($0, hand.item) }) {
                                p.holding.append(clip(hand.item, 50))
                            }
                        }
                    }
                    if !wears.isEmpty, wears.caseInsensitiveCompare(p.wearing) != .orderedSame { p.wearing = clip(wears, 80); filed.append(c.name + " wears: " + wears) }
                    if !doing.isEmpty { p.doing = clip(doing, 100) }
                    Placer.put(&r, p)
                    if !whereSaid.isEmpty, whereSaid != "stays put", plannedNow[c.name] == nil, !justDrawn, var z = Zone.parse(whereSaid), t.pastMoves.first != z.text {
                        if case .at(let n) = z, let was = t.pastMoves.first, was.hasPrefix("behind"), was.contains(Zone.short(n)) { z = .behind(n) }
                        if z.text == t.pastMoves.first { now.room = r; return }
                        let note = Placer.placePerson(&r, p, zone: z)
                        r.log.append("move: " + c.name + " → " + z.text + (note.isEmpty ? "" : " (" + note + ")"))
                        if let moved = r.thing(p.id) { r.things[r.index(p.id)!].pastMoves = [z.text] + Array(moved.pastMoves.prefix(7)) }
                        filed.append(c.name + " moves " + z.text)
                    }
                    if !facingSaid.isEmpty {
                        let before = r.thing(p.id)?.facing
                        Placer.turn(&r, p.id, toward: facingSaid)
                        if r.thing(p.id)?.facing != before { r.log.append("turn: " + c.name + " to " + facingSaid) }
                    }
                    now.room = r
                }
            }
        }
        // Anyone the player's own words showed leaving ("The daughter says goodnight, puts on a
        // coat and leaves") is gone, whatever the question above made of it: the player wrote it.
        if !leaversThisTurn.isEmpty {
            let departed = leaversThisTurn
            commit { now in
                for who in departed {
                    let note = CastMap.depart(&now, name: who, contextText: playerSaid + " " + reply, elapsedMinutes: 3)
                    if !note.isEmpty { filed.append(note + " (in your words)") }
                }
            }
        }
        for (c, feels) in feelings {
            asked.append(c.name + " feels? → " + feels)
            commit { now in
                let key = c.name.lowercased()
                if let was = now.feelings[key], was.caseInsensitiveCompare(feels) != .orderedSame { filed.append(c.name + " now feels " + feels + " (was " + was + ")") }
                now.feelings[key] = feels.lowercased()
            }
        }

        // What the person facing the player said, kept with them, word for word (code, no question).
        let lines: [String] = Self.quotes(in: reply)
        if let speaker = mid.whereabouts.first(where: { $0.here != false && $0.engaged == true }).flatMap({ Cards.card(for: $0, in: mid) }), !lines.isEmpty {
            commit { now in
                guard var r = now.room, let t = r.named(speaker.name), let i = r.index(t.id) else { return }
                r.things[i].dialogue = Array((r.things[i].dialogue + lines.map { clip($0, 160) }).suffix(8))
                now.room = r
            }
        }

        // What each person the player is with wants right now, and what they just learned about
        // the player (only from the player's own words).
        let mineOnly = Continuity.wordSet(playerSaid + " you your player " + start.playerName)
        for c in facingNow.prefix(2) {
            let wm = await ask("What does " + c.name + " want, and what did they learn?", Prompts.rebuildWants(c.name + roleOf(c)),
                               JSONGrammar.wants, 130)
            guard wm != nil else { return }
            let trim = CharacterSet(charactersIn: " .\n")
            let wants: String = ((wm?["wants"] as? String) ?? "").trimmingCharacters(in: trim)
            let learnedSaid: String = ((wm?["learned"] as? String) ?? "").trimmingCharacters(in: trim)
            let warmsUp = ((wm?["warms_up"] as? String) ?? "").trimmingCharacters(in: trim).lowercased().hasPrefix("y")
            var learned: String = ""
            // Before the player has said a word (the opening), nobody has learned anything about
            // them and nothing has passed between them yet.
            if !playerSaid.isEmpty, learnedSaid.count > 5, !Self.echoesPrompt(learnedSaid), Continuity.grounded(learnedSaid, in: mineOnly, share: 0.5) { learned = learnedSaid }
            let wantOK = wants.count > 3 && !Self.echoesPrompt(wants)
            // What happened between them and the player, kept on their card: only what the player's
            // own words or the reply show.
            let betweenSaid: String = ((wm?["between"] as? String) ?? "").trimmingCharacters(in: trim)
            var together: String = ""
            let togetherWords: Set<String> = Continuity.wordSet(playerSaid + " " + reply + " you your " + c.name + " " + c.role)
            if !playerSaid.isEmpty, betweenSaid.count > 5, !Self.echoesPrompt(betweenSaid),
               !betweenSaid.contains("?"), !betweenSaid.contains("\""), !betweenSaid.contains("“"),
               Continuity.grounded(betweenSaid, in: togetherWords, share: 0.6) {
                together = betweenSaid
            }
            let wantsLine: String = c.name + " wants? → " + (wantOK ? wants : "not shown") + (learned.isEmpty ? "" : "; learned: " + learned)
            asked.append(wantsLine + (together.isEmpty ? "" : "; between you: " + together))
            commit { now in
                let key = c.name.lowercased()
                if wantOK {
                    if (now.wants[key] ?? "").caseInsensitiveCompare(wants) != .orderedSame { filed.append(c.name + " wants: " + wants) }
                    now.wants[key] = clip(wants, 120)
                }
                var known: [String] = now.knows[key] ?? []
                // Only things about the player, not a note that they asked something.
                let junk = learned.range(of: #"(?i)^(you|the player) (asked|are curious|is curious|have forgotten|has forgotten|want to know|wants to know)"#, options: .regularExpression) != nil
                var tidy = learned.replacingOccurrences(of: "the player", with: "you")
                for (from, to) in [(#"\byou is\b"#, "you are"), (#"\byou was\b"#, "you were"), (#"\byou has\b"#, "you have"), (#"\bthemselves\b"#, "yourself"), (#"\byou introduced (himself|herself)\b"#, "you introduced yourself"), (#"\b(himself|herself)\b"#, "yourself"),
                                   (#"(?i)^you are (sitting|standing|listening|asking|waiting|looking)\b.*"#, "")] {
                    tidy = tidy.replacingOccurrences(of: from, with: to, options: .regularExpression)
                }
                var fresh: [String] = tidy.isEmpty || junk ? [] : [clip(tidy, 110)]
                if let said = Continuity.selfIntroduction(playerSaid) { fresh.append("your name is " + said) }
                for f in fresh where !known.contains(where: { Self.similar($0, f) }) {
                    known.append(f)
                    filed.append(c.name + " now knows: " + f)
                }
                now.knows[key] = Self.keepKnown(known)
                if !together.isEmpty {
                    var shared: [String] = now.between[key] ?? []
                    if !shared.contains(where: { Self.similar($0, together) }) {
                        shared.append(clip(together, 110))
                        now.between[key] = Array(shared.suffix(6))
                        filed.append("Between you and " + c.name + ": " + together)
                    }
                    var archive = now.sharedMoments[key] ?? []
                    let formatted = Self.formatSharedMoment(clip(together, 130), location: start.location)
                    if !archive.contains(where: { Self.similar($0, together) || Self.similar($0, formatted) }) {
                        archive.append(formatted)
                        now.sharedMoments[key] = Array(archive.suffix(30))
                    }
                }
            }
            if !playerSaid.isEmpty, warmsUp {
                maybeOpenUp(c, warmsUp: true)
            }
        }

        // Where the player is in the room now, and which way they face: picked from the grid's places.
        if let g = adventure?.room, g.player != nil {
            let zs = Zone.menu(g, people: true)
            var fl: [String] = ["the door"]
            if !g.windows.isEmpty { fl.append("the window") }
            fl += g.people.filter { $0.kind == .person }.map(\.name)
            fl += Array(g.objects.filter { !Rules.rule($0.icon).small && $0.icon != "rug" }.map(\.name).prefix(6))
            let q = "THE PLACES: " + (["stays put"] + zs).joined(separator: "; ") + "\nTHE FACES: " + fl.joined(separator: "; ")
                + "\n\nWhere is the player at the end of the moment, and who or what are they facing? Only what the player did or the story shows: if the player walked over to someone, they are beside that person now. Output ONLY one JSON object:\n{\"where\":\"one of THE PLACES; stays put if they didn't move\",\"facing\":\"one of THE FACES\"}\nThe form:"
            let sm = await ask("Where are you in the room?", q, JSONGrammar.playerNow(zones: zs, faces: fl), 50)
            guard let sm else { return }
            let whereSaid = ((sm["where"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            let facingSaid = ((sm["facing"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            asked.append("Where are you in the room? → " + whereSaid + (facingSaid.isEmpty ? "" : ", facing " + facingSaid))
            // Seated, and the answer would take you off the seat ("by the counter"): only an
            // outright getting up in the story or the player's words does that.
            var standsUp = true
            var isSeatMove = false
            if case .on = Zone.parse(whereSaid) { isSeatMove = true }
            if !whereSaid.isEmpty, whereSaid != "stays put", !isSeatMove, let seatID = (adventure ?? start).room?.player?.on,
               let seat = (adventure ?? start).room?.thing(seatID) {
                // Two pictures, not yes or no: "I get up and step out through the door" got a "no".
                let up = "stands up or walks somewhere"
                let stay = "stays sitting"
                let uq = "You were sitting on the " + Fovea.bare(seat.name) + ". From THE PLAYER's words and THE STORY, does the player stand up or walk somewhere, or stay sitting on it?\nCHOICES: " + up + "; " + stay
                let um = await ask("Did you get up?", uq + "\nOutput ONLY one JSON object:\n{\"answer\":\"one of CHOICES\"}\nThe form:", JSONGrammar.one("answer", from: [up, stay]), 40)
                standsUp = ((um?["answer"] as? String) ?? "") == up
                asked.append("Did you get up? → " + (standsUp ? "yes" : "no, still on the " + Fovea.bare(seat.name)))
            }
            commit { now in
                guard var r = now.room, let me = r.player else { return }
                // Seated, and the answer names another seat ("on the chair" while you sit on the
                // stool): if that seat is taken or not there, you stay on yours, not stood up beside it.
                var test = r
                if whereSaid != "stays put", standsUp, let z = Zone.parse(whereSaid) { Placer.placePerson(&test, me, zone: z) }
                let keptSeat = isSeatMove && me.on != nil && test.player?.on == nil
                if whereSaid != "stays put", standsUp, !keptSeat, let z = Zone.parse(whereSaid) {
                    r = test
                    r.log.append("move: you → " + z.text)
                    let spot: String
                    switch z {
                    case .on(let n): spot = "on " + Fovea.bare(n)
                    default: spot = z.text
                    }
                    if now.spot.caseInsensitiveCompare(spot) != .orderedSame { filed.append("You are now: " + spot) }
                    now.spot = spot
                    // If an engaged companion is holding your hand / arm-in-arm / walking with you,
                    // keep them right beside you on the map instead of stranding them across the room.
                    let closeCue = #"(?i)\b(holding (your|my|her|his) hand|hand in hand|arm in arm|linking arms|walking (with you|together|beside you)|beside you)\b"#
                    let playerWalksClose = playerSaid.range(of: closeCue, options: .regularExpression) != nil
                    if let meMoved = r.player {
                        for w in now.whereabouts where w.here != false && w.engaged == true {
                            guard let p = r.named(w.name), p.isPerson, RoomGrid.distance(meMoved, p) > 1.6 else { continue }
                            if playerWalksClose || w.doing.range(of: closeCue, options: .regularExpression) != nil {
                                let note = Placer.placePerson(&r, p, zone: .beside(meMoved.name))
                                r.log.append("move: " + p.name + " → beside you" + (note.isEmpty ? "" : " (" + note + ")"))
                            }
                        }
                    }
                }
                if !facingSaid.isEmpty { Placer.turn(&r, me.id, toward: facingSaid) }
                now.room = r
            }
        }

        // 4. What does the player have? New things are added; a thing leaves only when the moment
        // shows it going. Only what this reply shows counts (ordering a drink is not having it).
        let had = start.carrying.isEmpty ? "(nothing listed)" : start.carrying.joined(separator: "; ")
        let cm = await ask("What do you have?", "YOU HAD: " + had + "\n" + Prompts.rebuildCarrying, JSONGrammar.strings("has", max: 6, chars: 60), 120)
        guard cm != nil else { return }
        let inReply = Continuity.wordSet(reply)
        // What someone else is wearing is theirs, and a smell or a light is nothing to carry.
        let theirs: [Set<String>] = start.cast.map { Continuity.wordSet($0.desc) }
        let mineSaid = Continuity.wordSet(playerSaid)
        var held = checked(strings(cm, "has", cap: 6).map { clip($0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")), 70) }).filter { h in
            let w: Set<String> = Continuity.wordSet(h).filter { $0.count > 2 }
            let worn = w.count >= 2 && theirs.contains(where: { w.intersection($0).count >= 2 })
            if worn, w.intersection(mineSaid).count < 2, !start.carrying.contains(where: { Self.similar($0, h) }) {
                refused.append(h + " (someone else's)")
                return false
            }
            if start.carrying.contains(where: { Self.similar($0, h) }) { return true }
            // Something new in your hands has to come from your own words or be shown as yours:
            // someone else "holding up a spool of thread" doesn't put it in your hands, and what you
            // just set down doesn't come back because the reply names it.
            if putDownThisTurn.contains(where: { Self.similar($0, h) || Continuity.grounded($0, in: Continuity.wordSet(h), share: 0.5) }) {
                refused.append(h + " (you just put it down)")
                return false
            }
            guard Continuity.grounded(h, in: inReply) else {
                refused.append(h + " (not in this reply)")
                return false
            }
            // Single-owner prop custody: a prop currently held by an NPC here stays theirs unless
            // the player actually took it (`pickedThisTurn`) or received it back (`gotBackThisTurn`).
            let npcHeld: [String] = ((adventure ?? start).room?.people ?? []).filter { $0.kind == .person }.flatMap(\.holding)
            let wasPicked = !pickedThisTurn.isEmpty && Self.similar(pickedThisTurn, h)
            let wasReturned = !gotBackThisTurn.isEmpty && Self.similar(gotBackThisTurn, h)
            if npcHeld.contains(where: { Self.similar($0, h) || Continuity.grounded($0, in: Continuity.wordSet(h), share: 0.6) || Continuity.grounded(h, in: Continuity.wordSet($0), share: 0.6) }),
               !wasPicked, !wasReturned {
                refused.append(h + " (held by someone else here)")
                return false
            }
            // A thing on the map (the record on the gramophone, the mugs on the table) stays there
            // unless the player's own words or AI item resolver picked it up.
            let onMap: [String] = (start.room?.objects ?? []).map { Zone.short($0.name) } + (start.room?.people ?? []).flatMap(\.holding)
            if onMap.contains(where: { Self.similar($0, h) || Continuity.grounded($0, in: Continuity.wordSet(h), share: 0.6) }),
               !wasPicked, !Continuity.grounded(h, in: mineSaid, share: 0.5) {
                refused.append(h + " (it's in the room, not in your hands)")
                return false
            }
            return wasPicked || Continuity.grounded(h, in: mineSaid, share: 0.5) || Continuity.grounded(h, in: inReply, share: 0.6)
        }
        // What the AI item resolver picked up this turn stays in hand if the story shows it.
        if !pickedThisTurn.isEmpty, Continuity.grounded(pickedThisTurn, in: inReply, share: 0.6),
           !held.contains(where: { Self.similar($0, pickedThisTurn) }),
           !start.carrying.contains(where: { Self.similar($0, pickedThisTurn) }) {
            held.append(pickedThisTurn)
        }
        // The same thing under another name ("wet coat", "dripping coat") or something you wear
        // ("You wear an umbrella-laden coat", "dark-blue wool sack coat with brass buttons") is
        // not a portable item in your hands.
        do {
            func head(_ s: String) -> String { s.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? "" }
            let wornTexts: [String] = [start.room?.player?.wearing ?? "", start.setup.who]
                + start.facts.filter { $0.hasPrefix("You wear") || ($0.hasPrefix("You are") && $0.range(of: #"(?i)\b(dressed|wearing|wear|uniform|coat|trousers|hat|cap)\b"#, options: .regularExpression) != nil) }
            let worn = wornTexts.filter { !$0.isEmpty }.map { Continuity.wordSet($0) }
            let garmentParts: Set<String> = ["button", "buttons", "collar", "cuff", "cuffs", "sleeve", "sleeves", "lapel", "lapels", "hem", "uniform", "pocket", "pockets", "shoelace", "laces"]
            let playerPickedIt = !pickedThisTurn.isEmpty
            var heads = Set(start.carrying.filter { c in !held.contains(where: { Self.similar($0, c) }) }.map(head))
            held = held.filter { h in
                let k = head(h)
                if !start.carrying.contains(where: { Self.similar($0, h) }) {
                    if garmentParts.contains(k) && !Continuity.grounded(h, in: mineSaid, share: 0.5) {
                        refused.append(h + " (part of clothes you wear)")
                        return false
                    }
                    if k.count > 2, worn.contains(where: { $0.contains(k) }), !(playerPickedIt && Self.similar(pickedThisTurn, h)) {
                        refused.append(h + " (you wear it)")
                        return false
                    }
                    if Rules.clothing.contains(k), !Continuity.grounded(h, in: mineSaid, share: 0.5) {
                        refused.append(h + " (clothes you wear)")
                        return false
                    }
                }
                if k.count > 2, !heads.insert(k).inserted { refused.append(h + " (the same thing as one you have)"); return false }
                return true
            }
        }
        // Only real things go in your hands: "shivering" or "soaked to the bone" is not one.
        var heldThings: [String] = []
        for h in held {
            if start.carrying.contains(where: { Self.similar($0, h) }) { heldThings.append(h); continue }
            let what = await Self.whatIs(h, noun: { q in
                let m = await ask("What object is " + clip(h, 40) + "?", q + "\nOutput ONLY one JSON object:\n{\"object\":\"one noun, or none\"}\nThe form:", JSONGrammar.text("object", chars: 24), 16)
                return (m?["object"] as? String) ?? ""
            }, choose: { q, opts in
                let m = await ask(clip(q, 70), q + "\nCHOICES: " + opts.joined(separator: "; ") + "\nOutput ONLY one JSON object:\n{\"answer\":\"one of CHOICES\"}\nThe form:", JSONGrammar.one("answer", from: opts), 64)
                return (m?["answer"] as? String) ?? ""
            }, yesNo: { _ in nil })
            // Only what can be carried: furniture can't be in your hands, and neither can a
            // "shivering frame".
            if what.hasPrefix("small") || what.hasPrefix("worn") { heldThings.append(h) } else { refused.append(h + " (" + what + ")") }
        }
        held = heldThings
        asked.append("What do you have? → " + (held.isEmpty ? "nothing new" : held.joined(separator: "; ")))
        commit { now in
            guard !held.isEmpty else { return }
            var ledger = held
            for old in start.carrying where !held.contains(where: { Self.similar($0, old) }) {
                let explicitlyDropped = putDownThisTurn.contains(where: { Self.similar($0, old) })
                let justTaken = !pickedThisTurn.isEmpty && Self.similar(pickedThisTurn, old)
                let gotBack = !gotBackThisTurn.isEmpty && Self.similar(gotBackThisTurn, old)
                if explicitlyDropped, !justTaken, !gotBack { filed.append("Gone from your hands: " + old); continue }
                ledger.append(old)
            }
            for h in held where !start.carrying.contains(where: { Self.similar($0, h) }) { filed.append("You have: " + h) }
            now.carrying = Array(ledger.prefix(8))
        }

        // 5. What is around? Only what this reply showed, kept with the place.
        let between = focus.isEmpty ? "" : "Only things between you and " + focus + ", or on your way to them; leave out the rest of the room.\n"
        let tm = await ask("What is around?", between + Prompts.rebuildThings, JSONGrammar.strings("things", max: 6, chars: 60), 120)
        guard tm != nil else { return }
        let candidates = checked(strings(tm, "things", cap: 6).map { clip($0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")), 70) }).filter { e in
            let w: Set<String> = Continuity.wordSet(e).filter { $0.count > 2 }
            if w.count >= 2, theirs.contains(where: { w.intersection($0).count >= 2 }) {
                refused.append(e + " (someone's own)")
                return false
            }
            if Continuity.grounded(e, in: inReply) { return true }
            refused.append(e)
            return false
        }
        // Each one, the model says what it is: a thing in the room, something someone wears or
        // carries, a sound, smell, light or mood, or part of the building or the sky.
        var around: [String] = []
        var handSized: Set<String> = []
        for e in candidates {
            // Already on the map: nothing to ask.
            if adventure?.room?.named(e) != nil { around.append(e); continue }
            let what = await Self.whatIs(e, noun: { q in
                let m = await ask("What object is " + clip(e, 40) + "?", q + "\nOutput ONLY one JSON object:\n{\"object\":\"one noun, or none\"}\nThe form:", JSONGrammar.text("object", chars: 24), 16)
                return (m?["object"] as? String) ?? ""
            }, choose: { q, opts in
                let m = await ask(clip(q, 70), q + "\nCHOICES: " + opts.joined(separator: "; ") + "\nOutput ONLY one JSON object:\n{\"answer\":\"one of CHOICES\"}\nThe form:", JSONGrammar.one("answer", from: opts), 64)
                return (m?["answer"] as? String) ?? ""
            }, yesNo: { q in
                let m = await ask(clip(q, 70), q + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
                guard let a = (m?["answer"] as? String)?.lowercased(), !a.isEmpty else { return nil }
                return a.hasPrefix("y")
            })
            if what.isEmpty || what.hasPrefix("a thing") { around.append(e); asked.append("What is " + e + "? → a thing in the room"); continue }
            // Something you could pick up with one hand is a prop of the moment: no square of its own.
            if what.hasPrefix("small") { around.append(e); handSized.insert(e); asked.append("What is " + e + "? → " + what); continue }
            refused.append(e + " (" + what + ")")
            asked.append("What is " + e + "? → " + what)
        }
        asked.append("What is around? → " + (around.isEmpty ? "nothing new" : around.joined(separator: "; ")))
        commit { now in
            guard !around.isEmpty else { return }
            let key = now.location.lowercased()
            let had = key.isEmpty ? now.things : (now.placeThings[key] ?? [])
            let merged = Array((around + had.filter { o in !around.contains { Self.similar($0, o) } }).prefix(8))
            now.things = merged
            if !key.isEmpty { now.placeThings[key] = merged }
            let added = around.filter { n in !had.contains { Self.similar($0, n) } }
            if !added.isEmpty { filed.append("Props here: " + added.joined(separator: "; ")) }
        }

        // A room is drawn once, when the place is new. After that the story's props are kept as
        // words with the place, and nothing new is added to the map: no lamps, glows or "rooms"
        // peppered in around the furniture that was laid out.
        _ = handSized

        // The background of the place: its sounds and light, kept with the place.
        let bm = await ask("What's the background like?", Prompts.rebuildSound, JSONGrammar.text("background", chars: 100), 50)
        guard bm != nil else { return }
        let soundSaid = ((bm?["background"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
        var sound: String = ""
        if soundSaid.count > 5, !Self.echoesPrompt(soundSaid) { sound = checked([soundSaid], share: 0.5).first ?? "" }
        asked.append("What's the background like? → " + (sound.isEmpty ? "nothing new" : sound))
        commit { now in
            guard !sound.isEmpty, !now.location.isEmpty else { return }
            if now.ambience[now.location.lowercased()] != sound { filed.append("Background: " + sound) }
            now.ambience[now.location.lowercased()] = clip(sound, 110)
        }

        // The room card: the weather outside and the air inside stay as they were drawn, unless
        // the story says outright that they changed ("it stops raining", "the smoke clears").
        if let g = (adventure ?? start).room, !(g.outside.isEmpty && g.inside.isEmpty) {
            let card = "THE ROOM CARD: outside: " + (g.outside.isEmpty ? "(not set)" : g.outside) + "; inside: " + (g.inside.isEmpty ? "(not set)" : g.inside) + ".\n"
            let cq = card + "Does THE STORY or THE PLAYER say outright that the weather outside has changed (the rain stops), or that something huge happened to the room itself (it burns, it floods)? People moving, talking or handing things over never count.\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:"
            let cm = await ask("Did the weather or the air change?", cq, JSONGrammar.one("answer", from: ["yes", "no"]), 24)
            guard cm != nil else { return }
            var changed = ((cm?["answer"] as? String) ?? "") == "yes"
            asked.append("Did the weather or the air change? → " + (changed ? "yes" : "no"))
            if changed {
                let nq = card + "Write the room card as it is now, after the change THE STORY tells. Keep whatever did not change exactly as it was.\nOutput ONLY one JSON object:\n{\"outside\":\"the weather and the world outside, a few words\",\"inside\":\"only the room's smells and ambience, a few words\"}\nThe form:"
                let nm = await ask("What is the room like now?", nq, JSONGrammar.pair("outside", 80, "inside", 80), 50)
                let words: Set<String> = Continuity.wordSet(playerSaid + " " + reply + " " + g.outside + " " + g.inside)
                func fresh(_ k: String, _ old: String) -> String {
                    let v = ((nm?[k] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                    guard v.count > 3, !Self.echoesPrompt(v), Continuity.grounded(v, in: words, share: 0.5) else { return old }
                    return clip(v, 90)
                }
                let out = fresh("outside", g.outside), ins = fresh("inside", g.inside)
                changed = out != g.outside || ins != g.inside
                asked.append("What is the room like now? → " + (changed ? "outside: " + out + "; inside: " + ins : "no change kept"))
                commit { now in
                    guard changed, var r = now.room else { return }
                    if r.outside != out { filed.append("Outside now: " + out) }
                    if r.inside != ins { filed.append("Inside now: " + ins) }
                    r.outside = out
                    r.inside = ins
                    now.room = r
                }
            }
        }

        // What is still hanging: kept until the story settles it.
        var pq = Prompts.rebuildPending
        if !start.pending.isEmpty { pq = "STILL HANGING:\n" + start.pending.map { "- " + $0 }.joined(separator: "\n") + "\n" + pq }
        let om = await ask("What's still hanging?", pq, JSONGrammar.strings("open", max: 3, chars: 110), 120)
        guard om != nil else { return }
        if om?.isEmpty == false {
            let hanging = strings(om, "open", cap: 3).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }.filter { h in
                if start.pending.contains(where: { Self.similar($0, h) }) { return true }
                let words = h.split(separator: " ").count
                let quoted = h.range(of: #"(?i)\b(we|our|us|me|my|i|i'm|i'll)\b"#, options: .regularExpression) != nil
                if h.count >= 105 || words < 4 || h.hasSuffix("-") || quoted {
                    refused.append(h + " (not an open thread)")
                    return false
                }
                return !checked([h], share: 0.5).isEmpty
            }
            asked.append("What's still hanging? → " + (hanging.isEmpty ? "nothing" : hanging.joined(separator: "; ")))
            commit { now in
                for h in hanging where !now.pending.contains(where: { Self.similar($0, h) }) { filed.append("Still hanging: " + h) }
                for p in now.pending where !hanging.contains(where: { Self.similar($0, p) }) { filed.append("Settled: " + p) }
                now.pending = hanging
            }
        }

        // How the player is, physically.
        let bodyQ: String = (start.body.isEmpty ? "" : "BEFORE: " + start.body + "\n") + Prompts.rebuildBody
        let bodyM = await ask("How are you, physically?", bodyQ, JSONGrammar.text("body", chars: 60), 30)
        guard bodyM != nil else { return }
        let bodySaid: String = ((bodyM?["body"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
        var body: String = ""
        if bodySaid.count > 3, !Self.echoesPrompt(bodySaid) { body = checked([bodySaid], share: 0.5).first ?? "" }
        asked.append("How are you, physically? → " + (body.isEmpty ? "no change" : body))
        commit { now in
            guard !body.isEmpty, now.body.caseInsensitiveCompare(body) != .orderedSame else { return }
            now.body = clip(body, 70)
            filed.append("You are: " + body)
        }

        // Is the goal closer? What was reached is kept, so the story knows how far along it is.
        let goal: String = start.setup.goal
        if !goal.isEmpty {
            var gq: String = "THE GOAL: " + clip(goal, 240) + "\n"
            if !start.progress.isEmpty { gq += "REACHED SO FAR:\n" + start.progress.map { "- " + $0 }.joined(separator: "\n") + "\n" }
            let gm = await ask("Is the goal closer?", gq + Prompts.rebuildGoal, JSONGrammar.yesNo("closer", then: "how", chars: 120), 60)
            guard gm != nil else { return }
            let closer = ((gm?["closer"] as? String) ?? "") == "yes"
            let howSaid: String = ((gm?["how"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
            var how: String = ""
            if closer, howSaid.count > 8, !Self.echoesPrompt(howSaid), !start.progress.contains(where: { Self.similar($0, howSaid) }) {
                how = checked([howSaid], share: 0.6).first ?? ""
            }
            asked.append("Is the goal closer? → " + (how.isEmpty ? "not this turn" : "yes: " + how))
            commit { now in
                guard !how.isEmpty else { return }
                now.progress.append(clip(how, 130))
                if now.progress.count > 8 { now.progress.removeFirst(now.progress.count - 8) }
                filed.append("Toward the goal: " + how)
            }
        }

        // Did the player get an answer? An unanswered question stays hanging, in code.
        if Self.asks(playerSaid) {
            let am = await ask("Did you get an answer?", Prompts.rebuildAnswered, JSONGrammar.one("answered", from: ["yes", "no"]), 24)
            guard am != nil else { return }
            let answered = ((am?["answered"] as? String) ?? "yes") != "no"
            asked.append("Did you get an answer? → " + (answered ? "yes" : "no"))
            commit { now in
                guard !answered else { return }
                let line: String = "You asked and got no answer yet: " + clip(playerSaid.replacingOccurrences(of: "\n", with: " "), 80)
                guard !now.pending.contains(where: { Self.similar($0, line) }) else { return }
                now.pending = Array((now.pending + [line]).suffix(3))
                filed.append("Still hanging: " + line)
            }
        }

        // Did anyone say their own name? Ask only while unnamed cast members appear in the reply.
        let unknownHere = start.cast.filter { !$0.isPlayer && !$0.known && Cards.mentions($0, in: reply) }
        if !unknownHere.isEmpty {
            let options: [String] = unknownHere.map(\.name) + ["nobody"]
            let nm = await ask("Did anyone give their name?", Prompts.rebuildName + "\nTHE LIST: " + options.joined(separator: "; "),
                               JSONGrammar.pickOne("who", from: options, free: "name", chars: 30), 40)
            guard nm != nil else { return }
            let who: String = (nm?["who"] as? String) ?? "nobody"
            let given: String = ((nm?["name"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n\"'“”"))
            let first: String = given.split(separator: " ").first.map(String.init) ?? ""
            asked.append("Did anyone give their name? → " + (who == "nobody" || first.isEmpty ? "nobody" : who + ", as " + first))
            commit { now in
                guard let i = now.lore.firstIndex(where: { $0.kind == .person && !$0.isPlayer && $0.name.caseInsensitiveCompare(who) == .orderedSame }),
                      first.count >= 3,
                      first.first?.isUppercase == true,
                      reply.contains(first) else { return }
                let real: String = now.lore[i].name
                let low = first.lowercased()
                let stopWords: Set<String> = ["the", "and", "for", "old", "new", "young", "man", "woman", "lady", "boy", "girl"]
                if !stopWords.contains(low), Continuity.wordSet(real).contains(low) {
                    if !now.lore[i].known { now.lore[i].known = true; filed.append(real + " gave their name") }
                    return
                }
                // A genuine proper personal name that belongs to nobody in the story was made up:
                // verify it is truly a capitalized personal name (never an article or role like "the")
                // before replacing it in the transcript.
                guard let badName = Self.validatedRebuildNameSwap(given: given, for: now.lore[i], in: reply, adventure: now) else { return }
                if let t = now.transcript.firstIndex(where: { $0.id == lastID }) {
                    let swap: String = "\\b" + NSRegularExpression.escapedPattern(for: badName) + "\\b"
                    now.transcript[t].text = now.transcript[t].text.replacingOccurrences(of: swap, with: Cards.first(real), options: .regularExpression)
                }
                now.lore[i].known = true
                filed.append("Name put right: " + real + " was called \"" + badName + "\"")
            }
        }

        // Did the player introduce themselves in any natural way ("Bob, nice to meet you", "Just Bobby",
        // "I go by Robert")? Runs in background while you listen and stops forever once your name is set.
        if Self.shouldCheckPlayerName(
            playerName: (adventure ?? start).playerName,
            playerSaid: playerSaid,
            parts: partsThisTurn,
            hasCaseBoard: start.caseBoard != nil,
            nameless: start.nameless,
            routedExtras: routedThisTurn?.extras ?? []
        ) {
            let pq = """
            Did the player introduce themselves and give their OWN name in THE PLAYER above (for example "My name is Bob", "Call me Sam", "Bob, nice to meet you", "I go by Robert")? Do NOT return another character's name. If the player did not give their own name, answer "no".
            Output ONLY one JSON object:
            {"gave":"yes or no","name":"their name or empty"}
            """
            let pm = await ask("Did you give your name?", pq, JSONGrammar.yesNo("gave", then: "name", chars: 30), 36)
            guard pm != nil else { return }
            let gave = JSONExtract.text(pm?["gave"]).lowercased().hasPrefix("y")
            let rawName = JSONExtract.text(pm?["name"]).trimmingCharacters(in: CharacterSet(charactersIn: " .,\"'!?"))
            let bad: Set<String> = ["", "no", "none", "nobody", "unknown", "you", "me", "player", "stranger", "traveler", "traveller", "guest", "customer", "driver", "newcomer"]
            let firstWord = rawName.split(separator: " ").first.map(String.init) ?? ""
            let groundedInSaid = firstWord.count >= 2 && Continuity.wordSet(playerSaid).contains(firstWord.lowercased())
            let isNPC = start.cast.contains { $0.name.caseInsensitiveCompare(rawName) == .orderedSame || Cards.first($0.name).caseInsensitiveCompare(firstWord) == .orderedSame }
            if gave, groundedInSaid, !bad.contains(firstWord.lowercased()), !isNPC {
                let cleanName = rawName.split(separator: " ").prefix(2)
                    .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                    .joined(separator: " ")
                asked.append("Did you give your name? → " + cleanName)
                commit { now in
                    guard now.playerName.isEmpty else { return }
                    now.playerName = cleanName
                    if let i = now.lore.firstIndex(where: \.isPlayer) { now.lore[i].name = cleanName }
                    let knowsLine = "your name is " + cleanName
                    for w in now.whereabouts where w.here != false {
                        let key = w.name.lowercased()
                        var known: [String] = now.knows[key] ?? []
                        if !known.contains(where: { Self.similar($0, knowsLine) }) {
                            known.append(knowsLine)
                            now.knows[key] = Self.keepKnown(known)
                        }
                    }
                    filed.append("Your name: " + cleanName)
                }
            } else {
                asked.append("Did you give your name? → no")
            }
        }

        // The file is no longer checked for contradictions after each turn: it cost seconds a
        // turn and flagged compatible lines (rain at the door, rain on the skylight) as slips.
        let slipSaid = ""

        // 6. Anything lasting? Filed under the person it names (the role a nameless story uses
        // becomes the name).
        let late: Adventure = adventure ?? start
        var present: [LoreEntry] = []
        for w in late.whereabouts where w.here != false {
            if let c = Cards.card(for: w, in: late) { present.append(c) }
        }
        let knownFacts = present.flatMap { Cards.facts(about: $0, in: start).suffix(3) } + start.facts.suffix(3)
        var fq = Prompts.rebuildFacts
        // Gated by the check above: what contradicts the premise or the file is a slip, already
        // turned into a correction, and never filed as a lasting fact.
        fq = "THE PREMISE (anything against it is a slip, never a fact): " + clip(Cards.premise(start), 300) + "\n" + (slipSaid.isEmpty ? "" : "A SLIP JUST CAUGHT (never file it): \"" + clip(slipSaid, 120) + "\"\n") + fq
        if !knownFacts.isEmpty { fq = "ALREADY KNOWN:\n" + Array(Set(knownFacts)).prefix(8).map { "- " + clip($0, 140) }.joined(separator: "\n") + "\n" + fq }
        let fm = await ask("Anything lasting?", fq, JSONGrammar.strings("facts", max: 2, chars: 160), 140)
        guard fm != nil else { return }
        let roles = Continuity.hiddenNames(start)
        func named(_ f: String) -> String {
            var f = f
            for r in roles {
                f = f.replacingOccurrences(of: "\"" + r.role + "\"", with: r.name, options: .caseInsensitive)
                if f.lowercased().hasPrefix(r.role.lowercased() + " ") { f = r.name + f.dropFirst(r.role.count) }
            }
            return f.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        }
        let people = start.cast.map(\.name) + [start.playerName]
        // A fact is something still true tomorrow. What the player just did is on the timeline
        // already, and what someone is doing this minute is on their card, so neither is a fact.
        let passing = #"^you\s+(\w+ed|left|went|took|sat|saw|shook|gave|told|said|got|made|came|ordered|asked|walked|stepped|entered)\b|\b(is|are)\s+(now\s+)?(watching|looking|smiling|standing|sitting|pouring|wiping|waiting|leaning|talking|staring|glancing|nodding)\b|\b(watches|smiles|stares|glances|nods|pours|wipes)\b"#
        let quoteEcho = #"\b(said|replied|answered|asked|laughed|smiled|thanked|joked|remarked|commented)\b|\b(I|me|my|mine|I'm|I'd|I've|I'll)\b"#
        let fresh = checked(strings(fm, "facts", cap: 2).map(named), share: 0.5).compactMap { Continuity.lastingFact($0, people: people) }.filter { f in
            if f.range(of: passing, options: [.regularExpression, .caseInsensitive]) != nil {
                refused.append(f + " (a passing moment, not a lasting fact)")
                return false
            }
            if f.range(of: quoteEcho, options: [.regularExpression]) != nil {
                refused.append(f + " (a conversational quote echo, not a lasting fact)")
                return false
            }
            return true
        }
        // Nothing comes from a question: "Where in this city are you from tonight?" became
        // "You are from tonight." A fact whose words all sit in a question from the reply or the
        // player is dropped. (The old per-fact "Does it last?" call is gone: the facts question
        // itself now asks only for stated facts, and one call of it once hung for two minutes.)
        let questions: [String] = (reply + " " + playerSaid).components(separatedBy: CharacterSet(charactersIn: ".!\n\"“”"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasSuffix("?") || $0.contains("?") }
        var lasting: [String] = []
        for f in fresh {
            if questions.contains(where: { Continuity.grounded(f, in: Continuity.wordSet($0), share: 0.6) }) {
                refused.append(f + " (from a question, which states nothing)")
                continue
            }
            lasting.append(f)
        }
        let freshKept = lasting
        asked.append("Anything lasting? → " + (freshKept.isEmpty ? "nothing new" : freshKept.joined(separator: " ")))
        commit { now in
            var facts = now.facts
            for f in freshKept where !facts.contains(where: { Self.similar($0, f) }) {
                // Core lore is never overwritten by something said in talk.
                if let i = facts.firstIndex(where: { Self.sameOpening($0, f) }), !now.coreFacts.contains(facts[i]) { facts[i] = clip(f, 200) } else { facts.append(clip(f, 200)) }
                let under = start.cast.first { Cards.mentions($0, in: f) }?.name ?? (f.hasPrefix("You") ? "you" : "the world")
                filed.append("Fact, under \(under): " + f)
                notes.append("Learned: " + f)
            }
            // The store can hold many facts: only the ones a lookup asks for are ever sent.
            // Core lore always stays; what was learned in talk is a rolling window of the last 30.
            let core = Set(now.coreFacts)
            let learned = facts.filter { !core.contains($0) }
            if learned.count > 30 { facts = facts.filter { core.contains($0) } + learned.suffix(30) }
            now.facts = facts
        }
        guard var now = adventure, now.id == start.id else { return }
        if !now.ledger.knowledge.isEmpty {
            let hereNames = now.whereabouts.filter { $0.here != false }.map { Cards.card(for: $0, in: now)?.name ?? $0.name }
            let spread = now.ledger.propagateKnowledge(
                spokenText: playerSaid + " " + reply,
                speaker: focus,
                presentPeople: hereNames
            )
            if !spread.isEmpty {
                filed += spread
            }
        }
        if !now.location.isEmpty {
            now.placeSeen[now.location.lowercased()] = now.playerTurns
            if let c = now.clock { now.placeClock[now.location.lowercased()] = c }
        }
        now.checks = Self.worldChanges(from: start, to: now, refused: refused, named: namesThisTurn)
        adventure = now
        library.save(now)
    }

    /// One unified AI placement question for in-room movement, seating, posture, and moving/sitting
    /// together with a companion. Replaces fragmented walk/stand/sit/stool heuristics.
    private func planRoomArrangement(_ a: Adventure, input: String, read: PlayerRead?, lastReply: String) async -> RoomArrangement? {
        guard let r = a.room, let me = r.player else { return nil }
        let places = ["stays put"] + Zone.placementMenu(r, includePeople: true, includeBareWalls: false)
        var faces: [String] = ["stays", "the door"]
        if !r.windows.isEmpty { faces.append("the window") }
        faces += r.people.filter { $0.kind == .person }.map(\.name)
        faces += Array(r.objects.filter { $0.on == nil && !Rules.rule($0.icon).small && $0.icon != "rug" }.map(\.name).prefix(6))
        let engaged = Fovea.facing(a).compactMap { w -> String? in
            guard let t = r.named(w.name), t.isPerson else { return nil }
            let state = t.on != nil ? "sitting" : "standing"
            return t.name + " (" + state + ")"
        }
        let withLine = engaged.isEmpty ? "(nobody currently paired with you)" : engaged.joined(separator: "; ")
        let peopleRoster: [String] = r.people.filter { $0.kind == .person }.map { p in
            let role = a.cast.first { $0.name.caseInsensitiveCompare(p.name) == .orderedSame }?.role ?? ""
            let roleTag = role.isEmpty ? "" : " (\(Continuity.roleLabel(role)))"
            let spot = Fovea.gridSpot(a, p.name) ?? (p.on != nil ? "sitting" : "standing")
            return "- \(p.name)\(roleTag): \(Fovea.clip(spot, 65))"
        }
        var prompt = "You direct the physical arrangement of people inside one room of an audio story.\n"
        prompt += "THE ROOM: " + r.name + " (" + r.type + ", \(r.width) × \(r.depth) m)\n"
        prompt += RoomBuilder.layoutSummary(r) + "\n"
        prompt += "YOU ARE CURRENTLY: " + Fovea.youAt(r, me, frame: a.spatialFrame) + "\n"
        if !peopleRoster.isEmpty {
            prompt += "PEOPLE IN THIS ROOM (use their exact name for 'beside <Name>'):\n" + peopleRoster.joined(separator: "\n") + "\n"
        }
        prompt += "WITH YOU RIGHT NOW: " + withLine + "\n"
        if !lastReply.isEmpty { prompt += "JUST BEFORE THIS: " + clip(lastReply, 240) + "\n" }
        let split = TurnRouter.splitTurn(input: input, parts: partsThisTurn)
        prompt += "PLAYER ACTION: " + (split.did.isEmpty ? "(none)" : clip(split.did, 220)) + "\n"
        prompt += "PLAYER SAID: " + (split.said.isEmpty ? "(nothing)" : "\"" + clip(split.said, 220) + "\"") + "\n"
        if let sp = read?.spot, !sp.isEmpty { prompt += "HINT FROM PLAYER'S WORDS: " + clip(sp, 80) + "\n" }
        prompt += "PLACES (pick an exact string from this list): " + places.joined(separator: "; ") + "\n"
        prompt += "FACES (pick an exact string from this list): " + faces.joined(separator: "; ") + "\n\n"
        prompt += "QUESTION: From PLAYER ACTION and PLAYER SAID, decide where the player moves or sits right now:\n"
        prompt += "- If the player walks, goes, steps, heads, or carries something over to a person (by name OR role like 'the bartender', 'the regular', 'the schoolteacher'), table, corner, window, counter, or seat, set moves=\"yes\" and pick the matching spot from PLACES (use 'beside <Exact Name>' for a person). When sitting down for two (e.g. a cozy corner or window seat), prefer an empty table with free seats.\n"
        prompt += "- posture: \"sitting\" if they sit down / take a seat / settle into a booth or table; \"standing\" if they stand up, get up, OR walk/go over to someone or somewhere without saying they sit down (even if they were sitting before); \"stays\" if their sitting/standing state does not change.\n"
        prompt += "- companion_comes: \"yes\" if the player says \"we\", \"us\", \"let's\", or takes their companion in WITH YOU RIGHT NOW along to sit or walk together; otherwise \"no\" (e.g. walking alone over to someone else).\n"
        prompt += "- companion_posture: \"sitting\", \"standing\", or \"stays\" for the companion if companion_comes is \"yes\" (usually matches posture).\n"
        prompt += "- If the player is only talking, gesturing, eating in place, leaning back, or asking a question without relocating or changing posture, set moves=\"no\", where=\"stays put\", posture=\"stays\", companion_comes=\"no\", companion_posture=\"stays\".\n"
        prompt += "Output ONLY one JSON object — first write 1 short sentence in \"why\" explaining where the player moves/sits and who they face, THEN fill in the fields:\n{\"why\":\"one short sentence\",\"moves\":\"yes or no\",\"where\":\"exact string from PLACES\",\"posture\":\"sitting, standing, or stays\",\"companion_comes\":\"yes or no\",\"companion_posture\":\"sitting, standing, or stays\",\"facing\":\"exact string from FACES\"}\nThe form:"
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(maxTokens: 175, temperature: 0.1, repetitionPenalty: 1.05,
                           grammar: JSONGrammar.roomArrangement(zones: Array(places.dropFirst()), faces: Array(faces.dropFirst())))
        )) ?? ""
        noteQ("plan", "Where do you move or sit?", raw, since: q0)
        return Self.parseRoomArrangement(raw)
    }

    /// Executes an AI `RoomArrangement` on the room grid using hard geometry invariants:
    /// table-aware seating, shared booths/sofas, couple seating on two chairs at the same table,
    /// guest-side bar approaches, clean standing without auto-sitting, and synced target engagement.
    static func applyRoomArrangement(
        _ a: inout Adventure,
        _ arr: RoomArrangement,
        targetName: String
    ) -> (changed: Bool, relocated: Bool, postureChanged: Bool, log: String, movedCompanions: Set<String>, engagedPerson: String?) {
        guard var r = a.room, let me0 = r.player else { return (false, false, false, "", [], nil) }
        let beforeCell = Cell(x: me0.x, y: me0.y)
        let beforeSeat = me0.on
        let beforeDistByID: [UUID: Double] = Dictionary(uniqueKeysWithValues: r.people.filter { $0.kind == .person }.map { ($0.id, RoomGrid.distance(me0, $0)) })
        let dining = RoomBuilder.diningTypes.contains(r.type)
        let targetZone = Placer.resolveZone(arr.whereText, in: r)
        var logs: [String] = []
        var movedCompanions = Set<String>()
        var engagedPerson: String? = nil

        // Walking over to a specific NPC in the room updates who you are engaged with (unless bringing a companion along).
        if !arr.companionComes, case .beside(let n)? = targetZone, let destPerson = r.named(n), destPerson.isPerson,
           let k = a.whereabouts.firstIndex(where: { $0.here != false && $0.name.caseInsensitiveCompare(destPerson.name) == .orderedSame }) {
            for i in a.whereabouts.indices where a.whereabouts[i].here != false { a.whereabouts[i].engaged = (i == k) }
            engagedPerson = destPerson.name
        }

        // Capture engaged companions before updating player position.
        let engagedCompanions: [Thing] = {
            let faced = Fovea.facing(a).compactMap { w in r.named(w.name) }.filter(\.isPerson)
            if !faced.isEmpty { return faced }
            if !targetName.isEmpty, let t = r.named(targetName), t.isPerson { return [t] }
            return []
        }()

        var playerTable: Thing? = nil
        var playerSeat: Thing? = nil
        switch arr.posture {
        case .sitting:
            let sitPartner: Thing? = {
                guard !arr.companionComes else { return nil }
                if !arr.facing.isEmpty, let f = r.named(arr.facing), f.isPerson { return f }
                if !targetName.isEmpty, let t = r.named(targetName), t.isPerson { return t }
                return nil
            }()
            var sitZone: Zone
            if let z = targetZone {
                // Hard geometry guard: if the player is walking over to sit with a specific NPC
                // (e.g. Dolores in the corner booth) but the model picked a generic furniture piece
                // across the room (e.g. "at the small round table" 6 squares away), sit beside the NPC!
                if let sp = sitPartner, case .at(let n) = z, let obj = r.named(n), !obj.isPerson,
                   RoomGrid.distance(obj, sp) > 2.2 {
                    sitZone = .beside(sp.name)
                } else {
                    sitZone = z
                }
            } else if let sp = sitPartner {
                sitZone = .beside(sp.name)
            } else if let tb = Placer.nearestTable(r, to: me0) {
                sitZone = .at(tb.name)
            } else if !arr.companionComes, let first = engagedCompanions.first {
                sitZone = .beside(first.name)
            } else {
                sitZone = .beside(me0.name)
            }
            let res = Placer.seatPerson(&r, me0.id, at: sitZone, near: sitPartner, preferTable: dining)
            playerSeat = res.seat
            playerTable = res.table
            if let tb = res.table {
                let spotStr = "sitting at " + Fovea.bare(tb.name)
                r.log.append("move: you → " + spotStr)
                a.spot = spotStr
                logs.append("you sit at " + Fovea.bare(tb.name))
            } else if let st = res.seat {
                let spotStr = "on " + Fovea.bare(st.name)
                r.log.append("move: you → " + spotStr)
                a.spot = spotStr
                logs.append("you sit " + spotStr)
            }
        case .standing:
            if let z = targetZone {
                let note = Placer.placePerson(&r, me0, zone: z, allowSit: false)
                r.log.append("move: you → " + z.text + (note.isEmpty ? "" : " (" + note + ")"))
                a.spot = "standing " + z.text
                logs.append("you stand and go " + z.text)
            } else if let sid = me0.on, let seat = r.thing(sid) {
                let note = Placer.placePerson(&r, me0, zone: .beside(seat.name), allowSit: false)
                r.log.append("move: you stand up beside " + Fovea.bare(seat.name) + (note.isEmpty ? "" : " (" + note + ")"))
                a.spot = "standing by " + Fovea.bare(seat.name)
                logs.append("you stand up")
            }
        case .stays:
            if arr.moves, let z = targetZone {
                let isSeatOrTable: Bool = {
                    switch z {
                    case .on: return true
                    case .at(let n):
                        if let obj = r.named(n), !obj.isPerson, Rules.surfaces.contains(obj.icon) { return true }
                        return false
                    default: return false
                    }
                }()
                if me0.on != nil && isSeatOrTable {
                    // Already seated and sliding/relocating to another seat or table.
                    let res = Placer.seatPerson(&r, me0.id, at: z, preferTable: dining)
                    playerSeat = res.seat
                    playerTable = res.table
                    let spotStr = res.table.map { "at " + Fovea.bare($0.name) } ?? res.seat.map { "on " + Fovea.bare($0.name) } ?? z.text
                    r.log.append("move: you → " + spotStr)
                    a.spot = spotStr
                    logs.append("you move " + spotStr)
                } else {
                    // Walking over to a person or landmark (standing up if previously seated).
                    let note = Placer.placePerson(&r, me0, zone: z, allowSit: false)
                    r.log.append("move: you → " + z.text + (note.isEmpty ? "" : " (" + note + ")"))
                    a.spot = (me0.on != nil ? "standing " : "") + z.text
                    logs.append("you go " + z.text)
                }
            }
        }

        // Move and/or seat companion(s) together with the player when `companion_comes` is yes.
        if arr.companionComes, let meNow = r.player {
            let sharedTable = playerTable ?? Placer.nearestTable(r, to: meNow)
            let compSits = (arr.companionPosture == .sitting) || (arr.companionPosture == .stays && meNow.on != nil)
            for comp in engagedCompanions {
                guard let compNow = r.thing(comp.id) else { continue }
                if compSits {
                    let compZone: Zone = sharedTable.map { .at($0.name) } ?? .beside(meNow.name)
                    let res = Placer.seatPerson(&r, compNow.id, at: compZone, near: meNow, preferTable: dining)
                    let whereDesc = res.table.map { "at " + Fovea.bare($0.name) } ?? res.seat.map { "on " + Fovea.bare($0.name) } ?? "beside you"
                    r.log.append("move: " + compNow.name + " → sitting " + whereDesc + " with you")
                    logs.append(compNow.name + " sits " + whereDesc + " with you")
                    if let wi = a.whereabouts.firstIndex(where: { $0.name.caseInsensitiveCompare(compNow.name) == .orderedSame }) {
                        a.whereabouts[wi].at = "sitting " + whereDesc
                    }
                    movedCompanions.insert(compNow.name)
                } else if arr.moves || arr.companionPosture == .standing {
                    let note = Placer.placePerson(&r, compNow, zone: .beside(meNow.name), allowSit: false)
                    r.log.append("move: " + compNow.name + " → beside you" + (note.isEmpty ? "" : " (" + note + ")"))
                    logs.append(compNow.name + " comes beside you")
                    if let wi = a.whereabouts.firstIndex(where: { $0.name.caseInsensitiveCompare(compNow.name) == .orderedSame }) {
                        a.whereabouts[wi].at = "beside you"
                    }
                    movedCompanions.insert(compNow.name)
                }
                Placer.turn(&r, compNow.id, toward: "you")
            }
        }

        let afterMeCheck = r.player
        let relocated = afterMeCheck.map { Cell(x: $0.x, y: $0.y) != beforeCell } ?? false

        // If you moved alone up to a booth/bar/spot right beside another NPC, engage them automatically—
        // EXCEPT when you explicitly turned to face your current partner (e.g. sitting in the captain's chair facing Tala).
        let effectiveTarget = !targetName.isEmpty ? targetName : (engagedCompanions.first?.name ?? "")
        let keepsTargetFacing: Bool = !effectiveTarget.isEmpty && !arr.facing.isEmpty && (
            arr.facing.caseInsensitiveCompare(effectiveTarget) == .orderedSame
            || Cards.first(arr.facing).caseInsensitiveCompare(Cards.first(effectiveTarget)) == .orderedSame
        )
        if engagedPerson == nil, !keepsTargetFacing, !arr.companionComes, relocated, let meNow = afterMeCheck {
            let approached = r.people
                .filter { $0.kind == .person }
                .filter { p in
                    let dNow = RoomGrid.distance(meNow, p)
                    let dWas = beforeDistByID[p.id] ?? 99
                    return dNow <= 2.9 && dNow < dWas - 0.4
                }
                .min { RoomGrid.distance(meNow, $0) < RoomGrid.distance(meNow, $1) }
            if let dest = approached,
               let k = a.whereabouts.firstIndex(where: { $0.here != false && $0.name.caseInsensitiveCompare(dest.name) == .orderedSame }) {
                for i in a.whereabouts.indices where a.whereabouts[i].here != false { a.whereabouts[i].engaged = (i == k) }
                engagedPerson = dest.name
            }
        }

        // Facing: honour explicit facing, else face the approached person / companion / target cleanly,
        // and turn the person you just walked up to so they face you too.
        if let meAfter = r.player {
            if !arr.facing.isEmpty {
                Placer.turn(&r, meAfter.id, toward: arr.facing)
            } else if let eng = engagedPerson {
                Placer.turn(&r, meAfter.id, toward: eng)
            } else if let comp = engagedCompanions.first {
                Placer.turn(&r, meAfter.id, toward: comp.name)
            } else if !targetName.isEmpty {
                Placer.turn(&r, meAfter.id, toward: targetName)
            }
            if let eng = engagedPerson, let dest = r.named(eng), dest.isPerson, RoomGrid.distance(meAfter, dest) <= 3.2 {
                Placer.turn(&r, dest.id, toward: "you")
            }
        }
        let afterMe = r.player
        let postureChanged = afterMe.map { (beforeSeat == nil) != ($0.on == nil) } ?? false
        let changed = relocated || postureChanged || !movedCompanions.isEmpty || playerSeat != nil
        a.room = r
        return (changed, relocated, postureChanged, logs.joined(separator: "; "), movedCompanions, engagedPerson)
    }

    /// Before the reply, on the map: rotates you toward whoever you engage (if not already handled by
    /// `planRoomArrangement`), and plans the facing person's reaction (stay or get up, where to,
    /// what is in reach), checked against the grid.
    private func planMoment(_ a: inout Adventure, input: String, to: String, pre: [String: String] = [:], arrangedByAI: Bool = false, arrangedCompanions: Set<String> = []) async -> (brief: [String], log: String) {
        guard var r = a.room, let me0 = r.player else { return ([], "") }
        var log: [String] = []
        let faced = Fovea.facing(a)
        let target = faced.first { $0.name.caseInsensitiveCompare(to) == .orderedSame } ?? faced.first
        // Whenever you engage someone in the room you aren't currently facing, rotate to face them
        // on the grid (unless you explicitly say you don't look at them), so they are in front of
        // you instead of stuck "behind you, heard not seen".
        let avoidsLooking = input.range(of: #"(?i)\b(without (looking|turning)|don't look|doesn't look|looking away|not looking|eyes away)\b"#, options: .regularExpression) != nil
        if !avoidsLooking, let w = target, let t = r.named(w.name), t.isPerson, !RoomGrid.faces(me0, t) {
            Placer.turn(&r, me0.id, toward: w.name)
            r.log.append("turn: you → toward " + w.name)
            log.append("you turn to " + w.name)
            placedByPlan = true
        }
        a.room = r
        // 2. The person you face: what they do, given where everyone is.
        guard let w = target, let p = r.named(w.name), p.isPerson else { return ([], log.joined(separator: "; ")) }
        let who = w.name
        focusThisTurn = who
        let first = Cards.first(who)
        let near: [Thing] = r.objects.filter { $0.icon != "rug" && RoomGrid.distance($0, p) < 2.2 }
            .sorted { RoomGrid.distance($0, p) < RoomGrid.distance($1, p) }
        let reach: [String] = Array(Array(Set(p.holding + near.map { Fovea.bare($0.name) })).sorted().prefix(8))
        let places: [String] = Zone.placementMenu(r, includePeople: true)
        // A short chain of questions, the way a person thinks before acting: what am I doing, what
        // did they just do, do I want to engage, do I need to move, do I need something, is it here.
        var ctx = "You think through one moment of an interactive story as " + who + ", before it is written, so it fits the room.\n"
        ctx += Fovea.roomView(a).joined(separator: "\n") + "\n"
        ctx += who.uppercased() + " NOW: " + (Fovea.gridSpot(a, who) ?? "in the room") + (w.doing.isEmpty ? "" : ", " + clip(w.doing, 80)) + ".\n"
        ctx += "WITHIN " + first.uppercased() + "'S REACH: " + (reach.isEmpty ? "nothing" : reach.joined(separator: "; ")) + "\n"
        ctx += "THE PLAYER JUST SAID: " + clip(input, 300) + "\n\nQUESTION: "
        var chain: [String] = []
        func ask(_ label: String, _ q: String, _ grammar: String, _ tokens: Int) async -> [String: Any] {
            guard !Task.isCancelled else { return [:] }
            stage = label
            let q0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: ctx + q, options: .init(maxTokens: tokens, temperature: 0.2, repetitionPenalty: 1.1, grammar: grammar))) ?? ""
            noteQ("plan", label, raw, since: q0)
            return JSONExtract.object(raw) ?? Self.salvageJSON(raw)
        }
        // 1-4 in one form (four short answers about one person and one moment, which this model
        // answers as well together as apart, in a third of the time): what did the player just
        // do, to them; would they rather avoid the player; do they truly need to get up; do they
        // need something in their hands.
        let pq = "Answer five short things about " + who + " in this moment.\n"
            + "did: in a few words, what did the player just do or ask, as " + who + " sees it?\n"
            + "avoids: would " + who + " rather avoid the player right now, ignoring them or turning away? Only someone upset with the player, busy with an emergency, or walking off from them says yes.\n"
            + "gets_up: does " + who + " truly need to get up and go somewhere else in the room? People answering someone who came up to them stay where they are and turn to them, so usually no.\n"
            + "needs: does " + who + " need to pick up or use something for this, like a pencil, a glass or a cloth? Name exactly what the player asked for (they order a whiskey: a bottle of whiskey and a glass), not something else already out. A few words, or empty.\n"
            + "answer_size: how much does what the player said deserve back from " + who + "? a few words (a greeting, a yes or no, a name); a sentence or two (a plain question); a short story (a question about their life, work, home, past or how something feels, like 'what is it like living in a lighthouse?': a few sentences with real, specific detail).\n"
            + "Output ONLY one JSON object:\n{\"did\":\"a few words\",\"avoids\":\"yes or no\",\"gets_up\":\"yes or no\",\"needs\":\"a few words, or empty\",\"answer_size\":\"a few words, a sentence or two, or a short story\"}\nThe form:"
        // The look form already answered these in the same call; the separate question is only
        // asked when it didn't (no usable reading).
        var pm: [String: Any] = [:]
        if pre["avoids"] != nil || pre["gets_up"] != nil || pre["needs"] != nil {
            for (k, v) in pre { pm[k] = v }
        } else {
            pm = await ask("What did you do, and what does " + first + " do?", pq, JSONGrammar.planForm(), 110)
        }
        func pv(_ k: String) -> String {
            let v = ((pm[k] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
            if ["empty", "none", "nothing", "n/a", "no"].contains(v.lowercased()) && k == "needs" { return "" }
            return Self.echoesPrompt(v) ? "" : v
        }
        let theyDid = pv("did")
        if !theyDid.isEmpty { chain.append("you: " + theyDid); didThisTurn = theyDid }
        // A slip on a yes or no leaves them engaging and staying put, as most people would.
        let avoids = pv("avoids").lowercased().hasPrefix("y")
        let engage = !avoids
        chain.append(engage ? "engages" : "would rather not engage")
        var moved: Zone? = nil
        // Never scatter a companion who just walked/sat with you or arrived with you.
        let alreadyArrangedCompanion = arrangedByAI && arrangedCompanions.contains(who)
        let getsUp = !arrivedThisTurn && !arrivedTogetherThisTurn && !alreadyArrangedCompanion && pv("gets_up").lowercased().hasPrefix("y")
        if getsUp {
            let m = await ask("Where does " + first + " go?", "Where does " + who + " go?\nPLACES: " + places.joined(separator: "; ") + "\nOutput ONLY one JSON object:\n{\"where\":\"one of PLACES\"}\nThe form:", JSONGrammar.one("where", from: places), 30)
            let said = (m["where"] as? String) ?? ""
            // The code checks the move against the map: a real place with room for them.
            if let z = Placer.resolveZone(said, in: r) {
                var test = r
                let note = Placer.placePerson(&test, p, zone: z, allowSit: false)
                if note.isEmpty, let after = test.named(who), RoomGrid.distance(after, p) >= 1 {
                    r = test
                    if let i = r.index(p.id) { r.things[i].pastMoves = [z.text] + Array(p.pastMoves.prefix(7)) }
                    r.log.append("plan: " + who + " gets up → " + z.text)
                    moved = z
                } else {
                    r.log.append("plan: " + who + " stays (no room " + z.text + ")")
                }
            }
        }
        chain.append(moved.map { "gets up → " + $0.text } ?? "stays put")
        if engage { Placer.turn(&r, p.id, toward: "you") }
        // 4. Do they need something in their hands? Skip on arrival turns (entering a new place is
        // not asking a companion to fetch an item from across the room).
        var reached = ""
        var missing = ""
        let need = pv("needs")
        if !arrivedThisTurn, !need.isEmpty, !["nothing", "none", "no"].contains(need.lowercased()) {
            // The model says whether something in reach is that very thing: a shared word isn't
            // enough ("amber liquid in a glass" is not the vodka the player asked for).
            if !reach.isEmpty {
                let opts = reach + ["none of these"]
                let m = await ask("Is " + clip(need, 30) + " within reach?", first + " wants " + need + ". Which of WITHIN REACH is that very thing, if any? Something merely like it (another drink, another tool) is none of these.\nCHOICES: " + opts.joined(separator: "; ") + "\nOutput ONLY one JSON object:\n{\"use\":\"one of CHOICES\"}\nThe form:", JSONGrammar.one("use", from: opts), 30)
                let use = (m["use"] as? String) ?? ""
                if reach.contains(use) { reached = use } else { missing = need }
            } else {
                missing = need
            }
            chain.append(reached.isEmpty ? need + ": not within reach" : "uses " + reached)
        }
        a.room = r
        plannedThisTurn[who] = moved == nil
        answerSizeThisTurn = engage ? pv("answer_size") : ""
        var brief: [String] = []
        if !engage {
            brief.append(who + " would rather keep to themselves right now.")
        }
        if let z = moved {
            brief.append(who + " gets up and goes " + z.text + ".")
        }
        if !reached.isEmpty {
            brief.append(who + " uses " + reached + ", which is within reach.")
        }
        if !missing.isEmpty {
            brief.append("The " + missing + " isn't within reach; if their work keeps it close by, they fetch it, otherwise they do without.")
        }
        log.append(who + ": " + chain.joined(separator: " · "))
        return (brief, log.joined(separator: "; "))
    }

    /// Updates the turn guide's snapshot with what was looked up before the reply.
    /// After a foveated turn: the rebuild questions about the player and the room that the moment
    /// didn't touch. A move, something taken or put down, or a yes from the gate keeps a question.
    private func foveaSkip(_ label: String, wanted: Set<String>, start: Adventure, playerSaid: String) -> Bool {
        let moved = (adventure?.location ?? start.location).caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
        // A turn spent with one person, staying put: only the space between you and them is looked
        // at again. Which place you are in, its background and the file's contradictions stay as they were.
        if !focusThisTurn.isEmpty, stayingThisTurn, !moved,
           ["Where are you now?", "What's the background like?", "Does anything contradict the file?"].contains(label) {
            return true
        }
        // Only talking to one person: nothing about the room, the others or the objects in it is
        // asked again. Just what passed between the two of you.
        if talkThisTurn, !moved, !walkedThisTurn,
           ["Where are you now?", "Who is with you?", "Who does the moment show?", "What is around?", "What's the background like?",
            "Does anything contradict the file?", "Did the weather or the air change?", "What is the room like now?",
            "Where are you in the room?", "How are you, physically?", "Is the goal closer?"].contains(label) {
            return true
        }
        switch label {
        case "What do you have?":
            return !wanted.contains("have") && putDownThisTurn.isEmpty && pickedThisTurn.isEmpty && gotBackThisTurn.isEmpty
        case "What is around?":
            return !wanted.contains("around") && !moved && !walkedThisTurn
        case "What's the background like?":
            let known = !(start.ambience[start.location.lowercased()] ?? "").isEmpty
            return known && !moved && !wanted.contains("sound")
        case "Where are you in the room?":
            if placedByPlan { return true }
            return !wanted.contains("spot") && !moved && !walkedThisTurn
        case "How are you, physically?":
            return !wanted.contains("body")
        default:
            return false
        }
    }

    private func recordFrame(looked: [String]) {
        guard var a = adventure else { return }
        Self.updateFrame(&a, looked: looked, asked: [], notes: catchUpNotes, steps: [])
        adventure = a
    }

    /// "my hotel room" as a place name: "Your hotel room".
    /// A person the story brings in who has no card yet gets one, and is placed in the scene.
    /// Returns the card's name, or nil when the name is no good or already someone's.
    /// Someone known only by what they are: "The police inspector" from "police inspector
    /// looking for a thief". Nil when there is nothing to go on.
    static func roleName(_ role: String) -> String? {
        let stop: Set<String> = ["looking", "who", "with", "from", "for", "that", "in", "at", "to", "and", "of", "searching", "asking", "wearing", "holding"]
        let head = role.lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
            .split(separator: " ").map(String.init).prefix { !stop.contains($0) }.prefix(3)
        return head.isEmpty ? nil : "The " + head.joined(separator: " ")
    }

    /// True when a person label from the model ("you", "you (the rifleman)", "the player", or the
    /// player's own name) refers to the player rather than an NPC.
    static func isPlayerReference(_ text: String, playerName: String) -> Bool {
        let l = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if l.isEmpty { return false }
        if ["you", "the player", "player", "yourself", "myself", "me"].contains(l) { return true }
        for pre in ["you ", "you(", "you,", "you-", "you—", "yourself ", "the player ", "the player(", "the player,", "player ", "player("] where l.hasPrefix(pre) {
            return true
        }
        let words = Continuity.wordSet(l)
        if !words.isDisjoint(with: ["you", "yourself", "player"]) { return true }
        let me1 = Cards.first(playerName).lowercased()
        if !me1.isEmpty, words.contains(me1) { return true }
        return false
    }

    /// Unpacks a list of sentences that a small model sometimes packs into a single comma- or
    /// period-separated string (e.g. `depths: ["I hope..., I wish..., nobody knows..."]`).
    static func unpackSentences(_ items: [String], max: Int) -> [String] {
        let cleaned = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard cleaned.count == 1, let only = cleaned.first, max > 1, only.count > 90 else {
            return Array(cleaned.prefix(max))
        }
        let bySentence = only.replacingOccurrences(of: #"([.!?])\s+(?=[A-Z"])"#, with: "$1\n", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count > 12 }
        if bySentence.count >= 2 { return Array(bySentence.prefix(max)) }
        let byClause = only.replacingOccurrences(of: #",\s+(?=(?:I|he|she|they|nobody|no one|everyone|[A-Z][a-z]{2,})\s+\w)"#, with: "\n", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,")) }.filter { $0.count > 12 }
        if byClause.count >= 2 { return Array(byClause.prefix(max)) }
        return [only]
    }

    private func addNewcomer(_ a: inout Adventure, name raw: String, role rawRole: String, about text: String, engaged: Bool) -> String? {
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        var name = raw.trimmingCharacters(in: trim)
        let role = rawRole.trimmingCharacters(in: trim)
        guard !Self.isPlayerReference(name, playerName: a.playerName),
              !Self.isPlayerReference(role, playerName: a.playerName) else { return nil }
        for art in ["the ", "a ", "an ", "her ", "his ", "their ", "your ", "my "] where name.lowercased().hasPrefix(art) && name.count > art.count + 2 {
            name = "The " + name.dropFirst(art.count)
            break
        }
        guard name.count > 2, name.count <= 40, !Self.echoesPrompt(name), a.cast.count < 18 else { return nil }
        let titles: Set<String> = ["mr", "mrs", "ms", "miss", "dr", "the", "sir", "madam"]
        let words = Continuity.wordSet(name).filter { !titles.contains($0) && $0.count > 2 }
        // Every word of the name is in the text ("a girl selling newspapers" grounds "the newspaper
        // seller": a shared stem of four letters is enough).
        let textWords = Continuity.wordSet(text)
        func grounded(_ w: String) -> Bool {
            textWords.contains(w) || textWords.contains { t in t.count >= 4 && w.count >= 4 && t.prefix(4) == w.prefix(4) }
        }
        guard !words.isEmpty, words.allSatisfy(grounded) else { return nil }
        // Not the player, and not someone who already has a card (by name or by role). Sharing one
        // word is not the same person: "the old man" is not "the old barber", "the young man" is
        // not "the young apprentice". Only a name wholly inside theirs is.
        if !words.isDisjoint(with: Continuity.wordSet(a.playerName)) { return nil }
        for c in a.cast {
            let theirs = Continuity.wordSet(c.name + " " + c.role).filter { !titles.contains($0) && $0.count > 2 }
            if words.isSubset(of: theirs) { return nil }
        }
        let line: String = PresenceFilter.sentences(text).first(where: { s in words.contains { s.lowercased().contains($0) } }) ?? ""
        var e = LoreEntry(name: name, kind: .person, desc: clip(line.trimmingCharacters(in: .whitespacesAndNewlines), 200), role: clip(role, 60), known: true)
        e.updatedTurn = a.playerTurns
        _ = addLore(&a, e)
        // Infer pronoun fact from the introducing sentence so VoiceCast immediately assigns a matching voice.
        let lowLine = line.lowercased()
        let looksFemale = lowLine.range(of: #"\b(she|her|hers|woman|wife|girl|lady|mother|daughter|waitress|hostess|madame)\b"#, options: .regularExpression) != nil
        let looksMale = lowLine.range(of: #"\b(he|him|his|man|husband|boy|gentleman|father|son|waiter|monsieur)\b"#, options: .regularExpression) != nil
        if looksFemale && !looksMale, !a.facts.contains(where: { $0.hasPrefix(name + " uses ") }) {
            a.facts.append("\(name) uses she/her.")
        } else if looksMale && !looksFemale, !a.facts.contains(where: { $0.hasPrefix(name + " uses ") }) {
            a.facts.append("\(name) uses he/him.")
        }
        let staffRoles: Set<String> = ["baker", "bartender", "waitress", "waiter", "cook", "chef", "barber", "clerk", "cashier", "shopkeeper", "proprietor", "owner", "barista", "librarian"]
        let isStaff = !Continuity.wordSet(name + " " + role).isDisjoint(with: staffRoles)
        if !a.whereabouts.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            let spotAt = (isStaff ? a.room?.objects.first(where: { Rules.staffed.contains($0.icon) }).map { "behind the " + Zone.short($0.name) } : nil)
                ?? (a.location.isEmpty ? (a.room?.name ?? "here") : a.location)
            a.whereabouts.append(Whereabout(name: name, at: spotAt, here: true, engaged: engaged))
        }
        // On the map too: staff go behind the counter when there is one; guests enter by the door.
        if var r = a.room, a.location.isEmpty || r.name.caseInsensitiveCompare(a.location) == .orderedSame, r.named(name) == nil {
            let p = Thing(kind: .person, name: name)
            let counter = isStaff ? r.objects.first(where: { Rules.staffed.contains($0.icon) }) : nil
            let zone: Zone = counter.map { .behind($0.name) } ?? (r.doors.isEmpty ? .anywhere : .doorCorner)
            let note = Placer.placePerson(&r, p, zone: zone)
            Placer.turn(&r, p.id, toward: "you")
            r.log.append("enter: " + name + " " + zone.text + (note.isEmpty ? "" : " (" + note + ")"))
            a.room = r
        }
        return name
    }

    /// Adds a local staff member or patron discovered by the AI during `redrawNewScene` into
    /// `a.lore`, `a.facts` (pronouns for VoiceCast), `a.whereabouts`, and the live room grid `r`.
    private func addScenePerson(_ a: inout Adventure, room r: inout Room, _ person: RedrawPerson, storyText: String) -> String? {
        let name = Self.properName(person.name)
        guard name.count > 2, name.count <= 44, !Self.echoesPrompt(name), a.cast.count < 18 else { return nil }
        guard !Self.isPlayerReference(name, playerName: a.playerName),
              !Self.isPlayerReference(person.role, playerName: a.playerName) else { return nil }
        let titles: Set<String> = ["mr", "mrs", "ms", "miss", "dr", "the", "sir", "madam", "a", "an"]
        let words = Continuity.wordSet(name).filter { !titles.contains($0) && $0.count > 2 }
        guard !words.isEmpty else { return nil }
        if !words.isDisjoint(with: Continuity.wordSet(a.playerName)) { return nil }
        for c in a.cast {
            if c.name.caseInsensitiveCompare(name) == .orderedSame { return nil }
            let theirs = Continuity.wordSet(c.name + " " + c.role).filter { !titles.contains($0) && $0.count > 2 }
            if words.isSubset(of: theirs) { return nil }
        }
        let matchingLine = PresenceFilter.sentences(storyText).first(where: { s in words.contains { s.lowercased().contains($0) } }) ?? ""
        let desc = !matchingLine.isEmpty
            ? clip(matchingLine.trimmingCharacters(in: .whitespacesAndNewlines), 200)
            : (person.doing.isEmpty ? person.role : person.role + ", " + person.doing)
        var e = LoreEntry(name: name, kind: .person, desc: desc, role: clip(person.role, 60), known: true)
        e.updatedTurn = a.playerTurns
        _ = addLore(&a, e)
        if !person.pronouns.isEmpty, !a.facts.contains(where: { $0.hasPrefix(name + " uses ") }) {
            a.facts.append("\(name) uses \(person.pronouns).")
        }
        let spotAt = (person.staff ? r.objects.first(where: { Rules.staffed.contains($0.icon) }).map { "behind the " + Zone.short($0.name) } : nil) ?? r.name
        if !a.whereabouts.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            a.whereabouts.append(Whereabout(name: name, at: spotAt, doing: person.doing, here: true, engaged: false))
        }
        if r.named(name) == nil {
            var p = Thing(kind: .person, name: name)
            p.doing = person.doing
            if !person.holding.isEmpty { p.holding = [person.holding] }
            let dining = RoomBuilder.diningTypes.contains(r.type)
            let counter = person.staff ? r.objects.first(where: { Rules.staffed.contains($0.icon) }) : nil
            let hintZone = person.whereHint.isEmpty ? nil : Placer.resolveZone(person.whereHint, in: r)
            let freeTable: Thing? = !person.staff ? (
                r.objects.first(where: { tb in
                    tb.on == nil && tb.icon == "table"
                        && !r.people.contains(where: { RoomGrid.distance($0, tb) <= 1.8 })
                }) ?? r.objects.first(where: { $0.on == nil && $0.icon == "table" })
            ) : nil
            let zone: Zone = counter.map { .behind($0.name) } ?? hintZone ?? freeTable.map { .at($0.name) } ?? .farCorner
            let note = Placer.placePerson(&r, p, zone: zone, allowSit: false)
            if person.sitting && !person.staff {
                let res = Placer.seatPerson(&r, p.id, at: zone, preferTable: dining)
                let whereDesc = res.table.map { "at " + Fovea.bare($0.name) } ?? zone.text
                r.log.append("enter: " + name + " sitting " + whereDesc + " (redraw)")
            } else {
                r.log.append("enter: " + name + " " + zone.text + (note.isEmpty ? "" : " (" + note + ")") + " (redraw)")
            }
            Placer.turn(&r, p.id, toward: "you")
        }
        return name
    }

    /// The storyteller sometimes invents a name for the person the player is with ("Sarah," she
    /// replies) instead of the one on their card. When the reply has that person give a name that
    /// belongs to nobody in the story, it is swapped for their real one, and the name counts as said.
    /// A card's new name, carried everywhere the old one was used.
    static func renameCard(_ a: inout Adventure, id: UUID, to name: String) {
        guard let i = a.lore.firstIndex(where: { $0.id == id }) else { return }
        let old = a.lore[i].name
        let oldKey = old.lowercased(), newKey = name.lowercased()
        if a.lore[i].role.isEmpty { a.lore[i].role = old.replacingOccurrences(of: "The ", with: "the ") }
        a.lore[i].name = name
        a.lore[i].known = true
        for j in a.whereabouts.indices where a.whereabouts[j].name.caseInsensitiveCompare(old) == .orderedSame { a.whereabouts[j].name = name }
        if let v = a.wants.removeValue(forKey: oldKey) { a.wants[newKey] = v }
        if let v = a.knows.removeValue(forKey: oldKey) { a.knows[newKey] = v }
        if let v = a.feelings.removeValue(forKey: oldKey) { a.feelings[newKey] = v }
        if let v = a.between.removeValue(forKey: oldKey) { a.between[newKey] = v }
        if let v = a.talkSummary.removeValue(forKey: oldKey) { a.talkSummary[newKey] = v }
        if let v = a.talkSummarised.removeValue(forKey: oldKey) { a.talkSummarised[newKey] = v }
        for j in a.transcript.indices where a.transcript[j].partner == oldKey { a.transcript[j].partner = newKey }
        if let v = a.opened.removeValue(forKey: oldKey) { a.opened[newKey] = v }
        if let v = a.openedAt.removeValue(forKey: oldKey) { a.openedAt[newKey] = v }
        a.facts = a.facts.map { $0.hasPrefix(old + " ") ? name + String($0.dropFirst(old.count)) : $0 }
    }

    /// Whether Apple's on-device language tagger reads this word in the reply as a person's name.
    static func isPersonalName(_ word: String, in text: String) -> Bool {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        var found = false
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName, text[range].split(separator: " ").contains(where: { $0 == word }) { found = true; return false }
            return true
        }
        return found
    }

    /// True when the player just arrived in a room with an unseen Story Pole and their message
    /// was purely a departure / travel remark from the previous room (including Smart Single-Box
    /// turns where `did` is walking/taking a lift and `said` is talking about heading over or
    /// "to see how Mensah is holding the core"), rather than giving the new room's specialist a
    /// direct in-room command or inspecting the local pole object.
    static func isDepartureOnlyOnArrival(
        arrivedNow: Bool,
        pole: CaseClue,
        input: String,
        parts: (did: String, said: String)?,
        inspectedObjects: [String],
        adventure a: Adventure
    ) -> Bool {
        guard arrivedNow, pole.stage == .unseen else { return false }
        let isPersonPole = pole.sourceKind == .person
        if !isPersonPole {
            return !pole.matchesObjectInspection(in: input, inspectedObjects: inspectedObjects)
        }
        let split = TurnRouter.splitTurn(input: input, parts: parts)
        if split.said.isEmpty { return true }
        let specialist = pole.sourceName
        guard !specialist.isEmpty,
              let specCard = a.cast.first(where: { $0.name.caseInsensitiveCompare(specialist) == .orderedSame }) else {
            return true
        }
        // Only treat spoken arrival lines as departure-only when the spoken text itself expresses
        // travelling/heading over from the previous room ("Let's head to Engineering, Commander",
        // "let's take the starboard deck lift down to Main Engineering to see how Mensah is holding the core").
        // Direct face-to-face arrival questions or commands with no travel cue ("How can we steady
        // the glider without lighting up the sky?", "Mensah, bring the core to full power now!")
        // must always evaluate against the local pole.
        let hasTravelCue = split.said.range(
            of: #"(?i)\b(let'?s\s+(?:go|head|take|walk|step|move)|head(?:ing)?\s+(?:down|up|over|back|into|to)|take\s+the\s+(?:\w+\s+){0,2}(?:lift|turbolift|stairs|corridor|door)|walk(?:ing)?\s+(?:down|over|to)|go\s+(?:down|over|back|to))\b"#,
            options: .regularExpression
        ) != nil
        guard hasTravelCue else { return false }
        if !Cards.mentions(specCard, in: split.said) {
            return true
        }
        // If they mentioned the specialist only in a third-person departure intent ("to see how
        // Mensah is holding the core", "go check on Nadia") rather than addressing them directly,
        // keep Stage A hooked so the specialist greets the player first.
        let first = NSRegularExpression.escapedPattern(for: Cards.first(specCard.name))
        let last = Cards.surname(specCard.name).isEmpty ? "" : NSRegularExpression.escapedPattern(for: Cards.surname(specCard.name))
        let whoPat = last.count >= 3 && last.caseInsensitiveCompare(first) != .orderedSame ? "(?:\(first)|\(last))" : first
        let thirdPersonDeparture = "(?i)\\b(?:see\\s+(?:how|what|if)?\\s*|check\\s+(?:in\\s+)?on\\s+|visit\\s+|find\\s+|meet\\s+|talk\\s+to\\s+|speak\\s+(?:with|to)\\s+)(?:(?:chief|commander|dr\\.?|doctor|lieutenant|lt\\.?|ensign|captain|sergeant|corporal)\\s+)?" + whoPat + "\\b"
        if split.said.range(of: thirdPersonDeparture, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    /// Validates a "made-up name" returned by `rebuild`'s `"Did anyone give their name?"` before
    /// replacing it in the transcript. Rejects articles/descriptions ("the woman" → first="the"),
    /// lowercase words, common non-names, role nouns, places/organizations, and non-noun words—
    /// preventing bugs like turning every `"the"` into `"Clara"` while reliably accepting real
    /// capitalized personal names like `"Thomas"` even if iOS NER returns `.otherWord` for a single word.
    static func validatedRebuildNameSwap(
        given: String,
        for person: LoreEntry,
        in reply: String,
        adventure: Adventure
    ) -> String? {
        let cleaned = given.trimmingCharacters(in: CharacterSet(charactersIn: " .\n\"'“”"))
        let first = cleaned.split(separator: " ").first.map(String.init) ?? ""
        guard first.count >= 3,
              first.range(of: #"^[A-Z][a-z]{2,}$"#, options: .regularExpression) != nil else { return nil }
        let low = first.lowercased()
        let notNames: Set<String> = [
            "the", "and", "for", "but", "not", "you", "your", "she", "her", "hers", "him", "his", "they", "them",
            "that", "this", "these", "those", "with", "from", "into", "over", "here", "there", "where", "when",
            "yes", "well", "sure", "hello", "fine", "okay", "good", "please", "thanks", "sorry", "maybe", "perhaps",
            "indeed", "always", "never", "soon", "tomorrow", "tonight", "listen", "look", "wait", "come", "stay",
            "nothing", "everything", "really", "right", "true", "exactly", "welcome", "cheers", "just", "tired",
            "glad", "happy", "afraid", "certain", "new", "old", "young", "going", "trying", "waiting", "working",
            "woman", "man", "lady", "girl", "boy", "person", "stranger", "friend", "guest", "customer", "regular",
            "sir", "madam", "miss", "mrs", "captain", "commander", "officer", "chief", "doctor", "ensign",
            "lieutenant", "sergeant", "corporal", "private", "sailor", "shipwright", "bartender", "bookseller",
            "host", "clerk", "guard", "pilot", "engineer", "nurse", "maid", "waiter", "waitress", "vendor", "seller"
        ]
        if notNames.contains(low) { return nil }
        let escaped = NSRegularExpression.escapedPattern(for: first)
        guard reply.range(of: "\\b" + escaped + "\\b", options: .regularExpression) != nil else {
            return nil
        }
        if Continuity.wordSet(adventure.playerName).contains(low)
            || adventure.lore.contains(where: { Continuity.wordSet($0.name).contains(low) }) {
            return nil
        }
        if person.byPlayer { return nil }
        // Fast accept when Apple's NER explicitly confirms a personal name.
        if isPersonalName(first, in: reply)
            || isPersonalName(first, in: "My name is \(first).")
            || isPersonalName(first, in: "Hello, \(first) Smith!") {
            return first
        }
        // Fallback when iOS NER returns `.otherWord` for standalone single-word names (e.g. "Thomas"):
        // reject explicit places/organizations and non-nouns, and require mid-sentence capitalization
        // so sentence-initial ordinary words ("Standing", "Morning") are never treated as names.
        let tagger = NLTagger(tagSchemes: [.nameType, .lexicalClass])
        tagger.string = reply
        tagger.setLanguage(.english, range: reply.startIndex..<reply.endIndex)
        var rejectedTag = false
        let disallowedLexical: Set<NLTag> = [
            .verb, .adverb, .adjective, .determiner, .pronoun, .preposition, .conjunction, .interjection, .particle, .number
        ]
        tagger.enumerateTags(in: reply.startIndex..<reply.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            if String(reply[range]) == first, (tag == .placeName || tag == .organizationName) {
                rejectedTag = true
                return false
            }
            return true
        }
        if rejectedTag { return nil }
        tagger.enumerateTags(in: reply.startIndex..<reply.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            if String(reply[range]) == first, let t = tag, disallowedLexical.contains(t) {
                rejectedTag = true
                return false
            }
            return true
        }
        if rejectedTag { return nil }
        let midSentencePat = #"(?:[a-z,;:]\s+)"# + escaped + #"\b"#
        guard reply.range(of: midSentencePat, options: .regularExpression) != nil else { return nil }
        return first
    }

    static func fixMadeUpName(_ a: inout Adventure, reply: String, namey: Bool, playerSaid: String = "") -> (reply: String, note: String, name: String)? {
        let me = Cards.first(a.playerName).lowercased()
        let facing: [LoreEntry] = a.whereabouts.filter { $0.here != false && $0.engaged == true && Cards.first($0.name).lowercased() != me }
            .compactMap { Cards.card(for: $0, in: a) }.filter { !$0.isPlayer && !$0.byPlayer }
        guard facing.count == 1, let c = facing.first else { return nil }
        var known: Set<String> = Continuity.wordSet(a.playerName)
        for e in a.lore { known.formUnion(Continuity.wordSet(e.name)) }
        let notNames: Set<String> = ["yes", "no", "well", "sure", "hello", "fine", "okay", "good", "please", "thanks", "sorry", "maybe", "perhaps",
                                     "indeed", "always", "never", "soon", "here", "there", "tomorrow", "tonight", "listen", "look", "wait", "come",
                                     "stay", "nothing", "everything", "really", "right", "true", "exactly", "welcome", "cheers", "not", "just",
                                     "tired", "glad", "happy", "afraid", "certain", "new", "from", "going", "trying", "waiting", "working"]
        var patterns: [String] = [#"(?:[Mm]y name is|[Mm]y name's|[Nn]ame's|[Cc]all me|[Tt]hey call me)\s+([A-Z][a-z]{2,})"#]
        if namey {
            patterns.append(#"["“]([A-Z][a-z]{2,})[,.!]?["”],?\s+(?:she|he|they)\s+(?:replies|says|answers|offers|tells|murmurs|whispers)"#)
            patterns.append(#"\bI(?:'m|’m| am)\s+([A-Z][a-z]{2,})[,.!"”]"#)
        }
        let ns = reply as NSString
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: reply, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { continue }
            let said = ns.substring(with: m.range(at: 1))
            let low = said.lowercased()
            if known.contains(low) || notNames.contains(low) { continue }
            // The player's own name, as they just gave it ("I introduced myself as Simon"), is theirs.
            if Continuity.wordSet(playerSaid).contains(low) { continue }
            // Only a word the language tagger reads as a person's name ("Now," he says is not one).
            if !Self.isPersonalName(said, in: reply) { continue }
            // Someone known only by a description ("The young man") who gives a name has told
            // the player who they are: the card takes the name.
            if c.name.hasPrefix("The ") {
                renameCard(&a, id: c.id, to: said)
                return (reply, c.name + " gave a name: " + said, said)
            }
            let real = Cards.first(c.name)
            let swap = "\\b" + NSRegularExpression.escapedPattern(for: said) + "\\b"
            let fixed = reply.replacingOccurrences(of: swap, with: real, options: .regularExpression)
            if let i = a.lore.firstIndex(where: { $0.id == c.id }) { a.lore[i].known = true }
            return (fixed, "the storyteller called " + c.name + " \"" + said + "\"; put right in code", c.name)
        }
        return nil
    }

    /// Whether a reply shows someone physically present (arriving, following, speaking, acting),
    /// rather than only being waited for, talked about, or heard remotely over comms.
    static func showsArriving(_ c: LoreEntry, in reply: String) -> Bool {
        let notHere = #"(?i)\b(wait(s|ing|ed)? for|until\b|elsewhere|not here|isn't here|aren't here|talk(s|ing|ed)? about|think(s|ing)? of|mention(s|ed)?|over (the )?(comms?|intercom|radio|speaker|channel)|through the (comms?|speaker|intercom)|on the (comms?|radio|intercom)|crackl(es|ing) (over|through)|static)\b"#
        for s in PresenceFilter.sentences(reply) where Cards.mentions(c, in: s) {
            if s.range(of: notHere, options: .regularExpression) != nil { continue }
            return true
        }
        return false
    }

    /// What someone knows about the player, as keyed slots: one line per kind of detail (your
    /// name, where you are from, your work…), the newest of each kind replacing the older one,
    /// each kept short, and at most five in all.
    static func keepKnown(_ known: [String]) -> [String] {
        func slot(_ s: String) -> String {
            let t = s.lowercased().replacingOccurrences(of: #"^you (said|told \w+) (that )?"#, with: "", options: .regularExpression)
            return t.split(separator: " ").prefix(3).joined(separator: " ")
        }
        var out: [String] = []
        for k in known.reversed() {
            let short = k.split(separator: " ").prefix(12).joined(separator: " ")
            guard !out.contains(where: { slot($0) == slot(short) }) else { continue }
            out.insert(short, at: 0)
        }
        let names = out.filter { $0.hasPrefix("your name is ") }.suffix(1)
        let rest = out.filter { !$0.hasPrefix("your name is ") }.suffix(5 - names.count)
        return Array(names) + Array(rest)
    }

    static func goesTo(_ place: String, in input: String) -> Bool {
        let skip: Set<String> = ["the", "a", "an", "of", "and", "at", "in", "on"]
        guard let last = place.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter({ !skip.contains($0) }).last,
              last.count >= 3, Continuity.names(place: place, in: input) else { return false }
        let going = #"(go|goes|going|went|head|heads|headed|heading|walk|walks|walked|return|returns|returned|step|steps|stepped|enter|enters|entered|come|comes|came|duck|ducks|ducked|run|ran|hurry|hurried|back)"#
        let pattern = "(?i)\\b" + going + "\\b(\\W+\\w+){0,5}?\\W+" + NSRegularExpression.escapedPattern(for: last) + "s?\\b"
        return input.range(of: pattern, options: .regularExpression) != nil
    }

    static func ownPlace(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .\"'"))
        for p in ["my ", "My "] where s.hasPrefix(p) { s = "your " + s.dropFirst(p.count) }
        return s.prefix(1).uppercased() + String(s.dropFirst())
    }

    /// Builds a place the player arrives in: one short call writes its description and a few
    /// things in it, true to the premise. Returns a short summary for the turn guide.
    private func buildPlace(_ a: inout Adventure, hint: String = "") async -> String {
        guard let i = a.lore.firstIndex(where: { $0.kind == .place && $0.name.caseInsensitiveCompare(a.location) == .orderedSame }) else { return "" }
        var prompt = "You build places for an audio story."
        let premise = Cards.premise(a)
        if !premise.isEmpty { prompt += "\n\nTHE STORY: " + clip(premise, 500) }
        if !a.storyTime.isEmpty { prompt += "\nTIME: " + a.storyTime }
        let ground = a.facts.prefix(8).filter { f in !a.cast.contains { Cards.mentions($0, in: f) } && !f.hasPrefix("You") }.prefix(2)
        if !ground.isEmpty { prompt += "\nTHE WORLD: " + ground.joined(separator: " ") }
        prompt += "\nTHE PLACE: " + a.location
        if !placeBeforeTurn.isEmpty, placeBeforeTurn.caseInsensitiveCompare(a.location) != .orderedSame {
            // The place just left is somewhere else: none of it is here.
            let left = (a.placeThings[placeBeforeTurn.lowercased()] ?? []).prefix(5).joined(separator: "; ")
            prompt += "\nNOT HERE: " + placeBeforeTurn + (left.isEmpty ? "" : " and its things (" + left + ")") + ". The player has left it; describe only " + a.location + "."
        }
        if !hint.isEmpty { prompt += "\nKNOWN ABOUT IT (keep to this): " + clip(hint, 400) }
        prompt += "\n\n" + Prompts.buildPlace
        let q0 = Date()
        let raw = (try? await llm.complete(system: nil, prompt: prompt,
                                           options: .init(maxTokens: 200, temperature: 0.6, repetitionPenalty: 1.1, grammar: JSONGrammar.place))) ?? ""
        noteQ("place", "Describe the place", raw, since: q0)
        let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
        let desc = ((m["desc"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let offered: [String] = ((m["things"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count > 3 && !Self.echoesPrompt($0) && !Self.brokenEntry($0) }
        guard desc.count > 20, !Self.echoesPrompt(desc) else { return "" }
        // A description of the place just left is not this place.
        if !placeBeforeTurn.isEmpty, placeBeforeTurn.caseInsensitiveCompare(a.location) != .orderedSame,
           Continuity.names(place: placeBeforeTurn, in: desc) { return "" }
        let leftThings = a.placeThings[placeBeforeTurn.lowercased()] ?? []
        let things = offered.filter { t in !leftThings.contains { Self.similar($0, t) } }
        a.lore[i].desc = clip(desc, 300)
        if !things.isEmpty {
            // Things the story already put here stay; the built ones join them.
            let had = a.placeThings[a.location.lowercased()] ?? []
            let merged = Array((had + things.filter { t in !had.contains { Self.similar($0, t) } }).prefix(8))
            a.placeThings[a.location.lowercased()] = merged
            a.things = merged
        }
        return a.location + (things.isEmpty ? "" : " (" + things.prefix(5).joined(separator: "; ") + ")")
    }

    /// The time a moment can take, as the rebuild's time question offers it, in story minutes.
    static let timeSteps: [(String, Int)] = [
        ("a moment", 1), ("a few minutes", 3), ("a quarter of an hour", 15), ("half an hour", 30),
        ("an hour", 60), ("a few hours", 180), ("overnight", 480),
    ]

    /// "15 min", "3 h".
    static func span(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : (minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min")
    }

    /// How many turns away from a place before coming back to it asks what changed meanwhile.
    static let catchUpTurns = 5

    /// Coming back to a place after a good while away: one short question catches it up (who of
    /// the people left there is still there, and what ordinary things changed). Returns the changes,
    /// for the briefing and the turn guide.
    private func catchUp(_ a: inout Adventure, turns gap: Int, minutes: Int = 0, then: Int? = nil) async -> [String] {
        let key = a.location.lowercased()
        // The time of day then and now: when it has changed, the place's old light and sounds go.
        var timeLine = ""
        var turned = ""
        if let c = a.clock, let then, minutes > 0 {
            let was: String = Continuity.parts[Continuity.part(of: then)]
            let now: String = Continuity.parts[Continuity.part(of: c)]
            timeLine = "; about " + Self.span(minutes) + " of the story's time. It was " + was + " then; it is " + now + " now (" + Continuity.clockText(c) + ")"
            if was != now || minutes >= 720 {
                a.ambience[key] = nil
                turned = "It was " + was + " when you were last here; it is " + now + " now, and the light and the crowd have changed with it."
            }
        }
        let left = a.whereabouts.filter { $0.here != false && Cards.first($0.name).lowercased() != Cards.first(a.playerName).lowercased() }.map(\.name)
        var prompt = "You keep an audio story's world consistent."
        let desc: String = Cards.placeCard(a)?.desc ?? ""
        prompt += "\n\nPLACE: " + a.location
        if !desc.isEmpty { prompt += ": " + clip(desc, 240) }
        let things = a.placeThings[key] ?? []
        if !things.isEmpty { prompt += "\nTHINGS HERE: " + things.prefix(6).joined(separator: "; ") }
        prompt += "\nPEOPLE LEFT HERE: " + (left.isEmpty ? "(nobody)" : left.joined(separator: "; "))
        prompt += "\nTIME AWAY: the player has been elsewhere for \(gap) turns of the story" + timeLine
        prompt += "\n\n" + Prompts.awayQuestion
        let q0 = Date()
        let raw = (try? await llm.complete(system: nil, prompt: prompt,
                                           options: .init(maxTokens: 120, temperature: 0.4, repetitionPenalty: 1.1, grammar: JSONGrammar.away(people: left)))) ?? ""
        noteQ("place", "While you were away", raw, since: q0)
        let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
        guard !m.isEmpty else { return turned.isEmpty ? [] : [turned] }
        let still = ((m["still_here"] as? [Any]) ?? []).compactMap { $0 as? String }
        var out: [String] = turned.isEmpty ? [] : [turned]
        for i in a.whereabouts.indices where left.contains(a.whereabouts[i].name) {
            if !still.contains(where: { $0.caseInsensitiveCompare(a.whereabouts[i].name) == .orderedSame }) {
                a.whereabouts[i].here = false
                a.whereabouts[i].engaged = false
                a.whereabouts[i].leftAt = nil
                a.whereabouts[i].at = "away from " + a.location
                a.whereabouts[i].doing = ""
                out.append(a.whereabouts[i].name + " has gone while you were away.")
            }
        }
        for c in ((m["changes"] as? [Any]) ?? []).compactMap({ ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }).prefix(2)
        where c.count > 6 && !Self.echoesPrompt(c) && !Self.brokenEntry(c) {
            out.append(clip(c, 140))
        }
        return out
    }

    /// Updates the turn guide's snapshot for the current turn (or starts it): the world as it
    /// stands, and what changed since the turn before.
    static func updateFrame(_ a: inout Adventure, looked: [String]? = nil, asked: [String]? = nil, notes: [String]? = nil, steps: [[String]]? = nil, pre: [String]? = nil) {
        let turn = a.playerTurns
        var f: WorldFrame
        if let last = a.frames.last, last.turn == turn { f = a.frames.removeLast() } else { f = WorldFrame(turn: turn) }
        let me = Cards.first(a.playerName).lowercased()
        let others = a.whereabouts.filter { let n = Cards.first($0.name).lowercased(); return !n.isEmpty && n != me && n != "you" }
        func line(_ w: Whereabout) -> String { w.doing.isEmpty ? w.name : w.name + ": " + Cards.clip(w.doing, 80) }
        f.time = a.storyTime
        f.place = a.location
        f.placeDesc = Cards.placeCard(a)?.desc ?? ""
        f.with = others.filter { $0.here != false && $0.engaged == true }.map(line)
        f.room = others.filter { $0.here != false && $0.engaged != true }.map(line)
        func gone(_ w: Whereabout) -> String {
            if let at = w.leftAt { return w.name + " (at " + at + ")" }
            return w.at.isEmpty ? w.name : w.name + " (" + Cards.clip(w.at, 40) + ")"
        }
        f.away = others.filter { $0.here == false }.map(gone)
        f.have = a.carrying
        f.around = Cards.props(a)
        f.spot = a.spot.isEmpty ? nil : a.spot
        f.sound = a.location.isEmpty ? nil : a.ambience[a.location.lowercased()]
        f.pending = a.pending.isEmpty ? nil : a.pending
        let feel: [String] = others.filter { $0.here != false }.compactMap { w in
            guard let c = Cards.card(for: w, in: a), let x = a.feelings[c.name.lowercased()] else { return nil }
            return c.name + ": " + x
        }
        f.feelings = feel.isEmpty ? nil : feel
        let inViewCards: [LoreEntry] = others.filter { $0.here != false }.compactMap { Cards.card(for: $0, in: a) }
        let want: [String] = inViewCards.compactMap { c in a.wants[c.name.lowercased()].map { c.name + ": " + $0 } }
        f.wants = want.isEmpty ? nil : want
        let know: [String] = inViewCards.compactMap { c in
            guard let k = a.knows[c.name.lowercased()], !k.isEmpty else { return nil }
            return c.name + ": " + k.joined(separator: "; ")
        }
        f.knows = know.isEmpty ? nil : know
        f.body = a.body.isEmpty ? nil : a.body
        f.goal = a.progress.isEmpty ? nil : a.progress
        if let looked { f.looked = looked }
        if let asked { f.asked = asked }
        if let steps { f.steps = steps }
        if let pre { f.pre = pre }
        if let notes { f.notes = notes }
        f.changed = frameDiff(a.frames.last, f) + f.notes
        a.frames.append(f)
        if a.frames.count > 300 { a.frames.removeFirst(a.frames.count - 300) }
    }

    /// What changed from one snapshot to the next, in plain lines.
    static func frameDiff(_ p: WorldFrame?, _ n: WorldFrame) -> [String] {
        guard let p else { return n.place.isEmpty ? ["The story begins."] : ["The story begins at " + n.place + "."] }
        var out: [String] = []
        if p.place.caseInsensitiveCompare(n.place) != .orderedSame {
            if n.place.isEmpty { out.append("Left " + p.place) }
            else if p.place.isEmpty { out.append("Arrived at " + n.place) }
            else { out.append("Moved: " + p.place + " → " + n.place) }
        }
        func names(_ l: [String]) -> [String] { l.map { $0.components(separatedBy: ":").first?.trimmingCharacters(in: .whitespaces) ?? $0 } }
        let before = names(p.with + p.room), after = names(n.with + n.room)
        for x in after where !before.contains(x) { out.append("Came into view: " + x) }
        for x in before where !after.contains(x) { out.append("Out of view: " + x) }
        let facing = names(n.with)
        if facing != names(p.with), !facing.isEmpty { out.append("Facing: " + facing.joined(separator: ", ")) }
        for x in n.have where !p.have.contains(x) { out.append("You have: " + x) }
        for x in p.have where !n.have.contains(x) { out.append("No longer have: " + x) }
        if p.place.caseInsensitiveCompare(n.place) == .orderedSame {
            let seen = n.around.filter { !p.around.contains($0) }
            if !seen.isEmpty { out.append("Noticed: " + seen.joined(separator: "; ")) }
        } else if !n.around.isEmpty {
            out.append("Here: " + n.around.prefix(5).joined(separator: "; "))
        }
        return out
    }

    /// What the world check after a reply changed, in plain lines for the World panel.
    static func worldChanges(from s: Adventure, to n: Adventure, refused: [String], named: [String]) -> [String] {
        var out: [String] = named.map { "Name learned: " + $0 }
        if !n.location.isEmpty, n.location != s.location { out.append("Place: " + n.location) }
        if !n.storyTime.isEmpty, n.storyTime != s.storyTime { out.append("Time: " + n.storyTime) }
        func state(_ w: Whereabout) -> String { w.here == false ? "elsewhere" : w.engaged == true ? "with you" : w.here == true ? "in the room" : "" }
        for w in n.whereabouts {
            let old = s.whereabouts.first { $0.name == w.name }
            if old == nil || old!.at != w.at || old!.doing != w.doing || state(old!) != state(w) {
                out.append(w.name + ": " + [state(w), Continuity.placed(w.at), w.doing].filter { !$0.isEmpty }.joined(separator: ", "))
            }
        }
        for f in n.facts where !s.facts.contains(f) { out.append("New fact: " + f) }
        let gained = n.carrying.filter { !s.carrying.contains($0) }, lost = s.carrying.filter { !n.carrying.contains($0) }
        if !gained.isEmpty { out.append("You now have: " + gained.joined(separator: "; ")) }
        if !lost.isEmpty { out.append("No longer with you: " + lost.joined(separator: "; ")) }
        for e in n.timeline where !s.timeline.contains(e) { out.append("Timeline: " + e) }
        let key = n.location.lowercased()
        let seen = (n.placeThings[key] ?? []).filter { !(s.placeThings[key] ?? []).contains($0) }
        if !seen.isEmpty { out.append("Seen here: " + seen.joined(separator: "; ")) }
        for r in refused.prefix(6) { out.append("Kept off, not in the story: " + r) }
        return out.isEmpty ? ["Nothing changed."] : out
    }

    /// The player says their own name in the story ("I'm Ada"): from now on it is theirs in this
    /// story, and the people they meet may use it.
    private func learnPlayerName(_ a: inout Adventure, input: String) -> Bool {
        guard a.nameless || a.playerName.isEmpty, let name = Continuity.selfIntroduction(input) else { return false }
        if a.playerName.caseInsensitiveCompare(name) != .orderedSame {
            a.playerName = name
            if let i = a.lore.firstIndex(where: \.isPlayer) { a.lore[i].name = name }
            namesThisTurn.append(name + " (you)")
        }
        return true
    }

    /// A name said in the story becomes known: when the player asks someone their name, asks
    /// about someone else's, or introduces themselves (resolved by AI `TurnRouter`). Returns what
    /// the storyteller must say, or "".
    /// In a `nameless` world, if the player explicitly asks character A about character B (e.g.
    /// "what is the town schoolteacher wearing and how do you know them?"), unlock B's canonical
    /// name before `Continuity.unnamed` scrubs `system`, preventing the model from hallucinating
    /// a made-up name like "Mrs. Eleanor Thorne" when A introduces B.
    @discardableResult
    static func revealAboutIfNameless(_ a: inout Adventure, about: String, to: String) -> String? {
        guard a.nameless, !about.isEmpty else { return nil }
        let leadTo = to.lowercased().split(separator: " ").first.map(String.init) ?? ""
        guard let idx = a.lore.firstIndex(where: {
            $0.kind == .person && !$0.isPlayer && !$0.known && !$0.byPlayer
                && $0.name.caseInsensitiveCompare(about) == .orderedSame
                && ($0.name.lowercased().split(separator: " ").first.map(String.init) ?? "") != leadTo
        }) else { return nil }
        a.lore[idx].known = true
        return a.lore[idx].name
    }

    private func revealName(_ a: inout Adventure, input: String, to: String, introduced: Bool, nameAsk: TurnRouter.NameAction.Kind = .none, about: String = "", inquiryAboutOther: Bool = false) -> String {
        guard a.nameless else { return "" }
        if inquiryAboutOther, let revealed = Self.revealAboutIfNameless(&a, about: about, to: to) {
            namesThisTurn.append(revealed)
        }
        let askKind: TurnRouter.NameAction.Kind = {
            if nameAsk != .none { return nameAsk }
            if introduced { return .selfIntro }
            if let fallback = Continuity.asksName(input) { return fallback == "other" ? .other : .partner }
            return .none
        }()
        guard askKind != .none else { return "" }
        let hidden = a.lore.indices.filter { a.lore[$0].kind == .person && !a.lore[$0].isPlayer && !a.lore[$0].known && !a.lore[$0].byPlayer }
        let heard = (introduced || askKind == .selfIntro) && !a.playerName.isEmpty && askKind != .partner && askKind != .other
        guard !hidden.isEmpty else { return heard ? "They heard your name and use it: \"" + a.playerName + ".\"" : "" }
        func lead(_ n: String) -> String { n.lowercased().split(separator: " ").first.map(String.init) ?? "" }
        var addressee = to
        if addressee.isEmpty { addressee = a.whereabouts.first { $0.engaged == true && $0.here != false }?.name ?? "" }
        var target: Int?
        var revealingOther = false
        if askKind == .partner || askKind == .selfIntro {
            target = hidden.first { lead(a.lore[$0].name) == lead(addressee) }
            if target == nil, addressee.isEmpty {
                let near = hidden.filter { i in a.whereabouts.contains { lead($0.name) == lead(a.lore[i].name) && $0.here != false } }
                if near.count == 1 { target = near[0] }
            }
        } else if askKind == .other {
            revealingOther = true
            let others = hidden.filter { lead(a.lore[$0].name) != lead(addressee) }
            if !about.isEmpty {
                target = others.first { a.lore[$0].name.caseInsensitiveCompare(about) == .orderedSame }
            }
            if target == nil, others.count == 1 {
                target = others[0]
            }
            if target == nil, let own = hidden.first(where: { lead(a.lore[$0].name) == lead(addressee) }) {
                target = own
                revealingOther = false
            }
        }
        guard let i = target else { return "" }
        a.lore[i].known = true
        let name = a.lore[i].name
        namesThisTurn.append(name)
        if heard { return name + " hears your name, " + a.playerName + ", says it back and gives theirs: \"" + name + ".\"" }
        if !revealingOther { return name + " tells you their name, plainly: \"" + name + ".\"" }
        return (addressee.isEmpty ? "You learn that" : addressee + " tells you that") + " the person you asked about is " + name + "."
    }

    /// Whether the plan's ANSWER line says a name the story hasn't said yet.
    static func answerNamesHidden(_ plan: String, _ a: Adventure) -> Bool {
        guard let line = plan.components(separatedBy: "\n").first(where: { $0.hasPrefix("ANSWER:") }) else { return false }
        for h in Continuity.hiddenNames(a) {
            let first = h.name.split(separator: " ").first.map(String.init) ?? h.name
            if line.contains(first) { return true }
        }
        return false
    }

    /// The plan with `answer` as its ANSWER line (kept ahead of any answer already there).
    static func withAnswer(_ plan: String, _ answer: String) -> String {
        var lines = plan.components(separatedBy: "\n")
        if let i = lines.firstIndex(where: { $0.hasPrefix("ANSWER:") }) {
            let old = lines[i].dropFirst(7).trimmingCharacters(in: .whitespaces)
            lines[i] = "ANSWER: " + answer + (old.isEmpty || old == "none" ? "" : " " + old)
        } else {
            lines.insert("ANSWER: " + answer, at: min(1, lines.count))
        }
        return lines.joined(separator: "\n")
    }

    /// A cautious token count (about 3.5 bytes a token), for planning a prompt before it is tokenised.
    /// LLMService checks the real count and trims if this ever guesses low.
    /// The quoted lines in a reply, in order ("..." and “...”).
    static func quotes(in s: String) -> [String] {
        var out: [String] = []
        let pattern = #"[\"“]([^\"“”]{3,240})[\"”]"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            if let r = Range(m.range(at: 1), in: s) { out.append(String(s[r]).trimmingCharacters(in: .whitespaces)) }
        }
        return out
    }

    static func tokens(_ s: String) -> Int { Int(Double(s.utf8.count) / LLMService.bytesPerToken) + 1 }

    /// True when `s` ends on finished sentence punctuation (`.`, `!`, `?`, `…`), optionally
    /// followed by closing quotes/parens. Rejects mid-word cutoffs like `"…contemplation of the ship'"`
    /// where a trailing apostrophe or quote is NOT preceded by sentence-ending punctuation.
    static func endsOnCompleteSentence(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        let closers: Set<Character> = ["\"", "”", "'", "’", ")", "*"]
        var idx = t.index(before: t.endIndex)
        while closers.contains(t[idx]) {
            if idx == t.startIndex { return false }
            idx = t.index(before: idx)
        }
        return ".!?…".contains(t[idx])
    }

    /// Strips things small models sometimes add: headings, "GM:" prefixes, trailing option lists.
    /// A reply that ran out of room mid-sentence ("And you certainly aren't supposed", "the ship'")
    /// ends at its last full sentence instead, when that keeps most of it.
    static func endAtSentence(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !endsOnCompleteSentence(t) else { return t }
        guard let r = t.range(of: #"[.!?…]["”’']?(?=\s)"#, options: [.regularExpression, .backwards]) else { return t }
        let kept = String(t[..<r.upperBound])
        return kept.count >= t.count / 2 ? kept : t
    }

    static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: #"(?m)^\s*(#+ .*|\*\*?(Game Master|GM|Narrator)\*?\*?:?\s*)$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^(Game Master|GM|Narrator):\s*"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[GAME MASTER BRIEFING[\s\S]*?END OF BRIEFING\]"#, with: "", options: .regularExpression)
        // Strip inline markdown emphasis (*clink*, **softly**, *'Operation Silent Glide...'*) so audio prose never shows raw asterisks.
        t = t.replacingOccurrences(of: #"\*\*([^*\n]{1,400})\*\*"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*([^*\n]{1,400})\*"#, with: "$1", options: .regularExpression)
        // Strip stray CJK ideograph token leaks from bilingual small models (e.g. "gravity井 tentacles").
        t = String(String.UnicodeScalarView(t.unicodeScalars.filter {
            !((0x3400...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value))
        }))
        t = t.replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        // If generation ever hits maxTokens mid-sentence (including mid-possessive like "the ship'"),
        // trim back cleanly to the last finished sentence so audio narration never cuts off mid-word.
        if t.count > 80, !endsOnCompleteSentence(t),
           let end = t.lastIndex(where: { ".!?…".contains($0) }) {
            let cut = t.index(after: end)
            var prefix = String(t[..<cut])
            if cut < t.endIndex, "\"”".contains(t[cut]) {
                prefix.append(t[cut])
            }
            if prefix.count * 2 >= t.count {
                t = prefix
            }
        }
        return VoiceCast.repairQuotes(t)
    }

    /// The player asks something ("I ask how I got here", "what happened to my ship?").
    /// Small models tend to answer a question with atmosphere or a riddle, so a question gets a
    /// direct instruction to answer it, placed right before the player's words where it is hardest to miss.
    static func asks(_ input: String) -> Bool {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.contains("?") { return true }
        // Also a question in the middle of a message without a question mark (dictation drops them):
        // "I'm freaked out. What happened to my crew".
        let pattern = #"(?i)^(i\s+|we\s+)?(ask|asks|asking|question|wonder|inquire)\b|^(how|what|why|who|whom|whose|where|when|which)\b|\b(tell me|explain)\b|\b(how|what|why|who|where|when|which)\s+(happened|happens|is|are|was|were|did|do|does|can|could|should|will|would|has|have)\b|\b(wanna|want to|would like to|like to|dying to) know\b|\b(do|did|are|were|can|could|would|will|have) (you|she|he|they)\b"#
        return t.range(of: pattern, options: .regularExpression) != nil
    }

    /// "What are you stitching?" with no name: the one person here the last reply showed doing
    /// that is who is meant, even when the player was facing someone else.
    /// The people as the player wrote them in the set-up and the premise ("the old keeper and his
    /// grown daughter"), for the questions that build their cards: the cards keep to it.
    static func castAsWritten(_ a: Adventure) -> String {
        let who = [a.setup.describe, a.setup.allies].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
        return who.isEmpty ? "" : "\nWHO THEY ARE (as the player wrote it): " + String(who.prefix(500))
    }

    // MARK: What the reply must say

    /// Words that mark a sentence as the answer the player asked for, so the copy check keeps it:
    /// their own name, when Inquiry Mode fetched player info.
    private func answerWords(_ a: Adventure, input: String) -> [String] {
        let first = Cards.first(a.playerName)
        guard first.count > 1, inquiryAskedPlayerInfo else { return [] }
        return [first]
    }

    /// What the player last told happening, in their own words ("A dog barks somewhere outside."),
    /// when this turn is them speaking about it.
    static func lastToldHappening(_ a: Adventure, input: String) -> String? {
        guard input.hasPrefix("I say:"),
              let prev = a.transcript.last(where: { $0.role != .gm && $0.text != input })?.text else { return nil }
        let act = prev.components(separatedBy: "I say:").first?.replacingOccurrences(of: " Then", with: "").trimmingCharacters(in: .whitespaces) ?? ""
        return act.count >= 8 && !act.hasPrefix("I ") ? act : nil
    }

    /// The first plain noun of a sentence ("dog" in "A dog barks somewhere outside"), lowercased.
    static func headNoun(_ text: String) -> String? {
        let skip: Set<String> = ["moment", "somewhere", "time", "way", "someone", "somebody", "something", "while", "bit", "second", "minute", "night", "nothing", "everyone"]
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var found: String? = nil
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            let w = text[range].lowercased()
            if tag == .noun, w.count >= 3, !skip.contains(w) { found = w; return false }
            return true
        }
        return found
    }

    /// What the reply had to say and left out, as short lines code adds at its end: everyone here
    /// when the player asked who is here, the name of the person they asked about (from AI router),
    /// and a glance toward someone inquired about if left unnamed.
    private func mustSay(_ a: Adventure, reply: String, input: String, to: String) -> [String] {
        var out: [String] = []
        let low = reply.lowercased()
        let words = Continuity.wordSet(low)
        let me = Cards.first(a.playerName).lowercased()
        func knownName(_ c: LoreEntry) -> Bool { !a.nameless || c.known || c.byPlayer }
        func label(_ c: LoreEntry) -> String {
            knownName(c) ? c.name : Continuity.roleLabel(c.role.isEmpty ? c.name : c.role)
        }
        let speaker: String = a.cast.first { $0.name.caseInsensitiveCompare(to) == .orderedSame }.map { c in
            knownName(c) ? Cards.first(c.name) : Continuity.roleLabel(c.role.isEmpty ? c.name : c.role)
        } ?? ""
        func says(_ quote: String) -> String {
            speaker.isEmpty ? "\"" + quote + ".\"" : "\"" + quote + ",\" " + speaker + " says."
        }
        // Everyone here, when the player asked about the room.
        if roomAskedThisTurn {
            var missing: [String] = []
            for w in a.whereabouts where w.here != false && w.engaged != true {
                guard let c = Cards.card(for: w, in: a), !c.isPlayer, Cards.first(c.name).lowercased() != me,
                      c.name.caseInsensitiveCompare(to) != .orderedSame, a.room.map({ $0.named(c.name) != nil }) ?? true else { continue }
                if Cards.mentions(c, in: reply) || !Cards.keywords(c.role + " " + c.desc).isDisjoint(with: words) { continue }
                let doing = w.doing.trimmingCharacters(in: CharacterSet(charactersIn: " .\n")).lowercased()
                missing.append(label(c) + (doing.isEmpty || doing.count > 60 ? "" : ", " + doing))
            }
            if !missing.isEmpty {
                let list = missing.count == 1 ? missing[0] : missing.dropLast().joined(separator: "; ") + "; and " + missing[missing.count - 1]
                out.append("Also here: " + list + ".")
            }
        }
        // The person the player asked about (resolved by AI TurnRouter / Inquiry).
        let aboutName = !(routedThisTurn?.about ?? "").isEmpty ? (routedThisTurn?.about ?? "") : (inquiryAskedAboutOthers.first ?? "")
        if !aboutName.isEmpty, let c = a.cast.first(where: { $0.name.caseInsensitiveCompare(aboutName) == .orderedSame }), !Cards.mentions(c, in: reply) {
            if nameAskThisTurn == .other, knownName(c) {
                out.append(says("That's " + Cards.first(c.name)))
            } else if !roomAskedThisTurn {
                let who = Zone.the(label(c))
                let here = a.whereabouts.contains { $0.here != false && Cards.card(for: $0, in: a)?.id == c.id }
                let by = speaker.isEmpty ? "" : speaker.prefix(1).uppercased() + speaker.dropFirst()
                if !by.isEmpty {
                    out.append(here ? by + " glances toward " + who + "." : by + " thinks of " + who + " a moment.")
                }
            }
        }
        return out
    }

    /// What the player says aloud (the quoted parts), and what they tell outside the quotes.
    static func speechAndNarration(_ input: String) -> (speech: String, narration: String) {
        let quote = #""[^"]*"|“[^”]*”"#
        guard let re = try? NSRegularExpression(pattern: quote) else { return ("", input) }
        let ns = input as NSString
        let spans = re.matches(in: input, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        let speech = spans.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” ")) }.joined(separator: " ")
        let narration = input.replacingOccurrences(of: quote, with: " ", options: .regularExpression)
        return (speech, narration)
    }


    /// A place name as the story already knows it: "inside the barber shop" or "back into the
    /// great room" is The Barber Shop or The Great Room when those exist. (Nov 27: a door read
    /// "inside the barber shop" built a second room beside the one the player had left.)
    static func knownPlace(_ raw: String, in a: Adventure) -> String {
        var s = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .\"'"))
        var cut = true
        while cut {
            cut = false
            for p in ["back inside ", "back into ", "back in ", "back to ", "inside of ", "inside ", "into ", "in ", "the ", "a ", "an "] where s.hasPrefix(p) {
                s = String(s.dropFirst(p.count)); cut = true
            }
        }
        guard !s.isEmpty else { return raw }
        let names = a.rooms.map(\.name) + a.lore.filter { $0.kind == .place }.map(\.name) + a.places
        return names.first { Zone.short($0) == s } ?? raw
    }


    /// Puts someone who had gone out back in the room with the player: here again, and on the map
    /// by the door, facing the player.
    private func bringBack(_ a: inout Adventure, _ who: String) {
        if !a.location.isEmpty {
            CastMap.arrive(&a, name: who, in: a.location, engaged: false, clearErrand: true)
            if var r = a.room, let t = r.named(who) {
                Placer.turn(&r, t.id, toward: "you")
                a.room = r
            }
            return
        }
        if let i = a.whereabouts.firstIndex(where: { (Cards.card(for: $0, in: a)?.name ?? $0.name).caseInsensitiveCompare(who) == .orderedSame }) {
            a.whereabouts[i].here = true
            a.whereabouts[i].leftAt = nil
            a.whereabouts[i].heading = ""
            a.whereabouts[i].errand = nil
        }
    }

    static func addressedByDeed(_ a: Adventure, input: String) -> String? {
        let said = Continuity.wordSet(input)
        let namesSomeone = a.cast.contains { c in
            said.contains(Cards.first(c.name).lowercased()) || Continuity.wordSet(c.role).contains(where: { $0.count > 3 && said.contains($0) })
        }
        guard !namesSomeone, let lastGM = a.transcript.last(where: { $0.role == .gm })?.text else { return nil }
        let common: Set<String> = [
            "about", "there", "their", "would", "could", "should", "where", "which", "while", "these", "those",
            "thing", "things", "something", "doing", "think", "right", "today", "tonight", "again", "other",
            "still", "never", "always", "really", "maybe", "going", "being", "after", "before", "since",
            "every", "little", "first", "around", "behind", "under", "place", "story", "sorry", "thank",
            "thanks", "please", "hello", "might", "better", "leave", "leaving", "staying", "waiting", "nothing",
            "alone", "outside", "inside", "years", "night", "morning", "someone", "anyone", "nobody"
        ]
        func stems(_ t: String) -> Set<String> {
            Set(t.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
                .filter { $0.count >= 5 && !common.contains($0) }.map { String($0.prefix(5)) })
        }
        let asked = stems(input)
        guard !asked.isEmpty else { return nil }
        var fits: [String] = []
        for c in a.cast where a.whereabouts.contains(where: { $0.name == c.name && $0.here != false }) {
            let tags: [String] = [Cards.first(c.name).lowercased()] + Continuity.wordSet(c.role).filter { $0.count > 3 }
            let about = PresenceFilter.sentences(lastGM).filter { sen in
                let w = Continuity.wordSet(sen)
                return tags.contains(where: { w.contains($0) })
            }.joined(separator: " ")
            if !asked.isDisjoint(with: stems(about)) { fits.append(c.name) }
        }
        return fits.count == 1 ? fits[0] : nil
    }

    /// An answer that names a year after the story's own (a watch that stopped "in 1954" in a 1925
    /// story) doesn't belong to it.
    static func outOfTime(_ s: String, _ a: Adventure) -> Bool {
        func years(_ t: String) -> [Int] {
            guard let re = try? NSRegularExpression(pattern: #"\b(1[0-9]{3}|20[0-9]{2})\b"#) else { return [] }
            return re.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { Range($0.range, in: t).flatMap { Int(t[$0]) } }
        }
        guard let now = years(a.bible).first else { return false }
        return years(s).contains { $0 > now }
    }

    /// Words for people, who are walked with or brought along, never carried ("take the bartender").
    static let personWords: Set<String> = ["bartender", "barkeep", "man", "woman", "men", "women", "lady", "gentleman", "girl", "boy", "guy", "kid", "child", "regular", "stranger", "friend", "waiter", "waitress", "owner", "guard", "officer", "doctor", "captain", "driver", "people", "person", "everyone", "everybody"]

    /// The player writes prose rather than commands.
    static func narrates(_ input: String) -> Bool {
        // Long, story-like prose; ordinary speech ("My name is Simon. Can I get you a drink?") is not narration.
        input.split(separator: " ").count > 60 && input.filter({ $0 == "." }).count >= 3 && !input.contains("?")
    }

    // MARK: The clock (play by the clock, not by turns)

    func secsLeft(_ a: Adventure, live: Bool = true) -> Double {
        let played = a.elapsed + (live ? a.lastSendAt.map { min(Self.maxGap, Date().timeIntervalSince($0)) } ?? 0 : 0)
        return max(0, Double(a.minutes) * 60 - played)
    }

    private func turnSecs(_ a: Adventure) -> Double {
        let t = a.turnTimes.suffix(6)
        guard t.count >= 2 else { return Self.secPerTurn }
        let med = t.sorted()[t.count / 2]
        let pad = Double(max(0, 3 - t.count))
        return max(30, min(Self.maxGap, (med + Self.secPerTurn * pad) / (1 + pad)))
    }

    /// Moves the play clock on and works out how many replies are left. Returns the seconds of play
    /// this turn added.
    @discardableResult
    private func clockTick(_ a: inout Adventure, hidden: Bool, paused: Double = 0) -> Double {
        let now = Date()
        var played = 0.0
        if !hidden, let last = a.lastSendAt {
            let dt = min(Self.maxGap, max(0, now.timeIntervalSince(last) - max(0, paused)))
            a.elapsed += dt
            a.turnTimes = Array((a.turnTimes + [dt.rounded()]).suffix(12))
            played = dt
        }
        a.lastSendAt = now
        var left = Int((secsLeft(a, live: false) / turnSecs(a) + 0.35).rounded(.down))
        if hidden && left == 0 { left = 1 }
        a.left = max(0, left)
        return played
    }

    // MARK: Prompts

    /// The rules and the story bible. `tight` (0 to `tightest`) squeezes the parts that grow over a
    /// long story, so the whole prompt fits the context: first the showrunner's notes and the story so
    /// far, then the bible itself (its start, which holds the premise and the people, is kept).
    private func systemPrompt(_ a: Adventure, tight: Int = 0) -> String {
        let bibleChars = [1600, 1300, 1000, 800][min(tight, 3)]
        let notesChars = [1200, 600, 350, 200][min(tight, 3)]
        let chapterCount = [6, 4, 3, 2][min(tight, 3)]
        let chapterChars = [600, 300, 220, 180][min(tight, 3)]
        var s = Prompts.gmRules
        if a.isShort { s += "\n\n" + Prompts.shortRules }
        s += "\n\n" + Prompts.castRules(minutes: a.minutes, names: a.cast.filter { !a.nameless || $0.known || $0.byPlayer }.map(\.name))
        if a.nameless { s += "\n" + Prompts.namelessRule }
        if !a.playerName.isEmpty, !a.nameless || nameTold(a) {
            s += "\n\nTHE PLAYER CHARACTER is \(a.playerName), and that is \"you\". The name appears only in other characters' dialogue."
        }
        s += "\n\n" + Prompts.feelingRules(a.setup.feeling)
        s += "\n\n" + Prompts.modeRules(simulator: a.setup.simulator)
        let age = PlayerDetails.saved.age
        if age > 0 { s += "\n\n" + Prompts.ageRules(age) }
        let limits = limitsText(a)
        if !limits.isEmpty { s += "\n\n## SET-UP LIMITS (the player chose these; never break them)\n" + limits }
        s += "\n\n" + Prompts.hardLimits
        s += "\n\n## STORY BIBLE\n" + clip(a.bible, bibleChars)
        let pinned = a.lore.filter(\.byPlayer)
        if !pinned.isEmpty {
            s += "\n\n## FACTS THE PLAYER SET (always true; they win over anything said before)\n"
                + pinned.map { "- \($0.name) (\($0.label.lowercased())): " + clip($0.desc, tight >= 3 ? 160 : 600) }.joined(separator: "\n")
        }
        if !a.chapters.isEmpty { s += "\n\n## STORY SO FAR\n" + a.chapters.suffix(chapterCount).map { "- " + clip($0, chapterChars) }.joined(separator: "\n") }
        if a.setup.simulator, !a.secrets.isEmpty {
            s += "\n\n## BACKSTORIES (private: a person shares theirs only when the player asks about their life, a little at a time, in their own words; never volunteered)\n" + clip(a.secrets.map { "- " + $0 }.joined(separator: "\n"), notesChars)
        } else if let notes = a.notes, !notes.text.isEmpty {
            s += "\n\n## PRIVATE GM NOTES (do not blurt these out; seed clues. If the player asks directly, characters still answer what they honestly know)\n" + clip(notes.text, notesChars)
        } else if !a.secrets.isEmpty {
            s += "\n\n## PRIVATE NOTES (do not blurt these out; seed clues. If the player asks directly, characters still answer what they honestly know)\n" + clip(a.secrets.map { "- " + $0 }.joined(separator: "\n"), notesChars)
        }
        s += "\n\n## HOW EACH TURN ARRIVES\nThe latest message starts with a private briefing (notes, then the SCENE CARD), then the player's action. Follow it, never mention it, and reply to the action."
        return s
    }

    private func hiddenPeople(_ a: Adventure) -> [LoreEntry] {
        let told = a.transcript.filter { $0.role == .gm }.map(\.text).joined(separator: " ")
        return a.cast.filter { c in
            guard !c.known else { return false }
            let first = c.name.split(separator: " ").first.map(String.init) ?? c.name
            return !(told.contains(c.name) || (first.count > 2 && told.contains(first)))
        }
    }

    /// Which pronouns a text uses for a person: the he/she words right after each mention of their
    /// first name, up to the next person's name. Nil when the text is unclear.
    static func pronouns(in text: String, for name: String, others: [String]) -> String? {
        let (he, she) = Continuity.pronounCounts(in: text, for: name, others: others)
        if he >= 2 && he >= she * 3 { return "he/him" }
        if she >= 2 && she >= he * 3 { return "she/her" }
        return nil
    }

    /// Makes each person's pronouns match how the story itself refers to them: the architect sometimes
    /// writes one gender in the character list and another in the bible. The first text with a clear
    /// answer wins, and the fact and the character card are corrected to match.
    private func checkPronouns(_ a: inout Adventure, texts: [String]) {
        let firsts = a.cast.map { Cards.first($0.name) }
        for person in a.cast where !person.byPlayer {
            let prefix = person.name + " uses "
            // Never let a small model's opening-turn pronoun slip overwrite an established pronoun fact.
            if a.facts.contains(where: { $0.hasPrefix(prefix) }) { continue }
            let fromCard = PrebuiltWorlds.inferPronouns(ownTexts: [
                person.habit, person.wants, person.privateLife, person.looks, person.wears, person.voice, person.desc
            ])
            guard let found = fromCard ?? texts.lazy.compactMap({ Self.pronouns(in: $0, for: person.name, others: firsts) }).first else { continue }
            a.facts.insert(prefix + found + ".", at: 0)
            if let k = a.lore.firstIndex(where: { $0.id == person.id }) { a.lore[k].desc = Self.swapPronouns(a.lore[k].desc, to: found) }
        }
    }

    /// Rewrites he/she words in a short description to the given pronouns.
    static func swapPronouns(_ s: String, to p: String) -> String {
        let male = p.hasPrefix("he")
        let map: [String: String] = male
            ? ["she": "he", "herself": "himself", "hers": "his", "her": "her"]
            : ["he": "she", "him": "her", "his": "her", "himself": "herself"]
        var out = s
        for (from, to) in map where from != to {
            for (f, t) in [(from, to), (from.prefix(1).uppercased() + from.dropFirst(), to.prefix(1).uppercased() + to.dropFirst())] {
                out = out.replacingOccurrences(of: "\\b" + f + "\\b", with: t, options: .regularExpression)
            }
        }
        // "her" is either "his" or "him": before a word it is possessive.
        if male {
            out = out.replacingOccurrences(of: "\\b([Hh])er(\\s+[a-z])", with: "$1is$2", options: .regularExpression)
            out = out.replacingOccurrences(of: "\\b([Hh])er\\b", with: "$1im", options: .regularExpression)
        }
        return out
    }

    /// True when a model copied the review instructions' own description text back as content.
    static func echoesPrompt(_ s: String) -> Bool {
        let probe = s.lowercased().trimmingCharacters(in: .whitespaces).prefix(32)
        guard probe.count >= 14 else { return false }
        return Prompts.review.lowercased().contains(probe) || Prompts.groundedInstructions.contains { $0.lowercased().contains(probe) } || Prompts.reviewKeyHelp.values.contains { $0.lowercased().contains(probe) }
    }

    /// Two lines that say nearly the same thing (most of their words shared).
    /// An entry the model wrote with the JSON around it spilled in ("things':['a long mahogany
    /// bar', 'cr") or that ran into stray characters from another script.
    static func brokenEntry(_ v: String) -> Bool {
        v.contains { "[]{}\"".contains($0) } || v.contains("':") || v.contains("',")
            || v.unicodeScalars.contains { $0.value >= 0x2E80 && $0.value < 0xFE00 }
    }

    /// Two facts that open the same way ("Dolores Vega is twenty-eight ...") say the same thing;
    /// the newer one replaces the older.
    static func sameOpening(_ a: String, _ b: String) -> Bool {
        func lead(_ s: String) -> [Substring] { Array(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }).prefix(4)) }
        let x = lead(a)
        return x.count == 4 && x == lead(b)
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> Set<Substring> { Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })) }
        let x = words(a), y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return a == b }
        return Double(x.intersection(y).count) / Double(min(x.count, y.count)) >= 0.85
    }

    static func sentences(_ s: String) -> [String] {
        s.replacingOccurrences(of: #"([.!?])\s+(?=[A-Z])"#, with: "$1\n", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 3 }
    }

    /// A form value as text, however the model wrote it: "yes" (what the grammar asks for), a JSON
    /// true or false (read as "yes" or "no"), or a bare number. The Nov 26 run wrote
    /// "asks_room": false and "skips_hours": 0, and those fields were dropped as if left empty.
    /// The lookups the look form asked for, read however the model wrote them: under "look" (what
    /// the grammar asks for), "lookup", "lookups" or "looks"; a list or one string; "who is here",
    /// "Who's here?", a bare card name ("Elias Crane"), or a person by first name. Nothing the
    /// model asked for is dropped for its spelling alone.
    static func readLooks(_ m: [String: Any], menu: [String], cast: [String]) -> [Looks.Look] {
        let listed: Any? = m["look"] ?? m["lookup"] ?? m["lookups"] ?? m["looks"]
        var asked: [String] = ((listed as? [Any]) ?? (listed.map { [$0] } ?? [])).compactMap { $0 as? String }
        // One string holding several ("who is here, the time") is split at commas and semicolons
        // when it does not read as one lookup whole.
        if asked.count == 1, Looks.parse(asked[0], cards: menu, people: cast) == nil {
            let parts = asked[0].split(whereSeparator: { $0 == "," || $0 == ";" }).map(String.init)
            if parts.count > 1 { asked = parts }
        }
        var out: [Looks.Look] = []
        for raw in asked {
            var l = Looks.parse(raw, cards: menu, people: cast)
            // A bare card name ("Elias Crane", "the lamp") is a look at that card.
            if l == nil, let c = menu.first(where: { Looks.bare($0) == Looks.bare(raw) }) { l = Looks.Look(kind: .lookAt, target: c) }
            if l == nil { let p = Looks.person(raw, in: cast); if !p.isEmpty, let c = menu.first(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) { l = Looks.Look(kind: .lookAt, target: c) } }
            if let l, !out.contains(l) { out.append(l) }
        }
        return out
    }

    static func plainValue(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "yes" : "no" }
            return n.stringValue
        }
        return nil
    }

    /// A number the model gave for a key, however it wrote it: "95" (what the grammar asks for),
    /// 95 or 95.0 (a bare JSON number), or, with `raw`, a lone number and no object at all ("92").
    /// The overnight run read {"sure": 95} and a bare 92 as 0, and kept the talk where it was.
    static func number(_ m: [String: Any], _ key: String, raw: String = "") -> Int? {
        func whole(_ d: Double) -> Int? { d.isFinite && abs(d) < 1_000_000 ? Int(d.rounded()) : nil }
        func parse(_ s: String) -> Int? {
            let t = s.trimmingCharacters(in: CharacterSet(charactersIn: " \n\"'`%"))
            return Int(t) ?? Double(t).flatMap(whole)
        }
        if let n = m[key] as? NSNumber { return whole(n.doubleValue) }
        if let s = m[key] as? String {
            if let n = parse(s) { return n }
            if let r = s.range(of: #"-?\d+"#, options: .regularExpression) { return Int(s[r]) }
            return nil
        }
        if m[key] == nil, !raw.isEmpty { return parse(raw) }
        return nil
    }

    /// Pulls every finished top-level field out of a JSON object that was cut off (a room build,
    /// portrait, or review that ran out of tokens): complete strings, numbers, booleans, nested
    /// objects, and every complete element of an unfinished array (including `"things"`, `"doors"`,
    /// `"windows"`, `"life"`, `"depths"`, etc.).
    static func salvageJSON(_ s: String) -> [String: Any] {
        var text = s
        if let r = text.range(of: "```json") { text = String(text[r.upperBound...]) }
        else if let r = text.range(of: "```") { text = String(text[r.upperBound...]) }
        guard let brace = text.firstIndex(of: "{") else { return [:] }
        let c = Array(text[brace...])
        var out: [String: Any] = [:]
        func isQuote(_ ch: Character) -> Bool { ch == "\"" || ch == "'" }
        func nextSignificant(_ from: Int) -> Character? {
            var k = from
            while k < c.count, c[k].isWhitespace { k += 1 }
            return k < c.count ? c[k] : nil
        }
        func readString(_ i: inout Int) -> String? {   // c[i] is the opening quote (" or ')
            let open = c[i]
            var j = i + 1, buf = ""
            while j < c.count {
                if c[j] == "\\", j + 1 < c.count {
                    let n = c[j + 1]
                    buf.append(n == "n" ? "\n" : n == "t" ? " " : n)
                    j += 2
                    continue
                }
                if open == "\"" {
                    if c[j] == "\"" { i = j + 1; return buf }
                    if c[j] == "'", let nx = nextSignificant(j + 1), nx == ":" {
                        i = j + 1
                        return buf
                    }
                } else {
                    if c[j] == "'", let nx = nextSignificant(j + 1), [":", ",", "}", "]"].contains(nx) {
                        i = j + 1
                        return buf
                    }
                    if c[j] == "\"", let nx = nextSignificant(j + 1), [":", ",", "}", "]"].contains(nx) {
                        i = j + 1
                        return buf
                    }
                }
                buf.append(c[j]); j += 1
            }
            return nil
        }
        func skipSpace(_ i: inout Int) { while i < c.count, c[i].isWhitespace { i += 1 } }
        func readObject(_ i: inout Int) -> [String: Any]? {   // c[i] is "{"
            var depth = 0, j = i, inStr = false
            while j < c.count {
                let ch = c[j]
                if inStr { if ch == "\\" { j += 2; continue }; if ch == "\"" { inStr = false } }
                else if ch == "\"" { inStr = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" { depth -= 1; if depth == 0 { break } }
                j += 1
            }
            guard j < c.count else { return nil }
            let rawObj = String(c[i...j]).replacingOccurrences(of: ",\\s*([}\\]])", with: "$1", options: .regularExpression)
            guard let data = rawObj.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            i = j + 1
            return o
        }
        func readPrimitive(_ i: inout Int) -> Any? {
            let start = i
            while i < c.count, !c[i].isWhitespace, c[i] != ",", c[i] != "}", c[i] != "]" { i += 1 }
            guard i > start else { return nil }
            let tok = String(c[start..<i])
            if tok == "true" { return true }
            if tok == "false" { return false }
            if let n = Int(tok) { return n }
            if let d = Double(tok) { return d }
            return nil
        }
        var i = 1   // right after the opening "{"
        while i < c.count {
            skipSpace(&i)
            guard i < c.count else { break }
            if c[i] == "}" { break }
            if c[i] == "," { i += 1; continue }
            guard isQuote(c[i]), let key = readString(&i) else { break }
            skipSpace(&i)
            guard i < c.count, c[i] == ":" else { break }
            i += 1
            skipSpace(&i)
            guard i < c.count else { break }
            if isQuote(c[i]) {
                guard let v = readString(&i) else { break }
                out[key] = v
            } else if c[i] == "[" {
                i += 1
                var items: [Any] = []
                var closed = false
                while i < c.count {
                    skipSpace(&i)
                    guard i < c.count else { break }
                    if c[i] == "]" { i += 1; closed = true; break }
                    if c[i] == "," { i += 1; continue }
                    if isQuote(c[i]) {
                        if let v = readString(&i) { items.append(v); continue }
                        break
                    }
                    if c[i] == "{" {
                        if let o = readObject(&i) { items.append(o); continue }
                        break
                    }
                    if let p = readPrimitive(&i) { items.append(p); continue }
                    break
                }
                if !items.isEmpty || closed { out[key] = items }
                if !closed { break }
            } else if c[i] == "{" {
                guard let o = readObject(&i) else { break }
                out[key] = o
            } else if let p = readPrimitive(&i) {
                out[key] = p
            } else {
                break
            }
        }
        return out
    }

    /// A place's short name. Models sometimes write a whole description where a name belongs ("A white
    /// coral beach at sunrise. The sand is powdery..."): a known place it mentions wins ("The Beach"),
    /// otherwise the first few words of its first phrase ("White coral beach").
    static func placeName(_ raw: String, known: [String]) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count <= 60, !s.contains(". ") { return s.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        let lower = s.lowercased()
        func core(_ n: String) -> String {
            let l = n.lowercased()
            for art in ["the ", "a ", "an "] where l.hasPrefix(art) { return String(l.dropFirst(art.count)) }
            return l
        }
        let hit = known.filter { k in
            let c = core(k)
            return c.count > 2 && lower.range(of: "\\b" + NSRegularExpression.escapedPattern(for: c) + "\\b", options: .regularExpression) != nil
        }.max { core($0).count < core($1).count }
        if let hit { return hit }
        var phrase = s.components(separatedBy: CharacterSet(charactersIn: ".,;:!?")).first ?? s
        for cut in [" at ", " with ", " where ", " that ", " which ", " under ", " near "] {
            if let r = phrase.range(of: cut, options: .caseInsensitive) { phrase = String(phrase[..<r.lowerBound]) }
        }
        var words = phrase.split(separator: " ").map(String.init)
        if let f = words.first, ["a", "an"].contains(f.lowercased()) { words.removeFirst() }
        let name = words.prefix(5).joined(separator: " ")
        guard !name.isEmpty else { return String(s.prefix(40)) }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// A description the model wrote where a place's name belonged is added to that place's details
    /// (once), so nothing it painted is lost when the name snaps to the known place.
    static func enrichPlace(_ a: inout Adventure, _ name: String, with raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 40 || text.contains(". "), text.caseInsensitiveCompare(name) != .orderedSame,
              let i = a.lore.firstIndex(where: { $0.kind == .place && $0.name.caseInsensitiveCompare(name) == .orderedSame }),
              !a.lore[i].byPlayer else { return }
        let desc = a.lore[i].desc
        guard !desc.lowercased().contains(String(text.lowercased().prefix(30))) else { return }
        let joined = desc.isEmpty ? text : desc.trimmingCharacters(in: .whitespaces) + (desc.hasSuffix(".") ? " " : ". ") + text
        a.lore[i].desc = joined.count <= 600 ? joined : String(joined.prefix(600)) + "…"
    }

    /// Keeps the story clock in step with what the reply painted. The opening scene is what the player
    /// heard first, so a clear time of day in it wins over the architect's note. After that, a reply
    /// that clearly moved the day on (dusk falling, the first stars) moves the clock forward to
    /// match; one that paints an earlier hour is a slip (`continuitySlips`) and moves nothing.
    /// The time of day the premise gives ("a stormy night"), from the player's own set-up first.
    static func premiseDayParts(_ a: Adventure) -> Set<Int> {
        let own = Continuity.dayParts(in: a.setup.describe + " " + a.setup.place)
        if !own.isEmpty { return own }
        return Continuity.dayParts(in: a.storyTime + " " + a.facts.prefix(8).joined(separator: " ") + " " + String(a.bible.prefix(600)))
    }

    private func settleClock(_ a: inout Adventure, reply: String, opening: Bool) {
        if a.clock == nil, let m = Continuity.minutes(in: a.storyTime) { a.clock = m }
        // A time of day the premise gives ("a stormy night") stands over what the opening painted.
        var seededClock = false
        if opening, clockFromPremise, a.clock != nil {
            // The model already read the opening hour off the player's own words: it stands.
            clockFromPremise = false
            seededClock = true
        } else if opening {
            let told = Self.premiseDayParts(a)
            if let lo = told.min(), let hi = told.max(), hi - lo <= 1 {
                if a.clock == nil || !told.contains(Continuity.part(of: a.clock!)) { a.clock = Continuity.partStarts[hi] }
                seededClock = true
            }
        }
        let cues = Continuity.dayParts(in: reply)
        if let lo = cues.min(), let hi = cues.max(), hi - lo <= 1 {
            if let c = a.clock {
                let now = Continuity.part(of: c)
                if opening, !cues.contains(now), !seededClock {
                    a.clock = Continuity.partStarts[lo]
                }
                // After the opening the clock moves only by time passed or a skip the player
                // narrates: a reply that tells of "a stormy night" long ago is not nightfall.
            } else {
                a.clock = Continuity.partStarts[lo]
            }
        }
        if let c = a.clock { a.storyTime = Continuity.storyTime(clock: c, old: a.storyTime) }
    }

    /// Marks corrections found by checks in code (kept through the review, replaced after the next reply).
    static let checked = "(checked) "

    /// Slips a reply makes that code can see: a person's pronouns that contradict their fact, a time
    /// of day earlier than the story clock (or two far-apart times at once), narration that left
    /// second person, and things handed to the player that the story never gave them.
    /// True when the reply includes at least one spoken question inside dialogue quotes.
    static func hasSpokenQuestion(_ text: String) -> Bool {
        VoiceCast.extractQuotes(text).contains { $0.contains("?") }
    }

    /// True when prose contains an intercom, PA announcement, shipwide hail, or recorded-message
    /// cue that may introduce a second voice (Narrator/system/recording) even in a 1-NPC room.
    static func hasExternalVoiceCue(in text: String) -> Bool {
        let low = text.lowercased()
        let cue = #"\b(intercom|comm\s+(?:speaker|panel|channel|grid|hail)|hails?\b|over\s+the\s+(?:comm|speakers?|pa|intercom|radio)|overhead\s+speaker|pa\s+system|yard\s+control|traffic\s+control|all\s+decks|recording|recorded\s+(?:message|voice)|playback|play(?:s|ing)?\s+(?:the\s+)?(?:message|recording)|disembodied\s+voice|automated\s+voice|synthetic\s+voice|two-tone\s+chirp|ship['’]s\s+(?:voice|computer)|chime[sd]?\s+across)\b"#
        return low.range(of: cue, options: .regularExpression) != nil
    }

    /// Selects ordered speaker candidates for `attributeQuoteSpeakers`, excluding unmentioned
    /// omnipresent voice systems (like Ship's Voice / Computer) unless they actually appear in `reply`
    /// or are the active `defaultSpeaker`, and placing omnipresent voices last.
    static func speakerCandidates(in reply: String, adventure a: Adventure, defaultSpeaker: String, commsSpeakers: [String] = []) -> [LoreEntry] {
        let commsNames = Set(commsSpeakers.map { $0.lowercased() })
        let hereNames = Set(a.whereabouts.filter { $0.here != false }.map { $0.name.lowercased() }).union(commsNames)
        let lowReply = reply.lowercased()
        let systemCue = lowReply.range(of: #"\b(computer|ship['’]s\s+voice|two-tone\s+chirp|intercom|comm\s+speaker|overhead\s+speaker|pa\s+system|chime[sd]?|synthetic\s+voice|automated\s+voice)\b"#, options: .regularExpression) != nil
        let present = a.cast.filter { c in
            guard !c.isPlayer else { return false }
            if hereNames.contains(c.name.lowercased()) { return true }
            if c.omnipresent {
                return c.name.caseInsensitiveCompare(defaultSpeaker) == .orderedSame
                    || Cards.mentions(c, in: reply)
                    || systemCue
            }
            return false
        }
        let people = present.isEmpty ? a.cast.filter { !$0.isPlayer && !$0.omnipresent } : present
        let primary = people.filter { !defaultSpeaker.isEmpty && $0.name.caseInsensitiveCompare(defaultSpeaker) == .orderedSame }
        let physical = people.filter { !$0.omnipresent && (defaultSpeaker.isEmpty || $0.name.caseInsensitiveCompare(defaultSpeaker) != .orderedSame) }
        let omni = people.filter { $0.omnipresent && (defaultSpeaker.isEmpty || $0.name.caseInsensitiveCompare(defaultSpeaker) != .orderedSame) }
        return primary + physical + omni
    }

    /// Builds GBNF-allowed speaker strings including full names AND rankless/first-name aliases
    /// (e.g. `"Ensign Seta Liri"` + `"Seta Liri"` + `"Seta"`) so constrained decoding never traps
    /// a first letter like `"S"` into an unrelated choice like `"Ship's Computer"`.
    static func speakerGrammarNames(for people: [LoreEntry]) -> [String] {
        var out: [String] = []
        func add(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.count >= 2, !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
            out.append(t)
        }
        let firstCounts = Dictionary(grouping: people.map { Cards.first($0.name).lowercased() }, by: { $0 }).mapValues(\.count)
        let rankPat = #"^(?:captain|capt\.?|commander|cmdr\.?|lieutenant\s+commander|lt\.?\s*cmdr\.?|sub-?lieutenant|second\s+lieutenant|first\s+lieutenant|lieutenant|lt\.?|ensign|ens\.?|chief\s+engineer|chief|crewman|counselor|counsellor|doctor|dr\.?|professor|prof\.?|sergeant\s+major|company\s+sergeant\s+major|csm|lance[- ]corporal|corporal|cpl\.?|sergeant|sgt\.?|private|pvt\.?|admiral|commodore|helmsman|capcom|flight|eecom|fido|mr\.?|mrs\.?|ms\.?|miss|sir|lady|lord)\s+"#
        for c in people {
            add(c.name)
            let bare = c.name.replacingOccurrences(of: rankPat, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !bare.isEmpty && bare.caseInsensitiveCompare(c.name) != .orderedSame {
                add(bare)
            }
            let first = Cards.first(c.name)
            if first.count >= 3, firstCounts[first.lowercased()] == 1 {
                add(first)
            }
        }
        add(VoiceCast.narratorSpeakerSentinel)
        return out
    }

    /// One tiny batched LLM call that maps every numbered spoken quote in `reply` to the exact
    /// character speaking it (e.g. `{"1":"Walter Pruitt","2":"Dolores Vega","3":"Walter Pruitt"}`).
    /// Skipped (0 LLM calls) if the reply has no spoken quotes or only 1 character with no external voice cue.
    private func attributeQuoteSpeakers(reply: String, adventure a: Adventure, defaultSpeaker: String) async -> [String] {
        let quotesWithCtx = VoiceCast.extractQuotesWithContext(reply)
        guard !quotesWithCtx.isEmpty else { return [] }
        let orderedPeople = Self.speakerCandidates(in: reply, adventure: a, defaultSpeaker: defaultSpeaker, commsSpeakers: commsSpeakersThisTurn)
        let hasExternalVoice = Self.hasExternalVoiceCue(in: reply)
        guard orderedPeople.count >= 2 || (orderedPeople.count == 1 && hasExternalVoice) else {
            let only = orderedPeople.first?.name ?? defaultSpeaker
            return Array(repeating: only, count: quotesWithCtx.count)
        }
        let people = orderedPeople
        let capped = Array(quotesWithCtx.prefix(12))
        let choiceNames = orderedPeople.map(\.name)
        let grammarNames = Self.speakerGrammarNames(for: orderedPeople)
        func descFor(_ c: LoreEntry) -> String {
            let role = Continuity.roleLabel(c.role)
            let pron = Cards.pronoun(c.name, in: a)
            let meta = [role, pron].filter { !$0.isEmpty }.joined(separator: ", ")
            return meta.isEmpty ? c.name : "\(c.name) (\(meta))"
        }
        let peopleDesc = orderedPeople.map(descFor).joined(separator: "; ")
        let activeDesc = orderedPeople.first(where: { $0.name.caseInsensitiveCompare(defaultSpeaker) == .orderedSame }).map(descFor) ?? ""
        let quoteLines = capped.enumerated().map { idx, item in
            let beforeSnippet: String = {
                guard !item.before.isEmpty else { return "" }
                if item.before.count <= 160 { return item.before }
                return String(item.before.prefix(70)) + " … " + String(item.before.suffix(90))
            }()
            let pre = beforeSnippet.isEmpty ? "" : " [before: \"\(beforeSnippet)\"]"
            let post = item.after.isEmpty ? "" : " [after: \"\(clip(item.after, 70))\"]"
            return "\(idx + 1)\(pre): \"\(clip(item.quote, 120))\"\(post)"
        }.joined(separator: "\n")
        let exampleObj = "{\"why\":\"one short sentence\"," + capped.indices.map { "\"\($0 + 1)\":\"exact name from PEOPLE or Narrator\"" }.joined(separator: ",") + "}"
        let q = """
        STORY MOMENT:
        \(reply)

        \(activeDesc.isEmpty ? "" : "CURRENTLY TALKING WITH: \(activeDesc)\n")PEOPLE: \(peopleDesc)

        QUOTES:
        \(quoteLines)

        QUESTION: Who speaks each numbered quote in STORY MOMENT? Pay close attention to the [before:] and [after:] cues—an explicit speaker tag right after a quote (like [after: "Tala calls out..."] or [after: "Oren says..."]) ALWAYS wins over whoever was mentioned before the quote—and match he/she/they pronouns to PEOPLE. Pick exact names from PEOPLE, or pick "\(VoiceCast.narratorSpeakerSentinel)" if a quote is spoken by an automated/system/disembodied voice (such as a ship's computer, intercom/yard-control announcement, PA system, recorded message playback, or unnamed outsider not in PEOPLE).
        Output ONLY one JSON object — first write 1 short sentence in "why" noting the speaker cues, THEN assign one exact name per number:
        \(exampleObj)
        The form:
        """
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: q,
            options: .init(
                maxTokens: 105 + 22 * capped.count,
                temperature: 0.05,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.quoteSpeakers(names: grammarNames, count: capped.count)
            )
        )) ?? ""
        noteQ("voice", "Who says each quote?", raw, since: q0)
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? Self.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        var resolved: [String] = []
        for i in 0..<quotesWithCtx.count {
            let key = String(i + 1)
            let rawVal = JSONExtract.text(m[key]).trimmingCharacters(in: .whitespacesAndNewlines)
            if rawVal.caseInsensitiveCompare(VoiceCast.narratorSpeakerSentinel) == .orderedSame {
                resolved.append(VoiceCast.narratorSpeakerSentinel)
                continue
            }
            var matched = Looks.person(rawVal, in: choiceNames)
            if matched.isEmpty, !rawVal.isEmpty {
                let low = rawVal.lowercased()
                matched = people.first(where: { c in
                    let r = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: "the ", with: "")
                    return (!r.isEmpty && (low.contains(r) || r.contains(low)))
                        || low.contains(Cards.first(c.name).lowercased())
                })?.name ?? ""
            }
            // If the model explicitly named a non-cast voice (e.g. "the computer's voice",
            // "intercom", "ship's computer"), keep it on the neutral narrator voice instead of
            // letting `segmentAttributed` fall back to the previous NPC!
            if matched.isEmpty, !rawVal.isEmpty {
                matched = VoiceCast.narratorSpeakerSentinel
            }
            resolved.append(matched)
        }
        let pairs = zip(quotesWithCtx.prefix(6), resolved.prefix(6)).map { q, spk in
            let who = spk.isEmpty ? "default" : Cards.first(spk)
            return "\(who): \"\(clip(q.quote, 36))\""
        }
        lastTurnVoiceSummary = pairs.joined(separator: " | ")
        return resolved
    }

    /// Strips stray outer quotes, escaped quotes, and trailing JSON brace artifacts from LLM summaries.
    static func cleanSummaryText(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = true
        while changed && !s.isEmpty {
            changed = false
            for prefix in ["\\\"", "\"", "“", "'", "{"] {
                if s.hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines); changed = true }
            }
            for suffix in ["\\\"}", "\"}", "\\\"", "\"", "”", "'", "}", "]"] {
                if s.hasSuffix(suffix) { s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines); changed = true }
            }
        }
        return s
    }

    /// The people the tracker places somewhere other than with the player, for the presence check.
    /// Anyone who may fairly turn up in this reply is left off: someone on their way, someone the
    /// player names, someone the plan has acting or answering, and, when the player is going
    /// somewhere, anyone at a place the player mentions.
    private func absentPeople(_ a: Adventure, input: String, plan: String) -> [PresenceFilter.Absent] {
        let said = input.lowercased()
        let planned = plan.split(separator: "\n").filter { l in ["ANSWER"].contains { l.uppercased().hasPrefix($0) } }
            .joined(separator: " ").lowercased()
        let moving = arrivedThisTurn || routedThisTurn?.move == .leaveRoom
        let dull: Set<String> = ["with", "from", "near", "there", "their", "into", "onto", "that", "this", "where", "while", "inside", "outside", "sitting", "standing", "seated", "walking"]
        let going = Set(said.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 4 && !dull.contains($0) })
        let me = a.playerName.lowercased().split(separator: " ").first.map(String.init) ?? ""
        return a.whereabouts.compactMap { w -> PresenceFilter.Absent? in
            // Only people genuinely elsewhere (in another location) are filtered out. People in
            // the same room are allowed to live and react naturally.
            guard w.here == false, w.heading.isEmpty else { return nil }
            let first = Cards.first(w.name).lowercased()
            if first == me || first == "you" || first.count < 3 { return nil }
            if said.contains(first) || planned.contains(first) { return nil }
            if returnersThisTurn.contains(where: { w.name.caseInsensitiveCompare($0) == .orderedSame }) { return nil }
            if commsSpeakersThisTurn.contains(where: { w.name.caseInsensitiveCompare($0) == .orderedSame }) { return nil }
            var role = ""
            if a.nameless, let entry = a.lore.first(where: { $0.name == w.name && $0.kind == .person }), !entry.known, !entry.byPlayer {
                role = Continuity.roleLabel(entry.role)
            }
            let core = role.replacingOccurrences(of: "the ", with: "")
            if core.count >= 3, said.contains(core) || planned.contains(core) { return nil }
            if moving {
                let place = Set(w.at.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
                if !going.isDisjoint(with: place) { return nil }
            }
            return .init(name: w.name, at: w.at, also: role.isEmpty ? [] : [role], background: false)
        }
    }

    private func continuitySlips(_ a: Adventure, reply: String) -> [String] {
        var out: [String] = []
        let firsts = a.cast.map { Cards.first($0.name) }
        for person in a.cast {
            let prefix = person.name + " uses "
            guard let fact = a.facts.first(where: { $0.hasPrefix(prefix) }),
                  let used = Self.pronouns(in: reply, for: person.name, others: firsts) else { continue }
            let right = fact.dropFirst(prefix.count).hasPrefix("he") ? "he/him" : fact.dropFirst(prefix.count).hasPrefix("she") ? "she/her" : ""
            if !right.isEmpty, right != used {
                out.append("\(person.name) is \(right), never \(used). The last reply got this wrong; use \(right) for \(person.name) from now on.")
            }
        }
        // Skip Earth daytime "no stars or moon" sky checks aboard a starship/space vessel where stars are visible at 8 AM.
        if a.spatialFrame != .shipboard, let c = a.clock {
            let cues = Continuity.dayParts(in: reply)
            if let lo = cues.min(), let hi = cues.max() {
                let names = cues.sorted().map { Continuity.parts[$0] }.joined(separator: " and ")
                if hi - lo >= 2 {
                    out.append("The last reply mixed times of day (\(names)). It is \(a.storyTime) now. " + Continuity.skyHint(c))
                } else if Continuity.part(of: c) - lo >= 2 {
                    out.append("It is \(a.storyTime) now, not \(Continuity.parts[lo]). Time only moves forward. " + Continuity.skyHint(c))
                }
            }
        }
        if let pov = Continuity.povSlip(reply, playerName: a.playerName) { out.append(pov) }
        if Continuity.speaksForPlayer(reply) {
            out.append("The last reply put words in the player's mouth (\"...\", you say). Never write what the player says; only they decide that.")
        }
        // The old word-pattern guess at "things the player never had" is gone: it read "your
        // sightline" and "your own name" as possessions. What you hold comes from the map.
        return out
    }

    /// People positions from a model's JSON: [{name, where, doing, heading}].
    static func whereabouts(_ raw: Any?) -> [Whereabout] {
        // A single object instead of a list of one is read as that one person.
        ((raw as? [Any]) ?? (raw.map { [$0] } ?? [])).compactMap { $0 as? [String: Any] }.map { JSONExtract.plainKeys($0) }.compactMap { d in
            func f(_ k: String) -> String { JSONExtract.text(d[k]) }
            let name = f("name")
            var at = f("where")
            if at.lowercased().hasPrefix("at ") { at = String(at.dropFirst(3)) }
            guard !name.isEmpty, !at.isEmpty else { return nil }
            let heading = f("heading")
            let none = ["", "none", "nowhere", "staying", "n/a", "-"].contains(heading.lowercased())
            let here = JSONExtract.flag(d["with_player"])
            return Whereabout(name: String(name.prefix(60)), at: String(at.prefix(160)), doing: String(f("doing").prefix(120)),
                              heading: none ? "" : String(heading.prefix(120)), here: here)
        }
    }

    /// Takes a name used to address someone out of a reply: "You are safe now, Simon." becomes
    /// "You are safe now." and "Simon, come here" becomes "Come here".
    static func dropName(_ name: String, from s: String) -> String {
        let first = name.split(separator: " ").first.map(String.init) ?? name
        guard first.count > 1 else { return s }
        let n = NSRegularExpression.escapedPattern(for: first)
        var out = s.replacingOccurrences(of: ",\\s*" + n + "\\b", with: "", options: .regularExpression)
        // "Simon, come here" becomes "Come here" (capitalised only where a sentence or a quote begins).
        if let re = try? NSRegularExpression(pattern: "\\b" + n + ",\\s*([a-z])") {
            for m in re.matches(in: out, range: NSRange(location: 0, length: (out as NSString).length)).reversed() {
                let ns = out as NSString
                let letter = ns.substring(with: m.range(at: 1))
                let before = ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces)
                let starts = before.isEmpty || ".!?\"“\n".contains(before.last!)
                out = ns.replacingCharacters(in: m.range, with: starts ? letter.uppercased() : letter)
            }
        }
        return out
    }

    /// The same, but only outside quotation marks: characters may say the name, the narration may not.
    static func dropNameFromNarration(_ name: String, from s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "\"[^\"]*\"|“[^”]*”") else { return s }
        let ns = s as NSString
        var out = ""
        var at = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += dropName(name, from: ns.substring(with: NSRange(location: at, length: m.range.location - at)))
            out += ns.substring(with: m.range)
            at = m.range.location + m.range.length
        }
        return out + dropName(name, from: ns.substring(from: at))
    }

    /// Whether the player has told the story their name (or someone already knew them).
    private func nameTold(_ a: Adventure) -> Bool {
        let name = a.playerName.trimmingCharacters(in: .whitespaces)
        let first = name.split(separator: " ").first.map(String.init) ?? name
        guard first.count > 1 else { return true }
        return a.transcript.contains { $0.role == .player && $0.text.range(of: "\\b\(NSRegularExpression.escapedPattern(for: first))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// The briefing's body. `tight` (0 to `tightest`) drops the least needed parts first (recent events,
    /// the map, places and things), then shortens the facts, the scene and the people.
    private func briefingText(_ a: Adventure, memories: [String], director: [String], withFacts: Bool = true, tight: Int = 0) -> String {
        var lines: [String] = []
        if withFacts {
            let f = factsText(a)
            if !f.isEmpty { lines.append(clip(f, [900, 800, 650, 500][min(tight, 3)])); lines.append("") }
        }
        if tight == 0, !a.mapText.isEmpty, a.places.count > 2 { lines.append("Mission map: " + a.mapText) }
        if a.setup.simulator {
            lines.append("Player's goal" + (movedOn(a) ? " when they set out (they have since moved on; follow them, do not steer back): " : ": ")
                         + (a.setup.goal.isEmpty ? "(open: follow their lead)" : a.setup.goal))
            if !a.goalProgress.isEmpty { lines.append("Progress: " + a.goalProgress) }
        } else if !a.beats.isEmpty {
            let next = a.beats.first { !$0.done }
            lines.append("Story steps: " + a.beats.map { ($0.done ? "[done] " : $0 == next ? "[now] " : "[later] ") + $0.text }.joined(separator: "; "))
        }
        let descChars = [200, 160, 120, 90][min(tight, 3)]
        let people = a.cast.map { "\($0.name)" + ($0.role.isEmpty ? "" : " (\($0.role))") + ": " + clip($0.desc.components(separatedBy: " Lately: ").first ?? $0.desc, descChars)
            + ($0.wants.isEmpty ? "" : " Wants: " + clip($0.wants, tight > 0 ? 60 : 100)) }
        if !people.isEmpty { lines.append("People: " + people.joined(separator: " | ")) }
        let recent = (a.transcript.suffix(2).map(\.text) + [a.location]).joined(separator: " ").lowercased()
        let things = a.lore.filter { $0.kind != .person && !$0.desc.isEmpty && recent.contains($0.name.lowercased()) }.prefix(tight == 0 ? 5 : 2)
        if tight == 0, a.things.isEmpty, !things.isEmpty { lines.append("Places and things here: " + things.map { "\($0.name): " + clip($0.desc, tight == 0 ? 160 : 100) }.joined(separator: " | ")) }
        let hidden = hiddenPeople(a)
        if !hidden.isEmpty {
            lines.append("Not yet introduced by name (call them by role until the story reveals it): " + hidden.map { "\"\($0.role)\" is \($0.name)" }.joined(separator: "; "))
        }
        if !memories.isEmpty {
            lines.append("")
            lines.append("RELEVANT MEMORIES (older moments and lore that bear on this reply; facts the player set win over them)")
            lines.append(contentsOf: memories.map { "- " + $0 })
        }
        lines.append("")
        lines.append("DIRECTOR NOTES FOR THIS REPLY")
        lines.append(contentsOf: director.map { "- " + $0 })
        return lines.joined(separator: "\n")
    }

    /// The player has left the place the story opened in.
    private func movedOn(_ a: Adventure) -> Bool {
        guard a.places.count > 1, let first = a.places.first, !a.location.isEmpty else { return false }
        return a.location.caseInsensitiveCompare(first) != .orderedSame
    }

    /// Three-word phrases that keep coming back in the last few replies (small models fall into tics).
    private func repeatedPhrases(_ a: Adventure) -> [String] {
        let gm = a.transcript.filter { $0.role == .gm }.suffix(5).map(\.text)
        guard gm.count >= 2 else { return [] }
        var counts: [String: Int] = [:]
        for t in gm {
            let w = t.lowercased().components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted).filter { !$0.isEmpty }
            var seen = Set<String>()
            if w.count >= 3 { for i in 0..<(w.count - 2) { seen.insert(w[i..<(i + 3)].joined(separator: " ")) } }
            for g in seen { counts[g, default: 0] += 1 }
        }
        let common: Set<String> = ["you can see", "one of the", "the end of", "out of the", "as if to", "you feel a", "in front of", "the rest of"]
        return counts.filter { $0.value >= 3 && !common.contains($0.key) }.map { "\"\($0.key)\"" }.prefix(4).map { $0 }
    }

    // MARK: Memory

    private func remember(_ exchange: String) async {
        // Each reply is filed by `rebuild`. What is left here: names the story has revealed, and
        // folding old turns into chapters.
        guard let start = adventure, var a = adventure else { return }
        // A person's name counts as revealed once the story has said it.
        let told = exchange.components(separatedBy: "THE STORY:").last ?? ""
        for i in a.lore.indices where a.lore[i].kind == .person && !a.lore[i].known {
            let first = a.lore[i].name.split(separator: " ").first.map(String.init) ?? a.lore[i].name
            if told.contains(a.lore[i].name) || (first.count > 2 && told.contains(first)) { a.lore[i].known = true }
        }

        // Fold old turns into a chapter summary so the prompt stays short.
        let unsummarised = a.transcript.count - a.summarisedTurns
        if unsummarised > 12 {
            let chunk = a.transcript[a.summarisedTurns..<(a.summarisedTurns + 6)]
            let text = chunk.map { ($0.role == .player ? "PLAYER: " : "STORY: ") + $0.text }.joined(separator: "\n\n")
            if let summary = try? await llm.complete(system: nil, prompt: Prompts.chapter + "\n\n" + text, options: .init(maxTokens: 160, temperature: 0.3)),
               !summary.isEmpty {
                a.chapters.append(summary)
                a.summarisedTurns += 6
            }
        }
        guard adventure?.id == a.id else { return }
        // Keep anything the turn changed meanwhile (transcript, clock).
        if let now = adventure {
            a.transcript = now.transcript
            a.elapsed = now.elapsed
            a.lastSendAt = now.lastSendAt
            a.turnTimes = now.turnTimes
            a.left = now.left
            a.ended = now.ended
            a.lastDirector = now.lastDirector
            a.bible = now.bible
            a.notes = now.notes
            a.notesTurn = now.notesTurn
            a.notesStale = now.notesStale
            a.bibleTurn = now.bibleTurn
            a.facts = now.facts
            a.fixes = now.fixes
            a.nextMove = now.nextMove
            a.scene = now.scene
            a.storyTime = now.storyTime
            a.clock = now.clock
            a.timeline = now.timeline
            a.whereabouts = now.whereabouts
            a.carrying = now.carrying
            a.things = now.things
            a.placeThings = now.placeThings
            // Entries the player edited or added in the World panel meanwhile win.
            for e in now.lore where e.byPlayer {
                if let i = a.lore.firstIndex(where: { $0.id == e.id }) { a.lore[i] = e } else { a.lore.append(e) }
            }
            a.lore.removeAll { e in !e.isPlayer && !now.lore.contains { $0.id == e.id } && start.lore.contains { $0.id == e.id } }
        }
        adventure = a
        library.save(a)
        refreshVocabulary()
    }

    // MARK: Housekeeping (the web app's slow job: bible refresh and the showrunner's notes)

    private func clip(_ s: String, _ n: Int) -> String { s.count <= n ? s : String(s.prefix(n)) + "…" }

    private func refreshVocabulary() {
        guard let a = adventure else { return }
        dictation.vocabulary = a.cast.flatMap { $0.name.split(separator: " ").map(String.init) } + [a.location, a.playerName].filter { !$0.isEmpty }
    }
}

// MARK: - The room builder

extension StoryEngine {
    /// Lays out the room the player is in with the storyteller's help, if it has only been drawn
    /// from its template so far: three short questions (the shell, the things, the people), each
    /// held to a grammar so the model only picks from lists, then one push-back question for any
    /// object whose spot broke a rule. Code places everything; every decision goes on the room's
    /// log and shows on the map as it happens. Whatever the model can't answer comes from the template.
    /// What a named thing really is, in plain yes/no questions the small model answers well, one at
    /// a time: a smell or sound, a material, something worn, part of the building, or a real object.
    /// Returns "a thing in the room", or what it is instead.
    /// What each name turned out to be, so the same thing is never asked about twice.
    static var whatIsKnown: [String: String] = [:]
    /// The one word that names each thing ("record" for "crackling jazz record"), so two names for
    /// one thing can be noticed before both are drawn.
    static var headKnown: [String: String] = [:]

    /// The question that names the object: one noun from the name itself, or none. Small models
    /// answer this far better than "is it a material?" ("polished oak" kept passing that one).
    static func nounQuestion(_ name: String) -> String {
        "Is there a thing in \"" + name + "\" you could hold or bump into? Name the thing itself, one word taken from those words, or none. The other words only describe it. For example: \"long mahogany bar\" → bar; \"crackling jazz record\" → record; \"paper lanterns\" → lantern; \"silver chain\" → chain; \"a cloth\" → cloth; \"a needle\" → needle; \"brass lamp\" → lamp; \"polished oak\" → none (just wood); \"soft jazz\" → none (a sound); \"warm cinnamon\" → none (a smell); \"golden glow\" → none (a light); \"vanilla dust\" → none (just dust)."
    }

    /// Whether a long thing runs lengthwise along a wall.
    static func alongQuestion(_ name: String) -> String {
        "Which side of the \"" + name + "\" goes against a wall, if any?"
    }

    /// The answers to the wall question, and what each means on the grid.
    static let wallSides: [(String, String?)] = [
        ("a long side, right up against the wall (like a dresser, a sofa or a bookcase)", "flush"),
        ("a long side, with a walkway between it and the wall for whoever works behind it (like a bar, a shop counter or a sales desk)", "staff"),
        ("one end, with its head against the wall (like a bed)", "end"),
        ("none, it stands free in the room (like a dining table)", nil),
    ]
    static func wallSide(_ answer: String) -> String? {
        wallSides.first { $0.0 == answer }?.1 ?? nil
    }
    static func wallSideLabel(_ along: String?) -> String {
        switch along { case "flush": "long side against the wall"; case "staff": "long side to the wall, walkway behind"; case "end": "end against the wall"; default: "stands free" }
    }

    /// Whether something can be in someone's hands: never fixed fixtures, heavy appliances,
    /// furniture, or worn clothing/belts (taps, lamps, benches, counters, utility belts, coats).
    static func holdable(_ name: String) -> Bool {
        let low = name.lowercased()
        let immovable = #"(?i)\b(street\s*lamp|bar\s*lamp|floor\s*lamp|table\s*lamp|desk\s*lamp|park\s*lamp|shaded\s*lamp|lamp\s*post|lamppost|streetlamp|chandelier|sconce|brass\s*taps?|taps?|faucet|spigot|gramophone|phonograph|record\s*player|jukebox|radio|cash\s*register|register|till|clock|mirror|sink|bandstand|bench|fountain|statue|hydrant|tree|bush|mailbox|postbox|awning|signpost|kiosk|newsstand|newspaper\s*rack|rack|counter|table|chair|stool|booth|sofa|couch|bed|desk|shelf|shelves|bookshelf|bookcase|cabinet|wardrobe|dresser|piano|stove|fireplace|hearth|pillar|column|stairs|staircase|crate|barrel|bar)\b"#
        if low.range(of: immovable, options: .regularExpression) != nil { return false }
        let wornGear: Set<String> = [
            "belt", "belts", "pouch", "pouches", "pocket", "pockets", "buckle", "collar",
            "sleeve", "sleeves", "coveralls", "jumpsuit", "uniform", "uniforms", "tunic",
            "glasses", "spectacles", "holster", "strap", "lanyard", "badge", "epaulettes"
        ]
        let headWord = low.split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
        if Rules.clothing.contains(headWord) || wornGear.contains(headWord) { return false }
        let known = whatIsKnown[low] ?? whatIsKnown[Fovea.bare(name).lowercased()]
        guard let w = known else { return true }
        return w.hasPrefix("small") || w.hasPrefix("worn")
    }

    static func whatIs(_ name: String, noun: (String) async -> String, choose: (String, [String]) async -> String, yesNo: (String) async -> Bool?) async -> String {
        let key = name.lowercased()
        if let known = whatIsKnown[key] { return known }
        // "a glass" is asked about as "glass", so no question reads "the a glass".
        let bare = name.replacingOccurrences(of: #"^(?i)(a|an|the|some)\s+"#, with: "", options: .regularExpression)
        // First: which word names the object? It has to be one of the name's own words, and not
        // "none": a material, a smell or a glow names no object and stops here.
        var what = "a thing in the room"
        // Known clothing nouns ("cold boots", "wool apron", "grey coat") are settled in code
        // (0 LLM calls, and never pulled into "not solid" by adjectives like "cold").
        let lastBare = bare.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
        if Rules.clothing.contains(lastBare) {
            headKnown[key] = lastBare
            what = "worn or carried by someone"
            whatIsKnown[key] = what
            return what
        }
        // A one-word name is its own naming word: nothing to ask ("key" came back as "bar").
        let oneWord = !bare.contains(" ")
        let said = oneWord ? bare.lowercased() : (await noun(nounQuestion(name))).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .\"'"))
        let words = Continuity.wordSet(name)
        let saidWords = Continuity.wordSet(said)
        let fromName = saidWords.contains { w in words.contains { $0.hasPrefix(w) || w.hasPrefix($0) } }
        // The model's own word is a kind of furniture the map already draws (a lamp, a counter, a
        // bar): that settles it, with nothing more to ask.
        let knownKind = fromName && !said.hasPrefix("none") && !["other", "small"].contains(Rules.icon(for: said))
        if knownKind {
            headKnown[key] = said
            whatIsKnown[key] = what
            return what
        }
        // Then one choice about that one word alone, so the other words can't pull the answer
        // ("silver" chain read as a material, "crackling" record as a sound). With no word from the
        // name, its last word is asked about ("coins", "tray"). This one choice is the whole funnel:
        // not on the map at all (stop here), part of the building (stop), on a person, small on a
        // surface, or standing on the floor.
        let head: String = (fromName && !said.hasPrefix("none") && !said.isEmpty) ? said : (bare.split(separator: " ").last.map(String.init) ?? bare)
        headKnown[key] = head.lowercased()
        // Short answers (the long ones came back cut off or garbled, "a lamp" for tobacco leaves),
        // with what each means spelled out in the question.
        // The model leaned on the last choice ("furniture" for a whiskey, a napkin, someone's
        // hands), so the harmless one comes last: a small thing never takes a square of floor.
        let sorts: [(String, String)] = [
            ("not solid", "not an object (a material, smell, sound, light or feeling)"),
            ("body", "part of a person's body"),
            ("building", "part of the building or the sky"),
            ("furniture", "a thing in the room"),
            ("worn", "worn or carried by someone"),
            ("small", "small, set on a surface"),
        ]
        // The whole name goes with it, so "paper" in "the scent of paper" is read as a smell.
        let asIn = head.caseInsensitiveCompare(bare) == .orderedSame ? "" : " (as in \"" + name + "\")"
        let q = "A " + head + asIn + ": which is it?\nnot solid = a smell, smoke or steam, a sound, a light, a feeling, or stuff like wood, water, dust or mahogany\nbody = part of a person or how they look: hands, eyes, a smile, a frame, a shiver, hair\nbuilding = part of the building or the sky: a wall, a window, a door, a beam, a skylight\nfurniture = big and heavy, standing on the floor, too big to lift with one hand: a table, a stool, a piano, a bar, a gramophone\nworn = worn on someone's body: a dress, a smock, glasses, a hat, a ring, a coat\nsmall = picked up with one hand and set on a table, bar or shelf: a glass, a drink, a napkin, a key, a cloth, a book, a record, fabric, a needle"
        let sorted = Self.sortKey(await choose(q, Self.sortLabels.map(\.1)))
        // Anything else said counts as small: it can't take a square of floor by mistake.
        what = sorts.first(where: { sorted.hasPrefix($0.0) })?.1 ?? "small, set on a surface"
        whatIsKnown[key] = what
        return what
    }

    /// Each sort as the model picks it: the word, then a short reminder in the answer itself, so
    /// a small model reads what it is choosing ("soft jazz music" is not solid, not small).
    static let sortLabels: [(String, String)] = [
        ("not solid", "not solid - a sound, music, smell, smoke, light or feeling"),
        ("body", "body - part of a person, hands, eyes, hair, a smile"),
        ("building", "building - a wall, window, door or the sky"),
        ("furniture", "furniture - big, on the floor, a table, stool or gramophone"),
        ("worn", "worn - clothes, a coat, a hat, a ring"),
        ("small", "small - lifted in one hand, a glass, a book, a record"),
    ]
    /// The sort word from a picked label ("worn - clothes…" → "worn").
    static func sortKey(_ s: String) -> String {
        let l = s.lowercased().trimmingCharacters(in: .whitespaces)
        return sortLabels.first { l.hasPrefix($0.0) }?.0 ?? l
    }

    /// How a piece of furniture meets a wall, as the entity batch offers it: the answer, what it
    /// means on the grid, and the space it keeps clear.
    static let wallLabels: [(String, String?, String?)] = [
        ("free", nil, nil),
        ("free, space all round", nil, "all round"),
        ("against a wall", "flush", nil),
        ("against a wall, space in front", "flush", "in front"),
        ("against a wall, walkway behind", "staff", "behind"),
        ("head to a wall", "end", nil),
    ]

    /// After a new scene (or the opening) is narrated from its initial map shell, runs focused
    /// AI scene-redraw & placement questions over the FULL reply, updating the map live as each lands:
    /// 1a. (New scenes) Place summary and interior ambience (kept separate so furniture is never truncated).
    /// 1b. Concrete new physical landmarks, furniture, fixtures, or props inside the new place (+ placement).
    /// 2.  (New scenes) Local staff and background patrons/diners, with initial location & posture clues.
    /// 3.  (New scenes) Onward doors, shopfronts, or exits revealed inside the new place.
    /// 4a. (New scenes) Where you and your arriving companion(s) end up (table/area, sitting/standing, facing).
    /// 4b. (New scenes) Where each local staff member and patron is arranged around the room.
    /// 4c. (New scenes) Fast AI layout check catching any mismatch between the arrival scene and the map.
    /// Returns true when Q4 settled the full new scene (so `rebuild()` skips contradictory duplicates).
    private func redrawNewScene(story: String, from: String, together: Bool, isOpening: Bool) async -> Bool {
        guard let a0 = adventure, var r = a0.room, r.name.caseInsensitiveCompare(a0.location) == .orderedSame else { return false }
        defer { rebuildStep = "" }
        func publish(_ updated: Room, spot: String? = nil, placeDesc: String? = nil, inside: String? = nil, doingUpdates: [String: String] = [:]) {
            guard !Task.isCancelled, var a = adventure, let i = a.rooms.firstIndex(where: { $0.id == updated.id }) else { return }
            var saved = updated
            if let inside, !inside.isEmpty {
                saved.inside = clip(inside, 160)
                a.ambience[saved.name.lowercased()] = clip(inside, 110)
            }
            saved.log = Array(saved.log.suffix(80))
            a.rooms[i] = saved
            if let spot, !spot.isEmpty { a.spot = spot }
            if let placeDesc, placeDesc.count > 16,
               let li = a.lore.firstIndex(where: { $0.kind == .place && $0.name.caseInsensitiveCompare(saved.name) == .orderedSame }),
               !a.lore[li].byPlayer, a.lore[li].desc.isEmpty {
                a.lore[li].desc = clip(placeDesc, 240)
            }
            for (who, act) in doingUpdates where !act.isEmpty {
                if let wi = a.whereabouts.firstIndex(where: { $0.name.caseInsensitiveCompare(who) == .orderedSame }) {
                    a.whereabouts[wi].doing = clip(act, 100)
                }
            }
            adventure = a
            library.save(a)
        }
        func askRaw(_ label: String, _ prompt: String, _ grammar: String, _ tokens: Int) async -> String {
            rebuildStep = label
            let q0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: prompt,
                                               options: .init(maxTokens: tokens, temperature: 0.25, repetitionPenalty: 1.1, grammar: grammar))) ?? ""
            noteQ("room", label, raw, since: q0)
            return raw
        }
        func ask(_ label: String, _ prompt: String, _ grammar: String, _ tokens: Int) async -> [String: Any] {
            let raw = await askRaw(label, prompt, grammar, tokens)
            let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
            return JSONExtract.object(plain) ?? Self.salvageJSON(plain)
        }
        func str(_ d: [String: Any], _ k: String) -> String { JSONExtract.text(d[k]).trimmingCharacters(in: .whitespacesAndNewlines) }
        func num(_ d: [String: Any], _ k: String) -> Int {
            if let n = d[k] as? Int { return n }
            if let n = d[k] as? Double { return Int(n.rounded()) }
            return Int(str(d, k).filter(\.isNumber)) ?? 0
        }

        // Companions who traveled with the player into this room (before local staff/patrons are cast).
        let arrivedCompanions: [String] = r.people.filter { $0.kind == .person }.map(\.name)
        let arrivedCompanionSet = Set(arrivedCompanions.map { $0.lowercased() })
        let dining = RoomBuilder.diningTypes.contains(r.type)

        let onMap: [String] = r.things.filter { $0.kind == .object }.map(\.name) + r.things.flatMap { $0.holding } + r.things.map(\.wearing).filter { !$0.isEmpty }
        let who: [String] = ["nobody", "you"] + a0.cast.filter { !$0.isPlayer }.map(\.name)
        let isOutdoor = RoomBuilder.outdoor.contains(r.type)
        var base = "You update the top-down map of a scene in an audio story so it matches what the story just described."
        base += "\n\nTHE NEW SCENE: " + r.name + " (" + r.type + ", " + (isOutdoor ? "open air" : RoomGrid.feel(width: r.width, depth: r.depth)) + ")"
        let redrawWorld = a0.setup.world.isEmpty ? clip(a0.bible, 180) : clip(a0.setup.world, 180)
        if !redrawWorld.isEmpty {
            base += "\nTHE WORLD (stay true to this setting and era): " + redrawWorld
        }
        if !isOpening, !from.isEmpty {
            base += "\nFOCUS RULE: The story may begin with leaving " + from + " and traveling here. Focus ONLY on " + r.name + " and where the scene ENDS — ignore objects, exits, or actions left behind in " + from + "."
        }
        let beyondNotes: [String] = r.doors.compactMap { d -> String? in
            let parts = [d.leadsTo, d.view].filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " (") + (d.view.isEmpty ? "" : ")")
        }
        if !beyondNotes.isEmpty {
            base += "\nADJACENT ROOMS BEYOND DOORS (NOT inside " + r.name + " — do NOT list anything only glimpsed through a doorway into these spaces): " + beyondNotes.joined(separator: "; ")
        }
        base += "\nALREADY ON THE MAP: " + (onMap.isEmpty ? "nothing" : onMap.joined(separator: ", "))
        base += "\n\n" + story + "\n\n"

        // Redraw Q1a (new scenes only): concise place description and interior ambience on its own so Q1b furniture isn't starved of tokens.
        var placeDesc: String? = nil
        var insideLine: String? = nil
        var changedQ1 = false
        if !isOpening {
            let q1a = base
                + "QUESTION: Looking ONLY at " + r.name + " (where the scene ends): write place_desc (1-2 short concrete sensory sentences describing " + r.name + " itself—textures, look, and feel, never dimensions or metres) and inside (one short line on its sounds, smells, and light).\n"
                + "Output ONLY one JSON object:\n{\"place_desc\":\"1-2 concrete sentences describing \(r.name)\",\"inside\":\"one short line on sounds, smells, and light in \(r.name)\"}\nThe form:"
            let m1a = await ask("Redraw: what is this place like?", q1a, JSONGrammar.redrawPlaceEssence, 130)
            guard !Task.isCancelled else { return false }
            let pdRaw = Self.stripMeasurements(str(m1a, "place_desc"))
            if pdRaw.count > 16, !Self.echoesPrompt(pdRaw) { placeDesc = pdRaw; changedQ1 = true }
            let inRaw = Self.stripMeasurements(str(m1a, "inside"))
            if inRaw.count > 8, !Self.echoesPrompt(inRaw) { insideLine = inRaw; changedQ1 = true }
            if changedQ1 { publish(r, placeDesc: placeDesc, inside: insideLine) }
        }

        // Redraw Q1b: Concrete new physical landmarks, furniture, fixtures, or props inside this place.
        let q1bHeader = isOpening
            ? "QUESTION: List the solid physical landmarks, furniture, fixtures, or props this opening actually described that are NOT already on the map (at most 4, in the story's own words). Skip anything already on the map under another name, skip anything only glimpsed through a doorway/window in another room, and skip non-solid things or ceiling fixtures (sounds, smells, rain, light, overhead lights, cobblestones/sky/walls). Empty list if nothing new.\n"
            : "QUESTION: Looking ONLY inside " + r.name + " (where the scene ends), list up to 4 solid physical landmarks, furniture, fixtures, or props described in the scene that are NOT already in ALREADY ON THE MAP (e.g. a glowing hearth, stacked wooden crates, a fireplace, a street lamp, a bench, a piano, a chalkboard menu, menus on the tables). Skip anything already on the map under another name (like service counter or tables already listed), skip anything from " + (from.isEmpty ? "the old room" : from) + ", skip anything only glimpsed through a doorway or window in an adjacent room, and skip non-solid things or ceiling fixtures (sounds, smells, rain, light, overhead lights, walls/doors/floors/ceilings). Empty list [] if nothing new.\n"
        let q1bParts: [String] = [
            base,
            q1bHeader,
            "name: the thing itself, 2-4 plain words.\n",
            "sort: not solid = smell, smoke, sound, light, rain, feeling; body = part of a person; building = wall, window, door, latch, sky, pavement; furniture = big or fixed in place on the ground/floor (a table, chair, counter, stove, hearth, fireplace, piano, bench, crates, street lamp, lamp post, tree, newsstand, awning); worn = on someone's body (hat, coat, scarf, apron, ring); small = lifted with one hand and set on a surface (glass, cup, menu, bottle, tray, book, newspaper, key)\n",
            "kind: furniture only, one of KINDS; small for everything else\n",
            "wall: furniture only, how it meets a wall (free; free, space all round; against a wall; against a wall, space in front; against a wall, walkway behind; head to a wall); free for everything else\n",
            "len: its long side in whole metres. stools: 0. who: for worn things, who wears it, from WHO; nobody for everything else\n",
            "KINDS: " + Rules.kinds.joined(separator: "; ") + "\nWHO: " + who.joined(separator: "; "),
            "\nOutput ONLY one JSON object:\n{\"things\":[{\"name\":\"a short name\",\"sort\":\"one sort\",\"kind\":\"one of KINDS\",\"wall\":\"one wall answer\",\"len\":1,\"stools\":0,\"who\":\"one of WHO\"}]}\nThe form:",
        ]
        let m1b = await ask(isOpening ? "Anything the opening added?" : "Redraw: what furniture or landmarks appeared?",
                            q1bParts.joined(),
                            JSONGrammar.roomEntities(sorts: Self.sortLabels.map(\.1), kinds: Rules.kinds, walls: Self.wallLabels.map(\.0), who: who, max: 4),
                            260)
        guard !Task.isCancelled else { return false }
        let listed: [[String: Any]] = ((m1b["things"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        let castNames = Set(a0.cast.map { $0.name.lowercased() })
        var furniture: [Thing] = []
        var smalls: [String] = []
        var seen: [String] = onMap
        var changedEntities = false
        for d in listed.prefix(4) {
            let name = str(d, "name")
            guard name.count >= 3, !Self.echoesPrompt(name), !castNames.contains(name.lowercased()),
                  !seen.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame || Self.similar($0, name) }) else { continue }
            var sort = Self.sortKey(str(d, "sort"))
            guard ["furniture", "worn", "small"].contains(sort) else { r.log.append("refuse: " + name + " (" + sort + ")"); continue }
            // Fixed fixtures (street lamp, bench, counter) are always floor furniture, never held in hands.
            if sort == "small" && !Self.holdable(name) { sort = "furniture" }
            seen.append(name)
            if sort == "worn" {
                let owner = str(d, "who")
                let t: Thing? = owner == "you" ? r.player : r.named(owner)
                if let t, let i = r.index(t.id) {
                    r.things[i].wearing = r.things[i].wearing.isEmpty ? name : r.things[i].wearing + ", " + name
                    r.log.append("edit: " + name + " → on " + owner + " (redraw)")
                    changedEntities = true
                }
                continue
            }
            var kind = str(d, "kind").lowercased()
            if !Rules.kinds.contains(kind) || kind == "other" { kind = Rules.icon(for: name) }
            if sort == "small" { smalls.append(name); continue }
            if isOutdoor, RoomBuilder.indoorOnlyIcons.contains(kind) {
                r.log.append("refuse: " + name + " (indoor fixture in open air)")
                continue
            }
            if Rules.rule(kind).small { kind = "other" }
            var t = Thing(kind: .object, name: name, icon: kind)
            let rr = Rules.rule(kind)
            let l = max(1, min(num(d, "len"), max(r.width, r.depth) - 2, 6)), w = max(1, min(min(rr.w, rr.d), 3))
            t.w = max(l, w); t.d = min(l, w)
            if let side = Self.wallLabels.first(where: { $0.0 == str(d, "wall") }) {
                if t.w != t.d || rr.w != rr.d { t.along = side.1 }
                t.space = side.1 == "staff" ? "behind" : side.2
                if t.along == "staff" || t.along == "flush" { t.d = 1; t.w = max(t.w, 2) }
            }
            furniture.append(t)
        }
        if !furniture.isEmpty {
            let menu = Zone.menu(r)
            let lines = furniture.enumerated().map { "\($0.offset + 1) = the " + Zone.short($0.element.name) }
            let q = base + "ROOM LAYOUT NOW:\n" + RoomBuilder.layoutSummary(r) + "\nQUESTION: Where does each of these new things go in " + r.name + ", as the story has it?\n" + lines.joined(separator: "\n") + "\nPLACES: " + menu.joined(separator: "; ")
                + "\nOutput ONLY one JSON object, one of PLACES for each number:\n{" + furniture.indices.map { "\"\($0 + 1)\":\"one of PLACES\"" }.joined(separator: ",") + "}\nThe form:"
            let pm = await ask("Where do the new things go?", q, JSONGrammar.roomRetry(allowed: furniture.map { _ in menu }), 24 + 16 * furniture.count)
            guard !Task.isCancelled else { return false }
            for (i, t) in furniture.enumerated() {
                let rawZone = str(pm, String(i + 1))
                let z = Placer.resolveZone(rawZone, in: r) ?? RoomBuilder.defaultZone(t.icon, in: r)
                if Placer.place(&r, t, zone: z).placed {
                    r.log.append("place: " + t.name + " → " + z.text + " (redraw)")
                } else {
                    Placer.fallback(&r, t, near: z)
                    r.log.append("move: " + t.name + " → nearest allowed spot (redraw)")
                }
                changedEntities = true
            }
        }
        let tops = Array(Set(r.objects.filter { Rules.surfaces.contains($0.icon) && $0.on == nil }.map { Zone.short($0.name) })).sorted()
        let hands = r.people.filter { $0.kind == .person }.map { Cards.first($0.name) + "'s hands" }
        if !smalls.isEmpty, !(tops + hands).isEmpty {
            let opts = tops + hands
            let lines = smalls.enumerated().map { "\($0.offset + 1) = the " + Zone.short($0.element) }
            let q = base + "QUESTION: Where is each of these in " + r.name + ", as the story has it?\n" + lines.joined(separator: "\n") + "\nCHOICES: " + opts.joined(separator: "; ")
                + "\nOutput ONLY one JSON object, one of CHOICES for each number:\n{" + smalls.indices.map { "\"\($0 + 1)\":\"one of CHOICES\"" }.joined(separator: ",") + "}\nThe form:"
            let om = await ask("Where are the new small things?", q, JSONGrammar.roomRetry(allowed: smalls.map { _ in opts }), 24 + 14 * smalls.count)
            guard !Task.isCancelled else { return false }
            for (n, item) in smalls.enumerated() {
                let said = str(om, String(n + 1))
                if said.hasSuffix("'s hands"), Self.holdable(item), let p = r.people.first(where: { Cards.first($0.name) + "'s hands" == said }), let i = r.index(p.id), r.things[i].holding.count < 3 {
                    r.things[i].holding.append(item)
                    r.log.append("edit: " + item + " → in " + p.name + "'s hands (redraw)")
                    changedEntities = true
                } else if let top = tops.first(where: { $0 == said }) ?? tops.first,
                          Placer.place(&r, Thing(kind: .object, name: item, icon: "small"), zone: .on(top)).placed {
                    r.log.append("place: " + item + " → on the " + top + " (redraw)")
                    changedEntities = true
                }
            }
        }
        if changedEntities { publish(r) }

        // For the opening scene, furnishRoom already ran the full opening placement questions.
        if isOpening { return false }

        // Redraw Q2: Local staff and background patrons/diners present inside this newly entered scene,
        // capturing each person's location clue (`where_hint`) and sitting/standing posture right from the prose.
        let arrivedLine = arrivedCompanions.isEmpty ? "(nobody — you arrived alone)" : arrivedCompanions.joined(separator: ", ")
        let q2People = base
            + "ROOM LAYOUT NOW:\n" + RoomBuilder.layoutSummary(r)
            + "\nARRIVED WITH YOU (already on the map — do NOT list these): " + arrivedLine
            + "\n\nQUESTION: Who ELSE is present inside " + r.name + " right now besides you and ARRIVED WITH YOU? List up to 4 people:\n"
            + "1. Any specific local staff or people the arrival scene described (e.g. a waiter, bartender, host, shopkeeper, baker, musician).\n"
            + "2. If the arrival scene describes a lively or occupied public venue (diners, other tables, crowd), ALSO include 1 to 3 distinct individual background patrons fitting the scene (e.g. 'The woman with fur-lined gloves', 'The old man with a newspaper' — never generic plurals like 'patrons' or 'crowd').\n"
            + "For each person, include where_hint (where in the room the scene puts them, e.g. 'behind the service counter', 'moving between tables', 'at a window table', 'in the corner', 'near the entrance') and sitting ('yes' if seated at a table/stool, 'no' if standing or walking).\n"
            + "Never list the player, anyone in ARRIVED WITH YOU, or anyone left behind in " + (from.isEmpty ? "the previous place" : from) + ". Return [] if " + r.name + " is empty or private.\n"
            + "Output ONLY one JSON object:\n{\"people\":[{\"name\":\"proper name if given, else 'The waiter' or 'The woman at the window table'\",\"role\":\"2-4 plain words\",\"pronouns\":\"he/him, she/her, or they/them\",\"staff\":\"yes or no\",\"where_hint\":\"where the scene puts them\",\"sitting\":\"yes or no\",\"doing\":\"what they are doing right now, a few words\",\"holding\":\"one small item in their hands like 'a tray', or empty\"}]}\nThe form:"
        let rawPeople = await askRaw("Redraw: who is in this new place?", q2People, JSONGrammar.redrawPeople(max: 4), 320)
        guard !Task.isCancelled else { return false }
        let existingCastNow = (adventure ?? a0).cast.map(\.name)
        let locals = Self.parseRedrawPeople(rawPeople, playerName: a0.playerName, existingCast: existingCastNow)
        var localMetaByName: [String: RedrawPerson] = [:]
        if !locals.isEmpty, var aNow = adventure {
            var addedAny = false
            for person in locals {
                if let addedName = addScenePerson(&aNow, room: &r, person, storyText: story) {
                    localMetaByName[addedName.lowercased()] = person
                    addedAny = true
                }
            }
            if addedAny {
                if let i = aNow.rooms.firstIndex(where: { $0.id == r.id }) {
                    r.log = Array(r.log.suffix(80))
                    aNow.rooms[i] = r
                }
                adventure = aNow
                library.save(aNow)
                if let synced = adventure?.room, synced.id == r.id { r = synced }
            }
        }

        // Redraw Q3: Onward doors, shopfronts, entrances, or staircases revealed inside this new scene.
        if r.doors.count < 3 {
            let existingDoors = r.doors.map { $0.wall.rawValue + " wall → " + $0.leadsTo }.joined(separator: "; ")
            let q3Ways = base
                + "EXISTING DOORS/EXITS ON THE MAP: " + (existingDoors.isEmpty ? "(none)" : existingDoors)
                + "\nQUESTION: Inside " + r.name + " itself (ignoring doors you passed through in " + (from.isEmpty ? "the previous room" : from) + "), did this scene show any other door, entrance, staircase, kitchen door, courtyard, or nearby venue you can step into next? List at most 2 new ways onward, or an empty list if none.\n"
                + "Output ONLY one JSON object:\n{\"ways\":[{\"wall\":\"north, south, east or west\",\"leads_to\":\"short name of where it leads (e.g. 'The Kitchen', 'Back Patio')\",\"by\":\"a door or stairs\",\"beyond\":\"what lies beyond in a few words\"}]}\nThe form:"
            let m3Ways = await ask("Redraw: what ways onward appeared?", q3Ways, JSONGrammar.roomWays(max: 2), 140)
            guard !Task.isCancelled else { return false }
            let ways: [[String: Any]] = ((m3Ways["ways"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
            var addedWay = false
            for w in ways.prefix(2) {
                guard r.doors.count < 3 else { break }
                let to = str(w, "leads_to").trimmingCharacters(in: CharacterSet(charactersIn: " .,\"'"))
                guard to.count >= 3, !Self.echoesPrompt(to),
                      to.caseInsensitiveCompare(r.name) != .orderedSame,
                      (from.isEmpty || to.caseInsensitiveCompare(from) != .orderedSame),
                      !r.doors.contains(where: { $0.leadsTo.caseInsensitiveCompare(to) == .orderedSame || Self.similar($0.leadsTo, to) }) else { continue }
                let preferred = Wall(rawValue: str(w, "wall").lowercased())
                let orderedWalls: [Wall] = preferred.map { p in [p] + Wall.allCases.filter { $0 != p } } ?? Wall.allCases
                var placedSlot: (Wall, Int)? = nil
                for wall in orderedWalls {
                    let len = r.length(of: wall)
                    guard len >= 3 else { continue }
                    let taken = r.doors.filter { $0.wall == wall }.map(\.at)
                        + r.windows.filter { $0.wall == wall }.flatMap { Array($0.at..<($0.at + $0.width)) }
                    let order = (1...(len - 2)).sorted { abs($0 - len / 2) < abs($1 - len / 2) }
                    if let at = order.first(where: { pos in !taken.contains { abs($0 - pos) <= 1 } }) {
                        placedSlot = (wall, at)
                        break
                    }
                }
                if let (wall, at) = placedSlot {
                    let beyond = Self.echoesPrompt(str(w, "beyond")) ? "" : str(w, "beyond")
                    let byStairs = str(w, "by").lowercased().contains("stair")
                    r.doors.append(Opening(wall: wall, at: at, leadsTo: Self.ownPlace(to), view: (byStairs ? "up or down stairs: " : "") + beyond))
                    r.log.append("door: " + wall.rawValue + " wall → " + Self.ownPlace(to) + " (redraw)")
                    addedWay = true
                }
            }
            if addedWay { publish(r) }
        }

        // Helper for placing one person cleanly with hard geometry invariants (standing never auto-sits;
        // sitting in a dining venue always pairs with a real table).
        func applyPlacement(personID: UUID, whereText: String, sitting: Bool, besidePlayer: Bool = false, preferTable: Bool = dining, nearAnchor: Thing? = nil, isStaff: Bool = false, tag: String) -> String? {
            guard let person = r.thing(personID) else { return nil }
            let whoName = person.kind == .player ? "you" : person.name
            if besidePlayer, let meNow = r.player, person.kind != .player {
                if sitting {
                    let sharedTable = Placer.nearestTable(r, to: meNow)
                    let z: Zone = sharedTable.map { .at($0.name) } ?? .beside(meNow.name)
                    let res = Placer.seatPerson(&r, personID, at: z, near: meNow, preferTable: preferTable)
                    let desc = res.table.map { "sitting at " + Fovea.bare($0.name) } ?? res.seat.map { "on " + Fovea.bare($0.name) } ?? "beside you"
                    r.log.append("move: " + whoName + " → " + desc + " (" + tag + ")")
                    return desc
                } else {
                    let note = Placer.placePerson(&r, person, zone: .beside(meNow.name), allowSit: false)
                    r.log.append("move: " + whoName + " → beside you" + (note.isEmpty ? "" : " (" + note + ")") + " (" + tag + ")")
                    return "beside you"
                }
            }
            let resolved = Placer.resolveZone(whereText, in: r)
            if sitting && !isStaff {
                let z = resolved ?? (preferTable ? .centre : .beside(person.name))
                let res = Placer.seatPerson(&r, personID, at: z, near: nearAnchor, preferTable: preferTable)
                let desc = res.table.map { "sitting at " + Fovea.bare($0.name) } ?? res.seat.map { "on " + Fovea.bare($0.name) } ?? z.text
                r.log.append("move: " + whoName + " → " + desc + " (" + tag + ")")
                return desc
            } else {
                var z: Zone? = resolved ?? (isStaff ? r.objects.first(where: { Rules.staffed.contains($0.icon) }).map { Zone.behind($0.name) } : nil)
                // Staff at a counter who are standing work behind or beside it, never sitting on a customer's chair.
                if isStaff, case .at(let n)? = z, let obj = r.named(n), Rules.staffed.contains(obj.icon) {
                    let behindCells = Placer.cells(.behind(obj.name), in: r, forPeople: true)
                    let freeBehind = Set(Placer.freeCells(r, except: personID)).intersection(behindCells)
                    if !freeBehind.isEmpty { z = .behind(obj.name) }
                }
                if let z {
                    let note = Placer.placePerson(&r, person, zone: z, allowSit: false)
                    r.log.append("move: " + whoName + " → " + z.text + (note.isEmpty ? "" : " (" + note + ")") + " (" + tag + ")")
                    return z.text
                }
            }
            return nil
        }

        // Redraw Q4a: Where are YOU and your arriving companion(s) positioned at the end of the arrival scene?
        guard let me0 = r.player else { return false }
        let npcList = r.people.filter { $0.kind == .person }
        let companionNPCs = npcList.filter { arrivedCompanionSet.contains($0.name.lowercased()) }
        let localNPCs = npcList.filter { !arrivedCompanionSet.contains($0.name.lowercased()) }
        let curatedZones = Zone.placementMenu(r, includePeople: false, includeBareWalls: false)
        var faces: [String] = ["you", "the door"]
        if !r.windows.isEmpty { faces.append("the window") }
        faces += npcList.map(\.name)
        faces += Array(r.objects.filter { $0.on == nil && !Rules.rule($0.icon).small && $0.icon != "rug" }.map(\.name).prefix(6))

        let compLine = companionNPCs.isEmpty ? "(you arrived alone)" : companionNPCs.map(\.name).joined(separator: "; ")
        let togetherNote = together && !companionNPCs.isEmpty
            ? "\nNOTE: You arrived hand-in-hand / together with " + companionNPCs.map(\.name).joined(separator: ", ") + " — keep beside_player=\"yes\" so they stay right beside you (or at the same table if you sat down)."
            : ""
        let q4a = base
            + "ROOM LAYOUT NOW:\n" + RoomBuilder.layoutSummary(r)
            + "\nARRIVING COMPANIONS: " + compLine + togetherNote
            + "\nPLACES (pick exact strings from this list): " + (["stays put"] + curatedZones).joined(separator: "; ")
            + "\nFACES: " + faces.joined(separator: "; ")
            + "\n\nQUESTION: At the END of this arrival scene inside " + r.name + ", where is the player (standing near the entrance/centre, or already seated at a table?), are they sitting or standing, and who/what do they face? And for each person in ARRIVING COMPANIONS: are they right beside the player (beside_player \"yes\" or \"no\"), which spot from PLACES are they at, are they sitting, what do they face, and what are they doing right now?\n"
            + "Output ONLY one JSON object:\n{\"player_where\":\"exact string from PLACES\",\"player_sitting\":\"yes or no\",\"player_facing\":\"one of FACES\",\"people\":[{\"name\":\"exact companion name\",\"beside_player\":\"yes or no\",\"where\":\"exact string from PLACES\",\"sitting\":\"yes or no\",\"facing\":\"one of FACES\",\"doing\":\"a few words\"}]}\nThe form:"
        let m4a = await ask("Redraw: where are you and your companion?", q4a, JSONGrammar.redrawPositions(people: companionNPCs.map(\.name), zones: curatedZones, faces: faces), 110 + 65 * companionNPCs.count)
        guard !Task.isCancelled else { return false }

        var newSpot: String? = nil
        var doingUpdates: [String: String] = [:]
        let pWhere = str(m4a, "player_where")
        let pSit = JSONExtract.flag(m4a["player_sitting"]) ?? str(m4a, "player_sitting").lowercased().hasPrefix("y")
        let pFace = str(m4a, "player_facing")
        if (!pWhere.isEmpty && pWhere.lowercased() != "stays put") || pSit {
            newSpot = applyPlacement(personID: me0.id, whereText: pWhere.isEmpty ? "the centre" : pWhere, sitting: pSit, preferTable: dining, tag: "redraw")
        }
        if !pFace.isEmpty, let meNow = r.player {
            Placer.turn(&r, meNow.id, toward: pFace)
        }

        let compEntries: [[String: Any]] = ((m4a["people"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        var handledCompanions = Set<UUID>()
        for entry in compEntries {
            let matched = Looks.person(str(entry, "name"), in: companionNPCs.map(\.name))
            guard !matched.isEmpty, let npc = r.named(matched), npc.isPerson, !handledCompanions.contains(npc.id) else { continue }
            handledCompanions.insert(npc.id)
            let beside = (JSONExtract.flag(entry["beside_player"]) ?? str(entry, "beside_player").lowercased().hasPrefix("y")) || together
            let wStr = str(entry, "where")
            let sit = (JSONExtract.flag(entry["sitting"]) ?? str(entry, "sitting").lowercased().hasPrefix("y")) || (beside && pSit)
            let face = str(entry, "facing")
            let doingRaw = str(entry, "doing")
            if doingRaw.count > 2, !Self.echoesPrompt(doingRaw), !["none", "nothing", "n/a"].contains(doingRaw.lowercased()) {
                doingUpdates[npc.name] = clip(doingRaw, 80)
                if let idx = r.index(npc.id) { r.things[idx].doing = clip(doingRaw, 80) }
            }
            _ = applyPlacement(personID: npc.id, whereText: wStr, sitting: sit, besidePlayer: beside, preferTable: dining, nearAnchor: r.player, tag: "redraw")
            Placer.turn(&r, npc.id, toward: face.isEmpty ? "you" : face)
        }
        if together, let meNow = r.player {
            for npc in companionNPCs where !handledCompanions.contains(npc.id) {
                if RoomGrid.distance(meNow, npc) > 1.6 || (pSit && npc.on == nil) {
                    _ = applyPlacement(personID: npc.id, whereText: "", sitting: pSit, besidePlayer: true, preferTable: dining, nearAnchor: meNow, tag: "redraw")
                    Placer.turn(&r, npc.id, toward: "you")
                }
            }
        }
        publish(r, spot: newSpot, doingUpdates: doingUpdates)

        // Redraw Q4b: Dedicated placement pass for local staff & patrons (now that you & your companion are placed).
        if !localNPCs.isEmpty {
            let localZones = Zone.placementMenu(r, includePeople: false, includeBareWalls: false)
            let localRoster = localNPCs.map { npc -> String in
                let meta = localMetaByName[npc.name.lowercased()]
                let roleTag = meta.map { $0.staff ? "staff: " + $0.role : "patron: " + $0.role } ?? "local"
                let hintTag = (meta?.whereHint ?? "").isEmpty ? "" : "; scene clue: " + meta!.whereHint
                let actTag = npc.doing.isEmpty ? "" : "; doing: " + npc.doing
                return "- " + npc.name + " (" + roleTag + hintTag + actTag + ")"
            }.joined(separator: "\n")
            let q4b = base
                + "ROOM LAYOUT NOW (you & your companion are already placed):\n" + RoomBuilder.layoutSummary(r)
                + "\nLOCAL STAFF & PATRONS TO PLACE:\n" + localRoster
                + "\nPLACES (pick exact strings from this list): " + localZones.joined(separator: "; ")
                + "\nFACES: " + faces.joined(separator: "; ")
                + "\n\nQUESTION: Place EACH person in LOCAL STAFF & PATRONS TO PLACE cleanly in " + r.name + " to match the arrival scene:\n"
                + "- Staff (waiters, bartenders, hosts, shopkeepers) are standing/working (sitting=\"no\") behind the counter/bar or moving near the tables/centre.\n"
                + "- Seated patrons sit (sitting=\"yes\") at distinct tables or seats matching their scene clue (e.g. window patron -> at a window table, corner patron -> at a corner table). Spread patrons across different tables and never put them on top of you.\n"
                + "- Someone walking in or near the entrance stands (sitting=\"no\") at the corner by the door.\n"
                + "Output ONLY one JSON object:\n{\"people\":[{\"name\":\"exact name from LOCAL STAFF & PATRONS TO PLACE\",\"where\":\"exact string from PLACES\",\"sitting\":\"yes or no\",\"facing\":\"one of FACES\"}]}\nThe form:"
            let m4b = await ask("Redraw: where are the staff and patrons?", q4b, JSONGrammar.redrawLocalPositions(people: localNPCs.map(\.name), zones: localZones, faces: faces), 70 + 55 * localNPCs.count)
            guard !Task.isCancelled else { return false }
            let localEntries: [[String: Any]] = ((m4b["people"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
            var handledLocals = Set<UUID>()
            for entry in localEntries {
                let matched = Looks.person(str(entry, "name"), in: localNPCs.map(\.name))
                guard !matched.isEmpty, let npc = r.named(matched), npc.isPerson, !handledLocals.contains(npc.id) else { continue }
                handledLocals.insert(npc.id)
                let meta = localMetaByName[npc.name.lowercased()]
                let isStaff = meta?.staff ?? false
                let wStr = str(entry, "where")
                let sit = !isStaff && (JSONExtract.flag(entry["sitting"]) ?? str(entry, "sitting").lowercased().hasPrefix("y"))
                let face = str(entry, "facing")
                _ = applyPlacement(personID: npc.id, whereText: wStr, sitting: sit, besidePlayer: false, preferTable: dining, isStaff: isStaff, tag: "redraw")
                Placer.turn(&r, npc.id, toward: face.isEmpty ? "the centre" : face)
            }
            publish(r)
        }

        // Redraw Q4c: Fast AI layout sanity check — review the resulting room arrangement against the
        // arrival scene and fix up to 2 clear contradictions (e.g. a window patron at the wrong table,
        // standing staff accidentally seated, or separated companions).
        if !npcList.isEmpty {
            let checkZones = Zone.placementMenu(r, includePeople: false, includeBareWalls: false)
            let q4c = "You double-check a room arrangement against what an arrival scene just described.\n"
                + "THE SCENE (" + r.name + "):\n" + clip(story, 1200)
                + "\n\nCURRENT ROOM ARRANGEMENT:\n" + RoomBuilder.layoutSummary(r)
                + "\nPLACES (for any fix): " + checkZones.joined(separator: "; ")
                + "\nFACES (for any fix): " + faces.joined(separator: "; ")
                + "\n\nQUESTION: Does anyone's current position or sitting/standing posture clearly contradict the scene (for example: someone described at a window table ended up by the door, staff who should be standing/serving are sitting, a seated patron has no table, or companions who arrived together are separated)? If everything looks reasonable, return {\"fixes\":[]}. Otherwise list up to 2 fixes.\n"
                + "Output ONLY one JSON object:\n{\"fixes\":[{\"name\":\"you or exact person name\",\"where\":\"exact string from PLACES\",\"sitting\":\"yes or no\",\"facing\":\"one of FACES\"}]}\nThe form:"
            let rawFixes = await askRaw("Redraw: check the room arrangement", q4c, JSONGrammar.redrawLayoutCheck(people: npcList.map(\.name), zones: checkZones, faces: faces), 140)
            guard !Task.isCancelled else { return false }
            let fixes = Self.parseRedrawLayoutFixes(rawFixes)
            if !fixes.isEmpty {
                for fix in fixes {
                    if Self.isPlayerReference(fix.name, playerName: a0.playerName), let meNow = r.player {
                        newSpot = applyPlacement(personID: meNow.id, whereText: fix.whereText, sitting: fix.sitting, preferTable: dining, tag: "check") ?? newSpot
                        if !fix.facing.isEmpty { Placer.turn(&r, meNow.id, toward: fix.facing) }
                    } else {
                        let matched = Looks.person(fix.name, in: npcList.map(\.name))
                        if !matched.isEmpty, let npc = r.named(matched), npc.isPerson {
                            let isStaff = localMetaByName[npc.name.lowercased()]?.staff ?? false
                            let isComp = arrivedCompanionSet.contains(npc.name.lowercased())
                            _ = applyPlacement(personID: npc.id, whereText: fix.whereText, sitting: fix.sitting && !isStaff, besidePlayer: isComp && together && fix.whereText.lowercased().contains("you"), preferTable: dining, isStaff: isStaff, tag: "check")
                            if !fix.facing.isEmpty { Placer.turn(&r, npc.id, toward: fix.facing) }
                        }
                    }
                }
                publish(r, spot: newSpot)
            }
        }

        publish(r, spot: newSpot, doingUpdates: doingUpdates)
        return true
    }

    fileprivate func furnishRoom(story: String, hintType: String? = nil, hintIndoors: Bool? = nil,
                                 arrivingPeople: [String: Thing] = [:],
                                 arrivedCompanions: Set<String> = []) async {
        // A room is drawn once: only a place with no room yet is laid out, and never again after.
        guard let a0 = adventure, !a0.location.isEmpty,
              !a0.rooms.contains(where: { $0.name.caseInsensitiveCompare(a0.location) == .orderedSame }) else { return }
        let placeName = a0.location
        let roomID = UUID()
        let previous: Room? = a0.room
        let from: String = previous?.name ?? ""
        let fromName = from
        defer { rebuildStep = "" }

        /// Shows the room as it stands, so the map follows each decision. The first show makes it
        /// the player's room (and takes the player out of the one they left).
        func show(_ r: Room, pause: Double = 0.4) async {
            guard var a = adventure else { return }
            if let i = a.rooms.firstIndex(where: { $0.id == roomID }) { a.rooms[i] = r } else {
                for k in a.rooms.indices { a.rooms[k].things.removeAll { $0.kind == .player } }
                a.rooms.append(r)
            }
            a.roomID = roomID
            adventure = a
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
        }
        func ask(_ label: String, _ prompt: String, _ grammar: String, _ tokens: Int) async -> [String: Any] {
            rebuildStep = label
            let q0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: prompt,
                                               options: .init(maxTokens: tokens, temperature: 0.3, repetitionPenalty: 1.1, grammar: grammar))) ?? ""
            noteQ("room", label, raw, since: q0)
            let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
            return JSONExtract.object(plain) ?? Self.salvageJSON(plain)
        }
        func str(_ d: [String: Any], _ k: String) -> String { ((d[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

        let about: String = Cards.placeCard(a0)?.desc ?? ""
        var base = "You lay out a room for an audio story, as a top-down plan. Answer only from the lists given; be true to the story, its time and place."
        base += "\n\nTHE ROOM: " + placeName
        let cleanHint: (roomType: String, indoors: Bool)? = (hintType != nil || hintIndoors != nil)
            ? RoomBuilder.reconcileIndoorOutdoor(place: placeName, roomType: hintType ?? "", indoors: hintIndoors)
            : nil
        if let ch = cleanHint {
            let ioTag = ch.indoors ? " (indoors)" : " (in the open air)"
            base += "\nKIND OF PLACE: " + ch.roomType + ioTag
        }
        if !about.isEmpty { base += "\nWHAT IT IS LIKE: " + clip(about, 240) }
        // The door the player came through, as the last room had it: the new room keeps to that.
        let wayIn = previous?.doors.first(where: { d in
            let to = Zone.short(d.leadsTo).lowercased(), here = Zone.short(placeName).lowercased()
            return !to.isEmpty && (to == here || to.contains(here) || here.contains(to))
        })
        // No door of the last room leads here, so this is another building: the player went out
        // by the last room's way outside (the coast road) and comes in from there. This room's
        // entrance opens onto that road, never straight back into the last room.
        let roomNames = Set(a0.rooms.map { Zone.short($0.name).lowercased() })
        let wayOut = wayIn == nil ? previous?.doors.first(where: { d in
            let to = Zone.short(d.leadsTo).lowercased()
            // (A door reached by stairs leads up or down inside the building, not out.)
            let byStairs = previous?.objects.contains { $0.icon == "stairs" && $0.name.lowercased().contains(to) } ?? false
            return !to.isEmpty && !roomNames.contains(to) && !byStairs
        }) : nil
        if let door = wayIn {
            if !fromName.isEmpty { base += "\nTHE PLAYER CAME FROM: " + fromName }
            base += "\nTHE WAY IN (keep to it): from " + fromName + ", " + door.leadsTo + (door.view.isEmpty ? "" : " (" + door.view + ")")
        } else if let out = wayOut {
            base += "\nTHE PLAYER CAME FROM: " + out.leadsTo + " (outside; they left " + fromName + " some way back)"
            base += "\nTHE WAY IN (keep to it): the entrance of this room opens onto " + out.leadsTo + ". " + fromName + " is another building, not behind any door here."
        } else if !fromName.isEmpty {
            base += "\nTHE PLAYER CAME FROM: " + fromName
        }
        // The set-up's place, premise, and workplace facts belong to the opening room only: a room
        // further on (like stepping outside to a gravel parking lot) must never clone the starting room.
        let baseWorld = a0.setup.world.isEmpty ? clip(a0.bible, 180) : a0.setup.world
        let world = [baseWorld, previous == nil ? a0.setup.place : ""].filter { !$0.isEmpty }.joined(separator: ". ")
        if !world.isEmpty { base += "\nTHE WORLD: " + clip(world, 200) }
        if previous == nil {
            base += "\nTHE PREMISE (keep to it): " + clip(Cards.premise(a0), 400)
            let known = a0.facts.filter { !$0.contains(" uses ") }.suffix(8)
            if !known.isEmpty { base += "\nFACTS (keep to them):\n" + known.map { "- " + clip($0, 140) }.joined(separator: "\n") }
        } else {
            base += "\nNOTE: The player just left " + fromName + " and entered a DIFFERENT place (" + placeName + "). Describe and furnish ONLY " + placeName + " — do NOT copy counters, chairs, food, or indoor fixtures from " + fromName + "."
        }
        base += "\nWHEN: " + Fovea.whenWhere(a0)
        base += "\n\n" + story + "\n\n"

        // 1. The shell.
        let q1 = base + "QUESTION: What is this room's type, and how big would a real one like it be, in metres (true to its time and place: a 1920s speakeasy, a ship's cabin, a cathedral)? Width is west to east, depth is north to south. List its doors (which wall, where each leads, whether you reach it by a door or by stairs up or down, and what lies beyond it: what kind of room or place, and two or three physical things there—no people; one leads back the way the player came) and its windows (windows in the walls only, never skylights; which wall, and what is seen through them; none outdoors). Then one line on the room's air inside: only its smells and ambience (smoky, damp, warm; no people, no action), one on the weather and world outside, and the best background soundscape from SOUNDSCAPES.\nTYPES: " + RoomBuilder.types.joined(separator: "; ") + "\nSOUNDSCAPES: rain_indoors; rain_outdoors; hearth; cafe; ocean; forest; night; city; none\nIndoors, or in the open air (a street, a riverbank, a park, a field, a beach)? In the open air there are no walls and no windows: its doors are just the ways you can go from there.\nOutput ONLY one compact JSON object:\n{\"where\":\"indoors or in the open air\",\"type\":\"one of TYPES\",\"width\":9,\"depth\":7,\"doors\":[{\"wall\":\"north, south, east or west\",\"leads_to\":\"where it goes\",\"by\":\"a door or stairs\",\"beyond\":\"what kind of place it is and two or three physical things there (no people)\"}],\"windows\":[{\"wall\":\"north, south, east or west\",\"view\":\"what is seen\"}],\"inside\":\"its smells and ambience, one line\",\"outside\":\"the weather and world outside, one line\",\"soundscape\":\"one of SOUNDSCAPES\"}\nThe form:"
        let m1 = await ask("How big is this room, in metres?", q1, JSONGrammar.roomShell(types: RoomBuilder.types), 280)
        guard !Task.isCancelled else { return }
        var type = str(m1, "type").lowercased()
        let aiSaidIndoors = (cleanHint?.indoors == true) || (str(m1, "where").lowercased() == "indoors")
        let rawNamedType = RoomBuilder.type(for: placeName)
        // Respect the AI's indoors decision: never override an indoor compartment (e.g. a starship's
        // "Control Deck") into an outdoor sailing-ship deck with a wooden mast and barrels.
        let namedType = (aiSaidIndoors && RoomBuilder.outdoor.contains(rawNamedType)) ? "other" : rawNamedType
        if let ch = cleanHint, RoomBuilder.types.contains(ch.roomType), ch.roomType != "other" {
            type = (ch.roomType == "dining room" && namedType == "restaurant") ? "restaurant" : ch.roomType
        } else if RoomBuilder.types.contains(type), type != "other" {
            if type == "dining room", namedType == "restaurant" { type = "restaurant" }
        } else if namedType != "other" {
            type = namedType
        } else {
            let fallbackType = RoomBuilder.type(for: placeName + " " + about)
            type = (aiSaidIndoors && RoomBuilder.outdoor.contains(fallbackType)) ? "other" : fallbackType
        }
        // Respect the reconciled AI scene-transition indoors/outdoors decision when provided;
        // otherwise check open-air carefully for unclassified places.
        var openAir: Bool
        if let ch = cleanHint {
            openAir = !ch.indoors
        } else {
            openAir = str(m1, "where") == "in the open air"
            if !openAir, !RoomBuilder.outdoor.contains(type), type == "other" {
                let inside = "indoors"
                let outside = "in the open air"
                let ctxLine = about.isEmpty ? clip(story, 180) : clip(about, 160)
                let om = await ask("Indoors or outside?", "THE PLACE: " + placeName + (ctxLine.isEmpty ? "" : " (" + ctxLine + ")")
                                   + "\nQUESTION: Is THE PLACE indoors (inside a building or vehicle) or in the open air (a street, a road, a yard, a park, a shore)?\nCHOICES: " + inside + "; " + outside
                                   + "\nOutput ONLY one JSON object:\n{\"answer\":\"one of CHOICES\"}\nThe form:", JSONGrammar.one("answer", from: [inside, outside]), 40)
                guard !Task.isCancelled else { return }
                if str(om, "answer") == outside { openAir = true }
            }
        }
        let reconciledFinal = RoomBuilder.reconcileIndoorOutdoor(place: placeName + " " + about, roomType: type, indoors: !openAir)
        type = reconciledFinal.roomType
        openAir = !reconciledFinal.indoors
        let tp = RoomBuilder.template(type)
        func metres(_ k: String) -> Int? {
            if let n = m1[k] as? Int { return n }
            if let n = m1[k] as? Double { return Int(n.rounded()) }
            return Int(str(m1, k).filter(\.isNumber))
        }
        let said: (Int, Int)? = metres("width").flatMap { w in metres("depth").map { (w, $0) } }
        let crowd = 1 + a0.whereabouts.filter { $0.here != false }.count + 6
        let expectedBack = Self.expectedEntranceBack(from: from, wayInExists: wayIn != nil, wayOutLeadsTo: wayOut?.leadsTo)
        var r = RoomBuilder.shell(name: placeName, type: type, size: tp.size, from: expectedBack, crowd: crowd, metres: said)
        if let said { r.log.append("size: the model said \(said.0) × \(said.1) m; drawn \(r.width) × \(r.depth) m") }
        r.id = roomID
        r.built = true
        r.inside = Self.echoesPrompt(str(m1, "inside")) ? "" : str(m1, "inside")
        r.outside = Self.echoesPrompt(str(m1, "outside")) ? "" : str(m1, "outside")
        let sc = str(m1, "soundscape").lowercased()
        if AmbientSoundscape.Mood(rawValue: sc) != nil { r.soundscape = sc }
        // Doors and windows, spread along their walls so none overlap.
        var used: [Wall: [Int]] = [:]
        func slot(_ wall: Wall, width: Int) -> Int? {
            let len = r.length(of: wall)
            guard len >= width + 2 else { return nil }
            let taken = used[wall] ?? []
            let order = (1...(len - width - 1)).sorted { abs($0 - len / 2) < abs($1 - len / 2) }
            for at in order where !(at..<(at + width)).contains(where: { i in taken.contains { abs($0 - i) <= 1 } }) {
                used[wall, default: []] += Array(at..<(at + width))
                return at
            }
            return nil
        }
        var doors: [Opening] = []
        // A way up or down the model said is reached by stairs: the stairs go in the room by it.
        var stairWays: [(Wall, String)] = []
        for d in ((m1["doors"] as? [Any]) ?? []).compactMap({ $0 as? [String: Any] }).prefix(3) {
            guard let wall = Wall(rawValue: str(d, "wall").lowercased()), let at = slot(wall, width: 1) else { continue }
            let to = Self.echoesPrompt(str(d, "leads_to")) ? "" : str(d, "leads_to")
            // A door keeps what lies beyond it (in `view`), so the room through it is built from that.
            let beyond = Self.echoesPrompt(str(d, "beyond")) ? "" : str(d, "beyond")
            doors.append(Opening(wall: wall, at: at, leadsTo: to, view: (str(d, "by") == "stairs" ? "up or down stairs: " : "") + beyond))
            if str(d, "by") == "stairs" { stairWays.append((wall, to)) }
        }
        if doors.isEmpty, let at = slot(.south, width: 1) { doors = [Opening(wall: .south, at: at, leadsTo: expectedBack.isEmpty ? "outside" : expectedBack)] }
        if !expectedBack.isEmpty, !doors.isEmpty,
           !doors.contains(where: { $0.leadsTo.caseInsensitiveCompare(expectedBack) == .orderedSame || Self.similar($0.leadsTo, expectedBack) || (wayIn != nil && $0.leadsTo.caseInsensitiveCompare(from) == .orderedSame) }) {
            if doors[0].leadsTo.isEmpty || (wayIn != nil && doors[0].leadsTo.caseInsensitiveCompare(from) != .orderedSame) {
                doors[0].leadsTo = expectedBack
            }
        }
        r.doors = doors
        // If stepping directly from an indoor hub (like The Bridge or The Sunlit Bakery) into a newly
        // built unlisted room with no outdoor street in between, wire a reciprocal door on the hub map too.
        if wayIn == nil, wayOut == nil, let prevID = previous?.id, var a = adventure,
           let pi = a.rooms.firstIndex(where: { $0.id == prevID }) {
            let retWall = r.doors.first(where: { $0.leadsTo.caseInsensitiveCompare(from) == .orderedSame })?.wall
            if RoomBuilder.addReciprocalDoor(&a.rooms[pi], to: placeName, opposite: retWall) {
                adventure = a
            }
        }
        var windows: [Opening] = []
        if !RoomBuilder.outdoor.contains(type) {
            // Only actual ceiling/skylight views are excluded — a normal wall window can look out at "stormy sky" or "stars".
            let skylightWords: Set<String> = ["skylight", "skylights", "overhead", "ceiling", "roof"]
            for w in ((m1["windows"] as? [Any]) ?? []).compactMap({ $0 as? [String: Any] }).prefix(2) {
                guard Set(str(w, "view").lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)).isDisjoint(with: skylightWords),
                      let wall = Wall(rawValue: str(w, "wall").lowercased()), let at = slot(wall, width: 2) else { continue }
                windows.append(Opening(wall: wall, at: at, width: 2, view: Self.echoesPrompt(str(w, "view")) ? "" : str(w, "view")))
            }
        }
        r.windows = windows
        r.log.append("shell: " + r.name + " (" + type + ", \(r.width) × \(r.depth) m, \(doors.count) door" + (doors.count == 1 ? "" : "s")
                     + ", \(windows.count) window" + (windows.count == 1 ? "" : "s") + ")")
        await show(r, pause: 0.6)

        // 2. The things, in one batch: every thing the story names here, each with its sort, kind,
        // how it meets the wall, its length, its stools and who wears it, as one flat array. The
        // grammar holds every value to its list, so the model spends its tokens on the answers.
        let who: [String] = ["nobody", "you"] + a0.cast.filter { !$0.isPlayer }.map(\.name)
        let wallLabels = Self.wallLabels
        // For newly entered rooms of a known template type (indoor OR outdoor like street/garden),
        // lay down the clean template immediately before the reply (fast startup, no bizarre props),
        // then let background `redrawNewScene` enrich the map from what the arrival prose actually paints!
        let useTemplateFast = previous != nil && about.isEmpty && !tp.pieces.isEmpty
        let inventForUnknownRoom = previous != nil && about.isEmpty && !useTemplateFast
        let q2Question = inventForUnknownRoom
            ? "QUESTION: The player just stepped into " + placeName + ", which has not been described yet. Invent 3 to 5 realistic solid pieces of furniture or physical fixtures that genuinely belong in a real " + placeName + " in this era (concrete objects that sit on the floor or ground; never people, walls, floors, ceilings, weather, or smells).\n"
            : "QUESTION: List every thing the story names in this room, at most 7, each once, in the story's own words (two only if the story says there are two): furniture (a staircase or ladder inside the room too), small things on it, and things people wear or carry; plus the one or two pieces of furniture the scene can't do without (a bar to sit at, a bed to sleep in). Leave out lamps, plants, rugs and decoration unless the story names them.\n"
        let q2Parts: [String] = [
            base + "THE ROOM SO FAR: a " + type + ", \(r.width) by \(r.depth) metres.\n",
            q2Question,
            "name: the thing itself, a few plain words (a gramophone, not \"jazz playing on the gramophone\"). Where it is, or what it hangs on or sits in, is never part of its name: \"a brass hat on a hook\" is a brass hat; \"a plant near the aisle\" is a small potted plant. A plant or a small object is never part of the building. A sound, music or a smell is not solid; if the story has a thing making it (music from a gramophone or a radio), list that thing on its own too.\n",
            "For each thing:\n",
            "sort: not solid = a smell, smoke, steam, sound, light, feeling, or stuff like wood, water or dust; body = part of a person (hands, eyes, a smile); building = a wall, window, door, beam or the sky; furniture = big, heavy, or fixed in place on the floor/ground, too big to lift with one hand (a table, a stool, a piano, a bar, a gramophone, a street lamp, a lamp post, a bench, a tree, a newsstand, a staircase or ladder); worn = on someone's body (a dress, glasses, a hat, a ring, a coat); small = picked up with one hand and set on a table, bar or shelf (a glass, a drink, a key, a cloth, a book, a record)\n",
            "kind: furniture only, one of KINDS; small for everything else\n",
            "wall: furniture only, how it meets a wall: free (a dining table); free, space all round (a pool table); against a wall (a dresser, a sofa); against a wall, space in front (a fireplace, a bookcase); against a wall, walkway behind (a bar or shop counter someone works behind); head to a wall (a bed). free for everything else\n",
            "len: its long side in whole metres (1 for small things)\n",
            "stools: for a bar or counter, how many stools customers sit on along it (most have three to six); for a table, how many chairs around it (a kitchen or dining table usually two to six); 0 for everything else\n",
            "who: for worn things, who wears or carries it, from WHO; nobody for everything else\n",
            "KINDS: " + Rules.kinds.joined(separator: "; ") + "\nWHO: " + who.joined(separator: "; "),
            "\nOutput ONLY one compact single-line JSON object (no extra spaces or newlines):\n{\"things\":[{\"name\":\"a short name\",\"sort\":\"one sort\",\"kind\":\"one of KINDS\",\"wall\":\"one wall answer\",\"len\":2,\"stools\":0,\"who\":\"one of WHO\"}]}\nThe form:",
        ]
        let m2: [String: Any]
        if useTemplateFast {
            m2 = [:]
        } else {
            let q2 = q2Parts.joined()
            let askTitle = inventForUnknownRoom ? "What belongs in " + placeName + "?" : "What does the story name in this room?"
            m2 = await ask(askTitle, q2,
                           JSONGrammar.roomEntities(sorts: Self.sortLabels.map(\.1), kinds: Rules.kinds,
                                                    walls: wallLabels.map(\.0), who: who, max: 7), 560)
            guard !Task.isCancelled else { return }
        }
        let castNames = Set(a0.cast.map { $0.name.lowercased() })
        let listed: [[String: Any]] = ((m2["things"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        if !useTemplateFast {
            r.log.append("ask: " + (inventForUnknownRoom ? "what belongs in " + placeName + "?" : "what does the story name here?") + " → " + (listed.isEmpty ? "nothing" : listed.map { str($0, "name") + " (" + str($0, "sort") + ")" }.joined(separator: ", ")))
        }
        var wanted: [Thing] = []
        var worn: [(String, String)] = []
        // Small things (a glass, a tray of coins) go on a surface once the furniture is down.
        var smalls: [String] = []
        var kept: [String] = []
        // How many stools the model gave each bar or counter, by its id.
        var stoolsFor: [UUID: Int] = [:]
        func num(_ d: [String: Any], _ k: String) -> Int {
            if let n = d[k] as? Int { return n }
            if let n = d[k] as? Double { return Int(n.rounded()) }
            return Int(str(d, k).filter(\.isNumber)) ?? 0
        }
        for d in listed.prefix(7) {
            let name = str(d, "name")
            // The same name twice is dropped by code.
            guard name.count >= 3, !Self.echoesPrompt(name), !castNames.contains(name.lowercased()),
                  !kept.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame || Self.similar($0, name) }) else { continue }
            var sort = Self.sortKey(str(d, "sort"))
            // Fixed fixtures (street lamp, bench, counter) are always floor furniture, never held in hands.
            if sort == "small" && !Self.holdable(name) { sort = "furniture" }
            let sortLine: [String: String] = ["not solid": "not an object", "body": "part of a person's body", "building": "part of the building or the sky",
                                              "furniture": "a thing in the room", "worn": "worn or carried by someone", "small": "small, set on a surface"]
            // Anything unreadable counts as small: it can't take a square of floor by mistake.
            let what = sortLine[sort] ?? "small, set on a surface"
            Self.whatIsKnown[name.lowercased()] = what
            r.log.append("ask: what is " + name + "? → " + what)
            guard ["furniture", "worn", "small", ""].contains(sort) else { r.log.append("refuse: " + name + " (" + what + ")"); continue }
            kept.append(name)
            if sort == "worn" {
                let owner = str(d, "who")
                if !owner.isEmpty, owner != "nobody" { worn.append((owner, name)); r.log.append("edit: " + name + " → on " + owner) }
                continue
            }
            var kind = str(d, "kind").lowercased()
            if !Rules.kinds.contains(kind) || kind == "other" { kind = Rules.icon(for: name) }
            // The model's sort decides: furniture (a gramophone) never goes to hands or a shelf
            // because its name happens to match a small kind.
            if sort != "furniture" { smalls.append(name); continue }
            if openAir, RoomBuilder.indoorOnlyIcons.contains(kind) {
                r.log.append("refuse: " + name + " (indoor fixture in open air)")
                continue
            }
            if Rules.rule(kind).small { kind = "other" }
            var t = Thing(kind: .object, name: name, icon: kind)
            let rr = Rules.rule(kind)
            let l = max(1, min(num(d, "len"), max(r.width, r.depth) - 2, 6)), w = max(1, min(min(rr.w, rr.d), 3))
            t.w = max(l, w); t.d = min(l, w)
            if let side = wallLabels.first(where: { $0.0 == str(d, "wall") }) {
                if t.w != t.d || rr.w != rr.d { t.along = side.1 }
                t.space = side.2
                if t.along == "staff" { t.space = "behind" }
                // Against a wall, a long piece is one metre deep (a bar, a dresser).
                if t.along == "staff" || t.along == "flush" { t.d = 1; t.w = max(t.w, 2) }
                r.log.append("ask: how does the " + Zone.short(name) + " meet the wall? → " + Self.wallSideLabel(t.along))
            }
            if Rules.staffed.contains(kind) || kind == "table" { stoolsFor[t.id] = min(max(0, num(d, "stools")), kind == "table" ? 8 : 6) }
            wanted.append(t)
        }
        // A room of this type usually has its centrepiece (a bar's bar, a bedroom's bed): the model
        // says whether this one needs it.
        // Something already listed may be it under another name (a "long mahogany counter" is the
        // bar): the model is asked before a second one is added.
        var leadFound = false
        if let lead = tp.pieces.first, !wanted.contains(where: { $0.icon == lead.icon }) {
            for t in wanted where !Rules.rule(t.icon).small && !Rules.seats.contains(t.icon) {
                let sq = "Is the \"" + t.name + "\" the " + Zone.short(lead.name) + " of this room?"
                let sm = await ask(clip(sq, 70), base + "QUESTION: " + sq + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
                if str(sm, "answer").lowercased().hasPrefix("y") {
                    leadFound = true
                    if let i = wanted.firstIndex(where: { $0.id == t.id }) { wanted[i].icon = lead.icon }
                    r.log.append("ask: is the " + Zone.short(t.name) + " the " + Zone.short(lead.name) + "? → yes")
                    break
                }
            }
        }
        if wanted.isEmpty, !tp.pieces.isEmpty {
            // A newly visited templated room (indoor OR outdoor like a street/garden) hasn't been
            // narrated yet: lay down its clean template immediately, then let background redrawNewScene
            // enrich it from the arrival prose.
            RoomBuilder.furnish(&r, tp.pieces)
            await show(r)
        } else if wanted.isEmpty, !openAir, r.objects.isEmpty {
            // Safety net for an untemplated indoor room ("other") if the model returned no valid solid pieces.
            let minimal: [RoomBuilder.Piece] = [
                .init(name: "a table", icon: "table", zone: .centre),
                .init(name: "a chair", icon: "chair", zone: .beside("a table")),
                .init(name: "a lamp", icon: "lamp", zone: .farCorner),
            ]
            RoomBuilder.furnish(&r, minimal)
            r.log.append("fallback: minimal indoor set placed for untemplated room")
            await show(r)
        } else if !leadFound, let lead = tp.pieces.first, !wanted.contains(where: { $0.icon == lead.icon }) {
            // Asked two ways: one "no" alone doesn't leave a bar without its bar.
            let q1 = "Does this story need " + lead.name + " in this room?"
            let nm = await ask("Does it need " + lead.name + "?", base + "QUESTION: " + q1 + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
            var need = str(nm, "answer").lowercased().hasPrefix("y")
            if !need {
                let q2 = "Would anyone in this story sit at, stand at or work behind " + lead.name + " here?"
                let nm2 = await ask("Would anyone use " + lead.name + "?", base + "QUESTION: " + q2 + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
                need = str(nm2, "answer").lowercased().hasPrefix("y")
            }
            r.log.append("ask: does it need " + lead.name + "? → " + (need ? "yes" : "no"))
            if need { wanted.insert(Thing(kind: .object, name: lead.name, icon: lead.icon), at: 0) }
        }
        // Big furniture first, small things last, so "on the bar" has a bar to go on.
        func rank(_ icon: String) -> Int {
            let rule = Rules.rule(icon)
            return rule.small ? 3 : (Rules.seats.contains(icon) || icon == "lamp" || icon == "plant") ? 2 : icon == "rug" ? 0 : 1
        }
        wanted.sort { rank($0.icon) < rank($1.icon) }

        // 3. Where everything goes, in one batch: a place for each piece from its own list (the
        // room's fixed areas, and beside or on the pieces listed before it). Code checks the rules;
        // whatever can't go where it was put is asked about again, all together, with only the
        // places that keep the rules.
        let storyLine = clip(about.isEmpty ? story : about, 260)
        var brief = "You lay out a room for an audio story, as a top-down plan.\nTHE ROOM: " + placeName + ", a " + type + ", \(r.width) by \(r.depth) metres"
        if !r.doors.isEmpty { brief += "; doors on the " + r.doors.map(\.wall.rawValue).joined(separator: " and ") + " wall" }
        if !r.windows.isEmpty { brief += "; windows on the " + r.windows.map(\.wall.rawValue).joined(separator: " and ") + " wall" }
        brief += ".\nTHE STORY: " + storyLine
        let fixed = Zone.menu(r)
        var menus: [[String]] = []
        for (i, t) in wanted.enumerated() {
            var m = fixed
            for o in wanted.prefix(i) where !Rules.rule(o.icon).small {
                m.append(Zone.beside(Zone.short(o.name)).text)
                if Rules.surfaces.contains(o.icon), !Rules.surfaces.contains(t.icon) { m.append(Zone.on(Zone.short(o.name)).text) }
            }
            menus.append(m)
        }
        var refused: [(Thing, Zone, String)] = []
        if !wanted.isEmpty {
            let lines = wanted.enumerated().map { "\($0.offset + 1) = the " + Zone.short($0.element.name) + ": " + menus[$0.offset].joined(separator: "; ") }
            let q = brief + "\nQUESTION: Where does each thing go, as it would in a real room like this? Each number has its own PLACES.\nPLACES:\n" + lines.joined(separator: "\n")
                + "\nOutput ONLY one JSON object, a place for each number:\n{" + wanted.indices.map { "\"\($0 + 1)\":\"one of its PLACES\"" }.joined(separator: ",") + "}\nThe form:"
            let m = await ask("Where does everything go?", q, JSONGrammar.roomRetry(allowed: menus), 24 + 16 * wanted.count)
            for (i, t) in wanted.enumerated() {
                guard !Task.isCancelled else { return }
                let z = Zone.parse(str(m, String(i + 1))) ?? RoomBuilder.defaultZone(t.icon, in: r)
                let out = Placer.place(&r, t, zone: z)
                if out.placed {
                    r.log.append("place: " + t.name + " → " + z.text)
                    await show(r)
                } else {
                    r.log.append("refuse: " + t.name + " " + z.text + " (" + out.reason + ")")
                    refused.append((t, z, out.reason))
                }
            }
        }
        // The push-back, all together.
        var retry: [(Thing, Zone, [String])] = []
        for (t, z, _) in refused {
            let ok = Placer.allowed(t, in: r)
            if ok.isEmpty {
                Placer.fallback(&r, t, near: z)
                r.log.append("move: " + t.name + " → nearest allowed spot")
            } else {
                retry.append((t, z, ok))
            }
        }
        if !retry.isEmpty {
            r.log.append("ask: where else for " + retry.map { $0.0.name }.joined(separator: ", ") + "?")
            await show(r, pause: 0.3)
            let why = refused.filter { f in retry.contains { $0.0.id == f.0.id } }.map { "The " + Zone.short($0.0.name) + " can't go " + $0.1.text + ", because " + $0.2 + "." }
            let lines = retry.enumerated().map { "\($0.offset + 1) = the " + Zone.short($0.element.0.name) + ": " + $0.element.2.joined(separator: "; ") }
            let q3 = brief + "\nALREADY IN IT: " + r.objects.map(\.name).joined(separator: ", ") + "\n" + why.joined(separator: "\n")
                + "\nQUESTION: Where else does each go?\nPLACES:\n" + lines.joined(separator: "\n")
                + "\nOutput ONLY one JSON object, a place for each number:\n{" + retry.indices.map { "\"\($0 + 1)\":\"one of its PLACES\"" }.joined(separator: ",") + "}\nThe form:"
            let m3 = await ask("Where else do they go?", q3, JSONGrammar.roomRetry(allowed: retry.map(\.2)), 24 + 16 * retry.count)
            for (i, (t, z, ok)) in retry.enumerated() {
                let said = str(m3, String(i + 1))
                if let z2 = Zone.parse(said), ok.contains(said), Placer.place(&r, t, zone: z2).placed {
                    r.log.append("place: " + t.name + " → " + z2.text)
                } else {
                    Placer.fallback(&r, t, near: z)
                    r.log.append("move: " + t.name + " → nearest allowed spot")
                }
                await show(r)
            }
        }

        // Stairs by the way up or down, unless the story's own things already put a staircase here.
        if !r.objects.contains(where: { $0.icon == "stairs" }) {
            for (wall, to) in stairWays.prefix(1) {
                var st = Thing(kind: .object, name: "stairs" + (to.isEmpty ? "" : " to " + Zone.short(to)), icon: "stairs")
                st.owner = nil
                if Placer.place(&r, st, zone: .wall(wall)).placed { r.log.append("place: " + st.name + " → by the " + wall.rawValue + " wall") }
                else { r.log.append("refuse: " + st.name + " (no room by the " + wall.rawValue + " wall)") }
            }
        }
        // Seats along a bar or counter, or round a table: as many as the batch said (the centrepiece
        // added by the template gets its template's own count); the map fits what it can on the open side.
        for table in r.objects where table.icon == "table" && table.on == nil && (table.owner ?? "").isEmpty {
            let said = stoolsFor[table.id] ?? 0
            guard said > 0 else { continue }
            let around = Set(Placer.cells(.at(Zone.short(table.name)), in: r, forPeople: true))
            let already = r.objects.filter { Rules.seats.contains($0.icon) && around.contains(Cell(x: $0.x, y: $0.y)) }.count
            let want = min(max(0, said - already), 2 * max(table.w, table.d) + 2)
            var got = 0
            for _ in 0..<want {
                if Placer.place(&r, Thing(kind: .object, name: "chair", icon: "chair"), zone: .at(Zone.short(table.name))).placed { got += 1 } else { break }
            }
            r.log.append("chairs at the " + Zone.short(table.name) + ": \(said) said" + (already > 0 ? ", \(already) there already" : "") + (got < want ? " (room for \(got))" : ""))
            if got > 0 { await show(r, pause: 0.2) }
        }
        for bar in r.objects where Rules.staffed.contains(bar.icon) && bar.on == nil {
            let said = stoolsFor[bar.id] ?? (bar.icon == "bar" ? 4 : 0)
            guard said > 0 else { continue }
            let atBar = Set(Placer.cells(.at(Zone.short(bar.name)), in: r, forPeople: true))
            let already = r.objects.filter { Rules.seats.contains($0.icon) && atBar.contains(Cell(x: $0.x, y: $0.y)) }.count
            let want = min(max(0, said - already), max(bar.w, bar.d) + 1)
            var got = 0
            for _ in 0..<want {
                let stool = Thing(kind: .object, name: "stool", icon: "stool")
                if Placer.place(&r, stool, zone: .at(Zone.short(bar.name))).placed { got += 1 } else { break }
            }
            r.log.append("stools at the " + Zone.short(bar.name) + ": \(said) said" + (already > 0 ? ", \(already) there already" : "") + (got < want ? " (room for \(got))" : ""))
            if got > 0 { await show(r, pause: 0.2) }
        }
        // 4. The people: where each one is, and who or what they face.
        let myFirst = Cards.first(a0.playerName).lowercased()
        let hereListed: [String] = (adventure ?? a0).whereabouts.filter { w in
            let f = Cards.first(w.name).lowercased()
            return w.here != false && !f.isEmpty && f != myFirst && f != "you"
        }.map { w in Cards.card(for: w, in: a0)?.name ?? w.name }
        // And anyone the opening story itself shows in the room who isn't placed anywhere yet.
        // (For transitions from a previous room, CastMap/settle is authoritative—never pull a
        // left-behind NPC into the new room just because the player said goodbye to them!)
        var here = hereListed
        if previous == nil {
            for c in a0.cast where !here.contains(c.name) && Cards.mentions(c, in: story) {
                here.append(c.name)
            }
        }
        // Everyone here is in the room as far as the story is concerned, before they are placed (so nobody "leaves" while it is drawn).
        if var a = adventure {
            for name in here {
                if let i = a.whereabouts.firstIndex(where: { Cards.card(for: $0, in: a)?.name == name || $0.name == name }) {
                    if a.whereabouts[i].here == false { a.whereabouts[i].here = true; a.whereabouts[i].leftAt = nil; a.whereabouts[i].at = placeName }
                } else {
                    a.whereabouts.append(Whereabout(name: name, at: placeName, here: true, engaged: false))
                }
            }
            adventure = a
        }
        let entry = RoomBuilder.entrance(r, from: from)
        var me = Thing(kind: .player, name: a0.playerName.isEmpty ? "You" : a0.playerName)
        me.x = entry.x; me.y = entry.y; me.on = nil
        me.facing = Facing.toward(dx: r.width / 2 - entry.x, dy: r.depth / 2 - entry.y) ?? .n
        Placer.put(&r, me)
        if !here.isEmpty {
            // One person at a time: with the others or off on their own, sitting or standing (and on
            // what), then where from the places that fit, and who or what they face.
            var faces: [String] = ["you", "the door"]
            if !windows.isEmpty { faces.append("the window") }
            faces += here
            faces += Array(r.objects.filter { !Rules.rule($0.icon).small }.map(\.name).prefix(6))
            var facing: [(UUID, String)] = []
            // Whose things are whose: the model is shown what is already someone else's, so the
            // regular doesn't get the bartender's ledger too (she started acting like a second bartender).
            var claimed: [String: String] = [:]
            for name in here {
                guard !Task.isCancelled else { return }
                let card = a0.cast.first { $0.name == name }
                // Someone who just walked here with you from the previous room arrives standing beside
                // you — never pre-seated across the room or handed freshly invented pocket items.
                let key = name.lowercased()
                let carriedPrev = arrivingPeople[key] ?? previous?.named(name)
                if previous != nil, (carriedPrev?.isPerson == true || arrivedCompanions.contains(key)) {
                    var p = Thing(kind: .person, name: name)
                    p.wearing = (carriedPrev?.wearing.isEmpty == false) ? carriedPrev!.wearing : (card?.wears ?? "")
                    p.holding = carriedPrev?.holding ?? []
                    if let cp = carriedPrev, !cp.backstory.isEmpty { p.backstory = cp.backstory }
                    if let cp = carriedPrev, !cp.feeling.isEmpty { p.feeling = cp.feeling }
                    let anchorName = r.player?.name ?? "you"
                    let note = Placer.placePerson(&r, p, zone: .beside(anchorName), allowSit: false)
                    p = r.thing(p.id) ?? p
                    r.log.append("enter: " + name + " beside you" + (note.isEmpty ? "" : " (" + note + ")"))
                    facing.append((p.id, "you"))
                    await show(r, pause: 0.2)
                    continue
                }
                let workSpots = openAir
                    ? ["nothing"]
                    : ["nothing"] + r.objects.filter { $0.on == nil && !Rules.rule($0.icon).small && $0.icon != "rug" }.map { Zone.short($0.name) }
                var who = name + ((card?.role ?? "").isEmpty ? "" : " (" + Continuity.roleLabel(card!.role) + ")")
                // Where the story itself puts them ("at a corner table with her sketchbook") goes with
                // every question about them (opening room only, never stale spots from another room).
                if previous == nil, let told = (adventure ?? a0).whereabouts.first(where: { $0.name == name })?.at, told.count > 3 {
                    who += ", whom the story puts " + clip(told, 80)
                }
                // And their card ("She sits in a corner, humming"), so posture and things fit it.
                if let d = card?.desc, d.count > 8 { who += " (their card: " + clip(d, 110) + ")" }
                let q = base + "THE ROOM NOW: " + r.objects.map(\.name).joined(separator: ", ") + (r.people.count > 1 ? "; already placed: " + r.people.filter { $0.kind == .person }.map(\.name).joined(separator: ", ") : "") + ".\n"
                    + "QUESTION: About " + who + " as the story opens: are they with the others, or apart on their own (a separate conversation the player can go to)? Are they sitting or standing, and on what (a stool, a chair, a booth, a bench; none if standing)? Do they work behind something here (WORK SPOTS), or nothing? Someone working behind a bar or counter usually stands.\nWORK SPOTS: " + workSpots.joined(separator: "; ") + "\nOutput ONLY one JSON object:\n{\"company\":\"with the others or apart\",\"posture\":\"sitting or standing\",\"seat\":\"what they sit on, or none\",\"works_behind\":\"one of WORK SPOTS\"}\nThe form:"
                let m = await ask("Is " + Cards.first(name) + " with the others, or apart?", q, JSONGrammar.personSetup(work: workSpots), 60)
                var worksBehind = str(m, "works_behind")
                let apart = str(m, "company").lowercased().hasPrefix("apart")
                // A work spot is checked on its own: is this person really staff here, working behind it?
                if !worksBehind.isEmpty, worksBehind != "nothing" {
                    let wq = "As the story opens, is " + who + " standing behind the " + worksBehind + ", working at it, rather than a guest, or somewhere else the story puts them (by a window, at a table)?"
                    let yn = await ask(clip(wq, 70), base + "QUESTION: " + wq + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
                    let staff = str(yn, "answer").lowercased().hasPrefix("y")
                    r.log.append("ask: does " + name + " work behind the " + worksBehind + "? → " + (staff ? "yes" : "no"))
                    if !staff { worksBehind = "nothing" }
                }
                var sitting = str(m, "posture").lowercased().hasPrefix("sit")
                // Standing, and not staff: asked again plainly, since a guest who has settled in for
                // the evening is usually sitting, with a seat under them.
                if !sitting, worksBehind == "nothing" {
                    let sq = "Has " + who + " settled in here for a while, so that they would be sitting down rather than standing?"
                    let sm = await ask(clip(sq, 70), base + "QUESTION: " + sq + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
                    sitting = str(sm, "answer").lowercased().hasPrefix("y")
                    r.log.append("ask: has " + name + " settled in, sitting? → " + (sitting ? "yes" : "no"))
                }
                var seatName = str(m, "seat")
                if ["none", "nothing", ""].contains(seatName.lowercased()) || Self.echoesPrompt(seatName) { seatName = sitting ? "chair" : "" }
                // A seat has to be something to sit on ("a separate conversation…" is not): a chair then.
                let seatKind = Rules.icon(for: seatName)
                if sitting, !Rules.seats.contains(seatKind), !Rules.surfaces.contains(seatKind) { seatName = "chair" }
                // "Sitting on a table" means at one: a chair goes under them and the table beside them.
                var seatTable = ""
                if sitting, Rules.surfaces.contains(Rules.icon(for: seatName)) { seatTable = seatName; seatName = "chair" }
                r.log.append("ask: " + name + " → " + (apart ? "apart" : "with the others") + ", " + (sitting ? "sitting on " + seatName : "standing"))
                await show(r, pause: 0.2)
                // The places that fit: far from everyone already placed when they keep to themselves.
                var menu = Zone.menu(r, people: true)
                if apart {
                    let others = r.people
                    let far = menu.filter { z in
                        guard let zone = Zone.parse(z) else { return false }
                        let c = Placer.centroid(Placer.cells(zone, in: r, forPeople: true))
                        return others.allSatisfy { o in hypot(c.0 - o.centre.x, c.1 - o.centre.y) >= 3 }
                    }
                    if !far.isEmpty { menu = far }
                }
                var z: Zone
                var faceSaid = "you"
                if worksBehind != "nothing", let post = r.named(worksBehind) {
                    z = .behind(post.name)
                    r.log.append("ask: " + name + " works behind the " + Zone.short(post.name))
                } else {
                    let wq = base + "THE ROOM NOW: " + r.objects.map(\.name).joined(separator: ", ") + ".\nQUESTION: Where is " + who + (apart ? ", off on their own" : "") + ", and who or what do they face?\nPLACES: " + menu.joined(separator: "; ") + "\nFACES: " + faces.filter { $0 != name }.joined(separator: "; ") + "\nOutput ONLY one JSON object:\n{\"where\":\"one of PLACES\",\"facing\":\"one of FACES\"}\nThe form:"
                    let wm = await ask("Where is " + Cards.first(name) + "?", wq, JSONGrammar.personPlace(zones: menu, faces: faces.filter { $0 != name }), 50)
                    z = Zone.parse(str(wm, "where")) ?? (apart ? .farCorner : .centre)
                    if !str(wm, "facing").isEmpty { faceSaid = str(wm, "facing") }
                }
                var p = Thing(kind: .person, name: name)
                let note = Placer.placePerson(&r, p, zone: z)
                p = r.thing(p.id) ?? p
                r.log.append("enter: " + name + " " + z.text + (note.isEmpty ? "" : " (" + note + ")"))
                // Sitting with nothing under them: the seat they named goes there with them.
                if sitting, p.on == nil {
                    var seat = Thing(kind: .object, name: seatName, icon: Rules.icon(for: seatName))
                    seat.owner = name
                    if !Rules.seats.contains(seat.icon) { seat.icon = "chair" }
                    seat.x = p.x; seat.y = p.y
                    r.things.append(seat)
                    if let i = r.index(p.id) { r.things[i].on = seat.id }
                    r.log.append("place: " + seatName + " → under " + name)
                }
                if !seatTable.isEmpty {
                    var tb = Thing(kind: .object, name: Cards.first(name) + "'s " + Zone.short(seatTable), icon: Rules.icon(for: seatTable))
                    tb.owner = name
                    let out = Placer.place(&r, tb, zone: .beside(name))
                    if !out.placed { Placer.fallback(&r, tb, near: .beside(name)) }
                    r.log.append(out.placed ? "place: " + tb.name + " → beside " + name : "move: " + tb.name + " → nearest spot to " + name + " (" + out.reason + " beside)")
                }
                // Then, as a person would: what do they have with them, and what would they need
                // close by for it? The things may be ones the story never names; they only need to
                // be near the person who has them.
                // 1. What they have.
                let others = claimed.filter { $0.value != name }.map { $0.key + " (" + Cards.first($0.value) + "'s)" }
                let hq = base + "QUESTION: What is " + who + " doing as the story opens, " + (sitting ? "sitting" : "standing") + ", and what do they have with them for it, in hand or close by? Only their own things, true to who they are and their work, never the tools of someone else's job" + (others.isEmpty ? "" : " (already someone else's: " + others.joined(separator: ", ") + ")") + ". Up to 3 short names of real objects; they may be things the story doesn't name. For each, its sort: small = picked up with one hand (a ledger, tongs, a coin, a sewing kit, a glass); worn = on their body (glasses, a ring, a coat); furniture = big and heavy, on the floor; not solid = a smell, sound, light or feeling.\nOutput ONLY one JSON object:\n{\"things\":[{\"name\":\"a short name\",\"sort\":\"small, worn, furniture or not solid\"}]}\nThe form:"
                // One question: the things and what sort each is, together.
                let hm = await ask("What does " + Cards.first(name) + " have?", hq, JSONGrammar.sortedThings(sorts: ["small", "worn", "furniture", "not solid"], max: 3), 110)
                var has: [String] = []
                for d in ((hm["things"] as? [Any]) ?? []).compactMap({ $0 as? [String: Any] }).prefix(3) {
                    let item = str(d, "name")
                    guard item.count >= 3, !Self.echoesPrompt(item) else { continue }
                    let sort = str(d, "sort").lowercased()
                    let kind: String?
                    switch sort {
                    case "worn": kind = "worn"
                    case "small", "": kind = "thing"
                    default: kind = nil; r.log.append("refuse: " + item + " (" + sort + ", not something they carry)")
                    }
                    if kind != nil { Self.whatIsKnown[item.lowercased()] = kind == "worn" ? "worn or carried by someone" : "small, set on a surface" }
                    if kind != nil { claimed[item.lowercased()] = name }
                    if kind == "worn", let i = r.index(p.id) {
                        let on = r.things[i].wearing
                        if !on.lowercased().contains(item.lowercased()) { r.things[i].wearing = on.isEmpty ? item : on + ", " + item }
                        r.log.append("edit: " + item + " → worn by " + name)
                    } else if kind != nil { has.append(item) }
                }
                r.log.append("ask: what does " + name + " have? → " + (has.isEmpty ? "nothing" : has.joined(separator: ", ")))
                // 2. What they would need close by for it.
                func surfaceNear() -> Thing? {
                    guard let me = r.thing(p.id) else { return nil }
                    // Their own table first; someone else's only when nothing else is in reach
                    // (Hannah's knitting went onto Elias's table beside her own).
                    let near = r.objects.filter { Rules.surfaces.contains($0.icon) && $0.on == nil }
                        .filter { RoomGrid.distance($0, me) < 2.2 }
                    let mine = near.filter { $0.owner == name }, free = near.filter { ($0.owner ?? "").isEmpty }
                    let pool = !mine.isEmpty ? mine : (!free.isEmpty ? free : near)
                    return pool.min { RoomGrid.distance($0, me) < RoomGrid.distance($1, me) }
                }
                let needOptions = ["nothing", "a table", "a desk", "a shelf", "a crate", "a chair", "a stool", "a sofa", "a lamp"]
                let within = surfaceNear().map { "Already within reach: the " + Zone.short($0.name) + ". " } ?? ""
                let nq = base + "THE ROOM NOW: " + r.objects.map(\.name).joined(separator: ", ") + ".\n"
                    + "QUESTION: " + who + " is " + (sitting ? "sitting" : "standing") + (has.isEmpty ? "" : " and has " + has.joined(separator: ", ")) + ". " + within + "What would they need right beside them for it (somewhere to set things down or work, a chair for company), from NEEDS? Someone settled in a place for a while usually has one or two things by them.\nNEEDS: " + needOptions.joined(separator: "; ") + "\nOutput ONLY one JSON object:\n{\"doing\":\"a few words\",\"first\":\"one of NEEDS\",\"second\":\"one of NEEDS\"}\nThe form:"
                // Someone working behind the bar has the bar: no chair or stool for them back there.
                let nm: [String: Any] = worksBehind != "nothing" ? [:] : await ask("What would " + Cards.first(name) + " need?", nq, JSONGrammar.personNeeds(options: needOptions), 50)
                var needs: [String] = []
                for k in ["first", "second"] {
                    // "stool" for "a stool": the answer counts without its article.
                    let said = str(nm, k).lowercased()
                    guard let v = needOptions.first(where: { $0 == said || $0.hasSuffix(" " + said) }) else { continue }
                    if v != "nothing", !needs.contains(v) { needs.append(v) }
                }
                r.log.append("ask: what would " + name + " need? → " + (needs.isEmpty ? "nothing" : needs.joined(separator: ", ")))
                for need in needs {
                    let kind = String(need.dropFirst(2))
                    var t = Thing(kind: .object, name: Cards.first(name) + "'s " + kind, icon: Rules.icon(for: kind))
                    t.owner = name
                    if t.icon == "other" { t.icon = kind }
                    let out = Placer.place(&r, t, zone: .beside(name))
                    r.log.append(out.placed ? "place: " + t.name + " → beside " + name : "refuse: " + t.name + " beside " + name + " (" + out.reason + ")")
                    // A seat beside someone not yet sitting: the model says whether they sit on it.
                    if out.placed, Rules.seats.contains(t.icon), let seat = r.named(t.name), let me = r.thing(p.id), me.on == nil {
                        let sq = "There is now a " + kind + " beside " + who + ". As the story opens, does " + who + " sit on it?"
                        let sm = await ask("Does " + Cards.first(name) + " sit on the " + kind + "?", base + "QUESTION: " + sq + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
                        let sits = str(sm, "answer").lowercased().hasPrefix("y")
                        r.log.append("ask: does " + name + " sit on the " + kind + "? → " + (sits ? "yes" : "no"))
                        if sits, let i = r.index(p.id) {
                            r.things[i].x = seat.x; r.things[i].y = seat.y; r.things[i].on = seat.id
                        }
                    }
                }
                // 3. What they have goes close to them: on the surface in reach, or in their hands.
                // With nothing to set things on, the model says whether they'd hold it all or put
                // it down; down means a table beside them.
                if surfaceNear() == nil, !has.isEmpty {
                    let dq = who + " has " + has.joined(separator: ", ") + ". Would they set some of these down on a table beside them, rather than hold them all in their hands?"
                    let dm = await ask("Would " + Cards.first(name) + " set things down?", base + "QUESTION: " + dq + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
                    let down = str(dm, "answer").lowercased().hasPrefix("y")
                    r.log.append("ask: would " + name + " set things down? → " + (down ? "yes" : "no"))
                    if down {
                        var tb = Thing(kind: .object, name: Cards.first(name) + "'s table", icon: "table")
                        tb.owner = name
                        let out = Placer.place(&r, tb, zone: .beside(name))
                        if !out.placed { Placer.fallback(&r, tb, near: .beside(name)) }
                        r.log.append("place: " + tb.name + " → beside " + name)
                    }
                }
                let rest = surfaceNear()
                for item in has {
                    var mine = Thing(kind: .object, name: item, icon: "small")
                    mine.owner = name
                    if let s = rest, Placer.place(&r, mine, zone: .on(Zone.short(s.name))).placed {
                        r.log.append("place: " + item + " → on the " + Zone.short(s.name))
                    } else if Self.holdable(item), let i = r.index(p.id), r.things[i].holding.count < 2 {
                        r.things[i].holding.append(item)
                        r.log.append("edit: " + item + " → in " + name + "'s hands")
                    }
                }
                if !has.isEmpty || !needs.isEmpty { await show(r, pause: 0.2) }
                facing.append((p.id, faceSaid))
                // Someone apart is not the one the player is dealing with yet.
                if apart, var a = adventure, let k = a.whereabouts.firstIndex(where: { $0.name == name }) {
                    a.whereabouts[k].engaged = false
                    adventure = a
                }
                await show(r)
            }
            for (id, f) in facing where !f.isEmpty { Placer.turn(&r, id, toward: f) }
        }
        // What people wear or carry goes with them, not on the floor.
        for (owner, item) in worn {
            let who: Thing? = owner == "you" ? r.player : r.named(owner)
            guard let t = who, let i = r.index(t.id) else { continue }
            if r.things[i].wearing.isEmpty { r.things[i].wearing = item } else if !r.things[i].wearing.contains(item) { r.things[i].wearing += ", " + item }
        }
        // Small things the story names go on the surface it puts them on, or in someone's hands:
        // one batch, a choice for each.
        let tops = Array(Set(r.objects.filter { Rules.surfaces.contains($0.icon) && $0.on == nil }.map { Zone.short($0.name) })).sorted()
        let hands = r.people.filter { $0.kind == .person }.map { Cards.first($0.name) + "'s hands" }
        let smallOpts = tops + hands
        let smallList = Array(smalls.prefix(6))
        if !smallList.isEmpty, smallOpts.isEmpty { r.log.append("refuse: " + smallList.joined(separator: ", ") + " (nothing to set it on)") }
        if !smallList.isEmpty, !smallOpts.isEmpty, !Task.isCancelled {
            let lines = smallList.enumerated().map { "\($0.offset + 1) = the " + Zone.short($0.element) }
            let oq = "THE ROOM NOW: " + r.objects.map(\.name).joined(separator: ", ") + ".\nQUESTION: Where is each of these as the story opens?\n" + lines.joined(separator: "\n")
                + "\nCHOICES: " + smallOpts.joined(separator: "; ")
                + "\nOutput ONLY one JSON object, one of CHOICES for each number:\n{" + smallList.indices.map { "\"\($0 + 1)\":\"one of CHOICES\"" }.joined(separator: ",") + "}\nThe form:"
            let om = await ask("Where are the small things?", base + oq, JSONGrammar.roomRetry(allowed: smallList.map { _ in smallOpts }), 24 + 14 * smallList.count)
            for (n, item) in smallList.enumerated() {
                let said = str(om, String(n + 1))
                // The model put it in their hands: it goes there (up to three things), not onto the
                // first surface in the room.
                if said.hasSuffix("'s hands"), Self.holdable(item), let p = r.people.first(where: { Cards.first($0.name) + "'s hands" == said }), let i = r.index(p.id), r.things[i].holding.count < 3 {
                    r.things[i].holding.append(item)
                    r.log.append("edit: " + item + " → in " + p.name + "'s hands")
                } else if let top = tops.first(where: { $0 == said }) ?? tops.first,
                          Placer.place(&r, Thing(kind: .object, name: item, icon: "small"), zone: .on(top)).placed {
                    r.log.append("place: " + item + " → on the " + top)
                } else {
                    r.log.append("refuse: " + item + " (no room on any surface)")
                }
            }
        }
        // You start where the opening puts you ("on a stool at the long mahogany bar") — opening room only;
        // when walking into a new room (previous != nil), you arrive standing by the way you came in.
        if previous == nil, let a = adventure, let me = r.player {
            let opening = [a.spot, a.scene].first { !$0.isEmpty } ?? ""
            // Where: read off the opening's own words when they name a thing on the map, or else the
            // model picks from the places.
            var z = Adventure.zone(from: opening, in: r)
            if z == nil, !opening.isEmpty {
                let menu = Zone.menu(r, people: true)
                let om = await ask("Where are you as it opens?", base + "THE ROOM NOW: " + r.objects.map(\.name).joined(separator: ", ") + ".\nTHE OPENING SAYS: " + clip(opening, 200) + "\nQUESTION: Where is the player as the story opens?\nPLACES: " + menu.joined(separator: "; ") + "\nOutput ONLY one JSON object:\n{\"where\":\"one of PLACES\"}\nThe form:", JSONGrammar.one("where", from: menu), 30)
                z = Zone.parse(str(om, "where"))
            }
            if let z {
                let note = Placer.placePerson(&r, me, zone: z)
                r.log.append("move: you → " + z.text + (note.isEmpty ? "" : " (" + note + ")"))
            }
            // Sitting, when the opening has you sit: on the free seat nearest where you are, or a
            // stool brought over. The model says whether you sit.
            if !opening.isEmpty, let meNow = r.player, meNow.on == nil {
                let sq = "THE OPENING SAYS: " + clip(opening, 200) + "\nQUESTION: As the story opens, by the premise and the opening, is the player sitting down?"
                let sm = await ask("Are you sitting as it opens?", base + sq + "\nOutput ONLY one JSON object:\n{\"answer\":\"yes or no\"}\nThe form:", JSONGrammar.one("answer", from: ["yes", "no"]), 24)
                if str(sm, "answer").lowercased().hasPrefix("y") {
                    let taken = Set(r.people.compactMap(\.on))
                    // Never a seat that belongs to someone else (Dolores's chair). The model says which
                    // free seat the premise puts you on ("a window seat"); otherwise the nearest.
                    let free = r.objects.filter({ Rules.seats.contains($0.icon) && !taken.contains($0.id) && ($0.owner ?? "").isEmpty })
                    var picked: Thing? = nil
                    if free.count > 1 {
                        // Each seat with where it is: its nearest wall, and whether a window is there.
                        func whereIs(_ t: Thing) -> String {
                            let gaps: [(Wall, Int, Int)] = [(.west, t.x, t.y), (.east, r.width - 1 - t.x, t.y), (.north, t.y, t.x), (.south, r.depth - 1 - t.y, t.x)]
                            guard let near = gaps.min(by: { $0.1 < $1.1 }) else { return "" }
                            if near.1 > 1 { return "in the middle" }
                            let window = r.windows.contains { $0.wall == near.0 && abs($0.at - near.2) <= 2 }
                            return window ? "by the window" : "by the " + near.0.rawValue + " wall"
                        }
                        let labels = free.enumerated().map { "\($0.offset + 1). " + Fovea.bare($0.element.name) + ", " + whereIs($0.element) }
                        let opts = labels + ["none of these"]
                        let pq = "THE OPENING SAYS: " + clip(opening, 200) + "\nTHE FREE SEATS: " + labels.joined(separator: "; ") + "\nQUESTION: Which of THE FREE SEATS is the player sitting on as the story opens, by the premise and the opening (a window seat, a stool at the bar)?\nOutput ONLY one JSON object:\n{\"seat\":\"one of THE FREE SEATS, or none of these\"}\nThe form:"
                        let pm = await ask("Which seat are you on?", base + pq, JSONGrammar.one("seat", from: opts), 30)
                        if let k = labels.firstIndex(of: str(pm, "seat")) { picked = free[k] }
                    }
                    if let seat = picked ?? free.filter({ RoomGrid.distance($0, meNow) < 2.5 })
                        .min(by: { RoomGrid.distance($0, meNow) < RoomGrid.distance($1, meNow) }), let i = r.index(meNow.id) {
                        r.things[i].x = seat.x; r.things[i].y = seat.y; r.things[i].on = seat.id
                        r.log.append("move: you → on " + Fovea.bare(seat.name))
                    } else {
                        let stool = Thing(kind: .object, name: "stool", icon: "stool")
                        if Placer.place(&r, stool, zone: .beside(meNow.name)).placed, let placed = r.objects.last(where: { $0.icon == "stool" }), let i = r.index(meNow.id) {
                            r.things[i].x = placed.x; r.things[i].y = placed.y; r.things[i].on = placed.id
                            r.log.append("move: you → on a stool")
                        }
                    }
                }
            }
            if let me2 = r.player {
                let staff = r.people.first { p in p.kind == .person && (p.pastMoves.first ?? "").hasPrefix("behind") }
                if let first = staff ?? r.people.first(where: { $0.kind == .person && $0.id != me2.id }) { Placer.turn(&r, me2.id, toward: first.name) }
            }
        }
        r.log = Array(r.log.suffix(80))
        await show(r, pause: 0)
        if let a = adventure { library.save(a) }
    }
}


// MARK: - For the overnight tests

extension StoryEngine {
    /// Waits for the rebuild after the last reply to finish, so the tests read the world only once
    /// it has caught up (a person playing slowly would see the same).
    func settle() async {
        if let job = memoryJob { await job.value }
    }
    /// Every model question asked in this story so far ("[turn 3 · rebuild] Is anyone new here? → {...}").
    var questionsAsked: [String] { questionLogFor == adventure?.id ? questionLog : [] }
    /// How many entries the trace (the Live log) holds, and the entries from a point on.
    var traceCount: Int { traceFor == adventure?.id ? traceLog.count : 0 }
    func traceEntries(from i: Int) -> [String] { traceFor == adventure?.id ? Array(traceLog.dropFirst(max(0, i))) : [] }
}
