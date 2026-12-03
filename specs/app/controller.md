# AppController spec
Source: lib/app/app_controller.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
ChangeNotifier exposed via `AppScope`. Holds `AppSettings`, `ToolStatus`, the
active `MediaEngine` (`engine`, `caps` :65), the media library
(`LibraryItem`s, paths or content URIs), the current `AppPage` and
`editorItem`. All feature widgets call its public methods; job-creating
methods delegate to `JobFactory` and enqueue on `JobQueue`; output actions
delegate to the engine. Constructor accepts `prober`, `factory` and
`engineLoader` (tests inject fakes).
Depends on: core (engine, jobs, settings, models, util).

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `AppController(...)` | app_controller.dart:39 | Loads settings, sets queue concurrency |
| `init` | app_controller.dart:75 | Run `engineLoader`, report status/errors |
| `attachEngine` | app_controller.dart:97 | Executor, factory config, prober, settings sanitize, GPU auto-pick |
| `redetect` | app_controller.dart:125 | Engine re-detection + re-attach |
| `caps` | app_controller.dart:65 | Active capabilities (FFmpeg set before init) |
| `backendAvailable` | app_controller.dart:132 | Encoder choices enable/disable |
| `updateSettings` | app_controller.dart:134 | Sanitize to caps, normalize, apply concurrency, persist |
| `go` | app_controller.dart:141 | Navigate |
| `selectedItems` | app_controller.dart:150 | Usable + selected |
| `addPaths` | app_controller.dart:154 | Files, folders, content URIs; dedupe; probe |
| `toggleSelected` / `selectAll` / `removeItems` | app_controller.dart:209, :215, :222 | Selection |
| `openInEditor` | app_controller.dart:282 | Open video item in editor |
| `playlist` / `currentPlayerItem` | app_controller.dart:238, :241 | Usable items; `playerItem` if still playable else first |
| `openInPlayer` | app_controller.dart:248 | Set `playerItem`, go to `AppPage.player` |
| `playPath` | app_controller.dart:257 | "Open with": `addPaths([path])` then open that item; false if unplayable |
| `playerNeighbour` / `playerStep` | app_controller.dart:267, :274 | Next/previous with wrap-around (null with < 2 items) |
| `convert` | app_controller.dart:245 | Batch/single convert |
| `animated` / `snapshot` / `frames` | app_controller.dart:261, :264, :268 | GIF / snapshot / frames jobs |
| `extractAudio` / `merge` | app_controller.dart:272, :289 | Audio jobs / merge job |
| `openOutput` / `revealOutput` / `shareOutput` | app_controller.dart:303–305 | Delegate to engine |
| `LibraryItem.name` | app_controller.dart:29 | info name → content-URI name → file name |

