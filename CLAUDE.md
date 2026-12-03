# Reelsmith — agent & developer harness

Flutter app for **Windows** and **Android**: lossless-quality compression,
single/batch conversion, a built-in video player (playlist, fullscreen,
"Open with"), trimming with a live preview, GIF export, snapshots, frame
export, audio extraction and merging, and **AI chat editing** (an editor tab
where plain-language requests become validated editor tools; bring-your-own-key
providers or an on-device planner; text-only, privacy-guarded). UI follows the Astryx Neutral design
system (`lib/ui/tokens.dart`). One Dart UI/core, two media
engines behind `MediaEngine`:

| Platform | Engine | Playback (Player + editor preview) | Notes |
|---|---|---|---|
| Windows | `FfmpegEngine` — bundled `ffmpeg.exe`/`ffprobe.exe` (`assets/ffmpeg/`) as child processes | media_kit (libmpv) | All containers/codecs, GPU encoders (NVENC/QSV/AMF) |
| Android (7.0+, minSdk 24) | `AndroidEngine` — Kotlin, Media3 Transformer + MediaMetadataRetriever + native GIF encoder (`android/app/src/main/kotlin/...`) | ExoPlayer into a Flutter texture | MP4 (H.264/HEVC/AV1 if the device has the encoder), outputs in Movies/Pictures/Music/Reelsmith |

**Read before editing:**

| Doc | Use it for |
|---|---|
| [specs/index.md](specs/index.md) | Per-module API data-flow specs (read before source) |
| [docs/harness/ARCHITECTURE.md](docs/harness/ARCHITECTURE.md) | Layers, engines, data flow, dependency rules |
| [docs/harness/SPECS.md](docs/harness/SPECS.md) | Behaviour specs: feature → spec → files → tests |
| [docs/harness/EDGE_CASES.md](docs/harness/EDGE_CASES.md) | Checklist to re-verify whenever you touch an area |
| [docs/harness/TESTING.md](docs/harness/TESTING.md) | How to run / extend the test suites |

## Commands

```powershell
powershell -ExecutionPolicy Bypass -File tool\harness.ps1            # analyze + specs + unit/widget + FFmpeg e2e
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Quick     # skip real-ffmpeg e2e
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Android   # + on-device Android e2e (emulator running)
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Build     # + release builds (windows; apk with -Android)
powershell -ExecutionPolicy Bypass -File tool\android_e2e.ps1 -Test integration_test\app_flow_test.dart
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Coverage  # + coverage\html\index.html, coverage\summary.md
powershell -ExecutionPolicy Bypass -File tool\coverage.ps1 [-Quick] [-Min 80] [-Open]   # coverage only (unit + widget + e2e merged)
flutter test --exclude-tags e2e     # fast loop: core + desktop + phone widget tests
flutter test --tags e2e             # real ffmpeg pipeline (Windows)
flutter test integration_test\windows_flow_test.dart -d windows   # real Windows app + AI chat → FFmpeg export
flutter run -d windows | flutter run -d <android-device>
dart run tool/generate_icon.dart    # regenerate icons (Windows .ico, Android mipmaps, in-app PNG)
dart run tool/check_licenses.dart   # rule 10 check (also a harness step)
```

## Rules of the road

1. **Engine-specific work stays behind `MediaEngine`.** FFmpeg args are built
   only in `lib/core/ffmpeg/command_builder.dart`; Android task maps only in
   `lib/core/engine/android_task_builder.dart`. Both implement
   `MediaCommandFactory` and are pure + unit-tested. UI code only produces
   `ConvertOptions`, `EditSpec`, `GifOptions`…
2. **Never run FFmpeg through a shell.** `ProcessFfmpegExecutor` uses
   `runInShell: false`; file names with `& ^ % ( )` and unicode must survive.
