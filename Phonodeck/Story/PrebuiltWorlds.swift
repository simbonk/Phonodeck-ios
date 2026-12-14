import Foundation

/// Hand-crafted, ready-to-play rooms and settled casts for the curated experiences.
/// Choosing "Ready-built room & cast" skips the slow architect, portrait, consistency-check,
/// and room-drawing passes (~40 LLM calls) and jumps straight into the opening narration.
enum PrebuiltWorlds {
    static let supportedIDs: Set<UUID> = [
        CuratedExperiences.firstLightHalcyon.id,
        CuratedExperiences.speakeasy.id,
        CuratedExperiences.leftBankBookshop.id,
        CuratedExperiences.civilWarPark.id,
        CuratedExperiences.victorianLondon.id,
        CuratedExperiences.quietOrbit.id,
        CuratedExperiences.tranquilityLoop.id,
        CuratedExperiences.warlencourt.id,
    ]

    static let guidedMissionIDs: Set<UUID> = [
        CuratedExperiences.firstLightHalcyon.id,
        CuratedExperiences.quietOrbit.id,
        CuratedExperiences.tranquilityLoop.id,
        CuratedExperiences.warlencourt.id,
    ]

    static func hasPrebuilt(_ id: UUID) -> Bool {
        supportedIDs.contains(id)
    }

    static func hasPrebuilt(_ experience: Experience) -> Bool {
        supportedIDs.contains(experience.basePrebuiltID ?? experience.id)
            || !(experience.blueprint?.rooms.isEmpty ?? true)
    }

    static func hasGuidedMission(_ id: UUID) -> Bool {
        guidedMissionIDs.contains(id)
    }

    static func hasGuidedMission(_ experience: Experience) -> Bool {
        guidedMissionIDs.contains(experience.basePrebuiltID ?? experience.id)
            || experience.caseBoard != nil
    }

    static func summary(for id: UUID) -> String? {
        switch id {
        case CuratedExperiences.firstLightHalcyon.id:
            return "3 connected ship decks (Main Bridge · Main Engineering · Forward Lounge) · android first officer & crew · eve-of-launch story"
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
        case CuratedExperiences.tranquilityLoop.id:
            return "3 connected NASA rooms (Trench · EECOM Sim Bay · Surgeon Loft) · 4 controllers · 1971 Apollo-era rescue"
        case CuratedExperiences.warlencourt.id:
            return "3 connected 1916 Somme trench posts (Dugout · Snag Fire-Bay · Signals Sap) · 4 Durham Light Infantry soldiers"
        default:
            return nil
        }
    }

    static func summary(for experience: Experience) -> String? {
        let isUnmodifiedBuiltIn = supportedIDs.contains(experience.id) && experience.basePrebuiltID == nil
        if isUnmodifiedBuiltIn, let builtIn = summary(for: experience.id) {
            return builtIn
        }
        if let builtIn = summary(for: experience.basePrebuiltID ?? experience.id),
           (experience.blueprint?.rooms.isEmpty ?? true) {
            return builtIn
        }
        if let rooms = experience.blueprint?.rooms, !rooms.isEmpty {
            let names = rooms.prefix(3).map { $0.name.isEmpty ? "Room" : $0.name }.joined(separator: " · ")
            let castCount = experience.dossier?.characters.count ?? 0
            return "\(rooms.count) prebuilt room\(rooms.count == 1 ? "" : "s") (\(names))\(castCount > 0 ? " · \(castCount) cast" : "")"
        }
        return summary(for: experience.basePrebuiltID ?? experience.id)
    }

    /// Returns editable `RoomSpec`s for Story Studio's `Rooms` tab (either authored `blueprint.rooms`
    /// or extracted live from a built-in curated prebuilt world).
    static func roomSpecs(for experience: Experience) -> [RoomSpec] {
        if let existing = experience.blueprint?.rooms, !existing.isEmpty {
            return existing
        }
        guard let built = adventure(for: experience, player: PlayerDetails(name: "", age: 0, gender: "", interest: "")) else {
            return []
        }
        return built.rooms.enumerated().map { idx, room in
            let desc = built.lore.first(where: { $0.kind == .place && $0.name.caseInsensitiveCompare(room.name) == .orderedSame })?.desc ?? ""
            return RoomSpec.from(
                room: room,
                isStartingRoom: idx == 0 || room.id == built.roomID,
                description: desc,
                spatialFrame: built.spatialFrame
            )
        }
    }

    static func adventure(for setup: Experience, player: PlayerDetails) -> Adventure? {
        // Custom, imported, or Studio-edited worlds with authored `blueprint.rooms` compile
        // deterministically for an instant ~3s dive-in launch!
        if let bpRooms = setup.blueprint?.rooms, !bpRooms.isEmpty {
            let isUnmodifiedBuiltIn = supportedIDs.contains(setup.id) && setup.basePrebuiltID == nil
            if !isUnmodifiedBuiltIn {
                return adventureFromBlueprint(setup: setup, player: player)
            }
        }
        let templateID = setup.basePrebuiltID ?? setup.id
        switch templateID {
        case CuratedExperiences.firstLightHalcyon.id:
            var resolved = setup
            if resolved.blueprint?.rooms.isEmpty ?? true {
                resolved.blueprint = CuratedExperiences.firstLightHalcyon.blueprint
            }
            if resolved.caseBoard == nil {
                resolved.caseBoard = CuratedExperiences.firstLightHalcyonBoard
            }
            if resolved.dossier == nil {
                resolved.dossier = CuratedExperiences.firstLightHalcyonDossier
            }
            return adventureFromBlueprint(setup: resolved, player: player)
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
        case CuratedExperiences.tranquilityLoop.id:
            return tranquilityLoop(setup: setup, player: player)
        case CuratedExperiences.warlencourt.id:
            return warlencourt(setup: setup, player: player)
        default:
            if let bpRooms = setup.blueprint?.rooms, !bpRooms.isEmpty {
                return adventureFromBlueprint(setup: setup, player: player)
            }
            return nil
        }
    }

    /// Deterministically compiles an authored / AI-generated `.phonodeck` experience with `blueprint.rooms`
    /// into a complete, ready-to-play `Adventure` (0 LLM build calls — dives straight into Opening in ~3s!).
    static func adventureFromBlueprint(setup: Experience, player: PlayerDetails) -> Adventure? {
        guard let bp = setup.blueprint, !bp.rooms.isEmpty else { return nil }
        let startIdx = bp.rooms.firstIndex(where: \.isStartingRoom) ?? 0
        var orderedSpecs = bp.rooms
        if startIdx > 0 {
            let first = orderedSpecs.remove(at: startIdx)
            orderedSpecs.insert(first, at: 0)
        }
        let castSheets = setup.dossier?.characters ?? []
        let frame = bp.clock?.spatialFrame ?? .compass

        // Compile every RoomSpec into a collision-free, `built = true` Room grid via Placer.
        var compiledRooms: [Room] = []
        for (idx, spec) in orderedSpecs.enumerated() {
            let room = spec.compile(
                playerName: player.name,
                includePlayer: idx == 0,
                castSheets: castSheets
            )
            compiledRooms.append(room)
        }
        guard let startRoom = compiledRooms.first else { return nil }
        let startSpec = orderedSpecs[0]

        // Build rich LoreEntry cast cards from WorldDossier.CharacterSheet + any unnamed people placed in rooms.
        var castEntries: [LoreEntry] = []
        var seenNames = Set<String>()
        for sheet in castSheets where !sheet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let cleanName = sheet.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard seenNames.insert(cleanName.lowercased()).inserted else { continue }
            let descParts = [sheet.role, sheet.looks, sheet.wears].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let depths = sheet.backstory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [sheet.backstory]
            castEntries.append(personLore(
                name: cleanName,
                role: sheet.role.isEmpty ? "companion" : sheet.role,
                desc: descParts.isEmpty ? cleanName : descParts.joined(separator: ". "),
                wants: sheet.wants,
                privateLife: sheet.backstory,
                ties: sheet.ties,
                looks: sheet.looks,
                wears: sheet.wears,
                voice: sheet.voice,
                habit: sheet.habit,
                depths: depths,
                omnipresent: sheet.isOmnipresent
            ))
        }
        for room in compiledRooms {
            for p in room.people where p.kind == .person {
                if seenNames.insert(p.name.lowercased()).inserted {
                    castEntries.append(personLore(
                        name: p.name,
                        role: "character",
                        desc: p.name,
                        wants: p.doing,
                        privateLife: "",
                        ties: "",
                        looks: "",
                        wears: p.wearing,
                        voice: "",
                        habit: "",
                        depths: []
                    ))
                }
            }
        }

