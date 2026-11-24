local Native = require("Native")


function onNativeInit()

    Native.onLoad("libfrida0xb.so", function(mod)

        local target= mod:symbol("Java_com_ad2001_frida0xb_MainActivity_getFlag")
        --target:offset(0x28):nop()


        --x = target + 0x28
        --x:nop()

        --p = target:offset(0x28):patchHex("1F 20 03 D5")
        --p:modify()



    end)

end