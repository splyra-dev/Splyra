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

---@class SplyraKernelPolicies
---@field hideTracerPid boolean 是否在 `/proc/*/status` 中伪装 `TracerPid: 0`
---@field blockPtrace boolean 是否拦截 `ptrace` 反调试探测
---@field blockSelfKill boolean 是否拦截针对自身的致命信号 `kill`/`tkill`/`tgkill` 及非零 `exit_group`
---@field blockExitGroup boolean 是否无条件拦截 `exit_group`

---@class SplyraKernelSelfKillOpts
---@field blockExitGroup? boolean 若为 true 则同时拦截 `exit_group(0)`；默认仅拦非零退出码与致命信号

--- 基于 KernelPatch (`splyra_bridge.kpm`) 的受控内核级反检测与系统调用伪装接口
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

--- 列出当前进程在 `splyra_bridge.kpm` 中活跃的隐藏/重定向/maps/策略规则与命中次数
---@return string|nil listText, string|nil err
function Kernel.listRules() end

--- 清空当前进程在 `splyra_bridge.kpm` 中的全部规则与策略
---@return integer|nil count, string|nil err
function Kernel.clear() end

return Kernel
