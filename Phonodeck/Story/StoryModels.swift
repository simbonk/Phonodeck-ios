import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// A shareable Phonodeck experience (a small JSON file, "*.phonodeck").
    static let phonodeckExperience = UTType(exportedAs: "com.phonodeck.experience", conformingTo: .json)
}

/// Author-painted realism dossier carried directly inside `.phonodeck` files.
/// Lets story writers paint authentic period voice/vocabulary, historical or technical facts,
/// director notes, and full character dossiers that drive both Prebuilt and Fresh worlds.
struct WorldDossier: Codable, Hashable, Sendable {
    struct CharacterSheet: Codable, Hashable, Identifiable, Sendable {
        var id = UUID()
        var name: String = ""
        var role: String = ""
        var pronouns: String = ""
        var room: String = ""
        /// True for a ship/station/building computer or voice AI available in every room
        /// with its own voice (no physical body on a room floorplan).
        var omnipresent: Bool = false
        var looks: String = ""
        var wears: String = ""
        var voice: String = ""
        var habit: String = ""
        var wants: String = ""
        var backstory: String = ""
        var ties: String = ""

        /// True when explicitly marked `omnipresent` or assigned to "Every room" / "Everywhere".
        var isOmnipresent: Bool {
            if omnipresent { return true }
            let r = room.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return r == "everywhere" || r == "every room" || r == "all rooms" || r == "shipwide" || r == "stationwide" || r == "buildingwide"
        }

        init(
            id: UUID = UUID(),
            name: String = "",
            role: String = "",
            pronouns: String = "",
            room: String = "",
            omnipresent: Bool = false,
            looks: String = "",
            wears: String = "",
            voice: String = "",
            habit: String = "",
            wants: String = "",
            backstory: String = "",
            ties: String = ""
        ) {
            self.id = id
            self.name = name
            self.role = role
            self.pronouns = pronouns
            self.room = room
            self.omnipresent = omnipresent
            self.looks = looks
            self.wears = wears
            self.voice = voice
            self.habit = habit
            self.wants = wants
            self.backstory = backstory
            self.ties = ties
        }
        enum CodingKeys: String, CodingKey {
            case id, name, role, pronouns, room, omnipresent, looks, wears, voice, habit, wants, backstory, ties
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func s(_ k: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
            id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
            name = s(.name); role = s(.role); pronouns = s(.pronouns); room = s(.room)
            omnipresent = (try? c.decodeIfPresent(Bool.self, forKey: .omnipresent)) ?? false
            looks = s(.looks); wears = s(.wears)
            voice = s(.voice); habit = s(.habit); wants = s(.wants); backstory = s(.backstory); ties = s(.ties)
        }
    }

    /// Short, concrete period/technical speech and texture rules injected into `Fovea.system`
    /// so every turn sounds unmistakably grounded in this era and setting.
    var voiceAndVocabulary: String = ""
    /// Concrete historical, technical, or situational realism facts loaded into `coreFacts`
    /// and surfaced via `Inquiry` without bloating every turn's prompt.
    var realismFacts: [String] = []
    /// Hand-crafted character dossiers (applied to PrebuiltWorlds and passed to fresh renders).
    var characters: [CharacterSheet] = []
    /// Optional author/director notes on tone, authenticity, and pacing.
    var directorNotes: String = ""

    enum CodingKeys: String, CodingKey {
        case voiceAndVocabulary, realismFacts, characters, directorNotes
    }

    init(
        voiceAndVocabulary: String = "",
        realismFacts: [String] = [],
        characters: [CharacterSheet] = [],
        directorNotes: String = ""
    ) {
        self.voiceAndVocabulary = voiceAndVocabulary
        self.realismFacts = realismFacts
        self.characters = characters
        self.directorNotes = directorNotes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        voiceAndVocabulary = (try? c.decodeIfPresent(String.self, forKey: .voiceAndVocabulary)) ?? ""
        realismFacts = (try? c.decodeIfPresent([String].self, forKey: .realismFacts)) ?? []
        characters = (try? c.decodeIfPresent([CharacterSheet].self, forKey: .characters)) ?? []
        directorNotes = (try? c.decodeIfPresent(String.self, forKey: .directorNotes)) ?? ""
    }

