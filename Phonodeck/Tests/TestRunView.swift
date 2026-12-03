import SwiftUI

/// Settings > Overnight playtests: configure overnight suites, optional sparse Gemini playtest
/// reviews, watch live progress, and share the morning report.
struct TestRunView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(GeminiJudge.enabledKey) private var geminiEnabled = true
    @AppStorage(GeminiJudge.modelKey) private var geminiModel = GeminiJudge.Model.flash.rawValue
    @AppStorage(GeminiJudge.maxReviewsKey) private var geminiMaxReviews = 12

    @State private var pastReports: [URL] = []
    @State private var keyDraft = ""
    @State private var hasSavedKey = GeminiJudge.hasKey
    @State private var editingKey = false
    @State private var testingKey = false
    @State private var keyTestStatus: (ok: Bool, message: String)? = nil

    var body: some View {
        @Bindable var runner = TestRunner.shared
        Form {
            Section {
                DatePicker("Stop at", selection: $runner.stopAt, displayedComponents: [.date, .hourAndMinute])
                Picker("Test suite", selection: $runner.suite) {
                    ForEach(TestRunner.Suite.allCases) { s in
                        Text(s.label).tag(s)
                    }
                }
                Stepper(value: $runner.turnsPerBlock, in: 6...30, step: 2) {
                    LabeledContent("Max turns per session", value: "\(runner.turnsPerBlock)")
                }
                Toggle("Fast prebuilt openings", isOn: $runner.usePrebuilt)
                Toggle("Autonomous follow-up rounds", isOn: $runner.improvise)
                Toggle("On-device reply check (every turn)", isOn: $runner.judge)
                if runner.isRunning {
                    Button("Stop now", role: .destructive) { runner.stop() }
                } else {
                    Button("Start overnight playtests") { runner.start(app: app) }
                        .disabled(app.store.language == nil)
                }
            } header: {
                Text("Overnight playtests")
            } footer: {
                Text("Plays full voice-style sessions across Guided Adventures (The Quiet Orbit full, out-of-order, early-action, and galley wilderness runs; The Apothecary's Cure) and Open Experiences—grading sequential story beats, anti-spoiler rules, dynamic room creation, turn speed, question budgets, and multi-voice casting.")
            }

            geminiSection

            if runner.isRunning || runner.turns > 0 {
                Section("Progress") {
                    Text(runner.status)
                    LabeledContent("Arcs / sessions played", value: "\(runner.blocks)")
                    LabeledContent("Turns", value: "\(runner.turns)")
                    LabeledContent("Checks passed", value: "\(runner.passed)")
                    LabeledContent("Checks failed", value: "\(runner.failed)")
                    if GeminiJudge.isActive || runner.geminiReviewsCount > 0 {
                        LabeledContent("Gemini arc reviews", value: "\(runner.geminiReviewsCount) / \(geminiMaxReviews)")
                    }
                    if let r = runner.lastReport {
                        ShareLink(item: r) { Label("Share the report", systemImage: "square.and.arrow.up") }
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
            loadPast()
        }
        .onChange(of: TestRunner.shared.isRunning) { _, _ in loadPast() }
    }

    @ViewBuilder
    private var geminiSection: some View {
        Section {
            if hasSavedKey && !editingKey {
                Toggle("Review completed arcs with Gemini", isOn: $geminiEnabled)
                Picker("Judge model", selection: Binding(
                    get: { GeminiJudge.Model(rawValue: geminiModel) ?? .flash },
                    set: { geminiModel = $0.rawValue; keyTestStatus = nil }
                )) {
                    ForEach(GeminiJudge.Model.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                Stepper(value: $geminiMaxReviews, in: 2...30, step: 2) {
                    LabeledContent("Credit cap (arcs/run)", value: "\(geminiMaxReviews)")
                }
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
                Button("Replace API key") {
                    editingKey = true
                    keyTestStatus = nil
                }
                Button("Remove API key", role: .destructive) {
                    GeminiJudge.apiKey = nil
                    hasSavedKey = false
                    editingKey = false
                    keyTestStatus = nil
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
            Text("Gemini playtest judge (optional)")
        } footer: {
            Text("Uses your Gemini API key sparingly—at most once per completed playthrough arc up to your credit cap (plus 1 brief morning summary), never per turn (~1–2¢ per night on Flash). Judges clarity vs. obfuscation, stalling, spatial grounding, and character warmth, and writes a Human-Feel Review at the top of report.md. Stored only in this \(DeviceFit.deviceWord)'s Keychain.")
        }
    }

    private func loadPast() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: TestRunner.testsFolder, includingPropertiesForKeys: nil)) ?? []
        pastReports = dirs.map { $0.appending(path: "report.md") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .sorted { $0.path > $1.path }
    }
}
