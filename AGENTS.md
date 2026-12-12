# AGENTS.md — Splyra 多仓库协同与 Agent 开发规范

> 本文档面向**零上下文的新接入 Agent** 与跨仓库协作者。开始任何设计或编码前，请完整阅读第 1–5 节；涉及 Git 提交、发布、或主 Agent 验收交接时，严格遵守第 6–7 节。

---

## 1. 项目定位与核心设计理念

**Splyra**（`github.com/splyra-dev/Splyra`）是一个面向 Android（以 `arm64-v8a` 为主、兼容 4 ABI 原生编译）的 **Xposed / LSPosed API 102 + Zig + LuaJIT** 动态插桩与逆向平台，涵盖宿主 App（`:app`）、独立模块壳（`:stub`）、跨平台 Python CLI（`./splyra`）、交互式 REPL、零权限悬浮窗（`Ui.Overlay`）、KernelPatch 内核桥（`Kernel`）、LuaLS 类型存根（`lua-stubs/`）及 AI Skill（`doc/splyra-hook/`）。

所有子项目与新模块必须围绕以下**四大核心原则**演进：

1. **小而美的主核 + 独立插件仓（Core + Plugin Ecosystem）**
   - 默认注入库 `libsplyra.so` 与独立模块壳 `:stub` 必须保持轻量。
   - **纯底层短小能力**（如基于 `seccomp-bpf` 的 `Syscall` ~20 KB、页保护断点降级）可内建于主仓原生内核。
   - **重型库或异构工具链**（`Unicorn`、`eBPF`、`QBDI`、`KPM`）必须拆分为 `splyra-dev` 下的独立仓库，按需打包进 `:app` 宿主或作为独立 `.so` / AAR 动态加载，**绝不拖大注入目标进程的 `:stub` 体积**。
2. **极简 Lua 心智模型 + 优雅降级**
   - 底层复杂状态机（寄存器保存、环形缓冲、页表读写、ELF 重定位、BPF Map 下发）全部封装在 Zig/C 层，对外只暴露 **1~5 行即可跑通的干净 Lua API**。
   - 缺依赖（未装 KPM、无 Root、无插件 `.so`、Standalone APK 沙箱环境）时，模块加载或能力检测（如 `isAvailable()`）返回 `false` 或 `(nil, err)`，**严禁在缺失可选能力时直接崩进程或抛未捕获异常**。
   - **智能选路原则**：同一高阶需求（如 `Native.watchWrite` 监控内存写）对脚本暴露统一 API，底层优先尝试零痕硬件能力（KPM），不可用时自动降级到用户态方案（`mprotect` + `SIGSEGV`）。
3. **双运行模式（Mode A 注入目标 vs Mode B 宿主本地实验室）**
   - **Mode A（Inject Target）**：注入目标应用，驱动 `Java` / `Native` / `Il2Cpp` / `Dex` / `Syscall` / `Ui.Overlay`。
   - **Mode B（Host Sandbox / 本地实验室）**：直接在 `:app` 宿主自身进程运行本地 LuaJIT 实例与实时控制台（不需要目标 App 启动，部分场景如 `Emu` 甚至无需 Root/LSPosed），专门承接 `Emu`（离线跑加密 `.so`）、`Ebpf`（外部零注入观测/抓包）、`Kernel`（跨进程表读写）。
4. **统一对象契约与二进制互通**
   - 所有可开关句柄统一实现 `HookHandle` 契约：`:enable([bool])`、`:isEnabled()`、`:unhook()`、`:isUnhooked()`、`:remove()`（兼容 `Ui.HookSwitch` 一键绑定与 `Splyra.reset()` 自动回收）。
   - 所有补丁句柄统一实现 `MemoryPatch` 契约：`:modify()`、`:restore()`、`:isApplied()` 及 `HookHandle` 兼容方法。
   - 所有字节入参优先复用 `helpers.tryBytes` / `helpers.checkBytes` 路径，无缝吞吐 Lua string、Java `byte[]` 与 `ByteBuffer`；所有 64 位地址统一通过 `Ptr` userdata（或 `"0x..."` 字符串）传递。

