# Phonodeck World Blueprint Authoring Guide (`format: 4`)

This guide explains how Phonodeck `.phonodeck` stories work under the hood and the fastest way to create, hone, and share your own playable voice adventures.

## Recommended Workflow

1. **Inspect a built-in world first:** Open *The Quiet Orbit*, *Flight Director: Tranquility Loop*, *Butte de Warlencourt*, or *A Speakeasy in the Rain* in **Story Studio** (`World` + `Plot` + `Cast` tabs) to see how timed events, alliances, secrets, and reactive guards are wired up.
2. **Generate an AI skeleton:** Tap the **AI Wizard** (`wand.and.stars`) button in Story Studio, write a 2–3 sentence pitch, tap **Copy AI Authoring Prompt & Schema**, and paste it into your preferred LLM (Claude, Gemini, ChatGPT).
3. **Import & hone visually:** Paste the JSON output back into the **AI Wizard** (markdown ```` ```json ```` fences are stripped automatically) and refine any cast member, story pole, clock event, secret, or guard trigger directly inside Story Studio.
4. **Playtest with live Director Controls:** Open the **World** organizer drawer during play to push the global clock forward (`+5m`, `+15m`, `+1h`, `+8h`), inspect who knows what, or arm/disarm triggers live.
5. **Share & swap:** Tap **Share** in Story Studio to export a clean, spoiler-reset `.phonodeck` file ready for friends or an experience swap.

---

## The 6 World Simulation Buckets (`blueprint`)

Every bucket is optional. Leave a bucket empty in a cozy open hangout and it costs **0 prompt tokens** and stays hidden.

### 1. Prebuilt Rooms & Detailed Layouts (`blueprint.rooms` — Instant ~3s Dive-In!)
- Including `blueprint.rooms` skips the slow on-device room-drawing Forge completely and dives straight into the opening scene (~3s), while letting authors preview and tap-to-move every object, door, window, and person on a live 2D floorplan in Story Studio's **Rooms** tab!
- **Realistic opening-scene population:** Busy spaces (starship bridge, tavern, station platform, hospital ER, command center) should open with a realistic number of people (typically 2–4: leads + supporting watch officers/staff/patrons), rather than feeling eerily empty with a single NPC.
- **Detailed, individual-piece architecture (no object limit!):** Draw every piece individually — never bundle plural items like `"a row of chairs"` or `"pair of consoles"`. Place each chair, console, desk, bed, lamp, and prop as its own object.
- Each room specifies:
  - `name`, `type`, `width` (`5–14` m), `depth` (`4–12` m), `isStartingRoom` (`true` on the opening room)
  - `description`, `inside`, `outside`, `ambience`
  - `doors`: `[{"wall": "north", "at": 4, "leadsTo": "Baggage Car"}]` (`north/south/east/west` OR `forward/aft/starboard/port`; optional `at` slot along wall)
  - `windows`: `[{"wall": "west", "at": 2, "view": "Rain-streaked rails"}]`
  - `objects`: `[{"name": "departure kiosk counter", "icon": "counter", "zone": "by the north wall", "x": 6, "y": 0, "w": 3, "d": 1}]`
    - Optional exact grid coordinates `x`, `y` (`0..<width`, `0..<depth`) and optional footprint `w`, `d` in 1m cells let authors & LLMs lay out accurate floorplans (symmetric bridge consoles, ringed dining tables, hospital wards).
    - Supported `icon`s & default `w×d`: `chair/stool/table/lamp/plant/crate/pillar/small` (`1×1`), `desk/sofa/bench/shelf/fireplace/piano` (`2×1`), `bar/counter` (`3×1`), `bed/rug/stairs` (`2×2`).
    - Supported `zone`s: `"by the north/south/east/west wall"`, `"the centre"`, `"a far corner"`, `"near the window"`, `"the corner by the door"`, `"on the <surface>"`, `"beside the <object>"`, `"at the <surface>"`, `"behind the <counter/bar>"`
  - `playerZone`, `playerX`, `playerY`, `playerFacing`, `playerDoing` (on the starting room)
  - `people`: `[{"name": "Conductor Miller", "zone": "near the north door", "x": 4, "y": 1, "facing": "you", "doing": "checking manifests", "holding": ["brass pocket watch"]}]` (placing a person on a chair's `(x, y)` automatically seats them!)

### 2. Global Clock & Directions (`blueprint.clock`)
- `startDate`: Starting date or era label (e.g. `"5 November 1916 · Snag Trench"`, `"2342 · Ship's Night Watch"`).
- `startMinute`: Starting minute of day (`0...1439`, e.g. `1275` = `9:15 PM`, `285` = `4:45 AM`). Supports `"21:15"` or `"9:15 PM"` when authored by an LLM.
- `spatialFrame`: `"compass"` (`north/south/east/west`) for land/buildings/trenches, or `"shipboard"` (`forward/aft/starboard/port`) for starships and vessels.
- Automatically rolls cleanly across midnight and multi-day jumps (e.g. sleeping +8 hours).

### 3. Sequential, Spoiler-Free Scheduled Events (`blueprint.events`)
- **Hidden until fired:** Characters NEVER see unfired non-deadline events in advance (and players don't see them in the World drawer unless they opt in to peek spoilers). Only `isPrimaryDeadline: true` is publicly known in-world as the ticking countdown banner.
- **Time-based OR prerequisite-gated sequential chains:**
  - `offsetMinutes`: Minutes after `startMinute` (or minutes AFTER `requiresFlag` is set; `0` fires immediately once the prerequisite completes!).
  - `requiresFlag`: Optional prerequisite flag (resolved `caseBoard` clue `id`, `trigger.setsFlag`, or earlier `event.setsFlag`) — event stays dormant and invisible until this flag is set.
  - `setsFlag`: Optional flag set automatically when this event fires, unlocking downstream sequential events or triggers.
  - `title`: Short headline shown in timelines and traces.
  - `whatHappens`: 1-sentence director instruction injected ONLY on the turn the event fires.
  - `cancelIfFlag`: Optional flag (e.g. `"mission_resolved"`, `"barrage_shifted"`) that cancels this event if achieved in time.
  - `isPrimaryDeadline`: Set `true` on at most one urgent beat to display the ticking countdown banner in the Director's Ledger.

### 4. Dynamic Alliances (`blueprint.relationships`)
- Directed edges between characters (`from`, `to`, `stance`: `"allied" | "warm" | "neutral" | "wary" | "rival"`, `trust`: `-2...2`, `note`).
- Only edges involving characters currently in the room (or discussed) are shown to the storyteller—keeping prompts compact even for large casts.

### 5. Who Knows What (`blueprint.knowledge`)
- Tracks asymmetric knowledge (`fact`, `knownBy: ["Character Name", "You"]`, `secret: true|false`).
- Characters NOT in `knownBy` for a `secret: true` fact receive an explicit *"DOES NOT KNOW YET"* guard so they never telepathically know what happened in another room.
- When a known fact is shared aloud in a room, listeners present in that room automatically learn it.

### 6. Reactive NPC Rules & Guards (`blueprint.triggers`)
- Deterministic Swift checks + organic LLM performance:
  - `when`: `"approaches_exit"`, `"enters_room"`, `"mentions_topic"`, `"takes_item"`, or `"on_first_meet"`.
  - `target`: Room/exit name, topic phrase, or item name.
  - `actor`: Optional NPC who must be present in the room to act.
  - `requiresRoom`, `lacksItem`, `requiresFlag`, `unlessFlag`: Hard conditions evaluated by Swift with zero LLM overhead.
  - `blocksExit: true` (with `when: "approaches_exit"`): Physically keeps the player in the current room so a guard can intercept them at the doorway until they show the required item (`lacksItem`) or clear the condition (`unlessFlag`).
  - `setsFlag`: Optional flag set when the rule fires.
  - `directive`: Vivid 1–2 sentence stage direction injected ONLY on the turn the rule fires.
  - `oneShot`: `true` to fire once; `false` for standing guards.

---

## Minimal `.phonodeck` Example (`format: 4` with Instant-Start Rooms)

```json
{
  "format": 4,
  "title": "Midnight on the Orient Platform",
  "author": "Your Name",
  "simulator": false,
  "minutes": 25,
  "feeling": "Noir, tense, atmospheric",
  "describe": "Vienna, 1928. A coded telegram vanished from the sleeper car with 25 minutes until the midnight express pulls out.",
  "world": "Vienna Westbahnhof, October 1928",
  "who": "A diplomatic courier travelling under an assumed name",
  "place": "Steam-veiled Platform 4 beside the mahogany sleeper cars",
  "goal": "Recover the coded telegram before the express departs",
  "dossier": {
    "voiceAndVocabulary": "Crisp 1920s European rail noir—polite, sharp, understated.",
    "realismFacts": ["Platform 4 connects north into the Baggage Car."],
    "characters": [
      {
        "name": "Conductor Miller",
        "role": "Sleeper Car Conductor",
        "room": "Platform 4",
        "looks": "Broad-shouldered, silver moustache, watchful eyes",
        "wears": "Pressed navy railway uniform with brass buttons",
        "voice": "Dry, unhurried baritone",
        "habit": "Clicks his brass pocket watch shut when skeptical",
        "wants": "Keep unauthorized passengers out of the baggage car",
        "backstory": "Was fined a month's wages after a theft last winter."
      }
    ]
  },
  "blueprint": {
    "clock": {
      "startDate": "October 14, 1928 · Vienna Westbahnhof",
      "startMinute": 1415,
      "spatialFrame": "compass"
    },
    "rooms": [
      {
        "name": "Platform 4",
        "type": "station",
        "width": 9,
        "depth": 6,
        "isStartingRoom": true,
        "description": "Steam-veiled stone platform beside the brass-trimmed mahogany sleeper cars.",
        "doors": [{"wall": "north", "leadsTo": "Baggage Car"}],
        "windows": [{"wall": "west", "view": "Rain-streaked rails"}],
        "objects": [
          {"name": "wooden station bench", "icon": "bench", "zone": "by the south wall"},
          {"name": "departure kiosk counter", "icon": "counter", "zone": "by the north wall"},
          {"name": "brass timetable lamp", "icon": "small", "zone": "on the departure kiosk counter"}
        ],
        "playerZone": "on the wooden station bench",
        "playerFacing": "Conductor Miller",
        "people": [
          {
            "name": "Conductor Miller",
            "zone": "at the departure kiosk counter",
            "facing": "you",
            "doing": "checking manifests under the lamp",
            "holding": ["brass pocket watch"]
          }
        ]
      },
      {
        "name": "Baggage Car",
        "type": "storage",
        "width": 7,
        "depth": 5,
        "description": "Dim timber railcar stacked with strapped steamer trunks and an iron mail safe.",
        "doors": [{"wall": "south", "leadsTo": "Platform 4"}],
        "objects": [
          {"name": "sorting desk", "icon": "desk", "zone": "by the east wall"},
          {"name": "leather courier satchel", "icon": "small", "zone": "on the sorting desk"}
        ],
        "people": []
      }
    ],
    "events": [
      {
        "id": "evt_train_departs",
        "title": "Midnight express departs",
        "offsetMinutes": 25,
        "whatHappens": "The guard's whistle shrieks and the midnight express pulls away from Platform 4.",
        "cancelIfFlag": "mission_resolved",
        "isPrimaryDeadline": true
      }
    ],
    "relationships": [
      {
        "from": "Conductor Miller",
        "to": "You",
        "stance": "wary",
        "trust": -1,
        "note": "Suspicious of anyone lingering near the baggage vestibule"
      }
    ],
    "knowledge": [
      {
        "id": "k_telegram",
        "fact": "The coded telegram is tucked inside the leather satchel in the Baggage Car.",
        "knownBy": ["Conductor Miller"],
        "secret": true
      }
    ],
    "triggers": [
      {
        "id": "trig_baggage_guard",
        "title": "Miller blocks the Baggage Car",
        "when": "approaches_exit",
        "target": "Baggage Car",
        "actor": "Conductor Miller",
        "lacksItem": "brass luggage pass",
        "unlessFlag": "miller_convinced",
        "blocksExit": true,
        "directive": "Conductor Miller steps squarely across the Baggage Car doorway, hand raised, refusing entry unless shown a brass luggage pass or given a convincing explanation.",
        "oneShot": false
      }
    ]
  }
}
```