    var isEmpty: Bool {
        voiceAndVocabulary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && realismFacts.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && characters.isEmpty
            && directorNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The set-up for an experience: everything the player chooses before the world is built.
/// This is also the shareable file format: export it, send it to a friend, and they import it.
struct Experience: Codable, Identifiable, Hashable {
    var format = 4
    var id = UUID()
    var title = ""
    var author = ""
    /// true = experience (no plot, the player's own goal); false = a curated story with a hidden roadmap.
    var simulator = false
    var feeling = ""
    var describe = ""
    var world = ""
    var vibe = ""
    var who = ""
    /// Optional default pronouns for the protagonist in this story (e.g. "they/them", "she/her", "he/him").
    /// Overridden automatically when the player sets their own pronouns in Settings.
    var playerPronouns = ""
    var traits = ""
    var place = ""
    var goal = ""
    var hook = ""
    var allies = ""
    var threat = ""
    var play = ""
    var avoid = ""
    /// Who the player is drawn to, if anyone ("No romance" or empty for none).
    var romance = ""
    /// A guide for a good series of events, for the Game Master only.
    var beats = ""
    var minutes = 20
    /// Optional portable Story Poles Blueprint (A→B→C→D poles, gates, gravity pulls, and finale)
    /// carried directly inside `.phonodeck` files so anyone importing the story gets the full arc.
    var caseBoard: CaseBoard? = nil
    /// Optional author-painted realism dossier (period voice, historical/technical facts, character sheets).
    var dossier: WorldDossier? = nil
    /// Optional global simulation blueprint (calendar/clock, scheduled events, dynamic alliances,
    /// epistemic knowledge facts, and reactive NPC triggers) carried inside `.phonodeck` files.
    var blueprint: WorldBlueprint? = nil
    /// When a story writer saves a customized copy of a built-in prebuilt world, remembers the
    /// underlying prebuilt template ID so fast ~3s launch still works with all author edits applied.
    var basePrebuiltID: UUID? = nil

    enum CodingKeys: String, CodingKey {
        case format, id, title, author, simulator, feeling, describe, world, vibe, who, playerPronouns, traits, place, goal, hook, allies, threat, play, avoid, romance, beats, minutes, caseBoard, dossier, blueprint, basePrebuiltID
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
        format = (try? c.decodeIfPresent(Int.self, forKey: .format)) ?? 1
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        title = s(.title); author = s(.author); feeling = s(.feeling); describe = s(.describe); world = s(.world)
        vibe = s(.vibe); who = s(.who); playerPronouns = s(.playerPronouns); traits = s(.traits); place = s(.place); goal = s(.goal); hook = s(.hook)
        allies = s(.allies); threat = s(.threat); play = s(.play); avoid = s(.avoid); romance = s(.romance); beats = s(.beats)
        simulator = (try? c.decodeIfPresent(Bool.self, forKey: .simulator)) ?? false
        minutes = (try? c.decodeIfPresent(Int.self, forKey: .minutes)) ?? 20
        caseBoard = try? c.decodeIfPresent(CaseBoard.self, forKey: .caseBoard)
        dossier = try? c.decodeIfPresent(WorldDossier.self, forKey: .dossier)
        blueprint = try? c.decodeIfPresent(WorldBlueprint.self, forKey: .blueprint)
        basePrebuiltID = try? c.decodeIfPresent(UUID.self, forKey: .basePrebuiltID)
    }

    /// The questionnaire as the architect model sees it.
    func answers(player: PlayerDetails) -> String {
        var lines: [String] = []
        func add(_ label: String, _ v: String) { if !v.trimmingCharacters(in: .whitespaces).isEmpty { lines.append(label + ": " + v) } }
        add("Description", describe)
        add("World and era", world)
        add("Where it begins", place)
        add("Who the player is", who)
        add("Strengths and flaws", traits)
        add(simulator ? "Player's goal" : "The hook", simulator ? goal : (hook.isEmpty ? goal : hook))
        add("Companions", allies)
        add("What stands in the way", threat)
        add("Mood", vibe)
        add("Style of play", play)
        add("Content boundaries", avoid)
        add("Story guide for the Game Master", beats)
        if let d = dossier, !d.isEmpty {
            add("Period voice and vocabulary", d.voiceAndVocabulary)
            add("Director's notes", d.directorNotes)
            let cleanFacts = d.realismFacts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !cleanFacts.isEmpty {
                add("Historical and technical realism facts", cleanFacts.joined(separator: " | "))
            }
            if !d.characters.isEmpty {
                let charLines = d.characters.compactMap { ch -> String? in
                    let n = ch.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !n.isEmpty else { return nil }
                    let bits = [
                        ch.role.isEmpty ? nil : ch.role,
                        ch.pronouns.isEmpty ? nil : ch.pronouns,
                        ch.room.isEmpty ? nil : "in \(ch.room)",
                        ch.wears.isEmpty ? nil : "wearing \(ch.wears)",
                        ch.voice.isEmpty ? nil : "voice: \(ch.voice)",
                        ch.backstory.isEmpty ? nil : "backstory: \(ch.backstory)"
                    ].compactMap { $0 }
                    return bits.isEmpty ? n : "\(n) (\(bits.joined(separator: "; ")))"
                }
                if !charLines.isEmpty { add("Character dossiers", charLines.joined(separator: " || ")) }
            }
        }
        add("Player's name", player.name)
        if player.age > 0 { lines.append("Player's age: \(player.age)") }
        add("Player's gender", player.gender)
        let effPronouns = PrebuiltWorlds.resolvePlayerPronouns(player: player, setup: self)
        add("Player's pronouns", effPronouns)
        if player.age == 0 || player.age >= 18 {
            if !romance.isEmpty { add("Romance", romance) }
            else if !player.interest.isEmpty { lines.append("About the real player (background only; romance only if the player starts it): interested in " + player.interest) }
        }
        return lines.joined(separator: "\n")
    }
}

struct PlayerDetails {
    var name: String
    var age: Int
    var gender: String
    var interest: String
    var pronouns: String = ""

    static var saved: PlayerDetails {
        let d = UserDefaults.standard
        return PlayerDetails(
            // The player's name is never kept between stories: each story learns it in play.
            name: "", age: 0,
            gender: d.string(forKey: "playerGender") ?? "",
            interest: d.string(forKey: "playerInterest") ?? "",
            pronouns: d.string(forKey: "playerPronouns") ?? "")
    }
}

/// Something the world knows about: a person, a place, an item or a faction. The World panel
/// lists these, the Game Master is reminded of them, and the memory pass adds to them as you play.
struct LoreEntry: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case person, place, item, faction, other }

