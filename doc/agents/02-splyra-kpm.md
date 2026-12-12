# 任务 02：独立内核驱动仓 `splyra-kpm`（拆分与 Batch 3 进阶能力）

- **负责仓库**：`github.com/splyra-dev/splyra-kpm`（从主仓 `kpm/` 独立迁出，主仓 `kernel_lib.zig` 与 App 仅引用其释放的 `.kpm` 产物与共享 ABI 头文件）
- **优先级**：P0（Wave 1 — 与 `Splyra` 主仓任务 `00` 解耦，可立刻并行）

---

## 1. 背景与目标

当前主仓 `kpm/` 目录已稳定跑通 `v0.7.1`（覆盖会话隔离、路径隐藏/重定向、Maps/FD/Uname 伪装、反反调试策略、通用 Syscall 规则引擎与 RingBuffer 512 槽位、页表 `readMem`/`writeMem`/COW 热补丁、`watchHw` 基于 `perf_bp_event` 在 6.1 内核实测全通过，以及跨平台 `kpm/build.py`）。

将 `kpm/` 抽离为 **`github.com/splyra-dev/splyra-kpm`** 独立仓库，目标分为两阶段：
- **Phase A（仓库拆分与 ABI 契约抽离）**：完整迁移现有 `kpm/*.c`、`kpm.lds`、`build.py`、`Makefile`、`poc_client.c`、`tests/test_kpm_build.py` 与 `.github/workflows/release-kpm.yml`，把 prctl 命令号/结构体边界抽成独立 MIT 头文件 `include/splyra_kpm_abi.h`（供 `Splyra` 主仓 `kernel_lib.zig` 对齐同步）。
- **Phase B（Batch 3 内核级能力扩展）**：
  1. **`watchHw` 全线程组与新线程自动继承**：补充 `tid = -1` / `allThreads` 支持（遍历线程组并在 `copy_process`/线程唤醒点为同 TGID 新建线程自动挂上对应硬件断点）。
  2. **内核态系统属性伪装（`CMD_PROP_SPOOF`）**：拦截 `__system_property_*` / `/dev/__properties__` 或属性相关读写映射，支持伪装 `ro.debuggable` / `ro.build.*` 等环境指纹。
  3. **内核态网络/Socket 监控与重定向（`CMD_NET_*`）**：跟踪/拦截 `socket` / `connect` / `sendto` / `recvfrom`（支持记录源 `pc`/`lr` 与目标 IP/端口重写）。

---

## 2. 技术约束与红线（不可违背）

1. **内核态编译红线**：
   - 使用 `build.py` 跨平台编译，严禁恢复任何写死个人路径或 `linux-x86_64` 假设；`KP_DIR` 默认走仓库内 gitignore 缓存 `.cache/KernelPatch`。
   - 必须保留 `-nostdinc -ffreestanding -fno-builtin -mgeneral-regs-only -ffixed-x18 -mno-outline-atomics -fno-stack-protector -fno-pic -fno-pie`。
   - **禁止** NEON/FP 指令、**禁止** `.rodata.cst16` 常量池、**禁止** `llvm-nm -u` 出现 `__aarch64_*` / `__stack_chk_*` / 裸 `memcpy` / `memset` / `memmove` / `memcmp` / `kf___task_pid_nr_ns`。
2. **锁与睡眠 API 边界**：
   - `unregister_hw_breakpoint`、`vmalloc`、`vfree`、`access_process_vm` **绝对禁止在持有自旋锁（`bridge_lock`）期间调用**。
   - **HWBP 捕获路径**：ARM64 上必须以 `perf_bp_event`（`hwbp_mode = 3`）为主 Hook，匹配到本模块断点时设置 `args->skip_origin = 1`；禁止改回以 `perf_event_output_forward` 为默认主钩子。
3. **跨仓兼容协议**：
   - 所有新增 `prctl` 命令必须保证向后兼容 `v0.7.1` 已分配命令号（`1..25` 与 `0x100..0x103` 不可复用重排）；在 `splyra_kpm_abi.h` 中导出明确的 `SPLYRA_KPM_ABI_VER` 与结构体显式对齐字段（禁止隐式 padding 跨 Zig/C 错位）。
   - `KpmBridgeController.kt` / GitHub Release 下载逻辑依赖产物命名 `splyra_bridge-<ver>.kpm` + `SHA256SUMS.txt`，独立仓发布工作流必须保持该产物命名规范。
