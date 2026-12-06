import SwiftUI

/// One question of the set-up wizard (the web app's Experience Curator).
struct CuratorQuestion: Equatable {
    enum Kind { case chips, me, pick, mode, romance }
    var id: String
    var kind: Kind = .chips
    var q: String
    var h: String
    var c: [String] = []
    /// Options for short stories (15 minutes or less): grounded, on Earth.
    var cs: [String]? = nil
    var single = false
    var ph = "Type your own answer, or tap the options"
}

enum CuratorQuestions {
    static let me = CuratorQuestion(id: "me", kind: .me, q: "About you in the game", h: "These can be made up: play as anyone you like. Your name, age and gender shape the whole story. They're saved in Settings for next time.")
    static let pick = CuratorQuestion(id: "pick", kind: .pick, q: "Choose an experience", h: "Pick a Guided Adventure (multi-room mission with clues, story nudges, and an ending), an Open Experience (no plot or pushes — just linger and talk), or build your own world.")
    static let feeling = CuratorQuestion(id: "feeling", q: "What feeling do you want to come away with?", h: "The Phonodeck is a mirror: it gives back what you bring to it. Delivering this feeling is the Game Master's main goal, and the whole story bends toward it. The more specific, the better. Stuck? Tap More ideas.", ph: "e.g. the cosy feeling of a snow day with nowhere to be")
    static let mode = CuratorQuestion(id: "mode", kind: .mode, q: "How do you want to play?", h: "A curated story has a hidden plot with a beginning, middle and end, which bends (or waits) when you're happy elsewhere. The experience simulator has no plot at all: just a richly painted world, your own goal and the feeling.",
                                      c: ["Curated story (a plot that bends to you)", "Experience simulator (no plot, just the world and the feeling)"], single: true)
    static let goal = CuratorQuestion(id: "goal", q: "What do you want to do there?", h: "Your goal for this experience. The Game Master helps you do it, with no plot getting in the way. You can change your mind once you're there.",
                                      c: ["Explore every corner", "Spend time with someone special", "Learn a craft from a local", "Eat my way through the place", "Do absolutely nothing", "Throw a party"], ph: "e.g. Spend an evening swapping stories with the locals")
    static let world = CuratorQuestion(id: "world", q: "What kind of world do you want to step into?", h: "Pick an era or a world you find fascinating. The more specific the time and place, the richer the story.",
                                       c: ["The American Civil War, 1863", "France during World War II", "Los Angeles in the 1920s", "Miami in 1985", "Victorian London in the 1880s", "The Caribbean in the age of pirates, 1715", "Tokyo in 2077"],
                                       ph: "Or name your own, e.g. Ancient Rome in 44 BC")
    static let vibe = CuratorQuestion(id: "vibe", q: "What vibe should it have?", h: "Pick a mood; more than one is fine.",
                                      c: ["Gritty", "Whimsical", "Epic", "Cozy", "Tense", "Funny", "Melancholic", "Romantic", "Mysterious", "Wholesome"])
    static let who = CuratorQuestion(id: "who", q: "Who are you in this story?", h: "Name, role, background. A sentence is enough.",
                                     c: ["A weary detective", "A rookie adventurer", "A smuggler", "A scholar", "A soldier turned outcast", "A stranger with amnesia"],
                                     cs: ["A small-town reporter", "A retired detective", "A ship's cook", "A wedding photographer", "A taxi driver", "A schoolteacher"])
    static let traits = CuratorQuestion(id: "traits", q: "What are your character's strengths and flaws?", h: "These will matter in the story.",
                                        c: ["Clever but reckless", "Strong but stubborn", "Charming but dishonest", "Brave but haunted", "Lucky but broke"])
    static let place = CuratorQuestion(id: "where", q: "Where and when does it begin?", h: "Place, era, weather, atmosphere.",
                                       c: ["A rainy harbour town", "A remote space station", "A royal capital on a festival night", "A desert outpost", "A train in motion", "A city that never sleeps"],
                                       cs: ["A small coastal town", "A busy train station", "A family wedding", "A hotel during a storm", "A coffee farm in the hills", "A city at night"])
    static let hook = CuratorQuestion(id: "hook", q: "What is pulling you into the story?", h: "The hook or central goal.",
                                      c: ["Find someone missing", "Solve a crime", "Survive and escape", "Recover a lost treasure", "Uncover a conspiracy", "Protect someone", "Settle a score", "Build something new"])
    static let allies = CuratorQuestion(id: "allies", q: "Who is by your side?", h: "Allies, companions, or none.",
                                        c: ["Lone wolf", "A loyal sidekick", "A rival turned ally", "A small crew", "A mysterious mentor", "A talking animal"])
    static let threat = CuratorQuestion(id: "threat", q: "What stands in your way?", h: "The main threat or antagonist.",
                                        c: ["A shadowy organisation", "A single cunning villain", "Nature itself", "A ticking clock", "My own past", "Something supernatural", "Betrayal from within"],
                                        cs: ["A clever con artist", "A storm", "A rival", "A ticking clock", "A family secret", "A misunderstanding"])
    static let play = CuratorQuestion(id: "play", q: "How do you like to play?", h: "Style of play and difficulty.",
                                      c: ["Lots of dialogue", "Action heavy", "Exploration", "Puzzles and clues", "Forgiving", "Dangerous, with real consequences", "Short punchy replies", "Rich, detailed prose"])
    static let avoid = CuratorQuestion(id: "avoid", q: "Anything to avoid, or anything else to know?", h: "Content boundaries, favourite books or films to echo, special requests.",
                                       c: ["Keep it PG-13", "No gore", "No romance", "In the style of a classic novel", "Nothing off limits within reason"])
    static let romance = CuratorQuestion(id: "romance", kind: .romance, q: "Any romance in this story?", h: "Something you said suggests romance. Tell the story who you are and who you're drawn to. It stays in the background unless you take it further.")

