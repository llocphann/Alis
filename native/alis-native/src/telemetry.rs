use std::ffi::CString;
use std::fs;
use std::io::{self, ErrorKind, Write};
use std::os::fd::AsRawFd;
use std::path::{Path, PathBuf};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use anyhow::Result;
use clap::Args;
use serde_json::{Value, json};

#[derive(Debug, Args)]
pub struct TelemetryArgs {
    /// Emit a single JSON snapshot and exit.
    #[arg(long)]
    pub once: bool,

    /// Emit periodic JSON snapshots on stdout at this interval in milliseconds.
    #[arg(long, default_value_t = 3000)]
    pub interval_ms: u64,
}

#[derive(Debug, Args)]
pub struct StatsArgs {
    /// Stream batched atomic system telemetry JSON lines, synced to the wall clock when aligned.
    #[arg(long)]
    pub stream: bool,

    /// Emit a single JSON snapshot and exit.
    #[arg(long)]
    pub once: bool,

    /// Initial polling interval in milliseconds (can be updated dynamically via stdin `interval <ms>`).
    #[arg(long, default_value_t = 1000)]
    pub interval_ms: u64,

    /// Include /proc/net/dev RX/TX counters (toggle dynamically via stdin `net 0|1`).
    #[arg(long)]
    pub include_net: bool,

    /// Include sysfs GPU busy & temp counters, respecting hybrid dGPU runtime_status (toggle via stdin `gpu 0|1`).
    #[arg(long, default_value_t = true)]
    pub include_gpu: bool,

    /// Align periodic ticks to the wall-clock second boundary so bar clock and telemetry coalesce into 1 wake/frame.
    #[arg(long)]
    pub sync_second: bool,
}

#[derive(Default, Clone, Copy)]
struct CpuTotals {
    total: u64,
    idle: u64,
}

fn read_cpu_totals() -> Option<CpuTotals> {
    let text = fs::read_to_string("/proc/stat").ok()?;
    let first_line = text.lines().next()?;
    let mut parts = first_line.split_whitespace();
    if parts.next()? != "cpu" {
        return None;
    }
    let user: u64 = parts.next()?.parse().ok()?;
    let nice: u64 = parts.next()?.parse().ok()?;
    let system: u64 = parts.next()?.parse().ok()?;
    let idle_raw: u64 = parts.next()?.parse().ok()?;
    let iowait: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
    let irq: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
    let softirq: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
    let total = user + nice + system + idle_raw + iowait + irq + softirq;
    let idle = idle_raw + iowait;
    Some(CpuTotals { total, idle })
}

fn read_meminfo() -> (u64, u64, u64, u64) {
    let Ok(text) = fs::read_to_string("/proc/meminfo") else {
        return (0, 0, 0, 0);
    };
    let mut mem_total = 0;
    let mut mem_avail = 0;
    let mut swap_total = 0;
    let mut swap_free = 0;
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("MemTotal:") {
            mem_total = rest
                .split_whitespace()
                .next()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
        } else if let Some(rest) = line.strip_prefix("MemAvailable:") {
            mem_avail = rest
                .split_whitespace()
                .next()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
        } else if let Some(rest) = line.strip_prefix("SwapTotal:") {
            swap_total = rest
                .split_whitespace()
                .next()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
        } else if let Some(rest) = line.strip_prefix("SwapFree:") {
            swap_free = rest
                .split_whitespace()
                .next()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
        }
    }
    (mem_total, mem_avail, swap_total, swap_free)
}

fn read_netdev() -> (u64, u64) {
    let Ok(text) = fs::read_to_string("/proc/net/dev") else {
        return (0, 0);
    };
    let mut rx_total = 0u64;
    let mut tx_total = 0u64;
    for line in text.lines().skip(2) {
        let Some((iface, rest)) = line.split_once(':') else {
            continue;
        };
        if iface.trim() == "lo" {
            continue;
        }
        let mut cols = rest.split_whitespace();
        let rx: u64 = cols.next().and_then(|s| s.parse().ok()).unwrap_or(0);
        let tx: u64 = cols.nth(7).and_then(|s| s.parse().ok()).unwrap_or(0);
        rx_total = rx_total.saturating_add(rx);
        tx_total = tx_total.saturating_add(tx);
    }
    (rx_total, tx_total)
}

