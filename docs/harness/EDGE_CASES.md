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

## Editor
| Case | Expectation | Check |
|---|---|---|
| Out before In | Clamped, min 100 ms clip | ✅ `out point can never precede in point` |
| Handles dragged past each other / past end | Clamped | ✅ `TrimTimeline › *` |
| Typing a timecode while shortcuts active | Keys go to the text field | 👁 |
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
| Cancel during Transformer export | `transformer.cancel()`, partial deleted, status cancelled | ✅A `cancel a running transform…` |
| Corrupt file | Probe error, listed but unselectable | ✅A `probe: … corrupt`, ✅ widget tests |
| App backgrounded during encode | Foreground service + notification keeps it running | 👁 |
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
| Light vs dark contrast | Secondary text readable on muted surfaces | 👁 `docs/screenshots/` |
| Reduce motion | Durations zero via `Motion.of` | 👁 |
