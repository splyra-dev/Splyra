#!/usr/bin/env python3
import argparse
import hashlib
import importlib.machinery
import importlib.util
import io
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from unittest.mock import patch

for _stream in (sys.stdout, sys.stderr):
    _reconf = getattr(_stream, "reconfigure", None)
    if callable(_reconf):
        try:
            _reconf(encoding="utf-8", errors="replace")
        except Exception:
            pass


def _resolve_splyra_path():
    env_bin = os.environ.get("SPLYRA_BIN")
    if env_bin and os.path.isfile(env_bin):
        return env_bin
    cur = os.path.dirname(os.path.abspath(__file__))
    for _ in range(6):
        cand = os.path.join(cur, "splyra")
        if os.path.isfile(cand):
            return cand
        parent = os.path.dirname(cur)
        if parent == cur:
            break
        cur = parent
    which_bin = shutil.which("splyra")
    if which_bin:
        return which_bin
    raise FileNotFoundError("Cannot locate 'splyra' CLI; set SPLYRA_BIN=/path/to/splyra")


SPLYRA_PATH = _resolve_splyra_path()
loader = importlib.machinery.SourceFileLoader("splyra_mod", SPLYRA_PATH)
spec = importlib.util.spec_from_loader("splyra_mod", loader)
splyra = importlib.util.module_from_spec(spec)
loader.exec_module(splyra)


