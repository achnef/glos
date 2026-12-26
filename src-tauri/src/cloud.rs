//! Glosay Cloud client: speech-to-text and rewrite through our EU server (which calls Mistral).
//! The Mistral key lives on the server; the app only holds the person's access code.

use crate::store::Settings;
use std::time::Duration;

/// 16-bit PCM mono WAV from 16 kHz float samples.
pub fn wav_bytes(samples: &[f32]) -> Vec<u8> {
    let rate: u32 = 16_000;
    let data_len = (samples.len() * 2) as u32;
    let mut out = Vec::with_capacity(44 + data_len as usize);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(36 + data_len).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes()); // fmt chunk size
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&1u16.to_le_bytes()); // mono
    out.extend_from_slice(&rate.to_le_bytes());
    out.extend_from_slice(&(rate * 2).to_le_bytes()); // byte rate
    out.extend_from_slice(&2u16.to_le_bytes()); // block align
    out.extend_from_slice(&16u16.to_le_bytes()); // bits per sample
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_len.to_le_bytes());
    for s in samples {
        let v = (s.clamp(-1.0, 1.0) * 32767.0) as i16;
        out.extend_from_slice(&v.to_le_bytes());
    }
    out
}

fn base(settings: &Settings) -> String {
    settings.cloud_url.trim().trim_end_matches('/').to_string()
}

/// One shared connection pool, so each dictation reuses the open, already-encrypted connection
/// instead of setting up a new one (saves a round trip or two per request).
fn client(secs: u64) -> Result<reqwest::blocking::Client, String> {
    static SHARED: std::sync::OnceLock<reqwest::blocking::Client> = std::sync::OnceLock::new();
    let _ = secs; // per-request timeouts are set on each request
    if let Some(c) = SHARED.get() {
        return Ok(c.clone());
    }
    let c = reqwest::blocking::Client::builder()
        .pool_idle_timeout(Duration::from_secs(90))
        .tcp_keepalive(Duration::from_secs(30))
        .build()
        .map_err(|e| e.to_string())?;
    Ok(SHARED.get_or_init(|| c).clone())
}

/// Opens the connection and wakes the server (and its sign-in check and Mistral connection) while the
/// person is still speaking. Errors are ignored.
pub fn warm(settings: &Settings) {
    if let Ok(c) = client(5) {
        let _ = c
            .get(format!("{}/dictate", base(settings)))
            .timeout(Duration::from_secs(5))
            .bearer_auth(settings.cloud_code.trim())
            .send();
    }
}

/// The last streaming key and who it is for, so a dictation connects at once instead of asking the server first.
static TICKET: std::sync::Mutex<Option<(String, crate::realtime::Ticket)>> = std::sync::Mutex::new(None);

/// A key for streaming straight to Mistral while the person speaks, or None when streaming is off.
/// It works for several dictations until it expires; `fresh` asks for a new one after a failed connection.
pub fn realtime_ticket(settings: &Settings, fresh: bool) -> Option<crate::realtime::Ticket> {
    if settings.cloud_code.trim().is_empty() {
        return None;
    }
    let who = format!("{}|{}", base(settings), settings.cloud_code.trim());
    if !fresh {
        if let Some((w, t)) = TICKET.lock().unwrap().as_ref() {
            if *w == who && t.reuse_until.is_some_and(|u| u > std::time::Instant::now()) {
                return Some(t.clone());
            }
        }
    }
    let resp = client(5)
        .ok()?
        .get(format!("{}/realtime", base(settings)))
        .timeout(Duration::from_secs(4))
        .bearer_auth(settings.cloud_code.trim())
        .send()
        .ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let ticket = crate::realtime::Ticket::parse(&resp.json::<serde_json::Value>().ok()?)?;
    *TICKET.lock().unwrap() = Some((who, ticket.clone()));
    Some(ticket)
}

