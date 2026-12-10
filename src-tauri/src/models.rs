//! Speech model catalogue and first-run download. Models are whisper.cpp (ggml) files
//! from Hugging Face, stored in the app data folder. After download, nothing goes online.

use serde::Serialize;
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

#[derive(Clone, Serialize)]
pub struct ModelInfo {
    /// "speech" (whisper.cpp) or "rewrite" (GGUF language model for the built-in engine).
    pub kind: &'static str,
    pub id: &'static str,
    pub name: &'static str,
    pub file: &'static str,
    pub url: &'static str,
    pub size_mb: u32,
    pub note: &'static str,
}

pub const MODELS: &[ModelInfo] = &[
    ModelInfo {
        kind: "speech",
        id: "large-v3-turbo-q5",
        name: "Whisper large-v3 turbo (Q5)",
        file: "ggml-large-v3-turbo-q5_0.bin",
        url:
            "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin",
        size_mb: 547,
        note: "Best Polish accuracy. Recommended for Apple Silicon and laptops from 2021+.",
    },
    ModelInfo {
        kind: "speech",
        id: "small",
        name: "Whisper small",
        file: "ggml-small.bin",
        url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin",
        size_mb: 488,
        note: "Faster on older computers, less accurate in Polish.",
    },
    ModelInfo {
        kind: "speech",
        id: "base",
        name: "Whisper base",
        file: "ggml-base.bin",
        url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin",
        size_mb: 148,
        note: "Quick test model. Not good enough for daily Polish use.",
    },
    ModelInfo {
        kind: "rewrite",
        id: "bielik-1.5b",
        name: "Bielik 1.5B v3 (Q8)",
        file: "Bielik-1.5B-v3.0-Instruct.Q8_0.gguf",
        url: "https://huggingface.co/speakleash/Bielik-1.5B-v3.0-Instruct-GGUF/resolve/main/Bielik-1.5B-v3.0-Instruct.Q8_0.gguf",
        size_mb: 1700,
        note: "Polish rewrite model by SpeakLeash. Fast, works on most laptops (8 GB RAM).",
    },
    ModelInfo {
        kind: "rewrite",
        id: "bielik-4.5b",
        name: "Bielik 4.5B v3 (Q8)",
        file: "Bielik-4.5B-v3.0-Instruct.Q8_0.gguf",
        url: "https://huggingface.co/speakleash/Bielik-4.5B-v3.0-Instruct-GGUF/resolve/main/Bielik-4.5B-v3.0-Instruct.Q8_0.gguf",
        size_mb: 5060,
        note: "Best Polish quality. For Apple Silicon or PCs with 16 GB RAM.",
    },
];

pub fn find(id: &str) -> Option<&'static ModelInfo> {
    MODELS.iter().find(|m| m.id == id)
}

pub fn path_for(dir: &Path, id: &str) -> Option<PathBuf> {
    find(id).map(|m| dir.join(m.file))
}

pub fn is_downloaded(dir: &Path, id: &str) -> bool {
    path_for(dir, id).map(|p| p.exists()).unwrap_or(false)
}

/// Streams the model to disk, reporting progress 0..1. Writes to a .part file first.
pub fn download(dir: &Path, id: &str, progress: impl Fn(f64)) -> Result<PathBuf, String> {
    let info = find(id).ok_or("unknown model")?;
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let target = dir.join(info.file);
    let part = dir.join(format!("{}.part", info.file));

    let client = reqwest::blocking::Client::builder()
        .timeout(None)
        .build()
        .map_err(|e| e.to_string())?;
    let mut resp = client.get(info.url).send().map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("download failed: HTTP {}", resp.status()));
    }
    let total = resp
        .content_length()
        .unwrap_or(info.size_mb as u64 * 1024 * 1024);
    let mut file = fs::File::create(&part).map_err(|e| e.to_string())?;
    let mut buf = vec![0u8; 1 << 16];
    let mut done: u64 = 0;
    let mut last_report = 0u64;
    loop {
        let n = resp.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        file.write_all(&buf[..n]).map_err(|e| e.to_string())?;
        done += n as u64;
        if done - last_report > 2 * 1024 * 1024 {
            last_report = done;
            progress((done as f64 / total as f64).min(1.0));
        }
    }
    file.flush().map_err(|e| e.to_string())?;
    drop(file);
    fs::rename(&part, &target).map_err(|e| e.to_string())?;
    progress(1.0);
    Ok(target)
}
