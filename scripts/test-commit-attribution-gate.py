#!/usr/bin/env python3
"""Hermetic tests for human-only Git attribution verifier, .githooks, and payload exclusions."""
from __future__ import annotations

import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
VERIFIER = ROOT / "scripts/verify-commit-attribution.py"


def _run_git(cwd: Path, *args: str, env_extra: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    for key in ("GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL"):
        env.pop(key, None)
    if env_extra:
        env.update(env_extra)
    return subprocess.run(["git", "-C", str(cwd), *args], text=True, capture_output=True, env=env)


def _init_repo_with_hooks(base: Path) -> tuple[Path, Path]:
    remote = base / "remote.git"
    subprocess.run(["git", "init", "--bare", str(remote)], check=True, capture_output=True)
    work = base / "work"
    work.mkdir()
    subprocess.run(["git", "init", "-b", "main", str(work)], check=True, capture_output=True)
    _run_git(work, "config", "user.name", "Maintainer")
    _run_git(work, "config", "user.email", "maintainer@example.com")
    _run_git(work, "remote", "add", "origin", str(remote))

    (work / "scripts").mkdir()
    shutil.copy2(VERIFIER, work / "scripts/verify-commit-attribution.py")
    (work / "scripts/verify-commit-attribution.py").chmod(0o755)
    hooks = work / ".githooks"
    hooks.mkdir()
    for hook_name in ("pre-commit", "commit-msg", "pre-push"):
        src = ROOT / ".githooks" / hook_name
        dst = hooks / hook_name
        shutil.copy2(src, dst)
        dst.chmod(0o755)
    _run_git(work, "config", "core.hooksPath", ".githooks")
    return work, remote


class CommitAttributionGateTest(unittest.TestCase):
    def test_human_commit_and_push_succeed_with_hooks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            work, _remote = _init_repo_with_hooks(Path(tmp))
            (work / "note.txt").write_text("clean\n", encoding="utf-8")
            self.assertEqual(_run_git(work, "add", ".").returncode, 0)
            res = _run_git(work, "commit", "-m", "feat(test): human attribution pass")
            self.assertEqual(res.returncode, 0, res.stderr)
            push_res = _run_git(work, "push", "-u", "origin", "main")
            self.assertEqual(push_res.returncode, 0, push_res.stderr)

    def test_bot_authors_rejected_by_pre_commit_and_range_check(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            work, _remote = _init_repo_with_hooks(Path(tmp))
            (work / "init.txt").write_text("base\n", encoding="utf-8")
            _run_git(work, "add", ".")
            self.assertEqual(_run_git(work, "commit", "-m", "chore: base").returncode, 0)

            (work / "bot.txt").write_text("bot\n", encoding="utf-8")
            _run_git(work, "add", "bot.txt")
            bot_identities = (
                ("Codex", "codex@openai.com"),
                ("dependabot[bot]", "49699333+dependabot[bot]@users.noreply.github.com"),
                ("github-actions[bot]", "41898282+github-actions[bot]@users.noreply.github.com"),
            )
            for name, email in bot_identities:
                res = _run_git(
                    work,
                    "commit",
                    "-m",
                    "fix: bot attempt",
                    env_extra={"GIT_AUTHOR_NAME": name, "GIT_AUTHOR_EMAIL": email},
                )
                self.assertNotEqual(res.returncode, 0, f"pre-commit unexpectedly allowed {name}")

            # Bypass hooks once to verify --check-range catches historical bot commits.
            bypass = _run_git(
                work,
                "commit",
                "--no-verify",
                "-m",
                "fix: bypassed bot commit",
                env_extra={"GIT_AUTHOR_NAME": "Codex", "GIT_AUTHOR_EMAIL": "codex@openai.com"},
            )
            self.assertEqual(bypass.returncode, 0, bypass.stderr)
            check = subprocess.run(
                ["python3", str(work / "scripts/verify-commit-attribution.py"), "--check-range", "HEAD~1..HEAD"],
                cwd=work,
                text=True,
                capture_output=True,
            )
            self.assertNotEqual(check.returncode, 0)
            self.assertIn("Codex", check.stderr)

    def test_ai_coauthored_by_trailer_rejected_by_commit_msg_and_range(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            work, _remote = _init_repo_with_hooks(Path(tmp))
            (work / "init.txt").write_text("base\n", encoding="utf-8")
            _run_git(work, "add", ".")
            self.assertEqual(_run_git(work, "commit", "-m", "chore: base").returncode, 0)

            (work / "trailer.txt").write_text("data\n", encoding="utf-8")
            _run_git(work, "add", "trailer.txt")
            msg = "feat: add change\n\nCo-Authored-By: Claude Opus 4.6 <noreply@anthropic.com>\n"
            res = _run_git(work, "commit", "-m", msg)
            self.assertNotEqual(res.returncode, 0, "commit-msg unexpectedly allowed AI trailer")

            bypass = _run_git(work, "commit", "--no-verify", "-m", msg)
            self.assertEqual(bypass.returncode, 0, bypass.stderr)
            check = subprocess.run(
                ["python3", str(work / "scripts/verify-commit-attribution.py"), "--check-range", "HEAD~1..HEAD"],
                cwd=work,
                text=True,
                capture_output=True,
            )
            self.assertNotEqual(check.returncode, 0)
            self.assertIn("Co-Authored-By", check.stderr)

    def test_runtime_payload_excludes_hooks_and_verifier(self) -> None:
        spec = importlib.util.spec_from_file_location("runtime_payload", ROOT / "sdata/lib/runtime-payload.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        paths = set(module.Payload(ROOT).paths())
        self.assertNotIn("scripts/verify-commit-attribution.py", paths)
        self.assertNotIn("scripts/test-commit-attribution-gate.py", paths)
        self.assertFalse(any(p.startswith(".githooks") for p in paths), "runtime payload leaked .githooks")


if __name__ == "__main__":
    unittest.main(verbosity=2)
