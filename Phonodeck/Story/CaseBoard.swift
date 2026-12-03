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
    /// Stage B: Natural-language topics/actions that resolve `.collaborate` or unlock `.requiresClue` (falls back to `title` if empty).
    var trigger: String = ""
    /// Stage D: Dynamic gravity pull that activates ONLY once this pole is resolved (guides next organic step without spoilers).
    var pull: String = ""
    /// Directed graph edges to downstream pole IDs (for visual Pole Map & portable `.phonodeck` blueprints).
    var nextPoles: [String] = []
    /// Live A→B→C→D stage of this pole.
    var stage: Stage = .unseen

    /// Backward-compatible view: true iff this pole has been resolved (Stage C→D).
    var discovered: Bool {
        get { stage == .resolved }
        set { stage = newValue ? .resolved : .unseen }
    }

    init(
        id: String,
        title: String,
        hook: String = "",
        detail: String,
        hint: String,
        sourceKind: SourceKind,
        sourceName: String,
        room: String,
        gateKind: GateKind,
        gateTarget: String = "",
        trigger: String = "",
        pull: String = "",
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
        self.nextPoles = nextPoles
        self.stage = discovered ? .resolved : stage
    }

    enum CodingKeys: String, CodingKey {
        case id, title, hook, detail, hint, sourceKind, sourceName, room, gateKind, gateTarget, trigger, pull, nextPoles, stage, discovered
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
        if !nextPoles.isEmpty { try c.encode(nextPoles, forKey: .nextPoles) }
        try c.encode(stage, forKey: .stage)
        try c.encode(discovered, forKey: .discovered)
    }

    /// Human-readable gate label for the Author Map UI and trace exports.
    var gateLabel: String {
        switch gateKind {
        case .collaborate: return "A→B→C Collaborate"
        case .open: return "Open"
        case .trust: return gateTarget.isEmpty ? "Trust" : "Trust · \(gateTarget)"
        case .requiresClue: return gateTarget.isEmpty ? "Secret" : "Secret · after \(gateTarget)"
        case .requiresItem: return gateTarget.isEmpty ? "Item" : "Item · \(gateTarget)"
        }
    }
}

struct CaseBoard: Codable, Hashable {
    var objective: String
    var clues: [CaseClue]
    /// Number of resolved poles before the climax / decision prompt activates.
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

    /// Returns a clean, fresh copy of this blueprint with every pole reset to `.unseen`,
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

    /// Poles currently in Stage A (`.hooked` — dilemma framed, not yet resolved).
    func hookedClues(in room: String = "") -> [CaseClue] {
        clues.filter { c in
            c.stage == .hooked && (room.isEmpty || c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame)
        }
    }

    /// Active `.collaborate` pole held by `partner` in `room` that is not yet resolved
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

    /// Transitions matching `.unseen` `.collaborate` poles for `partner` in `room` to Stage A (`.hooked`)
    /// without solving them—used on silent arrivals or playful/off-topic first exchanges.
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

    /// Spoiler-free list of other rooms that still hold unresolved poles.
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

    /// Spoiler-free summary of unchecked rooms and who to see there (e.g. "Sensor Bay (Dr. Emil Sato)").
    /// When `adventure` is provided and a pending room has no direct door from `room`, notes the connecting
    /// hub (e.g. "Sensor Bay (Dr. Emil Sato, via The Bridge)") so NPCs never invent wrong doors.
    /// NEVER reveals any locked `clue.detail` or `clue.title`.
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

    /// Poles held by `partner` (in `room`, if specified) that are locked behind `.requiresClue` whose prerequisite is ALREADY resolved.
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

    /// Explicitly marks a pole resolved by ID (e.g. after collaboration or confrontation check succeeds).
    @discardableResult
    mutating func discover(id: String) -> CaseClue? {
        guard let i = clues.firstIndex(where: { $0.id == id && !$0.discovered }) else { return nil }
        clues[i].stage = .resolved
        return clues[i]
    }

