use std::ffi::{CString, c_char, c_int, c_void};
use std::fs;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use anyhow::{Context, Result, anyhow, bail};
use clap::{Args, Subcommand};

static STOP_REQUESTED: AtomicBool = AtomicBool::new(false);

extern "C" fn handle_signal(_sig: libc::c_int) {
    STOP_REQUESTED.store(true, Ordering::SeqCst);
}

#[derive(Debug, Subcommand)]
pub enum AudioCommand {
    /// Real-time FFT audio spectrum analyzer (drop-in replacement for cava raw ASCII output).
    Spectrum(SpectrumArgs),
    /// Live microphone RMS + peak-hold level meter (replaces scripts/audio/mic-level-meter.py).
    MicMeter(MicMeterArgs),
    /// Check whether native EasyEffects is running and not globally bypassed (exit 0 = active, 1 = inactive/bypassed).
    EasyeffectsStatus,
    /// Disable EasyEffects global bypass over its Unix control socket if present.
    EasyeffectsUnbypass,
}

#[derive(Debug, Args)]
pub struct SpectrumArgs {
    /// Optional CAVA INI config file (-p <path>).
    #[arg(short = 'p', long = "config")]
    pub config: Option<String>,

    /// Number of output bars.
    #[arg(long, default_value_t = 64)]
    pub bars: usize,

    /// Output frames per second.
    #[arg(long, default_value_t = 30)]
    pub framerate: u32,

    /// Sensitivity percentage (100 = default).
    #[arg(long, default_value_t = 100)]
    pub sensitivity: u32,

    /// Stereo split output (left reversed + right).
    #[arg(long)]
    pub stereo: bool,

    /// Audio source name (default: @DEFAULT_MONITOR@).
    #[arg(long)]
    pub source: Option<String>,

    /// Maximum integer value per bar (cava ascii_max_range).
    #[arg(long, default_value_t = 1000)]
    pub max_range: u32,
}

#[derive(Debug, Args)]
pub struct MicMeterArgs {
    /// Target frames per second.
    #[arg(long, default_value_t = 30)]
    pub fps: u32,

    /// Audio source (default: @DEFAULT_SOURCE@).
    #[arg(long)]
    pub source: Option<String>,
}

// PulseAudio Simple C ABI loaded dynamically via libc::dlopen("libpulse-simple.so.0")
// so native builds require zero C headers or link-time dependencies.
#[repr(C)]
struct PaSampleSpec {
    format: c_int,
    rate: u32,
    channels: u8,
}

#[repr(C)]
struct PaBufferAttr {
    maxlength: u32,
    tlength: u32,
    prebuf: u32,
    minreq: u32,
    fragsize: u32,
}

const PA_STREAM_RECORD: c_int = 2;
const PA_SAMPLE_S16LE: c_int = 3;

type PaSimpleNewFn = unsafe extern "C" fn(
    server: *const c_char,
    name: *const c_char,
    dir: c_int,
    dev: *const c_char,
    stream_name: *const c_char,
    ss: *const PaSampleSpec,
    map: *const c_void,
    attr: *const PaBufferAttr,
    error: *mut c_int,
) -> *mut c_void;
type PaSimpleReadFn = unsafe extern "C" fn(
    s: *mut c_void,
    data: *mut c_void,
    bytes: usize,
    error: *mut c_int,
) -> c_int;
type PaSimpleFreeFn = unsafe extern "C" fn(s: *mut c_void);

enum AudioCapture {
    PulseSimple {
        lib: *mut c_void,
        handle: *mut c_void,
        read_fn: PaSimpleReadFn,
        free_fn: PaSimpleFreeFn,
    },
    Subprocess {
        child: std::process::Child,
        stdout: BufReader<std::process::ChildStdout>,
    },
}

#[derive(Clone, Copy)]
struct StreamIdentity {
    app_name: &'static str,
    stream_name: &'static str,
}

const SPECTRUM_IDENTITY: StreamIdentity = StreamIdentity {
    app_name: "alis-audio-spectrum",
    stream_name: "Alis Audio Analyzer",
};

const MIC_METER_IDENTITY: StreamIdentity = StreamIdentity {
    app_name: "alis-mic-meter",
    stream_name: "Alis Mic Meter",
};

impl AudioCapture {
    fn open(
        source: Option<&str>,
        rate: u32,
        channels: u8,
        frag_bytes: u32,
        capture_sink: bool,
        identity: StreamIdentity,
    ) -> Result<Self> {
        if let Ok(cap) = Self::open_pulse_simple(source, rate, channels, frag_bytes, identity) {
            return Ok(cap);
        }
        Self::open_subprocess(source, rate, channels, capture_sink, identity)
    }

    fn open_pulse_simple(
        source: Option<&str>,
        rate: u32,
        channels: u8,
        frag_bytes: u32,
        identity: StreamIdentity,
    ) -> Result<Self> {
        unsafe {
            let lib_name = CString::new("libpulse-simple.so.0").unwrap();
            let lib = libc::dlopen(lib_name.as_ptr(), libc::RTLD_LAZY | libc::RTLD_LOCAL);
            if lib.is_null() {
                bail!("libpulse-simple.so.0 not available");
            }
            let sym_new = libc::dlsym(lib, c"pa_simple_new".as_ptr());
            let sym_read = libc::dlsym(lib, c"pa_simple_read".as_ptr());
            let sym_free = libc::dlsym(lib, c"pa_simple_free".as_ptr());
            if sym_new.is_null() || sym_read.is_null() || sym_free.is_null() {
                libc::dlclose(lib);
                bail!("missing pa_simple symbols");
            }
            let new_fn: PaSimpleNewFn = std::mem::transmute(sym_new);
            let read_fn: PaSimpleReadFn = std::mem::transmute(sym_read);
            let free_fn: PaSimpleFreeFn = std::mem::transmute(sym_free);

            let app_name = CString::new(identity.app_name).unwrap();
            let stream_name = CString::new(identity.stream_name).unwrap();
            let dev_cstr = source
                .filter(|s| !s.is_empty() && *s != "auto")
                .and_then(|s| CString::new(s).ok());
            let ss = PaSampleSpec {
                format: PA_SAMPLE_S16LE,
                rate,
                channels,
            };
            let attr = PaBufferAttr {
                maxlength: u32::MAX,
                tlength: u32::MAX,
                prebuf: u32::MAX,
                minreq: u32::MAX,
                fragsize: frag_bytes.max(256),
            };
            let mut err: c_int = 0;
            let handle = new_fn(
                std::ptr::null(),
                app_name.as_ptr(),
                PA_STREAM_RECORD,
                dev_cstr
                    .as_ref()
                    .map(|c| c.as_ptr())
                    .unwrap_or(std::ptr::null()),
                stream_name.as_ptr(),
                &ss,
                std::ptr::null(),
                &attr,
                &mut err,
            );
            if handle.is_null() {
                libc::dlclose(lib);
                bail!("pa_simple_new failed (err={err})");
            }
            Ok(Self::PulseSimple {
                lib,
                handle,
                read_fn,
                free_fn,
            })
        }
    }

