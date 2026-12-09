#!/usr/bin/env python3
"""Unit tests for kpm/build.py cross-platform NDK/KernelPatch resolution and audits."""

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
BUILD_SCRIPT = REPO_ROOT / "kpm" / "build.py"

spec = importlib.util.spec_from_file_location("kpm_build", BUILD_SCRIPT)
kpm_build = importlib.util.module_from_spec(spec)
sys.modules["kpm_build"] = kpm_build
spec.loader.exec_module(kpm_build)


def _make_fake_ndk_toolchain(ndk_dir: Path, host_tag: str, ext: str = "") -> Path:
    bin_dir = ndk_dir / "toolchains" / "llvm" / "prebuilt" / host_tag / "bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    for tool in ("clang", "ld.lld", "llvm-nm", "llvm-readelf"):
        p = bin_dir / f"{tool}{ext}"
        p.write_text("#!/bin/sh\n", encoding="utf-8")
    return bin_dir


class KpmBuildTests(unittest.TestCase):
    def test_parse_version_key_natural_order(self):
        versions = ["27.0.12077973", "30.0.16248370", "9.1.0", "28.2.13676358"]
        ordered = sorted(versions, key=kpm_build.parse_version_key)
        self.assertEqual(
            ordered,
            ["9.1.0", "27.0.12077973", "28.2.13676358", "30.0.16248370"],
        )

    def test_parse_local_properties_posix_and_windows_escapes(self):
        with tempfile.TemporaryDirectory() as tmp:
            props_file = Path(tmp) / "local.properties"
            props_file.write_text(
                "# Auto-generated\n"
                "sdk.dir=C\\:\\\\Users\\\\dev\\\\AppData\\\\Local\\\\Android\\\\Sdk\n"
                "ndk.dir=/opt/android/ndk/28.2.13676358\n",
                encoding="utf-8",
            )
            parsed = kpm_build.parse_local_properties(props_file)
            self.assertEqual(
                parsed["sdk.dir"],
                r"C:\Users\dev\AppData\Local\Android\Sdk",
            )
            self.assertEqual(parsed["ndk.dir"], "/opt/android/ndk/28.2.13676358")

    def test_resolve_ndk_bin_cross_platform_layouts_and_priority(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # Simulated Linux SDK with multiple NDKs (picks highest version)
            lin_sdk = root / "lin_home" / "Android" / "Sdk"
            _make_fake_ndk_toolchain(lin_sdk / "ndk" / "27.0.12077973", "linux-x86_64", "")
            lin_latest = _make_fake_ndk_toolchain(lin_sdk / "ndk" / "28.2.13676358", "linux-x86_64", "")
            self.assertEqual(
                kpm_build.resolve_ndk_bin(
                    env={},
                    platform_name="linux",
                    repo_root=root / "no_repo",
                    home_dir=root / "lin_home",
                ),
                lin_latest,
            )

            # Simulated macOS SDK under ~/Library/Android/sdk
            mac_sdk = root / "mac_home" / "Library" / "Android" / "sdk"
            mac_bin = _make_fake_ndk_toolchain(mac_sdk / "ndk" / "28.2.13676358", "darwin-x86_64", "")
            self.assertEqual(
                kpm_build.resolve_ndk_bin(
                    env={},
                    platform_name="darwin",
                    repo_root=root / "no_repo",
                    home_dir=root / "mac_home",
                ),
                mac_bin,
            )

            # Simulated Windows SDK under %LOCALAPPDATA%/Android/Sdk with .exe tools
            win_local = root / "win_local"
            win_bin = _make_fake_ndk_toolchain(
                win_local / "Android" / "Sdk" / "ndk" / "28.2.13676358",
                "windows-x86_64",
                ".exe",
            )
            self.assertEqual(
                kpm_build.resolve_ndk_bin(
                    env={"LOCALAPPDATA": str(win_local)},
                    platform_name="win32",
                    repo_root=root / "no_repo",
                    home_dir=root / "win_home",
                ),
                win_bin,
            )

            # Priority: explicit --ndk-bin overrides ANDROID_NDK_HOME > local.properties > ANDROID_HOME
            fake_repo = root / "repo"
            fake_repo.mkdir()
            prop_ndk = root / "prop_ndk"
            prop_bin = _make_fake_ndk_toolchain(prop_ndk, "linux-x86_64", "")
            (fake_repo / "local.properties").write_text(f"ndk.dir={prop_ndk}\n", encoding="utf-8")

            env_ndk = root / "env_ndk"
            env_bin = _make_fake_ndk_toolchain(env_ndk, "linux-x86_64", "")
            explicit_bin = _make_fake_ndk_toolchain(root / "explicit_ndk", "linux-x86_64", "")

            self.assertEqual(
                kpm_build.resolve_ndk_bin(
                    env={"ANDROID_HOME": str(lin_sdk)},
                    platform_name="linux",
                    repo_root=fake_repo,
                    home_dir=root / "empty_home",
                ),
                prop_bin,
            )
            self.assertEqual(
                kpm_build.resolve_ndk_bin(
                    env={"ANDROID_NDK_HOME": str(env_ndk), "ANDROID_HOME": str(lin_sdk)},
                    platform_name="linux",
                    repo_root=fake_repo,
                    home_dir=root / "empty_home",
                ),
                env_bin,
            )
            self.assertEqual(
                kpm_build.resolve_ndk_bin(
                    ndk_bin=explicit_bin,
                    env={"ANDROID_NDK_HOME": str(env_ndk)},
                    platform_name="linux",
                    repo_root=fake_repo,
                    home_dir=root / "empty_home",
                ),
                explicit_bin,
            )

    def test_resolve_kp_dir_and_explicit_missing_error(self):
        path, explicit = kpm_build.resolve_kp_dir(env={})
        self.assertFalse(explicit)
        self.assertEqual(path, kpm_build.DEFAULT_KP_DIR)

        with tempfile.TemporaryDirectory() as tmp:
            bad_kp = Path(tmp) / "missing_kp"
            bad_kp.mkdir()
            p2, exp2 = kpm_build.resolve_kp_dir(kp_dir=bad_kp, env={})
            self.assertTrue(exp2)
            self.assertEqual(p2, bad_kp)
            with self.assertRaises(kpm_build.BuildError):
                kpm_build.ensure_kp_headers(p2, is_explicit=True, allow_fetch=True)

            # Valid KP dir passes check
            hdr = bad_kp / "kernel" / "include" / "kpmodule.h"
            hdr.parent.mkdir(parents=True)
            hdr.write_text("/* kpmodule */\n", encoding="utf-8")
            self.assertEqual(
                kpm_build.ensure_kp_headers(bad_kp, is_explicit=True, allow_fetch=False),
                bad_kp,
            )

    def test_check_undefined_symbols(self):
        clean_nm = "\n".join([
            "                 U hook_wrap2",
            "                 U register_user_hw_breakpoint",
            "                 U compat_copy_to_user",
        ])
        self.assertEqual(kpm_build.check_undefined_symbols(clean_nm), [])

        dirty_nm = clean_nm + "\n" + "\n".join([
            "                 U __aarch64_ldadd4_acq_rel",
            "                 U __stack_chk_fail",
            "                 U kf___task_pid_nr_ns",
            "                 U memcpy",
        ])
        self.assertEqual(
            kpm_build.check_undefined_symbols(dirty_nm),
            ["__aarch64_ldadd4_acq_rel", "__stack_chk_fail", "kf___task_pid_nr_ns", "memcpy"],
        )


if __name__ == "__main__":
    unittest.main()
