//! require("Ui") 模块：零权限悬浮球/折叠面板 DSL + 响应式状态 + 逆向专用组件 + 双击音量键急救重载
const std = @import("std");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");
const repl_eval = @import("../repl/eval.zig");
const helpers = @import("helpers.zig");

const TAG: [*:0]const u8 = "Splyra";

/// 注册 require("Ui") 模块
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Ui", luaopen_ui);
}

fn l_recent_logs(L: ?*lua.lua_State) callconv(.c) c_int {
    var since_seq: u64 = 0;
    if (lua.lua_gettop(L) >= 1 and !lua.lua_isnil(L, 1)) {
        const raw = lua.luaL_checknumber(L, 1);
        if (raw > 0) since_seq = @intFromFloat(raw);
    }

    const alloc = std.heap.page_allocator;
    const batch = log.copyRingSince(alloc, since_seq);
    defer if (batch.packed_bytes.len > 0) alloc.free(batch.packed_bytes);

    lua.lua_newtable(L);
    var idx: c_int = 1;
    var pos: usize = 0;
    while (pos + 2 <= batch.packed_bytes.len) {
        const line_len = std.mem.readInt(u16, batch.packed_bytes[pos .. pos + 2][0..2], .little);
        pos += 2;
        if (pos + line_len > batch.packed_bytes.len) break;
        const line = batch.packed_bytes[pos .. pos + line_len];
        pos += line_len;
        lua.lua_pushlstring(L, line.ptr, line.len);
        lua.lua_rawseti(L, -2, idx);
        idx += 1;
    }

    lua.lua_pushnumber(L, @floatFromInt(batch.latest_seq));
    return 2;
}

fn l_clear_logs(L: ?*lua.lua_State) callconv(.c) c_int {
    _ = L;
    log.clearRing();
    return 0;
}

fn l_eval(L: ?*lua.lua_State) callconv(.c) c_int {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const code: []const u8 = if (ptr != null) ptr[0..len] else "";

    const alloc = std.heap.page_allocator;
    const res = repl_eval.evalLuaCode(L, alloc, code);
    defer if (res.output.len > 0) alloc.free(res.output);

    lua.lua_pushboolean(L, if (res.status == 0) 1 else 0);
    lua.lua_pushlstring(L, res.output.ptr, res.output.len);
    return 2;
}

pub fn luaopen_ui(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 32);
    const mod_idx = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "_recentLogs", .func = l_recent_logs },
        .{ .name = "_clearLogs", .func = l_clear_logs },
        .{ .name = "_eval", .func = l_eval },
    };
    for (funcs) |entry| {
        lua.lua_pushcfunction(L, entry.func);
        lua.lua_setfield(L, mod_idx, entry.name);
    }

    if (lua.luaL_loadbuffer(L, LUA_UI_SCRIPT.ptr, LUA_UI_SCRIPT.len, "splyra/ui.lua") != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "load error";
        log.e(TAG, "splyra/ui.lua load failed: {s}", .{emsg});
        return lua.lua_error(L);
    }
    lua.lua_pushvalue(L, mod_idx);
    if (lua.lua_pcall(L, 1, 0, 0) != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "init error";
        log.e(TAG, "splyra/ui.lua init failed: {s}", .{emsg});
        return lua.lua_error(L);
    }

    return 1;
}