3. **Never write to a source file.** Output paths come from
   `JobFactory.planOutput`, which guarantees output ≠ any input and ≠ any
   unfinished job's output. On Android outputs go to fixed public folders
   (`OutputRoots`).
4. Every new option combination must either produce a valid command/task or
   throw `CommandException` with a user-readable message (shown verbatim).
   If an engine can't do something, remove it from `EngineCapabilities` so
   the UI never offers it.
5. Progress is `out_time / expectedDuration` (FFmpeg) or a direct `fraction`
   (Android); if you change trim/speed logic, update `EditSpec.outputDuration`.
6. Long-running work goes through `JobQueue` (cancel, fallback, cleanup,
   progress for free). Do not spawn ffmpeg or call the engine channel from widgets.
7. Keep the UI testable: playback via `PreviewPlayer` (fake in tests), probing
   via `AppController(prober:)`, engines via `FakeEngine`.
8. Native Android code: never let an exception escape a posted runnable
   (it kills the app); report it as a job failure instead.
9. UI must work at phone width (412 dp) and desktop width: use `isCompact()`
   and check `test/widgets/phone_layout_test.dart`.
10. Only MIT / Apache-2.0 / BSD dependencies (Media3 is Apache-2.0, Flutter SDK BSD).
11. After changes: `tool\harness.ps1` green (plus `-Android` when touching
    Android/engine code) and the relevant EDGE_CASES rows re-checked.
12. **Design tokens only.** Colours, radii, spacing, shadows, durations and type
    come from `lib/ui/tokens.dart` / the theme (`AppTokens.of(context)`); no raw
    `Color(0x…)` in features. One ember accent; selection = accent ring; hierarchy
    nav → title → ONE primary action → content → secondary → metadata
    (skill: `reelsmith-design-system`).
13. Playback goes through `PreviewPlayer` (editor and Player page alike). A
    contract change updates MediaKit, Android (Dart + `ReelsmithPlayer.kt`) and
    `FakePreviewPlayer`.
14. **AI assistant:** the model only calls tools from `lib/core/ai/tools.dart`,
    validated before running; every outbound payload passes `PrivacyGuard`
    (text only, no paths/file names); keys only in `SecretStore`; new editor
    capabilities get a tool + planner phrase + tests.

## Layout

```
lib/
  main.dart                    bootstrap per platform (Windows: window, MediaKit, taskbar; Android: Media3 engine)
  app/                         AppController (state hub, player playlist), AppScope, theme (from tokens), adaptive shell (sidebar / bottom nav)
  core/
    engine/                    MediaEngine + EngineCapabilities + OutputRoots, FfmpegEngine, AndroidTaskBuilder (pure)
    ffmpeg/                    command_builder (pure), progress_parser (pure), ffmpeg_runner (MediaExecutor),
                               toolchain (locate/probe/HW detect), thumbnails
    jobs/                      Job, JobQueue (concurrency/cancel/fallback), JobFactory (output planning)
    models/                    MediaInfo (ffprobe JSON / Android map), options, EditSpec
    settings/                  AppSettings (incl. AI choices, no keys) + JSON store
    ai/                        AI assistant core: providers, PrivacyGuard, transports (OpenAI-compatible, Anthropic),
                               tools (+ validation), executor, OfflinePlanner, AssistantService, SecretStore, AiServices
    util/                      path (Windows + POSIX) + time helpers
  platform/android/            AndroidEngine + AndroidMediaExecutor (channels), AndroidPreviewPlayer (ExoPlayer texture)
  features/                    library, player, convert panel, editor, queue, settings — each with desktop + compact layouts
  features/assistant/          AssistantPanel (AI tab chat, review bar), What the AI sees (editor implements AiEditorHost)
  ui/tokens.dart               Astryx Neutral tokens: palette, AppTokens (semantic colours, shadows), Radii, Space, Motion
  ui/widgets.dart              Design-system primitives (Surface, SectionCard, PageHeader, StatusChip, Kbd…), isCompact()
android/app/src/main/kotlin/com/reelsmith/reelsmith/
  ReelsmithEngine.kt           channels, Transformer jobs, probe, thumbnails, snapshots, frames, pickers, intents
  GifEncoder.kt                median-cut palette, dithering, GIF89a/LZW
  SilentAudio.kt               silent AAC track for video-only clips before a merge
  ReelsmithPlayer.kt           ExoPlayer → SurfaceProducer texture (size, ended, errors, loop, fast seek)
  ProcessingService.kt         foreground service + progress notification
test/        core/ (+ core/ai/)  widgets/ (desktop + phone)  e2e/ (FFmpeg)  tool/  support/fakes.dart
integration_test/              on-device Android: android_engine_test.dart, app_flow_test.dart
tool/        harness.ps1  android_e2e.ps1  coverage.ps1 + coverage_report.dart  generate_icon.dart
             check_licenses.dart (+ license_exceptions.txt)  screenshots/screenshots_test.dart (docs/screenshots)
```

