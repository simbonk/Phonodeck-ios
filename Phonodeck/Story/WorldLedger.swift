import Foundation
import SwiftUI

/// Central, optional "Director's Ledger" for world-level coherence alongside `CastMap` and `CaseBoard`:
/// - **Global Date & Clock** (`clockConfig`, with day rollover and optional manual advance)
/// - **Countdown & Scheduled Events** (`N/A` / silent by default; pinned deterministically to `Adventure.clock`)
/// - **Live Situation Gauges** (1–3 crisp ground-truth pills synced with `CaseBoard` progress)
/// - **Dynamic Alliances & Relationships** (how characters feel about each other & the player)
/// - **Epistemic Knowledge** (who knows which secrets and who does NOT know them yet)
/// - **Reactive NPC Triggers** (deterministic standing orders like a guard blocking a doorway)
///
/// When all buckets are empty (`isEmpty == true`), the ledger emits zero prompt tokens and stays hidden in the UI.
struct WorldLedger: Codable, Hashable, Sendable {
    struct Countdown: Codable, Hashable, Sendable {
        /// What happens at `dueAt` (e.g. "glider enters upper-atmosphere shear").
        var label: String
        /// Authoritative story-clock minute (same scale as `Adventure.clock`) when the window closes.
        var dueAt: Int
        /// Concrete in-world consequence if time runs out (e.g. "upper-atmosphere shear tears the glider apart").
        var consequence: String = ""
        /// Latched true once `Adventure.clock >= dueAt` while active.
        var expired: Bool = false
        /// Set true once the crisis is resolved or the deadline no longer applies (returns to N/A).
        var cleared: Bool = false

        var isActive: Bool {
            !cleared && !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        /// Minutes remaining (`<= 0` means expired), or `nil` when inactive / N/A.
        func remaining(at clock: Int?) -> Int? {
            guard isActive, let clock else { return nil }
            return dueAt - clock
        }

        /// Human-readable remaining string (e.g. "16 minutes remaining", "EXPIRED (8 hours past deadline)").
        func remainingText(at clock: Int?) -> String? {
            guard let rem = remaining(at: clock) else { return nil }
            if rem > 0 {
                return "\(rem) minute\(rem == 1 ? "" : "s") remaining"
            }
            let over = abs(rem)
            if over == 0 { return "TIME UP (right now)" }
            if over >= 60 {
                let hrs = over / 60
                return "EXPIRED (\(hrs) hour\(hrs == 1 ? "" : "s") past deadline)"
            }
            return "EXPIRED (\(over) minute\(over == 1 ? "" : "s") past deadline)"
        }
    }

    struct SituationItem: Codable, Hashable, Identifiable, Sendable {
        var id: String
        var label: String
        var status: String
        var settled: Bool = false
    }

    /// Optional ticking deadline pinned to `Adventure.clock`. `nil` = N/A (silent, zero prompt tokens).
    var countdown: Countdown? = nil
    /// Optional 1–3 high-level world/mission state gauges. Empty = N/A (silent, zero prompt tokens).
    var situation: [SituationItem] = []
    /// Optional global calendar & navigation config from `WorldBlueprint`.
    var clockConfig: WorldClockConfig? = nil
    /// Optional timed world events evaluated deterministically against `Adventure.clock`.
    var events: [ScheduledEvent] = []
    /// Optional living relationship / alliance graph between characters (and "You").
    var relationships: [RelationshipEdge] = []
    /// Optional epistemic ledger tracking who knows which facts/secrets.
    var knowledge: [KnowledgeFact] = []
    /// Optional reactive NPC standing rules / triggers (e.g. guard at the door).
    var triggers: [WorldTrigger] = []
    /// World state flags set by triggers, clue discoveries, or mission resolution.
    var flags: [String] = []
    /// Queued directives from scheduled events that crossed `triggerAt` between turns.
    var pendingEventAlerts: [String] = []

    enum CodingKeys: String, CodingKey {
        case countdown, situation, clockConfig, events, relationships, knowledge, triggers, flags, pendingEventAlerts
    }

    init(
        countdown: Countdown? = nil,
        situation: [SituationItem] = [],
        clockConfig: WorldClockConfig? = nil,
        events: [ScheduledEvent] = [],
        relationships: [RelationshipEdge] = [],
        knowledge: [KnowledgeFact] = [],
        triggers: [WorldTrigger] = [],
        flags: [String] = [],
        pendingEventAlerts: [String] = []
    ) {
        self.countdown = countdown
        self.situation = situation
        self.clockConfig = clockConfig
        self.events = events
        self.relationships = relationships
        self.knowledge = knowledge
        self.triggers = triggers
        self.flags = flags
        self.pendingEventAlerts = pendingEventAlerts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        countdown = try? c.decodeIfPresent(Countdown.self, forKey: .countdown)
        situation = (try? c.decodeIfPresent([SituationItem].self, forKey: .situation)) ?? []
        clockConfig = try? c.decodeIfPresent(WorldClockConfig.self, forKey: .clockConfig)
        events = (try? c.decodeIfPresent([ScheduledEvent].self, forKey: .events)) ?? []
        relationships = (try? c.decodeIfPresent([RelationshipEdge].self, forKey: .relationships)) ?? []
        knowledge = (try? c.decodeIfPresent([KnowledgeFact].self, forKey: .knowledge)) ?? []
        triggers = (try? c.decodeIfPresent([WorldTrigger].self, forKey: .triggers)) ?? []
        flags = (try? c.decodeIfPresent([String].self, forKey: .flags)) ?? []
        pendingEventAlerts = (try? c.decodeIfPresent([String].self, forKey: .pendingEventAlerts)) ?? []
    }

