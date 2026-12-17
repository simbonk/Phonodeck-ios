import Foundation

/// Curated experiences offered in the set-up. Each is an `Experience`, the same format people
/// can export and share.
enum CuratedExperiences {
    static let all: [Experience] = [firstLightHalcyon, quietOrbit, tranquilityLoop, warlencourt, speakeasy, leftBankBookshop, civilWarPark, victorianLondon]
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
            signpost: "Start with Commander Tala Reyes on The Bridge, then head to Engineering Deck (forward lift) for Nadia, then Sensor Bay (port door) for Emil.",
            allowEarlyOverride: true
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
                    pull: "Stay here at the simulator board piping the 12-amp checklist to the Trench—send Flight up to Dr. Hannah Cho in the Flight Surgeon & Tracking Loft (back via the Trench, north stairs) to verify crew CO2 margins and the Goldstone AOS burn window.",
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
            signpost: "Start with CAPCOM Walt Callahan in Mission Control Trench, head east to EECOM Ray Kowalski in EECOM Simulation Bay, then north to Dr. Hannah Cho in Flight Surgeon & Tracking Loft.",
            allowEarlyOverride: true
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
                    pull: "Hold the line here by the dugout map—urge the Sergeant to climb north up the duckboard steps right now to Snag Trench Fire-Bay and check the box periscope with Corporal Alfie Briggs.",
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
                    pull: "Keep watch on the crater here from the Fire-Bay—send the Sergeant back down through the dugout and east into the Signals & Aid Sap to help Signaller Jack Mercer patch the Fullerphone line to the artillery battery.",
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
            signpost: "Start with Captain Arthur Halstead in the Company Dugout, climb north to Corporal Alfie Briggs in Snag Trench Fire-Bay, then go east into Signals & Aid Sap for Signaller Jack Mercer.",
            allowEarlyOverride: true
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

    // MARK: - First Light on the Halcyon (Signature Guided Adventure)

    static var firstLightHalcyonBoard: CaseBoard {
        CaseBoard(
            objective: "On the eve of the Halcyon's maiden voyage, tour your new ship beside Commander Vesper Hale and, before orbital dawn, choose with her the words for the blank line on the dedication plaque.",
            clues: [
                CaseClue(
                    id: "pole_1",
                    title: "Main Bridge: The Blank Line",
                    hook: "The brushed-silver dedication plaque on the aft bulkhead gives the ship's name, registry and builders, but the line where the motto belongs is empty. A few steps away stands the captain's chair, which nobody has ever sat in.",
                    detail: "Vesper explains that Fleet Command leaves the motto to the commissioning captain and first officer. Then she quietly admits that she walked every deck last night and learned all 1,012 names, children included, because she wanted to know who the words would be for. Brandt shyly confirms it: he passed her on Deck 8 at 0300, and she was speaking softly to an empty corridor.",
                    sourceKind: .object,
                    sourceName: "dedication plaque",
                    room: "Main Bridge",
                    gateKind: .collaborate,
                    trigger: "Read the plaque aloud and ask Vesper why the motto line is blank, or take the captain's chair for the first time and ask her what she did with her first night aboard.",
                    pull: "The dedication motto waits until the end of the tour in the Forward Lounge—you need to meet the ship and her crew first before choosing those words. Right now Chief Mensah has kept the star-drive core at standby all evening so the captain can order its first full-power intermix; the starboard deck lift runs down to Main Engineering.",
                    objectKeywords: ["plaque", "dedication", "motto", "chair", "blank"],
                    nextPoles: ["pole_2"]
                ),
                CaseClue(
                    id: "pole_2",
                    title: "Main Engineering: The First Heartbeat",
                    hook: "The star-drive core glows a dim, patient standby blue. Chief Mensah stands at the master systems display with his thumb over the intermix control, waiting for the captain's word, and keeps a careful distance from Vesper.",
                    detail: "The core blooms from pale standby into a deep, pulsing blue, and the deck begins to hum underfoot like a heartbeat while Seta murmurs her blessing. Mensah admits he has never known whether to call a core a machine or the ship's heart, says he feels the same uncertainty about Vesper, and apologizes for it. Vesper watches the light climb the core and asks you softly: 'Captain, when did you first know you were alive?'",
                    sourceKind: .person,
                    sourceName: "Lieutenant Commander Kofi Mensah",
                    room: "Main Engineering",
                    gateKind: .collaborate,
                    trigger: "Order the first full-power intermix, or invite Vesper to give the order alongside you, and ask Mensah honestly what he sees when he looks at her.",
                    pull: "She does not want to hear the answer among the consoles. The Forward Lounge on Deck 10 is closed until launch and faces Mars, and she wants to show it to you before orbital dawn at 2230. The forward-starboard deck lift goes straight there.",
                    objectKeywords: ["core", "intermix", "ignition", "display", "panel", "power"],
                    nextPoles: ["pole_3"]
                ),
                CaseClue(
                    id: "pole_3",
                    title: "Forward Lounge: The Sealed Message",
                    hook: "The Forward Lounge is dim and almost empty, and Mars fills the long forward windows. Beside an uncorked bottle on the bar, a small sealed memory crystal rests on a folded napkin: something Vesper left in Abel's keeping last night.",
                    detail: "Vesper tells you about Dr. Miriam Hale, who built her, taught her to name her own feelings and died two years ago. The crystal holds Hale's last message, sealed with a single instruction: open it when you have found somewhere you belong. Vesper says she thinks she has, and asks whether you will stay with her while she listens.",
                    sourceKind: .item,
                    sourceName: "sealed memory crystal",
                    room: "Forward Lounge",
                    gateKind: .collaborate,
                    trigger: "Ask Vesper about the sealed memory crystal (or what Abel was keeping for her), inspect or touch the crystal, or answer her question about when you first knew you were alive.",
                    pull: "Play the message together at the window table for two as dawn gathers on the rim of Mars, then find the words for the blank line on the plaque.",
                    objectKeywords: ["crystal", "memory", "chip", "message", "napkin", "bar"],
                    nextPoles: []
                )
            ],
            readyThreshold: 3,
            finalePrompt: "Mars turns beneath the forward windows and the sun clears its rim. Vesper plays Dr. Hale's message, and her creator's warm, tired voice tells her that being alive was never a matter of having a heartbeat; it is about what you choose to keep faith with. Vesper turns to you with gold eyes bright in a way she cannot explain, embracing the words you chose for the Halcyon's dedication plaque (or, if you have not yet spoken a motto, agreeing together on a quiet motto of faith and belonging) for 1,012 people and one android who has finally stopped counting the minutes. Confirm the chosen motto aloud as the Halcyon's own—NEVER re-ask what words to carry if the player already spoke them. Orbital dawn floods the Forward Lounge with copper and gold while you sit with it together: quiet, hopeful, home.",
            signpost: "Start at the dedication plaque on the Main Bridge with Vesper. In Main Engineering, Chief Mensah is holding the star-drive core at standby until you give the order. The tour ends in the Forward Lounge, closed and quiet above Mars, where Abel Fontaine is keeping something for Vesper.",
            allowEarlyOverride: false
        )
    }

