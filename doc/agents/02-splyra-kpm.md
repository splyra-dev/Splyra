# 任务 02：独立内核驱动仓 `splyra-kpm`（Batch 3）

- **负责仓库**：`github.com/splyra-dev/splyra-kpm`（独立维护；本仓不再包含 KPM C 源码、构建器或发布工作流）
- **主仓对接点**：`app/src/main/native/src/lua_api/kernel_lib.zig`、`app/src/main/java/com/kulipai/splyra/runtime/KpmBridgeController.kt`
- **优先级**：P0

## 1. 当前边界与目标

KPM 源码、跨平台构建器、PoC 客户端、ABI 头文件和 Release CI 已迁至 `splyra-dev/splyra-kpm`。请在该独立仓库开发；主仓只维护 Lua/Android 对接层及必要文档，不复制 KPM 源码回来。

接续推进 Batch 3：
1. `watchHw` 通过 userspace `/proc/self/task` 存量枚举 + KPM `wake_up_new_task` Hook 完成全线程组挂载；
2. **不在 KPM 实现属性伪装命令**：Android 属性视图由主仓 `Native.spoofProps` Hook Bionic `__system_property_get` 实现，边界见 API 文档；
3. 评估并实现 `CMD_NET_*`，覆盖 `socket` / `connect` / `sendto` / `recvfrom` 观测或重定向，并增加 PoC 命令行测试入口。

新增命令必须在独立仓 `include/splyra_kpm_abi.h` 分配未使用编号，保持 `1..25`、`0x100..0x103` 永不重排；当前 `26` 为 syscall 参数改写、`27` 为 HWBP 同规则 TID attach，并同步核对主仓 `kernel_lib.zig` 的结构布局。HWBP 规则最多 16 条，binding 表 256 项；全线程 attach 失败必须回滚，所有 sleeping kernel API 均在 `bridge_lock` 外调用。

## 2. 内核约束

- 保留 `-nostdinc -ffreestanding -fno-builtin -mgeneral-regs-only -ffixed-x18 -mno-outline-atomics -fno-stack-protector -fno-pic -fno-pie`。
- `llvm-nm -u` 不得包含 `__aarch64_*`、`__stack_chk_*`、裸 `memcpy` / `memset` / `memmove` / `memcmp`、`kf___task_pid_nr_ns`；`llvm-readelf -S` 不得出现 `.rodata.cst16`。
- `unregister_hw_breakpoint()`、`vmalloc()`、`vfree()`、`access_process_vm()` 等可睡眠函数不得在 `bridge_lock` 自旋锁内调用。
- ARM64 HWBP 主路径保持 `perf_bp_event`，`hwbp_mode = 3`；命中本模块断点时设置 `args->skip_origin = 1`。
- 构建脚本与 CI 禁止包含开发者本机绝对路径。

## 3. 验收

在 `splyra-kpm` 仓库运行 `python3 kpm/build.py clean all`、`python3 -m unittest discover -s tests -v`，并验证 ABI、符号和 section 审计。真机报告需注明设备、Android/Linux 内核、Root/KPM host 类型及 PoC 输出；未能实测的内容需明确标记，不能以构建通过代替内核运行验证。

Release 使用 `vX.Y.Z` tag，产物命名 `splyra_bridge-<ver>.kpm` 并附 `SHA256SUMS.txt`。Telegram 通知所需 GitHub Actions 配置为 Secret `TELEGRAM_BOT_TOKEN` 与可选 Variable `TELEGRAM_CHAT_ID`（默认 `@Splyra`）。
