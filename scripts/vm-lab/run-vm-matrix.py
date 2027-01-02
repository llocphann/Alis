#!/usr/bin/env python3
"""Rootless KVM/QEMU Multi-Distro & Multi-Hardware VM Test Matrix Runner for Alis.

Stores all disk images, overlays, cloud-init ISOs, SSH keys, and run logs strictly
under ~/.local/share/alis-vm-lab/ (on /home, never / or inside Git repositories).
Runs entirely unprivileged using qemu-system-x86_64 -enable-kvm and user-mode
loopback SSH forwarding (-netdev user,hostfwd=tcp:127.0.0.1:<port>-:22).
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
PROFILES_PATH = SCRIPT_DIR / "profiles.json"
GUEST_VERIFY_SCRIPT = SCRIPT_DIR / "guest-verify.sh"
NIXOS_BOOTSTRAP_SCRIPT = SCRIPT_DIR / "nixos-bootstrap.py"

ACTIVE_PROCS_LOCK = threading.Lock()
ACTIVE_PROCS: set[subprocess.Popen[bytes]] = set()


def _cleanup_active_procs(*_args) -> None:
    with ACTIVE_PROCS_LOCK:
        procs = list(ACTIVE_PROCS)
    for proc in procs:
        if proc.poll() is None:
            try:
                proc.terminate()
            except OSError:
                pass
    deadline = time.monotonic() + 5
    for proc in procs:
        if proc.poll() is None:
            rem = max(0.1, deadline - time.monotonic())
            try:
                proc.wait(timeout=rem)
            except subprocess.TimeoutExpired:
                try:
                    proc.kill()
                except OSError:
                    pass


def pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def load_config() -> dict:
    return json.loads(PROFILES_PATH.read_text(encoding="utf-8"))


def ensure_lab_dirs(lab_root: Path) -> dict[str, Path]:
    dirs = {
        "root": lab_root,
        "images": lab_root / "images",
        "warm": lab_root / "warm",
        "runs": lab_root / "runs",
        "keys": lab_root / "keys",
    }
    for p in dirs.values():
        p.mkdir(parents=True, exist_ok=True)
    return dirs


def ensure_ssh_key(keys_dir: Path) -> tuple[Path, Path]:
    priv = keys_dir / "alis_vm_ed25519"
    pub = keys_dir / "alis_vm_ed25519.pub"
    if not priv.is_file() or not pub.is_file():
        priv.unlink(missing_ok=True)
        pub.unlink(missing_ok=True)
        subprocess.run(
            ["ssh-keygen", "-t", "ed25519", "-N", "", "-C", "alis-vm-lab", "-f", str(priv)],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        os.chmod(priv, 0o600)
    return priv, pub


def file_digest(path: Path, algo: str) -> str:
    h = hashlib.new(algo)
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def fetch_expected_checksum(url: str, match_name: str, algo: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "alis-vm-lab/1"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        text = resp.read().decode("utf-8", errors="replace")
    expected_len = 64 if algo == "sha256" else 128
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) == 1 and len(parts[0]) == expected_len:
            return parts[0].lower()
        if len(parts) >= 2:
            digest = parts[0].lower()
            fname = parts[-1].lstrip("*")
            if len(digest) == expected_len and (not match_name or match_name in fname):
                return digest
    raise RuntimeError(f"Could not parse {algo} checksum for {match_name!r} from {url}")


def download_verified(url: str, dst: Path, expected_digest: str | None, algo: str = "sha256") -> None:
    if dst.is_file():
        if not expected_digest:
            print(f"[images] Using cached {dst.name}", flush=True)
            return
        actual = file_digest(dst, algo)
        if actual == expected_digest:
            print(f"[images] Verified cached {dst.name} ({algo}:{actual[:12]}...)", flush=True)
            return
        print(f"[images] Checksum mismatch on cached {dst.name}; re-downloading...", flush=True)
        dst.unlink()

    part = dst.with_suffix(dst.suffix + ".part")
    print(f"[images] Downloading {dst.name} from {url} ...", flush=True)
    subprocess.run(
        ["curl", "-fSL", "--retry", "4", "--retry-delay", "3", "-C", "-", "-o", str(part), url],
        check=True,
    )
    if expected_digest:
        actual = file_digest(part, algo)
        if actual != expected_digest:
            part.unlink(missing_ok=True)
            raise RuntimeError(
                f"Checksum verification FAILED for {dst.name}: expected {expected_digest}, got {actual}"
            )
        print(f"[images] Verified {dst.name} ({algo}:{actual[:12]}...)", flush=True)
    os.replace(part, dst)


def prepare_images(cfg: dict, dirs: dict[str, Path], distros: list[str], pubkey: Path) -> None:
    for dname in distros:
        dcfg = cfg["distros"][dname]
        base_img = dirs["images"] / dcfg["image_filename"]
        if dname == "nixos":
            if base_img.is_file():
                print(f"[images] Using cached NixOS base image {base_img.name}", flush=True)
                continue
            iso_path = dirs["images"] / dcfg["iso_filename"]
            expected = fetch_expected_checksum(dcfg["iso_checksum_url"], "", "sha256")
            download_verified(dcfg["iso_url"], iso_path, expected, "sha256")
            bootstrap_log = dirs["runs"] / "nixos-bootstrap.log"
            subprocess.run(
                [
                    sys.executable,
                    str(NIXOS_BOOTSTRAP_SCRIPT),
                    "--iso", str(iso_path),
                    "--out", str(base_img),
                    "--pubkey", str(pubkey),
                    "--disk-gb", str(dcfg.get("disk_gb", 45)),
                    "--cpus", "4",
                    "--memory-mb", "4096",
                    "--log", str(bootstrap_log),
                ],
                check=True,
            )
            continue

        algo = dcfg.get("checksum_algo", "sha256")
        expected = dcfg.get("sha256")
        if not expected and dcfg.get("checksum_url"):
            expected = fetch_expected_checksum(dcfg["checksum_url"], dcfg.get("checksum_match", ""), algo)
        download_verified(dcfg["url"], base_img, expected, algo)


def build_cidata_iso(seed_iso: Path, pubkey_text: str, hostname: str, distro: str) -> None:
    with tempfile.TemporaryDirectory(prefix="cidata-") as td:
        tdir = Path(td)
        meta_data = f"instance-id: {hostname}-{int(time.time())}\nlocal-hostname: {hostname}\n"
        runcmd = [
            "systemctl enable --now sshd || systemctl enable --now ssh || true",
            "mkdir -p /home/tester/.ssh /home/tester/src",
            "chown -R tester:tester /home/tester",
        ]
        if distro == "arch":
            runcmd.insert(0, "pacman-key --init && pacman-key --populate archlinux || true")
        user_data = f"""#cloud-config
