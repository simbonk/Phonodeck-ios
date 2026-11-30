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
    /// The words the holder says when this lead is revealed, written on the card. Spoken in code
    /// in the holder's own voice when the lead reaches the player from elsewhere, so the moment
    /// lands even when the small model would paraphrase it. Empty = the model tells it.
    var line: String = ""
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
        line: String = "",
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
        self.line = line
        self.discovered = discovered
    }

    enum CodingKeys: String, CodingKey {
        case id, title, detail, hint, sourceKind, sourceName, room, gateKind, gateTarget, trigger, line, discovered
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
        line = try c.decodeIfPresent(String.self, forKey: .line) ?? ""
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
    /// How someone in another room reaches the player when they act before every lead is in,
    /// as a sentence with {name} for the holder (e.g. "The comms panel chirps, and {name}'s voice
    /// comes through."). Story text on the card, not engine logic.
    var reachBy: String? = nil
    /// What the ending shows once the order is carried out, written on the card. Optional so
    /// saved stories from before still load.
    var ending: String? = nil

    /// The words spoken in code, before the model's reply, when `clue` reaches the player from
    /// someone who isn't here: the card's arrival sentence and the holder's own line. Empty when
    /// the clue has no written line (the model tells it instead).
    func reachScript(_ clue: CaseClue) -> String {
        let words = clue.line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return "" }
        let template = (reachBy ?? "").isEmpty ? "A message comes through from {name}." : (reachBy ?? "")
        let intro = template.replacingOccurrences(of: "{name}", with: clue.sourceName)
        return intro + " \"" + words + "\""
    }
    var resolved: Bool = false

    var discoveredClues: [CaseClue] { clues.filter(\.discovered) }
    var discoveredCount: Int { clues.filter(\.discovered).count }
    var isReadyForFinale: Bool { discoveredCount >= readyThreshold }

    func clue(id: String) -> CaseClue? {
        clues.first { $0.id == id }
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
    func briefingLines(in a: Adventure, partner: String, room: String, newlyUnlocked: [CaseClue], executingFinale: Bool = false) -> [String] {
        var out: [String] = []
        out.append("MISSION OBJECTIVE: \(objective)")

        if !newlyUnlocked.isEmpty {
            for c in newlyUnlocked {
                out.append("REVEAL THIS NOW (\(c.title)): \(c.detail) — weave this truth naturally and plainly into this reply so the player hears it clearly.")
            }
        }

        let already = discoveredClues.filter { d in !newlyUnlocked.contains(where: { $0.id == d.id }) }
        if !already.isEmpty {
            let lines = already.map { "• \($0.title): \($0.detail)" }.joined(separator: " ")
            out.append("ALREADY DISCOVERED BY THE PLAYER: \(lines)")
        }

        // Subtle locked hints for the current partner ONLY when in their room (anti-spoiler: NEVER reveal c.detail!).
        if !partner.isEmpty, !executingFinale, !resolved {
            let lockedForPartner = clues.filter {
                !$0.discovered
                    && $0.sourceKind == .person
                    && $0.sourceName.caseInsensitiveCompare(partner) == .orderedSame
                    && ($0.room.isEmpty || $0.room.caseInsensitiveCompare(room) == .orderedSame)
                    && !$0.hint.isEmpty
            }
            for c in lockedForPartner {
                out.append("BEHAVIOURAL CUE FOR \(partner.uppercased()) (do NOT spoil their hidden secret yet): \(c.hint)")
            }
        }

        if executingFinale {
            out.append("EXECUTE THE FINALE NOW: The player has given the final command! Play out the COMPLETE, vivid, triumphant resolution from start to finish in THIS reply—do NOT ask for another confirmation, do NOT stop halfway through a countdown or maneuver, and do NOT end with a suspense question. Show the characters executing the plan, the mission succeeding completely, and the warm relief and pride afterward!")
            if !finalePrompt.isEmpty {
                out.append("FINALE DETAILS: \(finalePrompt)")
            }
        } else if resolved {
            out.append("MISSION COMPLETE: The objective has already been accomplished! Let the characters share warm relief, reflection, and quiet celebration—do NOT restart the countdown or ask for another 'Engage' or final command. The player can linger and talk as long as they like.")
        } else if isReadyForFinale, !finalePrompt.isEmpty {
            out.append("READY FOR DECISION / FINALE: \(finalePrompt)")
            out.append("PACING: All key reports are in—do NOT invent extra calibration loops, data-packet errands, or waiting steps. Let \(partner.isEmpty ? "the character" : Cards.first(partner)) confirm everything is ready and invite the player's final command or decision plainly.")
        } else {
            // Natural signposting toward connected rooms that still have clues or crew to check in with.
            let unvisitedOrPendingRooms: [String] = Array(Set(clues.filter { !$0.discovered }.map(\.room)))
                .filter { !$0.isEmpty && $0.caseInsensitiveCompare(room) != .orderedSame }
                .sorted()
            if !unvisitedOrPendingRooms.isEmpty {
                out.append("HELPFUL SIGNPOST (mention naturally if the player asks where to go or pauses): \(unvisitedOrPendingRooms.joined(separator: ", ")) still have reports or leads to check." + (signpost.isEmpty ? "" : " \(signpost)"))
            }
        }
        return out
    }

    /// The lead that comes to the player when they act before the key leads are in: the first
    /// undiscovered clue that has no gate, so the story can move on instead of stalling.
    func leadThatReachesYou() -> CaseClue? {
        clues.first { !$0.discovered && $0.gateKind == .open && $0.sourceKind == .person }
    }

    /// Lean-storyteller version of `briefingLines`: the objective, what the player knows, and ONE
    /// next beat, instead of a stack of rules. `reached` is a lead that just came to the player
    /// from someone elsewhere because they gave the order early.
    func leanBriefing(partner: String, room: String, newlyUnlocked: [CaseClue], reached: CaseClue?, executingFinale: Bool) -> [String] {
        var out: [String] = ["MISSION: \(objective)"]
        let known = discoveredClues.filter { d in !newlyUnlocked.contains { $0.id == d.id } && d.id != reached?.id }
        if !known.isEmpty {
            out.append("THE PLAYER ALREADY KNOWS: " + known.map { "\($0.title): \(Fovea.clip($0.detail, 160))" }.joined(separator: " | "))
        }
        let who = partner.isEmpty ? "the person with you" : Cards.first(partner)
        if !partner.isEmpty, !executingFinale, !resolved {
            for c in clues where !c.discovered && c.sourceKind == .person && !c.hint.isEmpty
                && c.sourceName.caseInsensitiveCompare(partner) == .orderedSame
                && (c.room.isEmpty || c.room.caseInsensitiveCompare(room) == .orderedSame) {
                out.append("WHAT \(Cards.first(partner).uppercased()) KEEPS BACK FOR NOW: \(c.hint)")
            }
        }
        let beat: String
        if executingFinale {
            beat = "The player's order is carried out now. Play it through to the end in this reply, with no more questions: the people act, it works, and the relief afterward. "
                + (ending ?? "") + (discoveredCount < clues.count ? " Some leads were never found; the ending reflects only what the player knew." : "")
        } else if let r = reached {
            let script = reachScript(r)
            if !script.isEmpty {
                beat = "This has just been heard, before your order could be carried out (already told; do not repeat it): " + script
                    + " Now \(who) reacts to this news in their own words, and asks you once what the order is now."
            } else {
                beat = "Before the order is carried out, word comes from \(r.sourceName): \(r.detail) Then \(who) asks you once for your final order."
            }
        } else if let c = newlyUnlocked.first {
            let speaker = c.sourceKind == .person ? Cards.first(c.sourceName) : who
            let words = c.line.trimmingCharacters(in: .whitespacesAndNewlines)
            beat = words.isEmpty ? "\(speaker) tells you plainly: \(c.detail)"
                : "\(speaker) tells you this, in these words: \"\(words)\""
        } else if resolved {
            beat = "The mission is done. The people here share relief and talk freely; nothing needs doing."
        } else if isReadyForFinale {
            beat = "Everything is ready. \(who) asks once, plainly, for your final order."
        } else if let next = clues.first(where: { !$0.discovered && !$0.room.isEmpty && $0.room.caseInsensitiveCompare(room) != .orderedSame }) {
            beat = "\(who) responds to you; if you seem unsure what to do, they point you to \(next.room), where \(next.sourceKind == .person ? next.sourceName : "something") may help."
        } else {
            beat = "\(who) responds to what you just did or said."
        }
        out.append("NEXT BEAT: " + beat)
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
        }
        let connected = a.rooms.map(\.name).filter { $0.caseInsensitiveCompare(a.location) != .orderedSame }
        if !connected.isEmpty {
            lines.append("Other rooms you can go to: \(connected.joined(separator: ", ")).")
        }
        return lines.joined(separator: " ")
    }

    /// Tiny single-question AI prompt (~0.8s) run ONLY when talking to an NPC who has an eligible locked clue.
    static func confrontationPrompt(clue: CaseClue, partner: String, input: String) -> String {
        let topic = clue.trigger.isEmpty ? clue.title : "\(clue.title) (\(clue.trigger))"
        return """
        Decide ONLY whether the player is asking about, mentioning, pressing on, or gently confronting \(partner) regarding: \(topic).

        PLAYER: \(Fovea.clip(input, 260))

        Output ONLY one JSON object:
        {"asked":"yes or no"}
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

    /// Tiny single-question AI prompt (~0.6s) run ONLY while `isReadyForFinale && !resolved` to detect
    /// when the player gives the final go-ahead/order so the storyteller plays out the complete finale.
    static func finaleCommandPrompt(objective: String, input: String, lastReply: String) -> String {
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = recent.isEmpty ? "" : "\nPREVIOUS MOMENT: \(Fovea.clip(String(recent.suffix(220)), 220))"
        return """
        MISSION: \(Fovea.clip(objective, 200))\(tail)
        PLAYER NOW: \(Fovea.clip(input, 240))

        All key reports are already gathered. Decide ONLY whether the player is now giving the go-ahead, confirming, ordering, or taking the final action to carry out and finish the mission (e.g. saying "engage", "green light", "do it", "ready", "save them", giving final rescue orders, or administering the cure)—versus still asking questions, chatting, or only walking somewhere without giving the order yet.

        Output ONLY one JSON object:
        {"execute":"yes or no"}
        The form:
        """
    }

    /// Lean storyteller's order check: sorts the turn into a question, one step of the work, or the
    /// final go-ahead, so a question is never read as an order.
    static func orderKindPrompt(objective: String, input: String, lastReply: String) -> String {
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = recent.isEmpty ? "" : "\nWHAT WAS JUST SAID TO THE PLAYER: \(Fovea.clip(String(recent.suffix(220)), 220))"
        return """
        MISSION: \(Fovea.clip(objective, 200))\(tail)
        PLAYER NOW: \(Fovea.clip(input, 240))

        What is the player doing right now? Pick one:
        - "question": asking something, including what to do next or whether something is safe.
        - "step": ordering or doing one part of the work, or agreeing to a step, while the mission is still being worked out.
        - "final": giving the go-ahead to carry out the rescue or finish the mission now.
        - "other": anything else (talking, walking, looking).

        Output ONLY one JSON object:
        {"kind":"question, step, final, or other"}
        The form:
        """
    }

    @MainActor
    static func parseOrderKind(_ raw: String) -> String {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let v = ((m["kind"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .,\n\"'")).lowercased()
        return ["question", "step", "final"].contains(v) ? v : "other"
    }

    @MainActor
    static func parseFinaleCommand(_ raw: String) -> Bool {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let v = ((m["execute"] as? String) ?? (m["answer"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .,\n\"'")).lowercased()
        return v == "yes" || v == "true" || (m["execute"] as? Bool == true)
    }
}