    var hasActiveCountdown: Bool { countdown?.isActive == true }
    var hasActiveEvents: Bool { events.contains { !$0.fired && !$0.cancelled } }
    var isEmpty: Bool {
        !hasActiveCountdown
            && situation.isEmpty
            && events.isEmpty
            && relationships.isEmpty
            && knowledge.isEmpty
            && triggers.isEmpty
    }

    // MARK: - Blueprint Hydration & Flags

    /// Hydrates runtime ledger state from a portable `WorldBlueprint`.
    mutating func load(blueprint: WorldBlueprint, baseClock: Int?) {
        if let cfg = blueprint.clock {
            clockConfig = cfg
        }
        let origin = baseClock ?? blueprint.clock?.startMinute
        for f in blueprint.flags { setFlag(f) }
        events = blueprint.events.map { ev in
            var copy = ev.resetForExport()
            // Prerequisite-gated events stay completely dormant until `requiresFlag` is set.
            if copy.requiresFlag.isEmpty || hasFlag(copy.requiresFlag) {
                copy.triggerAt = copy.resolvedTriggerAt(baseClock: origin)
            } else {
                copy.triggerAt = nil
            }
            return copy
        }
        relationships = blueprint.relationships
        knowledge = blueprint.knowledge
        triggers = blueprint.triggers.map { $0.resetForExport() }
        // Promote an armed primary deadline event into the live countdown banner if none was manually set.
        if countdown == nil,
           let primary = events.first(where: { $0.isPrimaryDeadline && !$0.cancelled && $0.triggerAt != nil }),
           let due = primary.triggerAt {
            countdown = Countdown(
                label: primary.title,
                dueAt: due,
                consequence: primary.whatHappens
            )
        }
    }

    func hasFlag(_ flag: String) -> Bool {
        let clean = flag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        return flags.contains { $0.caseInsensitiveCompare(clean) == .orderedSame }
    }

    mutating func setFlag(_ flag: String) {
        let clean = flag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !hasFlag(clean) else { return }
        flags.append(clean)
    }

    // MARK: - Clock, Countdown & Scheduled Events

    /// Advances deadline expiration AND scheduled/sequential world events deterministically whenever `Adventure.clock` ticks.
    /// Returns a short trace note if the primary deadline expired or any scheduled event fired.
    @discardableResult
    mutating func tick(at clock: Int?) -> String? {
        var notes: [String] = []
        if var c = countdown, c.isActive, let clock {
            let rem = c.dueAt - clock
            if rem <= 0 && !c.expired {
                c.expired = true
                countdown = c
                notes.append("Deadline reached: \(c.label) (\(c.remainingText(at: clock) ?? "time up"))")
            }
        }
        let fired = advanceEvents(at: clock)
        for ev in fired {
            notes.append("Scheduled event fired: \(ev.title)")
        }
        return notes.isEmpty ? nil : notes.joined(separator: "; ")
    }

    /// Evaluates all scheduled & prerequisite-gated events against `clock`:
    /// - Cancels any event whose `cancelIfFlag` is set.
    /// - Keeps events with unmet `requiresFlag` dormant & hidden until that prerequisite completes,
    ///   then arms them for `clock + offsetMinutes` (0 = fires immediately).
    /// - Sets `setsFlag` when an event fires so downstream sequential events can chain cleanly.
    @discardableResult
    mutating func advanceEvents(at clock: Int?) -> [ScheduledEvent] {
        guard let clock else { return [] }
        var newlyFired: [ScheduledEvent] = []
        let maxPasses = max(1, events.count + 1)
        for _ in 0..<maxPasses {
            var chainedFlagSet = false
            for idx in events.indices {
                guard !events[idx].fired, !events[idx].cancelled else { continue }
                if !events[idx].cancelIfFlag.isEmpty && hasFlag(events[idx].cancelIfFlag) {
                    events[idx].cancelled = true
                    continue
                }
                if !events[idx].requiresFlag.isEmpty {
                    guard hasFlag(events[idx].requiresFlag) else { continue }
                    if events[idx].triggerAt == nil {
                        let due = clock + max(0, events[idx].offsetMinutes)
                        events[idx].triggerAt = due
                        if events[idx].isPrimaryDeadline && !hasActiveCountdown && due > clock {
                            countdown = Countdown(
                                label: events[idx].title,
                                dueAt: due,
                                consequence: events[idx].whatHappens
                            )
                        }
                    }
                }
                if let due = events[idx].triggerAt, clock >= due {
                    events[idx].fired = true
                    if !events[idx].setsFlag.isEmpty {
                        setFlag(events[idx].setsFlag)
                        chainedFlagSet = true
                    }
                    newlyFired.append(events[idx])
                    let desc = events[idx].whatHappens.trimmingCharacters(in: .whitespacesAndNewlines)
                    let alert = "SCHEDULED EVENT NOW (\(Continuity.clockText(clock))): \(events[idx].title) — \(desc.isEmpty ? "it happens right now." : desc)"
                    if !pendingEventAlerts.contains(alert) {
                        pendingEventAlerts.append(alert)
                    }
                }
            }
            if !chainedFlagSet { break }
        }
        return newlyFired
    }

    mutating func drainEventAlerts() -> [String] {
        let out = pendingEventAlerts
        pendingEventAlerts.removeAll()
        return out
    }

