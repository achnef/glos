package app.glos

import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SegmenterTest {
    private fun pcm(value: Int, samples: Int) = ByteArray(samples * 2).also { b ->
        for (k in 0 until samples) { b[2 * k] = (value and 0xff).toByte(); b[2 * k + 1] = (value shr 8 and 0xff).toByte() }
    }

    @Test
    fun cutsInAPause() {
        val speech = pcm(4_000, 16_000 * 4)
        val cut = Segmenter.cut(speech + pcm(5, 8_000) + speech)
        assertNotNull(cut)
        assertTrue(cut!! / 2 >= 16_000 * 4 && cut / 2 <= 16_000 * 4 + 8_000)
    }

    @Test
    fun waitsWhenShortOrNoPause() {
        assertNull(Segmenter.cut(pcm(4_000, 16_000 * 2)))
        assertNull(Segmenter.cut(pcm(4_000, 16_000 * 5)))
        assertNull(Segmenter.cut(pcm(4_000, 16_000 * 11)))
        assertNotNull(Segmenter.cut(pcm(4_000, 16_000 * 16)))
    }

    @Test
    fun dipBetweenWordsIsNotAPause() {
        val speech = pcm(4_000, 16_000 * 4)
        assertNull(Segmenter.cut(speech + pcm(5, 3_200) + speech))
    }
}
