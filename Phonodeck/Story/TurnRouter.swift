import Foundation

/// Unified, lean AI-first Turn Router and gated 25-token specialists.
///
/// Runs ONE tiny, focused 5-field JSON pass (`move`, `to`, `about`, `inquiry`, `extra`)
/// on every turn (~28 output tokens, ~2.5–3s on-device) with `move` FIRST so a 4B model
/// never collapses locomotion/approaches into the default partner.
///
/// Specialists (`planRoomArrangement`, `decideSceneTransition`, `Inquiry`, `ItemAction`,
/// `CastEvent`, `NameEvent`, `TimeWeather`) run ONLY when explicitly requested by the router
/// (0 ms on all other turns).
@MainActor
enum TurnRouter {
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
    }

    struct CastAction: Equatable {
        enum Kind: String, Equatable {
            case none = "none"
            case arrival = "arrival"
            case departure = "departure"
            case returning = "return"
        }

        var kind: Kind = .none
        var who: String = ""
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

    // MARK: - Step 1: Lean 5-Field Turn Router

    static func routePrompt(in a: Adventure, input: String, lastReply: String) -> String {
        let place = a.location.isEmpty ? "(unnamed place)" : a.location
        let youLine: String = {
            if let r = a.room, let me = r.player { return Fovea.youAt(r, me) }
            return a.spot.isEmpty ? "here" : a.spot
        }()

        func labelFor(_ name: String) -> String {
            let role = a.cast.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.role ?? ""
            return role.isEmpty ? name : "\(name) (\(Continuity.roleLabel(role)))"
        }

        let engagedNames = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
        let talkingWith = engagedNames.isEmpty ? "nobody" : engagedNames.map(labelFor).joined(separator: "; ")

        let inRoomLines: [String] = a.whereabouts.filter { $0.here != false }.map { w in
            let spot = Fovea.gridSpot(a, w.name) ?? w.at
            return "- \(labelFor(w.name))" + (spot.isEmpty ? "" : ": \(Fovea.clip(spot, 50))")
        }
        let elsewhereNames = a.whereabouts.filter { $0.here == false }.map { labelFor($0.name) }

        var prompt = """
        Route this player turn into 5 compact JSON fields.

        PLACE: \(place)
        YOU NOW: \(youLine)
        WAS TALKING WITH: \(talkingWith)
        PEOPLE HERE:
        \(inRoomLines.isEmpty ? "- (nobody)" : inRoomLines.joined(separator: "\n"))
        """
        if !elsewhereNames.isEmpty {
            prompt += "\nELSEWHERE: " + elsewhereNames.joined(separator: "; ")
        }
        if !a.carrying.isEmpty {
            prompt += "\nHOLDING: " + a.carrying.prefix(5).joined(separator: ", ")
        }
        if !lastReply.isEmpty {
            prompt += "\nBEFORE THIS: \(Fovea.clip(lastReply, 140))"
        }
        prompt += "\nPLAYER: \(Fovea.clip(input, 280))\n\n"
        prompt += """
        FIELDS (decide in this exact order):
        1. move:
           - "in_room": player stands up, sits down, walks/goes/approaches/crosses to someone or a seat/table/bar/window inside \(place) (e.g. "I stand up and approach the regular", "I walk up to the bartender").
           - "leave_room": player physically exits \(place) to go outside or to another building/room.
           - "stay": only talking, nodding, sipping, biting, or gesturing in place.
        2. to: exact name from PEOPLE HERE whom the player is approaching, turning to, introducing themselves to, or speaking to right now (or "both" if addressing multiple people, or "nobody"). If they approach/turn to someone by role ("the regular", "the bartender"), put THAT person's exact name here!
        3. about: exact name ONLY if the player stays talking to "to" and asks them ABOUT a different third person ("what is that lady over there wearing?"); otherwise "none".
        4. inquiry: "yes" ONLY if asking a question about someone's clothes/looks/life/ties, what is in this room, an object, weather, what you have, or earlier dialogue; "no" for actions, introductions, drink orders, or ordinary chat.
        5. extra: [] usually, or up to 2 tags from ["item", "cast_event", "name", "time_weather"]:
           - "item": picking up, putting down, handing over, asking back, or pulling out/using an object (NOT idioms like "take a sip/seat/walk" or refusing).
           - "cast_event": player narrates a NEW person arriving or an existing NPC leaving/returning without the player.
           - "name": asking someone's name OR introducing yourself ("introduce myself", "my name is...").
           - "time_weather": player explicitly skips hours/days or changes the weather.

        Output ONLY one JSON object:
        {"move":"stay, in_room, or leave_room","to":"exact name, both, or nobody","about":"exact name or none","inquiry":"yes or no","extra":[]}
        The form:
        """
        return prompt
    }

    static func parseDecision(_ raw: String, in a: Adventure) -> Decision? {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return nil }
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

        var d = Decision()

        // 1. Move enum (flexible parsing for MLX).
        let moveRaw = str("move", "movement", "going").lowercased()
        if moveRaw.contains("leave") || moveRaw.contains("exit") || moveRaw == "new_room" || moveRaw == "outside" {
            d.move = .leaveRoom
        } else if moveRaw.contains("in_room") || moveRaw.contains("in room") || moveRaw.contains("walk")
                    || moveRaw.contains("approach") || moveRaw.contains("sit") || moveRaw.contains("stand") {
            d.move = .inRoom
        } else {
            d.move = .stay
        }

        // 2. Target ("to" / "both" / "everyone") validated against actual cast.
        let toRaw = str("to", "target", "speaking_to")
        let toLow = toRaw.lowercased()
        if ["both", "everyone", "everybody", "all"].contains(toLow) {
            let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }.map(\.name)
            let others = a.whereabouts.filter { $0.here != false && !engaged.contains($0.name) }.map(\.name)
            let ordered = engaged + others
            if let first = ordered.first { d.to = first }
            if ordered.count >= 2 { d.alsoTo = ordered[1] }
        } else if let resolved = resolvePerson(toRaw, in: a, includeElsewhere: false) {
            d.to = resolved
        } else if !["nobody", "none", "no one"].contains(toLow) {
            let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }
            if engaged.count == 1 { d.to = engaged[0].name }
        }

        // 3. About (different third person).
        let aboutRaw = str("about", "asking_about")
        if let resolvedAbout = resolvePerson(aboutRaw, in: a, includeElsewhere: true),
           resolvedAbout.caseInsensitiveCompare(d.to) != .orderedSame {
            d.about = resolvedAbout
        }

        // 4. Inquiry flag.
        let inqRaw = str("inquiry", "asks", "question").lowercased()
        d.inquiry = inqRaw == "yes" || inqRaw == "true" || (m["inquiry"] as? Bool == true)

        // 5. Extra specialist tags (array or comma-separated string).
        var rawTags: [String] = []
        if let arr = m["extra"] as? [Any] ?? m["extras"] as? [Any] {
            rawTags = arr.compactMap { $0 as? String }
        } else {
            let s = str("extra", "extras")
            if !s.isEmpty { rawTags = s.components(separatedBy: CharacterSet(charactersIn: ",;| ")) }
        }
        for t in rawTags {
            let low = t.trimmingCharacters(in: trim).lowercased()
            switch low {
            case "item", "items", "object", "take", "hand_over", "put_down": d.extras.insert(.item)
            case "cast_event", "cast", "arrival", "departure", "return": d.extras.insert(.castEvent)
            case "name", "names", "intro", "introduce", "self_intro": d.extras.insert(.name)
            case "time_weather", "time", "weather", "skip": d.extras.insert(.timeWeather)
            default: break
            }
        }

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
        - "hand_over": gives, hands, pays, or passes something from YOU HOLD to someone in PEOPLE HERE.
        - "ask_back": asks to get back an object handed over earlier.
        - "need_check": pulls out, unlocks, lights, or uses a tool/item from pockets/bag they might not have.
        - "none": refuses ("I can't take it"), idiom ("take a seat/sip/walk/her hand"), or a person.

        Output ONLY one JSON object:
        {"action":"none, take, put_down, hand_over, ask_back, or need_check","item":"object name or empty","recipient":"exact person name or empty"}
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
        return ItemAction(kind: kind, item: item, recipient: recipient)
    }

    // MARK: - Specialist 2: AI Cast Event Resolver (only when extras contains .castEvent)

    static func castPrompt(in a: Adventure, input: String) -> String {
        let here = a.whereabouts.filter { $0.here != false }.map(\.name)
        let elsewhere = a.whereabouts.filter { $0.here == false }.map(\.name)
        return """
        Does the player narrate another person arriving, leaving, or returning without the player?
        HERE: \(here.isEmpty ? "(none)" : here.joined(separator: "; "))
        ELSEWHERE: \(elsewhere.isEmpty ? "(none)" : elsewhere.joined(separator: "; "))
        PLAYER: \(Fovea.clip(input, 260))

        Output ONLY one JSON object:
        {"event":"none, arrival, departure, or return","who":"exact name if departure/return, or 2-4 words copied from PLAYER if arrival, else empty"}
        The form:
        """
    }

    static func parseCastAction(_ raw: String, in a: Adventure) -> CastAction {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        guard !obj.isEmpty else { return CastAction() }
        let m = JSONExtract.plainKeys(obj)
        let trim = CharacterSet(charactersIn: " .,\n\"'")
        let ev = ((m["event"] as? String) ?? "").trimmingCharacters(in: trim).lowercased()
        let whoRaw = ((m["who"] as? String) ?? "").trimmingCharacters(in: trim)
        switch ev {
        case "arrival", "arrive", "newcomer", "enters":
            return CastAction(kind: .arrival, who: StoryEngine.echoesPrompt(whoRaw) ? "" : whoRaw)
        case "departure", "depart", "leave", "leaves":
            if let who = resolvePerson(whoRaw, in: a, includeElsewhere: false) {
                return CastAction(kind: .departure, who: who)
            }
        case "return", "returns", "returning", "comes_back":
            if let who = resolvePerson(whoRaw, in: a, includeElsewhere: true),
               a.whereabouts.contains(where: { $0.here == false && $0.name.caseInsensitiveCompare(who) == .orderedSame }) {
                return CastAction(kind: .returning, who: who)
            }
        default: break
        }
        return CastAction()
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
