use std::collections::HashMap;
use std::fs;
use std::io::{self, Cursor, ErrorKind, Write};
use std::os::fd::{AsRawFd, RawFd};
use std::path::Path;
use std::thread;
use std::time::{Duration, Instant};

use alis_wayland::{
    ShmBuffer, WL_BUFFER_DESTROY, WL_SHM_CREATE_POOL, WL_SHM_FORMAT_ABGR8888,
    WL_SHM_FORMAT_ABGR2101010, WL_SHM_FORMAT_ARGB8888, WL_SHM_FORMAT_ARGB2101010,
    WL_SHM_FORMAT_BGR888, WL_SHM_FORMAT_RGB888, WL_SHM_FORMAT_XBGR8888, WL_SHM_FORMAT_XBGR2101010,
    WL_SHM_FORMAT_XRGB8888, WL_SHM_FORMAT_XRGB2101010, WL_SHM_POOL_CREATE_BUFFER,
    WL_SHM_POOL_DESTROY, WlConnection, WlReader, WlWriter,
};
use anyhow::{Context, Result, anyhow, bail};
use clap::Args;
use image::imageops::FilterType;
use image::{DynamicImage, ImageFormat, Rgba, RgbaImage};

// zwlr_screencopy_manager_v1
const WLR_SC_CAPTURE_OUTPUT: u16 = 0;
const WLR_SC_CAPTURE_REGION: u16 = 1;
const WLR_SC_FRAME_COPY: u16 = 0;
const WLR_SC_FRAME_DESTROY: u16 = 1;
const WLR_SC_FRAME_COPY_WITH_DAMAGE: u16 = 2;
const WLR_SC_EV_BUFFER: u16 = 0;
const WLR_SC_EV_FLAGS: u16 = 1;
const WLR_SC_EV_READY: u16 = 2;
const WLR_SC_EV_FAILED: u16 = 3;
const WLR_SC_EV_BUFFER_DONE: u16 = 6;

// ext_image_copy_capture_v1 + ext_output/foreign_toplevel capture sources
const EXT_SRC_CREATE_SOURCE: u16 = 0;
const EXT_CAPTURE_SRC_DESTROY: u16 = 0;
const EXT_FT_SRC_CREATE_SOURCE: u16 = 0;
const EXT_FT_SRC_DESTROY: u16 = 1;
const EXT_FT_LIST_STOP: u16 = 0;
const EXT_FT_LIST_DESTROY: u16 = 1;
const EXT_FT_LIST_EV_TOPLEVEL: u16 = 0;
const EXT_FT_LIST_EV_FINISHED: u16 = 1;
const EXT_FT_HANDLE_DESTROY: u16 = 0;
const EXT_FT_HANDLE_EV_CLOSED: u16 = 0;
const EXT_FT_HANDLE_EV_IDENTIFIER: u16 = 4;
const EXT_CAP_CREATE_SESSION: u16 = 0;
const EXT_SESS_CREATE_FRAME: u16 = 0;
const EXT_SESS_DESTROY: u16 = 1;
const EXT_SESS_EV_BUFFER_SIZE: u16 = 0;
const EXT_SESS_EV_SHM_FORMAT: u16 = 1;
const EXT_SESS_EV_STOPPED: u16 = 3;
const EXT_SESS_EV_DONE: u16 = 4;
const EXT_FRAME_DESTROY: u16 = 0;
const EXT_FRAME_ATTACH_BUFFER: u16 = 1;
const EXT_FRAME_DAMAGE_BUFFER: u16 = 2;
const EXT_FRAME_CAPTURE: u16 = 3;
const EXT_FRAME_EV_TRANSFORM: u16 = 0;
const EXT_FRAME_EV_READY: u16 = 3;
const EXT_FRAME_EV_FAILED: u16 = 4;

// zxdg_output_manager_v1 / zxdg_output_v1
const ZXDG_OUT_MGR_GET_OUTPUT: u16 = 1;
const ZXDG_OUT_EV_LOGICAL_POS: u16 = 0;
const ZXDG_OUT_EV_LOGICAL_SIZE: u16 = 1;
const ZXDG_OUT_EV_NAME: u16 = 3;

// wl_output events
const WL_OUTPUT_EV_GEOMETRY: u16 = 0;
const WL_OUTPUT_EV_MODE: u16 = 1;
const WL_OUTPUT_EV_SCALE: u16 = 3;
const WL_OUTPUT_EV_NAME: u16 = 4;

#[derive(Debug, Args)]
pub struct ScreencopyArgs {
    /// Capture specific output name (like grim -o).
    #[arg(short = 'o', long = "output")]
    pub output_name: Option<String>,

    /// Capture specific window toplevel identifier (via ext-foreign-toplevel-list-v1).
    #[arg(long = "window")]
    pub window_id: Option<String>,

    /// Capture geometry "X,Y WxH" (like grim -g).
    #[arg(short = 'g', long = "geometry")]
    pub geometry: Option<String>,

    /// Scale factor (like grim -s, e.g. 0.1).
    #[arg(short = 's', long = "scale")]
    pub scale: Option<f64>,

    /// Output format: png, jpeg, ppm.
    #[arg(short = 't', long = "type", default_value = "png")]
    pub format: String,

    /// Compute and print mean grayscale lightness (0..100) directly without encoding an image.
    #[arg(long = "luma")]
    pub luma: bool,

    /// Stream luma continuously using damage-driven screencopy and a reusable SHM buffer.
    #[arg(long = "watch")]
    pub watch: bool,

    /// Minimum interval in milliseconds between emitted samples in --watch mode.
    #[arg(long = "min-interval-ms", default_value_t = 33)]
    pub min_interval_ms: u64,

    /// Maximum wait in milliseconds before emitting a static-screen heartbeat sample in --watch mode (0 disables forced heartbeat).
    #[arg(long = "heartbeat-ms", default_value_t = 0)]
    pub heartbeat_ms: u64,

    /// Minimum luma delta (0..100) required before re-emitting a sample in --watch mode (0 disables suppression).
    #[arg(long = "delta-threshold", default_value_t = 0.4)]
    pub delta_threshold: f64,

    /// Blend weight (0..1) of the brightest 20% region into effective lightness (default 0.40 in --watch, 0.0 oneshot).
    #[arg(long = "peak-weight")]
    pub peak_weight: Option<f64>,

    /// Output path ("-" for stdout). Optional when --luma or --watch is passed.
    pub destination: Option<String>,
}

#[derive(Debug, Default, Clone)]
struct OutputInfo {
    id: u32,
    name: String,
    x: i32,
    y: i32,
    has_logical_position: bool,
    width: i32,
    height: i32,
    logical_width: i32,
    logical_height: i32,
    scale: i32,
    transform: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct WlOutputGeometry {
    x: i32,
    y: i32,
    phys_w: i32,
    phys_h: i32,
    subpixel: i32,
    make: String,
    model: String,
    transform: u32,
}

fn parse_wl_output_geometry(payload: &[u8]) -> Result<WlOutputGeometry> {
    let mut r = WlReader::new(payload);
    let x = r.i32()?;
    let y = r.i32()?;
    let phys_w = r.i32()?;
    let phys_h = r.i32()?;
    let subpixel = r.i32()?;
    let make = r.string()?;
    let model = r.string()?;
    let raw_transform = r.i32()?;
    let transform = u32::try_from(raw_transform)
        .ok()
        .filter(|&t| t <= 7)
        .unwrap_or(0);
    Ok(WlOutputGeometry {
        x,
        y,
        phys_w,
        phys_h,
        subpixel,
        make,
        model,
        transform,
    })
}

impl OutputInfo {
    fn eff_logical_width(&self) -> i32 {
        if self.logical_width > 0 {
            self.logical_width
        } else {
            let raw = if matches!(self.transform, 1 | 3 | 5 | 7) {
                self.height
            } else {
                self.width
            };
            (raw / self.scale.max(1)).max(1)
        }
    }

