import Foundation

/// Optional, credit-sparing Gemini API playtest judge for Overnight Tests.
///
/// Design invariants:
/// - **Zero cloud dependency for gameplay:** Normal Phonodeck stories and offline overnight checks
///   never touch the network. Gemini runs ONLY during Overnight Tests when the user saves an API key
///   in Keychain and leaves the Gemini judge enabled.
/// - **Key security:** Stored exclusively in iOS Keychain (`Keychain` in `Vault.swift`) and sent
///   via the `x-goog-api-key` HTTP header (never in URLs, `UserDefaults`, story files, or reports).
/// - **Sparse credit budget:** Never called per turn. Called at most once per completed playthrough
///   arc / autonomous session up to `maxReviewsPerRun` (plus at most 1 brief morning synthesis).
enum GeminiJudge {
    enum Model: String, CaseIterable, Identifiable, Sendable {
        case flashLite = "gemini-2.5-flash-lite"
        case flash = "gemini-2.5-flash"
        case pro = "gemini-2.5-pro"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .flashLite: "2.5 Flash-Lite (~1¢ / 100 calls)"
            case .flash: "2.5 Flash (~5¢ / 100 calls)"
            case .pro: "2.5 Pro (~35¢ / 100 calls)"
            }
        }

        /// Conservative worst-case estimate in USD cents per 100 playtest calls (~700 in / ~180 out tokens,
        /// with thinking disabled on Flash & Flash-Lite).
        var centsPer100Calls: Double {
            switch self {
            case .flashLite: 1.4
            case .flash: 6.5
            case .pro: 38.0
            }
        }

        func estimatedCostString(calls: Int) -> String {
            let dollars = (Double(max(0, calls)) / 100.0) * (centsPer100Calls / 100.0)
            if dollars < 0.01 { return "<$0.01" }
            return String(format: "~$%.2f", dollars)
        }

        /// Hard call cap derived from a USD overnight budget (e.g. $1.00 → ~1,538 calls on 2.5 Flash,
        /// ~263 calls on 2.5 Pro), clamped safely between 20 and 2,000 calls.
        func maxCalls(forBudgetDollars dollars: Double) -> Int {
            let clamped = max(0.10, min(5.00, dollars))
            let raw = Int((clamped * 100.0 / max(0.5, centsPer100Calls)) * 100.0)
            return max(20, min(2000, raw))
        }
    }

    struct ArcReview: Codable, Equatable, Sendable {
        var block: Int
        var story: String
        var arc: String
        var model: String
        /// 1 (broken/frustrating) to 5 (natural, grounded, well-paced).
        var score: Int
        /// "smooth", "minor_friction", or "rough".
        var verdict: String
        var summary: String
        var wentRight: String
        var feltOff: String
        var topFix: String
    }

    /// One reactive playtester turn: grades what the on-device model just replied, decides whether
    /// to bail out of this story right away, and otherwise supplies the next natural player turn.
    struct AutonomousMove: Equatable, Sendable {
        enum Quality: String, Sendable {
            case good = "good"
            case minorIssue = "minor_issue"
            case broken = "broken"
        }

        var quality: Quality
        var reason: String
        var abortStory: Bool
        var did: String
        var said: String
    }

    static let keychainAccount = "geminiAPIKey"
    static let enabledKey = "geminiJudgeEnabled"
    static let modelKey = "geminiJudgeModel"
    static let maxCallsKey = "geminiMaxCallsPerRun"
    static let maxBudgetDollarsKey = "geminiMaxBudgetDollars"
    static let livePlayInPlaythroughsKey = "geminiLivePlayInPlaythroughs"
    static let budgetPresets: [Double] = [0.25, 0.50, 1.00, 2.00]

    static var apiKey: String? {
        get {
            guard let raw = Keychain.read(keychainAccount)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { return nil }
            return raw
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                Keychain.delete(keychainAccount)
            } else {
                Keychain.write(keychainAccount, trimmed)
            }
        }
    }

    static var hasKey: Bool { apiKey != nil }

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var isActive: Bool { hasKey && isEnabled }

    /// When true in Scripted Playthroughs mode, Round 2+ sprinkles live Gemini-driven playtests
    /// alongside scripted arcs until the nightly dollar cap is reached.
    static var livePlayInPlaythroughs: Bool {
        get { UserDefaults.standard.object(forKey: livePlayInPlaythroughsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: livePlayInPlaythroughsKey) }
    }

    /// Hard overnight USD budget cap (default $1.00/night).
    static var maxBudgetDollars: Double {
        get {
            let v = UserDefaults.standard.object(forKey: maxBudgetDollarsKey) as? Double ?? 1.00
            return max(0.10, min(5.00, v))
        }
        set { UserDefaults.standard.set(max(0.10, min(5.00, newValue)), forKey: maxBudgetDollarsKey) }
    }

    static var selectedModel: Model {
        get {
            let raw = UserDefaults.standard.string(forKey: modelKey) ?? Model.flashLite.rawValue
            return Model(rawValue: raw) ?? .flashLite
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modelKey) }
    }

    /// Hard cap on total Gemini API calls per overnight run, derived directly from `maxBudgetDollars`
    /// and `selectedModel` so overnight runs never exceed the user's chosen dollar budget.
    static var maxCallsPerRun: Int {
        get { selectedModel.maxCalls(forBudgetDollars: maxBudgetDollars) }
        set { UserDefaults.standard.set(max(20, min(2000, newValue)), forKey: maxCallsKey) }
    }

    /// Lightweight 1-call ping so the user can confirm their API key works right on their iPhone.
    static func testKey(_ overrideKey: String? = nil) async -> (ok: Bool, message: String) {
        let key = (overrideKey?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? apiKey
        guard let key else {
            return (false, "No Gemini API key saved.")
        }
        let model = selectedModel.rawValue
        let res = await generate(
            key: key,
            model: model,
            prompt: "Reply with the single word READY.",
            jsonMode: false,
            maxOutputTokens: 32
        )
        switch res {
        case .success:
            return (true, "Connected (\(model))")
        case .failure(let err):
            return (false, err.message)
        }
    }

    /// Evaluates one completed playthrough arc or autonomous session like a thoughtful human playtester.
    @MainActor
    static func reviewArc(
        block: Int,
        storyTitle: String,
        arcID: String,
        arcTitle: String,
        isGuided: Bool,
        passedChecks: Bool,
        firstIssue: String,
        transcript: String
    ) async -> ArcReview? {
        guard isActive, let key = apiKey else { return nil }
        let model = selectedModel.rawValue
        let modeDesc = isGuided
            ? "Guided Multi-Room Adventure (sequential 3-discovery plot + climax finale, while also allowing open-wilderness room visits like going to the ship's galley or village square)"
            : "Open-Ended Experience Simulator (freeform atmosphere, living two-way conversation, spatial grounding, and spontaneous venue/outdoor transitions)"
        let checkNote = passedChecks
            ? "Deterministic code checks: ALL PASSED."
            : "Deterministic code checks: FAILED (\(firstIssue.isEmpty ? "see transcript" : firstIssue))."
        let clippedTranscript = transcript.count > 11_000
            ? String(transcript.prefix(4_000)) + "\n\n…[middle turns trimmed]…\n\n" + String(transcript.suffix(6_800))
            : transcript

        let prompt = """
        You are a sharp, empathetic human playtester reviewing an automated voice-story playthrough from Phonodeck (an offline iPhone interactive audio story engine running a 4B local model).

        STORY: \(storyTitle)
        MODE: \(modeDesc)
        SCENARIO: \(arcID) — \(arcTitle)
        CODE CHECKS: \(checkNote)

        SESSION TRANSCRIPT:
        \(clippedTranscript)

        Judge this playthrough the way a discerning human player would—focusing on nuances deterministic checks miss:
        1. Clarity vs. Obfuscation: Was it natural to tell what was happening and what to ask/do in each room, or did moments feel either spoon-fed ("too easy") or vague/withheld ("too obfuscated")?
        2. Pacing & Stalling: Did characters actually reveal discoveries, stop replaying already-completed steps when asked "what next?", and complete the finale cleanly, or did anyone stall, repeat themselves, or drag out the ending?
        3. Spatial, Comms & Cast Map Grounding: Did room transitions, remote comms hails (voice-only vs. physical arrival), offscreen errands, and reality pushback feel physically grounded with no vanished or teleporting characters?
        4. Human Warmth: Did characters sound like distinct, warm people in a genuine two-way conversation rather than stiff quest dispensers?

        IMPORTANT: Ignore turn generation latency / seconds in the headers (an offline iPhone 4B model naturally takes 30–120s on complex room builds, and background rebuild runs while audio plays). Do NOT lower scores or recommend "optimize inference speed"—focus 100% on narrative quality, grounding, character voices, memory, and plot logic.

        Return ONLY one JSON object matching this exact schema:
        {
          "score": 4,
          "verdict": "smooth | minor_friction | rough",
          "summary": "One crisp sentence capturing how this run felt to play.",
          "went_right": "1-2 short concrete things that worked well.",
          "felt_off": "Specific turn numbers and moments that felt unnatural, stalled, too easy, too obfuscated, or ungrounded (or 'None' if genuinely clean).",
          "top_fix": "Single highest-impact story/prompt/engine improvement suggested by this run (never 'optimize speed'; or 'None needed')."
        }
        """

        let response = await generate(key: key, model: model, prompt: prompt, jsonMode: true, maxOutputTokens: 1400)
        guard case .success(let text) = response else { return nil }
        return parseReview(text, block: block, story: storyTitle, arc: arcID, model: model)
    }

    /// Runs at most ONCE at the end of an overnight run to distill all per-arc reviews into a concise
    /// morning action list at the top of `report.md`.
    static func synthesizeMorningTakeaways(reviews: [ArcReview], storyModel: String, suite: String) async -> String? {
        guard isActive, let key = apiKey, reviews.count >= 2 else { return nil }
        let model = selectedModel.rawValue
        let digest = reviews.prefix(20).map { r in
            "- [b\(r.block) · \(r.story) · \(r.arc)] \(r.score)/5 (\(r.verdict)): \(r.summary) | Went right: \(r.wentRight) | Felt off: \(r.feltOff) | Fix: \(r.topFix)"
        }.joined(separator: "\n")

        let prompt = """
        You are summarizing an overnight iPhone playtest run of Phonodeck (on-device model: \(storyModel), suite: \(suite)).
        Here are your per-arc playtest notes across \(reviews.count) sessions:

        \(digest)

        Write 3 to 5 concise Markdown bullet points (`- **Headline:** detail`) for the developer's morning coffee read:
        - Start with overall human-feel quality and what is working best across Guided Adventures and Open Experiences.
        - Call out the top 1–2 recurring narrative/pacing/grounding/logic rough edges (with concrete story/arc examples). Ignore on-device generation speed/latency.
        - End with the single highest-leverage next story or engine polish step (or confirm if the build feels ship-ready).
        Keep it under 180 words total, direct and specific, with no preamble.
        """

        let response = await generate(key: key, model: model, prompt: prompt, jsonMode: false, maxOutputTokens: 1100)
        guard case .success(let text) = response else { return nil }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// Flexible JSON parser (tested in `ReadChecks`) handling plain JSON, markdown code fences, or minor formatting quirks.
    @MainActor
    static func parseReview(_ raw: String, block: Int = 0, story: String = "", arc: String = "", model: String = "") -> ArcReview? {
        let stripped = raw
            .replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let obj = JSONExtract.object(stripped) ?? {
            let s = StoryEngine.salvageJSON(stripped)
            return s.isEmpty ? nil : s
        }()
        guard let obj else { return nil }
        let m = JSONExtract.plainKeys(obj)

        let rawScore: Int = {
            if let n = m["score"] as? Int { return n }
            if let d = m["score"] as? Double { return Int(d.rounded()) }
            if let s = m["score"] as? String, let n = Int(s.filter(\.isNumber).prefix(1)) { return n }
            return 3
        }()
        let score = max(1, min(5, rawScore))

        let vRaw = JSONExtract.text(m["verdict"]).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let verdict: String = {
            if vRaw.contains("smooth") || vRaw == "pass" || vRaw == "good" || vRaw == "great" { return "smooth" }
            if vRaw.contains("rough") || vRaw.contains("fail") || vRaw.contains("broken") || vRaw.contains("poor") { return "rough" }
            if vRaw.contains("minor") || vRaw.contains("friction") || vRaw.contains("mixed") { return "minor_friction" }
            return score >= 4 ? "smooth" : (score == 3 ? "minor_friction" : "rough")
        }()

        func field(_ keys: String...) -> String {
            for k in keys {
                let t = JSONExtract.text(m[k]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            }
            return ""
        }

        let summary = field("summary", "overview")
        let wentRight = field("went_right", "wentright", "strengths", "right")
        let feltOff = field("felt_off", "feltoff", "issues", "wrong")
        let topFix = field("top_fix", "topfix", "suggestion", "fix")
        guard !summary.isEmpty || !wentRight.isEmpty || !feltOff.isEmpty else { return nil }

        return ArcReview(
            block: block,
            story: story,
            arc: arc,
            model: model,
            score: score,
            verdict: verdict,
            summary: summary.isEmpty ? (score >= 4 ? "Solid playthrough." : "Some narrative friction noted.") : summary,
            wentRight: wentRight.isEmpty ? "—" : wentRight,
            feltOff: feltOff.isEmpty ? "None" : feltOff,
            topFix: topFix.isEmpty ? "None needed" : topFix
        )
    }

    /// One compact Gemini call that both evaluates the on-device model's latest reply AND picks
    /// the next natural voice-player move (or aborts immediately if the story broke/stalled).
    @MainActor
    static func nextAutonomousMove(
        storyTitle: String,
        role: String,
        currentRoom: String,
        peopleHere: [String],
        connectedRooms: [String],
        statusLine: String,
        turnInSession: Int,
        lastPlayerInput: String,
        lastStoryReply: String,
        recentTurns: [String],
        elsewhereRoster: [String] = []
    ) async -> AutonomousMove? {
        guard isActive, let key = apiKey else { return nil }
        let model = selectedModel.rawValue
        let recentBlock = recentTurns.isEmpty ? "" : "\nRECENT PLAYER TURNS (do NOT repeat): " + recentTurns.joined(separator: " | ")
        let elsewhereBlock = elsewhereRoster.isEmpty ? "" : "\nELSEWHERE ON CAST MAP: " + elsewhereRoster.joined(separator: "; ")
        let prevInputBlock = lastPlayerInput.isEmpty ? "(opening scene — no player turn yet)" : lastPlayerInput

        let prompt = """
        You are a realistic human voice playtester playing Phonodeck (an iPhone interactive audio story running a local 4B model).
        STORY: \(storyTitle) · TURN \(turnInSession)
        YOUR ROLE: \(role)
        ROOM NOW: \(currentRoom)
        PEOPLE HERE: \(peopleHere.isEmpty ? "(nobody)" : peopleHere.joined(separator: ", "))\(elsewhereBlock)
        OTHER ROOMS: \(connectedRooms.isEmpty ? "(explore / outside)" : connectedRooms.joined(separator: ", "))
        STATUS: \(statusLine)\(recentBlock)

        WHAT YOU JUST DID/SAID:
        \(prevInputBlock)

        WHAT THE ON-DEVICE MODEL JUST REPLIED:
        \(String(lastStoryReply.suffix(1300)))

        TASK (two parts in one tiny JSON):
        1. Judge the reply above honestly:
           - "good": grounded, natural, responds to what you did/said.
           - "minor_issue": small prose quirk, mild repetition, or slightly off beat, but still playable.
           - "broken": clearly bad — ignored what you did/said, hallucinated someone who isn't here, spoke/decided for you, stalled in a loop ("stand by / 12 seconds" again), cut off mid-sentence, or lost the thread.
           Set "abort_story": true ONLY if "quality" is "broken" so the tester stops this story right away and moves on to another story.
        2. If NOT aborting, write your next short, natural voice-player move reacting directly to what the model just said:
           - "do": short physical action (e.g. "I head down to engineering.", "I turn to Emil.", or "" if just speaking).
           - "say": 1–2 crisp natural spoken sentences reacting to the character or advancing the story (never repeat a recent turn; move to the next room when STATUS names a next step, or try a fun spontaneous detour like visiting the galley after mission complete).

        Output ONLY one JSON object:
        {"quality":"good | minor_issue | broken","reason":"1 short sentence if minor_issue or broken, else empty","abort_story":false,"do":"...","say":"..."}
        """

        let response = await generate(
            key: key,
            model: model,
            prompt: prompt,
            jsonMode: true,
            maxOutputTokens: 240,
            temperature: 0.55
        )
        guard case .success(let text) = response else { return nil }
        return parseAutonomousMove(text)
    }

    @MainActor
    static func parseAutonomousMove(_ raw: String) -> AutonomousMove? {
        let stripped = raw
            .replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let obj = JSONExtract.object(stripped) ?? {
            let s = StoryEngine.salvageJSON(stripped)
            return s.isEmpty ? nil : s
        }()
        guard let obj else { return nil }
        let m = JSONExtract.plainKeys(obj)

        let qRaw = JSONExtract.text(m["quality"]).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let quality: AutonomousMove.Quality = {
            if qRaw.contains("broken") || qRaw.contains("bad") || qRaw.contains("fail") { return .broken }
            if qRaw.contains("minor") || qRaw.contains("issue") || qRaw.contains("friction") { return .minorIssue }
            return .good
        }()

        let abortRaw: Bool = {
            if let b = m["abort_story"] as? Bool { return b }
            if let b = m["abortstory"] as? Bool { return b }
            let s = JSONExtract.text(m["abort_story"] ?? m["abortstory"]).lowercased()
            return s == "true" || s == "yes"
        }()

        let reason = JSONExtract.text(m["reason"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let did = JSONExtract.text(m["do"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let said = JSONExtract.text(m["say"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldAbort = abortRaw || quality == .broken

        if !shouldAbort && did.isEmpty && said.isEmpty { return nil }
        return AutonomousMove(
            quality: quality,
            reason: reason,
            abortStory: shouldAbort,
            did: did,
            said: said
        )
    }

    // MARK: - Minimal URLSession Transport

    private struct CallError: Error {
        let message: String
    }

    private static func generate(
        key: String,
        model: String,
        prompt: String,
        jsonMode: Bool,
        maxOutputTokens: Int,
        temperature: Double = 0.2
    ) async -> Swift.Result<String, CallError> {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            return .failure(CallError(message: "Invalid Gemini endpoint URL."))
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")

        var genConfig: [String: Any] = [
            "temperature": temperature,
            "maxOutputTokens": maxOutputTokens
        ]
        // Disable hidden reasoning tokens on Flash / Flash-Lite so overnight playtests stay ~1-5¢ total.
        if model != Model.pro.rawValue {
            genConfig["thinkingConfig"] = ["thinkingBudget": 0]
        }
        if jsonMode {
            genConfig["responseMimeType"] = "application/json"
        }
        let body: [String: Any] = [
            "contents": [
                ["role": "user", "parts": [["text": prompt]]]
            ],
            "generationConfig": genConfig
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            return .failure(CallError(message: "Failed to encode Gemini request."))
        }
        req.httpBody = bodyData

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                if let errObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let errDict = errObj["error"] as? [String: Any],
                   let msg = errDict["message"] as? String, !msg.isEmpty {
                    return .failure(CallError(message: "HTTP \(code): \(String(msg.prefix(140)))"))
                }
                return .failure(CallError(message: "HTTP \(code) from Gemini API."))
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let content = first["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                return .failure(CallError(message: "No candidate text returned by Gemini."))
            }
            // Skip internal reasoning parts (`"thought": true`) on Gemini 2.5 thinking models.
            let texts: [String] = parts.compactMap { p in
                if (p["thought"] as? Bool) == true { return nil }
                return p["text"] as? String
            }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else {
                return .failure(CallError(message: "Empty response from Gemini."))
            }
            return .success(joined)
        } catch {
            return .failure(CallError(message: "Network error: \(error.localizedDescription)"))
        }
    }
}
