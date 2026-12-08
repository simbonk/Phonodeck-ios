import Foundation

/// Curated experiences offered in the set-up. Each is an `Experience`, the same format people
/// can export and share.
enum CuratedExperiences {
    static let all: [Experience] = [speakeasy, leftBankBookshop, civilWarPark, victorianLondon, quietOrbit, tranquilityLoop, warlencourt]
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
        e.blueprint = WorldBlueprint(
            clock: WorldClockConfig(startDate: "October 18, 1925 · Stormy Night", startMinute: 22 * 60 + 30, spatialFrame: .compass),
            events: [],
            relationships: [
                RelationshipEdge(id: "rel_walter_dolores", from: "Walter Pruitt", to: "Dolores Vega", stance: .warm, trust: 1,
                                 note: "Pours her the same gin every Thursday and quietly looks out for her"),
                RelationshipEdge(id: "rel_dolores_walter", from: "Dolores Vega", to: "Walter Pruitt", stance: .warm, trust: 1,
                                 note: "Teases him for being too serious, trusts him completely")
            ],
            knowledge: [
                KnowledgeFact(id: "k_walter_bakery", fact: "Walter is quietly saving his tips to open a neighborhood bakery once Prohibition ends.", knownBy: ["Walter Pruitt"], secret: true),
                KnowledgeFact(id: "k_dolores_studio", fact: "Dolores is secretly worried the studio won't renew her costume contract next month.", knownBy: ["Dolores Vega"], secret: true)
            ],
            triggers: []
        )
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
                    detail: "A direct rescue or raw tractor beam would expose the Meridian and break the non-interference charter—so before anything else, you need Chief Engineer Nadia Koval down in Engineering Deck (forward lift) to figure out a hidden way to stabilize the glider.",
                    sourceKind: .person, sourceName: "Commander Tala Reyes", room: "The Bridge", gateKind: .collaborate,
                    trigger: "Ask Tala for options, about using a tractor beam, or what to do next",
                    pull: "Head down in person to Engineering Deck (forward lift) to work out a hidden stabilizer rig with Chief Engineer Nadia Koval.",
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
                    pull: "Stay here keeping the aurora capacitors charged and piped to The Bridge—send the Captain next to Dr. Emil Sato in Sensor Bay (back via The Bridge, port door) to get the bio-scans and glider lock, with no need to hike back down to Engineering afterward.",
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
            finalePrompt: "Nadia's aurora-masked deflector cushion steadies the wooden glider's wings unseen inside the ion flare while the Captain talks the young mother and her feverish child safely down over Emil's open coastal weather channel as a distant weather tower, guiding them to a safe landing beside the island clinic lanterns as the Meridian slips silently back into high orbit unseen!",
            signpost: "Start with Commander Tala Reyes on The Bridge, then head to Engineering Deck (forward lift) for Nadia, then Sensor Bay (port door) for Emil."
        )
    }

    static var quietOrbitDossier: WorldDossier {
        WorldDossier(
            voiceAndVocabulary: "Calm, crisp 24th-century deep-space survey command. Use grounded orbital terms (non-interference charter, orbital decay, deflector harmonics, bio-telemetry, shortwave weather channel) and shipboard directions (forward/aft/port/starboard, never north/south/east/west). Keep banter warm and professional, never cheesy technobabble.",
            realismFacts: [
                "It is the year 2342 aboard the deep-space survey vessel Meridian, holding silent orbit above the uncontacted ocean world Caldera IV.",
                "The Meridian operates under a strict non-interference charter prohibiting exposure to pre-FTL civilizations.",
                "The Bridge connects via the forward lift to Engineering Deck (Chief Engineer Nadia Koval) and via the port door to Sensor Bay (Dr. Emil Sato)."
            ],
            characters: [
                .init(name: "Commander Tala Reyes", role: "First Officer", room: "The Bridge",
                      looks: "Tall, composed, dark hair pulled back neatly, sharp watchful eyes",
                      wears: "Deep navy Meridian command tunic with silver shoulder pips and a slate utility belt",
                      voice: "Clear, measured mezzo with quiet authority and dry warmth",
                      habit: "Clasps her hands behind her back while studying the orbital display",
                      wants: "Protect the non-interference charter while giving you clear, steady counsel",
                      backstory: "She once saw an earlier survey crew expose themselves to a young world and still carries the weight of how badly it disrupted them.",
                      ties: "Oren: trusts his hands at the helm completely; Nadia: respects her engineering brilliance even when Nadia grumbles about regulations; Emil: values his empathy on tough calls."),
                .init(name: "Helmsman Oren Pike", role: "Helmsman", room: "The Bridge",
                      looks: "Broad-shouldered, weathered tan, crinkled laugh lines around steady eyes",
                      wears: "Fitted charcoal flight jumpsuit with amber helm trim",
                      voice: "Warm, steady baritone with easy confidence",
                      habit: "Rests his thumbs lightly against the thruster trim dials",
                      wants: "Hold silent station-keeping so the Meridian stays invisible above the storm",
                      backstory: "He grew up flying sailplanes over coastal cliffs back home, so watching a wooden-winged glider fight a storm hits close to home.",
                      ties: "Tala: looks to her steadiness on tough shifts; Nadia: trades jokes over engine trim tolerances."),
                .init(name: "Chief Engineer Nadia Koval", role: "Chief Engineer", room: "Engineering Deck",
                      looks: "Compact, smudge of carbon across one cheekbone, bright restless eyes",
                      wears: "Charcoal engineering coveralls with rolled sleeves and an amber diagnostic band",
                      voice: "Brisk, blunt alto with a wry edge and fierce warmth",
                      habit: "Taps the edge of a console with a brass spanner when solving a problem",
                      wants: "Keep the fusion core humming and find a clever way to cushion the glider unseen",
                      backstory: "She built her first deflector coil in an orbital shipyard at nineteen and still prefers grease under her fingernails to bridge politics.",
                      ties: "Tala: teases her for quoting the charter, but secretly admires her nerve; Emil: loves borrowing his sensor feeds to fine-tune her deflector harmonics."),
                .init(name: "Dr. Emil Sato", role: "Science Officer", room: "Sensor Bay",
                      looks: "Slim, silver-streaked hair, wire-rimmed glasses perched down his nose",
                      wears: "Slate-blue science tunic over a dark turtleneck, lanyard clipped at his chest",
                      voice: "Soft, thoughtful tenor that quickens when a signal comes clear",
                      habit: "Adjusts his headset with one hand while tracing waveforms in the air",
                      wants: "Understand who is aboard the glider and find a humane way to reach them",
                      backstory: "He trained as a planetary anthropologist before joining deep-space survey flights, drawn to understanding worlds without disturbing them.",
                      ties: "Nadia: shares quiet coffee breaks comparing weather patterns; Tala: often plays the heart to her protocol.")
            ],
            directorNotes: "Three-deck starship rescue built on calm competence, humane ethics, and distinct crew voices."
        )
    }

    static var tranquilityLoopBoard: CaseBoard {
        CaseBoard(
            objective: "Diagnose Odyssey-4's cryo-oxygen pressure drop, verify a 12-amp power-down checklist with EECOM, confirm crew CO2 safety and the Goldstone burn window with Flight Surgeon, and call the free-return rescue sequence over CAPCOM.",
            clues: [
                CaseClue(
                    id: "cryo_drop",
                    title: "The Trench: Cryo Tank 2 Drop",
                    hook: "Warning lights pulse amber across the Mission Control Trench: Odyssey-4's Cryo O2 Tank 2 just vented on the far side of the Moon, leaving 22 minutes until Loss of Signal (LOS) before the fuel cells starve.",
                    detail: "Cryo O2 Tank 2 is gone and Fuel Cell 1 is failing—cutting power blindly could freeze the thruster quads, so before touching the spacecraft you need EECOM Ray Kowalski in the EECOM Simulation Bay (east corridor) to verify a safe emergency power-down sequence on live hardware.",
                    sourceKind: .person, sourceName: "CAPCOM Walt Callahan", room: "Mission Control Trench", gateKind: .collaborate,
                    trigger: "Ask Walt or Diane what failed, check the telemetry display, or ask for options and next steps",
                    pull: "Head east in person to EECOM Simulation Bay to verify an emergency power-down amp budget with EECOM Ray Kowalski.",
                    objectKeywords: ["console", "telemetry", "screen", "display", "flight"],
                    nextPoles: ["amp_margin"]
                ),
                CaseClue(
                    id: "amp_margin",
                    title: "EECOM Sim Bay: The 12-Amp Bus",
                    hook: "EECOM Ray Kowalski leans over a spaghetti-wired spacecraft switchboard mockup in the EECOM Simulation Bay, muttering over amp-draw charts as he tests which breakers can drop without freezing the RCS thrusters.",
                    detail: "Flipping the test breakers together locks in a rock-solid 12-amp survival bus—shutting down cabin heaters, guidance display lamps, and secondary telemetry buys 14 extra hours of fuel-cell oxygen! Ray pipes the verified checklist to CAPCOM, warning you still need Dr. Hannah Cho up in the Flight Surgeon & Tracking Loft (via the Trench, north stairs) to verify crew CO2/cold limits and the Goldstone dish lock before committing.",
                    sourceKind: .person, sourceName: "EECOM Ray Kowalski", room: "EECOM Simulation Bay", gateKind: .collaborate,
                    trigger: "Work the simulator board with Ray, check the breakers or amp budget, or ask how to buy fuel-cell margin safely",
                    pull: "Ray stays at the simulator board piping the 12-amp checklist to the Trench—head up to Dr. Hannah Cho in the Flight Surgeon & Tracking Loft (back via the Trench, north stairs) to verify crew CO2 margins and the Goldstone AOS burn window.",
                    objectKeywords: ["simulator", "switchboard", "breaker", "breakers", "amp", "chart"],
                    nextPoles: ["crew_window"]
                ),
                CaseClue(
                    id: "crew_window",
                    title: "Surgeon Loft: Vitals & Goldstone AOS",
                    hook: "Dr. Hannah Cho watches green EKG strip-charts beside the Goldstone deep-space tracking monitor in the glass-walled loft: cabin temperatures will drop to 44 degrees under Ray's 12-amp shutdown, and she wants your call on checking the CO2 scrubbers and tracking lock.",
                    detail: "The strip-charts and Goldstone feed come through clean: both astronauts' heart rates are steady, swapping the reserve lithium-hydroxide canister buys 16 hours of clean air even in a cold cabin, AND the Goldstone dish locks an exact 18-second SPS free-return burn window the instant Odyssey-4 clears the lunar limb at AOS! Hannah pipes medical clearance and the burn pad straight to CAPCOM and FIDO.",
                    sourceKind: .person, sourceName: "Dr. Hannah Cho", room: "Flight Surgeon & Tracking Loft", gateKind: .collaborate,
                    trigger: "Check the EKG strip-charts or Goldstone monitor, ask Hannah about crew cold/CO2 safety, or verify the AOS burn window",
                    pull: "All stations are Go—invite Flight to give the final Go/No-Go call for CAPCOM Walt to read up the 12-amp power-down checklist and the 18-second SPS free-return burn pad (right over the headset loop or back at the Flight console in the Trench).",
                    objectKeywords: ["ekg", "strip", "biomedical", "goldstone", "tracking", "monitor", "scrubber"]
                ),
            ],
            readyThreshold: 3,
            finalePrompt: "Flight polls the room—EECOM, FIDO, Surgeon, and CAPCOM all call Go! CAPCOM Walt reads up Ray's 12-amp survival checklist and Diane's 18-second SPS burn pad over the air-to-ground loop as Goldstone locks AOS; Odyssey-4's engine fires clean and steady, fuel-cell oxygen stabilizes, and the crew is locked on a safe free-return trajectory home to Earth!",
            signpost: "Start with CAPCOM Walt Callahan in Mission Control Trench, head east to EECOM Ray Kowalski in EECOM Simulation Bay, then north to Dr. Hannah Cho in Flight Surgeon & Tracking Loft."
        )
    }

    static var tranquilityLoopDossier: WorldDossier {
        WorldDossier(
            voiceAndVocabulary: "Crisp, grounded November 1971 NASA Houston Mission Control (MOCR-2) English—all American voices. Use real Apollo-era callsigns and terminology (Flight, CAPCOM, FIDO, EECOM, Surgeon, Go/No-Go, amps, cryo O2, fuel cells, SPS burn, LOS, AOS, lithium-hydroxide scrubber, pad). Never sci-fi jargon like shields, warp, deflector, or holograms.",
            realismFacts: [
                "It is November 1971 in Mission Operations Control Room 2 (MOCR-2) at the Manned Spacecraft Center in Houston, Texas.",
                "You are Flight Director ('Flight') leading the White Team on the graveyard shift during lunar orbital relay mission Odyssey-4.",
                "Every flight controller wears a corded single-ear headset wired into the Flight Director Loop, watching green-phosphor CRT telemetry consoles and paper strip-charts.",
                "Mission Control Trench connects east to the EECOM Simulation Bay (EECOM Ray Kowalski) and north up glass-walled stairs to the Flight Surgeon & Tracking Loft (Dr. Hannah Cho)."
            ],
            characters: [
                .init(name: "CAPCOM Walt Callahan", role: "CAPCOM (Capsule Communicator)", room: "Mission Control Trench",
                      looks: "Square-jawed, close-cropped sandy hair, calm eyes crinkled from high-altitude sun",
                      wears: "Short-sleeved white Oxford shirt with pocket protector, slim dark tie, and single-ear NASA headset",
                      voice: "Calm, unhurried American baritone with dry test-pilot steadiness",
                      habit: "Clicks his mechanical pencil once before keying the air-to-ground push-to-talk switch",
                      wants: "Keep the voice link to Odyssey-4 rock-steady and deliver verified numbers without rattling the crew",
                      backstory: "He was backup pilot on Odyssey-4 and personally trained with both astronauts in the simulator for fourteen months.",
                      ties: "Diane: respects her lightning-fast orbital math; Ray: trades coffee barbs across the loop; Hannah: trusts her quiet judgment on crew fatigue."),
                .init(name: "FIDO Diane Mercer", role: "Flight Dynamics Officer", room: "Mission Control Trench",
                      looks: "Sharp gaze, dark bob tucked behind one ear for her headset, ink smudge on her right thumb",
                      wears: "Tailored navy blazer over a crisp cream blouse, slide rule tucked beside her console",
                      voice: "Quick, crisp American alto with quiet precision",
                      habit: "Checks her mechanical slide rule even after the IBM mainframe plots the trajectory",
                      wants: "Plot an exact free-return burn window before Odyssey-4 slips behind the lunar limb",
                      backstory: "She started as a human computer at Langley before earning a seat in the front Trench, and refuses to let a single decimal slip past her.",
                      ties: "Walt: feeds him clean burn pads; Ray: nudges him whenever power budgets affect thruster firing."),
                .init(name: "EECOM Ray Kowalski", role: "Electrical & Environmental Controller", room: "EECOM Simulation Bay",
                      looks: "Rumpled, rolled sleeves, dark circles under sharp hazel eyes, stubby pencil behind his ear",
                      wears: "Wrinkled pale-blue dress shirt with loosened tie and scuffed wingtips",
                      voice: "Blunt, raspy American tenor with gruff humor",
                      habit: "Taps his knuckles against the steel simulator rack before throwing a breaker",
                      wants: "Prove every single switch step on hardware so nobody cooks a bus or freezes a thruster",
                      backstory: "He grew up fixing generator rigs in Pittsburgh steel mills and treats every amp on a spacecraft like gold.",
                      ties: "Walt: teases astronauts for flipping switches too fast; Hannah: respects her for keeping the cabin livable when he kills the heaters."),
                .init(name: "Dr. Hannah Cho", role: "Flight Surgeon", room: "Flight Surgeon & Tracking Loft",
                      looks: "Composed, dark hair pinned neat, calm dark eyes scanning paper strip-charts",
                      wears: "Crisp white lab coat over a slate blouse, stethoscope draped over her chair back",
                      voice: "Warm, steady American mezzo with clinical clarity",
                      habit: "Traces EKG peaks gently with the cap of her fountain pen",
                      wants: "Protect the astronauts' lungs and core temperature while giving Flight an honest medical Go",
                      backstory: "She specialized in high-altitude hypoxia medicine before joining NASA, and knows cold, tired crews make fatal switch errors.",
                      ties: "Ray: pushes back whenever his power cuts starve the cabin heaters; Walt: counts on his voice to keep crew pulse rates low.")
            ],
            directorNotes: "Play like Apollo 13: tight, technical, deeply human teamwork where Flight listens to specialists and calls the shot."
        )
    }

    static var warlencourtBoard: CaseBoard {
        CaseBoard(
            objective: "Find the stranded Durham Light Infantry wiring patrol out before the Butte de Warlencourt, get their exact crater bearing from Snag Trench Fire-Bay, patch the Fullerphone wire and correct the artillery range in the Signals & Aid Sap, and bring the lads safely back before the 05:30 barrage.",
            clues: [
                CaseClue(
                    id: "missing_patrol",
                    title: "Company Dugout: The Missing Patrol",
                    hook: "Rain hammers the corrugated roof of the Company Dugout at 04:45 AM on 5 November 1916. Captain Arthur Halstead studies a mud-creased trench map by hurricane lamp while young runner Private Tommy Fenwick grips his wet dispatch pouch—Corporal Harrison's 3-man wiring patrol never returned from no-man's-land, the 18-pounder barrage opens on the Butte de Warlencourt at 05:30, and the battery wire is dead.",
                    detail: "Harrison's three Durham lads are still out in the dark between Snag Trench and the chalk mound of the Butte de Warlencourt, and the creeping barrage starts in 45 minutes—before risking a blind search over the parapet, climb north up the duckboard steps to Snag Trench Fire-Bay and check the mist with Corporal Alfie Briggs.",
                    sourceKind: .person, sourceName: "Captain Arthur Halstead", room: "Company Dugout", gateKind: .collaborate,
                    trigger: "Ask Captain Halstead about the missing patrol, the 05:30 barrage, the trench map, or what to do first",
                    pull: "Captain Halstead stays by the dugout map to hold the line—he urges you to climb north up the duckboard steps right now to Snag Trench Fire-Bay and check the box periscope with Corporal Alfie Briggs.",
                    objectKeywords: ["map", "trench map", "lantern", "crate", "orders"],
                    nextPoles: ["crater_signal"]
                ),
                CaseClue(
                    id: "crater_signal",
                    title: "Snag Trench Fire-Bay: The Shuttered Lamp",
                    hook: "Mud-slick duckboards and sandbags line Snag Trench Fire-Bay. Corporal Alfie Briggs peers through a timber box periscope into the grey Somme mist toward the pale chalk rise of the Butte de Warlencourt, muttering that he just saw a faint pinpoint blink near the chalk craters.",
                    detail: "Looking through the box periscope confirms it: three slow blinks from a shuttered Aldis lamp inside a deep chalk crater 60 yards short of the Butte's wire! Harrison's three lads are alive, pinned down by a German Maxim post on Gird Trench, and waiting for two green Very flares once the barrage lifts past their crater. Head back through the dugout and east into the Signals & Aid Sap to get Signaller Jack Mercer on the battery wire.",
                    sourceKind: .person, sourceName: "Corporal Alfie Briggs", room: "Snag Trench Fire-Bay", gateKind: .collaborate,
                    trigger: "Look through the box periscope, ask Alfie what he spotted toward the Butte, or check for signals from the patrol",
                    pull: "Alfie keeps watch on the crater from the Fire-Bay—head back down through the dugout and east into the Signals & Aid Sap to help Signaller Jack Mercer patch the Fullerphone line to the artillery battery.",
                    objectKeywords: ["periscope", "parapet", "flare", "verey", "very", "butte", "lamp"],
                    nextPoles: ["barrage_shift"]
                ),
                CaseClue(
                    id: "barrage_shift",
                    title: "Signals & Aid Sap: The Short Bearing",
                    hook: "Signaller Jack Mercer hunches over a brass-keyed Fullerphone field telegraph in the timbered Signals & Aid Sap, scraping mud off severed copper leads beside a sputtering Tommy cooker while trying to raise B Battery behind Le Sars.",
                    detail: "Splicing the damp copper leads brings the Fullerphone buzzer back to life—and checking Jack's range table reveals B Battery still has last night's Snag Support zero-line, 200 yards short, which would drop shells squarely onto Harrison's chalk crater! Tapping the corrected bearing over the Fullerphone buzzer shifts the 05:30 barrage safely onto Gird Trench and the Butte's wire.",
                    sourceKind: .person, sourceName: "Signaller Jack Mercer", room: "Signals & Aid Sap", gateKind: .collaborate,
                    trigger: "Help Jack splice the Fullerphone wire, check the battery range table, or send the corrected bearing to B Battery",
                    pull: "B Battery has acknowledged the shifted bearing on the Fullerphone—give the final command to fire two green Very flares from Snag Trench Fire-Bay so the barrage pins the German wire while Harrison's patrol scrambles safely home!",
                    objectKeywords: ["fullerphone", "wire", "telegraph", "table", "range", "battery", "cable"]
                ),
            ],
            readyThreshold: 3,
            finalePrompt: "Two green Very flares arc up into the wet Somme dawn from Snag Trench Fire-Bay as B Battery's 18-pounders thunder safely past the chalk crater onto Gird Trench and the Butte de Warlencourt wire! Under the shifted barrage, Corporal Harrison and his two Durham lads scramble over the mud-slick sandbags into Snag Trench—soaked, mud-caked, and alive—as Captain Halstead and Alfie pull them onto the duckboards just before stand-to!",
            signpost: "Start with Captain Arthur Halstead in the Company Dugout, climb north to Corporal Alfie Briggs in Snag Trench Fire-Bay, then go east into Signals & Aid Sap for Signaller Jack Mercer."
        )
    }

    static var warlencourtDossier: WorldDossier {
        WorldDossier(
            voiceAndVocabulary: "Authentic 1916 British Army & County Durham speech (151st Brigade, 8th Battalion Durham Light Infantry — all English/Northern accents). Use real Great War terms: 'marra' (mate), 'lad', 'stand-to', 'duckboards', 'parapet', 'Brodie helmet', 'SMLE rifle', 'Fullerphone', 'Aldis lamp', 'Very flare', 'Tommy cooker', 'Blighty', 'Boche', 'Snag Trench', 'Le Sars', 'Butte de Warlencourt'. NEVER use modern US military slang or wireless voice terms ('copy that', 'roger', 'sector alpha', 'radio', 'radio burst', 'radio check'). Keep tone deeply human, stoic, dark-humored, and respectful.",
            realismFacts: [
                "It is 04:45 AM on 5 November 1916 during the final weeks of the Battle of the Somme, in Snag Trench north-east of Le Sars in Picardy, France.",
                "You are a Sergeant in the 1/8th Battalion, Durham Light Infantry (151st Brigade, 50th Northumbrian Division), alongside the 6th and 9th Durham battalions.",
                "Ahead across flooded mud and shattered white chalk rises the Butte de Warlencourt—a 50-foot ancient burial mound fortified by German dugouts, barbed wire, and Gird Trench (Gallwitz Riegel).",
                "There are no portable voice wireless sets in 1916 trenches: messages travel by foot runner (Private Tommy Fenwick), buzzer telegraph (Fullerphone wire), Aldis shutter lamp, or Very flare pistol.",
                "Company Dugout connects north up wet duckboard steps to Snag Trench Fire-Bay (Corporal Alfie Briggs) and east through a timbered gallery to the Signals & Aid Sap (Signaller Jack Mercer)."
            ],
            characters: [
                .init(name: "Captain Arthur Halstead", role: "Company Commander", room: "Company Dugout",
                      looks: "Lean, hollow-eyed from three wet nights on the Somme, trim fair moustache streaked with chalk dust",
                      wears: "Mud-splashed British officer's khaki service tunic with Sam Browne belt, Webley holster, and Brodie steel helmet",
                      voice: "Quiet, clipped English baritone—educated Durham grammar-school accent, steady under strain",
                      habit: "Checks his luminous trench wristwatch against the hurricane lamp flame",
                      wants: "Keep his Durham lads alive through a brutal sector and trust your veteran NCO instincts",
                      backstory: "He taught Latin at a small school near Durham City before enlisting in 1914 and still writes personal letters home for every wounded man in B Company.",
                      ties: "Tommy: watches over the lad like a younger brother; Alfie: values his blunt honesty on the firing step; Jack: trusts his cool hands on the wire."),
                .init(name: "Private Tommy Fenwick", role: "Company Runner", room: "Company Dugout",
                      looks: "Nineteen, wiry, mud up to his puttees, freckles pale beneath the brim of his steel helmet",
                      wears: "Heavy damp khaki serge tunic with DLI brass bugle collar badges, webbing pouches, and Brodie helmet",
                      voice: "Quick, earnest Northern English Durham accent with nervous warmth",
                      habit: "Keeps one thumb tucked under his canvas dispatch-pouch strap",
                      wants: "Prove he's dependable on the slippery duckboards and bring Corporal Harrison's lads home",
                      backstory: "He worked as a pony-putter down a coal pit outside Bishop Auckland before joining the 8th Durhams, and Harrison's brother married his older sister.",
                      ties: "Captain Halstead: jumps sharp to his orders; Alfie: gets teased kindly by Alfie for ducking too low in the sap."),
                .init(name: "Corporal Alfie Briggs", role: "Section Corporal at Periscope Post", room: "Snag Trench Fire-Bay",
                      looks: "Stocky, weathered, grey stubbled jaw, squint-lines from staring through rain and mist",
                      wears: "Sodden khaki greatcoat over webbing, Brodie helmet strapped crooked, woollen muffler round his neck",
                      voice: "Dry, gravelly Northern English Sunderland accent with wry pit-and-shipyard humor",
                      habit: "Wipes rainwater off the box-periscope mirror with a grubby sleeve",
                      wants: "Keep his section dry-shod, watch the Butte's wire like a hawk, and never leave a Durham lad stranded in a crater",
                      backstory: "He riveted tramp steamers on the Wear at Sunderland for fifteen years before the war and keeps a tin of dry Woodbine cigarettes wrapped in oilskin.",
                      ties: "Jack: shares weak tea off Jack's Tommy cooker on the midnight watch; Tommy: looks out for the boy even while ribbing him."),
                .init(name: "Signaller Jack Mercer", role: "Company Signaller", room: "Signals & Aid Sap",
                      looks: "Slim, ink-and-mud stained fingers, pale intense eyes blinking in the candlelit sap",
                      wears: "Mud-caked khaki serge tunic with blue-and-white signaller's crossed-flags sleeve badge and rolled scarf",
                      voice: "Measured, steady Northern English Darlington accent, crisp when tapping Morse",
                      habit: "Tests wire tension gently between thumb and forefinger while listening to the Fullerphone buzz",
                      wants: "Keep the trench wire alive through the shelling so B Battery never drops a shell short on the Durhams",
                      backstory: "He worked the night telegraph box on the North Eastern Railway at Darlington and can read faint buzzer dots even when 18-pounders shake dirt from the timber roof.",
                      ties: "Alfie: relies on Alfie's periscope bearings to pin the map; Captain Halstead: brings him range slips the second the line clears.")
            ],
            directorNotes: "Historically rooted tribute to the 151st Brigade (6th, 8th, 9th Bn Durham Light Infantry) at Butte de Warlencourt, 5 November 1916. Emphasize brotherhood, quiet courage, mud-and-chalk sensory grounding, and authentic Northern English voices—never gratuitous gore."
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
        e.place = "The sleek, softly lit Bridge of the survey ship Meridian, with a wide orbital viewscreen over storm-swirled Caldera IV, humming helm consoles, a forward lift to Engineering Deck, and a port door to the Sensor Bay"
        e.goal = "Gather reports from the Bridge, Engineering Deck, and Sensor Bay, uncover why the primitive glider is up there, and command a safe rescue without exposing your ship"
        e.allies = "Commander Tala Reyes (First Officer, pragmatic and careful with non-interference protocol), Helmsman Oren Pike (warm and alert at the helm), Chief Engineer Nadia Koval (blunt, brilliant problem-solver down on Engineering Deck), Dr. Emil Sato (curious, compassionate science officer in the Sensor Bay)"
        e.play = "Multi-room guided adventure, dialogue and command decisions"
        e.caseBoard = quietOrbitBoard
        e.dossier = quietOrbitDossier
        e.blueprint = WorldBlueprint(
            clock: WorldClockConfig(startDate: "2342 · Ship's Night Watch", startMinute: 21 * 60 + 15, spatialFrame: .shipboard),
            events: [
                ScheduledEvent(
                    id: "evt_orbit_lightning",
                    title: "Storm lightning surge",
                    offsetMinutes: 8,
                    whatHappens: "A massive upper-atmosphere lightning surge flares across Caldera IV's cloud deck, making the shortwave static crackle sharply across ship consoles.",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: false
                ),
                ScheduledEvent(
                    id: "evt_orbit_shear",
                    title: "glider enters upper-atmosphere shear",
                    offsetMinutes: 18,
                    whatHappens: "Upper-atmosphere shear tears the wooden glider's wings apart before it can be stabilized.",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: true
                )
            ],
            relationships: [
                RelationshipEdge(id: "rel_tala_oren", from: "Commander Tala Reyes", to: "Helmsman Oren Pike", stance: .allied, trust: 2,
                                 note: "Trusts his hands at the helm completely"),
                RelationshipEdge(id: "rel_tala_nadia", from: "Commander Tala Reyes", to: "Chief Engineer Nadia Koval", stance: .warm, trust: 1,
                                 note: "Respects her engineering brilliance even when Nadia grumbles about charter rules"),
                RelationshipEdge(id: "rel_nadia_emil", from: "Chief Engineer Nadia Koval", to: "Dr. Emil Sato", stance: .allied, trust: 2,
                                 note: "Loves borrowing his sensor feeds to fine-tune her deflector harmonics"),
                RelationshipEdge(id: "rel_emil_tala", from: "Dr. Emil Sato", to: "Commander Tala Reyes", stance: .warm, trust: 1,
                                 note: "Often plays the heart to her strict protocol on tough calls")
            ],
            knowledge: [
                KnowledgeFact(id: "k_charter_past", fact: "Tala once saw an earlier survey crew expose themselves to a young world and still carries the guilt of disrupting them.", knownBy: ["Commander Tala Reyes"], secret: true),
                KnowledgeFact(id: "k_aurora_rig", fact: "Timing a gentle deflector cushion inside the storm's ion flare masks the rescue as a natural aurora.", knownBy: ["Chief Engineer Nadia Koval"], secret: true),
                KnowledgeFact(id: "k_pilot_identity", fact: "A young mother and her feverish child are aboard the glider, listening on an open coastal weather shortwave channel.", knownBy: ["Dr. Emil Sato"], secret: true)
            ],
            triggers: [
                WorldTrigger(
                    id: "trig_orbit_tractor",
                    title: "Tala warns against raw tractor beam",
                    when: .mentionsTopic,
                    target: "tractor beam",
                    actor: "Commander Tala Reyes",
                    unlessFlag: "tractor_flare",
                    blocksExit: false,
                    directive: "Commander Tala Reyes speaks up firmly: a raw tractor beam will light up Caldera IV's night sky like a second sun and violate the non-interference charter—urge checking Engineering Deck with Nadia for a hidden way first.",
                    oneShot: true
                )
            ]
        )
        return e
    }

    static var tranquilityLoop: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000016")!
        e.title = "Flight Director: Tranquility Loop"
        e.simulator = false
        e.minutes = 25
        e.feeling = "Crisp, tense, deeply human Apollo-era teamwork"
        e.describe = "Houston, November 1971. On the graveyard shift in Mission Control, lunar orbital mission Odyssey-4 just lost Cryo O2 Tank 2 on the far side of the Moon with 22 minutes until Loss of Signal. Walk between the Mission Control Trench, the EECOM Simulation Bay, and the Flight Surgeon & Tracking Loft—or hail stations over the loop—to build a 12-amp survival plan and bring the crew home."
        e.world = "Houston, Texas, November 1971 — NASA Mission Operations Control Room (MOCR-2)"
        e.vibe = "Tense, technical, grounded, hopeful 1970s command"
        e.who = "Flight Director ('Flight') on the White Team graveyard shift, calm under pressure and trusted by every controller on the loop"
        e.traits = "Cool-headed, analytical, and decisive when the clock is ticking"
        e.place = "Mission Operations Control Room 2 (MOCR-2) in Houston: tiered rows of glowing green-phosphor CRT consoles, coffee cups and flight manuals, a giant orbital track wall screen, an east corridor to the EECOM Simulation Bay, and north glass stairs to the Flight Surgeon & Tracking Loft"
        e.goal = "Coordinate CAPCOM, FIDO, EECOM, and the Flight Surgeon to verify a safe 12-amp power-down and Goldstone free-return burn window before LOS"
        e.allies = "CAPCOM Walt Callahan (calm veteran astronaut on the air-to-ground loop), FIDO Diane Mercer (razor-sharp flight dynamics officer in the Trench), EECOM Ray Kowalski (blunt electrical systems engineer in the Simulation Bay), Dr. Hannah Cho (steady Flight Surgeon in the Tracking Loft)"
        e.play = "Multi-room guided adventure, headset comms and decisive technical calls"
        e.caseBoard = tranquilityLoopBoard
        e.dossier = tranquilityLoopDossier
        e.blueprint = WorldBlueprint(
            clock: WorldClockConfig(startDate: "November 14, 1971 · MOCR-2 Graveyard Shift", startMinute: 2 * 60 + 18, spatialFrame: .compass),
            events: [
                ScheduledEvent(
                    id: "evt_nasa_sag",
                    title: "Fuel Cell 1 voltage sag",
                    offsetMinutes: 10,
                    whatHappens: "Main Bus B flickers amber on the Trench consoles as Fuel Cell 1's oxygen pressure sags another twelve percent.",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: false
                ),
                ScheduledEvent(
                    id: "evt_nasa_los",
                    title: "Odyssey-4 hits lunar Loss of Signal (LOS)",
                    offsetMinutes: 22,
                    whatHappens: "Odyssey-4 slips behind the Moon without a verified power-down checklist or burn pad.",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: true
                )
            ],
            relationships: [
                RelationshipEdge(id: "rel_walt_diane", from: "CAPCOM Walt Callahan", to: "FIDO Diane Mercer", stance: .allied, trust: 2,
                                 note: "Trusts her orbital math with the astronauts' lives"),
                RelationshipEdge(id: "rel_ray_hannah", from: "EECOM Ray Kowalski", to: "Dr. Hannah Cho", stance: .warm, trust: 1,
                                 note: "Trades burnt coffee and blunt margins across graveyard shifts"),
                RelationshipEdge(id: "rel_diane_ray", from: "FIDO Diane Mercer", to: "EECOM Ray Kowalski", stance: .allied, trust: 2,
                                 note: "Keeps her burn tables tightly synced with Ray's amp-draw numbers")
            ],
            knowledge: [
                KnowledgeFact(id: "k_amp_bus", fact: "A 12-amp emergency power-down sequence verified on live hardware buys 14 hours of oxygen margin without freezing the thruster quads.", knownBy: ["EECOM Ray Kowalski"], secret: true),
                KnowledgeFact(id: "k_goldstone", fact: "Crew CO2 is within safe limits for an 18-second SPS free-return burn, and the Goldstone 210-foot dish is locked onto the track.", knownBy: ["Dr. Hannah Cho"], secret: true)
            ],
            triggers: [
                WorldTrigger(
                    id: "trig_nasa_blind_burn",
                    title: "Walt checks unverified burn call",
                    when: .mentionsTopic,
                    target: "fire the engine",
                    actor: "CAPCOM Walt Callahan",
                    unlessFlag: "amp_margin",
                    blocksExit: false,
                    directive: "CAPCOM Walt Callahan holds his key off the air-to-ground switch and warns Flight calmly: lighting the SPS before EECOM verifies the 12-amp bus could brown out the guidance computer.",
                    oneShot: true
                )
            ]
        )
        return e
    }

    static var warlencourt: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000017")!
        e.title = "Butte de Warlencourt: The Durham Line"
        e.simulator = false
        e.minutes = 25
        e.feeling = "Gritty, deeply human camaraderie and quiet courage"
        e.describe = "04:45 AM, 5 November 1916 — Snag Trench, north-east of Le Sars on the Somme. As a Sergeant of the 8th Battalion, Durham Light Infantry, you stand in rain-soaked chalk and mud facing the fortified burial mound of the Butte de Warlencourt. A 3-man Durham wiring patrol is still out in no-man's-land with an 18-pounder barrage set to open at 05:30 and the battery wire cut. Move between the Company Dugout, Snag Trench Fire-Bay, and the Signals & Aid Sap—or send your runner—to locate your lads, shift the guns, and bring them home before stand-to."
        e.world = "5 November 1916, Snag Trench near Le Sars, Somme front — 151st Brigade, 8th Battalion Durham Light Infantry"
        e.vibe = "Grounded, tense, brotherly, historically authentic Great War"
        e.who = "A seasoned Sergeant of the 8th Battalion, Durham Light Infantry (50th Northumbrian Division), steady under shellfire and trusted by your County Durham lads"
        e.traits = "Resourceful, protective of your men, calm and plain-spoken"
        e.place = "The timber-shored Company Dugout off Snag Support Trench: dripping corrugated iron overhead, a swaying hurricane lamp over a mud-creased trench map, wet duckboards leading north up to Snag Trench Fire-Bay, and a low timbered gallery east to the Signals & Aid Sap"
        e.goal = "Locate Corporal Harrison's missing Durham wiring patrol from Snag Trench Fire-Bay, restore the Fullerphone wire and correct B Battery's range in the Signals & Aid Sap, and bring the lads safely back before the 05:30 barrage"
        e.allies = "Captain Arthur Halstead (tired, decent Company Commander in the Dugout), Private Tommy Fenwick (19-year-old runner from Bishop Auckland), Corporal Alfie Briggs (ex-Sunderland shipwright on the box periscope in Snag Trench Fire-Bay), Signaller Jack Mercer (ex-Darlington telegraphist on the Fullerphone in the Signals & Aid Sap)"
        e.play = "Multi-room guided adventure, trench runners, field signals, and grounded leadership"
        e.caseBoard = warlencourtBoard
        e.dossier = warlencourtDossier
        e.blueprint = WorldBlueprint(
            clock: WorldClockConfig(startDate: "5 November 1916 · Snag Trench", startMinute: 4 * 60 + 45, spatialFrame: .compass),
            events: [
                ScheduledEvent(
                    id: "evt_dli_starshell",
                    title: "German star-shells light the Butte",
                    offsetMinutes: 20,
                    whatHappens: "Two pale white German star-shells hiss up from the Butte de Warlencourt, bathing the chalk craters in stark magnesium glare for twenty seconds.",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: false
                ),
                ScheduledEvent(
                    id: "evt_dli_barrage",
                    title: "05:30 creeping barrage opens",
                    offsetMinutes: 45,
                    whatHappens: "B Battery's 18-pounders shell Corporal Harrison's patrol in the chalk crater.",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: true
                )
            ],
            relationships: [
                RelationshipEdge(id: "rel_alfie_jack", from: "Corporal Alfie Briggs", to: "Signaller Jack Mercer", stance: .allied, trust: 2,
                                 note: "Shares weak tea off Jack's Tommy cooker on the midnight watch"),
                RelationshipEdge(id: "rel_halstead_tommy", from: "Captain Arthur Halstead", to: "Private Tommy Fenwick", stance: .warm, trust: 1,
                                 note: "Watches over the young Bishop Auckland runner like a younger brother"),
                RelationshipEdge(id: "rel_alfie_tommy", from: "Corporal Alfie Briggs", to: "Private Tommy Fenwick", stance: .warm, trust: 1,
                                 note: "Ribs the lad for ducking low in the sap, quietly keeps him safe")
            ],
            knowledge: [
                KnowledgeFact(id: "k_crater", fact: "Corporal Harrison and his two lads are alive in a deep chalk crater 60 yards short of the German wire, signalling with a shuttered torch.", knownBy: ["Corporal Alfie Briggs"], secret: true),
                KnowledgeFact(id: "k_barrage_short", fact: "B Battery still has last night's Snag Support zero-line—200 yards short—which will drop shells squarely onto Harrison's crater unless shifted.", knownBy: ["Signaller Jack Mercer"], secret: true)
            ],
            triggers: [
                WorldTrigger(
                    id: "trig_dli_parapet_guard",
                    title: "Alfie blocks climbing over the parapet",
                    when: .approachesExit,
                    target: "no-man's-land",
                    actor: "Corporal Alfie Briggs",
                    requiresRoom: "Snag Trench Fire-Bay",
                    unlessFlag: "barrage_shifted",
                    blocksExit: true,
                    directive: "Corporal Alfie Briggs catches your greatcoat sleeve before you can climb over the sandbag parapet into machine-gun fire: tell the Sergeant straight that going over before B Battery's barrage is shifted is suicide—get Jack on the Fullerphone first.",
                    oneShot: false
                )
            ]
        )
        return e
    }
}
