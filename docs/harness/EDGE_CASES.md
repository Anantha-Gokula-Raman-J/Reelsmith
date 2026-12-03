# Edge cases to verify when editing

✅ = covered by an automated test (name in brackets) · 👁 = manual check.
Re-verify every row in the sections you touched.

## File names & paths
| Case | Expectation | Check |
|---|---|---|
| `&`, `^`, `%`, `(`, `)`, spaces, unicode in names | Passed verbatim, no shell | ✅ e2e `probe reads… unicode` |
| `%` in a folder used for frame sequences | `%%` escaping | ✅ `image sequence pattern escapes %` |
| Windows reserved names / chars in suffix | Sanitized | ✅ `sanitizeFileName…` |
| Output == source (same folder, same ext) | ` (compressed)` appended | ✅ `never overwrites the source` |
| Two queued jobs → same output | Second gets ` (2)` | ✅ `rename policy…`, `overwrite policy still de-duplicates` |
| Output == another library / queued source (a.mkv next to a.mp4, "Same folder" + "Overwrite") | Never overwritten: ` (compressed)` (or ` (n)`) — library + active job inputs are protected | ✅ `audit #1: overwrite never targets another protected source`, `batch convert of a.mkv + a.mp4 never targets either source` |
| Case-only differences (`A.MP4` vs `a.mp4`) | Treated as same file | ✅ `samePath…`, `duplicate adds are ignored` |
| Paths > 260 chars | `longPathSafe` available; FFmpeg handles | 👁 |
| UNC / network share sources | Works; slower probing | 👁 |
| Read-only or full destination | Job fails with FFmpeg's error line | 👁 |
| Folder scan hits access-denied subfolder | Returns what it could read | 👁 |

## Media
| Case | Expectation | Check |
|---|---|---|
| Corrupt / non-media file | Listed with error, unselected | ✅ e2e `corrupt input…`, widget `flags unreadable files` |
| Duration `N/A` | Duration 0, target-size rejected, editor uses player duration | ✅ `N/A duration…`, `target size with unknown duration` |
| Cover art stream (mjpeg attached_pic) | Ignored | ✅ `ignores cover art…` |
| Rotated phone video | Display size swapped, crop in display space | ✅ `applies display-matrix rotation` |
| Interlaced TS | Deinterlace pre-enabled in editor | ✅ `interlaced TS…` + 👁 editor switch |
| No audio | `-an`, merges synthesize silence, Audio tab shows empty state | ✅ `re-encode merge…`, e2e `merge…` |
| Audio-only file | Not openable in editor, GIF rejected | ✅ `long clip warns; audio-only rejected` |
| > 2 GB / 4 GB files | Sizes parsed as int64 | ✅ `interlaced TS…` (4 GiB) |
| Multiple audio tracks | All mapped (`0:a?`) | ✅ maps in `convert` |
| Image subtitles (PGS/DVB) to MP4 | Dropped with warning | ✅ `subtitles preserved in MKV only` |
| MP4 `mov_text` subtitles → MKV (copy or re-encode) | Converted to SRT per stream (`-c:s:N srt`), other subtitle streams copied | ✅ `#4 MediaInfo keeps subtitle codecs…`, e2e `#4 MP4 with a mov_text subtitle…` |
| AC3/EAC3/DTS 5.1(side) → WebM or Opus export | `aformat` to a libopus layout (5.1 stays 6 channels) | ✅ `#3 every Opus encode…`, e2e `#3 AC3 5.1(side)…` |
| VFR sources | Progress uses time, not frames | ✅ by design (S9) |

