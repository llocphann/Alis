#!/usr/bin/env python3
"""wallfx_helper.py — Favourite-only Pocket-Dots (`perfil` / `contagio`) map helper for Alis.

Ported and adapted from diegoMalagrida/pocket-dots (`~/.local/bin/wallfx`):
- `contagio` (mode 0): 480x270 organic Dijkstra spread maps + smooth 16-bit glow maps,
  implemented in pure Python + Pillow (no numpy/opencv required for spread maps).
- `perfil` (mode 1): BiRefNet character silhouette cutout + signed distance field +
  dual-pen top-down contour stroke + roughened outward shockwave surface.
  Per user requirement, `wallfx` transitions and AI cutout baking apply **ONLY**
  to Favourite Wallpapers (`favourites.json`), never scanning all ~3,000 wallpapers.
"""
from __future__ import annotations

import colorsys
from contextlib import contextmanager
import hashlib
import heapq
import io
import json
import math
import os
import random
import re
import stat
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path

HOME = os.path.expanduser("~")
_MAX_COMPUTE_THREADS = max(1, min(4, (os.cpu_count() or 4) // 3))
for _env_key in (
    "OMP_NUM_THREADS",
    "OPENBLAS_NUM_THREADS",
    "MKL_NUM_THREADS",
    "NUMEXPR_NUM_THREADS",
    "VECLIB_MAXIMUM_THREADS",
    "OPENCV_FOR_THREADS_NUM",
):
    os.environ.setdefault(_env_key, str(_MAX_COMPUTE_THREADS))
XDG_CACHE = os.environ.get("XDG_CACHE_HOME") or os.path.join(HOME, ".cache")
XDG_DATA = os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local", "share")
XDG_STATE = os.environ.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state")

CACHE_DIR = os.environ.get("ALIS_WALLFX_CACHE_DIR") or os.path.join(XDG_CACHE, "alis-framework", "alis", "wallfx")
VENV_DIR = os.environ.get("ALIS_WALLFX_VENV_DIR") or os.path.join(XDG_DATA, "alis-framework", "alis", "wallfx-venv")
VENV_PY = os.path.join(VENV_DIR, "venv", "bin", "python")
DEFAULT_FAVOURITES = os.path.join(XDG_STATE, "alis-framework", "alis", "wallpaper-selector", "favourites.json")
LEGACY_DEFAULT_FAVOURITES = os.path.join(XDG_STATE, "quickshell", "user", "wallpaper-selector", "favourites.json")

GW, GH = 240, 135
POOL = 8
FIELD_MAX = 1280
SUBJECT_MASK_MAX = 1920
SD_RANGE = 16.0
WIDE = 48.0
PERFIL_SCHEMA_VERSION = 5
SUBJECT_MASK_SCHEMA_VERSION = 6
SUBJECT_MASK_LRU_MAX = 16
OV_CACHE_MAX_BYTES = 600 * 1024 * 1024
OV_CACHE_KEEP_MIN = 1
STATIC_EXTS = (".jpg", ".jpeg", ".png", ".webp", ".bmp")
GIF_EXTS = (".gif",)
VIDEO_EXTS = (".mp4", ".webm", ".mkv", ".avi", ".mov")
WALLFX_EXTS = STATIC_EXTS + GIF_EXTS + VIDEO_EXTS


def _prune_ov_cache(
    ov_dir: str | None = None,
    max_bytes: int = OV_CACHE_MAX_BYTES,
    keep_min: int = OV_CACHE_KEEP_MIN,
) -> dict:
    """Prune stale OpenVINO .blob cache files oldest-first while keeping newest blobs within budget."""
    target_dir = ov_dir or os.path.join(CACHE_DIR, "ov")
    if not os.path.isdir(target_dir):
        return {"ovPruned": 0, "ovBytesFreed": 0, "ovRemainingBytes": 0}
    blobs: list[tuple[int, int, str]] = []
    try:
        with os.scandir(target_dir) as it:
            for entry in it:
                if not entry.name.endswith(".blob") or entry.is_symlink():
                    continue
                try:
                    st = entry.stat(follow_symlinks=False)
                except OSError:
                    continue
                if stat.S_ISREG(st.st_mode):
                    blobs.append((int(getattr(st, "st_mtime_ns", int(st.st_mtime * 1e9))), int(st.st_size), entry.path))
    except OSError:
        return {"ovPruned": 0, "ovBytesFreed": 0, "ovRemainingBytes": 0}

    blobs.sort(key=lambda item: item[0], reverse=True)
    min_keep = max(1, int(keep_min))
    cap = max(0, int(max_bytes))
    kept_bytes = 0
    freed_bytes = 0
    pruned = 0
    for idx, (_mtime_ns, sz, path) in enumerate(blobs):
        if idx < min_keep or (kept_bytes + sz) <= cap:
            kept_bytes += sz
            continue
        try:
            try:
                os.chmod(path, 0o600)
            except OSError:
                pass
            os.unlink(path)
            pruned += 1
            freed_bytes += sz
        except OSError:
            kept_bytes += sz
    return {"ovPruned": pruned, "ovBytesFreed": freed_bytes, "ovRemainingBytes": kept_bytes}


def _ai_available() -> bool:
    if os.environ.get("ALIS_WALLFX_MOCK_MASK"):
        return True
    return os.path.isfile(VENV_PY) and os.access(VENV_PY, os.X_OK)


@contextmanager
def _ai_inference_lock():
    """Serialize heavy BiRefNet/OpenVINO AI processes so RAM spikes never stack."""
    import fcntl

    os.makedirs(CACHE_DIR, exist_ok=True)
    lock_path = os.path.join(CACHE_DIR, ".wallfx-ai.lock")
    lock_fh = open(lock_path, "w", encoding="utf-8")
    try:
        fcntl.flock(lock_fh, fcntl.LOCK_EX)
        yield
    finally:
        try:
            lock_fh.close()
        except OSError:
            pass


def _reexec_in_venv_if_needed() -> None:
    if os.path.abspath(sys.executable) == os.path.abspath(VENV_PY):
        return
    if os.environ.get("ALIS_WALLFX_MOCK_MASK"):
        try:
            import PIL  # noqa: F401
            return
        except ImportError:
            pass
    if os.path.isfile(VENV_PY) and os.access(VENV_PY, os.X_OK):
        os.execv(VENV_PY, [VENV_PY, os.path.abspath(__file__), *sys.argv[1:]])


def _key_for_image(img_path: str) -> str:
    real = os.path.realpath(img_path)
    st = os.stat(real)
    raw = f"{real}|{st.st_size}|{int(st.st_mtime)}".encode("utf-8", errors="surrogateescape")
    return hashlib.sha1(raw).hexdigest()[:16]


def load_favourites(fav_path: str | None = None) -> dict[str, bool]:
    if fav_path:
        target = fav_path
    elif os.path.isfile(DEFAULT_FAVOURITES):
        target = DEFAULT_FAVOURITES
    elif os.path.isfile(LEGACY_DEFAULT_FAVOURITES):
        target = LEGACY_DEFAULT_FAVOURITES
    else:
        target = DEFAULT_FAVOURITES
    try:
        with open(target, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        if isinstance(data, dict):
            return {str(k): bool(v) for k, v in data.items() if v}
    except (OSError, ValueError):
        pass
    return {}


def is_favourite_image(img_path: str, fav_db: dict[str, bool]) -> bool:
    if not img_path or not fav_db:
        return False
    clean = img_path[7:] if img_path.startswith("file://") else img_path
    real = os.path.realpath(clean) if os.path.exists(clean) else clean
    base = os.path.basename(clean)
    return bool(fav_db.get(clean) or fav_db.get(real) or fav_db.get(base))


# ───────────────────────────── pure-Python + PIL contagion ─────────────────────────────

def _value_noise_2d(rng: random.Random, w: int, h: int, scale: float) -> list[float]:
    nx = int(w / scale) + 3
    ny = int(h / scale) + 3
    lat = [rng.random() for _ in range(nx * ny)]

    x_idx = [0] * w
    x_frac = [0.0] * w
    for x in range(w):
        u = x / scale
        ix = int(u)
        f = u - ix
        x_idx[x] = ix
        x_frac[x] = f * f * (3.0 - 2.0 * f)

    out = [0.0] * (w * h)
    pos = 0
    for y in range(h):
        v = y / scale
        iy = int(v)
        fy = v - iy
        fy = fy * fy * (3.0 - 2.0 * fy)
        omy = 1.0 - fy
        row0 = iy * nx
        row1 = (iy + 1) * nx
        for x in range(w):
            ix = x_idx[x]
            fx = x_frac[x]
            omx = 1.0 - fx
            top = lat[row0 + ix] * omx + lat[row0 + ix + 1] * fx
            bot = lat[row1 + ix] * omx + lat[row1 + ix + 1] * fx
            out[pos] = top * omy + bot * fy
            pos += 1
    return out


def _dijkstra_arrival(cost: list[float], seeds: list[tuple[int, float]], w: int, h: int) -> list[float]:
    inf = float("inf")
    arrival = [inf] * (w * h)
    heap: list[tuple[float, int]] = []
    for idx, t0 in seeds:
        if 0 <= idx < w * h and t0 < arrival[idx]:
            arrival[idx] = t0
            heap.append((t0, idx))
    heapq.heapify(heap)
    steps = (
        (-1, 0, 1.0), (1, 0, 1.0), (0, -1, 1.0), (0, 1, 1.0),
        (-1, -1, 1.4142), (1, -1, 1.4142), (-1, 1, 1.4142), (1, 1, 1.4142),
    )
    heappop = heapq.heappop
    heappush = heapq.heappush
    while heap:
        t, i = heappop(heap)
        if t != arrival[i]:
            continue
        x = i % w
        y = i // w
        ci = cost[i]
        for dx, dy, dist in steps:
            nx = x + dx
            ny = y + dy
            if 0 <= nx < w and 0 <= ny < h:
                j = ny * w + nx
                cand = t + (ci + cost[j]) * 0.5 * dist
                if cand < arrival[j]:
                    arrival[j] = cand
                    heappush(heap, (cand, j))
    return arrival


def _write_rgb_png_stdlib(dest: str, w: int, h: int, rgb_bytes: bytes | bytearray) -> None:
    """Write an 8-bit RGB PNG without Pillow using Python stdlib zlib/struct."""
    stride = w * 3
    raw = bytearray((stride + 1) * h)
    src_mv = memoryview(rgb_bytes)
    for y in range(h):
        out_off = y * (stride + 1)
        raw[out_off] = 0
        raw[out_off + 1 : out_off + 1 + stride] = src_mv[y * stride : (y + 1) * stride]

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    with open(dest, "wb") as fh:
        fh.write(png)


def _box_blur_l_stdlib(src: bytes | bytearray, w: int, h: int, radius: int = 2) -> bytearray:
    """Separable 2-pass box blur over an 8-bit grayscale buffer without Pillow."""
    r = max(1, radius)
    tmp = bytearray(w * h)
    for y in range(h):
        row = y * w
        for x in range(w):
            x0 = max(0, x - r)
            x1 = min(w - 1, x + r)
            acc = 0
            for xx in range(x0, x1 + 1):
                acc += src[row + xx]
            tmp[row + x] = acc // (x1 - x0 + 1)

    dst = bytearray(w * h)
    for y in range(h):
        y0 = max(0, y - r)
        y1 = min(h - 1, y + r)
        cnt = y1 - y0 + 1
        row = y * w
        for x in range(w):
            acc = 0
            for yy in range(y0, y1 + 1):
                acc += tmp[yy * w + x]
            dst[row + x] = acc // cnt
    return dst


def _write_contagion_pair(path: str, liso: str, seed: int) -> None:
    try:
        from PIL import Image, ImageFilter
    except ImportError:
        Image = None
        ImageFilter = None

    w, h = GW * 2, GH * 2  # 480 x 270
    rng = random.Random(seed)
    n1 = _value_noise_2d(rng, w, h, rng.uniform(18.0, 65.0))
    n2 = _value_noise_2d(rng, w, h, rng.uniform(7.0, 20.0))
    n3 = _value_noise_2d(rng, w, h, rng.uniform(2.0, 6.0))
    sharp = rng.uniform(5.0, 9.0)
    grain = rng.uniform(0.15, 0.65)
    exp = math.exp
    rand = rng.random
    total = w * h
    cost = [
        0.12 + exp(sharp * (0.52 * n1[i] + 0.30 * n2[i] + 0.18 * n3[i] - 0.5)) + grain * rand()
        for i in range(total)
    ]
    seeds: list[tuple[int, float]] = []
    max_delay = (total ** 0.5) * 0.12
    for _ in range(rng.randint(6, 12)):
        sx = int(rng.uniform(0.06, 0.94) * w)
        sy = int(rng.uniform(0.08, 0.92) * h)
        seeds.append((sy * w + sx, rng.uniform(0.0, max_delay)))

    arrival = _dijkstra_arrival(cost, seeds, w, h)
    order = sorted(range(total), key=arrival.__getitem__)
    ranked = [0] * total
    denom = max(1, total - 1)
    for rank_idx, cell_idx in enumerate(order):
        ranked[cell_idx] = int(rank_idx * 65535 // denom)

    # Map 1 (`path`): R = high byte, G = low byte, B = 0
    field_bytes = bytearray(total * 3)
    # Grayscale proxy for Gaussian blur -> smooth 16-bit surface (`liso`: G = high, B = low)
    hi_bytes = bytearray(total)
    lo_bytes = bytearray(total)
    p = 0
    for idx, q in enumerate(ranked):
        hi = (q >> 8) & 255
        lo = q & 255
        field_bytes[p] = hi
        field_bytes[p + 1] = lo
        hi_bytes[idx] = hi
        lo_bytes[idx] = lo
        p += 3

    os.makedirs(os.path.dirname(path), exist_ok=True)
    if Image is not None and ImageFilter is not None:
        # Upscale 16-bit scalar via two blurred 8-bit planes to preserve smooth 16-bit gradient
        hi_blur = Image.frombytes("L", (w, h), bytes(hi_bytes)).filter(ImageFilter.GaussianBlur(radius=2.5)).tobytes()
        lo_blur = Image.frombytes("L", (w, h), bytes(lo_bytes)).filter(ImageFilter.GaussianBlur(radius=2.5)).tobytes()
    else:
        hi_blur = _box_blur_l_stdlib(_box_blur_l_stdlib(hi_bytes, w, h, 2), w, h, 2)
        lo_blur = _box_blur_l_stdlib(_box_blur_l_stdlib(lo_bytes, w, h, 2), w, h, 2)

    liso_bytes = bytearray(total * 3)
    lp = 0
    for idx in range(total):
        val = min(65535, max(0, hi_blur[idx] * 256 + lo_blur[idx]))
        liso_bytes[lp + 1] = (val >> 8) & 255
        liso_bytes[lp + 2] = val & 255
        lp += 3

    pid = os.getpid()
    for dest, raw_bytes in ((path, field_bytes), (liso, liso_bytes)):
        tmp = f"{dest}.{pid}.tmp.png"
        if Image is not None:
            Image.frombytes("RGB", (w, h), bytes(raw_bytes)).save(tmp, format="PNG")
        else:
            _write_rgb_png_stdlib(tmp, w, h, raw_bytes)
        os.replace(tmp, dest)


def ensure_one_spread(slot: int | None = None) -> tuple[str, str]:
    spread_dir = os.path.join(CACHE_DIR, "spread")
    os.makedirs(spread_dir, exist_ok=True)
    k = random.randrange(POOL) if slot is None else (slot % POOL)
    path = os.path.join(spread_dir, f"spread-{k}.png")
    liso = os.path.join(spread_dir, f"spread-{k}-liso.png")
    if not (os.path.isfile(path) and os.path.isfile(liso)):
        _write_contagion_pair(path, liso, random.randrange(1 << 30))
    return path, liso


def ensure_spread_pool(count: int = 3) -> list[tuple[str, str]]:
    out = []
    for k in range(min(POOL, max(1, count))):
        out.append(ensure_one_spread(k))
    return out


# ───────────────────────────── outline (`perfil`) baking ─────────────────────────────

_rembg_session = None
_rembg_session_mode = None


def _available_openvino_device_ids() -> list[str]:
    try:
        import onnxruntime.capi._pybind_state as ort_ps
        if hasattr(ort_ps, "get_available_openvino_device_ids"):
            return [str(x) for x in (ort_ps.get_available_openvino_device_ids() or ())]
    except Exception:
        pass
    return []


def _cutout_mask(im, batch_mode: bool = False):
    global _rembg_session, _rembg_session_mode
    mock_mask = os.environ.get("ALIS_WALLFX_MOCK_MASK", "")
    if mock_mask and os.path.isfile(mock_mask):
        from PIL import Image
        return Image.open(mock_mask).convert("L").resize(im.size)

    os.environ.setdefault("U2NET_HOME", os.path.join(VENV_DIR, "models"))
    from rembg import new_session, remove

    ov_ids = _available_openvino_device_ids()
    has_ov_gpu = any(d.upper().startswith("GPU") for d in ov_ids)
    has_ov_cpu = any(d.upper().startswith("CPU") for d in ov_ids)
    target_mode = "ov_gpu" if has_ov_gpu else ("ov_cpu" if (batch_mode and has_ov_cpu) else "cpu")

    if _rembg_session is None or _rembg_session_mode != target_mode:
        ov_cache = os.path.join(CACHE_DIR, "ov")
        os.makedirs(ov_cache, exist_ok=True)
        sess_opts = None
        try:
            import onnxruntime as ort
            sess_opts = ort.SessionOptions()
            max_threads = max(1, min(4, (os.cpu_count() or 4) // 3))
            sess_opts.intra_op_num_threads = max_threads
            sess_opts.inter_op_num_threads = 1
        except Exception:
            sess_opts = None
        session_kwargs = {"sess_opts": sess_opts} if sess_opts is not None else {}
        if target_mode == "ov_gpu":
            providers = [
                ("OpenVINOExecutionProvider", {"device_type": "GPU", "cache_dir": ov_cache}),
                "CPUExecutionProvider",
            ]
        elif target_mode == "ov_cpu":
            providers = [
                ("OpenVINOExecutionProvider", {"device_type": "CPU", "cache_dir": ov_cache}),
                "CPUExecutionProvider",
            ]
        else:
            providers = ["CPUExecutionProvider"]
        try:
            _rembg_session = new_session(
                "birefnet-general-lite",
                providers=providers,
                **session_kwargs,
            )
            _rembg_session_mode = target_mode
            if target_mode.startswith("ov_"):
                _prune_ov_cache(ov_cache)
        except Exception:
            _rembg_session = new_session(
                "birefnet-general-lite",
                providers=["CPUExecutionProvider"],
                **session_kwargs,
            )
            _rembg_session_mode = "cpu"
    return remove(im, session=_rembg_session, only_mask=True)


def _save_subject_mask_rgba_np(dest: str, alpha_u8) -> None:
    """Atomically write an RGBA PNG with RGB=255 and A=alpha_u8 for Qt MultiEffect masking."""
    import numpy as np
    from PIL import Image

    h, w = alpha_u8.shape
    rgba = np.empty((h, w, 4), dtype=np.uint8)
    rgba[..., 0] = 255
    rgba[..., 1] = 255
    rgba[..., 2] = 255
    rgba[..., 3] = alpha_u8
    tmp = f"{dest}.{os.getpid()}.tmp.png"
    Image.fromarray(rgba, "RGBA").save(tmp)
    os.replace(tmp, dest)


def _save_subject_mask_rgba_pil(dest: str, mask_l) -> None:
    """Atomically write an RGBA PNG from a Pillow 'L' image."""
    from PIL import Image

    white = Image.new("L", mask_l.size, 255)
    rgba = Image.merge("RGBA", (white, white, white, mask_l))
    tmp = f"{dest}.{os.getpid()}.tmp.png"
    rgba.save(tmp, format="PNG")
    os.replace(tmp, dest)


def _guided_filter_gray(guide, src, radius: int = 4, eps: float = 2e-3):
    """Fast box-filter guided filter (He et al.) without opencv-contrib."""
    import cv2
    import numpy as np

    k = max(1, int(radius)) * 2 + 1
    mean_i = cv2.boxFilter(guide, cv2.CV_32F, (k, k))
    mean_p = cv2.boxFilter(src, cv2.CV_32F, (k, k))
    mean_ip = cv2.boxFilter(guide * src, cv2.CV_32F, (k, k))
    cov_ip = mean_ip - mean_i * mean_p
    mean_ii = cv2.boxFilter(guide * guide, cv2.CV_32F, (k, k))
    var_i = mean_ii - mean_i * mean_i
    a = cov_ip / (var_i + eps)
    b = mean_p - a * mean_i
    mean_a = cv2.boxFilter(a, cv2.CV_32F, (k, k))
    mean_b = cv2.boxFilter(b, cv2.CV_32F, (k, k))
    return np.clip(mean_a * guide + mean_b, 0.0, 1.0)


def _refine_subject_alpha(im_subject_rgb, raw_prob_full, clean_bin_small, source: str):
    """Build a crisp high-resolution foreground alpha cutout for Desktop Widgets `behindSubject`.

    Unlike transition silhouettes (which run morphological closing and wide guided smoothing),
    subject occlusion preserves background gaps between limbs/weapons, crushes faint outer halos,
    keeps subject interiors 100% opaque, and snaps soft boundary pixels to full-res luminance edges.
    """
    import cv2
    import numpy as np

    h, w = im_subject_rgb.shape[:2]
    clean_hi = cv2.resize(
        (clean_bin_small > 0).astype(np.uint8),
        (w, h),
        interpolation=cv2.INTER_NEAREST,
    )
    if not clean_hi.any():
        return np.zeros((h, w), np.float32)

    guide = cv2.cvtColor(im_subject_rgb, cv2.COLOR_RGB2GRAY).astype(np.float32) / 255.0
    is_ai = str(source).startswith("ai") and raw_prob_full is not None

    if is_ai:
        if raw_prob_full.shape[:2] != (h, w):
            prob = np.clip(cv2.resize(raw_prob_full, (w, h), interpolation=cv2.INTER_CUBIC), 0.0, 1.0)
        else:
            prob = np.clip(raw_prob_full, 0.0, 1.0)

        # Isolate crisp core components at full subject resolution without closing limb/weapon gaps.
        core_fg = (prob >= 0.42).astype(np.uint8)
        n_cc, lab_cc, stats_cc, _ = cv2.connectedComponentsWithStats(core_fg, connectivity=8)
        kept_core = np.zeros((h, w), np.uint8)
        if n_cc > 1:
            overlap_counts = np.bincount(lab_cc[clean_hi > 0].ravel(), minlength=n_cc)
            for cid in range(1, n_cc):
                area = int(stats_cc[cid, cv2.CC_STAT_AREA])
                if area < 16:
                    continue
                if int(overlap_counts[cid]) >= max(8, int(0.25 * area)):
                    kept_core[lab_cc == cid] = 1
        if not kept_core.any():
            kept_core = clean_hi

        # Fill only small enclosed interior speckle holes (< 0.8% area); never close limb/weapon border notches.
        kept_filled = _fill_small_holes(kept_core, max_hole_ratio=0.008, fill_bottom_notches=False)
        tiny_holes = (kept_filled > 0) & (kept_core == 0)
        if tiny_holes.any():
            prob = np.where(tiny_holes, 1.0, prob)
            kept_core = kept_filled

        # Allow a tight wisp margin around kept subject components while blocking detached outliers.
        gate_r = max(4, min(7, int(round(min(w, h) / 220.0))))
        gate_k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (gate_r * 2 + 1, gate_r * 2 + 1))
        gate = cv2.dilate(kept_core, gate_k, iterations=1) > 0
        gated = np.where(gate, prob, 0.0).astype(np.float32)

        # S-ramp kills faint ambient mist (<=0.06) and guarantees opaque subject cores (>=0.88).
        t = np.clip((gated - 0.06) / (0.88 - 0.06), 0.0, 1.0)
        crisp = t * t * (3.0 - 2.0 * t)

        # Tight 5x5 guided snap strictly on narrow boundary pixels so interiors never wash out.
        guided = _guided_filter_gray(guide, crisp, radius=2, eps=8e-4)
        alpha = np.where(
            gated >= 0.94,
            1.0,
            np.where(gated <= 0.04, 0.0, np.clip(0.35 * crisp + 0.65 * guided, 0.0, 1.0)),
        ).astype(np.float32)
        return alpha

    # Heuristic fallback (cv_horizon / cv_saliency): keep crisp boundary snap with narrow band.
    base_hi = cv2.resize(
        (clean_bin_small > 0).astype(np.float32),
        (w, h),
        interpolation=cv2.INTER_LINEAR,
    )
    band_k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7))
    dilated = cv2.dilate(clean_hi, band_k, iterations=1)
    eroded = cv2.erode(clean_hi, band_k, iterations=1)
    guided = _guided_filter_gray(guide, base_hi, radius=3, eps=1.0e-3)
    return np.where(eroded > 0, 1.0, np.where(dilated == 0, 0.0, np.clip(guided, 0.0, 1.0))).astype(np.float32)


def _write_json_atomic(dest: str, payload: dict) -> None:
    """Atomically write JSON metadata so mid-run cancellation never leaves truncated files."""
    tmp = f"{dest}.{os.getpid()}.tmp.json"
    Path(tmp).write_text(json.dumps(payload), encoding="utf-8")
    os.replace(tmp, dest)


def _compute_edge_strength(im_rgb):
    """Normalized CIELAB Scharr gradient magnitude in [0, 1] with physical edge floor."""
    import cv2
    import numpy as np

    lab = cv2.cvtColor(im_rgb, cv2.COLOR_RGB2LAB).astype(np.float32)
    gx_l = cv2.Scharr(lab[..., 0], cv2.CV_32F, 1, 0)
    gy_l = cv2.Scharr(lab[..., 0], cv2.CV_32F, 0, 1)
    gx_a = cv2.Scharr(lab[..., 1], cv2.CV_32F, 1, 0)
    gy_a = cv2.Scharr(lab[..., 1], cv2.CV_32F, 0, 1)
    gx_b = cv2.Scharr(lab[..., 2], cv2.CV_32F, 1, 0)
    gy_b = cv2.Scharr(lab[..., 2], cv2.CV_32F, 0, 1)
    mag = np.sqrt(
        (gx_l * gx_l + gy_l * gy_l)
        + 0.75 * (gx_a * gx_a + gy_a * gy_a + gx_b * gx_b + gy_b * gy_b)
    )
    p98 = float(np.percentile(mag, 98.5))
    if p98 < 1e-3:
        return np.zeros_like(mag, dtype=np.float32)
    # Physical floor prevents smooth radial/linear gradients (Scharr mag ~10..55)
    # from being normalized up to 1.0 and impersonating sharp object boundaries (~400..3000).
    denom = max(p98, 220.0)
    return np.clip(mag / denom, 0.0, 1.0)


def _fill_small_holes(
    mask_u8,
    max_hole_ratio: float = 0.025,
    fill_bottom_notches: bool = True,
    max_bottom_notch_ratio: float = 0.08,
):
    """Fill interior holes and enclosed bottom-border foreground notches."""
    import cv2
    import numpy as np

    h, w = mask_u8.shape
    inv = (1 - (mask_u8 > 0).astype(np.uint8))
    n, lab, stats, _ = cv2.connectedComponentsWithStats(inv, connectivity=4)
    if n <= 1:
        return (mask_u8 > 0).astype(np.uint8)
    top_labels = set(np.unique(lab[0, :]).tolist())
    bot_labels = set(np.unique(lab[-1, :]).tolist())
    left_labels = set(np.unique(lab[:, 0]).tolist())
    right_labels = set(np.unique(lab[:, -1]).tolist())
    border_labels = top_labels | bot_labels | left_labels | right_labels
    max_area = int(max_hole_ratio * w * h)
    max_bot_area = int(max_bottom_notch_ratio * w * h)
    out = (mask_u8 > 0).astype(np.uint8).copy()
    for cid in range(1, n):
        area = int(stats[cid, cv2.CC_STAT_AREA])
        if cid not in border_labels:
            if area <= max_area:
                out[lab == cid] = 1
            continue
        if (
            fill_bottom_notches
            and cid in bot_labels
            and cid not in top_labels
            and cid not in left_labels
            and cid not in right_labels
        ):
            by = int(stats[cid, cv2.CC_STAT_TOP])
            if by >= int(0.30 * h) and area <= max_bot_area:
                out[lab == cid] = 1
    return out


def _score_component(
    comp_u8,
    edge_map,
    area: int,
    w: int,
    h: int,
    bbox: tuple[int, int, int, int],
    centroid: tuple[float, float],
    reject_top_sky: bool = False,
) -> float:
    """Focal-subject quality score in [0, 1] combining area, edge alignment, composition, and compactness."""
    import cv2
    import numpy as np

    cover = area / float(max(1, w * h))
    if cover < 0.0028 or cover > 0.88:
        return 0.0

    # Area curve: strongly prefers 6%..52%, keeps small crisp heroes readable while penalizing speckles
    if cover < 0.015:
        area_score = 0.24 * (cover / 0.015)
    elif cover < 0.06:
        area_score = 0.24 + 0.76 * ((cover - 0.015) / 0.045)
    elif cover <= 0.52:
        area_score = 1.0
    elif cover <= 0.78:
        area_score = max(0.25, 1.0 - 0.75 * ((cover - 0.52) / 0.26))
    else:
        area_score = max(0.0, 0.25 * (1.0 - (cover - 0.78) / 0.10))

    # Perimeter & edge alignment (ignoring image border pixels where edges aren't real subject edges)
    kernel = np.ones((3, 3), np.uint8)
    eroded = cv2.erode(comp_u8, kernel, iterations=1)
    perim_mask = (comp_u8 > 0) & (eroded == 0)
    perim_px = int(perim_mask.sum())
    if perim_px < 12:
        return 0.0
    interior_perim = perim_mask.copy()
    interior_perim[:2, :] = False
    interior_perim[-2:, :] = False
    interior_perim[:, :2] = False
    interior_perim[:, -2:] = False
    if interior_perim.any():
        e_vals = edge_map[interior_perim]
        edge_align = float(np.clip(np.percentile(e_vals, 70) * 0.65 + np.mean(e_vals) * 0.55, 0.0, 1.0))
    else:
        edge_align = 0.1

    # Composition score: reward central / rule-of-thirds focus and bottom-grounded foregrounds
    cx, cy = centroid[0] / float(max(1, w)), centroid[1] / float(max(1, h))
    bx, by, bw, bh = bbox
    dist_center = math.hypot((cx - 0.5) * 1.15, (cy - 0.54) * 1.05)
    comp_score = max(0.15, 1.0 - min(1.0, dist_center * 1.35))
    touches_bottom = (by + bh) >= h - 3
    touches_top = by <= 2
    touches_left = bx <= 2
    touches_right = (bx + bw) >= w - 3
    borders_touched = int(touches_bottom) + int(touches_top) + int(touches_left) + int(touches_right)
    if reject_top_sky:
        # In CV fallback mode, reject top-border-only sky/cloud openings framed by dark foliage
        # and require genuine contour edge alignment (rejects smooth radial/linear gradients).
        if touches_top and not touches_bottom and cy < 0.48:
            return 0.0
        if edge_align < 0.22:
            return 0.0
    if touches_bottom and not touches_top:
        comp_score = min(1.0, comp_score + 0.20)
    elif borders_touched >= 4:
        comp_score *= 0.45

    # Compactness: penalize shredded noise while allowing articulated silhouettes
    iso = (4.0 * math.pi * area) / float(max(1, perim_px * perim_px))
    compactness = float(min(1.0, math.sqrt(max(0.0, iso)) * 2.1))

    return float(area_score * (0.40 + 0.38 * edge_align + 0.22 * comp_score) * (0.42 + 0.58 * compactness))


def _stage_c_cleanup_and_score(
    raw_bin,
    im_rgb,
    edge_map,
    prob_hint=None,
    reject_top_sky: bool = False,
    preserve_thin: bool = False,
):
    """Stage C: morphological cleanup, small-hole fill, focal-subject selection, guided edge alpha."""
    import cv2
    import numpy as np

    h, w = raw_bin.shape
    b = (raw_bin > 0).astype(np.uint8)
    if not b.any():
        return np.zeros((h, w), np.uint8), np.zeros((h, w), np.float32), 0.0, 0.0

    if preserve_thin:
        # Crisp BiRefNet masks: seal tiny 1px pinholes without eroding thin towers, wires, stems, or antlers
        ell_close = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (3, 3))
        b = cv2.morphologyEx(b, cv2.MORPH_CLOSE, ell_close)
        b = _fill_small_holes(b, max_hole_ratio=0.015, fill_bottom_notches=False)
    else:
        # Morphological close to seal tiny cracks + open to prune isolated pixel spurs
        k_close = max(3, min(7, int(round(min(w, h) * 0.005)) | 1))
        ell_close = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k_close, k_close))
        ell_open = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (3, 3))
        b = cv2.morphologyEx(b, cv2.MORPH_CLOSE, ell_close)
        b = cv2.morphologyEx(b, cv2.MORPH_OPEN, ell_open)
        b = _fill_small_holes(b, max_hole_ratio=0.025, fill_bottom_notches=True, max_bottom_notch_ratio=0.08)

    n, lab, stats, centroids = cv2.connectedComponentsWithStats(b, connectivity=8)
    if n <= 1:
        return np.zeros((h, w), np.uint8), np.zeros((h, w), np.float32), 0.0, 0.0

    scored: list[tuple[float, int, int]] = []
    min_area = max(32, int((0.0018 if preserve_thin else 0.002) * w * h))
    for cid in range(1, n):
        area = int(stats[cid, cv2.CC_STAT_AREA])
        if area < min_area:
            continue
        bx = int(stats[cid, cv2.CC_STAT_LEFT])
        by = int(stats[cid, cv2.CC_STAT_TOP])
        bw = int(stats[cid, cv2.CC_STAT_WIDTH])
        bh = int(stats[cid, cv2.CC_STAT_HEIGHT])
        sub_mask = (lab[by : by + bh, bx : bx + bw] == cid).astype(np.uint8)
        sub_edge = edge_map[by : by + bh, bx : bx + bw]
        cx, cy = float(centroids[cid][0]), float(centroids[cid][1])
        sc = _score_component(
            sub_mask, sub_edge, area, w, h, (bx, by, bw, bh), (cx, cy), reject_top_sky=reject_top_sky
        )
        if sc > 0.05:
            scored.append((sc, cid, area))

    if not scored:
        return np.zeros((h, w), np.uint8), np.zeros((h, w), np.float32), 0.0, 0.0

    scored.sort(key=lambda item: item[0], reverse=True)
    best_score, best_cid, best_area = scored[0]
    keep = np.zeros(n, dtype=bool)
    keep[best_cid] = True
    kept_count = 1
    total_area = best_area
    max_total_area = int(0.84 * w * h)
    min_sec_ratio = 0.18 if preserve_thin else 0.28
    min_sec_area = int((0.0028 if preserve_thin else 0.006) * w * h)
    for sc, cid, area in scored[1:]:
        if kept_count >= 3:
            break
        if sc >= best_score * min_sec_ratio and sc >= 0.10 and area >= min_sec_area and (total_area + area) <= max_total_area:
            keep[cid] = True
            total_area += area
            kept_count += 1

    clean_bin = keep[lab].astype(np.uint8)
    cover = float(clean_bin.mean())

    # Edge-aware guided filter inside border band so interior is 100% solid and hair/foliage transitions smoothly
    base_alpha = clean_bin.astype(np.float32)
    band_r = max(5, min(10, int(round(min(w, h) / 70.0))))
    band_k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (band_r * 2 + 1, band_r * 2 + 1))
    dilated = cv2.dilate(clean_bin, band_k, iterations=1)
    eroded = cv2.erode(clean_bin, band_k, iterations=1)
    edge_band = (dilated > 0) & (eroded == 0)

    if prob_hint is not None and prob_hint.shape == clean_bin.shape:
        blended = np.where(edge_band, np.clip(0.55 * base_alpha + 0.45 * prob_hint, 0.0, 1.0), base_alpha)
    else:
        blended = base_alpha

    guide = cv2.cvtColor(im_rgb, cv2.COLOR_RGB2GRAY).astype(np.float32) / 255.0
    refined = _guided_filter_gray(guide, blended, radius=band_r, eps=2.5e-3)
    soft_alpha = np.where(eroded > 0, 1.0, np.where(dilated == 0, 0.0, np.clip(refined, 0.0, 1.0))).astype(np.float32)
    return clean_bin, soft_alpha, cover, float(best_score)


