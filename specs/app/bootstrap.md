# Bootstrap (main.dart) spec
Source: lib/main.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Process entry. `main` branches by platform. Windows: media_kit, window
(1360×860, min 1040×680), `SettingsStore` in `%LOCALAPPDATA%\Reelsmith`,
`JobQueue` with a placeholder ffmpeg executor, `AppController` with an
`FfmpegEngine` loader, queue feedback, taskbar progress, close guard, then
`init` and command-line files. Android: edge-to-edge, settings in the app
files dir, `JobQueue(AndroidMediaExecutor)`, `AppController` with an
`AndroidEngine` loader and the ExoPlayer preview factory.
Depends on: app, core (engine, queue, settings), platform/android. External: `window_manager`, `media_kit`.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `main` | main.dart:23 | Branch per platform |
| `_mainAndroid` | main.dart:30 | Android bootstrap |
| `_mainWindows` | main.dart:41 | Windows bootstrap; args = files from "Open with"/CLI |
| `_wireTaskbarProgress` | main.dart:75 | Windows taskbar progress |
| `_wireQueueFeedback` | main.dart:89 | Completion snackbar (+ open folder when done) |
| `_CloseGuard.onWindowClose` | main.dart:132 | Windows: confirm + cancel jobs before exit |

## 3. Data Flows
- Platform branch: `main -> _mainAndroid | _mainWindows`
- Android: `_mainAndroid -> AndroidEngine.filesDir -> SettingsStore -> JobQueue(AndroidMediaExecutor) -> AppController(engineLoader: AndroidEngine.create) -> _wireQueueFeedback -> runApp(ReelsmithApp, AndroidPreviewPlayer.new) -> AppController.init -> AndroidEngine.listenShared -> (share) AppController.addPaths | (Open with) AppController.addPaths(rest) -> AppController.playPath(first)`
- Windows: `_mainWindows -> FfmpegToolchain.appDataDir -> SettingsStore -> JobQueue(ProcessFfmpegExecutor) -> AppController(engineLoader: FfmpegEngine.create) -> _wireQueueFeedback -> _wireTaskbarProgress -> windowManager.setPreventClose (external) -> runApp(ReelsmithApp, MediaKitPreviewPlayer.new) -> AppController.init -> (one existing file arg) AppController.playPath | (several / folders) AppController.addPaths (CLI files)`
- Taskbar: `JobQueue (notify) -> _wireTaskbarProgress (listener) -> JobQueue.stats -> windowManager.setProgressBar (external)`
- Drained: `JobQueue._run -> onQueueDrained (_wireQueueFeedback closure) -> messengerKey.showSnackBar -> AppController.revealOutput | AppController.openOutput`
- Close while busy (Windows): `_CloseGuard.onWindowClose -> showDialog(navigatorKey) -> JobQueue.cancelAll -> windowManager.destroy (external)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `main` | Bootstrap | `args` |
| `_mainAndroid` | Android start | — |
| `_mainWindows` | Windows start | `args` (file paths) |
| `_wireTaskbarProgress` | Taskbar listener | `queue` |
| `_wireQueueFeedback` | `onQueueDrained` | `controller` |
| `_CloseGuard.onWindowClose` | Intercept close | — |

## 5. Edge Cases
- Engine init runs after `runApp`, so the UI shows `ToolStatus.initializing` first
- Windows CLI paths ignored unless the engine is ready (main.dart:70)
- Drain snackbar: single job → file name; else counts of done/skipped/failed/cancelled; action is "Show in folder" when `caps.revealInFolder`, otherwise "Open" (Android) (:105–114); open-folder-when-done only where reveal exists (:119); taskbar reset only on Windows (:122)
- No finished jobs → no snackbar
- Windows close guard: dialog with running count; "Cancel jobs & quit" cancels and waits ≤ 2 s; no navigator context → quits; re-entrancy guarded
- Android: no window manager / close guard (Android kills the process; jobs continue under the foreground service while alive)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Split into `_mainWindows` / `_mainAndroid`; engine loaders; `_wireTaskbarProgress` extracted; drain action via caps | main, _mainAndroid, _mainWindows, _wireTaskbarProgress, _wireQueueFeedback |
| 2026-11-15 | no-vcs | `_mainAndroid` wires `AndroidEngine.listenShared` → `addPaths` after `init` | _mainAndroid |
| 2026-11-21 | no-vcs | "Open with" plays: Android VIEW intents and a single Windows CLI file go to AppController.playPath | _mainAndroid, _mainWindows |
