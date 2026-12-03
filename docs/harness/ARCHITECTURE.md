# Architecture

## Goals that shape the design

* **Quality first.** "Compress without losing quality" means two concrete paths:
  *stream copy* (bit-identical, container/trim only) and *visually lossless*
  constant-quality encoding (CRF/CQ on FFmpeg; bits-per-pixel targets on
  Android MediaCodec).
* **One pipeline for everything.** Convert, GIF, snapshot, frames, audio and
  merge are all `Job`s in one `JobQueue`, so progress, cancel, retry,
  GPU→CPU fallback and cleanup behave identically everywhere.
* **One app, two engines.** Dart UI/core is shared; platform media work sits
  behind `MediaEngine` (Windows: FFmpeg processes, Android: Media3 in Kotlin).
* **Pure core, thin shell.** Decisions about commands/tasks are pure
  functions; processes, channels, files and widgets are at the edges.

## Layers

```mermaid
flowchart TD
  subgraph UI["features/* + app/ (Flutter, adaptive: desktop sidebar / phone bottom nav)"]
    Lib[Media page] --> Ctl
    Ed[Editor] --> Ctl
    Q[Queue] --> Ctl
    Set[Settings] --> Ctl
    Pl[Player] --> Ctl
    Ed -- AI tab --> AS[AssistantService · core/ai]
    Ed -- playback --> PP[PreviewPlayer]
    Pl -- playback --> PP
    DS[ui/tokens.dart · Astryx theme] -.styles.-> Lib
  end
  AS -- text only, PrivacyGuard --> TR[ChatTransport · OpenAI-compatible / Anthropic / OfflinePlanner]
  AS -- validated tool calls --> REG[AiToolRegistry + AiToolExecutor] --> HOST[AiEditorHost = EditorViewState]
  HOST --> Ctl
  AS -.keys.-> SS[(SecretStore · Keystore / Credential Manager)]
  Ctl[AppController] --> JF[JobFactory · output planning]
  Ctl --> JQ[JobQueue · concurrency · cancel · fallback]
  Ctl --> EN[MediaEngine]
  JF --> MCF[MediaCommandFactory]
  MCF --> CB[CommandBuilder · PURE · FFmpeg args]
  MCF --> ATB[AndroidTaskBuilder · PURE · Media3 task maps]
  JQ --> EX[MediaExecutor]
  EN --> FE[FfmpegEngine · Windows]
  EN --> AE[AndroidEngine · Android]
  FE --> PFE[ProcessFfmpegExecutor] -->|Process.start, no shell| FF[(ffmpeg.exe)]
  AE --> AME[AndroidMediaExecutor] -->|MethodChannel reelsmith/engine + EventChannel progress| KT[ReelsmithEngine.kt]
  KT --> M3[(Media3 Transformer)]
  KT --> MMR[(MediaMetadataRetriever · GifEncoder)]
  PP --> MK[media_kit / libmpv · Windows]
  PP --> APP[AndroidPreviewPlayer] -->|reelsmith/player| EXO[(ExoPlayer → SurfaceProducer texture)]
```

Dependency rule: arrows point down. `core/` never imports `app/`, `features/`
or `platform/`; `command_builder.dart`, `android_task_builder.dart` and
`progress_parser.dart` do no I/O. `core/ai` imports only `core/` (models, engine caps, settings) and Flutter foundation; the editor implements `AiEditorHost` and the UI only renders `AssistantService`.

## Engine contract (`lib/core/engine/media_engine.dart`)

| Member | FFmpeg (Windows) | Android |
|---|---|---|
| `commands` | `CommandBuilder` | `AndroidTaskBuilder(encoders)` |
| `executor` | `ProcessFfmpegExecutor` (stdout `-progress`) | `AndroidMediaExecutor` (channel, `fraction` events) |
| `probe` | ffprobe JSON → `MediaInfo.parse` | MediaExtractor + MMR → `MediaInfo.fromAndroid` |
| `thumbnail`/`filmstrip` | ffmpeg JPEG cache | MMR `getScaledFrameAtTime` JPEG cache |
| `outputRoots` | null (user-chosen location) | Movies/Pictures/Music/Reelsmith |
| `caps` | everything | MP4; device encoders; GIF only; AAC; share instead of reveal |
| `open`/`reveal`/`share` | explorer.exe | ACTION_VIEW / ACTION_SEND via MediaStore URI |

`EngineCapabilities.sanitize` clamps persisted settings to the engine;
widgets read `AppController.caps` to hide unsupported choices.

## Key flows

### Batch convert
1. `AppController.convert(selected)` → `JobFactory.convert` per item.
2. `planOutput` picks a path (Windows: `Mp4Files` subfolder by default;
   Android: Movies/Reelsmith), sanitizes it, avoids sources/reserved/existing.
3. The engine's `MediaCommandFactory.convert` validates the `EditSpec` and
   builds args (FFmpeg) or a task map (Android). `CommandException` → job is
   created **failed** with that message.
4. GPU backend on Windows → a CPU fallback command is built too.
5. `JobQueue` runs ≤ `concurrency` jobs; the executor streams progress
   (`out_time` or `fraction`) → `job.progress/speed/eta`.
6. On exit: verify output, optional keep-original-if-larger, delete partials
   on failure/cancel, callbacks (snackbar, taskbar / Android notification).

