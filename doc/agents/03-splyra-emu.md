# 任务 03：独立 SO 模拟实验室仓库 `splyra-emu`（Unicorn Engine）

- **负责仓库**：`github.com/splyra-dev/splyra-emu`（独立插件仓库，通过 `splyra_plugin.h` 接入 `Splyra`）
- **优先级**：P1（Wave 2 — 依赖任务 `00` 冻结 `splyra_plugin.h` 与 `:app` Host Sandbox）
- **产物形式**：`libsplyra_emu.so`（Android `arm64-v8a`）+ 可选 Gradle AAR / 插件 zip，Lua 侧暴露 `require("Emu")`

---

## 1. 背景与目标

很多高强度加固 App 在进程启动阶段就校验全机环境与内核痕迹，而逆向工程师往往只关心某一个 `.so`（如 `libencrypt.so`）里的签名算法函数 `calc_sign()`。
基于 **Unicorn CPU 模拟器**（`libunicorn.a`，优先支持 ARM64）打造 **“口袋里的迷你版 Unidbg”**：用户不需要打开原 App、**不需要 Root、不需要 LSPosed**，直接在 Splyra `:app` 的 Host Sandbox（本地实验室）或脚本中加载 `.so`，用 Lua 回调函数快速补齐缺失的 `libc` / `JNI` 导入符号并跑出算法结果。

---

## 2. 技术设计与核心边界

### 2.1 插件接入与零冗余 LuaJIT 铁律
- 在仓库 `include/` 中引入或跟踪 `Splyra` 主仓的 `splyra_plugin.h`（`SPLYRA_PLUGIN_ABI_VERSION == 1`）。
- **绝对禁止**链接 `libluajit.a`！所有 Lua 交互全部通过 `SplyraHostApi *host` 指针表完成。
- `CMakeLists.txt` / `build.zig` 使用版本脚本仅导出：`splyra_plugin_init`、`splyra_plugin_meta`、`splyra_plugin_deinit`。
- 静态链接 `libunicorn.a`（**仅启用 `aarch64` 目标架构**，裁剪 x86/mips/sparc/riscv，控制最终 `libsplyra_emu.so` 体积在约 1.5–3 MB 内，避免膨胀）。

### 2.2 核心引擎功能设计
1. **ELF64 ARM64 装载器（不依赖系统 `dlopen`）**：
   - 解析 `PT_LOAD` 段映射进 Unicorn 虚拟内存（自定义固定虚拟基址区域，例如 `0x40000000` 起，自动页对齐并设权限）。
   - 处理基础动态重定位（`R_AARCH64_RELATIVE`、`R_AARCH64_ABS64`、`R_AARCH64_GLOB_DAT`、`R_AARCH64_JUMP_SLOT`）与导出符号解析（`DT_SYMTAB`/`DT_STRTAB`/`DT_HASH`/`DT_GNU_HASH`），可选运行 `.init_array`（可配置开关）。
   - 解析未定义外部导入符号（`.rela.plt` / `JUMP_SLOT`），将每个 GOT 槽写入一段预留的 **Stub Trampoline 虚拟地址区**（每槽一个唯一地址，分配 `SVC`/`RET` 或 Unicorn `UC_HOOK_CODE` 命中截获）。
2. **内存分配、栈初始化与虚拟堆**：
   - 预分配专用栈区（如 2 MB，`SP` 16 字节对齐）与简易 Bump/Free 虚拟堆（供 `Emu:alloc(size)` 与内置迷你 `malloc`/`free` 使用）。
   - 预设魔数返回地址（`LR = 0xDEAD0000`）作为 `uc:call(...)` 停止哨兵地址（`uc_emu_start(entry, stop_addr, timeout, count)`）。
3. **内置常用 libc 最小桩 + Lua 扩展桩**：
   - 支持用户 `uc:stubImport(nameOrAddr, fn)` 用 Lua 接管任意外部函数（传入 `uc, args`，自动读 `x0..x7`/栈参并将 Lua 返回值写入 `x0` 再将 `PC = LR`）。
   - 可选提供一小组高频纯内存基础桩开关（如 `memcpy`/`memset`/`strlen`/`strcmp`/`malloc`/`free`/`__stack_chk_fail`），其余 `JNIEnv*` / 特定 libc（如 `gettimeofday`、`__system_property_get`）交由 Lua 脚本自由定制，保持核心简洁透明。
4. **生命周期清理**：
   - 注册 `host->register_reset_cb`：当 `Splyra.reset()` 时自动关闭所有仍存活的 `EmuInstance`（释放 `uc_close`、归还 Lua `cb_ref` 引用），并支持 Lua GC `__gc` 自动回收。

