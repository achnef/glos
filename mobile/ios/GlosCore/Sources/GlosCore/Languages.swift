import Foundation

/// Automatic language: people say once which languages they speak, and Glosay learns which one they use most.
/// The speech model then gets that main language as a hint ("expect Polish"), which keeps names like
/// "Bydgoszcz" Polish, while the other spoken languages still come through when clearly spoken.
public enum Languages {
    /// Languages people can choose (Polish and English first; the rest are newer and less tested).
    public static let available = ["pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt", "nl", "ar"]

    /// Every language the speech side understands, so a setting from a newer app version still works.
    public static let known: Set<String> = Set(available)

    /// The language's name in the app's language ("Ukrainian", "Ukraiński", "Ukrainisch"…).
    public static func name(_ code: String, ui: String = uiLanguage) -> String {
        let n = Locale(identifier: ui).localizedString(forLanguageCode: code) ?? code.uppercased()
        return n.prefix(1).uppercased() + n.dropFirst()
    }

    /// Short, very common words that tell languages apart in a dictated sentence.
    static let stopwords: [String: Set<String>] = [
        "pl": ["i", "w", "z", "na", "nie", "się", "to", "że", "jest", "do", "jak", "ale", "co", "tak", "już", "jestem", "mam", "czy", "jeszcze", "bardzo", "dzięki", "dziękuję", "być", "był", "była", "ten", "ta", "tego", "mnie", "ci", "go", "od", "po", "za", "o", "dla", "który", "może", "wszystko", "też", "teraz"],
        "en": ["the", "and", "is", "are", "to", "of", "a", "in", "that", "it", "you", "i", "for", "on", "with", "this", "be", "have", "was", "will", "not", "but", "what", "can", "we", "do", "my", "your", "at", "so", "just", "thanks", "please", "hi", "hello", "how"],
        "fr": ["le", "la", "les", "et", "est", "un", "une", "des", "je", "tu", "il", "nous", "vous", "pas", "que", "qui", "pour", "dans", "avec", "sur", "merci", "oui", "bonjour", "c'est"],
        "nl": ["de", "het", "een", "en", "is", "ik", "je", "niet", "van", "dat", "op", "met", "voor", "zijn", "maar", "wat", "ook", "dank", "hoe", "ja", "nee", "we"],
        "es": ["el", "la", "los", "las", "y", "es", "un", "una", "que", "de", "en", "no", "por", "para", "con", "pero", "gracias", "hola", "sí", "yo", "tú", "muy", "está"],
        "it": ["il", "lo", "la", "gli", "le", "e", "è", "un", "una", "che", "di", "non", "per", "con", "ma", "grazie", "ciao", "sono", "sì", "io", "tu", "molto", "anche"],
        "uk": ["і", "в", "у", "на", "не", "що", "це", "з", "та", "як", "але", "так", "я", "ти", "ми", "ви", "він", "вона", "вони", "мене", "до", "по", "за", "від", "для", "вже", "ще", "дуже", "дякую", "привіт", "бути", "є", "був", "було", "тут", "там", "коли", "чи"],
        "cs": ["a", "je", "se", "na", "to", "že", "v", "ve", "s", "z", "ale", "jak", "co", "jsem", "jsi", "není", "by", "byl", "být", "mám", "ten", "také", "taky", "už", "ještě", "děkuji", "díky", "ahoj", "prosím", "tak", "jo", "ano", "protože", "který"],
        "sk": ["a", "je", "sa", "na", "to", "že", "v", "vo", "s", "z", "ale", "ako", "čo", "som", "si", "nie", "by", "bol", "byť", "mám", "ten", "tá", "tiež", "už", "ešte", "ďakujem", "vďaka", "ahoj", "prosím", "tak", "áno", "pretože", "ktorý"],
        "de": ["der", "die", "das", "und", "ist", "ich", "du", "nicht", "ein", "eine", "zu", "mit", "auf", "für", "aber", "was", "wir", "sie", "es", "ja", "nein", "danke", "bitte", "hallo", "auch", "noch", "sehr", "wie", "den", "dem", "im"],
        "pt": ["o", "a", "os", "as", "e", "é", "um", "uma", "que", "de", "do", "da", "em", "não", "para", "com", "mas", "obrigado", "obrigada", "olá", "eu", "você", "muito", "está", "isso", "também", "sim"],
    ]

