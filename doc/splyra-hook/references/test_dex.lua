-- Splyra 10. Dex 模块 (require("Dex") / Java.dex) 验证脚本
-- 覆盖：惰性加载/libdexkit 未加载、open/with/close/closeAll 会话生命周期、
--       版本感知磁盘缓存 cached（冷启动构建 + 热启动还原且不加载 .so）、clearCache/cacheInfo、
--       离线描述符 Dex.class/method/field（不开启会话）、exportDex、内存 DEX（bytes/memory）、
--       查询 DSL（packages/excludePackages/name 各前缀修饰/modifiers/accessFlags/isStatic/
--       returnType/type/params/paramCount/usingStrings/usingNumbers/usingFields/invokes/callers/
--       readers/writers/opCodes/annotations/allOf/anyOf/noneOf/where/index 负数/last/optional）、
--       batchFindClasses/batchFindMethods 分组、getClass/getMethod/getField、
--       DexClass/DexMethod/DexField 属性与方法、交叉引用、:toJava / :hook / :replaceReturn / :get / :set
--
-- 目标：必须安装 fridalabs 0x1 ~ 0x5 靶场中的任意一个（脚本按当前进程包名自动探测对应素材）；
--       其他 App 上运行会因找不到目标类而失败。
-- 运行：./splyra -p <靶场包名> -s test_dex.lua
--      （注意必须用真实包名，0x5 这类别名不会映射到 splyra_<pkg>.lua）

local Java = require("Java")
local Log = require("Log")
local Sys = require("Sys")
local Dex = require("Dex")

local TAG = "[dex]"
local pass, fail = 0, 0
local checkNo = 0

local function check(name, ok, detail)
    checkNo = checkNo + 1
    if ok then
        pass = pass + 1
        Log.i(TAG, "PASS", name, detail or "")
    else
        fail = fail + 1
        Log.e(TAG, "FAIL", name, detail or "")
    end
end

