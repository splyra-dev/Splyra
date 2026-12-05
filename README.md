<div align="center">

# Splyra

**High-performance Android dynamic instrumentation, interactive reverse engineering & standalone Xposed module packaging framework powered by Zig + LuaJIT + LibXposed API 102**

One Lua codebase for both **Frida-like interactive REPL / hot injection** and **zero-Gradle instant packaging into standalone Xposed APKs**.

**English** · [简体中文](README_zh.md)

[![License: GPL-3.0 + Exception](https://img.shields.io/badge/Engine%20License-GPL--3.0%20%2B%20Exception-blue.svg)](LICENSE-EXCEPTION.md)
[![CLI License: MIT](https://img.shields.io/badge/CLI%20%26%20Stubs-MIT-green.svg)](LICENSE)
[![Android](https://img.shields.io/badge/Android-8.0%20--%2016%20(API%2026--37)-3DDC84.svg)](app/build.gradle.kts)
[![LibXposed](https://img.shields.io/badge/LibXposed-API%20101%2F102-8A2BE2.svg)](https://github.com/libxposed)
[![Website](https://img.shields.io/badge/Website-splyra.kulipai.top-ff6b9d.svg)](https://splyra.kulipai.top)
[![Telegram](https://img.shields.io/badge/Telegram-%40Splyra-26A5E4.svg)](https://t.me/Splyra)

[API Reference](doc/api.md) · [One-Page Cheatsheet](doc/splyra-hook/references/cheatsheet.md) · [AI Agent Skill](doc/splyra-hook/SKILL.md) · [Release Guide](doc/RELEASING.md)

</div>

---

## Key Features

- **Dual-Core Native Runtime (`libsplyra.so`)**: Written in pure **Zig** with embedded **LuaJIT**, supporting Android 8.0–16 (API 26–37) and **Android 15/16 16KB page sizes**.
- **Native + Java + IL2CPP + DexKit All-in-One**:
  - `Native`: ELF/symbol resolution, inline hook, register-level `Native.attach`, GOT hook, memory scan/patch, `Native.hookRegisterNatives`.
  - `Java`: Built on **LibXposed API 101/102** — call `Java.use(...)` directly inside `onPackageReady` without boilerplate `Java.perform`, with fuzzy search, `deoptimize`, and dynamic proxies.
  - `Il2Cpp`: Unity IL2CPP runtime introspection (`assemblies`, `class`, `choose`, `dumpCs`, method patching & tracing).
  - `Dex` (`Java.dex`): Powered by **DexKit 2.3.0** with strict lazy loading, version-aware disk cache (`Dex.cached` — zero `.so` load on warm cache hit), Smali disassembly, and cross-references.
- **Zero-Permission Overlay & Hybrid Module Settings (`Ui`)**:
  - `Ui.Overlay`: Host `DecorView`-backed floating panel (`BALL` / `MINI` / `EXPANDED`), reactive `Ui.state`, focus shield, and double-tap volume reload rescue.
  - `Ui.Page`: Displays native activation status & scope with **zero LuaJIT startup cost** when no `src/page.lua` is supplied, or renders custom Lua UI synced to target processes via `RemotePreferences`.
- **Full-Featured Android Client App**:
  - Built with **Jetpack Compose + Miuix**, **Kyant Backdrop/Shapes** (liquid glass bottom bar & floating menus), **Sora Editor** (TextMate highlighting + Lua stubs autocomplete), **AboutLibraries**, and an interactive **Contributor Wall**.
  - Includes a **Local | Deployed** workspace to inspect active persistent scripts in `RemoteFile` / `Android/media`, **soft-pause** auto-injection with one tap while keeping cached `.sly` bundles, or clean deployments cleanly.

---

## App Screenshots

<div align="center">
<table>
  <tr>
    <td align="center"><img src="doc/assets/screenshots/home.jpg" width="240" alt="Home Dashboard"/><br/><sub><b>Home</b> · Activation, Scope &amp; Delivery Channels</sub></td>
    <td align="center"><img src="doc/assets/screenshots/projects.jpg" width="240" alt="Projects & Deployments"/><br/><sub><b>Projects</b> · Local Projects &amp; Persistent Deployments</sub></td>
    <td align="center"><img src="doc/assets/screenshots/editor.jpg" width="240" alt="Sora Lua IDE"/><br/><sub><b>Lua IDE</b> · Sora Editor, TextMate &amp; Quick Symbols</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="doc/assets/screenshots/logs.jpg" width="240" alt="Session Logs"/><br/><sub><b>Logs</b> · Persistent Session Logs &amp; App Filters</sub></td>
    <td align="center"><img src="doc/assets/screenshots/log_viewer.jpg" width="240" alt="Log Viewer"/><br/><sub><b>Log Viewer</b> · Level Filters &amp; Stack Traces</sub></td>
    <td align="center"><img src="doc/assets/screenshots/settings.jpg" width="240" alt="Settings"/><br/><sub><b>Settings</b> · Bilingual i18n, Theme &amp; Storage Mode</sub></td>
  </tr>
</table>
</div>

---

## CLI Highlights (`./splyra`)

The single-file Python toolchain [splyra](splyra) (zero third-party pip dependencies) pairs with the device module to cover development, hot debugging, deployment control, and standalone APK production:

| Feature | Command | Highlights |
| :--- | :--- | :--- |
| **Smart `-p` Matching** | `./splyra -p notes -s hook.lua` | Resolves short keywords (`notes` → `com.miui.notes`) across LSPosed scope & installed packages |
| **3-Tier Delivery + Hash Skip** | `./splyra -P ./my-mod [-b]` | Auto-cascades `RemoteFile` → `Android/media/<pkg>/.splyra` → `/data/local/tmp`; skips unchanged `res.sly` via SHA-256 |
| **Deployment & Soft-Pause** | `./splyra scripts [list\|pause\|resume\|rm\|clear]` | Unified management across `RemoteFile` & `Android/media`; soft-pause skips auto-run without deleting cached `.sly` |
| **Stealth IPC REPL & JSON Eval** | `./splyra repl -p <pkg>` / `eval --json` | Connects via per-process abstract Unix socket `@splyra_ipc_<proc>`; `eval` has a 200M-instruction loop watchdog |
| **Zero-Gradle Standalone APK** | `./splyra build ./my-mod [--debug-sign --install]` | Rewrites `:stub` AXML/manifest, auto-trims `libdexkit.so` if `Dex` is unused, 16KB-aligns & signs APK in seconds |
| **On-device APK builder** | App → Projects → **Build standalone APK** | Downloads the latest `:stub` template from GitHub Releases (SHA-256 verified) or imports a local one; on-device `apksig` v1/v2/v3 signing with a persistent self-signed key; install / share / save the result |
| **Diagnostics & Session Logs** | `./splyra doctor -p <pkg>` / `logs show\|pull\|clean` | Verifies adb/luajit/root/LSPosed/ABI/IPC health and pulls persisted `.log` session files |
| **Update & Clean Uninstall** | `./splyra update [--apply] [--stub] [--app]` / `uninstall` | Checks GitHub releases across channels, verifies SHA-256 self-update / stub fetch / ADB phone App upgrade, or cleans `~/.splyra` cache |
| **IDE & AI Agent Ready** | `./splyra init my-mod` / [SKILL.md](doc/splyra-hook/SKILL.md) | Generates `.luarc.json` + full `lua-stubs/` completions and ships a self-contained AI agent skill package |

```bash
# Typical CLI workflow: inspect -> scaffold -> push bundle -> live eval -> ship standalone APK
# (On Windows PowerShell/CMD, use `.\splyra ...` via splyra.bat or download `splyra-windows-x64.exe`)
./splyra doctor -p com.example.target
./splyra init my-mod --template dex -p com.example.target
./splyra -P ./my-mod -b                                        # Compile to .luac (auto 32/64-bit) & push .sly
./splyra eval --json -p com.example.target "return Sys.abi(), Sys.pid()"
./splyra scripts pause -p com.example.target                   # Soft-pause persistent hook (keeps cache)
./splyra build ./my-mod --debug-sign --install                 # Build standalone Xposed APK without Gradle
```

Full documentation of all 17 CLI subcommands & Lua modules: [doc/api.md](doc/api.md).

---

## Quick Start

1. **Install & Activate**: Install a signed Splyra APK, enable it in LSPosed, and check your target app(s) in scope.
2. **Deliver Scripts**:
   - **On-device**: Open **Projects** → create from a template (`Basic`, `Ui`, `Dex`, `Il2Cpp`) → edit in **Sora IDE** → tap **Run** (writes to `RemoteFile`, or rootless `Android/media` via SAF).
   - **From PC**: Run `./splyra -p <pkg> -s hook.lua` or `./splyra -P ./project` and follow persistent logs via `./splyra logs show -p <pkg>`.
3. **Pause or Clean Anytime**: Toggle the switch in **Projects → Deployed**, or run `./splyra scripts pause -p <pkg>` / `./splyra scripts clear --all`.

---

## Repository Structure

| Path | Description |
| :--- | :--- |
| `app/` | Main Android module: Jetpack Compose client UI (`app/src/main/java/.../ui/`) + Zig & LuaJIT native engine (`app/src/main/native/`) |
| `stub/` | Minimal host stub APK repackaged by `./splyra build` into standalone Xposed modules |
| `splyra` / `splyra.bat` | Zero-dependency Python 3 CLI + Windows launcher (packaging, 3-tier delivery, soft-pause, REPL, `eval`, standalone APK builder) |
| `lua-stubs/` | Full LuaLS type definitions for VS Code / Neovim / IDEA / in-app Sora autocomplete |
| `examples/` | Reference hooks and probe scripts covering `Java`, `Native`, `Il2Cpp`, `Dex`, and `Ui` |
| `scripts/` | Build & contributor automation ([sync_contributors.py](scripts/sync_contributors.py), [manual_contributors.json](scripts/manual_contributors.json)) |
| `tests/` | Unit & packaging regression suite (`python3 tests/test_splyra_cli.py`) |
| `doc/` | Complete API manual ([api.md](doc/api.md)), release guide ([RELEASING.md](doc/RELEASING.md)), and AI Skill ([splyra-hook/](doc/splyra-hook/)) |

---

## Build from Source

Prerequisites: **JDK 21+**, **Android SDK** (NDK r28+ & build-tools), **Zig (0.17+)**, and prebuilt LuaJIT static libraries. The native build pulls in [cross](https://github.com/xingluo233/cross-zig) through the Zig package manager to locate the NDK sysroot and clang runtime on Windows / Linux / macOS alike (`zig fetch` runs automatically on the first build).

```bash
# 1. Cross-compile LuaJIT static libraries for all 4 ABIs (requires ANDROID_NDK_HOME or ANDROID_HOME)
bash app/src/main/native/tool/build_luajit.sh all                                      # Linux / macOS
powershell -ExecutionPolicy Bypass -File app/src/main/native/tool/build_luajit.ps1 all # Windows

# 2. Build debug APK & standalone stub shell
./gradlew :app:assembleDebug :stub:buildStub

# 3. Optional: refresh GitHub & manual contributors (supports GITHUB_TOKEN + scripts/manual_contributors.json)
./gradlew :app:refreshContributors

# 4. Build release APK / Stub / LuaLS stubs / AI Skill (requires keystore.properties)
cp keystore.properties.example keystore.properties
./gradlew release buildStub packageLuaStubs packageSkill

# 5. Run CLI & packaging regression tests
python3 tests/test_splyra_cli.py
```

Non-code contributors (QA testers, bug reporters, community helpers) can be added to [scripts/manual_contributors.json](scripts/manual_contributors.json) and synced into the in-app **About → Contributors** wall with `python3 scripts/sync_contributors.py --git-fallback` or `./gradlew :app:refreshContributors`. See [doc/RELEASING.md](doc/RELEASING.md) for signing and CI tag workflows.

---

## License & Exception

- **Engine Core & Module App (`app/`, `stub/`)**: Licensed under **GNU GPL-3.0** ([LICENSE](LICENSE)).
- **Scripts & Standalone Packaging Exception (GPL-3.0 Section 7)**: User-written Lua scripts, `.luac` bytecode, `.sly` bundles, and standalone Xposed APKs packaged via `./splyra build` without modifying Splyra's core engine are **exempt from GPL copyleft propagation** and may be distributed under any license or kept closed-source ([LICENSE-EXCEPTION.md](LICENSE-EXCEPTION.md)).
- **Toolchain & Examples (`splyra` CLI, `lua-stubs/`, `examples/`)**: Licensed under the **MIT License**.
- **Third-Party Notices**: LibXposed (`Apache-2.0`), LuaJIT (`MIT`), DexKit (`LGPL-3.0`), Miuix / Kyant / AboutLibraries / Duck-Detector-Refactoring (`Apache-2.0`), Sora Editor (`LGPL-2.1`), JetBrains Mono (`OFL-1.1`), Devicon (`MIT`) — see [NOTICE](NOTICE).

---

## Disclaimer

This project is intended strictly for **authorized security research, reverse-engineering education, and legitimate Android development**. Do not use Splyra for unauthorized cracking, malicious injection, or any activity that violates applicable laws or terms of service. All responsibility for use rests solely with the user.
