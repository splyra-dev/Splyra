---@meta
---@diagnostic disable: unused-local

-- Splyra `Kernel` 模块类型存根（EmmyLua 注解）
-- 供 `local Kernel = require("Kernel")` 获得补全与类型提示
-- 设备端在 APatch 加载 `splyra_bridge.kpm` 且 Splyra 开启 Root 模式后，会在运行/部署时自动签发并注入会话 Token；
-- 目标脚本通常无需手动调用 `Kernel.setToken()`，也可通过 `KPM_CTL0` 或 `Kernel.setToken()` 手动覆盖。

---@class SplyraKernelRuleHandle
---@field pattern string 当前生效的隐藏路径子串规则
---@field slot integer 内核规则表槽位索引
---@field scope? '"process"'|'"uid"' 规则作用域
---@field allUid? boolean 是否对同 UID 全部进程生效
local KernelRuleHandle = {}

--- 从内核规则表卸载此规则
---@return boolean removed
function KernelRuleHandle:unhook() end

--- KernelRuleHandle:unhook() 的别名
---@return boolean removed
function KernelRuleHandle:remove() end

--- 返回该规则是否已被卸载
---@return boolean
function KernelRuleHandle:isUnhooked() end

--- 暂停/恢复此路径隐藏规则（不传参返回当前启用状态）；兼容 `Ui.HookSwitch`
---@param enable? boolean
---@return boolean ok
function KernelRuleHandle:enable(enable) end

--- 返回该规则是否处于激活状态（未卸载且已启用）
---@return boolean
function KernelRuleHandle:isEnabled() end

---@class SplyraKernelRedirectHandle
---@field from string 原始路径匹配子串
---@field to string 重定向目标路径
---@field slot integer 内核重定向表槽位索引
---@field scope? '"process"'|'"uid"' 规则作用域
---@field allUid? boolean 是否对同 UID 全部进程生效
local KernelRedirectHandle = {}

--- 卸载此路径重定向规则
---@return boolean removed
function KernelRedirectHandle:unhook() end

--- KernelRedirectHandle:unhook() 的别名
---@return boolean removed
function KernelRedirectHandle:remove() end

--- 返回该重定向规则是否已被卸载
---@return boolean
function KernelRedirectHandle:isUnhooked() end

--- 暂停/恢复此路径重定向规则（不传参返回当前启用状态）；兼容 `Ui.HookSwitch`
---@param enable? boolean
---@return boolean ok
function KernelRedirectHandle:enable(enable) end

--- 返回该重定向规则是否处于激活状态
---@return boolean
function KernelRedirectHandle:isEnabled() end

---@class SplyraKernelMapsHandle
---@field keyword? string 单条规则时生效的关键字
---@field keywords? string[] 批量规则时生效的关键字数组
---@field slot? integer 单条规则槽位索引
---@field scope? '"process"'|'"uid"' 规则作用域
---@field allUid? boolean 是否对同 UID 全部进程生效
local KernelMapsHandle = {}

--- 卸载对应的 `/proc/*/maps` 过滤关键字（单条或整批）
---@return boolean removed
function KernelMapsHandle:unhook() end

--- KernelMapsHandle:unhook() 的别名
---@return boolean removed
function KernelMapsHandle:remove() end

--- 返回该 maps 过滤规则是否已被卸载
---@return boolean
function KernelMapsHandle:isUnhooked() end

--- 暂停/恢复此 `/proc/*/maps` 过滤规则；兼容 `Ui.HookSwitch`
---@param enable? boolean
---@return boolean ok
function KernelMapsHandle:enable(enable) end

--- 返回该 maps 过滤规则是否处于激活状态
---@return boolean
function KernelMapsHandle:isEnabled() end

---@class SplyraKernelTraceHandle
---@field ruleIds integer[] 已注册的内核规则 ID 列表
---@field nrs integer[] 监听的 ARM64 syscall 编号列表
---@field scope? '"process"'|'"uid"' 规则作用域
---@field allUid? boolean 是否对同 UID 全部进程生效
local KernelTraceHandle = {}

--- 停止监听并清理对应的内核 syscall 规则与 Lua 回调
---@return boolean removed
function KernelTraceHandle:unhook() end

--- KernelTraceHandle:unhook() 的别名
---@return boolean removed
function KernelTraceHandle:remove() end

--- 返回该追踪规则是否已被卸载
---@return boolean
function KernelTraceHandle:isUnhooked() end

--- 暂停/恢复此 syscall 追踪规则（保留规则槽位）；兼容 `Ui.HookSwitch`
---@param enable? boolean
---@return boolean ok
function KernelTraceHandle:enable(enable) end

--- 返回该追踪规则是否处于激活状态
---@return boolean
function KernelTraceHandle:isEnabled() end

---@class SplyraKernelHookHandle
---@field ruleId integer 已注册的内核规则 ID
---@field nr integer ARM64 syscall 编号
---@field name? string syscall 名称（若在内置映射表中）
---@field scope? '"process"'|'"uid"' 规则作用域
---@field allUid? boolean 是否对同 UID 全部进程生效
local KernelHookHandle = {}

--- 卸载此声明式 syscall hook 规则与回调
---@return boolean removed
function KernelHookHandle:unhook() end

--- KernelHookHandle:unhook() 的别名
---@return boolean removed
function KernelHookHandle:remove() end

--- 返回该 hook 规则是否已被卸载
---@return boolean
function KernelHookHandle:isUnhooked() end

