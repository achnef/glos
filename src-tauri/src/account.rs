//! Glosay account (Firebase, through Glosay Cloud) for the desktop app: sign-in, token refresh and dictionary sync.
//! Tokens are kept in account.json next to the other app data. Calls block: run them off the UI thread.

use crate::store::{DictEntry, Settings, Store};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct AccountData {
    pub access: String,
    pub refresh: String,
    pub exp_ms: u64,
    pub email: String,
}

/// The pending email sign-in link (session id from Glosay Cloud).
static LINK: Mutex<Option<String>> = Mutex::new(None);

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn client() -> Result<reqwest::blocking::Client, String> {
    reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(15))
        .build()
        .map_err(|e| e.to_string())
}

pub fn load(store: &Store) -> Option<AccountData> {
    store
        .load::<AccountData>("account.json")
        .filter(|a| !a.refresh.is_empty())
}

fn save(store: &Store, a: &AccountData) {
    store.save("account.json", a);
}

pub fn sign_out(store: &Store) {
    let _ = std::fs::remove_file(store.dir().join("account.json"));
}

/// Signed in, or a beta access code is set.
pub fn ready(store: &Store, settings: &Settings) -> bool {
    load(store).is_some() || !settings.cloud_code.trim().is_empty()
}

fn site(settings: &Settings) -> String {
    let s = settings.cloud_url.trim().trim_end_matches('/');
    s.strip_suffix("/v1").unwrap_or(s).to_string()
}

/// Sign-in goes through Glosay Cloud (/v1/auth/…), which talks to Firebase.
fn api(settings: &Settings) -> String {
    settings.cloud_url.trim().trim_end_matches('/').to_string()
}

fn auth(settings: &Settings, action: &str, body: Value) -> Result<(u16, Value), String> {
    let r = client()?
        .post(format!("{}/auth/{action}", api(settings)))
        .json(&body)
        .send()
        .map_err(|_| "network".to_string())?;
    let code = r.status().as_u16();
    if code == 503 {
        return Err("accounts-off".into());
    }
    Ok((code, r.json().unwrap_or(Value::Null)))
}

fn store_session(store: &Store, v: &Value) -> Result<String, String> {
    let access = v["access_token"].as_str().ok_or("unexpected")?.to_string();
    let refresh = v["refresh_token"].as_str().ok_or("unexpected")?.to_string();
    let email = v["user"]["email"]
        .as_str()
        .map(str::to_string)
        .or_else(|| load(store).map(|a| a.email))
        .unwrap_or_default();
    let exp_ms = now_ms() + v["expires_in"].as_u64().unwrap_or(3600) * 1000;
    save(
        store,
        &AccountData {
            access,
            refresh,
            exp_ms,
            email: email.clone(),
        },
    );
    Ok(email)
}

pub fn sign_in(
    store: &Store,
    settings: &Settings,
    email: &str,
    password: &str,
) -> Result<String, String> {
    let (code, v) = auth(
        settings,
        "password",
        json!({ "email": email, "password": password }),
    )?;
    match code {
        200..=299 => store_session(store, &v),
        400 | 401 => Err("wrong-login".into()),
        _ => Err(format!("error {code}")),
    }
}

pub fn sign_up(
    store: &Store,
    settings: &Settings,
    email: &str,
    password: &str,
) -> Result<String, String> {
    let (code, v) = auth(
        settings,
        "signup",
        json!({ "email": email, "password": password }),
    )?;
    match code {
        200..=299 => store_session(store, &v),
        422 => Err("exists".into()),
        _ => Err(format!("error {code}")),
    }
}

/// Emails a sign-in link; [`verify_code`] then waits until it is tapped (on any device).
pub fn send_code(settings: &Settings, email: &str) -> Result<(), String> {
    // The sign-in page opens in the app's language.
    let lang = if crate::languages::is_known(&settings.ui_language) {
        settings.ui_language.as_str()
    } else {
        "pl"
    };
    let (code, v) = auth(settings, "link", json!({ "email": email, "lang": lang }))?;
    match v["sid"].as_str() {
        Some(sid) if (200..300).contains(&code) => {
            *LINK.lock().unwrap() = Some(sid.to_string());
            Ok(())
        }
        _ => Err(format!("error {code}")),
    }
}

/// Waits (up to 15 minutes) for the emailed link to be tapped, then stores the session.
pub fn verify_code(
    store: &Store,
    settings: &Settings,
    _email: &str,
    _token: &str,
) -> Result<String, String> {
    let sid = LINK.lock().unwrap().clone().ok_or("bad-code")?;
    let deadline = Instant::now() + Duration::from_secs(900);
    while Instant::now() < deadline {
        if LINK.lock().unwrap().as_deref() != Some(sid.as_str()) {
            return Err("bad-code".into()); // a newer link was requested
        }
        match auth(settings, "verify", json!({ "sid": sid })) {
            Ok((200..=299, v)) => {
                *LINK.lock().unwrap() = None;
                return store_session(store, &v);
            }
            Ok((404, _)) | Err(_) => std::thread::sleep(Duration::from_secs(2)),
            Ok(_) => {
                *LINK.lock().unwrap() = None;
                return Err("bad-code".into());
            }
        }
    }
    Err("timeout".into())
}