    var id = UUID()
    var name: String
    var kind: Kind = .other
    var desc = ""
    /// How the player first knows a person ("the old fisherman"), until the story reveals the name.
    var role = ""
    /// The player already knows this person's name (or the story has revealed it).
    var known = true
    /// What a person wants: their private agenda.
    var wants = ""
    /// What a person keeps to themselves (a hope, a worry, family, money). The storyteller sees it
    /// only when the player asks about that person, so the opening and narration never spill it.
    var privateLife = ""
    /// How this person knows the others here ("Walter: pours her the same gin every Thursday and
    /// keeps her secret"). Asked once at the start so the people stay consistent with each other;
    /// it shows in how they act, and nobody explains it unless the player asks.
    var ties = ""
    /// What they keep close, from easiest to share to hardest (a small worry, then a regret, then
    /// what they'd tell almost nobody). Made once with them; the talk opens one more each time the
    /// player shows real interest (see `Adventure.opened`), so a revelation is earned, a step at a time.
    var depths: [String] = []
    /// Everything this person has said aloud in the story, in order ("turn 2: Sarah was my first
    /// customer…"), for their card and for looking back. Never sent whole to the storyteller.
    var said: [String] = []
    /// How a person comes across in the room, asked once when they are made: how they look, what
    /// they wear, how they sound, and one habit of theirs. Sent with them every time they're in a
    /// scene, so they read as a real person from the first line.
    var looks = ""
    var wears = ""
    var voice = ""
    var habit = ""
    var isPlayer = false
    /// True for a ship/station/building computer or voice AI available in every room
    /// with its own voice (no physical body on a room floorplan).
    var omnipresent = false
    /// The player wrote or edited this entry; their words always win.
    var byPlayer = false
    /// The turn it was last updated in play.
    var updatedTurn: Int?

    init(name: String, kind: Kind, desc: String = "", role: String = "", known: Bool = true, wants: String = "", isPlayer: Bool = false, omnipresent: Bool = false) {
        self.name = name; self.kind = kind; self.desc = desc; self.role = role; self.known = known; self.wants = wants; self.isPlayer = isPlayer; self.omnipresent = omnipresent
    }

    enum CodingKeys: String, CodingKey { case id, name, kind, desc, role, known, wants, privateLife, ties, depths, said, looks, wears, voice, habit, isPlayer, omnipresent, byPlayer, updatedTurn }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .other
        desc = (try? c.decodeIfPresent(String.self, forKey: .desc)) ?? ""
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? ""
        known = (try? c.decodeIfPresent(Bool.self, forKey: .known)) ?? true
        wants = (try? c.decodeIfPresent(String.self, forKey: .wants)) ?? ""
        privateLife = (try? c.decodeIfPresent(String.self, forKey: .privateLife)) ?? ""
        ties = (try? c.decodeIfPresent(String.self, forKey: .ties)) ?? ""
        depths = (try? c.decodeIfPresent([String].self, forKey: .depths)) ?? []
        said = (try? c.decodeIfPresent([String].self, forKey: .said)) ?? []
        looks = (try? c.decodeIfPresent(String.self, forKey: .looks)) ?? ""
        wears = (try? c.decodeIfPresent(String.self, forKey: .wears)) ?? ""
        voice = (try? c.decodeIfPresent(String.self, forKey: .voice)) ?? ""
        habit = (try? c.decodeIfPresent(String.self, forKey: .habit)) ?? ""
        isPlayer = (try? c.decodeIfPresent(Bool.self, forKey: .isPlayer)) ?? false
        omnipresent = (try? c.decodeIfPresent(Bool.self, forKey: .omnipresent)) ?? false
        byPlayer = (try? c.decodeIfPresent(Bool.self, forKey: .byPlayer)) ?? false
        updatedTurn = try? c.decodeIfPresent(Int.self, forKey: .updatedTurn)
    }

    static func kind(from s: String) -> Kind {
        switch s.lowercased() {
        case "person", "character", "people", "animal", "creature": .person
        case "place", "location": .place
        case "item", "object", "thing": .item
        case "faction", "group", "organisation", "organization": .faction
        default: .other
        }
    }

    var label: String {
        switch kind {
        case .person: isPlayer ? "You" : "Character"
        case .place: "Place"
        case .item: "Item"
        case .faction: "Faction"
        case .other: "Other"
        }
    }
}

struct Act: Codable, Hashable {
    var from: Double
    var to: Double
    var goal: String
}

struct Beat: Codable, Hashable {
    var text: String
    var done = false
}

struct StoryTurn: Codable, Identifiable, Hashable {
    enum Role: String, Codable { case player, gm }
    var id = UUID()
    var role: Role
    var text: String
    /// Behind the scenes, for the story export: what the Game Master planned before this reply
    /// (director notes, recalled memories, its reasoning and plan) and its review afterwards.
    var before: String? = nil
    var after: String? = nil
    /// Exactly what the storyteller was sent for this reply (grounded engine), for "Copy with prompts".
    var prompt: String? = nil
    /// Who the player was talking with on this turn (lowercased card name), so per-character
    /// conversation summaries only fold in turns with that person.
    var partner: String? = nil
}

