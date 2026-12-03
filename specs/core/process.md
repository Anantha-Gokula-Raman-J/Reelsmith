# Process (runner, progress, toolchain, thumbnails) spec
Source: lib/core/ffmpeg/{ffmpeg_runner,progress_parser,toolchain,thumbnails,process_timeout}.dart | Language: Dart | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
Runs ffmpeg/ffprobe as direct child processes (never through a shell), parses
`-progress pipe:1` output, locates the bundled binaries (installed next to reelsmith.exe by the Windows CMake step; legacy asset extraction as fallback), detects
working GPU encoders with real test encodes, probes media, and caches
thumbnails. Depends on: commands (`encoderName`, `thumbnail`), models
(`MediaInfo.parse`), util/path_utils. External: `dart:io Process`, `rootBundle`.

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `MediaExecutor.run` (interface) | ffmpeg_runner.dart:31 | Executes a `BuiltCommand` for the queue; impls: ProcessFfmpegExecutor, AndroidMediaExecutor (platform), FakeExecutor (tests) |
| `ProcessFfmpegExecutor.run` → `runArgs` | ffmpeg_runner.dart:41, :44 | Real ffmpeg run of `cmd.args` with progress/log/cancel |
| `ProcessFfmpegExecutor.killTree` | ffmpeg_runner.dart:85 | `taskkill /PID /T /F` |
| `CancelToken.cancel` | ffmpeg_runner.dart:14 | Cooperative cancel |
| `ProgressParser.addLine` | progress_parser.dart:35 | key=value → `ProgressSample` per block |
| `ProgressSample.fraction` | progress_parser.dart:28 | Direct 0..1 progress from non-FFmpeg engines (takes precedence over outTime) |
| `parseFfmpegClock` | progress_parser.dart:73 | `HH:MM:SS.us` parsing |
| `progressFraction` | progress_parser.dart:86 | outTime/expected, capped 0.995 |
| `FfmpegToolchain.locate` | toolchain.dart:34 | Find ffmpeg.exe + ffprobe.exe (beside exe → legacy extracted asset → PATH); optional `@visibleForTesting` `exeDir`, `binDir`, `bundle` (defaults: app folder, `%LOCALAPPDATA%Reelsmithbin`, `rootBundle`) |
| `FfmpegToolchain.verify` | toolchain.dart:86 | Run `-version`, set `version` |
| `FfmpegToolchain.probeHardware` | toolchain.dart:100 | Fill `available` codec→backends |
| `FfmpegToolchain.isAvailable` / `anyHardware` | toolchain.dart:149, :151 | Query detection |
| `FfmpegToolchain.probe` | toolchain.dart:156 | ffprobe JSON → `MediaInfo` |
| `FfmpegToolchain.appDataDir` / `tempDir` | toolchain.dart:73, :80 | `%LOCALAPPDATA%\Reelsmith`, `%TEMP%\Reelsmith` |
| `shortVersion` | toolchain.dart:175 | Trim version line to date/semver |
| `ThumbnailService.frame` | thumbnails.dart:48 | Cached single JPEG |
| `ThumbnailService.strip` | thumbnails.dart:68 | N evenly spaced frames |

