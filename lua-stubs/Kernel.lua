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

--- 基于 KernelPatch (`splyra_bridge.kpm`) 的受控内核能力接口（实验性 PoC）
---@class SplyraKernel
local Kernel = {}

--- 设置本次会话与 `splyra_bridge.kpm` 握手使用的 64 位十六进制 Session Token（或传 nil 清空）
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

--- 在内核 Syscall 层 (`openat`/`faccessat`/`newfstatat`) 为当前进程/UID 注册路径包含子串隐藏规则
--- 从宿主目标进程添加的规则绑定当前 TGID，在进程退出或重启时由内核 `do_exit` 自动回收；
--- 返回句柄同时会登记到 `Splyra.reset()` 自动清理队列
---@param pattern string 要隐藏的路径匹配子串（1..63 字节）
---@return SplyraKernelRuleHandle|nil handle, string|nil err
function Kernel.hidePath(pattern) end

--- 按匹配子串移除当前 UID 的内核隐藏规则，返回移除数量
---@param pattern string
---@return integer|nil count, string|nil err
function Kernel.unhidePath(pattern) end

--- 列出当前 UID 在 `splyra_bridge.kpm` 中活跃的隐藏规则与命中次数
---@return string|nil listText, string|nil err
function Kernel.listRules() end

--- 清空当前 UID 在 `splyra_bridge.kpm` 中的全部规则
---@return integer|nil count, string|nil err
function Kernel.clear() end

return Kernel
