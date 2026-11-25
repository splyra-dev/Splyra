local Native = require("Native")


-- 自行过滤日志 tag:FLAG

function onNativeInit()

    Native.onLoad("libfrida0xa.so",function(mod)
        mod:call("_Z8get_flagii","void (*)(int, int)",1,2)

        --local get_flag_fn = mod:fn("_Z8get_flagii", "void (*)(int, int)")
        --print(get_flag_fn)
        --get_flag_fn(1,2)
    end)

end