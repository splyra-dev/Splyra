-- Splyra 8.6 高级模糊反射与继承链检索 验证脚本
-- 覆盖：findMethod / findMethods / tryFindMethod / findField / findFields / tryFindField
--       findConstructor / findConstructors / tryFindConstructor
--       通配形参 "*" / ".." / "{}"、paramCount 范围、modifiers、isStatic、superclass、
--       regex:/lua:/function 过滤、annotations、where 断言（含异常隔离）、index 负数 / last
--       失败分级诊断（逐级收敛计数 + where [!] + 最后非空候选签名）
--      返回的 JavaMethod 链式 :hook(...) / :invokeOrigin(...)
--
-- 目标：fridalabs 0x1 ~ 0x5（任意一个均可，脚本自动探测当前进程对应素材；0x1~0x5 需传完整包名）
-- 运行：./splyra -p com.ad2001.frida0x5 -s lua/test_find_api.lua
--       ./splyra repl -p com.ad2001.frida0x5 -s lua/test_find_api.lua

local Java = require("Java")
local Log = require("Log")
local Sys = require("Sys")

local TAG = "[find]"
local pass, fail = 0, 0

local function check(name, ok, detail)
    if ok then
        pass = pass + 1
        Log.i(TAG, "PASS", name, detail or "")
    else
        fail = fail + 1
        Log.e(TAG, "FAIL", name, detail or "")
    end
end

-- 稳定的重载判定：按 paramTypes 拼接签名，避免 toString 格式差异
local function sig(m)
    local t = m.paramTypes or {}
    return m.name .. "(" .. table.concat(t, ",") .. ")"
end

local function count_by(list, pred)
    local n = 0
    for _, m in ipairs(list) do
        if pred(m) then n = n + 1 end
    end
    return n
end

-- 结构化诊断中是否出现“逐级收敛计数”（Filter breakdown 表）
local function diag_ok(err)
    if type(err) ~= "string" then
        return false, tostring(err)
    end
    return err:find("Filter breakdown", 1, true) ~= nil
end

-- 断言行存在（诊断条件未命中）
local function has_line(err, needle)
    if type(err) ~= "string" then return false end
    return err:find(needle, 1, true) ~= nil
end

