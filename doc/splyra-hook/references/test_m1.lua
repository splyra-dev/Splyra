local Java = require("Java")
local Log = require("Log")

assert(Java.isReady(), "Java runtime not ready")

local TextView = Java.use("android.widget.TextView")
local View = Java.use("android.view.View")
local JString = Java.use("java.lang.String")
local ArrayList = Java.use("java.util.ArrayList")
local StringBuilder = Java.use("java.lang.StringBuilder")
local ContextCls = Java.use("android.content.Context")

local results = {}
local function check(name, cond, detail)
    assert(cond, "[FAIL] " .. name .. (detail and (": " .. tostring(detail)) or ""))
    results[#results + 1] = "[OK] " .. name .. (detail and (" (" .. tostring(detail) .. ")") or "")
end

-- 1. findMethod / findMethods / tryFindMethod with exact, short type alias, arrays, regex, lua patterns
do
    local mValueOfBytes = JString:findMethod({
        name = "valueOf",
        returnType = "String",
        params = { "char[]" },
        modifiers = "public static",
    })
    check("JString.valueOf(char[])", mValueOfBytes:signature():find("java.lang.String valueOf%(char%[%]%)") ~= nil, mValueOfBytes:signature())

    local mNoArgLen = JString:findMethod({
        name = "length",
        returnType = "int",
        params = {},
        modifiers = "public !static",
    })
    check("JString.length()", mNoArgLen.paramCount == 0 and mNoArgLen.isPublic and not mNoArgLen.isStatic, mNoArgLen:signature())

    -- Fuzzy params: "*", "..", JavaClass inside params
    local tvCtorsWildcard = TextView:findConstructors({ "*", ".." })
    check("TextView ctors {'*', '..'}", #tvCtorsWildcard >= 3, "count=" .. #tvCtorsWildcard)

    local tvCtorsCtxDots = TextView:findConstructors({ ContextCls, ".." })
    check("TextView ctors {ContextCls, '..'}", #tvCtorsCtxDots == #tvCtorsWildcard, "count=" .. #tvCtorsCtxDots)

    local tvCtor4 = TextView:findConstructor({ "Context", "*", "int", "int" })
    check("TextView 4-arg ctor with '*'", tvCtor4.paramCount == 4, tvCtor4:signature())

    local mDotsEnd = View:findMethod({
        name = "measure",
        params = { "int", "int" },
    })
    check("View.measure(int, int)", mDotsEnd.name == "measure", mDotsEnd:signature())

    local mDotsMid = View:findMethod({
        name = "setPadding",
        params = { "int", "..", "int" },
        paramCount = { min = 4, max = 4 },
    })
    check("View.setPadding(int, .., int)", mDotsMid.paramCount == 4, mDotsMid:signature())

    -- paramCount range + regex + lua pattern + index / last / optional
    local getters = TextView:findMethods({
        name = "regex:^get(Text|Visibility)$",
        paramCount = { min = 0, max = 1 },
        modifiers = "public !static !synthetic !bridge",
        superclass = true,
    })
    check("TextView regex:^get(Text|Visibility)$ w/ superclass=true", #getters >= 2, "count=" .. #getters)

    local luaColors = TextView:findMethods({
        name = "lua:^get.*Color$",
        modifiers = "!static",
    })
    check("TextView lua:^get.*Color$", #luaColors >= 1, "count=" .. #luaColors)

    -- Modifiers: private, package-private
    local privView = View:findMethods({ modifiers = "private !static" })
    check("View private !static methods", #privView > 0 and privView[1].isPrivate and not privView[1].isStatic, "count=" .. #privView)

    local pkgView = View:findMethods({ modifiers = "package" })
    check("View package-private methods", #pkgView > 0 and not pkgView[1].isPublic and not pkgView[1].isPrivate and not pkgView[1].isProtected, "count=" .. #pkgView)

    -- index, negative index, last, optional
    local allValueOf = JString:findMethods({ name = "valueOf", modifiers = "public static" })
    local firstVO = JString:findMethod({ name = "valueOf", modifiers = "public static", index = 1 })
    local lastVO1 = JString:findMethod({ name = "valueOf", modifiers = "public static", index = -1 })
    local lastVO2 = JString:findMethod({ name = "valueOf", modifiers = "public static", last = true })
    check("index=1 / index=-1 / last=true", firstVO:signature() == allValueOf[1]:signature() and lastVO1:signature() == allValueOf[#allValueOf]:signature() and lastVO1:signature() == lastVO2:signature())

    local missingOpt = TextView:findMethod({ name = "__nonexistent_xyz__", optional = true })
    local missingTry = TextView:tryFindMethod({ name = "setVisibility" }) -- declared on View, not TextView
    check("optional=true & tryFindMethod(superclass=false)", missingOpt == nil and missingTry == nil)

    -- superclass = false vs true vs "interfaces"
    local visFromSuper = TextView:findMethod({ name = "setVisibility", superclass = true })
    check("TextView:findMethod(setVisibility, superclass=true)", visFromSuper.declaringClass.name == "android.view.View", visFromSuper:signature())

    local ifaceForEach = ArrayList:findMethod({ name = "forEach", superclass = "interfaces" })
    check("ArrayList superclass='interfaces' finds Iterable/ArrayList forEach", ifaceForEach ~= nil, ifaceForEach:signature())

    local subIfaceMethod = ArrayList:findMethod({
        name = "spliterator",
        superclass = "interfaces",
        annotations = {},
    })
    check("ArrayList spliterator w/ annotations={}", subIfaceMethod ~= nil, subIfaceMethod:signature())
end

-- 2. Annotations filter + metadata
do
    local depMethod = View:tryFindMethod({ annotations = "Deprecated" })
    if not depMethod then
        depMethod = JString:tryFindMethod({ annotations = "Deprecated" })
    end
    check("Lazy annotation filter ('Deprecated')", depMethod ~= nil, depMethod and (depMethod:signature() .. " anns=" .. table.concat(depMethod:annotations(), ",")) or "none")

    local depClsAnns = JString:annotations()
    check("Class:annotations() returns table", type(depClsAnns) == "table")
end

-- 3. where predicate (both success & safe pcall error tracking)
do
    local exactOnePublic = StringBuilder:findMethods({
        where = function(m)
            return m.name == "capacity" and m.paramCount == 0 and m.isPublic
        end
    })
    check("where predicate finds StringBuilder.capacity()", #exactOnePublic == 1, exactOnePublic[1]:signature())
end

-- 4. Live Hook + Unhook on StringBuilder:findMethod({ name = "capacity", params = {} })
do
    local sbCap = StringBuilder:findMethod({ name = "capacity", params = {} })
    local orig = StringBuilder(16).capacity()
    local h = sbCap:replaceReturn(12345)
    local hooked = StringBuilder(16).capacity()
    h:unhook()
    local after = StringBuilder(16).capacity()
    check("Live Hook+Unhook via findMethod", hooked == 12345 and after == orig, string.format("orig=%d hooked=%d after=%d", orig, hooked, after))
end

-- 5. findField / findFields / tryFindField
do
    local visibleFld = View:findField({
        name = "VISIBLE",
        type = "int",
        modifiers = "public static final",
    })
    check("View.VISIBLE field", visibleFld:get() == 0 and visibleFld.isStatic and visibleFld.isFinal and visibleFld.isPublic, visibleFld:signature())

    local ctxNone = TextView:tryFindField("mContext")
    local ctxSuper = TextView:findField({ name = "mContext", superclass = true })
    check("TextView mContext superclass=false vs true", ctxNone == nil and ctxSuper.declaringClass.name == "android.view.View", ctxSuper:signature())
    check("Field:annotations() returns table", type(ctxSuper:annotations()) == "table")
end

-- 6. findConstructor invocation (0-arg and array shorthand)
do
    local ctor0 = ArrayList:findConstructor({ params = {} })
    local a0 = ctor0()
    check("ArrayList 0-arg findConstructor + invoke", a0.size() == 0)

    local ctor1 = ArrayList:findConstructor({ "int" })
    local a1 = ctor1(16)
    a1.add("hi")
    check("ArrayList shorthand {'int'} findConstructor + invoke", a1.size() == 1 and a1[0] == "hi")
end

-- 7. Structured KavaRef-style failure diagnostics + where [!] error + typo check
do
    local ok1, err1 = pcall(function()
        View:findMethod({
            name = "regex:^setVis",
            returnType = "void",
            params = { "String" },
        })
    end)
    check("Diagnostic on narrowed-to-0 findMethod",
        not ok1
        and tostring(err1):find("Filter breakdown:", 1, true) ~= nil
        and tostring(err1):find("<-- narrowed to 0 here!", 1, true) ~= nil
        and tostring(err1):find("Last non-empty candidates", 1, true) ~= nil
        and tostring(err1):find("setVisibility(int)", 1, true) ~= nil,
        tostring(err1):gsub("\n", " | "))

    local ok2, err2 = pcall(function()
        JString:findMethod({
            name = "length",
            where = function() error("boom_pred") end,
        })
    end)
    check("Diagnostic records [!] on where exception",
        not ok2
        and tostring(err2):find("[!]", 1, true) ~= nil
        and tostring(err2):find("boom_pred", 1, true) ~= nil,
        tostring(err2):gsub("\n", " | "))

    local ok3, err3 = pcall(function()
        JString:findMethod({ retrunType = "int" })
    end)
    check("Rejects unknown filter key typo",
        not ok3 and tostring(err3):find("unknown filter key 'retrunType'", 1, true) ~= nil,
        tostring(err3))
end

-- 8. Hierarchy helpers
do
    local chain = TextView:superChain()
    local chainNames = {}
    for i, c in ipairs(chain) do chainNames[i] = c.name end
    check("TextView:superChain()", #chain >= 2 and chainNames[1] == "android.view.View" and chainNames[#chainNames] == "java.lang.Object", table.concat(chainNames, " -> "))

    local ifaces = ArrayList:interfaces()
    local ifaceSet = {}
    for _, c in ipairs(ifaces) do ifaceSet[c.name] = true end
    check("ArrayList:interfaces()", ifaceSet["java.util.List"] and ifaceSet["java.util.RandomAccess"] and ifaceSet["java.util.Collection"] and ifaceSet["java.lang.Iterable"], "count=" .. #ifaces)
end

-- 9. Backward compatibility checks
do
    local oldMs1 = JString:methods("valueOf")
    local oldMs2 = JString:methods({ returnType = "String", paramCount = 1, isStatic = true })
    local oldFs = View:fields({ name = "VISIBLE", isStatic = true })
    local ctorBytes = JString:constructors():overload("byte[]")
    local sFromBytes = ctorBytes(Java.array("byte", { 79, 75 }))
    check("Backward compat methods/fields/constructors/$init",
        #oldMs1 >= 5 and #oldMs2 >= 5 and #oldFs == 1 and tostring(sFromBytes) == "OK" and JString["$init"] ~= nil)
end

return table.concat(results, "\n")
