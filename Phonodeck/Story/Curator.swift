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

    private var hasPrebuilt: Bool { preset.map { PrebuiltWorlds.hasPrebuilt($0) } ?? false }
    private var usePrebuilt: Bool { hasPrebuilt && !renderFresh }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Caps(text: "Choose a world", color: Theme.dim)
                        Text("Pick a story or build your own")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(Theme.fg)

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
            .safeAreaInset(edge: .bottom) { navBar }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear(perform: setUp)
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

    // MARK: - Build Your Own Entry (Unified Story Studio)

    private var buildYourOwnRow: some View {
        HStack(spacing: 8) {
            BigCard(primary: preset == nil, glow: true) {
                var blank = Experience()
                blank.id = UUID()
                blank.simulator = false
                studioTarget = StudioTarget(experience: blank, isUserDraft: false, openWizard: false)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("✦ Build a new world")
                        .font(.headline.bold())
                    Text("Open Story Studio to draft with AI or craft your cast, clock, secrets, and guards.")
                        .font(.caption)
                        .opacity(0.85)
                }
            }

            Button {
                var blank = Experience()
                blank.id = UUID()
                studioTarget = StudioTarget(experience: blank, isUserDraft: false, openWizard: true)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "wand.and.stars")
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                    Text("AI / Import")
                        .font(.caption2.bold())
                        .foregroundStyle(Theme.fg)
                }
                .frame(width: 82)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.accent.opacity(0.4)))
            }
            .buttonStyle(.plain)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Selected World Drawer (Clean & Uncluttered)

    private func selectedPanel(_ p: Experience) -> some View {
        let isSavedDraft = app.library.imported.contains { $0.id == p.id }
        let roomsCount = p.blueprint?.rooms.count ?? 0
        let chars = p.dossier?.characters.count ?? 0
        let poles = p.caseBoard?.clues.count ?? 0
        let events = p.blueprint?.events.count ?? 0
        let rules = p.blueprint?.triggers.count ?? 0
        let summaryBits = [
            roomsCount > 0 ? "\(roomsCount) rooms" : nil,
            chars > 0 ? "\(chars) cast" : nil,
            poles > 0 ? "\(poles) poles" : nil,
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
                    Text("Fast Start (~3s)").tag(false)
                    Text("Fresh AI Render").tag(true)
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

            // Single unified Studio entry (replaces both old Studio button and redundant Blueprint button).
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
                        Text(summaryBits.isEmpty ? "View or edit cast, world clock, alliances, secrets, plot & share .phonodeck" : "\(summaryBits) · Edit, fork, or share .phonodeck")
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
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if sel {
                            preset = nil
                            renderFresh = false
                        } else {
                            preset = p
                            describe = p.describe
                            renderFresh = !PrebuiltWorlds.hasPrebuilt(p)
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
                            if PrebuiltWorlds.hasPrebuilt(p) {
                                Text("Fast ~3s")
                                    .font(.caption2)
                                    .opacity(sel ? 0.85 : 0.65)
                            } else if !p.author.isEmpty {
                                Text("by \(p.author)")
                                    .font(.caption2)
                                    .opacity(sel ? 0.85 : 0.65)
                                    .lineLimit(1)
                            }
                        }
                        Text(p.title).font(.subheadline.weight(.semibold))
                        if !p.feeling.isEmpty {
                            Text(p.feeling).font(.caption).opacity(0.78).lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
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
            Button("Close", role: .cancel) { dismiss() }
            Spacer()
            if preset != nil {
                Button {
                    launchSelected()
                } label: {
                    Text(usePrebuilt ? "Enter World →" : "Build & Enter →")
                        .bold()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(Theme.onAccent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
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