    fn build_pw_cat_record_args(
        target: Option<&str>,
        rate: u32,
        channels: u8,
        capture_sink: bool,
        identity: Option<StreamIdentity>,
    ) -> Vec<String> {
        let mut args = vec![
            "--record".to_string(),
            "--raw".to_string(),
            "--format".to_string(),
            "s16".to_string(),
            "--rate".to_string(),
            rate.to_string(),
            "--channels".to_string(),
            channels.to_string(),
        ];
        if let Some(dev) = target.filter(|s| !s.is_empty() && *s != "auto" && !s.starts_with('@')) {
            let clean = if capture_sink {
                dev.strip_suffix(".monitor").unwrap_or(dev)
            } else {
                dev
            };
            args.push("--target".to_string());
            args.push(clean.to_string());
        }
        if let Some(id) = identity {
            let mut props = vec![
                format!("node.name = \"{}\"", id.app_name),
                format!("application.name = \"{}\"", id.app_name),
                format!("media.name = \"{}\"", id.stream_name),
            ];
            if capture_sink {
                props.push("stream.capture.sink = true".to_string());
            }
            args.push("-P".to_string());
            args.push(format!("{{ {} }}", props.join(" ")));
        } else if capture_sink {
            args.push("-P".to_string());
            args.push("stream.capture.sink=true".to_string());
        }
        args.push("-".to_string());
        args
    }

    fn spawn_pw_cat_record(
        target: Option<&str>,
        rate: u32,
        channels: u8,
        capture_sink: bool,
        identity: Option<StreamIdentity>,
    ) -> std::io::Result<std::process::Child> {
        let mut pw = Command::new("pw-cat");
        pw.args(Self::build_pw_cat_record_args(
            target,
            rate,
            channels,
            capture_sink,
            identity,
        ));
        pw.stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        unsafe {
            pw.pre_exec(|| {
                libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
                Ok(())
            });
        }
        pw.spawn()
    }

    fn open_pw_stream_target(
        target: &str,
        rate: u32,
        channels: u8,
        capture_sink: bool,
    ) -> Result<Self> {
        let mut child = Self::spawn_pw_cat_record(
            Some(target),
            rate,
            channels,
            capture_sink,
            Some(SPECTRUM_IDENTITY),
        )
        .context("spawn pw-cat")?;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| anyhow!("pw-cat stdout missing"))?;
        Ok(Self::Subprocess {
            child,
            stdout: BufReader::new(stdout),
        })
    }

    fn open_subprocess(
        source: Option<&str>,
        rate: u32,
        channels: u8,
        capture_sink: bool,
        identity: StreamIdentity,
    ) -> Result<Self> {
        let client_arg = format!("--client-name={}", identity.app_name);
        let stream_arg = format!("--stream-name={}", identity.app_name);
        let mut cmd = Command::new("parec");
        cmd.args([
            "--format=s16le",
            &format!("--rate={rate}"),
            &format!("--channels={channels}"),
            "--latency-msec=25",
            &client_arg,
            &stream_arg,
        ]);
        if let Some(dev) = source.filter(|s| !s.is_empty() && *s != "auto") {
            cmd.args(["--device", dev]);
        }
        cmd.stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        unsafe {
            cmd.pre_exec(|| {
                libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
                Ok(())
            });
        }
        let mut child = cmd.spawn().or_else(|_| {
            Self::spawn_pw_cat_record(source, rate, channels, capture_sink, Some(identity))
        })?;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| anyhow!("audio subprocess stdout missing"))?;
        Ok(Self::Subprocess {
            child,
            stdout: BufReader::new(stdout),
        })
    }

    fn read_exact(&mut self, buf: &mut [u8]) -> Result<()> {
        match self {
            Self::PulseSimple {
                handle, read_fn, ..
            } => {
                let mut err: c_int = 0;
                let rc = unsafe {
                    read_fn(
                        *handle,
                        buf.as_mut_ptr() as *mut c_void,
                        buf.len(),
                        &mut err,
                    )
                };
                if rc < 0 {
                    bail!("pa_simple_read error {err}");
                }
                Ok(())
            }
            Self::Subprocess { stdout, .. } => {
                stdout.read_exact(buf).context("read audio subprocess PCM")
            }
        }
    }
}

impl Drop for AudioCapture {
    fn drop(&mut self) {
        match self {
            Self::PulseSimple {
                lib,
                handle,
                free_fn,
                ..
            } => unsafe {
                if !handle.is_null() {
                    free_fn(*handle);
                }
                if !lib.is_null() {
                    libc::dlclose(*lib);
                }
            },
            Self::Subprocess { child, .. } => {
                let _ = child.kill();
                let _ = child.wait();
            }
        }
    }
}

/// Pure-Rust in-place iterative Radix-2 Cooley-Tukey FFT.
pub fn fft_radix2(re: &mut [f64], im: &mut [f64]) {
    let n = re.len();
    debug_assert!(n.is_power_of_two() && im.len() == n);

    let mut j = 0usize;
    for i in 1..n {
        let mut bit = n >> 1;
        while (j & bit) != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }

    let mut len = 2usize;
    while len <= n {
        let ang = -2.0 * std::f64::consts::PI / (len as f64);
        let wlen_re = ang.cos();
        let wlen_im = ang.sin();
        let half = len >> 1;
        let mut i = 0;
        while i < n {
            let mut w_re = 1.0;
            let mut w_im = 0.0;
            for k in 0..half {
                let u_re = re[i + k];
                let u_im = im[i + k];
                let v_re = re[i + k + half] * w_re - im[i + k + half] * w_im;
                let v_im = re[i + k + half] * w_im + im[i + k + half] * w_re;
                re[i + k] = u_re + v_re;
                im[i + k] = u_im + v_im;
                re[i + k + half] = u_re - v_re;
                im[i + k + half] = u_im - v_im;
                let next_re = w_re * wlen_re - w_im * wlen_im;
                w_im = w_re * wlen_im + w_im * wlen_re;
                w_re = next_re;
            }
            i += len;
        }
        len <<= 1;
    }
}

struct SpectrumPlan {
    fft_size: usize,
    hann: Vec<f64>,
    band_bins: Vec<(usize, usize, f64)>,
    re: Vec<f64>,
    im: Vec<f64>,
    mag: Vec<f64>,
}

impl SpectrumPlan {
    fn new(sample_rate: f64, num_bars: usize, fft_size: usize) -> Self {
        let denom = (fft_size.saturating_sub(1)).max(1) as f64;
        let hann: Vec<f64> = (0..fft_size)
            .map(|i| 0.5 * (1.0 - (2.0 * std::f64::consts::PI * i as f64 / denom).cos()))
            .collect();
        let half = fft_size / 2;
        let low_hz = 50.0_f64;
        let high_hz = (sample_rate * 0.45).min(10_000.0_f64);
        let hz_per_bin = sample_rate / (fft_size as f64);
        let bar_denom = num_bars.max(1) as f64;
        let ratio = high_hz / low_hz;
        let mut band_bins = Vec::with_capacity(num_bars);
        for b in 0..num_bars {
            let f0 = low_hz * ratio.powf(b as f64 / bar_denom);
            let f1 = low_hz * ratio.powf((b + 1) as f64 / bar_denom);
            let bin0 = ((f0 / hz_per_bin).floor() as usize).clamp(1, half.saturating_sub(1));
            let bin1 = ((f1 / hz_per_bin).ceil() as usize).clamp(bin0 + 1, half);
            // Gentle frequency compensation so highs remain visible alongside bass
            let eq = 1.0 + 1.8 * (b as f64 / bar_denom);
            band_bins.push((bin0, bin1, eq));
        }
        Self {
            fft_size,
            hann,
            band_bins,
            re: vec![0.0_f64; fft_size],
            im: vec![0.0_f64; fft_size],
            mag: vec![0.0_f64; half],
        }
    }

