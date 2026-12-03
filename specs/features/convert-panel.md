# Convert options panel spec
Source: lib/features/convert/convert_options_panel.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Stateless view over a `ConvertOptions` value used by both the Media page
(batch) and the editor's Export tab. Every change goes through a local `set`
that calls `normalized()` before `onChanged`. Shows quality preset tiles,
custom CRF slider, target-size field, format/codec/encoder/speed pickers,
audio mode/bitrate, and toggles (10-bit, subtitles, metadata,
keep-original-if-not-smaller). Depends on: core models, `CommandBuilder.encoderName`,
`AppController.backendAvailable`, `AppController.caps`.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `ConvertOptionsPanel` | convert_options_panel.dart:11 | Props: `options`, `onChanged`, `trimmed`, `hasEdits` |
| `ConvertOptionsPanel.build` | convert_options_panel.dart:19 | Render + local `set` (:25: normalize + `caps.sanitize`); every list filtered by `AppController.caps` |
| `_QualityTile.build` | convert_options_panel.dart:229 | Preset tile, disabled with reason |
| `_Toggle.build` | convert_options_panel.dart:298 | Labelled switch row |
| `_NumberFieldState.build` | convert_options_panel.dart:347 | Positive-number text field (MB) |

## 3. Data Flows
- Any change: `ConvertOptionsPanel.build (set, :25) -> ConvertOptions.copyWith -> ConvertOptions.normalized -> EngineCapabilities.sanitize -> onChanged -> AppController.updateSettings` (wired at library_page.dart:396, :547 and editor_page.dart:809)
- Encoder enablement (Windows only, `caps.backendChoice`): `ConvertOptionsPanel.build (:110–111) -> AppController.backendAvailable -> MediaEngine.isAvailable`; `-> CommandBuilder.encoderName`
- Target size: `_NumberFieldState.build (:354) -> ConvertOptionsPanel set (:62) -> ConvertOptions.copyWith(targetSizeMb clamped)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `ConvertOptionsPanel.build` | Render controls | `options`, `onChanged`, `trimmed`, `hasEdits` |
| `_QualityTile.build` | Preset choice | `mode`, `selected`, `onTap`, `disabledReason` |
| `_Toggle.build` | Switch row | `label`, `value`, `onChanged`, `help` |
| `_NumberFieldState.build` | Numeric input | `value`, `onChanged` |

## 5. Edge Cases
- "Original (stream copy)" tile disabled with reason when `hasEdits` (crop/rotate/speed…) (convert_options_panel.dart:37)
- In stream-copy mode codec/encoder/speed pickers hidden; hint differs when `trimmed` (keyframe snapping)
- Codec items not supported by the container are disabled; `normalized()` fixes stale combos
- Encoder items disabled when not detected or no encoder exists for the codec, labelled "(n/a)" (:110–111)
- Custom slider range 0–51 (0–63 for AV1/VP9)
- Target size field accepts digits/dot only and commits only positive values; clamped 0.5–100000 MB (:62, :354)
- Audio bitrate disabled for `none`/`copy`; 10-bit toggle hidden for H.264, copy and when `caps.tenBit` is false (:189)
- Hardware backend shows "retries automatically on CPU" hint
- Capability filtering: qualities (:33), containers (:74), codecs (:86), audio modes (:166), audio bitrate (:172–173), 10-bit (:189), subtitles (:196), metadata (:203); Android shows "Encoded with this device’s hardware encoder (MediaCodec)" instead of Encoder/Speed (:99–101)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Options filtered by engine capabilities; `set` sanitizes via caps; line refs refreshed | ConvertOptionsPanel.build |
| 2026-12-03 | no-vcs | Redesign: `SectionLabel("Quality")`, quality tiles selected with accent ring + accent tint, "Recommended" accent badge | ConvertOptionsPanel.build, _QualityTile.build |
