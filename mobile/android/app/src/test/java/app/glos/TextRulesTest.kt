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