/// Google, Apple or email in the browser: the website sends the session back to a local port.
pub fn web_login(
    store: &Store,
    settings: &Settings,
    provider: Option<&str>,
) -> Result<String, String> {
    let listener = TcpListener::bind("127.0.0.1:0").map_err(|e| e.to_string())?;
    let port = listener.local_addr().map_err(|e| e.to_string())?.port();
    listener.set_nonblocking(true).map_err(|e| e.to_string())?;
    let ret = format!("http://127.0.0.1:{port}/auth");
    let mut page = format!("{}/login.html?return={}", site(settings), urlencode(&ret));
    if let Some(p) = provider {
        page.push_str(&format!("&provider={p}"));
    }
    open::that(&page).map_err(|e| e.to_string())?;

    let deadline = Instant::now() + Duration::from_secs(300);
    loop {
        if Instant::now() > deadline {
            return Err("timeout".into());
        }
        match listener.accept() {
            Ok((mut stream, _)) => {
                let _ = stream.set_nonblocking(false);
                let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
                let mut buf = [0u8; 8192];
                let n = stream.read(&mut buf).unwrap_or(0);
                let req = String::from_utf8_lossy(&buf[..n]).to_string();
                let line = req.lines().next().unwrap_or("");
                let query = line
                    .split_whitespace()
                    .nth(1)
                    .and_then(|p| p.split_once('?'))
                    .map(|(_, q)| q.to_string());
                let Some(query) = query else {
                    let _ = stream.write_all(
                        b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                    );
                    continue;
                };
                let get = |k: &str| {
                    query.split('&').find_map(|kv| {
                        kv.split_once('=')
                            .filter(|(a, _)| *a == k)
                            .map(|(_, v)| urldecode(v))
                    })
                };
                let (Some(access), Some(refresh)) = (get("access_token"), get("refresh_token"))
                else {
                    continue;
                };
                let expires: u64 = get("expires_in")
                    .and_then(|v| v.parse().ok())
                    .unwrap_or(3600);
                let body = "<!doctype html><meta charset=utf-8><title>Glosay</title><body style=\"font:18px system-ui;display:grid;place-items:center;height:90vh;color:#0b1020\"><div style=\"text-align:center\"><h1 style=\"color:#3355ff\">✓ Zalogowano / Signed in</h1><p>Możesz wrócić do aplikacji Głosay. / You can go back to the Glosay app.</p></div>";
                let _ = stream.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", body.len(), body).as_bytes());
                let email = client()
                    .ok()
                    .and_then(|c| {
                        c.get(format!("{}/me", api(settings)))
                            .bearer_auth(&access)
                            .send()
                            .ok()
                    })
                    .and_then(|r| r.json::<Value>().ok())
                    .and_then(|v| v["account"]["email"].as_str().map(str::to_string))
                    .unwrap_or_default();
                save(
                    store,
                    &AccountData {
                        access,
                        refresh,
                        exp_ms: now_ms() + expires * 1000,
                        email: email.clone(),
                    },
                );
                return Ok(email);
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                std::thread::sleep(Duration::from_millis(150))
            }
            Err(e) => return Err(e.to_string()),
        }
    }
}

/// One signed-in request to Glosay Cloud. Errors: "network", or what the server answered.
fn signed(store: &Store, settings: &Settings, method: reqwest::Method, path: &str, body: Option<Value>) -> Result<Value, String> {
    if load(store).is_none() {
        return Err("signed-out".into());
    }
    let mut r = client()?
        .request(method, format!("{}{path}", api(settings)))
        .bearer_auth(bearer(store, settings));
    if let Some(b) = body {
        r = r.json(&b);
    }
    let r = r.send().map_err(|_| "network".to_string())?;
    let ok = r.status().is_success();
    let v = r.json::<Value>().unwrap_or(Value::Null);
    if ok {
        Ok(v)
    } else {
        Err(v["error"].as_str().unwrap_or("server").to_string())
    }
}

/// First name, last name and birthday (YYYY-MM-DD). All optional.
pub fn profile(store: &Store, settings: &Settings) -> Result<Value, String> {
    let v = signed(store, settings, reqwest::Method::GET, "/account", None)?;
    if v["profile"].is_object() {
        Ok(v["profile"].clone())
    } else {
        Err("server".into())
    }
}

pub fn save_profile(store: &Store, settings: &Settings, profile: Value) -> Result<(), String> {
    signed(store, settings, reqwest::Method::PUT, "/account", Some(profile)).map(|_| ())
}

/// May this account open the admin page? The page checks the role again itself.
pub fn is_admin(store: &Store, settings: &Settings) -> bool {
    signed(store, settings, reqwest::Method::GET, "/me", None)
        .map(|v| v["admin"].as_bool().unwrap_or(false))
        .unwrap_or(false)
}

