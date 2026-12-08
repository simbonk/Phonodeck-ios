import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// The "World" tab inside `StoryStudioView`: lets authors inspect how any curated or custom
/// story actually works under the hood (Global Clock, Scheduled Events, Alliances, Who Knows What,
/// and Reactive NPC Triggers) and edit every bucket directly.
struct StoryWorldTabView: View {
    @Binding var draft: Experience
    @State private var expandedEventIDs: Set<String> = []
    @State private var expandedTriggerIDs: Set<String> = []

    private var bpBinding: Binding<WorldBlueprint> {
        Binding(
            get: { draft.blueprint ?? WorldBlueprint() },
            set: { draft.blueprint = $0 }
        )
    }

    private var clockConfigBinding: Binding<WorldClockConfig> {
        Binding(
            get: { draft.blueprint?.clock ?? WorldClockConfig() },
            set: { val in
                var bp = draft.blueprint ?? WorldBlueprint()
                bp.clock = val
                draft.blueprint = bp
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            overviewCard
            clockSection
            eventsSection
            relationshipsSection
            knowledgeSection
            triggersSection
        }
    }

    // MARK: - Visual Story Overview

    private var overviewCard: some View {
        let bp = draft.blueprint ?? WorldBlueprint()
        let poles = draft.caseBoard?.clues.count ?? 0
        let chars = draft.dossier?.characters.count ?? 0
        let blockingGuards = bp.triggers.filter(\.blocksExit).count

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("How This Story Works", systemImage: "map.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.accent)
                Spacer()
                Text(draft.simulator ? "Open World" : "Guided Mission")
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.accent.opacity(0.14), in: Capsule())
                    .foregroundStyle(Theme.accent)
            }

            if let cfg = bp.clock, !cfg.startDate.isEmpty {
                Label("\(cfg.formattedDateTime(clock: cfg.startMinute)) · \(cfg.spatialFrame == .shipboard ? "Shipboard (forward/aft/port/starboard)" : "Compass (N/S/E/W)")",
                      systemImage: "calendar.badge.clock")
                    .font(.caption)
                    .foregroundStyle(Theme.fg)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], alignment: .leading, spacing: 6) {
                statPill(icon: "square.split.2x2", text: "\(bp.rooms.count) room\(bp.rooms.count == 1 ? "" : "s")")
                statPill(icon: "person.2.fill", text: "\(chars) cast")
                statPill(icon: "flag.fill", text: "\(poles) poles")
                statPill(icon: "clock.fill", text: "\(bp.events.count) timed beats")
                statPill(icon: "heart.text.square", text: "\(bp.relationships.count) alliances")
                statPill(icon: "eye.slash.fill", text: "\(bp.knowledge.count) secrets")
                statPill(icon: blockingGuards > 0 ? "hand.raised.fill" : "bolt.fill",
                         text: "\(bp.triggers.count) rules" + (blockingGuards > 0 ? " (\(blockingGuards) guard)" : ""))
            }

