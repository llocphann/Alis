use std::collections::HashMap;
use std::io::Write;
use std::os::fd::{OwnedFd, RawFd};
use std::process::Command;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::time::{Duration, Instant};

use alis_dbus::{DBusConnection, DBusValue, MSG_SIGNAL};
use alis_wayland::{WlConnection, WlWriter};
use anyhow::{Result, anyhow, bail};

const EXT_IDLE_GET_NOTIFICATION: u16 = 1;
const EXT_IDLE_NOTIF_DESTROY: u16 = 0;
const EXT_IDLE_NOTIF_EV_IDLED: u16 = 0;
const EXT_IDLE_NOTIF_EV_RESUMED: u16 = 1;
const LOCK_READY_TIMEOUT: Duration = Duration::from_millis(2000);

static STOP_REQUESTED: AtomicBool = AtomicBool::new(false);
static SIGNAL_WAKE_WRITE_FD: AtomicI32 = AtomicI32::new(-1);

extern "C" fn handle_signal(_sig: libc::c_int) {
    STOP_REQUESTED.store(true, Ordering::SeqCst);
    let fd = SIGNAL_WAKE_WRITE_FD.load(Ordering::Relaxed);
    if fd >= 0 {
        let b = [1u8; 1];
        unsafe {
            let _ = libc::write(fd, b.as_ptr().cast(), 1);
        }
    }
}

struct SignalWakePipe {
    read_fd: RawFd,
    write_fd: RawFd,
}

impl SignalWakePipe {
    fn new() -> Result<Self> {
        let mut fds = [-1 as libc::c_int; 2];
        if unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC | libc::O_NONBLOCK) } != 0 {
            return Err(std::io::Error::last_os_error().into());
        }
        SIGNAL_WAKE_WRITE_FD.store(fds[1], Ordering::SeqCst);
        Ok(Self {
            read_fd: fds[0],
            write_fd: fds[1],
        })
    }

    fn drain(&self) {
        let mut buf = [0u8; 64];
        loop {
            let n = unsafe { libc::read(self.read_fd, buf.as_mut_ptr().cast(), buf.len()) };
            if n <= 0 {
                break;
            }
        }
    }
}

impl Drop for SignalWakePipe {
    fn drop(&mut self) {
        SIGNAL_WAKE_WRITE_FD.store(-1, Ordering::SeqCst);
        unsafe {
            if self.read_fd >= 0 {
                libc::close(self.read_fd);
            }
            if self.write_fd >= 0 {
                libc::close(self.write_fd);
            }
        }
    }
}

fn install_signal_handlers() {
    unsafe {
        let mut sa: libc::sigaction = std::mem::zeroed();
        sa.sa_sigaction = handle_signal as *const () as libc::sighandler_t;
        libc::sigemptyset(&mut sa.sa_mask);
        sa.sa_flags = 0; // Ensure SA_RESTART is NOT set so poll(-1) breaks cleanly.
        libc::sigaction(libc::SIGTERM, &sa, std::ptr::null_mut());
        libc::sigaction(libc::SIGINT, &sa, std::ptr::null_mut());
    }
}

fn drain_fd_nonblock(fd: RawFd) {
    let mut buf = [0u8; 256];
    loop {
        let mut pfd = libc::pollfd {
            fd,
            events: libc::POLLIN,
            revents: 0,
        };
        let rc = unsafe { libc::poll(&mut pfd, 1, 0) };
        if rc <= 0 || (pfd.revents & libc::POLLIN) == 0 {
            break;
        }
        let n = unsafe { libc::read(fd, buf.as_mut_ptr().cast(), buf.len()) };
        if n <= 0 {
            break;
        }
    }
}

fn wait_for_stdin_lock_ready(fd: RawFd, sig_rfd: RawFd, max_wait: Duration) -> bool {
    let deadline = Instant::now() + max_wait;
    let mut buf = Vec::<u8>::with_capacity(64);
    let mut chunk = [0u8; 128];
    while !STOP_REQUESTED.load(Ordering::SeqCst) {
        let now = Instant::now();
        if now >= deadline {
            return false;
        }
        let rem_ms = deadline
            .saturating_duration_since(now)
            .as_millis()
            .clamp(1, i32::MAX as u128) as i32;
        let mut pfds = [
            libc::pollfd {
                fd,
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: sig_rfd,
                events: libc::POLLIN,
                revents: 0,
            },
        ];
        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), 2, rem_ms) };
        if rc <= 0 {
            if rc == 0 {
                return false;
            }
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return false;
        }
        if (pfds[1].revents & libc::POLLIN) != 0 {
            return false;
        }
        if (pfds[0].revents & (libc::POLLIN | libc::POLLHUP)) != 0 {
            let n = unsafe { libc::read(fd, chunk.as_mut_ptr().cast(), chunk.len()) };
            if n <= 0 {
                return false;
            }
            buf.extend_from_slice(&chunk[..n as usize]);
            if buf.windows(10).any(|w| w == b"LOCK_READY") {
                return true;
            }
            if buf.len() > 256 {
                let tail = buf.len() - 64;
                buf.drain(..tail);
            }
        }
        if (pfds[0].revents & (libc::POLLERR | libc::POLLNVAL)) != 0 {
            return false;
        }
    }
    false
}

