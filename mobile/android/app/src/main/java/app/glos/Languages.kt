package app.glos

/**
 * Automatic language: people say once which languages they speak, and Glosay learns which one they use most.
 * The speech model gets that main language as a hint ("expect Polish"), which keeps names like
 * "Bydgoszcz" Polish, while the other spoken languages still come through when clearly spoken.
 * Same rules as the iPhone app (GlosCore/Languages.swift).
 */
object Languages {
    /** Languages people can choose (Polish and English first; the rest are newer and less tested). */
    val AVAILABLE = listOf("pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt", "nl", "ar")

    /** Every language the speech side understands, so a setting from a newer app version still works. */
    val KNOWN = AVAILABLE.toSet()

    /** The language's name in the app's language ("Ukrainian", "Ukraiński", "Ukrainisch"…). */
    fun name(code: String, ui: String): String =
        java.util.Locale(code).getDisplayLanguage(java.util.Locale(ui)).replaceFirstChar { it.uppercase() }.ifEmpty { code.uppercase() }

    private val STOPWORDS = mapOf(
        "pl" to setOf("i", "w", "z", "na", "nie", "się", "to", "że", "jest", "do", "jak", "ale", "co", "tak", "już", "jestem", "mam", "czy", "jeszcze", "bardzo", "dzięki", "dziękuję", "być", "był", "była", "ten", "ta", "tego", "mnie", "ci", "go", "od", "po", "za", "o", "dla", "który", "może", "wszystko", "też", "teraz"),
        "en" to setOf("the", "and", "is", "are", "to", "of", "a", "in", "that", "it", "you", "i", "for", "on", "with", "this", "be", "have", "was", "will", "not", "but", "what", "can", "we", "do", "my", "your", "at", "so", "just", "thanks", "please", "hi", "hello", "how"),
        "fr" to setOf("le", "la", "les", "et", "est", "un", "une", "des", "je", "tu", "il", "nous", "vous", "pas", "que", "qui", "pour", "dans", "avec", "sur", "merci", "oui", "bonjour", "c'est"),
        "nl" to setOf("de", "het", "een", "en", "is", "ik", "je", "niet", "van", "dat", "op", "met", "voor", "zijn", "maar", "wat", "ook", "dank", "hoe", "ja", "nee", "we"),
        "es" to setOf("el", "la", "los", "las", "y", "es", "un", "una", "que", "de", "en", "no", "por", "para", "con", "pero", "gracias", "hola", "sí", "yo", "tú", "muy", "está"),
        "it" to setOf("il", "lo", "la", "gli", "le", "e", "è", "un", "una", "che", "di", "non", "per", "con", "ma", "grazie", "ciao", "sono", "sì", "io", "tu", "molto", "anche"),
        "uk" to setOf("і", "в", "у", "на", "не", "що", "це", "з", "та", "як", "але", "так", "я", "ти", "ми", "ви", "він", "вона", "вони", "мене", "до", "по", "за", "від", "для", "вже", "ще", "дуже", "дякую", "привіт", "бути", "є", "був", "було", "тут", "там", "коли", "чи"),
        "cs" to setOf("a", "je", "se", "na", "to", "že", "v", "ve", "s", "z", "ale", "jak", "co", "jsem", "jsi", "není", "by", "byl", "být", "mám", "ten", "také", "taky", "už", "ještě", "děkuji", "díky", "ahoj", "prosím", "tak", "jo", "ano", "protože", "který"),
        "sk" to setOf("a", "je", "sa", "na", "to", "že", "v", "vo", "s", "z", "ale", "ako", "čo", "som", "si", "nie", "by", "bol", "byť", "mám", "ten", "tá", "tiež", "už", "ešte", "ďakujem", "vďaka", "ahoj", "prosím", "tak", "áno", "pretože", "ktorý"),
        "de" to setOf("der", "die", "das", "und", "ist", "ich", "du", "nicht", "ein", "eine", "zu", "mit", "auf", "für", "aber", "was", "wir", "sie", "es", "ja", "nein", "danke", "bitte", "hallo", "auch", "noch", "sehr", "wie", "den", "dem", "im"),
        "pt" to setOf("o", "a", "os", "as", "e", "é", "um", "uma", "que", "de", "do", "da", "em", "não", "para", "com", "mas", "obrigado", "obrigada", "olá", "eu", "você", "muito", "está", "isso", "também", "sim"),
    )

