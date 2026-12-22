//! Built-in rewrite engine: a llama.cpp `llama-server` shipped inside the app as a sidecar.
//! It listens on 127.0.0.1 only, on a random free port, and is stopped when Glosay quits.
//! Nobody has to install Ollama or anything else.

use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant};

struct Running {
    child: Child,
    model_id: String,
    base_url: String,
}

#[derive(Default)]
pub struct LocalEngine {
    running: Mutex<Option<Running>>,
}

fn server_binary() -> Result<PathBuf, String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let dir = exe.parent().ok_or("no exe dir")?;
    let name = if cfg!(windows) {
        "llama-server.exe"
    } else {
        "llama-server"
    };
    let path = dir.join(name);
    if path.exists() {
        Ok(path)
    } else {
        Err(format!("built-in engine missing at {}", path.display()))
    }
}

fn free_port() -> u16 {
    TcpListener::bind("127.0.0.1:0")
        .and_then(|l| l.local_addr())
        .map(|a| a.port())
        .unwrap_or(18731)
}

impl LocalEngine {
    /// Starts (or reuses) the engine for `model_path` and returns its OpenAI-compatible base URL.
    pub fn ensure(&self, model_path: &Path, model_id: &str) -> Result<String, String> {
        let mut guard = self.running.lock().unwrap();
        if let Some(r) = guard.as_mut() {
            let alive = matches!(r.child.try_wait(), Ok(None));
            if alive && r.model_id == model_id {
                return Ok(r.base_url.clone());
            }
            let _ = r.child.kill();
            let _ = r.child.wait();
            *guard = None;
        }

        let bin = server_binary()?;
        let port = free_port();
        let threads = std::thread::available_parallelism()
            .map(|n| n.get().min(8))
            .unwrap_or(4);
        let mut cmd = Command::new(bin);
        cmd.arg("-m")
            .arg(model_path)
            .args(["--host", "127.0.0.1", "--port", &port.to_string()])
            .args(["-c", "4096", "-ngl", "99", "-t", &threads.to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            cmd.creation_flags(CREATE_NO_WINDOW);
        }
        let mut child = cmd
            .spawn()
            .map_err(|e| format!("could not start engine: {e}"))?;

        // Wait until the model is loaded.
        let health = format!("http://127.0.0.1:{port}/health");
        let client = reqwest::blocking::Client::builder()
            .timeout(Duration::from_secs(2))
            .build()
            .map_err(|e| e.to_string())?;
        let started = Instant::now();
        loop {
            if let Ok(Some(status)) = child.try_wait() {
                return Err(format!("engine stopped while loading ({status})"));
            }
            if let Ok(r) = client.get(&health).send() {
                if r.status().is_success() {
                    break;
                }
            }
            if started.elapsed() > Duration::from_secs(120) {
                let _ = child.kill();
                return Err("engine took too long to load the model".into());
            }
            std::thread::sleep(Duration::from_millis(250));
        }
        let base_url = format!("http://127.0.0.1:{port}/v1");
        *guard = Some(Running {
            child,
            model_id: model_id.to_string(),
            base_url: base_url.clone(),
        });
        Ok(base_url)
    }

    pub fn is_running(&self) -> bool {
        self.running
            .lock()
            .unwrap()
            .as_mut()
            .map(|r| matches!(r.child.try_wait(), Ok(None)))
            .unwrap_or(false)
    }

    pub fn stop(&self) {
        if let Some(mut r) = self.running.lock().unwrap().take() {
            let _ = r.child.kill();
            let _ = r.child.wait();
        }
    }
}

impl Drop for LocalEngine {
    fn drop(&mut self) {
        self.stop();
    }
}
