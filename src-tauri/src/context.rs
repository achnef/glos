//! Which app is the person typing in? Used only to pick a mode, never stored beyond history.
//! No screenshots, no reading other apps' content.

#[derive(Clone, Debug, Default)]
pub struct ActiveApp {
    pub name: String,
    /// Window title (Windows only). Lets Gmail in a browser pick the e-mail mode.
    pub title: String,
}

impl ActiveApp {
    pub fn haystack(&self) -> String {
        format!("{} {}", self.name, self.title).to_lowercase()
    }
}

#[cfg(target_os = "macos")]
pub fn active_app() -> ActiveApp {
    // `lsappinfo` ships with macOS and needs no extra permission.
    let out = std::process::Command::new("sh")
        .arg("-c")
        .arg("lsappinfo info -only name \"$(lsappinfo front)\"")
        .output();
    let name = match out {
        Ok(o) => {
            let s = String::from_utf8_lossy(&o.stdout).to_string();
            // Output looks like: "LSDisplayName"="Slack"
            s.rsplit('=')
                .next()
                .unwrap_or("")
                .trim()
                .trim_matches('"')
                .to_string()
        }
        Err(_) => String::new(),
    };
    let title = browser_tab_title(&name);
    ActiveApp { name, title }
}

/// For browsers, the active tab's title tells Messenger, WhatsApp Web or Gmail apart.
/// macOS asks once for permission to control the browser; if refused, this returns "".
#[cfg(target_os = "macos")]
fn browser_tab_title(app: &str) -> String {
    let script = match app {
        "Safari" | "Safari Technology Preview" => {
            format!("tell application \"{app}\" to get name of front document")
        }
        "Google Chrome" | "Arc" | "Microsoft Edge" | "Brave Browser" | "Vivaldi" | "Opera"
        | "Chromium" => {
            format!("tell application \"{app}\" to get title of active tab of front window")
        }
        _ => return String::new(),
    };
    std::process::Command::new("osascript")
        .arg("-e")
        .arg(script)
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .unwrap_or_default()
}

#[cfg(target_os = "windows")]
pub fn active_app() -> ActiveApp {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
        PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        GetForegroundWindow, GetWindowTextW, GetWindowThreadProcessId,
    };
    unsafe {
        let hwnd = GetForegroundWindow();
        if hwnd.is_null() {
            return ActiveApp::default();
        }
        let mut title_buf = [0u16; 512];
        let len = GetWindowTextW(hwnd, title_buf.as_mut_ptr(), title_buf.len() as i32);
        let title = String::from_utf16_lossy(&title_buf[..len.max(0) as usize]);

        let mut pid: u32 = 0;
        GetWindowThreadProcessId(hwnd, &mut pid);
        let mut name = String::new();
        let handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if !handle.is_null() {
            let mut buf = [0u16; 1024];
            let mut size = buf.len() as u32;
            if QueryFullProcessImageNameW(handle, PROCESS_NAME_WIN32, buf.as_mut_ptr(), &mut size)
                != 0
            {
                let path = String::from_utf16_lossy(&buf[..size as usize]);
                name = path
                    .rsplit('\\')
                    .next()
                    .unwrap_or("")
                    .trim_end_matches(".exe")
                    .trim_end_matches(".EXE")
                    .to_string();
            }
            CloseHandle(handle);
        }
        ActiveApp { name, title }
    }
}

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
pub fn active_app() -> ActiveApp {
    ActiveApp::default()
}
