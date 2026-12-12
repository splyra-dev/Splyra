# 任务 00：统一插件 C ABI (`splyra_plugin.h`) 与宿主实验室 (`Host Sandbox`)

- **负责仓库**：`github.com/splyra-dev/Splyra`（主仓）
- **优先级**：P0（Wave 1 — 其它独立插件仓的阻塞前置）
- **建议分支**：`feat/plugin-abi-and-sandbox`

---

## 1. 背景与目标

为了让 `splyra-emu`、`splyra-ebpf`、`splyra-trace` 等重型能力能在独立仓库开发并按需接入 Splyra，主仓需要补齐两块基础设施：
1. **统一插件 C ABI（`splyra_plugin.h` + `libsplyra.so` 插件加载器）**：在不公开导出 LuaJIT 符号（保持 `splyra.map` 全隐藏）的前提下，让外部 `.so` 通过 `SplyraHostApi` 函数表懒加载注册 Lua 模块。
2. **`:app` 宿主本地实验室模式（Host Sandbox）**：在宿主 App 自身进程内即可新建/运行本地 Lua 项目（带实时控制台输出与 `Splyra.reset()` 重载），让用户无需启动目标 App 甚至无需 Root/LSPosed，即可直接运行 `Emu`、`Ebpf` 或跨进程 `Kernel` 脚本。

---

## 2. 技术方案与主仓落点

### 2.1 插件 C ABI 与 Zig 宿主加载器
- **新增头文件**：`app/src/main/native/include/splyra_plugin.h`（MIT 协议，独立自包含，仅依赖 `<stddef.h>`/`<stdint.h>`；结构严格对齐根目录 `AGENTS.md` §4.2）。
- **新增 Zig 模块**：
  - `app/src/main/native/src/runtime/plugin_loader.zig`：
    - 构造全局只读 `SplyraHostApi` 单例（填充 `lua_*`/`luaL_*` 指针 + `log.zig` + `lua_engine.lock`/`unlock` + `helpers.pushPtr`/`tryBytes`/`tryReadPtr` + reset 回调队列）。
    - 提供 `preloadPlugin(L, mod_name, lib_name)`：在 `package.preload[mod_name]` 注册延迟加载器。首次 `require("Emu")` 时按优先级在以下路径 `dlopen`：
      1. 用户配置/插件管理目录（如 `/data/user/0/com.kulipai.splyra/files/plugins/<abi>/libsplyra_<mod>.so` 或 `.sly` 资源提取目录）；
      2. App 自身 `nativeLibraryDir`（通过 Gradle/AAR 集成时）；
      3. 若均找不到或 `dlsym("splyra_plugin_init")` 失败：返回一个**降级桩表**（`isAvailable() -> false`、任何业务方法返回 `nil, "plugin 'splyra-emu' not installed"`），绝不抛崩溃错误。
    - 保留 `Splyra.plugins()` 查询已加载插件元信息（`plugin_id`/`version`/`abi_version`），在 `Splyra.reset()` 时依次触发插件注册的 `register_reset_cb`。
- **接入点**：
  - `app/src/main/native/src/main.zig`：在 `initEngineLocked` 与 Host Sandbox 引擎初始化入口挂载默认插件名（`"Emu"`, `"Ebpf"`, `"Trace"`）的 `preloadPlugin`，并在 `splyra.map` 保持严格仅导出 `JNI_OnLoad`/`native_init`（不增加额外全局符号！）。
  - 为 `main.zig` 新增专供 `:app` 宿主的轻量初始化 JNI（例如 `nativeStartHostSandbox` / `nativeEvalHostSandbox` / `nativeResetHostSandbox`），不依赖 LSPosed `XposedModule` 对象、不注册 Hook/LSPosed 回调，仅暴露安全通用模块（`Sys`/`Log`/`Json`/`Crypto`/`Fs`/`Protobuf`/`Kernel` + 已安装插件）。

### 2.2 `:app` 宿主实验室（Host Sandbox）UI 与项目模型
- **项目模型扩展**（`app/src/main/java/com/kulipai/splyra/project/SplyraProject.kt` & `ProjectRepository.kt`）：
  - `splyra.json` 支持可选 `"mode": "inject" | "sandbox"`（默认 `"inject"` 兼容全部现有项目）。
  - 新建项目模板新增 `"sandbox"`（本地实验室模板，示例包含插件可用性检查）。
