import Foundation

/// Templates for every type of room, and building a room from a template or from the model's answers.
enum RoomBuilder {
    static let types = [
        "bar", "bakery", "café", "restaurant", "dining room", "kitchen", "living room", "bedroom", "office",
        "library", "shop", "workshop", "lobby", "chapel", "train car", "hall", "corridor",
        "ship's deck", "street", "porch", "garden", "clearing", "riverbank", "open air", "other"
    ]
    static let sizes: [(String, Int, Int)] = [("small", 4, 4), ("medium", 7, 6), ("large", 10, 8), ("huge", 14, 12)]
    /// In the open air: no walls, no windows, no doors drawn (the ways on are just directions).
    static let outdoor: Set<String> = ["street", "porch", "garden", "clearing", "ship's deck", "riverbank", "open air"]

    /// One object of a template: its name, kind and zone.
    struct Piece { var name: String; var icon: String; var zone: Zone }

    /// The hand-made layout for each type: its usual size and what is always in it.
    static func template(_ type: String) -> (size: String, pieces: [Piece]) {
        func p(_ n: String, _ i: String, _ z: Zone) -> Piece { Piece(name: n, icon: i, zone: z) }
        switch type {
        case "bar":
            return ("large", [p("the bar", "bar", .wall(.north)), p("bar stool", "stool", .beside("the bar")), p("bar stool", "stool", .beside("the bar")),
                              p("a table", "table", .centre), p("a chair", "chair", .beside("a table")), p("a corner table", "table", .farCorner),
                              p("bottles", "small", .on("the bar"))])
        case "bakery":
            return ("medium", [p("the front counter", "counter", .wall(.north)), p("pastry display case", "shelf", .wall(.east)),
                               p("bread shelves", "shelf", .wall(.west)), p("the baking oven", "fireplace", .farCorner),
                               p("a small café table", "table", .window), p("a chair", "chair", .beside("a small café table")),
                               p("baskets of warm loaves", "small", .on("the front counter"))])
        case "café":
            return ("medium", [p("the counter", "counter", .wall(.north)), p("a window table", "table", .window), p("a chair", "chair", .beside("a window table")),
                               p("a centre table", "table", .centre), p("a chair", "chair", .beside("a centre table")), p("a plant", "plant", .doorCorner)])
        case "restaurant":
            return ("large", [p("the service counter", "counter", .wall(.north)),
                              p("a window table", "table", .window), p("a chair", "chair", .beside("a window table")),
                              p("a centre table", "table", .centre), p("a chair", "chair", .beside("a centre table")),
                              p("a corner table", "table", .farCorner), p("a chair", "chair", .beside("a corner table"))])
        case "dining room":
            return ("medium", [p("the dining table", "table", .centre), p("a dining chair", "chair", .beside("the dining table")),
                               p("a dining chair", "chair", .beside("the dining table")), p("a sideboard", "shelf", .wall(.north)),
                               p("a floor lamp", "lamp", .farCorner)])
        case "kitchen":
            return ("medium", [p("the stove", "fireplace", .wall(.north)), p("the kitchen table", "table", .centre), p("a chair", "chair", .beside("the kitchen table")),
                               p("a cupboard", "shelf", .wall(.east))])
        case "living room":
            return ("medium", [p("the fireplace", "fireplace", .wall(.north)), p("a sofa", "sofa", .wall(.west)),
                               p("a coffee table", "table", .centre), p("an armchair", "chair", .window),
                               p("a rug", "rug", .centre), p("a floor lamp", "lamp", .farCorner)])
        case "bedroom":
            return ("medium", [p("the bed", "bed", .wall(.north)), p("a wardrobe", "shelf", .wall(.east)), p("a chair", "chair", .window), p("a lamp", "lamp", .farCorner)])
        case "office":
            return ("medium", [p("the desk", "desk", .window), p("a chair", "chair", .beside("the desk")), p("a bookshelf", "shelf", .wall(.east)),
                               p("a lamp", "lamp", .farCorner)])
        case "library":
            return ("large", [p("tall bookshelves", "shelf", .wall(.west)), p("more bookshelves", "shelf", .wall(.east)),
                              p("a reading table", "table", .centre), p("a reading chair", "chair", .beside("a reading table")),
                              p("a desk", "desk", .wall(.north)), p("a reading lamp", "lamp", .farCorner)])
        case "shop":
            return ("medium", [p("the counter", "counter", .wall(.north)), p("shelves", "shelf", .wall(.east)), p("more shelves", "shelf", .wall(.west))])
        case "workshop":
            return ("medium", [p("the workbench", "desk", .wall(.north)), p("a work stool", "stool", .beside("the workbench")),
                               p("tool shelves", "shelf", .wall(.east)), p("wooden crates", "crate", .wall(.west)),
                               p("a work lamp", "lamp", .farCorner)])
        case "lobby":
            return ("large", [p("the front desk", "counter", .wall(.north)), p("a waiting bench", "sofa", .wall(.west)),
                              p("a side table", "table", .window), p("a chair", "chair", .beside("a side table")),
                              p("a potted plant", "plant", .doorCorner)])
        case "chapel":
            return ("large", [p("the altar table", "table", .wall(.north)), p("a wooden pew", "sofa", .wall(.west)),
                              p("another wooden pew", "sofa", .wall(.east)), p("a stone pillar", "pillar", .centre),
                              p("a tall candle stand", "lamp", .farCorner)])
        case "train car":
            return ("medium", [p("a cushioned bench", "sofa", .wall(.west)), p("another cushioned bench", "sofa", .wall(.east)),
                               p("a small window table", "table", .window), p("luggage crates", "crate", .doorCorner)])
        case "hall":
            return ("huge", [p("a long table", "table", .centre), p("a bench", "sofa", .wall(.north)), p("the fireplace", "fireplace", .wall(.east)),
                             p("a pillar", "pillar", .centre)])
        case "corridor":
            return ("small", [p("a lamp", "lamp", .farCorner)])
        case "ship's deck":
            return ("large", [p("the mast", "pillar", .centre), p("crates", "crate", .wall(.east)), p("barrels", "crate", .wall(.west))])
        case "street":
            return ("large", [p("a lamp post", "lamp", .farCorner), p("a bench", "sofa", .wall(.north))])
        case "porch":
            return ("medium", [p("a wooden bench", "sofa", .wall(.north)), p("a small table", "table", .centre),
                               p("a chair", "chair", .beside("a small table")), p("a lantern", "lamp", .farCorner)])
        case "garden":
            return ("large", [p("a bench", "sofa", .wall(.north)), p("a tree", "plant", .farCorner), p("flower beds", "plant", .doorCorner)])
        case "clearing":
            return ("large", [p("a fallen log", "sofa", .centre), p("a tree", "plant", .farCorner)])
        case "riverbank":
            return ("large", [p("a bench", "sofa", .wall(.north)), p("a lamp post", "lamp", .farCorner), p("a mooring post", "pillar", .wall(.south))])
        case "open air":
            return ("large", [])
        default:
            return ("medium", [])
        }
    }