## Encoding
| Case | Expectation | Check |
|---|---|---|
| GPU missing / driver too old | Retry on CPU once, `usedFallback` | ✅ `hardware failure retries…`, e2e `a failing GPU encode falls back` |
| Codec not valid for container | `normalized()` picks a legal codec | ✅ `normalized() fixes illegal…` |
| Stream copy + filters | Clear error, editor disables the tile | ✅ `rejects video filters` |
| Stream copy + trim | Keyframe warning, `make_zero` | ✅ `trimmed stream copy…` |
| Output larger than source | Deleted, job *skipped* with sizes | ✅ `keep original if larger…` |
| FFmpeg exits 0 but writes nothing | Failed | ✅ `zero-byte output…` |
| Very small target size | 100 kbps floor + warning | ✅ `target size too small…` |
| Speed 4× / 0.25× | atempo chained | ✅ `atempo chain…` |
| Odd crop / scale sizes | Forced even | ✅ `filter order…` |
| Opus chosen for MOV / AVI | AAC (MOV) / MP3 (AVI) + warning | ✅ `#2 Opus is never written into MOV…`, e2e `#2 Opus picked for MOV / AVI…` |
| Rotate 90/270 + flip | Flip, then rotate — output matches the editor preview and Android | ✅ `filter order…`, e2e `#5 rotate 90 + flip H…` (pixel check) |
| Fast merge with different audio (one silent, AAC + Opus, mono vs stereo, 44.1 vs 48 kHz) | Refused: "Use Re-encode merge" (both engines) | ✅ `#10 fast merge refuses audio mismatches`, `audit #10` (Android builder) |
| ffprobe / test encode / thumbnail hangs | Child killed at the timeout (30 / 15 / 20 s) | ✅ e2e `#13 runWithTimeout kills the child…` |
| Custom CRF 52–63 for AV1/VP9 | Survives a restart (settings clamp 0–63; builder clamps per codec) | ✅ `#13 custom quality survives…` |

## Editor
| Case | Expectation | Check |
|---|---|---|
| Out before In | Clamped, min 100 ms clip | ✅ `out point can never precede in point` |
| Handles dragged past each other / past end | Clamped | ✅ `TrimTimeline › *` |
| Typing in any text field (timecode, AI composer) while shortcuts are active | Keys go to the text field (guard checks an `EditableText` ancestor of the focus) | ✅ `assistant_test › desktop: Enter sends; typing shortcut keys in the composer does not drive the editor` + 👁 timecode box |
| Invalid typed timecode | Field shows "Invalid", value unchanged | 👁 (`parseClock` ✅) |
| Switching files / leaving editor | Player disposed, no leaks | ✅ `leaving the editor disposes the player` |
| Loop on, playhead reaches Out | Seeks to In | 👁 |
| Snapshot during playback | Captures timestamp at keypress | ✅ `S key captures…` |
| Narrow window (min 1040×680 logical) | No overflow: compact transport/trim rows | ✅ widget tests at 1440 px + 👁 at min size |

## Queue
| Case | Expectation | Check |
|---|---|---|
| Cancel running | Process tree killed, partial deleted, next starts | ✅ `cancel running job…`, e2e cancel |
| Cancel queued | Never runs | ✅ `cancel queued job…` |
| Pause with running jobs | Running finish, no new starts | ✅ `pause stops new jobs…` |
| Concurrency change mid-run | Applies to next scheduling | 👁 |
| Retry failed | Same output path, re-runs | ✅ `retry re-runs…` |
| Retry when a newer job owns that output (unfinished or done) | Refused with a message; status unchanged | ✅ `audit #11: retry is refused…` |
| Cancel / fail a frame export | `frame_NNNNN` files and the empty folder removed (other files kept) | ✅ `audit #12: cancelled frame export…`; Android `cleanup` deletes the pattern folder 👁 |
| App closed while encoding | Confirm dialog; jobs cancelled, partials removed, then exit (Windows does not kill children) | 👁 |

## Settings & startup
| Case | Expectation | Check |
|---|---|---|
| Corrupt settings.json | Defaults | ✅ `corrupt or hostile values…` |
| Saved GPU backend no longer available | Downgraded to CPU | 👁 (`attachToolchain`) |
| Assets missing (dev build) | Falls back to PATH ffmpeg | 👁 |
| App update with new ffmpeg | New ffmpeg.exe installed beside reelsmith.exe by the build; release APK contains no .exe (check `unzip -l`) | 👁 |
| Files passed on command line / Open with | Added to library | 👁 |

