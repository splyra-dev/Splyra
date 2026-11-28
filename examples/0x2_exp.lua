local Java = require("Java")


function onPackageReady(param)
    local MainActivity = Java.use("com.ad2001.frida0x2.MainActivity")
    MainActivity.onCreate:hook(function(chain)
        local res = chain:proceed() -- 等原 onCreate 完成 setContentView / findViewById
        MainActivity.get_flag(4919)
        return res
    end)
end