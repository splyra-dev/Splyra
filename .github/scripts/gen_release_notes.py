#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate component-scoped GitHub Release notes and Telegram changelog snippets.

In the Splyra monorepo, release tags share one repository with multiple prefixes
(v[0-9]*, cli-v*, skill-v*, stubs-v*). This script finds the previous tag of the
SAME prefix and filters commits strictly by component pathspecs, avoiding noisy
cross-component or duplicate changelog entries.
"""

import argparse
import os
import re
import subprocess
import sys

COMPONENTS = {
    "engine": {
        "title": "Splyra 核心引擎 & Stub",
        "tag_glob": "v[0-9]*",
        "paths": [
            "app/",
            "stub/",
            "build.gradle.kts",
            "settings.gradle.kts",
            "gradle/",
            "gradle.properties",
        ],
    },
    "cli": {
        "title": "Splyra CLI",
        "tag_glob": "cli-v*",
        "paths": [
            "splyra",
            "splyra.bat",
            "tests/test_splyra_cli.py",
        ],
    },
    "skill": {
        "title": "Splyra AI Skill",
        "tag_glob": "skill-v*",
        "paths": [
            "doc/splyra-hook/",
            "doc/api.md",
        ],
    },
    "stubs": {
        "title": "Splyra LuaLS Stubs",
        "tag_glob": "stubs-v*",
        "paths": [
            "lua-stubs/",
        ],
    },
}

CONV_RE = re.compile(
    r"^(feat|fix|perf|refactor|docs|test|build|ci|chore|style)(?:\(([^)]+)\))?(!)?:\s*(.+)$",
    re.IGNORECASE,
)
NOISE_RE = re.compile(
    r"^(?:chore|release)(?:\([^)]+\))?:\s*(?:bump|release)\b",
    re.IGNORECASE,
)

CATEGORY_ORDER = [
    ("feat", "### ✨ 新功能"),
    ("fix", "### 🐛 问题修复"),
    ("perf", "### ⚡ 性能与优化"),
    ("other", "### 🔧 其他变更"),
]


def run_git(args: list[str], cwd: str | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args],
        cwd=cwd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=False,
    )


def ref_exists(ref: str, cwd: str | None = None) -> bool:
    return run_git(["rev-parse", "--verify", "--quiet", ref], cwd=cwd).returncode == 0


def find_prev_tag(tag: str, ref: str, tag_glob: str, cwd: str | None = None) -> str | None:
    proc = run_git(
        ["tag", "--merged", ref, "--list", tag_glob, "--sort=-v:refname"],
        cwd=cwd,
    )
    if proc.returncode != 0:
        return None
    for line in proc.stdout.splitlines():
        candidate = line.strip()
        if candidate and candidate != tag:
            return candidate
    return None


def read_annotated_tag_body(tag: str, cwd: str | None = None) -> str:
    type_proc = run_git(["cat-file", "-t", f"refs/tags/{tag}"], cwd=cwd)
    if type_proc.returncode != 0 or type_proc.stdout.strip() != "tag":
        return ""
    body_proc = run_git(
        ["for-each-ref", "--format=%(contents)", f"refs/tags/{tag}"],
        cwd=cwd,
    )
    if body_proc.returncode != 0:
        return ""
    body = body_proc.stdout.strip()
    if not body or body == tag:
        return ""
    return body


def collect_commits(
    prev_tag: str | None,
    ref: str,
    paths: list[str],
    cwd: str | None = None,
) -> list[tuple[str, str]]:
    rev_range = f"{prev_tag}..{ref}" if prev_tag else ref
    cmd = ["log", rev_range, "--no-merges", "--pretty=format:%H%x1f%h%x1f%s"]
    if paths:
        cmd.extend(["--", *paths])
    proc = run_git(cmd, cwd=cwd)
    if proc.returncode != 0:
        return []

    raw_commits: list[tuple[str, str]] = []
    seen_subjects: set[str] = set()
    for line in proc.stdout.splitlines():
        if not line.strip():
            continue
        parts = line.split("\x1f", 2)
        if len(parts) != 3:
            continue
        short_hash, subject = parts[1].strip(), parts[2].strip()
        if not subject:
            continue
        norm = re.sub(r"\s+", " ", subject).lower()
        if norm in seen_subjects:
            continue
        seen_subjects.add(norm)
        raw_commits.append((short_hash, subject))

    non_noise = [c for c in raw_commits if not NOISE_RE.match(c[1])]
    return non_noise if non_noise else raw_commits


def categorize_commits(
    commits: list[tuple[str, str]],
) -> tuple[dict[str, list[str]], list[str]]:
    buckets: dict[str, list[str]] = {key: [] for key, _ in CATEGORY_ORDER}
    plain_by_cat: dict[str, list[str]] = {key: [] for key, _ in CATEGORY_ORDER}

    for short_hash, subject in commits:
        m = CONV_RE.match(subject)
        if m:
            ctype = m.group(1).lower()
            scope = (m.group(2) or "").strip()
            breaking = bool(m.group(3))
            desc = m.group(4).strip()
            if ctype == "feat":
                bucket = "feat"
            elif ctype == "fix":
                bucket = "fix"
            elif ctype in ("perf", "refactor"):
                bucket = "perf"
            else:
                bucket = "other"

            prefix = "[BREAKING] " if breaking else ""
            if scope:
                md_line = f"- {prefix}**{scope}**: {desc} (`{short_hash}`)"
                tg_line = f"{prefix}[{scope}] {desc}"
            else:
                md_line = f"- {prefix}{desc} (`{short_hash}`)"
                tg_line = f"{prefix}{desc}"
        else:
            bucket = "other"
            md_line = f"- {subject} (`{short_hash}`)"
            tg_line = subject

        buckets[bucket].append(md_line)
        plain_by_cat[bucket].append(tg_line)

    ordered_plain: list[str] = []
    for key, _ in CATEGORY_ORDER:
        ordered_plain.extend(plain_by_cat[key])
    return buckets, ordered_plain


def truncate_text(text: str, max_len: int = 100) -> str:
    text = re.sub(r"\s+", " ", text).strip()
    if len(text) <= max_len:
        return text
    return text[: max_len - 1].rstrip() + "…"


def build_notes(
    component: str,
    tag: str,
    prev_tag: str | None,
    repo: str,
    tag_body: str,
    commits: list[tuple[str, str]],
    tg_limit: int = 6,
) -> tuple[str, str]:
    buckets, ordered_plain = categorize_commits(commits)
    md_sections: list[str] = []

    if tag_body:
        md_sections.append("### 📌 版本说明\n\n" + tag_body)

    has_commit_sections = False
    for key, heading in CATEGORY_ORDER:
        items = buckets[key]
        if items:
            has_commit_sections = True
            md_sections.append(heading + "\n\n" + "\n".join(items))

    if not tag_body and not has_commit_sections:
        md_sections.append("- 本版本为构建/打包同步更新（无独立源码变更）。")

    if prev_tag:
        md_sections.append(
            f"**完整变更对比**: https://github.com/{repo}/compare/{prev_tag}...{tag}"
        )

    markdown = "\n\n".join(md_sections).strip() + "\n"

    tg_items: list[str] = []
    if tag_body:
        for line in tag_body.splitlines():
            cleaned = line.strip().lstrip("-*•").strip()
            if cleaned:
                tg_items.append(truncate_text(cleaned))
    tg_items.extend(truncate_text(item) for item in ordered_plain)

    total = len(tg_items)
    if total == 0:
        tg_text = "构建/打包同步更新（详见 GitHub Release）\n"
    else:
        shown = tg_items[:tg_limit]
        if total > tg_limit:
            shown.append(f"…等共 {total} 项变更")
        tg_text = "\n".join(shown) + "\n"

    return markdown, tg_text


def write_output(path: str, content: str) -> None:
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(content)


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate component-scoped release notes")
    parser.add_argument("--component", required=True, choices=sorted(COMPONENTS.keys()))
    parser.add_argument("--tag", required=True, help="Target release tag (e.g. v0.6.2, cli-v1.6.0)")
    parser.add_argument("--ref", default="", help="Git ref to inspect (defaults to --tag if exists else HEAD)")
    parser.add_argument("--prev-tag", default="", help="Override previous tag")
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "splyra-dev/Splyra"))
    parser.add_argument("--output", default="", help="Path to write Markdown release notes")
    parser.add_argument("--tg-output", default="", help="Path to write compact Telegram notes")
    args = parser.parse_args()

    meta = COMPONENTS[args.component]
    target_ref = args.ref.strip() or (
        args.tag if ref_exists(f"refs/tags/{args.tag}") else "HEAD"
    )
    prev_tag = args.prev_tag.strip() or find_prev_tag(args.tag, target_ref, meta["tag_glob"])
    tag_body = read_annotated_tag_body(args.tag)
    commits = collect_commits(prev_tag, target_ref, meta["paths"])

    markdown, tg_text = build_notes(
        component=args.component,
        tag=args.tag,
        prev_tag=prev_tag,
        repo=args.repo,
        tag_body=tag_body,
        commits=commits,
    )

    if args.output:
        write_output(args.output, markdown)
    else:
        sys.stdout.write(markdown)

    if args.tg_output:
        write_output(args.tg_output, tg_text)

    return 0


if __name__ == "__main__":
    sys.exit(main())
