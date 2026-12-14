import SwiftUI

/// Identifiable payload for presenting `StoryStudioView` via `.sheet(item:)` so SwiftUI never
/// renders a blank sheet from stale `@State` capture.
struct StudioTarget: Identifiable {
    let id = UUID()
    let experience: Experience
    let isUserDraft: Bool
    var openWizard: Bool = false

    /// Builds a rich, complete `Experience` for inspecting/editing an existing played `Adventure`,
    /// automatically hydrating the latest curated blueprint/dossier for older saves.
    static func fromAdventure(_ a: Adventure) -> StudioTarget {
        var exp = a.setup
        if exp.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            exp.title = a.title
        }
        let templateID = exp.basePrebuiltID ?? exp.id
        if let builtIn = CuratedExperiences.all.first(where: {
            $0.id == templateID || $0.title.caseInsensitiveCompare(exp.title) == .orderedSame
        }) {
            if exp.dossier == nil || exp.dossier?.isEmpty == true { exp.dossier = builtIn.dossier }
            if exp.blueprint == nil || exp.blueprint?.isEmpty == true { exp.blueprint = builtIn.blueprint }
            if exp.caseBoard == nil { exp.caseBoard = builtIn.caseBoard }
            if exp.basePrebuiltID == nil && PrebuiltWorlds.hasPrebuilt(builtIn) {
                exp.basePrebuiltID = builtIn.id
            }
        }
        if let liveBoard = a.caseBoard {
            exp.caseBoard = liveBoard.resetForExport()
        }
        if (exp.blueprint?.rooms.isEmpty ?? true), !a.rooms.isEmpty {
            var bp = exp.blueprint ?? WorldBlueprint()
            bp.rooms = a.rooms.enumerated().map { idx, rm in
                let desc = a.lore.first(where: { $0.kind == .place && $0.name.caseInsensitiveCompare(rm.name) == .orderedSame })?.desc ?? ""
                return RoomSpec.from(room: rm, isStartingRoom: idx == 0 || rm.id == a.roomID, description: desc, spatialFrame: a.spatialFrame)
            }
            exp.blueprint = bp
        }
        return StudioTarget(experience: exp, isUserDraft: false, openWizard: false)
    }
}

