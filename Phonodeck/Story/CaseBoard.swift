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
        discovered: Bool = false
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
    }

    enum CodingKeys: String, CodingKey {
        case id, title, hook, detail, hint, sourceKind, sourceName, room, gateKind, gateTarget, trigger, pull, objectKeywords, nextPoles, stage, discovered
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        hook = try c.decodeIfPresent(String.self, forKey: .hook) ?? ""
        detail = try c.decode(String.self, forKey: .detail)
        hint = try c.decodeIfPresent(String.self, forKey: .hint) ?? ""
        sourceKind = try c.decode(SourceKind.self, forKey: .sourceKind)
        sourceName = try c.decode(String.self, forKey: .sourceName)
        room = try c.decodeIfPresent(String.self, forKey: .room) ?? ""
        gateKind = try c.decode(GateKind.self, forKey: .gateKind)
        gateTarget = try c.decodeIfPresent(String.self, forKey: .gateTarget) ?? ""
        trigger = try c.decodeIfPresent(String.self, forKey: .trigger) ?? ""
        pull = try c.decodeIfPresent(String.self, forKey: .pull) ?? ""
        objectKeywords = try c.decodeIfPresent([String].self, forKey: .objectKeywords) ?? []
        nextPoles = try c.decodeIfPresent([String].self, forKey: .nextPoles) ?? []
        if let decodedStage = try c.decodeIfPresent(Stage.self, forKey: .stage) {
            stage = decodedStage
        } else {
            let disc = try c.decodeIfPresent(Bool.self, forKey: .discovered) ?? false
            stage = disc ? .resolved : .unseen
        }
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
    }

    /// Deterministic 0 ms match when the player explicitly inspects a beat's console/object
    /// (e.g. "I check the console." or Inquiry matching `bio-telemetry console`).
    func matchesObjectInspection(in input: String, inspectedObjects: [String]) -> Bool {
        guard !objectKeywords.isEmpty else { return false }
        for obj in inspectedObjects {
            let lowObj = obj.lowercased()
            if objectKeywords.contains(where: { lowObj.contains($0.lowercased()) }) {
                return true
            }
        }
        let lowIn = input.lowercased()
        let inspectVerbs = ["check", "look", "read", "inspect", "examine", "scan", "study", "view", "listen"]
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

    init(
        objective: String,
        clues: [CaseClue],
        readyThreshold: Int,
        finalePrompt: String,
        signpost: String = "",
        resolved: Bool = false,
        warnedEarlyAction: Bool = false
    ) {
        self.objective = objective
        self.clues = clues
        self.readyThreshold = readyThreshold
        self.finalePrompt = finalePrompt
        self.signpost = signpost
        self.resolved = resolved
        self.warnedEarlyAction = warnedEarlyAction
    }

    enum CodingKeys: String, CodingKey {
        case objective, clues, readyThreshold, finalePrompt, signpost, resolved, warnedEarlyAction
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        objective = try c.decode(String.self, forKey: .objective)
        clues = try c.decode([CaseClue].self, forKey: .clues)
        readyThreshold = try c.decode(Int.self, forKey: .readyThreshold)
        finalePrompt = try c.decode(String.self, forKey: .finalePrompt)
        signpost = try c.decodeIfPresent(String.self, forKey: .signpost) ?? ""
        resolved = try c.decodeIfPresent(Bool.self, forKey: .resolved) ?? false
        warnedEarlyAction = try c.decodeIfPresent(Bool.self, forKey: .warnedEarlyAction) ?? false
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
        for i in copy.clues.indices {
            copy.clues[i].stage = .unseen
        }
        return copy
    }

    /// Plot points currently waiting on discovery in this room (`.hooked`).
    func hookedClues(in room: String = "") -> [CaseClue] {
        clues.filter { c in
            c.stage == .hooked && (room.isEmpty || c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame)
        }
    }

    /// Active `.collaborate` plot point held by `partner` in `room` that is not yet resolved
    /// (either `.unseen` or `.hooked`, and whose optional prerequisite `gateTarget` is satisfied).
    func activeLocalPole(room: String, talkingTo partner: String) -> CaseClue? {
        guard !partner.isEmpty else { return nil }
        return clues.first { c in
            c.stage != .resolved
                && c.gateKind == .collaborate
                && c.sourceKind == .person
                && c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
                && (room.isEmpty || c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame)
                && (c.gateTarget.isEmpty || clue(id: c.gateTarget)?.discovered == true)
        }
    }

    /// Marks matching `.unseen` `.collaborate` plot points in `room` as `.hooked` (present in room,
    /// hidden discovery not yet triggered)—used on silent arrivals or off-topic banter.
    @discardableResult
    mutating func hookLocal(room: String, talkingTo partner: String) -> [CaseClue] {
        guard !partner.isEmpty else { return [] }
        var hooked: [CaseClue] = []
        for i in clues.indices where clues[i].stage == .unseen && clues[i].gateKind == .collaborate {
            let c = clues[i]
            let inRoom = c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame
            let prereqOK = c.gateTarget.isEmpty || (clue(id: c.gateTarget)?.discovered == true)
            guard inRoom && prereqOK && c.sourceKind == .person else { continue }
            if c.sourceName.caseInsensitiveCompare(partner) == .orderedSame {
                clues[i].stage = .hooked
                hooked.append(clues[i])
            }
        }
        return hooked
    }

    /// Spoiler-free list of other rooms that still hold undiscovered plot points.
    func pendingRooms(excluding room: String = "") -> [String] {
        var seen: [String] = []
        for c in clues where !c.discovered && !c.room.isEmpty {
            if !room.isEmpty, c.room.caseInsensitiveCompare(room) == .orderedSame { continue }
            if !seen.contains(where: { $0.caseInsensitiveCompare(c.room) == .orderedSame }) {
                seen.append(c.room)
            }
        }
        return seen
    }

    /// Spoiler-free summary of unchecked rooms and who to see there (e.g. "Sensor Bay (Dr. Emil Sato, via The Bridge)").
    /// NEVER reveals any hidden discovery text.
    func pendingLeadsSummary(in a: Adventure? = nil, excluding room: String = "") -> String {
        let rooms = pendingRooms(excluding: room)
        guard !rooms.isEmpty else { return "" }
        let curRoom = a?.rooms.first(where: { $0.name.caseInsensitiveCompare(room) == .orderedSame }) ?? a?.room
        let directExits = (curRoom?.doors ?? []).map { $0.leadsTo.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return rooms.map { r in
            var holders: [String] = []
            for c in clues where !c.discovered && c.sourceKind == .person && c.room.caseInsensitiveCompare(r) == .orderedSame {
                if !holders.contains(where: { $0.caseInsensitiveCompare(c.sourceName) == .orderedSame }) {
                    holders.append(c.sourceName)
                }
            }
            var route = ""
            if !directExits.isEmpty,
               !directExits.contains(where: { $0.caseInsensitiveCompare(r) == .orderedSame }),
               let via = directExits.first {
                route = ", via \(via)"
            }
            if holders.isEmpty {
                return route.isEmpty ? r : "\(r) (\(route.dropFirst(2)))"
            }
            return "\(r) (\(holders.joined(separator: ", "))\(route))"
        }.joined(separator: ", ")
    }

    /// Plot points held by `partner` (in `room`, if specified) gated by `.requiresClue` whose prerequisite is resolved.
    func eligibleConfrontations(talkingTo partner: String, room: String = "") -> [CaseClue] {
        guard !partner.isEmpty else { return [] }
        return clues.filter { c in
            !c.discovered
                && c.sourceKind == .person
                && c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
                && (room.isEmpty || c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame)
                && c.gateKind == .requiresClue
                && (clue(id: c.gateTarget)?.discovered == true)
        }
    }

    /// Unlocks `.open` clues when talking directly to their holder or inspecting their object.
    @discardableResult
    mutating func unlockOpen(room: String, talkingTo partner: String, inspectedObjects: [String]) -> [CaseClue] {
        var unlocked: [CaseClue] = []
        for i in clues.indices where !clues[i].discovered && clues[i].gateKind == .open {
            let c = clues[i]
            let inRoom = c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame
            guard inRoom else { continue }
            switch c.sourceKind {
            case .person:
                if !partner.isEmpty, c.sourceName.caseInsensitiveCompare(partner) == .orderedSame {
                    clues[i].stage = .resolved
                    unlocked.append(clues[i])
                }
            case .object:
                let objMatch = inspectedObjects.contains {
                    $0.localizedCaseInsensitiveContains(c.sourceName) || c.sourceName.localizedCaseInsensitiveContains($0)
                }
                if objMatch {
                    clues[i].stage = .resolved
                    unlocked.append(clues[i])
                }
            case .item:
                break
            }
        }
        return unlocked
    }

    /// Unlocks clues gated by `.trust` when `person` warms up in `rebuild`.
    @discardableResult
    mutating func unlockByTrust(person: String) -> [CaseClue] {
        guard !person.isEmpty else { return [] }
        var unlocked: [CaseClue] = []
        for i in clues.indices where !clues[i].discovered && clues[i].gateKind == .trust {
            let target = clues[i].gateTarget.isEmpty ? clues[i].sourceName : clues[i].gateTarget
            if target.caseInsensitiveCompare(person) == .orderedSame {
                clues[i].stage = .resolved
                unlocked.append(clues[i])
            }
        }
        return unlocked
    }

    /// Unlocks clues gated by `.requiresItem` (or `.item` source) when the player takes or hands over `item`.
    @discardableResult
    mutating func unlockByItem(_ item: String, recipient: String = "") -> [CaseClue] {
        let low = item.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !low.isEmpty else { return [] }
        var unlocked: [CaseClue] = []
        for i in clues.indices where !clues[i].discovered {
            let c = clues[i]
            if c.sourceKind == .item {
                let target = c.sourceName.lowercased()
                if low.contains(target) || target.contains(low) {
                    clues[i].stage = .resolved
                    unlocked.append(clues[i])
                    continue
                }
            }
            if c.gateKind == .requiresItem {
                let target = c.gateTarget.lowercased()
                let itemMatch = !target.isEmpty && (low.contains(target) || target.contains(low))
                let recMatch = recipient.isEmpty || c.sourceKind != .person || c.sourceName.caseInsensitiveCompare(recipient) == .orderedSame
                if itemMatch && recMatch {
                    clues[i].stage = .resolved
                    unlocked.append(clues[i])
                }
            }
        }
        return unlocked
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
        missionInInquiry: Bool = false
    ) -> [String] {
        var out: [String] = []
        let who = partner.isEmpty ? "the character" : Cards.first(partner)

        if executingFinale {
            if !missionInInquiry, !discoveredClues.isEmpty {
                let known = discoveredClues.map { "• \($0.title): \(Fovea.clip($0.detail, 140))" }.joined(separator: " ")
                out.append("DISCOVERED SO FAR: \(known)")
            }
            var exec = "EXECUTE FINALE NOW: The player gave the final order! Play out the complete, vivid resolution from start to finish in THIS reply—no extra confirmation questions, no new countdowns. Remember: write narration in second person ('you'), NEVER 'I' outside quotes."
            if discoveredCount < clues.count {
                exec += " Note: some reports were never checked—reflect only what was actually discovered."
            }
            out.append(exec)
            return out
        }

        let localHooked = hookedClues(in: room).filter { c in
            partner.isEmpty || c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
        }

        if resolved {
            out.append("MISSION COMPLETE: The story's goal is already accomplished! Share warm relief and conversation—do NOT restart any countdown or ask for another final command.")
            return out
        }

        if warnEarlyAction {
            let pending = pendingLeadsSummary(in: a, excluding: room)
            let uncheckedText = pending.isEmpty ? "another room" : pending
            out.append("EARLY COMMAND — WARN ONCE IN CHARACTER: The player is giving the go-ahead before checking \(uncheckedText). Have \(who) pause calmly—do NOT launch yet—remind them \(uncheckedText) still hasn't reported in, and ask once if they want to check there first or proceed anyway.")
            return out
        }

        // 1. Newly uncovered discovery (plain, vivid, in spoken quotes; second-person narration only!).
        if !newlyUnlocked.isEmpty {
            for c in newlyUnlocked {
                out.append("DISCOVERY UNLOCKED (\(c.title)): \(c.detail) — Have \(who) share this plainly in spoken quotes (narrate in second person 'you', NEVER 'I' outside quotes).")
            }
        }

        // 2. Local scene beat still waiting on discovery: stay present here, zero next-room push!
        if !newlyHooked.isEmpty {
            for c in newlyHooked {
                let surface = c.hook.isEmpty ? c.hint : c.hook
                out.append("SCENE HERE: \(surface) React naturally to how the player arrived or anything unusual they did, lay out this situation clearly, keep the hidden discovery secret until they ask or check, and do NOT tell them to leave for another room yet.")
            }
            return out
        } else if !localHooked.isEmpty, newlyUnlocked.isEmpty {
            for c in localHooked {
                let surface = c.hook.isEmpty ? c.hint : c.hook
                out.append("SCENE HERE (STILL OPEN): React warmly and naturally to what the player just did or said—living presence comes first! Keep this situation lightly in the background (\(surface)) without spoiling the discovery or telling them to leave yet.")
            }
            return out
        }

        // 3. Already discovered context (compact, omitted if Inquiry already included it).
        let already = discoveredClues.filter { d in !newlyUnlocked.contains(where: { $0.id == d.id }) }
        if !already.isEmpty, !missionInInquiry {
            let lines = already.map { "• \(Fovea.clip($0.detail, 110))" }.joined(separator: " ")
            out.append("ALREADY UNCOVERED: \(lines)")
        }

        // 4. Optional subtle cue for secret `.requiresClue` beats in this room.
        if !partner.isEmpty {
            let lockedSecrets = clues.filter {
                !$0.discovered
                    && $0.gateKind == .requiresClue
                    && $0.sourceKind == .person
                    && $0.sourceName.caseInsensitiveCompare(partner) == .orderedSame
                    && ($0.room.isEmpty || $0.room.caseInsensitiveCompare(room) == .orderedSame)
                    && !$0.hint.isEmpty
            }
            for c in lockedSecrets {
                out.append("SUBTLE CUE FOR \(who.uppercased()) (do NOT spoil unless asked): \(c.hint)")
            }
        }

        // 5. Next step / Finale / Quiet presence.
        if isReadyForFinale, !finalePrompt.isEmpty {
            out.append("READY FOR FINALE: \(finalePrompt)")
            out.append("PACING: Everything is ready—do NOT invent extra errands or waiting steps; invite the player's final command plainly.")
        } else if discoveredCount == 0 && newlyUnlocked.isEmpty {
            out.append("PRESENCE FIRST: Let the player soak in the room and talk naturally—do NOT dump a checklist of rooms until they ask, and never tell them to stay put while you handle things remotely.")
        } else {
            let pending = pendingLeadsSummary(in: a, excluding: room)
            let latestPull = (newlyUnlocked.last?.pull.isEmpty == false ? newlyUnlocked.last!.pull : discoveredClues.last(where: { !$0.pull.isEmpty })?.pull) ?? ""
            if !pending.isEmpty {
                let nextLine = latestPull.isEmpty ? "Encourage the player in person to check \(pending)." : latestPull
                out.append("NEXT STEP: \(nextLine) (Still unchecked: \(pending) — never tell the player to stay seated while \(who) coordinates remotely, and do not start the finale yet.)")
            } else if !latestPull.isEmpty {
                out.append("NEXT STEP: \(latestPull)")
            }
        }
        return out
    }

    /// Spoiler-free status summary for `Inquiry`. NEVER prints locked beat titles or hidden details.
    func statusSummary(in a: Adventure) -> String {
        var lines: [String] = ["Goal: \(objective)"]
        if discoveredClues.isEmpty {
            lines.append("Discovered so far: none yet.")
        } else {
            lines.append("Discovered (\(discoveredCount)/\(clues.count)): " + discoveredClues.map { "\($0.title) — \($0.detail)" }.joined(separator: "; "))
        }
        let hereHooked = hookedClues(in: a.location)
        if !hereHooked.isEmpty {
            lines.append("Still unresolved right here in \(a.location) — work it out with the person here before moving on.")
        }
        if resolved {
            lines.append("Status: Complete!")
        } else if isReadyForFinale {
            lines.append("Status: All key discoveries are in — ready for the player's final command.")
        } else if hereHooked.isEmpty {
            let pending = pendingLeadsSummary(in: a, excluding: a.location)
            if !pending.isEmpty {
                lines.append("Still unchecked: \(pending).")
            }
        }
        let connected = a.rooms.map(\.name).filter { $0.caseInsensitiveCompare(a.location) != .orderedSame }
        if !connected.isEmpty {
            lines.append("Other rooms: \(connected.joined(separator: ", ")).")
        }
        return lines.joined(separator: " ")
    }

    /// Deterministic gate for running the commit/finale check.
    static func shouldCheckCommit(board: CaseBoard, arrivedNow: Bool, spokeOnArrival: Bool, newlyUnlockedCount: Int = 0, input: String) -> Bool {
        guard !board.resolved else { return false }
        guard newlyUnlockedCount == 0 else { return false }
        if arrivedNow && !board.isReadyForFinale { return false }
        if arrivedNow && !spokeOnArrival { return false }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if board.isReadyForFinale { return true }
        if board.warnedEarlyAction { return true }
        guard board.discoveredCount >= 2 else { return false }
        if trimmed.contains("?") { return false }
        return true
    }

    /// Clean 1-question trigger check: did the player do or ask something that uncovers this plot point's hidden discovery?
    static func collaborationPrompt(clue: CaseClue, partner: String, input: String, alreadyHooked: Bool) -> String {
        let surface = clue.hook.isEmpty ? clue.title : clue.hook
        let topic = clue.trigger.isEmpty ? clue.title : clue.trigger
        return """
        SCENE: \(Fovea.clip(surface, 200))
        TRIGGER THAT UNCOVERS THE DISCOVERY: \(Fovea.clip(topic, 200))
        PLAYER NOW: \(Fovea.clip(input, 260))

        Decide ONLY whether the player did or asked something that reasonably matches the trigger above (including checking a relevant console/object, asking what to do, or asking \(partner) about the situation → "yes"), OR whether they are just making unrelated small talk, joking around, or doing something off-topic (→ "no").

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
    static func finaleCommandPrompt(objective: String, input: String, lastReply: String, ready: Bool = true) -> String {
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = recent.isEmpty ? "" : "\nPREVIOUS MOMENT: \(Fovea.clip(String(recent.suffix(220)), 220))"
        let status = ready
            ? "All key discoveries are in."
            : "Some places are still unchecked, but the player may be trying to give the go-ahead now anyway."
        return """
        GOAL: \(Fovea.clip(objective, 200))\(tail)
        PLAYER NOW: \(Fovea.clip(input, 240))

        \(status) Decide ONLY whether the player is now ordering or directly executing the FINAL action to finish the story (e.g. "engage", "green light", "masked pull green light", "go in blind", "yes" right after being asked to initiate the rescue, or administering the cure).
        ALWAYS answer "no" if the player is walking to another room, checking a console/object, asking a question, or chatting.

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
    static func verifyResolutionPrompt(objective: String, reply: String) -> String {
        return """
        GOAL: \(Fovea.clip(objective, 200))
        STORY REPLY THAT JUST PLAYED:
        \(Fovea.clip(reply, 900))

        QUESTION: Did the story's goal ACTUALLY succeed or finish in the reply above?
        ALWAYS answer "no" if the characters are still waiting, still asking for confirmation, still heading to another room, or haven't carried out the final action yet.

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
        Design a simple 4-Plot-Point blueprint (3 hidden discoveries + 1 finale) for this interactive audio story.
        Keep each plot point crystal clear in plain English: what's on the surface, the ONE hidden thing to discover there, and what triggers moving on to the next plot point.

        TITLE: \(a.title)
        PREMISE: \(Fovea.clip(a.bible, 380))
        GOAL: \(Fovea.clip(goal, 220))
        PLACES: \(uniquePlaces.prefix(4).joined(separator: ", "))
        CAST (use ONLY these exact names):
        \(castLines)

        Output ONLY one JSON object matching this exact schema:
        {"objective":"one clear sentence summarizing the story","poles":[{"id":"short_id","title":"spoiler-free short title","room":"exact place name","holder":"exact character name from CAST","scene":"what is on the surface before discovery","hidden":"the hidden truth or breakthrough discovered here","trigger":"what the player asks or checks to uncover it","next_step":"where this naturally sends the player next","next":["next_id"]}],"finale":"what happens once all discoveries are in and the player makes their final call"}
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
            let nextIDs = ((pm["next"] as? [Any]) ?? []).map {
                JSONExtract.text($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }.filter { !$0.isEmpty && $0 != id }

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
                nextPoles: nextIDs
            ))
            seenIDs.insert(id)
        }

        guard clues.count >= 2 else { return nil }
        let validIDs = Set(clues.map(\.id))
        for i in clues.indices {
            clues[i].nextPoles = clues[i].nextPoles.filter { validIDs.contains($0) }
        }
        if clues.allSatisfy({ $0.nextPoles.isEmpty }) {
            for i in 0..<(clues.count - 1) {
                clues[i].nextPoles = [clues[i + 1].id]
            }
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
}
