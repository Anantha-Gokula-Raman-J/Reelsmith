# Settings page spec
Source: lib/features/settings/settings_page.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Edits `AppSettings` through `AppController.updateSettings`. Output: Windows
shows location (subfolder / same folder / custom), Android shows the fixed
shared folders (`caps.customOutputFolder` false); both show suffix and
overwrite policy (stacked on phones). Behaviour: recursive scan,
open-folder-when-done (only with `caps.revealInFolder`), parallel jobs 1–4.
Appearance: theme. AI assistant (`AiSettingsSection`, after Appearance): provider
radio cards with tagline + "Key saved" badge; for the selected provider an obscured key
field (paste-prefix detection offers "Use it for {provider}" and saves it there), Save key
(tonal accent — Settings keeps no filled primary) / Remove key, key state text (the key is
never shown again), model chips + custom model id + "Use model" (`AiProviders.allows`;
OpenRouter free only), API address for "Other provider" (`AiProviders.chatEndpoint`), the
"Never use online AI" switch, Test connection (progress + result text) and the privacy
note. Keys go through `AiServices` (secure storage). Encoders: Windows codec × backend matrix with re-detect;
Android `_DeviceEncoders` list. About: version, engine label, licenses.
Depends on: app (`AppScope`, `AppController`, `Brand`), library helpers, core options. External: `file_picker`.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `SettingsPage.build` | settings_page.dart:15 | All sections (compact padding/stacking) |
| `_EncoderMatrix.build` | settings_page.dart:235 | Windows matrix + Re-detect |
| `_DeviceEncoders.build` | settings_page.dart:317 | Android encoder list |
| `_TextSettingState.build` | settings_page.dart:308 | Bound text field |
| `AiSettingsSection` / `_AiSettingsSectionState.build` | ai_settings_section.dart:11, :176 | AI assistant card (keys `aiProvider:<mode>`, `aiKeyField`, `aiSaveKey`, `aiRemoveKey`, `aiKeySaved`, `aiDetectBox`, `aiUseDetected`, `aiModel:<id>`, `aiModelField`, `aiUseModel`, `aiBaseUrl`, `aiSaveUrl`, `aiLocalOnly`, `aiTest`, `aiTestResult`, `aiEffective`) |
| `_AiSettingsSectionState._saveKey` / `_removeKey` / `_useDetected` / `_useModel` / `_saveUrl` / `_runTest` | ai_settings_section.dart:91, :118, :108, :129, :144, :158 | Key store, provider switch, model id, base URL, connection test |
| `_ProviderCard.build` | ai_settings_section.dart:457 | Radio card (accent ring + tint when selected) |

## 3. Data Flows
- Output settings: `SettingsPage.build (setOut :20) -> AppSettings.copyWith -> AppController.updateSettings -> SettingsStore.save`
- Custom folder (Windows): `SettingsPage.build (:92) -> FilePicker.platform.getDirectoryPath (external) -> setOut`
- Behaviour/theme/concurrency: `SettingsPage.build (:127, :134, :162, :181) -> AppController.updateSettings`
- Re-detect: `_EncoderMatrix.build (:280) -> AppController.redetect -> MediaEngine.redetect -> AppController.attachEngine`
- Fixed roots text: `SettingsPage.build -> outputLocationText (library_page.dart:453)`
- Licenses: `SettingsPage.build -> showLicensePage (Flutter)`
- AI provider: `_ProviderCard (tap) -> _AiSettingsSectionState._select -> AppController.updateSettings(aiMode)`
- AI key: `aiSaveKey -> _saveKey -> AiServices.saveKey -> SecretStore.write`; `aiRemoveKey -> AiServices.removeKey`; paste → `_onKeyChanged -> AiProviders.detect -> aiUseDetected -> _useDetected (switch mode + save)`
- AI model / URL / local-only: `_useModel -> AppSettings.withAiModel`; `_saveUrl -> AppSettings.copyWith(aiCustomBaseUrl)`; `aiLocalOnly -> copyWith(aiLocalOnly)`
- Test connection: `aiTest -> _runTest -> AiServices.testConnection (one round, no tools) -> result text`
- Reveal: `AppController.openAiSettings -> _AiSettingsSectionState.initState -> takeAiSettingsReveal -> Scrollable.ensureVisible`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `SettingsPage.build` | Settings UI | — |
| `_EncoderMatrix.build` | Windows encoders | `controller` |
| `_DeviceEncoders.build` | Android encoders | `controller` |
| `_TextSettingState.build` | Text setting | `value`, `onChanged` |
| `AiSettingsSection` | AI assistant settings | — (reads `AppScope.ai`) |

## 5. Edge Cases
- Location picker/subfolder/custom folder only when `caps.customOutputFolder` (:57, :76, :85); otherwise "Saved to your shared folders"
- Open-folder-when-done only with `caps.revealInFolder` (:129)
- Parallel-jobs hint differs per platform (phones: 1 usually fastest)
- Empty subfolder name → `Converted` at planning time
- Re-detect may downgrade the backend to CPU via `attachEngine`
- About shows `AppController.toolMessage` (engine label)
- AI: a stored key is never read back into the UI; only "Key saved" + a hint; storage failure → "Could not save that key…"
- AI: local-only on with an online provider selected → warning line; effective label "Editor uses: On-device only"
- AI: phone stacks field + button (`withAction`); the test result wraps below the button

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Caps-driven output/behaviour sections, `_DeviceEncoders`, `AppController.redetect`, compact stacking; line refs refreshed | SettingsPage.build, _EncoderMatrix.build, _DeviceEncoders.build |
| 2026-12-03 | no-vcs | AI assistant section (`AiSettingsSection`): providers, keys, model, base URL, local-only, test connection, privacy note; reveal from the editor | SettingsPage.build, AiSettingsSection.* |
| 2026-12-03 | no-vcs | Redesign: `PageHeader` with context line, cards with `IconDisc` titles, token spacing | SettingsPage.build |
