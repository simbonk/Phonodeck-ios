# Phonodeck Guided Multi-Room Adventures — Design & Scenario Plan

> **Status:** Parked for next weekend / future build sprint.
> **Core goal:** Bring multi-room, clue- and decision-driven guided adventures to Phonodeck on **small on-device 4B models** (like `Qwen3.5-4B-MLX-4bit`) so they feel clear, rewarding, and alive—without losing the player or overwhelming a 4B context window.

---

## 1. The Small-Model Reality Check (Why 4B Needs Different Design Than Frontier Models)

On a frontier model (like Gemini 3.1 Pro), you can drop a player into a huge open-ended sandbox with subtle hints and let the model improvise complex branching plots for 40 turns. On a **4B local model** with a 4,096-token window:
- If you dump the whole plot/solution into the system prompt, the 4B model either **spoils the twist on Turn 1** or forgets who holds which clue.
- If the goal is vague or spread across too many rooms, **voice-first players get lost** ("Where do I go? What am I supposed to ask next?").

**Design rule for Phonodeck Guided Adventures:**
1. **Swift holds the truth graph (`CaseBoard`); the 4B model only writes the living moment.**
2. **Compact geometry:** 3–4 interconnected pre-built rooms max, 3–4 memorable characters with distinct Kokoro voices and obvious roles.
3. **Clear, natural signposting ("slightly more obvious" in a good way):**
   - Every scene starts with an unmistakable **Mission Objective** (e.g., *"Find out why the distress beacon was cut before the storm hits"* or *"Decide how to rescue the stranded vessel without exposing your ship"*).
   - Characters naturally point toward the next room or person (*"If you want the real logbook, check the engine room—Chief Novak locked it in the tool locker"*).
   - Players can ask *"What do I know so far?"* or *"What should I check next?"* in voice at any time, answered deterministically from `CaseBoard`.
4. **3–5 concrete clues or decision levers** (not 15), leading to **1 satisfying climax / decision scene** with real consequences.

---

## 2. Architecture: Plugging `CaseBoard` Into What Phonodeck Already Built

Phonodeck already has ~80% of the machinery needed:
- `Adventure.rooms: [Room]` — multiple real spatial grids with doors (`Door.leadsTo`), persistent items, and `awayQuestion` when returning to a room.
- `LoreEntry.depths` + `warms_up` — staged secret unlocking already working cleanly in `rebuild`.
- `Inquiry` — targeted ground-truth lookup on people, objects, outfits, ties, and past dialogue.
- `TurnRouter` — isolated individual questions (`Did you move?`, `Who are you talking to?`, `Anything special in this turn?`) + item pickup/handoff.

### New Deterministic Layer: `CaseBoard` (Swift Struct on `Adventure`)

```swift
struct CaseBoard: Codable, Equatable {
    var objective: String                 // One crisp player-facing mission line
    var clues: [Clue]                     // 3–6 structured clues / intel nodes
    var decisions: [DecisionPoint]        // Optional: 2–3 key command/moral choices
    var solution: CaseSolution?           // True culprit/answer or mission outcome rules
    var solved: Bool = false
}

struct Clue: Identifiable, Codable, Equatable {
    enum Source: Codable, Equatable {
        case person(name: String)         // Held by an NPC until unlocked
        case object(room: String, objectName: String) // Found by inspecting a fixture/prop
        case item(itemName: String)       // Physical evidence carried across rooms
    }
    enum Gate: Codable, Equatable {
        case open                         // Discoverable immediately upon asking/inspecting
        case trust(person: String)        // Unlocks when NPC `warms_up == yes`
        case requiresClue(clueID: String) // Unlocks when confronting NPC after finding `clueID`
        case requiresItem(itemName: String) // Unlocks when showing/handing over `itemName`
    }

    var id: String
    var title: String                     // Short Case Notes headline once found
    var detail: String                    // Exact ground truth injected into storyteller prompt
    var hint: String                      // Subtle nudge shown while locked ("deflects until shown proof")
    var source: Source
    var gate: Gate
    var discovered: Bool = false
}
```

### How Each Mechanic Works (Zero Bloat on Ordinary Turns)

1. **Anti-Spoiler Guarantee:**
   - Locked `Clue.detail` strings are **never** sent to the storyteller prompt.
   - If a character holds a locked clue, they only receive `hint` (e.g., *"Guarded about the cargo manifest; deflects until shown the torn manifest stub or earned trust"*). A 4B model physically cannot blurt out a secret that isn't in its prompt.
2. **Pre-Built Connected Multi-Room Maps (0s Room Transitions):**
   - Each curated Guided Adventure in `PrebuiltWorlds` ships with all **3–4 `Room` grids pre-built** inside `adventure.rooms` and wired via matching `Door.leadsTo` names.
   - Walking through a door swaps maps **instantly** (no waiting for AI room construction), and every object, NPC, and clue stays persistently where you left it.