/// The token Glosay Cloud needs: a fresh account token when signed in, otherwise the beta access code.
pub fn bearer(store: &Store, settings: &Settings) -> String {
    let Some(a) = load(store) else {
        return settings.cloud_code.trim().to_string();
    };
    if now_ms() + 60_000 < a.exp_ms {
        return a.access;
    }
    match auth(settings, "refresh", json!({ "refresh_token": a.refresh })) {
        Ok((200..=299, v)) => store_session(store, &v)
            .ok()
            .and_then(|_| load(store))
            .map(|a| a.access)
            .unwrap_or(a.access),
        Ok((400..=499, _)) => {
            sign_out(store);
            settings.cloud_code.trim().to_string()
        }
        _ => a.access,
    }
}

/// Merges the cloud dictionary with the local one (union) and saves the result on both sides.
pub fn sync(store: &Store, settings: &Settings) -> Result<usize, String> {
    if load(store).is_none() {
        return Ok(0);
    }
    let token = bearer(store, settings);
    let url = api(settings);
    let c = client()?;
    let remote: Vec<Value> = c
        .get(format!("{url}/dictionary"))
        .bearer_auth(&token)
        .send()
        .map_err(|_| "network".to_string())?
        .json()
        .map_err(|e| e.to_string())?;
    let key = |k: &str, s: &str| format!("{k}|{}", s.to_lowercase());
    let remote_keys: std::collections::HashSet<String> = remote
        .iter()
        .map(|r| {
            key(
                r["kind"].as_str().unwrap_or(""),
                r["source"].as_str().unwrap_or(""),
            )
        })
        .collect();
    let local = store.dictionary();
    let push: Vec<Value> = local
        .iter()
        .filter(|d| !remote_keys.contains(&key(&d.kind, &d.from)))
        .map(|d| json!({ "kind": d.kind, "source": d.from, "target": if d.kind == "word" { "" } else { d.to.as_str() } }))
        .collect();
    if !push.is_empty() {
        c.post(format!("{url}/dictionary"))
            .bearer_auth(&token)
            .json(&push)
            .send()
            .map_err(|_| "network".to_string())?;
    }
    let mut merged = local.clone();
    for r in &remote {
        let (k, s) = (
            r["kind"].as_str().unwrap_or(""),
            r["source"].as_str().unwrap_or(""),
        );
        if !merged.iter().any(|d| key(&d.kind, &d.from) == key(k, s)) {
            merged.push(DictEntry {
                kind: k.into(),
                from: s.into(),
                to: r["target"].as_str().unwrap_or("").into(),
                uses: 0,
            });
        }
    }
    store.save_dictionary(&merged);
    let _ = sync_notes(store, settings);
    Ok(merged.len())
}

/// Merges Scratchpad notes with the cloud: the latest edit of each note wins on every device.
pub fn sync_notes(store: &Store, settings: &Settings) -> Result<(), String> {
    if load(store).is_none() {
        return Ok(());
    }
    let token = bearer(store, settings);
    let url = api(settings);
    let c = client()?;
    let resp = c
        .get(format!("{url}/notes"))
        .bearer_auth(&token)
        .send()
        .map_err(|_| "network".to_string())?;
    if !resp.status().is_success() {
        return Ok(());
    }
    let remote: Vec<crate::store::Note> = resp.json().map_err(|e| e.to_string())?;
    let (all, push) = crate::store::merge_notes(&store.all_notes(), &remote);
    if !push.is_empty() {
        c.post(format!("{url}/notes"))
            .bearer_auth(&token)
            .json(&push)
            .send()
            .map_err(|_| "network".to_string())?;
    }
    // Keep any edit made while this was running.
    let (latest, _) = crate::store::merge_notes(&store.all_notes(), &all);
    store.save_notes(&latest);
    Ok(())
}

/// Removes one entry from the cloud copy (when it is deleted on this computer).
pub fn delete_remote(store: &Store, settings: &Settings, kind: &str, source: &str) {
    if load(store).is_none() {
        return;
    }
    let token = bearer(store, settings);
    if let Ok(c) = client() {
        let _ = c
            .delete(format!(
                "{}/dictionary?kind={}&source={}",
                api(settings),
                urlencode(kind),
                urlencode(source)
            ))
            .bearer_auth(token)
            .send();
    }
}

fn urlencode(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                (b as char).to_string()
            }
            _ => format!("%{b:02X}"),
        })
        .collect()
}

fn urldecode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' if i + 2 < bytes.len() => {
                let hex = std::str::from_utf8(&bytes[i + 1..i + 3])
                    .ok()
                    .and_then(|h| u8::from_str_radix(h, 16).ok());
                match hex {
                    Some(v) => {
                        out.push(v);
                        i += 3;
                    }
                    None => {
                        out.push(b'%');
                        i += 1;
                    }
                }
            }
            b'+' => {
                out.push(b' ');
                i += 1;
            }
            c => {
                out.push(c);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn url_round_trip() {
        let s = "http://127.0.0.1:5555/auth";
        assert_eq!(urldecode(&urlencode(s)), s);
        assert_eq!(urldecode("a%2Bb%20c+d"), "a+b c d");
        assert_eq!(urldecode("100%"), "100%");
    }
}