        // Build exact Whereabout entries matching each compiled room.
        var whereabouts: [Whereabout] = []
        var placedW = Set<String>()
        var engagedFirst = false
        for (roomIdx, room) in compiledRooms.enumerated() {
            let isHere = roomIdx == 0
            for p in room.people where p.kind == .person {
                guard placedW.insert(p.name.lowercased()).inserted else { continue }
                let engaged = isHere && !engagedFirst
                if engaged { engagedFirst = true }
                let spotLabel = p.on.flatMap { room.thing($0) }.map { "on " + Fovea.bare($0.name) } ?? "in \(room.name)"
                whereabouts.append(Whereabout(
                    name: p.name,
                    at: spotLabel,
                    doing: p.doing,
                    here: isHere,
                    leftAt: isHere ? nil : room.name,
                    engaged: engaged,
                    place: .inRoom(room.name)
                ))
            }
        }
        // Any physical cast card not yet placed in a room defaults to the starting room
        // (omnipresent voice systems like a ship's computer have no physical room body).
        for c in castEntries where !c.omnipresent && placedW.insert(c.name.lowercased()).inserted {
            let engaged = !engagedFirst
            if engaged { engagedFirst = true }
            whereabouts.append(Whereabout(
                name: c.name,
                at: "in \(startRoom.name)",
                doing: c.wants,
                here: true,
                engaged: engaged,
                place: .inRoom(startRoom.name)
            ))
        }

        // Build extra places metadata, props, ambience, and core facts.
        let extraRooms = Array(compiledRooms.dropFirst())
        let extraPlaces: [(name: String, desc: String, things: [String], ambience: String)] = zip(orderedSpecs.dropFirst(), extraRooms).map { spec, rm in
            let desc = spec.description.isEmpty ? (spec.inside.isEmpty ? rm.name : spec.inside) : spec.description
            let props = rm.objects.prefix(5).map(\.name)
            return (rm.name, desc, props, spec.ambience.isEmpty ? rm.sound : spec.ambience)
        }

        let startClock = bp.clock?.startMinute ?? (20 * 60)
        let eraDate = (bp.clock?.startDate.isEmpty == false ? bp.clock!.startDate : setup.world)
        let startPlaceDesc = startSpec.description.isEmpty ? (setup.place.isEmpty ? startRoom.inside : setup.place) : startSpec.description
        let startThings = startRoom.objects.prefix(6).map(\.name)
        let startAmbience = startSpec.ambience.isEmpty ? startRoom.sound : startSpec.ambience
        let playerSpot = startRoom.player.map { Fovea.youAt(startRoom, $0, frame: frame) } ?? startSpec.playerZone