## 3. Data Flows
- Run with progress: `JobQueue._runCommand -> ProcessFfmpegExecutor.run -> ProcessFfmpegExecutor.runArgs -> Process.start (external) -> ProgressParser.addLine -> onProgress callback`
- Progress block: `ProgressParser.addLine -> ProgressParser._outTime -> parseFfmpegClock` (fallback when `out_time_us` missing)
- Progress → %: `JobQueue._runCommand -> progressFraction`
- Cancel: `JobQueue.cancel -> CancelToken.cancel -> ProcessFfmpegExecutor.run (whenCancelled) -> ProcessFfmpegExecutor.killTree -> Process.kill (external)`
- Startup: `AppController.init -> FfmpegEngine.create -> FfmpegToolchain.locate (beside reelsmith.exe: done) | (legacy) -> FfmpegToolchain.appDataDir -> FfmpegToolchain._extractIfChanged -> rootBundle.load (external)`
- Startup (cont.): `FfmpegEngine.create -> FfmpegToolchain.verify -> shortVersion`; `FfmpegEngine.create -> FfmpegToolchain.probeHardware -> CommandBuilder.encoderName -> FfmpegToolchain._testEncode`
- Re-detect (Settings): `_EncoderMatrix.build (button) -> AppController.redetect -> FfmpegEngine.redetect -> FfmpegToolchain.probeHardware -> AppController.attachEngine`
- Probe: `AppController._probe -> FfmpegEngine.probe -> FfmpegToolchain.probe -> Process.run ffprobe (external) -> MediaInfo.parse`
- Poster: `AppController._probe -> FfmpegEngine.thumbnail -> ThumbnailService.frame -> ThumbnailService._key -> ThumbnailService._acquire -> CommandBuilder.thumbnail -> Process.run (external) -> ThumbnailService._release`
- Filmstrip: `EditorViewState._loadThumbs -> FfmpegEngine.filmstrip -> ThumbnailService.strip -> ThumbnailService.frame`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `ProcessFfmpegExecutor.run` / `runArgs` | Start ffmpeg, stream stdout progress/stderr log, honour cancel | `cmd` (run) or `args` (runArgs), `onProgress`, `onLog`, `cancel` |
| `ProcessFfmpegExecutor.killTree` | Kill process tree | `pid` |
| `CancelToken.cancel` | Signal cancel | — |
| `ProgressParser.addLine` | Feed one stdout line | `rawLine` |
| `parseFfmpegClock` | Parse clock | `text` |
| `progressFraction` | Compute fraction | `outTime`, `expected` |
| `FfmpegToolchain.locate` | Resolve binaries | `onStatus`, test-only `exeDir`, `binDir`, `bundle` |
| `FfmpegToolchain.verify` | Health check | — |
| `FfmpegToolchain.probeHardware` | GPU detection | — |
| `FfmpegToolchain.probe` | Media probe | `path` |
| `FfmpegToolchain.appDataDir` / `tempDir` | Paths | — |
| `shortVersion` | Version label | `versionLine` |
| `ThumbnailService.frame` | One thumbnail | `input`, `at`, `height` |
| `ThumbnailService.strip` | Filmstrip | `input`, `duration`, `count`, `height` |
| Traced private callees | `ProgressParser._outTime` progress_parser.dart:57, `FfmpegToolchain._extractIfChanged(bundle, asset, target)` toolchain.dart:61, `_testEncode` :111, `ThumbnailService._key` thumbnails.dart:19, `_acquire` :32, `_release` :43 | — |

## 5. Edge Cases
- Token already cancelled → returns `RunResult(cancelled: true)` without starting (ffmpeg_runner.dart:50)
- `ProcessException` on start → `RunResult(exitCode: -1, "Could not start FFmpeg…")` (:54)
- stderr kept as last 40 lines for error summaries (:68); decoding is UTF-8 with `allowMalformed`
- Cancel kills with taskkill then `proc.kill` (killTree call :74); exit still awaited
- Progress values `N/A` / negative → ignored or clamped to zero (progress_parser.dart:57–70, :73–83); block values never leak into the next block (cleared at end of addLine)
- `progressFraction` returns 0 for null/zero expected, caps at 0.995 until exit (:86–91)
- Binaries next to the exe win; else asset extraction re-runs only if size differs; write via `.partial` + rename (toolchain.dart:52–70; the bundle is injectable for tests); missing assets → `ffmpeg`/`ffprobe` on PATH (:55–58)
- HW detection: every (backend × H.264/HEVC/AV1) is a real 2-frame encode with 15 s timeout; CPU always available (:89–108, :109)
- ffprobe non-zero exit → `ProbeException(last stderr line or 'Unsupported or corrupt file')` (:148–151); 30 s timeout (:147)
- Probe (30 s), HW test encodes (15 s) and thumbnails (20 s) run through `runWithTimeout` (process_timeout.dart): on timeout the child is killed (`Process.start` + `kill`), then `TimeoutException`; a plain `Process.run(...).timeout()` left ffprobe/ffmpeg running on hung shares or GPU drivers
- Thumbnails: ≤3 concurrent ffmpeg runs; duplicate requests share one future; failures return null; cache key includes size+mtime (thumbnails.dart:19–66)

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec generated | all |
| 2026-11-15 | no-vcs | `FfmpegExecutor` → `MediaExecutor.run(BuiltCommand)`; `ProcessFfmpegExecutor.runArgs`; `ProgressSample.fraction`; line refs refreshed. Android executor in specs/platform/android-dart.md | MediaExecutor.run, ProcessFfmpegExecutor.run/runArgs, ProgressSample |
| 2026-11-15 | no-vcs | ffmpeg.exe/ffprobe.exe are no longer Flutter assets (kept out of the APK); the Windows CMake install puts them beside reelsmith.exe, which `locate` checks first; line refs refreshed | FfmpegToolchain.locate |
| 2026-12-03 | no-vcs | Audit 02 #13: `runWithTimeout` kills the child on timeout (probe, _testEncode, ThumbnailService.frame); `FfmpegToolchain.probeTimeout` | FfmpegToolchain.probe/_testEncode, ThumbnailService.frame, runWithTimeout |
| 2026-12-04 | no-vcs | `locate` gained optional `@visibleForTesting` `exeDir`/`binDir`/`bundle` (fake AssetBundle in tests, defaults unchanged); toolchain.dart line refs refreshed | FfmpegToolchain.locate, _extractIfChanged |
