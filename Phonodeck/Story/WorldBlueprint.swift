import Foundation

/// Global calendar & navigation settings for a story world.
struct WorldClockConfig: Codable, Hashable, Sendable {
    /// Human-readable starting date or era watch (e.g. "November 5, 1916", "Ship's Night Watch, 2342").
    var startDate: String = ""
    /// Starting minute of day (0...1439), e.g. 21*60 + 15 = 1275 (9:15 PM).
    var startMinute: Int = 20 * 60
    /// Whether walls/directions read as compass (north/south/east/west) or shipboard (forward/aft/starboard/port).
    var spatialFrame: SpatialFrame = .compass

    enum CodingKeys: String, CodingKey {
        case startDate, startMinute, spatialFrame
    }

    init(startDate: String = "", startMinute: Int = 20 * 60, spatialFrame: SpatialFrame = .compass) {
        self.startDate = startDate
        self.startMinute = max(0, startMinute)
        self.spatialFrame = spatialFrame
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startDate = (try? c.decodeIfPresent(String.self, forKey: .startDate)) ?? ""
        if let m = try? c.decodeIfPresent(Int.self, forKey: .startMinute) {
            startMinute = max(0, m)
        } else if let s = try? c.decodeIfPresent(String.self, forKey: .startMinute),
                  let parsed = Self.parseClockString(s) {
            startMinute = parsed
        } else {
            startMinute = 20 * 60
        }
        if let f = try? c.decodeIfPresent(SpatialFrame.self, forKey: .spatialFrame) {
            spatialFrame = f
        } else if let raw = try? c.decodeIfPresent(String.self, forKey: .spatialFrame),
                  raw.lowercased().contains("ship") {
            spatialFrame = .shipboard
        } else {
            spatialFrame = .compass
        }
    }

    /// Formats the global date + day rollover + 12-hour time for a monotonic `Adventure.clock`.
    func formattedDateTime(clock: Int?) -> String {
        let now = clock ?? startMinute
        let startDay = startMinute / 1440
        let curDay = now / 1440
        let dayDiff = max(0, curDay - startDay)
        let timeStr = Continuity.clockText(now)
        let datePart = startDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if datePart.isEmpty {
            return dayDiff > 0 ? "Day \(dayDiff + 1) · \(timeStr)" : timeStr
        }
        if dayDiff > 0 {
            return "\(datePart) (Day \(dayDiff + 1)) · \(timeStr)"
        }
        return "\(datePart) · \(timeStr)"
    }

    /// Tolerant parser for "21:15", "9:15 PM", or plain integer minutes (no regex).
    static func parseClockString(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let pure = Int(trimmed) { return max(0, pure) }
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let hStr = trimmed[..<colon].filter(\.isNumber)
        let after = trimmed[trimmed.index(after: colon)...]
        let mStr = after.prefix(while: { $0.isNumber || $0 == " " }).filter(\.isNumber)
        guard var h = Int(hStr), let m = Int(mStr), h >= 0, h <= 24, m >= 0, m < 60 else { return nil }
        let isPM = trimmed.contains("pm")
        let isAM = trimmed.contains("am")
        if isPM && h < 12 { h += 12 }
        if isAM && h == 12 { h = 0 }
        return h * 60 + m
    }
}

/// A timed or prerequisite-gated world event on the global clock (supports sequential chains).
/// Unfired non-deadline events stay completely hidden from characters until the turn they fire.
struct ScheduledEvent: Codable, Hashable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    /// Short human-readable headline (e.g. "Storm lightning surge", "05:30 creeping barrage opens").
    var title: String = ""
    /// Minutes after `startMinute` (or after `requiresFlag` is set, when `requiresFlag` is non-empty; 0 = fires immediately upon prerequisite).
    var offsetMinutes: Int = 15
    /// Resolved absolute story-clock minute (same scale as `Adventure.clock`); nil while waiting on `requiresFlag`.
    var triggerAt: Int? = nil
    /// Vivid 1-sentence director instruction injected ONLY on the turn the event fires.
    var whatHappens: String = ""
    /// Optional world flag (from a resolved pole, trigger, or earlier event) required before this event arms/fires.
    var requiresFlag: String = ""
    /// Optional world flag set automatically when this event fires (unlocks downstream sequential events or triggers).
    var setsFlag: String = ""
    /// Optional world flag (e.g. "mission_resolved", "barrage_shifted") that cancels this event.
    var cancelIfFlag: String = ""
    /// When true, also drives the primary ticking countdown banner in the Director's Ledger (publicly known in-world).
    var isPrimaryDeadline: Bool = false
    /// Runtime state (always reset to false on `.phonodeck` export).
    var fired: Bool = false
    var cancelled: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, title, offsetMinutes, triggerAt, whatHappens, requiresFlag, setsFlag, cancelIfFlag, isPrimaryDeadline, fired, cancelled
    }

    init(
        id: String = UUID().uuidString,
        title: String = "",
        offsetMinutes: Int = 15,
        triggerAt: Int? = nil,
        whatHappens: String = "",
        requiresFlag: String = "",
        setsFlag: String = "",
        cancelIfFlag: String = "",
        isPrimaryDeadline: Bool = false,
        fired: Bool = false,
        cancelled: Bool = false
    ) {
        self.id = id
        self.title = title
        self.offsetMinutes = max(0, offsetMinutes)
        self.triggerAt = triggerAt
        self.whatHappens = whatHappens
        self.requiresFlag = requiresFlag
        self.setsFlag = setsFlag
        self.cancelIfFlag = cancelIfFlag
        self.isPrimaryDeadline = isPrimaryDeadline
        self.fired = fired
        self.cancelled = cancelled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        offsetMinutes = max(0, (try? c.decodeIfPresent(Int.self, forKey: .offsetMinutes)) ?? 15)
        triggerAt = try? c.decodeIfPresent(Int.self, forKey: .triggerAt)
        whatHappens = (try? c.decodeIfPresent(String.self, forKey: .whatHappens)) ?? ""
        requiresFlag = (try? c.decodeIfPresent(String.self, forKey: .requiresFlag)) ?? ""
        setsFlag = (try? c.decodeIfPresent(String.self, forKey: .setsFlag)) ?? ""
        cancelIfFlag = (try? c.decodeIfPresent(String.self, forKey: .cancelIfFlag)) ?? ""
        isPrimaryDeadline = (try? c.decodeIfPresent(Bool.self, forKey: .isPrimaryDeadline)) ?? false
        fired = (try? c.decodeIfPresent(Bool.self, forKey: .fired)) ?? false
        cancelled = (try? c.decodeIfPresent(Bool.self, forKey: .cancelled)) ?? false
    }

    func resolvedTriggerAt(baseClock: Int?) -> Int? {
        if let triggerAt { return triggerAt }
        guard let baseClock else { return nil }
        return baseClock + max(0, offsetMinutes)
    }

    func resetForExport() -> ScheduledEvent {
        var copy = self
        copy.triggerAt = nil
        copy.fired = false
        copy.cancelled = false
        return copy
    }
}

/// A directed relationship / alliance edge between two characters (or a character and "You").
struct RelationshipEdge: Codable, Hashable, Identifiable, Sendable {
    enum Stance: String, Codable, CaseIterable, Sendable {
        case allied
        case warm
        case neutral
        case wary
        case rival

        var label: String {
            switch self {
            case .allied: return "Allied"
            case .warm: return "Warm"
            case .neutral: return "Neutral"
            case .wary: return "Wary"
            case .rival: return "Rival"
            }
        }

        var defaultTrust: Int {
            switch self {
            case .allied: return 2
            case .warm: return 1
            case .neutral: return 0
            case .wary: return -1
            case .rival: return -2
            }
        }

        static func fromTrust(_ t: Int) -> Stance {
            switch t {
            case 2...: return .allied
            case 1: return .warm
            case 0: return .neutral
            case -1: return .wary
            default: return .rival
            }
        }
    }

    var id: String = UUID().uuidString
    var from: String = ""
    var to: String = ""
    var stance: Stance = .neutral
    var trust: Int = 0
    var note: String = ""

    enum CodingKeys: String, CodingKey {
        case id, from, to, stance, trust, note
    }

    init(
        id: String = UUID().uuidString,
        from: String = "",
        to: String = "",
        stance: Stance = .neutral,
        trust: Int? = nil,
        note: String = ""
    ) {
        self.id = id
        self.from = from
        self.to = to
        self.stance = stance
        self.trust = max(-2, min(2, trust ?? stance.defaultTrust))
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        from = (try? c.decodeIfPresent(String.self, forKey: .from)) ?? ""
        to = (try? c.decodeIfPresent(String.self, forKey: .to)) ?? ""
        if let st = try? c.decodeIfPresent(Stance.self, forKey: .stance) {
            stance = st
        } else if let raw = try? c.decodeIfPresent(String.self, forKey: .stance)?.lowercased() {
            stance = Stance(rawValue: raw) ?? (raw.contains("ally") ? .allied : (raw.contains("hostil") || raw.contains("enemy") ? .rival : .neutral))
        } else {
            stance = .neutral
        }
        let rawTrust = (try? c.decodeIfPresent(Int.self, forKey: .trust)) ?? stance.defaultTrust
        trust = max(-2, min(2, rawTrust))
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
    }