    fn compute_into(&mut self, samples: &[f64], out: &mut [f64]) {
        let copy_len = samples.len().min(self.fft_size);
        let offset = samples.len().saturating_sub(copy_len);
        for i in 0..copy_len {
            self.re[i] = samples[offset + i] * self.hann[i];
        }
        if copy_len < self.fft_size {
            self.re[copy_len..].fill(0.0);
        }
        self.im.fill(0.0);
        fft_radix2(&mut self.re, &mut self.im);

        let half = self.fft_size / 2;
        let norm = 2.0 / (self.fft_size as f64);
        for i in 0..half {
            self.mag[i] = (self.re[i] * self.re[i] + self.im[i] * self.im[i]).sqrt() * norm;
        }

        for (&(bin0, bin1, eq), slot) in self.band_bins.iter().zip(out.iter_mut()) {
            let mut peak = 0.0_f64;
            for &m in &self.mag[bin0..bin1] {
                if m > peak {
                    peak = m;
                }
            }
            *slot = peak * eq;
        }
    }
}

#[cfg(test)]
fn compute_bands(samples: &[f64], sample_rate: f64, num_bars: usize, fft_size: usize) -> Vec<f64> {
    let mut plan = SpectrumPlan::new(sample_rate, num_bars, fft_size);
    let mut bands = vec![0.0_f64; num_bars];
    plan.compute_into(samples, &mut bands);
    bands
}

fn parse_cava_config(path: &str, args: &mut SpectrumArgs) {
    let Ok(file) = fs::File::open(path) else {
        return;
    };
    let mut section = String::new();
    for line in BufReader::new(file).lines().map_while(Result::ok) {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') || trimmed.starts_with(';') {
            continue;
        }
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            section = trimmed[1..trimmed.len() - 1].trim().to_ascii_lowercase();
            continue;
        }
        let Some((k, v)) = trimmed.split_once('=') else {
            continue;
        };
        let key = k.trim().to_ascii_lowercase();
        let val = v.trim().trim_matches('\'').trim_matches('"');
        match (section.as_str(), key.as_str()) {
            ("general", "bars") => {
                if let Ok(n) = val.parse::<usize>() {
                    args.bars = n.clamp(2, 512);
                }
            }
            ("general", "framerate") => {
                if let Ok(n) = val.parse::<u32>() {
                    args.framerate = n.clamp(5, 240);
                }
            }
            ("general", "sensitivity") => {
                if let Ok(n) = val.parse::<u32>() {
                    args.sensitivity = n.clamp(1, 2000);
                }
            }
            ("input", "source") if !val.is_empty() => {
                args.source = Some(val.to_string());
            }
            ("output", "channels") => {
                args.stereo = val.eq_ignore_ascii_case("stereo");
            }
            ("output", "ascii_max_range") => {
                if let Ok(n) = val.parse::<u32>() {
                    args.max_range = n.clamp(10, 10000);
                }
            }
            _ => {}
        }
    }
}

fn parse_pw_stream_serial(raw: &str) -> Option<&str> {
    let trimmed = raw.trim();
    let base = trimmed.strip_suffix(".monitor").unwrap_or(trimmed);
    if !base.is_empty() && base.bytes().all(|b| b.is_ascii_digit()) {
        Some(base)
    } else {
        None
    }
}

fn parse_sink_id_for_stream_serial(pactl_sink_inputs: &str, serial: &str) -> Option<String> {
    let needle = format!("object.serial = \"{serial}\"");
    let mut current_index: Option<&str> = None;
    let mut current_sink: Option<String> = None;
    let mut current_matches = false;

    for raw_line in pactl_sink_inputs.lines() {
        let trimmed = raw_line.trim();
        if let Some(rest) = trimmed.strip_prefix("Sink Input #") {
            if (current_matches || current_index == Some(serial)) && current_sink.is_some() {
                return current_sink;
            }
            current_index = rest.split_whitespace().next();
            current_sink = None;
            current_matches = current_index == Some(serial);
            continue;
        }
        if let Some(rest) = trimmed.strip_prefix("Sink:") {
            current_sink = rest.split_whitespace().next().map(str::to_string);
        } else if trimmed == needle {
            current_matches = true;
        }
    }

    if current_matches || current_index == Some(serial) {
        current_sink
    } else {
        None
    }
}

fn pw_stream_serial_exists(serial: &str) -> bool {
    let Ok(out) = Command::new("pactl").args(["list", "sink-inputs"]).output() else {
        return false;
    };
    if !out.status.success() {
        return false;
    }
    let needle = format!("object.serial = \"{serial}\"");
    String::from_utf8_lossy(&out.stdout).contains(&needle)
}

fn pulse_source_exists(name: &str) -> Option<bool> {
    let out = Command::new("pactl")
        .env("LC_ALL", "C")
        .args(["list", "short", "sources"])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let found = String::from_utf8_lossy(&out.stdout)
        .lines()
        .any(|line| line.split_whitespace().nth(1) == Some(name));
    Some(found)
}

fn pw_stream_sink_monitor(serial: &str) -> Option<String> {
    let sink_inputs = Command::new("pactl")
        .env("LC_ALL", "C")
        .args(["list", "sink-inputs"])
        .output()
        .ok()?;
    if !sink_inputs.status.success() {
        return None;
    }
    let sink_id =
        parse_sink_id_for_stream_serial(&String::from_utf8_lossy(&sink_inputs.stdout), serial)?;
    let sinks = Command::new("pactl")
        .env("LC_ALL", "C")
        .args(["list", "short", "sinks"])
        .output()
        .ok()?;
    if !sinks.status.success() {
        return None;
    }
    let sinks_text = String::from_utf8_lossy(&sinks.stdout);
    let sink_name = sinks_text.lines().find_map(|line| {
        let mut cols = line.split_whitespace();
        let id = cols.next()?;
        let name = cols.next()?;
        (id == sink_id).then(|| name.to_string())
    })?;
    let monitor = format!("{sink_name}.monitor");
    if pulse_source_exists(&monitor) == Some(false) {
        None
    } else {
        Some(monitor)
    }
}

fn resolve_default_monitor() -> String {
    if let Ok(out) = Command::new("pactl")
        .env("LC_ALL", "C")
        .arg("get-default-sink")
        .output()
        && out.status.success()
    {
        let sink = String::from_utf8_lossy(&out.stdout).trim().to_string();
        if !sink.is_empty() {
            return format!("{sink}.monitor");
        }
    }
    if let Ok(out) = Command::new("pactl")
        .env("LC_ALL", "C")
        .args(["list", "short", "sources"])
        .output()
        && out.status.success()
    {
        for line in String::from_utf8_lossy(&out.stdout).lines() {
            if let Some(src) = line.split_whitespace().nth(1)
                && src.ends_with(".monitor")
            {
                return src.to_string();
            }
        }
    }
    "@DEFAULT_MONITOR@".to_string()
}

