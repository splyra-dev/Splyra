# Splyra

**Zig + LuaJIT + LibXposed API 102** 高性能 Android 动态插桩、交互式逆向调试与独立 Xposed 模块打包框架。

一份 Lua 代码库，同时覆盖 **交互式 REPL / 热注入调试** 与 **免 Gradle 秒级打包为独立 Xposed 模块 APK**。

> GitHub Organization: [`splyra-dev`](https://github.com/splyra-dev) · 完整参考手册: [doc/api.md](doc/api.md) · 一页速查: [doc/splyra-hook/references/cheatsheet.md](doc/splyra-hook/references/cheatsheet.md)

---

## 核心特性

- **双核零开销运行时**：纯 Zig 编写的原生引擎（`libsplyra.so`）+ 内嵌 **LuaJIT**，支持 Android 8.0–16（API 26–37）与 Android 15/16 **16KB 页对齐**。
- **Native / Java / IL2CPP / DexKit 四位一体**：
  - `Native`：ELF/符号解析、Inline Hook、寄存器级 `Native.attach`、GOT Hook、内存扫描与 Patch、`Native.hookRegisterNatives`。
  - `Java`：基于 **LibXposed API 101/102**，`onPackageReady` 直接 `Java.use(...)` 无需 `Java.perform`，支持模糊检索、反内联 `deoptimize` 与动态代理。
  - `Il2Cpp`：Unity IL2CPP 运行时自省、`assemblies` / `class` / `choose` / `dumpCs` / 方法补丁与追踪。
  - `Dex`（`Java.dex`）：集成 **DexKit 2.3.0**，严格惰性加载、`Dex.cached` 版本感知磁盘缓存（命中零扫盘不加载 `.so`）、Smali 反汇编与交叉引用。
- **零权限原生 UI + 独立模块混合设置页**：
  - `Ui.Overlay`：基于宿主 `DecorView` 的零权限三态悬浮窗（`BALL` / `MINI` / `EXPANDED`），支持响应式 `Ui.state`、抗焦点盾、双击音量键急救重载。
  - `Ui.Page`：未提供 `src/page.lua` 时纯原生展示激活状态与作用域（**零 LuaJIT 启动开销**）；提供 `src/page.lua` 时按需启动全屏 UI 引擎并通过本地持久存储 + `RemotePreferences` 与目标进程同步配置。
- **类 Frida 开发工作流 (`splyra` CLI)**：
  - `splyra doctor`、`splyra init`、`splyra -P`、交互式 `splyra repl`、JSON 自动化注入 `splyra eval --json`（内置 2 亿条 VM 指令死循环看门狗）。
  - 三级推送自动切换：`LSPosed RemoteFile`（首选）➔ `Android/media`（免 Root 回退）➔ `/data/local/tmp`。
- **免 Gradle 秒级打包独立模块 (`splyra build`)**：
  - 基于 `:stub` 壳快速改写包名 / 标签 / 图标 / 描述 / 作用域与 `.XposedService` authority，自动按需裁剪 `libdexkit.so`，支持 `--launcher-icon` 桌面图标开关与 `--page` / `--no-page`。
- **内置项目管理与 Lua IDE（手机端 App）**：
  - 多项目工作台：新建 / 导入 / 模板（基础、悬浮窗、DexKit、IL2CPP）起手，一键推送并拉起目标应用。
  - **Sora Editor** 驱动的代码编辑器（TextMate 语法高亮、内置文件树），可在手机上直接编写与调试 Lua 脚本。
  - 日志工作区：按应用 / 会话浏览持久化日志，实时跟随与搜索。
  - 设置、备份与开源许可（AboutLibraries 自动汇总）页面。

---

## 客户端界面

Splyra 主 APK 不只是一个模块容器，同时是一个完整的 Lua 开发环境：

| 页面 | 职责 |
| :--- | :--- |
| 首页 | 模块激活状态、LSPosed 作用域、目标应用快捷启动 |
| 项目 | `splyra.json` 项目管理、模板创建、文件树浏览、推送 |
| 编辑器 | TextMate 高亮的 Lua IDE（Sora Editor），代码编辑与快速调试 |
| 日志 | 持久化会话日志浏览、实时跟随、按关键字过滤 |
| 设置 / 关于 / 许可 | 偏好设置、数据备份、第三方库许可清单 |

界面基于 **Jetpack Compose + Miuix**（MIUI 风格组件）、**Kyant Backdrop / Shapes**（液态玻璃效果）构建，编辑器由 **Sora Editor** 提供。

---

## 快速上手

```bash
# 1. 安装已签名的 Splyra 模块 APK，并在 LSPosed 中启用及勾选目标作用域

# 2. 检查本机与设备连接状态
./splyra doctor -p com.example.target

# 3. 初始化一个带 LuaLS 类型补全的 Splyra 项目
./splyra init my-mod -p com.example.target

# 4. 打包为 .sly 推送并实时查看日志
./splyra -P ./my-mod

# 5. 不重启应用热调试 / 进入 REPL
./splyra eval --json -p com.example.target "return Sys.abi(), Sys.pid()"
./splyra repl -p com.example.target

# 6. 发布为完全独立可安装的 Xposed 模块 APK（无需 Gradle）
./splyra build ./my-mod --debug-sign --install
```

更多示例请见 [examples/](examples/)，完整 API 与 14 个 CLI 子命令说明请查阅 [doc/api.md](doc/api.md)。

---

## 仓库结构

| 路径 | 说明 |
| :--- | :--- |
| `app/` | Splyra 主模块 Android 工程：Compose 客户端界面 (`app/src/main/java/.../ui/`) + Zig & LuaJIT 原生引擎 (`app/src/main/native/`) |
| `stub/` | 供 `./splyra build` 封装独立模块 APK 使用的极简壳工程 |
| `splyra` | 单文件 Python CLI（项目打包、推送、REPL、eval、独立 APK 重打包与签名） |
| `lua-stubs/` | 面向 LuaLS（VS Code / Neovim / IDEA）的完整类型存根配置 |
| `examples/` | 涵盖 Java Hook、Native、IL2CPP、DexKit 与 Ui 的示例与探针脚本 |
| `tests/` | CLI 与打包回归测试 (`python3 tests/test_splyra_cli.py`) |
| `doc/` | 完整中文 API 手册 (`api.md`)、发版指南 (`RELEASING.md`) 与 AI Skill (`splyra-hook/`) |

---

## 从源码构建

前置依赖：JDK 21+、Android SDK（含 NDK r28+ 与 build-tools）、Zig（0.17+）以及交叉编译好的 LuaJIT 静态库。

```bash
# 1. 编译 4 架构 libluajit.a（需要设置 ANDROID_NDK_HOME 或 ANDROID_HOME）
./app/src/main/native/tool/build_luajit.sh all

# 2. 构建调试版 APK
./gradlew :app:assembleDebug

# 3. 构建发布版 APK / Stub 壳 / LuaLS 存根包 / AI Skill（release 需配置 keystore.properties）
cp keystore.properties.example keystore.properties
./gradlew release buildStub packageLuaStubs packageSkill

# 4. 运行 CLI 与打包自测
python3 tests/test_splyra_cli.py
```

详细版本推导规则、签名配置与 GitHub Actions 多前缀 Tag 发布流程见 [doc/RELEASING.md](doc/RELEASING.md)。

---

## 开源协议与豁免声明

- **引擎核心与模块应用（`app/`、`stub/`）**：基于 **GNU GPL-3.0** 开源（见 [LICENSE](LICENSE)）。
- **脚本与独立打包豁免（GPL-3.0 Section 7 Exception）**：使用 Splyra 编写的**用户 Lua 脚本、`.luac` 字节码、`.sly` 项目包，以及未修改核心引擎源码而通过 `splyra build` 封装的独立模块 APK**，均**不受 GPL 传染限制**，作者可自由闭源或选择任意协议分发（完整条款见 [LICENSE-EXCEPTION.md](LICENSE-EXCEPTION.md)）。
- **工具链与示例（`splyra` CLI、`lua-stubs/`、`examples/`）**：基于宽松的 **MIT** 协议授权。
- **第三方依赖声明**：LibXposed (`Apache-2.0`)、LuaJIT (`MIT`)、DexKit (`LGPL-3.0`)、Miuix / Kyant / AboutLibraries (`Apache-2.0`)、AndroidX & Compose (`Apache-2.0`)、Sora Editor (`LGPL-2.1`) 等归属详见 [NOTICE](NOTICE)。

---

## 免责声明

本项目仅用于**合法的安全研究、授权渗透测试、逆向教学与正向 Android 模块开发**。请勿将本工具用于任何未经授权的软件破解、恶意注入或违反当地法律法规的场景；使用本工具产生的一切后果由使用者自行承担。
