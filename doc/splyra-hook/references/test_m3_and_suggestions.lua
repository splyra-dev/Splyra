-- M3 用例：Json / Crypto / Fs / smali / xrefs / 分页 / 缓存自动失效
-- 大部分用例与目标 App 无关，可直接在任意进程跑；
-- 少数涉及 Dex 交叉引用与 hook 的用例只在 fridalabs 0x5 上启用，其它包会自动跳过对应分支。
-- 运行：./splyra eval -p <pkg> -f test_m3_and_suggestions.lua

local Json = require("Json")
local Crypto = require("Crypto")
local Fs = require("Fs")
local Native = require("Native")
local Dex = require("Dex")
local Java = require("Java")

local out = {}
local function ok(name, cond, detail)
    assert(cond, "[FAIL] " .. name .. (detail and (": " .. tostring(detail)) or ""))
    out[#out + 1] = "[OK] " .. name .. (detail and (" (" .. tostring(detail) .. ")") or "")
end

-- 1. Json tests
do
    local src = { ok = true, n = 42, pi = 3.5, msg = "hello \"中文\"\nnext", arr = { 10, 20, 30 }, empty = Json.array(), nul = Json.null }
    local enc = Json.encode(src)
    local dec = Json.decode(enc)
    ok("Json encode/decode round-trip", dec.ok == true and dec.n == 42 and dec.msg == src.msg and dec.arr[2] == 20 and type(dec.empty) == "table" and #dec.empty == 0)
    local decNull = Json.decode('{"a":null}', { keepNull = true })
    ok("Json.null sentinel keepNull", decNull.a == Json.null and tostring(Json.null) == "Json.null")
    local pretty = Json.encode({ a = 1, b = { 2, 3 } }, { pretty = true, indent = 2 })
    ok("Json pretty print", pretty:find("\n  ", 1, true) ~= nil)
    local bad, err = Json.tryDecode("{bad json")
    ok("Json.tryDecode error return", bad == nil and err ~= nil, tostring(err))
end

-- 2. Crypto tests (RFC test vectors + round-trips)
do
    ok("Crypto.md5('abc')", Crypto.md5("abc") == "900150983cd24fb0d6963f7d28e17f72")
    ok("Crypto.sha1('abc')", Crypto.sha1("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d")
    ok("Crypto.sha256('abc')", Crypto.sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    ok("Crypto.sha512('abc') len", #Crypto.sha512("abc") == 128 and #Crypto.sha256("abc", true) == 32)
    ok("Crypto.hmacSha256", Crypto.hmacSha256("key", "The quick brown fox jumps over the lazy dog") == "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8")
    ok("Crypto.crc32('123456789')", Crypto.crc32("123456789") == 0xcbf43926)
    ok("Crypto.hex round-trip", Crypto.hexDecode(Crypto.hexEncode("Splyra\x00\xff")) == "Splyra\x00\xff")
    local b64 = Crypto.base64Encode("Hello+Splyra/123")
    local b64Url = Crypto.base64Encode("Hello+Splyra/123", true)
    ok("Crypto.base64 std & urlSafe", Crypto.base64Decode(b64) == "Hello+Splyra/123" and Crypto.base64Decode(b64Url, true) == "Hello+Splyra/123" and Crypto.base64Decode("SGVsbG8") == "Hello")
    local rnd = Crypto.randomBytes(32)
    ok("Crypto.randomBytes(32)", #rnd == 32)

    local key16 = "0123456789abcdef"
    local iv16 = "fedcba9876543210"
    local iv12 = "123456789012"
    local cbc = Crypto.aesEncrypt(key16, "Secret CBC payload!", { mode = "cbc", iv = iv16 })
    local ecb = Crypto.aesEncrypt(key16, "Secret ECB", { mode = "ecb" })
    local ctr = Crypto.aesEncrypt(key16, "Stream CTR mode test", { mode = "ctr", iv = iv16 })
    local gcm, tag = Crypto.aesEncrypt(key16, "Authenticated GCM", { mode = "gcm", iv = iv12, aad = "hdr" })
    ok("Crypto AES CBC/ECB/CTR/GCM",
        Crypto.aesDecrypt(key16, cbc, { mode = "cbc", iv = iv16 }) == "Secret CBC payload!" and
        Crypto.aesDecrypt(key16, ecb, { mode = "ecb" }) == "Secret ECB" and
        Crypto.aesDecrypt(key16, ctr, { mode = "ctr", iv = iv16 }) == "Stream CTR mode test" and
        #tag == 16 and
        Crypto.aesDecrypt(key16, gcm, { mode = "gcm", iv = iv12, aad = "hdr", tag = tag }) == "Authenticated GCM")
    local badGcm, badErr = Crypto.aesDecrypt(key16, gcm, { mode = "gcm", iv = iv12, aad = "wrong", tag = tag })
    ok("Crypto AES-GCM tamper rejected", badGcm == nil and badErr ~= nil, tostring(badErr))
end

-- 3. Fs syscall module tests
do
    local cacheDir = tostring(Java.application().getCacheDir().getAbsolutePath()) .. "/splyra_fs_test"
    assert(Fs.mkdir(cacheDir .. "/sub"))
    local fp1 = cacheDir .. "/sub/a.txt"
    local fp2 = cacheDir .. "/sub/b.txt"
    assert(Fs.write(fp1, "line1\n"))
    assert(Fs.append(fp1, "line2\n"))
    local rd = Fs.read(fp1)
    local st = Fs.stat(fp1)
    local lst = Fs.list(cacheDir .. "/sub")
    assert(Fs.rename(fp1, fp2))
    local ex1, ex2 = Fs.exists(fp1), Fs.exists(fp2)
    assert(Fs.remove(fp2))
    assert(Fs.remove(cacheDir .. "/sub"))
    assert(Fs.remove(cacheDir))
    ok("Fs read/write/append/stat/list/rename/remove",
        rd == "line1\nline2\n" and st ~= nil and st.size == 12 and st.isFile == true and #lst == 1 and lst[1] == "a.txt" and (not ex1) and ex2)
end

-- 4. Native.hookRegisterNatives lifecycle check
do
    local hits = 0
    local h = Native.hookRegisterNatives(function(clsName, entries, rc)
        hits = hits + #entries
    end, { filter = "com.ad2001" })
    local en1 = h:isEnabled()
    h:enable(false)
    local en2 = h:isEnabled()
    h:enable(true)
    local en3 = h:isEnabled()
    h:unhook()
    ok("Native.hookRegisterNatives lifecycle", en1 == true and en2 == false and en3 == true and h:isUnhooked() == true)
end

-- 5. Dex offline Smali & Introspection (ZERO libdexkit.so load!)
do
    assert(Dex.isLoaded() == false, "Dex must remain unloaded before session/cache")
    local Sys = require("Sys")
    local curPkg = Sys.packageName()

    local function jniType(cls)
        local n = tostring(cls:getName())
        local map = {
            void = "V", boolean = "Z", byte = "B", short = "S",
            char = "C", int = "I", long = "J", float = "F", double = "D",
        }
        if map[n] then return map[n] end
        if n:sub(1, 1) == "[" then return n:gsub("%.", "/") end
        return "L" .. n:gsub("%.", "/") .. ";"
    end

    local probeClsName, probeMethodName, probeMethodDesc = nil, nil, nil
    if curPkg == "com.ad2001.frida0x5" then
        probeClsName = "com.ad2001.frida0x5.MainActivity"
        probeMethodName = "flag"
        probeMethodDesc = "Lcom/ad2001/frida0x5/MainActivity;->flag(I)V"
    else
        local hostObj = Java.topActivity() or Java.application()
        if hostObj then
            local cls = hostObj:getClass()
            while cls do
                local cn = tostring(cls:getName())
                if cn:sub(1, #curPkg) == curPkg then
                    local Modifier = Java.use("java.lang.reflect.Modifier")
                    local okArr, methods = pcall(function() return cls:getDeclaredMethods() end)
                    if okArr and methods then
                        for i = 0, #methods - 1 do
                            local jm = methods[i]
                            local mods = tonumber(jm:getModifiers()) or 0
                            if (not Modifier.isAbstract(mods)) and (not Modifier.isNative(mods)) then
                                local pTypes = jm:getParameterTypes()
                                local sig = {}
                                for p = 0, #pTypes - 1 do
                                    sig[#sig + 1] = jniType(pTypes[p])
                                end
                                local ret = jniType(jm:getReturnType())
                                probeClsName = cn
                                probeMethodName = tostring(jm:getName())
                                probeMethodDesc = "L" .. cn:gsub("%.", "/") .. ";->" .. probeMethodName .. "(" .. table.concat(sig) .. ")" .. ret
                                break
                            end
                        end
                    end
                    if probeMethodDesc then break end
                end
                cls = cls:getSuperclass()
            end
        end
    end

    if probeMethodDesc then
        local offM = Dex.method(probeMethodDesc)
        local mSmali = offM:smali({ maxLines = 120 })
        local mInfo = offM:info()
        local mSnip = offM:snippet({ maxLines = 30 })

        local offC = Dex.class(probeClsName)
        local cSmali = offC:smali({ headersOnly = true, maxLines = 80 })
        ok("Offline DexMethod/DexClass smali() & info() w/o libdexkit.so",
            Dex.isLoaded() == false and
            mSmali:find(".method", 1, true) ~= nil and
            mSmali:find(".registers", 1, true) ~= nil and
            mSmali:find(".end method", 1, true) ~= nil and
            mInfo.name == probeMethodName and
            mSnip:find("Descriptor:", 1, true) ~= nil and
            cSmali:find(".class ", 1, true) ~= nil and
            cSmali:find(".super ", 1, true) ~= nil,
            probeMethodDesc .. " smali_bytes=" .. #mSmali)

        -- Test invokeOrigin pass-through exists
        ok("DexMethod.invokeOrigin method present", type(offM.invokeOrigin) == "function")
    else
        assert(Dex.isLoaded() == false, "Dex must stay unloaded when probing")
        out[#out + 1] = "[SKIP] Offline DexMethod/DexClass smali() (no app-owned reflected method for " .. tostring(curPkg) .. ")"
    end
end

-- 6. Dex limit/offset + cached auto-invalidation + Milestone 3 xrefs()
do
    local Sys = require("Sys")
    local curPkg = Sys.packageName()
    local probePkg = curPkg
    local m1Name, m1Cls, m2Name, m2Cls = nil, nil, nil, nil
    Dex.with(function(d)
        local cands = d:findMethods({ packages = { curPkg }, limit = 30 })
        if #cands < 2 then
            cands = d:findMethods({ packages = { "*" }, limit = 30 })
            if #cands >= 2 then probePkg = cands[1].className:match("^(.*)%.[^.]+$") or "*" end
        end
        if curPkg == "com.ad2001.frida0x5" then
            m1Cls, m1Name = "com.ad2001.frida0x5.MainActivity", "flag"
            m2Cls, m2Name = "com.ad2001.frida0x5.MainActivity", "onCreate"
        elseif #cands >= 2 then
            m1Cls, m1Name = cands[1].className, cands[1].name
            for i = 2, #cands do
                if cands[i].name ~= m1Name then
                    m2Cls, m2Name = cands[i].className, cands[i].name
                    break
                end
            end
        end
    end)

    if m1Name and m2Name then
        Dex.clearCache("m3_auto_inv")
        local runs = 0
        local function buildV1(d)
            runs = runs + 1
            return {
                tag = "v1",
                m = d:findMethod({ packages = { probePkg }, className = m1Cls, name = m1Name }),
            }
        end
        local function buildV2(d)
            runs = runs + 1
            return {
                tag = "v2",
                m = d:findMethod({ packages = { probePkg }, className = m2Cls, name = m2Name }),
            }
        end
        local r1 = Dex.cached("m3_auto_inv", buildV1)
        local r1b = Dex.cached("m3_auto_inv", buildV1)
        local r2 = Dex.cached("m3_auto_inv", buildV2)
        local r3 = Dex.cached("m3_auto_inv", { version = 99 }, buildV2)
        Dex.clearCache("m3_auto_inv")
        ok("Dex.cached auto-invalidates on fn bytecode / version change",
            r1.tag == "v1" and r1b.tag == "v1" and r2.tag == "v2" and r3.tag == "v2" and runs == 3,
            "runs=" .. runs)
    else
        out[#out + 1] = "[SKIP] Dex.cached auto-invalidation (<2 methods in " .. tostring(curPkg) .. ")"
    end

    Dex.with(function(d)
        local page1 = d:findMethods({ packages = { probePkg }, limit = 2, offset = 0 })
        local page2 = d:findMethods({ packages = { probePkg }, limit = 2, offset = 1 })
        if #page1 == 2 and #page2 == 2 then
            ok("Dex limit/offset pagination",
                page1[2] == page2[1],
                page1[1]:signature())
        else
            out[#out + 1] = "[SKIP] Dex limit/offset pagination (<3 methods under " .. tostring(probePkg) .. ")"
        end

        local list = d:findMethods({ packages = { probePkg }, limit = 30 })
        local targetM = nil
        if m1Name then
            targetM = d:tryFindMethod({ packages = { probePkg }, className = m1Cls, name = m1Name })
        end
        if not targetM or #(targetM:invokes() or {}) == 0 then
            for _, cand in ipairs(list) do
                if #(cand:invokes() or {}) > 0 then
                    targetM = cand
                    break
                end
            end
        end
        if not targetM and #list > 0 then targetM = list[1] end

        if targetM then
            local xr = targetM:xrefs({ limit = 10 })
            local fullInfo = targetM:info({ smali = true, maxLines = 40 })
            local cls = targetM:declaredClass()
            local clsXr = cls:xrefs({ limit = 5 })
            local clsInfo = cls:info({ limit = 5 })
            ok("Milestone 3 Method/Class xrefs() & info()/summary()",
                type(xr.usingStrings) == "table" and
                type(xr.invokes) == "table" and
                fullInfo.smali ~= nil and
                clsXr.name == cls.name and
                #clsInfo.methods <= 5,
                targetM.name .. " strings=" .. #xr.usingStrings .. " invokes=" .. #xr.invokes)
            out[#out + 1] = "--- Sample Method Smali ---\n" .. targetM:smali({ maxLines = 25 })
        else
            out[#out + 1] = "[SKIP] Milestone 3 Method/Class xrefs() (no method found)"
        end
    end)
end

return table.concat(out, "\n")