    fn eff_logical_height(&self) -> i32 {
        if self.logical_height > 0 {
            self.logical_height
        } else {
            let raw = if matches!(self.transform, 1 | 3 | 5 | 7) {
                self.width
            } else {
                self.height
            };
            (raw / self.scale.max(1)).max(1)
        }
    }
}

fn apply_wl_transform(img: RgbaImage, transform: u32) -> RgbaImage {
    let dyn_img = DynamicImage::ImageRgba8(img);
    let out = match transform {
        1 => dyn_img.rotate90(),
        2 => dyn_img.rotate180(),
        3 => dyn_img.rotate270(),
        4 => dyn_img.fliph(),
        5 => dyn_img.fliph().rotate270(),
        6 => dyn_img.fliph().rotate180(),
        7 => dyn_img.fliph().rotate90(),
        _ => dyn_img,
    };
    out.to_rgba8()
}

fn is_supported_shm_format(fmt: u32) -> bool {
    matches!(
        fmt,
        WL_SHM_FORMAT_ARGB8888
            | WL_SHM_FORMAT_XRGB8888
            | WL_SHM_FORMAT_ABGR8888
            | WL_SHM_FORMAT_XBGR8888
            | WL_SHM_FORMAT_XRGB2101010
            | WL_SHM_FORMAT_ARGB2101010
            | WL_SHM_FORMAT_XBGR2101010
            | WL_SHM_FORMAT_ABGR2101010
            | WL_SHM_FORMAT_RGB888
            | WL_SHM_FORMAT_BGR888
    )
}

fn bytes_per_pixel(fmt: u32) -> u32 {
    match fmt {
        WL_SHM_FORMAT_RGB888 | WL_SHM_FORMAT_BGR888 => 3,
        _ => 4,
    }
}

fn select_output_for_region(
    outputs: &[OutputInfo],
    region: Option<(i32, i32, i32, i32)>,
) -> Option<OutputInfo> {
    if let Some((gx, gy, gw, gh)) = region {
        let rw = gw.max(1) as i64;
        let rh = gh.max(1) as i64;
        let gx1 = gx as i64;
        let gy1 = gy as i64;
        let gx2 = gx1 + rw;
        let gy2 = gy1 + rh;
        let mut best_overlap: Option<(i64, &OutputInfo)> = None;
        let mut best_dist: Option<(i128, &OutputInfo)> = None;
        for out in outputs {
            let ox1 = out.x as i64;
            let oy1 = out.y as i64;
            let ox2 = ox1 + (out.eff_logical_width().max(1) as i64);
            let oy2 = oy1 + (out.eff_logical_height().max(1) as i64);
            let ix = gx2.min(ox2) - gx1.max(ox1);
            let iy = gy2.min(oy2) - gy1.max(oy1);
            if ix > 0 && iy > 0 {
                let area = ix * iy;
                if best_overlap.is_none_or(|(b_area, _)| area > b_area) {
                    best_overlap = Some((area, out));
                }
            }
            let rcx = gx1 * 2 + rw;
            let rcy = gy1 * 2 + rh;
            let dx = if rcx < ox1 * 2 {
                ox1 * 2 - rcx
            } else if rcx > ox2 * 2 {
                rcx - ox2 * 2
            } else {
                0
            } as i128;
            let dy = if rcy < oy1 * 2 {
                oy1 * 2 - rcy
            } else if rcy > oy2 * 2 {
                rcy - oy2 * 2
            } else {
                0
            } as i128;
            let dist2 = dx * dx + dy * dy;
            if best_dist.is_none_or(|(b_d, _)| dist2 < b_d) {
                best_dist = Some((dist2, out));
            }
        }
        if let Some(out) = best_overlap.map(|(_, o)| o).or_else(|| best_dist.map(|(_, o)| o)) {
            return Some(out.clone());
        }
    }
    outputs.first().cloned()
}

fn compute_local_region(
    selected: &OutputInfo,
    region: Option<(i32, i32, i32, i32)>,
) -> Option<(i32, i32, i32, i32)> {
    let (gx, gy, gw, gh) = region?;
    let out_w = selected.eff_logical_width().max(1);
    let out_h = selected.eff_logical_height().max(1);
    let x1 = (gx - selected.x).clamp(0, out_w - 1);
    let y1 = (gy - selected.y).clamp(0, out_h - 1);
    let x2 = (gx.saturating_add(gw.max(1)) - selected.x).clamp(x1 + 1, out_w);
    let y2 = (gy.saturating_add(gh.max(1)) - selected.y).clamp(y1 + 1, out_h);
    Some((x1, y1, (x2 - x1).max(1), (y2 - y1).max(1)))
}

fn crop_logical_region(
    full: RgbaImage,
    selected: &OutputInfo,
    local_region: (i32, i32, i32, i32),
) -> RgbaImage {
    let (lx, ly, lw, lh) = local_region;
    let sx = full.width() as f64 / selected.eff_logical_width().max(1) as f64;
    let sy = full.height() as f64 / selected.eff_logical_height().max(1) as f64;
    let max_x = full.width().saturating_sub(1);
    let max_y = full.height().saturating_sub(1);
    let rx = ((lx as f64) * sx).round().clamp(0.0, max_x as f64) as u32;
    let ry = ((ly as f64) * sy).round().clamp(0.0, max_y as f64) as u32;
    let rx2 = (((lx + lw) as f64) * sx)
        .round()
        .clamp((rx + 1) as f64, full.width().max(1) as f64) as u32;
    let ry2 = (((ly + lh) as f64) * sy)
        .round()
        .clamp((ry + 1) as f64, full.height().max(1) as f64) as u32;
    let rw = rx2.saturating_sub(rx).max(1).min(full.width().saturating_sub(rx).max(1));
    let rh = ry2.saturating_sub(ry).max(1).min(full.height().saturating_sub(ry).max(1));
    DynamicImage::ImageRgba8(full)
        .crop_imm(rx, ry, rw, rh)
        .to_rgba8()
}

fn parse_slurp_geometry(raw: &str) -> Result<(i32, i32, i32, i32)> {
    let (xy, wh) = raw
        .trim()
        .split_once(' ')
        .ok_or_else(|| anyhow!("invalid geometry (expected 'X,Y WxH'): {raw}"))?;
    let (xs, ys) = xy
        .split_once(',')
        .ok_or_else(|| anyhow!("invalid X,Y in geometry: {raw}"))?;
    let (ws, hs) = wh
        .split_once('x')
        .or_else(|| wh.split_once('X'))
        .ok_or_else(|| anyhow!("invalid WxH in geometry: {raw}"))?;
    Ok((xs.parse()?, ys.parse()?, ws.parse()?, hs.parse()?))
}

#[inline]
fn rgb_to_luma_u8(r: u8, g: u8, b: u8) -> u8 {
    // Rec.709 integer fixed-point: 0.2126*256≈54, 0.7152*256≈183, 0.0722*256≈19 (sum=256).
    (((54u32 * (r as u32) + 183u32 * (g as u32) + 19u32 * (b as u32) + 128u32) >> 8).min(255)) as u8
}

fn compute_shm_luma_and_hash(
    data: &[u8],
    width: u32,
    height: u32,
    stride: u32,
    format: u32,
    scale: Option<f64>,
    peak_weight: f64,
) -> Result<(f64, u64)> {
    if width == 0 || height == 0 {
        return Ok((0.0, 0));
    }
    if !is_supported_shm_format(format) {
        bail!("unsupported Wayland SHM pixel format 0x{format:08x}");
    }
    let step = match scale {
        Some(s) if s.is_finite() && s > 0.0 && s < 1.0 => (1.0 / s).round().clamp(1.0, 64.0) as u32,
        _ => 1,
    };
    let step_usize = step.max(1) as usize;
    let bpp = bytes_per_pixel(format) as usize;
    let stride_usize = stride as usize;
    let mut sum_u64 = 0u64;
    let mut count = 0u64;
    let mut hist = [0u32; 256];
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;

    macro_rules! scan_pixels {
        ($decode_px:expr) => {{
            let mut y = 0u32;
            while y < height {
                let row_start = (y as usize) * stride_usize;
                let mut x = 0u32;
                while x < width {
                    let off = row_start + (x as usize) * bpp;
                    if off + bpp > data.len() {
                        break;
                    }
                    let (r, g, b) = $decode_px(data, off);
                    let luma = rgb_to_luma_u8(r, g, b);
                    sum_u64 += luma as u64;
                    hist[luma as usize] = hist[luma as usize].saturating_add(1);
                    count += 1;
                    let packed = ((r as u64) << 16) | ((g as u64) << 8) | (b as u64);
                    hash = (hash ^ packed).wrapping_mul(0x0000_0100_0000_01b3);
                    x = x.saturating_add(step_usize as u32);
                }
                y = y.saturating_add(step_usize as u32);
            }
        }};
    }

    match format {
        WL_SHM_FORMAT_ARGB8888 | WL_SHM_FORMAT_XRGB8888 => {
            scan_pixels!(|buf: &[u8], off: usize| (buf[off + 2], buf[off + 1], buf[off]));
        }
        WL_SHM_FORMAT_ABGR8888 | WL_SHM_FORMAT_XBGR8888 => {
            scan_pixels!(|buf: &[u8], off: usize| (buf[off], buf[off + 1], buf[off + 2]));
        }
        WL_SHM_FORMAT_XRGB2101010 | WL_SHM_FORMAT_ARGB2101010 => {
            scan_pixels!(|buf: &[u8], off: usize| {
                let v = u32::from_le_bytes(buf[off..off + 4].try_into().unwrap());
                (
                    (((v >> 20) & 0x3ff) >> 2) as u8,
                    (((v >> 10) & 0x3ff) >> 2) as u8,
                    ((v & 0x3ff) >> 2) as u8,
                )
            });
        }
        WL_SHM_FORMAT_XBGR2101010 | WL_SHM_FORMAT_ABGR2101010 => {
            scan_pixels!(|buf: &[u8], off: usize| {
                let v = u32::from_le_bytes(buf[off..off + 4].try_into().unwrap());
                (
                    ((v & 0x3ff) >> 2) as u8,
                    (((v >> 10) & 0x3ff) >> 2) as u8,
                    (((v >> 20) & 0x3ff) >> 2) as u8,
                )
            });
        }
        WL_SHM_FORMAT_RGB888 => {
            scan_pixels!(|buf: &[u8], off: usize| (buf[off + 2], buf[off + 1], buf[off]));
        }
        WL_SHM_FORMAT_BGR888 => {
            scan_pixels!(|buf: &[u8], off: usize| (buf[off], buf[off + 1], buf[off + 2]));
        }
        _ => unreachable!(),
    }

    if count == 0 {
        return Ok((0.0, hash));
    }
    let mean = ((sum_u64 as f64) / ((count as f64) * 255.0)) * 100.0;
    let w = if peak_weight.is_finite() {
        peak_weight.clamp(0.0, 1.0)
    } else {
        0.0
    };
    if w <= 0.0 {
        return Ok((mean.clamp(0.0, 100.0), hash));
    }

    let top_target = ((count as f64) * 0.20).ceil().max(1.0) as u64;
    let mut remaining = top_target;
    let mut top_sum = 0.0_f64;
    for (bin, &bin_count) in hist.iter().enumerate().rev() {
        if remaining == 0 {
            break;
        }
        let c = bin_count as u64;
        if c == 0 {
            continue;
        }
        let take = c.min(remaining);
        top_sum += (take as f64) * (bin as f64 / 255.0);
        remaining -= take;
    }
    let top_mean = (top_sum / top_target as f64) * 100.0;
    let effective = mean.max((1.0 - w) * mean + w * top_mean);
    Ok((effective.clamp(0.0, 100.0), hash))
}

#[cfg(test)]
fn compute_shm_luma(
    data: &[u8],
    width: u32,
    height: u32,
    stride: u32,
    format: u32,
    scale: Option<f64>,
    peak_weight: f64,
) -> Result<f64> {
    compute_shm_luma_and_hash(data, width, height, stride, format, scale, peak_weight)
        .map(|(pct, _)| pct)
}

struct ReusableShm {
    shm: ShmBuffer,
    pool_id: u32,
    buf_id: u32,
    fmt: u32,
    width: u32,
    height: u32,
    stride: u32,
}

impl ReusableShm {
    fn ensure<'a>(
        slot: &'a mut Option<Self>,
        conn: &mut WlConnection,
        shm_id: u32,
        fmt: u32,
        width: u32,
        height: u32,
        stride: u32,
    ) -> Result<&'a Self> {
        let needs_alloc = match slot {
            Some(cur) => {
                cur.fmt != fmt
                    || cur.width != width
                    || cur.height != height
                    || cur.stride != stride
            }
            None => true,
        };
        if needs_alloc {
            if let Some(old) = slot.take() {
                let _ = conn.send(old.buf_id, WL_BUFFER_DESTROY, WlWriter::new());
                let _ = conn.send(old.pool_id, WL_SHM_POOL_DESTROY, WlWriter::new());
            }
            let size = (stride as usize) * (height as usize);
            let shm = ShmBuffer::new("alis-screencopy", size)?;
            let pool_id = conn.next_id();
            let mut pw = WlWriter::new();
            pw.u32(pool_id).fd(shm.raw_fd()).i32(size as i32);
            conn.send(shm_id, WL_SHM_CREATE_POOL, pw)?;

            let buf_id = conn.next_id();
            let mut bw = WlWriter::new();
            bw.u32(buf_id)
                .i32(0)
                .i32(width as i32)
                .i32(height as i32)
                .i32(stride as i32)
                .u32(fmt);
            conn.send(pool_id, WL_SHM_POOL_CREATE_BUFFER, bw)?;
            *slot = Some(Self {
                shm,
                pool_id,
                buf_id,
                fmt,
                width,
                height,
                stride,
            });
        }
        Ok(slot.as_ref().unwrap())
    }

    fn destroy(slot: &mut Option<Self>, conn: &mut WlConnection) {
        if let Some(old) = slot.take() {
            let _ = conn.send(old.buf_id, WL_BUFFER_DESTROY, WlWriter::new());
            let _ = conn.send(old.pool_id, WL_SHM_POOL_DESTROY, WlWriter::new());
        }
    }
}

struct WatchControl {
    stdin_fd: RawFd,
    stdin_open: bool,
    buf: Vec<u8>,
    min_interval: Duration,
    force_sample: bool,
    should_quit: bool,
}