--- 暂停/恢复此 syscall 拦截规则（保留规则槽位）；兼容 `Ui.HookSwitch`
---@param enable? boolean
---@return boolean ok
function KernelHookHandle:enable(enable) end

--- 返回该 hook 规则是否处于激活状态
---@return boolean
function KernelHookHandle:isEnabled() end

---@class SplyraKernelPolicyHandle
---@field scope? '"process"'|'"uid"' 规则作用域
---@field allUid? boolean 是否对同 UID 全部进程生效
local KernelPolicyHandle = {}

--- 永久关闭并解绑此反调试策略
---@return boolean removed
function KernelPolicyHandle:unhook() end

--- KernelPolicyHandle:unhook() 的别名
---@return boolean removed
function KernelPolicyHandle:remove() end

--- 返回该策略句柄是否已被卸载
---@return boolean
function KernelPolicyHandle:isUnhooked() end

--- 开关或查询此反调试策略；兼容 `Ui.HookSwitch`
---@param enable? boolean
---@return boolean ok
function KernelPolicyHandle:enable(enable) end

--- 返回该策略是否处于激活状态
---@return boolean
function KernelPolicyHandle:isEnabled() end

---@class SplyraKernelPolicies
---@field hideTracerPid boolean 是否在 `/proc/*/status` 中伪装 `TracerPid: 0`
---@field blockPtrace boolean 是否拦截 `ptrace` 反调试探测
---@field blockSelfKill boolean 是否拦截针对自身的致命信号 `kill`/`tkill`/`tgkill` 及非零 `exit_group`
---@field blockExitGroup boolean 是否无条件拦截 `exit_group`

---@class SplyraKernelScopeOpts
---@field scope? '"process"'|'"uid"' 规则作用域：默认 `"process"` 仅限当前 TGID；传 `"uid"` 时对同 UID 全部进程（含子 Shell/WebView）生效
---@field allUid? boolean `{ allUid = true }` 等价于 `scope = "uid"`

---@class SplyraKernelSelfKillOpts : SplyraKernelScopeOpts
---@field blockExitGroup? boolean 若为 true 则同时拦截 `exit_group(0)`；默认仅拦非零退出码与致命信号

---@class SplyraKernelEventRegs
---@field x0 number
---@field x1 number
---@field x2 number
---@field x3 number
---@field x4 number
---@field x5 number
---@field sp? SplyraPtr
---@field lr? SplyraPtr
---@field pc? SplyraPtr

---@class SplyraKernelEvent
---@field seq number 全局递增事件序号
---@field tsNs number 单调时钟纳秒时间戳
---@field ruleId integer 命中的规则 ID
---@field kind '"trace"'|'"hook"'|'"hwbp"' 事件类型
---@field nr integer ARM64 syscall 编号（`hwbp` 事件为类型枚举 `1=R/2=W/3=RW/4=X`）
---@field name? string syscall 名称
---@field mode? '"r"'|'"w"'|'"rw"'|'"x"' `hwbp` 事件监听模式
---@field size? integer `hwbp` 事件断点长度（1/2/4/8）
---@field uid integer 进程 UID
---@field tgid integer 进程 TGID (PID)
---@field tid integer 触发线程 TID
---@field args number[] 6 个原始寄存器参数 `args[1]..args[6]`（`x0..x5`）
---@field regs SplyraKernelEventRegs 按名称访问的寄存器视图 `{ x0..x5, sp, lr, pc }`
---@field ret integer 系统调用返回值（`hwbp` 事件同时作为 `pc` 整数形式）
---@field skipped boolean 是否被 `skip` 拦截跳过或 `once` 触发静默
---@field hasRet boolean 是否包含返回值
---@field str? string 若规则指定了字符串参数索引 (`strArg`)，读取到的字符串（最长 255 字节，超长路径自动保留 `...` 尾部文件名）
---@field pc? SplyraPtr 命中时的用户态 PC（`trace`/`hook` 为 `svc #0` 返回地址，`hwbp` 为断点指令地址）
---@field addr? SplyraPtr `hwbp` 监视的目标地址
---@field lr? SplyraPtr 命中时的返回地址（`x30`）
---@field sp? SplyraPtr 命中时的用户态栈指针（`sp`）
---@field hits? integer `hwbp` 累计命中次数

---@class SplyraKernelTraceOpts : SplyraKernelScopeOpts
---@field match? string 字符串子串匹配过滤（需配字符串型 syscall 或显式 `strArg`；`traceNet` 不支持）
---@field strArg? integer 指定读取/匹配第几个参数（0..5，-1 关闭；路径类系统调用默认自动选中；`traceNet` 不支持）
---@field matchArg? integer 精确数值比较第几个参数（0..5）
---@field matchVal? integer 期望匹配的参数数值（支持如 `AT_FDCWD = -100` 等有符号 32 位负值匹配）

---@class SplyraKernelHookOpts : SplyraKernelTraceOpts
---@field skip? boolean 若为 true 则跳过原系统调用直接返回 `ret`
---@field ret? integer 配合 `skip` 或事后篡改返回值
---@field setRet? integer `ret` 的别名（当 `skip` 为 false 时在原 syscall 执行后覆写返回值）
---@field setArgs? table<integer, integer|SplyraPtr|string> 按 0 起始索引静态改写 syscall 参数寄存器 x0..x5；键 0..5，值可为整数、Ptr 或十进制/0x 字符串，不会调用 Lua 回调；可单独使用且默认不产生事件
---@field trace? boolean 命中时是否同时写入异步 RingBuffer 事件流
---@field onMatch? fun(ev: SplyraKernelEvent) 命中回调（自动隐含 `trace = true`）

