local Native = require("Native")
local ffi = require("ffi")

function onNativeInit()
    print("onNativeInit")
    --
    --local strcmp_ptr = Native.dlsym("libc.so", "strcmp")
    --strcmp_ptr:hook("int (*)(const char *s1, const char *s2)", function(orig, a, b)
    --    if a ~= nil and b ~= nil then
    --        local s1 = ffi.string(a)
    --        local s2 = ffi.string(b)
    --        if s1 == "666666" or s2 == "666666" then
    --            print("hit strcmp:", s1, s2)
    --        end
    --    end
    --    return orig(a, b)
    --end)

    ---- 2. onLoad 第 3 参数直接传入 Module 对象（兼容原有 2 参数写法）
    --Native.onLoad("liba0x9.so", function(mod)
    --    print("Loaded:", mod.name, "base=", mod.base, "size=", mod.size)
    --    -- 支持 mod:hook(symbol | offset | ptr, sig, fake)
    --    mod:hook("Java_com_ad2001_a0x9_MainActivity_check_1flag", "int (*)(void*, void*)", function(orig, env, thiz)
    --        return 0x539
    --    end)
    --    -- 支持地址偏移、特征码扫描与一键 Patch
    --    --local p = mod:offset(0x1234)
    --    --local patch = p:retInt(1337)
    --    -- patch:restore()
    --end)
    
    
    --Native.onLoad("libfrida0xa.so",function(mod)
    --    mod:call("_Z8get_flagii","void (*)(int, int)",1,2)
    --end)
    --
    --Native.onLoad("libfrida0xb.so", function(mod)
    --    local target= mod:symbol("Java_com_ad2001_frida0xb_MainActivity_getFlag")
    --    print(target)
    --    print(target:offset(0x28))
    --    target:offset(0x28):nop()
    --
    --
    --end)
end
--Native.onLoad("liba0x9.so", function(handle, full_name)
--    print("SO 加载:", full_name, handle)
--
--    local addr = Native.dlsym(handle, "Java_com_ad2001_a0x9_MainActivity_check_1flag")
--    local hook_id = Native.hook(addr, "int (*)(void*, void*)", function(orig, a, b)
--        print("orig =", orig)
--        return 0x539
--    end)
--    print("id =", hook_id)
--end)
