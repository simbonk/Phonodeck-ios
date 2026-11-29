import Foundation

/// Curated experiences offered in the set-up. Each is an `Experience`, the same format people
/// can export and share.
enum CuratedExperiences {
    static let all: [Experience] = [speakeasy, leftBankBookshop, civilWarPark, victorianLondon]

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
}