## Android (Media3 engine, phone UI)
✅A = covered by on-device `integration_test/` (emulator) · ✅ = host unit/widget test · 👁 = manual.

| Case | Expectation | Check |
|---|---|---|
| Picked files are `content://` URIs (no path, no extension) | Display name from OpenableColumns; outputs named after it; merge output `.mp4` | ✅ `JobFactory with fixed output roots`, 👁 SAF picker flow |
| Outputs | Movies/Reelsmith (video), Pictures/Reelsmith (GIF/images/frames), Music/Reelsmith (audio); scanned into MediaStore | ✅A `engine reports … public output folders`, `GIF`, `extract audio` |
| `adb`/tests create `Android/data/<pkg>` before the app | App is denied access → app creates it via `getExternalFilesDir` first | ✅A setUpAll + `tool/android_e2e.ps1` |
| Unsupported request (MKV/WebM, VP9, WebP GIF, MP3 export) | Option hidden by caps; if forced → failed job with readable message | ✅ `rejects non-MP4 containers…`, ✅A `unsupported requests fail…` |
| Device lacks an encoder (e.g. AV1) | Codec not offered; builder error names available codecs | ✅ `rejects … missing encoders` |
| Rotated phone video (display matrix) | Probe swaps display size; transcode keeps it upright | ✅A `rotated portrait source converts upright` |
| Crop/rotate/flip/speed/scale on Android | Exact output geometry/length | ✅A `trim + crop + rotate + speed`, `resize + mute` |
| Stream copy + trim | Trim optimisation; length within one GOP | ✅A `stream copy (lossless)…` |
| Target size, software encoder overshoots | CBR + one corrective pass when > 8% over | ✅A `target size lands near…` |
| Merge with a silent clip | Silent clip first gets a real silent AAC track (SilentAudio), then a normal merge | ✅A `merge: … silent clip` |
| Several outputs finish together (merge, frames) | Media scans serialized; app must not crash (Android 17 scanner bug) | ✅A `merge: … silent clip` |
| Share to / Open with Reelsmith from another app | Videos land in Media (launch + while running); ungranted URI → "Unsupported or corrupt file" card | ✅U `shared videos` + 👁 |
| Exception inside a native task (bad composition) | Job fails with message; app keeps running | ✅A (merge regression), code rule in CLAUDE.md |
| Target-size second pass throws; folder picker on a revoked grant; OOM in a thumbnail | Job fails / empty list / error result — never an uncaught exception (rule 8) | 👁 (device) |
| Two long GIF/frame jobs running | Probes, posters, "Add folder" still answer (separate `work` executor) | 👁 (device) |
| Long or large GIF on a phone | Frames spilled to cache (low heap); > 1 GiB raw frames refused with "Trim the clip or choose a smaller width…"; OOM → readable message | ✅ `audit #9: GIF frame budget…`, 👁 30 s 640 px GIF on device |
| Editor item switched quickly (player dispose → create < 80 ms) | One event ticker (no doubled events) | 👁 (device) |
| Cancel during Transformer export | `transformer.cancel()`, partial deleted, status cancelled | ✅A `cancel a running transform…` |
| Corrupt file | Probe error, listed but unselectable | ✅A `probe: … corrupt`, ✅ widget tests |
| App backgrounded during encode | Foreground service + notification keeps it running; between queued jobs the service stop is debounced (3 s) so job 2+ never starts it from the background | 👁 queue 2 jobs, `adb shell input keyevent HOME`, both finish, notification stays |
| Android 13+ notifications permission denied | Encoding still works; no progress notification | 👁 |
| Android 7–10 (API 24–29) | Storage permission asked at launch; job without it fails with "needs permission to save…" and re-asks; thumbnails, service and silent-clip merge use API-24-safe paths | 👁 (needs an API 24–29 device/emulator) |
| Share/open output | MediaStore URI → ACTION_SEND / ACTION_VIEW | ✅ phone `queue job actions … Share`, 👁 chooser |
| "Share to Reelsmith" from another app | SEND/SEND_MULTIPLE/VIEW video intents add to the library | 👁 |
| 16 KB page-size devices (Android 15+) | No prebuilt native libs except Flutter/Media3 (no libmpv on Android) | ✅A runs on the 16 KB emulator |
| Phone width (412 dp) | No overflows: compact shell, list, sheet, editor, queue, settings | ✅ `phone_layout_test.dart` |
| Timeline ruler on narrow screens | Tick count adapts to width | ✅ phone editor test (was an overflow) |
| Options sheet longer than the screen | "Done" lives in the sheet header | ✅ phone sheet test |