struct Mood: Codable, Hashable {
    var feeling: Int?
    var enjoying = ""
    var leavingPlot = false
}

/// The hidden showrunner's notes: what the world is up to behind the player's back. Made after a
/// couple of turns and revised every ten, like the web app's "GM notes". Never shown in the story.
struct ShowrunnerNotes: Codable, Hashable {
    struct StoryThread: Codable, Hashable {
        var thread: String
        var status = "seeded"
    }
    struct Agenda: Codable, Hashable {
        var name: String
        var wants = ""
        var fears = ""
        var secret = ""
        var nextMove = ""
    }
    var voice = ""
    var secrets: [String] = []
    var threads: [StoryThread] = []
    var bigReveal = ""
    var cast: [Agenda] = []

    /// As the Game Master reads them, kept short so the prompt fits on the phone.
    var text: String {
        var lines: [String] = []
        if !voice.isEmpty { lines.append("Narrative voice: " + voice) }
        if !secrets.isEmpty { lines.append("Secrets (not yet known to the player):\n" + secrets.prefix(5).map { "- " + $0 }.joined(separator: "\n")) }
        if !threads.isEmpty { lines.append("World threads:\n" + threads.prefix(4).map { "- [\($0.status)] " + $0.thread }.joined(separator: "\n")) }
        if !cast.isEmpty {
            lines.append("Cast agendas (each person acts on these, on-screen or off):\n" + cast.prefix(4).map { c in
                "- \(c.name): wants \(c.wants); fears \(c.fears)" + (c.secret.isEmpty ? "" : "; secret: \(c.secret)") + (c.nextMove.isEmpty ? "" : "; next move: \(c.nextMove)")
            }.joined(separator: "\n"))
        }
        if !bigReveal.isEmpty { lines.append("Big reveal to build toward: " + bigReveal) }
        return String(lines.joined(separator: "\n").prefix(1600))
    }
}

/// Two places the player has moved between (the mission map).
struct MapLink: Codable, Hashable {
    var from: String
    var to: String
}

struct Grade: Codable, Hashable {
    var grade: String
    var comment: String
}

struct ReportCard: Codable, Hashable {
    var title: String
    var summary: String
    var storyteller: Grade
    var player: Grade
    var next: String
}