---

## 2. 主仓库代码结构速查地图

```text
Splyra/
├── app/
│   ├── build.gradle.kts                      # Android 应用配置、Zig 构建集成、自动版本号
│   └── src/main/
│       ├── java/com/kulipai/splyra/
│       │   ├── loader/SplyraModule.kt        # Xposed 入口 (onModuleLoaded / Token 注入 / 脚本与多项目加载)
│       │   ├── bridge/                       # JavaBridge, TypeCodec, ChainContext, XposedLifecycleBridge
│       │   ├── bridge/ui/                    # FloatingOverlay, UiBridge, ViewInspectorOverlay, UiXposedHooks
│       │   ├── bridge/dex/                   # DexBridge (DexKit), SmaliDecoder
│       │   ├── runtime/                      # KpmRootService (libsu), KpmBridgeController, KpmNative, RootAppController
│       │   ├── project/                      # ProjectRepository, DeploymentRepository, SplyraProject
│       │   ├── builder/                      # StandaloneApkBuilder, AxmlPatcher, StubTemplateManager
│       │   ├── cli/                          # CliBridgeProvider, CliReceiver (IPC 通道)
│       │   └── ui/                           # Compose UI 宿主、Sora 编辑器、项目/日志/设置页
│       └── native/
│           ├── build.zig / build.zig.zon     # Zig 0.17.1 + cross-zig v1.0.2 (4 ABI 编译)
│           ├── splyra.map                    # 符号可见性脚本：仅导出 JNI_OnLoad 与 native_init
│           └── src/
│               ├── main.zig                  # JNI 入口 + 全部 Lua 模块注册
│               ├── head/                     # luajit.zig, jni.zig, bionic.zig, lsposed.zig
│               ├── core/                     # sync.zig (锁), watchpoint_ring.zig
│               ├── libs/                     # log.zig (Logcat + 会话持久日志)
│               ├── memory/                   # ELF / maps / memory 工具
│               ├── il2cpp/                   # Il2Cpp 元数据与运行时
│               ├── repl/                     # @splyra_repl / eval / watchdog
│               ├── runtime/
│               │   ├── lua_engine.zig        # 全局 LuaJIT 状态、g_lua_lock、print 重定向
│               │   ├── module_registry.zig   # 已加载 .so 缓存与后缀查找
│               │   ├── hook_manager.zig      # Native.onLoad 监听、libc bypass 递归保护
│               │   ├── hook_trampoline.zig   # Native.hook 内联跳板
│               │   ├── attach_trampoline.zig # Native.attach 全寄存器保全 (支持 Dart AOT / Blutter)
│               │   ├── watchpoint.zig        # mprotect + SIGSEGV 实验性内存断点
│               │   ├── art_jvmti.zig         # JVMTI 堆枚举支持
│               │   └── bundle.zig            # .sly mmap 挂载与多项目 slot 隔离
│               └── lua_api/                  # 内置 16 个 Lua 模块实现:
│                   # builtins, log, sys, native, il2cpp, java, ui, dex,
│                   # json, crypto, protobuf, fs, bundle, kernel, helpers, memory_lib
├── stub/                                     # 独立模块最小宿主壳 APK (保持极简)
├── kpm/                                      # 当前内嵌的 splyra_bridge.kpm 源码与 kpm/build.py（待迁出 splyra-kpm）
├── splyra / splyra.bat                       # Python CLI（打包、推送、REPL、eval、watch、build、update）
├── lua-stubs/                                # EmmyLua / LuaLS 类型存根（MIT，需与实现同步）
├── doc/
│   ├── api.md                                # 权威 API 文档（必须与 references/api.md 字节一致）
│   ├── RELEASING.md                          # 版本推导、签名与打包发布流程
│   ├── splyra-hook/                          # 独立发布的 AI Skill 包（不得含指向仓库外部的相对路径）
│   │   ├── SKILL.md
│   │   └── references/{api.md,cheatsheet.md,test_*.lua}
│   └── agents/                               # 多仓库 / 多 Agent 派发规范与提示词
├── tests/
│   ├── test_splyra_cli.py                    # CLI + 文档一致性 + 个人路径审计单测
│   └── test_kpm_build.py                     # KPM 跨平台构建脚本单测
├── .github/workflows/                        # CI 与各产物独立发布流
├── TODO.md                                   # 全局演进路线图
├── LICENSE / LICENSE-EXCEPTION.md / NOTICE   # GPL-3.0 + 脚本/独立包例外 + MIT 组件声明
```

