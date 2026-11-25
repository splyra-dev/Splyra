local Java = require("Java")

function onPackageReady(param)
    local MainActivity = Java.use("com.ad2001.frida0x6.MainActivity")
    MainActivity.onCreate:hook(function(chain)
        local res = chain:proceed()
        local checker = Java.use("com.ad2001.frida0x6.Checker")
        local checker_obj = checker()
        checker_obj.num1 = 1234
        checker_obj.num2 = 4321
        chain.this.get_flag(checker_obj)
        return res
    end)
end