fn external_lock_confirmed() -> Option<bool> {
    if let Ok(out) = Command::new("qs")
        .args(["ipc", "call", "lock", "status"])
        .stdin(std::process::Stdio::null())
        .output()
        && out.status.success()
    {
        let status = String::from_utf8_lossy(&out.stdout);
        let trimmed = status.trim();
        if trimmed == "locked" {
            return Some(true);
        }
        if trimmed == "activating" || trimmed == "unlocked" {
            return Some(false);
        }
    }
    if Command::new("pgrep")
        .args(["-x", "hyprlock"])
        .stdin(std::process::Stdio::null())
        .output()
        .is_ok_and(|o| o.status.success())
        || Command::new("pgrep")
            .args(["-x", "swaylock"])
            .stdin(std::process::Stdio::null())
            .output()
            .is_ok_and(|o| o.status.success())
    {
        return Some(true);
    }
    None
}

fn wait_for_lock_readiness(cfg: &IdleConfig, sig_rfd: RawFd) {
    if cfg.before_sleep.is_empty() {
        return;
    }
    if cfg.lock_ready_stdin {
        let _ = wait_for_stdin_lock_ready(libc::STDIN_FILENO, sig_rfd, LOCK_READY_TIMEOUT);
        return;
    }
    let deadline = Instant::now() + LOCK_READY_TIMEOUT;
    while !STOP_REQUESTED.load(Ordering::SeqCst) {
        match external_lock_confirmed() {
            Some(true) | None => return,
            Some(false) => {}
        }
        if Instant::now() >= deadline {
            return;
        }
        let mut pfd = libc::pollfd {
            fd: sig_rfd,
            events: libc::POLLIN,
            revents: 0,
        };
        let rem_ms = deadline
            .saturating_duration_since(Instant::now())
            .as_millis()
            .clamp(1, 35) as i32;
        let _ = unsafe { libc::poll(&mut pfd, 1, rem_ms) };
    }
}

#[derive(Debug, Clone)]
pub struct TimeoutRule {
    pub seconds: u32,
    pub timeout_cmd: String,
    pub resume_cmd: Option<String>,
}

#[derive(Debug, Default, Clone)]
pub struct IdleConfig {
    pub wait_for_commands: bool,
    pub sleep_only: bool,
    pub lock_ready_stdin: bool,
    pub timeouts: Vec<TimeoutRule>,
    pub before_sleep: Vec<String>,
    pub after_resume: Vec<String>,
    pub lock_cmds: Vec<String>,
    pub unlock_cmds: Vec<String>,
}

pub fn parse_swayidle_args(raw: &[String]) -> Result<IdleConfig> {
    let mut cfg = IdleConfig::default();
    let mut i = 0;
    while i < raw.len() {
        match raw[i].as_str() {
            "-w" => {
                cfg.wait_for_commands = true;
                i += 1;
            }
            "--sleep-only" => {
                cfg.sleep_only = true;
                i += 1;
            }
            "--lock-ready-stdin" => {
                cfg.lock_ready_stdin = true;
                i += 1;
            }
            "timeout" => {
                if i + 2 >= raw.len() {
                    bail!("idle timeout requires <seconds> <command>");
                }
                let seconds: u32 = raw[i + 1].parse()?;
                let timeout_cmd = raw[i + 2].clone();
                i += 3;
                let resume_cmd = if raw.get(i).map(String::as_str) == Some("resume") {
                    let cmd = raw
                        .get(i + 1)
                        .ok_or_else(|| anyhow!("idle resume requires <command>"))?
                        .clone();
                    i += 2;
                    Some(cmd)
                } else {
                    None
                };
                cfg.timeouts.push(TimeoutRule {
                    seconds,
                    timeout_cmd,
                    resume_cmd,
                });
            }
            "before-sleep" => {
                let cmd = raw
                    .get(i + 1)
                    .ok_or_else(|| anyhow!("before-sleep requires <command>"))?
                    .clone();
                cfg.before_sleep.push(cmd);
                i += 2;
            }
            "after-resume" => {
                let cmd = raw
                    .get(i + 1)
                    .ok_or_else(|| anyhow!("after-resume requires <command>"))?
                    .clone();
                cfg.after_resume.push(cmd);
                i += 2;
            }
            "lock" => {
                let cmd = raw
                    .get(i + 1)
                    .ok_or_else(|| anyhow!("lock requires <command>"))?
                    .clone();
                cfg.lock_cmds.push(cmd);
                i += 2;
            }
            "unlock" => {
                let cmd = raw
                    .get(i + 1)
                    .ok_or_else(|| anyhow!("unlock requires <command>"))?
                    .clone();
                cfg.unlock_cmds.push(cmd);
                i += 2;
            }
            other => bail!("unknown idle argument: {other}"),
        }
    }
    Ok(cfg)
}

