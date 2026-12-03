# Testing

## Suites

| Suite | Path | Runs on | What |
|---|---|---|---|
| Unit | `test/core/` | host | (also `app_controller_protect_test.dart`: overwrite never hits another source) FFmpeg command builder, Android task builder, progress parser, media parsing (ffprobe + Android maps), path utils (Windows + POSIX), queue (fake executor), job factory (user locations + fixed roots), settings, capabilities, Android channel executor contract, controller engine attach |
| Widget — desktop | `test/widgets/app_widgets_test.dart` | host, 1440×920 | Shell, library, batch/single convert, queue %, settings, editor (fake player), timeline drag/clamp |
| Widget — phone | `test/widgets/phone_layout_test.dart` | host, 412×915 | Bottom nav, compact list/selection, options sheet, progress strip, compact editor + GIF, queue overflow/Share, Android settings — with Android capabilities |
| Widget — player | `test/widgets/player_test.dart` | host, 1440×920 + 412×915 | Player page: autoplay, playlist, controls, keys, scrub, autoplay-next, fullscreen, errors; controller player APIs |
| Unit — Android player | `test/core/android_player_test.dart` | host | ExoPlayer channel contract: ids, fast seek, loop, events → size/ended/error |
| Unit — channels and engines | `test/core/{android_engine_channel,android_player_channel,toolchain,app_controller,engine_edge_cases}_test.dart` | host | `android_engine_channel`: AndroidEngine over the real `reelsmith/engine` channel + AndroidMediaExecutor over the `reelsmith/progress` EventChannel (init, caps, probe errors, pickers, shared payloads, progress/failure/cancel); `android_player_channel`: AndroidPreviewPlayer commands, per-clip reset, dispose, create failure, buildView; `toolchain`: locate (fake AssetBundle, legacy extraction, PATH fallback), missing ffmpeg, `-version` failure; `app_controller`: init/GPU pick/redetect, folder scan, probes, playlist, AI reveal, jobs, output actions; `engine_edge_cases`: GPU encoders, audio fallbacks, WebP, JobFactory/JobQueue edge paths, scanVideoFolder, uniquePath |
| Unit — AI core | `test/core/ai/` | host | 155 tests: privacy guard, parser + providers, tool catalog/validation/executor, transports (loopback `HttpServer`, no external network), assistant service (rounds, limits, review, fallback, cancel), offline planner, settings + `AiServices` + secret store |
| Widget — AI + redesign | `test/widgets/{assistant,settings_ai,redesign}_test.dart` | host, 1440×920 + 412×915 | AI tab (chips, review, Stop, What the AI sees, keyboard on phone), AI settings (keys, models, local-only, Test connection), one accent primary per page, contrast, phone nav inset, tool tabs, media card Play disc |
| Tool | `test/tool/coverage_report_test.dart` | host | lcov parsing/merging of `tool/coverage_report.dart` |
| E2E — FFmpeg (`@Tags(['e2e'])`) | `test/e2e/` | Windows | `ffmpeg_pipeline_test.dart` + `audit_regressions_e2e_test.dart` + `ffmpeg_engine_e2e_test.dart` (FfmpegEngine.create/probe/thumbnails/redetect/explorer args, ThumbnailService cache, toolchain probe timeout) (Opus layouts, mov_text, flip+rotate pixel check, process timeout). Real bundled ffmpeg: every job type, cancel, GPU→CPU fallback, unicode/`&`/`%` paths |
| E2E — Android engine | `integration_test/android_engine_test.dart` | emulator/device | Real Media3/native code: probe, thumbnails, convert H.264/HEVC, edits geometry, resize+mute, stream copy, target size, rotated source, GIF, snapshots, frames, M4A, merges, cancel, unsupported requests |
| E2E — Android app flow | `integration_test/app_flow_test.dart` | emulator/device | Real app UI: add → batch convert → queue 100% → editor ExoPlayer playback → trim → snapshot + GIF → settings; AI chat on-device request → validated edits → Accept → Media3 2 s export; Player: autoplay, seek, loop wrap, rotated portrait size, next, fullscreen + back |
| E2E — Windows app flow | `integration_test/windows_flow_test.dart` (harness step, not -Quick) | Windows host | Real app: FfmpegEngine + libmpv preview playback + AI chat (on-device) "trim from 0:01 to 0:05, speed up 2x and export as mp4" → Accept → FFmpeg job → 2 s output with audio. Keys in MemorySecretStore (never the Credential Manager) |

