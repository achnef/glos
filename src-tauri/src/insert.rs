//! Putting text at the cursor in any app: clipboard + a simulated paste,
//! then the person's previous clipboard is put back.
//! Key events go through the main thread (required on macOS).

use enigo::{Direction, Enigo, Key, Keyboard, Settings as EnigoSettings};
use std::sync::mpsc;
use std::thread::sleep;
use std::time::Duration;
use tauri::AppHandle;

#[cfg(target_os = "macos")]
const KEY_V: u32 = 9; // kVK_ANSI_V
#[cfg(target_os = "macos")]
const KEY_C: u32 = 8; // kVK_ANSI_C

fn shortcut(app: &AppHandle, letter: char) -> Result<(), String> {
    let (tx, rx) = mpsc::channel::<Result<(), String>>();
    app.run_on_main_thread(move || {
        let run = || -> Result<(), String> {
            let mut e = Enigo::new(&EnigoSettings::default()).map_err(|e| e.to_string())?;
            // Let go of modifiers the dictation shortcut may still hold.
            for k in [Key::Shift, Key::Alt] {
                let _ = e.key(k, Direction::Release);
            }
            #[cfg(target_os = "macos")]
            {
                let code = if letter == 'v' { KEY_V } else { KEY_C };
                e.key(Key::Meta, Direction::Press)
                    .map_err(|e| e.to_string())?;
                e.key(Key::Other(code), Direction::Click)
                    .map_err(|e| e.to_string())?;
                e.key(Key::Meta, Direction::Release)
                    .map_err(|e| e.to_string())?;
            }
            #[cfg(not(target_os = "macos"))]
            {
                e.key(Key::Control, Direction::Press)
                    .map_err(|e| e.to_string())?;
                e.key(Key::Unicode(letter), Direction::Click)
                    .map_err(|e| e.to_string())?;
                e.key(Key::Control, Direction::Release)
                    .map_err(|e| e.to_string())?;
            }
            Ok(())
        };
        let _ = tx.send(run());
    })
    .map_err(|e| e.to_string())?;
    rx.recv_timeout(Duration::from_secs(3))
        .map_err(|_| "key event timed out".to_string())?
}

/// Inserts `text` at the cursor of the frontmost app.
pub fn paste_text(app: &AppHandle, text: &str) -> Result<(), String> {
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    let previous = cb.get_text().ok();
    cb.set_text(text.to_string()).map_err(|e| e.to_string())?;
    sleep(Duration::from_millis(60));
    shortcut(app, 'v')?;
    // Give the target app time to read the clipboard before restoring it.
    sleep(Duration::from_millis(400));
    if let Some(p) = previous {
        let _ = cb.set_text(p);
    }
    Ok(())
}

/// Copies the current selection of the frontmost app. Returns None when nothing is selected.
pub fn copy_selection(app: &AppHandle) -> Result<Option<String>, String> {
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    let previous = cb.get_text().ok();
    let _ = cb.clear();
    shortcut(app, 'c')?;
    sleep(Duration::from_millis(200));
    let selected = cb.get_text().ok().filter(|s| !s.trim().is_empty());
    if let Some(p) = previous {
        let _ = cb.set_text(p);
    }
    Ok(selected)
}