        var facts: [String] = []
        // Register pronouns for every cast member (explicit `sheet.pronouns` first, else inferred from
        // their own self-referential fields) so VoiceCast and Opening prose always match gender.
        let roomDoingByName: [String: String] = Dictionary(
            compiledRooms.flatMap { rm in rm.people.filter { $0.kind == .person }.map { ($0.name.lowercased(), $0.doing) } },
            uniquingKeysWith: { first, _ in first }
        )
        for sheet in castSheets where !sheet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let cleanName = sheet.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let doing = roomDoingByName[cleanName.lowercased()] ?? ""
            if let pron = inferPronouns(
                explicit: sheet.pronouns,
                ownTexts: [sheet.habit, sheet.wants, sheet.backstory, sheet.looks, sheet.wears, sheet.voice, doing]
            ) {
                facts.append("\(cleanName) uses \(pron).")
            }
        }
        if let dossierFacts = setup.dossier?.realismFacts {
            facts += dossierFacts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if facts.isEmpty && !setup.world.isEmpty {
            facts.append(setup.world)
        }
        // Record room door connections in coreFacts so characters always know the real layout.
        for rm in compiledRooms where !rm.doors.isEmpty {
            let links = rm.doors.filter { !$0.leadsTo.isEmpty }.map {
                "\($0.wall.label(in: frame)) to \($0.leadsTo)"
            }
            if !links.isEmpty {
                let line = "\(rm.name) connects " + links.joined(separator: " and ") + "."
                if !facts.contains(where: { $0.caseInsensitiveCompare(line) == .orderedSame }) {
                    facts.append(line)
                }
            }
        }

        let bibleParts = [setup.world, setup.describe, setup.goal].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let bible = bibleParts.joined(separator: " ")

        return finish(
            setup: setup,
            player: player,
            location: startRoom.name,
            placeDesc: startPlaceDesc,
            bible: bible.isEmpty ? setup.title : bible,
            clock: startClock,
            eraDate: eraDate,
            spot: playerSpot,
            scene: startPlaceDesc,
            things: startThings,
            ambience: startAmbience,
            body: setup.who.isEmpty ? "steady and alert" : setup.who,
            feels: setup.feeling.isEmpty ? "curious and present" : setup.feeling,
            cast: castEntries,
            whereabouts: whereabouts,
            facts: facts,
            room: startRoom,
            nameless: false,
            extraRooms: extraRooms,
            extraPlaces: extraPlaces,
            caseBoard: setup.caseBoard?.resetForExport(),
            ledger: WorldLedger(),
            spatialFrame: frame
        )
    }

    // MARK: - Helpers

    /// Resolves canonical character pronouns (`"he/him"`, `"she/her"`, `"they/them"`) from an explicit
    /// `CharacterSheet.pronouns` value or by counting self-referential pronouns in the character's own
    /// fields (habit, wants, backstory, looks, wears, voice, doing). Returns `nil` when ambiguous.
    static func inferPronouns(explicit: String = "", ownTexts: [String]) -> String? {
        let exp = explicit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !exp.isEmpty {
            if exp.contains("she") { return "she/her" }
            if exp.contains("he") && !exp.contains("they") { return "he/him" }
            if exp.contains("they") { return "they/them" }
        }
        var heCount = 0
        var sheCount = 0
        let maleWords: Set<String> = ["he", "him", "his", "himself"]
        let femaleWords: Set<String> = ["she", "her", "hers", "herself"]
        for raw in ownTexts where !raw.isEmpty {
            let tokens = raw.lowercased()
                .components(separatedBy: CharacterSet.letters.inverted)
                .filter { !$0.isEmpty }
            for w in tokens {
                if maleWords.contains(w) { heCount += 1 }
                else if femaleWords.contains(w) { sheCount += 1 }
            }
        }
        if heCount > 0 && sheCount == 0 { return "he/him" }
        if sheCount > 0 && heCount == 0 { return "she/her" }
        if heCount >= 2 && heCount >= sheCount * 2 { return "he/him" }
        if sheCount >= 2 && sheCount >= heCount * 2 { return "she/her" }
        if heCount == 0 && sheCount == 0 {
            let maleCues: Set<String> = ["beard", "bearded", "moustache", "mustache", "goatee", "baritone", "tenor", "bass", "man", "boy", "gentleman"]
            let femaleCues: Set<String> = ["woman", "girl", "lady", "soprano", "alto", "mezzo"]
            var mCue = 0
            var fCue = 0
            for raw in ownTexts where !raw.isEmpty {
                let tokens = raw.lowercased()
                    .components(separatedBy: CharacterSet.letters.inverted)
                    .filter { !$0.isEmpty }
                for w in tokens {
                    if maleCues.contains(w) { mCue += 1 }
                    else if femaleCues.contains(w) { fCue += 1 }
                }
            }
            if mCue > 0 && fCue == 0 { return "he/him" }
            if fCue > 0 && mCue == 0 { return "she/her" }
        }
        return nil
    }

    /// Resolves the player's canonical pronouns in priority order:
    /// 1. Player's saved Settings `pronouns` (normalized when matching standard forms, otherwise kept as written),
    /// 2. Clear gender words in Settings `player.gender` ("man"/"male" → "he/him", "woman"/"female" → "she/her", "non-binary" → "they/them"),
    /// 3. Story `.phonodeck` default `setup.playerPronouns` (used when neither Settings pronouns nor gender is set).
    static func resolvePlayerPronouns(player: PlayerDetails, setup: Experience) -> String {
        func normalize(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "" }
            return inferPronouns(explicit: trimmed, ownTexts: []) ?? trimmed
        }
        let fromSettings = normalize(player.pronouns)
        if !fromSettings.isEmpty { return fromSettings }
        let g = player.gender.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !g.isEmpty {
            let words = Set(g.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty })
            if words.contains("nonbinary") || g.contains("non-binary") || g.contains("non binary") || words.contains("enby") {
                return "they/them"
            }
            if !words.isDisjoint(with: ["woman", "female", "girl", "lady", "she", "her"]) {
                return "she/her"
            }
            if !words.isDisjoint(with: ["man", "male", "boy", "guy", "gentleman", "he", "him"]) {
                return "he/him"
            }
        }
        let fromStory = normalize(setup.playerPronouns)
        if !fromStory.isEmpty { return fromStory }
        return ""
    }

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
        depths: [String],
        omnipresent: Bool = false
    ) -> LoreEntry {
        var c = LoreEntry(name: name, kind: .person, desc: desc, role: role, known: false, wants: wants, omnipresent: omnipresent)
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
        caseBoard: CaseBoard? = nil,
        ledger: WorldLedger = WorldLedger(),
        spatialFrame: SpatialFrame = .compass
    ) -> Adventure {
        var a = Adventure(setup: setup, title: setup.title.isEmpty ? "Untitled" : setup.title, minutes: max(5, setup.minutes))
        a.nameless = nameless
        a.playerName = player.name
        a.playerPronouns = resolvePlayerPronouns(player: player, setup: setup)
        a.spatialFrame = spatialFrame
        a.ledger = ledger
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
        if !a.playerPronouns.isEmpty {
            let pf = "You use \(a.playerPronouns)."
            if !allFacts.contains(where: { $0.caseInsensitiveCompare(pf) == .orderedSame }) {
                allFacts.insert(pf, at: 0)
            }
        }
        if let gf = playerGenderFact(player) {
            allFacts.insert(gf, at: min(2, allFacts.count))
        }
        a.facts = allFacts
        a.coreFacts = allFacts

        a.rooms = [room] + extraRooms
        a.roomID = room.id
        a.caseBoard = setup.caseBoard?.resetForExport() ?? caseBoard
        if let bp = setup.blueprint {
            a.ledger.load(blueprint: bp, baseClock: a.clock)
            if let frame = bp.clock?.spatialFrame {
                a.spatialFrame = frame
            }
        }
        if let b = a.caseBoard {
            a.ledger.sync(with: b)
        }
        applyAuthorEdits(&a, from: setup)
        CastMap.ensureInitialized(&a)
        CastMap.reconcileRooms(&a)
        return a
    }

    /// Applies any author edits painted in Story Studio (`WorldDossier` facts & character sheets)
    /// directly onto a prebuilt `Adventure` so customized copies reflect edits immediately.
    static func applyAuthorEdits(_ a: inout Adventure, from setup: Experience) {
        guard let dossier = setup.dossier else { return }
        // 1. Merge author realism facts into facts & coreFacts (deduped case-insensitively).
        for raw in dossier.realismFacts {
            let f = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard f.count > 3 else { continue }
            if !a.facts.contains(where: { $0.caseInsensitiveCompare(f) == .orderedSame }) {
                a.facts.append(f)
            }
            if !a.coreFacts.contains(where: { $0.caseInsensitiveCompare(f) == .orderedSame }) {
                a.coreFacts.append(f)
            }
        }
        // 2. Apply edited CharacterSheet details onto matching cast LoreEntries and Room Things.
        for sheet in dossier.characters {
            let sName = sheet.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sName.isEmpty else { continue }
            if let li = a.lore.firstIndex(where: {
                $0.kind == .person && !$0.isPlayer &&
                ($0.name.caseInsensitiveCompare(sName) == .orderedSame
                 || Cards.first($0.name).caseInsensitiveCompare(Cards.first(sName)) == .orderedSame)
            }) {
                let targetName = a.lore[li].name
                let rawPron = sheet.pronouns.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawPron.isEmpty {
                    let normPron = inferPronouns(explicit: rawPron, ownTexts: []) ?? rawPron
                    let prefix = targetName + " uses "
                    let pronFact = "\(prefix)\(normPron)."
                    a.facts.removeAll { $0.hasPrefix(prefix) }
                    a.facts.insert(pronFact, at: 0)
                    a.coreFacts.removeAll { $0.hasPrefix(prefix) }
                    a.coreFacts.insert(pronFact, at: 0)
                }
                if sheet.isOmnipresent { a.lore[li].omnipresent = true }
                if !sheet.role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { a.lore[li].role = sheet.role }
                if !sheet.looks.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { a.lore[li].looks = sheet.looks }
                if !sheet.wears.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { a.lore[li].wears = sheet.wears }
                if !sheet.voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { a.lore[li].voice = sheet.voice }
                if !sheet.habit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { a.lore[li].habit = sheet.habit }
                if !sheet.wants.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    a.lore[li].wants = sheet.wants
                    a.wants[a.lore[li].name.lowercased()] = sheet.wants
                }
                if !sheet.backstory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { a.lore[li].privateLife = sheet.backstory }
                if !sheet.ties.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { a.lore[li].ties = sheet.ties }
                for ri in a.rooms.indices {
                    if let ti = a.rooms[ri].things.firstIndex(where: { $0.kind == .person && $0.name.caseInsensitiveCompare(sName) == .orderedSame }) {
                        if !sheet.wears.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            a.rooms[ri].things[ti].wearing = sheet.wears
                        }
                    }
                }
            }
        }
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
            doors: [Opening(wall: .south, at: 3, width: 1, leadsTo: "rain-slicked back alley")],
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
            wants: "protect the non-interference charter while giving you clear, steady counsel",
            privateLife: "She once saw an earlier survey crew expose themselves to a young world and still carries the weight of how badly it disrupted them.",
            ties: "Oren: trusts his hands at the helm completely; Nadia: respects her engineering brilliance even when Nadia grumbles about regulations; Emil: values his empathy on tough calls.",
            looks: "Poised 38-year-old woman with dark hair pinned back neatly, warm brown eyes, and an upright stance.",
            wears: "Deep navy Meridian command tunic with silver shoulder pips and a slate utility belt.",
            voice: "Clear, measured mezzo with quiet authority and dry warmth.",
            habit: "Clasps her hands behind her back while studying the orbital display.",
            depths: [
                "She secretly hopes you find a clever way to save the pilot without breaking cover, rather than watching helplessly.",
                "She keeps a commendation letter from her first captain folded inside her tunic, reminding her that rules exist to protect people, not replace conscience."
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
                "He used to race coastal gliders as a teenager and can tell just from the telemetry that the pilot down there has extraordinary skill."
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
                "She still keeps a bent brass wrench from her first orbital shipyard shift tucked in the tool locker for luck."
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
                "He keeps a pocket notebook of ink sketches from every uncontacted world the Meridian has quietly orbited, reminding himself how fragile first contact is."
            ]
        )

        let pTala = npcThing(tala.name, x: 5, y: 3, facing: .w, doing: "monitoring the 18-minute orbital decay telemetry beside your chair", wearing: tala.wears, expression: "calm and focused", feeling: "steady", holding: ["mission datapad"])
        let pOren = npcThing(oren.name, x: 4, y: 3, facing: .n, on: helmChair.id, doing: "holding silent orbit above Caldera IV", wearing: oren.wears, expression: "alert and earnest", feeling: "focused", holding: [])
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

        let pNadia = npcThing(nadia.name, x: 6, y: 4, facing: .n, doing: "checking the auxiliary deflector relay tolerances", wearing: nadia.wears, expression: "focused and practical", feeling: "ready", holding: ["torque driver"])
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

        let board = (setup.caseBoard ?? CuratedExperiences.quietOrbitBoard).resetForExport()

        let facts = [
            "Commander Tala Reyes uses she/her.",
            "Helmsman Oren Pike uses he/him.",
            "Chief Engineer Nadia Koval uses she/her.",
            "Dr. Emil Sato uses he/him.",
            "It is the year 2342 aboard the deep-space survey vessel Meridian, holding silent orbit above the uncontacted ocean world Caldera IV.",
            "You are the Captain of the Meridian, respected by your small crew of four officers.",
            "The Meridian operates under a strict non-interference charter prohibiting exposure to pre-FTL civilizations.",
            "The Bridge connects via the forward lift to Engineering Deck (where Chief Engineer Nadia Koval is on duty) and via the port door to the Sensor Bay (where Dr. Emil Sato is analyzing telemetry)."
        ]

        return finish(
            setup: setup,
            player: player,
            location: bridgeName,
            placeDesc: setup.place,
            bible: "Year 2342 aboard the interstellar survey vessel Meridian in silent orbit above the uncontacted ocean world Caldera IV. A primitive high-altitude glider from the moon below has been swept into the upper atmosphere by a freak storm with roughly 18 minutes before upper-atmosphere shear tears its wings apart. As Captain, you can walk between The Bridge (Commander Tala Reyes and Helmsman Oren Pike), Engineering Deck (Chief Engineer Nadia Koval, forward lift off The Bridge), and the Sensor Bay (Dr. Emil Sato, port door off The Bridge) to work out a rescue that saves the pilot without revealing your ship.",
            clock: 21 * 60 + 15,
            eraDate: "Ship's Night Watch (21:15), 2342",
            spot: "in the captain's command chair on The Bridge",
            scene: "Soft amber telemetry glows across the quiet Bridge of the Meridian as a tiny primitive glider drifts across the viewscreen above storm-swirled Caldera IV—roughly 18 minutes before upper-atmosphere shear tears its wings apart. At the helm console ahead of you, Helmsman Oren Pike holds silent orbit with steady hands. Beside your command chair, Commander Tala Reyes studies her mission datapad, waiting for your word.",
            things: ["wide orbital viewscreen", "helm control console", "captain's command chair", "tactical and comms station", "mission status datapad"],
            ambience: "A low, comforting bridge hum, soft intermittent sonar-like telemetry chimes, and the quiet shuffle of boots on deck plating.",
            body: "alert and composed",
            feels: "steady, responsible, determined to find a humane solution",
            cast: [tala, oren, nadia, emil],
            whereabouts: [
                Whereabout(name: tala.name, at: "beside the captain's command chair", doing: "monitoring the orbital decay telemetry", here: true, engaged: true),
                Whereabout(name: oren.name, at: "at the helm control console", doing: "holding silent orbit above Caldera IV", here: true, engaged: false),
                Whereabout(name: nadia.name, at: "at the auxiliary deflector console", doing: "checking the auxiliary deflector relay tolerances", here: false, leftAt: engName, engaged: false),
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
            caseBoard: board,
            ledger: WorldLedger(
                countdown: WorldLedger.Countdown(
                    label: "glider enters upper-atmosphere shear",
                    dueAt: 21 * 60 + 15 + 18,
                    consequence: "upper-atmosphere shear tears the wooden glider's wings apart before it can be stabilized"
                )
            ),
            spatialFrame: .shipboard
        )
    }

    // MARK: - 6. Flight Director: Tranquility Loop (1971 NASA Mission Control Guided Adventure)

    private static func tranquilityLoop(setup: Experience, player: PlayerDetails) -> Adventure {
        let trenchName = "Mission Control Trench"
        let eecomName = "EECOM Simulation Bay"
        let loftName = "Flight Surgeon & Tracking Loft"

        // Room 1: Mission Control Trench (8×6 m)
        let wallScreen = obj("glowing lunar orbital track wall screen", icon: "shelf", x: 2, y: 0, w: 4, d: 1, blocks: .way, along: "wall", makeup: "wide blue-and-green back-lit plotting board showing Odyssey-4 approaching the lunar limb", state: "amber Cryo O2 alarm flashing")
        let capcomDesk = obj("CAPCOM communications console", icon: "desk", x: 1, y: 2, w: 2, d: 1, blocks: .way, makeup: "grey steel NASA console with green CRT monitor, push-to-talk switches, and white flight checklist binder")
        let capcomChair = obj("CAPCOM swivel chair", icon: "chair", x: 2, y: 3, facing: .n, makeup: "steel-framed turquoise vinyl swivel chair")
        let fidoDesk = obj("FIDO trajectory console", icon: "desk", x: 5, y: 2, w: 2, d: 1, blocks: .way, makeup: "green-phosphor IBM telemetry console with paper trajectory strip and brass slide rule")
        let fidoChair = obj("FIDO swivel chair", icon: "chair", x: 5, y: 3, facing: .n, makeup: "turquoise vinyl controller chair")
        let flightDesk = obj("Flight Director console", icon: "desk", x: 3, y: 4, w: 2, d: 1, blocks: .way, makeup: "elevated grey command console with headset jack panel, red countdown clock, and ceramic NASA coffee mug")
        let flightChair = obj("Flight Director chair", icon: "chair", x: 3, y: 5, facing: .n, makeup: "high-backed black vinyl swivel chair")
        let checklistBinder = obj("Odyssey-4 flight operations binder", icon: "small", x: 4, y: 4, on: flightDesk.id, makeup: "thick blue three-ring binder tabbed with yellow emergency checklists")

        // Room 2: EECOM Simulation Bay (8×6 m)
        let simBoard = obj("wired spacecraft switchboard simulator", icon: "bar", x: 2, y: 1, w: 4, d: 1, blocks: .way, makeup: "brushed aluminum Apollo switchboard mockup bristling with toggle breakers and colored jumper leads", state: "humming with live test amps")
        let ampChart = obj("hand-annotated amp-draw schematic", icon: "small", x: 3, y: 1, on: simBoard.id, makeup: "coffee-ringed blueprint sheet covered in red pencil amp sums")
        let toolRack = obj("oscilloscope and meter rack", icon: "shelf", x: 6, y: 0, w: 2, d: 1, blocks: .way, along: "wall", makeup: "towering steel rack of green-trace oscilloscopes and voltage meters")
        let coffeeTable = obj("metal utility table with percolator", icon: "table", x: 0, y: 4, w: 2, d: 1, blocks: .way, makeup: "scuffed grey utility table holding a bubbling glass coffee pot and paper cups")
        let simStool = obj("tall steel lab stool", icon: "stool", x: 5, y: 3, makeup: "rubber-footed metal workbench stool")

        // Room 3: Flight Surgeon & Tracking Loft (7×6 m)
        let bioConsole = obj("biomedical EKG telemetry console", icon: "desk", x: 1, y: 1, w: 2, d: 1, blocks: .way, makeup: "quiet medical console scrolling green ink EKG heart-rate strips and cabin CO2 readouts")
        let bioChair = obj("Flight Surgeon swivel chair", icon: "chair", x: 2, y: 2, facing: .n, makeup: "grey upholstered lab swivel chair")
        let goldstoneScreen = obj("Goldstone deep-space tracking monitor", icon: "desk", x: 4, y: 1, w: 2, d: 1, blocks: .way, makeup: "CRT dish-acquisition screen tracking signal elevation over the Mojave desert", state: "locking AOS window")
        let scrubberSpec = obj("lithium-hydroxide canister manual", icon: "small", x: 1, y: 1, on: bioConsole.id, makeup: "open technical manual detailing CO2 canister swap intervals")
        let observationGlass = obj("glass gallery rail overlooking the Trench", icon: "shelf", x: 2, y: 5, w: 3, d: 1, blocks: .way, along: "wall", makeup: "slanted acoustic glass rail looking straight down onto the glowing Trench below")

        let walt = personLore(
            name: "CAPCOM Walt Callahan",
            role: "your CAPCOM",
            desc: "Calm veteran astronaut manning the air-to-ground voice loop to Odyssey-4, trusted by both the flight crew and the Trench.",
            wants: "keep the voice link to Odyssey-4 rock-steady and deliver verified numbers without rattling the crew",
            privateLife: "He was backup pilot on Odyssey-4 and trained with both astronauts in the simulator for fourteen months.",
            ties: "Diane: respects her lightning-fast orbital math; Ray: trades coffee barbs across the loop; Hannah: trusts her quiet judgment on crew fatigue.",
            looks: "Square-jawed 39-year-old astronaut with close-cropped sandy hair and calm eyes crinkled from high-altitude sun.",
            wears: "Short-sleeved white Oxford shirt with pocket protector, slim dark tie, and single-ear NASA headset.",
            voice: "Calm, unhurried American baritone with dry test-pilot steadiness.",
            habit: "Clicks his mechanical pencil once before keying the air-to-ground push-to-talk switch.",
            depths: [
                "He promised Odyssey-4's commander's wife he'd bring her husband home in time for Thanksgiving dinner."
            ]
        )

        let diane = personLore(
            name: "FIDO Diane Mercer",
            role: "your Flight Dynamics Officer",
            desc: "Razor-sharp trajectory controller in the front Trench who double-checks IBM mainframe orbital burns on her slide rule.",
            wants: "plot an exact free-return burn window before Odyssey-4 slips behind the lunar limb",
            privateLife: "She started as a human computer at Langley before earning a seat in the front Trench and never lets a decimal slip past her.",
            ties: "Walt: feeds him clean burn pads; Ray: nudges him whenever power budgets affect thruster firing.",
            looks: "Focused 31-year-old woman with a dark bob tucked behind one ear for her headset and an ink smudge on her right thumb.",
            wears: "Tailored navy blazer over a crisp cream blouse with a single-ear headset.",
            voice: "Quick, crisp American alto with quiet precision.",
            habit: "Checks her mechanical slide rule even after the mainframe plots the trajectory.",
            depths: [
                "She keeps a worn pocket ephemeris from her first Mercury tracking shift taped inside her console drawer."
            ]
        )

        let ray = personLore(
            name: "EECOM Ray Kowalski",
            role: "your Electrical & Environmental Controller",
            desc: "Blunt, coffee-fueled electrical engineer down in the Simulation Bay who knows every breaker and amp draw aboard Odyssey-4 by heart.",
            wants: "prove every single power-down switch step on hardware so nobody cooks a bus or freezes a thruster",
            privateLife: "He grew up fixing generator rigs in Pittsburgh steel mills and treats every amp on a spacecraft like gold.",
            ties: "Walt: teases astronauts for flipping switches too fast; Hannah: respects her for keeping the cabin livable when he kills the heaters.",
            looks: "Rumpled 42-year-old engineer with rolled shirtsleeves, dark circles under sharp hazel eyes, and a stubby pencil behind his ear.",
            wears: "Wrinkled pale-blue dress shirt with loosened tie and scuffed wingtips.",
            voice: "Blunt, raspy American tenor with gruff humor.",
            habit: "Taps his knuckles against the steel simulator rack before throwing a breaker.",
            depths: [
                "He hand-built the backup breaker board in this sim bay over three weekends because he didn't trust paper diagrams alone."
            ]
        )

        let hannah = personLore(
            name: "Dr. Hannah Cho",
            role: "your Flight Surgeon",
            desc: "Composed, sharp-minded Flight Surgeon monitoring astronaut heart rates, cabin CO2 scrubbers, and Goldstone dish acquisition from the glass loft.",
            wants: "protect the crew's lungs and core temperature while giving Flight an honest medical Go",
            privateLife: "She specialized in high-altitude hypoxia medicine before joining NASA and knows cold, tired crews make fatal switch errors.",
            ties: "Ray: pushes back whenever his power cuts starve the cabin heaters; Walt: counts on his calm voice to keep crew pulse rates low.",
            looks: "Composed 36-year-old physician with dark hair pinned neat and calm dark eyes scanning paper strip-charts.",
            wears: "Crisp white lab coat over a slate blouse with a single-ear headset.",
            voice: "Warm, steady American mezzo with clinical clarity.",
            habit: "Traces EKG peaks gently with the cap of her fountain pen.",
            depths: [
                "She insisted on packing two extra lithium-hydroxide canisters on Odyssey-4 against objections over launch weight."
            ]
        )

        let pWalt = npcThing(walt.name, x: 2, y: 3, facing: .s, on: capcomChair.id, doing: "watching the amber Cryo O2 alarm on the CAPCOM loop", wearing: walt.wears, expression: "focused and steady", feeling: "alert", holding: ["mechanical pencil"])
        let pDiane = npcThing(diane.name, x: 5, y: 3, facing: .n, on: fidoChair.id, doing: "calculating the lunar limb LOS countdown", wearing: diane.wears, expression: "intent", feeling: "focused", holding: ["slide rule"])
        let pMe = playerThing(player.name, x: 3, y: 5, facing: .n, on: flightChair.id, doing: "seated at the Flight Director console on the Flight Loop", wearing: "crisp white short-sleeved shirt, dark tie, and single-ear Flight Director headset")

        let trenchRoom = Room(
            name: trenchName, type: "study", width: 8, depth: 6,
            inside: "Houston's Mission Operations Control Room 2 on the graveyard shift: dim acoustic ceiling tiles, glowing green CRT consoles, soft hum of IBM telemetry racks, faint smell of burnt percolator coffee, and the giant lunar track wall screen flashing an amber Cryo O2 warning.",
            outside: "Humid November midnight over the Houston Manned Spacecraft Center parking lot beyond the windowless bunker walls.",
            sound: "Quiet headset loop chatter, low electronic hum of CRT consoles, and the crisp click of telemetry relays.",
            doors: [
                Opening(wall: .east, at: 3, width: 1, leadsTo: eecomName),
                Opening(wall: .north, at: 7, width: 1, leadsTo: loftName),
            ],
            windows: [],
            things: [wallScreen, capcomDesk, capcomChair, fidoDesk, fidoChair, flightDesk, flightChair, checklistBinder, pWalt, pDiane, pMe],
            log: ["shell: Mission Control Trench (8 × 6 m)", "enter: CAPCOM Walt Callahan at CAPCOM console; FIDO Diane Mercer at FIDO console; you at the Flight Director console"],
            built: true,
            soundscape: "night"
        )

        // Note: Ray stands at (3,2) — clear of simStool at (5,3) (zero standing-on-seat overlap!).
        let pRay = npcThing(ray.name, x: 3, y: 2, facing: .n, doing: "testing toggle breakers on the spacecraft switchboard simulator", wearing: ray.wears, expression: "intense and wry", feeling: "determined", holding: ["red pencil"])
        let eecomRoom = Room(
            name: eecomName, type: "workshop", width: 8, depth: 6,
            inside: "A cramped, brightly lit backroom hardware bay packed with green-trace oscilloscopes, jumper cables, a full spacecraft breaker mockup, and a fiercely bubbling glass coffee percolator.",
            outside: "Concrete corridor behind Mission Control humming with air-conditioning chillers.",
            sound: "Crisp snap of toggle breakers, transformer buzz from the oscilloscope rack, and bubbling percolator coffee.",
            doors: [
                Opening(wall: .west, at: 3, width: 1, leadsTo: trenchName),
            ],
            windows: [],
            things: [simBoard, ampChart, toolRack, coffeeTable, simStool, pRay],
            log: ["shell: EECOM Simulation Bay (8 × 6 m)", "enter: EECOM Ray Kowalski at the wired spacecraft switchboard simulator"],
            built: true,
            soundscape: "night"
        )

        let pHannah = npcThing(hannah.name, x: 2, y: 2, facing: .n, on: bioChair.id, doing: "studying green EKG strip-charts beside the Goldstone dish feed", wearing: hannah.wears, expression: "calm and analytical", feeling: "focused", holding: ["fountain pen"])
        let loftRoom = Room(
            name: loftName, type: "study", width: 7, depth: 6,
            inside: "A quiet glass-walled observation gallery above the Trench, lit by soft emerald EKG traces and the Goldstone deep-space tracking display looking down over the flight controllers.",
            outside: "The glowing tiers of Mission Control Trench visible through slanted acoustic glass below.",
            sound: "Soft tick of paper strip-chart styluses and faint pulse tones from the biomedical monitor.",
            doors: [
                Opening(wall: .south, at: 3, width: 1, leadsTo: trenchName),
            ],
            windows: [],
            things: [bioConsole, bioChair, goldstoneScreen, scrubberSpec, observationGlass, pHannah],
            log: ["shell: Flight Surgeon & Tracking Loft (7 × 6 m)", "enter: Dr. Hannah Cho at the biomedical EKG telemetry console"],
            built: true,
            soundscape: "night"
        )

        let board = (setup.caseBoard ?? CuratedExperiences.tranquilityLoopBoard).resetForExport()

        let facts = [
            "CAPCOM Walt Callahan uses he/him.",
            "FIDO Diane Mercer uses she/her.",
            "EECOM Ray Kowalski uses he/him.",
            "Dr. Hannah Cho uses she/her.",
            "It is November 1971 in Mission Operations Control Room 2 (MOCR-2) in Houston, Texas on the graveyard shift.",
            "You are Flight Director ('Flight'), leading the White Team during Apollo-era lunar orbital relay mission Odyssey-4.",
            "Every controller wears a corded headset wired into the Flight Director Loop for voice intercom across rooms.",
            "Mission Control Trench connects east to the EECOM Simulation Bay (EECOM Ray Kowalski) and north up glass stairs to the Flight Surgeon & Tracking Loft (Dr. Hannah Cho)."
        ]

        return finish(
            setup: setup,
            player: player,
            location: trenchName,
            placeDesc: setup.place,
            bible: "November 1971, Houston NASA Mission Operations Control Room 2 (MOCR-2). As Flight Director on the graveyard shift, lunar orbital flight Odyssey-4 just lost Cryo O2 Tank 2 on the far side of the Moon with 22 minutes until Loss of Signal. Coordinate CAPCOM Walt Callahan and FIDO Diane Mercer in the Mission Control Trench, EECOM Ray Kowalski in the EECOM Simulation Bay (east corridor), and Dr. Hannah Cho in the Flight Surgeon & Tracking Loft (north glass stairs) to verify a 12-amp survival bus, crew CO2 clearance, and Goldstone AOS burn window to bring Odyssey-4 home.",
            clock: 2 * 60 + 18,
            eraDate: "Graveyard shift (about 2:18 AM), November 1971",
            spot: "seated at the Flight Director console facing the glowing orbital track wall screen",
            scene: "Amber warning lamps pulse across the dim tiers of Mission Control as the digital countdown toward lunar Loss of Signal ticks down. On the giant plotting wall ahead, Odyssey-4's green arc nears the dark edge of the Moon. Down in the front Trench, FIDO Diane Mercer bends over her slide rule while CAPCOM Walt Callahan clicks his mechanical pencil once and turns toward your Flight console, headset poised on the loop.",
            things: ["glowing lunar orbital track wall screen", "CAPCOM communications console", "FIDO trajectory console", "Flight Director console", "Odyssey-4 flight operations binder"],
            ambience: "Quiet headset loop chatter, low electronic hum of CRT consoles, faint burnt coffee, and crisp relay clicks.",
            body: "alert and steady, single-ear NASA headset fitted snugly over one ear",
            feels: "focused, calm under pressure, determined to bring the crew home",
            cast: [walt, diane, ray, hannah],
            whereabouts: [
                Whereabout(name: walt.name, at: "at the CAPCOM communications console", doing: "monitoring the Cryo O2 alarm on the air-to-ground loop", here: true, engaged: true),
                Whereabout(name: diane.name, at: "at the FIDO trajectory console", doing: "calculating the lunar limb LOS countdown", here: true, engaged: false),
                Whereabout(name: ray.name, at: "at the wired spacecraft switchboard simulator", doing: "testing toggle breakers for a safe amp budget", here: false, leftAt: eecomName, engaged: false),
                Whereabout(name: hannah.name, at: "at the biomedical EKG telemetry console", doing: "watching crew heart rates and Goldstone dish acquisition", here: false, leftAt: loftName, engaged: false),
            ],
            facts: facts,
            room: trenchRoom,
            nameless: false,
            extraRooms: [eecomRoom, loftRoom],
            extraPlaces: [
                (eecomName, "Cramped backroom simulator bay packed with green-trace oscilloscopes, jumper cables, a spacecraft breaker mockup, and bubbling coffee.", ["wired spacecraft switchboard simulator", "hand-annotated amp-draw schematic", "oscilloscope and meter rack"], "Crisp snap of toggle breakers, oscilloscope hum, and bubbling percolator coffee."),
                (loftName, "Quiet glass-walled medical and tracking gallery overlooking the Trench with emerald EKG strip-charts and the Goldstone deep-space dish feed.", ["biomedical EKG telemetry console", "Goldstone deep-space tracking monitor", "lithium-hydroxide canister manual"], "Soft tick of paper strip-chart styluses and faint biomedical pulse tones.")
            ],
            caseBoard: board,
            ledger: WorldLedger(
                countdown: WorldLedger.Countdown(
                    label: "Odyssey-4 hits lunar Loss of Signal (LOS)",
                    dueAt: 2 * 60 + 18 + 22,
                    consequence: "Odyssey-4 slips behind the Moon without a verified power-down or burn pad"
                )
            )
        )
    }

    // MARK: - 7. Butte de Warlencourt: The Durham Line (WWI 1916 DLI Guided Adventure)

    private static func warlencourt(setup: Experience, player: PlayerDetails) -> Adventure {
        let dugoutName = "Company Dugout"
        let fireBayName = "Snag Trench Fire-Bay"
        let sapName = "Signals & Aid Sap"

        // Room 1: Company Dugout (8×6 m) — NO modern radio/phone words so CastMap keeps physical trench runners!
        let mapCrate = obj("mud-spattered ammunition map table", icon: "table", x: 3, y: 2, w: 2, d: 1, blocks: .way, makeup: "upended wooden Vickers crate covered with a linen trench map of Le Sars and the Butte de Warlencourt")
        let lantern = obj("swaying brass hurricane lamp", icon: "small", x: 3, y: 2, on: mapCrate.id, makeup: "soot-smudged tin hurricane lantern", state: "casting warm amber light over the wet map")
        let timberBunk = obj("canvas wire-netting bunk", icon: "sofa", x: 0, y: 0, w: 2, d: 1, blocks: .way, along: "wall", makeup: "damp chicken-wire bunk tucked under chalk-dusted shoring timbers")
        let rationShelf = obj("timber ration and flare shelf", icon: "shelf", x: 5, y: 0, w: 2, d: 1, blocks: .way, along: "wall", makeup: "rough pine shelf stacked with bully-beef tins, dry wool socks, and brass Very flare cartridges")
        let campStool = obj("folding canvas camp stool", icon: "stool", x: 2, y: 3, makeup: "mud-splashed timber and canvas camp stool")

        // Room 2: Snag Trench Fire-Bay (8×6 m)
        let parapet = obj("sandbagged front parapet", icon: "bar", x: 1, y: 0, w: 6, d: 1, blocks: .way, along: "wall", makeup: "stacked wet hessian sandbags and chalk revetments facing the Butte de Warlencourt")
        let periscope = obj("timber box trench periscope", icon: "small", x: 3, y: 0, on: parapet.id, makeup: "mud-streaked wooden twin-mirror periscope braced on the sandbags", state: "angled toward the misty chalk mound")
        let veryCase = obj("brass Very flare pistol and cartridge box", icon: "small", x: 5, y: 0, on: parapet.id, makeup: "heavy brass signal pistol beside green and white signal cartridges")
        let rifleRack = obj("mud-caked duckboard firing step", icon: "shelf", x: 1, y: 1, w: 4, d: 1, blocks: .none, makeup: "slippery wooden slatted duckboards above ankle-deep chalk water")
        let ammoBox = obj("wooden .303 ammunition crate", icon: "stool", x: 6, y: 3, makeup: "heavy stenciled timber cartridge crate")

        // Room 3: Signals & Aid Sap (7×6 m)
        let signalBench = obj("plank Fullerphone telegraph bench", icon: "desk", x: 2, y: 1, w: 3, d: 1, blocks: .way, makeup: "rough timber bench holding a brass-keyed Fullerphone buzzer set and damp copper wire spools")
        let rangeTable = obj("B Battery artillery range table", icon: "small", x: 3, y: 1, on: signalBench.id, makeup: "rain-spotted card showing compass bearings and 18-pounder zero-line pins")
        let tommyCooker = obj("sputtering Tommy cooker and tin mug", icon: "table", x: 5, y: 4, w: 1, d: 1, blocks: .way, makeup: "solid-fuel pocket spirit stove warming a billy of weak sweet tea")
        let stretcherRack = obj("rolled canvas stretchers and bandage box", icon: "shelf", x: 0, y: 0, w: 2, d: 1, blocks: .way, along: "wall", makeup: "two muddy canvas stretchers leaning beside field dressings and iodine bottles")
        let signalCrate = obj("signaller's upturned cable crate", icon: "chair", x: 3, y: 2, facing: .n, makeup: "sturdy wooden wire-drum box used as a seat")

        let halstead = personLore(
            name: "Captain Arthur Halstead",
            role: "your Company Commander",
            desc: "Tired, decent 27-year-old British officer of the 8th Battalion Durham Light Infantry who relies deeply on your seasoned Sergeant's judgment.",
            wants: "bring Corporal Harrison's missing wiring patrol safely back before the 05:30 barrage opens",
            privateLife: "He taught Latin at a small school near Durham City before enlisting in 1914 and writes personal letters home for every wounded man in B Company.",
            ties: "Tommy: watches over the lad like a younger brother; Alfie: values his blunt honesty on the firing step; Jack: trusts his cool hands on the Fullerphone wire.",
            looks: "Lean 27-year-old English officer with hollow eyes from three wet nights on the Somme and a trim fair moustache streaked with chalk dust.",
            wears: "Mud-splashed British officer's khaki service tunic with Sam Browne belt, Webley holster, and Brodie steel helmet.",
            voice: "Quiet, clipped British English baritone—educated Durham grammar-school accent, steady under strain.",
            habit: "Checks his luminous trench wristwatch against the hurricane lamp flame.",
            depths: [
                "He still carries a folded postcard of Durham Cathedral's nave tucked inside his map case."
            ]
        )

        let tommy = personLore(
            name: "Private Tommy Fenwick",
            role: "your Company Runner",
            desc: "Loyal, earnest 19-year-old Durham pit lad serving as Company Runner—fast on slippery duckboards and eager to prove himself.",
            wants: "carry your word cleanly up the trench and see Corporal Harrison's patrol make it back alive",
            privateLife: "He worked as a pony-putter down a coal pit outside Bishop Auckland before joining the 8th Durhams, and Harrison's brother married his older sister.",
            ties: "Captain Halstead: jumps sharp to his orders; Alfie: gets teased kindly by Alfie for ducking too low in the sap.",
            looks: "Wiry 19-year-old lad with mud up to his puttees, freckles pale beneath the brim of his Brodie steel helmet.",
            wears: "Heavy damp khaki serge tunic with Durham Light Infantry brass bugle collar badges, canvas webbing pouches, and Brodie helmet.",
            voice: "Quick, earnest Northern English Durham accent with nervous warmth.",
            habit: "Keeps one thumb tucked under his canvas dispatch-pouch strap.",
            depths: [
                "He promised his mam in Bishop Auckland he'd keep his boots greased and stick close to the Sergeant."
            ]
        )

        let alfie = personLore(
            name: "Corporal Alfie Briggs",
            role: "your Section Corporal",
            desc: "Weathered 38-year-old ex-Sunderland shipwright holding the Snag Trench Fire-Bay periscope post with dry County Durham humor and iron nerves.",
            wants: "watch the Butte de Warlencourt mist like a hawk and get Harrison's three lads safely back over the parapet",
            privateLife: "He riveted tramp steamers on the River Wear at Sunderland for fifteen years before the war and keeps dry Woodbines wrapped in oilskin.",
            ties: "Jack: shares weak tea off Jack's Tommy cooker on the midnight watch; Tommy: looks out for the boy even while ribbing him.",
            looks: "Stocky, weathered 38-year-old Northern Englishman with a grey-stubbled jaw and squint-lines from staring through rain and mist.",
            wears: "Sodden khaki greatcoat over webbing, Brodie helmet strapped crooked, and a grey woollen muffler round his neck.",
            voice: "Dry, gravelly Northern English Sunderland accent with wry pit-and-shipyard humor.",
            habit: "Wipes rainwater off the box-periscope mirror with a grubby sleeve.",
            depths: [
                "He's been with the 8th Durhams since the Ypres Salient in '15 and quietly remembers every lad from his home street."
            ]
        )

        let jack = personLore(
            name: "Signaller Jack Mercer",
            role: "your Company Signaller",
            desc: "Cool-headed 25-year-old former Darlington railway telegraphist keeping the damp copper Fullerphone line alive in the Signals & Aid Sap.",
            wants: "splice the severed battery wire and get the corrected range bearing through to B Battery before 05:30",
            privateLife: "He worked the night telegraph box on the North Eastern Railway at Darlington and can read faint buzzer dots even under heavy shelling.",
            ties: "Alfie: relies on Alfie's periscope bearings to pin the map; Captain Halstead: brings him range slips the second the line clears.",
            looks: "Slim 25-year-old Englishman with ink-and-mud stained fingers and pale intense eyes blinking in the candlelit sap.",
            wears: "Mud-caked khaki serge tunic with blue-and-white signaller's crossed-flags sleeve badge and a rolled wool scarf.",
            voice: "Measured, steady Northern English Darlington accent, crisp when tapping Morse.",
            habit: "Tests wire tension gently between thumb and forefinger while listening to the Fullerphone buzz.",
            depths: [
                "He still wears his father's brass railway pocket watch inside his tunic to time barrage lifts to the second."
            ]
        )

        // Zero standing-on-seat overlaps: Halstead at (4,3), Tommy at (1,3), You at (3,4) — campStool is at (2,3).
        let pHalstead = npcThing(halstead.name, x: 4, y: 3, facing: .s, doing: "studying the mud-creased trench map by hurricane lamp", wearing: halstead.wears, expression: "grave and steady", feeling: "anxious", holding: ["trench map"])
        let pTommy = npcThing(tommy.name, x: 1, y: 3, facing: .e, doing: "waiting by the dugout steps with his canvas dispatch pouch", wearing: tommy.wears, expression: "alert and tense", feeling: "eager", holding: ["dispatch pouch"])
        let pMe = playerThing(player.name, x: 3, y: 4, facing: .n, doing: "standing on the damp duckboards of the Company Dugout", wearing: "mud-spattered British Sergeant's khaki serge tunic with three chevrons, DLI bugle cap badge, webbing, and Brodie helmet")

        let dugoutRoom = Room(
            name: dugoutName, type: "study", width: 8, depth: 6,
            inside: "A low timber-shored dugout cut into wet Somme chalk beneath corrugated iron: a swaying brass hurricane lamp lights a mud-creased trench map of Le Sars and the Butte de Warlencourt on an ammunition crate, smelling of damp wool, wet chalk, and paraffin.",
            outside: "Cold November drizzle drumming on sandbags and distant 18-pounder thuds rolling across the Le Sars ridge.",
            sound: "Steady drizzle on corrugated iron, damp drips off the timbers, and the dull thump of distant Somme guns.",
            doors: [
                Opening(wall: .north, at: 3, width: 1, leadsTo: fireBayName),
                Opening(wall: .east, at: 3, width: 1, leadsTo: sapName),
            ],
            windows: [],
            things: [mapCrate, lantern, timberBunk, rationShelf, campStool, pHalstead, pTommy, pMe],
            log: ["shell: Company Dugout (8 × 6 m)", "enter: Captain Arthur Halstead by the map crate; Private Tommy Fenwick by the steps; you on the duckboards"],
            built: true,
            soundscape: "rain_indoors"
        )

        // Alfie stands at (3,2) facing north toward the periscope parapet (clear of ammoBox at (6,3)).
        let pAlfie = npcThing(alfie.name, x: 3, y: 2, facing: .n, doing: "peering through the timber box periscope into the mist toward the Butte", wearing: alfie.wears, expression: "squinting and watchful", feeling: "steady", holding: ["SMLE rifle"])
        let fireBayRoom = Room(
            name: fireBayName, type: "workshop", width: 8, depth: 6,
            inside: "An open-air mud-and-chalk fire-bay in Snag Trench lined with wet hessian sandbags, slippery duckboards, a wooden box periscope propped on the parapet, and a brass Very flare case tucked in a dry niche.",
            outside: "Grey pre-dawn rain and low mist drifting over flooded shell craters toward the pale 50-foot chalk mound of the Butte de Warlencourt and German Gird Trench wire.",
            sound: "Soft hiss of November rain on steel helmets, squelching mud, and the occasional distant pop of a German star-shell.",
            doors: [
                Opening(wall: .south, at: 3, width: 1, leadsTo: dugoutName),
            ],
            windows: [],
            things: [parapet, periscope, veryCase, rifleRack, ammoBox, pAlfie],
            log: ["shell: Snag Trench Fire-Bay (8 × 6 m)", "enter: Corporal Alfie Briggs on the duckboards by the box periscope"],
            built: true,
            soundscape: "rain_indoors"
        )

        // Jack sits on signalCrate at (3,2) facing the Fullerphone telegraph bench at (2..4, 1).
        let pJack = npcThing(jack.name, x: 3, y: 2, facing: .n, on: signalCrate.id, doing: "scraping mud off severed copper leads beside the Fullerphone buzzer set", wearing: jack.wears, expression: "concentrated", feeling: "determined", holding: ["wire cutters"])
        let sapRoom = Room(
            name: sapName, type: "workshop", width: 7, depth: 6,
            inside: "A narrow candlelit timbered gallery smelling of damp earth, solder, and sweet weak tea simmering on a sputtering Tommy cooker beside rolled canvas stretchers and the brass-keyed Fullerphone telegraph bench.",
            outside: "Muffled Somme drizzle and the soft tremble of chalk dust sifting down between roof planks.",
            sound: "Faint dry click of the Fullerphone brass key, gentle hiss of the Tommy cooker, and dripping water in the sump.",
            doors: [
                Opening(wall: .west, at: 3, width: 1, leadsTo: dugoutName),
            ],
            windows: [],
            things: [signalBench, rangeTable, tommyCooker, stretcherRack, signalCrate, pJack],
            log: ["shell: Signals & Aid Sap (7 × 6 m)", "enter: Signaller Jack Mercer seated at the plank Fullerphone telegraph bench"],
            built: true,
            soundscape: "rain_indoors"
        )

        let board = (setup.caseBoard ?? CuratedExperiences.warlencourtBoard).resetForExport()

        let facts = [
            "Captain Arthur Halstead uses he/him.",
            "Private Tommy Fenwick uses he/him.",
            "Corporal Alfie Briggs uses he/him.",
            "Signaller Jack Mercer uses he/him.",
            "It is 04:45 AM on 5 November 1916 during the Battle of the Somme, in Snag Trench north-east of Le Sars, France.",
            "You are a Sergeant of the 1/8th Battalion, Durham Light Infantry (151st Brigade, 50th Northumbrian Division), serving alongside the 6th and 9th Durham battalions.",
            "Ahead across flooded mud and chalk rises the Butte de Warlencourt—a 50-foot ancient chalk burial mound fortified by German dugouts and Gird Trench.",
            "There are no portable voice wireless sets in 1916 trenches: messages travel by foot runner (Private Tommy Fenwick), Fullerphone telegraph wire, Aldis shutter lamp, or Very flare pistol.",
            "Company Dugout connects north up wet duckboard steps to Snag Trench Fire-Bay (Corporal Alfie Briggs) and east through a timbered gallery to the Signals & Aid Sap (Signaller Jack Mercer)."
        ]

        return finish(
            setup: setup,
            player: player,
            location: dugoutName,
            placeDesc: setup.place,
            bible: "04:45 AM, 5 November 1916 — Snag Trench, north-east of Le Sars on the Somme front, facing the fortified chalk mound of the Butte de Warlencourt. As a Sergeant of the 8th Battalion, Durham Light Infantry (151st Brigade, 50th Northumbrian Division), Corporal Harrison's 3-man wiring patrol is still missing in no-man's-land with an 18-pounder barrage set to open at 05:30 and the battery wire cut. Work with Captain Arthur Halstead and runner Private Tommy Fenwick in the Company Dugout, climb north to Corporal Alfie Briggs in Snag Trench Fire-Bay, and go east to Signaller Jack Mercer in the Signals & Aid Sap to locate the patrol, shift B Battery's range, and bring your Durham lads home before stand-to.",
            clock: 4 * 60 + 45,
            eraDate: "Pre-dawn rain (about 4:45 AM), 5 November 1916",
            spot: "standing on the damp duckboards of the Company Dugout facing the map crate",
            scene: "Cold November rain drums on the corrugated iron overhead as the hurricane lamp sways above a mud-creased trench map of Le Sars and the Butte de Warlencourt. Beside the duckboard steps, young runner Private Tommy Fenwick grips his wet canvas dispatch pouch. Captain Arthur Halstead glances up from his luminous wristwatch, lines of sleeplessness deep around his eyes, and looks straight to you—his steady Durham Sergeant.",
            things: ["mud-spattered ammunition map table", "swaying brass hurricane lamp", "canvas wire-netting bunk", "timber ration and flare shelf"],
            ambience: "Steady November drizzle on corrugated iron, damp drips off chalk-dusted timbers, smell of wet wool and paraffin, and distant Somme guns.",
            body: "cold and rain-chilled in damp khaki serge, Brodie helmet chinstrap unbuckled, steady on your feet",
            feels: "grimly steady, protective of your Durham lads, determined not to leave anyone out in the chalk",
            cast: [halstead, tommy, alfie, jack],
            whereabouts: [
                Whereabout(name: halstead.name, at: "by the mud-spattered ammunition map table", doing: "studying the trench map of Le Sars and the Butte", here: true, engaged: true),
                Whereabout(name: tommy.name, at: "by the dugout steps", doing: "waiting with his canvas dispatch pouch", here: true, engaged: false),
                Whereabout(name: alfie.name, at: "by the timber box trench periscope", doing: "watching the misty chalk craters toward the Butte", here: false, leftAt: fireBayName, engaged: false),
                Whereabout(name: jack.name, at: "at the plank Fullerphone telegraph bench", doing: "scraping mud off severed copper battery leads", here: false, leftAt: sapName, engaged: false),
            ],
            facts: facts,
            room: dugoutRoom,
            nameless: false,
            extraRooms: [fireBayRoom, sapRoom],
            extraPlaces: [
                (fireBayName, "Open-air mud-and-chalk fire-bay in Snag Trench with wet hessian sandbags, slippery duckboards, a box periscope angled at the Butte de Warlencourt, and brass Very flare cartridges.", ["sandbagged front parapet", "timber box trench periscope", "brass Very flare pistol and cartridge box"], "Hiss of November rain on steel helmets, squelching mud, and distant star-shells."),
                (sapName, "Candlelit timbered signals and aid gallery with a brass-keyed Fullerphone telegraph bench, B Battery range table, simmering Tommy cooker, and rolled stretchers.", ["plank Fullerphone telegraph bench", "B Battery artillery range table", "sputtering Tommy cooker and tin mug"], "Dry click of the Fullerphone brass key, hissing Tommy cooker, and dripping chalk water.")
            ],
            caseBoard: board,
            ledger: WorldLedger(
                countdown: WorldLedger.Countdown(
                    label: "05:30 creeping barrage opens",
                    dueAt: 5 * 60 + 30,
                    consequence: "B Battery's 18-pounders shell Corporal Harrison's patrol in the chalk crater"
                )
            )
        )
    }
}
