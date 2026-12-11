package app.glos

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class WavTest {
    private fun u32(b: ByteArray, at: Int) =
        (b[at].toInt() and 0xff) or (b[at + 1].toInt() and 0xff shl 8) or
            (b[at + 2].toInt() and 0xff shl 16) or (b[at + 3].toInt() and 0xff shl 24)

    @Test fun headerIsValid() {
        val pcm = byteArrayOf(1, 2, 3, 4, 5, 6)
        val w = Wav.fromPcm16(pcm)
        assertEquals(44 + 6, w.size)
        assertEquals("RIFF", String(w, 0, 4, Charsets.US_ASCII))
        assertEquals("WAVE", String(w, 8, 4, Charsets.US_ASCII))
        assertEquals("data", String(w, 36, 4, Charsets.US_ASCII))
        assertEquals(36 + 6, u32(w, 4))
        assertEquals(16_000, u32(w, 24))
        assertEquals(32_000, u32(w, 28))
        assertEquals(6, u32(w, 40))
        assertArrayEquals(pcm, w.copyOfRange(44, 50))
    }

    @Test fun duration() {
        assertEquals(1000L, Wav.durationMs(32_000))
        assertEquals(500L, Wav.durationMs(16_000))
    }
}
