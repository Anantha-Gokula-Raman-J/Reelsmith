# Settings page spec
Source: lib/features/settings/settings_page.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Edits `AppSettings` through `AppController.updateSettings`. Output: Windows
shows location (subfolder / same folder / custom), Android shows the fixed
shared folders (`caps.customOutputFolder` false); both show suffix and
overwrite policy (stacked on phones). Behaviour: recursive scan,
open-folder-when-done (only with `caps.revealInFolder`), parallel jobs 1–4.
Appearance: theme. Encoders: Windows codec × backend matrix with re-detect;
Android `_DeviceEncoders` list. About: version, engine label, licenses.
Depends on: app (`AppScope`, `AppController`, `Brand`), library helpers, core options. External: `file_picker`.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `SettingsPage.build` | settings_page.dart:15 | All sections (compact padding/stacking) |
| `_EncoderMatrix.build` | settings_page.dart:235 | Windows matrix + Re-detect |
| `_DeviceEncoders.build` | settings_page.dart:317 | Android encoder list |
| `_TextSettingState.build` | settings_page.dart:308 | Bound text field |

## 3. Data Flows
- Output settings: `SettingsPage.build (setOut :20) -> AppSettings.copyWith -> AppController.updateSettings -> SettingsStore.save`
- Custom folder (Windows): `SettingsPage.build (:92) -> FilePicker.platform.getDirectoryPath (external) -> setOut`
- Behaviour/theme/concurrency: `SettingsPage.build (:127, :134, :162, :181) -> AppController.updateSettings`
- Re-detect: `_EncoderMatrix.build (:280) -> AppController.redetect -> MediaEngine.redetect -> AppController.attachEngine`
- Fixed roots text: `SettingsPage.build -> outputLocationText (library_page.dart:453)`
- Licenses: `SettingsPage.build -> showLicensePage (Flutter)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `SettingsPage.build` | Settings UI | — |
| `_EncoderMatrix.build` | Windows encoders | `controller` |
| `_DeviceEncoders.build` | Android encoders | `controller` |
| `_TextSettingState.build` | Text setting | `value`, `onChanged` |

## 5. Edge Cases
- Location picker/subfolder/custom folder only when `caps.customOutputFolder` (:57, :76, :85); otherwise "Saved to your shared folders"
- Open-folder-when-done only with `caps.revealInFolder` (:129)
- Parallel-jobs hint differs per platform (phones: 1 usually fastest)
- Empty subfolder name → `Converted` at planning time
- Re-detect may downgrade the backend to CPU via `attachEngine`
- About shows `AppController.toolMessage` (engine label)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Caps-driven output/behaviour sections, `_DeviceEncoders`, `AppController.redetect`, compact stacking; line refs refreshed | SettingsPage.build, _EncoderMatrix.build, _DeviceEncoders.build |
