#!/usr/bin/env python3
"""
Sync GitHub repository contributors and manual contributors (QA testers, bug reporters, etc.)
into:
  app/src/main/assets/splyra_contributors.json
  app/src/main/assets/splyra_contributors/avatars/

Uses Python 3 standard library only so CI and local Gradle builds need no extra packages.
Auth tokens are attached strictly to https://api.github.com and never sent to avatar hosts.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

DEFAULT_REPO = "splyra-dev/Splyra"
USER_AGENT = "Splyra-Contributors-Sync"


def parse_stats_contributors(raw_body: str) -> list[dict[str, Any]]:
    data = json.loads(raw_body)
    if not isinstance(data, list) or not data:
        return []
    result: list[dict[str, Any]] = []
    for item in data:
        if not isinstance(item, dict):
            continue
        author = item.get("author")
        if not isinstance(author, dict):
            continue
        login = str(author.get("login") or "").strip()
        if not login or _is_bot(login, author.get("type")):
            continue
        contributions = int(item.get("total") or 0)
        if contributions <= 0:
            continue
        weeks = item.get("weeks")
        code_volume = 0
        if isinstance(weeks, list):
            for w in weeks:
                if isinstance(w, dict):
                    code_volume += int(w.get("a") or 0) + int(w.get("d") or 0)
        result.append(
            {
                "login": login,
                "name": login,
                "profileUrl": str(author.get("html_url") or f"https://github.com/{login}").strip(),
                "avatarUrl": _upgrade_avatar_url(author.get("avatar_url")),
                "contributions": contributions,
                "codeVolume": max(0, code_volume),
            }
        )
    return _sort_contributors(result)


def parse_rest_contributors(raw_body: str) -> list[dict[str, Any]]:
    data = json.loads(raw_body)
    if not isinstance(data, list) or not data:
        return []
    result: list[dict[str, Any]] = []
    for item in data:
        if not isinstance(item, dict):
            continue
        login = str(item.get("login") or "").strip()
        if not login or _is_bot(login, item.get("type")):
            continue
        contributions = int(item.get("contributions") or 0)
        if contributions <= 0:
            continue
        result.append(
            {
                "login": login,
                "name": login,
                "profileUrl": str(item.get("html_url") or f"https://github.com/{login}").strip(),
                "avatarUrl": _upgrade_avatar_url(item.get("avatar_url")),
                "contributions": contributions,
                "codeVolume": 0,
            }
        )
    return _sort_contributors(result)


def load_manual_contributors(path: Path) -> list[dict[str, Any]]:
    if not path.is_file():
        return []
    raw = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(raw, dict):
        entries = raw.get("contributors")
    elif isinstance(raw, list):
        entries = raw
    else:
        return []
    if not isinstance(entries, list):
        return []
    result: list[dict[str, Any]] = []
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        login = str(entry.get("login") or "").strip()
        if not login:
            continue
        result.append(dict(entry))
    return result


def _merge_role_keys(*role_lists: Any) -> list[str]:
    merged: list[str] = []
    seen: set[str] = set()
    for roles in role_lists:
        if not isinstance(roles, list):
            continue
        for role in roles:
            text = str(role).strip()
            if text and text.lower() not in seen:
                seen.add(text.lower())
                merged.append(text)
    return merged


def merge_contributors(
    remote_items: list[dict[str, Any]],
    existing_items: list[dict[str, Any]],
    manual_items: list[dict[str, Any]] | None = None,
) -> list[dict[str, Any]]:
    existing_by_login: dict[str, dict[str, Any]] = {}
    for entry in existing_items:
        if isinstance(entry, dict):
            login = str(entry.get("login") or "").strip().lower()
            if login:
                existing_by_login[login] = entry

    manual_by_login: dict[str, dict[str, Any]] = {}
    ordered_manual: list[dict[str, Any]] = []
    for entry in manual_items or []:
        if not isinstance(entry, dict):
            continue
        login = str(entry.get("login") or "").strip()
        if not login:
            continue
        key = login.lower()
        if key not in manual_by_login:
            manual_by_login[key] = entry
            ordered_manual.append(entry)

    merged: list[dict[str, Any]] = []
    seen_logins: set[str] = set()

    for item in _sort_contributors(remote_items):
        login = str(item["login"]).strip()
        key = login.lower()
        seen_logins.add(key)
        prev = existing_by_login.get(key, {})
        manual = manual_by_login.get(key, {})

        display_name = (
            str(manual.get("name") or "").strip()
            or str(prev.get("name") or "").strip()
            or str(item.get("name") or login).strip()
        )
        if "profileUrl" in manual:
            profile_url = str(manual.get("profileUrl") or "").strip()
        else:
            profile_url = (
                str(item.get("profileUrl") or "").strip()
                or str(prev.get("profileUrl") or "").strip()
                or f"https://github.com/{login}"
            )

        out: dict[str, Any] = {
            "login": login,
            "name": display_name,
            "profileUrl": profile_url,
            "contributions": int(item.get("contributions") or 0),
        }
        code_vol = int(item.get("codeVolume") or prev.get("codeVolume") or 0)
        if code_vol > 0:
            out["codeVolume"] = code_vol

        avatar_url = manual.get("avatarUrl") or item.get("avatarUrl")
        if avatar_url:
            out["avatarUrl"] = _upgrade_avatar_url(avatar_url)
        avatar_asset_path = manual.get("avatarAssetPath") or item.get("avatarAssetPath") or prev.get("avatarAssetPath")
        if avatar_asset_path:
            out["avatarAssetPath"] = avatar_asset_path

        summary_key = manual.get("summaryKey") or prev.get("summaryKey")
        if summary_key:
            out["summaryKey"] = summary_key
        summary = manual.get("summary") or prev.get("summary")
        if summary:
            out["summary"] = summary

        role_keys = _merge_role_keys(prev.get("roleKeys"), manual.get("roleKeys"))
        if role_keys:
            out["roleKeys"] = role_keys
        merged.append(out)

    # Append manual-only contributors (QA testers, bug reporters, community helpers)
    # after GitHub commit contributors in their declared order.
    extra_sources: list[dict[str, Any]] = list(ordered_manual)
    for entry in existing_items:
        if isinstance(entry, dict) and entry.get("manual"):
            extra_sources.append(entry)

    for entry in extra_sources:
        login = str(entry.get("login") or "").strip()
        if not login:
            continue
        key = login.lower()
        if key in seen_logins:
            continue
        seen_logins.add(key)
        prev = existing_by_login.get(key, {})

        display_name = str(entry.get("name") or prev.get("name") or login).strip()
        if "profileUrl" in entry:
            profile_url = str(entry.get("profileUrl") or "").strip()
        elif "profileUrl" in prev:
            profile_url = str(prev.get("profileUrl") or "").strip()
        else:
            profile_url = f"https://github.com/{login}"

        out = {
            "login": login,
            "name": display_name,
            "profileUrl": profile_url,
            "contributions": int(entry.get("contributions") or prev.get("contributions") or 0),
            "manual": True,
        }
        avatar_url = entry.get("avatarUrl")
        if not avatar_url and profile_url.startswith("https://github.com/"):
            avatar_url = f"https://github.com/{login}.png?size=240"
        if avatar_url:
            out["avatarUrl"] = avatar_url
        avatar_asset_path = entry.get("avatarAssetPath") or prev.get("avatarAssetPath")
        if avatar_asset_path:
            out["avatarAssetPath"] = avatar_asset_path
        summary_key = entry.get("summaryKey") or prev.get("summaryKey")
        if summary_key:
            out["summaryKey"] = summary_key
        summary = entry.get("summary") or prev.get("summary")
        if summary:
            out["summary"] = summary
        role_keys = _merge_role_keys(entry.get("roleKeys"), prev.get("roleKeys"))
        if role_keys:
            out["roleKeys"] = role_keys
        merged.append(out)

    return merged


def _is_bot(login: str, user_type: Any) -> bool:
    if str(user_type or "").lower() == "bot":
        return True
    lower = login.lower()
    return lower.endswith("[bot]") or lower == "github-actions[bot]"


def _sort_contributors(items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return sorted(
        items,
        key=lambda x: (
            bool(x.get("manual")),
            -int(x.get("contributions") or 0),
            -int(x.get("codeVolume") or 0),
            str(x.get("login") or "").lower(),
        ),
    )


def _upgrade_avatar_url(raw_url: Any) -> str | None:
    url = str(raw_url or "").strip()
    if not url:
        return None
    if re.search(r"([?&])s=\d+", url):
        return re.sub(r"([?&])s=\d+", r"\1s=240", url)
    sep = "&" if "?" in url else "?"
    return f"{url}{sep}s=240"


def _safe_avatar_filename(login: str) -> str:
    slug = re.sub(r"[^a-z0-9._-]+", "-", login.lower()).strip("-") or "contributor"
    return f"{slug}.png"


def _github_headers(url: str, token: str | None) -> dict[str, str]:
    headers = {"User-Agent": USER_AGENT}
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme == "https" and (parsed.hostname or "").lower() == "api.github.com":
        headers["Accept"] = "application/vnd.github+json"
        headers["X-GitHub-Api-Version"] = "2022-11-28"
        if token:
            headers["Authorization"] = f"Bearer {token}"
    return headers


def _http_get(url: str, token: str | None, timeout: float = 12.0) -> tuple[int, bytes]:
    req = urllib.request.Request(url, headers=_github_headers(url, token))
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return getattr(resp, "status", 200), resp.read()


def resolve_token(explicit_token: str | None) -> str | None:
    if explicit_token and explicit_token.strip():
        return explicit_token.strip()
    for env_key in ("GITHUB_TOKEN", "GH_TOKEN"):
        val = os.environ.get(env_key, "").strip()
        if val:
            return val
    try:
        out = subprocess.check_output(
            ["gh", "auth", "token"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=3,
        ).strip()
        return out or None
    except Exception:
        return None


def fetch_github_contributors(repo: str, token: str | None, attempts: int = 4) -> list[dict[str, Any]]:
    stats_url = f"https://api.github.com/repos/{repo}/stats/contributors"
    last_err: Exception | None = None
    for attempt in range(1, max(1, attempts) + 1):
        try:
            status, raw = _http_get(stats_url, token)
            if status == 202:
                raise RuntimeError("GitHub statistics are still computing (HTTP 202)")
            parsed = parse_stats_contributors(raw.decode("utf-8"))
            if parsed:
                return parsed
            raise RuntimeError("GitHub /stats/contributors returned empty list")
        except urllib.error.HTTPError as err:
            last_err = err
            if err.code in (401, 403, 404):
                break
        except Exception as err:
            last_err = err
        if attempt < attempts:
            time.sleep(min(2.0 * attempt, 6.0))

    rest_url = f"https://api.github.com/repos/{repo}/contributors?per_page=100"
    try:
        _, raw = _http_get(rest_url, token)
        parsed = parse_rest_contributors(raw.decode("utf-8"))
        if parsed:
            return parsed
    except Exception as err:
        last_err = err

    raise RuntimeError(f"Unable to fetch contributors for {repo}: {last_err}")


def fetch_git_shortlog_counts(repo_root: Path) -> dict[str, int]:
    try:
        out = subprocess.check_output(
            ["git", "-C", str(repo_root), "shortlog", "-sn", "--no-merges", "HEAD"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=5,
        )
    except Exception:
        return {}
    counts: dict[str, int] = {}
    for line in out.splitlines():
        m = re.match(r"^\s*(\d+)\s+(.+?)\s*$", line)
        if m:
            cnt = int(m.group(1))
            author = m.group(2).strip().lower()
            if author:
                counts[author] = counts.get(author, 0) + cnt
    return counts


def sync_avatars(
    items: list[dict[str, Any]],
    avatars_dir: Path,
    asset_prefix: str,
    fetch_network: bool = True,
) -> None:
    avatars_dir.mkdir(parents=True, exist_ok=True)
    keep_files: set[str] = set()
    assets_root = avatars_dir.parent.parent
    for item in items:
        login = item["login"]
        avatar_url = item.pop("avatarUrl", None)
        custom_asset = str(item.get("avatarAssetPath") or "").strip()
        if custom_asset and not custom_asset.startswith(f"{asset_prefix}/"):
            if (assets_root / custom_asset).is_file():
                continue
        fname = _safe_avatar_filename(login)
        out_path = avatars_dir / fname
        downloaded = False
        if fetch_network and avatar_url:
            try:
                _, img_bytes = _http_get(avatar_url, token=None, timeout=10.0)
                if len(img_bytes) > 32:
                    out_path.write_bytes(img_bytes)
                    downloaded = True
            except Exception as exc:
                print(f"[warn] avatar download failed for {login}: {exc}", file=sys.stderr)
        if downloaded or out_path.is_file():
            item["avatarAssetPath"] = f"{asset_prefix}/{fname}"
            keep_files.add(fname)

    for existing_file in avatars_dir.iterdir():
        if existing_file.is_file() and existing_file.name not in keep_files:
            existing_file.unlink()


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description="Sync GitHub + manual contributors JSON & avatars for Splyra")
    parser.add_argument(
        "--repo",
        default=os.environ.get("SPLYRA_GITHUB_REPO", DEFAULT_REPO),
        help="GitHub repository slug owner/name",
    )
    parser.add_argument("--token", default=None, help="GitHub personal access token")
    parser.add_argument(
        "--manual",
        default=str(repo_root / "scripts/manual_contributors.json"),
        help="Optional manual contributors JSON path (QA testers, bug reporters, etc.)",
    )
    parser.add_argument(
        "--output",
        default=str(repo_root / "app/src/main/assets/splyra_contributors.json"),
        help="Output JSON path",
    )
    parser.add_argument(
        "--avatars-dir",
        default=str(repo_root / "app/src/main/assets/splyra_contributors/avatars"),
        help="Avatar output directory",
    )
    parser.add_argument(
        "--git-fallback",
        action="store_true",
        help="Merge manual contributors & update local commit counts if GitHub API is unreachable",
    )
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Exit non-zero if GitHub API fetch fails",
    )
    args = parser.parse_args()

    out_path = Path(args.output)
    avatars_dir = Path(args.avatars_dir)
    manual_items = load_manual_contributors(Path(args.manual))
    existing: list[dict[str, Any]] = []
    if out_path.is_file():
        try:
            loaded = json.loads(out_path.read_text(encoding="utf-8"))
            if isinstance(loaded, list):
                existing = loaded
        except Exception:
            existing = []

    token = resolve_token(args.token)
    try:
        remote = fetch_github_contributors(args.repo, token)
        merged = merge_contributors(remote, existing, manual_items=manual_items)
        sync_avatars(merged, avatars_dir, "splyra_contributors/avatars", fetch_network=True)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(merged, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"[ok] synced {len(merged)} contributor(s) from GitHub ({args.repo}) + manual -> {out_path}")
        return 0
    except Exception as exc:
        print(f"[warn] {exc}", file=sys.stderr)
        if args.strict:
            return 1
        if args.git_fallback:
            counts = fetch_git_shortlog_counts(repo_root)
            non_manual_existing = [
                dict(e) for e in existing
                if isinstance(e, dict) and not e.get("manual")
            ]
            for entry in non_manual_existing:
                login_key = str(entry.get("login") or "").strip().lower()
                name_key = str(entry.get("name") or "").strip().lower()
                matched = counts.get(login_key) or counts.get(name_key)
                if matched and matched > 0:
                    entry["contributions"] = matched
            merged = merge_contributors(non_manual_existing, existing, manual_items=manual_items)
            sync_avatars(merged, avatars_dir, "splyra_contributors/avatars", fetch_network=True)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(json.dumps(merged, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            print(f"[info] kept local snapshot + manual ({len(merged)} contributor(s))")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
