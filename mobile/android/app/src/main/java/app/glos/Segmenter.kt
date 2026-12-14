package app.glos

import kotlin.math.abs

/**
 * Live dictation: decides where to cut finished pieces of speech while the person is still talking,
 * so each piece can be transcribed in the background and only a short tail is left at the end.
 */
object Segmenter {
    /** Byte offset in [pending] (16-bit LE PCM not yet sent) at which to cut, or null to keep waiting. */
    fun cut(pending: ByteArray, rate: Int = Wav.RATE, quiet: Int = 900): Int? {
        val n = pending.size / 2
        val minLen = rate * 4
        val maxLen = rate * 15
        val win = rate * 2 / 5 // 400 ms: a real pause, not a dip between words
        if (n < minLen + win) return null
        fun sample(i: Int): Int = ((pending[2 * i + 1].toInt() shl 8) or (pending[2 * i].toInt() and 0xff)).toShort().toInt()
        var best = -1
        var bestPeak = Int.MAX_VALUE
        // A pause is a window much quieter than the speech around it, so background noise doesn't block cuts.
        var loudest = 0
        for (k in 0 until n) { val v = abs(sample(k)); if (v > loudest) loudest = v }
        var i = minLen
        while (i + win <= n) {
            var peak = 0
            for (j in i until i + win) { val v = abs(sample(j)); if (v > peak) peak = v }
            if (peak < bestPeak) { bestPeak = peak; best = i }
            i += win / 4
        }
        if (best < 0) return null
        return if (bestPeak < maxOf(quiet, loudest / 8) || n >= maxLen) (best + win / 2) * 2 else null
    }
}
