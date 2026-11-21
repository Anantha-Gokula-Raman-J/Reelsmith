# Context-mapped specs

Each spec lists the behaviour contract, the files that implement it ("context
to load before editing") and the tests that pin it. When you change a file,
find every spec that maps to it and re-run the listed tests.

## Context map (file → specs)

| File | Specs |
|---|---|
| `lib/core/ffmpeg/command_builder.dart` | S1 S2 S3 S4 S5 S6 S7 S8 |
| `lib/core/ffmpeg/progress_parser.dart` | S9 |
| `lib/core/ffmpeg/ffmpeg_runner.dart` | S9 S10 |
| `lib/core/ffmpeg/toolchain.dart` | S11 |
| `lib/core/jobs/job_queue.dart` | S9 S10 S12 |
| `lib/core/jobs/job_factory.dart` | S13 S1 |
| `lib/core/models/edit_spec.dart` | S3 S14 |
| `lib/core/models/media_info.dart` | S15 |
| `lib/core/settings/app_settings.dart` | S16 |
| `lib/app/app_controller.dart` | S17 S12 |
| `lib/features/library/*` | S17 S18 |
| `lib/features/editor/*` | S14 S19 S20 |
| `lib/features/queue/*` | S12 S21 |
| `lib/features/convert/*` | S2 S18 |

---

### S1 · Output paths are safe
* Default location: subfolder `Mp4Files` next to each source (legacy).
* Output never equals any input (same-folder mode appends ` (compressed)`).
* Output never equals another unfinished job's output (`reserved`).
* Policy: rename → ` (2)`, ` (3)`…; overwrite → in-place except reserved;
  skip → job created as *skipped*.
* Names sanitized for Windows (reserved chars, `CON/NUL/COM1…`, trailing
  dots/spaces, ≤150 chars).
**Files:** `job_factory.dart`, `util/path_utils.dart` · **Tests:** `jobs_test.dart › JobFactory output planning`, `utils_test.dart › path_utils`

### S2 · Quality presets
* `lossless` = stream copy (`-c:v copy`); rejected with filters; rejected
  when the container can't hold the source codec (message suggests MKV).
* `visuallyLossless/high/balanced/small` map to monotonic CRF/CQ ladders per
  codec × backend (`qualityValue`). `custom` clamps to 0–51 (0–63 AV1/VP9).
* `targetSize` → bitrate = (MB·8·1024²/1000·0.97)/seconds − audio kbps,
  floor 100 kbps with warning; requires known duration.
* HEVC in MP4/MOV gets `-tag:v hvc1`; MP4/MOV get `+faststart`.
* 10-bit only for HEVC/AV1/VP9.
**Tests:** `command_builder_test.dart › convert: quality presets`, `› lossless stream copy`, e2e `target size…`

### S3 · Edits → filters
Order: `yadif → crop → rotate → flip → scale → fps → setpts`. Crop is in
display (post-autorotate) pixels and forced even. Speed uses `setpts` and an
`atempo` chain with each stage within 0.5–2. Trim uses input-side `-ss/-t`;
a trim covering the whole file emits nothing.
**Tests:** `command_builder_test.dart › edits -> filters`, e2e `re-encode with trim + crop…`

### S4 · Audio handling
`auto` copies when every audio stream is legal in the container and no audio
filter is needed, otherwise AAC (Opus for WebM, MP3 for AVI). Mute / none →
`-an`. Subtitles kept only for MKV (warning otherwise).
**Tests:** `command_builder_test.dart › convert: streams…`

### S5 · GIF / animated WebP
Single-pass `split → palettegen(stats_mode=diff) → paletteuse(diff_mode=rectangle)`;
width capped to source (`min(W,iw)`); loop 0 = forever, −1 = once; WebP via
libwebp. Warn > 60 s.
**Tests:** `command_builder_test.dart › GIF / WebP`, e2e `GIF with palette…`

### S6 · Snapshots & frame sequences
Snapshot: input seek `-ss` (frame-accurate on decode), 1 frame, PNG/JPEG
q1 4:4:4/lossless WebP, only geometry edits applied. Frame sequence:
`fps=1/N`, numbered pattern; `%` in folder names escaped to `%%`.
**Tests:** `command_builder_test.dart › snapshots…`, e2e `snapshot…`

### S7 · Audio extraction
MP3/AAC/WAV/FLAC/Opus or stream copy into `.mka`; edits applied unless copy.
**Tests:** `command_builder_test.dart › extract audio formats`

### S8 · Merge
Fast: concat demuxer + `-c copy`, requires identical codec & resolution,
list file escapes `'`. Re-encode: scale+pad to first clip, fps, SAR, stereo
48 kHz; silent inputs get `anullsrc` of matching length.
**Tests:** `command_builder_test.dart › fast merge…`, `› re-encode merge…`, e2e `merge…`

### S9 · Progress
`-progress pipe:1` blocks parsed into samples (`out_time_us`, fallback
`out_time`; N/A tolerated). Job % capped at 99.5 % until exit 0. Overall %
duration-weighted. Notifications throttled (120 ms).
**Tests:** `media_and_progress_test.dart › ProgressParser`, `jobs_test.dart › overall % is duration weighted`, widget `batch convert queues…`

### S10 · Process control
No shell; args passed discretely. Cancel → `taskkill /T /F` + kill; partial
output deleted. Cancel before start returns immediately.
**Tests:** `jobs_test.dart › cancel…`, e2e `cancelling a running job…`, `cancel token before start…`

### S11 · Toolchain & hardware
Resolution order next-to-exe (installed there by CMake) → legacy extracted asset → PATH. HW encoders verified by
real encode. First run auto-selects a working GPU; later runs downgrade an
unavailable saved backend to CPU.
**Tests:** e2e `hardware probe never throws…`, `probe reads…`

### S12 · Queue semantics
≤ concurrency running; exactly one terminal state per job; GPU failure retries
once on CPU (`usedFallback`); zero-byte output = failure; keep-original-if-larger
→ skipped & deleted; pause stops scheduling; retry/remove/clearFinished.
**Tests:** `jobs_test.dart › JobQueue`, e2e `a failing GPU encode falls back…`

### S13 · Job creation never throws
Builder errors become *failed* jobs with the message; skip policy → *skipped* job.
**Tests:** `jobs_test.dart › invalid option combos become failed jobs…`

### S14 · Edit validation
Trim start ≥ 0, end > start, end ≤ duration (+50 ms), length ≥ 100 ms;
speed 0.25–4; volume 0–3; fps 1–240; crop inside frame. Editor disables
export buttons and shows the first error.
**Tests:** `jobs_test.dart › EditSpec`, widget `out point can never precede in point`

### S15 · Media probing
ffprobe JSON decoded as UTF-8; cover art (`attached_pic`) ignored; rotation
from display matrix or `rotate` tag; sizes > 2³¹; `N/A`/`0/0` tolerated;
interlace detected from `field_order`.
**Tests:** `media_and_progress_test.dart › MediaInfo.parse`, e2e `corrupt input…`

### S16 · Settings
Atomic save; corrupt/hostile JSON → defaults; enums by name; numbers clamped.
**Tests:** `jobs_test.dart › Settings persistence`, widget `quality preset selection… persists`

### S17 · Library
Files and folders (optional recursion), video extensions only, duplicates
ignored case-insensitively, probes ≤4 in parallel, unreadable files shown
with the error and unselected, posters generated after probe.
**Tests:** widget `library lists media…`, `duplicate adds are ignored`

### S18 · Single vs batch
Row action converts one file; panel button converts the selection with
count-aware label; disabled with no selection or FFmpeg not ready.
**Tests:** widget `single-file convert…`, `batch convert queues…`

### S19 · Editor interaction
Space/K play, ←/→ frame step (pauses), Shift+←/→ 1 s, J/L ±5 s, I/O set
points, S snapshot, Home/End. Keys ignored while typing in a text field.
Timeline handles grab by pointer-down position and never cross. Loop keeps
playback inside the selection.
**Tests:** widget `editor › *`, `TrimTimeline › *`

### S20 · Crop overlay
Draggable box + 4 corner grips, optional aspect lock, clamped to frame, even
sizes; preview rotation/flip applied to video and overlay together.
**Tests:** widget `crop toggle enables the overlay…`

### S21 · Queue page
Overall % header, per-job % bars with speed/ETA, status chips, open/reveal,
retry for failed/cancelled, log dialog with copy, concurrency 1–3, pause,
cancel all, clear finished. Sidebar mini-progress mirrors overall %.
**Tests:** widget `batch convert queues… live %`

---
**Method-level specs:** the behavioural specs above are complemented by
per-module API data-flow specs in [`specs/`](../../specs/index.md)
(entry points, call chains with file:line, edge cases, history). Read those
before opening source; `tool/harness.ps1` checks their size and structure.

## Android behaviour specs

### S22 · Engine abstraction & capabilities
`AppController.attachEngine` wires executor, `MediaCommandFactory`, output
roots and prober from the active `MediaEngine`, and sanitizes saved settings
to `EngineCapabilities` (Android: MP4 only, device encoders, GIF only, AAC,
no CPU/GPU picker, no subtitles/10-bit/metadata toggles, share instead of
reveal). The UI hides anything not in `caps`; `updateSettings` re-sanitizes.
**Files:** `core/engine/media_engine.dart`, `app/app_controller.dart`, `platform/android/android_engine.dart` · **Tests:** `android_engine_test.dart › EngineCapabilities`, `› AppController.attachEngine`, phone widget tests

### S23 · Android task building
`AndroidTaskBuilder` mirrors `CommandBuilder`: same validation and
`CommandException` messages; produces `transform`/`gif`/`snapshot`/`frames`
task maps. Quality presets map to bits-per-pixel bitrates (HEVC ×0.62, AV1
×0.5), target size → CBR + `targetBytes`; crop sent as Media3 NDC (transforms)
or pixels (bitmaps); rotation clockwise; trims as `startMs/endMs`.
**Files:** `core/engine/android_task_builder.dart` · **Tests:** `android_engine_test.dart › AndroidTaskBuilder`

### S24 · Native execution (Kotlin)
Transformer jobs run on the main looper; progress polled every 250 ms and
emitted as `{id, fraction}`; cancel → `transformer.cancel()` + partial delete;
outputs scanned into MediaStore. Multi-clip merges declare AUDIO+VIDEO track
types (silence for silent clips) and letterbox to the first clip's size.
Target-size overshoot >8% → one corrective pass with scaled bitrate and
frame height. GIF: MMR frames → median-cut global palette → dithering →
GIF89a. Any exception becomes a failed job (never an app crash).
**Files:** `android/app/src/main/kotlin/com/reelsmith/reelsmith/*.kt` · **Tests:** `integration_test/android_engine_test.dart`

### S25 · Android storage
Inputs are `content://` URIs from the SAF picker (persistable read grants) or
shared intents; display names come from OpenableColumns. Outputs go to
`Movies|Pictures|Music/Reelsmith` by job kind (`OutputRoots`), never to a
source. Settings live in the app files dir.
**Tests:** `android_engine_test.dart › JobFactory with fixed output roots`, on-device output path checks

### S26 · Android preview
`AndroidPreviewPlayer` drives an ExoPlayer per editor into a Flutter
`SurfaceProducer` texture; position/playing/duration events every ~80 ms;
rotation corrected in Dart when the producer doesn't handle it; disposed with
the editor.
**Tests:** `integration_test/app_flow_test.dart` (playback advances, texture present)

### S27 · Adaptive layout
`isCompact` (< 720 dp): bottom NavigationBar with badges and a live progress
strip; Media page as selectable cards + convert bar + options bottom sheet
(Done in header); stacked editor (preview ≤ 32% height, 52 px timeline,
two-line trim row, tabbed tools); queue header icons + per-job overflow menu
(Open, Share, Retry, Log, Remove); stacked settings. Desktop layout unchanged.
**Tests:** `test/widgets/phone_layout_test.dart`, `integration_test/app_flow_test.dart`

## Player & design system specs

### S28 · Video player
Player page (`lib/features/player/player_page.dart`, nav item 2, Ctrl+2) plays
library items through `PreviewPlayer` (libmpv on Windows, ExoPlayer texture on
Android). Playlist = usable library items; opening an item autoplays; at the
end the next item plays when Autoplay is on (not when looping, not after the
last). Controls: seek bar (fast key-frame scrubbing, exact on release),
play/pause, prev/next (≥ 2 items), ±10 s, mute + volume, speed 0.25–2×, loop,
fit/fill, fullscreen. Controls fade after 2.5 s while playing and never while
paused or scrubbing. Keyboard: Space/K, ←/→ 5 s, J/L 10 s, ↑/↓ volume, M, F,
Esc, N/P. Touch: tap toggles controls, double-tap left/right third ±10 s,
middle toggles fullscreen. Fullscreen covers the app (Android immersive +
orientation from the video; Windows window fullscreen); system back exits it.
Playback errors show on the stage. Portrait/rotated videos keep their aspect.
**Tests:** `test/widgets/player_test.dart` (desktop + phone + controller),
`test/core/android_player_test.dart` (channel contract),
`integration_test/app_flow_test.dart` "player: real ExoPlayer…"

### S29 · Open with Reelsmith
Android: VIEW intents ("Open with") add the file and open it in the Player;
SEND/SEND_MULTIPLE ("Share") only add to the library. Windows: a single
existing file on the command line plays; several files/folders are added.
**Tests:** `android_engine_test.dart` "Open with (VIEW) goes to onView…",
`player_test.dart` "playPath adds and opens…"

### S30 · Design system (Astryx Neutral)
All colours, radii, spacing, shadows, motion and type come from
`lib/ui/tokens.dart` via `buildTheme`/`AppTokens.of`. Monochrome accent for the
single primary action per group; status colours only for status; selection =
blue focus ring; radii by role (6/10/12/28/pill); type base 14 px desktop,
16 px at phone widths; motion 125/300/700 ms, reduced-motion aware. Light and
dark both supported. Rules: `.claude/skills/reelsmith-design-system`.
**Tests:** all widget suites render with the theme at both sizes (overflow =
failure); reference shots in `docs/screenshots/`.
