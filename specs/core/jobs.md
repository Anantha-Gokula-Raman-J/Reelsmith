# Jobs (Job, JobFactory, JobQueue) spec
Source: lib/core/jobs/{job,job_factory,job_queue}.dart | Language: Dart | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
`JobFactory` turns intent (media + options + edit) into `Job`s with a planned,
safe output path and a `BuiltCommand` from the active engine's
`MediaCommandFactory` (FFmpeg args on Windows, Media3 task maps on Android),
plus a CPU fallback for GPU encodes. It never throws: builder errors become
*failed* jobs, skip policy becomes *skipped* jobs. With `OutputRoots`
(Android) outputs go to fixed folders by job kind. `JobQueue`
(ChangeNotifier) runs jobs with bounded concurrency through a `MediaExecutor`,
tracks progress (FFmpeg out_time or engine `fraction`) / speed / ETA, retries
GPU failures on CPU once, verifies output, removes partials and fires
completion callbacks.
Depends on: commands (`MediaCommandFactory`), engines (`OutputRoots`), process (executor, progressFraction), util/path_utils.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `JobFactory(...)` | job_factory.dart:19 | `builder` (default CommandBuilder), `exists`, `tempDir`, `roots` |
| `JobFactory.configure` | job_factory.dart:37 | Swap builder/tempDir/roots when the engine attaches |
| `JobFactory.builder` | job_factory.dart:34 | Active `MediaCommandFactory` |
| `JobFactory.outputDirFor` | job_factory.dart:45 | Roots by kind, else subfolder / same folder / custom |
| `JobFactory.planOutput` | job_factory.dart:62 | Output path per location/suffix/overwrite policy/kind |
| `JobFactory.convert` | job_factory.dart:115 | Convert job (+ CPU fallback) |
| `JobFactory.animated` | job_factory.dart:155 | GIF/WebP job |
| `JobFactory.snapshot` | job_factory.dart:179 | Snapshot job (timestamped name) |
| `JobFactory.frames` | job_factory.dart:207 | Frame-sequence job (output is a folder) |
| `JobFactory.audio` | job_factory.dart:236 | Audio extraction job |
| `JobFactory.merge` | job_factory.dart:261 | Fast/re-encode merge job |
| `JobQueue.addAll` / `add` | job_queue.dart:81, :87 | Enqueue and start |
| `JobQueue.cancel` / `cancelAll` | job_queue.dart:95, :104 | Cancel one / all |
| `JobQueue.retry` | job_queue.dart:111 | Re-run a finished job |
| `JobQueue.remove` / `clearFinished` | job_queue.dart:126, :132 | List housekeeping |
| `JobQueue.setPaused` | job_queue.dart:89 | Stop/resume scheduling |
| `JobQueue.stats` | job_queue.dart:62 | Counts + duration-weighted overall % |
| `JobQueue.reservedOutputs` | job_queue.dart:60 | Outputs claimed by unfinished jobs |
| `JobQueue.activeInputs` | job_queue.dart:63 | Sources read by unfinished jobs (protected from new outputs) |
| `JobQueue.executor` (setter) | job_queue.dart:56 | Engine executor installed on attach |
| `JobQueue.onJobFinished` / `onQueueDrained` | job_queue.dart:48, :51 | Callbacks |