### Android task execution (`ReelsmithEngine.kt`)
* `transform` → `EditedMediaItem`(clip, remove audio/video, effects: `Crop`
  (NDC), `ScaleAndRotateTransformation`, `Presentation`, `FrameDropEffect`,
  `ChannelMixingAudioProcessor`, speed via `SpeedProvider`) → `Composition`
  (multi-clip sequences declare track types so silent clips get silence) →
  `Transformer` (mime, bitrate/bitrate mode, trim optimisation for stream copy).
  Target-size jobs get one corrective pass if the encoder overshoots >8%.
* `gif` → frames via MMR (crop/rotate/flip/scale on bitmaps) → global
  median-cut palette from all frames → dithering → GIF89a/LZW.
* `snapshot`/`frames` → MMR `OPTION_CLOSEST` frames → PNG/JPEG/WebP.
* A foreground service (`ProcessingService`, mediaProcessing/dataSync) keeps
  the process alive and shows progress while jobs run.
* Every task path catches exceptions and reports a job failure — nothing may
  escape a posted runnable.

### AI chat editing (`lib/core/ai`, `lib/features/assistant`)
Editor AI tab → `AssistantService.send` → per round: system prompt + clip
JSON (`AiClipState.describe`, no file name/path) + trimmed history + tool
schemas → `PrivacyGuard` (text only) → `ChatTransport` (`OpenAiCompatibleTransport`
for OpenAI/Gemini/OpenRouter/custom, `AnthropicTransport`, or the network-free
`OfflinePlanner`) → reply → `ToolCallParser` → `AiToolRegistry.validate`
(types, ranges, cross-field rules, engine caps) → `AiToolExecutor` →
`AiEditorHost` (`EditorViewState`) → `EditSpec` (trim/crop/preview/Adjust
update) or `AppController.convert/animated/snapshot/extractAudio` → `JobQueue`.
* The model never sees media or names: results are scrubbed, every network
  payload is checked twice (service and transport) and logged in memory for
  **What the AI sees**.
* Limits: 6 rounds, 12 tool calls, 24 history messages per turn; a cancel
  token force-closes the HTTP client.
* Review: the pre-turn `EditSpec` is kept until Accept / Reject / the next message.
* Fallback: missing key/URL or network failure finishes the turn on the
  `OfflinePlanner`.
* Secrets: `AiServices` reads `SecretStore` (`flutter_secure_storage`: Android
  Keystore, Windows Credential Manager) per request; settings JSON holds only
  mode, model ids, custom base URL and the local-only flag.
* The Android `INTERNET` permission exists only for the assistant; media
  processing stays offline. The user chooses the external provider.
* New editor capability → a tool in `tools.dart`, an executor case, a planner
  phrase and tests (rule 14 in `CLAUDE.md`). Spec: `specs/core/ai.md`.

### Progress semantics
* Per job: `out_time / expectedDuration` or the engine's `fraction`, capped
  at 99.5 % until the job succeeds, then 100 %. Never decreases.
* Overall: duration-weighted mean of all jobs in the list.
* Windows taskbar progress; Android foreground notification + in-app strip.

### Toolchain / engine start
* Windows: ffmpeg next to the exe (the CMake install step copies
  `assets/ffmpeg/*.exe` there; they are not Flutter assets, so the APK never
  carries them) → legacy extracted asset in `%LOCALAPPDATA%\Reelsmith\bin` → PATH;
  GPU encoders verified by real 2-frame encodes.
* Android: `init` reports SDK, MediaCodecList video encoders and public
  folders, and creates the app's external files dir.

## State management
`AppController` (ChangeNotifier) via `AppScope`. `JobQueue` is a separate
ChangeNotifier so progress only rebuilds queue views, the sidebar and the
phone progress strip. Editor playhead uses a `ValueNotifier`.

## Layout
`isCompact(context)` (< 720 dp) switches every page: bottom `NavigationBar`
+ progress strip, card list with selection badges and a convert bar +
options bottom sheet, stacked editor (preview ≤ 32% height, timeline, tabs),
overflow menus in the queue, stacked settings.

## Persistence
Settings JSON (Windows `%LOCALAPPDATA%\Reelsmith`, Android app files dir),
atomic tmp+rename, sanitized on load and on engine attach. Thumbnail caches
in the temp/cache dir.

## Third-party
| Package | License | Why |
|---|---|---|
| media_kit / media_kit_video / media_kit_libs_windows_video | MIT | Windows preview (libmpv) |
| androidx.media3 (transformer, effect, exoplayer, common) | Apache-2.0 | Android transcoding + preview |
| Astryx design tokens (values only, re-implemented in Dart; ember accent) | MIT | UI design system (lib/ui/tokens.dart) |
| androidx.core | Apache-2.0 | Notifications, FileProvider |
| file_picker | MIT | Windows open/folder dialogs |
| flutter_secure_storage (+ platform packages) | BSD-3-Clause | AI API keys in Android Keystore / Windows Credential Manager |
| desktop_drop | MIT | Windows drag & drop |
| window_manager | MIT | Windows min size, taskbar progress, close guard |
| image (dev only) | MIT | Procedural icon generation |
| FFmpeg (bundled binary, Windows only) | GPL-3.0 | Separate process |