/// A story in progress (or finished), saved as JSON in the current space's folder.
struct Adventure: Codable, Identifiable, Hashable {
    var id = UUID()
    var created = Date()
    var updated = Date()
    var setup: Experience
    var title: String
    var bible = ""
    var location = ""
    var playerName = ""
    /// Player's canonical pronouns in this story (e.g. "she/her", "he/him", "they/them").
    var playerPronouns = ""
    /// People, places, items and factions (the player's own entry included).
    var lore: [LoreEntry] = []
    var beats: [Beat] = []
    var roadmap: [Act] = []
    var secrets: [String] = []
    var events: [String] = []
    var chapters: [String] = []
    /// How many turns at the start of the transcript are already covered by chapters.
    var summarisedTurns = 0
    var goalProgress = ""
    var mood = Mood()
    var transcript: [StoryTurn] = []
    var minutes: Int
    var elapsed: Double = 0
    var lastSendAt: Date?
    var turnTimes: [Double] = []
    var left: Int?
    var ended = false
    var report: ReportCard?
    var lastDirector: [String: Int] = [:]
    /// The showrunner's hidden notes (nil until they are first made).
    var notes: ShowrunnerNotes?
    /// The player turn the notes were last written at, and whether a hand edit made them stale.
    var notesTurn = 0
    var notesStale = false
    /// The player turn the story bible was last rewritten at.
    var bibleTurn = 0
    /// The mission map: places in the order they were first visited, and the moves between them.
    var places: [String] = []
    var links: [MapLink] = []
    /// Continue: the earlier part this story continues, and how it connects ("Right where it left
    /// off", "Some time later"; older saves may say sequel, years later, fresh start or prequel).
    /// Recall searches the earlier parts too, unless the connection says their events haven't happened.
    var sequelOf: UUID?
    var link = ""
    /// The Game Master's look-ahead, written while the last reply is read aloud: facts that must
    /// stay true (pronouns, what the player has, who is present), slips in the last reply to
    /// quietly correct from now on, and the proposed next move, which the plan realigns to
    /// whatever the player actually says.
    var facts: [String] = []
    /// The facts the story was built with (the cards, ages, years here), set at the first turn.
    /// They are the person's core lore: always offered first, never pushed out by what is learned in talk.
    var coreFacts: [String] = []
    var fixes: [String] = []
    var nextMove = ""
    /// The scene right now, as the last review saw it: where the player is, who is with them and
    /// exactly where, where the other named people are, and what the player is wearing and carrying.
    var scene = ""
    /// Story time and continuity, spelled out for the Game Master so it never loses track: the
    /// time of day in the story, the timeline of what happened when ("Last night: the storm broke"),
    /// and where each named person is, what they are doing and where they are heading.
    var storyTime = ""
    var timeline: [String] = []
    var whereabouts: [Whereabout] = []
    /// The scene card's lists, kept in code and updated by the review after each reply: what the
    /// player has with them, and the notable things in the place they are in.
    var carrying: [String] = []
    var things: [String] = []
    /// The things the story has shown in each place, by place name (lowercased). A place keeps its
    /// things while the player is away and shows them again on the way back; a place nobody has
    /// described yet has none.
    var placeThings: [String: [String]] = [:]
    /// The story clock, kept in code: minutes from midnight on the day the story opens (nil until a
    /// time of day is known). It moves forward with play and never runs backwards; `storyTime` is
    /// written from it.
    var clock: Int?
    /// Seconds the Game Master spent thinking before the last reply began (the clock doesn't count them).
    var gmWait: Double = 0
    /// Nameless until introduced: nobody, the player included, has a name in the story until it is
    /// said in the story. Until then people go by their role ("the bartender"), and the storyteller
    /// is never shown the name. New stories start this way; older saves keep their names.
    var nameless = false
    /// What the last world check after a reply changed and refused, for the World panel.
    var checks: [String] = []
    /// The turn guide: one snapshot of the world per turn (what was in view, what was looked up,
    /// what the rebuild asked and what changed), for the World panel.
    var frames: [WorldFrame] = []
    /// The player turn when the player was last in each place (by lowercased name), so a return
    /// after a good while away can catch the place up.
    var placeSeen: [String: Int] = [:]
    /// The story clock when the player was last in each place, so a return knows how long it has
    /// been and whether the time of day has changed.
    var placeClock: [String: Int] = [:]
    /// What is still hanging: a drink ordered and not yet come, a question not yet answered,
    /// something someone said they would do. Rewritten by the rebuild each turn.
    var pending: [String] = []
    /// How each person feels about the player now, in a word or two, by lowercased card name.
    var feelings: [String: String] = [:]
    /// Where the player is in the place ("on a stool at the bar, across from the bartender").
    var spot = ""
    /// The background of each place (its sounds and light), by lowercased place name.
    var ambience: [String: String] = [:]
    /// What each person wants right now, in a few words, by lowercased card name.
    var wants: [String: String] = [:]
    /// What each person knows about the player (only what the player said or showed them).
    var knows: [String: [String]] = [:]
    /// What has happened between each person and the player ("you bought him a drink"), newest
    /// last, by lowercased card name. Kept on their card so later moments remember it.
    var between: [String: [String]] = [:]
    /// Permanent, un-trimmed archive of meaningful shared moments, player gestures, confessions,
    /// promises, and turning points with each character (capped at 30 per character, keyed by
    /// lowercased card name). Zero extra tokens on normal foveated turns; surfaced on-demand by
    /// Inquiry (`past_dialogue` / `relationship`) whenever the player recalls earlier moments.
    var sharedMoments: [String: [String]] = [:]
    /// A running summary of the player's talk with each person, older than the last few messages
    /// the storyteller sees word for word, by lowercased card name. At most about 80 words, so a
    /// long talk costs no more than a short one.
    var talkSummary: [String: String] = [:]
    /// How many transcript turns with each person have already been folded into `talkSummary`,
    /// keyed by lowercased card name, so turns with one character never leak into another's summary.
    var talkSummarised: [String: Int] = [:]
    /// How many of each person's `depths` beyond the first the talk has opened, by lowercased card
    /// name, and the turn the last one opened.
    var opened: [String: Int] = [:]
    var openedAt: [String: Int] = [:]
    /// How the player is, physically ("soaked and cold, one drink in").
    var body = ""
    /// How the player says they feel, in their own words ("homesick", "nervous about the job").
    var feels = ""
    /// What has been reached toward the goal so far, one short sentence each.
    var progress: [String] = []
    /// The world as rooms on a grid of 1 m squares, and the room the player is in.
    var rooms: [Room] = []
    var roomID: UUID?
    /// Optional guided-adventure clue & objective tracker (nil for open sandbox stories).
    var caseBoard: CaseBoard? = nil
    /// Organic player-initiated intentions / active threads in open Experience Simulator stories
    /// (empty during pure presence; created only when the player probes or commits to acting on a hint).
    var activeThreads: [String] = []
    /// Central optional Director's Ledger (countdown clock pinned to `clock`, live situation gauges).
    /// Empty / N/A by default so open hangouts stay uncluttered with 0 extra prompt tokens.
    var ledger: WorldLedger = WorldLedger()
    /// Navigation frame for walls and headings: `.compass` (north/south/east/west) or `.shipboard` (forward/aft/starboard/port).
    var spatialFrame: SpatialFrame = .compass

    var playerTurns: Int { transcript.filter { $0.role == .player }.count }
    var isShort: Bool { minutes <= 15 }
    /// The people of the story, besides the player.
    var cast: [LoreEntry] { lore.filter { $0.kind == .person && !$0.isPlayer } }
    /// Omnipresent voice-only characters (e.g. a ship's computer or station AI available in every room).
    var omnipresentCast: [LoreEntry] { cast.filter(\.omnipresent) }

    init(setup: Experience, title: String, minutes: Int) {
        self.setup = setup; self.title = title; self.minutes = minutes
    }

    enum CodingKeys: String, CodingKey {
        case id, created, updated, setup, title, bible, location, playerName, playerPronouns, lore, cast, beats, roadmap, secrets, events, chapters,
             summarisedTurns, goalProgress, mood, transcript, minutes, elapsed, lastSendAt, turnTimes, left, ended, report, lastDirector,
             notes, notesTurn, notesStale, bibleTurn, places, links, sequelOf, link, facts, fixes, nextMove, scene,
             storyTime, timeline, whereabouts, gmWait, clock, carrying, things, placeThings, nameless, checks, frames, placeSeen,
             pending, feelings, spot, ambience, wants, knows, body, feels, progress, placeClock, between, sharedMoments, rooms, roomID, coreFacts, talkSummary, talkSummarised, opened, openedAt, caseBoard, activeThreads, ledger, spatialFrame
    }

