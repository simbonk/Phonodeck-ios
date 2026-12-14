import SwiftUI

/// Visual Room Map & Editor tab inside `StoryStudioView`: shows an interactive live 2D floorplan
/// compiled deterministically by `Placer` and lets authors tap to select & move furniture, doors,
/// windows, You, and every NPC — enabling instant ~3-second dive-in launch!
struct StoryRoomsTabView: View {
    @Binding var draft: Experience
    @State private var expandedRoomIDs: Set<String> = []

    private var frame: SpatialFrame {
        draft.blueprint?.clock?.spatialFrame ?? .compass
    }

    private var rooms: [RoomSpec] {
        draft.blueprint?.rooms ?? []
    }

    private var castSheets: [WorldDossier.CharacterSheet] {
        draft.dossier?.characters ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Caps(text: "Prebuilt Rooms & Layouts (\(rooms.count))", color: Theme.accent)
                Text("Worlds with rooms skip the slow on-device room builder and dive straight into the opening scene (~3s). Tap items on the map to reposition furniture, doors, windows, or cast.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if rooms.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No prebuilt rooms yet.")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                    Text("Add rooms below—or open the AI Wizard (wand icon) to generate a complete JSON skeleton including connected room layouts.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }

            ForEach(rooms) { spec in
                let isOpen = expandedRoomIDs.contains(spec.id)
                let isStart = spec.isStartingRoom || (rooms.firstIndex(where: \.isStartingRoom) == nil && rooms.first?.id == spec.id)

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            if isOpen { expandedRoomIDs.remove(spec.id) } else { expandedRoomIDs.insert(spec.id) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isStart ? "house.fill" : "square.split.2x2")
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(spec.name.isEmpty ? "Untitled Room" : spec.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Theme.fg)
                                    if isStart {
                                        Text("START")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Theme.accent.opacity(0.16), in: Capsule())
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                                Text("\(spec.width)×\(spec.depth) m · \(spec.doors.count) door\(spec.doors.count == 1 ? "" : "s") · \(spec.windows.count) win · \(spec.objects.count) items · \(spec.people.count) cast")
                                    .font(.caption)
                                    .foregroundStyle(Theme.dim)
                            }
                            Spacer()
                            Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                                .font(.caption)
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    .buttonStyle(.plain)

                    if isOpen, let idx = (draft.blueprint?.rooms ?? []).firstIndex(where: { $0.id == spec.id }) {
                        roomEditor(index: idx, isStart: isStart)
                    }
                }
                .padding(12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(isStart ? Theme.accent.opacity(0.45) : Theme.line))
            }