---@class SplyraKernelRingStats
---@field dropped integer RingBuffer 因满载（容量 512）而覆写丢弃的累计事件数
---@field pending integer 当前尚未被 `pollEvents` / 后台线程消费的积压事件数
---@field capacity integer 当前进程/UID RingBuffer 槽位容量（固定 512）

---@class SplyraKernelMemOpts
---@field pid? integer 可选目标 PID（默认 0/当前进程；跨进程非 Root 仅限同 UID 进程）
---@field force? boolean 写入时是否携带 `FOLL_FORCE`（写只读 `.text` 页需开启，默认 true）

---@class SplyraKernelSetRegOpts
---@field idx? integer|string 寄存器索引（0..32）或寄存器名（`"x0"`..`"x30"`, `"fp"`, `"lr"`, `"sp"`, `"pc"`）
---@field reg? integer|string `idx` 的别名
---@field val integer|SplyraPtr|string 要写入的新寄存器值（当修改 `pc` 时支持 `"lr"` 表示直接跳回 `x30`）

---@class SplyraKernelHwWatchOpts
---@field mode? '"r"'|'"w"'|'"rw"'|'"x"' 断点模式：`"x"` 执行断点，`"w"` 写观察点，`"r"` 读观察点，`"rw"` 读写观察点（默认 `"x"`）
---@field size? integer|1|2|4|8 监控字节长度（`"x"` 固定为 4；地址需对齐到 size，默认 4）
---@field tid? integer 目标线程 TID（默认 0：挂载当前调用线程及主线程）
---@field allThreads? boolean 是否覆盖当前线程组全部线程（先安装新线程继承 Hook，再通过 Bionic opendir/readdir 枚举 `/proc/self/task`；枚举失败或空结果返回 nil, err 并回滚；规则上限 16、全局绑定上限 256；不可与非零 tid 同用）
---@field once? boolean 命中一次后自动静默/回收，避免重复回调（默认 false）
---@field setReg? SplyraKernelSetRegOpts 命中瞬间修改单个 CPU 寄存器（兼容旧写法）
---@field setRegs? table<string|integer, integer|SplyraPtr|string> 命中瞬间同时修改最多 4 个寄存器，如 `{ x0 = 1, pc = "lr" }`
---@field onHit? fun(ev: SplyraKernelEvent) 命中回调（也可直接作为第 2 或第 3 参数传入）

---@class SplyraKernelHwWatchHandle
---@field ruleId integer 已注册的硬件断点规则 ID
---@field addr SplyraPtr 监视地址
---@field mode '"r"'|'"w"'|'"rw"'|'"x"' 断点模式
---@field size integer 监控长度
---@field allThreadsComplete? boolean allThreads 是否完整覆盖成功枚举的存量线程；false 表示有线程因内核能力限制被跳过
---@field threadsSkipped? integer allThreads 枚举时因内核能力限制跳过的线程数
local KernelHwWatchHandle = {}

--- 卸载此硬件断点/观察点并释放调试寄存器槽位
---@return boolean removed
function KernelHwWatchHandle:unhook() end

--- KernelHwWatchHandle:unhook() 的别名
---@return boolean removed
function KernelHwWatchHandle:remove() end

--- 返回该硬件断点是否已被卸载
---@return boolean
function KernelHwWatchHandle:isUnhooked() end

--- 暂停/恢复此硬件断点触发；兼容 `Ui.HookSwitch`
---@param enable? boolean
---@return boolean ok
function KernelHwWatchHandle:enable(enable) end

--- 返回该硬件断点是否处于激活状态
---@return boolean
function KernelHwWatchHandle:isEnabled() end

---@class SplyraKernelDiagHooks
---@field exitHook boolean `do_exit` 进程退出自动清理 Hook 是否就绪
---@field bufOps boolean `read`/`pread64`/`getdents64` 过滤 Hook 是否就绪
---@field memOps boolean `access_process_vm` / `access_remote_vm` 跨进程无痕读写是否就绪
---@field hwbpOps boolean `register_user_hw_breakpoint` 硬件断点 Hook 是否就绪
---@field openat2 boolean `__NR_openat2` Hook 是否就绪
---@field faccessat2 boolean `__NR_faccessat2` Hook 是否就绪
---@field statx boolean `__NR_statx` Hook 是否就绪
---@field inotify boolean `__NR_inotify_add_watch` Hook 是否就绪
---@field uname boolean `__NR_uname` Hook 是否就绪
---@field proxyOps boolean `CMD_ADMIN_GRANT_PROXY` 无注入代理会话支持是否就绪 (`v0.9.0+`)

---@class SplyraKernelDiagInfo
---@field version string KPM 桥接版本号（如 `"0.7.0"`）
---@field kpver integer KernelPatch 版本号
---@field flags integer 诊断能力位掩码
---@field hwbpMode integer 硬件断点内部模式
---@field brpSlots integer ARM64 硬件执行断点槽位数（来自 `ID_AA64DFR0_EL1.BRPs + 1`）
---@field wrpSlots integer ARM64 硬件观察点槽位数（来自 `ID_AA64DFR0_EL1.WRPs + 1`）
---@field ringCap integer 内核事件 RingBuffer 单槽容量
---@field mdscrEl1 integer 当前 CPU `MDSCR_EL1` 调试控制寄存器快照
---@field totalHits integer 累计内核规则/断点命中次数
---@field sessions integer 当前活跃 Session Token 数量
---@field activeRules integer 当前活跃规则总数
---@field logCount integer 诊断日志缓冲区当前条数（最多 32）
---@field logSeq integer 累计诊断日志序号
---@field hooks SplyraKernelDiagHooks 各子系统 Hook 状态表
---@field logs string[] 内核环形诊断日志条目数组（最多 32 条）

