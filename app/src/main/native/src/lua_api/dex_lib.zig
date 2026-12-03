//! require("Dex") 模块：基于 DexKit 2.x 的高性能字节码/内存 DEX 检索、交叉引用与版本感知持久化缓存
const std = @import("std");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");
const helpers = @import("helpers.zig");

const TAG: [*:0]const u8 = "Splyra";

/// 在 package.preload["Dex"] 中注册 Dex 模块
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Dex", luaopen_dex);
}

pub fn luaopen_dex(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 32);
    const mod_idx = lua.lua_gettop(L);

    if (lua.luaL_loadbuffer(L, LUA_DEX_SCRIPT.ptr, LUA_DEX_SCRIPT.len, "@splyra/dex.lua") != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "load error";
        log.e(TAG, "@splyra/dex.lua load failed: {s}", .{emsg});
        return lua.lua_error(L);
    }
    lua.lua_pushvalue(L, mod_idx);
    if (lua.lua_pcall(L, 1, 1, 0) != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "init error";
        log.e(TAG, "@splyra/dex.lua init failed: {s}", .{emsg});
        return lua.lua_error(L);
    }
    return 1;
}

const LUA_DEX_SCRIPT =
    \\local Dex = ...
    \\local bit = require("bit")
    \\
    \\local SessionMT = {}
    \\local ClassMT = {}
    \\local MethodMT = {}
    \\local FieldMT = {}
    \\
    \\local EMPTY_ARR = {}
    \\local cachedJava = nil
    \\local cachedBridge = nil
    \\local cachedDefaultSession = nil
    \\local defaultQueryLimit = 0
    \\
    \\local function getJava()
    \\    if not cachedJava then
    \\        cachedJava = require("Java")
    \\    end
    \\    return cachedJava
    \\end
    \\
    \\local function getBridge()
    \\    if not cachedBridge then
    \\        cachedBridge = getJava().use("com.kulipai.splyra.bridge.dex.DexBridge")
    \\    end
    \\    return cachedBridge
    \\end
    \\
    \\local function isWrapper(v, mt)
    \\    return type(v) == "table" and getmetatable(v) == mt
    \\end
    \\
    \\-- ==================== 纯 Lua JSON 编解码器 ====================
    \\local jsonEncode
    \\local jsonDecode
    \\
    \\do
    \\    local escMap = {
    \\        ['\\'] = '\\\\',
    \\        ['"'] = '\\"',
    \\        ['\b'] = '\\b',
    \\        ['\f'] = '\\f',
    \\        ['\n'] = '\\n',
    \\        ['\r'] = '\\r',
    \\        ['\t'] = '\\t',
    \\    }
    \\
    \\    local function escapeStr(s)
    \\        local out = s:gsub('[%z\1-\31\\"]', function(c)
    \\            return escMap[c] or string.format('\\u%04x', c:byte())
    \\        end)
    \\        return '"' .. out .. '"'
    \\    end
    \\
    \\    local function isSequentialArray(tbl)
    \\        if tbl == EMPTY_ARR then return true, 0 end
    \\        local maxIdx = 0
    \\        local count = 0
    \\        for k, _ in pairs(tbl) do
    \\            if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then
    \\                return false, 0
    \\            end
    \\            if k > maxIdx then maxIdx = k end
    \\            count = count + 1
    \\        end
    \\        if count == 0 then return false, 0 end
    \\        return maxIdx == count, count
    \\    end
    \\
    \\    jsonEncode = function(v)
    \\        if v == EMPTY_ARR then return "[]" end
    \\        local t = type(v)
    \\        if v == nil then
    \\            return "null"
    \\        elseif t == "boolean" then
    \\            return v and "true" or "false"
    \\        elseif t == "number" then
    \\            if v ~= v or v <= -math.huge or v >= math.huge then
    \\                return "null"
    \\            end
    \\            if v % 1 == 0 and v >= -9007199254740992 and v <= 9007199254740992 then
    \\                return string.format("%.0f", v)
    \\            end
    \\            return string.format("%.17g", v)
    \\        elseif t == "string" then
    \\            return escapeStr(v)
    \\        elseif t == "table" then
    \\            local isArr, arrLen = isSequentialArray(v)
    \\            if isArr then
    \\                if arrLen == 0 then return "[]" end
    \\                local parts = {}
    \\                for i = 1, arrLen do
    \\                    parts[i] = jsonEncode(v[i])
    \\                end
    \\                return "[" .. table.concat(parts, ",") .. "]"
    \\            end
    \\            local parts = {}
    \\            for k, val in pairs(v) do
    \\                if val ~= nil then
    \\                    parts[#parts + 1] = escapeStr(tostring(k)) .. ":" .. jsonEncode(val)
    \\                end
    \\            end
    \\            return "{" .. table.concat(parts, ",") .. "}"
    \\        end
    \\        error("jsonEncode unsupported value type: " .. t)
    \\    end
    \\
    \\    local function utf8Char(cp)
    \\        if cp < 0x80 then
    \\            return string.char(cp)
    \\        elseif cp < 0x800 then
    \\            return string.char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64))
    \\        elseif cp < 0x10000 then
    \\            return string.char(
    \\                0xE0 + math.floor(cp / 4096),
    \\                0x80 + (math.floor(cp / 64) % 64),
    \\                0x80 + (cp % 64)
    \\            )
    \\        elseif cp <= 0x10FFFF then
    \\            return string.char(
    \\                0xF0 + math.floor(cp / 262144),
    \\                0x80 + (math.floor(cp / 4096) % 64),
    \\                0x80 + (math.floor(cp / 64) % 64),
    \\                0x80 + (cp % 64)
    \\            )
    \\        end
    \\        return "?"
    \\    end
    \\
    \\    local unesc = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', ['b'] = '\b', ['f'] = '\f', ['n'] = '\n', ['r'] = '\r', ['t'] = '\t' }
    \\
    \\    jsonDecode = function(str)
    \\        if str == nil then return nil end
    \\        local n = #str
    \\        local idx = 1
    \\
    \\        local function skipWs()
    \\            while idx <= n do
    \\                local c = str:byte(idx)
    \\                if c == 32 or c == 9 or c == 10 or c == 13 then
    \\                    idx = idx + 1
    \\                else
    \\                    break
    \\                end
    \\            end
    \\        end
    \\
    \\        local parseVal
    \\
    \\        local function parseStr()
    \\            idx = idx + 1 -- skip opening '"'
    \\            local parts = {}
    \\            local chunkStart = idx
    \\            while idx <= n do
    \\                local b = str:byte(idx)
    \\                if b == 34 then -- '"'
    \\                    if idx > chunkStart then
    \\                        parts[#parts + 1] = str:sub(chunkStart, idx - 1)
    \\                    end
    \\                    idx = idx + 1
    \\                    return table.concat(parts)
    \\                elseif b == 92 then -- '\'
    \\                    if idx > chunkStart then
    \\                        parts[#parts + 1] = str:sub(chunkStart, idx - 1)
    \\                    end
    \\                    idx = idx + 1
    \\                    local esc = str:sub(idx, idx)
    \\                    if esc == 'u' then
    \\                        local hex = str:sub(idx + 1, idx + 4)
    \\                        local cp = tonumber(hex, 16) or 0x3F
    \\                        idx = idx + 5
    \\                        if cp >= 0xD800 and cp <= 0xDBFF and str:sub(idx, idx + 1) == '\\u' then
    \\                            local low = tonumber(str:sub(idx + 2, idx + 5), 16)
    \\                            if low and low >= 0xDC00 and low <= 0xDFFF then
    \\                                cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
    \\                                idx = idx + 6
    \\                            end
    \\                        end
    \\                        parts[#parts + 1] = utf8Char(cp)
    \\                    else
    \\                        parts[#parts + 1] = unesc[esc] or esc
    \\                        idx = idx + 1
    \\                    end
    \\                    chunkStart = idx
    \\                else
    \\                    idx = idx + 1
    \\                end
    \\            end
    \\            error("unterminated JSON string")
    \\        end
    \\
    \\        local function parseNum()
    \\            local s = idx
    \\            local _, e = str:find('^-?%d+%.?%d*[eE]?[+-]?%d*', idx)
    \\            if not e then error("invalid JSON number at " .. idx) end
    \\            idx = e + 1
    \\            return tonumber(str:sub(s, e))
    \\        end
    \\
    \\        local function parseArr()
    \\            idx = idx + 1
    \\            skipWs()
    \\            local arr = {}
    \\            if str:byte(idx) == 93 then -- ']'
    \\                idx = idx + 1
    \\                return arr
    \\            end
    \\            local k = 1
    \\            while idx <= n do
    \\                local v = parseVal()
    \\                arr[k] = v
    \\                k = k + 1
    \\                skipWs()
    \\                local b = str:byte(idx)
    \\                if b == 44 then -- ','
    \\                    idx = idx + 1
    \\                    skipWs()
    \\                elseif b == 93 then -- ']'
    \\                    idx = idx + 1
    \\                    return arr
    \\                else
    \\                    error("expected ',' or ']' in JSON array at " .. idx)
    \\                end
    \\            end
    \\            error("unterminated JSON array")
    \\        end
    \\
    \\        local function parseObj()
    \\            idx = idx + 1
    \\            skipWs()
    \\            local obj = {}
    \\            if str:byte(idx) == 125 then -- '}'
    \\                idx = idx + 1
    \\                return obj
    \\            end
    \\            while idx <= n do
    \\                skipWs()
    \\                if str:byte(idx) ~= 34 then
    \\                    error("expected string key in JSON object at " .. idx)
    \\                end
    \\                local key = parseStr()
    \\                skipWs()
    \\                if str:byte(idx) ~= 58 then -- ':'
    \\                    error("expected ':' in JSON object at " .. idx)
    \\                end
    \\                idx = idx + 1
    \\                local val = parseVal()
    \\                obj[key] = val
    \\                skipWs()
    \\                local b = str:byte(idx)
    \\                if b == 44 then -- ','
    \\                    idx = idx + 1
    \\                    skipWs()
    \\                elseif b == 125 then -- '}'
    \\                    idx = idx + 1
    \\                    return obj
    \\                else
    \\                    error("expected ',' or '}' in JSON object at " .. idx)
    \\                end
    \\            end
    \\            error("unterminated JSON object")
    \\        end
    \\
    \\        parseVal = function()
    \\            skipWs()
    \\            local b = str:byte(idx)
    \\            if b == 34 then return parseStr()
    \\            elseif b == 123 then return parseObj()
    \\            elseif b == 91 then return parseArr()
    \\            elseif b == 116 and str:sub(idx, idx + 3) == "true" then idx = idx + 4; return true
    \\            elseif b == 102 and str:sub(idx, idx + 4) == "false" then idx = idx + 5; return false
    \\            elseif b == 110 and str:sub(idx, idx + 3) == "null" then idx = idx + 4; return nil
    \\            else return parseNum()
    \\            end
    \\        end
    \\
    \\        local res = parseVal()
    \\        return res
    \\    end
    \\end
    \\
    \\-- ==================== 类型 / 描述符 / 后置过滤辅助 ====================
    \\local PRIM_TO_DESC = {
    \\    void = "V", boolean = "Z", bool = "Z", byte = "B", short = "S",
    \\    char = "C", int = "I", long = "J", float = "F", double = "D",
    \\}
    \\
    \\local SHORT_ALIASES = {
    \\    void = "void", boolean = "boolean", bool = "boolean", byte = "byte",
    \\    short = "short", char = "char", int = "int", long = "long",
    \\    float = "float", double = "double",
    \\    String = "java.lang.String", string = "java.lang.String",
    \\    Object = "java.lang.Object", CharSequence = "java.lang.CharSequence",
    \\    Class = "java.lang.Class", Throwable = "java.lang.Throwable",
    \\    Exception = "java.lang.Exception", Runnable = "java.lang.Runnable",
    \\    List = "java.util.List", ArrayList = "java.util.ArrayList",
    \\    Map = "java.util.Map", HashMap = "java.util.HashMap",
    \\    Set = "java.util.Set",
    \\    Context = "android.content.Context", Activity = "android.app.Activity",
    \\    Application = "android.app.Application", Intent = "android.content.Intent",
    \\    Bundle = "android.os.Bundle", Handler = "android.os.Handler",
    \\    Looper = "android.os.Looper", View = "android.view.View",
    \\    ViewGroup = "android.view.ViewGroup", TextView = "android.widget.TextView",
    \\    Button = "android.widget.Button", EditText = "android.widget.EditText",
    \\    Toast = "android.widget.Toast", AttributeSet = "android.util.AttributeSet",
    \\}
    \\
    \\local function normalizeTypeSpec(spec)
    \\    if isWrapper(spec, ClassMT) then return spec._data.name end
    \\    local Java = getJava()
    \\    if type(spec) == "table" and Java.isReady() and spec._ref and spec.name then
    \\        return spec.name
    \\    end
    \\    local s = tostring(spec):match("^%s*(.-)%s*$")
    \\    local dims = 0
    \\    while s:sub(-2) == "[]" do
    \\        dims = dims + 1
    \\        s = s:sub(1, -3):match("^%s*(.-)%s*$")
    \\    end
    \\    local mapped = SHORT_ALIASES[s]
    \\    if mapped then s = mapped end
    \\    if dims > 0 then return s .. string.rep("[]", dims) end
    \\    return s
    \\end
    \\
    \\local function jvmOrNameToDescriptor(t)
    \\    local s = tostring(t)
    \\    if s:sub(1, 1) == "[" then
    \\        return s:gsub("%.", "/")
    \\    end
    \\    local dims = 0
    \\    while s:sub(-2) == "[]" do
    \\        dims = dims + 1
    \\        s = s:sub(1, -3)
    \\    end
    \\    local d = PRIM_TO_DESC[s] or ("L" .. s:gsub("%.", "/") .. ";")
    \\    return string.rep("[", dims) .. d
    \\end
    \\
    \\local function matchWildcardParamType(actualName, spec)
    \\    if spec == nil or spec == "*" then return true end
    \\    if type(spec) == "function" then return not not spec(actualName) end
    \\    if type(spec) ~= "string" then
    \\        local norm = normalizeTypeSpec(spec)
    \\        return actualName == norm
    \\    end
    \\    local s = spec:match("^%s*(.-)%s*$")
    \\    if s == "*" then return true end
    \\    if s:sub(1, 6) == "regex:" then
    \\        return getJava()._regexMatches(s:sub(7), actualName)
    \\    end
    \\    if s:sub(1, 4) == "lua:" then
    \\        return actualName:find(s:sub(5)) ~= nil
    \\    end
    \\    return actualName == normalizeTypeSpec(s)
    \\end
    \\
    \\local function matchParamsWithDots(actualParams, specParams)
    \\    local m = #actualParams
    \\    local n = #specParams
    \\    if n == 0 then return m == 0 end
    \\    local memo = {}
    \\    local function solve(ai, si)
    \\        if si > n then return ai > m end
    \\        local key = ai * (n + 2) + si
    \\        local c = memo[key]
    \\        if c ~= nil then return c end
    \\        local sp = specParams[si]
    \\        local ok = false
    \\        if sp == ".." then
    \\            if solve(ai, si + 1) then
    \\                ok = true
    \\            elseif ai <= m and solve(ai + 1, si) then
    \\                ok = true
    \\            end
    \\        else
    \\            if ai <= m and matchWildcardParamType(actualParams[ai], sp) then
    \\                ok = solve(ai + 1, si + 1)
    \\            end
    \\        end
    \\        memo[key] = ok
    \\        return ok
    \\    end
    \\    return solve(1, 1)
    \\end
    \\
    \\-- 检查对象是否处于某个外部类包装（JavaClass / JavaMethod / JavaField / TypedValue）
    \\local function sanitizeForJson(v)
    \\    if v == EMPTY_ARR then return EMPTY_ARR end
    \\    local vt = type(v)
    \\    if vt ~= "table" and vt ~= "userdata" then
    \\        return v
    \\    end
    \\    if isWrapper(v, ClassMT) or isWrapper(v, MethodMT) or isWrapper(v, FieldMT) then
    \\        return v._data.descriptor
    \\    end
    \\    local Java = getJava()
    \\    -- JavaMethod
    \\    if vt == "table" and v._execs and v.declaringClass then
    \\        local declDesc = jvmOrNameToDescriptor(v.declaringClass.name)
    \\        local mname = v.isConstructor and "<init>" or tostring(v.name)
    \\        local ps = {}
    \\        for i, pt in ipairs(v.paramTypes or {}) do
    \\            ps[i] = jvmOrNameToDescriptor(pt)
    \\        end
    \\        local retDesc = v.isConstructor and "V" or jvmOrNameToDescriptor(v.returnType)
    \\        return declDesc .. "->" .. mname .. "(" .. table.concat(ps, "") .. ")" .. retDesc
    \\    end
    \\    -- JavaField
    \\    if vt == "table" and v._ref and v.simpleName == nil and v.type and v.declaringClass then
    \\        local declDesc = jvmOrNameToDescriptor(v.declaringClass.name)
    \\        return declDesc .. "->" .. tostring(v.name) .. ":" .. jvmOrNameToDescriptor(v.type)
    \\    end
    \\    -- JavaClass
    \\    if vt == "table" and v._ref and v.simpleName ~= nil and v.name then
    \\        return v.name
    \\    end
    \\    -- TypedValue (Java.float / Java.long / Java.int / Java.double)
    \\    if (vt == "userdata" or vt == "table") and Java.isReady() and Java.instanceOf(v, "com.kulipai.splyra.bridge.TypedValue") then
    \\        return { __numType = tostring(v.kind), value = v.value }
    \\    end
    \\    if vt == "table" then
    \\        if next(v) == nil then
    \\            return EMPTY_ARR
    \\        end
    \\        local out = {}
    \\        for k, val in pairs(v) do
    \\            out[k] = sanitizeForJson(val)
    \\        end
    \\        return out
    \\    end
    \\    return tostring(v)
    \\end
    \\
    \\local function prepareQuery(rawQuery, mode)
    \\    if rawQuery == nil then
    \\        local c = {}
    \\        if mode == "all" and defaultQueryLimit > 0 then c.limit = defaultQueryLimit end
    \\        return c, {}
    \\    end
    \\    if type(rawQuery) == "string" then
    \\        local c = { name = rawQuery }
    \\        if mode == "all" and defaultQueryLimit > 0 then c.limit = defaultQueryLimit end
    \\        return c, {}
    \\    end
    \\    assert(type(rawQuery) == "table", "Dex query must be a table or string")
    \\
    \\    local reqLimit = rawQuery.limit ~= nil and (tonumber(rawQuery.limit) or 0) or ((mode == "all") and defaultQueryLimit or 0)
    \\    local reqOffset = rawQuery.offset ~= nil and (tonumber(rawQuery.offset) or 0) or 0
    \\    local post = {
    \\        where = rawQuery.where,
    \\        index = rawQuery.index,
    \\        last = rawQuery.last,
    \\        optional = rawQuery.optional,
    \\        varParams = nil,
    \\        limit = reqLimit,
    \\        offset = reqOffset,
    \\    }
    \\    local clean = {}
    \\    for k, v in pairs(rawQuery) do
    \\        if k ~= "where" and k ~= "index" and k ~= "last" and k ~= "optional" and k ~= "limit" and k ~= "offset" then
    \\            if k == "params" or k == "paramTypes" then
    \\                assert(type(v) == "table", "params must be a table")
    \\                if #v == 0 then
    \\                    clean[k] = EMPTY_ARR
    \\                else
    \\                    local hasDots = false
    \\                    for i = 1, #v do
    \\                        if v[i] == ".." then hasDots = true; break end
    \\                    end
    \\                    if hasDots then
    \\                        post.varParams = v
    \\                    end
    \\                    local arr = {}
    \\                    for i = 1, #v do
    \\                        arr[i] = sanitizeForJson(v[i])
    \\                    end
    \\                    clean[k] = arr
    \\                end
    \\            else
    \\                clean[k] = sanitizeForJson(v)
    \\            end
    \\        end
    \\    end
    \\    -- 无 Lua 后置过滤时，直接下推 limit/offset 给 Kotlin，免去多余 JSON 序列化
    \\    if post.where == nil and not post.varParams then
    \\        if reqLimit > 0 then clean.limit = reqLimit end
    \\        if reqOffset > 0 then clean.offset = reqOffset end
    \\        post.limit = 0
    \\        post.offset = 0
    \\    end
    \\    return clean, post
    \\end
    \\
    \\-- ==================== Wrapper 对象构造函数 ====================
    \\local wrapClass, wrapMethod, wrapField
    \\local ensureDefaultSession
    \\
    \\local function liveSessionOrNil(obj)
    \\    local s = rawget(obj, "_session")
    \\    if s and not s._closed then return s end
    \\    return nil
    \\end
    \\
    \\local function requireLiveSession(obj)
    \\    return liveSessionOrNil(obj) or ensureDefaultSession()
    \\end
    \\
    \\local function takeSlice(list, limit)
    \\    if not list then return {}, false end
    \\    local n = #list
    \\    if not limit or limit <= 0 or n <= limit then
    \\        return list, false
    \\    end
    \\    local out = {}
    \\    for i = 1, limit do out[i] = list[i] end
    \\    return out, true
    \\end
    \\
    \\-- -------- DexClass --------
    \\ClassMT.__index = function(self, k)
    \\    local m = rawget(ClassMT, k)
    \\    if m ~= nil then return m end
    \\    local d = rawget(self, "_data")
    \\    if k == "modifiers" then return d.modifiers or 0 end
    \\    if k == "accessFlags" then return d.accessFlags or 0 end
    \\    if k == "isPublic" then return bit.band(d.modifiers or 0, 0x0001) ~= 0 end
    \\    if k == "isPrivate" then return bit.band(d.modifiers or 0, 0x0002) ~= 0 end
    \\    if k == "isProtected" then return bit.band(d.modifiers or 0, 0x0004) ~= 0 end
    \\    if k == "isStatic" then return bit.band(d.modifiers or 0, 0x0008) ~= 0 end
    \\    if k == "isFinal" then return bit.band(d.modifiers or 0, 0x0010) ~= 0 end
    \\    if k == "isInterface" then return bit.band(d.modifiers or 0, 0x0200) ~= 0 end
    \\    if k == "isAbstract" then return bit.band(d.modifiers or 0, 0x0400) ~= 0 end
    \\    if k == "isSynthetic" then return bit.band(d.modifiers or 0, 0x1000) ~= 0 end
    \\    if k == "isAnnotation" then return bit.band(d.accessFlags or 0, 0x2000) ~= 0 end
    \\    if k == "isEnum" then return bit.band(d.accessFlags or 0, 0x4000) ~= 0 end
    \\    return d[k]
    \\end
    \\
    \\function ClassMT:__tostring()
    \\    return "DexClass<" .. tostring(self._data.name or self._data.descriptor) .. ">"
    \\end
    \\
    \\function ClassMT:__eq(other)
    \\    return isWrapper(other, ClassMT) and self._data.descriptor == other._data.descriptor
    \\end
    \\
    \\function ClassMT:toJava(loader)
    \\    local Java = getJava()
    \\    local Bridge = getBridge()
    \\    local clsRef = loader ~= nil
    \\        and Bridge.resolveClass(self._data.descriptor, loader)
    \\        or Bridge.resolveClassDefault(self._data.descriptor)
    \\    return Java._wrapClass(clsRef)
    \\end
    \\
    \\function ClassMT:superClass()
    \\    local s = requireLiveSession(self)
    \\    local raw = getBridge().getClassSuperJson(s._id, self._data.descriptor)
    \\    return raw and wrapClass(jsonDecode(raw), s) or nil
    \\end
    \\
    \\function ClassMT:interfaces()
    \\    local s = requireLiveSession(self)
    \\    local list = jsonDecode(getBridge().getClassInterfacesJson(s._id, self._data.descriptor))
    \\    local out = {}
    \\    for i, item in ipairs(list) do out[i] = wrapClass(item, s) end
    \\    return out
    \\end
    \\
    \\function ClassMT:methods()
    \\    local s = requireLiveSession(self)
    \\    local list = jsonDecode(getBridge().getClassMethodsJson(s._id, self._data.descriptor))
    \\    local out = {}
    \\    for i, item in ipairs(list) do out[i] = wrapMethod(item, s) end
    \\    return out
    \\end
    \\
    \\function ClassMT:fields()
    \\    local s = requireLiveSession(self)
    \\    local list = jsonDecode(getBridge().getClassFieldsJson(s._id, self._data.descriptor))
    \\    local out = {}
    \\    for i, item in ipairs(list) do out[i] = wrapField(item, s) end
    \\    return out
    \\end
    \\
    \\function ClassMT:annotations()
    \\    local s = requireLiveSession(self)
    \\    return jsonDecode(getBridge().getClassAnnotationsJson(s._id, self._data.descriptor))
    \\end
    \\
    \\local function scopeQueryToClass(clsObj, q)
    \\    local copy = {}
    \\    if type(q) == "string" then
    \\        copy.name = q
    \\    elseif type(q) == "table" then
    \\        for k, v in pairs(q) do copy[k] = v end
    \\    elseif q ~= nil then
    \\        error("query must be string or table")
    \\    end
    \\    if copy.inClasses == nil and copy.searchClasses == nil then
    \\        copy.inClasses = { clsObj._data.descriptor }
    \\    end
    \\    return copy
    \\end
    \\
    \\function ClassMT:findMethods(q)
    \\    return requireLiveSession(self):findMethods(scopeQueryToClass(self, q))
    \\end
    \\function ClassMT:findMethod(q)
    \\    return requireLiveSession(self):findMethod(scopeQueryToClass(self, q))
    \\end
    \\function ClassMT:tryFindMethod(q)
    \\    return requireLiveSession(self):tryFindMethod(scopeQueryToClass(self, q))
    \\end
    \\function ClassMT:findFields(q)
    \\    return requireLiveSession(self):findFields(scopeQueryToClass(self, q))
    \\end
    \\function ClassMT:findField(q)
    \\    return requireLiveSession(self):findField(scopeQueryToClass(self, q))
    \\end
    \\function ClassMT:tryFindField(q)
    \\    return requireLiveSession(self):tryFindField(scopeQueryToClass(self, q))
    \\end
    \\
    \\function ClassMT:smali(opts)
    \\    local headersOnly = type(opts) == "table" and opts.headersOnly == true
    \\    local maxMethods = (type(opts) == "table" and opts.maxMethods ~= nil) and (tonumber(opts.maxMethods) or 32) or 32
    \\    local maxLines = (type(opts) == "table" and opts.maxLines ~= nil) and (tonumber(opts.maxLines) or 250) or 250
    \\    local s = liveSessionOrNil(self)
    \\    if s then
    \\        return getBridge().decompileClassInSession(s._id, self._data.descriptor, headersOnly, maxMethods, maxLines)
    \\    end
    \\    return getBridge().decompileClassOffline(self._data.descriptor, headersOnly, maxMethods, maxLines)
    \\end
    \\
    \\function ClassMT:xrefs(opts)
    \\    local limit = tonumber(type(opts) == "table" and opts.limit or nil) or 20
    \\    local _ = requireLiveSession(self)
    \\    local sc = self:superClass()
    \\    local ifaces = {}
    \\    for i, c in ipairs(self:interfaces()) do ifaces[i] = c.name end
    \\    local ms, mTrunc = takeSlice(self:methods(), limit)
    \\    local mList = {}
    \\    for i, m in ipairs(ms) do
    \\        mList[i] = { signature = m:signature(), callersCount = #m:callers(), invokesCount = #m:invokes() }
    \\    end
    \\    return {
    \\        descriptor = self._data.descriptor,
    \\        name = self._data.name,
    \\        superClass = sc and sc.name or nil,
    \\        interfaces = ifaces,
    \\        annotations = self:annotations(),
    \\        methods = mList,
    \\        truncated = mTrunc,
    \\    }
    \\end
    \\
    \\function ClassMT:info(opts)
    \\    opts = opts or {}
    \\    local limit = tonumber(opts.limit) or 20
    \\    local d = self._data
    \\    local out = {
    \\        descriptor = d.descriptor,
    \\        name = d.name,
    \\        simpleName = d.simpleName,
    \\        sourceFile = d.sourceFile,
    \\        modifiers = d.modifiers or 0,
    \\        accessFlags = d.accessFlags or 0,
    \\        methodCount = d.methodCount,
    \\        fieldCount = d.fieldCount,
    \\        interfaceCount = d.interfaceCount,
    \\    }
    \\    local s = opts.loadDex and requireLiveSession(self) or liveSessionOrNil(self)
    \\    if s then
    \\        local sc = self:superClass()
    \\        out.superClass = sc and sc.name or nil
    \\        local ifaces = {}
    \\        for i, c in ipairs(self:interfaces()) do ifaces[i] = c.name end
    \\        out.interfaces = ifaces
    \\        local ms, mTrunc = takeSlice(self:methods(), limit)
    \\        local mSigs = {}
    \\        for i, m in ipairs(ms) do mSigs[i] = m:signature() end
    \\        local fs, fTrunc = takeSlice(self:fields(), limit)
    \\        local fSigs = {}
    \\        for i, f in ipairs(fs) do fSigs[i] = f:signature() end
    \\        out.methods = mSigs
    \\        out.fields = fSigs
    \\        out.truncated = mTrunc or fTrunc
    \\    end
    \\    if opts.smali == true then
    \\        out.smali = self:smali({ headersOnly = opts.headersOnly ~= false, maxLines = opts.maxLines or 120 })
    \\    end
    \\    return out
    \\end
    \\ClassMT.summary = ClassMT.info
    \\
    \\function ClassMT:snippet(opts)
    \\    opts = opts or {}
    \\    local lines = {}
    \\    lines[#lines + 1] = "Class: " .. tostring(self._data.name or self._data.descriptor)
    \\    lines[#lines + 1] = "Descriptor: " .. tostring(self._data.descriptor)
    \\    local maxLines = opts.maxLines ~= nil and tonumber(opts.maxLines) or 80
    \\    local headersOnly = opts.headersOnly == nil and true or (opts.headersOnly == true)
    \\    lines[#lines + 1] = self:smali({ headersOnly = headersOnly, maxMethods = opts.maxMethods or 20, maxLines = maxLines })
    \\    return table.concat(lines, "\n")
    \\end
    \\
    \\wrapClass = function(data, session)
    \\    if not data then return nil end
    \\    return setmetatable({ _data = data, _session = session }, ClassMT)
    \\end
    \\
    \\-- -------- DexMethod --------
    \\MethodMT.__index = function(self, k)
    \\    local m = rawget(MethodMT, k)
    \\    if m ~= nil then return m end
    \\    local d = rawget(self, "_data")
    \\    local mods = d.modifiers or 0
    \\    if k == "isPublic" then return bit.band(mods, 0x0001) ~= 0 end
    \\    if k == "isPrivate" then return bit.band(mods, 0x0002) ~= 0 end
    \\    if k == "isProtected" then return bit.band(mods, 0x0004) ~= 0 end
    \\    if k == "isStatic" then return bit.band(mods, 0x0008) ~= 0 end
    \\    if k == "isFinal" then return bit.band(mods, 0x0010) ~= 0 end
    \\    if k == "isSynchronized" then return bit.band(mods, 0x0020) ~= 0 end
    \\    if k == "isBridge" then return bit.band(mods, 0x0040) ~= 0 end
    \\    if k == "isVarArgs" then return bit.band(mods, 0x0080) ~= 0 end
    \\    if k == "isNative" then return bit.band(mods, 0x0100) ~= 0 end
    \\    if k == "isAbstract" then return bit.band(mods, 0x0400) ~= 0 end
    \\    if k == "isSynthetic" then return bit.band(mods, 0x1000) ~= 0 end
    \\    return d[k]
    \\end
    \\
    \\function MethodMT:signature()
    \\    local d = self._data
    \\    local ps = table.concat(d.paramTypes or {}, ", ")
    \\    return string.format("%s %s.%s(%s)", tostring(d.returnType), tostring(d.className), tostring(d.name), ps)
    \\end
    \\
    \\function MethodMT:__tostring()
    \\    return "DexMethod<" .. self:signature() .. ">"
    \\end
    \\
    \\function MethodMT:__eq(other)
    \\    return isWrapper(other, MethodMT) and self._data.descriptor == other._data.descriptor
    \\end
    \\
    \\function MethodMT:toJava(loader)
    \\    local Java = getJava()
    \\    local Bridge = getBridge()
    \\    local execRef = loader ~= nil
    \\        and Bridge.resolveExecutable(self._data.descriptor, loader)
    \\        or Bridge.resolveExecutableDefault(self._data.descriptor)
    \\    return Java._wrapExecutable(execRef)
    \\end
    \\
    \\function MethodMT:hook(fn_or_opts, opts)
    \\    return self:toJava():hook(fn_or_opts, opts)
    \\end
    \\
    \\function MethodMT:replaceReturn(val, opts)
    \\    return self:toJava():replaceReturn(val, opts)
    \\end
    \\
    \\function MethodMT:nop(opts)
    \\    return self:toJava():nop(opts)
    \\end
    \\
    \\function MethodMT:deoptimize()
    \\    return self:toJava():deoptimize()
    \\end
    \\
    \\function MethodMT:invokeOrigin(...)
    \\    return self:toJava():invokeOrigin(...)
    \\end
    \\
    \\function MethodMT:smali(opts)
    \\    local maxLines = (type(opts) == "table" and opts.maxLines ~= nil) and (tonumber(opts.maxLines) or 200) or 200
    \\    local s = liveSessionOrNil(self)
    \\    if s then
    \\        return getBridge().decompileMethodInSession(s._id, self._data.descriptor, maxLines)
    \\    end
    \\    return getBridge().decompileMethodOffline(self._data.descriptor, maxLines)
    \\end
    \\
    \\function MethodMT:declaredClass()
    \\    local s = requireLiveSession(self)
    \\    local raw = getBridge().getMethodDeclaredClassJson(s._id, self._data.descriptor)
    \\    return raw and wrapClass(jsonDecode(raw), s) or nil
    \\end
    \\
    \\function MethodMT:callers()
    \\    local s = requireLiveSession(self)
    \\    local list = jsonDecode(getBridge().getMethodCallersJson(s._id, self._data.descriptor))
    \\    local out = {}
    \\    for i, item in ipairs(list) do out[i] = wrapMethod(item, s) end
    \\    return out
    \\end
    \\
    \\function MethodMT:invokes()
    \\    local s = requireLiveSession(self)
    \\    local list = jsonDecode(getBridge().getMethodInvokesJson(s._id, self._data.descriptor))
    \\    local out = {}
    \\    for i, item in ipairs(list) do out[i] = wrapMethod(item, s) end
    \\    return out
    \\end
    \\
    \\function MethodMT:usingStrings()
    \\    local s = requireLiveSession(self)
    \\    return jsonDecode(getBridge().getMethodUsingStringsJson(s._id, self._data.descriptor))
    \\end
    \\
    \\function MethodMT:usingNumbers()
    \\    local s = requireLiveSession(self)
    \\    return jsonDecode(getBridge().getMethodUsingNumbersJson(s._id, self._data.descriptor))
    \\end
    \\
    \\function MethodMT:usingFields()
    \\    local s = requireLiveSession(self)
    \\    local list = jsonDecode(getBridge().getMethodUsingFieldsJson(s._id, self._data.descriptor))
    \\    for i = 1, #list do
    \\        list[i].field = wrapField(list[i].field, s)
    \\    end
    \\    return list
    \\end
    \\
    \\function MethodMT:opCodes()
    \\    local s = requireLiveSession(self)
    \\    return jsonDecode(getBridge().getMethodOpCodesJson(s._id, self._data.descriptor))
    \\end
    \\
    \\function MethodMT:opNames()
    \\    local s = requireLiveSession(self)
    \\    return jsonDecode(getBridge().getMethodOpNamesJson(s._id, self._data.descriptor))
    \\end
    \\
    \\function MethodMT:annotations()
    \\    local s = requireLiveSession(self)
    \\    return jsonDecode(getBridge().getMethodAnnotationsJson(s._id, self._data.descriptor))
    \\end
    \\
    \\function MethodMT:paramNames()
    \\    local s = requireLiveSession(self)
    \\    local raw = getBridge().getMethodParamNamesJson(s._id, self._data.descriptor)
    \\    return raw and jsonDecode(raw) or nil
    \\end
    \\
    \\function MethodMT:xrefs(opts)
    \\    local limit = tonumber(type(opts) == "table" and opts.limit or nil) or 25
    \\    local _ = requireLiveSession(self)
    \\    local cs, cTrunc = takeSlice(self:callers(), limit)
    \\    local ivs, iTrunc = takeSlice(self:invokes(), limit)
    \\    local strs, sTrunc = takeSlice(self:usingStrings(), limit)
    \\    local nums, nTrunc = takeSlice(self:usingNumbers(), limit)
    \\    local ufs, fTrunc = takeSlice(self:usingFields(), limit)
    \\    local callerSigs, invokeSigs, fieldUses = {}, {}, {}
    \\    for i, m in ipairs(cs) do callerSigs[i] = m:signature() end
    \\    for i, m in ipairs(ivs) do invokeSigs[i] = m:signature() end
    \\    for i, uf in ipairs(ufs) do
    \\        fieldUses[i] = { usingType = uf.usingType, signature = uf.field:signature() }
    \\    end
    \\    return {
    \\        descriptor = self._data.descriptor,
    \\        signature = self:signature(),
    \\        callers = callerSigs,
    \\        invokes = invokeSigs,
    \\        usingStrings = strs,
    \\        usingNumbers = nums,
    \\        usingFields = fieldUses,
    \\        truncated = cTrunc or iTrunc or sTrunc or nTrunc or fTrunc,
    \\    }
    \\end
    \\
    \\function MethodMT:info(opts)
    \\    opts = opts or {}
    \\    local d = self._data
    \\    local out = {
    \\        descriptor = d.descriptor,
    \\        className = d.className,
    \\        name = d.name,
    \\        returnType = d.returnType,
    \\        paramTypes = d.paramTypes,
    \\        paramCount = d.paramCount,
    \\        modifiers = d.modifiers or 0,
    \\        accessFlags = d.accessFlags or 0,
    \\        isConstructor = d.isConstructor == true,
    \\        isStatic = bit.band(d.modifiers or 0, 0x0008) ~= 0,
    \\        signature = self:signature(),
    \\    }
    \\    local s = opts.loadDex and requireLiveSession(self) or liveSessionOrNil(self)
    \\    if s or opts.xrefs == true then
    \\        local xr = self:xrefs({ limit = opts.limit or 15 })
    \\        out.callers = xr.callers
    \\        out.invokes = xr.invokes
    \\        out.usingStrings = xr.usingStrings
    \\        out.usingFields = xr.usingFields
    \\        out.truncated = xr.truncated
    \\    end
    \\    if opts.smali == true then
    \\        out.smali = self:smali({ maxLines = opts.maxLines or 80 })
    \\    end
    \\    return out
    \\end
    \\MethodMT.summary = MethodMT.info
    \\
    \\function MethodMT:snippet(opts)
    \\    opts = opts or {}
    \\    local lines = {
    \\        "Method: " .. self:signature(),
    \\        "Descriptor: " .. tostring(self._data.descriptor),
    \\    }
    \\    local s = opts.loadDex and requireLiveSession(self) or liveSessionOrNil(self)
    \\    if s or opts.xrefs == true then
    \\        local xr = self:xrefs({ limit = opts.limit or 10 })
    \\        if #xr.usingStrings > 0 then
    \\            lines[#lines + 1] = "UsingStrings: " .. table.concat(xr.usingStrings, ", ")
    \\        end
    \\        if #xr.callers > 0 then
    \\            lines[#lines + 1] = "Callers (" .. #xr.callers .. "): " .. table.concat(xr.callers, "; ")
    \\        end
    \\        if #xr.invokes > 0 then
    \\            lines[#lines + 1] = "Invokes (" .. #xr.invokes .. "): " .. table.concat(xr.invokes, "; ")
    \\        end
    \\    end
    \\    local maxLines = opts.maxLines ~= nil and tonumber(opts.maxLines) or 60
    \\    lines[#lines + 1] = self:smali({ maxLines = maxLines })
    \\    return table.concat(lines, "\n")
    \\end
    \\
    \\wrapMethod = function(data, session)
    \\    if not data then return nil end
    \\    return setmetatable({ _data = data, _session = session }, MethodMT)
    \\end
    \\
    \\-- -------- DexField --------
    \\FieldMT.__index = function(self, k)
    \\    local m = rawget(FieldMT, k)
    \\    if m ~= nil then return m end
    \\    local d = rawget(self, "_data")
    \\    local mods = d.modifiers or 0
    \\    if k == "isPublic" then return bit.band(mods, 0x0001) ~= 0 end
    \\    if k == "isPrivate" then return bit.band(mods, 0x0002) ~= 0 end
    \\    if k == "isProtected" then return bit.band(mods, 0x0004) ~= 0 end
    \\    if k == "isStatic" then return bit.band(mods, 0x0008) ~= 0 end
    \\    if k == "isFinal" then return bit.band(mods, 0x0010) ~= 0 end
    \\    if k == "isVolatile" then return bit.band(mods, 0x0040) ~= 0 end
    \\    if k == "isTransient" then return bit.band(mods, 0x0080) ~= 0 end
    \\    if k == "isSynthetic" then return bit.band(mods, 0x1000) ~= 0 end
    \\    if k == "isEnum" then return bit.band(mods, 0x4000) ~= 0 end
    \\    return d[k]
    \\end
    \\
    \\function FieldMT:signature()
    \\    local d = self._data
    \\    return string.format("%s %s.%s", tostring(d.type), tostring(d.className), tostring(d.name))
    \\end
    \\
    \\function FieldMT:__tostring()
    \\    return "DexField<" .. self:signature() .. ">"
    \\end
    \\
    \\function FieldMT:__eq(other)
    \\    return isWrapper(other, FieldMT) and self._data.descriptor == other._data.descriptor
    \\end
    \\
    \\function FieldMT:toJava(loader)
    \\    local Java = getJava()
    \\    local Bridge = getBridge()
    \\    local fldRef = loader ~= nil
    \\        and Bridge.resolveField(self._data.descriptor, loader)
    \\        or Bridge.resolveFieldDefault(self._data.descriptor)
    \\    return Java._wrapField(fldRef)
    \\end
    \\
    \\function FieldMT:get(obj)
    \\    return self:toJava():get(obj)
    \\end
    \\
    \\function FieldMT:set(obj_or_val, val)
    \\    return self:toJava():set(obj_or_val, val)
    \\end
    \\
    \\function FieldMT:declaredClass()
    \\    local s = requireLiveSession(self)
    \\    local raw = getBridge().getFieldDeclaredClassJson(s._id, self._data.descriptor)
    \\    return raw and wrapClass(jsonDecode(raw), s) or nil
    \\end
    \\
    \\function FieldMT:readers()
    \\    local s = requireLiveSession(self)
    \\    local list = jsonDecode(getBridge().getFieldReadersJson(s._id, self._data.descriptor))
    \\    local out = {}
    \\    for i, item in ipairs(list) do out[i] = wrapMethod(item, s) end
    \\    return out
    \\end
    \\
    \\function FieldMT:writers()
    \\    local s = requireLiveSession(self)
    \\    local list = jsonDecode(getBridge().getFieldWritersJson(s._id, self._data.descriptor))
    \\    local out = {}
    \\    for i, item in ipairs(list) do out[i] = wrapMethod(item, s) end
    \\    return out
    \\end
    \\
    \\function FieldMT:annotations()
    \\    local s = requireLiveSession(self)
    \\    return jsonDecode(getBridge().getFieldAnnotationsJson(s._id, self._data.descriptor))
    \\end
    \\
    \\function FieldMT:xrefs(opts)
    \\    local limit = tonumber(type(opts) == "table" and opts.limit or nil) or 25
    \\    local _ = requireLiveSession(self)
    \\    local rs, rTrunc = takeSlice(self:readers(), limit)
    \\    local ws, wTrunc = takeSlice(self:writers(), limit)
    \\    local rSigs, wSigs = {}, {}
    \\    for i, m in ipairs(rs) do rSigs[i] = m:signature() end
    \\    for i, m in ipairs(ws) do wSigs[i] = m:signature() end
    \\    return {
    \\        descriptor = self._data.descriptor,
    \\        signature = self:signature(),
    \\        readers = rSigs,
    \\        writers = wSigs,
    \\        truncated = rTrunc or wTrunc,
    \\    }
    \\end
    \\
    \\function FieldMT:info(opts)
    \\    opts = opts or {}
    \\    local d = self._data
    \\    local out = {
    \\        descriptor = d.descriptor,
    \\        className = d.className,
    \\        name = d.name,
    \\        type = d.type,
    \\        modifiers = d.modifiers or 0,
    \\        accessFlags = d.accessFlags or 0,
    \\        isStatic = bit.band(d.modifiers or 0, 0x0008) ~= 0,
    \\        signature = self:signature(),
    \\    }
    \\    local s = opts.loadDex and requireLiveSession(self) or liveSessionOrNil(self)
    \\    if s or opts.xrefs == true then
    \\        local xr = self:xrefs({ limit = opts.limit or 15 })
    \\        out.readers = xr.readers
    \\        out.writers = xr.writers
    \\        out.truncated = xr.truncated
    \\    end
    \\    return out
    \\end
    \\FieldMT.summary = FieldMT.info
    \\
    \\function FieldMT:snippet(opts)
    \\    opts = opts or {}
    \\    local lines = {
    \\        "Field: " .. self:signature(),
    \\        "Descriptor: " .. tostring(self._data.descriptor),
    \\    }
    \\    local s = opts.loadDex and requireLiveSession(self) or liveSessionOrNil(self)
    \\    if s or opts.xrefs == true then
    \\        local xr = self:xrefs({ limit = opts.limit or 10 })
    \\        if #xr.readers > 0 then lines[#lines + 1] = "Readers (" .. #xr.readers .. "): " .. table.concat(xr.readers, "; ") end
    \\        if #xr.writers > 0 then lines[#lines + 1] = "Writers (" .. #xr.writers .. "): " .. table.concat(xr.writers, "; ") end
    \\    end
    \\    return table.concat(lines, "\n")
    \\end
    \\
    \\wrapField = function(data, session)
    \\    if not data then return nil end
    \\    return setmetatable({ _data = data, _session = session }, FieldMT)
    \\end
    \\
    \\-- ==================== 后置过滤与 DexSession ====================
    \\local function applyPostFilter(items, post)
    \\    local list = items
    \\    local totalBefore = #list
    \\    local afterVar = totalBefore
    \\    local whereErrs, firstWhereErr = 0, nil
    \\
    \\    if post.varParams then
    \\        local filtered = {}
    \\        for i = 1, #list do
    \\            if matchParamsWithDots(list[i]._data.paramTypes or {}, post.varParams) then
    \\                filtered[#filtered + 1] = list[i]
    \\            end
    \\        end
    \\        list = filtered
    \\        afterVar = #list
    \\    end
    \\
    \\    if post.where ~= nil then
    \\        assert(type(post.where) == "function", "where filter must be a function")
    \\        local filtered = {}
    \\        for i = 1, #list do
    \\            local ok, res = pcall(post.where, list[i])
    \\            if not ok then
    \\                whereErrs = whereErrs + 1
    \\                if not firstWhereErr then firstWhereErr = tostring(res) end
    \\            elseif res then
    \\                filtered[#filtered + 1] = list[i]
    \\            end
    \\        end
    \\        list = filtered
    \\    end
    \\
    \\    local off = tonumber(post.offset) or 0
    \\    local lim = tonumber(post.limit) or 0
    \\    if off > 0 or lim > 0 then
    \\        local sliced = {}
    \\        local startIdx = math.max(1, off + 1)
    \\        local endIdx = lim > 0 and math.min(#list, startIdx + lim - 1) or #list
    \\        for i = startIdx, endIdx do
    \\            sliced[#sliced + 1] = list[i]
    \\        end
    \\        list = sliced
    \\    end
    \\
    \\    return list, {
    \\        totalBefore = totalBefore,
    \\        afterVar = afterVar,
    \\        whereErrs = whereErrs,
    \\        firstWhereErr = firstWhereErr,
    \\    }
    \\end
    \\
    \\local function pickOrDiagnose(kind, items, post, stats, cleanQuery, mode)
    \\    if mode == "all" then return items end
    \\    local pickIdx
    \\    if post.index ~= nil then
    \\        pickIdx = post.index
    \\        if pickIdx < 0 then pickIdx = #items + pickIdx + 1 end
    \\    elseif post.last == true then
    \\        pickIdx = #items
    \\    else
    \\        pickIdx = 1
    \\    end
    \\    if pickIdx >= 1 and pickIdx <= #items then
    \\        return items[pickIdx]
    \\    end
    \\    if mode == "try" or post.optional == true then
    \\        return nil
    \\    end
    \\    local lines = {}
    \\    lines[#lines + 1] = string.format("[Dex.find%s] No matching %s found (dexkit=%d, afterPost=%d)",
    \\        kind:sub(1, 1):upper() .. kind:sub(2), kind, stats.totalBefore, #items)
    \\    lines[#lines + 1] = "  Query: " .. jsonEncode(cleanQuery)
    \\    if post.varParams then
    \\        lines[#lines + 1] = string.format("  Wildcard params post-filter: %d -> %d", stats.totalBefore, stats.afterVar)
    \\    end
    \\    if stats.whereErrs > 0 then
    \\        lines[#lines + 1] = string.format("  [!] where predicate threw %d error(s): %s", stats.whereErrs, tostring(stats.firstWhereErr))
    \\    end
    \\    if #items > 0 and post.index ~= nil then
    \\        lines[#lines + 1] = string.format("  index = %d out of range (matched %d)", post.index, #items)
    \\    end
    \\    error(table.concat(lines, "\n"), 3)
    \\end
    \\
    \\local function assertOpen(self)
    \\    if self._closed then
    \\        error("DexSession #" .. tostring(self._id) .. " is already closed", 3)
    \\    end
    \\end
    \\
    \\SessionMT.__index = SessionMT
    \\
    \\function SessionMT:__tostring()
    \\    local st = self._closed and "closed" or ("dexCount=" .. tostring(self:dexCount()))
    \\    return string.format("DexSession<#%d %s>", self._id, st)
    \\end
    \\
    \\function SessionMT:info()
    \\    assertOpen(self)
    \\    return jsonDecode(getBridge().sessionInfoJson(self._id))
    \\end
    \\
    \\function SessionMT:dexCount()
    \\    return self:info().dexCount or 0
    \\end
    \\
    \\function SessionMT:close()
    \\    if self._closed then return false end
    \\    self._closed = true
    \\    if cachedDefaultSession == self then cachedDefaultSession = nil end
    \\    return getBridge().close(self._id)
    \\end
    \\
    \\function SessionMT:exportDex(outDir)
    \\    assertOpen(self)
    \\    assert(type(outDir) == "string" and #outDir > 0, "exportDex(outDir) requires output directory path")
    \\    return jsonDecode(getBridge().exportDexJson(self._id, outDir))
    \\end
    \\
    \\function SessionMT:findClasses(q, mode)
    \\    assertOpen(self)
    \\    local m = mode or "all"
    \\    local clean, post = prepareQuery(q, m)
    \\    local rawList = jsonDecode(getBridge().findClassesJson(self._id, jsonEncode(clean)))
    \\    local wrapped = {}
    \\    for i, item in ipairs(rawList) do wrapped[i] = wrapClass(item, self) end
    \\    local items, stats = applyPostFilter(wrapped, post)
    \\    return pickOrDiagnose("class", items, post, stats, clean, m)
    \\end
    \\function SessionMT:findClass(q) return self:findClasses(q, "single") end
    \\function SessionMT:tryFindClass(q) return self:findClasses(q, "try") end
    \\
    \\function SessionMT:findMethods(q, mode)
    \\    assertOpen(self)
    \\    local m = mode or "all"
    \\    local clean, post = prepareQuery(q, m)
    \\    local rawList = jsonDecode(getBridge().findMethodsJson(self._id, jsonEncode(clean)))
    \\    local wrapped = {}
    \\    for i, item in ipairs(rawList) do wrapped[i] = wrapMethod(item, self) end
    \\    local items, stats = applyPostFilter(wrapped, post)
    \\    return pickOrDiagnose("method", items, post, stats, clean, m)
    \\end
    \\function SessionMT:findMethod(q) return self:findMethods(q, "single") end
    \\function SessionMT:tryFindMethod(q) return self:findMethods(q, "try") end
    \\
    \\function SessionMT:findFields(q, mode)
    \\    assertOpen(self)
    \\    local m = mode or "all"
    \\    local clean, post = prepareQuery(q, m)
    \\    local rawList = jsonDecode(getBridge().findFieldsJson(self._id, jsonEncode(clean)))
    \\    local wrapped = {}
    \\    for i, item in ipairs(rawList) do wrapped[i] = wrapField(item, self) end
    \\    local items, stats = applyPostFilter(wrapped, post)
    \\    return pickOrDiagnose("field", items, post, stats, clean, m)
    \\end
    \\function SessionMT:findField(q) return self:findFields(q, "single") end
    \\function SessionMT:tryFindField(q) return self:findFields(q, "try") end
    \\
    \\local BATCH_SCOPE_KEYS = {
    \\    packages = true, searchPackages = true, excludePackages = true,
    \\    ignorePackagesCase = true, inClasses = true, searchClasses = true,
    \\    inMethods = true, searchMethods = true,
    \\}
    \\
    \\local function normalizeBatchQuery(q)
    \\    assert(type(q) == "table", "batchFind expects a query table")
    \\    if q.groups ~= nil then
    \\        local clean = sanitizeForJson(q)
    \\        if clean.limit == nil and defaultQueryLimit > 0 then clean.limit = defaultQueryLimit end
    \\        return clean
    \\    end
    \\    local clean = { groups = {} }
    \\    for k, v in pairs(q) do
    \\        if BATCH_SCOPE_KEYS[k] or k == "limit" or k == "offset" then
    \\            clean[k] = sanitizeForJson(v)
    \\        else
    \\            clean.groups[k] = sanitizeForJson(v)
    \\        end
    \\    end
    \\    if clean.limit == nil and defaultQueryLimit > 0 then clean.limit = defaultQueryLimit end
    \\    return clean
    \\end
    \\
    \\function SessionMT:batchFindClasses(q)
    \\    assertOpen(self)
    \\    local clean = normalizeBatchQuery(q)
    \\    local resMap = jsonDecode(getBridge().batchFindClassesJson(self._id, jsonEncode(clean)))
    \\    for k, list in pairs(resMap) do
    \\        local out = {}
    \\        for i, item in ipairs(list) do out[i] = wrapClass(item, self) end
    \\        resMap[k] = out
    \\    end
    \\    return resMap
    \\end
    \\
    \\function SessionMT:batchFindMethods(q)
    \\    assertOpen(self)
    \\    local clean = normalizeBatchQuery(q)
    \\    local resMap = jsonDecode(getBridge().batchFindMethodsJson(self._id, jsonEncode(clean)))
    \\    for k, list in pairs(resMap) do
    \\        local out = {}
    \\        for i, item in ipairs(list) do out[i] = wrapMethod(item, self) end
    \\        resMap[k] = out
    \\    end
    \\    return resMap
    \\end
    \\
    \\function SessionMT:getClass(cls_or_desc)
    \\    assertOpen(self)
    \\    local idStr = sanitizeForJson(cls_or_desc)
    \\    local raw = getBridge().getClassJson(self._id, tostring(idStr))
    \\    return raw and wrapClass(jsonDecode(raw), self) or nil
    \\end
    \\
    \\function SessionMT:getMethod(m_or_desc)
    \\    assertOpen(self)
    \\    local desc = sanitizeForJson(m_or_desc)
    \\    local raw = getBridge().getMethodJson(self._id, tostring(desc))
    \\    return raw and wrapMethod(jsonDecode(raw), self) or nil
    \\end
    \\
    \\function SessionMT:getField(f_or_desc)
    \\    assertOpen(self)
    \\    local desc = sanitizeForJson(f_or_desc)
    \\    local raw = getBridge().getFieldJson(self._id, tostring(desc))
    \\    return raw and wrapField(jsonDecode(raw), self) or nil
    \\end
    \\
    \\-- ==================== 顶层 Dex 模块 API & 缓存系统 ====================
    \\function Dex.isLoaded()
    \\    return getBridge().isNativeLoaded() == true
    \\end
    \\
    \\function Dex.open(opts)
    \\    local Bridge = getBridge()
    \\    local loader = nil
    \\    local bytes = nil
    \\    local optsClean = {}
    \\    if type(opts) == "string" then
    \\        optsClean.apk = opts
    \\    elseif type(opts) == "table" then
    \\        for k, v in pairs(opts) do
    \\            if k == "classLoader" or k == "loader" then
    \\                loader = v
    \\            elseif k == "bytes" then
    \\                bytes = v
    \\            else
    \\                optsClean[k] = v
    \\            end
    \\        end
    \\    elseif opts ~= nil then
    \\        error("Dex.open expects options table, APK path string, or nil")
    \\    end
    \\    local optsJson = jsonEncode(optsClean)
    \\    local sid
    \\    if bytes ~= nil then
    \\        sid = Bridge.openWithBytes(optsJson, bytes)
    \\    elseif loader ~= nil then
    \\        sid = Bridge.openWithLoader(optsJson, loader)
    \\    else
    \\        sid = Bridge.openDefault(optsJson)
    \\    end
    \\    return setmetatable({ _id = sid, _closed = false }, SessionMT)
    \\end
    \\
    \\function Dex.with(opts_or_fn, fn_or_nil)
    \\    local opts, fn
    \\    if type(opts_or_fn) == "function" then
    \\        opts, fn = nil, opts_or_fn
    \\    else
    \\        opts, fn = opts_or_fn, fn_or_nil
    \\    end
    \\    assert(type(fn) == "function", "Dex.with([opts,] fn) requires a callback function")
    \\    local session = Dex.open(opts)
    \\    local ok, a, b, c, d = pcall(fn, session)
    \\    pcall(function() session:close() end)
    \\    if not ok then error(a, 2) end
    \\    return a, b, c, d
    \\end
    \\
    \\ensureDefaultSession = function()
    \\    if cachedDefaultSession and not cachedDefaultSession._closed then
    \\        return cachedDefaultSession
    \\    end
    \\    cachedDefaultSession = Dex.open()
    \\    return cachedDefaultSession
    \\end
    \\
    \\function Dex.close()
    \\    if cachedDefaultSession and not cachedDefaultSession._closed then
    \\        return cachedDefaultSession:close()
    \\    end
    \\    return false
    \\end
    \\
    \\function Dex.closeAll()
    \\    if cachedDefaultSession then cachedDefaultSession._closed = true end
    \\    cachedDefaultSession = nil
    \\    return getBridge().closeAll()
    \\end
    \\
    \\local function serializeCacheVal(v)
    \\    if v == nil then return nil end
    \\    if isWrapper(v, ClassMT) then
    \\        return { __dexCacheObj = true, kind = "class", data = v._data }
    \\    elseif isWrapper(v, MethodMT) then
    \\        return { __dexCacheObj = true, kind = "method", data = v._data }
    \\    elseif isWrapper(v, FieldMT) then
    \\        return { __dexCacheObj = true, kind = "field", data = v._data }
    \\    elseif type(v) == "table" then
    \\        local out = {}
    \\        for k, val in pairs(v) do
    \\            out[k] = serializeCacheVal(val)
    \\        end
    \\        if next(out) == nil then return EMPTY_ARR end
    \\        return out
    \\    elseif type(v) == "string" or type(v) == "number" or type(v) == "boolean" then
    \\        return v
    \\    end
    \\    error("Dex.cached cannot serialize value of type " .. type(v))
    \\end
    \\
    \\local function deserializeCacheVal(v)
    \\    if type(v) ~= "table" then return v end
    \\    if v.__dexCacheObj == true then
    \\        if v.kind == "class" then return wrapClass(v.data, nil)
    \\        elseif v.kind == "method" then return wrapMethod(v.data, nil)
    \\        elseif v.kind == "field" then return wrapField(v.data, nil)
    \\        end
    \\    end
    \\    local out = {}
    \\    for k, val in pairs(v) do
    \\        out[k] = deserializeCacheVal(val)
    \\    end
    \\    return out
    \\end
    \\
    \\function Dex.setDefaultLimit(n)
    \\    defaultQueryLimit = tonumber(n) or 0
    \\end
    \\
    \\function Dex.getDefaultLimit()
    \\    return defaultQueryLimit
    \\end
    \\
    \\function Dex.cached(key, opts_or_fn, fn_or_nil)
    \\    assert(type(key) == "string" and #key > 0, "Dex.cached(key, [opts,] fn) requires non-empty string key")
    \\    local opts, builderFn
    \\    if type(opts_or_fn) == "function" then
    \\        opts, builderFn = nil, opts_or_fn
    \\    else
    \\        opts, builderFn = opts_or_fn, fn_or_nil
    \\    end
    \\    assert(type(builderFn) == "function", "Dex.cached(key, [opts,] fn) requires a builder function")
    \\
    \\    -- 自动将 builderFn 字节码哈希与显式 opts.version 纳入缓存指纹，防止修改查找规则后命中旧缓存
    \\    local tagParts = {}
    \\    if type(opts) == "table" and opts.version ~= nil then
    \\        tagParts[#tagParts + 1] = "v:" .. tostring(opts.version)
    \\    end
    \\    local autoInv = not (type(opts) == "table" and opts.autoInvalidate == false)
    \\    if autoInv then
    \\        local okDump, dumped = pcall(string.dump, builderFn, true)
    \\        if okDump and type(dumped) == "string" then
    \\            local okHash, h = pcall(function() return require("Crypto").sha256(dumped) end)
    \\            if okHash and type(h) == "string" then
    \\                tagParts[#tagParts + 1] = "fn:" .. h
    \\            end
    \\        end
    \\    end
    \\    local cacheTag = table.concat(tagParts, "|")
    \\
    \\    local Bridge = getBridge()
    \\    local force = (type(opts) == "table" and opts.force == true)
    \\    if not force then
    \\        local cachedJson = Bridge.readCacheJsonWithTag(key, cacheTag)
    \\        if cachedJson ~= nil then
    \\            return deserializeCacheVal(jsonDecode(cachedJson))
    \\        end
    \\    end
    \\
    \\    local openOpts = opts
    \\    if type(opts) == "table" and (opts.force ~= nil or opts.version ~= nil or opts.autoInvalidate ~= nil) then
    \\        openOpts = {}
    \\        for k, v in pairs(opts) do
    \\            if k ~= "force" and k ~= "version" and k ~= "autoInvalidate" then
    \\                openOpts[k] = v
    \\            end
    \\        end
    \\    end
    \\
    \\    local res = Dex.with(openOpts, builderFn)
    \\    if res ~= nil then
    \\        local encoded = serializeCacheVal(res)
    \\        Bridge.writeCacheJsonWithTag(key, jsonEncode(encoded), cacheTag)
    \\    end
    \\    return res
    \\end
    \\
    \\function Dex.clearCache(key)
    \\    return getBridge().clearCache(key or "")
    \\end
    \\
    \\function Dex.cacheInfo()
    \\    return jsonDecode(getBridge().cacheInfoJson())
    \\end
    \\
    \\-- 离线描述符直构（不开启 DexKit 会话、不加载 .so）
    \\function Dex.class(desc)
    \\    local data = jsonDecode(getBridge().parseDescriptorJson("class", tostring(desc)))
    \\    return wrapClass(data, nil)
    \\end
    \\
    \\function Dex.method(desc)
    \\    local data = jsonDecode(getBridge().parseDescriptorJson("method", tostring(desc)))
    \\    return wrapMethod(data, nil)
    \\end
    \\
    \\function Dex.field(desc)
    \\    local data = jsonDecode(getBridge().parseDescriptorJson("field", tostring(desc)))
    \\    return wrapField(data, nil)
    \\end
    \\
    \\-- 默认共享会话快捷方法
    \\function Dex.findClasses(q) return ensureDefaultSession():findClasses(q) end
    \\function Dex.findClass(q) return ensureDefaultSession():findClass(q) end
    \\function Dex.tryFindClass(q) return ensureDefaultSession():tryFindClass(q) end
    \\function Dex.findMethods(q) return ensureDefaultSession():findMethods(q) end
    \\function Dex.findMethod(q) return ensureDefaultSession():findMethod(q) end
    \\function Dex.tryFindMethod(q) return ensureDefaultSession():tryFindMethod(q) end
    \\function Dex.findFields(q) return ensureDefaultSession():findFields(q) end
    \\function Dex.findField(q) return ensureDefaultSession():findField(q) end
    \\function Dex.tryFindField(q) return ensureDefaultSession():tryFindField(q) end
    \\function Dex.batchFindClasses(q) return ensureDefaultSession():batchFindClasses(q) end
    \\function Dex.batchFindMethods(q) return ensureDefaultSession():batchFindMethods(q) end
    \\function Dex.getClass(c) return ensureDefaultSession():getClass(c) end
    \\function Dex.getMethod(m) return ensureDefaultSession():getMethod(m) end
    \\function Dex.getField(f) return ensureDefaultSession():getField(f) end
    \\function Dex.exportDex(outDir, opts)
    \\    if opts ~= nil then
    \\        return Dex.with(opts, function(d) return d:exportDex(outDir) end)
    \\    end
    \\    return ensureDefaultSession():exportDex(outDir)
    \\end
    \\
    \\-- ==================== 动态加载拦截 Dex.hookDynamicLoad ====================
    \\function Dex.hookDynamicLoad(callback_or_opts, maybe_opts)
    \\    local cb, opts
    \\    if type(callback_or_opts) == "function" then
    \\        cb = callback_or_opts
    \\        opts = type(maybe_opts) == "table" and maybe_opts or {}
    \\    elseif type(callback_or_opts) == "table" and maybe_opts == nil then
    \\        opts = callback_or_opts
    \\        cb = type(opts.callback) == "function" and opts.callback or nil
    \\    elseif callback_or_opts == nil then
    \\        opts = type(maybe_opts) == "table" and maybe_opts or {}
    \\    else
    \\        error("Dex.hookDynamicLoad(cb, [opts]) expects callback function or options table")
    \\    end
    \\
    \\    local Java = getJava()
    \\    local Fs = require("Fs")
    \\    local Log = require("Log")
    \\    local Crypto = require("Crypto")
    \\    local dumpDir = type(opts.dumpDir) == "string" and #opts.dumpDir > 0 and opts.dumpDir or nil
    \\    local autoSetCL = (opts.autoSetClassLoader == true)
    \\    local includePathCL = (opts.includePathClassLoader ~= false)
    \\    local includeDexFile = (opts.includeDexFile ~= false)
    \\
    \\    if dumpDir then
    \\        pcall(function() Fs.mkdir(dumpDir, true) end)
    \\    end
    \\
    \\    local seq = 0
    \\    local handles = {}
    \\    local enabled = true
    \\    local unhooked = false
    \\    local reentrant = false
    \\
    \\    local Base64Cls = nil
    \\    local ByteBufferCls = nil
    \\    local function readByteBufferSnapshot(dup)
    \\        if dup == nil then return nil end
    \\        local ok, data = pcall(function()
    \\            if not Base64Cls then Base64Cls = Java.use("android.util.Base64") end
    \\            local savedPos = dup.position()
    \\            local rem = dup.remaining()
    \\            if rem <= 0 then return "" end
    \\            local jbytes = Java.array("byte", rem)
    \\            dup.get(jbytes)
    \\            dup.position(savedPos)
    \\            local b64 = Base64Cls.encodeToString(jbytes, 2) -- Base64.NO_WRAP
    \\            local raw, err = Crypto.base64Decode(b64)
    \\            if not raw then error(err or "base64Decode failed") end
    \\            return raw
    \\        end)
    \\        return ok and data or nil
    \\    end
    \\
    \\    local function snapshotInMemoryBuffers(arg1)
    \\        local snaps = {}
    \\        local sizes = {}
    \\        if arg1 == nil then return snaps, sizes end
    \\        if not ByteBufferCls then ByteBufferCls = Java.tryUse("java.nio.ByteBuffer") end
    \\        if ByteBufferCls and Java.instanceOf(arg1, ByteBufferCls) then
    \\            local ok, dup = pcall(function() return arg1.duplicate() end)
    \\            if ok and dup then
    \\                snaps[1] = dup
    \\                sizes[1] = dup.remaining()
    \\            end
    \\        else
    \\            local okLen, len = pcall(function() return #arg1 end)
    \\            if okLen and type(len) == "number" and len > 0 then
    \\                for i = 0, len - 1 do
    \\                    local bb = arg1[i]
    \\                    if bb ~= nil then
    \\                        local ok, dup = pcall(function() return bb.duplicate() end)
    \\                        if ok and dup then
    \\                            snaps[#snaps + 1] = dup
    \\                            sizes[#sizes + 1] = dup.remaining()
    \\                        end
    \\                    end
    \\                end
    \\            end
    \\        end
    \\        return snaps, sizes
    \\    end
    \\
    \\    local function sanitizeFileName(name)
    \\        return (tostring(name):gsub("[^%w%._%-]", "_"))
    \\    end
    \\
    \\    local function saveInfoTo(info, snaps, targetDirOrFile)
    \\        local written = {}
    \\        if #snaps > 0 then
    \\            local isSingleFile = (#snaps == 1 and targetDirOrFile:sub(-1) ~= "/" and not Fs.isDir(targetDirOrFile))
    \\            if not isSingleFile then
    \\                Fs.mkdir(targetDirOrFile, true)
    \\            end
    \\            for idx, dup in ipairs(snaps) do
    \\                local data = readByteBufferSnapshot(dup)
    \\                if data and #data > 0 then
    \\                    local dest = isSingleFile and targetDirOrFile or string.format("%s/inmem_%d_%d.dex", targetDirOrFile:gsub("/+$", ""), info.seq, idx)
    \\                    if Fs.write(dest, data) then
    \\                        written[#written + 1] = dest
    \\                    end
    \\                end
    \\            end
    \\            return written
    \\        end
    \\
    \\        if type(info.path) == "string" and #info.path > 0 then
    \\            local parts = {}
    \\            for part in info.path:gmatch("[^:]+") do
    \\                if #part > 0 then parts[#parts + 1] = part end
    \\            end
    \\            local isSingleFile = (#parts == 1 and targetDirOrFile:sub(-1) ~= "/" and not Fs.isDir(targetDirOrFile))
    \\            if not isSingleFile then
    \\                Fs.mkdir(targetDirOrFile, true)
    \\            end
    \\            for idx, srcPath in ipairs(parts) do
    \\                local data = Fs.readBytes(srcPath)
    \\                if data and #data > 0 then
    \\                    local base = srcPath:match("([^/]+)$") or string.format("dex_%d.dex", idx)
    \\                    local dest = isSingleFile and targetDirOrFile or string.format("%s/%d_%d_%s", targetDirOrFile:gsub("/+$", ""), info.seq, idx, sanitizeFileName(base))
    \\                    if Fs.write(dest, data) then
    \\                        written[#written + 1] = dest
    \\                    end
    \\                end
    \\            end
    \\        end
    \\        return written
    \\    end
    \\
    \\    local function dispatchEvent(info, snaps)
    \\        if not enabled or unhooked or reentrant then return end
    \\        reentrant = true
    \\        local ok, err = pcall(function()
    \\            if autoSetCL and info.loader ~= nil then
    \\                pcall(function() Java.setClassLoader(info.loader) end)
    \\            end
    \\            if dumpDir then
    \\                info.dumpedPaths = saveInfoTo(info, snaps, dumpDir)
    \\            end
    \\            if cb then
    \\                cb(info)
    \\            else
    \\                Log.i(string.format("[Dex.hookDynamicLoad] #%d kind=%s path=%s buffers=%d dumped=%d",
    \\                    info.seq, tostring(info.kind), tostring(info.path or "<memory>"),
    \\                    info.bufferCount or 0, info.dumpedPaths and #info.dumpedPaths or 0))
    \\            end
    \\        end)
    \\        reentrant = false
    \\        if not ok then
    \\            Log.e("[Dex.hookDynamicLoad] callback error:", tostring(err))
    \\        end
    \\    end
    \\
    \\    local function makeInfo(kind, loader, path, parent, dexFile, snaps, sizes)
    \\        seq = seq + 1
    \\        local info = {
    \\            seq = seq,
    \\            kind = kind,
    \\            loader = loader,
    \\            path = path,
    \\            parent = parent,
    \\            dexFile = dexFile,
    \\            bufferCount = #snaps,
    \\            bufferSizes = sizes,
    \\            dumpedPaths = {},
    \\        }
    \\        function info.readBuffer(idx)
    \\            local i = tonumber(idx) or 1
    \\            return readByteBufferSnapshot(snaps[i])
    \\        end
    \\        function info.saveTo(dest)
    \\            assert(type(dest) == "string" and #dest > 0, "info.saveTo(destDirOrFile) requires a path")
    \\            return saveInfoTo(info, snaps, dest)
    \\        end
    \\        function info.openDex(openOpts)
    \\            local o = {}
    \\            if type(openOpts) == "table" then
    \\                for k, v in pairs(openOpts) do o[k] = v end
    \\            end
    \\            if info.loader ~= nil and o.classLoader == nil and o.loader == nil then
    \\                o.classLoader = info.loader
    \\            elseif #snaps == 1 and o.bytes == nil and o.apk == nil then
    \\                local data = readByteBufferSnapshot(snaps[1])
    \\                if data then o.bytes = data end
    \\            elseif type(info.path) == "string" and o.apk == nil then
    \\                o.apk = info.path
    \\            end
    \\            return Dex.open(o)
    \\        end
    \\        return info
    \\    end
    \\
    \\    local function installCtorHook(clsName, kindBuilder)
    \\        local ok, h = pcall(function()
    \\            local cls = Java.tryUse(clsName)
    \\            if not cls then return nil end
    \\            return cls:constructors():hookAll(function(chain)
    \\                if not enabled or unhooked or reentrant then
    \\                    return chain:proceed()
    \\                end
    \\                local info, snaps = kindBuilder(chain)
    \\                if info ~= nil then
    \\                    dispatchEvent(info, snaps or {})
    \\                end
    \\                return nil
    \\            end)
    \\        end)
    \\        if ok and h then
    \\            handles[#handles + 1] = h
    \\        end
    \\    end
    \\
    \\    installCtorHook("dalvik.system.DexClassLoader", function(chain)
    \\        local path = chain.args[1]
    \\        local parent = chain.args[4]
    \\        chain:proceed()
    \\        return makeInfo("DexClassLoader", chain.this, path and tostring(path) or nil, parent, nil, {}, {}), {}
    \\    end)
    \\
    \\    if includePathCL then
    \\        installCtorHook("dalvik.system.PathClassLoader", function(chain)
    \\            local path = chain.args[1]
    \\            local parent = (chain._argc >= 3) and chain.args[3] or chain.args[2]
    \\            chain:proceed()
    \\            return makeInfo("PathClassLoader", chain.this, path and tostring(path) or nil, parent, nil, {}, {}), {}
    \\        end)
    \\    end
    \\
    \\    installCtorHook("dalvik.system.InMemoryDexClassLoader", function(chain)
    \\        local snaps, sizes = snapshotInMemoryBuffers(chain.args[1])
    \\        local parent = (chain._argc >= 3) and chain.args[3] or chain.args[2]
    \\        chain:proceed()
    \\        return makeInfo("InMemoryDexClassLoader", chain.this, nil, parent, nil, snaps, sizes), snaps
    \\    end)
    \\
    \\    if includeDexFile then
    \\        pcall(function()
    \\            local dfCls = Java.tryUse("dalvik.system.DexFile")
    \\            if not dfCls then return end
    \\            local loadDexM = dfCls:method("loadDex")
    \\            if not loadDexM then return end
    \\            local h = loadDexM:hookAll(function(chain)
    \\                local ret = chain:proceed()
    \\                if enabled and not unhooked and not reentrant then
    \\                    local srcPath = chain.args[1]
    \\                    local info = makeInfo("DexFile", nil, srcPath and tostring(srcPath) or nil, nil, ret, {}, {})
    \\                    dispatchEvent(info, {})
    \\                end
    \\                return ret
    \\            end)
    \\            if h then handles[#handles + 1] = h end
    \\        end)
    \\    end
    \\
    \\    local composite = {}
    \\    function composite:unhook()
    \\        if unhooked then return false end
    \\        unhooked = true
    \\        enabled = false
    \\        local any = false
    \\        for i = 1, #handles do
    \\            local ok, res = pcall(function() return handles[i]:unhook() end)
    \\            if ok and res then any = true end
    \\        end
    \\        return any
    \\    end
    \\    composite.stop = composite.unhook
    \\    function composite:enable(v)
    \\        if v == nil then return enabled and not unhooked end
    \\        if unhooked then return false end
    \\        enabled = not not v
    \\        for i = 1, #handles do
    \\            pcall(function() handles[i]:enable(enabled) end)
    \\        end
    \\        return true
    \\    end
    \\    function composite:isEnabled() return enabled and not unhooked end
    \\    function composite:isUnhooked() return unhooked end
    \\    function composite:count() return #handles end
    \\    return composite
    \\end
    \\
    \\return Dex
;