            Button {
                var bp = draft.blueprint ?? WorldBlueprint()
                let isFirst = bp.rooms.isEmpty
                let newRoom = RoomSpec(
                    name: isFirst ? "Main Room" : "Room \(bp.rooms.count + 1)",
                    type: "room",
                    width: 8,
                    depth: 6,
                    doors: isFirst ? [] : [RoomSpec.DoorSpec(wall: .south, leadsTo: bp.rooms.first?.name ?? "")],
                    objects: [
                        RoomSpec.ObjectSpec(name: "wooden table", icon: "table", zone: "the centre"),
                        RoomSpec.ObjectSpec(name: "wooden chair", icon: "chair", zone: "beside the wooden table")
                    ],
                    isStartingRoom: isFirst
                )
                bp.rooms.append(newRoom)
                draft.blueprint = bp
                expandedRoomIDs.insert(newRoom.id)
            } label: {
                Label("Add Room", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
        .onAppear {
            if expandedRoomIDs.isEmpty, let first = rooms.first {
                expandedRoomIDs.insert(first.id)
            }
        }
    }

    // MARK: - Expanded Room Editor

    private func roomEditor(index idx: Int, isStart: Bool) -> some View {
        let spec = draft.blueprint?.rooms[safe: idx] ?? RoomSpec()
        let compiled = spec.compile(playerName: "You", includePlayer: isStart, castSheets: castSheets)

        let specBinding = Binding<RoomSpec>(
            get: { draft.blueprint?.rooms[safe: idx] ?? RoomSpec() },
            set: { updated in
                var bp = draft.blueprint ?? WorldBlueprint()
                guard bp.rooms.indices.contains(idx) else { return }
                bp.rooms[idx] = updated
                draft.blueprint = bp
            }
        )

        func bindStr(_ kp: WritableKeyPath<RoomSpec, String>) -> Binding<String> {
            Binding(
                get: { draft.blueprint?.rooms[safe: idx]?[keyPath: kp] ?? "" },
                set: { val in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.rooms.indices.contains(idx) else { return }
                    bp.rooms[idx][keyPath: kp] = val
                    draft.blueprint = bp
                }
            )
        }

        return VStack(alignment: .leading, spacing: 10) {
            Divider()

            // Interactive 2D Floorplan Editor
            MiniRoomFloorplan(room: compiled, spec: specBinding, frame: frame, isStart: isStart)

            roomField("Room Name", text: bindStr(\.name), placeholder: "Exact room name (matches Cast & Plot)")

            HStack(spacing: 12) {
                Stepper("W: \(spec.width)m", value: Binding(
                    get: { draft.blueprint?.rooms[safe: idx]?.width ?? 8 },
                    set: { v in
                        var bp = draft.blueprint ?? WorldBlueprint()
                        guard bp.rooms.indices.contains(idx) else { return }
                        bp.rooms[idx].width = max(5, min(14, v))
                        draft.blueprint = bp
                    }
                ), in: 5...14)
                .font(.caption.weight(.semibold))

                Stepper("D: \(spec.depth)m", value: Binding(
                    get: { draft.blueprint?.rooms[safe: idx]?.depth ?? 6 },
                    set: { v in
                        var bp = draft.blueprint ?? WorldBlueprint()
                        guard bp.rooms.indices.contains(idx) else { return }
                        bp.rooms[idx].depth = max(4, min(12, v))
                        draft.blueprint = bp
                    }
                ), in: 4...12)
                .font(.caption.weight(.semibold))
            }

            Toggle("Starting Room (player opens here)", isOn: Binding(
                get: { isStart },
                set: { on in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.rooms.indices.contains(idx) else { return }
                    if on {
                        for j in bp.rooms.indices { bp.rooms[j].isStartingRoom = (j == idx) }
                    } else {
                        bp.rooms[idx].isStartingRoom = false
                    }
                    draft.blueprint = bp
                }
            ))
            .font(.caption.weight(.semibold))
            .tint(Theme.accent)

            roomEditorField("Sensory Description", text: bindStr(\.description), placeholder: "1–2 sentences describing what the room looks & feels like")
            roomField("Background Sound / Ambience", text: bindStr(\.ambience), placeholder: "e.g. Rain tapping the skylight, soft jazz on the gramophone")
            roomField("Outside View / Weather", text: bindStr(\.outside), placeholder: "e.g. October drizzle tapping the glass")

            // Doors
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Doors & Exits", systemImage: "door.left.hand.open")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                    Spacer()
                    Button {
                        var bp = draft.blueprint ?? WorldBlueprint()
                        guard bp.rooms.indices.contains(idx) else { return }
                        bp.rooms[idx].doors.append(RoomSpec.DoorSpec(wall: .north, leadsTo: ""))
                        draft.blueprint = bp
                    } label: {
                        Label("Add Door", systemImage: "plus").font(.caption2.bold())
                    }
                    .buttonStyle(.bordered)
                }
                ForEach(spec.doors.indices, id: \.self) { di in
                    HStack(spacing: 6) {
                        Picker("Wall", selection: Binding(
                            get: { draft.blueprint?.rooms[safe: idx]?.doors[safe: di]?.wall ?? .north },
                            set: { w in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx), bp.rooms[idx].doors.indices.contains(di) else { return }
                                bp.rooms[idx].doors[di].wall = w
                                bp.rooms[idx].doors[di].at = nil
                                draft.blueprint = bp
                            }
                        )) {
                            ForEach(Wall.allCases, id: \.self) { w in
                                Text(w.label(in: frame).capitalized).tag(w)
                            }
                        }
                        .pickerStyle(.menu)

                        TextField("Leads to room name", text: Binding(
                            get: { draft.blueprint?.rooms[safe: idx]?.doors[safe: di]?.leadsTo ?? "" },
                            set: { v in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx), bp.rooms[idx].doors.indices.contains(di) else { return }
                                bp.rooms[idx].doors[di].leadsTo = v
                                draft.blueprint = bp
                            }
                        ))
                        .font(.caption)
                        .textFieldStyle(.roundedBorder)

                        Button(role: .destructive) {
                            var bp = draft.blueprint ?? WorldBlueprint()
                            guard bp.rooms.indices.contains(idx), bp.rooms[idx].doors.indices.contains(di) else { return }
                            bp.rooms[idx].doors.remove(at: di)
                            draft.blueprint = bp
                        } label: {
                            Image(systemName: "trash").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }
                }
            }

