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
}