    /// Structured markdown blueprint of all Story Poles for exported story traces & author debugging.
    func blueprintMarkdown(currentRoom: String = "") -> String {
        var lines: [String] = [
            "Objective: \(objective)",
            "Status: \(resolved ? "RESOLVED" : isReadyForFinale ? "READY FOR FINALE (\(discoveredCount)/\(clues.count), threshold \(readyThreshold))" : "\(discoveredCount)/\(clues.count) resolved (finale at \(readyThreshold))")"
        ]
        for c in clues {
            let mark = c.stage == .resolved ? "[✓]" : (c.stage == .hooked ? "[A]" : "[ ]")
            let hereTag = (!currentRoom.isEmpty && c.room.caseInsensitiveCompare(currentRoom) == .orderedSame) ? " · HERE" : ""
            let arrows = c.nextPoles.isEmpty ? "" : " → " + c.nextPoles.joined(separator: ", ")
            lines.append("- \(mark) `\(c.id)` \(c.title) (\(c.room) · \(c.sourceName) · \(c.gateLabel)\(hereTag))\(arrows)")
        }
        return lines.joined(separator: "\n")
    }

    /// Builds concise, strictly anti-spoiler A→B→C→D guidance lines for the storyteller prompt.
    /// Locked pole details are NEVER included here—only local Stage A hooks, subtle surface ripples,
    /// or resolved Stage C→D truth. While a local Stage A pole is hooked in this room, next-room
    /// `GRAVITY PULL` and `PACING` are suppressed so the NPC stays present and collaborates first.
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
            if !missionInInquiry {
                out.append("MISSION OBJECTIVE: \(objective)")
                if !discoveredClues.isEmpty {
                    let known = discoveredClues.map { "• \($0.title): \(Fovea.clip($0.detail, 140))" }.joined(separator: " ")
                    out.append("REPORTS / TOOLS ACTUALLY GATHERED: \(known)")
                }
            }
            var exec = "EXECUTE THE FINALE NOW: The player has given the final command! Play out the COMPLETE, vivid, triumphant resolution from start to finish in THIS reply—do NOT ask for another confirmation, do NOT restart any countdown, do NOT stop halfway through the maneuver, and do NOT end with a suspense question. Remember: 'you' ARE the protagonist/leader—never invent another captain or ask for another green light. Show the characters executing the player's plan, the mission succeeding, and the warm relief afterward!"
            if discoveredCount < clues.count {
                exec += " Note: some reports were never checked before the player gave the order—reflect only what was actually discovered (never invent secret clues they skipped)."
            }
            out.append(exec)
            return out
        }

        let localHooked = hookedClues(in: room).filter { c in
            partner.isEmpty || c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
        }
        let hasLocalHook = !newlyHooked.isEmpty || !localHooked.isEmpty

        // Presence-first: before the player has uncovered any lead, give the scene room to breathe
        // (no loud meta-objective checklist) while keeping anti-wreck guardrails and subtle surface ripples.
        if !missionInInquiry, (discoveredCount > 0 || !newlyUnlocked.isEmpty || isReadyForFinale) {
            out.append("MISSION OBJECTIVE: \(objective)")
        }

        // Stage C: Collaborative breakthrough / newly resolved poles.
        if !newlyUnlocked.isEmpty {
            for c in newlyUnlocked {
                out.append("RESOLVE THIS SCENE TOGETHER — STAGE C (\(c.title)): \(c.detail) — weave this truth plainly and naturally into \(who)'s own spoken words (first person, never third-person self-reference) as something you and \(who) just worked out or initiated together.")
            }
        }

        // Stage A: Active local dilemma takes priority over pulling the player to another room.
        if !newlyHooked.isEmpty {
            for c in newlyHooked {
                let dilemma = c.hook.isEmpty ? c.hint : c.hook
                out.append("LOCAL SCENE BEAT — STAGE A (GREET & FRAME THE DILEMMA): First react naturally to how the player arrived or anything unusual they did or wore. Then have \(who) lay out this local dilemma plainly in their own words and invite the player to figure it out together: \(dilemma) — CRITICAL: do NOT solve this problem for them yet, do NOT claim it is already rigged/done, and do NOT tell the player to leave for another room yet.")
            }
        } else if !localHooked.isEmpty, newlyUnlocked.isEmpty {
            for c in localHooked {
                let dilemma = c.hook.isEmpty ? c.hint : c.hook
                out.append("LOCAL SCENE BEAT — STAY PRESENT (DILEMMA STILL OPEN): React warmly, naturally, and playfully to whatever the player just did or said—living presence comes first! Keep this open local dilemma lightly in the background without nagging or solving it alone: \(dilemma) — do NOT tell the player to leave for another room until you work this out together.")
            }
        }

        let already = discoveredClues.filter { d in !newlyUnlocked.contains(where: { $0.id == d.id }) }
        if !already.isEmpty, !missionInInquiry {
            let lines = already.map { "• \($0.title): \(Fovea.clip($0.detail, 110))" }.joined(separator: " ")
            out.append("ALREADY DISCOVERED BY THE PLAYER: \(lines)")
        }

        // Subtle locked hints for the current partner ONLY when in their room (anti-spoiler: NEVER reveal c.detail!).
        // Skip poles already emitted as a local Stage A hook above.
        if !partner.isEmpty, !resolved {
            let activeHookIDs = Set((newlyHooked + localHooked).map(\.id))
            let lockedForPartner = clues.filter {
                !$0.discovered
                    && !activeHookIDs.contains($0.id)
                    && $0.sourceKind == .person
                    && $0.sourceName.caseInsensitiveCompare(partner) == .orderedSame
                    && ($0.room.isEmpty || $0.room.caseInsensitiveCompare(room) == .orderedSame)
                    && !$0.hint.isEmpty
            }
            for c in lockedForPartner {
                out.append("SURFACE RIPPLE FOR \(partner.uppercased()) (secret gravity well — do NOT spoil unless they probe): \(c.hint)")
            }
        }

        if resolved {
            out.append("MISSION COMPLETE: The objective has already been accomplished! Let the characters share warm relief, reflection, and quiet celebration—do NOT restart the countdown or ask for another 'Engage' or final command. The player can linger and talk as long as they like.")
        } else if warnEarlyAction {
            let pending = pendingLeadsSummary(in: a, excluding: room)
            let uncheckedText = pending.isEmpty ? "another room" : pending
            out.append("EARLY COMMAND — WARN ONCE IN CHARACTER: The player is giving the go-ahead before checking \(uncheckedText). Have \(who) pause calmly and speak up in their own words—do NOT start a launch countdown or initiate the maneuver yet! Remind the player plainly that \(uncheckedText) still hasn't reported in, and ask once whether they want to check there in person first or commit right now without that report.")
        } else if hasLocalHook {
            // Local pole calibration: while the player is working a local Stage A dilemma in this room,
            // keep gravity centered right here—never push them out the door prematurely!
            return out
        } else if isReadyForFinale, !finalePrompt.isEmpty {
            out.append("READY FOR DECISION / FINALE: \(finalePrompt)")
            out.append("PACING: All key reports are in—do NOT invent extra calibration loops, data-packet errands, or waiting steps. Let \(who) confirm everything is ready and invite the player's final command or decision plainly.")
        } else if discoveredCount == 0 && newlyUnlocked.isEmpty {
            // Pure presence space before the player starts probing: never nag with a checklist,
            // and never make suggestions that wreck or sideline the story.
            out.append("PRESENCE & GRAVITY: Let the player soak in the room and talk naturally—do NOT dump a checklist of rooms or objectives until they probe or ask. Never invent fake errands or tell the player to stay put while you handle things remotely.")
        } else {
            // Stage D — Active Gravity Well: local beat is settled, so pull organically toward remaining
            // unchecked leads in person without sidelining the player or inventing unnecessary backtracks.
            let pending = pendingLeadsSummary(in: a, excluding: room)
            let latestPull = (newlyUnlocked.last?.pull.isEmpty == false ? newlyUnlocked.last!.pull : discoveredClues.last(where: { !$0.pull.isEmpty })?.pull) ?? ""
            if !pending.isEmpty {
                let pullHint = latestPull.isEmpty ? "Invite the player in person to check \(pending)." : latestPull
                out.append("GRAVITY PULL — STAGE D (natural story momentum—never nag, never invent fake side-errands or unnecessary backtracks, and never tell the player to stay put while \(who) handles things remotely): \(pullHint) Remaining unchecked leads: \(pending).")
                out.append("PACING: Key reports are still pending in \(pending). Do NOT initiate the final rescue/action or invent a seconds-left countdown yet—and NEVER tell the player to stay seated while \(who) coordinates them over comms. If the player agrees or asks what to do next, warmly encourage them to head to \(pending) in person.")
            } else if !latestPull.isEmpty {
                out.append("GRAVITY PULL — STAGE D: \(latestPull)")
            }
        }
        return out
    }

    /// Voice-friendly spoiler-free status summary for `Inquiry` (when the player asks what they know / where to go).
    func statusSummary(in a: Adventure) -> String {
        var lines: [String] = ["Mission: \(objective)"]
        if discoveredClues.isEmpty {
            lines.append("Clues/reports gathered so far: none yet.")
        } else {
            lines.append("Clues/reports gathered (\(discoveredCount)/\(clues.count)): " + discoveredClues.map { "\($0.title) (\($0.detail))" }.joined(separator: "; "))
        }
        let hereHooked = hookedClues(in: a.location)
        if !hereHooked.isEmpty {
            lines.append("Open dilemma right here in \(a.location): " + hereHooked.map(\.title).joined(separator: ", ") + " — work this out together before moving on.")
        }
        if resolved {
            lines.append("Status: Mission complete! The objective has been accomplished.")
        } else if isReadyForFinale {
            lines.append("Status: All key reports are gathered — ready for the player's final decision or command.")
        } else if hereHooked.isEmpty {
            let pending = pendingLeadsSummary(in: a, excluding: a.location)
            if !pending.isEmpty {
                lines.append("Still unchecked: \(pending) — point the player there clearly if they ask for options or what to do next.")
            }
        }
        let connected = a.rooms.map(\.name).filter { $0.caseInsensitiveCompare(a.location) != .orderedSame }
        if !connected.isEmpty {
            lines.append("Other rooms you can go to: \(connected.joined(separator: ", ")).")
        }
        return lines.joined(separator: " ")
    }

    /// Deterministic gate for running the ~0.6s commit/finale check:
    /// - 0 ms overhead on Turn 1, turns that just unlocked a brand-new report/clue, pre-ready room
    ///   arrivals, silent arrivals, resolved missions, active local Stage A hooks, and pure questions.
    /// - Runs whenever `isReadyForFinale`, OR after `warnedEarlyAction`, OR once at least 2 leads are
    ///   in and the player gives a non-question statement/action/order.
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
        // Pure questions ("What options are there?", "Can we get closer?") are never final commands.
        if trimmed.contains("?") { return false }
        return true
    }

    /// Think-first AI prompt run ONLY when talking to a partner who has an unresolved `.collaborate` pole.
    /// Distinguishes genuine engagement with the local dilemma (`engaged: yes` → Stage B→C) from
    /// playful banter, offbeat actions (e.g. wearing a pirate hat), or unrelated small talk (`engaged: no` → stay in Stage A).
    static func collaborationPrompt(clue: CaseClue, partner: String, input: String, alreadyHooked: Bool) -> String {
        let dilemma = clue.hook.isEmpty ? clue.title : clue.hook
        let topic = clue.trigger.isEmpty ? clue.title : clue.trigger
        let stateNote = alreadyHooked
            ? "\(partner) has ALREADY presented this dilemma to the player."
            : "The player just approached or spoke to \(partner) for the first time."
        return """
        \(stateNote)
        LOCAL DILEMMA: \(Fovea.clip(dilemma, 220))
        WHAT RESOLVES IT: \(Fovea.clip(topic, 200))
        PLAYER NOW: \(Fovea.clip(input, 260))

        Decide ONLY whether the player is engaging with, asking about, brainstorming, inspecting, or giving direction on this dilemma/topic (answer "yes"), OR whether the player is instead joking around, making unrelated small talk, doing something quirky/off-topic (like putting on a pirate hat or teasing), or simply greeting without asking about the problem yet (answer "no").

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
        let v = ((m["engaged"] as? String) ?? (m["answer"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .,\n\"'")).lowercased()
        return v == "yes" || v == "true" || (m["engaged"] as? Bool == true)
    }

    /// Think-first AI prompt run ONLY when talking to an NPC who has an eligible locked `.requiresClue` pole.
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
    /// or takes direct execution action to carry out and finish the mission.
    static func finaleCommandPrompt(objective: String, input: String, lastReply: String, ready: Bool = true) -> String {
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = recent.isEmpty ? "" : "\nPREVIOUS MOMENT: \(Fovea.clip(String(recent.suffix(220)), 220))"
        let status = ready
            ? "All key reports are gathered."
            : "Some reports are still unchecked, but the player may be trying to give the go-ahead now anyway."
        return """
        MISSION: \(Fovea.clip(objective, 200))\(tail)
        PLAYER NOW: \(Fovea.clip(input, 240))

        \(status) Decide ONLY whether the player is now ordering or directly executing the FINAL mission action itself to finish the mission (e.g. "engage", "green light", "masked pull green light", "go in blind", "give her the signal", "take the lead on the maneuver", "yes" right after being asked to initiate the rescue/maneuver, or administering the cure).
        ALWAYS answer "no" if the player is agreeing to walk/go to another room or check with another person (e.g. "yes, I'll head down to engineering first", "let's head to the sensor bay together, let's do this", "we can go to the bridge", "let's go see Emil"), asking a question ("what options are there?", "can we get closer?"), or just chatting.

        Output ONLY one JSON object — first write 1 short sentence in "why" distinguishing moving/chatting from executing the final mission action, THEN set "execute":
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

    /// Think-first post-reply verification prompt (in background rebuild, 0 ms player wait)
    /// run ONLY on the single turn where `executingFinale` fired, so a false-positive or stalled
    /// reply can NEVER permanently lock the mission into `MISSION COMPLETE`.
    static func verifyResolutionPrompt(objective: String, reply: String) -> String {
        return """
        MISSION OBJECTIVE: \(Fovea.clip(objective, 200))
        STORY REPLY THAT JUST PLAYED:
        \(Fovea.clip(reply, 900))

        QUESTION: Did the mission objective ACTUALLY succeed or finish in the story reply above (e.g. the glider was safely stabilized/rescued, Otto woke up, the rescue or task actually happened)?
        ALWAYS answer "no" if the characters are still waiting, still asking for another confirmation/green light, still heading to another room, or haven't carried out the final action yet.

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

    /// Auto-generates a portable 2–3 pole A→B→C→D Story Blueprint when a user creates their own Guided Story.
    /// Uses ONLY real cast and places already created by the architect so every pole is grounded.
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
        Design a compact Story Poles Blueprint (2 or 3 connected poles) for this interactive audio story.
        Each pole follows A→B→C→D: A = local hook/dilemma before solving, B = what the player does/asks to resolve it, C = collaborative breakthrough/truth, D = natural gravity pull to the next pole.

        TITLE: \(a.title)
        PREMISE: \(Fovea.clip(a.bible, 380))
        GOAL / HOOK: \(Fovea.clip(goal, 220))
        PLACES: \(uniquePlaces.prefix(4).joined(separator: ", "))
        CAST (use ONLY these exact names):
        \(castLines)

        Output ONLY one JSON object matching this exact schema:
        {"objective":"one clear sentence summarizing the story's central arc","poles":[{"id":"short_snake_id","title":"short headline","room":"exact place name","holder":"exact character name from CAST","gate":"collaborate or secret","requires":"empty or earlier pole id if secret","hook":"Stage A: the dilemma this character frames before solving","trigger":"Stage B: what the player asks or does to resolve it","detail":"Stage C: the breakthrough or truth uncovered together","pull":"Stage D: how this draws the player naturally to the next pole","next":["next_pole_id"]}],"finale":"what happens once key poles are resolved and the player makes their final call"}
        The form:
        """
    }

    /// Deterministically validates an LLM-generated Story Poles Blueprint against real cast & places in `a`.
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
            let id = (!rawID.isEmpty && !seenIDs.contains(rawID)) ? rawID : "pole_\(idx + 1)"
            let title = JSONExtract.text(pm["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = JSONExtract.text(pm["detail"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count > 2, detail.count > 10 else { continue }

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

            let hook = JSONExtract.text(pm["hook"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let trigger = JSONExtract.text(pm["trigger"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let pull = JSONExtract.text(pm["pull"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let nextIDs = ((pm["next"] as? [Any]) ?? []).map {
                JSONExtract.text($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }.filter { !$0.isEmpty && $0 != id }

            clues.append(CaseClue(
                id: id,
                title: Fovea.clip(title, 80),
                hook: Fovea.clip(hook.isEmpty ? "Present the open dilemma around \(title) and invite the player to work it out together." : hook, 220),
                detail: Fovea.clip(detail, 260),
                hint: Fovea.clip(hook.isEmpty ? "Drop a subtle cue about \(title) only if the player probes." : hook, 180),
                sourceKind: .person,
                sourceName: resolvedHolder,
                room: resolvedRoom,
                gateKind: gateKind,
                gateTarget: isSecret ? requiresRaw : "",
                trigger: Fovea.clip(trigger.isEmpty ? title : trigger, 160),
                pull: Fovea.clip(pull, 220),
                nextPoles: nextIDs
            ))
            seenIDs.insert(id)
        }

        guard clues.count >= 2 else { return nil }
        // Clean dangling nextPoles references and auto-chain linear poles if none were linked.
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
            ? "All key threads are now in place! Confirm the situation plainly and invite the player's decisive final call, then play out a vivid, earned resolution."
            : Fovea.clip(finale, 340)
        return CaseBoard(
            objective: Fovea.clip(objective, 220),
            clues: clues,
            readyThreshold: max(2, clues.count - (clues.contains(where: { $0.gateKind == .requiresClue }) ? 1 : 0)),
            finalePrompt: finaleText
        )
    }
}