    /// Letters that only one of the languages uses.
    static let letters: [String: Set<Character>] = [
        "pl": ["ą", "ć", "ę", "ł", "ń", "ś", "ź", "ż"],
        "fr": ["œ", "ù", "î", "û"],
        "es": ["ñ", "¿", "¡"],
        "it": ["ò", "ì"],
        "pt": ["ã", "õ"],
        "de": ["ß", "ö", "ü"],
        "cs": ["ř", "ů", "ě"],
        "sk": ["ľ", "ĺ", "ŕ"],
        // Arabic script is Arabic's alone among these languages (any dialect).
        "ar": Set("ابتثجحخدذرزسشصضطظعغفقكلمنهويةءأإآىؤئ"),
        "uk": ["і", "ї", "є", "ґ", "а", "б", "в", "г", "д", "е", "ж", "з", "и", "й", "к", "л", "м", "н", "о", "п", "р", "с", "т", "у", "ф", "х", "ц", "ч", "ш", "щ", "ь", "ю", "я"],
    ]

    /// Whether a transcript is in a language the person doesn't speak (automatic mode): letters in a writing
    /// system none of their languages uses, or common words that clearly belong to another language
    /// ("Spanish" or "German" for someone who speaks Arabic, French, Polish and English). Same rule as the
    /// server's language guard; used to drop a streamed transcript and send the recording instead.
    public static func isWrongLanguage(_ text: String, spoken: [String]) -> Bool {
        let langs = spoken.filter { known.contains($0) }
        guard !langs.isEmpty else { return false }
        var letters = 0, foreign = 0
        let cyrillicOK = langs.contains("uk")
        for u in text.unicodeScalars where CharacterSet.letters.contains(u) {
            letters += 1
            switch u.value {
            case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: break // Arabic: always fine
            case 0x0400...0x04FF: if !cyrillicOK { foreign += 1 }
            case 0x0000...0x024F, 0x1E00...0x1EFF: break // Latin
            default: foreign += 1
            }
        }
        if letters > 0 && Double(foreign) / Double(letters) > 0.2 { return true }
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard words.count >= 4 else { return false }
        func score(_ lang: String) -> Int { let stop = stopwords[lang] ?? []; return words.reduce(0) { $0 + (stop.contains($1) ? 1 : 0) } }
        let ours = langs.map(score).max() ?? 0
        let other = stopwords.keys.filter { !langs.contains($0) }.map(score).max() ?? 0
        return other >= 3 && other >= 2 * ours + 1
    }

    /// The language a finished dictation was in, among the person's languages. Nil when unclear.
    public static func detect(_ text: String, among spoken: [String]) -> String? {
        guard spoken.count > 1 else { return spoken.first }
        let lower = text.lowercased()
        let words = lower.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard !words.isEmpty else { return nil }
        var best: (String, Int)? = nil
        var second = 0
        for lang in spoken {
            let stop = stopwords[lang] ?? []
            var score = words.reduce(0) { $0 + (stop.contains($1) ? 1 : 0) }
            if let set = letters[lang] { score += lower.reduce(0) { $0 + (set.contains($1) ? 2 : 0) } }
            if score > (best?.1 ?? -1) { second = best?.1 ?? 0; best = (lang, score) } else if score > second { second = score }
        }
        guard let b = best, b.1 >= 2, b.1 > second else { return nil }
        return b.0
    }

    /// The language sent to the speech model. A chosen language is forced; in "auto" only a single
    /// spoken language is. With several, the model hears none and detects it itself: forcing the usual
    /// one made it mishear, or translate, whenever the person switched to another language.
    public static func forModel(setting: String, spoken: [String]) -> String {
        if setting != "auto", known.contains(setting) { return setting }
        let langs = spoken.filter { known.contains($0) }
        return langs.count == 1 ? langs[0] : ""
    }

    /// The hint for the speech model. "pl"/"en"/… forces one language; "auto" uses the main language
    /// learned from recent dictations (the first spoken language until there is enough history).
    public static func hint(setting: String, spoken: [String], recent: [String]) -> String {
        if setting != "auto", known.contains(setting) { return setting }
        let langs = spoken.filter { known.contains($0) }
        guard let first = langs.first else { return "pl" }
        if langs.count == 1 { return first }
        let counts = Dictionary(recent.filter { langs.contains($0) }.map { ($0, 1) }, uniquingKeysWith: +)
        guard counts.values.reduce(0, +) >= 3 else { return first }
        // Ties go to the earlier language in the person's list.
        return langs.max { (counts[$0] ?? 0, -(langs.firstIndex(of: $0) ?? 0)) < (counts[$1] ?? 0, -(langs.firstIndex(of: $1) ?? 0)) } ?? first
    }

    /// Adds a dictation's language to the history (the last 20 count).
    public static func record(_ lang: String?, into recent: [String]) -> [String] {
        guard let lang else { return recent }
        return Array((recent + [lang]).suffix(20))
    }
}
