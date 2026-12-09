import SwiftUI
import UniformTypeIdentifiers

/// The Phonodeck tab: the start screen (set up a new experience, continue one), the build screen,
/// and the story itself.
struct PhonodeckHome: View {
    @Environment(AppModel.self) private var app
    @State private var curator = false
    @State private var curatorStart: Experience?
    @State private var importing = false
    @State private var showingCreateOptions = false
    @State private var showContinue = true
    @State private var showFinished = true
    /// The finished story the next part (Continue) is being set up from.
    @State private var continuing: Adventure?
    /// The story waiting on "Delete it?": nothing is deleted by one tap.
    @State private var deleting: Adventure?
    /// Identifiable target for opening Story Studio cleanly (avoids blank-sheet capture bugs).
    @State private var studioTarget: StudioTarget?

    var body: some View {
        NavigationStack {
            ZStack {
                if app.engine.adventure != nil {
                    StoryView()
                } else {
                    home
                }
                if let forge = app.engine.forge, !forge.finished {
                    ForgeView(forge: forge) { app.engine.stopAll(); app.engine.close() }
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .background(Theme.bg)
        }
        .fullScreenCover(isPresented: $curator) {
            CuratorView(start: curatorStart)
        }
        .sheet(item: $studioTarget) { target in
            StoryStudioView(
                experience: target.experience,
                isUserDraft: target.isUserDraft,
                openWizardInitially: target.openWizard
            )
        }
        .confirmationDialog("Create a World", isPresented: $showingCreateOptions, titleVisibility: .visible) {
            Button("Describe it to AI (Prompt / Paste JSON)") {
                var blank = Experience()
                blank.id = UUID()
                studioTarget = StudioTarget(experience: blank, isUserDraft: false, openWizard: true)
            }
            Button("Import a .phonodeck File") {
                importing = true
            }
            Button("Start Blank in Story Studio") {
                var blank = Experience()
                blank.id = UUID()
                blank.simulator = false
                studioTarget = StudioTarget(experience: blank, isUserDraft: false, openWizard: false)
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \"\(deleting?.title ?? "this story")\"? This can't be undone.",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let a = deleting { app.library.delete(a) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        }
        .sheet(item: $continuing) { src in
            ContinueSheet(source: src) { link, hook, minutes in
                continuing = nil
                app.engine.continueStory(from: src, link: link, hook: hook, minutes: minutes)
            }
        }
        .onChange(of: app.pendingExperience) { _, e in
            if let e { open(e); app.pendingExperience = nil }
        }
        .onAppear {
            if let e = app.pendingExperience { open(e); app.pendingExperience = nil }
        }
    }

    private func open(_ e: Experience?) {
        curatorStart = e
        curator = true
    }

    private func isComplete(_ a: Adventure) -> Bool {
        a.ended || a.caseBoard?.resolved == true
    }

    /// Assigns "Run 1", "Run 2", … chronologically whenever 2+ saved adventures share a title.
    private var runNumbers: [UUID: Int] {
        let grouped = Dictionary(grouping: app.library.adventures) { storyTitle($0).lowercased() }
        var map: [UUID: Int] = [:]
        for (_, items) in grouped where items.count >= 2 {
            let ordered = items.sorted { $0.created < $1.created }
            for (idx, item) in ordered.enumerated() {
                map[item.id] = idx + 1
            }
        }
        return map
    }

    private var home: some View {
        let runs = runNumbers
        let inProgress = app.library.adventures.filter { !isComplete($0) }
        let finished = app.library.adventures.filter { isComplete($0) }

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("PHONODECK")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(4)
                    .foregroundStyle(Theme.accent)
                    .shadow(color: Theme.accent.opacity(0.5), radius: 8)
                    .padding(.top, 12)
                Text("Your story, your vibe. Everything is remembered, and it all happens on this device.")
                    .font(.subheadline).foregroundStyle(Theme.dim)

                if !app.store.hasLanguageModel {
                    StorytellerCard()
                        .padding(.top, 8)
                }

                BigCard(primary: true) {
                    open(nil)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Play a World").font(.title3.bold())
                        Text("Pick a ready-to-play adventure, an open hangout, or one of your saved stories.")
                            .font(.subheadline).opacity(0.85)
                    }
                }
                .disabled(!app.store.hasLanguageModel)
                .opacity(app.store.hasLanguageModel ? 1 : 0.5)
                .padding(.top, 8)

                Button {
                    showingCreateOptions = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Create a World")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.fg)
                            Text("Describe it to AI, import a file, or start blank")
                                .font(.caption)
                                .foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.dim)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.accent.opacity(0.4)))
                }
                .buttonStyle(.plain)

                if !inProgress.isEmpty {
                    BigCard {
                        withAnimation { showContinue.toggle() }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("In progress").font(.title3.bold())
                                Text("\(inProgress.count) \(inProgress.count == 1 ? "story" : "stories")").font(.subheadline).foregroundStyle(Theme.dim)
                            }
                            Spacer()
                            Image(systemName: showContinue ? "chevron.up" : "chevron.down").foregroundStyle(Theme.dim)
                        }
                    }
                    if showContinue {
                        ForEach(inProgress) { a in adventureRow(a, runNumber: runs[a.id]) }
                    }
                }

                if !finished.isEmpty {
                    BigCard {
                        withAnimation { showFinished.toggle() }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Finished").font(.title3.bold())
                                Text("\(finished.count) \(finished.count == 1 ? "story" : "stories")").font(.subheadline).foregroundStyle(Theme.dim)
                            }
                            Spacer()
                            Image(systemName: showFinished ? "chevron.up" : "chevron.down").foregroundStyle(Theme.dim)
                        }
                    }
                    .padding(.top, 4)
                    if showFinished {
                        ForEach(finished) { a in adventureRow(a, runNumber: runs[a.id]) }
                    }
                }
            }
            .padding(20)
            .padding(.bottom, 32)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.bg)
        .toolbar(.hidden, for: .navigationBar)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.phonodeckExperience, .json]) { result in
            if case .success(let url) = result { app.importFile(url) }
        }
    }

    private func adventureRow(_ a: Adventure, runNumber: Int?) -> some View {
        let done = isComplete(a)
        let turns = a.playerTurns
        return HStack(spacing: 8) {
            Button {
                app.engine.open(a)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(a.report?.title ?? a.title).font(.headline).foregroundStyle(Theme.fg)
                            .multilineTextAlignment(.leading)
                        if let runNumber {
                            Text("Run \(runNumber)")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Theme.fg.opacity(0.08), in: Capsule())
                                .foregroundStyle(Theme.dim)
                                .fixedSize()
                        }
                        Spacer(minLength: 4)
                        Text(a.updated.formatted(.dateTime.month(.abbreviated).day()))
                            .font(.caption).foregroundStyle(Theme.dim)
                    }
                    if let line = subtitle(a, turns: turns) {
                        Text(line).font(.subheadline).foregroundStyle(Theme.dim).lineLimit(1)
                    }
                    chainLines(a)
                    HStack(alignment: .center, spacing: 6) {
                        if let board = a.caseBoard {
                            let boardDone = board.resolved
                            let ready = board.isReadyForFinale && !a.ended && !boardDone
                            let labelText = boardDone ? "Guided · Complete" : (ready ? "Guided · Ready" : "Guided · \(board.discoveredCount)/\(board.clues.count)")
                            let iconName = boardDone ? "trophy.fill" : (ready ? "checkmark.seal.fill" : "map.fill")
                            let tint: Color = (boardDone || ready) ? .green : Theme.accent
                            Label(labelText, systemImage: iconName)
                                .font(.caption2.bold())
                                .lineLimit(1)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(tint.opacity(0.15), in: Capsule())
                                .foregroundStyle(tint)
                                .fixedSize()
                        } else {
                            Label(a.setup.simulator ? "Open Experience" : "Story",
                                  systemImage: a.setup.simulator ? "sparkles" : "book.closed.fill")
                                .font(.caption2.bold())
                                .lineLimit(1)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Theme.fg.opacity(0.08), in: Capsule())
                                .foregroundStyle(Theme.dim)
                                .fixedSize()
                        }
                        Spacer(minLength: 4)
                        Label(timeText(a), systemImage: done ? "clock" : "hourglass")
                            .labelStyle(.titleAndIcon)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel(timeSpoken(a))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
            }
            .buttonStyle(.plain)
            Menu {
                Button {
                    studioTarget = StudioTarget.fromAdventure(a)
                } label: {
                    Label("Open in Story Studio", systemImage: "paintbrush.pointed")
                }
                if app.store.hasLanguageModel && done {
                    Button { continuing = a } label: { Label("Continue the story", systemImage: "arrow.right.circle") }
                }
                if let url = app.library.exportFile(a) {
                    ShareLink(item: url) { Label("Share this experience", systemImage: "square.and.arrow.up") }
                }
                Button(role: .destructive) { deleting = a } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 40, height: 40)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }
            .accessibilityLabel("Story options")
        }
    }

    /// Where the story is now, plus turn count to tell runs apart cleanly.
    private func subtitle(_ a: Adventure, turns: Int) -> String? {
        let bits = [
            a.location.isEmpty ? nil : a.location,
            turns > 0 ? "\(turns) \(turns == 1 ? "turn" : "turns")" : nil
        ].compactMap { $0 }
        return bits.isEmpty ? nil : bits.joined(separator: " · ")
    }

    /// Bottom right of a card: minutes played (plus date on finished runs).
    private func timeText(_ a: Adventure) -> String {
        let played = Int((a.elapsed / 60).rounded())
        if isComplete(a) { return "\(max(1, played)) min" }
        return "\(max(0, played)) min played"
    }

    private func timeSpoken(_ a: Adventure) -> String {
        isComplete(a) ? "Played on " + a.created.formatted(.dateTime.month(.wide).day()) + " for \(max(1, Int((a.elapsed / 60).rounded()))) minutes"
            : timeText(a).replacingOccurrences(of: "min", with: "minutes")
    }

    private func storyTitle(_ a: Adventure) -> String { a.report?.title ?? a.title }

    /// The earlier parts this story continues, nearest first: the history behind this card.
    private func earlier(_ a: Adventure) -> [Adventure] {
        var out: [Adventure] = []
        var seen: Set<UUID> = [a.id]
        var next = a.sequelOf
        while let id = next, !seen.contains(id), let s = app.library.adventures.first(where: { $0.id == id }) {
            out.append(s)
            seen.insert(id)
            next = s.sequelOf
        }
        return out
    }

    /// The newest part continuing this one, if any, so an older card can point forward.
    private func continuedIn(_ a: Adventure) -> Adventure? {
        app.library.adventures.filter { $0.sequelOf == a.id }.max { $0.created < $1.created }
    }

    /// How this story connects to the one it came from, in a few words.
    private func linkVerb(_ a: Adventure) -> String {
        let l = a.link.lowercased()
        // Stories made before Continue may say prequel, years later or fresh start.
        if l.contains("prequel") { return "Prequel to" }
        if l.contains("years") || l.contains("later") { return "Some time after" }
        if l.contains("fresh") { return "Same cast as" }
        return "Continues"
    }

    /// The story's history as a short chain: what it continues (and what that continued), and
    /// whether a newer story picks it up. Nothing for a stand-alone story.
    @ViewBuilder
    private func chainLines(_ a: Adventure) -> some View {
        let back = earlier(a)
        let fwd = continuedIn(a)
        if !back.isEmpty || fwd != nil {
            VStack(alignment: .leading, spacing: 3) {
                if let first = back.first {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "link").font(.caption2)
                        Text("\(linkVerb(a)) \(Text(storyTitle(first)).bold())")
                            .lineLimit(1)
                        if back.count > 1 {
                            Text("Part \(back.count + 1)")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .overlay(Capsule().stroke(Theme.line))
                                .fixedSize()
                        }
                    }
                    if back.count > 1 {
                        Text("Before that: " + back.dropFirst().map(storyTitle).joined(separator: " ← "))
                            .lineLimit(1).truncationMode(.tail)
                            .padding(.leading, 18)
                    }
                }
                if let fwd {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "arrow.turn.down.right").font(.caption2)
                        Text("Continued in \(Text(storyTitle(fwd)).bold())").lineLimit(1)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.dim)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The recommended storyteller, with its fit on this device and a download button. Used on the