fn run_shell_command(cmd: &str, wait: bool, children: &mut Vec<std::process::Child>) {
    if cmd.trim().is_empty() {
        return;
    }
    let mut proc = Command::new("/bin/sh");
    proc.arg("-c").arg(cmd).stdin(std::process::Stdio::null());
    if wait {
        let _ = proc.status();
    } else if let Ok(child) = proc.spawn() {
        children.push(child);
    }
}

fn acquire_sleep_inhibitor(conn: &mut DBusConnection) -> Option<Arc<OwnedFd>> {
    let reply = conn
        .call(
            "org.freedesktop.login1",
            "/org/freedesktop/login1",
            "org.freedesktop.login1.Manager",
            "Inhibit",
            "ssss",
            &[
                DBusValue::String("sleep".to_string()),
                DBusValue::String("alis-native".to_string()),
                DBusValue::String("Run before-sleep hooks".to_string()),
                DBusValue::String("delay".to_string()),
            ],
        )
        .ok()?;
    let idx = reply.body.first().and_then(DBusValue::as_u32).unwrap_or(0) as usize;
    reply
        .fds
        .get(idx)
        .cloned()
        .or_else(|| reply.fds.first().cloned())
}

fn reap_children(children: &mut Vec<std::process::Child>) {
    children.retain_mut(|child| matches!(child.try_wait(), Ok(None)));
}

