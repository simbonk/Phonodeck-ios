import Foundation

/// AI-first Turn Router built from three ultra-focused individual questions plus gated specialists.
///
/// Rather than overloading a 4B model with one multi-field bundled classification prompt, each turn
/// asks three tiny, isolated single-purpose questions (~1.2–1.5s each on-device):
/// 1. `Did you move?` (`{"move":"in_room | leave_room | stay"}`)
/// 2. `Who are you talking to?` (`{"to":"...","about":"..."}`) — skipped when 0/1 solo NPC
/// 3. `Anything special in this turn?` (`{"inquiry":"yes|no","extra":[...]}`)
///
/// Specialists (`planRoomArrangement`, `decideSceneTransition`, `Inquiry`, `ItemAction`,
/// `CastEvent`, `NameEvent`, `TimeWeather`) run ONLY when requested (0 ms otherwise).
/// How Phonodeck routes each player turn before writing the reply.
/// - `auto` (Recommended): Uses isolated single-purpose questions on MLX (which ignores GBNF grammars)
///   and the 1-call Unified Director on GGUF (which enforces strict JSON grammars via llama.cpp).
/// - `individual`: Always use focused single-purpose questions (`Did you move?`, `Who?`, `Special?`).
/// - `combined`: Always use the 1-call Unified Director.
enum TurnRoutingMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case individual = "individual"
    case combined = "combined"

    static let storageKey = "turnRoutingModeV3"

    var id: Self { self }

    var title: String {
        switch self {
        case .auto: "Automatic (Recommended)"
        case .individual: "Step-by-step (MLX)"
        case .combined: "Single pass (Fast / GGUF)"
        }
    }
}

@MainActor
enum TurnRouter {
    typealias RoutingMode = TurnRoutingMode
    nonisolated static let routingModeKey = TurnRoutingMode.storageKey

    static var routingMode: TurnRoutingMode {
        let raw = UserDefaults.standard.string(forKey: routingModeKey) ?? TurnRoutingMode.auto.rawValue
        return TurnRoutingMode(rawValue: raw) ?? .auto
    }

    static func usesCombined(mode: TurnRoutingMode? = nil, isGGUF: Bool) -> Bool {
        switch mode ?? routingMode {
        case .individual: return false
        case .combined: return true
        case .auto: return isGGUF
        }
    }

    struct Decision: Equatable {
        enum Move: String, Equatable {
            case stay = "stay"
            case inRoom = "in_room"
            case leaveRoom = "leave_room"
        }

        enum Extra: String, CaseIterable, Hashable {
            case item = "item"
            case castEvent = "cast_event"
            case name = "name"
            case timeWeather = "time_weather"
        }

        var move: Move = .stay
        var to: String = ""
        var alsoTo: String = ""
        var about: String = ""
        var inquiry: Bool = false
        var extras: Set<Extra> = []
    }

    struct ItemAction: Equatable {
        enum Kind: String, Equatable {
            case none = "none"
            case take = "take"
            case putDown = "put_down"
            case handOver = "hand_over"
            case askBack = "ask_back"
            case needCheck = "need_check"
        }

        var kind: Kind = .none
        var item: String = ""
        var recipient: String = ""
        var remaining: String = ""
    }

    struct CastAction: Equatable {
        /// Existing cast members from ELSEWHERE who are arriving, joining, or returning here now.
        var joiningExisting: [String] = []
        /// Existing cast members from HERE who are leaving without the player.
        var leaving: [String] = []
        /// Short phrases for brand-new people arriving (never anyone already in HERE or ELSEWHERE).
        var newcomers: [String] = []

        var isEmpty: Bool { joiningExisting.isEmpty && leaving.isEmpty && newcomers.isEmpty }

        var summary: String {
            var parts: [String] = []
            if !joiningExisting.isEmpty { parts.append("join (\(joiningExisting.joined(separator: ", ")))") }
            if !leaving.isEmpty { parts.append("leave (\(leaving.joined(separator: ", ")))") }
            if !newcomers.isEmpty { parts.append("new (\(newcomers.joined(separator: ", ")))") }
            return parts.joined(separator: "; ")
        }
    }

    struct NameAction: Equatable {
        enum Kind: String, Equatable {
            case none = "none"
            case partner = "partner"
            case other = "other"
            case selfIntro = "self_intro"
        }

        var kind: Kind = .none
        var playerName: String = ""
    }

    struct TimeWeatherAction: Equatable {
        var skipsHours: Int = 0
        var weather: String = ""
    }

    // MARK: - Deterministic Cast Resolution (Hard Invariant)

