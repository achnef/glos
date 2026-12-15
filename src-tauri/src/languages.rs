//! Automatic language: people say once which languages they speak, and Głos learns which one they use
//! most. The speech model gets that main language as a hint, so names like "Bydgoszcz" stay Polish,
//! while the other spoken languages still come through when clearly spoken.
//! Same rules as the phone apps (GlosCore/Languages.swift, Languages.kt).

/// Languages people can choose today; French, Dutch, Spanish and Italian follow once their cleanup is tested.
pub const AVAILABLE: [&str; 2] = ["pl", "en"];
/// Every language the speech side understands.
pub const KNOWN: [&str; 6] = ["pl", "en", "fr", "nl", "es", "it"];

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
        _ => &[],
    }
}

fn letters(lang: &str) -> &'static str {
    match lang {
        "pl" => "ąćęłńśźż",
        "fr" => "çœêèàùâîôû",
        "es" => "ñ¿¡",
        "it" => "òì",
        _ => "",
    }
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
}