    /// The likely type of a place from its name and description.
    static func type(for text: String) -> String {
        let w = Set(text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init))
        let table: [(String, [String])] = [
            ("bar", ["bar", "pub", "tavern", "saloon", "speakeasy", "inn", "club", "cantina"]),
            ("bakery", ["bakery", "boulangerie", "patisserie", "pastry", "pieshop"]),
            ("restaurant", ["restaurant", "bistro", "brasserie", "trattoria", "osteria", "steakhouse", "eatery"]),
            ("café", ["café", "cafe", "coffee", "tearoom", "diner"]),
            ("dining room", ["dining", "banquet", "mess", "supper"]),
            ("kitchen", ["kitchen", "galley", "scullery", "pantry"]),
            ("living room", ["living", "parlour", "parlor", "lounge", "den", "sitting", "drawing", "flat", "apartment", "cottage", "lodge"]),
            ("bedroom", ["bedroom", "bedchamber", "cabin", "quarters", "dormitory", "suite", "hotel", "bunkhouse"]),
            ("library", ["library", "bookshop", "bookstore", "archive", "reading"]),
            ("office", ["office", "study", "precinct", "lab", "laboratory", "bridge", "newsroom"]),
            ("workshop", ["workshop", "garage", "forge", "smithy", "studio", "atelier", "shed", "boathouse", "cellar", "basement", "warehouse", "barn"]),
            ("lobby", ["lobby", "foyer", "reception", "waiting", "station", "terminal", "clinic", "hospital"]),
            ("chapel", ["chapel", "church", "cathedral", "shrine", "temple", "sanctuary"]),
            ("train car", ["train", "carriage", "compartment", "coach", "tram", "trolley", "subway"]),
            ("shop", ["shop", "store", "market", "boutique", "pharmacy", "barbershop", "tailor", "florist", "grocer", "stall"]),
            ("hall", ["hall", "ballroom", "throne", "museum", "gallery", "theatre", "theater"]),
            ("corridor", ["corridor", "hallway", "passage", "tunnel", "stairs", "staircase"]),
            ("ship's deck", ["deck", "ship", "boat", "pier", "dock", "docks", "wharf", "harbour", "harbor"]),
            ("porch", ["porch", "veranda", "balcony", "patio", "terrace", "rooftop", "courtyard"]),
            ("street", ["street", "road", "avenue", "boulevard", "alley", "lane", "sidewalk", "square", "plaza", "platform", "town", "city", "village", "lot", "highway"]),
            ("garden", ["garden", "park", "yard", "orchard"]),
            ("riverbank", ["river", "riverbank", "riverside", "quay", "quayside", "embankment", "canal", "towpath"]),
            ("clearing", ["clearing", "forest", "woods", "beach", "field", "meadow", "camp", "cave", "desert", "shore", "hill", "mountain"]),
        ]
        for (t, keys) in table where !w.isDisjoint(with: keys) { return t }
        return "other"
    }

    static func size(_ word: String) -> (Int, Int) {
        let s = sizes.first { word.lowercased().contains($0.0) } ?? sizes[1]
        return (s.1, s.2)
    }

    /// A bare room of a type: walls, one door toward where the player came from, and a window.
    static func shell(name: String, type: String, size: String, from: String, crowd: Int = 0, metres: (Int, Int)? = nil) -> Room {
        var (w, d) = Self.size(size)
        // The model's own estimate of the real room, in metres, kept on a phone-sized map.
        if let m = metres, m.0 >= 2, m.1 >= 2 { (w, d) = (min(16, m.0), min(14, m.1)) }
        // A public room is never a cupboard: a bar, café, shop or hall is at least medium, and any room
        // grows until it has about four square metres for each person and piece in it.
        let roomy: Set<String> = ["bar", "bakery", "restaurant", "café", "dining room", "living room", "library", "shop", "workshop", "lobby", "chapel", "hall", "kitchen", "street", "garden", "clearing", "ship's deck", "riverbank", "open air"]
        // Only when the model gave no size of its own: a 4 m lighthouse kitchen stays 4 m.
        if metres == nil, roomy.contains(type) { w = max(w, 7); d = max(d, 6) }
        for s in sizes where w * d < crowd * 4 && s.1 * s.2 > w * d { (w, d) = (s.1, s.2); if w * d >= crowd * 4 { break } }
        var r = Room(name: name, type: type, width: w, depth: d)
        r.doors = [Opening(wall: .south, at: w / 2, leadsTo: from.isEmpty ? "outside" : from)]
        if !outdoor.contains(type), w >= 4 { r.windows = [Opening(wall: .north, at: max(0, w / 2 - 1 + (w > 6 ? 2 : 0)), width: 2)] }
        return r
    }

    /// Puts each template piece in its zone (or the nearest legal spot), logging every decision.
    static func furnish(_ r: inout Room, _ pieces: [Piece]) {
        for pc in pieces {
            guard r.objects.count < 10 else { break }
            let t = Thing(kind: .object, name: pc.name, icon: pc.icon)
            let out = Placer.place(&r, t, zone: pc.zone)
            if out.placed {
                r.log.append("place: " + pc.name + " → " + pc.zone.text)
            } else {
                Placer.fallback(&r, t, near: pc.zone)
                r.log.append("move: " + pc.name + " → " + pc.zone.text + " refused (" + out.reason + "), nearest allowed spot")
            }
        }
    }

    /// A room from its template alone (the model's answers missing or unusable).
    static func fromTemplate(name: String, about: String, from: String) -> Room {
        let ty = type(for: name + " " + about)
        let tp = template(ty)
        var r = shell(name: name, type: ty, size: tp.size, from: from)
        r.inside = about
        r.log.append("shell: " + name + " (" + ty + ", \(r.width) × \(r.depth) m, from the template)")
        furnish(&r, tp.pieces)
        return r
    }

    /// The zone an object most likely goes in when nobody said (its kind's usual place).
    static func defaultZone(_ icon: String, in r: Room) -> Zone {
        switch Rules.rule(icon).place {
        case .wall, .staffWall, .bareWall, .wallOrCorner: return .wall(.east)
        case .corner: return .farCorner
        case .open, .openFar: return .centre
        case .anywhere:
            if Rules.rule(icon).small, let s = r.objects.first(where: { Rules.surfaces.contains($0.icon) }) { return .on(s.name) }
            if Rules.seats.contains(icon) {
                // A stool goes by the bar, a chair by a table.
                let want: [String] = icon == "stool" ? ["bar", "counter", "table"] : ["table", "desk", "bar", "counter"]
                for k in want { if let s = r.objects.first(where: { $0.icon == k }) { return k == "bar" || k == "counter" ? .at(s.name) : .beside(s.name) } }
            }
            return .centre
        }
    }

    /// The square just inside a door, for someone coming in through it.
    static func entrance(_ r: Room, from: String) -> Cell {
        let door = r.doors.first { $0.leadsTo.caseInsensitiveCompare(from) == .orderedSame } ?? r.doors.first
        guard let d = door, let c = r.cells(of: d).first else { return Cell(x: r.width / 2, y: r.depth - 1) }
        let inner = r.inward(c, from: d.wall)
        return r.contains(inner) ? inner : c
    }
}

