---@meta
---@diagnostic disable: unused-local

-- Splyra `Kernel` 模块类型存根（EmmyLua 注解）
-- 供 `local Kernel = require("Kernel")` 获得补全与类型提示
-- 设备端在 APatch 加载 `splyra_bridge.kpm` 且 Splyra 开启 Root 模式后，会在运行/部署时自动签发并注入会话 Token；
-- 目标脚本通常无需手动调用 `Kernel.setToken()`，也可通过 `KPM_CTL0` 或 `Kernel.setToken()` 手动覆盖。

---@class SplyraKernelRuleHandle
---@field pattern string 当前生效的隐藏路径子串规则
---@field slot integer 内核规则表槽位索引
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

---@class SplyraKernelRedirectHandle
---@field from string 原始路径匹配子串
---@field to string 重定向目标路径
---@field slot integer 内核重定向表槽位索引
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

---@class SplyraKernelMapsHandle
---@field keyword? string 单条规则时生效的关键字
---@field keywords? string[] 批量规则时生效的关键字数组
---@field slot? integer 单条规则槽位索引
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

---@class SplyraKernelTraceHandle
---@field ruleIds integer[] 已注册的内核规则 ID 列表
---@field nrs integer[] 监听的 ARM64 syscall 编号列表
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

---@class SplyraKernelHookHandle
---@field ruleId integer 已注册的内核规则 ID
---@field nr integer ARM64 syscall 编号
---@field name? string syscall 名称（若在内置映射表中）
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

---@class SplyraKernelPolicies
---@field hideTracerPid boolean 是否在 `/proc/*/status` 中伪装 `TracerPid: 0`
---@field blockPtrace boolean 是否拦截 `ptrace` 反调试探测
---@field blockSelfKill boolean 是否拦截针对自身的致命信号 `kill`/`tkill`/`tgkill` 及非零 `exit_group`
---@field blockExitGroup boolean 是否无条件拦截 `exit_group`

---@class SplyraKernelSelfKillOpts
---@field blockExitGroup? boolean 若为 true 则同时拦截 `exit_group(0)`；默认仅拦非零退出码与致命信号

---@class SplyraKernelEvent
---@field seq number 全局递增事件序号
---@field tsNs number 单调时钟纳秒时间戳
---@field ruleId integer 命中的规则 ID
---@field kind '"trace"'|'"hook"' 事件类型
---@field nr integer ARM64 syscall 编号
---@field name? string syscall 名称
---@field uid integer 进程 UID
---@field tgid integer 进程 TGID (PID)
---@field tid integer 触发线程 TID
---@field args number[] 6 个原始寄存器参数 `args[1]..args[6]`
---@field ret integer 系统调用返回值（或 `skip`/`setRet` 覆写后的返回值）
---@field skipped boolean 是否被 `skip` 拦截跳过原系统调用
---@field hasRet boolean 是否包含返回值
---@field str? string 若规则指定了字符串参数索引 (`strArg`)，读取到的前 95 字节字符串

---@class SplyraKernelTraceOpts
---@field match? string 字符串子串匹配过滤（需配字符串型 syscall 或显式 `strArg`）
---@field strArg? integer 指定读取/匹配第几个参数（0..5，-1 关闭；路径类系统调用默认自动选中）
---@field matchArg? integer 精确数值比较第几个参数（0..5）
---@field matchVal? integer 期望匹配的参数数值（支持如 `AT_FDCWD = -100` 等有符号 32 位负值匹配）

---@class SplyraKernelHookOpts : SplyraKernelTraceOpts
---@field skip? boolean 若为 true 则跳过原系统调用直接返回 `ret`
---@field ret? integer 配合 `skip` 或事后篡改返回值
---@field setRet? integer `ret` 的别名（当 `skip` 为 false 时在原 syscall 执行后覆写返回值）
---@field trace? boolean 命中时是否同时写入异步 RingBuffer 事件流
---@field onMatch? fun(ev: SplyraKernelEvent) 命中回调（自动隐含 `trace = true`）

---@class SplyraKernelRingStats
---@field dropped integer RingBuffer 因满载（容量 64）而覆写丢弃的累计事件数
---@field pending integer 当前尚未被 `pollEvents` / 后台线程消费的积压事件数
---@field capacity integer 当前进程/UID RingBuffer 槽位容量（固定 64）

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

--- 将 ARM64 syscall 名称解析为系统调用号（支持常见系统调用）
---@param name string|integer
---@return integer|nil
function Kernel.syscallNr(name) end

--- 将 ARM64 syscall 编号解析为名称
---@param nr integer
---@return string|nil
function Kernel.syscallName(nr) end