            // Windows & Viewports
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Windows & Viewports", systemImage: "window.horizontal")
                        .font(.caption.bold())
                        .foregroundStyle(.cyan)
                    Spacer()
                    Button {
                        var bp = draft.blueprint ?? WorldBlueprint()
                        guard bp.rooms.indices.contains(idx) else { return }
                        bp.rooms[idx].windows.append(RoomSpec.WindowSpec(wall: .east, view: ""))
                        draft.blueprint = bp
                    } label: {
                        Label("Add Window", systemImage: "plus").font(.caption2.bold())
                    }
                    .buttonStyle(.bordered)
                }
                ForEach(spec.windows.indices, id: \.self) { wi in
                    HStack(spacing: 6) {
                        Picker("Wall", selection: Binding(
                            get: { draft.blueprint?.rooms[safe: idx]?.windows[safe: wi]?.wall ?? .east },
                            set: { w in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx), bp.rooms[idx].windows.indices.contains(wi) else { return }
                                bp.rooms[idx].windows[wi].wall = w
                                bp.rooms[idx].windows[wi].at = nil
                                draft.blueprint = bp
                            }
                        )) {
                            ForEach(Wall.allCases, id: \.self) { w in
                                Text(w.label(in: frame).capitalized).tag(w)
                            }
                        }
                        .pickerStyle(.menu)

                        TextField("View outside (e.g. Mars orbit & gantry)", text: Binding(
                            get: { draft.blueprint?.rooms[safe: idx]?.windows[safe: wi]?.view ?? "" },
                            set: { v in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx), bp.rooms[idx].windows.indices.contains(wi) else { return }
                                bp.rooms[idx].windows[wi].view = v
                                draft.blueprint = bp
                            }
                        ))
                        .font(.caption)
                        .textFieldStyle(.roundedBorder)

                        Button(role: .destructive) {
                            var bp = draft.blueprint ?? WorldBlueprint()
                            guard bp.rooms.indices.contains(idx), bp.rooms[idx].windows.indices.contains(wi) else { return }
                            bp.rooms[idx].windows.remove(at: wi)
                            draft.blueprint = bp
                        } label: {
                            Image(systemName: "trash").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }
                }
            }

            // Furniture & Props
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Furniture & Props").font(.caption.bold()).foregroundStyle(Theme.dim)
                    Spacer()
                    Button {
                        var bp = draft.blueprint ?? WorldBlueprint()
                        guard bp.rooms.indices.contains(idx) else { return }
                        bp.rooms[idx].objects.append(RoomSpec.ObjectSpec(name: "wooden table", icon: "table", zone: "the centre"))
                        draft.blueprint = bp
                    } label: {
                        Label("Add Item", systemImage: "plus").font(.caption2.bold())
                    }
                    .buttonStyle(.bordered)
                }
                ForEach(spec.objects.indices, id: \.self) { oi in
                    let obj = spec.objects[oi]
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            TextField("Name (e.g. mahogany bar)", text: Binding(
                                get: { draft.blueprint?.rooms[safe: idx]?.objects[safe: oi]?.name ?? "" },
                                set: { v in
                                    var bp = draft.blueprint ?? WorldBlueprint()
                                    guard bp.rooms.indices.contains(idx), bp.rooms[idx].objects.indices.contains(oi) else { return }
                                    bp.rooms[idx].objects[oi].name = v
                                    draft.blueprint = bp
                                }
                            ))
                            .font(.caption.weight(.semibold))
                            .textFieldStyle(.roundedBorder)

                            Picker("Icon", selection: Binding(
                                get: {
                                    let raw = draft.blueprint?.rooms[safe: idx]?.objects[safe: oi]?.icon ?? ""
                                    return RoomSpec.availableIcons.contains(raw) ? raw : "table"
                                },
                                set: { ic in
                                    var bp = draft.blueprint ?? WorldBlueprint()
                                    guard bp.rooms.indices.contains(idx), bp.rooms[idx].objects.indices.contains(oi) else { return }
                                    bp.rooms[idx].objects[oi].icon = ic
                                    draft.blueprint = bp
                                }
                            )) {
                                ForEach(RoomSpec.availableIcons, id: \.self) { ic in
                                    Text(ic).tag(ic)
                                }
                            }
                            .pickerStyle(.menu)

                            Button(role: .destructive) {
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx), bp.rooms[idx].objects.indices.contains(oi) else { return }
                                bp.rooms[idx].objects.remove(at: oi)
                                draft.blueprint = bp
                            } label: {
                                Image(systemName: "trash").font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.red)
                        }
                        HStack(spacing: 6) {
                            TextField("Zone (e.g. by the north wall, the centre, on the desk)", text: Binding(
                                get: { draft.blueprint?.rooms[safe: idx]?.objects[safe: oi]?.zone ?? "" },
                                set: { v in
                                    var bp = draft.blueprint ?? WorldBlueprint()
                                    guard bp.rooms.indices.contains(idx), bp.rooms[idx].objects.indices.contains(oi) else { return }
                                    bp.rooms[idx].objects[oi].zone = v
                                    bp.rooms[idx].objects[oi].x = nil
                                    bp.rooms[idx].objects[oi].y = nil
                                    draft.blueprint = bp
                                }
                            ))
                            .font(.caption2)
                            .padding(6)
                            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 6))

                            if let px = obj.x, let py = obj.y {
                                Text("(\(px),\(py))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        TextField("Reads / close-inspection details (optional)", text: Binding(
                            get: { draft.blueprint?.rooms[safe: idx]?.objects[safe: oi]?.details ?? "" },
                            set: { v in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx), bp.rooms[idx].objects.indices.contains(oi) else { return }
                                bp.rooms[idx].objects[oi].details = v
                                draft.blueprint = bp
                            }
                        ), axis: .vertical)
                        .lineLimit(1...3)
                        .font(.caption2)
                        .padding(6)
                        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }

            // Player start spot (on starting room)
            if isStart {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Where You Start").font(.caption.bold()).foregroundStyle(Theme.accent)
                        if let px = spec.playerX, let py = spec.playerY {
                            Text("(\(px),\(py))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    HStack(spacing: 6) {
                        TextField("Zone (e.g. on the command chair)", text: Binding(
                            get: { draft.blueprint?.rooms[safe: idx]?.playerZone ?? "" },
                            set: { val in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx) else { return }
                                bp.rooms[idx].playerZone = val
                                bp.rooms[idx].playerX = nil
                                bp.rooms[idx].playerY = nil
                                draft.blueprint = bp
                            }
                        ))
                        .font(.caption)
                        .textFieldStyle(.roundedBorder)
                        TextField("Facing (e.g. Tala)", text: bindStr(\.playerFacing))
                            .font(.caption)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            // People placed in this room
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Characters Placed Here").font(.caption.bold()).foregroundStyle(Theme.dim)
                    Spacer()
                    Button {
                        var bp = draft.blueprint ?? WorldBlueprint()
                        guard bp.rooms.indices.contains(idx) else { return }
                        let suggestion = castSheets.first(where: { $0.room.caseInsensitiveCompare(spec.name) == .orderedSame })?.name
                            ?? castSheets.first?.name ?? ""
                        bp.rooms[idx].people.append(RoomSpec.PersonPlacement(name: suggestion, zone: "the centre", facing: isStart ? "you" : "the door"))
                        draft.blueprint = bp
                    } label: {
                        Label("Place NPC", systemImage: "plus").font(.caption2.bold())
                    }
                    .buttonStyle(.bordered)
                }
                ForEach(spec.people.indices, id: \.self) { pi in
                    let person = spec.people[pi]
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            TextField("Character Name", text: Binding(
                                get: { draft.blueprint?.rooms[safe: idx]?.people[safe: pi]?.name ?? "" },
                                set: { v in
                                    var bp = draft.blueprint ?? WorldBlueprint()
                                    guard bp.rooms.indices.contains(idx), bp.rooms[idx].people.indices.contains(pi) else { return }
                                    bp.rooms[idx].people[pi].name = v
                                    draft.blueprint = bp
                                }
                            ))
                            .font(.caption.weight(.semibold))
                            .textFieldStyle(.roundedBorder)

                            if let px = person.x, let py = person.y {
                                Text("(\(px),\(py))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.orange)
                            }

                            Button(role: .destructive) {
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx), bp.rooms[idx].people.indices.contains(pi) else { return }
                                bp.rooms[idx].people.remove(at: pi)
                                draft.blueprint = bp
                            } label: {
                                Image(systemName: "trash").font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.red)
                        }
                        HStack(spacing: 6) {
                            TextField("Zone (e.g. behind the bar, on the chair)", text: Binding(
                                get: { draft.blueprint?.rooms[safe: idx]?.people[safe: pi]?.zone ?? "" },
                                set: { v in
                                    var bp = draft.blueprint ?? WorldBlueprint()
                                    guard bp.rooms.indices.contains(idx), bp.rooms[idx].people.indices.contains(pi) else { return }
                                    bp.rooms[idx].people[pi].zone = v
                                    bp.rooms[idx].people[pi].x = nil
                                    bp.rooms[idx].people[pi].y = nil
                                    draft.blueprint = bp
                                }
                            ))
                            .font(.caption2)
                            .padding(6)
                            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 6))

                            TextField("Holding (comma-sep)", text: Binding(
                                get: { (draft.blueprint?.rooms[safe: idx]?.people[safe: pi]?.holding ?? []).joined(separator: ", ") },
                                set: { v in
                                    var bp = draft.blueprint ?? WorldBlueprint()
                                    guard bp.rooms.indices.contains(idx), bp.rooms[idx].people.indices.contains(pi) else { return }
                                    bp.rooms[idx].people[pi].holding = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                                    draft.blueprint = bp
                                }
                            ))
                            .font(.caption2)
                            .padding(6)
                            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button(role: .destructive) {
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.rooms.indices.contains(idx) else { return }
                    let removed = bp.rooms.remove(at: idx)
                    draft.blueprint = bp
                    expandedRoomIDs.remove(removed.id)
                } label: {
                    Label("Remove Room", systemImage: "trash").font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func roomField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.dim)
            TextField(placeholder, text: text)
                .font(.callout)
                .padding(8)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        }
    }

    private func roomEditorField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.dim)
            TextField(placeholder, text: text, axis: .vertical)
                .font(.callout)
                .lineLimit(2...4)
                .padding(8)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        }
    }
}

