use std::io::{self, Write};
use std::os::fd::AsRawFd;
use std::time::{Duration, Instant};

use alis_dbus::{DBusConnection, DBusMessage, DBusValue, MSG_SIGNAL};
use anyhow::{Result, bail};
use clap::{Args, Subcommand};
use serde_json::json;

const SERVICES: [(&str, &str); 2] = [
    (
        "org.freedesktop.UPower.PowerProfiles",
        "/org/freedesktop/UPower/PowerProfiles",
    ),
    (
        "net.hadess.PowerProfiles",
        "/net/hadess/PowerProfiles",
    ),
];

#[derive(Debug, Args)]
pub struct PowerProfileArgs {
    /// Stream power profile JSON snapshots on stdout and accept `set <profile>` commands on stdin.
    #[arg(long)]
    pub watch: bool,

    /// Emit one JSON snapshot and exit.
    #[arg(long)]
    pub once: bool,

    #[command(subcommand)]
    pub command: Option<PowerProfileCommand>,
}

#[derive(Debug, Subcommand)]
pub enum PowerProfileCommand {
    /// Print the current power profile state as JSON.
    Get,
    /// Set the active power profile (`power-saver`, `balanced`, `performance`).
    Set { profile: String },
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct ProfileState {
    ready: bool,
    available: bool,
    profile: String,
    has_performance_profile: bool,
    degraded: String,
    service_idx: Option<usize>,
}

impl Default for ProfileState {
    fn default() -> Self {
        Self {
            ready: false,
            available: false,
            profile: "balanced".to_string(),
            has_performance_profile: false,
            degraded: String::new(),
            service_idx: None,
        }
    }
}

impl ProfileState {
    fn to_json_line(&self) -> String {
        json!({
            "ready": self.ready,
            "available": self.available,
            "profile": self.profile,
            "hasPerformanceProfile": self.has_performance_profile,
            "degraded": self.degraded,
        })
        .to_string()
    }
}

fn normalize_profile_name(raw: &str) -> Option<&'static str> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "power-saver" | "powersaver" | "power_saver" | "sav" => Some("power-saver"),
        "balanced" | "bal" => Some("balanced"),
        "performance" | "perf" | "prf" => Some("performance"),
        _ => None,
    }
}

fn extract_profiles_has_performance(val: &DBusValue) -> Option<bool> {
    let inner = match val {
        DBusValue::Variant(_, boxed) => boxed.as_ref(),
        other => other,
    };
    let DBusValue::Array(_, items) = inner else {
        return None;
    };
    for item in items {
        let dict = match item {
            DBusValue::Variant(_, boxed) => boxed.as_ref(),
            other => other,
        };
        if let DBusValue::Dict(_, _, entries) = dict {
            for (k, v) in entries {
                if k.as_str() == Some("Profile")
                    && let Some(name) = v.as_str()
                    && normalize_profile_name(name) == Some("performance")
                {
                    return Some(true);
                }
            }
        }
    }
    Some(false)
}

fn apply_properties_dict(state: &mut ProfileState, dict: &DBusValue) -> bool {
    let mut changed = false;
    let inner = match dict {
        DBusValue::Variant(_, boxed) => boxed.as_ref(),
        other => other,
    };
    let DBusValue::Dict(_, _, entries) = inner else {
        return false;
    };
    for (k, v) in entries {
        match k.as_str() {
            Some("ActiveProfile") => {
                if let Some(raw) = v.as_str()
                    && let Some(norm) = normalize_profile_name(raw)
                    && state.profile != norm
                {
                    state.profile = norm.to_string();
                    changed = true;
                }
            }
            Some("Profiles") => {
                if let Some(has_perf) = extract_profiles_has_performance(v)
                    && state.has_performance_profile != has_perf
                {
                    state.has_performance_profile = has_perf;
                    changed = true;
                }
            }
            Some("PerformanceDegraded") => {
                if let Some(deg) = v.as_str()
                    && state.degraded != deg
                {
                    state.degraded = deg.to_string();
                    changed = true;
                }
            }
            _ => {}
        }
    }
    changed
}

fn name_has_owner(conn: &mut DBusConnection, name: &str) -> bool {
    conn.call(
        "org.freedesktop.DBus",
        "/org/freedesktop/DBus",
        "org.freedesktop.DBus",
        "NameHasOwner",
        "s",
        &[DBusValue::String(name.to_string())],
    )
    .ok()
    .and_then(|msg| msg.body.first().and_then(DBusValue::as_bool))
    .unwrap_or(false)
}

