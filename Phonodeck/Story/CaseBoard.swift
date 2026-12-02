import Foundation

/// Deterministic truth graph for Guided Multi-Room Adventures.
///
/// Swift holds the clues, unlock gates, and mission objective; the on-device 4B storyteller
/// NEVER sees locked clue details (anti-spoiler invariant), only subtle behavioral hints until
/// the player discovers the clue via conversation, trust, inspection, or item handoff.
struct CaseClue: Codable, Hashable, Identifiable {
    enum SourceKind: String, Codable, Hashable {
        case person
        case object
        case item
    }

    enum GateKind: String, Codable, Hashable {
        /// Discoverable immediately when talking to the person or inspecting the object.
        case open
        /// Unlocks when the named person warms up (`warms_up == yes`) in conversation.
        case trust
        /// Unlocks when confronting/asking the person after discovering `gateTarget` (clue ID).
        case requiresClue
        /// Unlocks when the player takes, shows, or hands over an item matching `gateTarget`.
        case requiresItem
    }

    var id: String
    /// Short Case Notes headline shown to the player once discovered.
    var title: String
    /// Exact ground truth revealed to the storyteller ONLY once unlocked/discovered.
    var detail: String
    /// Subtle behavioral cue shown to the storyteller while still locked (never spoils `detail`).
    var hint: String
    var sourceKind: SourceKind
    /// Exact person name, object name, or item name.
    var sourceName: String
    /// Room name where this clue lives.
    var room: String
    var gateKind: GateKind
    /// Person name (for `.trust`), prerequisite clue ID (for `.requiresClue`), or item name (for `.requiresItem`).
    var gateTarget: String = ""
    /// Natural-language topics/triggers for `.requiresClue` checks (falls back to `title` if empty).
    var trigger: String = ""
    /// Dynamic gravity pull that activates ONLY once this clue is discovered (guides next organic step without spoilers).
    var pull: String = ""
    var discovered: Bool = false

    init(
        id: String,
        title: String,
        detail: String,
        hint: String,
        sourceKind: SourceKind,
        sourceName: String,
        room: String,
        gateKind: GateKind,
        gateTarget: String = "",
        trigger: String = "",
        pull: String = "",
        discovered: Bool = false
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.hint = hint
        self.sourceKind = sourceKind
        self.sourceName = sourceName
        self.room = room
        self.gateKind = gateKind
        self.gateTarget = gateTarget
        self.trigger = trigger
        self.pull = pull
        self.discovered = discovered
    }

    enum CodingKeys: String, CodingKey {
        case id, title, detail, hint, sourceKind, sourceName, room, gateKind, gateTarget, trigger, pull, discovered
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        detail = try c.decode(String.self, forKey: .detail)
        hint = try c.decodeIfPresent(String.self, forKey: .hint) ?? ""
        sourceKind = try c.decode(SourceKind.self, forKey: .sourceKind)
        sourceName = try c.decode(String.self, forKey: .sourceName)
        room = try c.decodeIfPresent(String.self, forKey: .room) ?? ""
        gateKind = try c.decode(GateKind.self, forKey: .gateKind)
        gateTarget = try c.decodeIfPresent(String.self, forKey: .gateTarget) ?? ""
        trigger = try c.decodeIfPresent(String.self, forKey: .trigger) ?? ""
        pull = try c.decodeIfPresent(String.self, forKey: .pull) ?? ""
        discovered = try c.decodeIfPresent(Bool.self, forKey: .discovered) ?? false
    }
}

struct CaseBoard: Codable, Hashable {
    var objective: String
    var clues: [CaseClue]
    /// Number of discovered clues before the climax / decision prompt activates.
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

    /// Spoiler-free list of other rooms that still hold undiscovered clues.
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
    /// hub (e.g. "Sensor Bay (Dr. Emil Sato, back via The Bridge)") so NPCs never invent wrong doors.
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

