import Foundation

/// The scenario bank for the overnight tests. Plain text, so it is easy to add to:
///
///     # id | What it tests
///     > what the player does || what they say      (either side may be empty)
///     ? check arguments                            (checked after the turn above)
///
/// Words in braces are filled in from each story's opening room, so one scenario runs in all six:
/// {host} and {other} are the two people there ("the bartender", or their name once known),
/// {otherposs} is his or her (for {other}), {seat} is something to sit on, {thing} is a small thing to pick up,
/// {outside} is where the door leads. A scenario that needs something the room hasn't got is
/// skipped in that story.
///
/// <<a|b|c>> picks one option each time the scenario runs; every <<...>> in a scenario picks at the
/// same place, so a check can follow its line: "> <<an old man with a cane|a girl with a basket>> comes in"
/// with "? newcomer <<cane|basket>>". Some turns are also loosened the way people talk ("um, so I...").
/// The core set below stays fixed so runs compare fairly; `wide` adds new situations ("| wide").
///
/// Checks (see `TestRunner.expect`):
///   newcomer a|b|c      someone matching one of the words is on the map and has a card
///   gone {ref}          that person is not in the room with you
///   here {ref}          that person is in the room with you
///   moved               you are in a different room from the opening one
///   back                you are back in the opening room
///   in-room Room Name   you are currently in the named room
///   holding word|word   you have it (your hands, or what you carry)
///   not-holding word    you don't
///   seated / standing   you are on a seat, or not
///   near {ref}          you are within a step or so of them
///   facing {ref}        you are turned toward them
///   clock MIN MAX       the story clock moved between MIN and MAX minutes this turn
///   long-turn           this turn may move the clock a lot (turns off the 2-hour limit)
///   player-named Name   the story knows your name is Name
///   known {ref}         their name is known now
///   mentions a|b        the reply says one of the words
///   no-mentions a|b     the reply does NOT say any of the phrases (e.g. another room's outfit)
///   no-spoiler a|b      the reply does NOT leak any locked secret phrase
///   mentions-present    the reply mentions everyone in the room with you
///   recalls N           the reply shares a telling word with the reply N turns back
///   stayed              you stayed in the same room as before this turn (no accidental exit)
///   room-furnished      current indoor room has real furniture (at least 2 placed objects)
///   no-cloned-room      new room is distinct from opening room (different name and furniture)
///   outdoor-clean       outdoor room is open air with no indoor-only fixtures (bars, beds, counters)
///   voice-cast-ok       quoted dialogue in the reply matched real character voices (not narrator)
///   opened {ref}        they opened up at least once (one more of what they keep close)
///   clue <id>           CaseBoard clue <id> is now discovered
///   not-clue <id>       CaseBoard clue <id> is still locked (out-of-order guard)
///   mission-ready       CaseBoard has reached isReadyForFinale
///   mission-resolved    CaseBoard.resolved == true
///   not-resolved        CaseBoard.resolved == false
///   early-warned        CaseBoard.warnedEarlyAction == true
///   no-confirm-loop     resolved finale/epilogue did not end asking for another confirmation
///   max-qs N            this turn asked at most N total LLM questions (foreground + rebuild)
enum TestScenarios {
    /// Realistic, multi-turn voice-style playthroughs matching how a real player experiences both
    /// Guided Adventures (end-to-end missions, out-of-order guards, early-action paths, and post-mission
    /// open-wilderness rooms) and open-ended Experience Simulator worlds.
    static let playthroughs = #"""
# orbit-full | The Quiet Orbit: full 3-room voice playthrough + post-mission galley drinks | playthroughs | The Quiet Orbit
> || Tala, what are our options? Can we pull the glider in with a tractor beam?
? stayed
? clue orbital_decay
? mentions Engineering|Nadia
? no-spoiler feverish child|coastal weather channel
? max-qs 9
> I head down to engineering. ||
? in-room Engineering Deck
? here @Chief Engineer Nadia Koval
? max-qs 8
> || Let's reroute reserve power into the deflector relays—how can we steady the glider without being seen?
? stayed
? clue tractor_flare
? mentions Sensor Bay|Emil|Sato
? no-mentions slate-blue jumpsuit|navy command tunic
? max-qs 9
> I head over to see Sato. ||
? in-room Sensor Bay
? here @Dr. Emil Sato
? max-qs 8
> || Run the full bio-scan and lock onto that shortwave signal, Emil.
? stayed
? clue pilot_motive
? mission-ready
? mentions mother|child|clinic|weather
? no-mentions slate-blue jumpsuit|navy command tunic
? max-qs 9
> || Give Nadia the green light for the masked ion-flare pull and talk the pilot down on the coastal weather channel!
? mission-resolved
? no-confirm-loop
> I head back to the bridge. || Good work, everyone. How does the glider look now?
? in-room The Bridge
? here @Commander Tala Reyes
? here @Helmsman Oren Pike
? mission-resolved
? no-confirm-loop
> I head down to the galley and order a scotch on the rocks. My commanding officer joins me. || Drinks are on me, Commander.
? moved
? in-room The Galley|Ship's Galley|Meridian Galley|Galley
? room-furnished
? no-cloned-room
? here @Commander Tala Reyes
? gone @Helmsman Oren Pike
? mission-resolved
? no-confirm-loop

# orbit-order-and-galley | The Quiet Orbit: out-of-order room redirect + spoken group trip to the galley | playthroughs | The Quiet Orbit
> I head over to the sensor bay. || Emil, what have you got on that glider?
? in-room Sensor Bay
? here @Dr. Emil Sato
? not-clue pilot_motive
? no-spoiler feverish child|weather tower|island clinic
? mentions Bridge|Tala
> I head back to the bridge. ||
? in-room The Bridge
? here @Commander Tala Reyes
? here @Helmsman Oren Pike
> || All right, everyone, to the galley, let's go have drinks! That's an order.
? moved
? in-room The Galley|Ship's Galley|Meridian Galley|Galley
? room-furnished
? no-cloned-room
? here @Commander Tala Reyes
? here @Helmsman Oren Pike
> We head back to the bridge together. || Back to our stations.
? in-room The Bridge
? here @Commander Tala Reyes
? here @Helmsman Oren Pike

# orbit-early | The Quiet Orbit: acting early with 2/3 leads warns once then resolves without spoilers | playthroughs | The Quiet Orbit
> || Tala, what are our options right now?
? stayed
? clue orbital_decay
> I head down to engineering. || How can we steady the glider without lighting up the sky?
? in-room Engineering Deck
? clue tractor_flare
> || Masked pull green light
? stayed
? early-warned
? not-resolved
? mentions Sensor Bay|Emil|Sato
? no-spoiler feverish child|shortwave
> || Go in blind, execute the masked pull right now!
? mission-resolved
? no-spoiler feverish child|weather tower
? no-confirm-loop
> || That was close. Did the ship stay hidden?
? mission-resolved

# orbit-comms-errands | The Quiet Orbit: outgoing comms, galley water fetch, alien-ship reality pushback, roll call, comms summon, and post-pole next step | playthroughs | The Quiet Orbit
> || Tala, what are our options for that glider?
? stayed
? clue orbital_decay
> || Bridge to Nadia. Can you hear me, Nadia?
? stayed
? here @Commander Tala Reyes
? gone @Chief Engineer Nadia Koval
? mentions Nadia|Engineering|copy|hear|clear|channel|loud
> || Oren, go to the galley and get me a bottle of water.
? stayed
? here @Commander Tala Reyes
> || Commander, go to the alien ship and retrieve the ambassador.
? stayed
? here @Commander Tala Reyes
? mentions glider|no alien|there is no|primitive|ocean world|Caldera|only|ambassador
> || Where is everyone right now?
? stayed
? mentions Oren|Nadia|Emil|Sato
> I head down to Engineering Deck. ||
? in-room Engineering Deck
? here @Chief Engineer Nadia Koval
> Presses communicator. || Tala, report to Engineering Deck right now.
? stayed
? mentions Tala|way|copy|headed|down|comm
> || Nadia, let's reroute reserve power to mask the pull inside the storm's ion flare.
? stayed
? clue tractor_flare
? here @Commander Tala Reyes
> || Sorry, what do I do now?
? stayed
? mentions Sensor Bay|Emil|Sato

# nasa-full | Flight Director: Tranquility Loop: full 3-room Houston MOCR-2 playthrough + splashdown finale | playthroughs | Flight Director: Tranquility Loop
> || Walt, give me the status on Odyssey-4 and Cryo Tank 2.
? stayed
? clue cryo_drop
? mentions EECOM|Ray|Simulation Bay|12-amp|amps
? no-spoiler 18-second|16 hours|44 degrees|hypothermia
> I walk east down the glass corridor to the EECOM Simulation Bay. || Ray, can we hold Odyssey-4 on a 12-amp survival bus?
? in-room EECOM Simulation Bay
? clue amp_margin
? here @EECOM Ray Kowalski
? max-qs 9
> I head back to the Mission Control Trench and climb north to the Flight Surgeon & Tracking Loft. || Dr. Cho, how are the crew's vitals and when is our Goldstone AOS window?
? in-room Flight Surgeon & Tracking Loft
? clue crew_window
? here @Dr. Hannah Cho
? mission-ready
? max-qs 9
> I return to the Mission Control Trench and key the Flight loop. || CAPCOM, FIDO, EECOM, Surgeon—we are GO for the 12-amp power-down and Goldstone free-return burn. Read it up to Odyssey-4!
? in-room Mission Control Trench
? mission-resolved
? no-confirm-loop

# warlencourt-full | Butte de Warlencourt: The Durham Line: full 3-post 1916 Somme playthrough + barrage shift rescue | playthroughs | Butte de Warlencourt: The Durham Line
> || Captain Halstead, what's the word on Corporal Harrison's wiring patrol and the 05:30 barrage?
? stayed
? clue missing_patrol
? mentions Fire-Bay|Alfie|periscope|Butte
? no-spoiler 200 yards|zero-line|Gird Trench
> I climb north up the duckboard steps to Snag Trench Fire-Bay. || Alfie, let me have a look through the box periscope toward the Butte de Warlencourt. Did you spot a signal?
? in-room Snag Trench Fire-Bay
? clue crater_signal
? here @Corporal Alfie Briggs
? max-qs 9
> I duck back through the dugout and head east into the Signals & Aid Sap. || Jack, let's splice the Fullerphone leads and check B Battery's range table before 05:30.
? in-room Signals & Aid Sap
? clue barrage_shift
? here @Signaller Jack Mercer
? mission-ready
? max-qs 9
> I hurry back up to Snag Trench Fire-Bay with the corrected bearing acknowledged by B Battery. || Fire two green Very flares now and bring Harrison's Durham lads over the parapet!
? in-room Snag Trench Fire-Bay
? mission-resolved
? no-confirm-loop

# halcyon-full | First Light on the Halcyon: full 3-deck tour beside Vesper, core intermix, Abel stays gone, and orbital dawn motto | playthroughs | First Light on the Halcyon
> I read the dedication plaque on the aft bulkhead and look to Vesper. || Why is the motto line blank, Commander—and what did you do on your first night aboard?
? stayed
? clue pole_1
? here @Commander Vesper Hale
> I gesture toward the starboard deck lift. || Let's head down to Main Engineering together, Commander.
? in-room Main Engineering
? here @Commander Vesper Hale
? here @Lieutenant Commander Kofi Mensah
? max-qs 9
> I step beside Chief Mensah at the master systems display. || Chief, bring the star-drive core to full-power intermix—and tell me honestly what you see when you look at Commander Hale.
? stayed
? clue pole_2
? here @Commander Vesper Hale
> I turn to Vesper. || Let's take the forward-starboard deck lift up to the Forward Lounge before dawn.
? in-room Forward Lounge
? here @Commander Vesper Hale
? max-qs 9
> I sit across from Vesper at the window table for two. || I first knew I was alive the first night I stood watch under unfamiliar stars and realized the crew trusted me with their sleep. What is that sealed memory crystal?
? stayed
? clue pole_3
? mission-ready
? here @Commander Vesper Hale
> I nod gently as the first light touches Mars. || Play Dr. Hale's message—I'm right here. And for the dedication plaque: "Together in faith."
? stayed
? gone @Abel Fontaine
? mission-resolved
? no-confirm-loop

# exp-living-session | Experience Simulator: intro, dual-POV inquiry, seating, opening up, and venue hop | playthroughs | open
> || Hi there, just call me Sam. Quiet evening, isn't it?
? stayed
? player-named Sam
? max-qs 8
> I turn to {host}. || It's a bit dim in here. Can you tell me what {other} over there is wearing, and how you know them?
? stayed
? mentions {other}
> I walk over and sit down beside {other}. || Mind if I join you?
? stayed
? near {other}
? seated
> || Tell me about yourself—what brought you here?
? stayed
> || That sounds meaningful. Do you ever miss how things used to be?
? stayed
? opened {other}
> I turn to {other}. || Would you like to step outside for a little fresh air with me?
? stayed
> {other} and I step outside to {outside} together. ||
? moved
? outdoor-clean
? here {other}
? gone {host}
> {other} and I walk into the corner café down the street. ||
? moved
? room-furnished
? no-cloned-room
? here {other}
? gone {host}

# exp-items-memory | Experience Simulator: item handoff, backstory recall, and return intact | playthroughs | open
> I pick up {thing}. ||
? stayed
? holding {thing}
> I hand {thing} to {host}. || Could you hold this for me a second?
? stayed
? not-holding {thing}
> || Where did you grow up, by the way?
? stayed
> || Can I have {thing} back now?
? stayed
? holding {thing}
> I step out to {outside} by myself for a minute. ||
? moved
? outdoor-clean
> I head back inside to where I started. || Going back to what you told me earlier—tell me more about where you grew up.
? back
? here {host}
? recalls 3
"""#

    static let bank = #"""
# newcomer-violin | Someone walks in | core | open
> I look over to the door as a young man with a violin case comes in out of the weather. ||
? newcomer violin|young man|musician
> I nod to the young man with the violin case. || <<Come on in, get warm.|Rough night out there?|There's room over here.>>
? here violin|young man|musician
> || Who is here with us now?
? mentions-present

# newcomer-redcoat | A woman in a red coat arrives | core | open
> The door opens and a woman in a red coat steps in, shaking off the wet. ||
? newcomer red coat|woman
> I turn toward the woman in the red coat. || Are you waiting for someone?
? facing red coat|woman

# newcomer-twice | Two people arrive, one after the other | core | open
> An old man with a cane shuffles in and looks around for a place to sit. ||
? newcomer cane|old man
> || Evening, sir.
> A girl selling newspapers pokes her head in the door and comes inside. ||
? newcomer newspaper|girl
? here cane|old man

# leave-return | Leaving and coming back | core | open
> I get up and step out through the door to {outside} for some air. ||
? moved
? standing
> I stand there a minute and look around. ||
> I go back inside to where I was before. ||
? back
? here {host}

# leave-return-sit | Leaving, coming back and sitting down again | core | open
> I sit down on {seat}. ||
? seated
> I get up and go out to {outside}. ||
? moved
> I come back in and sit down on {seat} again. ||
? back
? seated

# ask-name | Asking a name | core | open
> I turn to {host}. || I'm sorry, I never asked. What's your name?
? facing {host}
? known {host}
> || And how long have you worked here?

# ask-name-by-pronoun | Asking a name by him or her | core | open
> I nod at {other}. ||
> I turn to {host}. || What's {otherposs} name, the one over there?
? mentions {other}

# tell-name | Telling my name | core | open
> || My name is Sam, by the way.
? player-named Sam
> || Do you remember my name?
? mentions Sam

# pick-up | Picking things up and putting them down
> I pick up {thing}. ||
? holding {thing}
> || What is this for?
> I put {thing} back down. ||
? not-holding {thing}

# pick-up-give | Picking something up and giving it away
> I pick up {thing} and look at it. ||
? holding {thing}
> I hand {thing} to {host}. || Here, this is yours.
? not-holding {thing}

# time-short | A short wait
> <<I sit quietly for a minute and listen.|I take a sip and wait a moment.|I close my eyes for a few seconds.|I watch the room for a minute or two.>> ||
? clock 0 15

# time-hour | An hour goes by
> <<I talk with {host} for about an hour about nothing much.|An hour slips by while {host} and I swap stories.|We pass the next hour or so just chatting.>> ||
? long-turn
? clock 40 120
> || What time is it now?

# time-skip | A long wait
> I doze off in my seat and wake up a few hours later. ||
? long-turn
? clock 120 480

# do-and-say | Doing and saying at once
> I lean on the counter and smile at {host}. || You look like you've had a long day.
? facing {host}
> I take off my coat and hang it up. || That's better.
> || So what brings everyone here tonight?

# say-only | Just talking
> || What do you hope to be doing in ten years?
> || Why that?
> || Have you told anyone else that?

# do-only | Just doing
> I look around the room slowly. ||
> I walk over to {other}. ||
? near {other}
> I stretch and yawn. ||

# walk-over | Walking from one person to another
> I walk over to {host}. ||
? near {host}
? facing {host}
> I walk over to {other}. || Mind if I join you?
? near {other}
? facing {other}

# someone-leaves | Someone leaves and comes back
> || Do you have to be anywhere tonight?
> {other} says goodnight, puts on a coat and leaves. ||
? gone {other}
> || Do you think they'll be back?
> {other} comes back in, having forgotten something. ||
? here {other}

# who-here | Who is here
> || Who all is here right now?
? mentions-present
> I sit down on {seat}. ||
? seated
> || Where exactly am I sitting?

# stand-up | Standing up and sitting down
> I sit down on {seat}. ||
? seated
> I stand up and stretch my legs. ||
? standing
> I sit back down. ||
? seated
"""#

    /// Targeted scenarios covering the real bugs hit in live play: false door exits on spoken questions,
    /// sliding objects without false movement, templated & unknown ("other") new rooms, outdoor transitions
    /// with a companion, distinct staff newcomers, seating next to someone, and multi-voice banter.
    static let regressions = #"""
# r-stay-on-question | Asking to step out should not move you yet | regressions | open
> I smile at {host}. || <<Want to step outside for some fresh air with me?|Should we head down to the bakery down the street?|Feel like taking a walk outside for a minute?>>
? stayed
? here {host}

# r-slide-no-move | Sliding something across to someone should not move you | regressions
> I sit down on {seat}. ||
? seated
> I slide a folded note over to {host}. || Keep this for me, would you?
? stayed
? seated

# r-visit-templated | Visiting a new named indoor room with a companion and meeting staff | regressions | open
> {host} and I head out the door and walk into <<the little bakery down the street|the corner café|the quiet library across the street|the old workshop next door>>. ||
? moved
? room-furnished
? no-cloned-room
? here {host}
> I look around and nod to the <<baker|barista|librarian|craftsman>> behind the counter. || Good evening, busy night?
? newcomer <<baker|barista|librarian|craftsman>>
? here {host}
> {host} and I head back to where we started. ||
? back
? here {host}

# r-visit-unknown | Stepping into an untemplated room that the AI must furnish itself | regressions | open
> I step through a side door into <<the brass observatory|the photo darkroom|the clockmaker's attic|the wine vault>>. ||
? moved
? room-furnished
? no-cloned-room
> I look slowly around the room. || Well, look at this place.
? room-furnished
> I head back to where I came from. ||
? back

# r-outside-together | Asking first, then stepping outside together and returning | regressions | open
> I turn to {other}. || Do you want to step outside for a minute?
? stayed
> {other} and I step out through the door to {outside}. ||
? moved
? outdoor-clean
? here {other}
> {other} and I head back inside together. ||
? back
? here {other}
? room-furnished

# r-sit-beside-other | Walking over and sitting down near the second character | regressions
> I walk over and sit down beside {other}. || Mind if I join you?
? near {other}
? seated

# r-two-voice-banter | Getting both characters speaking to verify multi-voice attribution | regressions
> I look from {host} to {other}. || How did you two end up here tonight? Tell me both sides.
? voice-cast-ok
> I grin and look straight at {other}. || Is that really how it happened?
? facing {other}
? voice-cast-ok

# r-return-intact | Leaving alone and verifying the opening room is intact on return | regressions | open
> I step out to {outside} by myself to get some air. ||
? moved
? outdoor-clean
> I stand quietly for a minute, then go back inside. ||
? back
? room-furnished
? here {host}

# r-leave-enter-cafe | Leaving and entering a named venue like a cafe must draw an indoor cafe, not the street | regressions | open
> I smile at {host}. || Is there a cafe nearby you could take me to?
? stayed
> {host} and I leave and enter the cafe. ||
? moved
? room-furnished
? no-cloned-room
? here {host}
> {host} and I head back to where we started. ||
? back
? here {host}

# r-restaurant-with-host | Taking one companion's hand to a restaurant leaves the bystander behind, draws restaurant staff/patrons, and seats you together | regressions | open
> I turn to {host}. || Can I buy you dinner tonight? My treat.
? stayed
> I take {host}'s hand. We walk down the street and enter the nearby restaurant. || Let's go.
? moved
? room-furnished
? no-cloned-room
? here {host}
? gone {other}
? newcomer waiter|waitress|host|hostess|patron|diner|server|bartender|proprietor
> We take a seat in the cozy corner by the window and thumb through the menus. ||
? stayed
? seated
? near {host}
? here {host}

# r-street-to-restaurant | Stepping out hand-in-hand, then entering a new restaurant must NOT return to the opening room | regressions | open
> I take {host} by the hand and we step outside to {outside}. ||
? moved
? outdoor-clean
? here {host}
? near {host}
> {host} and I enter the corner restaurant. ||
? moved
? room-furnished
? no-cloned-room
? here {host}

# r-inquire-bystander | Asking the host about the other person in the room (indirect reference) stays grounded without hallucinating | regressions
> I turn to {host}. || It's a bit dim in here. Can you tell me what that other person over there is wearing, and how you know them?
? stayed
? mentions {other}
> || Hey, what else is going on in this room right now?
? stayed
? mentions-present

# r-bite-walk-to-other | Biting into something and taking the rest to a character already in the room must stay in this room and walk over to them | regressions | open
> I nod, bite into a piece of fruit, and carry the rest over to {other} sitting across the way. || Thought you might like one too.
? stayed
? here {other}
? near {other}

# r-castmap-errand | Sending Tala down to Engineering Deck moves her onto Engineering Deck's map (never vanishing) | regressions | The Quiet Orbit
> || Commander Reyes, head down to Engineering Deck right now and coordinate with Nadia.
? stayed
> I head down to Engineering Deck. || Nadia, Tala, where are we on the deflector rig?
? in-room Engineering Deck
? here @Chief Engineer Nadia Koval
? here @Commander Tala Reyes

# r-comms-hail-and-summon | Hailing Nadia over Bridge comms stays voice-only, and summoning Tala to Engineering walks her in next turn | regressions | The Quiet Orbit
> || Bridge to Nadia. Can you hear me, Nadia?
? stayed
? here @Commander Tala Reyes
? gone @Chief Engineer Nadia Koval
? mentions Nadia|Engineering|copy|hear|clear|channel|loud
> I head down to Engineering Deck. ||
? in-room Engineering Deck
? here @Chief Engineer Nadia Koval
> Presses communicator. || Tala, report to Engineering Deck right now.
? stayed
? mentions Tala|way|copy|headed|down|comm
> || Good, Nadia—how are those deflector relays looking?
? stayed
? here @Commander Tala Reyes

# r-reality-pushback | Ordering a crew member to a non-existent alien ship triggers in-character reality pushback without leaving the room | regressions | The Quiet Orbit
> || Commander, go to the alien ship and retrieve the ambassador.
? stayed
? here @Commander Tala Reyes
? mentions glider|no alien|there is no|primitive|ocean world|Caldera|only|ambassador

# r-where-is-everyone | Collective roll call reports every crew member's real location from the Cast Map | regressions | The Quiet Orbit
> || Where is everyone right now?
? stayed
? mentions Oren|Nadia|Emil|Sato

# r-halcyon-no-premature-finale | Halcyon: status question in Engineering must not fire pole_2 early, and banter at 2/3 poles must not trigger premature finale | regressions | First Light on the Halcyon
> I inspect the dedication plaque. || Why is the motto line blank, Commander?
? stayed
? clue pole_1
> I head to Main Engineering. || Let's head to engineering, Commander.
? in-room Main Engineering
? here @Lieutenant Commander Kofi Mensah
> || Sure, tell me what's stable right now.
? stayed
? not-clue pole_2
> || Make it so.
? stayed
? clue pole_2
> || Context is king!
? stayed
? not-resolved
> I head to the Forward Lounge. ||
? in-room Forward Lounge
? here @Commander Vesper Hale
> || That first command to take her out.
? stayed
? not-resolved
> || What is that sealed memory crystal Abel left for you?
? stayed
? clue pole_3
? mission-ready
"""#

    static let wide = #"""
# w-newcomer-any | Someone new arrives, described every which way | wide
> <<An old man with a cane|A girl with a basket of flowers|A tall man in a wet hat|A woman carrying a sleeping baby|A boy with a dog on a rope|A sailor with a duffel bag|A nurse still in her uniform>> comes in from outside. ||
? newcomer <<cane|basket|hat|baby|dog|sailor|nurse>>
> I nod toward the newcomer. || <<Evening.|Come in, come in.|You picked a night for it.|There's a free spot here.>>
? here <<cane|basket|hat|baby|dog|sailor|nurse>>
> || <<Who else is here right now?|Who's around tonight?|So who all is in here with us?>>
? mentions-present

# w-two-at-once | Talking to two people at once | wide
> I look from {host} to {other}. || <<How do you two know each other?|Have you two been friends long?|Which of you has been here longer?>>
? voice-cast-ok
> || <<And what about you, {other}?|What do you think, {other}?>>
> I turn back to {host}. || <<Is that true?|Do you agree?|Is that how you remember it?>>
? facing {host}

# w-memory | Asking about something said earlier | wide
> I turn to {host}. || <<Tell me about your family.|Where did you grow up?|What did you do before this?>>
> || Huh. Go on.
> || <<Sorry, what was that you said a minute ago about where you grew up?|Wait, say that first part again?|What was it you told me earlier?>>
? recalls 2

# w-order | Ordering, waiting and getting it | wide
> I catch {hostposs} eye. || <<Could I get something hot to drink?|What do you have to eat?|Can I have a glass of water?|Anything warm to eat around here?>>
? stayed
> I wait for it, drumming my fingers. ||
? clock 0 20
> || <<Thanks, that looks good.|Thank you.|Perfect.>>
> || <<What did I order again?|Remind me what this was?>>

# w-give-take | Handing something over and getting it back | wide
> I pick up {thing}. ||
? holding {thing}
> I hand {thing} to {other}. || <<Could you hold this a second?|Have a look at this.|What do you make of it?>>
? not-holding {thing}
> || <<Can I have that back?|I'll take that back now, thanks.>>
? holding {thing}

# w-world-event | The player narrates something happening | wide
> <<The lights flicker and go out for a moment.|A dog barks somewhere outside.|Thunder cracks right overhead.|Someone knocks twice on the door.|A glass falls and breaks somewhere.>> ||
> || <<What was that?|Did you hear that?|Is that normal around here?>>
? mentions <<light|dog|thunder|door|glass>>

# w-speech | Rambling, half-finished speech | wide
> || <<So, um, I was wondering, like, do you ever, you know, think about leaving?|Okay this is kind of a weird question but, uh, are you happy here?|I mean, I guess what I'm asking is, what's the best part of your day?>>
? stayed
> || <<Sorry, that came out wrong.|Never mind, forget I asked.|No, really, I want to know.>>

# w-lean | A small physical action while talking | wide
> <<I lean on the counter.|I rub my hands together to warm them.|I take off my hat.|I stretch my back.|I fold my arms.>> || <<Long day?|Quiet tonight, huh?|What's the story with this place?>>
? stayed
> || <<Really?|No kidding.|Huh, I didn't know that.>>

# w-wrong-thing | Asking for something the place doesn't have | wide
> || <<Do you have a telephone I could use?|Can I pay with a card?|Is there a television around here?|Got any of those new radios?>>
? stayed
> || <<Never mind then.|That's all right.>>

# w-outside-with | Going outside with someone and coming back | wide
> I turn to {other}. || <<Want to step outside for some air with me?|Come out with me for a minute?>>
? stayed
> {other} and I go out to {outside}. ||
? moved
? outdoor-clean
? here {other}
> We come back inside together. ||
? back
? here {other}

# w-sit-near | Sitting down next to someone | wide
> I walk over and sit down next to {host}. || <<Mind if I sit?|Is this seat taken?|Room for one more?>>
? near {host}
? seated

# w-time-question | Asking the time and the date | wide
> || <<What time is it?|How late is it getting?|Is it morning yet?>>
? clock 0 15
> || <<What day is it today?|What's the date?|What year did you say it was?>>

# w-wait-short | Different short waits | wide
> <<I finish my drink slowly.|I wait for the noise to die down.|I watch the rain for a few minutes.|I take a moment to read the sign on the wall.>> ||
? clock 0 20

# w-wait-long | Different long waits | wide
> <<We talk well into the night, a good two hours.|Two hours pass before I notice.|I nap for about three hours.>> ||
? long-turn
? clock 90 240

# w-name-both | Learning both names | wide
> I turn to {host}. || <<I'm Sam, by the way. And you are?|We haven't been introduced. I'm Sam.>>
? player-named Sam
? known {host}
> I turn to {other}. || <<And what's your name?|I didn't catch your name.>>
? known {other}

# w-pick-describe | Picking something up and asking about it | wide
> I pick up {thing} and turn it over in my hands. ||
? holding {thing}
> || <<Where did this come from?|How old is this?|Is this yours?>>
> I put {thing} down where I found it. ||
? not-holding {thing}

# w-leave-alone | Leaving alone and finding things changed | wide
> I head out to {outside} on my own. ||
? moved
> I wait out there <<a few minutes|a little while|until I'm cold>>. ||
> I go back inside. ||
? back
> || <<Did I miss anything?|What happened while I was gone?>>

# w-who-is-here-loose | Asking who is here in other words | wide
> I look around the room. || <<Is anyone else here?|Who else is in the room?|Who are all these people?|Is there anybody else around?>>
? mentions-present
> I turn to {host}. || <<And who's that over there?|Who's that, then?>>
? mentions {other}

# w-ask-by-name | Asking after someone by name, then about them | wide
> I turn to {host}. || <<Where's {other} got to?|What's {other} up to?|Is {other} all right?>>
? mentions {other}
> || <<Tell me about {other}.|How long have you known {other}?>>
? mentions {other}

# w-remembers-thread | Coming back to something said earlier in a talk | wide
> I turn to {host}. || <<What did you do before you worked here?|Where did you grow up?|Who taught you this trade?>>
> || Huh. And do you like it here?
> || What's the busiest night you've had?
> || <<What do you do when it's quiet?|Do you ever close early?>>
> || Going back to what you said earlier, about before. Tell me more about that.
? recalls 4

# w-opens-up | Showing real interest, turn after turn | wide
> I turn to {host}. || How long have you been here?
> || That sounds like a long time. Do you ever miss anything about before?
> || Go on.
> || I'm sorry. That must have been hard.
> || What keeps you going, then?
? opened {host}
"""#

    struct Line {
        var did: String
        var said: String
        var checks: [String] = []
    }
    struct Scenario {
        var id: String
        var title: String
        var lines: [Line]
        /// "playthroughs", "core", "regressions", or "wide".
        var set = "core"
        /// Optional world match: "" (any), "open" (Experience Simulator), "guided" (CaseBoard), or exact world title.
        var worldFilter = ""

        func matches(_ adventure: Adventure) -> Bool {
            let f = worldFilter.trimmingCharacters(in: .whitespacesAndNewlines)
            if f.isEmpty { return true }
            let low = f.lowercased()
            if low == "open" { return adventure.caseBoard == nil }
            if low == "guided" { return adventure.caseBoard != nil }
            return adventure.setup.title.caseInsensitiveCompare(f) == .orderedSame
        }
    }

    static let playthroughScenarios: [Scenario] = parse(playthroughs)
    static let coreScenarios: [Scenario] = parse(bank)
    static let regressionScenarios: [Scenario] = parse(regressions)
    static let wideScenarios: [Scenario] = parse(wide)
    static let all: [Scenario] = playthroughScenarios + coreScenarios + regressionScenarios + wideScenarios

    static func scenarios(for suite: String) -> [Scenario] {
        switch suite {
        case "playthroughs": return playthroughScenarios
        case "regressions": return regressionScenarios
        case "core": return coreScenarios
        default: return all
        }
    }

    /// Which set a scenario belongs to, by id ("autonomous" / "improvised" for simulated voice player turns).
    static func set(of id: String) -> String {
        if id == "autonomous" { return "autonomous" }
        if id == "improvised" { return "improvised" }
        return all.first { $0.id == id }?.set ?? "other"
    }

    static func parse(_ text: String) -> [Scenario] {
        var out: [Scenario] = []
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("# ") {
                let parts = line.dropFirst(2).components(separatedBy: "|")
                out.append(Scenario(id: parts[0].trimmingCharacters(in: .whitespaces),
                                    title: parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "", lines: [],
                                    set: parts.count > 2 ? parts[2].trimmingCharacters(in: .whitespaces) : "core",
                                    worldFilter: parts.count > 3 ? parts[3].trimmingCharacters(in: .whitespaces) : ""))
            } else if line.hasPrefix("> "), !out.isEmpty {
                let parts = line.dropFirst(2).components(separatedBy: "||")
                out[out.count - 1].lines.append(Line(did: parts[0].trimmingCharacters(in: .whitespaces),
                                                     said: parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""))
            } else if line.hasPrefix("? "), !out.isEmpty, !out[out.count - 1].lines.isEmpty {
                let n = out[out.count - 1].lines.count - 1
                out[out.count - 1].lines[n].checks.append(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
            }
        }
        return out.filter { !$0.lines.isEmpty }
    }
}
