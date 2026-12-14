import Foundation

/// Guided, AI-first Inquiry Mode ("on rails" JSON tool menu).
///
/// Ordinary conversational turns stay light (0 ms extra foreground work, anchored by
/// `GridCheck.grounding`). Whenever the player asks a question or makes an outward inquiry
/// ("what is that pretty lady over there wearing?", "what's going on in this room?",
/// "what did you say earlier about the studio?"), Inquiry Mode guides the on-device model
/// through 1 or 2 tiny, concrete JSON menu steps:
///
///   Step 1 — Category picker: pick up to 3 concrete world properties (`clothing`, `activity`,
///            `relationship`, `backstory`, `room`, `object`, `outside`, `player_info`,
///            `past_dialogue`), or `[]` for pure small talk.
///   Step 2 — Concrete target picker (only when Step 1 picked a targeted category): pick exact
///            people from the cast roster, exact objects from the room map, and/or search words
///            for recalling earlier dialogue.
///
/// Deterministic Swift then pulls the exact ground truth from the room grid, character cards,
/// ties, and earlier transcript—including dual-POV sightlines (what you can see vs. what the
/// person facing you can see)—so the storyteller never has to invent details the app already holds.
enum Inquiry {
    enum Category: String, CaseIterable, Hashable {
        case mission = "mission"
        case clothing = "clothing"
        case activity = "activity"
        case relationship = "relationship"
        case backstory = "backstory"
        case room = "room"
        case object = "object"
        case outside = "outside"
        case playerInfo = "player_info"
        case pastDialogue = "past_dialogue"

        var needsPersonTarget: Bool {
            switch self {
            case .clothing, .activity, .relationship, .backstory: return true
            default: return false
            }
        }

        var needsObjectTarget: Bool { self == .object }
        var needsRecallQuery: Bool { self == .pastDialogue }
        var needsStep2: Bool { needsPersonTarget || needsObjectTarget || needsRecallQuery }
    }

    struct Targets: Equatable {
        var people: [String] = []
        var objects: [String] = []
        var recallQuery: String = ""
    }

    struct Result {
        var categories: [Category] = []
        var targets = Targets()
        /// Ground-truth sections injected directly into the storyteller's scene context.
        var sections: [String] = []
        /// True when the player inquired about the room itself or who/what is in it.
        var forceDetailedRoom = false
        /// True when the player asked about their current conversation partner's own life/past/dreams.
        var askedPartnerLife = false
        /// People other than the conversation partner whom the player inquired about.
        var askedAboutOthers: [String] = []
        /// Compact summary for the turn trace / Live log.
        var logSummary = ""
    }

