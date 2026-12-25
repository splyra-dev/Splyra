#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Send Splyra GitHub Release announcements and artifact files to a Telegram channel (@Splyra).
Uses Telegram Bot API (sendMediaGroup / sendDocument / sendMessage) via curl.
"""

import argparse
import glob
import html
import json
import os
import subprocess
import sys


KIND_META = {
    "engine": ("🚀", "Splyra 核心引擎 & Stub 壳发布"),
    "cli": ("⌨️", "Splyra CLI 工具发布"),
    "skill": ("🤖", "Splyra AI Skill 发布"),
    "stubs": ("🧩", "Splyra LuaLS 语法存根发布"),
}

MAX_CAPTION_LEN = 1024


def format_size(num_bytes: int) -> str:
    if num_bytes < 1024:
        return f"{num_bytes} B"
    if num_bytes < 1024 * 1024:
        return f"{num_bytes / 1024.0:.1f} KB"
    return f"{num_bytes / (1024.0 * 1024.0):.2f} MB"


def resolve_files(patterns: list[str]) -> list[str]:
    found: list[str] = []
    seen: set[str] = set()
    for pat in patterns:
        matches = sorted(glob.glob(pat))
        if not matches and os.path.isfile(pat):
            matches = [pat]
        for path in matches:
            if os.path.isfile(path):
                norm = os.path.abspath(path)
                if norm not in seen:
                    seen.add(norm)
                    found.append(path)
    return found


def load_notes_lines(notes_file: str | None) -> list[str]:
    if not notes_file or not os.path.isfile(notes_file):
        return []
    with open(notes_file, "r", encoding="utf-8") as f:
        lines = []
        for raw in f.read().splitlines():
            cleaned = raw.strip()
            if not cleaned:
                continue
            if cleaned.startswith("• "):
                cleaned = cleaned[2:].strip()
            elif cleaned.startswith(("- ", "* ")):
                cleaned = cleaned[2:].strip()
            if cleaned:
                lines.append(cleaned)
        return lines


def build_caption(
    kind: str,
    tag: str,
    repo: str,
    files: list[str],
    notes_lines: list[str] | None = None,
) -> str:
    emoji, title = KIND_META.get(kind, ("📦", "Splyra 新版本发布"))
    release_url = f"https://github.com/{repo}/releases/tag/{tag}"

    header = f"{emoji} <b>{html.escape(title)}</b> <code>{html.escape(tag)}</code>\n"
    footer = (
        f"\n🔗 <a href=\"{html.escape(release_url)}\">GitHub Release</a>"
        f" · <a href=\"https://t.me/Splyra\">@Splyra</a>"
    )

    files_block = ""
    if files:
        lines = []
        for fpath in files:
            fname = html.escape(os.path.basename(fpath))
            fsize = format_size(os.path.getsize(fpath))
            lines.append(f"• <code>{fname}</code> ({fsize})")
        files_block = "\n📦 <b>产物</b>\n" + "\n".join(lines) + "\n"

    notes_block = ""
    clean_notes = notes_lines or []
    if clean_notes:
        kept: list[str] = []
        for idx, line in enumerate(clean_notes):
            candidate_lines = kept + [f"• {html.escape(line)}"]
            if idx + 1 < len(clean_notes):
                reserve = "\n• …详见 GitHub Release"
            else:
                reserve = ""
            candidate_block = "\n📝 <b>更新内容</b>\n" + "\n".join(candidate_lines) + reserve + "\n"
            if len(header + candidate_block + files_block + footer) <= MAX_CAPTION_LEN:
                kept.append(f"• {html.escape(line)}")
            else:
                if kept:
                    kept.append("• …详见 GitHub Release")
                break
        if kept:
            notes_block = "\n📝 <b>更新内容</b>\n" + "\n".join(kept) + "\n"

    caption = header + notes_block + files_block + footer
    if len(caption) > MAX_CAPTION_LEN:
        caption = header + files_block + footer
    if len(caption) > MAX_CAPTION_LEN:
        caption = header + footer
    if len(caption) > MAX_CAPTION_LEN:
        caption = (header + footer)[:MAX_CAPTION_LEN]
    return caption


def telegram_post(token: str, method: str, args: list[str], dry_run: bool) -> int:
    url = f"https://api.telegram.org/bot{token}/{method}"
    if dry_run:
        print(f"[DRY-RUN] POST https://api.telegram.org/bot<TOKEN>/{method}")
        for idx in range(0, len(args), 2):
            if idx + 1 < len(args):
                k, v = args[idx], args[idx + 1]
                print(f"  {k} {v}")
        return 0

    cmd = ["curl", "-sS", "--max-time", "120", *args, url]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        print(f"Telegram API curl failed ({proc.returncode}): {proc.stderr}", file=sys.stderr)
        return 1
    try:
        resp = json.loads(proc.stdout)
    except json.JSONDecodeError:
        print(f"Invalid Telegram API response: {proc.stdout[:400]}", file=sys.stderr)
        return 1
    if not resp.get("ok"):
        print(f"Telegram API returned error: {resp}", file=sys.stderr)
        return 1
    print(f"Telegram {method} succeeded")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Send Splyra release artifacts to Telegram channel")
    parser.add_argument("--kind", required=True, choices=sorted(KIND_META.keys()))
    parser.add_argument("--tag", required=True)
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "splyra-dev/Splyra"))
    parser.add_argument("--chat-id", default=os.environ.get("TELEGRAM_CHAT_ID") or "@Splyra")
    parser.add_argument("--files", nargs="*", default=[])
    parser.add_argument("--notes-file", default="", help="Optional plain-text changelog summary file")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    token = os.environ.get("TELEGRAM_BOT_TOKEN", "").strip()
    if not token and not args.dry_run:
        print("TELEGRAM_BOT_TOKEN is not set; skipping Telegram notification.")
        return 0

    files = resolve_files(args.files)
    notes_lines = load_notes_lines(args.notes_file)
    caption = build_caption(args.kind, args.tag, args.repo, files, notes_lines=notes_lines)
    print(f"Prepared Telegram caption ({len(caption)}/{MAX_CAPTION_LEN} chars), {len(files)} file(s).")
    if args.dry_run:
        print("--- CAPTION PREVIEW ---")
        print(caption)
        print("-----------------------")

    if len(files) >= 2:
        batches = [files[i : i + 10] for i in range(0, len(files), 10)]
        for b_idx, batch in enumerate(batches):
            media = []
            curl_args: list[str] = ["--form-string", f"chat_id={args.chat_id}"]
            for idx, fpath in enumerate(batch):
                field = f"file{idx}"
                item: dict[str, str] = {
                    "type": "document",
                    "media": f"attach://{field}",
                }
                if b_idx == 0 and idx == len(batch) - 1:
                    item["caption"] = caption
                    item["parse_mode"] = "HTML"
                media.append(item)
                curl_args.extend(["-F", f"{field}=@{fpath}"])
            curl_args.extend(["--form-string", f"media={json.dumps(media, ensure_ascii=False)}"])
            rc = telegram_post(token or "DRY_RUN", "sendMediaGroup", curl_args, args.dry_run)
            if rc != 0:
                return rc
        return 0

    if len(files) == 1:
        curl_args = [
            "--form-string", f"chat_id={args.chat_id}",
            "-F", f"document=@{files[0]}",
            "--form-string", f"caption={caption}",
            "--form-string", "parse_mode=HTML",
        ]
        return telegram_post(token or "DRY_RUN", "sendDocument", curl_args, args.dry_run)

    curl_args = [
        "--form-string", f"chat_id={args.chat_id}",
        "--form-string", f"text={caption}",
        "--form-string", "parse_mode=HTML",
        "--form-string", "disable_web_page_preview=true",
    ]
    return telegram_post(token or "DRY_RUN", "sendMessage", curl_args, args.dry_run)


if __name__ == "__main__":
    sys.exit(main())