---

## 3. 架构不变量与开发红线（不可违背）

任何 Agent 修改主仓或编写独立插件仓前，必须先核对以下硬约束：

1. **符号隐藏与插件零重复链接 LuaJIT**
   - `app/src/main/native/splyra.map` 仅导出 `JNI_OnLoad` 与 `native_init`，其余符号（包括 `lua_*`、`luaL_*`）全部 `local: *; hidden`。
   - **严禁**任何外部扩展（`splyra-emu` / `splyra-ebpf` / `splyra-trace`）静态链接第二份 `libluajit.a`——同一进程两份 LuaJIT allocator/VM 必崩。
   - 所有外部扩展必须只依赖 `SplyraHostApi` 函数指针表注册 Lua 模块（见第 4 节）。

2. **全局 Lua 锁与 libc 递归防线**
   - 任何原生线程或回调操作 `lua_State` 前必须通过 `lua_engine.lock()` / `unlock()`（插件通过 `host->lock_lua` / `unlock_lua`）加锁。
   - 在 Hook 回调或信号/日志路径内调用可能已被用户 Hook 的 libc 函数（`malloc`/`open`/`read`/`__android_log_print`）时，主仓必须包裹 `hook_manager.enterLibcBypass()` / `leaveLibcBypass()`；同步信号处理器（`SIGSYS` / `SIGSEGV`）内**绝不可直接加阻塞互斥锁或直接重入 LuaJIT VM**。

3. **ARM64 TBI / MTE 与 LuaJIT 53 位数字精度陷阱**
   - Android 12+ scudo 堆分配地址带 MTE 高位标签（如 `0xb4000072f1782800`）。LuaJIT 的 `number` 是 IEEE 754 `double`，**超过 `2^53` 会丢失精度**。
   - 所有 64 位地址、寄存器值在 Lua 层必须返回或接收 **`Ptr` userdata**（或 `"0x..."` 十六进制字符串），禁止把 `uintptr_t` 直接 `lua_pushnumber`！内核态侧读取用户地址必须支持 TBI/MTE 去标签（`untagged`）。

4. **Flutter / Dart AOT 寄存器约定保全**
   - Dart AOT（`libapp.so`）将 `x15` 用作 Dart SP、`x22` 用作 NULL、`x26` 用作 THR、`x27` 用作 PP（Object Pool）、`x28` 用作 `HEAP_BASE`。
   - `runtime/attach_trampoline.zig` 已完整保存/恢复 `x0..x15`、`x18..x29`、`q0..q7` 并支持栈展开帧清理。涉及 `attach` 的改动不得破坏上述寄存器保全。

5. **KPM 内核态编译铁律（`splyra-kpm`）**
   - 编译标志必须保持 `-nostdinc -ffreestanding -fno-builtin -mgeneral-regs-only -ffixed-x18 -mno-outline-atomics -fno-stack-protector -fno-pic -fno-pie`。
   - **禁止**生成 NEON/FP 指令、**禁止** `.rodata.cst16` 常量池、**禁止**未定义符号 `__aarch64_*` / `__stack_chk_*` / 裸 `memcpy` / `memset` / `memmove` / `memcmp` / `kf___task_pid_nr_ns`。
   - `unregister_hw_breakpoint()`、`vmalloc()`、`vfree()` 等可能睡眠的内核 API **严禁在自旋锁（`bridge_lock`）内调用**；ARM64 HWBP 必须优先 Hook `perf_bp_event`（`hwbp_mode = 3`），而非依赖 `perf_event_output_forward`。

