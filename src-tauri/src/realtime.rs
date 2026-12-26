//! Streaming dictation: the microphone goes to Mistral's realtime model (EU) while the person speaks,
//! so the words are ready when they let go. Glosay Cloud hands out a short-lived key;
//! the real API key never reaches this computer. Anything unexpected marks the stream as failed and
//! Glosay uses the normal one-request dictation instead.

use base64::Engine as _;
use serde_json::{json, Value};
use std::io::ErrorKind;
use std::net::TcpStream;
use std::sync::mpsc;
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use tungstenite::client::IntoClientRequest;
use tungstenite::stream::MaybeTlsStream;
use tungstenite::{Message, WebSocket};

#[derive(Clone)]
pub struct Ticket {
    pub token: String,
    pub url: String,
    pub delay_ms: u64,
    /// Until when the key can start one more dictation (which may last two minutes); None = use it once.
    pub reuse_until: Option<Instant>,
}

impl Ticket {
    /// Parses GET /v1/realtime. Only Mistral's own address is accepted.
    pub fn parse(v: &Value) -> Option<Ticket> {
        let token = v["token"].as_str()?.to_string();
        let url = v["url"].as_str()?.to_string();
        if token.is_empty() || !url.starts_with("wss://api.mistral.ai/") {
            return None;
        }
        let reuse_until = v["expires_in"].as_u64().filter(|s| *s > 150).map(|s| Instant::now() + Duration::from_secs(s - 150));
        Some(Ticket { token, url, delay_ms: v["delay_ms"].as_u64().unwrap_or(480), reuse_until })
    }
}

pub fn session_update(language: &str, vocab: &[String], delay_ms: u64) -> String {
    let mut session = json!({
        "audio_format": { "encoding": "pcm_s16le", "sample_rate": 16000 },
        "target_streaming_delay_ms": delay_ms,
    });
    if crate::languages::is_known(language) {
        session["language"] = json!(language);
    }
    if !vocab.is_empty() {
        session["context_bias"] = json!(vocab.iter().take(100).collect::<Vec<_>>());
    }
    json!({ "type": "session.update", "session": session }).to_string()
}

pub fn append_message(samples: &[f32]) -> String {
    let mut bytes = Vec::with_capacity(samples.len() * 2);
    for s in samples {
        bytes.extend_from_slice(&((s.clamp(-1.0, 1.0) * 32767.0) as i16).to_le_bytes());
    }
    json!({ "type": "input_audio.append", "audio": base64::engine::general_purpose::STANDARD.encode(bytes) }).to_string()
}

#[derive(Debug, PartialEq)]
pub enum Event {
    Delta(String),
    Done(String),
    Error,
    Other,
}

pub fn parse(text: &str) -> Event {
    let Ok(v) = serde_json::from_str::<Value>(text) else { return Event::Other };
    match v["type"].as_str() {
        Some("transcription.text.delta") => Event::Delta(v["text"].as_str().unwrap_or("").to_string()),
        Some("transcription.done") => Event::Done(v["text"].as_str().unwrap_or("").to_string()),
        Some("error") => Event::Error,
        _ => Event::Other,
    }
}

enum Out {
    Audio(Vec<f32>),
    End,
}

#[derive(Default)]
struct Shared {
    text: String,
    done: Option<String>,
    failed: bool,
    /// The server said something (it greets every connection).
    answered: bool,
}

/// Without the server's greeting in this time, the connection counts as failed.
const GREETING: Duration = Duration::from_millis(2500);

/// One streaming dictation. Audio goes in with `append`; `end` returns the final words.
pub struct Stream {
    tx: Mutex<Option<mpsc::Sender<Out>>>,
    state: Arc<(Mutex<Shared>, Condvar)>,
    /// 16 kHz samples sent so far.
    pub sent: Mutex<usize>,
    opened: Instant,
}

impl Stream {
    pub fn open(ticket: Ticket, language: &str, vocab: &[String]) -> Arc<Stream> {
        let (tx, rx) = mpsc::channel::<Out>();
        let state = Arc::new((Mutex::new(Shared::default()), Condvar::new()));
        let stream = Arc::new(Stream { tx: Mutex::new(Some(tx)), state: state.clone(), sent: Mutex::new(0), opened: Instant::now() });
        let hello = session_update(language, vocab, ticket.delay_ms);
        thread::Builder::new()
            .name("glos-realtime".into())
            .spawn(move || {
                let ok = run(&ticket, &hello, rx, &state).is_ok();
                let (lock, cv) = &*state;
                let mut s = lock.lock().unwrap();
                if !ok || s.done.is_none() {
                    s.failed = true;
                }
                cv.notify_all();
            })
            .ok();
        stream
    }

    pub fn failed(&self) -> bool {
        self.state.0.lock().map(|s| s.failed || (!s.answered && self.opened.elapsed() > GREETING)).unwrap_or(true)
    }

    pub fn append(&self, samples: Vec<f32>) {
        if samples.is_empty() {
            return;
        }
        if let Some(tx) = self.tx.lock().unwrap().as_ref() {
            *self.sent.lock().unwrap() += samples.len();
            let _ = tx.send(Out::Audio(samples));
        }
    }