---@class SplyraKernelFdHideHandle
---@field pattern string 被隐藏的文件描述符目标路径匹配子串
---@field slot integer 内核规则槽位索引
---@field scope? '"process"'|'"uid"' 规则作用域
---@field allUid? boolean 是否对同 UID 全部进程生效
local KernelFdHideHandle = {}

---@return boolean removed
function KernelFdHideHandle:unhook() end

---@return boolean removed
function KernelFdHideHandle:remove() end

---@return boolean
function KernelFdHideHandle:isUnhooked() end

---@param enable? boolean
---@return boolean ok
function KernelFdHideHandle:enable(enable) end

---@return boolean
function KernelFdHideHandle:isEnabled() end

---@class SplyraKernelUnameOpts : SplyraKernelScopeOpts
---@field sysname? string 伪装 `utsname.sysname`（最多 64 字节）
---@field nodename? string 伪装 `utsname.nodename`（最多 64 字节）
---@field release? string 伪装 `utsname.release`（最多 64 字节）
---@field version? string 伪装 `utsname.version`（最多 64 字节）
---@field machine? string 伪装 `utsname.machine`（最多 64 字节）

---@class SplyraKernelUnameHandle
---@field mask integer 已伪装字段位掩码
---@field slot integer 内核 uname 规则槽位索引
---@field scope? '"process"'|'"uid"' 规则作用域
---@field allUid? boolean 是否对同 UID 全部进程生效
local KernelUnameHandle = {}

---@return boolean removed
function KernelUnameHandle:unhook() end

---@return boolean removed
function KernelUnameHandle:remove() end

---@return boolean
function KernelUnameHandle:isUnhooked() end

---@param enable? boolean
---@return boolean ok
function KernelUnameHandle:enable(enable) end

---@return boolean
function KernelUnameHandle:isEnabled() end

---@class SplyraKernelPatchOpts
---@field pid? integer 目标 PID（默认为 0 表示当前进程）
---@field force? boolean 是否启用 `FOLL_FORCE` COW 写入只读/可执行页（默认 true）
---@field apply? boolean 创建句柄时是否立即写入补丁（默认 true）

---@class SplyraKernelMemoryPatch
---@field addr SplyraPtr 目标虚拟地址
---@field size integer 补丁字节长度（1..64）
---@field pid integer 目标 PID
local KernelMemoryPatch = {}

--- 通过内核态 COW 无痕写入应用此补丁
---@return boolean ok, string|nil err
function KernelMemoryPatch:modify() end

--- 通过内核态 COW 无痕恢复备份的原始字节
---@return boolean ok, string|nil err
function KernelMemoryPatch:restore() end

--- 返回补丁当前是否处于已应用状态
---@return boolean
function KernelMemoryPatch:isApplied() end

--- 兼容 `Ui.HookSwitch`：传 `true`/不传参调用 `:modify()`，传 `false` 调用 `:restore()`
---@param enable? boolean
---@return boolean ok, string|nil err
function KernelMemoryPatch:enable(enable) end

--- 返回补丁当前是否处于启用状态
---@return boolean
function KernelMemoryPatch:isEnabled() end

--- 若已应用则恢复原始字节，并将句柄标记为已卸载
---@return boolean ok, string|nil err
function KernelMemoryPatch:unhook() end

--- KernelMemoryPatch:unhook() 的别名
---@return boolean ok, string|nil err
function KernelMemoryPatch:remove() end

--- 返回该补丁句柄是否已被卸载
---@return boolean
function KernelMemoryPatch:isUnhooked() end

---@class SplyraKernelScanOpts
---@field module? string 按 `/proc/<pid>/maps` 路径子串过滤扫描映射模块
---@field start? SplyraPtr|integer|string 显式起始虚拟地址（需配合 `endAddr`/`end` 或 `size`）
---@field endAddr? SplyraPtr|integer|string 显式结束虚拟地址
---@field size? integer 配合 `start` 使用的扫描字节长度
---@field perms? string 按权限字符过滤（如 `"rx"`、`"r-xp"`）；默认不限权限，连同 `---p` 保护段一并扫描
---@field pid? integer 目标 PID（默认 0 表示当前进程）
---@field limit? integer 最大命中返回数量（默认 64，上限 1024）

--- 基于 KernelPatch (`splyra_bridge.kpm`) 的受控内核级反检测、系统调用追踪与伪装接口
---@class SplyraKernel
local Kernel = {}

--- 手动设置本次会话与 `splyra_bridge.kpm` 握手使用的 64 位十六进制 Session Token（或传 nil 清空）
--- 若已在 Splyra 中开启 Root 模式并部署脚本，引擎会自动注入，无需手动调用
---@param hexStrOrNum string|integer|nil 16 位十六进制 Token 字符串（如 `"0123456789abcdef"`）
---@return boolean ok, string|nil err
function Kernel.setToken(hexStrOrNum) end

--- 获取当前已配置的 Session Token 十六进制字符串，未设置返回 nil
---@return string|nil
function Kernel.getToken() end

--- 检测当前进程 UID 与 Token 是否已通过 `splyra_bridge.kpm` 握手
---@return boolean
function Kernel.isAvailable() end

