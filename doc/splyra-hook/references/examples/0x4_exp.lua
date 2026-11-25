local Java = require("Java")


function onPackageReady(param)
    local check = Java.use("com.ad2001.frida0x4.Check")
    local check_obj = check()
    local res = check_obj.get_flag(1337)
    print(res)
end