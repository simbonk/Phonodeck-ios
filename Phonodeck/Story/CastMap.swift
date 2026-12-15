import Foundation

// MARK: - World-Level Character Presence (Above the Rooms)

/// Authoritative world-level location for a character, living ABOVE all `Room` grids.
///
/// Conservation of Characters invariant: every cast member always occupies exactly one
/// valid state below. A character can never silently disappear into nil/limbo or report
/// a stale room they already exited.
enum CharacterPlace: Codable, Hashable, Sendable {
    /// Physically inside a named room (matching a `Room.name` or place card).
    case inRoom(String)
    /// Actively walking/traveling between two real rooms. Auto-arrives at `to`
    /// once `adventure.clock >= arriveAt` or the player enters `to`.
    case inTransit(from: String, to: String, arriveAt: Int?)
    /// Explicitly left the playable map (e.g. "out into the rainy night", "crew quarters").
    /// Always carries a real human-readable destination—never empty and never the room exited.
    case offstage(String)

    var roomName: String? {
        if case .inRoom(let r) = self { return r }
        return nil
    }

    var transitDestination: String? {
        if case .inTransit(_, let to, _) = self { return to }
        return nil
    }

    func isIn(_ room: String) -> Bool {
        guard case .inRoom(let r) = self, !room.isEmpty else { return false }
        return r.caseInsensitiveCompare(room) == .orderedSame
            || (Continuity.names(place: r, in: room) && Continuity.names(place: room, in: r))
    }

    var shortLabel: String {
        switch self {
        case .inRoom(let r): return r
        case .inTransit(let from, let to, _): return "\(from) → \(to)"
        case .offstage(let whereText): return whereText.isEmpty ? "away" : whereText
        }
    }
}

/// Authoritative physical posture, synced 1:1 with `Thing.on` on the room grid.
enum Posture: String, Codable, Hashable, Sendable {
    case standing
    case sitting
}

/// Lightweight offscreen errand lifecycle for an NPC sent (or volunteering) to another room.
/// Advances in 100% deterministic Swift (0 extra LLM calls) as turns and story clock tick forward.
struct Errand: Codable, Hashable, Sendable {
    enum Phase: String, Codable, Hashable, Sendable {
        /// Traveling from `originRoom` to `targetRoom`.
        case enRoute
        /// Arrived at `targetRoom`, working on `task`.
        case working
        /// Ready to hail over comms or walk back to report.
        case readyToReport
        /// Heading back to the player's room.
        case returning
    }

    var task: String
    var originRoom: String
    var targetRoom: String
    var phase: Phase = .enRoute
    var startedClock: Int? = nil
    var arriveAtClock: Int? = nil
    var turnsElapsed: Int = 0
    /// Ensures a remote comms ping fires at most once (never nagging every turn).
    var hasReported: Bool = false
    /// Optional everyday item being fetched (e.g. "bottle of water"), placed in their hands on return.
    var fetchItem: String = ""
    /// Optional colleague to bring back along with them (e.g. "Commander Tala Reyes").
    var bringBack: String = ""

    init(
        task: String,
        originRoom: String,
        targetRoom: String,
        phase: Phase = .enRoute,
        startedClock: Int? = nil,
        arriveAtClock: Int? = nil,
        turnsElapsed: Int = 0,
        hasReported: Bool = false,
        fetchItem: String = "",
        bringBack: String = ""
    ) {
        self.task = task
        self.originRoom = originRoom
        self.targetRoom = targetRoom
        self.phase = phase
        self.startedClock = startedClock
        self.arriveAtClock = arriveAtClock
        self.turnsElapsed = turnsElapsed
        self.hasReported = hasReported
        self.fetchItem = fetchItem
        self.bringBack = bringBack
    }

    enum CodingKeys: String, CodingKey {
        case task, originRoom, targetRoom, phase, startedClock, arriveAtClock, turnsElapsed, hasReported, fetchItem, bringBack
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        task = (try? c.decode(String.self, forKey: .task)) ?? ""
        originRoom = (try? c.decode(String.self, forKey: .originRoom)) ?? ""
        targetRoom = (try? c.decode(String.self, forKey: .targetRoom)) ?? ""
        phase = (try? c.decodeIfPresent(Phase.self, forKey: .phase)) ?? .enRoute
        startedClock = try? c.decodeIfPresent(Int.self, forKey: .startedClock)
        arriveAtClock = try? c.decodeIfPresent(Int.self, forKey: .arriveAtClock)
        turnsElapsed = (try? c.decodeIfPresent(Int.self, forKey: .turnsElapsed)) ?? 0
        hasReported = (try? c.decodeIfPresent(Bool.self, forKey: .hasReported)) ?? false
        fetchItem = (try? c.decodeIfPresent(String.self, forKey: .fetchItem)) ?? ""
        bringBack = (try? c.decodeIfPresent(String.self, forKey: .bringBack)) ?? ""
    }
}

// MARK: - CastMap Engine (Conservation of Characters + Multi-Room Reconciliation)

enum CastMap {
    /// Result of advancing offscreen errands at the start of a player turn.
    struct ErrandPulse: Equatable {
        struct CommsHail: Equatable {
            var name: String
            var fromRoom: String
            var task: String
            var colleagues: [String]
        }
        struct ReturningNPC: Equatable {
            var name: String
            var fromRoom: String
            var doorWall: String?
            var task: String
            var fetchedItem: String = ""
            var broughtAlong: String = ""
        }
        var commsHails: [CommsHail] = []
        var returningNow: [ReturningNPC] = []
    }

    // MARK: - Initialization & Legacy Migration

    /// Ensures every non-player cast member has a `Whereabout` with a valid authoritative `place`
    /// and mirrored `posture`/`seatName`. Safe to call repeatedly (idempotent).
    static func ensureInitialized(_ a: inout Adventure) {
        let meFirst = Cards.first(a.playerName).lowercased()
        let fallbackRoom = a.location.isEmpty ? (a.room?.name ?? a.rooms.first?.name ?? "") : a.location

        // 1. Backfill `place` on every existing Whereabout entry.
        for i in a.whereabouts.indices {
            if a.whereabouts[i].place == nil {
                a.whereabouts[i].place = inferredPlace(for: a.whereabouts[i], in: a, fallbackRoom: fallbackRoom)
            }
            syncLegacyFlags(&a.whereabouts[i], playerLocation: a.location)
        }

        // 2. Ensure every non-player physical cast member has a Whereabout entry.
        for c in a.cast where !c.isPlayer && !c.omnipresent {
            let f = Cards.first(c.name).lowercased()
            guard !f.isEmpty, f != meFirst, f != "you" else { continue }
            if !a.whereabouts.contains(where: { matches($0, name: c.name, in: a) }) {
                if let hostedRoom = a.rooms.first(where: { $0.named(c.name)?.isPerson == true }) {
                    let isHere = hostedRoom.name.caseInsensitiveCompare(a.location) == .orderedSame
                    var w = Whereabout(name: c.name, at: hostedRoom.name, here: isHere, leftAt: isHere ? nil : hostedRoom.name, engaged: false)
                    w.place = .inRoom(hostedRoom.name)
                    if let t = hostedRoom.named(c.name) {
                        w.posture = t.on != nil ? .sitting : .standing
                        w.seatName = t.on.flatMap { hostedRoom.thing($0)?.name }
                        if !t.doing.isEmpty { w.doing = t.doing }
                    }
                    a.whereabouts.append(w)
                }
            }
        }
    }

    /// Infers a clean `CharacterPlace` from legacy `here` / `leftAt` / `at` fields (for older saves).
    static func inferredPlace(for w: Whereabout, in a: Adventure, fallbackRoom: String) -> CharacterPlace {
        if let p = w.place { return p }
        if w.here == false {
            if w.at.caseInsensitiveCompare("gone out") == .orderedSame {
                if let h = resolveRoomName(w.heading, in: a) {
                    return .inRoom(h)
                }
                return .offstage("gone out")
            }
            if let la = w.leftAt, !la.isEmpty {
                if let resolved = resolveRoomName(la, in: a) {
                    return .inRoom(resolved)
                }
                return .inRoom(la)
            }
            if let roomHit = a.rooms.first(where: { $0.named(w.name)?.isPerson == true }) {
                return .inRoom(roomHit.name)
            }
            let clean = w.at.trimmingCharacters(in: .whitespacesAndNewlines)
            return .offstage(clean.isEmpty ? "elsewhere" : clean)
        }
        // Present with player.
        if !fallbackRoom.isEmpty {
            return .inRoom(fallbackRoom)
        }
        if let roomHit = a.rooms.first(where: { $0.named(w.name)?.isPerson == true }) {
            return .inRoom(roomHit.name)
        }
        return .inRoom(a.location)
    }

