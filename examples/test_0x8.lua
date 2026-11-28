-- FridaLabs 0x8 测试脚本（com.ad2001.frida0x8）
-- 运行方式：./splyra repl -p 0x8 -l lua/test_0x8.lua
-- 验证能力：Sys 基础信息、Log 分级与 hex、Native.attach(libc strcmp)、args:cstr、ctx.returnAddress、Native.resolve、ctx:backtrace、retval:replace、Native.hooks

local Native = require("Native")
local Log = require("Log")
local Sys = require("Sys")

function onNativeInit()
    Log.i("[0x8] pkg=", Sys.packageName(), "pid=", Sys.pid(), "arch=", Sys.arch(), "sdk=", Sys.sdkInt())

    local libc = Native.module("libc.so")
    Log.i("[0x8] libc exports(strcmp) =", #libc:exports("strcmp"))
    Native.symbol("libc.so", "strcmp"):hex(32)

    local logged_bt = false
    Native.attach("libc.so", "strcmp", {
        onEnter = function(args, ctx)
            ctx.s1 = args:cstr(0)
            ctx.s2 = args:cstr(1)
        end,
        onLeave = function(retval, ctx)
            if ctx.s1 == "666666" or ctx.s2 == "666666" then
                Log.i("called from:", Native.resolve(ctx.returnAddress))
                Log.i("[0x8] hit strcmp:", ctx.s1, ctx.s2, "ret=", retval:toInt32(), "caller=", Native.resolve(ctx.returnAddress))
                retval:replace(0) -- 任意输入 "666666" 均绕过校验
            elseif not logged_bt and ctx.s1 ~= nil then
                logged_bt = true
                Log.d("[0x8] sample caller =", Native.resolve(ctx.returnAddress))
            end
        end,
    })

    Log.d("[0x8] active hooks =", dump(Native.hooks()))
end
