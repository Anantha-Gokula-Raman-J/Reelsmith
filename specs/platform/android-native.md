# Android native (Kotlin) spec
Source: android/app/src/main/kotlin/com/reelsmith/reelsmith/{ReelsmithEngine,GifEncoder,SilentAudio,ReelsmithPlayer,ProcessingService,MainActivity}.kt | Language: Kotlin | Commit: no-vcs | Generated: 2026-11-15

## 1. Overview
`ReelsmithEngine` (ReelsmithEngine.kt:72) handles the engine channel: device
info, probing, thumbnails, running task maps, cancel, SAF pickers, shared
intents, open/share. Transforms use Media3 Transformer on the main looper;
bitmap tasks (GIF, snapshot, frames) run on a 2-thread executor with
MediaMetadataRetriever. `GifEncoder` (GifEncoder.kt:17) writes GIF89a.
`ReelsmithPlayerHost` (ReelsmithPlayer.kt:26) runs ExoPlayers into Flutter
SurfaceProducer textures. `ProcessingService` (ProcessingService.kt:21) is a
foreground service with a progress notification. `MainActivity`
(MainActivity.kt:11) wires channels and forwards activity results/intents.
Depends on: AndroidX Media3 1.11.1 (external), androidx.core (external), Android framework (external).

## 2. APIs and Use Cases
| API | Entry point (file:line) | Use case |
|---|---|---|
| `ReelsmithEngine.onMethodCall` | ReelsmithEngine.kt:106 | Dispatch: init, filesDir, probe, thumbnail, filmstrip, run, cancel, pickVideos, pickFolder, open, share, sharedUris (:109–120) |
| `ReelsmithEngine.init` | ReelsmithEngine.kt:141 | SDK, device, video encoder MIMEs, dirs; creates external files dir + public Reelsmith folders |
| `ReelsmithEngine.probe` | ReelsmithEngine.kt:216 | MediaExtractor + MMR → probe map |
| `ReelsmithEngine.thumbnail` / `filmstrip` | ReelsmithEngine.kt:286, :279 | Cached JPEGs (one retriever per strip) |
| `ReelsmithEngine.run` | ReelsmithEngine.kt:319 | Start task, FGS, reply `{ok, cancelled, error}` |
| `ReelsmithEngine.cancel` | ReelsmithEngine.kt:428 | Flag + `transformer.cancel()` |
| `ReelsmithEngine.transform` | ReelsmithEngine.kt:505 | Media3 Transformer export (+ target-size corrective pass) |
| `ReelsmithEngine.gif` / `snapshot` / `frames` | ReelsmithEngine.kt:709, :682, :691 | Bitmap tasks |
| `ReelsmithEngine.onActivityResult` | ReelsmithEngine.kt:784 | SAF results → URIs (persistable read grants) |
| `ReelsmithEngine.onIntent` | ReelsmithEngine.kt:829 | SEND / SEND_MULTIPLE / VIEW video → `shared` with `{uris, view}` (`view` = ACTION_VIEW, "Open with"); `sharedUris` (:121) returns the same map for launch intents |
| `ReelsmithEngine.open` / `share` | ReelsmithEngine.kt:862, :872 | ACTION_VIEW / ACTION_SEND chooser |
| `GifEncoder.buildPalette` (companion) | GifEncoder.kt:228 | Median-cut global palette |
| `GifEncoder.addFrame` / `finish` | GifEncoder.kt:64, :82 | Map + LZW one frame; trailer |
| `ReelsmithPlayerHost.onMethodCall` → `handle` | ReelsmithPlayer.kt:70, :79 | create/open/play/pause/seek{ms, fast}/volume/rate/loop/dispose; any throw → `result.error("player")` (never crashes the app) |
| `ReelsmithPlayerHost.emit` | ReelsmithPlayer.kt:51 | Every ~80 ms: `{id, pos, dur, buf, playing, ended, rotation, w, h, error?}`; `w`/`h` = display size from `videoFormat` with `rotationDegrees` applied (the producer may rotate frames itself and report `rotation` 0); `error` set by `onPlayerError` |
| `ProcessingService.start` / `stop` / `update` | ProcessingService.kt:28, :35, :41 | Foreground service + notification |
| `MainActivity.configureFlutterEngine` | MainActivity.kt:15 | Register channels |

