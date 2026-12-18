import Foundation

/// Deterministic truth graph & Story Poles framework for Guided Multi-Room Adventures.
///
/// Swift holds the poles, stages (`unseen` → `hooked` [Stage A] → `resolved` [Stage C→D]),
/// unlock gates, and mission objective. The on-device 4B storyteller NEVER sees locked pole
/// details (anti-spoiler invariant), only local Stage A hooks or subtle surface ripples until
/// the player engages, probes, or collaborates.
struct CaseClue: Codable, Hashable, Identifiable {
    enum SourceKind: String, Codable, Hashable {
        case person
        case object
        case item
    }

    enum GateKind: String, Codable, Hashable {
        /// Discoverable immediately when talking to the person or inspecting the object.
        case open
        /// A→B→C→D collaborative pole: arriving silently hooks Stage A (dilemma); engaging/working
        /// it out together resolves Stage B→C and then activates Stage D's gravity pull.
        case collaborate
        /// Unlocks when the named person warms up (`warms_up == yes`) in conversation.
        case trust
        /// Unlocks when confronting/asking the person after discovering `gateTarget` (clue ID).
        case requiresClue
        /// Unlocks when the player takes, shows, or hands over an item matching `gateTarget`.
        case requiresItem
    }

    enum Stage: String, Codable, Hashable {
        /// Player hasn't encountered this pole yet.
        case unseen
        /// Stage A active: player met the holder and heard the local dilemma (not yet resolved).
        case hooked
        /// Stage C→D complete: worked out / uncovered; truth is established and next pull is active.
        case resolved
    }

    var id: String
    /// Short Mission Notes / Pole Map headline.
    var title: String
    /// Stage A: Greeting & local dilemma presented BEFORE solving (never pre-solved, never shooing out).
    var hook: String = ""
    /// Stage C: Exact ground truth / collaborative breakthrough revealed ONLY once resolved.
    var detail: String
    /// Subtle behavioral cue shown while unseen/locked (secret gravity wells; never spoils `detail`).
    var hint: String
    var sourceKind: SourceKind
    /// Exact person name, object name, or item name.
    var sourceName: String
    /// Room name where this pole lives.
    var room: String
    var gateKind: GateKind
    /// Person name (for `.trust`), prerequisite pole ID (for `.requiresClue` or optional `.collaborate`), or item name (for `.requiresItem`).
    var gateTarget: String = ""
    /// Natural-language trigger describing what uncovers this beat's hidden discovery.
    var trigger: String = ""
    /// Where uncovering this beat moves the story next.
    var pull: String = ""
    /// Optional object/console keywords that deterministically trigger this beat on inspection (0 ms).
    var objectKeywords: [String] = []
    /// Directed graph edges to downstream plot point IDs.
    var nextPoles: [String] = []
    /// Live stage of this plot point (`unseen` → `hooked` → `resolved`).
    var stage: Stage = .unseen
    /// Set in background `rebuild` if an NPC stalled ("stand by / running scan now") instead of
    /// actually speaking the newly unlocked discovery aloud, so the next turn delivers it automatically.
    var needsRedelivery: Bool = false

    /// Backward-compatible view: true iff this plot point's hidden discovery has been uncovered.
    var discovered: Bool {
        get { stage == .resolved }
        set { stage = newValue ? .resolved : .unseen }
    }

    init(
        id: String,
        title: String,
        hook: String = "",
        detail: String,
        hint: String = "",
        sourceKind: SourceKind,
        sourceName: String,
        room: String,
        gateKind: GateKind,
        gateTarget: String = "",
        trigger: String = "",
        pull: String = "",
        objectKeywords: [String] = [],
        nextPoles: [String] = [],
        stage: Stage = .unseen,
        discovered: Bool = false,
        needsRedelivery: Bool = false
    ) {
        self.id = id
        self.title = title
        self.hook = hook
        self.detail = detail
        self.hint = hint
        self.sourceKind = sourceKind
        self.sourceName = sourceName
        self.room = room
        self.gateKind = gateKind
        self.gateTarget = gateTarget
        self.trigger = trigger
        self.pull = pull
        self.objectKeywords = objectKeywords
        self.nextPoles = nextPoles
        self.stage = discovered ? .resolved : stage
        self.needsRedelivery = needsRedelivery
    }

    enum CodingKeys: String, CodingKey {
        case id, title, hook, detail, hint, sourceKind, sourceName, room, gateKind, gateTarget, trigger, pull, objectKeywords, nextPoles, stage, discovered, needsRedelivery
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        hook = (try? c.decodeIfPresent(String.self, forKey: .hook)) ?? ""
        detail = (try? c.decodeIfPresent(String.self, forKey: .detail)) ?? ""
        hint = (try? c.decodeIfPresent(String.self, forKey: .hint)) ?? ""
        sourceKind = (try? c.decodeIfPresent(SourceKind.self, forKey: .sourceKind)) ?? .person
        sourceName = (try? c.decodeIfPresent(String.self, forKey: .sourceName)) ?? ""
        room = (try? c.decodeIfPresent(String.self, forKey: .room)) ?? ""
        gateKind = (try? c.decodeIfPresent(GateKind.self, forKey: .gateKind)) ?? .collaborate
        gateTarget = (try? c.decodeIfPresent(String.self, forKey: .gateTarget)) ?? ""
        trigger = (try? c.decodeIfPresent(String.self, forKey: .trigger)) ?? ""
        pull = (try? c.decodeIfPresent(String.self, forKey: .pull)) ?? ""
        objectKeywords = (try? c.decodeIfPresent([String].self, forKey: .objectKeywords)) ?? []
        nextPoles = (try? c.decodeIfPresent([String].self, forKey: .nextPoles)) ?? []
        if let decodedStage = try? c.decodeIfPresent(Stage.self, forKey: .stage) {
            stage = decodedStage
        } else {
            let disc = (try? c.decodeIfPresent(Bool.self, forKey: .discovered)) ?? false
            stage = disc ? .resolved : .unseen
        }
        needsRedelivery = (try? c.decodeIfPresent(Bool.self, forKey: .needsRedelivery)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        if !hook.isEmpty { try c.encode(hook, forKey: .hook) }
        try c.encode(detail, forKey: .detail)
        if !hint.isEmpty { try c.encode(hint, forKey: .hint) }
        try c.encode(sourceKind, forKey: .sourceKind)
        try c.encode(sourceName, forKey: .sourceName)
        if !room.isEmpty { try c.encode(room, forKey: .room) }
        try c.encode(gateKind, forKey: .gateKind)
        if !gateTarget.isEmpty { try c.encode(gateTarget, forKey: .gateTarget) }
        if !trigger.isEmpty { try c.encode(trigger, forKey: .trigger) }
        if !pull.isEmpty { try c.encode(pull, forKey: .pull) }
        if !objectKeywords.isEmpty { try c.encode(objectKeywords, forKey: .objectKeywords) }
        if !nextPoles.isEmpty { try c.encode(nextPoles, forKey: .nextPoles) }
        try c.encode(stage, forKey: .stage)
        try c.encode(discovered, forKey: .discovered)
        if needsRedelivery { try c.encode(needsRedelivery, forKey: .needsRedelivery) }
    }

    /// Deterministic 0 ms match when the player explicitly inspects a beat's console/object
    /// (e.g. "I check the console." or Inquiry matching `bio-telemetry console`).
    func matchesObjectInspection(in input: String, inspectedObjects: [String]) -> Bool {
        guard !objectKeywords.isEmpty else { return false }
        // Person-held action/order poles (e.g. "Order the first full-power intermix") must never
        // auto-fire just because the player glanced at the core or console before giving the order.
        if sourceKind == .person, CaseBoard.isActionOrderTrigger(trigger) { return false }
        for obj in inspectedObjects {
            let lowObj = obj.lowercased()
            if objectKeywords.contains(where: { lowObj.contains($0.lowercased()) }) {
                return true
            }
        }
        let lowIn = input.lowercased()
        let inspectVerbs = ["check", "look", "read", "inspect", "examine", "scan", "study", "view", "listen", "reroute", "reword", "tune"]
        if inspectVerbs.contains(where: { lowIn.contains($0) }),
           objectKeywords.contains(where: { lowIn.contains($0.lowercased()) }) {
            return true
        }
        return false
    }