fn discover_hwmon_paths() -> (Option<PathBuf>, Option<PathBuf>) {
    let mut cpu_temp: Option<PathBuf> = None;
    let mut gpu_temp: Option<PathBuf> = None;
    let Ok(entries) = fs::read_dir("/sys/class/hwmon") else {
        return (None, None);
    };
    for entry in entries.flatten() {
        let dir = entry.path();
        let name = fs::read_to_string(dir.join("name"))
            .unwrap_or_default()
            .trim()
            .to_owned();
        let temp1 = dir.join("temp1_input");
        if !temp1.is_file() {
            continue;
        }
        match name.as_str() {
            "k10temp" | "coretemp" | "zenpower" | "cpu_thermal" | "acpitz"
                if cpu_temp.is_none() || name == "k10temp" || name == "coretemp" =>
            {
                cpu_temp = Some(temp1);
            }
            "amdgpu" | "nouveau" | "i915" | "xe" if gpu_temp.is_none() => {
                gpu_temp = Some(temp1);
            }
            _ => {}
        }
    }
    (cpu_temp, gpu_temp)
}

fn discover_gpu_busy_path() -> Option<PathBuf> {
    let entries = fs::read_dir("/sys/class/drm").ok()?;
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name_str) = name.to_str() else {
            continue;
        };
        if !name_str.starts_with("card") || name_str.contains('-') {
            continue;
        }
        let busy = entry.path().join("device/gpu_busy_percent");
        if busy.is_file() {
            return Some(busy);
        }
    }
    None
}

fn read_temp_celsius(path: Option<&PathBuf>) -> i64 {
    let Some(p) = path else {
        return 0;
    };
    let raw: i64 = fs::read_to_string(p)
        .ok()
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0);
    (raw + 500) / 1000
}

fn read_root_disk_kb() -> (u64, u64) {
    let Ok(c_path) = CString::new("/") else {
        return (1, 0);
    };
    unsafe {
        let mut stat: libc::statvfs = std::mem::zeroed();
        if libc::statvfs(c_path.as_ptr(), &mut stat) == 0 {
            let block_kb = (stat.f_frsize as u64) / 1024;
            let total_kb = (stat.f_blocks as u64).saturating_mul(block_kb).max(1);
            let avail_kb = (stat.f_bavail as u64).saturating_mul(block_kb);
            let used_kb = total_kb.saturating_sub(avail_kb);
            return (total_kb, used_kb);
        }
    }
    (1, 0)
}

fn discover_dgpu_runtime_status_path() -> Option<PathBuf> {
    let entries = fs::read_dir("/sys/class/drm").ok()?;
    let mut cards: Vec<(PathBuf, String)> = Vec::new();
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name_str) = name.to_str() else {
            continue;
        };
        if !name_str.starts_with("card") || name_str.contains('-') {
            continue;
        }
        let dev = entry.path().join("device");
        let vendor = fs::read_to_string(dev.join("vendor"))
            .unwrap_or_default()
            .trim()
            .to_ascii_lowercase();
        if !vendor.is_empty() {
            cards.push((dev, vendor));
        }
    }
    if cards.len() < 2 {
        return None;
    }
    for (dev, vendor) in &cards {
        let boot_vga = fs::read_to_string(dev.join("boot_vga"))
            .unwrap_or_default()
            .trim()
            .to_string();
        if boot_vga == "0" || vendor == "0x10de" {
            let status = dev.join("power/runtime_status");
            if status.is_file() {
                return Some(status);
            }
        }
    }
    None
}