    static let story = [world, vibe, who, traits, place, hook, allies, threat, play, avoid]
    static let simulator = [world, place, goal, who, allies, avoid]
}

/// The set-up wizard: pick a curated experience (ready-built or freshly generated from prompt) or
/// build a world yourself, one question at a time, with option chips and on-device suggestions.
struct CuratorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// An experience to start from (a shared file that was opened).
    var start: Experience?

    @State private var i = 0
    @State private var answers: [String: String] = [:]
    @State private var preset: Experience?
    @State private var renderFresh = false
    @State private var describe = ""
    @State private var buildOwn = false
    @State private var extra: [String: [String]] = [:]
    @State private var rounds: [String: Int] = [:]
    @State private var thinking = false
    @State private var message = ""
    @State private var idle: Task<Void, Never>?
    @State private var feelingChips = Array(Prompts.feelingIdeas.shuffled().prefix(6))

    // About you
    @State private var first = ""
    @State private var last = ""
    @State private var gender = ""
    // Romance
    @State private var romGender = ""
    @State private var romInterest = ""
    @State private var romNone = false

    @State private var naming = false
    @State private var name = ""
    @State private var showBlueprintSheet = false
    @State private var showStudioSheet = false
    @State private var studioExperience: Experience? = nil
    @State private var studioIsUserDraft = false

    /// Phonodeck is for adults only, so there is no age question and no children's mode.
    private var ageNow: Int { 0 }
    private var simulator: Bool { (answers["mode"] ?? "").localizedCaseInsensitiveContains("simulator") }
    private var hasPrebuilt: Bool { preset.map { PrebuiltWorlds.hasPrebuilt($0) } ?? false }
    private var usePrebuilt: Bool { hasPrebuilt && !renderFresh }

    private var questions: [CuratorQuestion] {
        var qs = [CuratorQuestions.pick]
        if buildOwn {
            qs += [CuratorQuestions.feeling, CuratorQuestions.mode]
            qs += simulator ? CuratorQuestions.simulator : CuratorQuestions.story
            if romanceHinted { qs.append(CuratorQuestions.romance) }
        }
        return qs
    }

    private var q: CuratorQuestion { questions[min(i, questions.count - 1)] }
    private var isLast: Bool { i >= questions.count - 1 }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Caps(text: "Experience curator", color: Theme.dim)
                        if buildOwn {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.panel)
                                    Capsule().fill(Theme.accent).frame(width: g.size.width * Double(i) / Double(max(1, questions.count - 1)))
                                }
                            }
                            .frame(height: 6)
                            .animation(.easeOut(duration: 0.25), value: i)
                            Text("Question \(i) of \(questions.count - 1)")
                                .font(.footnote).foregroundStyle(Theme.dim)
                        }
                        Text(q.q).font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.fg)
                        Text(hint).font(.subheadline).foregroundStyle(Theme.dim)
                        content
                        if !message.isEmpty { Text(message).font(.callout).foregroundStyle(Theme.fg) }
                    }
                    .padding(20)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: preset?.id) { _, id in
                    guard id != nil else { return }
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("presetOptions", anchor: .top)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom) { navBar }
            .toolbar(.hidden, for: .navigationBar)
            // While the name is being asked for, the page behind goes dark and soft, so its own
            // action button can't be mistaken for the one in the dialog.
            .blur(radius: naming ? 6 : 0)
            .overlay { if naming { Color.black.opacity(0.72).ignoresSafeArea().transition(.opacity) } }
            .allowsHitTesting(!naming)
            .animation(.easeOut(duration: 0.2), value: naming)
        }
        .onAppear(perform: setUp)
        .onChange(of: i) { _, _ in message = ""; armIdle() }
        .alert("Name this experience", isPresented: $naming) {
            TextField("Name", text: $name)
            Button(usePrebuilt && q.kind == .pick ? "Enter world" : "Build my world") { build() }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showBlueprintSheet) {
            if let p = preset, let board = p.caseBoard {
                NavigationStack {
                    ScrollView {
                        PoleMapView(
                            board: board,
                            shareURL: app.library.exportFile(p),
                            defaultAuthorMode: false
                        )
                        .padding(16)
                    }
                    .background(Theme.bg)
                    .navigationTitle(p.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showBlueprintSheet = false }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showStudioSheet) {
            if let exp = studioExperience {
                StoryStudioView(experience: exp, isUserDraft: studioIsUserDraft) { updated in
                    preset = updated
                    describe = updated.describe
                    renderFresh = !PrebuiltWorlds.hasPrebuilt(updated)
                    buildOwn = false
                    i = 0
                }
            }
        }
    }

    private var hint: String {
        if q.kind == .pick, let p = preset {
            let kind = p.simulator ? "Open Experience (no plot or pushes)" : "Guided Adventure (mission, clues & ending)"
            if hasPrebuilt {
                return "\(p.title) · \(kind). Pick a ready-built start for an instant launch, or render everything fresh from the prompt."
            }
            return "\(p.title) · \(kind). Edit the description if you like, then tap Build my world."
        }
        return q.h
    }

    // MARK: The step's content

    @ViewBuilder
    private var content: some View {
        switch q.kind {
        case .me: aboutYou
        case .pick: picker
        case .mode: modes
        case .romance: romanceStep
        case .chips: chipsStep
        }
    }

    private var chipsStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(q.ph, text: binding(q.id), axis: .vertical)
                .lineLimit(2...6)
                .padding(12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                .onChange(of: answers[q.id] ?? "") { _, _ in armIdle() }
            FlowLayout(spacing: 8) {
                ForEach(chips(q), id: \.self) { c in
                    Chip(text: c, selected: parts(q.id).contains(c), suggested: (extra[q.id] ?? []).contains(c)) { toggle(c) }
                }
            }
            HStack(spacing: 10) {
                Button {
                    Task { await suggest(asked: true) }
                } label: {
                    Label(q.id == "feeling" ? "Make some suggestions" : "More ideas", systemImage: "sparkles")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)
                .disabled(thinking)
                if thinking {
                    HoloCore(size: 22)
                    Text("Thinking of more options…").font(.footnote).foregroundStyle(Theme.dim)
                }
            }
        }
    }

    private var aboutYou: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("First name", $first)
            field("Last name (so characters can say \"Captain Chiu\")", $last)
            field("Gender, in your own words", $gender)
        }
    }

    private var romanceStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("You are… (e.g. a man)", $romGender)
            field("Interested in… (e.g. women)", $romInterest)
            Toggle("No romance this time", isOn: $romNone).tint(Theme.accent)
        }
    }

    private func field(_ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .padding(12)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    private var modes: some View {
        VStack(spacing: 12) {
            ForEach(Array(q.c.enumerated()), id: \.offset) { n, c in
                let parts = c.components(separatedBy: " (")
                let selected = (answers["mode"] ?? "") == c
                BigCard(primary: selected, glow: true) {
                    answers["mode"] = c
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(parts[0]).font(n == 0 ? .title3.bold() : .headline)
                        if parts.count > 1 {
                            Text(String(parts[1].dropLast())).font(.subheadline).opacity(0.8)
                        }
                    }
                    .padding(.vertical, n == 0 ? 4 : 0)
                }
            }
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 12) {
            BigCard(primary: buildOwn && preset == nil, glow: true) {
                preset = nil
                renderFresh = false
                buildOwn = true
                advance()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("✦ Build the world myself").font(.title3.bold())
                    Text("Start from a blank slate: the feeling you want, how you want to play, then a few questions with suggestions tailored to you.")
                        .font(.subheadline).opacity(0.8)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "map.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                    Caps(text: "Guided adventures · Mission & story pushes", color: Theme.accent)
                }
                Text("Multi-room stories with a clear goal, clues to uncover, gentle story nudges, and an ending.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
            }
            .padding(.top, 10)
            presetGrid(CuratedExperiences.guidedAdventures)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.dim)
                    Caps(text: "Open experiences · No plot, just be there", color: Theme.dim)
                }
                Text("No mission, checklist, or story pushes — just step into a rich scene, linger, and talk freely.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
            }
            .padding(.top, 12)
            presetGrid(CuratedExperiences.openExperiences)

            if !app.library.imported.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "pencil.and.outline")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                        Caps(text: "Your stories & shared (.phonodeck)", color: Theme.accent)
                    }
                    Text("Saved drafts and imported `.phonodeck` stories—tap any card to play, re-edit in Story Studio, or share.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
                .padding(.top, 12)
                presetGrid(app.library.imported)
            }
            if let p = preset {
                let isSavedDraft = app.library.imported.contains { $0.id == p.id }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: p.simulator ? "sparkles" : "map.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p.simulator ? Theme.dim : Theme.accent)
                        Text(p.simulator
                             ? "Open Experience — no plot or mission pushes; purely freeform conversation and atmosphere."
                             : "Guided Adventure — includes Mission Notes, multi-room leads, story nudges, and a climax.")
                            .font(.caption)
                            .foregroundStyle(Theme.fg)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background((p.simulator ? Theme.panel : Theme.accent.opacity(0.10)), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.simulator ? Theme.line : Theme.accent.opacity(0.35)))
                    .padding(.top, 6)

                    if PrebuiltWorlds.hasPrebuilt(p) {
                        Caps(text: "How to start \(p.title)", color: Theme.dim).padding(.top, 4)
                        setupModeCard(
                            selected: !renderFresh,
                            icon: "bolt.fill",
                            title: PrebuiltWorlds.hasGuidedMission(p) ? "Ready-built rooms & mission" : "Ready-built room & cast",
                            badge: "Fast · ~3s",
                            subtitle: PrebuiltWorlds.hasGuidedMission(p)
                                ? "All connected rooms, cast, dossier details, and Mission Notes are ready — step straight into the opening scene."
                                : "The room layout, props, and character backstories are already settled — step straight into the opening scene.",
                            footnote: PrebuiltWorlds.summary(for: p)
                        ) {
                            withAnimation(.easeOut(duration: 0.18)) { renderFresh = false }
                        }
                        setupModeCard(
                            selected: renderFresh,
                            icon: "sparkles",
                            title: "Render fresh from prompt",
                            badge: "Slower · more surprising",
                            subtitle: "The on-device model invents a brand-new room layout, backstories, and fresh details from the prompt and dossier.",
                            footnote: nil
                        ) {
                            withAnimation(.easeOut(duration: 0.18)) { renderFresh = true }
                        }
                    }

                    if !PrebuiltWorlds.hasPrebuilt(p) || renderFresh {
                        Text("Prompt (edit if you like)").font(.footnote).foregroundStyle(Theme.dim).padding(.top, 4)
                        TextField("Describe it", text: $describe, axis: .vertical)
                            .lineLimit(3...10)
                            .padding(12)
                            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                    } else {
                        Text(p.describe)
                            .font(.subheadline)
                            .foregroundStyle(Theme.dim)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line.opacity(0.7)))
                    }

                    Button {
                        studioExperience = p
                        studioIsUserDraft = isSavedDraft
                        showStudioSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "paintbrush.pointed.fill")
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Paint Realism & Edit in Story Studio")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.fg)
                                let dossierNote: String = {
                                    let facts = p.dossier?.realismFacts.count ?? 0
                                    let chars = p.dossier?.characters.count ?? 0
                                    let poles = p.caseBoard?.clues.count ?? 0
                                    if facts + chars + poles == 0 {
                                        return "Edit premise, period details, character dossiers, plot, or Save/Share .phonodeck"
                                    }
                                    return "\(facts) realism facts · \(chars) cast sheets · \(poles) plot points · Save Copy or Share"
                                }()
                                Text(dossierNote)
                                    .font(.caption2)
                                    .foregroundStyle(Theme.dim)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(Theme.dim)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent.opacity(0.45)))
                    }
                    .buttonStyle(.plain)

                    if let board = p.caseBoard {
                        Button {
                            showBlueprintSheet = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "list.number")
                                    .foregroundStyle(Theme.accent)
                                Text("View Story Blueprint (\(board.clues.count + 1) plot points)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.fg)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.dim)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent.opacity(0.35)))
                        }
                        .buttonStyle(.plain)
                    }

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
                .id("presetOptions")
            }
        }
    }

    private func setupModeCard(
        selected: Bool,
        icon: String,
        title: String,
        badge: String,
        subtitle: String,
        footnote: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(selected ? Theme.onAccent.opacity(0.18) : Theme.accent.opacity(0.14), in: Capsule())
                        .foregroundStyle(selected ? Theme.onAccent : Theme.accent)
                }
                Text(subtitle)
                    .font(.caption)
                    .opacity(selected ? 0.9 : 0.78)
                    .fixedSize(horizontal: false, vertical: true)
                if let footnote, !footnote.isEmpty {
                    Text(footnote)
                        .font(.caption2)
                        .opacity(selected ? 0.78 : 0.62)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .foregroundStyle(selected ? Theme.onAccent : Theme.fg)
            .background(selected ? Theme.accent : Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.accent : Theme.line, lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }

    private func presetGrid(_ list: [Experience]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 8)], spacing: 8) {
            ForEach(list) { p in
                let sel = preset?.id == p.id
                let isGuided = !p.simulator
                Button {
                    if sel {
                        preset = nil
                        renderFresh = false
                    } else {
                        preset = p
                        describe = p.describe
                        renderFresh = !PrebuiltWorlds.hasPrebuilt(p)
                        buildOwn = false
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Label(isGuided ? "Guided Adventure" : "Open Experience",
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
                            Text(isGuided
                                 ? (PrebuiltWorlds.hasGuidedMission(p)
                                    ? "3 rooms · Mission"
                                    : (p.caseBoard.map { "\($0.clues.count) poles · Mission" } ?? "Plot & pushes"))
                                 : "Freeform · No plot")
                                .font(.caption2)
                                .opacity(sel ? 0.85 : 0.65)
                                .lineLimit(1)
                        }
                        Text(p.title).font(.subheadline.weight(.semibold))
                        Text(p.feeling).font(.caption).opacity(0.78)
                        if PrebuiltWorlds.hasPrebuilt(p) || !p.author.isEmpty {
                            Text("\(PrebuiltWorlds.hasPrebuilt(p) ? "Ready-built or fresh" : "")\(PrebuiltWorlds.hasPrebuilt(p) && !p.author.isEmpty ? " · " : "")\(p.author.isEmpty ? "" : "by \(p.author)")")
                                .font(.caption2).opacity(0.6)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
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

    // MARK: Navigation

    private var navBar: some View {
        HStack(spacing: 10) {
            Button("Back") { if i > 0 { i -= 1 } }
                .disabled(i == 0)
            if buildOwn && i >= 1 {
                Button {
                    idle?.cancel()
                    studioExperience = draftFromWizard()
                    studioIsUserDraft = false
                    showStudioSheet = true
                } label: {
                    Label("Story Studio", systemImage: "paintbrush.pointed")
                        .font(.subheadline.weight(.medium))
                }
                .tint(Theme.accent)
            }
            Spacer()
            Button("Cancel", role: .cancel) { idle?.cancel(); dismiss() }
            if !(q.kind == .pick && preset == nil) {
                Button {
                    next()
                } label: {
                    Text(nextLabel).bold().padding(.horizontal, 10).padding(.vertical, 4)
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

    private func draftFromWizard() -> Experience {
        var e = Experience()
        e.id = UUID()
        let w = (answers["world"] ?? "").components(separatedBy: ",").first ?? ""
        let baseTitle = w.trimmingCharacters(in: .whitespaces).isEmpty ? value("feeling") : w.trimmingCharacters(in: .whitespaces)
        e.title = baseTitle.isEmpty ? "My Story Draft" : String(baseTitle.prefix(40))
        e.feeling = value("feeling")
        e.simulator = simulator
        e.world = value("world")
        e.vibe = value("vibe")
        e.who = value("who")
        e.traits = value("traits")
        e.place = value("where")
        e.goal = value("goal")
        e.hook = value("hook")
        e.allies = value("allies")
        e.threat = value("threat")
        e.play = value("play")
        e.avoid = value("avoid")
        e.describe = [e.world, e.place, e.hook].filter { !$0.isEmpty }.joined(separator: ". ")
        e.dossier = WorldDossier(
            voiceAndVocabulary: "",
            realismFacts: [],
            characters: [],
            directorNotes: ""
        )
        return e
    }

    private var nextLabel: String {
        if q.kind == .pick { return usePrebuilt ? "Enter this world →" : "Build my world →" }
        return isLast ? "Create my experience" : "Next"
    }

    private func next() {
        if q.kind == .pick, preset != nil { askName(); return }
        if isLast { askName(); return }
        advance()
    }

    private func advance() {
        idle?.cancel()
        if i < questions.count - 1 { i += 1 } else { askName() }
    }

    private func askName() {
        idle?.cancel()
        if let p = preset { name = p.title }
        else {
            let w = (answers["world"] ?? "").components(separatedBy: ",").first ?? ""
            let base = w.trimmingCharacters(in: .whitespaces).isEmpty ? (answers["feeling"] ?? "") : w
            name = base.isEmpty ? "My adventure" : String(base.prefix(32)).trimmingCharacters(in: .whitespaces)
        }
        naming = true
    }

    // MARK: Building the experience

    private func build() {
        let full = [first, last].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        // Remember the details for next time (never overwriting what Settings already has).
        let d = UserDefaults.standard
        if (d.string(forKey: "playerGender") ?? "").isEmpty, !gender.isEmpty { d.set(gender, forKey: "playerGender") }
        if !romNone, !romInterest.isEmpty, (d.string(forKey: "playerInterest") ?? "").isEmpty { d.set(romInterest, forKey: "playerInterest") }

        let launchPrebuilt = preset != nil && usePrebuilt
        var e = preset ?? Experience()
        if preset == nil {
            e.id = UUID()
            e.feeling = value("feeling")
            e.simulator = simulator
            e.world = value("world"); e.vibe = value("vibe"); e.who = value("who"); e.traits = value("traits")
            e.place = value("where"); e.goal = value("goal"); e.hook = value("hook"); e.allies = value("allies")
            e.threat = value("threat"); e.play = value("play"); e.avoid = value("avoid")
        } else if !launchPrebuilt {
            e.describe = describe
        }
        e.title = name.trimmingCharacters(in: .whitespaces).isEmpty ? (preset?.title ?? "My adventure") : name.trimmingCharacters(in: .whitespaces)
        e.minutes = preset?.minutes ?? 20
        if questions.contains(where: { $0.id == "romance" }) {
            e.romance = romNone || (romGender.isEmpty && romInterest.isEmpty) ? "No romance" : "I am \(romGender.isEmpty ? "someone" : romGender), interested in \(romInterest.isEmpty ? "anyone who catches my eye" : romInterest)"
        }
        let saved = PlayerDetails.saved
        let mine = first.isEmpty || saved.name.isEmpty || saved.name.lowercased().hasPrefix(first.lowercased())
        let player = PlayerDetails(name: full, age: ageNow, gender: gender,
                                   interest: romNone ? "" : !romInterest.isEmpty ? romInterest : mine ? saved.interest : "")
        app.engine.create(e, player: player, usePrebuilt: launchPrebuilt)
        dismiss()
    }

    private func value(_ id: String) -> String {
        (answers[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Chips

    private func binding(_ id: String) -> Binding<String> {
        Binding(get: { answers[id] ?? "" }, set: { answers[id] = $0 })
    }

    private func chips(_ q: CuratorQuestion) -> [String] {
        let base = baseChips(q)
        return base + (extra[q.id] ?? []).filter { !base.contains($0) }
    }

    /// The hand-written options for a question, before any the model suggested.
    private func baseChips(_ q: CuratorQuestion) -> [String] {
        q.id == "feeling" ? feelingChips : q.c
    }

    private func parts(_ id: String) -> [String] {
        (answers[id] ?? "").components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func toggle(_ c: String) {
        var p = parts(q.id)
        if let k = p.firstIndex(of: c) { p.remove(at: k) } else if q.single { p = [c] } else { p.append(c) }
        answers[q.id] = p.joined(separator: ", ")
    }

    // MARK: Suggestions from the on-device model

    /// If the player lingers on a question, the model suggests a few more options (once per question).
    private func armIdle() {
        idle?.cancel()
        guard q.kind == .chips, (rounds[q.id] ?? 0) < 1, app.store.hasLanguageModel else { return }
        let id = q.id
        idle = Task {
            try? await Task.sleep(for: .seconds(id == "feeling" ? 4 : 8))
            guard !Task.isCancelled, self.q.id == id else { return }
            await suggest(asked: false)
        }
    }

    private func suggest(asked: Bool) async {
        let question = q
        guard !thinking, question.kind == .chips else { return }
        guard app.store.hasLanguageModel else { message = "Download a storyteller in the Models tab to get suggestions."; return }
        thinking = true
        defer { thinking = false }
        rounds[question.id, default: 0] += 1
        let earlier = questions.prefix(i).compactMap { x -> String? in
            switch x.kind {
            case .me: return "- About the player: " + [first, ageNow > 0 ? "age \(ageNow)" : "", gender].filter { !$0.isEmpty }.joined(separator: ", ")
            case .pick, .romance: return nil
            default: return (answers[x.id] ?? "").isEmpty ? nil : "- \(x.q) \(answers[x.id]!)"
            }
        }.joined(separator: "\n")
        let prompt = Prompts.suggestions(question: question.q, hint: question.h, examples: baseChips(question), avoid: chips(question),
                                         earlier: earlier, world: answers["world"] ?? "",
                                         typed: answers[question.id] ?? "", id: question.id, age: ageNow, short: false)
        do {
            let reply = try await app.llm.complete(system: nil, prompt: prompt, options: .init(maxTokens: 260, temperature: 0.8))
            let raw = (JSONExtract.object(reply)?["options"] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.count < 80 }
            let opts = Prompts.cleanSuggestions(raw, existing: chips(question), earlierSuggestions: extra[question.id] ?? [])
            guard self.q.id == question.id else { return }
            if opts.isEmpty { if asked { message = "Couldn't think of more options just now. Try again?" } ; return }
            withAnimation { extra[question.id, default: []] += opts.prefix(8).filter { !(extra[question.id] ?? []).contains($0) } }
            message = ""
        } catch {
            if asked { message = "Couldn't think of more options: \(error.localizedDescription)" }
        }
    }

    // MARK: Helpers

    private func setUp() {
        let p = PlayerDetails.saved
        let names = p.name.split(separator: " ").map(String.init)
        first = names.first ?? ""
        last = names.dropFirst().joined(separator: " ")
        gender = p.gender
        romGender = p.gender
        romInterest = p.interest
        if let s = start {
            preset = s
            describe = s.describe
            renderFresh = !PrebuiltWorlds.hasPrebuilt(s)
            i = 0
        }
    }

    private static let romanceHint = #"\b(roman\w*|love|lovers?|crush|flirt\w*|dating|date night|kiss\w*|sweetheart|passion\w*|wedding|marr(y|ied|iage)|seduc\w*|courtship|affair|soulmate)\b"#
    private var romanceHinted: Bool {
        answers.contains { k, v in
            !["mode", "romance"].contains(k)
                && v.replacingOccurrences(of: #"\b(no|without|avoid|skip)( the)? romance\b"#, with: "", options: [.regularExpression, .caseInsensitive])
                    .range(of: Self.romanceHint, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }
}