    /// Clears any active countdown back to N/A (e.g. once a mission resolves).
    mutating func clearCountdown() {
        countdown?.cleared = true
    }

    /// Creates a dynamic countdown when an open-ended or custom story explicitly establishes a time limit.
    static func makeCountdown(label: String, minutes: Int, at clock: Int?, consequence: String = "") -> Countdown? {
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, minutes > 0, minutes <= 720, let clock else { return nil }
        return Countdown(label: clean, dueAt: clock + minutes, consequence: consequence)
    }

    /// Parses a simple `"<minutes>: <event>"` or `"<minutes> min: <event>"` string from background
    /// `What changed?` without regexes. Returns `nil` for empty / N/A / invalid values.
    static func parseDynamicDeadline(_ raw: String, at clock: Int?) -> Countdown? {
        let trimmed = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
        let low = trimmed.lowercased()
        guard !trimmed.isEmpty,
              !["none", "nothing", "n/a", "na", "empty", "always empty", "0"].contains(low),
              let colonIdx = trimmed.firstIndex(of: ":") else { return nil }
        let left = trimmed[..<colonIdx].trimmingCharacters(in: .whitespacesAndNewlines)
        let right = trimmed[trimmed.index(after: colonIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = left.prefix(while: \.isNumber)
        guard !digits.isEmpty, let rawValue = Int(digits), rawValue > 0 else { return nil }
        let isHours = left.lowercased().contains("hour") || left.lowercased().contains("hr")
        let mins = isHours ? rawValue * 60 : rawValue
        return makeCountdown(label: String(right.prefix(80)), minutes: mins, at: clock)
    }

    // MARK: - Reactive NPC Triggers (Deterministic Evaluation)

    struct TriggerResult: Sendable {
        var directives: [String] = []
        var blockedExit: Bool = false
        var firedTitles: [String] = []
    }

    /// Deterministically checks all armed triggers for an event (door approach, room entry, topic, item, first meet).
    /// Zero LLM calls, zero prompt tokens while dormant; fires only when all hard conditions match.
    mutating func evaluateTriggers(
        when: WorldTrigger.When,
        target: String,
        room: String,
        presentPeople: [String],
        carrying: [String],
        knownCast: [String] = []
    ) -> TriggerResult {
        var result = TriggerResult()
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetWords = Continuity.wordSet(cleanTarget)

        for idx in triggers.indices {
            let t = triggers[idx]
            guard t.enabled, (!t.oneShot || !t.fired), t.when == when else { continue }
            if !t.requiresFlag.isEmpty && !hasFlag(t.requiresFlag) { continue }
            if !t.unlessFlag.isEmpty && hasFlag(t.unlessFlag) { continue }
            if !t.requiresRoom.isEmpty && t.requiresRoom.caseInsensitiveCompare(room) != .orderedSame { continue }

            // Actor check: if the rule belongs to a specific NPC in the cast, that NPC must be present here.
            // Inanimate fixtures/systems (e.g. "Ship's Computer", "Ready Room replicator") are NOT cast members
            // and should still fire in empty rooms when `knownCast` is supplied.
            if !t.actor.isEmpty {
                let actorFirst = Cards.first(t.actor).lowercased()
                let isCastMember = knownCast.isEmpty || knownCast.contains { c in
                    c.caseInsensitiveCompare(t.actor) == .orderedSame
                        || Cards.first(c).lowercased() == actorFirst
                }
                if isCastMember {
                    let present = presentPeople.contains { p in
                        p.caseInsensitiveCompare(t.actor) == .orderedSame
                            || Cards.first(p).lowercased() == actorFirst
                    }
                    if !present { continue }
                }
            }

            // Item absence check (e.g. guard blocks only while player lacks "brass pass").
            if !t.lacksItem.isEmpty {
                let neededWords = Continuity.wordSet(t.lacksItem)
                let hasItem = carrying.contains { item in
                    item.localizedCaseInsensitiveContains(t.lacksItem)
                        || Continuity.grounded(t.lacksItem, in: Continuity.wordSet(item), share: 0.6)
                        || (!neededWords.isEmpty && neededWords.isSubset(of: Continuity.wordSet(item)))
                }
                if hasItem { continue }
            }

            // Target check.
            let ruleTarget = t.target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !ruleTarget.isEmpty {
                let matched: Bool = {
                    if cleanTarget.contains(ruleTarget) || ruleTarget.contains(cleanTarget) && !cleanTarget.isEmpty {
                        return true
                    }
                    let ruleWords = Continuity.wordSet(ruleTarget)
                    return !ruleWords.isEmpty && Continuity.grounded(ruleTarget, in: targetWords, share: 0.6)
                }()
                if !matched { continue }
            }

            // Trigger fires!
            triggers[idx].fired = true
            if !t.setsFlag.isEmpty { setFlag(t.setsFlag) }
            if t.blocksExit && when == .approachesExit { result.blockedExit = true }
            let label = t.title.isEmpty ? "Rule" : t.title
            result.firedTitles.append(label)
            let dir = t.directive.trimmingCharacters(in: .whitespacesAndNewlines)
            if !dir.isEmpty {
                let prefix = t.blocksExit && when == .approachesExit
                    ? "BLOCKED EXIT (\(label) — the player stays in \(room), do NOT let them pass): "
                    : "ACTIVE RULE (\(label) — MUST HAPPEN IN THIS REPLY): "
                result.directives.append(prefix + dir)
            }
        }
        return result
    }

    // MARK: - Dynamic Alliances & Epistemic Propagation

    /// Shifts a relationship edge's trust (-2...+2) and stance, creating the edge if needed.
    @discardableResult
    mutating func shiftRelationship(from: String, to: String, delta: Int, reason: String = "") -> String? {
        let f = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !f.isEmpty, !t.isEmpty, delta != 0 else { return nil }
        if let idx = relationships.firstIndex(where: {
            ($0.from.caseInsensitiveCompare(f) == .orderedSame || Cards.first($0.from).caseInsensitiveCompare(Cards.first(f)) == .orderedSame) &&
            ($0.to.caseInsensitiveCompare(t) == .orderedSame || Cards.first($0.to).caseInsensitiveCompare(Cards.first(t)) == .orderedSame)
        }) {
            let before = relationships[idx].stance
            relationships[idx].shift(delta: delta, reason: reason)
            return "\(relationships[idx].from) → \(relationships[idx].to): \(before.label) → \(relationships[idx].stance.label)"
        }
        var edge = RelationshipEdge(from: f, to: t, stance: .neutral, trust: 0, note: reason)
        edge.shift(delta: delta, reason: reason)
        relationships.append(edge)
        return "\(edge.from) → \(edge.to): \(edge.stance.label)"
    }

    /// Pure deterministic room-level information spread (0 ms, 0 LLM calls):
    /// if a secret/fact known by the speaker or "You" is clearly shared aloud in this room,
    /// add `"You"` and every present listener in the room to `knownBy`.
    @discardableResult
    mutating func propagateKnowledge(spokenText: String, speaker: String, presentPeople: [String]) -> [String] {
        guard !knowledge.isEmpty, !spokenText.isEmpty else { return [] }
        let words = Continuity.wordSet(spokenText)
        guard words.count >= 4 else { return [] }
        var notes: [String] = []
        let audience = Array(Set(["You"] + presentPeople))
        for idx in knowledge.indices {
            let fact = knowledge[idx]
            let senderKnows = fact.isKnown(by: "You") || (!speaker.isEmpty && fact.isKnown(by: speaker))
            guard senderKnows, Continuity.grounded(fact.fact, in: words, share: 0.52) else { continue }
            let added = knowledge[idx].share(with: audience)
            if !added.isEmpty {
                notes.append("Knowledge shared (\(added.joined(separator: ", "))): \(Fovea.clip(fact.fact, 70))")
            }
        }
        return notes
    }

    // MARK: - Grounding Lines (Zero Tokens When Empty)

    /// Authoritative 1-line countdown grounding for `## RIGHT NOW` and the Opening prompt.
    /// Returns `nil` when no countdown is active (`N/A` -> 0 tokens).
    func countdownGroundingLine(at clock: Int?) -> String? {
        guard let c = countdown, c.isActive, let rem = c.remaining(at: clock) else { return nil }
        let dueText = Continuity.clockText(c.dueAt)
        if rem > 0 {
            let unit = rem == 1 ? "minute" : "minutes"
            return "Countdown (AUTHORITATIVE — every character uses this exact remaining time; never invent a different number): \(rem) \(unit) remaining until \(c.label) (due \(dueText))."
        }
        let cons = c.consequence.isEmpty ? "the window has closed" : c.consequence
        let pastText = c.remainingText(at: clock) ?? "time up"
        return "DEADLINE EXPIRED (\(pastText)): \(c.label) passed at \(dueText) — \(cons). React honestly to running out of time; never pretend minutes are still left."
    }

    /// Compact 1-line summary of the next 1–2 upcoming non-primary scheduled events (0 tokens when none).
    func upcomingEventsLine(at clock: Int?) -> String? {
        guard let clock else { return nil }
        let upcoming = events.filter { !$0.fired && !$0.cancelled && !$0.isPrimaryDeadline }
            .compactMap { ev -> (Int, ScheduledEvent)? in
                guard let due = ev.triggerAt, due > clock else { return nil }
                return (due - clock, ev)
            }
            .sorted { $0.0 < $1.0 }
            .prefix(2)
        guard !upcoming.isEmpty else { return nil }
        let parts = upcoming.map { rem, ev in
            "in \(rem) min (\(Continuity.clockText(clock + rem))): \(ev.title)"
        }
        return "Upcoming scheduled beats: \(parts.joined(separator: "; "))."
    }

    /// Authoritative 1-line live-situation summary for `## RIGHT NOW`.
    /// Emits ONLY settled or actively updated items—undiscovered `"Pending"` future poles stay
    /// hidden (`N/A` -> 0 tokens) so NPCs never spoil locked discoveries in other rooms.
    func situationGroundingLine() -> String? {
        guard !situation.isEmpty else { return nil }
        let substantive = situation.filter { $0.settled || $0.status.caseInsensitiveCompare("Pending") != .orderedSame }
        guard !substantive.isEmpty else { return nil }
        let pills = substantive.prefix(4).map { item in
            "\(item.label): \(item.status)\(item.settled ? " ✓" : "")"
        }.joined(separator: " · ")
        return "Live situation (ground truth — stay consistent and do NOT re-verify settled ✓ items): \(pills)."
    }

    /// Compact 1-line relationship summary scoped ONLY to characters present in this room or mentioned.
    func relationshipGroundingLine(present: [String], mentioned: [String] = []) -> String? {
        guard !relationships.isEmpty else { return nil }
        let relevant = Set((present + mentioned + ["You"]).map { Cards.first($0).lowercased() }.filter { !$0.isEmpty })
        let matching = relationships.filter { edge in
            let f = Cards.first(edge.from).lowercased()
            let t = Cards.first(edge.to).lowercased()
            return relevant.contains(f) && relevant.contains(t)
        }.prefix(4)
        guard !matching.isEmpty else { return nil }
        let parts = matching.map { e in
            let noteStr = e.note.isEmpty ? "" : " — \(Fovea.clip(e.note, 55))"
            return "\(Cards.first(e.from))→\(Cards.first(e.to)): \(e.stance.label)\(noteStr)"
        }
        return "Alliances here: \(parts.joined(separator: "; "))."
    }

    /// Compact epistemic grounding for the active speaker: emits ONLY what this speaker actually knows,
    /// completely foveating unknown secrets out of the prompt so small models never leak them via pink-elephant recall.
    func knowledgeGroundingLines(forSpeaker speaker: String, present: [String]) -> [String] {
        guard !knowledge.isEmpty else { return [] }
        let target = !speaker.isEmpty ? speaker : (present.first ?? "")
        guard !target.isEmpty else { return [] }
        var known: [String] = []
        for item in knowledge {
            let clean = item.fact.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, item.isKnown(by: target) else { continue }
            known.append(Fovea.clip(clean, 115))
        }
        guard !known.isEmpty else { return [] }
        return ["Private knowledge held by \(target) (speak naturally in first person—never say '\(Cards.first(target)) knows'): \(known.prefix(3).joined(separator: "; "))."]
    }

    /// Deterministically syncs situation gauges, world flags, knowledge, and countdown state with `CaseBoard` progress (0 LLM calls).
    mutating func sync(with board: CaseBoard) {
        func set(_ id: String, label: String, status: String, settled: Bool) {
            if let idx = situation.firstIndex(where: { $0.id == id }) {
                situation[idx].label = label
                situation[idx].status = status
                situation[idx].settled = settled
            } else {
                situation.append(SituationItem(id: id, label: label, status: status, settled: settled))
            }
        }

        // Mirror discovered clue IDs into world flags so triggers & scheduled events can react deterministically.
        for clue in board.clues where clue.discovered {
            setFlag(clue.id)
        }
        if board.resolved {
            setFlag("mission_resolved")
        }
        // Cancel any scheduled event whose `cancelIfFlag` is now set.
        for idx in events.indices where !events[idx].cancelled && !events[idx].fired {
            if !events[idx].cancelIfFlag.isEmpty && hasFlag(events[idx].cancelIfFlag) {
                events[idx].cancelled = true
            }
        }

        let ids = Set(board.clues.map(\.id))
        let has: (String) -> Bool = { id in board.clue(id: id)?.discovered == true }

        if ids.contains("orbital_decay") && ids.contains("tractor_flare") && ids.contains("pilot_motive") {
            // The Quiet Orbit
            if has("tractor_flare") {
                if let ki = knowledge.firstIndex(where: { $0.id == "k_aurora_rig" }) { _ = knowledge[ki].share(with: ["You"]) }
            }
            if has("pilot_motive") {
                if let ki = knowledge.firstIndex(where: { $0.id == "k_pilot_identity" }) { _ = knowledge[ki].share(with: ["You"]) }
            }
            if board.resolved {
                set("cover", label: "Cover", status: "Preserved unseen", settled: true)
                set("deflector", label: "Deflector Rig", status: "Aurora cushion complete", settled: true)
                set("glider", label: "Glider", status: "Safely landed at island clinic", settled: true)
            } else {
                set("cover", label: "Cover",
                    status: has("tractor_flare") ? "Masked ion-flare plan ready" : (has("orbital_decay") ? "Strict silent orbit (no raw tractor)" : "Intact (silent orbit)"),
                    settled: has("tractor_flare"))
                set("deflector", label: "Deflector Rig",
                    status: has("tractor_flare") ? "Reserve power routed & charging" : "Unconfigured (needs Engineering)",
                    settled: has("tractor_flare"))
                set("glider", label: "Glider",
                    status: has("pilot_motive") ? "Mother & feverish child on weather channel" : "Losing altitude above Caldera IV",
                    settled: has("pilot_motive"))
            }
        } else if ids.contains("cryo_drop") && ids.contains("amp_margin") && ids.contains("crew_window") {
            // Flight Director: Tranquility Loop
            if has("amp_margin") {
                if let ki = knowledge.firstIndex(where: { $0.id == "k_amp_bus" }) { _ = knowledge[ki].share(with: ["You"]) }
            }
            if has("crew_window") {
                if let ki = knowledge.firstIndex(where: { $0.id == "k_goldstone" }) { _ = knowledge[ki].share(with: ["You"]) }
            }
            if board.resolved {
                set("odyssey", label: "Odyssey-4", status: "Free-return burn locked", settled: true)
                set("amp_bus", label: "12-Amp Bus", status: "Checklist active", settled: true)
                set("goldstone", label: "Crew & Goldstone", status: "Cleared & acquired", settled: true)
            } else {
                set("odyssey", label: "Odyssey-4",
                    status: has("cryo_drop") ? "Cryo Tank 2 lost; Fuel Cell 1 bleeding" : "Cryo O2 alarm flashing",
                    settled: has("cryo_drop"))
                set("amp_bus", label: "12-Amp Bus",
                    status: has("amp_margin") ? "Verified live on hardware (14h O2 margin)" : "Unverified (needs EECOM Sim Bay)",
                    settled: has("amp_margin"))
                set("goldstone", label: "Crew & Goldstone",
                    status: has("crew_window") ? "CO2 cleared & 18s SPS burn locked" : "Pending Flight Surgeon & dish lock",
                    settled: has("crew_window"))
            }
        } else if ids.contains("missing_patrol") && ids.contains("crater_signal") && ids.contains("barrage_shift") {
            // Butte de Warlencourt: The Durham Line
            if has("crater_signal") {
                if let ki = knowledge.firstIndex(where: { $0.id == "k_crater" }) { _ = knowledge[ki].share(with: ["You"]) }
            }
            if has("barrage_shift") {
                if let ki = knowledge.firstIndex(where: { $0.id == "k_barrage_short" }) { _ = knowledge[ki].share(with: ["You"]) }
            }
            if board.resolved {
                set("patrol", label: "Missing Patrol", status: "Safely back in Snag Trench", settled: true)
                set("wire", label: "Fullerphone Wire", status: "Spliced & bearing shifted", settled: true)
                set("barrage", label: "05:30 Barrage", status: "Lifted safely past crater", settled: true)
            } else {
                set("patrol", label: "Missing Patrol",
                    status: has("crater_signal") ? "Alive in chalk crater (60 yds short of wire)" : "Missing in no-man's-land",
                    settled: has("crater_signal"))
                set("wire", label: "Fullerphone Wire",
                    status: has("barrage_shift") ? "Spliced & B Battery shifted off crater" : "Severed (needs Signals & Aid Sap)",
                    settled: has("barrage_shift"))
                set("barrage", label: "05:30 Barrage",
                    status: has("barrage_shift") ? "Corrected onto German wire" : "Zeroed 200 yds short",
                    settled: has("barrage_shift"))
            }
        } else {
            // Generic custom Guided Story projection (spoiler-free: uses clue title, never raw other-room names that could confuse the opening scene).
            for clue in board.clues.prefix(3) {
                set(clue.id,
                    label: clue.title.isEmpty ? clue.room : clue.title,
                    status: clue.discovered ? "Confirmed" : "Pending",
                    settled: clue.discovered)
            }
        }

        if board.resolved {
            clearCountdown()
        }
    }

    /// Markdown export lines for debug traces.
    func markdownLines(at clock: Int?) -> [String] {
        var lines: [String] = []
        if let cfg = clockConfig {
            lines.append("- World Clock: \(cfg.formattedDateTime(clock: clock))")
        }
        if let c = countdown, c.isActive {
            let rem = c.remainingText(at: clock) ?? "active"
            lines.append("- Countdown: \(rem) until \(c.label) (due \(Continuity.clockText(c.dueAt)))")
        }
        for ev in events {
            let status: String = {
                if ev.cancelled { return "cancelled" }
                if ev.fired { return "fired" }
                if let due = ev.triggerAt { return "at \(Continuity.clockText(due))" }
                if !ev.requiresFlag.isEmpty { return "waiting on \(ev.requiresFlag)" }
                return "+\(ev.offsetMinutes)m"
            }()
            lines.append("- Event [\(status)]: \(ev.title)")
        }
        for item in situation {
            lines.append("- \(item.label): \(item.status)\(item.settled ? " [✓]" : "")")
        }
        for edge in relationships {
            lines.append("- Alliance: \(edge.from) → \(edge.to) (\(edge.stance.label), trust \(edge.trust))\(edge.note.isEmpty ? "" : " — \(edge.note)")")
        }
        for k in knowledge {
            let who = k.knownBy.isEmpty ? "nobody yet" : k.knownBy.joined(separator: ", ")
            lines.append("- Knowledge [\(who)]: \(k.fact)")
        }
        for t in triggers {
            let st = !t.enabled ? "disabled" : (t.fired ? "fired" : "armed")
            lines.append("- Trigger [\(st)]: \(t.title) (\(t.when.rawValue) \(t.target))")
        }
        return lines
    }
}

/// Compact central organizer card displayed in `WorldView` whenever there is an active countdown,
/// scheduled events, live situation gauges, alliances, knowledge, triggers, commitments, or props.
/// Supports optional live Director Controls (push global clock forward, toggle triggers) during playtesting.
struct WorldLedgerView: View {
    let adventure: Adventure
    var shareURL: URL? = nil
    var onAdvanceClock: ((Int) -> Void)? = nil
    var onToggleTrigger: ((String) -> Void)? = nil

    @State private var expanded = false
    @State private var showDetails = false
    @State private var revealUpcomingEvents = false

    private var activeCommitments: [String] {
        var out = adventure.activeThreads
        for w in adventure.whereabouts where w.here != false && !w.heading.isEmpty {
            let note = "\(Cards.first(w.name)) → \(w.heading)"
            if !out.contains(where: { $0.caseInsensitiveCompare(note) == .orderedSame }) {
                out.append(note)
            }
        }
        return out
    }

    private var propCustody: [(owner: String, items: [String])] {
        var rows: [(String, [String])] = []
        if !adventure.carrying.isEmpty {
            rows.append(("You", adventure.carrying))
        }
        var seen = Set<String>()
        for r in adventure.rooms {
            for p in r.people where p.kind == .person && !p.holding.isEmpty {
                let key = p.name.lowercased()
                guard seen.insert(key).inserted else { continue }
                let label = Continuity.unnamed(Cards.first(p.name), in: adventure)
                rows.append((label, p.holding))
            }
        }
        return rows
    }

    private var clockLabel: String? {
        if let cfg = adventure.ledger.clockConfig {
            return cfg.formattedDateTime(clock: adventure.clock)
        }
        if let clock = adventure.clock {
            return Continuity.clockText(clock)
        }
        return nil
    }

    /// Excludes situation rows that simply mirror a `CaseBoard` Story Pole so plot points are never displayed twice.
    private var nonDuplicateSituation: [WorldLedger.SituationItem] {
        guard let board = adventure.caseBoard else { return adventure.ledger.situation }
        let poleIDs = Set(board.clues.map { $0.id.lowercased() })
        let poleTitles = Set(board.clues.map { $0.title.lowercased() })
        return adventure.ledger.situation.filter { item in
            !poleIDs.contains(item.id.lowercased()) && !poleTitles.contains(item.label.lowercased())
        }
    }

    private var connectedRooms: [String] {
        adventure.rooms.map(\.name).filter { $0.caseInsensitiveCompare(adventure.location) != .orderedSame }
    }

    private var hasExpandableWorldState: Bool {
        !adventure.ledger.events.isEmpty
            || !adventure.ledger.relationships.isEmpty
            || !adventure.ledger.knowledge.isEmpty
            || !adventure.ledger.triggers.isEmpty
    }

    var shouldShow: Bool {
        adventure.caseBoard != nil || !adventure.ledger.isEmpty || !activeCommitments.isEmpty || !propCustody.isEmpty || onAdvanceClock != nil
    }

    var body: some View {
        if shouldShow {
            VStack(alignment: .leading, spacing: 10) {
                if !expanded {
                    minimizedBar
                } else {
                    expandedHeader

                    if let c = adventure.ledger.countdown, c.isActive {
                        let rem = c.remaining(at: adventure.clock) ?? 0
                        let urgent = rem <= 5
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: rem <= 0 ? "exclamationmark.triangle.fill" : "timer")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(rem <= 0 ? .red : (urgent ? .orange : Theme.accent))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.remainingText(at: adventure.clock) ?? "Active")
                                    .font(.caption.bold().monospacedDigit())
                                    .foregroundStyle(rem <= 0 ? .red : (urgent ? .orange : Theme.fg))
                                Text("Until \(c.label) · due \(Continuity.clockText(c.dueAt))")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.dim)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background((rem <= 0 ? Color.red : (urgent ? Color.orange : Theme.accent)).opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 8))
                    }

                    if let board = adventure.caseBoard {
                        PoleMapView(
                            board: board,
                            currentRoom: adventure.location,
                            connectedRooms: connectedRooms,
                            shareURL: shareURL,
                            defaultAuthorMode: false,
                            defaultCollapsed: false,
                            embedded: true
                        )
                    }

                    if !nonDuplicateSituation.isEmpty {
                        if adventure.caseBoard != nil { Divider() }
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(nonDuplicateSituation) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Image(systemName: item.settled ? "checkmark.circle.fill" : "circle.dashed")
                                        .font(.caption2)
                                        .foregroundStyle(item.settled ? .green : Theme.dim)
                                    Text(item.label + ":")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.fg)
                                    Text(item.status)
                                        .font(.caption)
                                        .foregroundStyle(item.settled ? Theme.fg : Theme.dim)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    if let onAdvanceClock, adventure.clock != nil {
                        if adventure.caseBoard != nil || !nonDuplicateSituation.isEmpty { Divider() }
                        HStack(spacing: 6) {
                            Text("Push clock:")
                            .font(.caption2.bold())
                            .foregroundStyle(Theme.dim)
                        ForEach([(5, "+5m"), (15, "+15m"), (60, "+1h"), (480, "+8h")], id: \.0) { mins, label in
                            Button(label) {
                                onAdvanceClock(mins)
                            }
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Theme.bg, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.line))
                            .foregroundStyle(Theme.fg)
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }

                if hasExpandableWorldState {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showDetails.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.caption2)
                                .foregroundStyle(Theme.accent)
                            let summaryParts = [
                                adventure.ledger.events.isEmpty ? nil : "\(adventure.ledger.events.count) events",
                                adventure.ledger.relationships.isEmpty ? nil : "\(adventure.ledger.relationships.count) alliances",
                                adventure.ledger.knowledge.isEmpty ? nil : "\(adventure.ledger.knowledge.count) secrets",
                                adventure.ledger.triggers.isEmpty ? nil : "\(adventure.ledger.triggers.count) rules"
                            ].compactMap { $0 }.joined(separator: " · ")
                            Text(summaryParts)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.fg)
                            Spacer()
                            Image(systemName: showDetails ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    .buttonStyle(.plain)

                    if showDetails {
                        Divider()
                        if !adventure.ledger.events.isEmpty {
                            scheduledEventsSection
                        }
                        if !adventure.ledger.relationships.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Alliances")
                                    .font(.caption2.bold())
                                    .foregroundStyle(Theme.dim)
                                ForEach(adventure.ledger.relationships) { edge in
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text("\(Cards.first(edge.from)) → \(Cards.first(edge.to))")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Theme.fg)
                                        Text(edge.stance.label)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(stanceColor(edge.stance).opacity(0.16), in: Capsule())
                                            .foregroundStyle(stanceColor(edge.stance))
                                        if !edge.note.isEmpty {
                                            Text(edge.note)
                                                .font(.caption2)
                                                .foregroundStyle(Theme.dim)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                        if !adventure.ledger.knowledge.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Who Knows What")
                                    .font(.caption2.bold())
                                    .foregroundStyle(Theme.dim)
                                ForEach(adventure.ledger.knowledge) { k in
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(k.fact)
                                            .font(.caption)
                                            .foregroundStyle(Theme.fg)
                                        Text("Known by: \(k.knownBy.isEmpty ? "nobody yet" : k.knownBy.map { $0 == "You" ? "You" : Cards.first($0) }.joined(separator: ", "))")
                                            .font(.caption2)
                                            .foregroundStyle(Theme.dim)
                                    }
                                }
                            }
                        }
                        if !adventure.ledger.triggers.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Standing Rules & Triggers")
                                    .font(.caption2.bold())
                                    .foregroundStyle(Theme.dim)
                                ForEach(adventure.ledger.triggers) { trig in
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Image(systemName: !trig.enabled ? "pause.circle" : (trig.fired ? "checkmark.seal.fill" : (trig.blocksExit ? "hand.raised.fill" : "bolt.fill")))
                                            .font(.caption2)
                                            .foregroundStyle(!trig.enabled ? Theme.dim : (trig.fired ? .green : (trig.blocksExit ? .orange : Theme.accent)))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(trig.title.isEmpty ? trig.target : trig.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(trig.enabled ? Theme.fg : Theme.dim)
                                            Text("\(trig.when.label): \(trig.target)\(trig.blocksExit ? " · blocks exit" : "")")
                                                .font(.caption2)
                                                .foregroundStyle(Theme.dim)
                                        }
                                        Spacer()
                                        if let onToggleTrigger {
                                            Button(trig.enabled ? "Armed" : "Off") {
                                                onToggleTrigger(trig.id)
                                            }
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Theme.bg, in: Capsule())
                                            .overlay(Capsule().strokeBorder(Theme.line))
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if !activeCommitments.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Active Plan")
                            .font(.caption2.bold())
                            .foregroundStyle(Theme.dim)
                        ForEach(activeCommitments, id: \.self) { line in
                            Text("• " + line)
                                .font(.caption)
                                .foregroundStyle(Theme.fg)
                        }
                    }
                }