/// Interactive live 2D floorplan rendered inside `StoryRoomsTabView`: clearly distinguishes
/// architectural Doors (amber swing arc + icon) from Windows (cyan double-pane glass) and lets
/// authors tap any item, cast member, You, door, or window to reposition it directly on the grid.
struct MiniRoomFloorplan: View {
    enum Selection: Equatable {
        case object(Int)
        case person(Int)
        case player
        case door(Int)
        case window(Int)
    }

    let room: Room
    @Binding var spec: RoomSpec
    let frame: SpatialFrame
    let isStart: Bool

    @State private var selection: Selection? = nil

    private var isWallSelection: Bool {
        switch selection {
        case .door, .window: return true
        default: return false
        }
    }

    private var selectedLabel: String {
        switch selection {
        case .object(let i): return spec.objects[safe: i]?.name ?? "Item"
        case .person(let i): return spec.people[safe: i]?.name ?? "Character"
        case .player: return "You"
        case .door(let i):
            let dest = spec.doors[safe: i]?.leadsTo ?? ""
            return dest.isEmpty ? "Door" : "Door to \(dest)"
        case .window: return "Window"
        case nil: return ""
        }
    }

    var body: some View {
        let cols = max(1, room.width)
        let rows = max(1, room.depth)
        let aspect = CGFloat(cols) / CGFloat(rows)

        VStack(alignment: .leading, spacing: 8) {
            // Interactive Selection Bar
            if selection != nil {
                HStack(spacing: 6) {
                    Image(systemName: "hand.tap.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.accent)
                    Text("Move \(selectedLabel): tap \(isWallSelection ? "any wall" : "any square")")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    Spacer()
                    Button("Auto") {
                        resetSelectedPosition()
                    }
                    .font(.caption2.bold())
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("Done") {
                        selection = nil
                    }
                    .font(.caption2.bold())
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "hand.tap")
                        .font(.caption2)
                        .foregroundStyle(Theme.accent)
                    Text("Tap any item, person, door, or window to select & move it")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
            }

            GeometryReader { geo in
                floorplanCanvas(size: geo.size, cols: cols, rows: rows)
            }
            .frame(height: min(230, max(155, 260 / max(0.8, aspect))))

            // Clear visual legend distinguishing Doors vs. Windows vs. People
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Image(systemName: "door.left.hand.open")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.orange)
                    Text("Door")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
                HStack(spacing: 4) {
                    ZStack {
                        Capsule().fill(.cyan).frame(width: 14, height: 5)
                        Capsule().fill(Theme.bg).frame(width: 10, height: 1.6)
                    }
                    Text("Window")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
                HStack(spacing: 4) {
                    Circle().fill(Theme.accent).frame(width: 7, height: 7)
                    Text("You")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
                HStack(spacing: 4) {
                    Circle().fill(Color.orange).frame(width: 7, height: 7)
                    Text("Cast")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
                Spacer()
            }

            // Door & Window text summaries
            if !room.doors.isEmpty {
                let doorSummary = room.doors.map {
                    "\($0.wall.label(in: frame).capitalized) → \($0.leadsTo.isEmpty ? "outside" : $0.leadsTo)"
                }.joined(separator: " · ")
                Text("Doors: \(doorSummary)")
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
            }
            if !room.windows.isEmpty {
                let winSummary = room.windows.map {
                    "\($0.wall.label(in: frame).capitalized)\($0.view.isEmpty ? "" : " (\(Fovea.clip($0.view, 28)))")"
                }.joined(separator: " · ")
                Text("Windows: \(winSummary)")
                    .font(.caption2)
                    .foregroundStyle(.cyan.opacity(0.9))
            }
        }
        .padding(10)
        .background(Theme.bg.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selection != nil ? Theme.accent.opacity(0.6) : Theme.line.opacity(0.75)))
    }

    // MARK: - Modular Floorplan Layers

    @ViewBuilder
    private func floorplanCanvas(size: CGSize, cols: Int, rows: Int) -> some View {
        let padX: CGFloat = 24
        let padY: CGFloat = 18
        let availW = max(60, size.width - padX * 2)
        let availH = max(60, size.height - padY * 2)
        let cell = min(availW / CGFloat(cols), availH / CGFloat(rows))
        let gridW = cell * CGFloat(cols)
        let gridH = cell * CGFloat(rows)
        let ox = (size.width - gridW) / 2
        let oy = (size.height - gridH) / 2
        let floorObjects = room.objects.filter { $0.on == nil }

        ZStack(alignment: .topLeading) {
            floorGridView(cols: cols, rows: rows, cell: cell, gridW: gridW, gridH: gridH, ox: ox, oy: oy)
            wallLabelsView(containerW: size.width, gridW: gridW, gridH: gridH, ox: ox, oy: oy)

            ForEach(Array(room.windows.enumerated()), id: \.element.id) { idx, w in
                windowView(w, selected: selection == .window(idx), cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH)
            }
            ForEach(Array(room.doors.enumerated()), id: \.element.id) { idx, d in
                doorView(d, selected: selection == .door(idx), cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH)
            }
            ForEach(floorObjects) { obj in
                floorObjectView(obj, cell: cell, ox: ox, oy: oy)
            }
            ForEach(room.people) { p in
                personMarkerView(p, cell: cell, ox: ox, oy: oy)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .local) { pt in
            handleTap(at: pt, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH, cols: cols, rows: rows)
        }
    }

    @ViewBuilder
    private func floorGridView(cols: Int, rows: Int, cell: CGFloat, gridW: CGFloat, gridH: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        let lineColor: Color = (selection != nil && !isWallSelection) ? Theme.accent.opacity(0.22) : Theme.line.opacity(0.45)
        RoundedRectangle(cornerRadius: 6)
            .fill(Theme.bg)
            .frame(width: gridW, height: gridH)
            .overlay(
                Canvas { ctx, size in
                    var path = Path()
                    for c in 1..<cols {
                        let x = CGFloat(c) * cell
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for r in 1..<rows {
                        let y = CGFloat(r) * cell
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    ctx.stroke(path, with: .color(lineColor), lineWidth: 0.6)
                }
            )
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.fg.opacity(0.32), lineWidth: 1.8))
            .offset(x: ox, y: oy)
    }

    @ViewBuilder
    private func wallLabelsView(containerW: CGFloat, gridW: CGFloat, gridH: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        Text(Wall.north.label(in: frame).uppercased())
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Theme.dim)
            .position(x: ox + gridW / 2, y: max(7, oy - 9))
        Text(Wall.south.label(in: frame).uppercased())
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Theme.dim)
            .position(x: ox + gridW / 2, y: oy + gridH + 9)
        Text(shortWallLabel(.west))
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(Theme.dim)
            .position(x: max(10, ox - 12), y: oy + gridH / 2)
        Text(shortWallLabel(.east))
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(Theme.dim)
            .position(x: min(containerW - 10, ox + gridW + 12), y: oy + gridH / 2)
    }

