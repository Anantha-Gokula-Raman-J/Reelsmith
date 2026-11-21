---
name: reelsmith-engine-change
description: Checklist for changing Reelsmith's media engines — FFmpeg command builder, Android task builder, EngineCapabilities, Kotlin Media3/ExoPlayer code, platform channels and PreviewPlayer. Use before editing lib/core/**, lib/platform/android/** or android/app/src/main/kotlin/**.
---

# Engine change checklist

0. **Specs first.** Open `specs/index.md`, then the matching spec's Entry Points and
   Data Flows; read source only for the methods they name, by line range. Update the
   spec + History row in the same change.
1. **Both engines or a capability.** A new option must produce a valid FFmpeg command *and*
   Android task, or be removed from the engine's `EngineCapabilities` so the UI never offers
   it. Invalid combinations throw `CommandException` with a user-readable message.
2. **Pure builders.** FFmpeg args only in `command_builder.dart`; Android maps only in
   `android_task_builder.dart`. Add unit tests in `command_builder_test.dart` /
   `android_engine_test.dart`.
3. **Contracts.** Changing `PreviewPlayer`, `MediaEngine` or a channel means updating every
   implementation: MediaKit, Android, `FakePreviewPlayer` / `FakeEngine` in
   `test/support/fakes.dart`, and the Kotlin handler. Channel payloads stay backward
   compatible where an older shape is still sent.
4. **Progress & duration.** Trim/speed changes update `EditSpec.outputDuration`.
5. **Kotlin safety.** Wrap posted runnables; failures become job errors. Release
   MediaCodec/MediaMuxer/ExoPlayer in `finally`. Guard API levels (minSdk 24).
6. **Real-device proof.** Add/extend `integration_test/android_engine_test.dart` for new
   native behaviour and run `tool\harness.ps1 -Android`.
7. **Specs.** Update `specs/core/*` or `specs/platform/*` + History row.
