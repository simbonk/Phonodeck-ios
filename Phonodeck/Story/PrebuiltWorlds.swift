import Foundation

/// Hand-crafted, ready-to-play rooms and settled casts for the curated experiences.
/// Choosing "Ready-built room & cast" skips the slow architect, portrait, consistency-check,
/// and room-drawing passes (~40 LLM calls) and jumps straight into the opening narration.
enum PrebuiltWorlds {
    static let supportedIDs: Set<UUID> = [
        CuratedExperiences.speakeasy.id,
        CuratedExperiences.leftBankBookshop.id,
        CuratedExperiences.civilWarPark.id,
        CuratedExperiences.victorianLondon.id,
    ]

    static func hasPrebuilt(_ id: UUID) -> Bool {
        supportedIDs.contains(id)
    }

    static func summary(for id: UUID) -> String? {
        switch id {
        case CuratedExperiences.speakeasy.id:
            return "8×6 m speakeasy · the bartender behind the mahogany bar & the regular in the corner booth"
        case CuratedExperiences.leftBankBookshop.id:
            return "7×6 m bookshop · the owner behind the counter & the young poet in the armchair by the stove"
        case CuratedExperiences.civilWarPark.id:
            return "10×8 m town common · the retired shipwright & the town schoolteacher beneath golden elms"
        case CuratedExperiences.victorianLondon.id:
            return "8×6 m curiosities shop · the curio shopkeeper behind the counter & the young mapmaker by the tea table"
        default:
            return nil
        }
    }

    static func adventure(for setup: Experience, player: PlayerDetails) -> Adventure? {
        switch setup.id {
        case CuratedExperiences.speakeasy.id:
            return speakeasy(setup: setup, player: player)
        case CuratedExperiences.leftBankBookshop.id:
            return leftBankBookshop(setup: setup, player: player)
        case CuratedExperiences.civilWarPark.id:
            return civilWarPark(setup: setup, player: player)
        case CuratedExperiences.victorianLondon.id:
            return victorianLondon(setup: setup, player: player)
        default:
            return nil
        }
    }

    // MARK: - Helpers

    private static func obj(
        _ name: String,
        icon: String,
        x: Int,
        y: Int,
        w: Int = 1,
        d: Int = 1,
        facing: Facing = .s,
        on: UUID? = nil,
        blocks: Blocks = .none,
        along: String? = nil,
        makeup: String = "",
        state: String = ""
    ) -> Thing {
        var t = Thing(kind: .object, name: name, icon: icon, x: x, y: y, w: w, d: d, facing: facing, on: on, blocks: blocks)
        t.along = along
        t.makeup = makeup
        t.state = state
        return t
    }

    private static func npcThing(
        _ name: String,
        x: Int,
        y: Int,
        facing: Facing,
        on: UUID? = nil,
        doing: String,
        wearing: String,
        expression: String = "settled",
        feeling: String = "calm",
        holding: [String] = []
    ) -> Thing {
        var t = Thing(kind: .person, name: name, icon: "", x: x, y: y, facing: facing, on: on)
        t.doing = doing
        t.wearing = wearing
        t.expression = expression
        t.feeling = feeling
        t.holding = holding
        return t
    }

    private static func playerThing(
        _ name: String,
        x: Int,
        y: Int,
        facing: Facing,
        on: UUID? = nil,
        doing: String,
        wearing: String
    ) -> Thing {
        var t = Thing(kind: .player, name: name.isEmpty ? "You" : name, icon: "", x: x, y: y, facing: facing, on: on)
        t.doing = doing
        t.wearing = wearing
        return t
    }

    private static func personLore(
        name: String,
        role: String,
        desc: String,
        wants: String,
        privateLife: String,
        ties: String,
        looks: String,
        wears: String,
        voice: String,
        habit: String,
        depths: [String]
    ) -> LoreEntry {
        var c = LoreEntry(name: name, kind: .person, desc: desc, role: role, known: false, wants: wants)
        c.privateLife = privateLife
        c.ties = ties
        c.looks = looks
        c.wears = wears
        c.voice = voice
        c.habit = habit
        c.depths = depths
        return c
    }

    private static func playerGenderFact(_ player: PlayerDetails) -> String? {
        let g = player.gender.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !g.isEmpty else { return nil }
        return "You are \(g)."
    }

    private static func finish(
        setup: Experience,
        player: PlayerDetails,
        location: String,
        placeDesc: String,
        bible: String,
        clock: Int,
        eraDate: String,
        spot: String,
        scene: String,
        things: [String],
        ambience: String,
        body: String,
        feels: String,
        cast: [LoreEntry],
        whereabouts: [Whereabout],
        facts: [String],
        room: Room
    ) -> Adventure {
        var a = Adventure(setup: setup, title: setup.title.isEmpty ? "Untitled" : setup.title, minutes: max(5, setup.minutes))
        a.nameless = true
        a.playerName = player.name
        let interest = player.interest.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.setup.romance.isEmpty, !interest.isEmpty {
            a.setup.romance = "attracted to \(interest)"
        }
        a.bible = bible
        a.location = location
        a.visit(location, from: "")

        let playerDesc = [setup.who, setup.traits].filter { !$0.isEmpty }.joined(separator: ". ")
        a.lore = [
            LoreEntry(name: player.name.isEmpty ? "You" : player.name, kind: .person, desc: playerDesc, isPlayer: true),
            LoreEntry(name: location, kind: .place, desc: placeDesc),
        ] + cast

        for c in cast where !c.wants.isEmpty {
            a.wants[c.name.lowercased()] = c.wants
        }
        a.whereabouts = whereabouts

        a.clock = clock
        a.storyTime = Continuity.storyTime(clock: clock, old: eraDate)
        a.spot = spot
        a.scene = scene
        a.things = things
        a.placeThings[location.lowercased()] = things
        a.ambience[location.lowercased()] = ambience
        a.body = body
        a.feels = feels

        var allFacts = facts
        if let gf = playerGenderFact(player) {
            allFacts.insert(gf, at: min(2, allFacts.count))
        }
        a.facts = allFacts
        a.coreFacts = allFacts

        a.rooms = [room]
        a.roomID = room.id
        return a
    }

