#!/usr/bin/env python3
"""Cross-platform build driver for splyra_bridge.kpm and poc_client.

Supports Linux, macOS, and Windows (CMD / PowerShell / Git Bash / WSL) using
only the Python standard library. Replaces hardcoded personal/Linux paths in
kpm/Makefile with automatic Android NDK discovery and a gitignored repo cache
for KernelPatch headers (`kpm/.cache/KernelPatch`).
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Mapping, Sequence

KPM_DIR = Path(__file__).resolve().parent
REPO_ROOT = KPM_DIR.parent
DEFAULT_KP_DIR = KPM_DIR / ".cache" / "KernelPatch"
DEFAULT_KP_REPO = "https://github.com/bmax121/KernelPatch.git"
DEFAULT_API_LEVEL = 34

KPM_SRCS = [
    "kpm_core.c",
    "kpm_fs.c",
    "kpm_antidebug.c",
    "kpm_syscall.c",
    "kpm_mem.c",
    "kpm_hwbp.c",
    "kpm_ctrl.c",
]

INC_DIRS = [
    ".",
    "include",
    "patch/include",
    "linux/include",
    "linux/arch/arm64/include",
    "linux/tools/arch/arm64/include",
]

KPM_CFLAGS = [
    "-nostdinc",
    "-ffreestanding",
    "-fno-builtin",
    "-O2",
    "-mgeneral-regs-only",
    "-ffixed-x18",
    "-Wall",
    "-Wextra",
    "-mno-outline-atomics",
    "-fno-pic",
    "-fno-PIC",
    "-fno-pie",
    "-fno-stack-protector",
    "-fno-asynchronous-unwind-tables",
    "-fno-unwind-tables",
    "-fno-exceptions",
]

FORBIDDEN_UNDEF_PATTERNS = [
    re.compile(r"^__aarch64_"),
    re.compile(r"^__stack_chk_"),
    re.compile(r"^kf___task_pid_nr_ns$"),
    re.compile(r"^(?:memcpy|memset|memmove|memcmp)$"),
]

VALID_TARGETS = (
    "all",
    "kpm",
    "splyra_bridge.kpm",
    "poc_client",
    "check",
    "fetch-kp",
    "clean",
    "clean-cache",
)


class BuildError(RuntimeError):
    """Raised on configuration, toolchain, or build failure."""


def parse_version_key(name: str) -> tuple:
    """Natural version sort key splitting digit and non-digit runs."""
    parts = re.split(r"(\d+)", name)
    key = []
    for part in parts:
        if not part:
            continue
        if part.isdigit():
            key.append((0, int(part)))
        else:
            key.append((1, part.lower()))
    return tuple(key)


def host_prebuilt_tags(platform_name: str = sys.platform) -> list[str]:
    """Return candidate NDK LLVM prebuilt host tags for the given platform."""
    plat = platform_name.lower()
    if plat.startswith("darwin"):
        return ["darwin-x86_64", "darwin-arm64"]
    if plat.startswith("win") or plat.startswith("cygwin") or plat.startswith("msys"):
        return ["windows-x86_64", "windows"]
    return ["linux-x86_64", "linux-aarch64"]


def exe_suffix(platform_name: str = sys.platform) -> str:
    """Return executable suffix for the given platform."""
    plat = platform_name.lower()
    if plat.startswith("win") or plat.startswith("cygwin") or plat.startswith("msys"):
        return ".exe"
    return ""


def _unescape_java_property_value(raw: str) -> str:
    """Unescape common Java .properties escape sequences such as \\\\ and \\:."""
    out: list[str] = []
    i = 0
    n = len(raw)
    while i < n:
        ch = raw[i]
        if ch == "\\" and i + 1 < n:
            nxt = raw[i + 1]
            if nxt in ("\\", ":", "=", " "):
                out.append(nxt)
                i += 2
                continue
            if nxt == "t":
                out.append("\t")
                i += 2
                continue
            if nxt == "n":
                out.append("\n")
                i += 2
                continue
            if nxt == "r":
                out.append("\r")
                i += 2
                continue
        out.append(ch)
        i += 1
    return "".join(out)


def parse_local_properties(path: Path) -> dict[str, str]:
    """Parse key=value pairs from an Android Gradle local.properties file."""
    if not path.is_file():
        return {}
    result: dict[str, str] = {}
    text = path.read_text(encoding="utf-8", errors="replace")
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or line.startswith("!"):
            continue
        sep_idx = -1
        escaped = False
        for idx, ch in enumerate(line):
            if escaped:
                escaped = False
                continue
            if ch == "\\":
                escaped = True
                continue
            if ch in ("=", ":"):
                sep_idx = idx
                break
        if sep_idx <= 0:
            continue
        key = _unescape_java_property_value(line[:sep_idx].strip())
        val = _unescape_java_property_value(line[sep_idx + 1 :].lstrip())
        if key:
            result[key] = val
    return result


def find_toolchain_bin_in_ndk(
    ndk_dir: Path,
    platform_name: str = sys.platform,
) -> Path | None:
    """Locate `<ndk_dir>/toolchains/llvm/prebuilt/<tag>/bin` containing clang and ld.lld."""
    prebuilt = ndk_dir / "toolchains" / "llvm" / "prebuilt"
    if not prebuilt.is_dir():
        return None
    suffix = exe_suffix(platform_name)
    for tag in host_prebuilt_tags(platform_name):
        bin_dir = prebuilt / tag / "bin"
        if (bin_dir / f"clang{suffix}").is_file() and (bin_dir / f"ld.lld{suffix}").is_file():
            return bin_dir
    return None


def find_latest_ndk_in_sdk(
    sdk_dir: Path,
    platform_name: str = sys.platform,
) -> Path | None:
    """Locate the newest valid NDK LLVM bin directory under `<sdk_dir>/ndk/*` or `ndk-bundle`."""
    ndk_parent = sdk_dir / "ndk"
    if ndk_parent.is_dir():
        candidates = sorted(
            (p for p in ndk_parent.iterdir() if p.is_dir()),
            key=lambda p: parse_version_key(p.name),
            reverse=True,
        )
        for cand in candidates:
            found = find_toolchain_bin_in_ndk(cand, platform_name)
            if found is not None:
                return found
    ndk_bundle = sdk_dir / "ndk-bundle"
    if ndk_bundle.is_dir():
        return find_toolchain_bin_in_ndk(ndk_bundle, platform_name)
    return None


def resolve_ndk_bin(
    ndk_bin: str | Path | None = None,
    ndk_dir: str | Path | None = None,
    env: Mapping[str, str] | None = None,
    platform_name: str = sys.platform,
    repo_root: Path = REPO_ROOT,
    home_dir: Path | None = None,
) -> Path:
    """Resolve Android NDK LLVM `bin/` directory across Linux, macOS, and Windows."""
    env_map = os.environ if env is None else env
    home = Path.home() if home_dir is None else home_dir
    suffix = exe_suffix(platform_name)

    def _check_bin_dir(cand: Path) -> bool:
        return (cand / f"clang{suffix}").is_file() and (cand / f"ld.lld{suffix}").is_file()

    # 1. Explicit NDK bin directory (--ndk-bin or NDK_BIN)
    explicit_bin = ndk_bin or env_map.get("NDK_BIN")
    if explicit_bin:
        cand = Path(explicit_bin).expanduser()
        if _check_bin_dir(cand):
            return cand
        raise BuildError(
            f"NDK_BIN '{cand}' does not contain clang{suffix} and ld.lld{suffix}."
        )

    # 2. Explicit NDK root (--ndk or ANDROID_NDK_HOME / ANDROID_NDK_ROOT / NDK_HOME)
    explicit_ndk = (
        ndk_dir
        or env_map.get("ANDROID_NDK_HOME")
        or env_map.get("ANDROID_NDK_ROOT")
        or env_map.get("NDK_HOME")
    )
    if explicit_ndk:
        ndk_path = Path(explicit_ndk).expanduser()
        found = find_toolchain_bin_in_ndk(ndk_path, platform_name)
        if found is not None:
            return found
        raise BuildError(
            f"NDK directory '{ndk_path}' does not contain LLVM toolchain for host {host_prebuilt_tags(platform_name)}."
        )

    # 3. Repo local.properties (ndk.dir then sdk.dir)
    props = parse_local_properties(repo_root / "local.properties")
    prop_ndk = props.get("ndk.dir")
    if prop_ndk:
        found = find_toolchain_bin_in_ndk(Path(prop_ndk).expanduser(), platform_name)
        if found is not None:
            return found

    sdk_candidates: list[Path] = []
    prop_sdk = props.get("sdk.dir")
    if prop_sdk:
        sdk_candidates.append(Path(prop_sdk).expanduser())

    # 4. ANDROID_HOME / ANDROID_SDK_ROOT
    for var in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        val = env_map.get(var)
        if val:
            sdk_candidates.append(Path(val).expanduser())

    # 5. Platform default SDK locations
    plat = platform_name.lower()
    if plat.startswith("win") or plat.startswith("cygwin") or plat.startswith("msys"):
        local_app = env_map.get("LOCALAPPDATA")
        if local_app:
            sdk_candidates.append(Path(local_app) / "Android" / "Sdk")
        sdk_candidates.append(home / "AppData" / "Local" / "Android" / "Sdk")
    elif plat.startswith("darwin"):
        sdk_candidates.append(home / "Library" / "Android" / "sdk")
    else:
        sdk_candidates.append(home / "Android" / "Sdk")

    seen: set[str] = set()
    for sdk_dir in sdk_candidates:
        key = str(sdk_dir)
        if key in seen:
            continue
        seen.add(key)
        if not sdk_dir.is_dir():
            continue
        found = find_latest_ndk_in_sdk(sdk_dir, platform_name)
        if found is not None:
            return found

    raise BuildError(
        "Unable to locate Android NDK LLVM toolchain (clang + ld.lld). "
        "Set ANDROID_NDK_HOME / ANDROID_HOME, configure local.properties, "
        "or pass --ndk-bin / --ndk."
    )


def is_valid_kp_dir(kp_dir: Path) -> bool:
    """Return True if kp_dir contains KernelPatch kernel headers."""
    return (kp_dir / "kernel" / "include" / "kpmodule.h").is_file()


def resolve_kp_dir(
    kp_dir: str | Path | None = None,
    env: Mapping[str, str] | None = None,
    default_kp_dir: Path = DEFAULT_KP_DIR,
) -> tuple[Path, bool]:
    """Resolve KernelPatch headers path and whether it was explicitly specified."""
    env_map = os.environ if env is None else env
    explicit = kp_dir or env_map.get("KP_DIR")
    if explicit:
        return Path(explicit).expanduser(), True
    return default_kp_dir, False


def fetch_kp_headers(
    kp_dir: Path,
    kp_repo: str = DEFAULT_KP_REPO,
    kp_ref: str | None = None,
) -> Path:
    """Shallow-clone KernelPatch headers into kp_dir."""
    if kp_dir.exists() and any(kp_dir.iterdir()):
        if is_valid_kp_dir(kp_dir):
            return kp_dir
        raise BuildError(
            f"KernelPatch path '{kp_dir}' exists and is non-empty, but lacks kernel/include/kpmodule.h."
        )
    git_bin = shutil.which("git")
    if not git_bin:
        raise BuildError(
            f"Cannot clone KernelPatch headers into '{kp_dir}' because 'git' is not installed or not on PATH."
        )
    kp_dir.parent.mkdir(parents=True, exist_ok=True)
    cmd = [git_bin, "clone", "--depth", "1"]
    if kp_ref:
        cmd.extend(["--branch", kp_ref])
    cmd.extend([kp_repo, str(kp_dir)])
    print(f"[kpm] Fetching KernelPatch headers -> {kp_dir}")
    res = subprocess.run(cmd)
    if res.returncode != 0 or not is_valid_kp_dir(kp_dir):
        raise BuildError(f"Failed to fetch KernelPatch headers from '{kp_repo}' into '{kp_dir}'.")
    return kp_dir


def ensure_kp_headers(
    kp_dir: Path,
    is_explicit: bool,
    allow_fetch: bool,
    kp_repo: str = DEFAULT_KP_REPO,
    kp_ref: str | None = None,
) -> Path:
    """Ensure KernelPatch headers exist at kp_dir (cloning default cache if allowed)."""
    if is_valid_kp_dir(kp_dir):
        return kp_dir
    if is_explicit:
        raise BuildError(
            f"Explicit KP_DIR '{kp_dir}' is missing KernelPatch headers "
            "(expected kernel/include/kpmodule.h). Clone KernelPatch there or run fetch-kp."
        )
    if not allow_fetch:
        raise BuildError(
            f"KernelPatch headers not found at '{kp_dir}'. "
            "Run `python3 kpm/build.py fetch-kp` (or `make -C kpm fetch-kp`), "
            "or pass --kp-dir / KP_DIR."
        )
    return fetch_kp_headers(kp_dir, kp_repo=kp_repo, kp_ref=kp_ref)


def check_undefined_symbols(nm_output: str) -> list[str]:
    """Return list of forbidden undefined symbols found in `llvm-nm -u` output."""
    bad: list[str] = []
    for line in nm_output.splitlines():
        stripped = line.strip()
        if not stripped:
            continue
        sym = stripped.split()[-1]
        if any(pat.search(sym) for pat in FORBIDDEN_UNDEF_PATTERNS):
            bad.append(sym)
    return bad


def _needs_rebuild(output: Path, inputs: Sequence[Path]) -> bool:
    if not output.exists():
        return True
    out_mtime = output.stat().st_mtime
    for inp in inputs:
        if not inp.exists() or inp.stat().st_mtime > out_mtime:
            return True
    return False


def _run(cmd: list[str], cwd: Path = KPM_DIR, verbose: bool = False) -> None:
    if verbose:
        print("+", " ".join(cmd))
    res = subprocess.run(cmd, cwd=str(cwd))
    if res.returncode != 0:
        raise BuildError(f"Command failed (exit {res.returncode}): {' '.join(cmd)}")


def build_kpm(
    ndk_bin: Path,
    kp_dir: Path,
    api_level: int = DEFAULT_API_LEVEL,
    platform_name: str = sys.platform,
    verbose: bool = False,
) -> Path:
    """Compile object files and link splyra_bridge.kpm."""
    suffix = exe_suffix(platform_name)
    clang = str(ndk_bin / f"clang{suffix}")
    lld = str(ndk_bin / f"ld.lld{suffix}")
    target_flag = f"--target=aarch64-linux-android{api_level}"

    inc_flags = [f"-I{kp_dir / 'kernel' / rel}" for rel in INC_DIRS]
    header = KPM_DIR / "splyra_bridge.h"
    objs: list[Path] = []
    compiled_any = False

    for src_name in KPM_SRCS:
        src = KPM_DIR / src_name
        obj = KPM_DIR / f"{src.stem}.o"
        objs.append(obj)
        if _needs_rebuild(obj, [src, header]):
            print(f"[kpm] CC  {src_name}")
            _run(
                [clang, target_flag, *KPM_CFLAGS, *inc_flags, "-c", str(src), "-o", str(obj)],
                verbose=verbose,
            )
            compiled_any = True

    out_kpm = KPM_DIR / "splyra_bridge.kpm"
    lds = KPM_DIR / "kpm.lds"
    if compiled_any or _needs_rebuild(out_kpm, [*objs, lds]):
        print("[kpm] LD  splyra_bridge.kpm")
        _run(
            [lld, "-r", "-T", str(lds), "-o", str(out_kpm), *(str(o) for o in objs)],
            verbose=verbose,
        )
    else:
        print("[kpm] splyra_bridge.kpm is up to date")
    return out_kpm


def build_poc_client(
    ndk_bin: Path,
    api_level: int = DEFAULT_API_LEVEL,
    platform_name: str = sys.platform,
    verbose: bool = False,
) -> Path:
    """Compile poc_client binary."""
    suffix = exe_suffix(platform_name)
    clang = str(ndk_bin / f"clang{suffix}")
    target_flag = f"--target=aarch64-linux-android{api_level}"
    src = KPM_DIR / "poc_client.c"
    out = KPM_DIR / "poc_client"

    if _needs_rebuild(out, [src]):
        print("[kpm] CC  poc_client")
        _run(
            [clang, target_flag, "-O2", "-Wall", "-Wextra", "-pie", str(src), "-o", str(out)],
            verbose=verbose,
        )
    else:
        print("[kpm] poc_client is up to date")
    return out


def audit_kpm(
    ndk_bin: Path,
    kpm_path: Path = KPM_DIR / "splyra_bridge.kpm",
    platform_name: str = sys.platform,
    verbose: bool = False,
) -> None:
    """Verify splyra_bridge.kpm has no forbidden undefined symbols or NEON literal pools."""
    if not kpm_path.is_file():
        raise BuildError(f"Cannot audit '{kpm_path}': file does not exist.")
    suffix = exe_suffix(platform_name)

    llvm_nm = ndk_bin / f"llvm-nm{suffix}"
    if llvm_nm.is_file():
        cmd = [str(llvm_nm), "-u", str(kpm_path)]
        if verbose:
            print("+", " ".join(cmd))
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise BuildError(f"llvm-nm failed (exit {res.returncode}): {res.stderr.strip()}")
        bad = check_undefined_symbols(res.stdout)
        if bad:
            raise BuildError(
                f"Forbidden undefined symbols in {kpm_path.name}: {', '.join(bad)}"
            )

    llvm_readelf = ndk_bin / f"llvm-readelf{suffix}"
    if llvm_readelf.is_file():
        cmd = [str(llvm_readelf), "-S", str(kpm_path)]
        if verbose:
            print("+", " ".join(cmd))
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise BuildError(f"llvm-readelf failed (exit {res.returncode}): {res.stderr.strip()}")
        if ".rodata.cst16" in res.stdout:
            raise BuildError(
                f"Forbidden 16-byte constant pool section (.rodata.cst16) in {kpm_path.name}; "
                "check -mgeneral-regs-only / NEON vectorization."
            )
    print(f"[kpm] OK  {kpm_path.name} ({kpm_path.stat().st_size} bytes, symbols clean)")


def clean_outputs() -> None:
    """Remove generated KPM build artifacts while preserving cached headers."""
    removed = 0
    for obj in KPM_DIR.glob("*.o"):
        obj.unlink()
        removed += 1
    for name in ("splyra_bridge.kpm", "poc_client"):
        path = KPM_DIR / name
        if path.exists():
            path.unlink()
            removed += 1
    print(f"[kpm] CLEAN removed {removed} artifact(s)")


def clean_cache() -> None:
    """Remove kpm/.cache/ downloaded KernelPatch headers."""
    cache_dir = KPM_DIR / ".cache"
    if cache_dir.exists():
        shutil.rmtree(cache_dir)
        print(f"[kpm] CLEAN removed {cache_dir}")


def run_targets(args: argparse.Namespace) -> int:
    targets = args.targets or ["all"]
    for t in targets:
        if t not in VALID_TARGETS:
            raise BuildError(f"Unknown target '{t}'. Valid targets: {', '.join(VALID_TARGETS)}")

    kp_dir, kp_explicit = resolve_kp_dir(args.kp_dir)
    ndk_bin: Path | None = None
    kp_ready = False

    def _get_ndk() -> Path:
        nonlocal ndk_bin
        if ndk_bin is None:
            ndk_bin = resolve_ndk_bin(ndk_bin=args.ndk_bin, ndk_dir=args.ndk)
            if args.verbose:
                print(f"[kpm] NDK_BIN={ndk_bin}")
        return ndk_bin

    def _get_kp() -> Path:
        nonlocal kp_ready
        if not kp_ready:
            ensure_kp_headers(
                kp_dir,
                is_explicit=kp_explicit,
                allow_fetch=not args.no_fetch,
                kp_repo=args.kp_repo,
                kp_ref=args.kp_ref,
            )
            kp_ready = True
            if args.verbose:
                print(f"[kpm] KP_DIR={kp_dir}")
        return kp_dir

    for target in targets:
        if target == "clean":
            clean_outputs()
        elif target == "clean-cache":
            clean_cache()
            kp_ready = False
        elif target == "fetch-kp":
            fetch_kp_headers(kp_dir, kp_repo=args.kp_repo, kp_ref=args.kp_ref)
            kp_ready = True
        elif target in ("kpm", "splyra_bridge.kpm"):
            out = build_kpm(_get_ndk(), _get_kp(), api_level=args.api, verbose=args.verbose)
            if not args.no_check:
                audit_kpm(_get_ndk(), out, verbose=args.verbose)
        elif target == "poc_client":
            build_poc_client(_get_ndk(), api_level=args.api, verbose=args.verbose)
        elif target == "check":
            audit_kpm(_get_ndk(), verbose=args.verbose)
        elif target == "all":
            out = build_kpm(_get_ndk(), _get_kp(), api_level=args.api, verbose=args.verbose)
            if not args.no_check:
                audit_kpm(_get_ndk(), out, verbose=args.verbose)
            build_poc_client(_get_ndk(), api_level=args.api, verbose=args.verbose)

    return 0


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Cross-platform builder for splyra_bridge.kpm and poc_client"
    )
    parser.add_argument(
        "targets",
        nargs="*",
        help=f"Targets to execute in order ({', '.join(VALID_TARGETS)}; default: all)",
    )
    parser.add_argument(
        "--kp-dir",
        help="Path to KernelPatch checkout (env: KP_DIR; default: kpm/.cache/KernelPatch)",
    )
    parser.add_argument(
        "--kp-repo",
        default=DEFAULT_KP_REPO,
        help=f"Git repository for auto-fetching KernelPatch headers (default: {DEFAULT_KP_REPO})",
    )
    parser.add_argument(
        "--kp-ref",
        help="Optional git tag/branch when auto-fetching KernelPatch headers",
    )
    parser.add_argument(
        "--ndk-bin",
        help="Explicit path to NDK LLVM bin/ containing clang and ld.lld (env: NDK_BIN)",
    )
    parser.add_argument(
        "--ndk",
        help="Explicit NDK root directory (env: ANDROID_NDK_HOME / ANDROID_NDK_ROOT)",
    )
    parser.add_argument(
        "--api",
        type=int,
        default=DEFAULT_API_LEVEL,
        help=f"Android target API level for aarch64-linux-android (default: {DEFAULT_API_LEVEL})",
    )
    parser.add_argument(
        "--no-fetch",
        action="store_true",
        help="Do not auto-clone KernelPatch headers into kpm/.cache/KernelPatch if missing",
    )
    parser.add_argument(
        "--no-check",
        action="store_true",
        help="Skip post-link llvm-nm / llvm-readelf audit",
    )
    parser.add_argument(
        "-v",
        "--verbose",
        action="store_true",
        help="Print executed compiler and linker commands",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)
    try:
        return run_targets(args)
    except BuildError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
