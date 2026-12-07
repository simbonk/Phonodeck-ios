import Foundation
import SwiftUI

/// Central, optional "Director's Ledger" for world-level coherence alongside `CastMap` and `CaseBoard`:
/// - **Countdown Clock** (`N/A` / `nil` by default in casual hangouts; pinned deterministically to `Adventure.clock` when active)
/// - **Live Situation Gauges** (1–3 crisp ground-truth pills updated deterministically as story beats settle)
///
/// When both are empty (`isEmpty == true`), the ledger emits zero prompt tokens and stays hidden in the UI.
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

    var hasActiveCountdown: Bool { countdown?.isActive == true }
    var isEmpty: Bool { !hasActiveCountdown && situation.isEmpty }

    /// Advances deadline expiration deterministically whenever `Adventure.clock` ticks forward.
    /// Returns a short trace note if the deadline just expired on this tick.
    @discardableResult
    mutating func tick(at clock: Int?) -> String? {
        guard var c = countdown, c.isActive, let clock else { return nil }
        let rem = c.dueAt - clock
        if rem <= 0 && !c.expired {
            c.expired = true
            countdown = c
            return "Deadline reached: \(c.label) (\(c.remainingText(at: clock) ?? "time up"))"
        }
        return nil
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

    /// Authoritative 1-line live-situation summary for `## RIGHT NOW`.
    /// Returns `nil` when empty (`N/A` -> 0 tokens).
    func situationGroundingLine() -> String? {
        guard !situation.isEmpty else { return nil }
        let pills = situation.prefix(4).map { item in
            "\(item.label): \(item.status)\(item.settled ? " ✓" : "")"
        }.joined(separator: " · ")
        return "Live situation (ground truth — stay consistent and do NOT re-verify settled ✓ items): \(pills)."
    }

    /// Deterministically syncs situation gauges and countdown state with `CaseBoard` progress (0 LLM calls).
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

        let ids = Set(board.clues.map(\.id))
        let has: (String) -> Bool = { id in board.clue(id: id)?.discovered == true }

        if ids.contains("orbital_decay") && ids.contains("tractor_flare") && ids.contains("pilot_motive") {
            // The Quiet Orbit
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
            // Generic custom Guided Story projection (spoiler-free: only shows clue titles, never hidden details).
            for clue in board.clues.prefix(3) {
                set(clue.id,
                    label: clue.room.isEmpty ? clue.title : clue.room,
                    status: clue.discovered ? "\(clue.title) (confirmed)" : "Pending",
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
        if let c = countdown, c.isActive {
            let rem = c.remainingText(at: clock) ?? "active"
            lines.append("- Countdown: \(rem) until \(c.label) (due \(Continuity.clockText(c.dueAt)))")
        }
        for item in situation {
            lines.append("- \(item.label): \(item.status)\(item.settled ? " [✓]" : "")")
        }
        return lines
    }
}

/// Compact central organizer card displayed in `WorldView` whenever there is an active countdown,
/// live situation gauges, active commitments, or held key props. Automatically hidden when all are N/A.
struct WorldLedgerView: View {
    let adventure: Adventure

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

    var shouldShow: Bool {
        !adventure.ledger.isEmpty || !activeCommitments.isEmpty || !propCustody.isEmpty
    }

    var body: some View {
        if shouldShow {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("Director's Ledger", systemImage: "clock.badge.checkmark")
                        .font(.subheadline.bold())
                        .foregroundStyle(Theme.accent)
                    Spacer()
                    if let clock = adventure.clock {
                        Text(Continuity.clockText(clock))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Theme.dim)
                    }
                }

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

                if !adventure.ledger.situation.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(adventure.ledger.situation) { item in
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
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
        }
    }
}
