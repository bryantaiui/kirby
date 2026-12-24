//! Headless speech-to-text worker for Kirby.
//! Speaks a framed binary protocol over stdin/stdout:
//!   [u32 le json_len][json utf-8][u32 le pcm_len][f32 le PCM bytes]
//! Redirects fd 1 (stdout) to stderr before initializing ggml/Metal so stray
//! native log output never corrupts the protocol stream.

use serde::{Deserialize, Serialize};
use std::fs::File;
use std::io::{self, BufReader, Read, Write};
use std::path::Path;
use std::sync::mpsc;
use std::thread;
use transcribe_cpp::{
    Backend, Model, ModelOptions, RunOptions, Session, VadOptions, VadSession, VadSessionOptions,
};

const MAX_SECTION_BYTES: usize = 1 << 30;
const EXPECTED_SAMPLE_RATE: i32 = 16_000;
const VAD_PRE_ROLL_FRAMES: usize = 10;
const VAD_POST_ROLL_FRAMES: usize = 15;

#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
enum Request {
    Hello,
    LoadModel {
        path: String,
        use_gpu: bool,
    },
    LoadVad {
        path: String,
        threshold: f32,
    },
    Transcribe {
        language: Option<String>,
        use_vad: bool,
        #[serde(default)]
        vocabulary: Vec<String>,
    },
    Unload,
}

#[derive(Debug, Serialize)]
#[serde(tag = "op", rename_all = "snake_case")]
enum Response {
    Hello { devices: Vec<String> },
    ModelLoaded { on_gpu: bool },
    VadLoaded { frame_samples: usize },
    Transcript { text: String, language: Option<String> },
    Ok,
    Error { message: String },
}

struct Incoming {
    request: Request,
    pcm: Vec<f32>,
}

struct LoadedVad {
    session: VadSession,
    frame_samples: usize,
    threshold: f32,
}

fn take_stdout_for_protocol() -> io::Result<File> {
    use std::os::fd::FromRawFd;
    unsafe {
        let fd = libc::dup(libc::STDOUT_FILENO);
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        if libc::dup2(libc::STDERR_FILENO, libc::STDOUT_FILENO) < 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(File::from_raw_fd(fd))
    }
}

fn read_u32_le(r: &mut impl Read) -> io::Result<Option<u32>> {
    let mut buf = [0u8; 4];
    match r.read_exact(&mut buf) {
        Ok(()) => Ok(Some(u32::from_le_bytes(buf))),
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => Ok(None),
        Err(e) => Err(e),
    }
}

fn read_frame(r: &mut impl Read) -> io::Result<Option<(Request, Vec<f32>)>> {
    let Some(json_len) = read_u32_le(r)? else {
        return Ok(None);
    };
    let json_len = json_len as usize;
    if json_len == 0 || json_len > MAX_SECTION_BYTES {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("invalid json frame size: {json_len}"),
        ));
    }
    let mut json_buf = vec![0u8; json_len];
    r.read_exact(&mut json_buf)?;
    let request: Request = serde_json::from_slice(&json_buf)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))?;

    let pcm_len = read_u32_le(r)?.ok_or_else(|| {
        io::Error::new(io::ErrorKind::UnexpectedEof, "missing pcm length header")
    })? as usize;
    if pcm_len > MAX_SECTION_BYTES || pcm_len % 4 != 0 {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("invalid pcm byte size: {pcm_len}"),
        ));
    }
    let mut pcm_bytes = vec![0u8; pcm_len];
    if pcm_len > 0 {
        r.read_exact(&mut pcm_bytes)?;
    }
    let pcm: Vec<f32> = pcm_bytes
        .chunks_exact(4)
        .map(|c| f32::from_le_bytes([c[0], c[1], c[2], c[3]]))
        .collect();
    Ok(Some((request, pcm)))
}

fn write_frame(w: &mut impl Write, resp: &Response) -> io::Result<()> {
    let json = serde_json::to_vec(resp)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))?;
    w.write_all(&(json.len() as u32).to_le_bytes())?;
    w.write_all(&json)?;
    w.write_all(&0u32.to_le_bytes())?;
    w.flush()
}

