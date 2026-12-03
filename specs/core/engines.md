# Engines (MediaEngine, FfmpegEngine, AndroidTaskBuilder) spec
Source: lib/core/engine/{media_engine,ffmpeg_engine,android_task_builder}.dart | Language: Dart | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Platform abstraction for media work. `MediaEngine` (media_engine.dart:99) is the
contract both platforms implement: command factory, executor, probe,
thumbnails, capabilities, output roots, file actions. `EngineCapabilities`
(:16) lists what the UI may offer and `sanitize` clamps persisted options.
`FfmpegEngine` (ffmpeg_engine.dart:22) wraps the Windows FFmpeg toolchain.
`AndroidTaskBuilder` (android_task_builder.dart:18) is the pure Android
counterpart of `CommandBuilder`: it implements `MediaCommandFactory` and emits
task maps (`BuiltCommand.task`) executed by the Kotlin engine.
The Android `MediaEngine` implementation lives in `platform/` (see specs/platform/android-dart.md).
Depends on: core/ffmpeg (CommandBuilder, executor, toolchain, thumbnails), core/models.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `MediaEngine` (abstract) | media_engine.dart:99 | label, caps, executor, commands, outputRoots, tempDir, probe, thumbnail, filmstrip (:118), isAvailable, anyHardware, redetect, open/reveal/share |
| `EngineCapabilities.sanitize` | media_engine.dart:72 | Force container/codec/quality/audio/10-bit into caps |
| `EngineCapabilities.sanitizeGif` | media_engine.dart:85 | WebP → GIF where unsupported |
| `EngineCapabilities.ffmpeg` (static) | media_engine.dart (after :55) | Full capability set (Windows, tests) |
| `OutputRoots` | media_engine.dart:90 | videos / pictures / music folders (Android) |
| `EngineException` | media_engine.dart:7 | Engine start failure message |
| `FfmpegEngine.create` | ffmpeg_engine.dart:40 | locate → verify → probeHardware; optional `@visibleForTesting` `locate` (default `FfmpegToolchain.locate`) |
| `FfmpegEngine` ctor | ffmpeg_engine.dart:23 | Optional `@visibleForTesting` `startProcess` (default `Process.start`, used by open/reveal) and `thumbnailDir` (default `%TEMP%Reelsmith	humbs`) |
| `FfmpegEngine.open` / `reveal` / `share` | ffmpeg_engine.dart:87, :94, :105 | explorer.exe (share = reveal) |
| `AndroidTaskBuilder.convert` | android_task_builder.dart:110 | `transform` task: mime, bitrate(+mode), targetBytes, outHeight, trim, crop NDC, geometry, scale, fps, speed, volume, transmux |
| `AndroidTaskBuilder.animated` | android_task_builder.dart:183 | `gif` task |
| `AndroidTaskBuilder.snapshot` | android_task_builder.dart:215 | `snapshot` task |
| `AndroidTaskBuilder.frameSequence` | android_task_builder.dart:232 | `frames` task |
| `AndroidTaskBuilder.sequencePattern` | android_task_builder.dart:261 | `dir/frame_%05d.ext` |
| `AndroidTaskBuilder.extractAudio` | android_task_builder.dart:264 | `transform` with removeVideo + AAC |
| `AndroidTaskBuilder.mergeCopy` / `mergeReencode` | android_task_builder.dart:299, :313 | multi-input `transform` |
| `AndroidTaskBuilder.qualityBitrate` (static) | android_task_builder.dart:49 | bits-per-pixel preset → bps |
| `AndroidTaskBuilder.outputSize` (static) | android_task_builder.dart:57 | output dims after crop/rotate/scale |
| `AndroidTaskBuilder.cropNdc` (static) | android_task_builder.dart:70 | crop rect → Media3 NDC |
| `AndroidTaskBuilder.videoMime` (static) | android_task_builder.dart:26 | codec → MIME |