fn query_state(conn: &mut DBusConnection, allow_activate: bool) -> ProfileState {
    let mut state = ProfileState::default();
    for (idx, &(service, path)) in SERVICES.iter().enumerate() {
        if !allow_activate && !name_has_owner(conn, service) {
            continue;
        }
        let Ok(reply) = conn.call(
            service,
            path,
            "org.freedesktop.DBus.Properties",
            "GetAll",
            "s",
            &[DBusValue::String(service.to_string())],
        ) else {
            continue;
        };
        if let Some(dict) = reply.body.first() {
            state.service_idx = Some(idx);
            state.ready = true;
            state.available = true;
            let _ = apply_properties_dict(&mut state, dict);
            return state;
        }
    }
    state
}

fn set_active_profile(
    conn: &mut DBusConnection,
    preferred_idx: Option<usize>,
    profile: &str,
) -> Result<usize> {
    let Some(norm) = normalize_profile_name(profile) else {
        bail!("invalid power profile: {profile}");
    };
    let mut order = Vec::with_capacity(SERVICES.len());
    if let Some(idx) = preferred_idx
        && idx < SERVICES.len()
    {
        order.push(idx);
    }
    for idx in 0..SERVICES.len() {
        if !order.contains(&idx) {
            order.push(idx);
        }
    }
    let mut last_err: Option<anyhow::Error> = None;
    for idx in order {
        let (service, path) = SERVICES[idx];
        match conn.call(
            service,
            path,
            "org.freedesktop.DBus.Properties",
            "Set",
            "ssv",
            &[
                DBusValue::String(service.to_string()),
                DBusValue::String("ActiveProfile".to_string()),
                DBusValue::Variant("s".to_string(), Box::new(DBusValue::String(norm.to_string()))),
            ],
        ) {
            Ok(_) => return Ok(idx),
            Err(err) => last_err = Some(err),
        }
    }
    Err(last_err.unwrap_or_else(|| anyhow::anyhow!("no power-profiles D-Bus service available")))
}

fn emit_line(stdout: &mut io::StdoutLock<'_>, line: &str) -> Result<bool> {
    match writeln!(stdout, "{line}").and_then(|()| stdout.flush()) {
        Ok(()) => Ok(true),
        Err(err) if err.kind() == io::ErrorKind::BrokenPipe => Ok(false),
        Err(err) => Err(err.into()),
    }
}

fn handle_signal(
    conn: &mut DBusConnection,
    msg: &DBusMessage,
    state: &mut ProfileState,
) -> bool {
    if msg.msg_type != MSG_SIGNAL {
        return false;
    }
    if msg.interface.as_deref() == Some("org.freedesktop.DBus.Properties")
        && msg.member.as_deref() == Some("PropertiesChanged")
    {
        let iface = msg.body.first().and_then(DBusValue::as_str).unwrap_or("");
        let matching_idx = SERVICES.iter().position(|&(s, _)| s == iface);
        if let Some(idx) = matching_idx
            && let Some(changed_dict) = msg.body.get(1)
        {
            let mut changed = !state.ready || !state.available;
            state.service_idx = Some(idx);
            state.ready = true;
            state.available = true;
            if apply_properties_dict(state, changed_dict) {
                changed = true;
            }
            return changed;
        }
    } else if msg.interface.as_deref() == Some("org.freedesktop.DBus")
        && msg.member.as_deref() == Some("NameOwnerChanged")
    {
        let name = msg.body.first().and_then(DBusValue::as_str).unwrap_or("");
        let new_owner = msg.body.get(2).and_then(DBusValue::as_str).unwrap_or("");
        if SERVICES.iter().any(|&(s, _)| s == name) {
            if !new_owner.is_empty() {
                let next = query_state(conn, false);
                if next.ready && next != *state {
                    *state = next;
                    return true;
                }
            } else if state.available {
                let next = query_state(conn, false);
                if next != *state {
                    *state = next;
                    return true;
                }
            }
        }
    }
    false
}