    static var firstLightHalcyonDossier: WorldDossier {
        WorldDossier(
            voiceAndVocabulary: "24th-century deep-space Fleet speech: courteous, precise and warm. Officers always address the player as 'Captain', and shipboard words (intermix, glass-ribbon panel, data slate, deck, deck lift, forward/aft/port/starboard) come up lightly and naturally. Vesper speaks with exact, unhurried android clarity and avoids contractions until something genuinely moves her; then one slips out.",
            realismFacts: [
                "The ESV Halcyon (HS-75220) is a newly built Horizon-class deep-space explorer docked at Ares Orbital Yards in Mars orbit. She leaves on her shakedown cruise at 0800 tomorrow.",
                "1,012 crew and family members are assigned aboard, 41 of them children. With launch hours away the ship runs a reduced evening watch, and the Forward Lounge on Deck 10 stays officially closed until she is underway.",
                "Commander Vesper Hale is a synthetic Fleet officer—an android with pale porcelain-white skin, silver-white hair and luminous gold eyes. She does not sleep, eat or breathe, though she can taste, and she was built with an adaptive emotional lattice that she is still learning to read.",
                "Fleet duty uniforms are tailored deep charcoal and slate-navy with division piping and metallic rank pips worn on the shoulders.",
                "Room connections: the Main Bridge's starboard deck lift runs down to Main Engineering. Main Engineering's forward-port deck lift goes back up to the Main Bridge, and its forward-starboard deck lift rises to the Forward Lounge. The Forward Lounge's aft deck lift returns to Main Engineering.",
                "The dedication plaque on the bridge's aft bulkhead lists the ship's name, registry and Ares Orbital Yards builders. One line is left blank for a motto, which the commissioning captain and first officer choose before launch.",
                "Tradition gives the captain the order for a new star-drive core's first full-power intermix. Until then the core idles at a pale standby glow.",
                "The Ship's Voice answers in every room when addressed as 'Ship' or 'Computer'.",
                "Tonight's orbital dawn, when the sun clears the rim of Mars as seen from the ship, comes at 2230 hours. The Forward Lounge's forward windows give the best view aboard."
            ],
            characters: [
                .init(
                    name: "Commander Vesper Hale",
                    role: "First Officer, ESV Halcyon (android)",
                    pronouns: "she/her",
                    room: "Main Bridge",
                    looks: "A tall, composed android woman in her mid-thirties with pale porcelain-white skin that catches the amber bridge light, close-cropped silver-white hair, and luminous gold eyes that brighten almost imperceptibly when she is moved. Her stillness between gestures makes her synthetic nature unmistakable.",
                    wears: "Immaculate deep charcoal-and-slate Fleet command tunic with crisp silver piping and three brushed-gold commander pips on the shoulders; a worn brass stylus that belonged to Dr. Hale is clipped at her collar",
                    voice: "Clear, gentle mezzo with exact, unhurried diction and no contractions until something genuinely moves her—then one slips out",
                    habit: "Tilts her head a few degrees and goes utterly still—neither blinking nor breathing—when something moves her, and touches the brass stylus at her collar when she thinks of Dr. Hale",
                    wants: "To walk beside the captain from room to room for the entire tour. She shares what she learned on her night walk, banters gently with the crew in every room, shows the captain orbital dawn from the Forward Lounge, and finds out at last whether she has found a place where she belongs.",
                    backstory: "Cyberneticist Dr. Miriam Hale built and activated her thirty-one years ago and raised her more like a daughter than a project; Vesper chose Hale's surname as her own. Dr. Hale died two years ago and left her a sealed final message, which she has never opened. She came aboard the Halcyon a day early and spent the night walking every deck, learning all 1,012 names.",
                    ties: "You: she requested this posting after reading your service record, and she walks at your side through the whole tour with quiet observations and wry asides. Lt. Brandt: fond of his nervous chatter. Ensign Nira Vane: they trade precise, dry exchanges as fellow logicians. Chief Mensah: she senses his unease and hopes to earn his trust. Abel Fontaine: she sat at his bar all last night and left something precious in his keeping."
                ),
                .init(
                    name: "Ship's Voice",
                    role: "ESV Halcyon main computer (shipwide voice interface)",
                    pronouns: "she/her",
                    room: "Every room",
                    omnipresent: true,
                    looks: "No physical form. A soft two-tone chirp and the brightening of the nearest glass-ribbon panel show when she is listening.",
                    wears: "Nothing; she is the ship's voice",
                    voice: "Crisp, calm, measured synthetic alto",
                    habit: "Chirps twice before every answer",
                    wants: "To serve the crew with exact, timely information",
                    backstory: "She was brought fully online three days ago. Tonight will be the first time she logs the ship's complement as complete.",
                    ties: "Commander Vesper Hale: the two exchanged diagnostics for much of last night, and she routes Vesper's requests with unusual promptness."
                ),
                .init(
                    name: "Lieutenant Teodor Brandt",
                    role: "Operations Officer",
                    pronouns: "he/him",
                    room: "Main Bridge",
                    looks: "A lanky man in his late twenties with freckles, an eager open face and sandy hair that keeps falling into his eyes",
                    wears: "Deep charcoal-and-navy operations tunic with burnished bronze piping and two metallic lieutenant pips on the shoulders, sleeves pushed slightly up",
                    voice: "Quick, earnest tenor that speeds up when he is nervous",
                    habit: "Drums two fingers on the edge of the ops console while diagnostics run",
                    wants: "To impress his new captain by finishing the final pre-launch diagnostic without a single fault",
                    backstory: "This is his first posting as a department head. His grandmother was a welder at these yards and helped lay the Halcyon's keel before she retired.",
                    ties: "Commander Hale: at 0300 he came upon her on Deck 8, speaking softly to an empty corridor, and he has not asked why. Ensign Vane: he is always trying to make her laugh and has never managed it."
                ),
                .init(
                    name: "Ensign Nira Vane",
                    role: "Helm Officer",
                    pronouns: "she/her",
                    room: "Main Bridge",
                    looks: "A composed young woman in her mid-twenties with sleek black hair cut in a precise blunt fringe, dark watchful eyes and crisp posture",
                    wears: "Deep charcoal-and-slate command tunic with crisp silver piping and a single ensign's pip on each shoulder",
                    voice: "Low, level contralto with exact, unhurried phrasing",
                    habit: "Steeples her fingers before answering any question she finds interesting",
                    wants: "To plot the most elegant departure vector Ares Orbital Yards has ever logged",
                    backstory: "She chose deep-space Fleet service over the Lunar Science Conservatory, a choice her father still calls impractical. In private she keeps a journal of things she finds beautiful.",
                    ties: "Lt. Brandt: she tolerates his jokes with what he insists is secret fondness. Commander Hale: she finds her the most interesting conversationalist aboard and has told her so."
                ),
                .init(
                    name: "Lieutenant Commander Kofi Mensah",
                    role: "Chief Engineer",
                    pronouns: "he/him",
                    room: "Main Engineering",
                    looks: "A broad, solidly built Ghanaian man in his fifties with a close-trimmed grey beard, reading glasses pushed up on his forehead and an old burn scar across the back of his left hand",
                    wears: "Deep charcoal-and-navy engineering tunic with burnished bronze piping, sleeves rolled, two full and one hollow lieutenant commander pips on the shoulders, and a hand scanner on his hip",
                    voice: "Deep, rolling, unhurried baritone with a teacher's patience",
                    habit: "Lays his palm flat on the nearest bulkhead as if he were feeling for a pulse",
                    wants: "For the captain to give the word for the star-drive core's first full-power intermix, as tradition demands, and to settle how he really feels about an android first officer",
                    backstory: "He has spent thirty years in engine rooms. A ship-core cascade failure on an earlier vessel nearly killed his crew, and he has never fully trusted thinking machines since, even though he talks to his engines like old friends.",
                    ties: "Commander Hale: she walked his engine room alone at 0400 and touched nothing, only listened, and that unsettles him more than tampering would have. Ensign Seta Liri: his protégée, whom he teases like a niece."
                ),
                .init(
                    name: "Ensign Seta Liri",
                    role: "Drive-Field Specialist",
                    pronouns: "she/her",
                    room: "Main Engineering",
                    looks: "A small, quick woman in her early twenties with dark curls pinned back, bright restless eyes and a tiny brass star-charm pinned inside her collar",
                    wears: "Deep charcoal-and-navy engineering tunic with burnished bronze piping, a single ensign's pip on each shoulder and a smudge of coolant on one cuff",
                    voice: "Bright, rapid alto that drops almost to a whisper when she talks about the core",
                    habit: "Murmurs an old spacer's blessing under her breath before any major systems change",
                    wants: "To watch the core come alive and remember every second of it",
                    backstory: "She grew up on a dim outer-belt rationing station where power and light were strictly metered. She joined the Fleet to be near the brightest thing she could find.",
                    ties: "Chief Mensah: she adores him and teases him right back. Commander Hale: she thinks the commander is the most alive person she has ever met, and she wants Mensah to see it too."
                ),
                .init(
                    name: "Abel Fontaine",
                    role: "Forward Lounge Host (civilian)",
                    pronouns: "he/him",
                    room: "Forward Lounge",
                    looks: "A silver-haired Québécois man in his seventies with deep laugh lines, a slight stoop and large weathered hands",
                    wears: "Charcoal waistcoat over a soft collarless shirt, sleeves gartered, a linen bar towel over one shoulder",
                    voice: "Warm, gravelly baritone with a soft French-Canadian lilt",
                    habit: "Slowly polishes the same glass while he listens and sets it down only when he has something important to say",
                    wants: "To close up for the night once he has seen the commander come back with the someone she was waiting for",
                    backstory: "He cooked aboard long-haul merchant freighters for forty years. After his wife died he took the Forward Lounge post, because a ship full of families felt like the nearest thing to a home.",
                    ties: "Commander Hale: she sat at his bar all last night asking how humans know when they are home. He told her she would know when she stopped counting the minutes. She left a sealed memory crystal with him 'until I return with someone I trust.'"
                )
            ],
            directorNotes: "Deep reverence, hope, love. This is a story about a ship and an android both coming alive. Keep the stakes gentle and human: no red alerts, no villains. Vesper stays at the captain's side the whole way. Her pale porcelain skin, luminous gold eyes and unblinking stillness make her unmistakably synthetic, yet deeply felt. She should play off Brandt's nervous chatter, trade dry precision with Nira Vane, earn Mensah's trust and accept Abel's quiet kindness. She reveals herself in layers: her night walk on the bridge, her question in Engineering, the sealed message in the Forward Lounge. Leave room for silence. The love in this story is love for a crew, a ship and a life, together with whatever the player makes of the bond with Vesper, kept tender and dignified. Allow generous time per room; orbital dawn at 2230 is a soft poetic horizon, never a punishment."
        )
    }