fn build_zero_spectrum_line(bars: usize) -> String {
    let mut out = String::with_capacity(bars * 2 + 1);
    for _ in 0..bars {
        out.push_str("0;");
    }
    out.push('\n');
    out
}

fn update_silent_samples(
    silent_samples: usize,
    pcm: &[u8],
    sample_frames: usize,
    fft_size: usize,
) -> usize {
    if pcm.iter().all(|&b| b == 0) {
        silent_samples.saturating_add(sample_frames).min(fft_size)
    } else {
        0
    }
}

fn can_bypass_silent_spectrum(silent_samples: usize, fft_size: usize, smoothed: &[f64]) -> bool {
    silent_samples >= fft_size && smoothed.iter().all(|&v| v == 0.0)
}

fn effective_sensitivity_gains(sensitivity: f64) -> (f64, f64) {
    let eff = sensitivity.powf(0.78);
    let base_gain = 18.0_f64 * eff;
    let max_gain = (80.0_f64 * sensitivity.powf(0.70)).min(240.0);
    (base_gain, max_gain)
}

fn update_spectrum_agc(agc_gain: f64, frame_peak: f64, base_gain: f64, max_gain: f64) -> f64 {
    if frame_peak * agc_gain > 0.95 {
        (0.95 / frame_peak).max(1.0)
    } else if frame_peak > 0.0012 {
        (agc_gain * 1.008).min(max_gain)
    } else if frame_peak <= 0.0006 && agc_gain > base_gain {
        (agc_gain * 0.985).max(base_gain)
    } else {
        agc_gain
    }
}

fn soft_knee_bar(raw_scaled: f64) -> f64 {
    if raw_scaled <= 0.0 {
        return 0.0;
    }
    if raw_scaled <= 0.85 {
        return raw_scaled;
    }
    let excess = raw_scaled - 0.85;
    (0.85 + 0.15 * (excess / (excess + 0.35))).clamp(0.0, 1.0)
}

fn run_spectrum(mut args: SpectrumArgs) -> Result<i32> {
    if let Some(cfg_path) = args.config.clone() {
        parse_cava_config(&cfg_path, &mut args);
    }

    let rate = 44_100u32;
    let channels: u8 = if args.stereo { 2 } else { 1 };
    let fps = args.framerate.clamp(10, 165);
    let bars = args.bars.clamp(2, 512);
    let max_range = args.max_range as f64;
    let sensitivity = (args.sensitivity as f64 / 100.0).max(0.05);

    let raw_source = args.source.as_deref().map(str::trim);

    let stdout = io::stdout();
    let mut out = io::BufWriter::new(stdout.lock());

    // Silent placeholder mode when config explicitly requests __alis_no_music__
    if raw_source == Some("__alis_no_music__") {
        let zero_line = build_zero_spectrum_line(bars);
        let frame_dur = Duration::from_secs_f64(1.0 / fps as f64);
        while !STOP_REQUESTED.load(Ordering::SeqCst) {
            if out.write_all(zero_line.as_bytes()).is_err() || out.flush().is_err() {
                break;
            }
            std::thread::sleep(frame_dur);
        }
        return Ok(0);
    }

    let frames_per_read = ((rate / fps) as usize).max(256);
    let bytes_per_read = frames_per_read * (channels as usize) * 2;

    // PipeWire stream serials (e.g. "691.monitor" from `accel cava-config`) are
    // not valid PulseAudio source names — passing them to `pa_simple_new` makes
    // pipewire-pulse silently fall back to the default microphone. Prefer the
    // owning sink's `.monitor` source via libpulse-simple, then `pw-cat`, and
    // finally the default output monitor source.
    let (mut capture, mut tried_default_fallback) =
        if let Some(serial) = raw_source.and_then(parse_pw_stream_serial) {
            if let Some(sink_monitor) = pw_stream_sink_monitor(serial)
                && let Ok(cap) = AudioCapture::open(
                    Some(&sink_monitor),
                    rate,
                    channels,
                    bytes_per_read as u32,
                    true,
                    SPECTRUM_IDENTITY,
                )
            {
                (cap, false)
            } else if pw_stream_serial_exists(serial)
                && let Ok(cap) = AudioCapture::open_pw_stream_target(serial, rate, channels, true)
            {
                (cap, false)
            } else {
                let monitor = resolve_default_monitor();
                (
                    AudioCapture::open(
                        Some(&monitor),
                        rate,
                        channels,
                        bytes_per_read as u32,
                        true,
                        SPECTRUM_IDENTITY,
                    )?,
                    true,
                )
            }
        } else {
            let (resolved, is_default) = match raw_source {
                None | Some("") | Some("auto") | Some("@DEFAULT_MONITOR@") => {
                    (resolve_default_monitor(), true)
                }
                Some(other) => {
                    // Guard against passing an unknown node name to pa_simple_new (which
                    // would silently attach to the microphone on pipewire-pulse).
                    if pulse_source_exists(other) == Some(false) {
                        (resolve_default_monitor(), true)
                    } else {
                        (other.to_string(), false)
                    }
                }
            };
            match AudioCapture::open(
                Some(&resolved),
                rate,
                channels,
                bytes_per_read as u32,
                true,
                SPECTRUM_IDENTITY,
            ) {
                Ok(cap) => (cap, is_default),
                Err(_) if !is_default => {
                    let monitor = resolve_default_monitor();
                    (
                        AudioCapture::open(
                            Some(&monitor),
                            rate,
                            channels,
                            bytes_per_read as u32,
                            true,
                            SPECTRUM_IDENTITY,
                        )?,
                        true,
                    )
                }
                Err(err) => return Err(err),
            }
        };

    let fft_size = 2048usize;
    let mut ring_l = vec![0.0_f64; fft_size];
    let mut ring_r = vec![0.0_f64; fft_size];
    let mut pcm = vec![0u8; bytes_per_read];
    let mut smoothed = vec![0.0_f64; bars];
    let mut raw_bars = vec![0.0_f64; bars];
    let half_bars = bars / 2;
    let mut plan_l = SpectrumPlan::new(
        rate as f64,
        if args.stereo { half_bars } else { bars },
        fft_size,
    );
    let mut plan_r = if args.stereo {
        Some(SpectrumPlan::new(rate as f64, bars - half_bars, fft_size))
    } else {
        None
    };
    let (base_gain, max_agc_gain) = effective_sensitivity_gains(sensitivity);
    let mut agc_gain = base_gain;
    let mut line_buf = String::with_capacity(bars * 5);
    let zero_line = build_zero_spectrum_line(bars);
    let mut silent_samples = 0usize;
    let mut got_frame = false;
    let mut last_silent_emit: Option<Instant> = None;
    let silent_heartbeat = Duration::from_millis(1000);
    let mut last_emitted_line = String::new();
    let mut last_emit_time: Option<Instant> = None;
    let identical_heartbeat = Duration::from_millis(250);

    while !STOP_REQUESTED.load(Ordering::SeqCst) {
        if capture.read_exact(&mut pcm).is_err() {
            if !got_frame && !tried_default_fallback {
                tried_default_fallback = true;
                let monitor = resolve_default_monitor();
                if let Ok(fallback) = AudioCapture::open(
                    Some(&monitor),
                    rate,
                    channels,
                    bytes_per_read as u32,
                    true,
                    SPECTRUM_IDENTITY,
                ) {
                    capture = fallback;
                    continue;
                }
            }
            break;
        }
        got_frame = true;
        let sample_frames = pcm.len() / (2 * channels as usize);
        silent_samples = update_silent_samples(silent_samples, &pcm, sample_frames, fft_size);
        if can_bypass_silent_spectrum(silent_samples, fft_size, &smoothed) {
            // Emit one immediate zero line on entering silence, then throttle
            // silent keepalives to 1 Hz (well under CavaService's 2400 ms watchdog)
            // instead of waking QML at 30-60 Hz while audio is silent.
            let now = Instant::now();
            let should_emit = match last_silent_emit {
                None => true,
                Some(prev) => now.saturating_duration_since(prev) >= silent_heartbeat,
            };
            if should_emit {
                if out.write_all(zero_line.as_bytes()).is_err() || out.flush().is_err() {
                    break;
                }
                last_silent_emit = Some(now);
                last_emitted_line.clear();
                last_emit_time = None;
            }
            continue;
        }
        last_silent_emit = None;
        let shift = sample_frames.min(fft_size);
        ring_l.copy_within(shift.., 0);
        if args.stereo {
            ring_r.copy_within(shift.., 0);
            for i in 0..shift {
                let off = (sample_frames - shift + i) * 4;
                let sl = i16::from_le_bytes([pcm[off], pcm[off + 1]]) as f64 / 32768.0;
                let sr = i16::from_le_bytes([pcm[off + 2], pcm[off + 3]]) as f64 / 32768.0;
                ring_l[fft_size - shift + i] = sl;
                ring_r[fft_size - shift + i] = sr;
            }
        } else {
            for i in 0..shift {
                let off = (sample_frames - shift + i) * 2;
                let s = i16::from_le_bytes([pcm[off], pcm[off + 1]]) as f64 / 32768.0;
                ring_l[fft_size - shift + i] = s;
            }
        }

        if args.stereo {
            plan_l.compute_into(&ring_l, &mut raw_bars[..half_bars]);
            raw_bars[..half_bars].reverse();
            if let Some(plan_right) = plan_r.as_mut() {
                plan_right.compute_into(&ring_r, &mut raw_bars[half_bars..]);
            }
        } else {
            plan_l.compute_into(&ring_l, &mut raw_bars);
        }

        let frame_peak = raw_bars.iter().copied().fold(0.0_f64, f64::max);
        agc_gain = update_spectrum_agc(agc_gain, frame_peak, base_gain, max_agc_gain);

        line_buf.clear();
        for i in 0..bars {
            let scaled = soft_knee_bar((raw_bars[i] * agc_gain).max(0.0));
            // Fast attack, smooth gravity decay
            let prev = smoothed[i];
            let next = if scaled >= prev {
                prev + (scaled - prev) * 0.65
            } else {
                prev * 0.78 + scaled * 0.22
            };
            smoothed[i] = if next < 0.002 { 0.0 } else { next };
            let int_val = (smoothed[i] * max_range).round().clamp(0.0, max_range) as u32;
            use std::fmt::Write as _;
            let _ = write!(&mut line_buf, "{int_val};");
        }
        line_buf.push('\n');
        let now = Instant::now();
        let skip_dup = line_buf == last_emitted_line
            && last_emit_time
                .map(|prev| now.saturating_duration_since(prev) < identical_heartbeat)
                .unwrap_or(false);
        if !skip_dup {
            if out.write_all(line_buf.as_bytes()).is_err() || out.flush().is_err() {
                break;
            }
            last_emitted_line.clear();
            last_emitted_line.push_str(&line_buf);
            last_emit_time = Some(now);
        }
    }

    Ok(0)
}

