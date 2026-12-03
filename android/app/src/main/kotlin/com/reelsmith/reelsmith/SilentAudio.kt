package com.reelsmith.reelsmith

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import java.io.File
import java.nio.ByteBuffer

/**
 * Gives a video-only clip a silent AAC track so it can be merged with clips
 * that have audio. Video samples are copied untouched; the silence is encoded
 * with the platform AAC encoder. Plain MediaCodec/MediaMuxer on purpose:
 * Media3's generated silence/gaps stall (muxing timeout) on some devices.
 */
object SilentAudio {
    private const val SAMPLE_RATE = 44100
    private const val FRAME = 1024 // AAC-LC samples per frame

    private class Sample(val data: ByteArray, val timeUs: Long, val flags: Int)

    fun addTo(context: Context, src: String, dst: File, cancelled: () -> Boolean = { false }) {
        val ex = MediaExtractor()
        try {
            // Inside the try so the extractor is released when the source can't be opened.
            if (src.startsWith("/")) ex.setDataSource(src) else ex.setDataSource(context, Uri.parse(src), null)
            var videoTrack = -1
            var videoFormat: MediaFormat? = null
            for (i in 0 until ex.trackCount) {
                val f = ex.getTrackFormat(i)
                if (f.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) { videoTrack = i; videoFormat = f; break }
            }
            require(videoTrack >= 0 && videoFormat != null) { "No video track" }
            val durationUs = if (videoFormat.containsKey(MediaFormat.KEY_DURATION)) videoFormat.getLong(MediaFormat.KEY_DURATION) else 0L
            require(durationUs > 0) { "Unknown clip duration" }

            val audio = encodeSilence(durationUs)
            val audioFormat = audio.first

            val rotation = rotationOf(context, src)
            dst.delete()
            val muxer = MediaMuxer(dst.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            try {
                // Rotation goes through the orientation hint only (never twice).
                // (setInteger(…, 0) instead of removeKey, which is API 29+.)
                if (videoFormat.containsKey(MediaFormat.KEY_ROTATION)) videoFormat.setInteger(MediaFormat.KEY_ROTATION, 0)
                if (rotation != 0) muxer.setOrientationHint(rotation)
                val vOut = muxer.addTrack(videoFormat)
                val aOut = muxer.addTrack(audioFormat)
                muxer.start()
                ex.selectTrack(videoTrack)
                val maxIn = if (videoFormat.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) videoFormat.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 0
                val buf = ByteBuffer.allocate(maxOf(maxIn, 4 * 1024 * 1024))
                val info = MediaCodec.BufferInfo()
                while (true) {
                    if (cancelled()) throw InterruptedException("cancelled")
                    val n = ex.readSampleData(buf, 0)
                    if (n < 0) break
                    info.set(0, n, ex.sampleTime, if (ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    muxer.writeSampleData(vOut, buf, info)
                    ex.advance()
                }
                for (s in audio.second) {
                    info.set(0, s.data.size, s.timeUs, s.flags)
                    muxer.writeSampleData(aOut, ByteBuffer.wrap(s.data), info)
                }
                muxer.stop()
            } finally {
                muxer.release()
            }
        } catch (e: Throwable) {
            dst.delete()
            throw e
        } finally {
            ex.release()
        }
    }

    private fun rotationOf(context: Context, src: String): Int {
        val r = MediaMetadataRetriever()
        return try {
            if (src.startsWith("/")) r.setDataSource(src) else r.setDataSource(context, Uri.parse(src))
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
        } catch (e: Exception) {
            0
        } finally {
            r.release()
        }
    }

    /** Encodes [durationUs] of mono silence to AAC-LC; returns output format + samples. */
    private fun encodeSilence(durationUs: Long): Pair<MediaFormat, List<Sample>> {
        val fmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, SAMPLE_RATE, 1).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, 32_000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, FRAME * 2 * 4)
        }
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        val totalSamples = durationUs * SAMPLE_RATE / 1_000_000
        val out = mutableListOf<Sample>()
        var outFormat: MediaFormat? = null
        try {
            codec.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            var fed = 0L
            var inputDone = false
            val info = MediaCodec.BufferInfo()
            while (true) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val b = codec.getInputBuffer(i)!!
                        val n = minOf(FRAME.toLong(), totalSamples - fed).toInt()
                        val t = fed * 1_000_000 / SAMPLE_RATE
                        if (n <= 0) {
                            codec.queueInputBuffer(i, 0, 0, t, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            b.clear()
                            b.put(ByteArray(n * 2))
                            codec.queueInputBuffer(i, 0, n * 2, t, 0)
                            fed += n
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> outFormat = codec.outputFormat
                    o >= 0 -> {
                        val b = codec.getOutputBuffer(o)!!
                        if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 && info.size > 0) {
                            val bytes = ByteArray(info.size)
                            b.position(info.offset); b.get(bytes, 0, info.size)
                            out += Sample(bytes, info.presentationTimeUs, info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM.inv())
                        }
                        codec.releaseOutputBuffer(o, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    }
                }
            }
        } finally {
            try { codec.stop() } catch (_: Exception) {}
            codec.release()
        }
        return Pair(requireNotNull(outFormat) { "AAC encoder gave no format" }, out)
    }
}
