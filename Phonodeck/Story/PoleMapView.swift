import SwiftUI

/// Compact single-row step wizard (`✓ — ✓ — ③ — 4 — 5  Main Engineering`) shared by `WorldLedgerView`
/// (minimized default state) and standalone `PoleMapView`.
struct PoleWizardRow: View {
    let board: CaseBoard

    private var totalPoints: Int { board.clues.count + 1 }
    private var completedPoints: Int { board.discoveredCount + (board.resolved ? 1 : 0) }

    var currentLabel: String {
        if board.resolved { return "Complete" }
        if board.isReadyForFinale { return "Finale ready" }
        if let next = board.nextClue {
            return next.room.isEmpty ? next.title : next.room
        }
        return "Story Progress"
    }

    var accessibilitySummary: String {
        "Story progress: \(completedPoints) of \(totalPoints), \(currentLabel)."
    }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(Array(board.clues.enumerated()), id: \.element.id) { idx, clue in
                    let isNext = board.nextClue?.id == clue.id
                    dot(number: idx + 1, done: clue.discovered, active: isNext && !clue.discovered)
                    Rectangle()
                        .fill(clue.discovered ? Color.green.opacity(0.6) : Theme.line)
                        .frame(width: 8, height: 1.5)
                }
                dot(number: totalPoints, done: board.resolved, active: board.isReadyForFinale && !board.resolved)
            }
            Text(currentLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(board.resolved ? .green : Theme.fg)
                .lineLimit(1)
        }
    }

    private func dot(number: Int, done: Bool, active: Bool) -> some View {
        ZStack {
            Circle()
                .fill(done ? Color.green.opacity(0.22) : (active ? Theme.accent.opacity(0.24) : Theme.fg.opacity(0.08)))
                .frame(width: 18, height: 18)
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.green)
            } else {
                Text("\(number)")
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(active ? Theme.accent : Theme.dim)
            }
        }
        .overlay(
            Circle().strokeBorder(done ? Color.green.opacity(0.55) : (active ? Theme.accent.opacity(0.7) : Theme.line), lineWidth: 1)
        )
    }
}

/// Simple, readable 4-Plot-Point Storyboard for both players (spoiler-free) and story writers
/// (plain-text view of each Plot Point, what's Hidden to discover, and what Triggers moving to the next).
struct PoleMapView: View {
    let board: CaseBoard
    var currentRoom: String = ""
    var connectedRooms: [String] = []
    var shareURL: URL? = nil
    var defaultAuthorMode: Bool = false
    var defaultCollapsed: Bool = false
    var embedded: Bool = false

    @State private var showAuthorMap: Bool = false
    @State private var expanded: Bool = true

