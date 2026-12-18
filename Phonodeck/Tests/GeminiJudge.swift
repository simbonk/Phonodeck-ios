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

    /// Realistic player archetypes rotated across overnight live Gemini playtests.
    /// ALL 5 personas play strictly through Phonodeck's Smart Single-Box input (no separate Do/Say boxes):
    /// 4 clean personas (80%) + 1 realistic iOS microphone transcription curveball persona (20%).
    enum PlaytestPersona: String, CaseIterable, Codable, Sendable {
        case handsFreeVoice = "hands_free_voice"
        case deepExplorer = "deep_explorer"
        case offScriptDetour = "off_script_detour"
        case impatientCaptain = "impatient_leader"
        case micCurveballs = "mic_curveballs"

        var label: String {
            switch self {
            case .handsFreeVoice: return "Hands-Free Voice"
            case .deepExplorer: return "Deep Explorer"
            case .offScriptDetour: return "Off-Script Detour"
            case .impatientCaptain: return "Impatient Leader"
            case .micCurveballs: return "Mic Curveballs (STT)"
            }
        }

        /// True for personas that should discover the next step organically from dialogue & props
        /// instead of being spoon-fed the CaseBoard's `nextStepLead`.
        var withholdsLeadHint: Bool {
            switch self {
            case .deepExplorer, .offScriptDetour, .micCurveballs: return true
            case .handsFreeVoice, .impatientCaptain: return false
            }
        }

        var directive: String {
            switch self {
            case .handsFreeVoice:
                return """
                PLAYSTYLE — HANDS-FREE VOICE (Clean Smart Single-Box):
                - You are speaking cleanly into an iPhone microphone in one natural blurb per turn (single box — no separate Do/Say fields!).
                - Mix natural actions and speech in the same spoken sentence (e.g., "I step closer to look at the brass plaque and ask Vesper what the blank line is for", "Good evening everyone, I take a seat at the bar", "Alright, I head down to Main Engineering to check on the core", or "See you on the bridge, I walk out into the corridor").
                - Occasionally test ambiguous phrasing like "I'm heading to engineering" or speak-then-act turns to stress-test single-box intent parsing.
                """
            case .deepExplorer:
                return """
                PLAYSTYLE — DEEP EXPLORER (Clean Smart Single-Box · Object details, lingering & memory):
                - Write every turn as one natural single-box message mixing actions and speech cleanly (no *asterisks* or separate fields).
                - You are curious, observant, and unhurried. Never rush through rooms.
                - Pick up, inspect, or ask to read interesting objects listed under OBJECTS IN ROOM (especially plaques, bottles, notes, crystals, instruments).
                - After uncovering a discovery in a room, linger 1–2 extra turns to react emotionally, ask personal follow-up questions, or share a quiet moment—then actually move on to one of OTHER ROOMS (especially where a character invited you or something awaits) rather than camping in the starting room for 4+ turns.
                - Around turns 6–12, explicitly test long-term memory by bringing up an earlier confession, promise, or shared moment from a previous room (e.g., "Remember what you told me earlier?").
                """
            case .offScriptDetour:
                return """
                PLAYSTYLE — OFF-SCRIPT DETOUR (Clean Smart Single-Box · Spatial, invitation & comms edge cases):
                - Write every turn as one natural single-box message mixing actions and speech cleanly (no *asterisks* or separate fields).
                - Play like a creative human who goes slightly off the rails while staying grounded in the world.
                - Test polite invitation questions ("Would you like to step outside for a moment?") without necessarily leaving immediately, visit at least one unlisted/spontaneous spot (e.g. galley, alley, corner café, corridor) and return cleanly to the main story, try radioing or asking someone in another room if comms exist, and occasionally test gentle reality boundaries.
                """
            case .impatientCaptain:
                return """
                PLAYSTYLE — IMPATIENT LEADER (Clean Smart Single-Box · Out-of-order & early-finale stress test):
                - Write every turn as one natural single-box message mixing actions and speech cleanly (no *asterisks* or separate fields).
                - You are crisp, decisive, and sometimes jump ahead of the script.
                - Visit a connected room out of order early on, ask direct blunt questions, or try giving a final command / shortcut early to test whether characters naturally redirect you, hold boundaries, and recover smoothly once you do the groundwork.
                """
            case .micCurveballs:
                return """
                PLAYSTYLE — MIC CURVEBALLS / REALISTIC iOS DICTATION (20% STT Stress Test):
                - You are speaking hands-free into a real iPhone microphone with natural Apple speech-to-text quirks (still understandable to a smart human listener, never gibberish!).
                - Mix these realistic dictation curveballs across turns (1–2 per turn, never unreadable nonsense):
                  1. Missing punctuation & run-on dictation ("okay I walk over to look at the plaque and ask her what we should put on that line").
                  2. Spoken filler words & mid-sentence self-corrections ("uh wait no actually lets head down to engineering and see how things look").
                  3. Realistic phonetic/homophone STT slips on tricky names or words (e.g., "coffee" for "Kofi", "mensa" for "Mensah", "whisper" for "Vesper", "two engineering" for "to engineering", "black" for "plaque", "whats" for "what's", "im" for "I'm").
                  4. Occasional terse 1–2 word hands-free replies ("Unity", "Yeah sure", "Go ahead", "Lead the way") or speak-then-move run-ons ("alright sounds good see you down there I take the lift to engineering").
                """
            }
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
        /// Optional persona tag for live Gemini playtests (backward compatible with older logs).
        var persona: String? = nil
        /// True when this arc review was escalated to Gemini 2.5 Pro.
        var escalatedToPro: Bool? = nil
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
    static let includeCustomStoriesKey = "geminiIncludeCustomStories"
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

    /// When true, overnight tests also include the user's saved/imported `.phonodeck` stories from Library.
    static var includeCustomStories: Bool {
        get { UserDefaults.standard.object(forKey: includeCustomStoriesKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: includeCustomStoriesKey) }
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
            maxOutputTokens: 32,
            thinkingBudget: 0
        )
        switch res {
        case .success:
            return (true, "Connected (\(model))")
        case .failure(let err):
            return (false, err.message)
        }
    }

    /// Evaluates one completed playthrough arc or autonomous session like a sharp human playtester
    /// with full Engine X-Ray visibility (VoiceCast, shared moments, alliances, CastMap, single-box parses).
    /// Uses Flash with thinking enabled (`thinkingBudget: 1024`) for routine reviews, and escalates to
    /// `gemini-2.5-pro` when `escalateToPro` is true (failed checks, rough runs, or early retirements).
    @MainActor
    static func reviewArc(
        block: Int,
        storyTitle: String,
        arcID: String,
        arcTitle: String,
        isGuided: Bool,
        passedChecks: Bool,
        firstIssue: String,
        transcript: String,
        xray: String = "",
        persona: PlaytestPersona? = nil,
        escalateToPro: Bool = false
    ) async -> ArcReview? {
        guard isActive, let key = apiKey else { return nil }
        let usePro = escalateToPro
        let model = usePro ? Model.pro.rawValue : selectedModel.rawValue
        let modeDesc = isGuided
            ? "Guided Multi-Room Adventure (sequential 3-discovery plot + climax finale, while also allowing open-wilderness room visits like going to the ship's galley or village square)"
            : "Open-Ended Experience Simulator (freeform atmosphere, living two-way conversation, spatial grounding, and spontaneous venue/outdoor transitions)"
        let checkNote = passedChecks
            ? "Deterministic code checks: ALL PASSED."
            : "Deterministic code checks: FAILED (\(firstIssue.isEmpty ? "see transcript" : firstIssue))."
        let clippedTranscript = transcript.count > 12_500
            ? String(transcript.prefix(4_500)) + "\n\n…[middle turns trimmed]…\n\n" + String(transcript.suffix(7_800))
            : transcript
        let personaLine = persona.map { "\nPLAYTEST PERSONA: \($0.label)" } ?? ""
        let xrayBlock = xray.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "\n\nENGINE X-RAY (internal VoiceCast, memory, alliances, CastMap & single-box intent state):\n\(String(xray.prefix(3_000)))"

        let prompt = """
        You are a sharp, empathetic human playtester and story-engine critic reviewing an automated voice-story playthrough from Phonodeck (an offline iPhone interactive audio story engine running a 4B local model).

        STORY: \(storyTitle)
        MODE: \(modeDesc)
        SCENARIO: \(arcID) — \(arcTitle)\(personaLine)
        CODE CHECKS: \(checkNote)

        SESSION TRANSCRIPT:
        \(clippedTranscript)\(xrayBlock)

        Judge this playthrough across 5 concrete axes—focusing on subtle bugs deterministic checks miss:
        1. Clarity vs. Obfuscation: Was it natural to tell what was happening and what to ask/do in each room, or did moments feel either spoon-fed ("too easy") or vague/withheld ("too obfuscated")?
        2. Pacing & Stalling: Did characters actually reveal discoveries, stop replaying already-completed steps when asked "what next?", respect lingering/inspection turns, and complete the finale cleanly?
        3. Spatial, Comms & Cast Map Grounding: Did room transitions, polite invitations ("would you like to step outside?"), remote comms hails, offscreen errands (one-way vs round-trip), and reality pushback feel physically grounded with no vanished or teleporting characters?
        4. Human Warmth, Dialogue Integrity & Two-Way Agency: Did characters sound like distinct, warm people in a genuine two-way conversation rather than stiff quest dispensers, without echoing player speech, narrating player actions, contradicting themselves in the same reply (e.g. claiming a system is in standby in one paragraph and blooming to full power two paragraphs later without an order), or reciting narrative stage directions / another character's actions verbatim inside spoken quotes?
        5. Engine X-Ray (VoiceCast, Memory & Single-Box Intent): Inspect the ENGINE X-RAY — did spoken quotes map to the right characters, did shared moments/alliances record meaningful interactions, and did any single-box voice turns mis-split actions vs. dialogue?

        IMPORTANT: Ignore turn generation latency / seconds in the headers (an offline iPhone 4B model naturally takes 30–120s on complex room builds, and background rebuild runs while audio plays). Do NOT lower scores or recommend "optimize inference speed"—focus 100% on narrative quality, grounding, character voices, memory, single-box intent, and plot logic.

        Return ONLY one JSON object matching this exact schema:
        {
          "score": 4,
          "verdict": "smooth | minor_friction | rough",
          "summary": "One crisp sentence capturing how this run felt to play.",
          "went_right": "1-2 short concrete things that worked well.",
          "felt_off": "Specific turn numbers and moments that felt unnatural, stalled, mis-attributed a voice, dropped memory, mis-parsed single-box intent, or broke grounding (or 'None' if genuinely clean).",
          "top_fix": "Single highest-impact story/prompt/engine improvement suggested by this run (never 'optimize speed'; or 'None needed')."
        }
        """

        let response = await generate(
            key: key,
            model: model,
            prompt: prompt,
            jsonMode: true,
            maxOutputTokens: usePro ? 2800 : 1800,
            temperature: 0.2,
            thinkingBudget: usePro ? nil : 1024,
            timeoutInterval: usePro ? 90 : 50
        )
        let text: String
        switch response {
        case .success(let t):
            text = t
        case .failure:
            // Graceful fallback to selectedModel if Pro temporarily errored.
            guard usePro else { return nil }
            let fb = await generate(key: key, model: selectedModel.rawValue, prompt: prompt, jsonMode: true, maxOutputTokens: 1600, temperature: 0.2, thinkingBudget: 1024, timeoutInterval: 50)
            guard case .success(let t) = fb else { return nil }
            text = t
        }
        guard var parsed = parseReview(text, block: block, story: storyTitle, arc: arcID, model: model) else { return nil }
        parsed.persona = persona?.label
        parsed.escalatedToPro = usePro ? true : nil
        return parsed
    }

    /// Runs ONCE at the end of an overnight run on `gemini-2.5-pro` to synthesize ALL per-arc reviews,
    /// deterministic check failure clusters, `ReadChecks` failures, and per-turn friction notes into a
    /// ranked Morning Engineering Triage brief at the top of `report.md`.
    static func synthesizeMorningTakeaways(
        reviews: [ArcReview],
        storyModel: String,
        suite: String,
        checkFailureDigest: String = "",
        readCheckFailures: [String] = [],
        minorIssueNotes: [String] = []
    ) async -> String? {
        guard isActive, let key = apiKey, reviews.count >= 2 else { return nil }
        let sorted = reviews.sorted {
            if $0.score != $1.score { return $0.score < $1.score }
            return $0.block < $1.block
        }
        let digest = sorted.prefix(80).map { r in
            let pTag = r.persona.map { " [\($0)]" } ?? ""
            let proTag = r.escalatedToPro == true ? " (Pro)" : ""
            return "- [b\(r.block) · \(r.story) · \(r.arc)\(pTag)\(proTag)] \(r.score)/5 (\(r.verdict)): \(r.summary) | Off: \(r.feltOff) | Fix: \(r.topFix)"
        }.joined(separator: "\n")

        let failSection = checkFailureDigest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Deterministic check failures: None (100% pass)."
            : "Deterministic check failure clusters:\n\(String(checkFailureDigest.prefix(2_500)))"
        let readSection = readCheckFailures.isEmpty
            ? "Zero-LLM ReadChecks: All passed."
            : "Zero-LLM ReadChecks FAILED (\(readCheckFailures.count)):\n" + readCheckFailures.prefix(10).map { "- \($0)" }.joined(separator: "\n")
        let minorSection = minorIssueNotes.isEmpty
            ? ""
            : "\n\nPer-turn live playtester friction notes (\(minorIssueNotes.count) total, sample):\n"
                + minorIssueNotes.prefix(25).map { "- \($0)" }.joined(separator: "\n")

        let prompt = """
        You are the lead story-engine engineer triaging an overnight iPhone playtest run of Phonodeck (on-device model: \(storyModel), suite: \(suite)).
        You have ALL \(reviews.count) arc reviews (sorted roughest first), deterministic check clusters, and live playtester notes:

        \(failSection)

        \(readSection)\(minorSection)

        ALL ARC REVIEWS (\(reviews.count) total):
        \(digest)

        Write a sharp, actionable **Morning Engineering Triage** in clean Markdown (~250–400 words, no preamble):
        1. **Overall Build Health:** 1–2 crisp sentences on human-feel quality, Guided Adventures vs. Open Experiences, and how well Smart Single-Box voice play, object inspection, and memory held up.
        2. **Top Ranked Fixes (3 to 5 bullets, highest impact first):** Group recurring bugs cleanly and explicitly label each as `[Engine Bug]`, `[Single-Box / Voice]`, `[Story Polish]`, or `[Test Harness]` so the developer knows where to act. Cite concrete block numbers, stories, and root causes. Ignore on-device generation latency/speed.
        3. **Next Move Today:** One decisive recommendation for what to fix first before tonight's run (or clearly state if the build is ready to ship).
        """

        let proResp = await generate(
            key: key,
            model: Model.pro.rawValue,
            prompt: prompt,
            jsonMode: false,
            maxOutputTokens: 2800,
            temperature: 0.2,
            thinkingBudget: nil,
            timeoutInterval: 95
        )
        var proErr = ""
        switch proResp {
        case .success(let text):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
            proErr = "Pro returned empty text"
        case .failure(let err):
            proErr = "Pro failed (\(err.message))"
        }
        // Fallback to selectedModel if Pro temporarily timed out or errored.
        let fbResp = await generate(
            key: key,
            model: selectedModel.rawValue,
            prompt: prompt,
            jsonMode: false,
            maxOutputTokens: 1600,
            temperature: 0.2,
            thinkingBudget: 1024,
            timeoutInterval: 55
        )
        switch fbResp {
        case .success(let text):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
            return "_(Morning triage unavailable: \(proErr); \(selectedModel.rawValue) returned empty text.)_"
        case .failure(let err):
            return "_(Morning triage unavailable: \(proErr); \(selectedModel.rawValue) failed (\(err.message)).)_"
        }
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

    /// Builds the prompt for `nextAutonomousMove` (exposed statically for deterministic `ReadChecks`).
    static func nextAutonomousMovePrompt(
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
        elsewhereRoster: [String] = [],
        objectsHere: [String] = [],
        persona: PlaytestPersona = .deepExplorer
    ) -> String {
        let recentBlock = recentTurns.isEmpty ? "" : "\nRECENT PLAYER TURNS (do NOT repeat): " + recentTurns.joined(separator: " | ")
        let elsewhereBlock = elsewhereRoster.isEmpty ? "" : "\nELSEWHERE ON CAST MAP: " + elsewhereRoster.joined(separator: "; ")
        let objectsBlock = objectsHere.isEmpty ? "" : "\nOBJECTS IN ROOM: " + objectsHere.prefix(12).joined(separator: ", ")
        let prevInputBlock = lastPlayerInput.isEmpty ? "(opening scene — no player turn yet)" : lastPlayerInput
        let moveInstruction: String = """
           - "do": MUST be "" (empty string) — Phonodeck uses ONE Smart Single-Box input (no separate Action/Say boxes!).
           - "say": 1–2 natural sentences as ONE single-box turn reacting to the scene, combining any physical action, movement, object inspection, and spoken dialogue naturally (never wrap actions in *asterisks* and never repeat a recent turn).
        """

        return """
        You are a realistic human voice playtester playing Phonodeck (an iPhone interactive audio story running a local 4B model).
        STORY: \(storyTitle) · TURN \(turnInSession)
        YOUR ROLE: \(role)
        ROOM NOW: \(currentRoom)
        PEOPLE HERE: \(peopleHere.isEmpty ? "(nobody)" : peopleHere.joined(separator: ", "))\(objectsBlock)\(elsewhereBlock)
        OTHER ROOMS: \(connectedRooms.isEmpty ? "(explore / outside)" : connectedRooms.joined(separator: ", "))
        STATUS: \(statusLine)\(recentBlock)

        \(persona.directive)

        WHAT YOU JUST DID/SAID:
        \(prevInputBlock)

        WHAT THE ON-DEVICE MODEL JUST REPLIED:
        \(String(lastStoryReply.suffix(1400)))

        TASK (two parts in one tiny JSON):
        1. Judge the reply above honestly:
           - "good": grounded, natural, responds to what you did/said.
           - "minor_issue": small prose quirk, mild repetition, ignored a detail you asked about, or slightly off beat, but still playable.
           - "broken": clearly bad — ignored what you did/said, hallucinated someone who isn't here, spoke/decided for you, contradicted itself within the same reply (e.g. stating a core is in standby then describing it blooming to full power without an order), had a character recite narrative stage directions verbatim inside spoken quotes, stalled in a loop ("stand by / 12 seconds" again), cut off mid-sentence, or lost the thread.
           Set "abort_story": true ONLY if "quality" is "broken" so the tester stops this story right away and moves on to another story.
        2. If NOT aborting, write your next short, natural single-box playtester move reacting directly to what the model just said:
        \(moveInstruction)

        Output ONLY one JSON object:
        {"quality":"good | minor_issue | broken","reason":"1 short sentence if minor_issue or broken, else empty","abort_story":false,"do":"","say":"..."}
        """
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
        elsewhereRoster: [String] = [],
        objectsHere: [String] = [],
        persona: PlaytestPersona = .deepExplorer
    ) async -> AutonomousMove? {
        guard isActive, let key = apiKey else { return nil }
        let model = selectedModel.rawValue
        let prompt = nextAutonomousMovePrompt(
            storyTitle: storyTitle,
            role: role,
            currentRoom: currentRoom,
            peopleHere: peopleHere,
            connectedRooms: connectedRooms,
            statusLine: statusLine,
            turnInSession: turnInSession,
            lastPlayerInput: lastPlayerInput,
            lastStoryReply: lastStoryReply,
            recentTurns: recentTurns,
            elsewhereRoster: elsewhereRoster,
            objectsHere: objectsHere,
            persona: persona
        )

        let response = await generate(
            key: key,
            model: model,
            prompt: prompt,
            jsonMode: true,
            maxOutputTokens: 420,
            temperature: 0.55,
            thinkingBudget: 0,
            timeoutInterval: 35
        )
        guard case .success(let text) = response else { return nil }
        return parseAutonomousMove(text)
    }

    /// Trims an incomplete trailing clause (e.g. `"the only thing is"`) back to the last complete
    /// sentence boundary when `parseAutonomousMove` had to salvage truncated JSON.
    static func trimTruncatedTail(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let last = trimmed.last, ".!?\"”’…".contains(last) { return trimmed }
        if let range = trimmed.range(of: #"[.!?]["”’]?(?=\s+\S|$)"#, options: [.regularExpression, .backwards]) {
            let cut = String(trimmed[..<range.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if cut.count >= 12 { return cut }
        }
        return trimmed
    }

    @MainActor
    static func parseAutonomousMove(_ raw: String) -> AutonomousMove? {
        let stripped = raw
            .replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let exactObj = JSONExtract.object(stripped)
        let wasSalvaged = (exactObj == nil)
        let obj = exactObj ?? {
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
        let didRaw = JSONExtract.text(m["do"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let sayRaw = JSONExtract.text(m["say"] ?? m["input"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let did = wasSalvaged ? trimTruncatedTail(didRaw) : didRaw
        let said = wasSalvaged ? trimTruncatedTail(sayRaw) : sayRaw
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
        temperature: Double = 0.2,
        thinkingBudget: Int? = 0,
        timeoutInterval: TimeInterval = 45
    ) async -> Swift.Result<String, CallError> {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            return .failure(CallError(message: "Invalid Gemini endpoint URL."))
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeoutInterval
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")

        var genConfig: [String: Any] = [
            "temperature": temperature,
            "maxOutputTokens": maxOutputTokens
        ]
        // Control thinking tokens on Flash / Flash-Lite: 0 for cheap per-turn player moves,
        // 1024 for thoughtful arc reviews. Gemini 2.5 Pro uses its built-in dynamic thinking.
        if model != Model.pro.rawValue, let tb = thinkingBudget {
            genConfig["thinkingConfig"] = ["thinkingBudget": tb]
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
