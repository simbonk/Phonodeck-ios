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
            objective: "Gather reports from the Bridge, Engineering Deck, and Sensor Bay, uncover why the pre-FTL glider climbed into the storm, and command a safe rescue without exposing the Meridian.",
            clues: [
                CaseClue(
                    id: "orbital_decay",
                    title: "18-minute orbital window & non-interference",
                    hook: "A tiny wooden glider from uncontacted Caldera IV has roughly 18 minutes before upper-atmosphere shear tears its wings apart, and the non-interference charter forbids exposing the Meridian. Invite the captain to weigh in on how to begin.",
                    detail: "The primitive survey glider has roughly 18 minutes before upper-atmosphere shear tears its wings apart, and the non-interference charter strictly forbids letting the people of Caldera IV see a starship. Both Chief Nadia Koval in Engineering Deck and Dr. Emil Sato in Sensor Bay have pieces of the puzzle waiting.",
                    hint: "Give the captain a clear briefing on the 18-minute window once they ask, and warmly invite them to check Engineering Deck (Nadia) and the Sensor Bay (Emil) in person—never suggest staying seated while you coordinate remotely.",
                    sourceKind: .person, sourceName: "Commander Tala Reyes", room: "The Bridge", gateKind: .collaborate,
                    trigger: "asking for options, status, a briefing, getting closer, what we can do, or where to start",
                    pull: "With roughly 18 minutes before upper-atmosphere shear tears the glider apart, draw the captain naturally toward checking Engineering Deck (north lift, Nadia's rescue rig) and Sensor Bay (west door, Emil's bio-scans) in person.",
                    nextPoles: ["tractor_flare", "pilot_motive"]
                ),
                CaseClue(
                    id: "tractor_flare",
                    title: "Ion-flare masked tractor pull",
                    hook: "A standard tractor beam would light up Caldera IV's night sky like a second sun and violate the charter. You haven't locked in a workaround yet—lay out that engineering headache and ask the captain how they want to tackle hiding a pull with the auxiliary deflector and the storm.",
                    detail: "You and Nadia lock in an ingenious workaround: route a gentle stabilizing pull through the auxiliary deflector masked inside a natural upper-atmosphere ion flare—leaving only a faint aurora to eyes below—and she begins charging the deflector capacitors now on your order.",
                    hint: "Lay out the raw tractor-beam exposure problem first before solving it together.",
                    sourceKind: .person, sourceName: "Chief Engineer Nadia Koval", room: "Engineering Deck", gateKind: .collaborate,
                    trigger: "asking how to grab or stabilize the glider without being seen, hiding or masking the beam, checking the deflector or storm, asking Nadia's engineering options, or telling her to rig or charge a workaround",
                    pull: "Now that the masked deflector is charging, send the captain warmly to Dr. Emil Sato in Sensor Bay (via The Bridge) to check the bio-scans before pulling blind—and note they do NOT need to hike back down to Engineering afterward; they can give the final call from Sensor Bay or The Bridge.",
                    nextPoles: ["pilot_motive"]
                ),
                CaseClue(
                    id: "pilot_motive",
                    title: "Two aboard: a young pilot & a feverish child",
                    hook: "Greet the captain quietly from the bio-telemetry console, visibly moved by what just resolved on your screen—tell them the glider isn't just an empty probe or reckless stunt, and invite them to look closely or ask who is actually aboard.",
                    detail: "The bio-scans show two people aboard the tiny wooden glider: a young woman pilot and a feverish child she was racing toward an island clinic before a freak storm thermal hurled them into the upper atmosphere.",
                    hint: "Wait for the captain to ask about the bio-scans or look at the telemetry readout.",
                    sourceKind: .person, sourceName: "Dr. Emil Sato", room: "Sensor Bay", gateKind: .collaborate,
                    trigger: "asking who is aboard, looking at or asking about the bio-scans, telemetry, or readings, or asking why the glider climbed into the storm",
                    pull: "Knowing a young pilot and a feverish child are aboard raises the human stakes—draw the captain naturally toward deciding how to steady and guide them safely (or asking about the crackling shortwave receiver on the console if they probe).",
                    nextPoles: ["radio_channel"]
                ),
                CaseClue(
                    id: "radio_channel",
                    title: "Open coastal weather frequency",
                    hook: "The glider's shortwave receiver is crackling faintly on the console—hold back the weather-tower idea unless the captain probes.",
                    detail: "The glider's primitive shortwave receiver is still tuned to an open coastal weather channel—you can calmly talk the pilot down pretending to be a distant island weather tower while Nadia's masked beam steadies her wings!",
                    hint: "Mention quietly that the shortwave receiver is crackling on the console; only suggest pretending to be a coastal weather tower if the captain asks about their radio, talking to the pilot, or connects Nadia's masked pull.",
                    sourceKind: .person, sourceName: "Dr. Emil Sato", room: "Sensor Bay", gateKind: .requiresClue, gateTarget: "tractor_flare",
                    trigger: "their shortwave radio, talking to the pilot, hailing them, or Nadia's masked tractor pull",
                    pull: "With the open coastal weather channel uncovered, every piece is in place—draw the captain naturally toward giving the final rescue call (masked pull + talking the pilot down as a distant weather tower)."
                ),
            ],
            readyThreshold: 3,
            finalePrompt: "All key reports are in and the Meridian's systems are ready—no extra data packets or calibration steps are needed! Tell the captain plainly that the crew is ready for their final rescue call (here over comms or back on The Bridge): (1) how to stabilize the glider (masked ion-flare beam vs. direct pull vs. remote guidance), (2) whether to speak on their weather radio or stay silent, and (3) guiding them safely toward the island clinic without breaking cover. The moment the captain gives clear final orders, play out a vivid, triumphant rescue sequence with the crew executing their exact plan!",
            signpost: "Check Engineering Deck (north lift) for Chief Nadia Koval's rescue mechanics, and the Sensor Bay (west door) for Dr. Emil Sato's bio-scans."
        )
    }

    static var apothecaryCureBoard: CaseBoard {
        CaseBoard(
            objective: "Discover why Master Baker Otto fell into an enchanted sleep, gather the moonleaf and counter-tincture across Brackenhollow, and return to The Sunlit Bakery to wake him before the Harvest Festival.",
            clues: [
                CaseClue(
                    id: "morning_errands",
                    title: "Otto's spiced tea & two morning stops",
                    hook: "Look up anxiously from behind the flour-dusted counter beside sleeping Master Baker Otto—say nothing will wake him before the Harvest Festival and invite the healer to ask what happened this morning or examine the half-drunk teacup.",
                    detail: "Pip tells you Otto fell fast asleep right after sipping his spiced festival tea, and earlier this morning he spoke with Old Maren at The Herbalist's Greenhouse and Soren at The Clockmaker's Workshop.",
                    hint: "Tell the healer about Otto's teacup once they ask and point them clearly to Old Maren at The Herbalist's Greenhouse and Soren at The Clockmaker's Workshop.",
                    sourceKind: .person, sourceName: "Pip", room: "The Sunlit Bakery", gateKind: .collaborate,
                    trigger: "asking what happened to Otto, checking his teacup, asking who visited this morning, or asking how to help",
                    pull: "With Otto's half-drunk spiced teacup as the first lead, draw the healer naturally toward checking Old Maren at The Herbalist's Greenhouse (east door) and Soren at The Clockmaker's Workshop (west door) in person.",
                    nextPoles: ["moonleaf_gift", "botched_charm"]
                ),
                CaseClue(
                    id: "moonleaf_gift",
                    title: "Silver-poppy sleep & Maren's moonleaf sprig",
                    hook: "Welcome the young healer warmly amid your glowing moonleaf pots, catch a faint sweet whiff of enchanted slumber on the autumn air, and ask what brought them rushing over from the bakery before offering any herbs.",
                    detail: "Old Maren recognizes the sweet silver-poppy scent of enchanted sleep, snips you a glowing moonleaf sprig to brew the waking draught, and gently notes that Soren stopped by yesterday looking for a calming herb and had a whispered talk with Otto this morning.",
                    hint: "Wait for the healer to ask about Otto's sleep or herbs before giving the moonleaf sprig.",
                    sourceKind: .person, sourceName: "Old Maren", room: "The Herbalist's Greenhouse", gateKind: .collaborate,
                    trigger: "mentioning Otto's enchanted sleep or spiced tea, asking about herbs, remedies, or moonleaf, or asking who stopped by",
                    pull: "Now holding Old Maren's glowing moonleaf sprig and knowing Soren looked for a calming herb, draw the healer gently toward Soren at The Clockmaker's Workshop (west door off The Sunlit Bakery) to ask kindly about Otto's tea.",
                    nextPoles: ["botched_charm"]
                ),
                CaseClue(
                    id: "botched_charm",
                    title: "Soren's well-meaning 'courage tea' mix-up",
                    hook: "Fidget nervously with your brass gear and avoid mentioning Otto's tea unless the healer asks gently or reassures you.",
                    detail: "Soren confesses with rosy cheeks: Otto was quietly nervous about the Harvest Festival judging, so Soren slipped what he thought was a 'courage herb' into Otto's tea—accidentally using Old Maren's sleepy silver-poppy instead!",
                    hint: "Act nervous, fidget with your brass gear, and avoid mentioning the tea unless the healer gently asks about Otto's tea/silver-poppy or reassures you kindly.",
                    sourceKind: .person, sourceName: "Soren", room: "The Clockmaker's Workshop", gateKind: .requiresClue, gateTarget: "moonleaf_gift",
                    trigger: "Otto's morning tea, sleepy silver-poppy, or reassuring Soren kindly",
                    pull: "Soren's gentle confession opens the door—draw the healer naturally toward asking how to undo the sleepy silver-poppy so Soren shares the counter-tincture.",
                    nextPoles: ["counter_tincture"]
                ),
                CaseClue(
                    id: "counter_tincture",
                    title: "Soren's amber counter-tincture",
                    hook: "Keep the corked amber vial tucked half-hidden behind the pendulum until you confess about the tea.",
                    detail: "Relieved by your kindness, Soren hands over the corked amber counter-tincture vial—steeping three drops with Old Maren's moonleaf sprig back at The Sunlit Bakery will wake Master Baker Otto gently with zero headache!",
                    hint: "Keep the amber vial tucked half-hidden behind the pendulum until you confess about the tea.",
                    sourceKind: .person, sourceName: "Soren", room: "The Clockmaker's Workshop", gateKind: .requiresClue, gateTarget: "botched_charm",
                    trigger: "a cure, remedy, counter-tincture, or how to wake Otto",
                    pull: "With both Old Maren's moonleaf sprig and Soren's amber counter-tincture in hand, draw the healer warmly back to The Sunlit Bakery to brew the waking draught for Master Baker Otto."
                ),
            ],
            readyThreshold: 3,
            finalePrompt: "You now have the truth and the waking remedy! Once you return to The Sunlit Bakery (or brew the moonleaf and amber counter-tincture for Otto), play out a joyful, heartwarming Storybook finale as Master Baker Otto yawns awake to the smell of brioche and laughs kindly at Soren's well-meaning mix-up just as the Harvest Festival bells begin to chime!",
            signpost: "Visit Old Maren in The Herbalist's Greenhouse (east door) and Soren in The Clockmaker's Workshop (west door), then bring the cure back to The Sunlit Bakery."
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
