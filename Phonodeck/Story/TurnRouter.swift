import Foundation

/// Unified AI-first turn router and item-action resolver.
///
/// Replaces fragmented NLP regexes (`fastTalkRead`, `pickedUp`, `pickedUpIt`, `askedBack`,
/// `someoneLeaves`, `someoneReturns`, `describedArrival`, `addresses`, `matchPerson`,
/// `explicitTarget`, `askedAbout`, `arrivalCue`, `needs`, `Continuity.asksName`, and the
/// heavy 18-field `lookPlayer` call) with ONE compact, unbiased JSON call (~45–60 tokens)
/// that sees the room's actual cast, roles, positions, and inventory.
///
/// Downstream specialist calls (`planRoomArrangement`, `decideSceneTransition`, `Inquiry`,
/// `resolveItemAction`, `newcomer`, `canDo`) run ONLY when the router signals they are needed.
@MainActor
enum TurnRouter {
    struct Decision: Equatable {
        enum Move: String, Equatable {
            case stay = "stay"
            case inRoom = "in_room"
            case leaveRoom = "leave_room"
        }

        enum ItemIntent: String, Equatable {
            case none = "none"
            case take = "take"
            case putDown = "put_down"
            case handOver = "hand_over"
            case askBack = "ask_back"
            case needCheck = "need_check"
        }

        enum CastEvent: String, Equatable {
            case none = "none"
            case arrival = "arrival"
            case departure = "departure"
            case returning = "return"
        }

        enum NameAsk: String, Equatable {
            case none = "none"
            case partner = "partner"
            case other = "other"
            case selfIntro = "self_intro"
        }

        var to: String = ""
        var alsoTo: String = ""
        var about: String = ""
        var move: Move = .stay
        var items: ItemIntent = .none
        var inquiry: Bool = false
        var castEvent: CastEvent = .none
        var castWho: String = ""
        var asksName: NameAsk = .none
        var playerName: String = ""
        var skipsHours: Int = 0
        var weather: String = ""
    }

    struct ItemAction: Equatable {
        enum Kind: String, Equatable {
            case none = "none"
            case take = "take"
            case putDown = "put_down"
            case handOver = "hand_over"
            case askBack = "ask_back"
        }

        var kind: Kind = .none
        var item: String = ""
        var recipient: String = ""
    }

    // MARK: - Deterministic Cast Resolution (Hard Invariant)