## 3. Data Flows
- Init: `AndroidEngine.create (Dart) -> ReelsmithEngine.onMethodCall -> ReelsmithEngine.init -> ReelsmithEngine.askStorage (posted; Android 7–10 only)`
- Probe: `ReelsmithEngine.onMethodCall -> ReelsmithEngine.async -> ReelsmithEngine.probe -> ReelsmithEngine.nameAndSize -> ReelsmithEngine.retriever`
- Filmstrip: `ReelsmithEngine.onMethodCall -> ReelsmithEngine.async -> ReelsmithEngine.filmstrip -> ReelsmithEngine.retriever -> ReelsmithEngine.thumbnailWith`
- Run (transform): `ReelsmithEngine.onMethodCall -> ReelsmithEngine.run -> ReelsmithEngine.needsStoragePermission (Android 7–10) -> ReelsmithEngine.askNotificationsOnce -> ProcessingService.start -> ReelsmithEngine.transform -> ReelsmithEngine.audioProcessors -> ReelsmithEngine.videoEffects -> Transformer.start (external) -> poll getProgress -> ReelsmithEngine.emitProgress -> ProcessingService.update`
- Transform done: `Transformer.Listener.onCompleted -> ReelsmithEngine.mediaScan (serialized) -> MediaScannerConnection.scanFile (external) -> done -> ReelsmithEngine.run finish -> ProcessingService.stop`
- Merge with clips lacking audio: `ReelsmithEngine.run (io thread) -> ReelsmithEngine.withSilentTracks -> ReelsmithEngine.audioTrackInfo (per input) -> SilentAudio.addTo (temp copy: video samples copied + silent AAC) -> main.post -> ReelsmithEngine.transform (temps deleted on finish)`
- Target size overshoot: `onCompleted (actual > target·1.08, attempt 0) -> ReelsmithEngine.transform (attempt 1, scaled bitrate + scaleHeight)`
- Transform error: `Transformer.Listener.onError -> File.delete -> done(false, errorCodeName: cause)`; setup exception: `ReelsmithEngine.run (catch) -> ReelsmithEngine.cleanup -> finish(false)`
- GIF: `ReelsmithEngine.run -> ReelsmithEngine.gif -> ReelsmithEngine.frameAt -> ReelsmithEngine.transformed -> GifEncoder.buildPalette -> GifEncoder.addFrame -> GifEncoder.finish -> ReelsmithEngine.scan`
- Snapshot: `ReelsmithEngine.run -> ReelsmithEngine.snapshot -> ReelsmithEngine.frameAt -> ReelsmithEngine.save -> ReelsmithEngine.scan`
- Frames: `ReelsmithEngine.run -> ReelsmithEngine.frames -> ReelsmithEngine.frameAt -> ReelsmithEngine.save -> ReelsmithEngine.emitProgress`
- Cancel: `ReelsmithEngine.cancel -> Transformer.cancel (external)`; bitmap loops check `job.cancelled` → `cleanup`
- Pickers: `ReelsmithEngine.pickVideos|pickFolder -> Activity.startActivityForResult (external) -> MainActivity.onActivityResult -> ReelsmithEngine.onActivityResult -> ReelsmithEngine.listTree (folder)`
- Shared intent: `MainActivity.configureFlutterEngine|onNewIntent -> ReelsmithEngine.onIntent -> channel.invokeMethod('shared')`
- Open/share: `ReelsmithEngine.open|share -> ReelsmithEngine.contentUriFor -> ReelsmithEngine.mediaScan (serialized) -> MediaScannerConnection.scanFile (external) -> startActivity`
- Player: `ReelsmithPlayerHost.onMethodCall('create') -> handle -> TextureRegistry.createSurfaceProducer (external) -> ExoPlayer.setVideoSurface`; ticker → `ReelsmithPlayerHost.emit`
- Seek: `handle('seek') -> ExoPlayer.setSeekParameters(fast ? CLOSEST_SYNC : EXACT) -> ExoPlayer.seekTo`; loop: `handle('loop') -> repeatMode ONE|OFF`