3. **4 Natural Unlock Triggers:**
   - **Inspect / Search (`Inquiry` → `.object`):** Examining the right object in a room unlocks `.object` clues and injects `GROUND TRUTH FOR THIS QUESTION`.
   - **Trust / Empathy (`warms_up == yes`):** Unlocks `.trust` clues automatically in background `rebuild` (0s wait).
   - **Item Handoff / Show (`TurnRouter` `.handOver` / `.take`):** Unlocks `.requiresItem` clues deterministically in Swift (0 ms!).
   - **Confrontation / Follow-up Question:** Runs 1 tiny ~0.8s yes/no AI check **only** when talking to an NPC who has an eligible `.requiresClue` clue (*"Did the player bring up or confront them about `<clue.title>`?"*). If yes, unlocks before the storyteller paints so they confess/react in that exact turn!
4. **Voice & UI Case Notes:**
   - Asking *"What clues do I have?"* or *"Where haven't I checked yet?"* triggers `Inquiry` → injects discovered clues + unvisited connected rooms so the player is **never** stuck.
   - The globe/world sheet shows a spoiler-free tracker: **Clues Found (2 / 5)**, **Rooms Explored**, and **Current Objective**.
5. **Climax / Resolution Gate:**
   - Either **Mystery Resolution** (confronting a suspect / declaring the solution → focused AI check verifies culprit + key evidence, or lets them push back if proof is missing) OR **Command Decision Resolution** (giving the final order on the bridge / council room → plays out an earned ending reflecting the intel you gathered and the choices you made!).

---

## 3. Five 4B-Friendly Multi-Room Scenarios (Original IP, Clear & Fun)

All five are designed specifically for **voice play on a 4B local model**: unmistakable roles, 3–4 tightly linked rooms, natural signposting, and zero licensed-IP trademark risk.

### Scenario 1: *The Quiet Orbit* (Original-IP Starship Command — Inspired by Your Pre-Warp Rescue!)
> **Vibe:** Hopeful, thoughtful sci-fi command (captures the exact TNG *Prime Directive* / diplomatic bridge feeling with 100% original IP — no Paramount risk!).
> **Goal:** A pre-FTL survey craft from the moon below is losing orbit above an uncontacted world. Gather reports across 3 ship decks, uncover why their navigation failed, and make 3 clear captain's decisions to rescue them without revealing your starship.
- **3 Connected Rooms:**
  1. **The Bridge** — *Commander Tala Reyes* (First Officer, pragmatic, follows non-interference protocol strictly) & *Helmsman Oren Pike* (warm, nervous about the storm in the upper atmosphere). Viewscreen + comm console.
  2. **Engineering Deck** (north lift from Bridge) — *Chief Engineer Nadia Koval* (blunt, practical; holds the **tractor-beam risk clue**: pulling the craft directly will light up the sky like a second sun unless you mask it with an ion flare).
  3. **Observation / Sensor Bay** (west door from Bridge) — *Science Officer Dr. Emil Sato* (curious, empathetic; inspecting the **sensor log** reveals the **secret twist**: their pilot isn't lost by accident — she's carrying a sick child to an island observatory and intentionally rode a high-altitude thermal too far!).
- **Why it shines on a 4B model:**
  - **Super clear structure!** Your officers literally report to you (*"Captain, Engineering and Sensor Bay both have options ready whenever you want to hear them"*).
  - **3 obvious, meaningful Captain's Decisions:**
    1. *How to catch them?* (Masked tractor pull vs. remote guidance nudge through their primitive radio vs. direct beam-out)
    2. *Talk to the pilot?* (Stay completely silent vs. pretend to be a distant weather station on their radio)
    3. *What about their damaged hull?* (Patch it quietly vs. leave no trace)
  - Zero confusing pixel-hunting — pure voice command, moral dilemmas, and distinct crew personalities!

---

### Scenario 2: *Last Train to Lisbon* (Cozy 1928 Sleeper-Train Mystery)
> **Vibe:** Agatha Christie warmth without gore — a priceless violin vanished between stations during a midnight thunderstorm.
> **Goal:** Recover the missing Stradivarius before the train reaches the border at dawn (4 stops / rooms, 3 suspects, 4 clear clues).
- **4 Connected Rooms (linear train cars — impossible to get lost!):**
  1. **Dining Car** — *Henri Marchand* (retired cellist, protective of the violin) + a **dropped coat-check stub** under Table 2.
  2. **Lounge Car** (north door) — *Clara Lindqvist* (lounge pianist; warming up to her unlocks that she saw someone carrying a dark velvet case past midnight, wearing wool gloves with **tar on the cuff**).
  3. **Sleeper Compartment 4** (south door from Dining Car — empty room to search!) — Examining the **open valise** reveals a **brass baggage key** and a **telegram about unpaid debts**.
  4. **Baggage Car** (north door from Lounge Car) — *Bruno Costa* (nervous conductor; showing him the **brass baggage key** or confronting him with the **tar-stained glove clue** unlocks the confession — he hid the violin in the mail crate to stop a shady collector from stealing it at the border!).