    mutating func shift(delta: Int, reason: String = "") {
        trust = max(-2, min(2, trust + delta))
        stance = Stance.fromTrust(trust)
        let clean = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { note = String(clean.prefix(110)) }
    }
}

/// Epistemic fact ledger entry: tracks who knows a specific truth and who does NOT know it yet.
struct KnowledgeFact: Codable, Hashable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    /// Concrete truth in 1 short sentence.
    var fact: String = ""
    /// Character names (and/or "You") who currently know this fact.
    var knownBy: [String] = []
    /// When true, characters NOT in `knownBy` are explicitly guarded from pretending to know it.
    var secret: Bool = true

    enum CodingKeys: String, CodingKey {
        case id, fact, knownBy, secret
    }

    init(id: String = UUID().uuidString, fact: String = "", knownBy: [String] = [], secret: Bool = true) {
        self.id = id
        self.fact = fact
        self.knownBy = knownBy
        self.secret = secret
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        fact = (try? c.decodeIfPresent(String.self, forKey: .fact)) ?? ""
        knownBy = (try? c.decodeIfPresent([String].self, forKey: .knownBy)) ?? []
        secret = (try? c.decodeIfPresent(Bool.self, forKey: .secret)) ?? true
    }

    func isKnown(by person: String) -> Bool {
        let p = person.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return false }
        let pFirst = Cards.first(p).lowercased()
        let pLow = p.lowercased()
        return knownBy.contains { entry in
            let e = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            if e.caseInsensitiveCompare(p) == .orderedSame { return true }
            if pLow == "you" || pLow == "player" {
                return e.lowercased() == "you" || e.lowercased() == "player"
            }
            let eFirst = Cards.first(e).lowercased()
            return !pFirst.isEmpty && pFirst == eFirst
        }
    }

    @discardableResult
    mutating func share(with people: [String]) -> [String] {
        var added: [String] = []
        for p in people {
            let clean = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !isKnown(by: clean) else { continue }
            knownBy.append(clean)
            added.append(clean)
        }
        return added
    }
}

/// Declarative reactive NPC rule / standing order evaluated deterministically by Swift,
/// then performed organically by the LLM when triggered (e.g. a guard blocking a doorway).
struct WorldTrigger: Codable, Hashable, Identifiable, Sendable {
    enum When: String, Codable, CaseIterable, Sendable {
        case approachesExit = "approaches_exit"
        case entersRoom = "enters_room"
        case mentionsTopic = "mentions_topic"
        case takesItem = "takes_item"
        case onFirstMeet = "on_first_meet"

        var label: String {
            switch self {
            case .approachesExit: return "Approaches Exit / Room"
            case .entersRoom: return "Enters Room"
            case .mentionsTopic: return "Mentions Topic"
            case .takesItem: return "Takes Item"
            case .onFirstMeet: return "First Meet with NPC"
            }
        }
    }

    var id: String = UUID().uuidString
    var title: String = ""
    var when: When = .approachesExit
    /// Destination room/exit, room name, topic phrase, or item name that fires this rule.
    var target: String = ""
    /// Optional NPC who must be present in the current room to act on this trigger.
    var actor: String = ""
    /// Optional room constraint (empty = any room).
    var requiresRoom: String = ""
    /// Optional item the player must NOT be carrying for the trigger to fire (e.g. "brass pass").
    var lacksItem: String = ""
    /// Optional world flag that must already be set.
    var requiresFlag: String = ""
    /// Optional world flag that disables this trigger once set (e.g. "guard_convinced", "barrage_shifted").
    var unlessFlag: String = ""
    /// Hard invariant: when `when == .approachesExit`, keeps the player in the current room so the NPC intercepts them.
    var blocksExit: Bool = false
    /// Optional world flag to set when this trigger fires.
    var setsFlag: String = ""
    /// 1-sentence stage direction injected into the storyteller's `events` ONLY on the turn it fires.
    var directive: String = ""
    /// If true, fires once and disarms. Set false for standing guards that keep blocking until cleared.
    var oneShot: Bool = true
    var fired: Bool = false
    var enabled: Bool = true

    enum CodingKeys: String, CodingKey {
        case id, title, when, target, actor, requiresRoom, lacksItem, requiresFlag, unlessFlag, blocksExit, setsFlag, directive, oneShot, fired, enabled
    }

    init(
        id: String = UUID().uuidString,
        title: String = "",
        when: When = .approachesExit,
        target: String = "",
        actor: String = "",
        requiresRoom: String = "",
        lacksItem: String = "",
        requiresFlag: String = "",
        unlessFlag: String = "",
        blocksExit: Bool = false,
        setsFlag: String = "",
        directive: String = "",
        oneShot: Bool = true,
        fired: Bool = false,
        enabled: Bool = true
    ) {
        self.id = id
        self.title = title
        self.when = when
        self.target = target
        self.actor = actor
        self.requiresRoom = requiresRoom
        self.lacksItem = lacksItem
        self.requiresFlag = requiresFlag
        self.unlessFlag = unlessFlag
        self.blocksExit = blocksExit
        self.setsFlag = setsFlag
        self.directive = directive
        self.oneShot = oneShot
        self.fired = fired
        self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        if let w = try? c.decodeIfPresent(When.self, forKey: .when) {
            when = w
        } else if let raw = try? c.decodeIfPresent(String.self, forKey: .when)?.lowercased() {
            if raw.contains("enter") { when = .entersRoom }
            else if raw.contains("topic") || raw.contains("mention") || raw.contains("say") { when = .mentionsTopic }
            else if raw.contains("item") || raw.contains("take") || raw.contains("pick") { when = .takesItem }
            else if raw.contains("meet") { when = .onFirstMeet }
            else { when = .approachesExit }
        } else {
            when = .approachesExit
        }
        target = (try? c.decodeIfPresent(String.self, forKey: .target)) ?? ""
        actor = (try? c.decodeIfPresent(String.self, forKey: .actor)) ?? ""
        requiresRoom = (try? c.decodeIfPresent(String.self, forKey: .requiresRoom)) ?? ""
        lacksItem = (try? c.decodeIfPresent(String.self, forKey: .lacksItem)) ?? ""
        requiresFlag = (try? c.decodeIfPresent(String.self, forKey: .requiresFlag)) ?? ""
        unlessFlag = (try? c.decodeIfPresent(String.self, forKey: .unlessFlag)) ?? ""
        blocksExit = (try? c.decodeIfPresent(Bool.self, forKey: .blocksExit)) ?? false
        setsFlag = (try? c.decodeIfPresent(String.self, forKey: .setsFlag)) ?? ""
        directive = (try? c.decodeIfPresent(String.self, forKey: .directive)) ?? ""
        oneShot = (try? c.decodeIfPresent(Bool.self, forKey: .oneShot)) ?? true
        fired = (try? c.decodeIfPresent(Bool.self, forKey: .fired)) ?? false
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }

    func resetForExport() -> WorldTrigger {
        var copy = self
        copy.fired = false
        copy.enabled = true
        return copy
    }
}

/// Portable, human- and LLM-friendly room layout specification carried inside `.phonodeck` files (`format: 4`).
/// Compiles deterministically via `Placer` into a ready-to-play `Room` grid (`built = true`) so custom
/// and AI-authored stories launch in ~3 seconds without waiting for on-device room generation.
struct RoomSpec: Codable, Hashable, Identifiable, Sendable {
    struct DoorSpec: Codable, Hashable, Identifiable, Sendable {
        var id: String = UUID().uuidString
        var wall: Wall = .north
        var leadsTo: String = ""
        /// Optional explicit cell slot along `wall` (set when dragged/tapped in the 2D Room Editor; nil = auto-spaced).
        var at: Int? = nil

        enum CodingKeys: String, CodingKey { case id, wall, leadsTo, at }

        init(id: String = UUID().uuidString, wall: Wall = .north, leadsTo: String = "", at: Int? = nil) {
            self.id = id
            self.wall = wall
            self.leadsTo = leadsTo
            self.at = at
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            wall = RoomSpec.parseWall((try? c.decodeIfPresent(String.self, forKey: .wall)) ?? "north")
            leadsTo = (try? c.decodeIfPresent(String.self, forKey: .leadsTo)) ?? ""
            at = try? c.decodeIfPresent(Int.self, forKey: .at)
        }
    }

