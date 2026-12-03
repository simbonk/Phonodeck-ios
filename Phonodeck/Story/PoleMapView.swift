import SwiftUI

/// Visual Story Poles Map for both players (spoiler-free flow + notes) and story authors
/// (full A→B→C→D pole graph showing Hook, Trigger, Resolution, Gravity Pull, Next Poles, Finale, and `.phonodeck` export).
struct PoleMapView: View {
    let board: CaseBoard
    var currentRoom: String = ""
    var connectedRooms: [String] = []
    var shareURL: URL? = nil
    var defaultAuthorMode: Bool = false

    @State private var showAuthorMap: Bool = false

    init(
        board: CaseBoard,
        currentRoom: String = "",
        connectedRooms: [String] = [],
        shareURL: URL? = nil,
        defaultAuthorMode: Bool = false
    ) {
        self.board = board
        self.currentRoom = currentRoom
        self.connectedRooms = connectedRooms
        self.shareURL = shareURL
        self.defaultAuthorMode = defaultAuthorMode
        _showAuthorMap = State(initialValue: defaultAuthorMode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Text(board.objective)
                .font(.footnote)
                .foregroundStyle(Theme.fg)

            statusBanner

            flowStrip

            if showAuthorMap {
                authorBlueprint
            } else {
                playerNotes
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
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
    }

    // MARK: - Header & Status

    private var header: some View {
        HStack(spacing: 8) {
            Label(showAuthorMap ? "Story Poles Blueprint" : "Mission Notes",
                  systemImage: showAuthorMap ? "point.3.connected.trianglepath.dotted" : "checklist")
                .font(.subheadline.bold())
                .foregroundStyle(Theme.accent)
            Spacer()
            Text("\(board.discoveredCount) / \(board.clues.count)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(board.isReadyForFinale ? .green : Theme.dim)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showAuthorMap.toggle() }
            } label: {
                Label(showAuthorMap ? "Player View" : "Author Map",
                      systemImage: showAuthorMap ? "eye.slash" : "map")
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
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if board.resolved {
            Label("Mission complete! Linger and talk as long as you like.", systemImage: "trophy.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        } else if board.isReadyForFinale {
            Label("All key poles resolved — ready for your final decision or command whenever you're ready.", systemImage: "checkmark.seal.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: - Horizontal Directed Pole Flow Strip

    private var flowStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(board.clues.enumerated()), id: \.element.id) { idx, clue in
                    poleChip(clue)
                    if idx < board.clues.count - 1 {
                        Image(systemName: "arrow.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.dim.opacity(0.7))
                    }
                }
                Image(systemName: "arrow.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.dim.opacity(0.7))
                finaleChip
            }
            .padding(.vertical, 2)
        }
    }

    private func poleChip(_ clue: CaseClue) -> some View {
        let isHere = !currentRoom.isEmpty && clue.room.caseInsensitiveCompare(currentRoom) == .orderedSame
        let label: String = {
            if showAuthorMap || clue.stage != .unseen {
                return clue.room.isEmpty ? clue.title : clue.room
            }
            return clue.gateKind == .requiresClue ? "Secret Well" : (clue.room.isEmpty ? "Unexplored" : clue.room)
        }()
        let icon: String = {
            switch clue.stage {
            case .resolved: return "checkmark.circle.fill"
            case .hooked: return "circle.inset.filled"
            case .unseen: return clue.gateKind == .requiresClue ? "sparkle" : "circle"
            }
        }()
        let tint: Color = {
            switch clue.stage {
            case .resolved: return .green
            case .hooked: return Theme.accent
            case .unseen: return isHere ? Theme.fg : Theme.dim
            }
        }()
        return HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
            Text(label)
                .font(.caption2.weight(isHere || clue.stage == .hooked ? .bold : .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(tint)
        .background(tint.opacity(clue.stage == .unseen ? 0.08 : 0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(isHere ? Theme.accent.opacity(0.7) : Color.clear, lineWidth: 1))
    }

    private var finaleChip: some View {
        let tint: Color = board.resolved ? .green : (board.isReadyForFinale ? Theme.accent : Theme.dim)
        return HStack(spacing: 4) {
            Image(systemName: board.resolved ? "trophy.fill" : "flag.checkered")
                .font(.caption2)
            Text("Finale")
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(tint)
        .background(tint.opacity(board.isReadyForFinale || board.resolved ? 0.18 : 0.08), in: Capsule())
    }

    // MARK: - Player Mode (Spoiler-Free)

    @ViewBuilder
    private var playerNotes: some View {
        let activeHooks = board.hookedClues()
        if !activeHooks.isEmpty {
            Divider()
            ForEach(activeHooks) { clue in
                VStack(alignment: .leading, spacing: 2) {
                    Text("◉ In progress (\(clue.room.isEmpty ? clue.sourceName : clue.room)): \(clue.title)")
                        .font(.caption.bold())
                        .foregroundStyle(Theme.accent)
                    Text("Work this out with \(clue.sourceName) before moving on.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
            }
        }
        if !board.discoveredClues.isEmpty {
            Divider()
            ForEach(board.discoveredClues) { clue in
                VStack(alignment: .leading, spacing: 2) {
                    Text("✓ " + clue.title)
                        .font(.caption.bold())
                        .foregroundStyle(Theme.fg)
                    Text(clue.detail)
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
            }
        }
    }

    // MARK: - Author Map Mode (Full A→B→C→D Blueprint)

    private var authorBlueprint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Author View — full A→B→C→D poles & gravity pulls (contains spoilers)")
                .font(.caption2)
                .foregroundStyle(Theme.dim)

            ForEach(board.clues) { clue in
                authorPoleCard(clue)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("Finale", systemImage: "flag.checkered")
                        .font(.caption.bold())
                        .foregroundStyle(board.resolved ? .green : Theme.accent)
                    Spacer()
                    Text("Activates at \(board.readyThreshold) / \(board.clues.count) resolved")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
                Text(board.finalePrompt)
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line.opacity(0.7)))
        }
    }

    private func authorPoleCard(_ clue: CaseClue) -> some View {
        let isHere = !currentRoom.isEmpty && clue.room.caseInsensitiveCompare(currentRoom) == .orderedSame
        let stageText: String = {
            switch clue.stage {
            case .unseen: return "Unseen"
            case .hooked: return "Stage A · Hooked"
            case .resolved: return "Stage C→D · Resolved"
            }
        }()
        let stageColor: Color = {
            switch clue.stage {
            case .unseen: return Theme.dim
            case .hooked: return Theme.accent
            case .resolved: return .green
            }
        }()
        let nextTitles = clue.nextPoles.compactMap { id in
            board.clue(id: id).map { "\($0.title) (\($0.room.isEmpty ? $0.sourceName : $0.room))" } ?? id
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(clue.title)
                    .font(.caption.bold())
                    .foregroundStyle(Theme.fg)
                Spacer(minLength: 4)
                Text(stageText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(stageColor)
            }
            HStack(spacing: 6) {
                Text("\(clue.room.isEmpty ? "Any room" : clue.room) · \(clue.sourceName)")
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
                if isHere {
                    Text("HERE")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Theme.accent.opacity(0.22), in: Capsule())
                        .foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 4)
                Text(clue.gateLabel)
                    .font(.caption2)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.fg.opacity(0.08), in: Capsule())
                    .foregroundStyle(Theme.dim)
            }
            if !clue.hook.isEmpty {
                beatRow("A · Hook", clue.hook, color: Theme.accent)
            } else if !clue.hint.isEmpty {
                beatRow("A · Ripple", clue.hint, color: Theme.accent)
            }
            if !clue.trigger.isEmpty {
                beatRow("B · Trigger", clue.trigger, color: Theme.dim)
            }
            beatRow("C · Resolve", clue.detail, color: .green)
            if !clue.pull.isEmpty {
                beatRow("D · Pull", clue.pull, color: Theme.accent)
            }
            if !nextTitles.isEmpty {
                Text("→ Next: " + nextTitles.joined(separator: " · "))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isHere ? Theme.accent.opacity(0.6) : Theme.line.opacity(0.7)))
    }

    private func beatRow(_ label: String, _ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.caption2.bold())
                .foregroundStyle(color)
                .frame(width: 64, alignment: .leading)
            Text(text)
                .font(.caption2)
                .foregroundStyle(Theme.fg.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