    static var firstLightHalcyon: Experience {
        var e = Experience()
        e.id = UUID(uuidString: "6B1F0A52-0D52-4B3B-9E47-1A0000000018")!
        e.title = "First Light on the Halcyon"
        e.simulator = false
        e.minutes = 35
        e.feeling = "Deep reverence, hope, love"
        e.describe = "It is the night before the maiden voyage of the ESV Halcyon, and you have just come aboard as her first captain. Commander Vesper Hale, your pale, gold-eyed android first officer, arrived a day early and spent the whole night walking the ship while it slept; now she wants to show you everything she found. The tour ends in a closed, quiet Forward Lounge above Mars, where a talk about what it means to be alive turns into the first words the Halcyon will ever carry."
        e.world = "ESV Halcyon, Ares Orbital Yards, Mars orbit, 2370"
        e.vibe = "Deep reverence, hope, love: hushed new corridors, warm consoles, and the stillness of a ship about to come alive"
        e.who = "The newly appointed captain of the ESV Halcyon, aboard for the first time on the eve of launch"
        e.playerPronouns = "they/them"
        e.traits = "Steady and curious, a leader who listens first; treats every member of the crew, organic or synthetic, as a person; privately has a few unanswered questions of their own about what a life is for"
        e.place = "The Halcyon's main bridge on evening watch. The lighting is soft amber, the curved timber tactical rail still smells faintly of new varnish, and the glass-ribbon panels glow pale gold and lavender. Mars fills the main viewscreen, huge and rust-red between the drydock gantries. Nobody has ever sat in the captain's chair."
        e.goal = "Take the tour beside Vesper and meet the people who will crew this ship. Give the order that brings the star-drive core to full power for the first time. Then, before orbital dawn, choose with her the words for the blank line on the dedication plaque."
        e.allies = "Commander Vesper Hale is your android first officer and steady companion: pale porcelain-white skin, luminous gold eyes, precise and quietly searching. Lieutenant Teodor Brandt is at ops and Ensign Nira Vane at the helm. Chief Engineer Kofi Mensah and Ensign Seta Liri keep watch over the star-drive core. Abel Fontaine is the old civilian host of the Forward Lounge, and the Ship's Voice answers from every room."
        e.play = "Slow, reverent discovery with gentle stakes and distinct voices. Every room deepens the bond between you and Vesper, and the climax is a conversation, not a fight."
        e.caseBoard = firstLightHalcyonBoard
        e.dossier = firstLightHalcyonDossier
        e.blueprint = WorldBlueprint(
            clock: WorldClockConfig(
                startDate: "Orbit Day 214, 2370 · ESV Halcyon, Ares Orbital Yards, Mars Orbit",
                startMinute: 1290,
                spatialFrame: .shipboard
            ),
            rooms: [
                RoomSpec(
                    name: "Main Bridge",
                    type: "bridge",
                    width: 11,
                    depth: 10,
                    description: "The Halcyon's brand-new Horizon-class bridge is a broad oval command deck in warm slate and brushed bronze, with a curved timber tactical rail, glass-ribbon panels glowing pale gold and lavender, and Mars filling the main viewscreen between the drydock gantries.",
                    inside: "Soft evening-watch lighting, the clean ozone-and-new-carpet smell of a ship that has never flown, faint warmth rising from fresh consoles",
                    outside: "On the viewscreen, Mars turns vast and rust-red beneath the lattice of Ares Orbital Yards' drydock, with the sun hidden just behind its rim",
                    ambience: "The low hum of a ship at standby, soft console chirps, the occasional murmur of a finished diagnostic; hushed and reverent, like an empty cathedral before its first service",
                    doors: [
                        .init(wall: .east, leadsTo: "Main Engineering", at: 8)
                    ],
                    windows: [],
                    objects: [
                        .init(name: "main viewscreen", icon: "shelf", zone: "across the forward bulkhead", x: 3, y: 0, w: 5, d: 1),
                        .init(name: "ops console", icon: "desk", zone: "forward, to port of centre", x: 2, y: 2, w: 2, d: 1),
                        .init(name: "ops chair", icon: "chair", zone: "behind the ops console", x: 3, y: 3),
                        .init(name: "helm console", icon: "desk", zone: "forward, to starboard of centre", x: 7, y: 2, w: 2, d: 1),
                        .init(name: "helm chair", icon: "chair", zone: "behind the helm console", x: 7, y: 3),
                        .init(name: "port command chair", icon: "chair", zone: "the command area, port of the captain's chair", x: 4, y: 5),
                        .init(name: "captain's chair", icon: "chair", zone: "the centre of the command area", x: 5, y: 5, details: "Unmarked charcoal leather and brushed bronze with recessed slate controls along both armrests—still smelling faintly of new hide; nobody has ever sat in it."),
                        .init(name: "first officer's chair", icon: "chair", zone: "the command area, starboard of the captain's chair", x: 6, y: 5),
                        .init(name: "tactical station", icon: "counter", zone: "along the curved timber rail behind the command area", x: 4, y: 7, w: 3, d: 1),
                        .init(name: "science station 1", icon: "desk", zone: "along the aft bulkhead, port side", x: 1, y: 9, w: 2, d: 1),
                        .init(name: "science station 2", icon: "desk", zone: "along the aft bulkhead, port of centre", x: 3, y: 9, w: 2, d: 1),
                        .init(name: "dedication plaque", icon: "small", zone: "mounted on the aft bulkhead, dead centre", x: 5, y: 9, details: "Brushed-silver bulkhead plaque engraved: 'ESV HALCYON · HS-75220 · HORIZON-CLASS EXPLORER · BUILT AT ARES ORBITAL YARDS, MARS · LAUNCHED 2370.' Beneath the builders' names, the lower motto line is polished smooth and completely blank."),
                        .init(name: "environmental station", icon: "desk", zone: "along the aft bulkhead, starboard of centre", x: 6, y: 9, w: 2, d: 1),
                        .init(name: "engineering station", icon: "desk", zone: "along the aft bulkhead, starboard side", x: 8, y: 9, w: 2, d: 1)
                    ],
                    isStartingRoom: true,
                    playerZone: "before the dedication plaque on the aft bulkhead",
                    playerFacing: "dedication plaque",
                    playerDoing: "standing before the dedication plaque with Vesper at your shoulder, having just stepped off the starboard deck lift",
                    playerX: 5,
                    playerY: 8,
                    people: [
                        .init(
                            name: "Commander Vesper Hale",
                            zone: "at your shoulder before the dedication plaque",
                            facing: "you",
                            doing: "watching you read the plaque with a small, careful smile",
                            holding: ["launch-readiness slate"],
                            x: 6,
                            y: 8
                        ),
                        .init(
                            name: "Lieutenant Teodor Brandt",
                            zone: "in the ops chair",
                            facing: "forward",
                            doing: "running the final pre-launch systems diagnostic",
                            holding: ["mug of cooling coffee"],
                            x: 3,
                            y: 3
                        ),
                        .init(
                            name: "Ensign Nira Vane",
                            zone: "in the helm chair",
                            facing: "forward",
                            doing: "plotting the departure vector out of Ares Orbital Yards",
                            holding: [],
                            x: 7,
                            y: 3
                        )
                    ]
                ),
                RoomSpec(
                    name: "Main Engineering",
                    type: "engineering",
                    width: 12,
                    depth: 10,
                    description: "A two-storey cathedral of engineering built around the towering star-drive core, which glows pale with standby light. The master systems display shines at its feet, and consoles line every wall.",
                    inside: "Cool recycled air with a faint tang of coolant and warm metal; the deck plates are still unscuffed",
                    outside: "No viewports, only the deep, patient thrum of a heart waiting to beat",
                    ambience: "A low, resonant standby hum from the core, chirping consoles and the distant hiss of plasma conduits. Once the intermix comes up, a slow pulse you can feel in your chest.",
                    doors: [
                        .init(wall: .north, leadsTo: "Main Bridge", at: 2),
                        .init(wall: .north, leadsTo: "Forward Lounge", at: 9)
                    ],
                    windows: [],
                    objects: [
                        .init(name: "master systems display", icon: "table", zone: "the centre, in front of the star-drive core", x: 4, y: 3, w: 4, d: 2),
                        .init(name: "intermix control panel", icon: "small", zone: "on the master systems display", x: 5, y: 3, details: "Illuminated glass-ribbon ignition console on the master systems display: star-drive core reads STANDBY (12%) with a pulsing amber confirmation bar awaiting the captain's command for first full-power intermix."),
                        .init(name: "star-drive core", icon: "pillar", zone: "aft of centre, rising through the deck", x: 5, y: 7, w: 2, d: 2),
                        .init(name: "port engineering console 1", icon: "desk", zone: "by the port bulkhead, forward", x: 0, y: 2, w: 1, d: 2),
                        .init(name: "port console stool", icon: "stool", zone: "beside port engineering console 1", x: 1, y: 2),
                        .init(name: "port engineering console 2", icon: "desk", zone: "by the port bulkhead, aft", x: 0, y: 5, w: 1, d: 2),
                        .init(name: "starboard engineering console 1", icon: "desk", zone: "by the starboard bulkhead, forward", x: 11, y: 2, w: 1, d: 2),
                        .init(name: "starboard engineering console 2", icon: "desk", zone: "by the starboard bulkhead, aft", x: 11, y: 5, w: 1, d: 2),
                        .init(name: "starboard console stool", icon: "stool", zone: "beside starboard engineering console 2", x: 10, y: 5),
                        .init(name: "service conduit hatch", icon: "small", zone: "low on the starboard bulkhead", x: 11, y: 8),
                        .init(name: "chief engineer's desk", icon: "desk", zone: "the port aft corner", x: 1, y: 8, w: 2, d: 1),
                        .init(name: "chief engineer's chair", icon: "chair", zone: "behind the chief engineer's desk", x: 2, y: 9),
                        .init(name: "memory crystal rack", icon: "shelf", zone: "along the aft bulkhead, starboard of the core", x: 8, y: 9, w: 2, d: 1),
                        .init(name: "spare parts crate", icon: "crate", zone: "the starboard aft corner", x: 10, y: 9)
                    ],
                    isStartingRoom: false,
                    people: [
                        .init(
                            name: "Lieutenant Commander Kofi Mensah",
                            zone: "at the forward edge of the master systems display",
                            facing: "star-drive core",
                            doing: "holding his thumb just above the intermix control, waiting for the captain's word",
                            holding: ["engineering slate"],
                            x: 5,
                            y: 2
                        ),
                        .init(
                            name: "Ensign Seta Liri",
                            zone: "on the port console stool",
                            facing: "port engineering console 1",
                            doing: "watching the plasma containment readings hold steady",
                            holding: ["hand scanner"],
                            x: 1,
                            y: 2
                        )
                    ]
                ),
                RoomSpec(
                    name: "Forward Lounge",
                    type: "lounge",
                    width: 14,
                    depth: 8,
                    description: "The ship's forward lounge on Deck 10: a long, curving room wrapped in floor-to-ceiling windows, with low tables and a polished bar. It is closed until launch and dimmed to a soft glow, and Mars fills the forward windows.",
                    inside: "Low amber table light, the smell of polished wood and a single uncorked bottle of wine, quiet enough to hear your own breath",
                    outside: "Mars lies vast and copper beneath the window line, the drydock gantries are drawing back, and the first thin gold of orbital dawn is gathering at the planet's rim",
                    ambience: "Near-silence: the faint hum of the ship, the clink of a glass set down, the soft settling of the hull. It is the most intimate room aboard.",
                    doors: [
                        .init(wall: .south, leadsTo: "Main Engineering", at: 11)
                    ],
                    windows: [
                        .init(wall: .north, view: "The rust-red curve of Mars beneath the skeletal arms of Ares Orbital Yards", at: 2),
                        .init(wall: .north, view: "Mars filling the glass edge to edge, with the sun's first gold gathering just behind its rim", at: 7),
                        .init(wall: .north, view: "A sister explorer under construction in the next berth, sparks of welding light drifting across the dark", at: 11)
                    ],
                    objects: [
                        .init(name: "port window table", icon: "table", zone: "by the forward windows, port side", x: 2, y: 1),
                        .init(name: "port window chair", icon: "chair", zone: "beside the port window table", x: 1, y: 1),
                        .init(name: "inner port window chair", icon: "chair", zone: "beside the port window table", x: 3, y: 1),
                        .init(name: "window table for two", icon: "table", zone: "by the centre forward window", x: 7, y: 1),
                        .init(name: "window table port chair", icon: "chair", zone: "beside the window table for two", x: 6, y: 1),
                        .init(name: "window table starboard chair", icon: "chair", zone: "beside the window table for two", x: 8, y: 1),
                        .init(name: "amber table lamp", icon: "small", zone: "on the window table for two", x: 7, y: 1),
                        .init(name: "starboard window table", icon: "table", zone: "by the forward windows, starboard side", x: 11, y: 1),
                        .init(name: "inner starboard window chair", icon: "chair", zone: "beside the starboard window table", x: 10, y: 1),
                        .init(name: "starboard window chair", icon: "chair", zone: "beside the starboard window table", x: 12, y: 1),
                        .init(name: "port lounge table", icon: "table", zone: "the port side of the room", x: 2, y: 3),
                        .init(name: "port lounge chair", icon: "chair", zone: "beside the port lounge table", x: 1, y: 3),
                        .init(name: "starboard lounge table", icon: "table", zone: "the starboard side of the room", x: 11, y: 3),
                        .init(name: "starboard lounge chair", icon: "chair", zone: "beside the starboard lounge table", x: 12, y: 3),
                        .init(name: "port bar stool", icon: "stool", zone: "at the forward edge of the bar", x: 5, y: 4),
                        .init(name: "centre bar stool", icon: "stool", zone: "at the forward edge of the bar", x: 7, y: 4),
                        .init(name: "starboard bar stool", icon: "stool", zone: "at the forward edge of the bar", x: 8, y: 4),
                        .init(name: "the bar", icon: "bar", zone: "aft of centre", x: 5, y: 5, w: 4, d: 1),
                        .init(name: "bottle of Tharsis Valley red", icon: "small", zone: "on the bar", x: 6, y: 5, details: "Heavy dark-green bottle uncorked on the bar; its cream paper label reads 'Tharsis Valley Reserve — Martian Terraced Vineyard, Vintage 2366' beside two clean stemmed glasses."),
                        .init(name: "sealed memory crystal", icon: "small", zone: "on the bar, resting on a folded napkin", x: 7, y: 5, details: "A slender palm-sized optical crystal resting on a folded linen napkin beside the wine; a delicate amber stasis seal rings its collar, unbroken, with the tiny initials 'M.H.' etched into the brass cap."),
                        .init(name: "back-bar bottle shelf", icon: "shelf", zone: "along the aft bulkhead behind the bar", x: 5, y: 7, w: 4, d: 1),
                        .init(name: "port potted fern", icon: "plant", zone: "the port aft corner", x: 0, y: 6),
                        .init(name: "starboard potted fern", icon: "plant", zone: "the starboard aft corner", x: 13, y: 6)
                    ],
                    isStartingRoom: false,
                    people: [
                        .init(
                            name: "Abel Fontaine",
                            zone: "behind the bar",
                            facing: "forward",
                            doing: "slowly polishing a wine glass and waiting up for the commander",
                            holding: ["linen bar towel", "wine glass"],
                            x: 6,
                            y: 6
                        )
                    ]
                )
            ],
            events: [
                ScheduledEvent(
                    id: "evt_gantry_release",
                    title: "The last drydock gantry lets go",
                    offsetMinutes: 12,
                    whatHappens: "Ares Orbital Yard Control hails the whole ship over the overhead speakers to announce that the final gantry arm is retracting. A long, gentle shudder passes through every deck; only her umbilicals hold the Halcyon now, and it feels as if the ship has taken her first breath on her own.",
                    setsFlag: "gantry_released",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: false
                ),
                ScheduledEvent(
                    id: "evt_complement_complete",
                    title: "The ship's complement is complete",
                    offsetMinutes: 14,
                    whatHappens: "The Ship's Voice sounds a soft two-tone chirp on every deck. The last shuttle has brought the ship's schoolteacher and her two young children aboard, and the Halcyon's complement now stands complete at 1,012 crew and families.",
                    requiresFlag: "gantry_released",
                    setsFlag: "complement_complete",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: false
                ),
                ScheduledEvent(
                    id: "evt_orbital_dawn",
                    title: "Orbital dawn over Mars",
                    offsetMinutes: 60,
                    whatHappens: "The Ship's Voice marks orbital dawn on every deck. The sun breaks over the rim of Mars, and every viewport and display aboard fills with copper-gold light: the Halcyon's first sunrise.",
                    cancelIfFlag: "mission_resolved",
                    isPrimaryDeadline: true
                )
            ],
            relationships: [
                RelationshipEdge(id: "rel_vesper_you", from: "Commander Vesper Hale", to: "You", stance: .allied, trust: 2,
                                 note: "Already loyal and quietly hopeful; she walks beside you for the entire tour"),
                RelationshipEdge(id: "rel_brandt_you", from: "Lieutenant Teodor Brandt", to: "You", stance: .warm, trust: 1,
                                 note: "Eager to impress his first captain"),
                RelationshipEdge(id: "rel_vane_you", from: "Ensign Nira Vane", to: "You", stance: .neutral, trust: 0,
                                 note: "Reserving judgment with calm precision"),
                RelationshipEdge(id: "rel_mensah_vesper", from: "Lieutenant Commander Kofi Mensah", to: "Commander Vesper Hale", stance: .wary, trust: 0,
                                 note: "Respects her competence but is unsure whether to treat her as a colleague or a system, and is ashamed of not being sure"),
                RelationshipEdge(id: "rel_seta_vesper", from: "Ensign Seta Liri", to: "Commander Vesper Hale", stance: .warm, trust: 2,
                                 note: "Finds the commander luminous and wants the chief to see her the same way"),
                RelationshipEdge(id: "rel_abel_vesper", from: "Abel Fontaine", to: "Commander Vesper Hale", stance: .warm, trust: 2,
                                 note: "Kept her company all last night and is holding her most precious possession")
            ],
            knowledge: [
                KnowledgeFact(id: "k_hale_message", fact: "The sealed memory crystal holds Dr. Miriam Hale's final message to Vesper, recorded before her death with one instruction: open it only when you have found somewhere you belong. Vesper has never opened it.", knownBy: ["Commander Vesper Hale"], secret: true),
                KnowledgeFact(id: "k_chip_in_keeping", fact: "Last night Vesper left the sealed memory crystal with Abel and asked him to keep it until she came back with someone she trusts.", knownBy: ["Commander Vesper Hale", "Abel Fontaine"], secret: true),
                KnowledgeFact(id: "k_night_walk", fact: "Vesper spent last night walking every deck of the Halcyon, learning the names, faces and duty stations of all 1,012 people assigned aboard, including the 41 children.", knownBy: ["Commander Vesper Hale", "Ship's Voice"], secret: false),
                KnowledgeFact(id: "k_plaque", fact: "The motto line on the bridge's dedication plaque is blank; Fleet Command leaves it to the commissioning captain and first officer to choose before launch.", knownBy: ["Commander Vesper Hale", "Lieutenant Teodor Brandt", "Ensign Nira Vane"], secret: false),
                KnowledgeFact(id: "k_intermix", fact: "Chief Mensah is keeping the star-drive core at standby so the captain can order its first full-power intermix, as tradition demands.", knownBy: ["Lieutenant Commander Kofi Mensah", "Ensign Seta Liri", "Commander Vesper Hale"], secret: false)
            ],
            triggers: [
                WorldTrigger(
                    id: "trig_vesper_welcome",
                    title: "Vesper offers the tour",
                    when: .onFirstMeet,
                    target: "Commander Vesper Hale",
                    actor: "Commander Vesper Hale",
                    blocksExit: false,
                    directive: "Vesper welcomes the captain aboard formally, then, with the faintest smile, offers to show them the ship she spent the night getting to know, starting with the plaque and the empty chair. She makes it clear she means to walk beside them the whole way and would like to reach the Forward Lounge before orbital dawn at 2230.",
                    oneShot: true
                ),
                WorldTrigger(
                    id: "trig_meet_mensah",
                    title: "The chief engineer waits on the captain",
                    when: .onFirstMeet,
                    target: "Lieutenant Commander Kofi Mensah",
                    actor: "Lieutenant Commander Kofi Mensah",
                    blocksExit: false,
                    directive: "Mensah wipes his hands and greets the captain warmly, then gives Vesper a polite nod that stops just short of warmth. He tells the captain that the core has been waiting for them all evening.",
                    oneShot: true
                ),
                WorldTrigger(
                    id: "trig_forward_lounge_alone",
                    title: "Abel leaves them alone",
                    when: .entersRoom,
                    target: "Forward Lounge",
                    actor: "Abel Fontaine",
                    blocksExit: false,
                    directive: "Abel welcomes them, pours two glasses of Tharsis Valley red, and slides the sealed memory crystal on its napkin toward Vesper, saying gently that he kept his promise. He tells her she seems to have stopped counting the minutes, wishes them both goodnight, and leaves through the aft deck lift to retire for the night. From then on the Forward Lounge belongs to the two of them.",
                    oneShot: true
                ),
                WorldTrigger(
                    id: "trig_topic_hale",
                    title: "Vesper's creator",
                    when: .mentionsTopic,
                    target: "Dr. Hale",
                    actor: "Commander Vesper Hale",
                    blocksExit: false,
                    directive: "Vesper goes perfectly still and touches the brass stylus at her collar. If they are not yet in the Forward Lounge, she asks softly to tell the captain about Dr. Hale somewhere quieter, before dawn. If they are already there, she begins to tell the story.",
                    oneShot: false
                ),
                WorldTrigger(
                    id: "trig_topic_motto",
                    title: "Forty-seven discarded mottos",
                    when: .mentionsTopic,
                    target: "motto",
                    actor: "Commander Vesper Hale",
                    blocksExit: false,
                    directive: "Vesper admits with dry, faintly embarrassed precision that she drafted forty-seven possible mottos overnight and discarded every one, because none of them were hers to choose alone.",
                    oneShot: true
                )
            ]
        )
        return e
    }
}