    // MARK: - 1. A Speakeasy in the Rain

    private static func speakeasy(setup: Experience, player: PlayerDetails) -> Adventure {
        let location = "The Hidden Speakeasy"

        let bar = obj("long mahogany bar", icon: "bar", x: 2, y: 1, w: 4, d: 1, blocks: .way, along: "wall", makeup: "polished dark mahogany with a brass footrail")
        let stool1 = obj("bar stool", icon: "stool", x: 3, y: 2, makeup: "turned oak with a worn leather seat")
        let stool2 = obj("empty bar stool", icon: "stool", x: 4, y: 2, makeup: "turned oak with a worn leather seat")
        let stool3 = obj("end bar stool", icon: "stool", x: 2, y: 2, makeup: "turned oak with a worn leather seat")
        let taps = obj("brass taps and steaming coffee pot", icon: "small", x: 4, y: 1, on: bar.id, makeup: "brass and enamel", state: "hot")
        let barLamp = obj("warm green glass bar lamp", icon: "small", x: 2, y: 1, on: bar.id, makeup: "brass and green glass", state: "lit")
        let shelf = obj("mirror-backed bottle shelf", icon: "shelf", x: 6, y: 0, w: 2, d: 1, blocks: .way, along: "wall", makeup: "dark oak and spotted mirror")
        let gramStand = obj("small wooden gramophone stand", icon: "table", x: 0, y: 2, makeup: "scratched walnut")
        let gramophone = obj("crackling brass-horn gramophone", icon: "small", x: 0, y: 2, on: gramStand.id, makeup: "oak and brass", state: "playing a soft jazz record")
        let booth = obj("velvet corner booth", icon: "sofa", x: 0, y: 5, w: 2, d: 1, facing: .n, blocks: .way, along: "wall", makeup: "faded burgundy velvet")
        let boothTable = obj("corner booth table", icon: "table", x: 1, y: 4, makeup: "round marble-topped oak", state: "draped with folded silk and a sewing kit")
        let sideTable = obj("small round table", icon: "table", x: 6, y: 3, makeup: "dark wood")
        let sideChair = obj("bentwood chair", icon: "chair", x: 6, y: 4, facing: .n, makeup: "bentwood")
        let floorLamp = obj("warm paper-shaded lamp", icon: "lamp", x: 7, y: 5, makeup: "brass stand with a warm amber shade", state: "lit")

        let walter = personLore(
            name: "Walter Pruitt",
            role: "the bartender",
            desc: "Serious, precise and quietly kind, tending a hidden downtown bar through Prohibition.",
            wants: "keep the bar dry and peaceful while saving every spare nickel",
            privateLife: "He is quietly saving every dollar to open a sunlit neighbourhood bakery in Pasadena once Prohibition ends.",
            ties: "Dolores: They have shared quiet rainy nights here since 1923, and Walter quietly keeps a fresh pot of coffee on for her late studio shifts without charging.",
            looks: "Trim 34-year-old man with neatly parted dark hair, calm grey eyes, and steady hands.",
            wears: "Crisp white shirt with rolled sleeves, black waistcoat, and a spotless linen apron.",
            voice: "Low, steady, measured baritone with a dry, unhurried calm.",
            habit: "Polishes each glass twice and checks the rim against the bar lamp.",
            depths: [
                "Walter Pruitt worries that pouring illegal liquor night after night is turning him into someone harder than he meant to be.",
                "Walter Pruitt once turned down a chance to go into business with his older brother before the war, and still regrets letting pride win.",
                "Walter Pruitt keeps a folded floor plan for a corner bakery in Pasadena inside his ledger, with his late mother's sourdough recipe tucked behind it."
            ]
        )

        let dolores = personLore(
            name: "Dolores Vega",
            role: "the friendly regular",
            desc: "Warm, lively studio seamstress who sits in the corner booth humming along with the jazz record.",
            wants: "finish the evening's costume stitching and catch her big break as lead designer",
            privateLife: "She is sure her big break at the movie studios is close, though rent on her tiny sewing room is two weeks overdue.",
            ties: "Walter: They have shared quiet rainy nights here since 1923, and Walter quietly keeps a fresh pot of coffee on for her late studio shifts without charging.",
            looks: "Bright-eyed 27-year-old woman with dark pinned waves, ink-smudged fingertips, and an easy smile.",
            wears: "Mustard wool cardigan over a dark skirt, with a brass thimble on her right thumb.",
            voice: "Warm, quick, musical alto with a bright laugh and soft California rhythm.",
            habit: "Hums under her breath and bites the end of her thread before knotting a stitch.",
            depths: [
                "Dolores Vega is quietly anxious about covering next month's rent on her sewing room if the studio delays paychecks again.",
                "Dolores Vega gave up a steady dressmaking job in San Diego to chase film work in Los Angeles and hasn't told her family how tight money gets.",
                "Dolores Vega has been secretly sketching a full wardrobe portfolio for a major silent drama, terrified the studio head will laugh if she ever shows it."
            ]
        )

        let pWalter = npcThing(walter.name, x: 3, y: 0, facing: .s, doing: "polishing a glass behind the mahogany bar", wearing: walter.wears, expression: "calm and attentive", feeling: "composed", holding: ["clean towel", "glass"])
        let pDolores = npcThing(dolores.name, x: 0, y: 5, facing: .ne, on: booth.id, doing: "hemming a velvet costume cuff in the corner booth", wearing: dolores.wears, expression: "warm and absorbed", feeling: "cheerful", holding: ["needle", "velvet cuff"])
        let pPlayer = playerThing(player.name, x: 3, y: 2, facing: .n, on: stool1.id, doing: "sitting at the bar, warming up out of the rain", wearing: "rain-soaked travel coat and damp shoes")

        var room = Room(
            name: location,
            type: "bar",
            width: 8,
            depth: 6,
            inside: "A low-ceilinged hidden speakeasy behind a downtown flower shop: warm amber lamplight over polished mahogany, rain drumming on the skylight overhead, and soft jazz crackling from the corner.",
            outside: "A heavy February downpour lashing downtown Los Angeles alleys.",
            sound: "Rain drumming steadily on the skylight and a crackling jazz record on the gramophone.",
            doors: [Opening(wall: .south, at: 3, width: 1, leadsTo: "flower shop back passage")],
            windows: [Opening(wall: .east, at: 1, width: 2, view: "rain-streaked alley bricks")],
            things: [bar, stool1, stool2, stool3, taps, barLamp, shelf, gramStand, gramophone, booth, boothTable, sideTable, sideChair, floorLamp, pWalter, pDolores, pPlayer],
            log: [
                "shell: The Hidden Speakeasy (8 × 6 m)",
                "place: long mahogany bar → north side",
                "place: velvet corner booth & gramophone → south-west corner",
                "enter: Walter Pruitt behind the bar; Dolores Vega in the corner booth; you on a bar stool"
            ],
            built: true,
            soundscape: "rain_indoors"
        )
        room.built = true

        let facts = [
            "Walter Pruitt uses he/him.",
            "Dolores Vega uses she/her.",
            "It is February 1925 in Los Angeles during Prohibition, and a heavy winter rainstorm is falling outside.",
            "You are a traveller new in town, soaked from the storm, with time to kill.",
            "Walter Pruitt is 34 years old.",
            "Walter Pruitt has lived and worked here for 12 years, since 1913.",
            "Walter Pruitt learned baking from his mother in Bakersfield before moving to Los Angeles as a young man.",
            "Walter Pruitt took over tending this back-room bar after the flower shop owner needed someone who kept quiet.",
            "Walter Pruitt is proud that nobody has ever been turned away cold or left alone in a storm on his watch.",
            "Dolores Vega is 27 years old.",
            "Dolores Vega has lived and worked here for 5 years, since 1920.",
            "Dolores Vega grew up sewing beside her aunt in San Diego before taking a train north to Los Angeles.",
            "Dolores Vega remembers mending a leading actress's torn gown five minutes before cameras rolled on a Culver City lot.",
            "Dolores Vega is proud of every stitch she turns out by hand, even when her name never reaches the credits."
        ]

        return finish(
            setup: setup,
            player: player,
            location: location,
            placeDesc: setup.place,
            bible: "Los Angeles, February 1925, during Prohibition. On a stormy night you have ducked through the back of a downtown flower shop into a quiet hidden speakeasy to wait out the rain. You sit on a stool at the long mahogany bar across from the serious, precise bartender, while a friendly regular hums over her sewing in the velvet corner booth beside a crackling gramophone.",
            clock: 21 * 60 + 5,
            eraDate: "Night (about 9:05 PM), February 1925",
            spot: "on a stool at the mahogany bar, facing the bartender",
            scene: "You sit on a stool at the long mahogany bar, coat damp from the storm. The bartender stands across the counter polishing a glass beneath a warm green lamp. In the south-west corner booth near the crackling gramophone, the friendly regular hems a dark velvet cuff.",
            things: ["long mahogany bar with brass taps", "steaming enamel coffee pot", "warm green glass bar lamp", "crackling brass-horn gramophone", "velvet corner booth with sewing kit", "rain-streaked skylight overhead"],
            ambience: "Rain drumming steadily on the skylight, a jazz record crackling softly on the gramophone, and warm amber lamplight over dark mahogany.",
            body: "soaked from the rain, starting to warm up",
            feels: "a little homesick, glad to be out of the storm",
            cast: [walter, dolores],
            whereabouts: [
                Whereabout(name: walter.name, at: "behind the long mahogany bar", doing: "polishing a glass", here: true, engaged: true),
                Whereabout(name: dolores.name, at: "in the velvet corner booth near the gramophone", doing: "sewing a costume cuff", here: true, engaged: false),
            ],
            facts: facts,
            room: room
        )
    }

