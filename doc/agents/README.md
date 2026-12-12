# Splyra 多仓库并行 Agent 派发指南 (`doc/agents/`)

本目录把 Splyra 下一阶段的重型能力与多仓库拆解任务，整理成**可直接复制给 0 上下文 Agent 使用的独立任务包**。每个任务包均已对齐仓库根 [AGENTS.md](../../AGENTS.md) 中的架构不变量与交接标准。

---

## 1. 仓库拓扑与并行派发策略

```mermaid
flowchart LR
    subgraph Main["github.com/splyra-dev/Splyra (主仓)"]
        P0["00: splyra_plugin.h + 懒加载 + Host Sandbox"]
        P1["01: Syscall (seccomp-bpf) + watchWrite 统一路由"]
    end

    subgraph Plugins["独立仓库 (并行开发)"]
        P2["02: splyra-kpm (KPM 内核驱动仓)"]
        P3["03: splyra-emu (Unicorn 模拟仓)"]
        P4["04: splyra-ebpf (CO-RE eBPF 零注入观测仓)"]
        P5["05: splyra-trace (QBDI 动态追踪仓)"]
    end

    P0 -->|"冻结 SplyraHostApi v1"| P3
    P0 -->|"冻结 SplyraHostApi v1"| P4
    P0 -->|"冻结 SplyraHostApi v1"| P5
    P2 -->|"独立 prctl/ABI 契约"| P1
```

### 推荐执行节奏（先基建，后并发，避免返工）
1. **Wave 1（立即启动）**
   - **`00-plugin-abi-and-sandbox.md`**（在主仓冻结 `splyra_plugin.h`、实现 `dlopen` 插件注册与 `:app` 宿主实验室窗口）
   - **`02-splyra-kpm.md`**（在独立 `splyra-kpm` 仓库迭代内核驱动与 Batch 3 能力，**与主仓 `splyra_plugin.h` 解耦，可与 Wave 1 并行启动！**）
2. **Wave 2（`splyra_plugin.h` v1 冻结后，完全并行开 3~4 个独立窗口）**
   - **`01-syscall-seccomp.md`**（主仓纯 Zig ~20KB，独立分支开发）
   - **`03-splyra-emu.md`**（`splyra-emu` 独立仓，免 Root 即可运行）
   - **`04-splyra-ebpf.md`**（`splyra-ebpf` 独立仓，服务 Magisk/KSU 零注入观测）
   - **`05-splyra-trace.md`**（`splyra-trace` 独立仓，专治 OLLVM/VMP 指令追踪）

---

## 2. 任务包索引

| 文档 | 目标仓库 | 核心产出 | 优先级 | 建议并发阶段 |
|---|---|---|---|---|
| [00-plugin-abi-and-sandbox.md](00-plugin-abi-and-sandbox.md) | `Splyra`（主仓） | `splyra_plugin.h`、懒加载插件加载器、`:app` Host Sandbox 窗口 | P0 | Wave 1 |
| [01-syscall-seccomp.md](01-syscall-seccomp.md) | `Splyra`（主仓） | `require("Syscall")`（`seccomp-bpf`+`SIGSYS`）、`Native.watchWrite/Read` 智能路由 | P1 | Wave 2 |
| [02-splyra-kpm.md](02-splyra-kpm.md) | `splyra-kpm` | 独立仓内核能力迭代、`splyra_kpm_abi.h`、Batch 3（`spoofProps`/`traceNet`/多线程 HWBP） | P0 | Wave 1 |
| [03-splyra-emu.md](03-splyra-emu.md) | `splyra-emu` | `libsplyra_emu.so`（Unicorn ARM64 ELF 加载 + `stubImport`）、`require("Emu")` | P1 | Wave 2 |
| [04-splyra-ebpf.md](04-splyra-ebpf.md) | `splyra-ebpf` | 通用 CO-RE `.o` 探针 + `libbpf`、`libsplyra_ebpf.so`、`require("Ebpf")` | P2 | Wave 2 |
| [05-splyra-trace.md](05-splyra-trace.md) | `splyra-trace` | QBDI ARM64 追踪引擎、`libsplyra_trace.so`、`require("Trace")`（支持 Tenet 导出） | P2 | Wave 2 |

---

## 3. 主 Agent（验收官）统一审查清单

当任一子 Agent 提交“交接验收报告”时，按下列 6 项逐条核验后再允许合入或发布：

1. **符号与体积审计**：插件 `.so` 绝不能静态链接 `libluajit.a`（`nm -D` 不得导出 `lua_*`/`luaL_*`）；主仓 `:stub` APK 不得引入重型扩展（体积保持精简）；KPM 必须 `llvm-nm -u` 无 `__aarch64_*`/`__stack_chk_*`、无 `.rodata.cst16`。
2. **ABI 一致性**：插件校验 `host->abi_version >= SPLYRA_PLUGIN_ABI_VERSION` 与 `struct_size`；仅导出 `splyra_plugin_init` / `splyra_plugin_meta` / `splyra_plugin_deinit`。
3. **优雅降级**：环境不满足（无 Root / 非 arm64 / 缺插件 `.so` / 缺 KPM）时，模块可安全 `require`，`isAvailable()` 返回 `false`，调用功能返回 `(nil, err)` 而不崩进程。
4. **指针与并发安全**：64 位地址统一走 `push_ptr` / `try_read_ptr`（禁止 `double` 截断）；后台线程回调 Lua 前必须 `host->lock_lua()` / `host->unlock_lua()`；同步信号处理器内禁止调用 LuaJIT。
5. **契约对齐**：句柄统一 `:enable([bool])`/`:isEnabled()`/`:unhook()`/`:isUnhooked()`/`:remove()`；接入 `host->register_reset_cb()` 保证 `Splyra.reset()` 自动清理。
6. **文档与校验命令实跑**：所有声称通过的构建、单测、符号审计、`diff -u doc/api.md doc/splyra-hook/references/api.md` 与 `python3 tests/test_splyra_cli.py -q` 必须真实复核且零个人路径残留。
