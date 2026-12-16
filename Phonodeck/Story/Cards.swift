import Foundation

/// The grounded engine's world store and its fetch.
///
/// The world lives in the app as cards: a place card for each place, a card for each person, item
/// and faction (the lore), the facts, who is where, what the player has and what each place holds.
/// Facts are filed under the card they are about by name, the way the World panel shows them.
///
/// Each reply the storyteller sees only the place, whoever the player is facing (their full card),
/// the names of anyone else in the room, and what the read looked up (see `Looks`). Everything
/// else stays in the app until a lookup asks for it.
enum Cards {
    /// What was fetched for one reply, and why (the "why" lines go into the story export).
    struct Pick {
        /// The place card: its name and what it is like.
        var place = ""
        /// Full cards: the people the player is dealing with right now.
        var with: [String] = []
        /// One line each: people in the room the player is not dealing with.
        var background: [String] = []
        /// People in the room but out of the player's sight (behind them): heard, never described.
        var unseen: [String] = []
        /// People somewhere else whom the player's message mentions.
        var away: [String] = []
        /// The world's ground facts (the weather, the year, the city).
        var facts: [String] = []
        /// The notable things in the place.
        var props: [String] = []
        /// Every fact fetched (people's included).
        var known: [String] = []
        /// One line per fetched card: what it was and why it was fetched.
        var why: [String] = []
    }

    static func clip(_ s: String, _ n: Int) -> String { Fovea.clip(s, n) }
    private static let leadingTitles: Set<String> = [
        "dr", "mr", "mrs", "ms", "miss", "prof", "professor", "doctor",
        "sir", "lady", "lord", "dame", "madam", "madame", "monsieur",
        "capt", "captain", "cmdr", "commander", "lt", "lieutenant", "ensign", "sub",
        "admiral", "general", "colonel", "major", "brigadier", "commodore", "marshal",
        "sergeant", "sgt", "corporal", "cpl", "private", "pvt", "lance", "staff", "colour", "color",
        "company", "regimental", "battalion", "squadron", "wing", "petty", "warrant",
        "first", "second", "third", "rear", "vice", "fleet", "acting", "senior", "junior",
        "csm", "rsm", "ssm", "2lt", "1lt", "lcpl", "pfc", "spc", "cpo", "po",
        "signaller", "signalman", "gunner", "sapper", "rifleman", "trooper", "crewman", "yeoman", "steward",
        "capcom", "fido", "eecom", "retro", "guido", "flight", "surgeon", "counselor", "counsellor", "quartermaster",
        "chief", "engineer", "helmsman", "officer", "constable", "detective", "inspector", "deputy", "assistant", "head",
        "master", "baker", "father", "mother", "sister", "brother", "elder",
        "old", "young", "little", "big", "uncle", "aunt", "king", "queen", "prince", "princess"
    ]

