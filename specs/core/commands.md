# Commands (CommandBuilder, MediaCommandFactory) spec
Source: lib/core/ffmpeg/command_builder.dart | Language: Dart | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Defines the engine-neutral `MediaCommandFactory` interface (command_builder.dart:43)
and `BuiltCommand` (:16: `args`, `task`, `expectedDuration`, `warnings`,
`tempFiles`, `isRunnable` :28). `CommandBuilder` (:76) is the FFmpeg
implementation: pure translation of options + `MediaInfo` + `EditSpec` into
FFmpeg argument lists. The Android implementation is `AndroidTaskBuilder`
(specs/core/engines.md). Every FFmpeg command begins with `_common` (:79) and
ends with the output path. Invalid combinations throw `CommandException` (:8).
Depends on: models, util/time_format (`ffmpegTimestamp`).

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `MediaCommandFactory` (interface) | command_builder.dart:43–66 | convert, animated, snapshot, frameSequence, extractAudio, mergeCopy, mergeReencode, sequencePattern |
| `BuiltCommand.task` / `isRunnable` | command_builder.dart:25, :28 | Non-FFmpeg task map / something to execute |
| `convert` | command_builder.dart:229 | Compress/convert/remux, with optional edits |
| `animated` | command_builder.dart:413 | GIF (palette) or animated WebP |
| `snapshot` | command_builder.dart:466 | One full-res frame at a timestamp |
| `frameSequence` | command_builder.dart:484 | Numbered images every N seconds |
| `imageSequencePattern` (static) / `sequencePattern` | command_builder.dart:513, :516 | `%`-safe `frame_%05d.ext` pattern |
| `thumbnail` | command_builder.dart:519 | Small JPEG args (posters/filmstrip) |
| `extractAudio` | command_builder.dart:544 | Audio to MP3/AAC/WAV/FLAC/Opus/copy |
| `mergeCopy` | command_builder.dart:585 | Concat demuxer, stream copy |
| `mergeReencode` | command_builder.dart:606 | Normalizing concat filter |
| `encoderName` (static) | command_builder.dart:86 | codec × backend → encoder or null |
| `qualityValue` (static) | command_builder.dart:105 | CRF/CQ ladder |
| `containerAcceptsVideo/Audio` (static) | command_builder.dart:148, :157 | Stream-copy legality (also used by AndroidTaskBuilder) |
| `videoFilters` / `atempoChain` / `audioFilters` (static) | command_builder.dart:170, :194, :209 | EditSpec → filter chains |
| `concatListEntry` (static) | command_builder.dart:581 | Escape path for concat list |
| `sameAudioLayout` / `fastMergeAudioMessage` / `opusChannelLayouts` (static) | command_builder.dart (merge / audio sections) | Fast-merge audio check (both engines); libopus-legal layout filter |

## 3. Data Flows
- Convert (re-encode): `JobFactory.convert -> CommandBuilder.convert -> EditSpec.validate -> EditSpec.outputDuration -> CommandBuilder._inputTrim -> CommandBuilder.videoFilters -> CommandBuilder._videoEncoderArgs -> CommandBuilder.encoderName -> CommandBuilder.qualityValue`
- Convert audio branch: `CommandBuilder.convert -> CommandBuilder.audioFilters -> CommandBuilder.atempoChain -> CommandBuilder.containerAcceptsAudio -> CommandBuilder._defaultAudioFor`
- Convert (stream copy): `CommandBuilder.convert -> CommandBuilder.containerAcceptsVideo`
- Backend can't encode codec: `CommandBuilder._videoEncoderArgs -> CommandBuilder.encoderName (null) -> encoderName(cpu)` + warning
- GIF/WebP: `JobFactory.animated -> CommandBuilder.animated -> EditSpec.validate -> CommandBuilder.videoFilters -> CommandBuilder._inputTrim`
- Snapshot: `JobFactory.snapshot -> CommandBuilder.snapshot -> CommandBuilder.videoFilters`
- Frames: `JobFactory.frames -> CommandBuilder.sequencePattern -> CommandBuilder.imageSequencePattern`; `JobFactory.frames -> CommandBuilder.frameSequence -> CommandBuilder.videoFilters`
- Audio: `JobFactory.audio -> CommandBuilder.extractAudio -> CommandBuilder.audioFilters -> CommandBuilder._inputTrim`
- Fast merge: `JobFactory.merge -> CommandBuilder.mergeCopy -> CommandBuilder.sameAudioLayout -> CommandBuilder.concatListEntry`
- Re-encode merge: `JobFactory.merge -> CommandBuilder.mergeReencode -> CommandBuilder._videoEncoderArgs`
- Thumbnails: `ThumbnailService.frame -> CommandBuilder.thumbnail`
- HW detection: `FfmpegToolchain.probeHardware -> CommandBuilder.encoderName`
- Android stream-copy check: `AndroidTaskBuilder.convert -> CommandBuilder.containerAcceptsVideo`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `CommandBuilder.convert` | Convert/remux command | `media`, `options`, `output`, `edit` |
| `CommandBuilder.animated` | GIF/WebP | `media`, `gif`, `output`, `edit` |
| `CommandBuilder.snapshot` | Single frame | `input`, `at`, `format`, `output`, `edit` |
| `CommandBuilder.frameSequence` | Image sequence | `media`, `every`, `format`, `outputPattern`, `edit` |
| `CommandBuilder.sequencePattern` / `imageSequencePattern` | Pattern | `dir`, `extension` |
| `CommandBuilder.thumbnail` | Thumbnail args | `input`, `at`, `height`, `output` |
| `CommandBuilder.extractAudio` | Audio export | `media`, `format`, `output`, `bitrateKbps`, `edit` |
| `CommandBuilder.mergeCopy` / `mergeReencode` | Join | `inputs`, `listFile` / `options`, `output` |
| `CommandBuilder.encoderName` / `qualityValue` / `containerAcceptsVideo` / `containerAcceptsAudio` | Lookups | see §2 |
| `CommandBuilder.videoFilters` / `audioFilters` / `atempoChain` / `concatListEntry` | Helpers | `edit` / `speed` / `path` |
| Traced private callees | `_inputTrim` :219, `_videoEncoderArgs` :321, `_defaultAudioFor` :319 | — |
| External callees | `EditSpec.validate` edit_spec.dart:104, `EditSpec.outputDuration` :97, `ffmpegTimestamp` time_format.dart:24 | — |

