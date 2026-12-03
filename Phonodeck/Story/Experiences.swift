import Foundation

/// Curated experiences offered in the set-up. Each is an `Experience`, the same format people
/// can export and share.
enum CuratedExperiences {
    static let all: [Experience] = [speakeasy, leftBankBookshop, civilWarPark, victorianLondon, quietOrbit, apothecaryCure]
    /// Multi-room guided adventures with missions, clues, story nudges, and a climax/ending.
    static var guidedAdventures: [Experience] { all.filter { !$0.simulator } }
    /// Freeform open experiences with no plot or pushes — just atmosphere and living conversation.
    static var openExperiences: [Experience] { all.filter(\.simulator) }

    static var speakeasy: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000001")!
        e.title = "A Speakeasy in the Rain"
        e.simulator = true
        e.minutes = 20
        e.feeling = "Warm, nostalgic comfort"
        e.describe = "It is a stormy night in Los Angeles in 1925, and I have ducked into a hidden speakeasy to wait out the rain. I take a stool at the bar and talk with the serious, quiet bartender and a friendly regular about their hopes and dreams for the future."
        e.world = "Los Angeles, 1925, during Prohibition"
        e.vibe = "Cozy, melancholic, wholesome"
        e.who = "A traveller new in town, soaked from the storm, with time to kill and a good ear for other people's stories"
        e.traits = "Curious and easy to talk to, but a little homesick"
        e.place = "A small speakeasy hidden behind a flower shop downtown: rain drumming on the skylight, a jazz record crackling on the gramophone, a warm lamp over a long mahogany bar"
        e.goal = "Sit at the bar, wait out the storm, and hear the bartender and the regular talk about their hopes and dreams for the future"
        e.allies = "Walter Pruitt, the bartender: serious, precise and quietly kind, saving every nickel for a dream he rarely mentions; Dolores Vega, a regular who sews costumes for the movie studios and is sure her big break is just around the corner"
        e.play = "Lots of dialogue, forgiving"
        return e
    }

    static var leftBankBookshop: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000010")!
        e.title = "Closing Time on the Left Bank"
        e.simulator = true
        e.minutes = 20
        e.feeling = "Bookish, romantic, quietly hopeful"
        e.describe = "It is a rainy evening in Paris in 1926. I have ducked into a little English-language bookshop near the Seine just before closing, and the owner lets me stay on while she tidies up and a young poet who practically lives there reads by the stove."
        e.world = "Paris, 1926, on the Left Bank"
        e.vibe = "Cozy, literary, a little bohemian, wholesome"
        e.who = "An American new to Paris, a few weeks in, still finding their feet and their French"
        e.traits = "Curious and warm, a bit of a dreamer, happy to talk about books"
        e.place = "A cramped bookshop: shelves to the ceiling, books stacked on the floor, a little iron stove, a lending-library ledger on the counter, a sagging armchair in the corner, and rain on the shop window with the lamps of the quay beyond"
        e.goal = "Stay past closing, talk books and life with the owner and the poet, and maybe leave with something to read"
        e.allies = "Margot Fairley, the owner: brisk, kind and endlessly patient with penniless writers, lends books on trust and keeps an IOU tin under the counter she never actually collects on, and has a letter from her mother in Ohio begging her to come home that she hasn't answered; Théo Lambert, the young poet: shabby, funny and full of opinions, sleeps on a cot in the back room in exchange for sweeping, carries a notebook of poems he has never shown anyone, and is secretly translating one of Margot's favourite novels as a gift for her"
        e.play = "Lots of dialogue, forgiving"
        return e
    }

    static var civilWarPark: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000012")!
        e.title = "Autumn on the Common"
        e.simulator = true
        e.minutes = 20
        e.feeling = "Crisp, reflective, quietly proud"
        e.describe = "It is a crisp October afternoon in 1863 during the American Civil War, in a small coastal New England town in Portsmouth, New Hampshire. Dressed in my dark-blue Union soldier's wool uniform on a brief furlough from the front, I am sitting on a wooden bench in the town park beneath golden elms, talking with a retired shipwright and a local schoolteacher."
        e.world = "Portsmouth, New Hampshire, 1863"
        e.vibe = "Autumnal, neighbourly, nostalgic, wholesome"
        e.who = "A Union soldier in a dark-blue wool sack coat with brass buttons, sky-blue trousers, and a forage cap, home on a brief ten-day furlough along the New England coast"
        e.traits = "Steady, observant, and glad for quiet company and ordinary conversation"
        e.place = "A tree-shaded New England town common: weathered cedar benches along a brick walk, towering golden elms and crimson maples, a trickling granite fountain, a whitewashed wooden bandstand, and salt air drifting up from the harbour"
        e.goal = "Enjoy a peaceful autumn afternoon on the park bench, trade news and stories with the locals, and soak in ordinary town life"
        e.allies = "Gideon Ames, the retired shipwright: weathered, dry-humoured coastal New Englander who built schooners on the Piscataqua for forty years, reads the Boston dispatches every afternoon on the common, and quietly waits for the three o'clock mail coach for word from his son in a Maine regiment; Clara Prescott, the town schoolteacher: warm, quick-minded and practical, brings sweet cider and russet apples from her aunt's orchard, writes cheerful letters for young soldiers from town, and is secretly preparing a primer for freedmen's schools after the war"
        e.play = "Lots of dialogue, forgiving"
        return e
    }

    static var victorianLondon: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000013")!
        e.title = "Curiosities in Bloomsbury"
        e.simulator = true
        e.minutes = 20
        e.feeling = "Curious, gaslit, wonderfully strange"
        e.describe = "It is a fog-wrapped November afternoon in Victorian London in 1887. I have stepped off Great Russell Street near the British Museum into a gaslit curiosities and charts shop filled with brass orreries, fossils, sea charts, and a freshly arrived shipping crate from Alexandria, where the sharp-witted shopkeeper pours tea and a young Royal Geographical Society mapmaker sketches by the coal fire."
        e.world = "London, 1887, in Bloomsbury"
        e.vibe = "Atmospheric, inquisitive, warm, Victorian"
        e.who = "A curious visitor escaping the yellow London pea-soup fog, with a taste for strange instruments, old maps, and good conversation"
        e.traits = "Inquisitive, observant, and delighted by oddities and travellers' tales"
        e.place = "A narrow, gaslit Victorian curiosities shop: glass-fronted cabinets of fossils and brass astrolabes, a mahogany counter with a softly ticking planetary orrery, rolled Admiralty charts, a crackling coal grate, a rosewood tea table with steaming Darjeeling, and an unopened wax-stamped shipping crate from Alexandria"
        e.goal = "Inspect the curious instruments and charts, share a pot of tea by the fire, and draw out the shopkeeper and the young mapmaker about their discoveries and ambitions"
        e.allies = "Beatrice Pendleton, the curio shopkeeper: sharp-eyed, witty and wonderfully eccentric, inherited her uncle's antiquities trade, knows the provenance of every strange brass gadget on her shelves, and just outbid a museum trustee for an unopened crate of astronomical notebooks from Alexandria; Arthur Finch, the young mapmaker: earnest, endlessly curious junior draughtsman from the Royal Geographical Society, sketches geared instruments over tea, and is secretly building a miniature clockwork star-chart for the Society's winter exhibition"
        e.play = "Lots of dialogue, forgiving"
        return e
    }

    static var quietOrbitBoard: CaseBoard {
        CaseBoard(
            objective: "Uncover how to stabilize the glider without breaking cover, learn who is aboard and how to reach them, and command a safe rescue.",
            clues: [
                CaseClue(
                    id: "orbital_decay",
                    title: "The Bridge Briefing",
                    hook: "A tiny wooden glider from uncontacted Caldera IV has 18 minutes before upper-atmosphere shear tears it apart, and the non-interference charter forbids exposing the Meridian.",
                    detail: "A direct rescue or raw tractor beam would expose the Meridian and break the non-interference charter—so before anything else, you need Chief Engineer Nadia Koval down in Engineering Deck (north lift) to figure out a hidden way to stabilize the glider.",
                    sourceKind: .person, sourceName: "Commander Tala Reyes", room: "The Bridge", gateKind: .collaborate,
                    trigger: "Ask Tala for options, about using a tractor beam, or what to do next",
                    pull: "Head down in person to Engineering Deck (north lift) to work out a hidden stabilizer rig with Chief Engineer Nadia Koval.",
                    objectKeywords: ["datapad", "viewscreen", "tactical"],
                    nextPoles: ["tractor_flare"]
                ),
                CaseClue(
                    id: "tractor_flare",
                    title: "Engineering: Masking the Pull",
                    hook: "Nadia is studying storm lightning spikes at the auxiliary deflector console—a raw tractor beam would light up Caldera IV's night sky like a second sun, so she asks for your hands-on help rerouting reserve power from the fusion drive core into the deflector relays to test a disguised cushion.",
                    detail: "Working together at the console, you reroute reserve power and lock in a hidden fix: timing a gentle deflector cushion inside the storm's natural upper-atmosphere ion flare so anyone below sees only a faint aurora! Nadia starts charging the capacitors and links control to The Bridge, warning she still needs Dr. Emil Sato's exact glider bio-telemetry lock from Sensor Bay before pulling blind.",
                    sourceKind: .person, sourceName: "Chief Engineer Nadia Koval", room: "Engineering Deck", gateKind: .collaborate,
                    trigger: "Help Nadia reroute power, check or work the deflector console, or ask how to disguise or steady the pull unseen",
                    pull: "Nadia stays here keeping the aurora capacitors charged and piped to The Bridge—head next to Dr. Emil Sato in Sensor Bay (back via The Bridge, west door) to get the bio-scans and glider lock, with no need to hike back down to Engineering afterward.",
                    objectKeywords: ["deflector", "console", "relay", "core", "power"],
                    nextPoles: ["pilot_motive"]
                ),
                CaseClue(
                    id: "pilot_motive",
                    title: "Sensor Bay: Bio-Scans & Signal",
                    hook: "Emil sits at the bio-telemetry console beside a crackling shortwave receiver array: his raw pass picked up faint biosigns and a primitive copper radio aerial on the tumbling glider, and he asks you to check the console or order the full bio-scan and receiver lock.",
                    detail: "The bio-scan and receiver lock in immediately: two people are aboard—a young mother racing her feverish child through the storm toward an island clinic—AND her primitive shortwave radio is tuned to an open coastal weather channel, so you can calmly talk her down pretending to be a distant coastal weather tower while Nadia's aurora cushion steadies her wings! Emil pipes the lock and weather channel straight to The Bridge.",
                    sourceKind: .person, sourceName: "Dr. Emil Sato", room: "Sensor Bay", gateKind: .collaborate,
                    trigger: "Order or run the bio-scan, check the bio-telemetry console or shortwave radio, or ask Emil who is aboard and how to reach them",
                    pull: "All three pieces are now locked in and piped to The Bridge—invite the Captain to give the final rescue command right here over comms or back from the command chair on The Bridge (no need to visit Engineering again).",
                    objectKeywords: ["console", "bio-telemetry", "bio-scans", "scan", "scans", "readout", "screen", "shortwave", "radio", "holo"]
                ),
            ],
            readyThreshold: 3,
            finalePrompt: "Both systems are piped to The Bridge and standing by: (1) Nadia's aurora-masked deflector cushion to steady the wooden wings unseen, and (2) Emil's open coastal weather channel to guide the mother and feverish child down as a distant weather tower toward the island clinic! Before the order, state this ready two-part plan crisply and invite the Captain's go-ahead; once ordered, play out the entire rescue right through the glider's safe landing by the island clinic lanterns while the Meridian slips silently back into high orbit unseen!",
            signpost: "Start with Commander Tala Reyes on The Bridge, then head to Engineering Deck (north lift) for Nadia, then Sensor Bay (west door) for Emil."
        )
    }

    static var apothecaryCureBoard: CaseBoard {
        CaseBoard(
            objective: "Discover why Master Baker Otto fell into an enchanted sleep, gather the moonleaf and counter-tincture across Brackenhollow, and wake him before the Harvest Festival.",
            clues: [
                CaseClue(
                    id: "morning_errands",
                    title: "The Bakery: Otto's Slumber",
                    hook: "Master Baker Otto snores peacefully in his armchair just before the Harvest Festival while young apprentice Pip frets beside Otto's half-drunk spiced teacup on the floury oak counter.",
                    detail: "Otto fell asleep right after sipping his spiced festival tea—sniffing the blue-glazed cup reveals a strange, drowsy sweet-blossom scent lingering under the cinnamon that only Old Maren at The Herbalist's Greenhouse (east door) would recognize.",
                    sourceKind: .person, sourceName: "Pip", room: "The Sunlit Bakery", gateKind: .collaborate,
                    trigger: "Ask Pip what happened to Otto or check/smell the half-drunk spiced teacup",
                    pull: "Head east in person to Old Maren at The Herbalist's Greenhouse (east door) to identify the sweet-blossom herb scent from Otto's tea.",
                    objectKeywords: ["teacup", "cup", "tea"],
                    nextPoles: ["moonleaf_gift"]
                ),
                CaseClue(
                    id: "moonleaf_gift",
                    title: "The Greenhouse: Old Maren's Herbs",
                    hook: "Old Maren tends glowing silver-veined moonleaf pots beside her steaming copper kettle and invites you to tell her what symptoms or tea scent you found at the bakery.",
                    detail: "Old Maren immediately recognizes sleepy silver-poppy, snips you a fresh glowing moonleaf sprig for the waking draught, and recalls that shy clockmaker Soren borrowed an unlabeled herb packet yesterday for 'nerves'—so he will have the matching counter-tincture at The Clockmaker's Workshop.",
                    sourceKind: .person, sourceName: "Old Maren", room: "The Herbalist's Greenhouse", gateKind: .collaborate,
                    trigger: "Tell or ask Old Maren about Otto's enchanted sleep, the sweet scent in the spiced tea, or waking herbs",
                    pull: "Now head over to Soren at The Clockmaker's Workshop (west door off The Sunlit Bakery) to ask kindly about Otto's morning tea and the counter-tincture.",
                    objectKeywords: ["moonleaf", "pot", "bench", "herb"],
                    nextPoles: ["botched_charm"]
                ),
                CaseClue(
                    id: "botched_charm",
                    title: "The Workshop: Soren's Secret",
                    hook: "Soren nervously polishes a brass gear behind his clockmaker's workbench, glancing guiltily toward a corked amber vial tucked behind a pendulum.",
                    detail: "Relieved by your kindness, Soren confesses he tried to slip a 'courage herb' into Otto's tea for his festival jitters—accidentally using sleepy silver-poppy instead—and gladly hands over his corked amber counter-tincture vial (three drops steeped with moonleaf)!",
                    sourceKind: .person, sourceName: "Soren", room: "The Clockmaker's Workshop", gateKind: .collaborate,
                    trigger: "Ask Soren gently about Otto's tea or silver-poppy, reassure him kindly, or check the amber vial on his workbench",
                    pull: "You now have both Old Maren's moonleaf sprig and Soren's amber counter-tincture—head back to The Sunlit Bakery to brew the waking draught and wake Master Baker Otto!",
                    objectKeywords: ["vial", "tincture", "workbench", "pendulum"]
                ),
            ],
            readyThreshold: 3,
            finalePrompt: "You have both Old Maren's glowing moonleaf sprig and Soren's amber counter-tincture! Once back in The Sunlit Bakery and ready to brew or give the draught, play out the complete, joyful waking scene right through Master Baker Otto stretching awake with a warm laugh as the Harvest Festival bells chime across Brackenhollow!",
            signpost: "Start with Pip in The Sunlit Bakery, then visit Old Maren in The Herbalist's Greenhouse (east door), then Soren in The Clockmaker's Workshop (west door), and return to The Sunlit Bakery."
        )
    }

    static var quietOrbit: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000014")!
        e.title = "The Quiet Orbit"
        e.simulator = false
        e.minutes = 25
        e.feeling = "Hopeful, thoughtful, high-stakes sci-fi command"
        e.describe = "Aboard your survey starship Meridian in silent orbit above an uncontacted ocean world, a primitive high-altitude glider from the moon below is losing altitude fast. Walk between the Bridge, Engineering Deck, and Sensor Bay to hear your officers' reports, uncover why the pilot climbed so high, and make the captain's call to rescue them without breaking cover."
        e.world = "2342, deep-space survey vessel Meridian in silent orbit above Caldera IV"
        e.vibe = "Thoughtful, hopeful, diplomatic sci-fi command, wholesome"
        e.who = "The Captain of the interstellar survey ship Meridian, calm under pressure and trusted by your small crew"
        e.traits = "Decisive, empathetic, and mindful of the non-interference charter"
        e.place = "The sleek, softly lit Bridge of the survey ship Meridian, with a wide orbital viewscreen over storm-swirled Caldera IV, humming helm consoles, a north lift to Engineering Deck, and a west door to the Sensor Bay"
        e.goal = "Gather reports from the Bridge, Engineering Deck, and Sensor Bay, uncover why the primitive glider is up there, and command a safe rescue without exposing your ship"
        e.allies = "Commander Tala Reyes (First Officer, pragmatic and careful with non-interference protocol), Helmsman Oren Pike (warm and alert at the helm), Chief Engineer Nadia Koval (blunt, brilliant problem-solver down on Engineering Deck), Dr. Emil Sato (curious, compassionate science officer in the Sensor Bay)"
        e.play = "Multi-room guided adventure, dialogue and command decisions"
        e.caseBoard = quietOrbitBoard
        return e
    }

    static var apothecaryCure: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000015")!
        e.title = "The Apothecary's Cure"
        e.simulator = false
        e.minutes = 25
        e.feeling = "Warm, whimsical, cozy storybook wonder"
        e.describe = "On a golden autumn morning in the hilltop village of Brackenhollow, kindly Master Baker Otto has fallen into a peaceful enchanted slumber right before the Harvest Festival. Talk with his apprentice Pip in the Sunlit Bakery, visit Old Maren's Greenhouse and Soren's Clockmaker Workshop, uncover what went into Otto's morning tea, and bring back the cure."
        e.world = "Brackenhollow, a cozy sunlit storybook hilltop village on Harvest Festival morning"
        e.vibe = "Whimsical, warm, gentle mystery, wholesome"
        e.who = "A trusted young village healer and apothecary with a satchel of glass vials and a calm, kind ear"
        e.traits = "Gentle, observant, and quick to forgive an honest mistake"
        e.place = "The Sunlit Bakery: warm brick ovens glowing softly, fresh brioche cooling on oak tables, Master Baker Otto peacefully asleep in his armchair, an east door to the Herbalist's Greenhouse, and a west door to the Clockmaker's Workshop"
        e.goal = "Visit the Herbalist's Greenhouse and the Clockmaker's Workshop, gather the ingredients and truth behind Otto's enchanted sleep, and return to the Sunlit Bakery to wake him"
        e.allies = "Pip (Otto's flour-dusted teenage apprentice in the Bakery), Old Maren (warm, eccentric village herbalist tending glowing silver-veined moonleaf in the Greenhouse), Soren (shy, fidgety clockmaker nervously guarding an amber counter-tincture in his Workshop)"
        e.play = "Multi-room guided adventure, gentle clues and cozy dialogue"
        e.caseBoard = apothecaryCureBoard
        return e
    }
}
