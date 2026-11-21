# Contributing to Reelsmith
Thanks for helping make video work simpler and lossless.

## Before you start
Read `CLAUDE.md` (rules of the road), `specs/index.md` and the spec for the area
you are changing. Read source only for the methods a spec names. If behaviour
changes, update the spec (and append a History row) in the same change.

## Development
Install Flutter (stable), the Visual Studio C++ toolchain for Windows builds and
Android Studio / SDK for Android builds. Put `ffmpeg.exe` and `ffprobe.exe` in
`assets/ffmpeg/` (see README "Build"). Then:

```powershell
flutter pub get
powershell -ExecutionPolicy Bypass -File tool\harness.ps1            # format, analyze, specs, licenses, tests, FFmpeg e2e
powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Android   # + on-device tests (emulator running)
```

Keep engine-specific work behind `MediaEngine` (FFmpeg arguments only in
`command_builder.dart`, Android tasks only in `android_task_builder.dart`).
UI colours, radii, spacing and motion come from `lib/ui/tokens.dart`. New UI
needs widget tests at phone (412 dp) and desktop widths.

## Pull requests
Explain the problem, the intended behaviour, edge cases, the tests you ran and
any manual checks left (pickers, notifications, real devices). Include
screenshots for UI changes using sample media, not personal videos or paths.
Do not commit build artifacts, FFmpeg binaries, APKs, signing keys or IDE settings.
Only add dependencies licensed MIT, BSD or Apache-2.0.

## Issues
Include the app version, Windows or Android version and device, the source file's
format (codec, container, resolution), reproduction steps and expected/actual
behaviour. The job log (Queue → Log) helps a lot. Remove personal information
from screenshots and logs.

By contributing, you agree that your contribution may be distributed under this
project's MIT license.
