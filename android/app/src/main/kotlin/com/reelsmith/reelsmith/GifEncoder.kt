package com.reelsmith.reelsmith

import java.io.BufferedOutputStream
import java.io.OutputStream

/**
 * High-quality animated GIF writer (GIF89a).
 *
 * Quality approach (the FFmpeg palettegen/paletteuse idea, done natively):
 *  1. [buildPalette] — one global palette from pixels sampled across *all*
 *     frames with median cut, so colours stay stable between frames.
 *  2. Each frame is mapped to the palette with optional error-diffusion or
 *     ordered dithering ([Dither]).
 *  3. Frames are LZW-compressed and written with per-frame delays that
 *     accumulate fractional centiseconds (no timing drift).
 */
class GifEncoder(
    private val out: OutputStream,
    private val width: Int,
    private val height: Int,
    private val palette: IntArray, // 0xRRGGBB, size 2..256
    private val loop: Boolean,
) {
    enum class Dither { NONE, FLOYD_STEINBERG, SIERRA_LITE, BAYER }

    private val stream = BufferedOutputStream(out, 1 shl 16)
    private val tableBits: Int
    private val cache = IntArray(32768) { -1 } // RGB555 -> palette index
    private var delayAccumulator = 0.0
    private var started = false

    init {
        require(palette.size in 2..256) { "palette must have 2..256 colours" }
        var bits = 1
        while ((1 shl bits) < palette.size) bits++
        tableBits = bits
    }

    private fun header() {
        stream.write("GIF89a".toByteArray(Charsets.US_ASCII))
        writeShort(width)
        writeShort(height)
        // Global colour table present, colour resolution 8 bits, size 2^(tableBits)
        stream.write(0x80 or (7 shl 4) or (tableBits - 1))
        stream.write(0) // background index
        stream.write(0) // pixel aspect
        val size = 1 shl tableBits
        for (i in 0 until size) {
            val c = if (i < palette.size) palette[i] else 0
            stream.write((c shr 16) and 0xFF)
            stream.write((c shr 8) and 0xFF)
            stream.write(c and 0xFF)
        }
        if (loop) {
            // NETSCAPE2.0 application extension: loop forever.
            stream.write(byteArrayOf(0x21, 0xFF.toByte(), 0x0B))
            stream.write("NETSCAPE2.0".toByteArray(Charsets.US_ASCII))
            stream.write(byteArrayOf(0x03, 0x01, 0x00, 0x00, 0x00))
        }
        started = true
    }

    /** Adds one frame of ARGB pixels shown for [seconds]. */
    fun addFrame(argb: IntArray, seconds: Double, dither: Dither) {
        require(argb.size == width * height)
        if (!started) header()
        delayAccumulator += seconds * 100
        val delay = delayAccumulator.toInt().coerceAtLeast(2)
        delayAccumulator -= delay
        // Graphic control extension (no transparency, dispose = none).
        stream.write(byteArrayOf(0x21, 0xF9.toByte(), 0x04, 0x00))
        writeShort(delay)
        stream.write(byteArrayOf(0x00, 0x00))
        // Image descriptor: full frame, no local table.
        stream.write(0x2C)
        writeShort(0); writeShort(0); writeShort(width); writeShort(height)
        stream.write(0)
        val indices = mapPixels(argb, dither)
        lzw(indices, maxOf(2, tableBits))
    }

    fun finish() {
        if (!started) header()
        stream.write(0x3B)
        stream.flush()
    }

    private fun writeShort(v: Int) {
        stream.write(v and 0xFF)
        stream.write((v shr 8) and 0xFF)
    }

    // ---------------------------------------------------------------- mapping

    private fun nearest(r: Int, g: Int, b: Int): Int {
        val key = ((r shr 3) shl 10) or ((g shr 3) shl 5) or (b shr 3)
        val hit = cache[key]
        if (hit >= 0) return hit
        var best = 0
        var bestD = Int.MAX_VALUE
        for (i in palette.indices) {
            val c = palette[i]
            val dr = ((c shr 16) and 0xFF) - r
            val dg = ((c shr 8) and 0xFF) - g
            val db = (c and 0xFF) - b
            // Perceptual weights (green most sensitive).
            val d = 3 * dr * dr + 6 * dg * dg + 2 * db * db
            if (d < bestD) { bestD = d; best = i }
        }
        cache[key] = best
        return best
    }

    private fun mapPixels(argb: IntArray, dither: Dither): ByteArray {
        val n = width * height
        val outIdx = ByteArray(n)
        when (dither) {
            Dither.NONE -> for (i in 0 until n) {
                val p = argb[i]
                outIdx[i] = nearest((p shr 16) and 0xFF, (p shr 8) and 0xFF, p and 0xFF).toByte()
            }
            Dither.BAYER -> {
                val m = intArrayOf(0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5)
                for (y in 0 until height) for (x in 0 until width) {
                    val i = y * width + x
                    val p = argb[i]
                    val t = (m[(y and 3) * 4 + (x and 3)] - 7.5) * 2.0
                    val r = (((p shr 16) and 0xFF) + t).toInt().coerceIn(0, 255)
                    val g = (((p shr 8) and 0xFF) + t).toInt().coerceIn(0, 255)
                    val b = ((p and 0xFF) + t).toInt().coerceIn(0, 255)
                    outIdx[i] = nearest(r, g, b).toByte()
                }
            }
            else -> {
                // Error diffusion on float buffers, serpentine scan.
                val er = FloatArray(n); val eg = FloatArray(n); val eb = FloatArray(n)
                for (i in 0 until n) {
                    val p = argb[i]
                    er[i] = ((p shr 16) and 0xFF).toFloat(); eg[i] = ((p shr 8) and 0xFF).toFloat(); eb[i] = (p and 0xFF).toFloat()
                }
                val fs = dither == Dither.FLOYD_STEINBERG
                for (y in 0 until height) {
                    val ltr = y % 2 == 0
                    var x = if (ltr) 0 else width - 1
                    val dir = if (ltr) 1 else -1
                    while (x in 0 until width) {
                        val i = y * width + x
                        val r = er[i].toInt().coerceIn(0, 255)
                        val g = eg[i].toInt().coerceIn(0, 255)
                        val b = eb[i].toInt().coerceIn(0, 255)
                        val idx = nearest(r, g, b)
                        outIdx[i] = idx.toByte()
                        val c = palette[idx]
                        val dr = r - ((c shr 16) and 0xFF).toFloat()
                        val dg = g - ((c shr 8) and 0xFF).toFloat()
                        val db = b - (c and 0xFF).toFloat()
                        fun spread(dx: Int, dy: Int, w: Float) {
                            val nx = x + dx * dir; val ny = y + dy
                            if (nx in 0 until width && ny < height) {
                                val j = ny * width + nx
                                er[j] += dr * w; eg[j] += dg * w; eb[j] += db * w
                            }
                        }
                        if (fs) {
                            spread(1, 0, 7f / 16); spread(-1, 1, 3f / 16); spread(0, 1, 5f / 16); spread(1, 1, 1f / 16)
                        } else { // Sierra Lite (sierra2_4a)
                            spread(1, 0, 2f / 4); spread(-1, 1, 1f / 4); spread(0, 1, 1f / 4)
                        }
                        x += dir
                    }
                }
            }
        }
        return outIdx
    }

    // -------------------------------------------------------------------- LZW

    private fun lzw(indices: ByteArray, minCodeSize: Int) {
        stream.write(minCodeSize)
        val block = ByteArray(255)
        var blockLen = 0
        var bitBuf = 0
        var bitCount = 0
        fun emitByte(b: Int) {
            block[blockLen++] = b.toByte()
            if (blockLen == 255) { stream.write(255); stream.write(block, 0, 255); blockLen = 0 }
        }
        var codeSize = minCodeSize + 1
        fun emit(code: Int) {
            bitBuf = bitBuf or (code shl bitCount)
            bitCount += codeSize
            while (bitCount >= 8) { emitByte(bitBuf and 0xFF); bitBuf = bitBuf ushr 8; bitCount -= 8 }
        }
        val clear = 1 shl minCodeSize
        val eoi = clear + 1
        val table = HashMap<Int, Int>(8192) // (prefix << 8 | byte) -> code
        var next = eoi + 1
        emit(clear)
        if (indices.isEmpty()) { emit(eoi); }
        else {
            var prefix = indices[0].toInt() and 0xFF
            for (k in 1 until indices.size) {
                val c = indices[k].toInt() and 0xFF
                val key = (prefix shl 8) or c
                val found = table[key]
                if (found != null) { prefix = found; continue }
                emit(prefix)
                if (next < 4096) {
                    table[key] = next++
                    if (next > (1 shl codeSize) && codeSize < 12) codeSize++
                } else {
                    emit(clear)
                    table.clear(); next = eoi + 1; codeSize = minCodeSize + 1
                }
                prefix = c
            }
            emit(prefix)
            emit(eoi)
        }
        if (bitCount > 0) emitByte(bitBuf and 0xFF)
        if (blockLen > 0) { stream.write(blockLen); stream.write(block, 0, blockLen) }
        stream.write(0) // block terminator
    }

    companion object {
        /** Median-cut palette from sampled ARGB pixels (alpha ignored). */
        fun buildPalette(samples: IntArray, maxColors: Int): IntArray {
            val colors = maxColors.coerceIn(2, 256)
            if (samples.isEmpty()) return IntArray(colors)
            class Box(val px: IntArray) {
                fun range(shift: Int): Int { var lo = 255; var hi = 0; for (p in px) { val v = (p shr shift) and 0xFF; if (v < lo) lo = v; if (v > hi) hi = v }; return hi - lo }
                fun widestShift(): Int { val r = range(16); val g = range(8); val b = range(0); return if (g >= r && g >= b) 8 else if (r >= b) 16 else 0 }
                fun score() = px.size.toLong() * maxOf(range(16), range(8), range(0))
                fun mean(): Int { var r = 0L; var g = 0L; var b = 0L; for (p in px) { r += (p shr 16) and 0xFF; g += (p shr 8) and 0xFF; b += p and 0xFF }; val n = px.size.coerceAtLeast(1); return ((r / n).toInt() shl 16) or ((g / n).toInt() shl 8) or (b / n).toInt() }
            }
            val boxes = mutableListOf(Box(samples))
            while (boxes.size < colors) {
                val target = boxes.filter { it.px.size > 1 }.maxByOrNull { it.score() } ?: break
                if (target.score() == 0L) break
                val shift = target.widestShift()
                val sorted = target.px.sortedBy { (it shr shift) and 0xFF }.toIntArray()
                val mid = sorted.size / 2
                boxes.remove(target)
                boxes.add(Box(sorted.copyOfRange(0, mid)))
                boxes.add(Box(sorted.copyOfRange(mid, sorted.size)))
            }
            val pal = boxes.map { it.mean() }.distinct().toMutableList()
            while (pal.size < 2) pal.add(0xFFFFFF)
            return pal.toIntArray()
        }
    }
}