## 3. Data Flows
- Init: `_mainWindows | _mainAndroid -> AppController.init -> engineLoader (FfmpegEngine.create | AndroidEngine.create) -> AppController.attachEngine`
- Attach: `AppController.attachEngine -> JobQueue.executor -> JobFactory.configure -> EngineCapabilities.sanitize -> EngineCapabilities.sanitizeGif -> MediaEngine.isAvailable -> SettingsStore.save`
- Re-detect: `_EncoderMatrix.build -> AppController.redetect -> MediaEngine.redetect -> AppController.attachEngine`
- Add media: `_HomeShellState._addFiles | _addFolder | DropTarget.onDragDone | _mainWindows -> AppController.addPaths -> isContentUri | scanVideoFolder | isVideoPath -> samePath -> AppController._probe`
- Probe item: `AppController._probe -> prober (MediaEngine.probe) -> MediaEngine.thumbnail`
- Settings change: `<features handler> -> AppController.updateSettings -> EngineCapabilities.sanitize -> ConvertOptions.normalized -> SettingsStore.save`
- Convert: `_ConvertPanel | startConvert | EditorViewState._exportTab -> AppController.convert -> AppController._protectedPaths -> JobFactory.convert -> AppController._enqueue -> JobQueue.addAll`
- GIF / snapshot / frames / audio / merge: `<handler> -> AppController.animated|snapshot|frames|extractAudio|merge -> JobFactory.<kind> -> JobQueue.addAll`
- Player: `MediaTile Play | PlayerPage playlist | _onKey N/P | autoplay -> AppController.openInPlayer | playerStep -> playerNeighbour -> openInPlayer -> HomeShell.build -> PlayerPage`
- Open with: `_mainAndroid onView | _mainWindows (single file arg) -> AppController.playPath -> addPaths -> samePath -> openInPlayer`
- Output actions: `JobTile | _JobMenu | EditorViewState._snapshotTab | _wireQueueFeedback -> AppController.openOutput|revealOutput|shareOutput -> MediaEngine.open|reveal|share`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `AppController.init` | Engine bootstrap | — |
| `AppController.attachEngine` | Bind engine | `e` |
| `AppController.redetect` | Re-detect | — |
| `AppController.updateSettings` | Persist settings | `s` |
| `AppController.go` | Navigate | `p` |
| `AppController.addPaths` | Add media | `paths` → added count |
| `AppController.toggleSelected` / `selectAll` / `removeItems` | Selection | `item, value?` / `value` / `remove` |
| `AppController.openInEditor` | Edit | `item` |
| `AppController.convert` | Convert jobs | `targets`, `edit`, `options?` |
| `AppController.animated` / `snapshot` / `frames` | Single-item jobs | `item`, (`at` / `every`), `edit` |
| `AppController.extractAudio` / `merge` | Multi-item jobs | `targets`, `edit` / `reencode` |
| `AppController.openOutput` / `revealOutput` / `shareOutput` | Output actions | `path` |
| Traced private callees | `_probe` :177, `_enqueue` :240 | — |

## 5. Edge Cases
- No `engineLoader` (tests) → `init` no-op; `EngineException` → `ToolStatus.error` with its message; other errors → "Failed to prepare the media engine" (app_controller.dart:75–95)
- `attachEngine`: prober kept if injected; GPU auto-pick only when `caps.backendChoice` and first run; unavailable saved backend → CPU; settings always sanitized and saved (:97–123)
- `updateSettings` re-sanitizes, so the UI can't persist unsupported combos (:134–139)
- `addPaths`: content URIs accepted without filesystem checks; folders scanned (recursion setting); `/`→`\` only on Windows; case-insensitive dedupe; returns 0 when nothing new (:154–175)
- Probe concurrency ≤ 4; failure or no streams → error shown, deselected; poster at 10 % of duration via engine
- `LibraryItem.name` before/without probe: content URI → decoded document name or `Video <id>` (:29)
- `openInEditor` refuses unusable or audio-only items; removing the editor's item clears it
- Batch reservations prevent output collisions within one call
- Every job-creating method passes `protectedPaths` = all library item paths + `queue.activeInputs` (`_protectedPaths`), so no output (even with "Same folder" + "Overwrite") can equal another source file — e.g. `a.mkv` → MP4 next to a library `a.mp4` becomes `a (compressed).mp4` (rule 3)
- Output actions are no-ops when no engine

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Engine abstraction: `engineLoader`, `attachEngine`, `redetect`, `caps`, engine-delegated output actions (replaces toolchain/thumbnails fields, `attachToolchain`, static Explorer helpers); content-URI support | init, attachEngine, redetect, updateSettings, addPaths, _probe, open/reveal/shareOutput, LibraryItem.name |
| 2026-11-21 | no-vcs | Player APIs: AppPage.player, playerItem, playlist, currentPlayerItem, openInPlayer, playPath, playerNeighbour, playerStep; removeItems clears playerItem | AppController |
| 2026-12-03 | no-vcs | Audit 02 #1: `_protectedPaths` passed to every JobFactory call (library + active job inputs) | convert, animated, snapshot, frames, extractAudio, merge |
| 2026-12-03 | no-vcs | `extractAudio(format:)` (assistant picks the audio format without changing settings); `openAiSettings` / `takeAiSettingsReveal` (editor "Add key" → Settings AI section) | extractAudio, openAiSettings, takeAiSettingsReveal |