// MARK: - Keeping the grid in step with the story

extension Adventure {
    /// The room the player is in.
    var room: Room? {
        get { roomID.flatMap { id in rooms.first { $0.id == id } } }
        set {
            guard let n = newValue else { return }
            if let i = rooms.firstIndex(where: { $0.id == n.id }) { rooms[i] = n } else { rooms.append(n) }
            roomID = n.id
        }
    }

    /// Brings the grid up to date with where the story says everyone is: the player's room (laid
    /// out from its template the first time), the people in it and the things the story has shown.
    /// Positions already on the grid are kept; only what changed moves. Returns whether anything changed.
    @discardableResult
    mutating func syncGrid() -> Bool {
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.isEmpty else { return false }
        let beforeRooms = rooms
        let beforeID = roomID
        let previous = room
        // A room is drawn once, by the room builder; until then the map waits for it.
        guard let found = rooms.first(where: { $0.name.caseInsensitiveCompare(place) == .orderedSame }) else { return false }
        var r = found
        roomID = r.id
        // The player is only ever in one room.
        for i in rooms.indices where rooms[i].id != r.id && rooms[i].player != nil {
            rooms[i].things.removeAll { $0.kind == .player }
        }
        let me = playerName.isEmpty ? "You" : playerName
        var player: Thing
        if let p = r.player {
            player = p
        } else {
            player = Thing(kind: .player, name: me)
            let c = RoomBuilder.entrance(r, from: previous.map { $0.id == r.id ? "" : $0.name } ?? "")
            player.x = c.x; player.y = c.y
            player.facing = Facing.toward(dx: r.width / 2 - c.x, dy: r.depth / 2 - c.y) ?? .n
            r.things.append(player)
            r.log.append("enter: you come in")
            // "I come back in and sit on the stool again": the plan was made in the room you were
            // leaving, so the seat you named is looked for here, and you sit on it.
            let said = spot.lowercased()
            if said.hasPrefix("on ") || said.hasPrefix("in ") || said.contains("sit") {
                let taken = Set(r.people.compactMap(\.on))
                if let seat = r.objects.first(where: { o in
                    Rules.seats.contains(o.icon) && !taken.contains(o.id) && said.contains(Fovea.bare(o.name).lowercased())
                }), let k = r.index(player.id) {
                    r.things[k].x = seat.x; r.things[k].y = seat.y; r.things[k].on = seat.id
                    player = r.things[k]
                    r.log.append("move: you → on " + Fovea.bare(seat.name))
                }
            }
        }
        player.name = me
        player.holding = carrying
        player.feeling = feels
        player.doing = body
        Placer.put(&r, player)

        // The people here.
        let myFirst = Cards.first(playerName).lowercased()
        let present = whereabouts.filter { w in
            let f = Cards.first(w.name).lowercased()
            return w.here != false && !f.isEmpty && f != myFirst && f != "you"
        }
        let names = Set(present.map { (Cards.card(for: $0, in: self)?.name ?? $0.name).lowercased() })
        let gone = r.things.filter { $0.kind == .person && !names.contains($0.name.lowercased()) }
        for g in gone { r.log.append("leave: " + g.name) }
        r.things.removeAll { $0.kind == .person && !names.contains($0.name.lowercased()) }
        for w in present {
            let card = Cards.card(for: w, in: self)
            let name = card?.name ?? w.name
            guard let pl = r.player else { break }
            var t: Thing
            let isNew: Bool
            if let have = r.things.first(where: { $0.kind == .person && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                t = have; isNew = false
            } else {
                t = Thing(kind: .person, name: name); isNew = true
            }
            let wasAt = t.pastMoves.first ?? ""
            t.doing = w.doing
            t.feeling = feelings[name.lowercased()] ?? t.feeling
            if let c = card, t.backstory.isEmpty { t.backstory = c.desc + (c.privateLife.isEmpty ? "" : " Private: " + c.privateLife) }
            if !w.at.isEmpty, w.at != wasAt { t.pastMoves.insert(w.at, at: 0); t.pastMoves = Array(t.pastMoves.prefix(8)) }
            let engaged = w.engaged == true
            let behind = Cards.behindPlayer(w)
            if isNew {
                if behind {
                    let target = Cell(x: pl.x - pl.facing.dx * 2, y: pl.y - pl.facing.dy * 2)
                    Self.standNear(&r, &t, target)
                } else if engaged {
                    let target = Cell(x: pl.x + pl.facing.dx, y: pl.y + pl.facing.dy)
                    Self.standNear(&r, &t, target)
                } else if let z = Self.zone(from: w.at, in: r) {
                    Placer.placePerson(&r, t, zone: z)
                    let tid = t.id
                    t = r.things.first { $0.id == tid } ?? t
                } else {
                    Placer.placePerson(&r, t, zone: .farCorner)
                    let tid = t.id
                    t = r.things.first { $0.id == tid } ?? t
                }
                r.log.append("enter: " + name + (engaged ? ", with you" : ""))
            }
            Placer.put(&r, t)
            if engaged {
                Placer.turn(&r, t.id, toward: "you")
            }
        }
        // The player turns to whoever they are dealing with (the first of them).
        if let p = r.player, let first = present.first(where: { $0.engaged == true }) {
            let name = Cards.card(for: first, in: self)?.name ?? first.name
            Placer.turn(&r, p.id, toward: name)
        }

        // Each person is only ever in one room too: someone placed here is taken off the map of
        // every other room (a room drawn on a false move had copied the people of the last one).
        let hereNow = Set(r.people.filter { $0.kind == .person }.map { $0.name.lowercased() })
        for i in rooms.indices where rooms[i].id != r.id {
            let n = rooms[i].things.count
            rooms[i].things.removeAll { $0.kind == .person && hereNow.contains($0.name.lowercased()) }
            if rooms[i].things.count != n { rooms[i].log.append("leave: someone went to " + r.name) }
        }

        // Things the story shows are put on the map by the rebuild, which asks the model about each.
        r.log = Array(r.log.suffix(60))
        room = r
        return rooms != beforeRooms || roomID != beforeID
    }

    /// The zone a whereabouts line puts someone in ("at the bar", "by the window"), if it names one.
    static func zone(from at: String, in r: Room) -> Zone? {
        let s = at.lowercased()
        // "on the stool next to Dolores": the seat is the one by her, read off the map, not the
        // first thing called "stool" (which was your own, so you never moved).
        if let me = r.player, let p = r.people.first(where: { p in
            p.id != me.id && p.isPerson && {
                let f = p.name.split(separator: " ").first.map { String($0).lowercased() } ?? ""
                return f.count > 1 && s.range(of: "\\b(next to|beside|by|near|close to|with|across from)\\s+" + NSRegularExpression.escapedPattern(for: f) + "\\b(?!')", options: .regularExpression) != nil
            }()
        }) {
            let taken = Set(r.people.filter { $0.id != me.id }.compactMap(\.on))
            let seats = r.objects.filter { Rules.seats.contains($0.icon) && $0.id != p.on && !taken.contains($0.id) && RoomGrid.distance($0, p) <= 1.6 }
                .sorted { RoomGrid.distance($0, p) < RoomGrid.distance($1, p) }
            let wantsSeat = ["sit", "seat", "stool", "chair", "bench", "spot", "place"].contains { s.contains($0) }
            if wantsSeat, let seat = seats.first(where: { o in r.objects.filter { $0.name == o.name }.count == 1 }) { return .on(seat.name) }
            return .beside(p.name)
        }
        if let z = Zone.parse(s) {
            switch z {
            case .on(let n), .beside(let n), .behind(let n): return r.named(n) == nil ? nil : z
            default: return z
            }
        }
        for o in r.objects where !Rules.rule(o.icon).small {
            let key = o.name.lowercased().replacingOccurrences(of: "the ", with: "")
            if s.contains(key) || s.contains(o.icon) {
                if s.contains("behind"), Rules.staffed.contains(o.icon) { return .behind(o.name) }
                if Rules.seats.contains(o.icon), s.contains("on") || s.contains("sit") { return .on(o.name) }
                if Rules.surfaces.contains(o.icon) { return .at(o.name) }
                return .beside(o.name)
            }
        }
        return nil
    }

    /// Stands someone on the free square nearest a target square.
    static func standNear(_ r: inout Room, _ t: inout Thing, _ target: Cell) {
        let free = Placer.freeCells(r, except: t.id).filter { !r.doorClear.contains($0) }
        let pool = free.isEmpty ? Placer.freeCells(r, except: t.id) : free
        let goal = (Double(target.x) + 0.5, Double(target.y) + 0.5)
        if let c = pool.min(by: { Placer.cellScore($0, goal) < Placer.cellScore($1, goal) }) { t.x = c.x; t.y = c.y; t.on = nil }
    }
}