    struct WindowSpec: Codable, Hashable, Identifiable, Sendable {
        var id: String = UUID().uuidString
        var wall: Wall = .east
        var view: String = ""
        /// Optional explicit cell slot along `wall` (set in the 2D Room Editor; nil = auto-spaced).
        var at: Int? = nil

        enum CodingKeys: String, CodingKey { case id, wall, view, at }

        init(id: String = UUID().uuidString, wall: Wall = .east, view: String = "", at: Int? = nil) {
            self.id = id
            self.wall = wall
            self.view = view
            self.at = at
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            wall = RoomSpec.parseWall((try? c.decodeIfPresent(String.self, forKey: .wall)) ?? "east")
            view = (try? c.decodeIfPresent(String.self, forKey: .view)) ?? ""
            at = try? c.decodeIfPresent(Int.self, forKey: .at)
        }
    }

    struct ObjectSpec: Codable, Hashable, Identifiable, Sendable {
        var id: String = UUID().uuidString
        var name: String = ""
        /// Matches `Rules` icon keys ("bar", "counter", "table", "chair", "stool", "sofa", "bench",
        /// "bed", "desk", "shelf", "fireplace", "piano", "crate", "plant", "lamp", "rug", "pillar", "stairs", "small").
        /// Inferred automatically from `name` if empty.
        var icon: String = ""
        /// Human zone string ("by the north wall", "the centre", "a far corner", "near the window", "on the desk", "beside the bar").
        var zone: String = "the centre"
        /// Optional explicit grid cell override from the 2D Room Editor or detailed LLM layout (nil = auto-placed from `zone`).
        var x: Int? = nil
        var y: Int? = nil
        /// Optional explicit width/depth in 1m cells (nil = default footprint for `icon`).
        var w: Int? = nil
        var d: Int? = nil
        /// Optional close-inspection note or exact readable inscription surfaced verbatim when examined.
        var details: String = ""

        enum CodingKeys: String, CodingKey { case id, name, icon, zone, x, y, w, d, details, reads, inscription }

