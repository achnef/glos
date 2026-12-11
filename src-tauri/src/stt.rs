//! On-device speech-to-text with whisper.cpp (via whisper-rs).
//! Uses Metal on Apple Silicon, CPU elsewhere.

use std::path::Path;
use whisper_rs::{FullParams, SamplingStrategy, WhisperContext, WhisperContextParameters};

pub struct Stt {
    ctx: WhisperContext,
    pub model_id: String,
}

/// Phrases Whisper invents on silence or noise, especially in Polish.
const HALLUCINATIONS: &[&str] = &[
    "napisy stworzone przez społeczność amara.org",
    "napisy wykonane przez społeczność amara.org",
    "dziękuję za uwagę",
    "dziękuję za obejrzenie",
    "dzięki za obejrzenie",
    "subskrybuj",
    "thank you for watching",
    "thanks for watching",
    "please subscribe",
    "[muzyka]",
    "[music]",
    "[blank_audio]",
    "(music)",
];

impl Stt {
    pub fn load(path: &Path, model_id: &str) -> Result<Self, String> {
        let p = path.to_str().ok_or("bad model path")?;
        let ctx = WhisperContext::new_with_params(p, WhisperContextParameters::default())
            .map_err(|e| format!("could not load speech model: {e}"))?;
        Ok(Self {
            ctx,
            model_id: model_id.to_string(),
        })
    }

    /// `language`: "auto", "pl" or "en". `prompt`: dictionary words and recent context,
    /// which biases recognition toward names and jargon.
    pub fn transcribe(
        &self,
        samples: &[f32],
        language: &str,
        prompt: &str,
    ) -> Result<String, String> {
        let mut state = self.ctx.create_state().map_err(|e| e.to_string())?;
        let mut params = FullParams::new(SamplingStrategy::Greedy { best_of: 1 });
        let lang = match language {
            "pl" => "pl",
            "en" => "en",
            _ => "auto",
        };
        params.set_language(Some(lang));
        params.set_translate(false);
        params.set_no_context(true);
        params.set_suppress_blank(true);
        params.set_print_special(false);
        params.set_print_progress(false);
        params.set_print_realtime(false);
        params.set_print_timestamps(false);
        let threads = std::thread::available_parallelism()
            .map(|n| n.get().min(8))
            .unwrap_or(4) as i32;
        params.set_n_threads(threads);
        if !prompt.is_empty() {
            params.set_initial_prompt(prompt);
        }

        // Whisper needs at least ~1 s of audio; pad short clips with silence.
        let mut audio = samples.to_vec();
        if audio.len() < 16_000 {
            audio.resize(16_000 + 1_600, 0.0);
        }

        state.full(params, &audio).map_err(|e| e.to_string())?;
        let n = state.full_n_segments().map_err(|e| e.to_string())?;
        let mut text = String::new();
        for i in 0..n {
            if let Ok(seg) = state.full_get_segment_text(i) {
                text.push_str(&seg);
            }
        }
        Ok(strip_hallucinations(text.trim()))
    }
}

fn strip_hallucinations(text: &str) -> String {
    let lower = text.to_lowercase();
    let trimmed = lower.trim_matches(|c: char| c.is_ascii_punctuation() || c.is_whitespace());
    if HALLUCINATIONS
        .iter()
        .any(|h| trimmed == h.trim_matches(|c: char| c.is_ascii_punctuation()))
    {
        return String::new();
    }
    let mut out = text.to_string();
    for h in HALLUCINATIONS {
        if let Some(pos) = out.to_lowercase().find(h) {
            // Only strip when the phrase ends the transcript (typical hallucination spot).
            if pos + h.len() >= out.len().saturating_sub(2) && out.is_char_boundary(pos) {
                out.truncate(pos);
            }
        }
    }
    out.trim().to_string()
}
