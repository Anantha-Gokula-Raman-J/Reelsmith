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
| `lib/core/settings/app_settings.dart` | S16 S36 |
| `lib/app/app_controller.dart` | S17 S12 |
| `lib/features/library/*` | S17 S18 |
| `lib/features/editor/*` | S14 S19 S20 S31 |
| `lib/features/queue/*` | S12 S21 |
| `lib/features/convert/*` | S2 S18 |
| `lib/core/ai/*` | S31 S32 S33 S34 S35 |
| `lib/features/assistant/*` | S31 S34 S35 |
| `lib/features/settings/ai_settings_section.dart` | S36 S32 |
| `lib/ui/tokens.dart`, `lib/app/theme.dart`, `lib/ui/widgets.dart`, `lib/app/app.dart` | S30 S37 |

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
Atomic save; corrupt/hostile JSON → defaults; enums by name; numbers clamped. AI choices live under `ai` (see S36); API keys are never in this file.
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

### S30 · Design system (Astryx Neutral, ember accent)
All colours, radii, spacing, shadows, motion and type come from
`lib/ui/tokens.dart` via `buildTheme`/`AppTokens.of`. One warm **ember**
accent (light `#C63F1A`, dark `#FF7D55`; WCAG AA on every surface, asserted
for both themes); status colours only for status; selection and focus = accent
ring; layered tones canvas → surface → card → raised/muted; radii by role
(6/10/14/20/28/pill); type base 14 px desktop, 16 px at phone widths with
tabular figures; motion 125/300/700 ms, reduced-motion aware. Light and dark
both supported. Rules: `.claude/skills/reelsmith-design-system`.
**Tests:** `test/widgets/redesign_test.dart` (contrast, hierarchy), all widget
suites render with the theme at both sizes (overflow = failure); reference
shots in `docs/screenshots/` (`tool/screenshots/screenshots_test.dart`).

### S31 · AI chat editing
The editor's first tab (**AI**) hosts a chat. A message becomes text-only
rounds to the chosen service; the model answers with text or **tool calls**
(`lib/core/ai/tools.dart`: trim, clear_trim, set_speed, rotate, flip,
crop_aspect, set_resolution, set_frame_rate, set_volume, mute, deinterlace,
reset_edits, seek, export_video, export_gif, snapshot, extract_audio). Each
call is parsed, validated (types, ranges, cross-field rules, engine caps) and
run through `AiEditorHost`; edits move the trim handles, crop overlay,
preview and Adjust controls, exports add queue jobs with the current edit.
Per turn: ≤ 6 rounds, ≤ 12 tool calls, history ≤ 24 messages. Stop cancels the
request. Editor shortcuts never fire while typing in the composer.
**Files:** `core/ai/{assistant_service,tools,tool_executor,tool_call_parser,editor_host}.dart`, `features/assistant/*`, `features/editor/editor_page.dart` · **Tests:** `test/core/ai/{assistant_service,tools}_test.dart`, `test/widgets/assistant_test.dart`

### S32 · AI providers (bring your own key)
OpenAI, Anthropic (native Messages API), Google Gemini, OpenRouter (free
models only) and "Other provider" (any OpenAI-compatible HTTPS base URL; plain
http only to localhost/emulator) plus **On-device only**. Keys are typed in
Settings, kept in `SecretStore` (`reelsmith.ai.key.<mode>`: Android Keystore /
Windows Credential Manager), read per request and never displayed again;
a storage failure reads as "no key". A pasted key whose prefix matches another
provider offers to switch. Errors map to readable chat messages (rejected key,
quota, timeout, refusal). Test connection sends one tiny round without tools.
**Files:** `core/ai/{providers,transport,direct_transports,secret_store,ai_services}.dart` · **Tests:** `test/core/ai/{parser_providers,transports,settings_services}_test.dart` (loopback HTTP server, no external network)

### S33 · On-device planner (offline)
`OfflinePlanner` is a network-free `ChatTransport`: it maps common phrases
("first 10 seconds", "remove the first 3 seconds", "speed up 2x", "slow
motion", "rotate left", "mute", "volume 150%", "make it vertical for Reels",
"720p", "30 fps", "make a gif", "snapshot at 0:12", "extract audio as mp3",
"export as mp4") to the same tool calls, so validation, review and limits are
identical. Unknown text → help text. It is also the fallback when the service
is not set up ("X is not set up yet; using the on-device assistant") or the
network fails ("Online models unavailable (code); finishing on the device").
Every suggestion chip is understood offline.
**Files:** `core/ai/offline_planner.dart`, `assistant_service.dart` · **Tests:** `test/core/ai/offline_planner_test.dart`, `assistant_service_test.dart`