        init(id: String = UUID().uuidString, name: String = "", icon: String = "", zone: String = "the centre", x: Int? = nil, y: Int? = nil, w: Int? = nil, d: Int? = nil, details: String = "") {
            self.id = id
            self.name = name
            self.icon = icon
            self.zone = zone
            self.x = x
            self.y = y
            self.w = w
            self.d = d
            self.details = details
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            icon = (try? c.decodeIfPresent(String.self, forKey: .icon)) ?? ""
            zone = (try? c.decodeIfPresent(String.self, forKey: .zone)).flatMap { $0.isEmpty ? nil : $0 } ?? "the centre"
            x = try? c.decodeIfPresent(Int.self, forKey: .x)
            y = try? c.decodeIfPresent(Int.self, forKey: .y)
            w = try? c.decodeIfPresent(Int.self, forKey: .w)
            d = try? c.decodeIfPresent(Int.self, forKey: .d)
            details = (try? c.decodeIfPresent(String.self, forKey: .details))
                ?? (try? c.decodeIfPresent(String.self, forKey: .reads))
                ?? (try? c.decodeIfPresent(String.self, forKey: .inscription))
                ?? ""
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(name, forKey: .name)
            try c.encode(icon, forKey: .icon)
            try c.encode(zone, forKey: .zone)
            try c.encodeIfPresent(x, forKey: .x)
            try c.encodeIfPresent(y, forKey: .y)
            try c.encodeIfPresent(w, forKey: .w)
            try c.encodeIfPresent(d, forKey: .d)
            if !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try c.encode(details, forKey: .details)
            }
        }
    }

    struct PersonPlacement: Codable, Hashable, Identifiable, Sendable {
        var id: String = UUID().uuidString
        var name: String = ""
        /// Human zone ("behind the bar", "on the armchair", "at the console", "near the window", "the centre").
        var zone: String = "the centre"
        /// Optional facing target ("you", "the door", an object/person name, or compass/shipboard direction).
        var facing: String = ""
        var doing: String = ""
        var holding: [String] = []
        /// Optional explicit grid cell override from the 2D Room Editor (nil = auto-placed from `zone`).
        var x: Int? = nil
        var y: Int? = nil

        enum CodingKeys: String, CodingKey { case id, name, zone, facing, doing, holding, x, y }

        init(
            id: String = UUID().uuidString,
            name: String = "",
            zone: String = "the centre",
            facing: String = "",
            doing: String = "",
            holding: [String] = [],
            x: Int? = nil,
            y: Int? = nil
        ) {
            self.id = id
            self.name = name
            self.zone = zone
            self.facing = facing
            self.doing = doing
            self.holding = holding
            self.x = x
            self.y = y
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            zone = (try? c.decodeIfPresent(String.self, forKey: .zone)).flatMap { $0.isEmpty ? nil : $0 } ?? "the centre"
            facing = (try? c.decodeIfPresent(String.self, forKey: .facing)) ?? ""
            doing = (try? c.decodeIfPresent(String.self, forKey: .doing)) ?? ""
            holding = (try? c.decodeIfPresent([String].self, forKey: .holding)) ?? []
            x = try? c.decodeIfPresent(Int.self, forKey: .x)
            y = try? c.decodeIfPresent(Int.self, forKey: .y)
        }
    }

    static let availableIcons: [String] = [
        "table", "chair", "stool", "sofa", "bench", "desk", "bar", "counter",
        "shelf", "bed", "fireplace", "piano", "lamp", "plant", "rug", "crate", "pillar", "stairs", "small"
    ]

    var id: String = UUID().uuidString
    var name: String = ""
    var type: String = "room"
    var width: Int = 8
    var depth: Int = 6
    var description: String = ""
    var inside: String = ""
    var outside: String = ""
    var ambience: String = ""
    var doors: [DoorSpec] = []
    var windows: [WindowSpec] = []
    var objects: [ObjectSpec] = []
    var isStartingRoom: Bool = false
    var playerZone: String = "the corner by the door"
    var playerFacing: String = ""
    var playerDoing: String = ""
    var playerX: Int? = nil
    var playerY: Int? = nil
    var people: [PersonPlacement] = []

    enum CodingKeys: String, CodingKey {
        case id, name, type, width, depth, description, inside, outside, ambience, doors, windows, objects, isStartingRoom, playerZone, playerFacing, playerDoing, playerX, playerY, people
    }

    init(
        id: String = UUID().uuidString,
        name: String = "",
        type: String = "room",
        width: Int = 8,
        depth: Int = 6,
        description: String = "",
        inside: String = "",
        outside: String = "",
        ambience: String = "",
        doors: [DoorSpec] = [],
        windows: [WindowSpec] = [],
        objects: [ObjectSpec] = [],
        isStartingRoom: Bool = false,
        playerZone: String = "the corner by the door",
        playerFacing: String = "",
        playerDoing: String = "",
        playerX: Int? = nil,
        playerY: Int? = nil,
        people: [PersonPlacement] = []
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.width = max(5, min(14, width))
        self.depth = max(4, min(12, depth))
        self.description = description
        self.inside = inside
        self.outside = outside
        self.ambience = ambience
        self.doors = doors
        self.windows = windows
        self.objects = objects
        self.isStartingRoom = isStartingRoom
        self.playerZone = playerZone
        self.playerFacing = playerFacing
        self.playerDoing = playerDoing
        self.playerX = playerX
        self.playerY = playerY
        self.people = people
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        type = (try? c.decodeIfPresent(String.self, forKey: .type)).flatMap { $0.isEmpty ? nil : $0 } ?? "room"
        width = max(5, min(14, (try? c.decodeIfPresent(Int.self, forKey: .width)) ?? 8))
        depth = max(4, min(12, (try? c.decodeIfPresent(Int.self, forKey: .depth)) ?? 6))
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        inside = (try? c.decodeIfPresent(String.self, forKey: .inside)) ?? ""
        outside = (try? c.decodeIfPresent(String.self, forKey: .outside)) ?? ""
        ambience = (try? c.decodeIfPresent(String.self, forKey: .ambience)) ?? ""
        doors = (try? c.decodeIfPresent([DoorSpec].self, forKey: .doors)) ?? []
        windows = (try? c.decodeIfPresent([WindowSpec].self, forKey: .windows)) ?? []
        objects = (try? c.decodeIfPresent([ObjectSpec].self, forKey: .objects)) ?? []
        isStartingRoom = (try? c.decodeIfPresent(Bool.self, forKey: .isStartingRoom)) ?? false
        playerZone = (try? c.decodeIfPresent(String.self, forKey: .playerZone)).flatMap { $0.isEmpty ? nil : $0 } ?? "the corner by the door"
        playerFacing = (try? c.decodeIfPresent(String.self, forKey: .playerFacing)) ?? ""
        playerDoing = (try? c.decodeIfPresent(String.self, forKey: .playerDoing)) ?? ""
        playerX = try? c.decodeIfPresent(Int.self, forKey: .playerX)
        playerY = try? c.decodeIfPresent(Int.self, forKey: .playerY)
        people = (try? c.decodeIfPresent([PersonPlacement].self, forKey: .people)) ?? []
    }

    /// Parses both compass ("north/south/east/west") and shipboard ("forward/aft/starboard/port") wall labels.
    static func parseWall(_ raw: String) -> Wall {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.contains("south") || s.contains("aft") { return .south }
        if s.contains("east") || s.contains("starboard") { return .east }
        if s.contains("west") || s.contains("port") { return .west }
        return .north
    }

    /// Normalizes shipboard zone words into canonical `Zone` strings so `Zone.parse` handles both frames cleanly.
    static func parseZone(_ raw: String) -> Zone {
        let normalized = raw
            .replacingOccurrences(of: "forward", with: "north", options: .caseInsensitive)
            .replacingOccurrences(of: "aft", with: "south", options: .caseInsensitive)
            .replacingOccurrences(of: "starboard", with: "east", options: .caseInsensitive)
            .replacingOccurrences(of: "port", with: "west", options: .caseInsensitive)
        return Zone.parse(normalized) ?? .centre
    }

    static func parseFacingWord(_ raw: String) -> Facing? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch s {
        case "north", "n", "forward", "fwd": return .n
        case "south", "s", "aft": return .s
        case "east", "e", "starboard", "stbd": return .e
        case "west", "w", "port": return .w
        case "north-east", "northeast", "ne", "forward-starboard": return .ne
        case "south-east", "southeast", "se", "aft-starboard": return .se
        case "south-west", "southwest", "sw", "aft-port": return .sw
        case "north-west", "northwest", "nw", "forward-port": return .nw
        default: return nil
        }
    }

    /// Compiles this portable `RoomSpec` deterministically into a collision-free, ready-to-play `Room` grid (`built = true`).
    func compile(
        playerName: String = "You",
        includePlayer: Bool = false,
        castSheets: [WorldDossier.CharacterSheet] = []
    ) -> Room {
        let w = max(5, min(14, width))
        let d = max(4, min(12, depth))
        var room = Room(
            name: name.isEmpty ? "Room" : name,
            type: type.isEmpty ? "other" : type,
            width: w,
            depth: d,
            inside: inside.isEmpty ? description : inside,
            outside: outside,
            sound: ambience,
            doors: [],
            windows: [],
            things: [],
            log: ["compiled from blueprint"],
            built: true
        )

        // 1. Place doors & windows (honoring any explicit Room Editor `at` slot first, auto-spacing the rest).
        var usedByWall: [Wall: Set<Int>] = [:]
        func wallSpan(_ wall: Wall) -> Int {
            (wall == .north || wall == .south) ? w : d
        }
        // Pre-reserve explicit slots so auto-placed openings never collide with manually positioned ones.
        for ds in doors {
            if let explicit = ds.at {
                let slot = max(0, min(wallSpan(ds.wall) - 1, explicit))
                usedByWall[ds.wall, default: []].insert(slot)
            }
        }
        for ws in windows {
            let winW = wallSpan(ws.wall) >= 6 ? 2 : 1
            if let explicit = ws.at {
                let slot = max(0, min(wallSpan(ws.wall) - winW, explicit))
                for x in slot..<(slot + winW) { usedByWall[ws.wall, default: []].insert(x) }
            }
        }
        func pickWallSlot(_ wall: Wall, width spanWidth: Int) -> Int {
            let maxSpan = wallSpan(wall)
            let used = usedByWall[wall] ?? []
            let preferred = max(1, (maxSpan - spanWidth) / 2)
            var candidates: [Int] = [preferred]
            for offset in 1..<maxSpan {
                if preferred - offset >= 1 { candidates.append(preferred - offset) }
                if preferred + offset <= max(1, maxSpan - spanWidth - 1) { candidates.append(preferred + offset) }
            }
            for c in candidates {
                let range = c..<(c + spanWidth)
                if range.allSatisfy({ !used.contains($0) && $0 >= 0 && $0 < maxSpan }) {
                    for x in range { usedByWall[wall, default: []].insert(x) }
                    return c
                }
            }
            return min(preferred, max(0, maxSpan - spanWidth))
        }

        for ds in doors {
            let at = ds.at.map { max(0, min(wallSpan(ds.wall) - 1, $0)) } ?? pickWallSlot(ds.wall, width: 1)
            room.doors.append(Opening(wall: ds.wall, at: at, width: 1, leadsTo: ds.leadsTo))
        }
        for ws in windows {
            let winW = wallSpan(ws.wall) >= 6 ? 2 : 1
            let at = ws.at.map { max(0, min(wallSpan(ws.wall) - winW, $0)) } ?? pickWallSlot(ws.wall, width: winW)
            room.windows.append(Opening(wall: ws.wall, at: at, width: winW, view: ws.view))
        }

        // 2. Place large furniture first, then small tabletop props so `"on <surface>"` finds its parent.
        let resolvedObjs: [(spec: ObjectSpec, icon: String, rule: Rule)] = objects.compactMap { o in
            let cleanName = o.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else { return nil }
            let ic = o.icon.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let finalIcon = ic.isEmpty ? Rules.icon(for: cleanName) : ic
            return (o, finalIcon, Rules.rule(finalIcon))
        }
        let largeObjs = resolvedObjs.filter { !$0.rule.small }
        let smallObjs = resolvedObjs.filter { $0.rule.small }
        for item in largeObjs + smallObjs {
            let objW = item.spec.w.map { max(1, min(6, $0)) } ?? item.rule.w
            let objD = item.spec.d.map { max(1, min(6, $0)) } ?? item.rule.d
            var t = Thing(
                kind: .object,
                name: item.spec.name,
                icon: item.icon,
                w: objW,
                d: objD,
                blocks: item.rule.blocks
            )
            let cleanDetails = item.spec.details.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanDetails.isEmpty { t.details = cleanDetails }
            if let ex = item.spec.x, let ey = item.spec.y {
                let tw = max(1, t.w)
                let td = max(1, t.d)
                t.x = max(0, min(w - tw, ex))
                t.y = max(0, min(d - td, ey))
                if item.rule.small {
                    let cell = Cell(x: t.x, y: t.y)
                    if let surface = room.objects.first(where: { $0.on == nil && Rules.surfaces.contains($0.icon) && $0.cells.contains(cell) }) {
                        t.on = surface.id
                    }
                }
                room.things.append(t)
            } else {
                let z = Self.parseZone(item.spec.zone)
                if !Placer.place(&room, t, zone: z).placed {
                    // Never drop authored furniture silently when a zone conflicts with a placement rule (e.g. a bed in "the centre").
                    Placer.fallback(&room, t, near: z)
                }
            }
        }

        func seatAt(_ x: Int, _ y: Int) -> UUID? {
            let c = Cell(x: x, y: y)
            let takenSeats = Set(room.people.compactMap(\.on))
            return room.objects.first { o in
                o.on == nil && Rules.seats.contains(o.icon) && !takenSeats.contains(o.id) && o.cells.contains(c)
            }?.id
        }

        // 3. Place the player (if starting room).
        var playerID: UUID? = nil
        if includePlayer {
            var me = Thing(kind: .player, name: playerName.isEmpty ? "You" : playerName, icon: "")
            me.doing = playerDoing
            if let px = playerX, let py = playerY {
                me.x = max(0, min(w - 1, px))
                me.y = max(0, min(d - 1, py))
                me.on = seatAt(me.x, me.y)
                room.things.append(me)
            } else {
                _ = Placer.placePerson(&room, me, zone: Self.parseZone(playerZone), allowSit: true)
            }
            playerID = me.id
        }

        // 4. Place explicitly listed people + any CharacterSheet assigned to this room not already listed.
        var placedPeople: [(id: UUID, facing: String)] = []
        var placedLower = Set<String>()
        func addNPC(name npcName: String, zone: String, facing: String, doing: String, holding: [String], x: Int?, y: Int?) {
            let clean = npcName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, placedLower.insert(clean.lowercased()).inserted else { return }
            let sheet = castSheets.first {
                $0.name.caseInsensitiveCompare(clean) == .orderedSame
                    || Cards.first($0.name).caseInsensitiveCompare(Cards.first(clean)) == .orderedSame
            }
            if sheet?.isOmnipresent == true { return }
            var npc = Thing(kind: .person, name: sheet?.name.isEmpty == false ? sheet!.name : clean, icon: "")
            npc.wearing = sheet?.wears ?? ""
            npc.doing = doing.isEmpty ? (sheet?.wants ?? "") : doing
            npc.holding = holding
            if let px = x, let py = y {
                npc.x = max(0, min(w - 1, px))
                npc.y = max(0, min(d - 1, py))
                npc.on = seatAt(npc.x, npc.y)
                room.things.append(npc)
            } else {
                _ = Placer.placePerson(&room, npc, zone: Self.parseZone(zone), allowSit: true)
            }
            placedPeople.append((npc.id, facing))
        }

        for p in people {
            addNPC(name: p.name, zone: p.zone, facing: p.facing, doing: p.doing, holding: p.holding, x: p.x, y: p.y)
        }
        for sheet in castSheets where !sheet.isOmnipresent && sheet.room.caseInsensitiveCompare(room.name) == .orderedSame {
            addNPC(name: sheet.name, zone: "the centre", facing: includePlayer ? "you" : "the door", doing: sheet.wants, holding: [], x: nil, y: nil)
        }

        // 5. Apply facing directions cleanly after everyone is placed.
        if let pid = playerID {
            let target = !playerFacing.isEmpty ? playerFacing : (room.people.first(where: { $0.kind == .person })?.name ?? "")
            if let dir = Self.parseFacingWord(target), let idx = room.index(pid) {
                room.things[idx].facing = dir
            } else if !target.isEmpty {
                Placer.turn(&room, pid, toward: target)
            }
        }
        for (nid, f) in placedPeople {
            let target = !f.isEmpty ? f : (includePlayer ? "you" : "the door")
            if let dir = Self.parseFacingWord(target), let idx = room.index(nid) {
                room.things[idx].facing = dir
            } else if !target.isEmpty {
                Placer.turn(&room, nid, toward: target)
            }
        }
        return room
    }

    /// Extracts an editable `RoomSpec` from an existing built `Room` (used so built-in curated worlds
    /// and played adventures appear visually in Story Studio's `Rooms` tab!).
    static func from(room: Room, isStartingRoom: Bool, description: String = "", spatialFrame: SpatialFrame = .compass) -> RoomSpec {
        func zoneForThing(_ t: Thing) -> String {
            if let onID = t.on, let parent = room.thing(onID) {
                return "on " + Zone.the(Zone.short(parent.name))
            }
            if t.y <= 0 { return "by the \(Wall.north.label(in: spatialFrame)) wall" }
            if t.y + t.d >= room.depth { return "by the \(Wall.south.label(in: spatialFrame)) wall" }
            if t.x <= 0 { return "by the \(Wall.west.label(in: spatialFrame)) wall" }
            if t.x + t.w >= room.width { return "by the \(Wall.east.label(in: spatialFrame)) wall" }
            return "the centre"
        }

        let doors = room.doors.map { DoorSpec(wall: $0.wall, leadsTo: $0.leadsTo, at: $0.at) }
        let windows = room.windows.map { WindowSpec(wall: $0.wall, view: $0.view, at: $0.at) }
        let objects = room.objects.map { obj in
            ObjectSpec(name: obj.name, icon: obj.icon, zone: zoneForThing(obj), x: obj.x, y: obj.y, w: obj.w, d: obj.d, details: obj.details ?? "")
        }
        let me = room.player
        let people = room.people.filter { $0.kind == .person }.map { p in
            PersonPlacement(
                name: p.name,
                zone: zoneForThing(p),
                facing: p.facing.word(in: spatialFrame),
                doing: p.doing,
                holding: p.holding,
                x: p.x,
                y: p.y
            )
        }
        return RoomSpec(
            name: room.name,
            type: room.type,
            width: room.width,
            depth: room.depth,
            description: description.isEmpty ? room.inside : description,
            inside: room.inside,
            outside: room.outside,
            ambience: room.sound,
            doors: doors,
            windows: windows,
            objects: objects,
            isStartingRoom: isStartingRoom,
            playerZone: me.map(zoneForThing) ?? "the corner by the door",
            playerFacing: me?.facing.word(in: spatialFrame) ?? "",
            playerDoing: me?.doing ?? "",
            playerX: me?.x,
            playerY: me?.y,
            people: people
        )
    }
}

