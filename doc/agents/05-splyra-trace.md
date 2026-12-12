# 任务 05：独立动态二进制追踪仓库 `splyra-trace`（QBDI Engine）

- **负责仓库**：`github.com/splyra-dev/splyra-trace`（独立插件仓库，通过 `splyra_plugin.h` 接入 `Splyra`）
- **优先级**：P2（Wave 2 — 依赖任务 `00` 冻结 `splyra_plugin.h`）
- **产物形式**：`libsplyra_trace.so`（基于 Android `arm64-v8a` `libQBDI.a`），Lua 侧暴露 `require("Trace")`

---

## 1. 背景与目标

现有的 `Native.hook` 与 `Native.attach` 只能观测函数**入口和出口**。遇到 **OLLVM 控制流平坦化、虚假控制流、自定义指令 VM** 时，必须看清函数内部的分支跳转路径、寄存器演化、内部子调用与内存读写历史。
基于开源 **QBDI（QuarkslaB Dynamic binary Instrumentation）** 实现 `require("Trace")`：在纯用户态、**无需 Root/KPM、不修改原 `.text` 代码段 1 个字节** 的前提下，将目标函数复制并重编译进 QBDI 虚拟机沙箱中执行，实现高过滤性能的指令级/内存级追踪与 **IDA / Tenet trace 日志导出**。

---

## 2. 技术设计与性能红线（必读）

### 2.1 性能与防卡死红线（最重要！）
- **严禁每条汇编指令都回调一次 Lua 函数！** 一个普通加密函数轻松执行几十万条指令，逐条跨 C→LuaJIT 回调会让执行时间从 1ms 暴涨到几十秒甚至触发 ANR。
- **高速热路径必须留在原生 C++/Zig 层**：
  1. **地址范围过滤 (`range`)**：只在 `mod.base .. mod.endAddr` 范围内开启插桩（调用进系统 `libc.so` 如 `memcpy`/`malloc` 时利用 QBDI `removeInstrumentedRange` / `addInstrumentedModuleFromAddr` 直接全速原生跑过！）。
  2. **事件原生筛选**：按用户配置的 `onCall`、`onMemWrite`、`onMemRead`、`filterAddr`、`traceFile` 在 C++ QBDI 回调里直接匹配/格式化高速写入 `traceFile`（独立大缓冲区文件 IO，支持生成兼容 **IDA / Tenet** 插件的格式，如 `r0=0x...,pc=0x...,mr=0x...:val`）。
  3. 仅在命中有意义的筛选事件（例如子函数调用、特定内存读写或采样点）时才通过 `host->lock_lua()` 回调 Lua。

### 2.2 插件接入与与现有功能衔接
- 通过 `splyra_plugin.h`（`SPLYRA_PLUGIN_ABI_VERSION == 1`）实现 `libsplyra_trace.so`，**绝不链接第二份 LuaJIT**。
- 与主仓 `Native` 互操作：地址入参全部通过 `host->try_read_ptr` 解析，因此可直接传入 `Native.module("libfoo.so"):symbol(...)` 或 `mod.base + offset`。
- **注意重入保护**：若在目标进程被 Hook 的函数里调用 `Trace.call(...)`，确保 QBDI `VM` 实例按线程管理或互斥，防止重入崩溃，并在 `host->register_reset_cb()` 中清理缓存的 VM 状态。
- 严格遵循 Apache-2.0（QBDI 许可）与 `NOTICE` 声明，在 CI 自动拉取/缓存官方 Android `arm64-v8a` `libQBDI.a` 或从源码编译。

