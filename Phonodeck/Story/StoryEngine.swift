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
    /// The look heard the player move within the room this turn ("I walk over to Dolores").
    private var walkedThisTurn = false
    /// Someone here whom the player's message, told about them and not about the player, shows
    /// leaving ("The poet says goodnight, puts on a coat and leaves"). The player stays, and after the
    /// reply that person goes off the map.
    private var leaverThisTurn = ""
    /// Someone who had gone out and whom the player's message brings back in ("The young apprentice
    /// comes back in, having forgotten something"): back on the map before the reply.
    private var returnerThisTurn = ""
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

    /// Read replies aloud as they are written.
    var narrate: Bool { didSet { UserDefaults.standard.set(narrate, forKey: "narrate") } }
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
        adventure = a
        undoSnapshot = nil
        refreshVocabulary()
        error = nil
        // Get the storyteller into memory now, so the first reply isn't a long silent wait.
        busy = true
        resuming = true
        currentTask = Task {
            do { try await llm.load() } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            guard !Task.isCancelled else { return }
            busy = false
            resuming = false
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
        currentTask?.cancel()
        interruptedTurn = nil
        narrator.stop()
        dictation.stop()
        streaming = ""
        pendingInput = nil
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
        let two = Self.doThenSay
        let cue: ComputerSounds.Cue = two && saying ? .say : .listen
        Task { await dictation.start(cue: cue, allowEmpty: two) }
    }

    /// Settings > Hands-free > Do, then say (on unless turned off): each spoken turn comes in two
    /// parts, each with its own chirp. First what you do, then what you say.
    static var doThenSay: Bool { UserDefaults.standard.object(forKey: "doThenSay") as? Bool ?? true }
    /// Hands-free, between the two parts: what you do has been heard; now what you say.
    private(set) var saying = false
    private var didPart = ""
    /// The two parts of the turn just sent, kept apart for the whole turn: what the player did
    /// (a silent action: the only part that can move them, turn them or pick things up) and what
    /// they said aloud (words to the person they face, never an action).
    private var pendingParts: (did: String, said: String)?
    private var partsThisTurn: (did: String, said: String)?

    /// What the microphone heard, hands-free. With Do, then say, the first part is held and the
    /// microphone opens again (a different chirp) for the words; then both go as one turn, the
    /// action plainly and the words in quotes, so it is clear which is which.
    func heard(_ text: String) {
        guard handsFree, Self.doThenSay else { send(text.trimmingCharacters(in: .whitespacesAndNewlines)); return }
        part(text)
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
        pendingParts = (act, words)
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
            currentTask = Task {
                defer { busy = false; stage = ""; thinkingSince = nil }
                do { try await llm.load() } catch {
                    self.error = error.localizedDescription
                    ComputerSounds.shared.stopHum()
                    return
                }
                guard !Task.isCancelled else { return }
                let opening = Prompts.openingInstruction(simulator: e.simulator, short: ready.isShort)
                await runTurn(input: opening, hidden: true)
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
        currentTask = Task {
            defer { busy = false; stage = "" }
            do { try await llm.load() } catch {
                self.error = error.localizedDescription
                ComputerSounds.shared.stopHum()
                building = false
                forge.abort()
                return
            }
            guard !Task.isCancelled else { return }

            var a = Adventure(setup: e, title: e.title.isEmpty ? "Untitled" : e.title, minutes: max(5, e.minutes))
            a.playerName = player.name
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
            forge.reach(forge.stages.count - 1)

            var told = ending?.recap ?? ""
            if told.count <= 40 { told = ((plan?["recap"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            let opening = source.map { Prompts.continueOpening(link: link, recap: told.count > 40 ? clip(told, 700) : recap(of: $0),
                                                               ending: $0.transcript.last(where: { $0.role == .gm })?.text ?? "",
                                                               simulator: e.simulator, short: a.isShort) }
                ?? Prompts.openingInstruction(simulator: e.simulator, short: a.isShort)
            await runTurn(input: opening, hidden: true)
            building = false
            forge.close()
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
        a.facts = Array(a.facts.prefix(14))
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
        // The map of the room you come back to still holds whoever you left there: they count as
        // here even when their note of where they were left was lost. (Nov 27: back in the Great
        // Room, the lodge owner was still on its map but missing from who is here.)
        let stored = a.rooms.first { $0.name.caseInsensitiveCompare(a.location) == .orderedSame }
            ?? a.rooms.first { Continuity.names(place: $0.name, in: a.location) && Continuity.names(place: a.location, in: $0.name) }
        for i in a.whereabouts.indices where a.whereabouts[i].here == false && a.whereabouts[i].at != "gone out" {
            let at = a.whereabouts[i].leftAt ?? ""
            let leftHere = !at.isEmpty && (at.caseInsensitiveCompare(a.location) == .orderedSame || Continuity.names(place: at, in: a.location))
            let onMap = at.isEmpty && stored?.named(a.whereabouts[i].name)?.isPerson == true
            guard leftHere || onMap else { continue }
            a.whereabouts[i].here = true
            a.whereabouts[i].engaged = false
            a.whereabouts[i].leftAt = nil
            back.append(a.whereabouts[i].name)
        }
        return back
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
        out.append("Model: \(modelLabel) · Voice: \(narrator.voiceSummary) · Character voices: \(VoiceCast.enabled ? "on" : "off")")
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
            let spot: String = w.map { ", " + Continuity.placed($0.at) } ?? ""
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
        let here = Cards.props(a)
        if !here.isEmpty { out.append("- Props here: " + here.joined(separator: "; ")) }
        if !a.facts.isEmpty { out += ["", "## Facts on file (\(a.facts.count); each reply gets only the ones it needs)"] + a.facts.map { "- " + $0 } }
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
        dictation.stop()
        dictation.clear()
        if Self.soundsLikeCrisis(input) { showSupport = true }
        busy = true
        pendingInput = input   // shown at once, while the Game Master finishes its review
        currentTask = Task {
            defer { busy = false; pendingInput = nil }
            await runTurn(input: input, hidden: false)
        }
    }

    /// Words that may mean the player themselves is thinking of suicide or self-harm (not a
    /// character in the story): "I want to kill myself", "I don't want to live anymore".
    static func soundsLikeCrisis(_ text: String) -> Bool {
        let p = #"(?i)\b(suicid\w*|kill(ing)? myself|hurt(ing)? myself|harm(ing)? myself|cut(ting)? myself|self[- ]harm\w*|end(ing)? (it all|my life|my own life)|take my (own )?life|want(ed)? to die|wish i (was|were) dead|better off dead|(don'?t|do not) want to (live|be alive|exist|be here)( any ?more)?|no reason to live|i can'?t go on (like this|any ?more))\b"#
        return text.range(of: p, options: .regularExpression) != nil
    }

    /// Back in the foreground: a reply that was cut off by leaving the app is written again.
    func resumeAfterBackground() {
        guard let t = interruptedTurn, adventure != nil, !busy else { return }
        interruptedTurn = nil
        busy = true
        currentTask = Task {
            defer { busy = false }
            await runTurn(input: t.input, hidden: t.hidden, forceFinal: t.forceFinal)
            if t.hidden { building = false; forge?.close() }
        }
    }

    /// Asks the Game Master to wrap up now, with a final reply.
    func endNow() {
        guard var a = adventure, !a.ended, !busy else { return }
        a.minutes = max(1, Int(a.elapsed / 60))
        a.left = 0
        adventure = a
        busy = true
        currentTask = Task {
            defer { busy = false }
            await runTurn(input: "(The player wants to end the story now. Bring it to its ending in this reply.)", hidden: false, forceFinal: true)
        }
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

    /// Kept free in every prompt, because token counts here are estimates.
    static let safetyTokens = 96
    /// A talk turn's word-for-word history: the last 14 messages (7 full exchanges), up to ~1,600 tokens.
    /// Older turns with that partner are folded into `Adventure.talkSummary` by the rebuild.
    static let talkWindow = 14
    static let talkWindowTokens = 1600
    /// In-room physical turns still keep up to 10 messages so picking up a glass or shifting seats
    /// never wipes out the conversation.
    static let roomWindow = 10
    /// The most the rules, bible and briefing can be squeezed (see `systemPrompt` and `briefingText`).
    static let tightest = 3
    /// Shown in the story export, so a playthrough can be matched to the code that ran it.
    static let build = "build 2026-11-28-guided-inquiry"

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

    /// Read, question 1: who the player turns to, where they go, and up to three lookups, all
    /// picked from what exists. Nil when the model gave nothing usable (code then settles the
    /// scene on its own).
    private func lookPlayer(_ a: Adventure, input: String, context: String) async -> PlayerRead? {
        let cast = a.cast.map(\.name)
        let here = a.location
        let places = a.places.filter { $0.caseInsensitiveCompare(here) != .orderedSame }.suffix(5).map { $0 }
        let menu = Cards.menu(a, input: input)
        let goal: String = a.setup.goal.isEmpty ? "" : "\nWHAT THE PLAYER CAME FOR: " + clip(a.setup.goal, 200)
        let prompt = context + goal + "\n\n" + Prompts.lookQuestion + "\nThe form:"
        let grammar = JSONGrammar.look(cast: cast, places: places, cards: menu, people: cast)
        let q0 = Date()
        let reply = (try? await llm.complete(system: nil, prompt: prompt,
                                             options: .init(maxTokens: 280, temperature: 0.2, repetitionPenalty: 1.1, grammar: grammar))) ?? ""
        noteQ("turn", "What did the player do? (the look)", reply, since: q0)
        guard let got = JSONExtract.object(reply) ?? Optional(Self.salvageJSON(reply)), !got.isEmpty else { return nil }
        var m = JSONExtract.plainKeys(got)
        func s(_ k: String) -> String { JSONExtract.text(m[k]) }
        var read = PlayerRead()
        // Whatever came back is matched to what exists; anything else is "nobody" or "staying".
        // Names are read loosely: the first or last name, "the" or a title, a comma and a role.
        let to = s("to").lowercased()
        read.to = Looks.person(to, in: cast)
        // Words alone (no action part): spoken to who the player already faces. Nothing moves,
        // turns, or is picked up or put down; only the ACTION part can do that.
        if let p = partsThisTurn, p.did.isEmpty {
            if let now = Fovea.facing(a).first.flatMap({ w in cast.first { $0.caseInsensitiveCompare(w.name) == .orderedSame } }) { read.to = now }
            for k in ["going", "new_place", "spot", "takes", "puts_down", "body"] { m[k] = "" }
        }
        let also = Looks.person(s("also_to"), in: cast)
        let alsoDiff = also.caseInsensitiveCompare(read.to) == .orderedSame || also.caseInsensitiveCompare(Looks.person(to, in: cast)) == .orderedSame ? "" : also
        if !alsoDiff.isEmpty {
            let groupCue = input.range(of: #"(?i)\b(both|everyone|everybody|all of (you|them)|you two|you guys|y'all|folks|either of you)\b"#, options: .regularExpression) != nil
            let mentionsAlso = a.lore.first { !$0.isPlayer && $0.name.caseInsensitiveCompare(alsoDiff) == .orderedSame }
                .map { Cards.mentions($0, in: input) || Self.addresses($0, in: input) } ?? false
            read.alsoTo = (groupCue || mentionsAlso) ? alsoDiff : ""
        } else {
            read.alsoTo = ""
        }
        let going = s("going")
        if Looks.bare(going) == "somewhere new" { read.going = "somewhere new" }
        else { read.going = Looks.place(going, in: places) }
        let named = s("new_place")
        if read.going == "somewhere new", named.count > 2, !Self.echoesPrompt(named) { read.newPlace = Self.ownPlace(named) }
        let takes = s("takes")
        func field(_ k: String) -> String {
            let v = s(k)
            return v.count > 2 && !Self.echoesPrompt(v) && !["nothing", "none", "empty", "n/a", "no change", "staying"].contains(v.lowercased()) ? v : ""
        }
        read.takes = field("takes")
        read.putsDown = field("puts_down")
        read.spot = field("spot")
        read.tells = field("tells")
        // "I introduce myself" with no name in it: a name the read came up with that the player
        // never said is no detail of theirs (the form once made everyone "Simon").
        if let r = read.tells.range(of: #"(?i)\bname is\s+([A-Za-z'-]+)"#, options: .regularExpression) {
            let name = read.tells[r].split(separator: " ").last.map(String.init) ?? ""
            if !name.isEmpty, input.range(of: "\\b" + NSRegularExpression.escapedPattern(for: name) + "\\b", options: [.regularExpression, .caseInsensitive]) == nil {
                read.tells = ""
            }
        }
        read.body = field("body")
        read.feels = field("feels")
        read.goalStep = field("goal_step")
        for k in ["avoids", "gets_up", "needs", "asks_room", "skips_hours", "weather"] {
            if let v = Self.plainValue(m[k]) { read.plan[k] = v }
        }
        // The grammar asks for "look"; a model that ignores grammars wrote "lookup" (Nov 26: the
        // "who is here" and "where is Dolores" asks were lost that way, and with them the room).
        read.looks = Self.readLooks(m, menu: menu, cast: cast)
        return read
    }

    /// Read, question 2: the moment, planned from what was looked up.
    private func planPlayer(_ a: Adventure, input: String, context: String, looked: [Looks.Answer], into read: inout PlayerRead) async {
        var prompt = context
        let lines: [String] = looked.filter { !$0.lines.isEmpty }.map { "- " + $0.look.text + ": " + clip($0.text, 400) }
        prompt += "\n\nWHAT YOU LOOKED UP (from the app; an answer never contradicts it):\n" + (lines.isEmpty ? "- nothing" : lines.joined(separator: "\n"))
        let asked = Self.asks(input)
        prompt += "\n\n" + Prompts.planQuestion
        if asked { prompt += "\nTHE PLAYER ASKED SOMETHING: \"answer\" must not be empty. Give the real answer, plainly: a reason, a yes or no, a name, a number. It is what the person asked would say, about what the story already shows (what they are doing, what is around), true to the time and place." }
        prompt += "\nThe form:"
        let q0 = Date()
        let reply = (try? await llm.complete(system: nil, prompt: prompt,
                                             options: .init(maxTokens: 200, temperature: 0.2, repetitionPenalty: 1.1, grammar: JSONGrammar.plan(asked: asked)))) ?? ""
        noteQ("turn", "The plan", reply, since: q0)
        let m = JSONExtract.plainKeys(JSONExtract.object(reply) ?? Self.salvageJSON(reply))
        func s(_ k: String) -> String { JSONExtract.text(m[k]) }
        read.answer = Self.echoesPrompt(s("answer")) || Self.outOfTime(s("answer"), a) ? "" : clip(s("answer"), 260)
        // The plan left a question unanswered (a model that ignores grammars, or an answer too
        // vague to use): one short question asks for the answer alone.
        if asked, read.answer.count < 6 || Self.vagueAnswer(read.answer) {
            let q: String = prompt.components(separatedBy: Prompts.planQuestion).first ?? context
            let ask: String = q + "\n\nQUESTION: The player asked: \"" + clip(input, 300) + "\". What plain, concrete answer does the person they asked give, in one short sentence? Never vague, never a riddle, never the player's own words. {\"answer\":\"one short sentence\"}\nThe form:"
            let q0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: ask,
                                               options: .init(maxTokens: 80, temperature: 0.2, repetitionPenalty: 1.1, grammar: JSONGrammar.text("answer", chars: 200)))) ?? ""
            noteQ("turn", "What is the answer?", raw, since: q0)
            let am = JSONExtract.plainKeys(JSONExtract.object(raw) ?? Self.salvageJSON(raw))
            let got: String = JSONExtract.text(am["answer"])
            if got.count >= 6, !Self.echoesPrompt(got), !Self.vagueAnswer(got), !Self.outOfTime(got, a) { read.answer = clip(got, 260) }
        }
        read.beat = Self.echoesPrompt(s("beat")) ? "" : clip(s("beat"), 260)
        read.does = Self.echoesPrompt(s("does")) ? "" : clip(s("does"), 200)
        // The restated action must be the player's own words: one that adds what they didn't say
        // ("You tell her your name is Clara") is dropped, and the message itself is used.
        let castWords: String = a.cast.map { $0.name + " " + $0.role }.joined(separator: " ")
        let ownText: String = input + " you yourself ask asks tell tells say says " + castWords
        let own = Continuity.wordSet(ownText)
        // A name the player didn't say this turn is never put in their mouth.
        let myFirst: String = Cards.first(a.playerName).lowercased()
        let namesMe = myFirst.count > 1 && Continuity.wordSet(read.does).contains(myFirst) && !Continuity.wordSet(input).contains(myFirst)
        if !read.does.isEmpty, namesMe || !Continuity.grounded(read.does, in: own, share: 0.65) {
            read.dropped = "does not match the message: " + read.does
            read.does = ""
        }
        if read.beat.isEmpty, read.dropped.isEmpty { read.dropped = "empty" }
        // A beat lifted from the reply before would make the storyteller say it twice.
        if let last = a.transcript.dropLast().last(where: { $0.role == .gm }), read.beat.count > 20 {
            let b = PresenceFilter.key(read.beat)
            var lifted = false
            for sentence in PresenceFilter.sentences(last.text) {
                let k = PresenceFilter.key(sentence)
                if k == b || (k.count > 30 && (k.contains(b) || b.contains(k))) || Self.similar(sentence, read.beat) { lifted = true; break }
            }
            if lifted { read.beat = ""; read.dropped = "copied from the last reply" }
        }
    }

    /// Parses the AI scene-transition director's JSON flexibly (MLX ignores GBNF grammars) and
    /// enforces hard invariants: never move to the room you're already in, never let a "return"
    /// invent an unvisited room (promote to `.newPlace`), and map `with_you` to real present cast.
    static func parseSceneTransition(_ raw: String, currentLocation: String, visitedPlaces: [String], presentPeople: [String]) -> SceneTransition? {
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
        let junkPlaces: Set<String> = ["", "stay", "stays", "staying", "here", "none", "no", "empty", "n/a", "somewhere new", "current", "current scene"]
        if junkPlaces.contains(place.lowercased()) || Self.echoesPrompt(place) { place = "" }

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
            if indoors == nil, !roomType.isEmpty, roomType != "other" {
                indoors = !RoomBuilder.outdoor.contains(roomType)
            }
        }

        var companions: [String] = []
        let rawList: [String]
        if let arr = m["with_you"] as? [Any] {
            rawList = arr.compactMap { ($0 as? String)?.trimmingCharacters(in: trim) }
        } else {
            let single = JSONExtract.text(m["with_you"])
            rawList = single.isEmpty ? [] : single.components(separatedBy: CharacterSet(charactersIn: ",;")).map { $0.trimmingCharacters(in: trim) }
        }
        for entry in rawList where !entry.isEmpty && !["nobody", "none", "alone", "no one"].contains(entry.lowercased()) {
            let matched = Looks.person(entry, in: presentPeople)
            if !matched.isEmpty, !companions.contains(where: { $0.caseInsensitiveCompare(matched) == .orderedSame }) {
                companions.append(matched)
            }
        }

        let togetherFlag = JSONExtract.flag(m["together"]) ?? JSONExtract.text(m["together"]).lowercased().hasPrefix("y")
        let together = togetherFlag && !companions.isEmpty

        return SceneTransition(mode: mode, place: place, roomType: roomType, indoors: indoors, companions: companions, together: together)
    }

    /// Preserves the full reply when within `max` characters; if longer, keeps a brief lead plus
    /// the full tail so scene arrivals and final positions/people are never truncated away.
    static func replyWindow(_ text: String, max limit: Int = 3200) -> String {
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

    /// Parses the Step-1 unbiased stay/leave gate (`{"action":"stay"|"leave"}`).
    static func parseLeavingCheck(_ raw: String) -> Bool {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        guard let got = JSONExtract.object(plain) ?? Optional(Self.salvageJSON(plain)), !got.isEmpty else { return false }
        let m = JSONExtract.plainKeys(got)
        let val = JSONExtract.text(m["action"] ?? m["answer"] ?? m["move"]).lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return val == "leave" || val == "leaves" || val == "leaving" || val == "yes"
    }

    /// Step 1 of Scene Transitions: one tiny, unbiased AI stay-or-leave decision (~12 tokens).
    /// Deliberately omits the 24-venue TYPES menu and destination fields so a small model is
    /// never primed to invent a building (e.g. "The Schoolhouse") when walking over to someone
    /// already sitting in the current room. Only when this returns `true` does Step 2
    /// (`decideSceneTransition`) run to pick destination, room type, and companions.
    private func isLeavingPlace(_ a: Adventure, input: String) async -> Bool {
        let me = Cards.first(a.playerName).lowercased()
        let presentLines: [String] = a.whereabouts.compactMap { w in
            let f = Cards.first(w.name).lowercased()
            guard w.here != false, !f.isEmpty, f != me, f != "you" else { return nil }
            let c = Cards.card(for: w, in: a)
            let name = c?.name ?? w.name
            let role = (c?.role ?? "").isEmpty ? "" : " (\(Continuity.roleLabel(c!.role)))"
            let spot = Fovea.gridSpot(a, name).map { " — " + Fovea.clip($0, 65) } ?? " — right here in \(a.location)"
            return "- " + name + role + spot
        }
        let peopleBlock = presentLines.isEmpty ? "- (nobody else)" : presentLines.joined(separator: "\n")
        let exits = (a.room?.doors ?? []).map(\.leadsTo).filter { !$0.isEmpty }
        let exitsLine = exits.isEmpty ? "(none listed)" : exits.joined(separator: "; ")

        let prompt = """
        You decide whether the player stays in the current place or physically leaves for a different place.

        CURRENT PLACE: \(a.location)
        PEOPLE RIGHT HERE IN \(a.location):
        \(peopleBlock)
        EXITS FROM HERE: \(exitsLine)

        THE PLAYER'S MESSAGE: \(clip(input, 360))

        QUESTION: Does the player ACTUALLY LEAVE \(a.location) right now to go to another place or building, or do they STAY in \(a.location)?
        - "stay": walking over to, sitting near, eating with, handing something to, or talking to ANYONE listed in PEOPLE RIGHT HERE (even if their role mentions a building, like "the town schoolteacher" or "the bartender"); looking around; or merely asking/inviting someone about going somewhere later without leaving yet.
        - "leave": the player physically exits \(a.location) right now (going out a door, stepping onto the street, heading back to a previous place, or entering another building).

        Output ONLY one JSON object:
        {"action":"stay or leave"}
        The form:
        """
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(
                maxTokens: 20,
                temperature: 0.1,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.one("action", from: ["stay", "leave"])
            )
        )) ?? ""
        noteQ("turn", "Are you leaving \(a.location)?", raw, since: q0)
        guard !Task.isCancelled else { return false }
        return Self.parseLeavingCheck(raw)
    }

    /// Step 2 of Scene Transitions (runs ONLY after `isLeavingPlace` confirms the player is leaving):
    /// decides whether they are returning to a visited place or entering a new place, its room
    /// type, indoors/outdoors, who comes along, and whether you move together.
    private func decideSceneTransition(_ a: Adventure, read: PlayerRead?, input: String) async -> SceneTransition? {
        let me = Cards.first(a.playerName).lowercased()
        let presentCards: [LoreEntry] = a.whereabouts.filter { w in
            let f = Cards.first(w.name).lowercased()
            return w.here != false && !f.isEmpty && f != me && f != "you"
        }.compactMap { Cards.card(for: $0, in: a) }
        let presentNames = presentCards.map(\.name)
        func label(_ c: LoreEntry) -> String {
            c.name + (c.role.isEmpty ? "" : " (" + Continuity.roleLabel(c.role) + ")")
        }
        let talkingCards = presentCards.filter { c in
            a.whereabouts.first(where: { $0.name.caseInsensitiveCompare(c.name) == .orderedSame })?.engaged == true
        }
        let backgroundCards = presentCards.filter { c in
            !talkingCards.contains(where: { $0.id == c.id })
        }
        let talkingLine = talkingCards.isEmpty ? "(nobody)" : talkingCards.map(label).joined(separator: "; ")
        let backgroundLine = backgroundCards.isEmpty ? "(nobody)" : backgroundCards.map(label).joined(separator: "; ")

        // Previously visited rooms, newest first, NEVER including the current room.
        // Framed clearly as "return ONLY if explicitly going back" so the model never snaps a new
        // destination (like "We enter the restaurant") back to an earlier room (like the bookshop).
        var visited: [String] = []
        let recentFrames = a.frames.reversed().map(\.place)
        for p in recentFrames + a.rooms.map(\.name) {
            let clean = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.caseInsensitiveCompare(a.location) != .orderedSame,
                  !visited.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) else { continue }
            visited.append(clean)
        }
        let visitedLine = visited.isEmpty ? "(none)" : visited.joined(separator: "; ")
        let recentGM = a.transcript.last(where: { $0.role == .gm })?.text ?? ""
        let recentBlock = recentGM.isEmpty ? "" : "\nRECENT STORY:\n" + String(recentGM.suffix(650))

        let prompt = """
        You direct scene changes in an interactive audio story. Decide where the next moment takes place.

        CURRENT SCENE: \(a.location)
        CURRENTLY TALKING WITH: \(talkingLine)
        IN THE BACKGROUND (ALREADY HERE in \(a.location), just not in your conversation yet): \(backgroundLine)
        PREVIOUSLY VISITED PLACES (for "return" ONLY): \(visitedLine)\(recentBlock)

        THE PLAYER NOW SAYS: \(clip(input, 360))

        QUESTION: Where does the next moment take place?
        - "stay": The player stays in \(a.location). Walking over to, sitting by, handing something to, or talking to ANY person listed in CURRENTLY TALKING WITH or IN THE BACKGROUND is ALWAYS "stay"—even if their role mentions a building (e.g., walking over to "the town schoolteacher" who is sitting right here in \(a.location) is "stay", NEVER "new" to a schoolhouse!). Asking or inviting someone about going out without actually going yet is also "stay".
        - "return": ONLY when the player explicitly goes BACK to one of PREVIOUSLY VISITED PLACES (e.g. "let's head back inside", "I go back to the bookshop"). NEVER choose "return" when entering a new kind of place (a restaurant, café, shop, bar, bakery, street) that is not on PREVIOUSLY VISITED PLACES.
        - "new": ONLY when the player explicitly leaves \(a.location) right now for a NEW place not in PREVIOUSLY VISITED PLACES (e.g. stepping out through a door to the street, or entering a corner restaurant, café, bakery, or shop for the first time). Give it a short, natural name (1-4 words, e.g. "The Corner Restaurant", "Rain-slicked street", "Le Caveau"), pick its type from TYPES (use "restaurant" for a restaurant/bistro), and say whether it is indoors ("yes" or "no").

        Also decide:
        - "with_you": ONLY the people who actually leave \(a.location) WITH the player right now ([] if going alone or staying). When the player says singular "her"/"him", "take her hand", "we", or "let's go" while talking with someone, that means ONLY the person in CURRENTLY TALKING WITH. Someone IN THE BACKGROUND stays behind in \(a.location) UNLESS the player explicitly invites or names them (e.g. "both of you", "all of us", "come along too", or calling them by name/role).
        - "together": "yes" if the player and companion(s) are moving right beside each other (holding hands, arm-in-arm, walking closely together); otherwise "no".

        TYPES: \(RoomBuilder.types.joined(separator: "; "))

        Output ONLY one JSON object:
        {"move":"stay, return, or new","place":"exact name from PREVIOUSLY VISITED PLACES if return; short 1-4 word name if new; empty if stay","type":"one of TYPES if new; empty otherwise","indoors":"yes or no if new; empty otherwise","with_you":["exact names of who actually comes along"],"together":"yes or no"}
        The form:
        """
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(
                maxTokens: 120,
                temperature: 0.1,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.sceneTransition(types: RoomBuilder.types, people: presentNames)
            )
        )) ?? ""
        noteQ("turn", "Where does the next scene take place?", raw, since: q0)
        guard !Task.isCancelled else { return nil }
        return Self.parseSceneTransition(raw, currentLocation: a.location, visitedPlaces: visited, presentPeople: presentNames)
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
            options: .init(maxTokens: 48, temperature: 0.1, repetitionPenalty: 1.0, grammar: JSONGrammar.inquiryCategories)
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
                        maxTokens: 70,
                        temperature: 0.1,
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

        return Inquiry.assemble(in: a, partner: partner, categories: categories, targets: targets, recalledMemories: recalled)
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
        let everyone = input.range(of: #"(?i)\b(them|both|everyone|everybody|each of|all of (you|them)|you two|all three|the two of)\b"#, options: .regularExpression) != nil
        let addressed = read.to.lowercased().split(separator: " ").first.map(String.init) ?? ""
        let alsoAddressed = read.alsoTo.lowercased().split(separator: " ").first.map(String.init) ?? ""
        let from = a.location

        // Someone else leaving, in the player's words: the player stays where they are.
        let effectiveTransition: SceneTransition? = leaverThisTurn.isEmpty ? transition : nil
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

        // Someone the player turns to who isn't placed yet is in the room with them.
        if !read.to.isEmpty, !a.whereabouts.contains(where: { $0.name.caseInsensitiveCompare(read.to) == .orderedSame }) {
            a.whereabouts.append(Whereabout(name: read.to, at: "with you", here: true, engaged: true))
        }
        for i in a.whereabouts.indices {
            let fullName = a.whereabouts[i].name
            let first = fullName.lowercased().split(separator: " ").first.map(String.init) ?? ""
            if first == me || first == "you" || first.isEmpty { continue }
            let isTarget = first == addressed || (!alsoAddressed.isEmpty && first == alsoAddressed)
            if leaving {
                let comes = comingSet.contains(fullName.lowercased())
                    || comingSet.contains(Cards.card(for: a.whereabouts[i], in: a)?.name.lowercased() ?? "")
                if comes {
                    a.whereabouts[i].here = true; a.whereabouts[i].engaged = true; a.whereabouts[i].leftAt = nil
                } else if a.whereabouts[i].here != false {
                    a.whereabouts[i].here = false; a.whereabouts[i].engaged = false; a.whereabouts[i].leftAt = from
                } else if !isNewPlace, let at = a.whereabouts[i].leftAt, !at.isEmpty, at.caseInsensitiveCompare(targetPlace) == .orderedSame {
                    a.whereabouts[i].here = true; a.whereabouts[i].leftAt = nil
                }
            } else if everyone, a.whereabouts[i].here != false {
                // "I ask them both": everyone in the room is part of it.
                a.whereabouts[i].engaged = true
            } else if !addressed.isEmpty {
                if isTarget {
                    a.whereabouts[i].engaged = true
                    if a.whereabouts[i].here == nil { a.whereabouts[i].here = true }
                } else if a.whereabouts[i].here != false {
                    a.whereabouts[i].engaged = false
                }
            }
        }
        if leaving, !isNewPlace, !targetPlace.isEmpty {
            a.visit(targetPlace, from: from)
            a.location = targetPlace
            a.things = a.placeThings[targetPlace.lowercased()] ?? []
        } else if leaving, isNewPlace, !targetPlace.isEmpty {
            let loc = Self.placeName(targetPlace, known: a.lore.filter { $0.kind == .place }.map(\.name) + a.places)
            a.visit(loc, from: from)
            a.location = loc
            a.things = a.placeThings[loc.lowercased()] ?? []
            if !a.lore.contains(where: { $0.kind == .place && $0.name.caseInsensitiveCompare(loc) == .orderedSame }) {
                _ = addLore(&a, LoreEntry(name: loc, kind: .place))
            }
        }
        lastRead = "to " + (read.to.isEmpty ? "nobody" : read.to) + "; " + (leaving ? "going: " + a.location : "staying")
    }

    /// The moment the storyteller writes, from the settled scene and the plan: what the player
    /// does, the answer to their question, what happens next, and who is with them.
    private func momentText(_ a: Adventure, read: PlayerRead, input: String) -> String {
        let said = Continuity.wordSet(input)
        let me = a.playerName.lowercased().split(separator: " ").first.map(String.init) ?? ""
        let leaving = !read.going.isEmpty && (Continuity.leavesPlace(input) || a.location.isEmpty || !read.newPlace.isEmpty)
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
    private func runTurn(input: String, hidden: Bool, forceFinal: Bool = false) async {
        guard var a = adventure else { return }
        partsThisTurn = hidden ? nil : pendingParts
        pendingParts = nil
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
            memoryJob = nil
            guard !Task.isCancelled else { return }
            a = adventure ?? a
            lap("waiting on the last rebuild")
        }
        let snapshot = a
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
            guard !Task.isCancelled else { return }
            if let drawn = adventure { a = drawn }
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
        } else if !hidden, let c = a.clock, let skip = Continuity.laterBy(input, clock: c) {
            // "15 hours later": the clock jumps by what the player says.
            a.clock = c + skip
            a.storyTime = Continuity.storyTime(clock: c + skip, old: a.storyTime)
            catchUpNotes.append("Time skipped: " + Self.span(skip) + ", now " + Continuity.clockText(c + skip))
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
        leaverThisTurn = ""
        returnerThisTurn = ""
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
        arrivedThisTurn = false
        arrivedTogetherThisTurn = false
        arrivedHintType = nil
        arrivedHintIndoors = nil
        var introduced = hidden ? false : learnPlayerName(&a, input: input)
        // "I walk over to introduce myself": the player gives the name the story already knows.
        // With no name known yet, the person they turn to still gives theirs.
        if !hidden, a.nameless,
           input.range(of: #"(?i)\bintroduc(e|es|ed|ing) (myself|me)\b"#, options: .regularExpression) != nil { introduced = true }

        // Picking something up is the player's own act: it is in their hands the moment they say
        // it, when the thing is in the scene (the last reply, the place, its props, the premise).
        var pickedNow: String? = nil
        let lastGMBefore: String = a.transcript.last(where: { $0.role == .gm })?.text ?? ""
        /// Puts a thing in the player's hands when it is really in the scene (the last reply, the
        /// premise, the place, its props or facts), and takes it off the place's props.
        func take(_ raw: String) -> Bool {
            let item = raw.lowercased().hasPrefix("the ") ? String(raw.dropFirst(4)) : raw
            let names: Set<String> = Set(a.cast.flatMap { Continuity.wordSet($0.name) }.filter { $0.count > 2 })
            guard item.count > 2, Continuity.wordSet(item).isDisjoint(with: names),
                  Continuity.wordSet(item).isDisjoint(with: Self.personWords),
                  !a.carrying.contains(where: { Self.similar($0, item) }) else { return false }
            let props = Cards.props(a)
            // The things drawn on the room's map count too ("the ledger (Elias's)" on the table).
            let mapped: [String] = (a.room?.objects ?? []).map { Zone.short($0.name) }
            let scene: String = ([lastGMBefore, a.bible, Cards.premise(a), Cards.placeCard(a)?.desc ?? ""] + props + mapped + a.facts).joined(separator: " ")
            guard Continuity.grounded(item, in: Continuity.wordSet(scene)) else { return false }
            a.carrying = Array((a.carrying + [item]).suffix(8))
            pickedNow = item
            // In your hands now, so no longer lying about the place.
            let key = a.location.lowercased()
            if !a.location.isEmpty, var here = a.placeThings[key] {
                here.removeAll { Self.similar($0, item) }
                a.placeThings[key] = here
            }
            a.things.removeAll { Self.similar($0, item) }
            return true
        }
        /// The rest of the player's own act, filed the moment they send it (the rebuild revisits it
        /// after the reply): what they put down or give away, where they move in the room, what they
        /// tell about themselves, and their body. Each is kept only when the message itself says it.
        var actsNow: [String] = []
        var explicitTurn = false
        func playerActs(_ r: PlayerRead) -> [String] {
            let before = actsNow.count
            let said = Continuity.wordSet(input)
            let pointsAt = input.range(of: #"(?i)\b(it|them|this|that|these|those|everything|all)\b"#, options: .regularExpression) != nil
            if !r.putsDown.isEmpty, Continuity.grounded(r.putsDown, in: said, share: 0.5) || pointsAt,
               let held = a.carrying.first(where: { Self.similar($0, r.putsDown) || Continuity.grounded($0, in: Continuity.wordSet(r.putsDown), share: 0.5) }) {
                a.carrying.removeAll { $0 == held }
                putDownThisTurn.append(held)
                let given = input.range(of: #"(?i)\b(give|gives|hand|hands|pass|passes|offer|offers|pay|pays|slide|slides|toss|tosses)\b"#, options: .regularExpression) != nil
                if given, !r.to.isEmpty {
                    actsNow.append("Gone from your hands → " + held + " (to " + r.to + ")")
                } else {
                    let key = a.location.lowercased()
                    if !a.location.isEmpty { a.placeThings[key] = Array(((a.placeThings[key] ?? a.things) + [held]).suffix(30)) }
                    a.things = Array((a.things + [held]).suffix(30))
                    actsNow.append("You put down → " + held)
                }
            }
            // Any move the look hears keeps the room question after the reply, which places you on the map.
            if !r.spot.isEmpty { walkedThisTurn = true }
            if !r.spot.isEmpty, Continuity.grounded(r.spot, in: said, share: 0.5), a.spot.caseInsensitiveCompare(r.spot) != .orderedSame {
                a.spot = clip(r.spot, 90)
                actsNow.append("You are now → " + r.spot)
            }
            // Asking someone something tells them nothing about you ("you are asking what she wears").
            let onlyAsking = r.tells.range(of: #"(?i)\b(ask|asks|asking|asked|wonder|wondering|want to know|wants to know|curious)\b"#, options: .regularExpression) != nil
            if !r.tells.isEmpty, !onlyAsking, Continuity.grounded(r.tells, in: said, share: 0.6) {
                let heard: [String] = r.to.isEmpty
                    ? a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
                    : [r.to]
                for name in heard {
                    guard let c = a.cast.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
                    let key = c.name.lowercased()
                    var known: [String] = a.knows[key] ?? []
                    guard !known.contains(where: { Self.similar($0, r.tells) }) else { continue }
                    known.append(clip(r.tells, 110))
                    a.knows[key] = Self.keepKnown(known)
                    actsNow.append(c.name + " now knows → " + r.tells)
                }
            }
            // Seated on the map: "standing" from the look doesn't stand you up unless you said so.
            let seatedNow = a.room?.player?.on != nil
            let saysStand = input.range(of: #"(?i)\b(stand|stood|get up|got up|rise|rose|on my feet)\b"#, options: .regularExpression) != nil
            let standsWrongly = seatedNow && !saysStand && r.body.lowercased().contains("stand")
            let gazeOnly = r.body.range(of: #"(?i)^\s*(looking|glancing|gazing|directing\s+(my\s+|their\s+)?gaze|turning|facing|watching|nodding|smiling)\b"#, options: .regularExpression) != nil
            if !r.body.isEmpty, !standsWrongly, !gazeOnly, Continuity.grounded(r.body, in: said, share: 0.5), a.body.caseInsensitiveCompare(r.body) != .orderedSame {
                a.body = clip(r.body, 70)
                actsNow.append("You are → " + r.body)
            }
            if !r.feels.isEmpty, Continuity.grounded(r.feels, in: said, share: 0.5), a.feels.caseInsensitiveCompare(r.feels) != .orderedSame {
                a.feels = clip(r.feels, 70)
                actsNow.append("You feel → " + r.feels)
            }
            if !r.goalStep.isEmpty, !a.setup.goal.isEmpty, Continuity.grounded(r.goalStep, in: said, share: 0.5),
               !a.progress.contains(where: { Self.similar($0, r.goalStep) }) {
                a.progress = Array((a.progress + [clip(r.goalStep, 130)]).suffix(8))
                actsNow.append("Toward the goal → " + r.goalStep)
            }
            guard actsNow.count > before else { return [] }
            adventure?.carrying = a.carrying
            adventure?.things = a.things
            adventure?.placeThings = a.placeThings
            adventure?.spot = a.spot
            adventure?.knows = a.knows
            adventure?.body = a.body
            adventure?.feels = a.feels
            adventure?.progress = a.progress
            return Array(actsNow[before...])
        }
        if !hidden, !playerNarrates {
            // "I pick up every single barstool", or "I take it" after the watch is set in front of you.
            if let named = Self.pickedUp(input) { _ = take(named) }
            else if let it = Self.pickedUpIt(input, lastReply: lastGMBefore, props: Cards.props(a)) { _ = take(it) }
        }
        if !hidden { a.transcript.append(StoryTurn(role: .player, text: input)) }
        pendingInput = nil
        adventure = a
        streaming = ""
        thinkingSince = Date()
        // The turn guide moves to the new turn the moment the player speaks, and shows each step
        // worked out before the reply as it is settled.
        var pre: [String] = []
        func step(_ line: String) {
            trace("CODE", line)
            pre.append(line)
            Self.updateFrame(&a, looked: [], asked: [], notes: catchUpNotes, steps: [], pre: pre)
            adventure?.frames = a.frames
        }
        if let pickedNow { step("You pick up → " + pickedNow + " (in your hands now)") }
        if hidden { traceBlock("OPENING", "(no player words: the app asks for the opening scene)") } else { traceBlock("YOU SAID", input) }
        if !hidden { step("You said → " + clip(input.replacingOccurrences(of: "\n", with: " "), 140)) }

        // "The young apprentice comes back in, having forgotten something": someone who had gone
        // out is back. Told about them, with no "I" in it, they go back on the map by the door
        // before anything else is worked out, so the look and the reply have them here. (Nov 26:
        // both someone-leaves runs that failed kept them out, and the reply check cut their lines.)
        if !hidden, let who = Self.someoneReturns(a, input: input) {
            returnerThisTurn = who
            bringBack(&a, who)
            adventure?.whereabouts = a.whereabouts
            adventure?.room = a.room
            step("Who is back? → " + who + " (comes back in; you stay)")
        }

        // 1. Look. Fast-path pure conversation turns in 0 ms when target and intent are unambiguous;
        // otherwise run the full LOOK call for physical actions, movement, items, or room lookups.
        var read: PlayerRead? = nil
        var usedFastTalk = false
        let context = readContext(a, input: input)
        if !hidden, !playerNarrates {
            let fastAction = partsThisTurn?.did ?? Self.speechAndNarration(input).narration
            if pickedNow == nil, returnerThisTurn.isEmpty,
               let fast = Self.fastTalkRead(in: a, input: input, action: fastAction) {
                read = fast
                usedFastTalk = true
                explicitTurn = true
                step("Fast talk path → " + fast.to + " (0s LOOK)")
                lap("look")
            } else {
                stage = "Who are you talking to?"
                lapFrom = Date()
                read = await lookPlayer(a, input: input, context: context)
                guard !Task.isCancelled else { adventure = snapshot; return }
                lap("look")
            }
            // Someone else coming back in: the player doesn't move ("The young apprentice comes back
            // in" was filed as your body, and walked you to the door).
            if !returnerThisTurn.isEmpty, read != nil {
                read!.going = ""
                read!.newPlace = ""
                read!.spot = ""
                read!.body = ""
            }
            // A skip the player narrates in any words ("12 hours pass and the fog clears"): the
            // look form gives the hours and the new weather, and the clock and the sky move before
            // any room is drawn or the reply is written.
            if let c = a.clock, Continuity.laterBy(input, clock: c) == nil, Continuity.statedTime(input, near: c) == nil,
               let hours = Int(read?.plan["skips_hours"] ?? ""), hours > 0, hours <= 72 {
                a.clock = c + hours * 60
                a.storyTime = Continuity.storyTime(clock: c + hours * 60, old: a.storyTime)
                adventure?.clock = a.clock
                adventure?.storyTime = a.storyTime
                skippedThisTurn = true
                step("Time skipped → " + Self.span(hours * 60) + ", now " + Continuity.clockText(c + hours * 60))
            }
            if let sky = read?.plan["weather"]?.trimmingCharacters(in: CharacterSet(charactersIn: " .\n")), sky.count > 3, !Self.echoesPrompt(sky),
               !["none", "empty", "no change", "same", "unchanged"].contains(sky.lowercased()),
               Continuity.grounded(sky, in: Continuity.wordSet(input), share: 0.5), var r = a.room {
                r.outside = clip(sky, 100)
                a.room = r
                adventure?.room = r
                step("The weather now → " + sky)
            }
            // What the read says the player takes, in any words ("I scoop up the stools", "I'll hang on
            // to it"), when the words above missed it. The player's message must name it or point at it.
            if pickedNow == nil, let takes = read?.takes, !takes.isEmpty {
                let pointsAt = input.range(of: #"(?i)\b(it|them|this|that|these|those|everything|all)\b"#, options: .regularExpression) != nil
                if Continuity.grounded(takes, in: Continuity.wordSet(input), share: 0.5) || pointsAt, take(takes), let got = pickedNow {
                    adventure?.carrying = a.carrying
                    adventure?.things = a.things
                    adventure?.placeThings = a.placeThings
                    step("You pick up → " + got + " (in your hands now, from the read)")
                }
            }
            // Two people in the look ("to" the one you were with, "also_to" the one you smile at):
            // the model picks which one the player turns to first, and the talk and your face
            // go to them. ("I lean on the counter and smile at the daughter" kept the old keeper.)
            // Something you already hold, named in your message, with the look hearing no put-down
            // ("I hand a pot of cocoa to the ski patroller" read as taking it): the model says
            // plainly whether you keep it or let it go.
            // Also when the look named something else as put down ("the violin case" for "I hand the
            // oilskin bag to the old keeper", Nov 26): only what you hold can leave your hands.
            func holds(_ x: String) -> Bool { a.carrying.contains { Self.similar($0, x) || Continuity.grounded($0, in: Continuity.wordSet(x), share: 0.5) } }
            let handing = input.range(of: #"(?i)\b(hand|hands|give|gives|pass|passes|slide|slides|toss|tosses)\s+((him|her|them)\s+)?(over\s+)?(the|my|this|that|it|them)\b"#, options: .regularExpression) != nil
            if let r = read, r.putsDown.isEmpty || !holds(r.putsDown), pickedNow == nil,
               let held = a.carrying.first(where: { Continuity.grounded($0, in: Continuity.wordSet(input), share: 0.5) }), handing {
                // "I hand the oilskin bag to the old keeper": said in so many words, no question.
                read!.putsDown = held
                if Self.similar(read!.takes, held) || Continuity.grounded(held, in: Continuity.wordSet(read!.takes), share: 0.5) { read!.takes = "" }
            } else if let r = read, r.putsDown.isEmpty || !holds(r.putsDown), pickedNow == nil,
               let held = a.carrying.first(where: { Continuity.grounded($0, in: Continuity.wordSet(input), share: 0.5) }) {
                let keeps = "keeps it"
                let lets = "hands it over or puts it down"
                let q = "THE PLAYER IS HOLDING: " + held + "\nTHE PLAYER SAYS: " + clip(input, 300)
                    + "\nQUESTION: After this message, does the player still hold the " + Fovea.bare(held) + ", or hand it to someone or put it down?\nCHOICES: " + keeps + "; " + lets
                    + "\nOutput ONLY one JSON object:\n{\"answer\":\"one of CHOICES\"}\nThe form:"
                let q0 = Date()
                let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 30, temperature: 0.1, repetitionPenalty: 1.0,
                                                                                         grammar: JSONGrammar.one("answer", from: [keeps, lets])))) ?? ""
                noteQ("turn", "Do you let go of it?", raw, since: q0)
                guard !Task.isCancelled else { adventure = snapshot; return }
                if ((JSONExtract.object(raw)?["answer"] as? String) ?? "") == lets {
                    read!.putsDown = held
                    if Self.similar(read!.takes, held) || Continuity.grounded(held, in: Continuity.wordSet(read!.takes), share: 0.5) { read!.takes = "" }
                }
            }
            // "Can I have that back?": what you handed someone a turn or two ago is back in your hands,
            // and the reply shows it handed back. (Nov 26: the keeper kept the bag and said so.)
            if let r = read, r.putsDown.isEmpty, pickedNow == nil, let back = Self.askedBack(a, input: input) {
                a.carrying = Array((a.carrying + [back]).suffix(8))
                if var room = a.room, let i = room.things.firstIndex(where: { $0.isPerson && $0.holding.contains { Self.similar($0, back) } }) {
                    room.things[i].holding.removeAll { Self.similar($0, back) }
                    a.room = room
                    adventure?.room = room
                }
                adventure?.carrying = a.carrying
                gotBackThisTurn = back
                step("You get back → " + back + " (in your hands again)")
            }
            // Explicit gaze/turn/address in the player's own action ("I direct my gaze towards
            // the regular", "I turn to Dolores"): settle deterministically before trusting LOOK's
            // `to` field, so a small model never hijacks who you turned to.
            let actionText = partsThisTurn?.did ?? Self.speechAndNarration(input).narration
            if read != nil, let direct = Self.explicitTarget(in: a, input: input, action: actionText) {
                if read!.to.caseInsensitiveCompare(direct) != .orderedSame {
                    step("Turned to → " + direct + " (from your words)")
                    read!.to = direct
                    if read!.alsoTo.caseInsensitiveCompare(direct) == .orderedSame { read!.alsoTo = "" }
                }
                explicitTurn = true
            }
            let spellable: (String) -> Bool = { n in n.count <= 60 && n.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || " -.',".unicodeScalars.contains($0) } }
            // The message names someone here ("I turn to the old barber") while the look heard
            // someone else: that one is asked about too, the same way as a second person addressed.
            // Only a name the player turns or calls to counts: in their own narration ("I turn to the
            // old barber") or called at the start of what they say ("Earl, ..."). Someone asked about
            // ("How long have you known the old barber?") is not who they speak to. (Nov 27: that
            // question to Marcus moved the talk to Earl, who answered about "him".)
            func namedHere(_ n: String) -> Bool { a.lore.first { !$0.isPlayer && $0.name.caseInsensitiveCompare(n) == .orderedSame }.map { Self.addresses($0, in: input) } ?? false }
            var rival = ""
            if !explicitTurn, let r = read, !r.to.isEmpty, r.alsoTo.isEmpty, !namedHere(r.to) {
                let named = a.whereabouts.filter { $0.here != false && $0.name.caseInsensitiveCompare(r.to) != .orderedSame && namedHere($0.name) }.map(\.name)
                if named.count == 1 { rival = named[0] }
            }
            if !explicitTurn, let r = read, !r.to.isEmpty, !(r.alsoTo.isEmpty ? rival : r.alsoTo).isEmpty,
               r.to.caseInsensitiveCompare(r.alsoTo.isEmpty ? rival : r.alsoTo) != .orderedSame, spellable(r.to), spellable(r.alsoTo.isEmpty ? rival : r.alsoTo) {
                func role(_ n: String) -> String {
                    let role = a.cast.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.role ?? ""
                    return n + (role.isEmpty ? "" : ", " + role)
                }
                // Choices are the bare names (the grammar drops brackets); who they are goes above.
                let one = r.to, two = r.alsoTo.isEmpty ? rival : r.alsoTo
                // Asked twice, the names in both orders: the small model leans to whichever comes
                // first ("I walk over to the young apprentice" came back as the barber, listed first).
                func ask(_ x: String, _ y: String) async -> String {
                    let q = "THE PLAYER SAYS: " + clip(input, 300) + "\nTHE TWO: " + role(x) + "; " + role(y)
                        + "\nQUESTION: Who does the player walk to, turn to, look at or speak to first in this message?\nCHOICES: " + x + "; " + y
                        + "\nOutput ONLY one JSON object:\n{\"who\":\"one of CHOICES\"}\nThe form:"
                    let q0 = Date()
                    let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 40, temperature: 0.1, repetitionPenalty: 1.0,
                                                                                             grammar: JSONGrammar.one("who", from: [x, y])))) ?? ""
                    noteQ("turn", "Who do you turn to first?", raw, since: q0)
                    return (JSONExtract.object(raw)?["who"] as? String) ?? ""
                }
                let first = await ask(one, two)
                guard !Task.isCancelled else { adventure = snapshot; return }
                let second = await ask(two, one)
                guard !Task.isCancelled else { adventure = snapshot; return }
                var chosen = first == second ? first : ""
                if chosen.isEmpty {
                    // The two asks disagree: the one the message names by name or role.
                    if namedHere(two) && !namedHere(one) { chosen = two }
                }
                if chosen == two {
                    if !r.alsoTo.isEmpty { read!.alsoTo = r.to }
                    read!.to = two
                    step("Who do you turn to first? → " + two)
                }
            }
            if let r = read { for l in playerActs(r) { step(l) } }
            if read != nil, let meant = Self.addressedByDeed(a, input: input), read!.to.caseInsensitiveCompare(meant) != .orderedSame {
                read!.to = meant
                step("Who do you mean? → " + meant + " (the one the story just showed doing that)")
            }
            // "The poet says goodnight, puts on a coat and leaves": the look read it as the player
            // going out to the street, so the poet came along and stayed on the map (all four
            // someone-leaves runs on Nov 21). Told about someone here, with no "I" in it, it is them
            // leaving: the player stays, and the leaver goes off the map after the reply.
            if read != nil, let who = Self.someoneLeaves(a, input: input) {
                leaverThisTurn = who
                read!.going = ""
                read!.newPlace = ""
                read!.spot = ""
                step("Who is leaving? → " + who + " (not you: you stay)")
            }
        }

        // 2. Settle and look up. Code settles who the player is with and where, then answers each
        // lookup from the store (and adds a few of its own: the person the player turns to, a card
        // the message names).
        var moment = ""
        var extra: [String] = []
        if let pickedNow { extra.append("THE PLAYER PICKS UP THE " + pickedNow.uppercased() + " and is holding it now: show them doing it in this reply.") }
        if !leaverThisTurn.isEmpty { extra.append(leaverThisTurn.uppercased() + " LEAVES NOW, as the player wrote: show them going out in this reply. The player stays where they are.") }
        if !gotBackThisTurn.isEmpty { extra.append("THE " + gotBackThisTurn.uppercased() + " IS HANDED BACK TO THE PLAYER NOW, as they asked: show it given back. It is in their hands again.") }
        if !returnerThisTurn.isEmpty { extra.append(returnerThisTurn.uppercased() + " COMES BACK IN NOW, as the player wrote: show them coming back in. They are here again; the player stays where they are.") }
        var looked: [Looks.Answer] = []
        if !hidden, !playerNarrates {
            let wasWith: [String] = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
            // Two-step AI-first scene-transition director (zero word-matching regexes deciding room changes):
            //   - Pure fast-talk turns skip in 0 ms.
            //   - Any physical action or non-fast-talk turn asks one tiny, unbiased AI stay/leave
            //     question (`isLeavingPlace`, ~12 tokens) that sees everyone's exact position in this
            //     room and has zero venue-type priming.
            //   - ONLY if Step 1 explicitly says "leave" does Step 2 (`decideSceneTransition`) run to
            //     choose destination, room type, and companions.
            let splitInput = Self.speechAndNarration(input)
            let aboutSomeoneElse = splitInput.narration
                .range(of: #"(?i)\b(i|i'm|i've|i'll|i'd|me|my|myself|we|we're|let's|us|our)\b"#, options: .regularExpression) == nil
                && input.range(of: #"^\W*([Aa]n?|[Tt]he|[Ss]omeone|[Ss]omebody|[Ss]ome|[Aa]nother|[Tt]wo|[Tt]hree|[A-Z][a-z]+ [A-Z][a-z]+)\b"#, options: .regularExpression) != nil
            let lookSignalsMove: Bool = {
                guard let r = read else { return false }
                if !r.newPlace.isEmpty { return true }
                if !r.going.isEmpty && r.going.lowercased() != "staying" { return true }
                return false
            }()

            var transition: SceneTransition? = nil
            if leaverThisTurn.isEmpty, !aboutSomeoneElse, !a.location.isEmpty,
               (!usedFastTalk || lookSignalsMove) {
                stage = "Checking if you're leaving"
                let leavingNow = await isLeavingPlace(a, input: input)
                guard !Task.isCancelled else { adventure = snapshot; return }
                if !leavingNow {
                    if var r = read {
                        r.going = ""
                        r.newPlace = ""
                        read = r
                    }
                    transition = SceneTransition(mode: .stay, place: "", roomType: "", indoors: nil, companions: [], together: false)
                    step("Are you leaving \(a.location)? → staying")
                } else {
                    stage = "Deciding the next scene"
                    transition = await decideSceneTransition(a, read: read, input: input)
                    guard !Task.isCancelled else { adventure = snapshot; return }
                    if let tr = transition {
                        switch tr.mode {
                        case .stay:
                            if var r = read {
                                r.going = ""
                                r.newPlace = ""
                                read = r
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
                }
            }
            settle(&a, read: read ?? PlayerRead(), input: input, transition: transition)
            if read == nil { lastRead = "no usable reading; " + lastRead }
            // Back in a place you left people in ("I go back inside to where I was before"): they
            // are there again before anything is looked up, or the reply is told "nobody but you".
            if !a.location.isEmpty, a.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame {
                for n in Self.rejoin(&a) { step("Back with you → " + n) }
            }
            // Turning away from the person you're talking to is something people announce ("hey
            // Dolores", turning to her). When the reading moved the talk to someone else, the model
            // is asked plainly whether the player did that; if not, the talk stays where it was.
            let movedTo: [String] = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
            if !explicitTurn, !wasWith.isEmpty, !movedTo.isEmpty, Set(movedTo.map { $0.lowercased() }).isDisjoint(with: wasWith.map { $0.lowercased() }) {
                let q = "THE PLAYER WAS TALKING TO: " + wasWith.joined(separator: ", ") + "\nTHE PLAYER NOW SAYS: " + clip(input, 300)
                    + "\nQUESTION: How sure are you, from 0 to 100, that the player turns away to " + movedTo.joined(separator: ", ") + " instead: naming them, calling to them or turning toward them? A 'her' or 'him' about someone else, or a speech slip, is not turning; people announce it when they turn. {\"sure\":\"0 to 100\"}\nThe form:"
                let q0 = Date()
                let raw = (try? await llm.complete(system: nil, prompt: context + "\n\n" + q,
                                                   options: .init(maxTokens: 40, temperature: 0.1, repetitionPenalty: 1.1,
                                                                  grammar: JSONGrammar.one("sure", from: stride(from: 0, through: 100, by: 5).map(String.init))))) ?? ""
                noteQ("turn", "Did you turn to someone else?", raw, since: q0)
                guard !Task.isCancelled else { adventure = snapshot; return }
                let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
                // Only a clear turn moves the talk: a coin toss (50/50) keeps you with who you were with.
                let sure = min(100, max(0, Self.number(m, "sure", raw: raw) ?? 0))
                if sure < 70 {
                    for i in a.whereabouts.indices where a.whereabouts[i].here != false {
                        a.whereabouts[i].engaged = wasWith.contains { $0.caseInsensitiveCompare(a.whereabouts[i].name) == .orderedSame }
                    }
                    step("Did you turn to someone else? → \(sure)/100, not clear: still " + wasWith.joined(separator: ", "))
                } else {
                    step("Did you turn to someone else? → \(sure)/100: now " + movedTo.joined(separator: ", "))
                }
            }
            let facingNow: [String] = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
            step("Who are you talking to? → " + (facingNow.isEmpty ? "nobody in particular" : facingNow.joined(separator: ", ")))
            let movedNow = a.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
            step("Are you going anywhere? → " + (movedNow ? (a.location.isEmpty ? "somewhere new" : a.location) : "staying"))
            // Arriving somewhere with no description yet: the place is built before the reply, so
            // the reply can bring it to life.
            let arrived = !a.location.isEmpty && a.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
            arrivedThisTurn = arrived
            if arrived {
                a.spot = ""
                for idx in a.whereabouts.indices where a.whereabouts[idx].here != false {
                    a.whereabouts[idx].at = a.location
                    // Clear stale activity from the departed room (e.g. "reading by the stove") so it
                    // never bleeds into the newly entered venue.
                    a.whereabouts[idx].doing = ""
                }
                if arrivedTogetherThisTurn, !facingNow.isEmpty {
                    extra.append("You and " + facingNow.joined(separator: " and ") + " arrive right beside each other, staying close together.")
                }
            }
            // Arriving somewhere with no map yet: the room is drawn first (you watch it go up), from
            // what the player said and the place itself, and the reply is then told from that map.
            if arrived, !a.rooms.contains(where: { $0.name.caseInsensitiveCompare(a.location) == .orderedSame }) {
                stage = "Drawing " + a.location
                lapFrom = Date()
                adventure = a
                await furnishRoom(story: "THE PLAYER: " + clip(input, 300) + "\nTHE PLAYER GOES TO: " + a.location,
                                  hintType: arrivedHintType,
                                  hintIndoors: arrivedHintIndoors)
                guard !Task.isCancelled else { adventure = snapshot; return }
                if let drawn = adventure { a = drawn }
                if let r = a.room, r.name.caseInsensitiveCompare(a.location) == .orderedSame {
                    roomDrawnBeforeReply = r.id
                    step("What is this place like? → drawn: " + r.objects.prefix(6).map { Zone.short($0.name) }.joined(separator: ", "))
                }
                lap("drawing " + a.location)
            }
            // Back in a place after a good while away: one short question catches it up.
            let back = !a.location.isEmpty && a.location.caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
            // "A good while" is five turns, or an hour of the story's own time.
            let seenClock: Int? = a.placeClock[a.location.lowercased()]
            var awayMinutes = 0
            if let c = a.clock, let then = seenClock { awayMinutes = max(0, c - then) }
            if back, let seen = a.placeSeen[a.location.lowercased()], a.playerTurns - seen >= Self.catchUpTurns || awayMinutes >= 60 {
                let gap = a.playerTurns - seen
                stage = "Catching up on " + a.location
                lapFrom = Date()
                let changes = await catchUp(&a, turns: gap, minutes: awayMinutes, then: seenClock)
                guard !Task.isCancelled else { adventure = snapshot; return }
                lap("catching up")
                if !changes.isEmpty {
                    extra.append("SINCE YOU WERE LAST HERE: " + changes.joined(separator: " "))
                    catchUpNotes += changes.map { "While you were away: " + $0 }
                    lastRead += "; caught up on " + a.location + " after \(gap) turns away"
                    step("What changed while you were away? → " + changes.joined(separator: " "))
                }
            }
        }
        if !hidden {
            let asked = read?.looks ?? []
            // In the foveated story the person you face already has their whole card, so code only
            // adds the lookups the model didn't ask for that aren't that card.
            let looks = asked + Looks.auto(a, input: input, to: read?.to ?? "", asked: asked).filter { !(fov && $0.kind == .lookAt && $0.target.caseInsensitiveCompare(read?.to ?? "") == .orderedSame) }
            if looks.contains(where: { $0.kind == .otherQuestion }) { trace("FLAGGED", "no lookup covers this question: " + input) }
            stage = looks.isEmpty ? "Gathering the world" : "Looking things up"
            lapFrom = Date()
            for l in looks {
                var ans = Looks.answer(l, in: a)
                if l.kind == .remember {
                    // Everything older than the last exchange the reply already sees: "Who is Sarah?"
                    // finds the reply two turns back that first named her.
                    let recent = Set(a.transcript.suffix(2).map(\.id))
                    let older = a.transcript.enumerated().filter { !recent.contains($0.element.id) }.map { ($0.offset + 1, $0.element) }
                    let found = await Recall.memories(for: a, input: l.target, olderTurns: older, chaptersInPrompt: 0, budget: 700, earlier: earlierStories(a))
                    guard !Task.isCancelled else { adventure = snapshot; return }
                    // Items nobody has brought up are not recalled.
                    let shut = Cards.locked(a, spoken: a.transcript.map(\.text).joined(separator: " "))
                    let kept = found.filter { m in !shut.contains { m.lowercased().hasPrefix($0) } }.prefix(2).map { clip($0, 200) }
                    ans.lines = Array(kept) + ans.lines
                    if ans.lines.isEmpty { ans.lines = ["Nothing earlier on that."] }
                }
                looked.append(ans)
                step(l.text.prefix(1).uppercased() + String(l.text.dropFirst()) + "? → " + clip(ans.text.isEmpty ? "nothing" : ans.text, 160))
            }
            if !looks.isEmpty { lap("lookups") }
        }
        // Is the player bringing someone new in? Skip on pure spoken turns, actions with no
        // arrival/person cues, or when the player is stepping into a brand-new venue (where
        // background `redrawNewScene` casts all local staff and patrons from the arrival prose).
        let actionForArrival: String = partsThisTurn.map(\.did) ?? Self.speechAndNarration(input).narration
        let arrivalCue = #"(?i)\b(walks?|steps?|comes?|enters?|shuffles?|pokes?|pushes?|opens?|knocks?|arrives?|joins?|meets?|door|bell|stranger|visitor|customer|guest|newcomer|someone|somebody|man|woman|girl|boy|lady|gentleman|inspector|officer|sailor|nurse|doctor|captain|priest|child|person|baker|barista|librarian|craftsman|bartender|waitress|waiter|clerk|cashier|shopkeeper|cook|chef|barber|host|hostess|attendant|porter|teller|proprietor)\b"#
        let skipNewcomerOnVenueArrival = arrivedThisTurn && Self.describedArrival(input) == nil
        let mightHaveNewcomer = !skipNewcomerOnVenueArrival && !actionForArrival.isEmpty
            && (Self.describedArrival(input) != nil || actionForArrival.range(of: arrivalCue, options: .regularExpression) != nil)
        if !hidden, !playerNarrates, mightHaveNewcomer {
            stage = "Is someone new coming in?"
            lapFrom = Date()
            let q0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: context + "\n\n" + Prompts.newcomer + "\nThe form:",
                                               options: .init(maxTokens: 70, temperature: 0.2, repetitionPenalty: 1.1,
                                                              grammar: JSONGrammar.yesNo("new", then: "name", 30, and: "role", 60)))) ?? ""
            noteQ("turn", "Is someone new coming in?", raw, since: q0)
            guard !Task.isCancelled else { adventure = snapshot; return }
            lap("someone new")
            let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
            var came: String? = nil
            let recent: String = a.transcript.suffix(6).map(\.text).joined(separator: " ")
            if (m["new"] as? String) == "yes" {
                let role = (m["role"] as? String) ?? ""
                came = addNewcomer(&a, name: (m["name"] as? String) ?? "", role: role, about: input + " " + recent, engaged: true)
                // A name the message never gave ("Inspector Valmont" for "a police inspector") is
                // refused: they come in under what they are, "The police inspector".
                if came == nil, let byRole = Self.roleName(role) {
                    came = addNewcomer(&a, name: byRole, role: role, about: input + " " + recent, engaged: true)
                }
                // The model said someone came in, but in its own words ("elderly man" for "an old
                // man with a cane"), which the message doesn't ground. It copies the message's words.
                if came == nil {
                    let cq = "THE MESSAGE: " + clip(input, 300)
                        + "\nQUESTION: Someone new comes in. Copy the words of THE MESSAGE that say who they are, two to five words exactly as written (for example 'a tall woman in a fur coat').\nOutput ONLY one JSON object:\n{\"who\":\"words copied from THE MESSAGE\"}\nThe form:"
                    let c0 = Date()
                    let craw = (try? await llm.complete(system: nil, prompt: cq, options: .init(maxTokens: 30, temperature: 0.1, repetitionPenalty: 1.0,
                                                                                               grammar: JSONGrammar.text("who", chars: 50)))) ?? ""
                    noteQ("turn", "Who comes in, in the message's words?", craw, since: c0)
                    guard !Task.isCancelled else { adventure = snapshot; return }
                    let words = ((JSONExtract.object(craw)?["who"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                    let vague: Set<String> = ["someone", "somebody", "nobody", "anyone", "a person", "a visitor", "a stranger knocking"]
                    if !words.isEmpty, !vague.contains(words.lowercased()), let byWords = Self.roleName(words) {
                        came = addNewcomer(&a, name: byWords, role: words, about: input + " " + recent, engaged: true)
                    }
                }
            }
            // The player said plainly that someone came in: they get a card even when the
            // question missed it.
            if came == nil, let d = Self.describedArrival(input) {
                came = addNewcomer(&a, name: d.name, role: d.role, about: input + " " + recent, engaged: true)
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
        // Could the player do that? Asked only when the action leans on a thing they must have.
        let needs = #"(?i)\b(pull out|take out|draw my|unlock|shoot|fire my|light (a|my|the)|use my|with my|from my (pocket|bag|coat))\b"#
        if !hidden, !playerNarrates, input.range(of: needs, options: .regularExpression) != nil {
            stage = "Could you do that?"
            lapFrom = Date()
            let have: String = a.carrying.isEmpty ? "nothing in particular" : a.carrying.joined(separator: "; ")
            let props: String = Cards.props(a).prefix(8).joined(separator: "; ")
            let q: String = context + "\n\nTHE PLAYER HAS: " + have + "\nAROUND THEM: " + (props.isEmpty ? "nothing notable" : props) + "\n\n" + Prompts.canDo + "\nThe form:"
            let q0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: q,
                                               options: .init(maxTokens: 50, temperature: 0.2, repetitionPenalty: 1.1, grammar: JSONGrammar.yesNo("can", then: "missing", chars: 60)))) ?? ""
            noteQ("turn", "Could you do that?", raw, since: q0)
            guard !Task.isCancelled else { adventure = snapshot; return }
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
        }
        // Read, question 2: the moment, planned from what was looked up.
        if read != nil, !fov {
            stage = "What happens next?"
            lapFrom = Date()
            await planPlayer(a, input: input, context: context, looked: looked, into: &read!)
            guard !Task.isCancelled else { adventure = snapshot; return }
            lap("plan")
            if let r = read {
                if !r.answer.isEmpty { step("What's the answer? → " + r.answer) }
                if !r.beat.isEmpty { step("What happens next? → " + r.beat) }
            }
        }
        if fov {
            foveaTold = revealName(&a, input: input, to: read?.to ?? "", introduced: introduced)
            adventure = a
        } else if !hidden, !playerNarrates {
            moment = momentText(a, read: read ?? PlayerRead(), input: input)
            let told = revealName(&a, input: input, to: read?.to ?? "", introduced: introduced)
            if !told.isEmpty { moment = Self.withAnswer(moment, told) }
            else if Self.answerNamesHidden(moment, a) {
                moment = moment.components(separatedBy: "\n").map { $0.hasPrefix("ANSWER:") ? "ANSWER: none" : $0 }.joined(separator: "\n")
            }
            // What the player did goes on the timeline, in code, at the story time it happened.
            if let does = read?.does, !does.isEmpty {
                let when = a.clock.map { Continuity.clockText($0) } ?? ""
                a.timeline.append(clip((when.isEmpty ? "" : when + ": ") + does, 200))
                if a.timeline.count > 24 { a.timeline = Array(a.timeline.prefix(2) + a.timeline.suffix(22)) }
            }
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
        // Moving, by the read (or, with no read, by the words alone).
        let going = read.map { !$0.going.isEmpty && $0.going.lowercased() != "staying" } ?? Continuity.moves(input)
        var notes = groundedNotes(a, input: input, going: going, opening: opening, playerNarrates: playerNarrates, playerAsks: playerAsks)
        if arrivedNow {
            notes.insert("THE PLAYER ARRIVES AT " + a.location.uppercased() + ": bring it to life from the place card and what is around, with sound, smell, light and texture, before anything else happens. If this is a public place (a restaurant, café, bar, shop, bakery, or street), naturally include the ordinary local people who belong here at this hour—a waiter, host, bartender, or a few patrons at other tables.", at: 0)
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
        if fov {
            // 1. Unified AI-first in-room locomotion & seating (0 ms on pure fast-talk turns and
            // brand-new arrivals; runs on EVERY non-fast-talk staying turn so no locomotion phrase
            // like "I go up to the bartender" or "I go to Dolores" is ever missed by a regex).
            // Runs BEFORE Fovea.items & Fovea.sceneContext so new coordinates, facing, focus,
            // and 3-point eye sightlines drive the storyteller's entire perspective redraw.
            if let r = a.room, !a.location.isEmpty, r.name.caseInsensitiveCompare(a.location) != .orderedSame { a.syncGrid() }
            let isBrandNewRoom = roomDrawnBeforeReply != nil && a.room?.id == roomDrawnBeforeReply
            let splitAct = Self.speechAndNarration(input)
            let speechMoveCue = !splitAct.speech.contains("?") && splitAct.speech.range(
                of: #"(?i)\b(let's sit|let's take a|let's grab a|come sit|sit by the|sit at the|take that table|take a seat|over by the window|in that corner)\b"#,
                options: .regularExpression
            ) != nil
            let shouldCheckInRoom = !isBrandNewRoom && !arrivedNow && a.room?.player != nil && (
                !usedFastTalk
                || !(read?.spot ?? "").isEmpty
                || speechMoveCue
            )
            var arrangedLog = ""
            var moves = false
            var arrangedByAI = false
            var arrangedCompanions: Set<String> = []
            if shouldCheckInRoom {
                stage = "Arranging the room"
                lapFrom = Date()
                if let arr = await planRoomArrangement(a, input: input, read: read, lastReply: lastGMBefore) {
                    guard !Task.isCancelled else { adventure = snapshot; return }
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
                            extra.append("You just moved on the room map (\(applied.log)): describe the scene from your NEW spot, distance, and line of sight in RIGHT NOW (what is now in front of you vs. behind you).")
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
            talkThisTurn = talk
            talkWithThisTurn = talk ? (read?.to ?? "") : ""
            if talk { maxOut = 500 }
            if arrivedNow { maxOut = max(maxOut, 500) }
            var keep: [Bool] = []
            if !items.isEmpty, !talk {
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
                guard !Task.isCancelled else { adventure = snapshot; return }
                let m: [String: Any] = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
                keep = Fovea.chosen(items, answer: m, input: input)
                gateLog = ask + " " + raw
                lap("what matters")
            }
            var kept: [Fovea.Item] = []
            for (i, item) in items.enumerated() where i < keep.count && keep[i] { kept.append(item) }
            if talk {
                let first = Cards.first(read?.to ?? "").lowercased()
                if first.count > 1 {
                    kept = items.filter { $0.kind != "other" && !$0.text.hasPrefix("Toward what you came for") && $0.text.lowercased().range(of: "\\b" + NSRegularExpression.escapedPattern(for: first) + "\\b", options: .regularExpression) != nil }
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
            if let c = Self.askedAbout(a, input: input, to: read?.to ?? "") {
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
                || (read?.plan["gets_up"] ?? "") == "yes" || !["", "empty", "none", "nothing", "n/a", "no"].contains(needSaid)
            let preMovePos = a.room?.player.map { Cell(x: $0.x, y: $0.y) }
            let preMoveSpot = a.spot
            let plan = await planMoment(&a, input: input, to: read?.to ?? "", pre: read?.plan ?? [:], arrangedByAI: arrangedByAI, arrangedCompanions: arrangedCompanions)
            guard !Task.isCancelled else { adventure = snapshot; return }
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
            // Guided AI Inquiry Mode: whenever the player asks a question or makes an outward inquiry,
            // guide the model through concrete categories & targets so deterministic Swift pulls exact
            // outfits, sightlines, ties, room details, objects, or recalled dialogue (0 ms on plain talk).
            let partnerNow = !(read?.to ?? "").isEmpty ? (read?.to ?? "") : focusThisTurn
            var inquiryResult = Inquiry.Result()
            if !arrivedNow, Inquiry.shouldRun(input: input, parts: partsThisTurn) {
                lapFrom = Date()
                inquiryResult = await runInquiry(a, input: input, partner: partnerNow)
                guard !Task.isCancelled else { adventure = snapshot; return }
                inquiryRanThisTurn = true
                inquiryAskedPartnerLife = inquiryResult.askedPartnerLife
                inquiryAskedAboutOthers = inquiryResult.askedAboutOthers
                if !inquiryResult.logSummary.isEmpty {
                    step("Inquiry fetched → " + inquiryResult.logSummary)
                    lastRead += "; inquiry: " + inquiryResult.logSummary
                }
                for otherName in inquiryResult.askedAboutOthers {
                    if let c = a.cast.first(where: { $0.name.caseInsensitiveCompare(otherName) == .orderedSame }) {
                        let call = (!a.nameless || c.known || c.byPlayer) ? Cards.first(c.name) : Continuity.roleLabel(c.role.isEmpty ? c.name : c.role)
                        let cue = "The player is asking about \(call): answer concretely from GROUND TRUTH FOR THIS QUESTION above (exact outfit, position, and relationship; invent nothing)."
                        if !events.contains(where: { $0.contains(call) && $0.contains("asking about") }) {
                            events.append(cue)
                        }
                    }
                }
                lap("inquiry")
            }
            // Room background chores: only generate when not in an intimate 1-on-1 talk turn
            // and not on an arrival turn (let the new room be narrated and populated first!).
            if !talk, !arrivedNow, let room = a.room, room.name.caseInsensitiveCompare(a.location) == .orderedSame {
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
                    guard !Task.isCancelled else { adventure = snapshot; return }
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
            let roomKinds: Set<Looks.Kind> = [.whoIsHere, .around, .whereIs, .lookAt]
            var roomAsked = inquiryResult.forceDetailedRoom
                || (playerAsks && (read?.plan["asks_room"] ?? "") == "yes" && (read?.looks ?? []).contains(where: { roomKinds.contains($0.kind) })
                    && !looked.contains(where: { $0.look.kind == .remember }))
            if !roomAsked, playerAsks, Self.asksWhoIsHere(input) { roomAsked = true }
            roomAskedThisTurn = roomAsked
            let lookedLines: [String] = looked.filter { l in
                !(roomAsked && [.whoIsHere, .around].contains(l.look.kind)) && !l.text.isEmpty
            }.map { $0.look.text + ": " + clip($0.text, 260) }
            if !lookedLines.isEmpty { events.append("Recalled / looked up: " + lookedLines.joined(separator: " | ")) }
            if roomAsked {
                let view = Fovea.roomView(a).filter { !$0.hasPrefix("THE ROOM:") }
                if !view.isEmpty { events.append("The player asked about the room. Ground your answer in what is really here: " + view.joined(separator: " ")) }
            }
            let alsoTo = (read?.alsoTo ?? "").caseInsensitiveCompare(read?.to ?? "") == .orderedSame ? "" : (read?.alsoTo ?? "")
            alsoThisTurn = alsoTo
            if !alsoTo.isEmpty, !(read?.to ?? "").isEmpty {
                events.append("The player is addressing both " + Cards.first(read?.to ?? "") + " and " + Cards.first(alsoTo) + "; both can respond naturally in turn.")
            }
            if !partnerNow.isEmpty, let sum = a.talkSummary[partnerNow.lowercased()], !sum.isEmpty {
                events.insert("Earlier in your conversation with " + partnerNow + " (they remember this and build on it): " + sum, at: 0)
            }
            if talk {
                let y = Fovea.year(a)
                if !y.isEmpty {
                    events.append("It is " + y + ": everyday details, prices, and references belong to that time.")
                }
            }
            // Keep conversation naturally two-way (~every other turn): if someone is with you and
            // the previous reply didn't ask you a spoken question, nudge them to show real curiosity.
            let someoneHere = !partnerNow.isEmpty || a.whereabouts.contains(where: { $0.here != false })
            if someoneHere, let lastReply = a.transcript.last(where: { $0.role == .gm })?.text,
               !Self.hasSpokenQuestion(lastReply) {
                events.append("Keep the conversation two-way: after reacting, let them show genuine curiosity about you and ask one natural, specific question (never a list of options).")
            }
            // Place the grounding and character portrait cleanly in SYSTEM, and keep the final
            // user message as the player's actual words/action so the model stays in natural
            // conversational flow instead of form-filling mode.
            let sceneCtx = Fovea.sceneContext(a, arrived: arrivedNow, roomAsked: roomAsked, talk: talk,
                                              events: events, kept: kept, talkTo: talk ? (read?.to ?? "") : nil,
                                              also: alsoTo, reach: physicalThisTurn,
                                              inquirySections: inquiryResult.sections)
            system = Fovea.system(a, nameless: a.nameless, playerNamed: !a.nameless || nameTold(a), age: PlayerDetails.saved.age, talk: talk)
                + "\n\n" + sceneCtx
            lead = Fovea.playerTurn(input: input, parts: partsThisTurn, to: read?.to ?? "", also: alsoTo)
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
        let budget = LLMService.contextBudget - maxOut - Self.safetyTokens
        var used = Self.tokens(system) + Self.tokens(lead)
        var kept: [StoryTurn] = []
        let past = hidden ? a.transcript : Array(a.transcript.dropLast())
        let windowCount = talkThisTurn ? Self.talkWindow : (arrivedNow ? 4 : Self.roomWindow)
        let windowTokens = talkThisTurn ? Self.talkWindowTokens : (arrivedNow ? 700 : 1200)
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
        let useBatchedVoicePass = narrate && VoiceCast.enabled && a.cast.filter { !$0.isPlayer }.count >= 2
        AmbientSoundscape.shared.setMood(AmbientSoundscape.mood(for: a))
        if narrate {
            narrator.setCast(a.cast, facts: a.facts, defaultSpeaker: defaultVoiceSpeaker)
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
                                              options: .init(maxTokens: maxOut, temperature: streamTemp, topP: 0.92, repetitionPenalty: 1.06)) {
                if firstWord {
                    firstWord = false
                    lap("first word of the reply")
                }
                if presence != nil {
                    let ok = presence!.feed(piece)
                    reply = presence!.accepted
                    // Show only sentences that passed the filter (never unjudged pending text that
                    // might get slapped away and erased from the chat bubble mid-stream).
                    streaming = reply
                    if !reply.isEmpty, stage != "" {
                        stage = ""; thinkingSince = nil; forge?.close()
                        if !narrate { ComputerSounds.shared.stopHum() }
                    }
                    if narrate, !useBatchedVoicePass, !ok.isEmpty { narrator.feed(ok) }
                } else {
                    if stage != "" {
                        stage = ""; thinkingSince = nil; forge?.close()
                        if !narrate { ComputerSounds.shared.stopHum() }
                    }
                    reply += piece
                    streaming = reply
                    if narrate, !useBatchedVoicePass { narrator.feed(piece) }
                }
            }
            if presence != nil {
                let ok = presence!.finish(restore: false)
                reply = presence!.accepted
                streaming = reply
                if !reply.isEmpty, stage != "" {
                    stage = ""; thinkingSince = nil; forge?.close()
                    if !narrate { ComputerSounds.shared.stopHum() }
                }
                if narrate, !useBatchedVoicePass, !ok.isEmpty { narrator.feed(ok) }
            }
        } catch LLMError.interrupted {
            interrupted = true
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
        let lastGM = a.transcript.last { $0.role == .gm }?.text ?? ""
        let leftRepeats = !narrate && (presence?.echoes ?? 0) > 0 && !lastGM.isEmpty && !Self.tidy(reply).isEmpty && Self.similar(lastGM, Self.tidy(reply))
        if !interrupted, !Task.isCancelled, presence != nil, Self.tidy(reply).isEmpty || leftRepeats {
            redrawn = true
            streaming = ""
            if stage.isEmpty { stage = "The storyteller is writing" }
            var f = PresenceFilter(absent: absentPeople(a, input: input, plan: moment),
                                   earlier: a.transcript.filter { $0.role == .gm }.suffix(3).map(\.text), player: input,
                                   answers: answerWords(a, input: input))
            do {
                for try await piece in llm.stream(system: system, history: history,
                                                  options: .init(maxTokens: maxOut, temperature: 0.82, topP: 0.92, repetitionPenalty: 1.12)) {
                    let ok = f.feed(piece)
                    reply = f.accepted
                    streaming = reply
                    if !reply.isEmpty, stage != "" {
                        stage = ""; thinkingSince = nil; forge?.close()
                        if !narrate { ComputerSounds.shared.stopHum() }
                    }
                    if narrate, !useBatchedVoicePass, !ok.isEmpty { narrator.feed(ok) }
                }
                let ok = f.finish(restore: false)
                reply = f.accepted
                streaming = reply
                if narrate, !useBatchedVoicePass, !ok.isEmpty { narrator.feed(ok) }
            } catch LLMError.interrupted {
                interrupted = true
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            presence = f
        }
        if interrupted {
            narrator.stop()
            ComputerSounds.shared.stopHum()
            stage = ""
            thinkingSince = nil
            streaming = ""
            adventure = snapshot
            interruptedTurn = (input, hidden, forceFinal)
            return
        }
        if narrate, !useBatchedVoicePass { narrator.finish() }
        if !narrate || (!useBatchedVoicePass && !narrator.speaking) { ComputerSounds.shared.stopHum() }
        stage = ""
        thinkingSince = nil
        reply = Self.tidy(reply)
        // Written twice and still nothing through the filter: the second draft as written beats no reply.
        if reply.isEmpty, redrawn, !interrupted, let p = presence { reply = Self.tidy(p.raw) }
        reply = Self.endAtSentence(reply)
        if !nameTold(a), !a.cast.contains(where: \.known) { reply = Self.dropName(a.playerName, from: reply) }
        reply = Self.dropNameFromNarration(a.playerName, from: reply)
        guard !reply.isEmpty, !Task.isCancelled else {
            streaming = ""
            adventure = snapshot
            return
        }
        if let now = adventure, now.id == a.id { a.takeMemory(from: now) }
        if opening { checkPronouns(&a, texts: [a.bible, reply]) }
        // A name the storyteller made up for the person the player is with is put right in code.
        var nameFix = ""
        if !hidden, !opening {
            let namey = Continuity.asksName(input) != nil || introduced
            if let fixed = Self.fixMadeUpName(&a, reply: reply, namey: namey, playerSaid: input) {
                reply = fixed.reply
                nameFix = fixed.note
                namesThisTurn.append(fixed.name)
            }
        }
        // Batched LLM voice attribution: one tiny call maps every numbered quote to its speaker
        // before Kokoro speaks, avoiding brittle English-grammar regexes on multi-character scenes.
        if useBatchedVoicePass {
            let speakers = await attributeQuoteSpeakers(reply: reply, adventure: a, defaultSpeaker: defaultVoiceSpeaker)
            guard !Task.isCancelled else {
                streaming = ""
                adventure = snapshot
                return
            }
            narrator.speakAttributed(reply, quoteSpeakers: speakers)
            if !narrator.speaking { ComputerSounds.shared.stopHum() }
        }
        settleClock(&a, reply: reply, opening: opening)
        // Grid check pass: verify the prose against the room grid without choking the conversation.
        // If it passes, it flies untouched; any spatial slips become gentle grounding notes for next turn.
        var gridReport: GridCheck.Report? = nil
        if !opening {
            let gr = GridCheck.check(reply: reply, in: a, focus: focusThisTurn)
            gridReport = gr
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
            if read == nil, !playerNarrates {
                before.append("READ: nothing usable came back; code settled the scene alone")
            } else if let r = read {
                let to: String = r.to.isEmpty ? "nobody" : r.to
                let motion: String = r.going.isEmpty ? "staying" : "going: " + r.going
                let asked: String = r.looks.isEmpty ? "nothing" : r.looks.map(\.text).joined(separator: ", ")
                var l = "LOOK: to \(to) · \(motion) · asked to look up: \(asked)"
                for (k, v) in [("takes", r.takes), ("puts down", r.putsDown), ("moves to", r.spot), ("tells", r.tells), ("body", r.body), ("feels", r.feels), ("toward the goal", r.goalStep)] where !v.isEmpty { l += " · " + k + ": " + v }
                if !r.does.isEmpty { l += "\nPLAN:\n  does: " + r.does }
                if !r.answer.isEmpty { l += "\n  answer: " + r.answer }
                if !r.beat.isEmpty { l += "\n  next: " + r.beat }
                before.append(l)
            } else {
                before.append("READ: skipped (the player is narrating; their words are canon)")
            }
            if !lastRead.isEmpty { before.append("SETTLED IN CODE: " + lastRead) }
            if let pickedNow { before.append("IN YOUR HANDS NOW: " + pickedNow) }
            if !actsNow.isEmpty { before.append("FILED AS YOU SENT IT:\n" + actsNow.map { "  - " + $0 }.joined(separator: "\n")) }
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
            if narrate, !narrator.lastCastLog.isEmpty {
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
        if !a.ended && (!narrate || !narrator.speaking) {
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
        if playerAsks { notes.append("THE PLAYER ASKED A QUESTION: answer it in the opening lines, plainly and concretely.") }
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

        // Conversation memory & opening up: turns with THIS person that have aged out of the live
        // window are folded into their own running summary (never mixing in other characters), and
        // genuine curiosity or personal sharing opens the next layer of what they carry privately.
        let talkedWith = !talkWithThisTurn.isEmpty ? talkWithThisTurn : focus
        if !talkedWith.isEmpty, let c = start.cast.first(where: { $0.name.caseInsensitiveCompare(talkedWith) == .orderedSame }) {
            let key = c.name.lowercased()
            let already = start.opened[key] ?? 0
            let deepFollowUp = playerSaid.range(of: #"(?i)\b(tell me more|go on|keep going|what happened|i'm sorry|i am sorry|must have been)\b"#, options: .regularExpression) != nil
            let cooldown = deepFollowUp ? 1 : 2
            let askedOtherOnly = !inquiryAskedAboutOthers.isEmpty && !inquiryAskedPartnerLife
            let earnsDepth: Bool = {
                if askedOtherOnly { return false }
                if inquiryRanThisTurn {
                    return inquiryAskedPartnerLife || Self.opensUp(playerSaid, allowGenericQuestion: false)
                }
                return Self.opensUp(playerSaid)
            }()
            if earnsDepth, already + 1 < c.depths.count, start.playerTurns - (start.openedAt[key] ?? -99) >= cooldown {
                asked.append(c.name + " opens up? → yes, one step deeper (\(already + 2) of \(c.depths.count))")
                filed.append(c.name + " can now share: " + c.depths[already + 1])
                commit { now in
                    now.opened[key] = already + 1
                    now.openedAt[key] = start.playerTurns
                }
            }
            let partnerTurns = start.transcript.filter { $0.partner == key }
            let alreadySum = start.talkSummarised[key] ?? 0
            let cutoff = partnerTurns.count - Self.talkWindow
            if cutoff >= alreadySum + 2 {
                let endIdx = min(cutoff, alreadySum + 4)
                let gone = Array(partnerTurns[alreadySum..<endIdx])
                let old = start.talkSummary[key] ?? ""
                let lines: String = gone.map { ($0.role == .player ? "THE PLAYER: " : "THE STORY: ") + clip($0.text, 700) }.joined(separator: "\n")
                let label = "What has the talk with " + Cards.first(c.name) + " held so far?"
                let q = "You keep a short running summary of a conversation in an audio story, between the player (\"you\") and " + c.name + roleOf(c) + "."
                    + "\nTHE SUMMARY SO FAR: " + (old.isEmpty ? "(nothing yet)" : old)
                    + "\nWHAT CAME NEXT:\n" + lines
                    + "\nQUESTION: Rewrite the summary so it takes in what came next, in at most 80 words. Keep what matters later: what each asked and answered, what " + Cards.first(c.name) + " told about themselves or hinted at, anything promised or left hanging, and how things stand between you. Only what the lines say. Call the player \"you\" (\"you asked about...\"). When it runs long, drop small talk first.\nOutput ONLY one JSON object:\n{\"summary\":\"at most 80 words\"}\nThe form:"
                let q0 = Date()
                rebuildStep = label
                let raw = (try? await llm.complete(system: nil, prompt: q, options: .init(maxTokens: 170, temperature: 0.2, repetitionPenalty: 1.1,
                                                                                     grammar: JSONGrammar.text("summary", chars: 560)))) ?? ""
                noteQ("rebuild", label, raw, since: q0)
                guard !Task.isCancelled else { return }
                var sum = JSONExtract.text(JSONExtract.plainKeys(JSONExtract.object(raw) ?? Self.salvageJSON(raw))["summary"])
                sum = sum.split(separator: " ").prefix(90).joined(separator: " ")
                let source = Continuity.wordSet(old + " " + lines + " you your yourself " + c.name + " " + c.role)
                if sum.count > 20, !Self.echoesPrompt(sum), Continuity.grounded(sum, in: source, share: 0.5) {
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

        // The state diff: one call for a quiet turn. Hands and clothes are sticky in code: they
        // change only when the diff names a thing changing hands, and never from a fresh "what do
        // you have?" guess.
        let quiet = lean && stayingThisTurn && talkThisTurn && !walkedThisTurn && !playerSaid.isEmpty && !focus.isEmpty
            && start.room != nil && start.room?.name.caseInsensitiveCompare(start.location) == .orderedSame
        if quiet, let room = start.room {
            let steps = Self.timeSteps.map(\.0)
            let others: [String] = room.people.filter { $0.kind == .person }.map(\.name)
            let holders: [String] = ["you"] + others + ["the room"]
            let hands: [String] = ["you: " + (start.carrying.isEmpty ? "nothing" : start.carrying.joined(separator: ", "))]
                + room.people.filter { $0.kind == .person }.map { $0.name + ": " + ($0.holding.isEmpty ? "nothing" : $0.holding.joined(separator: ", ")) }
            let was = start.whereabouts.first { Cards.first($0.name).lowercased() == Cards.first(focus).lowercased() }?.doing ?? ""
            let q = "IN HAND BEFORE: " + hands.joined(separator: "; ")
                + "\n" + focus + " WAS: " + (was.isEmpty ? "nothing in particular" : clip(was, 80))
                + "\nFill in this form about the moment, only from what THE PLAYER and THE STORY plainly say. Output ONLY one JSON object:\n"
                + "{\"passed\":\"how long the moment took: " + steps.prefix(4).joined(separator: ", ") + "…\","
                + "\"moved\":[{\"item\":\"a thing that plainly changed hands or was set down\",\"from\":\"who had it\",\"to\":\"who has it now, or the room if it was set down\"}],"
                + "\"doing\":\"what " + focus + " is busy with at the end, a few words (never where they sit or stand: the map has that); 'nothing in particular' if only talking\","
                + "\"mood\":\"" + focus + "'s mood toward the player, one or two words\","
                + "\"between\":\"if something meaningful passed between you and " + focus + " (a confidence shared, a kindness, a real laugh, a promise, a tension), one short line starting 'You'; otherwise empty\","
                + "\"facts\":[\"a concrete fact " + focus + " stated outright that stays true tomorrow (hometown, age, work, family, years here), as one plain sentence with their name; never from a question anyone asked, never small talk or a compliment\"],"
                + "\"answered\":\"yes if the player's question got a real answer, or they asked nothing; no if it was dodged or ignored\"}\n"
                + "moved is [] unless a thing plainly changed hands. facts is [] unless something lasting was said aloud.\nThe form:"
            rebuildStep = "What changed?"
            let t0 = Date()
            let raw = (try? await llm.complete(system: nil, prompt: base + q,
                                               options: .init(maxTokens: 280, temperature: 0.2, repetitionPenalty: 1.1,
                                                              grammar: JSONGrammar.stateDiff(steps: steps, holders: holders)))) ?? ""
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
                for e in ((m["moved"] as? [Any]) ?? []).compactMap({ $0 as? [String: Any] }) {
                    let item = ((e["item"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                    let from = (e["from"] as? String) ?? "", to = (e["to"] as? String) ?? ""
                    guard item.count > 2, from != to, !Self.echoesPrompt(item), Continuity.grounded(item, in: words, share: 0.6) else {
                        if item.count > 2 { refused.append(item + " (didn't plainly change hands)") }
                        continue
                    }
                    func same(_ h: String) -> Bool { Self.similar(h, item) || Continuity.grounded(item, in: Continuity.wordSet(h), share: 0.6) || Continuity.grounded(h, in: Continuity.wordSet(item), share: 0.6) }
                    if from == "you" { has.removeAll(where: same) } else if handsNow[from] != nil { handsNow[from]?.removeAll(where: same) }
                    if to == "you" { if !has.contains(where: same) { has.append(clip(item, 60)) } }
                    else if handsNow[to] != nil, handsNow[to]?.contains(where: same) == false { handsNow[to]?.append(clip(item, 50)) }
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
                let betweenSaid = JSONExtract.text(m["between"]).trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
                if betweenSaid.count > 6, !Self.echoesPrompt(betweenSaid),
                   !["nothing", "none", "n/a", "empty"].contains(betweenSaid.lowercased()),
                   Continuity.grounded(betweenSaid, in: Continuity.wordSet(playerSaid + " " + reply + " you your " + focus), share: 0.45) {
                    commit { now in
                        let k = focus.lowercased()
                        var shared = now.between[k] ?? []
                        if !shared.contains(where: { Self.similar($0, betweenSaid) }) {
                            shared.append(clip(betweenSaid, 110))
                            now.between[k] = Array(shared.suffix(6))
                            filed.append("Between you and " + focus + ": " + betweenSaid)
                        }
                    }
                }
                let mood = ((m["mood"] as? String) ?? "")
                let answered = ((m["answered"] as? String) ?? "yes")
                let person: [String: Any] = ["name": focus, "doing": (m["doing"] as? String) ?? "", "expression": mood, "holding": "", "dressed": "no",
                                             "wearing": "", "moved": "no", "where": "", "facing": "", "feels": mood]
                var d: [String: Any] = [:]
                d["How long did that take?"] = ["passed": (m["passed"] as? String) ?? ""] as [String: Any]
                d["Everyone now?"] = ["people": [person]] as [String: Any]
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
        let pendingNewSceneRedraw = !playerSaid.isEmpty && roomDrawnBeforeReply != nil && adventure?.room?.id == roomDrawnBeforeReply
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
                // place is known yet, or when the read missed a move the exchange plainly shows.
                let missed = !now.location.isEmpty && loc.caseInsensitiveCompare(now.location) != .orderedSame && Continuity.moves(playerSaid)
                    && Continuity.leavesPlace(playerSaid + " " + reply) && Continuity.mentions(place: loc, in: reply)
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
                now.clock = c + lasted
                now.storyTime = Continuity.storyTime(clock: c + lasted, old: now.storyTime)
                filed.append("Clock: +" + Self.span(lasted) + ", now " + Continuity.clockText(c + lasted))
            }
          } else {
            let steps = Self.timeSteps
            let tm = await ask("How long did that take?", Prompts.rebuildTime + "\nTHE LIST: " + steps.map(\.0).joined(separator: "; "),
                               JSONGrammar.one("passed", from: steps.map(\.0)), 20)
            let said = (tm?["passed"] as? String) ?? ""
            if var minutes = steps.first(where: { $0.0 == said })?.1 {
                // Hours only pass when the words say so; going somewhere takes at least a few minutes.
                let longWords = #"(?i)\b(hours?|sleep|slept|asleep|bed|night|morning|nap|wait(ed|ing)?|later|rest|all day)\b"#
                if minutes >= 60, playerSaid.range(of: longWords, options: .regularExpression) == nil { minutes = 30 }
                let moved = !placeBeforeTurn.isEmpty && (adventure?.location ?? "").caseInsensitiveCompare(placeBeforeTurn) != .orderedSame
                if moved, minutes < 5 { minutes = 5 }
                asked.append("How long did that take? → " + said)
                commit { now in
                    guard let c = now.clock else { return }
                    now.clock = c + minutes
                    now.storyTime = Continuity.storyTime(clock: c + minutes, old: now.storyTime)
                    filed.append("Clock: +" + Self.span(minutes) + ", now " + Continuity.clockText(c + minutes))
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
            let leaves = #"(?i)\b(leaves|walks out|heads (out|off)|goes out|disappears|slips out|steps out|is gone|walks away|hurries off)\b"#
            commit { now in
                for c in cast {
                    let isListed = listed.contains { $0.caseInsensitiveCompare(c.name) == .orderedSame }
                    let shown = Cards.mentions(c, in: reply)
                    guard shown else { continue }
                    if let i = now.whereabouts.firstIndex(where: { Cards.card(for: $0, in: now)?.id == c.id }) {
                        if isListed, now.whereabouts[i].here == false, Self.showsArriving(c, in: reply) {
                            now.whereabouts[i].here = true
                            now.whereabouts[i].engaged = false
                            now.whereabouts[i].leftAt = nil
                            if !now.location.isEmpty { now.whereabouts[i].at = now.location }
                            filed.append("Came into view: " + c.name)
                        } else if !isListed, now.whereabouts[i].here != false, reply.range(of: leaves, options: .regularExpression) != nil {
                            now.whereabouts[i].here = false
                            now.whereabouts[i].engaged = false
                            now.whereabouts[i].leftAt = now.location.isEmpty ? nil : now.location
                            now.whereabouts[i].at = "gone out"
                            filed.append("Out of view: " + c.name)
                        }
                    } else if isListed {
                        now.whereabouts.append(Whereabout(name: c.name, at: now.location.isEmpty ? "here" : now.location, here: true, engaged: false))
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

        // What the player tells people about themselves is kept in their own words, for everyone
        // who heard it.
        if let told = Self.toldAboutSelf(playerSaid) {
            commit { now in
                let all = told.all || !now.whereabouts.contains { $0.engaged == true && $0.here != false }
                for w in now.whereabouts where w.here != false && (all || w.engaged == true) {
                    guard let c = Cards.card(for: w, in: now), !c.isPlayer else { continue }
                    let key = c.name.lowercased()
                    var known: [String] = now.knows[key] ?? []
                    if known.contains(where: { Self.similar($0, told.what) }) { continue }
                    known.append(told.what)
                    now.knows[key] = Self.keepKnown(known)
                    filed.append(c.name + " now knows: " + told.what)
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
                    if whereSaid == Self.goneOut, !arrivedTogether, let i = now.whereabouts.firstIndex(where: { Cards.card(for: $0, in: now)?.id == c.id }) {
                        now.whereabouts[i].here = false
                        now.whereabouts[i].engaged = false
                        now.whereabouts[i].at = "gone out"
                        now.whereabouts[i].leftAt = nil
                        // Off the map now too, not only off the list of who is here.
                        if var rr = now.room {
                            rr.things.removeAll { $0.kind == .person && $0.name.caseInsensitiveCompare(c.name) == .orderedSame }
                            rr.log.append("leave: " + c.name)
                            now.room = rr
                        }
                        filed.append(c.name + " left")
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
        // Someone the player's own words showed leaving ("The daughter says goodnight, puts on a
        // coat and leaves") is gone, whatever the question above made of it: the player wrote it.
        if !leaverThisTurn.isEmpty {
            let who = leaverThisTurn
            commit { now in
                guard let i = now.whereabouts.firstIndex(where: { $0.here != false && (Cards.card(for: $0, in: now)?.name ?? $0.name).caseInsensitiveCompare(who) == .orderedSame }) else { return }
                now.whereabouts[i].here = false
                now.whereabouts[i].engaged = false
                now.whereabouts[i].at = "gone out"
                now.whereabouts[i].leftAt = nil
                if var rr = now.room {
                    rr.things.removeAll { $0.kind == .person && $0.name.caseInsensitiveCompare(who) == .orderedSame }
                    rr.log.append("leave: " + who)
                    now.room = rr
                }
                filed.append(who + " left (in your words)")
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
                               JSONGrammar.triple("wants", 110, "learned", 100, "between", 100), 120)
            guard wm != nil else { return }
            let trim = CharacterSet(charactersIn: " .\n")
            let wants: String = ((wm?["wants"] as? String) ?? "").trimmingCharacters(in: trim)
            let learnedSaid: String = ((wm?["learned"] as? String) ?? "").trimmingCharacters(in: trim)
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
            if !playerSaid.isEmpty, betweenSaid.count > 5, !Self.echoesPrompt(betweenSaid), Continuity.grounded(betweenSaid, in: togetherWords, share: 0.6) {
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
                }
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
            // A thing on the map (the record on the gramophone, the mugs on the table) stays there
            // unless the player's own words pick it up.
            let onMap: [String] = (start.room?.objects ?? []).map { Zone.short($0.name) } + (start.room?.people ?? []).flatMap(\.holding)
            if onMap.contains(where: { Self.similar($0, h) || Continuity.grounded($0, in: Continuity.wordSet(h), share: 0.6) }),
               !Continuity.grounded(h, in: mineSaid, share: 0.5) {
                refused.append(h + " (it's in the room, not in your hands)")
                return false
            }
            if Self.shownAsYours(h, reply: reply, playerSaid: playerSaid) { return true }
            refused.append(h + " (not shown in your hands)")
            return false
        }
        // What the player said they picked up, and the story shows them with, is theirs even when
        // the answer above missed it ("I pick up all of the stools and hold them").
        if let taken = Self.pickedUp(playerSaid), Continuity.grounded(taken, in: inReply, share: 0.99),
           !held.contains(where: { Self.similar($0, taken) || Continuity.wordSet($0).isSuperset(of: Continuity.wordSet(taken)) }),
           !start.carrying.contains(where: { Self.similar($0, taken) }) {
            held.append(taken)
            notes.append("Picked up, from your own words: " + taken)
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
            let playerTookOff = playerSaid.range(of: #"(?i)\b(take\s+off|remove|unbutton|pull\s+off|pick\s+up|grab|hold)\b"#, options: .regularExpression) != nil
            var heads = Set(start.carrying.filter { c in !held.contains(where: { Self.similar($0, c) }) }.map(head))
            held = held.filter { h in
                let k = head(h)
                if !start.carrying.contains(where: { Self.similar($0, h) }) {
                    if garmentParts.contains(k) && !Continuity.grounded(h, in: mineSaid, share: 0.5) {
                        refused.append(h + " (part of clothes you wear)")
                        return false
                    }
                    if k.count > 2, worn.contains(where: { $0.contains(k) }), !(playerTookOff && Continuity.grounded(h, in: mineSaid, share: 0.5)) {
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
            let said = (playerSaid + " " + reply).lowercased()
            let gone = #"\b(give|gives|gave|given|hand|hands|handed|pay|pays|paid|sell|sold|eat|eats|ate|eaten|drink|drank|finish|finished|drop|dropped|leave|left|put|puts|set|sets|place|places|placed|slide|slides|slid|lose|lost|toss|tossed|swap|swapped|trade|traded)\b"#
            let parting = said.range(of: gone, options: .regularExpression) != nil
            var ledger = held
            for old in start.carrying where !held.contains(where: { Self.similar($0, old) }) {
                let noun = old.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
                // What the player just picked up isn't gone because the reply says "left" or "set".
                let before = start.transcript.dropLast(2).last(where: { $0.role == .gm })?.text ?? ""
                let justTaken = Self.pickedUp(playerSaid).map { $0.lowercased().contains(noun) }
                    ?? (Self.pickedUpIt(playerSaid, lastReply: before, props: [old]) != nil)
                let gotBack = !gotBackThisTurn.isEmpty && Self.similar(gotBackThisTurn, old)
                if parting, !justTaken, !gotBack, noun.count >= 3, said.contains(noun) { filed.append("Gone from your hands: " + old); continue }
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

        // Did anyone say their own name? A real one becomes known; a made-up one is put right.
        let saysName = reply.range(of: #"(?i)\b(name is|name's|call me|they call me)\b"#, options: .regularExpression) != nil
            || reply.range(of: #"\bI(?:'m|’m| am) [A-Z][a-z]{2,}"#, options: .regularExpression) != nil
        if saysName, !start.cast.isEmpty {
            let options: [String] = start.cast.map(\.name) + ["nobody"]
            let nm = await ask("Did anyone give their name?", Prompts.rebuildName + "\nTHE LIST: " + options.joined(separator: "; "),
                               JSONGrammar.pickOne("who", from: options, free: "name", chars: 30), 40)
            guard nm != nil else { return }
            let who: String = (nm?["who"] as? String) ?? "nobody"
            let given: String = ((nm?["name"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .\n\""))
            let first: String = given.split(separator: " ").first.map(String.init) ?? ""
            asked.append("Did anyone give their name? → " + (who == "nobody" || first.isEmpty ? "nobody" : who + ", as " + first))
            commit { now in
                guard let i = now.lore.firstIndex(where: { $0.kind == .person && !$0.isPlayer && $0.name.caseInsensitiveCompare(who) == .orderedSame }),
                      first.count > 2, reply.contains(first) else { return }
                let real: String = now.lore[i].name
                let low = first.lowercased()
                if Continuity.wordSet(real).contains(low) {
                    if !now.lore[i].known { now.lore[i].known = true; filed.append(real + " gave their name") }
                    return
                }
                // A name that belongs to nobody in the story was made up: the story's text is put right.
                let taken = Continuity.wordSet(now.playerName).contains(low) || now.lore.contains { Continuity.wordSet($0.name).contains(low) }
                guard !taken, !now.lore[i].byPlayer else { return }
                if let t = now.transcript.firstIndex(where: { $0.id == lastID }) {
                    let swap: String = "\\b" + NSRegularExpression.escapedPattern(for: first) + "\\b"
                    now.transcript[t].text = now.transcript[t].text.replacingOccurrences(of: swap, with: Cards.first(real), options: .regularExpression)
                }
                now.lore[i].known = true
                filed.append("Name put right: " + real + " was called \"" + first + "\"")
            }
        }

        // Did the player introduce themselves in any natural way ("Bob, nice to meet you", "Just Bobby",
        // "I go by Robert")? Runs in background while you listen and stops forever once your name is set.
        if (adventure ?? start).playerName.isEmpty, !playerSaid.isEmpty {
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
        let fresh = checked(strings(fm, "facts", cap: 2).map(named), share: 0.5).compactMap { Continuity.lastingFact($0, people: people) }.filter { f in
            if f.range(of: passing, options: [.regularExpression, .caseInsensitive]) == nil { return true }
            refused.append(f + " (a passing moment, not a lasting fact)")
            return false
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
        prompt += "YOU ARE CURRENTLY: " + Fovea.youAt(r, me) + "\n"
        if !peopleRoster.isEmpty {
            prompt += "PEOPLE IN THIS ROOM (use their exact name for 'beside <Name>'):\n" + peopleRoster.joined(separator: "\n") + "\n"
        }
        prompt += "WITH YOU RIGHT NOW: " + withLine + "\n"
        if !lastReply.isEmpty { prompt += "JUST BEFORE THIS: " + clip(lastReply, 240) + "\n" }
        prompt += "THE PLAYER JUST SAID: " + clip(input, 300) + "\n"
        if let sp = read?.spot, !sp.isEmpty { prompt += "HINT FROM PLAYER'S WORDS: " + clip(sp, 80) + "\n" }
        prompt += "PLACES (pick an exact string from this list): " + places.joined(separator: "; ") + "\n"
        prompt += "FACES (pick an exact string from this list): " + faces.joined(separator: "; ") + "\n\n"
        prompt += "QUESTION: From THE PLAYER JUST SAID, decide where the player moves or sits right now:\n"
        prompt += "- If the player walks, goes, steps, heads, or carries something over to a person (by name OR role like 'the bartender', 'the regular', 'the schoolteacher'), table, corner, window, counter, or seat, set moves=\"yes\" and pick the matching spot from PLACES (use 'beside <Exact Name>' for a person). When sitting down for two (e.g. a cozy corner or window seat), prefer an empty table with free seats.\n"
        prompt += "- posture: \"sitting\" if they sit down / take a seat / settle into a booth or table; \"standing\" if they stand up, get up, OR walk/go over to someone or somewhere without saying they sit down (even if they were sitting before); \"stays\" if their sitting/standing state does not change.\n"
        prompt += "- companion_comes: \"yes\" if the player says \"we\", \"us\", \"let's\", or takes their companion in WITH YOU RIGHT NOW along to sit or walk together; otherwise \"no\" (e.g. walking alone over to someone else).\n"
        prompt += "- companion_posture: \"sitting\", \"standing\", or \"stays\" for the companion if companion_comes is \"yes\" (usually matches posture).\n"
        prompt += "- If the player is only talking, gesturing, eating in place, leaning back, or asking a question without relocating or changing posture, set moves=\"no\", where=\"stays put\", posture=\"stays\", companion_comes=\"no\", companion_posture=\"stays\".\n"
        prompt += "Output ONLY one JSON object:\n{\"moves\":\"yes or no\",\"where\":\"exact string from PLACES\",\"posture\":\"sitting, standing, or stays\",\"companion_comes\":\"yes or no\",\"companion_posture\":\"sitting, standing, or stays\",\"facing\":\"exact string from FACES\"}\nThe form:"
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: prompt,
            options: .init(maxTokens: 110, temperature: 0.15, repetitionPenalty: 1.05,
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
            let sitZone: Zone
            if let z = targetZone {
                sitZone = z
            } else if let tb = Placer.nearestTable(r, to: me0) {
                sitZone = .at(tb.name)
            } else if !arr.companionComes, let first = engagedCompanions.first {
                sitZone = .beside(first.name)
            } else {
                sitZone = .beside(me0.name)
            }
            let res = Placer.seatPerson(&r, me0.id, at: sitZone, preferTable: dining)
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

        // If you moved alone up to a booth/bar/spot right beside another NPC, engage them automatically.
        if engagedPerson == nil, !arr.companionComes, relocated, let meNow = afterMeCheck {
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
            return !wanted.contains("have") && putDownThisTurn.isEmpty && Self.pickedUp(playerSaid) == nil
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
        var found = false
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName, text[range].split(separator: " ").contains(where: { $0 == word }) { found = true; return false }
            return true
        }
        return found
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

    /// Whether a reply shows someone actually there (arriving, speaking, doing something), not
    /// only waited for or talked about.
    static func showsArriving(_ c: LoreEntry, in reply: String) -> Bool {
        let acts = #"(?i)\b(arrives?|enters?|walks? (in|over|up)|comes? (in|through|over|up)|steps? (in|inside|through|up)|appears?|returns?|joins?|says|asks|replies|nods|looks|smiles|sets|stands|sits|pours|turns)\b"#
        let waits = #"(?i)\b(wait(s|ing|ed)? for|until|elsewhere|not here|talk(s|ing|ed)? about|think(s|ing)? of|mention(s|ed)?)\b"#
        for s in PresenceFilter.sentences(reply) where Cards.mentions(c, in: s) {
            if s.range(of: waits, options: .regularExpression) != nil { continue }
            if s.range(of: acts, options: .regularExpression) != nil { return true }
        }
        return false
    }

    /// The newcomer a message brings in by description ("a young man with a violin case comes
    /// in"): a name for their card ("The young man") and the rest as their role.
    static func describedArrival(_ input: String) -> (name: String, role: String)? {
        let pattern = #"(?i)\b(?:a|an|another)\s+((?:[a-z]+\s+){0,2}?(?:man|woman|stranger|boy|girl|waiter|waitress|guard|clerk|doorman|driver|officer|policeman|musician|singer|pianist|violinist|gentleman|lady|fellow|sailor|couple))\b([^.?!]{0,40}?)\s+(?:comes?|walks?|steps?|wanders?|stumbles?|bursts?|hurries?|enters?|arrives?|appears?|shows? up)\b"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: input, range: NSRange(location: 0, length: (input as NSString).length)), m.numberOfRanges > 2 else { return nil }
        let who = (input as NSString).substring(with: m.range(at: 1)).lowercased()
        let rest = (input as NSString).substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
        let role = (who + (rest.isEmpty ? "" : " " + rest)).trimmingCharacters(in: .whitespaces)
        return ("The " + who, role)
    }

    /// What someone knows about the player: the name always stays, then the newest seven.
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

    /// "I tell them I am a salesman from Chicago" → "you said you are a salesman from Chicago".
    static func toldAboutSelf(_ input: String) -> (what: String, all: Bool)? {
        let pattern = #"(?i)\bI (?:tell|told|explain to|admit to|confess to) (them|her|him|everyone|everybody|the [a-z]+|[A-Z][a-z]+)(?: both| all)?,? (?:that |the truth[.:,]? )?((?:I|my)\b[^.?!]{6,160})"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: input, range: NSRange(location: 0, length: (input as NSString).length)), m.numberOfRanges > 2 else { return nil }
        let who = (input as NSString).substring(with: m.range(at: 1)).lowercased()
        var what = " " + (input as NSString).substring(with: m.range(at: 2)) + " "
        let swaps: [(String, String)] = [(#"\bI am\b"#, "you are"), (#"\bI'm\b"#, "you are"), (#"\bI was\b"#, "you were"), (#"\bI have\b"#, "you have"),
                                         (#"\bI've\b"#, "you have"), (#"\bI\b"#, "you"), (#"(?i)\bmy\b"#, "your"), (#"\bme\b"#, "you"), (#"(?i)\bmine\b"#, "yours"), (#"(?i)\bmyself\b"#, "yourself")]
        for (from, to) in swaps { what = what.replacingOccurrences(of: from, with: to, options: .regularExpression) }
        what = what.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        guard what.count > 8 else { return nil }
        let all = ["them", "everyone", "everybody"].contains(who)
        return ("you said " + what, all)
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
        ("a moment", 1), ("a few minutes", 5), ("a quarter of an hour", 15), ("half an hour", 30),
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

    /// A name said in the story becomes known: when the player asks someone their name, or asks
    /// about someone else's, or introduces themselves (and is told a name back). Returns what the
    /// storyteller must say, or "".
    private func revealName(_ a: inout Adventure, input: String, to: String, introduced: Bool) -> String {
        guard a.nameless, var ask = Continuity.asksName(input) ?? (introduced ? "you" : nil) else { return "" }
        let hidden = a.lore.indices.filter { a.lore[$0].kind == .person && !a.lore[$0].isPlayer && !a.lore[$0].known && !a.lore[$0].byPlayer }
        let heard = introduced && !a.playerName.isEmpty && Continuity.asksName(input) == nil
        guard !hidden.isEmpty else { return heard ? "They heard your name and use it: \"" + a.playerName + ".\"" : "" }
        func lead(_ n: String) -> String { n.lowercased().split(separator: " ").first.map(String.init) ?? "" }
        var addressee = to
        if addressee.isEmpty { addressee = a.whereabouts.first { $0.engaged == true && $0.here != false }?.name ?? "" }
        let text = input.lowercased()
        var target: Int?
        if ask == "you" {
            target = hidden.first { lead(a.lore[$0].name) == lead(addressee) }
            if target == nil, addressee.isEmpty {
                let near = hidden.filter { i in a.whereabouts.contains { lead($0.name) == lead(a.lore[i].name) && $0.here != false } }
                if near.count == 1 { target = near[0] }
            }
        } else {
            let others = hidden.filter { lead(a.lore[$0].name) != lead(addressee) }
            let he = text.range(of: #"\b(he|his|him)\b"#, options: .regularExpression) != nil
            let she = text.range(of: #"\b(she|her)\b"#, options: .regularExpression) != nil
            func uses(_ i: Int, _ p: String) -> Bool { a.facts.contains { $0.hasPrefix(a.lore[i].name + " uses " + p) } }
            let byRole = others.first { i in
                let core = Continuity.roleLabel(a.lore[i].role).replacingOccurrences(of: "the ", with: "")
                return core.count >= 3 && text.contains(core)
            }
            // "I go to the woman and ask her what her name is": "her" is the person they're with
            // when she is the one asked, or the only one here it fits.
            let own = hidden.first(where: { lead(a.lore[$0].name) == lead(addressee) })
            let askedDirect = text.range(of: #"\b(ask|asks|asking|asked)\s+(her|him|them)\b|\b(to|at)\s+(her|him)\b"#, options: .regularExpression) != nil
            let fitsOwn = own.map { (he && !she && uses($0, "he")) || (she && !he && uses($0, "she")) } ?? false
            let fitsOther = others.contains { (he && !she && uses($0, "he")) || (she && !he && uses($0, "she")) }
            if byRole == nil, let own, fitsOwn, askedDirect || !fitsOther {
                target = own; ask = "you"
            } else {
                target = byRole ?? others.first { (he && !she && uses($0, "he")) || (she && !he && uses($0, "she")) } ?? (others.count == 1 && !fitsOwn ? others[0] : nil)
            }
            // "I approach the lady and ask for her name": the person asked is the one they're with.
            if target == nil, let own = hidden.first(where: { lead(a.lore[$0].name) == lead(addressee) }) { target = own; ask = "you" }
        }
        guard let i = target else { return "" }
        a.lore[i].known = true
        let name = a.lore[i].name
        namesThisTurn.append(name)
        if heard { return name + " hears your name, " + a.playerName + ", says it back and gives theirs: \"" + name + ".\"" }
        if ask == "you" { return name + " tells you their name, plainly: \"" + name + ".\"" }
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

    /// Strips things small models sometimes add: headings, "GM:" prefixes, trailing option lists.
    /// A reply that ran out of room mid-sentence ("And you certainly aren't supposed") ends at its
    /// last full sentence instead, when that keeps most of it.
    static func endAtSentence(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = t.last, !".!?…\"”’)*".contains(last) else { return t }
        guard let r = t.range(of: #"[.!?…]["”’]?(?=\s)"#, options: [.regularExpression, .backwards]) else { return t }
        let kept = String(t[..<r.upperBound])
        return kept.count >= t.count / 2 ? kept : t
    }

    static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: #"(?m)^\s*(#+ .*|\*\*?(Game Master|GM|Narrator)\*?\*?:?\s*)$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^(Game Master|GM|Narrator):\s*"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[GAME MASTER BRIEFING[\s\S]*?END OF BRIEFING\]"#, with: "", options: .regularExpression)
        // Strip inline markdown emphasis (*clink*, **softly**) so audio prose never shows raw asterisks.
        t = t.replacingOccurrences(of: #"\*\*([^*\n]{1,80})\*\*"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*([^*\n]{1,80})\*"#, with: "$1", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        // If generation ever hits maxTokens mid-sentence, trim back cleanly to the last finished sentence
        // (balancing any open quote) so audio narration never cuts off mid-word.
        if t.count > 80, let last = t.last, !".!?…\"”'’".contains(last),
           let end = t.lastIndex(where: { ".!?…".contains($0) }) {
            let cut = t.index(after: end)
            var prefix = String(t[..<cut])
            if cut < t.endIndex, "\"”".contains(t[cut]) {
                prefix.append(t[cut])
            }
            if prefix.count * 2 >= t.count {
                let lastPara = prefix.components(separatedBy: "\n").last ?? prefix
                if lastPara.filter({ $0 == "\"" }).count % 2 == 1 { prefix.append("\"") }
                t = prefix
            }
        }
        return t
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

    /// "Who is here with us now?", "Who's around tonight?", "So who all is in here with us?".
    /// Also "Who else is in the room?", "Is anyone else here?", "Who are all these people?".
    static func asksWhoIsHere(_ input: String) -> Bool {
        let patterns = [
            // "who's" or a word after "who" is needed: "Who here has a light?" is not asking.
            #"(?i)\bwho(('s|’s)(\s+(is|are|else|all|exactly|in|right|now|just|still|sitting|staying))*|(\s+(is|are|else|all|exactly|in|right|now|just|still|sitting|staying))+)\s+(here|around|with us)\b"#,
            #"(?i)\bwho('s|’s)?(\s+(is|are|else|all|exactly|just|still))*\s+in\s+(the|this)\s+(room|place|bar|shop|house|hall)\b"#,
            #"(?i)\b(is|are)\s+(there\s+)?(any(one|body)|someone|somebody|other people)\s+else\s+(here|around|in here|in the room)\b"#,
            #"(?i)\bwho\s+are\s+(all\s+)?(these|those)\s+(people|folks)\b"#,
        ]
        return patterns.contains { input.range(of: $0, options: .regularExpression) != nil }
    }

    /// Words that mark a sentence as the answer the player asked for, so the copy check keeps it:
    /// their own name, when they ask if it is remembered.
    private func answerWords(_ a: Adventure, input: String) -> [String] {
        let first = Cards.first(a.playerName)
        guard first.count > 1, Self.asksMyName(input) else { return [] }
        return [first]
    }

    /// The player showing real interest in the person they talk with: a question about them, an
    /// invitation to go on, or sympathy. A request ("Could you pour me another?", "Do you think
    /// I can have an apple?") or a question about someone else ("Can you tell me what that lady
    /// is wearing?") is not personal interest.
    static func opensUp(_ input: String, allowGenericQuestion: Bool = true) -> Bool {
        let t = input.replacingOccurrences(of: "’", with: "'")
        let isServiceOrFactualRequest = t.range(
            of: #"(?i)\b((can|could|would|will)\s+you\s+(please\s+)?(get|bring|give|pass|pour|hand|fetch|make|show|call|top|tell\s+me\s+(where|what|who|when|which|if|whether))|do\s+you\s+think\s+(i\s+)?(can|could)\s+have|may\s+i\s+have|can\s+i\s+have)\b"#,
            options: .regularExpression
        ) != nil
        if isServiceOrFactualRequest, t.range(of: #"(?i)\btell me (more|about)\b"#, options: .regularExpression) == nil {
            return false
        }
        let aboutThem = allowGenericQuestion && t.contains("?") && t.range(of: #"(?i)\b(you|your|yourself|you're|you've|you'd)\b"#, options: .regularExpression) != nil
        let invites = t.range(of: #"(?i)\b(tell me (more|about)|go on|keep going|what happened|and then what|how come|why is that|that sounds|i'm sorry|i am sorry|must (have been|be) (hard|tough|lonely|difficult)|i understand|i know what you mean|me too|i'd like to hear|i want to hear)\b"#, options: .regularExpression) != nil
        let sharesSelf = t.range(of: #"(?i)\b(i miss|i grew up|i used to|i've always (wanted|dreamed|hoped)|my (family|father|mother|dad|mom|sister|brother|wife|husband|home|hometown)|truth is|to be honest|honestly)\b"#, options: .regularExpression) != nil
        return aboutThem || invites || sharesSelf
    }

    /// "Do you remember my name?", "What's my name?", "Who am I?".
    static func asksMyName(_ input: String) -> Bool {
        input.range(of: #"(?i)\b(my name|remember me|who am i|what am i called)\b"#, options: .regularExpression) != nil
            && input.range(of: #"(?i)\b(my name is|my name's|call me)\b"#, options: .regularExpression) == nil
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
    /// when the player asked who is here, the name of the person they asked about, their own name
    /// when they asked if it is remembered, and what just happened when they asked "what was that?".
    /// (Nov 26: "Who is here with us now?" was answered by the newcomer alone, three times; "Do you
    /// remember my name?" lost its "Sam," line; "What was that?" after a dog barked got a cat.)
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
        // Everyone here, when the player asked who is.
        if roomAskedThisTurn {
            var missing: [String] = []
            for w in a.whereabouts where w.here != false && w.engaged != true {
                guard let c = Cards.card(for: w, in: a), !c.isPlayer, Cards.first(c.name).lowercased() != me,
                      c.name.caseInsensitiveCompare(to) != .orderedSame, a.room.map({ $0.named(c.name) != nil }) ?? true else { continue }
                // A word of what they are or how they look ("the boy with the violin") counts as named.
                if Cards.mentions(c, in: reply) || !Cards.keywords(c.role + " " + c.desc).isDisjoint(with: words) { continue }
                let doing = w.doing.trimmingCharacters(in: CharacterSet(charactersIn: " .\n")).lowercased()
                missing.append(label(c) + (doing.isEmpty || doing.count > 60 ? "" : ", " + doing))
            }
            if !missing.isEmpty {
                let list = missing.count == 1 ? missing[0] : missing.dropLast().joined(separator: "; ") + "; and " + missing[missing.count - 1]
                out.append("Also here: " + list + ".")
            }
        }
        // The name of the person the player asked about ("What's her name, the one over there?").
        if Continuity.asksName(input) == "other" {
            let t = input.lowercased()
            let others: [LoreEntry] = a.whereabouts.filter { $0.here != false && $0.name.caseInsensitiveCompare(to) != .orderedSame }
                .compactMap { Cards.card(for: $0, in: a) }.filter { !$0.isPlayer && Cards.first($0.name).lowercased() != me }
            let he = t.range(of: #"\b(he|his|him)\b"#, options: .regularExpression) != nil
            let she = t.range(of: #"\b(she|her)\b"#, options: .regularExpression) != nil
            func uses(_ c: LoreEntry, _ p: String) -> Bool { Cards.pronoun(c.name, in: a).hasPrefix(p) }
            var fit = others.filter { Cards.mentions($0, in: input) }
            if fit.isEmpty { fit = others.filter { (he && !she && uses($0, "he")) || (she && !he && uses($0, "she")) } }
            if fit.isEmpty, others.count == 1 { fit = others }
            if fit.count == 1, let c = fit.first, knownName(c), !Cards.mentions(c, in: reply) {
                out.append(says("That's " + Cards.first(c.name)))
            }
        }
        // The person the player asked about, when the reply never says who ("Is the grown
        // daughter all right?" answered with "her chair"): a glance toward them names them.
        if !roomAskedThisTurn, Continuity.asksName(input) != "other", let c = Self.askedAbout(a, input: input, to: to), !Cards.mentions(c, in: reply) {
            let who = Zone.the(label(c))
            let here = a.whereabouts.contains { $0.here != false && Cards.card(for: $0, in: a)?.id == c.id }
            let by = speaker.isEmpty ? "" : speaker.prefix(1).uppercased() + speaker.dropFirst()
            if !by.isEmpty {
                out.append(here ? by + " glances toward " + who + "." : by + " thinks of " + who + " a moment.")
            }
        }
        // The player's own name, when they ask if it is remembered.
        let mine = Cards.first(a.playerName)
        if mine.count > 1, Self.asksMyName(input), nameTold(a), !words.contains(mine.lowercased()) {
            out.append(says(mine))
        }
        // "What was that?" right after the player told something happening.
        if input.range(of: #"(?i)\b(what was that|what('s| is) that|did you hear (that|it)|is that normal|what happened)\b"#, options: .regularExpression) != nil,
           let act = Self.lastToldHappening(a, input: input), let noun = Self.headNoun(act) {
            let stem = noun.count > 4 && noun.hasSuffix("s") ? String(noun.dropLast()) : noun
            if !low.contains(stem) { out.append("It was only the " + noun + ".") }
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

    /// Whether the player turns or speaks to this person, not only about them: named in their own
    /// narration ("I turn to the old barber", "I direct my gaze towards the regular"), or called at
    /// the start of what they say ("Earl, ...", "Hey, barber!"). A typed line with no quotes counts whole.
    static func addresses(_ c: LoreEntry, in input: String) -> Bool {
        let (speech, narration) = speechAndNarration(input)
        // "I say:" and "Then" are the turn's own frame, not the player naming anyone.
        let told = narration.replacingOccurrences(of: #"(?i)\b(then )?i say:"#, with: " ", options: .regularExpression)
        if Cards.mentions(c, in: told) { return true }
        let role = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
        let roleHead = role.split(separator: " ").last.map(String.init) ?? ""
        let genericRoles: Set<String> = ["man", "woman", "girl", "boy", "lady", "person", "guy", "one", "figure", "stranger", "friend", "guest"]
        if roleHead.count >= 4, !genericRoles.contains(roleHead),
           told.lowercased().range(of: #"\b"# + NSRegularExpression.escapedPattern(for: roleHead) + #"\b"#, options: .regularExpression) != nil {
            return true
        }
        guard !speech.isEmpty else { return false }
        var words = [Cards.first(c.name).lowercased()]
        if role.count >= 4 { words.append(role) }
        if roleHead.count >= 4 { words.append(roleHead) }
        let low = speech.lowercased()
        return words.filter { $0.count >= 3 }.contains { w in
            low.range(of: #"^\W*((hey|hi|oh|well|so|say|excuse me|sorry|listen|evening|morning|hello),?\s+)?(mr\.?\s+|mrs\.?\s+|miss\s+|old\s+)?"# + NSRegularExpression.escapedPattern(for: w) + #"\b\s*[,!?]"#, options: .regularExpression) != nil
        }
    }

    /// Deterministically identifies who the player explicitly turns, looks, gazes, or speaks to
    /// in their action ("I direct my gaze towards the regular", "I look at the bartender") or
    /// vocative opening ("Hey Dolores, ..."). Evaluates multiple directed clauses from last to
    /// first so "I nod at the bartender and turn towards the regular" selects the regular.
    static func explicitTarget(in a: Adventure, input: String, action: String) -> String? {
        let present: [LoreEntry] = a.cast.filter { c in
            guard !c.isPlayer else { return false }
            if let w = a.whereabouts.first(where: { $0.name.caseInsensitiveCompare(c.name) == .orderedSame }) {
                return w.here != false
            }
            return true
        }
        guard !present.isEmpty else { return nil }
        let genericRoles: Set<String> = ["man", "woman", "girl", "boy", "lady", "person", "guy", "one", "figure", "stranger", "friend", "guest"]

        func matchPerson(_ rawPhrase: String) -> String? {
            let low = rawPhrase.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard low.count >= 2 else { return nil }
            let words = Continuity.wordSet(low)
            // 1. Exact full name or unique first/last name.
            let byName = present.filter { c in
                let full = c.name.lowercased()
                let first = Cards.first(c.name).lowercased()
                let last = full.split(separator: " ").last.map(String.init) ?? ""
                return low.contains(full) || (first.count >= 3 && words.contains(first)) || (last.count >= 4 && words.contains(last))
            }
            if byName.count == 1 { return byName[0].name }
            // 2. Full role label ("friendly regular", "serious bartender").
            let byFullRole = present.filter { c in
                let role = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
                return role.count >= 4 && low.contains(role)
            }
            if byFullRole.count == 1 { return byFullRole[0].name }
            // 3. Distinctive role head noun ("regular", "bartender", "seamstress", "waitress").
            let byHead = present.filter { c in
                let role = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
                let head = role.split(separator: " ").last.map(String.init) ?? ""
                return head.count >= 4 && !genericRoles.contains(head) && words.contains(head)
            }
            if byHead.count == 1 { return byHead[0].name }
            // 4. Unambiguous gendered reference when only one person of that gender is in the room.
            if low.range(of: #"\b(woman|girl|lady|she|her)\b"#, options: .regularExpression) != nil {
                let fem = present.filter { Cards.pronoun($0.name, in: a).lowercased().contains("she") }
                if fem.count == 1 { return fem[0].name }
            }
            if low.range(of: #"\b(man|guy|gentleman|fellow|he|him)\b"#, options: .regularExpression) != nil {
                let masc = present.filter { Cards.pronoun($0.name, in: a).lowercased().contains("he") && !Cards.pronoun($0.name, in: a).lowercased().contains("she") }
                if masc.count == 1 { return masc[0].name }
            }
            return nil
        }

        // A. Directed gaze / turn / approach / address clauses in the player's action (last wins).
        let cleanAction = action.replacingOccurrences(of: #"(?i)\b(then )?i say:"#, with: " ", options: .regularExpression)
        let dirPattern = #"(?i)\b(?:(?:look|looks|looking|glance|glances|glancing|gaze|gazes|gazing|direct(?:s|ing)?\s+(?:my\s+|your\s+)?gaze|turn|turns|turning|swivel|swivels|nod|nods|nodding|wave|waves|speak|speaks|speaking|talk|talks|talking|call|calls|calling|walk|walks|step|steps|head|heads|move|moves|lean|leans|gesture|gestures|point|points)\s+(?:over\s+|back\s+|up\s+)?(?:at|to|toward|towards|beside|next\s+to)|(?:face|faces|facing|address|addresses|eyes\s+(?:on|to|toward|towards)))\s+([^.,;!?:"“”]{2,45})"#
        if let re = try? NSRegularExpression(pattern: dirPattern) {
            let ns = cleanAction as NSString
            let matches = re.matches(in: cleanAction, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() where m.numberOfRanges > 1 {
                let captured = ns.substring(with: m.range(at: 1))
                if let hit = matchPerson(captured) { return hit }
            }
        }

        // B. Vocative direct address at the start of spoken dialogue ("Hey Dolores, ...", "Bartender, ...").
        let (speech, _) = speechAndNarration(input)
        let spokenText = speech.isEmpty ? input : speech
        if !spokenText.isEmpty {
            let low = spokenText.lowercased()
            let vocMatches = present.filter { c in
                let first = Cards.first(c.name).lowercased()
                let role = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
                let head = role.split(separator: " ").last.map(String.init) ?? ""
                let candidates = [first, role, head].filter { $0.count >= 3 && !genericRoles.contains($0) }
                return candidates.contains { w in
                    low.range(of: #"^\W*((hey|hi|oh|well|so|say|excuse me|sorry|listen|evening|morning|hello),?\s+)?(mr\.?\s+|mrs\.?\s+|miss\s+|old\s+)?"# + NSRegularExpression.escapedPattern(for: w) + #"\b\s*[,!?]"#, options: .regularExpression) != nil
                }
            }
            if vocMatches.count == 1 { return vocMatches[0].name }
        }

        return nil
    }

    /// Deterministic 0 ms fast-path for pure conversation turns (including turning/looking at
    /// someone and speaking). Returns a populated `PlayerRead` when the target and conversational
    /// intent are completely unambiguous, skipping the ~10 s `LOOK` LLM call. Any physical action,
    /// item interaction, movement, drink/menu order, time skip, or room lookup returns `nil` so
    /// the full `LOOK` pass handles it.
    static func fastTalkRead(in a: Adventure, input: String, action: String) -> PlayerRead? {
        guard a.room != nil, !a.location.isEmpty else { return nil }
        let (speech, rawNarration) = speechAndNarration(input)
        let cleanAction = action
            .replacingOccurrences(of: #"(?i)\b(then\s+)?i\s+say:\s*"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = speech.isEmpty ? rawNarration.trimmingCharacters(in: .whitespacesAndNewlines) : speech
        guard !spoken.isEmpty else { return nil }

        // 1. Resolve an unambiguous single conversational partner in the room.
        let target: String
        if let explicit = explicitTarget(in: a, input: input, action: cleanAction) {
            target = explicit
        } else {
            // Without an explicit turn, only fast-path if the action is empty or a simple passive
            // conversational beat (nod, smile, listen, lean, sigh, laugh, chuckle).
            if !cleanAction.isEmpty {
                let simpleBeat = #"(?i)^(?:i\s+)?(?:nod|nods|nodding|smile|smiles|smiling|grin|grins|laugh|laughs|chuckle|chuckles|sigh|sighs|listen|listens|lean\s+in|shrug|shrugs|wink|winks|pause|pauses)\b[^.!?]*[.!?]?$"#
                guard cleanAction.range(of: simpleBeat, options: .regularExpression) != nil else { return nil }
            }
            let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }
            if engaged.count == 1 {
                target = engaged[0].name
            } else {
                let here = a.whereabouts.filter { $0.here != false }
                guard here.count == 1 else { return nil }
                target = here[0].name
            }
        }
        guard !target.isEmpty else { return nil }

        // 2. Bail out to full LOOK if anything physical, spatial, group-addressed, or complex is present.
        let actionToCheck = speech.isEmpty ? input : (cleanAction.isEmpty ? rawNarration : cleanAction)
        let physicalMove = #"(?i)\b(walk|walks|walking|go|goes|going|head|heads|heading|approach|approaches|approaching|join|joins|joining|wander|wanders|wandering|stroll|strolls|strolling|sidle|sidles|make\s+my\s+way|leave|leaves|leaving|exit|exits|step|steps|move|moves|cross|crosses|stand|stands|standing|stood|sit|sits|sitting|sat|get\s+up|rise|rises|door|outside|inside|upstairs|downstairs|street|alley|window|corner|booth|across|over\s+to|up\s+to)\b"#
        if !actionToCheck.isEmpty, actionToCheck.range(of: physicalMove, options: .regularExpression) != nil { return nil }

        let physicalItem = #"(?i)\b(take|takes|taking|grab|grabs|pick|picks|put|puts|set|sets|drop|drops|hand|hands|give|gives|pay|pays|pour|pours|drink|drinks|sip|sips|swig|gulp|open|opens|close|closes|remove|removes|wear|wears|coat|hat|jacket|bag|bottle|glass|cup|coin|dollar|key|letter|book|note|pocket|chair|stool|bar|counter|table)\b"#
        if !actionToCheck.isEmpty, actionToCheck.range(of: physicalItem, options: .regularExpression) != nil { return nil }

        let arrivalOrLeave = #"(?i)\b(arrives?|enters?|walks?\s+in|comes?\s+in|knocks?|stranger|visitor|newcomer|someone|somebody|leaves?\s+the)\b"#
        if !actionToCheck.isEmpty, actionToCheck.range(of: arrivalOrLeave, options: .regularExpression) != nil { return nil }

        let leaveSpeech = #"(?i)\b(let'?s\s+(go|leave|head|walk|step|enter|get\s+out|grab\s+a\s+bite)|i'?m\s+(leaving|heading\s+out|going\s+outside|stepping\s+out)|we'?re\s+(leaving|heading|going)|walk\s+(you\s+|her\s+|him\s+)?home|step\s+out(side)?|go\s+outside|come\s+with\s+me|get\s+out\s+of\s+here|head\s+(over\s+)?to\s+the|go\s+(over\s+)?to\s+the|take\s+a\s+walk|go\s+for\s+a\s+walk|back\s+inside|lead\s+the\s+way|after\s+you)\b"#
        if spoken.range(of: leaveSpeech, options: .regularExpression) != nil { return nil }

        let orderOrServe = #"(?i)\b(menu|order|pour\s+me|get\s+me|give\s+me|bring\s+me|pass\s+me|hand\s+me|i'?ll\s+(take|have)|can\s+i\s+have|what\s+do\s+you\s+(serve|have|got)|what'?s\s+(on\s+the\s+menu|served)|buy\s+a|pay\s+for|refill|another\s+round|whiskey|beer|gin|scotch|coffee|tea|water|drink)\b"#
        if spoken.range(of: orderOrServe, options: .regularExpression) != nil { return nil }

        let groupCue = #"(?i)\b(both\s+of\s+you|you\s+two|you\s+guys|everyone|everybody|all\s+of\s+you|either\s+of\s+you|y'?all)\b"#
        if input.range(of: groupCue, options: .regularExpression) != nil { return nil }

        let timeOrWeather = #"(?i)\b(hours?\s+(pass|later)|next\s+(morning|day|evening)|wait\s+until|stops?\s+raining|clears?\s+up|starts?\s+(raining|snowing)|sun\s+comes?\s+out)\b"#
        if input.range(of: timeOrWeather, options: .regularExpression) != nil { return nil }

        // 3. Build a clean, zero-latency PlayerRead (semantic inquiries are handled by Inquiry Mode).
        var read = PlayerRead()
        read.to = target
        read.going = ""
        read.plan = [
            "avoids": "no",
            "gets_up": "no",
            "needs": "",
            "asks_room": "no",
            "skips_hours": "0",
            "weather": ""
        ]

        // Extract self-introduction name cleanly ("The name is Bob Hatchet", "My name is Bob", "Call me Bob").
        let nameRe = #"(?i)\b(?:(?:my|the)\s+name(?:'s|\s+is)|call\s+me)\s+([A-Z][a-zA-Z'-]+(?:\s+[A-Z][a-zA-Z'-]+)?)\b"#
        if let re = try? NSRegularExpression(pattern: nameRe) {
            let ns = spoken as NSString
            if let m = re.firstMatch(in: spoken, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
                let given = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if given.count >= 2 {
                    read.tells = "your name is " + given
                }
            }
        }

        return read
    }

    /// Someone here or in the story whom the player asks about in what they say, when they are
    /// not the one being spoken to ("Is the grown daughter all right?" to the keeper). Nil when
    /// nobody, or more than one, is named that way.
    static func askedAbout(_ a: Adventure, input: String, to: String) -> LoreEntry? {
        let (speech, _) = speechAndNarration(input)
        guard !speech.isEmpty else { return nil }
        let me = Cards.first(a.playerName).lowercased()
        let named = a.cast.filter { c in
            !c.isPlayer && c.name.caseInsensitiveCompare(to) != .orderedSame && Cards.first(c.name).lowercased() != me
                && Cards.mentions(c, in: speech) && !addresses(c, in: input)
        }
        return named.count == 1 ? named[0] : nil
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

    /// The person here whom the message shows leaving, when the message is told about them and not
    /// about the player: no "I", "me", "my" or "we", a leaving word, and someone here named by name
    /// or role (the first one named, the one the sentence is about). Nil otherwise.
    static func someoneLeaves(_ a: Adventure, input: String) -> String? {
        let low = input.lowercased()
        let mine = #"\b(i|i'm|i've|i'll|i'd|im|me|my|mine|myself|we|we're|let's|lets|us|our)\b"#
        guard !low.contains("?"), low.range(of: mine, options: .regularExpression) == nil else { return nil }
        let goes = #"\b(leaves|has left|leaving|exits|departs|goes out|goes home|heads out|heads home|walks out|steps out|is gone)\b"#
        guard let goesAt = low.range(of: goes, options: .regularExpression) else { return nil }
        var best: (name: String, at: String.Index)? = nil
        for w in a.whereabouts where w.here != false {
            guard let c = Cards.card(for: w, in: a), !c.isPlayer, Cards.mentions(c, in: input) else { continue }
            var words = [c.name.lowercased(), Cards.first(c.name).lowercased()]
            let role = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
            if role.count >= 4 { words.append(role) }
            guard let at = words.filter({ $0.count >= 3 }).compactMap({ low.range(of: $0)?.lowerBound }).min(), at < goesAt.lowerBound else { continue }
            if best == nil || at < best!.at { best = (c.name, at) }
        }
        return best?.name
    }

    /// "Can I have that back?": the thing the player handed over in the last few turns, in the words
    /// they used then ("oilskin bag"), when they no longer have it. Nil otherwise.
    static func askedBack(_ a: Adventure, input: String) -> String? {
        let ask = #"(?i)\b((can|could|may) i (have|get|take) (that|it|this|them|those|my [a-z]+|the [a-z]+)( [a-z]+)? back|(give|hand|pass) (it|that|this|them|me (that|it|this|my [a-z]+|the [a-z]+)) back|i'?ll take (that|it|this|them) back|i'd like (that|it|this|my [a-z]+) back|back,? please)\b"#
        guard input.range(of: ask, options: .regularExpression) != nil,
              let re = try? NSRegularExpression(pattern: #"(?i)\b(hand|hands|give|gives|pass|passes|slide|slides|lend|lends|toss|tosses)\s+(?:(?:him|her|them)\s+)?(?:over\s+)?(?:the|my|this|that|his|her)\s+([a-z' -]{3,30}?)(?=\s+(?:to|over|across)\b|\s*[.!,;]|\s*$)"#) else { return nil }
        for t in a.transcript.dropLast().reversed().filter({ $0.role == .player }).prefix(3) {
            let ns = t.text as NSString
            guard let m = re.firstMatch(in: t.text, range: NSRange(location: 0, length: ns.length)) else { continue }
            let thing = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            guard thing.count >= 3, !a.carrying.contains(where: { similar($0, thing) }) else { return nil }
            return thing
        }
        return nil
    }

    /// Someone who had gone out and whom the message, told about them and not about the player,
    /// brings back in ("The regular comes back in, having forgotten something"). Nil otherwise.
    static func someoneReturns(_ a: Adventure, input: String) -> String? {
        let low = input.lowercased()
        let mine = #"\b(i|i'm|i've|i'll|i'd|im|me|my|mine|myself|we|we're|let's|lets|us|our)\b"#
        guard !low.contains("?"), low.range(of: mine, options: .regularExpression) == nil else { return nil }
        let back = #"\b(comes? back|came back|returns|is back|(walks?|steps?|wanders?|hurries|heads?|pops?|ducks?|slips?) back( in| inside)?|reappears)\b"#
        guard let backAt = low.range(of: back, options: .regularExpression) else { return nil }
        var best: (name: String, at: String.Index)? = nil
        for c in a.cast where !c.isPlayer && Cards.mentions(c, in: input) {
            // Only someone who is not here now (gone out, or off the map).
            guard let w = a.whereabouts.first(where: { Cards.card(for: $0, in: a)?.id == c.id }),
                  w.here == false || a.room?.named(c.name) == nil else { continue }
            var words = [c.name.lowercased(), Cards.first(c.name).lowercased()]
            let role = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
            if role.count >= 4 { words.append(role) }
            guard let at = words.filter({ $0.count >= 3 }).compactMap({ low.range(of: $0)?.lowerBound }).min(), at < backAt.lowerBound else { continue }
            if best == nil || at < best!.at { best = (c.name, at) }
        }
        return best?.name
    }

    /// Puts someone who had gone out back in the room with the player: here again, and on the map
    /// by the door, facing the player.
    private func bringBack(_ a: inout Adventure, _ who: String) {
        if let i = a.whereabouts.firstIndex(where: { (Cards.card(for: $0, in: a)?.name ?? $0.name).caseInsensitiveCompare(who) == .orderedSame }) {
            a.whereabouts[i].here = true
            a.whereabouts[i].leftAt = nil
            a.whereabouts[i].heading = ""
            if !a.location.isEmpty { a.whereabouts[i].at = a.location }
        }
        if var r = a.room, a.location.isEmpty || r.name.caseInsensitiveCompare(a.location) == .orderedSame, r.named(who) == nil {
            let p = Thing(kind: .person, name: who)
            let note = Placer.placePerson(&r, p, zone: r.doors.isEmpty ? .anywhere : .doorCorner)
            Placer.turn(&r, p.id, toward: "you")
            r.log.append("enter: " + who + " comes back in" + (note.isEmpty ? "" : " (" + note + ")"))
            a.room = r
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

    /// The thing the player says they pick up or take ("I pick up all of the stools" → "the stools",
    /// "I pick up every single barstool in my hands" → "the barstools"). Nil when they say they won't
    /// ("I can't take this"), when it's a person, or when it isn't a thing ("take a seat").
    static func pickedUp(_ input: String) -> String? {
        let text = input.replacingOccurrences(of: "’", with: "'")
        let det = #"(?:(?:all|both|one|each|some|most|any|a few|a couple|two|three|four|five|several|every one|every single one) of\s+)?(?:a few|a couple of|a pair of|a handful of|the|an|a|my|your|his|her|their|some|that|this|those|these|every(?:\s+single)?|each|all(?:\s+the)?|both(?:\s+the)?|two|three|four|five|six|several|one)\s+"#
        let thing = #"([a-z]+(?:\s+[a-z]+){0,2})"#
        let pattern = #"(?i)\b(?:pick|picks|picked|picking) up\s+(?:"# + det + #")?"# + thing
            + #"|\b(?:pick|picks|picked) "# + det + #"([a-z]+(?:\s+[a-z]+){0,2}?)\s+up\b"#
            + #"|\b(?:grab|grabs|grabbed|take|takes|took|lift|lifts|lifted|carry|carries|carried|collect|collects|pocket|pockets|gather up|gathers up|scoop up|scoops up)\s+"# + det + thing
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(m.range, in: text) else { continue }
            // "I can't take this", "I don't pick up the glass": not taken.
            let before = String(text[..<whole.lowerBound].suffix(40))
            if before.range(of: #"(?i)\b(can'?t|cannot|can not|don'?t|do not|won'?t|will not|wouldn'?t|shouldn'?t|not|never|refuse to|rather not)\s+(?:[a-z']+\s+){0,2}$"#, options: .regularExpression) != nil { continue }
            for g in [1, 2, 3] {
                guard let r = Range(m.range(at: g), in: text) else { continue }
                var words = text[r].lowercased().split(separator: " ").map(String.init)
                // "the stools and hold them", "every single barstool in my hands": stop at a joining word.
                if let cut = words.firstIndex(where: { joinWords.contains($0) }) { words = Array(words[..<cut]) }
                guard let first = words.first, let last = words.last, last.count > 2,
                      !notStarts.contains(first), !notThings.contains(last), !personWords.contains(last) else { continue }
                // "every single barstool" is all of them.
                if text[whole].range(of: #"(?i)\b(every|each|all|both|several|two|three|four|five|six|few|couple|pair|handful)\b"#, options: .regularExpression) != nil,
                   !last.hasSuffix("s") { words[words.count - 1] = last + "s" }
                return "the " + words.joined(separator: " ")
            }
        }
        return nil
    }

    private static let joinWords: Set<String> = ["and", "then", "to", "from", "off", "out", "up", "with", "in", "on", "by", "near", "at", "for", "into", "behind", "under", "i", "so", "over", "across", "around", "while", "as", "of"]
    private static let notStarts: Set<String> = ["where", "what", "when", "how", "after", "again", "speed", "pace", "right"]
    /// "Take a seat", "take a sip", "take her hand": not things to carry.
    private static let notThings: Set<String> = ["seat", "spot", "place", "turn", "time", "look", "step", "breath", "moment", "chance", "sip", "swig", "gulp", "walk", "stroll", "rest", "break", "bow", "guess", "hint", "note", "notes", "care", "hold", "liking", "stand", "hand", "hands", "arm", "word", "advice", "where", "what", "speed", "pace", "him", "her", "them", "you", "one", "ones", "lot", "bit"]

    /// Whether a thing is the player's: their own words name it, or a sentence of the reply that
    /// names it shows it as theirs ("your soaked coat", "she hands you the glass", "you lift the
    /// stools", "in your hand"). "She holds up a spool of thread" is hers.
    static func shownAsYours(_ thing: String, reply: String, playerSaid: String) -> Bool {
        if Continuity.grounded(thing, in: Continuity.wordSet(playerSaid), share: 0.5) { return true }
        guard var noun = thing.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init), noun.count >= 3 else { return false }
        if noun.hasSuffix("s"), noun.count > 4 { noun = String(noun.dropLast()) }
        let n = NSRegularExpression.escapedPattern(for: noun)
        let mine = #"(?i)\byour\s+(?:[a-z'-]+\s+){0,3}"# + n
            + #"|\b(?:hands?|handed|gives?|gave|passes|passed|slides?|slid|tosses|tossed|offers?|offered|presses|pressed)\s+you\b"#
            + #"|\b(?:hands?|handed|gives?|gave|passes|passed|slides?|slid|tosses|tossed|offers?|offered|presses|pressed|puts?|places?|placed|sets?)\b[^.!?]{0,60}\b(?:to you|into your|in your)\b"#
            + #"|\byou\s+(?:[a-z]+ly\s+)?(?:take|took|grab|grabbed|pick|picked|accept|accepted|pocket|pocketed|hold|holding|carry|carrying|lift|lifted|clutch|clutching|cradle|cradling|raise|raised)\b"#
            + #"|\bin your (?:hand|hands|pocket|lap|grip|palm|fingers|arms)\b"#
        for sentence in PresenceFilter.sentences(reply) where sentence.lowercased().contains(noun) {
            if sentence.range(of: mine, options: .regularExpression) != nil { return true }
        }
        return false
    }

    /// Words for people, who are walked with or brought along, never carried ("take the bartender").
    static let personWords: Set<String> = ["bartender", "barkeep", "man", "woman", "men", "women", "lady", "gentleman", "girl", "boy", "guy", "kid", "child", "regular", "stranger", "friend", "waiter", "waitress", "owner", "guard", "officer", "doctor", "captain", "driver", "people", "person", "everyone", "everybody"]

    /// "I take it", "I pick them up", "I pocket it": the player takes what was just put in front of
    /// them. Returns the prop the last reply named last ("places a small, silver pocket watch on the
    /// bar" → "silver pocket watch").
    static func pickedUpIt(_ input: String, lastReply: String, props: [String]) -> String? {
        let text = input.replacingOccurrences(of: "’", with: "'")
        guard let r = text.range(of: #"(?i)\b(?:(?:pick|picks|picked) (?:it|them) up|(?:pick|picks|picked) up (?:it|them)|(?:take|takes|took|grab|grabs|grabbed|pocket|pockets|accept|accepts|accepted|keep|keeps) (?:it|them))\b"#, options: .regularExpression) else { return nil }
        let before = String(text[..<r.lowerBound].suffix(40))
        if before.range(of: #"(?i)\b(can'?t|cannot|can not|don'?t|do not|won'?t|will not|wouldn'?t|shouldn'?t|not|never|refuse to|rather not)\s+(?:[a-z']+\s+){0,2}$"#, options: .regularExpression) != nil { return nil }
        let reply = lastReply.lowercased()
        var best: (String, String.Index)? = nil
        for p in props {
            let noun = p.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
            guard noun.count >= 3, let at = reply.range(of: noun, options: .backwards)?.lowerBound else { continue }
            if best == nil || at > best!.1 { best = (p, at) }
        }
        return best?.0
    }

    /// An answer that dodges ("it's complicated", "you'll see", "that's a story for another time").
    static func vagueAnswer(_ s: String) -> Bool {
        s.range(of: #"(?i)\b(it'?s complicated|you'?ll see|for another (time|night|day)|never you mind|who knows|that depends|nothing (you|for you)|some things|in time|wouldn'?t you like)\b"#, options: .regularExpression) != nil
    }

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
        let firsts = a.cast.map { $0.name.split(separator: " ").first.map(String.init) ?? $0.name }
        for person in a.cast where !person.byPlayer {
            guard let found = texts.lazy.compactMap({ Self.pronouns(in: $0, for: person.name, others: firsts) }).first else { continue }
            let prefix = person.name + " uses "
            if let i = a.facts.firstIndex(where: { $0.hasPrefix(prefix) }) {
                if a.facts[i].hasPrefix(prefix + found) { continue }
                a.facts[i] = prefix + found + "."
            } else {
                a.facts.insert(prefix + found + ".", at: 0)
            }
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
        func readString(_ i: inout Int) -> String? {   // c[i] is the opening quote
            var j = i + 1, buf = ""
            while j < c.count {
                if c[j] == "\\", j + 1 < c.count {
                    let n = c[j + 1]
                    buf.append(n == "n" ? "\n" : n == "t" ? " " : n)
                    j += 2
                    continue
                }
                if c[j] == "\"" { i = j + 1; return buf }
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
            guard c[i] == "\"", let key = readString(&i) else { break }
            skipSpace(&i)
            guard i < c.count, c[i] == ":" else { break }
            i += 1
            skipSpace(&i)
            guard i < c.count else { break }
            if c[i] == "\"" {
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
                    if c[i] == "\"" {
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

    /// One tiny batched LLM call that maps every numbered spoken quote in `reply` to the exact
    /// character speaking it (e.g. `{"1":"Walter Pruitt","2":"Dolores Vega","3":"Walter Pruitt"}`).
    /// Skipped (0 LLM calls) if the reply has no spoken quotes or fewer than two characters are present.
    private func attributeQuoteSpeakers(reply: String, adventure a: Adventure, defaultSpeaker: String) async -> [String] {
        let quotes = VoiceCast.extractQuotes(reply)
        guard !quotes.isEmpty else { return [] }
        let hereNames = Set(a.whereabouts.filter { $0.here != false }.map { $0.name.lowercased() })
        let present = a.cast.filter { !$0.isPlayer && hereNames.contains($0.name.lowercased()) }
        let people = present.isEmpty ? a.cast.filter { !$0.isPlayer } : present
        guard people.count >= 2 else {
            let only = people.first?.name ?? defaultSpeaker
            return Array(repeating: only, count: quotes.count)
        }
        let capped = Array(quotes.prefix(12))
        let choiceNames = people.map(\.name)
        let peopleDesc = people.map { c in
            let role = Continuity.roleLabel(c.role)
            return role.isEmpty ? c.name : "\(c.name) (\(role))"
        }.joined(separator: "; ")
        let quoteLines = capped.enumerated().map { "\($0.offset + 1): \"\(clip($0.element, 120))\"" }.joined(separator: "\n")
        let exampleObj = "{" + capped.indices.map { "\"\($0 + 1)\":\"exact name from PEOPLE\"" }.joined(separator: ",") + "}"
        let q = """
        STORY MOMENT:
        \(reply)

        PEOPLE: \(peopleDesc)

        QUOTES:
        \(quoteLines)

        QUESTION: Who speaks each numbered quote in STORY MOMENT? Pick ONLY exact names from PEOPLE.
        Output ONLY one JSON object, one name per number:
        \(exampleObj)
        The form:
        """
        let q0 = Date()
        let raw = (try? await llm.complete(
            system: nil,
            prompt: q,
            options: .init(
                maxTokens: 20 + 18 * capped.count,
                temperature: 0.05,
                repetitionPenalty: 1.0,
                grammar: JSONGrammar.roomRetry(allowed: Array(repeating: choiceNames, count: capped.count))
            )
        )) ?? ""
        noteQ("voice", "Who says each quote?", raw, since: q0)
        let m = JSONExtract.object(raw) ?? Self.salvageJSON(raw)
        var resolved: [String] = []
        for i in 0..<quotes.count {
            let key = String(i + 1)
            let rawVal = JSONExtract.text(m[key])
            var matched = Looks.person(rawVal, in: choiceNames)
            if matched.isEmpty, !rawVal.isEmpty {
                let low = rawVal.lowercased()
                matched = people.first(where: { c in
                    let r = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: "the ", with: "")
                    return (!r.isEmpty && (low.contains(r) || r.contains(low)))
                        || low.contains(Cards.first(c.name).lowercased())
                })?.name ?? ""
            }
            resolved.append(matched)
        }
        return resolved
    }

    /// The people the tracker places somewhere other than with the player, for the presence check.
    /// Anyone who may fairly turn up in this reply is left off: someone on their way, someone the
    /// player names, someone the plan has acting or answering, and, when the player is going
    /// somewhere, anyone at a place the player mentions.
    private func absentPeople(_ a: Adventure, input: String, plan: String) -> [PresenceFilter.Absent] {
        let said = input.lowercased()
        let planned = plan.split(separator: "\n").filter { l in ["ANSWER"].contains { l.uppercased().hasPrefix($0) } }
            .joined(separator: " ").lowercased()
        let moving = Continuity.moves(input)
        let dull: Set<String> = ["with", "from", "near", "there", "their", "into", "onto", "that", "this", "where", "while", "inside", "outside", "sitting", "standing", "seated", "walking"]
        let going = Set(said.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 4 && !dull.contains($0) })
        let me = a.playerName.lowercased().split(separator: " ").first.map(String.init) ?? ""
        return a.whereabouts.compactMap { w -> PresenceFilter.Absent? in
            // Only people genuinely elsewhere (in another location) are filtered out. People in
            // the same room are allowed to live and react naturally.
            guard w.here == false, w.heading.isEmpty else { return nil }
            let first = w.name.lowercased().split(separator: " ").first.map(String.init) ?? w.name.lowercased()
            if first == me || first == "you" || first.count < 3 { return nil }
            if said.contains(first) || planned.contains(first) { return nil }
            if !returnerThisTurn.isEmpty, w.name.caseInsensitiveCompare(returnerThisTurn) == .orderedSame { return nil }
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
        let firsts = a.cast.map { $0.name.split(separator: " ").first.map(String.init) ?? $0.name }
        for person in a.cast {
            let prefix = person.name + " uses "
            guard let fact = a.facts.first(where: { $0.hasPrefix(prefix) }),
                  let used = Self.pronouns(in: reply, for: person.name, others: firsts) else { continue }
            let right = fact.dropFirst(prefix.count).hasPrefix("he") ? "he/him" : fact.dropFirst(prefix.count).hasPrefix("she") ? "she/her" : ""
            if !right.isEmpty, right != used {
                out.append("\(person.name) is \(right), never \(used). The last reply got this wrong; use \(right) for \(person.name) from now on.")
            }
        }
        if let c = a.clock {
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

    /// Whether something can be in someone's hands: never fixed fixtures, heavy appliances, or
    /// furniture (taps, lamps, gramophones, benches, counters, tables, trees), and otherwise only
    /// small or worn things as sorted by the model.
    static func holdable(_ name: String) -> Bool {
        let low = name.lowercased()
        let immovable = #"(?i)\b(street\s*lamp|bar\s*lamp|floor\s*lamp|table\s*lamp|desk\s*lamp|park\s*lamp|shaded\s*lamp|lamp\s*post|lamppost|streetlamp|chandelier|sconce|brass\s*taps?|taps?|faucet|spigot|gramophone|phonograph|record\s*player|jukebox|radio|cash\s*register|register|till|clock|mirror|sink|bandstand|bench|fountain|statue|hydrant|tree|bush|mailbox|postbox|awning|signpost|kiosk|newsstand|newspaper\s*rack|rack|counter|table|chair|stool|booth|sofa|couch|bed|desk|shelf|shelves|bookshelf|bookcase|cabinet|wardrobe|dresser|piano|stove|fireplace|hearth|pillar|column|stairs|staircase|crate|barrel|bar)\b"#
        if low.range(of: immovable, options: .regularExpression) != nil { return false }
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
        var base = "You update the top-down map of a scene in an audio story so it matches what the story just described."
        base += "\n\nTHE NEW SCENE: " + r.name + " (" + r.type + ", \(r.width) by \(r.depth) metres)"
        if !isOpening, !from.isEmpty {
            base += "\nFOCUS RULE: The story may begin with leaving " + from + " and traveling here. Focus ONLY on " + r.name + " and where the scene ENDS — ignore objects, exits, or actions left behind in " + from + "."
        }
        base += "\nALREADY ON THE MAP: " + (onMap.isEmpty ? "nothing" : onMap.joined(separator: ", "))
        base += "\n\n" + story + "\n\n"

        // Redraw Q1a (new scenes only): concise place description and interior ambience on its own so Q1b furniture isn't starved of tokens.
        var placeDesc: String? = nil
        var insideLine: String? = nil
        var changedQ1 = false
        if !isOpening {
            let q1a = base
                + "QUESTION: Looking ONLY at " + r.name + " (where the scene ends): write place_desc (1-2 short concrete sentences describing " + r.name + " itself) and inside (one short line on its interior sounds, smells, and light).\n"
                + "Output ONLY one JSON object:\n{\"place_desc\":\"1-2 concrete sentences describing \(r.name)\",\"inside\":\"one short line on sounds, smells, and light inside \(r.name)\"}\nThe form:"
            let m1a = await ask("Redraw: what is this place like?", q1a, JSONGrammar.redrawPlaceEssence, 130)
            guard !Task.isCancelled else { return false }
            let pdRaw = str(m1a, "place_desc")
            if pdRaw.count > 16, !Self.echoesPrompt(pdRaw) { placeDesc = pdRaw; changedQ1 = true }
            let inRaw = str(m1a, "inside")
            if inRaw.count > 8, !Self.echoesPrompt(inRaw) { insideLine = inRaw; changedQ1 = true }
            if changedQ1 { publish(r, placeDesc: placeDesc, inside: insideLine) }
        }

        // Redraw Q1b: Concrete new physical landmarks, furniture, fixtures, or props inside this place.
        let q1bHeader = isOpening
            ? "QUESTION: List the solid physical landmarks, furniture, fixtures, or props this opening actually described that are NOT already on the map (at most 4, in the story's own words). Skip anything already on the map under another name, and skip non-solid things (sounds, smells, rain, light, cobblestones/sky/walls). Empty list if nothing new.\n"
            : "QUESTION: Looking ONLY inside " + r.name + " (where the scene ends), list up to 4 solid physical landmarks, furniture, fixtures, or props described in the scene that are NOT already in ALREADY ON THE MAP (e.g. a glowing hearth, stacked wooden crates, a fireplace, a street lamp, a bench, a piano, a chalkboard menu, menus on the tables). Skip anything already on the map under another name (like service counter or tables already listed), skip anything from " + (from.isEmpty ? "the old room" : from) + ", and skip non-solid things (sounds, smells, rain, light, walls/doors/floors/ceilings). Empty list [] if nothing new.\n"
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

    fileprivate func furnishRoom(story: String, hintType: String? = nil, hintIndoors: Bool? = nil) async {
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
        if let ht = hintType, !ht.isEmpty {
            let ioTag = hintIndoors == true ? " (indoors)" : hintIndoors == false ? " (in the open air)" : ""
            base += "\nKIND OF PLACE: " + ht + ioTag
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
        let world = [a0.setup.world, previous == nil ? a0.setup.place : ""].filter { !$0.isEmpty }.joined(separator: ". ")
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
        let q1 = base + "QUESTION: What is this room's type, and how big would a real one like it be, in metres (true to its time and place: a 1920s speakeasy, a ship's cabin, a cathedral)? Width is west to east, depth is north to south. List its doors (which wall, where each leads, whether you reach it by a door or by stairs up or down, and what lies beyond it: what kind of room or place, and two or three physical things there—no people; one leads back the way the player came) and its windows (windows in the walls only, never skylights; which wall, and what is seen through them; none outdoors). Then one line on the room's air inside: only its smells and ambience (smoky, damp, warm; no people, no action), and one on the weather and world outside.\nTYPES: " + RoomBuilder.types.joined(separator: "; ") + "\nIndoors, or in the open air (a street, a riverbank, a park, a field, a beach)? In the open air there are no walls and no windows: its doors are just the ways you can go from there.\nOutput ONLY one compact JSON object:\n{\"where\":\"indoors or in the open air\",\"type\":\"one of TYPES\",\"width\":9,\"depth\":7,\"doors\":[{\"wall\":\"north, south, east or west\",\"leads_to\":\"where it goes\",\"by\":\"a door or stairs\",\"beyond\":\"what kind of place it is and two or three physical things there (no people)\"}],\"windows\":[{\"wall\":\"north, south, east or west\",\"view\":\"what is seen\"}],\"inside\":\"its smells and ambience, one line\",\"outside\":\"the weather and world outside, one line\"}\nThe form:"
        let m1 = await ask("How big is this room, in metres?", q1, JSONGrammar.roomShell(types: RoomBuilder.types), 260)
        guard !Task.isCancelled else { return }
        var type = str(m1, "type").lowercased()
        let namedType = RoomBuilder.type(for: placeName)
        if let ht = hintType, RoomBuilder.types.contains(ht), ht != "other" {
            type = (ht == "dining room" && namedType == "restaurant") ? "restaurant" : ht
        } else if RoomBuilder.types.contains(type), type != "other" {
            if type == "dining room", namedType == "restaurant" { type = "restaurant" }
        } else if namedType != "other" {
            type = namedType
        } else {
            type = RoomBuilder.type(for: placeName + " " + about)
        }
        // Respect the AI scene-transition director's indoors/outdoors decision when provided;
        // otherwise check open-air carefully for ambiguous places.
        var openAir: Bool
        if let hintIndoors {
            openAir = !hintIndoors
        } else {
            openAir = str(m1, "where") == "in the open air"
            let outdoorCue = #"(?i)\b(outside|street|road|alley|sidewalk|lane|avenue|boulevard|square|plaza|park|yard|garden|lot|beach|shore|river|dock|pier|porch|terrace|balcony|rooftop|field|forest|woods|mountain|hill|trail|bridge|front)\b"#
            let maybeOutdoor = type == "other" || placeName.range(of: outdoorCue, options: .regularExpression) != nil
            if !openAir, !RoomBuilder.outdoor.contains(type), maybeOutdoor {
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
        if openAir, !RoomBuilder.outdoor.contains(type) {
            let guess = RoomBuilder.type(for: placeName + " " + about)
            type = RoomBuilder.outdoor.contains(guess) ? guess : "open air"
        }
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
        // And anyone the story itself shows in the room who isn't placed anywhere yet.
        var here = hereListed
        for c in a0.cast where !here.contains(c.name) && Cards.mentions(c, in: story) {
            here.append(c.name)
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
                // you — never re-seated behind a phantom counter or handed a ledger from the old room.
                if previous != nil, let prev = previous?.named(name), prev.isPerson {
                    var p = Thing(kind: .person, name: name)
                    p.wearing = prev.wearing
                    p.holding = prev.holding
                    let anchorName = r.player?.name ?? "you"
                    let note = Placer.placePerson(&r, p, zone: .beside(anchorName))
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
