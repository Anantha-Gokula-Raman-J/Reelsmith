package com.reelsmith.reelsmith

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File

/**
 * Preview + player instances (Dart: lib/platform/android/android_preview_player.dart).
 * Each player is an ExoPlayer rendering into a Flutter SurfaceProducer.
 * Channel `reelsmith/player`: create, open, play, pause, seek{ms, fast}, volume, rate, loop, dispose.
 * Events `reelsmith/player_events` every ~80 ms:
 *   {id, pos, dur, buf, playing, ended, rotation, w, h, error?}
 * `w`/`h` are the display size (container rotation applied); `rotation` is what
 * the Flutter side still has to apply to the texture (0 when the surface
 * producer handles it).
 */
@UnstableApi
class ReelsmithPlayerHost(private val context: Context, private val textures: TextureRegistry) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private class Entry(val player: ExoPlayer, val producer: TextureRegistry.SurfaceProducer) {
        var error: String? = null
    }

    private val players = HashMap<Int, Entry>()
    private var nextId = 1
    private var sink: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())
    private val ticker = object : Runnable {
        override fun run() {
            for ((id, e) in players) {
                // Rule 8: never let an event failure escape the posted runnable.
                try { emit(id, e) } catch (t: Throwable) { android.util.Log.w("Reelsmith", "player event failed", t) }
            }
            if (players.isNotEmpty()) main.postDelayed(this, 80)
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { sink = events }
    override fun onCancel(arguments: Any?) { sink = null }

    private fun emit(id: Int, e: Entry) {
        val p = e.player
        val rotation = if (e.producer.handlesCropAndRotation()) 0 else (p.videoFormat?.rotationDegrees ?: 0)
        // Display size = coded size with the container rotation applied, whether or
        // not the surface producer rotates the frames itself.
        val fmt = p.videoFormat
        val coded = p.videoSize
        val w0 = if (fmt != null && fmt.width > 0) fmt.width else coded.width
        val h0 = if (fmt != null && fmt.height > 0) fmt.height else coded.height
        val turned = ((fmt?.rotationDegrees ?: 0) % 180) == 90
        val event = hashMapOf<String, Any>(
            "id" to id,
            "pos" to p.currentPosition,
            "dur" to if (p.duration > 0) p.duration else 0L,
            "buf" to p.bufferedPosition,
            "playing" to p.isPlaying,
            "ended" to (p.playbackState == Player.STATE_ENDED),
            "rotation" to rotation,
            "w" to if (turned) h0 else w0,
            "h" to if (turned) w0 else h0,
        )
        e.error?.let { event["error"] = it }
        sink?.success(event)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            handle(call, result)
        } catch (t: Throwable) {
            // Never let a player call crash the app (rule 8).
            result.error("player", t.message ?: t.javaClass.simpleName, null)
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "create") {
            val producer = textures.createSurfaceProducer()
            val player = ExoPlayer.Builder(context).build()
            player.setSeekParameters(SeekParameters.EXACT)
            player.repeatMode = Player.REPEAT_MODE_OFF
            val entry = Entry(player, producer)
            producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() { player.setVideoSurface(producer.surface) }
                override fun onSurfaceCleanup() { player.setVideoSurface(null) }
            })
            player.setVideoSurface(producer.surface)
            player.addListener(object : Player.Listener {
                override fun onVideoSizeChanged(videoSize: androidx.media3.common.VideoSize) {
                    if (videoSize.width > 0 && videoSize.height > 0) producer.setSize(videoSize.width, videoSize.height)
                }
                override fun onPlayerError(error: PlaybackException) {
                    entry.error = "Can't play this file (${error.errorCodeName})"
                }
            })
            val id = nextId++
            players[id] = entry
            if (players.size == 1) {
                // A ticker from a player disposed < 80 ms ago may still be pending;
                // drop it so only one ticker runs (else every event is sent twice).
                main.removeCallbacks(ticker)
                main.post(ticker)
            }
            result.success(mapOf("id" to id, "textureId" to producer.id()))
            return
        }
        val id = (call.argument<Number>("id") ?: -1).toInt()
        val e = players[id] ?: return result.success(null)
        when (call.method) {
            "open" -> {
                val s = call.argument<String>("uri")!!
                val uri = if (s.startsWith("/")) Uri.fromFile(File(s)) else Uri.parse(s)
                e.error = null
                e.player.setMediaItem(MediaItem.fromUri(uri))
                e.player.prepare()
                e.player.playWhenReady = false
            }
            "play" -> {
                if (e.player.playbackState == Player.STATE_ENDED) e.player.seekTo(0)
                e.player.play()
            }
            "pause" -> e.player.pause()
            "seek" -> {
                // Scrubbing uses the nearest key frame (fast); the final position is exact.
                val fast = call.argument<Boolean>("fast") == true
                e.player.setSeekParameters(if (fast) SeekParameters.CLOSEST_SYNC else SeekParameters.EXACT)
                e.player.seekTo((call.argument<Number>("ms") ?: 0).toLong())
            }
            "volume" -> e.player.volume = (call.argument<Number>("value") ?: 1).toFloat()
            "rate" -> e.player.playbackParameters = PlaybackParameters((call.argument<Number>("value") ?: 1).toFloat())
            "loop" -> e.player.repeatMode = if (call.argument<Boolean>("value") == true) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            "dispose" -> {
                e.player.release()
                e.producer.release()
                players.remove(id)
            }
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    fun disposeAll() {
        players.values.forEach { it.player.release(); it.producer.release() }
        players.clear()
    }
}