    private val LETTERS = mapOf(
        "pl" to "ąćęłńśźż".toSet(),
        "fr" to "œùîû".toSet(),
        "es" to "ñ¿¡".toSet(),
        "it" to "òì".toSet(),
        "pt" to "ãõ".toSet(),
        "de" to "ßöü".toSet(),
        "cs" to "řůě".toSet(),
        "sk" to "ľĺŕ".toSet(),
        "uk" to "іїєґабвгдежзийклмнопрстуфхцчшщьюя".toSet(),
        // Arabic script is Arabic's alone among these languages (any dialect).
        "ar" to "ابتثجحخدذرزسشصضطظعغفقكلمنهويةءأإآىؤئ".toSet(),
    )

    /**
     * Whether a transcript is in a language the person doesn't speak (automatic mode): letters in a writing
     * system none of their languages uses, or common words that clearly belong to another language. Same rule
     * as the server's language guard; used to drop a streamed transcript and send the recording instead.
     */
    fun isWrongLanguage(text: String, spoken: List<String>): Boolean {
        val langs = spoken.filter { it in KNOWN }
        if (langs.isEmpty()) return false
        var letters = 0
        var foreign = 0
        val cyrillicOk = "uk" in langs
        text.codePoints().forEach { cp ->
            if (!Character.isLetter(cp)) return@forEach
            letters++
            when (Character.UnicodeScript.of(cp)) {
                Character.UnicodeScript.LATIN, Character.UnicodeScript.ARABIC -> {}
                Character.UnicodeScript.CYRILLIC -> if (!cyrillicOk) foreign++
                else -> foreign++
            }
        }
        if (letters > 0 && foreign.toDouble() / letters > 0.2) return true
        val words = text.lowercase().split(Regex("[^\\p{L}']+")).filter { it.isNotEmpty() }
        if (words.size < 4) return false
        fun score(lang: String) = words.count { it in (STOPWORDS[lang] ?: emptySet()) }
        val ours = langs.maxOf { score(it) }
        val other = STOPWORDS.keys.filter { it !in langs }.maxOfOrNull { score(it) } ?: 0
        return other >= 3 && other >= 2 * ours + 1
    }

    /** The language a finished dictation was in, among the person's languages. Null when unclear. */
    fun detect(text: String, spoken: List<String>): String? {
        if (spoken.size <= 1) return spoken.firstOrNull()
        val lower = text.lowercase()
        val words = lower.split(Regex("[^\\p{L}']+")).filter { it.isNotEmpty() }
        if (words.isEmpty()) return null
        val scores = spoken.map { lang ->
            val stop = STOPWORDS[lang] ?: emptySet()
            val letters = LETTERS[lang] ?: emptySet()
            lang to (words.count { it in stop } + lower.count { it in letters } * 2)
        }.sortedByDescending { it.second }
        val (best, score) = scores[0]
        return if (score >= 2 && score > scores[1].second) best else null
    }

    /** The hint for the speech model: a forced language, or in "auto" the main language learned from recent dictations. */
    /**
     * The language sent to the speech model. A chosen language is forced; in "auto" only a single
     * spoken language is. With several, the model detects it itself: forcing the usual one made it
     * mishear, or translate, whenever the person switched to another language.
     */
    fun forModel(setting: String, spoken: List<String>): String {
        if (setting != "auto" && setting in KNOWN) return setting
        val langs = spoken.filter { it in KNOWN }
        return if (langs.size == 1) langs[0] else ""
    }

    fun hint(setting: String, spoken: List<String>, recent: List<String>): String {
        if (setting != "auto" && setting in KNOWN) return setting
        val langs = spoken.filter { it in KNOWN }
        val first = langs.firstOrNull() ?: return "pl"
        if (langs.size == 1) return first
        val counts = recent.filter { it in langs }.groupingBy { it }.eachCount()
        if (counts.values.sum() < 3) return first
        // Ties go to the earlier language in the person's list.
        return langs.maxWithOrNull(compareBy<String> { counts[it] ?: 0 }.thenByDescending { langs.indexOf(it) }) ?: first
    }

    /** Adds a dictation's language to the history (the last 20 count). */
    fun record(lang: String?, recent: List<String>): List<String> = if (lang == null) recent else (recent + lang).takeLast(20)
}