pub fn run(raw_args: &[String]) -> Result<i32> {
    if raw_args.iter().any(|a| a == "-h" || a == "--help") {
        println!(
            "Usage: alis-native idle [-w] [--sleep-only] [--lock-ready-stdin] [timeout <sec> <cmd> [resume <cmd>] | before-sleep <cmd> | after-resume <cmd> | lock <cmd> | unlock <cmd>]..."
        );
        return Ok(0);
    }
    let cfg = parse_swayidle_args(raw_args)?;
    unsafe {
        libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
    }
    STOP_REQUESTED.store(false, Ordering::SeqCst);
    let wake_pipe = SignalWakePipe::new()?;
    install_signal_handlers();

    let mut wl: Option<WlConnection> = if cfg.sleep_only {
        WlConnection::connect().ok()
    } else {
        Some(WlConnection::connect()?)
    };

    let mut notif_map: HashMap<u32, TimeoutRule> = HashMap::new();
    if !cfg.sleep_only
        && let Some(ref mut wl_conn) = wl
    {
        let (registry, globals) = wl_conn.get_globals()?;
        let seat_g = globals
            .iter()
            .find(|g| g.interface == "wl_seat")
            .ok_or_else(|| anyhow!("compositor did not advertise wl_seat"))?
            .clone();
        let notifier_g = globals
            .iter()
            .find(|g| g.interface == "ext_idle_notifier_v1")
            .ok_or_else(|| anyhow!("compositor did not advertise ext_idle_notifier_v1"))?
            .clone();

        let seat_id = wl_conn.bind_global(registry, seat_g.name, "wl_seat", seat_g.version.min(5))?;
        let notifier_id = wl_conn.bind_global(
            registry,
            notifier_g.name,
            "ext_idle_notifier_v1",
            notifier_g.version.min(2),
        )?;

        for rule in &cfg.timeouts {
            let notif_id = wl_conn.next_id();
            let timeout_ms = rule.seconds.saturating_mul(1000);
            let mut w = WlWriter::new();
            w.u32(notif_id).u32(timeout_ms).u32(seat_id);
            wl_conn.send(notifier_id, EXT_IDLE_GET_NOTIFICATION, w)?;
            notif_map.insert(notif_id, rule.clone());
        }
        let _ = wl_conn.roundtrip()?;
    }

    let mut dbus = match DBusConnection::connect_system() {
        Ok(mut conn) => {
            let _ = conn.add_match(
                "type='signal',interface='org.freedesktop.login1.Manager',member='PrepareForSleep'",
            );
            let _ = conn.add_match(
                "type='signal',interface='org.freedesktop.login1.Session',member='Lock'",
            );
            let _ = conn.add_match(
                "type='signal',interface='org.freedesktop.login1.Session',member='Unlock'",
            );
            Some(conn)
        }
        Err(_) => None,
    };

    let mut sleep_inhibit_fd = if cfg.sleep_only || !cfg.before_sleep.is_empty() {
        dbus.as_mut().and_then(acquire_sleep_inhibitor)
    } else {
        None
    };

    let mut children: Vec<std::process::Child> = Vec::new();
    let mut wl_disconnected = false;

    while !STOP_REQUESTED.load(Ordering::SeqCst) {
        reap_children(&mut children);

        let mut pfds = Vec::with_capacity(3);
        let sig_idx = pfds.len();
        pfds.push(libc::pollfd {
            fd: wake_pipe.read_fd,
            events: libc::POLLIN,
            revents: 0,
        });
        let wl_idx = wl.as_ref().map(|w| {
            let idx = pfds.len();
            pfds.push(libc::pollfd {
                fd: w.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            });
            idx
        });
        let dbus_idx = dbus.as_ref().map(|d| {
            let idx = pfds.len();
            pfds.push(libc::pollfd {
                fd: d.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            });
            idx
        });

        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), pfds.len() as libc::nfds_t, -1) };
        if rc < 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err.into());
        }
        if (pfds[sig_idx].revents & libc::POLLIN) != 0 {
            wake_pipe.drain();
            break;
        }

        if let Some(wi) = wl_idx
            && let Some(ref mut wl_conn) = wl
        {
            if (pfds[wi].revents & (libc::POLLERR | libc::POLLNVAL)) != 0 {
                wl_disconnected = true;
                break;
            }
            if (pfds[wi].revents & libc::POLLIN) != 0 {
                loop {
                    match wl_conn.recv_message_timeout(0) {
                        Ok(Some(ev)) => {
                            WlConnection::check_display_error(&ev)?;
                            if !cfg.sleep_only
                                && let Some(rule) = notif_map.get(&ev.object_id)
                            {
                                if ev.opcode == EXT_IDLE_NOTIF_EV_IDLED {
                                    run_shell_command(
                                        &rule.timeout_cmd,
                                        cfg.wait_for_commands,
                                        &mut children,
                                    );
                                } else if ev.opcode == EXT_IDLE_NOTIF_EV_RESUMED
                                    && let Some(ref resume) = rule.resume_cmd
                                {
                                    run_shell_command(resume, cfg.wait_for_commands, &mut children);
                                }
                            }
                        }
                        Ok(None) => break,
                        Err(_) => {
                            wl_disconnected = true;
                            break;
                        }
                    }
                }
                if wl_disconnected {
                    break;
                }
            } else if (pfds[wi].revents & libc::POLLHUP) != 0 {
                wl_disconnected = true;
                break;
            }
        }

        if let Some(di) = dbus_idx {
            let drev = pfds[di].revents;
            let mut drop_dbus = (drev & (libc::POLLERR | libc::POLLNVAL)) != 0
                || ((drev & libc::POLLHUP) != 0 && (drev & libc::POLLIN) == 0);
            if !drop_dbus
                && (drev & libc::POLLIN) != 0
                && let Some(ref mut d) = dbus
            {
                let mut reacquire_inhibit = false;
                loop {
                    match d.read_message_timeout(0) {
                        Ok(Some(msg)) => {
                            if msg.msg_type != MSG_SIGNAL {
                                continue;
                            }
                            match msg.member.as_deref() {
                                Some("PrepareForSleep") => {
                                    let sleeping = msg
                                        .body
                                        .first()
                                        .and_then(DBusValue::as_bool)
                                        .unwrap_or(false);
                                    if sleeping {
                                        if cfg.lock_ready_stdin {
                                            drain_fd_nonblock(libc::STDIN_FILENO);
                                        }
                                        println!("ALIS_IDLE_EVENT PrepareForSleep true");
                                        let _ = std::io::stdout().flush();
                                        for cmd in &cfg.before_sleep {
                                            run_shell_command(cmd, true, &mut children);
                                        }
                                        wait_for_lock_readiness(&cfg, wake_pipe.read_fd);
                                        sleep_inhibit_fd = None;
                                    } else {
                                        println!("ALIS_IDLE_EVENT PrepareForSleep false");
                                        let _ = std::io::stdout().flush();
                                        for cmd in &cfg.after_resume {
                                            run_shell_command(
                                                cmd,
                                                cfg.wait_for_commands,
                                                &mut children,
                                            );
                                        }
                                        if cfg.sleep_only || !cfg.before_sleep.is_empty() {
                                            reacquire_inhibit = true;
                                        }
                                    }
                                }
                                Some("Lock") => {
                                    for cmd in &cfg.lock_cmds {
                                        run_shell_command(
                                            cmd,
                                            cfg.wait_for_commands,
                                            &mut children,
                                        );
                                    }
                                }
                                Some("Unlock") => {
                                    for cmd in &cfg.unlock_cmds {
                                        run_shell_command(
                                            cmd,
                                            cfg.wait_for_commands,
                                            &mut children,
                                        );
                                    }
                                }
                                _ => {}
                            }
                        }
                        Ok(None) => break,
                        Err(_) => {
                            drop_dbus = true;
                            break;
                        }
                    }
                }
                if !drop_dbus && reacquire_inhibit && sleep_inhibit_fd.is_none() {
                    sleep_inhibit_fd = acquire_sleep_inhibitor(d);
                }
            }
            if drop_dbus {
                dbus = None;
            }
        }
    }

    reap_children(&mut children);
    if !wl_disconnected
        && !notif_map.is_empty()
        && let Some(ref mut wl_conn) = wl
    {
        for &notif_id in notif_map.keys() {
            let _ = wl_conn.send(notif_id, EXT_IDLE_NOTIF_DESTROY, WlWriter::new());
        }
        let _ = wl_conn.roundtrip();
    }
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::parse_swayidle_args;

    #[test]
    fn parses_full_idle_qml_invocation() {
        let args: Vec<String> = vec![
            "-w",
            "timeout",
            "300",
            "niri msg action power-off-monitors",
            "resume",
            "niri msg action power-on-monitors",
            "timeout",
            "600",
            "alis lock activate",
            "before-sleep",
            "alis lock activate",
            "after-resume",
            "alis lock focus",
        ]
        .into_iter()
        .map(String::from)
        .collect();
        let cfg = parse_swayidle_args(&args).unwrap();
        assert!(cfg.wait_for_commands);
        assert_eq!(cfg.timeouts.len(), 2);
        assert_eq!(cfg.timeouts[0].seconds, 300);
        assert!(cfg.timeouts[0].resume_cmd.is_some());
        assert_eq!(cfg.timeouts[1].seconds, 600);
        assert_eq!(cfg.before_sleep.len(), 1);
        assert_eq!(cfg.after_resume.len(), 1);
        assert!(!cfg.sleep_only);
        assert!(!cfg.lock_ready_stdin);
    }

    #[test]
    fn parses_sleep_only_and_lock_ready_flags() {
        let args: Vec<String> = vec![
            "-w",
            "--sleep-only",
            "--lock-ready-stdin",
            "before-sleep",
            "alis lock activateNow",
            "after-resume",
            "alis lock focus",
        ]
        .into_iter()
        .map(String::from)
        .collect();
        let cfg = parse_swayidle_args(&args).unwrap();
        assert!(cfg.sleep_only);
        assert!(cfg.lock_ready_stdin);
        assert!(cfg.timeouts.is_empty());
        assert_eq!(cfg.before_sleep.len(), 1);
    }

    #[test]
    fn stdin_lock_ready_waits_for_token_and_respects_timeout() {
        use std::io::Write;
        use std::os::fd::FromRawFd;
        use std::time::{Duration, Instant};

        let mut fds = [-1 as libc::c_int; 2];
        assert_eq!(
            unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC | libc::O_NONBLOCK) },
            0
        );
        let pipe = super::SignalWakePipe::new().unwrap();
        let started = Instant::now();
        assert!(!super::wait_for_stdin_lock_ready(
            fds[0],
            pipe.read_fd,
            Duration::from_millis(40)
        ));
        assert!(started.elapsed() >= Duration::from_millis(30));

        let mut writer: std::fs::File = unsafe { FromRawFd::from_raw_fd(fds[1]) };
        writer.write_all(b"LOCK_READY\n").unwrap();
        let fast = Instant::now();
        assert!(super::wait_for_stdin_lock_ready(
            fds[0],
            pipe.read_fd,
            Duration::from_millis(500)
        ));
        assert!(fast.elapsed() < Duration::from_millis(200));

        unsafe {
            libc::close(fds[0]);
        }
    }
}
