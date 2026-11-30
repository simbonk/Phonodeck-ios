# Claude in Phonodeck

Read `AGENTS.md` first and follow it: it holds this project's conventions (AI for loose language,
code for hard geometry, living prose over rule lists, `MLXGate`, CI).

Working rules on top of it, from what went wrong in Nov 2026:

- **Judge the experience, not the checks.** Overnight checks guard mechanics; they are not the goal.
  A change that makes the story feel worse is reverted even if every check passes. Say so plainly
  when a playthrough or a trend gets worse, without being asked.
- **No fix shaped like a phrase.** Never add a pattern or a prompt line that exists for one player
  sentence. Name the general mechanism a fix changes; if there isn't one, rethink the fix.
- **Direct, don't forbid.** Give the storyteller what happens next. Each new prompt rule replaces an
  old one, and "never" rules are rewritten as positive direction.
- **Stories are data.** Anything specific to one world lives on its cards in `PrebuiltWorlds.swift`,
  never in engine code. A fix counts only when it holds in every curated world.
- **Delete freely.** Rip out a code path that fights the model rather than patching around it.
