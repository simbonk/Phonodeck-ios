import AVFoundation
import Foundation

/// Assigns a distinct, stable voice to each character in a story and splits streamed story text
/// into Narration vs. Character Dialogue segments so Phonodeck plays like a true multi-voice audio drama.
struct VoiceCast {
    /// Settings toggle (on by default).
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "multiVoiceCast") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "multiVoiceCast") }
    }

    enum Gender { case male, female, neutral }

    struct CharacterVoice: Equatable {
        let name: String
        let firstName: String
        let lastName: String
        let fullRole: String
        let roleHead: String
        let gender: Gender
        let voiceHint: String
        let kokoroVoice: String
        let qwenVoice: String
        let appleVoiceID: String?
        let applePitch: Float
    }

    struct Segment {
        let text: String
        let speaker: CharacterVoice?
        let isDialogue: Bool
    }

    let characters: [CharacterVoice]
    let defaultSpeakerName: String

    static let empty = VoiceCast(characters: [], defaultSpeakerName: "")

    /// Shared story-level hint for voice accent and casting tone (used by both live narration and tap-to-replay).
    static func worldHint(for a: Adventure) -> String {
        let noRomance = a.setup.romance.lowercased().contains("no romance") ? " [no_romance]" : ""
        return [
            a.setup.world,
            a.setup.feeling,
            a.setup.goal,
            a.setup.hook,
            a.setup.dossier?.voiceAndVocabulary ?? "",
            a.setup.describe
        ].joined(separator: " ") + noRomance
    }

    /// Deterministically casts distinct voices for everyone in `cast`, avoiding collision with
    /// the user's chosen Narrator voice.
    @MainActor
    static func build(cast: [LoreEntry], facts: [String], narratorKokoro: String, narratorAppleID: String?, defaultSpeaker: String, worldHint: String = "") -> VoiceCast {
        let people = cast.filter { !$0.isPlayer && !$0.name.isEmpty }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
        guard !people.isEmpty else { return .empty }

        // Reserve `af_nicole` (whispered/sultry) strictly for a targeted romantic interest in a
        // romantic story; never put her in the general female pool for everyday/professional roles.
        let femaleUS = ["af_bella", "af_sarah", "af_heart"]
        let femaleUK = ["bf_emma", "bf_isabella"]
        let maleUSDeep = ["am_adam", "am_fenrir", "am_michael"]
        let maleUSLight = ["am_fenrir", "am_adam", "am_michael"]
        let maleUKDeep = ["bm_george", "bm_lewis", "bm_fable"]
        let maleUKLight = ["bm_fable", "bm_lewis", "bm_george"]

        var usedKokoro: Set<String> = [narratorKokoro]
        let installedApple = Narrator.appleVoices.filter { $0.identifier != narratorAppleID }
        var usedApple: Set<String> = []
        if let narratorAppleID { usedApple.insert(narratorAppleID) }

        let genericRoles: Set<String> = ["man", "woman", "girl", "boy", "lady", "person", "guy", "one", "figure", "stranger", "friend", "guest"]
        let ukPat = #"\b(british|english|england|scottish|scotland|irish|ireland|welsh|wales|london|yorkshire|durham|geordie|pitmatic|gateshead|chopwell|blaydon|high spen|tyneside|northumbrian|northumberland|northern|sunderland|darlington|cockney|posh|public[- ]school|received pronunciation|oxford|cambridge|lancashire|manchester|liverpool|scouse|birmingham|bristol|cornwall|cornish|devon|edinburgh|glasgow|belfast|victorian|edwardian|royal navy|raf|dli|uk)\b"#
        let nonUKPat = #"\b(american|u\.s\.|texas|texan|brooklyn|boston|new york|southern drawl|midwest|californian|french|québécois|quebecois|german|prussian|russian|italian|spanish|hungarian|norwegian|swedish|austrian|cape town|south african|australian|canadian|japanese|chinese|indian|vulcan|bajoran|bolian|tellarite|klingon)\b"#
        let romanticStoryPat = #"\b(romanc(?:e|es|ing)|romantic|love\s+story|love\s+interest|falling\s+in\s+love|courtship|affair|passion(?:ate)?|flirt(?:ing|atious)?|seduction|seductive|first\s+date|blind\s+date|candlelit\s+date|lovers?)\b"#
        let romanticTargetPat = #"\b(love\s+interest|romantic\s+(?:interest|lead|partner|tension|spark)|paramour|lover|crush|old\s+flame|sweetheart|fianc[eé]e?|girlfriend|seductive|sultry|flirt(?:atious|ing)?|secretly\s+in\s+love|pining\s+for|drawn\s+to\s+you)\b"#
        let worldLow = worldHint.lowercased()
        let worldContext = (worldHint + " " + facts.joined(separator: " ")).lowercased()
        let worldWantsUK = worldContext.range(of: ukPat, options: .regularExpression) != nil
        let romanceDisabled = worldLow.contains("[no_romance]") || worldLow.contains("no romance")
        let storyIsRomantic = !romanceDisabled && worldLow.range(of: romanticStoryPat, options: .regularExpression) != nil

        func isRomanticTarget(_ c: LoreEntry) -> Bool {
            guard storyIsRomantic else { return false }
            let profile = [c.role, c.desc, c.ties, c.wants, c.privateLife, c.voice].joined(separator: " ").lowercased()
            return profile.range(of: romanticTargetPat, options: .regularExpression) != nil
        }

        func pronoun(for c: LoreEntry) -> Gender {
            if let f = facts.first(where: { $0.hasPrefix(c.name + " uses ") }) {
                let low = f.lowercased()
                if low.contains("she") { return .female }
                if low.contains("he") { return .male }
                return .neutral
            }
            if let inferred = PrebuiltWorlds.inferPronouns(ownTexts: [c.habit, c.wants, c.privateLife, c.looks, c.wears, c.voice, c.desc]) {
                if inferred.contains("she") { return .female }
                if inferred.contains("he") { return .male }
            }
            return .neutral
        }

        func pickKokoro(gender: Gender, hint: String, romanticLead: Bool, index: Int) -> String {
            let low = hint.lowercased()
            let explicitNonUK = low.range(of: nonUKPat, options: .regularExpression) != nil
            let wantsUK = low.range(of: ukPat, options: .regularExpression) != nil || (worldWantsUK && !explicitNonUK)
            let wantsDeep = low.range(of: #"\b(deep|low|rough|gravel|gruff|clipped|steady|measured|baritone|calm|dry|serious|weathered)\b"#, options: .regularExpression) != nil
            if gender == .female && romanticLead && !wantsUK && !usedKokoro.contains("af_nicole") {
                usedKokoro.insert("af_nicole")
                return "af_nicole"
            }
            let primaryPool: [String]
            let overflowPool: [String]
            switch gender {
            case .female:
                primaryPool = wantsUK ? femaleUK : femaleUS
                overflowPool = wantsUK ? [] : femaleUK
            case .male:
                if wantsUK {
                    // Preserve authentic British accents (bm_*) even when cast size exceeds the 3 UK male voices.
                    primaryPool = wantsDeep ? maleUKDeep : maleUKLight
                    overflowPool = []
                } else {
                    primaryPool = wantsDeep ? maleUSDeep : maleUSLight
                    overflowPool = wantsDeep ? maleUKDeep : maleUKLight
                }
            case .neutral:
                primaryPool = (index % 2 == 0) ? (femaleUS + maleUSLight) : (maleUSLight + femaleUS)
                overflowPool = []
            }
            let searchPool = primaryPool + overflowPool
            if let free = searchPool.first(where: { !usedKokoro.contains($0) }) {
                usedKokoro.insert(free)
                return free
            }
            let nonNarrator = primaryPool.filter { $0 != narratorKokoro }
            let fallback = nonNarrator.isEmpty ? searchPool : nonNarrator
            return fallback[index % max(1, fallback.count)]
        }

        func pickApple(gender: Gender, index: Int) -> (String?, Float) {
            let preferredNames: [String] = gender == .female
                ? ["Samantha", "Ava", "Zoe", "Allison", "Karen", "Martha", "Moira", "Tessa", "Serena", "Victoria"]
                : gender == .male
                ? ["Daniel", "Aaron", "Alex", "Arthur", "Oliver", "Tom", "Evan", "Nathan", "Lee", "Jamie"]
                : []
            if let match = installedApple.first(where: { v in
                !usedApple.contains(v.identifier) && preferredNames.contains(where: { v.name.localizedCaseInsensitiveContains($0) })
            }) {
                usedApple.insert(match.identifier)
                return (match.identifier, 1.0)
            }
            if let anyFree = installedApple.first(where: { !usedApple.contains($0.identifier) }) {
                usedApple.insert(anyFree.identifier)
                let pitch: Float = gender == .male ? 0.94 : gender == .female ? 1.06 : 1.0
                return (anyFree.identifier, pitch)
            }
            let pitch: Float = gender == .male ? 0.92 : gender == .female ? 1.08 : (index % 2 == 0 ? 0.96 : 1.04)
            return (nil, pitch)
        }

        var assigned: [CharacterVoice] = []
        for (i, c) in people.enumerated() {
            let g = pronoun(for: c)
            let hint = c.voice.isEmpty ? c.desc : c.voice
            let kokoro = pickKokoro(gender: g, hint: hint, romanticLead: isRomanticTarget(c), index: i)
            let qwenBase = (g == .male && i % 2 == 0) ? "Aiden" : "Ryan"
            let cleanHint = hint.trimmingCharacters(in: CharacterSet(charactersIn: ". \n"))
            let qwen = cleanHint.isEmpty ? qwenBase : "\(qwenBase), \(cleanHint.prefix(90))."
            let (appleID, pitch) = pickApple(gender: g, index: i)
            let fullRole = Continuity.roleLabel(c.role).lowercased().replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
            let rawHead = fullRole.split(separator: " ").last.map(String.init) ?? ""
            let roleHead = (rawHead.count >= 4 && !genericRoles.contains(rawHead)) ? rawHead : ""
            let nameWords = c.name.split(separator: " ").map { String($0).lowercased() }
            let rawLast = (nameWords.count >= 2 && !["the", "a", "an"].contains(nameWords[0])) ? (nameWords.last ?? "") : ""
            let lastName = (rawLast.count >= 4 && !genericRoles.contains(rawLast)) ? rawLast : ""
            assigned.append(CharacterVoice(
                name: c.name,
                firstName: Cards.first(c.name).lowercased(),
                lastName: lastName,
                fullRole: fullRole,
                roleHead: roleHead,
                gender: g,
                voiceHint: hint,
                kokoroVoice: kokoro,
                qwenVoice: qwen,
                appleVoiceID: appleID,
                applePitch: pitch
            ))
        }
        return VoiceCast(characters: assigned, defaultSpeakerName: defaultSpeaker)
    }

    private static let speechVerbs = #"(?:says|said|asks|asked|replies|replied|answers|answered|adds|added|mutters|muttered|whispers|whispered|murmurs|murmured|chuckles|chuckled|laughs|laughed|calls|called|continues|continued|repeats|repeated|offers|offered|teases|teased|tells|told|corrects|corrected|interrupts|interrupted|grumbles|grumbled|sighs|sighed|speaks|spoke|chimes|chimed|pipes|piped)"#

    private static let invertedSpeechVerbs = #"(?:says|said|asks|asked|replies|replied|answers|answered|adds|added|mutters|muttered|whispers|whispered|murmurs|murmured|chuckles|chuckled|laughs|laughed|calls|called|continues|continued|repeats|repeated|grumbles|grumbled|sighs|sighed|speaks|spoke)"#

    private static let transitiveVerbs = #"(?:watch|watches|watched|watching|eye|eyes|eyed|eyeing|see|sees|saw|seeing|notice|notices|noticed|noticing|hear|hears|heard|hearing|tell|tells|told|telling|ask|asks|asked|asking|hand|hands|handed|handing|pass|passes|passed|passing|offer|offers|offered|offering|show|shows|showed|showing|face|faces|faced|facing|ignore|ignores|ignored|ignoring|study|studies|studied|studying|leave|leaves|left|leaving|catch|catches|caught|catching|mention|mentions|mentioned|mentioning|address|addresses|addressed|addressing|remind|reminds|reminded|reminding|warn|warns|warned|warning|join|joins|joined|joining|follow|follows|followed|following|meet|meets|met|meeting|greet|greets|greeted|greeting|acknowledge|acknowledges|acknowledged|acknowledging|confirm|confirms|confirmed|confirming|echo|echoes|echoed|echoing|reference|references|referenced|referencing|check|checks|checked|checking|read|reads|reading|second|seconds|seconded|seconding|back|backs|backed|backing)"#

    private static let subordinateClausePattern = #"\b(?:where|while|who|whom|whose|which|when|whenever|until|before|after|since|though|although|because|as)\b[^,;—–.!?]*"#

    private static let prepositionalPhrasePattern = #"\b(?:toward|towards|at|past|behind|beside|near|about|of|to|for|with|from|than|like|into|onto|over|across|against|around|between|opposite|by|in|on|under|along|through)\b(?:\s+(?!and\b|but\b|then\b|so\b|yet\b)[^,;—–.!?\s]+)*"#

    private func subjectPatterns(for c: CharacterVoice, namedOnly: Bool = false) -> [String] {
        var pats = [#"\b"# + NSRegularExpression.escapedPattern(for: c.name.lowercased()) + #"\b"#]
        if c.firstName.count >= 3 && !c.lastName.isEmpty {
            let fullBare = c.firstName + " " + c.lastName
            if fullBare != c.name.lowercased() {
                pats.append(#"\b"# + NSRegularExpression.escapedPattern(for: fullBare) + #"\b"#)
            }
        }
        if c.firstName.count >= 3 {
            pats.append(#"\b"# + NSRegularExpression.escapedPattern(for: c.firstName) + #"\b"#)
        }
        if !c.lastName.isEmpty, characters.filter({ $0.lastName == c.lastName }).count == 1 {
            pats.append(#"\b"# + NSRegularExpression.escapedPattern(for: c.lastName) + #"\b"#)
        }
        if c.fullRole.count >= 4 {
            pats.append(#"\b(?:the\s+)?"# + NSRegularExpression.escapedPattern(for: c.fullRole) + #"\b"#)
        }
        if !c.roleHead.isEmpty {
            // Require definite article so adjective uses like "his regular coffee" never match "the regular".
            pats.append(#"\bthe\s+(?:[a-z'-]+\s+){0,2}"# + NSRegularExpression.escapedPattern(for: c.roleHead) + #"\b"#)
        }
        if !namedOnly {
            if c.gender == .male, characters.filter({ $0.gender == .male }).count == 1 {
                pats.append(#"\bhe\b"#)
            }
            if c.gender == .female, characters.filter({ $0.gender == .female }).count == 1 {
                pats.append(#"\bshe\b"#)
            }
        }
        return pats
    }

    private func targetPatterns(for c: CharacterVoice) -> [String] {
        var pats = [NSRegularExpression.escapedPattern(for: c.name.lowercased())]
        if c.firstName.count >= 3 { pats.append(NSRegularExpression.escapedPattern(for: c.firstName)) }
        if !c.lastName.isEmpty { pats.append(NSRegularExpression.escapedPattern(for: c.lastName)) }
        if c.fullRole.count >= 4 { pats.append(NSRegularExpression.escapedPattern(for: c.fullRole)) }
        if !c.roleHead.isEmpty { pats.append(NSRegularExpression.escapedPattern(for: c.roleHead)) }
        return pats
    }

    private func lastMatch(of pattern: String, in text: String) -> String.Index? {
        var found: String.Index? = nil
        var start = text.startIndex
        while start < text.endIndex,
              let r = text.range(of: pattern, options: .regularExpression, range: start..<text.endIndex) {
            found = r.lowerBound
            start = r.upperBound > start ? r.upperBound : text.index(after: start)
        }
        return found
    }

    private func stripSubordinateClauses(in sentence: String) -> String {
        sentence.replacingOccurrences(of: Self.subordinateClausePattern, with: " ", options: .regularExpression)
    }

    private func stripNonSubjectClauses(in sentence: String) -> String {
        var s = stripSubordinateClauses(in: sentence)
        s = s.replacingOccurrences(of: Self.prepositionalPhrasePattern, with: " ", options: .regularExpression)
        for c in characters {
            for t in targetPatterns(for: c) {
                let objPat = #"\b"# + Self.transitiveVerbs + #"\s+(?:the\s+(?:[a-z'-]+\s+){0,2}|a\s+|an\s+)?"# + t + #"(?:'s|’s)?\b"#
                s = s.replacingOccurrences(of: objPat, with: " ", options: .regularExpression)
                // Strip any present-participle object ("acknowledging Walt's assessment", "echoing Nadia's warning")
                // so a mentioned colleague never overrides the sentence's grammatical subject.
                let ingObjPat = #"\b[a-z]{3,}ing\s+(?:the\s+(?:[a-z'-]+\s+){0,2}|a\s+|an\s+)?"# + t + #"(?:'s|’s)?\b"#
                s = s.replacingOccurrences(of: ingObjPat, with: " ", options: .regularExpression)
                // Strip trailing absolute participial background clauses (", the friendly regular still humming").
                let partPat = #"[,;—–]\s*(?:the\s+(?:[a-z'-]+\s+){0,2})?"# + t + #"\s+(?:still\s+|quietly\s+|softly\s+|slowly\s+)?[a-z]+ing\b[^,;—–.!?]*"#
                s = s.replacingOccurrences(of: partPat, with: " ", options: .regularExpression)
            }
        }
        return s
    }

    private func matchSpeechVerb(in sentence: String, isPostQuoteTag: Bool, namedOnly: Bool = false) -> CharacterVoice? {
        let stripped = stripSubordinateClauses(in: sentence)
        if isPostQuoteTag {
            // A post-quote dialogue tag for the PRECEDING quote must sit at the VERY START
            // of the narration immediately after the closing quote (`Tala calls out`, `says Oren`).
            // Never scan past the opening tag into a later clause (`she says, and Oren laughs,`)
            // or a subsequent speaker will steal this quote's voice!
            for c in characters {
                for sp in subjectPatterns(for: c, namedOnly: namedOnly) {
                    let direct = #"^[,;—–\s]*"# + sp + #"(?:\s+[a-z'-]+ly)?\s+"# + Self.speechVerbs + #"\b"#
                    if stripped.range(of: direct, options: .regularExpression) != nil {
                        return c
                    }
                    let inverted = #"^[,;—–\s]*"# + Self.invertedSpeechVerbs + #"\s+"# + sp + #"\b"#
                    if stripped.range(of: inverted, options: .regularExpression) != nil {
                        return c
                    }
                }
            }
            return nil
        }
        var best: (CharacterVoice, String.Index)? = nil
        for c in characters {
            for sp in subjectPatterns(for: c) {
                let pat = sp + #"(?:\s+[a-z'-]+ly)?\s+"# + Self.speechVerbs + #"\b"#
                if let idx = lastMatch(of: pat, in: stripped) {
                    if best == nil || idx > best!.1 { best = (c, idx) }
                }
            }
        }
        return best?.0
    }

    private func findLastSubject(in skeleton: String) -> CharacterVoice? {
        var best: (CharacterVoice, String.Index)? = nil
        for c in characters {
            for pat in subjectPatterns(for: c) {
                if let idx = lastMatch(of: pat, in: skeleton) {
                    if best == nil || idx > best!.1 { best = (c, idx) }
                }
            }
        }
        return best?.0
    }

    /// Finds the acting/speaking character in a narration cue (e.g. "Walter says", "the regular chuckles",
    /// "she whispers"), ignoring characters mentioned only in subordinate clauses, prepositional phrases,
    /// or as direct objects ("He turns to the neighbor stools where the friendly regular hums, then back to you." -> Walter).
    func matchSpeaker(in narration: String, isPostQuoteTag: Bool = false) -> CharacterVoice? {
        let low = narration.lowercased()
        guard low.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return nil }

        let sentences = low
            .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !sentences.isEmpty else { return nil }

        // For a post-quote attribution tag, only the opening clause of the first sentence belongs
        // to the preceding quote—stop before coordinating breaks that introduce the next speaker.
        let ordered: [String] = {
            guard isPostQuoteTag else { return Array(sentences.reversed()) }
            var first = sentences[0]
            if let cut = first.range(of: #"(?:[;—–]|,\s*(?:and|but|then|while|before|as)\b)"#, options: .regularExpression) {
                first = String(first[..<cut.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return first.isEmpty ? [] : [first]
        }()

        for sent in ordered {
            // 1. Explicit speaking-verb attribution ("she tells the bartender", "says Dolores").
            if let sp = matchSpeechVerb(in: sent, isPostQuoteTag: isPostQuoteTag) {
                return sp
            }
            // 2. Main-clause grammatical subject after stripping subordinate/prepositional/object mentions.
            let skeleton = stripNonSubjectClauses(in: sent)
            if let sp = findLastSubject(in: skeleton) {
                return sp
            }
            // 3. Unambiguous possessive pronoun fallback ("His voice drops low.", "Her eyes light up.").
            let hasHis = skeleton.range(of: #"\bhis\b"#, options: .regularExpression) != nil
            let hasHer = skeleton.range(of: #"\bher\b"#, options: .regularExpression) != nil
            if hasHis && !hasHer {
                let masc = characters.filter { $0.gender == .male }
                if masc.count == 1 { return masc[0] }
            }
            if hasHer && !hasHis {
                let fem = characters.filter { $0.gender == .female }
                if fem.count == 1 { return fem[0] }
            }
            // 4. Shared-surname fallback ("Inside, Hollis watches you..." when Earl & Marcus Hollis share a surname):
            // prefer defaultSpeakerName if they share it, otherwise the senior/proprietor role (or first match).
            let seniorWords = ["owner", "barber", "keeper", "boss", "old", "elder", "father", "mother", "captain", "proprietor"]
            for surname in Set(characters.map(\.lastName).filter { !$0.isEmpty }) {
                let pat = #"\b"# + NSRegularExpression.escapedPattern(for: surname) + #"\b"#
                if skeleton.range(of: pat, options: .regularExpression) != nil {
                    let group = characters.filter { $0.lastName == surname }
                    if let def = group.first(where: { $0.name.caseInsensitiveCompare(defaultSpeakerName) == .orderedSame }) { return def }
                    if let senior = group.first(where: { c in seniorWords.contains { c.fullRole.contains($0) } }) { return senior }
                    if let first = group.first { return first }
                }
            }
            // 5. Unambiguous single-character mention anywhere in the sentence (e.g. "as you approach
            // the stool where the old barber sits"), used only when no main-clause character subject
            // matched AND the main clause does not already have a 3rd-person pronoun subject
            // ("She glances toward the FIDO console where Diane Mercer is seated..." -> keep the
            // active speaker for "She" instead of stealing attribution onto Diane!).
            let hasMainPronoun = skeleton.range(of: #"\b(?:he|she|his|her)\b"#, options: .regularExpression) != nil
            if !isPostQuoteTag && !hasMainPronoun {
                let mentioned = characters.filter { c in
                    subjectPatterns(for: c).contains { pat in
                        pat != #"\bhe\b"# && pat != #"\bshe\b"# && sent.range(of: pat, options: .regularExpression) != nil
                    }
                }
                if mentioned.count == 1 { return mentioned[0] }
            }
        }
        return nil
    }

    /// True when the narration immediately following a closing quote is a dialogue tag for that quote
    /// (`"Bob," he repeats.` or `"Good?" she asks.`), rather than an unrelated next sentence (`"Good." Dolores hums.`).
    private func looksLikeDialogueTag(quote: String, after: String) -> Bool {
        let q = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = after.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return false }
        if let last = q.last, last == "," || last == "—" || last == "–" { return true }
        if let first = a.first, first.isLowercase { return true }
        let firstSentence = a.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).first ?? a
        return matchSpeechVerb(in: firstSentence.lowercased(), isPostQuoteTag: true) != nil
    }

    func character(named name: String) -> CharacterVoice? {
        guard !name.isEmpty else { return nil }
        return characters.first {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
                || $0.firstName == Cards.first(name).lowercased()
        }
    }

    /// Flexible lookup for LLM-returned speaker names (matches full name, first name, unique surname,
    /// or role label like "the bartender" / "the friendly regular").
    func character(matching raw: String) -> CharacterVoice? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = character(named: trimmed) { return exact }
        let low = trimmed.lowercased()
            .replacingOccurrences(of: #"^(the|a|an)\s+"#, with: "", options: .regularExpression)
        if let byRole = characters.first(where: { !$0.fullRole.isEmpty && ($0.fullRole == low || low.contains($0.fullRole) || $0.fullRole.contains(low)) }) {
            return byRole
        }
        if let byHead = characters.first(where: { !$0.roleHead.isEmpty && low.contains($0.roleHead) }) {
            return byHead
        }
        if let byLast = characters.first(where: { !$0.lastName.isEmpty && low == $0.lastName }) {
            return byLast
        }
        return nil
    }

    /// Repairs common small-model quotation mark slips paragraph-by-paragraph so an unclosed quote
    /// never bleeds across paragraph breaks, swallows narration, or inverts subsequent dialogue quotes:
    /// - Collapses accidental doubled quotes (`""Hello"` → `"Hello"`, `"Hello""` → `"Hello"`).
    /// - Ignores inch marks immediately following digits outside dialogue (`6" blade`, `5'10"`).
    /// - Closes unclosed opening quotes (`"` or `“`) cleanly at the end of their paragraph.
    /// - Inserts a missing opening quote when a paragraph contains an unmatched closing quote
    ///   (e.g., `Good morning, Captain," Ines says.` → `"Good morning, Captain," Ines says.`).
    static func repairQuotes(_ text: String) -> String {
        guard text.contains("\"") || text.contains("“") || text.contains("”") else { return text }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.map { repairParagraphQuotes(String($0)) }.joined(separator: "\n")
    }

    private static func isInchMark(at idx: Int, in chars: [Character], inQuote: Bool) -> Bool {
        !inQuote && chars[idx] == "\"" && idx > 0 && chars[idx - 1].isNumber
    }

    private static func repairParagraphQuotes(_ rawLine: String) -> String {
        guard rawLine.contains("\"") || rawLine.contains("“") || rawLine.contains("”") else { return rawLine }
        var line = rawLine.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
        if line.trimmingCharacters(in: .whitespaces).isEmpty { return rawLine }
        line = line.replacingOccurrences(of: #"(^|[\s(\[—–])""(?=\S)"#, with: "$1\"", options: .regularExpression)
        line = line.replacingOccurrences(of: #"(?<=\S)""($|[\s)\].,!?;:—–])"#, with: "\"$1", options: .regularExpression)

        var chars = Array(line)

        func remainingDialogueQuoteCount(after startIdx: Int) -> Int {
            var count = 0
            for j in (startIdx + 1)..<chars.count {
                let c = chars[j]
                if c == "\"" || c == "“" || c == "”" {
                    if c == "\"" && j > 0 && chars[j - 1].isNumber {
                        let nextCh: Character? = j + 1 < chars.count ? chars[j + 1] : nil
                        if nextCh == nil || nextCh!.isWhitespace || nextCh!.isLetter { continue }
                    }
                    count += 1
                }
            }
            return count
        }

        func openerInsertionIndex(before closeIdx: Int, minIdx: Int) -> Int {
            var k = closeIdx - 1
            while k > minIdx {
                let c = chars[k]
                if (c == "." || c == "!" || c == "?" || c == "…") && k + 1 < closeIdx && chars[k + 1].isWhitespace {
                    var isAbbrev = false
                    if c == "." {
                        var w = k - 1
                        while w >= minIdx && chars[w].isLetter { w -= 1 }
                        let wordStart = w + 1
                        let wordLen = k - wordStart
                        if wordLen >= 1 && wordLen <= 4 && chars[wordStart].isUppercase {
                            isAbbrev = true
                        }
                    }
                    if !isAbbrev {
                        var start = k + 1
                        while start < closeIdx && chars[start].isWhitespace { start += 1 }
                        if start < closeIdx { return start }
                    }
                }
                k -= 1
            }
            var start = minIdx
            while start < closeIdx && chars[start].isWhitespace { start += 1 }
            return start
        }

        var inQuote = false
        var openedWithCurly = false
        var lastQuoteEnd = 0
        var insertions: [(index: Int, char: Character)] = []

        for i in chars.indices {
            let ch = chars[i]
            if ch == "“" {
                inQuote = true
                openedWithCurly = true
            } else if ch == "”" {
                if inQuote {
                    inQuote = false
                    openedWithCurly = false
                    lastQuoteEnd = i + 1
                } else {
                    let insertAt = openerInsertionIndex(before: i, minIdx: lastQuoteEnd)
                    if insertAt < i { insertions.append((insertAt, "“")) }
                    lastQuoteEnd = i + 1
                }
            } else if ch == "\"" {
                if isInchMark(at: i, in: chars, inQuote: inQuote) { continue }
                if inQuote {
                    inQuote = false
                    openedWithCurly = false
                    lastQuoteEnd = i + 1
                } else {
                    let prev: Character? = i > 0 ? chars[i - 1] : nil
                    let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
                    let looksLikeClosing = prev != nil
                        && !prev!.isWhitespace
                        && !"([—–-".contains(prev!)
                        && (next == nil || next!.isWhitespace || ".,!?;:)]—–".contains(next!))
                    if looksLikeClosing && remainingDialogueQuoteCount(after: i) % 2 == 0 {
                        let insertAt = openerInsertionIndex(before: i, minIdx: lastQuoteEnd)
                        if insertAt < i { insertions.append((insertAt, "\"")) }
                        lastQuoteEnd = i + 1
                    } else {
                        inQuote = true
                        openedWithCurly = false
                    }
                }
            }
        }

        for ins in insertions.sorted(by: { $0.index > $1.index }) {
            chars.insert(ins.char, at: ins.index)
        }
        if inQuote {
            chars.append(openedWithCurly ? "”" : "\"")
        }
        return String(chars)
    }

    /// Paragraph-aware span splitter so unclosed quotes never bleed across paragraph breaks and
    /// next-paragraph narration is never mistaken for a post-quote dialogue tag on the previous quote.
    private static func splitSpansWithParagraphs(_ text: String) -> [(text: String, isDialogue: Bool, paragraph: Int)] {
        let repaired = repairQuotes(text)
        let lines = repaired.split(separator: "\n", omittingEmptySubsequences: false)
        var out: [(text: String, isDialogue: Bool, paragraph: Int)] = []
        var paraIdx = 0
        for rawLine in lines {
            let line = String(rawLine)
            guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let chars = Array(line)
            var rawSpans: [(text: String, isDialogue: Bool)] = []
            var buf = ""
            var inQuote = false
            for i in chars.indices {
                let ch = chars[i]
                if ch == "\"" {
                    if isInchMark(at: i, in: chars, inQuote: inQuote) {
                        buf.append(ch)
                        continue
                    }
                    if !buf.isEmpty { rawSpans.append((buf, inQuote)); buf = "" }
                    inQuote.toggle()
                } else if ch == "“" {
                    if !buf.isEmpty { rawSpans.append((buf, inQuote)); buf = "" }
                    inQuote = true
                } else if ch == "”" {
                    if !buf.isEmpty { rawSpans.append((buf, inQuote)); buf = "" }
                    inQuote = false
                } else {
                    buf.append(ch)
                }
            }
            if !buf.isEmpty { rawSpans.append((buf, inQuote)) }
            for span in rawSpans {
                let piece = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !piece.isEmpty else { continue }
                let isSpoken = span.isDialogue && piece.filter(\.isLetter).count >= 2
                out.append((piece, isSpoken, paraIdx))
            }
            paraIdx += 1
        }
        return out
    }

    /// Splits a full reply into ordered narration and spoken-quote spans.
    /// Every dialogue span with ≥2 letters corresponds 1-to-1 with `extractQuotes(_:)`.
    static func splitSpans(_ text: String) -> [(text: String, isDialogue: Bool)] {
        splitSpansWithParagraphs(text).map { ($0.text, $0.isDialogue) }
    }

    /// Extracts every spoken quote from `text`, in order, matching `segmentAttributed(_:quoteSpeakers:)`.
    static func extractQuotes(_ text: String) -> [String] {
        splitSpans(text).filter(\.isDialogue).map(\.text)
    }

    /// Returns each spoken quote paired with its immediately preceding narration and any same-paragraph
    /// following narration so the batched LLM speaker pass sees mid-paragraph pronoun switches ("She turns...")
    /// without next-paragraph action beats masquerading as post-quote dialogue tags.
    static func extractQuotesWithContext(_ text: String) -> [(quote: String, before: String, after: String)] {
        let spans = splitSpansWithParagraphs(text)
        var out: [(quote: String, before: String, after: String)] = []
        for idx in spans.indices where spans[idx].isDialogue {
            let before: String = (idx > 0 && !spans[idx - 1].isDialogue)
                ? spans[idx - 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            let after: String = (idx + 1 < spans.count && !spans[idx + 1].isDialogue && spans[idx + 1].paragraph == spans[idx].paragraph)
                ? spans[idx + 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            out.append((spans[idx].text, before, after))
        }
        return out
    }

    /// Sentinel returned by `StoryEngine.attributeQuoteSpeakers` for non-cast voices
    /// (ship's computer, PA announcement, intercom, unnamed outsider) so playback uses
    /// the neutral narrator voice instead of hijacking the previous NPC's voice.
    static let narratorSpeakerSentinel = "Narrator"

    /// Segments a complete reply using explicit per-quote speaker names returned by a batched LLM pass.
    /// Falls back cleanly to local speaker matching / `defaultSpeakerName` only if a slot is empty.
    func segmentAttributed(_ text: String, quoteSpeakers: [String]) -> [Segment] {
        guard !characters.isEmpty else {
            return [Segment(text: text, speaker: nil, isDialogue: false)]
        }
        let spans = Self.splitSpansWithParagraphs(text)
        var out: [Segment] = []
        var qIdx = 0
        var lastResolved: CharacterVoice? = nil
        for idx in spans.indices {
            let span = spans[idx]
            if !span.isDialogue {
                if let matched = matchSpeaker(in: span.text) { lastResolved = matched }
                out.append(Segment(text: span.text, speaker: nil, isDialogue: false))
            } else {
                let llmName = qIdx < quoteSpeakers.count ? quoteSpeakers[qIdx] : ""
                qIdx += 1
                var resolved: CharacterVoice? = nil
                let hasSameParagraphAfter = idx + 1 < spans.count
                    && !spans[idx + 1].isDialogue
                    && spans[idx + 1].paragraph == span.paragraph
                // Hard textual invariant: an explicit comma/lowercase post-quote dialogue tag immediately
                // after the closing quote on the same paragraph (`"Green light on final," Tala calls out`)
                // beats an LLM slip, whereas a new capitalized sentence or new paragraph belongs to the next beat.
                if hasSameParagraphAfter {
                    let qTrim = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let aTrim = spans[idx + 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let attachedTag = qTrim.last.map({ $0 == "," || $0 == "—" || $0 == "–" }) == true
                        || aTrim.first?.isLowercase == true
                    if attachedTag {
                        let firstSent = aTrim.lowercased()
                            .components(separatedBy: CharacterSet(charactersIn: ".!?\n")).first ?? ""
                        resolved = matchSpeechVerb(in: firstSent, isPostQuoteTag: true, namedOnly: true)
                    }
                }
                // Explicit non-cast / automated voice (e.g. ship's computer, intercom):
                // play with the neutral narrator voice (`speaker: nil`) instead of reusing `lastResolved`.
                if resolved == nil,
                   llmName.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(Self.narratorSpeakerSentinel) == .orderedSame {
                    out.append(Segment(text: span.text, speaker: nil, isDialogue: true))
                    continue
                }
                if resolved == nil {
                    resolved = character(matching: llmName)
                }
                if resolved == nil, hasSameParagraphAfter,
                   looksLikeDialogueTag(quote: span.text, after: spans[idx + 1].text) {
                    resolved = matchSpeaker(in: spans[idx + 1].text, isPostQuoteTag: true)
                }
                if resolved == nil {
                    resolved = lastResolved
                        ?? character(named: defaultSpeakerName)
                        ?? characters.first
                }
                if let resolved { lastResolved = resolved }
                out.append(Segment(text: span.text, speaker: resolved, isDialogue: true))
            }
        }
        return out
    }

    /// Stateful parser that splits a streamed sentence/chunk into narration and quoted dialogue
    /// segments, preserving quote state and speaker identity across streamed chunks.
    func segment(_ chunk: String, inQuote: inout Bool, currentSpeaker: inout String?) -> [Segment] {
        guard !characters.isEmpty else {
            return [Segment(text: chunk, speaker: nil, isDialogue: false)]
        }

        // First split the chunk into raw (text, isDialogue) spans while tracking quote toggles.
        // A newline closes any dangling unclosed quote so it never bleeds into the next paragraph.
        let chars = Array(chunk)
        var rawSpans: [(text: String, isDialogue: Bool)] = []
        var buf = ""
        for i in chars.indices {
            let ch = chars[i]
            if ch == "\n" {
                if inQuote {
                    if !buf.isEmpty {
                        rawSpans.append((buf, true))
                        buf = ""
                    }
                    inQuote = false
                } else {
                    buf.append(ch)
                }
            } else if ch == "\"" {
                if Self.isInchMark(at: i, in: chars, inQuote: inQuote) {
                    buf.append(ch)
                    continue
                }
                if !buf.isEmpty {
                    rawSpans.append((buf, inQuote))
                    buf = ""
                }
                inQuote.toggle()
            } else if ch == "“" {
                if !buf.isEmpty {
                    rawSpans.append((buf, inQuote))
                    buf = ""
                }
                inQuote = true
            } else if ch == "”" {
                if !buf.isEmpty {
                    rawSpans.append((buf, inQuote))
                    buf = ""
                }
                inQuote = false
            } else {
                buf.append(ch)
            }
        }
        if !buf.isEmpty {
            rawSpans.append((buf, inQuote))
        }

        var out: [Segment] = []
        for idx in rawSpans.indices {
            let piece = rawSpans[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            if !rawSpans[idx].isDialogue {
                // Narration updates who's currently acting/speaking if a person is the grammatical subject.
                if let matched = matchSpeaker(in: piece) {
                    currentSpeaker = matched.name
                }
                out.append(Segment(text: piece, speaker: nil, isDialogue: false))
            } else {
                // Dialogue: if the immediately following narration is an attribution tag for this quote
                // ("\"Bob,\" he repeats" or "\"My name's Dolores,\" the regular says"), prefer it.
                if idx + 1 < rawSpans.count, !rawSpans[idx + 1].isDialogue,
                   looksLikeDialogueTag(quote: piece, after: rawSpans[idx + 1].text),
                   let after = matchSpeaker(in: rawSpans[idx + 1].text, isPostQuoteTag: true) {
                    currentSpeaker = after.name
                }
                let resolved = currentSpeaker.flatMap { character(named: $0) }
                    ?? character(named: defaultSpeakerName)
                    ?? (characters.count == 1 ? characters[0] : nil)
                out.append(Segment(text: piece, speaker: resolved, isDialogue: true))
            }
        }
        return out
    }
}
