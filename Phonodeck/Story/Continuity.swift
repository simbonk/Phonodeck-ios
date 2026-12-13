import Foundation
import NaturalLanguage

/// Checks in code that keep a small storyteller honest between turns: whether the player is
/// really going somewhere, the story clock, second person, things the player never had, and
/// the shape of the Game Master's review. Small models slip on these in ways code can see, so
/// each check turns a slip into a plain correction for the next reply instead of trusting the model.
enum Continuity {
    /// "at the bar" for "the bar", and "in the corner chair" left as it is.
    static func placed(_ at: String) -> String {
        let first = at.lowercased().split(separator: " ").first.map(String.init) ?? ""
        let leads: Set<String> = ["with", "in", "at", "on", "behind", "by", "near", "beside", "under", "inside", "outside", "sitting", "standing", "seated", "leaning", "across", "over", "next", "up", "down", "among", "between"]
        return leads.contains(first) ? at : "at " + at
    }

    // MARK: Names

    /// What someone goes by before their name is said: their role, short ("the bartender at The
    /// Hidden Root" becomes "the bartender", "a regular" becomes "the regular").
    static func roleLabel(_ role: String) -> String {
        var r = role.trimmingCharacters(in: .whitespacesAndNewlines)
        for cut in [" at ", " in ", " who ", " whom ", " of the ", " from ", " on ", " with ", ",", ";", "("] {
            if let range = r.range(of: cut) { r = String(r[..<range.lowerBound]) }
        }
        r = r.split(separator: " ").prefix(4).joined(separator: " ")
        let low = r.lowercased()
        if low.hasPrefix("a ") { r = "the " + r.dropFirst(2) }
        else if low.hasPrefix("an ") { r = "the " + r.dropFirst(3) }
        else if !low.hasPrefix("the ") && !low.hasPrefix("your ") && !low.isEmpty { r = "the " + r }
        if r.isEmpty || r.lowercased() == "the" { return "the stranger" }
        return r.prefix(1).lowercased() + r.dropFirst()
    }

    /// The people whose names have not been said in the story yet, each with the role they go by.
    static func hiddenNames(_ a: Adventure) -> [(name: String, role: String)] {
        guard a.nameless else { return [] }
        return a.lore.filter { $0.kind == .person && !$0.isPlayer && !$0.known && !$0.byPlayer }
            .map { ($0.name, roleLabel($0.role)) }
    }

