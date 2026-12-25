#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Stamp the CLI version into a splyra script without modifying git history."""

import argparse
import re
import sys

VERSION_RE = re.compile(r"^[0-9A-Za-z._+-]+$")
__VERSION_LINE_RE = re.compile(r"""(?m)^__version__\s*=\s*["'][^"']*["'](?=[ \t]*\r?$)""")
STAMPED_LINE_RE = re.compile(r"(?m)^_VERSION_STAMPED\s*=\s*(False|True)(?=[ \t]*\r?$)")


def normalize_version(raw: str) -> str:
    ver = raw.strip()
    if ver.startswith("cli-v"):
        ver = ver[len("cli-v"):]
    elif ver.startswith("v") and len(ver) > 1 and ver[1].isdigit():
        ver = ver[1:]
    if not ver or not VERSION_RE.match(ver):
        raise ValueError(f"Invalid CLI version: {raw!r}")
    return ver


def stamp_file(path: str, version: str) -> str:
    ver = normalize_version(version)
    with open(path, "r", encoding="utf-8", newline="") as f:
        text = f.read()

    new_text, ver_count = __VERSION_LINE_RE.subn(f'__version__ = "{ver}"', text, count=1)
    if ver_count != 1:
        raise RuntimeError(f"Could not find __version__ assignment in {path}")

    new_text, stamped_count = STAMPED_LINE_RE.subn("_VERSION_STAMPED = True", new_text, count=1)
    if stamped_count != 1:
        raise RuntimeError(f"Could not find _VERSION_STAMPED flag in {path}")

    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(new_text)
    return ver


def main() -> int:
    parser = argparse.ArgumentParser(description="Stamp __version__ into splyra script")
    parser.add_argument("--file", required=True, help="Path to splyra script")
    parser.add_argument("--version", required=True, help="Version or cli-vX.Y.Z tag")
    args = parser.parse_args()

    try:
        ver = stamp_file(args.file, args.version)
    except (OSError, ValueError, RuntimeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(f"Stamped {args.file} -> __version__ = \"{ver}\" (_VERSION_STAMPED = True)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