    /// Human-readable gate label for the Storyboard UI and trace exports.
    var gateLabel: String {
        switch gateKind {
        case .collaborate: return "Hidden discovery"
        case .open: return "Open"
        case .trust: return gateTarget.isEmpty ? "Trust" : "Trust · \(gateTarget)"
        case .requiresClue: return gateTarget.isEmpty ? "Secret" : "After \(gateTarget)"
        case .requiresItem: return gateTarget.isEmpty ? "Item" : "Item · \(gateTarget)"
        }
    }
}

struct CaseBoard: Codable, Hashable {
    var objective: String
    var clues: [CaseClue]
    /// Number of resolved plot points before the Finale activates.
    var readyThreshold: Int
    /// Storyteller guidance injected once `discoveredCount >= readyThreshold`.
    var finalePrompt: String
    /// Suggested room/person signposting shown so characters naturally guide voice players.
    var signpost: String = ""
    var resolved: Bool = false
    /// Set to true after the crew gives one natural in-character warning when the player tries
    /// to execute the final action before key reports are in; if the player insists afterward,
    /// the engine respects their agency and plays out a real, earned ending with what they know.
    var warnedEarlyAction: Bool = false
    /// Counts how many turns `executingFinale` has run so a 2nd finale command never loops forever.
    var finaleAttempts: Int = 0
    /// True ONLY for tactical crisis missions where a commander can genuinely choose to "go in blind"
    /// before checking the final room (e.g. firing a rescue burn without the last specialist's scan).
    /// Character/journey/tour stories (like First Light on the Halcyon) leave this false so the engine
    /// never interrupts ordinary conversation with "still hasn't reported in / proceed blind" or blows
    /// the climax before all story poles are experienced.
    var allowEarlyOverride: Bool = false

    init(
        objective: String,
        clues: [CaseClue],
        readyThreshold: Int,
        finalePrompt: String,
        signpost: String = "",
        resolved: Bool = false,
        warnedEarlyAction: Bool = false,
        finaleAttempts: Int = 0,
        allowEarlyOverride: Bool = false
    ) {
        self.objective = objective
        self.clues = clues
        self.readyThreshold = readyThreshold
        self.finalePrompt = finalePrompt
        self.signpost = signpost
        self.resolved = resolved
        self.warnedEarlyAction = warnedEarlyAction
        self.finaleAttempts = finaleAttempts
        self.allowEarlyOverride = allowEarlyOverride
    }

    enum CodingKeys: String, CodingKey {
        case objective, clues, readyThreshold, finalePrompt, signpost, resolved, warnedEarlyAction, finaleAttempts, allowEarlyOverride
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        objective = (try? c.decodeIfPresent(String.self, forKey: .objective)) ?? ""
        clues = (try? c.decodeIfPresent([CaseClue].self, forKey: .clues)) ?? []
        readyThreshold = (try? c.decodeIfPresent(Int.self, forKey: .readyThreshold)) ?? max(1, clues.count)
        finalePrompt = (try? c.decodeIfPresent(String.self, forKey: .finalePrompt)) ?? ""
        signpost = (try? c.decodeIfPresent(String.self, forKey: .signpost)) ?? ""
        resolved = (try? c.decodeIfPresent(Bool.self, forKey: .resolved)) ?? false
        warnedEarlyAction = (try? c.decodeIfPresent(Bool.self, forKey: .warnedEarlyAction)) ?? false
        finaleAttempts = (try? c.decodeIfPresent(Int.self, forKey: .finaleAttempts)) ?? 0
        allowEarlyOverride = (try? c.decodeIfPresent(Bool.self, forKey: .allowEarlyOverride)) ?? false
    }

    var discoveredClues: [CaseClue] { clues.filter(\.discovered) }
    var discoveredCount: Int { clues.filter(\.discovered).count }
    var isReadyForFinale: Bool { discoveredCount >= readyThreshold }

    func clue(id: String) -> CaseClue? {
        clues.first { $0.id == id }
    }

    /// Returns a clean, fresh copy of this blueprint with every plot point reset to `.unseen`,
    /// ready to embed into an exported `.phonodeck` file for someone else to play from scratch.
    func resetForExport() -> CaseBoard {
        var copy = self
        copy.resolved = false
        copy.warnedEarlyAction = false
        copy.finaleAttempts = 0
        for i in copy.clues.indices {
            copy.clues[i].stage = .unseen
            copy.clues[i].needsRedelivery = false
        }
        return copy
    }

    /// Consumes and returns any resolved plot points in `room` (or held by `partner`) whose
    /// previous reply stalled ("stand by / running scan now") without actually speaking the discovery.
    mutating func takeUndelivered(room: String, talkingTo partner: String) -> [CaseClue] {
        var out: [CaseClue] = []
        for i in clues.indices where clues[i].discovered && clues[i].needsRedelivery {
            let c = clues[i]
            let inRoom = room.isEmpty || c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame
            let samePartner = !partner.isEmpty && c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
            if inRoom || samePartner {
                clues[i].needsRedelivery = false
                out.append(clues[i])
            }
        }
        return out
    }

    /// The single active plot point in strict blueprint order (1 → 2 → 3 → Finale).
    /// Returns `nil` once all plot points are discovered (ready for Finale).
    var nextClueIndex: Int? {
        clues.firstIndex { !$0.discovered }
    }

    var nextClue: CaseClue? {
        nextClueIndex.map { clues[$0] }
    }

    /// Plot points currently waiting on discovery in this room (`.hooked`).
    func hookedClues(in room: String = "") -> [CaseClue] {
        clues.filter { c in
            c.stage == .hooked && (room.isEmpty || c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame)
        }
    }

    /// Active `.collaborate` plot point in `room` — strictly the single `nextClue` in blueprint order
    /// so plot points always happen in sequence (1 → 2 → 3 → Finale).
    /// Supports both character-anchored (`.person`, requiring the specialist present or addressed)
    /// and object/item-anchored (`.object`/`.item`, e.g. a data chip or terminal in a solo room).
    func activeLocalPole(room: String, talkingTo partner: String, presentPeople: [String] = []) -> CaseClue? {
        guard let c = nextClue else { return nil }
        guard c.stage != .resolved
                && c.gateKind == .collaborate
                && (room.isEmpty || c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame)
                && (c.gateTarget.isEmpty || clue(id: c.gateTarget)?.discovered == true)
        else { return nil }
        if c.sourceKind == .person {
            let matchesPartner = !partner.isEmpty && c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
            let matchesPresent = presentPeople.contains { $0.caseInsensitiveCompare(c.sourceName) == .orderedSame }
            guard matchesPartner || matchesPresent else { return nil }
        }
        return c
    }

    /// Marks the active `.unseen` `.collaborate` plot point (`nextClue`) in `room` as `.hooked`
    /// (present in room, hidden discovery not yet triggered)—used on silent arrivals or off-topic banter.
    @discardableResult
    mutating func hookLocal(room: String, talkingTo partner: String, presentPeople: [String] = []) -> [CaseClue] {
        guard let i = nextClueIndex else { return [] }
        let c = clues[i]
        guard c.stage == .unseen && c.gateKind == .collaborate else { return [] }
        let inRoom = c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame
        let prereqOK = c.gateTarget.isEmpty || (clue(id: c.gateTarget)?.discovered == true)
        guard inRoom && prereqOK else { return [] }
        if c.sourceKind == .person {
            let matchesPartner = !partner.isEmpty && c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
            let matchesPresent = presentPeople.contains { $0.caseInsensitiveCompare(c.sourceName) == .orderedSame }
            guard matchesPartner || matchesPresent else { return [] }
        }
        clues[i].stage = .hooked
        return [clues[i]]
    }