/// Complete portable simulation blueprint carried inside `.phonodeck` files (`format = 4`).
/// Every bucket is optional—when empty, it emits zero prompt tokens and stays hidden in the UI.
struct WorldBlueprint: Codable, Hashable, Sendable {
    var clock: WorldClockConfig? = nil
    /// Portable prebuilt rooms (doors, windows, furniture/zones, and where You and each NPC start)
    /// compiled deterministically via `Placer` so imported/custom worlds launch in ~3 seconds!
    var rooms: [RoomSpec] = []
    var events: [ScheduledEvent] = []
    var relationships: [RelationshipEdge] = []
    var knowledge: [KnowledgeFact] = []
    var triggers: [WorldTrigger] = []
    var flags: [String] = []

    enum CodingKeys: String, CodingKey {
        case clock, rooms, events, relationships, knowledge, triggers, flags
    }

    init(
        clock: WorldClockConfig? = nil,
        rooms: [RoomSpec] = [],
        events: [ScheduledEvent] = [],
        relationships: [RelationshipEdge] = [],
        knowledge: [KnowledgeFact] = [],
        triggers: [WorldTrigger] = [],
        flags: [String] = []
    ) {
        self.clock = clock
        self.rooms = rooms
        self.events = events
        self.relationships = relationships
        self.knowledge = knowledge
        self.triggers = triggers
        self.flags = flags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clock = try? c.decodeIfPresent(WorldClockConfig.self, forKey: .clock)
        rooms = (try? c.decodeIfPresent([RoomSpec].self, forKey: .rooms)) ?? []
        events = (try? c.decodeIfPresent([ScheduledEvent].self, forKey: .events)) ?? []
        relationships = (try? c.decodeIfPresent([RelationshipEdge].self, forKey: .relationships)) ?? []
        knowledge = (try? c.decodeIfPresent([KnowledgeFact].self, forKey: .knowledge)) ?? []
        triggers = (try? c.decodeIfPresent([WorldTrigger].self, forKey: .triggers)) ?? []
        flags = (try? c.decodeIfPresent([String].self, forKey: .flags)) ?? []
    }

    var isEmpty: Bool {
        let noClock = clock == nil || (clock?.startDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return noClock && rooms.isEmpty && events.isEmpty && relationships.isEmpty && knowledge.isEmpty && triggers.isEmpty && flags.isEmpty
    }

    func resetForExport() -> WorldBlueprint {
        WorldBlueprint(
            clock: clock,
            rooms: rooms,
            events: events.map { $0.resetForExport() },
            relationships: relationships,
            knowledge: knowledge,
            triggers: triggers.map { $0.resetForExport() },
            flags: flags
        )
    }
}

/// Pre-generation preferences gathered in the short Story Creator wizard before prompting an LLM
/// (whether Claude/Gemini/ChatGPT or on-device drafting).
struct StoryCreatorPreferences: Equatable, Sendable {
    enum CompanionMode: String, CaseIterable, Identifiable, Sendable {
        case solo = "solo"
        case companion = "companion"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .solo: return "Solo"
            case .companion: return "Steady Companion"
            }
        }

        var subtitle: String {
            switch self {
            case .solo: return "Move freely on your own and meet each room's local cast"
            case .companion: return "One loyal partner travels room to room with you the whole way"
            }
        }
    }

    var companionMode: CompanionMode = .solo
    var companionNote: String = ""
    var feeling: String = ""
    var playMinutes: Int = 30

    static let durationPresets: [(minutes: Int, label: String)] = [
        (15, "Quick"),
        (30, "Standard"),
        (45, "Deep"),
        (60, "Long")
    ]

    /// Recommended in-world deadline minutes calibrated to the chosen play time.
    var suggestedDeadlineMinutes: Int {
        switch playMinutes {
        case ..<20: return 30
        case 20..<35: return 45
        case 35..<55: return 60
        default: return 80
        }
    }

    /// Plain-English pacing summary shown in the wizard preview and fed into the LLM prompt.
    var pacingGuidance: String {
        switch playMinutes {
        case ..<20:
            return "Quick ~\(playMinutes)-minute session: 2–3 tight rooms, 2 Story Poles (`readyThreshold: 2`), punchy 25–30 min in-world deadline (or none), and 1–2 crisp timed events."
        case 20..<35:
            return "Standard ~\(playMinutes)-minute session: 3 rooms, 3 Story Poles (`readyThreshold: 3`), comfortable 40–50 min in-world deadline, and 2–3 timed events spaced 10–15 min apart."
        case 35..<55:
            return "Deep ~\(playMinutes)-minute session: 4 rooms, 3–4 Story Poles (`readyThreshold` matching required poles), generous 55–65 min in-world deadline (or a late-act gated countdown), and 3–4 timed events spaced 12–16 min apart."
        default:
            return "Long ~\(playMinutes)-minute session: 4–5 rich rooms, 4 Story Poles with layered secrets and side rules, unhurried 75–90 min in-world deadline (or a late-act gated countdown), and 4–5 timed events spaced 15–18 min apart."
        }
    }

    /// Short compact preview shown inside the wizard UI.
    var shortScopeSummary: String {
        switch playMinutes {
        case ..<20: return "2–3 rooms · 2 beats · brisk ~30m story clock"
        case 20..<35: return "3 rooms · 3 beats · comfortable ~45m story clock"
        case 35..<55: return "4 rooms · 3–4 beats · generous ~60m story clock"
        default: return "4–5 rooms · 4 beats · unhurried ~80m story clock"
        }
    }
}