impl WatchControl {
    fn new(initial_min_interval_ms: u64) -> Self {
        let stdin_fd = io::stdin().as_raw_fd();
        let is_tty = unsafe { libc::isatty(stdin_fd) } != 0;
        Self {
            stdin_fd,
            stdin_open: !is_tty,
            buf: Vec::with_capacity(128),
            min_interval: Duration::from_millis(initial_min_interval_ms.clamp(10, 2000)),
            force_sample: false,
            should_quit: false,
        }
    }

    fn disabled() -> Self {
        Self {
            stdin_fd: -1,
            stdin_open: false,
            buf: Vec::new(),
            min_interval: Duration::from_millis(33),
            force_sample: false,
            should_quit: false,
        }
    }

    fn poll_fd(&self) -> RawFd {
        if self.stdin_open { self.stdin_fd } else { -1 }
    }

    /// Read non-blocking control commands from stdin after poll reported POLLIN.
    /// Returns true if an immediate wake (shorter interval or `sample`) was requested.
    fn read_stdin_commands(&mut self) -> bool {
        if !self.stdin_open {
            return false;
        }
        let mut tmp = [0u8; 256];
        let n = unsafe {
            libc::read(
                self.stdin_fd,
                tmp.as_mut_ptr() as *mut libc::c_void,
                tmp.len(),
            )
        };
        if n < 0 {
            let err = io::Error::last_os_error();
            if matches!(err.kind(), ErrorKind::Interrupted | ErrorKind::WouldBlock) {
                return false;
            }
            self.stdin_open = false;
            self.should_quit = true;
            return true;
        }
        if n == 0 {
            self.stdin_open = false;
            self.should_quit = true;
            return true;
        }
        self.buf.extend_from_slice(&tmp[..n as usize]);
        let mut wake = false;
        while let Some(pos) = self.buf.iter().position(|&b| b == b'\n') {
            let line_bytes: Vec<u8> = self.buf.drain(..=pos).collect();
            let line = String::from_utf8_lossy(&line_bytes).trim().to_string();
            if line.is_empty() {
                continue;
            }
            if line == "quit" || line == "exit" {
                self.should_quit = true;
                return true;
            }
            if line == "sample" {
                self.force_sample = true;
                wake = true;
                continue;
            }
            if let Some(rest) = line.strip_prefix("interval ")
                && let Ok(ms) = rest.trim().parse::<u64>()
            {
                let next = Duration::from_millis(ms.clamp(10, 2000));
                if next < self.min_interval {
                    wake = true;
                }
                self.min_interval = next;
            }
        }
        wake
    }

    /// Sleep up to `pacing - elapsed`, waking immediately if stdin delivers a command.
    fn sleep_pacing(&mut self, started: Instant, mut pacing: Duration) {
        while !self.should_quit && !self.force_sample {
            pacing = pacing.min(self.min_interval.max(Duration::from_millis(10)));
            let elapsed = started.elapsed();
            if elapsed >= pacing {
                break;
            }
            let rem = pacing - elapsed;
            if !self.stdin_open {
                thread::sleep(rem);
                break;
            }
            let mut pfd = libc::pollfd {
                fd: self.stdin_fd,
                events: libc::POLLIN,
                revents: 0,
            };
            let timeout_ms = rem.as_millis().clamp(1, i32::MAX as u128) as i32;
            let rc = unsafe { libc::poll(&mut pfd, 1, timeout_ms) };
            if rc <= 0 {
                continue;
            }
            if (pfd.revents & libc::POLLIN) != 0 {
                if self.read_stdin_commands() {
                    break;
                }
            } else if (pfd.revents & (libc::POLLHUP | libc::POLLERR | libc::POLLNVAL)) != 0 {
                self.stdin_open = false;
                self.should_quit = true;
                break;
            }
        }
    }
}

/// 2-state pixel-hash pacer:
/// - Active frames (`pixels_changed` / `forced` / active burst): sets `needs_verify = true`
///   and paces at `min(base_interval, 33ms during auto-burst)`, so any bright frame finishing
///   during the sleep interval is guaranteed to be captured immediately by an unconditional read.
/// - Idle static frames (`!pixels_changed` on trailing verify): sets `needs_verify = false`
///   with zero sleep so the caller immediately re-arms `copy_with_damage` (0% CPU/GPU idle).
struct WatchPacerState {
    last_luma: Option<f64>,
    last_hash: Option<u64>,
    needs_verify: bool,
    auto_burst_until: Option<Instant>,
}

impl WatchPacerState {
    fn new() -> Self {
        Self {
            last_luma: None,
            last_hash: None,
            needs_verify: true,
            auto_burst_until: None,
        }
    }

    fn on_sample(
        &mut self,
        now: Instant,
        pct: f64,
        hash: u64,
        forced: bool,
        base_interval: Duration,
    ) -> (bool, Duration) {
        let luma_jump = self.last_luma.is_some_and(|prev| (pct - prev).abs() >= 1.5);
        let pixels_changed = self.last_hash.is_none_or(|prev| prev != hash);
        self.last_luma = Some(pct);
        self.last_hash = Some(hash);
        if luma_jump {
            self.auto_burst_until = Some(now + Duration::from_millis(450));
        }
        let in_burst = self.auto_burst_until.is_some_and(|dl| now < dl);
        if !pixels_changed && !forced && !in_burst {
            self.needs_verify = false;
            return (false, Duration::ZERO);
        }
        self.needs_verify = true;
        let pacing = if in_burst {
            base_interval.min(Duration::from_millis(33))
        } else {
            base_interval
        };
        (true, pacing)
    }
}

fn should_emit_luma(last_emitted: Option<f64>, pct: f64, delta_threshold: f64, forced: bool) -> bool {
    if forced || !delta_threshold.is_finite() || delta_threshold <= 0.0 {
        return true;
    }
    match last_emitted {
        None => true,
        Some(prev) => (pct - prev).abs() >= delta_threshold,
    }
}

fn emit_luma_line(stdout: &mut io::StdoutLock<'_>, pct: f64) -> Result<bool> {
    match writeln!(stdout, "{pct:.4}").and_then(|()| stdout.flush()) {
        Ok(()) => Ok(true),
        Err(err) if err.kind() == ErrorKind::BrokenPipe => Ok(false),
        Err(err) => Err(err.into()),
    }
}

fn capture_luma_via_wlr_once(
    conn: &mut WlConnection,
    shm_id: u32,
    sc_mgr_id: u32,
    sc_mgr_ver: u32,
    output_id: u32,
    cached: &mut Option<ReusableShm>,
    use_damage: bool,
    wait_timeout: Option<Duration>,
    scale: Option<f64>,
    peak_weight: f64,
    ctrl: &mut WatchControl,
) -> Result<Option<(f64, u64)>> {
    let frame_id = conn.next_id();
    let mut w = WlWriter::new();
    w.u32(frame_id).i32(0).u32(output_id);
    conn.send(sc_mgr_id, WLR_SC_CAPTURE_OUTPUT, w)?;

    let mut fmt = 0u32;
    let mut width = 0u32;
    let mut height = 0u32;
    let mut stride = 0u32;
    let mut got_buf = false;
    let wait_buffer_done = sc_mgr_ver >= 3;

    for _ in 0..256 {
        let ev = conn.recv_message()?;
        WlConnection::check_display_error(&ev)?;
        if ev.object_id == frame_id {
            match ev.opcode {
                WLR_SC_EV_BUFFER => {
                    let mut r = WlReader::new(&ev.payload);
                    let cand_fmt = r.u32()?;
                    let cand_w = r.u32()?;
                    let cand_h = r.u32()?;
                    let cand_s = r.u32()?;
                    if !got_buf
                        || (!is_supported_shm_format(fmt) && is_supported_shm_format(cand_fmt))
                    {
                        fmt = cand_fmt;
                        width = cand_w;
                        height = cand_h;
                        stride = cand_s;
                        got_buf = true;
                    }
                    if !wait_buffer_done {
                        break;
                    }
                }
                WLR_SC_EV_BUFFER_DONE if wait_buffer_done => break,
                WLR_SC_EV_FAILED => {
                    let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
                    bail!("zwlr_screencopy frame failed before buffer");
                }
                _ => {}
            }
        }
    }
    if !got_buf || width == 0 || height == 0 {
        let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
        bail!("zwlr_screencopy did not receive buffer metadata");
    }

    let buf_id = ReusableShm::ensure(cached, conn, shm_id, fmt, width, height, stride)?.buf_id;
    let mut cw = WlWriter::new();
    cw.u32(buf_id);
    let copy_op = if use_damage && sc_mgr_ver >= 2 {
        WLR_SC_FRAME_COPY_WITH_DAMAGE
    } else {
        WLR_SC_FRAME_COPY
    };
    conn.send(frame_id, copy_op, cw)?;

    let deadline = wait_timeout.map(|d| Instant::now() + d);
    loop {
        if ctrl.should_quit {
            let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
            return Ok(None);
        }
        let ev = if let Some(msg) = conn.pop_message()? {
            msg
        } else {
            let timeout_ms = if let Some(dl) = deadline {
                let now = Instant::now();
                if now >= dl {
                    let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
                    return Ok(None);
                }
                dl.saturating_duration_since(now)
                    .as_millis()
                    .clamp(1, i32::MAX as u128) as i32
            } else {
                -1
            };
            let (wl_ready, stdin_ready, stdin_eof) = conn.poll_with_fd(ctrl.poll_fd(), timeout_ms)?;
            if stdin_ready {
                let _ = ctrl.read_stdin_commands();
                if ctrl.should_quit || (use_damage && ctrl.force_sample) {
                    let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
                    return Ok(None);
                }
            } else if stdin_eof {
                ctrl.stdin_open = false;
                ctrl.should_quit = true;
                let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
                return Ok(None);
            }
            if !wl_ready {
                if deadline.is_some_and(|dl| Instant::now() >= dl) {
                    let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
                    return Ok(None);
                }
                continue;
            }
            conn.read_available()?;
            let Some(msg) = conn.pop_message()? else {
                continue;
            };
            msg
        };
        WlConnection::check_display_error(&ev)?;
        if ev.object_id == frame_id {
            match ev.opcode {
                WLR_SC_EV_READY => break,
                WLR_SC_EV_FAILED => {
                    let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
                    bail!("zwlr_screencopy copy failed");
                }
                _ => {}
            }
        }
    }

    let shm_ref = cached.as_ref().unwrap();
    let sample = compute_shm_luma_and_hash(
        shm_ref.shm.as_slice(),
        width,
        height,
        stride,
        fmt,
        scale,
        peak_weight,
    )?;
    let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
    Ok(Some(sample))
}