hostname: {hostname}
manage_etc_hosts: true
growpart:
  mode: auto
  devices: ['/']
  ignore_growroot_disabled: false
resize_rootfs: true
ssh_pwauth: false
users:
  - default
  - name: tester
    gecos: Alis VM Tester
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    lock_passwd: true
    groups: [wheel, sudo, video, input, audio]
    ssh_authorized_keys:
      - {pubkey_text}
runcmd:
""" + "".join(f"  - {json.dumps(cmd)}\n" for cmd in runcmd)

        (tdir / "meta-data").write_text(meta_data, encoding="utf-8")
        (tdir / "user-data").write_text(user_data, encoding="utf-8")

        subprocess.run(
            [
                "xorriso", "-as", "genisoimage",
                "-output", str(seed_iso),
                "-volid", "cidata",
                "-joliet", "-rock",
                str(tdir / "user-data"),
                str(tdir / "meta-data"),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )


def find_ovmf() -> tuple[Path, Path]:
    candidates = [
        (Path("/usr/share/edk2/x64/OVMF_CODE.4m.fd"), Path("/usr/share/edk2/x64/OVMF_VARS.4m.fd")),
        (Path("/usr/share/OVMF/x64/OVMF_CODE.4m.fd"), Path("/usr/share/OVMF/x64/OVMF_VARS.4m.fd")),
        (Path("/usr/share/OVMF/OVMF_CODE.fd"), Path("/usr/share/OVMF/OVMF_VARS.fd")),
    ]
    for code, vars_src in candidates:
        if code.is_file() and vars_src.is_file():
            return code, vars_src
    raise RuntimeError("Could not find OVMF_CODE / OVMF_VARS firmware files on host")


def ssh_base_args(privkey: Path, port: int) -> list[str]:
    return [
        "ssh",
        "-i", str(privkey),
        "-p", str(port),
        "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "LogLevel=ERROR",
        "-o", "ConnectTimeout=5",
        "-o", "BatchMode=yes",
        "-o", "ServerAliveInterval=15",
        "-o", "ServerAliveCountMax=6",
        "tester@127.0.0.1",
    ]


def wait_for_ssh(
    privkey: Path,
    port: int,
    proc: subprocess.Popen[bytes],
    timeout: float = 240.0,
    stderr_log: Path | None = None,
) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            extra = ""
            if stderr_log and stderr_log.is_file():
                extra = f"; qemu stderr: {stderr_log.read_text(encoding='utf-8', errors='replace')[-500:]}"
            raise RuntimeError(f"QEMU exited early (rc={proc.returncode}) before SSH became ready{extra}")
        res = subprocess.run(
            ssh_base_args(privkey, port) + ["echo SSH_READY"],
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )
        if res.returncode == 0 and "SSH_READY" in res.stdout:
            return
        time.sleep(2)
    raise TimeoutError(f"Timed out waiting for SSH on 127.0.0.1:{port}")


def rsync_workspace_to_vm(privkey: Path, port: int) -> None:
    ssh_cmd = " ".join(shlex.quote(a) for a in ssh_base_args(privkey, port)[:-1])
    subprocess.run(
        ssh_base_args(privkey, port) + ["mkdir -p ~/src/Alis ~/src/Alis-Companion ~/src/Alis-Intergration"],
        check=True,
        timeout=30,
    )
    siblings = [
        (REPO_ROOT, "~/src/Alis/"),
        (REPO_ROOT.parent / "Alis-Companion", "~/src/Alis-Companion/"),
        (REPO_ROOT.parent / "Alis-Intergration", "~/src/Alis-Intergration/"),
    ]
    for src, dst in siblings:
        if not src.is_dir():
            continue
        subprocess.run(
            [
                "rsync", "-az", "--delete",
                "--exclude=target",
                "--exclude=native/target",
                "--exclude=native/bin",
                "--exclude=node_modules",
                "--exclude=__pycache__",
                "--exclude=*.qcow2",
                "--exclude=*.iso",
                "-e", ssh_cmd,
                f"{src}/",
                f"tester@127.0.0.1:{dst}",
            ],
            check=True,
            timeout=300,
        )


def pull_logs_from_vm(privkey: Path, port: int, local_run_dir: Path) -> None:
    ssh_cmd = " ".join(shlex.quote(a) for a in ssh_base_args(privkey, port)[:-1])
    local_logs = local_run_dir / "guest-logs"
    local_logs.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["rsync", "-az", "-e", ssh_cmd, "tester@127.0.0.1:/tmp/alis-vm-logs/", f"{local_logs}/"],
        check=False,
        timeout=60,
    )
    subprocess.run(
        ["rsync", "-az", "-e", ssh_cmd, "tester@127.0.0.1:/tmp/alis-vm-report.json", str(local_run_dir / "report.json")],
        check=False,
        timeout=30,
    )


def run_cell(
    cfg: dict,
    dirs: dict[str, Path],
    privkey: Path,
    pubkey: Path,
    distro: str,
    profile_name: str,
    run_id: str,
    *,
    use_warm: bool,
    save_warm: bool,
    keep_overlay_on_fail: bool,
) -> dict:
    dcfg = cfg["distros"][distro]
    pcfg = cfg["hardware_profiles"][profile_name]
    cell_dir = dirs["runs"] / run_id / f"{distro}__{profile_name}"
    cell_dir.mkdir(parents=True, exist_ok=True)

    backing = dirs["images"] / dcfg["image_filename"]
    warm_img = dirs["warm"] / f"{distro}-warm.qcow2"
    if use_warm and warm_img.is_file():
        backing = warm_img

    if not backing.is_file():
        raise RuntimeError(f"Missing backing image {backing}; run --prepare-images first")

    overlay = cell_dir / "overlay.qcow2"
    subprocess.run(
        ["qemu-img", "create", "-f", "qcow2", "-b", str(backing), "-F", "qcow2", str(overlay)],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    disk_gb = int(dcfg.get("disk_gb", 35))
    subprocess.run(
        ["qemu-img", "resize", str(overlay), f"{disk_gb}G"],
        check=True,
        stdout=subprocess.DEVNULL,
    )

    port = pick_free_port()
    console_log = cell_dir / "console.log"
    pubkey_text = pubkey.read_text(encoding="utf-8").strip()

    qemu_cmd = [
        "qemu-system-x86_64",
        "-enable-kvm",
        "-cpu", "host",
        "-smp", str(pcfg["cpus"]),
        "-m", str(pcfg["memory_mb"]),
        "-display", "egl-headless",
        "-monitor", "none",
        "-serial", f"file:{console_log}",
        "-drive", f"file={overlay},if=virtio,format=qcow2,cache=writeback",
        "-netdev", f"user,id=net0,hostfwd=tcp:127.0.0.1:{port}-:22",
        "-device", "virtio-net-pci,netdev=net0",
    ]

    # Display hardware: virtio-vga-gl with egl-headless gives real virgl OpenGL
    # inside the guest (/dev/dri/card0 + renderD128) with zero host GUI windows.
    max_outputs = int(pcfg.get("max_outputs", 1))
    first_out = pcfg["outputs"][0]
    qemu_cmd += [
        "-device",
        f"virtio-vga-gl,max_outputs={max_outputs},xres={first_out['width']},yres={first_out['height']}",
    ]

    # Audio hardware: attached only when profile enables audio
    if pcfg.get("audio", True):
        qemu_cmd += [
            "-audiodev", "none,id=snd0",
            "-device", "ich9-intel-hda",
            "-device", "hda-duplex,audiodev=snd0",
        ]

    # Firmware: UEFI OVMF or BIOS
    if dcfg.get("firmware", "bios") == "uefi":
        ovmf_code, ovmf_vars_src = find_ovmf()
        ovmf_vars = cell_dir / "OVMF_VARS.fd"
        shutil.copy2(ovmf_vars_src, ovmf_vars)
        qemu_cmd += [
            "-drive", f"if=pflash,format=raw,readonly=on,file={ovmf_code}",
            "-drive", f"if=pflash,format=raw,file={ovmf_vars}",
        ]

    # Cloud-init seed ISO
    if dcfg.get("cloud_init", True):
        seed_iso = cell_dir / "seed.iso"
        build_cidata_iso(seed_iso, pubkey_text, f"alis-{distro}", distro)
        qemu_cmd += ["-drive", f"file={seed_iso},media=cdrom,readonly=on"]

    t0 = time.monotonic()
    qemu_stderr_log = cell_dir / "qemu.stderr.log"
    print(f"[{distro}/{profile_name}] Booting VM on SSH port {port} (backing={backing.name})...", flush=True)
    stderr_fh = qemu_stderr_log.open("wb")
    proc = subprocess.Popen(qemu_cmd, stdout=subprocess.DEVNULL, stderr=stderr_fh)
    with ACTIVE_PROCS_LOCK:
        ACTIVE_PROCS.add(proc)

    result = {
        "distro": distro,
        "profile": profile_name,
        "backing": backing.name,
        "ok": False,
        "elapsed_s": 0.0,
        "run_dir": str(cell_dir),
        "error": "",
        "report": None,
    }

    try:
        wait_for_ssh(privkey, port, proc, timeout=240.0, stderr_log=qemu_stderr_log)
        # Wait for cloud-init completion if present
        if dcfg.get("cloud_init", True):
            subprocess.run(
                ssh_base_args(privkey, port) + ["command -v cloud-init >/dev/null && cloud-init status --wait || true"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=180,
                check=False,
            )
            # Ensure rsync exists inside minimal cloud images before pushing workspace
            bootstrap_rsync = (
                "command -v rsync >/dev/null 2>&1 || ("
                "  (command -v pacman >/dev/null && sudo pacman -Sy --noconfirm --needed rsync) || "
                "  (command -v dnf >/dev/null && sudo dnf install -y rsync) || "
                "  (command -v apt-get >/dev/null && sudo apt-get update -qq && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y rsync) || "
                "  (command -v zypper >/dev/null && sudo zypper --non-interactive refresh && sudo zypper --non-interactive install --no-recommends rsync)"
                ")"
            )
            subprocess.run(
                ssh_base_args(privkey, port) + [bootstrap_rsync],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=240,
                check=False,
            )

        print(f"[{distro}/{profile_name}] Syncing local Alis + Companion + Intergration snapshots...", flush=True)
        rsync_workspace_to_vm(privkey, port)

        print(f"[{distro}/{profile_name}] Running 4-phase guest verification...", flush=True)
        verify_env = (
            f"ALIS_VM_DISTRO={shlex.quote(distro)} "
            f"ALIS_VM_PROFILE={shlex.quote(profile_name)} "
            f"ALIS_VM_PROFILE_JSON={shlex.quote(json.dumps(pcfg))} "
            f"bash ~/src/Alis/scripts/vm-lab/guest-verify.sh"
        )
        guest_out = cell_dir / "guest-verify.stdout.log"
        with guest_out.open("w", encoding="utf-8") as fh:
            run_proc = subprocess.run(
                ssh_base_args(privkey, port) + [verify_env],
                stdout=fh,
                stderr=subprocess.STDOUT,
                timeout=5400,
                check=False,
            )

        pull_logs_from_vm(privkey, port, cell_dir)
        report_file = cell_dir / "report.json"
        if report_file.is_file():
            result["report"] = json.loads(report_file.read_text(encoding="utf-8"))
            result["ok"] = bool(result["report"].get("ok")) and run_proc.returncode == 0
        else:
            result["error"] = f"No report.json produced (guest exit={run_proc.returncode})"

        # Clean poweroff
        subprocess.run(
            ssh_base_args(privkey, port) + ["sudo poweroff || true"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=15,
            check=False,
        )
        try:
            proc.wait(timeout=30)
        except subprocess.TimeoutExpired:
            proc.terminate()
            proc.wait(timeout=15)
    except Exception as exc:
        result["error"] = str(exc)
        try:
            pull_logs_from_vm(privkey, port, cell_dir)
        except Exception:
            pass
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        with ACTIVE_PROCS_LOCK:
            ACTIVE_PROCS.discard(proc)
        try:
            stderr_fh.close()
        except Exception:
            pass
        result["elapsed_s"] = round(time.monotonic() - t0, 1)
        if save_warm and result["ok"] and profile_name == "hw-desktop-clean-1080p" and not use_warm and overlay.is_file():
            tmp_warm = warm_img.with_suffix(".qcow2.tmp")
            subprocess.run(
                ["qemu-img", "convert", "-O", "qcow2", str(overlay), str(tmp_warm)],
                check=False,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if tmp_warm.is_file():
                os.replace(tmp_warm, warm_img)
        # Reclaim overlay disk unless debugging failure
        if result["ok"] or not keep_overlay_on_fail:
            overlay.unlink(missing_ok=True)
            (cell_dir / "seed.iso").unlink(missing_ok=True)
            (cell_dir / "OVMF_VARS.fd").unlink(missing_ok=True)

    status_tag = "PASS" if result["ok"] else "FAIL"
    print(f"[{distro}/{profile_name}] {status_tag} in {result['elapsed_s']}s (logs: {cell_dir})", flush=True)
    return result


def main() -> int:
    signal.signal(signal.SIGINT, lambda *a: (_cleanup_active_procs(), sys.exit(130)))
    signal.signal(signal.SIGTERM, lambda *a: (_cleanup_active_procs(), sys.exit(143)))

    cfg = load_config()
    all_distros = list(cfg["distros"].keys())
    all_profiles = list(cfg["hardware_profiles"].keys())

    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--lab-root", type=Path, default=Path(os.path.expanduser(cfg["lab_root_default"])))
    ap.add_argument("--prepare-images", action="store_true", help="Download and SHA-verify base images (and bootstrap NixOS)")
    ap.add_argument("--prepare-only", action="store_true", help="Exit after --prepare-images without running matrix cells")
    ap.add_argument("--distro", default="all", help=f"Comma-separated distros or 'all' ({','.join(all_distros)})")
    ap.add_argument("--profiles", default="all", help=f"Comma-separated profiles or 'all' ({','.join(all_profiles)})")
    ap.add_argument("--use-warm", action="store_true", help="Use warm-toolchain overlays if available")
    ap.add_argument("--save-warm", action="store_true", help="Save successful hw-desktop-clean-1080p overlay as warm backing snapshot before deleting")
    ap.add_argument("--strict-cold-final", action="store_true", help="Force untouched cold base images with zero warm cache")
    ap.add_argument("--jobs", type=int, default=2, help="Max concurrent VMs (default: 2)")
    ap.add_argument("--keep-overlay-on-fail", action="store_true", help="Keep overlay.qcow2 on failure for inspection")
    args = ap.parse_args()

    distros = all_distros if args.distro == "all" else [d.strip() for d in args.distro.split(",") if d.strip()]
    profiles = all_profiles if args.profiles == "all" else [p.strip() for p in args.profiles.split(",") if p.strip()]
    for d in distros:
        if d not in cfg["distros"]:
            raise SystemExit(f"Unknown distro: {d}. Choices: {', '.join(all_distros)}")
    for p in profiles:
        if p not in cfg["hardware_profiles"]:
            raise SystemExit(f"Unknown profile: {p}. Choices: {', '.join(all_profiles)}")

    dirs = ensure_lab_dirs(args.lab_root)
    privkey, pubkey = ensure_ssh_key(dirs["keys"])

    if args.prepare_images:
        prepare_images(cfg, dirs, distros, pubkey)
        if args.prepare_only or ("--profiles" not in sys.argv and not args.strict_cold_final):
            print("[images] Requested base images prepared.", flush=True)
            return 0

    run_id = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    use_warm = args.use_warm and not args.strict_cold_final
    cells = [(d, p) for d in distros for p in profiles]

    print(f"=== Alis VM Matrix Run {run_id}: {len(cells)} cells (jobs={args.jobs}, cold={not use_warm}) ===", flush=True)
    results: list[dict] = []
    with ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        futs = {
            pool.submit(
                run_cell,
                cfg,
                dirs,
                privkey,
                pubkey,
                d,
                p,
                run_id,
                use_warm=use_warm,
                save_warm=args.save_warm,
                keep_overlay_on_fail=args.keep_overlay_on_fail,
            ): (d, p)
            for d, p in cells
        }
        for fut in as_completed(futs):
            results.append(fut.result())

    # Sort deterministically by distro order then profile order
    results.sort(key=lambda r: (all_distros.index(r["distro"]), all_profiles.index(r["profile"])))
    summary_path = dirs["runs"] / run_id / "summary.json"
    summary_path.parent.mkdir(parents=True, exist_ok=True)
    summary = {
        "run_id": run_id,
        "strict_cold": not use_warm,
        "total": len(results),
        "passed": sum(1 for r in results if r["ok"]),
        "failed": sum(1 for r in results if not r["ok"]),
        "results": results,
    }
    summary_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")

    print("\n=== Matrix Summary ===", flush=True)
    for r in results:
        tag = "PASS" if r["ok"] else "FAIL"
        failed_steps = ""
        if r.get("report"):
            bad = [s["step"] for s in r["report"].get("steps", []) if not s["ok"]]
            if bad:
                failed_steps = f" failed_steps={','.join(bad)}"
        elif r.get("error"):
            failed_steps = f" error={r['error'][:120]}"
        print(f"  {tag:4s}  {r['distro']:10s}  {r['profile']:26s}  {r['elapsed_s']:6.1f}s{failed_steps}", flush=True)
    print(f"Summary saved: {summary_path}", flush=True)

    return 0 if summary["failed"] == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
