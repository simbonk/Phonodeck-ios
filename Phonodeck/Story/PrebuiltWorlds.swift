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
        CuratedExperiences.quietOrbit.id,
        CuratedExperiences.apothecaryCure.id,
    ]

    static let guidedMissionIDs: Set<UUID> = [
        CuratedExperiences.quietOrbit.id,
        CuratedExperiences.apothecaryCure.id,
    ]

    static func hasPrebuilt(_ id: UUID) -> Bool {
        supportedIDs.contains(id)
    }

    static func hasGuidedMission(_ id: UUID) -> Bool {
        guidedMissionIDs.contains(id)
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
        case CuratedExperiences.quietOrbit.id:
            return "3 connected ship decks (Bridge · Engineering · Sensor Bay) · 4 crew officers · guided rescue mission"
        case CuratedExperiences.apothecaryCure.id:
            return "3 connected village shops (Bakery · Greenhouse · Clockmaker) · 3 villagers · cozy guided cure quest"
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
        case CuratedExperiences.quietOrbit.id:
            return quietOrbit(setup: setup, player: player)
        case CuratedExperiences.apothecaryCure.id:
            return apothecaryCure(setup: setup, player: player)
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
        room: Room,
        nameless: Bool = true,
        extraRooms: [Room] = [],
        extraPlaces: [(name: String, desc: String, things: [String], ambience: String)] = [],
        caseBoard: CaseBoard? = nil
    ) -> Adventure {
        var a = Adventure(setup: setup, title: setup.title.isEmpty ? "Untitled" : setup.title, minutes: max(5, setup.minutes))
        a.nameless = nameless
        a.playerName = player.name
        let interest = player.interest.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.setup.romance.isEmpty, !interest.isEmpty {
            a.setup.romance = "attracted to \(interest)"
        }
        a.bible = bible
        a.location = location
        a.visit(location, from: "")

        let playerDesc = [setup.who, setup.traits].filter { !$0.isEmpty }.joined(separator: ". ")
        var loreList: [LoreEntry] = [
            LoreEntry(name: player.name.isEmpty ? "You" : player.name, kind: .person, desc: playerDesc, isPlayer: true),
            LoreEntry(name: location, kind: .place, desc: placeDesc),
        ]
        for ep in extraPlaces {
            loreList.append(LoreEntry(name: ep.name, kind: .place, desc: ep.desc))
            a.placeThings[ep.name.lowercased()] = ep.things
            a.ambience[ep.name.lowercased()] = ep.ambience
        }
        a.lore = loreList + cast.map { c in
            var copy = c
            if !nameless { copy.known = true }
            return copy
        }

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

        a.rooms = [room] + extraRooms
        a.roomID = room.id
        a.caseBoard = caseBoard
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

    // MARK: - 5. The Quiet Orbit (3-Deck Starship Command Guided Adventure)

    private static func quietOrbit(setup: Experience, player: PlayerDetails) -> Adventure {
        let bridgeName = "The Bridge"
        let engName = "Engineering Deck"
        let sensorName = "Sensor Bay"

        // Room 1: The Bridge (8×6 m)
        let viewscreen = obj("wide orbital viewscreen", icon: "shelf", x: 2, y: 0, w: 4, d: 1, blocks: .way, along: "wall", makeup: "curved matte display showing storm-swirled blue ocean moon Caldera IV")
        let helmConsole = obj("helm control console", icon: "desk", x: 3, y: 2, w: 2, d: 1, blocks: .way, makeup: "brushed titanium and glowing amber flight gauges")
        let helmChair = obj("helm chair", icon: "chair", x: 4, y: 3, facing: .n, makeup: "contoured charcoal mesh")
        let captChair = obj("captain's command chair", icon: "chair", x: 3, y: 4, facing: .n, makeup: "slate leather with recessed comm keys")
        let tacConsole = obj("tactical and comms station", icon: "desk", x: 6, y: 2, w: 1, d: 2, blocks: .way, makeup: "dark alloy with a quiet amber telemetry strip")
        let datapad = obj("mission status datapad", icon: "small", x: 6, y: 2, on: tacConsole.id, makeup: "slate glass tablet", state: "displaying the glider's decaying trajectory")

        // Room 2: Engineering Deck (8×6 m)
        let core = obj("pulsing fusion drive core", icon: "shelf", x: 3, y: 0, w: 2, d: 2, blocks: .way, along: "wall", makeup: "tall cobalt-lit containment column humming smoothly")
        let deflectorBench = obj("auxiliary deflector console", icon: "desk", x: 5, y: 3, w: 2, d: 1, blocks: .way, makeup: "scratched steel bench lined with power bus relays")
        let toolRack = obj("magnetic tool locker", icon: "shelf", x: 0, y: 1, w: 1, d: 2, blocks: .way, along: "wall", makeup: "brushed aluminum rack of torque drivers and diagnostic probes")
        let engStool = obj("workshop stool", icon: "stool", x: 5, y: 4, makeup: "bolted steel stool")

        // Room 3: Sensor Bay (7×6 m)
        let sensorTable = obj("holographic orbital table", icon: "table", x: 2, y: 2, w: 2, d: 2, blocks: .way, makeup: "dark glass holo-table projecting the glider and Caldera IV's cloud bands")
        let bioDesk = obj("bio-telemetry console", icon: "desk", x: 0, y: 1, w: 1, d: 2, blocks: .way, along: "wall", makeup: "quiet matte-black science station with soft teal readouts")
        let radioUnit = obj("shortwave receiver array", icon: "small", x: 0, y: 2, on: bioDesk.id, makeup: "compact copper-shielded comms unit", state: "picking up a faint crackling distress carrier")
        let scienceChair = obj("swivel science chair", icon: "chair", x: 1, y: 2, facing: .w, makeup: "padded navy chair")

        let tala = personLore(
            name: "Commander Tala Reyes",
            role: "your First Officer",
            desc: "Calm, disciplined First Officer who balances compassion with strict respect for the non-interference charter.",
            wants: "protect the non-interference charter while giving you clear, honest options",
            privateLife: "She once saw an earlier survey crew expose themselves to a young world and still carries the weight of how badly it disrupted them.",
            ties: "Oren: trusts his hands at the helm completely; Nadia: respects her engineering brilliance even when Nadia grumbles about regulations; Emil: values his empathy on tough calls.",
            looks: "Poised 38-year-old woman with dark hair pinned back neatly, warm brown eyes, and an upright stance.",
            wears: "Deep navy Meridian command tunic with silver shoulder pips and a slate utility belt.",
            voice: "Clear, measured mezzo with quiet authority and dry warmth.",
            habit: "Clasps her hands behind her back while studying the orbital display.",
            depths: [
                "Commander Tala Reyes secretly hopes you find a clever way to save the pilot without breaking cover, rather than watching helplessly.",
                "Commander Tala Reyes keeps a commendation letter from her first captain folded inside her tunic, reminding her that rules exist to protect people, not replace conscience."
            ]
        )

        let oren = personLore(
            name: "Helmsman Oren Pike",
            role: "your Helmsman",
            desc: "Warm, sharp-eyed pilot at the helm console who monitors the storm bands below with steady hands.",
            wants: "hold a razor-steady silent orbit and execute whatever rescue maneuver you order",
            privateLife: "He grew up flying sailplanes over coastal cliffs back home, so watching a wooden-winged glider fight a storm hits close to home.",
            ties: "Tala: looks to her steadiness on tough shifts; Nadia: trades jokes over engine trim tolerances.",
            looks: "Lanky 26-year-old man with sandy hair, alert blue eyes, and quick fingers hovering over the flight controls.",
            wears: "Slate-blue flight jumpsuit with copper Meridian helm insignia.",
            voice: "Warm, eager, crisp tenor with gentle nervousness.",
            habit: "Taps two fingers lightly against the edge of the flight console whenever altitude drops.",
            depths: [
                "Helmsman Oren Pike used to race coastal gliders as a teenager and can tell just from the telemetry that the pilot down there has extraordinary skill."
            ]
        )

        let nadia = personLore(
            name: "Chief Engineer Nadia Koval",
            role: "your Chief Engineer",
            desc: "Blunt, practical Chief Engineer who knows every relay on the Meridian by ear and hates watching good people fall when physics offers a workaround.",
            wants: "rig a masked rescue beam that won't light up the planet's sky",
            privateLife: "She built her first deflector coil in an orbital shipyard at nineteen and still prefers grease under her fingernails to bridge politics.",
            ties: "Tala: teases her for quoting the charter, but secretly admires her nerve; Emil: loves borrowing his sensor feeds to fine-tune her deflector harmonics.",
            looks: "Sturdy 42-year-old woman with steel-streaked braided hair, sharp hazel eyes, and smudges of graphite on her knuckles.",
            wears: "Charcoal engineering coveralls with rolled sleeves and an amber diagnostic band on her wrist.",
            voice: "Direct, gravelly alto with dry wit and zero wasted words.",
            habit: "Turns a magnetic torque driver slowly in her palm while thinking through a problem.",
            depths: [
                "Chief Engineer Nadia Koval has already pre-charged the auxiliary deflector capacitors just in case you give the green light."
            ]
        )

        let emil = personLore(
            name: "Dr. Emil Sato",
            role: "your Science Officer",
            desc: "Quietly empathetic science officer in the Sensor Bay who reads faint radio signals and bio-scans like human stories.",
            wants: "make sure the captain knows who is really aboard that glider before making a call",
            privateLife: "He trained as a planetary anthropologist before joining deep-space survey flights, drawn to understanding worlds without disturbing them.",
            ties: "Nadia: shares quiet coffee breaks comparing weather patterns; Tala: often plays the heart to her protocol.",
            looks: "Gentle 33-year-old man with round wire-rimmed glasses, tidy dark hair, and attentive eyes.",
            wears: "Teal-trimmed Meridian science coat over a dark turtleneck.",
            voice: "Soft, thoughtful baritone with genuine warmth and careful precision.",
            habit: "Adjusts his glasses when leaning closer to a sensor readout.",
            depths: [
                "Dr. Emil Sato has been listening to the pilot's muffled voice humming to calm the child aboard and can barely bear the thought of leaving them to the storm."
            ]
        )

        let pTala = npcThing(tala.name, x: 5, y: 3, facing: .w, doing: "monitoring the orbital decay telemetry beside your chair", wearing: tala.wears, expression: "calm and focused", feeling: "steady", holding: ["mission datapad"])
        let pOren = npcThing(oren.name, x: 4, y: 3, facing: .n, on: helmChair.id, doing: "holding silent orbit at the helm console", wearing: oren.wears, expression: "alert and earnest", feeling: "focused", holding: [])
        let pMe = playerThing(player.name, x: 3, y: 4, facing: .n, on: captChair.id, doing: "seated in the captain's chair", wearing: "deep navy Meridian captain's tunic")

        let bridgeRoom = Room(
            name: bridgeName, type: "study", width: 8, depth: 6,
            inside: "The calm, dimly lit bridge of survey ship Meridian: a wide forward viewscreen glowing with storm-swirled blue clouds over Caldera IV, soft amber console strips, and the steady sub-bass hum of orbital thrusters.",
            outside: "Silent black starlight and the luminous turquoise curvature of uncontacted ocean world Caldera IV.",
            sound: "Low, comforting bridge hum and soft intermittent telemetry chimes.",
            doors: [
                Opening(wall: .north, at: 7, width: 1, leadsTo: engName),
                Opening(wall: .west, at: 3, width: 1, leadsTo: sensorName),
            ],
            windows: [],
            things: [viewscreen, helmConsole, helmChair, captChair, tacConsole, datapad, pTala, pOren, pMe],
            log: ["shell: The Bridge (8 × 6 m)", "enter: Commander Tala Reyes beside command chair; Helmsman Oren Pike at helm; you in the captain's chair"],
            built: true,
            soundscape: "night"
        )

        let pNadia = npcThing(nadia.name, x: 5, y: 4, facing: .s, doing: "calibrating the auxiliary deflector relays", wearing: nadia.wears, expression: "focused and practical", feeling: "ready", holding: ["torque driver"])
        let engRoom = Room(
            name: engName, type: "workshop", width: 8, depth: 6,
            inside: "The warm, rhythmic heart of the Meridian: a tall cobalt-lit fusion drive core humming steadily behind safety rails, scratched steel workbenches, and glowing deflector relay boards.",
            outside: "Deep hull plating shielding the drive core from vacuum.",
            sound: "Deep rhythmic hum of the fusion core and crisp metallic clicks of relay switches.",
            doors: [
                Opening(wall: .south, at: 3, width: 1, leadsTo: bridgeName),
            ],
            windows: [],
            things: [core, deflectorBench, toolRack, engStool, pNadia],
            log: ["shell: Engineering Deck (8 × 6 m)", "enter: Chief Engineer Nadia Koval at the auxiliary deflector console"],
            built: true,
            soundscape: "night"
        )

        let pEmil = npcThing(emil.name, x: 1, y: 2, facing: .e, on: scienceChair.id, doing: "studying bio-scans and shortwave static at the sensor console", wearing: emil.wears, expression: "quietly concerned", feeling: "earnest", holding: ["headset"])
        let sensorRoom = Room(
            name: sensorName, type: "study", width: 7, depth: 6,
            inside: "A hush-quiet dark glass science bay bathed in soft teal light from a central holographic orbital table projecting Caldera IV's storm bands and a tiny blinking glider icon.",
            outside: "Outer sensor domes pointed silently toward the ocean world below.",
            sound: "Soft teal console shimmer and a faint crackling shortwave carrier signal.",
            doors: [
                Opening(wall: .east, at: 3, width: 1, leadsTo: bridgeName),
            ],
            windows: [],
            things: [sensorTable, bioDesk, radioUnit, scienceChair, pEmil],
            log: ["shell: Sensor Bay (7 × 6 m)", "enter: Dr. Emil Sato at the bio-telemetry console"],
            built: true,
            soundscape: "night"
        )

        let board = CaseBoard(
            objective: "Gather reports from the Bridge, Engineering Deck, and Sensor Bay, uncover why the pre-FTL glider climbed into the storm, and command a safe rescue without exposing the Meridian.",
            clues: [
                CaseClue(
                    id: "orbital_decay",
                    title: "18-minute orbital window & non-interference",
                    detail: "Commander Tala Reyes confirms the primitive survey glider has roughly 18 minutes before upper-atmosphere shear tears its wings apart; the non-interference charter strictly forbids letting the people of Caldera IV see a starship.",
                    hint: "Give the captain a clear briefing on the 18-minute window and recommend checking Engineering Deck (Nadia) and the Sensor Bay (Emil).",
                    sourceKind: .person, sourceName: tala.name, room: bridgeName, gateKind: .open,
                    line: "Captain, that glider has about eighteen minutes before the shear tears its wings off. And whatever we do, the people down there can't see us. The charter is clear on that."
                ),
                CaseClue(
                    id: "tractor_flare",
                    title: "Ion-flare masked tractor pull",
                    detail: "Chief Engineer Nadia Koval explains a raw tractor beam would light up the night sky like a second sun, EXCEPT her auxiliary deflector is already pre-charged and ready to mask a gentle stabilizing pull inside a natural upper-atmosphere ion flare—leaving only a faint aurora to eyes below, waiting only on your command.",
                    hint: "Share your engineering workaround clearly once the captain arrives.",
                    sourceKind: .person, sourceName: nadia.name, room: engName, gateKind: .open,
                    line: "Captain, a straight tractor beam would light their sky up like a second sun. But there's an ion flare building in their upper atmosphere. I've got the deflector charged. I can hide a gentle pull inside that flare, and all they'll see from the ground is a bit of aurora. Say the word."
                ),
                CaseClue(
                    id: "pilot_motive",
                    title: "Two aboard: a young pilot & a feverish child",
                    detail: "Dr. Emil Sato's bio-scans show two people aboard the tiny glider: a young woman pilot and a feverish child she was racing toward an island clinic before a freak storm thermal hurled them into the upper atmosphere.",
                    hint: "Share what the bio-scans revealed about who is aboard the glider.",
                    sourceKind: .person, sourceName: emil.name, room: sensorName, gateKind: .open,
                    line: "Captain, before you do anything, there are two people on that glider. A young woman flying it, and a child. The child is running a high fever. I think she was racing for the clinic on the island when the storm threw them up here."
                ),
                CaseClue(
                    id: "radio_channel",
                    title: "Open coastal weather frequency",
                    detail: "Dr. Emil Sato found the glider's primitive shortwave receiver is still tuned to an open coastal weather channel—you could calmly talk the pilot down pretending to be a distant island weather tower while Nadia's masked beam steadies her wings!",
                    hint: "Mention quietly that the shortwave receiver is crackling on the console; only suggest pretending to be a coastal weather tower if the captain asks about their radio, earns your trust, or mentions Nadia's masked pull.",
                    sourceKind: .person, sourceName: emil.name, room: sensorName, gateKind: .requiresClue, gateTarget: "tractor_flare",
                    trigger: "their shortwave radio, talking to the pilot, or Nadia's masked tractor pull",
                    line: "Captain, their radio is still on. It's tuned to the coastal weather channel. If someone calm talked to her, as a weather tower down the coast, she'd listen. She'd hold her wings steady while Nadia's pull does the rest."
                ),
            ],
            readyThreshold: 3,
            finalePrompt: "All key reports are in and the Meridian's systems are ready—no extra data packets or calibration steps are needed! Tell the captain plainly that the crew is ready for their final rescue call (here over comms or back on The Bridge): (1) how to stabilize the glider (masked ion-flare beam vs. direct pull vs. remote guidance), (2) whether to speak on their weather radio or stay silent, and (3) guiding them safely toward the island clinic without breaking cover. The moment the captain gives clear final orders, play out a vivid, triumphant rescue sequence with the crew executing their exact plan!",
            signpost: "Check Engineering Deck (north lift) for Chief Nadia Koval's rescue mechanics, and the Sensor Bay (west door) for Dr. Emil Sato's bio-scans.",
            reachBy: "The comms panel chirps, and {name}'s voice comes through.",
            ending: "Show the crew carrying out the captain's own plan, the way he gave it: Oren holding the ship steady, the glider eased level by the method he chose, and, if he chose it, a calm voice on their weather channel talking the pilot down. The glider slips out of the storm toward the island. From the ground, people see only a soft aurora. End on the Bridge in relief, with one quiet line from Tala about the people they will never meet."
        )

        let facts = [
            "Commander Tala Reyes uses she/her.",
            "Helmsman Oren Pike uses he/him.",
            "Chief Engineer Nadia Koval uses she/her.",
            "Dr. Emil Sato uses he/him.",
            "It is the year 2342 aboard the deep-space survey vessel Meridian, holding silent orbit above the uncontacted ocean world Caldera IV.",
            "You are the Captain of the Meridian, respected by your small crew of four officers.",
            "The Meridian operates under a strict non-interference charter prohibiting exposure to pre-FTL civilizations.",
            "The Bridge connects via the north lift to Engineering Deck (where Chief Engineer Nadia Koval is on duty) and via the west door to the Sensor Bay (where Dr. Emil Sato is analyzing telemetry)."
        ]

        return finish(
            setup: setup,
            player: player,
            location: bridgeName,
            placeDesc: setup.place,
            bible: "Year 2342 aboard the interstellar survey vessel Meridian in silent orbit above the uncontacted ocean world Caldera IV. A primitive high-altitude glider from the moon below has been swept into the upper atmosphere by a freak storm and is losing stability fast. As Captain, you can walk between The Bridge (Commander Tala Reyes and Helmsman Oren Pike), Engineering Deck (Chief Engineer Nadia Koval via the north lift), and the Sensor Bay (Dr. Emil Sato via the west door) to gather clear reports and command a rescue that saves the pilot without revealing your ship.",
            clock: 21 * 60 + 15,
            eraDate: "Ship's Night Watch (21:15), 2342",
            spot: "in the captain's command chair on The Bridge",
            scene: "Soft amber telemetry glows across the quiet Bridge of the Meridian as storm-swirled blue clouds turn slowly across the forward viewscreen. At the helm console ahead of you, Helmsman Oren Pike holds silent orbit with steady hands. Beside your command chair, Commander Tala Reyes studies a mission datapad showing a tiny blinking craft fighting the upper atmosphere.",
            things: ["wide orbital viewscreen", "helm control console", "captain's command chair", "tactical and comms station", "mission status datapad"],
            ambience: "A low, comforting bridge hum, soft intermittent sonar-like telemetry chimes, and the quiet shuffle of boots on deck plating.",
            body: "alert and composed",
            feels: "steady, responsible, determined to find a humane solution",
            cast: [tala, oren, nadia, emil],
            whereabouts: [
                Whereabout(name: tala.name, at: "beside the captain's command chair", doing: "monitoring the orbital decay telemetry", here: true, engaged: true),
                Whereabout(name: oren.name, at: "at the helm control console", doing: "holding silent orbit above Caldera IV", here: true, engaged: false),
                Whereabout(name: nadia.name, at: "at the auxiliary deflector console", doing: "calibrating the auxiliary deflector relays", here: false, leftAt: engName, engaged: false),
                Whereabout(name: emil.name, at: "at the bio-telemetry console", doing: "studying bio-scans and shortwave static", here: false, leftAt: sensorName, engaged: false),
            ],
            facts: facts,
            room: bridgeRoom,
            nameless: false,
            extraRooms: [engRoom, sensorRoom],
            extraPlaces: [
                (engName, "Warm, cobalt-lit Engineering Deck housing the Meridian's humming fusion drive core, auxiliary deflector console, and magnetic tool locker.", ["pulsing fusion drive core", "auxiliary deflector console", "magnetic tool locker"], "Deep rhythmic hum of the fusion core and crisp metallic clicks of relay switches."),
                (sensorName, "Hush-quiet dark glass Sensor Bay bathed in soft teal light from a holographic orbital table and shortwave receiver array.", ["holographic orbital table", "bio-telemetry console", "shortwave receiver array"], "Soft teal console shimmer and a faint crackling shortwave carrier signal.")
            ],
            caseBoard: board
        )
    }

    // MARK: - 6. The Apothecary's Cure (3-Shop Cozy Village Guided Quest)

    private static func apothecaryCure(setup: Experience, player: PlayerDetails) -> Adventure {
        let bakeryName = "The Sunlit Bakery"
        let greenhouseName = "The Herbalist's Greenhouse"
        let workshopName = "The Clockmaker's Workshop"

        // Room 1: The Sunlit Bakery (8×6 m)
        let oven = obj("warm brick hearth oven", icon: "fireplace", x: 2, y: 0, w: 3, d: 1, blocks: .way, along: "wall", makeup: "honey-colored brick glowing softly with cinnamon warmth", state: "warm")
        let bakeryCounter = obj("flour-dusted oak counter", icon: "bar", x: 1, y: 2, w: 4, d: 1, blocks: .way, makeup: "thick scrubbed oak dusted with sweet flour")
        let teacup = obj("half-drunk spiced festival teacup", icon: "small", x: 3, y: 2, on: bakeryCounter.id, makeup: "blue-glazed stoneware cup", state: "smelling faintly of sweet silver-poppy and honey")
        let ottoChair = obj("wide oak armchair", icon: "chair", x: 6, y: 4, facing: .w, makeup: "patched patchwork quilt draped over wide oak arms", state: "Master Baker Otto snores peacefully here in an enchanted sleep")
        let breadTable = obj("cooling rack table", icon: "table", x: 6, y: 1, w: 1, d: 2, blocks: .way, makeup: "pine table stacked with golden harvest brioche")

        // Room 2: The Herbalist's Greenhouse (8×6 m)
        let pottingBench = obj("mossy cedar potting bench", icon: "bar", x: 2, y: 1, w: 4, d: 1, blocks: .way, makeup: "weathered cedar cluttered with terracotta pots and glass jars")
        let moonleafPot = obj("glowing silver-veined moonleaf sprig", icon: "small", x: 3, y: 1, on: pottingBench.id, makeup: "luminous silver-leafed herb in a clay pot", state: "fresh and faintly glowing")
        let kettleStove = obj("copper kettle stove", icon: "fireplace", x: 6, y: 0, w: 1, d: 1, blocks: .way, along: "wall", makeup: "tiny cast-iron stove with a whistling copper kettle", state: "steaming")
        let vineShelf = obj("sun-dappled herb shelves", icon: "shelf", x: 0, y: 0, w: 2, d: 1, blocks: .way, along: "wall", makeup: "tiers of dried chamomile, lavender, and labeled glass bottles")
        let wickerChair = obj("creaky wicker stool", icon: "stool", x: 4, y: 3, makeup: "woven willow stool")

        // Room 3: The Clockmaker's Workshop (7×6 m)
        let workBench = obj("brass clockmaker's workbench", icon: "bar", x: 2, y: 1, w: 3, d: 1, blocks: .way, makeup: "oiled walnut bench strewn with tiny gears, springs, and a jeweler's loupe")
        let tinctureVial = obj("amber counter-tincture vial", icon: "small", x: 3, y: 1, on: workBench.id, makeup: "corked hand-blown glass vial of warm golden tonic", state: "tucked half-hidden behind a brass pendulum")
        let clockWall = obj("wall of chiming pendulum clocks", icon: "shelf", x: 0, y: 0, w: 2, d: 1, blocks: .way, along: "wall", makeup: "carved wooden cuckoo clocks and brass pendulums ticking in soft chorus")
        let shopStool = obj("turned oak stool", icon: "stool", x: 3, y: 3, makeup: "smooth oak workshop stool")

        let pip = personLore(
            name: "Pip",
            role: "the baker's apprentice",
            desc: "Earnest, flour-dusted 17-year-old apprentice who adores Master Baker Otto and is trying bravely not to panic before the Harvest Festival.",
            wants: "wake Master Baker Otto gently in time to open the bakery for the Harvest Festival",
            privateLife: "Otto took Pip in when he was twelve and taught him to braid festival loaves without ever raising his voice.",
            ties: "Old Maren: thinks she's wonderfully magical and brings her warm scones every Tuesday; Soren: noticed Soren hurried out of the bakery looking flustered right before Otto fell asleep.",
            looks: "Freckled 17-year-old boy with tousled ginger hair, a smudge of white flour across his nose, and wide earnest eyes.",
            wears: "Rolled cream linen shirt, oversized canvas baker's apron, and soft leather clogs.",
            voice: "Bright, quick, slightly breathless young tenor full of heart.",
            habit: "Twists the corner of his floury apron whenever he worries.",
            depths: [
                "Pip quietly tried ringing the brass pastry bell beside Otto's ear twice, and all Otto did was smile in his sleep and murmur about honey-glazed pears."
            ]
        )

        let maren = personLore(
            name: "Old Maren",
            role: "the village herbalist",
            desc: "Warm, whimsical 68-year-old village herbalist who talks to her plants, brews fragrant teas, and sees straight through village secrets with gentle humor.",
            wants: "help you wake Otto kindly and make sure nobody is blamed harshly before the truth is heard",
            privateLife: "She has tended Brackenhollow's glass greenhouse for forty years and knows every herb that grows on the hillside—including sleepy silver-poppy.",
            ties: "Pip: slips him candied ginger whenever he visits; Soren: knows Soren has a heart of gold and terrible luck when he borrows herbs without reading the labels.",
            looks: "Bright-eyed 68-year-old woman with braided silver hair tucked under a mossy knit shawl and soil-tinted thumbs.",
            wears: "Forest-green linen dress layered with a hand-knitted moss shawl and jingling copper herb scissors at her waist.",
            voice: "Warm, melodic, unhurried alto with a gentle, knowing chuckle.",
            habit: "Sniffs a sprig of rosemary between her fingers before answering a thoughtful question.",
            depths: [
                "Old Maren secretly noticed a pinch of her silver-poppy jar went missing yesterday afternoon—right after Soren stopped by asking for something to calm festival jitters."
            ]
        )

        let soren = personLore(
            name: "Soren",
            role: "the village clockmaker",
            desc: "Shy, tender-hearted 31-year-old clockmaker who speaks softly, fiddles with tiny brass gears when nervous, and meant only kindness.",
            wants: "fix his well-meaning blunder before Otto misses the Harvest Festival, though he's mortified to admit what he did",
            privateLife: "Otto is his oldest friend in Brackenhollow; Otto confided last night that he was nervous about the mayor judging his Harvest Festival centerpiece loaf.",
            ties: "Old Maren: borrowed an unlabeled herb packet from her windowsill by mistake; Pip: feels awful for frightening the boy.",
            looks: "Slim 31-year-old man with messy dark curls, a brass jeweler's loupe pushed up on his forehead, and pink, embarrassed ears.",
            wears: "Soft ochre waistcoat over a rolled cotton shirt with tiny brass gears peeking from his breast pocket.",
            voice: "Gentle, hesitant baritone that speeds up whenever he gets flustered.",
            habit: "Polishes the same tiny brass cog over and over with a square of chamois cloth.",
            depths: [
                "Soren stayed up all morning brewing a gentle amber counter-tincture from his grandfather's herbal notes, terrified of walking back into the bakery alone."
            ]
        )

        let pPip = npcThing(pip.name, x: 3, y: 3, facing: .s, doing: "worrying beside the flour-dusted counter", wearing: pip.wears, expression: "anxious and hopeful", feeling: "worried", holding: ["wooden spoon"])
        let pMe = playerThing(player.name, x: 3, y: 4, facing: .n, doing: "standing in the warm sunlit bakery", wearing: "sage linen apothecary cloak with leather satchel")

        let bakeryRoom = Room(
            name: bakeryName, type: "bakery", width: 8, depth: 6,
            inside: "A cozy, golden-lit village bakery smelling of honey, cinnamon, and warm brioche; Master Baker Otto snores peacefully under a patchwork quilt in his oak armchair while sunlit dust motes dance above the counter.",
            outside: "Crisp golden autumn sunlight, fluttering Harvest Festival ribbons, and birdsong across the hillside village of Brackenhollow.",
            sound: "Crackling brick hearth, gentle snores from Otto's armchair, and distant autumn festival bells.",
            doors: [
                Opening(wall: .east, at: 3, width: 1, leadsTo: greenhouseName),
                Opening(wall: .west, at: 3, width: 1, leadsTo: workshopName),
            ],
            windows: [Opening(wall: .south, at: 2, width: 2, view: "golden autumn banners fluttering over Brackenhollow's village square")],
            things: [oven, bakeryCounter, teacup, ottoChair, breadTable, pPip, pMe],
            log: ["shell: The Sunlit Bakery (8 × 6 m)", "enter: Pip by the flour-dusted counter; Master Baker Otto peacefully asleep in his oak armchair; you near the entrance"],
            built: true,
            soundscape: "hearth"
        )

        let pMaren = npcThing(maren.name, x: 3, y: 2, facing: .s, doing: "misting glowing silver-veined moonleaf pots", wearing: maren.wears, expression: "warm and twinkling", feeling: "welcoming", holding: ["moonleaf sprig"])
        let greenhouseRoom = Room(
            name: greenhouseName, type: "shop", width: 8, depth: 6,
            inside: "A sun-drenched glass conservatory overflowing with trailing ivy, fragrant rosemary, hanging glass bottles, and silver-veined moonleaf glowing softly on a mossy cedar bench.",
            outside: "Warm autumn breeze rustling the hillside orchard beyond the glass panes.",
            sound: "Gentle hiss of the copper kettle, rustling leaves, and warm autumn breeze.",
            doors: [
                Opening(wall: .west, at: 3, width: 1, leadsTo: bakeryName),
            ],
            windows: [Opening(wall: .south, at: 2, width: 3, view: "terraced hillside gardens glowing in autumn sun")],
            things: [pottingBench, moonleafPot, kettleStove, vineShelf, wickerChair, pMaren],
            log: ["shell: The Herbalist's Greenhouse (8 × 6 m)", "enter: Old Maren at the mossy potting bench"],
            built: true,
            soundscape: "forest"
        )

        let pSoren = npcThing(soren.name, x: 3, y: 2, facing: .s, doing: "nervously polishing a brass gear behind his workbench", wearing: soren.wears, expression: "flustered and guilty", feeling: "nervous", holding: ["brass gear", "amber counter-tincture"])
        let workshopRoom = Room(
            name: workshopName, type: "workshop", width: 7, depth: 6,
            inside: "A snug timber-beamed workshop filled with the gentle, synchronized ticking of dozens of wooden pendulum clocks, sunlit motes, and a walnut workbench littered with delicate brass springs.",
            outside: "Quiet cobblestone lane catching golden morning light.",
            sound: "A soothing, rhythmic chorus of dozens of ticking wooden pendulums and soft brass clicks.",
            doors: [
                Opening(wall: .east, at: 3, width: 1, leadsTo: bakeryName),
            ],
            windows: [Opening(wall: .south, at: 2, width: 2, view: "a cobblestone lane lined with autumn marigolds")],
            things: [workBench, tinctureVial, clockWall, shopStool, pSoren],
            log: ["shell: The Clockmaker's Workshop (7 × 6 m)", "enter: Soren behind the brass clockmaker's workbench"],
            built: true,
            soundscape: "hearth"
        )

        let board = CaseBoard(
            objective: "Discover why Master Baker Otto fell into an enchanted sleep, gather the moonleaf and counter-tincture across Brackenhollow, and return to The Sunlit Bakery to wake him before the Harvest Festival.",
            clues: [
                CaseClue(
                    id: "morning_errands",
                    title: "Otto's spiced tea & two morning stops",
                    detail: "Pip tells you Otto fell fast asleep right after sipping his spiced festival tea, and earlier this morning he spoke with Old Maren at The Herbalist's Greenhouse (east door) and Soren at The Clockmaker's Workshop (west door).",
                    hint: "Tell the healer about Otto's teacup and point them clearly to Old Maren at The Herbalist's Greenhouse and Soren at The Clockmaker's Workshop.",
                    sourceKind: .person, sourceName: pip.name, room: bakeryName, gateKind: .open,
                    line: "He drank his festival tea, right there, and just... fell asleep. He'd been out this morning. He went to see Old Maren at the greenhouse, and Soren at the clock shop."
                ),
                CaseClue(
                    id: "moonleaf_gift",
                    title: "Silver-poppy sleep & Maren's moonleaf sprig",
                    detail: "Old Maren recognizes the sweet silver-poppy scent of enchanted sleep, offers you a glowing moonleaf sprig to brew the waking draught, and gently notes that Soren stopped by yesterday looking for a calming herb and had a whispered talk with Otto this morning.",
                    hint: "Share your herbal wisdom warmly and offer the glowing moonleaf sprig.",
                    sourceKind: .person, sourceName: maren.name, room: greenhouseName, gateKind: .open,
                    line: "Silver-poppy. I'd know that sweet smell anywhere. That's an enchanted sleep, dear. Take this moonleaf; brewed right, it wakes a sleeper. And Soren was here yesterday asking for something calming. He had a quiet word with Otto this morning, too."
                ),
                CaseClue(
                    id: "botched_charm",
                    title: "Soren's well-meaning 'courage tea' mix-up",
                    detail: "Soren confesses with rosy cheeks: Otto was quietly nervous about the Harvest Festival judging, so Soren slipped what he thought was a 'courage herb' into Otto's tea—accidentally using Old Maren's sleepy silver-poppy instead!",
                    hint: "Act nervous, fidget with your brass gear, and avoid mentioning the tea unless the healer gently asks about Otto's tea/silver-poppy or reassures you kindly.",
                    sourceKind: .person, sourceName: soren.name, room: workshopName, gateKind: .requiresClue, gateTarget: "moonleaf_gift",
                    trigger: "Otto's morning tea, sleepy silver-poppy, or reassuring Soren kindly",
                    line: "It was me. Otto was so nervous about the festival judging. I meant to give him a courage herb in his tea. I grabbed Maren's silver-poppy by mistake."
                ),
                CaseClue(
                    id: "counter_tincture",
                    title: "Soren's amber counter-tincture",
                    detail: "Relieved by your kindness, Soren hands over the corked amber counter-tincture vial—steeping three drops with Old Maren's moonleaf sprig back at The Sunlit Bakery will wake Master Baker Otto gently with zero headache!",
                    hint: "Keep the amber vial tucked half-hidden behind the pendulum until you confess about the tea.",
                    sourceKind: .person, sourceName: soren.name, room: workshopName, gateKind: .requiresClue, gateTarget: "botched_charm",
                    trigger: "a cure, remedy, counter-tincture, or how to wake Otto",
                    line: "Here. The amber vial. Three drops with Maren's moonleaf, back at the bakery, and he'll wake gently. No headache, I promise."
                ),
            ],
            readyThreshold: 3,
            finalePrompt: "You now have the truth and the waking remedy! Once you return to The Sunlit Bakery (or brew the moonleaf and amber counter-tincture for Otto), play out a joyful, heartwarming Storybook finale as Master Baker Otto yawns awake to the smell of brioche and laughs kindly at Soren's well-meaning mix-up just as the Harvest Festival bells begin to chime!",
            signpost: "Visit Old Maren in The Herbalist's Greenhouse (east door) and Soren in The Clockmaker's Workshop (west door), then bring the cure back to The Sunlit Bakery.",
            reachBy: "A breathless village child finds you and presses a note from {name} into your hand. It reads:",
            ending: "Show the cure working the way the player made it: the moonleaf brewed, with Soren's amber drops if the player has them, and Master Baker Otto stirring awake to the smell of brioche. Pip's relief, and Otto laughing kindly at Soren's mix-up if he hears of it. End as the Harvest Festival bells begin to ring."
        )

        let facts = [
            "Pip uses he/him.",
            "Old Maren uses she/her.",
            "Soren uses he/him.",
            "It is a golden autumn morning in the cozy hilltop village of Brackenhollow, one hour before the Harvest Festival begins.",
            "Master Baker Otto is peacefully asleep in his oak armchair in The Sunlit Bakery under a harmless enchanted slumber and cannot be woken by ordinary shaking or bells.",
            "You are Brackenhollow's trusted young village healer and apothecary.",
            "The Sunlit Bakery connects via its east door to The Herbalist's Greenhouse (Old Maren) and via its west door to The Clockmaker's Workshop (Soren)."
        ]

        return finish(
            setup: setup,
            player: player,
            location: bakeryName,
            placeDesc: setup.place,
            bible: "A golden autumn morning in the whimsical hilltop village of Brackenhollow just before the Harvest Festival. Kindly Master Baker Otto has fallen into a peaceful enchanted sleep in his armchair at The Sunlit Bakery. As the village healer, talk with Pip, visit Old Maren at The Herbalist's Greenhouse (east door) and Soren at The Clockmaker's Workshop (west door), uncover what accidentally went into Otto's morning tea, and bring the waking cure back to the bakery.",
            clock: 9 * 60 + 10,
            eraDate: "Golden autumn morning (about 9:10 AM), Harvest Festival Day",
            spot: "standing in the warm sunlit bakery beside the oak counter",
            scene: "Golden autumn light pours through the bakery window across trays of honey-glazed brioche and dancing motes of flour. In his wide patchwork armchair, Master Baker Otto snores softly in an unbreakable enchanted sleep, a faint smile on his face. Behind the oak counter beside a half-drunk spiced teacup, young apprentice Pip twists the hem of his floury apron and looks up eagerly as you step inside.",
            things: ["warm brick hearth oven", "flour-dusted oak counter", "half-drunk spiced festival teacup", "wide oak armchair with sleeping Master Baker Otto", "cooling rack table of harvest brioche"],
            ambience: "Crackling brick hearth, gentle snores from Otto's armchair, distant autumn festival bells, and sweet cinnamon warmth.",
            body: "refreshed from the crisp autumn morning air, leather apothecary satchel at your hip",
            feels: "warm, curious, glad to help your neighbors",
            cast: [pip, maren, soren],
            whereabouts: [
                Whereabout(name: pip.name, at: "beside the flour-dusted oak counter", doing: "worrying beside the spiced teacup", here: true, engaged: true),
                Whereabout(name: maren.name, at: "at the mossy cedar potting bench", doing: "misting glowing silver-veined moonleaf pots", here: false, leftAt: greenhouseName, engaged: false),
                Whereabout(name: soren.name, at: "behind the brass clockmaker's workbench", doing: "nervously polishing a brass gear", here: false, leftAt: workshopName, engaged: false),
            ],
            facts: facts,
            room: bakeryRoom,
            nameless: false,
            extraRooms: [greenhouseRoom, workshopRoom],
            extraPlaces: [
                (greenhouseName, "Sun-drenched glass conservatory overflowing with fragrant herbs, whistling copper kettle, and glowing silver-veined moonleaf.", ["mossy cedar potting bench", "glowing silver-veined moonleaf sprig", "copper kettle stove", "sun-dappled herb shelves"], "Gentle hiss of the copper kettle, rustling leaves, and warm earthy scent of rosemary and lavender."),
                (workshopName, "Snug timber-beamed workshop filled with gently chiming pendulum clocks, brass gears, and a half-hidden amber vial on the walnut workbench.", ["brass clockmaker's workbench", "amber counter-tincture vial", "wall of chiming pendulum clocks"], "A soothing, rhythmic chorus of dozens of ticking wooden pendulums and soft brass clicks.")
            ],
            caseBoard: board
        )
    }
}