6. **4 ABI 与 32 位原子约束**
   - 主仓 `build.zig` 默认编译 `arm64-v8a`、`armeabi-v7a`、`x86_64`、`x86` 四个 ABI（`app/build.gradle.kts` 当前 `abiFilters` 仅打 `arm64-v8a`）。主仓 `runtime/` 与 `core/` 代码不得使用 64 位专属编译失败路径；跨平台 Zig 代码需在 `zig build` 下 4 架构全部编通。
   - 若外部插件仓（如 `splyra-kpm`、`splyra-ebpf`、`splyra-emu`、`splyra-trace`）定位仅 `arm64-v8a`，必须在文档、Gradle/CLI 与加载器中明确声明 ABI 并在非 `arm64-v8a` 上优雅降级。

7. **文档、存根与 Skill 四方同步铁律**
   - 主仓每新增或调整一个 Lua 模块/API，必须同步更新：
     1. `lua-stubs/<Mod>.lua`（若新增模块，记得更新 `lua-stubs/` 打包逻辑与模板）
     2. `doc/api.md`（若新增章节，同步维护文首 TOC；`tests/test_splyra_cli.py` 会校验每个 `## N.` / `### N.M` 标题都在目录中！）
     3. `doc/splyra-hook/references/api.md`（必须与 `doc/api.md` **字节级完全一致**）
     4. `doc/splyra-hook/SKILL.md` 与 `doc/splyra-hook/references/cheatsheet.md`
   - `doc/splyra-hook/` 会单独打成 zip 发布，内部**严禁出现指向主仓其它路径的链接或文本引用**（如 `app/src/`、`lua-stubs/`、`doc/api.md` 等）。

8. **零个人路径与零敏感信息**
   - `test_tracked_files_contain_no_personal_paths` 会扫描全部受版本控制文件。**严禁**在源码、构建脚本、测试或文档中写入本机真实个人主目录绝对路径、签名口令或 `.jks`。

---

## 4. 多仓库版图与统一插件 C ABI 规范（`splyra_plugin.h`）

### 4.1 组织仓库规划（`github.com/splyra-dev/`）

| 仓库 | 定位 | 运行载体 | 核心技术栈 | 派发文档 |
|---|---|---|---|---|
| `Splyra` | **主仓**：核心引擎、`:app` 宿主、`:stub`、`CLI`、轻量内置模块（含 `Syscall`） | 宿主 `:app` + 目标进程注入 | Kotlin/Compose + Zig 0.17.1 + LuaJIT + Python | [00](doc/agents/00-plugin-abi-and-sandbox.md) / [01](doc/agents/01-syscall-seccomp.md) |
| `splyra-kpm` | **内核驱动仓**：KernelPatch KPM 模块 + C 协议头文件 + PoC 工具 | Android APatch / KPatch 内核态 | C (NDK clang `-ffreestanding`) + Python `build.py` | [02](doc/agents/02-splyra-kpm.md) |
| `splyra-emu` | **离线模拟实验室**：`require("Emu")`，手机端迷你 Unidbg | `:app` 宿主（免 Root）或可选动态 `.so` | Unicorn (`libunicorn.a`) + C/Zig 插件桥 | [03](doc/agents/03-splyra-emu.md) |
| `splyra-ebpf` | **零注入观测探针**：`require("Ebpf")`，Magisk / 原版 KSU 无痕抓包与 uprobe | `:app` 宿主（Root，零注入目标） | CO-RE `.o` (`clang -target bpf`) + `libbpf` + C/Zig | [04](doc/agents/04-splyra-ebpf.md) |
| `splyra-trace` | **动态指令追踪**：`require("Trace")`，OLLVM/VMP 反混淆与 Tenet trace 导出 | 目标进程按需动态插件 `.so` / 独立构建 | QBDI (`libQBDI.a`) + C++/Zig 插件桥 | [05](doc/agents/05-splyra-trace.md) |

