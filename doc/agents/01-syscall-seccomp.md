# 任务 01：内置轻量 `Syscall` (`seccomp-bpf`) 与统一 `Native.watchWrite/Read`

- **负责仓库**：`github.com/splyra-dev/Splyra`（主仓原生内核扩展）
- **优先级**：P1（可与独立插件仓并行，依赖极小）
- **建议分支**：`feat/syscall-seccomp`

---

## 1. 背景与目标

现有 `Kernel`（基于 KPM）虽然能完美拦截内联 `svc #0` 与下发硬件观察点，但仅适用于 **APatch / KPatch** 设备；面向广大的 **Magisk、原版 KernelSU 以及免 Root** 用户，需要一套纯用户态、体积极小（目标增量 ≤ 30 KB）、可直接内置进核心 `libsplyra.so` 的轻量兜底能力：
1. **`require("Syscall")` 模块**：基于 `seccomp-bpf` + `SIGSYS`，在用户态直接拦截手工内联 `svc #0` 系统调用（`openat`、`faccessat`、`newfstatat`、`statx`、`readlinkat`、`ptrace` 等）。
2. **统一内存观察点高阶 API `Native.watchWrite(addr, size, cb)` / `Native.watchRead(addr, size, cb)`**：对脚本隐藏底层差异——检测到 KPM 可用时优先自动走 `Kernel.watchHw`（0 开销无痕），不可用时自动降级为 `runtime/watchpoint.zig`（`mprotect` + `SIGSEGV`）。

---

## 2. 技术架构与关键约束

### 2.1 `Syscall`（`seccomp-bpf` + `SIGSYS`）核心机制
- **防无限递归白名单机制（最核心！）**：
  1. 用一小段汇编实现固定单点系统调用跳板 `splyra_raw_syscall6`（包含**唯一一条已知地址的 `svc #0` 指令**）。
  2. 生成 seccomp BPF 规则时，**首条指令先检查 `seccomp_data.instruction_pointer`（ARM64 对应 PC，注意验证该指令位置是否在 `splyra_raw_syscall6` 的 `svc #0` 返回地址精确偏移范围内）**：命中白名单地址直接 **`SECCOMP_RET_ALLOW`** 放行！
  3. 对规则列表中命中的目标 `nr` 返回 **`SECCOMP_RET_TRAP`**（支持后续动态增删内部规则表：要么动态重建局部规则表，要么先对关注的 syscall 集合装 `SECCOMP_RET_TRAP`，未启用规则在 `SIGSYS` 内直接走白名单 `splyra_raw_syscall6` 放行）。
- **Android Bionic 兼容性注意**：
  - Android Zygote/App 进程在启动时**本身已挂载过 Android 系统 seccomp 过滤器**！
  - 追加安装 Splyra 过滤器前必须确认 `prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)`，并调用 `prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog)`（或 `seccomp(SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_TSYNC, &prog)` 同步全线程——注意若部分线程拒绝 TSYNC 应有回退或明确提示）。
  - 注意 `SECCOMP_RET_TRACE` 需要 ptrace，`SECCOMP_RET_TRAP` 无需 ptrace 且触发同步 `SIGSYS`！安装 `sigaction(SIGSYS, ...)` 时保留原有 `old_act`，非 Splyra 关注的 syscall 或未注册线程透传给 `old_act`。
- **信号安全（生死红线！）**：
  - `SIGSYS` 在任意线程同步触发。若直接在该线程内抢全局 `g_lua_lock`，当目标线程刚好持有某把应用锁而主线程/其他线程正在运行 Lua 时有死锁风险，且不能在回调里重入已 Hook 的 libc！
  - 方案：在信号处理器中读取 `ucontext_t` (`uc_mcontext`：ARM64 `regs[8]`=nr、`regs[0..5]`=args、`pc`、`sp`、`regs[30]`=lr)；**快速路径**（字符串前缀隐藏、纯数值过滤/跳过返回 fake ret，不调用 Lua）可直接无锁完成！仅当用户指定 Lua 回调且安全时再通过 `lua_engine.lock()` + `hook_manager.enterLibcBypass()` 分发，或提供无锁声明式规则（`Syscall.hidePath` / `Syscall.hook(nr, { match = ..., skip = true, ret = -2 })`）避免高频热点进 Lua VM。

### 2.2 `Native.watchWrite` / `Native.watchRead` 统一路由
- 参考现有 [watchpoint.zig](../../app/src/main/native/src/runtime/watchpoint.zig) 和 [memory_lib.zig](../../app/src/main/native/src/lua_api/memory_lib.zig)：
  - 检查 `Kernel.isAvailable()` 且硬件断点可用（注意部分旧内核仅注册不触发的问题，支持传 `{ backend = "auto" | "kpm" | "pageguard" }` 显式覆盖！）。
  - 统一回调 `event` 字段：`ev.addr`、`ev.pc`、`ev.lr`、`ev.size`、`ev.backend`（`"kpm"` | `"pageguard"`）、`ev.insn`（反汇编文本）、`ev.backtrace`（可选）；返回统一 `HookHandle`（`:enable()` / `:unhook()`）。