    init(
        board: CaseBoard,
        currentRoom: String = "",
        connectedRooms: [String] = [],
        shareURL: URL? = nil,
        defaultAuthorMode: Bool = false,
        defaultCollapsed: Bool = false,
        embedded: Bool = false
    ) {
        self.board = board
        self.currentRoom = currentRoom
        self.connectedRooms = connectedRooms
        self.shareURL = shareURL
        self.defaultAuthorMode = defaultAuthorMode
        self.defaultCollapsed = defaultCollapsed
        self.embedded = embedded
        _showAuthorMap = State(initialValue: defaultAuthorMode)
        _expanded = State(initialValue: embedded ? true : !defaultCollapsed)
    }

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 10) {
            if !expanded && !embedded {
                compactWizardBar
            } else {
                header
                Text(board.objective)
                    .font(.footnote)
                    .foregroundStyle(Theme.fg)

                statusBanner

                if showAuthorMap {
                    authorStoryboard
                } else {
                    playerStoryboard
                }

                if !connectedRooms.isEmpty {
                    Divider()
                    Text("Connected rooms: " + connectedRooms.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }

                if let url = shareURL {
                    Divider()
                    ShareLink(item: url) {
                        Label("Share Story Blueprint (.phonodeck)", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                }
            }
        }
        if embedded {
            content
        } else {
            content
                .padding(expanded ? 12 : 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
        }
    }

    // MARK: - Header, Compact Wizard & Status

    private var totalPoints: Int { board.clues.count + 1 }
    private var completedPoints: Int { board.discoveredCount + (board.resolved ? 1 : 0) }

    private var compactWizardBar: some View {
        let wizard = PoleWizardRow(board: board)
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { expanded = true }
        } label: {
            HStack(spacing: 8) {
                wizard
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.dim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(wizard.accessibilitySummary) Tap to expand.")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label(showAuthorMap ? "Story Blueprint" : "Story Progress",
                  systemImage: showAuthorMap ? "list.number" : "checklist")
                .font(.subheadline.bold())
                .foregroundStyle(Theme.accent)
            Spacer()
            Text("\(completedPoints) / \(totalPoints)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(board.resolved || board.isReadyForFinale ? .green : Theme.dim)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showAuthorMap.toggle() }
            } label: {
                Label(showAuthorMap ? "Hide Spoilers" : "Show Spoilers",
                      systemImage: showAuthorMap ? "eye.slash" : "eye")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        showAuthorMap ? Theme.accent.opacity(0.20) : Theme.fg.opacity(0.08),
                        in: Capsule()
                    )
                    .foregroundStyle(showAuthorMap ? Theme.accent : Theme.dim)
            }
            .buttonStyle(.plain)
            if defaultCollapsed && !embedded {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded = false }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.dim)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse story progress")
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if board.resolved {
            Label("Story complete! Linger and talk as long as you like.", systemImage: "trophy.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        } else if board.isReadyForFinale {
            Label("All discoveries are in — give your final command whenever you're ready.", systemImage: "checkmark.seal.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: - Player View (Spoiler-Free 4-Point List)

    private var playerStoryboard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            ForEach(Array(board.clues.enumerated()), id: \.element.id) { idx, clue in
                let isHere = !currentRoom.isEmpty && clue.room.caseInsensitiveCompare(currentRoom) == .orderedSame
                let isNext = board.nextClue?.id == clue.id
                HStack(alignment: .top, spacing: 8) {
                    Text("\(idx + 1)")
                        .font(.caption2.bold().monospacedDigit())
                        .frame(width: 20, height: 20)
                        .background(
                            (clue.discovered ? Color.green : (isNext ? Theme.accent : Theme.fg.opacity(0.12))).opacity(clue.discovered || isNext ? 0.22 : 1),
                            in: Circle()
                        )
                        .foregroundStyle(clue.discovered ? .green : (isNext ? Theme.accent : Theme.dim))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(clue.title)
                                .font(.caption.bold())
                                .foregroundStyle(clue.discovered || isNext ? Theme.fg : Theme.dim)
                            if isNext && !clue.discovered {
                                Text(isHere ? "HERE" : "NEXT")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Theme.accent.opacity(0.22), in: Capsule())
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        if clue.discovered {
                            Text(clue.detail)
                                .font(.caption)
                                .foregroundStyle(Theme.dim)
                        } else if clue.stage == .hooked {
                            Text("Something hidden to uncover with \(clue.sourceName) here.")
                                .font(.caption)
                                .foregroundStyle(Theme.accent)
                        } else if isNext {
                            Text("\(clue.room.isEmpty ? "Explore" : clue.room) · \(clue.sourceName)")
                                .font(.caption)
                                .foregroundStyle(Theme.fg.opacity(0.85))
                        } else {
                            Text("\(clue.room.isEmpty ? "Later" : clue.room) · \(clue.sourceName)")
                                .font(.caption)
                                .foregroundStyle(Theme.dim.opacity(0.7))
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 8) {
                Text("\(board.clues.count + 1)")
                    .font(.caption2.bold().monospacedDigit())
                    .frame(width: 20, height: 20)
                    .background(
                        (board.resolved ? Color.green : (board.isReadyForFinale ? Theme.accent : Theme.fg.opacity(0.12))).opacity(board.resolved || board.isReadyForFinale ? 0.22 : 1),
                        in: Circle()
                    )
                    .foregroundStyle(board.resolved ? .green : (board.isReadyForFinale ? Theme.accent : Theme.dim))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Finale")
                        .font(.caption.bold())
                        .foregroundStyle(board.resolved || board.isReadyForFinale ? Theme.fg : Theme.dim)
                    Text(board.resolved
                         ? "Completed."
                         : (board.isReadyForFinale ? "Ready for your final command." : "Unlocks once all discoveries are uncovered."))
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
            }
        }
    }

    // MARK: - Author View (4 Plain-Text Plot Points: Plot Point · Hidden · Trigger → Next)

    private var authorStoryboard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            ForEach(Array(board.clues.enumerated()), id: \.element.id) { idx, clue in
                authorPointCard(number: idx + 1, clue: clue)
            }
            finalePointCard(number: board.clues.count + 1)
        }
    }

    private func authorPointCard(number: Int, clue: CaseClue) -> some View {
        let isHere = !currentRoom.isEmpty && clue.room.caseInsensitiveCompare(currentRoom) == .orderedSame
        let nextName: String = {
            if let firstNext = clue.nextPoles.first, let target = board.clue(id: firstNext) {
                return "\(target.title) (\(target.room))"
            }
            return "Finale"
        }()
        let statusText = clue.discovered ? "Discovered ✓" : (clue.stage == .hooked ? "In room" : "Hidden")
        let statusColor: Color = clue.discovered ? .green : (clue.stage == .hooked ? Theme.accent : Theme.dim)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(number). \(clue.title)")
                    .font(.caption.bold())
                    .foregroundStyle(Theme.fg)
                if isHere {
                    Text("HERE")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Theme.accent.opacity(0.22), in: Capsule())
                        .foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 4)
                Text(statusText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor)
            }
            Text("\(clue.room.isEmpty ? "Any room" : clue.room) · \(clue.sourceName)")
                .font(.caption2)
                .foregroundStyle(Theme.dim)

            if !clue.hook.isEmpty {
                simpleRow("Plot point", clue.hook, color: Theme.fg)
            }
            simpleRow("Hidden", clue.detail, color: Theme.accent)
            simpleRow("Trigger → Next", "\(clue.trigger.isEmpty ? "Ask or explore" : clue.trigger) → \(nextName)", color: .green)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isHere ? Theme.accent.opacity(0.6) : Theme.line.opacity(0.7)))
    }

    private func finalePointCard(number: Int) -> some View {
        let statusText = board.resolved ? "Complete ✓" : (board.isReadyForFinale ? "Ready" : "Waiting")
        let statusColor: Color = board.resolved ? .green : (board.isReadyForFinale ? Theme.accent : Theme.dim)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(number). Finale")
                    .font(.caption.bold())
                    .foregroundStyle(Theme.fg)
                Spacer(minLength: 4)
                Text(statusText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor)
            }
            simpleRow("Payoff", board.finalePrompt, color: Theme.accent)
            simpleRow("Trigger", "Give your final decision or command once \(board.readyThreshold) discoveries are in.", color: .green)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(board.isReadyForFinale ? Color.green.opacity(0.5) : Theme.line.opacity(0.7)))
    }

    private func simpleRow(_ label: String, _ text: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.fg.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