const MIC_FLOOR_DB: f64 = -54.0;
const MIC_HOLD_MS: u64 = 550;
const MIC_DECAY_PER_SEC: f64 = 0.55;

fn amplitude_to_norm(amp: f64) -> f64 {
    if amp <= 1e-6 {
        return 0.0;
    }
    let db = 20.0 * amp.log10();
    if db <= MIC_FLOOR_DB {
        return 0.0;
    }
    ((db - MIC_FLOOR_DB) / (-MIC_FLOOR_DB)).clamp(0.0, 1.0)
}

/// Computes normalized (instant_level, instant_peak) over s16le PCM matching mic-level-meter.py.
fn compute_mic_frame_metrics(pcm: &[u8]) -> (f64, f64) {
    let samples = pcm.len() / 2;
    if samples == 0 {
        return (0.0, 0.0);
    }
    let mut sum_sq = 0.0_f64;
    let mut sample_peak = 0.0_f64;
    for chunk in pcm.chunks_exact(2) {
        let s = (i16::from_le_bytes([chunk[0], chunk[1]]) as f64).abs() / 32768.0;
        sample_peak = sample_peak.max(s);
        sum_sq += s * s;
    }
    let rms = (sum_sq / samples as f64).sqrt();
    let rms_norm = amplitude_to_norm(rms);
    let peak_norm = amplitude_to_norm(sample_peak);
    let instant = (0.70 * rms_norm + 0.30 * peak_norm).clamp(0.0, 1.0);
    (instant, peak_norm)
}

#[derive(Default)]
struct MicMeterState {
    smooth_level: f64,
    peak: f64,
    last_peak_ms: u64,
}

impl MicMeterState {
    fn step(&mut self, pcm: &[u8], dt_secs: f64, now_ms: u64) -> (f64, f64) {
        let (instant, peak_norm) = compute_mic_frame_metrics(pcm);
        self.smooth_level = if instant >= self.smooth_level {
            self.smooth_level * 0.45 + instant * 0.55
        } else {
            self.smooth_level * 0.78 + instant * 0.22
        };
        if self.smooth_level < 0.005 {
            self.smooth_level = 0.0;
        }

        let peak_candidate = peak_norm.max(self.smooth_level);
        if peak_candidate >= self.peak {
            self.peak = peak_candidate.min(1.0);
            self.last_peak_ms = now_ms;
        } else if now_ms.saturating_sub(self.last_peak_ms) >= MIC_HOLD_MS {
            let decay = MIC_DECAY_PER_SEC * dt_secs.clamp(0.005, 0.25);
            self.peak = (self.peak - decay).max(self.smooth_level);
        }
        if self.peak < 0.005 {
            self.peak = 0.0;
        }
        (self.smooth_level, self.peak)
    }
}

