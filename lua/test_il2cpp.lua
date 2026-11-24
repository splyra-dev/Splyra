-- IL2CPP 运行时分析 / libtool 风格快捷修改示例脚本
-- 用法示例：./splyra repl -p com.example.game -l lua/test_il2cpp.lua
local Il2Cpp = require("Il2Cpp")
local Log = require("Log")

function onNativeInit()
    Il2Cpp.perform(function()
        Log.i("IL2CPP Ready! modBase=", Il2Cpp.modBase())

        -- 1. 导出解密后的 global-metadata.dat 与实时生成的 dump.cs
        local meta = Il2Cpp.dumpMetadata("/data/local/tmp/global-metadata.dat")
        if meta then
            Log.i("Metadata dumped:", meta.outPath, "size=", meta.size, "ver=", meta.version)
        else
            Log.w("Metadata magic (0xFAB11BAF) not found in memory, continuing with live dump.cs")
        end

        local ok, cs_bytes = Il2Cpp.dumpCs("/data/local/tmp/dump.cs")
        if ok then
            Log.i("dump.cs generated, bytes=", cs_bytes)
        end

        -- 2. 枚举程序集与示例类查询
        local asms = Il2Cpp.assemblies()
        Log.i("Loaded assemblies:", #asms)
        local img = Il2Cpp.image("Assembly-CSharp")
        if img then
            Log.i("Assembly-CSharp classes:", img.classCount)
        end
    end)
end
