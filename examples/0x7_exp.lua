local Java = require("Java")

function onPackageReady(param)
    -- Solution 1
    local MainActivity = Java.use("com.ad2001.frida0x7.MainActivity")
    MainActivity.onCreate:hook(function(chain)
        local res = chain:proceed()
        local checker = Java.use("com.ad2001.frida0x7.Checker")
        local checker_obj  = checker(600, 600)
        chain.this.flag(checker_obj)
        return res
    end)

    -- Solution 2
    local a =  Java.use("com.ad2001.frida0x7.Checker")
    a["$init"]:hook(function(chain)
           return chain:proceed(600, 600)
    end)
end