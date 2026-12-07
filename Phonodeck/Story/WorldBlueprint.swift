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

/// A timed world event on the global clock (generalizes single countdowns to multi-beat timelines).
struct ScheduledEvent: Codable, Hashable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    /// Short human-readable headline (e.g. "Storm lightning surge", "05:30 creeping barrage opens").
    var title: String = ""
    /// Minutes after the story's starting clock when this event occurs.
    var offsetMinutes: Int = 15
    /// Resolved absolute story-clock minute (same scale as `Adventure.clock`); hydrated on start.
    var triggerAt: Int? = nil
    /// Vivid 1-sentence director instruction injected when the clock reaches `triggerAt`.
    var whatHappens: String = ""
    /// Optional world flag (e.g. "mission_resolved", "barrage_shifted") that cancels this event.
    var cancelIfFlag: String = ""
    /// When true, also drives the primary ticking countdown banner in the Director's Ledger.
    var isPrimaryDeadline: Bool = false
    /// Runtime state (always reset to false on `.phonodeck` export).
    var fired: Bool = false
    var cancelled: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, title, offsetMinutes, triggerAt, whatHappens, cancelIfFlag, isPrimaryDeadline, fired, cancelled
    }

    init(
        id: String = UUID().uuidString,
        title: String = "",
        offsetMinutes: Int = 15,
        triggerAt: Int? = nil,
        whatHappens: String = "",
        cancelIfFlag: String = "",
        isPrimaryDeadline: Bool = false,
        fired: Bool = false,
        cancelled: Bool = false
    ) {
        self.id = id
        self.title = title
        self.offsetMinutes = max(1, offsetMinutes)
        self.triggerAt = triggerAt
        self.whatHappens = whatHappens
        self.cancelIfFlag = cancelIfFlag
        self.isPrimaryDeadline = isPrimaryDeadline
        self.fired = fired
        self.cancelled = cancelled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        offsetMinutes = max(1, (try? c.decodeIfPresent(Int.self, forKey: .offsetMinutes)) ?? 15)
        triggerAt = try? c.decodeIfPresent(Int.self, forKey: .triggerAt)
        whatHappens = (try? c.decodeIfPresent(String.self, forKey: .whatHappens)) ?? ""
        cancelIfFlag = (try? c.decodeIfPresent(String.self, forKey: .cancelIfFlag)) ?? ""
        isPrimaryDeadline = (try? c.decodeIfPresent(Bool.self, forKey: .isPrimaryDeadline)) ?? false
        fired = (try? c.decodeIfPresent(Bool.self, forKey: .fired)) ?? false
        cancelled = (try? c.decodeIfPresent(Bool.self, forKey: .cancelled)) ?? false
    }

    func resolvedTriggerAt(baseClock: Int?) -> Int? {
        if let triggerAt { return triggerAt }
        guard let baseClock else { return nil }
        return baseClock + offsetMinutes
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

/// Complete portable simulation blueprint carried inside `.phonodeck` files (`format = 4`).
/// Every bucket is optional—when empty, it emits zero prompt tokens and stays hidden in the UI.
struct WorldBlueprint: Codable, Hashable, Sendable {
    var clock: WorldClockConfig? = nil
    var events: [ScheduledEvent] = []
    var relationships: [RelationshipEdge] = []
    var knowledge: [KnowledgeFact] = []
    var triggers: [WorldTrigger] = []
    var flags: [String] = []

    enum CodingKeys: String, CodingKey {
        case clock, events, relationships, knowledge, triggers, flags
    }

    init(
        clock: WorldClockConfig? = nil,
        events: [ScheduledEvent] = [],
        relationships: [RelationshipEdge] = [],
        knowledge: [KnowledgeFact] = [],
        triggers: [WorldTrigger] = [],
        flags: [String] = []
    ) {
        self.clock = clock
        self.events = events
        self.relationships = relationships
        self.knowledge = knowledge
        self.triggers = triggers
        self.flags = flags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clock = try? c.decodeIfPresent(WorldClockConfig.self, forKey: .clock)
        events = (try? c.decodeIfPresent([ScheduledEvent].self, forKey: .events)) ?? []
        relationships = (try? c.decodeIfPresent([RelationshipEdge].self, forKey: .relationships)) ?? []
        knowledge = (try? c.decodeIfPresent([KnowledgeFact].self, forKey: .knowledge)) ?? []
        triggers = (try? c.decodeIfPresent([WorldTrigger].self, forKey: .triggers)) ?? []
        flags = (try? c.decodeIfPresent([String].self, forKey: .flags)) ?? []
    }

    var isEmpty: Bool {
        let noClock = clock == nil || (clock?.startDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return noClock && events.isEmpty && relationships.isEmpty && knowledge.isEmpty && triggers.isEmpty && flags.isEmpty
    }

    func resetForExport() -> WorldBlueprint {
        WorldBlueprint(
            clock: clock,
            events: events.map { $0.resetForExport() },
            relationships: relationships,
            knowledge: knowledge,
            triggers: triggers.map { $0.resetForExport() },
            flags: flags
        )
    }

    // MARK: - AI Story Skeleton Prompt & Tolerant JSON Import

    /// Generates a self-contained prompt that any LLM (Claude, Gemini, ChatGPT, or local model)
    /// can follow to produce a ready-to-import `.phonodeck` JSON skeleton (`format: 4`).
    static func authoringPrompt(pitch: String, existing: Experience? = nil) -> String {
        let cleanPitch = pitch.trimmingCharacters(in: .whitespacesAndNewlines)
        let pitchBlock: String = {
            if !cleanPitch.isEmpty {
                return "STORY PITCH FROM AUTHOR:\n\(cleanPitch)"
            }
            if let existing, !existing.title.isEmpty || !existing.describe.isEmpty {
                return "EXISTING DRAFT TO EXPAND / REFINE:\nTitle: \(existing.title)\nPremise: \(existing.describe)\nWorld: \(existing.world)\nGoal: \(existing.goal)"
            }
            return "STORY PITCH FROM AUTHOR:\n[Replace this line with your 2–3 sentence story idea, setting, characters, any guards/rules, and any timed events.]"
        }()

        return """
        You are designing a playable interactive voice story for Phonodeck (an offline voice-driven interactive story engine).
        Output ONLY one valid JSON object matching the Phonodeck `format: 4` schema below—no commentary outside the JSON.

        \(pitchBlock)

        AUTHORING GUIDELINES (what makes a Phonodeck story feel alive):
        1. Choose mode: `simulator: false` for a Guided Adventure with a clear mission, 2–4 rooms, Story Poles (`caseBoard`), and optional ticking deadlines; or `simulator: true` for a relaxed Open Experience (omit `caseBoard` and keep `events: []` so there is no artificial countdown).
        2. Grounded Cast (`dossier.characters`): 2–4 distinct characters with concrete looks, clothes, voice quality, one physical habit, private backstory, and clear starting `room`.
        3. Global Clock & Scheduled Events (`blueprint.clock` & `blueprint.events`):
           - Set `startDate`, `startMinute` (e.g. `1275` for 9:15 PM), and `spatialFrame` (`"compass"` for land/buildings, `"shipboard"` for starships/vessels).
           - Add 0–3 `events` at realistic `offsetMinutes` (e.g. `+8`, `+18`). Mark at most one urgent deadline `isPrimaryDeadline: true` with `cancelIfFlag: "mission_resolved"`.
        4. Dynamic Alliances (`blueprint.relationships`): 2–5 edges showing how characters feel about each other (`stance`: `"allied"`, `"warm"`, `"neutral"`, `"wary"`, `"rival"`, `trust`: `-2` to `+2`).
        5. Who Knows What (`blueprint.knowledge`): 2–4 concrete facts with exact `knownBy` character names (and `secret: true` for anything characters in other rooms must NOT telepathically know yet).
        6. Standing Rules / Triggers (`blueprint.triggers`): 0–4 deterministic triggers (`when`: `"approaches_exit"`, `"enters_room"`, `"mentions_topic"`, `"takes_item"`, or `"on_first_meet"`). Use `blocksExit: true` + `lacksItem` / `unlessFlag` for guards who physically block a doorway until satisfied!
        7. Story Poles (`caseBoard`, Guided Adventures only): 2–4 `clues` arranged as A→B→C→D beats (`hook` = dilemma on arrival, `trigger` = what unlocks it, `detail` = concrete breakthrough, `pull` = where to go next) plus a vivid `finalePrompt`.

        EXACT JSON SCHEMA (`format: 4`):
        ```json
        {
          "format": 4,
          "title": "Short Evocative Title",
          "author": "Your Name",
          "simulator": false,
          "minutes": 25,
          "feeling": "3-5 mood words",
          "describe": "2-3 sentence premise in first person or second person.",
          "world": "City/Ship, Year, Era",
          "vibe": "Atmospheric, grounded, human",
          "who": "Who the player is",
          "traits": "Player strengths and instincts",
          "place": "Starting room sensory description",
          "goal": "High-level player goal",
          "allies": "Short prose summary of key characters",
          "play": "Clear stakes, distinct voices, collaborative discovery",
          "dossier": {
            "voiceAndVocabulary": "Period speech & vocabulary rules (1-2 sentences).",
            "realismFacts": ["Concrete world truth 1.", "Room connections: Main Room connects north to Vault."],
            "directorNotes": "Tone and pacing note.",
            "characters": [
              {
                "name": "Full Name",
                "role": "Role",
                "room": "Exact Starting Room Name",
                "looks": "Physical impression",
                "wears": "Clothing",
                "voice": "Voice tone & cadence",
                "habit": "One small physical habit",
                "wants": "Immediate motivation",
                "backstory": "Private depth revealed only if earned",
                "ties": "How they know the other characters"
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
                "title": "Room: Beat Headline",
                "room": "Exact Room Name",
                "sourceKind": "person",
                "sourceName": "Exact Character Name",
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
              "startDate": "October 14, 1928",
              "startMinute": 1290,
              "spatialFrame": "compass"
            },
            "events": [
              {
                "id": "evt_deadline",
                "title": "Express train departs",
                "offsetMinutes": 25,
                "whatHappens": "The final whistle blows and the midnight express pulls out of the station.",
                "cancelIfFlag": "mission_resolved",
                "isPrimaryDeadline": true
              }
            ],
            "relationships": [
              {
                "from": "Character A",
                "to": "Character B",
                "stance": "wary",
                "trust": -1,
                "note": "Suspects them of hiding the manifest"
              }
            ],
            "knowledge": [
              {
                "id": "k_manifest",
                "fact": "The forged manifest is locked inside the baggage car safe.",
                "knownBy": ["Character B"],
                "secret": true
              }
            ],
            "triggers": [
              {
                "id": "trig_guard",
                "title": "Conductor blocks baggage car",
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