    /// A text with every name the story has not said yet put back to the role it stands for
    /// ("Walter pours" becomes "The bartender pours"). The player's own name, until they say it,
    /// becomes "you". Used on everything the storyteller reads and on what the World panel shows.
    static func unnamed(_ text: String, in a: Adventure, playerTold: Bool = true) -> String {
        guard a.nameless, !text.isEmpty else { return text }
        var out = text
        var swaps: [(String, String)] = []
        let hidden = hiddenNames(a)
        let hiddenSet = Set(hidden.map(\.name))
        // Words that also belong to someone known or to a place ("Crane" in Elias Crane and in
        // Crane's Kitchen) are left alone; only the hidden person's full name stands for them.
        let shared = Set((a.lore.filter { !hiddenSet.contains($0.name) }.map(\.name)
            + [a.playerName, a.location] + a.places + a.rooms.map(\.name))
            .flatMap { $0.split(whereSeparator: { !$0.isLetter }).map(String.init) })
        for h in hidden {
            swaps.append((h.name, h.role))
            for part in h.name.split(separator: " ").map(String.init) where part.count >= 3 && part.first?.isUppercase == true && !shared.contains(part) {
                swaps.append((part, h.role))
            }
        }
        if !playerTold, !a.playerName.isEmpty {
            out = out.replacingOccurrences(of: "You are " + a.playerName + ", ", with: "You are ")
            swaps.append((a.playerName, "you"))
            if let first = a.playerName.split(separator: " ").first.map(String.init), first.count >= 3, first != a.playerName { swaps.append((first, "you")) }
        }
        // Longest first, so a full name goes before its first name.
        for (name, role) in swaps.sorted(by: { $0.0.count > $1.0.count }) {
            let pattern = #"(?:\b(?:Mr|Mrs|Ms|Miss|Mister|Señor|Señora|Senor|Senora)\.?\s+)?\b"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = out as NSString
            var result = ""
            var at = 0
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                let before = ns.substring(with: NSRange(location: at, length: m.range.location - at))
                result += before
                // Capitalised where a sentence or a quote begins.
                let lead = (ns.substring(to: m.range.location) as String).reversed().first { !$0.isWhitespace }
                let opens = lead == nil || ".!?\n\"“‘(:—".contains(lead!)
                result += opens ? role.prefix(1).uppercased() + role.dropFirst() : role
                at = m.range.location + m.range.length
            }
            out = result + ns.substring(from: at)
        }
        return out
    }

    /// A name the player gives for themselves: "My name is Ada", "I'm Ada Byron", "call me Ada".
    static func selfIntroduction(_ input: String) -> String? {
        let plain = #"(?i:my name is|my name's|name's|call me|they call me|the name is|mine is|mine's)\s+([a-zA-Z][a-zA-Z'-]+(?:\s+[A-Z][a-zA-Z'-]+)?)"#
        let short = #"(?i:\bi'm|\bi am|\bim)\s+([A-Z][a-zA-Z'-]+(?:\s+[A-Z][a-zA-Z'-]+)?)"#
        let notNames: Set<String> = ["sorry", "fine", "good", "okay", "ok", "not", "just", "here", "so", "tired", "exhausted", "hungry", "lost", "new", "from",
                                     "looking", "going", "trying", "can", "could", "would", "will", "do", "does", "is", "and", "what", "who", "how", "where", "please", "the", "a", "an", "very", "really", "happy", "glad", "sure", "well", "alright", "all", "in", "on", "at", "back", "done", "ready", "cold", "wet", "soaked", "warm", "home", "away", "off", "out"]
        for pattern in [plain, short] {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: input, range: NSRange(location: 0, length: (input as NSString).length)),
                  m.numberOfRanges > 1 else { continue }
            var name = (input as NSString).substring(with: m.range(at: 1))
            let words = name.split(separator: " ").map(String.init)
            guard let first = words.first, first.count >= 2, !notNames.contains(first.lowercased()) else { continue }
            // A second capitalised word is only a surname when Apple's tagger reads the pair as a
            // name: dictation capitalises a restart ("My name is Bob Can you tell me…").
            if words.count > 1, notNames.contains(words[1].lowercased()) || words[1].first?.isUppercase != true || !taggedAsName(words[1], in: input) { name = first }
            // Capitalise a lowercase typed or dictated name ("my name is bob" -> "Bob").
            return name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        return nil
    }

    /// Whether the on-device tagger reads this word, in this sentence, as part of a person's name.
    static func taggedAsName(_ word: String, in text: String) -> Bool {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var found = false
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName, text[range].split(separator: " ").contains(where: { $0 == word }) { found = true; return false }
            return true
        }
        return found
    }

    /// Whom the player asks the name of: "you" (the person they are speaking to), "other" (someone
    /// else, "what's her name?"), or nil when they don't ask a name at all.
    static func asksName(_ input: String) -> String? {
        let t = input.lowercased().replacingOccurrences(of: "’", with: "'")
        if t.range(of: #"\b(what'?s|what is|whats|tell me|may i (have|ask)|can i (have|get|ask))\s+(your|ur)\s+(name|story)\b|\bwho are you\b|\byour name\b|\bintroduce yourself\b|\bwho might you be\b|\band you are\b|\btell me about yourself\b"#, options: .regularExpression) != nil {
            return "you"
        }
        if t.range(of: #"\b(what'?s|what is|whats|know)\s+(his|her|their)\s+name\b|\bwho('?s| is)\s+(he|she|that|the)\b|\b(his|her|their) name\b"#, options: .regularExpression) != nil {
            return "other"
        }
        return nil
    }

    // MARK: Movement

    private static let motionVerbs = "go|goes|going|head|heading|walk|walking|run|running|hurry|hurrying|climb|climbing|swim|swimming|wander|wandering|stroll|strolling|drive|driving|ride|riding|step|stepping|move|moving|cross|crossing|return|returning|slip|slipping|sneak|sneaking|dash|dashing|race|racing|jog|jogging|come|coming|make my way|making my way|go back|come back"
    private static let destinations = "to|toward|towards|into|inside|outside|out|over|across|through|up|down|upstairs|downstairs|back|home|away|off|along|around|onto|after|closer|nearer"
    /// Words that, right before the verb, show it is not the player going anywhere ("are you going
    /// to the dance", "shake my head down", "he walks over").
    private static let notThePlayer: Set<String> = ["you", "he", "she", "they", "it", "who", "my", "his", "her", "your", "their", "its", "the", "a", "an"]
    private static let determiners: Set<String> = ["the", "a", "an", "my", "your", "his", "her", "their", "our", "this", "that", "some", "bed", "town", "work", "school", "church", "sea", "market", "bar", "door", "window"]

    /// The player says they go somewhere or look for someone ("I go find the caretaker", "I head
    /// out into the rain"). "Can I buy you a drink? What are you going to have?" is not moving.
    static func moves(_ input: String) -> Bool {
        let t = input.lowercased().replacingOccurrences(of: "’", with: "'")
        // Looking for someone or something always counts, and so do a few set phrases.
        let search = #"\b(look|looking|search|searching|hunt|hunting)\s+(for|around)\b|\b(go|going|try to|trying to|set off to)\s+find\b|\blet'?s go\b|\blet us go\b|\blead the way\b|\btake me (to|back|home)\b|\bshow me the way\b"#
        if t.range(of: search, options: .regularExpression) != nil { return true }
        // "I leave", "I follow her", "we head out": first person with a verb of leaving or following.
        let leaving = #"\b(i|we|i'll|we'll|i will|we will|let's)\s+(\w+ly\s+)?(leave|leaves|exit|follow|depart|set off|head out|go)\b(?!\s+(a|an|some|my|your|the)\s+(tip|coin|coins|note|message|money|drink|change)\b)"#
        if t.range(of: leaving, options: .regularExpression) != nil, !Self.futureVerb(t) { return true }
        // A verb of motion with a destination ("walk over to the booth", "head back home").
        guard let re = try? NSRegularExpression(pattern: "\\b(" + motionVerbs + ")\\s+(?:(?:back|over|out|up|down|on|off)\\s+)?(" + destinations + ")\\b(\\s+[a-z']+)?") else { return false }
        let ns = t as NSString
        for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(to: m.range.location).split(whereSeparator: { !$0.isLetter && $0 != "'" }).last.map(String.init) ?? ""
            if notThePlayer.contains(before) || before.hasSuffix("'s") { continue }
            let dest = ns.substring(with: m.range(at: 2))
            let next = m.range(at: 3).location == NSNotFound ? "" : ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
            // "going to have a drink" is the future, not a journey: after a bare "to", the next word
            // has to start a place.
            if dest == "to", !next.isEmpty, !determiners.contains(next) { continue }
            return true
        }
        return false
    }

    /// "I'm going to order", "we'll go ask": the verb is about a plan, not a place.
    private static func futureVerb(_ t: String) -> Bool {
        t.range(of: #"\b(go|going)\s+to\s+(?!the\b|a\b|an\b|my\b|your\b|his\b|her\b|their\b|our\b|this\b|that\b)[a-z]+\b"#, options: .regularExpression) != nil
            && t.range(of: #"\b(leave|exit|follow|depart|set off|head out)\b"#, options: .regularExpression) == nil
    }

    // MARK: The story clock

    /// Parts of the day, in order. The clock is kept in minutes from midnight on the day the story opens.
    static let parts = ["morning", "midday", "afternoon", "evening", "night"]
    /// Where each part starts, in minutes after midnight.
    static let partStarts = [360, 690, 810, 1080, 1260]

    static func part(of minutes: Int) -> Int {
        let m = ((minutes % 1440) + 1440) % 1440
        if m < 300 { return 4 }
        return partStarts.lastIndex { m >= $0 } ?? 0
    }

    /// The time of day a phrase names, in minutes after midnight ("9:30 PM", "early morning",
    /// "just after sunset"), or nil if it names none.
    static func minutes(in text: String) -> Int? {
        let l = text.lowercased()
        if let re = try? NSRegularExpression(pattern: #"\b(\d{1,2})(?::(\d{2}))?\s*([ap])\.?\s?m\b"#),
           let m = re.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) {
            let ns = l as NSString
            let h = Int(ns.substring(with: m.range(at: 1))) ?? 0
            let mm = m.range(at: 2).location == NSNotFound ? 0 : Int(ns.substring(with: m.range(at: 2))) ?? 0
            guard h >= 1, h <= 12, mm < 60 else { return nil }
            return (h % 12 + (ns.substring(with: m.range(at: 3)) == "p" ? 12 : 0)) * 60 + mm
        }
        let words: [(String, Int)] = [
            ("before dawn", 300), ("dawn", 360), ("daybreak", 360), ("sunrise", 370), ("early morning", 420), ("mid-morning", 600),
            ("midmorning", 600), ("late morning", 640), ("morning", 540), ("early afternoon", 810), ("late afternoon", 1000),
            ("afternoon", 900), ("midday", 720), ("noon", 720), ("sunset", 1140), ("dusk", 1150), ("twilight", 1150),
            ("early evening", 1100), ("late evening", 1290), ("evening", 1170), ("midnight", 0), ("late night", 1400),
            ("small hours", 120), ("night", 1290),
        ]
        for (w, m) in words where l.range(of: "\\b" + w + "\\b", options: .regularExpression) != nil { return m }
        return nil
    }

    /// The time the player says it is ("it's about half past 10", "it's 10:30 actually"), as
    /// minutes after midnight, taking whichever of morning or evening is nearer the story clock.
    static func statedTime(_ input: String, near clock: Int?) -> Int? {
        let l = input.lowercased().replacingOccurrences(of: "’", with: "'")
        guard l.range(of: #"\b(it'?s|it is|the time is|actually)\b"#, options: .regularExpression) != nil else { return nil }
        let names = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]
        func hour(_ w: String) -> Int? { Int(w) ?? names[w] }
        let num = #"(\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"#
        func find(_ p: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: p), let m = re.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) else { return nil }
            return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : (l as NSString).substring(with: m.range(at: $0)) }
        }
        var h: Int?, mm = 0, half: String? = nil
        if let g = find(#"\bhalf past "# + num + #"\b"#) { h = hour(g[0]); mm = 30 }
        else if let g = find(#"\bquarter past "# + num + #"\b"#) { h = hour(g[0]); mm = 15 }
        else if let g = find(#"\bquarter (to|till) "# + num + #"\b"#), let x = hour(g[1]) { h = x == 1 ? 12 : x - 1; mm = 45 }
        else if let g = find(#"\b(\d{1,2}):(\d{2})\s*([ap])?"#) { h = Int(g[0]); mm = Int(g[1]) ?? 0; half = g[2] }
        else if let g = find(#"\b"# + num + #"\s*(o'?clock|([ap])\.?\s?m\b)"#) { h = hour(g[0]); half = g[2] }
        guard var hr = h, hr >= 0, hr <= 23, mm < 60 else { return nil }
        if hr > 12 { return hr * 60 + mm }
        hr %= 12
        if half == "a" { return hr * 60 + mm }
        if half == "p" { return (hr + 12) * 60 + mm }
        let am = hr * 60 + mm, pm = am + 720
        guard let c = clock.map({ ((($0 % 1440) + 1440) % 1440) }) else { return am }
        func gap(_ x: Int) -> Int { let d = abs(x - c); return min(d, 1440 - d) }
        return gap(am) <= gap(pm) ? am : pm
    }

    /// Time the player skips ahead by ("15 hours later", "a few minutes later", "the next
    /// morning"), in minutes; nil when the message skips no time.
    static func laterBy(_ input: String, clock: Int?) -> Int? {
        let l = input.lowercased()
        if l.range(of: #"\b(the )?next (morning|day)\b"#, options: .regularExpression) != nil, let c = clock {
            let day = ((c % 1440) + 1440) % 1440
            return 1440 - day + 8 * 60
        }
        let nums: [String: Int] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
                                   "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30,
                                   "forty": 40, "a few": 3, "a couple": 2, "a couple of": 2, "several": 4, "half an": 0, "half a": 0]
        let pattern = #"\b(\d{1,3}|a couple of|a couple|a few|several|half an|half a|an|a|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty)\s+(minutes?|hours?|days?)\s+(later|pass|passes|passed|go by|goes by|went by)\b"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) else { return nil }
        let n = (l as NSString).substring(with: m.range(at: 1))
        let unit = (l as NSString).substring(with: m.range(at: 2))
        let count = Int(n) ?? nums[n] ?? 1
        if unit.hasPrefix("hour") { return count == 0 ? 30 : count * 60 }
        if unit.hasPrefix("day") { return max(1, count) * 1440 }
        return max(1, count)
    }

    /// How long the player says the moment lasts, in minutes ("I talk with him for about an hour",
    /// "a good two hours", "we pass the next hour or so", "an hour slips by", "I nap for about three
    /// hours"); nil when they don't say. Only their own telling counts: what they say aloud in
    /// quotes ("I've been on the road three hours") did not pass now, and nor does anything "ago".
    static func lastsFor(_ input: String) -> Int? {
        var told = input.lowercased().replacingOccurrences(of: "’", with: "'")
        told = told.replacingOccurrences(of: #""[^"]*"|“[^”]*”"#, with: " ", options: .regularExpression)
        let nums: [String: Int] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
                                   "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40,
                                   "forty-five": 45, "a few": 3, "a couple": 2, "a couple of": 2, "several": 4, "half an": 0]
        let n = #"(\d{1,3}|a couple of|a couple|a few|several|half an|an|a|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty-five|forty)"#
        let lead = #"(?:for|spend|spends|spent|pass|passes|passed|kill|while away|a good|the next|another|nearly|almost|about|around|roughly|maybe|close to|well over|over)"#
        let patterns = [
            // "for about an hour", "a good two hours", "the next hour or so"
            #"\b"# + lead + #"\s+(?:(?:about|around|nearly|almost|roughly|maybe|a good|the next|another|well over|over|close to)\s+)*"# + n + #"?\s*(hours?|minutes?)\b(?!\s+(ago|away|from now|before|earlier|drive|walk|ride))"#,
            // "an hour slips by", "two hours go by"
            #"\b"# + n + #"\s+(hours?|minutes?)\s+(?:or so\s+)?(?:slips?|slid|slide|goes|go|went|drifts?|drifted|passes|pass|passed|roll|rolls|rolled|crawls?|tick|ticks)\b"#,
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: told, range: NSRange(location: 0, length: (told as NSString).length)) else { continue }
            let ns = told as NSString
            // "I tell her I've been on the road for three hours": time that passed before, not now.
            let earlier = ns.substring(to: m.range.location).suffix(40)
            if earlier.range(of: #"\b(been|was|were|had|tell|tells|told|say|says|said|explain|explains|mention|mentions|the last|the past)\b"#, options: .regularExpression) != nil { continue }
            let word = m.range(at: 1).location == NSNotFound ? "" : ns.substring(with: m.range(at: 1))
            let unit = ns.substring(with: m.range(at: 2))
            let count = word.isEmpty ? 1 : (Int(word) ?? nums[word] ?? 1)
            if unit.hasPrefix("hour") { return count == 0 ? 30 : min(count, 24) * 60 }
            return max(1, min(count, 600))
        }
        return nil
    }

    /// "9:40 PM".
    static func clockText(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        let h = m / 60
        return "\(h % 12 == 0 ? 12 : h % 12):" + String(format: "%02d", m % 60) + (h < 12 ? " AM" : " PM")
    }

    /// The story time line the Game Master reads: the clock's part of the day and time, then whatever
    /// else the model said about it ("the day after the storm, late autumn") minus any time of day.
    static func storyTime(clock: Int, old: String) -> String {
        let p = part(of: clock)
        let m = ((clock % 1440) + 1440) % 1440
        let plain = parts[p].prefix(1).uppercased() + String(parts[p].dropFirst())
        let name: String = p == 4 && (m >= 1380 || m < 300) ? "Late night" : plain
        let day = clock >= 1440 ? ", day \(clock / 1440 + 1) of the story" : ""
        let tail = old.split(separator: ",").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && minutes(in: $0) == nil && $0.range(of: #"(?i)\bday \d+ of the story\b"#, options: .regularExpression) == nil }
        return name + " (about " + clockText(clock) + ")" + day + (tail.isEmpty ? "" : ", " + tail.joined(separator: ", "))
    }

    /// What the sky and light are like now, so the reply paints the right one.
    static func skyHint(_ clock: Int) -> String {
        switch part(of: clock) {
        case 0: return "It is daytime: morning light, no stars or moon."
        case 1, 2: return "It is daytime: no stars, moon or sunrise."
        case 3: return "It is evening: the light is going; no sunrise or morning."
        default: return "It is dark outside: no sunrise, sunshine or morning light."
        }
    }

    /// The parts of the day a reply paints as now (0 morning to 4 night). Looks back and ahead
    /// ("last night", "in the morning", "tonight") and greetings ("good evening") don't count.
    static func dayParts(in reply: String) -> Set<Int> {
        var l = reply.lowercased().replacingOccurrences(of: "’", with: "'")
        let skip = [
            #"\b(this|that|yesterday|last|tomorrow|next|every|each|one|some|other|all|tonight's|today's|the next|the following)\s+(morning|night|evening|afternoon|dawn|sunrise|sunset)s?\b"#,
            #"\b(in|by|until|till|before|after|since|come|at|through|all)\s+(the\s+)?(morning|dawn|sunrise|daybreak|night|nightfall|evening|afternoon)\b"#,
            #"\b(good|gud)\s*(morning|evening|night|afternoon)\b|\bgoodnight\b|\btonight\b|\bovernight\b|\bnights\b|\bmornings\b|\bevenings\b"#,
            #"\b(morning|night|evening) (shift|person|owl|cap|class|paper|news|service|market|light of [a-z]+)\b"#,
        ]
        for p in skip { l = l.replacingOccurrences(of: p, with: " ", options: .regularExpression) }
        let cues: [(String, Int)] = [
            ("dawn|daybreak|sunrise|sunup|morning|breakfast|the sun (is )?(rises|rising|climbs|comes up)", 0),
            ("noon|midday", 1),
            ("afternoon", 2),
            ("sunset|dusk|twilight|evening|first stars|the sun (sets|is setting|goes down|dips)", 3),
            ("night|midnight|moon|moonlight|moonlit|starlight|starlit|starry|stars", 4),
        ]
        var out = Set<Int>()
        for (pattern, p) in cues where l.range(of: "\\b(" + pattern + ")\\b", options: .regularExpression) != nil { out.insert(p) }
        return out
    }

    // MARK: Second person

    /// A reply that left second person: the narration calls the player by name or "the player",
    /// or describes them as "they" with hardly a "you" in sight. Dialogue (in quotes) is ignored.
    static func povSlip(_ reply: String, playerName: String) -> String? {
        let narration = reply.replacingOccurrences(of: #""[^"]*"|“[^”]*”"#, with: " ", options: .regularExpression)
        let words = narration.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" })
        guard words.count >= 25 else { return nil }
        if narration.range(of: #"(?i)\bthe (player|player character|protagonist)\b"#, options: .regularExpression) != nil {
            return "Narrate in second person: the player is \"you\", never \"the player\"."
        }
        let first = playerName.split(separator: " ").first.map(String.init) ?? ""
        // The name as a name ("she hears you say Simon", "the name Simon", "your name is Simon") is
        // not the narration calling the player by it.
        let esc = NSRegularExpression.escapedPattern(for: first)
        let asName = narration.replacingOccurrences(of: #"(?i)\b(say|says|said|saying|name|named|called|hear|hears|heard|repeat|repeats|repeated|introduce|introduces|tell|tells|told|is|it's)\b(\W+\w+){0,3}?\W+"# + esc + "\\b", with: " ", options: .regularExpression)
        if first.count > 1, asName.range(of: "\\b" + esc + "\\b", options: .regularExpression) != nil {
            return "Narrate in second person: the player is \"you\". The name \(first) belongs only in other characters' dialogue."
        }
        let you = words.filter { ["you", "your", "yours", "yourself", "you're", "you've", "you'll", "you'd"].contains($0) }.count
        let they = words.filter { ["they", "them", "their", "theirs", "themselves", "they're"].contains($0) }.count
        if you <= 1, they >= 2 {
            return "The last reply drifted into third person (\"they\"). Narrate in second person: the player is \"you\", in the present tense."
        }
        return nil
    }

    // MARK: Facts that last

    /// A fact worth keeping as "always true", or nil. A line that only says where a person is or
    /// what posture they are in right now ("Dolores sits beside Simon now", "Simon is alone at the
    /// bar") is not one: it goes stale the moment they move, and then pulls the story back. If such
    /// a line also says what they wear or carry, that part is kept.
    static func lastingFact(_ fact: String, people: [String]) -> String? {
        let firsts = people.compactMap { $0.split(separator: " ").first.map(String.init) }.filter { $0.count > 1 } + ["You", "The player"]
        let names = firsts.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let position = "^(" + names + #")(\s+\w+)?\s+(is|are|sits|stands|leans|waits|remains|stays)\s+(now\s+|still\s+|currently\s+)?(sitting|seated|standing|leaning|waiting|alone|at|behind|beside|next to|near|in|inside|outside|on|by|with|here|there|up)\b"#
        guard fact.range(of: position, options: [.regularExpression, .caseInsensitive]) != nil else { return fact }
        guard let keep = fact.range(of: #"\b(wearing|wears|carrying|carries|holding a|has a)\b"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let who = fact.split(separator: " ").prefix(while: { !["is", "are", "sits", "stands", "leans", "waits", "remains", "stays"].contains($0.lowercased()) }).joined(separator: " ")
        let rest = String(fact[keep.lowerBound...])
        let verb = rest.lowercased()
        return who + (verb.hasPrefix("wears") || verb.hasPrefix("carries") || verb.hasPrefix("has") ? " " : " is ") + rest
    }

    /// The reply writes the player's own words: a quote tagged "you say", "you whisper" and the
    /// like, before or after it (strictly in narration outside spoken quotes, so an NPC saying
    /// "You said earlier..." inside quotes never false-triggers).
    static func speaksForPlayer(_ reply: String) -> Bool {
        let verbs = "say|said|whisper|whispered|murmur|murmured|mutter|muttered|repeat|repeated|state|stated|command|commanded|order|ordered|admit|admitted|reply|replied|answer|answered|ask|asked|tell|echo|echoed|add|added|call|called|offer|offered|confess|confessed|laugh|laughed"
        var spans: [(text: String, isQuote: Bool)] = []
        var buf = ""
        var inQ = false
        for ch in reply {
            if ch == "\"" {
                spans.append((buf, inQ)); buf = ""; inQ.toggle()
            } else if ch == "“" {
                spans.append((buf, inQ)); buf = ""; inQ = true
            } else if ch == "”" {
                spans.append((buf, inQ)); buf = ""; inQ = false
            } else {
                buf.append(ch)
            }
        }
        if !buf.isEmpty { spans.append((buf, inQ)) }
        let afterPat = #"^\s*,?\s*you\s+(softly\s+|quietly\s+|gently\s+)?("# + verbs + #")\b"#
        let beforePat = #"\byou\s+(softly\s+|quietly\s+|gently\s+)?("# + verbs + #")\b[^.?!\n]{0,30}[,:]\s*$"#
        for i in spans.indices where spans[i].isQuote {
            if i + 1 < spans.count, !spans[i + 1].isQuote,
               spans[i + 1].text.range(of: afterPat, options: [.regularExpression, .caseInsensitive]) != nil {
                return true
            }
            if i > 0, !spans[i - 1].isQuote,
               spans[i - 1].text.range(of: beforePat, options: [.regularExpression, .caseInsensitive]) != nil {
                return true
            }
        }
        return false
    }

    // MARK: Things the player never had

    /// Ordinary words that can follow "your" without being an object the story must have given
    /// the player (body, senses, feelings, clothes in general, and the like).
    private static let ordinary: Set<String> = [
        "hand", "hands", "eye", "eyes", "face", "head", "heart", "breath", "voice", "mouth", "lips", "ear", "ears", "hair", "shoulder",
        "shoulders", "arm", "arms", "back", "chest", "fingers", "finger", "feet", "foot", "legs", "leg", "knees", "knee", "skin", "neck",
        "throat", "cheek", "cheeks", "chin", "nose", "palm", "palms", "wrist", "wrists", "spine", "stomach", "body", "mind", "thoughts",
        "name", "life", "own", "way", "turn", "time", "attention", "gaze", "smile", "laugh", "question", "answer", "words", "feelings",
        "mood", "memory", "memories", "pulse", "step", "steps", "seat", "place", "side", "glass", "drink", "coat", "jacket", "shoes",
        "boots", "clothes", "pocket", "pockets", "lap", "chair", "stool", "table", "fault", "friend", "friends", "family", "story",
        "presence", "company", "health", "choice", "move", "guess", "day", "night", "evening", "morning", "trip", "visit", "favourite",
        "favorite", "usual", "order", "tab", "change", "money", "coin", "coins", "cup", "plate", "food", "breakfast", "dinner", "lunch",
        "thirst", "hunger", "fatigue", "secret", "self", "dreams", "dream", "home", "room", "bed", "family's", "shadow", "reflection",
        "footsteps", "sleeve", "sleeves", "collar", "hat", "scarf", "umbrella", "fingertips", "tongue", "teeth", "brow", "forehead",
        "whiskey", "whisky", "bourbon", "gin", "beer", "wine", "coffee", "tea", "cocktail", "martini", "ale", "scotch", "rum", "water",
    ]

    /// Objects the reply hands the player ("your brass ticket") that nothing earlier in the story
    /// mentioned: the facts, the bible, the set-up and the transcript are `known`. Something the
    /// reply itself shows arriving ("she slides a whiskey over... your whiskey") is fine.
    static func inventedPossessions(_ reply: String, known: String) -> [String] {
        let text = reply.replacingOccurrences(of: "’", with: "'")
        // The words after each "your", by their part of speech: the run of adjectives and nouns, and
        // its last noun is the thing ("your brass ticket"; "your hand trembles" stops at the verb).
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var words: [(word: String, tag: NLTag?)] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace, .omitPunctuation, .joinContractions]) { tag, range in
            words.append((String(text[range]).lowercased(), tag))
            return true
        }
        let lower = text.lowercased()
        let ns = lower as NSString
        let seen = known.lowercased()
        var out: [String] = []
        for i in words.indices where words[i].word == "your" {
            var run: [String] = []
            var noun: String?
            var j = i + 1
            while j < words.count, run.count < 4, words[j].tag == .adjective || words[j].tag == .noun {
                run.append(words[j].word)
                if words[j].tag == .noun { noun = words[j].word }
                j += 1
            }
            guard let noun, noun.count >= 3, !ordinary.contains(noun), let end = run.lastIndex(of: noun) else { continue }
            let stem = noun.hasSuffix("s") ? String(noun.dropLast()) : noun
            let word = "\\b" + NSRegularExpression.escapedPattern(for: stem)
            guard seen.range(of: word, options: .regularExpression) == nil else { continue }
            // Mentioned in the reply other than as "your ...": the reply showed where it came from.
            let all = (try? NSRegularExpression(pattern: word))?.numberOfMatches(in: lower, range: NSRange(location: 0, length: ns.length)) ?? 0
            let owned = (try? NSRegularExpression(pattern: #"\byour\s+(?:[a-z'-]+\s+){0,3}?"# + NSRegularExpression.escapedPattern(for: stem)))?
                .numberOfMatches(in: lower, range: NSRange(location: 0, length: ns.length)) ?? 0
            guard all <= owned else { continue }
            let phrase = run[...end].joined(separator: " ")
            if !out.contains(phrase) { out.append(phrase) }
        }
        return Array(out.prefix(2))
    }

    // MARK: Pronouns

    /// The he/she words right after each subject mention of a person, up to the next
    /// person's name or paragraph.
    static func pronounCounts(in text: String, for name: String, others: [String]) -> (he: Int, she: Int) {
        let parts = name.split(separator: " ").map(String.init)
        let roleNamed = parts.count >= 2 && ["the", "a", "an"].contains(parts[0].lowercased())
        let target = roleNamed ? name : (parts.first ?? name)
        guard target.count > 1,
              let re = try? NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: target) + "\\b",
                                                options: roleNamed ? [.caseInsensitive] : []) else { return (0, 0) }
        let objectCue = #"(?i)\b(at|to|toward|towards|face|faces|faced|facing|beside|behind|past|with|for|of|from|watch|watches|watched|watching|see|sees|saw|seeing|glance|glances|glanced|glancing|nod|nods|nodded|nodding|tell|tells|told|ask|asks|asked|against|near)\s*$"#
        let ns = text as NSString
        var he = 0, she = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(to: m.range.location)
            // Skip mentions where this person is only the object of someone else's gaze or action
            // ("She spins back to face the old man, gesturing with her free hand").
            let lead = String(before.suffix(32))
            if lead.range(of: objectCue, options: .regularExpression) != nil { continue }
            let start = m.range.location + m.range.length
            var window = ns.substring(with: NSRange(location: start, length: min(160, ns.length - start)))
            if let p = window.range(of: "\n\n") { window = String(window[..<p.lowerBound]) }
            // Named inside someone's speech ("Walter's right there behind you," she says): the he or
            // she after the closing quote is the speaker, so the window ends at the quote. Named in
            // the telling, another person's speech in the window is skipped. (Nov 27: a bartender's
            // "she says" and "She's got her sketchbook" were counted for Walter.)
            let inSpeech = before.filter { $0 == "\"" || $0 == "“" || $0 == "”" }.count % 2 == 1
            if inSpeech {
                if let q = window.firstIndex(where: { $0 == "\"" || $0 == "”" || $0 == "“" }) { window = String(window[..<q]) }
            } else {
                window = window.replacingOccurrences(of: #""[^"]*"|“[^”]*”"#, with: " ", options: .regularExpression)
                if let q = window.firstIndex(where: { $0 == "\"" || $0 == "“" }) { window = String(window[..<q]) }
            }
            for o in others where o.caseInsensitiveCompare(target) != .orderedSame && o.count >= 3 {
                if let r = window.range(of: o) { window = String(window[..<r.lowerBound]) }
            }
            for w in window.lowercased().split(whereSeparator: { !$0.isLetter }) {
                switch w {
                case "he", "him", "his", "himself": he += 1
                case "she", "her", "hers", "herself": she += 1
                default: break
                }
            }
        }
        return (he, she)
    }

    /// Whether a text names a place: every real word of the place's name appears in it
    /// ("Back Alley" needs both "back" and "alley").
    static func names(place: String, in text: String) -> Bool {
        let skip: Set<String> = ["the", "a", "an", "of", "and", "at", "in", "on"]
        let words = place.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { !skip.contains($0) }
        guard !words.isEmpty else { return false }
        let have = Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        return words.allSatisfy { w in have.contains(w) || have.contains(w + "s") || (w.hasSuffix("s") && have.contains(String(w.dropLast()))) }
    }

    /// Whether a text mentions a new place by its telling word ("theatre" in "The Gilded Theatre,
    /// Main Street"): any word of the place's name of five letters or more that isn't generic.
    static func mentions(place: String, in text: String) -> Bool {
        let generic: Set<String> = ["street", "place", "house", "room", "corner", "front", "inside", "outside", "north", "south", "little", "great", "grand", "small"]
        let have = wordSet(text)
        return place.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            .filter { $0.count >= 5 && !generic.contains($0) }
            .contains { have.contains($0) || have.contains($0 + "s") || ($0.hasSuffix("re") && have.contains(String($0.dropLast(2)) + "er")) }
    }

    /// Facts tied to another place than the one the player is in: they share a telling word with
    /// what the story showed there and nothing here ("The gramophone plays a jazz record" stays at
    /// the speakeasy once the player is at the theatre).
    static func elsewhereFact(_ fact: String, in a: Adventure) -> Bool {
        let here = a.location.lowercased()
        let generic: Set<String> = ["there", "their", "about", "which", "while", "every", "small", "little", "large", "light", "storm", "night",
                                    "morning", "evening", "always", "never", "still", "inside", "outside", "years", "today"]
        func words(_ s: String) -> Set<String> { Set(wordSet(s).filter { $0.count >= 5 && !generic.contains($0) }) }
        let away = a.placeThings.filter { $0.key != here }.values.flatMap { $0 }.reduce(into: Set<String>()) { $0.formUnion(words($1)) }
        guard !away.isEmpty else { return false }
        let near = (a.placeThings[here] ?? []).reduce(into: words(a.scene + " " + a.location)) { $0.formUnion(words($1)) }
        let mine = words(fact)
        // Facts about people go wherever the people go.
        if a.cast.contains(where: { p in (p.name.split(separator: " ").first.map(String.init)).map { fact.contains($0) } ?? false }) { return false }
        return !mine.isDisjoint(with: away.subtracting(near)) && mine.isDisjoint(with: near)
    }

    /// Whether an exchange reads like the player going from one place to another (out a door, down
    /// a street), as opposed to crossing a room. Used with the review's own "left" answer: both
    /// must agree before anyone is counted as left behind.
    static func leavesPlace(_ text: String) -> Bool {
        let t = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let exit = #"\b(let'?s go|let us go|enter(s|ed|ing)?|go(es)? (in|inside|into|out|over to|down to|to the)|head(s|ed|ing)? (out|over|down|into|to)|outside|outdoors|out (into|onto|the door|we go|of the|of here)|steps? out|step(s|ped)? through|walk(s|ed|ing)? (out|to|toward|towards|down|along|away|home|into)|leav(e|es|ing)|left the|storm(s|ed)? out|go(es)? (directly|straight|back|home)|head(s|ed|ing)? (back|home|straight)|street|alley|alleyway|sidewalk|pavement|road|path|shore|beach|harbor|harbour|upstairs|downstairs|next door|another room|hallway|corridor|doorway|drive|drives|ride|rides|boards?|climbs?|follow(s|ed)? (him|her|them) (out|to|into|down|up))\b"#
        return t.range(of: exit, options: .regularExpression) != nil
    }

    /// The words of a text, for checking what the story has actually said.
    static func wordSet(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    /// Whether a card entry ("a brass candlestick holder", "Dolores owes her brother money") is
    /// backed by the story's own words: at least `share` of its real words appear in them. The
    /// review writes the card, and a small model invents things there that the story never showed;
    /// once on the card they would be fed back and become real.
    static func grounded(_ entry: String, in story: Set<String>, share: Double = 0.6) -> Bool {
        let skip: Set<String> = ["the", "a", "an", "of", "and", "at", "in", "on", "with", "from", "for", "to", "is", "are", "was", "has", "have",
                                 "his", "her", "their", "your", "its", "that", "this", "some", "small", "little", "old", "who", "uses"]
        let words = entry.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 && !skip.contains($0) }
        guard !words.isEmpty else { return false }
        func has(_ w: String) -> Bool {
            if story.contains(w) || story.contains(w + "s") || story.contains(w + "es") { return true }
            if w.hasSuffix("s"), story.contains(String(w.dropLast())) { return true }
            // "crackling" against "crackle", "hanging" against "hang", "soaked" against "soak".
            for end in ["ing", "ed", "es"] where w.hasSuffix(end) && w.count > end.count + 3 {
                let stem = String(w.dropLast(end.count))
                if story.contains(stem) || story.contains(stem + "e") || story.contains(stem + "s") { return true }
            }
            // A joined word and its head: "barstools" against "stools", "stool" against "barstool".
            if w.count >= 5, story.contains(where: { $0.count >= w.count + 3 && ($0.hasSuffix(w) || $0.hasSuffix(w + "s") || (w.hasSuffix("s") && $0.hasSuffix(String(w.dropLast())))) }) { return true }
            for cut in 3..<max(3, w.count - 3) {
                let head = String(w.suffix(w.count - cut))
                if head.count >= 5, story.contains(head) || story.contains(head + "s") || (head.hasSuffix("s") && story.contains(String(head.dropLast()))) { return true }
            }
            return false
        }
        return Double(words.filter(has).count) / Double(words.count) >= share
    }

    // MARK: The review's shape

    static let requiredReviewKeys = ["scene", "people", "next"]

    // MARK: The planner's input

    /// Content words, for comparing what a plan says the player did with what they actually said.
    static func contentWords(_ s: String) -> Set<String> {
        let small: Set<String> = ["the", "a", "an", "and", "or", "to", "of", "in", "on", "at", "for", "with", "is", "are", "was", "i", "you",
                                  "me", "my", "your", "it", "that", "this", "player", "asks", "says", "do", "does", "can", "could", "would"]
        return Set(s.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init).filter { $0.count > 1 && !small.contains($0) })
    }

}

/// Reads the reply sentence by sentence as it streams and leaves out what should not be there,
/// before it is shown or read aloud. It is plain string work with no model call, so it adds no wait.
///
/// Two things are left out:
/// - People who are somewhere else. The tracker knows who is in the room with the player. A small
///   model still cuts away to someone left behind ("Dolores watches from her table inside") or
///   lets them answer. When the narration has an absent person acting, the rest of that paragraph
///   goes. Names inside dialogue are fine (people talk about each other), so are possessives
///   ("Walter's bar"), memories ("the key Walter gave you") and a sentence that shows the person
///   arriving.
/// - Sentences copied from the last few replies, word for word or nearly ("Rain lashes the
///   skylight above, blurring the gray winter night..." again, with a few words added), and the
///   player's own message quoted back at them ("Yes I do.").
struct PresenceFilter {
    /// `also`: what the story calls them while their name is not known ("the bartender").
    /// `background`: in the room, only not the one the player deals with. A line that has them
    /// act is left out on its own; the rest of the paragraph stays.
    struct Absent { let name: String; let at: String; var also: [String] = []; var background = false }

    let absent: [Absent]
    private let acts: NSRegularExpression?
    private let said: Set<String>
    /// Every run of four words in the last few replies, to catch a sentence that is mostly copied.
    private let runs: Set<String>
    /// The player's own message, squeezed, so a reply that opens by quoting it loses that line.
    private let playerKey: String
    private static let boundary = try! NSRegularExpression(pattern: #"(?<!\bDr)(?<!\bMr)(?<!\bMrs)(?<!\bMs)(?<!\bProf)(?<!\bCapt)(?<!\bCmdr)(?<!\bLt)(?<!\bSgt)(?<!\bSt)[.!?…](?:["”’]+(?:[ \t]*\r?\n\s*|[ \t]+(?=\S)(?![a-z]))|\s+(?=\S))"#)
    private static let arrival = try! NSRegularExpression(
        pattern: #"\b(arrives?|enters?|joins?|returns?|approach(es)?|catch(es)? up|(walks?|comes?|steps?|hurries|runs?|strides?|slips?|wanders?|climbs?|pushes) (in|into|up|over|out|through|back|down|toward|towards)|calls? (out|over|from)|voice (carries|comes|calls|drifts)|on the (phone|radio|line))\b"#,
        options: [.caseInsensitive])

    private var pending = ""
    private var inQuote = false
    private var dropping = false
    /// Inside a quote the reply put in the player's mouth.
    private var voicing = false
    private(set) var raw = ""
    /// How many lines were left out for speaking for the player.
    private(set) var spokeForPlayer = 0
    private static let playerVoice = try! NSRegularExpression(
        pattern: #"[,.!?…—-]["”]\s*you (say|said|note|noted|ask|asked|add|added|reply|replied|answer|answered|tell|told|whisper|whispered|murmur|murmured|insist|explain|suggest|offer|call|joke|laugh|admit)\b|\byou (say|said|note|ask|add|reply|answer|whisper|murmur|tell (him|her|them))[^"“.]{0,30}[,:]\s*["“]"#,
        options: [.caseInsensitive])
    /// What has been let through so far.
    private(set) var accepted = ""
    /// The sentences left out, in order.
    private(set) var dropped: [String] = []
    /// Who was caught acting in a scene they are not in.
    private(set) var caught: [Absent] = []
    /// How many sentences were left out as copies of earlier replies.
    private(set) var echoes = 0
    /// How many lines were left out for having someone in the background act.
    private(set) var quieted = 0
    /// Words that make a sentence the answer the player asked for (their own name, when they ask
    /// if it is remembered): such a sentence is never left out as a copy.
    private let answerWords: [String]
    /// Every quoted stretch in the last few replies, as keys.
    private let spokenBefore: Set<String>
    /// True when so little was left that the reply was let through whole after all.
    private(set) var restored = false
    /// True when so little was left that the reply needs writing again (see `finish(restore:)`).
    private(set) var gutted = false

    /// `absent`: the people known to be somewhere else. `earlier`: the last few replies, whose
    /// sentences must not come back word for word.
    init(absent: [Absent], earlier: [String] = [], player: String = "", answers: [String] = []) {
        self.answerWords = answers.map { $0.lowercased() }.filter { $0.count >= 2 }
        var names: [String] = []
        for p in absent {
            names.append(p.name)
            let plain = Cards.withoutTitle(p.name)
            if plain.count >= 3, plain != p.name { names.append(plain) }
            let first = Cards.first(p.name)
            if first.count >= 3, first != p.name, first != plain { names.append(first) }
        }
        names = Array(Set(names.filter { $0.count >= 3 && $0.first?.isUppercase == true })).sorted { $0.count > $1.count }
        let roles = absent.flatMap(\.also).filter { $0.count >= 5 }.sorted { $0.count > $1.count }
        var re: NSRegularExpression?
        if !names.isEmpty || !roles.isEmpty {
            let n = "(?:" + (names.map { NSRegularExpression.escapedPattern(for: $0) } + roles.map { "(?i:" + NSRegularExpression.escapedPattern(for: $0) + ")" }).joined(separator: "|") + ")"
            // The person does something now ("Walter leans", "Walter quietly watches", "Walter is"), or
            // someone in the scene deals with them directly ("you hand it to Walter").
            let pattern = #"\b"# + n + #"\b(?!['’]s)\s+(?:[a-z]+ly\s+)?(?:[a-z]+s|is|has)\b"#
                + #"|\b(?:to|at|with|beside|toward|towards)\s+"# + n + #"\b(?!['’]s)"#
            re = try? NSRegularExpression(pattern: pattern)
        }
        acts = re
        self.absent = re == nil ? [] : absent
        var seen = Set<String>()
        for text in earlier {
            for s in Self.sentences(text) {
                let k = Self.key(s)
                if k.count >= 24 { seen.insert(k) }
            }
        }
        said = seen
        var grams = Set<String>()
        for text in earlier {
            let w = Self.words(text)
            if w.count >= 4 { for i in 0...(w.count - 4) { grams.insert(w[i..<(i + 4)].joined(separator: " ")) } }
        }
        runs = grams
        var quoted = Set<String>()
        for text in earlier {
            for q in Self.quotes(text) { let k = Self.key(q); if !k.isEmpty { quoted.insert(k) } }
        }
        spokenBefore = quoted
        playerKey = Self.key(player)
    }

    private static func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
    }

    /// How much of a sentence is copied from the last few replies: the share of its words that sit
    /// in a run of four or more words found there.
    func copied(_ unit: String) -> Double {
        let w = Self.words(unit)
        guard w.count >= 10, !runs.isEmpty else { return 0 }
        var covered = [Bool](repeating: false, count: w.count)
        for i in 0...(w.count - 4) where runs.contains(w[i..<(i + 4)].joined(separator: " ")) {
            for j in i..<(i + 4) { covered[j] = true }
        }
        return Double(covered.filter { $0 }.count) / Double(w.count)
    }

    /// The sentence only quotes back what the player just said verbatim ("Yes I do, I came here for...").
    /// Short natural callbacks ("Good?", "Rain?", "A night like this?") and mid-quote fragments are
    /// kept so we never amputate the opening half of a character's spoken line.
    private func echoesPlayer(_ unit: String) -> Bool {
        let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        let straightQuotes = trimmed.filter { $0 == "\"" }.count
        let balanced = (straightQuotes >= 2 && straightQuotes % 2 == 0) || (trimmed.contains("“") && trimmed.contains("”"))
        guard balanced else { return false }
        let k = Self.key(unit)
        let w = Self.words(unit)
        return w.count >= 5 && k.count >= 24 && playerKey.count >= 24 && playerKey.contains(k)
    }

    /// Nothing to check: nobody is elsewhere and there are no earlier replies.
    var idle: Bool { acts == nil && said.isEmpty && playerKey.isEmpty }

    /// What to show while the reply streams: the accepted text plus the sentence being written,
    /// unless that sentence is already on its way out.
    var preview: String {
        if dropping || hit(narration(of: pending, from: inQuote)) != nil { return accepted }
        return accepted + pending
    }

    private static func quoteState(after s: String, starting: Bool) -> Bool {
        var q = starting
        for ch in s {
            switch ch {
            case "\"": q.toggle()
            case "“": q = true
            case "”": q = false
            default: break
            }
        }
        return q
    }

    /// Takes the next piece of the stream and returns the text that may be shown and spoken.
    mutating func feed(_ piece: String) -> String {
        raw += piece
        pending += piece
        var out = ""
        while true {
            let ns = pending as NSString
            var searchFrom = 0
            var splitEnd: Int? = nil
            while searchFrom < ns.length {
                guard let m = Self.boundary.firstMatch(in: pending, range: NSRange(location: searchFrom, length: ns.length - searchFrom)) else { break }
                let end = m.range.location + m.range.length
                let candidate = ns.substring(to: end)
                let matched = ns.substring(with: m.range)
                let stillInQuote = Self.quoteState(after: candidate, starting: inQuote)
                if !stillInQuote || matched.contains("\n") || end >= 280 {
                    splitEnd = end
                    break
                }
                searchFrom = end
            }
            guard let end = splitEnd else { break }
            out += judge(ns.substring(to: end))
            pending = ns.substring(from: end)
        }
        return out
    }

    /// The end of the stream: judges the last sentence. If almost nothing survived, the tracker
    /// was probably wrong, so the left-out text is let through after all.
    /// With `restore` off, a reply left too short is only marked as gutted, so the caller can have
    /// it written again (and fall back to `giveBack()` if that fails too).
    mutating func finish(restore: Bool = true) -> String {
        var out = pending.isEmpty ? "" : judge(pending)
        pending = ""
        // No length check: what passed is the reply, however short.
        return out
    }

    /// Lets the left-out text through after all. Returns it, for the voice.
    mutating func giveBack() -> String {
        let rest = dropped.joined()
        let out = (accepted.hasSuffix("\n") || accepted.isEmpty ? "" : " ") + rest
        accepted = raw
        restored = true
        gutted = false
        caught = []
        return out
    }

    private mutating func judge(_ unit: String) -> String {
        let narrated = narration(of: unit, from: inQuote)
        let startsInQuote = inQuote
        if !startsInQuote { voicing = false }
        for ch in unit {
            switch ch {
            case "\"": inQuote.toggle()
            case "“": inQuote = true
            case "”": inQuote = false
            default: break
            }
        }
        let endsParagraph = unit.reversed().prefix { $0.isWhitespace }.contains { $0.isNewline }
        var keep = true
        if dropping {
            let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
            let continuesAbsent = startsInQuote
                || trimmed.hasPrefix("\"") || trimmed.hasPrefix("“")
                || trimmed.range(of: #"^(?i)(he|she|they|his|her|their)\b"#, options: .regularExpression) != nil
            if continuesAbsent {
                keep = false
            } else {
                dropping = false
            }
        }
        let closingPlayerTag = startsInQuote && Self.playerVoice.firstMatch(in: unit, range: NSRange(location: 0, length: (unit as NSString).length)) != nil
        if !keep {
            // Already dropped above as a continuation of an absent person's speech/action.
        } else if !isAnswer(unit), !speaksNew(unit, from: startsInQuote), said.contains(Self.key(unit)) || copied(unit) >= 0.78 || echoesPlayer(unit) {
            keep = false
            echoes += 1
        } else if voicing && startsInQuote {
            keep = false
        } else if Continuity.speaksForPlayer(unit) || closingPlayerTag {
            // The reply gives the player words they never said ("...," you note). The player's
            // message is all the player says, so the line goes, and the rest of that quote with it.
            keep = false
            voicing = true
            spokeForPlayer += 1
        } else if caught.count < 3, let who = hit(narrated), !who.background {
            // Only censor people who are genuinely elsewhere (not in this room). Bystanders in
            // the same room reacting naturally make the place feel inhabited, not frozen.
            keep = false
            dropping = true
            if !caught.contains(where: { $0.name == who.name }) { caught.append(who) }
        }
        if endsParagraph { dropping = false; inQuote = false; voicing = false }
        if keep {
            accepted += unit
            return unit
        }
        dropped.append(unit)
        // The paragraph break survives, so what follows does not run into what came before.
        if endsParagraph, !accepted.isEmpty, !accepted.hasSuffix("\n") {
            accepted += "\n\n"
            return "\n\n"
        }
        return ""
    }

    /// The sentence holds one of the answer words ("Sam," Elias says): it is the answer, even when
    /// an earlier reply said the same.
    private func isAnswer(_ unit: String) -> Bool {
        guard !answerWords.isEmpty else { return false }
        let w = Set(Self.words(unit))
        return answerWords.contains { w.contains($0) }
    }

    /// The sentence carries new spoken words (an answer in quotes that no earlier reply had):
    /// it stays, even if the narration around it is a copy.
    private func speaksNew(_ unit: String, from quoted: Bool) -> Bool {
        let spoken = speech(of: unit, from: quoted)
        let w = Self.words(spoken)
        let k = Self.key(spoken)
        if w.count < 3 {
            return !k.isEmpty && !spokenBefore.contains(k) && !playerKey.contains(k)
        }
        return !said.contains(k) && !spokenBefore.contains(k) && !playerKey.contains(k) && copied(spoken) < 0.78
    }

    /// Each quoted stretch of a text, on its own.
    private static func quotes(_ text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #""([^"]*)"|“([^”]*)”"#) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            for i in 1...2 where m.range(at: i).location != NSNotFound { return ns.substring(with: m.range(at: i)) }
            return nil
        }
    }

    /// The part of a sentence inside quotation marks, each quote ending in a space.
    private func speech(of unit: String, from quoted: Bool) -> String {
        var q = quoted
        var out = ""
        for ch in unit {
            switch ch {
            case "\"": q.toggle(); if !q { out.append(" ") }
            case "“": q = true
            case "”": q = false; out.append(" ")
            default: if q { out.append(ch) }
            }
        }
        return out
    }

    /// The part of a sentence outside quotation marks.
    private func narration(of unit: String, from quoted: Bool) -> String {
        var q = quoted
        var out = ""
        for ch in unit {
            switch ch {
            case "\"": q.toggle()
            case "“": q = true
            case "”": q = false
            default: if !q { out.append(ch) }
            }
        }
        return out
    }

    /// The absent person this narration has acting in the scene, unless it shows them arriving.
    private func hit(_ narrated: String) -> Absent? {
        guard let acts else { return nil }
        let range = NSRange(location: 0, length: (narrated as NSString).length)
        guard let m = acts.firstMatch(in: narrated, range: range) else { return nil }
        if Self.arrival.firstMatch(in: narrated, range: range) != nil { return nil }
        let found = (narrated as NSString).substring(with: m.range)
        return absent.first { found.contains($0.name) }
            ?? absent.first { p in p.name.split(separator: " ").first.map { found.contains($0) } ?? false }
    }

    /// A text cut into sentences, the way the stream is.
    static func sentences(_ text: String) -> [String] {
        let ns = text as NSString
        var out: [String] = []
        var start = 0
        for m in boundary.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let end = m.range.location + m.range.length
            out.append(ns.substring(with: NSRange(location: start, length: end - start)))
            start = end
        }
        if start < ns.length { out.append(ns.substring(from: start)) }
        return out
    }

    /// A sentence reduced to its letters and digits, for comparing word for word.
    static func key(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}