                if !propCustody.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 3) {
                        Text("In Hand")
                            .font(.caption2.bold())
                            .foregroundStyle(Theme.dim)
                        Text(propCustody.map { "\($0.owner): \($0.items.joined(separator: ", "))" }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(Theme.dim)
                    }
                }
                }
            }
            .padding(expanded ? 12 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
        }
    }

    private var minimizedBar: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { expanded = true }
        } label: {
            HStack(spacing: 8) {
                if let board = adventure.caseBoard {
                    PoleWizardRow(board: board)
                } else {
                    Label("Director's Ledger", systemImage: "clock.badge.checkmark")
                        .font(.subheadline.bold())
                        .foregroundStyle(Theme.accent)
                    if let clockLabel {
                        Text(clockLabel)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let c = adventure.ledger.countdown, c.isActive {
                    let rem = c.remaining(at: adventure.clock) ?? 0
                    let urgent = rem <= 5
                    Label(rem <= 0 ? "0m" : "\(rem)m", systemImage: rem <= 0 ? "exclamationmark.triangle.fill" : "timer")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(rem <= 0 ? .red : (urgent ? .orange : Theme.dim))
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.dim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            adventure.caseBoard.map { "\(PoleWizardRow(board: $0).accessibilitySummary) Tap to open Director's Ledger." }
                ?? "Director's Ledger. Tap to expand."
        )
    }

    private var expandedHeader: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { expanded = false }
        } label: {
            HStack(spacing: 8) {
                Label("Director's Ledger", systemImage: "clock.badge.checkmark")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.accent)
                Spacer()
                if let clockLabel {
                    Text(clockLabel)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.up")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.dim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Collapse Director's Ledger")
    }

    @ViewBuilder
    private var scheduledEventsSection: some View {
        let visibleEvents = adventure.ledger.events.filter { ev in
            revealUpcomingEvents || ev.fired || ev.cancelled || (ev.isPrimaryDeadline && ev.triggerAt != nil)
        }
        let hiddenCount = adventure.ledger.events.count - visibleEvents.count

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Scheduled Events")
                    .font(.caption2.bold())
                    .foregroundStyle(Theme.dim)
                Spacer()
                if hiddenCount > 0 || revealUpcomingEvents {
                    Button(revealUpcomingEvents ? "Hide upcoming" : "Peek \(hiddenCount) hidden (spoilers)") {
                        withAnimation(.easeOut(duration: 0.15)) { revealUpcomingEvents.toggle() }
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                }
            }
            if visibleEvents.isEmpty {
                Text("No surprises triggered yet (\(hiddenCount) queued in director timeline).")
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
            } else {
                ForEach(visibleEvents) { ev in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: ev.cancelled ? "xmark.circle" : (ev.fired ? "bolt.circle.fill" : (ev.triggerAt == nil ? "lock.fill" : "clock")))
                            .font(.caption2)
                            .foregroundStyle(ev.cancelled ? Theme.dim : (ev.fired ? .orange : (ev.triggerAt == nil ? Theme.dim : Theme.accent)))
                        Text(ev.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ev.cancelled ? Theme.dim : Theme.fg)
                        Spacer()
                        if let due = ev.triggerAt {
                            Text(Continuity.clockText(due))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Theme.dim)
                        } else if !ev.requiresFlag.isEmpty {
                            Text("after \(ev.requiresFlag)")
                                .font(.caption2)
                                .foregroundStyle(Theme.dim)
                        }
                    }
                }
            }
        }
    }

    private func stanceColor(_ stance: RelationshipEdge.Stance) -> Color {
        switch stance {
        case .allied: return .green
        case .warm: return Theme.accent
        case .neutral: return Theme.dim
        case .wary: return .orange
        case .rival: return .red
        }
    }
}