    /// Maps an AI-returned person string (exact name, first name, surname, or role like
    /// "the bartender" / "the regular" / "schoolteacher") onto a real cast entry in `a`.
    static func resolvePerson(_ raw: String, in a: Adventure, includeElsewhere: Bool = false) -> String? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .,\"'\n"))
        let low = cleaned.lowercased()
        guard !low.isEmpty,
              !["none", "nobody", "no one", "n/a", "null", "nil", "empty", "you", "me", "player", "yourself", "both", "everyone", "everybody", "all"].contains(low) else {
            return nil
        }

        let hereNames = Set(a.whereabouts.filter { $0.here != false }.map { $0.name.lowercased() })
        let pool: [LoreEntry] = a.cast.filter { c in
            !c.isPlayer && (includeElsewhere || hereNames.isEmpty || hereNames.contains(c.name.lowercased()))
        }
        guard !pool.isEmpty else { return nil }

        // 1. Exact full name
        if let hit = pool.first(where: { $0.name.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            return hit.name
        }
        // 2. Strip role parenthetical if echoed ("Walter Pruitt (the bartender)")
        let beforeParen = cleaned.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? cleaned
        if let hit = pool.first(where: { $0.name.caseInsensitiveCompare(beforeParen) == .orderedSame }) {
            return hit.name
        }
        // 3. Exact first name or surname
        let bare = beforeParen.lowercased()
            .replacingOccurrences(of: #"^(?:the|a|an|mr\.?|mrs\.?|ms\.?|miss)\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if bare.count >= 2 {
            let firstMatches = pool.filter { Cards.first($0.name).lowercased() == bare }
            if firstMatches.count == 1 { return firstMatches[0].name }
            let lastMatches = pool.filter {
                let parts = $0.name.split(separator: " ")
                return parts.count >= 2 && parts.last?.lowercased() == bare
            }
            if lastMatches.count == 1 { return lastMatches[0].name }
        }
        // 4. Role label or distinctive role head noun ("bartender", "regular", "schoolteacher")
        if bare.count >= 3 {
            let roleMatches = pool.filter { c in
                let role = Continuity.roleLabel(c.role).lowercased()
                    .replacingOccurrences(of: #"^(?:the|a|an)\s+"#, with: "", options: .regularExpression)
                let roleHead = role.split(separator: " ").last.map(String.init) ?? ""
                return (!role.isEmpty && (role == bare || bare.contains(role) || role.contains(bare)))
                    || (roleHead.count >= 4 && (bare == roleHead || bare.hasSuffix(" " + roleHead)))
            }
            if roleMatches.count == 1 { return roleMatches[0].name }
        }
        // 5. Substring of full name (unique match)
        if bare.count >= 3 {
            let subMatches = pool.filter { $0.name.lowercased().contains(bare) }
            if subMatches.count == 1 { return subMatches[0].name }
        }
        return nil
    }

    // MARK: - Clean Action / Speech Separation

    /// Splits a player turn into physical `did` (action) and spoken `said` (dialogue) using
    /// `partsThisTurn` when available, or Phonodeck's `" Then I say: "` / `"I say: "` framing.
    static func splitTurn(input: String, parts: (did: String, said: String)?) -> (did: String, said: String) {
        if let p = parts {
            let d = p.did.trimmingCharacters(in: .whitespacesAndNewlines)
            let s = p.said.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” \n\t"))
            if !d.isEmpty || !s.isEmpty { return (d, s) }
        }
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimQ = CharacterSet(charactersIn: "\"“” \n\t")
        if let r = raw.range(of: " Then I say:", options: .caseInsensitive) {
            let d = String(raw[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let s = String(raw[r.upperBound...]).trimmingCharacters(in: trimQ)
            return (d, s)
        }
        if raw.lowercased().hasPrefix("i say:") {
            let s = String(raw.dropFirst(6)).trimmingCharacters(in: trimQ)
            return ("", s)
        }
        return (raw, "")
    }

    private static func labelFor(_ name: String, in a: Adventure) -> String {
        let role = a.cast.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.role ?? ""
        return role.isEmpty ? name : "\(name) (\(Continuity.roleLabel(role)))"
    }

    /// Connected rooms and door destinations outside the current room (e.g. "Engineering Deck; Sensor Bay").
    private static func exitsLine(in a: Adventure) -> String {
        var out: [String] = []
        let cur = a.location.trimmingCharacters(in: .whitespacesAndNewlines)
        func add(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.caseInsensitiveCompare(cur) != .orderedSame,
                  !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
            out.append(t)
        }
        for d in a.room?.doors ?? [] { add(d.leadsTo) }
        for r in a.rooms { add(r.name) }
        return out.joined(separator: "; ")
    }

    /// People currently in OTHER rooms along with which room they are in (e.g. "Dr. Emil Sato (in Sensor Bay)").
    private static func elsewhereLine(in a: Adventure) -> String {
        let cur = a.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let me = Cards.first(a.playerName).lowercased()
        let items: [String] = a.whereabouts.compactMap { w in
            guard w.here == false else { return nil }
            let first = Cards.first(w.name).lowercased()
            guard !first.isEmpty, first != me, first != "you" else { return nil }
            let roomName = (w.leftAt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !roomName.isEmpty, roomName.caseInsensitiveCompare(cur) != .orderedSame {
                return "\(w.name) (in \(roomName))"
            }
            return w.name
        }
        return items.joined(separator: "; ")
    }

    /// Returns the canonical name of an ELSEWHERE person if Q2 (`whoRaw`) tried to target someone
    /// currently in another room (e.g. player said "I head over to see Sato" while in Engineering Deck).
    static func elsewherePerson(in raw: String, adventure a: Adventure) -> String? {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        let toRaw = ((m["to"] as? String) ?? (m["target"] as? String) ?? (m["speaking_to"] as? String) ?? "")
            .trimmingCharacters(in: trim)
        guard !toRaw.isEmpty, !["both", "everyone", "everybody", "all", "nobody", "none", "no one"].contains(toRaw.lowercased()) else {
            return nil
        }
        // Only counts if they are NOT in the current room AND ARE tracked elsewhere.
        if resolvePerson(toRaw, in: a, includeElsewhere: false) != nil { return nil }
        guard let resolved = resolvePerson(toRaw, in: a, includeElsewhere: true) else { return nil }
        let isElsewhere = a.whereabouts.contains { $0.here == false && $0.name.caseInsensitiveCompare(resolved) == .orderedSame }
        return isElsewhere ? resolved : nil
    }

    /// Fast, zero-false-negative check for bare pure-speech acknowledgements/commands with no action
    /// ("Yes", "No", "Okay", "Ready", "Engage") that can never be physical locomotion or leaving a room.
    static func isTrivialStaySpeech(input: String, parts: (did: String, said: String)?) -> Bool {
        let split = splitTurn(input: input, parts: parts)
        guard split.did.isEmpty else { return false }
        let clean = split.said.lowercased()
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let trivial: Set<String> = [
            "yes", "yeah", "yep", "yup", "no", "nope", "nah", "okay", "ok", "sure",
            "ready", "engage", "do it", "go ahead", "thanks", "thank you", "copy",
            "agreed", "confirmed", "proceed", "aye", "understood", "right"
        ]
        return trivial.contains(clean)
    }

    // MARK: - Individual Question 1: Dedicated Movement Check (~8 output tokens)

    static func movePrompt(in a: Adventure, input: String, parts: (did: String, said: String)?, lastReply: String = "") -> String {
        let place = a.location.isEmpty ? "(unnamed place)" : a.location
        let youLine: String = {
            if let r = a.room, let me = r.player { return Fovea.youAt(r, me) }
            return a.spot.isEmpty ? "here" : a.spot
        }()
        let peopleHere = a.whereabouts.filter { $0.here != false }.map { labelFor($0.name, in: a) }
        let exits = exitsLine(in: a)
        let elsewhere = elsewhereLine(in: a)
        let split = splitTurn(input: input, parts: parts)
        let actionLine = split.did.isEmpty ? "(none)" : Fovea.clip(split.did, 200)
        let saidLine = split.said.isEmpty ? "(nothing)" : "\"\(Fovea.clip(split.said, 200))\""
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentTail = recent.isEmpty ? "" : Fovea.clip(String(recent.suffix(200)), 200)

        var prompt = """
        Decide ONLY whether the player stays put, moves inside \(place), or leaves \(place) for another room/outside.

        PLACE: \(place)
        YOU NOW: \(youLine)
        PEOPLE HERE: \(peopleHere.isEmpty ? "(nobody)" : peopleHere.joined(separator: "; "))
        """
        if !exits.isEmpty {
            prompt += "\nKNOWN EXITS / OTHER ROOMS: \(exits) (you can ALSO leave for ANY unlisted room, deck, galley, quarters, shop, or outdoor place)"
        }
        if !elsewhere.isEmpty {
            prompt += "\nELSEWHERE (in OTHER rooms — going/heading over to see ANY of these people is ALWAYS \"leave_room\"): \(elsewhere)"
        }
        if !recentTail.isEmpty {
            prompt += "\nJUST SAID BEFORE THIS: …\(recentTail)"
        }
        prompt += """

        ACTION: \(actionLine)
        SAID: \(saidLine)

        Pick ONE value for "move":
        - "stay": NO physical walk or posture change by YOU—pure talking/orders ("Yes", "Engage", "Masked pull green light"), asking a question about where to go next ("Where do I go next? Engineering or the bridge?"), polite invitation questions without stepping out yet ("Would you like to step outside for a little fresh air?", "Care to grab a drink later?"), sending OTHER people somewhere WITHOUT you ("Crew, head down to engineering while I hold the bridge"), looking around or looking at a screen/readout/object right here ("I look at the bio scans"), nodding, sipping, gesturing, OR operating/adjusting controls, a console, or an item already right in front of you ("I make the changes in the console"). If ACTION is (none) and SAID does not state that YOU yourself are walking, moving, sitting, standing, or leaving right now, ALWAYS answer "stay".
        - "in_room": YOU physically standing up, sitting down, walking across \(place), or approaching a person in PEOPLE HERE or a seat, table, or bar ALREADY INSIDE \(place) without leaving \(place). NEVER pick "in_room" if the player heads/walks/goes to another room, deck, galley, quarters, shop, or outdoor place—even if they ALSO mention sitting down or ordering a drink once they get there (that is ALWAYS "leave_room").
        - "leave_room": YOU yourself heading/walking/going to ANY other room, deck, galley, mess hall, quarters, shop, building, or outdoor place—WHETHER listed in KNOWN EXITS OR a brand-new unlisted place (e.g. "I head down to the galley and order a scotch", "go to the captain's quarters", "walk into the café")—OR going to see ANY person in ELSEWHERE (e.g. "head over to see Sato"), stepping through a door/lift, or going outside. This INCLUDES spoken statements or group rallying orders in SAID where YOU go too ("Let's go to the bridge", "Everyone to the galley, let's go have drinks!", "We can go to the sensor bay", even with minor voice typos like "goto" or "sensor bed")—"let's go" / "we're going" ALWAYS includes YOU and is ALWAYS "leave_room"!

        Output ONLY one JSON object — first write 1 short sentence in "why" checking whether the player is heading to another room (listed or unlisted)/elsewhere person, moving inside this room, or staying put, THEN set "move":
        {"why":"one short sentence","move":"stay, in_room, or leave_room"}
        The form:
        """
        return prompt
    }

    static func parseMove(_ raw: String) -> Decision.Move {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        let moveRaw = ((m["move"] as? String) ?? (m["movement"] as? String) ?? (m["going"] as? String) ?? "")
            .trimmingCharacters(in: trim).lowercased()
        if moveRaw.contains("leave") || moveRaw.contains("exit") || moveRaw == "new_room" || moveRaw == "outside" {
            return .leaveRoom
        }
        if moveRaw.contains("in_room") || moveRaw.contains("in room") || moveRaw.contains("move")
            || moveRaw.contains("walk") || moveRaw.contains("approach") || moveRaw.contains("sit")
            || moveRaw.contains("stand") || moveRaw == "yes" {
            return .inRoom
        }
        return .stay
    }

    // MARK: - Individual Question 2: Dedicated Target & About Check (think-first)

    static func whoPrompt(in a: Adventure, input: String, parts: (did: String, said: String)?, lastReply: String = "") -> String {
        let engagedNames = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
        let talkingWith = engagedNames.isEmpty ? "nobody" : engagedNames.map { labelFor($0, in: a) }.joined(separator: "; ")
        let inRoomLines: [String] = a.whereabouts.filter { $0.here != false }.map { w in
            let spot = Fovea.gridSpot(a, w.name) ?? w.at
            return "- \(labelFor(w.name, in: a))" + (spot.isEmpty ? "" : ": \(Fovea.clip(spot, 50))")
        }
        let elsewhereNames = a.whereabouts.filter { $0.here == false }.map { labelFor($0.name, in: a) }
        let split = splitTurn(input: input, parts: parts)
        let actionLine = split.did.isEmpty ? "(none)" : Fovea.clip(split.did, 180)
        let saidLine = split.said.isEmpty ? "(nothing)" : "\"\(Fovea.clip(split.said, 180))\""
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentTail = recent.isEmpty ? "" : Fovea.clip(String(recent.suffix(180)), 180)

        var prompt = """
        Decide ONLY who the player is approaching or talking to right now, and whether they ask ABOUT a different third person.

        WAS TALKING WITH: \(talkingWith)
        PEOPLE HERE:
        \(inRoomLines.isEmpty ? "- (nobody)" : inRoomLines.joined(separator: "\n"))
        """
        if !elsewhereNames.isEmpty {
            prompt += "\nELSEWHERE: " + elsewhereNames.joined(separator: "; ")
        }
        if !recentTail.isEmpty {
            prompt += "\nJUST SAID BEFORE THIS: …\(recentTail)"
        }
        prompt += """

        ACTION: \(actionLine)
        SAID: \(saidLine)

        RULES:
        - "to": exact name from PEOPLE HERE whom the player is approaching, turning to, sitting with, introducing themselves to, or speaking to right now (or "both" if addressing multiple people, or "nobody"). Keep WAS TALKING WITH if they are simply replying. If ACTION approaches someone by role ("the regular", "the bartender"), put THAT person's exact name in "to".
        - "about": exact name from PEOPLE HERE or ELSEWHERE ONLY if the player stays talking to "to" and asks them ABOUT a different named cast member (e.g. "what is that lady over there wearing?"). NEVER put the same person as "to" into "about", and NEVER map an unnamed outsider, stranger, pilot, or object onto a cast member—use "none" instead.

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "to" and "about":
        {"why":"one short sentence","to":"exact name, both, or nobody","about":"exact name or none"}
        The form:
        """
        return prompt
    }

    static func parseWho(_ raw: String, in a: Adventure) -> (to: String, alsoTo: String, about: String) {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")

        func str(_ keys: String...) -> String {
            for k in keys {
                if let s = m[k] as? String {
                    let t = s.trimmingCharacters(in: trim)
                    if !t.isEmpty { return t }
                }
            }
            return ""
        }

        var to = ""
        var alsoTo = ""
        let toRaw = str("to", "target", "speaking_to")
        let toLow = toRaw.lowercased()
        if ["both", "everyone", "everybody", "all"].contains(toLow) {
            let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
            let others = a.whereabouts.filter { $0.here != false && !engaged.contains($0.name) }.map(\.name)
            let ordered = engaged + others
            if let first = ordered.first { to = first }
            if ordered.count >= 2 { alsoTo = ordered[1] }
        } else if let resolved = resolvePerson(toRaw, in: a, includeElsewhere: false) {
            to = resolved
        } else if !["nobody", "none", "no one"].contains(toLow) {
            let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }
            if engaged.count == 1 { to = engaged[0].name }
        }

        var about = ""
        let aboutRaw = str("about", "asking_about")
        if let resolvedAbout = resolvePerson(aboutRaw, in: a, includeElsewhere: true),
           resolvedAbout.caseInsensitiveCompare(to) != .orderedSame {
            about = resolvedAbout
        }

        return (to, alsoTo, about)
    }

    // MARK: - Individual Question 3: Dedicated Inquiry & Specialist Flags (think-first)

    static func flagsPrompt(in a: Adventure, input: String, parts: (did: String, said: String)?, lastReply: String = "") -> String {
        let split = splitTurn(input: input, parts: parts)
        let actionLine = split.did.isEmpty ? "(none)" : Fovea.clip(split.did, 180)
        let saidLine = split.said.isEmpty ? "(nothing)" : "\"\(Fovea.clip(split.said, 180))\""
        let missionInq = a.caseBoard != nil ? ", mission options/clues/what to do next" : ""
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentTail = recent.isEmpty ? "" : Fovea.clip(String(recent.suffix(180)), 180)

        var prompt = "Tag ONLY whether this turn needs a fact lookup (\"inquiry\") or a special handler (\"extra\").\n\n"
        if !a.carrying.isEmpty {
            prompt += "HOLDING: " + a.carrying.prefix(5).joined(separator: ", ") + "\n"
        }
        if !recentTail.isEmpty {
            prompt += "JUST SAID BEFORE THIS: …\(recentTail)\n"
        }
        prompt += """
        ACTION: \(actionLine)
        SAID: \(saidLine)

        1. inquiry: "yes" ONLY if the player asks a question about someone's clothes/looks/life/ties, what is in this room, an object, weather, what they carry, earlier dialogue\(missionInq), OR explicitly looks around/searches/examines a room or object for clues or details; "no" for walking, commands/orders, greetings, introductions, name exchanges, drink orders, or ordinary chat.
        2. extra: [] usually, or up to 2 tags from ["item", "cast_event", "name", "time_weather"]:
           - "item": physically picking up, putting down, handing over, asking back, or pulling out an object (NOT verbal commands like "green light" or "engage", and NOT idioms like "take a sip/seat/walk" or refusing).
           - "cast_event": player narrates a NEW person arriving or one or more existing characters arriving, joining, leaving, or returning without the player.
           - "name": asking someone's name OR introducing yourself ("my name is...", "introduce myself").
           - "time_weather": player explicitly skips hours/days or changes the weather.

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "inquiry" and "extra":
        {"why":"one short sentence","inquiry":"yes or no","extra":[]}
        The form:
        """
        return prompt
    }

    static func parseFlags(_ raw: String) -> (inquiry: Bool, extras: Set<Decision.Extra>) {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return (false, []) }
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")

        let inqRaw = ((m["inquiry"] as? String) ?? (m["asks"] as? String) ?? "").trimmingCharacters(in: trim).lowercased()
        let inquiry = inqRaw == "yes" || inqRaw == "true" || (m["inquiry"] as? Bool == true)

        var rawTags: [String] = []
        if let arr = m["extra"] as? [Any] ?? m["extras"] as? [Any] {
            rawTags = arr.compactMap { $0 as? String }
        } else if let s = (m["extra"] as? String) ?? (m["extras"] as? String), !s.isEmpty {
            rawTags = s.components(separatedBy: CharacterSet(charactersIn: ",;| "))
        }
        var extras = Set<Decision.Extra>()
        for t in rawTags {
            let low = t.trimmingCharacters(in: trim).lowercased()
            switch low {
            case "item", "items", "object", "take", "hand_over", "put_down": extras.insert(.item)
            case "cast_event", "cast", "arrival", "departure", "return": extras.insert(.castEvent)
            case "name", "names", "intro", "introduce", "self_intro": extras.insert(.name)
            case "time_weather", "time", "weather", "skip": extras.insert(.timeWeather)
            default: break
            }
        }
        return (inquiry, extras)
    }

    // MARK: - Unified Context-Aware Director (1 coherent call per turn, default on GGUF)

    static func routePrompt(in a: Adventure, input: String, parts: (did: String, said: String)?, lastReply: String) -> String {
        let place = a.location.isEmpty ? "(unnamed place)" : a.location
        let youLine: String = {
            if let r = a.room, let me = r.player { return Fovea.youAt(r, me) }
            return a.spot.isEmpty ? "here" : a.spot
        }()
        let engagedNames = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
        let talkingWith = engagedNames.isEmpty ? "nobody" : engagedNames.map { labelFor($0, in: a) }.joined(separator: "; ")
        let inRoomLines: [String] = a.whereabouts.filter { $0.here != false }.map { w in
            let spot = Fovea.gridSpot(a, w.name) ?? w.at
            return "- \(labelFor(w.name, in: a))" + (spot.isEmpty ? "" : ": \(Fovea.clip(spot, 50))")
        }
        let elsewhere = elsewhereLine(in: a)
        let exits = exitsLine(in: a)
        let split = splitTurn(input: input, parts: parts)
        let actionLine = split.did.isEmpty ? "(none)" : Fovea.clip(split.did, 200)
        let saidLine = split.said.isEmpty ? "(nothing)" : "\"\(Fovea.clip(split.said, 200))\""
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentTail = recent.isEmpty ? "" : Fovea.clip(String(recent.suffix(220)), 220)

        var prompt = """
        You are the turn director for an interactive voice story. Route this turn into compact JSON.

        PLACE: \(place)
        YOU NOW: \(youLine)
        WAS TALKING WITH: \(talkingWith)
        PEOPLE HERE:
        \(inRoomLines.isEmpty ? "- (nobody)" : inRoomLines.joined(separator: "\n"))
        """
        if !exits.isEmpty { prompt += "\nKNOWN EXITS / OTHER ROOMS: " + exits + " (you can ALSO leave for ANY unlisted room, deck, galley, quarters, shop, or outdoor place)" }
        if !elsewhere.isEmpty { prompt += "\nELSEWHERE (in OTHER rooms — going/heading over to see ANY of these people is ALWAYS \"leave_room\"): " + elsewhere }
        if !a.carrying.isEmpty { prompt += "\nHOLDING: " + a.carrying.prefix(5).joined(separator: ", ") }
        if !recentTail.isEmpty { prompt += "\nJUST SAID BEFORE THIS: …\(recentTail)" }
        prompt += "\nACTION: \(actionLine)\nSAID: \(saidLine)\n\n"
        let missionHint = a.caseBoard != nil
            ? ", or asking about mission options/status/reports/what to do next"
            : ""
        prompt += """
        FIELDS (think briefly in "why" first, then decide in this exact order):
        1. move:
           - "stay": NO physical walk or posture change by YOU—pure talking/orders ("Yes", "Engage", "Masked pull green light"), asking where to go next ("Where do I go next?"), sending OTHER people somewhere WITHOUT you, looking around or looking at a screen/readout/object right here ("I look at the bio scans"), nodding, sipping, gesturing, OR operating controls/consoles in front of you. If ACTION is (none) and SAID does not state that YOU yourself are walking, sitting, standing, or leaving, ALWAYS answer "stay".
           - "in_room": YOU physically standing up, sitting down, walking across \(place), or approaching a person in PEOPLE HERE or a seat/table/bar ALREADY INSIDE \(place) without leaving \(place). NEVER pick "in_room" if going to another room, deck, galley, shop, or outdoor place—even if also ordering a drink or sitting down there (that is ALWAYS "leave_room").
           - "leave_room": YOU yourself heading/walking/going to ANY other room, deck, galley, quarters, shop, or outdoor place (WHETHER listed in KNOWN EXITS OR a brand-new unlisted place!), going to see ANY person in ELSEWHERE (e.g. "head over to see Sato"), stepping through a door/lift, or going outside. This INCLUDES spoken statements or group rallying orders in SAID where YOU go too ("Let's go to the bridge", "Everyone to the galley, let's go have drinks!", "Let's head to the sensor bay together", even with minor voice typos like "goto" or "sensor bed")—"let's go" ALWAYS includes YOU and is ALWAYS "leave_room"!
        2. to: exact name from PEOPLE HERE whom the player is approaching, turning to, sitting with, or speaking to right now (or "both", or "nobody"). Keep WAS TALKING WITH if they are simply replying.
        3. about: exact name ONLY if asking "to" ABOUT a different third person; otherwise "none".
        4. inquiry: "yes" ONLY if asking about someone's clothes/looks/life/ties, what is in this room, an object, weather, what you hold, earlier dialogue\(missionHint), OR inspecting/searching for clues; "no" for walking, greetings, bare orders ("Engage", "Yes"), or ordinary chat.
        5. extra: [] usually, or up to 2 tags from ["item", "cast_event", "name", "time_weather"] ("item" ONLY for physically picking up, setting down, or handing over a concrete portable object — NOT verbal commands or consoles).

        Output ONLY one JSON object:
        {"why":"one short sentence","move":"stay, in_room, or leave_room","to":"exact name, both, or nobody","about":"exact name or none","inquiry":"yes or no","extra":[]}
        The form:
        """
        return prompt
    }

    static func parseDecision(_ raw: String, in a: Adventure) -> Decision? {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return nil }
        var d = Decision()
        d.move = parseMove(raw)
        let who = parseWho(raw, in: a)
        d.to = who.to
        d.alsoTo = who.alsoTo
        d.about = who.about
        // Hard invariant: moving toward someone stationed in ANOTHER room is always leaving the room.
        if d.move == .inRoom, elsewherePerson(in: raw, adventure: a) != nil {
            d.move = .leaveRoom
        }
        let flags = parseFlags(raw)
        d.inquiry = flags.inquiry
        d.extras = flags.extras
        return d
    }


    // MARK: - Specialist 1: AI Item Action Resolver (only when extras contains .item)

    static func itemPrompt(in a: Adventure, input: String, lastReply: String) -> String {
        let holdLine = a.carrying.isEmpty ? "(nothing)" : a.carrying.joined(separator: "; ")
        var propSet: [String] = []
        for p in Cards.props(a) {
            if !propSet.contains(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) { propSet.append(p) }
        }
        for o in (a.room?.objects ?? []) where o.icon != "rug" {
            let short = Zone.short(o.name)
            if !short.isEmpty, !propSet.contains(where: { $0.caseInsensitiveCompare(short) == .orderedSame }) {
                propSet.append(short)
            }
        }
        let npcHeld: [String] = (a.room?.people ?? []).filter { $0.kind == .person && !$0.holding.isEmpty }
            .map { "\($0.name): \($0.holding.joined(separator: ", "))" }
        let peopleNames = a.whereabouts.filter { $0.here != false }.map(\.name)

        var prompt = """
        Resolve the physical object action in this turn.

        YOU HOLD: \(holdLine)
        PROPS HERE: \(propSet.isEmpty ? "(none)" : propSet.prefix(14).joined(separator: "; "))
        """
        if !npcHeld.isEmpty { prompt += "\nOTHERS HOLD: " + npcHeld.joined(separator: "; ") }
        if !peopleNames.isEmpty { prompt += "\nPEOPLE HERE: " + peopleNames.joined(separator: "; ") }
        if !lastReply.isEmpty { prompt += "\nBEFORE THIS: \(Fovea.clip(lastReply, 220))" }
        prompt += "\nPLAYER: \(Fovea.clip(input, 260))\n\n"
        prompt += """
        ACTIONS:
        - "take": picks up, accepts, or keeps a physical object (resolve "it"/"them" from BEFORE THIS).
        - "put_down": sets down or drops something from YOU HOLD.
        - "hand_over": gives, hands, pays, or passes something from YOU HOLD to someone in PEOPLE HERE (if giving ONLY ONE of a pair/plural like "two glasses of stout", put the single item in "item" and what stays in your hand in "remaining").
        - "ask_back": asks to get back an object handed over earlier.
        - "need_check": pulls out, unlocks, lights, or uses a tool/item from pockets/bag they might not have.
        - "none": refuses ("I can't take it"), idiom ("take a seat/sip/walk/her hand"), or a person.

        Output ONLY one JSON object:
        {"action":"none, take, put_down, hand_over, ask_back, or need_check","item":"object name or empty","recipient":"exact person name or empty","remaining":"if giving/setting down only part of a plural item in YOU HOLD, what remains in your hand, else empty"}
        The form:
        """
        return prompt
    }

    static func parseItemAction(_ raw: String, in a: Adventure) -> ItemAction {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return ItemAction() }
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")

        let actRaw = ((m["action"] as? String) ?? "").trimmingCharacters(in: trim).lowercased()
        let kind: ItemAction.Kind
        switch actRaw {
        case "take", "pickup", "pick_up", "grab", "keep": kind = .take
        case "put_down", "put down", "drop", "set_down": kind = .putDown
        case "hand_over", "hand over", "give", "pay", "pass": kind = .handOver
        case "ask_back", "ask back", "return": kind = .askBack
        case "need_check", "need check", "use", "check": kind = .needCheck
        default: kind = .none
        }
        guard kind != .none else { return ItemAction() }
        if kind == .needCheck { return ItemAction(kind: .needCheck, item: "", recipient: "") }

        let item = ((m["item"] as? String) ?? "").trimmingCharacters(in: trim)
        guard item.count >= 2, !StoryEngine.echoesPrompt(item),
              !["none", "nothing", "empty", "n/a", "null"].contains(item.lowercased()) else {
            return ItemAction()
        }
        let recRaw = ((m["recipient"] as? String) ?? "").trimmingCharacters(in: trim)
        let recipient = resolvePerson(recRaw, in: a, includeElsewhere: false) ?? ""
        var remaining = ((m["remaining"] as? String) ?? "").trimmingCharacters(in: trim)
        if remaining.count < 2 || StoryEngine.echoesPrompt(remaining)
            || ["none", "nothing", "empty", "n/a", "null"].contains(remaining.lowercased()) {
            remaining = ""
        }
        return ItemAction(kind: kind, item: item, recipient: recipient, remaining: remaining)
    }

    // MARK: - Specialist 2: AI Cast Event Resolver (only when extras contains .castEvent)

    static func castPrompt(in a: Adventure, input: String) -> String {
        let here = a.whereabouts.filter { $0.here != false }.map { labelFor($0.name, in: a) }
        let elsewhere = a.whereabouts.filter { $0.here == false }.map { labelFor($0.name, in: a) }
        return """
        Resolve who is arriving, joining, leaving, or returning in this room without the player leaving.
        HERE (already in this room): \(here.isEmpty ? "(none)" : here.joined(separator: "; "))
        ELSEWHERE (existing characters currently in other rooms): \(elsewhere.isEmpty ? "(none)" : elsewhere.joined(separator: "; "))
        PLAYER: \(Fovea.clip(input, 260))

        RULES:
        - "joining_existing": list exact names from ELSEWHERE who are arriving, showing up, walking in, or returning to join the player now (match first names, roles, group references like "senior officers", or close dictation spellings like "Orin" -> "Helmsman Oren Pike"). Empty [] if none.
        - "leaving": list exact names from HERE who are leaving or walking out without the player. Empty [] if none.
        - "newcomers": list short descriptions (2-4 words copied from PLAYER) ONLY for brand-new people who are NOT in HERE or ELSEWHERE. ALWAYS [] if everyone arriving matches people in ELSEWHERE.

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN fill the three arrays:
        {"why":"one short sentence","joining_existing":["exact names from ELSEWHERE"],"leaving":["exact names from HERE"],"newcomers":["short description of any brand-new person"]}
        The form:
        """
    }

    static func parseCastAction(_ raw: String, in a: Adventure) -> CastAction {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return CastAction() }
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        let skipWords: Set<String> = ["none", "nothing", "nobody", "empty", "n/a", "null", "exact names from elsewhere", "exact names from here"]

        func listOfStrings(_ keys: String...) -> [String] {
            for k in keys {
                if let arr = m[k] as? [Any] {
                    return arr.compactMap { ($0 as? String)?.trimmingCharacters(in: trim) }.filter { !$0.isEmpty }
                }
                if let s = m[k] as? String {
                    let t = s.trimmingCharacters(in: trim)
                    if !t.isEmpty, !skipWords.contains(t.lowercased()) { return [t] }
                }
            }
            return []
        }

        func appendUnique(_ name: String, to list: inout [String]) {
            if !list.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                list.append(name)
            }
        }

        var result = CastAction()

        // 1. Existing characters joining / returning from ELSEWHERE.
        for item in listOfStrings("joining_existing", "joining", "returning", "join") {
            if let resolved = resolvePerson(item, in: a, includeElsewhere: true),
               a.whereabouts.contains(where: { $0.here == false && $0.name.caseInsensitiveCompare(resolved) == .orderedSame }) {
                appendUnique(resolved, to: &result.joiningExisting)
            }
        }

        // 2. Existing characters leaving from HERE.
        for item in listOfStrings("leaving", "departing", "leave") {
            if let resolved = resolvePerson(item, in: a, includeElsewhere: false) {
                appendUnique(resolved, to: &result.leaving)
            }
        }

        // 3. Brand-new arrivals (never anyone already in HERE or ELSEWHERE).
        for item in listOfStrings("newcomers", "new", "arrivals") {
            let low = item.lowercased()
            guard item.count >= 2, !skipWords.contains(low), !StoryEngine.echoesPrompt(item) else { continue }
            if let existing = resolvePerson(item, in: a, includeElsewhere: true) {
                if a.whereabouts.contains(where: { $0.here == false && $0.name.caseInsensitiveCompare(existing) == .orderedSame }) {
                    appendUnique(existing, to: &result.joiningExisting)
                }
                continue
            }
            appendUnique(item, to: &result.newcomers)
        }

        // 4. Backward compatibility if a small model emits legacy {"event":"...","who":"..."}.
        if result.isEmpty {
            let ev = ((m["event"] as? String) ?? "").trimmingCharacters(in: trim).lowercased()
            let whoRaw = ((m["who"] as? String) ?? "").trimmingCharacters(in: trim)
            if !whoRaw.isEmpty, !skipWords.contains(whoRaw.lowercased()) {
                switch ev {
                case "departure", "depart", "leave", "leaves":
                    if let who = resolvePerson(whoRaw, in: a, includeElsewhere: false) {
                        appendUnique(who, to: &result.leaving)
                    }
                case "return", "returns", "returning", "comes_back":
                    if let who = resolvePerson(whoRaw, in: a, includeElsewhere: true),
                       a.whereabouts.contains(where: { $0.here == false && $0.name.caseInsensitiveCompare(who) == .orderedSame }) {
                        appendUnique(who, to: &result.joiningExisting)
                    }
                case "arrival", "arrive", "newcomer", "enters":
                    if let existing = resolvePerson(whoRaw, in: a, includeElsewhere: true) {
                        if a.whereabouts.contains(where: { $0.here == false && $0.name.caseInsensitiveCompare(existing) == .orderedSame }) {
                            appendUnique(existing, to: &result.joiningExisting)
                        }
                    } else if !StoryEngine.echoesPrompt(whoRaw) {
                        appendUnique(whoRaw, to: &result.newcomers)
                    }
                default:
                    break
                }
            }
        }

        return result
    }

    // MARK: - Specialist 3: AI Name / Introduction Resolver (only when extras contains .name)

    static func namePrompt(input: String) -> String {
        """
        How does the player ask about or give names here?
        PLAYER: \(Fovea.clip(input, 260))
        - "partner": asking the name of the person they are facing/talking to.
        - "other": asking the name of a different third person.
        - "self_intro": introducing themselves (with or without stating a name).
        - "none": none of these.

        Output ONLY one JSON object:
        {"asks_name":"none, partner, other, or self_intro","player_name":"explicit name stated by player, or empty"}
        The form:
        """
    }

    static func parseNameAction(_ raw: String) -> NameAction {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return NameAction() }
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        let askRaw = ((m["asks_name"] as? String) ?? "").trimmingCharacters(in: trim).lowercased()
        var kind: NameAction.Kind
        switch askRaw {
        case "partner", "you": kind = .partner
        case "other", "someone": kind = .other
        case "self_intro", "self", "introduce", "intro": kind = .selfIntro
        default: kind = .none
        }
        var pName = ((m["player_name"] as? String) ?? "").trimmingCharacters(in: trim)
        if pName.count < 2 || pName.count > 40
            || ["none", "nobody", "empty", "n/a", "unknown", "you", "player"].contains(pName.lowercased())
            || StoryEngine.echoesPrompt(pName) {
            pName = ""
        } else if kind == .none {
            kind = .selfIntro
        }
        return NameAction(kind: kind, playerName: pName)
    }

    // MARK: - Specialist 4: AI Time / Weather Resolver (only when extras contains .timeWeather)

    static func timeWeatherPrompt(input: String) -> String {
        """
        Did the player explicitly skip story time or change the weather?
        PLAYER: \(Fovea.clip(input, 260))

        Output ONLY one JSON object:
        {"skips_hours":0,"weather":"new weather words or empty"}
        The form:
        """
    }

    static func parseTimeWeather(_ raw: String) -> TimeWeatherAction {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return TimeWeatherAction() }
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        var hours = 0
        if let n = m["skips_hours"] as? Int { hours = max(0, min(72, n)) }
        else if let n = m["skips_hours"] as? Double { hours = max(0, min(72, Int(n.rounded()))) }
        else if let s = m["skips_hours"] as? String, let n = Int(s.filter(\.isNumber)) { hours = max(0, min(72, n)) }
        let wRaw = ((m["weather"] as? String) ?? "").trimmingCharacters(in: trim)
        let weather = (wRaw.count > 3 && !StoryEngine.echoesPrompt(wRaw)
                       && !["none", "empty", "no change", "same", "unchanged", "n/a"].contains(wRaw.lowercased())) ? wRaw : ""
        return TimeWeatherAction(skipsHours: hours, weather: weather)
    }
}
