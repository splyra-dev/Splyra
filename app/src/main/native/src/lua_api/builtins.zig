//! 全局 Lua 工具函数注入（如 dump）
const lua = @import("../head/luajit.zig");

const LUA_DUMP_SCRIPT =
    \\local function is_identifier(s)
    \\    return type(s) == "string" and s:match("^[%a_][%w_]*$") ~= nil
    \\end
    \\
    \\local function escape_str(s)
    \\    return string.format("%q", s):gsub("\\\n", "\\n")
    \\end
    \\
    \\local function key_rank(k)
    \\    local t = type(k)
    \\    if t == "number" then return 1, k end
    \\    if t == "string" then return 2, k end
    \\    return 3, tostring(k)
    \\end
    \\
    \\local function format_val(v, depth, max_depth, indent_step, seen)
    \\    local t = type(v)
    \\    if t == "nil" then
    \\        return "nil"
    \\    elseif t == "boolean" or t == "number" then
    \\        return tostring(v)
    \\    elseif t == "string" then
    \\        return escape_str(v)
    \\    elseif t ~= "table" then
    \\        return tostring(v)
    \\    end
    \\
    \\    if seen[v] then
    \\        return "<circular>"
    \\    end
    \\    if depth >= max_depth then
    \\        return "{ ... }"
    \\    end
    \\
    \\    seen[v] = true
    \\    local keys = {}
    \\    local is_array = true
    \\    local arr_len = #v
    \\    local count = 0
    \\    for k in pairs(v) do
    \\        count = count + 1
    \\        keys[count] = k
    \\        if type(k) ~= "number" or k < 1 or k > arr_len or k % 1 ~= 0 then
    \\            is_array = false
    \\        end
    \\    end
    \\
    \\    if count == 0 then
    \\        seen[v] = nil
    \\        return "{}"
    \\    end
    \\
    \\    table.sort(keys, function(a, b)
    \\        local ra, va = key_rank(a)
    \\        local rb, vb = key_rank(b)
    \\        if ra ~= rb then return ra < rb end
    \\        return va < vb
    \\    end)
    \\
    \\    if is_array and count == arr_len and count <= 8 then
    \\        local all_scalar = true
    \\        local parts = {}
    \\        for i = 1, count do
    \\            local elem = v[i]
    \\            if type(elem) == "table" then
    \\                all_scalar = false
    \\                break
    \\            end
    \\            parts[i] = format_val(elem, depth + 1, max_depth, indent_step, seen)
    \\        end
    \\        if all_scalar then
    \\            local joined = table.concat(parts, ", ")
    \\            if #joined <= 80 then
    \\                seen[v] = nil
    \\                return "{ " .. joined .. " }"
    \\            end
    \\        end
    \\    end
    \\
    \\    local pad = string.rep(" ", (depth + 1) * indent_step)
    \\    local close_pad = string.rep(" ", depth * indent_step)
    \\    local lines = {}
    \\    for i = 1, count do
    \\        local k = keys[i]
    \\        local val_str = format_val(v[k], depth + 1, max_depth, indent_step, seen)
    \\        if is_array then
    \\            lines[i] = pad .. val_str
    \\        elseif is_identifier(k) then
    \\            lines[i] = pad .. k .. " = " .. val_str
    \\        else
    \\            local k_str = (type(k) == "string") and escape_str(k) or tostring(k)
    \\            lines[i] = pad .. "[" .. k_str .. "] = " .. val_str
    \\        end
    \\    end
    \\
    \\    seen[v] = nil
    \\    return "{\n" .. table.concat(lines, ",\n") .. "\n" .. close_pad .. "}"
    \\end
    \\
    \\function dump(value, opts)
    \\    local max_depth = 6
    \\    local indent_step = 2
    \\    if type(opts) == "number" then
    \\        max_depth = opts
    \\    elseif type(opts) == "table" then
    \\        if type(opts.depth) == "number" then max_depth = opts.depth end
    \\        if type(opts.indent) == "number" then indent_step = opts.indent end
    \\    end
    \\    return format_val(value, 0, max_depth, indent_step, {})
    \\end
    \\
    \\-- ==================== REPL 自动摘要格式化 ====================
    \\function __SPLYRA_REPL_FORMAT(val)
    \\    local t = type(val)
    \\    if t == "userdata" then
    \\        local JavaMod = package.loaded["Java"]
    \\        if type(JavaMod) == "table" and type(JavaMod._bytesPreview) == "function" then
    \\            local ok, kind, total, hex = pcall(JavaMod._bytesPreview, val, 24)
    \\            if ok and kind then
    \\                return string.format("%s  (%s[%d]: %s)", tostring(val), kind, total, hex)
    \\            end
    \\        end
    \\    end
    \\    if t == "table" then
    \\        local mt = getmetatable(val)
    \\        if mt and mt.__tostring then
    \\            return tostring(val)
    \\        end
    \\        local ok, s = pcall(dump, val, { depth = 3 })
    \\        if not ok then return tostring(val) end
    \\        if #s > 2048 then
    \\            return s:sub(1, 2048) .. "\n... [truncated; use dump(v) for full]"
    \\        end
    \\        return s
    \\    end
    \\    return tostring(val)
    \\end
    \\
    \\-- ==================== 全局 Session Registry 与热重载 Soft Reset ====================
    \\local BUILTIN_LOADED = {
    \\    _G = true, string = true, table = true, math = true, io = true, os = true,
    \\    debug = true, coroutine = true, package = true, bit = true, ffi = true,
    \\    jit = true, ["jit.opt"] = true, ["jit.util"] = true,
    \\    Log = true, Sys = true, Native = true, Il2Cpp = true, Java = true,
    \\    Ui = true, Dex = true, Json = true, Crypto = true, Protobuf = true, Fs = true, Bundle = true, Kernel = true,
    \\    Splyra = true,
    \\}
    \\
    \\local LIFECYCLE_GLOBALS = {
    \\    "onNativeInit",
    \\    "onPackageLoaded",
    \\    "onSubPackageLoaded",
    \\    "onPackageReady",
    \\    "onSubPackageReady",
    \\    "onApplicationCreate",
    \\    "onSystemServerStarting",
    \\    "onPageCreate",
    \\    "onPageResume",
    \\    "onPageDestroy",
    \\}
    \\
    \\Splyra = {
    \\    _entries = {},
    \\    _nextId = 0,
    \\    _onResetCbs = {},
    \\    _watchLoadedModules = {},
    \\}
    \\package.loaded["Splyra"] = Splyra
    \\
    \\local function isEntryAlive(e)
    \\    local h = e.handle
    \\    if not h then return false end
    \\    if e.kind == "memory_patch" then
    \\        local ok, applied = pcall(function() return h:isApplied() end)
    \\        return ok and (applied == true)
    \\    end
    \\    if type(h.isUnhooked) == "function" or (getmetatable(h) and type(h.isUnhooked) == "function") then
    \\        local ok, unhooked = pcall(function() return h:isUnhooked() end)
    \\        if ok and unhooked == true then return false end
    \\    end
    \\    return true
    \\end
    \\
    \\function Splyra._register(kind, handle, target)
    \\    if handle == nil then return end
    \\    Splyra._nextId = Splyra._nextId + 1
    \\    Splyra._entries[#Splyra._entries + 1] = {
    \\        id = Splyra._nextId,
    \\        kind = tostring(kind or "hook"),
    \\        handle = handle,
    \\        target = tostring(target or "?"),
    \\    }
    \\end
    \\
    \\function Splyra.onReset(fn)
    \\    assert(type(fn) == "function", "Splyra.onReset(fn) requires a function")
    \\    Splyra._onResetCbs[#Splyra._onResetCbs + 1] = fn
    \\end
    \\
    \\function Splyra.hooks()
    \\    local active, out = {}, {}
    \\    for i = 1, #Splyra._entries do
    \\        local e = Splyra._entries[i]
    \\        if isEntryAlive(e) then
    \\            active[#active + 1] = e
    \\            local enabled = true
    \\            if e.kind == "memory_patch" then
    \\                enabled = true
    \\            elseif e.handle.isEnabled then
    \\                local ok, en = pcall(function() return e.handle:isEnabled() end)
    \\                if ok then enabled = not not en end
    \\            end
    \\            out[#out + 1] = {
    \\                id = e.id,
    \\                kind = e.kind,
    \\                target = e.target,
    \\                enabled = enabled,
    \\            }
    \\        end
    \\    end
    \\    Splyra._entries = active
    \\    return out
    \\end
    \\
    \\function Splyra._formatHooks()
    \\    local list = Splyra.hooks()
    \\    if #list == 0 then
    \\        return "(no active hooks or patches)"
    \\    end
    \\    local lines = { string.format("Active session entries (%d):", #list) }
    \\    for _, it in ipairs(list) do
    \\        lines[#lines + 1] = string.format("  #%d  [%-16s]  %-8s  %s",
    \\            it.id, it.kind, it.enabled and "ENABLED" or "DISABLED", it.target)
    \\    end
    \\    return table.concat(lines, "\n")
    \\end
    \\
    \\function Splyra.unhookAll()
    \\    local n = 0
    \\    for i = #Splyra._entries, 1, -1 do
    \\        local e = Splyra._entries[i]
    \\        if e.kind ~= "memory_patch" and e.handle and e.handle.unhook then
    \\            local ok, res = pcall(function() return e.handle:unhook() end)
    \\            if ok and res ~= false then n = n + 1 end
    \\        end
    \\    end
    \\    local kept = {}
    \\    for i = 1, #Splyra._entries do
    \\        local e = Splyra._entries[i]
    \\        if e.kind == "memory_patch" and isEntryAlive(e) then
    \\            kept[#kept + 1] = e
    \\        end
    \\    end
    \\    Splyra._entries = kept
    \\    return n
    \\end
    \\
    \\function Splyra.reset()
    \\    local cbs = Splyra._onResetCbs
    \\    Splyra._onResetCbs = {}
    \\    for i = #cbs, 1, -1 do
    \\        pcall(cbs[i])
    \\    end
    \\
    \\    local nHooks, nPatches, nOverlays, nOnLoads = 0, 0, 0, 0
    \\    local okSys, SysMod = pcall(require, "Sys")
    \\    if okSys and SysMod and SysMod._cancelAllAsync then
    \\        pcall(SysMod._cancelAllAsync)
    \\    end
    \\
    \\    local okNat, NatMod = pcall(require, "Native")
    \\    if okNat and NatMod and NatMod._clearOnLoad then
    \\        local okClr, cnt = pcall(NatMod._clearOnLoad)
    \\        if okClr then nOnLoads = tonumber(cnt) or 0 end
    \\    end
    \\
    \\    if type(Splyra._runPluginResets) == "function" then
    \\        pcall(Splyra._runPluginResets)
    \\    end
    \\
    \\    for i = #Splyra._entries, 1, -1 do
    \\        local e = Splyra._entries[i]
    \\        local h = e.handle
    \\        if h then
    \\            if e.kind == "memory_patch" and h.restore then
    \\                local ok, r = pcall(function() return h:restore() end)
    \\                if ok and r ~= false then nPatches = nPatches + 1 end
    \\            elseif h.unhook then
    \\                local ok, r = pcall(function() return h:unhook() end)
    \\                if ok and r ~= false then nHooks = nHooks + 1 end
    \\            end
    \\        end
    \\    end
    \\    Splyra._entries = {}
    \\
    \\    if package.loaded["Ui"] then
    \\        local UiMod = package.loaded["Ui"]
    \\        if UiMod and UiMod.closeAll then
    \\            local okUi, cnt = pcall(UiMod.closeAll)
    \\            if okUi and type(cnt) == "number" then nOverlays = cnt end
    \\        end
    \\    end
    \\
    \\    local nativePlugins = type(Splyra._nativePluginMods) == "table" and Splyra._nativePluginMods or {}
    \\    for k in pairs(package.loaded) do
    \\        if not BUILTIN_LOADED[k] and not nativePlugins[k] then
    \\            package.loaded[k] = nil
    \\        end
    \\    end
    \\    for k in pairs(Splyra._watchLoadedModules) do
    \\        if not BUILTIN_LOADED[k] then
    \\            package.preload[k] = nil
    \\        end
    \\    end
    \\    Splyra._watchLoadedModules = {}
    \\
    \\    for _, gname in ipairs(LIFECYCLE_GLOBALS) do
    \\        _G[gname] = nil
    \\    end
    \\
    \\    return {
    \\        hooks = nHooks,
    \\        patches = nPatches,
    \\        overlays = nOverlays,
    \\        onLoads = nOnLoads,
    \\    }
    \\end
    \\
    \\local function dispatchReloadLifecycles()
    \\    if type(_G.onNativeInit) == "function" then
    \\        _G.onNativeInit()
    \\    end
    \\    local okJava, JavaMod = pcall(require, "Java")
    \\    if okJava and JavaMod and JavaMod.isReady and JavaMod.isReady() then
    \\        local SysMod = require("Sys")
    \\        local cl = JavaMod.classLoader()
    \\        local param = {
    \\            packageName = SysMod.packageName(),
    \\            isFirstPackage = true,
    \\            classLoader = cl,
    \\            defaultClassLoader = cl,
    \\        }
    \\        if type(_G.onPackageReady) == "function" then
    \\            _G.onPackageReady(param)
    \\        end
    \\        if type(_G.onApplicationCreate) == "function" then
    \\            local app = JavaMod.application()
    \\            if app ~= nil then
    \\                _G.onApplicationCreate(app)
    \\            end
    \\        end
    \\    end
    \\end
    \\
    \\function Splyra.reloadScript(code, chunkName)
    \\    assert(type(code) == "string", "Splyra.reloadScript expects string source")
    \\    local r = Splyra.reset()
    \\    local fn, loadErr = loadstring(code, "@" .. tostring(chunkName or "watch.lua"))
    \\    if not fn then error(loadErr, 0) end
    \\    fn()
    \\    dispatchReloadLifecycles()
    \\    return r
    \\end
    \\
    \\local function registerWatchModule(relPath, code)
    \\    local norm = tostring(relPath):gsub("\\", "/")
    \\    local function addMod(modName)
    \\        if not modName or #modName == 0 or BUILTIN_LOADED[modName] then return end
    \\        Splyra._watchLoadedModules[modName] = true
    \\        package.preload[modName] = function()
    \\            local fn, err = loadstring(code, "@" .. norm)
    \\            if not fn then error(err, 2) end
    \\            return fn()
    \\        end
    \\    end
    \\    local base = norm:gsub("%.lua$", "")
    \\    addMod(base:gsub("/", "."))
    \\    if base:sub(1, 4) == "src/" then
    \\        local sub = base:sub(5)
    \\        addMod(sub:gsub("/", "."))
    \\        if sub:sub(-5) == "/init" then
    \\            addMod(sub:sub(1, -6):gsub("/", "."))
    \\        end
    \\    end
    \\    if base:sub(-5) == "/init" then
    \\        addMod(base:sub(1, -6):gsub("/", "."))
    \\    end
    \\end
    \\
    \\function Splyra.reloadProject(filesTbl, entryName)
    \\    assert(type(filesTbl) == "table", "Splyra.reloadProject expects files table")
    \\    local r = Splyra.reset()
    \\    local entry = tostring(entryName or "src/main.lua"):gsub("\\", "/")
    \\    local entryCode = filesTbl[entry]
    \\    assert(type(entryCode) == "string", "entry script missing in reloadProject: " .. entry)
    \\    for relPath, code in pairs(filesTbl) do
    \\        if tostring(relPath):gsub("\\", "/") ~= entry then
    \\            registerWatchModule(relPath, code)
    \\        end
    \\    end
    \\    local fn, loadErr = loadstring(entryCode, "@" .. entry)
    \\    if not fn then error(loadErr, 0) end
    \\    fn()
    \\    dispatchReloadLifecycles()
    \\    return r
    \\end
;

/// 在全局 Lua 环境中注入 dump(value, [opts_or_depth])
pub fn register(L: ?*lua.lua_State) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    if (lua.luaL_loadbuffer(L, LUA_DUMP_SCRIPT.ptr, LUA_DUMP_SCRIPT.len, "@splyra/dump.lua") == lua.LUA_OK) {
        _ = lua.lua_pcall(L, 0, 0, 0);
    }
}