### 4.2 统一插件 C ABI 协议（`splyra_plugin.h`，MIT 协议）

主仓与所有可插拔插件仓（`splyra-emu`、`splyra-ebpf`、`splyra-trace`）围绕**单一 C99 头文件 `splyra_plugin.h`** 解耦。以下结构作为所有插件开发的冻结基准接口：

```c
#ifndef SPLYRA_PLUGIN_H
#define SPLYRA_PLUGIN_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SPLYRA_PLUGIN_ABI_VERSION 1U

#define SPLYRA_RUNTIME_INJECT  0U
#define SPLYRA_RUNTIME_SANDBOX 1U

/* Lua 5.1 / LuaJIT ABI constants */
#define SPLYRA_LUA_REGISTRYINDEX (-10000)
#define SPLYRA_LUA_GLOBALSINDEX  (-10002)
#define SPLYRA_LUA_OK            0
#define SPLYRA_LUA_MULTRET       (-1)
#define SPLYRA_LUA_NOREF         (-2)

#define SPLYRA_LUA_TNONE          (-1)
#define SPLYRA_LUA_TNIL           0
#define SPLYRA_LUA_TBOOLEAN       1
#define SPLYRA_LUA_TLIGHTUSERDATA 2
#define SPLYRA_LUA_TNUMBER        3
#define SPLYRA_LUA_TSTRING        4
#define SPLYRA_LUA_TTABLE         5
#define SPLYRA_LUA_TFUNCTION      6
#define SPLYRA_LUA_TUSERDATA      7
#define SPLYRA_LUA_TTHREAD        8

#define SPLYRA_LOG_DEBUG 0
#define SPLYRA_LOG_INFO  1
#define SPLYRA_LOG_WARN  2
#define SPLYRA_LOG_ERROR 3

typedef struct lua_State lua_State;
typedef int (*splyra_lua_CFunction)(lua_State *L);
typedef ptrdiff_t splyra_lua_Integer;
typedef double splyra_lua_Number;

/* SplyraHostApi：由 libsplyra.so 在加载插件时传入，插件绝不自带 LuaJIT */
typedef struct SplyraHostApi {
    uint32_t abi_version;      /* 必须检查 >= SPLYRA_PLUGIN_ABI_VERSION */
    uint32_t struct_size;      /* sizeof(SplyraHostApi)，用于向前兼容字段扩展 */
    const char *splyra_version;/* 主引擎版本字符串 */
    uint32_t runtime_mode;     /* 0 = 目标注入 (Inject Target), 1 = 宿主实验室 (Host Sandbox) */

    /* ---- 1. Lua 5.1 / LuaJIT 核心栈与表操作 ---- */
    int  (*lua_gettop)(lua_State *L);
    void (*lua_settop)(lua_State *L, int idx);
    void (*lua_pushvalue)(lua_State *L, int idx);
    void (*lua_remove)(lua_State *L, int idx);
    int  (*lua_type)(lua_State *L, int idx);
    const char *(*lua_typename)(lua_State *L, int tp);

    void (*lua_pushnil)(lua_State *L);
    void (*lua_pushboolean)(lua_State *L, int b);
    void (*lua_pushinteger)(lua_State *L, splyra_lua_Integer n);
    void (*lua_pushnumber)(lua_State *L, splyra_lua_Number n);
    void (*lua_pushlstring)(lua_State *L, const char *s, size_t len);
    void (*lua_pushstring)(lua_State *L, const char *s);
    void (*lua_pushlightuserdata)(lua_State *L, void *p);
    void (*lua_pushcclosure)(lua_State *L, splyra_lua_CFunction fn, int n);

    int  (*lua_toboolean)(lua_State *L, int idx);
    splyra_lua_Integer (*lua_tointeger)(lua_State *L, int idx);
    splyra_lua_Number (*lua_tonumber)(lua_State *L, int idx);
    const char *(*lua_tolstring)(lua_State *L, int idx, size_t *len);
    void *(*lua_touserdata)(lua_State *L, int idx);

    void (*lua_createtable)(lua_State *L, int narr, int nrec);
    void (*lua_gettable)(lua_State *L, int idx);
    void (*lua_settable)(lua_State *L, int idx);
    void (*lua_getfield)(lua_State *L, int idx, const char *k);
    void (*lua_setfield)(lua_State *L, int idx, const char *k);
    void (*lua_rawget)(lua_State *L, int idx);
    void (*lua_rawset)(lua_State *L, int idx);
    void (*lua_rawgeti)(lua_State *L, int idx, int n);
    void (*lua_rawseti)(lua_State *L, int idx, int n);
    int  (*lua_next)(lua_State *L, int idx);
    size_t (*lua_objlen)(lua_State *L, int idx);

    void *(*lua_newuserdata)(lua_State *L, size_t sz);
    int  (*luaL_newmetatable)(lua_State *L, const char *tname);
    void (*luaL_getmetatable)(lua_State *L, const char *tname);
    int  (*lua_setmetatable)(lua_State *L, int objindex);
    int  (*lua_getmetatable)(lua_State *L, int objindex);
    void *(*luaL_checkudata)(lua_State *L, int ud, const char *tname);
    void *(*luaL_testudata)(lua_State *L, int ud, const char *tname);

    int  (*luaL_ref)(lua_State *L, int t);
    void (*luaL_unref)(lua_State *L, int t, int ref);
    int  (*lua_pcall)(lua_State *L, int nargs, int nresults, int errfunc);
    int  (*lua_error)(lua_State *L);
    int  (*luaL_error)(lua_State *L, const char *fmt, ...);

    /* ---- 2. Splyra 公共原语（确保与主核 Ptr / 日志 / 锁 / 重置无缝兼容） ---- */
    void (*log_msg)(int level, const char *tag, const char *msg, size_t len);
    /* level: 0=D, 1=I, 2=W, 3=E */

    void (*lock_lua)(void);
    void (*unlock_lua)(void);

    /* 将 64 位地址压栈为 Splyra.Ptr userdata；addr==0 时压入 nil */
    int  (*push_ptr)(lua_State *L, uintptr_t addr);
    /* 从栈 idx 读取 Ptr userdata / cdata / "0x..." hex 字符串；失败返回 0 */
    int  (*try_read_ptr)(lua_State *L, int idx, uintptr_t *out_addr);

    /* 统一读取 Lua string / Java byte[] / ByteBuffer，必须成对调用 free_bytes */
    int  (*try_read_bytes)(lua_State *L, int idx, const uint8_t **out_ptr, size_t *out_len, void **out_handle);
    void (*free_bytes)(void *handle);

    /* 注册 Soft Reset 清理回调（Splyra.reset() 时按注册逆序自动调用） */
    int  (*register_reset_cb)(void (*cb)(void *user), void *user);

    /* 将栈顶 handle_idx 处 HookHandle/资源登记到 Splyra 会话注册表 */
    void (*register_handle)(lua_State *L, const char *kind, int handle_idx, const char *target);
} SplyraHostApi;

typedef struct SplyraPluginMeta {
    uint32_t abi_version;
    const char *plugin_id;     /* 如 "splyra-emu" */
    const char *module_name;   /* Lua require 名，如 "Emu" */
    const char *version;       /* SemVer，如 "0.1.0" */
    const char *description;
} SplyraPluginMeta;

/* 每个插件 .so 必须导出的唯一强制入口（返回压在栈顶的模块表数量，通常为 1；失败返回 0 或负数） */
__attribute__((visibility("default")))
int splyra_plugin_init(lua_State *L, const SplyraHostApi *host, const char *mod_name);

/* 可选导出：插件元信息与卸载钩子 */
__attribute__((visibility("default")))
const SplyraPluginMeta *splyra_plugin_meta(void);

__attribute__((visibility("default")))
void splyra_plugin_deinit(void);

#ifdef __cplusplus
}
#endif

#endif /* SPLYRA_PLUGIN_H */
```