/// Unified "Build Your World" Story Studio: inspect any curated world, draft a brand-new world
/// with on-device AI or an external LLM JSON skeleton, edit every bucket (Basics, Rooms, Cast,
/// World Clock/Events/Alliances/Secrets/Guards, Plot Poles, Realism), save/share `.phonodeck`, or play immediately.
struct StoryStudioView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Identifiable {
        case basics = "Basics"
        case placesPeople = "People"
        case plot = "Plot"
        case details = "Details"
        var id: String { rawValue }
    }

    enum PlacesSubTab: String, CaseIterable, Identifiable {
        case rooms = "Rooms"
        case cast = "Characters"
        var id: String { rawValue }
    }

    enum DetailsSubTab: String, CaseIterable, Identifiable {
        case clock = "Clock & Rules"
        case facts = "Voice & Facts"
        var id: String { rawValue }
    }

    private static let feelingChips = [
        "Warm & nostalgic",
        "High-stakes teamwork",
        "Atmospheric noir",
        "Cozy & unhurried",
        "Hopeful sci-fi",
        "Human camaraderie"
    ]
    private static let vibeChips = ["Cozy", "Tense", "Mysterious", "Whimsical", "Gritty", "Romantic", "Funny", "Epic", "Wholesome"]
    private static let playChips = ["Lots of dialogue", "Exploration", "Puzzles & clues", "Forgiving", "High stakes", "Short punchy replies"]
    private static let avoidChips = ["Keep it PG-13", "No gore", "No romance", "No modern slang"]

    @State private var draft: Experience
    @State private var tab: Tab = .basics
    @State private var placesSubTab: PlacesSubTab = .rooms
    @State private var detailsSubTab: DetailsSubTab = .clock
    @State private var newFactText = ""
    @State private var statusBanner = ""
    @State private var expandedCharIDs: Set<UUID> = []
    @State private var expandedPoleIDs: Set<String> = []
    @State private var showingWizard = false
    @State private var showStyleSection = false
    @State private var quickPitch = ""
    @State private var draftCompanionMode: StoryCreatorPreferences.CompanionMode
    @State private var draftingWithAI = false
    @State private var aiDraftStatus = ""
    @State private var aiDraftError = ""
    @State private var aiDraftTask: Task<Void, Never>?
    @State private var hasSavedDraft: Bool

    /// True when editing a user-owned saved draft (updates in place on Save); false when opening a
    /// built-in curated preset or a fresh blank world.
    let isUserDraft: Bool
    /// Opens the AI Skeleton / Import Wizard immediately upon presentation when true.
    let openWizardInitially: Bool
    /// Called when the writer saves or updates a draft (optional).
    var onSave: ((Experience) -> Void)? = nil
    /// Called when the writer taps "Play World →". If nil, launches directly via `app.engine.create`.
    var onPlay: ((Experience, Bool) -> Void)? = nil

    private var isBuiltInTemplate: Bool {
        CuratedExperiences.all.contains { $0.id == draft.id }
    }

    static func inferredCompanionMode(for exp: Experience) -> StoryCreatorPreferences.CompanionMode {
        let pool = [
            exp.allies,
            exp.goal,
            exp.describe,
            exp.dossier?.directorNotes ?? "",
            (exp.dossier?.characters ?? []).map { $0.wants + " " + $0.ties }.joined(separator: " ")
        ].joined(separator: " ").lowercased()
        let cue = #"\b(steady companion|loyal companion|walks beside you|walks at your side|tour beside|sidekick|room to room for the entire tour|travels room to room|at the captain['’]s side the whole way|walks beside them the whole way)\b"#
        return pool.range(of: cue, options: .regularExpression) != nil ? .companion : .solo
    }

    init(
        experience: Experience,
        isUserDraft: Bool = false,
        openWizardInitially: Bool = false,
        onSave: ((Experience) -> Void)? = nil,
        onPlay: ((Experience, Bool) -> Void)? = nil
    ) {
        var copy = experience
        if copy.dossier == nil { copy.dossier = WorldDossier() }
        var bp = copy.blueprint ?? WorldBlueprint()
        if bp.rooms.isEmpty {
            let hydrated = PrebuiltWorlds.roomSpecs(for: copy)
            if !hydrated.isEmpty { bp.rooms = hydrated }
        }
        copy.blueprint = bp
        _draft = State(initialValue: copy)
        _draftCompanionMode = State(initialValue: Self.inferredCompanionMode(for: copy))
        _hasSavedDraft = State(initialValue: isUserDraft)
        self.isUserDraft = isUserDraft
        self.openWizardInitially = openWizardInitially
        self.onSave = onSave
        self.onPlay = onPlay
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
                .background(Theme.bg)

                if !statusBanner.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Theme.accent)
                        Text(statusBanner)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.fg)
                        Spacer()
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) { statusBanner = "" }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.dim)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Theme.accent.opacity(0.12))
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch tab {
                        case .basics:
                            basicsTab
                        case .placesPeople:
                            Picker("People & Places", selection: $placesSubTab) {
                                ForEach(PlacesSubTab.allCases) { sub in
                                    Text(sub.rawValue).tag(sub)
                                }
                            }
                            .pickerStyle(.segmented)
                            switch placesSubTab {
                            case .rooms: StoryRoomsTabView(draft: $draft)
                            case .cast: castTab
                            }
                        case .plot:
                            plotTab
                        case .details:
                            Picker("World Details", selection: $detailsSubTab) {
                                ForEach(DetailsSubTab.allCases) { sub in
                                    Text(sub.rawValue).tag(sub)
                                }
                            }
                            .pickerStyle(.segmented)
                            switch detailsSubTab {
                            case .clock: StoryWorldTabView(draft: $draft)
                            case .facts: realismTab
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Theme.bg)
            .navigationTitle(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Story Studio" : draft.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        aiDraftTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showingWizard = true
                    } label: {
                        Label("Create with AI", systemImage: "wand.and.stars")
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
                    if !(next.blueprint?.rooms.isEmpty ?? true) {
                        tab = .placesPeople
                        placesSubTab = .rooms
                    } else {
                        tab = .basics
                    }
                    withAnimation(.easeOut(duration: 0.2)) {
                        statusBanner = summary
                    }
                }
            }
            .onAppear {
                if openWizardInitially {
                    showingWizard = true
                }
            }
            .onDisappear {
                aiDraftTask?.cancel()
            }
            .safeAreaInset(edge: .bottom) { footerBar }
        }
    }

    // MARK: - Tab 1: Basics & Premise

    private var basicsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            aiQuickDraftCard

            sectionHeader("Story Identity", subtitle: "Give your world a title and choose Guided Adventure vs. Open Experience.")
            labeledField("Title", text: $draft.title, placeholder: "e.g. Midnight on the Orient Platform")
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
                    Text("Guided Adventure (Mission, Beats & Climax)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                    Text(draft.simulator ? "Open Experience — pure atmosphere and freeform conversation, no mission pushes." : "Multi-room guided plot with story beats, clues, and an ending.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
            }
            .tint(Theme.accent)
            .padding(12)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))

            storyTimeCard

            VStack(alignment: .leading, spacing: 6) {
                labeledField("Mood / Feeling", text: $draft.feeling, placeholder: "e.g. Warm & nostalgic, Hopeful sci-fi")
                chipToggleRow(Self.feelingChips, binding: $draft.feeling)
            }

            labeledField("World & Era", text: $draft.world, placeholder: "e.g. Vienna Westbahnhof, October 1928")
            labeledField("Who You Are", text: $draft.who, placeholder: "e.g. A diplomatic courier travelling under an assumed name")
            VStack(alignment: .leading, spacing: 4) {
                labeledField("Player Pronouns (default)", text: $draft.playerPronouns, placeholder: "e.g. they/them (Settings overrides if set)")
                let settingsPronouns = PrebuiltWorlds.resolvePlayerPronouns(player: PlayerDetails.saved, setup: Experience())
                if !settingsPronouns.isEmpty {
                    Text("Your Settings (\(settingsPronouns)) will override this default when you play.")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
            }
            labeledEditor("Premise & Situation", text: $draft.describe, placeholder: "2–3 sentences: what is happening as the story opens?", lines: 3...7)
            labeledEditor("Starting Room & Exits", text: $draft.place, placeholder: "Sights, sounds, atmosphere, and which doors lead where.", lines: 2...5)
            labeledField(draft.simulator ? "What You're Here to Do" : "Central Goal / Hook", text: $draft.goal, placeholder: "e.g. Recover the coded telegram before the midnight express leaves")

            // Optional Style, Boundaries & Romance (cleanly tucked away until needed)
            DisclosureGroup(isExpanded: $showStyleSection) {
                VStack(alignment: .leading, spacing: 12) {
                    labeledField("Your Strengths & Flaws", text: $draft.traits, placeholder: "e.g. Observant and calm, maybe too trusting")

                    VStack(alignment: .leading, spacing: 6) {
                        labeledField("Vibe", text: $draft.vibe, placeholder: "e.g. Cozy, mysterious, grounded")
                        chipToggleRow(Self.vibeChips, binding: $draft.vibe)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        labeledField("Play Style", text: $draft.play, placeholder: "e.g. Lots of dialogue, exploration, forgiving")
                        chipToggleRow(Self.playChips, binding: $draft.play)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        labeledField("Boundaries / Things to Avoid", text: $draft.avoid, placeholder: "e.g. Keep it PG-13, no gore, no modern slang")
                        chipToggleRow(Self.avoidChips, binding: $draft.avoid)
                    }

                    Toggle("No romance in this story", isOn: Binding(
                        get: { draft.romance.lowercased().contains("no romance") },
                        set: { off in draft.romance = off ? "No romance" : "" }
                    ))
                    .font(.caption.weight(.semibold))
                    .tint(Theme.accent)
                    if !draft.romance.lowercased().contains("no romance") {
                        labeledField("Romance Preference (optional)", text: $draft.romance, placeholder: "Leave blank to follow Settings")
                    }
                }
                .padding(.top, 8)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                    Text("Style, Boundaries & Romance (optional)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                }
            }
            .padding(12)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
        }
    }

    private var storyTimeCard: some View {
        let events = draft.blueprint?.events ?? []
        let primaryDeadline = events.first(where: { $0.isPrimaryDeadline })
        let hasTimedEvents = events.contains(where: { $0.offsetMinutes > 0 })
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Story Time", systemImage: "timer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.fg)
                Spacer()
                Text("~\(draft.minutes) min")
                    .font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.accent.opacity(0.14), in: Capsule())
                    .foregroundStyle(Theme.accent)
            }

            HStack(spacing: 6) {
                ForEach([15, 25, 40, 60], id: \.self) { mins in
                    let active = draft.minutes == mins
                    Button("\(mins)m") {
                        draft.minutes = mins
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(active ? Theme.accent : Theme.bg, in: Capsule())
                    .foregroundStyle(active ? Theme.onAccent : Theme.fg)
                    .overlay(Capsule().stroke(active ? Theme.accent : Theme.line))
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            Stepper("Target duration: \(draft.minutes) minutes", value: Binding(
                get: { draft.minutes },
                set: { draft.minutes = max(5, min(120, $0)) }
            ), in: 5...120, step: 5)
            .font(.caption.weight(.semibold))

            if hasTimedEvents {
                let currentDeadline = primaryDeadline?.offsetMinutes ?? (events.map(\.offsetMinutes).max() ?? 0)
                if currentDeadline != draft.minutes {
                    Button {
                        var bp = draft.blueprint ?? WorldBlueprint()
                        bp.scaleEventTimings(toTargetMinutes: draft.minutes)
                        draft.blueprint = bp
                        withAnimation(.easeOut(duration: 0.2)) {
                            statusBanner = "Scaled timed events & deadline to \(draft.minutes) min"
                        }
                    } label: {
                        Label("Scale deadline & timed beats (\(currentDeadline)m → \(draft.minutes)m)", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    private var aiQuickDraftCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Theme.accent)
                Text("Quick AI Draft")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.fg)
                Spacer()
                Button("Use Claude / ChatGPT") {
                    showingWizard = true
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
            }

            Picker("Companion style", selection: $draftCompanionMode) {
                ForEach(StoryCreatorPreferences.CompanionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(draftingWithAI)

            TextField("Type a 1–2 sentence story idea (setting, cast, mood)…", text: $quickPitch, axis: .vertical)
                .font(.callout)
                .lineLimit(2...4)
                .padding(10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                .disabled(draftingWithAI)

            if draftingWithAI {
                HStack(spacing: 8) {
                    HoloCore(size: 18)
                    Text(aiDraftStatus.isEmpty ? "Drafting your world on-device…" : aiDraftStatus)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                    Spacer()
                    Button("Cancel", role: .cancel) {
                        aiDraftTask?.cancel()
                        aiDraftTask = nil
                        draftingWithAI = false
                        aiDraftStatus = ""
                    }
                    .font(.caption.bold())
                    .buttonStyle(.bordered)
                }
                .padding(.top, 2)
            } else {
                Button {
                    aiDraftTask = Task { await draftLocallyWithAI() }
                } label: {
                    Label("Draft On-Device", systemImage: "sparkles")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(Theme.onAccent)
                .disabled(!app.store.hasLanguageModel)
            }

            if !app.store.hasLanguageModel {
                Text("Download a storyteller in the Models tab to draft on-device, or tap \"Use Claude / ChatGPT\" above.")
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
            }

            if !aiDraftError.isEmpty {
                Text(aiDraftError)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.accent.opacity(0.35)))
    }

    private func chipToggleRow(_ items: [String], binding: Binding<String>) -> some View {
        let current = binding.wrappedValue
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { chip in
                let isSelected = current.contains { $0.caseInsensitiveCompare(chip) == .orderedSame }
                Chip(text: chip, selected: isSelected) {
                    var next = current
                    if let idx = next.firstIndex(where: { $0.caseInsensitiveCompare(chip) == .orderedSame }) {
                        next.remove(at: idx)
                    } else {
                        next.append(chip)
                    }
                    binding.wrappedValue = next.joined(separator: ", ")
                }
            }
        }
    }

    /// Uses the on-device LLM to fill blank/partial Studio fields from whatever pitch or mood
    /// the author typed, keeping the prompt compact and explicitly showing the exact JSON schema.
    private func draftLocallyWithAI() async {
        guard !draftingWithAI, app.store.hasLanguageModel else { return }
        draftingWithAI = true
        aiDraftError = ""
        aiDraftStatus = "Drafting setting, cast & rooms…"
        defer {
            draftingWithAI = false
            aiDraftStatus = ""
            aiDraftTask = nil
        }

        let modeStr = draft.simulator ? "open-ended cozy hangout (no plot or ticking clock)" : "guided multi-room adventure with a clear mission"
        let trimmedPitch = quickPitch.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefs = StoryCreatorPreferences(
            companionMode: draftCompanionMode,
            feeling: draft.feeling,
            playMinutes: draft.minutes
        )
        let companionSeed = draftCompanionMode == .companion
            ? "Companion: Include one loyal companion who starts beside the player and travels room to room through the whole story."
            : "Companion: Solo exploration (no permanent sidekick)."
        let seedLines = [
            trimmedPitch.isEmpty ? nil : "Story Idea: \(trimmedPitch)",
            draft.title.isEmpty ? nil : "Title: \(draft.title)",
            draft.feeling.isEmpty ? nil : "Feeling to achieve: \(draft.feeling)",
            "Target play time: ~\(draft.minutes) minutes",
            companionSeed,
            draft.world.isEmpty ? nil : "World/Era: \(draft.world)",
            draft.who.isEmpty ? nil : "Player Role: \(draft.who)",
            draft.describe.isEmpty ? nil : "Premise: \(draft.describe)",
            draft.goal.isEmpty ? nil : "Goal: \(draft.goal)"
        ].compactMap { $0 }
        let seedBlock = seedLines.isEmpty
            ? "Invent an original, grounded, vividly atmospheric \(modeStr)."
            : "Build on these author notes for a \(modeStr):\n" + seedLines.joined(separator: "\n")

        let prompt = """
        You are designing a playable interactive voice story skeleton for Phonodeck.
        \(seedBlock)

        Output ONLY one valid JSON object using these exact keys:
        {
          "title": "Short evocative title",
          "feeling": "3-5 mood words",
          "world": "City/Ship, Year, Era",
          "who": "Who the player is (1 sentence)",
          "player_pronouns": "they/them, he/him, or she/her",
          "traits": "2-3 strengths and flaws",
          "describe": "2-3 sentence premise of what is happening right now",
          "place": "Starting room sensory description and connected doors",
          "goal": "Clear player goal",
          "voice_rules": "1-2 sentences on period vocabulary and speech tone",
          "start_date": "Readable date/era watch",
          "start_time": "21:15",
          "spatial_frame": "compass or shipboard",
          "deadline_minutes": \(draft.simulator ? "0" : "\(prefs.suggestedDeadlineMinutes)"),
          "deadline_event": "\(draft.simulator ? "" : "What happens if time runs out")",
          "characters": [
            {"name": "Full Name", "role": "Role", "pronouns": "he/him, she/her, or they/them", "room": "Room Name", "looks": "Brief look", "wears": "Clothes", "voice": "Voice quality", "habit": "One small habit", "wants": "Immediate goal", "backstory": "One private secret"}
          ],
          "secret": "One concrete secret held by the second character that the first does not know yet",
          "objective": "\(draft.simulator ? "" : "One-sentence mission objective")",
          "finale": "\(draft.simulator ? "" : "Vivid resolution when all leads come together")"
        }
        Provide 2 to 3 distinct characters with explicit pronouns matching their descriptions. Output JSON only:
        """

        do {
            let raw = try await app.llm.complete(
                system: nil,
                prompt: prompt,
                options: .init(maxTokens: 780, temperature: 0.65, repetitionPenalty: 1.08)
            )
            guard !Task.isCancelled else { return }
            aiDraftStatus = "Applying draft to Story Studio…"
            let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
            let obj = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
            let m = JSONExtract.plainKeys(obj)
            guard !m.isEmpty else {
                aiDraftError = "The on-device model returned an incomplete draft. Try tapping Draft On-Device again, or use Claude / ChatGPT above."
                return
            }

            func str(_ key: String) -> String {
                JSONExtract.text(m[key]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !str("title").isEmpty { draft.title = str("title") }
            if !str("feeling").isEmpty { draft.feeling = str("feeling") }
            if !str("world").isEmpty { draft.world = str("world") }
            if !str("who").isEmpty { draft.who = str("who") }
            let pPron = !str("player_pronouns").isEmpty ? str("player_pronouns") : str("playerpronouns")
            if !pPron.isEmpty { draft.playerPronouns = pPron }
            if !str("traits").isEmpty { draft.traits = str("traits") }
            if !str("describe").isEmpty { draft.describe = str("describe") }
            if !str("place").isEmpty { draft.place = str("place") }
            if !str("goal").isEmpty { draft.goal = str("goal") }

            var dossier = draft.dossier ?? WorldDossier()
            if !str("voice_rules").isEmpty { dossier.voiceAndVocabulary = str("voice_rules") }
            var newChars: [WorldDossier.CharacterSheet] = []
            for item in ((m["characters"] as? [Any]) ?? []).compactMap({ $0 as? [String: Any] }).prefix(4) {
                let cm = JSONExtract.plainKeys(item)
                let cname = JSONExtract.text(cm["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cname.isEmpty else { continue }
                newChars.append(WorldDossier.CharacterSheet(
                    name: cname,
                    role: JSONExtract.text(cm["role"]),
                    pronouns: JSONExtract.text(cm["pronouns"]),
                    room: JSONExtract.text(cm["room"]),
                    looks: JSONExtract.text(cm["looks"]),
                    wears: JSONExtract.text(cm["wears"]),
                    voice: JSONExtract.text(cm["voice"]),
                    habit: JSONExtract.text(cm["habit"]),
                    wants: JSONExtract.text(cm["wants"]),
                    backstory: JSONExtract.text(cm["backstory"])
                ))
            }
            if !newChars.isEmpty {
                dossier.characters = newChars
                draft.allies = newChars.map { "\($0.name) (\($0.role)\($0.room.isEmpty ? "" : " in \($0.room)"))" }.joined(separator: "; ")
            }
            draft.dossier = dossier

            var bp = draft.blueprint ?? WorldBlueprint()
            let startMin = WorldClockConfig.parseClockString(str("start_time")) ?? (20 * 60)
            let frame: SpatialFrame = str("spatial_frame").lowercased().contains("ship") ? .shipboard : .compass
            bp.clock = WorldClockConfig(
                startDate: str("start_date").isEmpty ? draft.world : str("start_date"),
                startMinute: startMin,
                spatialFrame: frame
            )
            let deadMins: Int = {
                if let n = m["deadline_minutes"] as? Int { return n }
                if let d = m["deadline_minutes"] as? Double { return Int(d.rounded()) }
                return Int(str("deadline_minutes").prefix(while: \.isNumber)) ?? 0
            }()
            if !draft.simulator, deadMins > 0, !str("deadline_event").isEmpty {
                bp.events = [
                    ScheduledEvent(
                        id: "evt_deadline",
                        title: str("deadline_event"),
                        offsetMinutes: min(240, deadMins),
                        whatHappens: str("deadline_event"),
                        cancelIfFlag: "mission_resolved",
                        isPrimaryDeadline: true
                    )
                ]
            }
            if newChars.count >= 2 {
                bp.relationships = [
                    RelationshipEdge(from: newChars[0].name, to: newChars[1].name, stance: .warm, trust: 1,
                                     note: "Works alongside \(Cards.first(newChars[1].name))")
                ]
            }
            if !str("secret").isEmpty {
                let holder = newChars.dropFirst().first?.name ?? newChars.first?.name ?? ""
                bp.knowledge = [KnowledgeFact(fact: str("secret"), knownBy: holder.isEmpty ? [] : [holder], secret: true)]
            }
            // Synthesize connected starter RoomSpecs so even on-device drafts launch instantly (~3s)
            // and can be tweaked visually on the 2D floorplan in the Rooms tab!
            if bp.rooms.isEmpty {
                var roomNames: [String] = []
                for ch in newChars {
                    let rn = ch.room.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rn.isEmpty, !roomNames.contains(where: { $0.caseInsensitiveCompare(rn) == .orderedSame }) {
                        roomNames.append(rn)
                    }
                }
                if roomNames.isEmpty { roomNames = ["Main Room"] }
                var specs: [RoomSpec] = []
                for (rIdx, rName) in roomNames.enumerated() {
                    let isStart = rIdx == 0
                    var doors: [RoomSpec.DoorSpec] = []
                    if isStart {
                        let walls: [Wall] = [.north, .east, .west]
                        for (j, other) in roomNames.dropFirst().enumerated() {
                            doors.append(RoomSpec.DoorSpec(wall: walls[j % walls.count], leadsTo: other))
                        }
                    } else {
                        doors.append(RoomSpec.DoorSpec(wall: .south, leadsTo: roomNames[0]))
                    }
                    let localPeople = newChars
                        .filter { $0.room.caseInsensitiveCompare(rName) == .orderedSame || (isStart && $0.room.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                        .enumerated()
                        .map { pIdx, ch in
                            RoomSpec.PersonPlacement(
                                name: ch.name,
                                zone: pIdx == 0 ? "at the main table" : "near the window",
                                facing: isStart ? "you" : "the door",
                                doing: ch.wants
                            )
                        }
                    specs.append(RoomSpec(
                        name: rName,
                        type: "room",
                        width: 8,
                        depth: 6,
                        description: isStart ? draft.place : rName,
                        inside: isStart ? draft.place : "",
                        doors: doors,
                        windows: [RoomSpec.WindowSpec(wall: .east, view: "")],
                        objects: [
                            RoomSpec.ObjectSpec(name: "main table", icon: "table", zone: "the centre"),
                            RoomSpec.ObjectSpec(name: "wooden chair", icon: "chair", zone: "beside the main table"),
                            RoomSpec.ObjectSpec(name: "corner lamp", icon: "lamp", zone: "a far corner")
                        ],
                        isStartingRoom: isStart,
                        playerZone: "the corner by the door",
                        playerFacing: localPeople.first?.name ?? "",
                        people: localPeople
                    ))
                }
                bp.rooms = specs
            }
            draft.blueprint = bp

            if !draft.simulator {
                let objText = str("objective").isEmpty ? draft.goal : str("objective")
                let clues = newChars.prefix(3).enumerated().map { idx, ch in
                    CaseClue(
                        id: "pole_\(idx + 1)",
                        title: "\(ch.room.isEmpty ? "Scene \(idx + 1)" : ch.room): \(Cards.first(ch.name))",
                        hook: ch.wants.isEmpty ? "Speak with \(ch.name) to see what is going wrong here." : ch.wants,
                        detail: ch.backstory.isEmpty ? "\(ch.name) reveals a crucial piece of the puzzle." : ch.backstory,
                        sourceKind: .person,
                        sourceName: ch.name,
                        room: ch.room,
                        gateKind: .collaborate,
                        trigger: "Ask \(Cards.first(ch.name)) about the situation or inspect what they're working on",
                        pull: idx + 1 < newChars.count ? "Head next to \(newChars[idx + 1].room.isEmpty ? newChars[idx + 1].name : newChars[idx + 1].room)." : "All key pieces are in place—make the final call.",
                        nextPoles: idx + 1 < newChars.count ? ["pole_\(idx + 2)"] : []
                    )
                }
                if !clues.isEmpty {
                    draft.caseBoard = CaseBoard(
                        objective: objText,
                        clues: clues,
                        readyThreshold: clues.count,
                        finalePrompt: str("finale").isEmpty ? "Bring all the leads together for a clear, earned resolution." : str("finale"),
                        signpost: clues.map { "\($0.sourceName)\($0.room.isEmpty ? "" : " (\($0.room))")" }.joined(separator: " → ")
                    )
                }
            }

            withAnimation(.easeOut(duration: 0.2)) {
                statusBanner = "Drafted \"\(draft.title)\": \(bp.rooms.count) rooms · \(newChars.count) cast · \(bp.events.count) events — tap any tab to hone!"
            }
        } catch {
            aiDraftError = "Couldn't draft on-device: \(error.localizedDescription)"
        }
    }

    // MARK: - Tab 2: Realism Dossier

    private var realismTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Era Voice & World Facts", subtitle: "Give the storyteller authentic period speech, tone notes, and concrete world facts so characters sound grounded in this setting.")

            labeledEditor(
                "Period Voice & Vocabulary (injected every turn)",
                text: dossierBinding.voiceAndVocabulary,
                placeholder: "e.g. Authentic 1916 County Durham British speech ('marra', 'stand-to', 'duckboards', 'Fullerphone'). Never modern US radio slang.",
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
                Text("Loaded into ground truth and Inquiry—characters draw on these whenever asked about the era, gear, or situation.")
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
                    let canAddFact = !newFactText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                            .padding(10)
                            .background(canAddFact ? Theme.accent : Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(canAddFact ? Theme.accent : Theme.line))
                            .foregroundStyle(canAddFact ? Theme.onAccent : Theme.dim)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canAddFact)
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
                Text("No individual character sheets yet. Tap Add Character or use AI Quick-Draft in Basics.")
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
        let omniBinding = Binding<Bool>(
            get: {
                let list = draft.dossier?.characters ?? []
                return list.indices.contains(idx) ? list[idx].isOmnipresent : false
            },
            set: { val in
                var d = draft.dossier ?? WorldDossier()
                if d.characters.indices.contains(idx) {
                    d.characters[idx].omnipresent = val
                    if val && d.characters[idx].room.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        d.characters[idx].room = "Every room"
                    }
                    draft.dossier = d
                }
            }
        )
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            labeledField("Name", text: bind(\.name), placeholder: "e.g. Corporal Alfie Briggs")
            labeledField("Role", text: bind(\.role), placeholder: "e.g. Section Corporal at Periscope Post")
            labeledField("Pronouns", text: bind(\.pronouns), placeholder: "he/him, she/her, or they/them")
            Toggle("Voice available in every room (e.g. Ship's Computer)", isOn: omniBinding)
                .font(.caption.weight(.semibold))
                .tint(Theme.accent)
            if !omniBinding.wrappedValue {
                labeledField("Starting Room", text: bind(\.room), placeholder: "e.g. Snag Trench Fire-Bay")
                labeledField("Looks", text: bind(\.looks), placeholder: "Age, build, expression, distinctive details")
                labeledField("Uniform / Wears", text: bind(\.wears), placeholder: "Exact kit, uniform, insignia, gear")
            }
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

    // MARK: - Tab 3: Plot & Story Beats

    private var plotTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Story Beats & Climax", subtitle: "Shape each room's opening hook, unlock trigger, hidden breakthrough, and next-step lead—then playtest to hone the feel.")

            if draft.caseBoard == nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text(
                        draft.simulator
                            ? "Open Experience mode is on — freeform play with no scripted plot. Switch to Guided Adventure to add story beats."
                            : "Guided Adventure is on — add your first story beat below (or switch to Open Experience in Basics)."
                    )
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
                        Label(draft.simulator ? "Switch to Guided & Add Story Beat" : "Add First Story Beat", systemImage: "flag.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.onAccent)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            } else if let board = draft.caseBoard {
                labeledEditor("Mission Objective", text: boardBinding(\.objective), placeholder: "High-level mission objective", lines: 2...4)
                labeledField("Signpost (where to start)", text: boardBinding(\.signpost), placeholder: "e.g. Start with Captain Halstead, then north to Fire-Bay, then east to Sap")
                labeledEditor("Finale Prompt (climax resolution)", text: boardBinding(\.finalePrompt), placeholder: "How the mission resolves once all leads come together", lines: 2...6)

                Caps(text: "Story Beats (\(board.clues.count))", color: Theme.accent).padding(.top, 4)

                ForEach(board.clues) { clue in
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
                        title: "Story Beat \(n)",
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
                    Label("Add Story Beat", systemImage: "plus.circle")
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
            labeledField("Character or Object", text: bind(\.sourceName), placeholder: "Character or item that delivers this beat")
            labeledEditor("Opening Hook (visible on arrival)", text: bind(\.hook), placeholder: "What the player sees/hears before solving the beat", lines: 2...5)
            labeledField("Unlock Trigger", text: bind(\.trigger), placeholder: "What the player asks or does to unlock it")
            labeledEditor("Breakthrough (revealed on unlock)", text: bind(\.detail), placeholder: "Exact concrete discovery spoken aloud", lines: 2...6)
            labeledEditor("Next-Step Lead", text: bind(\.pull), placeholder: "Where the character points the player next", lines: 2...4)

            HStack {
                Spacer()
                Button(role: .destructive) {
                    guard var b = draft.caseBoard, b.clues.indices.contains(idx) else { return }
                    let removed = b.clues.remove(at: idx)
                    b.readyThreshold = max(1, b.clues.count)
                    draft.caseBoard = b
                    expandedPoleIDs.remove(removed.id)
                } label: {
                    Label("Remove Beat", systemImage: "trash")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Footer & Helpers

    private var playBlockerReason: String? {
        if !app.store.hasLanguageModel {
            return "Download a storyteller in the Models tab to play."
        }
        let hasBasics = !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !draft.describe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !draft.world.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !hasBasics {
            return "Add a title or short premise in Basics to play."
        }
        return nil
    }

    private var canPlay: Bool { playBlockerReason == nil }

    private var saveButtonLabel: String {
        if hasSavedDraft { return "Save" }
        if isBuiltInTemplate { return "Save Copy" }
        return "Save Draft"
    }

    private var footerBar: some View {
        VStack(spacing: 6) {
            if let reason = playBlockerReason {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(spacing: 10) {
                Button {
                    saveDraftCopy()
                } label: {
                    Label(saveButtonLabel, systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    if let reason = playBlockerReason {
                        withAnimation(.easeOut(duration: 0.2)) {
                            statusBanner = reason
                            if app.store.hasLanguageModel { tab = .basics }
                        }
                    } else {
                        playCurrentDraft()
                    }
                } label: {
                    Text("Play World →")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(canPlay ? Theme.accent : Theme.panel, in: Capsule())
                        .overlay(Capsule().stroke(canPlay ? Theme.accent : Theme.line))
                        .foregroundStyle(canPlay ? Theme.onAccent : Theme.dim)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.bg.opacity(0.96))
        .overlay(alignment: .top) { Divider() }
    }

    private func playCurrentDraft() {
        var finalExp = cleanedForUse()
        if finalExp.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finalExp.title = finalExp.world.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "My Adventure"
            if finalExp.title.isEmpty { finalExp.title = "My Adventure" }
        }
        let usePrebuilt = PrebuiltWorlds.hasPrebuilt(finalExp)
        if let onPlay {
            onPlay(finalExp, usePrebuilt)
            dismiss()
        } else {
            app.engine.create(finalExp, player: PlayerDetails.saved, usePrebuilt: usePrebuilt)
            dismiss()
        }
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
        e.format = 4
        return e
    }

    private func saveDraftCopy() {
        var copy = cleanedForUse()
        if !hasSavedDraft {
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
        hasSavedDraft = true
        if draft.dossier == nil { draft.dossier = WorldDossier() }
        if draft.blueprint == nil { draft.blueprint = WorldBlueprint() }
        onSave?(saved)
        withAnimation(.easeOut(duration: 0.2)) {
            statusBanner = "Saved \"\(saved.title)\""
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