```powershell
tool\harness.ps1                    # analyze + specs + host tests + FFmpeg e2e
tool\harness.ps1 -Android           # + both Android suites (emulator must be running)
tool\harness.ps1 -Coverage          # + coverage report (see Coverage below)
flutter test --exclude-tags e2e     # host unit + widget (desktop & phone)
flutter test --tags e2e             # FFmpeg e2e
tool\android_e2e.ps1 -Test integration_test\android_engine_test.dart
```

`tool\android_e2e.ps1` generates sample media with the bundled ffmpeg.exe
(landscape H.264, rotated portrait, HEVC 1080p, silent, corrupt) into
`build\e2e_samples`, starts `flutter test`, and pushes the samples into
`/sdcard/Android/data/com.reelsmith.reelsmith/files/samples` once the app has
created that folder (`flutter test` reinstalls the app, which wipes it; if adb
created the folder first the app would be denied access). Tests wait for the
`.ready` marker.

## Coverage
```powershell
tool\coverage.ps1                   # unit + widget + FFmpeg e2e, merged
tool\coverage.ps1 -Quick -Min 80    # host tests only; exit 1 below 80 % line coverage
tool\coverage.ps1 -Open             # open coverage\html\index.html when done
tool\harness.ps1 -Coverage          # the whole harness + coverage report step
dart run tool/coverage_report.dart [--lcov file]... [--out coverage] [--min 80]
```
Reports: `coverage/html/index.html` (per-file drill-down), `coverage/summary.md`
(table), `coverage/lcov.info` (host tests) and `coverage/e2e.info` (e2e).
`flutter test --merge-coverage` needs lcov/Perl, so the e2e run writes its own
tracefile (`--coverage-path coverage/e2e.info`) and `tool/coverage_report.dart`
sums the hits of every tracefile itself: only the Dart SDK is needed. Last
full run: 88.7 % line coverage (6007 / 6774 lines, 51 files); `lib/core/ai` is
≥ 98.9 % per file from `test/core/ai` alone. Platform glue (Kotlin, pickers,
real players) is outside it — use the manual rows in `EDGE_CASES.md`.

## Test doubles (`test/support/fakes.dart`)
* `Fixtures` — ffprobe JSON (MP4, interlaced TS, rotated HEVC + cover art, N/A
  duration WebM, WAV).
* `FakeExecutor` — scripted progress, per-call exit codes, `hold`/`releaseAll`,
  `maxConcurrent`, records `calls` (args) and `tasks` (Android maps), writes
  outputs / partial files.
* `FakePreviewPlayer` — records open/seek (exact + fast)/volume/rate/looping;
  test hooks `emitDuration`, `emitSize`, `emitCompleted`, `emitError`.
* `FakeEngine` + `FakeEngine.androidCaps()` — engine with configurable
  capabilities/roots/executor/commands; records `open`/`share`.
* AI (`test/core/ai/ai_fakes.dart`) — `FakeHost` (an `AiEditorHost` recording edits/exports), `ScriptedTransport` (canned replies via `toolCalls()`, `say()`, `openAiReply()`), `FakePoster` (an `HttpPoster` for transport/widget tests), `clip()` state builder, `androidCaps`. `MemorySecretStore` (`failing` flag) replaces secure storage.


## Writing new tests
1. New FFmpeg option → `command_builder_test.dart`; new Android behaviour →
   `android_engine_test.dart` (host) for the task map **and**
   `integration_test/android_engine_test.dart` for the real result.
2. New queue behaviour → `jobs_test.dart` with `FakeExecutor`.
3. New UI → widget tests at **both** sizes (`pumpApp` 1440×920 and
   `pumpPhone` 412×915). Overflows fail the test automatically.
4. New editor capability → an AI tool in `lib/core/ai/tools.dart` + executor case + planner phrase + tests in `test/core/ai/` (rule 14).
5. Add the case to `EDGE_CASES.md` and the behaviour spec in `SPECS.md`;
   update `specs/` (method-level) per CLAUDE.md.

## Known gaps (manual)
System pickers (SAF / Win32), share sheets, notifications, backgrounding and
drag-drop run outside Flutter's test harness — verify on the emulator/desktop
using the 👁 rows in EDGE_CASES.md.
Also manual: real AI provider calls (need a key), secure storage persistence on
Android Keystore / Windows Credential Manager, and the real IME on the AI tab.