    @ViewBuilder
    private func floorObjectView(_ obj: Thing, cell: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        let objIdx = objectSpecIndex(for: obj)
        let isSel = objIdx != nil && selection == .object(objIdx!)
        let rx = ox + CGFloat(obj.x) * cell + 2
        let ry = oy + CGFloat(obj.y) * cell + 2
        let rw = max(12, CGFloat(max(1, obj.w)) * cell - 4)
        let rh = max(12, CGFloat(max(1, obj.d)) * cell - 4)
        let fillColor: Color = isSel ? Theme.accent.opacity(0.24) : Theme.fg.opacity(obj.icon == "rug" ? 0.05 : 0.13)
        let strokeColor: Color = isSel ? Theme.accent : Theme.fg.opacity(0.28)
        let strokeW: CGFloat = isSel ? 2 : 0.8
        let labelColor: Color = isSel ? Theme.accent : Theme.fg.opacity(0.75)

        RoundedRectangle(cornerRadius: 4)
            .fill(fillColor)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(strokeColor, lineWidth: strokeW))
            .overlay(
                Text(shortTag(obj.name))
                    .font(.system(size: 8, weight: isSel ? .bold : .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            )
            .frame(width: rw, height: rh)
            .offset(x: rx, y: ry)
    }

    @ViewBuilder
    private func personMarkerView(_ p: Thing, cell: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        let cx = ox + (CGFloat(p.x) + 0.5) * cell
        let cy = oy + (CGFloat(p.y) + 0.5) * cell
        let isPlayer = p.kind == .player
        let isSel: Bool = isPlayer
            ? (selection == .player)
            : (personSpecIndex(for: p.name).map { selection == .person($0) } ?? false)
        let dotColor: Color = isPlayer ? Theme.accent : Color.orange
        let nameColor: Color = isPlayer ? Theme.accent : Theme.fg
        let labelText = isPlayer ? "You" : Cards.first(p.name)

        VStack(spacing: 1) {
            ZStack {
                if isSel {
                    Circle()
                        .stroke(Theme.accent, lineWidth: 2.2)
                        .frame(width: 20, height: 20)
                }
                Circle()
                    .fill(dotColor)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Theme.bg, lineWidth: 1.5))
            }
            Text(labelText)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(nameColor)
                .padding(.horizontal, 3)
                .background(Theme.bg.opacity(0.75), in: Capsule())
                .lineLimit(1)
        }
        .position(x: cx, y: cy)
    }

    // MARK: - Architectural Window & Door Symbols

    @ViewBuilder
    private func windowView(_ o: Opening, selected: Bool, cell: CGFloat, ox: CGFloat, oy: CGFloat, gridW: CGFloat, gridH: CGFloat) -> some View {
        let len = max(14, CGFloat(max(1, o.width)) * cell)
        let horiz = (o.wall == .north || o.wall == .south)
        let pos = openingCenter(o, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH)

        ZStack {
            if selected {
                Capsule()
                    .stroke(Theme.accent, lineWidth: 2)
                    .frame(width: horiz ? len + 6 : 12, height: horiz ? 12 : len + 6)
            }
            // Double-pane glass sill
            Capsule()
                .fill(Color.cyan)
                .frame(width: horiz ? len : 6, height: horiz ? 6 : len)
            Capsule()
                .fill(Theme.bg)
                .frame(width: horiz ? max(6, len - 4) : 2.2, height: horiz ? 2.2 : max(6, len - 4))
            Rectangle()
                .fill(Color.cyan.opacity(0.9))
                .frame(width: horiz ? max(4, len - 6) : 0.8, height: horiz ? 0.8 : max(4, len - 6))
        }
        .position(x: pos.x, y: pos.y)
    }

    @ViewBuilder
    private func doorView(_ o: Opening, selected: Bool, cell: CGFloat, ox: CGFloat, oy: CGFloat, gridW: CGFloat, gridH: CGFloat) -> some View {
        let len = max(12, CGFloat(max(1, o.width)) * cell)
        let horiz = (o.wall == .north || o.wall == .south)
        let pos = openingCenter(o, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH)
        let swing = min(14, max(8, cell * 0.55))

        ZStack {
            // Cutout gap in wall border so the doorway clearly opens through the wall
            Rectangle()
                .fill(Theme.bg)
                .frame(width: horiz ? len : 6, height: horiz ? 6 : len)
                .position(x: pos.x, y: pos.y)

            // Architectural quarter-circle swing arc curving inward
            Path { path in
                switch o.wall {
                case .north:
                    let hinge = CGPoint(x: pos.x - len / 2, y: pos.y)
                    path.move(to: hinge)
                    path.addLine(to: CGPoint(x: hinge.x, y: hinge.y + swing))
                    path.addArc(center: hinge, radius: swing, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
                case .south:
                    let hinge = CGPoint(x: pos.x - len / 2, y: pos.y)
                    path.move(to: hinge)
                    path.addLine(to: CGPoint(x: hinge.x, y: hinge.y - swing))
                    path.addArc(center: hinge, radius: swing, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
                case .west:
                    let hinge = CGPoint(x: pos.x, y: pos.y - len / 2)
                    path.move(to: hinge)
                    path.addLine(to: CGPoint(x: hinge.x + swing, y: hinge.y))
                    path.addArc(center: hinge, radius: swing, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
                case .east:
                    let hinge = CGPoint(x: pos.x, y: pos.y - len / 2)
                    path.move(to: hinge)
                    path.addLine(to: CGPoint(x: hinge.x - swing, y: hinge.y))
                    path.addArc(center: hinge, radius: swing, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
                }
            }
            .stroke(Color.orange.opacity(0.85), lineWidth: 1.4)

            // Warm amber door icon pill on the threshold
            ZStack {
                if selected {
                    Circle().stroke(Theme.accent, lineWidth: 2).frame(width: 20, height: 20)
                }
                Circle()
                    .fill(Color.orange)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Theme.bg, lineWidth: 1.2))
                Image(systemName: "door.left.hand.open")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white)
            }
            .position(x: pos.x, y: pos.y)
        }
    }

    private func openingCenter(_ o: Opening, cell: CGFloat, ox: CGFloat, oy: CGFloat, gridW: CGFloat, gridH: CGFloat) -> CGPoint {
        let len = max(12, CGFloat(max(1, o.width)) * cell)
        switch o.wall {
        case .north: return CGPoint(x: ox + CGFloat(o.at) * cell + len / 2, y: oy)
        case .south: return CGPoint(x: ox + CGFloat(o.at) * cell + len / 2, y: oy + gridH)
        case .west:  return CGPoint(x: ox, y: oy + CGFloat(o.at) * cell + len / 2)
        case .east:  return CGPoint(x: ox + gridW, y: oy + CGFloat(o.at) * cell + len / 2)
        }
    }

    // MARK: - Interactive Tap-to-Select & Tap-to-Move

    private func handleTap(at pt: CGPoint, cell: CGFloat, ox: CGFloat, oy: CGFloat, gridW: CGFloat, gridH: CGFloat, cols: Int, rows: Int) {
        // 1. If something is already selected, place it at the tapped grid cell or wall!
        if let sel = selection {
            switch sel {
            case .door(let di):
                guard spec.doors.indices.contains(di) else { selection = nil; return }
                let (wall, slot) = nearestWallSlot(for: pt, spanWidth: 1, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH, cols: cols, rows: rows)
                spec.doors[di].wall = wall
                spec.doors[di].at = slot
            case .window(let wi):
                guard spec.windows.indices.contains(wi) else { selection = nil; return }
                let (wall, _) = nearestWallSlot(for: pt, spanWidth: 1, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH, cols: cols, rows: rows)
                let maxSpan = (wall == .north || wall == .south) ? cols : rows
                let winW = maxSpan >= 6 ? 2 : 1
                let (_, slot) = nearestWallSlot(for: pt, spanWidth: winW, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH, cols: cols, rows: rows)
                spec.windows[wi].wall = wall
                spec.windows[wi].at = slot
            case .player:
                let gx = max(0, min(cols - 1, Int(floor((pt.x - ox) / cell))))
                let gy = max(0, min(rows - 1, Int(floor((pt.y - oy) / cell))))
                spec.playerX = gx
                spec.playerY = gy
            case .person(let pi):
                guard spec.people.indices.contains(pi) else { selection = nil; return }
                let gx = max(0, min(cols - 1, Int(floor((pt.x - ox) / cell))))
                let gy = max(0, min(rows - 1, Int(floor((pt.y - oy) / cell))))
                spec.people[pi].x = gx
                spec.people[pi].y = gy
            case .object(let oi):
                guard spec.objects.indices.contains(oi) else { selection = nil; return }
                let rawIcon = spec.objects[oi].icon.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let icon = rawIcon.isEmpty ? Rules.icon(for: spec.objects[oi].name) : rawIcon
                let rule = Rules.rule(icon)
                let tw = max(1, spec.objects[oi].w ?? rule.w)
                let td = max(1, spec.objects[oi].d ?? rule.d)
                let gx = max(0, min(cols - tw, Int(floor((pt.x - ox) / cell))))
                let gy = max(0, min(rows - td, Int(floor((pt.y - oy) / cell))))
                spec.objects[oi].x = gx
                spec.objects[oi].y = gy
            }
            return
        }

        // 2. Otherwise, hit-test in priority order: People → Doors → Windows → Furniture.
        let hitRadius = max(16, cell * 0.65)
        for p in room.people {
            let cx = ox + (CGFloat(p.x) + 0.5) * cell
            let cy = oy + (CGFloat(p.y) + 0.5) * cell
            if hypot(pt.x - cx, pt.y - cy) <= hitRadius {
                if p.kind == .player {
                    if isStart { selection = .player }
                    return
                }
                if let pi = personSpecIndex(for: p.name) {
                    selection = .person(pi)
                } else {
                    spec.people.append(RoomSpec.PersonPlacement(name: p.name, zone: "the centre", facing: isStart ? "you" : "the door", doing: p.doing, holding: p.holding, x: p.x, y: p.y))
                    selection = .person(spec.people.count - 1)
                }
                return
            }
        }

        for (i, d) in room.doors.enumerated() where spec.doors.indices.contains(i) {
            let c = openingCenter(d, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH)
            if hypot(pt.x - c.x, pt.y - c.y) <= max(16, cell * 0.6) {
                selection = .door(i)
                return
            }
        }

        for (i, w) in room.windows.enumerated() where spec.windows.indices.contains(i) {
            let c = openingCenter(w, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH)
            if hypot(pt.x - c.x, pt.y - c.y) <= max(18, cell * 0.75) {
                selection = .window(i)
                return
            }
        }

        // Prefer non-rug objects first so items sitting on rugs are easy to select.
        let floorObjs = room.objects.filter { $0.on == nil }.sorted { a, b in
            (a.icon == "rug" ? 1 : 0) < (b.icon == "rug" ? 1 : 0)
        }
        for obj in floorObjs {
            let rect = CGRect(
                x: ox + CGFloat(obj.x) * cell - 2,
                y: oy + CGFloat(obj.y) * cell - 2,
                width: max(14, CGFloat(max(1, obj.w)) * cell) + 4,
                height: max(14, CGFloat(max(1, obj.d)) * cell) + 4
            )
            if rect.contains(pt), let oi = objectSpecIndex(for: obj) {
                selection = .object(oi)
                return
            }
        }
    }

    private func nearestWallSlot(for pt: CGPoint, spanWidth: Int, cell: CGFloat, ox: CGFloat, oy: CGFloat, gridW: CGFloat, gridH: CGFloat, cols: Int, rows: Int) -> (Wall, Int) {
        let distances: [(Wall, CGFloat)] = [
            (.north, abs(pt.y - oy)),
            (.south, abs(pt.y - (oy + gridH))),
            (.west,  abs(pt.x - ox)),
            (.east,  abs(pt.x - (ox + gridW)))
        ]
        let wall = distances.min(by: { $0.1 < $1.1 })?.0 ?? .north
        let span = (wall == .north || wall == .south) ? cols : rows
        let rawSlot: Int = {
            switch wall {
            case .north, .south: return Int(floor((pt.x - ox) / cell))
            case .west, .east:   return Int(floor((pt.y - oy) / cell))
            }
        }()
        let clamped = max(0, min(max(0, span - spanWidth), rawSlot))
        return (wall, clamped)
    }

    private func resetSelectedPosition() {
        switch selection {
        case .object(let i) where spec.objects.indices.contains(i):
            spec.objects[i].x = nil
            spec.objects[i].y = nil
        case .person(let i) where spec.people.indices.contains(i):
            spec.people[i].x = nil
            spec.people[i].y = nil
        case .player:
            spec.playerX = nil
            spec.playerY = nil
        case .door(let i) where spec.doors.indices.contains(i):
            spec.doors[i].at = nil
        case .window(let i) where spec.windows.indices.contains(i):
            spec.windows[i].at = nil
        default:
            break
        }
        selection = nil
    }

    private func objectSpecIndex(for obj: Thing) -> Int? {
        spec.objects.firstIndex { $0.name.caseInsensitiveCompare(obj.name) == .orderedSame }
    }

    private func personSpecIndex(for name: String) -> Int? {
        spec.people.firstIndex {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
                || Cards.first($0.name).caseInsensitiveCompare(Cards.first(name)) == .orderedSame
        }
    }

    private func shortWallLabel(_ wall: Wall) -> String {
        switch (frame, wall) {
        case (.shipboard, .west): return "PORT"
        case (.shipboard, .east): return "STBD"
        case (.compass, .west):   return "WEST"
        case (.compass, .east):   return "EAST"
        default: return String(wall.label(in: frame).prefix(4)).uppercased()
        }
    }

    private func shortTag(_ name: String) -> String {
        let words = Zone.short(name).split(separator: " ")
        return words.last.map(String.init) ?? name
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