--- 向 `splyra_bridge.kpm` 发送 Ping 探测并返回内核模块版本信息
---@return string|nil info, string|nil err
function Kernel.ping() end

--- 查询 `splyra_bridge.kpm` 运行时诊断信息：硬件断点槽位数 (`ID_AA64DFR0_EL1`)、`MDSCR_EL1`、
--- 各子系统 Hook 状态以及最近 32 条内核诊断环形日志 (`v0.7.0+`)
---@return SplyraKernelDiagInfo|nil diag, string|nil err
function Kernel.diag() end

--- 将 ARM64 syscall 名称解析为系统调用号（支持常见系统调用）
---@param name string|integer
---@return integer|nil
function Kernel.syscallNr(name) end

--- 将 ARM64 syscall 编号解析为名称
---@param nr integer
---@return string|nil
function Kernel.syscallName(nr) end

--- 在内核 Syscall 层 (`openat`/`openat2`/`faccessat`/`faccessat2`/`newfstatat`/`readlinkat`/`getdents64`)
--- 为当前进程/UID 隐藏路径或目录项；默认绑定当前 TGID，传 `{ scope = "uid" }` 或 `{ allUid = true }` 可对同 UID 全部进程生效；
--- 返回句柄同时会登记到 `Splyra.reset()` 自动清理队列
---@param pattern string 要隐藏的路径/文件名匹配子串（1..63 字节）
---@param opts? SplyraKernelScopeOpts
---@return SplyraKernelRuleHandle|nil handle, string|nil err
function Kernel.hidePath(pattern, opts) end

--- 按匹配子串移除当前进程/UID 的内核路径隐藏规则，返回移除数量
---@param pattern string
---@return integer|nil count, string|nil err
function Kernel.unhidePath(pattern) end

--- 当 `openat`/`openat2`/`faccessat`/`faccessat2`/`newfstatat`/`readlinkat` 命中 `fromPattern` 时，
--- 在内核态将用户态路径参数重写为 `toPath`；句柄会自动登记到 `Splyra.reset()`
---@param fromPattern string 原始路径包含子串（1..63 字节，不含 Tab）
---@param toPath string 重定向后的目标路径（1..191 字节）
---@param opts? SplyraKernelScopeOpts
---@return SplyraKernelRedirectHandle|nil handle, string|nil err
function Kernel.redirectPath(fromPattern, toPath, opts) end

--- 按 `fromPattern` 移除内核路径重定向规则，返回移除数量
---@param fromPattern string
---@return integer|nil count, string|nil err
function Kernel.unredirectPath(fromPattern) end

--- 过滤目标进程读取 `/proc/self/maps`（及 `/proc/<tgid>/maps`、`smaps`）时包含指定关键字的行；
--- 支持传入单个关键字字符串或关键字字符串数组；句柄会自动登记到 `Splyra.reset()`
---@param keywordOrList string|string[] 关键字或关键字数组（每项 1..63 字节）
---@param opts? SplyraKernelScopeOpts
---@return SplyraKernelMapsHandle|nil handle, string|nil err
function Kernel.hideMaps(keywordOrList, opts) end

--- 移除一条 `/proc/*/maps` 过滤关键字，返回移除数量
---@param keyword string
---@return integer|nil count, string|nil err
function Kernel.unhideMaps(keyword) end

--- 隐藏匹配 `pattern` 的 `/proc/*/fd/<n>` 文件描述符与 `readlinkat("/proc/*/fd/<n>")` 符号链接（`v0.7.0+`）；
--- 默认绑定当前 TGID（支持 `{ scope = "uid" }` 全 UID 生效），支持 `Splyra.reset()` / `do_exit` 自动清理
---@param pattern string 文件路径包含子串（1..63 字节）
---@param opts? SplyraKernelScopeOpts
---@return SplyraKernelFdHideHandle|nil handle, string|nil err
function Kernel.hideFd(pattern, opts) end

--- 按匹配子串移除当前进程/UID 的 FD 隐藏规则，返回移除数量（`v0.7.0+`）
---@param pattern string
---@return integer|nil count, string|nil err
function Kernel.unhideFd(pattern) end

--- 在内核态伪装当前进程/UID `__NR_uname` 返回的 `utsname` 字段（`sysname`/`nodename`/`release`/`version`/`machine`）；
--- 支持 `{ scope = "uid" }` 或 `{ allUid = true }` 对同 UID 子进程/Shell 生效，返回统一 `HookHandle`（`v0.7.0+`）
---@param opts SplyraKernelUnameOpts
---@return SplyraKernelUnameHandle|nil handle, string|nil err
function Kernel.spoofUname(opts) end

--- 拦截目标进程读取 `/proc/*/status` 并实时将非零 `TracerPid` 改写为 `0`
---@param enabled? boolean|SplyraKernelScopeOpts 默认为 true；可直接传 opts 表或 `(enabled, opts)`
---@param opts? SplyraKernelScopeOpts
---@return SplyraKernelPolicyHandle|nil handle, string|nil err
function Kernel.hideTracerPid(enabled, opts) end

--- 拦截目标进程内的 `ptrace` 反调试调用（`PTRACE_TRACEME` 伪装成功，`PTRACE_ATTACH`/`PTRACE_SEIZE` 返回 `-EPERM`）
---@param enabled? boolean|SplyraKernelScopeOpts 默认为 true；可直接传 opts 表或 `(enabled, opts)`
---@param opts? SplyraKernelScopeOpts
---@return SplyraKernelPolicyHandle|nil handle, string|nil err
function Kernel.blockPtrace(enabled, opts) end