/// Streaming dictation: the words are known already, so Glosay Cloud only rewrites them (when `system`
/// is given) and counts them. Returns (text, rewrite or None).
pub fn dictate_text(
    text: &str,
    language: &str,
    system: Option<&str>,
    settings: &Settings,
) -> Result<(String, Option<String>), String> {
    let mut form = reqwest::blocking::multipart::Form::new().text("text", text.to_string());
    if crate::languages::is_known(language) {
        form = form.text("language", language.to_string());
    } else {
        form = with_language_guard(form, settings);
    }
    if let Some(s) = system {
        form = form.text("system", s.to_string());
    }
    let resp = client(30)?
        .post(format!("{}/dictate", base(settings)))
        .timeout(Duration::from_secs(30))
        .bearer_auth(settings.cloud_code.trim())
        .multipart(form)
        .send()
        .map_err(|e| format!("cloud: {e}"))?;
    if !resp.status().is_success() {
        return Err(friendly(resp.status()));
    }
    let v: serde_json::Value = resp.json().map_err(|e| e.to_string())?;
    Ok((
        v["text"].as_str().unwrap_or(text).trim().to_string(),
        v["rewrite"].as_str().map(|s| s.to_string()),
    ))
}

/// One chat completion through Glosay Cloud (used by the Scratchpad's AI actions).
pub fn chat(system: &str, user: &str, settings: &Settings) -> Result<String, String> {
    if settings.cloud_code.trim().is_empty() {
        return Err("cloud: no access code".into());
    }
    let body = serde_json::json!({
        "temperature": 0.2,
        "stream": false,
        "messages": [{ "role": "system", "content": system }, { "role": "user", "content": user }],
    });
    let resp = client(30)?
        .post(format!("{}/chat/completions", base(settings)))
        .timeout(Duration::from_secs(30))
        .bearer_auth(settings.cloud_code.trim())
        .json(&body)
        .send()
        .map_err(|e| format!("cloud: {e}"))?;
    if !resp.status().is_success() {
        return Err(friendly(resp.status()));
    }
    let v: serde_json::Value = resp.json().map_err(|e| e.to_string())?;
    let out = v["choices"][0]["message"]["content"].as_str().unwrap_or("");
    let out = out.rsplit("</think>").next().unwrap_or(out).trim().to_string();
    Ok(out)
}

fn friendly(status: reqwest::StatusCode) -> String {
    match status.as_u16() {
        401 => "cloud: invalid access code".into(),
        403 => "cloud: account blocked — see your account page (Account → Manage online)".into(),
        413 => "cloud: recording too long".into(),
        429 => "cloud: word limit reached — see your plan in Account".into(),
        _ => format!("cloud: error {status}"),
    }
}

/// Dictation in one round trip: Glosay Cloud transcribes and (when `system` is given) rewrites.
/// Returns (transcript, rewrite or None, bytes sent), or Ok(None) when the server has no /dictate yet.
pub fn dictate(
    samples: &[f32],
    language: &str,
    system: Option<&str>,
    vocab: &[String],
    settings: &Settings,
) -> Result<Option<(String, Option<String>, u64)>, String> {
    if settings.cloud_code.trim().is_empty() {
        return Err("cloud: no access code".into());
    }
    let wav = wav_bytes(samples);
    let sent = wav.len() as u64;
    let part = reqwest::blocking::multipart::Part::bytes(wav)
        .file_name("audio.wav")
        .mime_str("audio/wav")
        .map_err(|e| e.to_string())?;
    let mut form = reqwest::blocking::multipart::Form::new().part("file", part);
    if crate::languages::is_known(language) {
        form = form.text("language", language.to_string());
    } else {
        form = with_language_guard(form, settings);
    }
    if let Some(s) = system {
        form = form.text("system", s.to_string());
    }
    if !vocab.is_empty() {
        form = form.text("vocab", vocab.join("\n"));
    }
    let resp = client(40)?
        .post(format!("{}/dictate", base(settings)))
        .timeout(Duration::from_secs(40))
        .bearer_auth(settings.cloud_code.trim())
        .multipart(form)
        .send()
        .map_err(|e| format!("cloud: {e}"))?;
    if resp.status().as_u16() == 404 || resp.status().as_u16() == 405 {
        return Ok(None);
    }
    if !resp.status().is_success() {
        return Err(friendly(resp.status()));
    }
    let v: serde_json::Value = resp.json().map_err(|e| e.to_string())?;
    let text = v["text"].as_str().unwrap_or("").trim().to_string();
    let rewrite = v["rewrite"].as_str().map(|s| s.to_string());
    Ok(Some((text, rewrite, sent)))
}