    /// Tolerant: stories saved by an older version (with "cast" instead of "lore") still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        id = v(.id, UUID()); created = v(.created, Date()); updated = v(.updated, Date())
        setup = try c.decode(Experience.self, forKey: .setup)
        title = v(.title, "Untitled"); bible = v(.bible, ""); location = v(.location, ""); playerName = v(.playerName, ""); playerPronouns = v(.playerPronouns, "")
        lore = v(.lore, [LoreEntry]())
        if lore.isEmpty {
            struct OldCast: Decodable { var name: String?; var role: String?; var known: Bool?; var desc: String? }
            lore = v(.cast, [OldCast]()).compactMap { o in
                guard let n = o.name, !n.isEmpty else { return nil }
                return LoreEntry(name: n, kind: .person, desc: o.desc ?? "", role: o.role ?? "", known: o.known ?? false)
            }
        }
        beats = v(.beats, []); roadmap = v(.roadmap, []); secrets = v(.secrets, []); events = v(.events, []); chapters = v(.chapters, [])
        summarisedTurns = v(.summarisedTurns, 0); goalProgress = v(.goalProgress, ""); mood = v(.mood, Mood())
        transcript = v(.transcript, []); minutes = v(.minutes, 20); elapsed = v(.elapsed, 0)
        lastSendAt = try? c.decodeIfPresent(Date.self, forKey: .lastSendAt)
        turnTimes = v(.turnTimes, []); left = try? c.decodeIfPresent(Int.self, forKey: .left); ended = v(.ended, false)
        report = try? c.decodeIfPresent(ReportCard.self, forKey: .report); lastDirector = v(.lastDirector, [:])
        notes = try? c.decodeIfPresent(ShowrunnerNotes.self, forKey: .notes)
        notesTurn = v(.notesTurn, 0); notesStale = v(.notesStale, false); bibleTurn = v(.bibleTurn, 0)
        places = v(.places, []); links = v(.links, [])
        sequelOf = try? c.decodeIfPresent(UUID.self, forKey: .sequelOf); link = v(.link, "")
        facts = v(.facts, []); coreFacts = v(.coreFacts, []); fixes = v(.fixes, []); nextMove = v(.nextMove, ""); scene = v(.scene, "")
        storyTime = v(.storyTime, ""); timeline = v(.timeline, []); whereabouts = v(.whereabouts, []); carrying = v(.carrying, []); things = v(.things, []); placeThings = v(.placeThings, [:]); gmWait = v(.gmWait, 0)
        clock = try? c.decodeIfPresent(Int.self, forKey: .clock)
        nameless = v(.nameless, false); checks = v(.checks, [])
        frames = v(.frames, [WorldFrame]()); placeSeen = v(.placeSeen, [String: Int]())
        pending = v(.pending, [String]()); feelings = v(.feelings, [String: String]()); spot = v(.spot, ""); ambience = v(.ambience, [String: String]())
        wants = v(.wants, [String: String]()); knows = v(.knows, [String: [String]]()); body = v(.body, ""); feels = v(.feels, ""); progress = v(.progress, [String]())
        placeClock = v(.placeClock, [String: Int]()); between = v(.between, [String: [String]]()); sharedMoments = v(.sharedMoments, [String: [String]]())
        rooms = v(.rooms, [Room]()); roomID = try? c.decodeIfPresent(UUID.self, forKey: .roomID)
        caseBoard = try? c.decodeIfPresent(CaseBoard.self, forKey: .caseBoard)
        activeThreads = v(.activeThreads, [String]())
        ledger = v(.ledger, WorldLedger())
        spatialFrame = v(.spatialFrame, .compass)
        talkSummary = v(.talkSummary, [String: String]()); talkSummarised = v(.talkSummarised, [String: Int]())
        opened = v(.opened, [String: Int]()); openedAt = v(.openedAt, [String: Int]())
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(created, forKey: .created); try c.encode(updated, forKey: .updated)
        try c.encode(setup, forKey: .setup); try c.encode(title, forKey: .title); try c.encode(bible, forKey: .bible)
        try c.encode(location, forKey: .location); try c.encode(playerName, forKey: .playerName); try c.encode(playerPronouns, forKey: .playerPronouns); try c.encode(lore, forKey: .lore)
        try c.encode(beats, forKey: .beats); try c.encode(roadmap, forKey: .roadmap); try c.encode(secrets, forKey: .secrets)
        try c.encode(events, forKey: .events); try c.encode(chapters, forKey: .chapters); try c.encode(summarisedTurns, forKey: .summarisedTurns)
        try c.encode(goalProgress, forKey: .goalProgress); try c.encode(mood, forKey: .mood); try c.encode(transcript, forKey: .transcript)
        try c.encode(minutes, forKey: .minutes); try c.encode(elapsed, forKey: .elapsed); try c.encodeIfPresent(lastSendAt, forKey: .lastSendAt)
        try c.encode(turnTimes, forKey: .turnTimes); try c.encodeIfPresent(left, forKey: .left); try c.encode(ended, forKey: .ended)
        try c.encodeIfPresent(report, forKey: .report); try c.encode(lastDirector, forKey: .lastDirector)
        try c.encodeIfPresent(notes, forKey: .notes); try c.encode(notesTurn, forKey: .notesTurn)
        try c.encode(notesStale, forKey: .notesStale); try c.encode(bibleTurn, forKey: .bibleTurn)
        try c.encodeIfPresent(sequelOf, forKey: .sequelOf); try c.encode(link, forKey: .link)
        try c.encode(facts, forKey: .facts); try c.encode(coreFacts, forKey: .coreFacts); try c.encode(fixes, forKey: .fixes); try c.encode(nextMove, forKey: .nextMove); try c.encode(scene, forKey: .scene)
        try c.encode(storyTime, forKey: .storyTime); try c.encode(timeline, forKey: .timeline); try c.encode(whereabouts, forKey: .whereabouts); try c.encode(carrying, forKey: .carrying); try c.encode(things, forKey: .things); try c.encode(placeThings, forKey: .placeThings); try c.encode(gmWait, forKey: .gmWait)
        try c.encodeIfPresent(clock, forKey: .clock)
        try c.encode(nameless, forKey: .nameless); try c.encode(checks, forKey: .checks)
        try c.encode(frames, forKey: .frames); try c.encode(placeSeen, forKey: .placeSeen)
        try c.encode(pending, forKey: .pending); try c.encode(feelings, forKey: .feelings); try c.encode(spot, forKey: .spot); try c.encode(ambience, forKey: .ambience)
        try c.encode(wants, forKey: .wants); try c.encode(knows, forKey: .knows); try c.encode(body, forKey: .body); try c.encode(feels, forKey: .feels); try c.encode(progress, forKey: .progress)
        try c.encode(placeClock, forKey: .placeClock); try c.encode(between, forKey: .between); try c.encode(sharedMoments, forKey: .sharedMoments)
        try c.encode(rooms, forKey: .rooms); try c.encodeIfPresent(roomID, forKey: .roomID)
        try c.encodeIfPresent(caseBoard, forKey: .caseBoard)
        try c.encode(activeThreads, forKey: .activeThreads)
        try c.encode(ledger, forKey: .ledger)
        try c.encode(spatialFrame, forKey: .spatialFrame)
        try c.encode(talkSummary, forKey: .talkSummary); try c.encode(talkSummarised, forKey: .talkSummarised)
        try c.encode(opened, forKey: .opened); try c.encode(openedAt, forKey: .openedAt)
        try c.encode(places, forKey: .places); try c.encode(links, forKey: .links)
    }

    /// Copies what the memory pass and housekeeping own (everything but the transcript and the clock).
    mutating func takeMemory(from o: Adventure) {
        bible = o.bible; location = o.location; lore = o.lore; beats = o.beats; events = o.events
        chapters = o.chapters; summarisedTurns = o.summarisedTurns; goalProgress = o.goalProgress; mood = o.mood
        notes = o.notes; notesTurn = o.notesTurn; notesStale = o.notesStale; bibleTurn = o.bibleTurn
        places = o.places; links = o.links
        facts = o.facts; coreFacts = o.coreFacts; fixes = o.fixes; nextMove = o.nextMove; scene = o.scene
        storyTime = o.storyTime; timeline = o.timeline; whereabouts = o.whereabouts; clock = o.clock
        carrying = o.carrying; things = o.things; placeThings = o.placeThings
        playerName = o.playerName; playerPronouns = o.playerPronouns; checks = o.checks
        frames = o.frames; placeSeen = o.placeSeen
        pending = o.pending; feelings = o.feelings; spot = o.spot; ambience = o.ambience
        wants = o.wants; knows = o.knows; body = o.body; feels = o.feels; progress = o.progress; placeClock = o.placeClock; between = o.between; sharedMoments = o.sharedMoments
        rooms = o.rooms; roomID = o.roomID; caseBoard = o.caseBoard; ledger = o.ledger; spatialFrame = o.spatialFrame
        talkSummary = o.talkSummary; talkSummarised = o.talkSummarised; opened = o.opened; openedAt = o.openedAt
    }

    /// The mission map as the Game Master reads it: where you are, where you have been, and what connects.
    var mapText: String {
        guard !places.isEmpty else { return "" }
        let moves = links.suffix(8).map { "\($0.from) <-> \($0.to)" }
        return "Visited: " + places.suffix(10).joined(separator: ", ") + (moves.isEmpty ? "" : ". Routes taken: " + moves.joined(separator: "; "))
    }

    /// Records a place on the map, and the route from the last place.
    mutating func visit(_ place: String, from previous: String) {
        let p = place.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return }
        if !places.contains(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) { places.append(p) }
        let q = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.caseInsensitiveCompare(p) != .orderedSame else { return }
        if !places.contains(where: { $0.caseInsensitiveCompare(q) == .orderedSame }) { places.insert(q, at: 0) }
        let seen = links.contains { ($0.from.caseInsensitiveCompare(q) == .orderedSame && $0.to.caseInsensitiveCompare(p) == .orderedSame)
            || ($0.from.caseInsensitiveCompare(p) == .orderedSame && $0.to.caseInsensitiveCompare(q) == .orderedSame) }
        if !seen { links.append(MapLink(from: q, to: p)); links = Array(links.suffix(24)) }
    }
}

