#!/usr/bin/env python3
from __future__ import annotations

import argparse
import glob
import json
import math
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path


PRESETS = ("ultrafast", "superfast", "veryfast", "faster", "fast", "medium", "slow", "slower", "veryslow")
ENCODER_MODES = ("quality", "fast_gpu")
CODECS = ("h264", "hevc", "av1")
DEFAULT_FILENAME_FORMAT = "{name}.compressed"
DEFAULT_MUX_OVERHEAD_RATIO = 0.03
STEP_DOWN_60FPS_BPP = 0.018
MIN_TARGET_BPP = 0.0145


@dataclass(frozen=True)
class MediaInfo:
    duration: float
    size_bytes: int
    width: int
    height: int
    has_audio: bool
    fps: float = 0.0


@dataclass(frozen=True)
class EncodePlan:
    budget_bytes: int
    video_kbps: int
    audio_kbps: int
    width: int
    height: int
    fps: float = 0.0


def fail(message: str) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(1)


def require_binary(name: str) -> str:
    path = shutil.which(name)
    if not path:
        fail(f"{name} is required but was not found in PATH")
    return path


def run_json(command: list[str]) -> dict:
    try:
        proc = subprocess.run(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            check=False,
            timeout=30,
        )
    except subprocess.TimeoutExpired:
        fail(f"{command[0]} timed out")
    if proc.returncode != 0:
        detail = "\n".join(proc.stderr.splitlines()[-8:])
        fail(detail or f"{command[0]} failed")
    try:
        return json.loads(proc.stdout)
    except json.JSONDecodeError:
        fail("ffprobe returned invalid JSON")


def parse_frame_rate(raw: object) -> float:
    text = str(raw or "").strip()
    if not text or text in ("0/0", "N/A"):
        return 0.0
    try:
        if "/" in text:
            num_s, den_s = text.split("/", 1)
            den = float(den_s)
            if den <= 0:
                return 0.0
            fps = float(num_s) / den
        else:
            fps = float(text)
    except ValueError:
        return 0.0
    if not math.isfinite(fps) or fps < 1.0 or fps > 240.0:
        return 0.0
    return round(fps, 3)


def probe_media(ffprobe: str, input_path: Path) -> MediaInfo:
    payload = run_json([
        ffprobe,
        "-v", "error",
        "-show_entries", "format=duration:stream=codec_type,width,height,r_frame_rate,avg_frame_rate",
        "-of", "json",
        str(input_path),
    ])
    duration = float(payload.get("format", {}).get("duration") or 0)
    width = 0
    height = 0
    has_audio = False
    fps = 0.0
    for stream in payload.get("streams", []):
        codec_type = stream.get("codec_type")
        if codec_type == "video" and width <= 0:
            width = int(stream.get("width") or 0)
            height = int(stream.get("height") or 0)
            fps = parse_frame_rate(stream.get("avg_frame_rate")) or parse_frame_rate(stream.get("r_frame_rate"))
        elif codec_type == "audio":
            has_audio = True
    if duration <= 0:
        fail("Could not detect video duration")
    if width <= 0 or height <= 0:
        fail("Could not detect video dimensions")
    return MediaInfo(duration, input_path.stat().st_size, width, height, has_audio, fps)


