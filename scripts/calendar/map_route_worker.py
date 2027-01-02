#!/usr/bin/env python3
"""Lightweight background worker for Alis Calendar & Planner smart route maps.

Pure Python 3 stdlib (zero pycairo / QtWebEngine / pip dependencies):
- Geocodes addresses via Nominatim (with SQLite cache, plus direct lat,lon / Google Maps URL parsing)
- Computes routes & alternatives via OSRM (motorbike/car/walk) or optional Google Routes API v2
- Simplifies polylines (Douglas-Peucker) and calculates 'Leave by' departure times
- Fetches and disk-caches HiDPI map tiles concurrently with an 80 MB LRU cap
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timedelta, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import re
import sqlite3
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

USER_AGENT = "Alis-Calendar-Map/1.0 (+https://github.com/llocphann/Alis)"
GEOCODE_TTL_SEC = 30 * 24 * 3600
ROUTE_TTL_SEC = 15 * 60
TILE_TTL_SEC = 14 * 24 * 3600
MAX_TILE_CACHE_BYTES = 80 * 1024 * 1024

_COORD_PAIR_RE = re.compile(
    r"^\s*(-?\d{1,2}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)\s*$"
)
_GMAPS_AT_RE = re.compile(r"@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)")
_GMAPS_Q_RE = re.compile(r"[?&](?:q|ll|destination)=(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)")
_TILE_KEY_RE = re.compile(r"^(\d{1,2})/(\d+)/(\d+)$")


def default_cache_dir() -> Path:
    base = os.environ.get("XDG_CACHE_HOME", "").strip()
    root = Path(base).expanduser() if base else (Path.home() / ".cache")
    return root / "alis" / "map-cache"


def _open_db(cache_dir: Path) -> sqlite3.Connection:
    cache_dir.mkdir(parents=True, exist_ok=True)
    db_path = cache_dir / "map_routes.sqlite3"
    conn = sqlite3.connect(str(db_path), timeout=5.0)
    conn.execute("PRAGMA busy_timeout=5000")
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA synchronous=NORMAL")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS geocode_cache (
            query_key TEXT PRIMARY KEY,
            payload TEXT NOT NULL,
            updated_at REAL NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS route_cache (
            route_key TEXT PRIMARY KEY,
            payload TEXT NOT NULL,
            updated_at REAL NOT NULL
        )
        """
    )
    conn.commit()
    return conn


