# Settings & utilities spec
Source: lib/core/settings/app_settings.dart, lib/core/util/{path_utils,time_format}.dart | Language: Dart | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
`AppSettings` is the persisted preference bundle (convert options, output
settings, GIF options, snapshot/audio formats, concurrency, theme, scan and
open-folder flags, `backendAutoSelected`). `SettingsStore` reads/writes it as
JSON in `%LOCALAPPDATA%\Reelsmith\settings.json`. `path_utils` holds
Windows-aware path helpers (no `package:path`); `time_format` formats/parses
durations, ETAs and sizes. Depends on: models/options.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `SettingsStore.load` | app_settings.dart:113 | Read settings (defaults on any error) |
| `SettingsStore.save` | app_settings.dart:125 | Atomic write (tmp + rename) |
| `AppSettings.copyWith` / `toJson` / `fromJson` | app_settings.dart:40, :66, :83 | Update / encode / decode with clamps |
| `scanVideoFolder` | path_utils.dart:162 | List videos in a folder (optional recursion) |
| `uniquePath` | path_utils.dart:128 | `name (2).ext` avoiding existing + reserved |
| `sanitizeFileName` | path_utils.dart:113 | Windows-safe names |
| `samePath` | path_utils.dart:145 | Case-insensitive equality (Windows `` or POSIX `/`) |
| `fileName`/`baseName`/`extensionOf`/`dirName`/`joinPath` | path_utils.dart:67, :76, :84, :91, :100 | Path parts, separator per platform |
| `debugWindowsPaths` / `_win` / `_sep` | path_utils.dart:56, :58, :59 | Path style follows host OS; tests can force it |
| `isContentUri` | path_utils.dart:64 | Detect Android `content://` URIs |
| `nameFromContentUri` | path_utils.dart:184 | Best-effort name from a SAF/MediaStore URI |
| `isVideoPath` | path_utils.dart:108 | Extension whitelist |
| `longPathSafe` | path_utils.dart:152 | `\\?\` prefix for long Windows paths (no-op on POSIX) |
| `formatClock` / `parseClock` | time_format.dart:9, :33 | Editor timecodes |
| `ffmpegTimestamp` | time_format.dart:24 | Locale-independent `-ss/-t` values |
| `formatEta` / `formatBytes` / `clampDuration` | time_format.dart:48, :59, :72 | UI helpers |

## 3. Data Flows
- Startup load: `_mainWindows | _mainAndroid (AndroidEngine.filesDir) -> SettingsStore(...) -> AppController(constructor) -> SettingsStore.load -> AppSettings.fromJson`
- Save: `AppController.updateSettings -> SettingsStore.save -> AppSettings.toJson`; `AppController.attachEngine -> SettingsStore.save`
- Folder add: `AppController.addPaths -> isContentUri | scanVideoFolder -> isVideoPath -> extensionOf`
- Library name: `LibraryItem.name -> MediaInfo.name | nameFromContentUri | fileName`
- Output naming: `JobFactory.planOutput -> sanitizeFileName -> joinPath -> samePath -> uniquePath`
- Trim args: `CommandBuilder._inputTrim -> ffmpegTimestamp`
- Typed timecode: `_TimeBoxState._commit -> parseClock -> formatClock`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `SettingsStore.load` | Load | — |
| `SettingsStore.save` | Save | `s` |
| `AppSettings.fromJson` / `toJson` / `copyWith` | Codec / update | `j` / — / fields |
| `scanVideoFolder` | Scan | `folder`, `recursive` |
| `uniquePath` | Free name | `desired`, `reserved`, `exists` |
| `sanitizeFileName` | Clean name | `input`, `maxLength` |
| `samePath` | Compare | `a`, `b` |
| `isVideoPath` | Filter | `path` |
| `fileName` / `baseName` / `extensionOf` / `dirName` / `joinPath` / `longPathSafe` | Path parts | `path` |
| `formatClock` / `parseClock` / `ffmpegTimestamp` / `formatEta` / `formatBytes` / `clampDuration` | Time & size | value(s) |

## 5. Edge Cases
- Missing/corrupt settings file or non-map JSON → `const AppSettings()` (app_settings.dart:113–123)
- Unknown enum names → defaults; concurrency clamped 1–4; GIF fps 1–50, colors 2–256; audio bitrate 32–512 (:83–107)
- Save failures are swallowed (settings just don't persist) (:125–135)
- Default output: subfolder `Mp4Files`, rename policy, visually lossless HEVC (options.dart defaults)
- `scanVideoFolder`: missing folder → empty; skips `.`/`~$` names and `.gif`; access denied mid-scan → partial list; sorted case-insensitively (path_utils.dart:162–181)
- `sanitizeFileName`: replaces `<>:"/\|?*` and control chars, strips trailing dots/spaces, prefixes reserved device names (`CON`, `NUL`, `COM1`…), empty → `output`, max 150 chars (:113–126)
- `uniquePath`: case-insensitive vs reserved; throws `StateError` after 100000 tries (:128–141)
- `baseName('.hidden')` keeps the dot name; `dirName('C:\a.mp4')` → `C:\` (:76–98)
- POSIX mode: `/` separators, root `/` for `dirName('/a')`, `longPathSafe` identity; content URIs bypass existence checks in `addPaths`
- `nameFromContentUri`: percent-decodes the last segment, takes text after the last `/` or `:`; numeric ids → `Video <id>`; empty → `Video` (:184–197)
- `parseClock` rejects empty, >3 parts, negatives, NaN/Infinity; accepts `,` decimals (time_format.dart:33–46)
- `ffmpegTimestamp` clamps negatives to `0.000` and always uses `.` (:24–30)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Path utils made platform-aware (Windows + POSIX/Android), added isContentUri, nameFromContentUri, debugWindowsPaths; line refs refreshed | path_utils.* |