/// start screen and in the welcome until a storyteller is installed.
struct StorytellerCard: View {
    @Environment(AppModel.self) private var app
    /// Set in the welcome, where the Models tab is hidden behind it: opens the full list in a sheet.
    var showOthers: (() -> Void)? = nil

    /// Picks the recommended storyteller whenever it fits this device (comfortable or tight),
    /// otherwise falls back to the best comfortable/tight model in preference order.
    private var entry: ModelEntry {
        let order = ModelCatalog.storytellerPreference.compactMap { ModelCatalog.entry($0) }
        if let rec = ModelCatalog.entry(ModelCatalog.recommendedLanguageID),
           app.store.report(for: rec).verdict != .tooBig {
            return rec
        }
        if let e = order.first(where: { app.store.report(for: $0).verdict == .comfortable }) { return e }
        if let e = order.first(where: { app.store.report(for: $0).verdict == .tight }) { return e }
        return order.last ?? ModelCatalog.language[0]
    }

    var body: some View {
        let e = entry
        let r = app.store.report(for: e)
        let installed = app.store.installed.contains(e.id)
        VStack(alignment: .leading, spacing: 8) {
            Caps(text: "Step 1: download your storyteller")
            Text(e.name).font(.title3.bold()).foregroundStyle(Theme.fg)
            Text(e.blurb).font(.subheadline).foregroundStyle(Theme.dim)
            HStack(spacing: 6) {
                Image(systemName: r.verdict.symbol)
                Text(r.verdict.label).bold()
                Text(String(format: "· %.1f GB", app.store.downloadGB(e))).foregroundStyle(Theme.dim)
            }
            .font(.caption)
            .foregroundStyle(r.verdict == .comfortable ? .green : r.verdict == .tight ? .orange : .red)
            if case .downloading(let id, let f) = app.store.download, id == e.id {
                ShimmerBar(fraction: f)
                HStack {
                    Text("Downloading… \(Int(f * 100))%. You can keep using the app.").font(.caption).foregroundStyle(Theme.dim)
                    Spacer()
                    Button("Cancel") { app.store.cancelDownload() }.font(.caption)
                }
            } else if installed {
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            } else {
                if case .failed(_, let m) = app.store.download { Text(m).font(.caption).foregroundStyle(Theme.warn) }
                HStack {
                    Button {
                        app.store.startDownload(e)
                    } label: {
                        Text("Download").bold().padding(.horizontal, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.onAccent)
                    .disabled(app.store.isDownloading)
                    Spacer()
                    Button("Other models") { if let showOthers { showOthers() } else { app.tab = .models } }.font(.footnote)
                }
                Text("Downloads are big, so use Wi-Fi. After this, Phonodeck works in Airplane Mode.").font(.caption).foregroundStyle(Theme.dim)
            }
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.accent.opacity(0.6)))
        .task {
            for id in ModelCatalog.storytellerPreference where app.store.facts[id] == nil {
                if let e = ModelCatalog.entry(id) { await app.store.loadFacts(e) }
            }
        }
    }
}

