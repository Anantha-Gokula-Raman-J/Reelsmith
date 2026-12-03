package com.reelsmith.reelsmith

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Crop
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.Presentation
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Native side of the Android media engine (Dart: lib/platform/android/android_engine.dart).
 *
 * Method channel `reelsmith/engine`:
 *   init, filesDir, probe, thumbnail, run, cancel, pickVideos, pickFolder,
 *   open, share, sharedUris
 * Event channel `reelsmith/progress`: {id, fraction}
 *
 * Task ops (built by lib/core/engine/android_task_builder.dart):
 *   transform → Media3 Transformer (convert, trim, effects, audio-only, merge)
 *   gif       → MediaMetadataRetriever frames + [GifEncoder]
 *   snapshot  → one full-resolution frame (PNG/JPEG/WebP)
 *   frames    → frame every N ms into a numbered sequence
 */
@UnstableApi
class ReelsmithEngine(private val context: Context) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    var activity: Activity? = null
    private val main = Handler(Looper.getMainLooper())
    /** Short calls only (probe, thumbnails, filmstrip, folder listing). */
    private val io = Executors.newFixedThreadPool(2)
    /** Long job work (gif/snapshot/frames, merge preparation): one thread per
     *  job so running jobs never starve probes and posters on [io]. */
    private val work = Executors.newCachedThreadPool()
    private var progressSink: EventChannel.EventSink? = null
    private val jobs = ConcurrentHashMap<Int, RunningJob>()
    private var pendingPick: MethodChannel.Result? = null
    private var pendingPickRecursive = false
    private val sharedUris = mutableListOf<String>()
    private var sharedView = false // last delivery came from ACTION_VIEW ("Open with")
    var channel: MethodChannel? = null

    private class RunningJob(val cancelled: AtomicBoolean = AtomicBoolean(false)) {
        var transformer: Transformer? = null
        var fraction = 0.0
        var title = ""
    }

    companion object {
        const val PICK_VIDEOS = 7101
        const val PICK_FOLDER = 7102
        val VIDEO_EXT = setOf("mp4", "mkv", "mov", "avi", "webm", "3gp", "m4v", "ts", "mts", "m2ts", "flv", "wmv", "mpg", "mpeg")
    }

    // ------------------------------------------------------------ channel glue

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { progressSink = events }
    override fun onCancel(arguments: Any?) { progressSink = null }

    private fun emitProgress(id: Int, fraction: Double) {
        jobs[id]?.fraction = fraction
        main.post { progressSink?.success(mapOf("id" to id, "fraction" to fraction)) }
        ProcessingService.update(context, jobs.values.map { it.fraction }, jobs.values.firstOrNull()?.title ?: "")
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "init" -> result.success(init())
                "filesDir" -> result.success(context.filesDir.absolutePath)
                "probe" -> async(result) { probe(call.argument<String>("uri")!!) }
                "thumbnail" -> async(result) { thumbnail(call.argument<String>("uri")!!, (call.argument<Number>("atMs") ?: 0).toLong(), (call.argument<Number>("height") ?: 90).toInt()) }
                "filmstrip" -> async(result) { filmstrip(call.argument<String>("uri")!!, (call.argument<Number>("durationMs") ?: 0).toLong(), (call.argument<Number>("count") ?: 10).toInt(), (call.argument<Number>("height") ?: 72).toInt()) }
                "run" -> run(call.argument<Number>("id")!!.toInt(), call.argument<Map<String, Any?>>("task")!!, result)
                "cancel" -> { cancel(call.argument<Number>("id")!!.toInt()); result.success(null) }
                "pickVideos" -> pickVideos(result)
                "pickFolder" -> pickFolder(call.argument<Boolean>("recursive") ?: false, result)
                "open" -> { open(call.argument<String>("path")!!); result.success(null) }
                "share" -> { share(call.argument<String>("path")!!); result.success(null) }
                "sharedUris" -> { result.success(mapOf("uris" to sharedUris.toList(), "view" to sharedView)); sharedUris.clear() }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("engine", e.message ?: e.toString(), null)
        }
    }

    private fun async(result: MethodChannel.Result, block: () -> Any?) {
        io.execute {
            try {
                val v = block()
                main.post { result.success(v) }
            } catch (e: Throwable) {
                // Throwable: an OutOfMemoryError from a full-frame decode must not
                // escape the executor thread (rule 8) and the call must be answered.
                main.post { result.error("engine", e.message ?: e.toString(), null) }
            }
        }
    }

    // ------------------------------------------------------------------- init

    private fun init(): Map<String, Any?> {
        // Let the system create Android/data/<pkg>/files with the right owner
        // (if adb creates it first the app is denied access).
        val external = context.getExternalFilesDir(null)
        // Android 7–10: ask for storage access up front (outputs go to public folders).
        main.post { askStorage() }
        val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { it.isEncoder }
            .flatMap { it.supportedTypes.toList() }
            .map { it.lowercase() }
            .filter { it.startsWith("video/") }
            .distinct()
        fun publicDir(type: String): String {
            val d = File(Environment.getExternalStoragePublicDirectory(type), "Reelsmith")
            d.mkdirs()
            return d.absolutePath
        }
        return mapOf(
            "sdk" to Build.VERSION.SDK_INT,
            "device" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "encoders" to encoders,
            "dirs" to mapOf(
                "files" to context.filesDir.absolutePath,
                "external" to (external?.absolutePath ?: ""),
                "cache" to context.cacheDir.absolutePath,
                "movies" to publicDir(Environment.DIRECTORY_MOVIES),
                "pictures" to publicDir(Environment.DIRECTORY_PICTURES),
                "music" to publicDir(Environment.DIRECTORY_MUSIC),
            ),
        )
    }

    // ---------------------------------------------------------------- sources

    private fun uriOf(s: String): Uri = if (s.startsWith("/")) Uri.fromFile(File(s)) else Uri.parse(s)

    /** (has an audio track, container duration in µs) — used to plan merges. */
    private fun audioTrackInfo(s: String): Pair<Boolean, Long> {
        val ex = MediaExtractor()
        return try {
            if (s.startsWith("/")) ex.setDataSource(s) else ex.setDataSource(context, Uri.parse(s), null)
            var hasAudio = false
            var durUs = 0L
            for (i in 0 until ex.trackCount) {
                val f = ex.getTrackFormat(i)
                if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) hasAudio = true
                if (f.containsKey(MediaFormat.KEY_DURATION)) durUs = max(durUs, f.getLong(MediaFormat.KEY_DURATION))
            }
            Pair(hasAudio, durUs)
        } catch (e: Exception) {
            Pair(true, 0L) // let Media3 report the real problem
        } finally {
            ex.release()
        }
    }

    private fun retriever(s: String): MediaMetadataRetriever {
        val r = MediaMetadataRetriever()
        try {
            if (s.startsWith("/")) r.setDataSource(s) else r.setDataSource(context, Uri.parse(s))
        } catch (e: Throwable) {
            runCatching { r.release() } // corrupt / ungranted URI: don't leak the native retriever
            throw e
        }
        return r
    }

    private fun nameAndSize(s: String): Pair<String, Long> {
        if (s.startsWith("/")) { val f = File(s); return f.name to f.length() }
        var name = Uri.parse(s).lastPathSegment ?: "video"
        var size = -1L
        context.contentResolver.query(Uri.parse(s), arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                c.getString(0)?.let { name = it }
                if (!c.isNull(1)) size = c.getLong(1)
            }
        }
        return name to size
    }

    private fun probe(s: String): Map<String, Any?> {
        val (name, size) = nameAndSize(s)
        val ex = MediaExtractor()
        try {
            if (s.startsWith("/")) ex.setDataSource(s) else ex.setDataSource(context, Uri.parse(s), null)
        } catch (e: Exception) {
            ex.release(); throw IllegalStateException("Unsupported or corrupt file")
        }
        var video: MutableMap<String, Any?>? = null
        val audio = mutableListOf<Map<String, Any?>>()
        var durationUs = 0L
        try {
            for (i in 0 until ex.trackCount) {
                val f = ex.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (f.containsKey(MediaFormat.KEY_DURATION)) durationUs = max(durationUs, f.getLong(MediaFormat.KEY_DURATION))
                if (mime.startsWith("video/") && video == null) {
                    video = mutableMapOf(
                        "mime" to mime,
                        "width" to f.intOr(MediaFormat.KEY_WIDTH, 0),
                        "height" to f.intOr(MediaFormat.KEY_HEIGHT, 0),
                        "fps" to f.numberOr(MediaFormat.KEY_FRAME_RATE),
                        "bitrate" to f.intOr(MediaFormat.KEY_BIT_RATE, -1).takeIf { it > 0 },
                        "rotation" to f.intOr("rotation-degrees", 0),
                    )
                } else if (mime.startsWith("audio/")) {
                    audio += mapOf(
                        "mime" to mime,
                        "channels" to f.intOr(MediaFormat.KEY_CHANNEL_COUNT, 2),
                        "sampleRate" to f.intOr(MediaFormat.KEY_SAMPLE_RATE, 0),
                        "bitrate" to f.intOr(MediaFormat.KEY_BIT_RATE, -1).takeIf { it > 0 },
                    )
                }
            }
        } finally {
            ex.release() // also when getTrackFormat throws
        }
        if (video == null && audio.isEmpty()) throw IllegalStateException("No playable video or audio")
        val r = retriever(s)
        try {
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.let { if (it > 0) durationUs = it * 1000 }
            if (video != null) {
                r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull()?.let { video["rotation"] = it }
                if ((video["fps"] as? Number)?.toDouble()?.let { it <= 0 } != false) {
                    val frames = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toDoubleOrNull()
                    if (frames != null && durationUs > 0) video["fps"] = frames / (durationUs / 1e6)
                }
            }
        } finally { r.release() }
        return mapOf(
            "displayName" to name,
            "size" to size,
            "durationMs" to durationUs / 1000,
            "mime" to (if (video != null) "video" else "audio"),
            "video" to video,
            "audio" to audio,
        )
    }

    private fun MediaFormat.intOr(key: String, def: Int): Int = try { if (containsKey(key)) getInteger(key) else def } catch (_: Exception) { def }
    private fun MediaFormat.numberOr(key: String): Double = try {
        if (!containsKey(key)) 0.0 else try { getInteger(key).toDouble() } catch (_: Exception) { getFloat(key).toDouble() }
    } catch (_: Exception) { 0.0 }

    /** Evenly spaced frames with ONE retriever (opening one per frame is slow
     *  for content:// sources). */
    private fun filmstrip(s: String, durationMs: Long, count: Int, height: Int): List<String?> {
        val r = retriever(s)
        try {
            return (0 until count).map { i -> runCatching { thumbnailWith(r, s, (durationMs * (i + 0.5) / count).toLong(), height) }.getOrNull() }
        } finally { r.release() }
    }

    private fun thumbnail(s: String, atMs: Long, height: Int): String? {
        val r = retriever(s)
        try { return thumbnailWith(r, s, atMs, height) } finally { r.release() }
    }

    private fun thumbnailWith(r: MediaMetadataRetriever, s: String, atMs: Long, height: Int): String? {
        val dir = File(context.cacheDir, "thumbs").apply { mkdirs() }
        val key = (s.hashCode().toLong() and 0xffffffffL).toString(16)
        val out = File(dir, "${key}_${atMs}_$height.jpg")
        if (out.exists() && out.length() > 0) return out.absolutePath
        val w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: return null
        val h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: return null
        val rot = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
        val (dw, dh) = if (rot % 180 == 90) h to w else w to h
        val th = min(height, dh)
        val tw = max(2, (dw.toDouble() * th / dh).roundToInt())
        val bmp = if (Build.VERSION.SDK_INT >= 27) {
            r.getScaledFrameAtTime(atMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, tw, th) ?: return null
        } else {
            // API 24–26: full frame, upright it if it came in coded orientation, then scale.
            val full = r.getFrameAtTime(atMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: return null
            val upright = if (rot % 180 == 90 && (full.width > full.height) != (dw > dh)) {
                Bitmap.createBitmap(full, 0, 0, full.width, full.height, Matrix().apply { postRotate(rot.toFloat()) }, true).also { full.recycle() }
            } else full
            Bitmap.createScaledBitmap(upright, tw, th, true).also { if (it !== upright) upright.recycle() }
        }
        FileOutputStream(out).use { bmp.compress(Bitmap.CompressFormat.JPEG, 80, it) }
        bmp.recycle()
        return out.absolutePath
    }

    // ------------------------------------------------------------------- jobs

    private fun run(id: Int, task: Map<String, Any?>, result: MethodChannel.Result) {
        if (needsStoragePermission()) {
            askStorage()
            result.success(mapOf("ok" to false, "cancelled" to false, "error" to
                "Reelsmith needs permission to save videos and pictures on this Android version. Allow storage access, then try again."))
            return
        }
        val job = RunningJob()
        job.title = File((task["output"] ?: task["pattern"] ?: "").toString()).name
        jobs[id] = job
        askNotificationsOnce()
        ProcessingService.start(context)
        val done = AtomicBoolean(false)
        fun finish(ok: Boolean, error: String? = null) {
            if (!done.compareAndSet(false, true)) return
            jobs.remove(id)
            if (jobs.isEmpty()) ProcessingService.stop(context)
            main.post {
                result.success(mapOf("ok" to ok, "cancelled" to job.cancelled.get(), "error" to error))
            }
        }
        when (task["op"]) {
            "transform" -> work.execute {
                // Merges: clips without audio first get a silent AAC track
                // (SilentAudio) so Media3 never has to synthesize silence.
                val temps = mutableListOf<File>()
                val prepared = try {
                    withSilentTracks(id, job, task, temps)
                } catch (e: Throwable) {
                    android.util.Log.e("Reelsmith", "merge preparation failed", e)
                    temps.forEach { it.delete() }
                    cleanup(task)
                    if (job.cancelled.get()) finish(false) else finish(false, e.message ?: e.toString())
                    return@execute
                }
                main.post {
                    // Media3 builders throw on invalid compositions; never let that
                    // escape a posted runnable (it would crash the whole app).
                    try {
                        transform(id, job, prepared, { ok, err -> temps.forEach { it.delete() }; finish(ok, err) })
                    } catch (e: Throwable) {
                        android.util.Log.e("Reelsmith", "transform setup failed", e)
                        temps.forEach { it.delete() }
                        cleanup(task)
                        finish(false, e.message ?: e.toString())
                    }
                }
            }
            "gif", "snapshot", "frames" -> work.execute {
                try {
                    when (task["op"]) {
                        "gif" -> gif(id, job, task)
                        "snapshot" -> snapshot(task)
                        "frames" -> frames(id, job, task)
                    }
                    if (job.cancelled.get()) { cleanup(task); finish(false) } else { scan(task); finish(true) }
                } catch (e: Throwable) {
                    android.util.Log.e("Reelsmith", "task ${task["op"]} failed", e)
                    cleanup(task)
                    finish(false, e.message ?: e.toString())
                }
            }
            else -> finish(false, "Unknown task ${task["op"]}")
        }
    }

    /** For multi-clip transforms keeping audio and video: replaces inputs that
     *  have no audio track with temp copies that carry silent audio (io thread). */
    @Suppress("UNCHECKED_CAST")
    private fun withSilentTracks(id: Int, job: RunningJob, task: Map<String, Any?>, temps: MutableList<File>): Map<String, Any?> {
        val inputs = task["inputs"] as List<Map<String, Any?>>
        if (inputs.size < 2 || task["removeAudio"] == true || task["removeVideo"] == true) return task
        val info = inputs.map { audioTrackInfo(it["uri"] as String) }
        if (info.all { it.first } || info.none { it.first }) return task // nothing to pad (none: video-only output)
        val newInputs = inputs.mapIndexed { i, inp ->
            if (info[i].first) inp else {
                val tmp = File(context.cacheDir, "merge_${id}_$i.mp4")
                temps += tmp
                SilentAudio.addTo(context, inp["uri"] as String, tmp) { job.cancelled.get() }
                inp + ("uri" to tmp.absolutePath)
            }
        }
        return task + ("inputs" to newInputs)
    }

    /** Android 7–10 need WRITE_EXTERNAL_STORAGE to save into Movies/Pictures/
     *  Music/Reelsmith (Android 11+ lets apps create their own files there). */
    private fun needsStoragePermission(): Boolean =
        Build.VERSION.SDK_INT <= 29 &&
            context.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != android.content.pm.PackageManager.PERMISSION_GRANTED

    private fun askStorage() {
        if (!needsStoragePermission()) return
        activity?.requestPermissions(arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE), 7002)
    }

    private var askedNotifications = false

    /** Android 13+: ask for the progress-notification permission the first
     *  time a job starts (in context), not at app launch. Encoding works either way. */
    private fun askNotificationsOnce() {
        if (askedNotifications || Build.VERSION.SDK_INT < 33) return
        askedNotifications = true
        val a = activity ?: return
        if (a.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            a.requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 7001)
        }
    }

    private fun cancel(id: Int) {
        val job = jobs[id] ?: return
        job.cancelled.set(true)
        main.post { job.transformer?.cancel() }
    }

    private fun cleanup(task: Map<String, Any?>) {
        (task["output"] as? String)?.let { File(it).delete() }
        // Frame exports: the folder is unique per job (JobFactory.frames), so a
        // cancelled/failed export removes its numbered frames and the folder.
        (task["pattern"] as? String)?.let { p ->
            runCatching {
                val dir = File(p).parentFile ?: return@runCatching
                val prefix = File(p).name.substringBefore("%")
                dir.listFiles()?.filter { it.isFile && it.name.startsWith(prefix) }?.forEach { it.delete() }
                if (dir.listFiles()?.isEmpty() == true) dir.delete()
            }
        }
    }

    private fun scan(task: Map<String, Any?>) {
        val paths = mutableListOf<String>()
        (task["output"] as? String)?.let { paths += it }
        (task["pattern"] as? String)?.let { p -> File(p).parentFile?.listFiles()?.forEach { paths += it.absolutePath } }
        if (paths.isNotEmpty()) mediaScan(paths)
    }

    private val scanner = Executors.newSingleThreadExecutor()

    /** Media scans run one at a time: overlapping MediaScannerConnection.scanFile
     *  calls crash the app on Android 17 ("stableCount < 0" when the provider
     *  client is released on a system thread, which the app cannot catch).
     *  [cb] (optional) gets the last path's content URI on the scanner thread. */
    private fun mediaScan(paths: List<String>, cb: ((Uri?) -> Unit)? = null) {
        scanner.execute {
            var last: Uri? = null
            for (p in paths) {
                val latch = java.util.concurrent.CountDownLatch(1)
                try {
                    MediaScannerConnection.scanFile(context, arrayOf(p), null) { _, uri -> last = uri; latch.countDown() }
                    latch.await(15, java.util.concurrent.TimeUnit.SECONDS)
                } catch (e: Exception) {
                    android.util.Log.w("Reelsmith", "media scan failed for $p", e)
                }
            }
            cb?.invoke(last)
        }
    }

    private fun num(task: Map<String, Any?>, key: String): Double? = (task[key] as? Number)?.toDouble()

    // ---- transform (Media3 Transformer)

    private class ConstantSpeed(private val speed: Float) : SpeedProvider {
        override fun getSpeed(timeUs: Long): Float = speed
        override fun getNextSpeedChangeTimeUs(timeUs: Long): Long = C.TIME_UNSET
    }

    private fun videoEffects(task: Map<String, Any?>): List<Effect> {
        val fx = mutableListOf<Effect>()
        @Suppress("UNCHECKED_CAST")
        (task["crop"] as? Map<String, Number>)?.let {
            fx += Crop(it["left"]!!.toFloat(), it["right"]!!.toFloat(), it["bottom"]!!.toFloat(), it["top"]!!.toFloat())
        }
        val rot = (task["rotation"] as? Number)?.toInt() ?: 0
        val flipH = task["flipH"] == true
        val flipV = task["flipV"] == true
        if (rot != 0 || flipH || flipV) {
            fx += ScaleAndRotateTransformation.Builder()
                .setRotationDegrees(((360 - rot) % 360).toFloat()) // Media3 rotates counter-clockwise
                .setScale(if (flipH) -1f else 1f, if (flipV) -1f else 1f)
                .build()
        }
        (task["scaleHeight"] as? Number)?.let { fx += Presentation.createForHeight(it.toInt()) }
        (task["fps"] as? Number)?.let { fx += FrameDropEffect.createDefaultFrameDropEffect(it.toFloat()) }
        return fx
    }

    private fun audioProcessors(task: Map<String, Any?>): List<AudioProcessor> {
        val volume = num(task, "volume") ?: 1.0
        if (volume == 1.0) return emptyList()
        val mixer = ChannelMixingAudioProcessor()
        for (ch in 1..8) mixer.putChannelMixingMatrix(ChannelMixingMatrix.createForConstantGain(ch, ch).scaleBy(volume.toFloat()))
        return listOf(mixer)
    }

    @Suppress("UNCHECKED_CAST")
    private fun transform(id: Int, job: RunningJob, task: Map<String, Any?>, done: (Boolean, String?) -> Unit, attempt: Int = 0) {
        val output = task["output"] as String
        File(output).parentFile?.mkdirs()
        File(output).delete()
        val inputs = task["inputs"] as List<Map<String, Any?>>
        val speed = (num(task, "speed") ?: 1.0).toFloat()
        val effects = Effects(audioProcessors(task), videoEffects(task))
        val removeAudio = task["removeAudio"] == true
        val removeVideo = task["removeVideo"] == true
        fun item(inp: Map<String, Any?>, noAudio: Boolean, noVideo: Boolean): EditedMediaItem {
            val mi = MediaItem.Builder().setUri(uriOf(inp["uri"] as String))
            val start = (inp["startMs"] as? Number)?.toLong()
            val end = (inp["endMs"] as? Number)?.toLong()
            if (start != null || end != null) {
                val clip = MediaItem.ClippingConfiguration.Builder()
                start?.let { clip.setStartPositionMs(it) }
                end?.let { clip.setEndPositionMs(it) }
                mi.setClippingConfiguration(clip.build())
            }
            val b = EditedMediaItem.Builder(mi.build()).setRemoveAudio(noAudio).setRemoveVideo(noVideo)
            if (inputs.size == 1) b.setEffects(effects)
            if (speed != 1f) b.setSpeed(ConstantSpeed(speed))
            return b.build()
        }
        val sequences: List<EditedMediaItemSequence> = if (inputs.size == 1) {
            listOf(EditedMediaItemSequence.Builder(listOf(item(inputs[0], removeAudio, removeVideo))).build())
        } else {
            // Multi-clip: declare track types explicitly. Clips lacking audio were
            // already given a silent track (withSilentTracks); if no clip has audio
            // the output is video-only (never ask Media3 to synthesize silence:
            // it stalls with a muxing timeout on some devices).
            val noAudio = removeAudio || inputs.none { audioTrackInfo(it["uri"] as String).first }
            val types = mutableSetOf<Int>()
            if (!removeVideo) types += C.TRACK_TYPE_VIDEO
            if (!noAudio) types += C.TRACK_TYPE_AUDIO
            listOf(EditedMediaItemSequence.Builder(types).addItems(inputs.map { item(it, noAudio, removeVideo) }).build())
        }
        val composition = Composition.Builder(sequences).apply {
            if (inputs.size > 1) {
                val w = (task["width"] as? Number)?.toInt()
                val h = (task["height"] as? Number)?.toInt()
                val fx = mutableListOf<Effect>()
                if (w != null && h != null) fx += Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_SCALE_TO_FIT)
                setEffects(Effects(emptyList(), fx))
                // Fast merge (identical streams, checked by AndroidTaskBuilder):
                // copy samples instead of decoding/re-encoding.
                if (task["transmux"] == true && fx.isEmpty() && sequences.size == 1) {
                    setTransmuxVideo(true)
                    setTransmuxAudio(true)
                }
            }
        }.build()

        val builder = Transformer.Builder(context)
        (task["videoMime"] as? String)?.let { builder.setVideoMimeType(it) }
        (task["audioMime"] as? String)?.let { builder.setAudioMimeType(it) }
        (task["videoBitrate"] as? Number)?.let { br ->
            builder.setEncoderFactory(
                DefaultEncoderFactory.Builder(context)
                    .setRequestedVideoEncoderSettings(
                        VideoEncoderSettings.Builder().setBitrate(br.toInt()).apply {
                            // Target-size mode needs the size honoured: constant bitrate.
                            if (task["bitrateMode"] == "cbr") setBitrateMode(MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR)
                        }.build(),
                    )
                    .setEnableFallback(true)
                    .build(),
            )
        }
        if (task["transmux"] == true && inputs.size == 1 && inputs[0].containsKey("startMs")) {
            builder.experimentalSetTrimOptimizationEnabled(true)
        }
        builder.addListener(object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                val target = (task["targetBytes"] as? Number)?.toLong()
                val actual = File(output).length()
                val bitrate = (task["videoBitrate"] as? Number)?.toInt()
                if (attempt == 0 && target != null && bitrate != null && actual > target * 1.08 && !job.cancelled.get()) {
                    // Encoders overshoot (esp. software ones): one corrective pass with
                    // the bitrate scaled by how far off the first pass was.
                    val ratio = target * 0.95 / actual
                    val scaled = max(100_000, (bitrate * ratio).toInt())
                    // Encoders have a quality floor (max QP): below it, lowering the
                    // bitrate does nothing. Also shrink the frame by sqrt(ratio),
                    // since size then scales with pixel count.
                    val outH = (task["outHeight"] as? Number)?.toInt()
                    val extra = mutableMapOf<String, Any?>("videoBitrate" to scaled)
                    if (outH != null && outH > 0) extra["scaleHeight"] = max(144, (outH * kotlin.math.sqrt(ratio)).toInt() and 1.inv())
                    android.util.Log.i("Reelsmith", "target size: $actual > $target bytes, re-encoding at $scaled bps, height ${extra["scaleHeight"]}")
                    main.post {
                        // Rule 8: a builder/start failure on the corrective pass must
                        // become a job failure, not an uncaught exception.
                        try {
                            transform(id, job, task + extra, done, attempt = 1)
                        } catch (e: Throwable) {
                            android.util.Log.e("Reelsmith", "target-size pass failed", e)
                            runCatching { File(output).delete() }
                            done(false, e.message ?: e.toString())
                        }
                    }
                    return
                }
                mediaScan(listOf(output))
                done(true, null)
            }

            override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                File(output).delete()
                done(false, if (job.cancelled.get()) null else "${exportException.errorCodeName}: ${exportException.cause?.message ?: exportException.message}")
            }
        })
        val transformer = builder.build()
        job.transformer = transformer
        if (job.cancelled.get()) { done(false, null); return }
        transformer.start(composition, output)
        val holder = ProgressHolder()
        val poll = object : Runnable {
            override fun run() {
                if (!jobs.containsKey(id) || job.transformer !== transformer) return
                if (job.cancelled.get()) {
                    transformer.cancel()
                    File(output).delete()
                    done(false, null)
                    return
                }
                if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                    val p = holder.progress / 100.0
                    // Second (size-correcting) pass reports the last 10%.
                    emitProgress(id, if (attempt == 0) p else 0.9 + 0.09 * p)
                }
                main.postDelayed(this, 250)
            }
        }
        main.postDelayed(poll, 250)
    }

    // ---- bitmap ops (snapshot, frames, gif)

    /** Frame at [atUs] in display orientation, then crop/rotate/flip applied. */
    private fun frameAt(r: MediaMetadataRetriever, atUs: Long, task: Map<String, Any?>, targetW: Int? = null): Bitmap {
        var bmp = r.getFrameAtTime(atUs, MediaMetadataRetriever.OPTION_CLOSEST) ?: throw IllegalStateException("Could not decode a frame at ${atUs / 1000} ms")
        // Some retrievers return frames in coded orientation; normalize to display.
        val rot = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
        val rawW = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: bmp.width
        val rawH = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: bmp.height
        if (rot % 180 == 90 && rawW != rawH && bmp.width == rawW && bmp.height == rawH) bmp = transformed(bmp, rot, false, false)
        @Suppress("UNCHECKED_CAST")
        (task["cropRect"] as? Map<String, Number>)?.let { c ->
            val x = c["x"]!!.toInt().coerceIn(0, bmp.width - 2)
            val y = c["y"]!!.toInt().coerceIn(0, bmp.height - 2)
            val w = c["w"]!!.toInt().coerceAtMost(bmp.width - x)
            val h = c["h"]!!.toInt().coerceAtMost(bmp.height - y)
            val cropped = Bitmap.createBitmap(bmp, x, y, w, h)
            if (cropped !== bmp) bmp.recycle()
            bmp = cropped
        }
        val userRot = (task["rotation"] as? Number)?.toInt() ?: 0
        if (userRot != 0 || task["flipH"] == true || task["flipV"] == true) bmp = transformed(bmp, userRot, task["flipH"] == true, task["flipV"] == true)
        if (targetW != null && targetW > 0 && targetW < bmp.width) {
            val th = max(2, (bmp.height.toDouble() * targetW / bmp.width).roundToInt())
            val scaled = Bitmap.createScaledBitmap(bmp, targetW, th, true)
            if (scaled !== bmp) bmp.recycle()
            bmp = scaled
        }
        return bmp
    }

    private fun transformed(src: Bitmap, rotCw: Int, flipH: Boolean, flipV: Boolean): Bitmap {
        val m = Matrix()
        if (flipH || flipV) m.postScale(if (flipH) -1f else 1f, if (flipV) -1f else 1f, src.width / 2f, src.height / 2f)
        if (rotCw != 0) m.postRotate(rotCw.toFloat())
        val out = Bitmap.createBitmap(src, 0, 0, src.width, src.height, m, true)
        if (out !== src) src.recycle()
        return out
    }

    private fun compressFormat(format: String) = when (format) {
        "jpg" -> Bitmap.CompressFormat.JPEG
        "webp" -> if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSLESS else @Suppress("DEPRECATION") Bitmap.CompressFormat.WEBP
        else -> Bitmap.CompressFormat.PNG
    }

    private fun save(bmp: Bitmap, path: String, format: String) {
        File(path).parentFile?.mkdirs()
        FileOutputStream(path).use { bmp.compress(compressFormat(format), if (format == "jpg") 98 else 100, it) }
    }

    private fun snapshot(task: Map<String, Any?>) {
        val r = retriever(task["input"] as String)
        try {
            val bmp = frameAt(r, (num(task, "atMs") ?: 0.0).toLong() * 1000, task)
            save(bmp, task["output"] as String, task["format"] as String)
            bmp.recycle()
        } finally { r.release() }
    }

    private fun frames(id: Int, job: RunningJob, task: Map<String, Any?>) {
        val pattern = task["pattern"] as String
        val start = num(task, "startMs")!!.toLong()
        val end = num(task, "endMs")!!.toLong()
        val every = max(1L, num(task, "everyMs")!!.toLong())
        val count = max(1L, (end - start + every - 1) / every).toInt()
        val r = retriever(task["input"] as String)
        try {
            for (i in 0 until count) {
                if (job.cancelled.get()) return
                val bmp = frameAt(r, (start + i * every) * 1000, task)
                save(bmp, pattern.replace("%05d", String.format("%05d", i + 1)), task["format"] as String)
                bmp.recycle()
                emitProgress(id, (i + 1).toDouble() / count)
            }
        } finally { r.release() }
    }

    private fun gif(id: Int, job: RunningJob, task: Map<String, Any?>) {
        val output = task["output"] as String
        val start = num(task, "startMs")!!.toLong()
        val end = num(task, "endMs")!!.toLong()
        val fps = num(task, "fps")!!.coerceIn(1.0, 50.0)
        val speed = (num(task, "speed") ?: 1.0).coerceIn(0.25, 4.0)
        val width = (num(task, "width") ?: -1.0).toInt()
        val maxColors = (num(task, "maxColors") ?: 256.0).toInt()
        val dither = when (task["dither"]) {
            "none" -> GifEncoder.Dither.NONE
            "floydSteinberg" -> GifEncoder.Dither.FLOYD_STEINBERG
            "bayer" -> GifEncoder.Dither.BAYER
            else -> GifEncoder.Dither.SIERRA_LITE
        }
        val outSeconds = (end - start) / 1000.0 / speed
        val count = max(1, (outSeconds * fps).roundToInt())
        // Pass 1 decodes every frame once, samples the global palette on the fly
        // and spills the ARGB pixels to a cache file; pass 2 streams them back
        // one frame at a time. Memory stays at ~2 frames instead of all of them
        // (a 30 s 640 px clip used to need ~400 MB of heap).
        val spill = File(context.cacheDir, "gif_${id}_${System.nanoTime()}.raw")
        try {
            var w = 0
            var h = 0
            val sampleBudget = 120_000
            var samples = IntArray(0)
            var stride = 1
            var k = 0
            var counter = 0L
            var frameCount = 0
            var px = IntArray(0)
            var bytes = java.nio.ByteBuffer.allocate(0)
            val r = retriever(task["input"] as String)
            try {
                java.io.RandomAccessFile(spill, "rw").use { raf ->
                    val ch = raf.channel
                    for (i in 0 until count) {
                        if (job.cancelled.get()) return
                        val srcMs = start + (i / fps * speed * 1000).toLong()
                        val bmp = frameAt(r, min(srcMs, end - 1) * 1000, task, width)
                        if (i == 0) {
                            w = bmp.width; h = bmp.height
                            px = IntArray(w * h)
                            bytes = java.nio.ByteBuffer.allocate(w * h * 4)
                            val total = count.toLong() * w * h
                            stride = max(1L, total / sampleBudget).toInt()
                            samples = IntArray((total / stride).coerceAtMost((sampleBudget + count).toLong()).toInt())
                        }
                        val sized = if (bmp.width != w || bmp.height != h) Bitmap.createScaledBitmap(bmp, w, h, true) else bmp
                        sized.getPixels(px, 0, w, 0, 0, w, h)
                        if (sized !== bmp) sized.recycle()
                        bmp.recycle()
                        for (p in px) {
                            if (counter++ % stride == 0L && k < samples.size) samples[k++] = p and 0xFFFFFF
                        }
                        bytes.clear()
                        bytes.asIntBuffer().put(px)
                        bytes.limit(w * h * 4)
                        while (bytes.hasRemaining()) ch.write(bytes)
                        frameCount++
                        emitProgress(id, 0.6 * (i + 1) / count)
                    }
                }
            } finally { r.release() }
            // Global palette from pixels sampled across every frame.
            val palette = GifEncoder.buildPalette(samples.copyOf(k), maxColors)
            File(output).parentFile?.mkdirs()
            java.io.RandomAccessFile(spill, "r").use { raf ->
                val ch = raf.channel
                FileOutputStream(output).use { os ->
                    val enc = GifEncoder(os, w, h, palette, task["loop"] != false)
                    for (i in 0 until frameCount) {
                        if (job.cancelled.get()) return
                        bytes.clear()
                        while (bytes.hasRemaining()) { if (ch.read(bytes) < 0) throw IllegalStateException("GIF frame cache is truncated") }
                        bytes.flip()
                        bytes.asIntBuffer().get(px)
                        enc.addFrame(px, 1.0 / fps, dither)
                        emitProgress(id, 0.6 + 0.4 * (i + 1) / frameCount)
                    }
                    enc.finish()
                }
            }
        } catch (e: OutOfMemoryError) {
            // Rule 4: a readable message instead of "Failed to allocate…".
            throw IllegalStateException("Not enough memory for this GIF. Trim the clip or choose a smaller width or frame rate.")
        } finally {
            spill.delete()
        }
    }

    // ------------------------------------------------------- pickers & intents

    private fun pickVideos(result: MethodChannel.Result) {
        val a = activity ?: return result.error("engine", "No activity", null)
        pendingPick = result
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("video/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        a.startActivityForResult(i, PICK_VIDEOS)
    }

    private fun pickFolder(recursive: Boolean, result: MethodChannel.Result) {
        val a = activity ?: return result.error("engine", "No activity", null)
        pendingPick = result
        pendingPickRecursive = recursive
        a.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), PICK_FOLDER)
    }

    /** Forwarded from MainActivity.onActivityResult. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_VIDEOS && requestCode != PICK_FOLDER) return false
        val result = pendingPick ?: return true
        pendingPick = null
        if (resultCode != Activity.RESULT_OK || data == null) { result.success(emptyList<String>()); return true }
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION
        if (requestCode == PICK_VIDEOS) {
            val uris = mutableListOf<Uri>()
            data.clipData?.let { c -> for (i in 0 until c.itemCount) uris += c.getItemAt(i).uri }
            data.data?.let { if (uris.isEmpty()) uris += it }
            uris.forEach { runCatching { context.contentResolver.takePersistableUriPermission(it, flags) } }
            result.success(uris.map { it.toString() })
        } else {
            val tree = data.data ?: run { result.success(emptyList<String>()); return true }
            runCatching { context.contentResolver.takePersistableUriPermission(tree, flags) }
            val recursive = pendingPickRecursive
            io.execute {
                // Rule 8: a revoked grant or provider crash (SecurityException,
                // IllegalArgumentException…) must not kill the process, and the
                // Dart pickFolder future must always complete.
                try {
                    val found = mutableListOf<Pair<String, String>>()
                    listTree(tree, DocumentsContract.getTreeDocumentId(tree), recursive, found, 0)
                    val sorted = found.sortedBy { it.first.lowercase() }.map { it.second }
                    main.post { result.success(sorted) }
                } catch (e: Throwable) {
                    android.util.Log.e("Reelsmith", "folder listing failed", e)
                    // Empty list (like a cancelled pick): the caller has no error path.
                    main.post { result.success(emptyList<String>()) }
                }
            }
        }
        return true
    }

    private fun listTree(tree: Uri, docId: String, recursive: Boolean, out: MutableList<Pair<String, String>>, depth: Int) {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
        val cols = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE)
        context.contentResolver.query(children, cols, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0)
                val name = c.getString(1) ?: continue
                val mime = c.getString(2) ?: ""
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    if (recursive && depth < 8) listTree(tree, id, true, out, depth + 1)
                } else if (!name.startsWith(".") && (mime.startsWith("video/") || name.substringAfterLast('.', "").lowercase() in VIDEO_EXT)) {
                    out += name to DocumentsContract.buildDocumentUriUsingTree(tree, id).toString()
                }
            }
        }
    }

    /** Videos shared to the app ("Share" / "Open with"). */
    fun onIntent(intent: Intent?) {
        intent ?: return
        val uris = mutableListOf<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> intentStream(intent)?.let { uris += it }
            Intent.ACTION_SEND_MULTIPLE -> intentStreams(intent)?.let { uris += it }
            Intent.ACTION_VIEW -> intent.data?.let { uris += it }
        }
        if (uris.isEmpty()) return
        uris.forEach { runCatching { context.contentResolver.takePersistableUriPermission(it, Intent.FLAG_GRANT_READ_URI_PERMISSION) } }
        val list = uris.map { it.toString() }
        val view = intent.action == Intent.ACTION_VIEW
        sharedUris += list
        sharedView = view
        main.post { channel?.invokeMethod("shared", mapOf("uris" to list, "view" to view)) }
    }

    @Suppress("DEPRECATION")
    private fun intentStream(i: Intent): Uri? = if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java) else i.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun intentStreams(i: Intent): List<Uri>? = if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java) else i.getParcelableArrayListExtra(Intent.EXTRA_STREAM)

    private fun contentUriFor(path: String, cb: (Uri?) -> Unit) {
        val f = File(path)
        if (!f.exists()) return cb(null)
        mediaScan(listOf(path)) { uri ->
            main.post {
                cb(uri ?: runCatching { FileProvider.getUriForFile(context, "${context.packageName}.files", f) }.getOrNull())
            }
        }
    }

    private fun mimeOf(path: String): String =
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(path.substringAfterLast('.', "").lowercase()) ?: "*/*"

    private fun open(path: String) {
        val target = File(path).let { if (it.isDirectory) it.listFiles()?.minByOrNull { f -> f.name }?.absolutePath else path } ?: return
        contentUriFor(target) { uri ->
            uri ?: return@contentUriFor
            val i = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mimeOf(target))
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            runCatching { (activity ?: context).startActivity(i) }
        }
    }

    private fun share(path: String) {
        contentUriFor(path) { uri ->
            uri ?: return@contentUriFor
            val send = Intent(Intent.ACTION_SEND).setType(mimeOf(path)).putExtra(Intent.EXTRA_STREAM, uri)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            val chooser = Intent.createChooser(send, "Share").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            runCatching { (activity ?: context).startActivity(chooser) }
        }
    }
}
