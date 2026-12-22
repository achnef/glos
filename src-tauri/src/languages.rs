//! Automatic language: people say once which languages they speak, and Glosay learns which one they use
//! most. The speech model gets that main language as a hint, so names like "Bydgoszcz" stay Polish,
//! while the other spoken languages still come through when clearly spoken.
//! Same rules as the phone apps (GlosCore/Languages.swift, Languages.kt).

/// Languages people can choose (Polish and English first; the rest are newer and less tested).
pub const AVAILABLE: [&str; 12] = ["pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt", "nl", "ar"];
/// Every language the speech side understands.
pub const KNOWN: [&str; 12] = AVAILABLE;

pub fn is_known(code: &str) -> bool {
    KNOWN.contains(&code)
}

fn stopwords(lang: &str) -> &'static [&'static str] {
    match lang {
        "pl" => &["i", "w", "z", "na", "nie", "się", "to", "że", "jest", "do", "jak", "ale", "co", "tak", "już", "jestem", "mam", "czy", "jeszcze", "bardzo", "dzięki", "dziękuję", "być", "był", "była", "ten", "ta", "tego", "mnie", "ci", "go", "od", "po", "za", "o", "dla", "który", "może", "wszystko", "też", "teraz"],
        "en" => &["the", "and", "is", "are", "to", "of", "a", "in", "that", "it", "you", "i", "for", "on", "with", "this", "be", "have", "was", "will", "not", "but", "what", "can", "we", "do", "my", "your", "at", "so", "just", "thanks", "please", "hi", "hello", "how"],
        "fr" => &["le", "la", "les", "et", "est", "un", "une", "des", "je", "tu", "il", "nous", "vous", "pas", "que", "qui", "pour", "dans", "avec", "sur", "merci", "oui", "bonjour", "c'est"],
        "nl" => &["de", "het", "een", "en", "is", "ik", "je", "niet", "van", "dat", "op", "met", "voor", "zijn", "maar", "wat", "ook", "dank", "hoe", "ja", "nee", "we"],
        "es" => &["el", "la", "los", "las", "y", "es", "un", "una", "que", "de", "en", "no", "por", "para", "con", "pero", "gracias", "hola", "sí", "yo", "tú", "muy", "está"],
        "it" => &["il", "lo", "la", "gli", "le", "e", "è", "un", "una", "che", "di", "non", "per", "con", "ma", "grazie", "ciao", "sono", "sì", "io", "tu", "molto", "anche"],
        "uk" => &["і", "в", "у", "на", "не", "що", "це", "з", "та", "як", "але", "так", "я", "ти", "ми", "ви", "він", "вона", "вони", "мене", "до", "по", "за", "від", "для", "вже", "ще", "дуже", "дякую", "привіт", "бути", "є", "був", "було", "тут", "там", "коли", "чи"],
        "cs" => &["a", "je", "se", "na", "to", "že", "v", "ve", "s", "z", "ale", "jak", "co", "jsem", "jsi", "není", "by", "byl", "být", "mám", "ten", "také", "taky", "už", "ještě", "děkuji", "díky", "ahoj", "prosím", "tak", "jo", "ano", "protože", "který"],
        "sk" => &["a", "je", "sa", "na", "to", "že", "v", "vo", "s", "z", "ale", "ako", "čo", "som", "si", "nie", "by", "bol", "byť", "mám", "ten", "tá", "tiež", "už", "ešte", "ďakujem", "vďaka", "ahoj", "prosím", "tak", "áno", "pretože", "ktorý"],
        "de" => &["der", "die", "das", "und", "ist", "ich", "du", "nicht", "ein", "eine", "zu", "mit", "auf", "für", "aber", "was", "wir", "sie", "es", "ja", "nein", "danke", "bitte", "hallo", "auch", "noch", "sehr", "wie", "den", "dem", "im"],
        "pt" => &["o", "a", "os", "as", "e", "é", "um", "uma", "que", "de", "do", "da", "em", "não", "para", "com", "mas", "obrigado", "obrigada", "olá", "eu", "você", "muito", "está", "isso", "também", "sim"],
        _ => &[],
    }
}