    /// Ends the audio and waits for the final text. None if the stream failed or took too long.
    /// A stream that wrote nothing by now is stalled, so it doesn't hold up the upload for long.
    pub fn end(&self) -> Option<String> {
        if let Some(tx) = self.tx.lock().unwrap().take() {
            let _ = tx.send(Out::End);
        }
        let (lock, cv) = &*self.state;
        let mut s = lock.lock().unwrap();
        let deadline = Instant::now() + Duration::from_millis(if s.text.is_empty() { 800 } else { 1500 });
        while s.done.is_none() && !s.failed {
            let left = deadline.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return None;
            }
            s = cv.wait_timeout(s, left).unwrap().0;
        }
        s.done.clone()
    }

    /// Throws the stream away (✕, or the dictation was too short).
    pub fn cancel(&self) {
        self.tx.lock().unwrap().take();
    }
}

fn run(ticket: &Ticket, hello: &str, rx: mpsc::Receiver<Out>, state: &Arc<(Mutex<Shared>, Condvar)>) -> Result<(), String> {
    let mut req = ticket.url.as_str().into_client_request().map_err(|e| e.to_string())?;
    // The short-lived key goes in the subprotocol header, as Mistral asks for apps.
    req.headers_mut().insert(
        "Sec-WebSocket-Protocol",
        format!("realtime, {}", ticket.token).parse().map_err(|_| "bad token".to_string())?,
    );
    let (mut ws, _) = tungstenite::connect(req).map_err(|e| e.to_string())?;
    set_read_timeout(&mut ws, Duration::from_millis(40));
    ws.send(Message::Text(hello.to_string().into())).map_err(|e| e.to_string())?;
    let started = Instant::now();
    let mut ended = false;
    loop {
        // Send whatever audio is waiting.
        loop {
            match rx.try_recv() {
                Ok(Out::Audio(s)) => {
                    // Large backlogs (audio recorded before the connection opened) go in 0.5 s messages.
                    for chunk in s.chunks(8000) {
                        ws.send(Message::Text(append_message(chunk).into())).map_err(|e| e.to_string())?;
                    }
                }
                Ok(Out::End) => {
                    ws.send(Message::Text(r#"{"type":"input_audio.end"}"#.into())).map_err(|e| e.to_string())?;
                    ended = true;
                }
                Err(mpsc::TryRecvError::Empty) => break,
                Err(mpsc::TryRecvError::Disconnected) => {
                    if !ended {
                        // Cancelled.
                        let _ = ws.close(None);
                        return Err("cancelled".into());
                    }
                    break;
                }
            }
        }
        match ws.read() {
            Ok(Message::Text(t)) => {
                state.0.lock().unwrap().answered = true;
                match parse(t.as_str()) {
                Event::Delta(d) => state.0.lock().unwrap().text.push_str(&d),
                Event::Done(f) => {
                    let (lock, cv) = &**state;
                    let mut s = lock.lock().unwrap();
                    s.done = Some(if f.trim().is_empty() { s.text.clone() } else { f });
                    cv.notify_all();
                    drop(s);
                    let _ = ws.close(None);
                    return Ok(());
                }
                Event::Error => return Err("stream error".into()),
                Event::Other => {}
                }
            }
            Ok(Message::Close(_)) => return Err("closed".into()),
            Ok(_) => {}
            Err(tungstenite::Error::Io(e)) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {}
            Err(e) => return Err(e.to_string()),
        }
        // A dictation never runs this long; give up rather than hang.
        if started.elapsed() > Duration::from_secs(180) {
            return Err("too long".into());
        }
    }
}

fn set_read_timeout(ws: &mut WebSocket<MaybeTlsStream<TcpStream>>, d: Duration) {
    match ws.get_mut() {
        MaybeTlsStream::Plain(s) => {
            let _ = s.set_read_timeout(Some(d));
        }
        MaybeTlsStream::Rustls(s) => {
            let _ = s.get_mut().set_read_timeout(Some(d));
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ticket_only_for_mistral() {
        assert!(Ticket::parse(&json!({"token":"rt_a","url":"wss://api.mistral.ai/v1/audio/transcriptions/realtime?model=m"})).is_some());
        assert!(Ticket::parse(&json!({"token":"rt_a","url":"wss://evil.example/x"})).is_none());
        assert!(Ticket::parse(&json!({"error":"streaming off"})).is_none());
    }

    #[test]
    fn key_is_reused_only_with_time_left() {
        let t = |s: Value| Ticket::parse(&json!({"token":"rt_a","url":"wss://api.mistral.ai/x","expires_in":s})).unwrap().reuse_until;
        assert!(t(json!(900)).unwrap() > Instant::now() + Duration::from_secs(700));
        assert!(t(json!(100)).is_none());
        assert!(t(json!(null)).is_none());
    }

    #[test]
    fn messages() {
        let v: Value = serde_json::from_str(&session_update("pl", &["Głos".into()], 240)).unwrap();
        assert_eq!(v["session"]["language"], "pl");
        assert_eq!(v["session"]["context_bias"][0], "Głos");
        let v: Value = serde_json::from_str(&session_update("auto", &[], 240)).unwrap();
        assert!(v["session"].get("language").is_none());
        let v: Value = serde_json::from_str(&append_message(&[1.0 / 32767.0, -1.0])).unwrap();
        assert_eq!(base64::engine::general_purpose::STANDARD.decode(v["audio"].as_str().unwrap()).unwrap(), vec![1, 0, 0x01, 0x80]);
        assert_eq!(parse(r#"{"type":"transcription.done","text":"Cześć."}"#), Event::Done("Cześć.".into()));
        assert_eq!(parse("nope"), Event::Other);
    }
}
