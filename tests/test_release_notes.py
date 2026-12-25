#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Unit tests for stamp_cli_version.py, gen_release_notes.py, and notify_telegram.py."""

import importlib.util
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SCRIPTS_DIR = os.path.join(REPO_ROOT, ".github", "scripts")


def load_module(name: str, filename: str):
    path = os.path.join(SCRIPTS_DIR, filename)
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def git(cwd: str, *args: str) -> str:
    env = os.environ.copy()
    env["GIT_AUTHOR_NAME"] = "Test"
    env["GIT_AUTHOR_EMAIL"] = "test@example.com"
    env["GIT_COMMITTER_NAME"] = "Test"
    env["GIT_COMMITTER_EMAIL"] = "test@example.com"
    proc = subprocess.run(
        ["git", *args],
        cwd=cwd,
        env=env,
        capture_output=True,
        text=True,
        check=True,
    )
    return proc.stdout.strip()


def commit_file(repo: str, rel_path: str, content: str, message: str) -> None:
    full = os.path.join(repo, rel_path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w", encoding="utf-8") as f:
        f.write(content)
    git(repo, "add", rel_path)
    git(repo, "commit", "-m", message)


class TestStampCliVersion(unittest.TestCase):
    def test_stamp_and_run_version(self) -> None:
        stamp_mod = load_module("stamp_cli_version", "stamp_cli_version.py")
        with tempfile.TemporaryDirectory() as tmp:
            dst = os.path.join(tmp, "splyra")
            shutil.copyfile(os.path.join(REPO_ROOT, "splyra"), dst)
            ver = stamp_mod.stamp_file(dst, "cli-v2.3.4")
            self.assertEqual(ver, "2.3.4")

            with open(dst, "r", encoding="utf-8") as f:
                text = f.read()
            self.assertIn('__version__ = "2.3.4"', text)
            self.assertIn("_VERSION_STAMPED = True", text)

            proc = subprocess.run(
                [sys.executable, dst, "--version"],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertEqual(proc.stdout.strip(), "splyra 2.3.4")

    def test_stamp_preserves_crlf_on_windows_checkout(self) -> None:
        stamp_mod = load_module("stamp_cli_version", "stamp_cli_version.py")
        with tempfile.TemporaryDirectory() as tmp:
            dst = os.path.join(tmp, "splyra")
            with open(os.path.join(REPO_ROOT, "splyra"), "rb") as src:
                raw_crlf = src.read().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
            with open(dst, "wb") as out:
                out.write(raw_crlf)

            ver = stamp_mod.stamp_file(dst, "cli-v2.3.4")
            self.assertEqual(ver, "2.3.4")

            with open(dst, "rb") as f:
                data = f.read()
            self.assertIn(b'__version__ = "2.3.4"\r\n', data)
            self.assertIn(b"_VERSION_STAMPED = True\r\n", data)

            proc = subprocess.run(
                [sys.executable, dst, "--version"],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertEqual(proc.stdout.strip(), "splyra 2.3.4")


class TestGenReleaseNotes(unittest.TestCase):
    def setUp(self) -> None:
        self.gen = load_module("gen_release_notes", "gen_release_notes.py")
        self.tg = load_module("notify_telegram", "notify_telegram.py")
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = self.tmp.name

        git(self.repo, "init")
        commit_file(self.repo, "app/a.kt", "v1\n", "feat(app): initial engine")
        git(self.repo, "tag", "v0.1.0")
        commit_file(self.repo, "splyra", "v1\n", "feat(cli): initial cli")
        git(self.repo, "tag", "cli-v1.0.0")
        commit_file(self.repo, "doc/splyra-hook/SKILL.md", "v1\n", "docs(skill): initial skill")
        git(self.repo, "tag", "skill-v1.0.0")

        # Interleaved changes across components
        commit_file(self.repo, "app/b.kt", "v2\n", "fix(ui): fix crash on resume")
        commit_file(self.repo, "splyra", "v2\n", "feat(cli): add projects list")
        commit_file(self.repo, "splyra", "v3\n", "fix(cli): stop calling monkey")
        commit_file(self.repo, "doc/splyra-hook/SKILL.md", "v2\n", "feat(skill): add L3 crash guide")
        commit_file(self.repo, "lua-stubs/Log.lua", "v1\n", "feat(stubs): add Log crash stubs")
        git(self.repo, "tag", "v0.2.0")
        git(self.repo, "tag", "-a", "cli-v1.1.0", "-m", "CLI 重点更新：不再修改自动旋转")
        git(self.repo, "tag", "skill-v1.1.0")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def _run_gen(self, *args: str) -> subprocess.CompletedProcess[str]:
        script = os.path.join(SCRIPTS_DIR, "gen_release_notes.py")
        return subprocess.run(
            [sys.executable, script, *args],
            cwd=self.repo,
            capture_output=True,
            text=True,
            check=True,
        )

    def test_cli_notes_scoped_and_annotated(self) -> None:
        tg_out = os.path.join(self.repo, "tg_cli.txt")
        proc = self._run_gen("--component", "cli", "--tag", "cli-v1.1.0", "--tg-output", tg_out)
        md = proc.stdout
        self.assertIn("### 📌 版本说明", md)
        self.assertIn("CLI 重点更新：不再修改自动旋转", md)
        self.assertIn("add projects list", md)
        self.assertIn("stop calling monkey", md)
        self.assertNotIn("fix crash on resume", md)
        self.assertNotIn("add L3 crash guide", md)
        self.assertNotIn("add Log crash stubs", md)
        self.assertIn("/compare/cli-v1.0.0...cli-v1.1.0", md)

        lines = self.tg.load_notes_lines(tg_out)
        caption = self.tg.build_caption("cli", "cli-v1.1.0", "splyra-dev/Splyra", [], notes_lines=lines)
        self.assertLessEqual(len(caption), self.tg.MAX_CAPTION_LEN)
        self.assertIn("更新内容", caption)
        self.assertIn("CLI 重点更新", caption)

    def test_skill_notes_scoped(self) -> None:
        proc = self._run_gen("--component", "skill", "--tag", "skill-v1.1.0")
        md = proc.stdout
        self.assertIn("add L3 crash guide", md)
        self.assertNotIn("add projects list", md)
        self.assertNotIn("fix crash on resume", md)
        self.assertIn("/compare/skill-v1.0.0...skill-v1.1.0", md)

    def test_engine_notes_scoped(self) -> None:
        proc = self._run_gen("--component", "engine", "--tag", "v0.2.0")
        md = proc.stdout
        self.assertIn("fix crash on resume", md)
        self.assertNotIn("add projects list", md)
        self.assertNotIn("add L3 crash guide", md)
        self.assertIn("/compare/v0.1.0...v0.2.0", md)

    def test_telegram_truncates_long_notes(self) -> None:
        long_lines = [f"item {i}: " + ("x" * 120) for i in range(20)]
        caption = self.tg.build_caption("engine", "v0.9.0", "splyra-dev/Splyra", [], notes_lines=long_lines)
        self.assertLessEqual(len(caption), self.tg.MAX_CAPTION_LEN)
        self.assertIn("详见 GitHub Release", caption)


if __name__ == "__main__":
    unittest.main()
