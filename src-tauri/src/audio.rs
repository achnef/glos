//! Microphone capture. A dedicated thread owns the cpal stream (streams are not Send).
//! Audio stays in memory and is dropped after transcription.

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;

pub const TARGET_RATE: u32 = 16_000;

pub type LevelFn = Arc<dyn Fn(f32) + Send + Sync>;

pub struct Recording {
    /// Mono, 16 kHz, f32 in -1..1.
    pub samples: Vec<f32>,
    pub error: Option<String>,
}

impl Recording {
    pub fn duration_ms(&self) -> u64 {
        (self.samples.len() as u64 * 1000) / TARGET_RATE as u64
    }
    pub fn rms(&self) -> f32 {
        if self.samples.is_empty() {
            return 0.0;
        }
        (self.samples.iter().map(|s| s * s).sum::<f32>() / self.samples.len() as f32).sqrt()
    }
}

enum Cmd {
    Start,
    Stop(mpsc::Sender<Recording>),
}

pub struct Recorder {
    tx: mpsc::Sender<Cmd>,
    /// The buffer being recorded right now (and its sample rate), for streaming while the person speaks.
    live: Arc<Mutex<Option<(Arc<Mutex<Vec<f32>>>, u32)>>>,
}

impl Recorder {
    pub fn spawn(level: LevelFn) -> Self {
        let (tx, rx) = mpsc::channel::<Cmd>();
        let live = Arc::new(Mutex::new(None));
        let live2 = live.clone();
        thread::Builder::new()
            .name("glos-audio".into())
            .spawn(move || run(rx, level, live2))
            .expect("audio thread");
        Self { tx, live }
    }

    /// Microphone samples recorded since `from` (in the device's own rate), with that rate.
    /// None when not recording.
    pub fn live_since(&self, from: usize) -> Option<(Vec<f32>, u32)> {
        let guard = self.live.lock().ok()?;
        let (buf, rate) = guard.as_ref()?;
        let b = buf.lock().ok()?;
        Some((b.get(from.min(b.len())..).unwrap_or(&[]).to_vec(), *rate))
    }

    pub fn start(&self) {
        let _ = self.tx.send(Cmd::Start);
    }

    pub fn stop(&self) -> Recording {
        let (tx, rx) = mpsc::channel();
        if self.tx.send(Cmd::Stop(tx)).is_err() {
            return Recording {
                samples: vec![],
                error: Some("audio thread stopped".into()),
            };
        }
        rx.recv().unwrap_or(Recording {
            samples: vec![],
            error: Some("no audio".into()),
        })
    }
}

struct Active {
    _stream: cpal::Stream,
    buf: Arc<Mutex<Vec<f32>>>,
    rate: u32,
}

fn run(rx: mpsc::Receiver<Cmd>, level: LevelFn, live: Arc<Mutex<Option<(Arc<Mutex<Vec<f32>>>, u32)>>>) {
    let mut active: Option<Active> = None;
    let mut start_error: Option<String> = None;
    while let Ok(cmd) = rx.recv() {
        match cmd {
            Cmd::Start => {
                active = None;
                start_error = None;
                *live.lock().unwrap() = None;
                match open(level.clone()) {
                    Ok(a) => {
                        *live.lock().unwrap() = Some((a.buf.clone(), a.rate));
                        active = Some(a)
                    }
                    Err(e) => start_error = Some(e),
                }
            }
            Cmd::Stop(reply) => {
                *live.lock().unwrap() = None;
                let rec = match active.take() {
                    Some(a) => {
                        let raw = std::mem::take(&mut *a.buf.lock().unwrap());
                        let rate = a.rate;
                        drop(a); // stops the stream
                        Recording {
                            samples: resample(&raw, rate, TARGET_RATE),
                            error: None,
                        }
                    }
                    None => Recording {
                        samples: vec![],
                        error: Some(start_error.take().unwrap_or_else(|| "not recording".into())),
                    },
                };
                let _ = reply.send(rec);
            }
        }
    }
}

fn open(level: LevelFn) -> Result<Active, String> {
    let host = cpal::default_host();
    let device = host
        .default_input_device()
        .ok_or_else(|| "no microphone found".to_string())?;
    let supported = device.default_input_config().map_err(|e| e.to_string())?;
    let format = supported.sample_format();
    let config: cpal::StreamConfig = supported.into();
    let rate = config.sample_rate.0;
    let buf = Arc::new(Mutex::new(Vec::<f32>::with_capacity(rate as usize * 30)));

    let stream = match format {
        cpal::SampleFormat::F32 => build::<f32>(&device, &config, buf.clone(), level, |s| s),
        cpal::SampleFormat::I16 => {
            build::<i16>(&device, &config, buf.clone(), level, |s| s as f32 / 32768.0)
        }
        cpal::SampleFormat::U16 => build::<u16>(&device, &config, buf.clone(), level, |s| {
            (s as f32 - 32768.0) / 32768.0
        }),
        cpal::SampleFormat::I32 => build::<i32>(&device, &config, buf.clone(), level, |s| {
            s as f32 / 2_147_483_648.0
        }),
        other => return Err(format!("unsupported sample format {other:?}")),
    }
    .map_err(|e| e.to_string())?;
    stream.play().map_err(|e| e.to_string())?;
    Ok(Active {
        _stream: stream,
        buf,
        rate,
    })
}

fn build<T>(
    device: &cpal::Device,
    config: &cpal::StreamConfig,
    buf: Arc<Mutex<Vec<f32>>>,
    level: LevelFn,
    conv: fn(T) -> f32,
) -> Result<cpal::Stream, cpal::BuildStreamError>
where
    T: cpal::SizedSample + Send + 'static,
{
    let channels = config.channels.max(1) as usize;
    device.build_input_stream(
        config,
        move |data: &[T], _: &cpal::InputCallbackInfo| {
            let mut sum = 0.0f32;
            let mut n = 0usize;
            if let Ok(mut b) = buf.lock() {
                for frame in data.chunks(channels) {
                    let v = frame.iter().map(|s| conv(*s)).sum::<f32>() / frame.len() as f32;
                    sum += v * v;
                    n += 1;
                    b.push(v);
                }
            }
            if n > 0 {
                level((sum / n as f32).sqrt());
            }
        },
        |err| eprintln!("audio stream error: {err}"),
        None,
    )
}

/// Linear resampling to 16 kHz. Good enough for speech recognition.
pub fn resample(input: &[f32], from: u32, to: u32) -> Vec<f32> {
    if from == to || input.is_empty() {
        return input.to_vec();
    }
    let ratio = from as f64 / to as f64;
    let out_len = (input.len() as f64 / ratio) as usize;
    let mut out = Vec::with_capacity(out_len);
    for i in 0..out_len {
        let pos = i as f64 * ratio;
        let idx = pos as usize;
        let frac = (pos - idx as f64) as f32;
        let a = input[idx.min(input.len() - 1)];
        let b = input[(idx + 1).min(input.len() - 1)];
        out.push(a + (b - a) * frac);
    }
    out
}