fn exit_now(code: i32) -> ! {
    let _ = io::stderr().flush();
    unsafe { libc::_exit(code) }
}

fn read_requests(tx: mpsc::Sender<Incoming>) -> ! {
    let mut input = BufReader::new(io::stdin().lock());
    loop {
        match read_frame(&mut input) {
            Ok(Some((request, pcm))) => {
                if tx.send(Incoming { request, pcm }).is_err() {
                    exit_now(1);
                }
            }
            Ok(None) => exit_now(0),
            Err(e) => {
                eprintln!("kirby-asr: read error: {e}");
                exit_now(1);
            }
        }
    }
}

fn filter_with_vad(vad: &mut LoadedVad, pcm: &[f32]) -> Result<Vec<f32>, String> {
    if pcm.is_empty() {
        return Ok(Vec::new());
    }
    let mut opts = VadOptions::default();
    opts.threshold = vad.threshold as f64;
    opts.speech_pad_ms = 320;
    let res = vad
        .session
        .run(pcm, &opts)
        .map_err(|e| format!("VAD run failed: {e}"))?;
    if res.segments.is_empty() {
        // Fallback check on frame probabilities if segments weren't emitted
        let frame_len = vad.frame_samples;
        if frame_len == 0 || !res.probs.iter().any(|&p| p > vad.threshold) {
            return Ok(Vec::new());
        }
        let num_frames = res.probs.len().min(pcm.len() / frame_len);
        let mut keep = vec![false; num_frames];
        for i in 0..num_frames {
            if res.probs[i] > vad.threshold {
                let from = i.saturating_sub(VAD_PRE_ROLL_FRAMES);
                let to = (i + VAD_POST_ROLL_FRAMES + 1).min(num_frames);
                for k in from..to {
                    keep[k] = true;
                }
            }
        }
        let mut out = Vec::with_capacity(pcm.len());
        for (i, &k) in keep.iter().enumerate() {
            if k {
                let start = i * frame_len;
                out.extend_from_slice(&pcm[start..start + frame_len]);
            }
        }
        return Ok(out);
    }
    let mut out = Vec::with_capacity(pcm.len());
    let mut cursor = 0usize;
    for seg in res.segments {
        let start = (seg.start_sample.max(0) as usize).min(pcm.len()).max(cursor);
        let end = (seg.end_sample.max(0) as usize).min(pcm.len());
        if end > start {
            out.extend_from_slice(&pcm[start..end]);
            cursor = end;
        }
    }
    Ok(out)
}

fn load_model(path: &str, use_gpu: bool) -> Result<(Session, bool), String> {
    let model_path = Path::new(path);
    if !model_path.exists() {
        return Err(format!("Model file not found: {path}"));
    }
    if use_gpu {
        if let Ok(model) = Model::load_with(
            model_path,
            &ModelOptions {
                backend: Backend::Metal,
                device: None,
                ..Default::default()
            },
        ) {
            if let Ok(session) = model.session() {
                return Ok((session, true));
            }
        }
    }
    let model = Model::load_with(
        model_path,
        &ModelOptions {
            backend: Backend::Cpu,
            device: None,
            ..Default::default()
        },
    )
    .map_err(|e| format!("Failed to load model: {e}"))?;
    let session = model
        .session()
        .map_err(|e| format!("Failed to create session: {e}"))?;
    Ok((session, false))
}

