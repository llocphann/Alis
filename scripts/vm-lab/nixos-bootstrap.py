#!/usr/bin/env python3
"""Rootless QEMU NixOS base qcow2 bootstrapper.

Extracts kernel/initrd from the official nixos-minimal ISO using xorriso,
boots KVM with a direct serial console, partitions a clean sparse qcow2 disk,
installs minimal NixOS (flakes + nix-command + qemuGuest + SSH + tester user),
and powers off cleanly leaving a reusable nixos-base.qcow2.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time


def extract_iso_boot_info(iso_path: Path, work_dir: Path) -> tuple[Path, Path, str]:
    boot_dir = work_dir / "iso-boot"
    boot_dir.mkdir(parents=True, exist_ok=True)
    cfg_file = boot_dir / "isolinux.cfg"
    subprocess.run(
        ["xorriso", "-osirrox", "on", "-indev", str(iso_path), "-extract", "/isolinux/isolinux.cfg", str(cfg_file)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=True,
    )
    text = cfg_file.read_text(encoding="utf-8", errors="ignore")
    m_linux = re.search(r"^\s*LINUX\s+(\S+)", text, re.MULTILINE)
    m_initrd = re.search(r"^\s*INITRD\s+(\S+)", text, re.MULTILINE)
    m_append = re.search(r"^\s*APPEND\s+(.+)$", text, re.MULTILINE)
    if not (m_linux and m_initrd and m_append):
        raise RuntimeError(f"Could not parse LINUX/INITRD/APPEND from {cfg_file}")

    iso_kernel = re.sub(r"/+", "/", m_linux.group(1))
    iso_initrd = re.sub(r"/+", "/", m_initrd.group(1))
    base_append = m_append.group(1).strip()

    kernel = boot_dir / "bzImage"
    initrd = boot_dir / "initrd"
    for iso_rel, dst in ((iso_kernel, kernel), (iso_initrd, initrd)):
        subprocess.run(
            ["xorriso", "-osirrox", "on", "-indev", str(iso_path), "-extract", iso_rel, str(dst)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
        )

    if not kernel.is_file() or not initrd.is_file():
        raise RuntimeError(f"Failed to extract {iso_kernel} and {iso_initrd} from {iso_path}")

    append = f"{base_append} console=ttyS0,115200n8"
    return kernel, initrd, append


def read_until(proc: subprocess.Popen[bytes], patterns: list[bytes], timeout: float, log_fh) -> bytes:
    buf = bytearray()
    fd = proc.stdout.fileno()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            rem = proc.stdout.read() or b""
            if rem:
                buf.extend(rem)
                log_fh.write(rem)
                log_fh.flush()
            break
        rlist, _, _ = select.select([fd], [], [], 0.5)
        if not rlist:
            continue
        chunk = os.read(fd, 4096)
        if not chunk:
            continue
        buf.extend(chunk)
        log_fh.write(chunk)
        log_fh.flush()
        for pat in patterns:
            if pat in buf:
                return bytes(buf)
    tail = bytes(buf[-4096:]).decode("utf-8", errors="replace")
    raise TimeoutError(f"Timed out waiting for {patterns!r}; last output:\n{tail}")


def send_cmd(proc: subprocess.Popen[bytes], cmd: str, marker: str, timeout: float, log_fh) -> None:
    end_tok = f"{marker}_END"
    payload = f"{cmd}\nprintf '\\n%s=%d=%s\\n' '{marker}' $? '{end_tok}'\n".encode("utf-8")
    proc.stdin.write(payload)
    proc.stdin.flush()
    out = read_until(proc, [f"={end_tok}".encode()], timeout, log_fh)
    # Inspect the exact exit status line
    text = out.decode("utf-8", errors="replace")
    m = re.search(rf"{re.escape(marker)}=(\d+)={re.escape(end_tok)}", text)
    if not m or m.group(1) != "0":
        code = m.group(1) if m else "unknown"
        raise RuntimeError(f"Guest command failed (exit={code}): {cmd}\nTail:\n{text[-3000:]}")


def bootstrap_nixos(iso_path: Path, out_qcow2: Path, pubkey_path: Path, disk_gb: int, cpus: int, mem_mb: int, log_path: Path) -> None:
    pubkey = pubkey_path.read_text(encoding="utf-8").strip()
    if not pubkey:
        raise RuntimeError(f"Empty SSH public key: {pubkey_path}")

    out_qcow2.parent.mkdir(parents=True, exist_ok=True)
    tmp_qcow2 = out_qcow2.with_suffix(".building.qcow2")
    tmp_qcow2.unlink(missing_ok=True)

    subprocess.run(
        ["qemu-img", "create", "-f", "qcow2", str(tmp_qcow2), f"{disk_gb}G"],
        check=True,
    )

    with tempfile.TemporaryDirectory(prefix="nixos-bootstrap-", dir=str(out_qcow2.parent)) as tmp_dir_str:
        work_dir = Path(tmp_dir_str)
        kernel, initrd, append = extract_iso_boot_info(iso_path, work_dir)
        print(f"[nixos-bootstrap] Booting NixOS installer ISO with KVM ({cpus} vCPU, {mem_mb} MiB)...", flush=True)

        qemu_cmd = [
            "qemu-system-x86_64",
            "-enable-kvm",
            "-cpu", "host",
            "-smp", str(cpus),
            "-m", str(mem_mb),
            "-display", "none",
            "-nographic",
            "-serial", "stdio",
            "-monitor", "none",
            "-no-reboot",
            "-kernel", str(kernel),
            "-initrd", str(initrd),
            "-append", append,
            "-drive", f"file={tmp_qcow2},if=virtio,format=qcow2,cache=writeback",
            "-drive", f"file={iso_path},media=cdrom,readonly=on",
            "-netdev", "user,id=net0",
            "-device", "virtio-net-pci,netdev=net0",
        ]

        log_path.parent.mkdir(parents=True, exist_ok=True)
        with log_path.open("wb") as log_fh:
            proc = subprocess.Popen(
                qemu_cmd,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                bufsize=0,
            )
            try:
                # Wait for automatic root login on ttyS0
                read_until(proc, [b"root@nixos:", b"nixos@nixos:", b"# "], timeout=240, log_fh=log_fh)
                # Ensure root shell prompt and disable line wrap interference
                time.sleep(2)
                proc.stdin.write(b"\nsudo -i || true\n")
                proc.stdin.flush()
                time.sleep(1)
                send_cmd(proc, "stty -echo cols 200 || true", "__READY__", 30, log_fh)

                # Partition /dev/vda (BIOS MBR, single root ext4 partition — fast & universal)
                part_script = (
                    "( set -euxo pipefail; "
                    "parted -s /dev/vda mklabel msdos; "
                    "parted -s /dev/vda mkpart primary ext4 1MiB 100%; "
                    "parted -s /dev/vda set 1 boot on; "
                    "udevadm settle; "
                    "mkfs.ext4 -F -L nixos /dev/vda1; "
                    "udevadm settle; sleep 1; "
                    "mount /dev/vda1 /mnt; "
                    "nixos-generate-config --root /mnt )"
                )
                send_cmd(proc, part_script, "__PART__", 120, log_fh)

                # Write clean minimal configuration.nix with flakes, SSH, tester user, QEMU guest, Mesa/DRM
                nix_cfg = f"""{{ config, pkgs, lib, ... }}:
{{
  imports = [ ./hardware-configuration.nix ];

  boot.loader.grub.enable = true;
  boot.loader.grub.device = "/dev/vda";
  boot.kernelParams = [ "console=ttyS0,115200n8" "console=tty1" ];

  networking.hostName = "alis-nixos-vm";
  networking.useDHCP = lib.mkDefault true;

  services.qemuGuest.enable = true;
  services.openssh = {{
    enable = true;
    settings = {{
      PermitRootLogin = "no";
      PasswordAuthentication = false;
    }};
  }};

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  hardware.graphics.enable = true;
  security.polkit.enable = true;
  security.rtkit.enable = true;

  services.pipewire = {{
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
    wireplumber.enable = true;
  }};

  programs.niri.enable = true;

  users.users.tester = {{
    isNormalUser = true;
    extraGroups = [ "wheel" "video" "input" "audio" ];
    openssh.authorizedKeys.keys = [ "{pubkey}" ];
  }};
  security.sudo.wheelNeedsPassword = false;

  environment.systemPackages = with pkgs; [
    git rsync curl wget jq python3 bash coreutils pciutils usbutils
    mesa-demos
  ];

  system.stateVersion = "25.05";
}}
"""
                write_cfg_cmd = f"cat > /mnt/etc/nixos/configuration.nix <<'NIXEOF'\n{nix_cfg}\nNIXEOF"
                send_cmd(proc, write_cfg_cmd, "__CFG__", 30, log_fh)

                print("[nixos-bootstrap] Running nixos-install (downloading NixOS base closure)...", flush=True)
                send_cmd(proc, "nixos-install --no-root-passwd", "__INSTALL__", 1800, log_fh)

                print("[nixos-bootstrap] Powering off cleanly...", flush=True)
                proc.stdin.write(b"sync && poweroff\n")
                proc.stdin.flush()
                proc.wait(timeout=120)
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=15)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()

    os.replace(tmp_qcow2, out_qcow2)
    print(f"[nixos-bootstrap] Built clean NixOS base image: {out_qcow2}", flush=True)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--iso", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--pubkey", type=Path, required=True)
    ap.add_argument("--disk-gb", type=int, default=45)
    ap.add_argument("--cpus", type=int, default=4)
    ap.add_argument("--memory-mb", type=int, default=4096)
    ap.add_argument("--log", type=Path, required=True)
    args = ap.parse_args()
    bootstrap_nixos(args.iso, args.out, args.pubkey, args.disk_gb, args.cpus, args.memory_mb, args.log)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