fn run_mic_meter(args: MicMeterArgs) -> Result<i32> {
    let rate = 16_000u32;
    let fps = args.fps.clamp(5, 60);
    let source = args.source.as_deref().unwrap_or("@DEFAULT_SOURCE@");
    let frames_per_read = ((rate / fps) as usize).max(160);
    let bytes_per_read = frames_per_read * 2;
    let mut capture = AudioCapture::open(
        Some(source),
        rate,
        1,
        bytes_per_read as u32,
        false,
        MIC_METER_IDENTITY,
    )?;

    let mut pcm = vec![0u8; bytes_per_read];
    let mut state = MicMeterState::default();
    let start = Instant::now();
    let mut last_frame = start;
    let stdout = io::stdout();
    let mut out = io::BufWriter::new(stdout.lock());

    while !STOP_REQUESTED.load(Ordering::SeqCst) {
        if capture.read_exact(&mut pcm).is_err() {
            break;
        }
        let now = Instant::now();
        let dt_secs = now.duration_since(last_frame).as_secs_f64();
        let now_ms = now.duration_since(start).as_millis() as u64;
        last_frame = now;

        let (smooth_level, peak) = state.step(&pcm, dt_secs, now_ms);
        if writeln!(out, "{smooth_level:.4} {peak:.4}").is_err() || out.flush().is_err() {
            break;
        }
    }
    Ok(0)
}

fn proc_has_exact_comm(proc_root: &Path, target: &str) -> bool {
    let Ok(entries) = fs::read_dir(proc_root) else {
        return false;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name_str) = name.to_str() else {
            continue;
        };
        if name_str.is_empty() || !name_str.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let proc_dir = entry.path();
        let Ok(comm) = fs::read_to_string(proc_dir.join("comm")) else {
            continue;
        };
        if comm.trim_end_matches(['\r', '\n']) != target {
            continue;
        }
        if let Ok(stat_txt) = fs::read_to_string(proc_dir.join("stat"))
            && let Some(rp) = stat_txt.rfind(')')
            && stat_txt[rp + 1..].split_whitespace().next() == Some("Z")
        {
            continue;
        }
        return true;
    }
    false
}

fn easyeffects_socket_path(runtime_dir: Option<&Path>) -> Option<PathBuf> {
    let dir = runtime_dir.filter(|p| !p.as_os_str().is_empty())?;
    let candidates = [
        dir.join("EasyEffectsServer"),
        dir.join(".flatpak/com.github.wwmm.easyeffects/xdg-run/EasyEffectsServer"),
        dir.join(".flatpak/com.github.wwmm.easyeffects/tmp/EasyEffectsServer"),
        dir.join("app/com.github.wwmm.easyeffects/EasyEffectsServer"),
    ];
    candidates.into_iter().find(|p| p.exists())
}

fn easyeffects_status_with(proc_root: &Path, runtime_dir: Option<&Path>) -> i32 {
    if !proc_has_exact_comm(proc_root, "easyeffects") {
        return 1;
    }
    let Some(sock_path) = easyeffects_socket_path(runtime_dir) else {
        return 1;
    };
    let Ok(mut stream) = UnixStream::connect(&sock_path) else {
        return 1;
    };
    let timeout = Some(Duration::from_millis(500));
    let _ = stream.set_read_timeout(timeout);
    let _ = stream.set_write_timeout(timeout);
    if stream.write_all(b"get_global_bypass\n").is_err() {
        return 1;
    }
    let _ = stream.flush();
    let mut buf = [0u8; 64];
    match stream.read(&mut buf) {
        Ok(n) if n > 0 => {
            if String::from_utf8_lossy(&buf[..n]).trim() == "1" {
                1
            } else {
                0
            }
        }
        _ => 1,
    }
}

fn easyeffects_unbypass_with(runtime_dir: Option<&Path>) -> i32 {
    if let Some(sock_path) = easyeffects_socket_path(runtime_dir)
        && let Ok(mut stream) = UnixStream::connect(&sock_path)
    {
        let timeout = Some(Duration::from_millis(500));
        let _ = stream.set_read_timeout(timeout);
        let _ = stream.set_write_timeout(timeout);
        let _ = stream.write_all(b"global_bypass:0\n");
        let _ = stream.flush();
    }
    0
}

fn runtime_dir_from_env() -> Option<PathBuf> {
    std::env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
}

pub fn run(command: AudioCommand) -> Result<i32> {
    match command {
        AudioCommand::EasyeffectsStatus => {
            let runtime = runtime_dir_from_env();
            return Ok(easyeffects_status_with(
                Path::new("/proc"),
                runtime.as_deref(),
            ));
        }
        AudioCommand::EasyeffectsUnbypass => {
            let runtime = runtime_dir_from_env();
            return Ok(easyeffects_unbypass_with(runtime.as_deref()));
        }
        _ => {}
    }
    STOP_REQUESTED.store(false, Ordering::SeqCst);
    unsafe {
        libc::signal(
            libc::SIGTERM,
            handle_signal as *const () as libc::sighandler_t,
        );
        libc::signal(
            libc::SIGINT,
            handle_signal as *const () as libc::sighandler_t,
        );
    }
    match command {
        AudioCommand::Spectrum(args) => run_spectrum(args),
        AudioCommand::MicMeter(args) => run_mic_meter(args),
        AudioCommand::EasyeffectsStatus | AudioCommand::EasyeffectsUnbypass => unreachable!(),
    }
}

#[cfg(test)]
mod tests {
    use super::{
        AudioCapture, MIC_HOLD_MS, MIC_METER_IDENTITY, MicMeterState, SpectrumPlan,
        build_zero_spectrum_line, can_bypass_silent_spectrum, compute_bands,
        compute_mic_frame_metrics, easyeffects_status_with, easyeffects_unbypass_with,
        effective_sensitivity_gains, fft_radix2, parse_pw_stream_serial,
        parse_sink_id_for_stream_serial, proc_has_exact_comm, soft_knee_bar,
        update_silent_samples, update_spectrum_agc,
    };
    use std::io::{BufRead, BufReader, Write};
    use std::os::unix::net::UnixListener;
    use std::path::PathBuf;
    use std::thread;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn fft_detects_pure_sine_wave_bin() {
        let n = 1024usize;
        let sr = 44100.0;
        let freq = 1000.0;
        let mut samples = vec![0.0_f64; n];
        for (i, s) in samples.iter_mut().enumerate() {
            *s = (2.0 * std::f64::consts::PI * freq * i as f64 / sr).sin();
        }
        let mut re = samples.clone();
        let mut im = vec![0.0_f64; n];
        fft_radix2(&mut re, &mut im);
        let peak_bin = (1..n / 2)
            .max_by(|&a, &b| {
                let ma = re[a] * re[a] + im[a] * im[a];
                let mb = re[b] * re[b] + im[b] * im[b];
                ma.total_cmp(&mb)
            })
            .unwrap();
        let expected_bin = (freq * n as f64 / sr).round() as usize;
        assert!((peak_bin as i32 - expected_bin as i32).abs() <= 1);

        let bands = compute_bands(&samples, sr, 32, n);
        assert_eq!(bands.len(), 32);
        assert!(bands.iter().copied().fold(0.0_f64, f64::max) > 0.2);

        // Reusing SpectrumPlan across consecutive frames must reset scratch buffers cleanly.
        let mut plan = SpectrumPlan::new(sr, 32, n);
        let mut out_a = vec![0.0_f64; 32];
        let mut out_b = vec![0.0_f64; 32];
        let silence = vec![0.0_f64; n];
        plan.compute_into(&samples, &mut out_a);
        plan.compute_into(&silence, &mut out_b);
        assert_eq!(out_a, bands);
        assert!(out_b.iter().all(|&v| v == 0.0));
        plan.compute_into(&samples, &mut out_b);
        assert_eq!(out_b, bands);
    }