/// Where a named person is right now, what they are doing, and where they are heading (if anywhere).
/// Authoritative world-level state lives in `place`, `posture`, `heading`, and `errand` (managed by `CastMap`).
/// Legacy `here` and `leftAt` are kept deterministically synced by `CastMap` for existing readers and older saves.
struct Whereabout: Codable, Hashable, Identifiable {
    var name: String
    var at: String
    var doing: String = ""
    var heading: String = ""
    /// Whether this person is with the player (close enough to talk), synced from `place`.
    var here: Bool? = nil
    /// For someone who is in another room: synced from `.inRoom(roomName)` when away.
    var leftAt: String? = nil
    /// Whether the player is dealing with this person right now. Always false when not in the player's room.
    var engaged: Bool? = nil
    /// Authoritative world-level location above all Room grids (`.inRoom`, `.inTransit`, or `.offstage`).
    var place: CharacterPlace? = nil
    /// Authoritative sitting/standing posture, mirrored 1:1 with `Thing.on` on their room grid.
    var posture: Posture = .standing
    /// Seat name when `posture == .sitting` (e.g. "helm chair").
    var seatName: String? = nil
    /// Optional offscreen errand lifecycle (en route → working → comms hail / physical return).
    var errand: Errand? = nil
    /// Short provenance note (e.g. "went there from The Bridge at 9:22 PM").
    var lastMovedNote: String = ""
    /// Turns elapsed since `heading` was set without departing; auto-clears after 2 turns.
    var headingTurns: Int = 0
    var id: String { name }

