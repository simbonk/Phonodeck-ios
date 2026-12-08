import SwiftUI

/// Streamlined World Picker: pick a curated Guided Adventure, a cozy Open Experience, one of your
/// saved/shared `.phonodeck` stories, or jump straight into the unified Story Studio to build a
/// brand-new world with AI help.
struct CuratorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    /// Optional experience to pre-select (e.g. a `.phonodeck` file just imported).
    var start: Experience?

    @State private var preset: Experience?
    @State private var renderFresh = false
    @State private var describe = ""
    @State private var studioTarget: StudioTarget?
    @State private var showingCreateOptions = false
    @State private var importingFile = false

    private var hasPrebuilt: Bool { preset.map { PrebuiltWorlds.hasPrebuilt($0) } ?? false }
    private var usePrebuilt: Bool { hasPrebuilt && !renderFresh }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Caps(text: "Choose a world", color: Theme.dim)
                                Text("Pick a story or create your own")
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(Theme.fg)
                            }
                            Spacer(minLength: 8)
                            Button {
                                dismiss()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.fg)
                                    .frame(width: 36, height: 36)
                                    .background(Theme.panel, in: Circle())
                                    .overlay(Circle().stroke(Theme.line))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Close")
                        }

                        buildYourOwnRow

                        sectionHeader(
                            icon: "map.fill",
                            title: "Guided adventures · Mission & timed stakes",
                            subtitle: "Multi-room stories with clues, alliances, timed events, and an ending.",
                            color: Theme.accent
                        )
                        presetGrid(CuratedExperiences.guidedAdventures)

                        sectionHeader(
                            icon: "sparkles",
                            title: "Open experiences · No plot, just be there",
                            subtitle: "No countdown or mission pushes—just step into a rich scene and talk freely.",
                            color: Theme.dim
                        )
                        presetGrid(CuratedExperiences.openExperiences)

                        if !app.library.imported.isEmpty {
                            sectionHeader(
                                icon: "pencil.and.outline",
                                title: "Your stories & shared (.phonodeck)",
                                subtitle: "Saved drafts and imported worlds—tap to play, edit in Story Studio, or share.",
                                color: Theme.accent
                            )
                            presetGrid(app.library.imported)
                        }

                        if let p = preset {
                            selectedPanel(p)
                                .id("selectedPreset")
                        }
                    }
                    .padding(20)
                    .padding(.bottom, preset != nil ? 12 : 24)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: preset?.id) { _, id in
                    guard id != nil else { return }
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("selectedPreset", anchor: .top)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom) {
                if preset != nil { navBar }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear(perform: setUp)
        .confirmationDialog("Create a World", isPresented: $showingCreateOptions, titleVisibility: .visible) {
            Button("Describe it to AI (Prompt / Paste JSON)") {
                var blank = Experience()
                blank.id = UUID()
                studioTarget = StudioTarget(experience: blank, isUserDraft: false, openWizard: true)
            }
            Button("Import a .phonodeck File") {
                importingFile = true
            }
            Button("Start Blank in Story Studio") {
                var blank = Experience()
                blank.id = UUID()
                blank.simulator = false
                studioTarget = StudioTarget(experience: blank, isUserDraft: false, openWizard: false)
            }
            Button("Cancel", role: .cancel) {}
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: [.phonodeckExperience, .json]) { result in
            if case .success(let url) = result {
                app.importFile(url)
                if let latest = app.library.imported.first {
                    preset = latest
                    describe = latest.describe
                    renderFresh = !PrebuiltWorlds.hasPrebuilt(latest)
                }
            }
        }
        .sheet(item: $studioTarget) { target in
            StoryStudioView(
                experience: target.experience,
                isUserDraft: target.isUserDraft,
                openWizardInitially: target.openWizard,
                onSave: { saved in
                    preset = saved
                    describe = saved.describe
                    renderFresh = !PrebuiltWorlds.hasPrebuilt(saved)
                },
                onPlay: { exp, fastStart in
                    app.engine.create(exp, player: PlayerDetails.saved, usePrebuilt: fastStart)
                    dismiss()
                }
            )
        }
    }

    // MARK: - Build Your Own Entry (Single Unified Create Entry)

    private var buildYourOwnRow: some View {
        BigCard(primary: preset == nil, glow: true) {
            showingCreateOptions = true
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("✦ Create a World")
                        .font(.headline.bold())
                    Text("Describe an idea to AI, import a .phonodeck file, or start blank in Story Studio.")
                        .font(.caption)
                        .opacity(0.85)
                }
                Spacer(minLength: 4)
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .opacity(0.9)
            }
        }
    }

    // MARK: - Selected World Drawer (Clean & Uncluttered)

    private func selectedPanel(_ p: Experience) -> some View {
        let isSavedDraft = app.library.imported.contains { $0.id == p.id }
        let roomsCount = p.blueprint?.rooms.count ?? 0
        let chars = p.dossier?.characters.count ?? 0
        let beats = p.caseBoard?.clues.count ?? 0
        let events = p.blueprint?.events.count ?? 0
        let rules = p.blueprint?.triggers.count ?? 0
        let summaryBits = [
            roomsCount > 0 ? "\(roomsCount) rooms" : nil,
            chars > 0 ? "\(chars) cast" : nil,
            beats > 0 ? "\(beats) beats" : nil,
            events > 0 ? "\(events) events" : nil,
            rules > 0 ? "\(rules) rules" : nil
        ].compactMap { $0 }.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 10) {
            Divider().padding(.top, 4)

            HStack(alignment: .firstTextBaseline) {
                Text(p.title)
                    .font(.headline)
                    .foregroundStyle(Theme.fg)
                Spacer()
                Text(p.simulator ? "Open World" : "Guided Mission")
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.accent.opacity(0.14), in: Capsule())
                    .foregroundStyle(Theme.accent)
            }

            if PrebuiltWorlds.hasPrebuilt(p) {
                Picker("Start mode", selection: $renderFresh) {
                    Text("Instant Start").tag(false)
                    Text("Fresh AI Build").tag(true)
                }
                .pickerStyle(.segmented)
            }

            if !PrebuiltWorlds.hasPrebuilt(p) || renderFresh {
                TextField("Premise (edit if you like)", text: $describe, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(3...8)
                    .padding(12)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            } else {
                Text(p.describe)
                    .font(.subheadline)
                    .foregroundStyle(Theme.dim)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.panel.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }

            Button {
                studioTarget = StudioTarget(experience: p, isUserDraft: isSavedDraft, openWizard: false)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "paintbrush.pointed.fill")
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Inspect or Edit in Story Studio")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.fg)
                        Text(summaryBits.isEmpty ? "Edit cast, rooms, story beats, clock & share .phonodeck" : "\(summaryBits) · Edit, fork, or share .phonodeck")
                            .font(.caption)
                            .foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
                .padding(12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent.opacity(0.45)))
            }
            .buttonStyle(.plain)

            if isSavedDraft {
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        app.library.deleteImported(p)
                        preset = nil
                        renderFresh = false
                    } label: {
                        Label("Delete saved story", systemImage: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    // MARK: - Sections & Grid

    private func sectionHeader(icon: String, title: String, subtitle: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                Caps(text: title, color: color)
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(Theme.dim)
        }
        .padding(.top, 8)
    }

    private func presetGrid(_ list: [Experience]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 8)], spacing: 8) {
            ForEach(list) { p in
                let sel = preset?.id == p.id
                let isGuided = !p.simulator
                let isSlowBuild = !PrebuiltWorlds.hasPrebuilt(p)
                let premise = p.describe.trimmingCharacters(in: .whitespacesAndNewlines)
                let summaryText = premise.isEmpty ? p.feeling : premise
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if sel {
                            preset = nil
                            renderFresh = false
                        } else {
                            preset = p
                            describe = p.describe
                            renderFresh = isSlowBuild
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Label(isGuided ? "Guided" : "Open",
                                  systemImage: isGuided ? "map.fill" : "sparkles")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    sel
                                        ? Theme.onAccent.opacity(0.20)
                                        : (isGuided ? Theme.accent.opacity(0.16) : Theme.fg.opacity(0.08)),
                                    in: Capsule()
                                )
                                .foregroundStyle(sel ? Theme.onAccent : (isGuided ? Theme.accent : Theme.dim))
                            Spacer(minLength: 4)
                            Text(isSlowBuild ? "AI Build · ~\(p.minutes) min" : "~\(p.minutes) min")
                                .font(.caption2.monospacedDigit())
                                .opacity(sel ? 0.85 : 0.7)
                                .lineLimit(1)
                        }
                        Text(p.title).font(.subheadline.weight(.semibold))
                        if !summaryText.isEmpty {
                            Text(summaryText)
                                .font(.caption)
                                .opacity(0.8)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                    .padding(12)
                    .foregroundStyle(sel ? Theme.onAccent : Theme.fg)
                    .background(sel ? Theme.accent : Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(sel ? Theme.accent : (isGuided ? Theme.accent.opacity(0.35) : Theme.line),
                                    lineWidth: sel || isGuided ? 1.2 : 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Bottom Bar & Launch

    private var navBar: some View {
        HStack(spacing: 10) {
            if let p = preset {
                Text(p.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                launchSelected()
            } label: {
                Text(usePrebuilt ? "Enter World →" : "Build & Enter →")
                    .bold()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Theme.onAccent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.bg.opacity(0.96))
        .overlay(alignment: .top) { Divider() }
    }

    private func launchSelected() {
        guard var e = preset else { return }
        if !usePrebuilt {
            e.describe = describe
        }
        if e.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            e.title = "My Adventure"
        }
        app.engine.create(e, player: PlayerDetails.saved, usePrebuilt: usePrebuilt)
        dismiss()
    }

    private func setUp() {
        if let s = start {
            preset = s
            describe = s.describe
            renderFresh = !PrebuiltWorlds.hasPrebuilt(s)
        }
    }
}
