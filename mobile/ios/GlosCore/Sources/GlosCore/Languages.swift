import Foundation

/// Automatic language: people say once which languages they speak, and Głos learns which one they use most.
/// The speech model then gets that main language as a hint ("expect Polish"), which keeps names like
/// "Bydgoszcz" Polish, while the other spoken languages still come through when clearly spoken.
public enum Languages {
    /// Languages people can choose today. French, Dutch, Spanish and Italian are added here (with their
    /// stopwords below) once their cleanup is tested.
    public static let available = ["pl", "en"]

    /// Every language the speech side understands, so a setting from a newer app version still works.
    public static let known: Set<String> = ["pl", "en", "fr", "nl", "es", "it"]

    public static func name(_ code: String, polish: Bool) -> String {
        let pl = ["pl": "Polski", "en": "Angielski", "fr": "Francuski", "nl": "Niderlandzki", "es": "Hiszpański", "it": "Włoski"]
        let en = ["pl": "Polish", "en": "English", "fr": "French", "nl": "Dutch", "es": "Spanish", "it": "Italian"]
        return (polish ? pl : en)[code] ?? code.uppercased()
    }

    /// Short, very common words that tell languages apart in a dictated sentence.
    static let stopwords: [String: Set<String>] = [
        "pl": ["i", "w", "z", "na", "nie", "się", "to", "że", "jest", "do", "jak", "ale", "co", "tak", "już", "jestem", "mam", "czy", "jeszcze", "bardzo", "dzięki", "dziękuję", "być", "był", "była", "ten", "ta", "tego", "mnie", "ci", "go", "od", "po", "za", "o", "dla", "który", "może", "wszystko", "też", "teraz"],
        "en": ["the", "and", "is", "are", "to", "of", "a", "in", "that", "it", "you", "i", "for", "on", "with", "this", "be", "have", "was", "will", "not", "but", "what", "can", "we", "do", "my", "your", "at", "so", "just", "thanks", "please", "hi", "hello", "how"],
        "fr": ["le", "la", "les", "et", "est", "un", "une", "des", "je", "tu", "il", "nous", "vous", "pas", "que", "qui", "pour", "dans", "avec", "sur", "merci", "oui", "bonjour", "c'est"],
        "nl": ["de", "het", "een", "en", "is", "ik", "je", "niet", "van", "dat", "op", "met", "voor", "zijn", "maar", "wat", "ook", "dank", "hoe", "ja", "nee", "we"],
        "es": ["el", "la", "los", "las", "y", "es", "un", "una", "que", "de", "en", "no", "por", "para", "con", "pero", "gracias", "hola", "sí", "yo", "tú", "muy", "está"],
        "it": ["il", "lo", "la", "gli", "le", "e", "è", "un", "una", "che", "di", "non", "per", "con", "ma", "grazie", "ciao", "sono", "sì", "io", "tu", "molto", "anche"],
    ]

    /// Letters that only one of the languages uses.
    static let letters: [String: Set<Character>] = [
        "pl": ["ą", "ć", "ę", "ł", "ń", "ś", "ź", "ż"],
        "fr": ["ç", "œ", "ê", "è", "à", "ù", "â", "î", "ô", "û"],
        "es": ["ñ", "¿", "¡"],
        "it": ["ò", "ì"],
    ]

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
