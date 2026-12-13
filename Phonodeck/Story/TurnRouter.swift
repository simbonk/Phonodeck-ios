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
/// - `auto` (Recommended): Uses focused step-by-step questions (`Did you move?`, `Who?`, `Special?`)
///   on both MLX and GGUF for maximum movement and targeting accuracy (GGUF also enforces GBNF grammar per step).
/// - `individual`: Always use focused single-purpose questions (`Did you move?`, `Who?`, `Special?`).
/// - `combined`: Always use the 1-call Unified Director (faster, less accurate on some models).
enum TurnRoutingMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case individual = "individual"
    case combined = "combined"

    static let storageKey = "turnRoutingModeV3"

    var id: Self { self }

    var title: String {
        switch self {
        case .auto: "Automatic (Recommended)"
        case .individual: "Step-by-step (Most accurate)"
        case .combined: "Single pass (Faster)"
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
        case .individual, .auto: return false
        case .combined: return true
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
        /// Away cast member addressed remotely over comms/radio (never hijacked back to local partner).
        var commsTo: String = ""
        var inquiry: Bool = false
        var extras: Set<Extra> = []
    }

    struct PlausibilityResult: Equatable {
        enum Verdict: String, Equatable {
            case plausible
            case contradicts
        }
        var verdict: Verdict = .plausible
        var pushback: String = ""
        var fetchItem: String = ""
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

        let hasWhereabouts = !a.whereabouts.isEmpty
        let hereNames = Set(a.whereabouts.filter { $0.here != false }.map { $0.name.lowercased() })
        let pool: [LoreEntry] = a.cast.filter { c in
            !c.isPlayer && (c.omnipresent || includeElsewhere || !hasWhereabouts || hereNames.contains(c.name.lowercased()))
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
        // 3. Exact first name or surname (rejecting cross-character mashups like "Nadia Reyes" -> "Tala Reyes").
        let bare = beforeParen.lowercased()
            .replacingOccurrences(of: #"^(?:the|a|an|mr\.?|mrs\.?|ms\.?|miss)\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bareTokens = bare.split(separator: " ").map(String.init)
        let nonPlayerAll = a.cast.filter { !$0.isPlayer }
        func isMashup(_ candidate: LoreEntry) -> Bool {
            guard bareTokens.count >= 2 else { return false }
            let lead = bareTokens[0]
            let candFirst = Cards.first(candidate.name).lowercased()
            guard lead.count >= 3, lead != candFirst else { return false }
            return nonPlayerAll.contains { other in
                other.name.caseInsensitiveCompare(candidate.name) != .orderedSame
                    && Cards.first(other.name).lowercased() == lead
            }
        }
        if bare.count >= 2 {
            let firstMatches = pool.filter { Cards.first($0.name).lowercased() == bare }
            if firstMatches.count == 1 { return firstMatches[0].name }
            let lastMatches = pool.filter {
                let parts = $0.name.split(separator: " ")
                return parts.count >= 2 && parts.last?.lowercased() == bare && !isMashup($0)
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
        // 5. Substring of full name (unique match, excluding cross-character mashups)
        if bare.count >= 3 {
            let subMatches = pool.filter { $0.name.lowercased().contains(bare) && !isMashup($0) }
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

    /// Most recently visited room other than the current location (for relative returns like "head back inside").
    private static func previousPlace(in a: Adventure) -> String {
        let cur = a.location.trimmingCharacters(in: .whitespacesAndNewlines)
        for f in a.frames.reversed() {
            let p = f.place.trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.isEmpty, p.caseInsensitiveCompare(cur) != .orderedSame { return p }
        }
        for r in a.rooms {
            let p = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.isEmpty, p.caseInsensitiveCompare(cur) != .orderedSame { return p }
        }
        return ""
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

    /// Context-aware guard for the 0 ms fast-stay shortcut: never short-circuit an affirmative
    /// reply ("Yes", "Okay", "Sure", "Ready", "Right") when the previous NPC line just asked a
    /// spoken question (e.g. "Are you ready to go down there with me?") OR a present NPC already
    /// has an active room `heading` — let the context-aware AI move router decide!
    static func canFastStay(input: String, parts: (did: String, said: String)?, lastReply: String, in a: Adventure) -> Bool {
        guard isTrivialStaySpeech(input: input, parts: parts) else { return false }
        let split = splitTurn(input: input, parts: parts)
        let clean = split.said.lowercased()
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let affirmatives: Set<String> = [
            "yes", "yeah", "yep", "yup", "okay", "ok", "sure",
            "ready", "do it", "go ahead", "agreed", "confirmed", "proceed", "aye", "right"
        ]
        if affirmatives.contains(clean) {
            let hadSpokenQuestion = VoiceCast.extractQuotes(lastReply).contains { $0.contains("?") }
            let hasActiveHeading = a.whereabouts.contains { $0.here != false && !$0.heading.isEmpty }
            if hadSpokenQuestion || hasActiveHeading {
                return false
            }
        }
        return true
    }

    // MARK: - Individual Question 1: Dedicated Movement Check (~8 output tokens)

    static func movePrompt(in a: Adventure, input: String, parts: (did: String, said: String)?, lastReply: String = "") -> String {
        let place = a.location.isEmpty ? "(unnamed place)" : a.location
        let youLine: String = {
            if let r = a.room, let me = r.player { return Fovea.youAt(r, me, frame: a.spatialFrame) }
            return a.spot.isEmpty ? "here" : a.spot
        }()
        let peopleHere = a.whereabouts.filter { $0.here != false }.map { labelFor($0.name, in: a) }
        let headings = a.whereabouts.filter { $0.here != false && !$0.heading.isEmpty }
            .map { "\($0.name) → \($0.heading)" }
        let prevPlace = previousPlace(in: a)
        let exits = exitsLine(in: a)
        let elsewhere = elsewhereLine(in: a)
        let split = splitTurn(input: input, parts: parts)
        let actionLine = split.did.isEmpty ? "(none)" : Fovea.clip(split.did, 200)
        let saidLine = split.said.isEmpty ? "(nothing)" : "\"\(Fovea.clip(split.said, 200))\""
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentTail = recent.isEmpty ? "" : Fovea.clip(String(recent.suffix(220)), 220)

        var prompt = """
        Decide ONLY whether the player stays put, moves inside \(place), or leaves \(place) for another room/outside.

        PLACE: \(place)
        YOU NOW: \(youLine)
        PEOPLE HERE: \(peopleHere.isEmpty ? "(nobody)" : peopleHere.joined(separator: "; "))
        """
        if !headings.isEmpty {
            prompt += "\nACTIVE HEADING (ready to leave for): \(headings.joined(separator: "; "))"
        }
        if !prevPlace.isEmpty {
            prompt += "\nPREVIOUS ROOM (returning / heading back inside goes here): \(prevPlace)"
        }
        if !exits.isEmpty {
            prompt += "\nKNOWN EXITS / OTHER ROOMS: \(exits) (can also leave for any unlisted room, galley, shop, or outside)"
        }
        if !elsewhere.isEmpty {
            prompt += "\nELSEWHERE (in OTHER rooms — going to see them is ALWAYS \"leave_room\"): \(elsewhere)"
        }
        if !recentTail.isEmpty {
            prompt += "\nJUST SAID BEFORE THIS: …\(recentTail)"
        }
        let commsStayNote = CastMap.hasComms(in: a)
            ? " Hailing someone on radio/comms (\"Bridge to engineering...\", \"I radio Nadia\") or giving ship/helm orders (\"Can you take us out?\", \"Take us out\", \"Engage\", \"Get us underway\") is ALWAYS \"stay\"."
            : ""
        let modeHint = split.did.isEmpty
            ? "Voice mode (no separate action box — what the player says they are doing happens now): check PLAYER SPOKE and JUST SAID BEFORE THIS. Pick \"leave_room\" whenever the player explicitly says YOU are going/heading/walking/stepping to another room or exit—solo OR with others (\"I shall head to the ready room\", \"I'm heading to engineering\", \"I'll go check the lounge\", \"All right, everyone, to the galley, let's go!\", \"Let's head to the ready room!\", \"Let's step outside\") EVEN when they begin with polite words like \"Very well, thank you\"—OR gives a direct acceptance (\"Yes\", \"Sure\", \"Let's go\", \"Lead the way\") right after JUST SAID BEFORE THIS explicitly invited you to walk/head to another room right now (e.g. \"Shall we head there now?\"). Pick \"stay\" for ordinary chat, greetings (\"I wanted to meet the crew\"), jokes (\"Open sesame?\"), thanking someone without going anywhere, polite invitations/questions waiting for an answer (\"Would you like to step outside for a little fresh air with me?\", \"Want to go to Ten Forward?\"), merely looking/glancing toward another area, vague general willingness naming NO destination room (\"OK, I'll do what we need to do next\", \"Sounds good\", \"Alright\" — casual earlier mention of a room does NOT make general agreement a departure!), sending SOMEONE ELSE without you (\"Oren, go check engineering\"), or ship/helm/tactical orders naming NO destination room (\"Can you take us out?\", \"Take us out\", \"Engage!\")."
            : "ACTION describes what YOU physically do right now! If ACTION walks, heads, goes, steps, or returns to another room, exit, outside, or an ELSEWHERE person (\"I head back to the bridge\", \"I head down to engineering\", \"I head over to see Sato\"), ALWAYS pick \"leave_room\"—EVEN when you also speak in SAID! Also pick \"leave_room\" if SAID explicitly states YOU are leaving or leads/orders leaving \(place) for a named destination room (\"I shall head to the ready room\", \"All right, everyone, to the galley, let's go!\", \"Let's head to the ready room!\"). Pick \"walk_inside\" if ACTION physically walks across \(place), moves to a chair/console/person inside \(place), sits down (\"I go to sit in my chair\", \"I sit at the bar\"), or stands up—EVEN when you also speak in SAID! Pick \"stay\" when ACTION is stationary in place (turning, nodding, looking/glancing toward another area, tapping a console, reading a padd) and SAID is chat, a polite invitation/question waiting for a reply (\"Would you like to step outside?\"), or vague agreement naming NO destination room (\"OK, I'll do what we need to do next\")."
        let turnBlock = split.did.isEmpty
            ? "PLAYER SPOKE (voice mode): \(saidLine)"
            : "ACTION: \(actionLine)\nSAID: \(saidLine)"
        prompt += """

        \(turnBlock)

        \(modeHint) Pick ONE value for "move":
        - "stay" (DEFAULT): YOU remain where you are in \(place) without walking or changing seat—talking, greeting, joking, thanking someone (without heading to another room), asking/answering questions, ship/helm or tactical commands naming NO destination room ("Can you take us out?", "Take us out", "Engage!", "Go in blind!"), polite invitations/questions waiting for a reply ("Would you like to step outside for a little fresh air with me?", "Want to grab a drink in Ten Forward?"), merely looking/glancing/peering toward another area ("I look toward the town square", "I gaze toward the wharves"), vague general agreement naming NO destination ("OK, I'll do what we need to do next", "Sounds good") when no immediate departure was just invited, sending SOMEONE ELSE without you ("Oren, go check engineering", "Report to the bridge"), turning/nodding/sipping, or stationary hand actions and operating controls right here (inserting/playing a chip, reading a padd, tapping a console).\(commsStayNote)
        - "walk_inside": YOU physically stand up, sit down ("I go to sit in my chair", "I sit down"), cross \(place), or walk over beside someone in PEOPLE HERE or a seat/console/table/bar ALREADY INSIDE \(place)—EVEN when you also speak in SAID. NEVER pick "walk_inside" if the player names a chair, desk, or station located in a DIFFERENT room (e.g. "I sit down in the captain's chair on the bridge" while currently in \(place) when \(place) is not Bridge → ALWAYS "leave_room"!).
        - "leave_room": YOU physically exit \(place) right now for another room/place—ACTION heading/going/walking/returning to another room or exit ("I head back to the bridge", "I head down to engineering", returning to \(prevPlace.isEmpty ? "another room" : prevPlace)), going to sit down or work at a chair/console located in ANOTHER room ("I sit down in the captain's chair on the bridge" while not in Bridge), going outside, going to see someone in ELSEWHERE ("I head over to see Sato"), ANY spoken departure explicitly naming a destination room—solo OR group ("I shall head to the ready room", "I'm heading to engineering", "All right, everyone, to the galley, let's go!", "Let's head to the ready room!", even with minor typos like "goto" or a polite "Very well, thank you" before it), OR a direct acceptance ("Yes", "Let's go", "Lead the way") ONLY right after JUST SAID BEFORE THIS explicitly invited you to leave \(place) right now.

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "move":
        {"why":"one short sentence","move":"stay, walk_inside, or leave_room"}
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
        if moveRaw.contains("walk_inside") || moveRaw.contains("move_inside") || moveRaw.contains("in_room")
            || moveRaw.contains("in room") || moveRaw.contains("walk") || moveRaw.contains("approach")
            || moveRaw.contains("sit") || moveRaw.contains("stand") || moveRaw == "move" || moveRaw == "yes" {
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
        let omnipresentNames = a.omnipresentCast.map { labelFor($0.name, in: a) }
        let split = splitTurn(input: input, parts: parts)
        let actionLine = split.did.isEmpty ? "(none)" : Fovea.clip(split.did, 180)
        let saidLine = split.said.isEmpty ? "(nothing)" : "\"\(Fovea.clip(split.said, 180))\""
        let recent = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let recentTail = recent.isEmpty ? "" : Fovea.clip(String(recent.suffix(180)), 180)

        var prompt = """
        Decide ONLY who the player is approaching or talking to right now, and whether they ask ABOUT a different third person.

        WAS TALKING WITH (current eye contact): \(talkingWith)
        PEOPLE HERE:
        \(inRoomLines.isEmpty ? "- (nobody)" : inRoomLines.joined(separator: "\n"))
        """
        if !omnipresentNames.isEmpty {
            prompt += "\nALWAYS AVAILABLE BY VOICE (audible in every room): " + omnipresentNames.joined(separator: "; ")
        }
        if !elsewhereNames.isEmpty {
            prompt += "\nELSEWHERE: " + elsewhereNames.joined(separator: "; ")
        }
        if !recentTail.isEmpty {
            prompt += "\nJUST SAID BEFORE THIS: …\(recentTail)"
        }
        let commsRule = (CastMap.hasComms(in: a) && !elsewhereNames.isEmpty)
            ? " If the player hails or speaks to someone in ELSEWHERE over ship/radio/intercom comms (e.g. \"Bridge to Nadia\", \"I radio Nadia\", \"Tala, report to engineering\"), put THAT person's exact name in \"to\"."
            : ""
        let omniRule = !omnipresentNames.isEmpty
            ? " If the player directly addresses a voice system in ALWAYS AVAILABLE BY VOICE (e.g. \"Computer, status report\" or \"Computer, locate Halvorsen\"), put THAT exact name in \"to\"."
            : ""
        prompt += """

        ACTION: \(actionLine)
        SAID: \(saidLine)

        RULES:
        - "to": exact name from PEOPLE HERE whom the player is approaching, turning to, sitting with, introducing themselves to, or speaking to right now (or "both" if addressing multiple people/the group, or "nobody"). RESPECT EYE CONTACT: keep WAS TALKING WITH by default whenever the player does NOT name someone else, turn to someone else, or address the whole group—switch to a different person in PEOPLE HERE ONLY if the player names/turns to them OR is clearly answering a direct question that other person just asked at the end of JUST SAID BEFORE THIS. If ACTION approaches someone by role ("the regular", "the bartender"), put THAT person's exact name in "to".\(commsRule)\(omniRule) If the player is broadcasting over an open radio/weather channel or speaking directly to an external outsider, craft, flyer, pilot, or voice NOT listed in PEOPLE HERE or ELSEWHERE (including continuing an external broadcast from JUST SAID BEFORE THIS, e.g. "Attention flyer...", "take your craft down now..."), ALWAYS set "to": "nobody" — NEVER redirect an external broadcast onto someone in PEOPLE HERE!
        - "about": exact name from PEOPLE HERE or ELSEWHERE ONLY if the player stays talking to "to" and asks them ABOUT a different named cast member (e.g. "what is that lady over there wearing?"). NEVER put the same person as "to" into "about", and NEVER map an unnamed outsider, stranger, pilot, or object onto a cast member—use "none" instead.

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set "to" and "about":
        {"why":"one short sentence","to":"exact name, both, or nobody","about":"exact name or none"}
        The form:
        """
        return prompt
    }

    /// True when the player's own words explicitly reference a communicator, intercom, radio,
    /// or callsign hail (e.g. "Bridge to Nadia", "I radio Nadia", "Presses communicator", "over the intercom").
    static func hasCommsCue(_ input: String) -> Bool {
        let pattern = #"(?i)\b(comm(s|unicator|link)?|intercom|radio|hail(ing)?|speaker|channel|transceiver|walkie|phone|key\s+comms|bridge\s+to|engineering\s+to|sensor\s+bay\s+to|sickbay\s+to|captain\s+to|flight\s+to|mocr\s+to)\b"#
        return input.range(of: pattern, options: .regularExpression) != nil
    }

    /// True when the player's physical action (`did`) expresses walking/heading/going somewhere
    /// (e.g. "I head over to see Sato.", "I walk north to Engineering Deck.").
    static func hasPlayerLocomotionAction(input: String, parts: (did: String, said: String)?) -> Bool {
        let split = splitTurn(input: input, parts: parts)
        guard !split.did.isEmpty else { return false }
        let pat = #"(?i)\b(i(?:'m|\s+am)?\s+(?:walk|walking|go|going|head|heading|step|stepping|run|running|stride|striding|hurry|hurrying|climb|climbing|duck|ducking|leav|leaving|return|returning|mov|moving)\b|head\s+over\b|go\s+(?:over\s+)?to\b|walk\s+(?:over\s+)?to\b)"#
        return split.did.range(of: pat, options: .regularExpression) != nil
    }

    /// Detects direct player-initiated comms hailing a locally radioable away teammate
    /// (e.g. "Bridge to Nadia", "I radio Nadia", "Bridge to Engineering: status?", or
    /// "Tala, report to engineering.") while enforcing `CastMap.canRadio` so enemies,
    /// uncontacted outsiders, or people on other ships are never silently connected.
    static func detectDirectCommsTarget(input: String, in a: Adventure) -> String? {
        guard CastMap.hasComms(in: a) else { return nil }
        let explicitCue = hasCommsCue(input)
        let radioable = CastMap.radioablePeople(in: a)
        guard !radioable.isEmpty else { return nil }
        let present = a.whereabouts.filter { $0.here != false }

        // Never mistake walking to another room for a comms hail.
        let walkToOther = #"(?i)\b(i\s+(go|head|walk|step|run|stride|hurry|climb|duck|leave|return)\s+(to|over\s+to|down\s+to|up\s+to|into|back))\b"#
        if !explicitCue && input.range(of: walkToOther, options: .regularExpression) != nil {
            return nil
        }

        // 1. Explicit comms cue ("I radio Nadia", "Bridge to Engineering: Nadia...", "Bridge to Sensor Bay").
        if explicitCue {
            let awayHits = radioable.compactMap { w -> String? in
                guard let c = Cards.card(for: w, in: a) else { return nil }
                return Cards.mentions(c, in: input) ? c.name : nil
            }
            if awayHits.count == 1 {
                // Only treat as comms if the player isn't telling a PRESENT person to hail/go see them.
                let presentHits = present.compactMap { w -> String? in
                    guard let c = Cards.card(for: w, in: a) else { return nil }
                    return Cards.mentions(c, in: input) ? c.name : nil
                }
                if presentHits.isEmpty { return awayHits[0] }
                // Even if a present person is mentioned later, explicit "radio/to <AwayName>" wins.
                let firstAway = Cards.first(awayHits[0])
                let lastAway = awayHits[0].split(separator: " ").last.map(String.init) ?? ""
                let hailPat = "(?i)\\b(to|radio|hail|call)\\s+(commander|chief|engineer|doctor|dr\\.?|helmsman|captain|officer|eecom|capcom|fido)?\\s*("
                    + NSRegularExpression.escapedPattern(for: firstAway)
                    + (lastAway.count >= 3 ? "|" + NSRegularExpression.escapedPattern(for: lastAway) : "")
                    + ")\\b"
                if input.range(of: hailPat, options: .regularExpression) != nil {
                    return awayHits[0]
                }
            }
            // 1b. Room callsign ("Bridge to Engineering, status?", "Bridge to Sensor Bay, what do you see?"):
            //     if the hail names a station room with exactly one radioable teammate inside, connect them!
            if awayHits.isEmpty {
                let low = input.lowercased()
                let roomMatches = radioable.filter { w in
                    guard let rn = w.place?.roomName ?? w.leftAt, !rn.isEmpty else { return false }
                    let short = rn.lowercased()
                        .replacingOccurrences(of: #"^(?:the)\s+"#, with: "", options: .regularExpression)
                    let stem = short.replacingOccurrences(of: #"\s+(?:deck|bay|room|loft|trench|station)$"#, with: "", options: .regularExpression)
                    let targetWords = [short, stem].filter { $0.count >= 4 }
                    return targetWords.contains { tw in
                        let pat = #"(?i)\b(?:to|radio|hail|call)\s+(?:the\s+)?"# + NSRegularExpression.escapedPattern(for: tw) + #"\b"#
                        return low.range(of: pat, options: .regularExpression) != nil
                    }
                }
                if roomMatches.count == 1 {
                    return Cards.card(for: roomMatches[0], in: a)?.name ?? roomMatches[0].name
                }
            }
        }

        // 2. Spoken vocative directly addressing a radioable away teammate at the start of speech
        //    (e.g. `"Tala, report to engineering."` or `"Nadia, can you hear me?"`) when no present
        //    person is addressed by that vocative.
        let split = splitTurn(input: input, parts: nil)
        let speech = split.said.trimmingCharacters(in: .whitespacesAndNewlines)
        if !speech.isEmpty {
            let openingChunk = String(speech.prefix(48))
            if let vocMatch = openingChunk.range(of: #"^(?:[A-Za-z][A-Za-z .'-]{1,28}?)(?=[,:\.\?!])"#, options: .regularExpression) {
                let voc = String(openingChunk[vocMatch]).trimmingCharacters(in: .whitespacesAndNewlines)
                if resolvePerson(voc, in: a, includeElsewhere: false) == nil,
                   let awayMatch = resolvePerson(voc, in: a, includeElsewhere: true),
                   radioable.contains(where: { $0.name.caseInsensitiveCompare(awayMatch) == .orderedSame }) {
                    return awayMatch
                }
            }
        }
        return nil
    }

    /// 0 ms safety check for pure outgoing radio/comms calls ("I radio Nadia...", "Bridge to
    /// engineering: Nadia you have my permission to continue.") with no physical departure action:
    /// prevents `Did you move?` from mistaking a radio call for physically leaving the room.
    static func isPureCommsCall(input: String, parts: (did: String, said: String)?, in a: Adventure) -> String? {
        guard hasCommsCue(input),
              let target = detectDirectCommsTarget(input: input, in: a) else { return nil }
        let split = splitTurn(input: input, parts: parts)
        let playerLocomotion = #"(?i)\b(i(?:'m|\s+am)?\s+(?:walk|walking|go|going|head|heading|step|stepping|run|running|stride|striding|hurry|hurrying|climb|climbing|duck|ducking|leav|leaving|return|returning|mov|moving)\b|let'?s\s+(?:go|head|walk|step|leave)\b|everyone\b.*\bto\s+the\b|all\s+of\s+us\s+(?:go|head|step|leave)\b|take\s+the\s+lift\b|on\s+my\s+way\s+to\b)"#
        if split.did.range(of: playerLocomotion, options: .regularExpression) != nil
            || split.said.range(of: playerLocomotion, options: .regularExpression) != nil {
            return nil
        }
        return target
    }

    static func parseWho(_ raw: String, in a: Adventure, input: String = "") -> (to: String, alsoTo: String, about: String, commsTo: String) {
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
        var commsTo = ""
        let toRaw = str("to", "target", "speaking_to")
        let toLow = toRaw.lowercased()
        let isPhysicalWalkWithoutComms = !input.isEmpty && !hasCommsCue(input) && hasPlayerLocomotionAction(input: input, parts: nil)
        if ["both", "everyone", "everybody", "all"].contains(toLow) {
            let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
            let others = a.whereabouts.filter { $0.here != false && !engaged.contains($0.name) }.map(\.name)
            let ordered = engaged + others
            if let first = ordered.first { to = first }
            if ordered.count >= 2 { alsoTo = ordered[1] }
        } else if let resolved = resolvePerson(toRaw, in: a, includeElsewhere: false) {
            to = resolved
        } else if toLow.isEmpty {
            let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }
            if engaged.count == 1 { to = engaged[0].name }
        } else if !["nobody", "none", "no one"].contains(toLow) {
            if !isPhysicalWalkWithoutComms,
               let awayResolved = resolvePerson(toRaw, in: a, includeElsewhere: true),
               let awayW = a.whereabouts.first(where: { $0.here == false && $0.name.caseInsensitiveCompare(awayResolved) == .orderedSame }),
               CastMap.canRadio(awayW, in: a) {
                let awayCard = Cards.card(for: awayW, in: a)
                let namedInInput = input.isEmpty
                    || hasCommsCue(input)
                    || (awayCard.map { Cards.mentions($0, in: input) } ?? input.localizedCaseInsensitiveContains(Cards.first(awayResolved)))
                    || (!(awayW.leftAt ?? "").isEmpty && input.localizedCaseInsensitiveContains(awayW.leftAt!))
                if namedInInput {
                    commsTo = awayResolved
                }
            }
            // Note: If `toRaw` named an external outsider/craft/pilot not in cast (e.g. "glider pilot",
            // "the flyer"), intentionally leave `to = ""` instead of hijacking onto a local NPC!
        }

        // If the player explicitly hailed an away teammate over comms ("Bridge to Nadia", "I radio Nadia"),
        // honor that even if the small model filled "to" with whoever was in the room.
        if commsTo.isEmpty, !input.isEmpty, let directComms = detectDirectCommsTarget(input: input, in: a) {
            commsTo = directComms
            to = ""
            alsoTo = ""
        }

        var about = ""
        let aboutRaw = str("about", "asking_about")
        if let resolvedAbout = resolvePerson(aboutRaw, in: a, includeElsewhere: true),
           resolvedAbout.caseInsensitiveCompare(to) != .orderedSame,
           resolvedAbout.caseInsensitiveCompare(commsTo) != .orderedSame {
            about = resolvedAbout
        }

        return (to, alsoTo, about, commsTo)
    }

    // MARK: - Individual Question 3: Dedicated Inquiry & Specialist Flags (think-first)

    static func flagsPrompt(in a: Adventure, input: String, parts: (did: String, said: String)?, lastReply: String = "") -> String {
        let split = splitTurn(input: input, parts: parts)
        let actionLine = split.did.isEmpty ? "(none)" : Fovea.clip(split.did, 180)
        let saidLine = split.said.isEmpty ? "(nothing)" : "\"\(Fovea.clip(split.said, 180))\""
        let missionInq = a.caseBoard != nil ? ", mission status/options/clues/what to do next (e.g. \"what do I do next?\", \"what should I do now?\")" : ""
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

        1. inquiry: "yes" ONLY if the player asks a question about someone's whereabouts/location/clothes/looks/life/ties (including commands to locate or find a person, e.g. "locate Commander Reyes", "where is Tala?"), what is in this room, an object, weather, what they carry, earlier dialogue\(missionInq), OR explicitly looks around/searches/examines a room or object for clues or details; "no" for walking, ordinary commands/orders, greetings, introductions, name exchanges, drink orders, or ordinary chat.
        2. extra: [] usually, or up to 2 tags from ["item", "cast_event", "name", "time_weather"]:
           - "item": physically picking up, putting down, handing over, asking back, or pulling out a tangible object (NOT verbal/tactical commands like "green light", "masked pull", or "engage", and NOT posture/idioms like "sit/set down in a chair", "take a sip/seat/walk", or refusing).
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
            if let r = a.room, let me = r.player { return Fovea.youAt(r, me, frame: a.spatialFrame) }
            return a.spot.isEmpty ? "here" : a.spot
        }()
        let engagedNames = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
        let talkingWith = engagedNames.isEmpty ? "nobody" : engagedNames.map { labelFor($0, in: a) }.joined(separator: "; ")
        let inRoomLines: [String] = a.whereabouts.filter { $0.here != false }.map { w in
            let spot = Fovea.gridSpot(a, w.name) ?? w.at
            return "- \(labelFor(w.name, in: a))" + (spot.isEmpty ? "" : ": \(Fovea.clip(spot, 50))")
        }
        let prevPlace = previousPlace(in: a)
        let elsewhere = elsewhereLine(in: a)
        let exits = exitsLine(in: a)
        let headings: [String] = a.whereabouts.compactMap { w in
            guard w.here != false, !w.heading.isEmpty else { return nil }
            let nm = Cards.card(for: w, in: a)?.name ?? w.name
            return "\(nm) is ready to head to \(w.heading)"
        }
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
        if !prevPlace.isEmpty { prompt += "\nPREVIOUS ROOM (returning / heading back inside goes here): \(prevPlace)" }
        if !exits.isEmpty { prompt += "\nKNOWN EXITS / OTHER ROOMS: " + exits + " (can also leave for any unlisted room, galley, shop, or outside)" }
        if !elsewhere.isEmpty { prompt += "\nELSEWHERE (in OTHER rooms — going to see them is ALWAYS \"leave_room\"): " + elsewhere }
        if !headings.isEmpty { prompt += "\nACTIVE HEADING: " + headings.joined(separator: "; ") }
        if !a.carrying.isEmpty { prompt += "\nHOLDING: " + a.carrying.prefix(5).joined(separator: ", ") }
        if !recentTail.isEmpty { prompt += "\nJUST SAID BEFORE THIS: …\(recentTail)" }
        prompt += "\nACTION: \(actionLine)\nSAID: \(saidLine)\n\n"
        let missionHint = a.caseBoard != nil
            ? ", or asking about mission options/status/reports/what to do next"
            : ""
        let commsHint = (CastMap.hasComms(in: a) && !elsewhere.isEmpty)
            ? " Or if hailing someone in ELSEWHERE over ship/radio comms (e.g. \"Bridge to Nadia\"), put their exact name in \"to\"."
            : ""
        prompt += """
        FIELDS (check ACTION first, think briefly in "why", then decide in this exact order — if ACTION says you are walking/heading to another room or exit, ALWAYS pick "leave_room", NEVER "stay"!):
        1. move:
           - "leave_room": YOU physically leave \(place)—including heading/going back inside or back to where you started (\(prevPlace.isEmpty ? "a previous room" : prevPlace)), going outside, stepping through a door/lift, heading to ANY other listed or unlisted room/deck/galley/shop/street (even if also ordering a drink or sitting down there), going to see someone in ELSEWHERE, spoken departures ("I'm off to the ready room", "I'll head to engineering", "Let's go to the bridge", "Everyone to the galley", even with minor voice typos like "goto"), OR answering affirmatively ("Yes", "I'm ready", "Let's go", "Lead the way") when JUST SAID BEFORE THIS explicitly invited YOU to go to another room right now (e.g. "Are you ready to head down there with me?").
           - "in_room": YOU physically stand up, sit down, walk across \(place), or approach a person in PEOPLE HERE or a seat/table/bar ALREADY INSIDE \(place) without leaving \(place).
           - "stay": NO physical walk or posture change by YOU—only talking/orders ("Engage", "Yes" when NOT accepting a move invitation), asking where to go, polite invitations without leaving yet, sending others without you, looking at a screen/readout/object right here, nodding/sipping, or operating controls right in front of you.
        2. to: exact name from PEOPLE HERE whom the player is approaching, turning to, sitting with, or speaking to right now (or "both", or "nobody"). Keep WAS TALKING WITH if they are simply replying.\(commsHint)
        3. about: exact name ONLY if asking "to" ABOUT a different third person; otherwise "none".
        4. inquiry: "yes" ONLY if asking about someone's clothes/looks/life/ties, what is in this room, an object, weather, what you hold, earlier dialogue\(missionHint), OR inspecting/searching for clues; "no" for walking, greetings, bare orders ("Engage", "Yes"), or ordinary chat.
        5. extra: [] usually, or up to 2 tags from ["item", "cast_event", "name", "time_weather"] ("item" ONLY for physically picking up, setting down, or handing over a concrete portable object — NOT verbal commands or consoles).

        Output ONLY one JSON object:
        {"why":"one short sentence","move":"leave_room, in_room, or stay","to":"exact name, both, or nobody","about":"exact name or none","inquiry":"yes or no","extra":[]}
        The form:
        """
        return prompt
    }

    static func parseDecision(_ raw: String, in a: Adventure, input: String = "") -> Decision? {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return nil }
        var d = Decision()
        d.move = parseMove(raw)
        let who = parseWho(raw, in: a, input: input)
        d.to = who.to
        d.alsoTo = who.alsoTo
        d.about = who.about
        d.commsTo = who.commsTo
        // Hard spatial invariant: physically moving toward someone stationed in ANOTHER room—
        // or addressing an elsewhere person while alone in a non-comms world—means leaving this room.
        // Hailing over comms while staying put keeps `move == .stay` and `commsTo` populated.
        let aloneHere = !a.whereabouts.contains { $0.here != false }
        if d.move == .inRoom, elsewherePerson(in: raw, adventure: a) != nil {
            d.move = .leaveRoom
            d.commsTo = ""
        } else if aloneHere, d.commsTo.isEmpty, elsewherePerson(in: raw, adventure: a) != nil {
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

    // MARK: - Specialist 5: Gated Reality / Plausibility Check (0 ms on normal turns)

    /// Detects when text explicitly locates the player's action in a DIFFERENT known room
    /// (e.g. "I sit down in the captain's chair on the bridge" or "I'll head to the bridge"
    /// while currently in Observation Lounge), ignoring "from <room>" or "door to <room>".
    static func namedOtherRoom(in text: String, adventure a: Adventure) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let cur = a.location.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates: [String] = []
        for r in a.rooms.map(\.name) + a.places + a.rooms.flatMap(\.doors).map(\.leadsTo) {
            let trimmed = r.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed.caseInsensitiveCompare(cur) != .orderedSame,
                  !candidates.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            candidates.append(trimmed)
        }
        // Prefer longer/more specific names first (e.g. "Captain's Ready Room" before "Bridge").
        candidates.sort { $0.count > $1.count }
        for room in candidates {
            let stripped = room.replacingOccurrences(of: #"^(?i)the\s+"#, with: "", options: .regularExpression)
            let shortStem = stripped.replacingOccurrences(of: #"(?i)^(?:main|captain's)\s+"#, with: "", options: .regularExpression)
            let variants = Array(Set([room, stripped, shortStem].filter { $0.count >= 4 }))
            for v in variants {
                let esc = NSRegularExpression.escapedPattern(for: v)
                // Must appear after a destination/location preposition ("to/into/in/on/at/back to [the] <room>"),
                // never after "from" or "door to".
                let pat = #"(?i)(?<!\bdoor\s)(?<!\bfrom\s)\b(?:to|into|in|on|at|toward|towards)\s+(?:the\s+)?"# + esc + #"\b"#
                if cleaned.range(of: pat, options: .regularExpression) != nil {
                    return room
                }
            }
        }
        return nil
    }

    /// Fast deterministic gate: returns `true` ONLY when the player issues an errand, fetch,
    /// board, or go-to directive naming a place, entity, or item NOT already grounded in the
    /// known rooms, cast, room props, or world facts (e.g. "go to the galley and get me a bottle
    /// of water" or "go to the alien ship and retrieve the ambassador"). Ordinary turns and
    /// commands targeting known rooms/crew return `false` in 0 ms.
    static func needsPlausibilityCheck(input: String, in a: Adventure) -> Bool {
        let directiveCue = #"(?i)\b(go\s+to|goto|head\s+(to|over\s+to|down\s+to|up\s+to)|walk\s+(over\s+)?to|send\b.{0,30}\bto|fetch|retrieve|bring\s+(me|us|back)|get\s+(me|us)|grab\s+(me|us)|pick\s+up|board\s+(the|that|an?)|beam\s+(up|down|over|aboard)|transport\s+(to|aboard)|summon)\b"#
        guard input.range(of: directiveCue, options: .regularExpression) != nil else { return false }

        // If the player is simply heading/walking to a KNOWN room without fetching an external item
        // or boarding/beaming/summoning something external, never run a reality check on poetic banter
        // or idioms ("Second star to the right and straight on till morning! I'll head to the bridge.").
        let externalFetchCue = #"(?i)\b(fetch|retrieve|bring\s+(me|us|back)|get\s+(me|us)|grab\s+(me|us)|pick\s+up|board\s+(the|that|an?)|beam\s+(up|down|over|aboard)|transport\s+(to|aboard)|summon)\b"#
        if namedOtherRoom(in: input, adventure: a) != nil,
           input.range(of: externalFetchCue, options: .regularExpression) == nil {
            return false
        }

        // Build the grounded vocabulary already established in this world.
        var groundedBlob: [String] = []
        groundedBlob += a.rooms.map(\.name)
        groundedBlob += a.rooms.flatMap(\.doors).map(\.leadsTo)
        groundedBlob += a.places
        groundedBlob += a.cast.map { $0.name + " " + $0.role }
        groundedBlob += a.rooms.flatMap(\.objects).map(\.name)
        groundedBlob += a.rooms.flatMap(\.people).flatMap(\.holding)
        groundedBlob += Cards.props(a)
        groundedBlob += a.carrying
        groundedBlob += a.facts
        if let board = a.caseBoard {
            groundedBlob += board.clues.flatMap { [$0.title, $0.room, $0.sourceName] }
        }
        if let desc = Cards.placeCard(a)?.desc { groundedBlob.append(desc) }
        let groundedWords = Continuity.wordSet(groundedBlob.joined(separator: " "))

        let stopWords: Set<String> = [
            "that", "this", "with", "from", "into", "onto", "over", "down", "back", "here",
            "there", "where", "when", "what", "then", "than", "them", "they", "their", "your",
            "mine", "ours", "some", "more", "most", "much", "very", "just", "only", "also",
            "even", "still", "right", "left", "near", "next", "soon", "once", "now", "please",
            "okay", "sure", "well", "good", "fine", "quick", "quickly", "fast", "immediately",
            "goto", "head", "heading", "walk", "walking", "step", "stepping", "come", "going",
            "move", "moving", "proceed", "proceeding", "send", "sent",
            "fetch", "retrieve", "bring", "grab", "pick", "picking", "board", "beam", "transport",
            "summon", "check", "report", "status", "help", "work", "look", "looking", "find",
            "take", "taking", "give", "make", "tell", "talk", "speak", "meet", "join", "wait",
            "stay", "keep", "need", "want", "have", "will", "shall", "would", "could", "should",
            "must", "might", "gonna", "wanna", "gotta", "maybe", "perhaps", "indeed", "appreciate",
            "play", "playing", "read", "reading", "open", "opening", "close", "listen", "watch",
            "examine", "inspect", "activate", "press", "push", "pull", "turn", "hold", "carry",
            "thank", "thanks", "hello", "morning", "evening", "afternoon", "sorry", "excuse",
            "alright", "great", "wonderful", "perfect", "certainly", "course", "ready", "start",
            "begin", "continue", "finish", "done", "away", "straight", "directly", "first",
            "second", "later", "minute", "minutes", "moment", "time", "really", "actually",
            "about", "after", "before", "around", "through", "under", "above", "below",
            "inside", "outside", "presses", "says", "said", "asks", "hand", "hands", "pocket",
            "nods", "nodding", "shrug", "shrugs", "shrugging", "shoulder", "shoulders",
            "smile", "smiles", "smiling", "sigh", "sighs", "sighing", "grin", "grins", "grinning",
            "glance", "glances", "glancing", "stare", "stares", "frown", "frowns", "wave", "waves",
            "blink", "blinks", "pause", "pauses", "breath", "breathe", "eyes", "face", "arms", "legs", "feet",
            "captain", "commander", "chief", "officer", "doctor", "helmsman", "engineer",
            "someone", "anyone", "everyone", "somebody", "anybody", "nobody", "something",
            "anything", "nothing", "thing", "things", "place", "room", "deck", "door", "lift"
        ]

        // Check whether the player's directive introduces any ungrounded concrete noun/target.
        let words = Continuity.wordSet(input).filter { $0.count >= 4 && !stopWords.contains($0) }
        let novel = words.subtracting(groundedWords)
        return !novel.isEmpty
    }

    /// Concise think-first plausibility check (MLX JSON schema explicit in plain text).
    /// Distinguishes plausible everyday setting details ("the galley", "a bottle of water")
    /// from things that genuinely contradict the premise or facts ("alien ship", "ambassador").
    static func plausibilityPrompt(in a: Adventure, input: String) -> String {
        let premise = Fovea.clip(Cards.premise(a), 320)
        let facts = a.facts.prefix(10).map { "- " + Fovea.clip($0, 120) }.joined(separator: "\n")
        let rooms = a.rooms.map(\.name).joined(separator: ", ")
        let cast = a.cast.filter { !$0.isPlayer }.map(\.name).joined(separator: ", ")

        var prompt = """
        Check whether what the player just asked for is plausible in this story world or contradicts established reality.

        PREMISE: \(premise.isEmpty ? "(open setting)" : premise)
        """
        if !facts.isEmpty { prompt += "\nESTABLISHED FACTS:\n\(facts)" }
        if !rooms.isEmpty { prompt += "\nKNOWN ROOMS: \(rooms)" }
        if !cast.isEmpty { prompt += "\nCAST: \(cast)" }
        prompt += """

        PLAYER REQUEST: \(Fovea.clip(input, 240))

        RULES:
        - "plausible": ordinary everyday rooms, facilities, or portable items that naturally exist in this setting even if not drawn yet (e.g. a galley, kitchen, medbay, bathroom, bottle of water, coffee, towel, wrench), moving to ANY room in KNOWN ROOMS, any action on an existing prop or known room, and any playful banter, idioms, or literary quotes ("Second star to the right and straight on till morning", "boldly go").
        - "contradicts": ONLY physically impossible or non-existent places, people, factions, vehicles, or magic that genuinely do NOT exist in this world or contradict PREMISE / ESTABLISHED FACTS (e.g. an alien warship or ambassador when there is only a primitive glider; a helicopter in 1894; a secret person who doesn't exist). NEVER mark procedural/protocol order rules (like reading orders before taking command) or walking to a room in KNOWN ROOMS as "contradicts"!
        - If "contradicts", write ONE short plain sentence in "pushback" stating what is actually true in this world.
        - If "plausible" and the player asked someone to fetch/bring an everyday item, write the short item name in "fetch_item" (e.g. "bottle of water"); otherwise "".

        Output ONLY one JSON object — first write 1 short sentence in "why", THEN set the fields:
        {"why":"one short sentence","verdict":"plausible or contradicts","pushback":"short plain truth if contradicts, else empty","fetch_item":"short item name if fetching an everyday item, else empty"}
        The form:
        """
        return prompt
    }

    static func parsePlausibility(_ raw: String) -> PlausibilityResult {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return PlausibilityResult() }
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        let skip: Set<String> = ["none", "nothing", "empty", "n/a", "null", "short plain truth if contradicts, else empty", "short item name if fetching an everyday item, else empty"]

        let vRaw = ((m["verdict"] as? String) ?? (m["plausible"] as? String) ?? "").trimmingCharacters(in: trim).lowercased()
        let isContradict = vRaw.contains("contradict") || vRaw == "no" || vRaw == "false" || vRaw == "impossible" || vRaw == "implausible"

        var pushback = ((m["pushback"] as? String) ?? (m["reason"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " \n\"'"))
        if pushback.count < 4 || skip.contains(pushback.lowercased()) || StoryEngine.echoesPrompt(pushback) {
            pushback = ""
        }
        var fetchItem = ((m["fetch_item"] as? String) ?? (m["item"] as? String) ?? "").trimmingCharacters(in: trim)
        if fetchItem.count < 2 || fetchItem.count > 48 || skip.contains(fetchItem.lowercased()) || StoryEngine.echoesPrompt(fetchItem) {
            fetchItem = ""
        }

        if isContradict {
            return PlausibilityResult(verdict: .contradicts, pushback: pushback, fetchItem: "")
        }
        return PlausibilityResult(verdict: .plausible, pushback: "", fetchItem: fetchItem)
    }
}

