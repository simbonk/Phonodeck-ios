import Foundation
import Observation
import UIKit

/// The overnight tests: plays the six sample stories by itself on the on-device model, checks the
/// world in code after every turn, and writes one short line per check and a morning report that
/// groups the failures by the model question behind them.
///
/// A run builds each story's opening once (its "baseline room"), then plays blocks: each block
/// opens a fresh copy of one baseline, plays `turnsPerBlock` turns from the scenario bank (with a
/// few improvised turns from a simulated player in between) and throws the copy away, so a block
/// never drifts far from where the story starts. Blocks go round the six stories until the stop time.
@Observable
@MainActor
final class TestRunner {
    static let shared = TestRunner()
    /// True while a run is going: the app then stays "in front" on a Mac even when its window
    /// isn't, and doesn't lock itself.
    nonisolated(unsafe) static var running = false

    enum Suite: String, CaseIterable, Identifiable {
        case geminiPlaytest
        case playthroughs
        case regressions

        var id: String { rawValue }

        var label: String {
            switch self {
            case .geminiPlaytest: return "Gemini Autonomous Playtest"
            case .playthroughs: return "Scripted Playthroughs"
            case .regressions: return "Offline Quick Checks"
            }
        }

        var subtitle: String {
            switch self {
            case .geminiPlaytest:
                return "Gemini plays every story like a real human—reacting to what the on-device model writes, stopping broken stories immediately, and moving on to the next one."
            case .playthroughs:
                return "Runs curated end-to-end story arcs on-device. If your Gemini key is saved, uses it once per finished story for a morning review."
            case .regressions:
                return "Fast deterministic on-device checks for rooms, voices, movement, and items. Never uses your Gemini API key ($0)."
            }
        }

        var usesGeminiKey: Bool {
            switch self {
            case .geminiPlaytest, .playthroughs: return true
            case .regressions: return false
            }
        }
    }

    var turnsPerBlock = 10
    var stopAt: Date = TestRunner.nextMorning()
    var suite: Suite = .playthroughs
    /// Load prebuilt opening rooms (~3s each) instead of building all 6 baselines from scratch (~20 min).
    var usePrebuilt = true
    /// Stop a scenario/story immediately on its first bad reply or failed check and retire it for the rest of the run.
    var failFast = true
    /// Optional on-device yes/no check per turn (skipped automatically in Gemini Autonomous Playtest).
    var judge = false

    private(set) var isRunning = false
    private(set) var status = ""
    private(set) var blocks = 0
    private(set) var turns = 0
    private(set) var passed = 0
    private(set) var failed = 0
    private(set) var retiredCount = 0
    private(set) var geminiCallsUsed = 0
    private(set) var geminiReviewsCount = 0
    private(set) var recent: [String] = []
    private(set) var runFolder: URL?
    private(set) var lastReport: URL?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var activeModelName = ""

    struct Result: Codable {
        var block: Int
        var turn: Int
        var story: String
        var scenario: String
        var check: String
        var step: String
        var expected: String
        var got: String
        var evidence: String
        var pass: Bool
        /// What the player did and said this turn (nil in older runs).
        var input: String? = nil
        /// Wall-clock seconds for this turn (set on the "replied" check; nil in older runs).
        var seconds: Double? = nil
        /// Total LLM questions asked this turn (foreground + rebuild; set on the "replied" check).
        var questions: Int? = nil
        var line: String {
            (pass ? "PASS" : "FAIL") + "  b\(block) t\(turn)  \(story)  \(scenario)  \(check)  want: \(expected)  got: \(got)"
                + (pass || step.isEmpty ? "" : "  step: \(step)" + (evidence.isEmpty ? "" : " → \(evidence)"))
        }
    }

    struct ArcSummary: Codable {
        var block: Int
        var story: String
        var arc: String
        var title: String
        var turns: Int
        var avgSeconds: Double
        var avgQuestions: Double
        var passed: Bool
        var failedChecks: Int
        var firstIssue: String
        var transcriptFile: String
        var geminiScore: Int? = nil
        var geminiVerdict: String? = nil
        var retiredEarly: Bool? = nil
    }

    static func nextMorning() -> Date {
        let cal = Calendar.current
        var d = cal.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date().addingTimeInterval(8 * 3600)
        if d < Date().addingTimeInterval(1800) { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
        return d
    }

    nonisolated static var testsFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appending(path: "OvernightTests", directoryHint: .isDirectory)
    }