fn watch_luma_wlr(
    conn: &mut WlConnection,
    shm_id: u32,
    sc_mgr_id: u32,
    sc_mgr_ver: u32,
    output_id: u32,
    args: &ScreencopyArgs,
    peak_weight: f64,
) -> Result<i32> {
    let mut ctrl = WatchControl::new(args.min_interval_ms);
    let heartbeat = if args.heartbeat_ms > 0 {
        Some(Duration::from_millis(args.heartbeat_ms.clamp(100, 30000)))
    } else {
        None
    };
    let delta_threshold = args.delta_threshold.max(0.0);
    let mut cached: Option<ReusableShm> = None;
    let stdout = io::stdout();
    let mut out_lock = stdout.lock();
    let mut pacer = WatchPacerState::new();
    let mut consecutive_errors = 0u32;
    let mut last_emitted: Option<f64> = None;

    while !ctrl.should_quit {
        let started = Instant::now();
        let forced = ctrl.force_sample;
        ctrl.force_sample = false;
        let use_damage = !pacer.needs_verify && !forced && sc_mgr_ver >= 2;
        let wait_timeout = if use_damage { heartbeat } else { None };
        let sample = match capture_luma_via_wlr_once(
            conn,
            shm_id,
            sc_mgr_id,
            sc_mgr_ver,
            output_id,
            &mut cached,
            use_damage,
            wait_timeout,
            args.scale,
            peak_weight,
            &mut ctrl,
        ) {
            Ok(Some((pct, hash))) => {
                consecutive_errors = 0;
                Some((pct, hash, forced))
            }
            Ok(None) => {
                if ctrl.should_quit {
                    break;
                }
                if ctrl.force_sample {
                    // Interrupted wait_damage by explicit `sample` command: immediately loop
                    // to perform an unconditional capture.
                    pacer.needs_verify = true;
                    continue;
                }
                // Explicit static-screen heartbeat only when --heartbeat-ms > 0.
                if heartbeat.is_some() {
                    match capture_luma_via_wlr_once(
                        conn,
                        shm_id,
                        sc_mgr_id,
                        sc_mgr_ver,
                        output_id,
                        &mut cached,
                        false,
                        Some(Duration::from_millis(1200)),
                        args.scale,
                        peak_weight,
                        &mut ctrl,
                    ) {
                        Ok(Some((v, h))) => {
                            consecutive_errors = 0;
                            Some((v, h, false))
                        }
                        Ok(None) => None,
                        Err(err) => {
                            consecutive_errors += 1;
                            if consecutive_errors >= 5 {
                                ReusableShm::destroy(&mut cached, conn);
                                return Err(err);
                            }
                            thread::sleep(Duration::from_millis(50));
                            None
                        }
                    }
                } else {
                    None
                }
            }
            Err(err) => {
                consecutive_errors += 1;
                if consecutive_errors >= 5 {
                    ReusableShm::destroy(&mut cached, conn);
                    return Err(err);
                }
                thread::sleep(Duration::from_millis(50));
                None
            }
        };

        let mut should_sleep = false;
        let mut sleep_dur = Duration::ZERO;
        if let Some((pct, hash, was_forced)) = sample {
            if should_emit_luma(last_emitted, pct, delta_threshold, was_forced) {
                if !emit_luma_line(&mut out_lock, pct)? {
                    break;
                }
                last_emitted = Some(pct);
            }
            let (sleep_now, pacing) = pacer.on_sample(
                Instant::now(),
                pct,
                hash,
                was_forced,
                ctrl.min_interval,
            );
            should_sleep = sleep_now;
            sleep_dur = pacing;
        }
        if should_sleep {
            ctrl.sleep_pacing(started, sleep_dur);
        }
    }

    ReusableShm::destroy(&mut cached, conn);
    Ok(0)
}

fn watch_luma_ext(
    conn: &mut WlConnection,
    shm_id: u32,
    cap_mgr_id: u32,
    src_mgr_id: u32,
    output_id: u32,
    args: &ScreencopyArgs,
    peak_weight: f64,
) -> Result<i32> {
    let mut ctrl = WatchControl::new(args.min_interval_ms);
    let delta_threshold = args.delta_threshold.max(0.0);
    let src_id = conn.next_id();
    let mut sw = WlWriter::new();
    sw.u32(src_id).u32(output_id);
    conn.send(src_mgr_id, EXT_SRC_CREATE_SOURCE, sw)?;

    let sess_id = conn.next_id();
    let mut sew = WlWriter::new();
    sew.u32(sess_id).u32(src_id).u32(0);
    conn.send(cap_mgr_id, EXT_CAP_CREATE_SESSION, sew)?;

    let mut width = 0u32;
    let mut height = 0u32;
    let mut formats = Vec::new();
    loop {
        let ev = conn.recv_message()?;
        WlConnection::check_display_error(&ev)?;
        if ev.object_id == sess_id {
            match ev.opcode {
                EXT_SESS_EV_BUFFER_SIZE => {
                    let mut r = WlReader::new(&ev.payload);
                    width = r.u32()?;
                    height = r.u32()?;
                }
                EXT_SESS_EV_SHM_FORMAT => {
                    let mut r = WlReader::new(&ev.payload);
                    formats.push(r.u32()?);
                }
                EXT_SESS_EV_STOPPED => bail!("ext_image_copy_capture session stopped"),
                EXT_SESS_EV_DONE => break,
                _ => {}
            }
        }
    }
    if width == 0 || height == 0 {
        bail!("ext_image_copy_capture returned zero buffer size");
    }
    let preferred = [
        WL_SHM_FORMAT_XRGB8888,
        WL_SHM_FORMAT_ARGB8888,
        WL_SHM_FORMAT_XBGR8888,
        WL_SHM_FORMAT_ABGR8888,
        WL_SHM_FORMAT_XRGB2101010,
        WL_SHM_FORMAT_ARGB2101010,
        WL_SHM_FORMAT_XBGR2101010,
        WL_SHM_FORMAT_ABGR2101010,
        WL_SHM_FORMAT_RGB888,
        WL_SHM_FORMAT_BGR888,
    ];
    let fmt = preferred
        .iter()
        .copied()
        .find(|f| formats.contains(f))
        .or_else(|| formats.first().copied())
        .ok_or_else(|| anyhow!("ext_image_copy_capture offered no supported SHM format"))?;
    let stride = width * bytes_per_pixel(fmt);
    let mut cached: Option<ReusableShm> = None;
    let buf_id = ReusableShm::ensure(&mut cached, conn, shm_id, fmt, width, height, stride)?.buf_id;
    let stdout = io::stdout();
    let mut out_lock = stdout.lock();
    let mut pacer = WatchPacerState::new();
    let mut consecutive_failures = 0u32;
    let mut last_emitted: Option<f64> = None;

    while !ctrl.should_quit {
        let started = Instant::now();
        let forced = ctrl.force_sample;
        ctrl.force_sample = false;
        let frame_id = conn.next_id();
        let mut fw = WlWriter::new();
        fw.u32(frame_id);
        conn.send(sess_id, EXT_SESS_CREATE_FRAME, fw)?;

        let mut aw = WlWriter::new();
        aw.u32(buf_id);
        conn.send(frame_id, EXT_FRAME_ATTACH_BUFFER, aw)?;

        // Mark full-buffer damage on verification/forced captures; idle frames reuse the
        // same SHM buffer without damage so ext_image_copy blocks until real compositor damage.
        if pacer.needs_verify || forced {
            let mut dw = WlWriter::new();
            dw.i32(0).i32(0).i32(width as i32).i32(height as i32);
            conn.send(frame_id, EXT_FRAME_DAMAGE_BUFFER, dw)?;
        }

        conn.send(frame_id, EXT_FRAME_CAPTURE, WlWriter::new())?;

        let mut failed = false;
        let mut stopped = false;
        let mut interrupted = false;
        loop {
            if ctrl.should_quit {
                interrupted = true;
                break;
            }
            let ev = if let Some(msg) = conn.pop_message()? {
                msg
            } else {
                let (wl_ready, stdin_ready, stdin_eof) = conn.poll_with_fd(ctrl.poll_fd(), -1)?;
                if stdin_ready {
                    let _ = ctrl.read_stdin_commands();
                    if ctrl.should_quit || (!pacer.needs_verify && !forced && ctrl.force_sample) {
                        interrupted = true;
                        break;
                    }
                } else if stdin_eof {
                    ctrl.stdin_open = false;
                    ctrl.should_quit = true;
                    interrupted = true;
                    break;
                }
                if !wl_ready {
                    continue;
                }
                conn.read_available()?;
                let Some(msg) = conn.pop_message()? else {
                    continue;
                };
                msg
            };
            WlConnection::check_display_error(&ev)?;
            if ev.object_id == sess_id && ev.opcode == EXT_SESS_EV_STOPPED {
                stopped = true;
                break;
            }
            if ev.object_id == frame_id {
                match ev.opcode {
                    EXT_FRAME_EV_READY => break,
                    EXT_FRAME_EV_FAILED => {
                        failed = true;
                        break;
                    }
                    _ => {}
                }
            }
        }
        let _ = conn.send(frame_id, EXT_FRAME_DESTROY, WlWriter::new());
        if stopped || ctrl.should_quit {
            break;
        }
        if interrupted {
            if ctrl.force_sample {
                pacer.needs_verify = true;
            }
            continue;
        }
        if !failed {
            consecutive_failures = 0;
            let shm_ref = cached.as_ref().unwrap();
            let (pct, hash) = compute_shm_luma_and_hash(
                shm_ref.shm.as_slice(),
                width,
                height,
                stride,
                fmt,
                args.scale,
                peak_weight,
            )?;
            if should_emit_luma(last_emitted, pct, delta_threshold, forced) {
                if !emit_luma_line(&mut out_lock, pct)? {
                    break;
                }
                last_emitted = Some(pct);
            }
            let (should_sleep, pacing) = pacer.on_sample(
                Instant::now(),
                pct,
                hash,
                forced,
                ctrl.min_interval,
            );
            if should_sleep {
                ctrl.sleep_pacing(started, pacing);
            }
        } else {
            consecutive_failures += 1;
            if consecutive_failures >= 5 {
                let _ = conn.send(sess_id, EXT_SESS_DESTROY, WlWriter::new());
                ReusableShm::destroy(&mut cached, conn);
                bail!("ext_image_copy_capture failed repeatedly");
            }
            pacer.needs_verify = true;
            thread::sleep(Duration::from_millis(50));
        }
    }

    let _ = conn.send(sess_id, EXT_SESS_DESTROY, WlWriter::new());
    ReusableShm::destroy(&mut cached, conn);
    Ok(0)
}