extension WorldBlueprint {
    /// Scales all non-zero scheduled event offsets proportionally when the author adjusts a story's
    /// target play time or primary deadline, keeping beats evenly spaced across the new window.
    mutating func scaleEventTimings(toTargetMinutes target: Int) {
        let clamped = max(10, min(240, target))
        let base: Int = {
            if let primary = events.first(where: { $0.isPrimaryDeadline && $0.offsetMinutes > 0 }) {
                return primary.offsetMinutes
            }
            return events.map(\.offsetMinutes).max() ?? 0
        }()
        guard base > 0 else { return }
        let ratio = Double(clamped) / Double(base)
        for idx in events.indices where events[idx].offsetMinutes > 0 {
            if events[idx].isPrimaryDeadline {
                events[idx].offsetMinutes = clamped
            } else {
                events[idx].offsetMinutes = max(1, Int((Double(events[idx].offsetMinutes) * ratio).rounded()))
            }
        }
    }
}

extension WorldBlueprint {
    // MARK: - AI Story Skeleton Prompt & Tolerant JSON Import

    /// Generates a self-contained prompt that any LLM (Claude, Gemini, ChatGPT, or local model)
    /// can follow to produce a ready-to-import `.phonodeck` JSON skeleton (`format: 4`) WITH
    /// complete connected rooms so the player dives straight in (~3s) with zero slow Forge loading!
    static func authoringPrompt(
        pitch: String,
        existing: Experience? = nil,
        preferences: StoryCreatorPreferences? = nil
    ) -> String {
        let cleanPitch = pitch.trimmingCharacters(in: .whitespacesAndNewlines)
        let pitchBlock: String = {
            if !cleanPitch.isEmpty {
                return "STORY PITCH FROM AUTHOR:\n\(cleanPitch)"
            }
            if let existing, !existing.title.isEmpty || !existing.describe.isEmpty {
                return "EXISTING DRAFT TO EXPAND / REFINE:\nTitle: \(existing.title)\nPremise: \(existing.describe)\nWorld: \(existing.world)\nGoal: \(existing.goal)"
            }
            return "STORY PITCH FROM AUTHOR:\n[Replace this line with your 2–3 sentence story idea, setting, characters, rooms, any guards/rules, and any timed events.]"
        }()

        let targetMinutes = max(10, min(120, preferences?.playMinutes ?? existing?.minutes ?? 25))
        let prefsBlock: String = {
            guard let prefs = preferences else { return "" }
            var lines: [String] = ["AUTHOR'S SESSION PREFERENCES (HIGH PRIORITY — SHAPE THE WHOLE STORY AROUND THESE):"]
            switch prefs.companionMode {
            case .companion:
                let note = prefs.companionNote.trimmingCharacters(in: .whitespacesAndNewlines)
                let noteText = note.isEmpty ? "" : " Author's companion idea: \"\(note)\"."
                lines.append("- **Play with a steady companion (REQUIRED):** Include one richly drawn, memorable partner character who starts right beside the player in the opening room, has an `\"allied\"` or `\"warm\"` relationship edge with `\"You\"`, and is designed to accompany the player room-to-room through the whole story (note in their `wants`, `ties`, and opening hook that they walk with you, offer distinct banter/observations, and play off the specialists in each room).\(noteText)")
            case .solo:
                lines.append("- **Solo play (no tag-along sidekick):** The player explores independently from room to room, engaging each room's local characters without a permanent companion tagging along.")
            }
            let feel = prefs.feeling.trimmingCharacters(in: .whitespacesAndNewlines)
            if !feel.isEmpty {
                lines.append("- **Feeling to achieve (REQUIRED):** `\(feel)` — reflect this exact emotional tone in top-level `\"feeling\"`, `\"vibe\"`, `dossier.directorNotes`, character voices, and room atmosphere.")
            }
            lines.append("- **Time available to play (`minutes: \(targetMinutes)`):** \(prefs.pacingGuidance)")
            return "\n\n" + lines.joined(separator: "\n")
        }()

        let schemaFeeling = (preferences?.feeling.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "3-5 mood words"

        return """
        You are designing a playable interactive voice story for Phonodeck (an offline voice-driven interactive story engine).
        Output ONLY one valid JSON object matching the Phonodeck `format: 4` schema below—no commentary outside the JSON.

        \(pitchBlock)\(prefsBlock)

        AUTHORING GUIDELINES (what makes a Phonodeck story dive right in & feel alive):
        1. Mode: `simulator: false` for a Guided Adventure with a clear mission, 2–5 connected rooms, Story Poles (`caseBoard`), and optional ticking deadlines; or `simulator: true` for a relaxed Open Experience (omit `caseBoard` and keep `events: []`).
        2. Realistic Cast, Pronouns & Opening-Scene Population (`dossier.characters` & `playerPronouns`):
           - Match the real-world scale of the setting (typically 3–8 characters).
           - NEVER leave a normally busy opening room eerily empty with just one NPC! A starship bridge, tavern, train platform, hospital ER, courtroom, or command center should open with a realistic number of people (typically 2–4 in the opening room: 1–2 primary leads plus 1–2 supporting watch officers, staff, or patrons at their real stations doing quiet ongoing work). Conversely, an intentionally solitary setting (a lighthouse study, a locked cellar) can have 1–2 people.
           - **REQUIRED pronouns on EVERY character (and default `playerPronouns`):** Always set explicit `"pronouns"` (`"he/him"`, `"she/her"`, or `"they/them"`) on EVERY character in `dossier.characters`, and keep their `looks`, `habit`, `backstory`, and `ties` 100% consistent with those pronouns so voice casting and narration never guess or flip gender. Also set top-level `"playerPronouns"` (use `"they/them"` for an open-identity protagonist, or `"he/him"` / `"she/her"` if the story casts a specific protagonist; if the player sets their own pronouns in Phonodeck Settings, the engine overrides this automatically).
           - **Era-appropriate Ship / Facility Computer character (`"omnipresent": true`):** Depending on the year and setting, if this world naturally has a voice-interactive computer or AI (e.g., a sci-fi starship, orbital station, cyberpunk building, or modern smart facility—NEVER historical settings like 1916 trenches or 1928 Vienna), include it as its own character in `dossier.characters` with `"omnipresent": true`, `"room": "Every room"`, explicit `"pronouns"` (e.g. `"she/her"`), and a distinct `"voice"` (e.g. `"Crisp, calm, measured synthetic alto"`). That gives the computer its own dedicated voice and lets the player speak to it from ANY room! Do NOT place omnipresent AI characters in `blueprint.rooms[].people` (they have no physical body on a room floorplan).
           - Give every character concrete looks, clothes, voice quality, one physical habit, private backstory, and exact starting `room`.
        3. PREBUILT ROOMS WITH ACCURATE, DETAILED LAYOUTS (`blueprint.rooms` — REQUIRED, NEVER OMIT!):
           - Always populate `blueprint.rooms` with EVERY room in the story (mark the opening room `isStartingRoom: true`) with exact `name` matching `dossier.characters[].room` and `caseBoard.clues[].room` so the story launches in ~3 seconds with exact furniture and doors instead of generating rooms cold.
           - Connect rooms bidirectionally with `doors` (`wall`: `"north"`, `"south"`, `"east"`, `"west"` — or `"forward"`, `"aft"`, `"starboard"`, `"port"` for shipboard worlds; optional `at`: exact 0-based cell slot along that wall; `leadsTo`: exact target room name) and add `windows` (`wall`, `view`, optional `at`).
           - **Draw an accurate, richly detailed architectural floorplan — NO object limit!** Include every piece of furniture, console, seat, bed, shelf, lamp, and prop that genuinely belongs in that room.
           - **Draw EVERY piece individually — NEVER bundle plural objects!** Never write `"a row of chairs"`, `"pair of consoles"`, `"booth seating"`, or `"cluster of biobeds"`. Instead place each individual piece as its own entry (`"captain's chair"`, `"helm chair"`, `"ops chair"`, `"helm console"`, `"ops console"`, `"tactical station"`, `"biobed 1"`, `"biobed 2"`, etc.).
           - **Grid coordinates (`x`, `y`, optional `w`, `d`)**: Every room is a `width × depth` metre grid (`x` from `0` left/west/port to `width-1` right/east/starboard; `y` from `0` top/north/forward to `depth-1` bottom/south/aft). Provide exact `x, y` (and optional `w, d` in 1m cells) on `objects`, `people`, and `playerX, playerY` so the layout is architecturally accurate (e.g. symmetric consoles with a chair tucked right behind each, tables ringed by individual chairs, beds lined along a ward wall), alongside a plain-English `zone` (`"by the north wall"`, `"the centre"`, `"on the desk"`, `"beside the captain's chair"`).
           - Supported `icon`s & default `w×d` sizes: `chair/stool/table/lamp/plant/crate/pillar/small` (`1×1`), `desk/sofa/bench/shelf/fireplace/piano` (`2×1`), `bar/counter` (`3×1`), `bed/rug/stairs` (`2×2`). Override with `"w"` and `"d"` whenever a piece is rotated or differently sized (e.g. a `1×3` side console or `1×2` biobed).
           - **Readable & inspectable props (`"details"`):** On any plaque, letter, ledger, book, sign, label, console readout, or keepsake the player might walk up and examine or read closely, add an optional `"details"` string with the exact inscription or close-inspection description (keep sealed secrets spoiler-free). When the player inspects or reads that object, Phonodeck hands `"details"` verbatim to the storyteller!
           - Place the player (`playerZone`, `playerX`, `playerY`, `playerFacing`, `playerDoing`) on the starting room, and place EVERY NPC in `people` with exact `name`, `zone`, `x`, `y`, `facing`, `doing`, and `holding` props. Putting a person on the same `(x, y)` as a chair/seat seats them automatically!
        4. Global Clock & Sequential Spoiler-Free Events (`blueprint.clock` & `blueprint.events`):
           - Set `startDate`, `startMinute` (e.g. `1275` for 9:15 PM), and `spatialFrame` (`"compass"` or `"shipboard"`).
           - **How Story Poles and Timed Events work together:** Story Poles (`caseBoard`) are the **player-paced main spine** (nothing advances until the player visits and engages). Timed `events` are **world-driven atmosphere and gentle pressure** that keep ticking as the player chats.
           - **Comfortable clock pacing (IMPORTANT):** Every voice turn advances the world clock by roughly **1–2 minutes**, and a natural conversational playthrough spends **5–8 turns per Story Pole/room** (including banter and moving between rooms). Therefore:
             - Never set a tight 15–25 minute hard deadline on a 3–4 pole adventure! Give a comfortable **40–55 minute** total deadline (roughly 12–15 minutes per pole) — OR skip a start-to-finish deadline and **gate the countdown behind a late pole** (e.g., `requiresFlag: "pole_3"`, `offsetMinutes: 12`, `isPrimaryDeadline: true`) so the ticking clock kicks in for the final act instead of punishing early exploration.
             - Space ambient flavor events cleanly (~8–15 minutes apart) so they don't pile up on consecutive turns.
           - **Write room-agnostic timed events:** Timed `events` fire at their scheduled minute **regardless of which room the player is currently in**. Write `whatHappens` so it works from ANY room (e.g. a shipwide intercom hail, deck-wide replicator chime, distant station bell, shudder through the hull, or message over comms) rather than assuming the player is standing in front of one specific room's viewscreen or watching a specific NPC.
           - **Nobody knows future surprise events in advance:** Characters NEVER see unfired non-deadline `events` until the exact turn they fire. Only set `isPrimaryDeadline: true` on at most one publicly known mission countdown (with `cancelIfFlag: "mission_resolved"`).
           - **Chain events sequentially** using `requiresFlag` + `setsFlag` + `offsetMinutes`:
             - Time-based from start: omit `requiresFlag` and set `offsetMinutes` (e.g. `10` = 10 min after opening).
             - Prerequisite-gated follow-up: set `requiresFlag` to any resolved `caseBoard` clue `id`, `trigger.setsFlag`, or earlier `event.setsFlag`. Set `offsetMinutes: 0` to fire immediately when that prerequisite completes, or `offsetMinutes: 6` to fire 6 minutes AFTER the prerequisite completes!
        5. Dynamic Alliances (`blueprint.relationships`): 2–6 edges (`stance`: `"allied"`, `"warm"`, `"neutral"`, `"wary"`, `"rival"`, `trust`: `-2` to `+2`).
        6. Who Knows What (`blueprint.knowledge`): 2–5 concrete facts with exact `knownBy` character names (`secret: true` stops NPCs in other rooms from telepathically knowing).
        7. Standing Rules / Triggers (`blueprint.triggers`): 0–5 deterministic triggers (`when`: `"approaches_exit"`, `"enters_room"`, `"mentions_topic"`, `"takes_item"`, or `"on_first_meet"`).
           - **Exact `target` per `when` type (CRITICAL):**
             - `"on_first_meet"` → `target` MUST be the **NPC's exact name** (e.g. `"Commander Ilse Varga"`), NEVER a room name! (Use `"enters_room"` when matching a room name.)
             - `"approaches_exit"` / `"enters_room"` → `target` is the exact destination room name.
             - `"takes_item"` → `target` is the exact pickable item name.
             - `"mentions_topic"` → `target` is a short topic keyword/phrase.
           - **NEVER create an unwinnable `blocksExit: true` soft-lock!** Whenever you set `"blocksExit": true` with `lacksItem` and/or `unlessFlag`, you MUST place that exact `lacksItem` as a pickable `"small"` prop in a reachable room BEFORE the blocked doorway AND/OR include a reachable trigger/event/pole with `"setsFlag"` matching `unlessFlag`. If you only want dramatic in-character pushback without permanently locking a door, set `"blocksExit": false`.
        8. Story Poles (`caseBoard`, Guided Adventures only): 2–4 `clues` arranged as A→B→C→D beats (`hook`, `trigger`, `detail`, `pull`) plus `finalePrompt`.
           - **Prevent premature Finales (`readyThreshold`):** Set `readyThreshold` equal to the FULL count of required poles (e.g. `"readyThreshold": 3` for a 3-pole story, or `4` if all 4 poles are needed) so the engine never fires the Finale before the player finishes the final required room! Only set `readyThreshold` lower than `clues.count` when an extra pole is genuinely optional.
           - Keep every pole's `pull` pointed at one clear, reachable next room/step, and ensure every pole's room and `sourceKind` (`"person"`, `"object"`, or `"item"`) exists in `blueprint.rooms`.

        EXACT JSON SCHEMA (`format: 4`):
        ```json
        {
          "format": 4,
          "title": "Short Evocative Title",
          "author": "Your Name",
          "simulator": false,
          "minutes": \(targetMinutes),
          "feeling": "\(schemaFeeling)",
          "describe": "2-3 sentence premise.",
          "world": "City/Ship, Year, Era",
          "vibe": "Atmospheric, grounded, human",
          "who": "Who the player is",
          "playerPronouns": "they/them",
          "traits": "Player strengths and instincts",
          "place": "Starting room sensory description",
          "goal": "High-level player goal",
          "allies": "Short prose summary of key characters",
          "play": "Clear stakes, distinct voices, collaborative discovery",
          "dossier": {
            "voiceAndVocabulary": "Period speech & vocabulary rules (1-2 sentences).",
            "realismFacts": ["Concrete world truth 1.", "Room connections: Platform 4 connects north into Baggage Car and east into Sleeper Lounge."],
            "directorNotes": "Tone and pacing note.",
            "characters": [
              {
                "name": "Conductor Miller",
                "role": "Sleeper Car Conductor",
                "pronouns": "he/him",
                "room": "Platform 4",
                "looks": "Broad-shouldered, silver moustache, watchful eyes",
                "wears": "Pressed navy railway uniform with brass buttons",
                "voice": "Dry, unhurried baritone",
                "habit": "Clicks his brass pocket watch shut when skeptical",
                "wants": "Keep unauthorized passengers out of the baggage car",
                "backstory": "Was fined a month's wages after a theft last winter.",
                "ties": "Hanna: respects her punctuality, suspects she saw someone slip past."
              },
              {
                "name": "Hanna Gruber",
                "role": "Ticket Clerk",
                "pronouns": "she/her",
                "room": "Platform 4",
                "looks": "Sharp-eyed, dark bob tucked under a wool beret",
                "wears": "Charcoal wool coat with ink-stained cuffs",
                "voice": "Brisk, crisp Austrian lilt",
                "habit": "Taps her fountain pen twice against the ledger margin",
                "wants": "Close out the midnight manifest without a discrepancy",
                "backstory": "Noticed a diplomat in a grey ulster buying a last-minute platform ticket.",
                "ties": "Conductor Miller: trades dry banter across the platform every night."
              }
            ]
          },
          "caseBoard": {
            "objective": "One-sentence mission objective",
            "readyThreshold": 2,
            "signpost": "Where to start and which rooms hold key leads",
            "finalePrompt": "Vivid climax once the pieces come together",
            "clues": [
              {
                "id": "pole_1",
                "title": "Platform 4: The Missing Telegram",
                "room": "Platform 4",
                "sourceKind": "person",
                "sourceName": "Conductor Miller",
                "gateKind": "collaborate",
                "hook": "Visible dilemma when arriving",
                "trigger": "What the player asks or does to solve this beat",
                "detail": "Concrete breakthrough revealed on unlock",
                "pull": "Where this points the player next",
                "nextPoles": ["pole_2"]
              }
            ]
          },
          "blueprint": {
            "clock": {
              "startDate": "October 14, 1928 · Vienna Westbahnhof",
              "startMinute": 1415,
              "spatialFrame": "compass"
            },
            "rooms": [
              {
                "name": "Platform 4",
                "type": "station",
                "width": 10,
                "depth": 7,
                "isStartingRoom": true,
                "description": "Steam-veiled stone platform beside the brass-trimmed mahogany sleeper cars of the midnight express.",
                "inside": "Warm gaslamp pools, drifting coal smoke, damp flagstone air",
                "outside": "October drizzle tapping the iron train shed roof",
                "ambience": "Hissing locomotive steam, clinking luggage carts, distant station bells",
                "doors": [
                  {"wall": "north", "at": 4, "leadsTo": "Baggage Car"},
                  {"wall": "east", "at": 3, "leadsTo": "Sleeper Lounge"}
                ],
                "windows": [
                  {"wall": "west", "at": 2, "view": "Rain-streaked iron rails and glowing signal lamps"}
                ],
                "objects": [
                  {"name": "departure kiosk counter", "icon": "counter", "zone": "by the north wall", "x": 6, "y": 0, "w": 3, "d": 1},
                  {"name": "ticket clerk stool", "icon": "stool", "zone": "behind the departure kiosk counter", "x": 7, "y": 1},
                  {"name": "brass timetable lamp", "icon": "small", "zone": "on the departure kiosk counter", "x": 6, "y": 0},
                  {"name": "manifest ledger", "icon": "small", "zone": "on the departure kiosk counter", "x": 8, "y": 0, "details": "Ink-smudged leather ledger open to 14 October: lists 14 sleeper passengers with one late platform-ticket note initialed 'H.G.' in the margin."},
                  {"name": "west waiting chair", "icon": "chair", "zone": "by the south wall", "x": 2, "y": 6},
                  {"name": "centre waiting chair", "icon": "chair", "zone": "by the south wall", "x": 4, "y": 6},
                  {"name": "east waiting chair", "icon": "chair", "zone": "by the south wall", "x": 6, "y": 6},
                  {"name": "iron café table", "icon": "table", "zone": "the centre", "x": 3, "y": 5},
                  {"name": "brass luggage cart", "icon": "crate", "zone": "by the west wall", "x": 0, "y": 4},
                  {"name": "north gaslamp", "icon": "lamp", "zone": "a far corner", "x": 0, "y": 0},
                  {"name": "south gaslamp", "icon": "lamp", "zone": "by the south wall", "x": 9, "y": 6}
                ],
                "playerZone": "on the west waiting chair",
                "playerX": 2,
                "playerY": 6,
                "playerFacing": "Conductor Miller",
                "playerDoing": "checking your watch beneath the gaslamp",
                "people": [
                  {
                    "name": "Conductor Miller",
                    "zone": "near the north door",
                    "x": 4,
                    "y": 1,
                    "facing": "you",
                    "doing": "checking passenger manifests under the lamp",
                    "holding": ["brass pocket watch"]
                  },
                  {
                    "name": "Hanna Gruber",
                    "zone": "on the ticket clerk stool",
                    "x": 7,
                    "y": 1,
                    "facing": "south",
                    "doing": "stamping late-night platform tickets",
                    "holding": ["fountain pen"]
                  }
                ]
              },
              {
                "name": "Baggage Car",
                "type": "storage",
                "width": 8,
                "depth": 6,
                "description": "Dim timber-panelled railcar stacked with strapped steamer trunks and a bolted iron mail safe.",
                "inside": "Smell of cedar, leather, and lamp oil",
                "outside": "Rain streaking past narrow high vents",
                "ambience": "Creaking timber floorboards and muted locomotive rumble",
                "doors": [
                  {"wall": "south", "at": 3, "leadsTo": "Platform 4"}
                ],
                "windows": [],
                "objects": [
                  {"name": "iron mail safe", "icon": "crate", "zone": "by the north wall", "x": 3, "y": 0},
                  {"name": "sorting desk", "icon": "desk", "zone": "by the east wall", "x": 6, "y": 2, "w": 1, "d": 2},
                  {"name": "sorting stool", "icon": "stool", "zone": "beside the sorting desk", "x": 5, "y": 2},
                  {"name": "leather courier satchel", "icon": "small", "zone": "on the sorting desk", "x": 6, "y": 2},
                  {"name": "north steamer trunk", "icon": "crate", "zone": "by the west wall", "x": 0, "y": 1},
                  {"name": "south steamer trunk", "icon": "crate", "zone": "by the west wall", "x": 0, "y": 3}
                ],
                "people": []
              }
            ],
            "events": [
              {
                "id": "evt_boarding_bell",
                "title": "First boarding bell rings",
                "offsetMinutes": 8,
                "whatHappens": "The brass platform bell clangs twice and porters begin rolling the last mail sacks toward the baggage car.",
                "setsFlag": "boarding_bell_rung",
                "cancelIfFlag": "mission_resolved",
                "isPrimaryDeadline": false
              },
              {
                "id": "evt_porter_callout",
                "title": "Stationmaster calls for locked baggage doors",
                "offsetMinutes": 5,
                "requiresFlag": "boarding_bell_rung",
                "whatHappens": "The stationmaster shouts down the platform for every baggage car door to be bolted shut in five minutes.",
                "cancelIfFlag": "mission_resolved",
                "isPrimaryDeadline": false
              },
              {
                "id": "evt_deadline",
                "title": "Midnight express departs",
                "offsetMinutes": 45,
                "whatHappens": "The final steam whistle echoes across every platform and carriage as the midnight express pulls out.",
                "cancelIfFlag": "mission_resolved",
                "isPrimaryDeadline": true
              }
            ],
            "relationships": [
              {
                "from": "Conductor Miller",
                "to": "You",
                "stance": "wary",
                "trust": -1,
                "note": "Suspicious of anyone eyeing the baggage car"
              }
            ],
            "knowledge": [
              {
                "id": "k_manifest",
                "fact": "The coded telegram is tucked inside the leather courier satchel in the Baggage Car.",
                "knownBy": ["Conductor Miller"],
                "secret": true
              }
            ],
            "triggers": [
              {
                "id": "trig_guard",
                "title": "Conductor blocks Baggage Car",
                "when": "approaches_exit",
                "target": "Baggage Car",
                "actor": "Conductor Miller",
                "lacksItem": "brass luggage pass",
                "unlessFlag": "conductor_convinced",
                "blocksExit": true,
                "directive": "Conductor Miller steps across the vestibule doorway and blocks entry until shown a brass luggage pass or given a convincing reason.",
                "oneShot": false
              }
            ],
            "flags": []
          }
        }
        ```
        """
    }

    /// Tolerantly extracts and decodes a `.phonodeck` JSON skeleton (even wrapped in ```json fences).
    static func decodeExperienceJSON(_ raw: String) -> Result<Experience, BlueprintImportError> {
        let cleaned = stripCodeFences(raw)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}") else {
            return .failure(.noJSONFound)
        }
        let slice = String(cleaned[start...end])
        guard let data = slice.data(using: .utf8) else {
            return .failure(.invalidUTF8)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            var exp = try decoder.decode(Experience.self, from: data)
            if exp.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
               exp.describe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .failure(.missingTitleAndPremise)
            }
            if exp.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                exp.title = "Imported Story"
            }
            exp.minutes = max(5, min(120, exp.minutes))
            exp.format = max(4, exp.format)
            if let b = exp.caseBoard {
                exp.caseBoard = b.resetForExport()
            }
            if let bp = exp.blueprint {
                exp.blueprint = bp.resetForExport()
            }
            return .success(exp)
        } catch {
            return .failure(.decodeFailed(error.localizedDescription))
        }
    }

    private static func stripCodeFences(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let nl = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: nl)...])
            }
        }
        if s.hasSuffix("```") {
            s = String(s.dropLast(3))
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum BlueprintImportError: LocalizedError {
        case noJSONFound
        case invalidUTF8
        case missingTitleAndPremise
        case decodeFailed(String)

        var errorDescription: String? {
            switch self {
            case .noJSONFound:
                return "Could not find a JSON object ({ ... }) in the pasted text."
            case .invalidUTF8:
                return "The pasted text could not be read as UTF-8."
            case .missingTitleAndPremise:
                return "The blueprint needs at least a \"title\" or \"describe\" field."
            case .decodeFailed(let detail):
                return "Could not parse blueprint JSON: \(detail)"
            }
        }
    }
}