    /// Spoiler-free single next room in strict blueprint order (at most 1 room, never two options).
    func pendingRooms(excluding room: String = "") -> [String] {
        guard let next = nextClue, !next.room.isEmpty else { return [] }
        if !room.isEmpty, next.room.caseInsensitiveCompare(room) == .orderedSame { return [] }
        return [next.room]
    }

    /// Spoiler-free single next step destination (e.g. "Engineering Deck (Chief Engineer Nadia Koval)"
    /// or "Sensor Bay (Dr. Emil Sato, via The Bridge)"). NEVER lists two options or leaks hidden details.
    func nextStepLead(in a: Adventure? = nil, from room: String = "") -> String {
        guard let next = nextClue, !next.room.isEmpty else { return "" }
        if !room.isEmpty, next.room.caseInsensitiveCompare(room) == .orderedSame { return "" }
        let r = next.room
        let curRoom = a?.rooms.first(where: { $0.name.caseInsensitiveCompare(room) == .orderedSame }) ?? a?.room
        let directExits = (curRoom?.doors ?? []).map { $0.leadsTo.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var route = ""
        if !directExits.isEmpty,
           !directExits.contains(where: { $0.caseInsensitiveCompare(r) == .orderedSame }),
           let via = directExits.first {
            route = ", via \(via)"
        }
        if next.sourceKind == .person, !next.sourceName.isEmpty {
            return "\(r) (\(next.sourceName)\(route))"
        }
        return route.isEmpty ? r : "\(r) (\(route.dropFirst(2)))"
    }

    /// Spoiler-free summary of the single next room & person in order (alias for `nextStepLead`).
    func pendingLeadsSummary(in a: Adventure? = nil, excluding room: String = "") -> String {
        nextStepLead(in: a, from: room)
    }

    /// Active `.requiresClue` plot point held by `partner` (strictly `nextClue` in order).
    func eligibleConfrontations(talkingTo partner: String, room: String = "") -> [CaseClue] {
        guard !partner.isEmpty, let c = nextClue else { return [] }
        guard !c.discovered
                && c.sourceKind == .person
                && c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
                && (room.isEmpty || c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame)
                && c.gateKind == .requiresClue
                && (c.gateTarget.isEmpty || clue(id: c.gateTarget)?.discovered == true)
        else { return [] }
        return [c]
    }

    /// Unlocks `.open` plot point when it is the active `nextClue` in order.
    @discardableResult
    mutating func unlockOpen(room: String, talkingTo partner: String, inspectedObjects: [String]) -> [CaseClue] {
        guard let i = nextClueIndex else { return [] }
        let c = clues[i]
        guard !c.discovered && c.gateKind == .open else { return [] }
        let inRoom = c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame
        guard inRoom else { return [] }
        switch c.sourceKind {
        case .person:
            if !partner.isEmpty, c.sourceName.caseInsensitiveCompare(partner) == .orderedSame {
                clues[i].stage = .resolved
                return [clues[i]]
            }
        case .object:
            let objMatch = inspectedObjects.contains {
                $0.localizedCaseInsensitiveContains(c.sourceName) || c.sourceName.localizedCaseInsensitiveContains($0)
            }
            if objMatch {
                clues[i].stage = .resolved
                return [clues[i]]
            }
        case .item:
            break
        }
        return []
    }

    /// Unlocks `.trust` plot point when it is the active `nextClue` and `person` warms up in `rebuild`.
    @discardableResult
    mutating func unlockByTrust(person: String) -> [CaseClue] {
        guard !person.isEmpty, let i = nextClueIndex else { return [] }
        let c = clues[i]
        guard !c.discovered && c.gateKind == .trust else { return [] }
        let target = c.gateTarget.isEmpty ? c.sourceName : c.gateTarget
        if target.caseInsensitiveCompare(person) == .orderedSame {
            clues[i].stage = .resolved
            return [clues[i]]
        }
        return []
    }

    /// Unlocks `.requiresItem` (or `.item` source) plot point when it is the active `nextClue`.
    @discardableResult
    mutating func unlockByItem(_ item: String, recipient: String = "") -> [CaseClue] {
        let low = item.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !low.isEmpty, let i = nextClueIndex else { return [] }
        let c = clues[i]
        guard !c.discovered else { return [] }
        if c.sourceKind == .item {
            let target = c.sourceName.lowercased()
            if low.contains(target) || target.contains(low) {
                clues[i].stage = .resolved
                return [clues[i]]
            }
        }
        if c.gateKind == .requiresItem {
            let target = c.gateTarget.lowercased()
            let itemMatch = !target.isEmpty && (low.contains(target) || target.contains(low))
            let recMatch = recipient.isEmpty || c.sourceKind != .person || c.sourceName.caseInsensitiveCompare(recipient) == .orderedSame
            if itemMatch && recMatch {
                clues[i].stage = .resolved
                return [clues[i]]
            }
        }
        return []
    }

    /// Marks a plot point's hidden discovery as uncovered by ID.
    @discardableResult
    mutating func discover(id: String) -> CaseClue? {
        guard let i = clues.firstIndex(where: { $0.id == id && !$0.discovered }) else { return nil }
        clues[i].stage = .resolved
        return clues[i]
    }

    /// Plain-text summary of all plot points + finale for exported story traces.
    func blueprintMarkdown(currentRoom: String = "") -> String {
        var lines: [String] = [
            "Goal: \(objective)",
            "Progress: \(resolved ? "COMPLETE" : isReadyForFinale ? "READY FOR FINALE (\(discoveredCount)/\(clues.count))" : "\(discoveredCount)/\(clues.count) discovered")"
        ]
        for (idx, c) in clues.enumerated() {
            let mark = c.stage == .resolved ? "[✓]" : (c.stage == .hooked ? "[●]" : "[ ]")
            let hereTag = (!currentRoom.isEmpty && c.room.caseInsensitiveCompare(currentRoom) == .orderedSame) ? " · HERE" : ""
            let nextTag = c.nextPoles.isEmpty ? " → Finale" : " → " + c.nextPoles.joined(separator: ", ")
            lines.append("\(idx + 1). \(mark) \(c.title) (\(c.room) · \(c.sourceName)\(hereTag))\(nextTag)")
        }
        let finMark = resolved ? "[✓]" : (isReadyForFinale ? "[●]" : "[ ]")
        lines.append("\(clues.count + 1). \(finMark) Finale (activates at \(readyThreshold)/\(clues.count))")
        return lines.joined(separator: "\n")
    }

    /// Builds short, crystal-clear storyteller guidance lines (strictly anti-spoiler).
    /// Keeps prompt load light for 4B models: 1–2 concise notes instead of stacked meta-essays.
    func briefingLines(
        in a: Adventure,
        partner: String,
        room: String,
        newlyUnlocked: [CaseClue],
        newlyHooked: [CaseClue] = [],
        executingFinale: Bool = false,
        warnEarlyAction: Bool = false,
        missionInInquiry: Bool = false,
        commsTo: String = "",
        lingering: Bool = false
    ) -> [String] {
        var out: [String] = []
        let who = partner.isEmpty ? "the character" : Cards.first(partner)

        if executingFinale {
            let isPartialOverride = discoveredCount < readyThreshold
            if !missionInInquiry, !discoveredClues.isEmpty {
                let known = discoveredClues.map { "• \($0.title): \(Fovea.clip($0.detail, 280))" }.joined(separator: " ")
                if isPartialOverride {
                    out.append("DISCOVERED SO FAR (use ONLY these — the player has overruled waiting for any unchecked rooms, so ignore any earlier mention of fetching another specialist): \(known)")
                } else {
                    out.append("DISCOVERED SO FAR: \(known)")
                }
            }
            if !finalePrompt.isEmpty, !isPartialOverride {
                out.append("CLIMAX PAYOFF: \(finalePrompt)")
            }
            if isPartialOverride {
                out.append("EXECUTE FINALE NOW (BLIND OVERRIDE ACCEPTED — PRIORITY #1): The player has made their call as commander to act right now without waiting for unchecked rooms. Have \(who) give one brief, taut nod of acceptance (never arguing, refusing, or asking for another confirmation, and never mentioning unchecked rooms or missing scans), then immediately throw the controls and carry out the maneuver right now with real tension and rough edges from acting blind, bringing the crisis to a complete, vivid conclusion in THIS single reply (about 160–240 words). Narrate in second person ('you'), NEVER 'I' outside quotes.")
            } else {
                out.append("EXECUTE FINALE NOW (PRIORITY #1): The player ALREADY gave their final word—do NOT re-ask for confirmation ('You want those fired now?'), do NOT linger on room arrival/greeting, and do NOT stall with 'stand by' or countdowns. Begin the climax immediately in the opening sentences and play out the ENTIRE vivid resolution all the way to a complete, warm, settled ending in THIS single reply (about 160–240 words). Narrate in second person ('you'), NEVER 'I' outside quotes.")
            }
            return out
        }

        let localHooked = hookedClues(in: room).filter { c in
            c.sourceKind != .person || partner.isEmpty || c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
        }

        if resolved {
            if allowEarlyOverride {
                out.append("MISSION COMPLETE: The crisis is completely behind you! Let characters genuinely unwind, savor the relief, and follow whatever relaxed aftermath conversation or shore-leave moment the player wants next—do NOT reopen solved technical dilemmas, restart any countdown, or ask for another operational command.")
            } else {
                out.append("MISSION COMPLETE: The story's climax is completely behind you! Let characters genuinely unwind, savor the warmth and resolution, and follow whatever relaxed aftermath conversation or quiet moment the player wants next—do NOT reopen already-settled beats, restart any countdown, or ask for another final decision.")
            }
            return out
        }

        if warnEarlyAction {
            let pending = pendingLeadsSummary(in: a, excluding: room)
            let uncheckedText = pending.isEmpty ? "another room" : pending
            out.append("EARLY COMMAND — WARN ONCE IN CHARACTER: The player is giving the go-ahead before checking \(uncheckedText). Have \(who) pause calmly—do NOT start or engage the final sequence yet—explicitly mention aloud in spoken quotes that \(uncheckedText) still hasn't reported in, and ask once if they want to check there first or proceed blind anyway.")
            return out
        }

        // Outgoing radio/comms call to an away officer: let THAT officer answer directly over the
        // speaker in their own voice without spoiling their room's hidden breakthrough remotely or
        // letting a local bystander hijack the call.
        if !commsTo.isEmpty, newlyUnlocked.isEmpty {
            let remoteName = Cards.first(commsTo)
            if let next = nextClue,
               !next.discovered,
               next.sourceName.caseInsensitiveCompare(commsTo) == .orderedSame {
                let surface = next.hook.isEmpty ? next.hint : next.hook
                let destRoom = next.room.isEmpty ? "their station" : next.room
                out.append("RADIO CALL WITH \(remoteName.uppercased()): Have \(remoteName) answer directly over the comm speaker in their own voice (do NOT let someone else in \(room) hijack the reply!). \(remoteName) is busy with the hands-on situation in \(destRoom) (\(Fovea.clip(surface, 170)))—let them react naturally, keep the hidden breakthrough secret over comms, and ask you to come to \(destRoom) in person so you can work through it together.")
            } else {
                out.append("RADIO CALL WITH \(remoteName.uppercased()): Have \(remoteName) answer directly over the comm speaker in their own voice (VOICE ONLY—they are NOT in \(room)), keeping any undiscovered secrets in their room unspoiled.")
            }
            return out
        }

        // 1. Newly uncovered discovery (stall-proof, complete, natural prose + real character speech; second-person narration only!).
        if !newlyUnlocked.isEmpty {
            for c in newlyUnlocked {
                if c.sourceKind != .person {
                    let objLabel = c.sourceName.isEmpty ? "the object here" : c.sourceName
                    out.append("DISCOVERY UNLOCKED (\(c.title) — PRIORITY #1 THIS TURN): \(c.detail) — Play out ALL of this discovery RIGHT NOW through \(objLabel) and the people present (direct playback, readout, close inspection, and each character's own spoken reaction—it works immediately; narrate physical details in second-person prose 'you', NEVER 'I' outside quotes, and NEVER have a character recite stage directions verbatim inside quotes; NEVER stall with 'loading', 'handshake pending', 'needs a signature', or 'stand by', and NEVER invent extra prerequisites).")
                } else {
                    out.append("DISCOVERY UNLOCKED (\(c.title) — PRIORITY #1 THIS TURN): \(c.detail) — Play out ALL of this breakthrough RIGHT NOW in this reply, before riffing on anything else: narrate any physical events or actions naturally in second-person prose ('you', NEVER 'I' outside quotes), and let \(who) (and any other named character in the beat) speak their own real words, findings, or confessions aloud in natural spoken quotes—NEVER have a character recite stage directions or narrate another person's actions verbatim inside quotes! Everything happens and completes immediately right now—NEVER stall with 'not decoded yet', 'in thirty seconds', 'please stand by', 'running it now', or 'wait for readings to clear'.")
                }
            }
        }

        // 2. Local scene beat still waiting on discovery: stay present here, zero next-room push!
        if !newlyHooked.isEmpty {
            for c in newlyHooked {
                let surface = c.hook.isEmpty ? c.hint : c.hook
                if c.sourceKind != .person {
                    let objLabel = c.sourceName.isEmpty ? "what is waiting here" : c.sourceName
                    out.append("SCENE HERE: \(surface) Draw the player's eye naturally to \(objLabel) here in \(room) so they can inspect or interact with it, keep the hidden discovery unspoiled until they actually engage with it, and do NOT tell them to leave for another room yet.")
                } else {
                    out.append("SCENE HERE: \(surface) Have \(who) react naturally to how the player arrived, lay out this hands-on situation and what \(who) needs from the player right here clearly, keep the hidden breakthrough secret until the player acts or asks, and do NOT tell them to leave for another room yet.")
                }
            }
            return out
        } else if !localHooked.isEmpty, newlyUnlocked.isEmpty {
            for c in localHooked {
                let surface = c.hook.isEmpty ? c.hint : c.hook
                if c.sourceKind != .person {
                    let objLabel = c.sourceName.isEmpty ? "the clue here" : c.sourceName
                    out.append("SCENE HERE (STILL OPEN): React naturally to what the player just did or examined—keep \(objLabel) clearly visible in front of them (\(surface)) without spoiling its hidden contents until they interact with it, and do NOT tell them to leave yet.")
                } else {
                    out.append("SCENE HERE (STILL OPEN): React warmly and naturally to what the player just did or said—living presence comes first! Keep this situation lightly in the background (\(surface)) without spoiling the discovery or telling them to leave yet.")
                }
            }
            return out
        }

        // 3. Already discovered context (unclipped so multi-part discoveries never lose their second half).
        let already = discoveredClues.filter { d in !newlyUnlocked.contains(where: { $0.id == d.id }) }
        if !already.isEmpty, !missionInInquiry {
            let lines = already.map { "• \(Fovea.clip($0.detail, 280))" }.joined(separator: " ")
            out.append("ALREADY UNCOVERED (verified & done — do NOT ask the player to re-verify or repeat these solved steps): \(lines)")
        }

        // 4. Optional subtle cue for the active `.requiresClue` beat in this room (only if it is `nextClue`).
        if !partner.isEmpty, let c = nextClue,
           !c.discovered,
           c.gateKind == .requiresClue,
           c.sourceKind == .person,
           c.sourceName.caseInsensitiveCompare(partner) == .orderedSame,
           (c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame),
           !c.hint.isEmpty {
            out.append("SUBTLE CUE FOR \(who.uppercased()) (do NOT spoil unless asked): \(c.hint)")
        }

        // 5. Next step / Finale / Quiet presence (strictly ONE step in order — never two options).
        if isReadyForFinale {
            if !newlyUnlocked.isEmpty {
                // Keep the newly unlocked 3rd discovery as the star of THIS reply without burying it under a huge finale block.
                let latestPull = newlyUnlocked.last?.pull ?? ""
                if !latestPull.isEmpty {
                    out.append("NEXT STEP: \(latestPull)")
                } else {
                    out.append("NEXT STEP: After sharing the full discovery above aloud, let the player know all pieces are in place for their final command.")
                }
            } else if !finalePrompt.isEmpty {
                out.append("READY FOR FINALE: \(finalePrompt)")
                out.append("PACING: Everything is ready—do NOT invent extra errands, waiting steps, or room visits; summarize the ready plan crisply and invite the player's single final command.")
            }
        } else if let next = nextClue {
            let nextInThisRoom = next.room.isEmpty || next.room.caseInsensitiveCompare(room) == .orderedSame
            if nextInThisRoom {
                out.append("PRESENCE FIRST: Let the player soak in the room and talk naturally—do NOT dump a list of rooms or choices until they ask, and never tell them to stay put while you handle things remotely.")
            } else {
                let nextLead = nextStepLead(in: a, from: room)
                let isLaterBeatRoom = newlyUnlocked.isEmpty && clues.contains {
                    !$0.discovered && $0.id != next.id && !$0.room.isEmpty
                        && $0.room.caseInsensitiveCompare(room) == .orderedSame
                }
                if isLaterBeatRoom, !nextLead.isEmpty {
                    out.append("NEXT STEP FIRST: The player came here early before completing \(nextLead). Have \(who) greet them naturally, say things on their end aren't ready yet (do NOT reveal or invent any findings here), and explicitly tell them aloud in spoken quotes to check in at \(nextLead) first—name both the place and person clearly so the player knows where to go. Never offer two options or split up.")
                } else {
                    let latestPull = (newlyUnlocked.last?.pull.isEmpty == false ? newlyUnlocked.last!.pull : discoveredClues.last(where: { !$0.pull.isEmpty })?.pull) ?? ""
                    if !nextLead.isEmpty {
                        let nextLine = latestPull.isEmpty ? "Encourage the player in person to head to \(nextLead) next." : latestPull
                        if missionInInquiry && newlyUnlocked.isEmpty {
                            out.append("PLAYER ASKED WHAT TO DO NEXT — ANSWER DIRECTLY: Everything in \(room) is ALREADY COMPLETE (do NOT replay finished levers, consoles, or procedures from earlier turns!). Have \(who) answer plainly and warmly in spoken quotes that \(room) is wrapped up and the single next step is \(nextLead). \(nextLine)")
                        } else if lingering && newlyUnlocked.isEmpty {
                            let bg = latestPull.isEmpty ? "" : " (Background if they ask what comes next or whether to wait: \(latestPull))"
                            out.append("STAY PRESENT IN \(room.uppercased()): Everything required in \(room) is complete—do NOT re-open or try to settle a later-act finale right here. Stay warm and present while the player lingers without rushing or shooing them out to \(nextLead) (and never claim \(who) is abandoning their post to go with them unless invited). If they ask what comes next or whether to move on, answer plainly and point them to \(nextLead).\(bg)")
                        } else {
                            out.append("NEXT STEP: \(nextLine) (Go ONLY to \(nextLead) next — mention it warmly without rushing or shooing the player out if they want to linger, focus on this single step in order, never present two options or split up, never tell the player to stay seated while \(who) coordinates remotely, and do not start the finale yet.)")
                        }
                    } else if !latestPull.isEmpty {
                        out.append("NEXT STEP: \(latestPull)")
                    }
                }
            }
        }
        return out
    }

    /// Spoiler-free status summary for `Inquiry`. NEVER prints locked beat titles, hidden details,
    /// or multiple parallel room options—only the single next step in order.
    func statusSummary(in a: Adventure) -> String {
        var lines: [String] = ["Goal: \(objective)"]
        if discoveredClues.isEmpty {
            lines.append("Discovered so far: none yet.")
        } else {
            lines.append("Discovered (\(discoveredCount)/\(clues.count)): " + discoveredClues.map { "\($0.title) — \($0.detail)" }.joined(separator: "; "))
        }
        if resolved {
            lines.append("Status: Complete!")
        } else if isReadyForFinale {
            lines.append("Status: All key discoveries are in — ready for the player's final command.")
        } else if let next = nextClue {
            let nextInThisRoom = next.room.isEmpty || next.room.caseInsensitiveCompare(a.location) == .orderedSame
            if nextInThisRoom {
                lines.append("Current step: right here in \(a.location) with \(next.sourceName) — work this out here before moving on.")
            } else {
                let nextLead = nextStepLead(in: a, from: a.location)
                if !nextLead.isEmpty {
                    lines.append("Next step: \(nextLead).")
                }
            }
        }
        return lines.joined(separator: " ")
    }

    /// Deterministic gate for running the commit/finale check.
    static func shouldCheckCommit(
        board: CaseBoard,
        arrivedNow: Bool,
        spokeOnArrival: Bool,
        newlyUnlockedCount: Int = 0,
        pendingRedeliveryCount: Int = 0,
        isCommsSummon: Bool = false,
        currentRoom: String = "",
        input: String
    ) -> Bool {
        guard !board.resolved else { return false }
        guard newlyUnlockedCount == 0 else { return false }
        guard pendingRedeliveryCount == 0 else { return false }
        guard !isCommsSummon else { return false }
        if arrivedNow && !board.isReadyForFinale { return false }
        if arrivedNow && !spokeOnArrival { return false }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if board.isReadyForFinale { return true }
        // Only tactical crisis stories allow an early "go in blind" override before all poles are discovered.
        guard board.allowEarlyOverride else { return false }
        // Never fire an early/blind override while standing in the room of the next unchecked pole
        // (the player came here to engage this beat, not skip it!).
        if !currentRoom.isEmpty,
           let next = board.nextClue,
           !next.room.isEmpty,
           next.room.caseInsensitiveCompare(currentRoom) == .orderedSame {
            return false
        }
        if board.warnedEarlyAction { return true }
        guard board.discoveredCount >= 2 else { return false }
        if trimmed.contains("?") { return false }
        return true
    }

    /// True when a pole's trigger specifically requires giving an order, authorization, or direct
    /// activation (e.g. "Order the first full-power intermix...") rather than asking a general
    /// status/options/briefing question.
    static func isActionOrderTrigger(_ trigger: String) -> Bool {
        let t = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        let startsWithOrder = t.range(
            of: #"(?i)^(order|command|authorize|activate|engage|ignite|fire|launch|give\s+the\s+(order|word|command))\b"#,
            options: .regularExpression
        ) != nil
        guard startsWithOrder else { return false }
        let allowsInquiry = t.range(
            of: #"(?i)\bor\s+ask\b|\bask\s+(?:\w+\s+)?(?:for\s+options|about\s+the\s+situation|what\s+failed|what\s+to\s+do|how\s+to|who\s+is)\b"#,
            options: .regularExpression
        ) != nil
        return !allowsInquiry
    }

    /// Clean 1-question trigger check: did the player do or ask something that uncovers this plot point's hidden discovery?
    /// Separates physical arrival/action from spoken dialogue so combined "walk in + ask specialist" turns
    /// evaluate the player's actual question/request to `partner` instead of tripping on the walking prefix.
    @MainActor
    static func collaborationPrompt(
        clue: CaseClue,
        partner: String,
        input: String,
        alreadyHooked: Bool,
        arrivedNow: Bool = false,
        parts: (did: String, said: String)? = nil,
        lastReply: String = ""
    ) -> String {
        let surface = clue.hook.isEmpty ? clue.title : clue.hook
        let topic = clue.trigger.isEmpty ? clue.title : clue.trigger
        let split = TurnRouter.splitTurn(input: input, parts: parts)
        let isObjectPole = clue.sourceKind != .person || partner.isEmpty
        let isActionOrder = !isObjectPole && isActionOrderTrigger(topic)
        let targetLabel = isObjectPole
            ? (clue.sourceName.isEmpty ? "the room/object" : clue.sourceName)
            : partner
        let priorContextLine: String = {
            guard !arrivedNow, !lastReply.isEmpty else { return "" }
            let trimmed = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "" }
            let tail = trimmed.count <= 200 ? trimmed : "…" + String(trimmed.suffix(195))
            return "JUST BEFORE THIS, \(targetLabel.uppercased()) SAID/DID: \(tail)\n"
        }()
        let playerBlock: String = {
            if isObjectPole {
                let arrivalHead = arrivedNow
                    ? "PLAYER JUST WALKED INTO THIS ROOM (any spoken line below may be a parting remark to the previous room, NOT an action on \(targetLabel)):\n"
                    : ""
                if !split.did.isEmpty, !split.said.isEmpty {
                    return arrivalHead + "PLAYER ACTION: \(Fovea.clip(split.did, 150))\nPLAYER SAYS: \"\(Fovea.clip(split.said, 200))\""
                }
                if !split.said.isEmpty {
                    return arrivalHead + "PLAYER SAYS: \"\(Fovea.clip(split.said, 240))\""
                }
                return arrivalHead + "PLAYER ACTION: \(Fovea.clip(input, 260))"
            }
            if arrivedNow, !split.said.isEmpty {
                return "PLAYER JUST WALKED INTO THIS ROOM (any spoken line below may be a parting or travel remark to their companion before arriving—NOT yet addressed to \(partner.uppercased()) unless it clearly speaks to \(partner.uppercased()) or asks about the local work here): \"\(Fovea.clip(split.said, 240))\""
            }
            if !split.did.isEmpty, !split.said.isEmpty {
                return "PLAYER ACTION: \(Fovea.clip(split.did, 150))\nPLAYER SAYS TO \(partner.uppercased()): \"\(Fovea.clip(split.said, 200))\""
            }
            if !split.said.isEmpty {
                return "PLAYER SAYS TO \(partner.uppercased()): \"\(Fovea.clip(split.said, 240))\""
            }
            return "PLAYER ACTION: \(Fovea.clip(input, 260))"
        }()
        let engageHint: String = {
            if isObjectPole {
                return "explicitly mentioning, asking about, inspecting, reading, touching, activating, or accepting an offer to look at \(targetLabel)"
            }
            if isActionOrder {
                return "actually giving the order, authorization, or go-ahead described in TRIGGER (including inviting a companion to give the order, or saying \"make it so\" / \"go ahead\" / \"do it\" right after \(targetLabel) asked for the word)"
            }
            return "asking \(targetLabel) about the situation/options/plan, checking a relevant console/object, acting on what \(targetLabel) just asked, or offering hands-on help"
        }()
        let specificRule: String = {
            if isObjectPole {
                return "\nIMPORTANT: This discovery is on an OBJECT (\(targetLabel))—answer \"yes\" ONLY if the player actually mentions, asks about, looks at, touches, reads, or agrees to inspect \(targetLabel) (or its inscription/contents). Merely introducing yourself, greeting an officer, or standing in the same room is ALWAYS \"no\"!"
            }
            if isActionOrder {
                return "\nIMPORTANT: TRIGGER requires an actual order, go-ahead, or direct action—merely asking for a status readout, checking what is stable or ready right now, or asking how things look BEFORE giving the order is ALWAYS \"no\"!"
            }
            return ""
        }()
        return """
        SCENE: \(Fovea.clip(surface, 200))
        TRIGGER THAT UNCOVERS THE DISCOVERY: \(Fovea.clip(topic, 200))
        \(priorContextLine)\(playerBlock)

        Decide ONLY whether what the player just asked, proposed, or did engages the trigger above (including \(engageHint) → "yes"), OR whether it is merely arriving in the room, radioing or summoning someone in another room (never treat calling someone else as a "precursor" to triggering the local discovery here!), a travel/tour remark to a companion while heading here ("I'll take your lead", "Show me where we should go next", "Acknowledged, I'll proceed to the ready room", "I'll be there in a minute"), greetings or polite self-introductions ("Sir?", "Hello", "Morning", "My name is Captain…", "Pleasure to meet you"), sitting/glancing around generally, unrelated small talk, joking around, or off-topic banter (→ "no").\(specificRule)
        The player uses voice dictation, so forgive obvious speech-to-text typos that clearly fit the moment (e.g., "I sigh the paper" right after being asked to sign an indent → "yes").

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "engaged":
        {"why":"one short sentence","engaged":"yes or no"}
        The form:
        """
    }