fn run_watch() -> Result<i32> {
    let stdout = io::stdout();
    let mut out = stdout.lock();

    let Ok(mut conn) = DBusConnection::connect_system() else {
        let mut fallback = ProfileState::default();
        fallback.ready = true;
        let _ = emit_line(&mut out, &fallback.to_json_line())?;
        return Ok(0);
    };

    for &(service, path) in &SERVICES {
        let _ = conn.add_match(&format!(
            "type='signal',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',path='{path}'"
        ));
        let _ = conn.add_match(&format!(
            "type='signal',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='{service}'"
        ));
    }

    // Never block on cold boot waiting for D-Bus activation: query immediately only if
    // a service already owns the bus name; otherwise emit ready=false and wake instantly
    // on NameOwnerChanged (with a gentle fallback poll in case the daemon started right
    // as we subscribed).
    let mut state = query_state(&mut conn, false);
    if !emit_line(&mut out, &state.to_json_line())? {
        return Ok(0);
    }

    let stdin_fd = io::stdin().as_raw_fd();
    let stdin_is_tty = unsafe { libc::isatty(stdin_fd) } != 0;
    let stdin_open = !stdin_is_tty;
    let mut stdin_buf = Vec::<u8>::with_capacity(256);
    let mut next_probe = if state.ready {
        None
    } else {
        Some(Instant::now() + Duration::from_millis(750))
    };
    let startup_probe_deadline = Instant::now() + Duration::from_secs(20);

    loop {
        let timeout_ms = if let Some(probe_at) = next_probe {
            let now = Instant::now();
            if now >= probe_at {
                0
            } else {
                probe_at
                    .saturating_duration_since(now)
                    .as_millis()
                    .clamp(1, 2000) as i32
            }
        } else {
            -1
        };

        let mut pfds = [
            libc::pollfd {
                fd: conn.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: stdin_fd,
                events: libc::POLLIN,
                revents: 0,
            },
        ];
        let nfds = if stdin_open { 2 } else { 1 };
        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), nfds, timeout_ms) };
        if rc < 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err.into());
        }

        if (pfds[0].revents & (libc::POLLERR | libc::POLLNVAL | libc::POLLHUP)) != 0
            && (pfds[0].revents & libc::POLLIN) == 0
        {
            break;
        }

        if (pfds[0].revents & libc::POLLIN) != 0 {
            // Drain all currently available D-Bus messages without blocking.
            loop {
                match conn.read_message_timeout(0)? {
                    Some(msg) => {
                        if handle_signal(&mut conn, &msg, &mut state) {
                            if state.ready {
                                next_probe = None;
                            }
                            if !emit_line(&mut out, &state.to_json_line())? {
                                return Ok(0);
                            }
                        }
                    }
                    None => break,
                }
            }
        }

        if nfds == 2 {
            if (pfds[1].revents & libc::POLLIN) != 0 {
                let mut tmp = [0u8; 512];
                let n = unsafe {
                    libc::read(stdin_fd, tmp.as_mut_ptr() as *mut libc::c_void, tmp.len())
                };
                if n < 0 {
                    let err = std::io::Error::last_os_error();
                    if err.kind() == io::ErrorKind::Interrupted {
                        continue;
                    }
                    break;
                }
                if n == 0 {
                    // Stdin EOF: parent Quickshell process closed the pipe -> exit cleanly.
                    break;
                }
                stdin_buf.extend_from_slice(&tmp[..n as usize]);
                while let Some(pos) = stdin_buf.iter().position(|&b| b == b'\n') {
                    let line_bytes: Vec<u8> = stdin_buf.drain(..=pos).collect();
                    let line = String::from_utf8_lossy(&line_bytes).trim().to_string();
                    if line.is_empty() {
                        continue;
                    }
                    if line == "quit" || line == "exit" {
                        return Ok(0);
                    }
                    if line == "refresh" {
                        let next = query_state(&mut conn, false);
                        if next != state {
                            state = next;
                        }
                        if !emit_line(&mut out, &state.to_json_line())? {
                            return Ok(0);
                        }
                        continue;
                    }
                    if let Some(target) = line.strip_prefix("set ") {
                        let target = target.trim();
                        if let Ok(idx) = set_active_profile(&mut conn, state.service_idx, target)
                            && let Some(norm) = normalize_profile_name(target)
                        {
                            state.service_idx = Some(idx);
                            state.ready = true;
                            state.available = true;
                            if state.profile != norm {
                                state.profile = norm.to_string();
                                if !emit_line(&mut out, &state.to_json_line())? {
                                    return Ok(0);
                                }
                            }
                        } else {
                            // Reconcile QML's optimistic update back to actual D-Bus state on failure.
                            let real = query_state(&mut conn, false);
                            if real.ready {
                                state = real;
                            }
                            if !emit_line(&mut out, &state.to_json_line())? {
                                return Ok(0);
                            }
                        }
                    }
                }
            } else if (pfds[1].revents & (libc::POLLHUP | libc::POLLERR | libc::POLLNVAL)) != 0 {
                break;
            }
        }

        if let Some(probe_at) = next_probe
            && Instant::now() >= probe_at
        {
            let next = query_state(&mut conn, false);
            if next.ready {
                next_probe = None;
                if next != state {
                    state = next;
                    if !emit_line(&mut out, &state.to_json_line())? {
                        return Ok(0);
                    }
                }
            } else if Instant::now() >= startup_probe_deadline {
                // No daemon arrived within 20s; mark ready=true, available=false and stay
                // subscribed to NameOwnerChanged in case a daemon starts later.
                next_probe = None;
                state.ready = true;
                state.available = false;
                if !emit_line(&mut out, &state.to_json_line())? {
                    return Ok(0);
                }
            } else {
                next_probe = Some(Instant::now() + Duration::from_secs(2));
            }
        }
    }

    Ok(0)
}

