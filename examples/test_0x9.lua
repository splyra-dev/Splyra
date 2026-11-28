-- FridaLabs 0x9 测试脚本（com.ad2001.a0x9）
-- 运行方式：./splyra repl -p 0x9 -l lua/test_0x9.lua
-- 验证能力：Native.onLoad 单参数 mod、mod:exports/imports/maps、mod:attach + ctx:skip(0x539)、Native.hooks

local Native = require("Native")
local Log = require("Log")
local Sys = require("Sys")

function onNativeInit()
    Log.i("[0x9] waiting for liba0x9.so in", Sys.packageName())

    Native.onLoad("liba0x9.so", function(mod)
        Log.i("[0x9] loaded:", mod.name, "base=", mod.base, "size=", mod.size)
        Log.d("[0x9] exports(check):", dump(mod:exports("check")))
        Log.d("[0x9] imports count:", #mod:imports(), "maps count:", #mod:maps())

        local sym = mod:symbol("Java_com_ad2001_a0x9_MainActivity_check_1flag")
        Log.i("[0x9] check_flag addr =", Native.resolve(sym))
        sym:hex(32)

        -- 方式 A（推荐测试 attach skip）：直接跳过原函数执行并返回 0x539 (1337)
        local h = mod:attach(sym, {
            onEnter = function(args, ctx)
                Log.i("[0x9] check_flag entered! caller=", Native.resolve(ctx.returnAddress))
                Log.d("[0x9] backtrace =", dump(ctx:backtrace(6)))
                ctx:skip(0x539)
            end,
        })

        Log.d("[0x9] handle enabled=", h:isEnabled(), "hooks=", dump(Native.hooks()))
    end)
end