fn decode_shm_to_rgba(
    data: &[u8],
    width: u32,
    height: u32,
    stride: u32,
    format: u32,
    y_invert: bool,
) -> Result<RgbaImage> {
    let mut img = RgbaImage::new(width, height);
    for y in 0..height {
        let src_y = if y_invert { height - 1 - y } else { y };
        let row_start = (src_y as usize) * (stride as usize);
        for x in 0..width {
            let px = match format {
                WL_SHM_FORMAT_ARGB8888 | WL_SHM_FORMAT_XRGB8888 => {
                    let off = row_start + (x as usize) * 4;
                    if off + 4 > data.len() {
                        Rgba([0, 0, 0, 255])
                    } else {
                        let b = data[off];
                        let g = data[off + 1];
                        let r = data[off + 2];
                        let a = if format == WL_SHM_FORMAT_ARGB8888 {
                            data[off + 3]
                        } else {
                            255
                        };
                        Rgba([r, g, b, a])
                    }
                }
                WL_SHM_FORMAT_ABGR8888 | WL_SHM_FORMAT_XBGR8888 => {
                    let off = row_start + (x as usize) * 4;
                    if off + 4 > data.len() {
                        Rgba([0, 0, 0, 255])
                    } else {
                        let r = data[off];
                        let g = data[off + 1];
                        let b = data[off + 2];
                        let a = if format == WL_SHM_FORMAT_ABGR8888 {
                            data[off + 3]
                        } else {
                            255
                        };
                        Rgba([r, g, b, a])
                    }
                }
                WL_SHM_FORMAT_XRGB2101010 | WL_SHM_FORMAT_ARGB2101010 => {
                    let off = row_start + (x as usize) * 4;
                    if off + 4 > data.len() {
                        Rgba([0, 0, 0, 255])
                    } else {
                        let v = u32::from_le_bytes(data[off..off + 4].try_into().unwrap());
                        let b = ((v & 0x3ff) >> 2) as u8;
                        let g = (((v >> 10) & 0x3ff) >> 2) as u8;
                        let r = (((v >> 20) & 0x3ff) >> 2) as u8;
                        Rgba([r, g, b, 255])
                    }
                }
                WL_SHM_FORMAT_XBGR2101010 | WL_SHM_FORMAT_ABGR2101010 => {
                    let off = row_start + (x as usize) * 4;
                    if off + 4 > data.len() {
                        Rgba([0, 0, 0, 255])
                    } else {
                        let v = u32::from_le_bytes(data[off..off + 4].try_into().unwrap());
                        let r = ((v & 0x3ff) >> 2) as u8;
                        let g = (((v >> 10) & 0x3ff) >> 2) as u8;
                        let b = (((v >> 20) & 0x3ff) >> 2) as u8;
                        Rgba([r, g, b, 255])
                    }
                }
                WL_SHM_FORMAT_RGB888 => {
                    let off = row_start + (x as usize) * 3;
                    if off + 3 > data.len() {
                        Rgba([0, 0, 0, 255])
                    } else {
                        Rgba([data[off + 2], data[off + 1], data[off], 255])
                    }
                }
                WL_SHM_FORMAT_BGR888 => {
                    let off = row_start + (x as usize) * 3;
                    if off + 3 > data.len() {
                        Rgba([0, 0, 0, 255])
                    } else {
                        Rgba([data[off], data[off + 1], data[off + 2], 255])
                    }
                }
                other => bail!("unsupported Wayland SHM pixel format 0x{other:08x}"),
            };
            img.put_pixel(x, y, px);
        }
    }
    Ok(img)
}

fn capture_via_wlr(
    conn: &mut WlConnection,
    shm_id: u32,
    sc_mgr_id: u32,
    sc_mgr_ver: u32,
    output_id: u32,
    output_transform: u32,
    region: Option<(i32, i32, i32, i32)>,
) -> Result<RgbaImage> {
    let frame_id = conn.next_id();
    let mut w = WlWriter::new();
    if let Some((x, y, rw, rh)) = region {
        w.u32(frame_id)
            .i32(0)
            .u32(output_id)
            .i32(x)
            .i32(y)
            .i32(rw)
            .i32(rh);
        conn.send(sc_mgr_id, WLR_SC_CAPTURE_REGION, w)?;
    } else {
        w.u32(frame_id).i32(0).u32(output_id);
        conn.send(sc_mgr_id, WLR_SC_CAPTURE_OUTPUT, w)?;
    }

    let mut fmt = 0u32;
    let mut width = 0u32;
    let mut height = 0u32;
    let mut stride = 0u32;
    let mut got_buf = false;
    let wait_buffer_done = sc_mgr_ver >= 3;

    for _ in 0..256 {
        let ev = conn.recv_message()?;
        WlConnection::check_display_error(&ev)?;
        if ev.object_id == frame_id {
            match ev.opcode {
                WLR_SC_EV_BUFFER => {
                    let mut r = WlReader::new(&ev.payload);
                    let cand_fmt = r.u32()?;
                    let cand_w = r.u32()?;
                    let cand_h = r.u32()?;
                    let cand_s = r.u32()?;
                    if !got_buf
                        || (!is_supported_shm_format(fmt) && is_supported_shm_format(cand_fmt))
                    {
                        fmt = cand_fmt;
                        width = cand_w;
                        height = cand_h;
                        stride = cand_s;
                        got_buf = true;
                    }
                    if !wait_buffer_done {
                        break;
                    }
                }
                WLR_SC_EV_BUFFER_DONE if wait_buffer_done => break,
                WLR_SC_EV_FAILED => bail!("zwlr_screencopy frame failed before buffer"),
                _ => {}
            }
        }
    }
    if !got_buf || width == 0 || height == 0 {
        bail!("zwlr_screencopy did not receive buffer metadata");
    }

    let size = (stride as usize) * (height as usize);
    let shm = ShmBuffer::new("alis-screencopy", size)?;
    let pool_id = conn.next_id();
    let mut pw = WlWriter::new();
    pw.u32(pool_id).fd(shm.raw_fd()).i32(size as i32);
    conn.send(shm_id, WL_SHM_CREATE_POOL, pw)?;

    let buf_id = conn.next_id();
    let mut bw = WlWriter::new();
    bw.u32(buf_id)
        .i32(0)
        .i32(width as i32)
        .i32(height as i32)
        .i32(stride as i32)
        .u32(fmt);
    conn.send(pool_id, WL_SHM_POOL_CREATE_BUFFER, bw)?;

    let mut cw = WlWriter::new();
    cw.u32(buf_id);
    conn.send(frame_id, WLR_SC_FRAME_COPY, cw)?;

    let mut flags = 0u32;
    loop {
        let ev = conn.recv_message()?;
        WlConnection::check_display_error(&ev)?;
        if ev.object_id == frame_id {
            match ev.opcode {
                WLR_SC_EV_FLAGS => {
                    let mut r = WlReader::new(&ev.payload);
                    flags = r.u32().unwrap_or(0);
                }
                WLR_SC_EV_READY => break,
                WLR_SC_EV_FAILED => bail!("zwlr_screencopy copy failed"),
                _ => {}
            }
        }
    }

    let raw_img = decode_shm_to_rgba(shm.as_slice(), width, height, stride, fmt, (flags & 1) != 0)?;
    let img = apply_wl_transform(raw_img, output_transform);
    let _ = conn.send(frame_id, WLR_SC_FRAME_DESTROY, WlWriter::new());
    let _ = conn.send(buf_id, WL_BUFFER_DESTROY, WlWriter::new());
    let _ = conn.send(pool_id, WL_SHM_POOL_DESTROY, WlWriter::new());
    Ok(img)
}

fn capture_via_ext_copy(
    conn: &mut WlConnection,
    shm_id: u32,
    cap_mgr_id: u32,
    src_mgr_id: u32,
    output_id: u32,
) -> Result<RgbaImage> {
    let src_id = conn.next_id();
    let mut sw = WlWriter::new();
    sw.u32(src_id).u32(output_id);
    conn.send(src_mgr_id, EXT_SRC_CREATE_SOURCE, sw)?;
    let res = capture_ext_source(conn, shm_id, cap_mgr_id, src_id);
    let _ = conn.send(src_id, EXT_CAPTURE_SRC_DESTROY, WlWriter::new());
    res
}

fn capture_ext_source(
    conn: &mut WlConnection,
    shm_id: u32,
    cap_mgr_id: u32,
    src_id: u32,
) -> Result<RgbaImage> {
    let sess_id = conn.next_id();
    let mut sew = WlWriter::new();
    sew.u32(sess_id).u32(src_id).u32(0);
    conn.send(cap_mgr_id, EXT_CAP_CREATE_SESSION, sew)?;

    let mut width = 0u32;
    let mut height = 0u32;
    let mut formats = Vec::new();
    loop {
        let ev = conn.recv_message()?;
        WlConnection::check_display_error(&ev)?;
        if ev.object_id == sess_id {
            match ev.opcode {
                EXT_SESS_EV_BUFFER_SIZE => {
                    let mut r = WlReader::new(&ev.payload);
                    width = r.u32()?;
                    height = r.u32()?;
                }
                EXT_SESS_EV_SHM_FORMAT => {
                    let mut r = WlReader::new(&ev.payload);
                    formats.push(r.u32()?);
                }
                EXT_SESS_EV_STOPPED => bail!("ext_image_copy_capture session stopped"),
                EXT_SESS_EV_DONE => break,
                _ => {}
            }
        }
    }

    if width == 0 || height == 0 {
        bail!("ext_image_copy_capture returned zero buffer size");
    }

    let preferred = [
        WL_SHM_FORMAT_XRGB8888,
        WL_SHM_FORMAT_ARGB8888,
        WL_SHM_FORMAT_XBGR8888,
        WL_SHM_FORMAT_ABGR8888,
        WL_SHM_FORMAT_XRGB2101010,
        WL_SHM_FORMAT_ARGB2101010,
        WL_SHM_FORMAT_XBGR2101010,
        WL_SHM_FORMAT_ABGR2101010,
        WL_SHM_FORMAT_RGB888,
        WL_SHM_FORMAT_BGR888,
    ];
    let fmt = preferred
        .iter()
        .copied()
        .find(|f| formats.contains(f))
        .or_else(|| formats.first().copied())
        .ok_or_else(|| anyhow!("ext_image_copy_capture offered no supported SHM format"))?;
    let stride = width * bytes_per_pixel(fmt);
    let size = (stride as usize) * (height as usize);
    let shm = ShmBuffer::new("alis-ext-capture", size)?;

    let pool_id = conn.next_id();
    let mut pw = WlWriter::new();
    pw.u32(pool_id).fd(shm.raw_fd()).i32(size as i32);
    conn.send(shm_id, WL_SHM_CREATE_POOL, pw)?;

    let buf_id = conn.next_id();
    let mut bw = WlWriter::new();
    bw.u32(buf_id)
        .i32(0)
        .i32(width as i32)
        .i32(height as i32)
        .i32(stride as i32)
        .u32(fmt);
    conn.send(pool_id, WL_SHM_POOL_CREATE_BUFFER, bw)?;

    let frame_id = conn.next_id();
    let mut fw = WlWriter::new();
    fw.u32(frame_id);
    conn.send(sess_id, EXT_SESS_CREATE_FRAME, fw)?;

    let mut aw = WlWriter::new();
    aw.u32(buf_id);
    conn.send(frame_id, EXT_FRAME_ATTACH_BUFFER, aw)?;

    let mut dw = WlWriter::new();
    dw.i32(0).i32(0).i32(width as i32).i32(height as i32);
    conn.send(frame_id, EXT_FRAME_DAMAGE_BUFFER, dw)?;

    conn.send(frame_id, EXT_FRAME_CAPTURE, WlWriter::new())?;

    let mut transform = 0u32;
    loop {
        let ev = conn.recv_message()?;
        WlConnection::check_display_error(&ev)?;
        if ev.object_id == frame_id {
            match ev.opcode {
                EXT_FRAME_EV_TRANSFORM => {
                    let mut r = WlReader::new(&ev.payload);
                    transform = r.u32().unwrap_or(0);
                }
                EXT_FRAME_EV_READY => break,
                EXT_FRAME_EV_FAILED => bail!("ext_image_copy_capture frame failed"),
                _ => {}
            }
        }
    }

    let raw_img = decode_shm_to_rgba(shm.as_slice(), width, height, stride, fmt, false)?;
    let img = apply_wl_transform(raw_img, transform);
    let _ = conn.send(frame_id, EXT_FRAME_DESTROY, WlWriter::new());
    let _ = conn.send(sess_id, EXT_SESS_DESTROY, WlWriter::new());
    let _ = conn.send(buf_id, WL_BUFFER_DESTROY, WlWriter::new());
    let _ = conn.send(pool_id, WL_SHM_POOL_DESTROY, WlWriter::new());
    Ok(img)
}

