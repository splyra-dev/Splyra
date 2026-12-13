---@meta
---@diagnostic disable: unused-local

-- Splyra seccomp-bpf + SIGSYS 轻量内联系统调用拦截存根（免 Root / 非 KPM）
-- 对应 doc/api.md 第 11.11 节

---@class SyscallCtx
SyscallCtx = {}

--- 返回当前拦截到的系统调用号
---@return integer
function SyscallCtx:nr() end

--- 读取 0 起始（0..5）整型/指针寄存器参数 x0..x5
---@param idx integer
---@return integer
function SyscallCtx:arg(idx) end

--- 读取 0 起始（0..5）参数并包装为 NativePtr
---@param idx integer
---@return NativePtr|nil
function SyscallCtx:argPtr(idx) end

--- 修改本次转发调用的寄存器参数（0..5）
---@param idx integer
---@param val integer|NativePtr
---@return boolean
function SyscallCtx:setArg(idx, val) end

--- 安全读取 0 起始（0..5）C 字符串参数
---@param idx integer
---@return string|nil
function SyscallCtx:argStr(idx) end

--- 触发 svc #0 的下一条用户态 PC
---@return NativePtr|nil
function SyscallCtx:pc() end

--- 触发时刻 LR
---@return NativePtr|nil
function SyscallCtx:lr() end

--- 触发时刻 SP
---@return NativePtr|nil
function SyscallCtx:sp() end

--- 通过白名单跳板（splyraRawSyscall6）执行真实系统调用并放行（不触发递归 SIGSYS）
---@return integer
function SyscallCtx:proceed() end

---@class SyscallHookOpts
---@field strArg? integer 0 起始字符串参数索引（match 非空时默认 1，execve 默认 0）
---@field match? string 字符串包含过滤子串（启用后无锁信号处理器直拦，不进 Lua VM）
---@field matchArg? integer 0 起始整型参数索引
---@field matchVal? integer 整型参数匹配值
---@field skip? boolean 声明式命中是否跳过真实 syscall（默认 true）
---@field ret? integer 声明式跳过返回值（默认 -2 / -ENOENT）
---@field callback? fun(ctx: SyscallCtx): integer|nil
---@field onEnter? fun(ctx: SyscallCtx): integer|nil callback 别名
---@field onHit? fun(ctx: SyscallCtx): integer|nil callback 别名

---@class SyscallHookHandle
SyscallHookHandle = {}

---@param enable? boolean
---@return boolean
function SyscallHookHandle:enable(enable) end

---@return boolean
function SyscallHookHandle:isEnabled() end

---@return boolean
function SyscallHookHandle:unhook() end

---@return boolean
function SyscallHookHandle:remove() end

---@return boolean
function SyscallHookHandle:isUnhooked() end

---@return integer
function SyscallHookHandle:hits() end

---@class SyscallRuleInfo
---@field slot integer
---@field nr integer
---@field enabled boolean
---@field lua boolean
---@field hits integer
---@field match? string

---@class SyscallModule
---@field NR_FACCESSAT integer
---@field NR_OPENAT integer
---@field NR_CLOSE integer
---@field NR_READ integer
---@field NR_WRITE integer
---@field NR_READLINKAT integer
---@field NR_NEWFSTATAT integer
---@field NR_PTRACE integer
---@field NR_KILL integer
---@field NR_TKILL integer
---@field NR_TGKILL integer
---@field NR_UNAME integer
---@field NR_PRCTL integer
---@field NR_SOCKET integer
---@field NR_CONNECT integer
---@field NR_SENDTO integer
---@field NR_RECVFROM integer
---@field NR_EXECVE integer
---@field NR_MMAP integer
---@field NR_MPROTECT integer
---@field NR_STATX integer
Syscall = {}

--- 当前架构/环境是否支持 seccomp-bpf + SIGSYS（目前支持 arm64-v8a Android）
---@return boolean
function Syscall.isSupported() end

--- 过滤器是否成功使用 SECCOMP_FILTER_FLAG_TSYNC 同步到全部线程
---@return boolean
function Syscall.tsyncUsed() end

--- 拦截指定系统调用（支持系统调用号或名称如 "openat" / "statx"）
---@param nrOrName integer|string
---@param cbOrOpts SyscallHookOpts|fun(ctx: SyscallCtx): integer|nil
---@param cb? fun(ctx: SyscallCtx): integer|nil
---@return SyscallHookHandle|nil handle, string|nil err
function Syscall.hook(nrOrName, cbOrOpts, cb) end

--- 快捷隐藏路径：对 openat/faccessat/newfstatat/statx/readlinkat 挂载无锁子串跳过规则
---@param pattern string
---@param ret? integer 默认 -2 (-ENOENT)
---@return SyscallHookHandle|nil handle, string|nil err
function Syscall.hidePath(pattern, ret) end

--- 列出当前所有活跃 seccomp 规则与命中次数
---@return SyscallRuleInfo[]
function Syscall.hooks() end

--- 清空全部规则（Splyra.reset() 也会自动触发）
---@return integer
function Syscall.clear() end

--- 通过白名单固定地址跳板直接发起系统调用，不受 Syscall.hook seccomp 规则拦截
---@param nrOrName integer|string
---@param a0? any
---@param a1? any
---@param a2? any
---@param a3? any
---@param a4? any
---@param a5? any
---@return integer
function Syscall.raw(nrOrName, a0, a1, a2, a3, a4, a5) end

return Syscall