### S34 · AI review (Accept / Reject)
When a turn changed the edit, the panel shows "Keep the AI changes?" with a
one-line summary. Accept keeps it; Reject restores the edit from before the
turn (trim, crop, rotation, speed, volume…) and adds "Changes undone."
Sending a new message accepts implicitly. Exports already queued are not
undone (they are normal jobs in the queue).
**Files:** `core/ai/assistant_service.dart`, `features/assistant/assistant_panel.dart` · **Tests:** `test/core/ai/assistant_service_test.dart`, `test/widgets/assistant_test.dart` (Reject restores, Accept)

### S35 · What the AI sees (privacy)
Only text leaves the device: the system prompt, clip metadata (duration,
size, fps, codecs, audio flag, current edit, engine formats), the
conversation and tool results. Never the video, frames, thumbnails, audio,
file names or paths. `PrivacyGuard` rejects any outbound payload with media
fields/parts, base64 media, local URIs, paths or media file names (also in
the user's message); tool results are scrubbed (source name → "the current
clip"). **What the AI sees** shows the exact context and the exact last request
and can copy them. "Never use online AI" forces on-device mode.
**Files:** `core/ai/{privacy_guard,transport,tool_executor}.dart`, `features/assistant/ai_context_view.dart` · **Tests:** `test/core/ai/privacy_guard_test.dart`, `transports_test.dart`, `test/widgets/assistant_test.dart` ("never the file name or path")

### S36 · AI settings
Settings → AI assistant (after Appearance): provider radio cards with a
"Key saved" badge, obscured key field (Save key / Remove key), API address
for Other provider (validated), model chips + custom id (validated, free-only
for OpenRouter), "Never use online AI", Test connection, privacy note and an
"Editor uses: model · provider" line. Persisted under `ai` in settings.json
(`mode`, `models`, `customBaseUrl`, `localOnly`; unknown/invalid values drop
to defaults); the key is not part of it. The editor's setup banner "Add key"
opens Settings scrolled to this section. No filled primary button on Settings.
**Files:** `features/settings/ai_settings_section.dart`, `core/settings/app_settings.dart`, `core/ai/ai_services.dart` · **Tests:** `test/widgets/settings_ai_test.dart`, `test/core/ai/settings_services_test.dart`

### S37 · Redesign hierarchy
Every page: nav → title + context → **one** accent primary → content →
secondary (outlined/ghost) → metadata. Media: convert in the header (desktop)
or sticky convert bar (phone); empty states offer one primary. Editor: the
active tool's primary pinned at the panel bottom; the AI tab has none (the
composer's Send is its action). Queue and Settings have none. The sidebar
"Add videos" is tonal. Phone navigation is a floating pill inset from the edges
and above the system gesture inset; the body, convert bar and progress pill end
above it. Page entrance fade 260 ms (skipped with reduce-motion).
**Files:** `lib/ui/*`, `lib/app/{app,theme}.dart`, `lib/features/*` · **Tests:** `test/widgets/redesign_test.dart`, `phone_layout_test.dart`

### S38 · Bug-audit fixes (2026-12)
Overwrite never targets another library/queued source (`protectedPaths`);
Opus never goes into MOV/AVI (AAC/MP3 instead) and always ends with a legal
`aformat` layout; MP4 `mov_text` → SRT for MKV; flip before rotate (matches
preview/Android); fast merge refuses audio layout mismatches; retry refused
when a newer job owns the output; cancelled frame exports clean up; custom
quality clamps 0–63; probe/test-encode/thumbnail children are killed on
timeout; Android: debounced foreground-service stop, guarded second pass and
folder picker, separate `work` executor, GIF frames spilled to disk with a
1 GiB budget.
**Files:** `job_factory.dart`, `job_queue.dart`, `command_builder.dart`, `android_task_builder.dart`, `process_timeout.dart`, `media_info.dart`, Kotlin engine/service · **Tests:** `test/core/{command_builder,jobs,android_engine,app_controller_protect}_test.dart`, `test/e2e/audit_regressions_e2e_test.dart`