#[derive(Default)]
struct ToplevelEntry {
    identifier: String,
    closed: bool,
}

fn collect_foreign_toplevel_identifiers(
    list_id: u32,
    events: &[alis_wayland::WlMessage],
) -> (Vec<(u32, String, bool)>, bool) {
    let mut entries: HashMap<u32, ToplevelEntry> = HashMap::new();
    let mut order: Vec<u32> = Vec::new();
    let mut finished = false;
    for ev in events {
        if ev.object_id == list_id {
            match ev.opcode {
                EXT_FT_LIST_EV_TOPLEVEL => {
                    if let Ok(hid) = WlReader::new(&ev.payload).u32() {
                        entries.entry(hid).or_default();
                        order.push(hid);
                    }
                }
                EXT_FT_LIST_EV_FINISHED => {
                    finished = true;
                }
                _ => {}
            }
        } else if let Some(entry) = entries.get_mut(&ev.object_id) {
            match ev.opcode {
                EXT_FT_HANDLE_EV_IDENTIFIER => {
                    if let Ok(ident) = WlReader::new(&ev.payload).string() {
                        entry.identifier = ident;
                    }
                }
                EXT_FT_HANDLE_EV_CLOSED => {
                    entry.closed = true;
                }
                _ => {}
            }
        }
    }
    let collected = order
        .into_iter()
        .filter_map(|hid| {
            entries
                .remove(&hid)
                .map(|e| (hid, e.identifier, e.closed))
        })
        .collect();
    (collected, finished)
}

fn write_screencopy_output(mut rgba: RgbaImage, args: &ScreencopyArgs) -> Result<i32> {
    if let Some(scale) = args.scale
        && scale > 0.0
        && (scale - 1.0).abs() > 0.001
    {
        let nw = ((rgba.width() as f64) * scale).round().max(1.0) as u32;
        let nh = ((rgba.height() as f64) * scale).round().max(1.0) as u32;
        rgba = DynamicImage::ImageRgba8(rgba)
            .resize_exact(nw, nh, FilterType::Triangle)
            .to_rgba8();
    }

    if args.luma {
        let mut sum = 0.0_f64;
        let count = (rgba.width() as f64) * (rgba.height() as f64);
        for px in rgba.pixels() {
            sum += (0.2126 * px[0] as f64 + 0.7152 * px[1] as f64 + 0.0722 * px[2] as f64) / 255.0;
        }
        let pct = if count > 0.0 {
            (sum / count) * 100.0
        } else {
            0.0
        };
        println!("{pct:.4}");
        return Ok(0);
    }

    let dest = args.destination.as_deref().unwrap_or("-");
    let dyn_img = DynamicImage::ImageRgba8(rgba);
    let fmt = match args.format.to_ascii_lowercase().as_str() {
        "jpg" | "jpeg" => ImageFormat::Jpeg,
        "ppm" | "pnm" => ImageFormat::Pnm,
        _ => ImageFormat::Png,
    };

    if dest == "-" {
        let mut out = Cursor::new(Vec::new());
        if matches!(fmt, ImageFormat::Jpeg | ImageFormat::Pnm) {
            DynamicImage::ImageRgb8(dyn_img.to_rgb8()).write_to(&mut out, fmt)?;
        } else {
            dyn_img.write_to(&mut out, fmt)?;
        }
        io::stdout().write_all(&out.into_inner())?;
        return Ok(0);
    }

    let dest_path = Path::new(dest);
    if let Some(parent) = dest_path.parent()
        && !parent.as_os_str().is_empty()
    {
        fs::create_dir_all(parent)?;
    }
    let tmp = dest_path.with_extension(format!("alis-{}.tmp", std::process::id()));
    if matches!(fmt, ImageFormat::Jpeg | ImageFormat::Pnm) {
        dyn_img
            .to_rgb8()
            .save_with_format(&tmp, fmt)
            .with_context(|| format!("write {}", dest_path.display()))?;
    } else {
        dyn_img
            .save_with_format(&tmp, fmt)
            .with_context(|| format!("write {}", dest_path.display()))?;
    }
    fs::rename(&tmp, dest_path)?;
    Ok(0)
}

fn capture_window_toplevel(
    conn: &mut WlConnection,
    registry: u32,
    globals: &[alis_wayland::WlGlobal],
    shm_id: u32,
    target_id: &str,
    args: &ScreencopyArgs,
) -> Result<i32> {
    let Some(list_g) = globals
        .iter()
        .find(|g| g.interface == "ext_foreign_toplevel_list_v1")
        .cloned()
    else {
        eprintln!("ext_foreign_toplevel_capture_unavailable");
        return Ok(3);
    };
    let Some(src_g) = globals
        .iter()
        .find(|g| g.interface == "ext_foreign_toplevel_image_capture_source_manager_v1")
        .cloned()
    else {
        eprintln!("ext_foreign_toplevel_capture_unavailable");
        return Ok(3);
    };
    let Some(cap_g) = globals
        .iter()
        .find(|g| g.interface == "ext_image_copy_capture_manager_v1")
        .cloned()
    else {
        eprintln!("ext_foreign_toplevel_capture_unavailable");
        return Ok(3);
    };

    let list_id = conn.bind_global(registry, list_g.name, "ext_foreign_toplevel_list_v1", 1)?;
    let src_mgr_id = conn.bind_global(
        registry,
        src_g.name,
        "ext_foreign_toplevel_image_capture_source_manager_v1",
        1,
    )?;
    let cap_id = conn.bind_global(registry, cap_g.name, "ext_image_copy_capture_manager_v1", 1)?;

    let evs = conn.roundtrip()?;
    let (collected, _) = collect_foreign_toplevel_identifiers(list_id, &evs);
    let wanted = target_id.trim();
    let matched_hid = collected
        .iter()
        .find(|(_, ident, closed)| !closed && ident.trim() == wanted)
        .map(|(hid, _, _)| *hid);

    for (hid, _, _) in &collected {
        if Some(*hid) != matched_hid {
            let _ = conn.send(*hid, EXT_FT_HANDLE_DESTROY, WlWriter::new());
        }
    }

    let Some(target_hid) = matched_hid else {
        let _ = conn.send(list_id, EXT_FT_LIST_STOP, WlWriter::new());
        let _ = conn.send(list_id, EXT_FT_LIST_DESTROY, WlWriter::new());
        let _ = conn.send(src_mgr_id, EXT_FT_SRC_DESTROY, WlWriter::new());
        eprintln!("window_not_found: {wanted}");
        return Ok(2);
    };

    let src_id = conn.next_id();
    let mut sw = WlWriter::new();
    sw.u32(src_id).u32(target_hid);
    conn.send(src_mgr_id, EXT_FT_SRC_CREATE_SOURCE, sw)?;
    let cap_res = capture_ext_source(conn, shm_id, cap_id, src_id);
    let _ = conn.send(src_id, EXT_CAPTURE_SRC_DESTROY, WlWriter::new());
    let _ = conn.send(target_hid, EXT_FT_HANDLE_DESTROY, WlWriter::new());
    let _ = conn.send(list_id, EXT_FT_LIST_STOP, WlWriter::new());
    let _ = conn.send(list_id, EXT_FT_LIST_DESTROY, WlWriter::new());
    let _ = conn.send(src_mgr_id, EXT_FT_SRC_DESTROY, WlWriter::new());
    let rgba = cap_res?;
    write_screencopy_output(rgba, args)
}