## Player
| Case | Expectation | Check |
|---|---|---|
| Empty library | "Nothing to play yet" + Add videos | ✅ `empty player explains how to add videos` |
| Unreadable file in library | Not in the playlist | ✅ `opens the chosen item, autoplays…` |
| Control buttons under the video's double-tap detector | Respond immediately (gestures only on the video layer) | ✅ `controls: play/pause, mute, speed, loop, fit` |
| Keyboard focus held by the shell | Player takes focus; shortcuts work at once | ✅ `keyboard shortcuts seek…` |
| Scrub | Fast key-frame seeks while dragging, exact seek on release | ✅ `dragging the seek bar…` |
| End of item | Autoplay next; off → stay; loop → no advance | ✅ `autoplay moves to the next item…` |
| Last item ends | Stops (no wrap); N/P wrap | ✅ `keyboard shortcuts…` (wrap) |
| Fullscreen + system back | Back exits fullscreen, not the app | ✅ phone `Player tab…`, device `player: real ExoPlayer…` |
| Rotated portrait source (Android) | Display size portrait, aspect kept | ✅ `events: … display size (rotated) kept`, device test |
| Corrupt / unsupported stream | Error text on the stage, app keeps running | ✅ `playback errors are shown on the stage` |
| Current item removed from library | Falls back to the first playable item | ✅ `playPath adds and opens; … removal resets` |
| Android immersive / orientation lock released on exit | System bars + rotation restored | 👁 |
| Windows window fullscreen toggles | F / button / Esc | 👁 |
| "Open with Reelsmith" from a gallery / Explorer | Plays the file | 👁 (Android: intent; Windows: file association) |

## Design system
| Case | Expectation | Check |
|---|---|---|
| Phone width (touch type scale) | No overflow anywhere (ruler budgets from font size) | ✅ phone suites |
| Raw colours in features | None (tokens only) | 👁 review / grep `Color(0x` in lib/features |
| Light vs dark contrast | Secondary text readable on every canvas/surface/card/raised/muted tone | ✅ `redesign_test › token contrast` + 👁 `docs/screenshots/` |
| Accent contrast | Ember accent ≥ 3:1 as UI on surfaces; `onAccent` on accent and `textAccent` on surface/tint ≥ 4.5:1, both themes | ✅ `redesign_test › token contrast` |
| One accent primary per page | Media, Editor tool (incl. Continue → Export), empty Player/Queue have exactly one filled accent button; Queue with jobs, Settings and the AI tab have none (Send is an icon button); sidebar Add is tonal | ✅ `redesign_test › <size> pages`, `empty player and queue offer one primary action` |
| Phone nav inset | Floating pill sits above the system gesture inset; body, convert bar and progress pill end above it | ✅ `redesign_test › phone floating nav…` (24 px inset) |
| Tool tabs with 6 entries | Last tab reachable at 330 / 400 px and on touch | ✅ `redesign_test › ToolTabs…` |
| Media card Play disc | Shown on hover, focus, after first touch; always on touch platforms | ✅ `redesign_test › media card: Play is reachable without hover` |
| Reduced motion | Page entrance renders at once | ✅ `redesign_test › reduce motion shows the page at once` |

## AI assistant
✅ = host test (`test/core/ai/`, `test/widgets/assistant_test.dart`, `settings_ai_test.dart`; HTTP uses a loopback server) · 👁 = manual.

