-- Syscall / require("Syscall") 常用示例
-- 纯用户态 seccomp-bpf + SIGSYS，不依赖 Root / KPM。
-- 运行：./splyra eval -p <pkg> -f doc/splyra-hook/references/examples/syscall_recipes.lua

local S = require("Syscall")

print("[caps] supported=", S.isSupported(), "tsync=", S.tsyncUsed())
if not S.isSupported() then return end

local Fs = require("Fs")
local P = "/data/user/0/" .. "com.ad2001.frida0x8" .. "/cache/syscall_recipe.txt"
Fs.write(P, "PROBE")

-- 1) 声明式路径隐藏：零锁信号处理器直拦，不进 Lua VM
-- 覆盖 openat / faccessat / newfstatat / statx / readlinkat
local h1 = assert(S.hidePath("syscall_recipe", -2))
print("[hide] handle hits", h1:hits())

local ffi = require("ffi")
ffi.cdef[[ int openat(int dirfd, const char *path, int flags, int mode); ]]
local fd = ffi.C.openat(-100, P, 0, 0)
print("[hide] openat fd=", tonumber(fd), "(应为 -1/ENOENT)")

-- 2) 函数回调：可读取 ctx:nr()/arg()/argPtr()/argStr()/pc()/lr()/sp()
-- 关键：回调里必须调用 ctx:proceed() 才会执行原始 syscall。
local hits = 0
local h2 = assert(S.hook("openat", {
    strArg = 1,
    match = "syscall_recipe",
    callback = function(ctx)
        hits = hits + 1
        print(string.format("[hook] nr=%d arg0=%s str=%s pc=%s",
            ctx:nr(), tostring(ctx:arg(0)), tostring(ctx:argStr(1)), tostring(ctx:pc())))
        -- 改参示例：ctx:setArg(0, -100)
        return ctx:proceed()
    end,
}))
ffi.C.openat(-100, P, 0, 0)
print("[hook] hits=", hits, "handle.hits=", h2:hits())

-- 3) 数值过滤：matchArg / matchVal（0 起始 x0..x5）
local h3 = assert(S.hook("openat", {
    matchArg = 0,
    matchVal = -100, -- AT_FDCWD，支持有符号 32 位负值
    callback = function(ctx) return ctx:proceed() end,
}))

-- 4) 纯声明式 skip/ret：不进 Lua，直接返回指定值
local h4 = assert(S.hook("openat", {
    strArg = 1, match = "blocked_by_syscall", skip = true, ret = -2,
}))

-- 5) raw：直接发起 syscall，绕过本模块的 SIGSYS 规则（白名单跳板防递归）
print("[raw] getpid=", tostring(S.raw("getpid")))

-- 6) HookHandle 契约：enable(false) 真的暂停；enable(true) 恢复；unhook() 卸载
h2:enable(false)
ffi.C.openat(-100, P, 0, 0)
print("[toggle] hits after disable=", hits, "isEnabled=", h2:isEnabled())
h2:enable(true)
ffi.C.openat(-100, P, 0, 0)
print("[toggle] hits after enable=", hits, "isEnabled=", h2:isEnabled())

-- 7) 查询与清理
for _, info in ipairs(S.hooks()) do
    print(string.format("[rule] slot=%d nr=%d enabled=%s lua=%s hits=%d match=%s",
        info.slot, info.nr, tostring(info.enabled), tostring(info.lua), info.hits, tostring(info.match)))
end
local removed = S.clear()
print("[clear] removed=", removed)

-- 8) 高阶路由示例：Native.watchWrite / watchRead
-- backend="auto" 优先 KPM，失败降级 pageguard；用 :backend() 看实际后端。
local N = require("Native")
local Sys = require("Sys")
local buf = ffi.new("uint32_t[8]")
local addr = string.format("0x%x", ffi.cast("uintptr_t", buf))
local wev = 0
local hw = N.watchWrite(addr, 4, {
    backend = "auto", size = 4,
    callback = function(ev) wev = wev + 1 end,
})
if hw then
    print("[watchWrite] backend=", hw:backend())
    buf[0] = 0x12345678
    Sys.sleep(300)
    print("[watchWrite] events=", wev)
    hw:unhook()
end