    // MARK: - 2. Closing Time on the Left Bank

    private static func leftBankBookshop(setup: Experience, player: PlayerDetails) -> Adventure {
        let location = "The Left Bank Bookshop"

        let westShelves = obj("floor-to-ceiling bookshelves (west)", icon: "shelf", x: 0, y: 1, w: 1, d: 3, blocks: .way, along: "wall", makeup: "dark creaking oak packed with English and French editions")
        let eastShelves = obj("floor-to-ceiling bookshelves (east)", icon: "shelf", x: 6, y: 1, w: 1, d: 3, blocks: .way, along: "wall", makeup: "tall pine shelves stuffed with poetry pamphlets")
        let counter = obj("bookshop counter", icon: "counter", x: 2, y: 1, w: 3, d: 1, blocks: .way, along: "wall", makeup: "ink-stained walnut cluttered with wrapped parcels")
        let ledger = obj("lending-library ledger and brass bell", icon: "small", x: 3, y: 1, on: counter.id, makeup: "cloth-bound ledger and small brass counter bell")
        let stove = obj("little black iron stove", icon: "fireplace", x: 5, y: 0, w: 1, d: 1, blocks: .way, makeup: "pot-bellied black cast iron", state: "glowing warmly with coals")
        let armchair = obj("sagging velvet armchair", icon: "chair", x: 5, y: 2, facing: .w, makeup: "threadbare bottle-green velvet")
        let stacks = obj("tall stacks of books on the floor", icon: "crate", x: 1, y: 4, w: 1, d: 1, blocks: .way, makeup: "leaning columns of secondhand novels")
        let lamp = obj("shaded brass reading lamp", icon: "lamp", x: 5, y: 3, makeup: "tarnished brass with a cream parchment shade", state: "lit")

        let margot = personLore(
            name: "Margot Fairley",
            role: "the bookshop owner",
            desc: "Brisk, kind American expatriate who runs a beloved Left Bank English bookshop and lends books on trust.",
            wants: "tidy the shelves past closing and place the right book in a fellow newcomer's hands",
            privateLife: "She keeps an unanswered letter from her mother in Ohio begging her to come home, tucked under the counter beside her uncollected IOU tin.",
            ties: "Théo: She lets Théo sleep on a cot in the back room in exchange for sweeping and pretends not to notice when he slips new poems between her ledger pages.",
            looks: "Composed 35-year-old woman with dark bobbed hair, ink on her cuffs, and quick observant eyes.",
            wears: "Charcoal pleated skirt, soft ivory blouse, and a belted wool cardigan.",
            voice: "Crisp, warm, literate alto with quiet Midwestern clarity and easy French phrases.",
            habit: "Straightens the spine of any crooked book within arm's reach while talking.",
            depths: [
                "Margot Fairley worries every winter whether the shop's narrow margins will survive another coal bill.",
                "Margot Fairley keeps an IOU tin under the counter full of young writers' promises she knows she will never collect on.",
                "Margot Fairley has carried an unopened third letter from her mother in Ohio for a week, torn between duty at home and the only life that ever felt like hers in Paris."
            ]
        )

        let theo = personLore(
            name: "Théo Lambert",
            role: "the young poet",
            desc: "Shabby, funny, opinionated French poet who reads by the iron stove and sleeps in the back room.",
            wants: "trade literary opinions over the rain and finish his secret translation gift for Margot",
            privateLife: "He carries a dog-eared notebook of poems he has never shown anyone, and is secretly translating Margot's favourite novel into French as a gift.",
            ties: "Margot: Margot gave him a roof in the back room when his landlord locked him out; he sweeps the shop religiously and argues fiercely about every novel she recommends.",
            looks: "Lanky 24-year-old man with unruly dark curls, smudged spectacles, and bright restless eyes.",
            wears: "Elbow-patched tweed jacket, loose knit scarf, and ink-stained fingers.",
            voice: "Quick, expressive, lightly French-accented tenor full of dry amusement.",
            habit: "Marks his place in a book with whatever café receipt or torn slip is in his pocket.",
            depths: [
                "Théo Lambert jokes lightly about living on bread and ink, though he secretly fears he will never get a single collection printed.",
                "Théo Lambert fell out with his bourgeois family in Lyon when he refused to study law and moved to Paris with one suitcase.",
                "Théo Lambert has spent six months translating Margot's favourite American novel into French by candlelight in the back room, afraid she'll leave Paris before he finishes."
            ]
        )

        let pMargot = npcThing(margot.name, x: 3, y: 0, facing: .s, doing: "straightening returns behind the bookshop counter", wearing: margot.wears, expression: "warm and curious", feeling: "hospitable", holding: ["clothbound novel"])
        let pTheo = npcThing(theo.name, x: 5, y: 2, facing: .w, on: armchair.id, doing: "reading in the sagging velvet armchair beside the iron stove", wearing: theo.wears, expression: "amused and absorbed", feeling: "cozy", holding: ["open book", "pocket notebook"])
        let pPlayer = playerThing(player.name, x: 3, y: 2, facing: .n, doing: "standing by the counter, shaking rain from your coat", wearing: "rain-speckled trench coat and wool scarf")

        let room = Room(
            name: location,
            type: "shop",
            width: 7,
            depth: 6,
            inside: "A cramped, golden-lit English bookshop near the Seine: floor-to-ceiling shelves, leaning stacks of novels on the boards, a glowing iron stove, a walnut counter with a lending ledger, and a sagging velvet armchair.",
            outside: "A rainy November evening in 1926 Paris, with wet cobblestones and the gas lamps of the quay shining beyond the glass.",
            sound: "Soft rain tapping on the shop window, coals settling inside the iron stove, and the whisper of turning pages.",
            doors: [Opening(wall: .south, at: 3, width: 1, leadsTo: "rain-slicked Left Bank street")],
            windows: [Opening(wall: .south, at: 0, width: 2, view: "rain on the glass and the streetlamps along the Seine")],
            things: [westShelves, eastShelves, counter, ledger, stove, armchair, stacks, lamp, pMargot, pTheo, pPlayer],
            log: [
                "shell: The Left Bank Bookshop (7 × 6 m)",
                "place: floor-to-ceiling bookshelves → east and west walls",
                "place: bookshop counter & iron stove → north side; velvet armchair beside stove",
                "enter: Margot Fairley behind the counter; Théo Lambert in the armchair; you by the counter"
            ],
            built: true,
            soundscape: "hearth"
        )

        let facts = [
            "Margot Fairley uses she/her.",
            "Théo Lambert uses he/him.",
            "It is a rainy November evening in 1926 on the Left Bank in Paris, just before closing time.",
            "You are an American a few weeks into Paris, still finding your feet and your French.",
            "Margot Fairley is 35 years old.",
            "Margot Fairley has lived and worked here for 6 years, since 1920.",
            "Margot Fairley moved to Paris from Ohio after working in a Cleveland bookshop.",
            "Margot Fairley opened her lending library so penniless writers could borrow books they couldn't afford to buy.",
            "Margot Fairley is proud that half the young novelists in the quarter found their first readers at her counter.",
            "Théo Lambert is 24 years old.",
            "Théo Lambert has lived and worked here for 4 years, since 1922.",
            "Théo Lambert came up to Paris from Lyon with one worn valise and a pocketful of poems.",
            "Théo Lambert sleeps on a cot in the back room of the bookshop in exchange for sweeping up each morning.",
            "Théo Lambert is proud of his razor-sharp ear for English cadence, learned almost entirely from Margot's shelves."
        ]

        return finish(
            setup: setup,
            player: player,
            location: location,
            placeDesc: setup.place,
            bible: "November 1926, a rainy evening on the Left Bank in Paris. You have ducked into a cramped English-language bookshop near the Seine right before closing, and the brisk, kind owner lets you linger while she tidies behind the counter and a young poet reads in the sagging armchair beside the iron stove.",
            clock: 19 * 60 + 50,
            eraDate: "Evening (about 7:50 PM), November 1926",
            spot: "standing by the bookshop counter, out of the rain",
            scene: "You stand beside the walnut counter surrounded by ceiling-high shelves and leaning stacks of books. Across the counter, the bookshop owner tidies returned volumes beside her lending ledger. Over by the glowing iron stove, a young poet lounges in a sagging green armchair with an open book.",
            things: ["floor-to-ceiling bookshelves", "walnut counter with lending-library ledger", "glowing black iron stove", "sagging velvet armchair", "tall stacks of secondhand books", "rain-streaked shop window onto the quay"],
            ambience: "Gentle Paris rain tapping against the shop window, quiet crackle from the iron stove, and the warm smell of old paper.",
            body: "lightly rained-on, warming up near the stove",
            feels: "curious, a bit of a dreamer, glad to find friendly English voices",
            cast: [margot, theo],
            whereabouts: [
                Whereabout(name: margot.name, at: "behind the walnut bookshop counter", doing: "tidying returned books", here: true, engaged: true),
                Whereabout(name: theo.name, at: "in the sagging velvet armchair beside the iron stove", doing: "reading with a notebook on his knee", here: true, engaged: false),
            ],
            facts: facts,
            room: room
        )
    }