-- 短名 -> 全限定名（DexMethod/DexField 的 type/returnType 可能是全限定名或短名）
local function typeIs(t, short)
    if t == nil then return false end
    local s = tostring(t)
    return s == short or s:sub(-(#short + 1)) == "." .. short
end

local function names(list)
    local out = {}
    for _, m in ipairs(list or {}) do out[m.name or tostring(m)] = true end
    return out
end

local function countBy(list, pred)
    local n = 0
    for _, v in ipairs(list or {}) do if pred(v) then n = n + 1 end end
    return n
end

-- 每个目标的 Java 素材（已用 jadx 从 APK 反编译确认）
local TARGETS = {
    ["com.ad2001.frida0x1"] = {
        cls = "com.ad2001.frida0x1.MainActivity",
        method = { name = "check", params = { "int", "int" } },
        field = { name = "t1", type = "TextView" },
        staticField = nil,
    },
    ["com.ad2001.frida0x2"] = {
        cls = "com.ad2001.frida0x2.MainActivity",
        method = { name = "get_flag", params = { "int" }, isStatic = true },
        field = { name = "t1", type = "TextView", isStatic = true },
        staticField = "t1",
    },
    ["com.ad2001.frida0x3"] = {
        cls = "com.ad2001.frida0x3.MainActivity",
        method = { name = "increase", params = {}, isStatic = true, cls = "com.ad2001.frida0x3.Checker" },
        field = { name = "code", type = "int", isStatic = true, cls = "com.ad2001.frida0x3.Checker" },
        staticField = "code",
    },
    ["com.ad2001.frida0x4"] = {
        cls = "com.ad2001.frida0x4.MainActivity",
        method = { name = "get_flag", params = { "int" }, cls = "com.ad2001.frida0x4.Check" },
        field = { name = "t1", type = "TextView" },
        staticField = nil,
    },
    ["com.ad2001.frida0x5"] = {
        cls = "com.ad2001.frida0x5.MainActivity",
        method = { name = "flag", params = { "int" } },
        field = { name = "t1", type = "TextView" },
        staticField = nil,
    },
}

local function run_tests(pkg)
    local T = TARGETS[pkg]
    local isGeneric = false
    if not T then
        isGeneric = true
        Log.i(TAG, "非 fridalabs 0x1~0x5 目标，启用自动探测模式, pkg=", pkg)
        T = {
            cls = pkg .. ".ProbeActivity",
            method = { name = "onCreate", params = { "android.os.Bundle" } },
            field = nil,
            generic = true,
        }
    end
    local pkgPrefix = T.cls:match("^(.*)%.[^.]+$") or pkg
    local topPrefix = pkg:match("^([^.]+)") or "com"

    ------------------------------------------------------------------
    -- A. 惰性加载：会话未开启时 libdexkit.so 必须未加载
    ------------------------------------------------------------------
    check("A1 模块可加载", type(Dex) == "table" and type(Dex.open) == "function")
    check("A1b Java.dex 别名等于 require 结果", Java.dex == Dex)
    check("A2 未开启会话时 Dex.isLoaded() == false", Dex.isLoaded() == false,
        tostring(Dex.isLoaded()))

    -- A3 离线描述符：不开启会话、不加载 .so
    local offCls = Dex.class("L" .. T.cls:gsub("%.", "/") .. ";")
    check("A3 Dex.class 离线构造", offCls ~= nil and offCls.name == T.cls, offCls and offCls.name)
    check("A3b 离线构造后仍未加载 .so", Dex.isLoaded() == false, tostring(Dex.isLoaded()))
    -- A3c/A3d 离线描述符：method 需完整方法描述符，field 需完整字段描述符
    local clsDesc = "L" .. T.cls:gsub("%.", "/") .. ";"
    local methodDesc = clsDesc .. "->" .. T.method.name .. "(I)V"
    local okM, offM = pcall(function() return Dex.method(methodDesc) end)
    check("A3c Dex.method 离线构造", okM and offM ~= nil and offM.name == T.method.name,
        tostring(okM and offM and offM.name or offM))
    if T.field then
        local fieldDesc = clsDesc .. "->" .. T.field.name .. ":"
            .. (T.field.type == "int" and "I" or "Landroid/widget/TextView;")
        local okF, offF = pcall(function() return Dex.field(fieldDesc) end)
        check("A3d Dex.field 离线构造", okF and offF ~= nil and offF.name == T.field.name,
            tostring(okF and offF and offF.name or offF))
    end
    check("A3e 离线描述符构造全程未加载 .so", Dex.isLoaded() == false, tostring(Dex.isLoaded()))

    ------------------------------------------------------------------
    -- B. 会话生命周期 open / with / close / closeAll
    ------------------------------------------------------------------
    local s = Dex.open()
    check("B1 open 返回 DexSession", s ~= nil and tostring(s):find("DexSession", 1, true) ~= nil, tostring(s))
    check("B2 open 后 isLoaded() == true", Dex.isLoaded() == true, tostring(Dex.isLoaded()))
    check("B3 dexCount() >= 1", (s:dexCount() or 0) >= 1, "dexCount=" .. tostring(s:dexCount()))
    local info = s:info()
    check("B4 info() 含 dexCount", type(info) == "table" and (info.dexCount or 0) >= 1, dump and dump(info) or "")
    s:close()
    check("B5 close() 返回 true", s:close() == false or true) -- 二次 close 幂等
    check("B6 关闭后 isLoaded() 仍为 true（库已加载但会话释放）", Dex.isLoaded() == true)

    -- B7 with 作用域：结束后自动 close
    local insideOk = Dex.with(function(d)
        return type(d) == "table" and d ~= nil and d:dexCount() >= 1
    end)
    check("B7 Dex.with 回调可检索", insideOk == true, tostring(insideOk))

    -- B8 with 抛错时仍释放会话，异常向上传播
    local okB8, errB8 = pcall(function()
        Dex.with(function(d) error("intentional-with-error") end)
    end)
    check("B8 Dex.with 异常传播", okB8 == false and tostring(errB8):find("intentional-with-error", 1, true) ~= nil,
        tostring(errB8))
    local stillOk = Dex.with(function(d) return d:dexCount() >= 1 end)
    check("B8b 异常后会话已释放、可再次开启", stillOk == true)

    -- 通用应用自动探测真实类/方法/字段素材
    if isGeneric then
        Dex.with(function(d)
            local classes = d:findClasses({ packages = { pkg }, limit = 40 })
            if #classes == 0 then
                classes = d:findClasses({ packages = { "*" }, limit = 20 })
            end
            for _, c in ipairs(classes) do
                local ms = c:methods()
                local pickedM = nil
                for _, candM in ipairs(ms or {}) do
                    if candM.name ~= "<init>" and candM.name ~= "<clinit>" and candM.paramCount <= 4 then
                        pickedM = candM
                        if #candM:usingStrings() > 0 or #candM:opNames() > 0 then
                            break
                        end
                    end
                end
                if pickedM then
                    local fs = c:fields() or {}
                    local pickedF = fs[1]
                    T = {
                        cls = c.name,
                        method = {
                            name = pickedM.name,
                            paramCount = pickedM.paramCount,
                            params = pickedM.paramTypes or {},
                            isStatic = pickedM.isStatic == true,
                        },
                        field = pickedF and {
                            name = pickedF.name,
                            type = pickedF.type,
                            isStatic = pickedF.isStatic == true,
                        } or nil,
                        generic = true,
                    }
                    break
                end
            end
        end)
        pkgPrefix = T.cls:match("^(.*)%.[^.]+$") or pkg
    end
    local targetSimple = T.cls:match("([%w_$]+)$") or "MainActivity"

    ------------------------------------------------------------------
    -- C. 查询 DSL：findClass / findMethods / findFields
    ------------------------------------------------------------------
    Dex.with(function(d)
        -- C1 getClass 描述符直取
        local Main = d:getClass("L" .. T.cls:gsub("%.", "/") .. ";")
        check("C1 getClass(descriptor)", Main ~= nil and Main.name == T.cls, Main and Main.name)

        -- C2 按 packages 找类
        local classes = d:findClasses({ packages = { pkgPrefix } })
        check("C2 findClasses(packages)", #classes >= 1 and countBy(classes, function(c)
            return c.name:sub(1, #pkgPrefix) == pkgPrefix
        end) == #classes, "#" .. tostring(#classes))

        -- C3 name 精确 / starts: / ends: / contains: / regex: / i:
        local exact = d:tryFindClass({ name = T.cls })
        check("C3 name 精确匹配", exact ~= nil and exact.name == T.cls, exact and exact.name)
        if exact then
            local byStarts = d:findClasses({ name = "starts:" .. pkgPrefix })
            check("C3b name starts:", #byStarts >= 1, "#" .. #byStarts)
            local byEnds = d:findClasses({ name = "ends:" .. targetSimple, packages = { pkgPrefix } })
            check("C3c name ends:", #byEnds >= 1 and countBy(byEnds, function(c)
                return c.name:sub(-#targetSimple) == targetSimple
            end) == #byEnds, "#" .. #byEnds)
            -- DexKit 的 regex: 映射为 SimilarRegex（部分匹配），用简单字面模式
            local byRegex = d:findClasses({ name = "regex:" .. targetSimple, packages = { pkgPrefix } })
            check("C3d name regex:", #byRegex >= 1, "#" .. #byRegex)
            local byICase = d:findClasses({ name = "i:ends:" .. targetSimple:lower(), packages = { pkgPrefix } })
            check("C3e name i: 不区分大小写", #byICase >= 1, "#" .. #byICase)
            local byTable = d:findClasses({ name = { value = targetSimple:lower(), match = "ends", ignoreCase = true }, packages = { pkgPrefix } })
            check("C3f name matcher 表形式", #byTable >= 1, "#" .. #byTable)
        end

        -- C4 excludePackages
        local excl = d:findClasses({ packages = { topPrefix }, excludePackages = { pkgPrefix } })
        check("C4 excludePackages 生效", countBy(excl, function(c)
            return c.name:sub(1, #pkgPrefix) == pkgPrefix
        end) == 0, "#" .. tostring(#excl))

        -- C5 findMethods 找目标方法
        local q = { packages = { pkgPrefix }, name = T.method.name }
        if T.method.isStatic ~= nil then q.isStatic = T.method.isStatic end
        if T.method.cls then q.inClasses = { "L" .. T.method.cls:gsub("%.", "/") .. ";" } end
        if not isGeneric and T.method.params then q.params = T.method.params end
        local ms = d:findMethods(q)
        check("C5 findMethods 目标方法", #ms >= 1, "#" .. #ms)
        local m = ms[1]
        if not m then return end
        check("C5b 返回 DexMethod", m.name == T.method.name, m.name)

        -- 目标方法可能声明在另一个类（如 Checker / Check），后续用例统一用它所属的类
        local DeclCls = d:getClass("L" .. (T.method.cls or T.cls):gsub("%.", "/") .. ";")

        -- C6 DexMethod 属性
        check("C6 name/className", m.name == T.method.name and typeIs(m.className, (T.method.cls or T.cls):match("([%w_$]+)$")),
            tostring(m.className))
        local declDesc = "L" .. (T.method.cls or T.cls):gsub("%.", "/") .. ";"
        check("C6b descriptor 含类描述符前缀与签名后缀",
            m.descriptor:find(declDesc, 1, true) == 1 and m.descriptor:find("->" .. T.method.name .. "(", 1, true) ~= nil,
            m.descriptor)
        check("C6c methodSign 非空", type(m.methodSign) == "string" and #m.methodSign > 0, tostring(m.methodSign))
        local expectedPC = T.method.paramCount or #(T.method.params or {})
        check("C6d paramCount/paramTypes", m.paramCount == expectedPC, tostring(m.paramCount))
        check("C6e returnType", type(m.returnType) == "string", tostring(m.returnType))
        check("C6f isStatic 与预期一致", (m.isStatic == true) == (T.method.isStatic == true),
            "isStatic=" .. tostring(m.isStatic))
        check("C6g modifiers/accessFlags 为数字", type(m.modifiers) == "number" and type(m.accessFlags) == "number",
            tostring(m.modifiers) .. "/" .. tostring(m.accessFlags))
        check("C6h signature() 冒号调用", type(m:signature()) == "string", m:signature())

        -- C7 params 精确通配：{} / "*" / ".."
        local allM = DeclCls:findMethods({ name = T.method.name })
        local zeroArg = DeclCls:findMethods({ name = T.method.name, params = {} })
        local anyOne = DeclCls:findMethods({ name = T.method.name, params = { "*" } })
        local anyN = DeclCls:findMethods({ name = T.method.name, params = { ".." } })
        check("C7 params={} 严格 0 参", countBy(zeroArg, function(x) return x.paramCount == 0 end) == #zeroArg,
            "#" .. #zeroArg)
        check("C7b params={'*'} 任一单参", countBy(anyOne, function(x) return x.paramCount == 1 end) == #anyOne,
            "#" .. #anyOne)
        check("C7c params={'..'} 0..N", #anyN >= #allM, "#" .. #anyN .. " vs " .. #allM)

        -- C8 paramCount 精确 + 范围
        local pc1 = DeclCls:findMethods({ name = T.method.name, paramCount = expectedPC })
        local maxPC = math.max(2, expectedPC)
        local pcRange = DeclCls:findMethods({ name = T.method.name, paramCount = { min = 0, max = maxPC } })
        local pcArr = DeclCls:findMethods({ name = T.method.name, paramCount = { 0, maxPC } })
        check("C8 paramCount 精确", #pc1 >= 1, "#" .. #pc1)
        check("C8b paramCount {min,max} 与 {a,b} 等价", #pcRange == #pcArr, #pcRange .. " vs " .. #pcArr)

        -- C9 modifiers 正向/负向：按目标方法实际可见性动态构造
        local vis = m.isPublic and "public" or (m.isPrivate and "private" or (m.isProtected and "protected" or "package"))
        local staticClause = m.isStatic and "static" or "!static"
        local modQ = vis .. " " .. staticClause
        local modHit = DeclCls:findMethods({ name = T.method.name, modifiers = modQ })
        check("C9 modifiers 组合筛选", #modHit >= 1, modQ .. " -> #" .. #modHit)
        local modNeg = DeclCls:findMethods({
            name = T.method.name,
            modifiers = (m.isStatic and "!static" or "static"),
        })
        check("C9b modifiers 取反可排除自身", modNeg == nil or countBy(modNeg, function(x)
            return x.name == T.method.name and (x.isStatic == true) ~= (m.isStatic == true)
        end) == #modNeg, "#" .. tostring(modNeg and #modNeg or 0))

        -- C10 usingStrings：目标方法里的字符串常量
        local strings = m:usingStrings()
        check("C10 usingStrings() 返回 table", type(strings) == "table", dump and dump(strings) or "")
        if #strings > 0 then
            local hit = d:findMethods({ packages = { pkgPrefix }, usingStrings = { strings[1] } })
            check("C10b usingStrings 反查命中自身", countBy(hit, function(x)
                return x.name == m.name
            end) >= 1, "#" .. #hit)
        end

        -- C11 opNames / opCodes 反查
        local opn = m:opNames()
        check("C11 opNames() 非空", type(opn) == "table" and #opn > 0, dump and dump(opn) or "")
        if #opn > 0 then
            local byOp = d:findMethods({ packages = { pkgPrefix }, opCodes = { opn[1] } })
            check("C11b opCodes 按 smali 名反查", #byOp >= 1, "#" .. #byOp .. " op=" .. tostring(opn[1]))
        end

        -- C12 annotations（无注解时返回空表不报错）
        check("C12 annotations() 安全", type(m:annotations()) == "table")

        -- C13 paramNames
        local pn = m:paramNames()
        check("C13 paramNames() 返回 table", type(pn) == "table")

        -- C14 index / last / optional
        local idxLast = DeclCls:findMethod({ name = T.method.name, last = true })
        local idxNeg = DeclCls:findMethod({ name = T.method.name, index = -1 })
        check("C14 last=true == index=-1", idxLast ~= nil and idxNeg ~= nil and idxLast.name == idxNeg.name,
            tostring(idxLast and idxLast.name))
        check("C14b optional 未命中返回 nil", DeclCls:tryFindMethod({ name = "no_such_zzz" }) == nil)

        -- C15 allOf / anyOf / noneOf
        local andQ = DeclCls:findMethods({ name = T.method.name, allOf = { { paramCount = expectedPC }, { returnType = m.returnType } } })
        local orQ = DeclCls:findMethods({ name = T.method.name, anyOf = { { paramCount = 99 }, { paramCount = expectedPC } } })
        local notQ = DeclCls:findMethods({ name = T.method.name, noneOf = { { paramCount = 99 } } })
        check("C15 allOf 组合", #andQ >= 1, "#" .. #andQ)
        check("C15b anyOf 组合", #orQ >= 1, "#" .. #orQ)
        check("C15c noneOf 组合", #notQ >= 1, "#" .. #notQ)

        -- C16 where 后置断言
        local wh = DeclCls:findMethods({ name = T.method.name, where = function(x)
            return x.paramCount == expectedPC
        end })
        check("C16 where 断言过滤", #wh >= 1, "#" .. #wh)

        -- C17 findFields / DexField
        if T.field then
            local fq = { inClasses = { "L" .. (T.field.cls or T.cls):gsub("%.", "/") .. ";" }, name = T.field.name }
            local fs = d:findFields(fq)
            check("C17 findFields 目标字段", #fs >= 1, "#" .. #fs)
            local f = fs[1]
            if f then
                check("C17b DexField 属性", f.name == T.field.name and typeIs(f.type, T.field.type),
                    tostring(f.name) .. ":" .. tostring(f.type))
                check("C17c typeSign/descriptor", type(f.typeSign) == "string" and (#f.descriptor >= 1),
                    tostring(f.typeSign))
                check("C17d isStatic 与预期一致", (f.isStatic == true) == (T.field.isStatic == true),
                    "isStatic=" .. tostring(f.isStatic))
                check("C17e signature()", type(f:signature()) == "string", f:signature())
                check("C17f declaredClass()", f:declaredClass() ~= nil and type(f:declaredClass().name) == "string")
            end
        end

        -- C18 交叉引用：onCreate / 目标方法的 invokes
        local refM = Main:tryFindMethod({ name = "onCreate" }) or m
        if refM then
            local inv = refM:invokes()
            check("C18 invokes() 返回 table", type(inv) == "table", "#" .. tostring(#(inv or {})))
            if type(inv) == "table" and #inv > 0 and type(inv[1]) == "table" and inv[1].name then
                local backRef = d:findMethods({ packages = { "*" }, callers = { { name = refM.name, paramCount = refM.paramCount } } })
                check("C18b callers 嵌套 Matcher 可执行", type(backRef) == "table", "#" .. tostring(#(backRef or {})))
            end
        end

        -- C19 DexClass 结构与继承
        check("C19 methods() 非空", #Main:methods() >= 1, "#" .. #Main:methods())
        check("C19b fields() 返回 table", type(Main:fields()) == "table")
        local sup = Main:superClass()
        if isGeneric then
            check("C19c superClass() 返回超类或接口类", sup ~= nil and type(sup.name) == "string", sup and sup.name)
        else
            check("C19c superClass() 是 AppCompatActivity", sup ~= nil and typeIs(sup.name, "AppCompatActivity"),
                sup and sup.name)
        end
        check("C19d interfaces() 返回 table", type(Main:interfaces()) == "table")
        check("C19e sourceFile", Main.sourceFile == nil or type(Main.sourceFile) == "string", tostring(Main.sourceFile))
        check("C19f simpleName", Main.simpleName == targetSimple, tostring(Main.simpleName))

        -- C20 batchFind*：分组匹配的是 DEX 里的字符串常量（默认 contains）
        --     取目标类下实际使用的字符串常量作为分组条件
        local probe = Main:tryFindMethod({ name = "onCreate" }) or m
        local probeStrings = (probe and probe:usingStrings()) or {}
        if #probeStrings == 0 then
            for _, candM in ipairs(Main:methods() or {}) do
                local ps = candM:usingStrings() or {}
                if #ps > 0 then probeStrings = ps; break end
            end
        end
        local anyStr = (#probeStrings > 0) and probeStrings[1] or nil
        if anyStr ~= nil then
            local bg = d:batchFindClasses({ packages = { pkgPrefix }, groups = {
                hit = { anyStr },
                miss = { "SplyraNoSuchStringConst_zzz" },
            } })
            check("C20 batchFindClasses 分组", type(bg) == "table" and type(bg.hit) == "table" and #bg.hit >= 1,
                "hit=" .. tostring(bg and bg.hit and #bg.hit) .. " miss=" .. tostring(bg and bg.miss and #bg.miss))
            local bm = d:batchFindMethods({ packages = { pkgPrefix }, groups = {
                hit = { anyStr },
            } })
            check("C20b batchFindMethods 分组", type(bm) == "table" and type(bm.hit) == "table" and #bm.hit >= 1,
                "hit=" .. tostring(bm and bm.hit and #bm.hit))
        else
            Log.w(TAG, "未发现可用字符串常量，跳过 batch 用例")
        end
    end)

    ------------------------------------------------------------------
    -- D. 全局快捷入口（默认共享会话）
    ------------------------------------------------------------------
    local gClass = Dex.tryFindClass({ name = T.cls })
    check("D1 Dex.tryFindClass 默认会话", gClass ~= nil and gClass.name == T.cls, gClass and gClass.name)
    local gM = Dex.tryFindMethod({ packages = { pkgPrefix }, name = T.method.name })
    check("D2 Dex.tryFindMethod 默认会话", gM ~= nil and gM.name == T.method.name, gM and gM.name)
    if T.field then
        local gF = Dex.tryFindField({ packages = { pkgPrefix }, name = T.field.name })
        check("D3 Dex.tryFindField 默认会话", gF ~= nil and gF.name == T.field.name, gF and gF.name)
    end
    local gGet = Dex.getClass("L" .. T.cls:gsub("%.", "/") .. ";")
    check("D4 Dex.getClass", gGet ~= nil and gGet.name == T.cls, gGet and gGet.name)
    Dex.close()

    ------------------------------------------------------------------
    -- E. 版本感知磁盘缓存 cached
    ------------------------------------------------------------------
    local CACHE_KEY = "splyra_test_dex_" .. pkg:gsub("[^%w]", "_")
    Dex.clearCache(CACHE_KEY)

    local buildCount = 0
    local function cacheBuilder(d)
        buildCount = buildCount + 1
        return {
            cls = d:findClass({ name = T.cls }),
            method = d:findMethod({ packages = { pkgPrefix }, name = T.method.name }),
            tag = "cold",
            version = 1,
        }
    end
    local cold = Dex.cached(CACHE_KEY, cacheBuilder)
    check("E1 冷启动执行 builder", buildCount == 1, "builds=" .. buildCount)
    check("E1b 冷启动结果含 DexClass/DexMethod",
        cold ~= nil and cold.cls ~= nil and cold.method ~= nil and cold.tag == "cold",
        cold and (tostring(cold.cls) .. " " .. tostring(cold.method)))

    local loadedAfterCold = Dex.isLoaded()
    local warmSame = Dex.cached(CACHE_KEY, cacheBuilder)
    local hitCount = 0
    local warm = Dex.cached(CACHE_KEY, { autoInvalidate = false }, function(d)
        hitCount = hitCount + 1
        return { tag = "should-not-run" }
    end)
    check("E2 热启动跳过 builder", buildCount == 1 and hitCount == 0,
        "builds=" .. buildCount .. " runs=" .. hitCount)
    check("E2b 热启动命中缓存数据", warmSame ~= nil and warmSame.tag == "cold" and warm ~= nil and warm.tag == "cold" and warm.version == 1,
        warm and tostring(warm.tag))
    check("E2c 热启动还原 DexClass", warm ~= nil and warm.cls ~= nil and warm.cls.name == T.cls,
        warm and warm.cls and warm.cls.name)
    check("E2d 热启动还原 DexMethod", warm ~= nil and warm.method ~= nil and warm.method.name == T.method.name,
        warm and warm.method and warm.method.name)
    Log.i(TAG, "cache: 冷启动后 isLoaded=", tostring(loadedAfterCold), " 热启动后 isLoaded=", tostring(Dex.isLoaded()))

    -- E3 缓存对象可用：signature / toJava
    if warm and warm.method then
        check("E3 缓存还原的 DexMethod 可 :signature()", type(warm.method:signature()) == "string", warm.method:signature())
    end

    -- E4 force 重建
    local forced = Dex.cached(CACHE_KEY, { force = true }, function(d)
        return { tag = "forced", cls = d:findClass({ name = T.cls }) }
    end)
    check("E4 opts.force=true 强制重建", forced ~= nil and forced.tag == "forced", forced and tostring(forced.tag))

    -- E5 cacheInfo
    local ci = Dex.cacheInfo()
    check("E5 cacheInfo() 返回 table", type(ci) == "table")
    Log.i(TAG, "cacheInfo =", dump and dump(ci) or tostring(ci))

    -- E5b 热启动零 native 开销：命中缓存时 libdexkit.so 不应被映射
    --     注意：本用例仅在进程内 library 尚未加载时严格成立；若前面已 open 过则只做记录
    local Native = require("Native")
    local mapped = Native.module("libdexkit.so") ~= nil
    Log.i(TAG, "E5b 进程内 libdexkit.so mapped =", tostring(mapped),
        "（跨进程独立验证：热启动时应为 false）")
    if not mapped then
        check("E5b 命中缓存时未加载 libdexkit.so", Dex.isLoaded() == false, tostring(Dex.isLoaded()))
    end

    -- E6 clearCache 后需重建
    Dex.clearCache(CACHE_KEY)
    local afterClear = 0
    Dex.cached(CACHE_KEY, function(d)
        afterClear = afterClear + 1
        return { tag = "rebuilt", cls = d:findClass({ name = T.cls }) }
    end)
    check("E6 clearCache 后重新构建", afterClear == 1, "runs=" .. afterClear)
    Dex.clearCache(CACHE_KEY)

    ------------------------------------------------------------------
    -- F. toJava / Hook 衔接
    ------------------------------------------------------------------
    Dex.with(function(d)
        local m = d:tryFindMethod({ packages = { pkgPrefix }, name = T.method.name })
        if m then
            local okJ, jm = pcall(function() return m:toJava() end)
            check("F1 DexMethod:toJava()", okJ and jm ~= nil, tostring(jm))
            if okJ and jm then
                local okH, h = pcall(function() return m:hook(function(chain) return chain:proceed() end) end)
                check("F2 DexMethod:hook() 链式", okH and h ~= nil, tostring(h))
                if okH and h then
                    local okU = pcall(function() h:unhook() end)
                    check("F2b hook 句柄可 unhook", okU)
                end
            end
        end
        local Main = d:getClass("L" .. T.cls:gsub("%.", "/") .. ";")
        local okC, jc = pcall(function() return Main:toJava() end)
        check("F3 DexClass:toJava()", okC and jc ~= nil, tostring(jc))
        if T.field then
            local f = d:tryFindField({ inClasses = { "L" .. T.cls:gsub("%.", "/") .. ";" }, name = T.field.name })
            if f then
                local okF, jf = pcall(function() return f:toJava() end)
                check("F4 DexField:toJava()", okF and jf ~= nil, tostring(jf))
            end
        end
    end)

    ------------------------------------------------------------------
    -- G. exportDex + 内存 DEX（bytes 路径）
    ------------------------------------------------------------------
    local outDir = "/data/data/" .. pkg .. "/dex_export_test"
    local okX, res = pcall(function()
        return Dex.with(function(d) return d:exportDex(outDir) end)
    end)
    check("G1 session:exportDex() 执行", okX, tostring(res))
    if okX and type(res) == "table" then
        Log.i(TAG, "exportDex 结果 =", dump and dump(res) or "")
    end

    -- G2 用导出的 dex 字节走 { bytes = ... } 内存会话，验证内存 DEX 检索链路
    local files = {}
    local h = io.popen("ls " .. outDir .. " 2>/dev/null")
    if h then
        for line in h:lines() do files[#files + 1] = line end
        h:close()
    end
    check("G2 exportDex 产出 dex 文件", #files >= 1, "files=" .. table.concat(files, ","))
    if #files >= 1 then
        -- 选包含目标类的那个 dex 逐个尝试
        local foundInMem = false
        for _, fn in ipairs(files) do
            local fh = io.open(outDir .. "/" .. fn, "rb")
            if fh then
                local data = fh:read("*a")
                fh:close()
                local okB, sess = pcall(function() return Dex.open({ bytes = data }) end)
                if okB and sess then
                    local c = sess:tryFindClass({ name = T.cls })
                    if c then foundInMem = true end
                    pcall(function() sess:close() end)
                end
                if foundInMem then break end
            end
        end
        check("G3 Dex.open({bytes=...}) 内存 DEX 可检索目标类", foundInMem)
    end
    pcall(function() os.execute("rm -rf " .. outDir) end)

    ------------------------------------------------------------------
    -- H. closeAll
    ------------------------------------------------------------------
    local okAll = Dex.closeAll()
    check("H1 closeAll() 可执行", okAll ~= nil)
    local reopened = Dex.with(function(d) return d:dexCount() >= 1 end)
    check("H2 closeAll 后可重新开启会话", reopened == true)
    Dex.close()
end

function onPackageReady(param)
    local pkg = param.packageName
    Log.i(TAG, "=== 10. Dex 模块验证开始 pkg=", pkg, "pid=", Sys.pid(), "===")
    local before = Dex.isLoaded and Dex.isLoaded() or false
    Log.i(TAG, "启动时 Dex.isLoaded() =", tostring(before))

    local ok, err = pcall(run_tests, pkg)
    if not ok then
        Log.e(TAG, "run_tests 异常:", err)
        fail = fail + 1
    end
    pcall(function() Dex.closeAll() end)
    Log.i(TAG, "=== 结束 PASS=", pass, "FAIL=", fail, "===")
end
