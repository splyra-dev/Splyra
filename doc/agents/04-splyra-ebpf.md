# 任务 04：独立零注入 eBPF 观测仓库 `splyra-ebpf`

- **负责仓库**：`github.com/splyra-dev/splyra-ebpf`（独立插件仓库，通过 `splyra_plugin.h` 接入 `Splyra`）
- **优先级**：P2（Wave 2 — 依赖任务 `00` 冻结 `splyra_plugin.h` 与 `:app` Host Sandbox）
- **产物形式**：`libsplyra_ebpf.so` + 内嵌/配套预编译通用 CO-RE eBPF 字节码 `splyra_probe.bpf.o`，Lua 侧暴露 `require("Ebpf")`

---

## 1. 背景与目标

`Kernel`（KPM）仅支持 APatch，而广大的 **Magisk 与原版 KernelSU** 用户无法加载 `.kpm`。
Android 12+（Kernel 5.10+ / GKI）原生具备 eBPF 能力。参照 `eDBG` / `eCapture` 的成熟架构：**开发机预先编好一份通用 CO-RE eBPF 探针字节码 `.o`（手机端不需要装 LLVM 编译器）**，由运行时 `libbpf`（通过 `splyra_plugin.h` 绑定给 Lua）加载到内核，利用 **BPF Map** 动态接收 Lua 下发的规则，通过 **BPF RingBuf** 把抓取事件实时吐给运行在 Splyra `:app` Host Sandbox 里的 Lua 脚本——实现 **0 注入目标进程、全 Root 框架通用、绝不内核 Panic** 的外部观测与 HTTPS 明文抓取！

---

## 2. 技术设计与 Android 现实边界（必读）

### 2.1 Android GKI eBPF 的真实权限与能力边界
- **必须正视的内核约束**：
  1. `uprobe` 在现代 Android 内核上属于**观测型探针**，只能只读采集寄存器（`pt_regs`）和读取用户态内存（`bpf_probe_read_user`），**无法像 KPM 或 `Native.attach` 那样原地修改寄存器跳过函数执行**（不要虚构做不到的写寄存器功能！）。
  2. 需要 **Root 权限**（或者 SELinux / bpf caps），因此**主要运行在 `:app` 宿主进程中（以 `su` / `libsu` RootService 或已获 Root 上下文执行加载，或宿主通过本地守护进程转发 RingBuf）**——注意设计架构时**优先理清 Root 上下文链路**！
     - *重要实现细节*：普通 Android `:app` 进程即便设备已 Root，未提权前自己 `bpf()` 系统调用仍会被 SELinux / `CAP_BPF` 拒绝！必须考虑两条可用路径之一：
       - **路径 A（推荐，最稳定）**：将 eBPF 加载/轮询封装为一个随附的小型 Root helper 二进制 `splyra_ebpf_daemon`（通过 `su` 拉起，走 Unix Socket / pipe 把结构化事件流发回 `libsplyra_ebpf.so` 的后台读取线程）；
       - **路径 B**：在 `root_service` 进程内直接 `bpf()` 加载并把 ringbuf fd 通过 Binder `ParcelFileDescriptor` 传给插件。
       - （请在开始编码前选定路径 A 并在设计中明确，因为路径 A 跨 Magisk / KSU / APatch 最通用，不挑 SELinux 策略！）
  3. 需要检查设备内核支持：`CONFIG_BPF=y`、`CONFIG_BPF_SYSCALL=y`、`CONFIG_UPROBE_EVENTS=y`、`CONFIG_DEBUG_INFO_BTF=y`（无 BTF 的旧内核优雅降级，`Ebpf.isAvailable()` 返回 `false` 并给出明确原因）。

### 2.2 通用 CO-RE 探针设计与动态规则下发
- **eBPF 探针（`bpf/splyra_probe.bpf.c`，`clang -target bpf -O2 -g` 编译）**：
  - 使用通用 **uprobe / uretprobe** 挂载点 + BPF HashMap 配置表 `rules_map`（key = `cookie` / probe id，value = 目标 `tgid`、是否读取指针字节 `read_reg` / `len_reg`、max_bytes 等配置）。
  - 命中后向 `BPF_MAP_TYPE_RINGBUF` 写入定长/紧凑事件结构：`rule_id`, `ts_ns`, `tgid`, `tid`, `is_ret`, `regs[0..7]` / `sp` / `pc` / `lr` + 可选用户态数据切片（如抓 `SSL_write(ssl, buf, num)` 时直接读取 `x1` 指向的 `min(x2, MAX_CAP)` 明文字节！）。
  - 这样 **只编 1 个 `.bpf.o` 就能动态支持任意多个模块/偏移的 uprobe 与抓包规则**。
