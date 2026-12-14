-- KPM / require("Kernel") 常用示例
-- 前提：目标 App 已注入 Splyra，且配套 splyra_bridge.kpm 已加载并完成自动授权。
-- 运行：./splyra eval -p <pkg> -f doc/splyra-hook/references/examples/kpm_recipes.lua

local K = require("Kernel")

-- 0) 能力检测（独立模块 / 无 KPM 时必须先判断）
if not K.isAvailable() then
    print("Kernel unavailable:", K.ping())
    return
end

print("[diag]", K.ping())
local d = K.diag()
if d then
    print(string.format("[caps] ver=%s hwbpMode=%s brp=%s wrp=%s",
        tostring(d.version), tostring(d.hwbpMode), tostring(d.brpSlots), tostring(d.wrpSlots)))
end

-- 1) 反检测三件套：路径隐藏 + maps 过滤 + TracerPid 伪装
-- 说明：h 统一支持 :enable(bool) / :isEnabled() / :unhook() / :isUnhooked()
local h1 = assert(K.hidePath("frida"))
local h2 = assert(K.hideMaps({ "frida", "libsplyra", "magisk" }))
local h3 = assert(K.hideTracerPid(true))
print("[anti] installed", h1:isEnabled(), h2:isEnabled(), h3:isEnabled())

-- 2) Termux / 多进程场景：UID 作用域让子 shell 也生效
-- 例：在 termux 进程注册后，切回终端执行 `uname -r` 会看到这里的 release。
local hu = assert(K.spoofUname({ release = "5.15.74-splyra", scope = "uid" }))
print("[uname] scope", hu.scope, K.listRules())

-- 3) syscall 追踪：拿到 pc/lr/sp，可直接给 Native.resolve(ev.pc)
local count = 0
local ht = assert(K.traceSyscall("openat", function(ev)
    count = count + 1
    print(string.format("[trace] %s str=%s ret=%s pc=%s",
        tostring(ev.name), tostring(ev.str), tostring(ev.ret), tostring(ev.pc)))
end, { match = "/proc/self/status" }))
print("[trace] handle", ht.ruleId)

-- 4) 声明式拦截：命中路径直接返回 -ENOENT
local hk = assert(K.hookSyscall("openat", { match = "blocked_probe", skip = true, ret = -2 }))
print("[hook] handle", hk.ruleId)

-- 5) setArgs：纯静态改参，不进 Lua 回调，也不自动产生事件
-- 注意：不会复制/改写指针指向的数据，只替换 x0..x5 寄存器。
local hs = assert(K.hookSyscall("openat", {
    match = "setargs_probe",
    setArgs = { [0] = -100 },   -- 0 起始参数索引：x0 = dirfd
}))
print("[setArgs] handle", hs.ruleId)

-- 6) 网络原始追踪：只给原始 syscall 参数，不解析 sockaddr / payload
local hn = assert(K.traceNet(function(ev)
    print("[net]", tostring(ev.name), "nr=" .. tostring(ev.nr))
end))
print("[net] handles", #hn.ruleIds)

-- 7) 无痕 COW 热补丁：保持 maps 权限 r-xp
-- patchBytes 接收原始字节；十六进制文本请用 patchHex。
local fn = require("Native").resolve("libc.so", "atoi")
if fn then
    local hp = assert(K.patchHex(fn, "200080d2 c0035fd6")) -- mov w0,#0; ret
    print("[patch] applied", hp:isApplied(), "maps unchanged")
    -- hp:restore()
end

-- 8) 硬件断点：执行 / 写观察点 / once / setRegs
-- 注意：内核需支持 perf_bp_event；4.19 上可能只能覆盖当前线程。
local hw = K.watchHw(fn or 0x1000, {
    mode = "x",
    once = true,
    setRegs = { x0 = 42, pc = "lr" }, -- 命中后改 x0=42 并跳过函数体返回
    allThreads = false,
}, function(ev)
    print("[hwbp] pc=" .. tostring(ev.pc) .. " hits=" .. tostring(ev.hits))
end)
if hw then
    print("[hwbp] handle", hw.ruleId, "complete=", tostring(hw.allThreadsComplete),
        "skipped=", tostring(hw.threadsSkipped))
end

-- 9) 全线程挂载（如果存在）：注意检查完成标志，不要只看句柄是否成功
local hwa = K.watchHw(fn or 0x1000, { mode = "x", allThreads = true })
if hwa then
    print("[hwbp-all] complete=", tostring(hwa.allThreadsComplete),
        "skipped=", tostring(hwa.threadsSkipped))
end

-- 10) 手动内存读写：地址请传 Ptr / cdata / "0x..." 字符串，避免 Lua number 丢精度
local p = require("ffi").C.malloc(16)
local addr = string.format("0x%x", require("ffi").cast("uintptr_t", p))
K.writeMem(addr, "abcdefgh")
print("[mem]", K.readMem(addr, 8))
require("ffi").C.free(p)

-- 11) 扫描：模块名 + IDA 风格 pattern
local hits = K.scanMem("libc.so", "7F 45 4C 46", { limit = 4 })
print("[scan] hits", hits and #hits or 0)

-- 12) 清理：默认只清当前进程；跨进程/UID 规则用 { allUid = true }
K.clear({ allUid = false })