fn dgpu_is_suspended(status_path: Option<&Path>) -> bool {
    let Some(p) = status_path else {
        return false;
    };
    let status = fs::read_to_string(p).unwrap_or_default();
    let trimmed = status.trim();
    trimmed.is_empty() || trimmed == "suspended" || trimmed == "suspending"
}

fn compute_aligned_delay_ms(interval_ms: u64, sync_second: bool) -> u64 {
    let base = interval_ms.clamp(250, 60_000);
    if !sync_second || base % 1000 != 0 {
        return base;
    }
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let rem = base - (now_ms % base);
    if rem < 40 { rem + base } else { rem }
}

pub fn run_stats(args: StatsArgs) -> Result<i32> {
    let (cpu_temp_path, gpu_temp_path) = discover_hwmon_paths();
    let gpu_busy_path = discover_gpu_busy_path();
    let dgpu_status_path = discover_dgpu_runtime_status_path();
    let mut prev_cpu = read_cpu_totals();
    let mut include_net = args.include_net;
    let mut include_gpu = args.include_gpu;
    let mut interval_ms = args.interval_ms.clamp(250, 60_000);
    let sync_second = args.sync_second;

    let emit_sample = |out: &mut io::StdoutLock<'_>,
                           prev_cpu: &mut Option<CpuTotals>,
                           include_net: bool,
                           include_gpu: bool|
     -> Result<bool> {
        let cur_cpu = read_cpu_totals();
        let cpu_usage = match (*prev_cpu, cur_cpu) {
            (Some(p), Some(c)) if c.total > p.total => {
                let total_diff = (c.total - p.total) as f64;
                let idle_diff = c.idle.saturating_sub(p.idle) as f64;
                (1.0 - idle_diff / total_diff).clamp(0.0, 1.0)
            }
            _ => 0.0,
        };
        *prev_cpu = cur_cpu;

        let (mem_total, mem_avail, swap_total, swap_free) = read_meminfo();
        let (rx_bytes, tx_bytes) = if include_net {
            read_netdev()
        } else {
            (0, 0)
        };
        let skip_gpu = !include_gpu || dgpu_is_suspended(dgpu_status_path.as_deref());
        let gpu_usage = if skip_gpu {
            0.0
        } else {
            gpu_busy_path
                .as_ref()
                .and_then(|p| fs::read_to_string(p).ok())
                .and_then(|s| s.trim().parse::<f64>().ok())
                .map(|v| (v / 100.0).clamp(0.0, 1.0))
                .unwrap_or(0.0)
        };
        let gpu_temp = if skip_gpu {
            0
        } else {
            read_temp_celsius(gpu_temp_path.as_ref())
        };
        let payload = json!({
            "memory_total_kb": mem_total,
            "memory_available_kb": mem_avail,
            "swap_total_kb": swap_total,
            "swap_free_kb": swap_free,
            "cpu_usage": cpu_usage,
            "network_rx_bytes": rx_bytes,
            "network_tx_bytes": tx_bytes,
            "cpu_temp_c": read_temp_celsius(cpu_temp_path.as_ref()),
            "gpu_temp_c": gpu_temp,
            "gpu_usage": gpu_usage,
            "gpu_suspended": skip_gpu && include_gpu,
        });
        match writeln!(out, "{}", serde_json::to_string(&payload)?).and_then(|()| out.flush()) {
            Ok(()) => Ok(true),
            Err(err) if err.kind() == ErrorKind::BrokenPipe => Ok(false),
            Err(err) => Err(err.into()),
        }
    };

    let stdout = io::stdout();
    let mut out = stdout.lock();

    if args.once || !args.stream {
        thread::sleep(Duration::from_millis(40));
        let _ = emit_sample(&mut out, &mut prev_cpu, include_net, include_gpu)?;
        return Ok(0);
    }

    // Stream mode: emit an immediate initial baseline snapshot, then sleep aligned to
    // the wall clock while polling stdin for dynamic `interval <ms>` / `net 0|1` / `gpu 0|1` / `poll`.
    let stdin_fd = io::stdin().as_raw_fd();
    let stdin_is_tty = unsafe { libc::isatty(stdin_fd) } != 0;
    let mut stdin_open = !stdin_is_tty;
    let mut stdin_buf = Vec::<u8>::with_capacity(128);

    if !emit_sample(&mut out, &mut prev_cpu, include_net, include_gpu)? {
        return Ok(0);
    }

    loop {
        let delay_ms = compute_aligned_delay_ms(interval_ms, sync_second);
        let deadline = Instant::now() + Duration::from_millis(delay_ms);
        let mut force_poll = false;
        let mut quit = false;

        while Instant::now() < deadline {
            let rem_ms = deadline
                .saturating_duration_since(Instant::now())
                .as_millis()
                .clamp(1, i32::MAX as u128) as i32;
            if !stdin_open {
                thread::sleep(Duration::from_millis(rem_ms as u64));
                break;
            }
            let mut pfd = libc::pollfd {
                fd: stdin_fd,
                events: libc::POLLIN,
                revents: 0,
            };
            let rc = unsafe { libc::poll(&mut pfd, 1, rem_ms) };
            if rc < 0 {
                let err = std::io::Error::last_os_error();
                if err.kind() == ErrorKind::Interrupted {
                    continue;
                }
                return Err(err.into());
            }
            if rc == 0 {
                break;
            }
            if (pfd.revents & libc::POLLIN) != 0 {
                let mut tmp = [0u8; 256];
                let n = unsafe {
                    libc::read(stdin_fd, tmp.as_mut_ptr() as *mut libc::c_void, tmp.len())
                };
                if n < 0 {
                    let err = std::io::Error::last_os_error();
                    if err.kind() == ErrorKind::Interrupted {
                        continue;
                    }
                    quit = true;
                    break;
                }
                if n == 0 {
                    quit = true;
                    break;
                }
                stdin_buf.extend_from_slice(&tmp[..n as usize]);
                while let Some(pos) = stdin_buf.iter().position(|&b| b == b'\n') {
                    let line_bytes: Vec<u8> = stdin_buf.drain(..=pos).collect();
                    let line = String::from_utf8_lossy(&line_bytes).trim().to_string();
                    if line == "quit" || line == "exit" {
                        quit = true;
                        break;
                    }
                    if line == "poll" {
                        force_poll = true;
                    } else if let Some(rest) = line.strip_prefix("interval ")
                        && let Ok(ms) = rest.trim().parse::<u64>()
                    {
                        let next_ms = ms.clamp(250, 60_000);
                        if next_ms < interval_ms {
                            force_poll = true;
                        }
                        interval_ms = next_ms;
                    } else if let Some(rest) = line.strip_prefix("net ") {
                        include_net = matches!(rest.trim(), "1" | "true" | "on");
                    } else if let Some(rest) = line.strip_prefix("gpu ") {
                        include_gpu = matches!(rest.trim(), "1" | "true" | "on");
                    }
                }
                if quit || force_poll {
                    break;
                }
            } else if (pfd.revents & (libc::POLLHUP | libc::POLLERR | libc::POLLNVAL)) != 0 {
                stdin_open = false;
                quit = true;
                break;
            }
        }
        if quit {
            break;
        }
        if !emit_sample(&mut out, &mut prev_cpu, include_net, include_gpu)? {
            break;
        }
    }

    Ok(0)
}

