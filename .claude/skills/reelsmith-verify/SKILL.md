---
name: reelsmith-verify
description: How to verify a Reelsmith change — which harness command to run, how to read failures, Android emulator/device e2e, and known environment pitfalls. Use whenever running tests, the harness, Android e2e, release builds, or diagnosing a red test in this project.
---

# Verifying Reelsmith

## Pick the command (why: full runs take ~8 min with Android, so match scope)
| Change touches | Run |
|---|---|
| docs/specs only | `tool\harness.ps1 -Quick` (format, analyze, specs, licenses, host tests) |
| Dart UI / core | `tool\harness.ps1` (adds real-FFmpeg e2e) |
| lib/platform/android, lib/core/engine, Kotlin, AndroidManifest | `tool\harness.ps1 -Android` with a device in `adb devices` |
| release packaging | add `-Build` |
Fast loop while editing: `flutter test --exclude-tags e2e test/widgets/phone_layout_test.dart`.

Run anything > 2 min in the background and wait for the completion notice.

## Reading failures
- Widget overflow ("A RenderFlex overflowed") fails the test — fix layout, don't loosen the test.
- A widget test that "needs another pump / a delay" to pass usually points at a real UX
  delay or a focus problem (gesture arena waiting on a double tap, shell holding keyboard
  focus). Find the cause before adding pumps.
- `format (check)` → run `tool\harness.ps1 -Fix` (line length 160).
- `specs integrity` → a spec is > 600 lines, misses one of the 6 sections, or has a broken link.
- `licenses` → a dependency's LICENSE isn't MIT / BSD / Apache-2.0 (rule 10). Don't add an
  exception without asking the user.

## Android pitfalls (learned)
- `flutter test integration_test/...` reinstalls the app and wipes app storage; the sample
  pusher in `tool\android_e2e.ps1` waits for the app-created folder — never `adb shell mkdir` it.
- `flutter drive --release` is unsupported for integration tests; e2e runs debug builds.
- Emulator software HEVC encoders cap output near 512 px — not an app bug.
- MIUI: `INSTALL_FAILED_USER_RESTRICTED` needs "Install via USB" on the phone (user's call).
- Play Protect's scanner can hang on Android 7 devices; never disable it for the user.
- Host tests run on Windows: use `Uri.toFilePath(windows: false)` for Android paths.
- Don't run two Android e2e suites at once — they share the samples folder.
- On-device "Pointer … unexpectedly has a HitTestResult" on a `tester.tap` is a known
  framework flake: re-run the suite once; if it repeats, it's real — investigate.
- Run the Android suites whenever a change touches player/size/rotation code: the host
  fakes can't show what the surface producer does (it may rotate frames itself).