## 5. Edge Cases
- Edit validation fails → `CommandException(problems.first)` (command_builder.dart:233, :416)
- No video and no audio → exception (:234); `animated` without video (:414)
- Lossless + video filter → exception (:254); container can't hold source codec → exception suggesting MKV (:257)
- Lossless + trim → keyframe warning + `-avoid_negative_ts make_zero` (:263)
- Subtitles only for MKV (:247); `mov_text` subtitles (MP4 timed text, which Matroska rejects) are converted per stream (`-c:s:N srt`, others `copy`) when `MediaInfo.subtitleCodecs` is known; otherwise `-c:s copy`
- Audio re-encoded for speed/volume (:286), incompatible codec (:290), WebM → Opus (:294); AVI uses MP3
- Opus never goes into MOV/AVI (muxers reject it): warning + AAC (MOV) / MP3 (AVI)
- Every libopus encode (convert, extractAudio) ends its `-af` chain with `CommandBuilder.opusChannelLayouts` (`aformat=channel_layouts=7.1|5.1|5.0|quad|3.0|stereo|mono`): AC3/EAC3/DTS `5.1(side)` would otherwise fail with "Invalid channel layout"
- Backend lacks codec → CPU + warning (:325); 10-bit ignored for H.264 (:330)
- Target size with zero duration → exception (:338); < 100 kbps → floor + warning (:343)
- GIF clip > 60 s warning (:420); width capped at source
- Frame interval ≤ 0 → exception (:491); `%` in folder doubled (:513)
- Extract audio with no audio → exception (:551); copy ignores edits + warning (:556)
- Merge < 2 inputs (:586, :607); fast merge with differing codec/size (:591) or different audio (`sameAudioLayout`: one with / one without audio, first-audio codec, channels, known sample rate — the concat demuxer keeps only the first file's streams) → "Use Re-encode merge" (`fastMergeAudioMessage`, shared with AndroidTaskBuilder); re-encode with video-less input (:608); silent inputs get `anullsrc`
- Whole-file trim emits no `-ss/-t`; crop forced even; rotate 180 = hflip+vflip; atempo stages within 0.5–2
- Filter order: deinterlace → crop → **flip → rotate** → scale → fps → speed. Flips come before `transpose` so the file matches the editor preview (`RotatedBox(Transform.flip(video))`) and Android (`postScale` then `postRotate`); `hflip,transpose=clock` ≠ `transpose=clock,hflip`
- `BuiltCommand.isRunnable` false for jobs failed at creation (empty args, no task) — Queue hides Retry

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Added `MediaCommandFactory` interface, `BuiltCommand.task`/`isRunnable`, `sequencePattern`; line numbers refreshed (+~37) | MediaCommandFactory, BuiltCommand, CommandBuilder.sequencePattern, all line refs |
| 2026-12-03 | no-vcs | Audit 02 fixes: flip before rotate (#5); Opus → AAC/MP3 for MOV/AVI (#2); `opusChannelLayouts` aformat on every Opus encode (#3); mov_text → SRT per stream for MKV (#4); fast merge checks audio (`sameAudioLayout`, `fastMergeAudioMessage`) (#10). Line refs after :170 shifted by ~+10–40 | videoFilters, convert, extractAudio, mergeCopy, sameAudioLayout, opusChannelLayouts |