- **Why it shines on a 4B model:** Linear train layout (forward/back) makes spatial navigation effortless by voice, and every clue points straight to the next car.

---

### Scenario 3: *The Foghorn at Cape Marrow* (Stormy 1936 Coastal Lighthouse Puzzle)
> **Vibe:** Atmospheric, cozy-spooky maritime puzzle (no violence, just secrets and a ship heading toward the reef).
> **Goal:** The lighthouse lamp went dark and the keeper is missing. Restore the beacon before the mail steamer reaches the shoals by talking to 3 stranded guests and unlocking the lantern room.
- **3 Connected Rooms:**
  1. **Keepers' Kitchen** (ground floor) — *Martha Bell* (harbor postmistress; knows the spare oil valve is hidden, points you to the **chart room**) + *Captain Roy Haines* (gruff ferryman; warming up reveals why the keeper panicked when he spotted a particular ship's signal flag).
  2. **Chart Room** (stairs up) — Searching the **shipping ledger** reveals the **3-word cipher / key hiding spot** tucked inside the brass barometer.
  3. **Lantern Room** (top of stairs) — Locked until you get the key or convince *Young Tommy* (the apprentice hiding by the Fresnel lens) to let you in; final decision on whether to flash the normal warning or the keeper's secret harbor signal.
- **Why it shines on a 4B model:** Vertical 3-floor tower (downstairs / middle / top) is dead-simple to picture in audio, with a built-in ticking-clock atmosphere.

---

### Scenario 4: *Opening Night at the Orpheum* (1924 Backstage Theater Sabotage)
> **Vibe:** Lively, funny backstage whodunit 30 minutes before curtain.
> **Goal:** Someone swapped the leading lady's sheet music and locked the prop trunk. Interview 3 quirky theater folks across 3 rooms, find the missing score, and decide how to handle the culprit before the curtain rises.
- **3 Connected Rooms:**
  1. **Backstage Wings** — *Stage Manager Gus* (stressed, gives you your clear checklist of what's missing).
  2. **Dressing Room 1** — *Evelyn Sterling* (the diva; warm up to learn she's actually terrified of forgetting a high note and suspects her understudy) + **perfumed note** on the vanity.
  3. **Prop Loft** — *Artie the Prop Master* + **locked velvet trunk** holding the swapped pages (confronting with the perfumed note reveals the sweet twist: Evelyn's *own* accompanist hid it to buy her time to rest her voice).
- **Why it shines on a 4B model:** High-energy comedic banter, unmistakable clues, super forgiving if you explore in any order.

---

### Scenario 5: *The Apothecary's Cure* (Cozy Fantasy Village Healer Quest)
> **Vibe:** Warm, Studio-Ghibli-style mystery — the village baker fell into an enchanted sleep and you need 3 specific ingredients/truths across a tiny village square.
> **Goal:** Visit 3 cozy shops, trade/persuade each shopkeeper for their piece of the remedy, and brew the right cure (or break the spell with the truth behind it).
- **3 Connected Rooms:**
  1. **The Sunlit Bakery** — *Master Baker Otto* (asleep in his chair) & his worried apprentice *Pip* (tells you the 3 places Otto visited that morning).
  2. **The Herbalist's Greenhouse** — *Old Maren* (eccentric herbalist; wants a favor or honest answer before giving you **moonleaf** + telling you Otto argued with the clockmaker).
  3. **The Clockmaker's Workshop** — *Soren* (guilty friend; confronting him gently with Maren's clue unlocks the real reason Otto's tea was spiced — a botched "good-luck" charm — and hands over the **counter-tincture**).
- **Why it shines on a 4B model:** Clear "3 stops" quest checklist that Pip can remind you of anytime!

---

## 4. Suggested Build Order (When We Pick This Up)

1. **Step 1 — `CaseBoard` Model + Anti-Spoiler Injection (~1 session):**
   - Add `CaseBoard`, `Clue`, and `DecisionPoint` to `StoryModels.swift` (optional on `Adventure` so existing freeform stories are 100% untouched).
   - Wire `Inquiry` + `TurnRouter` `.handOver` + `rebuild` `warms_up` to unlock clues cleanly and show **Case Notes** in the globe sheet & voice inquiry.
2. **Step 2 — First Flagship Multi-Room Pilot (~1 session):**
   - Pick **one** favorite scenario above (e.g., *The Quiet Orbit* for starship command decisions, or *Last Train to Lisbon* for a classic clue mystery), build its 3–4 connected pre-built `Room` grids in `PrebuiltWorlds.swift`, and tune pacing on real iPhone hardware with `Qwen3.5-4B-MLX-4bit`.
3. **Step 3 — Resolution & Replayability (~1 session):**
   - Add the climax/decision evaluator so the story lands a memorable, earned ending based on what you uncovered and decided — plus optional AI Blueprint Generation for custom user-prompted mysteries later!