    /// Clues held by `partner` (in `room`, if specified) that are locked behind `.requiresClue` whose prerequisite is ALREADY discovered.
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
                    clues[i].discovered = true
                    unlocked.append(clues[i])
                }
            case .object:
                let objMatch = inspectedObjects.contains {
                    $0.localizedCaseInsensitiveContains(c.sourceName) || c.sourceName.localizedCaseInsensitiveContains($0)
                }
                if objMatch {
                    clues[i].discovered = true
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
                clues[i].discovered = true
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
                    clues[i].discovered = true
                    unlocked.append(clues[i])
                    continue
                }
            }
            if c.gateKind == .requiresItem {
                let target = c.gateTarget.lowercased()
                let itemMatch = !target.isEmpty && (low.contains(target) || target.contains(low))
                let recMatch = recipient.isEmpty || c.sourceKind != .person || c.sourceName.caseInsensitiveCompare(recipient) == .orderedSame
                if itemMatch && recMatch {
                    clues[i].discovered = true
                    unlocked.append(clues[i])
                }
            }
        }
        return unlocked
    }

    /// Explicitly marks a clue discovered by ID (e.g. after a confrontation yes/no pass succeeds).
    @discardableResult
    mutating func discover(id: String) -> CaseClue? {
        guard let i = clues.firstIndex(where: { $0.id == id && !$0.discovered }) else { return nil }
        clues[i].discovered = true
        return clues[i]
    }

    /// Builds concise, strictly anti-spoiler guidance lines for the storyteller prompt.
    /// Locked clue details are NEVER included here—only discovered truth and subtle locked hints.
    func briefingLines(
        in a: Adventure,
        partner: String,
        room: String,
        newlyUnlocked: [CaseClue],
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

        // Presence-first: before the player has uncovered any lead, give the scene room to breathe
        // (no loud meta-objective checklist) while keeping anti-wreck guardrails and subtle surface ripples.
        if !missionInInquiry, (discoveredCount > 0 || !newlyUnlocked.isEmpty || isReadyForFinale) {
            out.append("MISSION OBJECTIVE: \(objective)")
        }

        if !newlyUnlocked.isEmpty {
            for c in newlyUnlocked {
                out.append("REVEAL THIS NOW (\(c.title)): \(c.detail) — weave this truth plainly and naturally into \(who)'s own spoken words (first person, never third-person self-reference) so the player hears every part of it clearly.")
            }
        }

        let already = discoveredClues.filter { d in !newlyUnlocked.contains(where: { $0.id == d.id }) }
        if !already.isEmpty, !missionInInquiry {
            let lines = already.map { "• \($0.title): \(Fovea.clip($0.detail, 110))" }.joined(separator: " ")
            out.append("ALREADY DISCOVERED BY THE PLAYER: \(lines)")
        }

        // Subtle locked hints for the current partner ONLY when in their room (anti-spoiler: NEVER reveal c.detail!).
        if !partner.isEmpty, !resolved {
            let lockedForPartner = clues.filter {
                !$0.discovered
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
        } else if isReadyForFinale, !finalePrompt.isEmpty {
            out.append("READY FOR DECISION / FINALE: \(finalePrompt)")
            out.append("PACING: All key reports are in—do NOT invent extra calibration loops, data-packet errands, or waiting steps. Let \(who) confirm everything is ready and invite the player's final command or decision plainly.")
        } else if discoveredCount == 0 && newlyUnlocked.isEmpty {
            // Pure presence space before the player starts probing: never nag with a checklist,
            // and never make suggestions that wreck or sideline the story.
            out.append("PRESENCE & GRAVITY: Let the player soak in the room and talk naturally—do NOT dump a checklist of rooms or objectives until they probe or ask. Never invent fake errands or tell the player to stay put while you handle things remotely.")
        } else {
            // Active Gravity Well: pull the story organically toward remaining unchecked leads in person,
            // never wrecking the story with fake delays or sidelining the player in their chair.
            let pending = pendingLeadsSummary(in: a, excluding: room)
            let latestPull = (newlyUnlocked.last?.pull.isEmpty == false ? newlyUnlocked.last!.pull : discoveredClues.last(where: { !$0.pull.isEmpty })?.pull) ?? ""
            if !pending.isEmpty {
                let pullHint = latestPull.isEmpty ? "Invite the player in person to check \(pending)." : latestPull
                out.append("GRAVITY PULL (natural story momentum—never nag, never invent fake side-errands or tell the player to stay put while \(who) handles things remotely): \(pullHint) Remaining unchecked leads: \(pending).")
                out.append("PACING: Key reports are still pending in \(pending). Do NOT initiate the final rescue/action or invent a seconds-left countdown yet—and NEVER tell the player to stay seated while \(who) coordinates them over comms. If the player agrees or asks what to do next, warmly encourage them to head to \(pending) in person.")
            } else if !latestPull.isEmpty {
                out.append("GRAVITY PULL: \(latestPull)")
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
        if resolved {
            lines.append("Status: Mission complete! The objective has been accomplished.")
        } else if isReadyForFinale {
            lines.append("Status: All key reports are gathered — ready for the player's final decision or command.")
        } else {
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
    ///   arrivals, silent arrivals, resolved missions, and pure questions.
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

    /// Think-first AI prompt run ONLY when talking to an NPC who has an eligible locked clue.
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
}
