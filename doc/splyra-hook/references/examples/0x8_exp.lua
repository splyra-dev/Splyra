local Native = require("Native")
local ffi = require("ffi")

-- input 666666

function onNativeInit()
    local strcmp_ptr = Native.symbol("libc.so", "strcmp")

    -- Solution 1
    strcmp_ptr:hook("int (*)(const char *s1, const char *s2)", function(orig, a, b)
        if a ~= nil and b ~= nil then
            local s1 = ffi.string(a)
            local s2 = ffi.string(b)
            if s1 == "666666" or s2 == "666666" then
                print("hit strcmp:", s1, s2)
            end
        end
        return orig(a, b)
    end)

    -- Solution 2
    --strcmp_ptr:attach({
    --    onEnter = function(args, ctx)
    --        ctx.s1 = args:cstr(0)
    --        ctx.s2 = args:cstr(1)
    --    end,
    --    onLeave = function(retval, ctx)
    --        if ctx.s1 == "666666" or ctx.s2 == "666666" then
    --            print("hit strcmp:", ctx.s1, ctx.s2)
    --        end
    --    end
    --})

end