    #[test]
    fn pw_cat_record_args_use_short_properties_flag() {
        let with_sink = AudioCapture::build_pw_cat_record_args(Some("691"), 44100, 2, true, None);
        assert!(!with_sink.iter().any(|arg| arg == "--stream-properties"));
        let prop_idx = with_sink.iter().position(|arg| arg == "-P").unwrap();
        assert_eq!(with_sink[prop_idx + 1], "stream.capture.sink=true");
        let target_idx = with_sink.iter().position(|arg| arg == "--target").unwrap();
        assert_eq!(with_sink[target_idx + 1], "691");
        assert_eq!(with_sink.last().map(String::as_str), Some("-"));

        let without_sink =
            AudioCapture::build_pw_cat_record_args(Some("@DEFAULT_MONITOR@"), 16000, 1, false, None);
        assert!(
            !without_sink
                .iter()
                .any(|arg| arg == "-P" || arg == "--target")
        );
        assert_eq!(without_sink.last().map(String::as_str), Some("-"));

        let with_mic_identity = AudioCapture::build_pw_cat_record_args(
            Some("@DEFAULT_SOURCE@"),
            16000,
            1,
            false,
            Some(MIC_METER_IDENTITY),
        );
        assert!(!with_mic_identity.iter().any(|arg| arg == "--target"));
        let id_prop_idx = with_mic_identity.iter().position(|arg| arg == "-P").unwrap();
        assert!(with_mic_identity[id_prop_idx + 1].contains("node.name = \"alis-mic-meter\""));
        assert!(with_mic_identity[id_prop_idx + 1].contains("application.name = \"alis-mic-meter\""));
        assert!(with_mic_identity[id_prop_idx + 1].contains("media.name = \"Alis Mic Meter\""));
    }

    fn samples_to_s16le(samples: &[i16]) -> Vec<u8> {
        let mut out = Vec::with_capacity(samples.len() * 2);
        for &s in samples {
            out.extend_from_slice(&s.to_le_bytes());
        }
        out
    }

    #[test]
    fn mic_meter_dsp_tracks_silence_transients_and_fps_independent_decay() {
        let silence = samples_to_s16le(&[0; 320]);
        assert_eq!(compute_mic_frame_metrics(&[]), (0.0, 0.0));
        assert_eq!(compute_mic_frame_metrics(&silence), (0.0, 0.0));

        let mut state = MicMeterState::default();
        assert_eq!(state.step(&silence, 1.0 / 30.0, 33), (0.0, 0.0));

        // Single-sample full-scale transient spike must trigger peak > 0.90.
        let mut spike_samples = vec![0i16; 320];
        spike_samples[0] = i16::MIN;
        let spike_pcm = samples_to_s16le(&spike_samples);
        let (inst_lvl, inst_pk) = compute_mic_frame_metrics(&spike_pcm);
        assert!(inst_pk > 0.99, "expected full-scale peak_norm > 0.99, got {inst_pk}");
        assert!(inst_lvl < inst_pk);
        let (_, stepped_pk) = state.step(&spike_pcm, 1.0 / 30.0, 66);
        assert!(stepped_pk > 0.90, "expected stepped transient peak > 0.90, got {stepped_pk}");

        // Steady -18 dBFS amplitude (~0.12589 * 32768 = 4125) -> (54 - 18)/54 = 0.6667.
        let tone_pcm = samples_to_s16le(&[4125, -4125].repeat(160));
        let (tone_lvl, tone_pk) = compute_mic_frame_metrics(&tone_pcm);
        assert!((tone_lvl - (2.0 / 3.0)).abs() < 0.02, "tone_lvl={tone_lvl}");
        assert!((tone_pk - (2.0 / 3.0)).abs() < 0.02, "tone_pk={tone_pk}");

        // Hold for < 550 ms, then FPS-independent decay at 0.55/sec (20fps vs 60fps parity).
        let mut st20 = MicMeterState::default();
        let mut st60 = MicMeterState::default();
        let burst = samples_to_s16le(&[16384, -16384].repeat(160));
        let (_, p20_0) = st20.step(&burst, 0.05, 0);
        let (_, p60_0) = st60.step(&burst, 1.0 / 60.0, 0);
        assert!((p20_0 - p60_0).abs() < 1e-6);

        // Within 500ms hold window, peak stays pinned.
        for ms in (50..=500).step_by(50) {
            let (_, pk) = st20.step(&silence, 0.05, ms as u64);
            assert!((pk - p20_0).abs() < 1e-9, "decayed early at {ms}ms: {pk}");
        }
        for i in 1..=30 {
            let ms = ((i as f64) * (1000.0 / 60.0)).round() as u64;
            let (_, pk) = st60.step(&silence, 1.0 / 60.0, ms);
            if ms < MIC_HOLD_MS {
                assert!((pk - p60_0).abs() < 1e-9, "decayed early at {ms}ms: {pk}");
            }
        }

        // Advance both to 1050ms (~0.5s after hold window) -> decayed peak agrees closely.
        let mut pk20_end = p20_0;
        for step_idx in 1..=11 {
            let ms = 500 + step_idx * 50;
            let (_, pk) = st20.step(&silence, 0.05, ms as u64);
            pk20_end = pk;
        }
        let mut pk60_end = p60_0;
        for step_idx in 31..=63 {
            let ms = ((step_idx as f64) * (1000.0 / 60.0)).round() as u64;
            let (_, pk) = st60.step(&silence, 1.0 / 60.0, ms);
            pk60_end = pk;
        }
        assert!(pk20_end < p20_0 - 0.15);
        assert!(
            (pk20_end - pk60_end).abs() < 0.02,
            "FPS-dependent decay mismatch: 20fps={pk20_end} vs 60fps={pk60_end}"
        );

        // Long silence snaps both level and peak cleanly to 0.0.
        let mut final_pair = (1.0, 1.0);
        for step_idx in 0..80 {
            final_pair = st20.step(&silence, 0.05, 1100 + step_idx * 50);
        }
        assert_eq!(final_pair, (0.0, 0.0));
    }

    #[test]
    fn parse_sink_id_for_stream_serial_extracts_sink() {
        let fixture = "\
Sink Input #691
\tDriver: PipeWire
\tSink: 33
\tProperties:
\t\tapplication.name = \"Zen\"
\t\tobject.serial = \"691\"

Sink Input #1799
\tDriver: PipeWire
\tSink: 84
\tProperties:
\t\tobject.serial = \"1799\"
";
        assert_eq!(
            parse_sink_id_for_stream_serial(fixture, "691").as_deref(),
            Some("33")
        );
        assert_eq!(
            parse_sink_id_for_stream_serial(fixture, "1799").as_deref(),
            Some("84")
        );
        assert_eq!(parse_sink_id_for_stream_serial(fixture, "9999"), None);
        assert_eq!(parse_pw_stream_serial("691.monitor"), Some("691"));
        assert_eq!(parse_pw_stream_serial("easyeffects_sink.monitor"), None);
    }