fn load_vad(path: &str, threshold: f32) -> Result<LoadedVad, String> {
    let vad_path = Path::new(path);
    if !vad_path.exists() {
        return Err(format!("VAD model not found: {path}"));
    }
    let model = Model::load_with(
        vad_path,
        &ModelOptions {
            backend: Backend::Cpu,
            device: None,
            ..Default::default()
        },
    )
    .map_err(|e| format!("Failed to load VAD model: {e}"))?;
    let info = model
        .vad_info()
        .map_err(|e| format!("Model does not support VAD: {e}"))?;
    if info.sample_rate != EXPECTED_SAMPLE_RATE || info.frame_samples <= 0 {
        return Err(format!(
            "Unsupported VAD format: {} Hz, {} samples",
            info.sample_rate, info.frame_samples
        ));
    }
    let session = model
        .vad_session_with(&VadSessionOptions { n_threads: 1 })
        .map_err(|e| format!("Failed to create VAD session: {e}"))?;
    Ok(LoadedVad {
        session,
        frame_samples: info.frame_samples as usize,
        threshold: threshold.clamp(0.05, 0.95),
    })
}

fn main() {
    let mut output = match take_stdout_for_protocol() {
        Ok(f) => f,
        Err(e) => {
            eprintln!("kirby-asr: failed to claim stdout: {e}");
            std::process::exit(2);
        }
    };

    let (tx, rx) = mpsc::channel();
    if let Err(e) = thread::Builder::new()
        .name("kirby-asr-in".into())
        .spawn(move || read_requests(tx))
    {
        eprintln!("kirby-asr: failed to start reader thread: {e}");
        std::process::exit(2);
    }

    transcribe_cpp::init_logging();
    let init_err = transcribe_cpp::init_backends_default()
        .err()
        .map(|e| format!("Backend init failed: {e}"));

    let mut model_session: Option<Session> = None;
    let mut vad_state: Option<LoadedVad> = None;

    while let Ok(Incoming { request, pcm }) = rx.recv() {
        let response = match request {
            Request::Hello => match &init_err {
                Some(msg) => Response::Error {
                    message: msg.clone(),
                },
                None => {
                    let devices = transcribe_cpp::devices()
                        .iter()
                        .map(|d| d.name.clone())
                        .collect();
                    Response::Hello { devices }
                }
            },
            Request::LoadModel { path, use_gpu } => {
                model_session = None;
                match load_model(&path, use_gpu) {
                    Ok((session, on_gpu)) => {
                        model_session = Some(session);
                        Response::ModelLoaded { on_gpu }
                    }
                    Err(message) => Response::Error { message },
                }
            }
            Request::LoadVad { path, threshold } => {
                vad_state = None;
                match load_vad(&path, threshold) {
                    Ok(vad) => {
                        let frame_samples = vad.frame_samples;
                        vad_state = Some(vad);
                        Response::VadLoaded { frame_samples }
                    }
                    Err(message) => Response::Error { message },
                }
            }
            Request::Transcribe {
                language,
                use_vad,
                vocabulary,
            } => match model_session.as_mut() {
                Some(session) => {
                    let speech_pcm = if use_vad {
                        if let Some(vad) = vad_state.as_mut() {
                            match filter_with_vad(vad, &pcm) {
                                Ok(filtered) => filtered,
                                Err(_) => pcm.clone(),
                            }
                        } else {
                            pcm.clone()
                        }
                    } else {
                        pcm.clone()
                    };
                    if speech_pcm.is_empty() {
                        Response::Transcript {
                            text: String::new(),
                            language: None,
                        }
                    } else {
                        let mut options = RunOptions::default();
                        options.language = language.filter(|l| !l.is_empty() && l != "auto");
                        options.vocabulary = vocabulary
                            .into_iter()
                            .map(|s| s.trim().to_string())
                            .filter(|s| !s.is_empty())
                            .collect();
                        match session.run(&speech_pcm, &options) {
                            Ok(transcript) => Response::Transcript {
                                text: transcript.text.trim().to_string(),
                                language: transcript.language,
                            },
                            Err(e) => Response::Error {
                                message: format!("Transcription failed: {e}"),
                            },
                        }
                    }
                }
                None => Response::Error {
                    message: "No model loaded".to_string(),
                },
            },
            Request::Unload => {
                model_session = None;
                Response::Ok
            }
        };
        if let Err(e) = write_frame(&mut output, &response) {
            eprintln!("kirby-asr: write error: {e}");
            exit_now(1);
        }
    }
    exit_now(0);
}