<!-- spec-builder:start -->
## Specs first (API data-flow specs in `specs/`)
1. Before reading any source for a task, open `specs/index.md` and the matching
   spec's **Entry Points** and **Data Flows** sections.
2. Read source only for the methods those sections name, by line range
   (no whole-file reads).
3. When a source change affects a spec, update that spec's affected sections
   and append a **History** row in the same change.
<!-- spec-builder:end -->

## Harness: Reelsmith development

**Goal:** ship Reelsmith features/fixes with specs read first, the right specialist
implementing, and the harness green before anything is called done.

**When to use:** for any feature, fix, redesign or "re-run / update the previous change"
request in this project, use the `reelsmith-dev` skill (agents in `.claude/agents/`,
skills in `.claude/skills/`). Simple questions can be answered directly. Retrospectives
and feedback go through `harness:evolve`.

**Change history:**
| Date | Change | Target | Reason |
|---|---|---|---|
| 2026-11-21 | Harness v2 set up: agents media-engine-dev, flutter-ui-dev, qa-runner, spec-keeper; skills reelsmith-dev (orchestrator), reelsmith-verify, reelsmith-engine-change, reelsmith-design-system | whole harness | Player feature + Astryx redesign needed repeatable roles |
| 2026-11-21 | tool/harness.ps1: licenses step, spec link + index-coverage checks, Android device preflight, missing ffmpeg is a FAIL (not a silent skip) | tool/harness.ps1, tool/check_licenses.dart | evolve: gaps that let a run look green while skipping or violating rule 10 |
| 2026-11-21 | Interaction pitfalls (gestures never wrap controls, label budgets from text style, shortcut pages take focus, pinned font, single fullscreen view) | skills/reelsmith-design-system | evolve: player buttons delayed by a double-tap detector; ruler overflow on touch scale; shortcuts dead under shell autofocus |
| 2026-11-21 | Host environment notes (no Python, prefer Edit/Write over heredoc/sed, absolute paths, no specs edits during a run) | skills/reelsmith-dev | evolve: repeated escaping failures in scripted edits this session |
| 2026-11-21 | "Extra pump needed" = investigate a real UX/focus delay first | skills/reelsmith-verify | evolve: two failing player tests were real bugs, not test timing |
| 2026-11-21 | Device flake guidance (pointer hit-test assertion → one re-run) and "run Android suites for player/rotation changes" | skills/reelsmith-verify | evolve: host fakes passed while the device showed a rotation bug; one framework flake on re-run |
| 2026-12-03 | Docs catch-up: specs/core/ai.md, harness docs (AI, redesign, coverage), README AI section, rule 14 (AI assistant), layout + coverage commands, flutter_secure_storage notices | CLAUDE.md, specs/, docs/harness/, README.md, THIRD_PARTY_NOTICES.md | AI chat editing, ember redesign, bug audit and coverage tooling landed without doc updates |
