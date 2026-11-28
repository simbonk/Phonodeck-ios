# Phonodeck Agent Guidelines

Read this file at the start of any session on `Phonodeck-ios`. It captures hard-won product and engineering conventions for this codebase.

## 0. Design & Refactoring Mindset

Phonodeck is an organic, voice-driven interactive story engine—closer to a living stage director than a standard CRUD app.

- **Plan each change a bit deeper than usual:** Before editing, step back and think through how a change affects the whole turn loop—immersion, voice pacing, prompt clarity, room geometry, and GPU latency—rather than rushing to a quick patch.
- **Freely delete and replace earlier bad decisions:** Do not pile band-aids on top of brittle regexes, legacy workarounds, or compromises that are fighting the LLM. If an older code path or heuristic is no longer pulling its weight or creates whack-a-mole bugs, rip it out and replace it cleanly (while preserving the product non-negotiables below and keeping `ReadChecks` + CI green).

## 1. Core Design Principle: AI-First for Loose Language, Code for Hard Geometry

Phonodeck is an offline-first, voice-driven interactive story engine ("precursor to the holodeck"). Natural language is messy and unbounded—regexes and brittle heuristics always miss real human phrasing and create whack-a-mole bugs.

- **Default to the LLM for loose semantic / language problems** rather than piling up code heuristics:
  - Examples: who spoke each quote in a multi-character scene, whether the player introduced themselves in a natural way, what furniture belongs in an unfamiliar room type, whether someone is addressing a character or just talking about them.
- **Balance speed vs. looseness intentionally:**
  - **Prefer background `rebuild` (0s player wait):** Any state extraction that isn't required before the current reply (like learning `playerName`, tracking facts, mood, or clock) belongs in `StoryEngine.rebuild` while Kokoro is already speaking, and should stop firing once settled (e.g., `Did you give your name?` stops permanently once `playerName` is set).
  - **Batch & gate foreground calls:** When a foreground semantic call is genuinely needed for immersion (like `attributeQuoteSpeakers`), batch all items into **one** tiny JSON call (`{"1":"Walter Pruitt","2":"Dolores Vega"}`) and skip it completely in trivial cases (0 quotes, or only 1 NPC present in the room).
  - **Use code for hard invariants & validation, not language understanding:** Use deterministic Swift for `RoomGrid` physics/sightlines/collision, `Placer` layout rules, `MLXGate` GPU serialization, validating that LLM JSON outputs map to real cast/places, and preventing empty/corrupted state.
- **MLX JSON prompting rule:** On-device MLX ignores GBNF grammars (only `llama.cpp` GGUF models enforce `JSONGrammar`). Every structured prompt **must** explicitly show the exact JSON schema/keys in plain text and parse flexibly on the way back.

## 2. Immersion & Product Non-Negotiables

- **Living prose over rigid parameter checklists:** Keep storyteller prompts short, warm, and positive—never bury a small on-device model under dozens of rigid prohibitions that make characters feel like stiff ghosts. Keep conversations genuinely two-way by gently nudging characters to ask natural, curious questions back (~every other turn) so the player never carries the whole dialogue alone.
- **Audio & UI immersion come first:**
  - Wrong character voices or chat bubbles flashing sentences and deleting them break immersion immediately. Always stream only filter-accepted sentences (`presence.accepted`) to the chat bubble, and use LLM-verified speaker attribution on multi-character replies.
  - **Kokoro default narrator voice** is `am_michael`. Multi-voice character casting assigns distinct voices that never collide with the narrator.
- **Keep `"make it so"` hands-free voice send intact** — never remove or alter this mechanic.
- **No synthetic/robotic procedural ambient audio** — `AmbientSoundscape` uses real `.m4a` audio files only and stays silent on the player's turn.
- **Keep startup fast:** The 6 curated experiences ship with hand-crafted `PrebuiltWorlds` (~3s start) alongside the option to render fresh from prompt.
- **Honest communication:** Don't gloss over flaws or limitations; call out real latency/RAM trade-offs plainly.

## 3. Codebase & Verification Conventions

- **GPU serialization (`MLXGate`):** iOS MLX can only run one Metal GPU job at a time. Never launch concurrent MLX LLM/TTS jobs—they will stall or crash Metal.
- **Xcode project structure:** `Phonodeck.xcodeproj` uses `PBXFileSystemSynchronizedRootGroup` on `Phonodeck/`. Adding or moving Swift files under `Phonodeck/` requires no `.pbxproj` edits.
- **Testing & regression discipline:**
  - Deterministic, zero-LLM checks live in `Phonodeck/Story/ReadChecks.swift` and run automatically in every overnight report.
  - Live on-device overnight tests live in `Phonodeck/Tests/` (`TestRunner.swift`, `TestScenarios.swift`, `TestReport.swift`, `TestRunView.swift`) and default to fast prebuilt openings + targeted `regressions` scenarios.
  - Whenever fixing a real gameplay bug, add either a deterministic check to `ReadChecks.swift` or a regression scenario to `TestScenarios.swift`.
- **Always verify iOS compilation** via GitHub Actions CI after pushing changes.