    /// Keeps legacy `here` and `leftAt` properties deterministically derived from `place`,
    /// so every existing reader stays 100% in sync without split-brain drift.
    static func syncLegacyFlags(_ w: inout Whereabout, playerLocation: String) {
        guard let place = w.place else { return }
        switch place {
        case .inRoom(let roomName):
            let hereNow = !playerLocation.isEmpty && place.isIn(playerLocation)
            w.here = hereNow
            w.leftAt = hereNow ? nil : roomName
            if !hereNow { w.engaged = false }
        case .inTransit(_, let to, _):
            w.here = false
            w.engaged = false
            w.leftAt = nil
            w.heading = to
            w.at = "on the way to " + to
        case .offstage(let whereText):
            w.here = false
            w.engaged = false
            w.leftAt = nil
            w.heading = ""
            if w.at.isEmpty || w.at.lowercased().contains("you") {
                w.at = whereText.isEmpty ? "away" : whereText
            }
        }
    }

    // MARK: - Room Name Resolution

    /// Matches a free-form destination string ("engineering", "Engineering Deck", "the sensor bay",
    /// "the bridge") against real rooms, connected doors, and place cards in `a`.
    static func resolveRoomName(_ raw: String, in a: Adventure, excluding: String? = nil) -> String? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,\"'()")))
        guard cleaned.count >= 2 else { return nil }
        let low = cleaned.lowercased()
        let skip: Set<String> = ["none", "nothing", "nowhere", "empty", "n/a", "stay", "stays", "staying", "stays put", "here", "gone out", "away"]
        if skip.contains(low) { return nil }

        // Gather all canonical room/place names.
        var candidates: [String] = []
        func add(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            if let ex = excluding, !ex.isEmpty, t.caseInsensitiveCompare(ex) == .orderedSame { return }
            if !candidates.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
                candidates.append(t)
            }
        }
        for r in a.rooms { add(r.name) }
        for d in a.rooms.flatMap(\.doors) { add(d.leadsTo) }
        for p in a.places { add(p) }
        for p in a.lore where p.kind == .place { add(p.name) }

        guard !candidates.isEmpty else { return nil }

        // 1. Exact case-insensitive match
        if let exact = candidates.first(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            return exact
        }
        // 2. Article-stripped exact match ("bridge" -> "The Bridge")
        let bare = stripArticle(low)
        if let bareHit = candidates.first(where: { stripArticle($0.lowercased()) == bare }) {
            return bareHit
        }
        // 3. Unique substring / keyword match ("engineering" -> "Engineering Deck", "sensor" -> "Sensor Bay")
        if bare.count >= 4 {
            let subHits = candidates.filter { c in
                let cb = stripArticle(c.lowercased())
                return cb.contains(bare) || bare.contains(cb) || Continuity.names(place: c, in: cleaned)
            }
            if subHits.count == 1 { return subHits[0] }
        }
        // 4. Distinctive word overlap (e.g., "down to engineering" -> "Engineering Deck")
        let rawWords = Continuity.wordSet(bare).filter { $0.count >= 4 }
        if !rawWords.isEmpty {
            let scored = candidates.compactMap { c -> (String, Int)? in
                let cw = Continuity.wordSet(stripArticle(c.lowercased())).filter { $0.count >= 4 }
                let overlap = rawWords.intersection(cw).count
                return overlap > 0 ? (c, overlap) : nil
            }.sorted { $0.1 > $1.1 }
            if let top = scored.first, scored.count == 1 || scored[0].1 > scored[1].1 {
                return top.0
            }
        }
        return nil
    }

    /// Scans free text (e.g. player command or GM reply) for a connected room name other than `currentRoom`.
    static func inferMentionedRoom(in text: String, adventure a: Adventure, excluding currentRoom: String) -> String? {
        guard !text.isEmpty else { return nil }
        var targets: [String] = []
        func add(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.caseInsensitiveCompare(currentRoom) != .orderedSame else { return }
            if !targets.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
                targets.append(t)
            }
        }
        for d in a.room?.doors ?? [] { add(d.leadsTo) }
        for r in a.rooms { add(r.name) }
        for p in a.places { add(p) }

        let low = text.lowercased()
        // Prefer full room name mentions first.
        let fullHits = targets.filter { low.contains(stripArticle($0.lowercased())) }
        if fullHits.count == 1 { return fullHits[0] }

        // Fall back to unique distinctive room head word ("engineering", "sensors", "bakery", "greenhouse").
        let words = Continuity.wordSet(low)
        let generic: Set<String> = ["room", "deck", "hall", "shop", "house", "place", "area", "door", "lift", "north", "south", "east", "west", "main", "side"]
        let wordHits = targets.filter { t in
            let distinctive = Continuity.wordSet(stripArticle(t.lowercased())).filter { $0.count >= 4 && !generic.contains($0) }
            return !distinctive.isDisjoint(with: words)
        }
        if wordHits.count == 1 { return wordHits[0] }
        return nil
    }

    // MARK: - Character State Transitions (Conservation-Preserving)

    /// Records a character's stated intention/heading (e.g. "Engineering Deck") BEFORE they walk out.
    static func setHeading(_ a: inout Adventure, name: String, to rawDestination: String) {
        ensureInitialized(&a)
        let clean = rawDestination.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,\"'")))
        guard !clean.isEmpty, !["none", "nothing", "nowhere", "empty", "stays", "staying"].contains(clean.lowercased()) else { return }
        guard let idx = index(of: name, in: a) else { return }
        let currentRoom = a.whereabouts[idx].place?.roomName ?? a.location
        let resolved = resolveRoomName(clean, in: a, excluding: currentRoom) ?? clean
        if resolved.caseInsensitiveCompare(currentRoom) != .orderedSame {
            a.whereabouts[idx].heading = resolved
            a.whereabouts[idx].headingTurns = 0
        }
    }

    /// Moves a character out of their current room toward a destination.
    /// Supports both drawn rooms (e.g. "Engineering Deck") AND plausible undrawn errand rooms
    /// (e.g. "The Galley" to fetch a bottle of water), as well as fetching another cast member
    /// (`bringBack`) or an everyday item (`fetchItem`).
    @discardableResult
    static func depart(
        _ a: inout Adventure,
        name: String,
        to rawDestination: String? = nil,
        contextText: String = "",
        task: String = "",
        elapsedMinutes: Int = 0,
        fetchItem: String = "",
        bringBack: String = "",
        returning: Bool? = nil
    ) -> String {
        ensureInitialized(&a)
        guard let idx = index(of: name, in: a) else { return "" }
        let canonicalName = Cards.card(for: a.whereabouts[idx], in: a)?.name ?? a.whereabouts[idx].name
        let fromRoom = a.whereabouts[idx].place?.roomName ?? a.location

        // Only depart someone who is actually in a room (prevents duplicate departures on echo turns).
        if case .inRoom(let r) = a.whereabouts[idx].place, !a.location.isEmpty,
           r.caseInsensitiveCompare(a.location) != .orderedSame {
            return ""
        }

        let explicitDest = (rawDestination ?? "").trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,\"'")))
        let knownRoom: String? =
            resolveRoomName(explicitDest, in: a, excluding: fromRoom)
            ?? resolveRoomName(a.whereabouts[idx].heading, in: a, excluding: fromRoom)
            ?? inferMentionedRoom(in: contextText, adventure: a, excluding: fromRoom)

        let cleanFetch = fetchItem.trimmingCharacters(in: .whitespacesAndNewlines)

        // Plausible undrawn interior errand destination (e.g. "The Galley", "Medbay", "Kitchen"):
        // when someone goes on a fetch/check errand to an undrawn room of the setting, keep them
        // on an active Errand so they appear on the Cast Map and walk back when done!
        let permanentExitCue = #"(?i)\b(home|night|rain|street|outside|gone out|away|leaving the (ship|building|bar|shop)|for the (night|evening))\b"#
        let fetchCue = #"(?i)\b(get|fetch|grab|bring|check|pick up|find|pour|make|retrieve|report back|be right back|back in a (minute|moment|sec))\b"#
        let voluntaryExitCue = #"(?i)\b(good\s?night|leave you (two |both )?alone|leave them alone|give you (some |two )?(privacy|alone|the room)|excuses? (him|her|them)self|retir(?:e|es|ing) for the (night|evening)|turn(?:s|ing)? in for the night|closing up for the night|belongs to the two of (you|them)|leaving you to)\b"#
        let looksLikeErrandRoom: Bool = {
            guard knownRoom == nil, !explicitDest.isEmpty,
                  explicitDest.caseInsensitiveCompare(fromRoom) != .orderedSame,
                  !["none", "nothing", "gone out", "left", "away"].contains(explicitDest.lowercased()),
                  explicitDest.range(of: permanentExitCue, options: .regularExpression) == nil else { return false }
            if !cleanFetch.isEmpty || !bringBack.isEmpty || returning == true { return true }
            if returning == false { return false }
            return (contextText + " " + task).range(of: fetchCue, options: .regularExpression) != nil
        }()

        let errandDestRoom: String? = knownRoom ?? (looksLikeErrandRoom ? explicitDest : nil)

        // Auto-detect `bringBack` when the order asks to fetch/bring another cast member who is in `errandDestRoom`.
        let resolvedBringBack: String = {
            if !bringBack.isEmpty { return bringBack }
            guard let dest = errandDestRoom else { return "" }
            let fetchPersonCue = #"(?i)\b(bring|fetch|get|grab|summon|escort|tell .* to come)\b"#
            guard contextText.range(of: fetchPersonCue, options: .regularExpression) != nil else { return "" }
            for other in a.cast where !other.isPlayer && other.name.caseInsensitiveCompare(canonicalName) != .orderedSame {
                guard Cards.mentions(other, in: contextText),
                      let ow = a.whereabouts.first(where: { matches($0, name: other.name, in: a) }),
                      ow.place?.isIn(dest) == true else { continue }
                return other.name
            }
            return ""
        }()

        // Decide whether this departure expects the NPC to report/walk back (round-trip Errand)
        // or is a one-way exit (goodnight, giving privacy, excusing themselves, turning in).
        let expectsReturn: Bool = {
            if !cleanFetch.isEmpty || !resolvedBringBack.isEmpty { return true }
            if let explicit = returning { return explicit }
            // Legacy/direct callers (`returning == nil`): detect clear voluntary/privacy exits when
            // no errand/fetch cue is present, while keeping task departures ("Head down to engineering...") returning.
            let combined = contextText + " " + task
            if combined.range(of: voluntaryExitCue, options: .regularExpression) != nil
                && combined.range(of: fetchCue, options: .regularExpression) == nil {
                return false
            }
            return true
        }()

        let clockNow = a.clock
        let timeTag = clockNow.map { " at " + Continuity.clockText($0) } ?? ""

        if let destRoom = errandDestRoom {
            let arriveImmediately = elapsedMinutes >= 3 || !expectsReturn
            if expectsReturn {
                let cleanTask = task.trimmingCharacters(in: .whitespacesAndNewlines)
                let defaultTask: String = {
                    if !cleanFetch.isEmpty { return "getting \(cleanFetch)" }
                    if !resolvedBringBack.isEmpty { return "bringing \(resolvedBringBack) back" }
                    return a.whereabouts[idx].doing.isEmpty ? "handling things in \(destRoom)" : a.whereabouts[idx].doing
                }()
                let errandTask = cleanTask.isEmpty ? defaultTask : cleanTask
                let eta = clockNow.map { $0 + 2 }
                let errand = Errand(
                    task: errandTask,
                    originRoom: fromRoom,
                    targetRoom: destRoom,
                    phase: arriveImmediately ? .working : .enRoute,
                    startedClock: clockNow,
                    arriveAtClock: arriveImmediately ? clockNow : eta,
                    turnsElapsed: 0,
                    hasReported: false,
                    fetchItem: cleanFetch,
                    bringBack: resolvedBringBack
                )
                a.whereabouts[idx].errand = errand
            } else {
                // One-way relocation: clear any errand so `advanceErrands` never marches them back.
                a.whereabouts[idx].errand = nil
            }
            a.whereabouts[idx].engaged = false
            a.whereabouts[idx].posture = .standing
            a.whereabouts[idx].seatName = nil
            a.whereabouts[idx].headingTurns = 0

            if arriveImmediately {
                a.whereabouts[idx].place = .inRoom(destRoom)
                a.whereabouts[idx].heading = ""
                a.whereabouts[idx].at = destRoom
                a.whereabouts[idx].lastMovedNote = fromRoom.isEmpty ? "arrived\(timeTag)" : "went there from \(fromRoom)\(timeTag)"
            } else {
                let eta = clockNow.map { $0 + 2 }
                a.whereabouts[idx].place = .inTransit(from: fromRoom, to: destRoom, arriveAt: eta)
                a.whereabouts[idx].heading = destRoom
                a.whereabouts[idx].at = "on the way to " + destRoom
                a.whereabouts[idx].lastMovedNote = fromRoom.isEmpty ? "headed to \(destRoom)\(timeTag)" : "left \(fromRoom) for \(destRoom)\(timeTag)"
            }
            syncLegacyFlags(&a.whereabouts[idx], playerLocation: a.location)
            reconcileRooms(&a)
            return arriveImmediately
                ? "\(canonicalName) moved to \(destRoom)"
                : "\(canonicalName) headed to \(destRoom) (in transit)"
        } else {
            let offText: String = {
                let lowExp = explicitDest.lowercased()
                if !explicitDest.isEmpty, !["none", "nothing", "gone out", "left", "away"].contains(lowExp) {
                    return explicitDest
                }
                let prevHeading = a.whereabouts[idx].heading.trimmingCharacters(in: .whitespacesAndNewlines)
                if !prevHeading.isEmpty, prevHeading.caseInsensitiveCompare(fromRoom) != .orderedSame {
                    return prevHeading
                }
                return fromRoom.isEmpty ? "away from here" : "left \(fromRoom)"
            }()
            a.whereabouts[idx].place = .offstage(offText)
            a.whereabouts[idx].heading = ""
            a.whereabouts[idx].headingTurns = 0
            a.whereabouts[idx].errand = nil
            a.whereabouts[idx].engaged = false
            a.whereabouts[idx].posture = .standing
            a.whereabouts[idx].seatName = nil
            a.whereabouts[idx].at = offText
            a.whereabouts[idx].lastMovedNote = fromRoom.isEmpty ? "left\(timeTag)" : "left \(fromRoom)\(timeTag)"
            syncLegacyFlags(&a.whereabouts[idx], playerLocation: a.location)
            reconcileRooms(&a)
            return "\(canonicalName) left (\(offText))"
        }
    }

    /// Places a character into a specific room (e.g. returning from an errand or joining the player).
    static func arrive(
        _ a: inout Adventure,
        name: String,
        in roomName: String,
        engaged: Bool = false,
        clearErrand: Bool = true
    ) {
        ensureInitialized(&a)
        guard !roomName.isEmpty else { return }
        let canonicalRoom = resolveRoomName(roomName, in: a) ?? roomName
        let timeTag = a.clock.map { " at " + Continuity.clockText($0) } ?? ""
        if let idx = index(of: name, in: a) {
            let prevRoom = a.whereabouts[idx].place?.roomName ?? a.whereabouts[idx].errand?.targetRoom ?? ""
            a.whereabouts[idx].place = .inRoom(canonicalRoom)
            a.whereabouts[idx].heading = ""
            a.whereabouts[idx].headingTurns = 0
            a.whereabouts[idx].at = canonicalRoom
            if clearErrand { a.whereabouts[idx].errand = nil }
            if !prevRoom.isEmpty, prevRoom.caseInsensitiveCompare(canonicalRoom) != .orderedSame {
                a.whereabouts[idx].lastMovedNote = "came from \(prevRoom)\(timeTag)"
            }
            syncLegacyFlags(&a.whereabouts[idx], playerLocation: a.location)
            if a.whereabouts[idx].here == true {
                a.whereabouts[idx].engaged = engaged
            }
        } else {
            let isHere = canonicalRoom.caseInsensitiveCompare(a.location) == .orderedSame
            var w = Whereabout(name: name, at: canonicalRoom, here: isHere, leftAt: isHere ? nil : canonicalRoom, engaged: isHere ? engaged : false)
            w.place = .inRoom(canonicalRoom)
            a.whereabouts.append(w)
        }
        reconcileRooms(&a)
        pruneStaleFixes(&a)
    }

    /// Updates sitting/standing posture for either the player (`personName == nil`) or an NPC
    /// in the current room, keeping `Thing.on`, grid cell, and `Whereabout.posture` strictly synced.
    @discardableResult
    static func setPosture(_ a: inout Adventure, personName: String?, posture: Posture, seatHint: String? = nil) -> Bool {
        guard var r = a.room else { return false }
        let target: Thing?
        if let name = personName {
            target = r.named(name).flatMap { $0.kind == .person ? $0 : nil }
        } else {
            target = r.player
        }
        guard let person = target else { return false }

        let currentlySitting = person.on != nil
        var changed = false

        switch posture {
        case .sitting:
            if !currentlySitting {
                let seatZone: Zone
                if let hint = seatHint, !hint.isEmpty, let z = Placer.resolveZone(hint, in: r) {
                    seatZone = z
                } else if let nearestSeat = r.objects
                    .filter({ $0.on == nil && Rules.seats.contains($0.icon) })
                    .min(by: { RoomGrid.distance($0, person) < RoomGrid.distance($1, person) }),
                          RoomGrid.distance(nearestSeat, person) <= 2.4 {
                    seatZone = .on(nearestSeat.name)
                } else {
                    return false
                }
                let res = Placer.seatPerson(&r, person.id, at: seatZone, preferTable: RoomBuilder.diningTypes.contains(r.type))
                if let seat = res.seat {
                    changed = true
                    let label = person.kind == .player ? "you" : person.name
                    r.log.append("move: \(label) sits on " + Fovea.bare(seat.name))
                }
            }
        case .standing:
            if currentlySitting {
                let seatName = person.on.flatMap { r.thing($0)?.name }
                let standZone: Zone = seatName.map { .beside($0) } ?? .anywhere
                _ = Placer.placePerson(&r, person, zone: standZone, allowSit: false)
                changed = true
                let label = person.kind == .player ? "you" : person.name
                r.log.append("move: \(label) stands up" + (seatName.map { " beside " + Fovea.bare($0) } ?? ""))
            }
        }

        if changed {
            a.room = r
            if let name = personName, let idx = index(of: name, in: a), let updated = r.thing(person.id) {
                a.whereabouts[idx].posture = updated.on != nil ? .sitting : .standing
                a.whereabouts[idx].seatName = updated.on.flatMap { r.thing($0)?.name }
            }
        }
        return changed
    }

    // MARK: - Offscreen Errand Progression (0 LLM calls)

    /// Detects whether the current story world supports two-way remote crew/team comms
    /// (ship intercom, flight headsets, walkie-talkies, phones), while avoiding false positives
    /// on pre-radio eras (e.g. 1916 trenches) or non-comms words like river "bridge" or jazz "radio".
    static func hasComms(in a: Adventure) -> Bool {
        let blob = ([a.setup.world, a.setup.describe, a.bible]
            + a.facts
            + a.rooms.flatMap { [$0.inside, $0.sound] + $0.objects.map { $0.name + " " + $0.makeup } })
            .joined(separator: " ")
            .lowercased()
        let noCommsPattern = #"\b(no\s+(?:portable\s+)?(?:voice\s+)?(?:wireless|radio|comms)|without\s+(?:radio|comms)|pre-radio|comms\s+(?:are\s+)?(?:offline|down|dead))\b"#
        if blob.range(of: noCommsPattern, options: .regularExpression) != nil {
            return false
        }
        let pattern = #"\b(comms?|comm\s*(?:keys?|link|station|channel|badge)|intercom|flight\s+loop|headset|starship|spaceship|spacecraft|deep[\s-]space\s+(?:explorer|vessel|fleet)|orbital\s+(?:yards?|station|dock)|star[\s-]drive|deck\s+lift|shipwide\s+voice|ship['’]?s\s+(?:voice|computer)|main\s+bridge|mission\s+control|mocr|two-way\s+radio|radio\s+(?:channel|link|set|net|loop)|shortwave\s+(?:receiver|transceiver|radio)|walkie[\s-]?talkie|transceiver|smartphone|cellphone|pager)\b"#
        return blob.range(of: pattern, options: .regularExpression) != nil
    }

    /// True when an away character can realistically be reached over local ship/facility/team comms:
    /// - The world supports two-way comms (`hasComms`).
    /// - They are currently away from the player's room (present people use `With` / `Turn to`).
    /// - They are in a known local room/transit of this ship or facility (not `.offstage` or on another ship/craft).
    /// - They are on your crew/team/network (never enemies, rivals, uncontacted outsiders, bystanders, or another ship).
    static func canRadio(_ w: Whereabout, in a: Adventure) -> Bool {
        guard hasComms(in: a), w.here == false else { return false }
        let meFirst = Cards.first(a.playerName).lowercased()
        let wFirst = Cards.first(w.name).lowercased()
        guard !wFirst.isEmpty, wFirst != meFirst, wFirst != "you" else { return false }

        // Must be physically located in a local room or moving between local rooms (never offstage/remote ship).
        let localRoomName: String
        switch w.place {
        case .inRoom(let roomName):
            localRoomName = roomName
        case .inTransit(_, let toRoom, _):
            localRoomName = toRoom
        case .offstage, .none:
            if let left = w.leftAt, !left.isEmpty,
               w.at.caseInsensitiveCompare("gone out") != .orderedSame {
                localRoomName = left
            } else {
                return false
            }
        }
        let knownLocalRooms: [String] = a.rooms.map(\.name)
            + a.rooms.flatMap { $0.doors.map(\.leadsTo) }
            + a.places
        let isLocalRoom = !localRoomName.isEmpty && knownLocalRooms.contains {
            !$0.isEmpty && ($0.caseInsensitiveCompare(localRoomName) == .orderedSame
                || $0.localizedCaseInsensitiveContains(localRoomName)
                || localRoomName.localizedCaseInsensitiveContains($0))
        }
        guard isLocalRoom else { return false }

        let card = Cards.card(for: w, in: a)
        let canonical = card?.name ?? w.name
        if a.nameless, let card, !card.known, !card.byPlayer { return false }

        // Hard exclusion: never radio anyone on another ship/craft, hostile/enemy, outsider, or offline.
        let profile = [canonical, card?.role ?? "", card?.desc ?? "", card?.ties ?? "", w.at, localRoomName]
            .joined(separator: " ")
            .lowercased()
        let blockedPattern = #"\b(another\s+(?:ship|vessel|craft|boat|station)|other\s+(?:ship|vessel|craft)|enemy|hostile|adversary|villain|rival|pirate|raider|alien|uncontacted|glider\s+pilot|primitive\s+glider|off-ship|off\s+ship|not\s+on\s+(?:your|the)\s+team|prisoner|captive|suspect|stranger|outsider|bystander|patron|customer|waiter|bartender|shopkeeper|no\s+comms|comms\s+offline|signal\s+lost|out\s+of\s+range)\b"#
        if profile.range(of: blockedPattern, options: .regularExpression) != nil {
            return false
        }

        // Positive team/crew/network membership: ally setup, dossier cast, crew/team role, or stationed in a drawn ship room.
        let allies = a.setup.allies.lowercased()
        let firstLow = Cards.first(canonical).lowercased()
        let inAllies = !allies.isEmpty && (allies.contains(canonical.lowercased()) || (firstLow.count >= 3 && allies.contains(firstLow)))
        let inDossier = a.setup.dossier?.characters.contains {
            $0.name.caseInsensitiveCompare(canonical) == .orderedSame
                || Cards.first($0.name).caseInsensitiveCompare(Cards.first(canonical)) == .orderedSame
        } ?? false
        let inDrawnShipRoom = a.rooms.contains { $0.name.caseInsensitiveCompare(localRoomName) == .orderedSame }
        let teamRolePattern = #"\b(officer|commander|captain|engineer|helmsman|science|doctor|surgeon|flight|capcom|eecom|fido|crew|crewmate|pilot|navigator|medic|specialist|lieutenant|ensign|sergeant|corporal|agent|detective|partner|teammate|colleague|technician|operator|analyst|security|comms|dispatch|chief)\b"#
        let hasTeamRole = profile.range(of: teamRolePattern, options: .regularExpression) != nil
        return inAllies || inDossier || hasTeamRole || inDrawnShipRoom
    }

    /// Away teammates/crew currently reachable over local ship/facility comms, in stable cast order.
    static func radioablePeople(in a: Adventure) -> [Whereabout] {
        guard hasComms(in: a) else { return [] }
        return a.whereabouts.filter { canRadio($0, in: a) }
    }

    /// Starts a summoned away character walking toward `targetRoom` (e.g. ordered over comms
    /// "Tala, report to engineering") so they arrive through the connecting door on the next turn.
    @discardableResult
    static func summonOverComms(_ a: inout Adventure, name: String, to targetRoom: String, task: String = "") -> Bool {
        ensureInitialized(&a)
        guard !targetRoom.isEmpty, let idx = index(of: name, in: a) else { return false }
        let fromRoom = a.whereabouts[idx].place?.roomName ?? ""
        guard fromRoom.caseInsensitiveCompare(targetRoom) != .orderedSame else { return false }
        let eta = a.clock.map { $0 + 1 }
        let cleanTask = task.trimmingCharacters(in: .whitespacesAndNewlines)
        a.whereabouts[idx].errand = Errand(
            task: cleanTask.isEmpty ? "reporting to \(targetRoom)" : cleanTask,
            originRoom: fromRoom,
            targetRoom: targetRoom,
            phase: .returning,
            startedClock: a.clock,
            arriveAtClock: eta,
            turnsElapsed: 0,
            hasReported: false
        )
        a.whereabouts[idx].place = .inTransit(from: fromRoom.isEmpty ? "elsewhere" : fromRoom, to: targetRoom, arriveAt: eta)
        a.whereabouts[idx].heading = targetRoom
        a.whereabouts[idx].headingTurns = 0
        a.whereabouts[idx].engaged = false
        a.whereabouts[idx].posture = .standing
        a.whereabouts[idx].seatName = nil
        a.whereabouts[idx].at = "on the way to " + targetRoom
        syncLegacyFlags(&a.whereabouts[idx], playerLocation: a.location)
        reconcileRooms(&a)
        return true
    }

    /// Expires unacted `heading` intentions after 2 turns in the same room so stale headings
    /// (like Tala still showing "heading → Engineering Deck" 9 turns later) clear automatically.
    static func tickHeadings(_ a: inout Adventure) {
        for i in a.whereabouts.indices {
            if case .inTransit = a.whereabouts[i].place { continue }
            guard !a.whereabouts[i].heading.isEmpty else {
                a.whereabouts[i].headingTurns = 0
                continue
            }
            a.whereabouts[i].headingTurns += 1
            if a.whereabouts[i].headingTurns >= 2 {
                a.whereabouts[i].heading = ""
                a.whereabouts[i].headingTurns = 0
            }
        }
    }

    /// Removes stale `CORRECTION: <Name> is elsewhere...` entries from `a.fixes` for anyone
    /// currently present in `a.location`, preventing a character standing right in front of you
    /// from being told they are in another room.
    static func pruneStaleFixes(_ a: inout Adventure) {
        guard !a.fixes.isEmpty else { return }
        let presentNames = a.whereabouts.filter { $0.here != false }.map { w -> String in
            (Cards.card(for: w, in: a)?.name ?? w.name).lowercased()
        }
        guard !presentNames.isEmpty else { return }
        a.fixes.removeAll { fix in
            let low = fix.lowercased()
            guard low.contains("is elsewhere") else { return false }
            return presentNames.contains { low.contains($0) }
        }
    }

    /// An undrawn plausible room currently holding one or more cast members on an errand.
    struct UndrawnRoom: Identifiable, Hashable {
        var id: String { room.lowercased() }
        var room: String
        var people: [Whereabout]
    }

    /// Undrawn plausible rooms that currently hold one or more cast members on an errand
    /// (e.g. Oren in "The Galley" fetching a bottle of water), for display in `CastMapView`.
    static func undrawnOccupiedRooms(in a: Adventure) -> [UndrawnRoom] {
        let drawn = Set(a.rooms.map { $0.name.lowercased() })
        var buckets: [String: [Whereabout]] = [:]
        var order: [String] = []
        for w in a.whereabouts {
            guard case .inRoom(let r) = w.place, !r.isEmpty, !drawn.contains(r.lowercased()) else { continue }
            let key = r.lowercased()
            if buckets[key] == nil { order.append(r) }
            buckets[key, default: []].append(w)
        }
        return order.compactMap { name in
            guard let list = buckets[name.lowercased()], !list.isEmpty else { return nil }
            return UndrawnRoom(room: name, people: list)
        }
    }

    /// Advances active NPC errands by one player turn (pure Swift, 0 LLM calls).
    /// - Resolves `.inTransit` → `.inRoom(targetRoom)` when clock/turns allow or player enters `targetRoom`.
    /// - Fires at most ONE remote comms hail (when comms exist and the player is needed at `targetRoom`).
    /// - Or physically returns the NPC (along with any `fetchItem` or `bringBack` colleague!) through the door.
    static func advanceErrands(_ a: inout Adventure) -> ErrandPulse {
        ensureInitialized(&a)
        var pulse = ErrandPulse()
        let commsAvailable = hasComms(in: a)
        let nextPoleRoom = a.caseBoard?.nextClue?.room ?? ""
        var fetchedItemsToHold: [(name: String, item: String)] = []
        var companionsToBring: [(name: String, fromRoom: String)] = []

        for i in a.whereabouts.indices {
            guard var errand = a.whereabouts[i].errand else { continue }
            let name = Cards.card(for: a.whereabouts[i], in: a)?.name ?? a.whereabouts[i].name

            // Summoned NPC arriving into the player's current room (e.g. ordered over comms).
            if errand.phase == .returning,
               !a.location.isEmpty,
               errand.targetRoom.caseInsensitiveCompare(a.location) == .orderedSame {
                let fromRoom = errand.originRoom
                let doorWall = a.room?.doors.first(where: {
                    $0.leadsTo.caseInsensitiveCompare(fromRoom) == .orderedSame
                })?.wall.label(in: a.spatialFrame)
                a.whereabouts[i].errand = nil
                a.whereabouts[i].place = .inRoom(a.location)
                a.whereabouts[i].heading = ""
                a.whereabouts[i].headingTurns = 0
                a.whereabouts[i].at = a.location
                a.whereabouts[i].lastMovedNote = fromRoom.isEmpty ? "arrived" : "came from \(fromRoom)"
                syncLegacyFlags(&a.whereabouts[i], playerLocation: a.location)
                pulse.returningNow.append(.init(
                    name: name,
                    fromRoom: fromRoom.isEmpty ? "outside" : fromRoom,
                    doorWall: doorWall,
                    task: errand.task,
                    fetchedItem: errand.fetchItem,
                    broughtAlong: ""
                ))
                if !errand.fetchItem.isEmpty { fetchedItemsToHold.append((name, errand.fetchItem)) }
                continue
            }

            // If the player walked into the errand's target room, resolve transit and clear the errand!
            if !a.location.isEmpty && errand.targetRoom.caseInsensitiveCompare(a.location) == .orderedSame {
                if case .inTransit = a.whereabouts[i].place {
                    a.whereabouts[i].place = .inRoom(errand.targetRoom)
                    a.whereabouts[i].heading = ""
                    a.whereabouts[i].headingTurns = 0
                    a.whereabouts[i].at = errand.targetRoom
                }
                a.whereabouts[i].errand = nil
                syncLegacyFlags(&a.whereabouts[i], playerLocation: a.location)
                continue
            }

            errand.turnsElapsed += 1

            // Step 1: Promote .enRoute -> .working once ETA passed or after 1 turn.
            let arrivedByClock: Bool = {
                guard let eta = errand.arriveAtClock, let now = a.clock else { return false }
                return now >= eta
            }()
            if errand.phase == .enRoute && (arrivedByClock || errand.turnsElapsed >= 1) {
                errand.phase = .working
                a.whereabouts[i].place = .inRoom(errand.targetRoom)
                a.whereabouts[i].heading = ""
                a.whereabouts[i].headingTurns = 0
                a.whereabouts[i].at = errand.targetRoom
                syncLegacyFlags(&a.whereabouts[i], playerLocation: a.location)
            }

            // Step 2: Once working for >= 2 turns (and hasn't reported yet), either hail over comms
            // or walk back in person (bringing any requested item or colleague).
            if errand.phase == .working && !errand.hasReported && errand.turnsElapsed >= 2 {
                let playerNeededAtTarget = !nextPoleRoom.isEmpty
                    && nextPoleRoom.caseInsensitiveCompare(errand.targetRoom) == .orderedSame
                    && errand.fetchItem.isEmpty
                    && errand.bringBack.isEmpty

                if playerNeededAtTarget && commsAvailable {
                    // One-shot remote comms hail from targetRoom: NPC stays in targetRoom waiting for you.
                    errand.hasReported = true
                    errand.phase = .readyToReport
                    let colleagues = a.whereabouts.compactMap { w -> String? in
                        guard w.name.caseInsensitiveCompare(name) != .orderedSame,
                              w.place?.isIn(errand.targetRoom) == true else { return nil }
                        return Cards.card(for: w, in: a)?.name ?? w.name
                    }
                    pulse.commsHails.append(.init(
                        name: name,
                        fromRoom: errand.targetRoom,
                        task: errand.task,
                        colleagues: colleagues
                    ))
                    a.whereabouts[i].errand = errand
                } else {
                    // Physically return through the connecting door into the player's room!
                    let fromRoom = errand.targetRoom
                    let doorWall = a.room?.doors.first(where: {
                        $0.leadsTo.caseInsensitiveCompare(fromRoom) == .orderedSame
                    })?.wall.label(in: a.spatialFrame)
                    var broughtName = ""
                    if !errand.bringBack.isEmpty,
                       let bi = index(of: errand.bringBack, in: a),
                       a.whereabouts[bi].place?.isIn(fromRoom) == true {
                        broughtName = Cards.card(for: a.whereabouts[bi], in: a)?.name ?? a.whereabouts[bi].name
                        companionsToBring.append((broughtName, fromRoom))
                    }
                    a.whereabouts[i].errand = nil
                    a.whereabouts[i].place = .inRoom(a.location)
                    a.whereabouts[i].heading = ""
                    a.whereabouts[i].headingTurns = 0
                    a.whereabouts[i].at = a.location
                    a.whereabouts[i].lastMovedNote = "returned from \(fromRoom)"
                    syncLegacyFlags(&a.whereabouts[i], playerLocation: a.location)
                    if !errand.fetchItem.isEmpty { fetchedItemsToHold.append((name, errand.fetchItem)) }
                    pulse.returningNow.append(.init(
                        name: name,
                        fromRoom: fromRoom,
                        doorWall: doorWall,
                        task: errand.task,
                        fetchedItem: errand.fetchItem,
                        broughtAlong: broughtName
                    ))
                }
                continue
            }

            a.whereabouts[i].errand = errand
        }

        // Move any brought-along colleague into the player's room together with the fetcher.
        for comp in companionsToBring {
            if let bi = index(of: comp.name, in: a) {
                a.whereabouts[bi].errand = nil
                a.whereabouts[bi].place = .inRoom(a.location)
                a.whereabouts[bi].heading = ""
                a.whereabouts[bi].headingTurns = 0
                a.whereabouts[bi].at = a.location
                a.whereabouts[bi].lastMovedNote = "came from \(comp.fromRoom)"
                syncLegacyFlags(&a.whereabouts[bi], playerLocation: a.location)
            }
        }

        reconcileRooms(&a)

        // Put any fetched everyday item (e.g. "bottle of water") directly in the returning NPC's hands!
        if !fetchedItemsToHold.isEmpty, var curRoom = a.room {
            for (who, item) in fetchedItemsToHold {
                if let t = curRoom.named(who), let ti = curRoom.index(t.id) {
                    if !curRoom.things[ti].holding.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame }) {
                        curRoom.things[ti].holding.append(item)
                    }
                }
            }
            a.room = curRoom
        }

        pruneStaleFixes(&a)
        return pulse
    }

    // MARK: - Multi-Room Spatial Projection & Conservation Audit

    /// Projects the Cast Map cleanly onto ALL drawn rooms in `a.rooms`:
    /// - Resolves any `.inTransit` character whose ETA passed or whose destination the player entered.
    /// - Ensures every `.inRoom(R)` character is physically on room `R`'s grid (placing newcomers by
    ///   the connecting door or beside an occupant) and absent from every other room.
    /// - Enforces hard posture/seat geometry (nobody standing inside a chair/stool cell).
    /// - Keeps `here`, `leftAt`, `engaged`, `posture`, and `seatName` 100% consistent.
    @discardableResult
    static func reconcileRooms(_ a: inout Adventure) -> Bool {
        ensureInitialized(&a)
        let beforeRooms = a.rooms
        let beforeWhere = a.whereabouts

        // 1. Resolve in-transit arrivals whose ETA passed or whose destination is the player's current room
        //    (except summoned `.returning` officers, who stay in transit until the next turn's `advanceErrands`).
        for i in a.whereabouts.indices {
            if case .inTransit(let from, let to, let arriveAt) = a.whereabouts[i].place {
                let isSummonedReturning = a.whereabouts[i].errand?.phase == .returning
                let clockReached = arriveAt.flatMap { eta in a.clock.map { $0 >= eta } } ?? false
                let playerEnteredDest = !a.location.isEmpty && to.caseInsensitiveCompare(a.location) == .orderedSame
                if !isSummonedReturning && (clockReached || playerEnteredDest) {
                    a.whereabouts[i].place = .inRoom(to)
                    a.whereabouts[i].heading = ""
                    a.whereabouts[i].at = to
                    if var err = a.whereabouts[i].errand, err.phase == .enRoute {
                        err.phase = playerEnteredDest ? .readyToReport : .working
                        a.whereabouts[i].errand = playerEnteredDest ? nil : err
                    }
                    let timeTag = a.clock.map { " at " + Continuity.clockText($0) } ?? ""
                    a.whereabouts[i].lastMovedNote = from.isEmpty ? "arrived\(timeTag)" : "arrived from \(from)\(timeTag)"
                }
            }
            syncLegacyFlags(&a.whereabouts[i], playerLocation: a.location)
        }

        let meFirst = Cards.first(a.playerName).lowercased()

        // Snapshot existing person states across all rooms BEFORE removing departing people,
        // so clothing, held items, feelings, and backstory persist cleanly across room transitions.
        var existingPeople: [String: Thing] = [:]
        for rm in a.rooms {
            for p in rm.things where p.kind == .person {
                let k = p.name.lowercased()
                if let prev = existingPeople[k] {
                    if p.holding.count > prev.holding.count || (prev.wearing.isEmpty && !p.wearing.isEmpty) {
                        existingPeople[k] = p
                    }
                } else {
                    existingPeople[k] = p
                }
            }
        }

        // 2. Project CastMap onto EVERY drawn room in `a.rooms`.
        for ri in a.rooms.indices {
            var r = a.rooms[ri]
            let isPlayerRoom = !a.location.isEmpty && r.name.caseInsensitiveCompare(a.location) == .orderedSame

            // Player belongs ONLY in the player's current room.
            if !isPlayerRoom && r.player != nil {
                r.things.removeAll { $0.kind == .player }
            }

            // Determine exact set of NPCs who belong in this room.
            let expected: [Whereabout] = a.whereabouts.filter { w in
                let f = Cards.first(w.name).lowercased()
                guard !f.isEmpty, f != meFirst, f != "you" else { return false }
                return w.place?.isIn(r.name) == true
            }
            let expectedNames = Set(expected.map { (Cards.card(for: $0, in: a)?.name ?? $0.name).lowercased() })

            // Remove anyone on this room's grid who is no longer in this room.
            let departing = r.things.filter { $0.kind == .person && !expectedNames.contains($0.name.lowercased()) }
            for g in departing {
                let destSuffix: String = {
                    if let w = a.whereabouts.first(where: { matches($0, name: g.name, in: a) }), let p = w.place {
                        switch p {
                        case .inRoom(let dest): return " → \(dest)"
                        case .inTransit(_, let dest, _): return " → \(dest)"
                        case .offstage(let whereText): return whereText.isEmpty ? "" : " (\(whereText))"
                        }
                    }
                    return ""
                }()
                r.log.append("leave: " + g.name + destSuffix)
            }
            r.things.removeAll { $0.kind == .person && !expectedNames.contains($0.name.lowercased()) }

            // Place or sync everyone who belongs in this room.
            for w in expected {
                let card = Cards.card(for: w, in: a)
                let canonicalName = card?.name ?? w.name
                let existingIdx = r.things.firstIndex { $0.kind == .person && $0.name.caseInsensitiveCompare(canonicalName) == .orderedSame }

                if let ti = existingIdx {
                    var t = r.things[ti]
                    t.doing = w.doing
                    t.feeling = a.feelings[canonicalName.lowercased()] ?? t.feeling
                    if let c = card, t.backstory.isEmpty {
                        t.backstory = c.desc + (c.privateLife.isEmpty ? "" : " Private: " + c.privateLife)
                    }
                    if t.wearing.isEmpty, let c = card, !c.wears.isEmpty {
                        t.wearing = c.wears
                    }
                    r.things[ti] = t
                } else {
                    // Newly arrived in this room (even an offscreen room like Engineering Deck!).
                    var t = Thing(kind: .person, name: canonicalName)
                    t.doing = w.doing
                    t.feeling = a.feelings[canonicalName.lowercased()] ?? "steady"
                    if let c = card {
                        t.wearing = c.wears
                        t.backstory = c.desc + (c.privateLife.isEmpty ? "" : " Private: " + c.privateLife)
                    }
                    if let carried = existingPeople[canonicalName.lowercased()] {
                        if !carried.wearing.isEmpty { t.wearing = carried.wearing }
                        t.holding = carried.holding
                        if !carried.backstory.isEmpty { t.backstory = carried.backstory }
                        if !carried.feeling.isEmpty, a.feelings[canonicalName.lowercased()] == nil { t.feeling = carried.feeling }
                    }
                    let origin = w.errand?.originRoom ?? ""
                    placeArrival(&r, &t, fromRoom: origin, preferredZoneText: w.at, isPlayerRoom: isPlayerRoom, engaged: w.engaged == true)
                    let fromTag = origin.isEmpty ? "" : " (from \(origin))"
                    r.log.append("enter: " + canonicalName + fromTag)
                }

                // Enforce posture/seat geometry invariant & mirror posture back onto Whereabout.
                if let ti = r.things.firstIndex(where: { $0.kind == .person && $0.name.caseInsensitiveCompare(canonicalName) == .orderedSame }) {
                    enforceStandingOffSeat(&r, personIndex: ti)
                    let finalThing = r.things[ti]
                    if let wi = index(of: canonicalName, in: a) {
                        a.whereabouts[wi].posture = finalThing.on != nil ? .sitting : .standing
                        a.whereabouts[wi].seatName = finalThing.on.flatMap { r.thing($0)?.name }
                    }
                }
            }

            // Also enforce standing-off-seat for the player if present.
            if let pi = r.things.firstIndex(where: { $0.kind == .player }) {
                enforceStandingOffSeat(&r, personIndex: pi)
            }

            r.log = Array(r.log.suffix(60))
            a.rooms[ri] = r
        }

        return a.rooms != beforeRooms || a.whereabouts != beforeWhere
    }

    /// Places a newly arrived NPC cleanly inside `room`: near the connecting door from `fromRoom`,
    /// or beside an existing colleague/player, facing inward—never overlapping furniture or seats.
    private static func placeArrival(
        _ r: inout Room,
        _ t: inout Thing,
        fromRoom: String,
        preferredZoneText: String,
        isPlayerRoom: Bool,
        engaged: Bool
    ) {
        if isPlayerRoom, let pl = r.player {
            if !fromRoom.isEmpty, r.doors.contains(where: { $0.leadsTo.caseInsensitiveCompare(fromRoom) == .orderedSame }) {
                let entry = RoomBuilder.entrance(r, from: fromRoom)
                Adventure.standNear(&r, &t, entry)
                Placer.put(&r, t)
                Placer.turn(&r, t.id, toward: "you")
                return
            }
            if engaged {
                let target = Cell(x: pl.x + pl.facing.dx, y: pl.y + pl.facing.dy)
                Adventure.standNear(&r, &t, target)
                Placer.put(&r, t)
                Placer.turn(&r, t.id, toward: "you")
                return
            }
        }

        // Offscreen room arrival (e.g. Tala arriving in Engineering Deck from The Bridge):
        // Step in from the connecting door toward an existing occupant (e.g. Nadia) or the room center.
        if let colleague = r.people.first(where: { $0.kind == .person && $0.id != t.id }) {
            let note = Placer.placePerson(&r, t, zone: .beside(colleague.name), allowSit: false)
            _ = note
            if let placed = r.thing(t.id) {
                t = placed
                Placer.turn(&r, t.id, toward: colleague.name)
                return
            }
        }

        if !fromRoom.isEmpty, r.doors.contains(where: { $0.leadsTo.caseInsensitiveCompare(fromRoom) == .orderedSame }) {
            let entry = RoomBuilder.entrance(r, from: fromRoom)
            Adventure.standNear(&r, &t, entry)
            t.facing = Facing.toward(dx: r.width / 2 - t.x, dy: r.depth / 2 - t.y) ?? .s
            Placer.put(&r, t)
            return
        }

        if let z = Adventure.zone(from: preferredZoneText, in: r) {
            Placer.placePerson(&r, t, zone: z, allowSit: false)
            if let placed = r.thing(t.id) { t = placed }
            return
        }

        Placer.placePerson(&r, t, zone: .centre, allowSit: false)
        if let placed = r.thing(t.id) { t = placed }
    }

    /// Hard geometry invariant: a standing person (`on == nil`) can NEVER occupy the same square as a seat
    /// (`chair`, `stool`, `sofa`, `bed`, `bench`). Steps them to the nearest adjacent open cell.
    private static func enforceStandingOffSeat(_ r: inout Room, personIndex idx: Int) {
        guard r.things.indices.contains(idx) else { return }
        let person = r.things[idx]
        guard person.isPerson, person.on == nil else { return }
        let cell = Cell(x: person.x, y: person.y)
        let overlappingSeat = r.objects.first { o in
            o.on == nil && Rules.seats.contains(o.icon) && o.cells.contains(cell)
        }
        guard overlappingSeat != nil else { return }
        let free = Placer.freeCells(r, except: person.id)
        let goal = (Double(person.x) + 0.5, Double(person.y) + 0.5)
        let nonDoor = free.filter { !r.doorClear.contains($0) }
        let pool = nonDoor.isEmpty ? free : nonDoor
        if let best = pool.min(by: { Placer.cellScore($0, goal) < Placer.cellScore($1, goal) }) {
            r.things[idx].x = best.x
            r.things[idx].y = best.y
        }
    }

    // MARK: - Ground Truth Formatting (Foveated Radar, Inquiry, Trace Export)

    /// Compact (~20 token) peripheral radar lines for offscreen cast members on an active errand
    /// or currently in transit. Empty when everyone away is simply stationed elsewhere.
    static func radarLines(in a: Adventure) -> [String] {
        var lines: [String] = []
        for w in a.whereabouts {
            let name = Cards.card(for: w, in: a)?.name ?? w.name
            if case .inTransit(let from, let to, _) = w.place {
                let taskBit = (w.errand?.task.isEmpty == false) ? " (\(Fovea.clip(w.errand!.task, 55)))" : ""
                lines.append("\(name) is heading from \(from) to \(to)\(taskBit).")
            } else if let errand = w.errand, w.place?.isIn(a.location) != true {
                let colleagues = a.whereabouts.compactMap { other -> String? in
                    guard other.name.caseInsensitiveCompare(name) != .orderedSame,
                          other.place?.isIn(errand.targetRoom) == true else { return nil }
                    return Cards.card(for: other, in: a)?.name ?? other.name
                }
                let withBit = colleagues.isEmpty ? "" : " with " + colleagues.joined(separator: " and ")
                let taskBit = errand.task.isEmpty ? "" : " (\(Fovea.clip(errand.task, 55)))"
                lines.append("\(name) is in \(errand.targetRoom)\(withBit)\(taskBit).")
            }
        }
        return lines
    }

    /// Plain-English location truth for an away character, used by `Inquiry`, `Fovea`, and UI.
    static func locationDescription(for w: Whereabout, in a: Adventure) -> String {
        let place = w.place ?? inferredPlace(for: w, in: a, fallbackRoom: a.location)
        let movedNote = w.lastMovedNote.isEmpty ? "" : " (\(w.lastMovedNote))"
        switch place {
        case .inRoom(let roomName):
            if place.isIn(a.location) {
                return "here in \(roomName)"
            }
            return "in \(roomName)\(movedNote); not in this room, cannot be seen or heard"
        case .inTransit(let from, let to, _):
            return "currently on the way from \(from) to \(to) (not in this room)"
        case .offstage(let whereText):
            let loc = whereText.isEmpty ? "away from here" : whereText
            return "away (\(loc)\(movedNote.isEmpty ? "" : "; " + w.lastMovedNote)); not in this room"
        }
    }

    /// Concise Cast Map summary lines for the session Markdown export / debug trace.
    static func exportLines(in a: Adventure) -> [String] {
        var lines: [String] = []
        let playerLoc = a.location.isEmpty ? "on the move" : a.location
        if let r = a.room, let me = r.player {
            let post = me.on.flatMap { r.thing($0) }.map { "sitting on " + Fovea.bare($0.name) } ?? "standing"
            lines.append("- You: \(playerLoc) (\(post), facing \(me.facing.word(in: a.spatialFrame)))")
        } else {
            lines.append("- You: \(playerLoc)")
        }

        for c in a.cast where !c.isPlayer {
            let role = c.role.isEmpty ? "" : " (\(c.role))"
            guard let w = a.whereabouts.first(where: { matches($0, name: c.name, in: a) }) else {
                lines.append("- \(c.name)\(role): unplaced")
                continue
            }
            let place = w.place ?? inferredPlace(for: w, in: a, fallbackRoom: a.location)
            var details: [String] = []
            switch place {
            case .inRoom(let rm):
                if let roomObj = a.rooms.first(where: { $0.name.caseInsensitiveCompare(rm) == .orderedSame }),
                   let t = roomObj.named(c.name) {
                    if let seat = roomObj.thing(t.on) {
                        details.append("sitting on " + Fovea.bare(seat.name))
                    } else {
                        details.append("standing")
                    }
                    details.append("facing " + t.facing.word(in: a.spatialFrame))
                } else {
                    details.append(w.posture.rawValue)
                }
                if !w.heading.isEmpty { details.append("heading → \(w.heading)") }
                if let err = w.errand { details.append("errand: \(err.phase.rawValue)") }
                if !w.lastMovedNote.isEmpty { details.append(w.lastMovedNote) }
                lines.append("- \(c.name)\(role): \(rm) (\(details.joined(separator: ", ")))")
            case .inTransit(let from, let to, _):
                lines.append("- \(c.name)\(role): in transit (\(from) → \(to))")
            case .offstage(let whereText):
                let moved = w.lastMovedNote.isEmpty ? "" : ", \(w.lastMovedNote)"
                lines.append("- \(c.name)\(role): offstage (\(whereText)\(moved))")
            }
        }
        return lines
    }

    /// Deterministic Conservation of Characters audit (for `ReadChecks` and debugging).
    /// Returns an empty array when every invariant holds.
    static func auditConservation(in a: Adventure) -> [String] {
        var issues: [String] = []
        let meFirst = Cards.first(a.playerName).lowercased()

        // 1. Player appears in at most 1 room (and exactly 1 when current location is drawn).
        let playerRooms = a.rooms.filter { $0.player != nil }.map(\.name)
        if playerRooms.count > 1 {
            issues.append("Player appears in multiple rooms: \(playerRooms.joined(separator: ", "))")
        }

        // 2. Every physical cast member has a valid place and consistent room grid presence.
        for c in a.cast where !c.isPlayer && !c.omnipresent {
            let f = Cards.first(c.name).lowercased()
            guard !f.isEmpty, f != meFirst, f != "you" else { continue }
            guard let w = a.whereabouts.first(where: { matches($0, name: c.name, in: a) }) else {
                issues.append("\(c.name) missing from CastMap whereabouts")
                continue
            }
            guard let place = w.place else {
                issues.append("\(c.name) has nil CharacterPlace")
                continue
            }
            let drawnIn = a.rooms.filter { $0.things.contains { $0.kind == .person && $0.name.caseInsensitiveCompare(c.name) == .orderedSame } }
            switch place {
            case .inRoom(let roomName):
                let isDrawn = a.rooms.contains { $0.name.caseInsensitiveCompare(roomName) == .orderedSame }
                if isDrawn && drawnIn.count != 1 {
                    issues.append("\(c.name) is .inRoom(\(roomName)) but appears in \(drawnIn.count) room grids: \(drawnIn.map(\.name))")
                } else if isDrawn, let only = drawnIn.first, only.name.caseInsensitiveCompare(roomName) != .orderedSame {
                    issues.append("\(c.name) is .inRoom(\(roomName)) but sits on grid of \(only.name)")
                }
                if !place.isIn(a.location) && w.engaged == true {
                    issues.append("\(c.name) is engaged while in another room (\(roomName))")
                }
            case .inTransit, .offstage:
                if !drawnIn.isEmpty {
                    issues.append("\(c.name) is \(place.shortLabel) but still on room grid(s): \(drawnIn.map(\.name))")
                }
                if w.engaged == true {
                    issues.append("\(c.name) is engaged while \(place.shortLabel)")
                }
            }
        }

        // 3. No standing person overlaps a seat cell in any room.
        for r in a.rooms {
            for p in r.people where p.on == nil {
                let c = Cell(x: p.x, y: p.y)
                if let seat = r.objects.first(where: { $0.on == nil && Rules.seats.contains($0.icon) && $0.cells.contains(c) }) {
                    issues.append("\(p.name) is standing on the same cell (\(c.x),\(c.y)) as \(seat.name) in \(r.name)")
                }
            }
        }

        return issues
    }

    // MARK: - Helpers

    static func index(of name: String, in a: Adventure) -> Int? {
        a.whereabouts.firstIndex { matches($0, name: name, in: a) }
    }

    static func matches(_ w: Whereabout, name: String, in a: Adventure) -> Bool {
        if w.name.caseInsensitiveCompare(name) == .orderedSame { return true }
        if let c = Cards.card(for: w, in: a), c.name.caseInsensitiveCompare(name) == .orderedSame { return true }
        let f1 = Cards.first(w.name).lowercased(), f2 = Cards.first(name).lowercased()
        return f1.count >= 3 && f1 == f2
    }

    private static func stripArticle(_ s: String) -> String {
        for p in ["the ", "a ", "an "] where s.hasPrefix(p) {
            return String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}