fn letters(lang: &str) -> &'static str {
    match lang {
        "pl" => "ąćęłńśźż",
        "fr" => "œùîû",
        "es" => "ñ¿¡",
        "it" => "òì",
        "pt" => "ãõ",
        "de" => "ßöü",
        "cs" => "řůě",
        "sk" => "ľĺŕ",
        "uk" => "іїєґабвгдежзийклмнопрстуфхцчшщьюя",
        // Arabic script is Arabic's alone among these languages (any dialect).
        "ar" => "ابتثجحخدذرزسشصضطظعغفقكلمنهويةءأإآىؤئ",
        _ => "",
    }
}

/// Whether a transcript is in a language the person doesn't speak (automatic mode): letters in a writing
/// system none of their languages uses, or common words that clearly belong to another language. Same rule as
/// the server's language guard; used to drop a streamed transcript and send the recording instead.
pub fn is_wrong_language(text: &str, spoken: &[String]) -> bool {
    let langs: Vec<&String> = spoken.iter().filter(|l| is_known(l)).collect();
    if langs.is_empty() {
        return false;
    }
    let cyrillic_ok = langs.iter().any(|l| l.as_str() == "uk");
    let (mut letters, mut foreign) = (0usize, 0usize);
    for c in text.chars().filter(|c| c.is_alphabetic()) {
        letters += 1;
        let u = c as u32;
        let arabic = matches!(u, 0x0600..=0x06FF | 0x0750..=0x077F | 0x08A0..=0x08FF | 0xFB50..=0xFDFF | 0xFE70..=0xFEFF);
        let latin = matches!(u, 0x0000..=0x024F | 0x1E00..=0x1EFF);
        let cyrillic = matches!(u, 0x0400..=0x04FF);
        if !(arabic || latin || (cyrillic && cyrillic_ok)) {
            foreign += 1;
        }
    }
    if letters > 0 && foreign as f64 / letters as f64 > 0.2 {
        return true;
    }
    let lower = text.to_lowercase();
    let words: Vec<&str> = lower.split(|c: char| !c.is_alphabetic() && c != '\'').filter(|w| !w.is_empty()).collect();
    if words.len() < 4 {
        return false;
    }
    let score = |lang: &str| words.iter().filter(|w| stopwords(lang).contains(w)).count();
    let ours = langs.iter().map(|l| score(l)).max().unwrap_or(0);
    let other = AVAILABLE.iter().filter(|l| !langs.iter().any(|s| s.as_str() == **l)).map(|l| score(l)).max().unwrap_or(0);
    other >= 3 && other >= 2 * ours + 1
}

/// The language a finished dictation was in, among the person's languages. None when unclear.
pub fn detect(text: &str, spoken: &[String]) -> Option<String> {
    if spoken.len() <= 1 {
        return spoken.first().cloned();
    }
    let lower = text.to_lowercase();
    let words: Vec<&str> = lower
        .split(|c: char| !c.is_alphabetic() && c != '\'')
        .filter(|w| !w.is_empty())
        .collect();
    if words.is_empty() {
        return None;
    }
    let mut scores: Vec<(String, usize)> = spoken
        .iter()
        .map(|lang| {
            let stop = stopwords(lang);
            let set = letters(lang);
            let s = words.iter().filter(|w| stop.contains(w)).count()
                + lower.chars().filter(|c| set.contains(*c)).count() * 2;
            (lang.clone(), s)
        })
        .collect();
    scores.sort_by(|a, b| b.1.cmp(&a.1));
    let (best, score) = scores[0].clone();
    if score >= 2 && score > scores[1].1 {
        Some(best)
    } else {
        None
    }
}

/// The language sent to the speech model. A chosen language is forced; in "auto" only a single
/// spoken language is. With several, the model detects it itself: forcing the usual one made it
/// mishear, or translate, whenever the person switched to another language.
pub fn for_model(setting: &str, spoken: &[String]) -> String {
    if setting != "auto" && is_known(setting) {
        return setting.to_string();
    }
    let langs: Vec<&String> = spoken.iter().filter(|l| is_known(l)).collect();
    if langs.len() == 1 { langs[0].to_string() } else { String::new() }
}