/// Continue: a short set-up for the next part of a finished story, linked to it on Home. Same
/// player, cast and world; the new part opens with a "last time" recap and picks up the facts,
/// timeline and (right where it left off) the scene and who is where. Recall searches the earlier
/// parts as you play.
struct ContinueSheet: View {
    let source: Adventure
    let build: (_ link: String, _ hook: String, _ minutes: Int) -> Void
    @State private var link = Prompts.continueLinks[0]
    @State private var hook = ""
    @State private var minutes = 10
    @Environment(\.dismiss) private var dismiss

    static let lengths = [10, 20, 30, 45, 60, 90, 120, 180, 240]

    static func label(_ m: Int) -> String {
        if m < 60 { return "\(m) minutes" }
        if m % 60 == 0 { return m == 60 ? "1 hour" : "\(m / 60) hours" }
        return String(format: "%.1f hours", Double(m) / 60)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Length", selection: $minutes) {
                        ForEach(Self.lengths, id: \.self) { Text(Self.label($0)).tag($0) }
                    }
                } header: {
                    Text("How long is the next part?")
                } footer: {
                    Text("The Game Master paces the story to this length and lands the ending near the end.")
                }
                Section("Where does it pick up?") {
                    Picker("Where it picks up", selection: $link) {
                        ForEach(Prompts.continueLinks, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section("What happens next? (optional)") {
                    TextField("Leave blank to be surprised", text: $hook, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .navigationTitle("Continue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Continue") { build(link, hook, minutes) }.bold() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