- **宿主运行时与控制台 UI**（`app/src/main/java/com/kulipai/splyra/runtime/` & `ui/`）：
  - 新建 `HostSandboxRunner.kt`：在独立协程/后台执行线程拉起宿主侧 LuaJIT 沙箱，支持「运行 / 停止 / Soft Reset 重跑 / 清空输出」，捕获 `Log` 与 `print()` 实时流式推送到页面底部原生控制台。
  - **插件管理页入口**：扫描并展示已集成（AAR）或本地导入（`.so`）插件的状态（名称、版本、`abi_version`、已安装/未安装），支持用户从本地导入 `.so` 到 `files/plugins/<abi>/`。

### 2.3 必须遵守的红线
- `:stub` 模块**不得**加载或包含重型插件（Standalone 打包默认锁定仅基础能力）。
- `SplyraHostApi.runtime_mode`：注入目标进程传 `0`，Host Sandbox 传 `1`，便于 `Ebpf`/`Emu` 等插件判断上下文。
- 必须确保宿主沙箱下的 `Log.i` / `print` 不会走无效的 Xposed `JavaBridge` 会话路径（避免 NPE）。
- 同步新增 `Plugin` / `Sandbox` 说明至 `doc/api.md`（同步 `doc/splyra-hook/references/api.md`）、`SKILL.md` 与 `lua-stubs/`。

---

## 3. 验收标准

1. `splyra.map` 保持不变，`nm -D libsplyra.so` 不导出任何 `lua_*` 符号。
2. 用纯 C 编写一个 50 行测试插件 `libsplyra_dummy.so`（不链接 LuaJIT），放入测试目录，在 Host Sandbox 与注入模式均可 `local D = require("Dummy")` 并正常调用其方法、触发 `Splyra.reset()` 清理回调；删除 `.so` 后 `D.isAvailable()` 返回 `false` 且不崩溃。
3. `:app:assembleDebug :app:testDebugUnitTest :stub:buildStub` 全部 `BUILD SUCCESSFUL`；`python3 tests/test_splyra_cli.py -q` 全部通过；`diff -u doc/api.md doc/splyra-hook/references/api.md` 为空。

---

## 4. 直接派发给 Agent 的提示词（Copy-Paste Dispatch Prompt）

```markdown
你是 Splyra 主仓库的架构工程师。请先完整阅读仓库根目录的 `AGENTS.md`（特别是第 1、3、4、5、7 节）以及 `doc/agents/00-plugin-abi-and-sandbox.md`。

你的任务是在 `Splyra` 主仓中落地**统一插件 C ABI (`splyra_plugin.h`)、懒加载插件引擎，以及 `:app` 宿主本地实验室模式 (`Host Sandbox`)**。

核心要求：
1. 在 `app/src/main/native/include/splyra_plugin.h` 落地 MIT 协议的 `SplyraHostApi` 与 `splyra_plugin_init` C99 头文件（严格保持 `splyra.map` 只导出 `JNI_OnLoad`/`native_init`，绝对不要公开导出或让插件重复链接 LuaJIT）。
2. 在 `app/src/main/native/src/runtime/plugin_loader.zig` 实现按 `require("<Name>")` 触发的 `dlopen` 懒加载、`package.preload` 挂载、`Splyra.plugins()` 查询、缺失时优雅降级桩表（`isAvailable() == false`），以及 `Splyra.reset()` 回调清理。
3. 为宿主 `:app` 提供独立 `Host Sandbox` 原生初始化/eval/reset 入口与 Compose 运行面板（带实时控制台，支持 `"mode": "sandbox"` 项目，无需目标 App 与 Root 即可运行宿主 Lua 脚本和后续的 `Emu`/`Ebpf` 插件）。
4. 编写一个最小 C 测试插件（通过 Zig/NDK 编译验证零 LuaJIT 静态依赖）完成宿主沙箱端到端测试；同步更新相关文档与 `tests/` 单测。
5. 完成后先不要 `git push`，运行 `./gradlew :app:assembleDebug :app:testDebugUnitTest :stub:buildStub`、`cd app/src/main/native && zig build test`、`python3 tests/test_splyra_cli.py -q` 与 `diff -u doc/api.md doc/splyra-hook/references/api.md`，按 `AGENTS.md` 第 7 节格式提交交接验收报告。
```