def _hysteresis_from_prob(prob):
    """Adaptive Otsu + hysteresis threshold from a [0, 1] probability map."""
    import cv2
    import numpy as np

    u8 = np.clip(prob * 255.0 + 0.5, 0, 255).astype(np.uint8)
    mid = u8[(u8 >= 16) & (u8 <= 240)]
    if mid.size >= 256:
        otsu_raw, _ = cv2.threshold(mid, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
        t_mid = float(otsu_raw) / 255.0
    else:
        t_mid = 0.50
    t_mid = max(0.32, min(0.68, t_mid))
    t_hi = max(0.50, min(0.82, t_mid + 0.12))
    t_lo = max(0.20, min(0.44, t_mid - 0.20))

    strong = (prob >= t_hi).astype(np.uint8)
    weak = (prob >= t_lo).astype(np.uint8)
    if not strong.any():
        return (prob >= 0.5).astype(np.uint8)

    n, lab = cv2.connectedComponents(weak, connectivity=8)
    keep = np.zeros(n, dtype=bool)
    strong_labels = np.unique(lab[strong > 0])
    for cid in strong_labels:
        if cid > 0:
            keep[cid] = True
    out = keep[lab].astype(np.uint8)
    return out if out.any() else (prob >= 0.5).astype(np.uint8)


def _run_grabcut_scaled(im_rgb, gc_mask_full, max_side: int = 640, iters: int = 2):
    """Run GrabCut at bounded working resolution and linearly upscale binary result."""
    import cv2
    import numpy as np

    h, w = im_rgb.shape[:2]
    scale = min(1.0, float(max_side) / float(max(w, h)))
    sw = max(32, int(round(w * scale)))
    sh = max(32, int(round(h * scale)))
    im_s = cv2.resize(im_rgb, (sw, sh), interpolation=cv2.INTER_AREA) if scale < 1.0 else im_rgb
    m_s = cv2.resize(gc_mask_full, (sw, sh), interpolation=cv2.INTER_NEAREST) if scale < 1.0 else gc_mask_full.copy()

    fg_cnt = int(((m_s == cv2.GC_FGD) | (m_s == cv2.GC_PR_FGD)).sum())
    bg_cnt = int(((m_s == cv2.GC_BGD) | (m_s == cv2.GC_PR_BGD)).sum())
    if fg_cnt < 48 or bg_cnt < 48:
        return None
    bgd_model = np.zeros((1, 65), np.float64)
    fgd_model = np.zeros((1, 65), np.float64)
    try:
        cv2.grabCut(im_s, m_s, None, bgd_model, fgd_model, iters, cv2.GC_INIT_WITH_MASK)
    except cv2.error:
        return None
    res_s = np.where((m_s == cv2.GC_FGD) | (m_s == cv2.GC_PR_FGD), 1, 0).astype(np.uint8)
    if scale < 1.0:
        up = cv2.resize(res_s.astype(np.float32), (w, h), interpolation=cv2.INTER_LINEAR)
        return (up >= 0.5).astype(np.uint8)
    return res_s


def _stage_a_ai_refine(im_rgb, raw_prob, edge_map):
    """Stage A: Adaptive hysteresis + tightly gated GrabCut refinement over AI probability map."""
    import cv2
    import numpy as np

    hyst = _hysteresis_from_prob(raw_prob)
    unsure = float(((raw_prob > 0.12) & (raw_prob < 0.88)).mean())
    candidate = hyst
    hyst_cov = float(hyst.mean())
    if unsure > 0.025 and float(im_rgb.std()) > 8.0 and hyst_cov > 0.005:
        gc_mask = np.full(raw_prob.shape, cv2.GC_PR_BGD, dtype=np.uint8)
        gc_mask[raw_prob < 0.08] = cv2.GC_BGD
        gc_mask[raw_prob >= 0.48] = cv2.GC_PR_FGD
        gc_mask[raw_prob >= 0.88] = cv2.GC_FGD
        gc_res = _run_grabcut_scaled(im_rgb, gc_mask, max_side=640, iters=2)
        if gc_res is not None:
            inter = float(((gc_res > 0) & (hyst > 0)).sum())
            union = float(((gc_res > 0) | (hyst > 0)).sum())
            iou = inter / max(1.0, union)
            gc_cov = float(gc_res.mean())
            ratio = gc_cov / max(1e-5, hyst_cov)
            if iou >= 0.50 and 0.65 <= ratio <= 1.45 and 0.003 <= gc_cov <= 0.82:
                candidate = gc_res

    preserve_thin = unsure < 0.08
    # Hysteresis extension: recover delicate antlers, rings, and twigs down to prob>=0.22
    # strictly along pixels connected to a confident core seed (area capped <= 1.38x).
    core_seeds = ((candidate > 0) & (raw_prob >= 0.50)).astype(np.uint8)
    if core_seeds.any():
        cand_area = int((candidate > 0).sum())
        soft_fg = (raw_prob >= 0.22).astype(np.uint8)
        n_ext, lab_ext = cv2.connectedComponents(soft_fg, connectivity=8)
        keep_ext = np.zeros(n_ext, dtype=bool)
        for cid in np.unique(lab_ext[core_seeds > 0]):
            if cid > 0:
                keep_ext[cid] = True
        ext_mask = keep_ext[lab_ext].astype(np.uint8)
        if ext_mask.any() and int(ext_mask.sum()) <= max(cand_area + 600, int(cand_area * 1.38)):
            candidate = np.maximum(candidate, ext_mask)
            preserve_thin = True

    clean_bin, soft_alpha, cover, score = _stage_c_cleanup_and_score(
        candidate, im_rgb, edge_map, prob_hint=raw_prob, preserve_thin=preserve_thin
    )
    prob_peak = float(np.percentile(raw_prob[clean_bin > 0], 95)) if clean_bin.any() else 0.0
    small_hero_ok = 0.003 <= cover < 0.008 and prob_peak >= 0.85 and score >= 0.07 and unsure <= 0.10
    ok = ((0.008 <= cover <= 0.78 and score >= 0.18 and unsure <= 0.22) or small_hero_ok)
    return clean_bin, soft_alpha, cover, unsure, score, ok, prob_peak


def _dp_horizon_candidate(im_rgb, edge_map):
    """Fast O(W*H) DP skyline/horizon seam detector with edge-gated tight bands and cloud-top veto."""
    import cv2
    import numpy as np

    h, w = im_rgb.shape[:2]
    if float(im_rgb.std()) < 10.0 or float(np.percentile(edge_map, 99.5)) < 0.25:
        return None

    sw = min(320, max(64, w))
    sh = max(48, int(round(h * (sw / float(w)))))
    im_dp = cv2.resize(im_rgb, (sw, sh), interpolation=cv2.INTER_AREA)
    edge_dp = cv2.resize(edge_map, (sw, sh), interpolation=cv2.INTER_AREA)
    lab = cv2.cvtColor(im_dp, cv2.COLOR_RGB2LAB).astype(np.float32)

    gy = np.linalg.norm(cv2.Scharr(lab, cv2.CV_32F, 0, 1), axis=2)
    gy_hi = max(float(np.percentile(gy, 98.0)), 120.0)
    gy_n = np.clip(gy / gy_hi, 0.0, 1.0)
    col_hi = np.maximum(np.percentile(gy, 96.0, axis=0, keepdims=True), 45.0)
    gy_col = np.clip(gy / col_hi, 0.0, 1.0)
    edge_s = cv2.GaussianBlur(edge_dp, (0, 0), 0.45)

    # Prefix sums along y for tight upper vs lower LAB band separation (immune to dark zenith skies)
    lab_pad = np.vstack([np.zeros((1, sw, 3), np.float32), np.cumsum(lab, axis=0)])
    rows = np.arange(sh, dtype=np.int32)

    def _band_means(radius: int):
        y_up = np.maximum(0, rows - radius)
        y_dn = np.minimum(sh, rows + radius)
        up_cnt = np.maximum(1, rows - y_up)[:, None, None]
        dn_cnt = np.maximum(1, y_dn - rows)[:, None, None]
        up_mean = (lab_pad[rows] - lab_pad[y_up]) / up_cnt
        dn_mean = (lab_pad[y_dn] - lab_pad[rows]) / dn_cnt
        return up_mean, dn_mean

    b_tight = max(3, sh // 24)
    b_med = max(8, sh // 10)
    up_t, dn_t = _band_means(b_tight)
    _, dn_m = _band_means(b_med)
    tight_delta = np.linalg.norm(dn_t - up_t, axis=2)
    med_delta = np.linalg.norm(dn_m - up_t, axis=2)
    dL_tight = dn_t[..., 0] - up_t[..., 0]

    bot_luma = float(np.median(lab[int(0.84 * sh) :, :, 0]))
    top_luma = float(np.median(lab[: max(4, int(0.14 * sh)), :, 0]))

    edge_pad = np.vstack([np.zeros((1, sw), np.float32), np.cumsum(edge_dp, axis=0)])
    up_edge_mean = edge_pad[rows] / np.maximum(1, rows)[:, None]

    # Cloud-top veto when bottom terrain is dark (night/sunset silhouettes): prevent locking onto glowing clouds above terrain
    cloud_pen = np.zeros((sh, sw), dtype=np.float32)
    dark_drop_bonus = np.zeros((sh, sw), dtype=np.float32)
    if bot_luma < 115.0:
        l_blur = cv2.GaussianBlur(lab[..., 0], (9, 5), 0)
        bot_min_below = np.minimum.accumulate(l_blur[::-1, :], axis=0)[::-1]
        bright_cloud_entry = (dL_tight > 6.0) & (dn_t[..., 0] > bot_min_below + 18.0)
        cloud_pen = np.where(
            bright_cloud_entry,
            1.6 * np.clip((dL_tight - 4.0) / 18.0, 0.25, 1.0),
            0.0,
        ).astype(np.float32)
        still_above_dark = (dn_m[..., 0] > bot_min_below + 28.0) & (dn_t[..., 0] > top_luma + 8.0)
        cloud_pen = np.maximum(cloud_pen, np.where(still_above_dark, 0.55, 0.0).astype(np.float32))
        dark_drop_bonus = (
            np.clip((-dL_tight - 3.0) / 28.0, 0.0, 1.0)
            * (dn_t[..., 0] < bot_luma + 35.0)
            * 0.25
        ).astype(np.float32)

    y_min = max(4, int(round(0.08 * sh)))
    y_max = min(sh - 5, int(round(0.88 * sh)))
    if y_max - y_min < 8:
        return None

    # Edge-gated tight contrast so smooth sunset sky gradients never outscore crisp mountain/treeline ridges
    band_c = np.clip((0.75 * tight_delta + 0.25 * med_delta) / 55.0, 0.0, 1.2)
    sharp_edge = np.maximum(edge_s, 0.65 * gy_n + 0.35 * gy_col)
    edge_gate = np.clip(sharp_edge / 0.18, 0.15, 1.0)
    affinity = (
        0.42 * edge_s
        + 0.24 * gy_n
        + 0.16 * gy_col
        + 0.22 * band_c * edge_gate
        + dark_drop_bonus
        - 0.18 * up_edge_mean
        - cloud_pen
    )
    rel_y = (np.arange(y_min, y_max + 1, dtype=np.float32) / float(sh))[:, None]
    border_reg = (
        0.04 * np.square(np.maximum(0.0, 0.15 - rel_y) / 0.15)
        + 0.04 * np.square(np.maximum(0.0, rel_y - 0.82) / 0.18)
    )
    cost = (-affinity[y_min : y_max + 1, :] + border_reg).astype(np.float32)

    # DP across x = 0..sw-1 allowing steeper mountain/treeline peaks |dy| <= 3
    H_dp = y_max - y_min + 1
    dp = np.empty((H_dp, sw), dtype=np.float32)
    back = np.zeros((H_dp, sw), dtype=np.int8)
    dp[:, 0] = cost[:, 0]
    shifts = (-3, -2, -1, 0, 1, 2, 3)
    step_pens = (0.032, 0.015, 0.005, 0.0, 0.005, 0.015, 0.032)
    for x in range(1, sw):
        prev = dp[:, x - 1]
        best_prev = prev.copy()
        best_dy = np.zeros(H_dp, dtype=np.int8)
        for dy, pen in zip(shifts, step_pens):
            if dy == 0:
                continue
            cand = np.full(H_dp, 1e9, dtype=np.float32)
            if dy < 0:
                k = -dy
                cand[: H_dp - k] = prev[k:] + pen
            else:
                k = dy
                cand[k:] = prev[: H_dp - k] + pen
            better = cand < best_prev
            best_prev = np.where(better, cand, best_prev)
            best_dy = np.where(better, dy, best_dy)
        dp[:, x] = cost[:, x] + best_prev
        back[:, x] = best_dy

    y_rel = np.empty(sw, dtype=np.int32)
    cur = int(np.argmin(dp[:, sw - 1]))
    y_rel[sw - 1] = cur
    for x in range(sw - 1, 0, -1):
        cur = cur - int(back[cur, x])
        cur = max(0, min(H_dp - 1, cur))
        y_rel[x - 1] = cur
    y_path = y_rel + y_min

    # Validate seam: genuine cross-seam edge + LAB jump + coherent sky vs terrain (reject clouds/textures/gradients)
    cols = np.arange(sw, dtype=np.int32)
    seam_edges = np.maximum(
        edge_dp[np.maximum(0, y_path - 1), cols],
        np.maximum(edge_dp[y_path, cols], edge_dp[np.minimum(sh - 1, y_path + 1), cols]),
    )
    seam_edge_mean = float(np.mean(seam_edges))
    seam_edge_med = float(np.median(seam_edges))
    seam_deltas = tight_delta[y_path, cols]
    seam_delta_med = float(np.median(seam_deltas))
    if seam_edge_mean < 0.16 or seam_delta_med < 8.0:
        return None

    # Compare region directly above vs below the seam (sky vs terrain coherence)
    yy_dp = np.arange(sh, dtype=np.int32)[:, None]
    y_grid = y_path[None, :]
    b_chk = max(10, sh // 5)
    upper_band = (yy_dp >= np.maximum(0, y_grid - b_chk)) & (yy_dp < np.maximum(1, y_grid - 2))
    lower_band = (yy_dp >= np.minimum(sh - 1, y_grid + 2)) & (yy_dp < np.minimum(sh, y_grid + b_chk))
    sky_all = yy_dp < np.maximum(1, y_grid - 3)
    if not upper_band.any() or not lower_band.any() or not sky_all.any():
        return None

    up_px = lab[upper_band]
    dn_px = lab[lower_band]
    l_up = float(np.median(up_px[:, 0]))
    l_dn = float(np.median(dn_px[:, 0]))
    if l_dn > l_up + 22.0 and bot_luma < l_dn - 26.0:
        return None
    between = float(np.linalg.norm(np.median(up_px, axis=0) - np.median(dn_px, axis=0)))
    within_sky = float(np.mean(np.std(lab[sky_all], axis=0)))
    sky_edge_p75 = float(np.percentile(edge_dp[sky_all], 75))
    fisher = between / max(10.0, within_sky)
    # Reject full-frame chaotic textures (water waves, dense foliage without sky)
    if between < 10.5 or fisher < 0.78:
        return None
    if sky_edge_p75 >= seam_edge_med * 0.85 and fisher < 1.35:
        return None

    # Light smoothing (sigma=0.7) keeps mountain peaks sharp while eliminating pixel staircases
    y_smooth = cv2.GaussianBlur(y_path.astype(np.float32).reshape(1, -1), (0, 0), 0.7).ravel()
    x_dp = np.linspace(0.0, float(w - 1), sw, dtype=np.float32)
    x_full = np.arange(w, dtype=np.float32)
    y_full = np.interp(x_full, x_dp, y_smooth) * (float(h) / float(sh))
    yy_full = np.arange(h, dtype=np.float32)[:, None]
    hor_bin = (yy_full >= y_full[None, :]).astype(np.uint8)

    cover_dp = float(hor_bin.mean())
    if not (0.10 <= cover_dp <= 0.90):
        return None

    clean_bin, soft_alpha, cover, comp_score = _stage_c_cleanup_and_score(hor_bin, im_rgb, edge_map, reject_top_sky=True)
    if not clean_bin.any() or not (0.10 <= cover <= 0.88):
        return None
    seam_bonus = min(1.0, seam_edge_mean * 1.4) * 0.25 + min(1.0, fisher / 3.0) * 0.25
    h_score = float(min(1.0, 0.50 * comp_score + seam_bonus))
    if h_score < 0.34:
        return None
    return clean_bin, soft_alpha, cover, h_score


def _stage_b_cv_fallback(im_rgb, edge_map, try_horizon: bool = True):
    """Stage B: DP skyline horizon or bimodal CIELAB saliency + GrabCut fallback (zero extra models)."""
    import cv2
    import numpy as np

    h, w = im_rgb.shape[:2]
    if float(im_rgb.std()) < 10.0 or float(np.percentile(edge_map, 99.5)) < 0.35:
        return None

    if try_horizon:
        dp_res = _dp_horizon_candidate(im_rgb, edge_map)
        if dp_res is not None:
            cb_h, sa_h, cov_h, sc_h = dp_res
            return cb_h, sa_h, cov_h, sc_h, "cv_horizon"

    scale = min(1.0, 480.0 / float(max(w, h)))
    sw = max(48, int(round(w * scale)))
    sh = max(48, int(round(h * scale)))
    im_s = cv2.resize(im_rgb, (sw, sh), interpolation=cv2.INTER_AREA)
    lab_s = cv2.cvtColor(im_s, cv2.COLOR_RGB2LAB).astype(np.float32)
    edge_s = cv2.resize(edge_map, (sw, sh), interpolation=cv2.INTER_AREA)

    # Bimodal LAB border-contrast saliency + edge density + center prior
    border_px = np.concatenate(
        [
            lab_s[: max(4, sh // 14), :, :].reshape(-1, 3),
            lab_s[:, : max(4, sw // 14), :].reshape(-1, 3),
            lab_s[:, -max(4, sw // 14) :, :].reshape(-1, 3),
        ],
        axis=0,
    )
    bg_med = np.median(border_px, axis=0)
    sal = np.linalg.norm(lab_s - bg_med[None, None, :], axis=2)
    sal = cv2.GaussianBlur(sal, (0, 0), max(2.0, min(sw, sh) * 0.015))
    sal_hi = max(float(np.percentile(sal, 96)), 12.0)
    sal_n = np.clip(sal / sal_hi, 0.0, 1.0)
    edge_density = cv2.GaussianBlur(edge_s, (0, 0), max(2.0, min(sw, sh) * 0.018))
    ed_hi = max(float(np.percentile(edge_density, 96)), 0.15)
    ed_n = np.clip(edge_density / ed_hi, 0.0, 1.0)

    xs = np.linspace(-1.0, 1.0, sw, dtype=np.float32)[None, :]
    ys = np.linspace(-1.0, 1.0, sh, dtype=np.float32)[:, None]
    center_prior = np.exp(-0.5 * ((xs / 0.85) ** 2 + ((ys - 0.08) / 0.85) ** 2))
    comb = 0.62 * sal_n + 0.23 * ed_n + 0.15 * center_prior
    p28 = float(np.percentile(comb, 28))
    p58 = float(np.percentile(comb, 58))
    p82 = float(np.percentile(comb, 82))
    gc_mask2 = np.full((sh, sw), cv2.GC_PR_BGD, dtype=np.uint8)
    gc_mask2[comb <= p28] = cv2.GC_BGD
    gc_mask2[comb >= p58] = cv2.GC_PR_FGD
    gc_mask2[comb >= p82] = cv2.GC_FGD
    gc_res2 = _run_grabcut_scaled(im_s, gc_mask2, max_side=480, iters=2)
    if gc_res2 is None:
        return None
    full_bin2 = cv2.resize(gc_res2, (w, h), interpolation=cv2.INTER_NEAREST)
    cb2, sa2, cov2, sc2 = _stage_c_cleanup_and_score(full_bin2, im_rgb, edge_map, reject_top_sky=True)
    if not (0.015 <= cov2 <= 0.74 and sc2 >= 0.42):
        return None

    # Bimodal & anti-sky-inversion validation (reject water ripples / uniform textures & inverted sky)
    lab_full = cv2.cvtColor(im_rgb, cv2.COLOR_RGB2LAB).astype(np.float32)
    fg_bool = cb2 > 0
    bg_bool = ~fg_bool
    if not fg_bool.any() or not bg_bool.any():
        return None
    fg_px = lab_full[fg_bool]
    bg_px = lab_full[bg_bool]
    between = float(np.linalg.norm(np.median(fg_px, axis=0) - np.median(bg_px, axis=0)))
    within = float(0.5 * (np.mean(np.std(fg_px, axis=0)) + np.mean(np.std(bg_px, axis=0))))
    fisher = between / max(10.0, within)
    if fisher < 1.10 or between < 14.0:
        return None

    # Reject if "foreground" sits at the top border without reaching bottom while brighter than background
    top_fg = int(cb2[:3, :].sum())
    bot_fg = int(cb2[-3:, :].sum())
    if top_fg > 0 and bot_fg == 0 and float(np.median(fg_px[:, 0])) > float(np.median(bg_px[:, 0])) + 8.0:
        return None

    return cb2, sa2, cov2, float(min(1.0, sc2)), "cv_saliency"


def _stage_v5_segment(im_rgb, raw_prob, edge_map):
    """v5 smart segmentation: hysteresis AI subjects + tiny-scrap veto + horizon focal union."""
    import cv2
    import numpy as np

    h, w = im_rgb.shape[:2]
    dp_res = _dp_horizon_candidate(im_rgb, edge_map)
    h_bin, h_alpha, h_cov, h_score = dp_res if dp_res is not None else (None, None, 0.0, 0.0)

    ai_ok = False
    ai_bin = np.zeros((h, w), np.uint8)
    ai_alpha = np.zeros((h, w), np.float32)
    ai_cov = 0.0
    ai_unsure = 0.0
    ai_score = 0.0
    if raw_prob is not None:
        ai_bin, ai_alpha, ai_cov, ai_unsure, ai_score, ai_ok, _ = _stage_a_ai_refine(
            im_rgb, raw_prob, edge_map
        )

    def _horizon_with_focal_hero():
        if raw_prob is None:
            return h_bin, h_alpha, h_cov, ai_unsure, h_score, True, "cv_horizon"
        # Union compact high-confidence foreground objects (e.g., lone glowing tree or parked car)
        # sitting near/above a strong skyline horizon without fusing sky scraps.
        seed_bin = (raw_prob >= 0.55).astype(np.uint8)
        if not seed_bin.any():
            return h_bin, h_alpha, h_cov, ai_unsure, h_score, True, "cv_horizon"
        fb_bin, fb_alpha, fb_cov, fb_sc = _stage_c_cleanup_and_score(
            seed_bin, im_rgb, edge_map, prob_hint=raw_prob, reject_top_sky=True, preserve_thin=True
        )
        if fb_bin.any() and 0.004 <= fb_cov <= 0.14 and fb_sc >= 0.25:
            comb = np.maximum(h_bin, fb_bin).astype(np.uint8)
            comb_a = np.maximum(h_alpha, fb_alpha).astype(np.float32)
            return comb, comb_a, float(comb.mean()), ai_unsure, max(h_score, fb_sc), True, "cv_horizon"
        return h_bin, h_alpha, h_cov, ai_unsure, h_score, True, "cv_horizon"

    if ai_ok:
        # Reject isolated sky moons, corner scraps, or weak tiny patches when a strong skyline horizon exists,
        # while NEVER blindly fusing a pure focal subject (car, plant, deer, tower) with background terrain.
        n_c, _, stats_c, cents_c = cv2.connectedComponentsWithStats(ai_bin, connectivity=8)
        if n_c > 1:
            cid = int(np.argmax(stats_c[1:, cv2.CC_STAT_AREA])) + 1
            bx = int(stats_c[cid, cv2.CC_STAT_LEFT])
            by = int(stats_c[cid, cv2.CC_STAT_TOP])
            bw = int(stats_c[cid, cv2.CC_STAT_WIDTH])
            bh = int(stats_c[cid, cv2.CC_STAT_HEIGHT])
            cx = float(cents_c[cid][0]) / float(max(1, w))
            cy = float(cents_c[cid][1]) / float(max(1, h))
            touches_top = by <= 2
            touches_bot = (by + bh) >= h - 3
            touches_side = (bx <= 2) or ((bx + bw) >= w - 3)
            is_sky_moon = (not touches_bot) and (not touches_top) and (cy < 0.34) and (ai_cov < 0.03) and (bh < 0.25 * h)
            is_side_scrap = touches_side and (ai_cov < 0.055) and (cx < 0.18 or cx > 0.82) and (bh < 0.35 * h)
            is_weak_tiny_scrap = (
                (ai_cov < 0.045 and ai_score < 0.35)
                or (touches_top and (not touches_bot) and ai_cov < 0.06 and ai_score < 0.42)
                or (ai_cov < 0.012 and ai_score < 0.55)
            )
            if (is_sky_moon or is_side_scrap or is_weak_tiny_scrap) and h_bin is not None and h_score >= 0.42:
                return _horizon_with_focal_hero()
            if (is_sky_moon or (ai_cov < 0.012 and ai_score < 0.25)) and h_bin is None:
                ai_ok = False

    if ai_ok:
        return ai_bin, ai_alpha, ai_cov, ai_unsure, ai_score, True, "ai"

    if dp_res is not None:
        return _horizon_with_focal_hero()

    # Stage B bimodal saliency fallback (DP already evaluated above)
    fb = _stage_b_cv_fallback(im_rgb, edge_map, try_horizon=False)
    if fb is not None:
        cb_b, sa_b, cov_b, sc_b, src_b = fb
        return cb_b, sa_b, cov_b, ai_unsure, sc_b, True, src_b

    return np.zeros((h, w), np.uint8), np.zeros((h, w), np.float32), 0.0, ai_unsure, 0.0, False, "none"


_stage_v4_segment = _stage_v5_segment
_stage_v3_segment = _stage_v5_segment


def _compute_contour_ink_colors(im_rgb, edge_mask) -> tuple[str, str]:
    """Compute incoming contour-contrasting ink & accent ember hex colors from the wallpaper."""
    import cv2
    import numpy as np

    if edge_mask is not None and edge_mask.any():
        k = np.ones((7, 7), np.uint8)
        band = cv2.dilate((edge_mask > 0).astype(np.uint8), k, iterations=1) > 0
        px = im_rgb[band]
    else:
        px = im_rgb.reshape(-1, 3)

    if len(px) == 0:
        px = im_rgb.reshape(-1, 3)

    mean_rgb = np.mean(px.astype(np.float32), axis=0) / 255.0
    r_m, g_m, b_m = float(mean_rgb[0]), float(mean_rgb[1]), float(mean_rgb[2])
    luma = 0.2126 * r_m + 0.7152 * g_m + 0.0722 * b_m

    # Extract dominant chromatic hue around contour (or whole image if contour is pure grayscale)
    px_f = px.astype(np.float32) / 255.0
    maxc = px_f.max(axis=1)
    minc = px_f.min(axis=1)
    sat = np.where(maxc > 1e-4, (maxc - minc) / np.maximum(maxc, 1e-4), 0.0)
    vivid = px_f[sat > 0.20]
    if len(vivid) >= 16:
        dom = np.median(vivid, axis=0)
    else:
        all_f = im_rgb.reshape(-1, 3).astype(np.float32) / 255.0
        a_max = all_f.max(axis=1)
        a_min = all_f.min(axis=1)
        a_sat = np.where(a_max > 1e-4, (a_max - a_min) / np.maximum(a_max, 1e-4), 0.0)
        a_viv = all_f[a_sat > 0.22]
        dom = np.median(a_viv, axis=0) if len(a_viv) >= 16 else mean_rgb

    h_dom, s_dom, _ = colorsys.rgb_to_hsv(float(dom[0]), float(dom[1]), float(dom[2]))
    hue = h_dom if s_dom > 0.08 else 0.08

    # High-contrast luminance polarity against incoming contour neighborhood
    ink_val = 0.95 if luma < 0.56 else 0.14
    ink_sat = 0.16 if luma < 0.56 else 0.28
    ir, ig, ib = colorsys.hsv_to_rgb(hue, ink_sat, ink_val)

    ember_val = 0.94 if luma < 0.70 else 0.68
    ember_sat = max(0.58, min(0.88, s_dom * 1.15 if s_dom > 0.12 else 0.72))
    er, eg, eb = colorsys.hsv_to_rgb(hue, ember_sat, ember_val)

    ink_hex = "#{:02x}{:02x}{:02x}".format(
        max(0, min(255, int(round(ir * 255)))),
        max(0, min(255, int(round(ig * 255)))),
        max(0, min(255, int(round(ib * 255)))),
    )
    ember_hex = "#{:02x}{:02x}{:02x}".format(
        max(0, min(255, int(round(er * 255)))),
        max(0, min(255, int(round(eg * 255)))),
        max(0, min(255, int(round(eb * 255)))),
    )
    return ink_hex, ember_hex


def _resample_and_smooth_contour(pts, step: float = 0.6, sigma: float = 1.15):
    """Sub-pixel uniform arc-length resample + periodic circular Gaussian smooth for a closed contour."""
    import numpy as np

    pts = np.asarray(pts, dtype=np.float32)
    if len(pts) < 12:
        return pts
    diffs = np.diff(pts, axis=0, append=pts[:1])
    seg = np.sqrt((diffs * diffs).sum(axis=1))
    total_len = float(seg.sum())
    if total_len < 16.0:
        return pts

    s_cum = np.concatenate([[0.0], np.cumsum(seg)])
    pts_closed = np.vstack([pts, pts[:1]])
    n_samples = max(48, min(8192, int(round(total_len / max(0.5, step)))))
    target_s = np.linspace(0.0, total_len, n_samples, endpoint=False)
    rx = np.interp(target_s, s_cum, pts_closed[:, 0])
    ry = np.interp(target_s, s_cum, pts_closed[:, 1])

    # Periodic circular Gaussian kernel
    rad = max(2, int(round(sigma * 3.0)))
    if rad * 2 + 1 < n_samples:
        kx = np.arange(-rad, rad + 1, dtype=np.float32)
        kern = np.exp(-0.5 * (kx / max(0.5, sigma)) ** 2)
        kern /= float(kern.sum())
        rx_pad = np.concatenate([rx[-rad:], rx, rx[:rad]])
        ry_pad = np.concatenate([ry[-rad:], ry, ry[:rad]])
        rx = np.convolve(rx_pad, kern, mode="valid")
        ry = np.convolve(ry_pad, kern, mode="valid")

    return np.stack([rx, ry], axis=1).astype(np.float32)


def _rasterize_smooth_contours(b_u8, w: int, h: int):
    """Stage D: RETR_CCOMP resampled smooth contours -> interior-only open-polyline parameter map."""
    import cv2
    import numpy as np

    edge = np.zeros((h, w), np.uint8)
    param_at = np.zeros((h, w), np.float32)
    contours, hierarchy = cv2.findContours(b_u8, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE)
    if not contours or hierarchy is None:
        return edge, param_at
    hier = hierarchy[0]
    for idx, c in enumerate(contours):
        is_hole = int(hier[idx][3]) >= 0
        min_area = (0.0025 if is_hole else 0.0010) * w * h
        if len(c) < 36 or abs(cv2.contourArea(c)) < min_area:
            continue
        sm = _resample_and_smooth_contour(c[:, 0, :], step=0.6, sigma=1.15)
        xs = np.clip(np.round(sm[:, 0]).astype(np.int32), 0, w - 1)
        ys = np.clip(np.round(sm[:, 1]).astype(np.int32), 0, h - 1)
        on_border = (xs <= 1) | (xs >= w - 2) | (ys <= 1) | (ys >= h - 2)

        if not on_border.any():
            diffs = np.diff(sm, axis=0, append=sm[:1])
            seg = np.sqrt((diffs * diffs).sum(axis=1))
            s = np.concatenate([[0.0], np.cumsum(seg)[:-1]])
            L = float(s[-1] + seg[-1])
            if L < 16.0:
                continue
            vis_mask = (sm[:, 0] >= 0.10 * w) & (sm[:, 0] <= 0.90 * w)
            if int(vis_mask.sum()) >= max(8, len(sm) // 4):
                top_idx = int(np.argmin(np.where(vis_mask, sm[:, 1], 1e9)))
            else:
                top_idx = int(np.argmin(sm[:, 1]))
            s = (s - s[top_idx]) % L
            p = np.minimum(s, L - s) / max(L / 2.0, 1e-4)
            p_clamped = np.maximum(0.005, np.minimum(1.0, p)).astype(np.float32)

            nxt_x = np.roll(xs, -1)
            nxt_y = np.roll(ys, -1)
            mid_x = (xs + nxt_x) >> 1
            mid_y = (ys + nxt_y) >> 1
            edge[ys, xs] = 1
            param_at[ys, xs] = p_clamped
            edge[mid_y, mid_x] = 1
            param_at[mid_y, mid_x] = p_clamped
            continue

        # Split closed contours touching viewport edges into open interior polylines so
        # edge-length normalization stays 0..1 across the visible contour (zero dead border zone).
        first_border = int(np.flatnonzero(on_border)[0])
        if first_border > 0:
            sm = np.roll(sm, -first_border, axis=0)
            xs = np.roll(xs, -first_border)
            ys = np.roll(ys, -first_border)
            on_border = np.roll(on_border, -first_border)

        interior = ~on_border
        n_pts = len(sm)
        i = 0
        while i < n_pts:
            if not interior[i]:
                i += 1
                continue
            j = i
            while j < n_pts and interior[j]:
                j += 1
            seg_pts = sm[i:j]
            seg_x = xs[i:j]
            seg_y = ys[i:j]
            i = j
            if len(seg_pts) < 8:
                continue
            diffs = np.diff(seg_pts, axis=0)
            steps = np.sqrt((diffs * diffs).sum(axis=1))
            s_cum = np.concatenate([[0.0], np.cumsum(steps)])
            L_int = float(s_cum[-1])
            if L_int < 16.0:
                continue
            vis_mask = (seg_pts[:, 0] >= 0.10 * w) & (seg_pts[:, 0] <= 0.90 * w)
            if int(vis_mask.sum()) >= max(8, len(seg_pts) // 4):
                peak_idx = int(np.argmin(np.where(vis_mask, seg_pts[:, 1], 1e9)))
            else:
                peak_idx = int(np.argmin(seg_pts[:, 1]))
            max_arm = max(float(s_cum[peak_idx]), L_int - float(s_cum[peak_idx]), 1e-4)
            p = np.abs(s_cum - float(s_cum[peak_idx])) / max_arm
            p_clamped = np.maximum(0.005, np.minimum(1.0, p)).astype(np.float32)

            edge[seg_y, seg_x] = 1
            param_at[seg_y, seg_x] = p_clamped
            if len(seg_pts) >= 2:
                mid_x = (seg_x[:-1] + seg_x[1:]) >> 1
                mid_y = (seg_y[:-1] + seg_y[1:]) >> 1
                mid_p = 0.5 * (p_clamped[:-1] + p_clamped[1:])
                edge[mid_y, mid_x] = 1
                param_at[mid_y, mid_x] = mid_p
    return edge, param_at


def _open_wallpaper_rgb_frame(media_path: str):
    """Open frame 0 as RGB Pillow Image for static images, GIFs, or video clips."""
    from PIL import Image, ImageStat

    lower = media_path.lower()
    if lower.endswith(GIF_EXTS):
        raw = Image.open(media_path)
        try:
            raw.seek(0)
        except Exception:
            pass
        return raw.convert("RGB")

    if lower.endswith(VIDEO_EXTS):
        def _mean_luma(img_rgb) -> float:
            try:
                return float(ImageStat.Stat(img_rgb.convert("L")).mean[0])
            except Exception:
                return 0.0

        def _ffmpeg_extract(vf_args: list[str]):
            cmd = [
                "ffmpeg",
                "-y",
                "-v",
                "error",
                "-i",
                media_path,
                *vf_args,
                "-frames:v",
                "1",
                "-f",
                "image2pipe",
                "-vcodec",
                "png",
                "-",
            ]
            proc = subprocess.run(cmd, capture_output=True, timeout=12)
            if proc.returncode != 0 or not proc.stdout:
                return None
            return Image.open(io.BytesIO(proc.stdout)).convert("RGB")

        best_img = None
        try:
            best_img = _ffmpeg_extract([])
            if best_img is None or _mean_luma(best_img) < 8.0:
                alt_img = _ffmpeg_extract(["-vf", "thumbnail=n=30"])
                if alt_img is not None and (best_img is None or _mean_luma(alt_img) > _mean_luma(best_img)):
                    best_img = alt_img
        except Exception:
            best_img = best_img

        if best_img is None:
            try:
                import cv2

                cap = cv2.VideoCapture(media_path)
                try:
                    ok, frame = cap.read()
                    if ok and frame is not None and frame.size > 0:
                        best_img = Image.fromarray(cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)).convert("RGB")
                finally:
                    cap.release()
            except Exception:
                best_img = None

        if best_img is None:
            raise RuntimeError(f"Could not extract video frame from {media_path}")
        return best_img

    return Image.open(media_path).convert("RGB")


def _bake_perfil_pure_or_cv2(img_path: str, force: bool = False, batch_mode: bool = False) -> tuple[str, str] | None:
    if not os.path.isfile(img_path) or not img_path.lower().endswith(WALLFX_EXTS):
        return None

    perfil_dir = os.path.join(CACHE_DIR, "perfil")
    os.makedirs(perfil_dir, exist_ok=True)
    key = _key_for_image(img_path)
    base = os.path.join(perfil_dir, key)
    meta_path = base + ".json"
    campo_path = base + "-campo.png"
    linea_path = base + "-linea.png"
    subject_path = base + "-subject.png"

    if not force and os.path.isfile(meta_path):
        try:
            meta = json.loads(Path(meta_path).read_text(encoding="utf-8"))
            if int(meta.get("v", 1)) >= PERFIL_SCHEMA_VERSION:
                if not meta.get("ok"):
                    return None
                if os.path.isfile(campo_path) and os.path.isfile(linea_path):
                    return campo_path, linea_path
        except Exception:
            pass

    import fcntl
    lock_fh = open(base + ".lock", "w", encoding="utf-8")
    fcntl.flock(lock_fh, fcntl.LOCK_EX)
    try:
        if not force and os.path.isfile(meta_path):
            try:
                meta = json.loads(Path(meta_path).read_text(encoding="utf-8"))
                if int(meta.get("v", 1)) >= PERFIL_SCHEMA_VERSION:
                    if not meta.get("ok"):
                        return None
                    if os.path.isfile(campo_path) and os.path.isfile(linea_path):
                        return campo_path, linea_path
            except Exception:
                pass

        from PIL import Image, ImageFilter

        try:
            im_full = _open_wallpaper_rgb_frame(img_path)
        except Exception:
            return None
        im = im_full.copy()
        im.thumbnail((FIELD_MAX, FIELD_MAX))
        mask_path = base + "-mascara.png"
        # Reuse raw AI probability map across v1->v2 upgrades unless missing or corrupt
        mask_img = None
        if os.path.isfile(mask_path) and not (force and os.environ.get("ALIS_WALLFX_FORCE_REMASK") == "1"):
            try:
                mask_img = Image.open(mask_path).convert("L")
            except Exception:
                mask_img = None
        if mask_img is None:
            mask_img = _cutout_mask(im, batch_mode=batch_mode).convert("L")
            tmp_m = f"{mask_path}.{os.getpid()}.tmp.png"
            mask_img.save(tmp_m, format="PNG")
            os.replace(tmp_m, mask_path)

        try:
            import cv2
            import numpy as np
            try:
                cv2.setNumThreads(_MAX_COMPUTE_THREADS)
            except Exception:
                pass

            im_np = np.asarray(im, dtype=np.uint8)
            raw_prob = np.asarray(mask_img.resize(im.size), dtype=np.float32) / 255.0
            h, w = raw_prob.shape
            edge_map = _compute_edge_strength(im_np)

            b, soft_alpha, cover, unsure, score, ok, source = _stage_v3_segment(im_np, raw_prob, edge_map)

            meta = {
                "v": PERFIL_SCHEMA_VERSION,
                "sv": SUBJECT_MASK_SCHEMA_VERSION,
                "img": img_path,
                "ok": ok,
                "source": source,
                "cover": round(float(cover), 3),
                "unsure": round(float(unsure), 3),
                "score": round(float(score), 3),
                "w": w,
                "h": h,
            }
            if not ok:
                _write_json_atomic(meta_path, meta)
                return None

            # Sub-pixel anti-aliased silhouette + SDF (zero integer staircase)
            alpha_cont = cv2.GaussianBlur(
                np.clip(0.65 * b.astype(np.float32) + 0.35 * soft_alpha, 0.0, 1.0),
                (0, 0),
                0.85,
            )
            b_smooth = (alpha_cont >= 0.5).astype(np.uint8)
            if not b_smooth.any():
                b_smooth = b

            pad = int(SD_RANGE) + 4
            b_pad = cv2.copyMakeBorder(b_smooth, pad, pad, pad, pad, cv2.BORDER_REPLICATE)
            din = cv2.distanceTransform(b_pad, cv2.DIST_L2, 5)[pad:-pad, pad:-pad]
            dout = cv2.distanceTransform(1 - b_pad, cv2.DIST_L2, 5)[pad:-pad, pad:-pad]
            sd = dout - din
            near_iso = np.abs(sd) <= 1.5
            sd = np.where(near_iso, sd + (0.5 - alpha_cont), sd)
            inner = np.clip(din / max(float(np.percentile(din[b_smooth > 0], 99)), 1.0), 0, 1)

            rng = np.random.default_rng(int(key[:8], 16))
            def _np_noise(scale: float):
                nx, ny = int(w / scale) + 3, int(h / scale) + 3
                lat = rng.random((ny, nx))
                xs = np.arange(w) / scale
                ys = np.arange(h) / scale
                ix, iy = xs.astype(int), ys.astype(int)
                fx, fy = xs - ix, ys - iy
                fx = fx * fx * (3 - 2 * fx)
                fy = fy * fy * (3 - 2 * fy)
                top = lat[iy][:, ix] * (1 - fx) + lat[iy][:, ix + 1] * fx
                bot = lat[iy + 1][:, ix] * (1 - fx) + lat[iy + 1][:, ix + 1] * fx
                return top * (1 - fy)[:, None] + bot * fy[:, None]

            noise = 0.6 * _np_noise(max(2.0, w / 9.0)) + 0.4 * _np_noise(max(2.0, w / 28.0))
            warped = dout * (0.75 + 0.5 * noise) + noise * 0.08 * max(w, h)
            outside = b_smooth == 0
            order = np.zeros((h, w), np.float32)
            vals = warped[outside]
            if vals.size > 0:
                r = np.empty(vals.size)
                r[np.argsort(vals, kind="stable")] = np.arange(vals.size)
                order[outside] = r / max(vals.size - 1, 1)

            # Stage D: Resampled smooth RETR_CCOMP interior open-polyline contours
            edge, param_at = _rasterize_smooth_contours(b_smooth, w, h)
            ink_hex, ember_hex = _compute_contour_ink_colors(im_np, edge)
            meta["inkHex"] = ink_hex
            meta["emberHex"] = ember_hex

            line = np.zeros((h, w), np.uint8)
            if edge.any():
                _, labels = cv2.distanceTransformWithLabels(1 - edge, cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL)
                ys, xs = np.nonzero(edge)
                table = np.concatenate([[0], param_at[ys, xs]])
                near = np.abs(sd) < SD_RANGE
                v = table[labels[near]]
                line[near] = np.where(v < 0, 0, np.clip(v * 255, 1, 255)).astype(np.uint8)

            # Pack interior LAB structural sketch ridges into fieldTex.r strictly inside eroded silhouette
            core_in = cv2.erode(b_smooth, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7)), iterations=1) > 0
            sketch_map = np.zeros((h, w), np.float32)
            if int(core_in.sum()) >= 64:
                lab_in = cv2.cvtColor(im_np, cv2.COLOR_RGB2LAB).astype(np.float32)
                gx_in = cv2.Scharr(lab_in, cv2.CV_32F, 1, 0)
                gy_in = cv2.Scharr(lab_in, cv2.CV_32F, 0, 1)
                gmag = np.linalg.norm(np.sqrt(gx_in * gx_in + gy_in * gy_in), axis=2)
                core_vals = gmag[core_in]
                lo = float(np.percentile(core_vals, 74.0))
                hi = max(lo + 40.0, float(np.percentile(core_vals, 98.5)))
                norm_g = np.clip((gmag - lo) / max(1e-4, hi - lo), 0.0, 1.0)
                norm_g = np.power(norm_g, 0.78)
                norm_g = cv2.GaussianBlur(norm_g * core_in.astype(np.float32), (0, 0), 0.45)
                sketch_map = np.where(core_in, np.clip(norm_g, 0.0, 1.0), 0.0)

            rgb = np.zeros((h, w, 3), np.uint8)
            rgb[..., 0] = np.clip(sketch_map * 255.0 + 0.5, 0, 255)
            rgb[..., 1] = np.clip(inner * 255.0 + 0.5, 0, 255)
            rgb[..., 2] = np.clip((sd + SD_RANGE) / (2 * SD_RANGE) * 255.0 + 0.5, 0, 255)

            # Normalized convolution strictly on outside mask prevents 0.0 bleed into background
            out_f = outside.astype(np.float32)
            blur_num = cv2.GaussianBlur(order.astype(np.float32) * out_f, (0, 0), 4.0)
            blur_den = cv2.GaussianBlur(out_f, (0, 0), 4.0)
            smooth = np.where(outside, blur_num / np.maximum(blur_den, 1e-4), 0.0)
            q = np.clip(smooth * 65535.0 + 0.5, 0, 65535).astype(np.uint16)
            linea = np.zeros((h, w, 3), np.uint8)
            linea[..., 0] = line
            linea[..., 1] = q >> 8
            linea[..., 2] = q & 255

            pid = os.getpid()
            for dest, arr in ((campo_path, rgb), (linea_path, linea)):
                tmp = f"{dest}.{pid}.tmp.png"
                Image.fromarray(arr, "RGB").save(tmp)
                os.replace(tmp, dest)

            resample_lanczos = getattr(getattr(Image, "Resampling", Image), "LANCZOS", Image.BICUBIC)
            im_subject = im_full.copy()
            im_subject.thumbnail((SUBJECT_MASK_MAX, SUBJECT_MASK_MAX), resample_lanczos)
            im_subj_np = np.asarray(im_subject, dtype=np.uint8)
            raw_prob_subj = (
                np.asarray(mask_img.resize(im_subject.size, resample_lanczos), dtype=np.float32) / 255.0
                if str(source).startswith("ai")
                else None
            )
            subject_alpha = _refine_subject_alpha(im_subj_np, raw_prob_subj, b, source)
            _save_subject_mask_rgba_np(subject_path, np.clip(subject_alpha * 255.0 + 0.5, 0, 255).astype(np.uint8))
            _write_json_atomic(meta_path, meta)
            return campo_path, linea_path
        except ImportError:
            # Pure-Pillow fallback when ALIS_WALLFX_MOCK_MASK is used in system python without cv2/numpy
            if not os.environ.get("ALIS_WALLFX_MOCK_MASK"):
                return None
            resized = mask_img.resize(im.size)
            w, h = resized.size
            raw_m = resized.tobytes()
            fg_count = sum(1 for px in raw_m if px > 127)
            cover = fg_count / max(1, w * h)
            ok = 0.008 <= cover <= 0.72
            meta = {
                "v": PERFIL_SCHEMA_VERSION,
                "sv": SUBJECT_MASK_SCHEMA_VERSION,
                "img": img_path,
                "ok": ok,
                "source": "mock",
                "cover": round(cover, 3),
                "unsure": 0.0,
                "score": 1.0 if ok else 0.0,
                "w": w,
                "h": h,
            }
            if not ok:
                _write_json_atomic(meta_path, meta)
                return None
            blurred = resized.filter(ImageFilter.GaussianBlur(radius=6.0)).tobytes()
            campo_bytes = bytearray(w * h * 3)
            linea_bytes = bytearray(w * h * 3)
            for idx in range(w * h):
                inside_v = raw_m[idx]
                blur_v = blurred[idx]
                sd_norm = int(max(0, min(255, 128 + (128 - blur_v))))
                campo_bytes[idx * 3] = 255 - blur_v
                campo_bytes[idx * 3 + 1] = inside_v
                campo_bytes[idx * 3 + 2] = sd_norm
                y_ratio = int(((idx // w) / max(1, h - 1)) * 254) + 1
                linea_bytes[idx * 3] = y_ratio if 24 < blur_v < 232 else 0
                out_q = int(((255 - blur_v) / 255.0) * 65535)
                linea_bytes[idx * 3 + 1] = (out_q >> 8) & 255
                linea_bytes[idx * 3 + 2] = out_q & 255
            Image.frombytes("RGB", (w, h), bytes(campo_bytes)).save(campo_path)
            Image.frombytes("RGB", (w, h), bytes(linea_bytes)).save(linea_path)
            _save_subject_mask_rgba_pil(subject_path, resized)
            _write_json_atomic(meta_path, meta)
            return campo_path, linea_path
    finally:
        lock_fh.close()


def _prune_subject_masks_lru(sm_dir: str, max_entries: int = SUBJECT_MASK_LRU_MAX) -> int:
    """Keep at most max_entries newest subject masks under CACHE_DIR/subject-masks/."""
    if not os.path.isdir(sm_dir):
        return 0
    entries: list[tuple[float, str]] = []
    for fn in os.listdir(sm_dir):
        if not fn.endswith(".json"):
            continue
        key = fn[:-5]
        fp = os.path.join(sm_dir, fn)
        try:
            entries.append((os.stat(fp).st_mtime_ns, key))
        except OSError:
            pass
    if len(entries) <= max_entries:
        return 0
    entries.sort(key=lambda item: item[0], reverse=True)
    removed = 0
    for _, key in entries[max_entries:]:
        for ext in (".png", "-mascara.png", "-bgplate.png", ".json", ".lock"):
            try:
                os.unlink(os.path.join(sm_dir, f"{key}{ext}"))
            except FileNotFoundError:
                pass
            except OSError:
                pass
        removed += 1
    return removed


def subject_mask_for_wallpaper(img_path: str, force: bool = False) -> dict:
    """Resolve or extract a clean RGBA subject cutout mask for Desktop Widgets `behindSubject`."""
    clean = img_path[7:] if img_path.startswith("file://") else img_path
    if not clean or not os.path.isfile(clean) or not clean.lower().endswith(STATIC_EXTS):
        return {"ok": False, "reason": "unsupported"}

    key = _key_for_image(clean)
    sm_dir = os.path.join(CACHE_DIR, "subject-masks")
    os.makedirs(sm_dir, exist_ok=True)

    # 1. Reuse favourite perfil subject mask immediately if already baked on current schema
    perfil_dir = os.path.join(CACHE_DIR, "perfil")
    perfil_meta_path = os.path.join(perfil_dir, f"{key}.json")
    perfil_subject_path = os.path.join(perfil_dir, f"{key}-subject.png")
    if not force and os.path.isfile(perfil_subject_path) and os.path.isfile(perfil_meta_path):
        try:
            pmeta = json.loads(Path(perfil_meta_path).read_text(encoding="utf-8"))
            if (
                pmeta.get("ok")
                and int(pmeta.get("v", 1)) >= PERFIL_SCHEMA_VERSION
                and int(pmeta.get("sv", 0)) >= SUBJECT_MASK_SCHEMA_VERSION
            ):
                return {
                    "ok": True,
                    "mask": perfil_subject_path,
                    "source": "perfil",
                    "cover": pmeta.get("cover", 0.0),
                    "score": pmeta.get("score", 1.0),
                }
        except Exception:
            pass

    # 2. Check dedicated LRU cache (untouched by prune_non_favourites)
    sm_mask_path = os.path.join(sm_dir, f"{key}.png")
    sm_mascara_path = os.path.join(sm_dir, f"{key}-mascara.png")
    sm_meta_path = os.path.join(sm_dir, f"{key}.json")
    if not force and os.path.isfile(sm_meta_path):
        try:
            smeta = json.loads(Path(sm_meta_path).read_text(encoding="utf-8"))
            if (
                int(smeta.get("v", 1)) >= PERFIL_SCHEMA_VERSION
                and int(smeta.get("sv", 0)) >= SUBJECT_MASK_SCHEMA_VERSION
            ):
                now = time.time()
                try:
                    os.utime(sm_meta_path, (now, now))
                    if os.path.isfile(sm_mask_path):
                        os.utime(sm_mask_path, (now, now))
                    if os.path.isfile(sm_mascara_path):
                        os.utime(sm_mascara_path, (now, now))
                except OSError:
                    pass
                if smeta.get("ok") and os.path.isfile(sm_mask_path):
                    return {
                        "ok": True,
                        "mask": sm_mask_path,
                        "source": str(smeta.get("source", "cache")),
                        "cover": smeta.get("cover", 0.0),
                        "score": smeta.get("score", 1.0),
                    }
                return {"ok": False, "reason": str(smeta.get("reason", "no_subject"))}
        except Exception:
            pass

    _reexec_in_venv_if_needed()

    import fcntl
    with _ai_inference_lock():
        if not force and os.path.isfile(perfil_subject_path) and os.path.isfile(perfil_meta_path):
            try:
                pmeta = json.loads(Path(perfil_meta_path).read_text(encoding="utf-8"))
                if (
                    pmeta.get("ok")
                    and int(pmeta.get("v", 1)) >= PERFIL_SCHEMA_VERSION
                    and int(pmeta.get("sv", 0)) >= SUBJECT_MASK_SCHEMA_VERSION
                ):
                    return {
                        "ok": True,
                        "mask": perfil_subject_path,
                        "source": "perfil",
                        "cover": pmeta.get("cover", 0.0),
                        "score": pmeta.get("score", 1.0),
                    }
            except Exception:
                pass
        if not force and os.path.isfile(sm_meta_path):
            try:
                smeta = json.loads(Path(sm_meta_path).read_text(encoding="utf-8"))
                if (
                    int(smeta.get("v", 1)) >= PERFIL_SCHEMA_VERSION
                    and int(smeta.get("sv", 0)) >= SUBJECT_MASK_SCHEMA_VERSION
                ):
                    if smeta.get("ok") and os.path.isfile(sm_mask_path):
                        return {
                            "ok": True,
                            "mask": sm_mask_path,
                            "source": str(smeta.get("source", "cache")),
                            "cover": smeta.get("cover", 0.0),
                            "score": smeta.get("score", 1.0),
                        }
                    return {"ok": False, "reason": str(smeta.get("reason", "no_subject"))}
            except Exception:
                pass

        lock_fh = open(os.path.join(sm_dir, f"{key}.lock"), "w", encoding="utf-8")
        fcntl.flock(lock_fh, fcntl.LOCK_EX)
        try:
            # Re-check cache after acquiring lock so concurrent multi-monitor requests never double-extract
            if not force and os.path.isfile(sm_meta_path):
                try:
                    smeta = json.loads(Path(sm_meta_path).read_text(encoding="utf-8"))
                    if (
                        int(smeta.get("v", 1)) >= PERFIL_SCHEMA_VERSION
                        and int(smeta.get("sv", 0)) >= SUBJECT_MASK_SCHEMA_VERSION
                    ):
                        if smeta.get("ok") and os.path.isfile(sm_mask_path):
                            return {
                                "ok": True,
                                "mask": sm_mask_path,
                                "source": str(smeta.get("source", "cache")),
                                "cover": smeta.get("cover", 0.0),
                                "score": smeta.get("score", 1.0),
                            }
                        return {"ok": False, "reason": str(smeta.get("reason", "no_subject"))}
                except Exception:
                    pass

            try:
                from PIL import Image
            except ImportError:
                return {"ok": False, "reason": "pil_unavailable"}

            im_full = Image.open(clean).convert("RGB")
            im = im_full.copy()
            im.thumbnail((FIELD_MAX, FIELD_MAX))

            # Reuse cached raw AI probability map from perfil or subject-masks when present
            perfil_mascara_path = os.path.join(perfil_dir, f"{key}-mascara.png")
            raw_prob_img = None
            force_remask = force and os.environ.get("ALIS_WALLFX_FORCE_REMASK") == "1"
            if not force_remask:
                for cand_m in (perfil_mascara_path, sm_mascara_path):
                    if os.path.isfile(cand_m):
                        try:
                            raw_prob_img = Image.open(cand_m).convert("L")
                            break
                        except Exception:
                            raw_prob_img = None
            if raw_prob_img is None and _ai_available():
                try:
                    raw_prob_img = _cutout_mask(im, batch_mode=False).convert("L")
                    tmp_sm = f"{sm_mascara_path}.{os.getpid()}.tmp.png"
                    raw_prob_img.save(tmp_sm, format="PNG")
                    os.replace(tmp_sm, sm_mascara_path)
                except Exception:
                    raw_prob_img = None

            try:
                import cv2
                import numpy as np
                try:
                    cv2.setNumThreads(_MAX_COMPUTE_THREADS)
                except Exception:
                    pass

                im_np = np.asarray(im, dtype=np.uint8)
                edge_map = _compute_edge_strength(im_np)
                raw_prob = np.asarray(raw_prob_img.resize(im.size), dtype=np.float32) / 255.0 if raw_prob_img is not None else None
                clean_bin, soft_alpha, cover, _, score, ok, source = _stage_v3_segment(im_np, raw_prob, edge_map)

                if ok and soft_alpha is not None:
                    resample_lanczos = getattr(getattr(Image, "Resampling", Image), "LANCZOS", Image.BICUBIC)
                    im_subject = im_full.copy()
                    im_subject.thumbnail((SUBJECT_MASK_MAX, SUBJECT_MASK_MAX), resample_lanczos)
                    im_subj_np = np.asarray(im_subject, dtype=np.uint8)
                    raw_prob_subj = (
                        np.asarray(raw_prob_img.resize(im_subject.size, resample_lanczos), dtype=np.float32) / 255.0
                        if (raw_prob_img is not None and str(source).startswith("ai"))
                        else None
                    )
                    subject_alpha = _refine_subject_alpha(im_subj_np, raw_prob_subj, clean_bin, source)
                    _save_subject_mask_rgba_np(sm_mask_path, np.clip(subject_alpha * 255.0 + 0.5, 0, 255).astype(np.uint8))
                    smeta = {
                        "v": PERFIL_SCHEMA_VERSION,
                        "sv": SUBJECT_MASK_SCHEMA_VERSION,
                        "img": clean,
                        "ok": True,
                        "source": source,
                        "cover": round(float(cover), 3),
                        "score": round(float(score), 3),
                    }
                    _write_json_atomic(sm_meta_path, smeta)
                    _prune_subject_masks_lru(sm_dir)
                    return {
                        "ok": True,
                        "mask": sm_mask_path,
                        "source": source,
                        "cover": smeta["cover"],
                        "score": smeta["score"],
                    }

                smeta = {
                    "v": PERFIL_SCHEMA_VERSION,
                    "sv": SUBJECT_MASK_SCHEMA_VERSION,
                    "img": clean,
                    "ok": False,
                    "reason": "no_subject",
                }
                _write_json_atomic(sm_meta_path, smeta)
                _prune_subject_masks_lru(sm_dir)
                return {"ok": False, "reason": "no_subject"}
            except ImportError:
                if raw_prob_img is not None and os.environ.get("ALIS_WALLFX_MOCK_MASK"):
                    resized = raw_prob_img.resize(im.size)
                    raw_m = resized.tobytes()
                    cover = sum(1 for px in raw_m if px > 127) / float(max(1, len(raw_m)))
                    ok = 0.008 <= cover <= 0.78
                    if ok:
                        _save_subject_mask_rgba_pil(sm_mask_path, resized)
                        smeta = {
                            "v": PERFIL_SCHEMA_VERSION,
                            "sv": SUBJECT_MASK_SCHEMA_VERSION,
                            "img": clean,
                            "ok": True,
                            "source": "mock",
                            "cover": round(cover, 3),
                            "score": 1.0,
                        }
                        _write_json_atomic(sm_meta_path, smeta)
                        _prune_subject_masks_lru(sm_dir)
                        return {"ok": True, "mask": sm_mask_path, "source": "mock", "cover": smeta["cover"], "score": 1.0}
                return {"ok": False, "reason": "cv_unavailable"}
        finally:
            lock_fh.close()


def _spawn_background_bake(img_path: str, force: bool = False) -> None:
    if not _ai_available() or os.environ.get("ALIS_WALLFX_NO_BG_SPAWN") == "1":
        return
    py = VENV_PY if os.path.isfile(VENV_PY) else sys.executable
    cmd = ["/usr/bin/nice", "-n", "19", py, os.path.abspath(__file__), "bake", img_path]
    if force:
        cmd.append("--force")
    try:
        subprocess.Popen(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except OSError:
        pass


def resolve_for_wallpaper(img_path: str, fav_override: bool | None = None, fav_file: str | None = None) -> dict:
    clean = img_path[7:] if img_path.startswith("file://") else img_path
    if not clean or not os.path.isfile(clean) or not clean.lower().endswith(WALLFX_EXTS):
        return {"eligible": False, "reason": "unsupported"}

    if fav_override is None:
        fav_db = load_favourites(fav_file)
        is_fav = is_favourite_image(clean, fav_db)
    else:
        is_fav = fav_override

    if not is_fav:
        return {"eligible": False, "reason": "not_favourite"}

    perfil_dir = os.path.join(CACHE_DIR, "perfil")
    key = _key_for_image(clean)
    base = os.path.join(perfil_dir, key)
    meta_path = base + ".json"
    campo_path = base + "-campo.png"
    linea_path = base + "-linea.png"
    mascara_path = base + "-mascara.png"

    meta = None
    if os.path.isfile(meta_path):
        try:
            meta = json.loads(Path(meta_path).read_text(encoding="utf-8"))
        except Exception:
            meta = None

    if meta is not None and meta.get("ok") and os.path.isfile(campo_path) and os.path.isfile(linea_path):
        # Return existing v1/v2 perfil immediately; silently queue background v2 upgrade if mascara is present
        upgrading = False
        if int(meta.get("v", 1)) < PERFIL_SCHEMA_VERSION and _ai_available() and os.path.isfile(mascara_path):
            _spawn_background_bake(clean, force=True)
            upgrading = True
        return {
            "eligible": True,
            "mode": "perfil",
            "modeId": 1,
            "field": campo_path,
            "line": linea_path,
            "glow": 1.0,
            "lineW": 2.2,
            "sdRange": SD_RANGE,
            "inkHex": str(meta.get("inkHex", "")),
            "emberHex": str(meta.get("emberHex", "")),
            "baked": True,
            "upgrading": upgrading,
        }

    needs_bake = (meta is None or (not meta.get("ok") and int(meta.get("v", 1)) < PERFIL_SCHEMA_VERSION)) and _ai_available()
    if needs_bake:
        _spawn_background_bake(clean, force=meta is not None)

    spread_field, spread_line = ensure_one_spread()
    return {
        "eligible": True,
        "mode": "contagio",
        "modeId": 0,
        "field": spread_field,
        "line": spread_line,
        "glow": 1.0,
        "lineW": 2.2,
        "sdRange": SD_RANGE,
        "baked": meta is not None,
        "bakingQueued": needs_bake,
    }


_KEY_FILE_RE = re.compile(r"^([0-9a-f]{16})(?:-campo\.png|-linea\.png|-mascara\.png|-subject\.png|\.json|\.lock)$")


def _collect_favourite_paths(
    fav_file: str | None = None,
    wallpapers_root: str | None = None,
) -> tuple[list[str], dict[str, bool], set[str]]:
    fav_db = load_favourites(fav_file)
    candidates: list[str] = []
    seen: set[str] = set()
    resolved_basenames: set[str] = set()

    for key in fav_db:
        if os.path.isabs(key) and os.path.isfile(key) and key.lower().endswith(WALLFX_EXTS):
            real = os.path.realpath(key)
            if real not in seen:
                seen.add(real)
                candidates.append(real)
            resolved_basenames.add(os.path.basename(key))
            resolved_basenames.add(os.path.basename(real))

    # Only walk wallpapers_root when legacy basename-only entries exist that have no
    # matching resolved absolute path in favourites.json (keeps 2.5k+ wallpaper trees instant).
    unresolved_basenames = {
        k
        for k in fav_db
        if not os.path.isabs(k) and k.lower().endswith(WALLFX_EXTS) and k not in resolved_basenames
    }
    if unresolved_basenames and wallpapers_root and os.path.isdir(wallpapers_root):
        found_basenames: set[str] = set()
        for dirpath, _, filenames in os.walk(wallpapers_root):
            for fn in filenames:
                if fn in unresolved_basenames:
                    full = os.path.realpath(os.path.join(dirpath, fn))
                    if full not in seen:
                        seen.add(full)
                        candidates.append(full)
                    found_basenames.add(fn)
        unresolved_basenames -= found_basenames

    return candidates, fav_db, unresolved_basenames


def _has_cached_perfil_or_decided(img_path: str) -> tuple[bool, bool]:
    perfil_dir = os.path.join(CACHE_DIR, "perfil")
    key = _key_for_image(img_path)
    base = os.path.join(perfil_dir, key)
    meta_path = base + ".json"
    campo_path = base + "-campo.png"
    linea_path = base + "-linea.png"
    mascara_path = base + "-mascara.png"
    if not os.path.isfile(meta_path):
        return False, False
    try:
        meta = json.loads(Path(meta_path).read_text(encoding="utf-8"))
        ver = int(meta.get("v", 1))
        if not meta.get("ok"):
            if ver < PERFIL_SCHEMA_VERSION:
                return False, False
            return True, False
        if os.path.isfile(campo_path) and os.path.isfile(linea_path):
            if ver < PERFIL_SCHEMA_VERSION and os.path.isfile(mascara_path):
                return False, False
            return True, True
    except Exception:
        pass
    return False, False


def _remove_key_artifacts(perfil_dir: str, key: str) -> bool:
    import fcntl

    lock_path = os.path.join(perfil_dir, f"{key}.lock")
    targets = (
        os.path.join(perfil_dir, f"{key}-campo.png"),
        os.path.join(perfil_dir, f"{key}-linea.png"),
        os.path.join(perfil_dir, f"{key}-mascara.png"),
        os.path.join(perfil_dir, f"{key}-subject.png"),
        os.path.join(perfil_dir, f"{key}.json"),
    )
    lock_fh = None
    try:
        if os.path.exists(lock_path):
            lock_fh = open(lock_path, "r+", encoding="utf-8")
            try:
                fcntl.flock(lock_fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                return False
        for path in targets:
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass
        try:
            os.unlink(lock_path)
        except FileNotFoundError:
            pass
        return True
    except OSError:
        return False
    finally:
        if lock_fh is not None:
            try:
                lock_fh.close()
            except OSError:
                pass


def prune_non_favourites(fav_file: str | None = None, wallpapers_root: str | None = None) -> dict:
    candidates, _, unresolved_basenames = _collect_favourite_paths(fav_file, wallpapers_root)
    valid_keys = {_key_for_image(p) for p in candidates}
    perfil_dir = os.path.join(CACHE_DIR, "perfil")
    pruned = 0
    if os.path.isdir(perfil_dir):
        now = time.time()
        keys_found: set[str] = set()
        for fn in os.listdir(perfil_dir):
            if ".tmp.png" in fn:
                fp = os.path.join(perfil_dir, fn)
                try:
                    if now - os.stat(fp).st_mtime > 120:
                        os.unlink(fp)
                except OSError:
                    pass
                continue
            m = _KEY_FILE_RE.match(fn)
            if m:
                keys_found.add(m.group(1))
        for key in keys_found:
            if key in valid_keys:
                continue
            # Preserve legacy basename-only favourite caches if wallpapers_root was unavailable
            if unresolved_basenames:
                meta_path = os.path.join(perfil_dir, f"{key}.json")
                if os.path.isfile(meta_path):
                    try:
                        img = str(json.loads(Path(meta_path).read_text(encoding="utf-8")).get("img") or "")
                        if (
                            img
                            and os.path.basename(img) in unresolved_basenames
                            and os.path.isfile(img)
                            and _key_for_image(img) == key
                        ):
                            continue
                    except Exception:
                        pass
            if _remove_key_artifacts(perfil_dir, key):
                pruned += 1
        perfil_count = sum(1 for fn in os.listdir(perfil_dir) if fn.endswith("-campo.png"))
    else:
        perfil_count = 0

    ov_res = _prune_ov_cache()
    return {
        "pruned": pruned,
        "perfilCached": perfil_count,
        "favouritesTotal": len(candidates),
        "aiAvailable": _ai_available(),
        **ov_res,
    }


def sync_favourites(fav_file: str | None = None, wallpapers_root: str | None = None) -> dict:
    prune_res = prune_non_favourites(fav_file=fav_file, wallpapers_root=wallpapers_root)
    candidates, _, _ = _collect_favourite_paths(fav_file, wallpapers_root)

    ready_count = 0
    fallback_count = 0
    missing: list[str] = []
    for path in candidates:
        decided, is_ok = _has_cached_perfil_or_decided(path)
        if decided:
            if is_ok:
                ready_count += 1
            else:
                fallback_count += 1
        else:
            missing.append(path)

    ai_ok = _ai_available()
    if not missing or not ai_ok:
        return {
            "favouritesTotal": len(candidates),
            "perfilReady": ready_count,
            "perfilCached": prune_res["perfilCached"],
            "contagioFallback": fallback_count + (len(missing) if not ai_ok else 0),
            "pruned": prune_res["pruned"],
            "bakedNow": 0,
            "aiAvailable": ai_ok,
        }

    _reexec_in_venv_if_needed()
    try:
        os.nice(19)
    except OSError:
        pass
    baked_now = 0
    perfil_dir = os.path.join(CACHE_DIR, "perfil")
    with _ai_inference_lock():
        ensure_spread_pool(3)
        remaining_missing: list[str] = []
        for path in missing:
            decided, is_ok = _has_cached_perfil_or_decided(path)
            if decided:
                if is_ok:
                    ready_count += 1
                else:
                    fallback_count += 1
            else:
                remaining_missing.append(path)
        need_ai = sum(
            1 for p in remaining_missing
            if not os.path.isfile(os.path.join(perfil_dir, f"{_key_for_image(p)}-mascara.png"))
        )
        use_batch_ov = need_ai >= 2
        for path in remaining_missing:
            res = _bake_perfil_pure_or_cv2(path, force=True, batch_mode=use_batch_ov)
            if res:
                ready_count += 1
                baked_now += 1
            else:
                fallback_count += 1

    perfil_dir = os.path.join(CACHE_DIR, "perfil")
    perfil_count = (
        sum(1 for fn in os.listdir(perfil_dir) if fn.endswith("-campo.png"))
        if os.path.isdir(perfil_dir)
        else 0
    )
    return {
        "favouritesTotal": len(candidates),
        "perfilReady": ready_count,
        "perfilCached": perfil_count,
        "contagioFallback": fallback_count,
        "pruned": prune_res["pruned"],
        "bakedNow": baked_now,
        "aiAvailable": _ai_available(),
    }


def bake_favourites_only(fav_file: str | None = None, wallpapers_root: str | None = None) -> dict:
    return sync_favourites(fav_file=fav_file, wallpapers_root=wallpapers_root)


def get_status() -> dict:
    spread_dir = os.path.join(CACHE_DIR, "spread")
    perfil_dir = os.path.join(CACHE_DIR, "perfil")
    spread_count = 0
    if os.path.isdir(spread_dir):
        spread_count = sum(
            1 for k in range(POOL)
            if os.path.isfile(os.path.join(spread_dir, f"spread-{k}.png"))
            and os.path.isfile(os.path.join(spread_dir, f"spread-{k}-liso.png"))
        )
    perfil_count = 0
    if os.path.isdir(perfil_dir):
        for fn in os.listdir(perfil_dir):
            if fn.endswith("-campo.png"):
                perfil_count += 1
    return {
        "aiAvailable": _ai_available(),
        "venvPython": VENV_PY,
        "cacheDir": CACHE_DIR,
        "spreadReady": spread_count,
        "perfilCached": perfil_count,
    }


def main(argv: list[str]) -> int:
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    cmd = argv[0]
    rest = argv[1:]
    if cmd == "status":
        print(json.dumps(get_status()))
        return 0
    if cmd == "ensure-spread":
        cnt = int(rest[0]) if rest else 4
        pairs = ensure_spread_pool(cnt)
        print(json.dumps({"ok": True, "count": len(pairs), "first": pairs[0] if pairs else []}))
        return 0
    if cmd == "resolve":
        if not rest:
            print(json.dumps({"eligible": False, "reason": "missing_path"}))
            return 1
        img = rest[0]
        fav_override = None
        fav_file = None
        i = 1
        while i < len(rest):
            if rest[i] == "--favourite" and i + 1 < len(rest):
                fav_override = rest[i + 1] in ("1", "true", "yes")
                i += 2
            elif rest[i] == "--favourites-file" and i + 1 < len(rest):
                fav_file = rest[i + 1]
                i += 2
            else:
                i += 1
        print(json.dumps(resolve_for_wallpaper(img, fav_override=fav_override, fav_file=fav_file)))
        return 0
    if cmd == "bake":
        if not rest:
            return 1
        _reexec_in_venv_if_needed()
        with _ai_inference_lock():
            res = _bake_perfil_pure_or_cv2(rest[0], force="--force" in rest)
        print(json.dumps({"ok": bool(res), "paths": list(res) if res else []}))
        return 0 if res else 1
    if cmd == "subject-mask":
        if not rest:
            print(json.dumps({"ok": False, "reason": "missing_path"}))
            return 1
        res = subject_mask_for_wallpaper(rest[0], force="--force" in rest)
        print(json.dumps(res))
        return 0
    if cmd == "prune":
        fav_file = rest[0] if len(rest) >= 1 and rest[0] else None
        wall_root = rest[1] if len(rest) >= 2 and rest[1] else None
        print(json.dumps(prune_non_favourites(fav_file=fav_file, wallpapers_root=wall_root)))
        return 0
    if cmd in ("sync-favourites", "bake-favourites"):
        fav_file = rest[0] if len(rest) >= 1 and rest[0] else None
        wall_root = rest[1] if len(rest) >= 2 and rest[1] else None
        print(json.dumps(sync_favourites(fav_file=fav_file, wallpapers_root=wall_root)))
        return 0
    print(json.dumps({"error": f"unknown command: {cmd}"}), file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