pub fn run(args: ScreencopyArgs) -> Result<i32> {
    let mut conn = WlConnection::connect()?;
    let (registry, globals) = conn.get_globals()?;
    let shm_g = globals
        .iter()
        .find(|g| g.interface == "wl_shm")
        .ok_or_else(|| anyhow!("compositor missing wl_shm"))?
        .clone();
    let shm_id = conn.bind_global(registry, shm_g.name, "wl_shm", 1)?;

    if let Some(ref target_win_id) = args.window_id {
        return capture_window_toplevel(
            &mut conn,
            registry,
            &globals,
            shm_id,
            target_win_id,
            &args,
        );
    }

    let mut outputs: HashMap<u32, OutputInfo> = HashMap::new();
    let mut output_order: Vec<u32> = Vec::new();
    for g in globals.iter().filter(|g| g.interface == "wl_output") {
        let id = conn.bind_global(registry, g.name, "wl_output", g.version.min(4))?;
        outputs.insert(
            id,
            OutputInfo {
                id,
                scale: 1,
                ..Default::default()
            },
        );
        output_order.push(id);
    }

    let mut xdg_to_output: HashMap<u32, u32> = HashMap::new();
    if let Some(xdg_g) = globals
        .iter()
        .find(|g| g.interface == "zxdg_output_manager_v1")
        .cloned()
    {
        let xdg_mgr = conn.bind_global(
            registry,
            xdg_g.name,
            "zxdg_output_manager_v1",
            xdg_g.version.min(3),
        )?;
        for &out_id in &output_order {
            let xdg_out_id = conn.next_id();
            let mut xw = WlWriter::new();
            xw.u32(xdg_out_id).u32(out_id);
            conn.send(xdg_mgr, ZXDG_OUT_MGR_GET_OUTPUT, xw)?;
            xdg_to_output.insert(xdg_out_id, out_id);
        }
    }

    let evs = conn.roundtrip()?;
    for ev in evs {
        if let Some(info) = outputs.get_mut(&ev.object_id) {
            let mut r = WlReader::new(&ev.payload);
            match ev.opcode {
                WL_OUTPUT_EV_GEOMETRY => {
                    if let Ok(geom) = parse_wl_output_geometry(&ev.payload) {
                        info.transform = geom.transform;
                        if !info.has_logical_position {
                            info.x = geom.x;
                            info.y = geom.y;
                        }
                    }
                }
                WL_OUTPUT_EV_MODE => {
                    if let (Ok(flags), Ok(w), Ok(h)) = (r.u32(), r.i32(), r.i32())
                        && (flags & 1) != 0
                    {
                        info.width = w;
                        info.height = h;
                    }
                }
                WL_OUTPUT_EV_SCALE => {
                    if let Ok(s) = r.i32() {
                        info.scale = s.max(1);
                    }
                }
                WL_OUTPUT_EV_NAME => {
                    if let Ok(name) = r.string() {
                        info.name = name;
                    }
                }
                _ => {}
            }
        } else if let Some(&out_id) = xdg_to_output.get(&ev.object_id)
            && let Some(info) = outputs.get_mut(&out_id)
        {
            let mut r = WlReader::new(&ev.payload);
            match ev.opcode {
                ZXDG_OUT_EV_LOGICAL_POS => {
                    if let (Ok(x), Ok(y)) = (r.i32(), r.i32()) {
                        info.x = x;
                        info.y = y;
                        info.has_logical_position = true;
                    }
                }
                ZXDG_OUT_EV_LOGICAL_SIZE => {
                    if let (Ok(w), Ok(h)) = (r.i32(), r.i32()) {
                        info.logical_width = w;
                        info.logical_height = h;
                    }
                }
                ZXDG_OUT_EV_NAME => {
                    if info.name.is_empty()
                        && let Ok(name) = r.string()
                    {
                        info.name = name;
                    }
                }
                _ => {}
            }
        }
    }

    let region = args
        .geometry
        .as_deref()
        .map(parse_slurp_geometry)
        .transpose()?;

    let ordered_outputs: Vec<OutputInfo> = output_order
        .iter()
        .filter_map(|id| outputs.get(id).cloned())
        .collect();

    let selected = if let Some(ref want_name) = args.output_name {
        ordered_outputs
            .iter()
            .find(|o| o.name == *want_name)
            .cloned()
            .ok_or_else(|| anyhow!("Wayland output not found: {want_name}"))?
    } else {
        select_output_for_region(&ordered_outputs, region)
            .ok_or_else(|| anyhow!("no Wayland outputs available"))?
    };

    let local_region = compute_local_region(&selected, region);

    let wlr_global = globals
        .iter()
        .find(|g| g.interface == "zwlr_screencopy_manager_v1")
        .cloned();
    let ext_globals = match (
        globals
            .iter()
            .find(|g| g.interface == "ext_image_copy_capture_manager_v1")
            .cloned(),
        globals
            .iter()
            .find(|g| g.interface == "ext_output_image_capture_source_manager_v1")
            .cloned(),
    ) {
        (Some(cap_g), Some(src_g)) => Some((cap_g, src_g)),
        _ => None,
    };

    // Fast path for persistent streaming luma watcher (--watch) and full-output oneshot --luma:
    // compute strided lightness directly on the raw SHM buffer without allocating an RgbaImage.
    if args.watch {
        let peak_weight = args.peak_weight.unwrap_or(0.40);
        if let Some(wlr_g) = wlr_global {
            let bound_ver = wlr_g.version.min(3);
            let mgr_id = conn.bind_global(
                registry,
                wlr_g.name,
                "zwlr_screencopy_manager_v1",
                bound_ver,
            )?;
            return watch_luma_wlr(
                &mut conn,
                shm_id,
                mgr_id,
                bound_ver,
                selected.id,
                &args,
                peak_weight,
            );
        } else if let Some((cap_g, src_g)) = ext_globals {
            let cap_id =
                conn.bind_global(registry, cap_g.name, "ext_image_copy_capture_manager_v1", 1)?;
            let src_id = conn.bind_global(
                registry,
                src_g.name,
                "ext_output_image_capture_source_manager_v1",
                1,
            )?;
            return watch_luma_ext(
                &mut conn,
                shm_id,
                cap_id,
                src_id,
                selected.id,
                &args,
                peak_weight,
            );
        } else {
            bail!(
                "compositor supports neither zwlr_screencopy_manager_v1 nor ext_image_copy_capture_manager_v1"
            );
        }
    }

    if args.luma && local_region.is_none()
        && let Some(wlr_g) = wlr_global.clone()
    {
        let bound_ver = wlr_g.version.min(3);
        let mgr_id = conn.bind_global(
            registry,
            wlr_g.name,
            "zwlr_screencopy_manager_v1",
            bound_ver,
        )?;
        let mut cached = None;
        let mut noop_ctrl = WatchControl::disabled();
        let pct = capture_luma_via_wlr_once(
            &mut conn,
            shm_id,
            mgr_id,
            bound_ver,
            selected.id,
            &mut cached,
            false,
            None,
            args.scale,
            args.peak_weight.unwrap_or(0.0),
            &mut noop_ctrl,
        )?
        .map(|(v, _)| v)
        .unwrap_or(0.0);
        ReusableShm::destroy(&mut cached, &mut conn);
        println!("{pct:.4}");
        return Ok(0);
    }

    let rgba = if let Some(wlr_g) = wlr_global {
        let bound_ver = wlr_g.version.min(3);
        let mgr_id = conn.bind_global(
            registry,
            wlr_g.name,
            "zwlr_screencopy_manager_v1",
            bound_ver,
        )?;
        capture_via_wlr(
            &mut conn,
            shm_id,
            mgr_id,
            bound_ver,
            selected.id,
            selected.transform,
            local_region,
        )?
    } else if let Some((cap_g, src_g)) = ext_globals {
        let cap_id =
            conn.bind_global(registry, cap_g.name, "ext_image_copy_capture_manager_v1", 1)?;
        let src_id = conn.bind_global(
            registry,
            src_g.name,
            "ext_output_image_capture_source_manager_v1",
            1,
        )?;
        let full = capture_via_ext_copy(&mut conn, shm_id, cap_id, src_id, selected.id)?;
        if let Some(lr) = local_region {
            crop_logical_region(full, &selected, lr)
        } else {
            full
        }
    } else {
        bail!(
            "compositor supports neither zwlr_screencopy_manager_v1 nor ext_image_copy_capture_manager_v1"
        );
    };

    write_screencopy_output(rgba, &args)
}

#[cfg(test)]
mod tests {
    use super::{
        EXT_FT_HANDLE_EV_CLOSED, EXT_FT_HANDLE_EV_IDENTIFIER, EXT_FT_LIST_EV_FINISHED,
        EXT_FT_LIST_EV_TOPLEVEL, OutputInfo, WatchPacerState, apply_wl_transform,
        collect_foreign_toplevel_identifiers, compute_local_region, compute_shm_luma,
        compute_shm_luma_and_hash, crop_logical_region, decode_shm_to_rgba, parse_slurp_geometry,
        parse_wl_output_geometry, select_output_for_region,
    };
    use image::{DynamicImage, RgbaImage};
    use alis_wayland::{
        WL_SHM_FORMAT_ABGR8888, WL_SHM_FORMAT_BGR888, WL_SHM_FORMAT_RGB888,
        WL_SHM_FORMAT_XRGB2101010, WL_SHM_FORMAT_XRGB8888, WlMessage, WlWriter,
    };
    use std::time::{Duration, Instant};

    #[test]
    fn collects_foreign_toplevel_identifiers_and_closed_flags() {
        let mut w_top1 = WlWriter::new();
        w_top1.u32(0xff00_0001);
        let mut w_ident1 = WlWriter::new();
        w_ident1.string("42");

        let mut w_top2 = WlWriter::new();
        w_top2.u32(0xff00_0002);
        let mut w_ident2 = WlWriter::new();
        w_ident2.string("99");

        let events = vec![
            WlMessage {
                object_id: 10,
                opcode: EXT_FT_LIST_EV_TOPLEVEL,
                payload: w_top1.into_parts().0,
                fds: vec![],
            },
            WlMessage {
                object_id: 0xff00_0001,
                opcode: EXT_FT_HANDLE_EV_IDENTIFIER,
                payload: w_ident1.into_parts().0,
                fds: vec![],
            },
            WlMessage {
                object_id: 10,
                opcode: EXT_FT_LIST_EV_TOPLEVEL,
                payload: w_top2.into_parts().0,
                fds: vec![],
            },
            WlMessage {
                object_id: 0xff00_0002,
                opcode: EXT_FT_HANDLE_EV_IDENTIFIER,
                payload: w_ident2.into_parts().0,
                fds: vec![],
            },
            WlMessage {
                object_id: 0xff00_0002,
                opcode: EXT_FT_HANDLE_EV_CLOSED,
                payload: vec![],
                fds: vec![],
            },
            WlMessage {
                object_id: 10,
                opcode: EXT_FT_LIST_EV_FINISHED,
                payload: vec![],
                fds: vec![],
            },
        ];

        let (list, finished) = collect_foreign_toplevel_identifiers(10, &events);
        assert!(finished);
        assert_eq!(list.len(), 2);
        assert_eq!(list[0], (0xff00_0001, "42".to_string(), false));
        assert_eq!(list[1], (0xff00_0002, "99".to_string(), true));
    }

    #[test]
    fn parses_slurp_geometry_and_decodes_xrgb() {
        assert_eq!(
            parse_slurp_geometry("10,20 300x200").unwrap(),
            (10, 20, 300, 200)
        );
        // XRGB8888 in little-endian memory: B, G, R, X
        let raw = vec![10, 20, 30, 0, 40, 50, 60, 0];
        let img = decode_shm_to_rgba(&raw, 2, 1, 8, WL_SHM_FORMAT_XRGB8888, false).unwrap();
        assert_eq!(img.get_pixel(0, 0).0, [30, 20, 10, 255]);
        assert_eq!(img.get_pixel(1, 0).0, [60, 50, 40, 255]);
    }

    #[test]
    fn strided_shm_luma_handles_uniform_formats_and_partial_bright_windows() {
        // Uniform white (XRGB8888) == 100 regardless of peak_weight
        let white = vec![255u8; 40 * 20 * 4];
        let (w_mean, h1) =
            compute_shm_luma_and_hash(&white, 40, 20, 40 * 4, WL_SHM_FORMAT_XRGB8888, Some(0.25), 0.0)
                .unwrap();
        let (w_peak, h2) =
            compute_shm_luma_and_hash(&white, 40, 20, 40 * 4, WL_SHM_FORMAT_XRGB8888, Some(0.25), 0.40)
                .unwrap();
        assert!((w_mean - 100.0).abs() < 0.01);
        assert!((w_peak - 100.0).abs() < 0.01);
        assert_eq!(h1, h2);

        // Changing a single sampled pixel flips hash
        let mut white_mod = white.clone();
        white_mod[0] = 0;
        let (_, h3) = compute_shm_luma_and_hash(
            &white_mod,
            40,
            20,
            40 * 4,
            WL_SHM_FORMAT_XRGB8888,
            Some(0.25),
            0.40,
        )
        .unwrap();
        assert_ne!(h1, h3);

        // Uniform dark (#080808 in ABGR8888) ~ 3.137%
        let dark = vec![8u8; 40 * 20 * 4];
        let d_val =
            compute_shm_luma(&dark, 40, 20, 40 * 4, WL_SHM_FORMAT_ABGR8888, Some(0.25), 0.40)
                .unwrap();
        assert!((d_val - (8.0 / 255.0 * 100.0)).abs() < 0.25);

        // 10-bit white (XRGB2101010): 0x3fffffff
        let mut raw10 = Vec::with_capacity(16 * 4);
        for _ in 0..16 {
            raw10.extend_from_slice(&0x3fff_ffff_u32.to_le_bytes());
        }
        let l10 = compute_shm_luma(&raw10, 4, 4, 16, WL_SHM_FORMAT_XRGB2101010, None, 0.0).unwrap();
        assert!((l10 - 100.0).abs() < 0.1);

        // RGB888 & BGR888 green channel dominance check: [B=0, G=255, R=0] -> ~71.52%
        let mut raw24 = Vec::with_capacity(9 * 3);
        for _ in 0..9 {
            raw24.extend_from_slice(&[0u8, 255u8, 0u8]);
        }
        let lg = compute_shm_luma(&raw24, 3, 3, 9, WL_SHM_FORMAT_RGB888, None, 0.0).unwrap();
        assert!((lg - 71.52).abs() < 0.2);
        let lg_bgr = compute_shm_luma(&raw24, 3, 3, 9, WL_SHM_FORMAT_BGR888, None, 0.0).unwrap();
        assert!((lg_bgr - 71.52).abs() < 0.2);

        // 25% bright white opening window on a 10% dark desktop:
        // pure mean = 32.5%, peak-weighted (0.40) catches it early at ~59.5%!
        let mut mixed = vec![26u8; 100 * 4]; // ~10.2%
        for i in 0..25 {
            mixed[i * 4] = 255;
            mixed[i * 4 + 1] = 255;
            mixed[i * 4 + 2] = 255;
        }
        let mean_only =
            compute_shm_luma(&mixed, 10, 10, 40, WL_SHM_FORMAT_XRGB8888, None, 0.0).unwrap();
        let with_peak =
            compute_shm_luma(&mixed, 10, 10, 40, WL_SHM_FORMAT_XRGB8888, None, 0.40).unwrap();
        assert!(mean_only < 36.0 && with_peak > 55.0, "mean={mean_only} peak={with_peak}");

        // Small 5% bright badge on 10% dark desktop stays below 30% threshold
        let mut badge = vec![26u8; 100 * 4];
        for i in 0..5 {
            badge[i * 4] = 255;
            badge[i * 4 + 1] = 255;
            badge[i * 4 + 2] = 255;
        }
        let badge_luma =
            compute_shm_luma(&badge, 10, 10, 40, WL_SHM_FORMAT_XRGB8888, None, 0.40).unwrap();
        assert!(badge_luma < 26.0, "small badge must not false-trigger: {badge_luma}");
    }