    // MARK: - 3. Autumn on the Common (American Civil War, Union Soldier in New England)

    private static func civilWarPark(setup: Experience, player: PlayerDetails) -> Adventure {
        let location = "Portsmouth Town Common"

        let northBench = obj("weathered cedar park bench", icon: "sofa", x: 3, y: 2, w: 2, d: 1, facing: .s, makeup: "greyed cedar slats bolted to cast-iron legs")
        let southBench = obj("shaded elm park bench", icon: "sofa", x: 3, y: 4, w: 2, d: 1, facing: .n, makeup: "dark green painted slats warmed by the autumn sun")
        let eastBench = obj("whitewashed wooden bench", icon: "sofa", x: 6, y: 3, w: 1, d: 2, facing: .w, makeup: "peeling white paint facing the brick path")
        let elmTree = obj("tall spreading elm tree", icon: "plant", x: 1, y: 1, w: 1, d: 1, blocks: .way, makeup: "towering New England elm heavy with golden leaves")
        let mapleTree = obj("crimson autumn maple", icon: "plant", x: 8, y: 5, w: 1, d: 1, blocks: .way, makeup: "bright scarlet sugar maple shedding leaves across the grass")
        let fountain = obj("granite town fountain", icon: "pillar", x: 5, y: 1, w: 1, d: 1, blocks: .way, makeup: "carved coastal granite basin", state: "trickling softly in the October sun")
        let bandstand = obj("whitewashed wooden bandstand", icon: "shelf", x: 7, y: 0, w: 2, d: 1, blocks: .way, makeup: "octagonal timber gazebo with turned railings")
        let gardenTable = obj("stone garden table", icon: "table", x: 6, y: 5, w: 1, d: 1, makeup: "moss-edged granite bench table")
        let appleBasket = obj("wicker basket of russet apples", icon: "small", x: 6, y: 5, on: gardenTable.id, makeup: "woven willow basket lined with checked linen", state: "brimming with crisp orchard apples")
        let parkLamp = obj("cast-iron park lamp", icon: "lamp", x: 1, y: 5, w: 1, d: 1, makeup: "blackened wrought-iron gas post")

        let gideon = personLore(
            name: "Gideon Ames",
            role: "the retired shipwright",
            desc: "Weathered, dry-humoured coastal New Englander who built merchant schooners on the Piscataqua for forty years.",
            wants: "trade coastal news with a Union soldier on furlough while quietly watching for the afternoon mail coach",
            privateLife: "His only son Ethan enlisted with a Maine regiment last spring, and Gideon walks to the common every afternoon pretending he is only taking the air while waiting for the three o'clock mail.",
            ties: "Clara: Gideon repaired the shutters on Clara's one-room schoolhouse last winter for nothing, and she brings him cider and apples from her aunt's orchard whenever the mail coach runs late.",
            looks: "Stocky 62-year-old man with wind-tanned cheeks, white mutton-chop whiskers, and sharp sea-grey eyes.",
            wears: "Patched navy wool peacoat, homespun waistcoat, and a salt-stained wool cap.",
            voice: "Gravelly, unhurried New England baritone with clipped coastal vowels and dry warmth.",
            habit: "Folds his newspaper to a neat square and taps the bowl of his unlit briar pipe against his palm.",
            depths: [
                "Gideon Ames misses the ring of caulking mallets down at the shipyard now that half the young carpenters have gone south with the army.",
                "Gideon Ames argued stubbornly with his son Ethan the night before Ethan signed the muster roll, and regrets every stiff word he spoke.",
                "Gideon Ames carries Ethan's last letter from Virginia folded inside his peacoat lining, creased so soft he knows every line by heart."
            ]
        )

        let clara = personLore(
            name: "Clara Prescott",
            role: "the town schoolteacher",
            desc: "Warm, quick-minded young schoolteacher who brings orchard apples and cider to the common after lessons.",
            wants: "share a quiet autumn afternoon with neighbours and hear how life really looks beyond Portsmouth",
            privateLife: "She writes cheerful weekly letters for two farm boys at the front who never learned to pen their own, and is secretly corresponding with a Boston printer about a reading primer for freedmen's schools.",
            ties: "Gideon: Gideon fixed her schoolhouse shutters without taking a cent; she checks in on him on the common most afternoons with cider from her aunt's orchard.",
            looks: "Bright-eyed 28-year-old woman with chestnut hair pinned neatly beneath a bonnet and ink-flecked fingers.",
            wears: "Forest-green wool shawl over a dark calico dress, lace-up boots, and a knitted bonnet.",
            voice: "Clear, warm, articulate soprano with gentle New England cadence and an easy laugh.",
            habit: "Smooths the corner of her letter portfolio while listening and tilts her head when curious.",
            depths: [
                "Clara Prescott feels the smallness of town gossip sometimes, even as she loves the salt air and the children in her classroom.",
                "Clara Prescott spends her Sunday evenings writing letters home and back for young enlistees whose mothers cannot read.",
                "Clara Prescott has drafted thirty pages of an illustrated spelling primer for freedmen's schools in the South and hopes a Boston publisher will print it once peace comes."
            ]
        )

        let pGideon = npcThing(gideon.name, x: 3, y: 2, facing: .s, on: northBench.id, doing: "reading the Boston dispatches on the cedar park bench", wearing: gideon.wears, expression: "weathered and welcoming", feeling: "companionable", holding: ["folded newspaper", "briar pipe"])
        let pClara = npcThing(clara.name, x: 6, y: 3, facing: .w, on: eastBench.id, doing: "resting on the whitewashed bench with a tin pail of cider", wearing: clara.wears, expression: "warm and attentive", feeling: "neighborly", holding: ["tin pail of cider", "letter portfolio"])
        let pPlayer = playerThing(player.name, x: 3, y: 4, facing: .n, on: southBench.id, doing: "sitting on the park bench in your blue Union uniform, taking in the autumn air", wearing: "dark-blue wool Union sack coat with brass buttons, sky-blue trousers, worn leather boots, and a forage cap")

        let room = Room(
            name: location,
            type: "garden",
            width: 10,
            depth: 8,
            inside: "A peaceful, sun-dappled coastal New England town common: weathered cedar benches along a brick walk, towering golden elms and scarlet maples, a trickling granite fountain, and a whitewashed bandstand.",
            outside: "Crisp October sunshine in 1863 Portsmouth, New Hampshire, with salt air and harbour bells drifting up from the Piscataqua River.",
            sound: "Dry elm leaves rustling overhead, the soft trickle of the granite fountain, and distant ship bells from the harbour.",
            doors: [
                Opening(wall: .south, at: 4, width: 1, leadsTo: "Market Street and the town square"),
                Opening(wall: .east, at: 4, width: 1, leadsTo: "the harbour wharves along the Piscataqua")
            ],
            windows: [],
            things: [northBench, southBench, eastBench, elmTree, mapleTree, fountain, bandstand, gardenTable, appleBasket, parkLamp, pGideon, pClara, pPlayer],
            log: [
                "shell: Portsmouth Town Common (garden, 10 × 8 m)",
                "place: cedar park benches, granite fountain & whitewashed bandstand → across the common",
                "place: golden elm, crimson maple & stone table with russet apples → shaded corners",
                "enter: Gideon Ames on the cedar bench; Clara Prescott on the whitewashed bench; you in your blue Union uniform on the elm bench"
            ],
            built: true,
            soundscape: "forest"
        )

        let facts = [
            "Gideon Ames uses he/him.",
            "Clara Prescott uses she/her.",
            "It is a crisp October afternoon in 1863 during the American Civil War, on the town common in Portsmouth, New Hampshire.",
            "You are a Union soldier dressed in a dark-blue wool sack coat with brass buttons, sky-blue trousers, and a forage cap, home on a ten-day furlough along the New England coast.",
            "Gideon Ames is 62 years old.",
            "Gideon Ames has lived and worked here for 42 years, since 1821.",
            "Gideon Ames apprenticed in the Piscataqua shipyards as a boy and built coastal schooners until his knees gave out.",
            "Gideon Ames walks to the town common every afternoon to read the Boston papers and smell the tide coming in.",
            "Gideon Ames is proud that three vessels he framed still carry timber and salt up and down the Atlantic coast.",
            "Clara Prescott is 28 years old.",
            "Clara Prescott has lived and worked here for 7 years, since 1856.",
            "Clara Prescott trained at the normal school in Salem before taking charge of Portsmouth's brick schoolhouse.",
            "Clara Prescott helps her aunt press sweet cider every October and brings baskets of russet apples into town.",
            "Clara Prescott is proud that every child who leaves her bench can read a newspaper aloud without stumbling."
        ]

        return finish(
            setup: setup,
            player: player,
            location: location,
            placeDesc: setup.place,
            bible: "October 1863, during the American Civil War, in Portsmouth, New Hampshire. Dressed in your dark-blue Union soldier's wool uniform on a brief furlough from the front, you are sitting on a sun-warmed wooden bench beneath the golden elms of the town common, sharing a quiet autumn afternoon with a dry-humoured retired shipwright and the local schoolteacher.",
            clock: 15 * 60 + 40,
            eraDate: "Afternoon (about 3:40 PM), October 1863",
            spot: "sitting on the shaded elm park bench, facing the retired shipwright",
            scene: "You sit on a painted wooden bench beneath the golden elms of Portsmouth Town Common, brass buttons catching the slanted October sun. Across the brick path, the retired shipwright sits on a weathered cedar bench with a folded Boston newspaper, while the town schoolteacher rests on a whitewashed bench to your right beside a granite fountain and a basket of russet apples.",
            things: ["weathered cedar park benches", "towering golden elm tree", "trickling granite town fountain", "whitewashed wooden bandstand", "wicker basket of russet apples", "crimson autumn maple"],
            ambience: "Crisp October breeze rattling dry elm leaves, the quiet trickle of the granite fountain, and faint harbour bells on the salt air.",
            body: "rested in your wool Union uniform, enjoying the cool autumn sun",
            feels: "steady, reflective, grateful for quiet company and home soil",
            cast: [gideon, clara],
            whereabouts: [
                Whereabout(name: gideon.name, at: "on the weathered cedar park bench across the walk", doing: "reading the folded Boston newspaper", here: true, engaged: true),
                Whereabout(name: clara.name, at: "on the whitewashed bench beside the stone table", doing: "resting with a tin pail of cider and her letter portfolio", here: true, engaged: false),
            ],
            facts: facts,
            room: room
        )
    }