**约定要点**：
- **栈平衡**：`splyra_plugin_init` 成功时在 Lua 栈顶压入 **1 个模块 table** 并返回 `1`；若当前设备环境不满足运行条件，**仍应返回可用模块 table**（其中的 `isAvailable()` 返回 `false`，其余接口返回 `nil, "reason"`），仅在不可恢复错误时返回 `< 0`。
- **异步线程回调 Lua 原则**：凡是从后台线程（如 eBPF RingBuf 轮询线程）回调 Lua 函数，**必须先 `host->lock_lua()`，使用 `lua_rawgeti(L, LUA_REGISTRYINDEX, cb_ref)` 取函数并 `lua_pcall`，最后 `host->unlock_lua()`**。
- **插件命名规范**：动态库文件名统一 `libsplyra_<mod_lower>.so`（例如 `libsplyra_emu.so`、`libsplyra_ebpf.so`、`libsplyra_trace.so`），对应 Lua 模块名首字母大写（`"Emu"`、`"Ebpf"`、`"Trace"`）。

---

## 5. 构建与自检命令速查

在仓库根目录执行（以下命令均应在提交/汇报前实际运行核验）：

```bash
# 1. Android 主 App + 单元测试 + Stub 壳 APK
./gradlew :app:assembleDebug :app:testDebugUnitTest :stub:buildStub

# 2. 原生 Zig 引擎全架构编译与 Zig 单元测试（若改了 app/src/main/native/）
cd app/src/main/native && zig build && zig build test

# 3. CLI、文档一致性（TOC / api.md 与 references/api.md 字节一致 / 悬空路径 / 个人路径）全量校验
python3 tests/test_splyra_cli.py -q
diff -u doc/api.md doc/splyra-hook/references/api.md

# 4. KPM 构建、禁用符号/NEON 审计与跨平台构建器单测
python3 kpm/build.py clean all
python3 tests/test_kpm_build.py -v
```

