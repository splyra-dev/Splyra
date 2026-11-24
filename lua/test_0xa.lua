-- FridaLabs 0xa 测试脚本（com.ad2001.frida0xa）
-- 运行方式：./splyra repl -p 0xa -l lua/test_0xa.lua
-- 验证能力：Native.onLoad、mod:exports、mod:call、mod:fn、Sys.async、Sys.onMain

local Native = require("Native")
local Log = require("Log")
local Sys = require("Sys")

function onNativeInit()
    Log.i("[0xa] waiting for libfrida0xa.so in", Sys.packageName())

    Native.onLoad("libfrida0xa.so", function(mod)
        Log.i("[0xa] loaded:", mod.name, "base=", mod.base)
        Log.d("[0xa] matching exports:", dump(mod:exports("get_flag")))

        -- 1. 直接通过 mod:call 调用 C++ 导出函数 get_flag(1, 2)
        mod:call("_Z8get_flagii", "void (*)(int, int)", 1, 2)
        Log.i("[0xa] mod:call(_Z8get_flagii, 1, 2) done")

        -- 2. 测试缓存可复用函数 mod:fn 与异步/主线程调度
        local get_flag_fn = mod:fn("_Z8get_flagii", "void (*)(int, int)")
        Sys.async(function()
            Log.d("[0xa] Sys.async tid=", Sys.tid())
            Sys.onMain(function()
                Log.i("[0xa] Sys.onMain tid=", Sys.tid(), "re-calling get_flag_fn(1, 2)")
                get_flag_fn(1, 2)
            end)
        end, 300)
    end)
end