    func start(app: AppModel) {
        guard !isRunning else { return }
        isRunning = true
        Self.running = true
        blocks = 0; turns = 0; passed = 0; failed = 0; retiredCount = 0; geminiCallsUsed = 0; geminiReviewsCount = 0; recent = []; lastReport = nil
        activeModelName = app.store.language?.name ?? app.store.languageID ?? "Unknown model"
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmm"
        let folder = Self.testsFolder.appending(path: f.string(from: Date()), directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder.appending(path: "traces"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: folder.appending(path: "arcs"), withIntermediateDirectories: true)
        runFolder = folder
        task = Task { await run(app: app, folder: folder) }
    }

    func stop() {
        status = "Stopping after this turn…"
        task?.cancel()
    }

    // MARK: The run

    @ObservationIgnored private var engine: StoryEngine!
    @ObservationIgnored private var llm: LLMService!
    @ObservationIgnored private var file: FileHandle?
    @ObservationIgnored private var arcFile: FileHandle?
    @ObservationIgnored private var reviewFile: FileHandle?
    @ObservationIgnored private var geminiReviews: [GeminiJudge.ArcReview] = []
    @ObservationIgnored private var retiredKeys: Set<String> = []
    @ObservationIgnored private var tracesKept: [String: Int] = [:]
    @ObservationIgnored private var proCallsUsed = 0
    @ObservationIgnored private var minorIssueNotes: [String] = []

    private func run(app: AppModel, folder: URL) async {
        engine = app.engine
        llm = app.llm
        tracesKept = [:]
        geminiReviews = []
        retiredKeys = []
        proCallsUsed = 0
        minorIssueNotes = []
        engine.suppressNarration = true
        engine.suppressIntentConfirmation = true
        engine.close()
        UIApplication.shared.isIdleTimerDisabled = true
        AppActivity.shared.set(foreground: true)
        FileManager.default.createFile(atPath: folder.appending(path: "results.jsonl").path, contents: nil)
        FileManager.default.createFile(atPath: folder.appending(path: "arcs.jsonl").path, contents: nil)
        FileManager.default.createFile(atPath: folder.appending(path: "reviews.jsonl").path, contents: nil)
        file = try? FileHandle(forWritingTo: folder.appending(path: "results.jsonl"))
        arcFile = try? FileHandle(forWritingTo: folder.appending(path: "arcs.jsonl"))
        reviewFile = try? FileHandle(forWritingTo: folder.appending(path: "reviews.jsonl"))
        defer {
            try? file?.close()
            try? arcFile?.close()
            try? reviewFile?.close()
            if let a = engine.adventure { engine.close(); app.library.delete(a) }
            engine.suppressNarration = false
            engine.suppressIntentConfirmation = false
            isRunning = false
            Self.running = false
        }
        let began = Date()

        // 1. Load baseline worlds: Guided Adventures first (so playtests verify them right away),
        //    then Open Experiences, plus optional user custom/imported `.phonodeck` stories.
        var orderedExperiences = CuratedExperiences.guidedAdventures + CuratedExperiences.openExperiences
        if GeminiJudge.includeCustomStories {
            let existingTitles = Set(orderedExperiences.map { $0.title.lowercased() })
            let customs = app.library.imported.filter { !existingTitles.contains($0.title.lowercased()) }
            orderedExperiences.append(contentsOf: customs)
        }
        var baselines: [Adventure] = []
        for (i, e) in orderedExperiences.enumerated() {
            var tries = 0
            while tries < 3, !Task.isCancelled, Date() < stopAt {
                await waitForForeground()
                guard !Task.isCancelled, Date() < stopAt else { break }
                tries += 1
                let mode = usePrebuilt ? "Loading prebuilt" : "Building baseline"
                status = "\(mode) \(i + 1) of \(orderedExperiences.count): \(e.title)" + (tries > 1 ? " (try \(tries))" : "")
                if let old = engine.adventure { engine.close(); app.library.delete(old) }
                engine.create(e, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females"), usePrebuilt: usePrebuilt)
                let ok = await waitIdle(limit: 1200)
                await engine.settle()
                guard !Task.isCancelled else { break }
                guard ok, let a = engine.adventure, a.transcript.contains(where: { $0.role == .gm }) else {
                    record(Result(block: 0, turn: 0, story: short(e.title), scenario: "build", check: "build-finished", step: "Build the world",
                                  expected: "the opening is told", got: engine.error ?? "it did not finish", evidence: "", pass: false))
                    engine.stopAll()
                    if let a = engine.adventure { app.library.delete(a) }
                    continue
                }
                let good = buildChecks(a)
                app.library.delete(a)
                if good || tries == 3 {
                    baselines.append(a)
                    if let d = try? JSONEncoder().encode(a) { try? d.write(to: folder.appending(path: "baseline-\(i + 1).json")) }
                    break
                }
            }
        }

        // Helper: run all matching scripted end-to-end playthrough arcs once across the loaded worlds.
        func buildPlaythroughPlaylist() -> [(Adventure, TestScenarios.Scenario)] {
            var list: [(Adventure, TestScenarios.Scenario)] = []
            for base in baselines {
                for sc in TestScenarios.playthroughScenarios where sc.matches(base) {
                    list.append((base, sc))
                }
            }
            return list
        }

        // 2. Execute the selected suite until stopAt (or until all scenarios are retired / Gemini cap hit).
        var rng = SystemRandomNumberGenerator()
        let callCap = GeminiJudge.maxCallsPerRun

        if suite == .geminiPlaytest {
            while !Task.isCancelled, Date() < stopAt, !baselines.isEmpty {
                let remaining = baselines.filter { !retiredKeys.contains(retireKey(story: $0.setup.title, id: "gemini")) }
                if remaining.isEmpty {
                    status = "All stories retired after early failures."
                    break
                }
                if geminiCallsUsed >= callCap - 1 {
                    status = "Reached Gemini call cap (\(geminiCallsUsed)/\(callCap)). Wrapping up…"
                    break
                }
                for base in remaining {
                    guard !Task.isCancelled, Date() < stopAt, geminiCallsUsed < callCap - 1 else { break }
                    await runAutonomousSession(base: base, useGeminiPlayer: true, app: app, folder: folder, began: began)
                }
            }
        } else if suite == .playthroughs {
            let playlist = buildPlaythroughPlaylist()
            var round = 0
            while !Task.isCancelled, Date() < stopAt, !baselines.isEmpty {
                round += 1
                let activeArcs = playlist.filter { !retiredKeys.contains(retireKey(story: $0.0.setup.title, id: $0.1.id)) }
                if round == 1 {
                    if activeArcs.isEmpty { break }
                    for (base, sc) in activeArcs {
                        guard !Task.isCancelled, Date() < stopAt else { break }
                        await runScriptedArc(base: base, scenario: sc, app: app, folder: folder, began: began)
                    }
                } else {
                    // Follow-up rounds explore stories autonomously (skipping any retired stories).
                    // When Gemini live play is enabled and budget remains, let Gemini actually read
                    // each reply and play like a real human to catch organic bugs; fall back cleanly
                    // to the on-device player if the nightly budget cap is reached.
                    let canUseGeminiLive = GeminiJudge.isActive && GeminiJudge.livePlayInPlaythroughs && geminiCallsUsed < callCap - 1
                    let retireTag = canUseGeminiLive ? "gemini" : "autonomous"
                    let remaining = baselines.filter { !retiredKeys.contains(retireKey(story: $0.setup.title, id: retireTag)) }
                    if remaining.isEmpty {
                        status = "All follow-up stories retired after early failures."
                        break
                    }
                    for base in remaining {
                        guard !Task.isCancelled, Date() < stopAt else { break }
                        let liveNow = GeminiJudge.isActive && GeminiJudge.livePlayInPlaythroughs && geminiCallsUsed < callCap - 1
                        await runAutonomousSession(base: base, useGeminiPlayer: liveNow, app: app, folder: folder, began: began)
                    }
                }
            }
        } else {
            // Offline Quick Checks (regressions): 100% on-device ($0, never calls Gemini).
            let rawPool = TestScenarios.scenarios(for: "regressions").filter { $0.set != "playthroughs" }
            while !Task.isCancelled, Date() < stopAt, !baselines.isEmpty {
                let anyLeft = baselines.contains { base in
                    rawPool.contains { $0.matches(base) && !retiredKeys.contains(retireKey(story: base.setup.title, id: $0.id)) }
                }
                if !anyLeft {
                    status = "All regression scenarios retired after early failures."
                    break
                }
                blocks += 1
                var base = baselines[(blocks - 1) % baselines.count]
                let matchingPool = rawPool.filter {
                    $0.matches(base) && !retiredKeys.contains(retireKey(story: base.setup.title, id: $0.id))
                }
                guard !matchingPool.isEmpty else { continue }
                base.id = UUID()
                status = "Block \(blocks): \(base.setup.title)"
                engine.open(base)
                _ = await waitIdle(limit: 600)
                let ctx = Context(base)
                var queue = matchingPool.shuffled(using: &rng)
                var played = 0
                var hardAbort = false
                while played < turnsPerBlock, !hardAbort, !Task.isCancelled, Date() < stopAt {
                    if queue.isEmpty {
                        queue = matchingPool.filter { !retiredKeys.contains(retireKey(story: base.setup.title, id: $0.id)) }.shuffled(using: &rng)
                        if queue.isEmpty { break }
                    }
                    let sc = queue.removeFirst()
                    guard let lines = ctx.fill(sc) else { continue }   // this room hasn't what it needs
                    for l in lines {
                        guard played < turnsPerBlock, !Task.isCancelled, Date() < stopAt else { break }
                        status = "Block \(blocks), turn \(played + 1): \(sc.title)"
                        let outcome = await play(l.did, l.said, checks: l.checks, scenario: sc.id, ctx: ctx, block: blocks)
                        played += 1
                        if outcome.hardAbort {
                            if failFast { retire(story: base.setup.title, id: sc.id) }
                            hardAbort = true
                            break
                        }
                        // A failed step ends this scenario immediately and (with failFast) retires it so
                        // we move on to other scenarios instead of re-testing a broken one.
                        if !outcome.passed {
                            if failFast { retire(story: base.setup.title, id: sc.id) }
                            if engine.adventure?.roomID != base.roomID { hardAbort = true }
                            break
                        }
                    }
                }
                if let a = engine.adventure { engine.close(); app.library.delete(a) }
                writeReport(folder: folder, began: began)
            }
        }

        if suite.usesGeminiKey, GeminiJudge.isActive, geminiReviews.count >= 2, geminiCallsUsed < callCap {
            status = "Synthesizing Morning Engineering Triage (Gemini 2.5 Pro)…"
            if ReadChecks.count == 0 { ReadChecks.run() }
            let failureDigest = buildCheckFailureDigest(folder: folder)
            let reviewsSnap = geminiReviews
            let modelSnap = activeModelName
            let suiteSnap = suite.label
            let readFailsSnap = ReadChecks.failures
            let minorSnap = minorIssueNotes
            geminiCallsUsed += 1
            proCallsUsed += 1
            // Run in an uncancelled detached task so tapping Stop in the morning still produces
            // the Morning Engineering Triage summary instead of aborting URLSession immediately.
            let takeaways = await Task.detached(priority: .userInitiated) {
                await GeminiJudge.synthesizeMorningTakeaways(
                    reviews: reviewsSnap,
                    storyModel: modelSnap,
                    suite: suiteSnap,
                    checkFailureDigest: failureDigest,
                    readCheckFailures: readFailsSnap,
                    minorIssueNotes: minorSnap
                )
            }.value
            if let takeaways, !takeaways.isEmpty {
                try? takeaways.write(to: folder.appending(path: "morning-takeaways.md"), atomically: true, encoding: .utf8)
            }
        }
        status = "Writing the report"
        writeReport(folder: folder, began: began)
        status = Task.isCancelled ? "Stopped. The report is ready." : "Finished. The report is ready."
    }

    private func buildCheckFailureDigest(folder: URL) -> String {
        guard let raw = try? String(contentsOf: folder.appending(path: "results.jsonl"), encoding: .utf8) else { return "" }
        let dec = JSONDecoder()
        let fails = raw.split(separator: "\n")
            .compactMap { try? dec.decode(Result.self, from: Data($0.utf8)) }
            .filter { !$0.pass }
        guard !fails.isEmpty else { return "" }
        var grouped: [String: [Result]] = [:]
        for r in fails { grouped[r.check, default: []].append(r) }
        return grouped.sorted { $0.value.count > $1.value.count }.prefix(12).map { check, rows in
            let sample = rows.prefix(2).map { "b\($0.block) t\($0.turn) \($0.story): \($0.got)" }.joined(separator: " ; ")
            return "- \(check) (\(rows.count)x): \(sample)"
        }.joined(separator: "\n")
    }

    private func retireKey(story: String, id: String) -> String {
        "\(story.lowercased())::\(id.lowercased())"
    }

    private func retire(story: String, id: String) {
        retiredKeys.insert(retireKey(story: story, id: id))
        retiredCount = retiredKeys.count
    }

    /// Plays one complete scripted playthrough arc from start to finish on a fresh copy of `base`,
    /// saving a full readable session transcript and an `ArcSummary` row for the morning scorecard.
    private func runScriptedArc(base orig: Adventure, scenario sc: TestScenarios.Scenario, app: AppModel, folder: URL, began: Date) async {
        blocks += 1
        var base = orig
        base.id = UUID()
        engine.open(base)
        _ = await waitIdle(limit: 600)
        let ctx = Context(base)
        guard let lines = ctx.fill(sc, casualVoice: false) else {
            if let a = engine.adventure { engine.close(); app.library.delete(a) }
            return
        }
        let sttTag = (blocks > 0 && blocks % 5 == 0) ? " [Mic STT]" : ""
        var transcript: [String] = [
            "# \(base.setup.title) — \(sc.id)\(sttTag) (block \(blocks))",
            "Goal: \(sc.title)",
            ""
        ]
        if let opening = base.transcript.first(where: { $0.role == .gm })?.text {
            transcript.append("## Opening")
            transcript.append(opening)
            transcript.append("")
        }
        var secsList: [Double] = []
        var qsList: [Int] = []
        var voiceSamples: [String] = []
        var intentSamples: [String] = []
        var failedChecks = 0
        var firstIssue = ""
        var played = 0
        var retiredEarly = false
        for (idx, l) in lines.enumerated() {
            guard !Task.isCancelled, Date() < stopAt else { break }
            status = "Block \(blocks) (\(sc.id)) · turn \(idx + 1)/\(lines.count): \(base.setup.title)"
            let outcome = await play(l.did, l.said, checks: l.checks, scenario: sc.id, ctx: ctx, block: blocks)
            played += 1
            secsList.append(outcome.seconds)
            qsList.append(outcome.questions)
            if !outcome.voiceXRay.isEmpty { voiceSamples.append("t\(played): \(outcome.voiceXRay)") }
            if !outcome.intentNote.isEmpty { intentSamples.append("t\(played): \(outcome.intentNote)") }
            if !outcome.failedChecks.isEmpty {
                failedChecks += outcome.failedChecks.count
                if firstIssue.isEmpty { firstIssue = outcome.failedChecks[0] }
            }
            transcript.append(outcome.transcriptBlock)
            if outcome.hardAbort || outcome.wrongRoom || (failFast && !outcome.passed) {
                if failFast && !outcome.passed {
                    retiredEarly = true
                    retire(story: base.setup.title, id: sc.id)
                    transcript.append("> ⏭️ **Stopped early & retired scenario:** \(firstIssue.isEmpty ? "check failed" : firstIssue)")
                    transcript.append("")
                }
                break
            }
        }
        let xray = Self.buildArcXRay(adventure: engine.adventure, voiceSamples: voiceSamples, intentSamples: intentSamples)
        let fullTranscript = transcript.joined(separator: "\n")
        let fileName = "\(blocks)-\(safe(short(base.setup.title)))-\(safe(sc.id)).md"
        try? fullTranscript.write(to: folder.appending(path: "arcs/" + fileName), atomically: true, encoding: .utf8)
        let avgS = secsList.isEmpty ? 0 : secsList.reduce(0, +) / Double(secsList.count)
        let avgQ = qsList.isEmpty ? 0 : Double(qsList.reduce(0, +)) / Double(qsList.count)
        let passed = failedChecks == 0
        let review = await maybeReviewArc(
            block: blocks,
            storyTitle: base.setup.title,
            arcID: sc.id,
            arcTitle: sc.title,
            isGuided: base.caseBoard != nil,
            passedChecks: passed,
            firstIssue: firstIssue,
            transcript: fullTranscript,
            xray: xray,
            persona: nil,
            turnsPlayed: played
        )
        recordArc(ArcSummary(block: blocks, story: short(base.setup.title), arc: sc.id, title: sc.title, turns: played,
                             avgSeconds: avgS, avgQuestions: avgQ, passed: passed, failedChecks: failedChecks,
                             firstIssue: firstIssue, transcriptFile: fileName,
                             geminiScore: review?.score, geminiVerdict: review?.verdict,
                             retiredEarly: retiredEarly ? true : nil))
        if let a = engine.adventure { engine.close(); app.library.delete(a) }
        writeReport(folder: folder, began: began)
    }

    /// Plays one unscripted session using either Gemini (rotating realistic playtester personas +
    /// Smart Single-Box voice testing + immediate bad-reply abort) or the on-device simulated voice player.
    private func runAutonomousSession(base orig: Adventure, useGeminiPlayer: Bool, app: AppModel, folder: URL, began: Date) async {
        blocks += 1
        var base = orig
        base.id = UUID()
        engine.open(base)
        _ = await waitIdle(limit: 600)
        let ctx = Context(base)
        let isGuided = base.caseBoard != nil
        let persona: GeminiJudge.PlaytestPersona? = useGeminiPlayer
            ? GeminiJudge.PlaytestPersona.allCases[(blocks - 1) % GeminiJudge.PlaytestPersona.allCases.count]
            : nil
        let arcTag = useGeminiPlayer ? "gemini" : "autonomous"
        let arcDesc = useGeminiPlayer
            ? "Gemini (\(persona?.label ?? "Live"))"
            : "On-device autonomous player"
        let totalTurns: Int = {
            if useGeminiPlayer {
                return isGuided ? max(12, min(turnsPerBlock + 4, 16)) : max(10, min(turnsPerBlock, 12))
            }
            return isGuided ? max(10, min(turnsPerBlock + 2, 14)) : max(6, min(turnsPerBlock, 12))
        }()
        let callCap = GeminiJudge.maxCallsPerRun
        var transcript: [String] = [
            "# \(base.setup.title) — \(arcDesc) (block \(blocks))",
            "Goal: \(base.setup.goal)",
            ""
        ]
        if let opening = base.transcript.first(where: { $0.role == .gm })?.text {
            transcript.append("## Opening")
            transcript.append(opening)
            transcript.append("")
        }
        var secsList: [Double] = []
        var qsList: [Int] = []
        var voiceSamples: [String] = []
        var intentSamples: [String] = []
        var failedChecks = 0
        var firstIssue = ""
        var played = 0
        var resolvedAtTurn: Int? = nil
        var retiredEarly = false
        var lastInputForGemini = ""
        var consecutiveMinorIssues = 0
        var lastRoomID = base.roomID
        var turnsInRoom = 0

        for turnIdx in 1...totalTurns {
            guard !Task.isCancelled, Date() < stopAt else { break }

            let d: String
            let s: String
            var singleBoxRaw: String? = nil
            if useGeminiPlayer, let activePersona = persona {
                guard GeminiJudge.isActive, geminiCallsUsed < callCap - 1 else {
                    transcript.append("> 🛑 **Paused:** reached Gemini call cap (\(geminiCallsUsed)/\(callCap)).")
                    transcript.append("")
                    break
                }
                status = "Block \(blocks) (\(activePersona.label) · \(geminiCallsUsed + 1)/\(callCap)) · turn \(turnIdx)/\(totalTurns): \(base.setup.title)"
                let gMove = await requestGeminiPlayerMove(turnInSession: turnIdx, lastInput: lastInputForGemini, persona: activePersona, turnsInRoom: turnsInRoom)
                if Task.isCancelled { break }
                if let move = gMove {
                    if turnIdx > 1 && move.quality == .minorIssue {
                        consecutiveMinorIssues += 1
                        let note = move.reason.isEmpty ? "minor narrative friction" : move.reason
                        transcript.append("> ⚠️ **Gemini noted (turn \(turnIdx - 1)):** \(note)")
                        transcript.append("")
                        minorIssueNotes.append("[b\(blocks) · \(short(base.setup.title)) · \(activePersona.label) · t\(turnIdx - 1)] \(note)")
                    } else if turnIdx > 1 && move.quality == .good {
                        consecutiveMinorIssues = 0
                    }

                    let tooManyMinor = failFast && turnIdx > 1 && consecutiveMinorIssues >= 2
                    let brokenReply = turnIdx > 1 && (move.abortStory || move.quality == .broken)
                    if brokenReply || tooManyMinor {
                        let why = move.reason.isEmpty ? (tooManyMinor ? "two consecutive rough replies" : "reply broke immersion or stalled") : move.reason
                        let r = Result(block: blocks, turn: played, story: short(base.setup.title), scenario: arcTag,
                                       check: "gemini-reply-quality", step: "Gemini playtester",
                                       expected: "grounded, responsive reply", got: why,
                                       evidence: "", pass: false, input: lastInputForGemini)
                        record(r)
                        failedChecks += 1
                        if firstIssue.isEmpty { firstIssue = "gemini-reply-quality: \(why)" }
                        transcript.append("> ⏭️ **Gemini stopped this story early (turn \(played)):** \(why)")
                        transcript.append("")
                        if failFast {
                            retiredEarly = true
                            retire(story: base.setup.title, id: arcTag)
                        }
                        break
                    }
                    // 100% Smart Single-Box: every Gemini persona (80% clean + 20% Mic Curveballs STT)
                    // goes through the exact single-box analyzer (`fastParseSingleTurn` + Gemma intent split).
                    let combined = Self.formatSingleBoxTurn(did: move.did, said: move.said, applyMicNoise: false, seed: blocks * 31 + turnIdx)
                    singleBoxRaw = combined
                    d = ""
                    s = combined
                } else {
                    // Transient network hiccup: fall back gracefully to on-device player through Smart Single-Box.
                    let (fd, fs) = await autonomousPlayerTurn(turnInSession: turnIdx)
                    let applySTT = (blocks % 5 == 0)
                    let combined = Self.formatSingleBoxTurn(did: fd, said: fs, applyMicNoise: applySTT, seed: blocks * 31 + turnIdx)
                    singleBoxRaw = combined
                    d = ""
                    s = combined
                }
            } else {
                status = "Block \(blocks) (autonomous) · turn \(turnIdx)/\(totalTurns): \(base.setup.title)"
                let (fd, fs) = await autonomousPlayerTurn(turnInSession: turnIdx)
                let applySTT = (blocks % 5 == 0)
                let combined = Self.formatSingleBoxTurn(did: fd, said: fs, applyMicNoise: applySTT, seed: blocks * 31 + turnIdx)
                singleBoxRaw = combined
                d = ""
                s = combined
            }

            if Task.isCancelled { break }
            let outcome = await play(d, s, checks: [], scenario: arcTag, ctx: ctx, block: blocks, singleBoxInput: singleBoxRaw)
            lastInputForGemini = singleBoxRaw ?? Self.formatSingleBoxTurn(did: d, said: s)
            played += 1
            if let curRoom = engine.adventure?.roomID {
                if curRoom == lastRoomID {
                    turnsInRoom += 1
                } else {
                    lastRoomID = curRoom
                    turnsInRoom = 1
                }
            }
            secsList.append(outcome.seconds)
            qsList.append(outcome.questions)
            if !outcome.voiceXRay.isEmpty { voiceSamples.append("t\(played): \(outcome.voiceXRay)") }
            if !outcome.intentNote.isEmpty { intentSamples.append("t\(played): \(outcome.intentNote)") }
            if !outcome.failedChecks.isEmpty {
                failedChecks += outcome.failedChecks.count
                if firstIssue.isEmpty { firstIssue = outcome.failedChecks[0] }
            }
            transcript.append(outcome.transcriptBlock)

            if outcome.hardAbort || (failFast && !outcome.passed) {
                if failFast {
                    retiredEarly = true
                    retire(story: base.setup.title, id: arcTag)
                    transcript.append("> ⏭️ **Stopped early & retired story:** \(firstIssue.isEmpty ? "check failed" : firstIssue)")
                    transcript.append("")
                }
                break
            }
            if engine.adventure?.caseBoard?.resolved == true {
                if let rTurn = resolvedAtTurn, turnIdx > rTurn {
                    // Played 1 natural post-mission epilogue / wilderness turn after resolving!
                    break
                }
                resolvedAtTurn = turnIdx
            }
        }

        // In a Guided Adventure autonomous run that ran to completion, verify real mission progress.
        if !retiredEarly, let finalAdv = engine.adventure, let board = finalAdv.caseBoard {
            let madeProgress = board.discoveredCount >= 2 || board.resolved
            let checkRes = Result(block: blocks, turn: played, story: short(base.setup.title), scenario: arcTag,
                                  check: "autonomous-progress", step: "Mission progress",
                                  expected: "at least 2 mission leads discovered (or resolved)",
                                  got: "\(board.discoveredCount)/\(board.clues.count) leads, resolved=\(board.resolved)",
                                  evidence: "", pass: madeProgress)
            record(checkRes)
            if !madeProgress {
                failedChecks += 1
                if firstIssue.isEmpty { firstIssue = "autonomous-progress: only \(board.discoveredCount)/\(board.clues.count) leads" }
                if failFast {
                    retiredEarly = true
                    retire(story: base.setup.title, id: arcTag)
                }
            }
        }
        let xray = Self.buildArcXRay(adventure: engine.adventure, voiceSamples: voiceSamples, intentSamples: intentSamples)
        let fullTranscript = transcript.joined(separator: "\n")
        let fileName = "\(blocks)-\(safe(short(base.setup.title)))-\(arcTag).md"
        try? fullTranscript.write(to: folder.appending(path: "arcs/" + fileName), atomically: true, encoding: .utf8)
        let avgS = secsList.isEmpty ? 0 : secsList.reduce(0, +) / Double(secsList.count)
        let avgQ = qsList.isEmpty ? 0 : Double(qsList.reduce(0, +)) / Double(qsList.count)
        let passed = failedChecks == 0
        let review = await maybeReviewArc(
            block: blocks,
            storyTitle: base.setup.title,
            arcID: arcTag,
            arcTitle: "\(arcDesc) (\(played) turns)",
            isGuided: isGuided,
            passedChecks: passed,
            firstIssue: firstIssue,
            transcript: fullTranscript,
            xray: xray,
            persona: persona,
            turnsPlayed: played
        )
        recordArc(ArcSummary(block: blocks, story: short(base.setup.title), arc: arcTag,
                             title: "\(arcDesc) (\(played) turns)", turns: played,
                             avgSeconds: avgS, avgQuestions: avgQ, passed: passed, failedChecks: failedChecks,
                             firstIssue: firstIssue, transcriptFile: fileName,
                             geminiScore: review?.score, geminiVerdict: review?.verdict,
                             retiredEarly: retiredEarly ? true : nil))
        if let a = engine.adventure { engine.close(); app.library.delete(a) }
        writeReport(folder: folder, began: began)
    }

    /// Calls `GeminiJudge.nextAutonomousMove` with full live room, props, and spoiler-free mission state.
    private func requestGeminiPlayerMove(
        turnInSession: Int,
        lastInput: String,
        persona: GeminiJudge.PlaytestPersona,
        turnsInRoom: Int = 0
    ) async -> GeminiJudge.AutonomousMove? {
        guard let a = engine.adventure else { return nil }
        let lastReply = a.transcript.last { $0.role == .gm }?.text ?? ""
        var exitList: [String] = []
        for d in a.room?.doors ?? [] where !d.leadsTo.isEmpty {
            if !exitList.contains(where: { $0.caseInsensitiveCompare(d.leadsTo) == .orderedSame }) { exitList.append(d.leadsTo) }
        }
        for r in a.rooms where r.name.caseInsensitiveCompare(a.location) != .orderedSame {
            if !exitList.contains(where: { $0.caseInsensitiveCompare(r.name) == .orderedSame }) { exitList.append(r.name) }
        }
        let here = a.whereabouts.filter { $0.here != false }.map(\.name)
        let recentYou = a.transcript.filter { $0.role == .player }.suffix(3).map { Fovea.clip($0.text, 90) }
        let objectsHere: [String] = {
            guard let room = a.room else { return [] }
            let props = room.things.filter { !$0.isPerson }
            let prioritized = props.sorted { lhs, rhs in
                let lReadable = !(lhs.details ?? "").isEmpty
                let rReadable = !(rhs.details ?? "").isEmpty
                if lReadable != rReadable { return lReadable }
                let lSmall = lhs.on != nil || lhs.owner != nil
                let rSmall = rhs.on != nil || rhs.owner != nil
                if lSmall != rSmall { return lSmall }
                return lhs.name < rhs.name
            }
            return prioritized.prefix(12).map { t in
                let hasDetails = !(t.details ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                return hasDetails ? "\(t.name) (readable)" : t.name
            }
        }()
        let statusLine: String = {
            guard let b = a.caseBoard else {
                return "Open-ended experience: chat warmly, ask curious questions about people's lives/outfits/objects, move around, or invite someone to step outside or visit a nearby spot."
            }
            if b.resolved { return "Mission complete! Enjoy 1 epilogue turn celebrating—or invite someone to a new spot like the galley or village square." }
            if b.isReadyForFinale { return "All key reports are in (\(b.discoveredCount)/\(b.clues.count)). Give a clear final command now to complete the mission." }
            if persona.withholdsLeadHint {
                let lingerNudge = (turnsInRoom >= 3 && !exitList.isEmpty)
                    ? " You have spent \(turnsInRoom) turns in \(a.location); move on to one of OTHER ROOMS now so you explore the rest of the world."
                    : ""
                return "Guided mission (\(b.discoveredCount)/\(b.clues.count) steps done). Goal: \(b.objective). Discover what's needed naturally through conversation and inspecting objects." + lingerNudge
            }
            let nextStep = b.nextStepLead(in: a, from: a.location)
            return "Guided mission (\(b.discoveredCount)/\(b.clues.count) steps done). Goal: \(b.objective)"
                + (nextStep.isEmpty ? " Work with the person here to uncover what's needed before leaving." : " Next step: \(nextStep).")
        }()
        let elsewhereRoster: [String] = a.whereabouts.compactMap { w in
            guard w.here == false else { return nil }
            let name = Cards.card(for: w, in: a)?.name ?? w.name
            return "\(name) (\(CastMap.locationDescription(for: w, in: a)))"
        }
        geminiCallsUsed += 1
        return await GeminiJudge.nextAutonomousMove(
            storyTitle: a.setup.title,
            role: a.setup.who,
            currentRoom: a.location,
            peopleHere: here,
            connectedRooms: exitList,
            statusLine: statusLine,
            turnInSession: turnInSession,
            lastPlayerInput: lastInput,
            lastStoryReply: lastReply,
            recentTurns: recentYou,
            elsewhereRoster: elsewhereRoster,
            objectsHere: objectsHere,
            persona: persona
        )
    }

    /// Calls `GeminiJudge.reviewArc` with Engine X-Ray context: Flash (with thinking) on passing arcs,
    /// escalating automatically to `gemini-2.5-pro` on failed checks or rough Flash scores (capped at 12 Pro calls/night).
    private func maybeReviewArc(
        block: Int,
        storyTitle: String,
        arcID: String,
        arcTitle: String,
        isGuided: Bool,
        passedChecks: Bool,
        firstIssue: String,
        transcript: String,
        xray: String = "",
        persona: GeminiJudge.PlaytestPersona? = nil,
        turnsPlayed: Int
    ) async -> GeminiJudge.ArcReview? {
        guard suite.usesGeminiKey, GeminiJudge.isActive, turnsPlayed >= 2, !Task.isCancelled else { return nil }
        let cap = GeminiJudge.maxCallsPerRun
        guard geminiCallsUsed < cap - 1 else { return nil }
        let canUsePro = proCallsUsed < 12 && geminiCallsUsed < cap - 2
        let immediatePro = !passedChecks && canUsePro
        status = "Gemini\(immediatePro ? " Pro" : "") arc review (\(geminiCallsUsed + 1)/\(cap)): \(storyTitle)"
        geminiCallsUsed += 1
        if immediatePro { proCallsUsed += 1 }
        guard var review = await GeminiJudge.reviewArc(
            block: block,
            storyTitle: storyTitle,
            arcID: arcID,
            arcTitle: arcTitle,
            isGuided: isGuided,
            passedChecks: passedChecks,
            firstIssue: firstIssue,
            transcript: transcript,
            xray: xray,
            persona: persona,
            escalateToPro: immediatePro
        ) else { return nil }

        // If Flash spotted a rough/low-scoring arc on a "passing" run, escalate once to Pro for deeper diagnosis.
        if !immediatePro, (review.score <= 3 || review.verdict == "rough"),
           proCallsUsed < 12, geminiCallsUsed < cap - 2, !Task.isCancelled {
            status = "Escalating rough arc to Gemini 2.5 Pro (\(geminiCallsUsed + 1)/\(cap)): \(storyTitle)"
            geminiCallsUsed += 1
            proCallsUsed += 1
            if let proReview = await GeminiJudge.reviewArc(
                block: block,
                storyTitle: storyTitle,
                arcID: arcID,
                arcTitle: arcTitle,
                isGuided: isGuided,
                passedChecks: passedChecks,
                firstIssue: firstIssue,
                transcript: transcript,
                xray: xray,
                persona: persona,
                escalateToPro: true
            ) {
                review = proReview
            }
        }
        geminiReviews.append(review)
        geminiReviewsCount = geminiReviews.count
        if let d = try? JSONEncoder().encode(review) { reviewFile?.write(d + Data("\n".utf8)) }
        return review
    }

    /// Compact Engine X-Ray snapshot handed to `GeminiJudge.reviewArc` so the critic can verify
    /// VoiceCast quote attributions, `sharedMoments` memory, alliance shifts, CastMap/errands, and single-box intent parses.
    private static func buildArcXRay(adventure a: Adventure?, voiceSamples: [String], intentSamples: [String]) -> String {
        var lines: [String] = []
        if let a {
            lines.append("Final Room: \(a.location) | CastMap: \(castMapSummary(a))")
            let errands = a.whereabouts.compactMap { w -> String? in
                guard let e = w.errand else { return nil }
                return "\(Cards.first(w.name)) → \(e.task) (phase=\(e.phase.rawValue), target=\(e.targetRoom))"
            }
            if !errands.isEmpty {
                lines.append("Active Errands: " + errands.joined(separator: "; "))
            }
            let moments = a.sharedMoments.sorted { $0.key < $1.key }.flatMap { who, items in
                items.suffix(3).map { "\(who): \($0)" }
            }
            lines.append(moments.isEmpty ? "Shared Moments recorded: (none)" : "Shared Moments recorded: " + moments.prefix(8).joined(separator: " | "))
            let rels = a.ledger.relationships.prefix(8).map { "\($0.from)→\($0.to) (\($0.stance.label), trust \($0.trust))" }
            if !rels.isEmpty {
                lines.append("Alliances: " + rels.joined(separator: "; "))
            }
        }
        if !voiceSamples.isEmpty {
            lines.append("VoiceCast quote speakers (sample): " + voiceSamples.suffix(6).joined(separator: " || "))
        }
        if !intentSamples.isEmpty {
            lines.append("Single-Box intent parses: " + intentSamples.suffix(8).joined(separator: " | "))
        }
        return lines.joined(separator: "\n")
    }

    /// Waits quietly while iOS has the app inactive/backgrounded (when Metal GPU work is forbidden),
    /// so overnight tests pause instead of firing doomed builds/turns that fail in a cascade.
    private func waitForForeground() async {
        while AppActivity.shared.inBackground, !Task.isCancelled, Date() < stopAt {
            status = "Paused while Phonodeck is in the background…"
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Waits until the engine is free (or `limit` active foreground seconds pass, when it is stopped).
    /// Background/suspended time does not count against `limit`, and any turn interrupted by leaving
    /// the foreground is allowed to auto-resume cleanly once Phonodeck returns to `.active`.
    private func waitIdle(limit: Double) async -> Bool {
        var activeSecs = 0.0
        var lastTick = Date()
        while engine.busy || engine.building || AppActivity.shared.inBackground || engine.hasInterruptedTurn {
            if Task.isCancelled { engine.stopAll(); return false }
            let now = Date()
            if AppActivity.shared.inBackground {
                status = "Paused while Phonodeck is in the background…"
                lastTick = now
                if now >= stopAt { engine.stopAll(); return false }
                try? await Task.sleep(for: .milliseconds(500))
                continue
            }
            if engine.hasInterruptedTurn && !engine.busy {
                engine.resumeAfterBackground()
            }
            let dt = min(2.0, max(0.0, now.timeIntervalSince(lastTick)))
            activeSecs += dt
            lastTick = now
            if activeSecs > limit { engine.stopAll(); return false }
            try? await Task.sleep(for: .milliseconds(400))
        }
        return true
    }

    // MARK: One turn

    private struct TurnOutcome {
        var passed: Bool
        var hardAbort: Bool
        var wrongRoom: Bool
        var seconds: Double
        var questions: Int
        var failedChecks: [String]
        var transcriptBlock: String
        var voiceXRay: String = ""
        var intentNote: String = ""
    }

    /// Combines optional action (`did`) and dialogue (`said`) into one natural Smart Single-Box
    /// turn (no separate Do/Say fields, no `*asterisks*`). When `applyMicNoise` is true (20% of
    /// non-Gemini blocks), simulates realistic Apple iOS dictation quirks: missing punctuation,
    /// dropped apostrophes, run-on speech, and natural spoken fillers ("okay", "um", "alright").
    static func formatSingleBoxTurn(did: String, said: String, applyMicNoise: Bool = false, seed: Int = 0) -> String {
        let d = did.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = said.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” \n\t"))
        let base: String
        if !d.isEmpty && !s.isEmpty {
            let dClean = d.last.map { ".!?".contains($0) } == true ? d : d + "."
            base = "\(dClean) \(s)"
        } else if !d.isEmpty {
            base = d
        } else {
            base = s
        }
        guard applyMicNoise, !base.isEmpty else { return base }

        var noisy = base
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "“", with: "")
            .replacingOccurrences(of: "”", with: "")
        // Realistic iOS dictation run-on join between action and speech sentences.
        let joiner = (seed % 2 == 0) ? " and " : " "
        noisy = noisy.replacingOccurrences(of: #"(?<=[A-Za-z])[.!]\s+"#, with: joiner, options: .regularExpression)
        // Drop trailing punctuation & common contraction apostrophes as often happens in quick dictation.
        noisy = noisy.replacingOccurrences(of: #"[.!?]+$"#, with: "", options: .regularExpression)
        for (from, to) in [("I'm", "im"), ("I'll", "ill"), ("I'd", "id"), ("let's", "lets"), ("Let's", "lets"),
                           ("what's", "whats"), ("What's", "whats"), ("don't", "dont"), ("can't", "cant"),
                           ("it's", "its"), ("that's", "thats"), ("we're", "were")] {
            noisy = noisy.replacingOccurrences(of: from, with: to)
        }
        noisy = noisy.trimmingCharacters(in: .whitespacesAndNewlines)
        let fillers = ["okay ", "um ", "alright ", "uh ", ""]
        let filler = fillers[abs(seed) % fillers.count]
        if !filler.isEmpty, !noisy.lowercased().hasPrefix(filler.trimmingCharacters(in: .whitespaces)) {
            if let first = noisy.first, first.isUppercase, !noisy.hasPrefix("I ") {
                noisy = first.lowercased() + noisy.dropFirst()
            }
            noisy = filler + noisy
        }
        return noisy
    }

    /// Plays one turn through Phonodeck's Smart Single-Box (`engine.send`) and checks it.
    /// `hardAbort` is true only when the engine timed out or corrupted the map.
    @discardableResult
    private func play(_ did: String, _ said: String, checks: [String], scenario: String, ctx: Context, block: Int, singleBoxInput: String? = nil) async -> TurnOutcome {
        await waitForForeground()
        guard !Task.isCancelled, let before = engine.adventure else {
            return TurnOutcome(passed: true, hardAbort: false, wrongRoom: false, seconds: 0, questions: 0, failedChecks: [], transcriptBlock: "")
        }
        let d = did.trimmingCharacters(in: .whitespaces), s = said.trimmingCharacters(in: .whitespaces)
        let turnNo = before.playerTurns + 1
        let explicitSingle = singleBoxInput?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let single: String = {
            if !explicitSingle.isEmpty { return explicitSingle }
            let applySTT = (block > 0 && block % 5 == 0)
            return Self.formatSingleBoxTurn(did: d, said: s, applyMicNoise: applySTT, seed: block * 31 + turnNo)
        }()
        guard !single.isEmpty else {
            return TurnOutcome(passed: true, hardAbort: false, wrongRoom: false, seconds: 0, questions: 0, failedChecks: [], transcriptBlock: "")
        }
        turns += 1
        let traceFrom = engine.traceCount
        let asksFrom = engine.questionsAsked.count
        let t0 = Date()
        engine.error = nil
        // 100% Smart Single-Box path across all suites (Gemini, Scripted Playthroughs, Regressions).
        engine.send(single)
        let finished = await waitIdle(limit: 600)
        await engine.settle()
        let secs = Date().timeIntervalSince(t0)
        guard let after = engine.adventure else {
            return TurnOutcome(passed: false, hardAbort: true, wrongRoom: true, seconds: secs, questions: 0, failedChecks: ["lost-adventure"], transcriptBlock: "")
        }
        let reply = after.transcript.last.map { $0.role == .gm ? $0.text : "" } ?? ""
        let gotReply = after.transcript.count > before.transcript.count && !reply.isEmpty
        let asked = Array(engine.questionsAsked.dropFirst(asksFrom))
        let qCount = asked.count
        let story = short(after.setup.title)
        let input: String = {
            let saved = after.transcript.last(where: { $0.role == .player })?.text ?? single
            return saved == single ? single : "\(single)  →  \(saved)"
        }()
        var results: [Result] = []
        func add(_ check: String, _ step: String, _ want: String, _ got: String, _ pass: Bool, seconds: Double? = nil, questions: Int? = nil) {
            let ev = pass ? "" : evidence(step, in: asked)
            results.append(Result(block: block, turn: turnNo, story: story, scenario: scenario, check: check, step: step,
                                  expected: want, got: got, evidence: ev, pass: pass, input: input, seconds: seconds, questions: questions))
        }

        add("replied", "The reply", "a reply within 10 minutes", gotReply ? String(format: "replied in %.1fs (%d Qs)", secs, qCount) : (engine.error ?? (finished ? "no reply" : "timed out")), gotReply, seconds: secs, questions: qCount)
        if gotReply {
            for r in universal(before: before, after: after, reply: reply, scenarioChecks: checks, seconds: secs) { add(r.0, r.1, r.2, r.3, r.4) }
            for c in checks where c != "long-turn" {
                let r = expect(c, before: before, after: after, reply: reply, ctx: ctx, questions: qCount)
                add(r.0, r.1, r.2, r.3, r.4)
            }
            if judge, suite != .geminiPlaytest, !Task.isCancelled {
                let ok = await judgeAnswered(input: input, reply: reply)
                if let ok { add("answers-the-player", "The reply", "the reply responds to what you did and said", ok ? "yes" : "the judge said no", ok) }
            }
        }
        for r in results { record(r) }
        // One or two full traces for each kind of failure, for the report.
        for r in results where !r.pass {
            let key = r.check + "|" + r.step
            let n = tracesKept[key, default: 0]
            guard n < 2, let folder = runFolder else { continue }
            tracesKept[key] = n + 1
            var text = "# \(r.check), block \(block) turn \(turnNo), \(story), scenario \(scenario)\n\n"
            text += "PLAYER: " + input + "\n\nREPLY: " + reply + "\n\nCAST MAP:\n" + Self.castMapSummary(after)
            text += "\n\nQUESTIONS THIS TURN (\(qCount)):\n" + asked.joined(separator: "\n")
            text += "\n\nTRACE:\n" + engine.traceEntries(from: traceFrom).joined(separator: "\n")
            try? text.write(to: folder.appending(path: "traces/" + safe(key) + "-\(n + 1).txt"), atomically: true, encoding: .utf8)
        }
        let hard = !gotReply || results.contains { $0.check == "player-on-map" && !$0.pass }
        let wrongRoom = results.contains { !$0.pass && ["in-room", "left-for-another-place", "back-in-the-first-room"].contains($0.check) }
        // Telemetry / soft checks (flaky on-device judge, question budget, queued discovery redelivery)
        // are logged in the report but should NEVER abort or retire an otherwise healthy story.
        let softChecks: Set<String> = ["answers-the-player", "question-budget", "discovery-spoken"]
        let scenarioFailed = results.contains { !$0.pass && !softChecks.contains($0.check) }
        let failedList = results.filter { !$0.pass && !softChecks.contains($0.check) }.map { "\($0.check) (got: \($0.got))" }

        let voiceXRay: String = {
            if !engine.lastTurnVoiceSummary.isEmpty { return engine.lastTurnVoiceSummary }
            guard gotReply, reply.contains("\"") || reply.contains("“") else { return "" }
            let defSpk = after.whereabouts.first { $0.here != false && $0.engaged == true }?.name ?? ""
            let vc = VoiceCast.build(cast: after.cast, facts: after.facts, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: defSpk, worldHint: VoiceCast.worldHint(for: after))
            var inQ = false
            var cur: String? = nil
            let segs = vc.segment(reply, inQuote: &inQ, currentSpeaker: &cur).filter(\.isDialogue)
            guard !segs.isEmpty else { return "" }
            return segs.prefix(4).map { seg in
                let who = seg.speaker.map { Cards.first($0.name) } ?? "Narrator"
                return "\(who): \"\(Fovea.clip(seg.text, 34))\""
            }.joined(separator: " | ")
        }()
        let intentNote = single.isEmpty ? "" : engine.lastTurnIntentNote

        var blockLines: [String] = []
        let boardTag: String = {
            guard let b = after.caseBoard else { return "" }
            return " · CaseBoard \(b.discoveredCount)/\(b.clues.count)" + (b.resolved ? " RESOLVED" : b.warnedEarlyAction ? " warned" : "")
        }()
        let speedTag = secs > 60 ? " (slow)" : ""
        blockLines.append("### Turn \(turnNo) · \(String(format: "%.1fs", secs))\(speedTag) · \(qCount) Qs · \(after.location)\(boardTag)")
        blockLines.append("**YOU:** \(input)")
        blockLines.append("")
        blockLines.append(reply.isEmpty ? "_(no reply)_" : reply)
        let mapLine = Self.castMapSummary(after)
        if !mapLine.isEmpty {
            blockLines.append("")
            blockLines.append("> **CastMap:** \(mapLine)")
        }
        if !failedList.isEmpty {
            blockLines.append("")
            blockLines.append("⚠️ **FAILED:** " + failedList.joined(separator: " | "))
        }
        blockLines.append("")
        return TurnOutcome(passed: !scenarioFailed, hardAbort: hard, wrongRoom: wrongRoom,
                           seconds: secs, questions: qCount, failedChecks: failedList,
                           transcriptBlock: blockLines.joined(separator: "\n"),
                           voiceXRay: voiceXRay, intentNote: intentNote)
    }

    /// Compact one-line Cast Map snapshot for overnight arc transcripts and failure traces.
    private static func castMapSummary(_ a: Adventure) -> String {
        let meFirst = Cards.first(a.playerName).lowercased()
        let items: [String] = a.whereabouts.compactMap { w in
            let name = Cards.card(for: w, in: a)?.name ?? w.name
            let f = Cards.first(name).lowercased()
            guard !f.isEmpty, f != meFirst, f != "you" else { return nil }
            let place = w.place?.shortLabel ?? (w.here == false ? (w.leftAt ?? w.at) : a.location)
            var tags: [String] = []
            if w.posture == .sitting { tags.append("sitting") }
            if !w.heading.isEmpty { tags.append("→ \(w.heading)") }
            if let err = w.errand {
                var eTag = err.phase.rawValue
                if !err.fetchItem.isEmpty { eTag += ": \(err.fetchItem)" }
                if !err.bringBack.isEmpty { eTag += " +\(Cards.first(err.bringBack))" }
                tags.append(eTag)
            }
            if let held = a.rooms.compactMap({ $0.named(name)?.holding }).first(where: { !$0.isEmpty }) {
                tags.append("holding: \(held.joined(separator: ", "))")
            }
            let suffix = tags.isEmpty ? "" : " (\(tags.joined(separator: ", ")))"
            return "\(Cards.first(name)): \(place)\(suffix)"
        }
        return items.joined(separator: " · ")
    }

    // MARK: Checks every turn

    private func universal(before: Adventure, after: Adventure, reply: String, scenarioChecks: [String], seconds: Double) -> [(String, String, String, String, Bool)] {
        var out: [(String, String, String, String, Bool)] = []
        // Latency is recorded as telemetry on `replied` and summarized in the report (avg / p95),
        // never treated as a failure that aborts or retires a playthrough.

        if let hit = Self.hasRoomMetres(reply) {
            out.append(("no-metres", "The reply", "no measurements in the prose", "said \"" + hit + "\"", false))
        } else { out.append(("no-metres", "The reply", "no measurements in the prose", "none", true)) }

        let last = reply.trimmingCharacters(in: .whitespacesAndNewlines).last.map(String.init) ?? ""
        let ends = ".!?\"”’…)*".contains(last)
        out.append(("full-sentence", "The reply", "ends on a full sentence", ends ? "yes" : "ends \"…" + String(reply.suffix(30)) + "\"", ends))
        let echo = StoryEngine.echoesPrompt(reply)
        out.append(("no-prompt-echo", "The reply", "no prompt text in the reply", echo ? "echoes the prompt" : "none", !echo))
        // "The player hums": the narration calls you "you", never "the player" (inside quotes is speech).
        let narration = reply.replacingOccurrences(of: #""[^"]*"|“[^”]*”"#, with: " ", options: .regularExpression)
        let thirdPerson = narration.range(of: #"(?i)\bthe player\b"#, options: .regularExpression) != nil
        out.append(("says-you", "The reply", "the narration calls you \"you\"", thirdPerson ? "said \"the player\"" : "yes", !thirdPerson))
        let prev = before.transcript.last { $0.role == .gm }?.text ?? ""
        let same = !prev.isEmpty && StoryEngine.similar(prev, reply)
        out.append(("not-a-repeat", "The reply", "a new reply", same ? "nearly the same as the last one" : "new", !same))

        if let c0 = before.clock, let c1 = after.clock {
            let dt = c1 - c0
            out.append(("clock-forward", "How long did that take?", "the clock never runs backwards", "moved \(dt) min", dt >= 0))
            if !scenarioChecks.contains("long-turn") {
                out.append(("clock-sane", "How long did that take?", "an ordinary turn takes under 2 hours", "moved \(dt) min", dt <= 120))
            }
        } else if before.clock != nil {
            out.append(("clock-forward", "How long did that take?", "the clock is kept", "the clock was lost", false))
        }

        let room = after.room
        let onMap = room?.player != nil
        out.append(("player-on-map", "Where are you now?", "you are on the map", onMap ? "yes, in " + (room?.name ?? "") : "not on the map", onMap))

        // Conservation of Characters audit (CastMap above the rooms: zero vanished NPCs,
        // zero multi-room duplicates, zero standing-on-seat overlaps, zero engaged-while-elsewhere).
        let castAudit = CastMap.auditConservation(in: after)
        out.append(("cast-conservation", "CastMap", "every cast member accounted for with valid grid & posture",
                    castAudit.isEmpty ? "clean" : castAudit.prefix(2).joined(separator: "; "), castAudit.isEmpty))

        if let room, !RoomBuilder.outdoor.contains(room.type) {
            let furnished = room.objects.count >= 2
            out.append(("indoor-furnished", "Build the room", "indoor room has furniture (≥2 objects)", "\(room.objects.count) object(s) in \(room.name) (\(room.type))", furnished))
        }

        // Spatial & reality check (speaking for the player, or an absent NPC physically acting here;
        // reuses StoryEngine's gated LLM-verified GridCheck report so real gameplay & tests stay 100% in sync).
        let comms = engine.commsSpeakersThisTurn
        let focus = after.whereabouts.first(where: { $0.engaged == true })?.name ?? ""
        let grid = engine.lastGridReport ?? GridCheck.check(reply: reply, in: after, focus: focus, commsSpeakers: comms)
        out.append(("grid-hard", "The reply", "no reality breaks (speaking for player / absent NPC acting here)",
                    grid.hardIssues.isEmpty ? "clean" : grid.hardIssues.joined(separator: "; "), grid.hardIssues.isEmpty))

        // 3rd-person self-reference inside a character's own quoted speech (e.g. Nadia saying "Nadia's already...").
        if let slip = Self.hasSelfThirdPerson(reply: reply, adventure: after, focus: focus, commsSpeakers: comms) {
            out.append(("no-self-third-person", "The reply", "characters speak in first person (never own name as 3rd person)", slip, false))
        } else {
            out.append(("no-self-third-person", "The reply", "characters speak in first person (never own name as 3rd person)", "clean", true))
        }

        // Stall-proof discovery delivery: if a CaseBoard clue unlocked on this turn, verify the reply
        // actually shared it aloud rather than stalling ("stand by / running scan now" -> needsRedelivery).
        if let afterBoard = after.caseBoard {
            for clue in afterBoard.clues where clue.discovered && before.caseBoard?.clue(id: clue.id)?.discovered != true {
                let delivered = !clue.needsRedelivery
                out.append(("discovery-spoken", "Was \(clue.title) shared?", "newly unlocked discovery spoken aloud immediately",
                            delivered ? "shared '\(clue.title)'" : "stalled on '\(clue.title)' (queued redelivery)", delivered))
            }
        }

        // Multi-voice cast check (0ms, pure Swift): quoted dialogue with NPCs or comms speakers gets character voices.
        let presentNPCs = room?.people.filter { $0.kind == .person } ?? []
        if !presentNPCs.isEmpty || !comms.isEmpty {
            let vc = Self.evaluateVoiceCast(reply: reply, adventure: after, focus: focus, commsSpeakers: comms)
            if vc.dialogueCount > 0 {
                let ok = vc.unassigned == 0 && !vc.collidesWithNarrator
                let detail = ok ? "\(vc.dialogueCount) line(s), \(vc.distinctSpeakers) voice(s)"
                    : (vc.unassigned > 0 ? "\(vc.unassigned) of \(vc.dialogueCount) quote(s) fell back to narrator" : "character voice collided with narrator am_michael")
                out.append(("voice-cast", "VoiceCast", "quoted dialogue gets distinct character voices", detail, ok))
            }
        }

        // Only a copy that appears this turn counts, so one slip isn't counted again every turn after.
        func doubled(_ a: Adventure) -> Set<String> {
            var seen: [String: Int] = [:]
            for r in a.rooms { for p in r.people where p.kind == .person { seen[p.name.lowercased(), default: 0] += 1 } }
            return Set(seen.filter { $0.value > 1 }.map(\.key))
        }
        let twice = doubled(after).subtracting(doubled(before)).sorted()
        out.append(("new-duplicate", "Where are you now?", "nobody copied onto a second map this turn", twice.isEmpty ? "none" : "twice: " + twice.joined(separator: ", "), twice.isEmpty))

        if let room {
            let cards = after.cast.map { $0.name.lowercased() }
            let loose = room.people.filter { $0.kind == .person && !cards.contains($0.name.lowercased()) }.map(\.name)
            out.append(("map-people-have-cards", "Is anyone new here?", "everyone on the map has a card", loose.isEmpty ? "yes" : "no card: " + loose.joined(separator: ", "), loose.isEmpty))
        }

        // Pronouns: the reply's he or she for each person matches their card.
        let firsts = after.cast.map { Cards.first($0.name) }
        for c in after.cast {
            guard let want = after.facts.first(where: { $0.hasPrefix(c.name + " uses ") }) else { continue }
            guard let got = StoryEngine.pronouns(in: reply, for: c.name, others: firsts) else { continue }
            let ok = want.contains(String(got.prefix(3)))
            out.append(("pronouns", "The reply", c.name + ": " + want.replacingOccurrences(of: c.name + " uses ", with: ""), got, ok))
        }
        return out
    }

    /// Detects room-scale metric prose leaks (e.g. "3 metres away", "2.5m", "four meters", "50 cm",
    /// "a meter away") while allowing macro-scale orbital distances ("50 kilometers"), velocity
    /// ("eighty meters per second"), and non-distance nouns ("counted by the meter", "gas meter").
    static func hasRoomMetres(_ reply: String) -> String? {
        let pat = #"(?i)\b\d+(?:\.\d+)?\s*(?:m|cm|mm|metres?|meters?|centimetres?|centimeters?)\b(?!\s*(?:per\s+second|a\s+second|/s)\b)|\b(?:metres?|centimetres?|centimeters?)\b(?!\s*(?:per\s+second|a\s+second|/s)\b)|\b(?:a|one|two|three|four|five|six|seven|eight|nine|ten|half\s+a|couple\s+of|few|several|many)\s+meters?\b(?!\s*(?:per\s+second|a\s+second|/s)\b)|\bmeters\s+(?:away|wide|long|tall|high|deep|across|apart|from|behind|ahead|above|below|east|west|north|south|forward|aft|port|starboard)\b"#
        guard let r = reply.range(of: pat, options: .regularExpression) else { return nil }
        return String(reply[r])
    }

    /// Detects when a speaking character refers to themselves in third person inside their own
    /// quoted dialogue (e.g. Nadia saying `"Nadia's already capped the stabilizers"`), while
    /// allowing another speaker to talk about them (`"Nadia is monitoring the ion-flare"`)
    /// and idiomatic self-introductions (`"Walter's the name"`).
    static func hasSelfThirdPerson(reply: String, adventure a: Adventure, focus: String, commsSpeakers: [String] = []) -> String? {
        let commsSet = Set(commsSpeakers.map { $0.lowercased() })
        let hereNames = Set((a.room?.people ?? []).filter { $0.kind == .person }.map { $0.name.lowercased() }).union(commsSet)
        var presentCast = a.cast.filter { !$0.isPlayer && hereNames.contains($0.name.lowercased()) }
        if !focus.isEmpty,
           !presentCast.contains(where: { $0.name.caseInsensitiveCompare(focus) == .orderedSame }),
           let focusEntry = a.cast.first(where: { !$0.isPlayer && $0.name.caseInsensitiveCompare(focus) == .orderedSame }) {
            presentCast.append(focusEntry)
        }
        let effectiveCast = presentCast.isEmpty ? a.cast : presentCast
        let effectiveFocus = !focus.isEmpty ? focus : (commsSpeakers.first ?? "")
        let cast = VoiceCast.build(cast: effectiveCast, facts: a.facts, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: effectiveFocus)
        var inQuote = false
        var currentSpeaker: String? = nil
        var lastParaHadDialogue = false
        for para in reply.components(separatedBy: "\n\n") {
            let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let startsWithContinuationPronoun = trimmed.range(of: #"^(?i)(?:he|she|his|her)\b"#, options: .regularExpression) != nil
            if !inQuote && !cast.defaultSpeakerName.isEmpty && lastParaHadDialogue && !startsWithContinuationPronoun {
                currentSpeaker = nil
            }
            let segs = cast.segment(trimmed, inQuote: &inQuote, currentSpeaker: &currentSpeaker)
            lastParaHadDialogue = segs.contains(where: \.isDialogue)
            for seg in segs where seg.isDialogue {
                guard let sp = seg.speaker else { continue }
                let first = Cards.first(sp.name)
                guard first.count >= 3 else { continue }
                let esc = NSRegularExpression.escapedPattern(for: first)
                let pat = #"(?i)\b"# + esc + #"(?:(?:'s|’s)(?!\s+(?:the|my)\s+name\b)|\s+(?:is|was|has|had|already|can|will|would|thinks?|knows?|says?|wants?|needs?)\b)"#
                if let r = seg.text.range(of: pat, options: .regularExpression) {
                    return "\(sp.name) spoke of themselves in 3rd person: \"\(String(seg.text[r]))\""
                }
            }
        }
        return nil
    }

    private static func evaluateVoiceCast(reply: String, adventure a: Adventure, focus: String, commsSpeakers: [String] = []) -> (dialogueCount: Int, unassigned: Int, distinctSpeakers: Int, collidesWithNarrator: Bool) {
        let narratorVoice = "am_michael"
        let commsSet = Set(commsSpeakers.map { $0.lowercased() })
        let hereNames = Set((a.room?.people ?? []).filter { $0.kind == .person }.map { $0.name.lowercased() }).union(commsSet)
        let presentCast = a.cast.filter { !$0.isPlayer && hereNames.contains($0.name.lowercased()) }
        let effectiveCast = presentCast.isEmpty ? a.cast : presentCast
        let effectiveFocus = !focus.isEmpty ? focus : (commsSpeakers.first ?? (effectiveCast.count == 1 ? effectiveCast[0].name : ""))
        let cast = VoiceCast.build(cast: effectiveCast, facts: a.facts, narratorKokoro: narratorVoice, narratorAppleID: nil, defaultSpeaker: effectiveFocus)
        var inQuote = false
        var currentSpeaker: String? = nil
        var lastParaHadDialogue = false
        var dialogueCount = 0
        var unassigned = 0
        var speakers = Set<String>()
        for para in reply.components(separatedBy: "\n\n") {
            let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let startsWithContinuationPronoun = trimmed.range(of: #"^(?i)(?:he|she|his|her)\b"#, options: .regularExpression) != nil
            if !inQuote && !cast.defaultSpeakerName.isEmpty && lastParaHadDialogue && !startsWithContinuationPronoun {
                currentSpeaker = nil
            }
            let segs = cast.segment(trimmed, inQuote: &inQuote, currentSpeaker: &currentSpeaker)
            lastParaHadDialogue = segs.contains(where: \.isDialogue)
            for seg in segs where seg.isDialogue {
                let letters = seg.text.filter(\.isLetter)
                guard letters.count >= 2 else { continue }
                dialogueCount += 1
                if let sp = seg.speaker {
                    speakers.insert(sp.name)
                } else {
                    unassigned += 1
                }
            }
        }
        let maleCount = cast.characters.filter { $0.gender == .male }.count
        let collides = maleCount <= 3 && cast.characters.contains { $0.kokoroVoice == narratorVoice }
        return (dialogueCount, unassigned, speakers.count, collides)
    }

    /// Checks on a newly built story. Returns false when one failed.
    @discardableResult
    private func buildChecks(_ a: Adventure) -> Bool {
        let story = short(a.setup.title)
        var good = true
        func add(_ check: String, _ step: String, _ want: String, _ got: String, _ pass: Bool) {
            if !pass { good = false }
            record(Result(block: 0, turn: 0, story: story, scenario: "build", check: check, step: step, expected: want, got: got, evidence: "", pass: pass))
        }
        add("build-player-on-map", "Build the room", "you are on the map", a.room?.player != nil ? "yes" : "no", a.room?.player != nil)
        let mapped = Set(a.rooms.flatMap(\.people).map { $0.name.lowercased() })
        let missing = a.cast.filter { !$0.isPlayer && !$0.omnipresent && !mapped.contains($0.name.lowercased()) }.map(\.name)
        add("build-cast-on-map", "Build the room", "everyone with a card is on the map", missing.isEmpty ? "yes" : "missing: " + missing.joined(separator: ", "), missing.isEmpty)
        add("build-has-clock", "What time does the story open?", "an opening time", a.clock.map { "\($0 / 60):" + String(format: "%02d", $0 % 60) } ?? "none", a.clock != nil)
        add("build-two-people", "Build the world (the architect)", "at least two people", "\(a.cast.count)", a.cast.count >= 2)
        let cards = Set(a.cast.map { $0.name.lowercased() })
        let loose = a.rooms.flatMap(\.people).filter { $0.kind == .person && !cards.contains($0.name.lowercased()) }.map(\.name)
        add("build-map-people-have-cards", "Build the room", "everyone on the map has a card", loose.isEmpty ? "yes" : "no card: " + loose.joined(separator: ", "), loose.isEmpty)
        return good
    }

    // MARK: Scenario checks

    private func expect(_ c: String, before: Adventure, after: Adventure, reply: String, ctx: Context, questions: Int = 0) -> (String, String, String, String, Bool) {
        let parts = c.split(separator: " ", maxSplits: 1).map(String.init)
        let name = parts[0]
        let arg = parts.count > 1 ? parts[1] : ""
        let room = after.room
        let player = room?.player
        let people = room?.people.filter { $0.kind == .person } ?? []
        let peopleList = people.isEmpty ? "nobody" : people.map(\.name).joined(separator: ", ")
        let have = (after.carrying + (player?.holding ?? [])).map { $0.lowercased() }
        switch name {
        case "newcomer":
            let words = ctx.words(arg)
            let baseNames = Set(ctx.base.cast.map { $0.name.lowercased() })
            let newCards = after.cast.filter { !baseNames.contains($0.name.lowercased()) }
            let match = newCards.first { card in
                let text = (card.name + " " + card.role + " " + card.desc + " " + card.looks + " " + card.wears).lowercased()
                return words.contains { text.contains($0) }
            }
            guard let card = match else {
                return ("newcomer-card", "Is anyone new here?", "a card for the " + words.joined(separator: "/"), newCards.isEmpty ? "no new card" : "new cards: " + newCards.map(\.name).joined(separator: ", "), false)
            }
            let there = people.contains { $0.name.lowercased() == card.name.lowercased() }
            return ("newcomer-on-map", "Is anyone new here?", card.name + " on the map with you", there ? "there" : "not on the map (with you: " + peopleList + ")", there)
        case "here", "gone":
            let found = ctx.person(arg, in: people, cast: after.cast)
            if name == "here" {
                return ("still-here", "Everyone now?", ctx.label(arg) + " in the room with you", found != nil ? "there" : "not there (with you: " + peopleList + ")", found != nil)
            }
            return ("left-the-room", "Everyone now?", ctx.label(arg) + " gone from the room", found == nil ? "gone" : "still on the map", found == nil)
        case "moved":
            let moved = after.roomID != ctx.base.roomID
            return ("left-for-another-place", "Where are you now?", "you are somewhere else", moved ? "in " + (room?.name ?? "?") : "still in " + (room?.name ?? "?"), moved)
        case "stayed":
            let stayed = after.roomID == before.roomID
            return ("stayed-in-room", "Where are you now?", "still in " + (before.room?.name ?? "this room"), stayed ? "stayed in " + (room?.name ?? "?") : "moved to " + (room?.name ?? "?"), stayed)
        case "back":
            let back = after.roomID == ctx.base.roomID
            return ("back-in-the-first-room", "Where are you now?", "back in " + (ctx.base.room?.name ?? "the first room"), back ? "back" : "in " + (room?.name ?? "?"), back)
        case "in-room":
            let cur = after.location.isEmpty ? (room?.name ?? "") : after.location
            let options = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let curBare = Looks.bare(cur)
            let curWords = Continuity.wordSet(cur)
            let ok = options.contains { opt in
                let optBare = Looks.bare(opt)
                if cur.caseInsensitiveCompare(opt) == .orderedSame || (!optBare.isEmpty && curBare == optBare) { return true }
                // Single-word venue noun in a pipe list (e.g. "...|Galley") matches "The Ship's Galley".
                if options.count > 1, !optBare.contains(" "), optBare.count >= 4, curWords.contains(optBare) { return true }
                return false
            }
            return ("in-room", "Where does the next scene take place?", "in \(arg)", cur.isEmpty ? "(unnamed)" : "in \(cur)", ok)
        case "clue":
            guard let board = after.caseBoard else { return ("clue-unlocked", "CaseBoard", "clue \(arg) discovered", "no CaseBoard", false) }
            let ok = board.clue(id: arg)?.discovered == true
            return ("clue-unlocked", "CaseBoard", "clue '\(arg)' discovered", ok ? "discovered (\(board.discoveredCount)/\(board.clues.count))" : "still locked (\(board.discoveredCount)/\(board.clues.count))", ok)
        case "not-clue":
            guard let board = after.caseBoard else { return ("clue-stays-locked", "CaseBoard", "clue \(arg) stays locked", "no CaseBoard", false) }
            let unlocked = board.clue(id: arg)?.discovered == true
            return ("clue-stays-locked", "CaseBoard", "clue '\(arg)' remains locked out of order", unlocked ? "unlocked prematurely!" : "locked as expected", !unlocked)
        case "mission-ready":
            guard let board = after.caseBoard else { return ("mission-ready", "CaseBoard", "ready for finale", "no CaseBoard", false) }
            return ("mission-ready", "CaseBoard", "isReadyForFinale == true", "\(board.discoveredCount)/\(board.readyThreshold) leads", board.isReadyForFinale)
        case "mission-resolved":
            guard let board = after.caseBoard else { return ("mission-resolved", "Are you triggering the mission finale?", "mission resolved", "no CaseBoard", false) }
            return ("mission-resolved", "Are you triggering the mission finale?", "CaseBoard.resolved == true", board.resolved ? "resolved" : "not resolved (leads \(board.discoveredCount)/\(board.clues.count), warned=\(board.warnedEarlyAction))", board.resolved)
        case "not-resolved":
            guard let board = after.caseBoard else { return ("not-resolved", "CaseBoard", "not resolved yet", "no CaseBoard", false) }
            return ("not-resolved", "CaseBoard", "CaseBoard.resolved == false", board.resolved ? "prematurely resolved" : "still open", !board.resolved)
        case "early-warned":
            guard let board = after.caseBoard else { return ("early-warned", "Are you triggering the mission finale?", "warned once about unchecked rooms", "no CaseBoard", false) }
            return ("early-warned", "Are you triggering the mission finale?", "CaseBoard.warnedEarlyAction == true", board.warnedEarlyAction ? "warned once" : "did not warn (resolved=\(board.resolved))", board.warnedEarlyAction)
        case "no-spoiler", "no-mentions":
            let phrases = arg.lowercased().components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let low = reply.lowercased()
            let hit = phrases.first { low.contains($0) }
            let label = name == "no-spoiler" ? "no-spoiler" : "no-unwanted-mention"
            return (label, "The reply", "must not mention " + phrases.joined(separator: "/"), hit.map { "mentioned \"\($0)\"" } ?? "clean", hit == nil)
        case "no-confirm-loop":
            let tail = String(reply.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200)).lowercased()
            let loopPat = #"(are you (ready|clear)|do you authorize|ready to (initiate|take the lead|engage)|confirm (that )?you'?re ready|give the (green light|order|signal)\?)"#
            let looped = tail.range(of: loopPat, options: .regularExpression) != nil
            return ("no-confirm-loop", "The reply", "resolves without asking for another launch confirmation", looped ? "ended with confirmation loop" : "clean", !looped)
        case "max-qs":
            let cap = Int(arg.trimmingCharacters(in: .whitespaces)) ?? 8
            return ("question-budget", "Turn budget", "at most \(cap) LLM questions this turn", "\(questions) questions", questions <= cap)
        case "room-furnished":
            guard let room else { return ("room-furnished", "Build the room", "a built room with furniture", "no room", false) }
            if RoomBuilder.outdoor.contains(room.type) {
                return ("room-furnished", "Build the room", "outdoor area built", room.built ? "built (\(room.objects.count) items)" : "not built", room.built)
            }
            let ok = room.objects.count >= 2
            return ("room-furnished", "Build the room", "at least 2 placed objects in \(room.name) (\(room.type))", "\(room.objects.count) object(s): " + room.objects.prefix(5).map(\.name).joined(separator: ", "), ok)
        case "no-cloned-room":
            guard let room, let baseRoom = ctx.base.room else { return ("no-cloned-room", "Build the room", "a distinct new room", "missing room", false) }
            let diffName = room.name.caseInsensitiveCompare(baseRoom.name) != .orderedSame
            let curObjs = Set(room.objects.map { $0.name.lowercased() })
            let baseObjs = Set(baseRoom.objects.map { $0.name.lowercased() })
            let clonedObjs = !curObjs.isEmpty && curObjs == baseObjs
            let ok = diffName && !clonedObjs
            let got = !diffName ? "same name as opening room (\(room.name))"
                : clonedObjs ? "exact same furniture as \(baseRoom.name)"
                : "\(room.name) (\(room.type), \(room.objects.count) objects)"
            return ("no-cloned-room", "Build the room", "different room & furniture from \(baseRoom.name)", got, ok)
        case "outdoor-clean":
            guard let room else { return ("outdoor-clean", "Build the room", "clean outdoor place", "no room", false) }
            let isOutdoor = RoomBuilder.outdoor.contains(room.type)
            let indoorOnly: Set<String> = ["bar", "counter", "bed", "stove", "fireplace", "piano", "desk"]
            let badObjs = room.objects.filter { indoorOnly.contains($0.icon) }.map(\.name)
            let ok = isOutdoor && badObjs.isEmpty
            let got = !isOutdoor ? "built as indoor type '\(room.type)'"
                : !badObjs.isEmpty ? "indoor fixtures outside: " + badObjs.joined(separator: ", ")
                : "outdoor (\(room.type), \(room.objects.count) items)"
            return ("outdoor-clean", "Build the room", "open air with no indoor-only fixtures", got, ok)
        case "voice-cast-ok":
            let focus = after.whereabouts.first(where: { $0.engaged == true })?.name ?? ""
            let vc = Self.evaluateVoiceCast(reply: reply, adventure: after, focus: focus)
            let ok = vc.dialogueCount > 0 && vc.unassigned == 0 && !vc.collidesWithNarrator
            let got = vc.dialogueCount == 0 ? "no quoted dialogue in reply"
                : vc.unassigned > 0 ? "\(vc.unassigned) of \(vc.dialogueCount) quote(s) unassigned"
                : vc.collidesWithNarrator ? "character voice collided with narrator"
                : "\(vc.dialogueCount) quote(s) across \(vc.distinctSpeakers) character voice(s)"
            return ("voice-cast-ok", "VoiceCast", "quoted dialogue mapped to character voice(s)", got, ok)
        case "holding", "not-holding":
            let words = ctx.words(arg)
            // "a pair of tongs" is "the tongs": any word of four letters or more in common counts.
            let filler: Set<String> = ["pair", "piece", "some", "with", "from", "that", "this"]
            func key(_ x: String) -> Set<String> { Set(Continuity.wordSet(x).filter { $0.count >= 4 && !filler.contains($0) }) }
            let has = have.contains { h in words.contains { w in h.contains(w) || w.contains(h) || !key(h).isDisjoint(with: key(w)) } }
            let got = have.isEmpty ? "empty-handed" : "has " + have.joined(separator: ", ")
            return name == "holding"
                ? ("picked-up", "What do you have?", "you have " + arg, got, has)
                : ("put-down", "What do you have?", "you no longer have " + arg, got, !has)
        case "seated", "standing":
            let sitting = player?.on.flatMap { room?.thing($0) }
            if name == "seated" { return ("sat-down", "Do you sit down?", "you are sitting", sitting.map { "on " + $0.name } ?? "standing", sitting != nil) }
            return ("stood-up", "Did you get up?", "you are standing", sitting.map { "still on " + $0.name } ?? "standing", sitting == nil)
        case "near", "facing":
            guard let p = player, let o = ctx.person(arg, in: people, cast: after.cast) else {
                return (name == "near" ? "walked-over" : "turned-to", name == "near" ? "Did you walk somewhere just now?" : "Did you turn to someone else?",
                        ctx.label(arg) + " in the room", "not in the room (with you: " + peopleList + ")", false)
            }
            if name == "near" {
                let dist = RoomGrid.distance(p, o)
                // Across a bar, counter, or tea/café table from them is sitting/standing right with them.
                let between = after.room.flatMap { RoomGrid.furnitureBetween($0, from: p, to: o) ?? RoomGrid.wayBlocker($0, from: p, to: o) }
                let across = dist <= 3.2 && between != nil
                return ("walked-over", "Did you walk somewhere just now?", "next to " + o.name,
                        String(format: "%.1f squares away", dist) + (across ? ", across \(between ?? "a table")" : ""), dist <= 1.6 || across)
            }
            let ok = RoomGrid.faces(p, o)
            return ("turned-to", "Did you turn to someone else?", "facing " + o.name, ok ? "facing them" : "facing " + p.facing.word, ok)
        case "clock":
            let nums = arg.split(separator: " ").compactMap { Int($0) }
            guard nums.count == 2 else { return ("clock", "", arg, "bad check", false) }
            guard let c0 = before.clock, let c1 = after.clock else { return ("time-passed", "How long did that take?", "\(nums[0])-\(nums[1]) min", "no clock", false) }
            let dt = c1 - c0
            return ("time-passed", "How long did that take?", "\(nums[0])-\(nums[1]) min", "\(dt) min", dt >= nums[0] && dt <= nums[1])
        case "player-named":
            let ok = after.playerName.caseInsensitiveCompare(arg) == .orderedSame
            return ("your-name-kept", "Did anyone give their name?", "your name is " + arg, after.playerName.isEmpty ? "no name" : after.playerName, ok)
        case "known":
            let card = ctx.card(arg, in: after.cast)
            let ok = card?.known == true
            return ("their-name-learned", "Did anyone give their name?", ctx.label(arg) + "'s name is known", card.map { $0.known ? "known: " + $0.name : "still unknown" } ?? "no card", ok)
        case "mentions":
            let words = ctx.words(arg, in: after.cast)
            let low = reply.lowercased()
            var ok = words.contains { low.contains($0) }
            // When the player just asked about an unnamed character by role ("Where's the lodge owner?",
            // "What is the shopkeeper wearing?"), a natural human answer like "She's in a plum wool gown"
            // or "She wears a dark coat" is completely valid.
            if !ok, arg.hasPrefix("@"), let card = ctx.card(arg, in: after.cast) {
                let fact = after.facts.first { $0.hasPrefix(card.name + " uses ") }?.lowercased() ?? ""
                let roleWords = Cards.keywords(card.role).map { $0.lowercased() }
                let wearWords = Cards.keywords(card.wears).map { $0.lowercased() }
                if roleWords.contains(where: { low.contains($0) }) {
                    ok = true
                } else if fact.contains("she") {
                    if low.range(of: #"\b(she['’]s|she['’]d|she\s+(?:is|has|was|wears|wore|keeps|holds|runs|owns|sits|stands)|woman|lady)\b"#, options: .regularExpression) != nil {
                        ok = true
                    } else if low.range(of: #"\b(she|her)\b"#, options: .regularExpression) != nil,
                              wearWords.contains(where: { low.contains($0) }) {
                        ok = true
                    }
                } else if fact.contains("he") {
                    if low.range(of: #"\b(he['’]s|he['’]d|he\s+(?:is|has|was|wears|wore|keeps|holds|runs|owns|sits|stands)|man|fellow|guy)\b"#, options: .regularExpression) != nil {
                        ok = true
                    } else if low.range(of: #"\b(he|him|his)\b"#, options: .regularExpression) != nil,
                              wearWords.contains(where: { low.contains($0) }) {
                        ok = true
                    }
                }
            }
            return ("reply-mentions", "The reply", "mentions " + words.joined(separator: "/"), ok ? "yes" : "no", ok)
        case "mentions-present":
            let low = reply.lowercased()
            // The person answering needn't name themselves ("He and I"), and anyone may go by
            // a word of their role or looks ("the boy with the violin").
            let speaking = Set(after.whereabouts.filter { $0.engaged == true }.map { $0.name.lowercased() })
            let missing = people.filter { p in
                if speaking.contains(p.name.lowercased()) { return false }
                let card = after.cast.first { $0.name.lowercased() == p.name.lowercased() }
                var words = card.map { ctx.refWords($0) } ?? [Cards.first(p.name).lowercased()]
                if let c = card { words += Cards.keywords(c.role + " " + c.desc).map { $0.lowercased() } }
                return !words.contains { low.contains($0) }
            }.map(\.name)
            return ("names-who-is-here", "The reply", "mentions everyone with you (" + peopleList + ")", missing.isEmpty ? "yes" : "left out " + missing.joined(separator: ", "), missing.isEmpty)
        case "recalls":
            // The reply picks up the thread from N replies back: it shares a telling word (five
            // letters or more, not a name or the place) with that earlier reply.
            let n = Int(arg) ?? 4
            let replies = after.transcript.filter { $0.role == .gm }.map(\.text)
            guard replies.count > n else { return ("remembers-thread", "The reply", "picks up a word from \(n) replies back", "too few replies", false) }
            let earlier = replies[replies.count - 1 - n]
            let common: Set<String> = ["there", "their", "about", "would", "could", "should", "which", "where", "these", "those", "while", "still", "something",
                                       "nothing", "really", "little", "right", "think", "years", "always", "never", "again", "voice", "smile", "smiles", "looks", "says"]
            let names = Set(after.cast.flatMap { Continuity.wordSet($0.name + " " + $0.role) } + Continuity.wordSet(after.location + " " + after.playerName))
            func telling(_ x: String) -> Set<String> { Set(Continuity.wordSet(x).filter { $0.count >= 5 && !common.contains($0) && !names.contains($0) }) }
            let shared = telling(earlier).intersection(telling(reply))
            return ("remembers-thread", "The reply", "picks up a word from \(n) replies back", shared.isEmpty ? "no" : "yes: " + shared.sorted().prefix(4).joined(separator: ", "), !shared.isEmpty)
        case "opened":
            // Real interest over a few turns opened at least one more of what they keep close.
            let card = ctx.card(arg, in: after.cast)
            let depth = card.map { after.opened[$0.name.lowercased()] ?? 0 } ?? 0
            let have = card?.depths.count ?? 0
            return ("opens-up", "What does " + ctx.label(arg) + " keep close?", ctx.label(arg) + " opened up at least once",
                    have == 0 ? "no ladder made" : "opened \(depth) of \(max(0, have - 1))", depth >= 1)
        default:
            return (name, "", c, "unknown check", false)
        }
    }

    /// The model's own answer to the question a check blames, from this turn's questions.
    private func evidence(_ step: String, in asked: [String]) -> String {
        guard !step.isEmpty, step != "The reply" else { return "" }
        let key = step.lowercased().prefix(18)
        guard let line = asked.last(where: { $0.lowercased().contains(key) }) else {
            // Not asked: the look decided it wasn't needed, so its reading is the evidence.
            guard let look = asked.first(where: { $0.contains("(the look)") }), let r = look.range(of: " → ") else { return "(not asked this turn)" }
            return "not asked; the look said " + String(look[r.upperBound...].prefix(220))
        }
        guard let r = line.range(of: " → ") else { return String(line.prefix(200)) }
        return String(line[r.upperBound...].prefix(200))
    }

    // MARK: The simulated voice player and the judge

    private func autonomousPlayerTurn(turnInSession: Int) async -> (String, String) {
        guard let a = engine.adventure else { return ("I look around.", "") }
        let last = a.transcript.last { $0.role == .gm }?.text ?? ""
        var exitList: [String] = []
        for d in a.room?.doors ?? [] where !d.leadsTo.isEmpty {
            if !exitList.contains(where: { $0.caseInsensitiveCompare(d.leadsTo) == .orderedSame }) { exitList.append(d.leadsTo) }
        }
        for r in a.rooms where r.name.caseInsensitiveCompare(a.location) != .orderedSame {
            if !exitList.contains(where: { $0.caseInsensitiveCompare(r.name) == .orderedSame }) { exitList.append(r.name) }
        }
        let exits = exitList.joined(separator: ", ")
        let here = a.whereabouts.filter { $0.here != false }.map(\.name).joined(separator: ", ")
        let recentYou = a.transcript.filter { $0.role == .player }.suffix(2).map { Fovea.clip($0.text, 90) }
        let recentYouLine = recentYou.isEmpty ? "" : "\nYOUR RECENT TURNS (do NOT repeat these): " + recentYou.joined(separator: " | ")
        let missionLine: String = {
            guard let b = a.caseBoard else { return "Open-ended experience: chat warmly, ask curious questions about people's lives/outfits/room, move around, or invite someone to step outside or visit a nearby spot." }
            let nextStep = b.nextStepLead(in: a, from: a.location)
            if b.resolved { return "Mission complete! Celebrate with the crew—or invite someone with you to a new spot like the galley or village square for a drink!" }
            if b.isReadyForFinale { return "All key reports are in (\(b.discoveredCount)/\(b.clues.count)). Give a clear, decisive final command now to complete the mission!" }
            return "Guided mission (\(b.discoveredCount)/\(b.clues.count) steps done). Goal: \(b.objective)" + (nextStep.isEmpty ? " Work with the person here to uncover what's needed before leaving." : " Next step: \(nextStep).")
        }()
        let prompt = """
        You are a real human voice player playing an interactive audio story on your phone (turn \(turnInSession)).
        ROLE: \(a.setup.who)
        CURRENT ROOM: \(a.location) (people here: \(here.isEmpty ? "none" : here); connected rooms: \(exits.isEmpty ? "outside" : exits))
        STATUS: \(missionLine)\(recentYouLine)

        WHAT THE STORY JUST SAID:
        \(String(last.suffix(900)))

        Speak naturally in brief, realistic voice phrasing—either a short action in "do" (like "I head down to engineering." or "") and/or one concise spoken line in "say" (like "What options do we have?" or "Give the green light for the masked pull!"). Never repeat a recent question; move to the next room when STATUS names a Next step.
        Output ONLY one JSON object: {"do":"...","say":"..."}
        The form:
        """
        let raw = (try? await llm.complete(system: nil, prompt: prompt,
                                           options: .init(maxTokens: 120, temperature: 0.7, grammar: JSONGrammar.pair("do", 140, "say", 160)))) ?? ""
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value < 0x2E80 }))
        let o = JSONExtract.object(plain) ?? StoryEngine.salvageJSON(plain)
        let m = JSONExtract.plainKeys(o)
        let d = ((m["do"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let s = ((m["say"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if d.isEmpty && s.isEmpty { return ("", "What do we do next?") }
        return (d, s)
    }

    private func judgeAnswered(input: String, reply: String) async -> Bool? {
        let prompt = """
        A player in an audio story did and said this: \(input)
        The story replied: \(reply)
        Does the reply respond to what the player did and said (it shows the action happening, and if the player spoke to someone, that person answers or reacts)? Output ONLY one JSON object: {"answer":"yes"} or {"answer":"no"}
        """
        guard let raw = try? await llm.complete(system: nil, prompt: prompt,
                                                               options: .init(maxTokens: 20, temperature: 0.1, grammar: JSONGrammar.one("answer", from: ["yes", "no"]))) else { return nil }
        let ans = ((JSONExtract.object(raw)?["answer"] as? String) ?? raw).lowercased()
        if ans.contains("yes") { return true }
        if ans.contains("no") { return false }
        return nil
    }

    // MARK: Writing

    private func record(_ r: Result) {
        if r.pass { passed += 1 } else { failed += 1 }
        if !r.pass {
            recent.insert(r.line, at: 0)
            if recent.count > 40 { recent.removeLast() }
        }
        if let d = try? JSONEncoder().encode(r) { file?.write(d + Data("\n".utf8)) }
    }

    private func recordArc(_ s: ArcSummary) {
        if let d = try? JSONEncoder().encode(s) { arcFile?.write(d + Data("\n".utf8)) }
    }

    private func short(_ title: String) -> String {
        title.lowercased().split(whereSeparator: { !$0.isLetter }).prefix(3).joined(separator: "-")
    }
    private func safe(_ s: String) -> String {
        String(s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(60))
    }

    func writeReport(folder: URL, began: Date) {
        let url = TestReport.write(folder: folder, began: began, blocks: blocks, turns: turns,
                                   model: activeModelName, suite: suite.label, usePrebuilt: usePrebuilt,
                                   geminiCalls: geminiCallsUsed)
        lastReport = url
    }
}

// MARK: - What a block knows about its opening room

extension TestRunner {
    /// The baseline room a block starts from, and the words that fill a scenario's braces.
    @MainActor
    final class Context {
        let base: Adventure
        var host: LoreEntry?
        var other: LoreEntry?
        var fills: [String: String] = [:]
        /// What a scenario can be filled from: the people in the opening room, its seats, the
        /// small things in it, and where its door leads. Each scenario picks afresh, so the same
        /// scenario plays a little differently every time.
        let people: [LoreEntry]
        let seats: [String]
        let things: [String]
        let outside: String

        init(_ a: Adventure) {
            base = a
            let inRoom = Set(a.room?.people.map { $0.name.lowercased() } ?? [])
            let here = a.cast.filter { inRoom.contains($0.name.lowercased()) }
            people = here.count >= 2 ? here : a.cast
            let objects = a.room?.objects ?? []
            seats = objects.filter { Rules.seats.contains($0.icon) }.map { Self.the($0.name) }
            things = objects.filter { Rules.rule($0.icon).small && $0.name.count <= 28 }.map { Self.the($0.name) }
            outside = Self.the(a.room?.doors.first { !$0.leadsTo.isEmpty }?.leadsTo ?? "outside")
            roll()
        }

        /// Picks who is who and which seat and thing, for the next scenario.
        func roll() {
            fills = [:]
            let order = people.shuffled()
            host = order.first
            other = order.dropFirst().first
            func she(_ c: LoreEntry) -> Bool { base.facts.first { $0.hasPrefix(c.name + " uses ") }?.contains("she") == true }
            if let h = host {
                fills["{host}"] = Self.ref(h)
                fills["{hostobj}"] = she(h) ? "her" : "him"
                fills["{hostposs}"] = she(h) ? "her" : "his"
            }
            if let o = other {
                fills["{other}"] = Self.ref(o)
                fills["{otherobj}"] = she(o) ? "her" : "him"
                fills["{otherposs}"] = she(o) ? "her" : "his"
            }
            if let seat = seats.randomElement() { fills["{seat}"] = seat }
            if let t = things.randomElement() { fills["{thing}"] = t }
            fills["{outside}"] = outside
        }

        static func the(_ s: String) -> String {
            let l = s.lowercased()
            return l.hasPrefix("the ") || l.hasPrefix("a ") || l.hasPrefix("an ") || l == "outside" ? s : "the " + s
        }
        /// How the player would refer to someone: by first name once known, by role before that.
        static func ref(_ c: LoreEntry) -> String {
            if c.known { return Cards.first(c.name) }
            return c.role.isEmpty ? Cards.first(c.name) : the(c.role)
        }
        /// The words a reply would use for someone.
        func refWords(_ c: LoreEntry) -> [String] {
            var w = [Cards.first(c.name).lowercased()]
            let role = c.role.lowercased().split(separator: " ").filter { !["the", "a", "an", "of"].contains($0) }
            if let last = role.last { w.append(String(last)) }
            return w
        }

        /// The scenario's lines with the braces filled, or nil when this room lacks something it needs.
        /// In checks, a person in braces becomes "@Name" so the check finds them by their card.
        func fill(_ s: TestScenarios.Scenario, casualVoice: Bool = true) -> [TestScenarios.Line]? {
            roll()
            var out: [TestScenarios.Line] = []
            // One pick for the whole scenario: every <<a|b|c>> takes its option at the same
            // place, so a check can follow the line it belongs to ("a violin case" ↔ "violin").
            let pick = Int.random(in: 0..<840)
            // Some turns are said the way people really talk: a filler word, no capital, no stop.
            let fillers = ["um, ", "so, uh, ", "okay so ", "hmm. ", "uh, ", "right, ", "oh, "]
            let casual = casualVoice && Double.random(in: 0..<1) < 0.3
            func choose(_ t: String) -> String {
                var t = t
                while let open = t.range(of: "<<"), let close = t.range(of: ">>", range: open.upperBound..<t.endIndex) {
                    let opts = t[open.upperBound..<close.lowerBound].components(separatedBy: "|")
                    t.replaceSubrange(open.lowerBound..<close.upperBound, with: opts[pick % max(1, opts.count)])
                }
                return t
            }
            func sub(_ t: String, check: Bool) -> String? {
                var t = choose(t)
                for (k, v) in fills {
                    if check, k == "{host}", let h = host { t = t.replacingOccurrences(of: k, with: "@" + h.name); continue }
                    if check, k == "{other}", let o = other { t = t.replacingOccurrences(of: k, with: "@" + o.name); continue }
                    t = t.replacingOccurrences(of: k, with: v)
                }
                if t.contains("{") { return nil }
                return check ? t : t.prefix(1).uppercased() + t.dropFirst()
            }
            for l in s.lines {
                guard var d = sub(l.did, check: false), var w = sub(l.said, check: false) else { return nil }
                if casual, Bool.random() {
                    func loose(_ x: String) -> String {
                        guard !x.isEmpty else { return x }
                        let keepCap = x.hasPrefix("I ") || x.hasPrefix("I'")
                        var y = fillers.randomElement()! + (keepCap ? x : x.prefix(1).lowercased() + x.dropFirst())
                        if Bool.random(), let last = y.last, ".".contains(last) { y.removeLast() }
                        return y
                    }
                    if !w.isEmpty, Bool.random() { w = loose(w) } else { d = loose(d) }
                }
                var checks: [String] = []
                for c in l.checks { guard let x = sub(c, check: true) else { return nil }; checks.append(x) }
                out.append(TestScenarios.Line(did: d, said: w, checks: checks))
            }
            return out
        }

        func card(_ arg: String, in cast: [LoreEntry]) -> LoreEntry? {
            guard arg.hasPrefix("@") else { return nil }
            let n = String(arg.dropFirst()).lowercased()
            return cast.first { $0.name.lowercased() == n }
        }
        func label(_ arg: String) -> String { arg.hasPrefix("@") ? String(arg.dropFirst()) : arg }
        func words(_ arg: String, in cast: [LoreEntry] = []) -> [String] {
            if arg.hasPrefix("@") {
                if let c = card(arg, in: cast) { return refWords(c) }
                return [Cards.first(String(arg.dropFirst())).lowercased()]
            }
            return arg.lowercased().components(separatedBy: "|").map {
                var w = $0.trimmingCharacters(in: .whitespaces)
                for p in ["the ", "a ", "an "] where w.hasPrefix(p) { w = String(w.dropFirst(p.count)) }
                return w
            }.filter { !$0.isEmpty }
        }
        /// The person a check means, among those on the map with you.
        func person(_ arg: String, in people: [Thing], cast: [LoreEntry]) -> Thing? {
            if arg.hasPrefix("@") {
                let n = String(arg.dropFirst()).lowercased()
                return people.first { $0.name.lowercased() == n }
            }
            // Each word in the order the check gives them: "red coat|woman" is the woman in the red
            // coat, not the owner whose card says "a woman in her fifties". (Nov 27.)
            func text(_ p: Thing) -> String {
                let card = cast.first { $0.name.lowercased() == p.name.lowercased() }
                return (p.name + " " + (card.map { $0.role + " " + $0.desc + " " + $0.looks + " " + $0.wears } ?? "")).lowercased()
            }
            for w in words(arg) {
                if let p = people.first(where: { text($0).contains(w) }) { return p }
            }
            return nil
        }
    }
}
