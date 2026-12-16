package app.glos

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LanguagesTest {
    private val both = listOf("pl", "en")

    @Test
    fun detect() {
        assertEquals("pl", Languages.detect("Cześć, jestem w Bydgoszczy i mam dużo pracy, dziękuję bardzo", both))
        assertEquals("en", Languages.detect("Hi, how are you? I will be there at five, thanks", both))
        assertNull(Languages.detect("OK", both))
        assertEquals("pl", Languages.detect("anything", listOf("pl")))
    }

    @Test
    fun hintLearnsMainLanguage() {
        assertEquals("pl", Languages.hint("auto", both, emptyList()))
        assertEquals("en", Languages.hint("auto", both, listOf("en", "en", "pl", "en")))
        assertEquals("pl", Languages.hint("auto", both, listOf("en", "pl", "pl", "en")))
        assertEquals("en", Languages.hint("en", both, listOf("pl", "pl", "pl")))
        assertEquals("en", Languages.hint("auto", listOf("en"), listOf("pl", "pl", "pl")))
        // The speech model is only forced when there is no doubt.
        assertEquals("", Languages.forModel("auto", both))
        assertEquals("pl", Languages.forModel("auto", listOf("pl")))
        assertEquals("de", Languages.forModel("de", both))
    }

    @Test
    fun recordKeepsLast20() {
        var r = emptyList<String>()
        repeat(25) { r = Languages.record("pl", r) }
        assertEquals(20, r.size)
        assertEquals(listOf("en"), Languages.record(null, listOf("en")))
    }
}
