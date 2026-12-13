# Splyra TODO List

## 1. 共享模块市场（Splyra Modules Repo）
- [ ] 建立模块索引仓库（支持「`modules/<id>/` 源码直投托管」与「`external/<id>.json` 外链作者 GitHub Release 自动同步」双模式）
- [ ] 编写 `build_repo.py` 与 GitHub Actions 工作流（PR 校验 `splyra.json`/Lua 语法与明文源码限制、自动打包 `.sly`、计算 SHA-256、静态扫描 `require(...)` 生成 `capabilities`、分层输出 `index.json` + `details/<id>.json` 到 `gh-pages`）
- [ ] 接入 Cloudflare Pages / 自定义镜像分发与 App 内多仓库源管理
- [ ] 解锁客户端 `SplyraTab.REPO` 页面（搜索、标签筛选、「仅看本机已安装应用适配」过滤、Markdown 详情页渲染、SHA-256 校验一键导入、本地项目版本更新提示）

## 2. CLI 多语言支持（i18n）
- [ ] 为 `splyra` Python CLI 抽离提示文案与帮助文本
- [ ] 支持按系统 `LANG` / `LC_ALL` 自动检测中/英文，并提供显式语言切换选项（如 `--lang` / 环境变量）

## 3. 多架构支持（非 `arm64-v8a`）
- [ ] 补全 `armeabi-v7a`（及可选模拟器 `x86_64` / `x86`）原生 Zig 编译与 ABI 适配验证
- [ ] 适配不同架构下的内联 Hook 跳板、ARM32/Thumb 指令处理、离线反汇编与栈回溯支持
- [ ] 完善独立模块 Stub APK 与 CLI 多 ABI 检测/打包分发逻辑

## 4. KernelPatch / KPM 内核能力集成
- [x] Phase 1：建立零 SuperKey 控制面与数据面闭环：`splyra_bridge.kpm` v0.2.0（Root 独占 `prctl` 管理指令 + `do_exit` 退出自动回收）、`libsu` (`core` + `service`) `KpmRootService`、RemoteFile `splyra_kp_token_<pkg>` 免手输自动下发注入、设置页 KPM 状态卡片及 `splyra-kpm` 独立仓库自动构建发布与 Telegram 推送
- [x] Phase 2：补齐高频反检测与环境伪装封装（`openat2`/`faccessat2`/`readlinkat`/`getdents64` 目录隐身、路径重定向、`/proc/self/maps` 与 `status` `TracerPid` 实时过滤、`blockPtrace` / `blockSelfKill`）
- [x] Phase 3：通用 Syscall 规则引擎与无锁 RingBuffer 异步事件流（`Kernel.traceSyscall` / `Kernel.hookSyscall`，支持追踪内联 `svc #0`）
- [x] Phase 4：无痕页表/MM 内存读写（`Kernel.readMem` / `Kernel.writeMem`）与 ARM64 硬件断点（`Kernel.watchHw`，零改 `.text` 字节规避 CRC 校验）
- [x] Phase 4.5（v0.6.1）：关键修复与契约对齐（`traceSyscall` `pc`/`lr`/`sp` 与 `ev.regs` 视图、RingBuffer 扩容 512 / `str` 256B 保留尾部、`watchHw` 多寄存器 `setRegs` 含 `pc="lr"` 与映射地址探针、`statx`/`inotify_add_watch`/`mountinfo` 补齐、进程级 `Kernel.clear()` 隔离、全 `Kernel` 句柄对齐 `HookHandle`）
- [x] Phase 5A（v0.7.0）：实战反检测与无痕修改能力补齐（`Kernel.diag()` 硬件槽位与 32 条诊断环形日志、`Kernel.hideFd` 与 `redirectPath` 联动 `readlinkat("/proc/*/fd/*")` 原始路径还原、`Kernel.spoofUname`、基于 `FOLL_FORCE` COW 的 `Kernel.patchBytes`/`patchHex`/`nop`/`retBool`/`retInt`、`Kernel.scanMem` 支持 `---p` 保护段扫描）
- [ ] Phase 5B（Batch 3 规划）：Kernel 与 Dart/Blutter 进阶能力
  - [x] Lua `Kernel.*` 规则全 UID 作用域（`{ scope = "uid" }` / `{ allUid = true }`）
  - [x] `Native.attach` ARM64 全寄存器现场保存 + `ctx:reg`/`setReg`/`regs`（兼容 Dart AOT / Blutter `x15`/`x22`/`x26`/`x27`/`x28`）
  - [ ] 进程内 Bionic 属性伪装 `Native.spoofProps` 已实现：Hook `__system_property_get`；待真机验证；不属于 KPM，不覆盖 `read_callback`、Java 缓存或直接读取 prop_area
  - [ ] 网络/Socket 结构化监控与安全重定向：当前主仓已有 `Kernel.traceNet`（原始 syscall 参数）与 `Kernel.redirectConnect`（静态 sockaddr 指针替换）初版；待补 sockaddr 捕获/解析、地址结构复制、IPv4/IPv6 验证、输出 buffer 观测及真机测试
  - [ ] `Kernel.watchHw(..., { allThreads = true })` 部分内核全线程覆盖受限：先装新线程 Hook，再枚举存量 `/proc/self/task`，同 ruleId 幂等去重；缺少可用 `put_task_struct` 时跳过存量跨线程 attach，并通过 `allThreadsComplete` / `threadsSkipped` 与 WARN 明示；16 条规则 / 256 个 binding 上限；待安全 task 引用方案与压力验证
  - [x] `Kernel.hookSyscall` 静态参数寄存器改写：新增 ABI 命令 26 / `setArgs`，支持按条件将固定值写入 `x0..x5`；不支持 syscall 上下文同步 Lua 回调，也不复制指针所指数据
  - [ ] `Blutter` / Dart AOT 上层 Lua 辅助模块封装（对象池 PP / 压缩指针 `HEAP_BASE` / Dart 栈 `x15` 解析）(群友大佬做了一个Blutter分支https://github.com/xingluo233/blutter，如果他还缺少什么功能可以做一些，否则就没必重复造轮子了)