4. **许可协议**：遵守 KernelPatch 兼容许可证（根 `LICENSE` 明确标注 GPL-2.0/3.0，其中 `include/splyra_kpm_abi.h` 建议采用 MIT/BSD 双许可，便于 `Splyra` 主仓无缝嵌入对照）。

---

## 3. 交付物与验收标准

1. **独立仓库结构完整可构建**：
   - `python3 build.py clean all`（支持 `--kp-dir` 与自动拉取 `.cache/KernelPatch`）与 `make clean all` 均 0 warning 通过；
   - `python3 tests/test_kpm_build.py -v` 全部通过；
   - CI `.github/workflows/release.yml` 在打 `vX.Y.Z` tag 时自动构建、审计符号并发布 `splyra_bridge-<ver>.kpm` + `SHA256SUMS.txt`。
2. **ABI 契约无漂移**：`include/splyra_kpm_abi.h` 所有结构体大小与 `Splyra` 主仓 `kernel_lib.zig` `comptime { @sizeOf(...) }` 100% 匹配，且通过 `poc_client` 全命令回归（`ping` / `diag` / `mem-read` / `mem-write` / `hwbp-add` / `hwbp-del` / `sc-trace` / 新增 Batch 3 命令）。
3. **真机（Linux 6.1 GKI / APatch 或 KPatch）实测通过**：重点验证 HWBP `mode=3` 全套（`exec` / `watch` / `once` / `setreg(pc="lr")` / 多线程并发命中）以及 Batch 3 新能力，无内核 panic、无泄漏。

---

## 4. 直接派发给 Agent 的提示词（Copy-Paste Dispatch Prompt）

```markdown
你是 KernelPatch / ARM64 Linux 内核模块研发工程师。请先阅读 `Splyra` 主仓的 `AGENTS.md` 与 `doc/agents/02-splyra-kpm.md`（若在独立仓库工作，主仓源码中的 `kpm/` 目录与 `app/src/main/native/src/lua_api/kernel_lib.zig` 是参考原型）。

你的任务是建立并推进独立仓库 `splyra-kpm`（`github.com/splyra-dev/splyra-kpm`）：
1. **仓库独立化与契约抽取**：
   - 从现有 `kpm/` 完整迁移 C 源码（`kpm_core.c`、`kpm_fs.c`、`kpm_antidebug.c`、`kpm_syscall.c`、`kpm_mem.c`、`kpm_hwbp.c`、`kpm_ctrl.c`、`kpm.lds`、`poc_client.c`）、跨平台 Python 构建器（`build.py` + `Makefile` + `test_kpm_build.py`）和 GitHub Release 工作流（输出 `splyra_bridge-<ver>.kpm` 与 `SHA256SUMS.txt`）。
   - 将 prctl 魔数、命令枚举与全部共享结构体抽离为独立头文件 `include/splyra_kpm_abi.h`，保证 `v0.7.1` 已有命令编号 `1..25`、`0x100..0x103` 向后兼容。
2. **核心迭代（Batch 3）**：
   - 补齐 `watchHw` 多线程全线程组挂载与新建子线程自动继承；
   - 按设计优先级推进 `CMD_PROP_SPOOF` 与网络监控/重定向（`socket`/`connect`/`sendto`/`recvfrom`），并为 `poc_client` 补全对应命令行测试入口。

硬性红线：
- 严格保留 `-mgeneral-regs-only -ffixed-x18 -fno-builtin -nostdinc -ffreestanding -mno-outline-atomics`，构建后必须通过 `llvm-nm -u`（无 `__aarch64_*`/`__stack_chk_*`/裸 `memcpy`/`memset`）与 `llvm-readelf -S`（无 `.rodata.cst16`）自动审计。
- 不得在 `bridge_lock` 自旋锁内调用可睡眠内核函数；HWBP 必须保持优先 Hook `perf_bp_event`（mode 3）。
- build.py 与 CI 严禁任何个人本机路径。
- 完成后给出所有编译审计、单测与真机 `poc_client` 验证输出，并整理给主仓 `kernel_lib.zig` 对接新 ABI 的迁移清单，按 `AGENTS.md` 第 7 节格式提交交接验收报告。
```