    #[test]
    fn watch_pacer_catches_trailing_frames_auto_bursts_and_parks_when_static() {
        let mut pacer = WatchPacerState::new();
        let t0 = Instant::now();
        let steady = Duration::from_millis(120);

        // Initial frame must schedule trailing verify sleep
        let (sleep1, dur1) = pacer.on_sample(t0, 12.0, 0x1111, false, steady);
        assert!(sleep1 && pacer.needs_verify && dur1 == steady);

        // Unchanged hash after burst window drops straight to copy_with_damage with 0 sleep
        let (sleep2, dur2) =
            pacer.on_sample(t0 + Duration::from_millis(120), 12.0, 0x1111, false, steady);
        assert!(!sleep2 && !pacer.needs_verify && dur2.is_zero());

        // Large luma jump (flash onset) self-boosts pacing to <= 33ms without IPC
        let (sleep3, dur3) =
            pacer.on_sample(t0 + Duration::from_millis(600), 75.0, 0x2222, false, steady);
        assert!(sleep3 && pacer.needs_verify && dur3 <= Duration::from_millis(33));

        // After auto-burst expires, subtle scrolling changes pace at base interval without spinning
        let t_late = t0 + Duration::from_millis(1200);
        let (sleep4, dur4) = pacer.on_sample(t_late, 75.1, 0x3333, false, steady);
        assert!(sleep4 && pacer.needs_verify && dur4 == steady);

        // Same pixels again -> parks cleanly in copy_with_damage
        let (sleep5, _) = pacer.on_sample(t_late + steady, 75.1, 0x3333, false, steady);
        assert!(!sleep5 && !pacer.needs_verify);
    }

    fn forward_wl_buffer_transform(logical: &RgbaImage, transform: u32) -> RgbaImage {
        let dyn_img = DynamicImage::ImageRgba8(logical.clone());
        // Simulate Wayland compositor scanout buffer mapping from upright logical space:
        // 1=90 CCW, 2=180, 3=270 CCW, 4=fliph, 5=fliph+90CCW (involution),
        // 6=fliph+180 (involution), 7=fliph+270CCW (involution).
        let out = match transform {
            1 => dyn_img.rotate270(),
            2 => dyn_img.rotate180(),
            3 => dyn_img.rotate90(),
            4 => dyn_img.fliph(),
            5 => dyn_img.fliph().rotate270(),
            6 => dyn_img.fliph().rotate180(),
            7 => dyn_img.fliph().rotate90(),
            _ => dyn_img,
        };
        out.to_rgba8()
    }

    #[test]
    fn parses_wl_output_geometry_with_negative_offsets_and_all_transforms() {
        for expected_t in 0u32..=7 {
            let mut w = WlWriter::new();
            w.i32(-1920)
                .i32(-240)
                .i32(597)
                .i32(336)
                .i32(2)
                .string("Lenovo")
                .string("Monitor-X")
                .i32(expected_t as i32);
            let payload = w.into_parts().0;
            let parsed = parse_wl_output_geometry(&payload).expect("valid geometry");
            assert_eq!(parsed.x, -1920);
            assert_eq!(parsed.y, -240);
            assert_eq!(parsed.phys_w, 597);
            assert_eq!(parsed.phys_h, 336);
            assert_eq!(parsed.subpixel, 2);
            assert_eq!(parsed.make, "Lenovo");
            assert_eq!(parsed.model, "Monitor-X");
            assert_eq!(parsed.transform, expected_t);
        }

        // Invalid / out-of-range transform clamps safely to 0 (Normal)
        let mut bad = WlWriter::new();
        bad.i32(0)
            .i32(0)
            .i32(300)
            .i32(190)
            .i32(0)
            .string("Generic")
            .string("Panel")
            .i32(99);
        let bad_payload = bad.into_parts().0;
        let parsed_bad = parse_wl_output_geometry(&bad_payload).expect("clamped transform");
        assert_eq!(parsed_bad.transform, 0);
    }

    #[test]
    fn apply_wl_transform_restores_all_eight_transforms_pixel_for_pixel() {
        let mut logical = RgbaImage::new(5, 3);
        for y in 0..3u32 {
            for x in 0..5u32 {
                logical.put_pixel(x, y, image::Rgba([(x * 40 + 10) as u8, (y * 70 + 20) as u8, (x * 7 + y * 31) as u8, 255]));
            }
        }
        for t in 0u32..=7 {
            let scanout_buf = forward_wl_buffer_transform(&logical, t);
            let expected_buf_dims = if matches!(t, 1 | 3 | 5 | 7) { (3, 5) } else { (5, 3) };
            assert_eq!(scanout_buf.dimensions(), expected_buf_dims, "transform={t}");
            let restored = apply_wl_transform(scanout_buf, t);
            assert_eq!(restored.dimensions(), (5, 3), "restored dims transform={t}");
            assert_eq!(restored.as_raw(), logical.as_raw(), "pixel mismatch transform={t}");
        }
    }

    #[test]
    fn rotated_region_cropping_and_fractional_scale_preserve_exact_pixels() {
        // Construct a 1920x1200 logical landscape pattern, transform with each t in 0..8,
        // and verify transformed buffer + crop_logical_region matches logical crop at fractional scale 1.25.
        let mut upright = RgbaImage::new(16, 10);
        for y in 0..10u32 {
            for x in 0..16u32 {
                upright.put_pixel(x, y, image::Rgba([(x * 13) as u8, (y * 23) as u8, ((x + y) * 9) as u8, 255]));
            }
        }
        for t in 0u32..=7 {
            let raw_buf = forward_wl_buffer_transform(&upright, t);
            let transformed = apply_wl_transform(raw_buf, t);
            let out = OutputInfo {
                id: 1,
                name: "eDP-1".to_string(),
                x: -800,
                y: -200,
                has_logical_position: true,
                width: 16,
                height: 10,
                // Without xdg_output, eff_logical swaps on odd transforms; override scaled logical when testing crop:
                logical_width: 0,
                logical_height: 0,
                scale: 1,
                transform: t,
            };
            let swaps = matches!(t, 1 | 3 | 5 | 7);
            assert_eq!(out.eff_logical_width(), if swaps { 10 } else { 16 });
            assert_eq!(out.eff_logical_height(), if swaps { 16 } else { 10 });
            assert_eq!(transformed.dimensions(), (16, 10));

            let out_scaled = OutputInfo {
                logical_width: 12,
                logical_height: 8,
                width: 16,
                height: 10,
                ..out.clone()
            };
            let lr = compute_local_region(&out_scaled, Some((-800 + 3, -200 + 2, 6, 4))).unwrap();
            assert_eq!(lr, (3, 2, 6, 4));
            let cropped = crop_logical_region(transformed, &out_scaled, lr);
            assert_eq!(cropped.dimensions(), (8, 5));
            assert_eq!(cropped.get_pixel(0, 0), upright.get_pixel(4, 3));
        }
    }

    #[test]
    fn negative_and_positive_multi_monitor_selection_and_local_clamp() {
        let outputs = vec![
            OutputInfo {
                id: 1,
                name: "DP-Left".to_string(),
                x: -1920,
                y: 0,
                has_logical_position: true,
                width: 1920,
                height: 1200,
                logical_width: 1920,
                logical_height: 1200,
                scale: 1,
                transform: 0,
            },
            OutputInfo {
                id: 2,
                name: "DP-Portrait".to_string(),
                x: 0,
                y: -300,
                has_logical_position: true,
                width: 1920,
                height: 1080,
                logical_width: 1080,
                logical_height: 1920,
                scale: 1,
                transform: 1,
            },
            OutputInfo {
                id: 3,
                name: "HDMI-4K".to_string(),
                x: 1080,
                y: 0,
                has_logical_position: true,
                width: 3840,
                height: 2160,
                logical_width: 1920,
                logical_height: 1080,
                scale: 2,
                transform: 2,
            },
        ];

        // Completely on negative-X monitor
        let left_sel = select_output_for_region(&outputs, Some((-1600, 120, 400, 300))).unwrap();
        assert_eq!(left_sel.name, "DP-Left");
        assert_eq!(compute_local_region(&left_sel, Some((-1600, 120, 400, 300))), Some((320, 120, 400, 300)));

        // Negative-Y on rotated portrait center monitor
        let port_sel = select_output_for_region(&outputs, Some((100, -250, 500, 400))).unwrap();
        assert_eq!(port_sel.name, "DP-Portrait");
        assert_eq!(compute_local_region(&port_sel, Some((100, -250, 500, 400))), Some((100, 50, 500, 400)));

        // Spanning DP-Left and DP-Portrait, majority area on DP-Portrait
        let span_sel = select_output_for_region(&outputs, Some((-100, 100, 500, 200))).unwrap();
        assert_eq!(span_sel.name, "DP-Portrait");
        assert_eq!(compute_local_region(&span_sel, Some((-100, 100, 500, 200))), Some((0, 400, 400, 200)));

        // High-X scaled 4K output
        let right_sel = select_output_for_region(&outputs, Some((2000, 200, 600, 400))).unwrap();
        assert_eq!(right_sel.name, "HDMI-4K");
        assert_eq!(compute_local_region(&right_sel, Some((2000, 200, 600, 400))), Some((920, 200, 600, 400)));

        // Far outside left edge -> picks nearest monitor (DP-Left) rather than unrelated output
        let outside_sel = select_output_for_region(&outputs, Some((-2200, 300, 100, 100))).unwrap();
        assert_eq!(outside_sel.name, "DP-Left");
    }
}