    // MARK: - 4. Curiosities in Bloomsbury (Victorian London, 1887)

    private static func victorianLondon(setup: Experience, player: PlayerDetails) -> Adventure {
        let location = "Pendleton's Curiosities"

        let westCabinet = obj("glass-fronted cabinet of oddities", icon: "shelf", x: 0, y: 1, w: 1, d: 3, blocks: .way, along: "wall", makeup: "dark walnut cabinet holding ammonite fossils, pressed ferns, and brass astrolabes")
        let eastMaps = obj("rolled map rack and brass globes", icon: "shelf", x: 7, y: 1, w: 1, d: 3, blocks: .way, along: "wall", makeup: "tall oak stand crammed with Admiralty sea charts and dusty celestial globes")
        let counter = obj("mahogany curio counter", icon: "counter", x: 2, y: 1, w: 3, d: 1, blocks: .way, along: "wall", makeup: "glass-topped mahogany stuffed with pocket compasses, wax seals, and brass lenses")
        let orrery = obj("brass planetary orrery", icon: "small", x: 3, y: 1, on: counter.id, makeup: "geared brass spheres on an ebony base", state: "ticking faintly")
        let fireplace = obj("coal fireplace with iron grate", icon: "fireplace", x: 6, y: 0, w: 1, d: 1, blocks: .way, makeup: "blackened marble mantel and cast-iron grate", state: "glowing warmly with sea-coal")
        let gasolier = obj("brass wall gasolier", icon: "lamp", x: 1, y: 0, w: 1, d: 1, makeup: "frosted glass globe on a scrolled brass bracket", state: "hissing softly with warm gaslight")
        let crate = obj("wax-stamped cedar shipping crate", icon: "crate", x: 1, y: 4, w: 1, d: 1, blocks: .way, makeup: "unopened cedar crate stencilled 'ALEXANDRIA — FRAGILE'")
        let teaTable = obj("rosewood tea table", icon: "table", x: 5, y: 3, w: 1, d: 1, makeup: "octagonal Victorian rosewood side table")
        let teaTray = obj("silver tea tray and Darjeeling pot", icon: "small", x: 5, y: 3, on: teaTable.id, makeup: "tarnished silver tray with bone-china cups", state: "steaming")
        let armchair = obj("oxblood leather armchair", icon: "chair", x: 6, y: 3, facing: .w, makeup: "deep button-tufted oxblood leather")
        let shopStool = obj("turned wooden shop stool", icon: "stool", x: 2, y: 2, makeup: "dark oak stool tucked beside the counter")

        let beatrice = personLore(
            name: "Beatrice Pendleton",
            role: "the curio shopkeeper",
            desc: "Sharp-eyed, witty, wonderfully eccentric Victorian proprietress who trades in antique instruments, sea charts, and travellers' oddities near the British Museum.",
            wants: "pour a proper cup of tea out of the fog and share the story behind her newly arrived crate from Alexandria",
            privateLife: "She quietly outbid a pompous museum trustee for the unopened Alexandria crate of astronomical notebooks, hoping to prove they belonged to a forgotten 1790s woman astronomer.",
            ties: "Arthur: Beatrice lets Arthur inspect every foreign crate before the museum buyers see it, in exchange for his neat calligraphic display cards and help hauling heavy trunks.",
            looks: "Crisp 46-year-old woman with silver-streaked dark hair coiled in a tight chignon, bright mischievous eyes, and brisk hands.",
            wears: "Deep plum wool gown with a jet brooch, crisp lace cuffs, and a brass jeweller's loupe on a black silk ribbon.",
            voice: "Crisp, theatrical, warm London contralto full of dry wit and infectious curiosity.",
            habit: "Lifts her brass loupe to inspect any curious mark or coin before setting it down with a decisive tap.",
            depths: [
                "Beatrice Pendleton is tired of wealthy collectors treating remarkable instruments as mantelpiece ornaments without ever asking who made them.",
                "Beatrice Pendleton inherited this narrow Bloomsbury shop from her bachelor uncle twelve years ago and shocked the street by doubling its trade.",
                "Beatrice Pendleton staked nearly a year's profit on the wax-stamped crate by the door because its manifest hints at the lost star ledgers of an uncredited female astronomer in Alexandria."
            ]
        )

        let arthur = personLore(
            name: "Arthur Finch",
            role: "the young mapmaker",
            desc: "Earnest, endlessly curious junior draughtsman from the Royal Geographical Society who sketches geared instruments by the coal fire.",
            wants: "examine the newly arrived instruments over tea and find a tiny geared escapement for his own invention",
            privateLife: "He is secretly building a miniature clockwork star-chart for the Royal Geographical Society's winter exhibition and comes in every Tuesday hoping to afford a rare brass escapement.",
            ties: "Beatrice: Beatrice trusts Arthur with her finest charts and feeds him Darjeeling tea whenever he letters her display labels after hours at the Society.",
            looks: "Lanky 26-year-old man with sandy tousled hair, round brass spectacles slightly askew, and ink-stained fingertips.",
            wears: "Brown tweed Norfolk jacket, knitted waistcoat, and a rolled brass drafting tube tucked beside his chair.",
            voice: "Eager, warm, slightly breathless educated English tenor brimming with delight over small mechanisms.",
            habit: "Pushes his spectacles up with the back of his wrist whenever an idea catches him.",
            depths: [
                "Arthur Finch feels overlooked at the Society, where senior fellows sign their names to maps he spent three months engraving.",
                "Arthur Finch learned clockwork gears from his watchmaker grandfather in Bath before winning a clerkship in London.",
                "Arthur Finch has spent every spare evening building a pocket clockwork star-chart that predicts eclipses, hoping it will earn him a real expedition berth."
            ]
        )

        let pBeatrice = npcThing(beatrice.name, x: 3, y: 0, facing: .s, doing: "examining a brass compass beneath the gaslight behind the curio counter", wearing: beatrice.wears, expression: "amused and inquisitive", feeling: "delighted", holding: ["brass pocket compass", "jeweller's loupe"])
        let pArthur = npcThing(arthur.name, x: 6, y: 3, facing: .w, on: armchair.id, doing: "sketching gears in the leather armchair beside the steaming tea table", wearing: arthur.wears, expression: "absorbed and eager", feeling: "curious", holding: ["sketchbook", "brass sextant"])
        let pPlayer = playerThing(player.name, x: 3, y: 2, facing: .n, doing: "standing before the mahogany curio counter, shaking the yellow fog off your coat", wearing: "heavy wool overcoat, damp from the London fog")

        let room = Room(
            name: location,
            type: "shop",
            width: 8,
            depth: 6,
            inside: "A narrow, gaslit Victorian curiosities shop near the British Museum: glass cabinets of fossils and brass astrolabes, a mahogany counter with a softly ticking planetary orrery, rolled sea charts, a glowing coal grate, steaming Darjeeling tea, and an unopened crate from Alexandria.",
            outside: "A swirling yellow November pea-soup fog over 1887 Bloomsbury, with gaslamps haloed in mist and hansom cabs clopping down Great Russell Street.",
            sound: "Soft hiss of the brass gasolier, faint rhythmic ticking of brass clocks and the orrery, coal settling in the grate, and distant hooves through the London fog.",
            doors: [Opening(wall: .south, at: 3, width: 1, leadsTo: "foggy Great Russell Street")],
            windows: [Opening(wall: .south, at: 0, width: 2, view: "swirling yellow Bloomsbury fog, gaslamps, and passing hansom cabs")],
            things: [westCabinet, eastMaps, counter, orrery, fireplace, gasolier, crate, teaTable, teaTray, armchair, shopStool, pBeatrice, pArthur, pPlayer],
            log: [
                "shell: Pendleton's Curiosities (8 × 6 m)",
                "place: glass oddities cabinet & rolled map rack → east and west walls",
                "place: mahogany curio counter, brass orrery & coal grate → north side; tea table & leather armchair to the east",
                "enter: Beatrice Pendleton behind the counter; Arthur Finch in the leather armchair; you by the counter"
            ],
            built: true,
            soundscape: "hearth"
        )

        let facts = [
            "Beatrice Pendleton uses she/her.",
            "Arthur Finch uses he/him.",
            "It is a fog-wrapped November afternoon in 1887 in Bloomsbury, London, just off Great Russell Street near the British Museum.",
            "You have stepped inside out of the yellow London fog, curious about the shop's oddities, maps, and brass instruments.",
            "Beatrice Pendleton is 46 years old.",
            "Beatrice Pendleton has lived and worked here for 12 years, since 1875.",
            "Beatrice Pendleton inherited the Bloomsbury curiosities shop from her late uncle and turned it into a favourite haunt of scholars and travellers.",
            "Beatrice Pendleton keeps a pot of Darjeeling tea warming by the coal grate every foggy afternoon.",
            "Beatrice Pendleton is proud that she can tell a genuine eighteenth-century brass astrolabe from a forgery in three seconds flat.",
            "Arthur Finch is 26 years old.",
            "Arthur Finch has lived and worked in London for 4 years, since 1883.",
            "Arthur Finch grew up watching his watchmaker grandfather repair pocket chronometers in Bath.",
            "Arthur Finch works as a junior draughtsman at the Royal Geographical Society and stops by Pendleton's every week to sketch rare instruments.",
            "Arthur Finch is proud of his steady engraving hand and his knack for coaxing rusted clockwork back to life."
        ]

        return finish(
            setup: setup,
            player: player,
            location: location,
            placeDesc: setup.place,
            bible: "November 1887, a fog-wrapped late afternoon in Bloomsbury, London, a few doors from the British Museum. You have stepped off gaslit Great Russell Street into Pendleton's Curiosities, a warm, crowded parlour of ticking brass orreries, fossils, Admiralty charts, and an unopened crate from Alexandria, where the sharp-witted proprietress tends the counter and a young Royal Geographical Society mapmaker sketches over Darjeeling tea by the coal fire.",
            clock: 16 * 60 + 35,
            eraDate: "Late afternoon (about 4:35 PM), November 1887",
            spot: "standing before the mahogany curio counter, out of the London fog",
            scene: "You stand before the glass-topped mahogany counter as brass gaslight hisses warmly overhead and a miniature planetary orrery ticks softly beside your elbow. Behind the counter, the sharp-eyed curio shopkeeper examines a brass compass through her loupe. Over by the glowing coal grate and rosewood tea table, a young mapmaker sits in an oxblood armchair sketching a brass sextant, while a wax-stamped crate from Alexandria rests unopened near the door.",
            things: ["glass-fronted cabinet of fossils and astrolabes", "mahogany counter with ticking brass orrery", "unopened cedar shipping crate from Alexandria", "rolled Admiralty map rack and brass globes", "silver tea tray with steaming Darjeeling", "glowing sea-coal fireplace"],
            ambience: "Soft hiss of Victorian gaslight, delicate ticking of brass instruments, sea-coal popping in the iron grate, and muffled hansom hooves out in the yellow fog.",
            body: "chilled from the London fog, warming up beside the gaslight and coal fire",
            feels: "curious, delighted, drawn to every strange object on the shelves",
            cast: [beatrice, arthur],
            whereabouts: [
                Whereabout(name: beatrice.name, at: "behind the mahogany curio counter", doing: "examining a brass compass through her loupe", here: true, engaged: true),
                Whereabout(name: arthur.name, at: "in the oxblood leather armchair beside the tea table", doing: "sketching a brass sextant over Darjeeling tea", here: true, engaged: false),
            ],
            facts: facts,
            room: room
        )
    }
}
