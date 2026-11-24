-- Splyra 全模块非破坏性真机自检脚本（可在任意已加载进程中直接运行）
-- 运行方式：./splyra eval -f lua/test_selfcheck.lua 或 ./splyra -p 0x8 -l lua/test_selfcheck.lua

local Native = require("Native")
local Log = require("Log")
local Sys = require("Sys")

local function run_selfcheck()
    Log.i("=== Splyra API Self-Check Start ===")

    -- 1. dump & Log
    assert(type(dump) == "function")
    local sample = { a = 1, b = { 10, 20 }, c = "ok" }
    sample.loop = sample
    assert(dump(sample):find("<circular>") ~= nil)
    Log.d("dump circular ok")

    -- 2. Sys
    assert(Sys.os() == "android" or Sys.os() == "linux")
    assert(#Sys.arch() > 0 and Sys.pointerSize() >= 4 and Sys.pageSize() >= 4096)
    assert(Sys.pid() > 0 and Sys.tid() > 0)
    assert(#Sys.packageName() > 0 and Sys.packageName() ~= "<pre-initialized>")
    local t0 = Sys.timeMs()
    Sys.sleep(5)
    assert(Sys.timeMs() >= t0)
    local bt = Sys.backtrace(8)

    assert(type(bt) == "table")
    Log.i("Sys ok:", Sys.packageName(), Sys.arch(), "sdk=", Sys.sdkInt(), "bt_len=", #bt)

    -- 3. Native Module / Ptr / ELF / Scan / Resolve / Call / fn
    assert(math.abs(Native.VERSION - 0.5) < 1e-6)
    local libc = Native.module("libc.so") or Native.module("libc.so.6")
    assert(libc ~= nil and libc.base ~= nil and not libc.base:isNull())
    assert(libc:offset(0x10) == libc.base + 0x10)

    local exps = libc:exports("strlen")
    assert(#exps > 0, "libc exports empty")
    local strlen_p = libc:symbol("strlen")
    assert(strlen_p ~= nil and strlen_p == Native.symbol(libc.name, "strlen"))
    local res = Native.resolve(strlen_p)
    assert(res ~= nil and res.module ~= nil)
    Log.i("resolve(strlen) =", tostring(res))

    -- call & fn
    assert(strlen_p:call("size_t (*)(const char *)", "splyra") == 6)
    local fn_strlen = libc:fn("strlen", "size_t (*)(const char *)")
    assert(fn_strlen("native") == 6)

    -- scan & scanMask on ELF magic at libc.base
    local magic_ptr = libc.base:scan(64, "7F 45 4C 46")
    assert(magic_ptr == libc.base, "ELF magic scan failed")
    assert(libc.base:scanMask(64, "\x7f\x45\x00\x46", "xx?x") == libc.base)
    assert(Log.hexString(libc.base, 16):find("7f 45 4c 46") ~= nil)

    -- 4. Async & onMain (仅在 Android JVM 存在时断言成功)
    if Sys.os() == "android" then
        Sys.async(function()
            Log.d("Self-check Sys.async ok tid=", Sys.tid())
            Sys.onMain(function()
                Log.i("Self-check Sys.onMain ok tid=", Sys.tid())
            end)
        end, 50)
    end

    Log.i("=== Splyra API Self-Check Passed! ===")
end

local ok, err = pcall(run_selfcheck)
if not ok then
    Log.e("Self-check FAILED:", err)
    error(err)
end