### 2.3 目标 Lua API（极简草案）
```lua
local Emu = require("Emu")
if not Emu.isAvailable() then return end

local uc = Emu.new("arm64", { heapSize = 4 * 1024 * 1024, stackSize = 1024 * 1024 })
local mod = assert(uc:loadElf("/path/to/libencrypt.so", { runInit = false }))

-- 接管导入函数
uc:stubImport("strlen", function(emu, args)
    return #emu:readCString(args[1]) -- 或支持 0 起始参数读取工具
end)

-- 读写虚拟内存与寄存器
local inPtr = uc:allocString("hello_splyra")
local fakeEnv = uc:allocZero(0x400)
local ret = uc:call(mod:symbol("Java_com_app_Sign_calc"), { fakeEnv, 0, inPtr })
print("result:", uc:readCString(ret))

-- 轻量指令/内存 Hook（支持地址范围过滤）
local h = uc:hookCode(mod.base, mod.endAddr, function(emu, addr, size)
    -- ...
end)
h:unhook()
uc:close()
```

### 2.4 特别注意点
- **地址精度**：所有 `uc:alloc` / `mod.base` / `mod:symbol()` / `reg` 返回值，统一使用 `host->push_ptr` 返回 `Splyra.Ptr`（64 位无精度丢失）。
- **超时与死循环保护**：`uc:call` 支持 `{ timeoutMs = 5000, maxInsn = 5000000 }` 上限，防止目标加密函数死循环卡死 `:app` 实验室控制台。
- **许可声明**：Unicorn 2.x 核心遵循 GPL-2.0；仓库根目录必须提供完整 `LICENSE`、`NOTICE` 与清晰的上游源码/编译脚本（如 `scripts/build_unicorn.sh`）。

---

## 3. 验收标准

1. `nm -D libsplyra_emu.so` 确认：仅导出 `splyra_plugin_init`/`splyra_plugin_meta`/`splyra_plugin_deinit`，**零 `lua_*`/`luaL_*` 符号导出或未定义依赖**；仅启用 ARM64 目标，体积合理。
2. 提供一套可重复构建脚本（支持 Linux/macOS/CI 编译 `libunicorn.a` 与 `libsplyra_emu.so`）以及 GitHub Actions CI 工作流（产出台 Release zip + `SHA256SUMS.txt`）。
3. 编写一份真实测试用例（编译一个包含 `strlen`/`memcpy` 导入与简单 XOR/RC4 加密的 ARM64测试 `.so`），在本地 Host Sandbox / 独立测试宿主加载 `libsplyra_emu.so` 跑通 `loadElf` → `stubImport` → `uc:call` → 验证解密结果正确，以及 `Splyra.reset()` 无泄漏/无崩溃。
4. 同步提供完整的 `Emu.lua` LuaLS 类型存根与 API 文档章节，交由主仓合并。

---

## 4. 直接派发给 Agent 的提示词（Copy-Paste Dispatch Prompt）

```markdown
你是跨平台二进制模拟与逆向插件工程师。请先阅读主仓 `Splyra` 的 `AGENTS.md`（特别是第 1、3、4、6、7 节）、`app/src/main/native/include/splyra_plugin.h` 与 `doc/agents/03-splyra-emu.md`。

你的任务是从零构建独立仓库 `splyra-emu`（`github.com/splyra-dev/splyra-emu`），基于 Unicorn 2.x（仅裁剪编译 ARM64/AArch64）为 Splyra 提供 `require("Emu")` 离线 `.so` 模拟实验室能力。

核心要求：
1. 严格遵循 `splyra_plugin.h`（`SPLYRA_PLUGIN_ABI_VERSION == 1`），通过 `SplyraHostApi` 函数指针表注册 Lua API，**绝不静态或动态链接 LuaJIT**；仅导出 `splyra_plugin_init`/`splyra_plugin_meta`/`splyra_plugin_deinit`。
2. 实现 ARM64 ELF64 静态/动态目标解析加载（`PT_LOAD`、`RELATIVE`/`GLOB_DAT`/`JUMP_SLOT` 重定位、GOT Stub Trampoline 映射）、虚拟堆/栈管理、`uc:stubImport(nameOrAddr, fn)`、`uc:call(addr, args, opts)`（带超时与最大指令数防卡死）、内存读写与代码/内存 Hook。
3. 所有地址参数/返回值统一走 `host->push_ptr` / `host->try_read_ptr`；所有 `hookCode`/`stubImport` 回调兼容 `HookHandle` 契约，并接入 `host->register_reset_cb` 保证 `Splyra.reset()` 安全回收 `uc_engine`。
4. 仓库需自带跨平台构建脚本（自动拉取与裁剪编译 `libunicorn.a` for `arm64-v8a`）、GitHub Actions 构建发布流水线（输出 `libsplyra_emu.so` + `SHA256SUMS.txt`）、对应 `Emu.lua` 存根与 Markdown API 文档，以及带真实 ARM64 测试 `.so` 的端到端验证测试。
5. 完成后检查 `nm -D` 符号表与产物大小，按 `AGENTS.md` 第 7 节格式提交交接验收报告。
```