def even(value: float) -> int:
    return max(2, int(round(value)) // 2 * 2)


def resolve_safety_margin_mb(target_mb: float, raw_margin: object) -> float:
    if raw_margin is not None:
        text = str(raw_margin).strip().lower()
        if text not in ("", "auto", "none"):
            try:
                parsed = float(text)
            except ValueError:
                fail(f"Invalid --safety-margin-mb value: {raw_margin}")
            if parsed >= 0.0:
                return min(parsed, max(0.0, target_mb * 0.45))

    auto_margin = min(1.0, max(0.15, target_mb * 0.03))
    return min(auto_margin, max(0.0, target_mb * 0.25))


def choose_target_fps(src_fps: float, max_fps: str, video_bps: float, width: int, height: int) -> float:
    mode = str(max_fps or "auto").strip().lower()
    if mode in ("", "auto"):
        if src_fps > 35.0:
            bpp = video_bps / max(1.0, float(width * height) * src_fps)
            if bpp < STEP_DOWN_60FPS_BPP:
                return 30.0
        return src_fps
    if mode == "keep":
        return src_fps
    try:
        cap = float(mode)
    except ValueError:
        return src_fps
    if not math.isfinite(cap) or cap <= 0.0:
        return src_fps
    if src_fps > 0.0:
        return min(src_fps, cap) if src_fps > cap + 0.5 else src_fps
    return cap if cap < 59.0 else 0.0


def scaled_size(
    info: MediaInfo,
    video_kbps: int,
    requested_max_dimension: int,
    target_fps: float = 0.0,
) -> tuple[int, int]:
    max_dimension = max(240, int(requested_max_dimension))
    source_long_edge = max(info.width, info.height)
    base_long = min(source_long_edge, max_dimension)
    if base_long < source_long_edge:
        base_ratio = base_long / source_long_edge
        base_w, base_h = even(info.width * base_ratio), even(info.height * base_ratio)
    else:
        base_w, base_h = even(info.width), even(info.height)

    eff_fps = target_fps if target_fps > 0.0 else (info.fps if info.fps > 0.0 else 30.0)
    bpp = (video_kbps * 1000.0) / max(1.0, float(base_w * base_h) * eff_fps)
    floor_long = min(base_long, 540)
    if bpp < MIN_TARGET_BPP and base_long > floor_long:
        target_pixels = (video_kbps * 1000.0) / (MIN_TARGET_BPP * eff_fps)
        factor = math.sqrt(max(1.0, target_pixels) / max(1, base_w * base_h))
        desired_long = max(floor_long, min(base_long, round((base_long * factor) / 16.0) * 16))
        ratio = desired_long / source_long_edge
        return even(info.width * ratio), even(info.height * ratio)

    return base_w, base_h


def build_plan(
    info: MediaInfo,
    budget_bytes: int,
    audio_kbps: int,
    max_dimension: int,
    *,
    max_fps: str = "auto",
    mux_overhead_ratio: float = DEFAULT_MUX_OVERHEAD_RATIO,
) -> EncodePlan:
    overhead = max(0.0, min(0.20, float(mux_overhead_ratio)))
    usable_bytes = max(1, int(budget_bytes * (1.0 - overhead)))
    total_bps = max(1000.0, usable_bytes * 8.0 / info.duration)
    audio_bps = 0.0
    if info.has_audio and audio_kbps > 0:
        requested_audio_bps = audio_kbps * 1000.0
        audio_bps = min(requested_audio_bps, total_bps * 0.25)
        if total_bps >= 140_000:
            audio_bps = max(32_000.0, audio_bps)
        elif total_bps >= 70_000:
            audio_bps = max(20_000.0, audio_bps)
        else:
            audio_bps = max(0.0, total_bps * 0.16)
        audio_bps = min(audio_bps, total_bps * 0.45)

    video_bps = max(1000.0, total_bps - audio_bps)
    video_kbps = max(1, math.floor(video_bps / 1000.0))
    final_audio_kbps = max(0, math.floor(audio_bps / 1000.0))

    src_long = max(info.width, info.height)
    cap_long = min(src_long, max(240, int(max_dimension)))
    cap_ratio = cap_long / src_long
    cap_w = even(info.width * cap_ratio) if cap_long < src_long else even(info.width)
    cap_h = even(info.height * cap_ratio) if cap_long < src_long else even(info.height)
    target_fps = choose_target_fps(info.fps, max_fps, video_bps, cap_w, cap_h)
    width, height = scaled_size(info, video_kbps, max_dimension, target_fps)
    return EncodePlan(budget_bytes, video_kbps, final_audio_kbps, width, height, target_fps)


def default_encode_threads() -> int:
    cpu = os.cpu_count() or 4
    return min(6, max(2, cpu // 2))


def is_char_device(path: str) -> bool:
    if not path:
        return False
    try:
        return stat.S_ISCHR(os.stat(path).st_mode)
    except OSError:
        return False


def resolve_vaapi_device(requested: str) -> str:
    if requested and requested != "null" and is_char_device(requested):
        return requested
    if is_char_device("/dev/dri/renderD128"):
        return "/dev/dri/renderD128"
    for candidate in sorted(glob.glob("/dev/dri/renderD*")):
        if is_char_device(candidate):
            return candidate
    return ""


def has_ffmpeg_encoder(ffmpeg: str, encoder: str) -> bool:
    try:
        proc = subprocess.run(
            [ffmpeg, "-hide_banner", "-encoders"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            check=False,
            timeout=15,
        )
    except (OSError, subprocess.SubprocessError):
        return False
    if proc.returncode != 0:
        return False
    for line in proc.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[1] == encoder:
            return True
    return False


def ffmpeg_error(stderr: str, fallback: str) -> RuntimeError:
    detail = "\n".join((stderr or "").splitlines()[-12:])
    return RuntimeError(detail or fallback)


def _write_progress(progress_file: str, attempt: int, pass_num: int, total_passes: int, out_time_us: int, duration_s: float) -> None:
    if not progress_file or duration_s <= 0:
        return
    pass_frac = max(0.0, min(1.0, (out_time_us / 1_000_000.0) / duration_s))
    overall = ((pass_num - 1) + pass_frac) / max(1, total_passes)
    payload = {
        "attempt": attempt,
        "pass": pass_num,
        "totalPasses": total_passes,
        "percent": round(overall * 100.0, 1),
    }
    try:
        tmp = f"{progress_file}.tmp"
        Path(tmp).write_text(json.dumps(payload, separators=(",", ":")), encoding="utf-8")
        os.replace(tmp, progress_file)
    except OSError:
        pass


def run_ffmpeg(
    command: list[str],
    quiet: bool,
    *,
    progress_file: str = "",
    attempt: int = 1,
    pass_num: int = 1,
    total_passes: int = 1,
    duration_s: float = 0.0,
) -> None:
    if progress_file:
        idx = command.index("-i")
        cmd = command[:idx] + ["-progress", "pipe:1", "-nostats"] + command[idx:]
        stderr_lines: list[str] = []
        try:
            proc = subprocess.Popen(
                cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                bufsize=1,
            )
            assert proc.stdout is not None
            for line in proc.stdout:
                line = line.strip()
                if line.startswith("out_time_us="):
                    try:
                        us = int(line.split("=", 1)[1])
                        _write_progress(progress_file, attempt, pass_num, total_passes, us, duration_s)
                    except ValueError:
                        pass
                elif line == "progress=end":
                    _write_progress(progress_file, attempt, pass_num, total_passes, int(duration_s * 1_000_000), duration_s)
            _, err_out = proc.communicate(timeout=1800)
            stderr_lines = (err_out or "").splitlines()
        except subprocess.TimeoutExpired:
            proc.kill()
            raise RuntimeError(f"{command[0]} timed out after 1800s")
        if proc.returncode != 0:
            raise ffmpeg_error("\n".join(stderr_lines), f"{command[0]} failed with exit code {proc.returncode}")
        return

    try:
        proc = subprocess.run(
            command,
            stdout=subprocess.DEVNULL if quiet else None,
            stderr=subprocess.PIPE if quiet else None,
            text=True,
            check=False,
            timeout=1800,
        )
    except subprocess.TimeoutExpired:
        raise RuntimeError(f"{command[0]} timed out after 1800s")
    if proc.returncode != 0:
        raise ffmpeg_error(proc.stderr or "", f"{command[0]} failed with exit code {proc.returncode}")


def should_step_down_fps(plan: EncodePlan, info: MediaInfo) -> bool:
    return plan.fps > 0.0 and (info.fps <= 0.0 or plan.fps < info.fps - 1.0)


def build_video_filters(plan: EncodePlan, info: MediaInfo) -> list[str]:
    filters: list[str] = []
    if should_step_down_fps(plan, info):
        filters.append(f"fps={plan.fps:g}")
    if plan.width != even(info.width) or plan.height != even(info.height):
        filters.append(f"scale={plan.width}:{plan.height}:flags=lanczos")
    return filters


def color_and_gop_args(plan: EncodePlan, info: MediaInfo) -> list[str]:
    eff_fps = plan.fps if plan.fps > 0.0 else (info.fps if info.fps > 0.0 else 30.0)
    gop = max(24, min(300, round(eff_fps * 4)))
    keyint = max(12, min(120, round(eff_fps)))
    return [
        "-colorspace", "bt709",
        "-color_primaries", "bt709",
        "-color_trc", "bt709",
        "-g", str(gop),
        "-keyint_min", str(keyint),
    ]


def software_encoder_for_codec(ffmpeg: str, codec: str) -> str:
    if codec == "hevc":
        if not has_ffmpeg_encoder(ffmpeg, "libx265"):
            fail("libx265 encoder is not available in ffmpeg")
        return "libx265"
    if codec == "av1":
        if not has_ffmpeg_encoder(ffmpeg, "libsvtav1"):
            fail("libsvtav1 encoder is not available in ffmpeg")
        return "libsvtav1"
    return "libx264"


def _svtav1_preset(preset: str) -> str:
    mapping = {
        "ultrafast": "10",
        "superfast": "9",
        "veryfast": "8",
        "faster": "7",
        "fast": "6",
        "medium": "5",
        "slow": "4",
        "slower": "3",
        "veryslow": "2",
    }
    return mapping.get(preset, "5")


def video_args(plan: EncodePlan, preset: str, info: MediaInfo, threads: int, codec: str = "h264", crf_ceiling: int = 0) -> list[str]:
    maxrate_k = max(plan.video_kbps * 2, 4)
    bufsize_k = max(plan.video_kbps * 4, 8)
    args = [
        "-map", "0:v:0",
        "-sn",
    ]
    if codec == "hevc":
        args += [
            "-c:v", "libx265",
            "-preset", preset,
            "-tag:v", "hvc1",
            "-x265-params", f"pools={threads}:aq-mode=3",
        ]
    elif codec == "av1":
        args += [
            "-c:v", "libsvtav1",
            "-preset", _svtav1_preset(preset),
            "-threads", str(threads),
        ]
    else:
        args += [
            "-c:v", "libx264",
            "-preset", preset,
            "-profile:v", "high",
            "-level:v", "4.2",
            "-threads", str(threads),
            "-x264-params", f"threads={threads}:lookahead-threads=1:aq-mode=3",
        ]

    if crf_ceiling > 0:
        args += ["-crf", str(crf_ceiling)]
    else:
        args += ["-b:v", f"{plan.video_kbps}k"]

    args += [
        "-maxrate", f"{maxrate_k}k",
        "-bufsize", f"{bufsize_k}k",
        "-pix_fmt", "yuv420p",
    ] + color_and_gop_args(plan, info)

    filters = build_video_filters(plan, info)
    if filters:
        args += ["-vf", ",".join(filters)]
    return args


def audio_output_args(info: MediaInfo, plan: EncodePlan) -> list[str]:
    if info.has_audio and plan.audio_kbps > 0:
        return ["-map", "0:a:0?", "-c:a", "aac", "-b:a", f"{plan.audio_kbps}k", "-ac", "2"]
    return ["-an"]


def encode_attempt(
    ffmpeg: str,
    input_path: Path,
    output_path: Path,
    temp_output: Path,
    info: MediaInfo,
    plan: EncodePlan,
    preset: str,
    threads: int,
    passlog: Path,
    quiet: bool,
    *,
    codec: str = "h264",
    crf_floor: int = 0,
    progress_file: str = "",
    attempt_num: int = 1,
) -> None:
    io_threads = str(min(2, threads))
    common = [
        ffmpeg, "-hide_banner", "-nostdin", "-y",
        "-threads", io_threads,
        "-filter_threads", io_threads,
        "-i", str(input_path),
    ]
    tail = audio_output_args(info, plan) + ["-map_metadata", "0", "-movflags", "+faststart", str(temp_output)]

    # Optional capped-CRF shortcut ONLY when bitrate budget is very generous (>= 3500 kbps)
    # so static desktop clips do not inflate unnecessarily; falls back to 2-pass if target exceeded.
    if crf_floor > 0 and plan.video_kbps >= 3500 and codec == "h264":
        capped_cmd = common + video_args(plan, preset, info, threads, codec=codec, crf_ceiling=crf_floor) + tail
        temp_output.unlink(missing_ok=True)
        run_ffmpeg(
            capped_cmd,
            quiet,
            progress_file=progress_file,
            attempt=attempt_num,
            pass_num=1,
            total_passes=1,
            duration_s=info.duration,
        )
        if temp_output.exists() and temp_output.stat().st_size <= plan.budget_bytes:
            os.replace(temp_output, output_path)
            return
        temp_output.unlink(missing_ok=True)

    vargs = video_args(plan, preset, info, threads, codec=codec)
    if codec == "hevc":
        # libx265 2-pass uses x265-params pass=1/2 + stats path
        stats_file = str(passlog) + ".stats"
        base_x265 = f"pools={threads}:aq-mode=3:stats={stats_file}"
        idx = vargs.index("-x265-params")
        vargs_p1 = list(vargs)
        vargs_p1[idx + 1] = f"{base_x265}:pass=1"
        vargs_p2 = list(vargs)
        vargs_p2[idx + 1] = f"{base_x265}:pass=2"
        first_pass = common + vargs_p1 + ["-an", "-f", "null", os.devnull]
        second_pass = common + vargs_p2 + tail
        total_passes = 2
    elif codec == "av1":
        # libsvtav1 works best in 1-pass constrained VBR
        first_pass = None
        second_pass = common + vargs + tail
        total_passes = 1
    else:
        first_pass = common + vargs + ["-pass", "1", "-passlogfile", str(passlog), "-an", "-f", "null", os.devnull]
        second_pass = common + vargs + ["-pass", "2", "-passlogfile", str(passlog)] + tail
        total_passes = 2

    temp_output.unlink(missing_ok=True)
    if first_pass is not None:
        run_ffmpeg(
            first_pass,
            quiet,
            progress_file=progress_file,
            attempt=attempt_num,
            pass_num=1,
            total_passes=total_passes,
            duration_s=info.duration,
        )
    run_ffmpeg(
        second_pass,
        quiet,
        progress_file=progress_file,
        attempt=attempt_num,
        pass_num=total_passes,
        total_passes=total_passes,
        duration_s=info.duration,
    )
    if not temp_output.exists() or temp_output.stat().st_size <= 0:
        raise RuntimeError("ffmpeg did not create an output file")
    os.replace(temp_output, output_path)


def encode_attempt_nvenc(
    ffmpeg: str,
    input_path: Path,
    output_path: Path,
    temp_output: Path,
    info: MediaInfo,
    plan: EncodePlan,
    codec: str,
    quiet: bool,
    *,
    progress_file: str = "",
    attempt_num: int = 1,
) -> str:
    nvenc_codec = "hevc_nvenc" if codec == "hevc" else "h264_nvenc"
    if not has_ffmpeg_encoder(ffmpeg, nvenc_codec):
        raise RuntimeError(f"{nvenc_codec} not available")
    filters = build_video_filters(plan, info)
    maxrate_k = max(plan.video_kbps * 2, 4)
    bufsize_k = max(plan.video_kbps * 4, 8)
    cmd = [
        ffmpeg, "-hide_banner", "-nostdin", "-y",
        "-threads", "2", "-filter_threads", "2",
        "-i", str(input_path),
        "-map", "0:v:0", "-sn",
    ]
    if filters:
        cmd += ["-vf", ",".join(filters)]
    cmd += [
        "-c:v", nvenc_codec,
        "-preset", "p5",
        "-rc", "vbr",
        "-b:v", f"{plan.video_kbps}k",
        "-maxrate", f"{maxrate_k}k",
        "-bufsize", f"{bufsize_k}k",
        "-pix_fmt", "yuv420p",
    ] + color_and_gop_args(plan, info)
    if nvenc_codec == "hevc_nvenc":
        cmd += ["-tag:v", "hvc1"]
    else:
        cmd += ["-profile:v", "high"]
    cmd += audio_output_args(info, plan) + ["-map_metadata", "0", "-movflags", "+faststart", str(temp_output)]

    temp_output.unlink(missing_ok=True)
    run_ffmpeg(
        cmd,
        quiet,
        progress_file=progress_file,
        attempt=attempt_num,
        pass_num=1,
        total_passes=1,
        duration_s=info.duration,
    )
    if not temp_output.exists() or temp_output.stat().st_size <= 0:
        raise RuntimeError("ffmpeg did not create an output file")
    os.replace(temp_output, output_path)
    return nvenc_codec


def encode_attempt_vaapi(
    ffmpeg: str,
    input_path: Path,
    output_path: Path,
    temp_output: Path,
    info: MediaInfo,
    plan: EncodePlan,
    vaapi_device: str,
    quiet: bool,
    *,
    codec: str = "h264",
    progress_file: str = "",
    attempt_num: int = 1,
) -> str:
    vaapi_codec = "hevc_vaapi" if codec == "hevc" else "h264_vaapi"
    tail = audio_output_args(info, plan) + ["-map_metadata", "0", "-movflags", "+faststart", str(temp_output)]
    maxrate_k = max(plan.video_kbps * 2, 4)
    bufsize_k = max(plan.video_kbps * 4, 8)
    fps_prefix = f"fps={plan.fps:g}," if should_step_down_fps(plan, info) else ""

    hw_filter = f"{fps_prefix}scale_vaapi=w={plan.width}:h={plan.height}:format=nv12"
    sw_filter = f"{fps_prefix}format=nv12,hwupload,scale_vaapi=w={plan.width}:h={plan.height}:format=nv12"
    enc_tail = [
        "-c:v", vaapi_codec,
        "-rc_mode", "VBR",
        "-b:v", f"{plan.video_kbps}k",
        "-maxrate", f"{maxrate_k}k",
        "-bufsize", f"{bufsize_k}k",
    ] + color_and_gop_args(plan, info)
    if vaapi_codec == "hevc_vaapi":
        enc_tail += ["-tag:v", "hvc1"]
    enc_tail += tail

    hw_decode_cmd = [
        ffmpeg, "-hide_banner", "-nostdin", "-y",
        "-threads", "2", "-filter_threads", "2",
        "-hwaccel", "vaapi",
        "-hwaccel_device", vaapi_device,
        "-hwaccel_output_format", "vaapi",
        "-i", str(input_path),
        "-map", "0:v:0", "-sn",
        "-vf", hw_filter,
    ] + enc_tail

    sw_decode_cmd = [
        ffmpeg, "-hide_banner", "-nostdin", "-y",
        "-threads", "2", "-filter_threads", "2",
        "-vaapi_device", vaapi_device,
        "-i", str(input_path),
        "-map", "0:v:0", "-sn",
        "-vf", sw_filter,
    ] + enc_tail

    temp_output.unlink(missing_ok=True)
    try:
        # Pure hw_decode filter graphs require deinterlace/fps on CPU only if fps_prefix empty
        if fps_prefix:
            raise RuntimeError("CPU fps step-down prefers sw_decode_cmd")
        run_ffmpeg(
            hw_decode_cmd,
            quiet,
            progress_file=progress_file,
            attempt=attempt_num,
            pass_num=1,
            total_passes=1,
            duration_s=info.duration,
        )
    except RuntimeError:
        temp_output.unlink(missing_ok=True)
        run_ffmpeg(
            sw_decode_cmd,
            quiet,
            progress_file=progress_file,
            attempt=attempt_num,
            pass_num=1,
            total_passes=1,
            duration_s=info.duration,
        )

    if not temp_output.exists() or temp_output.stat().st_size <= 0:
        raise RuntimeError("ffmpeg did not create an output file")
    os.replace(temp_output, output_path)
    return vaapi_codec


def default_output_path(input_path: Path) -> Path:
    return input_path.with_name(f"{input_path.stem}.compressed.mp4")


def resolve_output_path(
    input_path: Path,
    filename_format: str | None = None,
    now: datetime | None = None,
) -> Path:
    template = (filename_format or "").strip() or DEFAULT_FILENAME_FORMAT
    if "%" in template:
        stamp = now or datetime.now()
        try:
            rendered = stamp.strftime(template)
        except ValueError:
            def _safe_token(match: re.Match[str]) -> str:
                tok = match.group(0)
                if tok == "%%":
                    return "%"
                try:
                    return stamp.strftime(tok)
                except ValueError:
                    return tok

            rendered = re.sub(r"%[A-Za-z%]", _safe_token, template)
    else:
        rendered = template

    rendered = rendered.replace("{name}", input_path.stem)
    rendered = re.sub(r"[\x00-\x1f/\\]+", "_", rendered).strip()
    if rendered.lower().endswith(".mp4"):
        rendered = rendered[:-4].rstrip()
    rendered = rendered.strip(" .")
    if not rendered or rendered in (".", ".."):
        return default_output_path(input_path)

    candidate = input_path.with_name(f"{rendered}.mp4")
    if candidate.resolve() == input_path.resolve():
        return default_output_path(input_path)
    return candidate


def resolve_encoder_mode(args: argparse.Namespace) -> str:
    explicit = getattr(args, "encoder_mode", None)
    if explicit in ENCODER_MODES:
        return explicit
    if getattr(args, "acceleration", "auto") == "gpu":
        return "fast_gpu"
    return "quality"


def compress(args: argparse.Namespace) -> dict:
    try:
        os.nice(max(0, args.nice))
    except OSError:
        pass

    ffmpeg = require_binary("ffmpeg")
    ffprobe = require_binary("ffprobe")
    input_path = Path(args.input).expanduser().resolve()
    if args.output:
        output_path = Path(args.output).expanduser().resolve()
    else:
        output_path = resolve_output_path(input_path, getattr(args, "filename_format", None))
    if not input_path.is_file():
        fail(f"Input file does not exist: {input_path}")
    if input_path == output_path:
        fail("Output path must be different from input path")

    target_bytes = max(1, int(args.target_mb * 1_000_000))
    safety_margin_mb = resolve_safety_margin_mb(args.target_mb, getattr(args, "safety_margin_mb", "auto"))
    budget_mb = max(0.05, args.target_mb - safety_margin_mb)
    budget_bytes = min(target_bytes, max(1, int(budget_mb * 1_000_000)))
    output_path.parent.mkdir(parents=True, exist_ok=True)

    info = probe_media(ffprobe, input_path)
    if not args.force and info.size_bytes <= target_bytes:
        return {
            "status": "skipped",
            "reason": "already_under_target",
            "input": str(input_path),
            "output": str(input_path),
            "sizeBytes": info.size_bytes,
            "targetBytes": target_bytes,
        }

    threads = args.threads if args.threads > 0 else default_encode_threads()
    codec = getattr(args, "codec", "h264") or "h264"
    encoder_mode = resolve_encoder_mode(args)
    max_fps = str(getattr(args, "max_fps", "auto") or "auto")
    crf_floor = max(0, int(getattr(args, "crf_floor", 0) or 0))
    progress_file = str(getattr(args, "progress_file", "") or "")

    vaapi_device = resolve_vaapi_device(args.hardware_device)
    nvenc_target = "hevc_nvenc" if codec == "hevc" else "h264_nvenc"
    vaapi_target = "hevc_vaapi" if codec == "hevc" else "h264_vaapi"
    can_nvenc = (
        encoder_mode == "fast_gpu"
        and args.acceleration != "software"
        and codec in ("h264", "hevc")
        and has_ffmpeg_encoder(ffmpeg, nvenc_target)
    )
    can_vaapi = (
        encoder_mode == "fast_gpu"
        and args.acceleration != "software"
        and codec in ("h264", "hevc")
        and bool(vaapi_device)
        and has_ffmpeg_encoder(ffmpeg, vaapi_target)
    )
    sw_encoder = software_encoder_for_codec(ffmpeg, codec)
    retries = max(0, args.retries)

    temp_output = output_path.with_name(f".{output_path.stem}.tmp-{os.getpid()}{output_path.suffix or '.mp4'}")
    last_error = None
    attempt_budget = budget_bytes
    with tempfile.TemporaryDirectory(prefix="alis-upload-compress-") as temp_dir:
        for attempt in range(retries + 1):
            plan = build_plan(info, attempt_budget, args.audio_kbps, args.max_dimension, max_fps=max_fps)
            passlog = Path(temp_dir) / f"pass-{attempt}"
            encoder_used = sw_encoder
            try:
                encoded_with_hw = False
                if encoder_mode == "fast_gpu" and (attempt == 0 or attempt < retries or args.acceleration == "gpu"):
                    if can_nvenc:
                        try:
                            encoder_used = encode_attempt_nvenc(
                                ffmpeg, input_path, output_path, temp_output, info, plan, codec, args.quiet,
                                progress_file=progress_file, attempt_num=attempt + 1,
                            )
                            encoded_with_hw = True
                        except RuntimeError:
                            can_nvenc = False
                    if not encoded_with_hw and can_vaapi:
                        try:
                            encoder_used = encode_attempt_vaapi(
                                ffmpeg, input_path, output_path, temp_output, info, plan, vaapi_device, args.quiet,
                                codec=codec, progress_file=progress_file, attempt_num=attempt + 1,
                            )
                            encoded_with_hw = True
                        except RuntimeError:
                            if args.acceleration == "gpu" and not can_nvenc:
                                raise
                            can_vaapi = False

                if not encoded_with_hw:
                    encoder_used = sw_encoder
                    encode_attempt(
                        ffmpeg, input_path, output_path, temp_output, info, plan, args.preset, threads, passlog, args.quiet,
                        codec=codec, crf_floor=crf_floor, progress_file=progress_file, attempt_num=attempt + 1,
                    )

                size_bytes = output_path.stat().st_size
                if size_bytes <= target_bytes:
                    eff_fps = plan.fps if plan.fps > 0 else info.fps
                    return {
                        "status": "compressed",
                        "input": str(input_path),
                        "output": str(output_path),
                        "sizeBytes": size_bytes,
                        "targetBytes": target_bytes,
                        "videoKbps": plan.video_kbps,
                        "audioKbps": plan.audio_kbps,
                        "width": plan.width,
                        "height": plan.height,
                        "fps": eff_fps,
                        "codec": codec,
                        "encoderMode": encoder_mode,
                        "attempt": attempt + 1,
                        "encoder": encoder_used,
                    }

                last_error = RuntimeError(f"output exceeded target ({size_bytes} > {target_bytes})")
                ratio = target_bytes / float(max(1, size_bytes))
                attempt_budget = max(1, int(min(attempt_budget * 0.94, attempt_budget * ratio * 0.96)))
                output_path.unlink(missing_ok=True)
            except RuntimeError as error:
                last_error = error
                temp_output.unlink(missing_ok=True)
                attempt_budget = max(1, int(attempt_budget * 0.90))
            finally:
                for file in Path(temp_dir).glob(f"{passlog.name}*"):
                    file.unlink(missing_ok=True)

    fail(str(last_error or "compression failed"))


def main() -> None:
    parser = argparse.ArgumentParser(description="Compress a video into an upload-friendly size budget.")
    parser.add_argument("--input", required=True)
    parser.add_argument("--output")
    parser.add_argument("--filename-format", default="")
    parser.add_argument("--target-mb", type=float, default=10.0)
    parser.add_argument("--safety-margin-mb", default="auto")
    parser.add_argument("--audio-kbps", type=int, default=96)
    parser.add_argument("--preset", choices=PRESETS, default="slow")
    parser.add_argument("--max-dimension", type=int, default=1280)
    parser.add_argument("--max-fps", default="auto")
    parser.add_argument("--encoder-mode", choices=ENCODER_MODES, default=None)
    parser.add_argument("--codec", choices=CODECS, default="h264")
    parser.add_argument("--crf-floor", type=int, default=21)
    parser.add_argument("--acceleration", choices=("auto", "gpu", "software"), default="auto")
    parser.add_argument("--hardware-device", default="")
    parser.add_argument("--threads", type=int, default=0)
    parser.add_argument("--retries", type=int, default=3)
    parser.add_argument("--nice", type=int, default=10)
    parser.add_argument("--progress-file", default="")
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--quiet", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    result = compress(args)
    print(json.dumps(result, separators=(",", ":")) if args.json else result["output"])


if __name__ == "__main__":
    main()
