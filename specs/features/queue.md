# Queue page spec
Source: lib/features/queue/queue_page.dart | Language: Dart / Flutter | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Listens to `JobQueue` directly (`ListenableBuilder`). Header: desktop shows
concurrency picker, pause/resume, cancel all, clear finished; phone shows
icon buttons and a parallel-jobs popup. Summary card: duration-weighted
overall %, counts, ETA, bytes saved. `JobTile` per job with status chip and
per-job % bar; desktop inline actions, phone `_JobMenu` overflow (Open,
Share or Show in folder, Retry, Log, Remove).
Depends on: core (`JobQueue`, `Job`), app (`AppScope`, `AppController`), ui widgets.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `QueuePage.build` | queue_page.dart:15 | Empty state or list with summary; header per layout (:45) |
| `_ConcurrencyPicker.build` | queue_page.dart:152 | Desktop 1×/2×/3× |
| `JobTile.build` | queue_page.dart:183 | Job row; compact → `_JobMenu` (:234) |
| `JobTile._showLog` | queue_page.dart:274 | Selectable log + copy |
| `_JobMenu.build` | queue_page.dart:315 | Phone overflow actions |

## 3. Data Flows
- Live %: `JobQueue (notify) -> ListenableBuilder -> QueuePage.build -> JobQueue.stats -> PercentBar`
- Pause: `QueuePage.build (:52 phone, :75 desktop) -> JobQueue.setPaused`
- Cancel all: `QueuePage.build (:55, :81) -> JobQueue.cancelAll -> JobQueue.cancel`
- Clear finished: `QueuePage.build (:56, :87) -> JobQueue.clearFinished`
- Concurrency: `QueuePage.build popup (:61) | _ConcurrencyPicker.build -> AppController.updateSettings -> JobQueue.concurrency`
- Cancel one: `JobTile.build (:233) -> JobQueue.cancel -> CancelToken.cancel`
- Open / reveal (desktop): `JobTile.build (:238, :241) -> AppController.openOutput | AppController.revealOutput -> MediaEngine.open | reveal`
- Phone actions: `_JobMenu.build (:325 open, :327 share-or-reveal, :329 retry, :333 remove) -> AppController.openOutput | shareOutput | revealOutput | JobQueue.retry | JobQueue.remove`
- Retry / remove (desktop): `JobTile.build (:246, :249) -> JobQueue.retry | JobQueue.remove`
- Empty state: `QueuePage.build (:29) -> AppController.go(AppPage.library)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `QueuePage.build` | Page | — |
| `_ConcurrencyPicker.build` | Concurrency | `controller` |
| `JobTile.build` | Job row | `job` |
| `JobTile._showLog` | Log dialog | `context` |
| `_JobMenu.build` | Phone actions | `job`, `onLog` |

## 5. Edge Cases
- Pause/cancel-all disabled when idle; clear-finished disabled with nothing finished
- Retry only for failed/cancelled jobs with `command.isRunnable` (jobs failed at creation can't retry)
- Open only for done jobs; phone share entry is "Share" when `caps.share`, otherwise "Show in folder"
- Details line wraps to 2 lines on phones
- Per-job bar for queued ("Waiting…") and running; failed/skipped rows show the message
- Desktop picker shows 1–3 (settings allow up to 4)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Phone header + `_JobMenu`; engine-delegated open/reveal/share; `isRunnable` retry rule; line refs refreshed | QueuePage.build, JobTile.build, _JobMenu.build |
| 2026-12-03 | no-vcs | Redesign: `PageHeader` (title + context, secondary actions only), hero overall % (displaySmall), job kind `IconDisc` tinted by status, filled "Go to Media" as the empty-state primary | QueuePage.build, JobTile.build |
