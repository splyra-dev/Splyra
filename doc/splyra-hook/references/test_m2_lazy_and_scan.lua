local Dex = require("Dex")
local Java = require("Java")
local Native = require("Native")
local Sys = require("Sys")

-- 目标包名前缀自动取自当前进程（去掉 :subproc 后缀）
local PKG = Sys.packageName()

local t0 = Sys.timeMs()
local out = {}
local function ok(name, cond, detail)
    assert(cond, "[FAIL] " .. name .. (detail and (": " .. tostring(detail)) or ""))
    out[#out + 1] = "[OK] " .. name .. (detail and (" (" .. tostring(detail) .. ")") or "")
end

local function hasDexKitMapped()
    return Native.module("libdexkit.so") ~= nil
end

-- 1. Lazy Load Proof (before any Dex.open / Dex.with)
ok("Lazy: Dex.isLoaded() == false initially", Dex.isLoaded() == false)
ok("Lazy: libdexkit.so NOT loaded initially (Native.module)", not hasDexKitMapped())
ok("Lazy alias: Java.dex == Dex", Java.dex == Dex and Dex.isLoaded() == false)

local offCls = Dex.class("java.lang.String"):toJava()
local offMet = Dex.method("Ljava/lang/String;->length()I"):toJava()
local offFld = Dex.field("Landroid/view/View;->VISIBLE:I"):toJava()
ok("Offline descriptor resolution w/o .so",
    offCls.name == "java.lang.String" and offMet.name == "length" and offFld:get() == 0 and Dex.isLoaded() == false and not hasDexKitMapped())

-- Live hook via offline DexMethod descriptor (ArrayList.isEmpty)
do
    local ArrayList = Java.use("java.util.ArrayList")
    local list = ArrayList()
    list.add("item")
    local h = Dex.method("Ljava/util/ArrayList;->isEmpty()Z"):replaceReturn(true)
    local during = list.isEmpty()
    h:unhook()
    local after = list.isEmpty()
    ok("Offline DexMethod:replaceReturn + unhook w/o .so", during == true and after == false and not hasDexKitMapped())
end

-- 2. Full APK Search, Wildcards, Batch, Cross-Refs, toJava Interop
local pickedCls, pickedMethod, pickedField

Dex.with(function(d)
    local count = d:dexCount()
    ok("Dex.with opened APK dexCount > 0 & loaded .so", count > 0 and Dex.isLoaded() == true and hasDexKitMapped(), "dexCount=" .. count)

    local appClasses = d:findClasses({
        packages = { PKG },
        modifiers = "public !interface !abstract",
        methodCount = { min = 3 },
        fieldCount = { min = 1 },
        where = function(c)
            if c.name:find("%.R%$") or c.name:sub(-2) == ".R" then return false end
            for _, cm in ipairs(c:methods()) do
                if cm.isMethod and not cm.isSynthetic then return true end
            end
            return false
        end,
    })
    assert(#appClasses > 0, "no classes found in " .. PKG)
    ok("findClasses(packages, modifiers, methodCount, fieldCount)", #appClasses > 0, "count=" .. #appClasses)

    -- Pick a class that has both methods and fields, verify class helpers + interop
    pickedCls = appClasses[1]
    local javaCls = pickedCls:toJava()
    ok("DexClass:toJava() & metadata", javaCls.name == pickedCls.name and #pickedCls:methods() >= 2 and #pickedCls:fields() >= 1, pickedCls.name)
    local sc = pickedCls:superClass()
    ok("DexClass:superClass() / interfaces() / annotations()", type(pickedCls:interfaces()) == "table" and type(pickedCls:annotations()) == "table" and (sc == nil or sc.name ~= nil))

    -- Pick a concrete normal method from pickedCls
    for _, cm in ipairs(pickedCls:methods()) do
        if cm.isMethod and not cm.isSynthetic then
            pickedMethod = cm
            break
        end
    end
    assert(pickedMethod ~= nil, "no normal method on " .. pickedCls.name)

    -- Pass JavaClass / JavaMethod / JavaField back into DexSession (verifies sanitizeForJson ordering fix!)
    local roundCls = d:getClass(javaCls)
    local jMethod = pickedMethod:toJava()
    local roundMet = d:getMethod(jMethod)
    pickedField = pickedCls:fields()[1]
    local jField = pickedField:toJava()
    local roundFld = d:getField(jField)
    ok("Java <-> Dex round-trip (Class/Method/Field)",
        roundCls == pickedCls and roundMet == pickedMethod and roundFld == pickedField,
        pickedField:signature())

    -- Also test scoped class search + wildcard '..' & tryFind*
    local zeroArgMethods = d:findMethods({
        packages = { PKG },
        params = {},
        modifiers = "!static !synthetic",
        findFirst = false,
        where = function(m) return m.isMethod end,
    })
    local atLeast1Arg = d:findMethods({
        packages = { PKG },
        params = { "..", "*" },
        modifiers = "!synthetic",
        where = function(m) return m.isMethod and m.paramCount >= 1 end,
    })
    -- 语义断言：params={} 的结果必须全为 0 参；{'..','*'} 的结果必须全 >=1 参。
    -- 不强求两个方向都有命中（小目标类可能只有 0 参或只有多参方法）。
    local zeroOk = true
    for _, m in ipairs(zeroArgMethods) do
        if m.paramCount ~= 0 then zeroOk = false break end
    end
    local argOk = true
    for _, m in ipairs(atLeast1Arg) do
        if m.paramCount < 1 then argOk = false break end
    end
    ok("Method params={} & wildcard {'..', '*'} post-filter",
        zeroOk and argOk and (#zeroArgMethods + #atLeast1Arg) > 0,
        string.format("0arg=%d >=1arg=%d", #zeroArgMethods, #atLeast1Arg))

    local noneTry = d:tryFindMethod({ name = "__no_such_method_m2__" })
    local okErr, errMsg = pcall(function()
        d:findMethod({ name = "__no_such_method_m2__" })
    end)
    ok("tryFindMethod returns nil & findMethod throws diagnostic", noneTry == nil and not okErr and tostring(errMsg):find("[Dex.findMethod]", 1, true) ~= nil)

    -- Find a method in PKG with usingStrings and opNames to test bytecode/xref search (C++ prefiltered)
    local tScan0 = Sys.timeMs()
    local targetWithStr = d:tryFindMethod({
        packages = { PKG },
        modifiers = "!synthetic !abstract",
        usingStrings = { "i:contains:note" },
        opCodes = { match = "contains", size = { min = 4 } },
        where = function(m) return m.isMethod end,
    })
    if not targetWithStr then
        targetWithStr = d:tryFindMethod({
            packages = { PKG },
            modifiers = "!synthetic !abstract",
            usingStrings = { "contains:a" },
            opCodes = { match = "contains", size = { min = 4 } },
            where = function(m) return m.isMethod end,
        })
    end
    local scanMs = Sys.timeMs() - tScan0
    if targetWithStr then
        local s0 = targetWithStr:usingStrings()[1]
        local ops = targetWithStr:opNames()
        local byStr = d:findMethods({
            inClasses = { targetWithStr:declaredClass() },
            usingStrings = { "eq:" .. s0 },
        })
        local byOps = d:findMethods({
            inClasses = { targetWithStr:declaredClass() },
            opCodes = { opNames = { ops[1], ops[2] }, match = "startsWith" },
        })
        local matchedStr, matchedOps = false, false
        for _, m in ipairs(byStr) do if m == targetWithStr then matchedStr = true end end
        for _, m in ipairs(byOps) do if m == targetWithStr then matchedOps = true end end
        ok("Bytecode query usingStrings & opCodes (startsWith)", matchedStr and matchedOps, string.format("%dms | %s", scanMs, s0))

        -- Verify cross-reference accessors
        local callers = targetWithStr:callers()
        local invokes = targetWithStr:invokes()
        local nums = targetWithStr:usingNumbers()
        local uf = targetWithStr:usingFields()
        local pnames = targetWithStr:paramNames()
        ok("Method cross-refs (callers/invokes/usingNumbers/usingFields/opCodes/paramNames)",
            type(callers) == "table" and type(invokes) == "table" and type(nums) == "table" and type(uf) == "table" and #targetWithStr:opCodes() == #ops and (pnames == nil or type(pnames) == "table"),
            string.format("callers=%d invokes=%d nums=%d uf=%d", #callers, #invokes, #nums, #uf))

        -- Test batchFindClasses & batchFindMethods (explicit groups & shorthand)
        local bCls = d:batchFindClasses({
            packages = { PKG },
            groups = { grpA = { "eq:" .. s0 } },
        })
        local bMet = d:batchFindMethods({
            packages = { PKG },
            grpB = { "eq:" .. s0 },
        })
        ok("batchFindClasses & batchFindMethods (shorthand)",
            bCls.grpA and #bCls.grpA >= 1 and bMet.grpB and #bMet.grpB >= 1)
    else
        ok("Bytecode query skipped (no strings in " .. PKG .. "?)", false, "unexpected")
    end

    -- Field readers / writers check (capped outer loop)
    local tFld0 = Sys.timeMs()
    local fldWithAccess = nil
    local fldChecks = 0
    for i = 1, math.min(#appClasses, 10) do
        local cls = appClasses[i]
        for _, f in ipairs(cls:fields()) do
            fldChecks = fldChecks + 1
            if #f:readers() > 0 or #f:writers() > 0 then
                fldWithAccess = f
                break
            end
            if fldChecks >= 25 then break end
        end
        if fldWithAccess or fldChecks >= 25 then break end
    end
    ok("DexField:readers() / writers() / annotations()",
        fldWithAccess ~= nil and type(fldWithAccess:annotations()) == "table",
        fldWithAccess and string.format("%dms %s r=%d w=%d", Sys.timeMs() - tFld0, fldWithAccess:signature(), #fldWithAccess:readers(), #fldWithAccess:writers()) or ("none after " .. tostring(fldChecks)))
end)

-- 3. Memory DEX mode + exportDex
do
    local app = Java.application()
    local tmpDir = tostring(app.getCacheDir().getAbsolutePath()) .. "/splyra_dex_export_test"
    Dex.with({ memory = true }, function(md)
        local mCount = md:dexCount()
        local exp = md:exportDex(tmpDir)
        ok("Memory DEX mode + exportDex", mCount > 0 and exp.count > 0, string.format("dexCount=%d exported=%d", mCount, exp.count))
    end)
    local JFile = Java.use("java.io.File")
    local dirObj = JFile(tmpDir)
    local files = dirObj.listFiles()
    if files then
        for i = 0, #files - 1 do files[i].delete() end
    end
    dirObj.delete()
end

-- 4. Version-aware cache cold write + force=true
do
    Dex.clearCache()
    local coldCalls = 0
    local cachedRes = Dex.cached("m2_verify_cache", function(d)
        coldCalls = coldCalls + 1
        return {
            cls = d:getClass(pickedCls.descriptor),
            method = d:getMethod(pickedMethod.descriptor),
            field = d:getField(pickedField.descriptor),
            tag = "ok",
        }
    end)
    assert(coldCalls == 1 and cachedRes.tag == "ok")

    local forcedCalls = 0
    Dex.cached("m2_verify_cache", { force = true }, function(d)
        forcedCalls = forcedCalls + 1
        return cachedRes
    end)
    local info = Dex.cacheInfo()
    local foundEntry = false
    for _, f in ipairs(info.files or {}) do
        if f.key == "m2_verify_cache" and f.valid == true then foundEntry = true end
    end
    ok("Dex.cached cold write, force=true & cacheInfo valid", coldCalls == 1 and forcedCalls == 1 and foundEntry, tostring(info.dir))
end

ok("Total cold scan elapsed", true, string.format("%dms", Sys.timeMs() - t0))
return table.concat(out, "\n")