/// Returns the transcript and the number of bytes sent.
pub fn transcribe(
    samples: &[f32],
    language: &str,
    vocab: &[String],
    settings: &Settings,
) -> Result<(String, u64), String> {
    if settings.cloud_code.trim().is_empty() {
        return Err("cloud: no access code".into());
    }
    let wav = wav_bytes(samples);
    let sent = wav.len() as u64;
    let part = reqwest::blocking::multipart::Part::bytes(wav)
        .file_name("audio.wav")
        .mime_str("audio/wav")
        .map_err(|e| e.to_string())?;
    let mut form = reqwest::blocking::multipart::Form::new().part("file", part);
    if crate::languages::is_known(language) {
        form = form.text("language", language.to_string());
    } else {
        form = with_language_guard(form, settings);
    }
    if !vocab.is_empty() {
        form = form.text("vocab", vocab.join("\n"));
    }
    let resp = client(30)?
        .post(format!("{}/audio/transcriptions", base(settings)))
        .timeout(Duration::from_secs(30))
        .bearer_auth(settings.cloud_code.trim())
        .multipart(form)
        .send()
        .map_err(|e| format!("cloud: {e}"))?;
    if !resp.status().is_success() {
        return Err(friendly(resp.status()));
    }
    let v: serde_json::Value = resp.json().map_err(|e| e.to_string())?;
    Ok((v["text"].as_str().unwrap_or("").trim().to_string(), sent))
}

/// Checks the address and access code (Settings → Test).
pub fn check(settings: &Settings) -> Result<String, String> {
    let resp = client(10)?
        .get(format!("{}/me", base(settings)))
        .timeout(Duration::from_secs(10))
        .bearer_auth(settings.cloud_code.trim())
        .send()
        .map_err(|e| format!("cloud: {e}"))?;
    if !resp.status().is_success() {
        return Err(friendly(resp.status()));
    }
    let v: serde_json::Value = resp.json().map_err(|e| e.to_string())?;
    Ok(format!(
        "{} · {}",
        v["provider"].as_str().unwrap_or("?"),
        v["region"].as_str().unwrap_or("?")
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wav_header_is_valid() {
        let w = wav_bytes(&[0.0, 0.5, -0.5, 1.0]);
        assert_eq!(&w[0..4], b"RIFF");
        assert_eq!(&w[8..12], b"WAVE");
        assert_eq!(w.len(), 44 + 8);
        assert_eq!(u32::from_le_bytes([w[40], w[41], w[42], w[43]]), 8);
    }
}

/// Automatic language (no language sent): the person's languages and main language, so Glosay Cloud can
/// catch a wrong guess (Polish written as Hindi or Portuguese) and transcribe once more in the main language.
fn with_language_guard(
    form: reqwest::blocking::multipart::Form,
    settings: &Settings,
) -> reqwest::blocking::multipart::Form {
    if settings.spoken_languages.is_empty() {
        return form;
    }
    let hint = crate::languages::hint(
        &settings.language,
        &settings.spoken_languages,
        &settings.recent_languages,
    );
    form.text("languages", settings.spoken_languages.join(","))
        .text("hint", hint)
}