const LUA_UI_SCRIPT =
    \\local Ui = ...
    \\local Log = require("Log")
    \\local Sys = require("Sys")
    \\
    \\local cachedBridge = nil
    \\local function getBridge()
    \\    if Ui._bridgeOverride then return Ui._bridgeOverride end
    \\    if cachedBridge then return cachedBridge end
    \\    local Java = require("Java")
    \\    cachedBridge = Java.use("com.kulipai.splyra.bridge.ui.UiBridge")
    \\    return cachedBridge
    \\end
    \\
    \\-- ==================== 响应式状态 Ui.state ====================
    \\
    \\local StateMT = {}
    \\StateMT.__index = StateMT
    \\
    \\local function isState(v)
    \\    return type(v) == "table" and getmetatable(v) == StateMT
    \\end
    \\
    \\local function encodePref(v)
    \\    local t = type(v)
    \\    if t == "boolean" then
    \\        return v and "b:1" or "b:0"
    \\    elseif t == "number" then
    \\        return "n:" .. tostring(v)
    \\    elseif t == "string" then
    \\        return "s:" .. v
    \\    end
    \\    return nil
    \\end
    \\
    \\local function decodePref(raw, fallback)
    \\    if type(raw) ~= "string" then return fallback end
    \\    local tag = raw:sub(1, 2)
    \\    local body = raw:sub(3)
    \\    if tag == "b:" then
    \\        return body == "1"
    \\    elseif tag == "n:" then
    \\        local num = tonumber(body)
    \\        return num ~= nil and num or fallback
    \\    elseif tag == "s:" then
    \\        return body
    \\    end
    \\    return fallback
    \\end
    \\
    \\function Ui.state(defaultVal, persistKey)
    \\    local initVal = defaultVal
    \\    if type(persistKey) == "string" and #persistKey > 0 then
    \\        local ok, bridge = pcall(getBridge)
    \\        if ok and bridge and bridge.loadPref then
    \\            local okLoad, raw = pcall(function() return bridge.loadPref(persistKey) end)
    \\            if okLoad and raw ~= nil then
    \\                initVal = decodePref(raw, defaultVal)
    \\            end
    \\        end
    \\    end
    \\    local st = setmetatable({
    \\        _val = initVal,
    \\        _key = persistKey,
    \\        _watchers = {},
    \\    }, StateMT)
    \\    return st
    \\end
    \\
    \\function StateMT:get()
    \\    return self._val
    \\end
    \\
    \\function StateMT:__call(newVal)
    \\    if newVal ~= nil then
    \\        self:set(newVal)
    \\    end
    \\    return self._val
    \\end
    \\
    \\function StateMT:set(newVal)
    \\    local oldVal = self._val
    \\    if oldVal == newVal then return self end
    \\    self._val = newVal
    \\    if type(self._key) == "string" and #self._key > 0 then
    \\        local encoded = encodePref(newVal)
    \\        if encoded ~= nil then
    \\            local ok, bridge = pcall(getBridge)
    \\            if ok and bridge and bridge.savePref then
    \\                pcall(function() bridge.savePref(self._key, encoded) end)
    \\            end
    \\        end
    \\    end
    \\    local snapshot = {}
    \\    for i = 1, #self._watchers do snapshot[i] = self._watchers[i] end
    \\    for i = 1, #snapshot do
    \\        local ok, err = pcall(snapshot[i], newVal, oldVal)
    \\        if not ok then
    \\            Log.e("[Ui.state] watcher error:", tostring(err))
    \\        end
    \\    end
    \\    return self
    \\end
    \\
    \\function StateMT:toggle()
    \\    return self:set(not self._val)
    \\end
    \\
    \\function StateMT:watch(fn)
    \\    if type(fn) ~= "function" then return function() end end
    \\    self._watchers[#self._watchers + 1] = fn
    \\    return function()
    \\        for i = #self._watchers, 1, -1 do
    \\            if self._watchers[i] == fn then
    \\                table.remove(self._watchers, i)
    \\                break
    \\            end
    \\        end
    \\    end
    \\end
    \\
    \\function StateMT:map(transformFn)
    \\    local derived = Ui.state(transformFn(self._val))
    \\    self:watch(function(nv)
    \\        derived:set(transformFn(nv))
    \\    end)
    \\    return derived
    \\end
    \\
    \\-- ==================== 作用域容器栈 ====================
    \\
    \\local parentStack = {}
    \\local currentOverlay = nil
    \\local activeOverlays = {}
    \\local autoOverlaySeq = 0
    \\
    \\local function currentParent()
    \\    return parentStack[#parentStack]
    \\end
    \\
    \\local function pushParent(p)
    \\    parentStack[#parentStack + 1] = p
    \\end
    \\
    \\local function popParent()
    \\    parentStack[#parentStack] = nil
    \\end
    \\
    \\local function withParent(p, fn)
    \\    if type(fn) ~= "function" then return end
    \\    pushParent(p)
    \\    local ok, err = xpcall(fn, debug.traceback)
    \\    popParent()
    \\    if not ok then
    \\        Log.e("[Ui] builder error:", tostring(err))
    \\    end
    \\end
    \\
    \\local function attachToScope(v)
    \\    local parent = currentParent()
    \\    if parent ~= nil then
    \\        getBridge().addView(parent, v)
    \\    end
    \\end
    \\
    \\-- ==================== Widget 链式修饰器 ====================
    \\
    \\local WidgetMT = {}
    \\WidgetMT.__index = WidgetMT
    \\
    \\local function wrapWidget(javaView)
    \\    return setmetatable({ _view = javaView }, WidgetMT)
    \\end
    \\
    \\function WidgetMT:view()
    \\    return self._view
    \\end
    \\
    \\function WidgetMT:padding(a, b, c, d)
    \\    local l, t, r, bt
    \\    if b == nil then
    \\        l, t, r, bt = a, a, a, a
    \\    elseif c == nil then
    \\        l, r, t, bt = a, a, b, b
    \\    else
    \\        l, t, r, bt = a, b, c, d or b
    \\    end
    \\    getBridge().applyPadding(self._view, l, t, r, bt)
    \\    return self
    \\end
    \\
    \\function WidgetMT:margin(a, b, c, d)
    \\    local l, t, r, bt
    \\    if b == nil then
    \\        l, t, r, bt = a, a, a, a
    \\    elseif c == nil then
    \\        l, r, t, bt = a, a, b, b
    \\    else
    \\        l, t, r, bt = a, b, c, d or b
    \\    end
    \\    getBridge().applyMargin(self._view, l, t, r, bt)
    \\    return self
    \\end
    \\
    \\function WidgetMT:size(w, h)
    \\    getBridge().applySize(self._view, w or -2, h or -2)
    \\    return self
    \\end
    \\
    \\function WidgetMT:width(w)
    \\    getBridge().applySize(self._view, w, -999)
    \\    return self
    \\end
    \\
    \\function WidgetMT:height(h)
    \\    getBridge().applySize(self._view, -999, h)
    \\    return self
    \\end
    \\
    \\function WidgetMT:fillWidth()
    \\    getBridge().applySize(self._view, -1, -999)
    \\    return self
    \\end
    \\
    \\function WidgetMT:fillHeight()
    \\    getBridge().applySize(self._view, -999, -1)
    \\    return self
    \\end
    \\
    \\function WidgetMT:weight(w)
    \\    getBridge().applyWeight(self._view, w or 1)
    \\    return self
    \\end
    \\
    \\function WidgetMT:spacing(dpVal)
    \\    getBridge().applySpacing(self._view, dpVal or 6)
    \\    return self
    \\end
    \\
    \\function WidgetMT:bg(colorHex, radiusDp, borderW, borderHex)
    \\    getBridge().applyBg(self._view, colorHex or "#00000000", radiusDp or 0, borderW or 0, borderHex)
    \\    return self
    \\end
    \\
    \\function WidgetMT:border(widthDp, colorHex, radiusDp)
    \\    getBridge().applyBg(self._view, "#00000000", radiusDp or 8, widthDp or 1, colorHex or "#44FFFFFF")
    \\    return self
    \\end
    \\
    \\function WidgetMT:color(colorHex)
    \\    getBridge().applyTextColor(self._view, colorHex)
    \\    return self
    \\end
    \\
    \\function WidgetMT:textSize(sp)
    \\    getBridge().applyTextSize(self._view, sp)
    \\    return self
    \\end
    \\
    \\function WidgetMT:bold(isBold)
    \\    getBridge().applyBold(self._view, isBold == nil and true or not not isBold)
    \\    return self
    \\end
    \\
    \\function WidgetMT:gravity(g)
    \\    getBridge().applyGravity(self._view, g)
    \\    return self
    \\end
    \\
    \\function WidgetMT:alpha(valOrState)
    \\    local bridge = getBridge()
    \\    local v = self._view
    \\    if isState(valOrState) then
    \\        bridge.applyAlpha(v, tonumber(valOrState:get()) or 1)
    \\        valOrState:watch(function(nv) bridge.applyAlpha(v, tonumber(nv) or 1) end)
    \\    else
    \\        bridge.applyAlpha(v, tonumber(valOrState) or 1)
    \\    end
    \\    return self
    \\end
    \\
    \\function WidgetMT:visible(boolOrState)
    \\    local bridge = getBridge()
    \\    local v = self._view
    \\    if isState(boolOrState) then
    \\        bridge.applyVisible(v, not not boolOrState:get())
    \\        boolOrState:watch(function(nv) bridge.applyVisible(v, not not nv) end)
    \\    else
    \\        bridge.applyVisible(v, not not boolOrState)
    \\    end
    \\    return self
    \\end
    \\
    \\function WidgetMT:enabled(boolOrState)
    \\    local bridge = getBridge()
    \\    local v = self._view
    \\    if isState(boolOrState) then
    \\        bridge.applyEnabled(v, not not boolOrState:get())
    \\        boolOrState:watch(function(nv) bridge.applyEnabled(v, not not nv) end)
    \\    else
    \\        bridge.applyEnabled(v, not not boolOrState)
    \\    end
    \\    return self
    \\end
    \\
    \\function WidgetMT:onClick(fn)
    \\    if type(fn) == "function" then
    \\        getBridge().applyOnClick(self._view, fn)
    \\    end
    \\    return self
    \\end
    \\
    \\function WidgetMT:text(newText)
    \\    local bridge = getBridge()
    \\    if newText == nil then
    \\        return bridge.getInputText(self._view)
    \\    end
    \\    bridge.updateText(self._view, tostring(newText))
    \\    return self
    \\end
    \\
    \\-- ==================== 布局与基础控件 ====================
    \\
    \\function Ui.Column(fn)
    \\    local v = getBridge().createColumn(currentOverlay)
    \\    attachToScope(v)
    \\    withParent(v, fn)
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Row(fn)
    \\    local v = getBridge().createRow(currentOverlay)
    \\    attachToScope(v)
    \\    withParent(v, fn)
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Scroll(fn)
    \\    local bridge = getBridge()
    \\    local scroll = bridge.createScroll(currentOverlay)
    \\    local inner = bridge.createColumn(currentOverlay)
    \\    bridge.addView(scroll, inner)
    \\    attachToScope(scroll)
    \\    withParent(inner, fn)
    \\    return wrapWidget(scroll)
    \\end
    \\
    \\function Ui.Card(fn)
    \\    local v = getBridge().createCard(currentOverlay)
    \\    attachToScope(v)
    \\    withParent(v, fn)
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Tab(title, fn)
    \\    if currentOverlay == nil then
    \\        error("Ui.Tab() must be called inside Ui.Overlay()")
    \\    end
    \\    local tabBody = getBridge().addOverlayTab(currentOverlay, tostring(title or "Tab"))
    \\    withParent(tabBody, fn)
    \\    return wrapWidget(tabBody)
    \\end
    \\
    \\function Ui.When(condOrState, fn)
    \\    local bridge = getBridge()
    \\    local slot = bridge.createSlot(currentOverlay)
    \\    attachToScope(slot)
    \\    local capturedOverlay = currentOverlay
    \\    local function render(cond)
    \\        bridge.clearViews(slot)
    \\        if cond then
    \\            local prevOv = currentOverlay
    \\            currentOverlay = capturedOverlay
    \\            withParent(slot, fn)
    \\            currentOverlay = prevOv
    \\        end
    \\    end
    \\    if isState(condOrState) then
    \\        render(not not condOrState:get())
    \\        condOrState:watch(function(nv)
    \\            render(not not nv)
    \\        end)
    \\    else
    \\        render(not not condOrState)
    \\    end
    \\    return wrapWidget(slot)
    \\end
    \\
    \\function Ui.Text(textOrState)
    \\    local bridge = getBridge()
    \\    local initText = isState(textOrState) and tostring(textOrState:get() or "") or tostring(textOrState or "")
    \\    local v = bridge.createText(currentOverlay, initText)
    \\    attachToScope(v)
    \\    if isState(textOrState) then
    \\        textOrState:watch(function(nv)
    \\            bridge.updateText(v, tostring(nv or ""))
    \\        end)
    \\    end
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Button(textOrState, onClick)
    \\    local bridge = getBridge()
    \\    local initText = isState(textOrState) and tostring(textOrState:get() or "") or tostring(textOrState or "")
    \\    local v = bridge.createButton(currentOverlay, initText, onClick)
    \\    attachToScope(v)
    \\    if isState(textOrState) then
    \\        textOrState:watch(function(nv)
    \\            bridge.updateText(v, tostring(nv or ""))
    \\        end)
    \\    end
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Switch(title, stateOrBool, onChange)
    \\    local bridge = getBridge()
    \\    local st = isState(stateOrBool) and stateOrBool or nil
    \\    local initVal
    \\    if st then initVal = not not st:get() else initVal = not not stateOrBool end
    \\    local v
    \\    local cb = function(checked)
    \\        if st then st:set(not not checked) end
    \\        if type(onChange) == "function" then onChange(not not checked) end
    \\    end
    \\    v = bridge.createSwitch(currentOverlay, tostring(title or ""), initVal, cb)
    \\    attachToScope(v)
    \\    if st then
    \\        st:watch(function(nv)
    \\            bridge.updateSwitch(v, not not nv)
    \\        end)
    \\    end
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Slider(title, stateOrNum, minVal, maxVal, stepOrCb, maybeCb)
    \\    local bridge = getBridge()
    \\    local st = isState(stateOrNum) and stateOrNum or nil
    \\    local initVal = st and (tonumber(st:get()) or minVal or 0) or (tonumber(stateOrNum) or minVal or 0)
    \\    local stepVal = 1
    \\    local onChange = nil
    \\    if type(stepOrCb) == "function" then
    \\        onChange = stepOrCb
    \\    elseif type(stepOrCb) == "number" then
    \\        stepVal = stepOrCb
    \\        onChange = maybeCb
    \\    end
    \\    local v
    \\    local cb = function(val)
    \\        if st then st:set(val) end
    \\        if type(onChange) == "function" then onChange(val) end
    \\    end
    \\    v = bridge.createSlider(
    \\        currentOverlay,
    \\        tostring(title or ""),
    \\        initVal,
    \\        tonumber(minVal) or 0,
    \\        tonumber(maxVal) or 100,
    \\        stepVal,
    \\        cb
    \\    )
    \\    attachToScope(v)
    \\    if st then
    \\        st:watch(function(nv)
    \\            bridge.updateSlider(v, tonumber(nv) or minVal or 0)
    \\        end)
    \\    end
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Input(hint, stateOrInit, onChange)
    \\    local bridge = getBridge()
    \\    local st = isState(stateOrInit) and stateOrInit or nil
    \\    local initText = st and tostring(st:get() or "") or (type(stateOrInit) == "string" and stateOrInit or "")
    \\    if type(stateOrInit) == "function" and onChange == nil then
    \\        onChange = stateOrInit
    \\        initText = ""
    \\    end
    \\    local v
    \\    local cb = function(txt)
    \\        if st then st:set(txt) end
    \\        if type(onChange) == "function" then onChange(txt) end
    \\    end
    \\    v = bridge.createInput(currentOverlay, tostring(hint or ""), initText, cb)
    \\    attachToScope(v)
    \\    if st then
    \\        st:watch(function(nv)
    \\            bridge.updateText(v, tostring(nv or ""))
    \\        end)
    \\    end
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Divider()
    \\    local v = getBridge().createDivider(currentOverlay)
    \\    attachToScope(v)
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.Spacer(sizeDp)
    \\    local v = getBridge().createSpacer(currentOverlay, tonumber(sizeDp) or 8)
    \\    attachToScope(v)
    \\    return wrapWidget(v)
    \\end
    \\
    \\function Ui.View(javaView)
    \\    if javaView ~= nil then
    \\        attachToScope(javaView)
    \\    end
    \\    return wrapWidget(javaView)
    \\end
    \\
    \\-- ==================== 逆向专用高阶组件 ====================
    \\
    \\function Ui.HookSwitch(title, target, persistKey)
    \\    local initialOn = false
    \\    if type(target) == "table" or type(target) == "userdata" then
    \\        if type(target.isEnabled) == "function" then
    \\            local ok, res = pcall(function() return target:isEnabled() end)
    \\            if ok then initialOn = not not res end
    \\        elseif type(target.isApplied) == "function" then
    \\            local ok, res = pcall(function() return target:isApplied() end)
    \\            if ok then initialOn = not not res end
    \\        end
    \\    end
    \\    local st = Ui.state(initialOn, persistKey)
    \\    local function applyTarget(enabled)
    \\        if target == nil then return end
    \\        local ok, err = pcall(function()
    \\            if type(target) == "function" then
    \\                target(enabled)
    \\            elseif type(target) == "table" or type(target) == "userdata" then
    \\                if target.modify and target.restore then
    \\                    if enabled then target:modify() else target:restore() end
    \\                elseif target.enable and type(target.enable) == "function" and target.disable == nil then
    \\                    -- 统一 HookHandle (Native / Java / Il2Cpp): enable(bool)
    \\                    target:enable(enabled)
    \\                elseif target.enable and target.disable then
    \\                    if enabled then target.enable() else target.disable() end
    \\                elseif target.on and target.off then
    \\                    if enabled then target.on() else target.off() end
    \\                end
    \\            end
    \\        end)
    \\        if not ok then
    \\            Log.e("[Ui.HookSwitch]", tostring(title), "failed:", tostring(err))
    \\        end
    \\    end
    \\    if st:get() ~= initialOn then
    \\        applyTarget(st:get())
    \\    end
    \\    local w = Ui.Switch(title, st, function(checked)
    \\        applyTarget(checked)
    \\    end)
    \\    return w, st
    \\end
    \\
    \\function Ui.ValueRow(title, getter, setter, opts)
    \\    opts = opts or {}
    \\    local valState = Ui.state("")
    \\    local lockState = Ui.state(false)
    \\    local lockedRaw = nil
    \\
    \\    local function readNow()
    \\        if type(getter) ~= "function" then return end
    \\        local ok, res = pcall(getter)
    \\        if ok and res ~= nil then
    \\            valState:set(tostring(res))
    \\        end
    \\    end
    \\
    \\    local function parseVal(raw)
    \\        if opts.type == "string" then return tostring(raw) end
    \\        local n = tonumber(raw)
    \\        if n ~= nil then return n end
    \\        return raw
    \\    end
    \\
    \\    local function writeNow()
    \\        if type(setter) ~= "function" then return end
    \\        local parsed = parseVal(valState:get())
    \\        lockedRaw = parsed
    \\        local ok, err = pcall(setter, parsed)
    \\        if not ok then
    \\            Log.e("[Ui.ValueRow]", tostring(title), "write error:", tostring(err))
    \\        end
    \\    end
    \\
    \\    readNow()
    \\    local ov = currentOverlay
    \\    local card = Ui.Card(function()
    \\        Ui.Row(function()
    \\            Ui.Text(title):bold():weight(1)
    \\            if type(getter) == "function" then
    \\                Ui.Button("读", readNow):padding(8, 3):textSize(11)
    \\            end
    \\            if type(setter) == "function" then
    \\                Ui.Spacer(4)
    \\                Ui.Button("写", writeNow):padding(8, 3):textSize(11)
    \\            end
    \\        end)
    \\        Ui.Spacer(4)
    \\        Ui.Row(function()
    \\            Ui.Input(opts.hint or "输入数值", valState):weight(1)
    \\        end)
    \\        if opts.lockable ~= false and type(setter) == "function" then
    \\            Ui.Switch("锁定数值", lockState, function(on)
    \\                if on then lockedRaw = parseVal(valState:get()) end
    \\            end)
    \\        end
    \\    end)
    \\
    \\    if opts.lockable ~= false and type(setter) == "function" then
    \\        getBridge().scheduleWhileAttached(ov, card:view(), opts.interval or 300, function()
    \\            if lockState:get() and lockedRaw ~= nil then
    \\                pcall(setter, lockedRaw)
    \\            end
    \\        end)
    \\    end
    \\    return card, valState, lockState
    \\end
    \\
    \\function Ui.LogView(opts)
    \\    opts = opts or {}
    \\    local maxLines = opts.maxLines or 120
    \\    local intervalMs = opts.interval or 400
    \\    local filterState = Ui.state("")
    \\    local lines = {}
    \\    local lastSeq = 0
    \\    local logTextWidget = nil
    \\
    \\    local function renderLines()
    \\        if not logTextWidget then return end
    \\        local kw = (filterState:get() or ""):lower()
    \\        local out = {}
    \\        for i = 1, #lines do
    \\            local ln = lines[i]
    \\            if kw == "" or ln:lower():find(kw, 1, true) then
    \\                out[#out + 1] = ln
    \\            end
    \\        end
    \\        logTextWidget:text(#out > 0 and table.concat(out, "\n") or "(暂无日志)")
    \\    end
    \\
    \\    local function pollLogs()
    \\        local batch, seq = Ui._recentLogs(lastSeq)
    \\        if seq ~= lastSeq then
    \\            lastSeq = seq
    \\            for i = 1, #batch do
    \\                lines[#lines + 1] = batch[i]
    \\            end
    \\            while #lines > maxLines do
    \\                table.remove(lines, 1)
    \\            end
    \\            renderLines()
    \\        end
    \\    end
    \\
    \\    filterState:watch(function() renderLines() end)
    \\
    \\    local ov = currentOverlay
    \\    local box = Ui.Column(function()
    \\        Ui.Row(function()
    \\            Ui.Input("过滤关键字...", filterState):weight(1)
    \\            Ui.Spacer(4)
    \\            Ui.Button("清屏", function()
    \\                Ui._clearLogs()
    \\                lines = {}
    \\                renderLines()
    \\            end):padding(8, 5):textSize(11)
    \\            Ui.Spacer(4)
    \\            Ui.Button("复制", function()
    \\                if Ui.copy(table.concat(lines, "\n")) then
    \\                    Ui.toast("已复制 " .. tostring(#lines) .. " 条日志")
    \\                end
    \\            end):padding(8, 5):textSize(11)
    \\        end)
    \\        Ui.Spacer(6)
    \\        Ui.Scroll(function()
    \\            logTextWidget = Ui.Text("(加载日志中...)"):textSize(11):padding(6)
    \\        end):height(opts.height or 190):bg("#22000000", 8, 1, "#18FFFFFF")
    \\    end)
    \\
    \\    pollLogs()
    \\    getBridge().scheduleWhileAttached(ov, box:view(), intervalMs, pollLogs)
    \\    return box
    \\end
    \\
    \\function Ui.ReplBox(opts)
    \\    opts = opts or {}
    \\    local codeState = Ui.state(opts.initial or "")
    \\    local outState = Ui.state("(输入 Lua 表达式或语句并点击运行)")
    \\    local function runCode()
    \\        local src = codeState:get() or ""
    \\        if #src == 0 then return end
    \\        local ok, output = Ui._eval(src)
    \\        if ok then
    \\            outState:set((#output > 0) and output or "(ok)")
    \\        else
    \\            outState:set("[ERR] " .. tostring(output))
    \\        end
    \\    end
    \\    return Ui.Column(function()
    \\        Ui.Input(opts.hint or "例如: 1+1 或 Java.topActivity()", codeState)
    \\        Ui.Spacer(6)
    \\        Ui.Row(function()
    \\            Ui.Button("运行 Lua", runCode):weight(1)
    \\            Ui.Spacer(6)
    \\            Ui.Button("清空", function()
    \\                codeState:set("")
    \\                outState:set("")
    \\            end):padding(10, 6)
    \\        end)
    \\        Ui.Spacer(6)
    \\        Ui.Scroll(function()
    \\            Ui.Text(outState):textSize(11):padding(6)
    \\        end):height(opts.height or 120):bg("#22000000", 8, 1, "#18FFFFFF")
    \\    end)
    \\end
    \\
    \\-- ==================== 现代化 AndroLua 表声明逃生舱 Ui.layout ====================
    \\
    \\local LAYOUT_FACTORIES = {
    \\    Column = Ui.Column,
    \\    Row = Ui.Row,
    \\    Scroll = Ui.Scroll,
    \\    Card = Ui.Card,
    \\    Text = Ui.Text,
    \\    Button = Ui.Button,
    \\    Switch = Ui.Switch,
    \\    Slider = Ui.Slider,
    \\    Input = Ui.Input,
    \\    Divider = Ui.Divider,
    \\    Spacer = Ui.Spacer,
    \\}
    \\
    \\local RESERVED_LAYOUT_KEYS = {
    \\    id = true, text = true, title = true, hint = true, checked = true,
    \\    value = true, min = true, max = true, step = true, onClick = true,
    \\    onChange = true, size = true,
    \\}
    \\
    \\local function applyLayoutProps(widget, tbl)
    \\    if tbl.padding then
    \\        if type(tbl.padding) == "table" then widget:padding(unpack(tbl.padding)) else widget:padding(tbl.padding) end
    \\    end
    \\    if tbl.margin then
    \\        if type(tbl.margin) == "table" then widget:margin(unpack(tbl.margin)) else widget:margin(tbl.margin) end
    \\    end
    \\    if tbl.width then widget:width(tbl.width) end
    \\    if tbl.height then widget:height(tbl.height) end
    \\    if tbl.fillWidth then widget:fillWidth() end
    \\    if tbl.fillHeight then widget:fillHeight() end
    \\    if tbl.weight then widget:weight(tbl.weight) end
    \\    if tbl.spacing then widget:spacing(tbl.spacing) end
    \\    if tbl.bg then
    \\        if type(tbl.bg) == "table" then widget:bg(unpack(tbl.bg)) else widget:bg(tbl.bg, tbl.radius or 0) end
    \\    end
    \\    if tbl.color then widget:color(tbl.color) end
    \\    if tbl.textSize then widget:textSize(tbl.textSize) end
    \\    if tbl.bold ~= nil then widget:bold(tbl.bold) end
    \\    if tbl.gravity then widget:gravity(tbl.gravity) end
    \\    if tbl.alpha ~= nil then widget:alpha(tbl.alpha) end
    \\    if tbl.visible ~= nil then widget:visible(tbl.visible) end
    \\    if tbl.enabled ~= nil then widget:enabled(tbl.enabled) end
    \\    if tbl.onClick and tbl[1] ~= Ui.Button and tbl[1] ~= "Button" then
    \\        widget:onClick(tbl.onClick)
    \\    end
    \\end
    \\
    \\local function buildLayoutNode(tbl, views)
    \\    if type(tbl) ~= "table" then return nil end
    \\    local kind = tbl[1]
    \\    local factory = type(kind) == "string" and LAYOUT_FACTORIES[kind] or (type(kind) == "function" and kind or nil)
    \\
    \\    local widget
    \\    if factory == Ui.Column or factory == Ui.Row or factory == Ui.Scroll or factory == Ui.Card then
    \\        widget = factory(function()
    \\            for i = 2, #tbl do
    \\                buildLayoutNode(tbl[i], views)
    \\            end
    \\        end)
    \\        applyLayoutProps(widget, tbl)
    \\    elseif factory == Ui.Text then
    \\        widget = Ui.Text(tbl.text or "")
    \\        applyLayoutProps(widget, tbl)
    \\    elseif factory == Ui.Button then
    \\        widget = Ui.Button(tbl.text or tbl.title or "Button", tbl.onClick)
    \\        applyLayoutProps(widget, tbl)
    \\    elseif factory == Ui.Switch then
    \\        widget = Ui.Switch(tbl.title or tbl.text or "", tbl.checked or tbl.value or false, tbl.onChange)
    \\        applyLayoutProps(widget, tbl)
    \\    elseif factory == Ui.Slider then
    \\        widget = Ui.Slider(tbl.title or tbl.text or "", tbl.value or tbl.min or 0, tbl.min or 0, tbl.max or 100, tbl.step or 1, tbl.onChange)
    \\        applyLayoutProps(widget, tbl)
    \\    elseif factory == Ui.Input then
    \\        widget = Ui.Input(tbl.hint or "", tbl.text or tbl.value or "", tbl.onChange)
    \\        applyLayoutProps(widget, tbl)
    \\    elseif factory == Ui.Divider then
    \\        widget = Ui.Divider()
    \\        applyLayoutProps(widget, tbl)
    \\    elseif factory == Ui.Spacer then
    \\        widget = Ui.Spacer(tbl.size or tbl.height or tbl.width or 8)
    \\    elseif kind ~= nil then
    \\        -- 原始 Java View 类（AndroLua 风格逃生舱）
    \\        local Java = require("Java")
    \\        local ctx = Java.topActivity() or Java.application()
    \\        local rawView = kind(ctx)
    \\        attachToScope(rawView)
    \\        for k, v in pairs(tbl) do
    \\            if type(k) == "string" and k ~= "id" then
    \\                if isState(v) then
    \\                    rawView[k] = v:get()
    \\                    v:watch(function(nv) rawView[k] = nv end)
    \\                else
    \\                    rawView[k] = v
    \\                end
    \\            end
    \\        end
    \\        if #tbl >= 2 then
    \\            withParent(rawView, function()
    \\                for i = 2, #tbl do
    \\                    buildLayoutNode(tbl[i], views)
    \\                end
    \\            end)
    \\        end
    \\        widget = wrapWidget(rawView)
    \\    end
    \\
    \\    if widget and type(tbl.id) == "string" then
    \\        views[tbl.id] = widget
    \\    end
    \\    return widget
    \\end
    \\
    \\function Ui.layout(tbl, viewsOut)
    \\    local views = viewsOut or {}
    \\    local root = buildLayoutNode(tbl, views)
    \\    return root, views
    \\end
    \\
    \\-- ==================== 悬浮窗宿主 Ui.Overlay ====================
    \\
    \\local OverlayMT = {}
    \\OverlayMT.__index = OverlayMT
    \\
    \\local pendingMounts = {}
    \\
    \\function Ui._flushPending()
    \\    local list = pendingMounts
    \\    pendingMounts = {}
    \\    for i = 1, #list do
    \\        list[i]:_mountNow()
    \\    end
    \\end
    \\
    \\function OverlayMT:title(str) self._opts.title = tostring(str); return self end
    \\function OverlayMT:icon(str) self._opts.icon = tostring(str); return self end
    \\function OverlayMT:iconBase64(b64) self._opts.iconBase64 = tostring(b64); return self end
    \\function OverlayMT:ball(fn) self._opts.ballBuilder = fn; return self end
    \\function OverlayMT:theme(name) self._opts.theme = tostring(name); return self end
    \\function OverlayMT:accent(hex) self._opts.accent = tostring(hex); return self end
    \\function OverlayMT:bg(hex) self._opts.bg = tostring(hex); return self end
    \\function OverlayMT:radius(dpVal) self._opts.radius = tonumber(dpVal) or 14; return self end
    \\function OverlayMT:width(dpVal) self._opts.width = tonumber(dpVal) or 300; return self end
    \\function OverlayMT:height(dpVal) self._opts.height = tonumber(dpVal) or 380; return self end
    \\function OverlayMT:size(w, h)
    \\    if w then self._opts.width = tonumber(w) end
    \\    if h then self._opts.height = tonumber(h) end
    \\    return self
    \\end
    \\function OverlayMT:alpha(a) self._opts.alpha = tonumber(a) or 0.95; return self end
    \\function OverlayMT:snapEdge(b) self._opts.snapEdge = not not b; return self end
    \\function OverlayMT:autoDim(alphaOrFalse, delayMs)
    \\    if alphaOrFalse == false or alphaOrFalse == 0 then
    \\        self._opts.autoDimDelay = 0
    \\    else
    \\        self._opts.autoDimAlpha = tonumber(alphaOrFalse) or 0.38
    \\        self._opts.autoDimDelay = tonumber(delayMs) or 3000
    \\    end
    \\    return self
    \\end
    \\function OverlayMT:resizable(b) self._opts.resizable = not not b; return self end
    \\function OverlayMT:expanded(b) self._opts.expanded = (b == nil) and true or not not b; return self end
    \\OverlayMT.startExpanded = OverlayMT.expanded
    \\function OverlayMT:mountMode(modeStr) self._opts.mountMode = tostring(modeStr or "decor"); return self end
    \\
    \\function OverlayMT:_mountNow()
    \\    if self._closed then return false end
    \\    local okBridge, bridge = pcall(getBridge)
    \\    if not okBridge or not bridge then
    \\        Log.e("[Ui.Overlay] UiBridge unavailable:", tostring(bridge))
    \\        return false
    \\    end
    \\
    \\    if not Ui._bridgeOverride and bridge.hasTopActivity and not bridge.hasTopActivity() then
    \\        if not self._waitingActivity then
    \\            self._waitingActivity = true
    \\            bridge.whenActivityReady(function()
    \\                self._waitingActivity = false
    \\                self:_mountNow()
    \\            end)
    \\        end
    \\        return false
    \\    end
    \\
    \\    local o = self._opts
    \\    local okCreate, ovOrErr = pcall(function()
    \\        return bridge.createOverlay(
    \\            self._id,
    \\            o.title,
    \\            o.theme,
    \\            o.accent,
    \\            o.bg,
    \\            o.radius,
    \\            o.icon,
    \\            o.iconBase64,
    \\            o.width,
    \\            o.height,
    \\            o.alpha,
    \\            o.snapEdge,
    \\            o.autoDimAlpha,
    \\            o.autoDimDelay,
    \\            o.resizable,
    \\            o.expanded,
    \\            o.mountMode
    \\        )
    \\    end)
    \\    if not okCreate then
    \\        local msg = tostring(ovOrErr)
    \\        if msg:find("No Activity", 1, true) and bridge.whenActivityReady then
    \\            if not self._waitingActivity then
    \\                self._waitingActivity = true
    \\                bridge.whenActivityReady(function()
    \\                    self._waitingActivity = false
    \\                    self:_mountNow()
    \\                end)
    \\            end
    \\            return false
    \\        end
    \\        Log.e("[Ui.Overlay] createOverlay failed:", msg)
    \\        return false
    \\    end
    \\
    \\    self._native = ovOrErr
    \\    local prevOv = currentOverlay
    \\    currentOverlay = ovOrErr
    \\
    \\    if type(o.ballBuilder) == "function" then
    \\        local ballBox = bridge.getOverlayCustomBall(ovOrErr)
    \\        withParent(ballBox, o.ballBuilder)
    \\    end
    \\
    \\    if type(self._builder) == "function" then
    \\        local body = bridge.getOverlayDefaultBody(ovOrErr)
    \\        withParent(body, self._builder)
    \\    end
    \\
    \\    currentOverlay = prevOv
    \\    bridge.mountOverlay(ovOrErr)
    \\    return true
    \\end
    \\
    \\function OverlayMT:rebuild()
    \\    if Ui._bridgeOverride then
    \\        return self:_mountNow()
    \\    end
    \\    Sys.onMain(function() self:_mountNow() end)
    \\    return self
    \\end
    \\
    \\function OverlayMT:show()
    \\    if self._native then getBridge().setOverlayMode(self._native, "expanded") else self._opts.expanded = true end
    \\    return self
    \\end
    \\OverlayMT.expand = OverlayMT.show
    \\
    \\function OverlayMT:toBall()
    \\    if self._native then getBridge().setOverlayMode(self._native, "ball") else self._opts.expanded = false end
    \\    return self
    \\end
    \\OverlayMT.collapse = OverlayMT.toBall
    \\
    \\function OverlayMT:toMini()
    \\    if self._native then getBridge().setOverlayMode(self._native, "mini") end
    \\    return self
    \\end
    \\
    \\function OverlayMT:hide()
    \\    if self._native then getBridge().setOverlayMode(self._native, "hide") end
    \\    return self
    \\end
    \\
    \\function OverlayMT:rescue()
    \\    Ui.rescue()
    \\    return self
    \\end
    \\
    \\function OverlayMT:close()
    \\    self._closed = true
    \\    activeOverlays[self._id] = nil
    \\    pcall(function() getBridge().closeOverlay(self._id) end)
    \\end
    \\
    \\function Ui.Overlay(idOrFn, maybeFn)
    \\    local id, contentFn
    \\    if type(idOrFn) == "function" then
    \\        autoOverlaySeq = autoOverlaySeq + 1
    \\        id = "splyra_overlay_" .. tostring(autoOverlaySeq)
    \\        contentFn = idOrFn
    \\    else
    \\        id = tostring(idOrFn or "main")
    \\        contentFn = maybeFn
    \\    end
    \\
    \\    local handle = setmetatable({
    \\        _id = id,
    \\        _builder = contentFn,
    \\        _native = nil,
    \\        _closed = false,
    \\        _retries = 0,
    \\        _opts = {
    \\            title = id,
    \\            icon = "⚡",
    \\            iconBase64 = nil,
    \\            ballBuilder = nil,
    \\            theme = "dark",
    \\            accent = nil,
    \\            bg = nil,
    \\            radius = 0,
    \\            width = 300,
    \\            height = 380,
    \\            alpha = 0.95,
    \\            snapEdge = true,
    \\            autoDimAlpha = 0.38,
    \\            autoDimDelay = 3000,
    \\            resizable = true,
    \\            expanded = false,
    \\            mountMode = "decor",
    \\        },
    \\    }, OverlayMT)
    \\
    \\    activeOverlays[id] = handle
    \\
    \\    if Ui._bridgeOverride then
    \\        pendingMounts[#pendingMounts + 1] = handle
    \\    else
    \\        local ok = Sys.onMain(function()
    \\            handle:_mountNow()
    \\        end)
    \\        if not ok then
    \\            -- 主线程桥尚未就绪时（极早时机）稍后重试
    \\            Sys.setTimeout(150, function()
    \\                Sys.onMain(function() handle:_mountNow() end)
    \\            end)
    \\        end
    \\    end
    \\    return handle
    \\end
    \\
    \\Ui.Window = Ui.Overlay
    \\
    \\-- ==================== Ui.Page 全屏页面宿主 ====================
    \\local PageMT = {}
    \\PageMT.__index = PageMT
    \\
    \\function PageMT:theme(name)
    \\    self._opts.theme = name
    \\    return self
    \\end
    \\
    \\function PageMT:accent(hex)
    \\    self._opts.accent = hex
    \\    return self
    \\end
    \\
    \\function PageMT:bg(hex)
    \\    self._opts.bg = hex
    \\    return self
    \\end
    \\
    \\function PageMT:_mountNow()
    \\    if self._destroyed then return end
    \\    local bridge = getBridge()
    \\    local page = bridge.createPage(self._opts.theme, self._opts.accent, self._opts.bg)
    \\    if not page then return end
    \\    self._page = page
    \\    local body = bridge.getPageBody(page)
    \\    local prevOv = currentOverlay
    \\    currentOverlay = page
    \\    local ok, err = xpcall(function()
    \\        withParent(body, self._builder)
    \\    end, debug.traceback)
    \\    currentOverlay = prevOv
    \\    if not ok then
    \\        Log.e("Ui.Page build error:", err)
    \\    end
    \\    bridge.mountPage(page)
    \\end
    \\
    \\function PageMT:rebuild()
    \\    if self._destroyed then return self end
    \\    if Ui._bridgeOverride then
    \\        self:_mountNow()
    \\    else
    \\        Sys.onMain(function() self:_mountNow() end)
    \\    end
    \\    return self
    \\end
    \\
    \\function Ui.Page(contentFn)
    \\    assert(type(contentFn) == "function", "Ui.Page(contentFn) expects a function")
    \\    local handle = setmetatable({
    \\        _builder = contentFn,
    \\        _opts = {
    \\            theme = "dark",
    \\            accent = nil,
    \\            bg = nil,
    \\        },
    \\    }, PageMT)
    \\    if Ui._bridgeOverride then
    \\        handle:_mountNow()
    \\    else
    \\        local ok = Sys.onMain(function()
    \\            handle:_mountNow()
    \\        end)
    \\        if not ok then
    \\            Sys.setTimeout(150, function()
    \\                Sys.onMain(function() handle:_mountNow() end)
    \\            end)
    \\        end
    \\    end
    \\    return handle
    \\end
    \\
    \\-- ==================== 顶层快捷工具 ====================
    \\
    \\function Ui.toast(msg)
    \\    pcall(function() getBridge().toast(tostring(msg or "")) end)
    \\end
    \\
    \\function Ui.copy(text)
    \\    local ok, res = pcall(function() return getBridge().copyText(tostring(text or "")) end)
    \\    return ok and (not not res) or false
    \\end
    \\
    \\function Ui.rescue()
    \\    pcall(function() getBridge().rescueAll() end)
    \\end
    \\
    \\function Ui.setVolumeRescue(enabled)
    \\    pcall(function() getBridge().setVolumeRescue(not not enabled) end)
    \\end
    \\
    \\function Ui.setAntiFocus(enabled)
    \\    pcall(function() getBridge().setAntiFocus(not not enabled) end)
    \\end
    \\
    \\function Ui.close(id)
    \\    if id ~= nil then
    \\        local h = activeOverlays[id]
    \\        if h then h._closed = true end
    \\        activeOverlays[id] = nil
    \\        pcall(function() getBridge().closeOverlay(tostring(id)) end)
    \\    end
    \\end
    \\
    \\function Ui.closeAll()
    \\    local count = 0
    \\    for _, h in pairs(activeOverlays) do
    \\        h._closed = true
    \\        count = count + 1
    \\    end
    \\    activeOverlays = {}
    \\    pendingMounts = {}
    \\    pcall(function() getBridge().closeAllOverlays() end)
    \\    return count
    \\end
    \\
    \\-- ==================== 屏幕控件吸管 (View Inspector Eyedropper) ====================
    \\
    \\function Ui.startInspector(cb_or_opts)
    \\    local opts
    \\    local onSelect
    \\    if type(cb_or_opts) == "function" then
    \\        opts = {}
    \\        onSelect = cb_or_opts
    \\    elseif type(cb_or_opts) == "table" then
    \\        opts = cb_or_opts
    \\        onSelect = type(opts.onSelect) == "function" and opts.onSelect or nil
    \\    else
    \\        opts = {}
    \\    end
    \\
    \\    local once = (opts.once == true)
    \\    local logSelection = (opts.log ~= false)
    \\    local trackCreation = (opts.trackCreation == true)
    \\    local wrappedCb = nil
    \\    if onSelect then
    \\        wrappedCb = function(infoJson, view)
    \\            local info = nil
    \\            local okJson, Json = pcall(require, "Json")
    \\            if okJson and Json and type(infoJson) == "string" then
    \\                local okDec, parsed = pcall(Json.decode, infoJson)
    \\                if okDec then info = parsed end
    \\            end
    \\            if type(info) == "table" then
    \\                info.view = view
    \\            else
    \\                info = { raw = infoJson, view = view }
    \\            end
    \\            onSelect(info, view)
    \\        end
    \\    end
    \\
    \\    local bridge = getBridge()
    \\    bridge.startInspector(once, logSelection, trackCreation, wrappedCb)
    \\    return {
    \\        stop = function() return Ui.stopInspector() end,
    \\        isActive = function() return Ui.isInspectorActive() end,
    \\    }
    \\end
    \\Ui.inspectView = Ui.startInspector
    \\
    \\function Ui.stopInspector()
    \\    local ok, res = pcall(function() return getBridge().stopInspector() end)
    \\    return ok and (not not res) or false
    \\end
    \\
    \\function Ui.isInspectorActive()
    \\    local ok, res = pcall(function() return getBridge().isInspectorActive() end)
    \\    return ok and (not not res) or false
    \\end
    \\
    \\function Ui.trackViewCreation(enabled)
    \\    local v = (enabled == nil) and true or (not not enabled)
    \\    local ok, res = pcall(function() return getBridge().setTrackViewCreation(v) end)
    \\    return ok and (not not res) or false
    \\end
    \\
    \\function Ui.isTrackViewCreationEnabled()
    \\    local ok, res = pcall(function() return getBridge().isTrackViewCreationEnabled() end)
    \\    return ok and (not not res) or false
    \\end
    \\
    \\function Ui.InspectorButton(label_or_opts, maybe_opts)
    \\    local label = "🎯 吸取控件"
    \\    local opts = {}
    \\    if type(label_or_opts) == "string" then
    \\        if #label_or_opts > 0 then label = label_or_opts end
    \\        if type(maybe_opts) == "table" then opts = maybe_opts end
    \\    elseif type(label_or_opts) == "table" then
    \\        opts = label_or_opts
    \\        if type(opts.label) == "string" and #opts.label > 0 then label = opts.label end
    \\    elseif type(label_or_opts) == "function" then
    \\        opts = { onSelect = label_or_opts }
    \\    end
    \\    local ovRef = currentOverlay
    \\    return Ui.Button(label, function()
    \\        if opts.collapse ~= false and ovRef then
    \\            pcall(function() getBridge().setOverlayMode(ovRef, "ball") end)
    \\        end
    \\        Ui.startInspector(opts)
    \\    end)
    \\end
;
