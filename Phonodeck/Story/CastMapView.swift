import SwiftUI

/// World-level Cast Map displayed directly above `RoomMapView`.
///
/// Shows every room with its exact cast occupants (plus sitting/standing posture icons and any
/// active heading), a live "In Transit" strip whenever a character is moving between rooms, and
/// an "Away" strip only when someone has explicitly gone offstage. Tapping any room jumps
/// `RoomMapView` directly to that room's 1 m grid.
struct CastMapView: View {
    let adventure: Adventure
    @Binding var selectedRoomID: UUID?

    private static let transitTint = Color(red: 0.95, green: 0.72, blue: 0.42)

    private var activeRoomID: UUID? {
        selectedRoomID ?? adventure.roomID
    }

    var body: some View {
        let rooms = adventure.rooms
        let undrawn = CastMap.undrawnOccupiedRooms(in: adventure)
        let inTransit = transitEntries()
        let offstage = offstageEntries()
        if !rooms.isEmpty || !undrawn.isEmpty || !inTransit.isEmpty || !offstage.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "person.3.sequence.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                    Text("Cast Map")
                        .font(.caption.bold())
                        .foregroundStyle(Theme.fg)
                    Spacer(minLength: 0)
                    let total = 1 + adventure.cast.filter { !$0.isPlayer }.count
                    Text("\(total) accounted for")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }

                if !rooms.isEmpty || !undrawn.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(rooms) { r in
                                roomCard(r)
                            }
                            ForEach(undrawn) { bucket in
                                undrawnRoomCard(name: bucket.room, people: bucket.people)
                            }
                        }
                    }
                }

                if !inTransit.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(inTransit) { item in
                            HStack(spacing: 6) {
                                Image(systemName: "figure.walk")
                                    .font(.caption2)
                                    .foregroundStyle(Self.transitTint)
                                Text("\(displayName(item.name)): \(item.from) → \(item.to)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Self.transitTint)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Self.transitTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                if !offstage.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption2)
                            .foregroundStyle(Theme.dim)
                        Text("Away: " + offstage.map { "\(displayName($0.name)) (\($0.whereText))" }.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(Theme.dim)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(10)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
        }
    }

    @ViewBuilder
    private func undrawnRoomCard(name: String, people: [Whereabout]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.caption2)
                    .foregroundStyle(Self.transitTint)
                Text(name)
                    .font(.caption.bold())
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(people) { w in
                    HStack(spacing: 4) {
                        Image(systemName: "figure.walk")
                            .font(.system(size: 9))
                            .foregroundStyle(Self.transitTint)
                        Text(displayName(w.name))
                            .font(.caption2)
                            .foregroundStyle(Theme.fg)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minWidth: 112, alignment: .leading)
        .background(Self.transitTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Self.transitTint.opacity(0.45), style: StrokeStyle(lineWidth: 0.9, dash: [4, 3]))
        )
    }

    @ViewBuilder
    private func roomCard(_ room: Room) -> some View {
        let isHere = room.id == adventure.roomID
        let isSelected = room.id == activeRoomID
        let occupants = occupantsIn(room)
        Button {
            withAnimation(.snappy) {
                selectedRoomID = (room.id == adventure.roomID) ? nil : room.id
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    if isHere {
                        Image(systemName: "location.fill")
                            .font(.caption2)
                            .foregroundStyle(Theme.accent)
                    }
                    Text(room.name)
                        .font(.caption.bold())
                        .foregroundStyle(isSelected ? Theme.accent : Theme.fg)
                        .lineLimit(1)
                }

                if occupants.isEmpty {
                    Text("empty")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(occupants, id: \.id) { occ in
                            HStack(spacing: 4) {
                                Image(systemName: occ.sitting ? "chair.fill" : "figure.stand")
                                    .font(.system(size: 9))
                                    .foregroundStyle(occ.isPlayer ? Theme.accent : Theme.dim)
                                Text(occ.label)
                                    .font(.caption2.weight(occ.isPlayer ? .semibold : .regular))
                                    .foregroundStyle(occ.isPlayer ? Theme.accent : Theme.fg)
                                    .lineLimit(1)
                                if !occ.heading.isEmpty {
                                    Text("→ \(occ.heading)")
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(Self.transitTint)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minWidth: 112, alignment: .leading)
            .background(
                (isSelected ? Theme.accent.opacity(0.12) : Theme.bg.opacity(0.45)),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Theme.accent.opacity(0.7) : Theme.line, lineWidth: isSelected ? 1.2 : 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private struct OccupantChip {
        let id: String
        let label: String
        let isPlayer: Bool
        let sitting: Bool
        let heading: String
    }

    private struct TransitChip: Identifiable {
        var id: String { name }
        let name: String
        let from: String
        let to: String
    }

    private struct OffstageChip: Identifiable {
        var id: String { name }
        let name: String
        let whereText: String
    }

    private func occupantsIn(_ room: Room) -> [OccupantChip] {
        var out: [OccupantChip] = []
        if let me = room.player {
            out.append(OccupantChip(id: "player", label: "You", isPlayer: true, sitting: me.on != nil, heading: ""))
        }
        let meFirst = Cards.first(adventure.playerName).lowercased()
        var addedNames = Set<String>()

        // First from the drawn room grid (exact live sitting/standing state).
        for p in room.people where p.kind == .person {
            let w = adventure.whereabouts.first { CastMap.matches($0, name: p.name, in: adventure) }
            let heading = w?.heading ?? ""
            out.append(OccupantChip(
                id: p.id.uuidString,
                label: displayName(p.name),
                isPlayer: false,
                sitting: p.on != nil,
                heading: heading
            ))
            addedNames.insert(p.name.lowercased())
        }

        // Also include anyone CastMap places in this room even before the next sync pass.
        for w in adventure.whereabouts {
            let f = Cards.first(w.name).lowercased()
            guard !f.isEmpty, f != meFirst, f != "you" else { continue }
            let place = w.place ?? CastMap.inferredPlace(for: w, in: adventure, fallbackRoom: adventure.location)
            guard place.isIn(room.name) else { continue }
            let canonical = Cards.card(for: w, in: adventure)?.name ?? w.name
            guard !addedNames.contains(canonical.lowercased()) else { continue }
            out.append(OccupantChip(
                id: canonical,
                label: displayName(canonical),
                isPlayer: false,
                sitting: w.posture == .sitting,
                heading: w.heading
            ))
            addedNames.insert(canonical.lowercased())
        }

        return out
    }

    private func transitEntries() -> [TransitChip] {
        adventure.whereabouts.compactMap { w in
            if case .inTransit(let from, let to, _) = w.place {
                let name = Cards.card(for: w, in: adventure)?.name ?? w.name
                return TransitChip(name: name, from: from, to: to)
            }
            return nil
        }
    }

    private func offstageEntries() -> [OffstageChip] {
        adventure.whereabouts.compactMap { w in
            if case .offstage(let whereText) = w.place {
                let name = Cards.card(for: w, in: adventure)?.name ?? w.name
                return OffstageChip(name: name, whereText: whereText.isEmpty ? "away" : whereText)
            }
            return nil
        }
    }

    private func displayName(_ name: String) -> String {
        if adventure.nameless,
           let e = adventure.lore.first(where: { $0.kind == .person && !$0.isPlayer && $0.name.caseInsensitiveCompare(name) == .orderedSame }),
           !e.known, !e.byPlayer, !e.role.isEmpty {
            let r = Continuity.roleLabel(e.role)
            return r.prefix(1).uppercased() + r.dropFirst()
        }
        return Cards.first(name)
    }
}