    /// Maps an AI-returned person string (exact name, first name, surname, or role like
    /// "the bartender" / "schoolteacher") back onto a real cast entry in `a`.
    static func resolvePerson(_ raw: String, in a: Adventure, includeElsewhere: Bool = false) -> String? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .,\"'\n"))
        let low = cleaned.lowercased()
        guard !low.isEmpty,
              !["none", "nobody", "no one", "n/a", "null", "nil", "empty", "you", "me", "player", "yourself"].contains(low) else {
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
        // 2. Strip role parenthetical if the model echoed "Walter Pruitt (the bartender)"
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
        // 4. Role label or role head word ("bartender", "the friendly regular", "schoolteacher")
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

    // MARK: - Step 1: Unified Turn Router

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
        let talkingWith = engagedNames.isEmpty ? "nobody in particular" : engagedNames.map(labelFor).joined(separator: "; ")

        let inRoomLines: [String] = a.whereabouts.filter { $0.here != false }.map { w in
            let spot = Fovea.gridSpot(a, w.name) ?? w.at
            return "- \(labelFor(w.name))" + (spot.isEmpty ? "" : ": \(Fovea.clip(spot, 60))")
        }
        let elsewhereLines: [String] = a.whereabouts.filter { $0.here == false }.map { "- \(labelFor($0.name))" }
        let holdingLine = a.carrying.isEmpty ? "nothing" : a.carrying.prefix(6).joined(separator: ", ")

        var prompt = """
        You route one player turn in an interactive audio story. Read THE PLAYER JUST SAID in context and fill the compact JSON form.

        CURRENT PLACE: \(place)
        YOU ARE CURRENTLY: \(youLine)
        CURRENTLY TALKING WITH: \(talkingWith)
        PEOPLE IN THIS ROOM:
        \(inRoomLines.isEmpty ? "- (nobody else)" : inRoomLines.joined(separator: "\n"))
        """
        if !elsewhereLines.isEmpty {
            prompt += "\nPEOPLE ELSEWHERE:\n" + elsewhereLines.joined(separator: "\n")
        }
        prompt += "\nYOU HOLD: \(holdingLine)"
        if !lastReply.isEmpty {
            prompt += "\nJUST BEFORE THIS: \(Fovea.clip(lastReply, 220))"
        }
        prompt += "\nTHE PLAYER JUST SAID: \(Fovea.clip(input, 340))\n\n"
        prompt += """
        RULES:
        - to: exact name from PEOPLE IN THIS ROOM (or "nobody"). Keep CURRENTLY TALKING WITH unless the player clearly calls to, turns to, or walks up to someone else. Asking ABOUT another person ("what is that lady over there wearing?") keeps CURRENTLY TALKING WITH in "to" and puts that other person in "about".
        - also_to: a SECOND exact name ONLY if explicitly addressing multiple people ("both of you", "everyone", "you two"); otherwise "none".
        - about: exact name if asking or talking ABOUT another person without addressing them directly; otherwise "none".
        - move:
          * "stay": talking, nodding, gesturing, eating/drinking/biting in place, or merely mentioning another place without going there.
          * "in_room": standing up, sitting down, approaching/walking over to someone (by name or role like "the bartender"), or moving to a seat/table/window/bar inside \(place).
          * "leave_room": explicitly exiting/leaving \(place) to go outside, into the street, or to a different building/room.
        - items:
          * "none": ordinary talk, gestures, idioms ("take a seat", "take a sip", "take a walk", "take her hand"), or refusing an item ("I can't take it").
          * "take": picking up, accepting, or keeping a physical object ("I pick up the glass", "Okay, I'll keep it").
          * "put_down": setting down or dropping something you hold.
          * "hand_over": giving, handing, paying, or passing something you hold to someone.
          * "ask_back": asking someone to return an item you gave them earlier.
          * "need_check": pulling out, drawing, unlocking, lighting, or using a specific tool/item from your pocket or bag that you might not have.
        - inquiry: "yes" if asking a question or seeking concrete facts about someone's clothing/looks/activity/relationship/backstory, what is going on in this room, an object, outside/weather, what you have, or something said earlier; "no" for ordinary remarks/small talk/service requests.
        - cast_event: "none" usually; "arrival" if the player narrates a NEW person not in PEOPLE walking in; "departure" if the player narrates an existing person leaving without the player; "return" if the player narrates someone from PEOPLE ELSEWHERE coming back in.
        - cast_who: exact name if departure/return, or 2-4 words copied from the player's message if arrival; else "".
        - asks_name: "none" usually; "partner" if asking who they're talking to is; "other" if asking someone else's name; "self_intro" if the player introduces themselves.
        - player_name: ONLY if the player explicitly states their own name ("I'm Bob", "Call me Sam"); else "".
        - skips_hours: integer hours ONLY if the player explicitly skips time ("two hours pass", "the next morning"); else 0.
        - weather: short new weather words ONLY if the player explicitly changes the weather ("it stops raining"); else "".

        Output ONLY one JSON object:
        {"to":"exact name or nobody","also_to":"exact name or none","about":"exact name or none","move":"stay, in_room, or leave_room","items":"none, take, put_down, hand_over, ask_back, or need_check","inquiry":"yes or no","cast_event":"none, arrival, departure, or return","cast_who":"","asks_name":"none, partner, other, or self_intro","player_name":"","skips_hours":0,"weather":""}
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

        // People fields validated against actual cast (hard invariant).
        let toRaw = str("to", "target", "speaking_to")
        if let resolved = resolvePerson(toRaw, in: a, includeElsewhere: false) {
            d.to = resolved
        } else if !["nobody", "none", "no one"].contains(toRaw.lowercased()) {
            let engaged = a.whereabouts.filter { $0.here != false && $0.engaged == true }
            if engaged.count == 1 { d.to = engaged[0].name }
        }

        let alsoRaw = str("also_to", "also")
        if let resolvedAlso = resolvePerson(alsoRaw, in: a, includeElsewhere: false),
           resolvedAlso.caseInsensitiveCompare(d.to) != .orderedSame {
            d.alsoTo = resolvedAlso
        }

        let aboutRaw = str("about", "asking_about")
        if let resolvedAbout = resolvePerson(aboutRaw, in: a, includeElsewhere: true),
           resolvedAbout.caseInsensitiveCompare(d.to) != .orderedSame {
            d.about = resolvedAbout
        }

        // Move enum (flexible parsing for MLX).
        let moveRaw = str("move", "movement", "going").lowercased()
        if moveRaw.contains("leave") || moveRaw.contains("exit") || moveRaw == "new_room" || moveRaw == "outside" {
            d.move = .leaveRoom
        } else if moveRaw.contains("in_room") || moveRaw.contains("in room") || moveRaw.contains("walk")
                    || moveRaw.contains("approach") || moveRaw.contains("sit") || moveRaw.contains("stand") {
            d.move = .inRoom
        } else {
            d.move = .stay
        }

        // Item intent enum.
        let itemRaw = str("items", "item", "item_action").lowercased()
        switch itemRaw {
        case "take", "pickup", "pick_up", "grab", "keep": d.items = .take
        case "put_down", "put down", "drop", "set_down": d.items = .putDown
        case "hand_over", "hand over", "give", "pay", "pass": d.items = .handOver
        case "ask_back", "ask back", "return_item": d.items = .askBack
        case "need_check", "need check", "use", "check": d.items = .needCheck
        default: d.items = .none
        }

        // Inquiry boolean.
        let inqRaw = str("inquiry", "asks", "question").lowercased()
        d.inquiry = inqRaw == "yes" || inqRaw == "true" || (m["inquiry"] as? Bool == true)

        // Cast event enum + castWho.
        let castRaw = str("cast_event", "cast").lowercased()
        let whoRaw = str("cast_who", "who")
        switch castRaw {
        case "arrival", "arrive", "newcomer", "enters":
            d.castEvent = .arrival
            d.castWho = StoryEngine.echoesPrompt(whoRaw) ? "" : whoRaw
        case "departure", "depart", "leave", "leaves":
            if let who = resolvePerson(whoRaw, in: a, includeElsewhere: false) {
                d.castEvent = .departure
                d.castWho = who
                // Someone else leaving does not move the player.
                d.move = .stay
            }
        case "return", "returns", "returning", "comes_back":
            if let who = resolvePerson(whoRaw, in: a, includeElsewhere: true),
               a.whereabouts.contains(where: { $0.here == false && $0.name.caseInsensitiveCompare(who) == .orderedSame }) {
                d.castEvent = .returning
                d.castWho = who
                d.move = .stay
            }
        default:
            d.castEvent = .none
        }

        // Name asking / self-introduction.
        let nameRaw = str("asks_name", "name_ask").lowercased()
        switch nameRaw {
        case "partner", "you": d.asksName = .partner
        case "other", "someone": d.asksName = .other
        case "self_intro", "self", "introduce", "intro": d.asksName = .selfIntro
        default: d.asksName = .none
        }

        let pName = str("player_name")
        if pName.count >= 2, pName.count <= 40,
           !["none", "nobody", "empty", "n/a", "unknown", "you", "player"].contains(pName.lowercased()),
           !StoryEngine.echoesPrompt(pName) {
            d.playerName = pName
            if d.asksName == .none { d.asksName = .selfIntro }
        }

        // Explicit time skip (0...72 hours).
        if let n = m["skips_hours"] as? Int {
            d.skipsHours = max(0, min(72, n))
        } else if let n = m["skips_hours"] as? Double {
            d.skipsHours = max(0, min(72, Int(n.rounded())))
        } else if let n = Int(str("skips_hours").filter(\.isNumber)) {
            d.skipsHours = max(0, min(72, n))
        }

        // Explicit weather change.
        let wRaw = str("weather")
        if wRaw.count > 3, !StoryEngine.echoesPrompt(wRaw),
           !["none", "empty", "no change", "same", "unchanged", "n/a"].contains(wRaw.lowercased()) {
            d.weather = wRaw
        }

        return d
    }

    // MARK: - Step 2: AI Item Action Resolver (Runs ONLY when decision.items != .none)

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
        You resolve physical object actions in an interactive audio story.

        YOU CURRENTLY HOLD: \(holdLine)
        PROPS IN THIS ROOM: \(propSet.isEmpty ? "(none listed)" : propSet.prefix(14).joined(separator: "; "))
        """
        if !npcHeld.isEmpty {
            prompt += "\nOTHERS ARE HOLDING: " + npcHeld.joined(separator: "; ")
        }
        if !peopleNames.isEmpty {
            prompt += "\nPEOPLE HERE: " + peopleNames.joined(separator: "; ")
        }
        if !lastReply.isEmpty {
            prompt += "\nJUST BEFORE THIS: \(Fovea.clip(lastReply, 260))"
        }
        prompt += "\nTHE PLAYER JUST SAID: \(Fovea.clip(input, 280))\n\n"
        prompt += """
        RULES:
        - action:
          * "take": the player clearly picks up, takes, accepts, or keeps a physical object (resolve "it"/"them" from JUST BEFORE THIS, e.g. a pocket watch just set down).
          * "put_down": the player sets down or drops something from YOU CURRENTLY HOLD.
          * "hand_over": the player gives, hands, pays, or passes something from YOU CURRENTLY HOLD to someone in PEOPLE HERE.
          * "ask_back": the player asks to get back an object they gave someone earlier.
          * "none": if the player refuses ("I can't take it", "no thanks"), uses an idiom ("take a seat", "take a sip", "take a walk", "take her hand", "pick up where we left off"), or talks about a person.
        - item: concise name of the physical object (2-5 words, e.g. "silver pocket watch", "barstools", "oilskin bag"), or "" if action is "none".
        - recipient: exact name from PEOPLE HERE ONLY if action is "hand_over", else "".

        Output ONLY one JSON object:
        {"action":"none, take, put_down, hand_over, or ask_back","item":"object name or empty","recipient":"exact person name or empty"}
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
        default: kind = .none
        }
        guard kind != .none else { return ItemAction() }

        let item = ((m["item"] as? String) ?? "").trimmingCharacters(in: trim)
        guard item.count >= 2, !StoryEngine.echoesPrompt(item),
              !["none", "nothing", "empty", "n/a", "null"].contains(item.lowercased()) else {
            return ItemAction()
        }
        let recRaw = ((m["recipient"] as? String) ?? "").trimmingCharacters(in: trim)
        let recipient = resolvePerson(recRaw, in: a, includeElsewhere: false) ?? ""
        return ItemAction(kind: kind, item: item, recipient: recipient)
    }
}