### 2.3 目标 Lua API（极简草案）
```lua
local Syscall = require("Syscall")

Syscall.isSupported() -- boolean
local h = Syscall.hook(Syscall.NR_OPENAT, function(ctx)
    local path = ctx:argStr(1)
    if path and path:find("magisk") then
        return -2 -- 跳过原调用，伪造返回 -ENOENT
    end
    return ctx:proceed() -- 走白名单 svc 放行
end)
-- 高速无锁声明式（不进 Lua VM）
local h2 = Syscall.hook(56, { strArg = 1, match = "frida", skip = true, ret = -2 })
h:enable(false); h:unhook()
```

### 2.4 文件修改范围
- `app/src/main/native/src/runtime/seccomp_syscall.zig`（新增）
- `app/src/main/native/src/lua_api/syscall_lib.zig`（新增）
- `app/src/main/native/src/main.zig`（注册 `Syscall` 模块）
- `app/src/main/native/src/lua_api/native_lib.zig` & `lua_api/helpers.zig`（补充 `Native.watchWrite` / `Native.watchRead` 路由）
- 同步更新：`lua-stubs/Syscall.lua`、`lua-stubs/Native.lua`、`doc/api.md`（同步 `doc/splyra-hook/references/api.md`）、`doc/splyra-hook/SKILL.md`、`doc/splyra-hook/references/cheatsheet.md`。

---

## 3. 验收标准

1. `zig build` 4 ABI 全部编通，ARM64 `libsplyra.so` 体积增量 ≤ 35 KB，`zig build test` 通过（含 seccomp BPF 指令生成与白名单偏移单元测试）。
2. 在 Android 真机免 Root / 非 KPM 进程内，通过手写内联汇编 `svc #0`（或 `syscall(__NR_openat, AT_FDCWD, "/data/local/tmp/secret_probe", O_RDONLY)`）实测被 `Syscall.hook` 拦截并返回 `-2` (`ENOENT`)，且放行 `ctx:proceed()` 不死循环、不崩溃。
3. `Native.watchWrite` 在无 KPM 进程自动走 `pageguard`、在有 KPM 设备支持 `{ backend = "kpm" }` 与 `{ backend = "pageguard" }` 切换，句柄均可 `:enable(false)` / `:unhook()`。
4. `python3 tests/test_splyra_cli.py -q` 与 `diff -u doc/api.md doc/splyra-hook/references/api.md` 全部通过。

---

## 4. 直接派发给 Agent 的提示词（Copy-Paste Dispatch Prompt）

```markdown
你是 Splyra 的 Zig 系统级研发工程师。请先阅读仓库根目录的 `AGENTS.md`（全部红线）与 `doc/agents/01-syscall-seccomp.md`，并参考 `app/src/main/native/src/runtime/watchpoint.zig` 与 `lua_api/kernel_lib.zig`。

你的任务是在 `Splyra` 主仓中实现：
1. 纯 Zig `Syscall` 模块（`seccomp-bpf` + `SIGSYS` + 固定地址白名单 `splyra_raw_syscall6` 跳板）：免 Root、免 KPM 拦截目标进程内联 `svc #0`，支持函数回调（`ctx:arg(i)` / `ctx:argStr(i)` / `ctx:nr()` / `ctx:pc()` / `ctx:proceed()` / `return fake_ret`）与零 VM 切换声明式规则，返回统一 `HookHandle` 并接入 `Splyra.reset()`。
2. 在 `Native` 模块补充统一高层 API `Native.watchWrite` / `Native.watchRead`（默认 `{ backend = "auto" }`：优先复用 `Kernel.watchHw`，不可用时降级到 `watchpoint.zig` 页保护）。

硬性要求：
- 纯 Zig 实现，ARM64 产物增量控制在 35 KB 内；`zig build` 必须保持 4 个 ABI 全编通（非 arm64 若未启用 seccomp 需安全编译并让 `Syscall.isSupported()` 返回 `false`）。
- 严格验证 Zygote 已存在 seccomp filter 下的二次叠加安装（`PR_SET_NO_NEW_PRIVS` + `TSYNC` 处理）及白名单 `instruction_pointer` 精确校验防递归死循环。
- 同步补全 `lua-stubs/`、`doc/api.md`（并保持与 `doc/splyra-hook/references/api.md` 字节一致）、`SKILL.md` 与 `cheatsheet.md`。
- 完成后实跑 `./gradlew :app:assembleDebug :app:testDebugUnitTest`、`zig build test`、`python3 tests/test_splyra_cli.py -q`（有连接设备则加真机内联 svc 验证），并按 `AGENTS.md` 第 7 节提交交接验收报告。
```