---

## 6. Git、分支、Commit、Tag 与协议规范

### 6.1 分支与提交策略
- **分支命名**：`<type>/<short-kebab-topic>`，例如 `feat/plugin-host-abi`、`feat/syscall-seccomp`、`fix/kpm-watchhw-61`、`build/kpm-cross-platform`。
- **原子提交原则**：一个逻辑变更对应一个 commit；无关文件不得混入（如插件仓改造与主仓文档调整各自清晰分离）。**严禁**对已推送主分支执行 `git push --force`。
- **严禁入库文件**：构建产物（`*.apk`、`*.o`、`*.kpm`、`*.so` 临时产物、`kpm/.cache/`、`build/`）、签名文件（`*.jks`、`*.keystore`、`keystore.properties`）、IDE/系统临时文件（`.DS_Store`、`debug.lua`）。

### 6.2 Conventional Commits 规范
格式：`<type>(<scope>): <imperative concise summary>`（英文小写祈使句，建议 72 字符以内，必要时正文用列表说明设计原因与验证范围）。

| `type` | 适用场景 | 常用 `scope` |
|---|---|---|
| `feat` | 新功能 / 新 API / 新模块 | `core`, `native`, `java`, `ui`, `dex`, `il2cpp`, `syscall`, `plugin`, `sandbox`, `loader`, `cli`, `kpm`, `emu`, `ebpf`, `trace` |
| `fix` | Bug 修复 | 同上 |
| `refactor` | 不改外部行为的结构重构 | 同上 |
| `docs` | 文档、LuaLS 存根、AI Skill、AGENTS 更新 | `api`, `skill`, `stubs`, `agents` |
| `build` | Gradle、Zig、Python 构建脚本、CI 工作流 | `gradle`, `zig`, `kpm`, `ci` |
| `test` | 单元测试、真机自检脚本 | `cli`, `native`, `unit`, `kpm` |

