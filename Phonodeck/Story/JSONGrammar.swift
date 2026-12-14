import Foundation

/// GBNF grammars (llama.cpp's grammar format) for the JSON the background calls write. With a
/// GGUF storyteller, llama.cpp only lets the model pick tokens the grammar allows, so the output is
/// always one well-formed object with exactly these keys in this order, and every list is capped:
/// a small model can't echo the instructions back, run a list on forever ("Simon is not ... "
/// hundreds of times) or break the JSON. Strings stay free text, so the code checks in
/// StoryEngine still validate what is inside them. MLX models ignore grammars; their output is
/// checked the same way after the fact.
enum JSONGrammar {
    /// Shared rules: a JSON string (no raw control characters), and at most one space or line
    /// break between items, so whitespace can't loop either.
    private static let common = #"""
    ws ::= [ \n]?
    str ::= "\"" chr* "\""
    chr ::= [^"\\\x7F\x00-\x1F] | "\\" ["\\/nt]
    """#

    /// A list of up to `n` strings.
    private static func list(_ name: String, _ n: Int) -> String {
        n <= 1 ? #"\#(name) ::= "[" ws ( str )? ws "]""# : #"\#(name) ::= "[" ws ( str ( "," ws str ){0,\#(n - 1)} )? ws "]""#
    }

    /// `"key":` with optional space, for the rules below.
    private static func key(_ k: String) -> String { #""\"\#(k)\":" ws"# }

    /// A JSON string of at most `n` characters, so one value can't swallow the whole reply (a
    /// small model otherwise argues with itself inside a string until the room runs out).
    private static func capped(_ name: String, _ n: Int) -> String { #"\#(name) ::= "\"" chr{0,\#(n)} "\"""# }

    /// The Game Master's review of the reply just written (see `Prompts.review`). `cast` is the
    /// named people of this story: "here" (who is in the room with the player) may only hold
    /// those names, so presence is always about real people, spelled the way the code knows them.
    static func review(cast: [String]) -> String {
        let names = safe(cast, max: 40)
        let who = names.isEmpty ? "who ::= s40" : "who ::= " + names.map { "\"\\\"" + $0 + "\\\"\"" }.joined(separator: " | ")
        // How many more names may follow the first.
        let more = names.isEmpty ? 5 : names.count - 1
        let keys = [
            key("scene") + " s240",
            key("left") + " bool",
            key("here") + " here",
            key("people") + " people",
            key("carrying") + " items",
            key("things") + " items",
            key("time") + " s120",
            key("timeline") + " timeline",
            key("new_facts") + " newfacts",
            key("fixes") + " fixes",
            key("unanswered") + " s240",
            key("next") + " s400",
        ]
        return [
            "root ::= \"{\" ws " + keys.joined(separator: " \",\" ws ") + " ws \"}\"",
            more > 0 ? #"here ::= "[" ws ( who ( "," ws who ){0,\#(more)} )? ws "]""# : #"here ::= "[" ws ( who )? ws "]""#,
            who,
            #"people ::= "[" ws ( person ( "," ws person ){0,5} )? ws "]""#,
            "person ::= \"{\" ws " + [key("name") + " s40", key("where") + " s160", key("doing") + " s160", key("heading") + " s120"]
                .joined(separator: " \",\" ws ") + " ws \"}\"",
            #"items ::= "[" ws ( s60 ( "," ws s60 ){0,5} )? ws "]""#,
            #"timeline ::= "[" ws ( s160 ( "," ws s160 )? )? ws "]""#,
            #"newfacts ::= "[" ws ( s160 ( "," ws s160 ){0,2} )? ws "]""#,
            #"fixes ::= "[" ws ( s240 )? ws "]""#,
            #"bool ::= "true" | "false""#,
            capped("s40", 40), capped("s60", 60), capped("s120", 120), capped("s160", 160), capped("s240", 240), capped("s400", 400),
            common,
        ].joined(separator: "\n")
    }

    /// Names and enum tokens that can be spelled safely as GBNF grammar choices.
    /// Must allow `_` (enum values like `leave_room`, `walk_inside`, `cast_event`, `put_down`),
    /// `/` (pronouns like `he/him`), and `&` / `:` (room/place names).
    private static func safe(_ options: [String], max: Int) -> [String] {
        options.filter { n in
            !n.isEmpty && n.count <= max && n.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || " _/-.',&:".unicodeScalars.contains($0) }
        }
    }

    /// One of a fixed set of answers, as a JSON string. Names that can't be spelled safely in a
    /// grammar are left out. Never emits an empty RHS (which would make llama.cpp drop the grammar).
    private static func choice(_ name: String, _ options: [String]) -> String {
        let ok = safe(options, max: 60)
        let rhs = ok.isEmpty ? "\"\\\"\\\"\"" : ok.map { "\"\\\"" + $0 + "\\\"\"" }.joined(separator: " | ")
        return name + " ::= " + rhs
    }

    /// The first half of the read (see `Prompts.lookQuestion`): who the player turns to and where
    /// they go, picked from what exists, and up to three lookups from the fixed list in `Looks`.
    static func look(cast: [String], places: [String], cards: [String], people: [String]) -> String {
        let cardNames = safe(cards, max: 60)
        let personNames = safe(people, max: 40)
        var looks: [String] = Looks.Kind.allCases.filter { !$0.takesTarget }.map { #""\""# + $0.rawValue + #"\"""# }
        if !cardNames.isEmpty { looks.append(#""\"look at " lname "\"""#) }
        if !personNames.isEmpty {
            for k in Looks.Kind.allCases where k.aboutPerson { looks.append("\"\\\"" + k.rawValue + " \" pname \"\\\"\"") }
        }
        looks.append(#""\"remember " topic "\"""#)
        looks.append(#""\"whose is " topic "\"""#)
        return [
            "root ::= \"{\" ws " + [
                key("to") + " who",
                key("also_to") + " who",
                key("going") + " where",
                key("new_place") + " s40",
                key("takes") + " s40",
                key("puts_down") + " s40",
                key("spot") + " s60",
                key("tells") + " s80",
                key("body") + " s40",
                key("feels") + " s40",
                key("goal_step") + " s80",
                key("avoids") + " yn",
                key("gets_up") + " yn",
                key("needs") + " s40",
                key("asks_room") + " yn",
                key("skips_hours") + " hrs",
                key("weather") + " s60",
                key("look") + " looks",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("who", cast + ["nobody"]),
            choice("where", ["staying"] + places + ["somewhere new"]),
            choice("yn", ["no", "yes"]),
            #"hrs ::= "\"" [0-9]{1,2} "\"""#,
            #"looks ::= "[" ws ( lk ( "," ws lk ){0,2} )? ws "]""#,
            "lk ::= " + looks.joined(separator: " | "),
            cardNames.isEmpty ? "" : "lname ::= " + cardNames.map { "\"" + $0 + "\"" }.joined(separator: " | "),
            personNames.isEmpty ? "" : "pname ::= " + personNames.map { "\"" + $0 + "\"" }.joined(separator: " | "),
            #"topic ::= [a-zA-Z0-9 ,'-]{3,40}"#,
            capped("s40", 40),
            capped("s60", 60),
            capped("s80", 80),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The second half of the read (see `Prompts.planQuestion`): the moment, planned from what was
    /// looked up.
    /// When the player asked something, the answer can't be left empty.
    static func plan(asked: Bool) -> String {
        [
            "root ::= \"{\" ws " + [
                key("does") + " s200",
                key("answer") + (asked ? " sans" : " s240"),
                key("beat") + " s240",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            capped("s240", 240),
            capped("s200", 200),
            #"sans ::= "\"" chr{6,240} "\"""#,
            common,
        ].joined(separator: "\n")
    }

    /// One short answer after a reply (see `Prompts.rebuild`): a list of up to `n` strings of at
    /// most `chars` characters, under one key.
    static func strings(_ k: String, max n: Int, chars: Int) -> String {
        [
            "root ::= \"{\" ws " + key(k) + " items ws \"}\"",
            n <= 1 ? #"items ::= "[" ws ( s )? ws "]""# : #"items ::= "[" ws ( s ( "," ws s ){0,\#(n - 1)} )? ws "]""#,
            capped("s", chars),
            common,
        ].joined(separator: "\n")
    }

    /// One short free answer under one key.
    static func text(_ k: String, chars: Int) -> String {
        ["root ::= \"{\" ws " + key(k) + " s ws \"}\"", capped("s", chars), common].joined(separator: "\n")
    }

    /// Up to `n` names picked from a fixed list, under one key ([] for none).
    static func names(_ k: String, from options: [String], max n: Int) -> String {
        let ok = safe(options, max: 60)
        guard !ok.isEmpty else { return strings(k, max: 0, chars: 1).replacingOccurrences(of: "( s )?", with: "") }
        return [
            "root ::= \"{\" ws " + key(k) + " items ws \"}\"",
            n <= 1 ? #"items ::= "[" ws ( nm )? ws "]""# : #"items ::= "[" ws ( nm ( "," ws nm ){0,\#(n - 1)} )? ws "]""#,
            choice("nm", ok),
            common,
        ].joined(separator: "\n")
    }

    /// One choice from a fixed list, under one key, plus a short free name (for a new place).
    static func pickOne(_ k: String, from options: [String], free: String, chars: Int) -> String {
        [
            "root ::= \"{\" ws " + key(k) + " opt \",\" ws " + key(free) + " s ws \"}\"",
            choice("opt", options),
            capped("s", chars),
            common,
        ].joined(separator: "\n")
    }

    /// One choice from a fixed list, under one key.
    static func one(_ k: String, from options: [String]) -> String {
        [
            "root ::= \"{\" ws " + key(k) + " opt ws \"}\"",
            choice("opt", options),
            common,
        ].joined(separator: "\n")
    }

    /// The plan's four short answers in one form: what the player did (as the person sees it),
    /// whether they'd rather avoid the player, whether they must get up, and what they need.
    static func planForm() -> String {
        [
            "root ::= \"{\" ws " + key("did") + " sd \",\" ws " + key("avoids") + " yn \",\" ws " + key("gets_up") + " yn \",\" ws " + key("needs") + " sn \",\" ws " + key("answer_size") + " asz ws \"}\"",
            choice("yn", ["yes", "no"]),
            choice("asz", ["a few words", "a sentence or two", "a short story"]),
            capped("sd", 60), capped("sn", 40),
            common,
        ].joined(separator: "\n")
    }

    /// A yes or no under one key, then a short text under another.
    static func yesNo(_ k: String, then k2: String, chars: Int) -> String {
        [
            "root ::= \"{\" ws " + key(k) + " yn \",\" ws " + key(k2) + " s ws \"}\"",
            choice("yn", ["yes", "no"]),
            capped("s", chars),
            common,
        ].joined(separator: "\n")
    }

    /// A yes or no under one key, then two short texts under their own keys.
    static func yesNo(_ k: String, then k2: String, _ c2: Int, and k3: String, _ c3: Int) -> String {
        [
            "root ::= \"{\" ws " + key(k) + " yn \",\" ws " + key(k2) + " sa \",\" ws " + key(k3) + " sb ws \"}\"",
            choice("yn", ["yes", "no"]),
            capped("sa", c2), capped("sb", c3),
            common,
        ].joined(separator: "\n")
    }

    /// Two short texts, each under its own key.
    static func pair(_ k1: String, _ c1: Int, _ k2: String, _ c2: Int) -> String {
        [
            "root ::= \"{\" ws " + key(k1) + " sa \",\" ws " + key(k2) + " sb ws \"}\"",
            capped("sa", c1), capped("sb", c2),
            common,
        ].joined(separator: "\n")
    }

    /// Three short texts, each under its own key.
    /// Four short free-text fields, in order.
    static func quad(_ k: [(String, Int)]) -> String {
        let root = "root ::= \"{\" ws " + k.enumerated().map { key($0.element.0) + " q\($0.offset)" }.joined(separator: " \",\" ws ") + " ws \"}\""
        let fields: [String] = k.enumerated().map { capped("q\($0.offset)", $0.element.1) }
        return ([root] + fields + [common]).joined(separator: "\n")
    }

    static func triple(_ k1: String, _ c1: Int, _ k2: String, _ c2: Int, _ k3: String, _ c3: Int) -> String {
        [
            "root ::= \"{\" ws " + key(k1) + " sa \",\" ws " + key(k2) + " sb \",\" ws " + key(k3) + " sc ws \"}\"",
            capped("sa", c1), capped("sb", c2), capped("sc", c3),
            common,
        ].joined(separator: "\n")
    }

    /// The room builder, question 1: the shell of a room (its type, size, doors, windows, and what
    /// is happening inside and outside).
    static func roomShell(types: [String]) -> String {
        [
            "root ::= \"{\" ws " + [
                key("where") + " io",
                key("type") + " ty",
                key("width") + " num",
                key("depth") + " num",
                key("doors") + " doors",
                key("windows") + " wins",
                key("inside") + " s120",
                key("outside") + " s120",
                key("soundscape") + " sc",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("io", ["indoors", "in the open air"]),
            choice("ty", types),
            choice("sc", ["rain_indoors", "rain_outdoors", "hearth", "cafe", "ocean", "forest", "night", "city", "none"]),
            #"num ::= [1-9] [0-9]?"#,
            choice("wall", ["north", "south", "east", "west"]),
            #"doors ::= "[" ws door ( "," ws door ){0,2} ws "]""#,
            "door ::= \"{\" ws " + key("wall") + " wall \",\" ws " + key("leads_to") + " s40 \",\" ws " + key("by") + " dby \",\" ws " + key("beyond") + " s120 ws \"}\"",
            choice("dby", ["a door", "stairs"]),
            #"wins ::= "[" ws ( win ( "," ws win )? )? ws "]""#,
            "win ::= \"{\" ws " + key("wall") + " wall \",\" ws " + key("view") + " s60 ws \"}\"",
            capped("s40", 40), capped("s60", 60), capped("s120", 120),
            common,
        ].joined(separator: "\n")
    }

    /// The room builder, question 2: up to eight objects, each with a kind and a zone from the lists.
    static func roomThings(kinds: [String], zones: [String]) -> String {
        [
            "root ::= \"{\" ws " + key("things") + " things ws \"}\"",
            #"things ::= "[" ws ( th ( "," ws th ){0,7} )? ws "]""#,
            "th ::= \"{\" ws " + [key("name") + " s40", key("kind") + " kd", key("made_of") + " s40", key("where") + " zn"]
                .joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("kd", kinds),
            choice("zn", zones),
            capped("s40", 40),
            common,
        ].joined(separator: "\n")
    }

    /// The room builder's entity batch: every thing the story names, each a flat object with
    /// fixed keys, and every value but the name held to its list (sort, kind, how it meets the
    /// wall, length, stools, who wears it).
    static func roomEntities(sorts: [String], kinds: [String], walls: [String], who: [String], max n: Int) -> String {
        [
            "root ::= \"{\" ws " + key("things") + " things ws \"}\"",
            #"things ::= "[" ws ( th ( "," ws th ){0,\#(max(0, n - 1))} )? ws "]""#,
            "th ::= \"{\" ws " + [key("name") + " s40", key("sort") + " so", key("kind") + " kd", key("wall") + " wl",
                                 key("len") + " dg", key("stools") + " dg", key("who") + " wh"].joined(separator: " \",\" ws ") + " ws \"}\"",
            #"dg ::= [0-9]"#,
            choice("so", sorts),
            choice("kd", kinds),
            choice("wl", walls),
            choice("wh", who),
            capped("s40", 40),
            common,
        ].joined(separator: "\n")
    }

    /// One thing, as the model sees it: its kind, what it is made of, its size and the space it needs.
    static func thingInfo(kinds: [String]) -> String {
        [
            "root ::= \"{\" ws " + [key("kind") + " kd", key("made_of") + " s40", key("length") + " num", key("width") + " num", key("space") + " sp"]
                .joined(separator: " \",\" ws ") + " ws \"}\"",
            #"num ::= [1-9]"#,
            choice("sp", ["none", "in front", "behind", "all round"]),
            choice("kd", kinds),
            capped("s40", 40),
            common,
        ].joined(separator: "\n")
    }

    /// The room builder: the things the story needs, without where they go (each is asked after).
    static func roomList(kinds: [String]) -> String {
        [
            "root ::= \"{\" ws " + key("things") + " things ws \"}\"",
            #"things ::= "[" ws ( th ( "," ws th ){0,6} )? ws "]""#,
            "th ::= \"{\" ws " + [key("name") + " s40", key("kind") + " kd", key("made_of") + " s40", key("length") + " num", key("width") + " num", key("space") + " sp"]
                .joined(separator: " \",\" ws ") + " ws \"}\"",
            #"num ::= [1-9]"#,
            choice("sp", ["none", "in front", "behind", "all round"]),
            choice("kd", kinds),
            capped("s40", 40),
            common,
        ].joined(separator: "\n")
    }

    /// The room builder, question 3: where each person is and who or what they face.
    /// One person as the room opens: with the others or apart, sitting or standing, and on what.
    static func personSetup(work: [String]) -> String {
        [
            "root ::= \"{\" ws " + [key("company") + " co", key("posture") + " po", key("seat") + " s30", key("works_behind") + " wk"].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("wk", work),
            choice("co", ["with the others", "apart"]),
            choice("po", ["sitting", "standing"]),
            capped("s30", 30),
            common,
        ].joined(separator: "\n")
    }

    /// What a person needs around them for what they are doing: two picks from a short list.
    static func personNeeds(options: [String]) -> String {
        [
            "root ::= \"{\" ws " + [key("doing") + " s60", key("first") + " nd", key("second") + " nd"].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("nd", options),
            capped("s60", 60),
            common,
        ].joined(separator: "\n")
    }

    /// One person's place and what they face.
    static func personPlace(zones: [String], faces: [String]) -> String {
        [
            "root ::= \"{\" ws " + key("where") + " zn \",\" ws " + key("facing") + " fc ws \"}\"",
            choice("zn", zones),
            choice("fc", faces),
            common,
        ].joined(separator: "\n")
    }

    static func roomPeople(names: [String], zones: [String], faces: [String]) -> String {
        let n = max(1, safe(names, max: 60).count)
        return [
            "root ::= \"{\" ws " + key("people") + " people ws \"}\"",
            #"people ::= "[" ws ( pp ( "," ws pp ){0,\#(n - 1)} )? ws "]""#,
            "pp ::= \"{\" ws " + [key("name") + " nm", key("where") + " zn", key("facing") + " fc"].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("nm", names),
            choice("zn", zones),
            choice("fc", faces),
            common,
        ].joined(separator: "\n")
    }

    /// After a reply: one person in view, as the moment leaves them (what they are doing, their
    /// expression, what they hold, where they are and what they face, the last two from lists).
    static func personNow(zones: [String], faces: [String]) -> String {
        [
            "root ::= \"{\" ws " + [key("doing") + " s80", key("expression") + " s40", key("holding") + " s40",
                                   key("where") + " zn", key("facing") + " fc"].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("zn", ["stays put"] + zones),
            choice("fc", faces),
            capped("s80", 80), capped("s40", 40),
            common,
        ].joined(separator: "\n")
    }

    /// After a reply: everyone in view at once, one flat object each (name from the list; where
    /// and facing from the map's lists; the rest short free text).
    /// The moods someone can be in toward the player: a fixed list, so a mood is never a sentence.
    static let moods = ["warm", "friendly", "fond", "amused", "curious", "neutral", "wary", "worried", "sad", "annoyed"]

    /// `holds`: the real small things in the room and in people's hands; what someone holds is
    /// one of them or "nothing", so no invented thing can land in a hand.
    static func peopleNow(names: [String], zones: [String], faces: [String], holds: [String] = []) -> String {
        let n = max(1, safe(names, max: 60).count)
        return [
            "root ::= \"{\" ws " + key("people") + " people ws \"}\"",
            #"people ::= "[" ws ( pp ( "," ws pp ){0,\#(n - 1)} )? ws "]""#,
            "pp ::= \"{\" ws " + [key("name") + " nm", key("doing") + " s80", key("expression") + " s40", key("holding") + " hl", key("dressed") + " mv", key("wearing") + " s40",
                                 key("moved") + " mv", key("where") + " zn", key("facing") + " fc", key("feels") + " md"].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("nm", names),
            choice("mv", ["no", "yes"]),
            choice("zn", ["stays put"] + zones),
            choice("fc", faces),
            choice("hl", ["same as before", "nothing"] + holds),
            choice("md", moods),
            capped("s80", 80), capped("s40", 40), capped("s30", 30),
            common,
        ].joined(separator: "\n")
    }

    /// The whole of a quiet turn's bookkeeping in one object (see `StoryEngine.rebuild`): how long
    /// it took, what changed hands, what the person faced is doing, anything lasting, and whether
    /// the player's question was answered. Hands are picked from `holders`.
    static func stateDiff(steps: [String], holders: [String]) -> String {
        [
            "root ::= \"{\" ws " + [
                key("passed") + " st",
                key("moved") + " moves",
                key("doing") + " s80",
                key("mood") + " md",
                key("between") + " s100",
                key("facts") + " facts",
                key("answered") + " yn",
                key("warms_up") + " yn",
                key("player_shared") + " s100",
                key("npc_left") + " s40",
                key("npc_to") + " s40",
                key("npc_returning") + " yn",
                key("posture_you") + " post",
                key("posture_npc") + " post",
                key("gave_name") + " s40",
                key("new_thread") + " s80",
                key("closed_thread") + " s80",
                key("deadline") + " s80",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            #"moves ::= "[" ws ( mv ( "," ws mv )? )? ws "]""#,
            "mv ::= \"{\" ws " + [key("item") + " s40", key("from") + " hd", key("to") + " hd"].joined(separator: " \",\" ws ") + " ws \"}\"",
            #"facts ::= "[" ws ( s160 ( "," ws s160 )? )? ws "]""#,
            choice("st", steps),
            choice("hd", holders),
            choice("yn", ["yes", "no"]),
            choice("post", ["stays", "sitting", "standing"]),
            choice("md", moods),
            capped("s30", 30), capped("s40", 40), capped("s80", 80), capped("s100", 100), capped("s160", 160),
            common,
        ].joined(separator: "\n")
    }

    /// Compact 1-call state diff when the player is alone in a room (no NPC fields needed).
    static func soloStateDiff(steps: [String], holders: [String]) -> String {
        [
            "root ::= \"{\" ws " + [
                key("passed") + " st",
                key("moved") + " moves",
                key("posture_you") + " post",
                key("facts") + " facts",
                key("new_thread") + " s80",
                key("closed_thread") + " s80",
                key("deadline") + " s80",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            #"moves ::= "[" ws ( mv ( "," ws mv )? )? ws "]""#,
            "mv ::= \"{\" ws " + [key("item") + " s40", key("from") + " hd", key("to") + " hd"].joined(separator: " \",\" ws ") + " ws \"}\"",
            #"facts ::= "[" ws ( s160 ( "," ws s160 )? )? ws "]""#,
            choice("st", steps),
            choice("hd", holders),
            choice("post", ["stays", "sitting", "standing"]),
            capped("s40", 40), capped("s80", 80), capped("s160", 160),
            common,
        ].joined(separator: "\n")
    }

    /// Two whole numbers under two keys, each one to three digits, as strings.
    static func twoNumbers(_ k1: String, _ k2: String) -> String {
        [
            "root ::= \"{\" ws " + key(k1) + " num \",\" ws " + key(k2) + " num ws \"}\"",
            #"num ::= "\"" [0-9]{1,3} "\"""#,
            common,
        ].joined(separator: "\n")
    }

    /// Up to `n` things, each a name and its sort from the list.
    static func sortedThings(sorts: [String], max n: Int) -> String {
        [
            "root ::= \"{\" ws " + key("things") + " things ws \"}\"",
            #"things ::= "[" ws ( th ( "," ws th ){0,\#(max(0, n - 1))} )? ws "]""#,
            "th ::= \"{\" ws " + key("name") + " s30 \",\" ws " + key("sort") + " so ws \"}\"",
            choice("so", sorts),
            capped("s30", 30),
            common,
        ].joined(separator: "\n")
    }

    /// Up to `n` people, each a name and a role.
    static func namedPeople(max n: Int) -> String {
        [
            "root ::= \"{\" ws " + key("people") + " people ws \"}\"",
            #"people ::= "[" ws ( pp ( "," ws pp ){0,\#(max(0, n - 1))} )? ws "]""#,
            "pp ::= \"{\" ws " + key("name") + " s40 \",\" ws " + key("role") + " s40 ws \"}\"",
            capped("s40", 40),
            common,
        ].joined(separator: "\n")
    }

    /// After a reply: where the player is now in the room, and what they face.
    static func playerNow(zones: [String], faces: [String]) -> String {
        [
            "root ::= \"{\" ws " + key("where") + " zn \",\" ws " + key("facing") + " fc ws \"}\"",
            choice("zn", ["stays put"] + zones),
            choice("fc", faces),
            common,
        ].joined(separator: "\n")
    }

    /// The room builder's push-back: for each refused object ("1", "2", ...), a zone from its own
    /// list of zones that keep the rules.
    static func roomRetry(allowed: [[String]]) -> String {
        var rules: [String] = []
        var keys: [String] = []
        for (i, zs) in allowed.enumerated() {
            keys.append(key(String(i + 1)) + " z\(i + 1)")
            rules.append(choice("z\(i + 1)", zs))
        }
        return (["root ::= \"{\" ws " + keys.joined(separator: " \",\" ws ") + " ws \"}\""] + rules + [common]).joined(separator: "\n")
    }

    /// Multi-character quote speaker attribution with a brief think-first "why" cue before numbered speakers.
    static func quoteSpeakers(names: [String], count: Int) -> String {
        let safeNames = safe(names, max: 50)
        var keys: [String] = [key("why") + " s180"]
        for i in 1...max(1, count) {
            keys.append(key(String(i)) + " sp")
        }
        return [
            "root ::= \"{\" ws " + keys.joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("sp", safeNames.isEmpty ? ["nobody"] : safeNames),
            capped("s180", 180),
            common,
        ].joined(separator: "\n")
    }

    /// The foveated gate: a yes or no for each numbered card item, "1" to `n`, in order.
    static func gate(count n: Int) -> String {
        let keys = (1...max(1, n)).map { key(String($0)) + " yn" }
        return [
            "root ::= \"{\" ws " + keys.joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("yn", ["yes", "no"]),
            common,
        ].joined(separator: "\n")
    }

    /// Building a place the player arrives in (see `Prompts.buildPlace`).
    static let place = [
        "root ::= \"{\" ws " + key("desc") + " s300 \",\" ws " + key("things") + " items ws \"}\"",
        #"items ::= "[" ws ( s60 ( "," ws s60 ){0,4} )? ws "]""#,
        capped("s300", 300), capped("s60", 60),
        common,
    ].joined(separator: "\n")

    /// Coming back to a place after a long time away (see `Prompts.awayQuestion`): who is still
    /// there, picked from the people left there, and up to two ordinary changes.
    static func away(people: [String]) -> String {
        let ok = safe(people, max: 60)
        return [
            "root ::= \"{\" ws " + key("still_here") + " here \",\" ws " + key("changes") + " items ws \"}\"",
            ok.isEmpty ? #"here ::= "[" ws "]""# : #"here ::= "[" ws ( nm ( "," ws nm ){0,5} )? ws "]""#,
            ok.isEmpty ? "" : choice("nm", ok),
            #"items ::= "[" ws ( s ( "," ws s )? )? ws "]""#,
            capped("s", 140),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The memory pass (see `Prompts.memory`).
    static let memory = [
        "root ::= \"{\" ws " + [
            key("events") + " list2",
            key("location") + " str",
            key("lore") + " lore",
            key("beats_done") + " list3",
            key("goal_progress") + " str",
            key("mood") + " mood",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        list("list2", 2),
        list("list3", 3),
        #"lore ::= "[" ws ( entry ( "," ws entry ){0,3} )? ws "]""#,
        "entry ::= \"{\" ws " + [key("name") + " str", key("type") + " kind", key("role") + " str", key("desc") + " str"]
            .joined(separator: " \",\" ws ") + " ws \"}\"",
        #"kind ::= "\"person\"" | "\"place\"" | "\"item\"" | "\"faction\"""#,
        "mood ::= \"{\" ws " + [key("feeling") + " score", key("enjoying") + " str", key("leaving_plot") + " bool"]
            .joined(separator: " \",\" ws ") + " ws \"}\"",
        #"score ::= "10" | [0-9]"#,
        #"bool ::= "true" | "false""#,
        common,
    ].joined(separator: "\n")

    /// Where a finished story stands at its last line, for Continue (see `Prompts.ending`).
    static let ending = [
        "root ::= \"{\" ws " + [
            key("place") + " str",
            key("time") + " str",
            key("with_you") + " str",
            key("people") + " people",
            key("facts") + " list8",
            key("recap") + " str",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        list("list8", 8),
        #"people ::= "[" ws ( person ( "," ws person ){0,5} )? ws "]""#,
        "person ::= \"{\" ws " + [key("name") + " str", key("where") + " str", key("doing") + " str"]
            .joined(separator: " \",\" ws ") + " ws \"}\"",
        common,
    ].joined(separator: "\n")

    /// Unified AI scene-transition decision: stay here, return to a previously visited place,
    /// or move into a brand-new place (with its room type, indoors/outdoors, companions, and closeness).
    static func sceneTransition(types: [String], people: [String]) -> String {
        let who = safe(people, max: 50)
        let typeOpts = safe(types, max: 30) + [""]
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("move") + " mv",
                key("place") + " s50",
                key("type") + " ty",
                key("indoors") + " ind",
                key("with_you") + " wy",
                key("together") + " yn",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("mv", ["stay", "return", "new"]),
            "ty ::= " + typeOpts.map { "\"\\\"" + $0 + "\\\"\"" }.joined(separator: " | "),
            #"ind ::= "\"yes\"" | "\"no\"" | "\"\"""#,
            who.isEmpty ? #"wy ::= "[" ws "]""# : #"wy ::= "[" ws ( nm ( "," ws nm ){0,3} )? ws "]""#,
            who.isEmpty ? "" : choice("nm", who),
            choice("yn", ["yes", "no"]),
            capped("s50", 50),
            capped("s180", 180),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Dedicated tiny companion question (runs ONLY when leaving a room that has NPCs present):
    /// decides cleanly who leaves WITH the player based on any natural phrasing (name, role, pronoun, or group).
    static func leavingCompanions(people: [String]) -> String {
        let who = safe(people, max: 50)
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("with_you") + " wy",
                key("together") + " yn",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            who.isEmpty ? #"wy ::= "[" ws "]""# : #"wy ::= "[" ws ( nm ( "," ws nm ){0,4} )? ws "]""#,
            who.isEmpty ? "" : choice("nm", who),
            choice("yn", ["yes", "no"]),
            capped("s180", 180),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Gated 2nd-pass double-check (runs ONLY when `leavingCompanions` returned non-empty people):
    /// confirms the player explicitly invited/brought those people to the SAME destination,
    /// rather than merely talking to them before leaving alone or sending them elsewhere.
    static func verifyCompanions(people: [String]) -> String {
        let who = safe(people, max: 50)
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("invited") + " yn",
                key("keep") + " kp",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            who.isEmpty ? #"kp ::= "[" ws "]""# : #"kp ::= "[" ws ( nm ( "," ws nm ){0,4} )? ws "]""#,
            who.isEmpty ? "" : choice("nm", who),
            choice("yn", ["yes", "no"]),
            capped("s180", 180),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Gated semantic check (runs ONLY when an away NPC's name + verb appears in narration):
    /// distinguishes genuine spatial intrusion from merely mentioning/remembering/hailing them elsewhere.
    static let awayPresenceCheck = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("physically_here") + " yn",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("yn", ["yes", "no"]),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// New-scene redraw Q1a: concise scene description and interior ambience (separate from furniture so neither truncates the other).
    static let redrawPlaceEssence = [
        "root ::= \"{\" ws " + [
            key("place_desc") + " s220",
            key("inside") + " s120",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        capped("s120", 120),
        capped("s220", 220),
        common,
    ].joined(separator: "\n")

    /// New-scene redraw Q2: staff and background patrons/diners present inside a newly entered scene,
    /// including a brief location clue and posture from the arrival prose.
    static func redrawPeople(max n: Int = 4) -> String {
        let rep = n <= 1 ? "( person )?" : "( person ( \",\" ws person ){0,\(n - 1)} )?"
        return [
            "root ::= \"{\" ws " + key("people") + " people ws \"}\"",
            "people ::= \"[\" ws " + rep + " ws \"]\"",
            "person ::= \"{\" ws " + [
                key("name") + " s40",
                key("role") + " s40",
                key("pronouns") + " pr",
                key("staff") + " yn",
                key("where_hint") + " s40",
                key("sitting") + " yn",
                key("doing") + " s60",
                key("holding") + " s40",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("pr", ["he/him", "she/her", "they/them"]),
            choice("yn", ["yes", "no"]),
            capped("s40", 40),
            capped("s60", 60),
            common,
        ].joined(separator: "\n")
    }

    /// New-scene redraw Q3: doors, entrances, staircases, or onward destinations revealed by the arrival prose.
    static func roomWays(max n: Int = 2) -> String {
        let rep = n <= 1 ? "( way )?" : "( way ( \",\" ws way ){0,\(n - 1)} )?"
        return [
            "root ::= \"{\" ws " + key("ways") + " ways ws \"}\"",
            "ways ::= \"[\" ws " + rep + " ws \"]\"",
            "way ::= \"{\" ws " + [
                key("wall") + " wl",
                key("leads_to") + " s50",
                key("by") + " by",
                key("beyond") + " s80",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("wl", ["north", "south", "east", "west"]),
            choice("by", ["a door", "stairs"]),
            capped("s50", 50),
            capped("s80", 80),
            common,
        ].joined(separator: "\n")
    }

    /// New-scene redraw Q4a: player and arriving companion(s) — position, posture, facing, and activity.
    static func redrawPositions(people: [String], zones: [String], faces: [String]) -> String {
        let z = safe(["stays put"] + zones, max: 60)
        let f = safe(faces.isEmpty ? ["the door"] : faces, max: 50)
        let nm = safe(people, max: 50)
        let peopleRule = nm.isEmpty
            ? #"people ::= "[" ws "]""#
            : #"people ::= "[" ws ( p ( "," ws p ){0,\#(max(0, min(nm.count, 4) - 1))} )? ws "]""#
        return [
            "root ::= \"{\" ws " + [
                key("player_where") + " zn",
                key("player_sitting") + " yn",
                key("player_facing") + " fc",
                key("people") + " people",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            peopleRule,
            nm.isEmpty ? "" : "p ::= \"{\" ws " + [
                key("name") + " nm",
                key("beside_player") + " yn",
                key("where") + " zn",
                key("sitting") + " yn",
                key("facing") + " fc",
                key("doing") + " s60",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            nm.isEmpty ? "" : choice("nm", nm),
            choice("zn", z.isEmpty ? ["stays put"] : z),
            choice("fc", f.isEmpty ? ["the door"] : f),
            choice("yn", ["yes", "no"]),
            capped("s60", 60),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// New-scene redraw Q4b: local staff and patrons — table/area placement, posture, and facing.
    static func redrawLocalPositions(people: [String], zones: [String], faces: [String]) -> String {
        let z = safe(["stays put"] + zones, max: 60)
        let f = safe(faces.isEmpty ? ["the centre"] : faces, max: 50)
        let nm = safe(people, max: 50)
        let peopleRule = nm.isEmpty
            ? #"people ::= "[" ws "]""#
            : #"people ::= "[" ws ( p ( "," ws p ){0,\#(max(0, min(nm.count, 6) - 1))} )? ws "]""#
        return [
            "root ::= \"{\" ws " + key("people") + " people ws \"}\"",
            peopleRule,
            nm.isEmpty ? "" : "p ::= \"{\" ws " + [
                key("name") + " nm",
                key("where") + " zn",
                key("sitting") + " yn",
                key("facing") + " fc",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            nm.isEmpty ? "" : choice("nm", nm),
            choice("zn", z.isEmpty ? ["stays put"] : z),
            choice("fc", f.isEmpty ? ["the centre"] : f),
            choice("yn", ["yes", "no"]),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// New-scene redraw Q4c: fast AI layout sanity check (0 to 2 corrective fixes).
    static func redrawLayoutCheck(people: [String], zones: [String], faces: [String]) -> String {
        let z = safe(zones, max: 60)
        let f = safe(faces.isEmpty ? ["you"] : faces, max: 50)
        let nm = safe(["you"] + people, max: 50)
        return [
            "root ::= \"{\" ws " + key("fixes") + " fixes ws \"}\"",
            #"fixes ::= "[" ws ( fx ( "," ws fx ){0,2} )? ws "]""#,
            "fx ::= \"{\" ws " + [
                key("name") + " nm",
                key("where") + " zn",
                key("sitting") + " yn",
                key("facing") + " fc",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("nm", nm),
            choice("zn", z.isEmpty ? ["the centre"] : z),
            choice("fc", f.isEmpty ? ["you"] : f),
            choice("yn", ["yes", "no"]),
            common,
        ].joined(separator: "\n")
    }

    /// Unified in-room AI movement, seating, posture, and companion-togetherness plan.
    static func roomArrangement(zones: [String], faces: [String]) -> String {
        let z = safe(["stays put"] + zones, max: 60)
        let f = safe(["stays"] + faces, max: 50)
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("moves") + " yn",
                key("where") + " zn",
                key("posture") + " pos",
                key("companion_comes") + " yn",
                key("companion_posture") + " pos",
                key("facing") + " fc",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("yn", ["yes", "no"]),
            choice("zn", z.isEmpty ? ["stays put"] : z),
            choice("pos", ["sitting", "standing", "stays"]),
            choice("fc", f.isEmpty ? ["stays"] : f),
            capped("s180", 180),
            common,
        ].joined(separator: "\n")
    }

    /// Guided Inquiry Mode Step 1: pick up to 3 world-property categories, or [].
    static let inquiryCategories: String = {
        let cats = Inquiry.Category.allCases.map(\.rawValue)
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("needs") + " needs",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            #"needs ::= "[" ws ( cat ( "," ws cat ){0,2} )? ws "]""#,
            choice("cat", cats),
            capped("s180", 180),
            common,
        ].joined(separator: "\n")
    }()

    /// Guided Inquiry Mode Step 2: pick concrete people, objects, and/or a recall search phrase.
    static func inquiryTargets(people: [String], objects: [String]) -> String {
        let p = safe(people, max: 50)
        let o = safe(objects, max: 55)
        let peopleRule = p.isEmpty
            ? #"people ::= "[" ws "]""#
            : #"people ::= "[" ws ( pn ( "," ws pn ){0,2} )? ws "]""#
        let objRule = o.isEmpty
            ? #"objs ::= "[" ws "]""#
            : #"objs ::= "[" ws ( ob ( "," ws ob ){0,2} )? ws "]""#
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("people") + " people",
                key("objects") + " objs",
                key("recall_query") + " s60",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            peopleRule,
            objRule,
            p.isEmpty ? "" : choice("pn", p),
            o.isEmpty ? "" : choice("ob", o),
            capped("s60", 60),
            capped("s180", 180),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Focused individual Question 1: physical movement / posture / room-exit check (think-first).
    static let moveCheck: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("move") + " mv",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("mv", ["stay", "walk_inside", "leave_room"]),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// Focused individual Question 2: who the player is addressing (`to`) and asking about (`about`).
    static func whoCheck(people: [String], allPeople: [String]) -> String {
        let toOpts = safe(["nobody", "both"] + people, max: 50)
        let aboutOpts = safe(["none"] + allPeople, max: 50)
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("to") + " pn",
                key("about") + " anone",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("pn", toOpts.isEmpty ? ["nobody"] : toOpts),
            choice("anone", aboutOpts.isEmpty ? ["none"] : aboutOpts),
            capped("s180", 180),
            common,
        ].joined(separator: "\n")
    }

    /// Focused individual Question 3: inquiry flag and special handler tags.
    static let flagsCheck: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("inquiry") + " yn",
            key("extra") + " ex",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("yn", ["yes", "no"]),
        #"ex ::= "[" ws ( tag ( "," ws tag )? )? ws "]""#,
        choice("tag", ["item", "cast_event", "name", "time_weather"]),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// Combined 5-field Turn Router grammar (`why`, `move`, `to`, `about`, `inquiry`, `extra`) for GGUF / fast mode.
    static func turnRouter(people: [String], allPeople: [String]) -> String {
        let toOpts = safe(["nobody", "both"] + people, max: 50)
        let aboutOpts = safe(["none"] + allPeople, max: 50)
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("move") + " mv",
                key("to") + " pn",
                key("about") + " anone",
                key("inquiry") + " yn",
                key("extra") + " ex",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("mv", ["stay", "in_room", "leave_room"]),
            choice("pn", toOpts.isEmpty ? ["nobody"] : toOpts),
            choice("anone", aboutOpts.isEmpty ? ["none"] : aboutOpts),
            choice("yn", ["yes", "no"]),
            #"ex ::= "[" ws ( tag ( "," ws tag )? )? ws "]""#,
            choice("tag", ["item", "cast_event", "name", "time_weather"]),
            capped("s180", 180),
            common,
        ].joined(separator: "\n")
    }

    /// AI Item Action resolver grammar (`action`, `item`, `recipient`, `remaining`).
    static func itemAction(people: [String]) -> String {
        let recOpts = [""] + safe(people, max: 50)
        return [
            "root ::= \"{\" ws " + [
                key("action") + " act",
                key("item") + " s50",
                key("recipient") + " rec",
                key("remaining") + " s50",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            choice("act", ["none", "take", "put_down", "hand_over", "ask_back", "need_check"]),
            "rec ::= " + recOpts.map { "\"\\\"" + $0 + "\\\"\"" }.joined(separator: " | "),
            capped("s50", 50),
            common,
        ].joined(separator: "\n")
    }

    /// Multi-character cast-event specialist grammar (`why`, `joining_existing`, `leaving`, `newcomers`).
    static func castEvent(here: [String], elsewhere: [String]) -> String {
        let jOpts = safe(elsewhere, max: 50)
        let lOpts = safe(here, max: 50)
        let joinRule = jOpts.isEmpty
            ? #"joining ::= "[" ws "]""#
            : #"joining ::= "[" ws ( jn ( "," ws jn ){0,4} )? ws "]""#
        let leaveRule = lOpts.isEmpty
            ? #"leaving ::= "[" ws "]""#
            : #"leaving ::= "[" ws ( ln ( "," ws ln ){0,4} )? ws "]""#
        return [
            "root ::= \"{\" ws " + [
                key("why") + " s180",
                key("joining_existing") + " joining",
                key("leaving") + " leaving",
                key("newcomers") + " newc",
            ].joined(separator: " \",\" ws ") + " ws \"}\"",
            joinRule,
            leaveRule,
            #"newc ::= "[" ws ( s45 ( "," ws s45 ){0,2} )? ws "]""#,
            jOpts.isEmpty ? "" : choice("jn", jOpts),
            lOpts.isEmpty ? "" : choice("ln", lOpts),
            capped("s45", 45),
            capped("s180", 180),
            common,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Tiny name/intro specialist grammar (`asks_name`, `player_name`).
    static let nameEvent: String = [
        "root ::= \"{\" ws " + [
            key("asks_name") + " na",
            key("player_name") + " s40",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("na", ["none", "partner", "other", "self_intro"]),
        capped("s40", 40),
        common,
    ].joined(separator: "\n")

    /// Tiny time/weather specialist grammar (`skips_hours`, `weather`).
    static let timeWeather: String = [
        "root ::= \"{\" ws " + [
            key("skips_hours") + " num",
            key("weather") + " s50",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        #"num ::= [0-9]{1,2}"#,
        capped("s50", 50),
        common,
    ].joined(separator: "\n")

    /// Rebuild wants + learned + between + warms_up grammar.
    static let wants: String = [
        "root ::= \"{\" ws " + [
            key("wants") + " s110",
            key("learned") + " s100",
            key("between") + " s100",
            key("warms_up") + " yn",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("yn", ["yes", "no"]),
        capped("s100", 100),
        capped("s110", 110),
        common,
    ].joined(separator: "\n")

    /// Think-first yes/no grammar for CaseBoard confrontation / follow-up check.
    static let confrontationCheck: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("asked") + " yn",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("yn", ["yes", "no"]),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// Think-first yes/no grammar for CaseBoard finale execution check.
    static let finaleCheck: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("execute") + " yn",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("yn", ["yes", "no"]),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// Think-first yes/no grammar for CaseBoard collaborative pole engagement check (Stage B).
    static let collaborationCheck: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("engaged") + " yn",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("yn", ["yes", "no"]),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// Think-first yes/no grammar for post-reply verification that the mission actually resolved in the story text.
    static let resolutionCheck: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("resolved") + " yn",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("yn", ["yes", "no"]),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// Think-first yes/no grammar for post-reply check that a newly unlocked discovery was actually shared aloud.
    static let deliveryCheck: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("delivered") + " yn",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("yn", ["yes", "no"]),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// Think-first reality/plausibility check grammar for GGUF models.
    static let plausibility: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s180",
            key("verdict") + " vd",
            key("pushback") + " s140",
            key("fetch_item") + " s50",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("vd", ["plausible", "contradicts"]),
        capped("s50", 50),
        capped("s140", 140),
        capped("s180", 180),
        common,
    ].joined(separator: "\n")

    /// Think-first Smart Single-Box intent analyzer grammar: splits one freeform typed or spoken
    /// turn into physical `did` and spoken `said`, preserves their order, and reports confidence.
    static let turnIntent: String = [
        "root ::= \"{\" ws " + [
            key("why") + " s140",
            key("did") + " s240",
            key("said") + " s320",
            key("order") + " ord",
            key("confidence") + " conf",
        ].joined(separator: " \",\" ws ") + " ws \"}\"",
        choice("ord", ["do_then_say", "say_then_do"]),
        choice("conf", ["high", "medium", "low"]),
        capped("s140", 140),
        capped("s240", 240),
        capped("s320", 320),
        common,
    ].joined(separator: "\n")
}