--- 拦截目标进程针对自身的致命信号（`kill`/`tkill`/`tgkill`）以及非零 `exit_group` 自杀退出
---@param enabled? boolean|SplyraKernelSelfKillOpts 默认为 true；可直接传 opts 表或 `(enabled, opts)`
---@param opts? SplyraKernelSelfKillOpts
---@return SplyraKernelPolicyHandle|nil handle, string|nil err
function Kernel.blockSelfKill(enabled, opts) end

--- 查询当前进程在 `splyra_bridge.kpm` 中生效的反调试策略位图
---@return SplyraKernelPolicies|nil policies, string|nil err
function Kernel.getPolicies() end

--- 通用内核态 Syscall 异步追踪（支持直接捕获内联 `svc #0`）；内核不阻塞等待 Lua，事件通过无锁 RingBuffer 异步投递
---@param nrOrNames integer|string|(integer|string)[]
---@param callback? fun(ev: SplyraKernelEvent)
---@param opts? SplyraKernelTraceOpts
---@return SplyraKernelTraceHandle|nil handle, string|nil err
function Kernel.traceSyscall(nrOrNames, callback, opts) end

--- 通用声明式 Syscall 拦截/篡改（支持条件匹配、静态改写 x0..x5、跳过原系统调用或篡改返回值；不在 syscall 上下文同步执行 Lua）
---@param nrOrName integer|string
---@param opts SplyraKernelHookOpts
---@return SplyraKernelHookHandle|nil handle, string|nil err
function Kernel.hookSyscall(nrOrName, opts) end

--- 异步追踪 socket/connect/sendto/recvfrom syscall；事件中的 args 是原始 x0..x5，不会自动解析/复制 sockaddr 或负载。仅支持 matchArg/matchVal 数值过滤；传入 match/strArg 返回说明性错误
---@param callback? fun(ev: SplyraKernelEvent)
---@param opts? SplyraKernelTraceOpts
---@return SplyraKernelTraceHandle|nil handle, string|nil err
function Kernel.traceNet(callback, opts) end

--- 对指定 socket fd 的 connect syscall 静态替换 sockaddr 指针与长度；目标 sockaddr 必须位于当前目标进程且在句柄存活期间保持有效
---@param fd integer socket 文件描述符
---@param sockaddrPtr SplyraPtr|integer|string 目标进程内 sockaddr 缓冲区地址
---@param sockaddrLen integer sockaddr 长度（2..128）
---@return SplyraKernelHookHandle|nil handle, string|nil err
function Kernel.redirectConnect(fd, sockaddrPtr, sockaddrLen) end

--- 手动非阻塞批量拉取当前进程的内核 RingBuffer 事件（未传回调或手动轮询时使用）
--- 传参时必须为 1..64 的有限整数；传入非法类型或越界值时返回 `(nil, err)`
---@param maxCount? integer 单次最多拉取条数（1..64，默认或 nil 为 64）
---@return SplyraKernelEvent[]|nil events, string|nil err
function Kernel.pollEvents(maxCount) end

--- 查询当前进程及同 UID 持久事件 RingBuffer 的丢包与积压统计
---@return SplyraKernelRingStats|nil stats, string|nil err
function Kernel.ringStats() end

--- 通过内核页表 (`access_process_vm` / `access_remote_vm` + `FOLL_FORCE`) 无痕读取目标用户态内存，
--- 不经过 `ptrace` 或 `/proc/pid/mem`，支持读取只读/隐藏映射与 `1..262144` 字节批量读取。
--- MTE/TBI 高位地址请直接传 `Ptr`（`Native.ptr` / FFI cdata）或 `"0x..."` 字符串，避免 `tonumber` 丢失 53 位以上精度。
---@param addr SplyraPtr|integer|string 目标虚拟地址
---@param len integer 读取字节长度（1..262144）
---@param opts? SplyraKernelMemOpts
---@return string|nil bytes, string|nil err
function Kernel.readMem(addr, len, opts) end

--- 通过内核页表无痕写入目标用户态内存并刷新 I-Cache，支持 `FOLL_FORCE` COW 写入 `.text` 只读页而不触发 `mprotect` / `/proc/maps` 权限变化。
--- MTE/TBI 高位地址请直接传 `Ptr`（`Native.ptr` / FFI cdata）或 `"0x..."` 字符串，避免 `tonumber` 丢失 53 位以上精度。
---@param addr SplyraPtr|integer|string 目标虚拟地址
---@param data string|userdata 原始字节串、Java `byte[]` 或 `ByteBuffer`（1..262144 字节）
---@param opts? SplyraKernelMemOpts
---@return integer|nil writtenBytes, string|nil err
function Kernel.writeMem(addr, data, opts) end

--- 基于 `Kernel.readMem` + `Kernel.writeMem` (`FOLL_FORCE` COW) 的无痕原始二进制字节补丁，不修改页权限 (`v0.7.0+`)；
--- 注意：`bytes` 按**原始字节**原样写入（如 `"\x1f\x20\x03\xd5"`）；若传入 `"41424344"` 会写入 ASCII 字符串本身，十六进制文本请使用 `Kernel.patchHex`。
--- 返回同时实现 `MemoryPatch` 与 `HookHandle` 接口的句柄并登记到 `Splyra.reset()`
---@param addr SplyraPtr|integer|string 目标虚拟地址
---@param bytes string|userdata 原始二进制补丁字节（Lua 原始字节串、Java `byte[]` 或 `ByteBuffer`，1..64 字节）
---@param opts? SplyraKernelPatchOpts
---@return SplyraKernelMemoryPatch|nil patch, string|nil err
function Kernel.patchBytes(addr, bytes, opts) end

