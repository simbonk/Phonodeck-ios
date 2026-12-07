# Phonodeck World Blueprint Authoring Guide (`format: 4`)

This guide explains how Phonodeck `.phonodeck` stories work under the hood and the fastest way to create, hone, and share your own playable voice adventures.

## Recommended Workflow

1. **Inspect a built-in world first:** Open *The Quiet Orbit*, *Flight Director: Tranquility Loop*, *Butte de Warlencourt*, or *A Speakeasy in the Rain* in **Story Studio** (`World` + `Plot` + `Cast` tabs) to see how timed events, alliances, secrets, and reactive guards are wired up.
2. **Generate an AI skeleton:** Tap the **AI Wizard** (`wand.and.stars`) button in Story Studio, write a 2–3 sentence pitch, tap **Copy AI Authoring Prompt & Schema**, and paste it into your preferred LLM (Claude, Gemini, ChatGPT).
3. **Import & hone visually:** Paste the JSON output back into the **AI Wizard** (markdown ```` ```json ```` fences are stripped automatically) and refine any cast member, story pole, clock event, secret, or guard trigger directly inside Story Studio.
4. **Playtest with live Director Controls:** Open the **World** organizer drawer during play to push the global clock forward (`+5m`, `+15m`, `+1h`, `+8h`), inspect who knows what, or arm/disarm triggers live.
5. **Share & swap:** Tap **Share** in Story Studio to export a clean, spoiler-reset `.phonodeck` file ready for friends or an experience swap.

---

## The 5 World Simulation Buckets (`blueprint`)

Every bucket is optional. Leave a bucket empty in a cozy open hangout and it costs **0 prompt tokens** and stays hidden.

### 1. Global Clock & Directions (`blueprint.clock`)
- `startDate`: Starting date or era label (e.g. `"5 November 1916 · Snag Trench"`, `"2342 · Ship's Night Watch"`).
- `startMinute`: Starting minute of day (`0...1439`, e.g. `1275` = `9:15 PM`, `285` = `4:45 AM`). Supports `"21:15"` or `"9:15 PM"` when authored by an LLM.
- `spatialFrame`: `"compass"` (`north/south/east/west`) for land/buildings/trenches, or `"shipboard"` (`forward/aft/starboard/port`) for starships and vessels.
- Automatically rolls cleanly across midnight and multi-day jumps (e.g. sleeping +8 hours).

### 2. Scheduled Events (`blueprint.events`)
- Timed world beats pinned deterministically to the global clock:
  - `offsetMinutes`: Minutes after `startMinute` when the beat triggers (e.g. `+8`, `+18`, `+45`).
  - `title`: Short headline shown in timelines and traces.
  - `whatHappens`: 1-sentence director instruction injected into the scene when the clock reaches `offsetMinutes`.
  - `cancelIfFlag`: Optional flag (e.g. `"mission_resolved"`, `"barrage_shifted"`) that cancels this event if achieved in time.
  - `isPrimaryDeadline`: Set `true` on at most one urgent beat to display the ticking countdown banner in the Director's Ledger.

### 3. Dynamic Alliances (`blueprint.relationships`)
- Directed edges between characters (`from`, `to`, `stance`: `"allied" | "warm" | "neutral" | "wary" | "rival"`, `trust`: `-2...2`, `note`).
- Only edges involving characters currently in the room (or discussed) are shown to the storyteller—keeping prompts compact even for large casts.

### 4. Who Knows What (`blueprint.knowledge`)
- Tracks asymmetric knowledge (`fact`, `knownBy: ["Character Name", "You"]`, `secret: true|false`).
- Characters NOT in `knownBy` for a `secret: true` fact receive an explicit *"DOES NOT KNOW YET"* guard so they never telepathically know what happened in another room.
- When a known fact is shared aloud in a room, listeners present in that room automatically learn it.

### 5. Reactive NPC Rules & Guards (`blueprint.triggers`)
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

## Minimal `.phonodeck` Example (`format: 4`)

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
    "realismFacts": ["Platform 4 connects east into the Sleeper Vestibule and north into the Baggage Car."],
    "characters": [
      {
        "name": "Conductor Miller",
        "role": "Sleeper Car Conductor",
        "room": "Sleeper Vestibule",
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