### 6.3 Tag 与多组件发布规范
主仓通过 Tag 前缀触发不同 GitHub Actions 发布流水线：
- `vX.Y.Z` → 主 App Release（同时触发 `gradle/versioning.gradle.kts` 推导基准版本号）
- `cli-vX.Y.Z` → Python CLI 与 Windows `.exe`
- `stubs-vX.Y.Z` → `lua-stubs` 补全包
- `skill-vX.Y.Z` → `splyra-hook` AI Skill zip
- `kpm-vX.Y.Z` → KPM（拆出 `splyra-kpm` 后各自使用 `vX.Y.Z`）
- 各独立插件仓（`splyra-kpm`、`splyra-emu`、`splyra-ebpf`、`splyra-trace`）统一使用语义化版本 `vX.Y.Z`，每个 Release 必须附带 `SHA256SUMS.txt` 与对应 `splyra_plugin.h` ABI 版本声明（如 `plugin-abi-v1`）。

### 6.4 开源协议边界（务必遵守）
- **GPL-3.0 + `LICENSE-EXCEPTION.md`**：Splyra 核心引擎（`app/`、`:stub`）采用 GPL-3.0；用户脚本（`.lua`/`.luac`/`.sly`）及使用未修改官方 `:stub` 打出的独立模块 APK 享有第 7 条例外。
- **MIT**：`splyra` CLI、`lua-stubs/`、`examples/`、`splyra_plugin.h`（插件 ABI 头文件本身应保持 MIT/Apache-2.0 宽松协议，确保独立插件仓可自由选择协议并被安全引用）。
- **第三方二进制与许可声明**：引入 `Unicorn`（GPL-2.0）、`libbpf`（LGPL-2.1 / BSD-2-Clause）、`QBDI`（Apache-2.0）、`KernelPatch`（GPL-2.0/3.0）时，必须在对应独立仓库根目录放置正确的 `LICENSE` 与 `NOTICE`。

---

## 7. 多 Agent 协作与主 Agent 验收交接协议（Handoff）

为方便主 Agent（或人类维护者）快速 Review、集成与把关，**每个负责独立模块或独立仓库的 Agent 在完成任务时，必须按以下模板输出验收交接报告**：

```markdown
### 交接验收报告：<仓库 / 模块名>

1. **目标与实现范围**
   - 实现/修改了哪些核心能力，是否严格限定在约定的仓库与边界内
2. **ABI / API 契约核对**
   - 插件 ABI 版本：`SPLYRA_PLUGIN_ABI_VERSION = 1`（或 KPM/Zig 结构体版本号）
   - 导出符号清单 / Lua API 列表（是否全部符合 `isAvailable()` + `HookHandle` + `Ptr` + 零自携 LuaJIT 规则）
3. **静态检查与单元测试（附实际执行命令与结果）**
   - 编译产物大小（特别关注是否引入多余动态/静态依赖）
   - `nm -D` / `llvm-nm -u` / 符号检查结果
   - 单元测试结果（精确到通过数/跳过数）
4. **真机 / 沙箱实测结果与未覆盖项**
   - 实测设备系统版本、内核版本、Root 框架（APatch / Magisk / KSU / 免 Root）
   - 实测用例与关键日志摘要；未能在真机验证的边缘情况务必如实列出
5. **文档与存根同步**
   - 新增/变更的 `lua-stubs/<Mod>.lua`、`doc/api.md`（及与 `references/api.md` 的 `diff -u`）、`SKILL.md` / `cheatsheet.md`
6. **待主仓集成事项 / 已知限制**
   - 如需主仓补充宿主配置、Gradle 依赖、或权限声明，明确列出接口需求
```

> **主 Agent 验收铁律**：不得轻信子 Agent 口头结论——必须复核其提供的符号导出检查（确认无第二份 LuaJIT / 无禁用符号）、跨文件契约一致性（`splyra_plugin.h` 版本、`doc/api.md` ↔ `references/api.md` 零差异）、以及优雅降级路径（缺失能力时不崩）。
