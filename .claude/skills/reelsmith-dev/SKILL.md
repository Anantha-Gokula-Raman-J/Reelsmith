---
name: reelsmith-dev
description: Orchestrates any Reelsmith feature, fix or redesign end to end — spec lookup, implementation by the right specialist (media-engine-dev for engine/Kotlin, flutter-ui-dev for UI), verification by qa-runner and spec updates by spec-keeper. Use for requests like "add/fix/change X in Reelsmith", "redesign the UI", "support Y on Android", "re-run / update / improve the previous change", "only redo the tests/specs part". Not for one-line questions about the code (answer directly) and not for harness retrospectives (use harness:evolve).
---

# Reelsmith development orchestrator

**Execution mode:** mixed — sub-agent delegation for implementation and verification
(results are needed once), the main session integrates. Small changes (≤ 3 files) are done
directly in the main session following the same phases; agents are for larger or parallel work.

## Phase 0 — context
- Read `CLAUDE.md` rules of the road and `specs/index.md`.
- If `_workspace/` exists and the request is a follow-up ("fix what failed", "only redo X"),
  read the last `_workspace/*_report.md` and rerun only the affected phase.
- If the request is new and `_workspace/` exists, move it to `_workspace_<yyyymmdd-hhmm>/`.

## Phase 1 — plan
- Map the request to specs with the index's task lookup. List: specs to read, files likely
  touched, tests to add (unit / desktop widget / phone widget / FFmpeg e2e / Android e2e),
  EDGE_CASES sections to re-check.
- Split by owner: engine (lib/core, lib/platform/android, Kotlin) → `media-engine-dev`;
  UI (lib/app, lib/ui, lib/features) → `flutter-ui-dev`. Engine contract changes
  (`PreviewPlayer`, `MediaEngine`, channels) land first; UI builds on them.

## Phase 2 — implement
- Delegate with `Agent(subagent_type: "media-engine-dev" | "flutter-ui-dev")`, passing the
  plan section, spec paths and acceptance tests. Independent engine and UI pieces may run
  in parallel only if they touch disjoint files.
- Each agent writes `_workspace/02_<agent>_report.md`.

## Phase 3 — verify
- `Agent(subagent_type: "qa-runner")` runs `tool\harness.ps1` (+ `-Android` for engine/Kotlin
  changes when a device is connected). Failures go back to the owning agent once with the
  exact error; a second failure for the same cause is reported to the user, not looped.

## Phase 4 — specs & docs
- `Agent(subagent_type: "spec-keeper")` updates affected specs + History rows, and
  `docs/harness/{SPECS,EDGE_CASES,TESTING}.md` rows for new behaviour.

## Host environment (Windows; learned)
Why: tooling slips cost more time than the change itself.
- No Python on this machine; use Dart (`dart run tool/...`), PowerShell or perl.
- Prefer the Edit/Write tools for source edits. Bash heredocs and `sed` eat backslashes
  (Windows paths, `r'\'` literals) and quotes; if a scripted edit is unavoidable, check
  the result with `flutter analyze` right away.
- `cd` in Bash persists between calls: use absolute paths.
- Android e2e reinstalls the app; don't run two device suites at once, and don't edit
  `specs/` while a harness run is in its `specs integrity` step.

## Data passing
Files under `_workspace/` named `{phase}_{agent}_{artifact}.md`; final code in the repo.

## Error handling
- Retry a failed agent once; then continue without it and list the gap in the final report.
- Do not retry quota/auth/permission failures — inspect partial output and report.
- Device-only checks (pickers, notifications, Play Protect, real Android 7 hardware) are
  reported as "manual", never claimed as passed.

## Test scenarios
1. Normal: "Add a loop toggle to the player" → plan (PreviewPlayer.setLooping, Kotlin
   `loop`, player UI) → media-engine-dev + flutter-ui-dev → qa-runner green → spec-keeper
   updates platform/android-dart.md + features/player.md.
2. Error: qa-runner reports `phone_layout_test` overflow → flutter-ui-dev gets the failing
   test + error line → fixed → qa-runner re-run green. If it fails again for the same reason,
   stop and report to the user with the log path.