--- 基于内核态 COW 无痕写入 IDA 十六进制字节串（如 `"1F 20 03 D5"`），不修改 `/proc/maps` 权限 (`v0.7.0+`)
---@param addr SplyraPtr|integer|string 目标虚拟地址
---@param hexStr string 十六进制字节串（1..64 字节）
---@param opts? SplyraKernelPatchOpts
---@return SplyraKernelMemoryPatch|nil patch, string|nil err
function Kernel.patchHex(addr, hexStr, opts) end

--- 通过内核态 COW 无痕将连续 `count` 条 ARM64 指令替换为 `NOP` (`0xD503201F`，默认 1 条，最多 16 条，`v0.7.0+`)
---@param addr SplyraPtr|integer|string 目标指令地址
---@param countOrOpts? integer|SplyraKernelPatchOpts
---@param opts? SplyraKernelPatchOpts
---@return SplyraKernelMemoryPatch|nil patch, string|nil err
function Kernel.nop(addr, countOrOpts, opts) end

--- 通过内核态 COW 无痕篡改 ARM64 函数首部使其直接返回布尔值 (`MOV W0, #0/#1; RET`，`v0.7.0+`)
---@param addr SplyraPtr|integer|string 目标函数地址
---@param valOrOpts? boolean|SplyraKernelPatchOpts 默认 true
---@param opts? SplyraKernelPatchOpts
---@return SplyraKernelMemoryPatch|nil patch, string|nil err
function Kernel.retBool(addr, valOrOpts, opts) end

--- 通过内核态 COW 无痕篡改 ARM64 函数首部使其直接返回 32 位整数 (`MOVZ/MOVK W0; RET`，`v0.7.0+`)
---@param addr SplyraPtr|integer|string 目标函数地址
---@param val integer 32 位有符号/无符号整数返回值
---@param opts? SplyraKernelPatchOpts
---@return SplyraKernelMemoryPatch|nil patch, string|nil err
function Kernel.retInt(addr, val, opts) end

--- 通过内核 `FOLL_FORCE` (`Kernel.readMem`) 扫描 IDA 通配符特征码（支持 `??`/`?`，最多 128 字节，`v0.7.0+`）；
--- 支持扫描 `---p` 受保护映射段而不触发 SIGSEGV，也支持 `{ pid = ... }` 跨进程扫描
---@overload fun(pattern: string, opts?: SplyraKernelScanOpts): SplyraPtr[]|nil, string|nil
---@param moduleName string `/proc/<pid>/maps` 模块路径关键字
---@param pattern string IDA 通配符特征码（如 `"FD 7B ?? A9 FD 03 00 91"`）
---@param opts? SplyraKernelScanOpts
---@return SplyraPtr[]|nil addrs, string|nil err
function Kernel.scanMem(moduleName, pattern, opts) end

--- 注册 ARM64 硬件执行断点或数据读写观察点（基于 `perf_event` + `perf_event_output_forward` / `perf_bp_event`，零改 `.text` 字节规避 CRC 校验，并自动完成单步重装）。
--- 部分定制/OEM 内核可能不向 perf 上报硬件断点异常，使用前建议先通过 `Kernel.pollEvents()` 自测目标设备是否支持触发。
---@param addr SplyraPtr|integer|string 对齐后的目标指令或数据地址
---@param opts? SplyraKernelHwWatchOpts|fun(ev: SplyraKernelEvent)
---@param callback? fun(ev: SplyraKernelEvent)
---@return SplyraKernelHwWatchHandle|nil handle, string|nil err
function Kernel.watchHw(addr, opts, callback) end

--- 列出当前进程在 `splyra_bridge.kpm` 中活跃的隐藏/重定向/maps/策略/syscall 规则与命中次数
---@return string|nil listText, string|nil err
function Kernel.listRules() end

---@class SplyraKernelTargetInfo
---@field package? string 当前绑定的 Pure-KPM 代理目标包名（未绑定为 nil）
---@field uid integer 目标包 UID（未绑定为 0）
---@field pid integer 默认目标 PID（未绑定或未找到为 0）
---@field isProxy boolean 当前是否处于 Pure-KPM 跨进程代理会话

---@class SplyraKernelVma
---@field start SplyraPtr 映射段起始虚拟地址
---@field endAddr SplyraPtr 映射段结束虚拟地址
---@field size integer 映射段字节大小
---@field perms string 权限标志（如 `"r-xp"`、`"rw-p"`）
---@field offset integer 文件偏移
---@field path string 映射文件路径或匿名段标识（如 `"[anon:...]"`）

---@class SplyraKernelRemoteModule
---@field name string 模块短文件名（如 `"libc.so"`）
---@field path string 模块在目标进程 `/proc/<pid>/maps` 中的完整路径
---@field base SplyraPtr 模块最低映射基址
---@field endAddr SplyraPtr 模块最高映射结束地址
---@field size integer 模块总跨度字节大小
---@field pid integer 所属目标 PID
local KernelRemoteModule = {}

--- 通过远程 ELF64 动态符号表（`DT_GNU_HASH` / `DT_HASH` + `Kernel.readMem`）解析目标进程内的导出符号地址
---@param symName string 导出符号名（如 `"open"`、`"_Z..."`）
---@return SplyraPtr|nil addr, string|nil err
function KernelRemoteModule:symbol(symName) end

