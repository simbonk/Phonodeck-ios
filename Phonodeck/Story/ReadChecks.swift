import Foundation

/// Checks for how the app reads the model's answers, run at launch in debug builds and again for
/// each overnight report. Each case is an answer written the way a small model really writes it:
/// a different key, a first name, a question mark, a bare true. The Nov 26 run lost "who is here"
/// and "where is Dolores" to a strict reading, and the reply left people out; these keep that from
/// coming back without a word. A failure is printed to the console and kept in `failures`.
@MainActor
enum ReadChecks {
    static private(set) var failures: [String] = []
    static private(set) var count = 0

    static func run() {
        var bad: [String] = []
        var n = 0
        func check(_ ok: Bool, _ what: @autoclosure () -> String) {
            n += 1
            if !ok { bad.append(what()) }
        }

        let cast = ["Dolores Reyes", "Elias Crane", "Mary Crane", "Arthur Hale"]
        let menu = cast + ["brass key", "the Velvet Thorn"]
        let places = ["The Velvet Thorn", "Back Alley"]
        typealias L = Looks.Look

        // The lookups, under any key and in any spelling.
        func looks(_ m: [String: Any], _ want: [L]) {
            let got = StoryEngine.readLooks(JSONExtract.plainKeys(m), menu: menu, cast: cast)
            check(got == want, "readLooks(\(m)) gave \(got.map(\.text)), wanted \(want.map(\.text))")
        }
        looks(["look": ["who is here"]], [L(kind: .whoIsHere)])
        looks(["lookup": "who is here"], [L(kind: .whoIsHere)])
        looks(["Lookups": ["Who's here?", "where is Dolores"]], [L(kind: .whoIsHere), L(kind: .whereIs, target: "Dolores Reyes")])
        looks(["look": ["Who else is here?"]], [L(kind: .whoIsHere)])
        looks(["look": ["Elias Crane"]], [L(kind: .lookAt, target: "Elias Crane")])
        looks(["look": ["look at the brass key"]], [L(kind: .lookAt, target: "brass key")])
        looks(["look": ["look at: Dolores"]], [L(kind: .lookAt, target: "Dolores Reyes")])
        looks(["look": "who is here, the time"], [L(kind: .whoIsHere), L(kind: .time)])
        looks(["look": ["time", "ways out", "Outside."]], [L(kind: .time), L(kind: .waysOut), L(kind: .outside)])
        looks(["look": ["backstory of Mr. Hale"]], [L(kind: .backstory, target: "Arthur Hale")])
        looks(["looks": ["Where's Mary?"]], [L(kind: .whereIs, target: "Mary Crane")])
        looks(["look": ["remember the studio"]], [L(kind: .remember, target: "the studio")])
        // Words that fit two people, or nobody, are not guessed.
        looks(["look": ["where is Crane"]], [])
        looks(["look": ["the moon landing"]], [])
        looks(["look": []], [])

        // A person or a place, however the form names them.
        for (raw, want) in [("Dolores", "Dolores Reyes"), ("dolores, the bartender", "Dolores Reyes"), ("Mr. Hale", "Arthur Hale"),
                            ("Mary Crane", "Mary Crane"), ("elias", "Elias Crane"), ("Crane", ""), ("nobody", ""), ("", "")] {
            let got = Looks.person(raw, in: cast)
            check(got == want, "Looks.person(\"\(raw)\") gave \"\(got)\", wanted \"\(want)\"")
        }
        for (raw, want) in [("the velvet thorn", "The Velvet Thorn"), ("Velvet Thorn.", "The Velvet Thorn"), ("back alley", "Back Alley"), ("the kitchen", "")] {
            let got = Looks.place(raw, in: places)
            check(got == want, "Looks.place(\"\(raw)\") gave \"\(got)\", wanted \"\(want)\"")
        }

        // Fields written as other JSON types.
        check(JSONExtract.text(true) == "yes", "text(true) should be yes")
        check(JSONExtract.text(["Dolores"]) == "Dolores", "text([\"Dolores\"]) should be Dolores")
        check(JSONExtract.text(3) == "3", "text(3) should be 3")
        check(JSONExtract.text(nil) == "", "text(nil) should be empty")
        check(JSONExtract.text(" Elias \n") == "Elias", "text should trim")
        check(JSONExtract.flag("Yes") == true, "flag(\"Yes\") should be true")
        check(JSONExtract.flag(false) == false, "flag(false) should be false")
        check(JSONExtract.flag(0) == false, "flag(0) should be false")
        check(JSONExtract.flag("maybe") == nil, "flag(\"maybe\") should be nil")
        let keys = JSONExtract.plainKeys(["New Place": "the cellar", "also-to": "Mary", "Look": ["the time"]])
        check(JSONExtract.text(keys["new_place"]) == "the cellar", "plainKeys should read \"New Place\" as new_place")
        check(JSONExtract.text(keys["also_to"]) == "Mary", "plainKeys should read \"also-to\" as also_to")
        check(keys["look"] != nil, "plainKeys should read \"Look\" as look")
        // A real reply from a model that ignored the grammar, end to end through the JSON reader.
        if let m = JSONExtract.object("Sure! ```json\n{\"To\": \"Dolores\", \"lookup\": [\"Who is here?\", \"where is Elias\"],}\n```") {
            let k = JSONExtract.plainKeys(m)
            check(Looks.person(JSONExtract.text(k["to"]), in: cast) == "Dolores Reyes", "the fenced reply's \"To\" should be Dolores Reyes")
            let got = StoryEngine.readLooks(k, menu: menu, cast: cast)
            check(got == [L(kind: .whoIsHere), L(kind: .whereIs, target: "Elias Crane")], "the fenced reply's lookups gave \(got.map(\.text))")
        } else {
            check(false, "JSONExtract.object couldn't read a fenced reply with a trailing comma")
        }

        // Where people are: a single object, keys in capitals, "yes" for true.
        let one = StoryEngine.whereabouts(["Name": "Dolores Reyes", "where": "behind the bar", "with_player": "yes"])
        check(one.count == 1 && one.first?.here == true, "whereabouts of a single object gave \(one.count) people")
        let two = StoryEngine.whereabouts([["name": "Elias Crane", "where": "by the door", "with_player": false],
                                           ["name": "Mary Crane", "where": "upstairs", "with_player": 0]])
        check(two.count == 2 && two.allSatisfy { $0.here == false }, "whereabouts with false and 0 should be two people, not here")


        // He and she after a name said inside someone's speech belong to the speaker (Nov 27).
        let walter = Continuity.pronounCounts(in: "\"Walter's right there behind you,\" she says softly. \"And the costumer? She's got her sketchbook open.\"", for: "Walter Pruitt", others: ["Walter", "Dolores"])
        check(walter.she == 0, "the speaker's \"she says\" was counted for Walter (\(walter.she))")
        let elias = Continuity.pronounCounts(in: "Elias sets down the tool. \"Fine,\" he says, and he turns back.", for: "Elias Crane", others: ["Elias"])
        check(elias.he == 2, "Elias's own \"he says\" should count (\(elias.he))")
        // Role-named newcomer ("The old man") must never match bare "The" or steal the speaker's "she/her".
        let oldMan = Continuity.pronounCounts(in: "She pushes it across the counter, then spins back to face the old man, gesturing with her free hand. \"If he starts talking,\" she says.", for: "The old man", others: ["Marlene", "Sal", "man"])
        check(oldMan.she == 0, "Marlene's \"she/her\" was counted for The old man (\(oldMan.she))")

        // speaksForPlayer must never flag an NPC saying "You said earlier..." inside spoken quotes.
        check(!Continuity.speaksForPlayer("She leans forward. \"You said earlier you didn't have much.\" Her eyes search yours."), "NPC quote starting with \"You said\" should not trigger speaksForPlayer")
        check(Continuity.speaksForPlayer("\"I'll take coffee,\" you say softly."), "narration tag \"you say\" after quote should trigger speaksForPlayer")
        check(Continuity.selfIntroduction("What's your name? My name is bob.") == "Bob", "lowercase self-introduction 'my name is bob' should return Bob")
        check(StoryEngine.hasSpokenQuestion("He sets the glass down. \"Where'd you blow in from, Bob?\""), "quoted question should trigger hasSpokenQuestion")
        check(!StoryEngine.hasSpokenQuestion("He sets the glass down. \"Coffee's still hot.\""), "statement without question mark should not trigger hasSpokenQuestion")

        // VoiceCast clause-aware speaker attribution, shared surname, & distinct voice assignment.
        let vcCast = [
            LoreEntry(name: "Walter Pruitt", kind: .person, role: "the bartender"),
            LoreEntry(name: "Dolores Reyes", kind: .person, role: "the friendly regular"),
        ]
        let vcFacts = ["Walter Pruitt uses he/him.", "Dolores Reyes uses she/her."]
        let vc = VoiceCast.build(cast: vcCast, facts: vcFacts, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "Walter Pruitt")
        check(vc.characters.allSatisfy { $0.kokoroVoice != "am_michael" }, "VoiceCast should not collide with narrator am_michael")
        check(Set(vc.characters.map(\.kokoroVoice)).count == 2, "VoiceCast should give distinct Kokoro voices to Walter and Dolores")
        let s1 = vc.matchSpeaker(in: "He turns to the neighbor stools where the friendly regular hums, then back to you.")
        check(s1?.name == "Walter Pruitt", "subordinate mention of regular should not steal speaker from Walter (got \(s1?.name ?? "nil"))")
        var inQ = false
        var curSp: String? = "Walter Pruitt"
        let segs = vc.segment("\"My name's Dolores,\" the friendly regular says.", inQuote: &inQ, currentSpeaker: &curSp)
        check(segs.first(where: \.isDialogue)?.speaker?.name == "Dolores Reyes", "post-quote tag should attribute quote to Dolores")
        // Streamed sentence splitting must keep post-quote dialogue tags ("the bartender asks") attached.
        let openQuote = "\"Care for a refill while that storm keeps us all indoors?\" the bartender asks, finally setting his glass down.\n"
        if let cut = Narrator.sentenceEnd(in: openQuote) {
            let chunk = String(openQuote[..<cut])
            check(chunk.contains("the bartender asks"), "Narrator.sentenceEnd split before post-quote tag: \"\(chunk)\"")
            var inQ2 = false
            var curSp2: String? = "Dolores Reyes"
            let segs2 = vc.segment(chunk, inQuote: &inQ2, currentSpeaker: &curSp2)
            check(segs2.first(where: \.isDialogue)?.speaker?.name == "Walter Pruitt", "post-quote tag \"the bartender asks\" should override Dolores to Walter")
        } else {
            check(false, "Narrator.sentenceEnd returned nil on completed quote with tag")
        }
        // Batched LLM quote-speaker attribution maps each quote 1-to-1 to its assigned speaker.
        let banter = "He wipes a glass. \"Rough night out there.\" She laughs softly. \"You should see the studio lot.\" He nods. \"Coffee's on.\""
        let qs = VoiceCast.extractQuotes(banter)
        check(qs.count == 3, "extractQuotes should find 3 quotes (got \(qs.count))")
        let attrSegs = vc.segmentAttributed(banter, quoteSpeakers: ["Walter Pruitt", "Dolores Reyes", "Walter Pruitt"]).filter(\.isDialogue)
        check(attrSegs.map { $0.speaker?.name ?? "" } == ["Walter Pruitt", "Dolores Reyes", "Walter Pruitt"],
              "segmentAttributed speakers mismatch: \(attrSegs.map { $0.speaker?.name ?? "nil" })")

        // Two-male shared-surname cast (Earl Hollis & Marcus Hollis) with empty defaultSpeaker.
        let hollisCast = [
            LoreEntry(name: "Earl Hollis", kind: .person, role: "the old barber"),
            LoreEntry(name: "Marcus Hollis", kind: .person, role: "the young apprentice"),
        ]
        let hollisFacts = ["Earl Hollis uses he/him.", "Marcus Hollis uses he/him."]
        let hvc = VoiceCast.build(cast: hollisCast, facts: hollisFacts, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "")
        check(hvc.matchSpeaker(in: "Inside, Hollis watches you settle back into the leather.")?.name == "Earl Hollis", "shared surname Hollis should resolve to senior barber Earl Hollis")
        check(hvc.matchSpeaker(in: "You step across the linoleum as you approach the stool where the old barber sits.")?.name == "Earl Hollis", "single unambiguous character mention should resolve to Earl Hollis")

        // Fire hydrant must not map to indoor fireplace.
        check(Rules.icon(for: "a fire hydrant") != "fireplace", "fire hydrant should not map to fireplace (got \(Rules.icon(for: "a fire hydrant")))")

        // RoomBuilder room-type library & unknown-room fallback detection.
        for (place, wantType) in [
            ("La Boulangerie", "bakery"), ("The Little Bakery", "bakery"),
            ("The Corner Café", "café"), ("The Dining Room", "dining room"),
            ("The Public Library", "library"), ("The Clockmaker's Workshop", "workshop"),
            ("The Grand Lobby", "lobby"), ("The Stone Chapel", "chapel"),
            ("The Train Car", "train car"), ("The Back Porch", "porch"),
            ("The Brass Observatory", "other"), ("The Photo Darkroom", "other"),
        ] {
            let got = RoomBuilder.type(for: place)
            check(got == wantType, "RoomBuilder.type(for: \"\(place)\") gave \"\(got)\", wanted \"\(wantType)\"")
        }

        // All curated PrebuiltWorlds load with valid maps, casts, doors, clocks, and clean city · year badges.
        check(CuratedExperiences.all.count == 8, "Expected 8 curated experiences, got \(CuratedExperiences.all.count)")
        for exp in CuratedExperiences.all {
            let built = PrebuiltWorlds.adventure(for: exp, player: PlayerDetails(name: "", age: 0, gender: "", interest: ""))
            check(built != nil, "PrebuiltWorlds missing for \(exp.title)")
            if let a = built, let r = a.room {
                check(r.player != nil, "Prebuilt \(exp.title) missing player on map")
                check(a.cast.count >= 2, "Prebuilt \(exp.title) has fewer than 2 cast (\(a.cast.count))")
                check(r.objects.count >= 3, "Prebuilt \(exp.title) has too few objects (\(r.objects.count))")
                check(!r.doors.isEmpty, "Prebuilt \(exp.title) missing doors")
                check(a.clock != nil, "Prebuilt \(exp.title) missing clock")
                let badge = Fovea.settingBadge(a)
                if !Fovea.year(a).isEmpty {
                    check(badge.contains(" · ") && !Fovea.city(a).isEmpty,
                          "Prebuilt \(exp.title) settingBadge should include city and year (got \"\(badge)\")")
                } else {
                    check(!badge.isEmpty, "Prebuilt \(exp.title) settingBadge should be non-empty")
                }
            }
        }

        // Player references ("you (the rifleman)", "The you (the rifleman)") must never become NPCs.
        for ref in ["you", "you (the rifleman)", "The you (the rifleman)", "the player", "yourself"] {
            check(StoryEngine.isPlayerReference(ref, playerName: ""), "isPlayerReference(\"\(ref)\") should be true")
        }
        check(StoryEngine.isPlayerReference("Simon", playerName: "Simon Vance"), "isPlayerReference should match player's first name")
        for npc in ["the widow", "the young man", "another soldier", "Mother"] {
            check(!StoryEngine.isPlayerReference(npc, playerName: "Simon Vance"), "isPlayerReference(\"\(npc)\") should be false")
        }

        // Portrait life/depths packed into a single comma- or period-separated string must unpack into separate tiers.
        let packedDepths = ["I hope the dry cloak will keep my daughter warm before her wedding day, I wish my other son had come back from his fight instead of dying at Gettysburg, nobody knows how often I sit awake listening to the rain"]
        let unpackedDepths = StoryEngine.unpackSentences(packedDepths, max: 3)
        check(unpackedDepths.count == 3, "unpackSentences should split comma-spliced depths into 3 items (got \(unpackedDepths.count))")
        let packedLife = ["Mother was a baker's daughter who fled the city for this quiet roadside, she remembers tasting her mother's sugar-cake recipe during winter storms, she is proud that her stall survived the war"]
        let unpackedLife = StoryEngine.unpackSentences(packedLife, max: 3)
        check(unpackedLife.count == 3, "unpackSentences should split comma-spliced life into 3 items (got \(unpackedLife.count))")
        let alreadySplit = ["First depth sentence.", "Second depth sentence.", "Third depth sentence."]
        check(StoryEngine.unpackSentences(alreadySplit, max: 3) == alreadySplit, "unpackSentences should keep already-split arrays intact")

        // Generic salvageJSON must recover "things" and portrait fields when a response truncates mid-array.
        let cutRoom = """
        { "things": [ { "name": "the long wooden counter", "sort": "furniture", "kind": "counter", "len": 6, "stools": 0, "who": "Mother" }, { "name": "the damp wool apron", "sort": "worn", "kind": "other", "len": 1, "stools": 0, "who": "Mother" }, { "name": "rusty tin coffee cu
        """
        let salvagedRoom = StoryEngine.salvageJSON(cutRoom)
        let salvagedThings = ((salvagedRoom["things"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        check(salvagedThings.count == 2 && (salvagedThings.first?["name"] as? String) == "the long wooden counter",
              "salvageJSON should recover 2 complete room things from truncated JSON (got \(salvagedThings.count))")
        let cutShell = #"{"where":"indoors","type":"shop","width":6,"depth":5,"doors":[{"wall":"west","leads_to":"street"}],"windows":[{"wall":"east","view":"wo"#
        let salvagedShell = StoryEngine.salvageJSON(cutShell)
        check((salvagedShell["width"] as? Int) == 6 && ((salvagedShell["doors"] as? [Any])?.count == 1),
              "salvageJSON should recover numbers and finished arrays from truncated room shell")

        // AI SceneTransition parser & hard invariants (stay / return / new + companion togetherness).
        let stVisited = ["The Left Bank Bookshop"]
        let stPresent = ["Margot Fairley"]
        let stNew = StoryEngine.parseSceneTransition(
            #"{"move":"new","place":"The Corner Restaurant","type":"dining room","indoors":"yes","with_you":["Margot"],"together":"yes"}"#,
            currentLocation: "Rain-slicked left bank street", visitedPlaces: stVisited, presentPeople: stPresent
        )
        check(stNew?.mode == .newPlace && stNew?.place == "The Corner Restaurant" && stNew?.roomType == "dining room" && stNew?.indoors == true
              && stNew?.companions == ["Margot Fairley"] && stNew?.together == true,
              "parseSceneTransition new restaurant failed: \(String(describing: stNew))")
        let stSlip = StoryEngine.parseSceneTransition(
            #"{"move":"return","place":"The Corner Restaurant","type":"dining room","indoors":"yes","with_you":["Margot Fairley"],"together":"no"}"#,
            currentLocation: "Rain-slicked left bank street", visitedPlaces: stVisited, presentPeople: stPresent
        )
        check(stSlip?.mode == .newPlace && stSlip?.place == "The Corner Restaurant",
              "parseSceneTransition should promote unvisited return destination to newPlace: \(String(describing: stSlip))")
        let stReturn = StoryEngine.parseSceneTransition(
            #"{"move":"return","place":"left bank bookshop","type":"","indoors":"","with_you":["Margot Fairley"],"together":"no"}"#,
            currentLocation: "Rain-slicked left bank street", visitedPlaces: stVisited, presentPeople: stPresent
        )
        check(stReturn?.mode == .returning && stReturn?.place == "The Left Bank Bookshop",
              "parseSceneTransition return to visited bookshop failed: \(String(describing: stReturn))")
        let stStay = StoryEngine.parseSceneTransition(
            #"{"move":"stay","place":"","type":"","indoors":"","with_you":[],"together":"no"}"#,
            currentLocation: "The Left Bank Bookshop", visitedPlaces: [], presentPeople: stPresent
        )
        check(stStay?.mode == .stay && stStay?.place == "", "parseSceneTransition stay failed: \(String(describing: stStay))")

        // Immovable street/room fixtures must never be placed in someone's hands.
        check(!StoryEngine.holdable("a brass street lamp"), "street lamp must never be holdable")
        check(!StoryEngine.holdable("a wooden bench"), "wooden bench must never be holdable")
        check(!StoryEngine.holdable("a wet newspaper rack"), "newspaper rack must never be holdable")
        check(StoryEngine.holdable("a leather notebook"), "leather notebook should remain holdable")

        // Restaurant room type & Fovea.bare article cleanup.
        check(RoomBuilder.type(for: "The Left Bank Bistro") == "restaurant", "bistro should map to restaurant type")
        check(RoomBuilder.type(for: "The Corner Restaurant") == "restaurant", "restaurant should map to restaurant type")
        check(Fovea.bare("another table") == "the table", "Fovea.bare should not produce 'the another table'")

        // replyWindow preserves full ~2,100-char arrival replies and keeps the tail on very long replies.
        let longArrival = String(repeating: "Bookshop departure sentence. ", count: 60) + "Inside the restaurant, a waiter approaches with a tray."
        check(StoryEngine.replyWindow(longArrival, max: 3200) == longArrival, "replyWindow should keep normal arrival replies completely intact")
        let hugeReply = String(repeating: "Bookshop departure. ", count: 220) + "FINAL_ARRIVAL_WAITER_MARKER"
        let windowed = StoryEngine.replyWindow(hugeReply, max: 1200)
        check(windowed.contains("FINAL_ARRIVAL_WAITER_MARKER"), "replyWindow must preserve the arrival tail when truncating")

        // Separate-building entrance door must open onto the street, never directly back into the previous building.
        check(StoryEngine.expectedEntranceBack(from: "The Left Bank Bookshop", wayInExists: false, wayOutLeadsTo: "rain-slicked Left Bank street") == "rain-slicked Left Bank street",
              "separate building should open onto the street, not back into the previous building")
        check(StoryEngine.expectedEntranceBack(from: "The Left Bank Bookshop", wayInExists: true, wayOutLeadsTo: "rain-slicked Left Bank street") == "The Left Bank Bookshop",
              "directly connected room should open back into the previous room")

        // AI redraw people parser: accepts waiter + patrons with pronouns/holding, filters player & existing cast & vague plurals.
        let redrawPeopleJSON = """
        {"people":[
          {"name":"a waiter","role":"waiter","pronouns":"he/him","staff":"yes","doing":"approaching with a tray","holding":"a tray"},
          {"name":"The patron by the window","role":"diner","pronouns":"she/her","staff":"no","doing":"dining quietly over wine","holding":"a wine glass"},
          {"name":"Margot Fairley","role":"bookshop owner","pronouns":"she/her","staff":"no","doing":"standing","holding":""},
          {"name":"you","role":"the player","pronouns":"he/him","staff":"no","doing":"standing","holding":""},
          {"name":"patrons","role":"crowd","pronouns":"they/them","staff":"no","doing":"talking","holding":""}
        ]}
        """
        let parsedLocals = StoryEngine.parseRedrawPeople(redrawPeopleJSON, playerName: "Sam", existingCast: ["Margot Fairley", "Théo Lambert"])
        check(parsedLocals.count == 2, "parseRedrawPeople should keep 2 valid locals (got \(parsedLocals.count))")
        if parsedLocals.count == 2 {
            check(parsedLocals[0].name == "The waiter" && parsedLocals[0].staff && parsedLocals[0].pronouns == "he/him" && parsedLocals[0].holding == "a tray",
                  "parseRedrawPeople waiter mismatch: \(parsedLocals[0])")
            check(parsedLocals[1].name == "The patron by the window" && !parsedLocals[1].staff && parsedLocals[1].pronouns == "she/her",
                  "parseRedrawPeople patron mismatch: \(parsedLocals[1])")
        }

        // Single-companion scene transition leaves uninvited background character behind.
        let stSoloWithHost = StoryEngine.parseSceneTransition(
            #"{"move":"new","place":"The Left Bank Bistro","type":"restaurant","indoors":"yes","with_you":["Margot Fairley"],"together":"yes"}"#,
            currentLocation: "The Left Bank Bookshop", visitedPlaces: [], presentPeople: ["Margot Fairley", "Théo Lambert"]
        )
        check(stSoloWithHost?.companions == ["Margot Fairley"] && stSoloWithHost?.roomType == "restaurant" && stSoloWithHost?.together == true,
              "parseSceneTransition should keep only invited companion: \(String(describing: stSoloWithHost))")

        // Zone.parse must preserve explicit table targets over generic area words ("at a window table" -> .at("window table")).
        check(Zone.parse("at a window table") == .at("window table"), "Zone.parse('at a window table') gave \(String(describing: Zone.parse("at a window table")))")
        check(Zone.parse("at the centre table") == .at("centre table"), "Zone.parse('at the centre table') gave \(String(describing: Zone.parse("at the centre table")))")
        check(Zone.parse("near the window") == .window, "Zone.parse('near the window') should still be .window")

        // Restaurant template builds horizontal wall counter + 2 chairs per dining table, and Adventure.zone
        // must never confuse "by the window" with "The waiter".
        var bistro = RoomBuilder.shell(name: "The Saint-Germain Bistro", type: "restaurant", size: "large", from: "Left Bank street", metres: (12, 8))
        bistro.doors = [Opening(wall: .west, at: 4, leadsTo: "Left Bank street"), Opening(wall: .north, at: 6, leadsTo: "Kitchen")]
        bistro.windows = [Opening(wall: .south, at: 6, width: 2, view: "wet cobblestones")]
        RoomBuilder.furnish(&bistro, RoomBuilder.template("restaurant").pieces)
        let counterObj = bistro.objects.first { $0.icon == "counter" }
        check(counterObj != nil && counterObj!.w == 3 && counterObj!.d == 1,
              "restaurant service counter should be horizontal 3×1 along wall (got \(counterObj.map { "\($0.w)×\($0.d)" } ?? "nil"))")
        let chairCount = bistro.objects.filter { $0.icon == "chair" }.count
        check(chairCount >= 6, "restaurant template should place 2 chairs per table (>=6, got \(chairCount))")
        let bistroPlayer = Thing(kind: .player, name: "You", x: 3, y: 4)
        let bistroMargot = Thing(kind: .person, name: "Margot Fairley", x: 4, y: 4)
        let bistroWaiter = Thing(kind: .person, name: "The waiter", x: 5, y: 2)
        bistro.things += [bistroPlayer, bistroMargot, bistroWaiter]
        let parsedCornerWindow = Adventure.zone(from: "in the cozy corner by the window", in: bistro)
        check(parsedCornerWindow != .beside("The waiter"),
              "Adventure.zone('in the cozy corner by the window') must not match 'The waiter' (got \(String(describing: parsedCornerWindow)))")
        // Standing staff placed with allowSit: false must never auto-sit on a nearby chair.
        Placer.placePerson(&bistro, bistroWaiter, zone: .at("the service counter"), allowSit: false)
        check(bistro.named("The waiter")?.on == nil, "standing waiter placed with allowSit:false must stay standing")
        // Curated placement menu should list tables cleanly without duplicate generic chairs or bare walls.
        let pMenu = Zone.placementMenu(bistro, includePeople: true, includeBareWalls: false)
        check(pMenu.contains("at the window table") && !pMenu.contains("by the east wall"),
              "placementMenu should feature tables and omit bare walls: \(pMenu)")

        // Unified AI RoomArrangement: "We take a seat in the cozy corner by the window" moves & seats BOTH you and Margot at the same table.
        let arrParsed = StoryEngine.parseRoomArrangement(
            #"{"moves":"yes","where":"at the window table","posture":"sitting","companion_comes":"yes","companion_posture":"sitting","facing":"Margot Fairley"}"#
        )
        check(arrParsed != nil && arrParsed!.moves && arrParsed!.posture == .sitting && arrParsed!.companionComes && arrParsed!.companionPosture == .sitting,
              "parseRoomArrangement failed: \(String(describing: arrParsed))")
        if let arr = arrParsed, let sampleSetup = CuratedExperiences.all.first {
            var adv = Adventure(setup: sampleSetup, title: "Test", minutes: 15)
            adv.location = bistro.name
            adv.rooms = [bistro]
            adv.roomID = bistro.id
            adv.whereabouts = [Whereabout(name: "Margot Fairley", at: bistro.name, here: true, engaged: true)]
            let res = StoryEngine.applyRoomArrangement(&adv, arr, targetName: "Margot Fairley")
            let meNow = adv.room?.player
            let margotNow = adv.room?.named("Margot Fairley")
            check(res.changed && meNow?.on != nil && margotNow?.on != nil && meNow?.on != margotNow?.on,
                  "applyRoomArrangement should seat both player and companion on two distinct chairs (me:\(String(describing: meNow?.on)), margot:\(String(describing: margotNow?.on)))")
            if let rAfter = adv.room, let meNow, let margotNow, let wt = rAfter.named("window table") {
                check(RoomGrid.distance(meNow, wt) <= 2.0 && RoomGrid.distance(margotNow, wt) <= 2.0,
                      "both player and companion should be seated right at the window table")
            }
        }

        // Redraw people location/posture clues, layout check fixes, and sticky holding release parser.
        let hintedLocals = StoryEngine.parseRedrawPeople(
            #"{"people":[{"name":"a waiter","role":"waiter","pronouns":"he/him","staff":"yes","where_hint":"behind the service counter","sitting":"no","doing":"wiping glasses","holding":"a cloth"},{"name":"The woman with fur-lined gloves","role":"patron","pronouns":"she/her","staff":"no","where_hint":"at a window table","sitting":"yes","doing":"sipping coffee","holding":"a coffee cup"}]}"#,
            playerName: "Sam", existingCast: ["Margot Fairley"]
        )
        check(hintedLocals.count == 2 && hintedLocals[0].whereHint == "behind the service counter" && !hintedLocals[0].sitting
              && hintedLocals[1].whereHint == "at a window table" && hintedLocals[1].sitting,
              "parseRedrawPeople should preserve where_hint and sitting clues: \(hintedLocals)")
        let fixes = StoryEngine.parseRedrawLayoutFixes(
            #"{"fixes":[{"name":"The waiter","where":"behind the service counter","sitting":"no","facing":"the centre"}]}"#
        )
        check(fixes.count == 1 && fixes[0].name == "The waiter" && !fixes[0].sitting && fixes[0].whereText == "behind the service counter",
              "parseRedrawLayoutFixes failed: \(fixes)")
        check(StoryEngine.releasedHolding("'nothing' (she set the novel down)"), "releasedHolding should accept quoted 'nothing' with note")
        check(StoryEngine.releasedHolding("she set the novel down"), "releasedHolding should accept separated 'set <obj> down'")
        check(!StoryEngine.releasedHolding("menu"), "releasedHolding should be false for 'menu'")
        check(!StoryEngine.releasedHolding("same as before"), "releasedHolding should be false for 'same as before'")

        // Fixed bar/tabletop fixtures must never be holdable; inline markdown asterisks must be stripped.
        check(!StoryEngine.holdable("the brass taps and steaming coffee pot"), "brass taps must not be holdable")
        check(!StoryEngine.holdable("warm green glass bar lamp"), "bar lamp must not be holdable")
        check(!StoryEngine.holdable("crackling brass-horn gramophone"), "gramophone must not be holdable")
        check(StoryEngine.tidy("He sets it down with a soft *clink* and sighs **quietly**.") == "He sets it down with a soft clink and sighs quietly.",
              "tidy should strip inline markdown asterisks")

        // Fovea.items must preserve all character facts, wants, and ties (never wiped by 3-keyword age fact dedup).
        if let speakeasy = PrebuiltWorlds.adventure(for: CuratedExperiences.speakeasy, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
            let fItems = Fovea.items(speakeasy, input: "Tell me about her", asking: true)
            let joined = fItems.map(\.text).joined(separator: "\n")
            check(joined.contains("Bakersfield"), "Fovea.items dropped Walter's Bakersfield fact")
            check(joined.contains("1923"), "Fovea.items dropped Walter's ties with Dolores")
            check(joined.contains("What drives Walter Pruitt"), "Fovea.items dropped Walter's wants")

            // GridCheck.grounding includes Dolores's real outfit, dual-POV sightline, and room landmarks even on talk turns.
            let ground = GridCheck.grounding(in: speakeasy, focused: Fovea.facing(speakeasy), detailed: false, showReach: false).joined(separator: "\n")
            check(ground.lowercased().contains("mustard wool cardigan"), "GridCheck.grounding missing Dolores's real outfit: \(ground)")
            check(ground.contains("CAN see them clearly"), "GridCheck.grounding missing dual-POV partner sightline: \(ground)")
            check(ground.contains("Around the room"), "GridCheck.grounding missing compact room landmarks on talk turn")

            // AI-chosen room soundscape (no keyword regexes).
            check(AmbientSoundscape.mood(for: speakeasy) == .rainIndoors,
                  "Speakeasy room.soundscape should resolve to .rainIndoors (got \(AmbientSoundscape.mood(for: speakeasy)))")

            // Individual-question AI TurnRouter + specialist parsers.
            check(TurnRouter.resolvePerson("the bartender", in: speakeasy) == "Walter Pruitt",
                  "TurnRouter.resolvePerson('the bartender') should resolve Walter Pruitt")
            check(TurnRouter.resolvePerson("Dolores Vega (the friendly regular)", in: speakeasy) == "Dolores Vega",
                  "TurnRouter.resolvePerson with role parenthetical should resolve Dolores Vega")
            check(TurnRouter.resolvePerson("nobody", in: speakeasy) == nil,
                  "TurnRouter.resolvePerson('nobody') should be nil")

            let splitBoth = TurnRouter.splitTurn(
                input: "I stand up and approach the regular. Then I say: \"Good evening, my name is Simon.\"",
                parts: nil
            )
            check(splitBoth.did == "I stand up and approach the regular." && splitBoth.said == "Good evening, my name is Simon.",
                  "TurnRouter.splitTurn(action + Then I say) failed: \(splitBoth)")
            let splitSay = TurnRouter.splitTurn(input: "I say: \"What is she wearing?\"", parts: nil)
            check(splitSay.did.isEmpty && splitSay.said == "What is she wearing?",
                  "TurnRouter.splitTurn(I say only) failed: \(splitSay)")

            check(TurnRouter.parseMove(#"{"move":"in_room"}"#) == .inRoom, "TurnRouter.parseMove(in_room) failed")
            check(TurnRouter.parseMove(#"{"move":"leave_room"}"#) == .leaveRoom, "TurnRouter.parseMove(leave_room) failed")
            check(TurnRouter.parseMove(#"{"move":"stay"}"#) == .stay, "TurnRouter.parseMove(stay) failed")

            let whoAbout = TurnRouter.parseWho(#"{"to":"Walter Pruitt","about":"the friendly regular"}"#, in: speakeasy)
            check(whoAbout.to == "Walter Pruitt" && whoAbout.about == "Dolores Vega",
                  "TurnRouter.parseWho(asking Walter about Dolores) failed: \(whoAbout)")

            let whoRole = TurnRouter.parseWho(#"{"to":"the regular","about":"none"}"#, in: speakeasy)
            check(whoRole.to == "Dolores Vega" && whoRole.about.isEmpty,
                  "TurnRouter.parseWho(the regular) failed: \(whoRole)")

            let whoAll = TurnRouter.parseWho(#"{"to":"both","about":"none"}"#, in: speakeasy)
            check(whoAll.to == "Walter Pruitt" && whoAll.alsoTo == "Dolores Vega",
                  "TurnRouter.parseWho(both) should populate to and alsoTo: \(whoAll)")

            let flagsName = TurnRouter.parseFlags(#"{"inquiry":"no","extra":["name"]}"#)
            check(!flagsName.inquiry && flagsName.extras == [.name],
                  "TurnRouter.parseFlags(name only) failed: \(flagsName)")

            let flagsInq = TurnRouter.parseFlags(#"{"inquiry":"yes","extra":[]}"#)
            check(flagsInq.inquiry && flagsInq.extras.isEmpty,
                  "TurnRouter.parseFlags(inquiry only) failed: \(flagsInq)")

            // Adaptive routing mode selection (Individual recommended default, Auto MLX/GGUF split, Combined).
            check(!TurnRouter.usesCombined(mode: .individual, isGGUF: false) && !TurnRouter.usesCombined(mode: .individual, isGGUF: true),
                  "TurnRouter.usesCombined(.individual) must always be false")
            check(!TurnRouter.usesCombined(mode: .auto, isGGUF: false) && !TurnRouter.usesCombined(mode: .auto, isGGUF: true),
                  "TurnRouter.usesCombined(.auto) must default to step-by-step for both MLX and GGUF for reliable room moves")
            check(TurnRouter.usesCombined(mode: .combined, isGGUF: false),
                  "TurnRouter.usesCombined(.combined) must be true")
            let combinedDec = TurnRouter.parseDecision(
                #"{"move":"in_room","to":"Walter Pruitt","about":"none","inquiry":"no","extra":["item"]}"#,
                in: speakeasy
            )
            check(combinedDec?.move == .inRoom && combinedDec?.to == "Walter Pruitt" && combinedDec?.extras == [.item],
                  "TurnRouter.parseDecision(combined) failed: \(String(describing: combinedDec))")

            // Yes/no gate parser handles both keyed JSON objects and positional JSON arrays (common on MLX).
            let gateObj = Fovea.parseGateAnswer(#"{"1":"yes","2":"no","3":"yes"}"#)
            check((gateObj["1"] as? String) == "yes" && (gateObj["2"] as? String) == "no" && (gateObj["3"] as? String) == "yes",
                  "Fovea.parseGateAnswer(object) failed: \(gateObj)")
            let gateArr = Fovea.parseGateAnswer(#"["yes","no","yes"]"#)
            check((gateArr["1"] as? String) == "yes" && (gateArr["2"] as? String) == "no" && (gateArr["3"] as? String) == "yes",
                  "Fovea.parseGateAnswer(array) failed: \(gateArr)")

            // Person zone resolution preserves canonical capitalization ("beside Walter Pruitt", never "beside the walter pruitt").
            if let r = speakeasy.room {
                let z = Placer.resolveZone("beside Walter Pruitt", in: r)
                check(z?.text == "beside Walter Pruitt",
                      "Placer.resolveZone('beside Walter Pruitt').text should be 'beside Walter Pruitt', got \(String(describing: z?.text))")
            }

            let partialDrink = TurnRouter.parseItemAction(
                #"{"action":"hand_over","item":"glass of stout","recipient":"Dolores Vega","remaining":"glass of stout"}"#,
                in: speakeasy
            )
            check(partialDrink.kind == .handOver && partialDrink.item == "glass of stout" && partialDrink.recipient == "Dolores Vega" && partialDrink.remaining == "glass of stout",
                  "TurnRouter.parseItemAction(partial handoff) failed: \(partialDrink)")

            let castDep = TurnRouter.parseCastAction(#"{"event":"departure","who":"Dolores"}"#, in: speakeasy)
            check(castDep.leaving == ["Dolores Vega"] && castDep.joiningExisting.isEmpty && castDep.newcomers.isEmpty,
                  "TurnRouter.parseCastAction(legacy departure) failed: \(castDep)")
            let castArrDep = TurnRouter.parseCastAction(
                #"{"why":"Dolores leaves while a courier arrives.","joining_existing":[],"leaving":["Dolores Vega"],"newcomers":["courier in wet coat"]}"#,
                in: speakeasy
            )
            check(castArrDep.leaving == ["Dolores Vega"] && castArrDep.newcomers == ["courier in wet coat"] && castArrDep.joiningExisting.isEmpty,
                  "TurnRouter.parseCastAction(array format) failed: \(castArrDep)")
            check(StoryEngine.cleanSummaryText(#""\"You rush to Sensor Bay for information.\"}""#) == "You rush to Sensor Bay for information.",
                  "StoryEngine.cleanSummaryText must strip stray outer escaped quotes and trailing braces")
            let talkSys = Fovea.system(speakeasy, nameless: false, playerNamed: false, age: 0, talk: true)
            check(talkSys.contains("Use quotation marks ONLY for spoken character dialogue"),
                  "Fovea.system must include spoken-dialogue-only quotation marks rule")

            let nameIntro = TurnRouter.parseNameAction(#"{"asks_name":"self_intro","player_name":"Bob Cratchit"}"#)
            check(nameIntro.kind == .selfIntro && nameIntro.playerName == "Bob Cratchit",
                  "TurnRouter.parseNameAction(self_intro) failed: \(nameIntro)")

            let twSkip = TurnRouter.parseTimeWeather(#"{"skips_hours":3,"weather":"the rain stops"}"#)
            check(twSkip.skipsHours == 3 && twSkip.weather == "the rain stops",
                  "TurnRouter.parseTimeWeather failed: \(twSkip)")

            // Locomotion & map-driven perspective redraw:
            // 1. Walking beside someone behind a bar resolves strictly to the guest side (y == 2), never behind the bar (y == 0).
            if let r = speakeasy.room {
                let barGuest = Placer.cells(.beside("Walter Pruitt"), in: r, forPeople: true)
                check(!barGuest.isEmpty && barGuest.allSatisfy { $0.y >= 2 },
                      "Placer.cells(.beside(Walter Pruitt)) must stay on guest side of bar: \(barGuest)")
            }
            // 2. Walking from bar stool to Dolores with posture=.stays stands you up, relocates, engages Dolores, and redraws eye sightline.
            var walkAdv = speakeasy
            let toDolores = StoryEngine.RoomArrangement(
                moves: true, whereText: "beside Dolores Vega", posture: .stays,
                companionComes: false, companionPosture: .stays, facing: ""
            )
            let movedD = StoryEngine.applyRoomArrangement(&walkAdv, toDolores, targetName: "Walter Pruitt")
            check(movedD.changed && movedD.relocated && movedD.postureChanged && movedD.engagedPerson == "Dolores Vega",
                  "applyRoomArrangement(beside Dolores) should stand up, relocate, and engage Dolores: \(movedD)")
            if let meD = walkAdv.room?.player, let dol = walkAdv.room?.named("Dolores Vega") {
                check(meD.on == nil && RoomGrid.distance(meD, dol) <= 2.3,
                      "player should be standing beside Dolores (on=\(String(describing: meD.on)), dist=\(RoomGrid.distance(meD, dol)))")
            }
            check(walkAdv.whereabouts.first(where: { $0.name == "Dolores Vega" })?.engaged == true
                  && walkAdv.whereabouts.first(where: { $0.name == "Walter Pruitt" })?.engaged == false,
                  "whereabouts engagement should switch from Walter to Dolores after walking over")
            let redrawn = GridCheck.grounding(in: walkAdv, focused: Fovea.facing(walkAdv), detailed: true, showReach: true).joined(separator: "\n")
            check(redrawn.contains("From your eyes") && redrawn.contains("Dolores Vega"),
                  "detailed GridCheck.grounding after moving must include player eye sightline with Dolores: \(redrawn)")
            // 2b. Sitting down across from Dolores seats you at her booth/table right next to her.
            let sitDolores = StoryEngine.RoomArrangement(
                moves: true, whereText: "beside Dolores Vega", posture: .sitting,
                companionComes: false, companionPosture: .stays, facing: "Dolores Vega"
            )
            let satD = StoryEngine.applyRoomArrangement(&walkAdv, sitDolores, targetName: "Dolores Vega")
            check(satD.changed && satD.postureChanged && walkAdv.room?.player?.on != nil,
                  "applyRoomArrangement(sit beside Dolores) should seat player in booth/table: \(satD)")
            // 3. Walking back up to Walter lands on the guest side of the bar (never behind it) and re-engages Walter.
            let backToWalter = StoryEngine.RoomArrangement(
                moves: true, whereText: "beside Walter Pruitt", posture: .standing,
                companionComes: false, companionPosture: .stays, facing: ""
            )
            let movedW = StoryEngine.applyRoomArrangement(&walkAdv, backToWalter, targetName: "Dolores Vega")
            check(movedW.changed && movedW.relocated && movedW.engagedPerson == "Walter Pruitt",
                  "applyRoomArrangement(beside Walter) should relocate back to bar and engage Walter: \(movedW)")
            if let meW = walkAdv.room?.player {
                check(meW.y >= 2 && meW.on == nil,
                      "walking up to bartender must stay standing on guest side (y >= 2), got (\(meW.x),\(meW.y)) on=\(String(describing: meW.on))")
            }

            // Guided AI Inquiry Mode: shouldRun, category/target parsers, and ground-truth assembly.
            check(Inquiry.shouldRun(input: "I say: \"It’s dark in here. Can you tell me what that pretty lady over there is wearing??\"", parts: nil),
                  "Inquiry.shouldRun should trigger on outfit question")
            check(Inquiry.shouldRun(input: "Hey, what's going on in this room right now?", parts: nil),
                  "Inquiry.shouldRun should trigger on room question")
            check(!Inquiry.shouldRun(input: "Yes sir, just back from Vicksburg. We lost some good men down there.", parts: nil),
                  "Inquiry.shouldRun should skip plain conversational statement")
            check(!Inquiry.categoryPrompt(in: speakeasy, input: "What is going on?", partner: "Walter Pruitt").contains("- mission:"),
                  "Open-ended Experience Simulator must NOT include - mission: in Inquiry.categoryPrompt")
            let cats = Inquiry.parseCategories(#"{"needs":["clothing","relationship"]}"#)
            check(cats == [.clothing, .relationship], "Inquiry.parseCategories failed: \(cats)")
            let synCats = Inquiry.parseCategories(#"{"needs":["outfit","ties","recall"]}"#)
            check(synCats == [.clothing, .relationship, .pastDialogue], "Inquiry.parseCategories synonym mapping failed: \(synCats)")
            let objs = Inquiry.objectMenu(in: speakeasy)
            let targs = Inquiry.parseTargets(#"{"people":["Dolores Vega"],"objects":["crackling brass-horn gramophone"],"recall_query":"studio rent"}"#, in: speakeasy, objects: objs)
            check(targs.people == ["Dolores Vega"] && targs.objects == ["crackling brass-horn gramophone"] && targs.recallQuery == "studio rent",
                  "Inquiry.parseTargets failed: \(targs)")
            let assembled = Inquiry.assemble(in: speakeasy, partner: "Walter Pruitt", categories: [.clothing, .relationship], targets: targs)
            let secText = assembled.sections.joined(separator: "\n")
            check(secText.lowercased().contains("mustard wool cardigan") && secText.contains("1923") && secText.contains("CAN see them clearly"),
                  "Inquiry.assemble missing outfit/ties/dual-POV: \(secText)")
            check(assembled.askedAboutOthers == ["Dolores Vega"] && !assembled.askedPartnerLife,
                  "Inquiry.assemble should mark askedAboutOthers=[Dolores Vega] and askedPartnerLife=false")
            let roomInq = Inquiry.assemble(in: speakeasy, partner: "Walter Pruitt", categories: [.room], targets: Inquiry.Targets())
            check(roomInq.forceDetailedRoom && roomInq.sections.joined(separator: "\n").contains("gramophone"),
                  "Inquiry.assemble(.room) should set forceDetailedRoom and list room objects")

            // Looks.belongings must not match "has lived" / "has been" facts.
            var movedAdv = speakeasy
            movedAdv.roomID = UUID() // simulate being in another room where Walter isn't on the map
            let belong = Looks.answer(Looks.Look(kind: .belongings, target: "Walter Pruitt"), in: movedAdv).text
            check(!belong.contains("has lived") && belong.lowercased().contains("white shirt"),
                  "Looks.belongings should return card outfit and never 'has lived': \(belong)")
        }

        if let park = PrebuiltWorlds.adventure(for: CuratedExperiences.civilWarPark, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
            check(AmbientSoundscape.mood(for: park) == .forest,
                  "Civil War Park room.soundscape should resolve to .forest (got \(AmbientSoundscape.mood(for: park)))")
        }

        // Guided Multi-Room Adventures: First Light on the Halcyon (#1), The Quiet Orbit, Flight Director: Tranquility Loop, Butte de Warlencourt
        check(CuratedExperiences.guidedAdventures.count == 4 && CuratedExperiences.openExperiences.count == 4
              && CuratedExperiences.guidedAdventures.count + CuratedExperiences.openExperiences.count == CuratedExperiences.all.count
              && CuratedExperiences.guidedAdventures.first?.id == CuratedExperiences.firstLightHalcyon.id,
              "CuratedExperiences should cleanly partition into 4 guided adventures (Halcyon #1) and 4 open experiences")
        check(Cards.first("Dr. Emil Sato") == "Emil"
              && Cards.first("Chief Engineer Nadia Koval") == "Nadia"
              && Cards.first("Commander Tala Reyes") == "Tala"
              && Cards.first("Helmsman Oren Pike") == "Oren"
              && Cards.first("CAPCOM Walt Callahan") == "Walt"
              && Cards.first("FIDO Diane Mercer") == "Diane"
              && Cards.first("EECOM Ray Kowalski") == "Ray"
              && Cards.first("Captain Arthur Halstead") == "Arthur"
              && Cards.first("Private Tommy Fenwick") == "Tommy"
              && Cards.first("Corporal Alfie Briggs") == "Alfie"
              && Cards.first("Signaller Jack Mercer") == "Jack"
              && Cards.first("The police constable") == "constable",
              "Cards.first should strip titles/ranks/callsigns so regex/voice/fovea match given names")
        do {
            var pf = PresenceFilter(absent: [.init(name: "Dr. Emil Sato", at: "Sensor Bay")])
            let out1 = pf.feed("The door opens. Dr. Emil Sato is hunched over the console. Nadia looks up.")
            let out2 = pf.finish(restore: false)
            let combined = out1 + out2
            check(!combined.contains("Dr. Emil Sato") && combined.contains("Nadia looks up"),
                  "PresenceFilter must catch absent titled NPCs like 'Dr. Emil Sato is hunched over' without splitting on 'Dr.': \(combined)")
        }
        if var orbit = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
            check(orbit.rooms.count == 3, "The Quiet Orbit should have 3 prebuilt rooms, got \(orbit.rooms.count)")
            check(orbit.caseBoard?.clues.count == 3, "The Quiet Orbit should have 3 discovery plot points + Finale (4 total)")
            check(!orbit.body.lowercased().contains("command chair"), "Quiet Orbit initial body must not hardcode 'command chair': \(orbit.body)")
            // Zero-spoiler check: Emil's and Nadia's character depths must never spoil locked discoveries.
            if let emilCard = orbit.cast.first(where: { $0.name == "Dr. Emil Sato" }),
               let nadiaCard = orbit.cast.first(where: { $0.name == "Chief Engineer Nadia Koval" }) {
                check(!emilCard.depths.joined(separator: " ").localizedCaseInsensitiveContains("child"),
                      "Emil's depths must NOT spoil the feverish child before Sensor Bay discovery")
                check(!nadiaCard.depths.joined(separator: " ").localizedCaseInsensitiveContains("ion flare"),
                      "Nadia's depths must NOT spoil the ion-flare deflector before Engineering discovery")
            }
            let mp = TurnRouter.movePrompt(in: orbit, input: "We head down to engineering together.", parts: nil)
            check(mp.contains("EXITS / OTHER ROOMS") && mp.contains("Engineering Deck") && mp.contains("Sensor Bay"),
                  "TurnRouter.movePrompt must list connected rooms under EXITS / OTHER ROOMS so going to Engineering Deck returns leave_room")
            // Opening scene must keep "18 minutes" inside the 280-char Fovea.clip window so opening never invents "seconds to intercept".
            check(Fovea.clip(orbit.scene, 280).contains("18 minutes"),
                  "Quiet Orbit Fovea.clip(scene, 280) must contain '18 minutes': \(Fovea.clip(orbit.scene, 280))")
            // Anti-spoiler & presence-first: fresh CaseBoard (0 discoveries) gives quiet presence space with zero leaked secrets.
            if let b0 = orbit.caseBoard {
                check(b0.clues.allSatisfy { !$0.pull.isEmpty && !$0.hook.isEmpty && !$0.trigger.isEmpty },
                      "All Quiet Orbit plot points should define plot point (hook), trigger, and next step (pull)")
                let bridgeQuiet = b0.briefingLines(in: orbit, partner: "Commander Tala Reyes", room: "The Bridge", newlyUnlocked: []).joined(separator: "\n")
                check(!bridgeQuiet.contains("MISSION OBJECTIVE:") && bridgeQuiet.contains("PRESENCE FIRST:"),
                      "Fresh CaseBoard (0 discoveries) must be presence-first without loud checklist: \(bridgeQuiet)")
                let preLines = b0.briefingLines(in: orbit, partner: "Dr. Emil Sato", room: "Sensor Bay", newlyUnlocked: []).joined(separator: "\n")
                check(!preLines.contains("weather tower") && !preLines.contains("feverish child"),
                      "CaseBoard leaked locked Sensor Bay discovery before unlock!")
            }
            // Moving to Engineering Deck rejoins Chief Engineer Nadia Koval and clears stale addressee.
            orbit.location = "Engineering Deck"
            for i in orbit.whereabouts.indices where orbit.whereabouts[i].here != false {
                orbit.whereabouts[i].here = false; orbit.whereabouts[i].engaged = false
            }
            let rejoinedEng = StoryEngine.rejoin(&orbit)
            check(rejoinedEng.contains("Chief Engineer Nadia Koval"), "Moving to Engineering Deck should rejoin Nadia Koval: \(rejoinedEng)")
            let arr = StoryEngine.resolveArrivalAddressee(to: "Dr. Emil Sato", alsoTo: "", whereabouts: orbit.whereabouts)
            check(arr.to == "Chief Engineer Nadia Koval" && arr.autoEngageIndex != nil,
                  "resolveArrivalAddressee must drop stale previous-room addressee 'Dr. Emil Sato' and engage Nadia: \(arr)")
            if var b = orbit.caseBoard {
                // Plot Point 1 on Bridge: resolving orbital_decay emits DISCOVERY UNLOCKED and NEXT STEP
                // pointing strictly to Engineering Deck (ONLY one option — never Sensor Bay or Emil yet!).
                let openedBridge = [b.discover(id: "orbital_decay")].compactMap { $0 }
                check(openedBridge.contains(where: { $0.id == "orbital_decay" }), "Resolving orbital_decay on Bridge should mark it resolved")
                let pullLines = b.briefingLines(in: orbit, partner: "Commander Tala Reyes", room: "The Bridge", newlyUnlocked: openedBridge).joined(separator: "\n")
                check(pullLines.contains("DISCOVERY UNLOCKED") && pullLines.contains("NEXT STEP:") && pullLines.contains("stay seated")
                      && pullLines.contains("Engineering Deck") && !pullLines.contains("Sensor Bay") && !pullLines.contains("Emil"),
                      "Bridge Beat 1 must point ONLY to Engineering Deck (no two options / no Sensor Bay): \(pullLines)")
                var bridgeAdv = orbit
                bridgeAdv.location = "The Bridge"
                bridgeAdv.caseBoard = b
                let bridgeStatus = b.statusSummary(in: bridgeAdv)
                check(bridgeStatus.contains("Next step: Engineering Deck (Chief Engineer Nadia Koval)")
                      && !bridgeStatus.contains("Sensor Bay") && !bridgeStatus.contains("Other rooms:"),
                      "Bridge statusSummary after Beat 1 must show ONLY Engineering Deck as next step: \(bridgeStatus)")
                // Out-of-order guard: visiting Sensor Bay before Engineering Deck must NOT hook pilot_motive
                // and must redirect ONLY to Engineering Deck first (zero Sensor Bay spoilers).
                let earlySensorHook = b.hookLocal(room: "Sensor Bay", talkingTo: "Dr. Emil Sato")
                check(earlySensorHook.isEmpty && b.activeLocalPole(room: "Sensor Bay", talkingTo: "Dr. Emil Sato") == nil,
                      "Visiting Sensor Bay out of order before Engineering Deck must NOT hook or activate pilot_motive")
                let earlySensorLines = b.briefingLines(in: orbit, partner: "Dr. Emil Sato", room: "Sensor Bay", newlyUnlocked: []).joined(separator: "\n")
                check(earlySensorLines.contains("NEXT STEP FIRST:") && earlySensorLines.contains("Engineering Deck (Chief Engineer Nadia Koval, via The Bridge)")
                      && !earlySensorLines.contains("feverish child") && !earlySensorLines.contains("weather channel"),
                      "Early Sensor Bay visit must redirect cleanly to Engineering Deck first without spoilers: \(earlySensorLines)")

                // Plot Point 2 in Engineering Deck: silent arrival hooks tractor_flare WITHOUT solving it or pushing to Sensor Bay!
                let hookedEng = b.hookLocal(room: "Engineering Deck", talkingTo: "Chief Engineer Nadia Koval")
                check(hookedEng.contains(where: { $0.id == "tractor_flare" && $0.stage == .hooked && !$0.discovered }),
                      "Silent arrival at Engineering Deck must hook tractor_flare without resolving it")
                let stageALines = b.briefingLines(in: orbit, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: [], newlyHooked: hookedEng).joined(separator: "\n")
                check(stageALines.contains("SCENE HERE:") && !stageALines.contains("NEXT STEP:") && !stageALines.contains("PACING:"),
                      "Local hooked scene must frame situation and suppress next-room push: \(stageALines)")
                // Quirky / pirate-hat turn while hooked: stays present without shooing to Sensor Bay.
                let pirateLines = b.briefingLines(in: orbit, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: [], newlyHooked: []).joined(separator: "\n")
                check(pirateLines.contains("SCENE HERE (STILL OPEN):") && !pirateLines.contains("NEXT STEP:") && !pirateLines.contains("PACING:"),
                      "Off-topic/pirate-hat turn while local beat is hooked must stay present and suppress next-room push: \(pirateLines)")
                let collabQ = CaseBoard.collaborationPrompt(clue: hookedEng[0], partner: "Chief Engineer Nadia Koval", input: "I put on a pirate hat and ask for grog.", alreadyHooked: true)
                check(collabQ.contains("TRIGGER THAT UNCOVERS THE DISCOVERY:") && collabQ.contains(#""engaged":"yes or no""#),
                      "collaborationPrompt must present clear trigger check with think-first JSON")
                check(CaseBoard.parseCollaboration(#"{"why":"Player asked how to hide the beam.","engaged":"yes"}"#)
                      && !CaseBoard.parseCollaboration(#"{"why":"Player is joking with a pirate hat.","engaged":"no"}"#),
                      "parseCollaboration must parse why-prefixed engaged yes/no JSON")
                // Deterministic 0 ms object inspection trigger (e.g. "I check the console." in Sensor Bay).
                if let sensorBeat = b.clue(id: "pilot_motive") {
                    check(sensorBeat.matchesObjectInspection(in: "I check the console.", inspectedObjects: ["bio-telemetry console"]),
                          "Checking bio-telemetry console must deterministically trigger Sensor Bay discovery in 0 ms")
                    check(!sensorBeat.matchesObjectInspection(in: "I put on a pirate hat.", inspectedObjects: []),
                          "Unrelated pirate hat turn must NOT trigger object inspection")
                }
                // Collaborating resolves tractor_flare and hands off to Sensor Bay.
                let openedEng = [b.discover(id: "tractor_flare")].compactMap { $0 }
                check(openedEng.contains(where: { $0.id == "tractor_flare" && $0.stage == .resolved }),
                      "Collaborating with Nadia in Engineering should resolve tractor_flare")
                let stageCDLines = b.briefingLines(in: orbit, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: openedEng).joined(separator: "\n")
                check(stageCDLines.contains("DISCOVERY UNLOCKED") && stageCDLines.contains("NEXT STEP:") && stageCDLines.contains("Sensor Bay"),
                      "Resolving tractor_flare must emit DISCOVERY UNLOCKED and NEXT STEP to Sensor Bay: \(stageCDLines)")

                // Early-action warn-once -> commit-to-finale state machine (2/3 discoveries in, Sensor Bay unchecked).
                check(!CaseBoard.shouldCheckCommit(board: b, arrivedNow: false, spokeOnArrival: false, input: "I say: \"What options are there?\""),
                      "CaseBoard.shouldCheckCommit must skip pure questions")
                check(!CaseBoard.shouldCheckCommit(board: b, arrivedNow: true, spokeOnArrival: false, input: "I head back to the bridge."),
                      "CaseBoard.shouldCheckCommit must skip silent room arrivals")
                check(CaseBoard.shouldCheckCommit(board: b, arrivedNow: false, spokeOnArrival: false, input: "I say: \"Masked pull green light\""),
                      "CaseBoard.shouldCheckCommit should check non-question command once 2 leads are in")
                let warnLines = b.briefingLines(in: orbit, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: [], warnEarlyAction: true).joined(separator: "\n")
                check(warnLines.contains("EARLY COMMAND — WARN ONCE IN CHARACTER") && warnLines.contains("Sensor Bay (Dr. Emil Sato, via The Bridge)"),
                      "warnEarlyAction briefing must warn in character about next step Sensor Bay (Dr. Emil Sato, via The Bridge): \(warnLines)")
                check(!warnLines.contains("feverish child") && !warnLines.contains("shortwave"),
                      "warnEarlyAction briefing must NEVER leak locked clue details")
                let exploreLines = b.briefingLines(in: orbit, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: []).joined(separator: "\n")
                check(exploreLines.contains("NEXT STEP:") && exploreLines.contains("Sensor Bay (Dr. Emil Sato, via The Bridge)"),
                      "Exploration briefing must include NEXT STEP pointing to Sensor Bay: \(exploreLines)")
                let partialExec = b.briefingLines(in: orbit, partner: "Commander Tala Reyes", room: "The Bridge", newlyUnlocked: [], executingFinale: true).joined(separator: "\n")
                check(partialExec.contains("EXECUTE FINALE NOW") && partialExec.contains("BLIND OVERRIDE ACCEPTED") && partialExec.contains("unchecked rooms"),
                      "Early finale execution must resolve cleanly via blind override without spoiling unchecked rooms")

                // Inquiry .mission category + no outfit leak for characters in other rooms.
                orbit.caseBoard = b
                let missionPrompt = Inquiry.categoryPrompt(in: orbit, input: "I say: \"What options are there? What do we do next?\"", partner: "Chief Engineer Nadia Koval")
                check(missionPrompt.contains("- mission:"), "Inquiry.categoryPrompt must include mission category when CaseBoard is present")
                let parsedMission = Inquiry.parseCategories(#"{"needs":["mission"]}"#)
                let parsedSyn = Inquiry.parseCategories(#"{"needs":["options"]}"#)
                check(parsedMission == [.mission] && parsedSyn == [.mission] && !Inquiry.Category.mission.needsStep2,
                      "Inquiry.parseCategories must map mission/options to .mission with needsStep2=false")
                let missionInq = Inquiry.assemble(in: orbit, partner: "Chief Engineer Nadia Koval", categories: [.mission], targets: Inquiry.Targets())
                let missionText = missionInq.sections.joined(separator: "\n")
                check(missionText.contains("Next step: Sensor Bay (Dr. Emil Sato, via The Bridge)") && !missionText.contains("Other rooms:") && !missionText.contains("Wearing (exact)"),
                      "Inquiry.assemble(.mission) should report single Next step Sensor Bay via The Bridge with zero person outfits: \(missionText)")
                let awayTalaInq = Inquiry.assemble(in: orbit, partner: "Chief Engineer Nadia Koval", categories: [.activity, .relationship], targets: Inquiry.Targets(people: ["Commander Tala Reyes"]))
                let awayText = awayTalaInq.sections.joined(separator: "\n")
                check(!awayText.contains("Wearing (exact)") && !awayText.contains("Looks:"),
                      "Inquiry.assemble must NOT leak outfits/looks of an elsewhere character unless .clothing was asked: \(awayText)")
                // Roster-dump guard: when 4B dumps all 4 crew members for "I look at the bio scans.",
                // Inquiry.assemble must drop unreferenced cast instead of inflating the prompt.
                let rosterDump = Inquiry.assemble(
                    in: orbit,
                    partner: "Chief Engineer Nadia Koval",
                    categories: [.activity, .object],
                    targets: Inquiry.Targets(people: ["Commander Tala Reyes", "Helmsman Oren Pike", "Chief Engineer Nadia Koval", "Dr. Emil Sato"], objects: ["auxiliary deflector console"]),
                    input: "I look at the bio scans."
                )
                let dumpText = rosterDump.sections.joined(separator: "\n")
                check(!rosterDump.askedAboutOthers.contains("Commander Tala Reyes") && !rosterDump.askedAboutOthers.contains("Helmsman Oren Pike") && !dumpText.contains("Commander Tala Reyes"),
                      "Inquiry.assemble must filter out 4B full-roster dumps when nobody was named in input: \(rosterDump.askedAboutOthers)")
                // Engineering Deck briefing must NOT echo static Bridge signpost ("Check Engineering Deck")
                // and must show door-aware route to Sensor Bay via The Bridge.
                let engBriefing = b.briefingLines(in: orbit, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: []).joined(separator: "\n")
                check(engBriefing.contains("Sensor Bay (Dr. Emil Sato, via The Bridge)") && !engBriefing.contains("Check Engineering Deck"),
                      "Engineering Deck briefing must route Sensor Bay via The Bridge and omit static Bridge signpost: \(engBriefing)")
                // Room-topology 'connects via' facts must never be filed under an individual character's card.
                if let nadiaCard = orbit.cast.first(where: { $0.name == "Chief Engineer Nadia Koval" }) {
                    let nadiaFacts = Cards.facts(about: nadiaCard, in: orbit)
                    check(!nadiaFacts.contains(where: { $0.localizedCaseInsensitiveContains("connects via") }),
                          "Cards.facts(about: Nadia) must exclude Bridge room-topology 'connects via' facts: \(nadiaFacts)")
                }
                // Person-targeted room travel from Engineering Deck -> Dr. Emil Sato (in Sensor Bay).
                let engMovePrompt = TurnRouter.movePrompt(in: orbit, input: "I head over to see Sato.", parts: (did: "I head over to see Sato.", said: ""))
                check(engMovePrompt.contains("ELSEWHERE") && engMovePrompt.contains("Dr. Emil Sato (in Sensor Bay)") && engMovePrompt.contains("operating controls right here"),
                      "TurnRouter.movePrompt in Engineering Deck must list Dr. Emil Sato (in Sensor Bay) under ELSEWHERE and treat operating controls as stay")
                check(TurnRouter.elsewherePerson(in: #"{"to":"Dr. Emil Sato","about":"none"}"#, adventure: orbit) == "Dr. Emil Sato"
                      && TurnRouter.elsewherePerson(in: #"{"to":"Chief Engineer Nadia Koval","about":"none"}"#, adventure: orbit) == nil,
                      "TurnRouter.elsewherePerson must detect elsewhere target Emil and ignore present partner Nadia")
                if let parsedTrans = StoryEngine.parseSceneTransition(
                    #"{"move":"return","place":"Sensor Bay (where Dr. Emil Sato is)","type":"","indoors":"","with_you":[],"together":"no"}"#,
                    currentLocation: "Engineering Deck",
                    visitedPlaces: ["The Bridge", "Sensor Bay"],
                    presentPeople: ["Chief Engineer Nadia Koval"]
                ) {
                    check(parsedTrans.mode == .returning && parsedTrans.place == "Sensor Bay",
                          "parseSceneTransition must strip parenthetical occupant note and resolve 'Sensor Bay', got: \(parsedTrans)")
                } else {
                    check(false, "parseSceneTransition returned nil for parenthetical Sensor Bay response")
                }

                // Spoken room arrival before ready (Turn 2) and clue-unlock turns (Turn 4) must NEVER run commit check.
                check(!CaseBoard.shouldCheckCommit(board: b, arrivedNow: true, spokeOnArrival: true, newlyUnlockedCount: 0, input: "I say: \"Yes I do. I will head down to engineering first.\""),
                      "CaseBoard.shouldCheckCommit must skip pre-ready spoken room arrivals")
                let hookedSensor = b.hookLocal(room: "Sensor Bay", talkingTo: "Dr. Emil Sato")
                check(hookedSensor.contains(where: { $0.id == "pilot_motive" && $0.stage == .hooked }),
                      "Silent arrival at Sensor Bay must hook pilot_motive")
                var sensorOrbit = orbit
                sensorOrbit.location = "Sensor Bay"
                let hookedSummary = b.statusSummary(in: sensorOrbit)
                check(!hookedSummary.contains("feverish child") && !hookedSummary.contains("weather channel"),
                      "statusSummary must NEVER leak hidden Sensor Bay discovery while hooked: \(hookedSummary)")
                let unlockedSensor = [b.discover(id: "pilot_motive")].compactMap { $0 }
                check(b.isReadyForFinale, "Resolving 3/3 discoveries should activate isReadyForFinale")
                // 3rd discovery turn itself must highlight DISCOVERY UNLOCKED + NEXT STEP without burying it under READY FOR FINALE.
                let sensorUnlockLines = b.briefingLines(in: orbit, partner: "Dr. Emil Sato", room: "Sensor Bay", newlyUnlocked: unlockedSensor).joined(separator: "\n")
                check(sensorUnlockLines.contains("DISCOVERY UNLOCKED") && sensorUnlockLines.contains("NEVER stall") && sensorUnlockLines.contains("NEXT STEP:")
                      && !sensorUnlockLines.contains("READY FOR FINALE:"),
                      "3rd discovery turn must spotlight DISCOVERY UNLOCKED without stacking READY FOR FINALE: \(sensorUnlockLines)")
                // Undelivered discovery safety net: if rebuild marks needsRedelivery=true, takeUndelivered re-queues it once.
                if let sIdx = b.clues.firstIndex(where: { $0.id == "pilot_motive" }) {
                    b.clues[sIdx].needsRedelivery = true
                }
                let redelivered = b.takeUndelivered(room: "Sensor Bay", talkingTo: "Dr. Emil Sato")
                check(redelivered.count == 1 && redelivered.first?.id == "pilot_motive"
                      && b.takeUndelivered(room: "Sensor Bay", talkingTo: "Dr. Emil Sato").isEmpty,
                      "takeUndelivered must return stalled discovery once and clear needsRedelivery")
                check(CaseBoard.parseDeliveryCheck(#"{"why":"Emil revealed the mother, feverish child, and coastal weather channel.","delivered":"yes"}"#)
                      && !CaseBoard.parseDeliveryCheck(#"{"why":"Emil only said please stand by, running bio-scan now.","delivered":"no"}"#),
                      "parseDeliveryCheck must distinguish delivered discovery from 'stand by' stall")
                check(!CaseBoard.shouldCheckCommit(board: b, arrivedNow: true, spokeOnArrival: true, newlyUnlockedCount: unlockedSensor.count, input: "I say: \"Let's do this\""),
                      "CaseBoard.shouldCheckCommit must skip turns that just unlocked a new mission lead")
                let readyLines = b.briefingLines(in: orbit, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: []).joined(separator: "\n")
                check(readyLines.contains("READY FOR FINALE:") && readyLines.contains("PACING:") && readyLines.contains("coastal weather channel"),
                      "Once ready for finale, briefingLines must emit READY FOR FINALE, PACING, and unclipped coastal weather channel: \(readyLines)")
                check(CaseBoard.parseConfrontation(#"{"asked":"yes"}"#) && !CaseBoard.parseConfrontation(#"{"asked":"no"}"#),
                      "CaseBoard.parseConfrontation failed")
                check(CaseBoard.parseFinaleCommand(#"{"execute":"yes"}"#) && !CaseBoard.parseFinaleCommand(#"{"execute":"no"}"#),
                      "CaseBoard.parseFinaleCommand failed")
                let execLines = b.briefingLines(in: orbit, partner: "Commander Tala Reyes", room: "The Bridge", newlyUnlocked: [], executingFinale: true).joined(separator: "\n")
                check(execLines.contains("CLIMAX PAYOFF:") && execLines.contains("EXECUTE FINALE NOW")
                      && execLines.contains("coastal weather channel")
                      && !execLines.contains("PACING:") && !execLines.contains("READY FOR FINALE:")
                      && !execLines.contains("Before the order") && !execLines.contains("invite the Captain's go-ahead"),
                      "Executing finale briefing must include CLIMAX PAYOFF, unclipped discoveries, and EXECUTE FINALE NOW without pre-decision text: \(execLines)")
                // Multi-character arrival regression ("Nadia Tala and Orin all show up" while Emil is here and others are elsewhere).
                var galleyOrbit = orbit
                galleyOrbit.location = "Galley"
                for i in galleyOrbit.whereabouts.indices {
                    let isEmil = galleyOrbit.whereabouts[i].name == "Dr. Emil Sato"
                    galleyOrbit.whereabouts[i].here = isEmil
                    galleyOrbit.whereabouts[i].engaged = isEmil
                }
                let galleyCastPrompt = TurnRouter.castPrompt(in: galleyOrbit, input: "Nadia Tala and Orin all show up.")
                check(galleyCastPrompt.contains("joining_existing") && galleyCastPrompt.contains("Commander Tala Reyes")
                      && galleyCastPrompt.contains("Chief Engineer Nadia Koval") && galleyCastPrompt.contains("Helmsman Oren Pike"),
                      "TurnRouter.castPrompt must expose multi-character joining_existing schema and all elsewhere crew")
                let crewJoin = TurnRouter.parseCastAction(
                    #"{"why":"Three existing officers arrive in the galley.","joining_existing":["Chief Engineer Nadia Koval","Commander Tala Reyes","Helmsman Oren Pike"],"leaving":[],"newcomers":[]}"#,
                    in: galleyOrbit
                )
                check(crewJoin.joiningExisting == ["Chief Engineer Nadia Koval", "Commander Tala Reyes", "Helmsman Oren Pike"]
                      && crewJoin.newcomers.isEmpty && crewJoin.leaving.isEmpty,
                      "Multi-character crew join must resolve all three officers without creating newcomers: \(crewJoin)")
                let rescueFromNewcomers = TurnRouter.parseCastAction(
                    #"{"why":"Tala arrives.","joining_existing":[],"leaving":[],"newcomers":["Commander Tala Reyes"]}"#,
                    in: galleyOrbit
                )
                check(rescueFromNewcomers.joiningExisting == ["Commander Tala Reyes"] && rescueFromNewcomers.newcomers.isEmpty,
                      "parseCastAction must rescue an existing elsewhere cast member placed in newcomers into joiningExisting: \(rescueFromNewcomers)")
                let whoPromptText = TurnRouter.whoPrompt(in: galleyOrbit, input: "I say: \"Please tell me who is on that glider.\"", parts: nil)
                check(whoPromptText.contains("NEVER put the same person as \"to\" into \"about\""),
                      "TurnRouter.whoPrompt must prohibit mirroring 'to' into 'about'")
                let finaleSys = Fovea.system(orbit, nameless: false, playerNamed: false, age: 0, talk: true, executingFinale: true)
                check(finaleSys.contains("160–240 words") && !finaleSys.contains("Leave natural room for the player to answer"),
                      "Fovea.system(executingFinale: true) must switch to climax resolution pacing without leaving an open prompt")
                let longFinaleReply = String(repeating: "The aurora-masked cushion holds steady across the storm clouds. ", count: 22) + "The glider touches down safely beside the island clinic lanterns."
                let longVq = CaseBoard.verifyResolutionPrompt(objective: b.objective, reply: longFinaleReply)
                check(longVq.contains("island clinic lanterns"),
                      "verifyResolutionPrompt must NOT clip 1500-char finale replies before their ending")
                b.finaleAttempts = 2
                b.resolved = true
                check(b.resetForExport().finaleAttempts == 0, "resetForExport must reset finaleAttempts to 0")
                let doneLines = b.briefingLines(in: orbit, partner: "Commander Tala Reyes", room: "The Bridge", newlyUnlocked: []).joined(separator: "\n")
                check(doneLines.contains("MISSION COMPLETE:") && !doneLines.contains("READY FOR FINALE:"),
                      "Resolved CaseBoard briefing must switch to MISSION COMPLETE epilogue")
                // 2-person Inquiry leak guard: unreferenced elsewhere Tala must be dropped while talking to Nadia.
                let twoLeak = Inquiry.assemble(
                    in: orbit,
                    partner: "Chief Engineer Nadia Koval",
                    categories: [.mission, .activity, .relationship],
                    targets: Inquiry.Targets(people: ["Commander Tala Reyes", "Chief Engineer Nadia Koval"]),
                    input: "I say: \"Well, before I go to the sensor bay, isn't there some additional scans that you need to give me?\""
                )
                check(!twoLeak.askedAboutOthers.contains("Commander Tala Reyes"),
                      "Inquiry.assemble must drop unreferenced elsewhere person Tala when 2 people returned: \(twoLeak.askedAboutOthers)")
                // Elsewhere whereabouts in Fovea must use leftAt, never stale player-relative 'beside you'.
                var staleWhere = orbit
                staleWhere.location = "Sensor Bay"
                if let idx = staleWhere.whereabouts.firstIndex(where: { $0.name == "Chief Engineer Nadia Koval" }) {
                    staleWhere.whereabouts[idx].here = false
                    staleWhere.whereabouts[idx].at = "beside you"
                    staleWhere.whereabouts[idx].leftAt = "Engineering Deck"
                }
                let foveaItems = Fovea.items(staleWhere, input: "I say: \"Let's go to the sensor bay, Nadia.\"", asking: false)
                let nadiaItem = foveaItems.first(where: { $0.kind == "other" && $0.text.contains("Nadia") })?.text ?? ""
                check(nadiaItem.contains("in Engineering Deck") && !nadiaItem.contains("beside you"),
                      "Fovea.items must use leftAt for elsewhere characters, never 'beside you': \(nadiaItem)")
            }
            // Sitting in the captain's command chair while facing Tala must NOT hijack focus to Oren (even when silent move leaves targetName empty!).
            if var bridgeOrbit = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                if var br = bridgeOrbit.room, let pi = br.things.firstIndex(where: { $0.kind == .player }) {
                    br.things[pi].x = 1; br.things[pi].y = 3; br.things[pi].on = nil
                    bridgeOrbit.room = br
                }
                let sitChair = StoryEngine.RoomArrangement(
                    moves: true, whereText: "on the captain's command chair", posture: .sitting,
                    companionComes: false, companionPosture: .stays, facing: "Commander Tala Reyes"
                )
                let satBridge = StoryEngine.applyRoomArrangement(&bridgeOrbit, sitChair, targetName: "")
                check(satBridge.engagedPerson == nil && bridgeOrbit.whereabouts.first(where: { $0.name == "Commander Tala Reyes" })?.engaged == true,
                      "Silent sit in captain's chair (targetName=='') while facing Commander Tala Reyes must NOT hijack focus to Oren, got: \(String(describing: satBridge.engagedPerson))")
            }
            // Long markdown italics stripping (>80 chars) & mixed/single-quote JSON salvage with apostrophes.
            let rawItalics = "She types: *'Operation Silent Glide complete. No detected interference. Glider has stabilized trajectory toward safe zone. Blessings upon your journey home.'*"
            let tidied = StoryEngine.tidy(rawItalics)
            check(!tidied.contains("*") && tidied.contains("Operation Silent Glide complete"),
                  "StoryEngine.tidy must strip asterisks around multi-sentence >80-char emphasis: \(tidied)")
            let mixedQuoteJSON = #"{"passed":"a moment","mood':'attentive and calm','between':'You acknowledged the Captain's work, and he offered next steps','facts':[]}"#
            let salvagedMixed = StoryEngine.salvageJSON(mixedQuoteJSON)
            check((salvagedMixed["mood"] as? String) == "attentive and calm"
                  && (salvagedMixed["between"] as? String)?.contains("Captain's work") == true,
                  "StoryEngine.salvageJSON must recover mixed/single-quoted fields without breaking on apostrophes: \(salvagedMixed)")
            let stayPrompt = TurnRouter.movePrompt(in: orbit, input: "I say: \"Engage\"", parts: (did: "", said: "Engage"))
            check(stayPrompt.contains(#"{"why":"one short sentence","move":"stay, walk_inside, or leave_room"}"#) && stayPrompt.contains("minor typos"),
                  "TurnRouter.movePrompt must use think-first why + stay-first schema and cover spoken voice-mode room travel")
            check(TurnRouter.isTrivialStaySpeech(input: "I say: \"Yes\"", parts: (did: "", said: "Yes"))
                  && TurnRouter.isTrivialStaySpeech(input: "I say: \"Engage\"", parts: (did: "", said: "Engage"))
                  && !TurnRouter.isTrivialStaySpeech(input: "I head down to engineering.", parts: (did: "I head down to engineering.", said: ""))
                  && !TurnRouter.isTrivialStaySpeech(input: "I say: \"Let's go outside\"", parts: (did: "", said: "Let's go outside")),
                  "TurnRouter.isTrivialStaySpeech must match bare pure-speech acks/orders only")
            if let engRoom = orbit.rooms.first(where: { $0.name == "Engineering Deck" }) {
                let besideNadia = Placer.cells(.beside("Chief Engineer Nadia Koval"), in: engRoom, forPeople: true)
                check(besideNadia.contains(Cell(x: 5, y: 4)) || besideNadia.contains(Cell(x: 7, y: 4)),
                      "Placer.cells(.beside(Nadia)) at a console/desk must allow standing on her side (y==4), got: \(besideNadia)")
                check(StoryEngine.shouldUseQuietRebuild(lean: true, pendingNewSceneRedraw: false, hadSpecialWorldEvent: false, playerSaid: "I head down to engineering.", focus: "Chief Engineer Nadia Koval", room: engRoom, location: "Engineering Deck"),
                      "Prebuilt room arrival should use 1-call quiet rebuild instead of 12-question heavy rebuild")
                check(!StoryEngine.shouldUseQuietRebuild(lean: true, pendingNewSceneRedraw: true, hadSpecialWorldEvent: false, playerSaid: "I step into the cafe.", focus: "Barista", room: engRoom, location: "Engineering Deck"),
                      "Brand-new AI-drawn room must preserve full rebuild + redrawNewScene")
                check(!StoryEngine.shouldUseQuietRebuild(lean: true, pendingNewSceneRedraw: false, hadSpecialWorldEvent: true, playerSaid: "A stranger walks in.", focus: "Chief Engineer Nadia Koval", room: engRoom, location: "Engineering Deck"),
                      "cast_event / time_weather turns must preserve full rebuild")
            }
            check(!StoryEngine.shouldCheckPlayerName(playerName: "", playerSaid: "I head down to engineering.", parts: (did: "I head down to engineering.", said: ""), hasCaseBoard: true, nameless: false, routedExtras: []),
                  "Silent walk must skip Did-you-give-your-name check")
            check(!StoryEngine.shouldCheckPlayerName(playerName: "", playerSaid: "I say: \"Yes\"", parts: (did: "", said: "Yes"), hasCaseBoard: false, nameless: true, routedExtras: []),
                  "Bare 'Yes' must skip Did-you-give-your-name check")
            check(StoryEngine.shouldCheckPlayerName(playerName: "", playerSaid: "I say: \"Bob, nice to meet you\"", parts: (did: "", said: "Bob, nice to meet you"), hasCaseBoard: false, nameless: true, routedExtras: []),
                  "Open-ended spoken intro must run Did-you-give-your-name check")
            check(StoryEngine.shouldCheckPlayerName(playerName: "", playerSaid: "I say: \"Call me Captain Simon\"", parts: (did: "", said: "Call me Captain Simon"), hasCaseBoard: true, nameless: false, routedExtras: [.name]),
                  "CaseBoard turn flagged with .name extra must run Did-you-give-your-name check")
            // Explicit post-quote speech-verb tag ("Green light on final," Tala calls out) must beat an LLM slip to Oren.
            let cast = VoiceCast.build(cast: orbit.cast, facts: orbit.facts, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "Helmsman Oren Pike")
            let bridgeReply = "Helmsman Oren looks up from his console.\n\n\"Green light on final,\" Tala calls out from her position near the helm chair."
            let segs = cast.segmentAttributed(bridgeReply, quoteSpeakers: ["Helmsman Oren Pike"])
            let firstDialogue = segs.first(where: \.isDialogue)
            check(firstDialogue?.speaker?.name == "Commander Tala Reyes",
                  "VoiceCast.segmentAttributed must honor explicit post-quote tag 'Tala calls out' over LLM guess Oren, got: \(String(describing: firstDialogue?.speaker?.name))")

            // v5–v7 checks: think-first 'why' scratchpad across individual & combined prompts + parsers.
            let dirPrompt = TurnRouter.routePrompt(
                in: orbit,
                input: "I say: \"We can goto the bridge.\"",
                parts: (did: "", said: "We can goto the bridge."),
                lastReply: "Are we clearing the bridge door, or should I wait here?"
            )
            check(dirPrompt.contains("JUST SAID BEFORE THIS:") && dirPrompt.contains("clearing the bridge door")
                  && dirPrompt.contains("Dr. Emil Sato (in Sensor Bay)")
                  && dirPrompt.contains(#"{"why":"one short sentence","move":"leave_room, in_room, or stay""#)
                  && dirPrompt.contains("minor voice typos"),
                  "Unified Director routePrompt must include recent GM context, ELSEWHERE rooms, think-first why + leave-first schema, and STT travel guidance")
            let upgraded = TurnRouter.parseDecision(
                #"{"why":"Sato is in Sensor Bay.","move":"in_room","to":"Dr. Emil Sato","about":"none","inquiry":"no","extra":[]}"#,
                in: orbit
            )
            check(upgraded?.move == .leaveRoom,
                  "TurnRouter.parseDecision must deterministically upgrade in_room targeting elsewhere person to .leaveRoom, got: \(String(describing: upgraded))")
            // 2. Prompt diet: CaseBoard omits duplicate MISSION OBJECTIVE / ALREADY DISCOVERED when Inquiry already emitted them.
            if let b = orbit.caseBoard {
                let dedup = b.briefingLines(in: orbit, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: [], missionInInquiry: true).joined(separator: "\n")
                check(!dedup.contains("ALREADY UNCOVERED:"),
                      "CaseBoard.briefingLines(missionInInquiry: true) must omit duplicate discovered block: \(dedup)")
                // Post-verified mission resolution prompt & parser (with think-first 'why').
                let vq = CaseBoard.verifyResolutionPrompt(objective: b.objective, reply: "The masked aurora stabilizes the glider and guides it safely to the island clinic.")
                check(vq.contains("GOAL:") && vq.contains("STORY REPLY THAT JUST PLAYED:") && vq.contains(#""why":"#),
                      "CaseBoard.verifyResolutionPrompt must include goal, spoken reply, and think-first why")
                check(CaseBoard.parseResolutionCheck(#"{"why":"The rescue succeeded.","resolved":"yes"}"#)
                      && !CaseBoard.parseResolutionCheck(#"{"why":"Still waiting on Bridge.","resolved":"no"}"#),
                      "CaseBoard.parseResolutionCheck must parse why-prefixed JSON")
                check(CaseBoard.parseFinaleCommand(#"{"why":"Player gave the final green light.","execute":"yes"}"#)
                      && !CaseBoard.parseFinaleCommand(#"{"why":"Player only agreed to walk to Sensor Bay.","execute":"no"}"#),
                      "CaseBoard.parseFinaleCommand must parse why-prefixed JSON")
            }
            check(StoryEngine.talkWindow == 8 && StoryEngine.talkWindowTokens == 950,
                  "StoryEngine talk window should stay compact (8 msgs / 950 tokens) for 4B prompt clarity")
            // v6 checks: arrival USER message must never address departure speech to the destination room's NPC.
            let arrivalLead = Fovea.playerTurn(
                input: "I say: \"I will head down to engineering\"",
                parts: (did: "", said: "I will head down to engineering"),
                to: "Chief Engineer Nadia Koval",
                also: "",
                arrivedFrom: "The Bridge",
                arrivedTo: "Engineering Deck"
            )
            check(arrivalLead.contains("Leaving The Bridge") && arrivalLead.contains("arrive at Engineering Deck") && !arrivalLead.hasPrefix("I say to Chief Engineer Nadia Koval"),
                  "Fovea.playerTurn on arrival must attribute departure speech to leaving previous room, got: \(arrivalLead)")
            let moveCtx = TurnRouter.movePrompt(in: orbit, input: "I say: \"We can goto the bridge.\"", parts: (did: "", said: "We can goto the bridge."), lastReply: "Are we clearing the bridge door?")
            check(moveCtx.contains("JUST SAID BEFORE THIS:") && moveCtx.contains("clearing the bridge door") && moveCtx.contains(#""why":"#),
                  "TurnRouter.movePrompt must include recent GM context and think-first why")
            let hailCat = Inquiry.categoryPrompt(in: orbit, input: "I say: \"Can we hail them?\"", partner: "Commander Tala Reyes")
            check(hailCat.contains(#"return ONLY ["mission"]"#) && hailCat.contains(#""why":"#),
                  "Inquiry.categoryPrompt must instruct returning ONLY [\"mission\"] with think-first why")
            // v7 think-first parser checks across routing + inquiry.
            check(TurnRouter.parseMove(#"{"why":"Player agrees to head to The Bridge.","move":"leave_room"}"#) == .leaveRoom,
                  "TurnRouter.parseMove must parse why-prefixed JSON")
            let whoParsed = TurnRouter.parseWho(#"{"why":"Player replies to Nadia.","to":"Chief Engineer Nadia Koval","about":"none"}"#, in: orbit)
            check(whoParsed.to == "Chief Engineer Nadia Koval" && whoParsed.about.isEmpty,
                  "TurnRouter.parseWho must parse why-prefixed JSON: \(whoParsed)")
            let flagsParsed = TurnRouter.parseFlags(#"{"why":"Mission question, no item change.","inquiry":"yes","extra":[]}"#)
            check(flagsParsed.inquiry && flagsParsed.extras.isEmpty,
                  "TurnRouter.parseFlags must parse why-prefixed JSON: \(flagsParsed)")
            check(Inquiry.parseCategories(#"{"why":"Asking whether we can hail the glider.","needs":["mission"]}"#) == [.mission],
                  "Inquiry.parseCategories must parse why-prefixed JSON")
        }
        do {
            let sample = "\"Telemetry is locking,\" Oren calls out. \"We're pulling them in.\" She turns slightly toward you. \"Do you see it?\""
            let ctx = VoiceCast.extractQuotesWithContext(sample)
            check(ctx.count == 3 && ctx[2].before.contains("She turns slightly toward you"),
                  "VoiceCast.extractQuotesWithContext must capture preceding pronoun switch before quote 3: \(ctx)")
        }

        if var warlencourt = PrebuiltWorlds.adventure(for: CuratedExperiences.warlencourt, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
            check(warlencourt.rooms.count == 3, "Butte de Warlencourt should have 3 prebuilt rooms, got \(warlencourt.rooms.count)")
            check(warlencourt.caseBoard?.clues.count == 3, "Butte de Warlencourt should have 3 discovery plot points + Finale (4 total)")
            check(warlencourt.caseBoard?.clues.allSatisfy({ !$0.pull.isEmpty && !$0.hook.isEmpty && !$0.trigger.isEmpty }) == true,
                  "All Butte de Warlencourt plot points should define plot point, trigger, and next step")
            let warAudit = CastMap.auditConservation(in: warlencourt)
            check(warAudit.isEmpty, "Butte de Warlencourt initial CastMap must be conserved: \(warAudit)")
            check(!CastMap.hasComms(in: warlencourt), "1916 trench world must NOT enable sci-fi/modern voice comms")
            if let jackCard = warlencourt.cast.first(where: { $0.name == "Signaller Jack Mercer" }) {
                check(!jackCard.depths.joined(separator: " ").localizedCaseInsensitiveContains("200 yards"),
                      "Jack's depths must NOT spoil the 200-yard short bearing before discovery")
            }
            // British/English Kokoro accents must be reserved strictly for the Durham Light Infantry cast (zero US voices, zero narrator collision).
            let dliVoices = VoiceCast.build(cast: warlencourt.cast, facts: warlencourt.facts, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "Captain Arthur Halstead")
            check(dliVoices.characters.count == 4
                  && dliVoices.characters.allSatisfy({ $0.kokoroVoice.hasPrefix("bm_") && $0.kokoroVoice != "am_michael" }),
                  "All 4 Durham Light Infantry soldiers must receive British Kokoro voices (bm_*), got: \(dliVoices.characters.map { "\($0.name)=\($0.kokoroVoice)" })")

            // Visiting Snag Trench Fire-Bay rejoins Corporal Alfie Briggs; sequential order enforces Beat 1 -> Beat 2 -> Beat 3.
            warlencourt.location = "Snag Trench Fire-Bay"
            let rejoinedBay = StoryEngine.rejoin(&warlencourt)
            check(rejoinedBay.contains("Corporal Alfie Briggs"), "Moving to Snag Trench Fire-Bay should rejoin Corporal Alfie Briggs: \(rejoinedBay)")
            if var b = warlencourt.caseBoard {
                // Out-of-order guard: visiting Fire-Bay before Beat 1 (Company Dugout) must NOT hook crater_signal yet.
                check(b.hookLocal(room: "Snag Trench Fire-Bay", talkingTo: "Corporal Alfie Briggs").isEmpty,
                      "Visiting Fire-Bay before Dugout Beat 1 must NOT hook crater_signal out of order")
                let openedDugout = [b.discover(id: "missing_patrol")].compactMap { $0 }
                let dugoutBrief = b.briefingLines(in: warlencourt, partner: "Captain Arthur Halstead", room: "Company Dugout", newlyUnlocked: openedDugout).joined(separator: "\n")
                check(dugoutBrief.contains("Snag Trench Fire-Bay") && !dugoutBrief.contains("Jack Mercer"),
                      "Dugout Beat 1 must point ONLY to Snag Trench Fire-Bay (no premature Signaller Jack): \(dugoutBrief)")
                let hookedBay = b.hookLocal(room: "Snag Trench Fire-Bay", talkingTo: "Corporal Alfie Briggs")
                check(hookedBay.contains(where: { $0.id == "crater_signal" && $0.stage == .hooked }),
                      "Silent arrival at Snag Trench Fire-Bay after Beat 1 must hook crater_signal")
                let openedBay = [b.discover(id: "crater_signal")].compactMap { $0 }
                check(openedBay.contains(where: { $0.id == "crater_signal" }), "Collaborating with Alfie should resolve crater_signal")
                // Portable .phonodeck Blueprint + WorldDossier export, resetForExport, numbered blueprintMarkdown, & Story Studio Save Copy round-trip.
                let md = b.blueprintMarkdown(currentRoom: "Snag Trench Fire-Bay")
                check(md.contains("2. [✓] Snag Trench Fire-Bay: The Shuttered Lamp") && md.contains("· HERE") && md.contains("4. [ ] Finale"),
                      "blueprintMarkdown must show numbered 4-point storyboard with HERE indicator and Finale: \(md)")
                var exportExp = CuratedExperiences.warlencourt
                exportExp.id = UUID()
                exportExp.basePrebuiltID = CuratedExperiences.warlencourt.id
                exportExp.caseBoard = b.resetForExport()
                exportExp.dossier?.realismFacts.append("B Company carries two spare green Very cartridges in the wooden flare box.")
                if var d = exportExp.dossier, let idx = d.characters.firstIndex(where: { $0.name == "Corporal Alfie Briggs" }) {
                    d.characters[idx].wears = "Oilskin trench cape over sodden khaki greatcoat, Brodie helmet"
                    exportExp.dossier = d
                }
                if let expData = try? JSONEncoder().encode(exportExp),
                   let decodedExp = try? JSONDecoder().decode(Experience.self, from: expData) {
                    check(decodedExp.format >= 3
                          && decodedExp.caseBoard?.clues.count == 3
                          && decodedExp.caseBoard?.discoveredCount == 0
                          && decodedExp.basePrebuiltID == CuratedExperiences.warlencourt.id
                          && decodedExp.dossier?.realismFacts.contains(where: { $0.contains("spare green Very cartridges") }) == true,
                          "Exported format-3+ Experience must preserve Story Blueprint, WorldDossier, and basePrebuiltID cleanly")
                    check(PrebuiltWorlds.hasPrebuilt(decodedExp) && PrebuiltWorlds.hasGuidedMission(decodedExp),
                          "Saved Story Studio copy must keep prebuilt launch support via basePrebuiltID")
                    if let customAdv = PrebuiltWorlds.adventure(for: decodedExp, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        check(customAdv.facts.contains(where: { $0.contains("spare green Very cartridges") })
                              && customAdv.cast.first(where: { $0.name == "Corporal Alfie Briggs" })?.wears.contains("Oilskin trench cape") == true,
                              "PrebuiltWorlds.adventure must apply Story Studio dossier edits onto the prebuilt world")
                        let sys = Fovea.system(customAdv, nameless: false, playerNamed: true, age: 0)
                        check(sys.contains("Authentic era voice & vocabulary:") && sys.contains("Durham"),
                              "Fovea.system must inject WorldDossier voiceAndVocabulary into storyteller system prompt")
                    } else {
                        check(false, "Saved Story Studio copy with basePrebuiltID failed to launch prebuilt world")
                    }
                } else {
                    check(false, "Experience with Story Blueprint & WorldDossier failed Codable round-trip")
                }
                let legacyJSON = #"{"format":1,"title":"Old Story","simulator":true,"describe":"A rainy porch."}"#.data(using: .utf8)!
                if let legacy = try? JSONDecoder().decode(Experience.self, from: legacyJSON) {
                    check(legacy.title == "Old Story" && legacy.caseBoard == nil && legacy.dossier == nil,
                          "Format-1 .phonodeck JSON without caseBoard/dossier must still decode cleanly")
                } else {
                    check(false, "Legacy format-1 Experience JSON failed to decode")
                }
                let customJSON = #"""
                {"objective":"Find the missing dispatch pouch and steady the line.","poles":[{"id":"dugout_brief","title":"Check with Captain Halstead","room":"Company Dugout","holder":"Captain Arthur Halstead","gate":"collaborate","requires":"","hook":"Halstead checks the wet map.","trigger":"asking about the patrol","detail":"Harrison's lads went out toward the Butte.","pull":"Climb north to the Fire-Bay.","next":["bay_watch"]},{"id":"bay_watch","title":"Alfie's periscope sighting","room":"Snag Trench Fire-Bay","holder":"Corporal Alfie Briggs","gate":"secret","requires":"dugout_brief","hook":"Alfie watches the chalk craters.","trigger":"looking through the periscope","detail":"Three slow lamp blinks confirm the patrol is alive.","pull":"Report back to shift the barrage.","next":[]}],"finale":"Shift the guns and pull the lads over the parapet."}
                """#
                if let parsedBoard = CaseBoard.parseBlueprint(customJSON, in: warlencourt) {
                    check(parsedBoard.clues.count == 2
                          && parsedBoard.clues[0].gateKind == .collaborate
                          && parsedBoard.clues[1].gateKind == .requiresClue
                          && parsedBoard.clues[1].gateTarget == "dugout_brief"
                          && parsedBoard.clues[0].nextPoles == ["bay_watch"],
                          "CaseBoard.parseBlueprint must validate custom poles, gates, and nextPoles cleanly: \(parsedBoard)")
                } else {
                    check(false, "CaseBoard.parseBlueprint returned nil for valid custom blueprint JSON")
                }
            }

            // Flight Director: Tranquility Loop (NASA MOCR-2, Nov 1971): 3 rooms, headset comms, purely American Kokoro voices, CaseBoard gates.
            if var nasa = PrebuiltWorlds.adventure(for: CuratedExperiences.tranquilityLoop, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                check(nasa.rooms.count == 3, "Tranquility Loop should have 3 prebuilt rooms, got \(nasa.rooms.count)")
                check(nasa.caseBoard?.clues.count == 3, "Tranquility Loop should have 3 discovery plot points + Finale (4 total)")
                let nasaAudit = CastMap.auditConservation(in: nasa)
                check(nasaAudit.isEmpty, "Tranquility Loop initial CastMap must be conserved: \(nasaAudit)")
                check(CastMap.hasComms(in: nasa), "Houston MOCR-2 must enable headset/loop comms")
                let nasaVoices = VoiceCast.build(cast: nasa.cast, facts: nasa.facts, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "CAPCOM Walt Callahan")
                check(nasaVoices.characters.count == 4
                      && nasaVoices.characters.allSatisfy({ ($0.kokoroVoice.hasPrefix("am_") || $0.kokoroVoice.hasPrefix("af_")) && $0.kokoroVoice != "am_michael" }),
                      "All 4 NASA Houston controllers must receive American Kokoro voices (zero British bleed, zero narrator collision), got: \(nasaVoices.characters.map { "\($0.name)=\($0.kokoroVoice)" })")
                if var nb = nasa.caseBoard {
                    check(nb.hookLocal(room: "EECOM Simulation Bay", talkingTo: "EECOM Ray Kowalski").isEmpty,
                          "Visiting EECOM Simulation Bay before Trench Beat 1 must NOT hook amp_margin out of order")
                    _ = nb.discover(id: "cryo_drop")
                    let hookedSim = nb.hookLocal(room: "EECOM Simulation Bay", talkingTo: "EECOM Ray Kowalski")
                    check(hookedSim.contains(where: { $0.id == "amp_margin" && $0.stage == .hooked }),
                          "Visiting EECOM Simulation Bay after cryo_drop must hook amp_margin")
                }
            } else {
                check(false, "PrebuiltWorlds.adventure returned nil for tranquilityLoop")
            }

            // Playtest suite world-matching, v13 open-wilderness transitions, reciprocal doors, & GeminiJudge parsing.
            let arcs = TestScenarios.playthroughScenarios
            check(arcs.count == 9, "TestScenarios.playthroughScenarios should contain 9 arcs, got \(arcs.count)")
            if let orbitArc = arcs.first(where: { $0.id == "orbit-full" }),
               let galleyArc = arcs.first(where: { $0.id == "orbit-order-and-galley" }),
               let nasaArc = arcs.first(where: { $0.id == "nasa-full" }),
               let dliArc = arcs.first(where: { $0.id == "warlencourt-full" }),
               let openArc = arcs.first(where: { $0.id == "exp-living-session" }),
               var orbitWorld = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")),
               let nasaWorld = PrebuiltWorlds.adventure(for: CuratedExperiences.tranquilityLoop, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")),
               var speakeasyWorld = PrebuiltWorlds.adventure(for: CuratedExperiences.speakeasy, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                check(orbitArc.matches(orbitWorld) && galleyArc.matches(orbitWorld) && !orbitArc.matches(warlencourt) && !orbitArc.matches(speakeasyWorld),
                      "orbit-full and orbit-order-and-galley must match ONLY The Quiet Orbit")
                check(nasaArc.matches(nasaWorld) && !nasaArc.matches(orbitWorld) && !nasaArc.matches(warlencourt),
                      "nasa-full must match ONLY Flight Director: Tranquility Loop")
                check(dliArc.matches(warlencourt) && !dliArc.matches(orbitWorld) && !dliArc.matches(nasaWorld),
                      "warlencourt-full must match ONLY Butte de Warlencourt: The Durham Line")
                check(openArc.matches(speakeasyWorld) && !openArc.matches(orbitWorld) && !openArc.matches(warlencourt),
                      "exp-living-session must match ONLY open-ended Experience Simulator worlds")

                // v13: TurnRouter.movePrompt & routePrompt must explicitly teach unlisted rooms (like galley) & "let's go" as leave_room.
                let moveP = TurnRouter.movePrompt(
                    in: orbitWorld,
                    input: "I head down to the galley and order a scotch on the rocks. My commanding officer joins me.",
                    parts: (did: "I head down to the galley and order a scotch on the rocks. My commanding officer joins me.", said: "")
                )
                check(moveP.contains("unlisted") && moveP.contains("galley"),
                      "TurnRouter.movePrompt must explicitly guide unlisted room destinations like the galley to leave_room")

                // v13: parseSceneTransition resolves unlisted room ("The Galley") + rank/role ("my commanding officer", "your First Officer") + group ("everyone").
                let bridgePresent = ["Commander Tala Reyes", "Helmsman Oren Pike"]
                let galleyWithXO = StoryEngine.parseSceneTransition(
                    #"{"why":"Heading to the unlisted galley with Tala.","move":"new","place":"The Galley","type":"bar","indoors":"yes","with_you":["my commanding officer"],"together":"yes"}"#,
                    currentLocation: "The Bridge",
                    visitedPlaces: ["Engineering Deck", "Sensor Bay"],
                    presentPeople: bridgePresent,
                    cast: orbitWorld.cast
                )
                check(galleyWithXO?.mode == .newPlace
                      && galleyWithXO?.place == "The Galley"
                      && galleyWithXO?.companions == ["Commander Tala Reyes"]
                      && galleyWithXO?.together == true,
                      "parseSceneTransition should resolve unlisted Galley + 'my commanding officer' to Commander Tala Reyes: \(String(describing: galleyWithXO))")

                let galleyEveryone = StoryEngine.parseSceneTransition(
                    #"{"why":"Everyone heads to the galley for drinks.","move":"new","place":"The Galley","type":"dining room","indoors":"yes","with_you":["everyone"],"together":"yes"}"#,
                    currentLocation: "The Bridge",
                    visitedPlaces: ["Engineering Deck", "Sensor Bay"],
                    presentPeople: bridgePresent,
                    cast: orbitWorld.cast
                )
                check(galleyEveryone?.companions == bridgePresent && galleyEveryone?.together == true,
                      "parseSceneTransition should expand 'everyone' to all present bridge officers: \(String(describing: galleyEveryone))")

                // v13: Kitchen/galley template has >=2 chairs, and addReciprocalDoor wires a clean unblocked door onto The Bridge.
                let galleyChairs = RoomBuilder.template("kitchen").pieces.filter { $0.icon == "chair" }.count
                check(galleyChairs >= 2, "kitchen/galley template should include at least 2 chairs so a companion can sit with you (got \(galleyChairs))")
                if var bridgeRoom = orbitWorld.room {
                    let addedDoor = RoomBuilder.addReciprocalDoor(&bridgeRoom, to: "The Galley", opposite: .north)
                    check(addedDoor && bridgeRoom.doors.contains(where: { $0.leadsTo == "The Galley" }),
                          "RoomBuilder.addReciprocalDoor should wire a clean door to The Galley onto The Bridge: \(bridgeRoom.doors)")
                    orbitWorld.rooms[0] = bridgeRoom
                }

                // v13: GeminiJudge.parseReview handles markdown fences and structured fields cleanly.
                let fencedReview = """
                ```json
                {"score":4,"verdict":"smooth","summary":"Natural pacing and crisp climax.","went_right":"Characters felt warm and distinct.","felt_off":"None","top_fix":"None needed"}
                ```
                """
                let parsedRev = GeminiJudge.parseReview(fencedReview, block: 1, story: "The Quiet Orbit", arc: "orbit-full", model: "gemini-2.5-flash")
                check(parsedRev?.score == 4 && parsedRev?.verdict == "smooth" && parsedRev?.summary == "Natural pacing and crisp climax.",
                      "GeminiJudge.parseReview failed on fenced JSON: \(String(describing: parsedRev))")

                // v14: GeminiJudge.parseAutonomousMove parses normal turns and fail-fast aborts cleanly.
                let goodMove = GeminiJudge.parseAutonomousMove(#"{"quality":"good","reason":"","abort_story":false,"do":"I head down to engineering.","say":"Nadia, can we mask the pull?"}"#)
                check(goodMove?.quality == .good && goodMove?.abortStory == false
                      && goodMove?.did == "I head down to engineering." && goodMove?.said == "Nadia, can we mask the pull?",
                      "GeminiJudge.parseAutonomousMove(good) failed: \(String(describing: goodMove))")
                let brokenMove = GeminiJudge.parseAutonomousMove(#"{"quality":"broken","reason":"Emil stalled for 12 seconds again and hallucinated Nadia in the corner.","abort_story":true,"do":"","say":""}"#)
                check(brokenMove?.quality == .broken && brokenMove?.abortStory == true
                      && (brokenMove?.reason.contains("stalled") == true),
                      "GeminiJudge.parseAutonomousMove(broken abort) failed: \(String(describing: brokenMove))")
                check(GeminiJudge.Model.flashLite.estimatedCostString(calls: 80) == "~$0.01",
                      "Flash-Lite 80-call estimate should be ~$0.01, got \(GeminiJudge.Model.flashLite.estimatedCostString(calls: 80))")

                // v8: Adventure.activeThreads Codable round-trip + backward compatibility when missing.
                speakeasyWorld.activeThreads = ["Find out why Walter keeps glancing at the back door"]
                if let encoded = try? JSONEncoder().encode(speakeasyWorld),
                   let decoded = try? JSONDecoder().decode(Adventure.self, from: encoded) {
                    check(decoded.activeThreads == speakeasyWorld.activeThreads,
                          "Adventure.activeThreads must survive Codable round-trip: \(decoded.activeThreads)")
                } else {
                    check(false, "Adventure with activeThreads failed Codable round-trip")
                }
                let badReply = "Nadia gestures toward the console. \"Nadia's already capped the stabilizers.\""
                let goodReply = "Tala taps her datapad. \"Nadia is monitoring the ion-flare right now.\""
                check(TestRunner.hasSelfThirdPerson(reply: badReply, adventure: orbitWorld, focus: "Chief Engineer Nadia Koval") != nil,
                      "hasSelfThirdPerson must flag Nadia referring to herself as 'Nadia's already'")
                check(TestRunner.hasSelfThirdPerson(reply: goodReply, adventure: orbitWorld, focus: "Commander Tala Reyes") == nil,
                      "hasSelfThirdPerson must allow Tala speaking about Nadia")

                // v15: Room-scoped VoiceCast in hasSelfThirdPerson (b2 t2 regression): Tala's "She gestures toward Oren... \"Oren's got the ship steady\""
                // must resolve "She" uniquely to Tala on The Bridge (excluding off-room Nadia) so it never misattributes the quote to Oren.
                let bridgeOrenReply = """
                Commander Tala Reyes turns as you arrive. "The telemetry is critical," she says.

                She gestures slightly toward the helm station where Helmsman Oren Pike sits, his sandy hair slicked back. "Oren's got the ship steady on the thrusters, but without that power shift, we're blind to the glider's final descent."
                """
                check(TestRunner.hasSelfThirdPerson(reply: bridgeOrenReply, adventure: orbitWorld, focus: "Commander Tala Reyes") == nil,
                      "hasSelfThirdPerson must scope to present Bridge cast so Tala's 'Oren's got the ship steady' is not flagged as Oren speaking in 3rd person")

                // v15: Active local pole matches stationed specialist even when a companion arrived alongside the player (b3 t2 regression).
                if var orbitBoard = orbitWorld.caseBoard {
                    _ = orbitBoard.discover(id: "orbital_decay")
                    let engPole = orbitBoard.activeLocalPole(
                        room: "Engineering Deck",
                        talkingTo: "Commander Tala Reyes",
                        presentPeople: ["Commander Tala Reyes", "Chief Engineer Nadia Koval"]
                    )
                    check(engPole?.id == "tractor_flare",
                          "activeLocalPole must still match Nadia's tractor_flare in Engineering when Tala walked in too: \(String(describing: engPole?.id))")

                    // v15: Redelivery prompt focuses on real stalls, not nitpicking status+result replies; queued redelivery doesn't block finale commit.
                    _ = orbitBoard.discover(id: "tractor_flare")
                    if let sensorClue = orbitBoard.discover(id: "pilot_motive") {
                        let delivPrompt = CaseBoard.verifyDeliveryPrompt(clue: sensorClue, reply: "Running full bio-scan now, Captain. Two heartbeats—a young mother and her child—and the shortwave is open to a weather channel.")
                        check(delivPrompt.contains("running scan now") && delivPrompt.contains("ONLY if the character stalled"),
                              "verifyDeliveryPrompt must allow status-plus-results replies and only reject genuine stalls")
                    }
                    check(CaseBoard.shouldCheckCommit(board: orbitBoard, arrivedNow: false, spokeOnArrival: false, newlyUnlockedCount: 0, input: "I say: \"Give Nadia the green light!\""),
                          "Finale commit check must still fire when 3/3 leads are ready (even if a prior turn queued redelivery)")
                }

                // v15: Relative room return (b6/b12 t6 regression) + tea-table proximity geometry (b11 t3 regression).
                if var bloomsbury = PrebuiltWorlds.adventure(for: CuratedExperiences.victorianLondon, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                    // Tea table at (5,3) sits between player at (4,3) and Arthur Finch at (6,3) — 2.0 squares apart across a table.
                    if let shop = bloomsbury.room,
                       let arthur = shop.named("Arthur Finch") {
                        var seatedPlayer = shop.player ?? Thing(kind: .player, name: "you", x: 4, y: 3, facing: .e)
                        seatedPlayer.x = 4; seatedPlayer.y = 3; seatedPlayer.facing = .e
                        let between = RoomGrid.furnitureBetween(shop, from: seatedPlayer, to: arthur)
                        check(between?.localizedCaseInsensitiveContains("tea table") == true,
                              "RoomGrid.furnitureBetween must detect rosewood tea table between player (4,3) and Arthur (6,3), got: \(String(describing: between))")
                    }
                    // Step out alone onto Great Russell Street and ask to head back inside.
                    bloomsbury.location = "Great Russell Street"
                    for i in bloomsbury.whereabouts.indices {
                        bloomsbury.whereabouts[i].here = false
                        bloomsbury.whereabouts[i].engaged = false
                        bloomsbury.whereabouts[i].leftAt = "Pendleton's Curiosities"
                    }
                    let backPrompt = TurnRouter.movePrompt(
                        in: bloomsbury,
                        input: "I head back inside to where I started. Then I say: \"Going back to what you told me earlier—tell me more about where you grew up.\"",
                        parts: (did: "I head back inside to where I started.", said: "Going back to what you told me earlier—tell me more about where you grew up.")
                    )
                    check(backPrompt.contains("PREVIOUS ROOM") && backPrompt.contains("Pendleton's Curiosities") && backPrompt.contains("back inside"),
                          "TurnRouter.movePrompt must expose PREVIOUS ROOM and back-inside return guidance: \(backPrompt)")
                    let aloneDecision = TurnRouter.parseDecision(
                        #"{"why":"Player asks Beatrice about her past.","move":"stay","to":"Beatrice Pendleton","about":"none","inquiry":"yes","extra":[]}"#,
                        in: bloomsbury
                    )
                    check(aloneDecision?.move == .leaveRoom,
                          "TurnRouter.parseDecision must upgrade stay->leaveRoom when alone in a street and addressing someone inside the shop: \(String(describing: aloneDecision))")
                }

                // v16: CastMap Conservation of Characters, Transit, Comms Hail, Physical Return, and Posture/Facing Checks.
                if var orbitCast = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                    // 1. Clean initial conservation + zero standing-on-seat overlap (Nadia fixed off workshop stool).
                    let initAudit = CastMap.auditConservation(in: orbitCast)
                    check(initAudit.isEmpty, "Quiet Orbit initial CastMap audit must pass cleanly, got: \(initAudit)")
                    // 2. Self-facing chair bug fixed: Oren sitting on helm chair must NOT be described as "facing the helm chair".
                    let orenSpot = Fovea.gridSpot(orbitCast, "Helmsman Oren Pike") ?? ""
                    check(!orenSpot.localizedCaseInsensitiveContains("facing the helm chair"),
                          "Fovea.gridSpot must never say a seated NPC is facing their own chair, got: \(orenSpot)")
                    // 3. Heading + Departure to Engineering Deck (immediate arrival after 5 min): Tala leaves Bridge AND lands on Engineering Deck grid!
                    CastMap.setHeading(&orbitCast, name: "Commander Tala Reyes", to: "Engineering Deck")
                    let depNote = CastMap.depart(&orbitCast, name: "Commander Tala Reyes", to: nil, contextText: "Head down to engineering, commander.", task: "coordinating hidden stabilizer rig", elapsedMinutes: 5)
                    check(depNote.contains("Engineering Deck"), "CastMap.depart must resolve heading to Engineering Deck, got: \(depNote)")
                    let postDepartAudit = CastMap.auditConservation(in: orbitCast)
                    check(postDepartAudit.isEmpty, "Post-departure CastMap audit must preserve Conservation of Characters, got: \(postDepartAudit)")
                    let bridgeHasTala = orbitCast.rooms.first(where: { $0.name == "The Bridge" })?.named("Commander Tala Reyes") != nil
                    let engHasTala = orbitCast.rooms.first(where: { $0.name == "Engineering Deck" })?.named("Commander Tala Reyes") != nil
                    check(!bridgeHasTala && engHasTala,
                          "Tala must leave The Bridge grid AND appear on Engineering Deck grid (bridge=\(bridgeHasTala), eng=\(engHasTala))")
                    // Inquiry ground truth & Foveated Radar both reflect Engineering Deck (never stale "at The Bridge"!).
                    if let talaW = orbitCast.whereabouts.first(where: { $0.name == "Commander Tala Reyes" }) {
                        let locStr = CastMap.locationDescription(for: talaW, in: orbitCast)
                        check(locStr.contains("Engineering Deck") && !locStr.contains("at The Bridge"),
                              "CastMap.locationDescription must report Engineering Deck, got: \(locStr)")
                    }
                    let radar = CastMap.radarLines(in: orbitCast)
                    check(radar.contains(where: { $0.contains("Commander Tala Reyes") && $0.contains("Engineering Deck") }),
                          "CastMap.radarLines must keep Tala on peripheral radar while on an active errand: \(radar)")
                    // 4. Advance errands while player stays on Bridge with Pole #2 (tractor_flare) in Engineering Deck -> 1-shot comms hail!
                    _ = orbitCast.caseBoard?.discover(id: "orbital_decay")
                    let pulse1 = CastMap.advanceErrands(&orbitCast)
                    check(pulse1.commsHails.isEmpty, "Errand should wait until turn 2 before hailing over comms")
                    let pulse2 = CastMap.advanceErrands(&orbitCast)
                    check(pulse2.commsHails.count == 1 && pulse2.commsHails[0].name == "Commander Tala Reyes" && pulse2.commsHails[0].fromRoom == "Engineering Deck",
                          "Errand on turn 2 in comms-capable world with next pole in targetRoom must trigger 1-shot comms hail: \(pulse2)")
                    let pulse3 = CastMap.advanceErrands(&orbitCast)
                    check(pulse3.commsHails.isEmpty, "Comms hail must be one-shot (no nagging on turn 3): \(pulse3)")
                    // GridCheck must allow comms speaker without false 'elsewhere acting in this room' error!
                    let commsReply = "The bridge comm chirps softly. \"Captain, Nadia needs your command override down here in Engineering Deck,\" Tala calls over the channel."
                    let commsCheck = GridCheck.check(reply: commsReply, in: orbitCast, focus: "Helmsman Oren Pike", commsSpeakers: ["Commander Tala Reyes"])
                    check(commsCheck.hardIssues.isEmpty, "GridCheck must allow active commsSpeaker without hard issue: \(commsCheck.hardIssues)")
                    // 5. Player travels to Engineering Deck -> Tala & Nadia are BOTH present, and Pole specialist Nadia is auto-engaged!
                    orbitCast.location = "Engineering Deck"
                    _ = StoryEngine.rejoin(&orbitCast)
                    CastMap.reconcileRooms(&orbitCast)
                    let engResolved = StoryEngine.resolveArrivalAddressee(to: "", alsoTo: "", whereabouts: orbitCast.whereabouts, preferredSpecialist: "Chief Engineer Nadia Koval")
                    check(engResolved.to == "Chief Engineer Nadia Koval",
                          "Entering Engineering Deck with both Nadia & Tala must prefer Pole specialist Nadia, got: \(engResolved.to)")
                    // 6. Posture check: sitting/standing toggle + GridCheck posture & 'you repeat' detection.
                    check(CastMap.setPosture(&orbitCast, personName: nil, posture: .standing) || orbitCast.room?.player?.on == nil,
                          "Player posture can be set to standing cleanly")
                    check(Continuity.speaksForPlayer("\"Computer: locate Commander Tala Reyes,\" you repeat."),
                          "Continuity.speaksForPlayer must catch '..., you repeat.'")
                    if let engIdx = orbitCast.rooms.firstIndex(where: { $0.name == "Engineering Deck" }) {
                        if orbitCast.rooms[engIdx].player == nil {
                            orbitCast.rooms[engIdx].things.append(Thing(kind: .player, name: "You", icon: "", x: 4, y: 4, facing: .e))
                        }
                        orbitCast.roomID = orbitCast.rooms[engIdx].id
                        let postureSlip = GridCheck.check(reply: "Nadia leans back in her chair. \"While I sit here holding a wrench, Captain.\"", in: orbitCast, focus: "Chief Engineer Nadia Koval")
                        check(postureSlip.softNotes.contains(where: { $0.localizedCaseInsensitiveContains("standing on the room map") }),
                              "GridCheck must flag standing NPC described as sitting: \(postureSlip.softNotes)")
                    }
                    // 7. Offstage departure does NOT resurrect character on returning to the room they left.
                    if var pub = PrebuiltWorlds.adventure(for: CuratedExperiences.speakeasy, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        _ = CastMap.depart(&pub, name: "Dolores Vega", to: "out into the rainy night", elapsedMinutes: 5)
                        let pubAudit = CastMap.auditConservation(in: pub)
                        check(pubAudit.isEmpty, "Offstage departure in Speakeasy must pass CastMap audit: \(pubAudit)")
                        let rejoinedPub = StoryEngine.rejoin(&pub)
                        check(!rejoinedPub.contains("Dolores Vega"), "Offstage character must NOT resurrect on rejoin: \(rejoinedPub)")
                    }
                    // 8. Non-comms world (Butte de Warlencourt, 1916) physical runner return: Private Tommy Fenwick sent to Fire-Bay walks back into Company Dugout after 2 turns.
                    if var trench = PrebuiltWorlds.adventure(for: CuratedExperiences.warlencourt, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        _ = CastMap.depart(&trench, name: "Private Tommy Fenwick", to: "Snag Trench Fire-Bay", task: "checking with Corporal Alfie Briggs on the periscope", elapsedMinutes: 3)
                        check(!CastMap.hasComms(in: trench), "1916 trench world must not have sci-fi/modern voice comms")
                        _ = CastMap.advanceErrands(&trench)
                        let retPulse = CastMap.advanceErrands(&trench)
                        check(retPulse.returningNow.contains(where: { $0.name == "Private Tommy Fenwick" && $0.fromRoom == "Snag Trench Fire-Bay" }),
                              "In no-comms 1916 trench world, runner on errand must physically return into the player's room: \(retPulse)")
                        check(trench.rooms.first(where: { $0.name == "Company Dugout" })?.named("Private Tommy Fenwick") != nil,
                              "Returning Private Tommy Fenwick must be placed back on the Company Dugout room grid")
                    }
                }

                // v17: Player-initiated comms + summon, plausible undrawn errands + fetchItem/bringBack,
                // gated plausibility check, collective "Where is everyone?" roll call, showsArriving,
                // stale fix pruning, heading auto-expiry, and holdable clothing guard.
                if var orbit17 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                    // 1. Player-initiated comms must NOT rewrite away target back to local partner.
                    let hailWho = TurnRouter.parseWho(
                        #"{"why":"Player speaks on bridge.","to":"Commander Tala Reyes","about":"none"}"#,
                        in: orbit17,
                        input: "I say: \"Bridge to Nadia. Can you hear me Nadia?\""
                    )
                    check(hailWho.commsTo == "Chief Engineer Nadia Koval" && hailWho.to.isEmpty,
                          "TurnRouter.parseWho must route 'Bridge to Nadia' to commsTo without local hijack: \(hailWho)")
                    let commsLead = Fovea.playerTurn(
                        input: "I say: \"Bridge to Nadia. Can you hear me Nadia?\"",
                        parts: (did: "", said: "Bridge to Nadia. Can you hear me Nadia?"),
                        to: "",
                        also: "",
                        commsTo: "Chief Engineer Nadia Koval"
                    )
                    check(commsLead.contains("Over the comm link to Chief Engineer Nadia Koval"),
                          "Fovea.playerTurn(commsTo:) must frame outgoing comms explicitly: \(commsLead)")

                    // 2. Gated plausibility check: 0 ms (false) on normal/known turns, true on novel targets.
                    check(!TurnRouter.needsPlausibilityCheck(input: "I say: \"How is the glider holding up?\"", in: orbit17),
                          "Normal dialogue must not trigger plausibility check")
                    check(!TurnRouter.needsPlausibilityCheck(input: "I say: \"Commander Reyes, head down to engineering.\"", in: orbit17),
                          "Sending crew to known room must not trigger plausibility check")
                    check(!TurnRouter.needsPlausibilityCheck(input: "I say: \"Nadia, go to the bridge and bring Tala here.\"", in: orbit17),
                          "Fetching known cast member from known room must not trigger plausibility check")
                    check(TurnRouter.needsPlausibilityCheck(input: "I say: \"Oren, go to the galley and get me a bottle of water.\"", in: orbit17),
                          "Undrawn room + item fetch must trigger gated plausibility check")
                    check(TurnRouter.needsPlausibilityCheck(input: "I say: \"Commander, go to the alien ship and retrieve the ambassador.\"", in: orbit17),
                          "Non-existent alien ship + ambassador must trigger gated plausibility check")
                    let pContradict = TurnRouter.parsePlausibility(#"{"why":"Only a primitive glider exists.","verdict":"contradicts","pushback":"There is no alien ship or ambassador—only a primitive glider from Caldera IV.","fetch_item":""}"#)
                    check(pContradict.verdict == .contradicts && pContradict.pushback.contains("primitive glider"),
                          "parsePlausibility must parse contradicts verdict + pushback: \(pContradict)")
                    let pPlausible = TurnRouter.parsePlausibility(#"{"why":"A survey ship has a galley and water.","verdict":"plausible","pushback":"","fetch_item":"bottle of water"}"#)
                    check(pPlausible.verdict == .plausible && pPlausible.fetchItem == "bottle of water",
                          "parsePlausibility must parse plausible verdict + fetchItem: \(pPlausible)")

                    // 3. Undrawn plausible errand room ("The Galley") + fetchItem ("bottle of water") -> visible on Cast Map & returned in hand!
                    let galleyNote = CastMap.depart(
                        &orbit17,
                        name: "Helmsman Oren Pike",
                        to: "The Galley",
                        contextText: "Oren, go to the galley and get me a bottle of water.",
                        elapsedMinutes: 3,
                        fetchItem: "bottle of water"
                    )
                    check(galleyNote.contains("The Galley"), "CastMap.depart must track plausible undrawn errand room The Galley: \(galleyNote)")
                    let undrawn = CastMap.undrawnOccupiedRooms(in: orbit17)
                    check(undrawn.contains(where: { $0.room == "The Galley" && $0.people.contains(where: { $0.name == "Helmsman Oren Pike" }) }),
                          "CastMap.undrawnOccupiedRooms must show Oren in The Galley: \(undrawn)")
                    check(CastMap.auditConservation(in: orbit17).isEmpty,
                          "Undrawn errand room must preserve Conservation of Characters: \(CastMap.auditConservation(in: orbit17))")
                    _ = CastMap.advanceErrands(&orbit17)
                    let waterPulse = CastMap.advanceErrands(&orbit17)
                    check(waterPulse.returningNow.contains(where: { $0.name == "Helmsman Oren Pike" && $0.fetchedItem == "bottle of water" }),
                          "Oren must physically return from The Galley carrying bottle of water: \(waterPulse)")
                    let orenHeld = orbit17.rooms.first(where: { $0.name == "The Bridge" })?.named("Helmsman Oren Pike")?.holding ?? []
                    check(orenHeld.contains(where: { $0.localizedCaseInsensitiveContains("bottle of water") }),
                          "Returning Oren must hold 'bottle of water' on The Bridge grid: \(orenHeld)")

                    // 4. Collective "Where is everyone?" Inquiry emits Cast Map roll call for all 4 officers!
                    let rollCall = Inquiry.assemble(
                        in: orbit17,
                        partner: "Commander Tala Reyes",
                        categories: [.activity],
                        targets: .init(people: ["Commander Tala Reyes", "Helmsman Oren Pike", "Chief Engineer Nadia Koval", "Dr. Emil Sato"]),
                        input: "I say: \"Where is everyone right now?\""
                    )
                    let rollJoined = rollCall.sections.joined(separator: "\n")
                    check(rollJoined.contains("Commander Tala Reyes") && rollJoined.contains("Helmsman Oren Pike")
                          && rollJoined.contains("Chief Engineer Nadia Koval") && rollJoined.contains("Dr. Emil Sato"),
                          "Collective 'Where is everyone?' Inquiry must emit full Cast Map roll call: \(rollJoined)")

                    // 5. Player moves to Engineering Deck -> Nadia sent to Bridge to bring Tala back -> BOTH return together!
                    orbit17.location = "Engineering Deck"
                    if let eng = orbit17.rooms.first(where: { $0.name == "Engineering Deck" }) { orbit17.roomID = eng.id }
                    _ = StoryEngine.rejoin(&orbit17)
                    CastMap.reconcileRooms(&orbit17)
                    let fetchTalaNote = CastMap.depart(
                        &orbit17,
                        name: "Chief Engineer Nadia Koval",
                        to: "The Bridge",
                        contextText: "Chief, go to the bridge and bring Tala here.",
                        elapsedMinutes: 3
                    )
                    check(fetchTalaNote.contains("The Bridge"), "Nadia must depart to The Bridge: \(fetchTalaNote)")
                    // While alone in Engineering Deck, comms hail to Tala keeps move == .stay and summons her next turn.
                    let aloneComms = TurnRouter.parseDecision(
                        #"{"why":"Player hails Tala over communicator.","move":"stay","to":"Commander Tala Reyes","about":"none","inquiry":"no","extra":[]}"#,
                        in: orbit17,
                        input: "Presses communicator. Then I say: \"Tala, report to engineering.\""
                    )
                    check(aloneComms?.move == .stay && aloneComms?.commsTo == "Commander Tala Reyes",
                          "Hailing away officer over comms while alone in a comms-capable world must stay and set commsTo: \(String(describing: aloneComms))")
                    // Advance Nadia's bringBack errand (2 turns) -> BOTH Nadia and Tala return together onto Engineering Deck!
                    _ = CastMap.advanceErrands(&orbit17)
                    let bothPulse = CastMap.advanceErrands(&orbit17)
                    check(bothPulse.returningNow.contains(where: { $0.name == "Chief Engineer Nadia Koval" && $0.broughtAlong == "Commander Tala Reyes" }),
                          "Nadia must return from The Bridge together with Commander Tala Reyes: \(bothPulse)")
                    let engRoomNow = orbit17.rooms.first(where: { $0.name == "Engineering Deck" })
                    check(engRoomNow?.named("Chief Engineer Nadia Koval") != nil && engRoomNow?.named("Commander Tala Reyes") != nil,
                          "Both Nadia and Tala must be placed on Engineering Deck grid upon return")

                    // 6. Summon over comms delivers away character on next turn.
                    _ = CastMap.depart(&orbit17, name: "Commander Tala Reyes", to: "The Bridge", elapsedMinutes: 5)
                    let summoned = CastMap.summonOverComms(&orbit17, name: "Commander Tala Reyes", to: "Engineering Deck")
                    check(summoned, "CastMap.summonOverComms must put Tala in transit toward Engineering Deck")
                    let summonPulse = CastMap.advanceErrands(&orbit17)
                    check(summonPulse.returningNow.contains(where: { $0.name == "Commander Tala Reyes" }),
                          "Summoned officer must physically arrive on next advanceErrands: \(summonPulse)")

                    // 7. showsArriving accepts 'follows immediately behind her' / 'calls out' and rejects comms/waiting.
                    if let talaCard = orbit17.cast.first(where: { $0.name == "Commander Tala Reyes" }) {
                        check(StoryEngine.showsArriving(talaCard, in: "Nadia steps through the doorway, and Commander Tala Reyes follows immediately behind her."),
                              "showsArriving must accept 'follows immediately behind her'")
                        check(StoryEngine.showsArriving(talaCard, in: "\"Captain!\" Tala calls out from the threshold."),
                              "showsArriving must accept 'calls out'")
                        check(!StoryEngine.showsArriving(talaCard, in: "Tala's voice crackles over the comms speaker."),
                              "showsArriving must reject comms-only voice mention")
                        check(!StoryEngine.showsArriving(talaCard, in: "You are waiting for Tala to finish on the Bridge."),
                              "showsArriving must reject waiting-for mention")
                    }

                    // 8. Prune stale 'is elsewhere' fixes, reject utility belt in holdable, and auto-expire headings after 2 turns.
                    orbit17.fixes.append("CORRECTION: Commander Tala Reyes is elsewhere — not in Engineering Deck.")
                    CastMap.pruneStaleFixes(&orbit17)
                    check(!orbit17.fixes.contains(where: { $0.contains("Commander Tala Reyes is elsewhere") }),
                          "CastMap.pruneStaleFixes must remove stale elsewhere fix once Tala is present: \(orbit17.fixes)")
                    check(!StoryEngine.holdable("her slate utility belt"), "Utility belt must NOT be holdable")
                    check(StoryEngine.holdable("a bottle of water"), "Bottle of water must be holdable")
                    CastMap.setHeading(&orbit17, name: "Commander Tala Reyes", to: "Sensor Bay")
                    CastMap.tickHeadings(&orbit17)
                    let headingAfter1 = orbit17.whereabouts.first(where: { $0.name == "Commander Tala Reyes" })?.heading ?? ""
                    CastMap.tickHeadings(&orbit17)
                    let headingAfter2 = orbit17.whereabouts.first(where: { $0.name == "Commander Tala Reyes" })?.heading ?? ""
                    check(!headingAfter1.isEmpty && headingAfter2.isEmpty,
                          "Unacted heading must persist 1 turn and expire after 2 turns (t1='\(headingAfter1)', t2='\(headingAfter2)')")

                    // 9. Post-pole "what do I do now?" (missionInInquiry) overrides stale finished-room procedures.
                    if var b18 = orbit17.caseBoard {
                        _ = b18.discover(id: "orbital_decay")
                        _ = b18.discover(id: "tractor_flare")
                        let postPoleLines = b18.briefingLines(
                            in: orbit17,
                            partner: "Commander Tala Reyes",
                            room: "Engineering Deck",
                            newlyUnlocked: [],
                            missionInInquiry: true
                        ).joined(separator: "\n")
                        check(postPoleLines.contains("PLAYER ASKED WHAT TO DO NEXT — ANSWER DIRECTLY")
                              && postPoleLines.contains("ALREADY COMPLETE")
                              && postPoleLines.contains("Sensor Bay"),
                              "missionInInquiry in completed Engineering Deck must directly point to Sensor Bay: \(postPoleLines)")
                    }

                    // 10. v20: AI-first companion transitions, alone-in-room resolvePerson invariant,
                    // combined move+speak CaseBoard trigger, chronological arrival playerTurn,
                    // arrival-turn finale execution, 3rd-person inquiry isolation, and gated LLM away check.
                    if var alonePub = PrebuiltWorlds.adventure(for: CuratedExperiences.speakeasy, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        alonePub.location = "Flower Shop"
                        for idx in alonePub.whereabouts.indices {
                            alonePub.whereabouts[idx].here = false
                            alonePub.whereabouts[idx].leftAt = "The Hidden Speakeasy"
                        }
                        check(TurnRouter.resolvePerson("Walter Pruitt", in: alonePub, includeElsewhere: false) == nil,
                              "TurnRouter.resolvePerson(includeElsewhere: false) must return nil when player is alone in a room")
                        check(TurnRouter.resolvePerson("Walter Pruitt", in: alonePub, includeElsewhere: true) == "Walter Pruitt",
                              "TurnRouter.resolvePerson(includeElsewhere: true) must still find away Walter Pruitt")
                    }
                    if let park = PrebuiltWorlds.adventure(for: CuratedExperiences.civilWarPark, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        let parkCast = park.cast.filter { !$0.isPlayer }
                        let parkNames = parkCast.map(\.name)
                        let cp = StoryEngine.companionPrompt(
                            currentLocation: park.location,
                            destination: "Market Street",
                            input: "The retired shipwright and I step outside to Market Street together.",
                            presentCards: parkCast,
                            engagedNames: ["Gideon Ames"]
                        )
                        check(cp.contains("Gideon Ames") && cp.contains("NEVER unmentioned bystanders") && cp.contains("SOLO WALK WITH TEAM TALK"),
                              "companionPrompt must list unified PEOPLE CURRENTLY HERE, protect bystanders on 'X and I ... together', and exclude solo team-talk walks")
                        let parsedRole = StoryEngine.parseCompanions(#"{"why":"The retired shipwright goes with the player.","with_you":["the retired shipwright"],"together":"yes"}"#, presentPeople: parkNames, cast: parkCast)
                        check(parsedRole.companions == ["Gideon Ames"] && parsedRole.together,
                              "parseCompanions must map 'the retired shipwright' to Gideon Ames: \(parsedRole)")
                        let parsedSolo = StoryEngine.parseCompanions(#"{"why":"Player leaves alone.","with_you":[],"together":"no"}"#, presentPeople: parkNames, cast: parkCast)
                        check(parsedSolo.companions.isEmpty && !parsedSolo.together,
                              "parseCompanions must keep solo moves empty: \(parsedSolo)")
                    }
                    if let nasa20 = PrebuiltWorlds.adventure(for: CuratedExperiences.tranquilityLoop, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")),
                       let ampClue = nasa20.caseBoard?.clue(id: "amp_margin") {
                        let cpMoveSpeak = CaseBoard.collaborationPrompt(
                            clue: ampClue,
                            partner: "EECOM Ray Kowalski",
                            input: "I walk east down the glass corridor to the EECOM Simulation Bay. Then I say: \"Ray, can we hold Odyssey-4 on a 12-amp survival bus?\"",
                            alreadyHooked: false,
                            arrivedNow: true,
                            parts: (did: "I walk east down the glass corridor to the EECOM Simulation Bay.", said: "Ray, can we hold Odyssey-4 on a 12-amp survival bus?")
                        )
                        check(cpMoveSpeak.contains("PLAYER JUST WALKED INTO THIS ROOM")
                              && cpMoveSpeak.contains("12-amp survival bus")
                              && !cpMoveSpeak.contains("just announcing heading to this room"),
                              "collaborationPrompt on arrivedNow+spoke must focus on spoken question without movement trap: \(cpMoveSpeak)")
                    }
                    let arrivedSpeak = Fovea.playerTurn(
                        input: "I hurry back up to Snag Trench Fire-Bay. Then I say: \"Fire two green Very flares now!\"",
                        parts: (did: "I hurry back up to Snag Trench Fire-Bay.", said: "Fire two green Very flares now!"),
                        to: "Corporal Alfie Briggs",
                        also: "",
                        arrivedFrom: "Signals & Aid Sap",
                        arrivedTo: "Snag Trench Fire-Bay"
                    )
                    check(arrivedSpeak.contains("I arrive at Snag Trench Fire-Bay and meet Corporal Alfie Briggs, saying: \"Fire two green Very flares now!\"")
                          && !arrivedSpeak.contains("Alfie Briggs and say to Corporal Alfie Briggs"),
                          "Fovea.playerTurn on combined action+speech arrival must place spoken line AFTER arrival without repeating the full name twice: \(arrivedSpeak)")
                    let pureSpokenMove = Fovea.playerTurn(
                        input: "I say: \"All right, everyone, to the galley!\"",
                        parts: (did: "", said: "All right, everyone, to the galley!"),
                        to: "Commander Tala Reyes",
                        also: "",
                        arrivedFrom: "The Bridge",
                        arrivedTo: "Ship's galley"
                    )
                    check(pureSpokenMove.hasPrefix("Leaving The Bridge after saying \"All right, everyone, to the galley!\""),
                          "Fovea.playerTurn on pure spoken group move must keep spoken line before leaving: \(pureSpokenMove)")
                    let finaleCtx = Fovea.sceneContext(orbit17, arrived: true, roomAsked: false, talk: false, events: [], kept: [], executingFinale: true)
                    check(finaleCtx.contains("FOR THE FINALE: use just one brisk sentence"),
                          "Fovea.sceneContext(arrived: true, executingFinale: true) must compress arrival prose so climax fires immediately")
                    if var orbit20 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        if let oi = orbit20.whereabouts.firstIndex(where: { $0.name == "Helmsman Oren Pike" }) {
                            orbit20.whereabouts[oi].here = false
                            orbit20.whereabouts[oi].leftAt = "The Bridge"
                        }
                        orbit20.location = "Engineering Deck"
                        let suspected = GridCheck.suspectedAwayIntrusions(
                            reply: "Nadia checks the console to see if Oren is live on the bridge channel.",
                            in: orbit20,
                            commsSpeakers: []
                        )
                        check(suspected.contains(where: { $0.name == "Helmsman Oren Pike" }),
                              "suspectedAwayIntrusions must gate away-NPC narration for LLM semantic check: \(suspected)")
                    }
                    check(!GridCheck.parseAwayPresence(#"{"why":"Nadia is only checking Oren's comm channel on the Bridge.","physically_here":"no"}"#)
                          && GridCheck.parseAwayPresence(#"{"why":"Oren is depicted standing inside Engineering Deck.","physically_here":"yes"}"#),
                          "GridCheck.parseAwayPresence must cleanly separate comms/memory mentions from physical presence")

                    // 11. v21: Blind/early finale override, fair verifyDeliveryPrompt (next-step & spelled numbers),
                    // and 3rd-person canonical name reveal in nameless worlds (prevents 'Mrs. Eleanor Thorne' drift).
                    if var b21 = orbit17.caseBoard {
                        _ = b21.discover(id: "orbital_decay")
                        _ = b21.discover(id: "tractor_flare")
                        let blindExec = b21.briefingLines(in: orbit17, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: [], executingFinale: true).joined(separator: "\n")
                        check(blindExec.contains("BLIND OVERRIDE ACCEPTED") && blindExec.contains("never arguing, refusing") && !blindExec.contains("CLIMAX PAYOFF:"),
                              "Partial/blind finale execution (2/3 leads) must emit BLIND OVERRIDE ACCEPTED without spoiling CLIMAX PAYOFF: \(blindExec)")
                        let partialVerify = CaseBoard.verifyResolutionPrompt(objective: b21.objective, reply: "Nadia throws the breaker and fires the masked deflector pulse.", partialExecution: true)
                        check(partialVerify.contains("execute early/blind with partial intel"),
                              "verifyResolutionPrompt(partialExecution: true) must evaluate blind override cleanly")
                        if let engClue = b21.clue(id: "tractor_flare") {
                            let deliv = CaseBoard.verifyDeliveryPrompt(clue: engClue, reply: "I masked the pull as an aurora; now I need Dr. Sato's scan.")
                            check(deliv.contains("two hundred") && deliv.contains("another room/person still needs to provide the NEXT piece"),
                                  "verifyDeliveryPrompt must accept spelled-out numbers and next-step handoffs: \(deliv)")
                        }
                    }
                    if var park21 = PrebuiltWorlds.adventure(for: CuratedExperiences.civilWarPark, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        check(park21.nameless && park21.cast.first(where: { $0.name == "Clara Prescott" })?.known == false,
                              "Autumn on the Common should start nameless with Clara Prescott hidden")
                        let revealed = StoryEngine.revealAboutIfNameless(&park21, about: "Clara Prescott", to: "Gideon Ames")
                        check(revealed == "Clara Prescott" && park21.cast.first(where: { $0.name == "Clara Prescott" })?.known == true,
                              "revealAboutIfNameless must unlock Clara Prescott's canonical name when asking Gideon about her")
                        let keptClara = Continuity.unnamed("Gideon describes Clara Prescott's forest-green wool shawl.", in: park21, playerTold: false)
                        check(keptClara.contains("Clara Prescott"),
                              "Once revealed via inquiry, Continuity.unnamed must preserve Clara Prescott so the storyteller never invents a fake name: \(keptClara)")
                    }

                    // 12. v22: Indoor/outdoor reconciliation, measurement stripping, CastMap companion item
                    // permanence, voice-mode movePrompt, and post-resolution aftermath unwind.
                    let flowerShop = StoryEngine.parseSceneTransition(
                        #"{"move":"new","place":"Flower Shop","type":"shop","indoors":"no","with_you":[],"together":"no"}"#,
                        currentLocation: "The Velvet Lamp", visitedPlaces: ["The Velvet Lamp"], presentPeople: []
                    )
                    check(flowerShop?.roomType == "shop" && flowerShop?.indoors == true,
                          "Contradictory shop + indoors:no for 'Flower Shop' must reconcile to indoors:true: \(String(describing: flowerShop))")
                    let backAlley = StoryEngine.parseSceneTransition(
                        #"{"move":"new","place":"Back Alley","type":"shop","indoors":"no","with_you":[],"together":"no"}"#,
                        currentLocation: "The Velvet Lamp", visitedPlaces: ["The Velvet Lamp"], presentPeople: []
                    )
                    check(backAlley?.roomType == "street" && backAlley?.indoors == false,
                          "Outdoor-named 'Back Alley' with stray type:shop + indoors:no must reconcile to street/outdoors: \(String(describing: backAlley))")
                    let gardenFix = RoomBuilder.reconcileIndoorOutdoor(place: "Moonlit Garden", roomType: "garden", indoors: true)
                    check(gardenFix.roomType == "garden" && !gardenFix.indoors,
                          "Outdoor type 'garden' with indoors:true must stay outdoors: \(gardenFix)")
                    check(RoomBuilder.indoorOnlyIcons.contains("counter") && RoomBuilder.indoorOnlyIcons.contains("bar")
                          && !RoomBuilder.indoorOnlyIcons.contains("lamp") && !RoomBuilder.indoorOnlyIcons.contains("table"),
                          "RoomBuilder.indoorOnlyIcons must block indoor-only fixtures while allowing outdoor lamps/tables")
                    let cleanedDesc = StoryEngine.stripMeasurements("A narrow passage, roughly 12 by 8 meters, smelling of damp roses a few meters away.")
                    check(!cleanedDesc.lowercased().contains("meter") && cleanedDesc.contains("damp roses"),
                          "stripMeasurements must remove raw dimensions while preserving sensory prose: \(cleanedDesc)")
                    if var orbit22 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        let mpVoice = TurnRouter.movePrompt(
                            in: orbit22,
                            input: "I say: \"All right, everyone, to the galley, let's go have drinks! That's an order.\"",
                            parts: (did: "", said: "All right, everyone, to the galley, let's go have drinks! That's an order.")
                        )
                        check(mpVoice.contains("(voice mode)") && mpVoice.contains("tactical commands naming NO destination room"),
                              "TurnRouter.movePrompt must support voice-mode spoken departures while keeping destination-less commands as stay")
                        // Companion holding & wearing must survive CastMap.reconcileRooms across drawn rooms.
                        if let bi = orbit22.rooms.firstIndex(where: { $0.name == "The Bridge" }),
                           let ti = orbit22.rooms[bi].things.firstIndex(where: { $0.name == "Commander Tala Reyes" }) {
                            orbit22.rooms[bi].things[ti].holding = ["datapad", "brass key"]
                            orbit22.rooms[bi].things[ti].wearing = "charcoal uniform jacket"
                        }
                        if let wi = orbit22.whereabouts.firstIndex(where: { $0.name == "Commander Tala Reyes" }) {
                            orbit22.whereabouts[wi].place = .inRoom("Engineering Deck")
                        }
                        orbit22.location = "Engineering Deck"
                        _ = CastMap.reconcileRooms(&orbit22)
                        let movedTala = orbit22.rooms.first(where: { $0.name == "Engineering Deck" })?.named("Commander Tala Reyes")
                        check(movedTala?.holding == ["datapad", "brass key"] && movedTala?.wearing == "charcoal uniform jacket",
                              "CastMap.reconcileRooms must preserve companion holding and wearing across room transitions: \(String(describing: movedTala?.holding))")
                        // Resolved CaseBoard must omit stale crisis pending/goal items in Fovea.items.
                        orbit22.pending = ["Check shield harmonics"]
                        orbit22.progress = ["Need Emil's bio-scan"]
                        orbit22.caseBoard?.resolved = true
                        let epilogueItems = Fovea.items(orbit22, input: "Let's grab a coffee.", asking: false)
                        check(!epilogueItems.contains(where: { $0.kind == "hanging" || $0.kind == "goal" }),
                              "Fovea.items must skip stale pre-resolution pending/goal lines once CaseBoard is resolved")
                    }

                    // 13. v23: Local team Radio pill rules (hasComms, canRadio, radioablePeople),
                    // pure comms routing (no false leave_room teleports), name-mashup rejection,
                    // and ON THE COMM LINK voice grounding.
                    if var orbit23 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        check(CastMap.hasComms(in: orbit23), "The Quiet Orbit must support ship comms")
                        let radioNames = CastMap.radioablePeople(in: orbit23).map(\.name)
                        check(radioNames.contains("Chief Engineer Nadia Koval")
                              && radioNames.contains("Dr. Emil Sato")
                              && !radioNames.contains("Commander Tala Reyes")
                              && !radioNames.contains("Helmsman Oren Pike"),
                              "On The Bridge, radioablePeople must list away crew (Nadia, Emil) and exclude people already here: \(radioNames)")
                        // Hard boundary rules: cannot radio someone on another ship, hostile/enemy, or offstage glider pilot.
                        orbit23.lore.append(LoreEntry(name: "Captain Vance", kind: .person, desc: "Commander aboard another ship in outer orbit", role: "Rival captain on another ship"))
                        orbit23.whereabouts.append(Whereabout(name: "Captain Vance", at: "another ship", here: false, leftAt: "Engineering Deck", engaged: false, place: .inRoom("Engineering Deck")))
                        orbit23.lore.append(LoreEntry(name: "Kael", kind: .person, desc: "Pilot of the primitive glider above Caldera IV", role: "Uncontacted glider pilot"))
                        orbit23.whereabouts.append(Whereabout(name: "Kael", at: "in the upper atmosphere", here: false, engaged: false, place: .offstage("primitive glider")))
                        let filteredRadio = CastMap.radioablePeople(in: orbit23).map(\.name)
                        check(!filteredRadio.contains("Captain Vance") && !filteredRadio.contains("Kael"),
                              "radioablePeople must exclude people on another ship and uncontacted/offstage pilots: \(filteredRadio)")
                        // Pure radio calls must stay put in 0 ms (never trigger leave_room), while walking still moves.
                        check(TurnRouter.isPureCommsCall(
                            input: "I say: \"Bridge to engineering: Nadia you have my permission to continue.\"",
                            parts: (did: "", said: "Bridge to engineering: Nadia you have my permission to continue."),
                            in: orbit23
                        ) == "Chief Engineer Nadia Koval",
                              "Pure comms hail 'Bridge to engineering: Nadia...' must stay put and target Nadia")
                        check(TurnRouter.isPureCommsCall(
                            input: "I radio Nadia. Then I say: \"Are you aware of what's happening?\"",
                            parts: (did: "I radio Nadia", said: "Are you aware of what's happening?"),
                            in: orbit23
                        ) == "Chief Engineer Nadia Koval",
                              "Radio pill command 'I radio Nadia' must stay put and target Nadia")
                        check(TurnRouter.isPureCommsCall(
                            input: "I say: \"Bridge to Sensor Bay, what are you reading?\"",
                            parts: (did: "", said: "Bridge to Sensor Bay, what are you reading?"),
                            in: orbit23
                        ) == "Dr. Emil Sato",
                              "Station callsign 'Bridge to Sensor Bay' must resolve to stationed teammate Dr. Emil Sato")
                        check(TurnRouter.isPureCommsCall(
                            input: "I walk north to Engineering Deck. Then I say: \"Bridge to engineering, I'm on my way!\"",
                            parts: (did: "I walk north to Engineering Deck.", said: "Bridge to engineering, I'm on my way!"),
                            in: orbit23
                        ) == nil,
                              "Walking to Engineering Deck while announcing over comms must NOT be blocked from moving")
                        // Cross-character name mashup ("Nadia Reyes") must NOT drag Commander Tala Reyes!
                        let mashupComp = StoryEngine.resolveCompanionEntries(
                            rawList: ["Nadia Reyes"],
                            presentPeople: ["Commander Tala Reyes", "Helmsman Oren Pike"],
                            cast: orbit23.cast
                        )
                        check(mashupComp.isEmpty && TurnRouter.resolvePerson("Nadia Reyes", in: orbit23, includeElsewhere: false) == nil,
                              "Cross-character mashup 'Nadia Reyes' must never match Commander Tala Reyes: \(mashupComp)")
                        // Comms speaker card & CaseBoard radio call guidance.
                        let commsCtx = Fovea.sceneContext(orbit23, arrived: false, roomAsked: false, talk: false, events: [], kept: [], commsSpeakers: ["Chief Engineer Nadia Koval"])
                        check(commsCtx.contains("## ON THE COMM LINK") && commsCtx.contains("Chief Engineer Nadia Koval") && commsCtx.contains("Voice:"),
                              "Fovea.sceneContext(commsSpeakers:) must include ON THE COMM LINK voice card for Nadia")
                        if var b23 = orbit23.caseBoard {
                            _ = b23.discover(id: "orbital_decay")
                            let radioBrief = b23.briefingLines(in: orbit23, partner: "Commander Tala Reyes", room: "The Bridge", newlyUnlocked: [], commsTo: "Chief Engineer Nadia Koval").joined(separator: "\n")
                            check(radioBrief.contains("RADIO CALL WITH NADIA") && !radioBrief.contains("Have Tala answer"),
                                  "CaseBoard.briefingLines(commsTo:) must let Nadia answer her own radio call: \(radioBrief)")
                        }
                    }
                    if let nasa23 = PrebuiltWorlds.adventure(for: CuratedExperiences.tranquilityLoop, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        let nasaRadio = CastMap.radioablePeople(in: nasa23).map(\.name)
                        check(CastMap.hasComms(in: nasa23) && nasaRadio.contains("EECOM Ray Kowalski") && nasaRadio.contains("Dr. Hannah Cho"),
                              "NASA Tranquility Loop must allow radioing Ray and Dr. Hannah Cho over Flight loop: \(nasaRadio)")
                    }
                    if let war23 = PrebuiltWorlds.adventure(for: CuratedExperiences.warlencourt, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        check(!CastMap.hasComms(in: war23) && CastMap.radioablePeople(in: war23).isEmpty,
                              "1916 Butte de Warlencourt trenches must NOT enable voice radio pills")
                    }
                    if let bar23 = PrebuiltWorlds.adventure(for: CuratedExperiences.speakeasy, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        check(!CastMap.hasComms(in: bar23) && CastMap.radioablePeople(in: bar23).isEmpty,
                              "1925 Speakeasy must NOT enable voice radio pills")
                    }

                    // 14. v24: Split-JSON object merging, physical walk non-comms guard, full reply-tail
                    // preservation in verifyDeliveryPrompt, NPC-anchored seating, and corridor furnishing.
                    let splitRaw = #"{"why":"The player explicitly stated they are hurrying back to Snag Trench Fire-Bay,"} {"move":"return","place":"Snag Trench Fire-Bay","type":"","indoors":"","with_you":[],"together":"no"}"#
                    let splitParsed = StoryEngine.parseSceneTransition(
                        splitRaw,
                        currentLocation: "Signals & Aid Sap",
                        visitedPlaces: ["Snag Trench Fire-Bay", "Company Dugout"],
                        presentPeople: ["Signaller Jack Mercer"]
                    )
                    check(splitParsed?.mode == .returning && splitParsed?.place == "Snag Trench Fire-Bay",
                          "JSONExtract.object must merge consecutive top-level JSON objects from MLX split output: \(String(describing: splitParsed))")
                    if let orbit24 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        let walkWho = TurnRouter.parseWho(#"{"why":"The player is heading over to see Sato.","to":"Dr. Emil Sato","about":"none"}"#, in: orbit24, input: "I head over to see Sato.")
                        check(walkWho.commsTo.isEmpty && TurnRouter.hasPlayerLocomotionAction(input: "I head over to see Sato.", parts: nil),
                              "Physical walk 'I head over to see Sato.' without comms cue must NOT become commsTo: \(walkWho)")
                        if let clue = orbit24.caseBoard?.clue(id: "tractor_flare") {
                            let longReply = String(repeating: "Warm cobalt light fills Engineering Deck. ", count: 65) + "Get Dr. Sato's bio-telemetry from Sensor Bay right now!"
                            let dp = CaseBoard.verifyDeliveryPrompt(clue: clue, reply: longReply)
                            check(dp.contains("Get Dr. Sato's bio-telemetry from Sensor Bay right now!"),
                                  "verifyDeliveryPrompt must preserve the full tail of long arrival replies via replyWindow")
                        }
                    }
                    if var bar24 = PrebuiltWorlds.adventure(for: CuratedExperiences.speakeasy, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        let distantArr = StoryEngine.RoomArrangement(
                            moves: true,
                            whereText: "at the small round table",
                            posture: .sitting,
                            companionComes: false,
                            companionPosture: .stays,
                            facing: "Dolores Vega"
                        )
                        _ = StoryEngine.applyRoomArrangement(&bar24, distantArr, targetName: "Dolores Vega")
                        if let rm = bar24.room, let me = rm.player, let dol = rm.named("Dolores Vega") {
                            let dist = RoomGrid.distance(me, dol)
                            check(dist <= 2.2,
                                  "Sitting down facing Dolores Vega must seat player near Dolores (not 6 squares away at a distant table): dist=\(dist)")
                        }
                    }
                    check(RoomBuilder.template("corridor").pieces.count >= 2,
                          "RoomBuilder corridor template must have >= 2 pieces to satisfy indoor-furnished")

                    // 15. v25: Companion invite double-check (parting remarks & room-splitting),
                    // dictation-plural comms summons, radio-summon finale gate, anchored post-quote
                    // voice tags, and external radio-broadcast non-hijack.
                    if var orbit25 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                        let engCards = orbit25.cast.filter { $0.name.contains("Nadia") }
                        let partingPrompt = StoryEngine.companionPrompt(
                            currentLocation: "Engineering Deck",
                            destination: "Sensor Bay",
                            input: "I turn to Nadia. Then I say: \"How much time do you have left? I mean to make my way over to the sensor bay now\"",
                            presentCards: engCards,
                            engagedNames: ["Chief Engineer Nadia Koval"]
                        )
                        check(partingPrompt.contains("MERELY TALKING / PARTING REMARK") && partingPrompt.contains("SPLITTING UP / DIFFERENT DESTINATIONS"),
                              "companionPrompt must explicitly exclude parting remarks and splitting up to different rooms")

                        let verifyPrompt = StoryEngine.verifyCompanionsPrompt(
                            currentLocation: "Sensor Bay",
                            destination: "The Bridge",
                            input: "I say: \"Chief, I think we're gonna need you to go to engineering and I'm gonna head to the bridge and Dr Sato will stay down here.\"",
                            proposedCompanions: ["Chief Engineer Nadia Koval"]
                        )
                        check(verifyPrompt.contains("PROPOSED TO TAG ALONG") && verifyPrompt.contains("DIFFERENT room"),
                              "verifyCompanionsPrompt must double-check whether proposed companions go to the SAME destination")

                        let droppedSplit = StoryEngine.parseCompanionVerify(
                            #"{"why":"Player sent Nadia to Engineering while heading to The Bridge.","invited":"no","keep":[]}"#,
                            proposed: ["Chief Engineer Nadia Koval"],
                            cast: orbit25.cast
                        )
                        check(droppedSplit.companions.isEmpty && !droppedSplit.together,
                              "parseCompanionVerify(invited: no) must drop uninvited/splitting companions: \(droppedSplit)")

                        let trimmed = StoryEngine.parseCompanionVerify(
                            #"{"why":"Only Tala was invited to join the player.","invited":"yes","keep":["Commander Tala Reyes"]}"#,
                            proposed: ["Commander Tala Reyes", "Helmsman Oren Pike"],
                            cast: orbit25.cast
                        )
                        check(trimmed.companions == ["Commander Tala Reyes"] && trimmed.together,
                              "parseCompanionVerify(invited: yes, keep: subset) must trim uninvited bystanders: \(trimmed)")

                        let keptAll = StoryEngine.parseCompanionVerify(
                            #"{"why":"Player ordered everyone to the galley together.","invited":"yes","keep":[]}"#,
                            proposed: ["Commander Tala Reyes", "Helmsman Oren Pike"],
                            cast: orbit25.cast
                        )
                        check(keptAll.companions == ["Commander Tala Reyes", "Helmsman Oren Pike"] && keptAll.together,
                              "parseCompanionVerify(invited: yes, keep: []) must preserve proposed companions: \(keptAll)")

                        check(StoryEngine.hasCommsSummonCue("Reports to the bridge commander")
                              && StoryEngine.hasCommsSummonCue("Report to Engineering Deck right now.")
                              && StoryEngine.hasCommsSummonCue("Come up here, Tala.")
                              && !StoryEngine.hasCommsSummonCue("Can you hear me, Nadia?"),
                              "hasCommsSummonCue must match dictation-plural 'Reports to the bridge' without false positives")

                        if var readyBoard = orbit25.caseBoard {
                            for i in readyBoard.clues.indices { readyBoard.clues[i].stage = .resolved }
                            check(!CaseBoard.shouldCheckCommit(board: readyBoard, arrivedNow: false, spokeOnArrival: false, newlyUnlockedCount: 0, isCommsSummon: true, input: "I radio Tala. Then I say: \"Reports to the bridge commander\""),
                                  "CaseBoard.shouldCheckCommit must skip outgoing radio summons even when ready for finale")
                            check(CaseBoard.shouldCheckCommit(board: readyBoard, arrivedNow: false, spokeOnArrival: false, newlyUnlockedCount: 0, isCommsSummon: false, input: "I say: \"Engage\""),
                                  "CaseBoard.shouldCheckCommit must still run on in-place 'Engage' finale command")
                            let fp = CaseBoard.finaleCommandPrompt(objective: readyBoard.objective, input: "I say: \"Chief, go to engineering and I'll head to the bridge\"", lastReply: "", ready: true)
                            check(fp.contains("assigning crew/people to different rooms") && fp.contains("summoning someone over radio"),
                                  "finaleCommandPrompt must explicitly exclude station assignments and radio summons")
                        }

                        // VoiceCast: post-quote narration mentioning another character speaking later in the
                        // same sentence (`she says, and Oren chuckles,`) must NEVER steal Nadia's quote voice.
                        let orbitCast = VoiceCast.build(cast: orbit25.cast, facts: orbit25.facts, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "Chief Engineer Nadia Koval")
                        let multiQuoteReply = """
                        Nadia leans over the rail. "Power grid is steady," she says, glancing over at Oren, and Oren chuckles quietly. "You didn't even spill the coffee," Nadia adds as Oren laughs from the helm. "Ready whenever you are," she tells you.
                        """
                        let attr = orbitCast.segmentAttributed(
                            multiQuoteReply,
                            quoteSpeakers: ["Chief Engineer Nadia Koval", "Chief Engineer Nadia Koval", "Chief Engineer Nadia Koval"]
                        ).filter(\.isDialogue)
                        check(attr.count == 3 && attr.allSatisfy { $0.speaker?.name == "Chief Engineer Nadia Koval" },
                              "VoiceCast.segmentAttributed must NOT let later-clause 'and Oren chuckles' override Nadia's LLM voice: \(attr.map { $0.speaker?.name ?? "nil" })")

                        // External broadcast: `whoPrompt` + `parseWho` must keep external craft/pilot broadcasts
                        // on `to == ""` instead of hijacking onto the local engaged officer.
                        orbit25.location = "Sensor Bay"
                        for i in orbit25.whereabouts.indices {
                            let isEmil = orbit25.whereabouts[i].name.contains("Emil")
                            orbit25.whereabouts[i].here = isEmil
                            orbit25.whereabouts[i].engaged = isEmil
                        }
                        let extPrompt = TurnRouter.whoPrompt(
                            in: orbit25,
                            input: "I say: \"You should be able to take your craft down now and get out of the storm\"",
                            parts: (did: "", said: "You should be able to take your craft down now and get out of the storm"),
                            lastReply: "The flyer's voice crackles back over the open weather channel."
                        )
                        check(extPrompt.contains("external outsider, craft, flyer, pilot") && extPrompt.contains("NEVER redirect an external broadcast"),
                              "TurnRouter.whoPrompt must explicitly route external radio/craft broadcasts to 'nobody'")
                        let extParsed = TurnRouter.parseWho(
                            #"{"why":"The captain is speaking to the glider pilot over the open channel.","to":"the glider pilot","about":"none"}"#,
                            in: orbit25,
                            input: "I say: \"You should be able to take your craft down now and get out of the storm\""
                        )
                        check(extParsed.to.isEmpty && extParsed.commsTo.isEmpty,
                              "TurnRouter.parseWho must NOT hijack unmatched external addressee 'the glider pilot' onto local Dr. Emil Sato: \(extParsed)")

                        // v26: room-scale no-metres scoping, VoiceCast pronoun-subject precedence & cross-para
                        // comms attribution, destination-aware companion prompts, arrival addressee & fast-fovea
                        // companion `to`, partial-teaser delivery rejection, returning-room beat, third-party
                        // inquiry bio filter, away-cast grounding anchor, CJK tidy, and tactical-pull flags.
                        check(TestRunner.hasRoomMetres("The glider is below 50 kilometers; it's losing eighty meters per second.") == nil
                              && TestRunner.hasRoomMetres("A poet must walk where he is not counted by the meter.") == nil
                              && TestRunner.hasRoomMetres("The bar is 3 metres away across the room.") != nil
                              && TestRunner.hasRoomMetres("She stands four meters to your left.") != nil
                              && TestRunner.hasRoomMetres("A ledge sits 2.5m ahead and 50 cm high.") != nil
                              && TestRunner.hasRoomMetres("He steps a meter away from the door.") != nil,
                              "TestRunner.hasRoomMetres must catch room-grid metric leaks without false positives on kilometers, velocity, or poetic meter")

                        if var nasa26 = PrebuiltWorlds.adventure(for: CuratedExperiences.tranquilityLoop, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                            // b23 t12: Hannah + Diane both in Mission Control Trench; Hannah's "She glances toward the FIDO console where Diane Mercer is seated..."
                            // must stay on Hannah and NEVER attribute "Diane's got the lunar orbital track" to Diane!
                            for wi in nasa26.whereabouts.indices {
                                if nasa26.whereabouts[wi].name.contains("Hannah") {
                                    nasa26.whereabouts[wi].here = true
                                    nasa26.whereabouts[wi].engaged = true
                                } else {
                                    nasa26.whereabouts[wi].engaged = false
                                }
                            }
                            if let idx = nasa26.rooms.firstIndex(where: { $0.name == nasa26.location }) {
                                var hThing = Thing(kind: .person, name: "Dr. Hannah Cho", icon: "", x: 3, y: 3, w: 1, d: 1, facing: .s)
                                hThing.holding = ["fountain pen"]
                                nasa26.rooms[idx].things.append(hThing)
                            }
                            let hannahReply = """
                            As you pass by, Dr. Hannah Cho falls into step beside you. "I've got it," she says, her voice low and steady.

                            She glances toward the FIDO console where Diane Mercer is seated, her finger tracing a trajectory line with precision. "Diane's got the lunar orbital track visualized; the rest of us are just holding the line."
                            """
                            check(TestRunner.hasSelfThirdPerson(reply: hannahReply, adventure: nasa26, focus: "Dr. Hannah Cho") == nil,
                                  "hasSelfThirdPerson must NOT let subordinate 'where Diane Mercer is seated' steal 'She' from Hannah (b23 t12)")
                            // Engaged companion arriving in Trench with no local named must still populate `to` so fast fovea fires.
                            let trenchArr = StoryEngine.resolveArrivalAddressee(
                                to: "",
                                alsoTo: "",
                                whereabouts: nasa26.whereabouts,
                                preferredSpecialist: "",
                                input: "I follow Dr. Cho down to Mission Control Trench. \"You've got this, Flight.\"",
                                parts: (did: "I follow Dr. Cho down to Mission Control Trench.", said: "You've got this, Flight."),
                                cast: nasa26.cast
                            )
                            check(trenchArr.to == "Dr. Hannah Cho" && !trenchArr.explicitLocalOverride,
                                  "resolveArrivalAddressee must populate `to` with engaged companion Hannah so fast fovea fires: \(trenchArr)")
                        }

                        if let bridge26 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                            // b4 t2: narration-only comms lead-in ("Nadia's voice cuts through...") must carry into next paragraph's quote.
                            let commsSelfSlip = """
                            Finally, sharp and clear against the dim glow of the viewscreen, Nadia's voice cuts through the comms speaker. It is brisk and steady.

                            "Copy, Captain," she says. "You need to come down to Engineering Deck. Nadia is busy keeping the fusion core humming."
                            """
                            check(TestRunner.hasSelfThirdPerson(reply: commsSelfSlip, adventure: bridge26, focus: "Commander Tala Reyes", commsSpeakers: ["Chief Engineer Nadia Koval"]) != nil,
                                  "hasSelfThirdPerson must carry narration-only comms speaker lead-in across paragraphs to catch Nadia's 3rd-person slip (b4 t2)")

                            // b3 t3: GridCheck.grounding must anchor stationary away cast so storyteller never places Emil by the door.
                            var eng26 = bridge26
                            eng26.location = "Engineering Deck"
                            for i in eng26.whereabouts.indices {
                                let isNadia = eng26.whereabouts[i].name.contains("Nadia")
                                eng26.whereabouts[i].here = isNadia
                                eng26.whereabouts[i].engaged = isNadia
                                if eng26.whereabouts[i].name.contains("Tala") || eng26.whereabouts[i].name.contains("Oren") {
                                    eng26.whereabouts[i].leftAt = "The Bridge"
                                    eng26.whereabouts[i].place = .inRoom("The Bridge")
                                }
                            }
                            if let engIdx = eng26.rooms.firstIndex(where: { $0.name == "Engineering Deck" }),
                               eng26.rooms[engIdx].player == nil {
                                eng26.rooms[engIdx].things.append(Thing(kind: .player, name: "You", icon: "", x: 4, y: 4, facing: .e))
                            }
                            let engGround = GridCheck.grounding(in: eng26, focused: Fovea.facing(eng26), detailed: false, showReach: false).joined(separator: "\n")
                            check(engGround.contains("Elsewhere (NOT in Engineering Deck") && engGround.contains("Dr. Emil Sato (in Sensor Bay)"),
                                  "GridCheck.grounding must include stationary away-cast anchor for Dr. Emil Sato in Sensor Bay: \(engGround)")

                            // b3 t3 flags + b3 t1 CJK tidy + b1 t5 verifyDeliveryPrompt + b16 t12 ALREADY UNCOVERED.
                            let maskFlags = TurnRouter.flagsPrompt(in: eng26, input: "I say: \"Masked pull green light\"", parts: (did: "", said: "Masked pull green light"))
                            check(maskFlags.contains("masked pull"),
                                  "TurnRouter.flagsPrompt must explicitly exclude tactical commands like 'masked pull' from item tag")
                            check(StoryEngine.tidy("We could catch it with the gravity井 tentacles.") == "We could catch it with the gravity tentacles.",
                                  "StoryEngine.tidy must strip stray CJK ideograph token leaks")
                            if var b26 = eng26.caseBoard {
                                _ = b26.discover(id: "orbital_decay")
                                let alreadyLines = b26.briefingLines(in: eng26, partner: "Chief Engineer Nadia Koval", room: "Engineering Deck", newlyUnlocked: []).joined(separator: "\n")
                                check(alreadyLines.contains("do NOT ask the player to re-verify"),
                                      "CaseBoard ALREADY UNCOVERED must prevent re-verifying solved steps: \(alreadyLines)")
                                if let sensorClue = b26.clue(id: "pilot_motive") {
                                    let dp = CaseBoard.verifyDeliveryPrompt(clue: sensorClue, reply: "There's a woman in there. It's not decoded yet; I'll get you the audio feed in thirty seconds.")
                                    check(dp.contains("not decoded yet") && dp.contains("vague partial hint"),
                                          "verifyDeliveryPrompt must reject partial-teaser stalls promising future decoding")
                                }
                            }
                        }

                        // b6 t3: companion prompts know who waits at destination, and arrival speech naming Jack overrides Alfie.
                        if var dli26 = PrebuiltWorlds.adventure(for: CuratedExperiences.warlencourt, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                            let alfieCards = dli26.cast.filter { $0.name.contains("Alfie") }
                            let dliCP = StoryEngine.companionPrompt(
                                currentLocation: "Snag Trench Fire-Bay",
                                destination: "Signals & Aid Sap",
                                input: "I head east into the Signals & Aid Sap. \"Jack, let's splice the Fullerphone leads.\"",
                                presentCards: alfieCards,
                                engagedNames: ["Corporal Alfie Briggs"],
                                destinationPeople: ["Signaller Jack Mercer"]
                            )
                            let dliVP = StoryEngine.verifyCompanionsPrompt(
                                currentLocation: "Snag Trench Fire-Bay",
                                destination: "Signals & Aid Sap",
                                input: "I head east into the Signals & Aid Sap. \"Jack, let's splice the Fullerphone leads.\"",
                                proposedCompanions: ["Corporal Alfie Briggs"],
                                destinationPeople: ["Signaller Jack Mercer"]
                            )
                            check(dliCP.contains("PEOPLE ALREADY WAITING AT Signals & Aid Sap: Signaller Jack Mercer")
                                  && dliVP.contains("PEOPLE ALREADY WAITING AT Signals & Aid Sap")
                                  && dliVP.contains("Jack, let's splice"),
                                  "Companion prompts must list destination cast and exclude destination-addressed 'let's' turns")
                            dli26.location = "Signals & Aid Sap"
                            for i in dli26.whereabouts.indices {
                                let isAlfie = dli26.whereabouts[i].name.contains("Alfie")
                                let isJack = dli26.whereabouts[i].name.contains("Jack")
                                dli26.whereabouts[i].here = isAlfie || isJack
                                dli26.whereabouts[i].engaged = isAlfie
                            }
                            let sapArr = StoryEngine.resolveArrivalAddressee(
                                to: "",
                                alsoTo: "",
                                whereabouts: dli26.whereabouts,
                                preferredSpecialist: "Signaller Jack Mercer",
                                input: "I head east into the Signals & Aid Sap. \"Jack, let's splice the Fullerphone leads.\"",
                                parts: (did: "I head east into the Signals & Aid Sap.", said: "Jack, let's splice the Fullerphone leads."),
                                cast: dli26.cast
                            )
                            check(sapArr.to == "Signaller Jack Mercer" && sapArr.explicitLocalOverride && sapArr.autoEngageIndex != nil,
                                  "resolveArrivalAddressee must override Alfie with explicitly addressed Jack on arrival (b6 t3): \(sapArr)")
                        }

                        // b36 t8 colloquial intro + b14 t6 returning-room beat + b8 t6 third-party person-bio filter.
                        if let bar26 = PrebuiltWorlds.adventure(for: CuratedExperiences.speakeasy, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                            check(TestRunner.hasSelfThirdPerson(reply: "\"Walter's the name,\" he replies evenly.", adventure: bar26, focus: "Walter Pruitt") == nil,
                                  "hasSelfThirdPerson must allow idiomatic self-introduction 'Walter's the name' (b36 t8)")
                            let retCtx = Fovea.sceneContext(bar26, arrived: true, roomAsked: false, talk: false, events: [], kept: [], returning: true)
                            check(retCtx.contains("RETURNING TO ") && retCtx.contains("without re-describing the room or re-introducing anyone's appearance"),
                                  "Fovea.sceneContext(arrived: true, returning: true) must emit concise re-entry guidance: \(retCtx)")
                            let bioKept = [
                                Fovea.Item(kind: "person", text: "Walter Pruitt learned baking from his mother in Bakersfield."),
                                Fovea.Item(kind: "person", text: "Dolores Vega grew up near the harbor.")
                            ]
                            let aboutCtx = Fovea.sceneContext(
                                bar26,
                                arrived: false,
                                roomAsked: false,
                                talk: true,
                                events: [],
                                kept: bioKept,
                                talkTo: "Walter Pruitt",
                                inquirySections: ["Backstory for Dolores Vega:\n  - Grew up near the harbor."],
                                aboutOther: "Dolores Vega"
                            )
                            check(!aboutCtx.contains("Bakersfield") && aboutCtx.contains("harbor"),
                                  "Fovea.sceneContext must filter speaker's unrelated 'person' bio when Inquiry answers about a third party (b8 t6)")
                            check(!bar26.ledger.hasActiveCountdown && bar26.ledger.events.isEmpty && bar26.ledger.countdownGroundingLine(at: bar26.clock) == nil && bar26.ledger.situationGroundingLine() == nil,
                                  "Open-ended Speakeasy must have NO active countdown or scheduled events (zero countdown tokens)")
                            check(!bar26.ledger.relationships.isEmpty && !bar26.ledger.knowledge.isEmpty,
                                  "Speakeasy blueprint should expose cozy Walter/Dolores alliance and secrets for Story Studio inspection")
                        }

                        // v27: Director's Ledger (optional Game Clock + Live Situation), SpatialFrame.shipboard,
                        // context-aware affirmative move routing, prebuilt opening rebuild skip, unnamed-player guard.
                        if var orbit27 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                            check(orbit27.spatialFrame == .shipboard, "Quiet Orbit must use SpatialFrame.shipboard")
                            check(orbit27.ledger.hasActiveCountdown && orbit27.ledger.countdown?.remaining(at: orbit27.clock) == 18,
                                  "Quiet Orbit must start with an 18-minute authoritative countdown")
                            check(orbit27.ledger.situation.count == 3, "Quiet Orbit must start with 3 synced Live Situation gauges")

                            let openLead = Fovea.lead(orbit27, input: "Begin.", arrived: false, events: [], kept: [], instruction: true)
                            check(openLead.contains("18 minutes remaining") && openLead.contains("Live situation"),
                                  "Opening prompt must include authoritative countdown and live situation: \(openLead)")

                            let orbitGround = GridCheck.grounding(in: orbit27, focused: Fovea.facing(orbit27), detailed: false, showReach: false).joined(separator: "\n")
                            check(orbitGround.contains("18 minutes remaining") && orbitGround.contains("Live situation"),
                                  "GridCheck.grounding must include authoritative countdown and live situation: \(orbitGround)")
                            check(!orbitGround.lowercased().contains("facing north") && !orbitGround.lowercased().contains("facing south"),
                                  "Shipboard grounding must not emit compass facing words: \(orbitGround)")

                            let orbitItems = Fovea.items(orbit27, input: "look around", asking: true).map(\.text).joined(separator: "\n")
                            check(orbitItems.contains("forward") && orbitItems.contains("port") && !orbitItems.contains("north wall") && !orbitItems.contains("west wall"),
                                  "Shipboard Fovea.items must label doors forward/port instead of north/west: \(orbitItems)")

                            let timeAns = Looks.answer(L(kind: .time), in: orbit27).text
                            check(timeAns.contains("18 minutes remaining"), "Looks .time must surface active countdown: \(timeAns)")
                            let roomAns = Looks.answer(L(kind: .waysOut), in: orbit27).text
                            check(roomAns.contains("forward") && roomAns.contains("port"), "Looks .waysOut must use shipboard door labels: \(roomAns)")

                            // v28: Global calendar rollover, scheduled events firing & cancellation, alliances,
                            // epistemic knowledge guards & room propagation, and reactive triggers.
                            check(orbit27.ledger.events.count == 2 && orbit27.ledger.relationships.count >= 3 && orbit27.ledger.knowledge.count == 3,
                                  "Quiet Orbit must hydrate full WorldBlueprint (events, alliances, knowledge)")
                            if let baseClock = orbit27.clock {
                                let dayRoll = orbit27.ledger.clockConfig?.formattedDateTime(clock: baseClock + 1440) ?? ""
                                check(dayRoll.contains("Day 2"), "Global calendar must roll across midnight to Day 2: \(dayRoll)")
                                // At +8m, storm lightning surge fires while primary 18m deadline stays active.
                                let firedAt8 = orbit27.ledger.advanceEvents(at: baseClock + 8)
                                check(firedAt8.count == 1 && firedAt8[0].id == "evt_orbit_lightning",
                                      "Advancing clock +8m must fire Storm lightning surge scheduled event")
                                let alerts = orbit27.ledger.drainEventAlerts()
                                check(alerts.count == 1 && alerts[0].contains("SCHEDULED EVENT NOW"),
                                      "Fired scheduled event must queue SCHEDULED EVENT NOW director alert")
                                // Epistemic knowledge foveation: Tala on Bridge must see her own secret, NEVER receive a
                                // pink-elephant DOES NOT KNOW YET block mentioning Nadia's aurora rig or Emil's pilot identity!
                                let talaKnow = orbit27.ledger.knowledgeGroundingLines(forSpeaker: "Commander Tala Reyes", present: ["Commander Tala Reyes", "Helmsman Oren Pike"]).joined(separator: "\n")
                                check(talaKnow.contains("survey crew")
                                      && !talaKnow.contains("DOES NOT KNOW YET")
                                      && !talaKnow.contains("aurora")
                                      && !talaKnow.contains("feverish child"),
                                      "Tala epistemic grounding must foveate unknown secrets out of the prompt: \(talaKnow)")
                                // Room-level propagation: when Nadia shares the aurora rig aloud with You & Tala, Tala learns it!
                                let spread = orbit27.ledger.propagateKnowledge(
                                    spokenText: "Timing a gentle deflector cushion inside the storm's ion flare masks the rescue as a natural aurora.",
                                    speaker: "Chief Engineer Nadia Koval",
                                    presentPeople: ["Chief Engineer Nadia Koval", "Commander Tala Reyes"]
                                )
                                let talaKnowAfter = orbit27.ledger.knowledgeGroundingLines(forSpeaker: "Commander Tala Reyes", present: ["Commander Tala Reyes", "Helmsman Oren Pike"]).joined(separator: "\n")
                                check(!spread.isEmpty
                                      && orbit27.ledger.knowledge.first(where: { $0.id == "k_aurora_rig" })?.isKnown(by: "Commander Tala Reyes") == true
                                      && talaKnowAfter.contains("aurora")
                                      && !talaKnowAfter.contains("feverish child"),
                                      "Speaking a known secret aloud in a room must propagate it into Tala's grounding without leaking Emil's secret: \(talaKnowAfter)")
                                // Dynamic alliance shift.
                                let shifted = orbit27.ledger.shiftRelationship(from: "Commander Tala Reyes", to: "Chief Engineer Nadia Koval", delta: 1, reason: "Backed her aurora plan")
                                check(shifted != nil && orbit27.ledger.relationships.first(where: { $0.id == "rel_tala_nadia" })?.stance == .allied,
                                      "Shifting Tala→Nadia +1 must promote stance from Warm to Allied")
                                // Clock tick + expiration on sleep/stall + CaseBoard sync/resolution back to N/A.
                                check(orbit27.ledger.tick(at: baseClock + 2) == nil && orbit27.ledger.countdown?.remaining(at: baseClock + 2) == 16,
                                      "Advancing clock by +2 min must leave 16 minutes remaining")
                                let expNote = orbit27.ledger.tick(at: baseClock + 480)
                                check(expNote != nil && orbit27.ledger.countdown?.expired == true,
                                      "Sleeping +8 hours must expire the 18-minute countdown")
                                let expGround = orbit27.ledger.countdownGroundingLine(at: baseClock + 480) ?? ""
                                check(expGround.contains("DEADLINE EXPIRED"), "Expired countdown grounding must warn DEADLINE EXPIRED: \(expGround)")
                            }
                            if var b27 = orbit27.caseBoard {
                                _ = b27.discover(id: "tractor_flare")
                                orbit27.ledger.sync(with: b27)
                                check(orbit27.ledger.situation.first(where: { $0.id == "deflector" })?.settled == true,
                                      "Syncing after tractor_flare must mark Deflector Rig settled")
                                b27.resolved = true
                                orbit27.ledger.sync(with: b27)
                                check(!orbit27.ledger.hasActiveCountdown && orbit27.ledger.countdownGroundingLine(at: orbit27.clock) == nil,
                                      "Resolving the mission must clear countdown back to N/A")
                            }

                            // Dynamic deadline parser (zero regex).
                            let dyn = WorldLedger.parseDynamicDeadline("20 min: last train leaves", at: 1320)
                            check(dyn?.dueAt == 1340 && dyn?.label == "last train leaves",
                                  "parseDynamicDeadline must parse '20 min: last train leaves' cleanly")
                            check(WorldLedger.parseDynamicDeadline("N/A", at: 1320) == nil
                                  && WorldLedger.parseDynamicDeadline("", at: 1320) == nil
                                  && WorldLedger.parseDynamicDeadline("always empty", at: 1320) == nil,
                                  "parseDynamicDeadline must reject N/A / empty values")

                            // Turn 3 context-aware affirmative move-invitation routing.
                            let inviteReply = "She gestures toward the forward lift. \"Are you ready to go down there with me?\""
                            check(!TurnRouter.canFastStay(input: "Yes.", parts: (did: "", said: "Yes."), lastReply: inviteReply, in: orbit27),
                                  "canFastStay must NOT blind-stay 'Yes.' when NPC just asked a move invitation")
                            check(TurnRouter.canFastStay(input: "Engage.", parts: (did: "", said: "Engage."), lastReply: "Oren waits at the helm.", in: orbit27),
                                  "canFastStay must still allow bare command 'Engage.' with no open question or heading")
                            if let ti = orbit27.whereabouts.firstIndex(where: { $0.name.contains("Tala") }) {
                                orbit27.whereabouts[ti].heading = "Engineering Deck"
                            }
                            check(!TurnRouter.canFastStay(input: "Ready.", parts: (did: "", said: "Ready."), lastReply: "Tala stands by the lift.", in: orbit27),
                                  "canFastStay must NOT blind-stay when an engaged NPC has an active heading")
                            let mvPrompt = TurnRouter.movePrompt(in: orbit27, input: "Yes.", parts: (did: "", said: "Yes."), lastReply: inviteReply)
                            check(mvPrompt.contains("ACTIVE HEADING") && mvPrompt.contains("Are you ready to go down there with me?"),
                                  "TurnRouter.movePrompt must include ACTIVE HEADING and move-invitation context")
                            let cp27 = StoryEngine.companionPrompt(
                                currentLocation: "The Bridge",
                                destination: "Engineering Deck",
                                input: "Yes.",
                                presentCards: orbit27.cast.filter { $0.name.contains("Tala") },
                                engagedNames: ["Commander Tala Reyes"],
                                destinationPeople: ["Chief Engineer Nadia Koval"],
                                lastReply: inviteReply
                            )
                            let vp27 = StoryEngine.verifyCompanionsPrompt(
                                currentLocation: "The Bridge",
                                destination: "Engineering Deck",
                                input: "Yes.",
                                proposedCompanions: ["Commander Tala Reyes"],
                                destinationPeople: ["Chief Engineer Nadia Koval"],
                                lastReply: inviteReply
                            )
                            check(cp27.contains("PREVIOUS NPC LINE:") && vp27.contains("PREVIOUS NPC LINE:"),
                                  "Companion prompts must carry PREVIOUS NPC LINE so 'Yes.' brings inviting Tala along")

                            // Prebuilt Turn-0 opening rebuild skip & unnamed-player dictation guard.
                            check(StoryEngine.shouldSkipPrebuiltOpeningRebuild(playerSaid: "", room: orbit27.room, location: orbit27.location),
                                  "Prebuilt Turn-0 opening with built room must skip redundant legacy rebuild")
                            check(!StoryEngine.shouldSkipPrebuiltOpeningRebuild(playerSaid: "Status report.", room: orbit27.room, location: orbit27.location),
                                  "Normal player turn must NOT skip rebuild")
                            let sysUnnamed = Fovea.system(orbit27, nameless: false, playerNamed: false, age: 0)
                            check(sysUnnamed.contains("adopting a stray/misheard word") && sysUnnamed.contains("forward, aft, port, and starboard"),
                                  "Fovea.system must guard unnamed players against dictation mishears and enforce shipboard directions")
                            let sysNamed = Fovea.system(orbit27, nameless: false, playerNamed: true, age: 0)
                            check(!sysNamed.contains("adopting a stray/misheard word"),
                                  "Fovea.system must omit unnamed-player guard once player name is set")

                            // Custom blueprint extras parsing.
                            let extrasJSON = "{\"countdown_minutes\":25,\"countdown_label\":\"hull seal fails\",\"spatial_frame\":\"shipboard\"}"
                            let parsedExtras = CaseBoard.parseBlueprintExtras(extrasJSON, at: 1200)
                            check(parsedExtras.countdown?.dueAt == 1225 && parsedExtras.countdown?.label == "hull seal fails" && parsedExtras.frame == .shipboard,
                                  "CaseBoard.parseBlueprintExtras must parse countdown and shipboard spatial_frame")
                        }
                        if var dli27 = PrebuiltWorlds.adventure(for: CuratedExperiences.warlencourt, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                            check(dli27.spatialFrame == .compass && dli27.ledger.hasActiveCountdown,
                                  "Warlencourt must keep SpatialFrame.compass and start with its active barrage countdown")
                            // v28: Blocking guard trigger at Snag Trench Fire-Bay parapet!
                            let blocked = dli27.ledger.evaluateTriggers(
                                when: .approachesExit,
                                target: "no-man's-land",
                                room: "Snag Trench Fire-Bay",
                                presentPeople: ["Corporal Alfie Briggs"],
                                carrying: []
                            )
                            check(blocked.blockedExit && !blocked.directives.isEmpty && blocked.directives[0].contains("BLOCKED EXIT"),
                                  "Alfie standing guard rule must deterministically block climbing into no-man's-land before barrage_shifted")
                            dli27.ledger.setFlag("barrage_shifted")
                            let unblocked = dli27.ledger.evaluateTriggers(
                                when: .approachesExit,
                                target: "no-man's-land",
                                room: "Snag Trench Fire-Bay",
                                presentPeople: ["Corporal Alfie Briggs"],
                                carrying: []
                            )
                            check(!unblocked.blockedExit,
                                  "Once barrage_shifted flag is set, Alfie's guard rule must allow passing")
                        }

                        // v28: Tolerant AI JSON skeleton importer (handles ```json fences, omitted UUIDs & defaults, and guard item gating).
                        let aiSkeleton = """
                        ```json
                        {
                          "format": 4,
                          "title": "The Midnight Express",
                          "author": "Test Author",
                          "describe": "Vienna 1928. A stolen telegram on Platform 4.",
                          "dossier": {
                            "characters": [
                              {"name": "Conductor Miller", "role": "Conductor", "room": "Vestibule"}
                            ]
                          },
                          "blueprint": {
                            "clock": {"startDate": "October 14, 1928", "startMinute": "23:35", "spatialFrame": "compass"},
                            "events": [{"title": "Train departs", "offsetMinutes": 25, "whatHappens": "The express pulls out.", "isPrimaryDeadline": true}],
                            "triggers": [
                              {
                                "title": "Miller blocks Baggage Car",
                                "when": "approaches_exit",
                                "target": "Baggage Car",
                                "actor": "Conductor Miller",
                                "lacksItem": "brass luggage pass",
                                "blocksExit": true,
                                "directive": "Miller blocks the vestibule doorway.",
                                "oneShot": false
                              }
                            ]
                          }
                        }
                        ```
                        """
                        switch WorldBlueprint.decodeExperienceJSON(aiSkeleton) {
                        case .success(let imported):
                            check(imported.title == "The Midnight Express"
                                  && imported.blueprint?.clock?.startMinute == 23 * 60 + 35
                                  && imported.blueprint?.triggers.count == 1,
                                  "decodeExperienceJSON must decode fenced LLM skeleton with string clock and omitted optional fields")
                            var testLedger = WorldLedger()
                            if let bp = imported.blueprint {
                                testLedger.load(blueprint: bp, baseClock: bp.clock?.startMinute)
                            }
                            let withoutPass = testLedger.evaluateTriggers(when: .approachesExit, target: "Baggage Car", room: "Vestibule", presentPeople: ["Conductor Miller"], carrying: [])
                            let withPass = testLedger.evaluateTriggers(when: .approachesExit, target: "Baggage Car", room: "Vestibule", presentPeople: ["Conductor Miller"], carrying: ["brass luggage pass"])
                            check(withoutPass.blockedExit && !withPass.blockedExit,
                                  "Guard trigger with lacksItem must block without 'brass luggage pass' and let player pass with it")
                        case .failure(let err):
                            check(false, "decodeExperienceJSON failed on valid fenced AI skeleton: \(err.localizedDescription)")
                        }

                        // v29: Opening Story Studio on an older saved adventure without blueprint hydrates built-in buckets.
                        if var legacyOrbit = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
                            legacyOrbit.setup.blueprint = nil
                            legacyOrbit.setup.dossier = nil
                            let target = StudioTarget.fromAdventure(legacyOrbit)
                            check(target.experience.blueprint != nil && !(target.experience.blueprint?.events.isEmpty ?? true)
                                  && !(target.experience.dossier?.characters.isEmpty ?? true)
                                  && (target.experience.blueprint?.rooms.count ?? 0) == 3,
                                  "StudioTarget.fromAdventure must hydrate curated blueprint, dossier, and all 3 rooms")
                        }

                        // v30: Portable RoomSpec compilation, instant ~3s blueprint adventure launch, and shipboard wall aliases.
                        let orbitSpecs = PrebuiltWorlds.roomSpecs(for: CuratedExperiences.quietOrbit)
                        check(orbitSpecs.count == 3 && orbitSpecs[0].isStartingRoom && orbitSpecs[0].name == "The Bridge",
                              "PrebuiltWorlds.roomSpecs(for: quietOrbit) must extract all 3 ship decks starting on The Bridge")
                        check(RoomSpec.parseWall("forward") == .north && RoomSpec.parseWall("port") == .west
                              && RoomSpec.parseWall("starboard") == .east && RoomSpec.parseWall("aft") == .south,
                              "RoomSpec.parseWall must map shipboard forward/aft/starboard/port walls cleanly")

                        let claudeRoomsJSON = """
                        ```json
                        {
                          "format": 4,
                          "title": "Station Nine",
                          "describe": "Aboard orbital relay Station Nine, a solar flare hits in 20 minutes.",
                          "dossier": {
                            "characters": [
                              {"name": "Chief Mara Vance", "role": "Station Chief", "room": "Command Deck", "wears": "navy flightsuit", "wants": "seal the airlock"},
                              {"name": "Tech Owen Lin", "role": "Comms Tech", "room": "Relay Core", "wears": "amber coveralls", "wants": "align the dish"}
                            ]
                          },
                          "blueprint": {
                            "clock": {"startDate": "2289 · Watch 3", "startMinute": "21:00", "spatialFrame": "shipboard"},
                            "rooms": [
                              {
                                "name": "Command Deck",
                                "type": "bridge",
                                "width": 8,
                                "depth": 6,
                                "isStartingRoom": true,
                                "description": "Compact orbital command deck bathed in teal console glow.",
                                "doors": [{"wall": "forward", "leadsTo": "Relay Core"}],
                                "objects": [
                                  {"name": "command console", "icon": "counter", "zone": "by the forward wall"},
                                  {"name": "captain chair", "icon": "chair", "zone": "the centre"},
                                  {"name": "status datapad", "icon": "small", "zone": "on the command console"}
                                ],
                                "playerZone": "on the captain chair",
                                "playerFacing": "Chief Mara Vance",
                                "people": [
                                  {"name": "Chief Mara Vance", "zone": "at the command console", "facing": "you", "holding": ["brass keycard"]}
                                ]
                              },
                              {
                                "name": "Relay Core",
                                "type": "engineering",
                                "width": 7,
                                "depth": 5,
                                "description": "Humming relay racks behind blast doors.",
                                "doors": [{"wall": "aft", "leadsTo": "Command Deck"}],
                                "objects": [
                                  {"name": "relay bench", "icon": "desk", "zone": "by the starboard wall"}
                                ],
                                "people": [
                                  {"name": "Tech Owen Lin", "zone": "at the relay bench", "facing": "the door"}
                                ]
                              }
                            ],
                            "events": [{"title": "Solar flare hits", "offsetMinutes": 20, "whatHappens": "Radiation spikes across the hull.", "isPrimaryDeadline": true}]
                          }
                        }
                        ```
                        """
                        switch WorldBlueprint.decodeExperienceJSON(claudeRoomsJSON) {
                        case .success(let station):
                            check(PrebuiltWorlds.hasPrebuilt(station), "Imported JSON with blueprint.rooms must enable instant PrebuiltWorlds fast start")
                            if let adv = PrebuiltWorlds.adventure(for: station, player: PlayerDetails(name: "", age: 0, gender: "", interest: "")) {
                                check(adv.rooms.count == 2 && adv.room?.built == true && adv.location == "Command Deck" && adv.spatialFrame == .shipboard,
                                      "adventureFromBlueprint must compile both built rooms with shipboard frame on Command Deck")
                                check(adv.room?.player != nil && adv.room?.named("Chief Mara Vance")?.holding == ["brass keycard"],
                                      "Compiled starting room must place player and Chief Mara Vance holding brass keycard")
                                check(adv.whereabouts.first(where: { $0.name == "Tech Owen Lin" })?.here == false
                                      && adv.whereabouts.first(where: { $0.name == "Tech Owen Lin" })?.leftAt == "Relay Core",
                                      "Offstage NPC in second compiled room must be tracked accurately in Relay Core")
                                check(StoryEngine.shouldSkipPrebuiltOpeningRebuild(playerSaid: "", room: adv.room, location: adv.location),
                                      "Blueprint-compiled starting room must skip slow Turn-0 opening rebuild for instant ~3s dive-in")
                            } else {
                                check(false, "PrebuiltWorlds.adventure(for:) returned nil for imported experience with blueprint.rooms")
                            }
                        case .failure(let err):
                            check(false, "Failed decoding Claude JSON with blueprint.rooms: \(err.localizedDescription)")
                        }

                        // v31: No metagaming future ScheduledEvents, explicit Opening room anchor, standing vs seated clarity,
                        // tolerant prop-holder resolution, and RoomSpec fallback + explicit 2D Room Editor coordinates.
                        let halcyonSpec = RoomSpec(
                            name: "Sickbay",
                            type: "medical",
                            width: 8,
                            depth: 6,
                            doors: [RoomSpec.DoorSpec(wall: .west, leadsTo: "Main Bridge", at: 2)],
                            windows: [RoomSpec.WindowSpec(wall: .east, view: "Utopia Planitia gantry", at: 1)],
                            objects: [
                                RoomSpec.ObjectSpec(name: "primary biobed", icon: "bed", zone: "the centre"),
                                RoomSpec.ObjectSpec(name: "doctor's desk", icon: "desk", zone: "by the north wall", x: 4, y: 0),
                                RoomSpec.ObjectSpec(name: "captain's chair", icon: "chair", zone: "the centre", x: 3, y: 3)
                            ],
                            isStartingRoom: true,
                            playerZone: "beside the captain's chair",
                            playerX: 2,
                            playerY: 3,
                            people: [
                                RoomSpec.PersonPlacement(name: "Commander T'Seva", zone: "the centre", x: 5, y: 3)
                            ]
                        )
                        let compiledSickbay = halcyonSpec.compile(playerName: "You", includePlayer: true)
                        check(compiledSickbay.objects.contains(where: { $0.name == "primary biobed" }),
                              "RoomSpec.compile must fall back cleanly and NEVER drop 'primary biobed' when zone conflicts with wall rule")
                        check(compiledSickbay.doors.first?.at == 2 && compiledSickbay.windows.first?.at == 1,
                              "RoomSpec.compile must honor explicit door/window wall slot `at` from 2D Room Editor")
                        check(compiledSickbay.objects.first(where: { $0.name == "doctor's desk" })?.x == 4
                              && compiledSickbay.objects.first(where: { $0.name == "doctor's desk" })?.y == 0
                              && compiledSickbay.player?.x == 2 && compiledSickbay.player?.y == 3
                              && compiledSickbay.named("Commander T'Seva")?.x == 5 && compiledSickbay.named("Commander T'Seva")?.y == 3,
                              "RoomSpec.compile must honor explicit x/y coordinates set in the 2D Room Editor")
                        if let meStand = compiledSickbay.player {
                            check(Fovea.youAt(compiledSickbay, meStand).contains("standing beside"),
                                  "Fovea.youAt must say 'standing beside' when player is next to a chair with me.on == nil")
                        }
                        var seatedSpec = halcyonSpec
                        seatedSpec.playerX = 3; seatedSpec.playerY = 3
                        let compiledSeated = seatedSpec.compile(playerName: "You", includePlayer: true)
                        if let meSit = compiledSeated.player {
                            check(meSit.on != nil && Fovea.youAt(compiledSeated, meSit).contains("sitting on"),
                                  "Moving player onto a chair cell in 2D Room Editor must seat them and report 'sitting on'")
                        }

                        check(StoryEngine.resolvePropHolder("Commander T'Seva (resting on armrest)", holders: ["Commander T'Seva"]) == "Commander T'Seva"
                              && StoryEngine.resolvePropHolder("T'Seva", holders: ["Commander T'Seva"]) == "Commander T'Seva"
                              && StoryEngine.isRoomDropTarget("the room")
                              && !StoryEngine.isRoomDropTarget("Commander T'Seva (resting on armrest)"),
                              "resolvePropHolder must treat parenthetical self-notes as the same holder so held props are never wiped")

                        if var orbit31 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "", interest: "")) {
                            orbit31.ledger.events.append(ScheduledEvent(
                                id: "surprise_hail",
                                title: "Admiral Oduya hails the bridge",
                                offsetMinutes: 10,
                                triggerAt: (orbit31.clock ?? 1320) + 10,
                                whatHappens: "An unexpected hail arrives.",
                                isPrimaryDeadline: false
                            ))
                            let ground31 = GridCheck.grounding(in: orbit31, focused: orbit31.whereabouts.filter { $0.here != false }, detailed: false, showReach: false).joined(separator: "\n")
                            check(!ground31.contains("Admiral Oduya") && !ground31.contains("Upcoming scheduled beats"),
                                  "GridCheck.grounding must NOT leak unfired future ScheduledEvents to characters")
                            // Custom pending-only situation must emit 0 tokens and never leak other room names into Opening.
                            var customLedger = WorldLedger()
                            let customBoard = CaseBoard(
                                objective: "Depart spacedock",
                                clues: [
                                    CaseClue(id: "c1", title: "Clamp release", detail: "Sticky relay", hint: "Ask Grell", sourceKind: .person, sourceName: "Grell", room: "Main Engineering", gateKind: .open),
                                    CaseClue(id: "c2", title: "Crew clearance", detail: "Signed", hint: "Ask Nori", sourceKind: .person, sourceName: "Nori", room: "Sickbay", gateKind: .open)
                                ],
                                readyThreshold: 2,
                                finalePrompt: "Clear the clamps and depart."
                            )
                            customLedger.sync(with: customBoard)
                            check(customLedger.situationGroundingLine() == nil,
                                  "All-Pending custom situation pills must stay silent on Turn 0")
                            orbit31.ledger = customLedger
                            let openPrompt31 = Fovea.lead(orbit31, input: "Open the story.", arrived: true, events: [], kept: [], instruction: true)
                            check(openPrompt31.contains("OPENING LOCATION") && openPrompt31.contains("The Bridge") && !openPrompt31.contains("Main Engineering: Pending"),
                                  "Opening prompt must anchor OPENING LOCATION explicitly and never leak Pending other-room pills")
                        }

                        // v32: Sequential prerequisite-gated events, dynamic Stage-2 countdown unlock, explicit w/d furniture footprints,
                        // and upgraded AI authoringPrompt rules (realistic population, no object cap, individual pieces).
                        let seqBP = WorldBlueprint(
                            clock: WorldClockConfig(startDate: "2371 · Day 1", startMinute: 540, spatialFrame: .shipboard),
                            events: [
                                ScheduledEvent(id: "e1", title: "Oduya hails bridge", offsetMinutes: 10, whatHappens: "Admiral Oduya hails.", setsFlag: "oduya_hailed"),
                                ScheduledEvent(id: "e2", title: "Oduya demands engineering patch", offsetMinutes: 5, whatHappens: "Oduya asks for Grell.", requiresFlag: "oduya_hailed", setsFlag: "patch_demanded"),
                                ScheduledEvent(id: "e3", title: "Comms relay overload", offsetMinutes: 0, whatHappens: "Relay sparks immediately.", requiresFlag: "patch_demanded"),
                                ScheduledEvent(id: "e4", title: "Emergency clamp seal", offsetMinutes: 12, whatHappens: "Clamps lock down.", requiresFlag: "reactor_breach", isPrimaryDeadline: true)
                            ]
                        )
                        var seqLedger = WorldLedger()
                        seqLedger.load(blueprint: seqBP, baseClock: 540)
                        check(seqLedger.countdown == nil
                              && seqLedger.events[0].triggerAt == 550
                              && seqLedger.events[1].triggerAt == nil
                              && seqLedger.events[2].triggerAt == nil
                              && seqLedger.events[3].triggerAt == nil,
                              "Prerequisite-gated events and gated primary deadlines must start dormant (triggerAt == nil) until requiresFlag is set")
                        // At 549 nothing fires; at 550 Event 1 fires, sets `oduya_hailed`, and arms Event 2 for 555!
                        check(seqLedger.advanceEvents(at: 549).isEmpty, "Nothing must fire before 550")
                        let at550 = seqLedger.advanceEvents(at: 550)
                        check(at550.map(\.id) == ["e1"] && seqLedger.hasFlag("oduya_hailed") && seqLedger.events[1].triggerAt == 555 && seqLedger.events[2].triggerAt == nil,
                              "Event 1 must set oduya_hailed and arm Event 2 for clock+5 while keeping Event 3 dormant")
                        // At 555 Event 2 fires, sets `patch_demanded`, and immediate 0-min Event 3 chains right away!
                        let at555 = seqLedger.advanceEvents(at: 555)
                        check(at555.map(\.id) == ["e2", "e3"],
                              "Event 2 must chain into immediate 0-minute Event 3 in the same tick")
                        // Setting `reactor_breach` dynamically unlocks Stage-2 primary countdown at clock+12!
                        seqLedger.setFlag("reactor_breach")
                        _ = seqLedger.advanceEvents(at: 556)
                        check(seqLedger.countdown?.dueAt == 568 && seqLedger.countdown?.label == "Emergency clamp seal",
                              "Unlocking a prerequisite-gated primary deadline must dynamically activate the countdown banner")

                        let sizedRoom = RoomSpec(
                            name: "Bridge",
                            width: 10,
                            depth: 8,
                            objects: [
                                RoomSpec.ObjectSpec(name: "starboard console", icon: "counter", zone: "by the east wall", x: 9, y: 2, w: 1, d: 3)
                            ]
                        ).compile()
                        check(sizedRoom.objects.first?.w == 1 && sizedRoom.objects.first?.d == 3 && sizedRoom.objects.first?.x == 9 && sizedRoom.objects.first?.y == 2,
                              "RoomSpec.compile must honor explicit ObjectSpec w/d dimensions for rotated/custom furniture")

                        let prompt32 = WorldBlueprint.authoringPrompt(pitch: "Starship commissioning day")
                        check(prompt32.contains("NEVER leave a normally busy opening room eerily empty")
                              && prompt32.contains("NO object limit")
                              && prompt32.contains("NEVER bundle plural objects")
                              && prompt32.contains("requiresFlag")
                              && prompt32.contains("setsFlag")
                              && prompt32.contains("\"pronouns\""),
                              "WorldBlueprint.authoringPrompt must instruct realistic opening populations, unlimited individual objects, sequential events, and character pronouns")

                        // v33: Solo-room object/item collaborative poles, Live situation anti-spoiler, solo lean rebuild,
                        // blueprint pronoun inference + VoiceCast distinct male voices + named-only post-quote override,
                        // accidental-comms guard, word-boundary Fovea.clip, non-cast fixture enters_room triggers, and compact talk bystanders.
                        var ardentBoard = CaseBoard(
                            objective: "Take command of the Ardent before departure window closes",
                            clues: [
                                CaseClue(id: "pole_1", title: "Bridge: Computer", hook: "Computer refuses command.", detail: "Authority still under Brandt.", hint: "Check ops", sourceKind: .person, sourceName: "Lt. Cmdr. Saresh", room: "Bridge", gateKind: .collaborate, trigger: "Ask Saresh about the computer", pull: "Head to the Ready Room.", nextPoles: ["pole_2"]),
                                CaseClue(id: "pole_2", title: "Ready Room: Brandt's Farewell", hook: "A silver farewell data chip sits on Brandt's desk.", detail: "Brandt's chip reveals a ceremonial interlock in Main Engineering.", hint: "Play the chip", sourceKind: .object, sourceName: "farewell data chip", room: "Captain's Ready Room", gateKind: .collaborate, trigger: "Insert or play the farewell data chip", pull: "Go to Main Engineering to meet Dubois.", nextPoles: ["pole_3"]),
                                CaseClue(id: "pole_3", title: "Main Engineering: The Ceremonial Interlock", hook: "Dubois tests you.", detail: "Dubois releases the interlock.", hint: "Meet Dubois", sourceKind: .person, sourceName: "Lt. Cmdr. Marguerite Dubois", room: "Main Engineering", gateKind: .collaborate, trigger: "Win Dubois over", pull: "Return to Bridge.", nextPoles: [])
                            ],
                            readyThreshold: 3,
                            finalePrompt: "Order the Ardent underway."
                        )
                        _ = ardentBoard.discover(id: "pole_1")
                        // 1. Object-anchored collaborative pole hooks and resolves in an empty solo room.
                        let activeObjPole = ardentBoard.activeLocalPole(room: "Captain's Ready Room", talkingTo: "", presentPeople: [])
                        check(activeObjPole?.id == "pole_2", "Object-anchored collaborative pole must activate in an empty room")
                        let hookedObj = ardentBoard.hookLocal(room: "Captain's Ready Room", talkingTo: "", presentPeople: [])
                        check(hookedObj.count == 1 && hookedObj[0].id == "pole_2", "Object-anchored pole must hook on solo arrival")
                        let objCollabQ = CaseBoard.collaborationPrompt(clue: hookedObj[0], partner: "", input: "I insert the farewell data chip.", alreadyHooked: true)
                        check(objCollabQ.contains("farewell data chip") && !objCollabQ.contains("PLAYER SAYS TO :"),
                              "Object pole collaborationPrompt must frame around the object, never a blank partner")
                        let unlockedObj = ardentBoard.discover(id: "pole_2")
                        check(unlockedObj != nil, "Object pole must resolve cleanly via discover")
                        if let sampleAdv33 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "", interest: "")) {
                            let objBrief = ardentBoard.briefingLines(in: sampleAdv33, partner: "", room: "Captain's Ready Room", newlyUnlocked: unlockedObj.map { [$0] } ?? []).joined(separator: "\n")
                            check(objBrief.contains("farewell data chip") && !objBrief.contains("Have the character state"),
                                  "Object pole DISCOVERY UNLOCKED briefing must reveal through the object rather than inventing a speaker")
                        }

                        // 2. Live situation must NEVER leak Pending future poles once Pole 1 settles.
                        var antiSpoilerLedger = WorldLedger()
                        var ardentBoard2 = CaseBoard(
                            objective: "Take command",
                            clues: [
                                CaseClue(id: "p1", title: "Bridge: Computer", detail: "Locked.", hint: "", sourceKind: .person, sourceName: "Saresh", room: "Bridge", gateKind: .collaborate),
                                CaseClue(id: "p2", title: "Main Engineering: The Ceremonial Interlock", detail: "Dubois.", hint: "", sourceKind: .person, sourceName: "Dubois", room: "Main Engineering", gateKind: .collaborate)
                            ],
                            readyThreshold: 2,
                            finalePrompt: "Depart."
                        )
                        _ = ardentBoard2.discover(id: "p1")
                        antiSpoilerLedger.sync(with: ardentBoard2)
                        let liveLine33 = antiSpoilerLedger.situationGroundingLine() ?? ""
                        check(liveLine33.contains("Bridge: Computer") && !liveLine33.contains("Ceremonial Interlock") && !liveLine33.contains("Pending"),
                              "Live situation must show only settled/active items and never leak Pending future poles: \(liveLine33)")

                        // 3. Solo-room lean rebuild enabled for already-built rooms even when focus is empty.
                        var soloReadyRoom = Room(name: "Captain's Ready Room", type: "office", width: 6, depth: 5)
                        soloReadyRoom.built = true
                        check(StoryEngine.shouldUseQuietRebuild(lean: true, pendingNewSceneRedraw: false, hadSpecialWorldEvent: false, playerSaid: "I play the data chip.", focus: "", room: soloReadyRoom, location: "Captain's Ready Room"),
                              "Solo-room turns in a built room must use fast 1-call lean rebuild instead of legacy 10-question rebuild")

                        // 4. Blueprint pronoun inference + distinct male Kokoro voices + named-only post-quote override.
                        check(PrebuiltWorlds.inferPronouns(explicit: "", ownTexts: ["An orderly transfer, which he regards as both logical."]) == "he/him",
                              "inferPronouns must infer he/him from self-referential fields")
                        check(PrebuiltWorlds.inferPronouns(explicit: "she/her", ownTexts: []) == "she/her",
                              "inferPronouns must honor explicit pronouns")
                        var inesE = LoreEntry(name: "Commander Ines Halvorsen", kind: .person, desc: "Tall Norwegian officer", role: "First Officer")
                        inesE.habit = "Straightens her uniform jacket"
                        let sareshE = LoreEntry(name: "Lt. Cmdr. Saresh", kind: .person, desc: "Lean Vulcan", role: "Operations Officer", wants: "An orderly transfer, which he regards as logical")
                        var tebE = LoreEntry(name: "Lt. Teb Vorran", kind: .person, desc: "Stocky Bolian", role: "Flight Controller")
                        tebE.habit = "Drums his fingers on the console"
                        let pipE = LoreEntry(name: "Ensign Pip Okonkwo", kind: .person, desc: "Young ensign gripping the rail, his knuckles white", role: "Tactical Officer")
                        let ardentCast33 = [inesE, sareshE, tebE, pipE]
                        let ardentVC = VoiceCast.build(cast: ardentCast33, facts: ["Commander Ines Halvorsen uses she/her."], narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "Commander Ines Halvorsen")
                        let sareshV = ardentVC.characters.first { $0.name == "Lt. Cmdr. Saresh" }
                        let tebV = ardentVC.characters.first { $0.name == "Lt. Teb Vorran" }
                        let pipV = ardentVC.characters.first { $0.name == "Ensign Pip Okonkwo" }
                        let inesV = ardentVC.characters.first { $0.name == "Commander Ines Halvorsen" }
                        check(sareshV?.gender == .male && tebV?.gender == .male && pipV?.gender == .male && inesV?.gender == .female,
                              "VoiceCast must infer male gender for Saresh/Teb/Pip even when facts only list Ines")
                        check([sareshV, tebV, pipV].allSatisfy { ($0?.kokoroVoice.hasPrefix("am_") == true || $0?.kokoroVoice.hasPrefix("bm_") == true) },
                              "Male crew must receive male Kokoro voices, never female voices")
                        check(Set([sareshV?.kokoroVoice, tebV?.kokoroVoice, pipV?.kokoroVoice, inesV?.kokoroVoice].compactMap { $0 }).count == 4,
                              "All 4 Bridge crew members must receive distinct non-colliding Kokoro voices")
                        let pronounSlipText = "Saresh shifts. \"Unable to comply,\" she says flatly. \"Please contact the commanding officer.\""
                        let segs33 = ardentVC.segmentAttributed(pronounSlipText, quoteSpeakers: ["Lt. Cmdr. Saresh", "Lt. Cmdr. Saresh"]).filter(\.isDialogue)
                        check(segs33.count == 2 && segs33.allSatisfy { $0.speaker?.name == "Lt. Cmdr. Saresh" },
                              "Pronoun-only post-quote tag ('she says') must NOT override explicit LLM attribution to Saresh")

                        // 5. Accidental outgoing comms guard: unmentioned away NPC must not become commsTo.
                        if var orbit33 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "", interest: "")) {
                            for idx in orbit33.whereabouts.indices { orbit33.whereabouts[idx].here = false; orbit33.whereabouts[idx].leftAt = "The Bridge" }
                            orbit33.location = "Captain's Ready Room"
                            let accidental = TurnRouter.parseWho("{\"to\":\"Commander Tala Reyes\",\"about\":\"none\"}", in: orbit33, input: "I say: \"I seal it with the pen.\"")
                            check(accidental.commsTo.isEmpty, "Unmentioned away NPC must NOT trigger accidental outgoing comms when player mentions neither comms nor that person")
                            let intentional = TurnRouter.parseWho("{\"to\":\"Commander Tala Reyes\",\"about\":\"none\"}", in: orbit33, input: "I hail Tala on comms: status?")
                            check(intentional.commsTo == "Commander Tala Reyes", "Explicit comms hail to an away officer must still route to commsTo")
                        }

                        // 6. Word-boundary Fovea.clip never chops 'Starbase 74' into 'arms of S…'.
                        let clippedWindow = Fovea.clip("A sweep of stars and the glittering arms of Starbase 74", 45)
                        check(!clippedWindow.hasSuffix(" S…") && clippedWindow.hasSuffix("…"),
                              "Fovea.clip must break cleanly on word boundaries, never mid-word: \(clippedWindow)")

                        // 7. Non-cast fixture enters_room trigger fires even in an empty room.
                        var trigLedger33 = WorldLedger()
                        trigLedger33.triggers = [
                            WorldTrigger(id: "t_rep", title: "Ready Room replicator", when: .entersRoom, target: "Captain's Ready Room", actor: "Ready Room replicator", directive: "The replicator chimes with cocoa.")
                        ]
                        let trigRes33 = trigLedger33.evaluateTriggers(when: .entersRoom, target: "Captain's Ready Room", room: "Captain's Ready Room", presentPeople: [], carrying: [], knownCast: ["Commander Ines Halvorsen", "Lt. Cmdr. Saresh"])
                        check(trigRes33.firedTitles == ["Ready Room replicator"],
                              "Non-cast fixture enters_room trigger must fire even when entering an empty room")

                        // 8. Talk-turn GridCheck.grounding keeps compact bystander outfits while omitting verbose looks blurbs.
                        if let orbitTalk33 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "", interest: "")) {
                            let talaOnly = orbitTalk33.whereabouts.filter { $0.name.contains("Tala") }
                            let talkG = GridCheck.grounding(in: orbitTalk33, focused: talaOnly, detailed: false, showReach: false).joined(separator: "\n")
                            let detailG = GridCheck.grounding(in: orbitTalk33, focused: talaOnly, detailed: true, showReach: false).joined(separator: "\n")
                            check(talkG.contains("; wearing ") && !talkG.contains("Broad-shouldered, weathered tan")
                                  && detailG.contains("; wearing ") && detailG.contains("Broad-shouldered, weathered tan"),
                                  "GridCheck.grounding must keep compact bystander outfits while omitting verbose looks on talk turns")
                        }

                        // v34: Stay-first unbiased movePrompt with clear walk_inside enum, polite finale orders,
                        // strict verifyDeliveryPrompt against withheld phrases, and parseMove backward compatibility.
                        check(TurnRouter.parseMove(#"{"why":"Sitting down.","move":"walk_inside"}"#) == .inRoom
                              && TurnRouter.parseMove(#"{"why":"Legacy.","move":"in_room"}"#) == .inRoom
                              && TurnRouter.parseMove(#"{"why":"Chatting.","move":"stay"}"#) == .stay
                              && TurnRouter.parseMove(#"{"why":"Heading out.","move":"leave_room"}"#) == .leaveRoom,
                              "TurnRouter.parseMove must support stay, walk_inside, legacy in_room, and leave_room")
                        if let orbit34 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: PlayerDetails(name: "", age: 0, gender: "", interest: "")) {
                            let mp34 = TurnRouter.movePrompt(in: orbit34, input: "I say: \"Can you take us out?\"", parts: (did: "", said: "Can you take us out?"))
                            let stayIdx = mp34.range(of: "- \"stay\" (DEFAULT)")?.lowerBound
                            let leaveIdx = mp34.range(of: "- \"leave_room\":")?.lowerBound
                            check(stayIdx != nil && leaveIdx != nil && stayIdx! < leaveIdx!
                                  && mp34.contains("Can you take us out?")
                                  && mp34.contains("\"walk_inside\""),
                                  "TurnRouter.movePrompt must list stay (DEFAULT) before leave_room, use walk_inside, and treat ship helm orders as stay")
                            let fp34 = CaseBoard.finaleCommandPrompt(objective: "Order the Ardent underway", input: "I say: \"Can you take us out?\"", lastReply: "", ready: true)
                            check(fp34.contains("Can you take us out?"),
                                  "CaseBoard.finaleCommandPrompt must recognize polite captain/leader departure questions as final execution orders")
                            let clue34 = CaseClue(id: "c34", title: "Interlock", hook: "", detail: "She gives you Brandt's phrase: 'I relieve you.'", sourceKind: .person, sourceName: "Dubois", room: "Main Engineering", gateKind: .collaborate)
                            let vd34 = CaseBoard.verifyDeliveryPrompt(clue: clue34, reply: "You need the words.")
                            check(vd34.contains("Check STRICTLY what is written in STORY REPLY THAT JUST PLAYED")
                                  && vd34.contains("WITHOUT actually speaking the phrase itself"),
                                  "CaseBoard.verifyDeliveryPrompt must verify strictly against actual reply text and reject withheld/teased phrases")
                        }
                        let prompt34 = WorldBlueprint.authoringPrompt(pitch: "Starship commissioning day")
                        check(prompt34.contains("1–2 minutes") && prompt34.contains("40–55 minute") && prompt34.contains("room-agnostic"),
                              "WorldBlueprint.authoringPrompt must explain 1-2 min/turn clock pacing, comfortable 40-55m deadlines, and room-agnostic timed events")

                        // v35: First-class player & character pronouns (authoring, saving, applyAuthorEdits, Fovea),
                        // non-cast Narrator voice sentinel (ship's computer), solo arrival object-pole framing,
                        // and explicit in-room seating actions alongside speech.
                        var setup35 = Experience()
                        setup35.playerPronouns = "they/them"
                        let pSettings35 = PlayerDetails(name: "", age: 0, gender: "", interest: "", pronouns: "she/her")
                        let pBlank35 = PlayerDetails(name: "", age: 0, gender: "", interest: "")
                        let pGenderOnly35 = PlayerDetails(name: "", age: 0, gender: "man", interest: "")
                        check(PrebuiltWorlds.resolvePlayerPronouns(player: pSettings35, setup: setup35) == "she/her"
                              && PrebuiltWorlds.resolvePlayerPronouns(player: pBlank35, setup: setup35) == "they/them"
                              && PrebuiltWorlds.resolvePlayerPronouns(player: pGenderOnly35, setup: Experience()) == "he/him",
                              "PrebuiltWorlds.resolvePlayerPronouns must prioritize Settings pronouns > story default > gender fallback")
                        check(prompt34.contains("\"playerPronouns\"") && prompt34.contains("REQUIRED pronouns on EVERY character"),
                              "WorldBlueprint.authoringPrompt must require explicit pronouns on every character and include playerPronouns")
                        if var orbit35 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pSettings35) {
                            check(orbit35.playerPronouns == "she/her"
                                  && orbit35.facts.contains("You use she/her."),
                                  "PrebuiltWorlds.finish must store resolved playerPronouns on Adventure and in facts")
                            let sys35 = Fovea.system(orbit35, nameless: false, playerNamed: false, age: 0, talk: true)
                            check(sys35.contains("The player uses she/her pronouns")
                                  && sys35.contains("never call \"you\" by another character's name"),
                                  "Fovea.system must inject player pronouns and guard against calling the player by an NPC's name")
                            var editedSetup35 = orbit35.setup
                            editedSetup35.dossier = WorldDossier(characters: [
                                WorldDossier.CharacterSheet(name: "Helmsman Oren Pike", pronouns: "they/them")
                            ])
                            PrebuiltWorlds.applyAuthorEdits(&orbit35, from: editedSetup35)
                            check(Cards.pronoun("Helmsman Oren Pike", in: orbit35) == "they/them",
                                  "PrebuiltWorlds.applyAuthorEdits must update character pronouns in facts/coreFacts")
                            let sitPrompt35 = TurnRouter.movePrompt(
                                in: orbit35,
                                input: "I go to sit in my chair. Then I say: \"Ready when you are.\"",
                                parts: (did: "I go to sit in my chair.", said: "Ready when you are.")
                            )
                            check(sitPrompt35.contains("I go to sit in my chair") && sitPrompt35.contains("EVEN when you also speak in SAID"),
                                  "TurnRouter.movePrompt must explicitly guide walk_inside when ACTION sits/walks inside the room alongside SAID")
                        }
                        let cast35 = VoiceCast.build(
                            cast: [
                                LoreEntry(name: "Lt. Cmdr. Marguerite Dubois", kind: .person, role: "Chief Engineer"),
                                LoreEntry(name: "Crewman Gath", kind: .person, role: "Engineering Specialist")
                            ],
                            facts: ["Lt. Cmdr. Marguerite Dubois uses she/her.", "Crewman Gath uses he/him."],
                            narratorKokoro: "am_michael",
                            narratorAppleID: nil,
                            defaultSpeaker: "Lt. Cmdr. Marguerite Dubois"
                        )
                        let segs35 = cast35.segmentAttributed(
                            "Dubois nods. \"Say the words.\" The computer chimes. \"Welcome aboard, Captain.\"",
                            quoteSpeakers: ["Lt. Cmdr. Marguerite Dubois", VoiceCast.narratorSpeakerSentinel]
                        )
                        let spoken35 = segs35.filter(\.isDialogue)
                        check(spoken35.count == 2
                              && spoken35[0].speaker?.name == "Lt. Cmdr. Marguerite Dubois"
                              && spoken35[1].speaker == nil,
                              "VoiceCast.segmentAttributed must route Narrator sentinel quotes (e.g. ship's computer) to speaker == nil instead of reusing lastResolved")
                        let objPole35 = CaseClue(
                            id: "p_chip35",
                            title: "Ready Room: Brandt's Farewell",
                            hook: "A blue isolinear chip rests on the desk.",
                            detail: "Brandt's voice plays from the chip.",
                            sourceKind: .object,
                            sourceName: "isolinear chip",
                            room: "Captain's Ready Room",
                            gateKind: .collaborate
                        )
                        let arriveObjPrompt35 = CaseBoard.collaborationPrompt(
                            clue: objPole35,
                            partner: "",
                            input: "I head to the ready room. Then I say: \"Acknowledged, I'll proceed to the ready room.\"",
                            alreadyHooked: false,
                            arrivedNow: true,
                            parts: (did: "I head to the ready room.", said: "Acknowledged, I'll proceed to the ready room.")
                        )
                        check(arriveObjPrompt35.contains("PLAYER JUST WALKED INTO THIS ROOM")
                              && arriveObjPrompt35.contains("I'll proceed to the ready room"),
                              "CaseBoard.collaborationPrompt must frame arrivedNow for solo object poles so departure remarks do not auto-unlock unseen objects")

                        // v36: Era-aware omnipresent Computer / AI character (audible in every room, own VoiceCast voice,
                        // never placed physically on a floorplan, addressable via TurnRouter in any room).
                        let prompt36 = WorldBlueprint.authoringPrompt(pitch: "Starship bridge 2370")
                        check(prompt36.contains("\"omnipresent\": true") && prompt36.contains("Every room"),
                              "WorldBlueprint.authoringPrompt must instruct authors to add an era-appropriate omnipresent computer character")
                        var omniExp36 = Experience()
                        omniExp36.title = "Ardent Test"
                        omniExp36.dossier = WorldDossier(characters: [
                            WorldDossier.CharacterSheet(name: "Commander Ines Halvorsen", role: "First Officer", pronouns: "she/her", room: "Bridge"),
                            WorldDossier.CharacterSheet(name: "Ship's Computer", role: "Computer", pronouns: "she/her", room: "Every room", omnipresent: true, voice: "Crisp synthetic alto")
                        ])
                        omniExp36.blueprint = WorldBlueprint(
                            rooms: [
                                RoomSpec(name: "Bridge", type: "bridge", width: 8, depth: 8, isStartingRoom: true),
                                RoomSpec(name: "Ready Room", type: "office", width: 6, depth: 6, isStartingRoom: false)
                            ]
                        )
                        if let omniAdv36 = PrebuiltWorlds.adventure(for: omniExp36, player: pBlank35) {
                            check(omniAdv36.omnipresentCast.count == 1
                                  && omniAdv36.omnipresentCast[0].name == "Ship's Computer"
                                  && !omniAdv36.rooms.contains(where: { $0.named("Ship's Computer") != nil })
                                  && !omniAdv36.whereabouts.contains(where: { $0.name == "Ship's Computer" }),
                                  "Omnipresent computer character must be in omnipresentCast without a physical body on any room grid or whereabouts")
                            let whoPrompt36 = TurnRouter.whoPrompt(in: omniAdv36, input: "I say: \"Computer, status report.\"", parts: (did: "", said: "Computer, status report."))
                            check(whoPrompt36.contains("ALWAYS AVAILABLE BY VOICE") && whoPrompt36.contains("Ship's Computer"),
                                  "TurnRouter.whoPrompt must list omnipresent voice systems in every room")
                            let resolvedComp36 = TurnRouter.resolvePerson("Computer", in: omniAdv36, includeElsewhere: false)
                            check(resolvedComp36 == "Ship's Computer",
                                  "TurnRouter.resolvePerson must resolve omnipresent Computer in every room")
                            let compCast36 = VoiceCast.build(
                                cast: omniAdv36.cast,
                                facts: omniAdv36.facts,
                                narratorKokoro: "am_michael",
                                narratorAppleID: nil,
                                defaultSpeaker: "Commander Ines Halvorsen"
                            )
                            let inesVoice36 = compCast36.character(named: "Commander Ines Halvorsen")?.kokoroVoice
                            let compVoice36 = compCast36.character(named: "Ship's Computer")?.kokoroVoice
                            check(compVoice36 != nil && compVoice36 != "am_michael" && compVoice36 != inesVoice36,
                                  "Omnipresent Ship's Computer must receive its own distinct VoiceCast voice separate from narrator and crew")
                            let scene36 = Fovea.sceneContext(omniAdv36, arrived: false, roomAsked: false, talk: true, events: [], kept: [], talkTo: "Ship's Computer")
                            check(scene36.contains("VOICE SYSTEM IN THIS ROOM") && scene36.contains("Ship's Computer"),
                                  "Fovea.sceneContext must surface the omnipresent voice system card when addressed")
                        }

                        // v37: De-biased movePrompt (explicit ACTION room moves + spoken group-relocation orders),
                        // scoped verbatim-phrase delivery verifier (no false-negative redeliveries on non-phrase clues
                        // or next-room handoffs), and Nadia non-third-person pull wording.
                        if let orbit37 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                            let mpAction37 = TurnRouter.movePrompt(
                                in: orbit37,
                                input: "I head back to the bridge. Then I say: \"Good work, everyone.\"",
                                parts: (did: "I head back to the bridge.", said: "Good work, everyone.")
                            )
                            check(mpAction37.contains("ALWAYS pick \"leave_room\"—EVEN when you also speak in SAID")
                                  && !mpAction37.contains("default to \"stay\"!"),
                                  "TurnRouter.movePrompt with explicit ACTION must prioritize ACTION leave_room even alongside SAID")
                            let mpGalley37 = TurnRouter.movePrompt(
                                in: orbit37,
                                input: "I say: \"All right, everyone, to the galley, let's go have drinks! That's an order.\"",
                                parts: (did: "", said: "All right, everyone, to the galley, let's go have drinks! That's an order.")
                            )
                            check(mpGalley37.contains("All right, everyone, to the galley, let's go!")
                                  && !mpGalley37.contains("default to \"stay\"!"),
                                  "TurnRouter.movePrompt voice mode must include inclusive group-relocation examples without stay-default priming")

                            if let board37 = orbit37.caseBoard,
                               let engClue37 = board37.clue(id: "tractor_flare"),
                               let bioClue37 = board37.clue(id: "pilot_motive") {
                                check(!CaseBoard.requiresVerbatimPhrase(engClue37.detail)
                                      && !CaseBoard.requiresVerbatimPhrase(bioClue37.detail)
                                      && CaseBoard.requiresVerbatimPhrase("She gives you Brandt's phrase: 'I relieve you.'"),
                                      "CaseBoard.requiresVerbatimPhrase must distinguish real passphrase clues from normal discoveries with possessives")
                                let vdEng37 = CaseBoard.verifyDeliveryPrompt(clue: engClue37, reply: "Reserve power routed. Gentle cushion inside the ion flare like an aurora. Still need Sato's lock.")
                                check(!vdEng37.contains("WITHOUT actually speaking the phrase itself")
                                      && vdEng37.contains("NOT an incomplete discovery"),
                                      "verifyDeliveryPrompt for non-phrase clues must omit phrase warnings and accept next-room handoffs")
                                check(!engClue37.pull.hasPrefix("Nadia "),
                                      "tractor_flare.pull must not open in third person with Nadia's own name")
                            }
                        }

                        // v38: Paragraph-level quote repair & paragraph-scoped VoiceCast attribution so
                        // unclosed LLM quotes never swallow next-paragraph narration or invert subsequent dialogue.
                        do {
                            let ardentCast38 = [
                                LoreEntry(name: "Commander Ines Halvorsen", kind: .person, role: "First Officer"),
                                LoreEntry(name: "Lt. Cmdr. Saresh", kind: .person, role: "Operations Officer"),
                            ]
                            let ardentVC38 = VoiceCast.build(
                                cast: ardentCast38,
                                facts: ["Commander Ines Halvorsen uses she/her.", "Lt. Cmdr. Saresh uses he/him."],
                                narratorKokoro: "am_michael",
                                narratorAppleID: nil,
                                defaultSpeaker: "Commander Ines Halvorsen"
                            )
                            let unclosedTurn38 = """
                            "Status report, sir," Ines confirms, her voice clear and crisp. "Stardate 47412.6. We are currently orbiting Starbase 74, awaiting departure in twenty-five minutes. \n
                            Saresh moves fluidly to take the lead, his steps silent on the deck plating.

                            "Aye, sir. The bridge is fully manned and systems are nominal. \n
                            He tilts his head slightly, looking at you with ageless eyes.

                            "Commander Halvorsen admits Brandt left something on the Ready Room desk."
                            """
                            let repaired38 = VoiceCast.repairQuotes(unclosedTurn38)
                            check(repaired38.contains("twenty-five minutes.\"") && repaired38.contains("systems are nominal.\""),
                                  "VoiceCast.repairQuotes must close unclosed paragraph quotes cleanly before trailing spaces: \(repaired38)")
                            let ctx38 = VoiceCast.extractQuotesWithContext(unclosedTurn38)
                            check(ctx38.count == 4
                                  && ctx38[0].after.contains("Ines confirms")
                                  && ctx38[1].before.contains("Ines confirms")
                                  && ctx38[1].after.isEmpty
                                  && ctx38[2].quote.hasPrefix("Aye, sir.")
                                  && ctx38[2].before.contains("Saresh moves fluidly")
                                  && ctx38[2].after.isEmpty
                                  && ctx38[3].quote.contains("Ready Room desk"),
                                  "extractQuotesWithContext must isolate all 4 quotes and keep next-paragraph narration out of [after:]: \(ctx38)")
                            let segs38 = ardentVC38.segmentAttributed(
                                unclosedTurn38,
                                quoteSpeakers: ["Commander Ines Halvorsen", "Commander Ines Halvorsen", "Lt. Cmdr. Saresh", "Lt. Cmdr. Saresh"]
                            )
                            let dial38 = segs38.filter(\.isDialogue)
                            let narr38 = segs38.filter { !$0.isDialogue }
                            check(dial38.map { $0.speaker?.name ?? "" } == ["Commander Ines Halvorsen", "Commander Ines Halvorsen", "Lt. Cmdr. Saresh", "Lt. Cmdr. Saresh"]
                                  && narr38.contains(where: { $0.text.contains("Saresh moves fluidly") }),
                                  "segmentAttributed must voice all 4 quotes with the right speakers and keep Saresh's action beat as narration")

                            // Dropped opening quotes, doubled quotes, inch marks, multi-paragraph speech, and streaming newline resets.
                            check(VoiceCast.repairQuotes("Good morning, Captain,\" Ines says.") == "\"Good morning, Captain,\" Ines says.",
                                  "repairQuotes must insert missing opening quote at line start")
                            check(VoiceCast.repairQuotes("Ines smiles. Good morning, Captain,\" she says.") == "Ines smiles. \"Good morning, Captain,\" she says.",
                                  "repairQuotes must insert missing opening quote after preceding narration sentence")
                            check(VoiceCast.repairQuotes("\"\"Status report, sir,\" Ines says.") == "\"Status report, sir,\" Ines says.",
                                  "repairQuotes must collapse accidental doubled opening quotes")
                            let inchSample38 = "A 6\" brass dial ticks on the console. \"Ready,\" Ines says."
                            check(VoiceCast.repairQuotes(inchSample38) == inchSample38
                                  && VoiceCast.extractQuotes(inchSample38) == ["Ready,"],
                                  "Inch marks outside dialogue must never toggle quote state")
                            let multiPara38 = "\"First paragraph of a long speech.\n\n\"Second paragraph of the speech.\""
                            check(VoiceCast.extractQuotes(multiPara38).count == 2,
                                  "Multi-paragraph speech with omitted first closing quote must extract both paragraphs cleanly")
                            var sInQ38 = false
                            var sSp38: String? = "Commander Ines Halvorsen"
                            let sSegs38 = ardentVC38.segment("\"Unclosed line.\nSaresh steps forward.", inQuote: &sInQ38, currentSpeaker: &sSp38)
                            check(!sInQ38 && sSegs38.count == 2 && sSegs38[0].isDialogue && !sSegs38[1].isDialogue,
                                  "Streaming VoiceCast.segment must reset dangling inQuote across newline boundaries")
                        }

                        // v39: Block premature Finale during undelivered local pole redelivery, skip bogus
                        // plausibility checks on known room props/rooms, infer gender from beard/baritone/woman
                        // cues when pronoun words are omitted, and enforce WorldBlueprint authoring guardrails.
                        if var orbit39 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                            if var b39 = orbit39.caseBoard {
                                for c in b39.clues { _ = b39.discover(id: c.id) }
                                check(!CaseBoard.shouldCheckCommit(board: b39, arrivedNow: false, spokeOnArrival: false, newlyUnlockedCount: 0, pendingRedeliveryCount: 1, input: "I say: \"I would be honoured if we begin Chief!\""),
                                      "shouldCheckCommit must not hijack a turn that is redelivering an undelivered local pole into a premature Finale")
                                check(CaseBoard.shouldCheckCommit(board: b39, arrivedNow: false, spokeOnArrival: false, newlyUnlockedCount: 0, pendingRedeliveryCount: 0, input: "I say: \"Engage!\""),
                                      "shouldCheckCommit must still run once no local pole redelivery is pending")
                            }
                            if var firstRoom = orbit39.rooms.first {
                                firstRoom.things.append(Thing(kind: .object, name: "farewell data chip", icon: "small", x: 1, y: 1))
                                orbit39.rooms[0] = firstRoom
                            }
                            check(!TurnRouter.needsPlausibilityCheck(input: "I pick up the data chip and play it.", in: orbit39),
                                  "needsPlausibilityCheck must skip interacting with a known room prop ('data chip')")
                            check(!TurnRouter.needsPlausibilityCheck(input: "I say: \"Very well thank you. I will head to engineering.\"", in: orbit39),
                                  "needsPlausibilityCheck must skip polite room transitions to known rooms")
                            check(TurnRouter.needsPlausibilityCheck(input: "I say: \"Head to the alien cruiser and fetch the ambassador.\"", in: orbit39),
                                  "needsPlausibilityCheck must still trigger on ungrounded alien cruiser / ambassador")

                            check(PrebuiltWorlds.inferPronouns(ownTexts: ["Stout Tellarite with a broad snout, bristly beard and small sharp eyes"]) == "he/him",
                                  "inferPronouns must infer he/him from unambiguous physical/vocal cues like beard")
                            check(PrebuiltWorlds.inferPronouns(ownTexts: ["A tall woman in her mid-forties with close-cropped silver-blonde hair"]) == "she/her",
                                  "inferPronouns must infer she/her from unambiguous physical/vocal cues like woman")
                            check(PrebuiltWorlds.inferPronouns(explicit: "they/them", ownTexts: ["Stout Tellarite with a bristly beard"]) == "they/them",
                                  "Explicit they/them must always win over physical cues")

                            let ap39 = WorldBlueprint.authoringPrompt(pitch: "Starship first contact", existing: nil)
                            check(ap39.contains("NPC's exact name")
                                  && ap39.contains("NEVER create an unwinnable")
                                  && ap39.contains("FULL count of required poles")
                                  && ap39.contains("REQUIRED, NEVER OMIT"),
                                  "WorldBlueprint.authoringPrompt must teach exact on_first_meet target, no blocksExit soft-locks, full readyThreshold, and required blueprint.rooms")
                        }

                        // v40: Multi-word & hyphenated military ranks in Cards.first, British Kokoro accent
                        // casting across UK regional cues & world context, and contextual collaborationPrompt.
                        do {
                            check(Cards.first("Second Lieutenant Harold Ainsley") == "Harold"
                                  && Cards.first("Lance-Corporal George 'Geordie' Swan") == "George"
                                  && Cards.first("Company Sergeant Major Arthur Proud") == "Arthur"
                                  && Cards.first("Crewman Gath") == "Gath"
                                  && Cards.first("Counselor Amaya Reyes") == "Amaya",
                                  "Cards.first must strip multi-word and hyphenated ranks cleanly")

                            var ainsley40 = LoreEntry(name: "Second Lieutenant Harold Ainsley", kind: .person, role: "Platoon Commander")
                            ainsley40.voice = "Light, clipped public-school tenor"
                            var matty40 = LoreEntry(name: "Private Matty Charlton", kind: .person, role: "Rifleman")
                            matty40.voice = "Deep, slow High Spen pitmatic"
                            var bell40 = LoreEntry(name: "Corporal Walter Bell", kind: .person, role: "Ration Party Leader")
                            bell40.voice = "Fast, flat Gateshead voice"
                            let dliFacts40 = [
                                "Second Lieutenant Harold Ainsley uses he/him.",
                                "Private Matty Charlton uses he/him.",
                                "Corporal Walter Bell uses he/him.",
                                "The 1/9th DLI was a Territorial battalion recruited around Gateshead and Blaydon."
                            ]
                            let dliCast40 = VoiceCast.build(
                                cast: [ainsley40, matty40, bell40],
                                facts: dliFacts40,
                                narratorKokoro: "am_michael",
                                narratorAppleID: nil,
                                defaultSpeaker: "Second Lieutenant Harold Ainsley",
                                worldHint: "The Somme, France, 1916, 1/9th Battalion, Durham Light Infantry"
                            )
                            check(dliCast40.characters.count == 3 && dliCast40.characters.allSatisfy { $0.kokoroVoice.hasPrefix("bm_") },
                                  "All 1/9th DLI soldiers (public-school, High Spen pitmatic, Gateshead) must receive British Kokoro voices: \(dliCast40.characters.map { "\($0.name)=\($0.kokoroVoice)" })")

                            let bellClue40 = CaseClue(
                                id: "pole_3",
                                title: "Communication Trench: Late Rations",
                                hook: "Bell's ration party has arrived a man short.",
                                detail: "One carrier was wounded at the junction.",
                                hint: "Bell is anxious to get the indent signed.",
                                sourceKind: .person,
                                sourceName: "Corporal Walter Bell",
                                room: "Communication Trench",
                                gateKind: .collaborate,
                                trigger: "Check the supplies and sign the ration indent.",
                                pull: "Head to Company HQ Dugout."
                            )
                            let cp40 = CaseBoard.collaborationPrompt(
                                clue: bellClue40,
                                partner: "Corporal Walter Bell",
                                input: "I sigh the paper.",
                                alreadyHooked: true,
                                arrivedNow: false,
                                lastReply: "\"Now I need you to sign these and get the men back before full daylight.\""
                            )
                            check(cp40.contains("JUST BEFORE THIS")
                                  && cp40.contains("sign these")
                                  && cp40.contains("voice dictation")
                                  && cp40.contains("\"Sir?\""),
                                  "collaborationPrompt must include the preceding NPC line, voice-dictation typo awareness, and bare-greeting guard")
                        }

                        // v41: Realistic GGUF mmap & Kokoro memory estimates in DeviceFit (so Gemma 4 E4B GGUF
                        // fits beside Kokoro on 12 GB iPhones) and step-by-step default + de-biased routePrompt.
                        do {
                            let e4bGGUF41 = ModelEntry(
                                id: "unsloth/gemma-4-E4B-it-GGUF",
                                name: "Gemma 4 E4B GGUF",
                                blurb: "Test GGUF",
                                kind: .language,
                                approxGB: 4.06,
                                paramsB: 4.5,
                                ggufFile: "gemma-4-E4B-it-Q3_K_M.gguf"
                            )
                            let e4bMLX41 = ModelEntry(
                                id: "mlx-community/gemma-4-e4b-it-4bit",
                                name: "Gemma 4 E4B MLX",
                                blurb: "Test MLX",
                                kind: .language,
                                approxGB: 4.06,
                                paramsB: 4.5
                            )
                            let kokoro41 = ModelCatalog.voice[0]
                            let ggufNeed41 = DeviceFit.need(for: e4bGGUF41, facts: nil)
                            let mlxNeed41 = DeviceFit.need(for: e4bMLX41, facts: nil)
                            let kokoroNeed41 = DeviceFit.need(for: kokoro41, facts: nil)
                            check(ggufNeed41 < mlxNeed41 && (ggufNeed41 + kokoroNeed41) < 5.65,
                                  "GGUF mmap overhead + Kokoro must stay under 5.65 GB for 4.06 GB E4B GGUF (got gguf=\(ggufNeed41), kokoro=\(kokoroNeed41))")
                        }

                        // v42: Native Gemma 4 <|turn>/<turn|> chat template & <|channel>thought filter,
                        // voice-mode solo spoken departures ("I shall head to the ready room"),
                        // non-codeword single quotes in requiresVerbatimPhrase, and s180 why headroom.
                        do {
                            let g4Prompt = LlamaEngine.formatGemma4(
                                system: "Be vivid.",
                                turns: [
                                    ChatTurn(role: .user, text: "Hello."),
                                    ChatTurn(role: .assistant, text: "Welcome aboard."),
                                    ChatTurn(role: .user, text: "What now?"),
                                ],
                                emptyThoughtBlock: false
                            )
                            let g4Expected = "<|turn>system\nBe vivid.<turn|>\n<|turn>user\nHello.<turn|>\n<|turn>model\nWelcome aboard.<turn|>\n<|turn>user\nWhat now?<turn|>\n<|turn>model\n"
                            check(g4Prompt == g4Expected && !g4Prompt.contains("<|im_start|>"),
                                  "LlamaEngine.formatGemma4 must emit official <|turn>/<turn|> markers (never ChatML): \(g4Prompt)")
                            let g4Large = LlamaEngine.formatGemma4(system: nil, turns: [ChatTurn(role: .user, text: "Hi")], emptyThoughtBlock: true)
                            check(g4Large == "<|turn>user\nHi<turn|>\n<|turn>model\n<|channel>thought\n<channel|>",
                                  "LlamaEngine.formatGemma4 must support empty thought channel block when requested")

                            var tf42 = ThinkFilter()
                            let chunks42 = ["<|chan", "nel>thought\nLet me plan...", "<chan", "nel|>Captain on the bridge."]
                            let streamed42 = chunks42.map { tf42.feed($0) }.joined() + tf42.flush()
                            check(streamed42 == "Captain on the bridge.",
                                  "ThinkFilter must strip Gemma 4 <|channel>thought...<channel|> blocks across split chunks, got: \(streamed42)")
                            var tfQwen42 = ThinkFilter()
                            let qwenOut42 = tfQwen42.feed("<think>plan</think>Hello.") + tfQwen42.flush()
                            check(qwenOut42 == "Hello.",
                                  "ThinkFilter must continue stripping <think>...</think> blocks cleanly")

                            if let orbit42 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                                let mpSolo42 = TurnRouter.movePrompt(
                                    in: orbit42,
                                    input: "I say: \"Very well, thank you. I shall head to the ready room\"",
                                    parts: (did: "", said: "Very well, thank you. I shall head to the ready room")
                                )
                                check(mpSolo42.contains("PLAYER SPOKE (voice mode):")
                                      && !mpSolo42.contains("ACTION: (none)")
                                      && mpSolo42.contains("I shall head to the ready room")
                                      && mpSolo42.contains("solo OR group"),
                                      "TurnRouter.movePrompt in voice mode must frame PLAYER SPOKE clearly and include solo spoken departures")
                                check(!TurnRouter.needsPlausibilityCheck(input: "I say: \"Very well, thank you. I shall head to the bridge\"", in: orbit42),
                                      "TurnRouter.needsPlausibilityCheck must skip polite 'shall head to' moves to known rooms")
                            }

                            check(!CaseBoard.requiresVerbatimPhrase("Saresh reports that command authority is still registered to Captain Aurelio Brandt, and that an unusual subroutine is holding the transfer. Halvorsen admits Brandt left 'something for his successor' in the Ready Room, along with your formal orders."),
                                  "CaseBoard.requiresVerbatimPhrase must NOT treat casual narrative single-quotes ('something for his successor') as a required codeword")
                            check(CaseBoard.requiresVerbatimPhrase("Dubois tells you to say 'I relieve you.' aloud on the bridge."),
                                  "CaseBoard.requiresVerbatimPhrase must still match quoted words explicitly introduced to be spoken aloud")

                            check(JSONGrammar.deliveryCheck.contains("s180")
                                  && JSONGrammar.moveCheck.contains("s180")
                                  && JSONGrammar.plausibility.contains("plausible")
                                  && JSONGrammar.plausibility.contains("contradicts"),
                                  "JSONGrammar must allow s180 for think-first why fields and define plausibility grammar")
                        }

                        // v43: JSONGrammar.safe must preserve `_`, `/`, `&`, `:` enum & room tokens so GGUF
                        // models are never locked to `"stay"` or stripped of `leave_room`, `walk_inside`,
                        // `cast_event`, `put_down`, `he/him`, `player_info`, `self_intro`, or empty `recipient`.
                        do {
                            check(JSONGrammar.moveCheck.contains("leave_room")
                                  && JSONGrammar.moveCheck.contains("walk_inside")
                                  && JSONGrammar.moveCheck.contains("stay"),
                                  "JSONGrammar.moveCheck MUST include leave_room and walk_inside alongside stay: \(JSONGrammar.moveCheck)")
                            let tr43 = JSONGrammar.turnRouter(people: ["Commander Ines Halvorsen"], allPeople: ["Commander Ines Halvorsen"])
                            check(tr43.contains("leave_room") && tr43.contains("in_room")
                                  && tr43.contains("cast_event") && tr43.contains("time_weather"),
                                  "JSONGrammar.turnRouter MUST include underscore move & extra tags")
                            check(JSONGrammar.flagsCheck.contains("cast_event") && JSONGrammar.flagsCheck.contains("time_weather"),
                                  "JSONGrammar.flagsCheck MUST include cast_event and time_weather")
                            check(JSONGrammar.inquiryCategories.contains("player_info") && JSONGrammar.inquiryCategories.contains("past_dialogue"),
                                  "JSONGrammar.inquiryCategories MUST include player_info and past_dialogue")
                            check(JSONGrammar.redrawPeople().contains("he/him") && JSONGrammar.redrawPeople().contains("she/her") && JSONGrammar.redrawPeople().contains("they/them"),
                                  "JSONGrammar.redrawPeople MUST include slash pronouns he/him, she/her, they/them")
                            let ia43 = JSONGrammar.itemAction(people: ["Commander Ines Halvorsen"])
                            check(ia43.contains("put_down") && ia43.contains("hand_over") && ia43.contains("ask_back")
                                  && ia43.contains("need_check") && ia43.contains("\"\\\"\\\"\""),
                                  "JSONGrammar.itemAction MUST include underscore actions and empty-string recipient")
                            check(JSONGrammar.nameEvent.contains("self_intro"),
                                  "JSONGrammar.nameEvent MUST include self_intro")
                            if let orbit43 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                                check(!TurnRouter.needsPlausibilityCheck(input: "I nod my head, and shrug my shoulders. Then I head to the bridge.", in: orbit43),
                                      "needsPlausibilityCheck must skip body-gesture + known-room actions in 0 ms")
                            }
                        }

                        // v44: Gemma 4 E4B (GGUF) is the built-in default recommended storyteller, ordered above Qwen3.5 4B.
                        do {
                            let rec44 = ModelCatalog.entry(ModelCatalog.recommendedLanguageID)
                            let gemmaIdx44 = ModelCatalog.storytellerPreference.firstIndex(of: "unsloth/gemma-4-E4B-it-GGUF")
                            let qwenIdx44 = ModelCatalog.storytellerPreference.firstIndex(of: "mlx-community/Qwen3.5-4B-MLX-4bit")
                            check(rec44?.id == "unsloth/gemma-4-E4B-it-GGUF"
                                  && rec44?.isGGUF == true
                                  && rec44?.ggufFile == "gemma-4-E4B-it-Q3_K_M.gguf"
                                  && gemmaIdx44 == 0
                                  && qwenIdx44 != nil && gemmaIdx44! < qwenIdx44!,
                                  "ModelCatalog must recommend unsloth/gemma-4-E4B-it-GGUF (Q3_K_M) first above Qwen3.5 4B")
                        }

                        // v45: Gemma 4 overnight polish — PresenceFilter player-quote stripping (b3 t2 / b5 t2 / b23 t7),
                        // sceneTransitionPrompt action/speech split (b1 t8 / b6 t4 / b7 t7 / b8 t6),
                        // role-labeled companion verify (b9 t8 / b11 t8), and explicit out-of-order redirect (b2 t1).
                        do {
                            // 1. PresenceFilter catches '"..." you ask.' (lowercase tag after ?) and multi-sentence '"... . ...," you say.'
                            var pf45a = PresenceFilter(absent: [], earlier: [], player: "I head down to engineering. Then I say: \"How can we steady the glider without lighting up the sky?\"")
                            var streamed45a = ""
                            let sample45a = "The engine room hums.\n\n\"How can we steady the glider without lighting up the sky?\" you ask. Nadia looks up from the console. \"We mask the pull.\""
                            for ch in sample45a { streamed45a += pf45a.feed(String(ch)) }
                            streamed45a += pf45a.finish(restore: false)
                            check(!Continuity.speaksForPlayer(streamed45a)
                                  && !streamed45a.contains("you ask")
                                  && streamed45a.contains("Nadia looks up")
                                  && streamed45a.contains("We mask the pull."),
                                  "PresenceFilter must strip '\"...\" you ask.' without dropping NPC dialogue: \(streamed45a)")

                            var pf45b = PresenceFilter(absent: [], earlier: [], player: "I say: \"Mission complete, team. Well done.\"")
                            let sample45b = "\"Mission complete, team. Well done,\" you say. Tala exhales slowly. \"Good work, Captain.\""
                            var streamed45b = pf45b.feed(sample45b)
                            streamed45b += pf45b.finish(restore: false)
                            check(!Continuity.speaksForPlayer(streamed45b)
                                  && !streamed45b.contains("Mission complete")
                                  && streamed45b.contains("Tala exhales slowly")
                                  && streamed45b.contains("Good work, Captain."),
                                  "PresenceFilter must strip multi-sentence player quotes '\"... . ...,\" you say.': \(streamed45b)")

                            // 2. sceneTransitionPrompt separates PLAYER PHYSICAL ACTION from PLAYER SPOKEN WORDS and puts return/new first.
                            if let orbit45 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                                let stp = StoryEngine.sceneTransitionPrompt(
                                    in: orbit45,
                                    input: "I head down to the galley and order a scotch on the rocks. Then I say: \"Drinks are on me, Commander.\"",
                                    parts: (did: "I head down to the galley and order a scotch on the rocks.", said: "Drinks are on me, Commander."),
                                    peopleHereLine: "Commander Tala Reyes (First Officer)",
                                    visitedLine: "Engineering Deck; Sensor Bay",
                                    recentGM: "Tala shakes her head. \"Stay put on the bridge.\""
                                )
                                check(stp.contains("PLAYER PHYSICAL ACTION")
                                      && stp.contains("PLAYER SPOKEN WORDS")
                                      && stp.contains(#""move":"return, new, or stay""#)
                                      && stp.contains("NEVER let an NPC's earlier hesitation or refusal override"),
                                      "sceneTransitionPrompt must separate action/speech, prioritize return/new, and block prior NPC reluctance vetoes")
                                if let b45 = orbit45.caseBoard {
                                    let redir = b45.briefingLines(in: orbit45, partner: "Dr. Emil Sato", room: "Sensor Bay", newlyUnlocked: []).joined(separator: "\n")
                                    check(redir.contains("NEXT STEP FIRST:") && redir.contains("name both the place and person clearly"),
                                          "CaseBoard out-of-order redirect must instruct the NPC to name both room and person aloud: \(redir)")
                                }
                            }

                            // 3. companionPrompt & verifyCompanionsPrompt recognize '<role> and I walk into...' and show role labels in Pass 2.
                            if let paris45 = PrebuiltWorlds.adventure(for: CuratedExperiences.leftBankBookshop, player: pBlank35) {
                                let theoCards = paris45.cast.filter { $0.name.contains("Théo") }
                                let cp45 = StoryEngine.companionPrompt(
                                    currentLocation: "Rue de Seine",
                                    destination: "Corner Café",
                                    input: "The young poet and I walk into the corner café down the street.",
                                    presentCards: theoCards,
                                    engagedNames: ["Théo Lambert"]
                                )
                                let vp45 = StoryEngine.verifyCompanionsPrompt(
                                    currentLocation: "Rue de Seine",
                                    destination: "Corner Café",
                                    input: "The young poet and I walk into the corner café down the street.",
                                    proposedCompanions: ["Théo Lambert"],
                                    presentCards: theoCards
                                )
                                check(cp45.contains("NARRATED CO-TRAVEL") && cp45.contains("no spoken invitation is needed")
                                      && vp45.contains("Théo Lambert (") && vp45.contains("narrate traveling with"),
                                      "Companion prompts must recognize narrated '<role> and I' co-travel and include role labels in Pass 2")
                            }
                        }

                        // v46: Ardent live playthrough fixes — cross-room chair sit promotion, known-room
                        // plausibility guard, MUST-HAPPEN active rules, calmer 3m clock step, proportional
                        // event scaling, and StoryCreatorPreferences pre-generation wizard prompting.
                        do {
                            if var orbit46 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                                // Move player into Sensor Bay so "The Bridge" is another known room.
                                orbit46.location = "Sensor Bay"
                                check(TurnRouter.namedOtherRoom(in: "I set down in the captains char on the bridge.", adventure: orbit46) != nil,
                                      "namedOtherRoom must detect 'on the bridge' when player is in Sensor Bay")
                                check(TurnRouter.namedOtherRoom(in: "I sit down in the chair here.", adventure: orbit46) == nil,
                                      "namedOtherRoom must stay nil for in-room seating")
                                check(!TurnRouter.needsPlausibilityCheck(input: "I say: \"Second star to the right and straight on till morning! Thanks commander. I'll head to the bridge.\"", in: orbit46),
                                      "needsPlausibilityCheck must skip heading to a known room with playful idioms")
                                check(TurnRouter.needsPlausibilityCheck(input: "I say: \"Commander, go to the alien ship and retrieve the ambassador.\"", in: orbit46),
                                      "needsPlausibilityCheck must still catch impossible external destinations")
                                let pp46 = TurnRouter.plausibilityPrompt(in: orbit46, input: "I head to the bridge.")
                                check(pp46.contains("NEVER mark procedural/protocol order rules") && pp46.contains("literary quotes"),
                                      "plausibilityPrompt must forbid vetoing protocol rules or idioms")
                                let mp46 = TurnRouter.movePrompt(in: orbit46, input: "I sit down in the captain's chair on the bridge.", parts: (did: "I sit down in the captain's chair on the bridge.", said: ""))
                                check(mp46.contains("NEVER pick \"walk_inside\" if the player names a chair, desk, or station located in a DIFFERENT room"),
                                      "movePrompt must steer cross-room chair/station moves to leave_room")
                                let fp46 = CaseBoard.finaleCommandPrompt(objective: "Take command and depart", input: "The transit was not too jarring at all, councillor.", lastReply: "I trust the transit was not too jarring.", ready: true)
                                check(fp46.contains("The transit was not too jarring") && fp46.contains("I'll head to the bridge"),
                                      "finaleCommandPrompt must reject polite small talk and announcing travel to another room")
                            }

                            // Active rule MUST HAPPEN framing & calmer 3-minute 'a few minutes' step.
                            var ledger46 = WorldLedger(
                                triggers: [WorldTrigger(title: "Ready Room replicator", when: .entersRoom, target: "Captain's Ready Room", actor: "Replicator", directive: "Dispenses cocoa with seventeen marshmallows.")]
                            )
                            let res46 = ledger46.evaluateTriggers(when: .entersRoom, target: "Captain's Ready Room", room: "Captain's Ready Room", presentPeople: [], carrying: [], knownCast: ["Commander Ines Halvorsen"])
                            check(res46.directives.first?.contains("MUST HAPPEN IN THIS REPLY") == true,
                                  "Fired non-blocking active rules must carry MUST HAPPEN IN THIS REPLY framing")
                            check(StoryEngine.timeSteps.first(where: { $0.0 == "a few minutes" })?.1 == 3,
                                  "StoryEngine.timeSteps must map 'a few minutes' to 3 min so tight clocks don't burn 5 min per chat")

                            // Proportional event timing scaling for Story Studio duration controls.
                            var bp46 = WorldBlueprint(events: [
                                ScheduledEvent(id: "e1", title: "Replicators glitch", offsetMinutes: 5, whatHappens: "Soup"),
                                ScheduledEvent(id: "e2", title: "Window closes", offsetMinutes: 25, whatHappens: "Window shuts", isPrimaryDeadline: true)
                            ])
                            bp46.scaleEventTimings(toTargetMinutes: 50)
                            check(bp46.events[0].offsetMinutes == 10 && bp46.events[1].offsetMinutes == 50,
                                  "WorldBlueprint.scaleEventTimings must scale timed events and deadline proportionally (got \(bp46.events.map(\.offsetMinutes)))")

                            // Pre-generation StoryCreatorPreferences wizard prompt integration.
                            let prefs46 = StoryCreatorPreferences(
                                companionMode: .companion,
                                companionNote: "My loyal first officer",
                                feeling: "Reverent, warm, wry, hopeful",
                                playMinutes: 45
                            )
                            let wizPrompt46 = WorldBlueprint.authoringPrompt(pitch: "Starship commissioning day", existing: nil, preferences: prefs46)
                            check(wizPrompt46.contains("AUTHOR'S SESSION PREFERENCES")
                                  && wizPrompt46.contains("Play with a steady companion (REQUIRED)")
                                  && wizPrompt46.contains("My loyal first officer")
                                  && wizPrompt46.contains("Reverent, warm, wry, hopeful")
                                  && wizPrompt46.contains("\"minutes\": 45"),
                                  "authoringPrompt with StoryCreatorPreferences must bake in companion, feeling, and calibrated play minutes")
                        }

                        // v47: Permanent shared-moment memory, over-eager departure guards, richer openings,
                        // eye-contact continuity ("With <Name>"), and VoiceCast participial object stripping.
                        do {
                            // 1. Filler filter, moment formatting, Codable persistence, takeMemory, and on-demand Inquiry recall.
                            check(StoryEngine.isVagueBetweenFiller("You felt a shift in tone")
                                  && StoryEngine.isVagueBetweenFiller("You experienced a quiet intensity")
                                  && !StoryEngine.isVagueBetweenFiller("You held her hand and told her you loved her"),
                                  "isVagueBetweenFiller must reject generic atmosphere filler while keeping real shared moments")
                            let fmt47 = StoryEngine.formatSharedMoment("You held her hand and told her you loved her; she gently hesitated", location: "Ten Forward")
                            check(fmt47 == "In Ten Forward: You held her hand and told her you loved her; she gently hesitated",
                                  "formatSharedMoment must prepend room location when absent")
                            if var orbit47 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                                let partnerName = orbit47.cast.first?.name ?? "Commander Tala Reyes"
                                orbit47.sharedMoments[partnerName.lowercased()] = [fmt47]
                                if let encoded = try? JSONEncoder().encode(orbit47),
                                   let decoded = try? JSONDecoder().decode(Adventure.self, from: encoded) {
                                    check(decoded.sharedMoments[partnerName.lowercased()] == [fmt47],
                                          "Adventure.sharedMoments must survive Codable encode/decode")
                                    var copy47 = orbit47
                                    copy47.sharedMoments = [:]
                                    copy47.takeMemory(from: decoded)
                                    check(copy47.sharedMoments[partnerName.lowercased()] == [fmt47],
                                          "Adventure.takeMemory must preserve sharedMoments across background rebuilds")
                                } else {
                                    check(false, "Adventure with sharedMoments must encode and decode cleanly")
                                }
                                check(Inquiry.shouldRun(input: "Think back to what I told you in Ten Forward.", parts: nil),
                                      "Inquiry.shouldRun must catch non-question recall cues like 'what I told you'")
                                let inq47 = Inquiry.assemble(
                                    in: orbit47,
                                    partner: partnerName,
                                    categories: [.pastDialogue],
                                    targets: Inquiry.Targets(people: [], objects: [], recallQuery: ""),
                                    recalledMemories: [],
                                    input: "Remember what I said to you?"
                                )
                                let joined47 = inq47.sections.joined(separator: "\n")
                                check(joined47.contains("In Ten Forward: You held her hand"),
                                      "Inquiry.assemble(.pastDialogue) must surface permanent sharedMoments even on vague queries without keyword hits")

                                // 2. Over-eager room departure guards and eye-contact continuity in TurnRouter.
                                let mp47 = TurnRouter.movePrompt(in: orbit47, input: "OK, I'll do what we need to do next.", parts: nil)
                                check(mp47.contains("OK, I'll do what we need to do next")
                                      && mp47.contains("I look toward the town square")
                                      && mp47.contains("Would you like to step outside for a little fresh air with me?"),
                                      "TurnRouter.movePrompt must keep vague agreement, looking toward areas, and polite invitations as stay")
                                let wp47 = TurnRouter.whoPrompt(in: orbit47, input: "What's our status?", parts: nil)
                                check(wp47.contains("WAS TALKING WITH (current eye contact):")
                                      && wp47.contains("RESPECT EYE CONTACT"),
                                      "TurnRouter.whoPrompt must enforce eye-contact continuity with WAS TALKING WITH")

                                // 3. Richer opening scene word budgets.
                                check(Prompts.openingInstruction(simulator: false, short: false).contains("180 to 260 words")
                                      && Prompts.openingInstruction(simulator: true, short: false).contains("130 to 190 words"),
                                      "Prompts.openingInstruction must target richer 2-3 paragraph openings")

                                // 4. VoiceCast participial/possessive object stripping (b30 t1 Diane/Walt regression).
                                if let nasa47 = PrebuiltWorlds.adventure(for: CuratedExperiences.tranquilityLoop, player: pBlank35) {
                                    let sample47 = "Diane glances up from her console, acknowledging Walt's assessment. \"Walt's right. We hold the burn.\""
                                    let selfErr47 = TestRunner.hasSelfThirdPerson(reply: sample47, adventure: nasa47, focus: "Diane Mercer")
                                    check(selfErr47 == nil,
                                          "Diane referencing Walt's assessment before speaking 'Walt's right' must stay attributed to Diane (got: \(selfErr47 ?? "nil"))")
                                }

                                // 5. Kokoro af_nicole reserved strictly for a targeted romantic interest in a romantic story.
                                let crewCast47: [LoreEntry] = [
                                    LoreEntry(name: "Commander Ines Halvorsen", kind: .person, desc: "First Officer.", role: "First Officer"),
                                    LoreEntry(name: "Lt. Cmdr. Marguerite Dubois", kind: .person, desc: "Chief Engineer.", role: "Chief Engineer"),
                                    LoreEntry(name: "Counselor Amaya Reyes", kind: .person, desc: "Ship's Counselor.", role: "Ship's Counselor"),
                                    LoreEntry(name: "Ensign Nora Sato", kind: .person, desc: "Ops Ensign.", role: "Ops Ensign"),
                                ]
                                let crewFacts47 = crewCast47.map { "\($0.name) uses she/her." }
                                let crewVC47 = VoiceCast.build(cast: crewCast47, facts: crewFacts47, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "Commander Ines Halvorsen", worldHint: "Starship bridge commissioning day. Reverent, warm, wry.")
                                check(!crewVC47.characters.contains(where: { $0.kokoroVoice == "af_nicole" }),
                                      "Non-romantic cast must NEVER be cast with af_nicole (got: \(crewVC47.characters.map { "\($0.name)=\($0.kokoroVoice)" }))")

                                let romCast47: [LoreEntry] = [
                                    LoreEntry(name: "Clara Vance", kind: .person, desc: "Your romantic interest, secretly in love with you since the summer.", role: "Love interest"),
                                    LoreEntry(name: "Marguerite Dubois", kind: .person, desc: "Chief Engineer keeping the engines humming.", role: "Chief Engineer"),
                                ]
                                let romFacts47 = romCast47.map { "\($0.name) uses she/her." }
                                let romVC47 = VoiceCast.build(cast: romCast47, facts: romFacts47, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "Clara Vance", worldHint: "A slow-burn romantic evening in Paris. Warm, romantic, wistful.")
                                check(romVC47.character(named: "Clara Vance")?.kokoroVoice == "af_nicole"
                                      && romVC47.character(named: "Marguerite Dubois")?.kokoroVoice != "af_nicole",
                                      "Romantic story must assign af_nicole ONLY to the targeted romantic interest")

                                let noRomVC47 = VoiceCast.build(cast: romCast47, facts: romFacts47, narratorKokoro: "am_michael", narratorAppleID: nil, defaultSpeaker: "Clara Vance", worldHint: "A romantic evening in Paris. [no_romance]")
                                check(!noRomVC47.characters.contains(where: { $0.kokoroVoice == "af_nicole" }),
                                      "Story with [no_romance] must NEVER assign af_nicole")
                            }
                        }

                        // v48: Stay/Go room-object awareness (THINGS HERE), multi-step tour vs immediate
                        // exit distinction, sceneTransitionPrompt stay gatekeeper, and object-pole intro guard.
                        do {
                            if let orbit48 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                                let things48 = TurnRouter.thingsHereLine(in: orbit48)
                                check(!things48.isEmpty,
                                      "TurnRouter.thingsHereLine must expose objects already inside the current room")
                                let vesperTourReply = "She gestures subtly toward the dedication plaque near the tactical station, then sweeps a gentle hand toward the empty captain's chair. \"Since we are at the threshold of operations, perhaps you might allow me to show you what I have learned about this vessel? I would like to walk beside you through everything—beginning with this inscription, and perhaps making our way toward Ten Forward before orbital dawn at 2220.\""
                                let mp48 = TurnRouter.movePrompt(
                                    in: orbit48,
                                    input: "I say: \"What did you wanna show me about the inscription? Let's go take a look\"",
                                    parts: (did: "", said: "What did you wanna show me about the inscription? Let's go take a look"),
                                    lastReply: vesperTourReply
                                )
                                check(mp48.contains("THINGS HERE IN ")
                                      && mp48.contains("beginning with this inscription")
                                      && mp48.contains("multi-step tour starting with something HERE")
                                      && mp48.contains("INSIDE \(orbit48.location) or OUTSIDE \(orbit48.location)"),
                                      "movePrompt must expose THINGS HERE, preserve 380-char prior context, reason INSIDE vs OUTSIDE, and keep multi-step tours starting here from leaving")

                                let stp48 = StoryEngine.sceneTransitionPrompt(
                                    in: orbit48,
                                    input: "I say: \"What did you wanna show me about the inscription? Let's go take a look\"",
                                    parts: (did: "", said: "What did you wanna show me about the inscription? Let's go take a look"),
                                    peopleHereLine: "Commander Tala Reyes (First Officer)",
                                    visitedLine: "Engineering Deck (direct exit); Sensor Bay",
                                    recentGM: vesperTourReply
                                )
                                check(stp48.contains("THINGS HERE IN ")
                                      && stp48.contains("FIRST CHECK:")
                                      && stp48.contains("beginning with this inscription"),
                                      "sceneTransitionPrompt must expose THINGS HERE, preserve 380-char prior context, and include the FIRST CHECK stay gatekeeper")

                                let objPole48 = CaseClue(
                                    id: "pole_plaque",
                                    title: "Main Bridge: The Blank Line",
                                    hook: "Vesper gestures toward the dedication plaque.",
                                    detail: "The motto line is blank.",
                                    sourceKind: .object,
                                    sourceName: "dedication plaque",
                                    room: "Main Bridge",
                                    gateKind: .collaborate,
                                    trigger: "Inspect the dedication plaque or ask about its blank line"
                                )
                                let cp48 = CaseBoard.collaborationPrompt(
                                    clue: objPole48,
                                    partner: "",
                                    input: "I say: \"My name is Captain Simon Chiu. It's a pleasure to meet you\"",
                                    alreadyHooked: false
                                )
                                check(cp48.contains("greetings or polite self-introductions")
                                      && cp48.contains("This discovery is on an OBJECT (dedication plaque)"),
                                      "CaseBoard.collaborationPrompt for an object pole must reject polite self-introductions as no")

                                // v49: Arrival person-pole framing must not attribute parting companion travel
                                // remarks ("I'll take your lead commander") directly to the new room's specialist.
                                let personPole49 = CaseClue(
                                    id: "pole_eng",
                                    title: "Main Engineering: The First Heartbeat",
                                    hook: "Chief Mensah waits beside the standby warp core.",
                                    detail: "Mensah explains he kept the warp core at standby for the captain.",
                                    sourceKind: .person,
                                    sourceName: "Lieutenant Commander Kofi Mensah",
                                    room: "Main Engineering",
                                    gateKind: .collaborate,
                                    trigger: "Speak with Chief Mensah about the warp core or give the intermix order"
                                )
                                let cp49 = CaseBoard.collaborationPrompt(
                                    clue: personPole49,
                                    partner: "Lieutenant Commander Kofi Mensah",
                                    input: "I say: \"I'll take your lead commander. Why don't you show me where we should go next\"",
                                    alreadyHooked: false,
                                    arrivedNow: true
                                )
                                check(cp49.contains("parting or travel remark to their companion before arriving")
                                      && cp49.contains("I'll take your lead")
                                      && !cp49.contains("SAYS DIRECTLY TO LIEUTENANT COMMANDER KOFI MENSAH"),
                                      "CaseBoard.collaborationPrompt on arrival must not attribute parting travel remarks directly to the new room's specialist")

                                // v50: Companion plural 'Let's' / tour-companion retention, lingering STAY PRESENT
                                // mode (no shooing), GBNF quote-speaker rankless aliases & omnipresent gating,
                                // and Gemini USD nightly budget cap math.
                                var vesperCard50 = LoreEntry(name: "Commander Vesper Hale", kind: .person, desc: "Android first officer.", role: "First Officer")
                                vesperCard50.wants = "To walk beside the captain from room to room for the entire tour."
                                let vp50 = StoryEngine.verifyCompanionsPrompt(
                                    currentLocation: "Main Bridge",
                                    destination: "Main Engineering",
                                    input: "I say: \"Well, so far as the people commander, let's head to engineering.\"",
                                    proposedCompanions: ["Commander Vesper Hale"],
                                    destinationPeople: ["Lieutenant Commander Kofi Mensah"],
                                    lastReply: "Our single next step is to proceed to Main Engineering.",
                                    presentCards: [vesperCard50],
                                    engagedNames: ["Commander Vesper Hale"]
                                )
                                check(vp50.contains("your tour companion")
                                      && vp50.contains("currently talking with you")
                                      && vp50.contains("ANY plural \"Let's head to Main Engineering\""),
                                      "verifyCompanionsPrompt must badge engaged/tour companions and honor plural 'Let's head to...'")

                                if var board50 = orbit48.caseBoard {
                                    _ = board50.discover(id: "orbital_decay")
                                    let linger50 = board50.briefingLines(
                                        in: orbit48,
                                        partner: "Commander Tala Reyes",
                                        room: "The Bridge",
                                        newlyUnlocked: [],
                                        lingering: true
                                    ).joined(separator: "\n")
                                    check(linger50.contains("STAY PRESENT IN THE BRIDGE")
                                          && !linger50.contains("NEXT STEP:"),
                                          "CaseBoard.briefingLines(lingering: true) must keep characters present instead of shooing the player out")
                                }

                                var shipComp50 = LoreEntry(name: "Ship's Computer", kind: .person, desc: "LCARS interface.", role: "Ship's computer")
                                shipComp50.omnipresent = true
                                let seta50 = LoreEntry(name: "Ensign Seta Liri", kind: .person, desc: "Warp specialist.", role: "Warp Field Specialist")
                                let kofi50 = LoreEntry(name: "Lieutenant Commander Kofi Mensah", kind: .person, desc: "Chief Engineer.", role: "Chief Engineer")
                                var halcyon50 = orbit48
                                halcyon50.lore = [shipComp50, seta50, kofi50]
                                halcyon50.whereabouts = [
                                    Whereabout(name: "Lieutenant Commander Kofi Mensah", at: "Main Engineering", here: true, engaged: true),
                                    Whereabout(name: "Ensign Seta Liri", at: "Main Engineering", here: true, engaged: false),
                                ]
                                let cands50 = StoryEngine.speakerCandidates(
                                    in: "Seta Liri leans forward. \"May the flow be pure.\" Kofi nods. \"There.\"",
                                    adventure: halcyon50,
                                    defaultSpeaker: "Lieutenant Commander Kofi Mensah"
                                )
                                check(!cands50.contains(where: { $0.name == "Ship's Computer" })
                                      && cands50.contains(where: { $0.name == "Ensign Seta Liri" }),
                                      "speakerCandidates must omit unmentioned omnipresent Ship's Computer when only Kofi and Seta speak")
                                let gram50 = StoryEngine.speakerGrammarNames(for: cands50)
                                check(gram50.contains("Ensign Seta Liri") && gram50.contains("Seta Liri") && gram50.contains("Kofi Mensah"),
                                      "speakerGrammarNames must include rankless aliases so GBNF never traps 'Seta' into another choice")

                                check(GeminiJudge.Model.flash.maxCalls(forBudgetDollars: 1.00) == 1538
                                      && GeminiJudge.Model.pro.maxCalls(forBudgetDollars: 1.00) == 263,
                                      "GeminiJudge USD budget cap must compute conservative hard call caps accurately")

                                // v51: First Light on the Halcyon flagship story, smart one-way vs round-trip departures,
                                // and 1-NPC intercom/recording voice attribution cues.
                                let halcyonExp = CuratedExperiences.firstLightHalcyon
                                check(CuratedExperiences.all.first?.id == halcyonExp.id
                                      && CuratedExperiences.guidedAdventures.first?.id == halcyonExp.id,
                                      "First Light on the Halcyon must be the #1 signature curated experience")
                                if var halcyon51 = PrebuiltWorlds.adventure(for: halcyonExp, player: pBlank35) {
                                    check(halcyon51.rooms.count == 3
                                          && halcyon51.rooms.map(\.name) == ["Main Bridge", "Main Engineering", "Forward Lounge"],
                                          "Halcyon prebuilt must compile all 3 decks: \(halcyon51.rooms.map(\.name))")
                                    let vesper51 = halcyon51.cast.first(where: { $0.name == "Commander Vesper Hale" })
                                    check(vesper51 != nil
                                          && vesper51!.looks.lowercased().contains("pale porcelain-white skin")
                                          && vesper51!.looks.lowercased().contains("gold eyes")
                                          && vesper51!.wears.lowercased().contains("shoulders"),
                                          "Commander Vesper Hale must have pale porcelain-white skin, gold eyes, and shoulder pips")
                                    let halcyonCorpus = [
                                        halcyonExp.title, halcyonExp.describe, halcyonExp.world, halcyonExp.place,
                                        halcyonExp.goal, halcyonExp.allies,
                                        halcyonExp.dossier?.voiceAndVocabulary ?? "",
                                        halcyonExp.dossier?.directorNotes ?? "",
                                        (halcyonExp.dossier?.realismFacts ?? []).joined(separator: " "),
                                        (halcyonExp.dossier?.characters ?? []).map { [$0.name, $0.role, $0.looks, $0.wears, $0.backstory, $0.ties].joined(separator: " ") }.joined(separator: " "),
                                        halcyonExp.caseBoard?.finalePrompt ?? "",
                                        (halcyonExp.caseBoard?.clues ?? []).map { [$0.title, $0.hook, $0.detail, $0.pull].joined(separator: " ") }.joined(separator: " ")
                                    ].joined(separator: " ").lowercased()
                                    for forbidden in ["starfleet", "utopia planitia", "stardate", "lcars", "turbolift", "ten forward", "vulcan", "cardassian", "bajoran", "isolinear", "tricorder", "jefferies", "galaxy-class"] {
                                        check(!halcyonCorpus.contains(forbidden),
                                              "Built-in Halcyon must not contain Star Trek term '\(forbidden)'")
                                    }

                                    // One-way voluntary exit (Abel saying goodnight in Forward Lounge) must NOT boomerang back.
                                    if let lounge = halcyon51.rooms.first(where: { $0.name == "Forward Lounge" }) {
                                        halcyon51.location = lounge.name
                                        halcyon51.roomID = lounge.id
                                        CastMap.ensureInitialized(&halcyon51)
                                        if let ai = halcyon51.whereabouts.firstIndex(where: { $0.name == "Abel Fontaine" }) {
                                            halcyon51.whereabouts[ai].place = .inRoom("Forward Lounge")
                                            CastMap.syncLegacyFlags(&halcyon51.whereabouts[ai], playerLocation: halcyon51.location)
                                        }
                                        _ = CastMap.depart(
                                            &halcyon51,
                                            name: "Abel Fontaine",
                                            to: "Main Engineering",
                                            contextText: "Abel wishes them both goodnight and leaves through the aft deck lift.",
                                            task: "",
                                            elapsedMinutes: 1,
                                            returning: false
                                        )
                                        let abelAfter = halcyon51.whereabouts.first(where: { $0.name == "Abel Fontaine" })
                                        check(abelAfter?.here == false && abelAfter?.errand == nil,
                                              "One-way exit (returning: false) must clear errand so Abel stays gone")
                                        for _ in 0..<4 {
                                            let p = CastMap.advanceErrands(&halcyon51)
                                            check(!p.returningNow.contains(where: { $0.name == "Abel Fontaine" }),
                                                  "One-way exited NPC must NEVER boomerang back in advanceErrands")
                                        }
                                    }

                                    // Legacy nil-returning privacy exit also stays one-way when no errand/fetch cue is present.
                                    if var halcyon51b = PrebuiltWorlds.adventure(for: halcyonExp, player: pBlank35),
                                       let lounge = halcyon51b.rooms.first(where: { $0.name == "Forward Lounge" }) {
                                        halcyon51b.location = lounge.name
                                        halcyon51b.roomID = lounge.id
                                        CastMap.ensureInitialized(&halcyon51b)
                                        if let ai = halcyon51b.whereabouts.firstIndex(where: { $0.name == "Abel Fontaine" }) {
                                            halcyon51b.whereabouts[ai].place = .inRoom("Forward Lounge")
                                            CastMap.syncLegacyFlags(&halcyon51b.whereabouts[ai], playerLocation: halcyon51b.location)
                                        }
                                        _ = CastMap.depart(
                                            &halcyon51b,
                                            name: "Abel Fontaine",
                                            to: "Main Engineering",
                                            contextText: "He wishes you goodnight and leaves you alone to enjoy the dawn.",
                                            elapsedMinutes: 1
                                        )
                                        let abelNil = halcyon51b.whereabouts.first(where: { $0.name == "Abel Fontaine" })
                                        check(abelNil?.here == false && abelNil?.errand == nil,
                                              "Voluntary goodnight/privacy exit with returning: nil must also leave errand == nil")
                                    }
                                }

                                // Explicit returning: true errand MUST still schedule a round-trip Errand and return!
                                if var orbit51 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35) {
                                    _ = CastMap.depart(
                                        &orbit51,
                                        name: "Commander Tala Reyes",
                                        to: "Engineering Deck",
                                        contextText: "Head down to Engineering to check on Nadia's deflector rig and report back.",
                                        task: "checking the deflector rig",
                                        elapsedMinutes: 1,
                                        returning: true
                                    )
                                    let talaAfter = orbit51.whereabouts.first(where: { $0.name == "Commander Tala Reyes" })
                                    check(talaAfter?.errand != nil && talaAfter?.errand?.targetRoom == "Engineering Deck",
                                          "Round-trip errand (returning: true) must still schedule an active Errand")
                                }

                                // stateDiff GBNF grammar includes npc_returning, and external voice cue detects intercom/recordings.
                                let diffG51 = JSONGrammar.stateDiff(steps: ["a moment"], holders: ["you"])
                                check(diffG51.contains("npc_returning"),
                                      "JSONGrammar.stateDiff must include npc_returning field")
                                check(StoryEngine.hasExternalVoiceCue(in: "Ares Orbital Yard Control hails over the overhead speakers: \"Attention all decks.\"")
                                      && StoryEngine.hasExternalVoiceCue(in: "Vesper plays the recorded message from Dr. Miriam Hale.")
                                      && !StoryEngine.hasExternalVoiceCue(in: "Vesper looks out at Mars and smiles softly. \"I think I am home.\""),
                                      "hasExternalVoiceCue must catch intercom/yard-control/recordings without firing on normal 1-NPC dialogue")

                                // v52: Readable object `details` (plaques, labels, notes), Inquiry.objectMenu priority,
                                // and backward-compatible JSON decoding for `details` / `reads` / `inscription`.
                                let dec52 = JSONDecoder()
                                if let d1 = #"{"name":"brass plaque","icon":"small","zone":"by the north wall","details":"Built 2370."}"#.data(using: .utf8),
                                   let o1 = try? dec52.decode(RoomSpec.ObjectSpec.self, from: d1),
                                   let d2 = #"{"name":"old letter","icon":"small","zone":"on the desk","reads":"Dear Clara, come home."}"#.data(using: .utf8),
                                   let o2 = try? dec52.decode(RoomSpec.ObjectSpec.self, from: d2),
                                   let d3 = #"{"name":"stone tablet","icon":"small","zone":"the centre","inscription":"Here lies faith."}"#.data(using: .utf8),
                                   let o3 = try? dec52.decode(RoomSpec.ObjectSpec.self, from: d3),
                                   let d4 = #"{"name":"plain chair","icon":"chair","zone":"the centre"}"#.data(using: .utf8),
                                   let o4 = try? dec52.decode(RoomSpec.ObjectSpec.self, from: d4) {
                                    check(o1.details == "Built 2370."
                                          && o2.details == "Dear Clara, come home."
                                          && o3.details == "Here lies faith."
                                          && o4.details.isEmpty,
                                          "ObjectSpec must decode details/reads/inscription and default empty when omitted")
                                } else {
                                    check(false, "ObjectSpec JSON decoding failed for v52 details variants")
                                }
                                if var halcyon52 = PrebuiltWorlds.adventure(for: halcyonExp, player: pBlank35) {
                                    let bridgeMenu = Inquiry.objectMenu(in: halcyon52)
                                    check(bridgeMenu.prefix(6).contains("dedication plaque"),
                                          "Inquiry.objectMenu must prioritize readable/pole objects like dedication plaque: \(bridgeMenu)")
                                    let plaqueGather = Inquiry.assemble(
                                        in: halcyon52,
                                        partner: "Commander Vesper Hale",
                                        categories: [.object],
                                        targets: Inquiry.Targets(people: [], objects: ["dedication plaque"], recallQuery: "")
                                    )
                                    let plaqueText = plaqueGather.sections.joined(separator: "\n")
                                    check(plaqueText.contains("ESV HALCYON") && plaqueText.contains("HS-75220") && plaqueText.contains("completely blank"),
                                          "Inquiry.gather must surface authored ObjectSpec.details verbatim on object inspection: \(plaqueText)")

                                    if let lounge52 = halcyon52.rooms.first(where: { $0.name == "Forward Lounge" }) {
                                        halcyon52.location = lounge52.name
                                        halcyon52.roomID = lounge52.id
                                        let loungeMenu = Inquiry.objectMenu(in: halcyon52)
                                        check(loungeMenu.contains("sealed memory crystal") && loungeMenu.contains("bottle of Tharsis Valley red"),
                                              "Inquiry.objectMenu must never chop off small readable/clue objects in 20+ object rooms: \(loungeMenu)")
                                    }
                                    check(Cards.first("Commander Vesper Hale") == "Vesper",
                                          "Cards.first must strip Commander rank so profile fact lookup matches 'Vesper'")
                                }

                                // v53: Settings Gender (e.g. Male/Female) must override generic story default playerPronouns ("they/them"),
                                // and StoryStudioView must infer .companion for companion-led stories like First Light on the Halcyon.
                                let pMale53 = PlayerDetails(name: "", age: 0, gender: "Male", interest: "")
                                let pFemale53 = PlayerDetails(name: "", age: 0, gender: "Female", interest: "")
                                check(PrebuiltWorlds.resolvePlayerPronouns(player: pMale53, setup: halcyonExp) == "he/him"
                                      && PrebuiltWorlds.resolvePlayerPronouns(player: pFemale53, setup: halcyonExp) == "she/her"
                                      && PrebuiltWorlds.resolvePlayerPronouns(player: pBlank35, setup: halcyonExp) == "they/them",
                                      "Settings Gender (Male/Female) must override story default 'they/them' in resolvePlayerPronouns")
                                check(StoryStudioView.inferredCompanionMode(for: halcyonExp) == .companion
                                      && StoryStudioView.inferredCompanionMode(for: CuratedExperiences.quietOrbit) == .solo,
                                      "StoryStudioView.inferredCompanionMode must detect companion stories like Halcyon vs solo stories")

                                // v54: Overnight test fixes — omnipresent cast-conservation exemption, STARTING ROOM
                                // placeholder resolution, Room.named rank-prefix safety, electrical 'meters and dials',
                                // and WorldLedger knowledge phrasing without 3rd-person echo.
                                if let halcyon54 = PrebuiltWorlds.adventure(for: halcyonExp, player: pBlank35) {
                                    let audit54 = CastMap.auditConservation(in: halcyon54)
                                    check(audit54.isEmpty,
                                          "CastMap.auditConservation must ignore omnipresent Ship's Voice and pass cleanly on Halcyon: \(audit54)")
                                    if let eng54 = halcyon54.rooms.first(where: { $0.name == "Main Engineering" }) {
                                        check(eng54.named("Ensign Nira Vane") == nil
                                              && eng54.named("Ensign Seta Liri")?.name == "Ensign Seta Liri",
                                              "Room.named must strip ranks and never collide Ensign Nira Vane with Ensign Seta Liri")
                                    }
                                    if let bridge54 = halcyon54.rooms.first(where: { $0.name == "Main Bridge" }) {
                                        check(bridge54.named("Lieutenant Commander Kofi Mensah") == nil
                                              && bridge54.named("Lieutenant Teodor Brandt")?.name == "Lieutenant Teodor Brandt",
                                              "Room.named must never collide Lieutenant Commander Kofi Mensah with Lieutenant Teodor Brandt")
                                    }
                                }
                                let trStart54 = StoryEngine.parseSceneTransition(
                                    #"{"why":"heading back to where they started","move":"return","place":"STARTING ROOM","type":"","indoors":"","with_you":[],"together":"no"}"#,
                                    currentLocation: "Back Alley",
                                    visitedPlaces: ["The Hidden Speakeasy"],
                                    presentPeople: [],
                                    startingRoom: "The Hidden Speakeasy"
                                )
                                check(trStart54?.mode == .returning && trStart54?.place == "The Hidden Speakeasy",
                                      "parseSceneTransition must resolve literal 'STARTING ROOM' back to real starting room: \(String(describing: trStart54))")
                                check(TestRunner.hasRoomMetres("He gestures vaguely towards the dense array of meters and dials behind him.") == nil
                                      && TestRunner.hasRoomMetres("The console sits three meters away.") != nil,
                                      "hasRoomMetres must allow instrument 'meters and dials' while catching distance 'three meters away'")
                                let led54 = WorldLedger(knowledge: [KnowledgeFact(id: "k_test", fact: "B Battery is 200 yards short.", knownBy: ["Signaller Jack Mercer"], secret: true)])
                                let kl54 = led54.knowledgeGroundingLines(forSpeaker: "Signaller Jack Mercer", present: ["Signaller Jack Mercer"]).joined(separator: "\n")
                                check(!kl54.hasPrefix("Jack knows:") && kl54.contains("200 yards short"),
                                      "WorldLedger knowledge lines must not start with '<First> knows:' prompt-echo trap: \(kl54)")

                                // v55: Smart Single-Box (*action* / "quote" in both Do→Say and Say→Do orders),
                                // confidence-gated intent JSON parsing, Say→Do Fovea.playerTurn, turnIntent GBNF,
                                // and Gemini PlaytestPersona prompts.
                                let fpDoSay = TurnRouter.fastParseSingleTurn("*I nod.* \"Good evening, Vesper.\"")
                                check(fpDoSay?.did == "I nod." && fpDoSay?.said == "Good evening, Vesper." && fpDoSay?.order == .doThenSay && fpDoSay?.confidence == .high,
                                      "fastParseSingleTurn must parse *action* \"quote\" in Do→Say order: \(String(describing: fpDoSay))")
                                let fpSayDo = TurnRouter.fastParseSingleTurn("\"See you on the bridge.\" *I step into the lift.*")
                                check(fpSayDo?.did == "I step into the lift." && fpSayDo?.said == "See you on the bridge." && fpSayDo?.order == .sayThenDo && fpSayDo?.confidence == .high,
                                      "fastParseSingleTurn must parse \"quote\" *action* in Say→Do order: \(String(describing: fpSayDo))")
                                let fpLabeled = TurnRouter.fastParseSingleTurn("Action: I pick up the crystal Say: What is on this?")
                                check(fpLabeled?.did == "I pick up the crystal" && fpLabeled?.said == "What is on this?",
                                      "fastParseSingleTurn must parse Action:/Say: labels: \(String(describing: fpLabeled))")
                                let fpSpeech = TurnRouter.fastParseSingleTurn("What does the dedication plaque say?")
                                check(fpSpeech?.did == "" && fpSpeech?.said == "What does the dedication plaque say?",
                                      "fastParseSingleTurn must fast-path direct spoken questions: \(String(describing: fpSpeech))")
                                let fpAction = TurnRouter.fastParseSingleTurn("I walk down to Main Engineering.")
                                check(fpAction?.did == "I walk down to Main Engineering." && fpAction?.said == "",
                                      "fastParseSingleTurn must fast-path pure physical actions: \(String(describing: fpAction))")
                                check(TurnRouter.fastParseSingleTurn("I'm heading to engineering") == nil
                                      && TurnRouter.fastParseSingleTurn("I walk over to Vesper and ask how she feels") == nil,
                                      "fastParseSingleTurn must return nil for ambiguous or mixed turns so Gemma analyzes them")
                                let aiLow = TurnRouter.parseSingleTurnIntent(
                                    #"{"why":"Could be announcing intent or walking out now.","did":"I head to Main Engineering","said":"I'm heading to engineering","order":"say_then_do","confidence":"low"}"#,
                                    originalInput: "I'm heading to engineering"
                                )
                                check(aiLow.confidence == .low && aiLow.order == .sayThenDo
                                      && aiLow.formattedDisplay == "\"I'm heading to engineering\" *I head to Main Engineering*"
                                      && aiLow.swappedToSpeech().did == "" && aiLow.swappedToAction().said == "",
                                      "parseSingleTurnIntent must parse order, low confidence, formattedDisplay, and 1-tap swaps: \(aiLow)")
                                let spStar = TurnRouter.splitTurn(input: "\"Goodnight.\" *I step outside.*", parts: nil)
                                check(spStar.did == "I step outside." && spStar.said == "Goodnight.",
                                      "TurnRouter.splitTurn must split star/quote turns in Say→Do order: \(spStar)")
                                let foveaSayDo = Fovea.playerTurn(
                                    input: "\"Goodnight.\" *I set my cup down.*",
                                    parts: (did: "I set my cup down", said: "Goodnight."),
                                    to: "Vesper",
                                    also: "",
                                    sayThenDo: true
                                )
                                check(foveaSayDo.hasPrefix("I say to Vesper: \"Goodnight.\"") && foveaSayDo.contains("Then I set my cup down."),
                                      "Fovea.playerTurn(sayThenDo: true) must place speech before physical action: \(foveaSayDo)")
                                check(JSONGrammar.turnIntent.contains("do_then_say") && JSONGrammar.turnIntent.contains("confidence"),
                                      "JSONGrammar.turnIntent must define order and confidence choices")
                                let hfPrompt = GeminiJudge.nextAutonomousMovePrompt(
                                    storyTitle: "First Light on the Halcyon",
                                    role: "Captain",
                                    currentRoom: "Main Bridge",
                                    peopleHere: ["Commander Vesper Hale"],
                                    connectedRooms: ["Main Engineering"],
                                    statusLine: "Guided mission",
                                    turnInSession: 2,
                                    lastPlayerInput: "",
                                    lastStoryReply: "Mars glows amber on the main viewscreen.",
                                    recentTurns: [],
                                    elsewhereRoster: [],
                                    objectsHere: ["dedication plaque (readable)"],
                                    persona: .handsFreeVoice
                                )
                                check(hfPrompt.contains("OBJECTS IN ROOM: dedication plaque (readable)")
                                      && hfPrompt.contains("HANDS-FREE VOICE")
                                      && hfPrompt.contains(#"MUST be """#),
                                      "GeminiJudge.nextAutonomousMovePrompt must include objectsHere and hands-free single-box directive")

                                // v56: 1-word hands-free dictation ("Unity" → "Make it so") must commit instead of
                                // getting erased; conversational chat with no physical verbs takes 0 ms fast-path;
                                // Halcyon Pole 1 explicitly defers the motto until Forward Lounge.
                                check(Dictation.restarted(from: "Unity", to: "Make it so", phrase: "make it so")
                                      && Dictation.restarted(from: "Yes", to: "make it so", phrase: "make it so")
                                      && !Dictation.restarted(from: "You", to: "Unity", phrase: "make it so")
                                      && !Dictation.restarted(from: "Due", to: "Do you two know each other", phrase: "make it so"),
                                      "Dictation.restarted must commit 1-word answers before send phrase without breaking live revisions")
                                let fpChat1 = TurnRouter.fastParseSingleTurn("That's good to hear, Commander I'm curious about how the rest of this day continues")
                                let fpChat2 = TurnRouter.fastParseSingleTurn("Oh, I think it's comforting to know that you are reading up on everybody.")
                                let fpUnity = TurnRouter.fastParseSingleTurn("Unity")
                                check(fpChat1?.did == "" && fpChat1?.said.contains("curious") == true
                                      && fpChat2?.did == "" && fpChat2?.said.contains("comforting") == true
                                      && fpUnity?.did == "" && fpUnity?.said == "Unity"
                                      && TurnRouter.fastParseSingleTurn("Let's go to Main Engineering") == nil
                                      && TurnRouter.fastParseSingleTurn("I'll check the dedication plaque") == nil,
                                      "fastParseSingleTurn must fast-path pure conversational speech (0ms) while still escalating movement/action intent")
                                check(CuratedExperiences.firstLightHalcyonBoard.clues.first?.pull.contains("Forward Lounge") == true
                                      && CuratedExperiences.firstLightHalcyonBoard.clues.first?.pull.contains("Main Engineering") == true,
                                      "Halcyon Pole 1 pull must defer choosing the motto to Forward Lounge and point next to Main Engineering")

                                // v57: Halcyon shipboard comms (Radio pills + outgoing comms), radio-colon single-box
                                // split, 0ms spoken questions ("Where do we go next?"), and tour companion auto-follow.
                                if var halcyon57 = PrebuiltWorlds.adventure(for: halcyonExp, player: pBlank35) {
                                    check(CastMap.hasComms(in: halcyon57),
                                          "CastMap.hasComms must return true for ESV Halcyon so Radio pills & outgoing comms stay active")
                                    let radioFromBridge = CastMap.radioablePeople(in: halcyon57).map(\.name)
                                    check(radioFromBridge.contains("Lieutenant Commander Kofi Mensah"),
                                          "CastMap.radioablePeople on Halcyon Bridge must include Chief Mensah in Main Engineering: \(radioFromBridge)")
                                    if let vesper57 = halcyon57.cast.first(where: { $0.name == "Commander Vesper Hale" }),
                                       let kofi57 = halcyon57.cast.first(where: { $0.name == "Lieutenant Commander Kofi Mensah" }) {
                                        check(StoryEngine.isTourCompanion(vesper57) && !StoryEngine.isTourCompanion(kofi57),
                                              "StoryEngine.isTourCompanion must identify Vesper Hale as tour companion and not Kofi Mensah")
                                        let cp57 = StoryEngine.companionPrompt(
                                            currentLocation: "Main Bridge",
                                            destination: "Main Engineering",
                                            input: "*I head to Main Engineering*",
                                            presentCards: [vesper57],
                                            engagedNames: [vesper57.name]
                                        )
                                        check(cp57.contains("your tour companion"),
                                              "companionPrompt must tag Vesper as [your tour companion] so Pass 1 keeps her beside the player")
                                    }
                                    // Simulate arriving in Main Engineering while Vesper is on Main Bridge: radioing Vesper must resolve.
                                    if let eng57 = halcyon57.rooms.first(where: { $0.name == "Main Engineering" }) {
                                        halcyon57.location = eng57.name
                                        halcyon57.roomID = eng57.id
                                        for i in halcyon57.whereabouts.indices {
                                            let inEng = halcyon57.whereabouts[i].place?.roomName == "Main Engineering"
                                            halcyon57.whereabouts[i].here = inEng
                                        }
                                        let target57 = TurnRouter.detectDirectCommsTarget(
                                            input: "*I radio Vesper* \"report to Main Engineering Commander.\"",
                                            in: halcyon57
                                        )
                                        check(target57 == "Commander Vesper Hale",
                                              "detectDirectCommsTarget must resolve radioing Vesper on Halcyon: \(String(describing: target57))")
                                    }
                                }
                                let fpRadio57 = TurnRouter.fastParseSingleTurn("I radio Vesper: report to Main engineering Commander.")
                                check(fpRadio57?.did == "I radio Vesper" && fpRadio57?.said == "report to Main engineering Commander.",
                                      "fastParseSingleTurn must split 'I radio X: message' into did + said: \(String(describing: fpRadio57))")
                                let fpQ57a = TurnRouter.fastParseSingleTurn("Wonder, Commander. I feel wonder. I like your plan. Where do we go next?")
                                let fpQ57b = TurnRouter.fastParseSingleTurn("I think we’ll figure it out soon. Now you mentioned two places where should we go?")
                                check(fpQ57a?.did == "" && fpQ57b?.did == "",
                                      "fastParseSingleTurn must fast-path spoken questions like 'Where do we go next?' in 0ms")

                                // v58: Rebuild name-swap guard ("the" → "Clara" bug), clipped possessive trimming,
                                // Smart Single-Box arrival departure guard, patch-through intercom comms, and prompt guards.
                                if let halcyon58 = PrebuiltWorlds.adventure(for: halcyonExp, player: pBlank35),
                                   let vesper58 = halcyon58.cast.first(where: { $0.name == "Commander Vesper Hale" }) {
                                    let sampleProse = "The gravel path winds past the tin pail and the shipwright, where Thomas smiles warmly and shakes your hand."
                                    check(StoryEngine.validatedRebuildNameSwap(given: "the woman", for: vesper58, in: sampleProse, adventure: halcyon58) == nil,
                                          "validatedRebuildNameSwap must reject descriptions like 'the woman' so 'the' is never replaced")
                                    check(StoryEngine.validatedRebuildNameSwap(given: "the", for: vesper58, in: sampleProse, adventure: halcyon58) == nil,
                                          "validatedRebuildNameSwap must reject bare articles like 'the'")
                                    check(StoryEngine.validatedRebuildNameSwap(given: "The", for: vesper58, in: sampleProse, adventure: halcyon58) == nil,
                                          "validatedRebuildNameSwap must reject capitalized 'The'")
                                    check(StoryEngine.validatedRebuildNameSwap(given: "Shipwright", for: vesper58, in: sampleProse, adventure: halcyon58) == nil,
                                          "validatedRebuildNameSwap must reject role nouns like 'Shipwright'")
                                    check(StoryEngine.validatedRebuildNameSwap(given: "Thomas", for: vesper58, in: sampleProse, adventure: halcyon58) == "Thomas",
                                          "validatedRebuildNameSwap must still accept a real capitalized personal name like 'Thomas'")

                                    // Clipped possessive cutoff ("…contemplation of the ship'") must trim cleanly.
                                    let clipped58 = "Vesper stands beside the brass dedication plaque on the aft bulkhead, waiting for your word. She pauses in quiet contemplation of the ship'"
                                    check(!StoryEngine.endsOnCompleteSentence(clipped58),
                                          "endsOnCompleteSentence must return false for clipped possessive ending in apostrophe")
                                    let tidied58 = StoryEngine.tidy(clipped58)
                                    check(tidied58 == "Vesper stands beside the brass dedication plaque on the aft bulkhead, waiting for your word.",
                                          "tidy must trim clipped possessive cutoff cleanly to the last finished sentence: \(tidied58)")
                                    check(StoryEngine.endsOnCompleteSentence("Vesper smiles. \"Welcome aboard, Captain.\""),
                                          "endsOnCompleteSentence must accept properly punctuated closing quotes")

                                    // Smart Single-Box arrival departure guard (b1 Turn 2): travelling to Main Engineering
                                    // "to see how Mensah is holding the core" hooks Stage A instead of prematurely unlocking Pole 2.
                                    if let pole2 = halcyon58.caseBoard?.clues.first(where: { $0.room == "Main Engineering" }) {
                                        let dep58 = StoryEngine.isDepartureOnlyOnArrival(
                                            arrivedNow: true,
                                            pole: pole2,
                                            input: "That dedication... let's take the starboard deck lift down to Main Engineering to see how Mensah is holding the core.",
                                            parts: (
                                                did: "I take the starboard deck lift down to Main Engineering",
                                                said: "That dedication... let's take the starboard deck lift down to Main Engineering to see how Mensah is holding the core."
                                            ),
                                            inspectedObjects: [],
                                            adventure: halcyon58
                                        )
                                        check(dep58,
                                              "isDepartureOnlyOnArrival must treat Smart Single-Box travel+departure ('see how Mensah is holding the core') as Stage A arrival")
                                        let directCmd58 = StoryEngine.isDepartureOnlyOnArrival(
                                            arrivedNow: true,
                                            pole: pole2,
                                            input: "*I take the lift to Main Engineering* \"Mensah, bring the star-drive core to full power now!\"",
                                            parts: (
                                                did: "I take the lift to Main Engineering",
                                                said: "Mensah, bring the star-drive core to full power now!"
                                            ),
                                            inspectedObjects: [],
                                            adventure: halcyon58
                                        )
                                        check(!directCmd58,
                                              "isDepartureOnlyOnArrival must still allow direct face-to-face arrival commands to evaluate")
                                    }

                                    // Patch-through intercom routing when both a present and away officer are named (b2/b10).
                                    let patch58a = TurnRouter.detectDirectCommsTarget(
                                        input: "Teodor, get Mensah on the intercom right now.",
                                        in: halcyon58
                                    )
                                    let patch58b = TurnRouter.detectDirectCommsTarget(
                                        input: "Patch Mensah through, Vesper.",
                                        in: halcyon58
                                    )
                                    check(patch58a == "Lieutenant Commander Kofi Mensah" && patch58b == "Lieutenant Commander Kofi Mensah",
                                          "detectDirectCommsTarget must route 'get X on the intercom' and 'patch X through' to away officer: \(String(describing: patch58a)), \(String(describing: patch58b))")

                                    // Prompt guardrails.
                                    let intentP58 = TurnRouter.singleTurnIntentPrompt(in: halcyon58, input: "asking her what she thinks", lastReply: "")
                                    check(intentP58.contains("direct speech"),
                                          "singleTurnIntentPrompt must instruct converting indirect speech into direct speech")
                                    let whoP58 = TurnRouter.whoPrompt(in: halcyon58, input: "*I hold Vesper's gaze* \"Hello.\"", parts: (did: "I hold Vesper's gaze", said: "Hello."))
                                    check(whoP58.contains("hold Vesper's gaze"),
                                          "whoPrompt must explicitly recognize gaze/eye-contact shifts in ACTION")
                                    let moveP58 = TurnRouter.movePrompt(in: halcyon58, input: "We chat.", parts: nil)
                                    check(moveP58.contains("bounce back to PREVIOUS ROOM"),
                                          "movePrompt must include anti-ping-pong PREVIOUS ROOM guard")
                                    check(Prompts.rebuildName.contains("Never return a role"),
                                          "Prompts.rebuildName must reject role descriptions like 'the woman'")

                                    // v59: 100% Smart Single-Box testing with 80% clean / 20% Mic Curveballs (STT),
                                    // multi-sentence fastParseSingleTurn escalation, and STT name normalization prompt.
                                    check(GeminiJudge.PlaytestPersona.allCases.count == 5
                                          && GeminiJudge.PlaytestPersona.allCases.contains(.micCurveballs),
                                          "PlaytestPersona must have 5 personas (4 clean = 80% + 1 micCurveballs = 20%)")
                                    let deepPrompt59 = GeminiJudge.nextAutonomousMovePrompt(
                                        storyTitle: "First Light on the Halcyon",
                                        role: "Captain",
                                        currentRoom: "Main Bridge",
                                        peopleHere: ["Commander Vesper Hale"],
                                        connectedRooms: ["Main Engineering"],
                                        statusLine: "Guided mission",
                                        turnInSession: 3,
                                        lastPlayerInput: "",
                                        lastStoryReply: "Vesper waits beside the plaque.",
                                        recentTurns: [],
                                        persona: .deepExplorer
                                    )
                                    let sttPrompt59 = GeminiJudge.nextAutonomousMovePrompt(
                                        storyTitle: "First Light on the Halcyon",
                                        role: "Captain",
                                        currentRoom: "Main Bridge",
                                        peopleHere: ["Commander Vesper Hale"],
                                        connectedRooms: ["Main Engineering"],
                                        statusLine: "Guided mission",
                                        turnInSession: 3,
                                        lastPlayerInput: "",
                                        lastStoryReply: "Vesper waits beside the plaque.",
                                        recentTurns: [],
                                        persona: .micCurveballs
                                    )
                                    check(deepPrompt59.contains(#"MUST be """#) && sttPrompt59.contains("MIC CURVEBALLS"),
                                          "All personas must enforce Smart Single-Box (do MUST be empty) and micCurveballs must include STT prompt")
                                    let inputKeyMove59 = GeminiJudge.parseAutonomousMove(#"{"quality":"good","reason":"","abort_story":false,"do":"","input":"okay lets go see mensa"}"#)
                                    check(inputKeyMove59?.said == "okay lets go see mensa",
                                          "parseAutonomousMove must accept 'input' fallback key cleanly: \(String(describing: inputKeyMove59))")
                                    check(TurnRouter.fastParseSingleTurn("I walk over to Mensah. Bring the core online right now.") == nil,
                                          "fastParseSingleTurn must escalate multi-sentence action+command turns to AI instead of swallowing speech")
                                    let sttIntentP59 = TurnRouter.singleTurnIntentPrompt(in: halcyon58, input: "uh okay I head down to mane engineering to see coffee mensa", lastReply: "")
                                    check(sttIntentP59.contains("VOICE DICTATION CLEANUP") && sttIntentP59.contains("PEOPLE ELSEWHERE"),
                                          "singleTurnIntentPrompt must include VOICE DICTATION CLEANUP and PEOPLE ELSEWHERE cast spellings")
                                    let clean59 = TestRunner.formatSingleBoxTurn(did: "I head down to Main Engineering", said: "What's the core status?", applyMicNoise: false)
                                    let noisy59 = TestRunner.formatSingleBoxTurn(did: "I head down to Main Engineering", said: "What's the core status?", applyMicNoise: true, seed: 2)
                                    check(clean59 == "I head down to Main Engineering. What's the core status?"
                                          && !noisy59.contains("?") && noisy59.contains("whats") && noisy59.hasPrefix("alright "),
                                          "formatSingleBoxTurn must format clean and realistic mic-noise turns cleanly: clean='\(clean59)' noisy='\(noisy59)'")

                                    // v60: Non-crisis CaseBoards (First Light on the Halcyon) must NEVER fire blind-override
                                    // warnings or premature finales at 2/3 poles; crisis boards keep allowEarlyOverride=true
                                    // but never blind-override while standing inside the unchecked pole's room;
                                    // finaleCommandPrompt must anchor to the real climax and reject personal/aphorism replies.
                                    var halcyonBoard60 = CuratedExperiences.firstLightHalcyonBoard
                                    check(!halcyonBoard60.allowEarlyOverride
                                          && CuratedExperiences.quietOrbitBoard.allowEarlyOverride
                                          && CuratedExperiences.tranquilityLoopBoard.allowEarlyOverride
                                          && CuratedExperiences.warlencourtBoard.allowEarlyOverride,
                                          "Only tactical crisis boards should enable allowEarlyOverride; Halcyon must disable it")
                                    _ = halcyonBoard60.discover(id: "pole_1")
                                    _ = halcyonBoard60.discover(id: "pole_2")
                                    check(!CaseBoard.shouldCheckCommit(board: halcyonBoard60, arrivedNow: false, spokeOnArrival: false, currentRoom: "Main Engineering", input: "I say: \"Context is king!\""),
                                          "Halcyon at 2/3 poles must NEVER check finale commit on conversational remarks")
                                    halcyonBoard60.warnedEarlyAction = true
                                    check(!CaseBoard.shouldCheckCommit(board: halcyonBoard60, arrivedNow: false, spokeOnArrival: false, currentRoom: "Forward Lounge", input: "I say: \"That first command to take her out.\""),
                                          "Halcyon at 2/3 poles must NEVER execute a blind override even if warnedEarlyAction were set")
                                    var orbitBoard60 = CuratedExperiences.quietOrbitBoard
                                    _ = orbitBoard60.discover(id: "orbital_decay")
                                    _ = orbitBoard60.discover(id: "tractor_flare")
                                    check(CaseBoard.shouldCheckCommit(board: orbitBoard60, arrivedNow: false, spokeOnArrival: false, currentRoom: "Engineering Deck", input: "I say: \"Masked pull green light\""),
                                          "Crisis board at 2/3 poles outside unchecked room must still allow early command check")
                                    orbitBoard60.warnedEarlyAction = true
                                    check(!CaseBoard.shouldCheckCommit(board: orbitBoard60, arrivedNow: false, spokeOnArrival: false, currentRoom: "Sensor Bay", input: "I say: \"Masked pull green light\""),
                                          "Even crisis boards must NEVER blind-override while standing inside the unchecked pole's room")
                                    let fp60Ready = CaseBoard.finaleCommandPrompt(
                                        objective: halcyonBoard60.objective,
                                        input: "I say: \"That first command to take her out.\"",
                                        lastReply: "What aspect of its operation excites you the most?",
                                        ready: true,
                                        finaleHint: halcyonBoard60.finalePrompt
                                    )
                                    check(fp60Ready.contains("FINAL ACTION TO FINISH THE STORY:")
                                          && fp60Ready.contains("Context is king!")
                                          && fp60Ready.contains("That first command to take her out."),
                                          "finaleCommandPrompt must anchor to FINAL ACTION TO FINISH THE STORY and reject aphorisms/hypothetical answers")
                                    halcyonBoard60.resolved = true
                                    let halcyonDone60 = halcyonBoard60.briefingLines(in: halcyon58, partner: "Commander Vesper Hale", room: "Forward Lounge", newlyUnlocked: []).joined(separator: "\n")
                                    check(halcyonDone60.contains("MISSION COMPLETE:") && !halcyonDone60.contains("The crisis is completely behind you!"),
                                          "Non-crisis completed CaseBoard must use warm, non-crisis epilogue wording: \(halcyonDone60)")
                                    check(halcyonBoard60.clue(id: "pole_3")?.trigger.contains("sealed memory crystal") == true,
                                          "Halcyon Pole 3 trigger must explicitly accept asking about or inspecting the sealed memory crystal")

                                    // v61: Overnight report sweep — surname matching in Cards.mentions, arrival departure guard,
                                    // fastParseSingleTurn movement verbs (return/hurry/duck), whole-group companion rule,
                                    // outdoors/indoors back-inside transition rule, CaseBoard verifiers, and 3rd-person pull cleanup.
                                    if let mensah61 = halcyon58.cast.first(where: { $0.name == "Lieutenant Commander Kofi Mensah" }),
                                       let voice61 = halcyon58.cast.first(where: { $0.name == "Ship's Voice" }) {
                                        check(Cards.surname(mensah61.name) == "Mensah"
                                              && Cards.mentions(mensah61, in: "Patch Mensah through, Vesper.")
                                              && Cards.surname(voice61.name).isEmpty
                                              && !Cards.mentions(voice61, in: "Her voice was steady."),
                                              "Cards.surname & Cards.mentions must match officer surnames like Mensah without false-matching Ship's Voice")
                                    }
                                    let beatrice61 = LoreEntry(name: "Beatrice Pendleton", kind: .person, desc: "Curio shopkeeper", role: "shopkeeper")
                                    check(!Cards.mentions(beatrice61, in: "It is a foggy afternoon inside Pendleton's Curiosities.")
                                          && Cards.mentions(beatrice61, in: "Ask Pendleton about the brass compass."),
                                          "Cards.mentions must ignore possessive shop names like 'Pendleton's Curiosities' while matching direct surname mentions")
                                    if let orbit61 = PrebuiltWorlds.adventure(for: CuratedExperiences.quietOrbit, player: pBlank35),
                                       let engPole61 = orbit61.caseBoard?.clue(id: "tractor_flare") {
                                        let askOnArrive61 = StoryEngine.isDepartureOnlyOnArrival(
                                            arrivedNow: true,
                                            pole: engPole61,
                                            input: "*I head down to Engineering Deck* \"How can we steady the glider without lighting up the sky?\"",
                                            parts: (did: "I head down to Engineering Deck", said: "How can we steady the glider without lighting up the sky?"),
                                            inspectedObjects: [],
                                            adventure: orbit61
                                        )
                                        check(!askOnArrive61,
                                              "isDepartureOnlyOnArrival must allow direct face-to-face arrival questions without a travel cue (b4 Turn 2)")
                                    }
                                    check(TurnRouter.fastParseSingleTurn("I return to the Mission Control Trench and key the Flight loop. CAPCOM, FIDO, EECOM, Surgeon—we are GO for the burn!") == nil
                                          && TurnRouter.fastParseSingleTurn("I hurry back up to Snag Trench Fire-Bay with the corrected bearing. Fire two green Very flares now!") == nil,
                                          "fastParseSingleTurn must escalate multi-sentence return/hurry action+command turns to AI instead of swallowing as speech (b6/b7)")
                                    let groupComp61 = StoryEngine.companionPrompt(
                                        currentLocation: "The Bridge",
                                        destination: "Galley",
                                        input: "*I head to the galley* \"All right, everyone, to the galley, let's go have drinks! That's an order.\"",
                                        presentCards: [
                                            LoreEntry(name: "Commander Tala Reyes", kind: .person, desc: "", role: "First Officer"),
                                            LoreEntry(name: "Helmsman Oren Pike", kind: .person, desc: "", role: "Helmsman")
                                        ],
                                        engagedNames: ["Commander Tala Reyes"]
                                    )
                                    check(groupComp61.contains("WHOLE GROUP / EVERYONE ORDER") && groupComp61.contains(#"NEVER return [] for "everyone""#),
                                          "companionPrompt must explicitly include all present people on whole-group 'everyone' orders (b3)")
                                    if var outAdv61 = PrebuiltWorlds.adventure(for: CuratedExperiences.victorianLondon, player: pBlank35) {
                                        let street61 = Room(name: "Great Russell Street", type: "street", width: 10, depth: 8)
                                        outAdv61.rooms.append(street61)
                                        outAdv61.roomID = street61.id
                                        outAdv61.location = street61.name
                                        let trPrompt61 = StoryEngine.sceneTransitionPrompt(
                                            in: outAdv61,
                                            input: "*I head back inside* \"Tell me more about where you grew up\"",
                                            parts: (did: "I head back inside", said: "Tell me more about where you grew up"),
                                            peopleHereLine: "(nobody)",
                                            visitedLine: "Pendleton's Curiosities (direct exit · previous room · where you started)",
                                            recentGM: ""
                                        )
                                        check(trPrompt61.contains("CURRENT SCENE: Great Russell Street (outdoors)")
                                              && trPrompt61.contains("heading back inside when CURRENT SCENE is `(outdoors)`"),
                                              "sceneTransitionPrompt must tag outdoor rooms as (outdoors) and steer 'head back inside' to return (b15)")
                                    }
                                    let resPrompt61 = CaseBoard.verifyResolutionPrompt(
                                        objective: CuratedExperiences.warlencourtBoard.objective,
                                        reply: "Two green Very flares arc into the mist and Harrison's lads scramble over the sandbags into safety.",
                                        partialExecution: false,
                                        finaleHint: CuratedExperiences.warlencourtBoard.finalePrompt
                                    )
                                    check(resPrompt61.contains("EXPECTED FINAL CLIMAX:") && resPrompt61.contains("ALREADY completed in earlier turns"),
                                          "verifyResolutionPrompt must include EXPECTED FINAL CLIMAX and ignore earlier completed setup steps (b7)")
                                    if let hbPole61 = CuratedExperiences.firstLightHalcyonBoard.clue(id: "pole_2") {
                                        let deliv61 = CaseBoard.verifyDeliveryPrompt(clue: hbPole61, reply: "The core blooms blue and Kofi admits his uncertainty about Vesper.")
                                        check(deliv61.contains("Do NOT require a technical scan result"),
                                              "verifyDeliveryPrompt must accept narrative/character beats without requiring a technical scan result (b16)")
                                    }
                                    check(CuratedExperiences.tranquilityLoopBoard.clue(id: "amp_margin")?.pull.hasPrefix("Ray ") == false
                                          && CuratedExperiences.warlencourtBoard.clue(id: "missing_patrol")?.pull.hasPrefix("Captain Halstead ") == false
                                          && CuratedExperiences.warlencourtBoard.clue(id: "crater_signal")?.pull.hasPrefix("Alfie ") == false,
                                          "Curated pole pulls must never open with the speaker's own name in 3rd person (b25)")

                                    // v62: Single-box co-travel retention (b2), Halcyon finale motto confirmation (b1),
                                    // verifyDeliveryPrompt paraphrase tolerance (b24), and 'Other' placeholder room rejection (b20).
                                    let intentP62 = TurnRouter.singleTurnIntentPrompt(
                                        in: halcyon58,
                                        input: "I head down to the galley and order a scotch on the rocks. My commanding officer joins me. Drinks are on me, Commander.",
                                        lastReply: ""
                                    )
                                    check(intentP62.contains("NEVER drop companion/co-travel phrases")
                                          && intentP62.contains("My commanding officer joins me"),
                                          "singleTurnIntentPrompt must preserve co-travel phrases and secondary physical actions in did (b2)")
                                    check(CuratedExperiences.firstLightHalcyonBoard.finalePrompt.contains("NEVER re-ask what words to carry")
                                          && CuratedExperiences.firstLightHalcyonBoard.finalePrompt.contains("Confirm the chosen motto aloud"),
                                          "Halcyon finalePrompt must confirm the player's chosen motto aloud instead of re-asking (b1)")
                                    if let blankLine62 = CuratedExperiences.firstLightHalcyonBoard.clue(id: "pole_1") {
                                        let deliv62 = CaseBoard.verifyDeliveryPrompt(clue: blankLine62, reply: "Vesper explains the motto is chosen at the end of the tour and she learned the crew's names.")
                                        check(deliv62.contains("conveys the gist") && deliv62.contains("slight number slip"),
                                              "verifyDeliveryPrompt must accept paraphrased reveals and slight number variations (b24)")
                                    }
                                    let otherJunk62 = StoryEngine.parseSceneTransition(
                                        #"{"why":"Player wants a change of scenery.","move":"new","place":"Other","type":"other","indoors":"yes","with_you":[],"together":"no"}"#,
                                        currentLocation: "The Hidden Speakeasy",
                                        visitedPlaces: [],
                                        presentPeople: ["Walter Pruitt"]
                                    )
                                    check(otherJunk62?.mode == .stay,
                                          "parseSceneTransition must reject vague placeholder room 'Other' and stay in current room (b20): \(String(describing: otherJunk62))")

                                    // v63: Action-order pole gating (Halcyon pole_2 status check), DISCOVERY UNLOCKED
                                    // anti-stage-direction recitation, companion whereabouts.at sync, and Dictation audio format guard.
                                    if let hbPole63 = CuratedExperiences.firstLightHalcyonBoard.clue(id: "pole_2"),
                                       let blankPole63 = CuratedExperiences.firstLightHalcyonBoard.clue(id: "pole_1"),
                                       let sensorPole63 = CuratedExperiences.quietOrbitBoard.clue(id: "pilot_motive"),
                                       let bridgePole63 = CuratedExperiences.quietOrbitBoard.clue(id: "orbital_decay") {
                                        check(CaseBoard.isActionOrderTrigger(hbPole63.trigger),
                                              "Halcyon pole_2 ('Order the first full-power intermix...') must classify as an action-order trigger")
                                        check(!CaseBoard.isActionOrderTrigger(sensorPole63.trigger)
                                              && !CaseBoard.isActionOrderTrigger(bridgePole63.trigger),
                                              "Inquiry-capable poles (pilot_motive, orbital_decay) must NOT classify as order-only triggers")
                                        check(!hbPole63.matchesObjectInspection(in: "I look at the star-drive core.", inspectedObjects: ["star-drive core"]),
                                              "Action-order person pole (Halcyon pole_2) must NOT auto-fire on passive core/display inspection")
                                        let hbCollab63 = CaseBoard.collaborationPrompt(
                                            clue: hbPole63,
                                            partner: "Lieutenant Commander Kofi Mensah",
                                            input: "Sure tell me what stable right now",
                                            alreadyHooked: true
                                        )
                                        check(hbCollab63.contains("asking for a status readout")
                                              && !hbCollab63.contains("situation/options/plan"),
                                              "Action-order collaborationPrompt must reject routine status checks instead of treating them as triggers")
                                        let hbBrief63 = CuratedExperiences.firstLightHalcyonBoard.briefingLines(
                                            in: halcyon58,
                                            partner: "Lieutenant Commander Kofi Mensah",
                                            room: "Main Engineering",
                                            newlyUnlocked: [hbPole63]
                                        ).joined(separator: "\n")
                                        check(hbBrief63.contains("DISCOVERY UNLOCKED")
                                              && hbBrief63.contains("NEVER have a character recite stage directions")
                                              && hbBrief63.contains("NEVER stall")
                                              && !hbBrief63.contains("state ALL of these concrete facts aloud in spoken quotes"),
                                              "Person DISCOVERY UNLOCKED briefing must separate narrated events from spoken dialogue")
                                        let objBrief63 = CuratedExperiences.firstLightHalcyonBoard.briefingLines(
                                            in: halcyon58,
                                            partner: "Commander Vesper Hale",
                                            room: "Main Bridge",
                                            newlyUnlocked: [blankPole63]
                                        ).joined(separator: "\n")
                                        check(objBrief63.contains("DISCOVERY UNLOCKED")
                                              && objBrief63.contains("NEVER have a character recite stage directions"),
                                              "Object DISCOVERY UNLOCKED briefing must forbid reciting stage directions verbatim in quotes")
                                    }
                                    var staleAdv63 = halcyon58
                                    staleAdv63.location = "Main Engineering"
                                    if let vi = staleAdv63.whereabouts.firstIndex(where: { $0.name == "Commander Vesper Hale" }) {
                                        staleAdv63.whereabouts[vi].here = true
                                        staleAdv63.whereabouts[vi].place = .inRoom("Main Engineering")
                                        staleAdv63.whereabouts[vi].at = "in Main Bridge"
                                    }
                                    if let si = staleAdv63.whereabouts.firstIndex(where: { $0.name == "Ensign Seta Liri" }) {
                                        staleAdv63.whereabouts[si].here = true
                                        staleAdv63.whereabouts[si].place = .inRoom("Main Engineering")
                                        staleAdv63.whereabouts[si].at = "on the port console stool"
                                    }
                                    StoryEngine.syncStaleWhereaboutAt(&staleAdv63)
                                    let vesperAt63 = staleAdv63.whereabouts.first(where: { $0.name == "Commander Vesper Hale" })?.at ?? ""
                                    let setaAt63 = staleAdv63.whereabouts.first(where: { $0.name == "Ensign Seta Liri" })?.at ?? ""
                                    check(vesperAt63 == "in Main Engineering" && setaAt63 == "on the port console stool",
                                          "syncStaleWhereaboutAt must fix stale previous-room labels without clobbering local seating: vesper=\(vesperAt63), seta=\(setaAt63)")
                                    check(!Dictation.isUsableInputFormat(sampleRate: 0, channelCount: 1)
                                          && !Dictation.isUsableInputFormat(sampleRate: 48_000, channelCount: 0)
                                          && Dictation.isUsableInputFormat(sampleRate: 48_000, channelCount: 1),
                                          "Dictation.isUsableInputFormat must reject 0 Hz / 0 channel formats before installTap")

                                    // v64: Task generation ownership & rollback safety (prevent zombie cancelled tasks from
                                    // clearing busy on a newer build or overwriting a different story like Quiet Orbit → Halcyon),
                                    // gentle physical single-box escalation, and truncated Gemini JSON salvage cleanup.
                                    let storyA64 = UUID()
                                    let storyB64 = UUID()
                                    check(StoryEngine.taskStillOwnsEngine(taskGen: 7, currentGen: 7)
                                          && !StoryEngine.taskStillOwnsEngine(taskGen: 6, currentGen: 7),
                                          "taskStillOwnsEngine must reject stale/cancelled task generations")
                                    check(!StoryEngine.canRollbackAdventure(snapshotID: storyA64, currentAdventureID: storyB64, taskGen: 1, currentGen: 2, hasActiveTask: true)
                                          && !StoryEngine.canRollbackAdventure(snapshotID: storyA64, currentAdventureID: nil, taskGen: 1, currentGen: 2, hasActiveTask: false)
                                          && !StoryEngine.canRollbackAdventure(snapshotID: storyA64, currentAdventureID: storyA64, taskGen: 1, currentGen: 3, hasActiveTask: true)
                                          && StoryEngine.canRollbackAdventure(snapshotID: storyA64, currentAdventureID: storyA64, taskGen: 1, currentGen: 2, hasActiveTask: false)
                                          && StoryEngine.canRollbackAdventure(snapshotID: storyA64, currentAdventureID: storyA64, taskGen: 2, currentGen: 2, hasActiveTask: true),
                                          "canRollbackAdventure must block cross-story, closed-story, and superseded-task rollbacks while allowing idle same-story stop rollback")
                                    check(TurnRouter.fastParseSingleTurn("I offer Vesper a warm, understanding smile at her midnight patrol of the corridors, resting a hand briefly on the back of the empty captain's chair before looking back to her. Walking every station alone in the dark shows just how deeply you already carry this ship in your heart, Commander.") == nil
                                          && TurnRouter.fastParseSingleTurn("I trace a finger lightly along the cold edge of the ops console as I consider her question. To be honest, Vesper, it's not the machinery that weighs on me.") == nil,
                                          "fastParseSingleTurn must escalate multi-sentence gentle physical narration + speech turns to AI instead of swallowing as pure speech (b2 t2/t3)")
                                    let fpPureChat64 = TurnRouter.fastParseSingleTurn("I think we should trust the crew. Everything feels steady tonight.")
                                    check(fpPureChat64?.did == "" && fpPureChat64?.said == "I think we should trust the crew. Everything feels steady tonight.",
                                          "fastParseSingleTurn must still fast-path pure multi-sentence conversational speech in 0ms")
                                    let truncMove64 = GeminiJudge.parseAutonomousMove("{\"quality\":\"good\",\"reason\":\"\",\"abort_story\":false,\"do\":\"\",\"say\":\"I nod slowly at Vesper. The only thing is")
                                    let cleanMove64 = GeminiJudge.parseAutonomousMove("{\"quality\":\"good\",\"reason\":\"\",\"abort_story\":false,\"do\":\"\",\"say\":\"okay yeah sounds good\"}")
                                    check(truncMove64?.said == "I nod slowly at Vesper."
                                          && cleanMove64?.said == "okay yeah sounds good",
                                          "parseAutonomousMove must trim incomplete dangling tails only on salvaged truncated JSON (b2 t14)")
                                    check(GeminiJudge.PlaytestPersona.deepExplorer.directive.contains("OTHER ROOMS"),
                                          "Deep Explorer directive must encourage moving on to OTHER ROOMS after lingering (b2)")
                                }
                            }
                        }
                    }
                }
            }
        }

        count = n
        failures = bad
        for b in bad { print("ReadChecks failed: " + b) }
    }
}