    /// Broad, fast gate: decides whether a turn might be asking about the world, a person,
    /// an object, or earlier dialogue. Plain conversational remarks with no question or outward
    /// cue skip Inquiry Mode in 0 ms.
    static func shouldRun(input: String, parts: (did: String, said: String)?) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if text.contains("?") { return true }
        let cue = #"(?i)\b(who|what|where|when|whose|which|tell\s+me|describe|look\s+at|look\s+around|looks?\s+like|wearing|wears?|dressed\s+in|holding|doing\s+over|going\s+on|happening|anyone\s+else|anybody\s+else|who'?s\s+(here|that|she|he|over)|what'?s\s+(that|she|he|going|happening|around|outside|on\s+the|playing|the\s+time)|remember|earlier|before|last\s+time|you\s+said|she\s+said|he\s+said|i\s+(?:said|told|promised|confessed|gave)|between\s+us|mentioned|your\s+story|about\s+(yourself|her|him|them|that\s+(lady|woman|man|guy|girl|boy|person|fellow))|that\s+(pretty\s+|young\s+|old\s+)?(lady|woman|man|guy|girl|boy|fellow)\b|over\s+there|in\s+the\s+corner|outside|weather|rain(ing)?|storm|snow(ing)?|my\s+(pocket|bag|coat|things)|do\s+i\s+have|check\s+my)\b"#
        return text.range(of: cue, options: .regularExpression) != nil
    }

    // MARK: - Step 1: Category Picker

    static func categoryPrompt(in a: Adventure, input: String, partner: String) -> String {
        let me = Cards.first(a.playerName).lowercased()
        let partnerCard = a.cast.first { $0.name.caseInsensitiveCompare(partner) == .orderedSame }
        let partnerLabel = partnerCard.map { $0.name + ($0.role.isEmpty ? "" : " (\($0.role))") } ?? (partner.isEmpty ? "nobody in particular" : partner)
        let others: [String] = a.whereabouts.compactMap { w in
            let f = Cards.first(w.name).lowercased()
            guard !f.isEmpty, f != me, f != "you", w.name.caseInsensitiveCompare(partner) != .orderedSame else { return nil }
            let c = Cards.card(for: w, in: a)
            let name = c?.name ?? w.name
            let role = (c?.role ?? "").isEmpty ? "" : " (\(c!.role))"
            let whereTag = w.here == false ? " [elsewhere]" : " [in room]"
            return name + role + whereTag
        }
        let othersLine = others.isEmpty ? "(nobody else)" : others.joined(separator: "; ")

        let missionCat = a.caseBoard != nil
            ? "- mission: mission options, what to do next, where to go, reports/clues gathered so far, or who still needs to be checked\n"
            : ""
        let missionHint = a.caseBoard != nil
            ? "If the player asks \"what options are there?\", \"what do we do next?\", \"where should I go?\", or \"what do we know so far?\", pick [\"mission\"] ONLY.\n"
            : ""

        return """
        You help an interactive audio story look up exact ground-truth facts before the storyteller replies.

        ROOM: \(a.location.isEmpty ? "(unnamed)" : a.location)
        TALKING WITH: \(partnerLabel)
        OTHER PEOPLE: \(othersLine)
        THE PLAYER SAYS: \(Fovea.clip(input, 360))

        CATEGORIES (pick up to 3 that the storyteller needs to answer accurately, or [] if pure small talk):
        \(missionCat)- clothing: what someone is wearing or looks like (outfit, dress, coat, face, hair, age)
        - activity: what someone is doing, holding, or where they are sitting/standing right now
        - relationship: how people here know each other, feel about each other, or what has passed between them
        - backstory: someone's personal life, past, work, family, hopes, dreams, or how long they've been here
        - room: what is going on in this room, who is here, layout, atmosphere, sounds, or ways out
        - object: a specific piece of furniture, prop, music, drink, or item in the room (what it is, whose it is)
        - outside: the weather, time of day, sky, or what is outside the windows
        - player_info: what the player has/wears, how the player feels, or what someone knows about the player
        - past_dialogue: recalling something said, promised, or done earlier in the story

        \(missionHint)If the player asks a mission/strategy/action question ("Can we hail them?", "Can we use a tractor beam?", "What options are there?", "What do we do next?"), return ONLY ["mission"] — do NOT add "activity" or "room" unless they explicitly asked what someone is doing or what is in this room.
        If the player asks about another person ("that pretty lady over there", "who is she?", "what is she wearing?"), pick the matching categories (e.g. ["clothing"] or ["clothing","relationship"]).
        If the player asks "what's going on in this room?" or "who else is here?", pick ["room"].
        If the player is just making a polite remark or asking for an ordinary item ("can I have an apple?") without inquiring about facts/appearances/past, return [].

        Output ONLY one JSON object — first write 1 short sentence in "why" explaining what the player is actually asking for, THEN set "needs":
        {"why":"one short sentence","needs":["up to 3 strings from CATEGORIES, or []"]}
        The form:
        """
    }

    @MainActor
    static func parseCategories(_ raw: String) -> [Category] {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        guard let obj = JSONExtract.object(plain) ?? Optional(StoryEngine.salvageJSON(plain)), !obj.isEmpty else { return [] }
        let m = JSONExtract.plainKeys(obj)
        var rawList: [String] = []
        let val = m["needs"] ?? m["categories"] ?? m["need"] ?? m["category"]
        if let arr = val as? [Any] {
            rawList = arr.compactMap { JSONExtract.text($0) }
        } else if let str = val as? String, !str.isEmpty {
            rawList = str.components(separatedBy: CharacterSet(charactersIn: ",;|"))
        }
        var out: [Category] = []
        for item in rawList {
            let k = item.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            guard !k.isEmpty, k != "none", k != "nothing", k != "n/a" else { continue }
            let mapped: Category?
            if let exact = Category(rawValue: k) {
                mapped = exact
            } else if k.contains("mission") || k.contains("option") || k.contains("clue") || k.contains("lead") || k.contains("next") || k.contains("status") || k.contains("plan") || k.contains("objective") {
                mapped = .mission
            } else if k.contains("cloth") || k.contains("wear") || k.contains("outfit") || k.contains("dress") || k.contains("appear") || k.contains("look") {
                mapped = .clothing
            } else if k.contains("activ") || k.contains("doing") || k.contains("hold") || k.contains("where") || k.contains("position") {
                mapped = .activity
            } else if k.contains("relat") || k.contains("tie") || k.contains("know") && k.contains("other") {
                mapped = .relationship
            } else if k.contains("back") || k.contains("life") || k.contains("dream") || k.contains("hope") || k.contains("story") || k.contains("past") && !k.contains("dialog") && !k.contains("earlier") {
                mapped = .backstory
            } else if k.contains("room") || k.contains("here") || k.contains("around") || k.contains("scene") || k.contains("exit") || k.contains("door") {
                mapped = .room
            } else if k.contains("obj") || k.contains("item") || k.contains("prop") || k.contains("thing") || k.contains("furnit") || k.contains("music") {
                mapped = .object
            } else if k.contains("out") || k.contains("weather") || k.contains("rain") || k.contains("window") || k.contains("time") || k.contains("clock") {
                mapped = .outside
            } else if k.contains("player") || k.contains("invent") || k.contains("carry") || k.contains("have") || k.contains("self") {
                mapped = .playerInfo
            } else if k.contains("dialog") || k.contains("recall") || k.contains("earlier") || k.contains("memor") || k.contains("said") || k.contains("hist") {
                mapped = .pastDialogue
            } else {
                mapped = nil
            }
            if let mapped, !out.contains(mapped) {
                out.append(mapped)
                if out.count >= 3 { break }
            }
        }
        return out
    }

    // MARK: - Step 2: Concrete Target Picker

    static func objectMenu(in a: Adventure) -> [String] {
        var out: [String] = []
        func add(_ raw: String) {
            let n = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty, !out.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) {
                out.append(n)
            }
        }
        // 1. Carried items first (always relevant when asked about).
        for c in a.carrying { add(c) }
        if let r = a.room {
            let visible = r.objects.filter { $0.icon != "rug" }
            let poleTargets = Set((a.caseBoard?.clues ?? []).map { $0.sourceName.lowercased() }.filter { !$0.isEmpty })
            let poleKeywords = Set((a.caseBoard?.clues ?? []).flatMap { $0.objectKeywords.map { $0.lowercased() } })
            func isPoleObject(_ o: Thing) -> Bool {
                let low = o.name.lowercased()
                if poleTargets.contains(where: { low.contains($0) || $0.contains(low) }) { return true }
                return poleKeywords.contains(where: { $0.count >= 4 && low.contains($0) })
            }
            // 2. Objects with authored readable `details` or linked to a Story Pole.
            for o in visible where !(o.details ?? "").isEmpty || isPoleObject(o) { add(o.name) }
            // 3. Small tabletop/inspectable items before bulky chairs and tables.
            for o in visible where Rules.rule(o.icon).small { add(o.name) }
            // 4. Remaining furniture and fixtures.
            for o in visible { add(o.name) }
        }
        return Array(out.prefix(24))
    }

    static func personRoster(in a: Adventure, partner: String) -> [(name: String, label: String)] {
        let me = Cards.first(a.playerName).lowercased()
        var out: [(String, String)] = []
        for c in a.cast where !c.isPlayer {
            let f = Cards.first(c.name).lowercased()
            guard !f.isEmpty, f != me, f != "you" else { continue }
            let w = a.whereabouts.first { Cards.card(for: $0, in: a)?.id == c.id }
            let pr = Cards.pronoun(c.name, in: a)
            var bits: [String] = []
            if !c.role.isEmpty { bits.append(c.role) }
            if !pr.isEmpty { bits.append(pr) }
            if c.name.caseInsensitiveCompare(partner) == .orderedSame {
                bits.append("talking with you")
            } else if w?.here == false {
                bits.append("elsewhere")
            } else if let g = Fovea.gridSpot(a, c.name) {
                bits.append(Fovea.clip(g, 50))
            } else {
                bits.append("in the room")
            }
            if !c.looks.isEmpty { bits.append(Fovea.clip(c.looks, 55)) }
            let label = c.name + " (" + bits.joined(separator: ", ") + ")"
            out.append((c.name, label))
        }
        return out
    }

    static func targetPrompt(in a: Adventure, input: String, partner: String, categories: [Category]) -> String {
        let needsPeople = categories.contains(where: \.needsPersonTarget)
        let needsObjects = categories.contains(where: \.needsObjectTarget)
        let needsRecall = categories.contains(where: \.needsRecallQuery)

        let roster = personRoster(in: a, partner: partner)
        let objects = objectMenu(in: a)

        var lines: [String] = [
            "Pick the exact targets from the lists below so the app can fetch the true facts for this question.",
            "",
            "THE PLAYER SAYS: " + Fovea.clip(input, 360),
            "NEEDS: " + categories.map(\.rawValue).joined(separator: ", "),
        ]
        if needsPeople || needsRecall {
            lines.append("")
            lines.append("PEOPLE (use exact name before the parenthesis):")
            if roster.isEmpty {
                lines.append("- (none)")
            } else {
                lines += roster.map { "- " + $0.label }
            }
        }
        if needsObjects {
            lines.append("")
            lines.append("OBJECTS: " + (objects.isEmpty ? "(none)" : objects.joined(separator: "; ")))
        }
        if needsRecall {
            let recentHints = a.facts.suffix(4).map { Fovea.clip($0, 80) }
            if !recentHints.isEmpty {
                lines.append("")
                lines.append("RECENT FACTS ON FILE: " + recentHints.joined(separator: " | "))
            }
        }
        lines.append("")
        var rules: [String] = []
        if needsPeople {
            rules.append("- people: ONLY exact name(s) from PEOPLE that the player explicitly asked about (e.g., 'that pretty lady over there' -> the woman in the room; 'what are you wearing?' -> the person talking with you). If they asked about an object, screen, or bio-scans without naming anyone, return [].")
        } else {
            rules.append("- people: []")
        }
        if needsObjects {
            rules.append("- objects: exact name(s) from OBJECTS that the player is asking about. [] if none.")
        } else {
            rules.append("- objects: []")
        }
        if needsRecall {
            rules.append("- recall_query: 2 to 4 plain search words for what earlier dialogue/event to look up (e.g. 'studio rent', 'brother war', 'red hat').")
        } else {
            rules.append("- recall_query: \"\"")
        }
        lines += rules
        lines.append("")
        lines.append("Output ONLY one JSON object — first write 1 short sentence in \"why\" explaining who or what was explicitly asked about, THEN fill in people/objects/recall_query:")
        lines.append("{\"why\":\"one short sentence\",\"people\":[\"exact names from PEOPLE\"],\"objects\":[\"exact names from OBJECTS\"],\"recall_query\":\"2-4 words or empty\"}")
        lines.append("The form:")
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func parseTargets(_ raw: String, in a: Adventure, objects: [String]) -> Targets {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        guard let obj = JSONExtract.object(plain) ?? Optional(StoryEngine.salvageJSON(plain)), !obj.isEmpty else { return Targets() }
        let m = JSONExtract.plainKeys(obj)
        let castNames = a.cast.filter { !$0.isPlayer }.map(\.name)

        func stringList(_ v: Any?) -> [String] {
            if let arr = v as? [Any] { return arr.map { JSONExtract.text($0) } }
            if let s = v as? String, !s.isEmpty { return s.components(separatedBy: CharacterSet(charactersIn: ",;")) }
            return []
        }

        var out = Targets()
        for rawPerson in stringList(m["people"] ?? m["person"] ?? m["who"]) {
            let trimmed = rawPerson.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
            guard !trimmed.isEmpty, trimmed.lowercased() != "nobody", trimmed.lowercased() != "none" else { continue }
            var resolved = Looks.person(trimmed, in: castNames)
            if resolved.isEmpty {
                // Match by role label as fallback ("the friendly regular" -> "Dolores Vega").
                let bareRaw = Looks.bare(trimmed)
                if let match = a.cast.first(where: { !$0.isPlayer && !bareRaw.isEmpty && (Looks.bare($0.role) == bareRaw || Looks.bare($0.role).contains(bareRaw) || bareRaw.contains(Looks.bare($0.role)) && !Looks.bare($0.role).isEmpty) }) {
                    resolved = match.name
                }
            }
            if !resolved.isEmpty, !out.people.contains(where: { $0.caseInsensitiveCompare(resolved) == .orderedSame }) {
                out.people.append(resolved)
            }
        }

        for rawObj in stringList(m["objects"] ?? m["object"] ?? m["thing"]) {
            let trimmed = rawObj.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
            let bareRaw = Looks.bare(trimmed)
            guard !bareRaw.isEmpty, bareRaw != "none", bareRaw != "nothing" else { continue }
            if let match = objects.first(where: { Looks.bare($0) == bareRaw })
                ?? objects.first(where: { Looks.bare($0).contains(bareRaw) || bareRaw.contains(Looks.bare($0)) }) {
                if !out.objects.contains(where: { $0.caseInsensitiveCompare(match) == .orderedSame }) {
                    out.objects.append(match)
                }
            }
        }

        let rq = JSONExtract.text(m["recall_query"] ?? m["query"] ?? m["topic"])
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
        if rq.count >= 2, !["none", "nothing", "empty", "n/a"].contains(rq.lowercased()), !StoryEngine.echoesPrompt(rq) {
            out.recallQuery = Fovea.clip(rq, 60)
        }
        return out
    }

    // MARK: - Deterministic Ground-Truth Assembly

    /// Builds concrete, POV-honest ground truth sections for the storyteller strictly from what the
    /// app holds in the room grid, character cards, ties, and recalled dialogue.
    static func assemble(in a: Adventure, partner: String, categories: [Category], targets: Targets, recalledMemories: [String] = [], input: String = "") -> Result {
        var res = Result()
        res.categories = categories
        res.targets = targets
        guard !categories.isEmpty else { return res }

        let catSet = Set(categories)
        var summaryParts: [String] = []

        // 1. People inquiries (clothing, activity, relationship, backstory).
        let personCats = categories.filter(\.needsPersonTarget)
        if !personCats.isEmpty {
            var candidatePeople = targets.people
            // Guard against 4B roster dumps and unreferenced elsewhere leaks:
            // - If 3+ people were returned, keep only people explicitly named in input (or partner).
            // - If 2+ people were returned, drop any ELSEWHERE person who isn't referenced by name/role
            //   in input (unlike someone in the room, you can't silently point at someone in another room).
            if candidatePeople.count >= 2, !input.isEmpty {
                let lowInput = input.lowercased()
                func mentionedInInput(_ name: String) -> Bool {
                    let tokens = name.lowercased().split(separator: " ").map(String.init)
                        .filter { $0.count >= 3 && !["dr.", "chief", "commander", "helmsman", "engineer", "captain"].contains($0) }
                    if tokens.contains(where: { lowInput.contains($0) }) { return true }
                    if let c = a.cast.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }), !c.role.isEmpty {
                        let roleWords = Continuity.roleLabel(c.role).lowercased().split(separator: " ").map(String.init)
                            .filter { $0.count >= 4 && !["your", "officer", "chief"].contains($0) }
                        if roleWords.contains(where: { lowInput.contains($0) }) { return true }
                    }
                    return false
                }
                if candidatePeople.count >= 3 {
                    let namedInInput = candidatePeople.filter(mentionedInInput)
                    let collectiveCue = #"(?i)\b(everyone|everybody|anyone|anybody|crew|officers?|all of (them|us|you)|where (is|are) (they|everyone|everybody|the crew|every))\b"#
                    if !namedInInput.isEmpty {
                        candidatePeople = namedInInput
                    } else if lowInput.range(of: collectiveCue, options: .regularExpression) != nil {
                        // Collective whereabouts query ("Where is everyone?"): emit one crisp Cast Map roll call!
                        let rollCall: [String] = a.whereabouts.compactMap { w in
                            let c = Cards.card(for: w, in: a)
                            let name = c?.name ?? w.name
                            let f = Cards.first(name).lowercased()
                            guard !f.isEmpty, f != "you", f != Cards.first(a.playerName).lowercased() else { return nil }
                            return "  - \(name): \(CastMap.locationDescription(for: w, in: a))."
                        }
                        if !rollCall.isEmpty {
                            res.sections.append("Where everyone is right now (Cast Map ground truth — invent nobody here who is elsewhere):\n" + rollCall.joined(separator: "\n"))
                            summaryParts.append("cast map (\(rollCall.count))")
                        }
                        candidatePeople = []
                    } else {
                        candidatePeople = partner.isEmpty ? [] : [partner]
                    }
                } else {
                    candidatePeople = candidatePeople.filter { name in
                        let isPartner = !partner.isEmpty && name.caseInsensitiveCompare(partner) == .orderedSame
                        if isPartner { return true }
                        let isElsewhere = a.whereabouts.contains { $0.here == false && $0.name.caseInsensitiveCompare(name) == .orderedSame }
                        return !isElsewhere || mentionedInInput(name)
                    }
                }
            }
            let people = candidatePeople.isEmpty && !partner.isEmpty ? [partner] : candidatePeople
            let partnerCard = a.cast.first { $0.name.caseInsensitiveCompare(partner) == .orderedSame }
            let partnerThing = a.room.flatMap { r in partner.isEmpty ? nil : r.named(partner) }

            for name in people.prefix(2) {
                guard let c = a.cast.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
                let isPartner = !partner.isEmpty && c.name.caseInsensitiveCompare(partner) == .orderedSame
                if !isPartner { res.askedAboutOthers.append(c.name) }
                if isPartner && catSet.contains(.backstory) { res.askedPartnerLife = true }

                var lines: [String] = []
                let pr = Cards.pronoun(c.name, in: a)
                let roleTag = c.role.isEmpty ? "" : " (\(c.role))"
                let headerName = c.name + roleTag + (pr.isEmpty ? "" : " [\(pr)]")

                // Position & Dual-POV sightline (can YOU see them vs. can PARTNER see them?).
                if let w = a.whereabouts.first(where: { Cards.card(for: $0, in: a)?.id == c.id }) {
                    if w.here == false {
                        lines.append("Location: " + CastMap.locationDescription(for: w, in: a) + ".")
                    } else if let r = a.room, let me = r.player, let t = r.named(c.name) {
                        let pos = Fovea.gridSpot(a, c.name) ?? "in the room"
                        let pov = sightlineNote(viewer: me, partner: isPartner ? nil : partnerThing, target: t, in: r)
                        let headingBit = w.heading.isEmpty ? "" : " (preparing to head to \(w.heading))"
                        lines.append("Position & sightline: " + pos + headingBit + (pov.isEmpty ? "." : " — " + pov + "."))
                    } else {
                        let doing = w.doing.isEmpty ? "" : ", " + w.doing
                        lines.append("Position: in the room" + doing + ".")
                    }
                }

                // Clothing & appearance (exact truth from card + map, never invented).
                // Never dump outfits/looks of someone in another room unless the player actually asked about clothing.
                let isInSameRoom = a.whereabouts.first(where: { Cards.card(for: $0, in: a)?.id == c.id })?.here != false
                if catSet.contains(.clothing) || (!isPartner && isInSameRoom) {
                    let t = a.room?.named(c.name)
                    let dress = t.map { Fovea.outfit($0, c) } ?? c.wears
                    if !dress.isEmpty { lines.append("Wearing (exact): " + dress) }
                    if !c.looks.isEmpty { lines.append("Looks: " + c.looks) }
                }

                // Activity & what they hold right now.
                if catSet.contains(.activity) || catSet.contains(.clothing) || !isPartner {
                    let w = a.whereabouts.first { Cards.card(for: $0, in: a)?.id == c.id }
                    let t = a.room?.named(c.name)
                    let doing = (w?.doing.isEmpty == false ? w!.doing : (t?.doing ?? ""))
                    if !doing.isEmpty { lines.append("Doing right now: " + doing) }
                    if let h = t?.holding, !h.isEmpty { lines.append("Holding: " + h.joined(separator: ", ")) }
                    if let expr = t?.expression, !expr.isEmpty { lines.append("Expression: " + expr) }
                }

                // Relationship / ties between partner and this person (or everyone here).
                if catSet.contains(.relationship) || !isPartner {
                    var tieBits: [String] = []
                    if !isPartner, let pc = partnerCard, !pc.ties.isEmpty {
                        tieBits.append("How \(pc.name) knows them: " + Fovea.clip(pc.ties, 240))
                    }
                    if !c.ties.isEmpty, (isPartner || tieBits.isEmpty) {
                        tieBits.append("Ties here: " + Fovea.clip(c.ties, 240))
                    }
                    if let feels = a.feelings[c.name.lowercased()], !feels.isEmpty {
                        tieBits.append("Feels about you: " + feels)
                    }
                    if let moments = a.sharedMoments[c.name.lowercased()], !moments.isEmpty {
                        tieBits.append("Shared moments with you: " + moments.suffix(5).joined(separator: "; "))
                    } else if let between = a.between[c.name.lowercased()], !between.isEmpty {
                        tieBits.append("History with you: " + between.suffix(3).joined(separator: "; "))
                    }
                    if !tieBits.isEmpty { lines.append(tieBits.joined(separator: " ")) }
                }

                // Backstory / facts (only expose privateLife when asking the person themselves!).
                if catSet.contains(.backstory) {
                    if !c.desc.isEmpty { lines.append("Who they are: " + Fovea.clip(c.desc, 200)) }
                    let facts = Cards.facts(about: c, in: a).prefix(5).map { Fovea.clip($0, 150) }
                    if !facts.isEmpty { lines.append("Known facts: " + facts.joined(separator: " ")) }
                    if isPartner {
                        if !c.privateLife.isEmpty {
                            lines.append("Private life (they can share a little of this now because you asked): " + Fovea.clip(c.privateLife, 220))
                        }
                    } else {
                        lines.append("Note: keep to what \(partner.isEmpty ? "can be observed" : partner + " would genuinely know or observe"); do not invent private secrets about them.")
                    }
                } else if !isPartner, !c.desc.isEmpty {
                    lines.append("About them: " + Fovea.clip(c.desc, 160))
                }

                if !lines.isEmpty {
                    res.sections.append("About \(headerName) (ground every detail here; invent nothing):\n" + lines.map { "  - " + $0 }.joined(separator: "\n"))
                    summaryParts.append(c.name + " (" + personCats.map(\.rawValue).joined(separator: ", ") + ")")
                }
            }
        }

        // 2. Room inquiry ("what's going on in this room?", "who is here?").
        if catSet.contains(.room) {
            res.forceDetailedRoom = true
            var roomBits: [String] = []
            if let r = a.room {
                if !r.inside.isEmpty { roomBits.append("Inside: " + Fovea.clip(r.inside, 180)) }
                if let s = a.ambience[a.location.lowercased()], !s.isEmpty { roomBits.append("Atmosphere: " + Fovea.clip(s, 140)) }
                let detailedObjs = r.objects.filter { $0.icon != "rug" }.prefix(10).map { o -> String in
                    var s = o.name
                    if !o.makeup.isEmpty { s += " (\(Fovea.clip(o.makeup, 45)))" }
                    if !o.state.isEmpty { s += " [\(Fovea.clip(o.state, 40))]" }
                    if let owner = o.owner, !owner.isEmpty { s += " — \(Cards.first(owner))'s" }
                    return s
                }
                if !detailedObjs.isEmpty {
                    roomBits.append("Things really in this room: " + detailedObjs.joined(separator: "; "))
                }
            }
            if !roomBits.isEmpty {
                res.sections.append("Room details (the player asked about the room — ground your answer strictly here, invent nobody and nothing):\n" + roomBits.map { "  - " + $0 }.joined(separator: "\n"))
            }
            summaryParts.append("room")
        }

        // 3. Specific object inquiry.
        if catSet.contains(.object) {
            var objLines: [String] = []
            if let r = a.room {
                for name in targets.objects.prefix(3) {
                    if let o = r.objects.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) ?? r.named(name) {
                        var desc = o.name
                        if let g = Fovea.gridSpot(a, o.name) { desc += " — " + g }
                        if !o.makeup.isEmpty && !desc.contains(o.makeup) { desc += "; " + o.makeup }
                        if !o.state.isEmpty { desc += "; currently " + o.state }
                        if let onID = o.on, let host = r.thing(onID) { desc += "; resting on " + Fovea.bare(host.name) }
                        if let owner = o.owner, !owner.isEmpty { desc += "; belongs to " + owner }
                        if let rawDetails = o.details?.trimmingCharacters(in: .whitespacesAndNewlines), !rawDetails.isEmpty {
                            desc += "\n    Close inspection / reads: " + Fovea.clip(rawDetails, 380)
                        }
                        objLines.append(desc)
                    } else if a.carrying.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                        objLines.append(name + " — currently in your possession.")
                    }
                }
            }
            if !objLines.isEmpty {
                res.sections.append("Object details (ground every inscription and detail verbatim here; invent nothing):\n" + objLines.map { "  - " + $0 }.joined(separator: "\n"))
                summaryParts.append("object: " + targets.objects.prefix(3).joined(separator: ", "))
            }
        }

        // 4. Outside / weather / time inquiry.
        if catSet.contains(.outside) {
            let outAns = Looks.answer(Looks.Look(kind: .outside), in: a)
            let timeAns = Looks.answer(Looks.Look(kind: .time), in: a)
            let lines = outAns.lines + ["Current time: " + timeAns.text]
            res.sections.append("Outside & time:\n" + lines.map { "  - " + $0 }.joined(separator: "\n"))
            summaryParts.append("outside/time")
        }

        // 5. Player info inquiry.
        if catSet.contains(.playerInfo) {
            var pLines: [String] = []
            if let wear = a.room?.player?.wearing, !wear.isEmpty { pLines.append("You are wearing: " + wear) }
            pLines.append("You are carrying: " + (a.carrying.isEmpty ? "nothing in particular" : a.carrying.joined(separator: ", ")))
            if !a.body.isEmpty { pLines.append("Physically: " + a.body) }
            if !a.feels.isEmpty { pLines.append("How you feel: " + a.feels) }
            if !partner.isEmpty {
                let k = a.knows[partner.lowercased()] ?? []
                pLines.append(k.isEmpty ? "\(partner) knows nothing about you yet beyond what they can see." : "\(partner) knows about you: " + k.suffix(5).joined(separator: "; "))
            }
            res.sections.append("About you:\n" + pLines.map { "  - " + $0 }.joined(separator: "\n"))
            summaryParts.append("player_info")
        }

        // 6. Past dialogue / recall inquiry.
        if catSet.contains(.pastDialogue) {
            let query = targets.recallQuery.isEmpty ? targets.people.joined(separator: " ") : targets.recallQuery
            var mems: [String] = []
            // Always surface permanent sharedMoments (and fallback between/knows) for the current
            // partner and any referenced people so vague queries ("Remember what I told you?")
            // always recover player confessions, gestures, and promises even without exact keywords.
            var recallPeople: [String] = []
            if !partner.isEmpty { recallPeople.append(partner) }
            for name in targets.people where !recallPeople.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                recallPeople.append(name)
            }
            for personName in recallPeople {
                let key = personName.lowercased()
                let archived = a.sharedMoments[key] ?? []
                let recentBetween = archived.isEmpty ? (a.between[key] ?? []) : archived
                for line in recentBetween.suffix(5) {
                    let entry = "With \(personName): \(line)"
                    if !mems.contains(entry) { mems.append(entry) }
                }
            }
            for line in recalledMemories where !mems.contains(line) { mems.append(line) }
            if !query.isEmpty {
                let ans = Looks.answer(Looks.Look(kind: .remember, target: query), in: a)
                for line in ans.lines where !mems.contains(line) { mems.append(line) }
            }
            if mems.isEmpty {
                res.sections.append("Recalled from earlier: nothing earlier on record about that; do not invent past conversations.")
            } else {
                res.sections.append("Recalled from earlier in the story (true):\n" + mems.prefix(6).map { "  - " + Fovea.clip($0, 220) }.joined(separator: "\n"))
            }
            summaryParts.append("past: " + (query.isEmpty ? "earlier" : query))
        }

        if let board = a.caseBoard,
           categories.contains(.mission) || categories.contains(.playerInfo) || categories.contains(.room) || categories.contains(.pastDialogue) {
            res.sections.append("Mission & clues status (ground truth):\n  - " + board.statusSummary(in: a))
            summaryParts.append("mission (\(board.discoveredCount)/\(board.clues.count))")
        }

        res.logSummary = summaryParts.isEmpty ? categories.map(\.rawValue).joined(separator: ", ") : summaryParts.joined(separator: " · ")
        return res
    }

    /// Dual-POV sightline description: distinguishes what the player can directly see vs. what
    /// their conversation partner can see across the room.
    static func sightlineNote(viewer me: Thing, partner: Thing?, target: Thing, in room: Room) -> String {
        let playerSees = RoomGrid.seen(room, from: me, to: target)
        let partnerCanSee: Bool = {
            guard let p = partner, p.id != target.id else { return false }
            switch RoomGrid.seen(room, from: p, to: target) {
            case .front, .side: return true
            case .behind, .hidden: return false
            }
        }()
        switch playerSees {
        case .front, .side:
            return "in your line of sight"
        case .behind:
            if let p = partner, partnerCanSee {
                return "behind you (you can't see them without turning, though \(p.name) facing you CAN see them clearly and can describe what they see)"
            }
            return "behind you (heard, not seen unless you turn)"
        case .hidden(let by):
            if let p = partner, partnerCanSee {
                return "hidden from you behind \(Fovea.bare(by)), though \(p.name) can see them"
            }
            return "out of sight behind \(Fovea.bare(by))"
        }
    }
}