    /// The person's name with leading honorifics/ranks stripped (e.g. "Dr. Emil Sato" -> "Emil Sato",
    /// "Second Lieutenant Harold Ainsley" -> "Harold Ainsley", "Lance-Corporal George 'Geordie' Swan" -> "George 'Geordie' Swan").
    static func withoutTitle(_ name: String) -> String {
        let words = name.split(separator: " ").map(String.init)
        guard words.count >= 2 else { return name }
        var idx = 0
        while idx < words.count - 1 {
            let clean = words[idx].trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            let isTitle: Bool = leadingTitles.contains(clean) || (clean.contains("-") && clean.split(separator: "-").allSatisfy {
                leadingTitles.contains(String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".")))
            })
            if isTitle {
                idx += 1
            } else {
                break
            }
        }
        return words[idx...].joined(separator: " ")
    }

    /// The word a person goes by: their given name (skipping leading titles/ranks like "Dr." or
    /// "Chief Engineer"), or, for someone known only by what they are ("The police constable"),
    /// the last word ("constable"). Never "The" or "Dr.": punctuation breaks regex word boundaries.
    static func first(_ name: String) -> String {
        let words = name.split(separator: " ").map(String.init)
        if words.count >= 2, ["the", "a", "an"].contains(words[0].lowercased()) { return words.last ?? name }
        let stripped = withoutTitle(name).split(separator: " ").map(String.init)
        return stripped.first ?? words.first ?? name
    }

    /// Words worth matching on: four letters or more, and not the small words every sentence has.
    static func keywords(_ s: String) -> Set<String> {
        let plain: Set<String> = ["that", "this", "with", "from", "have", "what", "when", "where", "there", "their", "they", "them", "then",
                                  "about", "would", "could", "should", "which", "after", "before", "other", "these", "those", "while",
                                  "every", "under", "really", "think", "going", "something", "anything", "right", "still", "again", "your",
                                  "yours", "just", "like", "into", "over", "some", "here", "back", "want", "tell", "know", "look", "said",
                                  "says", "asks", "does", "will", "been", "were", "very", "much", "more", "also", "only", "even"]
        return Continuity.wordSet(s).filter { $0.count >= 4 && !plain.contains($0) }
    }

    /// The person's surname when they have both a given name and family name (e.g. "Lieutenant Commander Kofi Mensah" -> "Mensah",
    /// "Dr. Hannah Cho" -> "Cho"). Returns "" for single-word names, generic descriptions ("The police constable"), or systems ("Ship's Voice").
    static func surname(_ name: String) -> String {
        let rawWords = name.split(separator: " ").map(String.init)
        guard rawWords.count >= 2 else { return "" }
        if ["the", "a", "an"].contains(rawWords[0].lowercased()) { return "" }
        let stripped = withoutTitle(name).split(separator: " ").map(String.init)
        guard stripped.count >= 2 else { return "" }
        if stripped.contains(where: { $0.contains("'") || $0.contains("’") }) { return "" }
        let last = stripped.last?.trimmingCharacters(in: CharacterSet(charactersIn: ".,\"'“”")) ?? ""
        let nonSurnames: Set<String> = [
            "voice", "system", "computer", "interface", "host", "owner", "keeper", "shopkeeper",
            "guard", "clerk", "nurse", "waiter", "waitress", "bartender", "bookseller", "officer",
            "captain", "commander", "chief", "doctor", "ensign", "lieutenant", "sergeant", "corporal"
        ]
        guard last.count >= 3, !nonSurnames.contains(last.lowercased()) else { return "" }
        return last
    }

    /// Whether a text speaks of a person: their full name, their first name, their surname, or their role.
    static func mentions(_ p: LoreEntry, in text: String) -> Bool {
        let t = text.lowercased()
        if !p.name.isEmpty, t.contains(p.name.lowercased()) { return true }
        let words = Continuity.wordSet(t)
        let f = first(p.name).lowercased()
        if f.count >= 3, words.contains(f) { return true }
        let s = surname(p.name).lowercased()
        if s.count >= 3, words.contains(s) {
            // Avoid matching a shop/venue named after a character (e.g. "Pendleton's Curiosities")
            // unless the surname also appears outside that possessive place title.
            let venuePossessive = "\\b" + NSRegularExpression.escapedPattern(for: s) + "[’']s\\s+(?:curiosities|shop|bookshop|books|bar|caf[eé]|inn|tavern|store|house|parlour|parlor)\\b"
            let strippedVenue = t.replacingOccurrences(of: venuePossessive, with: " ", options: .regularExpression)
            if Continuity.wordSet(strippedVenue).contains(s) { return true }
        }
        guard !p.role.isEmpty else { return false }
        let role = Continuity.roleLabel(p.role).lowercased().replacingOccurrences(of: "the ", with: "")
        return role.count >= 4 && t.contains(role)
    }

    /// "she/her" from "Dolores Vega uses she/her.", or "".
    static func pronoun(_ name: String, in a: Adventure) -> String {
        guard let f = a.facts.first(where: { $0.hasPrefix(name + " uses ") }) else { return "" }
        return String(f.dropFirst(name.count + 6)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    /// The facts filed under a person (their pronoun fact and room-layout links aside:
    /// the card shows pronouns, and room doors/leads carry room topology).
    static func facts(about p: LoreEntry, in a: Adventure) -> [String] {
        a.facts.filter { f in
            guard !f.hasPrefix(p.name + " uses ") else { return false }
            guard !f.localizedCaseInsensitiveContains("connects via") else { return false }
            return mentions(p, in: f)
        }
    }

    /// The card a whereabouts line belongs to.
    static func card(for w: Whereabout, in a: Adventure) -> LoreEntry? {
        a.cast.first { $0.name.caseInsensitiveCompare(w.name) == .orderedSame }
            ?? a.cast.first { first($0.name).caseInsensitiveCompare(first(w.name)) == .orderedSame }
    }

    /// Items and factions the story has not brought up yet stay locked: the read can't pick them
    /// and nothing offers them to the storyteller.
    static func locked(_ a: Adventure, spoken: String) -> Set<String> {
        Set(a.lore.filter { ($0.kind == .item || $0.kind == .faction) && !$0.byPlayer && !Continuity.names(place: $0.name, in: spoken) }
            .map { $0.name.lowercased() })
    }

    /// The names the read may say a message is about: every card the world holds (people, places,
    /// items) and the things in this place, minus what is still locked.
    static func menu(_ a: Adventure, input: String) -> [String] {
        let spoken = a.transcript.map(\.text).joined(separator: " ") + " " + input
        let shut = locked(a, spoken: spoken)
        var out: [String] = []
        func add(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !shut.contains(t.lowercased()), !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
            out.append(t)
        }
        for e in a.lore where !e.isPlayer { add(e.name) }
        for p in a.places { add(p) }
        for t in props(a) { add(t) }
        return Array(out.prefix(30))
    }

    /// The things in the place the player is in. A place keeps its own things; they never follow
    /// the player from one place into the next.
    static func props(_ a: Adventure) -> [String] {
        a.location.isEmpty ? a.things : (a.placeThings[a.location.lowercased()] ?? (a.placeThings.isEmpty ? a.things : []))
    }

    /// Whether a whereabouts line puts someone behind the player, where they can't be seen
    /// ("behind you", "at your back"; not "behind the bar").
    static func behindPlayer(_ w: Whereabout) -> Bool {
        let t = (w.at + " " + w.doing).lowercased()
        return t.range(of: #"\b(behind (you|the player|your)|at your back|over your shoulder|out of (your|the player's) (sight|view))\b"#, options: .regularExpression) != nil
    }

    /// "Behind the bar" is across the counter from a customer, in front of them. Small models read
    /// it as "behind you", so the card says which way they are.
    static func facing(_ w: Whereabout) -> String {
        guard !behindPlayer(w) else { return "" }
        let t = w.at.lowercased()
        return t.range(of: #"\bbehind (the |a |his |her |their )?([a-z-]+ ){0,2}(bar|counter|desk|register|till|stall|bench|table)\b"#, options: .regularExpression) != nil
            ? " (across the counter from you, in front of you, not behind you)" : ""
    }

    /// The place card for where the player is, if the world has one.
    static func placeCard(_ a: Adventure) -> LoreEntry? {
        guard !a.location.isEmpty else { return nil }
        return a.lore.first { $0.kind == .place && $0.name.caseInsensitiveCompare(a.location) == .orderedSame }
            ?? a.lore.first { $0.kind == .place && Continuity.names(place: $0.name, in: a.location) }
    }

    /// The premise: two or three sentences that say what this story is and who the player is.
    /// It stands in for the long story bible, whose prose goes stale as soon as the player moves.
    static func premise(_ a: Adventure) -> String {
        var s: [String] = []
        let world = [a.setup.world, a.setup.describe].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !world.isEmpty {
            s.append(clip(world.joined(separator: ". "), 280))
        } else if !a.bible.isEmpty {
            let lead = PresenceFilter.sentences(a.bible).prefix(2).joined(separator: " ")
            s.append(clip(lead, 280))
        }
        let me = a.lore.first(where: \.isPlayer)?.desc ?? ""
        let who = a.setup.who.isEmpty ? me : a.setup.who + (a.setup.traits.isEmpty ? "" : ". " + a.setup.traits)
        if !who.isEmpty { s.append("The player is " + clip(who, 220)) }
        if a.setup.simulator, !a.setup.goal.isEmpty { s.append("What they came for: " + clip(a.setup.goal, 200)) }
        return s.joined(separator: "\n")
    }

    /// Picks what the storyteller sees without asking: the place, whoever the player is facing
    /// (their full card), and the names of anyone else in the room, like the edge of an eye's view.
    /// Everything else comes only through a lookup (see `Looks`). `opening` paints the whole room,
    /// so everyone placed there gets their full card; `around` is set when a lookup asked what is
    /// in the place. `asking`: the player asked something, so whoever they face may open up.
    static func pick(_ a: Adventure, input: String, opening: Bool, around: Bool, asking: Bool = false) -> Pick {
        var p = Pick()
        let me = first(a.playerName).lowercased()

        // The place.
        if !a.location.isEmpty {
            let desc: String = placeCard(a)?.desc ?? ""
            p.place = desc.isEmpty ? a.location : a.location + ": " + clip(desc, 200)
            p.why.append(desc.isEmpty ? "Place: \(a.location) (no description yet)" : "Place card: \(a.location)")
        } else {
            p.why.append("Place: not named yet (the player is on the move)")
        }
        if opening || around {
            p.props = Array(props(a).prefix(6))
            if !p.props.isEmpty { p.why.append("Props here: \(p.props.count)" + (opening ? " (opening)" : " (looked around)")) }
        }

        // The people: a full card for whoever the player is facing, a name for the rest of the
        // room, and someone elsewhere only when the message names them.
        let others = a.whereabouts.filter { w in
            let f = first(w.name).lowercased()
            return !f.isEmpty && f != me && f != "you"
        }
        for w in others {
            let c = card(for: w, in: a)
            let name = c?.name ?? w.name
            let pr = pronoun(name, in: a)
            let spot = Continuity.placed(w.at) + facing(w) + (w.doing.isEmpty ? "" : ", " + w.doing)
            let named = c.map { mentions($0, in: input) } ?? input.lowercased().contains(first(w.name).lowercased())
            // Foveated: someone behind the player who isn't talking to them is only heard.
            if w.here != false, w.engaged != true, behindPlayer(w) {
                let role: String = c.map { Continuity.roleLabel($0.role) } ?? ""
                let who: String = role.isEmpty ? name : name + " (" + role + ")"
                p.unseen.append(who)
                p.why.append(name + ": behind you, heard but not seen")
                continue
            }
            if w.here != false, opening || w.engaged == true {
                let role: String = c?.role ?? ""
                var line: String = name
                if !role.isEmpty { line += " (\(role))" }
                if !pr.isEmpty { line += ", " + pr }
                if let c, !c.desc.isEmpty { line += ": " + clip(c.desc, 200) }
                line += " Now: " + clip(spot, 120) + "."
                let theirs = c.map { Array(facts(about: $0, in: a).suffix(3)) } ?? []
                if !theirs.isEmpty { line += " Known: " + theirs.map { clip($0, 150) }.joined(separator: " ") }
                // Their private life reaches the storyteller only when the player, facing them, asks.
                if !opening, w.engaged == true, let c, !c.privateLife.isEmpty, asking {
                    line += " Private (they kept this to themselves until now; they share a little of it only because you asked): " + clip(c.privateLife, 200)
                    p.why.append(name + ": private life shared, you asked")
                }
                p.with.append(line)
                p.known += theirs
                let reason: String = opening ? "in the opening scene" : "you are facing them"
                let count: String = theirs.count == 1 ? "1 fact" : "\(theirs.count) facts"
                p.why.append(name + ": full card, " + reason + " (" + count + ")")
            } else if w.here != false {
                p.background.append(pr.isEmpty ? name : "\(name) (\(pr))")
                p.why.append("\(name): name only, at the edge of view")
            } else if named {
                p.away.append("\(name) is \(Continuity.placed(w.at)), not here: they can be talked about, not seen or heard.")
                p.why.append("\(name): elsewhere, named in your message")
            }
        }

        // The world's own ground (the weather, the year, the city) goes with every reply: the
        // first two facts the world was built with that are about nobody in particular. The
        // opening paints the world, so it gets a few more.
        let general = a.facts.filter { f in
            !a.cast.contains { f.hasPrefix($0.name + " uses ") || mentions($0, in: f) } && !Continuity.elsewhereFact(f, in: a)
        }
        // A fact about the room the story opened in (its record, its lamp) is not the world's
        // ground once the player is somewhere else.
        let firstPlace: String = a.places.first ?? ""
        let away = !firstPlace.isEmpty && !a.location.isEmpty && firstPlace.caseInsensitiveCompare(a.location) != .orderedSame
        let indoors = #"(?i)\b(record|gramophone|music|song|tune|piano|band|radio|fire|fireplace|lamp|candle|bar|room|table|window)s?\b"#
        let ground = Array(a.facts.prefix(8).filter { f in
            general.contains(f) && !f.hasPrefix("You") && !(away && f.range(of: indoors, options: .regularExpression) != nil)
        }.prefix(2))
        p.facts = opening ? Array(general.prefix(5)) : ground
        for f in p.facts {
            p.why.append("Fact: \"\(clip(f, 70))\" (" + (opening ? "opening" : "the world's ground, every reply") + ")")
        }
        p.known += p.facts
        return p
    }

    /// The scene as the storyteller reads it: the fetched cards, then the notes, then this moment
    /// (last, right before the player's words, because small models follow what they read last).
    static func briefing(_ a: Adventure, pick p: Pick, looked: [String], extra: [String], notes: [String], moment: String) -> String {
        var l: [String] = ["THE SCENE (the reply must agree with every line)"]
        if !p.place.isEmpty { l.append("- Place: " + p.place) }
        if !a.spot.isEmpty { l.append("- Where you are in it: " + a.spot) }
        if let sound = a.ambience[a.location.lowercased()], !a.location.isEmpty, !sound.isEmpty {
            l.append("- The background (keep it, don't reinvent it): " + sound)
        }
        if !a.storyTime.isEmpty {
            let sky: String = a.clock.map { ". " + Continuity.skyHint($0) } ?? ""
            l.append("- Time: \(a.storyTime)\(sky)")
        }
        if !p.with.isEmpty {
            l.append("- With you (only they speak and act):")
            l += p.with.map { "  - " + $0 }
        } else if !a.whereabouts.isEmpty {
            l.append("- With you: nobody in particular.")
        }
        let me = first(a.playerName).lowercased()
        let feel: [String] = a.whereabouts.filter { $0.here != false && $0.engaged == true && first($0.name).lowercased() != me }.compactMap { w in
            guard let c = card(for: w, in: a), let x = a.feelings[c.name.lowercased()] else { return nil }
            return c.name + " " + x
        }
        if !feel.isEmpty { l.append("- How they feel about you now (it carries into how they speak): " + feel.joined(separator: "; ")) }
        let facingCards: [LoreEntry] = a.whereabouts.filter { $0.here != false && $0.engaged == true && first($0.name).lowercased() != me }.compactMap { card(for: $0, in: a) }
        let want: [String] = facingCards.compactMap { c in
            let w = a.wants[c.name.lowercased()] ?? (c.wants.isEmpty ? nil : c.wants)
            return w.map { c.name + " wants " + $0 }
        }
        if !want.isEmpty { l.append("- What they want right now, and why (it shows in what they do; they don't say it unless you ask): " + want.joined(separator: "; ")) }
        for c in facingCards {
            guard let k = a.knows[c.name.lowercased()], !k.isEmpty else { continue }
            l.append("- What " + c.name + " knows about you (they remember it; nothing more): " + (k.filter { $0.hasPrefix("your name is ") }.suffix(1) + k.filter { !$0.hasPrefix("your name is ") }.suffix(4)).map { clip($0, 90) }.joined(separator: "; "))
        }
        for c in facingCards {
            guard let b = a.between[c.name.lowercased()], !b.isEmpty else { continue }
            l.append("- Between you and " + c.name + " so far: " + b.suffix(3).map { clip($0, 90) }.joined(separator: "; "))
        }
        if !a.body.isEmpty { l.append("- How you are: " + a.body) }
        if !a.feels.isEmpty { l.append("- How you feel (your own words): " + a.feels) }
        if !a.progress.isEmpty { l.append("- Toward what the player came for, so far: " + a.progress.suffix(2).map { clip($0, 110) }.joined(separator: " ")) }
        if !p.background.isEmpty { l.append("- Also in the room (quiet; they don't join in): " + p.background.joined(separator: ", ")) }
        if !p.unseen.isEmpty { l.append("- Behind you, out of sight (you can only hear them, a voice or a sound; never describe how they look or what they are doing): " + p.unseen.joined(separator: ", ")) }
        l += p.away.map { "- " + $0 }
        let held: String = a.carrying.isEmpty ? "nothing in particular" : a.carrying.prefix(6).joined(separator: "; ")
        l.append("- You have (nothing else): " + held)
        if !p.props.isEmpty { l.append("- Around you (use one only if the moment calls for it): " + p.props.joined(separator: "; ")) }
        if !a.pending.isEmpty { l += ["", "STILL HANGING (follow through when it fits; don't drop these)"] + a.pending.map { "- " + $0 } }
        if !p.facts.isEmpty { l += ["", "FACTS (always true)"] + p.facts.map { "- " + $0 } }
        if !looked.isEmpty { l += ["", "LOOKED UP (from the app; the reply agrees with every line)"] + looked.map { "- " + $0 } }
        if !extra.isEmpty { l += [""] + extra.map { "- " + $0 } }
        if !notes.isEmpty { l += ["", "NOTES"] + notes.map { "- " + $0 } }
        // The scene card has a budget (about 800 tokens): the newest kinds of line go first when it is over.
        for drop in ["- Toward what the player came for", "- How you are:", "- The background", "- What they want right now", "- Around you", "- How they feel about you"] {
            if l.reduce(0, { $0 + $1.count }) <= 3200 { break }
            l.removeAll { $0.hasPrefix(drop) }
        }
        if !moment.isEmpty { l += ["", "THIS MOMENT (write exactly this)", moment] }
        return l.joined(separator: "\n")
    }

    /// The scene line for the World panel, written in code from the cards.
    static func sceneLine(_ a: Adventure) -> String {
        let me = first(a.playerName).lowercased()
        let others = a.whereabouts.filter { let f = first($0.name).lowercased(); return f != me && f != "you" }
        let with = others.filter { $0.here != false && $0.engaged == true }.map(\.name)
        let room = others.filter { $0.here != false && $0.engaged != true }.map(\.name)
        var s = a.location.isEmpty ? "You are on the move." : "You are at " + a.location + "."
        if !with.isEmpty { s += " With you: " + with.joined(separator: " and ") + "." }
        if !room.isEmpty { s += " Also here: " + room.joined(separator: " and ") + "." }
        return s
    }
}