- **用户态插件桥（`libsplyra_ebpf.so`）**：
  - 实现 `splyra_plugin_init`（不携带 LuaJIT）。
  - 管理包/PID → 设备文件真实路径 + 偏移解析（自动读取 `/proc/<pid>/maps` 查找 `"libssl.so"` 等目标 ELF 的实际文件偏移与磁盘路径，供 `uprobe` 挂载！）。
  - 后台线程读取事件并加 `host->lock_lua()` 投递给 Lua 回调，返回统一 `HookHandle`（`:enable()` / `:unhook()`）并接入 `host->register_reset_cb()`。

### 2.3 目标 Lua API（极简草案）
```lua
local Ebpf = require("Ebpf")
local available, reason = Ebpf.isAvailable()
if not available then
    Log.w("Ebpf unavailable:", reason)
    return
end

local sess = assert(Ebpf.attachPid(targetPid)) -- 或 Ebpf.attachPackage("com.target.app")

-- 1. 免证书直抓 HTTPS 明文（SSL_write / SSL_read）
local h1 = sess:uprobe("libssl.so", "SSL_write", {
    captureBytes = { ptrReg = "x1", lenReg = "x2", maxLen = 4096 },
}, function(ev)
    Log.i("[SSL_write]", ev.tid, ev.data)
end)

-- 2. 任意偏移无痕只读断点
local h2 = sess:uprobe("libil2cpp.so", 0x1A2B3C, function(ev)
    Log.i("[Hit]", "pc=", tostring(ev.pc), "x0=", tostring(ev.regs.x0))
end)

h1:enable(false)
h1:unhook()
sess:close()
```

---

## 3. 验收标准

1. `nm -D libsplyra_ebpf.so` 确认零 LuaJIT 导出/依赖，严格遵循 `splyra_plugin.h` ABI v1；若采用 Root helper 模式，附带静态/PIE helper 构建产物并保持零个人路径。
2. 提供完整 CO-RE eBPF 编译脚本（`clang -target bpf` + `bpftool` skeleton 或内嵌 `.bpf.o`）与 GitHub Actions CI 工作流，产出台 zip + `SHA256SUMS.txt`。
3. 在不支持 eBPF 或无 Root 的设备上实测：`Ebpf.isAvailable()` 返回 `(false, <清晰原因>)`，绝不崩溃。
4. 在支持 eBPF 的 Android 12+（5.10/6.1）真机上实测：从外部 Zero-Injection 挂载任意测试进程（例如抓 `libc.so` `write` 或 `libssl.so` `SSL_write` 或测试 `.so` 导出符号），确认目标进程 `TracerPid == 0`、无注入、能准确收到事件与捕获的字节内容，且 `sess:close()` / `Splyra.reset()` 后内核 uprobe 与 BPF Map 全部清理干净不残留。

---

## 4. 直接派发给 Agent 的提示词（Copy-Paste Dispatch Prompt）

```markdown
你是 Android eBPF / CO-RE 与 C/Zig 系统编程工程师。请先阅读主仓 `Splyra` 的 `AGENTS.md`、`app/src/main/native/include/splyra_plugin.h` 与 `doc/agents/04-splyra-ebpf.md`。

你的任务是从零构建独立仓库 `splyra-ebpf`（`github.com/splyra-dev/splyra-ebpf`），基于预编译通用 CO-RE `.bpf.o` 探针 + `libbpf` + BPF Map/RingBuf，为 Splyra 提供跨 Magisk / KernelSU / APatch 的零注入观测插件 `require("Ebpf")`。

核心要求：
1. **严格区分权限上下文**：Splyra `:app` 宿主自身进程在非特权 UID 下无法直接调 `bpf()`，请设计并实现干净的 Root 执行通道（如随插件携带的轻量 `splyra_ebpf_daemon` 通过 `su` 提权加载 `splyra_probe.bpf.o` 并经本地 socket 回传 RingBuf 事件），避免被 SELinux 卡死；无 Root 或内核不支持 BTF/uprobe 时 `Ebpf.isAvailable()` 必须优雅返回 `false, reason`。
2. **通用 CO-RE 探针**：仅预先编译 1 份通用 uprobe/uretprobe 探针（由 BPF Map 下发规则、`captureBytes` 指针/长度寄存器捕获用户态数据切片），支持 `/proc/<pid>/maps` 文件路径与偏移解析，向 Lua 提供 `Ebpf.attachPid` / `sess:uprobe(module, symOrOffset, [opts], cb)` / `HookHandle` / `Splyra.reset()` 清理。
3. **插件 ABI 规范**：通过 `splyra_plugin.h`（v1）注册模块，绝不链接 LuaJIT；后台读取线程回调 Lua 前必须使用 `host->lock_lua()` / `host->unlock_lua()`；64 位指针使用 `host->push_ptr`。
4. 实事求是说明 Android eBPF `uprobe` 的只读观测边界（不篡改指令流/寄存器）；输出编译流水线（GitHub Actions）、`Ebpf.lua` 存根、API 文档，以及真机测试与 `nm -D` 审计结果，按 `AGENTS.md` 第 7 节格式提交交接验收报告。
```
