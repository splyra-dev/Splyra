local Java = require("Java")


function onPackageReady(param)
    local MainActivity = Java.use("com.ad2001.frida0x5.MainActivity")
    MainActivity.onCreate:hook(function(chain)

        local res = chain:proceed()

        local main_act = chain.this
        main_act.flag(1337)

        return res
    end)
end