## 3. Data Flows
- Windows start: `AppController.init -> FfmpegEngine.create -> FfmpegToolchain.locate -> FfmpegToolchain.verify -> FfmpegToolchain.probeHardware -> AppController.attachEngine`
- Engine attach: `AppController.attachEngine -> JobFactory.configure -> EngineCapabilities.sanitize -> EngineCapabilities.sanitizeGif -> SettingsStore.save`
- Settings edit: `ConvertOptionsPanel.build (set) -> EngineCapabilities.sanitize -> AppController.updateSettings -> EngineCapabilities.sanitize`
- Android convert: `JobFactory.convert -> AndroidTaskBuilder.convert -> AndroidTaskBuilder._validate -> EditSpec.validate -> AndroidTaskBuilder._requireEncoder -> AndroidTaskBuilder.outputSize -> AndroidTaskBuilder.qualityBitrate -> AndroidTaskBuilder.cropNdc -> AndroidTaskBuilder._trim -> AndroidTaskBuilder._geometry`
- Android convert (stream copy): `AndroidTaskBuilder.convert -> CommandBuilder.containerAcceptsVideo` (throws for filters / incompatible codec)
- Android GIF: `JobFactory.animated -> AndroidTaskBuilder.animated -> AndroidTaskBuilder._validate -> AndroidTaskBuilder._cropPx -> AndroidTaskBuilder._geometry`
- Android frames: `JobFactory.frames -> AndroidTaskBuilder.sequencePattern`; `JobFactory.frames -> AndroidTaskBuilder.frameSequence -> AndroidTaskBuilder._cropPx`
- Android merge: `JobFactory.merge -> AndroidTaskBuilder.mergeReencode -> AndroidTaskBuilder._requireEncoder -> AndroidTaskBuilder.qualityBitrate -> AndroidTaskBuilder._sequenceTask` | `-> AndroidTaskBuilder.mergeCopy -> AndroidTaskBuilder._sequenceTask`
- Windows file actions: `JobTile / _JobMenu / snackbar -> AppController.openOutput|revealOutput|shareOutput -> FfmpegEngine.open|reveal|share -> Process.start explorer.exe (external)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `EngineCapabilities.sanitize` | Clamp options | `o` |
| `EngineCapabilities.sanitizeGif` | Clamp GIF options | `g` |
| `FfmpegEngine.create` | Build Windows engine | `onStatus` |
| `FfmpegEngine.open` / `reveal` / `share` | Explorer | `path` |
| `AndroidTaskBuilder.convert` | Convert task | `media`, `options`, `output`, `edit` |
| `AndroidTaskBuilder.animated` | GIF task | `media`, `gif`, `output`, `edit` |
| `AndroidTaskBuilder.snapshot` | Snapshot task | `input`, `at`, `format`, `output`, `edit` |
| `AndroidTaskBuilder.frameSequence` | Frames task | `media`, `every`, `format`, `outputPattern`, `edit` |
| `AndroidTaskBuilder.sequencePattern` | Pattern | `dir`, `extension` |
| `AndroidTaskBuilder.extractAudio` | Audio task | `media`, `format`, `output`, `bitrateKbps`, `edit` |
| `AndroidTaskBuilder.mergeCopy` / `mergeReencode` | Merge task | `inputs`, `listFile` / `options`, `output` |
| `AndroidTaskBuilder.qualityBitrate` / `outputSize` / `cropNdc` / `videoMime` | Pure helpers | see table §2 |
| Traced private callees | `_validate` android_task_builder.dart:97, `_requireEncoder` :102, `_trim` :85, `_geometry` :91, `_cropPx` :79, `_codecFactor` :38, `_sequenceTask` :332 | — |
| External callees | `EditSpec.validate` edit_spec.dart:104, `CommandBuilder.containerAcceptsVideo` command_builder.dart:148, `FfmpegToolchain.*` toolchain.dart | — |

## 5. Edge Cases
- `sanitize`: unsupported container → first supported; codec not in caps or not legal for container → first legal codec; unsupported quality → visually lossless; audio mode → auto; 10-bit off when unsupported (media_engine.dart:72–83)
- Android: container ≠ MP4 → "Android saves videos as MP4."; codec not MP4-capable (VP9) or not encodable on device → message listing available encoders (android_task_builder.dart:102–107)
- Quality presets → bpp (H.264 VL 0.14 / high 0.09 / balanced 0.06 / small 0.035; HEVC ×0.62, AV1 ×0.5), clamped 250 kbps–100 Mbps; custom: VL·2^((18−q)/6) (:49–55)
- Target size → `bitrateMode: cbr`, `targetBytes`, kbps = MB·8·1024²/1000·0.97/s − 128 audio, floor 100 + warning; zero duration → exception
- Stream copy → `transmux: true`, no mime; filters → exception; codec not MP4-copyable → exception; trimmed copy warning (keyframes)
- `outputSize` rounds odd dims down to even; rotation 90/270 swaps (:57–68)
- `removeAudio` when muted, `AudioMode.none` or no audio; `audioMime` only for `AudioMode.aac`
- Deinterlace not available on Android → warning only
- GIF: WebP rejected; fps 1–50, colors 2–256; long clips (>30 s) warn; raw frame estimate `gifWorkingBytes` (output size after crop/rotation, width capped at source × 4 B × output s × fps) above `gifBudgetBytes` (1 GiB) → CommandException "This GIF is too large for the phone … Trim the clip or choose a smaller width or frame rate."
- extractAudio: only M4A; mute ignored for audio export; speed/volume applied
- mergeCopy needs identical codec/resolution **and** the same audio (`CommandBuilder.sameAudioLayout`: all/none with audio, codec, channels, sample rate) — a transmuxed sequence can't mix e.g. the mono 44.1 kHz silent pad track with stereo 48 kHz AAC; mergeReencode falls back to H.264 when chosen codec unavailable; lossless/target-size merge quality → visually lossless; canvas = first clip size
- `FfmpegEngine.share` = reveal (no Windows share sheet)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec (Android platform work) | all |
| 2026-12-03 | no-vcs | Audit 02: GIF frame budget (`gifWorkingBytes`, `gifBudgetBytes`) (#9); fast merge audio check (#10); FFmpeg toolchain probe/test-encode/thumbnails kill the child on timeout (`runWithTimeout`, process_timeout.dart) (#13) | AndroidTaskBuilder.animated/mergeCopy, FfmpegToolchain.probe/_testEncode, ThumbnailService.frame |
| 2026-12-04 | no-vcs | FfmpegEngine test seams: optional `startProcess`, `thumbnailDir`, `create(locate:)` (all `@visibleForTesting`, defaults unchanged); line refs refreshed | FfmpegEngine ctor/create/open/reveal/share |