--- 在内核 Syscall 层 (`openat`/`openat2`/`faccessat`/`faccessat2`/`newfstatat`/`readlinkat`/`getdents64`)
--- 为当前进程/UID 隐藏路径或目录项；从宿主目标进程添加的规则绑定当前 TGID，进程退出或重启时由内核 `do_exit` 自动回收；
--- 返回句柄同时会登记到 `Splyra.reset()` 自动清理队列
---@param pattern string 要隐藏的路径/文件名匹配子串（1..63 字节）
---@return SplyraKernelRuleHandle|nil handle, string|nil err
function Kernel.hidePath(pattern) end

--- 按匹配子串移除当前进程/UID 的内核路径隐藏规则，返回移除数量
---@param pattern string
---@return integer|nil count, string|nil err
function Kernel.unhidePath(pattern) end

--- 当 `openat`/`openat2`/`faccessat`/`faccessat2`/`newfstatat`/`readlinkat` 命中 `fromPattern` 时，
--- 在内核态将用户态路径参数重写为 `toPath`；句柄会自动登记到 `Splyra.reset()`
---@param fromPattern string 原始路径包含子串（1..63 字节，不含 Tab）
---@param toPath string 重定向后的目标路径（1..191 字节）
---@return SplyraKernelRedirectHandle|nil handle, string|nil err
function Kernel.redirectPath(fromPattern, toPath) end

--- 按 `fromPattern` 移除内核路径重定向规则，返回移除数量
---@param fromPattern string
---@return integer|nil count, string|nil err
function Kernel.unredirectPath(fromPattern) end

--- 过滤目标进程读取 `/proc/self/maps`（及 `/proc/<tgid>/maps`、`smaps`）时包含指定关键字的行；
--- 支持传入单个关键字字符串或关键字字符串数组；句柄会自动登记到 `Splyra.reset()`
---@param keywordOrList string|string[] 关键字或关键字数组（每项 1..63 字节）
---@return SplyraKernelMapsHandle|nil handle, string|nil err
function Kernel.hideMaps(keywordOrList) end

--- 移除一条 `/proc/*/maps` 过滤关键字，返回移除数量
---@param keyword string
---@return integer|nil count, string|nil err
function Kernel.unhideMaps(keyword) end

--- 拦截目标进程读取 `/proc/*/status` 并实时将非零 `TracerPid` 改写为 `0`
---@param enabled? boolean 默认为 true；传 false 关闭
---@return boolean ok, string|nil err
function Kernel.hideTracerPid(enabled) end

--- 拦截目标进程内的 `ptrace` 反调试调用（`PTRACE_TRACEME` 伪装成功，`PTRACE_ATTACH`/`PTRACE_SEIZE` 返回 `-EPERM`）
---@param enabled? boolean 默认为 true；传 false 关闭
---@return boolean ok, string|nil err
function Kernel.blockPtrace(enabled) end

--- 拦截目标进程针对自身的致命信号（`kill`/`tkill`/`tgkill`）以及非零 `exit_group` 自杀退出
---@param enabled? boolean 默认为 true；传 false 关闭
---@param opts? SplyraKernelSelfKillOpts
---@return boolean ok, string|nil err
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

--- 通用声明式 Syscall 拦截/篡改（支持条件匹配字符串或寄存器数值，跳过原系统调用或篡改返回值）
---@param nrOrName integer|string
---@param opts SplyraKernelHookOpts
---@return SplyraKernelHookHandle|nil handle, string|nil err
function Kernel.hookSyscall(nrOrName, opts) end

--- 手动非阻塞批量拉取当前进程的内核 RingBuffer 事件（未传回调或手动轮询时使用）
--- 传参时必须为 1..16 的有限整数；传入非法类型或越界值时返回 `(nil, err)`
---@param maxCount? integer 单次最多拉取条数（1..16，默认或 nil 为 16）
---@return SplyraKernelEvent[]|nil events, string|nil err
function Kernel.pollEvents(maxCount) end

--- 查询当前进程及同 UID 持久事件 RingBuffer 的丢包与积压统计
---@return SplyraKernelRingStats|nil stats, string|nil err
function Kernel.ringStats() end

--- 列出当前进程在 `splyra_bridge.kpm` 中活跃的隐藏/重定向/maps/策略/syscall 规则与命中次数
---@return string|nil listText, string|nil err
function Kernel.listRules() end

--- 清空当前进程在 `splyra_bridge.kpm` 中的全部规则、策略与事件回调
---@return integer|nil count, string|nil err
function Kernel.clear() end

return Kernel
