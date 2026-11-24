local Native = require("Native")

function onNativeInit()
    Native.onLoad("liba0x9.so", function(mod)

        -- Solution 1
        local a = mod:symbol("Java_com_ad2001_a0x9_MainActivity_check_1flag")
        a:hook("int (*)(void*, void*)", function(orig, env, thiz)
            return 0x539
        end)

        -- Solution 2

        --a:attach({
        --    onEnter = function(args, ctx)
        --    end,
        --    onLeave = function(retval, ctx)
        --        retval:replace(0x539)
        --    end
        --})

        -- Solution 3

        --a:attach({
        --    onEnter = function(args, ctx)
        --        ctx:skip(0x539)
        --    end
        --})


    end)

end