            if !bp.events.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    Text("Timeline at a Glance")
                        .font(.caption2.bold())
                        .foregroundStyle(Theme.dim)
                    ForEach(bp.events.sorted(by: { $0.offsetMinutes < $1.offsetMinutes })) { ev in
                        HStack(spacing: 6) {
                            Text(ev.requiresFlag.isEmpty ? "+\(ev.offsetMinutes)m" : (ev.offsetMinutes == 0 ? "after" : "+\(ev.offsetMinutes)m"))
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(ev.isPrimaryDeadline ? .orange : Theme.accent)
                                .frame(width: 44, alignment: .leading)
                            Text(ev.title.isEmpty ? "Untitled Event" : ev.title)
                                .font(.caption)
                                .foregroundStyle(Theme.fg)
                            if !ev.requiresFlag.isEmpty {
                                Text("needs \(ev.requiresFlag)")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Theme.accent.opacity(0.12), in: Capsule())
                                    .foregroundStyle(Theme.accent)
                            }
                            if ev.isPrimaryDeadline {
                                Text("DEADLINE")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
    }

    private func statPill(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(Theme.accent)
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.line))
    }

    // MARK: - 1. Global Clock & Navigation Frame

    private var clockSection: some View {
        let startMin = clockConfigBinding.wrappedValue.startMinute
        let hour = (startMin / 60) % 24
        let minute = startMin % 60

        return VStack(alignment: .leading, spacing: 10) {
            studioHeader("Global Clock & Directions", subtitle: "Starting date/watch, clock time (rolls cleanly across days), and compass vs. shipboard directions.")

            studioField("Start Date / Era Label", text: clockConfigBinding.startDate, placeholder: "e.g. November 5, 1916 · Snag Trench")

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Start Time: \(Continuity.clockText(startMin))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.fg)
                    Stepper("Hour: \(hour)", value: Binding(
                        get: { hour },
                        set: { newH in clockConfigBinding.wrappedValue.startMinute = newH * 60 + minute }
                    ), in: 0...23)
                    .font(.caption)
                    Stepper("Minute: \(String(format: "%02d", minute))", value: Binding(
                        get: { minute },
                        set: { newM in clockConfigBinding.wrappedValue.startMinute = hour * 60 + newM }
                    ), in: 0...55, step: 5)
                    .font(.caption)
                }
            }
            .padding(10)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))

            Picker("Direction Frame", selection: clockConfigBinding.spatialFrame) {
                Text("Compass (N/S/E/W)").tag(SpatialFrame.compass)
                Text("Shipboard (Fwd/Aft/Port/Stbd)").tag(SpatialFrame.shipboard)
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: - 2. Scheduled Events

    private var eventsSection: some View {
        let events = draft.blueprint?.events ?? []
        return VStack(alignment: .leading, spacing: 10) {
            studioHeader("Scheduled Events", subtitle: "Timed plot points and deadlines pinned to the global clock. Leave empty for relaxed hangouts.")

            ForEach(events) { ev in
                let isOpen = expandedEventIDs.contains(ev.id)
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            if isOpen { expandedEventIDs.remove(ev.id) } else { expandedEventIDs.insert(ev.id) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: ev.isPrimaryDeadline ? "timer" : "clock.fill")
                                .foregroundStyle(ev.isPrimaryDeadline ? .orange : Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ev.title.isEmpty ? "Untitled Event" : ev.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.fg)
                                let timingText = ev.requiresFlag.isEmpty
                                    ? "+\(ev.offsetMinutes) min"
                                    : (ev.offsetMinutes == 0 ? "immediately after \(ev.requiresFlag)" : "+\(ev.offsetMinutes) min after \(ev.requiresFlag)")
                                let tail = [
                                    ev.setsFlag.isEmpty ? nil : "sets \(ev.setsFlag)",
                                    ev.cancelIfFlag.isEmpty ? nil : "cancels if \(ev.cancelIfFlag)"
                                ].compactMap { $0 }.joined(separator: " · ")
                                Text(tail.isEmpty ? timingText : "\(timingText) · \(tail)")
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

                    if isOpen, let idx = (draft.blueprint?.events ?? []).firstIndex(where: { $0.id == ev.id }) {
                        eventEditor(index: idx)
                    }
                }
                .padding(12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }

            Button {
                var bp = draft.blueprint ?? WorldBlueprint()
                let ev = ScheduledEvent(title: "New Timed Event", offsetMinutes: 15, whatHappens: "", cancelIfFlag: "mission_resolved")
                bp.events.append(ev)
                draft.blueprint = bp
                expandedEventIDs.insert(ev.id)
            } label: {
                Label("Add Scheduled Event", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
    }

    private func eventEditor(index idx: Int) -> some View {
        let ev = draft.blueprint?.events[safe: idx] ?? ScheduledEvent()
        func bind(_ kp: WritableKeyPath<ScheduledEvent, String>) -> Binding<String> {
            Binding(
                get: {
                    let list = draft.blueprint?.events ?? []
                    return list.indices.contains(idx) ? list[idx][keyPath: kp] : ""
                },
                set: { val in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.events.indices.contains(idx) else { return }
                    bp.events[idx][keyPath: kp] = val
                    draft.blueprint = bp
                }
            )
        }
        let stepLabel: String = {
            if !ev.requiresFlag.isEmpty {
                return ev.offsetMinutes == 0
                    ? "Delay after prerequisite: 0 min (immediate)"
                    : "Delay after prerequisite: +\(ev.offsetMinutes) min"
            }
            return "Triggers at: +\(ev.offsetMinutes) minutes"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            studioField("Event Headline", text: bind(\.title), placeholder: "e.g. Last train departs")
            Stepper(stepLabel, value: Binding(
                get: { draft.blueprint?.events[safe: idx]?.offsetMinutes ?? 15 },
                set: { val in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.events.indices.contains(idx) else { return }
                    bp.events[idx].offsetMinutes = max(0, val)
                    draft.blueprint = bp
                }
            ), in: 0...720, step: 1)
            .font(.caption.weight(.semibold))

            studioEditor("What Happens (Director Instruction — hidden until it fires)", text: bind(\.whatHappens), placeholder: "Vivid 1-sentence event when triggered", lines: 2...4)
            studioField("Requires Prerequisite Flag (optional)", text: bind(\.requiresFlag), placeholder: "e.g. pole_1 or earlier event setsFlag")
            studioField("Sets Flag When Fired (optional)", text: bind(\.setsFlag), placeholder: "e.g. alarm_sounded (unlocks next event)")
            studioField("Cancel If Flag Is Set (optional)", text: bind(\.cancelIfFlag), placeholder: "e.g. mission_resolved or barrage_shifted")

            Toggle("Primary Countdown Deadline (known in-world)", isOn: Binding(
                get: { draft.blueprint?.events[safe: idx]?.isPrimaryDeadline ?? false },
                set: { val in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.events.indices.contains(idx) else { return }
                    bp.events[idx].isPrimaryDeadline = val
                    draft.blueprint = bp
                }
            ))
            .font(.caption.weight(.semibold))
            .tint(Theme.accent)

            HStack {
                Spacer()
                Button(role: .destructive) {
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.events.indices.contains(idx) else { return }
                    let removed = bp.events.remove(at: idx)
                    draft.blueprint = bp
                    expandedEventIDs.remove(removed.id)
                } label: {
                    Label("Remove Event", systemImage: "trash").font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - 3. Alliances & Relationships

    private var relationshipsSection: some View {
        let edges = draft.blueprint?.relationships ?? []
        return VStack(alignment: .leading, spacing: 10) {
            studioHeader("Alliances & Relationships", subtitle: "How characters feel about each other (or You). Evolves dynamically during play.")

            ForEach(edges.indices, id: \.self) { idx in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TextField("From (NPC)", text: Binding(
                            get: { draft.blueprint?.relationships[safe: idx]?.from ?? "" },
                            set: { v in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.relationships.indices.contains(idx) else { return }
                                bp.relationships[idx].from = v
                                draft.blueprint = bp
                            }
                        ))
                        .font(.caption.weight(.semibold))
                        .textFieldStyle(.roundedBorder)

                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(Theme.dim)

                        TextField("To (NPC or You)", text: Binding(
                            get: { draft.blueprint?.relationships[safe: idx]?.to ?? "" },
                            set: { v in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.relationships.indices.contains(idx) else { return }
                                bp.relationships[idx].to = v
                                draft.blueprint = bp
                            }
                        ))
                        .font(.caption.weight(.semibold))
                        .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        Picker("Stance", selection: Binding(
                            get: { draft.blueprint?.relationships[safe: idx]?.stance ?? .neutral },
                            set: { st in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.relationships.indices.contains(idx) else { return }
                                bp.relationships[idx].stance = st
                                bp.relationships[idx].trust = st.defaultTrust
                                draft.blueprint = bp
                            }
                        )) {
                            ForEach(RelationshipEdge.Stance.allCases, id: \.self) { st in
                                Text(st.label).tag(st)
                            }
                        }
                        .pickerStyle(.menu)

                        Spacer()

                        Button(role: .destructive) {
                            var bp = draft.blueprint ?? WorldBlueprint()
                            guard bp.relationships.indices.contains(idx) else { return }
                            bp.relationships.remove(at: idx)
                            draft.blueprint = bp
                        } label: {
                            Image(systemName: "trash").font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }

                    TextField("Why they feel this way (1 short line)", text: Binding(
                        get: { draft.blueprint?.relationships[safe: idx]?.note ?? "" },
                        set: { v in
                            var bp = draft.blueprint ?? WorldBlueprint()
                            guard bp.relationships.indices.contains(idx) else { return }
                            bp.relationships[idx].note = v
                            draft.blueprint = bp
                        }
                    ))
                    .font(.caption)
                    .padding(8)
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }

            Button {
                var bp = draft.blueprint ?? WorldBlueprint()
                let names = (draft.dossier?.characters ?? []).map(\.name).filter { !$0.isEmpty }
                bp.relationships.append(RelationshipEdge(
                    from: names.first ?? "",
                    to: names.dropFirst().first ?? "You",
                    stance: .warm,
                    note: ""
                ))
                draft.blueprint = bp
            } label: {
                Label("Add Alliance", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - 4. Epistemic Knowledge ("Who Knows What")

    private var knowledgeSection: some View {
        let facts = draft.blueprint?.knowledge ?? []
        return VStack(alignment: .leading, spacing: 10) {
            studioHeader("Who Knows What", subtitle: "Track secrets and asymmetric knowledge so characters in other rooms never telepathically know what they haven't been told.")

            ForEach(facts.indices, id: \.self) { idx in
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Truth or secret (1 concise sentence)", text: Binding(
                        get: { draft.blueprint?.knowledge[safe: idx]?.fact ?? "" },
                        set: { v in
                            var bp = draft.blueprint ?? WorldBlueprint()
                            guard bp.knowledge.indices.contains(idx) else { return }
                            bp.knowledge[idx].fact = v
                            draft.blueprint = bp
                        }
                    ), axis: .vertical)
                    .font(.caption)
                    .lineLimit(2...4)
                    .padding(8)
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: 6))

                    HStack(spacing: 8) {
                        TextField("Known by (comma-separated, e.g. Nadia, You)", text: Binding(
                            get: { (draft.blueprint?.knowledge[safe: idx]?.knownBy ?? []).joined(separator: ", ") },
                            set: { v in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.knowledge.indices.contains(idx) else { return }
                                bp.knowledge[idx].knownBy = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                                draft.blueprint = bp
                            }
                        ))
                        .font(.caption)
                        .textFieldStyle(.roundedBorder)

                        Toggle("Secret", isOn: Binding(
                            get: { draft.blueprint?.knowledge[safe: idx]?.secret ?? true },
                            set: { v in
                                var bp = draft.blueprint ?? WorldBlueprint()
                                guard bp.knowledge.indices.contains(idx) else { return }
                                bp.knowledge[idx].secret = v
                                draft.blueprint = bp
                            }
                        ))
                        .labelsHidden()
                        .tint(Theme.accent)

                        Button(role: .destructive) {
                            var bp = draft.blueprint ?? WorldBlueprint()
                            guard bp.knowledge.indices.contains(idx) else { return }
                            bp.knowledge.remove(at: idx)
                            draft.blueprint = bp
                        } label: {
                            Image(systemName: "trash").font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }
                }
                .padding(10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }

            Button {
                var bp = draft.blueprint ?? WorldBlueprint()
                let firstChar = draft.dossier?.characters.first?.name ?? ""
                bp.knowledge.append(KnowledgeFact(fact: "", knownBy: firstChar.isEmpty ? [] : [firstChar], secret: true))
                draft.blueprint = bp
            } label: {
                Label("Add Secret / Fact", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - 5. Reactive NPC Rules & Triggers

    private var triggersSection: some View {
        let triggers = draft.blueprint?.triggers ?? []
        return VStack(alignment: .leading, spacing: 10) {
            studioHeader("Reactive NPC Rules & Guards", subtitle: "Deterministic triggers that fire when the player approaches an exit, enters a room, takes an item, or mentions a topic.")

            ForEach(triggers) { trig in
                let isOpen = expandedTriggerIDs.contains(trig.id)
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            if isOpen { expandedTriggerIDs.remove(trig.id) } else { expandedTriggerIDs.insert(trig.id) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: trig.blocksExit ? "hand.raised.fill" : "bolt.fill")
                                .foregroundStyle(trig.blocksExit ? .orange : Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(trig.title.isEmpty ? "Untitled Rule" : trig.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.fg)
                                Text("\(trig.when.label): \(trig.target.isEmpty ? "(any)" : trig.target)\(trig.blocksExit ? " · Blocks Exit" : "")")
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

                    if isOpen, let idx = (draft.blueprint?.triggers ?? []).firstIndex(where: { $0.id == trig.id }) {
                        triggerEditor(index: idx)
                    }
                }
                .padding(12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }

            Button {
                var bp = draft.blueprint ?? WorldBlueprint()
                let trig = WorldTrigger(
                    title: "Guard blocks doorway",
                    when: .approachesExit,
                    target: "",
                    actor: draft.dossier?.characters.first?.name ?? "",
                    blocksExit: true,
                    directive: "Steps across the doorway and refuses entry until shown a pass or convinced.",
                    oneShot: false
                )
                bp.triggers.append(trig)
                draft.blueprint = bp
                expandedTriggerIDs.insert(trig.id)
            } label: {
                Label("Add Reactive Rule / Guard", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
    }

    private func triggerEditor(index idx: Int) -> some View {
        func bind(_ kp: WritableKeyPath<WorldTrigger, String>) -> Binding<String> {
            Binding(
                get: {
                    let list = draft.blueprint?.triggers ?? []
                    return list.indices.contains(idx) ? list[idx][keyPath: kp] : ""
                },
                set: { val in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.triggers.indices.contains(idx) else { return }
                    bp.triggers[idx][keyPath: kp] = val
                    draft.blueprint = bp
                }
            )
        }
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            studioField("Rule Name", text: bind(\.title), placeholder: "e.g. Guard blocks Vault Door")

            Picker("When", selection: Binding(
                get: { draft.blueprint?.triggers[safe: idx]?.when ?? .approachesExit },
                set: { val in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.triggers.indices.contains(idx) else { return }
                    bp.triggers[idx].when = val
                    draft.blueprint = bp
                }
            )) {
                ForEach(WorldTrigger.When.allCases, id: \.self) { w in
                    Text(w.label).tag(w)
                }
            }
            .pickerStyle(.menu)

            studioField("Target (exit/room, topic, or item)", text: bind(\.target), placeholder: "e.g. Vault, tractor beam, brass key")
            studioField("Actor NPC (must be present, optional)", text: bind(\.actor), placeholder: "Exact character name")
            studioField("Only While Player Lacks Item (optional)", text: bind(\.lacksItem), placeholder: "e.g. brass pass")
            studioField("Stop Firing Once Flag Is Set (optional)", text: bind(\.unlessFlag), placeholder: "e.g. guard_convinced or barrage_shifted")
            studioEditor("Stage Direction (what the NPC does)", text: bind(\.directive), placeholder: "1–2 vivid sentences performed when triggered", lines: 2...4)

            Toggle("Blocks Exit (keeps player in current room)", isOn: Binding(
                get: { draft.blueprint?.triggers[safe: idx]?.blocksExit ?? false },
                set: { val in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.triggers.indices.contains(idx) else { return }
                    bp.triggers[idx].blocksExit = val
                    draft.blueprint = bp
                }
            ))
            .font(.caption.weight(.semibold))
            .tint(.orange)

            Toggle("One-Shot (disarm after firing once)", isOn: Binding(
                get: { draft.blueprint?.triggers[safe: idx]?.oneShot ?? true },
                set: { val in
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.triggers.indices.contains(idx) else { return }
                    bp.triggers[idx].oneShot = val
                    draft.blueprint = bp
                }
            ))
            .font(.caption.weight(.semibold))
            .tint(Theme.accent)

            HStack {
                Spacer()
                Button(role: .destructive) {
                    var bp = draft.blueprint ?? WorldBlueprint()
                    guard bp.triggers.indices.contains(idx) else { return }
                    let removed = bp.triggers.remove(at: idx)
                    draft.blueprint = bp
                    expandedTriggerIDs.remove(removed.id)
                } label: {
                    Label("Remove Rule", systemImage: "trash").font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Local Field Helpers

    private func studioHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Caps(text: title, color: Theme.accent)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func studioField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.dim)
            TextField(placeholder, text: text)
                .font(.callout)
                .padding(10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        }
    }

    private func studioEditor(_ label: String, text: Binding<String>, placeholder: String, lines: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.dim)
            TextField(placeholder, text: text, axis: .vertical)
                .font(.callout)
                .lineLimit(lines)
                .padding(10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        }
    }
}

/// Wizard sheet inside `StoryStudioView` for creating or importing `.phonodeck` stories:
/// 1) Read concise authoring guidelines, 2) Copy a complete AI Skeleton Prompt for any LLM,
/// 3) Paste the resulting JSON (or pick a `.phonodeck` file) directly into the Studio to hone!
struct StoryWizardSheet: View {
    @Environment(\.dismiss) private var dismiss
    let currentDraft: Experience
    let onLoaded: (Experience, String) -> Void

    enum WizardStep: Int, CaseIterable, Identifiable {
        case prompt = 0
        case paste = 1
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .prompt: return "1. Get Prompt"
            case .paste: return "2. Paste & Import"
            }
        }
    }

    @State private var step: WizardStep = .prompt
    @State private var pitch = ""
    @State private var pastedJSON = ""
    @State private var copiedPrompt = false
    @State private var errorMessage = ""
    @State private var pickingFile = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Step", selection: $step) {
                    ForEach(WizardStep.allCases) { s in
                        Text(s.title).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.bg)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch step {
                        case .prompt:
                            Text("Describe your story idea, copy the ready-made prompt, and paste it into Claude, Gemini, or ChatGPT. Then switch to Step 2 to paste the reply back in.")
                                .font(.subheadline)
                                .foregroundStyle(Theme.dim)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Your Story Pitch (optional)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.dim)
                                TextField("e.g. First morning commanding a Nebula-class starship, 2370 — the computer refuses to recognize you…", text: $pitch, axis: .vertical)
                                    .font(.callout)
                                    .lineLimit(3...6)
                                    .padding(12)
                                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                            }

                            Button {
                                let prompt = WorldBlueprint.authoringPrompt(pitch: pitch, existing: currentDraft)
                                #if canImport(UIKit)
                                UIPasteboard.general.string = prompt
                                #endif
                                withAnimation(.easeOut(duration: 0.2)) { copiedPrompt = true }
                            } label: {
                                Label(copiedPrompt ? "Copied Prompt!" : "Copy AI Prompt",
                                      systemImage: copiedPrompt ? "checkmark.circle.fill" : "doc.on.doc")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                            .foregroundStyle(Theme.onAccent)

                            if copiedPrompt {
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) { step = .paste }
                                } label: {
                                    Label("Next: Paste Reply →", systemImage: "arrow.right.circle")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.bordered)
                            }

                            Text("Includes rooms, cast pronouns, story beats, timed events, and an era-appropriate ship/facility computer voice when it fits your setting.")
                                .font(.caption)
                                .foregroundStyle(Theme.dim)

                        case .paste:
                            Text("Paste the JSON reply from your AI, or import a saved `.phonodeck` file directly.")
                                .font(.subheadline)
                                .foregroundStyle(Theme.dim)

                            HStack(spacing: 10) {
                                #if canImport(UIKit)
                                Button {
                                    if let clip = UIPasteboard.general.string, !clip.isEmpty {
                                        pastedJSON = clip
                                        errorMessage = ""
                                    }
                                } label: {
                                    Label("Paste Clipboard", systemImage: "doc.on.clipboard")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.bordered)
                                #endif

                                Button {
                                    pickingFile = true
                                } label: {
                                    Label("Import File", systemImage: "folder")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.bordered)
                            }

                            TextField("Paste JSON here (```json fences are fine)…", text: $pastedJSON, axis: .vertical)
                                .font(.caption.monospaced())
                                .lineLimit(6...10)
                                .padding(10)
                                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))

                            if !errorMessage.isEmpty {
                                Text(errorMessage)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }

                            Button {
                                importText(pastedJSON)
                            } label: {
                                Label("Load Story into Studio", systemImage: "square.and.arrow.down")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                            .foregroundStyle(Theme.onAccent)
                            .disabled(pastedJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(16)
                }
            }
            .background(Theme.bg)
            .navigationTitle("Create with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $pickingFile,
                allowedContentTypes: [.json, .plainText, .data]
            ) { result in
                switch result {
                case .success(let url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url), let raw = String(data: data, encoding: .utf8) {
                        importText(raw)
                    } else {
                        errorMessage = "Could not read the selected file."
                    }
                case .failure(let err):
                    errorMessage = err.localizedDescription
                }
            }
        }
    }

    private func importText(_ raw: String) {
        errorMessage = ""
        switch WorldBlueprint.decodeExperienceJSON(raw) {
        case .success(let exp):
            let bp = exp.blueprint ?? WorldBlueprint()
            let summary = "Loaded \"\(exp.title)\": \(bp.rooms.count) rooms, \(exp.dossier?.characters.count ?? 0) cast, \(exp.caseBoard?.clues.count ?? 0) beats, \(bp.events.count) events, \(bp.triggers.count) rules"
            onLoaded(exp, summary)
            dismiss()
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