pub fn run(args: TelemetryArgs) -> Result<Value> {
    let (cpu_temp_path, gpu_temp_path) = discover_hwmon_paths();
    let gpu_busy_path = discover_gpu_busy_path();
    let mut prev_cpu = read_cpu_totals();

    if args.once {
        thread::sleep(Duration::from_millis(40));
        let cur_cpu = read_cpu_totals();
        let cpu_usage = match (prev_cpu, cur_cpu) {
            (Some(p), Some(c)) if c.total > p.total => {
                let total_diff = (c.total - p.total) as f64;
                let idle_diff = c.idle.saturating_sub(p.idle) as f64;
                (1.0 - idle_diff / total_diff).clamp(0.0, 1.0)
            }
            _ => 0.0,
        };
        let (mem_total, mem_avail, swap_total, swap_free) = read_meminfo();
        let (rx_bytes, tx_bytes) = read_netdev();
        let (disk_total_kb, disk_used_kb) = read_root_disk_kb();
        let gpu_usage = gpu_busy_path
            .as_ref()
            .and_then(|p| fs::read_to_string(p).ok())
            .and_then(|s| s.trim().parse::<f64>().ok())
            .map(|v| (v / 100.0).clamp(0.0, 1.0))
            .unwrap_or(0.0);

        return Ok(json!({
            "memory_total_kb": mem_total,
            "memory_available_kb": mem_avail,
            "swap_total_kb": swap_total,
            "swap_free_kb": swap_free,
            "cpu_usage": cpu_usage,
            "network_rx_bytes": rx_bytes,
            "network_tx_bytes": tx_bytes,
            "cpu_temp_c": read_temp_celsius(cpu_temp_path.as_ref()),
            "gpu_temp_c": read_temp_celsius(gpu_temp_path.as_ref()),
            "gpu_usage": gpu_usage,
            "disk_total_kb": disk_total_kb,
            "disk_used_kb": disk_used_kb,
        }));
    }

    let sleep_dur = Duration::from_millis(args.interval_ms.max(100));
    let mut stdout = io::stdout().lock();
    loop {
        let cur_cpu = read_cpu_totals();
        let cpu_usage = match (prev_cpu, cur_cpu) {
            (Some(p), Some(c)) if c.total > p.total => {
                let total_diff = (c.total - p.total) as f64;
                let idle_diff = c.idle.saturating_sub(p.idle) as f64;
                (1.0 - idle_diff / total_diff).clamp(0.0, 1.0)
            }
            _ => 0.0,
        };
        prev_cpu = cur_cpu;

        let (mem_total, mem_avail, swap_total, swap_free) = read_meminfo();
        let (rx_bytes, tx_bytes) = read_netdev();
        let (disk_total_kb, disk_used_kb) = read_root_disk_kb();
        let gpu_usage = gpu_busy_path
            .as_ref()
            .and_then(|p| fs::read_to_string(p).ok())
            .and_then(|s| s.trim().parse::<f64>().ok())
            .map(|v| (v / 100.0).clamp(0.0, 1.0))
            .unwrap_or(0.0);

        let payload = json!({
            "memory_total_kb": mem_total,
            "memory_available_kb": mem_avail,
            "swap_total_kb": swap_total,
            "swap_free_kb": swap_free,
            "cpu_usage": cpu_usage,
            "network_rx_bytes": rx_bytes,
            "network_tx_bytes": tx_bytes,
            "cpu_temp_c": read_temp_celsius(cpu_temp_path.as_ref()),
            "gpu_temp_c": read_temp_celsius(gpu_temp_path.as_ref()),
            "gpu_usage": gpu_usage,
            "disk_total_kb": disk_total_kb,
            "disk_used_kb": disk_used_kb,
        });
        writeln!(stdout, "{}", serde_json::to_string(&payload)?)?;
        stdout.flush()?;
        thread::sleep(sleep_dur);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_once_telemetry_snapshot_with_expected_keys() {
        let val = run(TelemetryArgs {
            once: true,
            interval_ms: 1000,
        })
        .expect("telemetry snapshot");
        assert!(
            val.get("memory_total_kb")
                .and_then(Value::as_u64)
                .unwrap_or(0)
                > 0
        );
        assert!(val.get("cpu_usage").is_some());
        assert!(val.get("disk_total_kb").is_some());
    }
}