#[allow(dead_code)] // kept in step with the phones, which use it for the live caption
/// The hint for the speech model: a forced language, or in "auto" the main language learned from
/// recent dictations (the first spoken language until there are at least 3).
pub fn hint(setting: &str, spoken: &[String], recent: &[String]) -> String {
    if setting != "auto" && is_known(setting) {
        return setting.to_string();
    }
    let langs: Vec<&String> = spoken.iter().filter(|l| is_known(l)).collect();
    let Some(first) = langs.first() else {
        return "pl".into();
    };
    if langs.len() == 1 {
        return first.to_string();
    }
    let count = |l: &str| recent.iter().filter(|r| r.as_str() == l).count();
    let total: usize = langs.iter().map(|l| count(l)).sum();
    if total < 3 {
        return first.to_string();
    }
    let mut best = first.to_string();
    let mut best_n = count(first);
    for l in langs.iter().skip(1) {
        // Ties go to the earlier language in the person's list.
        if count(l) > best_n {
            best = l.to_string();
            best_n = count(l);
        }
    }
    best
}

/// Adds a dictation's language to the history (the last 20 count).
pub fn record(lang: Option<String>, recent: &[String]) -> Vec<String> {
    let mut out = recent.to_vec();
    if let Some(l) = lang {
        out.push(l);
    }
    let skip = out.len().saturating_sub(20);
    out.split_off(skip)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn both() -> Vec<String> {
        vec!["pl".into(), "en".into()]
    }

    #[test]
    fn detects() {
        assert_eq!(detect("Cześć, jestem w Bydgoszczy i mam dużo pracy, dziękuję bardzo", &both()).as_deref(), Some("pl"));
        assert_eq!(detect("Hi, how are you? I will be there at five, thanks", &both()).as_deref(), Some("en"));
        assert_eq!(detect("OK", &both()), None);
    }

    #[test]
    fn learns_main_language() {
        let r = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(hint("auto", &both(), &[]), "pl");
        assert_eq!(hint("auto", &both(), &r(&["en", "en", "pl", "en"])), "en");
        assert_eq!(hint("auto", &both(), &r(&["en", "pl", "pl", "en"])), "pl");
        assert_eq!(hint("en", &both(), &r(&["pl", "pl", "pl"])), "en");
    }

    #[test]
    fn keeps_last_20() {
        let mut r = vec![];
        for _ in 0..25 {
            r = record(Some("pl".into()), &r);
        }
        assert_eq!(r.len(), 20);
    }

    #[test]
    fn wrong_language_for_the_spoken_set() {
        let mine: Vec<String> = ["ar", "fr", "pl", "en"].iter().map(|s| s.to_string()).collect();
        assert!(is_wrong_language("hola, no sé si está muy bien para el viernes, gracias", &mine));
        assert!(is_wrong_language("ich bin nicht sicher, aber das ist sehr gut, danke", &mine));
        assert!(!is_wrong_language("je suis en retard, merci pour la réunion", &mine));
        assert!(!is_wrong_language("Cześć, będę za dziesięć minut, dzięki", &mine));
        assert!(!is_wrong_language("شنوة أحوالك اليوم؟ نجي بعد عشرة دقايق", &mine));
    }

    #[test]
    fn detects_the_newer_languages() {
        let all: Vec<String> = AVAILABLE.iter().map(|s| s.to_string()).collect();
        let cases = [
            ("de", "Ich bin in zehn Minuten da, aber wir müssen noch die Präsentation fertig machen"),
            ("uk", "Привіт, я буду за десять хвилин, дякую що чекаєте"),
            ("cs", "Ahoj, budu tam za deset minut, ale ještě musím dokončit prezentaci, díky"),
            ("sk", "Ahoj, budem tam o desať minút, ale ešte musím dokončiť prezentáciu, ďakujem"),
            ("pt", "Olá, chego em dez minutos, mas ainda não terminei a apresentação, obrigado"),
            ("es", "Hola, llego en diez minutos pero todavía no está lista la presentación, gracias"),
            ("pl", "Cześć, będę za dziesięć minut, ale jeszcze muszę skończyć prezentację, dzięki"),
            ("ar", "شنوة أحوالك اليوم؟ نجي بعد عشرة دقايق"),
        ];
        for (lang, text) in cases {
            assert_eq!(detect(text, &all).as_deref(), Some(lang), "{text}");
        }
    }

    #[test]
    fn model_language_only_when_certain() {
        let both = vec!["pl".to_string(), "en".to_string()];
        assert_eq!(for_model("auto", &both), "");
        assert_eq!(for_model("auto", &["pl".to_string()]), "pl");
        assert_eq!(for_model("de", &both), "de");
    }
}
