# Models (MediaInfo, options, EditSpec) spec
Source: lib/core/models/{media_info,options,edit_spec}.dart | Language: Dart | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Immutable value types shared across the app. `MediaInfo.parse` decodes
ffprobe JSON defensively. `options.dart` defines all user choices with
`copyWith`/JSON and `ConvertOptions.normalized()` keeping codec/container legal.
`EditSpec` describes trim/crop/rotate/flip/scale/fps/speed/volume/mute/deinterlace,
validates them and computes the output duration used for progress %.
No dependencies beyond `dart:convert`.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `MediaInfo.parse` | media_info.dart:109 | ffprobe JSON → model |
| `MediaInfo.fromAndroid` | media_info.dart:45 | Android probe map → model (display name, MIME → codec) |
| `MediaInfo.codecFromMime` | media_info.dart:80 | `video/avc` → h264, `audio/mp4a-latm` → aac, … |
| `MediaInfo.name` / `displayName` | media_info.dart:39, :26 | Display/stem name (content URIs have no file name) |
| `MediaInfo.displaySize` | media_info.dart:102 | Size after rotation metadata |
| `VideoStreamInfo.fromJson` | media_info.dart:176 | Codec, size, fps, rotation, bit depth, interlace |
| `AudioStreamInfo.fromJson` | media_info.dart:219 | Codec, channels, rate |
| `parseFrameRate` | media_info.dart:228 | `30000/1001`, `25`, `0/0` |
| `ConvertOptions.normalized` | options.dart:134 | Force a codec legal for the container |
| `ConvertOptions.toJson` / `fromJson` | options.dart:169, :185 | Persistence with clamping |
| `OutputSettings.toJson` / `fromJson` | options.dart:229, :237 | Persistence |
| `OutputContainer.supportedCodecs` | options.dart:39 | Container → codecs |
| `GifOptions.estimateBytes` | options.dart:302 | UI size hint |
| `GifDither.ffmpegValue` | options.dart:258 | Dither filter value |
| `EditSpec.validate` | edit_spec.dart:104 | Human-readable problems |
| `EditSpec.outputDuration` | edit_spec.dart:97 | Trim length ÷ speed |
| `EditSpec.needsVideoFilter` / `needsAudioFilter` | edit_spec.dart:90, :92 | Stream-copy eligibility |
| `EditSpec.copyWith` | edit_spec.dart:127 | Immutable updates, `clear*` flags, rotation normalized |
| `TrimRange.coversAll` | edit_spec.dart:20 | Whole-file detection (tolerances) |
| `CropRect.evenAligned` / `fitsIn` / `centeredAspect` | edit_spec.dart:38, :40, :43 | 4:2:0-safe crops |

