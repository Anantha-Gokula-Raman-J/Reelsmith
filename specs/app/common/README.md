# app — module spine
Source: lib/main.dart, lib/app/, lib/ui/ | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## Responsibility
Per-platform bootstrap and the application state hub. `main()` branches to
`_mainWindows` (FFmpeg engine, libmpv preview, window manager, taskbar
progress, close guard) or `_mainAndroid` (Media3 engine, ExoPlayer preview,
edge-to-edge). `AppController` owns settings, the active `MediaEngine`, the
media library, the current page and editor item, and creates jobs.
`app.dart` provides `AppScope`, the `MaterialApp` and an adaptive shell
(desktop sidebar ≥ 720 dp, phone bottom navigation below). `theme.dart` and
`ui/tokens.dart` + `ui/widgets.dart` are the design system (Astryx Neutral; `isCompact`).

## Shared data types
| Type | Defined at | Role |
|---|---|---|
| `AppController` | lib/app/app_controller.dart:39 | ChangeNotifier state hub |
| `EngineLoader` | lib/app/app_controller.dart:35 | `Future<MediaEngine> Function(onStatus)` |
| `LibraryItem` | lib/app/app_controller.dart:20 | path or content URI, info, error, selected, probing, poster; `name` :29 |
| `ToolStatus`, `AppPage` | lib/app/app_controller.dart:16, :33 | Engine state / navigation |
| `AppScope` | lib/app/app.dart:26–28 | `of` / `read` / `players` |
| `messengerKey`, `navigatorKey` | lib/app/app.dart:32, :35 | Snackbars/dialogs from non-widget code |
| `Brand`, `buildTheme` | lib/app/theme.dart:11, :31 | Brand mark colours; Astryx-token light/dark (+ touch) themes |
| `AppTokens`, `Radii`, `Space`, `Motion`, `ControlSize`, `Tone`, `Elevation` | lib/ui/tokens.dart | Astryx Neutral design tokens |
| `isCompact` | lib/ui/widgets.dart:387 | < 720 dp → phone layouts |
| `Surface`, `SectionCard`, `PageHeader`, `Field`, `Choice<T>`, `StatusChip`, `StatusDot`, `Kbd`, `jobStatusChip`, `EmptyState`, `PercentBar`, `BrandMark`, `pct` | lib/ui/widgets.dart | UI primitives |

## Submodules
| Spec | Files | Summary |
|---|---|---|
| [bootstrap.md](../bootstrap.md) | lib/main.dart | Platform startup, queue feedback, taskbar, close guard |
| [controller.md](../controller.md) | lib/app/app_controller.dart | Engine attach, library, settings, job creation, output actions |
| [shell.md](../shell.md) | lib/app/app.dart, theme.dart, lib/ui/tokens.dart, lib/ui/widgets.dart | Scope, adaptive shell (sidebar / bottom nav), pickers, drag-drop, design system |

## Cross-module flows
- Windows start: `_mainWindows -> AppController.init -> FfmpegEngine.create (core) -> AppController.attachEngine -> JobFactory.configure (core)`
- Android start: `_mainAndroid -> AndroidEngine.filesDir (platform) -> AppController.init -> AndroidEngine.create (platform) -> AppController.attachEngine`
- Any feature action: `<features handler> -> AppController.<method> -> JobFactory.<method> (core) -> JobQueue.addAll (core)`
- Queue feedback: `JobQueue (notify) -> _wireTaskbarProgress (Windows) -> windowManager.setProgressBar (external)`; `onQueueDrained -> _wireQueueFeedback -> snackbar -> AppController.revealOutput | openOutput`

## Calls into other modules
core (engine, jobs, settings, models, util); platform (AndroidEngine, AndroidMediaExecutor, AndroidPreviewPlayer); features (pages).
External: `media_kit`, `window_manager`, `file_picker`, `desktop_drop` (Windows only).