    init(
        name: String,
        at: String,
        doing: String = "",
        heading: String = "",
        here: Bool? = nil,
        leftAt: String? = nil,
        engaged: Bool? = nil,
        place: CharacterPlace? = nil,
        posture: Posture = .standing,
        seatName: String? = nil,
        errand: Errand? = nil,
        lastMovedNote: String = "",
        headingTurns: Int = 0
    ) {
        self.name = name
        self.at = at
        self.doing = doing
        self.heading = heading
        self.here = here
        self.leftAt = leftAt
        self.engaged = engaged
        self.place = place
        self.posture = posture
        self.seatName = seatName
        self.errand = errand
        self.lastMovedNote = lastMovedNote
        self.headingTurns = headingTurns
    }

    enum CodingKeys: String, CodingKey {
        case name, at, doing, heading, here, leftAt, engaged, place, posture, seatName, errand, lastMovedNote, headingTurns
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        at = (try? c.decode(String.self, forKey: .at)) ?? ""
        doing = (try? c.decodeIfPresent(String.self, forKey: .doing)) ?? ""
        heading = (try? c.decodeIfPresent(String.self, forKey: .heading)) ?? ""
        here = try? c.decodeIfPresent(Bool.self, forKey: .here)
        leftAt = try? c.decodeIfPresent(String.self, forKey: .leftAt)
        engaged = try? c.decodeIfPresent(Bool.self, forKey: .engaged)
        place = try? c.decodeIfPresent(CharacterPlace.self, forKey: .place)
        posture = (try? c.decodeIfPresent(Posture.self, forKey: .posture)) ?? .standing
        seatName = try? c.decodeIfPresent(String.self, forKey: .seatName)
        errand = try? c.decodeIfPresent(Errand.self, forKey: .errand)
        lastMovedNote = (try? c.decodeIfPresent(String.self, forKey: .lastMovedNote)) ?? ""
        headingTurns = (try? c.decodeIfPresent(Int.self, forKey: .headingTurns)) ?? 0
    }

    /// One plain line for the Game Master.
    var line: String {
        var s = "\(name): \(Continuity.placed(at))"
        if !doing.isEmpty { s += ", " + doing }
        s += heading.isEmpty ? ". Staying there." : ". Heading to " + heading + " (arrives only when the story shows it)."
        return s
    }
}

/// One turn of the turn guide: the world as it stood after that turn, what the storyteller
/// looked up before writing it, the short questions the rebuild asked after, and what changed.
struct WorldFrame: Codable, Hashable, Identifiable {
    var id = UUID()
    var turn: Int
    var time = ""
    var place = ""
    var placeDesc = ""
    /// "Name: what they are doing", for whoever the player is facing, and for the rest of the room.
    var with: [String] = []
    var room: [String] = []
    /// "Name (at the place)", for people out of view.
    var away: [String] = []
    var have: [String] = []
    var around: [String] = []
    /// "lookup → answer", before the reply.
    var looked: [String] = []
    /// "question → answer", from the rebuild after the reply.
    var asked: [String] = []
    /// Notes added this turn (facts learned, what changed while the player was away).
    var notes: [String] = []
    /// What changed since the turn before, worked out in code.
    var changed: [String] = []
    /// Where the player is in the room, the background, what is still hanging, and how the people
    /// in view feel about the player ("Name: wary"). Optional so older saves still open.
    var spot: String?
    var sound: String?
    var pending: [String]?
    var feelings: [String]?
    /// What each rebuild question changed, in the order of `asked`.
    var steps: [[String]]?
    /// "step → result", for what was worked out after the player spoke and before the reply.
    var pre: [String]?
    /// What the people in view want ("Name: ..."), what they know about the player, how the
    /// player is physically, and what has been reached toward the goal.
    var wants: [String]?
    var knows: [String]?
    var body: String?
    var goal: [String]?
}