pub fn run(args: PowerProfileArgs) -> Result<i32> {
    if let Some(cmd) = args.command {
        match cmd {
            PowerProfileCommand::Get => {
                let state = match DBusConnection::connect_system() {
                    Ok(mut conn) => {
                        let mut s = query_state(&mut conn, false);
                        s.ready = true;
                        s
                    }
                    Err(_) => ProfileState {
                        ready: true,
                        ..ProfileState::default()
                    },
                };
                println!("{}", state.to_json_line());
                return Ok(0);
            }
            PowerProfileCommand::Set { profile } => {
                let mut conn = DBusConnection::connect_system()?;
                let _ = set_active_profile(&mut conn, None, &profile)?;
                return Ok(0);
            }
        }
    }

    if args.watch && !args.once {
        return run_watch();
    }

    let state = match DBusConnection::connect_system() {
        Ok(mut conn) => {
            let mut s = query_state(&mut conn, false);
            s.ready = true;
            s
        }
        Err(_) => ProfileState {
            ready: true,
            ..ProfileState::default()
        },
    };
    println!("{}", state.to_json_line());
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_power_profile_properties_dict() {
        let profiles = DBusValue::Array(
            "a{sv}".to_string(),
            vec![
                DBusValue::Dict(
                    "s".to_string(),
                    "v".to_string(),
                    vec![(
                        DBusValue::String("Profile".to_string()),
                        DBusValue::Variant(
                            "s".to_string(),
                            Box::new(DBusValue::String("power-saver".to_string())),
                        ),
                    )],
                ),
                DBusValue::Dict(
                    "s".to_string(),
                    "v".to_string(),
                    vec![(
                        DBusValue::String("Profile".to_string()),
                        DBusValue::Variant(
                            "s".to_string(),
                            Box::new(DBusValue::String("balanced".to_string())),
                        ),
                    )],
                ),
                DBusValue::Dict(
                    "s".to_string(),
                    "v".to_string(),
                    vec![(
                        DBusValue::String("Profile".to_string()),
                        DBusValue::Variant(
                            "s".to_string(),
                            Box::new(DBusValue::String("performance".to_string())),
                        ),
                    )],
                ),
            ],
        );
        let dict = DBusValue::Dict(
            "s".to_string(),
            "v".to_string(),
            vec![
                (
                    DBusValue::String("ActiveProfile".to_string()),
                    DBusValue::Variant(
                        "s".to_string(),
                        Box::new(DBusValue::String("performance".to_string())),
                    ),
                ),
                (
                    DBusValue::String("Profiles".to_string()),
                    DBusValue::Variant("aa{sv}".to_string(), Box::new(profiles)),
                ),
                (
                    DBusValue::String("PerformanceDegraded".to_string()),
                    DBusValue::Variant(
                        "s".to_string(),
                        Box::new(DBusValue::String("high-operating-temperature".to_string())),
                    ),
                ),
            ],
        );
        let mut st = ProfileState::default();
        assert!(apply_properties_dict(&mut st, &dict));
        assert_eq!(st.profile, "performance");
        assert!(st.has_performance_profile);
        assert_eq!(st.degraded, "high-operating-temperature");
    }

    #[test]
    fn normalizes_profile_aliases() {
        assert_eq!(normalize_profile_name("power-saver"), Some("power-saver"));
        assert_eq!(normalize_profile_name("PowerSaver"), Some("power-saver"));
        assert_eq!(normalize_profile_name("balanced"), Some("balanced"));
        assert_eq!(normalize_profile_name("performance"), Some("performance"));
        assert_eq!(normalize_profile_name("unknown"), None);
    }
}