---@class SplyraKernelWaitOpts
---@field pid? integer 指定目标 PID（默认使用当前代理目标默认 PID）
---@field timeoutMs? integer 超时毫秒数（默认 15000，上限 120000）
---@field intervalMs? integer 轮询间隔毫秒数（默认 100，范围 20..1000）

---@class SplyraKernelClearOpts
---@field allUid? boolean 若为 true 则一并清空同 UID 其它进程与 UID 持久规则；默认 false（仅清当前进程）

--- 查询当前 Pure-KPM 代理会话默认绑定的目标上下文（包名、UID、默认 PID）
---@return SplyraKernelTargetInfo target
function Kernel.target() end

--- 手动设置或重置当前会话中 `readMem`/`writeMem`/`patch*`/`scanMem`/`watchHw`/`vmas`/`modules` 的默认目标 PID（传 0 或 nil 恢复默认/本进程）
---@param pid integer|nil
---@return boolean ok, string|nil err
function Kernel.setTargetPid(pid) end

--- 查找指定应用包名的全部活跃进程 PID（主进程优先）；省略 `pkg` 时使用当前绑定的代理目标包名
---@param pkg? string
---@return integer[]|nil pids, string|nil err
function Kernel.pids(pkg) end

--- 查找指定应用包名的主进程 PID（找不到返回 nil）；省略 `pkg` 时使用当前绑定的代理目标包名
---@param pkg? string
---@return integer|nil pid, string|nil err
function Kernel.pid(pkg) end

--- 轮询等待目标应用进程出现并返回其首个 PID（支持 `(pkg, timeoutMs, intervalMs)` 或 `(pkg, opts)`；省略 `pkg` 时等待当前绑定目标）
---@param pkgOrTimeout? string|integer
---@param timeoutOrOpts? integer|SplyraKernelWaitOpts
---@param intervalMs? integer
---@return integer|nil pid, string|nil err
function Kernel.waitProcess(pkgOrTimeout, timeoutOrOpts, intervalMs) end

--- 读取目标进程 `/proc/<pid>/maps` 真实 VMA 列表（在 Pure-KPM 宿主沙箱中通过 Root 服务跨进程读取，不触发目标进程内 openat）
---@param pidOrOpts? integer|{ pid?: integer }
---@return SplyraKernelVma[]|nil vmas, string|nil err
function Kernel.vmas(pidOrOpts) end

--- 按路径聚合目标进程已映射文件模块（`base` / `endAddr` / `size` / `:symbol()`）
---@param pidOrOpts? integer|{ pid?: integer }
---@return SplyraKernelRemoteModule[]|nil modules, string|nil err
function Kernel.modules(pidOrOpts) end

--- 按文件名或路径关键字查找目标进程内已加载模块，并返回带 `:symbol(symName)` 的远程模块对象
---@param name string 模块名或路径后缀/子串（如 `"libc.so"`、`"libil2cpp.so"`）
---@param pidOrOpts? integer|{ pid?: integer }
---@return SplyraKernelRemoteModule|nil mod, string|nil err
function Kernel.module(name, pidOrOpts) end

--- 轮询等待目标进程加载指定模块并立即返回其远程模块对象
---@param name string 模块名或路径子串
---@param timeoutOrOpts? integer|SplyraKernelWaitOpts
---@return SplyraKernelRemoteModule|nil mod, string|nil err
function Kernel.waitModule(name, timeoutOrOpts) end

---@class SplyraKernelExitWatchOpts
---@field threads? boolean 默认 false；为 true 时同时上报子线程退出
---@field persistUid? boolean 默认 true；目标进程崩溃/重启后规则仍保留（UID 级）

---@class SplyraKernelExitRecord
---@field seq integer 递增序号
---@field tsNs integer 内核单调时钟纳秒时间戳
---@field uid integer 目标 UID
---@field tgid integer 进程 TGID
---@field pid integer 退出的线程/进程 PID
---@field exitCode integer 内核 do_exit 原始 exit_code
---@field signal integer 终止信号号（0 表示正常退出）
---@field signalName string|nil 信号名（如 "SIGSEGV" / "SIGKILL"）
---@field status integer 正常退出状态码（(exitCode >> 8) & 0xff）
---@field isGroupLeader boolean 是否为主线程/进程组长退出
---@field coredump boolean exit_code 是否带 coredump 标志
---@field isCrash boolean 是否因信号终止（signal ~= 0）

--- 注册 KPM `do_exit` 进程/线程退出监控（需 `splyra_bridge.kpm v0.10.0+`）
--- 在目标崩溃/被杀/退出前写入事件环并记录到 `Kernel.lastExits()` 历史
---@param optsOrCb? SplyraKernelExitWatchOpts|fun(ev: SplyraKernelEvent)
---@param cbOrOpts? fun(ev: SplyraKernelEvent)|SplyraKernelExitWatchOpts
---@return SplyraHookHandle|nil handle, string|nil err
function Kernel.watchExit(optsOrCb, cbOrOpts) end

--- 查询当前 UID 最近捕获的进程退出记录（最多 32 条，最新在前，需 `splyra_bridge.kpm v0.10.0+`）
---@param limit? integer 默认 32（1..32）
---@return SplyraKernelExitRecord[]|nil records, string|nil err
function Kernel.lastExits(limit) end

--- 清空当前进程在 `splyra_bridge.kpm` 中的规则、策略与事件回调（传 `{ allUid = true }` 时清空整 UID）
---@param opts? SplyraKernelClearOpts
---@return integer|nil count, string|nil err
function Kernel.clear(opts) end

return Kernel