    @MainActor
    static func parseCollaboration(_ raw: String) -> Bool {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let v = ((m["engaged"] as? String) ?? (m["triggered"] as? String) ?? (m["answer"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .,\n\"'")).lowercased()
        return v == "yes" || v == "true" || (m["engaged"] as? Bool == true)
    }

    /// Think-first AI prompt run ONLY when talking to an NPC who has an eligible `.requiresClue` plot point.
    static func confrontationPrompt(clue: CaseClue, partner: String, input: String) -> String {
        let topic = clue.trigger.isEmpty ? clue.title : "\(clue.title) (\(clue.trigger))"
        return """
        Decide ONLY whether the player is asking about, mentioning, pressing on, or gently confronting \(partner) regarding: \(topic).

        PLAYER: \(Fovea.clip(input, 260))

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "asked":
        {"why":"one short sentence","asked":"yes or no"}
        The form:
        """
    }

    @MainActor
    static func parseConfrontation(_ raw: String) -> Bool {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let v = ((m["asked"] as? String) ?? (m["answer"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .,\n\"'")).lowercased()
        return v == "yes" || v == "true" || (m["asked"] as? Bool == true)
    }

    /// Think-first AI prompt to detect when the player gives the final go-ahead/order
    /// or takes direct execution action to finish the story.
    static func finaleCommandPrompt(
        objective: String,
        input: String,
        lastReply: String,
        ready: Bool = true,
        finaleHint: String = ""
    ) -> String {
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = recent.isEmpty ? "" : "\nPREVIOUS MOMENT: \(Fovea.clip(String(recent.suffix(220)), 220))"
        let climaxLine = (ready && !finaleHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ? "\nFINAL ACTION TO FINISH THE STORY: \(Fovea.clip(finaleHint, 180))"
            : ""
        let status = ready
            ? "All key discoveries are in. Decide ONLY whether the player is NOW ordering, authorizing, choosing, or directly executing the FINAL action that completes GOAL right now."
            : "Unchecked rooms remain—this is NOT ready for the finale yet. Answer \"yes\" ONLY if the player explicitly overrides waiting and orders immediate final execution right now (e.g. \"go in blind\", \"execute now anyway\", \"masked pull green light\"); otherwise answer \"no\"."
        return """
        GOAL: \(Fovea.clip(objective, 200))\(climaxLine)\(tail)
        PLAYER NOW: \(Fovea.clip(input, 240))

        \(status)
        Answer "yes" ONLY for an unmistakable present-tense command, authorization, or final choice that directly triggers GOAL right now—including direct commands ("engage", "green light", "make it so", "begin the sequence", "let's wrap this up", "go in blind"), polite captain/leader departure orders phrased as questions when departure IS the goal ("Can you take us out?", "Take us out, helm?", "Can we get underway?", "Shall we depart?"), "yes" right after being asked to initiate the climax, naming/choosing the final words/motto when that is the goal, or administering the cure.
        ALWAYS answer "no" if the player is:
        - answering an NPC's personal, reflective, or hypothetical question about what excites them, what they look forward to, or how they feel (e.g. replying "That first command to take her out." to "what excites you most?" is describing a feeling, NOT giving an order right now!)
        - making a conversational remark, aphorism, agreement, greeting, or polite reply to an NPC's comment ("Context is king!", "The transit was not too jarring", "Good to meet you", "Thank you") with no explicit command to act right now
        - walking/moving to another room or announcing they will head there first ("I'll head to the bridge", "let me go back to the bridge")
        - assigning crew/people to different rooms or stations ("you go to engineering, I'll head to the bridge", "stay down here")
        - summoning someone over radio ("report to the bridge", "come up here")
        - checking a console/object or asking an uncertain planning question ("do we still need to check engineering?", "where do I go?").

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "execute":
        {"why":"one short sentence","execute":"yes or no"}
        The form:
        """
    }

    @MainActor
    static func parseFinaleCommand(_ raw: String) -> Bool {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let v = ((m["execute"] as? String) ?? (m["answer"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .,\n\"'")).lowercased()
        return v == "yes" || v == "true" || (m["execute"] as? Bool == true)
    }

    /// Think-first post-reply verification prompt (in background rebuild, 0 ms player wait).
    /// Passes the full reply (up to 3200 chars so climax endings are never clipped mid-sentence!).
    static func verifyResolutionPrompt(
        objective: String,
        reply: String,
        partialExecution: Bool = false,
        finaleHint: String = ""
    ) -> String {
        let partialNote = partialExecution
            ? "\nNOTE: The player intentionally overrode a warning to execute early/blind with partial intel—answer \"yes\" if the ordered maneuver was actually carried out to an outcome, even though unchecked rooms were skipped."
            : ""
        let climaxNote = (!partialExecution && !finaleHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ? "\nEXPECTED FINAL CLIMAX: \(Fovea.clip(finaleHint, 240))"
            : ""
        return """
        GOAL: \(Fovea.clip(objective, 200))\(climaxNote)\(partialNote)
        STORY REPLY THAT JUST PLAYED:
        \(StoryEngine.replyWindow(reply, max: 3200))

        IMPORTANT: Any earlier preparation steps listed in GOAL (finding a patrol, checking rooms, patching wires, running scans, touring decks) were ALREADY completed in earlier turns—NEVER answer "no" just because THIS reply didn't repeat those earlier steps!
        QUESTION: Did the reply above carry out the FINAL rescue, maneuver, decision, or emotional climax and show it reaching an outcome?
        Answer "yes" if the final climax action was carried out (e.g., the flares fired and the patrol scrambled to safety, the burn/cushion succeeded, or the final words/choice landed) and the story reached its outcome—EVEN IF earlier setup steps aren't re-narrated or a character adds a warm closing remark at the end.
        Answer "no" ONLY if the characters refused to act, haven't started the final climax yet, or told the player to go somewhere else before acting.

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "resolved":
        {"why":"one short sentence","resolved":"yes or no"}
        The form:
        """
    }

    @MainActor
    static func parseResolutionCheck(_ raw: String) -> Bool {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let v = ((m["resolved"] as? String) ?? (m["answer"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .,\n\"'")).lowercased()
        return v == "yes" || v == "true" || (m["resolved"] as? Bool == true)
    }

    /// Background check (0 ms player wait) verifying that an NPC actually shared a newly unlocked
    /// discovery aloud rather than stalling with "please stand by / running scan now".
    /// True when a clue's detail explicitly specifies a verbatim phrase, codeword, or password
    /// that must actually be spoken aloud (rather than a general finding/plan).
    static func requiresVerbatimPhrase(_ detail: String) -> Bool {
        let low = detail.lowercased()
        if low.range(of: #"\b(phrase|codeword|code\s+word|passphrase|password|countersign|words? to say)\b"#, options: .regularExpression) != nil {
            return true
        }
        // Only treat a quoted span as a required verbatim phrase when introduced as words/code to speak aloud,
        // NOT casual narrative scare-quotes like "admits Brandt left 'something for his successor' in the Ready Room".
        if detail.range(of: #"(?i)\b(say|speak|utter|recite|repeat|override|code|command|motto|signal|aloud|reads?)\b[^.!?\n]{0,24}['"“‘][^'"”’]{3,60}['"”’]"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    static func verifyDeliveryPrompt(clue: CaseClue, reply: String) -> String {
        let needsPhrase = requiresVerbatimPhrase(clue.detail)
        let askWhat = needsPhrase
            ? "Did the reply actually deliver the concrete breakthrough, story reveal, or required words described in DISCOVERY EXPECTED IN REPLY?"
            : "Did the reply actually deliver THIS room's main story beat, event, revelation, finding, or fix described in DISCOVERY EXPECTED IN REPLY?"
        let yesClause = needsPhrase
            ? "- Answer \"yes\" if STORY REPLY THAT JUST PLAYED itself actually delivers the expected beat, finding, fix, or required words/phrase (even in different words, paraphrased, with a slight number slip, with numbers spelled out like \"two hundred\" for \"200\", or after an opening like \"running scan now...\" that then reports actual results)—AND ALSO answer \"yes\" if after delivering THIS room's beat they naturally warn that another room/person still needs to provide the NEXT piece (pointing to the next room is a normal handoff, NOT an incomplete discovery!)."
            : "- Answer \"yes\" if STORY REPLY THAT JUST PLAYED actually conveys the gist of THIS room's core story beat, event, character revelation, finding, or fix from DISCOVERY EXPECTED IN REPLY (even if paraphrased, missing one secondary detail, with a slight number slip like \"hundred and twelve\" for \"1,012\", with numbers spelled out like \"two hundred\" for \"200\", or after an opening like \"running scan now...\" that then reports actual results)—EVEN IF they also note that another room/person still needs to provide the NEXT piece (e.g. \"still need Dr. Sato's bio-telemetry lock\" or \"now head to X\" is a normal handoff to the next step, NOT an incomplete discovery!). Do NOT require a technical scan result if DISCOVERY EXPECTED IN REPLY is an activation, confession, or character moment!"
        let noClause = needsPhrase
            ? "- Answer \"no\" ONLY if the character stalled (\"stand by\", \"not decoded yet\", \"running scan now\" without results), withheld or only teased a vague partial hint without stating the actual finding/phrase (\"there's a phrase you need to say\" WITHOUT actually speaking the phrase itself!), or gave small talk without delivering THIS room's concrete beat."
            : "- Answer \"no\" ONLY if the character stalled (\"stand by\", \"not decoded yet\", \"running scan now\" without giving any results yet), withheld or only teased a vague partial hint without delivering what is in DISCOVERY EXPECTED IN REPLY, or gave pure small talk completely missing DISCOVERY EXPECTED IN REPLY."
        return """
        DISCOVERY EXPECTED IN REPLY: \(Fovea.clip(clue.detail, 260))
        STORY REPLY THAT JUST PLAYED:
        \(StoryEngine.replyWindow(reply, max: 3200))

        QUESTION: Check STRICTLY what is written in STORY REPLY THAT JUST PLAYED (never copy facts from DISCOVERY EXPECTED IN REPLY unless they actually appear in STORY REPLY THAT JUST PLAYED!). \(askWhat)
        \(yesClause)
        \(noClause)

        Output ONLY one JSON object — first write 1 short sentence in "why" citing ONLY what STORY REPLY THAT JUST PLAYED actually said, THEN set "delivered":
        {"why":"one short sentence","delivered":"yes or no"}
        The form:
        """
    }

    @MainActor
    static func parseDeliveryCheck(_ raw: String) -> Bool {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let v = ((m["delivered"] as? String) ?? (m["answer"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .,\n\"'")).lowercased()
        if v == "no" || v == "false" || (m["delivered"] as? Bool == false) { return false }
        return true
    }

    /// Auto-generates a simple 3-discovery + Finale (4 Plot Points) blueprint for custom Guided Stories.
    static func blueprintPrompt(adventure a: Adventure) -> String {
        let castLines = a.cast.filter { !$0.isPlayer }.prefix(4).map { c in
            let w = a.whereabouts.first { $0.name.caseInsensitiveCompare(c.name) == .orderedSame }
            let loc = (w?.here == false ? w?.leftAt : a.location) ?? a.location
            return "- \(c.name) (\(c.role.isEmpty ? "character" : c.role), in \(loc.isEmpty ? "opening room" : loc)): \(Fovea.clip(c.desc, 100))"
        }.joined(separator: "\n")
        let placeList = ([a.location] + a.places).filter { !$0.isEmpty }
        var uniquePlaces: [String] = []
        for p in placeList where !uniquePlaces.contains(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) {
            uniquePlaces.append(p)
        }
        let goal = a.setup.goal.isEmpty ? (a.setup.hook.isEmpty ? a.setup.describe : a.setup.hook) : a.setup.goal
        return """
        Design a simple, strictly sequential 4-Plot-Point blueprint (3 hidden discoveries in order + 1 finale) for this interactive audio story.
        Everything happens in strict order: Plot Point 1 → Plot Point 2 → Plot Point 3 → Finale.
        Keep each plot point crystal clear in plain English: what's on the surface, the ONE hidden thing to discover there, and what triggers moving on to ONLY the single next plot point (never offer two rooms or parallel options at once).

        TITLE: \(a.title)
        PREMISE: \(Fovea.clip(a.bible, 380))
        GOAL: \(Fovea.clip(goal, 220))
        PLACES: \(uniquePlaces.prefix(4).joined(separator: ", "))
        CAST (use ONLY these exact names):
        \(castLines)

        Output ONLY one JSON object matching this exact schema:
        {"objective":"one clear sentence summarizing the story","countdown_minutes":0,"countdown_label":"","spatial_frame":"compass or shipboard","poles":[{"id":"short_id","title":"spoiler-free short title","room":"exact place name","holder":"exact character name from CAST","scene":"what is on the surface before discovery","hidden":"the hidden truth or breakthrough discovered here","trigger":"what the player asks or checks to uncover it","next_step":"sends the player to ONLY the single next room/person in order (never two options)","next":["next_id"]}],"finale":"what happens once all discoveries are in and the player makes their final call"}
        Note: set countdown_minutes to the real time limit in minutes (e.g. 20) and countdown_label to what happens when time runs out ONLY if the premise has a real ticking clock; otherwise leave countdown_minutes 0 and countdown_label empty. Use "shipboard" for spatial_frame ONLY on a starship, vessel, or submarine; otherwise "compass".
        The form:
        """
    }

    /// Deterministically validates an LLM-generated Story Blueprint against real cast & places in `a`.
    @MainActor
    static func parseBlueprint(_ raw: String, in a: Adventure) -> CaseBoard? {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let objective = JSONExtract.text(m["objective"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let finale = JSONExtract.text(m["finale"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !objective.isEmpty, let rawPoles = m["poles"] as? [Any], !rawPoles.isEmpty else { return nil }

        let nonPlayerCast = a.cast.filter { !$0.isPlayer }
        guard !nonPlayerCast.isEmpty else { return nil }
        let knownPlaces = ([a.location] + a.places).filter { !$0.isEmpty }

        var clues: [CaseClue] = []
        var seenIDs: Set<String> = []

        for (idx, item) in rawPoles.prefix(4).enumerated() {
            guard let p = item as? [String: Any] else { continue }
            let pm = JSONExtract.plainKeys(p)
            let rawID = JSONExtract.text(pm["id"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                .replacingOccurrences(of: "[^a-z0-9_]", with: "_", options: .regularExpression)
            let id = (!rawID.isEmpty && !seenIDs.contains(rawID)) ? rawID : "beat_\(idx + 1)"
            let title = JSONExtract.text(pm["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let hiddenText = JSONExtract.text(pm["hidden"]).isEmpty
                ? JSONExtract.text(pm["detail"]).trimmingCharacters(in: .whitespacesAndNewlines)
                : JSONExtract.text(pm["hidden"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count > 2, hiddenText.count > 10 else { continue }

            let holderRaw = JSONExtract.text(pm["holder"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedHolder = TurnRouter.resolvePerson(holderRaw, in: a, includeElsewhere: true)
                ?? nonPlayerCast[idx % nonPlayerCast.count].name

            let roomRaw = JSONExtract.text(pm["room"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedRoom = knownPlaces.first(where: { $0.caseInsensitiveCompare(roomRaw) == .orderedSame })
                ?? knownPlaces.first(where: { !roomRaw.isEmpty && ($0.localizedCaseInsensitiveContains(roomRaw) || roomRaw.localizedCaseInsensitiveContains($0)) })
                ?? a.location

            let gateRaw = JSONExtract.text(pm["gate"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let requiresRaw = JSONExtract.text(pm["requires"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let isSecret = (gateRaw.contains("secret") || gateRaw.contains("clue")) && !requiresRaw.isEmpty && seenIDs.contains(requiresRaw)
            let gateKind: CaseClue.GateKind = isSecret ? .requiresClue : .collaborate

            let sceneRaw = JSONExtract.text(pm["scene"]).isEmpty
                ? JSONExtract.text(pm["hook"]).trimmingCharacters(in: .whitespacesAndNewlines)
                : JSONExtract.text(pm["scene"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let trigger = JSONExtract.text(pm["trigger"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let nextStep = JSONExtract.text(pm["next_step"]).isEmpty
                ? JSONExtract.text(pm["pull"]).trimmingCharacters(in: .whitespacesAndNewlines)
                : JSONExtract.text(pm["next_step"]).trimmingCharacters(in: .whitespacesAndNewlines)

            clues.append(CaseClue(
                id: id,
                title: Fovea.clip(title, 80),
                hook: Fovea.clip(sceneRaw.isEmpty ? "Present the open situation around \(title) and let the player explore or ask." : sceneRaw, 220),
                detail: Fovea.clip(hiddenText, 260),
                hint: Fovea.clip(sceneRaw.isEmpty ? "Drop a subtle hint about \(title) only if asked." : sceneRaw, 180),
                sourceKind: .person,
                sourceName: resolvedHolder,
                room: resolvedRoom,
                gateKind: gateKind,
                gateTarget: isSecret ? requiresRaw : "",
                trigger: Fovea.clip(trigger.isEmpty ? title : trigger, 160),
                pull: Fovea.clip(nextStep, 220),
                nextPoles: []
            ))
            seenIDs.insert(id)
        }

        guard clues.count >= 2 else { return nil }
        // Wire strictly linear order (1 → 2 → 3 → Finale): never branching or parallel options.
        for i in clues.indices {
            clues[i].nextPoles = (i + 1 < clues.count) ? [clues[i + 1].id] : []
        }

        let finaleText = finale.isEmpty
            ? "Everything is now in place! Confirm the situation plainly and invite the player's final call, then play out a vivid, earned resolution."
            : Fovea.clip(finale, 340)
        return CaseBoard(
            objective: Fovea.clip(objective, 220),
            clues: clues,
            readyThreshold: clues.count,
            finalePrompt: finaleText
        )
    }

    /// Extracts optional world-ledger countdown and spatial frame from a custom blueprint response.
    @MainActor
    static func parseBlueprintExtras(_ raw: String, at clock: Int?) -> (countdown: WorldLedger.Countdown?, frame: SpatialFrame?) {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let mins: Int = {
            if let n = m["countdown_minutes"] as? Int { return n }
            if let d = m["countdown_minutes"] as? Double { return Int(d.rounded()) }
            if let s = m["countdown_minutes"] as? String {
                let digits = s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(while: \.isNumber)
                return Int(digits) ?? 0
            }
            return 0
        }()
        let label = JSONExtract.text(m["countdown_label"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let countdown = WorldLedger.makeCountdown(label: label, minutes: mins, at: clock)
        let frameRaw = JSONExtract.text(m["spatial_frame"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let frame: SpatialFrame? = frameRaw == "shipboard" ? .shipboard : (frameRaw == "compass" ? .compass : nil)
        return (countdown, frame)
    }
}
