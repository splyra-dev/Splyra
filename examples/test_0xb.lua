-- FridaLabs 0xb 测试脚本（com.ad2001.frida0xb）
-- 运行方式：./splyra repl -p 0xb -l lua/test_0xb.lua
-- 验证能力：mod:symbol、Ptr:offset、Ptr:hex、Ptr:readU32、Ptr:nop、MemoryPatch(:isApplied/:restore/:modify)、mod:scan

local Native = require("Native")
local Log = require("Log")
local Sys = require("Sys")

function onNativeInit()
    Log.i("[0xb] waiting for libfrida0xb.so in", Sys.packageName())

    Native.onLoad("libfrida0xb.so", function(mod)
        Log.dump(mod)

        local target = mod:symbol("Java_com_ad2001_frida0xb_MainActivity_getFlag")
        assert(target ~= nil, "getFlag symbol not found")

        local patch_site = target:offset(0x28)
        Log.i("[0xb] patch_site =", patch_site, "resolved =", Native.resolve(patch_site))

        Log.d("[0xb] before nop:")
        patch_site:hex(16)
        local orig_insn = patch_site:readU32()

        local patch = patch_site:nop()
        assert(patch ~= nil and patch:isApplied(), "nop patch failed")

        Log.d("[0xb] after nop (orig_u32=" .. string.format("0x%x", orig_insn) .. "):")
        patch_site:hex(16)

        -- 测试 mod:scan 与 MemoryPatch 还原再重应用
        local hits = mod:scan("1F 20 03 D5")
        Log.d("[0xb] first ARM64 NOP in module =", hits)
        assert(patch:restore() == true and not patch:isApplied())
        assert(patch:modify() == true and patch:isApplied())
        Log.i("[0xb] MemoryPatch restore/modify verified, active nop kept!")
    end)
end
