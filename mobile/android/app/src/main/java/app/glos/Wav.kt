package app.glos

import java.io.ByteArrayOutputStream

object Wav {
    const val RATE = 16_000

    /** Wraps raw 16-bit little-endian mono PCM in a WAV header. */
    fun fromPcm16(pcm: ByteArray, rate: Int = RATE): ByteArray {
        val out = ByteArrayOutputStream(44 + pcm.size)
        fun int32(v: Int) { out.write(v and 0xff); out.write(v shr 8 and 0xff); out.write(v shr 16 and 0xff); out.write(v shr 24 and 0xff) }
        fun int16(v: Int) { out.write(v and 0xff); out.write(v shr 8 and 0xff) }
        out.write("RIFF".toByteArray(Charsets.US_ASCII))
        int32(36 + pcm.size)
        out.write("WAVEfmt ".toByteArray(Charsets.US_ASCII))
        int32(16)        // fmt chunk size
        int16(1)         // PCM
        int16(1)         // mono
        int32(rate)
        int32(rate * 2)  // byte rate
        int16(2)         // block align
        int16(16)        // bits per sample
        out.write("data".toByteArray(Charsets.US_ASCII))
        int32(pcm.size)
        out.write(pcm)
        return out.toByteArray()
    }

    fun durationMs(pcmBytes: Int, rate: Int = RATE): Long = pcmBytes / 2 * 1000L / rate

    /** Cuts silence at the start and end of 16-bit LE PCM (keeping a short margin), so less audio is uploaded. */
    fun trimSilence(pcm: ByteArray, rate: Int = RATE, threshold: Int = 600, marginMs: Int = 250): ByteArray {
        val n = pcm.size / 2
        val win = rate / 50 // 20 ms
        if (n <= win * 4) return pcm
        fun sample(i: Int): Int = ((pcm[2 * i + 1].toInt() shl 8) or (pcm[2 * i].toInt() and 0xff)).toShort().toInt()
        fun loud(i: Int): Boolean { for (j in i until minOf(n, i + win)) if (kotlin.math.abs(sample(j)) > threshold) return true; return false }
        var first = 0
        while (first < n && !loud(first)) first += win
        if (first >= n) return pcm
        var last = ((n - 1) / win) * win
        while (last > first && !loud(last)) last -= win
        val margin = rate * marginMs / 1000
        val lo = maxOf(0, first - margin)
        val hi = minOf(n, last + win + margin)
        return pcm.copyOfRange(lo * 2, hi * 2)
    }
}