def _http_json(
    url: str,
    *,
    method: str = "GET",
    headers: dict[str, str] | None = None,
    body: bytes | None = None,
    timeout: float = 12.0,
) -> dict | list:
    req_headers = {"User-Agent": USER_AGENT, "Accept": "application/json"}
    if headers:
        req_headers.update(headers)
    req = urllib.request.Request(url, data=body, headers=req_headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read(4 * 1024 * 1024)
    return json.loads(raw.decode("utf-8"))


def parse_direct_coords(text: str) -> tuple[float, float] | None:
    s = str(text or "").strip()
    if not s:
        return None
    for pat in (_COORD_PAIR_RE, _GMAPS_AT_RE, _GMAPS_Q_RE):
        m = pat.search(s)
        if m:
            lat, lon = float(m.group(1)), float(m.group(2))
            if -90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0:
                return lat, lon
    return None


def geocode_address(query: str, conn: sqlite3.Connection) -> dict | None:
    clean = str(query or "").strip()
    if not clean:
        return None
    direct = parse_direct_coords(clean)
    if direct is not None:
        lat, lon = direct
        return {"lat": lat, "lon": lon, "label": clean, "query": clean, "source": "coords"}

    qkey = hashlib.sha256(clean.lower().encode("utf-8")).hexdigest()
    now = time.time()
    row = conn.execute(
        "SELECT payload, updated_at FROM geocode_cache WHERE query_key = ?", (qkey,)
    ).fetchone()
    if row and (now - float(row[1])) < GEOCODE_TTL_SEC:
        try:
            cached = json.loads(row[0])
            if isinstance(cached, dict) and "lat" in cached and "lon" in cached:
                cached["cached"] = True
                return cached
        except (ValueError, TypeError):
            pass

    base_url = os.environ.get(
        "ALIS_NOMINATIM_URL", "https://nominatim.openstreetmap.org/search"
    ).strip()
    qs = urllib.parse.urlencode({"q": clean, "format": "json", "limit": "1", "addressdetails": "0"})
    sep = "&" if "?" in base_url else "?"
    url = f"{base_url}{sep}{qs}"
    try:
        data = _http_json(url, timeout=10.0)
    except Exception:
        return None

    if not isinstance(data, list) or not data:
        return None
    hit = data[0]
    try:
        lat = float(hit["lat"])
        lon = float(hit["lon"])
    except (KeyError, TypeError, ValueError):
        return None
    if not (-90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0):
        return None
    label = str(hit.get("display_name") or clean).strip()
    short_label = ", ".join(p.strip() for p in label.split(",")[:3]) or clean
    result = {
        "lat": lat,
        "lon": lon,
        "label": short_label,
        "fullLabel": label,
        "query": clean,
        "source": "nominatim",
    }
    conn.execute(
        "REPLACE INTO geocode_cache (query_key, payload, updated_at) VALUES (?, ?, ?)",
        (qkey, json.dumps(result), now),
    )
    conn.commit()
    return result


def decode_google_polyline(encoded: str) -> list[list[float]]:
    points: list[list[float]] = []
    index = 0
    lat = 0
    lng = 0
    length = len(encoded)
    while index < length:
        for is_lng in (False, True):
            shift = 0
            result = 0
            while index < length:
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            delta = ~(result >> 1) if (result & 1) else (result >> 1)
            if is_lng:
                lng += delta
            else:
                lat += delta
        points.append([round(lat / 1e5, 6), round(lng / 1e5, 6)])
    return points


def _perp_distance(pt: list[float], start: list[float], end: list[float]) -> float:
    dx = end[0] - start[0]
    dy = end[1] - start[1]
    if dx == 0.0 and dy == 0.0:
        return math.hypot(pt[0] - start[0], pt[1] - start[1])
    t = ((pt[0] - start[0]) * dx + (pt[1] - start[1]) * dy) / (dx * dx + dy * dy)
    t = max(0.0, min(1.0, t))
    proj_x = start[0] + t * dx
    proj_y = start[1] + t * dy
    return math.hypot(pt[0] - proj_x, pt[1] - proj_y)


def simplify_polyline(points: list[list[float]], max_points: int = 120) -> list[list[float]]:
    if len(points) <= max_points:
        return [[round(p[0], 6), round(p[1], 6)] for p in points]

    # Compute bounding span for adaptive epsilon
    lats = [p[0] for p in points]
    lons = [p[1] for p in points]
    span = max(max(lats) - min(lats), max(lons) - min(lons), 1e-5)

    def _dp(pts: list[list[float]], eps: float) -> list[list[float]]:
        if len(pts) <= 2:
            return pts
        stack = [(0, len(pts) - 1)]
        keep = [False] * len(pts)
        keep[0] = True
        keep[-1] = True
        while stack:
            i, j = stack.pop()
            max_d = -1.0
            max_idx = -1
            for k in range(i + 1, j):
                d = _perp_distance(pts[k], pts[i], pts[j])
                if d > max_d:
                    max_d = d
                    max_idx = k
            if max_d > eps and max_idx > 0:
                keep[max_idx] = True
                stack.append((i, max_idx))
                stack.append((max_idx, j))
        return [pts[idx] for idx, flag in enumerate(keep) if flag]

    eps = span * 0.0025
    simplified = _dp(points, eps)
    while len(simplified) > max_points and eps < span * 0.25:
        eps *= 1.6
        simplified = _dp(simplified, eps)
    if len(simplified) > max_points:
        step = max(1, len(simplified) // (max_points - 1))
        simplified = simplified[::step]
        if simplified[-1] != points[-1]:
            simplified.append(points[-1])
    return [[round(p[0], 6), round(p[1], 6)] for p in simplified]


def _haversine_meters(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2.0 * r * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def _fetch_osrm_routes(origin: dict, dest: dict, mode: str) -> list[dict]:
    profile = "foot" if mode == "walk" else "driving"
    base = os.environ.get("ALIS_OSRM_URL", "https://router.project-osrm.org/route/v1").rstrip("/")
    coords = f"{origin['lon']},{origin['lat']};{dest['lon']},{dest['lat']}"
    url = f"{base}/{profile}/{coords}?overview=full&geometries=geojson&alternatives=true&steps=false"
    data = _http_json(url, timeout=12.0)
    if not isinstance(data, dict) or data.get("code") != "Ok":
        return []
    raw_routes = data.get("routes") or []
    routes: list[dict] = []
    for idx, r in enumerate(raw_routes[:3]):
        geom = (r.get("geometry") or {}).get("coordinates") or []
        pts = [[float(c[1]), float(c[0])] for c in geom if isinstance(c, (list, tuple)) and len(c) >= 2]
        if len(pts) < 2:
            continue
        dist = float(r.get("distance") or 0.0)
        dur = float(r.get("duration") or 0.0)
        # Motorbike urban adjustment: slightly quicker through city intersections than car baseline
        if mode == "motorbike" and dur > 0:
            dur = max(60.0, dur * 0.86)
        legs = r.get("legs") or []
        summary = str((legs[0] or {}).get("summary") or "").strip() if legs else ""
        routes.append(
            {
                "id": idx,
                "durationSec": int(round(dur)),
                "distanceMeters": int(round(dist)),
                "summary": summary or ("Fastest" if idx == 0 else f"Alternative {idx}"),
                "points": simplify_polyline(pts),
            }
        )
    return routes


def _fetch_google_routes(origin: dict, dest: dict, mode: str, api_key: str) -> list[dict]:
    travel_map = {"motorbike": "TWO_WHEELER", "car": "DRIVE", "walk": "WALK"}
    travel_mode = travel_map.get(mode, "TWO_WHEELER")
    url = os.environ.get(
        "ALIS_GOOGLE_ROUTES_URL", "https://routes.googleapis.com/directions/v2:computeRoutes"
    ).strip()
    payload = {
        "origin": {"location": {"latLng": {"latitude": origin["lat"], "longitude": origin["lon"]}}},
        "destination": {"location": {"latLng": {"latitude": dest["lat"], "longitude": dest["lon"]}}},
        "travelMode": travel_mode,
        "computeAlternativeRoutes": True,
        "polylineQuality": "OVERVIEW",
    }
    if travel_mode in ("DRIVE", "TWO_WHEELER"):
        payload["routingPreference"] = "TRAFFIC_AWARE"
    headers = {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": api_key,
        "X-Goog-FieldMask": "routes.duration,routes.distanceMeters,routes.description,routes.polyline.encodedPolyline",
    }
    data = _http_json(url, method="POST", headers=headers, body=json.dumps(payload).encode("utf-8"), timeout=12.0)
    raw_routes = data.get("routes") if isinstance(data, dict) else []
    routes: list[dict] = []
    for idx, r in enumerate((raw_routes or [])[:3]):
        enc = ((r.get("polyline") or {}).get("encodedPolyline")) or ""
        pts = decode_google_polyline(enc) if enc else []
        if len(pts) < 2:
            continue
        dur_str = str(r.get("duration") or "0s").rstrip("s")
        try:
            dur = int(round(float(dur_str)))
        except ValueError:
            dur = 0
        dist = int(round(float(r.get("distanceMeters") or 0)))
        summary = str(r.get("description") or "").strip()
        routes.append(
            {
                "id": idx,
                "durationSec": dur,
                "distanceMeters": dist,
                "summary": summary or ("Fastest" if idx == 0 else f"Alternative {idx}"),
                "points": simplify_polyline(pts),
            }
        )
    return routes


def compute_leave_by(event_start_iso: str, duration_sec: int, buffer_min: int) -> tuple[str, str]:
    raw = str(event_start_iso or "").strip()
    if not raw or duration_sec <= 0:
        return "", ""
    try:
        iso_clean = raw.replace("Z", "+00:00")
        dt = datetime.fromisoformat(iso_clean)
        if dt.tzinfo is not None:
            dt = dt.astimezone()
        leave_dt = dt - timedelta(seconds=int(duration_sec) + max(0, int(buffer_min)) * 60)
        return leave_dt.strftime("%H:%M"), leave_dt.isoformat()
    except (ValueError, TypeError):
        return "", ""


def build_directions_url(origin: dict | None, dest: dict, mode: str) -> str:
    dest_q = f"{dest['lat']:.6f},{dest['lon']:.6f}" if dest.get("lat") is not None else dest.get("query", "")
    if origin and origin.get("lat") is not None:
        orig_q = f"{origin['lat']:.6f},{origin['lon']:.6f}"
        gmode = {"walk": "walking", "car": "driving", "motorbike": "two-wheeler"}.get(mode, "driving")
        params = urllib.parse.urlencode(
            {"api": "1", "origin": orig_q, "destination": dest_q, "travelmode": gmode}
        )
        return f"https://www.google.com/maps/dir/?{params}"
    params = urllib.parse.urlencode({"api": "1", "query": dest.get("query") or dest_q})
    return f"https://www.google.com/maps/search/?{params}"


def cmd_route(args: argparse.Namespace) -> dict:
    cache_dir = Path(args.cache_dir) if args.cache_dir else default_cache_dir()
    conn = _open_db(cache_dir)
    try:
        mode = args.mode if args.mode in ("motorbike", "car", "walk") else "car"
        provider = args.provider if args.provider in ("osrm", "google") else "osrm"
        if getattr(args, "api_key_stdin", False):
            raw_stdin = sys.stdin.readline(65536).replace("\r", "").replace("\n", "").replace("\x00", "").strip()
            api_key = ""
            if raw_stdin.startswith("{"):
                try:
                    secret_doc = json.loads(raw_stdin)
                    if isinstance(secret_doc, dict):
                        raw_val = secret_doc.get("ALIS_GOOGLE_ROUTES_API_KEY")
                        if not isinstance(raw_val, str) or not raw_val.strip():
                            raw_val = secret_doc.get("googleApiKey")
                        if isinstance(raw_val, str):
                            api_key = raw_val.replace("\r", "").replace("\n", "").replace("\x00", "").strip()
                except ValueError:
                    api_key = ""
            else:
                api_key = raw_stdin
        else:
            api_key = str(args.google_api_key or os.environ.get("ALIS_GOOGLE_ROUTES_API_KEY") or "").strip()
        if provider == "google" and not api_key:
            provider = "osrm"

        dest = geocode_address(args.dest, conn)
        if not dest:
            fallback_url = "https://www.google.com/maps/search/?" + urllib.parse.urlencode(
                {"api": "1", "query": str(args.dest or "").strip()}
            )
            return {
                "ok": False,
                "error": "Could not locate destination address",
                "query": str(args.dest or "").strip(),
                "directionsUrl": fallback_url,
            }

        origin = None
        if args.origin_lat is not None and args.origin_lon is not None:
            if -90.0 <= args.origin_lat <= 90.0 and -180.0 <= args.origin_lon <= 180.0:
                origin = {
                    "lat": float(args.origin_lat),
                    "lon": float(args.origin_lon),
                    "label": str(args.origin or "Origin").strip() or "Origin",
                    "source": "coords",
                }
        elif args.origin and str(args.origin).strip():
            origin = geocode_address(args.origin, conn)

        routes: list[dict] = []
        used_provider = provider
        if origin is not None:
            route_sig = json.dumps(
                {
                    "o": [round(origin["lat"], 5), round(origin["lon"], 5)],
                    "d": [round(dest["lat"], 5), round(dest["lon"], 5)],
                    "m": mode,
                    "p": provider,
                },
                sort_keys=True,
            )
            rkey = hashlib.sha256(route_sig.encode("utf-8")).hexdigest()
            now = time.time()
            row = conn.execute(
                "SELECT payload, updated_at FROM route_cache WHERE route_key = ?", (rkey,)
            ).fetchone()
            cached_routes = None
            if row and (now - float(row[1])) < ROUTE_TTL_SEC:
                try:
                    cached_doc = json.loads(row[0])
                    if isinstance(cached_doc, dict) and isinstance(cached_doc.get("routes"), list):
                        cached_routes = cached_doc["routes"]
                        used_provider = str(cached_doc.get("provider") or provider)
                except (ValueError, TypeError):
                    cached_routes = None

            if cached_routes is not None:
                routes = cached_routes
            else:
                if provider == "google" and api_key:
                    try:
                        routes = _fetch_google_routes(origin, dest, mode, api_key)
                        used_provider = "google"
                    except Exception:
                        routes = []
                if not routes:
                    try:
                        routes = _fetch_osrm_routes(origin, dest, mode)
                        used_provider = "osrm"
                    except Exception:
                        routes = []
                if not routes:
                    # Offline straight-line estimate so map & pins still render gracefully
                    meters = _haversine_meters(origin["lat"], origin["lon"], dest["lat"], dest["lon"])
                    speed_mps = {"walk": 1.35, "motorbike": 8.2, "car": 9.5}.get(mode, 8.2)
                    routes = [
                        {
                            "id": 0,
                            "durationSec": int(round(max(60.0, meters * 1.25 / speed_mps))),
                            "distanceMeters": int(round(meters * 1.25)),
                            "summary": "Estimated",
                            "estimated": True,
                            "points": [[origin["lat"], origin["lon"]], [dest["lat"], dest["lon"]]],
                        }
                    ]
                    used_provider = "estimate"
                else:
                    conn.execute(
                        "REPLACE INTO route_cache (route_key, payload, updated_at) VALUES (?, ?, ?)",
                        (rkey, json.dumps({"provider": used_provider, "routes": routes}), now),
                    )
                    conn.commit()

        primary = routes[0] if routes else None
        leave_label, leave_iso = (
            compute_leave_by(args.event_start or "", primary["durationSec"], args.buffer_min)
            if primary
            else ("", "")
        )
        return {
            "ok": True,
            "provider": used_provider,
            "mode": mode,
            "origin": origin,
            "dest": dest,
            "routes": routes,
            "durationSec": primary["durationSec"] if primary else 0,
            "distanceMeters": primary["distanceMeters"] if primary else 0,
            "leaveBy": leave_label,
            "leaveByIso": leave_iso,
            "directionsUrl": build_directions_url(origin, dest, mode),
        }
    finally:
        conn.close()


def _prune_tile_cache(tiles_root: Path, max_bytes: int = MAX_TILE_CACHE_BYTES) -> None:
    if not tiles_root.is_dir():
        return
    entries: list[tuple[float, int, Path]] = []
    total = 0
    for p in tiles_root.rglob("*.png"):
        try:
            st = p.stat()
            if st.st_size > 0:
                entries.append((st.st_mtime, st.st_size, p))
                total += st.st_size
        except OSError:
            continue
    if total <= max_bytes:
        return
    entries.sort(key=lambda item: item[0])
    target = int(max_bytes * 0.80)
    for _, size, path in entries:
        if total <= target:
            break
        try:
            path.unlink(missing_ok=True)
            total -= size
        except OSError:
            continue


def _tile_urls(style: str, z: int, x: int, y: int) -> list[str]:
    custom = os.environ.get("ALIS_TILE_URL_TEMPLATE", "").strip()
    if custom:
        return [custom.format(style=style, z=z, x=x, y=y)]
    sub = ("a", "b", "c", "d")[(x + y) % 4]
    if style == "dark":
        return [
            f"https://{sub}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}@2x.png",
            f"https://{sub}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png",
            f"https://{sub}.basemaps.cartocdn.com/dark_nolabels/{z}/{x}/{y}.png",
        ]
    return [
        f"https://{sub}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}@2x.png",
        f"https://{sub}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}.png",
        f"https://tile.openstreetmap.org/{z}/{x}/{y}.png",
    ]


def _fetch_single_tile(tiles_root: Path, style: str, key: str) -> tuple[str, str]:
    m = _TILE_KEY_RE.fullmatch(key.strip())
    if not m:
        return key, ""
    z, x, y = int(m.group(1)), int(m.group(2)), int(m.group(3))
    if z < 0 or z > 19:
        return key, ""
    max_idx = (1 << z) - 1
    if x < 0 or x > max_idx or y < 0 or y > max_idx:
        return key, ""

    dest = tiles_root / style / str(z) / str(x) / f"{y}.png"
    now = time.time()
    try:
        if dest.is_file() and dest.stat().st_size > 64 and (now - dest.stat().st_mtime) < TILE_TTL_SEC:
            os.utime(dest, None)
            return key, "file://" + str(dest)
    except OSError:
        pass

    for url in _tile_urls(style, z, x, y):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "image/png,image/*"})
            with urllib.request.urlopen(req, timeout=8.0) as resp:
                data = resp.read(2 * 1024 * 1024)
            if len(data) < 64 or not data.startswith(b"\x89PNG"):
                continue
            dest.parent.mkdir(parents=True, exist_ok=True)
            fd, tmp = tempfile.mkstemp(prefix=".tile-", suffix=".tmp", dir=dest.parent)
            try:
                with os.fdopen(fd, "wb") as handle:
                    handle.write(data)
                os.chmod(tmp, 0o644)
                os.replace(tmp, dest)
            except BaseException:
                Path(tmp).unlink(missing_ok=True)
                raise
            return key, "file://" + str(dest)
        except Exception:
            continue
    # Serve stale cached tile if offline
    if dest.is_file() and dest.stat().st_size > 64:
        return key, "file://" + str(dest)
    return key, ""


def cmd_fetch_tiles(args: argparse.Namespace) -> dict:
    cache_dir = Path(args.cache_dir) if args.cache_dir else default_cache_dir()
    tiles_root = cache_dir / "tiles"
    style = "dark" if args.style == "dark" else "light"
    raw_keys = [k.strip() for k in str(args.tiles or "").split(",") if k.strip()]
    unique_keys = list(dict.fromkeys(raw_keys))[:48]
    tile_map: dict[str, str] = {}
    if unique_keys:
        with ThreadPoolExecutor(max_workers=4) as pool:
            futs = [pool.submit(_fetch_single_tile, tiles_root, style, k) for k in unique_keys]
            for fut in as_completed(futs):
                k, uri = fut.result()
                if uri:
                    tile_map[k] = uri
        _prune_tile_cache(tiles_root)
    return {"ok": True, "style": style, "tiles": tile_map}


def cmd_clear_cache(args: argparse.Namespace) -> dict:
    cache_dir = Path(args.cache_dir) if args.cache_dir else default_cache_dir()
    removed = 0
    if cache_dir.is_dir() and not cache_dir.is_symlink():
        for p in sorted(cache_dir.rglob("*"), reverse=True):
            try:
                if p.is_file() or p.is_symlink():
                    p.unlink(missing_ok=True)
                    removed += 1
                elif p.is_dir():
                    p.rmdir()
            except OSError:
                continue
    return {"ok": True, "removed": removed}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Alis Calendar/Planner map & route worker")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_route = sub.add_parser("route")
    p_route.add_argument("--dest", required=True)
    p_route.add_argument("--origin", default="")
    p_route.add_argument("--origin-lat", type=float, default=None)
    p_route.add_argument("--origin-lon", type=float, default=None)
    p_route.add_argument("--mode", default="car")
    p_route.add_argument("--event-start", default="")
    p_route.add_argument("--buffer-min", type=int, default=10)
    p_route.add_argument("--provider", default="osrm")
    p_route.add_argument("--google-api-key", default="")
    p_route.add_argument("--api-key-stdin", action="store_true", default=False)
    p_route.add_argument("--cache-dir", default="")

    p_tiles = sub.add_parser("fetch-tiles")
    p_tiles.add_argument("--tiles", required=True)
    p_tiles.add_argument("--style", default="dark")
    p_tiles.add_argument("--cache-dir", default="")

    p_clear = sub.add_parser("clear-cache")
    p_clear.add_argument("--cache-dir", default="")

    args = parser.parse_args(argv)
    try:
        if args.cmd == "route":
            result = cmd_route(args)
        elif args.cmd == "fetch-tiles":
            result = cmd_fetch_tiles(args)
        else:
            result = cmd_clear_cache(args)
    except Exception as exc:
        msg = re.sub(r"(?:AIza[0-9A-Za-z_-]{10,}|key=[^&\s]+)", "[redacted]", str(exc))
        result = {"ok": False, "error": msg}
    sys.stdout.write(json.dumps(result) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
