<div align="center">

# Splyra

**基于 Zig + LuaJIT + LibXposed API 102 的高性能 Android 动态插桩、交互式逆向调试与独立 Xposed 模块打包框架**

一份 Lua 代码库，同时覆盖 **类 Frida 交互式 REPL / 热注入调试** 与 **免 Gradle 秒级打包为独立 Xposed 模块 APK**。

[English](README.md) · **简体中文**

[![License: GPL-3.0 + Exception](https://img.shields.io/badge/Engine%20License-GPL--3.0%20%2B%20Exception-blue.svg)](LICENSE-EXCEPTION.md)
[![CLI License: MIT](https://img.shields.io/badge/CLI%20%26%20Stubs-MIT-green.svg)](LICENSE)
[![Android](https://img.shields.io/badge/Android-8.0%20--%2016%20(API%2026--37)-3DDC84.svg)](app/build.gradle.kts)
[![LibXposed](https://img.shields.io/badge/LibXposed-API%20101%2F102-8A2BE2.svg)](https://github.com/libxposed)
[![Website](https://img.shields.io/badge/Website-splyra.kulipai.top-ff6b9d.svg)](https://splyra.kulipai.top)
[![Telegram](https://img.shields.io/badge/Telegram-%40Splyra-26A5E4.svg)](https://t.me/Splyra)

[完整 API 手册](doc/api.md) · [一页速查](doc/splyra-hook/references/cheatsheet.md) · [AI Agent Skill](doc/splyra-hook/SKILL.md) · [发版与签名指南](doc/RELEASING.md)

</div>

---

## 核心特性

- **双核零开销运行时 (`libsplyra.so`)**：纯 **Zig** 编写的原生引擎 + 内嵌 **LuaJIT**，支持 Android 8.0–16（API 26–37）与 Android 15/16 **16KB 页对齐**。
- **Native / Java / IL2CPP / DexKit 四位一体**：
  - `Native`：ELF/符号解析、Inline Hook、寄存器级 `Native.attach`、GOT Hook、内存扫描与 Patch、`Native.hookRegisterNatives`。
  - `Java`：基于 **LibXposed API 101/102**，`onPackageReady` 内直接 `Java.use(...)` 无需繁琐 `Java.perform`，支持模糊检索、反内联 `deoptimize` 与动态代理。
  - `Il2Cpp`：Unity IL2CPP 运行时自省、`assemblies` / `class` / `choose` / `dumpCs` / 方法补丁与追踪。
  - `Dex`（`Java.dex`）：集成 **DexKit 2.3.0**，严格惰性加载、`Dex.cached` 版本感知磁盘缓存（命中零扫盘、不加载 `.so`）、Smali 反汇编与交叉引用。
- **零权限原生悬浮窗 + 独立模块混合设置页 (`Ui`)**：
  - `Ui.Overlay`：基于宿主 `DecorView` 的零权限三态悬浮窗（`BALL` / `MINI` / `EXPANDED`），支持响应式 `Ui.state`、抗焦点盾、双击音量键急救重载。
  - `Ui.Page`：未提供 `src/page.lua` 时纯原生展示激活状态与作用域（**零 LuaJIT 启动开销**）；提供 `src/page.lua` 时按需渲染 Lua 界面并通过 `RemotePreferences` 与目标进程同步配置。
- **高颜值多语言手机端工作台（内置 Lua IDE 与持久化面板）**：
  - 基于 **Jetpack Compose + Miuix**、**Kyant Backdrop/Shapes**（液态玻璃底栏与悬浮菜单）、**Sora Editor**（TextMate 高亮与 `lua-stubs` 智能补全）、**AboutLibraries** 与可交互 **贡献者地图墙** 构建。
  - 支持 **本地项目 | 已部署** 双视图管理：一键软暂停 / 恢复 `RemoteFile` 与 `Android/media` 中的持久化注入（保留缓存不删文件），或彻底清理已部署产物。

---

## 应用界面预览

<div align="center">
<table>
  <tr>
    <td align="center"><img src="doc/assets/screenshots/home.jpg" width="240" alt="首页状态看板"/><br/><sub><b>主页</b> · 激活状态、作用域与存储通道</sub></td>
    <td align="center"><img src="doc/assets/screenshots/projects.jpg" width="240" alt="项目与已部署管理"/><br/><sub><b>项目</b> · 本地工程与持久化状态（运行/暂停）</sub></td>
    <td align="center"><img src="doc/assets/screenshots/editor.jpg" width="240" alt="内置 Sora Lua IDE"/><br/><sub><b>编辑器</b> · Sora IDE、语法高亮与快捷符号栏</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="doc/assets/screenshots/logs.jpg" width="240" alt="持久化会话日志列表"/><br/><sub><b>日志列表</b> · 多应用会话日志过滤与检索</sub></td>
    <td align="center"><img src="doc/assets/screenshots/log_viewer.jpg" width="240" alt="日志查看器"/><br/><sub><b>日志详情</b> · 级别过滤与高亮错误栈追踪</sub></td>
    <td align="center"><img src="doc/assets/screenshots/settings.jpg" width="240" alt="设置与多语言"/><br/><sub><b>设置</b> · 中英双语切换、动态取色与备份恢复</sub></td>
  </tr>
</table>
</div>

---

## CLI 工具特色 (`./splyra`)

单文件 Python CLI [splyra](splyra)（零第三方 pip 依赖）与设备端模块深度联动，覆盖脚手架、热调试、持久化管理与免 Gradle 独立打包全流程：

| 核心能力 | 典型命令 | 特色说明 |
| :--- | :--- | :--- |
| **包名智能匹配 (`-p`)** | `./splyra -p notes -s hook.lua` | 按「精确 → 末段 → 后缀 → 子串」匹配 LSPosed 作用域与已安装应用，`-p notes` 自动命中 `com.miui.notes` |
| **三档推送 + 资源哈希跳过** | `./splyra -P ./my-mod [-b]` | `RemoteFile`（首选）➔ `Android/media`（免 Root 回退）➔ `/data/local/tmp`；按 `res.sha256` 跳过未变更大资源 |
| **持久化管理 & 软暂停** | `./splyra scripts [list\|pause\|resume\|rm\|clear]` | 统一管控双通道持久化脚本；`pause` 保留 `.sly` 与资源缓存仅暂停启动注入，与 App「已部署」页实时同步 |
| **隐蔽 Unix 域 REPL & JSON Eval** | `./splyra repl -p <pkg>` / `eval --json` | 使用按进程隔离的抽象域 Unix 套接字 `@splyra_ipc_<processName>`；`eval` 内置 2 亿条 VM 指令死循环看门狗 |
| **免 Gradle 秒级打包独立 APK** | `./splyra build ./my-mod [--debug-sign --install]` | 自动改写 `:stub` 清单/图标/名称/作用域，未用到 `Dex` 自动裁剪 `libdexkit.so`，16KB 对齐并签名 |
| **手机端应用内打包** | App → 项目 → **打包独立 APK** | 从 GitHub Releases 在线下载最新 `:stub` 模板（SHA-256 校验）或导入本地模板；设备端 `apksig` v1/v2/v3 签名 + 持久化自签证书；产物可直接安装 / 分享 / 另存为 |
| **全链路诊断与持久日志** | `./splyra doctor -p <pkg>` / `logs show\|pull\|clean` | 一键自检 adb/luajit/su/LSPosed/ABI/IPC 链路，拉取或按保留份数清理 `.log` 会话日志 |
| **版本检查与一键卸载** | `./splyra update [--apply] [--stub] [--app]` / `uninstall` | 检查 GitHub 各通道版本并校验 SHA-256 更新 CLI、Stub 缓存或通过 ADB 更新手机 App，或清理 `~/.splyra` 缓存 |
| **LuaLS 补全 + AI Skill 就绪** | `./splyra init my-mod` / [SKILL.md](doc/splyra-hook/SKILL.md) | 自动生成 `.luarc.json` 与 `lua-stubs` 类型提示，内置供 AI 编程助手调用的自包含 Skill 规范 |

```bash
# 典型开发工作流：环境自检 -> 初始化模板 -> 打包字节码推送 -> 热注入调试 -> 打包独立模块 APK
# （Windows 用户可在终端直接用 `.\splyra ...`，或从 GitHub Releases 下载免 Python 的 `splyra-windows-x64.exe`）
./splyra doctor -p com.example.target
./splyra init my-mod --template dex -p com.example.target
./splyra -P ./my-mod -b                                        # 编译 .luac（自动匹配 32/64 位）并推送 .sly
./splyra eval --json -p com.example.target "return Sys.abi(), Sys.pid()"
./splyra scripts pause -p com.example.target                   # 软暂停自启（保留缓存），resume 或重推自动恢复
./splyra build ./my-mod --debug-sign --install                 # 免 Gradle 秒出可独立安装的 Xposed APK
```

完整 17 个子命令与 Lua 运行时 API 详解请参阅 [doc/api.md](doc/api.md)。

---

## 快速上手

1. **安装与激活**：安装已签名的 Splyra APK，在 LSPosed 中启用模块并勾选目标作用域。
2. **开发与注入**：
   - **手机端**：进入 **项目** → 基于模板（基础 / 悬浮窗 / DexKit / IL2CPP）创建工程 → 在 **Sora 编辑器** 编写后一键推送并拉起目标应用。
   - **电脑端**：运行 `./splyra -p <pkg> -s hook.lua` 或 `./splyra -P ./project`，随时通过 `./splyra logs show -p <pkg>` 查看完整会话日志。
3. **暂停或清理**：在 App **项目 → 已部署** 中直接切换软暂停开关，或在终端执行 `./splyra scripts pause -p <pkg>` / `./splyra scripts clear --all`。

---

## 仓库结构

| 路径 | 说明 |
| :--- | :--- |
| `app/` | Splyra 主模块 Android 工程：Compose 客户端界面 (`app/src/main/java/.../ui/`) + Zig & LuaJIT 原生引擎 (`app/src/main/native/`) |
| `stub/` | 供 `./splyra build` 重打包独立模块 APK 使用的极简壳工程 |
| `splyra` / `splyra.bat` | 零第三方依赖单文件 Python 3 CLI 与 Windows 启动器（项目打包、三档推送、软暂停、REPL、`eval`、独立 APK 构建） |
| `lua-stubs/` | 面向 LuaLS（VS Code / Neovim / IDEA）及客户端编辑器的完整类型存根配置 |
| `examples/` | 涵盖 `Java`、`Native`、`Il2Cpp`、`Dex` 与 `Ui` 的示例及探针脚本 |
| `scripts/` | 贡献者自动化脚本（[sync_contributors.py](scripts/sync_contributors.py)、[manual_contributors.json](scripts/manual_contributors.json)） |
| `tests/` | CLI 与打包回归测试套件（`python3 tests/test_splyra_cli.py`） |
| `doc/` | 完整 API 手册（[api.md](doc/api.md)）、发版指南（[RELEASING.md](doc/RELEASING.md)）与 AI Skill（[splyra-hook/](doc/splyra-hook/)） |

---

## 从源码构建

前置依赖：**JDK 21+**、**Android SDK**（含 NDK r28+ 与 build-tools）、**Zig（0.17+）** 以及交叉编译好的 LuaJIT 静态库。原生构建通过 Zig 包管理器引入 [cross](https://github.com/xingluo233/cross-zig) 自动定位 NDK 的 sysroot 与 clang 运行时（Windows / Linux / macOS 通用），首次构建时会自动 `zig fetch` 该依赖。

```bash
# 1. 编译 4 架构 libluajit.a（需设置 ANDROID_NDK_HOME 或 ANDROID_HOME）
bash app/src/main/native/tool/build_luajit.sh all                                      # Linux / macOS
powershell -ExecutionPolicy Bypass -File app/src/main/native/tool/build_luajit.ps1 all # Windows

# 2. 构建调试版 APK 与独立 Stub 壳
./gradlew :app:assembleDebug :stub:buildStub

# 3. 可选：刷新 GitHub 与手动贡献者清单（支持 GITHUB_TOKEN 与 scripts/manual_contributors.json）
./gradlew :app:refreshContributors

# 4. 构建发布版 APK / Stub 壳 / LuaLS 存根包 / AI Skill（release 需配置 keystore.properties）
cp keystore.properties.example keystore.properties
./gradlew release buildStub packageLuaStubs packageSkill

# 5. 运行 CLI 与打包自测
python3 tests/test_splyra_cli.py
```

测试反馈、文档翻译或社区贡献者等未直接提交代码的成员，可写入 [scripts/manual_contributors.json](scripts/manual_contributors.json)，再运行 `python3 scripts/sync_contributors.py --git-fallback` 或 `./gradlew :app:refreshContributors` 自动合并进「关于 → 贡献者」头像墙。详细发版流程见 [doc/RELEASING.md](doc/RELEASING.md)。

---

## 开源协议与豁免声明

- **引擎核心与模块应用（`app/`、`stub/`）**：基于 **GNU GPL-3.0** 开源（见 [LICENSE](LICENSE)）。
- **脚本与独立打包豁免（GPL-3.0 Section 7 Exception）**：使用 Splyra 编写的**用户 Lua 脚本、`.luac` 字节码、`.sly` 项目包，以及未修改核心引擎源码而通过 `splyra build` 封装的独立模块 APK**，均**不受 GPL 传染限制**，作者可自由闭源或选择任意协议分发（完整条款见 [LICENSE-EXCEPTION.md](LICENSE-EXCEPTION.md)）。
- **工具链与示例（`splyra` CLI、`lua-stubs/`、`examples/`）**：基于宽松的 **MIT** 协议授权。
- **第三方依赖声明**：LibXposed (`Apache-2.0`)、LuaJIT (`MIT`)、DexKit (`LGPL-3.0`)、Miuix / Kyant / AboutLibraries / Duck-Detector-Refactoring (`Apache-2.0`)、Sora Editor (`LGPL-2.1`)、JetBrains Mono (`OFL-1.1`)、Devicon (`MIT`) 等归属详见 [NOTICE](NOTICE)。

---

## 免责声明

本项目仅用于**合法的安全研究、授权渗透测试、逆向教学与正向 Android 模块开发**。请勿将本工具用于任何未经授权的软件破解、恶意注入或违反当地法律法规的场景；使用本工具产生的一切后果由使用者自行承担。