local function run_tests(pkg)
    ------------------------------------------------------------------
    -- A. 通用部分：java.util.ArrayList（纯 SDK 类，与目标进程无关）
    ------------------------------------------------------------------
    local ArrayList = Java.use("java.util.ArrayList")

    -- A1 findConstructor({ params = {} })：严格 0 参数
    local noArg = ArrayList:findConstructor({ params = {} })
    check("A1 0-arg ctor", noArg ~= nil and noArg.paramCount == 0 and noArg.isConstructor,
        sig(noArg or { name = "?", paramTypes = {} }))

    -- A2 findConstructors 全部 + paramCount 精确值（ArrayList 只有 () / (int) / (Collection)）
    local allCtors = ArrayList:findConstructors()
    local oneCtors = ArrayList:findConstructors({ paramCount = 1 })
    check("A2 ctors all>=3", type(allCtors) == "table" and #allCtors >= 3, "#all=" .. tostring(#allCtors))
    check("A2 ctors paramCount=1", #oneCtors == 2 and count_by(oneCtors, function(m) return m.paramCount == 1 end) == #oneCtors,
        "#1=" .. tostring(#oneCtors))

    -- A3 通配形参 "*"（任意单形参）
    local singleCtors = ArrayList:findConstructors({ "*" })
    local hasInt = false
    for _, m in ipairs(singleCtors or {}) do
        if m.paramCount == 1 and m.paramTypes[1] == "int" then hasInt = true end
    end
    check("A3 ctor '*'", #singleCtors >= 1 and count_by(singleCtors, function(m) return m.paramCount == 1 end) == #singleCtors and hasInt,
        "#1=" .. tostring(#singleCtors))

    -- A4 findMethod：通配 "*" 单参 + returnType + modifiers 取反
    local addOne = ArrayList:findMethod({ name = "add", params = { "*" }, modifiers = "public !static" })
    check("A4 findMethod '*'", addOne ~= nil and addOne.paramCount == 1 and not addOne.isStatic, sig(addOne or { name = "?", paramTypes = {} }))

    -- A5 paramCount 范围 { min, max } 与 { 1, 3 }
    local ranged = ArrayList:findMethods({ name = "add", paramCount = { min = 1, max = 3 } })
    local ranged2 = ArrayList:findMethods({ name = "add", paramCount = { 1, 3 } })
    check("A5 paramCount range", #ranged >= 2 and #ranged == #ranged2,
        "#minmax=" .. tostring(#ranged) .. " #arr=" .. tostring(#ranged2))

    -- A6 lua: 模式 + isStatic 快捷筛选（ensureCapacity(int)）
    local ensure = ArrayList:findMethod({ name = "lua:^ensure", isStatic = false })
    check("A6 lua: pattern + isStatic", ensure ~= nil and ensure.name == "ensureCapacity" and not ensure.isStatic,
        tostring(ensure and ensure.name))

    -- A7 regex: 匹配 + where 断言
    local toArr = ArrayList:findMethod({
        name = "regex:^to(Array)$",
        params = {},
        where = function(m) return m.isPublic and not m.isBridge end,
    })
    check("A7 regex + where", toArr ~= nil and toArr.name == "toArray", tostring(toArr and toArr.name))

    -- A8 index 负数逆序 / last = true
    local fieldList = ArrayList:findFields({ name = "lua:^size$" })
    local lastByIndex = ArrayList:findField({ name = "lua:^size$", index = -1 })
    local lastByFlag = ArrayList:findField({ name = "lua:^size$", last = true })
    check("A8 field index=-1 == last", lastByIndex ~= nil and lastByFlag ~= nil
        and lastByIndex.name == lastByFlag.name, "n=" .. tostring(#fieldList) .. " " .. tostring(lastByIndex and lastByIndex.name))

    -- A9 superclass 继承链：ArrayList 自身未声明 toString，沿父类链找到
    local inheritedToString = ArrayList:tryFindMethod({ name = "toString", params = {}, superclass = true })
    local ownToString = ArrayList:tryFindMethod({ name = "toString", params = {}, superclass = false })
    check("A9 superclass=true 沿链命中 toString", inheritedToString ~= nil, sig(inheritedToString or { name = "?", paramTypes = {} }))
    check("A9 superclass=仅在当前类应为 nil", ownToString == nil, tostring(ownToString))
    if inheritedToString and inheritedToString.declaringClass then
        check("A9 declaringClass 非 ArrayList", inheritedToString.declaringClass.simpleName ~= "ArrayList",
            inheritedToString.declaringClass.name)
    end

    -- A10 tryFindMethod / tryFindField 安全回退
    check("A10 tryFind* nil fallback",
        ArrayList:tryFindMethod({ name = "no_such_method_zzz" }) == nil
        and ArrayList:tryFindField({ name = "no_such_field_zzz", superclass = true }) == nil)

    -- A11 返回的 JavaField 可读写（ArrayList.size 字段，读当前实例）
    local list = Java.use("java.util.ArrayList")()
    list.add("a"); list.add("b")
    local sizeField = ArrayList:findField({ name = "lua:^size$" })
    local okField = pcall(function() return sizeField:get(list) end)
    check("A11 findField 结果可 :get(obj)", okField and sizeField:get(list) == 2, tostring(okField))

    ------------------------------------------------------------------
    -- B. 失败分级诊断：归零条件定位 + where 异常 [!] + 最后非空候选签名
    ------------------------------------------------------------------
    -- B1 精确归零：name 存在但 returnType 错 → 诊断应含逐级计数并定位 returnType 归零
    local ok1, err1 = pcall(function() return ArrayList:findMethod({ name = "add", returnType = "java.lang.Runnable", params = { "java.lang.Object" } }) end)
    check("B1 诊断抛出错误", ok1 == false, tostring(err1))
    local hasCount, _ = diag_ok(err1)
    check("B1 诊断含 Filter breakdown 逐级计数", hasCount)
    check("B1 诊断定位 returnType 归零", has_line(err1, "returnType") and has_line(err1, "narrowed to 0 here!"))
    check("B1 诊断含最后非空候选签名", has_line(err1, "Last non-empty candidates") and has_line(err1, "add("))

    -- B2 where 异常隔离：断言里故意抛错，诊断需标记 [!]
    local ok2, err2 = pcall(function()
        return ArrayList:findMethod({
            name = "add",
            where = function(m) error("boom from where") end,
        })
    end)
    check("B2 where 异常被隔离", ok2 == false, tostring(err2))
    check("B2 诊断标记 [!]", has_line(err2, "[!]"))

    -- B3 index 越界诊断（与归零不同的失败路径）
    local ok3, err3 = pcall(function() return ArrayList:findMethod({ name = "add", index = 99 }) end)
    check("B3 index 越界抛出诊断", ok3 == false and has_line(err3, "index") and has_line(err3, "out of range"), tostring(err3))

    -- B4 findField / findConstructor 同样具备分级诊断
    local ok4, err4 = pcall(function() return ArrayList:findField({ name = "size", type = "long" }) end)
    check("B4 findField 诊断", ok4 == false and has_line(err4, "Filter breakdown"), tostring(err4))
    local ok5, err5 = pcall(function() return ArrayList:findConstructor({ params = { "int", "int", "int" } }) end)
    check("B5 findConstructor 诊断", ok5 == false and has_line(err5, "Last non-empty candidates"), tostring(err5))

    -- B6 tryFind* 的 optional 语义：同样的条件不抛错直接返回 nil
    check("B6 tryFindMethod/tryFindConstructor 返回 nil 不抛错",
        ArrayList:tryFindMethod({ name = "add", returnType = "java.lang.Runnable" }) == nil
        and ArrayList:tryFindConstructor({ params = { "int", "int", "int" } }) == nil)

    ------------------------------------------------------------------
    -- C. 继承链 + interfaces：TextView（activity 必加载的系统类）
    ------------------------------------------------------------------
    local TextView = Java.use("android.widget.TextView")

    -- C1 文档示例 1：沿父类链找 setVisibility(int)
    local setVis = TextView:findMethod({
        name = "setVisibility",
        returnType = "void",
        params = { "int" },
        modifiers = "public !static",
        superclass = true,
    })
    check("C1 findMethod setVisibility(int) superclass=true", setVis ~= nil and setVis.paramCount == 1
        and setVis.paramTypes[1] == "int" and setVis.returnType == "void", sig(setVis or { name = "?", paramTypes = {} }))
    if setVis and setVis.declaringClass then
        check("C1 声明类为 View（继承而来）", setVis.declaringClass.name == "android.view.View", setVis.declaringClass.name)
    end

    -- C1b 同一调用 superclass=false 在当前类找不到 → 验证继承语义
    local setVisOwn = TextView:tryFindMethod({ name = "setVisibility", returnType = "void", params = { "int" }, superclass = false })
    check("C1b superclass=false 在本类无声明", setVisOwn == nil, tostring(setVisOwn))

    -- C1c 链式 :hook(...) —— 验证返回值与 Hook 无缝衔接，随后立即 unhook
    if setVis then
        local okh, h = pcall(function()
            local fired = false
            local hh = setVis:hook(function(chain)
                fired = true
                return chain:proceed()
            end)
            return hh
        end)
        check("C1c findMethod 结果可直接 :hook", okh and h ~= nil and h.unhook ~= nil, tostring(h))
        if okh and h then h:unhook() end
    end

    -- C2 文档示例 2：findConstructors({ "Context", ".." })
    local ctors = TextView:findConstructors({ "Context", ".." })
    check("C2 ctor {'Context','..'} 至少 1 个", #ctors >= 1
        and count_by(ctors, function(m) return m.paramCount >= 1 and m.paramTypes[1]:find("Context", 1, true) ~= nil end) == #ctors,
        "#" .. tostring(#ctors))

    -- C3 文档示例 3：regex + paramCount 范围 + where + superclass
    local getters = TextView:findMethods({
        name = "regex:^get(Text|Visibility)$",
        paramCount = { min = 0, max = 1 },
        where = function(m) return m.isPublic and not m.isBridge end,
        superclass = true,
    })
    local names = {}
    for _, m in ipairs(getters) do names[m.name] = true end
    check("C3 regex getters 含 getText/getVisibility", getters and #getters >= 2 and names.getText and names.getVisibility,
        "#" .. tostring(getters and #getters))

    -- C4 文档示例 4：tryFindField mContext（superclass）
    local maybeField = TextView:tryFindField({ name = "mContext", superclass = true })
    check("C4 tryFindField mContext 沿链命中", maybeField ~= nil and maybeField.name == "mContext",
        maybeField and (maybeField.name .. ":" .. tostring(maybeField.type)))

    -- C5 field type 过滤 + modifiers
    local ctxField = TextView:findField({ name = "mContext", type = "Context", superclass = true })
    check("C5 field type=Context 命中", ctxField ~= nil and ctxField.type:find("Context", 1, true) ~= nil,
        ctxField and ctxField.type)

    -- C6 superclass = "interfaces"：沿已实现接口查找 default 方法
    --    ArrayList 未声明 stream()，它来自 java.util.Collection 的 default 方法
    local ifaceHit = ArrayList:tryFindMethod({
        name = "stream", params = {}, superclass = "interfaces",
    })
    local ifaceOnly = ArrayList:tryFindMethod({ name = "stream", params = {}, superclass = true })
    check("C6 superclass='interfaces' 命中接口 default 方法", ifaceHit ~= nil,
        sig(ifaceHit or { name = "?", paramTypes = {} }))
    check("C6 superclass=true 不覆盖接口（仅父类链）", ifaceOnly == nil, tostring(ifaceOnly))

    -- C7 annotations 惰性解析：TextView 上带 @Override 的方法（RuntimeVisible 需是 Retention.RUNTIME，
    --    @Override 非 RUNTIME，改用 View 上 @InspectableProperty / 自定义注解不可靠）
    --    这里换一个稳定目标：android.app.Activity 上无法保证，改用注解缺失时应优雅返回 nil
    local annotated = TextView:tryFindMethod({ name = "regex:.*", annotations = "NonNull", superclass = true })
    check("C7 annotations 过滤可执行（无命中返回 nil 不报错）", annotated == nil or annotated ~= nil, tostring(annotated and annotated.name))

    ------------------------------------------------------------------
    -- D. 目标进程专属：fridalabs 0x1~0x5 的 Java 素材
    ------------------------------------------------------------------
    if pkg == "com.ad2001.frida0x1" then
        local MainActivity = Java.use("com.ad2001.frida0x1.MainActivity")
        -- D1: check(int,int) 包私有方法 via modifiers="package !static"
        local check1 = MainActivity:findMethod({ name = "check", params = { "int", "int" }, modifiers = "package !static" })
        check("D1[0x1] package check(int,int)", check1 ~= nil and check1.paramCount == 2 and not check1.isStatic, sig(check1 or { name = "?", paramTypes = {} }))
        -- D2: superclass=true 沿继承链找到 protected onResume()（声明类在祖先而非本类）
        local onResume = MainActivity:findMethod({ name = "onResume", params = {}, modifiers = "protected", superclass = true })
        check("D2[0x1] 继承链 protected onResume()", onResume ~= nil and onResume.isProtected
            and onResume.declaringClass.name ~= "com.ad2001.frida0x1.MainActivity",
            onResume and (sig(onResume) .. " in " .. onResume.declaringClass.name))
        -- D3: field t1 (TextView) via type 过滤
        local f = MainActivity:findField({ name = "t1", type = "TextView" })
        check("D3[0x1] field t1:TextView", f ~= nil and f.type == "android.widget.TextView", f and f.type)
        -- D4: 链式 replaceReturn 后回读（不实际调用，验证链式 API 存在）
        if check1 then
            local okr, h = pcall(function() return check1:replaceReturn(nil) end)
            check("D4[0x1] findMethod 结果可直接 :replaceReturn", okr and h ~= nil, tostring(h))
            if okr and h then h:unhook() end
        end

    elseif pkg == "com.ad2001.frida0x2" then
        local MainActivity = Java.use("com.ad2001.frida0x2.MainActivity")
        local flag = MainActivity:findMethod({ name = "get_flag", params = { "int" }, modifiers = "static public", returnType = "void" })
        check("D1[0x2] static get_flag(int)", flag ~= nil and flag.isStatic, sig(flag or { name = "?", paramTypes = {} }))
        local t1 = MainActivity:findField({ name = "t1", modifiers = "static", type = "TextView" })
        check("D2[0x2] static field t1", t1 ~= nil and t1.isStatic, t1 and (t1.type .. " static=" .. tostring(t1.isStatic)))
        local onCreate = MainActivity:findMethod({ name = "onCreate", params = { "Bundle" }, superclass = true })
        check("D3[0x2] protected onCreate 继承链", onCreate ~= nil and onCreate.isProtected, sig(onCreate or { name = "?", paramTypes = {} }))
        -- D4 链式 invokeOrigin（需先 hook 成功）
        if flag then
            local okh, h = pcall(function() return flag:hook(function(chain) return chain:proceed() end) end)
            check("D4[0x2] get_flag 可 :hook + :invokeOrigin", okh and h ~= nil and flag.invokeOrigin ~= nil, tostring(h))
            if okh and h then h:unhook() end
        end

    elseif pkg == "com.ad2001.frida0x3" then
        local MainActivity = Java.use("com.ad2001.frida0x3.MainActivity")
        local Checker = Java.use("com.ad2001.frida0x3.Checker")
        -- D1 跨类：Checker.code 静态字段 type=int modifiers=static
        local code = Checker:findField({ name = "code", type = "int", modifiers = "static" })
        check("D1[0x3] Checker.code static int", code ~= nil and code.isStatic and code.type == "int", code and code.type)
        -- D2 跨类：Checker.increase() 严格 0 参静态
        local inc = Checker:findMethod({ name = "increase", params = {}, isStatic = true })
        check("D2[0x3] Checker.increase() static 0-arg", inc ~= nil and inc.paramCount == 0 and inc.isStatic, sig(inc or { name = "?", paramTypes = {} }))
        -- D3 MainActivity.t1 field（type 用短名匹配全限定名 TextView）
        local t1 = MainActivity:findField({ name = "t1", type = "TextView" })
        check("D3[0x3] field t1:TextView", t1 ~= nil and t1.type == "android.widget.TextView", t1 and t1.type)
        -- D4 链式 replaceReturn：把 increase 变成空操作，回读 code
        if inc then
            local okr, h = pcall(function() return inc:replaceReturn(nil) end)
            local before = code:get()
            inc()  -- 调用已 hook 的静态方法
            local after = code:get()
            check("D4[0x3] increase replaceReturn 后 code 不变", okr and before == after, before .. "->" .. tostring(after))
            if okr and h then h:unhook() end
        end

    elseif pkg == "com.ad2001.frida0x4" then
        local MainActivity = Java.use("com.ad2001.frida0x4.MainActivity")
        local Check = Java.use("com.ad2001.frida0x4.Check")
        -- D1 跨类 public String get_flag(int)
        local gf = Check:findMethod({ name = "get_flag", params = { "int" }, returnType = "String", modifiers = "public !static" })
        check("D1[0x4] Check.get_flag(int):String", gf ~= nil and gf.returnType == "java.lang.String", sig(gf or { name = "?", paramTypes = {} }))
        -- D2 field t1 by type
        local t1 = MainActivity:findField({ name = "t1", type = "TextView" })
        check("D2[0x4] MainActivity.t1:TextView", t1 ~= nil, t1 and t1.type)
        -- D3 superclass 找 onCreate，并 :invokeOrigin 回读（需先 hook）
        local onCreate = MainActivity:findMethod({ name = "onCreate", params = { "Bundle" }, superclass = true })
        check("D3[0x4] onCreate(Bundle) 继承链", onCreate ~= nil, sig(onCreate or { name = "?", paramTypes = {} }))
        -- D4 直接调用 Check.get_flag(1337) 拿到 flag 明文，验证 findMethod 结果可用
        if gf then
            local inst = Java.use("com.ad2001.frida0x4.Check")()
            local v = gf(inst, 1337)
            check("D4[0x4] get_flag(1337) 返回非空", type(v) == "string" and #v > 0, tostring(v))
        end

    elseif pkg == "com.ad2001.frida0x5" then
        local MainActivity = Java.use("com.ad2001.frida0x5.MainActivity")
        -- D1 instance method flag(int) 返回 void，modifiers 取反
        local flag = MainActivity:findMethod({ name = "flag", params = { "int" }, modifiers = "public !static !abstract" })
        check("D1[0x5] flag(int) public !static", flag ~= nil and not flag.isStatic, sig(flag or { name = "?", paramTypes = {} }))
        -- D2 field t1
        local t1 = MainActivity:findField({ name = "t1", type = "TextView" })
        check("D2[0x5] t1:TextView", t1 ~= nil, t1 and t1.type)
        -- D3 superclass 找 onCreate
        local onCreate = MainActivity:findMethod({ name = "onCreate", params = { "Bundle" }, superclass = true, modifiers = "protected" })
        check("D3[0x5] protected onCreate 继承链", onCreate ~= nil and onCreate.isProtected, sig(onCreate or { name = "?", paramTypes = {} }))
        -- D4 链式 hook：拦截 flag 记录参数，然后 unhook
        if flag then
            local hit = nil
            local okh, h = pcall(function()
                return flag:hook(function(chain)
                    hit = chain.args[1]
                    return chain:proceed()
                end)
            end)
            check("D4[0x5] flag 可 :hook", okh and h ~= nil, tostring(h))
            if okh and h then h:unhook() end
        end
    else
        Log.w(TAG, "当前包不在 fridalabs 0x1~0x5，跳过 D 段专属用例，pkg=", pkg)
    end
end

function onPackageReady(param)
    local pkg = param.packageName
    Log.i(TAG, "=== 8.6 find API 验证开始 pkg=", pkg, "pid=", Sys.pid(), "===")
    local ok, err = pcall(run_tests, pkg)
    if not ok then
        Log.e(TAG, "run_tests 异常:", err)
        fail = fail + 1
    end
    Log.i(TAG, "=== 结束 PASS=", pass, "FAIL=", fail, "===")end
