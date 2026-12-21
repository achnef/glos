package app.glos

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

class UITextTest {
    private val tsv = File("src/main/res/raw/ui_text.tsv").readText()
    private fun tr(en: String, lang: String) = UIText.translate(tsv, en, lang)

    @Test
    fun exactAndTemplates() {
        assertEquals("Abbrechen", tr("Cancel", "de"))
        assertEquals("12 von 2,000 Wörtern diese Woche", tr("12 of 2,000 words this week", "de"))
        assertEquals("Hotové kroky: 2 z 3", tr("2 of 3 steps done", "sk"))
        assertEquals("Hallo Anna,\nanbei die Rechnung für Dezember. Zahlbar innerhalb von 14 Tagen.\nViele Grüße",
            tr("Hello Anna,\nplease find the December invoice attached. Payment is due in 14 days.\nBest regards", "de"))
    }

    @Test
    fun fallsBackToEnglish() {
        assertEquals("Not in the table", tr("Not in the table", "de"))
        assertEquals("Cancel", tr("Cancel", "xx"))
    }

    @Test
    fun newerLanguagesAreDetected() {
        val all = Languages.AVAILABLE
        assertEquals("de", Languages.detect("Ich bin in zehn Minuten da, aber wir müssen noch die Präsentation fertig machen", all))
        assertEquals("uk", Languages.detect("Привіт, я буду за десять хвилин, дякую що чекаєте", all))
        assertEquals("cs", Languages.detect("Ahoj, budu tam za deset minut, ale ještě musím dokončit prezentaci, díky", all))
        assertEquals("pl", Languages.detect("Cześć, będę za dziesięć minut, ale jeszcze muszę skończyć prezentację, dzięki", all))
        assertEquals("ar", Languages.detect("شنوة أحوالك اليوم؟ نجي بعد عشرة دقايق", listOf("fr", "ar")))
        assertEquals("fr", Languages.detect("Bonjour, je suis en retard, merci", listOf("fr", "ar")))
        org.junit.Assert.assertTrue(TextRules.systemPrompt(TextRules.Style.CHAT, languages = listOf("ar", "fr")).contains("Modern Standard Arabic"))
    }

    @Test
    fun wrongLanguageForTheSpokenSet() {
        val mine = listOf("ar", "fr", "pl", "en")
        org.junit.Assert.assertTrue(Languages.isWrongLanguage("hola, no sé si está muy bien para el viernes, gracias", mine))
        org.junit.Assert.assertTrue(Languages.isWrongLanguage("ich bin nicht sicher, aber das ist sehr gut, danke", mine))
        org.junit.Assert.assertFalse(Languages.isWrongLanguage("je suis en retard, merci pour la réunion", mine))
        org.junit.Assert.assertFalse(Languages.isWrongLanguage("Cześć, będę za dziesięć minut, dzięki", mine))
        org.junit.Assert.assertFalse(Languages.isWrongLanguage("شنوة أحوالك اليوم؟ نجي بعد عشرة دقايق", mine))
        org.junit.Assert.assertTrue(Languages.isWrongLanguage("Привіт, як справи, я буду за десять хвилин", mine))
    }

    @Test
    fun speechHintsUseLettersOnly() {
        assertEquals("Achref", Dictation.hint("Achref05"))
        assertEquals("Kowalczyk", Dictation.hint("Kowalczyk"))
        assertEquals(null, Dictation.hint("S2S"))
    }

    @Test
    fun spokenHashtags() {
        assertEquals("Piękny dzień #wakacje #Gdańsk", TextRules.spokenSymbols("Piękny dzień hashtag wakacje hasztag Gdańsk"))
        assertEquals("Sunset #beach and 3 # 4", TextRules.spokenSymbols("Sunset # beach and 3 # 4"))
        assertEquals("#Vacation.", TextRules.spokenSymbols("Hashtag. Vacation."))
        for ((input, expected) in spokenSymbolCases) assertEquals(input, expected, TextRules.spokenSymbols(input))
    }
}
