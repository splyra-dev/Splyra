-- 1. 无需写 C 函数签名，直接 attach 监听或篡改参数与返回值
local Native = require("Native")
local Log = require("Log")
function onNativeInit()

    local h = Native.attach("libc.so", "strcmp", {
        onEnter = function(args, ctx)
            ctx.s1 = args:cstr(0)
            ctx.s2 = args:cstr(1)
        end,
        onLeave = function(retval, ctx)
            if ctx.s1 == "666666" then
                Log.i("strcmp matched:", ctx.s1, ctx.s2, "ret=", retval:toInt32())
                retval:replace(0) -- 强行返回 0（相等）
            end
        end,
    })

end