### 2.3 目标 Lua API（极简草案）
```lua
local Trace = require("Trace")
local Native = require("Native")

if not Trace.isAvailable() then return end

Native.onLoad("libtarget.so", function(mod)
    local signFn = mod:symbol("encrypt_sign")

    -- 1. 主动单次追踪调用某个函数（支持导出 Tenet 轨迹）
    local ret = Trace.call(signFn, { inputPtr, 16 }, {
        range = { mod.base, mod.endAddr },
        excludeSystem = true, -- 自动跳过 libc 等外部库插桩
        traceFile = "/data/data/<pkg>/files/sign_trace.log",
        format = "tenet", -- 或 "text"
        maxInsn = 2000000,
        onCall = function(ev)
            -- ev.from, ev.target, ev.lr, ev.args[1..4]
            Log.i("[Call]", tostring(ev.target))
        end,
        onMemWrite = function(ev)
            -- ev.pc, ev.addr, ev.size, ev.val
        end,
    })

    -- 2. （可选进阶）一次性替换/包装目标函数下一次真实调用的 Trace（自动还原）
    local h = Trace.hookNext(signFn, {
        range = { mod.base, mod.endAddr },
        traceFile = "/data/data/<pkg>/files/next_call.log",
    })
end)
```

---

## 3. 验收标准

1. `nm -D libsplyra_trace.so` 确认：仅导出 `splyra_plugin_init`/`splyra_plugin_meta`/`splyra_plugin_deinit`，零 LuaJIT 符号依赖。
2. 跨平台构建脚本（自动获取/编译 Android `arm64-v8a` QBDI）与 GitHub Actions CI 工作流（产出台 zip + `SHA256SUMS.txt`）构建成功。
3. 真机（或 Android 进程内）实测追踪一个带内部循环/分支与内存写入的 C 函数：
   - 确认原 `.text` 页无修改、`/proc/self/maps` 原代码页权限保持 `r-xp`；
   - `Trace.call` 返回值与原函数完全一致；
   - 生成的 `traceFile`（含 Tenet 格式）包含准确每步寄存器/内存访问变化且性能可控（数万条指令 < 1 秒落盘完成）；
   - 提供 `Trace.lua` LuaLS 类型存根与 API 文档章节。

---

## 4. 直接派发给 Agent 的提示词（Copy-Paste Dispatch Prompt）

```markdown
你是动态二进制插桩（DBI）与 Android 原生 C++ 研发工程师。请先阅读主仓 `Splyra` 的 `AGENTS.md`（全部红线）、`app/src/main/native/include/splyra_plugin.h` 与 `doc/agents/05-splyra-trace.md`。

你的任务是从零构建独立仓库 `splyra-trace`（`github.com/splyra-dev/splyra-trace`），基于 QBDI（ARM64 Android 静态库 `libQBDI.a`）为 Splyra 提供无需 Root/KPM、零改原 `.text` 字节的动态指令与内存追踪插件 `require("Trace")`。

核心要求：
1. 通过 `splyra_plugin.h`（v1）注册插件，**绝不静态或动态链接 LuaJIT**；仅导出 `splyra_plugin_init`/`splyra_plugin_meta`/`splyra_plugin_deinit`。
2. 核心热路径（指令/内存回调过滤、`range` / `excludeSystem` 范围控制、`maxInsn` 上限保护、Tenet/文本轨迹高速缓冲写盘）全部留在原生 C++ 层实现，避免逐条指令回调 Lua VM 导致卡死或 ANR。
3. 暴露 `Trace.isAvailable()`、`Trace.call(addr, args, opts)`（支持 `onCall` / `onMemRead` / `onMemWrite` / `traceFile` / `format = "tenet" | "text"`）、`Trace.hookNext(...)`（如结合或提示与主仓协同边界），并接入 `host->register_reset_cb` 清理状态。
4. 仓库需包含自动化构建脚本（获取或编译 `libQBDI.a`）、GitHub Actions 发布流水线（输出 `libsplyra_trace.so` + `SHA256SUMS.txt`）、`Trace.lua` 存根与 API 文档，以及真实 ARM64 函数（含分支/内存读写）的轨迹导出实测与 `nm -D` 符号审计结果，按 `AGENTS.md` 第 7 节格式提交交接验收报告。
```