class SplyraCliTests(unittest.TestCase):
    def setUp(self):
        splyra.reset_runtime_caches()

    def test_all_threads_attachment_is_limited_to_watch_hw(self):
        source = (pathlib.Path(__file__).resolve().parents[1] / "app/src/main/native/src/lua_api/kernel_lib.zig").read_text(encoding="utf-8")
        syscall_start = source.index("fn l_hook_syscall(")
        syscall_end = source.index("fn l_trace_net(", syscall_start)
        watch_start = source.index("fn l_watch_hw(")
        list_start = source.index("fn l_list_rules(")
        syscall_impl = source[syscall_start:syscall_end]
        watch_impl = source[watch_start:list_start]

        self.assertNotIn("attachExistingThreadGroup", syscall_impl)
        self.assertIn("if ((req.flags & HW_FLAG_ALL_THREADS) != 0)", watch_impl)
        self.assertIn("attachExistingThreadGroup(L, rid, &skipped_threads, &enumerated_threads)", watch_impl)
        self.assertIn("CMD_HWBP_ATTACH_TID", source)
        self.assertIn("allThreads cannot be combined with an explicit tid", watch_impl)
        self.assertIn('std.mem.eql(u8, std.mem.span(msg), "OPNOTSUPP")', source)
        self.assertIn('"allThreadsComplete"', watch_impl)
        self.assertIn('"threadsSkipped"', watch_impl)
        attach_start = source.index("fn attachExistingThreadGroup(")
        attach_end = source.index("/// Kernel.watchHw", attach_start)
        attach_impl = source[attach_start:attach_end]
        self.assertNotIn("std.os.linux.getdents64", attach_impl)
        self.assertIn("bionic.opendir(path)", attach_impl)
        self.assertIn("bionic.readdir(dir)", attach_impl)
        self.assertIn("bionic.__errno()", attach_impl)
        self.assertIn("enumerated += 1", attach_impl)
        self.assertIn("if (enumerated == 0)", attach_impl)
        self.assertIn("enumerated_threads > 0 and skipped_threads == 0", watch_impl)

    def test_native_hook_normalizes_c_prototype_to_ffi_function_pointer(self):
        source = (pathlib.Path(__file__).resolve().parents[1] / "app/src/main/native/src/lua_api/native_lib.zig").read_text(encoding="utf-8")
        self.assertIn("local p = assert(sig:find('%(')", source)
        self.assertIn("' (*)' .. sig:sub(p)", source)
        self.assertIn("lua.lua_replace(L, sig_idx)", source)

    def test_native_hook_enable_uses_reversible_soft_disable(self):
        source = (pathlib.Path(__file__).resolve().parents[1] / "app/src/main/native/src/lua_api/native_lib.zig").read_text(encoding="utf-8")
        start = source.index("fn l_hook_enable(")
        end = source.index("fn l_hook_is_enabled(", start)
        enable_impl = source[start:end]
        disable_branch = enable_impl[:enable_impl.index("// want == true")]
        self.assertIn("slotSetSoftDisabled(h.is_attach, sid, true)", disable_branch)
        self.assertIn("setCtxSoftDisabled(L, h.ctx_ref, true)", disable_branch)
        self.assertNotIn("unhook_fn(h.target)", disable_branch)
        unhook_start = source.index("fn l_hook_unhook(")
        unhook_end = source.index("fn l_hook_enable(", unhook_start)
        unhook_impl = source[unhook_start:unhook_end]
        self.assertIn("if (h.enabled or h.soft_disabled)", unhook_impl)
        self.assertIn("slotSetSoftDisabled(h.is_attach, sid, h.soft_disabled)", unhook_impl)
        self.assertIn("h.soft_disabled = true", disable_branch)
        self.assertIn("h.enabled = false", disable_branch)

    def test_rejects_shell_injection_packages(self):
        for bad in ("foo; rm -rf /", "$(id)", "com.app && ls", "pkg with space", "../etc/passwd"):
            with self.subTest(bad=bad):
                with self.assertRaises(SystemExit) as ctx:
                    splyra.resolve_package(bad)
                self.assertNotEqual(ctx.exception.code, 0)

    def test_sandbox_eval_uses_host_broadcast_not_target_repl(self):
        calls = []

        def fake_adb(*args, **kwargs):
            calls.append(args)
            return 'Broadcast completed: result=0, data="B64:NQ=="', ""

        namespace = argparse.Namespace(
            sandbox_command="eval", code="return 2 + 3", file=None,
            timeout=10.0, json=True,
        )
        with patch.object(splyra, "ensure_device"), patch.object(splyra, "adb_shell_argv", side_effect=fake_adb), redirect_stdout(io.StringIO()) as output:
            splyra.cmd_sandbox(namespace)
        payload = json.loads(output.getvalue())
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["result"], "5")
        self.assertIn("com.kulipai.splyra.ACTION_SANDBOX", calls[0])
        self.assertNotIn("forward", calls[0])

    def test_sandbox_eval_rejects_missing_file(self):
        namespace = argparse.Namespace(
            sandbox_command="eval", code=None, file="/missing/sandbox.lua",
            timeout=10.0, json=False,
        )
        with patch.object(splyra, "abort_cli", side_effect=SystemExit(1)):
            with self.assertRaises(SystemExit):
                splyra.cmd_sandbox(namespace)

    def test_full_pkg_bypasses_adb_lookup(self):
        with patch.object(splyra, "get_scope_packages", side_effect=AssertionError("should not query")), \
             patch.object(splyra, "get_installed_packages", side_effect=AssertionError("should not query")):
            self.assertEqual(splyra.resolve_package("com.ad2001.frida0x5"), "com.ad2001.frida0x5")

    def test_dynamic_match_scope_priority_and_tiers(self):
        scope = ["com.ad2001.frida0x1", "com.ad2001.frida0x10", "com.ad2001.a0x9"]
        installed = scope + ["com.miui.notes", "com.example.notesapp"]
        with patch.object(splyra, "get_scope_packages", return_value=scope), \
             patch.object(splyra, "get_installed_packages", return_value=installed):
            # endswith beats substring (0x1 matches frida0x1, not frida0x10)
            self.assertEqual(splyra.resolve_package("0x1"), "com.ad2001.frida0x1")
            # endswith beats installed fallback
            self.assertEqual(splyra.resolve_package("0x9"), "com.ad2001.a0x9")
            # last-segment exact match in installed fallback ('notes' -> 'com.miui.notes')
            self.assertEqual(splyra.resolve_package("notes"), "com.miui.notes")

    def test_dynamic_match_ambiguity_and_not_found_fail(self):
        scope = ["com.foo.app1", "com.bar.app1"]
        with patch.object(splyra, "get_scope_packages", return_value=scope), \
             patch.object(splyra, "get_installed_packages", return_value=scope):
            with self.assertRaises(SystemExit) as cm:
                splyra.resolve_package("app1")
            self.assertNotEqual(cm.exception.code, 0)

            with self.assertRaises(SystemExit) as cm2:
                splyra.resolve_package("nonexistent_xyz")
            self.assertNotEqual(cm2.exception.code, 0)

    def test_push_handles_spaces_and_chinese_paths_safely(self):
        adb_calls = []
        shell_calls = []

        def fake_adb(*args, **kwargs):
            adb_calls.append(args)
            return ("1 file pushed", "")

        def fake_shell(*args, **kwargs):
            shell_calls.append(args)
            return ("", "")

        with tempfile.TemporaryDirectory(prefix="splyra 中文 空格_") as tmpd:
            local_script = os.path.join(tmpd, "测试 脚本.lua")
            with open(local_script, "w", encoding="utf-8") as f:
                f.write("print('ok')\n")
            remote_dest = "/data/local/tmp/我的 目录/脚本 1.lua"
            args = argparse.Namespace(
                script=local_script,
                package="com.example.demo",
                dest=remote_dest,
                luac=False,
                arch="64",
            )
            with patch.object(splyra, "adb_cmd", side_effect=fake_adb), \
                 patch.object(splyra, "adb_shell_argv", side_effect=fake_shell):
                ok = splyra.cmd_push(args)
            self.assertTrue(ok)
            self.assertEqual(adb_calls[0], ("push", local_script, remote_dest))
            self.assertEqual(shell_calls[0], ("chmod", "777", remote_dest))

    def test_eval_timeout_friendly_message(self):
        args = argparse.Namespace(port=27042, package="com.example.demo", file=None, code="while true do end", timeout=12.0)
        buf = io.StringIO()
        with patch.object(splyra, "setup_adb_forward", return_value=True), \
             patch.object(splyra, "send_lua_eval", side_effect=TimeoutError("timed out")), \
             redirect_stdout(buf):
            with self.assertRaises(SystemExit) as cm:
                splyra.cmd_eval(args)
            self.assertEqual(cm.exception.code, 1)
        out = buf.getvalue()
        self.assertIn("12s", out)
        self.assertIn("Dex.cached", out)
        self.assertIn("./splyra log", out)

    def test_cmd_run_prints_nolog_banner_before_blocking(self):
        fake_proc = unittest.mock.MagicMock()
        fake_proc.stdout = ["01-01 00:00:00.000 I/Splyra(1): hi\n"]
        args = argparse.Namespace(
            package="com.example.demo",
            script=None,
            reload=False,
            no_clear=True,
            no_log=False,
            tag=None,
            clear=False,
            force=False,
        )

        def fake_shell(*cmd, **kwargs):
            if cmd[:2] == ("pm", "path"):
                return ("package:/data/app/com.example.demo/base.apk", "")
            if cmd[0] == "monkey":
                raise AssertionError("cmd_run must never call monkey")
            if cmd[:3] == ("cmd", "package", "resolve-activity"):
                return ("com.example.demo/.MainActivity\n", "")
            if cmd[:2] == ("am", "start"):
                return ("Starting: Intent { cmp=com.example.demo/.MainActivity }\n", "")
            return ("", "")

        buf = io.StringIO()
        with patch.object(splyra, "adb_shell_argv", side_effect=fake_shell), \
             patch.object(splyra, "get_module_info", return_value={"api_version": 102, "scope": ["com.example.demo"]}), \
             patch.object(splyra.subprocess, "Popen", return_value=fake_proc), \
             redirect_stdout(buf):
            splyra.cmd_run(args)
        out = buf.getvalue()
        self.assertIn("--no-log", out)
        self.assertIn("Ctrl+C", out)

    def test_logs_list_show_pull_clean(self):
        stat_media = "2048|1700000200|/sdcard/Android/media/com.example.demo/splyra_logs/20261125_120000_pid200.log\n" \
                     "1024|1700000100|/sdcard/Android/media/com.example.demo/splyra_logs/20261125_110000_pid100.log"

        def fake_script(script, **kwargs):
            if "/sdcard/Android/media/com.example.demo/splyra_logs" in script:
                return (stat_media, "")
            return ("", "")

        def fake_argv(*args, **kwargs):
            if args[:1] == ("cat",):
                return ("line1 [I/Splyra] boot\nline2 [E/Splyra] hit bug\nline3 [I/Splyra] done", "")
            if args[:1] == ("rm",):
                return ("", "")
            return ("", "")

        with patch.object(splyra, "has_su", return_value=False), \
             patch.object(splyra, "adb_shell_script", side_effect=fake_script), \
             patch.object(splyra, "adb_shell_argv", side_effect=fake_argv):
            buf = io.StringIO()
            with redirect_stdout(buf):
                splyra.cmd_logs(argparse.Namespace(logs_action="list", package="com.example.demo", target=None))
            self.assertIn("#1", buf.getvalue())
            self.assertIn("20261125_120000_pid200.log", buf.getvalue())

            buf = io.StringIO()
            with redirect_stdout(buf):
                splyra.cmd_logs(argparse.Namespace(
                    logs_action="show", package="com.example.demo", target="1", grep="hit bug", tail=5
                ))
            show_out = buf.getvalue()
            self.assertIn("hit bug", show_out)
            self.assertNotIn("boot", show_out)

            # Pull test
            with tempfile.TemporaryDirectory() as out_dir:
                def fake_adb(*args, **kwargs):
                    if args[0] == "pull":
                        with open(args[2], "w", encoding="utf-8") as wf:
                            wf.write("pulled log line\n")
                        return ("1 file pulled", "")
                    return ("", "")

                with patch.object(splyra, "adb_cmd", side_effect=fake_adb):
                    splyra.cmd_logs(argparse.Namespace(
                        logs_action="pull", package="com.example.demo", target="1", all=False, out=out_dir
                    ))
                self.assertTrue(os.path.exists(os.path.join(out_dir, "20261125_120000_pid200.log")))

            # Clean --keep 1 deletes older file (#2)
            buf = io.StringIO()
            with redirect_stdout(buf):
                splyra.cmd_logs(argparse.Namespace(
                    logs_action="clean", package="com.example.demo", target=None, keep=1, all=False, yes=True
                ))
            self.assertIn("已清理 com.example.demo 的 1 个日志文件", buf.getvalue())

    def test_doctor_32bit_and_missing_scope_checks(self):
        info_txt = "\n".join([
            "--- splyra Module & LSPosed Info ---",
            "API Version : 102",
            "Framework   : LSPosed 1.10 (code: 7912)",
            "Scope       : com.other.app",
            "Targets     : None running",
        ])

        def fake_adb(*args, **kwargs):
            if args == ("devices", "-l"):
                return ("List of devices attached\nABC123 device product:foo model:bar\n", "")
            return ("", "")

        def fake_shell(*args, **kwargs):
            if args == ("su", "-c", "id"):
                return ("uid=0(root)", "")
            if args == ("getprop", "ro.product.model"):
                return ("Pixel 9", "")
            if args == ("getprop", "ro.build.version.release"):
                return ("15", "")
            if args == ("getprop", "ro.build.version.sdk"):
                return ("36", "")
            if args == ("getprop", "ro.product.cpu.abilist"):
                return ("arm64-v8a,armeabi-v7a", "")
            if args[:2] == ("pm", "path"):
                return (f"package:/data/app/{args[2]}/base.apk", "")
            if args[:2] == ("dumpsys", "package") and args[2] == splyra.MODULE_PKG:
                return ("versionName=1.0", "")
            if args[:2] == ("dumpsys", "package") and args[2] == "com.target.game":
                return ("primaryCpuAbi=armeabi-v7a", "")
            if args[0] == "pidof":
                return ("", "not running")
            if args[0] == "ls":
                return ("", "No such file")
            return ("", "")

        buf = io.StringIO()
        with patch.object(splyra.shutil, "which", return_value="/usr/bin/tool"), \
             patch.object(splyra, "adb_cmd", side_effect=fake_adb), \
             patch.object(splyra, "adb_shell_argv", side_effect=fake_shell), \
             patch.object(splyra, "adb_shell_script", return_value=("", "")), \
             patch.object(splyra, "send_module_broadcast", return_value=info_txt), \
             redirect_stdout(buf):
            with self.assertRaises(SystemExit) as cm:
                splyra.cmd_doctor(argparse.Namespace(package="com.target.game"))
            self.assertEqual(cm.exception.code, 1)
        doc_out = buf.getvalue()
        self.assertIn("--arch 32", doc_out)
        self.assertIn("./splyra scope add com.target.game", doc_out)
        self.assertIn("Doctor 检查完成", doc_out)

    def test_json_output_eval_info_doctor(self):
        import json as pyjson

        # eval --json
        args = argparse.Namespace(port=27042, package="com.example.demo", file=None, code="return {a=1}", timeout=10.0, json=True)
        buf = io.StringIO()
        with patch.object(splyra, "setup_adb_forward", return_value=True), \
             patch.object(splyra, "send_lua_eval", return_value=(0, '{"a": 1}')), \
             redirect_stdout(buf):
            splyra.cmd_eval(args)
        parsed = pyjson.loads(buf.getvalue())
        self.assertTrue(parsed["ok"])
        self.assertEqual(parsed["result"], {"a": 1})

        # info --json
        info_txt = "--- splyra ---\nAPI Version : 102\nFramework   : LSPosed 1.10\nScope       : com.a, com.b\nTargets     : None running"
        buf2 = io.StringIO()
        with patch.object(splyra, "send_module_broadcast", return_value=info_txt), redirect_stdout(buf2):
            splyra.cmd_info(argparse.Namespace(json=True))
        parsed2 = pyjson.loads(buf2.getvalue())
        self.assertTrue(parsed2["ok"])
        self.assertEqual(parsed2["apiVersion"], 102)
        self.assertEqual(parsed2["scope"], ["com.a", "com.b"])

        # doctor --json (offline fail -> clean JSON + SystemExit(1))
        buf3 = io.StringIO()
        with patch.object(splyra.shutil, "which", return_value=None), redirect_stdout(buf3):
            with self.assertRaises(SystemExit) as cm:
                splyra.cmd_doctor(argparse.Namespace(package=None, json=True))
            self.assertEqual(cm.exception.code, 1)
        parsed3 = pyjson.loads(buf3.getvalue())
        self.assertFalse(parsed3["ok"])
        self.assertEqual(parsed3["summary"]["fail"], 1)

    def test_validate_target_package_guards_and_force(self):
        # Uninstalled package aborts before force-stop/push
        with patch.object(splyra, "adb_shell_argv", return_value=("", "")):
            with self.assertRaises(SystemExit) as cm:
                splyra.validate_target_package("com.nonexistent.app")
            self.assertEqual(cm.exception.code, 1)

        # Installed but unscoped package aborts unless --force
        with patch.object(splyra, "adb_shell_argv", return_value=("package:/data/app/base.apk", "")), \
             patch.object(splyra, "get_module_info", return_value={"api_version": 102, "scope": ["com.other.app"]}):
            with self.assertRaises(SystemExit) as cm2:
                splyra.validate_target_package("com.unscoped.app", force=False)
            self.assertEqual(cm2.exception.code, 1)
            splyra.validate_target_package("com.unscoped.app", force=True)

        # unlaunchable activity causes non-zero exit in cmd_run (without invoking monkey)
        args = argparse.Namespace(
            package="com.example.demo",
            script=None,
            reload=False,
            no_clear=True,
            no_log=True,
            tag=None,
            clear=False,
            force=False,
        )

        def fake_shell(*cmd, **kwargs):
            if cmd[:2] == ("pm", "path"):
                return ("package:/data/app/com.example.demo/base.apk", "")
            if cmd[0] == "monkey":
                raise AssertionError("cmd_run must never call monkey")
            if cmd[:3] == ("cmd", "package", "resolve-activity"):
                return ("No activity found", "")
            return ("", "")

        with patch.object(splyra, "adb_shell_argv", side_effect=fake_shell), \
             patch.object(splyra, "get_module_info", return_value={"api_version": 102, "scope": ["com.example.demo"]}):
            with self.assertRaises(SystemExit) as cm3:
                splyra.cmd_run(args)
            self.assertEqual(cm3.exception.code, 1)

    def test_launch_target_app_uses_am_start_without_monkey(self):
        self.assertEqual(
            splyra._parse_resolved_activity(
                "priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=false\n"
                "com.example.app/.MainActivity\n"
            ),
            "com.example.app/.MainActivity",
        )
        self.assertIsNone(splyra._parse_resolved_activity("No activity found\n"))

        calls = []

        def fake_ok(*cmd, **kwargs):
            calls.append(cmd)
            if cmd[:3] == ("cmd", "package", "resolve-activity"):
                return (
                    "priority=0 preferredOrder=0 match=0x108000\ncom.example.app/.MainActivity\n",
                    "",
                )
            if cmd[:2] == ("am", "start"):
                return ("Starting: Intent { cmp=com.example.app/.MainActivity }\n", "")
            raise AssertionError(f"Unexpected shell call: {cmd}")

        with patch.object(splyra, "adb_shell_argv", side_effect=fake_ok):
            ok, detail = splyra.launch_target_app("com.example.app")
        self.assertTrue(ok)
        self.assertEqual(detail, "com.example.app/.MainActivity")
        self.assertTrue(all(c[0] != "monkey" for c in calls))
        self.assertIn(
            ("am", "start", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER", "-n", "com.example.app/.MainActivity"),
            calls,
        )

        # am start error is reported as failure
        def fake_am_err(*cmd, **kwargs):
            if cmd[:3] == ("cmd", "package", "resolve-activity"):
                return ("com.example.app/.MainActivity\n", "")
            if cmd[:2] == ("am", "start"):
                return ("Error: Activity class {com.example.app/.MainActivity} does not exist.\n", "")
            return ("", "")

        with patch.object(splyra, "adb_shell_argv", side_effect=fake_am_err):
            ok2, detail2 = splyra.launch_target_app("com.example.app")
        self.assertFalse(ok2)
        self.assertIn("Error:", detail2)

        # missing activity returns failure cleanly without calling monkey
        def fake_none(*cmd, **kwargs):
            if cmd[0] == "monkey":
                raise AssertionError("launch_target_app must never call monkey")
            return ("No activity found\n", "")

        with patch.object(splyra, "adb_shell_argv", side_effect=fake_none):
            ok3, detail3 = splyra.launch_target_app("com.example.noact")
        self.assertFalse(ok3)
        self.assertIn("No activity found", detail3)

    def test_reload_reports_unsupported_and_guidance(self):
        stderr_buf = io.StringIO()
        with patch.object(splyra, "send_module_broadcast",
                          return_value="UNSUPPORTED: com.example.demo=UNSUPPORTED (Hot reload with native libraries is supported only for stale targets)"), \
             patch.object(sys, "stderr", stderr_buf):
            ok = splyra.cmd_reload(argparse.Namespace(package="com.example.demo", script="a.lua"))
        self.assertFalse(ok)
        self.assertIn("eval -p com.example.demo -f", stderr_buf.getvalue())

        with patch.object(splyra, "send_module_broadcast", return_value="SUCCESS: Hot reloaded com.example.demo=SUCCEEDED"):
            self.assertTrue(splyra.cmd_reload(argparse.Namespace(package="com.example.demo")))

    def test_non_json_exit_codes(self):
        # eval Lua error (status=1) exits 1
        with patch.object(splyra, "setup_adb_forward", return_value=True), \
             patch.object(splyra, "send_lua_eval", return_value=(1, "attempt to call nil")):
            with self.assertRaises(SystemExit) as cm:
                splyra.cmd_eval(argparse.Namespace(port=27042, package="com.example.demo", file=None, code="nope()", timeout=5.0, json=False))
            self.assertEqual(cm.exception.code, 1)

        # eval missing -f file exits 1
        with patch.object(splyra, "setup_adb_forward", return_value=True):
            with self.assertRaises(SystemExit) as cm2:
                splyra.cmd_eval(argparse.Namespace(port=27042, package="com.example.demo", file="/tmp/definitely_missing_splyra.lua", code=None, timeout=5.0, json=False))
            self.assertEqual(cm2.exception.code, 1)

        # push missing script returns False
        self.assertFalse(splyra.cmd_push(argparse.Namespace(script="/tmp/definitely_missing_splyra.lua")))

    def test_abi_auto_detect_and_conflict_guard(self):
        # 32-bit target auto-selected
        with patch.object(splyra, "detect_target_arch", return_value="32"):
            self.assertEqual(splyra.resolve_bytecode_arch("com.target.game", explicit_arch=None), "32")

        # Explicit --arch 32 conflicts with 64-bit target
        with patch.object(splyra, "detect_target_arch", return_value="64"):
            with self.assertRaises(SystemExit) as cm:
                splyra.resolve_bytecode_arch("com.example.demo", explicit_arch="32", force=False)
            self.assertEqual(cm.exception.code, 1)
            self.assertEqual(splyra.resolve_bytecode_arch("com.example.demo", explicit_arch="32", force=True), "32")

        # Precompiled 32-bit bytecode (FR2=0) conflicts with 64-bit target
        bc32 = b"\x1bLJ\x02\x02"
        with patch.object(splyra, "detect_target_arch", return_value="64"):
            with self.assertRaises(SystemExit) as cm2:
                splyra.resolve_bytecode_arch("com.example.demo", precompiled_bytes=bc32, force=False)
            self.assertEqual(cm2.exception.code, 1)

    def test_init_and_pack_project_bundles(self):
        with tempfile.TemporaryDirectory() as tmpd:
            proj = os.path.join(tmpd, "demo-mod")
            splyra.cmd_init(argparse.Namespace(
                directory=proj, template="basic", package="com.example.game", force=False
            ))
            for rel in (
                "splyra.json", ".luarc.json", ".splyra/types/splyra.lua",
                "src/main.lua", "src/utils/helper.lua", "assets/config.json",
            ):
                self.assertTrue(os.path.isfile(os.path.join(proj, rel)), f"missing {rel}")

            with open(os.path.join(proj, "dex", "demo.dex"), "wb") as f:
                f.write(b"dex\n039\x00demo")
            with open(os.path.join(proj, "libs", "arm64-v8a", "libdemo.so"), "wb") as f:
                f.write(b"\x7fELFdemo")
            with open(os.path.join(proj, ".splyra", "types", "splyra.lua"), "r", encoding="utf-8") as f:
                stub_text = f.read()
            self.assertIn("Bundle.extract", stub_text if "Bundle.extract" in stub_text else stub_text.replace("---@field extract", "Bundle.extract"))

            packed = splyra.pack_project_bundles(proj, compile_luac=False)
            self.assertIsNotNone(packed["res_bytes"])
            self.assertIsNotNone(packed["res_sha256"])

            with zipfile.ZipFile(io.BytesIO(packed["code_bytes"])) as zf:
                names = set(zf.namelist())
                self.assertIn("splyra.json", names)
                self.assertIn("src/main.lua", names)
                self.assertIn("src/utils/helper.lua", names)
                self.assertNotIn(".luarc.json", names)
                self.assertFalse(any(n.startswith(".splyra/") for n in names))
                for info in zf.infolist():
                    self.assertEqual(info.compress_type, zipfile.ZIP_STORED)

            with zipfile.ZipFile(io.BytesIO(packed["res_bytes"])) as rz:
                rnames = set(rz.namelist())
                self.assertIn("assets/config.json", rnames)
                self.assertIn("dex/demo.dex", rnames)
                self.assertIn("libs/arm64-v8a/libdemo.so", rnames)

            # Deterministic sha256 across repeated packing
            packed2 = splyra.pack_project_bundles(proj, compile_luac=False)
            self.assertEqual(packed["res_sha256"], packed2["res_sha256"])

            # Optional -b luac compilation converts .lua -> .luac inside code.sly
            if shutil.which("luajit"):
                packed_bc = splyra.pack_project_bundles(proj, compile_luac=True, arch="64")
                with zipfile.ZipFile(io.BytesIO(packed_bc["code_bytes"])) as bzf:
                    bnames = set(bzf.namelist())
                    self.assertIn("src/main.luac", bnames)
                    self.assertIn("src/utils/helper.luac", bnames)
                    self.assertNotIn("src/main.lua", bnames)

            # il2cpp template must use valid Il2Cpp.assemblies() instead of nonexistent Il2Cpp.domain()
            il_proj = os.path.join(tmpd, "il2cpp-mod")
            splyra.cmd_init(argparse.Namespace(
                directory=il_proj, template="il2cpp", package="com.example.il2cpp", force=False
            ))
            with open(os.path.join(il_proj, "src", "main.lua"), "r", encoding="utf-8") as f:
                il_main = f.read()
            with open(os.path.join(il_proj, ".splyra", "types", "splyra.lua"), "r", encoding="utf-8") as f:
                il_stubs = f.read()
            self.assertNotIn("Il2Cpp.domain", il_main)
            self.assertNotIn("domain fun()", il_stubs)
            self.assertIn("Il2Cpp.assemblies()", il_main)

            # Native stub must not advertise APIs the engine never exports.
            # hookExport / hook(mod, callbacks) were both wrong; the real signature is
            # hook(target, sig, fake, [guard_libc]) with a separate attach().
            self.assertNotIn("hookExport", il_stubs)
            self.assertIn("sig: string, fake:", il_stubs)
            self.assertIn("---@field attach", il_stubs)
            # 内存 API 挂在 Native 上，没有 require("Memory") 这个模块
            self.assertNotIn("---@class Memory", il_stubs)
            self.assertIn("---@field readU8", il_stubs)

    def test_docs_toc_covers_every_numbered_section(self):
        """doc/api.md 必须逐节收录在目录中（references 副本若存在则须与之一致）。"""
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        for rel in ("doc/api.md", "doc/splyra-hook/references/api.md"):
            path = os.path.join(root, rel)
            if not os.path.isfile(path):
                self.skipTest(f"{rel} not present")
            lines = pathlib.Path(path).read_text(encoding="utf-8").splitlines()
            toc_start = next(i for i, l in enumerate(lines) if l.strip() == "## 目录")
            toc_end = next(i for i, l in enumerate(lines[toc_start + 1:], toc_start + 1) if l.startswith("## "))
            listed = {
                m.group(1)
                for line in lines[toc_start:toc_end]
                for m in [re.search(r"\]\(#([^)]+)\)", line)]
                if m
            }
            headings = [l for l in lines if re.match(r"^#{2,4} \d", l)]
            self.assertTrue(headings, f"{rel} has no numbered sections")
            # 目录必须至少包含每一个编号章节的序号（宽松匹配，避免 GitHub 中文 slug 差异）
            for h in headings:
                num = re.match(r"^#{2,4} (\d+\.\d+|\d+)", h).group(1)
                self.assertTrue(
                    any(a.startswith(num.replace(".", "") + "-") or a.startswith(num + "-")
                        or f"-{num.replace('.', '')}-" in a for a in listed),
                    f"{rel}: section '{h.strip()}' missing from TOC",
                )
        a = pathlib.Path(os.path.join(root, "doc/api.md"))
        b = pathlib.Path(os.path.join(root, "doc/splyra-hook/references/api.md"))
        if a.is_file() and b.is_file():
            self.assertEqual(a.read_text(encoding="utf-8"), b.read_text(encoding="utf-8"),
                             "doc/api.md and references/api.md have drifted apart")

    def test_skill_package_is_self_contained(self):
        """doc/splyra-hook/ 会单独打成 zip 发布，包内不得出现指向仓库其它目录的悬空引用。

        这条守卫用来防止再把仓库内的文件（examples/ 下的脚本、lua-stubs/、仓内单测等）
        写进 skill 的说明或 references 目录，用户解压后根本找不到。
        """
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        skill_dir = os.path.join(root, "doc", "splyra-hook")
        if not os.path.isdir(skill_dir):
            self.skipTest("doc/splyra-hook not present")

        # 1) references/ 只应包含文档、真机 lua 脚本与示例；仓内 Python 单测不得混入
        ref_dir = os.path.join(skill_dir, "references")
        stray = [
            n for n in sorted(os.listdir(ref_dir))
            if n.endswith((".py", ".pyc", ".kts", ".gradle"))
        ]
        self.assertEqual(stray, [], f"skill references/ 混入了仓库内文件: {stray}")

        # 2) skill 内所有文本不得引用仓库内路径
        forbidden = re.compile(
            r"(?<![\w/])(examples/test_|examples/0x|lua/test_|lua/0x|lua-stubs/|app/src/|doc/api\.md|references/test_splyra_cli)"
        )
        offenders = []
        for dirpath, _, names in os.walk(skill_dir):
            for name in names:
                if not name.endswith((".md", ".lua")):
                    continue
                path = os.path.join(dirpath, name)
                for lineno, line in enumerate(
                    pathlib.Path(path).read_text(encoding="utf-8").splitlines(), 1
                ):
                    if forbidden.search(line):
                        rel = os.path.relpath(path, skill_dir)
                        offenders.append(f"{rel}:{lineno}: {line.strip()[:90]}")
        self.assertEqual(offenders, [], "skill 内存在指向仓库其它目录的引用:\n" + "\n".join(offenders))

    def test_push_tiers_content_write_media_fallback_and_sha_skip(self):
        # 1. push_via_remote_file uses content write first and accepts stream ok
        with patch.object(splyra, "push_via_content_provider", return_value=("ok", "OK: streamed")) as cp_mock, \
             patch.object(splyra, "send_module_broadcast", side_effect=AssertionError("should not broadcast")):
            ok, msg = splyra.push_via_remote_file(b"hello", "splyra_com.a.lua", stale_name="splyra_com.a.luac")
            self.assertTrue(ok)
            cp_mock.assert_called_once()

        # 2. Automatic fallback RemoteFile UNSUPPORTED -> Tier 2 Android/media
        with tempfile.TemporaryDirectory() as tmpd:
            s_path = os.path.join(tmpd, "hook.lua")
            with open(s_path, "w", encoding="utf-8", newline="\n") as f:
                f.write("print('hi')\n")
            media_calls = []
            with patch.object(splyra, "push_via_remote_file", return_value=(False, "UNSUPPORTED: no PROP_CAP_REMOTE")), \
                 patch.object(splyra, "push_via_media", side_effect=lambda b, p, fn, stale_files=None: (media_calls.append((p, fn, b)), (True, f"/sdcard/Android/media/{p}/.splyra/{fn}"))[1]), \
                 patch.object(splyra, "delete_remote_script", return_value=(True, "OK")), \
                 patch.object(splyra, "clear_tmp_pkg_files"):
                ok = splyra.cmd_push(argparse.Namespace(
                    script=s_path, package="com.example.demo", luac=False, force=False, media=False, tmp=False
                ))
            self.assertTrue(ok)
            self.assertEqual(media_calls, [("com.example.demo", "script.lua", b"print('hi')\n")])

            # 3. Project push skips res.sly when res.sha256 matches
            proj = os.path.join(tmpd, "p")
            splyra.cmd_init(argparse.Namespace(directory=proj, template="basic", package="com.example.game", force=False))
            expected = splyra.pack_project_bundles(proj, compile_luac=False)
            rf_pushes = []

            def fake_rf_push(raw, name, stale_name=None, stale_names=None):
                rf_pushes.append(name)
                return True, "OK"

            with patch.object(splyra, "push_via_remote_file", side_effect=fake_rf_push), \
                 patch.object(splyra, "read_remote_file_text", return_value=expected["res_sha256"]), \
                 patch.object(splyra, "clear_media_pkg_dir"), \
                 patch.object(splyra, "clear_tmp_pkg_files"):
                ok_p = splyra.push_project(argparse.Namespace(package=None, project=proj, luac=False, force=False, media=False, tmp=False))
            self.assertTrue(ok_p)
            self.assertEqual(rf_pushes, ["splyra_code_com.example.game.sly"])

    def test_single_script_explicit_media_flag(self):
        """`-s x.lua --media` 是独立分支：必须跳过 RemoteFile 直接写 Android/media。

        之前的用例只覆盖了「RemoteFile 失败后自动回退」，没覆盖显式 --media，
        两者在 cmd_push 里走的是不同条件，不能互相代表。
        """
        with tempfile.TemporaryDirectory() as tmpd:
            s_path = os.path.join(tmpd, "hook.lua")
            with open(s_path, "w", encoding="utf-8", newline="\n") as f:
                f.write("print('media')\n")

            media_calls = []

            def fake_media(raw, pkg, filename, stale_files=None):
                media_calls.append((pkg, filename, raw, tuple(stale_files or ())))
                return True, f"/sdcard/Android/media/{pkg}/.splyra/{filename}"

            with patch.object(splyra, "push_via_remote_file",
                              side_effect=AssertionError("显式 --media 不应尝试 RemoteFile")), \
                 patch.object(splyra, "push_via_media", side_effect=fake_media), \
                 patch.object(splyra, "clear_tmp_pkg_files"), \
                 patch.object(splyra, "delete_remote_script", return_value=(True, "OK")):
                ok = splyra.cmd_push(argparse.Namespace(
                    script=s_path, package="com.example.demo", luac=False,
                    force=False, media=True, tmp=False, dest=None,
                ))
            self.assertTrue(ok)
            self.assertEqual(len(media_calls), 1)
            pkg, filename, payload, stale = media_calls[0]
            self.assertEqual(pkg, "com.example.demo")
            self.assertEqual(filename, "script.lua")
            self.assertEqual(payload, b"print('media')\n")
            # 覆盖 .luac 与项目包残留，避免下次启动加载到旧文件
            for expected in ("script.luac", "code.sly", "res.sly", "res.sha256"):
                self.assertIn(expected, stale)

    def test_single_script_media_and_tmp_are_mutually_exclusive(self):
        with tempfile.TemporaryDirectory() as tmpd:
            s_path = os.path.join(tmpd, "hook.lua")
            with open(s_path, "w", encoding="utf-8") as f:
                f.write("print('x')\n")
            with patch.object(splyra, "push_via_media") as m, \
                 patch.object(splyra, "push_via_remote_file") as r:
                ok = splyra.cmd_push(argparse.Namespace(
                    script=s_path, package="com.example.demo", luac=False,
                    force=False, media=True, tmp=True, dest=None,
                ))
            self.assertFalse(ok)
            m.assert_not_called()
            r.assert_not_called()

    def test_media_requires_package(self):
        with tempfile.TemporaryDirectory() as tmpd:
            s_path = os.path.join(tmpd, "hook.lua")
            with open(s_path, "w", encoding="utf-8") as f:
                f.write("print('x')\n")
            with patch.object(splyra, "push_via_media") as m:
                ok = splyra.cmd_push(argparse.Namespace(
                    script=s_path, package=None, luac=False,
                    force=False, media=True, tmp=False, dest=None,
                ))
            self.assertFalse(ok)
            m.assert_not_called()

    def test_tmp_mode_requires_package_or_dest(self):
        self.assertIsNone(splyra.default_remote_path(None))
        self.assertEqual(
            splyra.default_remote_path("com.example.demo"),
            "/data/local/tmp/splyra_com.example.demo.lua",
        )
        with tempfile.TemporaryDirectory() as tmpd:
            s_path = os.path.join(tmpd, "hook.lua")
            with open(s_path, "w", encoding="utf-8") as f:
                f.write("print('x')\n")
            with patch.object(splyra, "adb_cmd") as adb_mock:
                ok = splyra.cmd_push(argparse.Namespace(
                    script=s_path, package=None, luac=False,
                    force=False, media=False, tmp=True, dest=None,
                ))
            self.assertFalse(ok)
            adb_mock.assert_not_called()

    def test_clear_media_pkg_dir_removes_empty_dir_and_nomedia(self):
        """清理后 .nomedia 与空目录应一并消失，但非空目录不得被误删。"""
        calls = []

        def fake_shell_argv(*args, **kwargs):
            calls.append(("argv", args))
            return ("", "")

        def fake_shell_script(script, **kwargs):
            calls.append(("script", script))
            return ("", "")

        with patch.object(splyra, "adb_shell_argv", side_effect=fake_shell_argv), \
             patch.object(splyra, "adb_shell_script", side_effect=fake_shell_script):
            splyra.clear_media_pkg_dir("com.example.demo")

        rm_call = [c for c in calls if c[0] == "argv" and c[1][0] == "rm"]
        self.assertTrue(rm_call, "应删除投递文件")
        removed = rm_call[0][1]
        for name in ("code.sly", "res.sly", "res.sha256", "script.lua", "script.luac"):
            self.assertTrue(any(name in a for a in removed), f"未清理 {name}")

        scripts = " ".join(c[1] for c in calls if c[0] == "script")
        self.assertIn(".nomedia", scripts, "空目录时应顺带删掉 .nomedia")
        self.assertIn("rmdir", scripts, "空目录应被删除")
        # 必须是 rmdir（只能删空目录）而不是 rm -rf，否则会误删用户文件
        self.assertNotIn("rm -rf", scripts)

    def test_clear_media_pkg_dir_noop_without_package(self):
        with patch.object(splyra, "adb_shell_argv") as a, \
             patch.object(splyra, "adb_shell_script") as s:
            splyra.clear_media_pkg_dir(None)
            splyra.clear_media_pkg_dir("")
        a.assert_not_called()
        s.assert_not_called()

    def test_release_signing_secrets_are_gitignored(self):
        """签名口令与密钥绝不能入库；模板文件可以入库。"""
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        gitignore = pathlib.Path(os.path.join(root, ".gitignore")).read_text(encoding="utf-8")
        for pattern in ("*.jks", "*.keystore", "keystore.properties"):
            self.assertIn(pattern, gitignore, f".gitignore 缺少 {pattern}")

        # 模板必须在仓库里，真正的口令文件不能
        self.assertTrue(os.path.isfile(os.path.join(root, "keystore.properties.example")))
        example = pathlib.Path(
            os.path.join(root, "keystore.properties.example")
        ).read_text(encoding="utf-8")
        for key in ("storeFile", "storePassword", "keyAlias", "keyPassword"):
            self.assertIn(key, example)

    def test_tracked_files_contain_no_personal_paths(self):
        """已入库的文件中不得出现个人主目录 / keystore 绝对路径（防止再次泄漏）。"""
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        if not os.path.isdir(os.path.join(root, ".git")):
            self.skipTest("not a git checkout")
        # 只看 git 追踪的文件；local.properties 等本地文件本就该被忽略
        try:
            listing = subprocess.run(
                ["git", "ls-files", "-z"],
                cwd=root, capture_output=True, text=True, check=True,
            ).stdout
        except (OSError, subprocess.CalledProcessError) as exc:
            self.skipTest(f"git unavailable: {exc}")

        suspicious = re.compile(
            r"(/home/[A-Za-z0-9_.-]+/|/Users/[A-Za-z0-9_.-]+/|Desktop/tokens/|[A-Za-z]:\\\\Users\\\\)"
        )
        offenders = []
        for rel in filter(None, listing.split("\0")):
            if not rel.endswith((".kts", ".md", ".example", ".properties", ".yml", ".yaml", ".zig", ".sh")):
                continue
            path = os.path.join(root, rel)
            try:
                text = pathlib.Path(path).read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            for lineno, line in enumerate(text.splitlines(), 1):
                if suspicious.search(line) and "your" not in line and "<" not in line:
                    offenders.append(f"{rel}:{lineno}: {line.strip()[:80]}")
        self.assertEqual(offenders, [], "发现疑似个人路径:\n" + "\n".join(offenders))

    def test_gradle_versioning_derives_from_git(self):
        """versionCode 用提交数、versionName 带短 hash——防止有人改回手写常量。"""
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        versioning = pathlib.Path(os.path.join(root, "gradle/versioning.gradle.kts"))
        if not versioning.is_file():
            self.skipTest("gradle/versioning.gradle.kts not present")
        text = versioning.read_text(encoding="utf-8")
        self.assertIn("rev-list", text, "versionCode 应来自 git 提交数")
        self.assertIn("--short", text, "versionName 应包含短 hash")
        self.assertIn("--porcelain", text, "工作区脏时应标记 dirty")
        self.assertIn('--match", "v[0-9]*"', text, "describe 必须限制匹配 v[0-9]* 避免前缀 Tag 干扰")

        app_gradle = pathlib.Path(os.path.join(root, "app/build.gradle.kts")).read_text(encoding="utf-8")
        self.assertIn("versionCode = splyraCommitCount", app_gradle)
        self.assertIn("versionName = splyraVersionName", app_gradle)
        self.assertNotRegex(app_gradle, r"versionCode\s*=\s*\d+\s*$", "不应再硬编码 versionCode")

    def test_release_doc_exists_and_covers_signing(self):
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        path = os.path.join(root, "doc", "RELEASING.md")
        if not os.path.isfile(path):
            self.skipTest("doc/RELEASING.md not present")
        text = pathlib.Path(path).read_text(encoding="utf-8")
        for topic in ("versionCode", "versionName", "keystore.properties", "assembleRelease", "printVersion"):
            self.assertIn(topic, text, f"发布文档缺少 {topic} 说明")

    def test_release_outputs_and_abi_filter(self):
        """发布产物命名、ABI 过滤、skill 打包任务的约定不能被改坏。"""
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        gradle = pathlib.Path(os.path.join(root, "app/build.gradle.kts"))
        if not gradle.is_file():
            self.skipTest("app/build.gradle.kts not present")
        text = gradle.read_text(encoding="utf-8")

        # 只打 arm64-v8a（其余架构由 Zig 编译但被 AGP 过滤掉）
        self.assertIn('abiFilters', text)
        self.assertRegex(text, r'abiFilters\s*\+=\s*listOf\("arm64-v8a"\)')

        # 发布 APK 统一采用标准 .apk 后缀
        self.assertIn('.apk', text, "APK 后缀应为 .apk")
        self.assertIn('"Splyra-$versionNameText.apk"', text)

        # skill zip 命名按 skill 自己的 version，且 release 不再带 skill
        self.assertIn('splyra-skill-$skillVersion.zip', text)
        self.assertIn('File(projectDir, "release")', text,
                      "产物应落在 app/release，不能用 file(\"release\")（会跟随工作目录）")

        # LuaLS stubs 独立版本与打包校验
        stubs_ver_file = pathlib.Path(os.path.join(root, "lua-stubs", "VERSION"))
        self.assertTrue(stubs_ver_file.is_file(), "lua-stubs/VERSION 应存在以支撑独立发版")
        self.assertIn("splyra-lua-stubs-$stubsVersion.zip", text)

        # 任务齐备，且 release 只依赖 APK 收集
        for task in ("packageSkill", "packageLuaStubs", "collectReleaseApk", '"release"'):
            self.assertIn(task, text, f"缺少任务 {task}")
        self.assertNotIn("dependsOn(\"updateSkillMeta\")", text,
                         "release/packageSkill 不应回写源文件元数据")
        release_block = text[text.index('tasks.register("release")'):]
        self.assertIn('dependsOn("collectReleaseApk")', release_block)
        self.assertNotIn('"packageSkill"', release_block,
                         "release 不应自动打 skill 包——skill 与 APK 解耦")

    def test_skill_source_has_only_own_version(self):
        """SKILL.md 源文件只维护 skill 自己的 version；运行时字段打包时才注入。"""
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        skill = os.path.join(root, "doc/splyra-hook/SKILL.md")
        if not os.path.isfile(skill):
            self.skipTest("SKILL.md not present")
        text = pathlib.Path(skill).read_text(encoding="utf-8")

        self.assertTrue(text.startswith("---\n"), "SKILL.md 应以 YAML frontmatter 开头")
        fm_end = text.index("\n---\n", 4)
        frontmatter = text[:fm_end]

        # skill 自己的版本必须在源文件里（决定 zip 文件名）
        self.assertRegex(frontmatter, r"(?m)^\s{2}version:\s*\S+")
        # 这三个字段属于打包时才确定的信息，不能出现在源文件，
        # 否则每次发 APK 都会弄脏 git 工作区。
        for field in ("splyra-version", "cli-version", "last-updated"):
            self.assertNotRegex(
                frontmatter, rf"(?m)^\s{{2}}{re.escape(field)}:",
                f"SKILL.md 源文件不应含 {field}，应由 packageSkill 注入到 zip 内副本",
            )

    def test_skill_zip_sources_exclude_local_junk(self):
        """skill 打包不得把 .DS_Store / __pycache__ 等本地残留带进 zip。"""
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        gradle = pathlib.Path(os.path.join(root, "app/build.gradle.kts"))
        if not gradle.is_file():
            self.skipTest("app/build.gradle.kts not present")
        text = gradle.read_text(encoding="utf-8")
        self.assertIn(".DS_Store", text)
        self.assertIn("__pycache__", text)
        # zip 内顶层目录必须是 splyra-hook，解压即得完整 skill
        self.assertIn('into("splyra-hook")', text)

    def test_build_dexkit_auto_detection(self):
        with tempfile.TemporaryDirectory() as tmpd:
            proj = os.path.join(tmpd, "proj")
            splyra.cmd_init(argparse.Namespace(directory=proj, template="basic", package="com.example.demo", force=False))
            self.assertFalse(splyra.detect_project_uses_dexkit(proj))

            with open(os.path.join(proj, "src", "extra.lua"), "w", encoding="utf-8") as f:
                f.write("local d = require('Dex')\n")
            self.assertTrue(splyra.detect_project_uses_dexkit(proj))

            with open(os.path.join(proj, "src", "extra.lua"), "w", encoding="utf-8") as f:
                f.write("local m = Java.dex.method('Lx;->y()V')\n")
            self.assertTrue(splyra.detect_project_uses_dexkit(proj))

    def test_build_signing_config_priority_and_env_pass(self):
        with tempfile.TemporaryDirectory() as tmpd:
            jks1 = os.path.join(tmpd, "cli.jks")
            jks2 = os.path.join(tmpd, "proj.jks")
            for p in (jks1, jks2):
                with open(p, "wb") as f:
                    f.write(b"dummy-jks")

            proj = os.path.join(tmpd, "proj")
            os.makedirs(proj, exist_ok=True)
            props_file = os.path.join(proj, "keystore.properties")
            with open(props_file, "w", encoding="utf-8") as f:
                f.write(f"storeFile=proj.jks\nstorePassword=p1\nkeyAlias=a1\nkeyPassword=p2\n")
            shutil.copy2(jks2, os.path.join(proj, "proj.jks"))

            with patch.dict(os.environ, {"TEST_KS_PASS": "secret_env"}):
                cfg_cli = splyra.resolve_signing_config(
                    argparse.Namespace(
                        unsigned=False, keystore_props=None,
                        keystore=jks1, ks_alias="cli_alias", ks_pass="env:TEST_KS_PASS", key_pass=None, debug_sign=False,
                    ),
                    proj,
                )
            self.assertEqual(cfg_cli["keyAlias"], "cli_alias")
            self.assertEqual(cfg_cli["storePassword"], "secret_env")
            self.assertEqual(cfg_cli["keyPassword"], "secret_env")

            cfg_proj = splyra.resolve_signing_config(
                argparse.Namespace(
                    unsigned=False, keystore_props=None,
                    keystore=None, ks_alias=None, ks_pass=None, key_pass=None, debug_sign=False,
                ),
                proj,
            )
            self.assertEqual(cfg_proj["keyAlias"], "a1")
            self.assertEqual(cfg_proj["keyPassword"], "p2")

    def test_build_sly_single_bundle(self):
        with tempfile.TemporaryDirectory() as tmpd:
            proj = os.path.join(tmpd, "sly-mod")
            splyra.cmd_init(argparse.Namespace(directory=proj, template="basic", package="com.example.demo", force=False))
            out_sly = os.path.join(tmpd, "custom.sly")
            res = splyra.build_standalone_apk(proj, argparse.Namespace(
                sly=True, output=out_sly, ext=".apk", name=None, id=None, ver=None, ver_code=None,
                desc=None, author=None, scope=None, icon=None, luac=False, strip_debug=False,
                dexkit=None, debug_repl=False, session_log=False, static_scope=False,
                stub=None, unsigned=True, keystore_props=None, keystore=None, ks_alias=None,
                ks_pass=None, key_pass=None, debug_sign=False, install=False,
            ))
            self.assertEqual(res["mode"], "sly")
            self.assertTrue(os.path.isfile(out_sly))
            with zipfile.ZipFile(out_sly) as zf:
                names = set(zf.namelist())
                self.assertIn("splyra.json", names)
                self.assertIn("src/main.lua", names)
                self.assertIn("assets/config.json", names)
                for info in zf.infolist():
                    self.assertEqual(info.compress_type, zipfile.ZIP_STORED)

    def test_build_standalone_apk_e2e_with_real_stub(self):
        root = os.path.dirname(os.path.abspath(SPLYRA_PATH))
        rel_dir = os.path.join(root, "app", "release")
        stubs = sorted(
            os.path.join(rel_dir, f) for f in os.listdir(rel_dir)
            if f.startswith("Splyra-stub-") and f.endswith(".apk")
        ) if os.path.isdir(rel_dir) else []
        if not stubs:
            self.skipTest("Splyra-stub APK not built yet (run ./gradlew buildStub)")
        aapt2 = splyra._find_android_build_tool("aapt2")
        zipalign = splyra._find_android_build_tool("zipalign")
        apksigner = splyra._find_android_build_tool("apksigner")
        if not (aapt2 and zipalign and apksigner and shutil.which("keytool")):
            self.skipTest("Android build-tools / keytool not available")

        with tempfile.TemporaryDirectory() as tmpd:
            ks = os.path.join(tmpd, "test.jks")
            subprocess.run(
                [
                    "keytool", "-genkeypair", "-keystore", ks,
                    "-storepass", "testpass", "-keypass", "testpass",
                    "-alias", "testkey", "-keyalg", "RSA", "-keysize", "2048",
                    "-validity", "30", "-dname", "CN=Test",
                ],
                check=True, capture_output=True, text=True,
            )

            proj = os.path.join(tmpd, "mod-proj")
            splyra.cmd_init(argparse.Namespace(directory=proj, template="basic", package="com.ad2001.frida0x5", force=False))
            with open(os.path.join(proj, "dex", "demo.dex"), "wb") as f:
                f.write(b"dex\n039\x00test")
            with open(os.path.join(proj, "libs", "arm64-v8a", "libdemo.so"), "wb") as f:
                f.write(b"\x7fELFtest")
            fake_png = b"\x89PNG\r\n\x1a\n" + b"\x00" * 16
            icon_file = os.path.join(proj, "assets", "icon.png")
            with open(icon_file, "wb") as f:
                f.write(fake_png)

            self.assertEqual(
                splyra.derive_default_app_id("my-mod"),
                "com.splyra.mod.my_mod",
            )
            id_cn1 = splyra.derive_default_app_id("测试模块1")
            id_cn2 = splyra.derive_default_app_id("测试模块2")
            self.assertNotEqual(id_cn1, id_cn2)
            self.assertRegex(id_cn1, splyra.ANDROID_PKG_ID_RE)
            self.assertRegex(id_cn2, splyra.ANDROID_PKG_ID_RE)

            out_apk = os.path.join(tmpd, "MyStandalone.apk")
            emoji_label = "Emoji🔧模块"
            emoji_desc = "中文🎯emoji描述🚀"
            info = splyra.build_standalone_apk(proj, argparse.Namespace(
                sly=False, output=out_apk, ext=".apk", name=emoji_label, id="com.example.splyramod",
                ver="2.3.4", ver_code=42, desc=emoji_desc, author="kulipai",
                scope=["com.ad2001.frida0x5", "com.example.extra"], icon="assets/icon.png",
                luac=False, strip_debug=False, dexkit=None, debug_repl=False, session_log=False,
                static_scope=True, stub=stubs[-1], unsigned=False, keystore_props=None,
                keystore=ks, ks_alias="testkey", ks_pass="testpass", key_pass=None,
                debug_sign=False, install=False,
            ))
            self.assertEqual(info["id"], "com.example.splyramod")
            self.assertFalse(info["dexkit"], "unused Dex should auto-strip libdexkit.so")

            with zipfile.ZipFile(out_apk, "r") as zf:
                names = set(zf.namelist())
                self.assertIn("lib/arm64-v8a/libsplyra.so", names)
                self.assertNotIn("lib/arm64-v8a/libdexkit.so", names)
                self.assertIn("assets/splyra_code.sly", names)
                self.assertIn("assets/splyra_res.sly", names)
                self.assertEqual(zf.getinfo("lib/arm64-v8a/libsplyra.so").compress_type, zipfile.ZIP_STORED)
                self.assertEqual(zf.getinfo("resources.arsc").compress_type, zipfile.ZIP_STORED)
                self.assertEqual(zf.getinfo("assets/splyra_code.sly").compress_type, zipfile.ZIP_STORED)
                self.assertEqual(zf.getinfo("assets/splyra_res.sly").compress_type, zipfile.ZIP_STORED)
                self.assertIn("staticScope=true", zf.read("META-INF/xposed/module.prop").decode("utf-8"))
                self.assertEqual(
                    zf.read("META-INF/xposed/scope.list").decode("utf-8").splitlines(),
                    ["com.ad2001.frida0x5", "com.example.extra"],
                )
                png_entries = [n for n in names if n.startswith("res/") and n.endswith(".png")]
                self.assertTrue(png_entries)
                self.assertEqual(zf.read(png_entries[0]), fake_png)

                dex_blob = b"".join(zf.read(n) for n in names if re.match(r"^classes\d*\.dex$", n))
                for cls_desc in (
                    b"Lcom/kulipai/splyra/loader/SplyraModule;",
                    b"Lcom/kulipai/splyra/bridge/JavaBridge;",
                    b"Lcom/kulipai/splyra/bridge/ui/UiBridge;",
                    b"Lcom/kulipai/splyra/bridge/dex/DexBridge;",
                    b"Lcom/kulipai/splyra/stub/StubApp;",
                    b"Lcom/kulipai/splyra/stub/StubInfoActivity;",
                    b"Lio/github/libxposed/service/XposedProvider;",
                ):
                    self.assertIn(cls_desc, dex_blob, f"Missing compiled class {cls_desc!r} in output APK DEX")

            dexdump = splyra._find_android_build_tool("dexdump")
            if dexdump:
                dex_info = subprocess.run([dexdump, out_apk], capture_output=True, text=True, check=True).stdout
                self.assertIn("Class descriptor  : 'Lcom/kulipai/splyra/loader/SplyraModule;'", dex_info)
                for isolated_cls in (
                    "Lcom/kulipai/splyra/bridge/JavaBridge;",
                    "Lcom/kulipai/splyra/bridge/ui/UiBridge;",
                ):
                    marker = f"Class descriptor  : '{isolated_cls}'"
                    self.assertIn(marker, dex_info)
                    section = dex_info.split(marker, 1)[1].split("Class descriptor  : '", 1)[0]
                    self.assertNotIn("Lio/github/libxposed/api/", section, f"{isolated_cls} must stay decoupled from libxposed.api")

            badging = subprocess.run([aapt2, "dump", "badging", out_apk], capture_output=True, text=True, check=True).stdout
            self.assertIn("package: name='com.example.splyramod'", badging)
            self.assertIn("versionCode='42'", badging)
            self.assertIn("versionName='2.3.4'", badging)
            self.assertIn(f"application-label:'{emoji_label}'", badging)

            # Emoji / 非 BMP 字符串池必须严格按 UTF-16 码元计数：xmltree 与 resources 都不得损坏
            xmltree = subprocess.run(
                [aapt2, "dump", "xmltree", "--file", "AndroidManifest.xml", out_apk],
                capture_output=True, text=True, check=True,
            ).stdout
            self.assertIn(emoji_label, xmltree)
            self.assertIn("com.example.splyramod.XposedService", xmltree)
            self.assertNotIn("com.kulipai.splyra.stub.placeholder.XposedService", xmltree)
            self.assertIn("com.kulipai.splyra.stub.LauncherAlias", xmltree)
            alias_block = xmltree.split("com.kulipai.splyra.stub.LauncherAlias", 1)[1].split("E:", 1)[0]
            self.assertIn("enabled(0x0101000e)=false", alias_block)
            res_dump = subprocess.run(
                [aapt2, "dump", "resources", out_apk],
                capture_output=True, text=True, check=True,
            ).stdout
            self.assertIn(emoji_desc, res_dump)

            subprocess.run([zipalign, "-c", "-P", "16", "4", out_apk], check=True, capture_output=True)
            subprocess.run([apksigner, "verify", "--print-certs", out_apk], check=True, capture_output=True)

            # Adding require("Dex") + src/page.lua + launcher_icon=True
            with open(os.path.join(proj, "src", "main.lua"), "a", encoding="utf-8") as f:
                f.write('\nlocal Dex = require("Dex")\n')
            with open(os.path.join(proj, "src", "page.lua"), "w", encoding="utf-8") as f:
                f.write('local Ui = require("Ui")\nUi.Page(function()\n  Ui.Text("Hi")\nend)\n')
            out_apk2 = os.path.join(tmpd, "WithDex.apk")
            info2 = splyra.build_standalone_apk(proj, argparse.Namespace(
                sly=False, output=out_apk2, ext=".apk", name="DexMod", id="com.example.dexmod",
                ver="1.0.0", ver_code=1, desc=None, author=None, scope=None, icon=None,
                luac=False, strip_debug=False, dexkit=None, debug_repl=False, session_log=False,
                static_scope=False, page=None, launcher_icon=True,
                stub=stubs[-1], unsigned=True, keystore_props=None,
                keystore=None, ks_alias=None, ks_pass=None, key_pass=None,
                debug_sign=False, install=False,
            ))
            self.assertTrue(info2["dexkit"])
            self.assertTrue(info2["launcherIcon"])
            with zipfile.ZipFile(out_apk2, "r") as zf2:
                self.assertIn("lib/arm64-v8a/libdexkit.so", zf2.namelist())
                with zipfile.ZipFile(__import__("io").BytesIO(zf2.read("assets/splyra_code.sly")), "r") as czf2:
                    self.assertIn("src/page.lua", czf2.namelist())
            xmltree2 = subprocess.run(
                [aapt2, "dump", "xmltree", "--file", "AndroidManifest.xml", out_apk2],
                capture_output=True, text=True, check=True,
            ).stdout
            self.assertIn("com.example.dexmod.XposedService", xmltree2)
            alias_block2 = xmltree2.split("com.kulipai.splyra.stub.LauncherAlias", 1)[1].split("E:", 1)[0]
            self.assertIn("enabled(0x0101000e)=true", alias_block2)

            # Explicit --no-page and --page "" should strip src/page.lua and splyra.json "page"
            mf_path = os.path.join(proj, "splyra.json")
            with open(mf_path, "r", encoding="utf-8") as f:
                mf_data = json.load(f)
            mf_data["page"] = "src/page.lua"
            with open(mf_path, "w", encoding="utf-8") as f:
                json.dump(mf_data, f)

            for label_tag, extra_kw in (
                ("NoPageFlag", {"page": None, "no_page": True}),
                ("EmptyPageArg", {"page": "", "no_page": False}),
            ):
                out_np = os.path.join(tmpd, f"{label_tag}.apk")
                info_np = splyra.build_standalone_apk(proj, argparse.Namespace(
                    sly=False, output=out_np, ext=".apk", name=label_tag, id=f"com.example.{label_tag.lower()}",
                    ver="1.0.0", ver_code=1, desc=None, author=None, scope=None, icon=None,
                    luac=False, strip_debug=False, dexkit=False, debug_repl=False, session_log=False,
                    static_scope=False, launcher_icon=False,
                    stub=stubs[-1], unsigned=True, keystore_props=None,
                    keystore=None, ks_alias=None, ks_pass=None, key_pass=None,
                    debug_sign=False, install=False, **extra_kw,
                ))
                self.assertTrue(info_np["pageDisabled"])
                with zipfile.ZipFile(out_np, "r") as zf_np:
                    with zipfile.ZipFile(__import__("io").BytesIO(zf_np.read("assets/splyra_code.sly")), "r") as czf_np:
                        self.assertNotIn("src/page.lua", czf_np.namelist())
                        inner_mf = json.loads(czf_np.read("splyra.json").decode("utf-8"))
                        self.assertNotIn("page", inner_mf)

    def test_sync_contributors_parsing_sorting_and_metadata_merge(self):
        sync_path = os.path.join(os.path.dirname(SPLYRA_PATH), "scripts", "sync_contributors.py")
        mod_loader = importlib.machinery.SourceFileLoader("sync_contributors_mod", sync_path)
        mod_spec = importlib.util.spec_from_loader("sync_contributors_mod", mod_loader)
        sync_mod = importlib.util.module_from_spec(mod_spec)
        mod_loader.exec_module(sync_mod)

        stats_payload = json.dumps([
            {
                "total": 5,
                "weeks": [{"w": 1, "a": 100, "d": 20}],
                "author": {"login": "alice", "html_url": "https://github.com/alice", "avatar_url": "https://avatars.githubusercontent.com/u/1?v=4", "type": "User"},
            },
            {
                "total": 99,
                "weeks": [{"w": 1, "a": 900, "d": 0}],
                "author": {"login": "dependabot[bot]", "html_url": "https://github.com/apps/dependabot", "type": "Bot"},
            },
            {
                "total": 5,
                "weeks": [{"w": 1, "a": 400, "d": 100}],
                "author": {"login": "bob", "html_url": "https://github.com/bob", "avatar_url": "https://avatars.githubusercontent.com/u/2", "type": "User"},
            },
            {
                "total": 12,
                "weeks": [{"w": 1, "a": 50, "d": 10}],
                "author": {"login": "KuLiPai", "html_url": "https://github.com/KuLiPai", "avatar_url": "https://avatars.githubusercontent.com/u/3?s=40", "type": "User"},
            },
        ])
        parsed = sync_mod.parse_stats_contributors(stats_payload)
        self.assertEqual([p["login"] for p in parsed], ["KuLiPai", "bob", "alice"])
        self.assertEqual(parsed[0]["avatarUrl"], "https://avatars.githubusercontent.com/u/3?s=240")
        self.assertEqual(parsed[1]["codeVolume"], 500)

        existing = [
            {
                "login": "kulipai",
                "name": "KuLiPai",
                "summaryKey": "contributor_summary_kulipai",
                "roleKeys": ["zig", "lua"],
            }
        ]
        manual_items = [
            {
                "login": "kulipai",
                "roleKeys": ["xposed"],
            },
            {
                "login": "qa_tester_local",
                "name": "AliceQA",
                "profileUrl": "",
                "summary": "Tested LSPatch and Zygisk beta builds.",
                "roleKeys": ["tester", "bug_report"],
            },
        ]
        with tempfile.TemporaryDirectory() as tmpd:
            manual_file = os.path.join(tmpd, "manual.json")
            with open(manual_file, "w", encoding="utf-8") as mf:
                json.dump({"contributors": manual_items}, mf)
            loaded_manual = sync_mod.load_manual_contributors(pathlib.Path(manual_file))
            merged = sync_mod.merge_contributors(parsed, existing, manual_items=loaded_manual)

        self.assertEqual([m["login"] for m in merged], ["KuLiPai", "bob", "alice", "qa_tester_local"])
        self.assertEqual(merged[0]["summaryKey"], "contributor_summary_kulipai")
        self.assertEqual(merged[0]["roleKeys"], ["zig", "lua", "xposed"])
        self.assertEqual(merged[0]["contributions"], 12)
        qa = merged[-1]
        self.assertTrue(qa["manual"])
        self.assertEqual(qa["contributions"], 0)
        self.assertEqual(qa["profileUrl"], "")
        self.assertEqual(qa["roleKeys"], ["tester", "bug_report"])

    def test_scripts_deployment_summary_pause_resume_and_cleanup(self):
        remote_files = [
            {"name": "splyra_code_com.demo.app.sly", "size": 1200},
            {"name": "splyra_res_com.demo.app.sly", "size": 3400},
            {"name": "splyra_disabled_com.demo.app", "size": 2},
            {"name": "splyra_com.other.lua", "size": 128},
        ]
        media_deps = [
            {
                "package": "com.media.app",
                "paused": False,
                "files": [{"name": "code.sly", "size": 800}],
                "total_bytes": 800,
            }
        ]
        summary = splyra.build_deployment_summary(remote_files, media_deps)
        by_pkg = {item["package"]: item for item in summary}
        self.assertTrue(by_pkg["com.demo.app"]["paused"])
        self.assertEqual(by_pkg["com.demo.app"]["channels"], ["RemoteFile"])
        self.assertEqual(by_pkg["com.demo.app"]["total_bytes"], 4600)
        self.assertFalse(by_pkg["com.other"]["paused"])
        self.assertFalse(by_pkg["com.media.app"]["paused"])
        self.assertEqual(by_pkg["com.media.app"]["channels"], ["Android/media"])

        # cmd_scripts list --json (legacy fallback when provider unavailable)
        buf = io.StringIO()
        with patch.object(splyra, "_call_cli_provider", return_value=(False, "", False)), \
             patch.object(splyra, "list_remote_scripts", return_value=(remote_files, None)), \
             patch.object(splyra, "list_media_deployments", return_value=(media_deps, None)), \
             redirect_stdout(buf):
            splyra.cmd_scripts(argparse.Namespace(scripts_action="list", package=None, json=True, media=False, all=False))
        list_out = json.loads(buf.getvalue())
        self.assertTrue(list_out["ok"])
        self.assertEqual(len(list_out["deployments"]), 3)

        # cmd_scripts pause & resume sync both RemoteFile and Android/media when present
        buf_pause = io.StringIO()
        with patch.object(splyra, "_call_cli_provider", return_value=(False, "", False)), \
             patch.object(splyra, "pause_remote_script", return_value=(True, "OK: paused")) as p_rf, \
             patch.object(splyra, "list_media_deployments", return_value=(media_deps, None)), \
             patch.object(splyra, "set_media_paused", return_value=(True, ".disabled")) as p_m, \
             redirect_stdout(buf_pause):
            splyra.cmd_scripts(argparse.Namespace(scripts_action="pause", package="com.media.app", json=True, media=False, all=False))
        p_rf.assert_called_once_with("com.media.app")
        p_m.assert_called_once_with("com.media.app", True)
        self.assertTrue(json.loads(buf_pause.getvalue())["paused"])

        buf_resume = io.StringIO()
        with patch.object(splyra, "_call_cli_provider", return_value=(False, "", False)), \
             patch.object(splyra, "resume_remote_script", return_value=(True, "OK: resumed")) as r_rf, \
             patch.object(splyra, "list_media_deployments", return_value=(media_deps, None)), \
             patch.object(splyra, "set_media_paused", return_value=(True, ".disabled")) as r_m, \
             redirect_stdout(buf_resume):
            splyra.cmd_scripts(argparse.Namespace(scripts_action="enable", package="com.media.app", json=True, media=False, all=False))
        r_rf.assert_called_once_with("com.media.app")
        r_m.assert_called_once_with("com.media.app", False)
        self.assertFalse(json.loads(buf_resume.getvalue())["paused"])

        # clear_media_pkg_dir also removes .disabled
        calls = []
        with patch.object(splyra, "adb_shell_argv", side_effect=lambda *a, **k: (calls.append(a), ("", ""))[1]), \
             patch.object(splyra, "adb_shell_script", return_value=("", "")):
            splyra.clear_media_pkg_dir("com.media.app")
        self.assertTrue(any(".disabled" in arg for c in calls for arg in c))

    def test_windows_cli_compatibility(self):
        repo_root = os.path.dirname(SPLYRA_PATH)
        bat_path = os.path.join(repo_root, "splyra.bat")
        self.assertTrue(os.path.isfile(bat_path), "repo root must ship splyra.bat for Windows users")
        with open(bat_path, "r", encoding="utf-8") as bf:
            bat_text = bf.read()
        self.assertIn("goto :use_py", bat_text)
        self.assertNotIn("exit /b %ERRORLEVEL%)", bat_text)

        # run_argv explicitly passes utf-8 + errors=replace to avoid Windows GBK crashes
        with patch.object(splyra.subprocess, "run") as mock_run:
            mock_run.return_value = argparse.Namespace(returncode=0, stdout="中文🚀\n", stderr="")
            out, _ = splyra.run_argv(["adb", "version"])
            self.assertEqual(out, "中文🚀")
            kwargs = mock_run.call_args.kwargs
            self.assertEqual(kwargs.get("encoding"), "utf-8")
            self.assertEqual(kwargs.get("errors"), "replace")

        # _find_android_build_tool discovers .exe / .bat under LOCALAPPDATA without +x bits
        with tempfile.TemporaryDirectory() as tmpd:
            bt_dir = os.path.join(tmpd, "Android", "Sdk", "build-tools", "37.0.0")
            os.makedirs(bt_dir, exist_ok=True)
            zipalign_exe = os.path.join(bt_dir, "zipalign.exe")
            apksigner_bat = os.path.join(bt_dir, "apksigner.bat")
            for p in (zipalign_exe, apksigner_bat):
                with open(p, "w", encoding="utf-8") as fp:
                    fp.write("echo stub\n")
            env_patch = {"LOCALAPPDATA": tmpd, "ANDROID_HOME": "", "ANDROID_SDK_ROOT": ""}
            with patch.dict(os.environ, env_patch, clear=False), \
                 patch.object(splyra.shutil, "which", return_value=None):
                self.assertEqual(splyra._find_android_build_tool("zipalign", is_windows=True), zipalign_exe)
                self.assertEqual(splyra._find_android_build_tool("apksigner", is_windows=True), apksigner_bat)

    def test_update_check_and_apply_and_stub_download(self):
        # 1) semver & multi-channel release classification
        self.assertEqual(splyra.parse_semver("cli-v1.2.3"), (1, 2, 3))
        self.assertEqual(splyra.parse_semver("Splyra-stub-0.4.1-3-g8e4b671.apk"), (0, 4, 1))
        self.assertTrue(splyra.is_newer_version("1.3.0", "1.2.0"))
        self.assertFalse(splyra.is_newer_version("1.2.0", "1.2.0"))

        new_cli_bytes = b"#!/usr/bin/env python3\n__version__ = '9.9.9'\n"
        new_cli_sha = hashlib.sha256(new_cli_bytes).hexdigest()
        new_stub_bytes = b"PK\x03\x04stub-apk-v0.5.0"
        new_stub_sha = hashlib.sha256(new_stub_bytes).hexdigest()

        releases = [
            {
                "tag_name": "cli-v9.9.9",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-01T10:00:00Z",
                "html_url": "https://github.com/splyra-dev/Splyra/releases/tag/cli-v9.9.9",
                "assets": [
                    {"name": "splyra", "browser_download_url": "https://dl/cli/splyra", "size": len(new_cli_bytes)},
                    {"name": "SHA256SUMS.txt", "browser_download_url": "https://dl/cli/SHA256SUMS.txt", "size": 100},
                ],
            },
            {
                "tag_name": "v0.5.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-01T09:00:00Z",
                "html_url": "https://github.com/splyra-dev/Splyra/releases/tag/v0.5.0",
                "assets": [
                    {"name": "Splyra-stub-0.5.0.apk", "browser_download_url": "https://dl/app/stub.apk", "size": len(new_stub_bytes)},
                    {"name": "SHA256SUMS.txt", "browser_download_url": "https://dl/app/SHA256SUMS.txt", "size": 100},
                ],
            },
            {
                "tag_name": "skill-v1.4.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-01T08:00:00Z",
                "html_url": "https://github.com/splyra-dev/Splyra/releases/tag/skill-v1.4.0",
                "assets": [],
            },
            {
                "tag_name": "stubs-v1.1.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-01T07:00:00Z",
                "html_url": "https://github.com/splyra-dev/Splyra/releases/tag/stubs-v1.1.0",
                "assets": [],
            },
            {
                "tag_name": "cli-v99.0.0-draft",
                "draft": True,
                "prerelease": False,
                "published_at": "2026-12-02T00:00:00Z",
                "html_url": "https://github.com/splyra-dev/Splyra/releases/tag/draft",
                "assets": [],
            },
        ]

        classified = splyra.classify_latest_releases(releases)
        self.assertEqual(classified["cli"]["tag"], "cli-v9.9.9")
        self.assertEqual(classified["app"]["tag"], "v0.5.0")
        self.assertEqual(classified["skill"]["tag"], "skill-v1.4.0")
        self.assertEqual(classified["stubs"]["tag"], "stubs-v1.1.0")

        with tempfile.TemporaryDirectory() as tmpd:
            splyra_home = os.path.join(tmpd, "home_splyra")
            stub_dir = os.path.join(splyra_home, "stub")
            os.makedirs(stub_dir, exist_ok=True)
            old_stub = os.path.join(stub_dir, "Splyra-stub-0.4.1.apk")
            with open(old_stub, "wb") as f:
                f.write(b"old-stub")

            standalone_dir = os.path.join(tmpd, "bin")
            os.makedirs(standalone_dir, exist_ok=True)
            standalone_cli = os.path.join(standalone_dir, "splyra")
            with open(standalone_cli, "wb") as f:
                f.write(b"#!/usr/bin/env python3\n__version__ = '1.0.0'\n")
            os.chmod(standalone_cli, 0o755)

            repo_dir = os.path.join(tmpd, "repo")
            os.makedirs(os.path.join(repo_dir, ".git"), exist_ok=True)
            repo_cli = os.path.join(repo_dir, "splyra")
            with open(repo_cli, "wb") as f:
                f.write(b"repo-cli")

            def fake_http_get(url, timeout=15.0, headers=None):
                if url == "https://dl/cli/SHA256SUMS.txt":
                    return f"{new_cli_sha}  splyra\n".encode("utf-8")
                if url == "https://dl/cli/splyra":
                    return new_cli_bytes
                if url == "https://dl/app/SHA256SUMS.txt":
                    return f"{new_stub_sha}  Splyra-stub-0.5.0.apk\n".encode("utf-8")
                if url == "https://dl/app/stub.apk":
                    return new_stub_bytes
                raise AssertionError(f"Unexpected URL: {url}")

            try:
                with patch.dict(os.environ, {"SPLYRA_HOME": splyra_home}, clear=False), \
                     patch.object(splyra, "fetch_github_releases", return_value=releases), \
                     patch.object(splyra, "_http_get_bytes", side_effect=fake_http_get):

                    # Check JSON output
                    splyra.set_json_mode(True)
                    buf = io.StringIO()
                    with patch.object(splyra, "detect_cli_install_info", return_value={
                        "is_frozen": False,
                        "executable_path": standalone_cli,
                        "install_dir": standalone_dir,
                        "is_git_repo": False,
                        "sibling_bat": None,
                        "path_symlink": None,
                    }):
                        with redirect_stdout(buf):
                            splyra.cmd_update(argparse.Namespace(apply=False, stub=False, force=False, repo=None, timeout=10.0))
                    data = json.loads(buf.getvalue())
                    self.assertTrue(data["ok"])
                    self.assertTrue(data["cli"]["update_available"])
                    self.assertEqual(data["app"]["stub_asset"], "Splyra-stub-0.5.0.apk")
                    self.assertTrue(data["app"]["stub_update_available"])

                    # Reject overwrite inside git repo without --force
                    with patch.object(splyra, "detect_cli_install_info", return_value={
                        "is_frozen": False,
                        "executable_path": repo_cli,
                        "install_dir": repo_dir,
                        "is_git_repo": True,
                        "sibling_bat": None,
                        "path_symlink": None,
                    }):
                        with self.assertRaises(SystemExit), redirect_stdout(io.StringIO()):
                            splyra.cmd_update(argparse.Namespace(apply=True, stub=False, force=False, repo=None, timeout=10.0))

                    # Fail closed on SHA-256 mismatch
                    with patch.object(splyra, "detect_cli_install_info", return_value={
                        "is_frozen": False,
                        "executable_path": standalone_cli,
                        "install_dir": standalone_dir,
                        "is_git_repo": False,
                        "sibling_bat": None,
                        "path_symlink": None,
                    }), patch.object(splyra, "_http_get_bytes", side_effect=lambda url, **k: (
                        ("0" * 64 + "  splyra\n").encode("utf-8") if url.endswith("SHA256SUMS.txt") else new_cli_bytes
                    )):
                        with self.assertRaises(SystemExit), redirect_stdout(io.StringIO()):
                            splyra.cmd_update(argparse.Namespace(apply=True, stub=False, force=False, repo=None, timeout=10.0))

                    # Apply CLI update + Stub APK download
                    buf_apply = io.StringIO()
                    with patch.object(splyra, "detect_cli_install_info", return_value={
                        "is_frozen": False,
                        "executable_path": standalone_cli,
                        "install_dir": standalone_dir,
                        "is_git_repo": False,
                        "sibling_bat": None,
                        "path_symlink": None,
                    }):
                        with redirect_stdout(buf_apply):
                            splyra.cmd_update(argparse.Namespace(apply=True, stub=True, force=False, repo=None, timeout=10.0))
                    applied = json.loads(buf_apply.getvalue())
                    self.assertTrue(applied["cli"]["applied"])
                    self.assertTrue(applied["cli"]["sha256_verified"])
                    self.assertTrue(applied["app"]["stub_updated"])
                    with open(standalone_cli, "rb") as f:
                        self.assertEqual(f.read(), new_cli_bytes)
                    new_stub_path = os.path.join(stub_dir, "Splyra-stub-0.5.0.apk")
                    self.assertTrue(os.path.isfile(new_stub_path))
                    self.assertFalse(os.path.exists(old_stub), "older cached stub must be pruned after upgrade")
            finally:
                splyra.reset_runtime_caches()

    def test_uninstall_cache_keep_keystore_dry_run_and_git_guard(self):
        with tempfile.TemporaryDirectory() as tmpd:
            splyra_home = os.path.join(tmpd, "splyra_home")
            stub_dir = os.path.join(splyra_home, "stub")
            os.makedirs(stub_dir, exist_ok=True)
            stub_apk = os.path.join(stub_dir, "Splyra-stub-0.4.1.apk")
            ks_props = os.path.join(splyra_home, "keystore.properties")
            dbg_ks = os.path.join(splyra_home, "debug.keystore")
            cache_f = os.path.join(splyra_home, "cache.json")
            for p, content in (
                (stub_apk, b"apkbytes"),
                (ks_props, b"storeFile=release.jks\n"),
                (dbg_ks, b"ksbytes"),
                (cache_f, b"{}"),
            ):
                with open(p, "wb") as f:
                    f.write(content)

            bin_dir = os.path.join(tmpd, "bin")
            os.makedirs(bin_dir, exist_ok=True)
            standalone_cli = os.path.join(bin_dir, "splyra")
            bat_cli = os.path.join(bin_dir, "splyra.bat")
            for p in (standalone_cli, bat_cli):
                with open(p, "w", encoding="utf-8") as f:
                    f.write("echo splyra\n")

            git_dir = os.path.join(tmpd, "repo")
            os.makedirs(os.path.join(git_dir, ".git"), exist_ok=True)
            repo_cli = os.path.join(git_dir, "splyra")
            with open(repo_cli, "w", encoding="utf-8") as f:
                f.write("repo-splyra\n")

            try:
                splyra.set_json_mode(True)
                with patch.dict(os.environ, {"SPLYRA_HOME": splyra_home}, clear=False):
                    # 1) --dry-run preserves everything and plans removal
                    buf_dry = io.StringIO()
                    with patch.object(splyra, "detect_cli_install_info", return_value={
                        "is_frozen": False,
                        "executable_path": repo_cli,
                        "install_dir": git_dir,
                        "is_git_repo": True,
                        "sibling_bat": None,
                        "path_symlink": None,
                    }):
                        with redirect_stdout(buf_dry):
                            splyra.cmd_uninstall(argparse.Namespace(
                                cache_only=False, keep_keystore=False, dry_run=True, yes=False, force=False,
                            ))
                    dry = json.loads(buf_dry.getvalue())
                    self.assertTrue(dry["dry_run"])
                    self.assertEqual(dry["cli_action"], "skipped_git_repo")
                    self.assertEqual(len(dry["home_remove_files"]), 4)
                    self.assertTrue(os.path.isfile(cache_f))

                    # 2) --cache-only --keep-keystore deletes stub + cache but keeps keystore files
                    buf_keep = io.StringIO()
                    with patch.object(splyra, "detect_cli_install_info", return_value={
                        "is_frozen": False,
                        "executable_path": repo_cli,
                        "install_dir": git_dir,
                        "is_git_repo": True,
                        "sibling_bat": None,
                        "path_symlink": None,
                    }):
                        with redirect_stdout(buf_keep):
                            splyra.cmd_uninstall(argparse.Namespace(
                                cache_only=True, keep_keystore=True, yes=True, dry_run=False, force=False,
                            ))
                    keep_res = json.loads(buf_keep.getvalue())
                    self.assertTrue(keep_res["ok"])
                    self.assertFalse(os.path.exists(stub_apk))
                    self.assertFalse(os.path.exists(cache_f))
                    self.assertFalse(os.path.exists(stub_dir))  # empty subdir pruned
                    self.assertTrue(os.path.isfile(ks_props))
                    self.assertTrue(os.path.isfile(dbg_ks))

                    # 3) Full uninstall outside git repo deletes remaining home + CLI + splyra.bat
                    buf_full = io.StringIO()
                    with patch.object(splyra, "detect_cli_install_info", return_value={
                        "is_frozen": False,
                        "executable_path": standalone_cli,
                        "install_dir": bin_dir,
                        "is_git_repo": False,
                        "sibling_bat": bat_cli,
                        "path_symlink": None,
                    }):
                        with redirect_stdout(buf_full):
                            splyra.cmd_uninstall(argparse.Namespace(
                                cache_only=False, keep_keystore=False, yes=True, dry_run=False, force=False,
                            ))
                    full_res = json.loads(buf_full.getvalue())
                    self.assertTrue(full_res["ok"])
                    self.assertFalse(os.path.exists(splyra_home))
                    self.assertFalse(os.path.exists(standalone_cli))
                    self.assertFalse(os.path.exists(bat_cli))
                    self.assertTrue(os.path.isfile(repo_cli), "git checkout CLI was protected")
            finally:
                splyra.reset_runtime_caches()

    def test_update_app_via_adb(self):
        app_bytes = b"PK\x03\x04splyra-app-v0.5.0"
        app_sha = hashlib.sha256(app_bytes).hexdigest()
        stub_bytes = b"PK\x03\x04splyra-stub-v0.5.0"
        stub_sha = hashlib.sha256(stub_bytes).hexdigest()

        releases = [
            {
                "tag_name": "v0.5.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-02T10:00:00Z",
                "html_url": "https://github.com/splyra-dev/Splyra/releases/tag/v0.5.0",
                "assets": [
                    {"name": "Splyra-0.5.0.apk", "browser_download_url": "https://dl/app/Splyra-0.5.0.apk", "size": len(app_bytes)},
                    {"name": "Splyra-stub-0.5.0.apk", "browser_download_url": "https://dl/app/stub.apk", "size": len(stub_bytes)},
                    {"name": "SHA256SUMS.txt", "browser_download_url": "https://dl/app/SHA256SUMS.txt", "size": 120},
                ],
            },
        ]
        classified = splyra.classify_latest_releases(releases)
        self.assertEqual(classified["app"]["app_asset"]["name"], "Splyra-0.5.0.apk")
        self.assertEqual(classified["app"]["stub_asset"]["name"], "Splyra-stub-0.5.0.apk")

        def fake_http(url, timeout=15.0, headers=None):
            if url == "https://dl/app/SHA256SUMS.txt":
                return f"{app_sha}  Splyra-0.5.0.apk\n{stub_sha}  Splyra-stub-0.5.0.apk\n".encode("utf-8")
            if url == "https://dl/app/Splyra-0.5.0.apk":
                return app_bytes
            raise AssertionError(f"Unexpected URL: {url}")

        try:
            with patch.object(splyra, "fetch_github_releases", return_value=releases), \
                 patch.object(splyra, "ensure_device", return_value=None), \
                 patch.object(splyra, "_http_get_bytes", side_effect=fake_http):

                # 1) --check --json reports device version & app_update_available = True
                splyra.set_json_mode(True)
                buf_check = io.StringIO()
                with patch.object(splyra, "detect_connected_device_app_version", return_value={
                    "connected": True, "installed": True, "version": "0.4.1+374ae4f", "serial": "dev1",
                }):
                    with redirect_stdout(buf_check):
                        splyra.cmd_update(argparse.Namespace(apply=False, stub=False, app=False, force=False, repo=None, timeout=10.0))
                chk = json.loads(buf_check.getvalue())
                self.assertTrue(chk["app"]["device_connected"])
                self.assertEqual(chk["app"]["device_version"], "0.4.1+374ae4f")
                self.assertTrue(chk["app"]["app_update_available"])

                # 2) Already up-to-date skips download & install unless --force
                buf_same = io.StringIO()
                with patch.object(splyra, "detect_connected_device_app_version", return_value={
                    "connected": True, "installed": True, "version": "0.5.0+abc", "serial": "dev1",
                }), patch.object(splyra, "adb_cmd") as mock_adb:
                    with redirect_stdout(buf_same):
                        splyra.cmd_update(argparse.Namespace(apply=False, stub=False, app=True, force=False, repo=None, timeout=10.0))
                same = json.loads(buf_same.getvalue())
                self.assertFalse(same["app"]["app_updated"])
                mock_adb.assert_not_called()

                # 3) SHA-256 mismatch fails closed before adb install
                with patch.object(splyra, "detect_connected_device_app_version", return_value={
                    "connected": True, "installed": True, "version": "0.4.1", "serial": "dev1",
                }), patch.object(splyra, "_http_get_bytes", side_effect=lambda url, **k: (
                    ("0" * 64 + "  Splyra-0.5.0.apk\n").encode("utf-8") if url.endswith("SHA256SUMS.txt") else app_bytes
                )), patch.object(splyra, "adb_cmd") as mock_adb_bad:
                    with self.assertRaises(SystemExit), redirect_stdout(io.StringIO()):
                        splyra.cmd_update(argparse.Namespace(apply=False, stub=False, app=True, force=False, repo=None, timeout=10.0))
                mock_adb_bad.assert_not_called()

                # 4) Valid SHA-256 runs `adb install -r` cleanly
                adb_calls = []
                buf_ok = io.StringIO()
                with patch.object(splyra, "detect_connected_device_app_version", return_value={
                    "connected": True, "installed": True, "version": "0.4.1", "serial": "dev1",
                }), patch.object(splyra, "adb_cmd", side_effect=lambda *a, **k: (adb_calls.append(a), ("Success", ""))[1]):
                    with redirect_stdout(buf_ok):
                        splyra.cmd_update(argparse.Namespace(apply=False, stub=False, app=True, force=False, repo=None, timeout=10.0))
                res_ok = json.loads(buf_ok.getvalue())
                self.assertTrue(res_ok["app"]["app_updated"])
                self.assertTrue(res_ok["app"]["app_sha256_verified"])
                self.assertEqual(adb_calls[0][:2], ("install", "-r"))
                self.assertTrue(adb_calls[0][2].endswith(".apk"))
        finally:
            splyra.reset_runtime_caches()

    def test_watch_helpers_and_long_bracket_quoting(self):
        with tempfile.TemporaryDirectory() as tmpd:
            single = os.path.join(tmpd, "hook.lua")
            tricky_code = "local s = [[hello]]\nlocal s2 = [=[world]=]\nprint(s .. s2)]\n"
            with open(single, "w", encoding="utf-8") as f:
                f.write(tricky_code)

            quoted = splyra.lua_quote_long(tricky_code)
            self.assertTrue(quoted.startswith("[==[") or quoted.startswith("[===["))
            lua_payload = splyra.build_hot_reload_lua_single(single)
            self.assertIn("Splyra.reloadScript(", lua_payload)
            self.assertIn("hook.lua", lua_payload)

            proj = os.path.join(tmpd, "proj")
            os.makedirs(os.path.join(proj, "src", "sub"))
            with open(os.path.join(proj, "splyra.json"), "w", encoding="utf-8") as f:
                json.dump({"name": "demo", "package": "com.example.demo", "entry": "src/main.lua"}, f)
            with open(os.path.join(proj, "src", "main.lua"), "w", encoding="utf-8") as f:
                f.write("local u = require('sub.util')\n")
            with open(os.path.join(proj, "src", "sub", "util.lua"), "w", encoding="utf-8") as f:
                f.write("return { ok = true }\n")

            proj_payload = splyra.build_hot_reload_lua_project(proj)
            self.assertIn("Splyra.reloadProject(files,", proj_payload)
            self.assertIn("src/main.lua", proj_payload)
            self.assertIn("src/sub/util.lua", proj_payload)

            s_snap = splyra.scan_watch_state(single, is_project=False)
            self.assertIn("hook.lua", s_snap)
            p_snap = splyra.scan_watch_state(proj, is_project=True)
            self.assertIn("splyra.json", p_snap)
            self.assertIn("src/main.lua", p_snap)
            self.assertIn("src/sub/util.lua", p_snap)

    def test_plugin_list_install_and_remove_cli(self):
        import base64

        def b64_result(code, obj):
            raw = base64.b64encode(json.dumps(obj).encode("utf-8")).decode("ascii")
            return f'Broadcasting: Intent {{ ... }}\nBroadcast completed: result={code}, data="B64:{raw}"', ""

        # 1) plugin list merges uninstalled official Emu catalog entry
        list_args = argparse.Namespace(plugin_command="list", timeout=15.0, json=True)
        with patch.object(splyra, "ensure_device"), \
             patch.object(splyra, "adb_shell_argv", return_value=b64_result(0, {
                 "abi": "arm64-v8a", "abiVersion": 1,
                 "pluginsDir": "/data/user/0/com.kulipai.splyra/files/plugins/arm64-v8a",
                 "plugins": [],
             })):
            buf = io.StringIO()
            with redirect_stdout(buf):
                splyra.cmd_plugin(list_args)
            listed = json.loads(buf.getvalue())
            self.assertTrue(listed["ok"])
            emu_entries = [p for p in listed["plugins"] if p["module"] == "Emu"]
            self.assertEqual(len(emu_entries), 1)
            self.assertFalse(emu_entries[0]["installed"])
            self.assertEqual(emu_entries[0]["repo"], "splyra-dev/splyra-emu")

        # 2) plugin install <local.so> stages via adb push and installs
        with tempfile.TemporaryDirectory() as tmpd:
            so_path = os.path.join(tmpd, "libsplyra_emu.so")
            with open(so_path, "wb") as f:
                f.write(b"\x7fELF" + b"\x00" * 128)
            install_args = argparse.Namespace(plugin_command="install", target=so_path, version=None, repo=None, timeout=30.0, json=True)
            adb_calls = []

            def fake_adb_cmd(*args, **kwargs):
                adb_calls.append(args)
                return "pushed", ""

            def fake_adb_shell(*args, **kwargs):
                if args[:2] == ("am", "broadcast"):
                    return b64_result(0, {
                        "ok": True,
                        "abi": "arm64-v8a",
                        "plugin": {
                            "module": "Emu", "pluginId": "splyra-emu",
                            "version": "0.1.0", "abiVersion": 1,
                            "installed": True, "source": "imported",
                            "path": "/data/user/0/com.kulipai.splyra/files/plugins/arm64-v8a/libsplyra_emu.so",
                        },
                    })
                return "", ""

            with patch.object(splyra, "ensure_device"), \
                 patch.object(splyra, "adb_cmd", side_effect=fake_adb_cmd), \
                 patch.object(splyra, "adb_shell_argv", side_effect=fake_adb_shell):
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_plugin(install_args)
                res = json.loads(buf.getvalue())
                self.assertTrue(res["ok"])
                self.assertEqual(res["plugin"]["module"], "Emu")
                self.assertEqual(adb_calls[0][0], "push")
                self.assertEqual(adb_calls[0][1], so_path)

        # 3) plugin install emu downloads GitHub release asset and verifies SHA-256
        so_bytes = b"\x7fELF" + b"\x01" * 128
        so_sha = hashlib.sha256(so_bytes).hexdigest()
        release_json = json.dumps({
            "tag_name": "v0.1.0",
            "html_url": "https://github.com/splyra-dev/splyra-emu/releases/tag/v0.1.0",
            "assets": [
                {"name": "libsplyra_emu.so", "browser_download_url": "https://example.invalid/libsplyra_emu.so"},
                {"name": "SHA256SUMS.txt", "browser_download_url": "https://example.invalid/SHA256SUMS.txt"},
            ],
        }).encode("utf-8")

        def fake_http(url, timeout=15.0, headers=None):
            if "api.github.com/repos/splyra-dev/splyra-emu/releases/latest" in url:
                return release_json
            if url.endswith("/SHA256SUMS.txt"):
                return f"{so_sha}  libsplyra_emu.so\n".encode("utf-8")
            if url.endswith("/libsplyra_emu.so"):
                return so_bytes
            raise AssertionError(f"Unexpected URL: {url}")

        emu_args = argparse.Namespace(plugin_command="install", target="emu", version=None, repo=None, timeout=30.0, json=True)
        with patch.object(splyra, "ensure_device"), \
             patch.object(splyra, "_http_get_bytes", side_effect=fake_http), \
             patch.object(splyra, "adb_cmd", return_value=("pushed", "")), \
             patch.object(splyra, "adb_shell_argv", side_effect=lambda *a, **kw: b64_result(0, {
                 "ok": True,
                 "plugin": {"module": "Emu", "pluginId": "splyra-emu", "version": "0.1.0", "abiVersion": 1, "installed": True},
             }) if a[:2] == ("am", "broadcast") else ("", "")):
            buf = io.StringIO()
            with redirect_stdout(buf):
                splyra.cmd_plugin(emu_args)
            res = json.loads(buf.getvalue())
            self.assertEqual(res["download"]["tag"], "v0.1.0")
            self.assertEqual(res["download"]["sha256"], so_sha)

        # 4) plugin remove emu
        rm_args = argparse.Namespace(plugin_command="remove", name="emu", timeout=15.0, json=True)
        with patch.object(splyra, "ensure_device"), \
             patch.object(splyra, "adb_shell_argv", return_value=b64_result(0, {
                 "ok": True,
                 "removed": {"module": "Emu", "pluginId": "splyra-emu", "installed": False},
             })):
            buf = io.StringIO()
            with redirect_stdout(buf):
                splyra.cmd_plugin(rm_args)
            res = json.loads(buf.getvalue())
            self.assertTrue(res["ok"])
            self.assertEqual(res["removed"]["module"], "Emu")

    def test_proguard_keeps_kpm_jni_bridge_methods(self):
        repo_root = pathlib.Path(__file__).resolve().parents[1]
        rules = (repo_root / "app/proguard-rules.pro").read_text(encoding="utf-8")
        self.assertIn("com.kulipai.splyra.runtime.KpmBridgeController", rules)
        self.assertIn("nativeBridgeFindPids", rules)
        self.assertIn("nativeBridgeReadProcMaps", rules)
        self.assertIn("nativeBridgeListTids", rules)
        self.assertIn("com.kulipai.splyra.runtime.HostSandboxNative", rules)

    def test_kpm_cli_status_attach_eval_run_detach(self):
        import base64

        def b64_bundle(code, payload_obj):
            raw = json.dumps(payload_obj, ensure_ascii=False).encode("utf-8") if isinstance(payload_obj, dict) else str(payload_obj).encode("utf-8")
            b64 = base64.b64encode(raw).decode("ascii")
            return f"Result: Bundle[{{code={code}, data=B64:{b64}}}]", ""

        def b64_broadcast(code, payload_obj):
            raw = json.dumps(payload_obj, ensure_ascii=False).encode("utf-8") if isinstance(payload_obj, dict) else str(payload_obj).encode("utf-8")
            b64 = base64.b64encode(raw).decode("ascii")
            return f'Broadcast completed: result={code}, data="B64:{b64}"', ""

        try:
            # 1) status --json via ContentProvider call("kpm", "status")
            status_args = argparse.Namespace(kpm_command="status", timeout=15.0, json=True)
            with patch.object(splyra, "ensure_device"), \
                 patch.object(splyra, "adb_shell_argv", return_value=b64_bundle(0, {
                     "ok": True,
                     "rootAvailable": True,
                     "kpmLoaded": True,
                     "kpmVersion": "0.9.0",
                     "proxySupported": True,
                     "controllerUid": 10333,
                     "controllerPid": 2048,
                     "activeSession": None,
                 })) as mock_status:
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_kpm(status_args)
                res = json.loads(buf.getvalue())
                self.assertTrue(res["proxySupported"])
                self.assertEqual(res["kpmVersion"], "0.9.0")
                self.assertEqual(mock_status.call_args[0][:6], ("content", "call", "--uri", "content://com.kulipai.splyra.cli", "--method", "kpm"))

            # 2) attach --launch (resolves partial package purely from installed packages without scope)
            attach_args = argparse.Namespace(kpm_command="attach", package="demo", launch=True, timeout=20.0, json=True)
            captured_calls = []

            def fake_attach_adb(*a, **kw):
                captured_calls.append(a)
                return b64_bundle(0, {"ok": True, "package": "com.example.demo", "uid": 10510, "pid": 9999})

            with patch.object(splyra, "ensure_device"), \
                 patch.object(splyra, "get_scope_packages", side_effect=AssertionError("kpm mode must not query scope")), \
                 patch.object(splyra, "get_installed_packages", return_value=["com.example.demo"]), \
                 patch.object(splyra, "adb_shell_argv", side_effect=fake_attach_adb):
                splyra._PKG_RESOLVE_CACHE.pop("demo", None)
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_kpm(attach_args)
                res = json.loads(buf.getvalue())
                self.assertEqual(res["package"], "com.example.demo")
                self.assertIn("launch:s:1", captured_calls[0])

            # 3) eval inline code uses code_b64 in content call, and falls back cleanly on Result: null
            eval_inline_args = argparse.Namespace(
                kpm_command="eval", package="com.example.demo", code="return Kernel.ping()",
                file=None, launch=False, reset=False, timeout=15.0, json=True,
            )
            with patch.object(splyra, "ensure_device"), \
                 patch.object(splyra, "adb_shell_argv", return_value=b64_bundle(0, "splyra-bridge 0.9.0")) as mock_shell:
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_kpm(eval_inline_args)
                res = json.loads(buf.getvalue())
                self.assertTrue(res["ok"])
                self.assertIn("splyra-bridge", res["result"])
                self.assertTrue(any(str(a).startswith("code_b64:s:") for a in mock_shell.call_args[0]))

            # fallback path when old APK returns "Result: null"
            fallback_calls = []

            def fake_fallback(*a, **kw):
                fallback_calls.append(a)
                if a[:2] == ("content", "call"):
                    return "Result: null", ""
                return b64_broadcast(0, "FALLBACK_OK")

            with patch.object(splyra, "ensure_device"), \
                 patch.object(splyra, "adb_shell_argv", side_effect=fake_fallback):
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_kpm(eval_inline_args)
                res = json.loads(buf.getvalue())
                self.assertTrue(res["ok"])
                self.assertEqual(res["result"], "FALLBACK_OK")
                self.assertEqual(fallback_calls[1][:2], ("am", "broadcast"))

            # empty frozen broadcast result=0 without data must fail (not return ok=True)
            ok_empty, _, matched_empty = None, None, None
            with patch.object(splyra, "adb_shell_argv", return_value=("Broadcast completed: result=0", "")):
                ok_empty, _, matched_empty = splyra._decode_splyra_broadcast("com.kulipai.splyra.ACTION_KPM", [("op", "status")])
            self.assertFalse(ok_empty)
            self.assertFalse(matched_empty)

            # 4) eval large file (>16 KiB) stages via adb push + stage_path and cleans up
            with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8") as tf:
                tf.write("-- " + ("A" * 20000) + "\nreturn 'LARGE_KPM_OK'\n")
                big_path = tf.name
            try:
                eval_file_args = argparse.Namespace(
                    kpm_command="eval", package="com.example.demo", code=None,
                    file=big_path, launch=False, reset=True, timeout=15.0, json=True,
                )
                shell_cmds = []

                def fake_large_shell(*a, **kw):
                    shell_cmds.append(a)
                    if a[:2] == ("content", "call"):
                        return b64_bundle(0, "LARGE_KPM_OK")
                    return "", ""

                with patch.object(splyra, "ensure_device"), \
                     patch.object(splyra, "adb_cmd", return_value=("pushed", "")) as mock_push, \
                     patch.object(splyra, "adb_shell_argv", side_effect=fake_large_shell):
                    buf = io.StringIO()
                    with redirect_stdout(buf):
                        splyra.cmd_kpm(eval_file_args)
                    res = json.loads(buf.getvalue())
                    self.assertEqual(res["result"], "LARGE_KPM_OK")
                    self.assertTrue(mock_push.called)
                    call_cmd = next(c for c in shell_cmds if c[:2] == ("content", "call"))
                    self.assertTrue(any(str(x).startswith("stage_path:s:") for x in call_cmd))
                    self.assertIn("reset:s:1", call_cmd)
                    self.assertTrue(any(c[:2] == ("rm", "-f") for c in shell_cmds))

                # 5) run defaults launch=1 unless --no-launch
                run_args = argparse.Namespace(
                    kpm_command="run", package="com.example.demo", code=None,
                    script=big_path, file=None, no_launch=False, reset=False, timeout=15.0, json=False,
                )
                run_cmds = []

                def fake_run_shell(*a, **kw):
                    run_cmds.append(a)
                    if a[:2] == ("content", "call"):
                        return b64_bundle(0, "OK")
                    return "", ""

                with patch.object(splyra, "ensure_device"), \
                     patch.object(splyra, "adb_cmd", return_value=("pushed", "")), \
                     patch.object(splyra, "adb_shell_argv", side_effect=fake_run_shell), \
                     redirect_stdout(io.StringIO()):
                    splyra.cmd_kpm(run_args)
                call_cmd = next(c for c in run_cmds if c[:2] == ("content", "call"))
                self.assertIn("launch:s:1", call_cmd)
            finally:
                if os.path.exists(big_path):
                    os.unlink(big_path)

            # 6) detach --json
            detach_args = argparse.Namespace(kpm_command="detach", package="com.example.demo", timeout=15.0, json=True)
            with patch.object(splyra, "ensure_device"), \
                 patch.object(splyra, "adb_shell_argv", return_value=b64_bundle(0, {"ok": True, "message": "Detached proxy session"})):
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_kpm(detach_args)
                res = json.loads(buf.getvalue())
                self.assertTrue(res["ok"])
        finally:
            splyra.set_json_mode(False)

    def test_scripts_multiproject_summary_and_provider_merge(self):
        remote_files = [
            {"name": "splyra_idx_com.example.app.json", "size": 120},
            {"name": "splyra_pcode_com.example.app__mod-a.sly", "size": 1024},
            {"name": "splyra_pres_com.example.app__mod-a.sly", "size": 512},
            {"name": "splyra_com.example.legacy.lua", "size": 64},
            {"name": "splyra_kp_token_com.example.app", "size": 64},
            {"name": "splyra_config.json", "size": 32},
        ]
        media_deps = [
            {
                "package": "com.example.app",
                "slot": "mod-a",
                "project_id": "mod-a-id",
                "project_name": "Mod Alpha",
                "project_version": "1.0.0",
                "paused": True,
                "is_bundle": True,
                "has_res_bundle": True,
                "files": [{"name": "pcode_mod-a.sly", "size": 1024}],
                "total_bytes": 1024,
            }
        ]
        summary = splyra.build_deployment_summary(remote_files, media_deps)
        self.assertEqual(len(summary), 2)
        legacy = next(s for s in summary if s["package"] == "com.example.legacy")
        self.assertIsNone(legacy["slot"])
        proj = next(s for s in summary if s["package"] == "com.example.app")
        self.assertEqual(proj["slot"], "mod-a")
        self.assertEqual(proj["project_name"], "Mod Alpha")
        self.assertTrue(proj["paused"])
        self.assertEqual(proj["channels"], ["RemoteFile", "Android/media"])
        self.assertEqual(proj["total_bytes"], 2560)

        merged = splyra.merge_app_and_media_deployments(
            [
                {
                    "package": "com.example.app",
                    "default": False,
                    "slot": "mod-a",
                    "projectId": "mod-a-id",
                    "projectName": "Mod Alpha",
                    "isBundle": True,
                    "paused": False,
                    "channels": ["RemoteFile"],
                    "remoteFiles": ["splyra_pcode_com.example.app__mod-a.sly"],
                    "mediaFiles": [],
                    "totalBytes": 1024,
                }
            ],
            media_deps,
        )
        self.assertEqual(len(merged), 1)
        self.assertEqual(merged[0]["channels"], ["RemoteFile", "Android/media"])
        self.assertTrue(merged[0]["paused"])
        self.assertEqual(merged[0]["total_bytes"], 2048)

    def test_scripts_provider_commands_and_slot_filtering(self):
        import base64

        def b64_bundle(code, obj):
            raw = json.dumps(obj) if isinstance(obj, (dict, list)) else str(obj)
            b64 = base64.b64encode(raw.encode("utf-8")).decode("ascii")
            return f"Result: Bundle[{{code={code}, data=B64:{b64}}}]", ""

        try:
            list_args = argparse.Namespace(
                scripts_action="list", package=None, slot=None, target=None,
                media=False, all=False, json=True,
            )
            payload = {
                "ok": True,
                "hasRemote": True,
                "deployments": [
                    {
                        "package": "com.example.app",
                        "default": False,
                        "slot": "my-mod",
                        "projectId": "my-mod",
                        "projectName": "My Mod",
                        "isBundle": True,
                        "paused": False,
                        "channels": ["RemoteFile"],
                        "remoteFiles": ["splyra_pcode_com.example.app__my-mod.sly"],
                        "mediaFiles": [],
                        "totalBytes": 2048,
                    }
                ],
            }
            with patch.object(splyra, "list_media_deployments", return_value=([], None)), \
                 patch.object(splyra, "adb_shell_argv", return_value=b64_bundle(0, payload)):
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_scripts(list_args)
                out = json.loads(buf.getvalue())
                self.assertEqual(out["source"], "provider")
                self.assertEqual(out["deployments"][0]["slot"], "my-mod")
                self.assertEqual(out["deployments"][0]["project_name"], "My Mod")

            pause_args = argparse.Namespace(
                scripts_action="pause", package="com.example.app", slot="my-mod",
                target=None, media=False, all=False, json=True,
            )
            seen_cmds = []

            def fake_pause(*a, **kw):
                seen_cmds.append(a)
                return b64_bundle(0, {"ok": True, "affected": 1})

            with patch.object(splyra, "resolve_package", return_value="com.example.app"), \
                 patch.object(splyra, "adb_shell_argv", side_effect=fake_pause):
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_scripts(pause_args)
                out = json.loads(buf.getvalue())
                self.assertTrue(out["ok"])
                self.assertEqual(out["slot"], "my-mod")
                self.assertIn("slot:s:my-mod", seen_cmds[0])
        finally:
            splyra.set_json_mode(False)

    def test_projects_cli_end_to_end_mocked(self):
        import base64

        def b64_bundle(code, obj):
            raw = json.dumps(obj) if isinstance(obj, (dict, list)) else str(obj)
            b64 = base64.b64encode(raw.encode("utf-8")).decode("ascii")
            return f"Result: Bundle[{{code={code}, data=B64:{b64}}}]", ""

        try:
            # 1) list --json
            list_args = argparse.Namespace(projects_action="list", json=True)
            list_resp = {
                "ok": True,
                "count": 1,
                "projects": [
                    {
                        "id": "demo-mod",
                        "name": "Demo Mod",
                        "version": "1.0.0",
                        "mode": "sandbox",
                        "package": "",
                        "fileCount": 3,
                        "deployed": False,
                        "deployedPaused": False,
                    }
                ],
            }
            with patch.object(splyra, "adb_shell_argv", return_value=b64_bundle(0, list_resp)):
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_projects(list_args)
                res = json.loads(buf.getvalue())
                self.assertEqual(res["count"], 1)
                self.assertEqual(res["projects"][0]["id"], "demo-mod")

            # 2) read / write / pull / push
            read_args = argparse.Namespace(projects_action="read", project_ref="demo-mod", rel_path="src/main.lua", json=True)
            with patch.object(splyra, "_stream_read_provider", return_value=(b"print('hi')\n", None)):
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_projects(read_args)
                res = json.loads(buf.getvalue())
                self.assertEqual(res["content"], "print('hi')\n")

            write_args = argparse.Namespace(
                projects_action="write", project_ref="demo-mod", rel_path="src/main.lua",
                code="print('updated')\n", src=None, json=True,
            )
            with patch.object(splyra, "_stream_write_provider", return_value=(True, None)) as mock_write:
                buf = io.StringIO()
                with redirect_stdout(buf):
                    splyra.cmd_projects(write_args)
                res = json.loads(buf.getvalue())
                self.assertTrue(res["ok"])
                self.assertIn("src%2Fmain.lua", mock_write.call_args[0][0])

            with tempfile.TemporaryDirectory() as tmpd:
                zip_buf = io.BytesIO()
                with zipfile.ZipFile(zip_buf, "w", compression=zipfile.ZIP_STORED) as zf:
                    zf.writestr("splyra.json", json.dumps({"name": "Demo Mod", "version": "1.0.0"}))
                    zf.writestr("src/main.lua", "print('pulled')\n")
                pull_dir = os.path.join(tmpd, "pulled")
                pull_args = argparse.Namespace(projects_action="pull", project_ref="demo-mod", rel_path=pull_dir, force=True, json=True)
                with patch.object(splyra, "_stream_read_provider", return_value=(zip_buf.getvalue(), None)):
                    buf = io.StringIO()
                    with redirect_stdout(buf):
                        splyra.cmd_projects(pull_args)
                with open(os.path.join(pull_dir, "src", "main.lua"), "r", encoding="utf-8") as fp:
                    self.assertEqual(fp.read(), "print('pulled')\n")

                push_args = argparse.Namespace(
                    projects_action="push", project_ref=pull_dir, id="demo-mod",
                    name=None, package=None, mode=None, json=True,
                )
                import_resp = {"ok": True, "project": {"id": "demo-mod", "name": "Demo Mod", "fileCount": 2}}
                with patch.object(splyra, "_stream_write_provider", return_value=(True, None)), \
                     patch.object(splyra, "adb_shell_argv", return_value=b64_bundle(0, import_resp)):
                    buf = io.StringIO()
                    with redirect_stdout(buf):
                        splyra.cmd_projects(push_args)
                    res = json.loads(buf.getvalue())
                    self.assertTrue(res["ok"])
                    self.assertEqual(res["project"]["id"], "demo-mod")
        finally:
            splyra.set_json_mode(False)


if __name__ == "__main__":
    unittest.main(verbosity=2)