    fn temp_fixture_dir(label: &str) -> PathBuf {
        let nonce = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "alis-audio-ee-{label}-{}-{nonce}",
            std::process::id()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn easyeffects_status_and_unbypass_match_proc_and_socket_contract() {
        let root = temp_fixture_dir("contract");
        let proc_dir = root.join("proc");
        let run_dir = root.join("run");
        std::fs::create_dir_all(&proc_dir).unwrap();
        std::fs::create_dir_all(&run_dir).unwrap();

        // 1. No easyeffects process -> exit 1
        assert!(!proc_has_exact_comm(&proc_dir, "easyeffects"));
        assert_eq!(easyeffects_status_with(&proc_dir, Some(&run_dir)), 1);

        // 2. Non-exact prefix process or zombie easyeffects -> ignored (exit 1)
        std::fs::create_dir_all(proc_dir.join("100")).unwrap();
        std::fs::write(proc_dir.join("100/comm"), "easyeffects-gui\n").unwrap();
        std::fs::create_dir_all(proc_dir.join("101")).unwrap();
        std::fs::write(proc_dir.join("101/comm"), "easyeffects\n").unwrap();
        std::fs::write(proc_dir.join("101/stat"), "101 (easyeffects) Z 1 1 1\n").unwrap();
        assert!(!proc_has_exact_comm(&proc_dir, "easyeffects"));
        assert_eq!(easyeffects_status_with(&proc_dir, Some(&run_dir)), 1);

        // 3. Running easyeffects without socket -> exit 1 (EE 7.x / unready server cannot serve equalizer)
        std::fs::create_dir_all(proc_dir.join("200")).unwrap();
        std::fs::write(proc_dir.join("200/comm"), "easyeffects\n").unwrap();
        std::fs::write(proc_dir.join("200/stat"), "200 (easyeffects) S 1 1 1\n").unwrap();
        assert!(proc_has_exact_comm(&proc_dir, "easyeffects"));
        assert_eq!(easyeffects_status_with(&proc_dir, Some(&run_dir)), 1);

        // 4. Socket reporting bypass=1 -> exit 1; bypass=0 -> exit 0; unbypass sends global_bypass:0
        let sock_path = run_dir.join("EasyEffectsServer");
        let listener = UnixListener::bind(&sock_path).unwrap();
        let srv = thread::spawn(move || {
            let mut seen = Vec::new();
            for reply in [Some("1\n"), Some("0\n"), None] {
                let (mut stream, _) = listener.accept().unwrap();
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                seen.push(line);
                if let Some(resp) = reply {
                    stream.write_all(resp.as_bytes()).unwrap();
                    stream.flush().unwrap();
                }
            }
            seen
        });

        assert_eq!(easyeffects_status_with(&proc_dir, Some(&run_dir)), 1);
        assert_eq!(easyeffects_status_with(&proc_dir, Some(&run_dir)), 0);
        assert_eq!(easyeffects_unbypass_with(Some(&run_dir)), 0);
        let seen = srv.join().unwrap();
        assert_eq!(
            seen,
            vec![
                "get_global_bypass\n",
                "get_global_bypass\n",
                "global_bypass:0\n"
            ]
        );

        // 5. Stale/unconnected socket -> exit 1 for status, fail-soft 0 for unbypass
        assert_eq!(easyeffects_status_with(&proc_dir, Some(&run_dir)), 1);
        assert_eq!(easyeffects_unbypass_with(Some(&run_dir)), 0);

        // 6. Flatpak EasyEffectsServer path is discovered when native socket is absent
        // (keep root short so Unix socket path stays below Linux SUN_LEN = 108 bytes).
        let _ = std::fs::remove_file(&sock_path);
        let fp_run_dir = PathBuf::from(format!("/tmp/alis-ee-fp-{}", std::process::id()));
        let fp_sock =
            fp_run_dir.join(".flatpak/com.github.wwmm.easyeffects/xdg-run/EasyEffectsServer");
        std::fs::create_dir_all(fp_sock.parent().unwrap()).unwrap();
        let fp_listener = UnixListener::bind(&fp_sock).unwrap();
        let fp_srv = thread::spawn(move || {
            let (mut stream, _) = fp_listener.accept().unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut line = String::new();
            reader.read_line(&mut line).unwrap();
            stream.write_all(b"0\n").unwrap();
            stream.flush().unwrap();
            line
        });
        assert_eq!(easyeffects_status_with(&proc_dir, Some(&fp_run_dir)), 0);
        assert_eq!(fp_srv.join().unwrap(), "get_global_bypass\n");
        let _ = std::fs::remove_dir_all(&fp_run_dir);

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn silent_spectrum_bypass_waits_for_full_ring_and_zero_decay() {
        let fft_size = 2048usize;
        let zero_pcm = vec![0u8; 1024 * 4];
        let nonzero_pcm = {
            let mut v = vec![0u8; 1024 * 4];
            v[16] = 1;
            v
        };
        let mut smoothed = vec![0.15_f64, 0.0];

        let mut silent = update_silent_samples(0, &zero_pcm, 1024, fft_size);
        assert_eq!(silent, 1024);
        assert!(!can_bypass_silent_spectrum(silent, fft_size, &smoothed));

        silent = update_silent_samples(silent, &zero_pcm, 1024, fft_size);
        assert_eq!(silent, fft_size);
        // Trailing decayed bar values must still finish decaying before bypassing FFT.
        assert!(!can_bypass_silent_spectrum(silent, fft_size, &smoothed));

        smoothed[0] = 0.0;
        assert!(can_bypass_silent_spectrum(silent, fft_size, &smoothed));

        // Any non-zero PCM sample resets silent accumulation immediately.
        silent = update_silent_samples(silent, &nonzero_pcm, 1024, fft_size);
        assert_eq!(silent, 0);
        assert!(!can_bypass_silent_spectrum(silent, fft_size, &smoothed));
        assert_eq!(build_zero_spectrum_line(4), "0;0;0;0;\n");
    }

    #[test]
    fn high_sensitivity_agc_and_soft_knee_prevent_noise_saturation() {
        let (base_1x, max_1x) = effective_sensitivity_gains(1.0);
        assert!((base_1x - 18.0).abs() < 1e-9);
        assert!((max_1x - 80.0).abs() < 1e-9);

        let (base_5x, max_5x) = effective_sensitivity_gains(5.0);
        assert!(base_5x > 50.0 && base_5x < 75.0);
        assert!((max_5x - 240.0).abs() < 1e-9);

        // Low-level quantization/dither noise must not pump AGC gain upward,
        // and idle passages relax pumped gain smoothly back toward baseline.
        let stationary = update_spectrum_agc(120.0, 0.0010, base_5x, max_5x);
        assert!((stationary - 120.0).abs() < 1e-9);
        let relaxed = update_spectrum_agc(120.0, 0.0005, base_5x, max_5x);
        assert!(relaxed < 120.0 && relaxed >= base_5x);
        let clamped_peak = update_spectrum_agc(200.0, 0.25, base_5x, max_5x);
        assert!((clamped_peak - (0.95 / 0.25)).abs() < 1e-9);

        // Soft knee preserves linear response <= 0.85 and stays strictly
        // monotone and below 1.0 even on strong overdriven peaks.
        assert!((soft_knee_bar(0.85) - 0.85).abs() < 1e-9);
        let k1 = soft_knee_bar(1.0);
        let k2 = soft_knee_bar(2.5);
        assert!(k1 > 0.85 && k1 < k2 && k2 < 1.0);
    }
}
