# Testing

## Suites

| Suite | Path | Runs on | What |
|---|---|---|---|
| Unit | `test/core/` | host | FFmpeg command builder, Android task builder, progress parser, media parsing (ffprobe + Android maps), path utils (Windows + POSIX), queue (fake executor), job factory (user locations + fixed roots), settings, capabilities, Android channel executor contract, controller engine attach |
| Widget — desktop | `test/widgets/app_widgets_test.dart` | host, 1440×920 | Shell, library, batch/single convert, queue %, settings, editor (fake player), timeline drag/clamp |
| Widget — phone | `test/widgets/phone_layout_test.dart` | host, 412×915 | Bottom nav, compact list/selection, options sheet, progress strip, compact editor + GIF, queue overflow/Share, Android settings — with Android capabilities |
| Widget — player | `test/widgets/player_test.dart` | host, 1440×920 + 412×915 | Player page: autoplay, playlist, controls, keys, scrub, autoplay-next, fullscreen, errors; controller player APIs |
| Unit — Android player | `test/core/android_player_test.dart` | host | ExoPlayer channel contract: ids, fast seek, loop, events → size/ended/error |
| E2E — FFmpeg (`@Tags(['e2e'])`) | `test/e2e/` | Windows | Real bundled ffmpeg: every job type, cancel, GPU→CPU fallback, unicode/`&`/`%` paths |
| E2E — Android engine | `integration_test/android_engine_test.dart` | emulator/device | Real Media3/native code: probe, thumbnails, convert H.264/HEVC, edits geometry, resize+mute, stream copy, target size, rotated source, GIF, snapshots, frames, M4A, merges, cancel, unsupported requests |
| E2E — Android app flow | `integration_test/app_flow_test.dart` | emulator/device | Real app UI: add → batch convert → queue 100% → editor ExoPlayer playback → trim → snapshot + GIF → settings; Player: autoplay, seek, loop wrap, rotated portrait size, next, fullscreen + back |

```powershell
tool\harness.ps1                    # analyze + specs + host tests + FFmpeg e2e
tool\harness.ps1 -Android           # + both Android suites (emulator must be running)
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

## Writing new tests
1. New FFmpeg option → `command_builder_test.dart`; new Android behaviour →
   `android_engine_test.dart` (host) for the task map **and**
   `integration_test/android_engine_test.dart` for the real result.
2. New queue behaviour → `jobs_test.dart` with `FakeExecutor`.
3. New UI → widget tests at **both** sizes (`pumpApp` 1440×920 and
   `pumpPhone` 412×915). Overflows fail the test automatically.
4. Add the case to `EDGE_CASES.md` and the behaviour spec in `SPECS.md`;
   update `specs/` (method-level) per CLAUDE.md.

## Known gaps (manual)
System pickers (SAF / Win32), share sheets, notifications, backgrounding and
drag-drop run outside Flutter's test harness — verify on the emulator/desktop
using the 👁 rows in EDGE_CASES.md.
