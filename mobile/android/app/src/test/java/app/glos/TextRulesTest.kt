package app.glos

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TextRulesTest {
    @Test fun removesPolishAndEnglishFillers() {
        assertEquals("Będę za dziesięć minut", TextRules.basic("yyy będę za dziesięć minut"))
        assertEquals("So I think it works", TextRules.basic("um so I think it works"))
        assertEquals("Zrobię to jutro.", TextRules.basic("eee, zrobię  to jutro ."))
        assertEquals("Ok, mamy to", TextRules.basic("ok, eee, mamy to"))
    }

    @Test fun keepsRealWords() {
        // "no", "my", "em" and words that only start like fillers must survive.
        assertEquals("No dobra, mamy emocje", TextRules.basic("no dobra, mamy emocje"))
        assertEquals("Umówmy się", TextRules.basic("umówmy się"))
    }

    @Test fun emptyStaysEmpty() {
        assertEquals("", TextRules.basic("  yyy  "))
        assertEquals("", TextRules.basic(""))
    }

    @Test fun picksStyleFromApp() {
        assertEquals(TextRules.Style.CHAT, TextRules.styleFor("com.facebook.orca"))
        assertEquals(TextRules.Style.CHAT, TextRules.styleFor("com.whatsapp"))
        assertEquals(TextRules.Style.CHAT, TextRules.styleFor("org.telegram.messenger"))
        assertEquals(TextRules.Style.EMAIL, TextRules.styleFor("com.google.android.gm"))
        assertEquals(TextRules.Style.NOTES, TextRules.styleFor("com.google.android.keep"))
        assertEquals(TextRules.Style.PROMPT, TextRules.styleFor("com.openai.chatgpt"))
        assertEquals(TextRules.Style.DEFAULT, TextRules.styleFor("com.android.chrome"))
        assertEquals(TextRules.Style.DEFAULT, TextRules.styleFor(null))
    }

    @Test fun promptCarriesStyleAndRules() {
        val p = TextRules.systemPrompt(TextRules.Style.EMAIL)
        assertTrue(p.contains("Never translate"))
        assertTrue(p.contains("Pan/Pani"))
        assertTrue(p.contains("\$1,200"))
    }

    @Test fun rewriteGuard() {
        val base = "Będę za piętnaście minut"
        assertEquals("Będę za 15 minut", TextRules.acceptRewrite(base, "\"Będę za 15 minut\""))
        assertEquals("Będę za 15 minut", TextRules.acceptRewrite(base, "<think>hmm</think> Będę za 15 minut"))
        assertEquals(base, TextRules.acceptRewrite(base, ""))
        assertEquals(base, TextRules.acceptRewrite(base, "Oto poprawiony tekst, który przygotowałem dla Ciebie zgodnie z zasadami: Będę za piętnaście minut"))
    }

    @Test fun spacingWhenInserting() {
        assertEquals("Hej", TextRules.withLeadingSpace(null, "Hej"))
        assertEquals("Hej", TextRules.withLeadingSpace("", "Hej"))
        assertEquals("Hej", TextRules.withLeadingSpace("ok ", "Hej"))
        assertEquals(" Hej", TextRules.withLeadingSpace("ok.", "Hej"))
        assertEquals(", jasne", TextRules.withLeadingSpace("ok", ", jasne"))
        assertEquals("Marta", TextRules.withLeadingSpace("@", "Marta"))
        assertEquals("Hej", TextRules.withLeadingSpace("„", "Hej"))
    }

    @Test fun wordCount() {
        assertEquals(3, TextRules.wordCount(" raz  dwa\ntrzy "))
        assertEquals(0, TextRules.wordCount("   "))
    }
}

class PersonalizationTest {
    @Test fun snippetMatchesWholeUtterance() {
        val s = listOf("mój adres" to "ul. Długa 5, 00-001 Warszawa")
        assertEquals("ul. Długa 5, 00-001 Warszawa", TextRules.matchSnippet("Mój adres.", s))
        assertEquals(null, TextRules.matchSnippet("wyślij mój adres", s))
    }

    @Test fun replacementsAreWholeWord() {
        val r = listOf("glos" to "Głos", "pr" to "PR")
        assertEquals("Głos ma PR, a prawo nie", TextRules.applyReplacements("glos ma pr, a prawo nie", r))
    }

    @Test fun promptIncludesToneAndWords() {
        val p = TextRules.systemPrompt(TextRules.Style.CHAT, TextRules.Tone.VERY_CASUAL, listOf("Kowalczyk", " "))
        assertTrue(p.contains("Very casual"))
        assertTrue(p.contains("Kowalczyk."))
    }
}

class StatsTest {
    @Test fun weekStreakAndSaved() {
        val day = 86_400_000L
        val now = StatsCalc.dayStart(System.currentTimeMillis()) + 12 * 3_600_000L
        val items = listOf(
            HistoryItem(now, "WhatsApp", "a", 40, 15_000),          // today
            HistoryItem(now - day, "Gmail", "b", 80, 30_000),        // yesterday
            HistoryItem(now - 3 * day, "Slack", "c", 20, 10_000),    // gap breaks the streak
            HistoryItem(now - 10 * day, "x", "d", 100, 60_000),      // outside the week
        )
        val s = StatsCalc.compute(items, now)
        assertEquals(140, s.weekWords)
        assertEquals(2, s.streak)
        assertEquals(40, s.days[6])
        assertEquals(80, s.days[5])
        assertEquals(240, s.totalWords)
        assertTrue(s.savedMinutes >= 4) // 240 words ≈ 6 min typing, 1.9 min speaking
        assertTrue(s.wpm > 100)
    }

    @Test fun otherLanguageRulesOnlyWhenSpoken() {
        assertTrue(!TextRules.systemPrompt(TextRules.Style.CHAT, languages = listOf("pl", "en")).contains("Other languages"))
        assertTrue(TextRules.systemPrompt(TextRules.Style.CHAT, languages = listOf("pl", "de")).contains("Other languages"))
    }
}