| Case | Expectation | Check |
|---|---|---|
| Payload with media fields, base64, `file://`/`content://`, drive/UNC/Android paths, media file names (also in keys) | `PrivacyViolation` → `privacy_violation`, nothing sent; user text that trips it is refused before the turn | ✅ `privacy_guard_test`, `transports_test` (guard before any request), `assistant_service_test` |
| Anthropic typed blocks / forged thinking block | Only text/tool/thinking blocks; only the exact sent-back thinking objects skip the guard | ✅ `privacy_guard_test`, `transports_test` |
| File name or path anywhere in context, payload log or tool results | Never present; results scrubbed to "the current clip" / "done" | ✅ `assistant_test › never the file name or path`, `tools_test` (scrub) |
| Invalid tool call (unknown tool/param, wrong type, out of range, past the end, upscaling, no audio, "original" with filters, tool not in caps, no clip) | `invalid call: …` result, nothing changes, the model may retry | ✅ `tools_test`, `assistant_test › invalid tool call fails as a ✕ step` |
| Text-embedded tool calls / malformed arguments | Parsed as inline calls or rejected with an error | ✅ `parser_providers_test` |
| Limits: > 6 rounds, > 12 calls per turn, long history | Stops with a safe message; extra calls fail; history trimmed without splitting a tool exchange | ✅ `assistant_service_test` |
| Key missing / base URL missing | Step "X is not set up yet; using the on-device assistant", nothing sent, request logged only if sent | ✅ `assistant_service_test`, `assistant_test › setup banner` |
| Network error, timeout, 5xx, empty or unreadable reply | Step "Online models unavailable (code); finishing on the device"; planner completes the turn | ✅ `assistant_service_test`, `transports_test` |
| 401 / quota / refusal / privacy errors | Error bubble with a readable message, no fallback | ✅ `assistant_test › a rejected key shows an error bubble`, `transports_test` |
| Offline phrase set (trim, speed, rotate, crop, mute, volume, resolution, fps, gif, snapshot, audio, export) | Same tools, same validation and review as online | ✅ `offline_planner_test` |
| Cancel (Stop) mid request / mid batch | HTTP client force-closed, "Stopped.", remaining calls "cancelled", input re-enabled | ✅ `assistant_service_test`, `assistant_test › Stop ends a running turn` |
| Leave the editor mid turn | Turn cancelled, service disposed after it unwinds, no host calls after dispose | ✅ `assistant_test › leaving the editor` |
| Review: Reject restores trim, crop, rotation, speed, volume; Accept keeps; a new message accepts | Edit equals the pre-turn edit after Reject; "Changes undone." | ✅ `assistant_service_test`, `assistant_test › Reject restores` |
| Exports after a rejected turn | Already queued jobs stay queued (normal jobs) | 👁 |
| Key storage: save, remove, never read back to the UI, field cleared, failure = "no key" | Field obscured; saved badge only | ✅ `settings_ai_test`, `settings_services_test` (MemorySecretStore, `failing`) |
| Key survives restart on Android Keystore / Windows Credential Manager | "Key saved" after restarting the app; removal deletes it | 👁 (device + Windows) |
| Backup restore on Android cannot decrypt the key | Reads as "no key"; user re-enters it | 👁 |
| Real provider call (OpenAI, Anthropic, Gemini, OpenRouter free model, custom/Ollama) | Test connection succeeds; a real edit conversation works; one multi-step prompt ("trim the first 10 s, make it vertical, export as MP4") | 👁 (needs a real key) |
| "Never use online AI" with an online provider selected | Offline planner used, warning line shown, nothing sent | ✅ `settings_ai_test`, `settings_services_test` |
| OpenRouter paid model id / custom base URL over http / over 500 chars | Rejected / dropped to defaults | ✅ `settings_ai_test`, `settings_services_test` |
| AI tab on phone with the keyboard open | Composer above the IME; transport and timeline hidden, preview shrinks; Send key submits | ✅ `assistant_test` (inset), 👁 real IME |
| Internet permission | Only the assistant uses the network; app works fully offline with On-device only | 👁 airplane mode |