## 3. Data Flows
- Engine attach: `AppController.attachEngine -> JobFactory.configure`; `AppController.attachEngine -> JobQueue.executor`
- Batch/single convert: `AppController.convert -> JobFactory.convert -> JobFactory.planOutput -> JobFactory.outputDirFor -> sanitizeFileName -> samePath -> uniquePath -> MediaCommandFactory.convert (CommandBuilder.convert | AndroidTaskBuilder.convert) -> JobQueue.addAll`
- Skip policy hit: `JobFactory.convert -> JobFactory.planOutput (null) -> JobFactory._skipped`
- Builder rejects: `JobFactory.convert -> MediaCommandFactory.convert (throws CommandException) -> JobFactory._failed`
- GIF: `AppController.animated -> JobFactory.animated -> JobFactory.planOutput (kind gif) -> MediaCommandFactory.animated`
- Snapshot: `AppController.snapshot -> JobFactory.snapshot -> formatClock -> JobFactory.planOutput (kind snapshot) -> MediaCommandFactory.snapshot`
- Frames: `AppController.frames -> JobFactory.frames -> JobFactory.outputDirFor (kind frames) -> uniquePath -> MediaCommandFactory.sequencePattern -> MediaCommandFactory.frameSequence`
- Audio: `AppController.extractAudio -> JobFactory.audio -> JobFactory.planOutput (kind audio) -> MediaCommandFactory.extractAudio`
- Merge: `AppController.merge -> JobFactory.merge -> JobFactory.planOutput (kind merge) -> MediaCommandFactory.mergeReencode | MediaCommandFactory.mergeCopy`
- Scheduling: `JobQueue.addAll -> JobQueue._notifyNow -> JobQueue._pump -> JobQueue._run`
- Run (success): `JobQueue._run -> JobQueue._runCommand -> MediaExecutor.run (ProcessFfmpegExecutor | AndroidMediaExecutor) -> (fraction ?? progressFraction) -> JobQueue._scheduleNotify -> JobQueue._completeSuccess -> JobQueue._finish -> onJobFinished`
- Run (GPU failed, fallback): `JobQueue._run -> JobQueue._runCommand (fails) -> JobQueue._deletePartial -> JobQueue._runCommand(job.fallback)`
- Run (failed): `JobQueue._run -> JobQueue._deletePartial -> JobQueue._summarizeError -> JobQueue._finish(failed)`
- Run (cancelled): `JobQueue.cancel -> CancelToken.cancel -> … -> JobQueue._run -> JobQueue._deletePartial -> JobQueue._finish(cancelled)`
- Keep original if larger: `JobQueue._completeSuccess -> JobQueue._deletePartial -> JobQueue._finish(skipped)`
- Drain: `JobQueue._run (finally) -> JobQueue._pump -> onQueueDrained`
- Retry: `JobQueue.retry -> samePath (output owned by another job? → refuse, false) -> Job.setStatus(queued) -> JobQueue._pump`
- Protected sources: `AppController._protectedPaths (items + JobQueue.activeInputs) -> JobFactory.<kind>(protectedPaths) -> JobFactory.planOutput(otherInputs)`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `JobFactory.configure` | Bind engine | `builder`, `tempDir`, `roots` |
| `JobFactory.outputDirFor` | Resolve folder | `input`, `out`, `kind` |
| `JobFactory.planOutput` | Plan path or null (skip) | `input`, `stem`, `extension`, `out`, `reserved`, `otherInputs`, `kind` |
| `JobFactory.convert` | Convert job | `media`, `options`, `out`, `reserved`, `protectedPaths`, `edit` |
| `JobFactory.animated` | GIF/WebP job | `media`, `gif`, `out`, `reserved`, `protectedPaths`, `edit` |
| `JobFactory.snapshot` | Snapshot job | `media`, `at`, `format`, `out`, `reserved`, `protectedPaths`, `edit` |
| `JobFactory.frames` | Frames job | `media`, `every`, `format`, `out`, `reserved`, `protectedPaths`, `edit` |
| `JobFactory.audio` | Audio job | `media`, `format`, `bitrateKbps`, `out`, `reserved`, `protectedPaths`, `edit` |
| `JobFactory.merge` | Merge job | `inputs`, `reencode`, `options`, `out`, `reserved`, `protectedPaths` |
| `JobQueue.addAll` / `add` | Enqueue | `jobs` / `job` |
| `JobQueue.cancel` / `cancelAll` / `retry` / `remove` / `clearFinished` / `setPaused` | Control | `job` / `value` |
| `JobQueue.stats` / `reservedOutputs` / `isBusy` | Read state | — |
| Traced private callees | `JobFactory._skipped` :91, `_failed` :102, `_id` :43; `JobQueue._pump` :137, `_run` :149, `_runCommand` :186, `_completeSuccess` :225, `_finish` :256, `_deletePartial` :266, `_summarizeError` :281, `_scheduleNotify` :293, `_notifyNow` :301 | — |
| External callees | `sanitizeFileName`, `uniquePath`, `samePath` (path_utils), `formatClock` (time_format), `progressFraction` (progress_parser.dart:86), `MediaCommandFactory.*` (commands / engines specs) | — |

## 5. Edge Cases
- Fixed roots (Android): convert/merge → videos, gif/snapshot/frames → pictures, audio → music; `OutputSettings.location` ignored (job_factory.dart:45–54)
- Output equals any input → ` (compressed)` appended (:75). "Any input" = this job's input + `otherInputs`; every factory method takes `protectedPaths` (AppController passes all library paths + `JobQueue.activeInputs`), so `a.mkv` → MP4 never lands on a library `a.mp4` (rule 3)
- Overwrite policy: overwrite keeps name unless reserved **or a protected source** (then `uniquePath` against reserved ∪ sources); skip → null when the file exists; rename → `uniquePath` (:81–87)
- `JobQueue.retry` returns false and leaves the job finished (message "Can’t retry: a newer job writes …") when another job in the list owns the same output (unfinished, or `done`) — otherwise two jobs write one file and a failure of either deletes the other's result
- Cancelled/failed frame exports: `_deletePartial` deletes `frame_NNNNN.ext` files in the job's (unique) folder and the folder when it is then empty; other files are kept
- Snapshot and merge never use skip (forced to rename) (:193, :278)
- Empty subfolder name → `Converted`; custom without folder → subfolder (:55–57)
- Stems and titles use `MediaInfo.name` (display name for content URIs)
- Merge extension: `mp4` with roots; else container ext (re-encode) or first input's ext, `mkv` fallback (:270)
- GPU backend + non-lossless → CPU fallback built (:129); keep-original-if-larger only for whole-file, non-lossless, no video filters (:148)
- `_skipped`/`_failed` jobs have an empty command (`isRunnable` false) → not retryable
- Queue: `_pump` respects paused/disposed/concurrency (job_queue.dart:137–147); fallback only when not cancelled; exactly one terminal transition (:256); missing/0-byte output → failed; frames folder empty → failed; ≥ source size with keep-original → skipped + deleted; `_deletePartial` never deletes an input path; temp files written/removed around the run; progress never decreases and uses the engine `fraction` when present (:205); ETA = remaining ÷ speed; notifications throttled (120 ms); `remove` refuses running jobs; `retry` only finished jobs; unexpected exception → failed `Error: …`

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | Engine-agnostic builder (`MediaCommandFactory`), `configure`, `OutputRoots` by `JobKind`, display-name stems, MP4 merge on Android, `_skipped/_failed(MediaInfo)`, `MediaExecutor` + `fraction` progress; line refs refreshed | JobFactory.*, JobQueue._runCommand |
| 2026-12-03 | no-vcs | Audit 02: `protectedPaths` on every factory method + sources count as claimed in `planOutput` (#1); `JobQueue.activeInputs`; `retry` returns bool and refuses a shared output (#11); frame folders cleaned on cancel/fail (#12). Line refs in job_queue.dart after :60 shifted | JobFactory.planOutput/convert/animated/snapshot/frames/audio/merge, JobQueue.activeInputs/retry/_deletePartial |