## 4. Entry Points
| Entry point (method) | Usage summary | Input parameters |
|---|---|---|
| `ReelsmithEngine.onMethodCall` | Channel dispatch | `call`, `result` |
| `ReelsmithEngine.init` | Device info | — |
| `ReelsmithEngine.probe` | Probe | `s` (path or URI) |
| `ReelsmithEngine.thumbnail` / `filmstrip` / `thumbnailWith` | Thumbnails | `s`, `atMs`/`durationMs`,`count`, `height` |
| `ReelsmithEngine.run` | Start task | `id`, `task`, `result` |
| `ReelsmithEngine.cancel` | Cancel | `id` |
| `ReelsmithEngine.transform` | Transformer export | `id`, `job`, `task`, `done`, `attempt` |
| `ReelsmithEngine.gif` / `snapshot` / `frames` | Bitmap tasks | `id`, `job`, `task` |
| `ReelsmithEngine.onActivityResult` / `onIntent` | Activity callbacks | `requestCode`, `resultCode`, `data` / `intent` |
| `ReelsmithEngine.open` / `share` | Intents | `path` |
| `GifEncoder.buildPalette` / `addFrame` / `finish` | GIF | `samples`, `maxColors` / `argb`, `seconds`, `dither` |
| `ReelsmithPlayerHost.onMethodCall` / `emit` / `disposeAll` | Player | `call` / `id`, `e` |
| `ProcessingService.start` / `stop` / `update` | FGS | `context`, (`fractions`, `title`) |
| Traced private callees | `emitProgress` :100, `async` :128, `uriOf` :175, `audioTrackInfo` :178, `withSilentTracks` :388, `retriever` :197, `nameAndSize` :203, `needsStoragePermission` :406, `askStorage` :410, `askNotificationsOnce` :419, `cleanup` :434, `scan` :438, `mediaScan` :451, `videoEffects` :476, `audioProcessors` :496, `frameAt` :634, `transformed` :662, `save` :677, `pickVideos` :768, `pickFolder` :776, `listTree` :810, `contentUriFor` :849; `SilentAudio.addTo` SilentAudio.kt:26, `encodeSilence` :94; `GifEncoder.mapPixels` :114, `nearest` :95, `lzw` :179 | — |

