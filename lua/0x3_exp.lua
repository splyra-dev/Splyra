local Java = require("Java")


function onPackageReady(param)
    local a = Java.use("com.ad2001.frida0x3.Checker")
    a.code = 512
end