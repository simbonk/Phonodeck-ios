import SwiftUI

/// Visual Room Map & Editor tab inside `StoryStudioView`: shows a live 2D floorplan compiled
/// deterministically by `Placer` and lets authors edit rooms, doors, windows, furniture, and
/// where You and each NPC start — enabling instant ~3-second dive-in launch!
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
                Text("Worlds with rooms skip the slow on-device room builder and dive straight into the opening scene (~3s). Edit walls, furniture, and where everyone sits or stands.")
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
                                Text("\(spec.width)×\(spec.depth) m · \(spec.doors.count) door\(spec.doors.count == 1 ? "" : "s") · \(spec.objects.count) items · \(spec.people.count) cast")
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

            // Live 2D Floorplan Preview
            MiniRoomFloorplan(room: compiled, frame: frame)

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
                    Text("Doors & Exits").font(.caption.bold()).foregroundStyle(Theme.dim)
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
                        TextField("Zone (e.g. by the north wall, the centre, on the desk)", text: Binding(
                            get: { draft.blueprint?.rooms[safe: idx]?.objects[safe: oi]?.zone ?? "" },
                            set: { v in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.rooms.indices.contains(idx), bp.rooms[idx].objects.indices.contains(oi) else { return }
                                bp.rooms[idx].objects[oi].zone = v
                                draft.blueprint = bp
                            }
                        ))
                        .font(.caption2)
                        .padding(6)
                        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }

            // Player start spot (on starting room)
            if isStart {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Where You Start").font(.caption.bold()).foregroundStyle(Theme.accent)
                    HStack(spacing: 6) {
                        TextField("Zone (e.g. on the command chair)", text: bindStr(\.playerZone))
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

/// Compact live 2D floorplan preview rendered inside `StoryRoomsTabView` so authors can see
/// walls, doors, windows, furniture footprints, You, and every NPC update in real time.
struct MiniRoomFloorplan: View {
    let room: Room
    let frame: SpatialFrame

    var body: some View {
        let cols = max(1, room.width)
        let rows = max(1, room.depth)
        let aspect = CGFloat(cols) / CGFloat(rows)

        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let pad: CGFloat = 14
                let availW = max(40, geo.size.width - pad * 2)
                let availH = max(40, geo.size.height - pad * 2)
                let cell = min(availW / CGFloat(cols), availH / CGFloat(rows))
                let gridW = cell * CGFloat(cols)
                let gridH = cell * CGFloat(rows)
                let ox = (geo.size.width - gridW) / 2
                let oy = (geo.size.height - gridH) / 2

                ZStack(alignment: .topLeading) {
                    // Floor background & grid
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Theme.bg)
                        .frame(width: gridW, height: gridH)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line, lineWidth: 1.5))
                        .offset(x: ox, y: oy)

                    // Wall direction hints
                    Text(Wall.north.label(in: frame).uppercased())
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.dim)
                        .position(x: ox + gridW / 2, y: max(6, oy - 7))
                    Text(Wall.south.label(in: frame).uppercased())
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.dim)
                        .position(x: ox + gridW / 2, y: oy + gridH + 7)

                    // Windows (soft blue wall segments)
                    ForEach(room.windows) { w in
                        openingBar(w, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH, color: .cyan)
                    }

                    // Doors (amber/accent wall segments)
                    ForEach(room.doors) { d in
                        openingBar(d, cell: cell, ox: ox, oy: oy, gridW: gridW, gridH: gridH, color: Theme.accent)
                    }

                    // Floor objects
                    ForEach(room.objects.filter { $0.on == nil }) { obj in
                        let rx = ox + CGFloat(obj.x) * cell + 2
                        let ry = oy + CGFloat(obj.y) * cell + 2
                        let rw = max(10, CGFloat(max(1, obj.w)) * cell - 4)
                        let rh = max(10, CGFloat(max(1, obj.d)) * cell - 4)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Theme.fg.opacity(obj.icon == "rug" ? 0.05 : 0.12))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.fg.opacity(0.25), lineWidth: 0.75))
                            .overlay(
                                Text(shortTag(obj.name))
                                    .font(.system(size: 8, weight: .medium))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(1)
                                    .padding(.horizontal, 2)
                            )
                            .frame(width: rw, height: rh)
                            .offset(x: rx, y: ry)
                    }

                    // People (You + NPCs)
                    ForEach(room.people) { p in
                        let cx = ox + (CGFloat(p.x) + 0.5) * cell
                        let cy = oy + (CGFloat(p.y) + 0.5) * cell
                        let isPlayer = p.kind == .player
                        VStack(spacing: 1) {
                            Circle()
                                .fill(isPlayer ? Theme.accent : Color.orange)
                                .frame(width: 11, height: 11)
                                .overlay(Circle().stroke(Theme.bg, lineWidth: 1.5))
                            Text(isPlayer ? "You" : Cards.first(p.name))
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(isPlayer ? Theme.accent : Theme.fg)
                                .lineLimit(1)
                        }
                        .position(x: cx, y: cy)
                    }
                }
            }
            .frame(height: min(190, max(120, 220 / max(0.8, aspect))))

            // Door legend
            if !room.doors.isEmpty {
                let doorSummary = room.doors.map {
                    "\($0.wall.label(in: frame).capitalized) → \($0.leadsTo.isEmpty ? "outside" : $0.leadsTo)"
                }.joined(separator: " · ")
                Text("Doors: \(doorSummary)")
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
            }
        }
        .padding(8)
        .background(Theme.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line.opacity(0.7)))
    }

    @ViewBuilder
    private func openingBar(_ o: Opening, cell: CGFloat, ox: CGFloat, oy: CGFloat, gridW: CGFloat, gridH: CGFloat, color: Color) -> some View {
        let len = max(10, CGFloat(max(1, o.width)) * cell)
        switch o.wall {
        case .north:
            Capsule().fill(color).frame(width: len, height: 4).position(x: ox + CGFloat(o.at) * cell + len / 2, y: oy)
        case .south:
            Capsule().fill(color).frame(width: len, height: 4).position(x: ox + CGFloat(o.at) * cell + len / 2, y: oy + gridH)
        case .west:
            Capsule().fill(color).frame(width: 4, height: len).position(x: ox, y: oy + CGFloat(o.at) * cell + len / 2)
        case .east:
            Capsule().fill(color).frame(width: 4, height: len).position(x: ox + gridW, y: oy + CGFloat(o.at) * cell + len / 2)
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