## 5. Edge Cases
- Any exception in a posted task → logged, `cleanup` (delete output; for frame tasks the `frame_*` files of the pattern's folder and the folder when empty), `finish(false, message)`; never escapes to the main looper (ReelsmithEngine.kt:341–381). Also guarded: the target-size corrective pass (`main.post { transform(attempt = 1) }` → `done(false, msg)`), the folder-picker listing on `io` (failure → empty list, the Dart future always completes; missing `data.data` → empty list), `async` catches `Throwable` (OOM from a full-frame decode on API 24–26), player ticker `emit`
- Executors: `io` (2 threads) only for short calls (probe, thumbnail, filmstrip, folder listing); job work (gif/snapshot/frames, merge preparation) runs on `work` (cached pool, one thread per job) so running jobs never starve probes/posters/"Add folder"
- Native leaks closed: `retriever()` releases the MMR when `setDataSource` throws; `probe` releases the extractor in `finally`; `SilentAudio.addTo` opens the source inside its try
- `finish` is guarded by an AtomicBoolean; last job finishing schedules the FGS stop (`ProcessingService.stop`, debounced 3 s; `start` cancels a pending stop via a generation counter), so a queue's next `run` keeps the running service instead of restarting it from the background (Android 12+ `ForegroundServiceStartNotAllowedException`) and a very fast job can't stop it before `startForeground`. A failed `startForegroundService` resets `running` so the next job retries (:332–338)
- Probe: unreadable → "Unsupported or corrupt file"; no tracks → "No playable video or audio"; fps fallback from frame count/duration; rotation from MMR
- Thumbnails cached by URI hash + time + height; failures → null; API 27+ `getScaledFrameAtTime`, API 24–26 full frame → uprighted if in coded orientation → `createScaledBitmap`
- Transform: output deleted before start; multi-input sequences declare track types; clips without audio get a real silent AAC track first (`withSilentTracks` → `SilentAudio`, cancellable, temps in cacheDir) because every Media3 silence mechanism (generated silence, `addGap`, a parallel audio sequence) stalled with a muxing timeout on the emulator (API 37); if no clip has audio the output is video-only; unreadable input → treated as having audio so Media3 reports the error; fast merge (`transmux`, single sequence, no canvas effect) → `Composition.setTransmuxVideo/Audio(true)`; letterbox to first clip; trim optimisation only for single-input stream copy with trim; CBR when `bitrateMode == cbr`; poller exits when the job ends or the transformer is replaced (:505–628)
- Target size: overshoot >8% → one second pass, bitrate × 0.95·target/actual and height × √ratio (min 144, even)
- Media3 crop is NDC; rotation converted CW → CCW; flips via negative scale
- `frameAt` normalizes frames returned in coded orientation, then crop (clamped), user rotation/flips, scale to target width (:634–660)
- GIF: frames sampled at fps over trimmed range ÷ speed; palette from ≤120k pixels sampled while decoding; pass 1 spills ARGB frames to `cacheDir/gif_<id>_*.raw`, pass 2 streams them back one at a time into the encoder (heap ≈ 2 frames instead of all; spill deleted in `finally`); `OutOfMemoryError` → "Not enough memory for this GIF. Trim the clip or choose a smaller width or frame rate."; Dart rejects > 1 GiB of raw frames up front (specs/core/engines.md); delays accumulate fractional centiseconds (min 2); loop ext only when looping
- Player ticker: `create` removes a still-pending ticker before posting, so dispose → create within 80 ms never runs two tickers (duplicate events)
- Snapshot formats: PNG, JPEG q98, WebP lossless (API 30+)
- Pickers: cancel → empty list; folder listing skips dot-files, max depth 8, sorted by name
- Media scans are serialized on one thread (`mediaScan`, 15 s per file cap): overlapping `scanFile` calls crash the app on Android 17 (`stableCount < 0` on a system thread)
- Android 7–10 (API ≤ 29): WRITE_EXTERNAL_STORAGE (manifest maxSdk 29, `requestLegacyExternalStorage`) is requested at `init`; a job started without it fails at once with a readable message and asks again. Android 11+ needs no storage permission
- API 24–25: FGS started via `ContextCompat.startForegroundService` (plain startService); notification channel only created on API 26+
- Notification permission requested on first job (Android 13+), not at launch; encoding works without it
- FGS type mediaProcessing on API 35+, dataSync below; `onTimeout` stops cleanly
- Player: surface re-attached on `onSurfaceAvailable`; `play` at end seeks to 0; `SeekParameters.EXACT`

## 6. History
| Date | Commit | Change | Affected methods |
|---|---|---|---|
| 2026-11-15 | no-vcs | Initial spec (Android platform work) | all |
| 2026-11-15 | no-vcs | Merges with silent clips: silent AAC track added first (`withSilentTracks`, new SilentAudio.kt); fast merges set `setTransmuxVideo/Audio` (no re-encode); line refs refreshed ; media scans serialized (`mediaScan`)| ReelsmithEngine.run, ReelsmithEngine.withSilentTracks, ReelsmithEngine.transform, ReelsmithEngine.audioTrackInfo, SilentAudio.addTo , ReelsmithEngine.mediaScan |
| 2026-11-15 | no-vcs | minSdk 30 → 24 (Android 7.0+): storage permission gate for API ≤ 29, thumbnail fallback below API 27, ContextCompat FGS start, channel only on API 26+, SilentAudio no `removeKey`; line refs refreshed | ReelsmithEngine.run, ReelsmithEngine.init, ReelsmithEngine.thumbnailWith, ReelsmithEngine.needsStoragePermission, ReelsmithEngine.askStorage, ProcessingService.start, SilentAudio.addTo |
| 2026-11-21 | no-vcs | Player events extended (buf, ended, w/h, error), loop + fast seek, call errors returned instead of thrown; shared intents carry a view flag | ReelsmithPlayerHost.handle/emit, ReelsmithEngine.onIntent, sharedUris |
| 2026-11-21 | no-vcs | Display size computed natively from videoFormat + rotationDegrees (surface producer may apply rotation and report 0) | ReelsmithPlayerHost.emit |
| 2026-12-03 | no-vcs | Audit 02: FGS stop debounced + start failure resets state (#6); rule-8 guards on target-size retry, folder listing, `async` Throwable (#7); `work` executor for job work (#8); GIF frames spilled to cache + OOM message (#9); frame cleanup on cancel/fail (#12); MMR/extractor leaks, single player ticker (#13). Line refs after :75 shift | ProcessingService.start/stop, ReelsmithEngine.run/async/retriever/probe/cleanup/transform/gif/onActivityResult, SilentAudio.addTo, ReelsmithPlayerHost.ticker/handle |
