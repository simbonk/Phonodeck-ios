import SwiftUI

/// Story Writer's Studio: inspect, paint, edit, save, and share every element of a Phonodeck
/// experience — premise, period voice & vocabulary, historical/technical facts, character dossiers,
/// and Story Poles Blueprints — then playtest immediately or export as a portable `.phonodeck` file.
struct StoryStudioView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Identifiable {
        case basics = "Basics"
        case cast = "Cast"
        case world = "World"
        case plot = "Plot"
        case realism = "Realism"
        var id: String { rawValue }
    }

    @State private var draft: Experience
    @State private var tab: Tab = .basics
    @State private var newFactText = ""
    @State private var statusBanner = ""
    @State private var expandedCharIDs: Set<UUID> = []
    @State private var expandedPoleIDs: Set<String> = []
    @State private var showingWizard = false

    /// True when editing a user-owned saved draft (updates in place on Save); false when opening a
    /// built-in curated preset ("Save Copy" forks a new UUID while keeping `basePrebuiltID`).
    let isUserDraft: Bool
    /// Called when the writer taps "Use in Setup" so `CuratorView` launches with their live edits.
    let onApply: (Experience) -> Void

    init(experience: Experience, isUserDraft: Bool = false, onApply: @escaping (Experience) -> Void) {
        var copy = experience
        if copy.dossier == nil {
            copy.dossier = WorldDossier()
        }
        if copy.blueprint == nil {
            copy.blueprint = WorldBlueprint()
        }
        _draft = State(initialValue: copy)
        self.isUserDraft = isUserDraft
        self.onApply = onApply
    }

    private var dossierBinding: Binding<WorldDossier> {
        Binding(
            get: { draft.dossier ?? WorldDossier() },
            set: { draft.dossier = $0 }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Studio section", selection: $tab) {
                    ForEach(Tab.allCases) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if !statusBanner.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.accent)
                        Text(statusBanner)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.fg)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Theme.accent.opacity(0.12))
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch tab {
                        case .basics: basicsTab
                        case .cast: castTab
                        case .world: StoryWorldTabView(draft: $draft)
                        case .plot: plotTab
                        case .realism: realismTab
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Theme.bg)
            .navigationTitle("Story Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showingWizard = true
                    } label: {
                        Label("AI Wizard", systemImage: "wand.and.stars")
                    }
                    if let url = app.library.exportFile(cleanedForExport()) {
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .sheet(isPresented: $showingWizard) {
                StoryWizardSheet(currentDraft: cleanedForExport()) { loaded, summary in
                    var next = loaded
                    if next.dossier == nil { next.dossier = WorldDossier() }
                    if next.blueprint == nil { next.blueprint = WorldBlueprint() }
                    draft = next
                    tab = .world
                    withAnimation(.easeOut(duration: 0.2)) {
                        statusBanner = summary
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { footerBar }
        }
    }

    // MARK: - Tab 1: Basics & Premise

    private var basicsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Story Identity", subtitle: "Name your world, credit yourself as author, and choose Guided Adventure vs. Open Experience.")
            labeledField("Title", text: $draft.title, placeholder: "e.g. Butte de Warlencourt: The Durham Line")
            labeledField("Author", text: $draft.author, placeholder: "Your name or pen name (shown when shared)")

            Toggle(isOn: Binding(
                get: { !draft.simulator },
                set: { isGuided in
                    draft.simulator = !isGuided
                    if isGuided && draft.caseBoard == nil {
                        draft.caseBoard = CaseBoard(
                            objective: draft.goal.isEmpty ? "Uncover the truth and resolve the crisis." : draft.goal,
                            clues: [],
                            readyThreshold: 1,
                            finalePrompt: "",
                            signpost: ""
                        )
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Guided Adventure (Story Poles & Mission)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                    Text(draft.simulator ? "Open Experience — pure atmosphere and freeform dialogue, no mission pushes." : "Multi-room guided plot with clues, nudges, and a climax.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
            }
            .tint(Theme.accent)
            .padding(12)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))

            labeledField("Core Feeling", text: $draft.feeling, placeholder: "e.g. Gritty, deeply human camaraderie and quiet courage")
            labeledField("World & Era", text: $draft.world, placeholder: "e.g. 5 November 1916, Snag Trench near Le Sars, Somme front")
            labeledField("Your Role", text: $draft.who, placeholder: "e.g. A seasoned Sergeant of the 8th Battalion, Durham Light Infantry")
            labeledField("Your Traits", text: $draft.traits, placeholder: "e.g. Resourceful, protective of your men, calm under fire")
            labeledEditor("Premise & Situation", text: $draft.describe, placeholder: "What is happening as the story opens?", lines: 3...8)
            labeledEditor("Starting Room / Atmosphere", text: $draft.place, placeholder: "Describe the opening space, sights, smells, and connected exits.", lines: 2...5)
            labeledField("Tone / Boundaries to Avoid", text: $draft.avoid, placeholder: "e.g. Keep respectful, no gratuitous gore, no modern slang")
        }
    }

    // MARK: - Tab 2: Realism Dossier

    private var realismTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Paint Realism for the Phonodeck", subtitle: "Give the storyteller concrete period vocabulary, historical or technical facts, and director notes so replies stay authentic instead of generic.")

            labeledEditor(
                "Period Voice & Vocabulary (injected every turn)",
                text: dossierBinding.voiceAndVocabulary,
                placeholder: "e.g. Authentic 1916 County Durham British speech ('marra', 'stand-to', 'duckboards', 'Fullerphone'). Never modern US radio slang ('copy that', 'roger').",
                lines: 3...6
            )

            labeledEditor(
                "Director's Notes (tone, pacing & authenticity)",
                text: dossierBinding.directorNotes,
                placeholder: "Notes on historical accuracy, emotional tone, or pacing for this experience.",
                lines: 2...5
            )

            VStack(alignment: .leading, spacing: 8) {
                Caps(text: "Historical, Technical & Situational Facts (\(dossierBinding.wrappedValue.realismFacts.count))", color: Theme.accent)
                Text("Loaded into ground truth and Inquiry—characters draw on these whenever asked about the era, gear, battle, or situation.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)

                let facts = dossierBinding.wrappedValue.realismFacts
                ForEach(Array(facts.indices), id: \.self) { idx in
                    HStack(alignment: .top, spacing: 8) {
                        TextField("Realism fact", text: Binding(
                            get: {
                                let list = draft.dossier?.realismFacts ?? []
                                return list.indices.contains(idx) ? list[idx] : ""
                            },
                            set: { val in
                                var d = draft.dossier ?? WorldDossier()
                                if d.realismFacts.indices.contains(idx) {
                                    d.realismFacts[idx] = val
                                    draft.dossier = d
                                }
                            }
                        ), axis: .vertical)
                        .font(.callout)
                        .lineLimit(1...4)
                        .padding(10)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))

                        Button(role: .destructive) {
                            var d = draft.dossier ?? WorldDossier()
                            if d.realismFacts.indices.contains(idx) {
                                d.realismFacts.remove(at: idx)
                                draft.dossier = d
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .padding(10)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                HStack(spacing: 8) {
                    TextField("Add a new historical, technical, or situational fact…", text: $newFactText, axis: .vertical)
                        .font(.callout)
                        .lineLimit(1...3)
                        .padding(10)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent.opacity(0.4)))
                    Button {
                        let trimmed = newFactText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        var d = draft.dossier ?? WorldDossier()
                        d.realismFacts.append(trimmed)
                        draft.dossier = d
                        newFactText = ""
                    } label: {
                        Image(systemName: "plus")
                            .bold()
                            .padding(8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.onAccent)
                    .disabled(newFactText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Tab 3: Cast Dossiers

    private var castTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Character Dossiers", subtitle: "Describe looks, uniforms/kit, voices (include 'British' or 'Durham' for English Kokoro accents), habits, backstories, and relationships.")

            let chars = dossierBinding.wrappedValue.characters
            if chars.isEmpty {
                Text("No individual character sheets yet. Tap Add Character to paint your cast in detail.")
                    .font(.callout)
                    .foregroundStyle(Theme.dim)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            }

            ForEach(chars) { sheet in
                let isOpen = expandedCharIDs.contains(sheet.id)
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            if isOpen { expandedCharIDs.remove(sheet.id) }
                            else { expandedCharIDs.insert(sheet.id) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "person.text.rectangle")
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sheet.name.isEmpty ? "Unnamed Character" : sheet.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.fg)
                                let meta = [sheet.role, sheet.room].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !meta.isEmpty {
                                    Text(meta)
                                        .font(.caption)
                                        .foregroundStyle(Theme.dim)
                                }
                            }
                            Spacer()
                            Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                                .font(.caption)
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    .buttonStyle(.plain)

                    if isOpen, let idx = (draft.dossier?.characters ?? []).firstIndex(where: { $0.id == sheet.id }) {
                        characterEditor(index: idx)
                    }
                }
                .padding(12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }

            Button {
                var d = draft.dossier ?? WorldDossier()
                let fresh = WorldDossier.CharacterSheet(name: "New Character", role: "Ally")
                d.characters.append(fresh)
                draft.dossier = d
                expandedCharIDs.insert(fresh.id)
            } label: {
                Label("Add Character Sheet", systemImage: "person.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
    }

    private func characterEditor(index idx: Int) -> some View {
        func bind(_ kp: WritableKeyPath<WorldDossier.CharacterSheet, String>) -> Binding<String> {
            Binding(
                get: {
                    let list = draft.dossier?.characters ?? []
                    return list.indices.contains(idx) ? list[idx][keyPath: kp] : ""
                },
                set: { val in
                    var d = draft.dossier ?? WorldDossier()
                    if d.characters.indices.contains(idx) {
                        d.characters[idx][keyPath: kp] = val
                        draft.dossier = d
                    }
                }
            )
        }
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            labeledField("Name", text: bind(\.name), placeholder: "e.g. Corporal Alfie Briggs")
            labeledField("Role", text: bind(\.role), placeholder: "e.g. Section Corporal at Periscope Post")
            labeledField("Starting Room", text: bind(\.room), placeholder: "e.g. Snag Trench Fire-Bay")
            labeledField("Looks", text: bind(\.looks), placeholder: "Age, build, expression, distinctive details")
            labeledField("Uniform / Wears", text: bind(\.wears), placeholder: "Exact kit, uniform, insignia, gear")
            labeledField("Voice & Accent", text: bind(\.voice), placeholder: "e.g. Dry gravelly Northern English Sunderland accent")
            labeledField("Habit", text: bind(\.habit), placeholder: "Small physical tell or mannerism")
            labeledField("Wants", text: bind(\.wants), placeholder: "What drives them in this scene")
            labeledEditor("Backstory / Private Weight", text: bind(\.backstory), placeholder: "Personal history kept close until asked", lines: 2...5)
            labeledEditor("Ties to Other Characters", text: bind(\.ties), placeholder: "How they view and know the rest of the cast", lines: 2...4)

            HStack {
                Spacer()
                Button(role: .destructive) {
                    var d = draft.dossier ?? WorldDossier()
                    if d.characters.indices.contains(idx) {
                        let removedID = d.characters[idx].id
                        d.characters.remove(at: idx)
                        draft.dossier = d
                        expandedCharIDs.remove(removedID)
                    }
                } label: {
                    Label("Remove Character", systemImage: "trash")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Tab 4: Story Poles Blueprint

    private var plotTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Story Poles & Climax", subtitle: "Shape each room's surface hook, hidden breakthrough, unlock trigger, and next-step pull—then playtest to hone the feel.")

            if draft.caseBoard == nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("This experience is currently open-ended with no Story Poles.")
                        .font(.callout)
                        .foregroundStyle(Theme.dim)
                    Button {
                        draft.simulator = false
                        draft.caseBoard = CaseBoard(
                            objective: draft.goal.isEmpty ? "Uncover the truth and resolve the crisis." : draft.goal,
                            clues: [
                                CaseClue(
                                    id: "pole_1",
                                    title: "Opening Lead",
                                    hook: "Describe the surface dilemma waiting in the first room.",
                                    detail: "Describe the breakthrough revealed once the player engages.",
                                    sourceKind: .person,
                                    sourceName: draft.dossier?.characters.first?.name ?? "",
                                    room: "",
                                    gateKind: .collaborate,
                                    trigger: "Ask what happened or inspect the key object",
                                    pull: "Point the player toward the next room."
                                )
                            ],
                            readyThreshold: 1,
                            finalePrompt: "Describe how the climax resolves once all leads are in.",
                            signpost: ""
                        )
                    } label: {
                        Label("Add Story Poles Blueprint", systemImage: "map.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.onAccent)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            } else {
                labeledEditor("Mission Objective", text: boardBinding(\.objective), placeholder: "The overarching goal of this Guided Adventure", lines: 2...4)
                labeledEditor("Finale Climax Resolution", text: boardBinding(\.finalePrompt), placeholder: "What happens when the player gives the final command?", lines: 3...6)
                labeledField("Signpost Summary", text: boardBinding(\.signpost), placeholder: "e.g. Start in Dugout -> Snag Fire-Bay -> Signals Sap")

                let clues = draft.caseBoard?.clues ?? []
                ForEach(clues) { clue in
                    let isOpen = expandedPoleIDs.contains(clue.id)
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                if isOpen { expandedPoleIDs.remove(clue.id) }
                                else { expandedPoleIDs.insert(clue.id) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "flag.fill")
                                    .foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(clue.title.isEmpty ? clue.id : clue.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Theme.fg)
                                    let meta = [clue.room, clue.sourceName].filter { !$0.isEmpty }.joined(separator: " · ")
                                    if !meta.isEmpty {
                                        Text(meta)
                                            .font(.caption)
                                            .foregroundStyle(Theme.dim)
                                    }
                                }
                                Spacer()
                                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                                    .font(.caption)
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .buttonStyle(.plain)

                        if isOpen, let idx = (draft.caseBoard?.clues ?? []).firstIndex(where: { $0.id == clue.id }) {
                            poleEditor(index: idx)
                        }
                    }
                    .padding(12)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                }

                Button {
                    guard var b = draft.caseBoard else { return }
                    let n = b.clues.count + 1
                    let newID = "pole_\(n)_\(Int.random(in: 100...999))"
                    if !b.clues.isEmpty {
                        b.clues[b.clues.count - 1].nextPoles = [newID]
                    }
                    b.clues.append(CaseClue(
                        id: newID,
                        title: "Plot Point \(n)",
                        hook: "",
                        detail: "",
                        sourceKind: .person,
                        sourceName: "",
                        room: "",
                        gateKind: .collaborate,
                        trigger: "",
                        pull: ""
                    ))
                    b.readyThreshold = b.clues.count
                    draft.caseBoard = b
                    expandedPoleIDs.insert(newID)
                } label: {
                    Label("Add Story Pole", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func boardBinding(_ kp: WritableKeyPath<CaseBoard, String>) -> Binding<String> {
        Binding(
            get: { draft.caseBoard?[keyPath: kp] ?? "" },
            set: { val in
                guard var b = draft.caseBoard else { return }
                b[keyPath: kp] = val
                draft.caseBoard = b
            }
        )
    }

    private func poleEditor(index idx: Int) -> some View {
        func bind(_ kp: WritableKeyPath<CaseClue, String>) -> Binding<String> {
            Binding(
                get: {
                    let list = draft.caseBoard?.clues ?? []
                    return list.indices.contains(idx) ? list[idx][keyPath: kp] : ""
                },
                set: { val in
                    guard var b = draft.caseBoard, b.clues.indices.contains(idx) else { return }
                    b.clues[idx][keyPath: kp] = val
                    draft.caseBoard = b
                }
            )
        }
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            labeledField("Title", text: bind(\.title), placeholder: "e.g. Snag Trench Fire-Bay: The Shuttered Lamp")
            labeledField("Room", text: bind(\.room), placeholder: "Exact room name")
            labeledField("Specialist Character", text: bind(\.sourceName), placeholder: "Character who delivers this beat")
            labeledEditor("Stage A · Surface Hook (what's visible on arrival)", text: bind(\.hook), placeholder: "What the player sees/hears before solving the beat", lines: 2...5)
            labeledEditor("Stage C · Hidden Breakthrough (revealed on unlock)", text: bind(\.detail), placeholder: "Exact concrete discovery spoken aloud", lines: 2...6)
            labeledField("Stage B · Unlock Trigger", text: bind(\.trigger), placeholder: "What the player asks or does to unlock it")
            labeledEditor("Stage D · Next-Step Pull", text: bind(\.pull), placeholder: "Where the character points the player next", lines: 2...4)

            HStack {
                Spacer()
                Button(role: .destructive) {
                    guard var b = draft.caseBoard, b.clues.indices.contains(idx) else { return }
                    let removed = b.clues.remove(at: idx)
                    b.readyThreshold = max(1, b.clues.count)
                    draft.caseBoard = b
                    expandedPoleIDs.remove(removed.id)
                } label: {
                    Label("Remove Pole", systemImage: "trash")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Footer & Helpers

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                saveDraftCopy()
            } label: {
                Label(isUserDraft ? "Save Draft" : "Save My Copy", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)

            Spacer()

            Button {
                let finalExp = cleanedForUse()
                onApply(finalExp)
                dismiss()
            } label: {
                Text("Use in Setup →")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Theme.onAccent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func cleanedForUse() -> Experience {
        var e = draft
        if var d = e.dossier {
            d.realismFacts = d.realismFacts
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            e.dossier = d.isEmpty ? nil : d
        }
        if let b = e.caseBoard {
            e.caseBoard = b.resetForExport()
        }
        if let bp = e.blueprint {
            e.blueprint = bp.isEmpty ? nil : bp.resetForExport()
        }
        return e
    }

    private func cleanedForExport() -> Experience {
        var e = cleanedForUse()
        // Clear built-in prebuilt ID on exported copies only if custom; keeping basePrebuiltID lets
        // recipients with the same app version also enjoy instant 3s launch with all edits intact!
        e.format = 4
        return e
    }

    private func saveDraftCopy() {
        var copy = cleanedForUse()
        if !isUserDraft {
            // Preserve the prebuilt room template ID if forked from a curated prebuilt world.
            if copy.basePrebuiltID == nil && PrebuiltWorlds.hasPrebuilt(copy.id) {
                copy.basePrebuiltID = copy.id
            }
            copy.id = UUID()
            if !copy.title.lowercased().contains("(custom)") && CuratedExperiences.all.contains(where: { $0.title.caseInsensitiveCompare(copy.title) == .orderedSame }) {
                copy.title += " (Custom)"
            }
        }
        let saved = app.library.saveExperience(copy)
        draft = saved
        onApply(saved)
        withAnimation(.easeOut(duration: 0.2)) {
            statusBanner = isUserDraft ? "Saved changes to \"\(saved.title)\"" : "Saved \"\(saved.title)\" to Your Stories"
        }
    }

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Caps(text: title, color: Theme.accent)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func labeledField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.dim)
            TextField(placeholder, text: text)
                .font(.callout)
                .padding(10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        }
    }

    private func labeledEditor(_ label: String, text: Binding<String>, placeholder: String, lines: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.dim)
            TextField(placeholder, text: text, axis: .vertical)
                .font(.callout)
                .lineLimit(lines)
                .padding(10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        }
    }
}
