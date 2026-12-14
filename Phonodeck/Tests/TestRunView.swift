import SwiftUI

/// Settings > Overnight playtests: pick one of three clear test modes, optionally configure a
/// penny-pinching Gemini API key & hard call cap, watch live progress, and share the morning report.
struct TestRunView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(GeminiJudge.enabledKey) private var geminiEnabled = true
    @AppStorage(GeminiJudge.modelKey) private var geminiModel = GeminiJudge.Model.flashLite.rawValue
    @AppStorage(GeminiJudge.maxBudgetDollarsKey) private var geminiMaxBudget = 1.00
    @AppStorage(GeminiJudge.livePlayInPlaythroughsKey) private var geminiLivePlay = true
    @AppStorage(GeminiJudge.includeCustomStoriesKey) private var includeCustomStories = false

    @State private var pastReports: [URL] = []
    @State private var keyDraft = ""
    @State private var hasSavedKey = GeminiJudge.hasKey
    @State private var editingKey = false
    @State private var testingKey = false
    @State private var showMoreOptions = false
    @State private var keyTestStatus: (ok: Bool, message: String)? = nil

    private var selectedGeminiModel: GeminiJudge.Model {
        GeminiJudge.Model(rawValue: geminiModel) ?? .flashLite
    }

    private var computedCallCap: Int {
        selectedGeminiModel.maxCalls(forBudgetDollars: geminiMaxBudget)
    }

    private var budgetLabel: String {
        String(format: "$%.2f", geminiMaxBudget)
    }

    var body: some View {
        @Bindable var runner = TestRunner.shared
        let needsKey = runner.suite == .geminiPlaytest && !hasSavedKey
        let maxEstCost = budgetLabel

        Form {
            Section {
                Picker("Mode", selection: $runner.suite) {
                    ForEach(TestRunner.Suite.allCases) { s in
                        Text(s.label).tag(s)
                    }
                }
                .onChange(of: runner.suite) { _, newSuite in
                    if newSuite == .geminiPlaytest && hasSavedKey {
                        geminiEnabled = true
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: modeBadgeIcon(runner.suite))
                            .font(.caption.bold())
                        Text(modeBadgeText(runner.suite, maxCost: maxEstCost))
                            .font(.caption.bold())
                    }
                    .foregroundStyle(modeBadgeColor(runner.suite))
                    Text(runner.suite.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)

                DatePicker("Stop at", selection: $runner.stopAt, displayedComponents: [.date, .hourAndMinute])

                Toggle(isOn: $runner.failFast) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stop & skip broken stories")
                        Text("Ends a story immediately on a bad reply or failed check and moves on.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                DisclosureGroup("More options", isExpanded: $showMoreOptions) {
                    Stepper(value: $runner.turnsPerBlock, in: 6...24, step: 2) {
                        LabeledContent("Max turns per story", value: "\(runner.turnsPerBlock)")
                    }
                    Toggle("Fast prebuilt openings", isOn: $runner.usePrebuilt)
                    Toggle(isOn: $includeCustomStories) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Include my custom stories")
                            Text(app.library.imported.isEmpty
                                 ? "No custom .phonodeck stories imported yet."
                                 : "Also playtest your \(app.library.imported.count) custom story\(app.library.imported.count == 1 ? "" : " files") overnight.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if runner.suite != .geminiPlaytest {
                        Toggle("On-device reply check (every turn)", isOn: $runner.judge)
                    }
                }

                if runner.isRunning {
                    Button("Stop now", role: .destructive) { runner.stop() }
                } else {
                    Button {
                        if runner.suite == .geminiPlaytest { geminiEnabled = true }
                        runner.start(app: app)
                    } label: {
                        Text(needsKey ? "Save a Gemini API key below to start" : "Start overnight playtest")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(app.store.language == nil || needsKey)
                }
            } header: {
                Text("What to run")
            }

            geminiSection(runner: runner, maxEstCost: maxEstCost)

            if runner.isRunning || runner.turns > 0 {
                Section("Progress") {
                    Text(runner.status)
                    LabeledContent("Stories played", value: "\(runner.blocks)")
                    if runner.retiredCount > 0 {
                        LabeledContent("Skipped early (failed)", value: "\(runner.retiredCount)")
                    }
                    LabeledContent("Turns", value: "\(runner.turns)")
                    LabeledContent("Checks passed", value: "\(runner.passed)")
                    LabeledContent("Checks failed", value: "\(runner.failed)")
                    if runner.geminiCallsUsed > 0 || (runner.suite.usesGeminiKey && GeminiJudge.isActive) {
                        let est = selectedGeminiModel.estimatedCostString(calls: runner.geminiCallsUsed)
                        LabeledContent("Gemini spend", value: "\(est) / \(budgetLabel) cap (\(runner.geminiCallsUsed)/\(computedCallCap))")
                    }
                    if let r = runner.lastReport {
                        ShareLink(item: r) { Label("Share morning report", systemImage: "square.and.arrow.up") }
                    }
                }
                if !runner.recent.isEmpty {
                    Section("Latest failures") {
                        ForEach(Array(runner.recent.prefix(15).enumerated()), id: \.offset) { _, l in
                            Text(l).font(.caption.monospaced())
                        }
                    }
                }
            }

            if !pastReports.isEmpty {
                Section("Earlier runs") {
                    ForEach(pastReports, id: \.self) { url in
                        ShareLink(item: url) { Label(url.deletingLastPathComponent().lastPathComponent, systemImage: "doc.text") }
                    }
                }
            }
        }
        .navigationTitle("Overnight playtests")
        .onAppear {
            hasSavedKey = GeminiJudge.hasKey
            if hasSavedKey && !runner.isRunning && runner.turns == 0 {
                // Keep whatever mode the user picked; don't overwrite mid-session.
            }
            loadPast()
        }
        .onChange(of: TestRunner.shared.isRunning) { _, _ in loadPast() }
    }

    private func modeBadgeIcon(_ suite: TestRunner.Suite) -> String {
        switch suite {
        case .geminiPlaytest: return hasSavedKey ? "sparkles" : "key.fill"
        case .playthroughs: return (hasSavedKey && geminiEnabled) ? "sparkles" : "iphone"
        case .regressions: return "iphone"
        }
    }

    private func modeBadgeText(_ suite: TestRunner.Suite, maxCost: String) -> String {
        switch suite {
        case .geminiPlaytest:
            return hasSavedKey
                ? "Live Gemini player · hard cap \(maxCost) (\(computedCallCap) calls max)"
                : "Requires your Gemini API key below"
        case .playthroughs:
            if hasSavedKey && geminiEnabled {
                return geminiLivePlay
                    ? "Scripted Round 1 + live Gemini play · hard cap \(maxCost)"
                    : "Gemini arc reviews · hard cap \(maxCost)"
            }
            return "Runs 100% on-device ($0)"
        case .regressions:
            return "100% on-device · never uses Gemini key ($0)"
        }
    }

    private func modeBadgeColor(_ suite: TestRunner.Suite) -> Color {
        switch suite {
        case .geminiPlaytest: return hasSavedKey ? .green : .orange
        case .playthroughs: return (hasSavedKey && geminiEnabled) ? .green : .secondary
        case .regressions: return .secondary
        }
    }

    @ViewBuilder
    private func geminiSection(runner: TestRunner, maxEstCost: String) -> some View {
        Section {
            if hasSavedKey && !editingKey {
                if runner.suite == .playthroughs {
                    Toggle("Review finished stories with Gemini", isOn: $geminiEnabled)
                    if geminiEnabled {
                        Toggle(isOn: $geminiLivePlay) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Let Gemini play live follow-up rounds")
                                Text("After Round 1's scripted checks, Gemini reads each reply and decides what to do like a real player.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Picker("Gemini model", selection: Binding(
                    get: { selectedGeminiModel },
                    set: { geminiModel = $0.rawValue; keyTestStatus = nil }
                )) {
                    ForEach(GeminiJudge.Model.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                Picker("Max nightly budget", selection: $geminiMaxBudget) {
                    ForEach(GeminiJudge.budgetPresets, id: \.self) { usd in
                        Text(String(format: "$%.2f / night", usd)).tag(usd)
                    }
                }
                Text("Hard cap: \(maxEstCost) (stops at \(computedCallCap) calls on \(selectedGeminiModel.rawValue)). A typical 6-hour Gemma 4 night uses ~400–450 calls.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    testingKey = true
                    keyTestStatus = nil
                    Task {
                        let res = await GeminiJudge.testKey()
                        testingKey = false
                        keyTestStatus = res
                    }
                } label: {
                    HStack {
                        Text("Test Gemini key")
                        if testingKey { Spacer(); ProgressView() }
                    }
                }
                .disabled(testingKey)
                HStack(spacing: 16) {
                    Button("Replace key") {
                        editingKey = true
                        keyTestStatus = nil
                    }
                    Spacer()
                    Button("Remove key", role: .destructive) {
                        GeminiJudge.apiKey = nil
                        hasSavedKey = false
                        editingKey = false
                        keyTestStatus = nil
                    }
                }
            } else {
                SecureField("Paste Gemini API key (AIza…)", text: $keyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack(spacing: 14) {
                    Button("Save key") {
                        GeminiJudge.apiKey = keyDraft
                        hasSavedKey = GeminiJudge.hasKey
                        keyDraft = ""
                        editingKey = false
                        geminiEnabled = true
                        keyTestStatus = nil
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).count < 16)
                    if editingKey {
                        Button("Cancel", role: .cancel) {
                            keyDraft = ""
                            editingKey = false
                        }
                    }
                }
            }
            if let status = keyTestStatus {
                Label(status.message, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(status.ok ? .green : .red)
            }
        } header: {
            Text("Gemini API key & spend cap")
        } footer: {
            Text("Stored only in this \(DeviceFit.deviceWord)'s Keychain and never used during normal gameplay. Live turns run fast on your chosen Flash model (no thinking tokens), finished arcs get X-Ray reviews with Flash thinking, and failed/rough arcs plus the final Morning Engineering Triage escalate to Gemini 2.5 Pro — all hard-stopped inside your nightly cap.")
        }
    }

    private func loadPast() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: TestRunner.testsFolder, includingPropertiesForKeys: nil)) ?? []
        pastReports = dirs.map { $0.appending(path: "report.md") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .sorted { $0.path > $1.path }
    }
}