## 3. Data Flows
- Android probe: `AndroidEngine.probe -> MediaInfo.fromAndroid -> MediaInfo.codecFromMime`
- Probe parse: `FfmpegToolchain.probe -> MediaInfo.parse -> VideoStreamInfo.fromJson -> parseFrameRate -> VideoStreamInfo._bitDepthFor`; `MediaInfo.parse -> AudioStreamInfo.fromJson`; `MediaInfo.parse -> _parseSeconds -> _parseInt`
- Settings load: `AppSettings.fromJson -> ConvertOptions.fromJson -> ConvertOptions.normalized`; `AppSettings.fromJson -> OutputSettings.fromJson`
- Options edit: `ConvertOptionsPanel.build (set) -> ConvertOptions.normalized -> AppController.updateSettings -> ConvertOptions.normalized`
- Editor export: `EditorViewState.exportEdit -> EditSpec.copyWith`; `EditorViewState.validationErrors -> EditSpec.validate`
- Command build: `CommandBuilder.convert -> EditSpec.validate -> EditSpec.outputDuration`
- Crop preset: `EditorViewState._adjustTab (chip) -> CropRect.centeredAspect -> CropRect.evenAligned`; drag: `_CropOverlayState._update -> CropRect.evenAligned`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `MediaInfo.parse` | Decode ffprobe output | `path`, `ffprobeJson` |
| `MediaInfo.fromAndroid` / `codecFromMime` | Decode Android probe map | `path`, `m` / `mime` |
| `VideoStreamInfo.fromJson` / `AudioStreamInfo.fromJson` | Stream decode | `s` (JSON map) |
| `parseFrameRate` | Rate parse | `value` |
| `ConvertOptions.normalized` | Legalize | — |
| `ConvertOptions.fromJson` / `OutputSettings.fromJson` | Decode | `j` |
| `GifOptions.estimateBytes` | Size hint | `clip`, `aspect` |
| `EditSpec.validate` | Validate | `duration`, `srcWidth`, `srcHeight` |
| `EditSpec.outputDuration` | Output length | `source` |
| `EditSpec.copyWith` | Update | fields + `clearTrim/clearCrop/clearScale/clearFps` |
| `TrimRange.coversAll` | Whole range? | `total` |
| `CropRect.centeredAspect` / `evenAligned` / `fitsIn` | Crop math | `srcW`, `srcH`, `aspect` |
| Traced private callees | `VideoStreamInfo._bitDepthFor` media_info.dart:203, `_parseSeconds` :242, `_parseInt` :248 | — |

## 5. Edge Cases
- Non-object JSON → `FormatException` (media_info.dart:111–113)
- Cover art streams (`disposition.attached_pic == 1`) skipped (:126)
- Duration: format → first stream → zero; `N/A`, NaN, negative → null (:242–246)
- Rotation from display-matrix side data (negated) or `rotate` tag, normalized to 0–359; `displaySize` swaps on 90/270 (:102–107, :179–187)
- Frame rate `0/0` or `x/0` → null, falls back to `r_frame_rate` (:228–240)
- Bit depth from `bits_per_raw_sample` or `p10le`-style pix_fmt (:203–210)
- Interlaced when `field_order` not progressive/unknown
- Sizes parsed as Dart int (64-bit) — files > 4 GiB OK
- `subtitleCodecs`: codec name per subtitle stream (ffprobe `codec_name`) in source order; default `const []` so existing constructors/`fromAndroid` stay valid (empty = unknown, builder copies); `subtitleCount` unchanged
- `ConvertOptions.fromJson` clamps customQuality 0–63 (AV1/VP9 scale; `CommandBuilder.qualityValue` clamps H.264/HEVC to 51), target size 0.5–100000, audio 32–512 kbps and calls `normalized()` (options.dart:185–203)
- `EditSpec.validate`: start ≥ 0, end > start, end ≤ duration + 50 ms, length ≥ 100 ms, rotation multiple of 90, speed 0.25–4, volume 0–3, fps 1–240, scale 16–8640, crop inside frame (edit_spec.dart:104–125)
- `TrimRange.coversAll` tolerances: start ≤ 20 ms, |total − end| ≤ 40 ms (:20)
- Trim alone does not set `needsVideoFilter` (stream copy can still trim) (:90)
- Crop is in display (post-autorotate) pixel space
- `fromAndroid`: missing fields → 0/defaults; fps ≤ 0 → 30; rotation normalized 0–359; unknown MIME → subtype (media_info.dart:45–78)
- `ConvertOptions` legality on Android is enforced by `EngineCapabilities.sanitize` (specs/core/engines.md)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Added MediaInfo.fromAndroid, codecFromMime, displayName/name; line refs refreshed | MediaInfo |
| 2026-12-03 | no-vcs | Audit 02: `MediaInfo.subtitleCodecs` (#4, backward compatible); customQuality round trip up to 63 (#13); EditSpec order comment now flip → rotate (#5). media_info.dart refs after :33 shift by ~+7 | MediaInfo.parse, ConvertOptions.fromJson |
