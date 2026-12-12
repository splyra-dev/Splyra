//! 外部原生插件加载器（对齐 `app/src/main/native/include/splyra_plugin.h` ABI v1）
//!
//! 职责：
//! 1. 向 `SplyraHostApi` 填入 LuaJIT C API 与 Splyra 公共原语指针，让独立插件仓（如 `splyra-emu`、`splyra-ebpf`、`splyra-trace`）
//!    在不携带第二份 LuaJIT 的前提下安全注册 Lua 模块。
//! 2. 按需在 `package.preload[modName]` 挂载懒加载器，首次 `require(modName)` 时通过 `dlopen` + `dlsym("splyra_plugin_init")` 加载；
//!    缺失插件或初始化失败时返回优雅降级桩表（`isAvailable() == false`），绝不崩溃。
//! 3. 对接 `Splyra.reset()` 逆序执行插件注册的 `register_reset_cb`，并提供插件枚举 / `.so` 探针 JSON 给宿主 UI。
const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const bionic = @import("../head/bionic.zig");
const log = @import("../libs/log.zig");
const sync = @import("../core/sync.zig");
const lua_engine = @import("lua_engine.zig");
const helpers = @import("../lua_api/helpers.zig");

const TAG: [*:0]const u8 = "SplyraPlugin";
const is_android = builtin.abi == .android or builtin.abi == .androideabi;
const alloc = std.heap.page_allocator;

pub const ABI_VERSION: u32 = 1;
pub const RUNTIME_INJECT: u32 = 0;
pub const RUNTIME_SANDBOX: u32 = 1;
const SPLYRA_VERSION_Z: [*:0]const u8 = "0.5.0-abi1";

pub const ResetCbFn = *const fn (?*anyopaque) callconv(.c) void;

pub const SplyraHostApi = extern struct {
    abi_version: u32,
    struct_size: u32,
    splyra_version: [*:0]const u8,
    runtime_mode: u32,

    // 1. Lua 5.1 / LuaJIT stack & value operations
    lua_gettop: *const fn (?*lua.lua_State) callconv(.c) c_int,
    lua_settop: *const fn (?*lua.lua_State, c_int) callconv(.c) void,
    lua_pushvalue: *const fn (?*lua.lua_State, c_int) callconv(.c) void,
    lua_remove: *const fn (?*lua.lua_State, c_int) callconv(.c) void,
    lua_type: *const fn (?*lua.lua_State, c_int) callconv(.c) c_int,
    lua_typename: *const fn (?*lua.lua_State, c_int) callconv(.c) [*c]const u8,

    lua_pushnil: *const fn (?*lua.lua_State) callconv(.c) void,
    lua_pushboolean: *const fn (?*lua.lua_State, c_int) callconv(.c) void,
    lua_pushinteger: *const fn (?*lua.lua_State, lua.lua_Integer) callconv(.c) void,
    lua_pushnumber: *const fn (?*lua.lua_State, lua.lua_Number) callconv(.c) void,
    lua_pushlstring: *const fn (?*lua.lua_State, [*c]const u8, usize) callconv(.c) void,
    lua_pushstring: *const fn (?*lua.lua_State, [*c]const u8) callconv(.c) void,
    lua_pushlightuserdata: *const fn (?*lua.lua_State, ?*anyopaque) callconv(.c) void,
    lua_pushcclosure: *const fn (?*lua.lua_State, lua.lua_CFunction, c_int) callconv(.c) void,

    lua_toboolean: *const fn (?*lua.lua_State, c_int) callconv(.c) c_int,
    lua_tointeger: *const fn (?*lua.lua_State, c_int) callconv(.c) lua.lua_Integer,
    lua_tonumber: *const fn (?*lua.lua_State, c_int) callconv(.c) lua.lua_Number,
    lua_tolstring: *const fn (?*lua.lua_State, c_int, [*c]usize) callconv(.c) [*c]const u8,
    lua_touserdata: *const fn (?*lua.lua_State, c_int) callconv(.c) ?*anyopaque,

    lua_createtable: *const fn (?*lua.lua_State, c_int, c_int) callconv(.c) void,
    lua_gettable: *const fn (?*lua.lua_State, c_int) callconv(.c) void,
    lua_settable: *const fn (?*lua.lua_State, c_int) callconv(.c) void,
    lua_getfield: *const fn (?*lua.lua_State, c_int, [*c]const u8) callconv(.c) void,
    lua_setfield: *const fn (?*lua.lua_State, c_int, [*c]const u8) callconv(.c) void,
    lua_rawget: *const fn (?*lua.lua_State, c_int) callconv(.c) void,
    lua_rawset: *const fn (?*lua.lua_State, c_int) callconv(.c) void,
    lua_rawgeti: *const fn (?*lua.lua_State, c_int, c_int) callconv(.c) void,
    lua_rawseti: *const fn (?*lua.lua_State, c_int, c_int) callconv(.c) void,
    lua_next: *const fn (?*lua.lua_State, c_int) callconv(.c) c_int,
    lua_objlen: *const fn (?*lua.lua_State, c_int) callconv(.c) usize,

    lua_newuserdata: *const fn (?*lua.lua_State, usize) callconv(.c) ?*anyopaque,
    luaL_newmetatable: *const fn (?*lua.lua_State, [*c]const u8) callconv(.c) c_int,
    luaL_getmetatable: *const fn (?*lua.lua_State, [*c]const u8) callconv(.c) void,
    lua_setmetatable: *const fn (?*lua.lua_State, c_int) callconv(.c) c_int,
    lua_getmetatable: *const fn (?*lua.lua_State, c_int) callconv(.c) c_int,
    luaL_checkudata: *const fn (?*lua.lua_State, c_int, [*c]const u8) callconv(.c) ?*anyopaque,
    luaL_testudata: *const fn (?*lua.lua_State, c_int, [*c]const u8) callconv(.c) ?*anyopaque,

    luaL_ref: *const fn (?*lua.lua_State, c_int) callconv(.c) c_int,
    luaL_unref: *const fn (?*lua.lua_State, c_int, c_int) callconv(.c) void,
    lua_pcall: *const fn (?*lua.lua_State, c_int, c_int, c_int) callconv(.c) c_int,
    lua_error: *const fn (?*lua.lua_State) callconv(.c) c_int,
    luaL_error: *const fn (?*lua.lua_State, [*c]const u8, ...) callconv(.c) c_int,

    // 2. Splyra host primitives
    log_msg: *const fn (c_int, ?[*:0]const u8, ?[*]const u8, usize) callconv(.c) void,
    lock_lua: *const fn () callconv(.c) void,
    unlock_lua: *const fn () callconv(.c) void,
    push_ptr: *const fn (?*lua.lua_State, usize) callconv(.c) c_int,
    try_read_ptr: *const fn (?*lua.lua_State, c_int, *usize) callconv(.c) c_int,
    try_read_bytes: *const fn (?*lua.lua_State, c_int, *?[*]const u8, *usize, *?*anyopaque) callconv(.c) c_int,
    free_bytes: *const fn (?*anyopaque) callconv(.c) void,
    register_reset_cb: *const fn (?ResetCbFn, ?*anyopaque) callconv(.c) c_int,
    register_handle: *const fn (?*lua.lua_State, ?[*:0]const u8, c_int, ?[*:0]const u8) callconv(.c) void,
};

pub const SplyraPluginMeta = extern struct {
    abi_version: u32,
    plugin_id: ?[*:0]const u8,
    module_name: ?[*:0]const u8,
    version: ?[*:0]const u8,
    description: ?[*:0]const u8,
};

pub const PluginInitFn = *const fn (?*lua.lua_State, *const SplyraHostApi, [*:0]const u8) callconv(.c) c_int;
pub const PluginMetaFn = *const fn () callconv(.c) ?*const SplyraPluginMeta;
pub const PluginDeinitFn = *const fn () callconv(.c) void;

// ==================== Host ABI 回调实现 ====================

fn hostLuaLGetMetatable(L: ?*lua.lua_State, tname: [*c]const u8) callconv(.c) void {
    lua.lua_getfield(L, lua.LUA_REGISTRYINDEX, tname);
}

fn hostLogMsg(level: c_int, tag_ptr: ?[*:0]const u8, msg_ptr: ?[*]const u8, len: usize) callconv(.c) void {
    const tag: [*:0]const u8 = tag_ptr orelse TAG;
    const msg: []const u8 = if (msg_ptr) |p| p[0..len] else "";
    const prio: c_int = switch (level) {
        0 => log.PRIO_DEBUG,
        1 => log.PRIO_INFO,
        2 => log.PRIO_WARN,
        3 => log.PRIO_ERROR,
        else => log.PRIO_INFO,
    };
    if (is_android) {
        log.printRaw(prio, tag, msg);
    }
}

fn hostLockLua() callconv(.c) void {
    lua_engine.lock();
}

fn hostUnlockLua() callconv(.c) void {
    lua_engine.unlock();
}

fn hostPushPtr(L: ?*lua.lua_State, addr: usize) callconv(.c) c_int {
    return helpers.pushPtr(L, addr);
}

fn hostTryReadPtr(L: ?*lua.lua_State, idx: c_int, out_addr: *usize) callconv(.c) c_int {
    if (helpers.checkAddr(L, idx)) |addr| {
        out_addr.* = addr;
        return 1;
    }
    return 0;
}

const OwnedBytesBox = struct {
    buf: []u8,
};

fn hostTryReadBytes(
    L: ?*lua.lua_State,
    idx: c_int,
    out_ptr: *?[*]const u8,
    out_len: *usize,
    out_handle: *?*anyopaque,
) callconv(.c) c_int {
    const bv = helpers.tryBytes(L, idx, alloc) orelse {
        out_ptr.* = null;
        out_len.* = 0;
        out_handle.* = null;
        return 0;
    };
    out_ptr.* = if (bv.data.len > 0) bv.data.ptr else null;
    out_len.* = bv.data.len;
    if (bv.owned) |owned| {
        const box = alloc.create(OwnedBytesBox) catch {
            alloc.free(owned);
            out_ptr.* = null;
            out_len.* = 0;
            out_handle.* = null;
            return 0;
        };
        box.* = .{ .buf = owned };
        out_handle.* = @ptrCast(box);
    } else {
        out_handle.* = null;
    }
    return 1;
}

fn hostFreeBytes(handle: ?*anyopaque) callconv(.c) void {
    const h = handle orelse return;
    const box: *OwnedBytesBox = @ptrCast(@alignCast(h));
    alloc.free(box.buf);
    alloc.destroy(box);
}

const ResetEntry = struct {
    cb: ResetCbFn,
    user: ?*anyopaque,
};

const MAX_RESET_CBS = 64;
var g_reset_lock: sync.SpinLock = .{};
var g_reset_cbs: [MAX_RESET_CBS]?ResetEntry = @splat(null);
var g_reset_count: usize = 0;

fn hostRegisterResetCb(cb_opt: ?ResetCbFn, user: ?*anyopaque) callconv(.c) c_int {
    const cb = cb_opt orelse return 0;
    g_reset_lock.lock();
    defer g_reset_lock.unlock();
    if (g_reset_count >= MAX_RESET_CBS) return 0;
    g_reset_cbs[g_reset_count] = .{ .cb = cb, .user = user };
    g_reset_count += 1;
    return 1;
}

fn hostRegisterHandle(
    L: ?*lua.lua_State,
    kind_ptr: ?[*:0]const u8,
    handle_idx: c_int,
    target_ptr: ?[*:0]const u8,
) callconv(.c) void {
    const kind = kind_ptr orelse "plugin";
    const target: []const u8 = if (target_ptr) |p| std.mem.span(p) else "?";
    helpers.registerSessionResource(L, kind, handle_idx, target);
}

var g_host_api: SplyraHostApi = .{
    .abi_version = ABI_VERSION,
    .struct_size = @sizeOf(SplyraHostApi),
    .splyra_version = SPLYRA_VERSION_Z,
    .runtime_mode = RUNTIME_INJECT,

    .lua_gettop = lua.lua_gettop,
    .lua_settop = lua.lua_settop,
    .lua_pushvalue = lua.lua_pushvalue,
    .lua_remove = lua.lua_remove,
    .lua_type = lua.lua_type,
    .lua_typename = lua.lua_typename,

    .lua_pushnil = lua.lua_pushnil,
    .lua_pushboolean = lua.lua_pushboolean,
    .lua_pushinteger = lua.lua_pushinteger,
    .lua_pushnumber = lua.lua_pushnumber,
    .lua_pushlstring = lua.lua_pushlstring,
    .lua_pushstring = lua.lua_pushstring,
    .lua_pushlightuserdata = lua.lua_pushlightuserdata,
    .lua_pushcclosure = lua.lua_pushcclosure,

    .lua_toboolean = lua.lua_toboolean,
    .lua_tointeger = lua.lua_tointeger,
    .lua_tonumber = lua.lua_tonumber,
    .lua_tolstring = lua.lua_tolstring,
    .lua_touserdata = lua.lua_touserdata,

    .lua_createtable = lua.lua_createtable,
    .lua_gettable = lua.lua_gettable,
    .lua_settable = lua.lua_settable,
    .lua_getfield = lua.lua_getfield,
    .lua_setfield = lua.lua_setfield,
    .lua_rawget = lua.lua_rawget,
    .lua_rawset = lua.lua_rawset,
    .lua_rawgeti = lua.lua_rawgeti,
    .lua_rawseti = lua.lua_rawseti,
    .lua_next = lua.lua_next,
    .lua_objlen = lua.lua_objlen,

    .lua_newuserdata = lua.lua_newuserdata,
    .luaL_newmetatable = lua.luaL_newmetatable,
    .luaL_getmetatable = hostLuaLGetMetatable,
    .lua_setmetatable = lua.lua_setmetatable,
    .lua_getmetatable = lua.lua_getmetatable,
    .luaL_checkudata = lua.luaL_checkudata,
    .luaL_testudata = lua.luaL_testudata,

    .luaL_ref = lua.luaL_ref,
    .luaL_unref = lua.luaL_unref,
    .lua_pcall = lua.lua_pcall,
    .lua_error = lua.lua_error,
    .luaL_error = lua.luaL_error,

    .log_msg = hostLogMsg,
    .lock_lua = hostLockLua,
    .unlock_lua = hostUnlockLua,
    .push_ptr = hostPushPtr,
    .try_read_ptr = hostTryReadPtr,
    .try_read_bytes = hostTryReadBytes,
    .free_bytes = hostFreeBytes,
    .register_reset_cb = hostRegisterResetCb,
    .register_handle = hostRegisterHandle,
};

// ==================== 搜索路径与已加载插件状态 ====================

const MAX_PLUGINS = 32;
const BUILTIN_PLUGIN_NAMES = [_][]const u8{ "Emu", "Ebpf", "Trace" };

const PluginRecord = struct {
    in_use: bool = false,
    loaded: bool = false,
    available: bool = false,
    abi_version: u32 = ABI_VERSION,
    mod_buf: [64]u8 = @splat(0),
    mod_len: usize = 0,
    id_buf: [64]u8 = @splat(0),
    id_len: usize = 0,
    ver_buf: [32]u8 = @splat(0),
    ver_len: usize = 0,
    desc_buf: [160]u8 = @splat(0),
    desc_len: usize = 0,
    path_buf: [512]u8 = @splat(0),
    path_len: usize = 0,
    err_buf: [192]u8 = @splat(0),
    err_len: usize = 0,
    dl_handle: ?*anyopaque = null,
    deinit_fn: ?PluginDeinitFn = null,

    fn modName(self: *const PluginRecord) []const u8 {
        return self.mod_buf[0..self.mod_len];
    }
    fn pluginId(self: *const PluginRecord) []const u8 {
        return self.id_buf[0..self.id_len];
    }
    fn version(self: *const PluginRecord) []const u8 {
        return self.ver_buf[0..self.ver_len];
    }
    fn description(self: *const PluginRecord) []const u8 {
        return self.desc_buf[0..self.desc_len];
    }
    fn path(self: *const PluginRecord) []const u8 {
        return self.path_buf[0..self.path_len];
    }
    fn errMsg(self: *const PluginRecord) []const u8 {
        return self.err_buf[0..self.err_len];
    }
};

var g_state_lock: sync.SpinLock = .{};
var g_plugin_dir_buf: [512]u8 = @splat(0);
var g_plugin_dir_len: usize = 0;
var g_native_lib_dir_buf: [512]u8 = @splat(0);
var g_native_lib_dir_len: usize = 0;
var g_plugins: [MAX_PLUGINS]PluginRecord = @splat(.{});

fn copyToBuf(dst: []u8, src: []const u8) usize {
    const n = @min(src.len, dst.len);
    if (n > 0) @memcpy(dst[0..n], src[0..n]);
    return n;
}

pub fn setRuntimeMode(mode: u32) void {
    g_state_lock.lock();
    defer g_state_lock.unlock();
    g_host_api.runtime_mode = mode;
}

pub fn getRuntimeMode() u32 {
    g_state_lock.lock();
    defer g_state_lock.unlock();
    return g_host_api.runtime_mode;
}

pub fn setSearchDirs(plugin_dir: []const u8, native_lib_dir: []const u8) void {
    g_state_lock.lock();
    defer g_state_lock.unlock();
    g_plugin_dir_len = copyToBuf(&g_plugin_dir_buf, plugin_dir);
    g_native_lib_dir_len = copyToBuf(&g_native_lib_dir_buf, native_lib_dir);
}

fn findOrAllocRecordLocked(mod_name: []const u8) ?*PluginRecord {
    var empty: ?*PluginRecord = null;
    for (&g_plugins) |*rec| {
        if (rec.in_use) {
            if (std.mem.eql(u8, rec.modName(), mod_name)) return rec;
        } else if (empty == null) {
            empty = rec;
        }
    }
    if (empty) |rec| {
        rec.* = .{ .in_use = true };
        rec.mod_len = copyToBuf(&rec.mod_buf, mod_name);
        return rec;
    }
    return null;
}

fn makeDefaultSoName(mod_name: []const u8, out: *[128]u8) ?[]const u8 {
    if (mod_name.len == 0 or mod_name.len + 14 >= out.len) return null;
    @memcpy(out[0..10], "libsplyra_");
    var idx: usize = 10;
    for (mod_name) |ch| {
        out[idx] = std.ascii.toLower(ch);
        idx += 1;
    }
    @memcpy(out[idx..][0..3], ".so");
    idx += 3;
    return out[0..idx];
}

fn parseCustomModNameFromSo(filename: []const u8, out: *[64]u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, filename, "libsplyra_")) return null;
    if (!std.mem.endsWith(u8, filename, ".so")) return null;
    const stem = filename[10 .. filename.len - 3];
    if (stem.len == 0 or stem.len > out.len) return null;
    for (stem, 0..) |ch, i| {
        if (i == 0) {
            out[i] = std.ascii.toUpper(ch);
        } else {
            out[i] = ch;
        }
    }
    return out[0..stem.len];
}

fn fileExistsZ(path_z: [*:0]const u8) bool {
    const rc = std.os.linux.access(path_z, 0);
    return std.os.linux.errno(rc) == .SUCCESS;
}

fn dlopenZ(path_z: [*:0]const u8) ?*anyopaque {
    if (!is_android) return null;
    return bionic.dlopen(path_z, bionic.RTLD_NOW | bionic.RTLD_LOCAL);
}

fn dlsymZ(handle: ?*anyopaque, sym: [*:0]const u8) ?*anyopaque {
    if (!is_android) return null;
    return bionic.dlsym(handle, sym);
}

fn dlcloseHandle(handle: ?*anyopaque) void {
    if (!is_android) return;
    if (handle) |h| _ = bionic.dlclose(h);
}

fn resolvePluginSoPath(mod_name: []const u8, explicit_path: ?[]const u8, out_buf: *[512:0]u8) ?[*:0]const u8 {
    if (explicit_path) |ep| {
        if (ep.len == 0 or ep.len >= out_buf.len) return null;
        @memcpy(out_buf[0..ep.len], ep);
        out_buf[ep.len] = 0;
        return @ptrCast(out_buf);
    }

    var lib_buf: [128]u8 = undefined;
    const lib_name = makeDefaultSoName(mod_name, &lib_buf) orelse return null;

    g_state_lock.lock();
    var pdir_copy: [512]u8 = undefined;
    var ndir_copy: [512]u8 = undefined;
    const pdir_len = copyToBuf(&pdir_copy, g_plugin_dir_buf[0..g_plugin_dir_len]);
    const ndir_len = copyToBuf(&ndir_copy, g_native_lib_dir_buf[0..g_native_lib_dir_len]);
    g_state_lock.unlock();

    const pdir = pdir_copy[0..pdir_len];
    const ndir = ndir_copy[0..ndir_len];

    if (pdir.len > 0) {
        if (std.fmt.bufPrint(out_buf, "{s}/{s}", .{ pdir, lib_name })) |slice| {
            out_buf[slice.len] = 0;
            const z: [*:0]const u8 = @ptrCast(out_buf);
            if (fileExistsZ(z)) return z;
        } else |_| {}
    }

    if (ndir.len > 0) {
        if (std.fmt.bufPrint(out_buf, "{s}/{s}", .{ ndir, lib_name })) |slice| {
            out_buf[slice.len] = 0;
            const z: [*:0]const u8 = @ptrCast(out_buf);
            if (fileExistsZ(z)) return z;
        } else |_| {}
    }

    return null;
}

// ==================== 优雅降级桩表 ====================

fn l_stub_unavailable_fn(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushnil(L);
    lua.lua_pushvalue(L, lua.lua_upvalueindex(1));
    return 2;
}

fn l_stub_index(L: ?*lua.lua_State) callconv(.c) c_int {
    // 返回统一的“返回 (nil, err)”闭包装饰方法，调用任意不存在的 API 都不会崩溃
    lua.lua_pushvalue(L, lua.lua_upvalueindex(1));
    lua.lua_pushcclosure(L, l_stub_unavailable_fn, 1);
    return 1;
}

fn l_stub_is_available(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushboolean(L, 0);
    lua.lua_pushvalue(L, lua.lua_upvalueindex(1));
    return 2;
}

fn pushUnavailableStub(L: ?*lua.lua_State, mod_name: []const u8, err_msg: []const u8) c_int {
    var msg_buf: [256]u8 = undefined;
    const full_msg = std.fmt.bufPrint(&msg_buf, "plugin '{s}' unavailable: {s}", .{ mod_name, err_msg }) catch err_msg;

    lua.lua_createtable(L, 0, 4);
    const tbl = lua.lua_gettop(L);

    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, tbl, "available");

    lua.lua_pushlstring(L, full_msg.ptr, full_msg.len);
    lua.lua_setfield(L, tbl, "error");

    lua.lua_pushlstring(L, full_msg.ptr, full_msg.len);
    lua.lua_pushcclosure(L, l_stub_is_available, 1);
    lua.lua_setfield(L, tbl, "isAvailable");

    lua.lua_createtable(L, 0, 1);
    lua.lua_pushlstring(L, full_msg.ptr, full_msg.len);
    lua.lua_pushcclosure(L, l_stub_index, 1);
    lua.lua_setfield(L, -2, "__index");
    _ = lua.lua_setmetatable(L, tbl);
    return 1;
}

fn recordLoadFailure(mod_name: []const u8, so_path: []const u8, err_msg: []const u8) void {
    g_state_lock.lock();
    defer g_state_lock.unlock();
    if (findOrAllocRecordLocked(mod_name)) |rec| {
        rec.loaded = false;
        rec.available = false;
        rec.path_len = copyToBuf(&rec.path_buf, so_path);
        rec.err_len = copyToBuf(&rec.err_buf, err_msg);
    }
}

fn recordLoadSuccess(
    mod_name: []const u8,
    so_path: []const u8,
    meta: ?*const SplyraPluginMeta,
    handle: ?*anyopaque,
    deinit_fn: ?PluginDeinitFn,
) void {
    g_state_lock.lock();
    defer g_state_lock.unlock();
    if (findOrAllocRecordLocked(mod_name)) |rec| {
        rec.loaded = true;
        rec.available = true;
        rec.path_len = copyToBuf(&rec.path_buf, so_path);
        rec.err_len = 0;
        rec.dl_handle = handle;
        rec.deinit_fn = deinit_fn;
        if (meta) |m| {
            rec.abi_version = m.abi_version;
            if (m.plugin_id) |pid| rec.id_len = copyToBuf(&rec.id_buf, std.mem.span(pid));
            if (m.version) |ver| rec.ver_len = copyToBuf(&rec.ver_buf, std.mem.span(ver));
            if (m.description) |desc| rec.desc_len = copyToBuf(&rec.desc_buf, std.mem.span(desc));
        } else {
            rec.abi_version = ABI_VERSION;
            rec.id_len = copyToBuf(&rec.id_buf, mod_name);
        }
    }
}

fn markNativePluginInLua(L: ?*lua.lua_State, mod_name: []const u8) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    _ = lua.lua_getglobal(L, "Splyra");
    if (!lua.lua_istable(L, -1)) return;

    lua.lua_getfield(L, -1, "_nativePluginMods");
    if (!lua.lua_istable(L, -1)) {
        lua.lua_pop(L, 1);
        lua.lua_createtable(L, 0, 8);
        lua.lua_pushvalue(L, -1);
        lua.lua_setfield(L, -3, "_nativePluginMods");
    }
    lua.lua_pushlstring(L, mod_name.ptr, mod_name.len);
    lua.lua_pushboolean(L, 1);
    lua.lua_rawset(L, -3);
}

fn loadPluginAndPush(L: ?*lua.lua_State, mod_name: []const u8, explicit_path: ?[]const u8) c_int {
    var mod_z: [65:0]u8 = @splat(0);
    if (mod_name.len == 0 or mod_name.len > 64) {
        return pushUnavailableStub(L, mod_name, "invalid module name");
    }
    @memcpy(mod_z[0..mod_name.len], mod_name);
    mod_z[mod_name.len] = 0;

    var path_buf: [512:0]u8 = @splat(0);
    const path_z = resolvePluginSoPath(mod_name, explicit_path, &path_buf) orelse {
        const msg = if (explicit_path != null) "explicit plugin path invalid or not found" else "plugin .so not installed";
        recordLoadFailure(mod_name, explicit_path orelse "", msg);
        return pushUnavailableStub(L, mod_name, msg);
    };
    const path_slice = std.mem.span(path_z);

    const handle = dlopenZ(path_z) orelse {
        const dl_err: []const u8 = if (is_android and bionic.dlerror() != null)
            std.mem.span(bionic.dlerror().?)
        else
            "dlopen failed";
        recordLoadFailure(mod_name, path_slice, dl_err);
        return pushUnavailableStub(L, mod_name, dl_err);
    };

    const meta_sym = dlsymZ(handle, "splyra_plugin_meta");
    const meta_ptr: ?*const SplyraPluginMeta = if (meta_sym) |sym|
        @as(PluginMetaFn, @ptrCast(@alignCast(sym)))()
    else
        null;

    if (meta_ptr) |m| {
        if (m.abi_version != ABI_VERSION) {
            dlcloseHandle(handle);
            recordLoadFailure(mod_name, path_slice, "incompatible plugin ABI version");
            return pushUnavailableStub(L, mod_name, "incompatible plugin ABI version");
        }
    }

    const init_sym = dlsymZ(handle, "splyra_plugin_init") orelse {
        dlcloseHandle(handle);
        recordLoadFailure(mod_name, path_slice, "missing symbol splyra_plugin_init");
        return pushUnavailableStub(L, mod_name, "missing symbol splyra_plugin_init");
    };
    const init_fn: PluginInitFn = @ptrCast(@alignCast(init_sym));

    const deinit_sym = dlsymZ(handle, "splyra_plugin_deinit");
    const deinit_fn: ?PluginDeinitFn = if (deinit_sym) |sym| @ptrCast(@alignCast(sym)) else null;

    const top_before = lua.lua_gettop(L);
    const rc = init_fn(L, &g_host_api, @ptrCast(&mod_z));
    if (rc <= 0 or lua.lua_gettop(L) <= top_before or !lua.lua_istable(L, -1)) {
        lua.lua_settop(L, top_before);
        recordLoadFailure(mod_name, path_slice, "splyra_plugin_init returned failure");
        return pushUnavailableStub(L, mod_name, "splyra_plugin_init returned failure");
    }

    recordLoadSuccess(mod_name, path_slice, meta_ptr, handle, deinit_fn);
    markNativePluginInLua(L, mod_name);
    return 1;
}

fn l_plugin_preload_loader(L: ?*lua.lua_State) callconv(.c) c_int {
    var len: usize = 0;
    const name_ptr = lua.lua_tolstring(L, 1, &len);
    const mod_name = if (name_ptr != null and len > 0) name_ptr[0..len] else "";
    return loadPluginAndPush(L, mod_name, null);
}

fn l_splyra_load_plugin(L: ?*lua.lua_State) callconv(.c) c_int {
    var mod_len: usize = 0;
    const mod_ptr = lua.luaL_checklstring(L, 1, &mod_len);
    const mod_name = if (mod_len > 0) mod_ptr[0..mod_len] else "";

    var explicit: ?[]const u8 = null;
    if (lua.lua_gettop(L) >= 2 and lua.lua_type(L, 2) == lua.LUA_TSTRING) {
        var plen: usize = 0;
        const p_ptr = lua.lua_tolstring(L, 2, &plen);
        if (p_ptr != null and plen > 0) explicit = p_ptr[0..plen];
    }

    _ = loadPluginAndPush(L, mod_name, explicit);

    // 同步更新 package.loaded[modName]
    lua.lua_getfield(L, -1, "available");
    const avail = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (avail) {
        _ = lua.lua_getglobal(L, "package");
        lua.lua_getfield(L, -1, "loaded");
        lua.lua_pushlstring(L, mod_name.ptr, mod_name.len);
        lua.lua_pushvalue(L, -4);
        lua.lua_rawset(L, -3);
        lua.lua_pop(L, 2);
        return 1;
    }

    lua.lua_getfield(L, -1, "error");
    lua.lua_pushnil(L);
    lua.lua_pushvalue(L, -2);
    return 2;
}

fn l_splyra_plugins(L: ?*lua.lua_State) callconv(.c) c_int {
    g_state_lock.lock();
    var snapshot: [MAX_PLUGINS]PluginRecord = g_plugins;
    g_state_lock.unlock();

    lua.lua_createtable(L, 8, 0);
    const arr = lua.lua_gettop(L);
    var out_idx: c_int = 1;

    for (&snapshot) |*rec| {
        if (!rec.in_use) continue;
        lua.lua_createtable(L, 0, 8);
        const item = lua.lua_gettop(L);

        const mod_s = rec.modName();
        lua.lua_pushlstring(L, mod_s.ptr, mod_s.len);
        lua.lua_setfield(L, item, "module");

        const pid_s = if (rec.id_len > 0) rec.pluginId() else mod_s;
        lua.lua_pushlstring(L, pid_s.ptr, pid_s.len);
        lua.lua_setfield(L, item, "pluginId");

        const ver_s = rec.version();
        lua.lua_pushlstring(L, ver_s.ptr, ver_s.len);
        lua.lua_setfield(L, item, "version");

        const desc_s = rec.description();
        lua.lua_pushlstring(L, desc_s.ptr, desc_s.len);
        lua.lua_setfield(L, item, "description");

        lua.lua_pushinteger(L, @intCast(rec.abi_version));
        lua.lua_setfield(L, item, "abiVersion");

        lua.lua_pushboolean(L, if (rec.loaded) 1 else 0);
        lua.lua_setfield(L, item, "loaded");

        lua.lua_pushboolean(L, if (rec.available) 1 else 0);
        lua.lua_setfield(L, item, "available");

        const path_s = rec.path();
        if (path_s.len > 0) {
            lua.lua_pushlstring(L, path_s.ptr, path_s.len);
        } else {
            lua.lua_pushnil(L);
        }
        lua.lua_setfield(L, item, "path");

        const err_s = rec.errMsg();
        if (err_s.len > 0) {
            lua.lua_pushlstring(L, err_s.ptr, err_s.len);
        } else {
            lua.lua_pushnil(L);
        }
        lua.lua_setfield(L, item, "error");

        lua.lua_rawseti(L, arr, out_idx);
        out_idx += 1;
    }
    return 1;
}

fn l_splyra_runtime_mode(L: ?*lua.lua_State) callconv(.c) c_int {
    if (getRuntimeMode() == RUNTIME_SANDBOX) {
        lua.lua_pushstring(L, "sandbox");
    } else {
        lua.lua_pushstring(L, "inject");
    }
    return 1;
}

fn l_splyra_run_plugin_resets(L: ?*lua.lua_State) callconv(.c) c_int {
    runResetCallbacks();
    _ = L;
    return 0;
}

pub fn runResetCallbacks() void {
    var local: [MAX_RESET_CBS]?ResetEntry = @splat(null);
    var cnt: usize = 0;

    g_reset_lock.lock();
    cnt = g_reset_count;
    for (0..cnt) |i| {
        local[i] = g_reset_cbs[i];
        g_reset_cbs[i] = null;
    }
    g_reset_count = 0;
    g_reset_lock.unlock();

    var idx = cnt;
    while (idx > 0) {
        idx -= 1;
        if (local[idx]) |entry| {
            entry.cb(entry.user);
        }
    }
}

fn registerPreloadIfMissing(L: ?*lua.lua_State, preload_idx: c_int, mod_name: []const u8) void {
    if (mod_name.len == 0 or mod_name.len >= 64) return;
    lua.lua_pushlstring(L, mod_name.ptr, mod_name.len);
    lua.lua_rawget(L, preload_idx);
    const exists = !lua.lua_isnil(L, -1);
    lua.lua_pop(L, 1);
    if (exists) return;

    lua.lua_pushlstring(L, mod_name.ptr, mod_name.len);
    lua.lua_pushcfunction(L, l_plugin_preload_loader);
    lua.lua_rawset(L, preload_idx);

    g_state_lock.lock();
    defer g_state_lock.unlock();
    if (findOrAllocRecordLocked(mod_name)) |rec| {
        if (!rec.loaded and rec.path_len == 0) {
            var pbuf: [512:0]u8 = @splat(0);
            var lib_buf: [128]u8 = undefined;
            if (makeDefaultSoName(mod_name, &lib_buf)) |lib_name| {
                const pdir = g_plugin_dir_buf[0..g_plugin_dir_len];
                const ndir = g_native_lib_dir_buf[0..g_native_lib_dir_len];
                if (pdir.len > 0) {
                    if (std.fmt.bufPrint(&pbuf, "{s}/{s}", .{ pdir, lib_name })) |s| {
                        pbuf[s.len] = 0;
                        if (fileExistsZ(@ptrCast(&pbuf))) rec.path_len = copyToBuf(&rec.path_buf, s);
                    } else |_| {}
                }
                if (rec.path_len == 0 and ndir.len > 0) {
                    if (std.fmt.bufPrint(&pbuf, "{s}/{s}", .{ ndir, lib_name })) |s| {
                        pbuf[s.len] = 0;
                        if (fileExistsZ(@ptrCast(&pbuf))) rec.path_len = copyToBuf(&rec.path_buf, s);
                    } else |_| {}
                }
            }
        }
    }
}

const LinuxDirent64Prefix = extern struct {
    d_ino: u64,
    d_off: i64,
    d_reclen: u16,
    d_type: u8,
};

fn scanDirForPlugins(L: ?*lua.lua_State, preload_idx: c_int, dir_path: []const u8) void {
    if (dir_path.len == 0 or dir_path.len >= 510) return;
    var dir_z: [512:0]u8 = @splat(0);
    @memcpy(dir_z[0..dir_path.len], dir_path);
    dir_z[dir_path.len] = 0;

    const open_rc = std.os.linux.openat(
        std.os.linux.AT.FDCWD,
        @ptrCast(&dir_z),
        .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true },
        0,
    );
    if (std.os.linux.errno(open_rc) != .SUCCESS) return;
    const fd: i32 = @intCast(open_rc);
    defer _ = std.os.linux.close(fd);

    var buf: [4096]u8 align(8) = undefined;
    while (true) {
        const nread = std.os.linux.getdents64(fd, &buf, buf.len);
        const err = std.os.linux.errno(nread);
        if (err != .SUCCESS or nread == 0) break;
        var pos: usize = 0;
        while (pos + @sizeOf(LinuxDirent64Prefix) <= nread) {
            const hdr: *const LinuxDirent64Prefix = @ptrCast(@alignCast(&buf[pos]));
            if (hdr.d_reclen == 0 or pos + hdr.d_reclen > nread) break;
            const name_start = pos + 19; // offsetof(linux_dirent64, d_name)
            if (name_start < pos + hdr.d_reclen) {
                const raw_name = buf[name_start .. pos + hdr.d_reclen];
                const nul = std.mem.indexOfScalar(u8, raw_name, 0) orelse raw_name.len;
                const fname = raw_name[0..nul];
                var mod_buf: [64]u8 = undefined;
                if (parseCustomModNameFromSo(fname, &mod_buf)) |mod_name| {
                    registerPreloadIfMissing(L, preload_idx, mod_name);
                }
            }
            pos += hdr.d_reclen;
        }
    }
}

/// 在 LuaJIT 实例注册插件系统与懒加载器（同时供注入模式与 Host Sandbox 使用）
pub fn register(L: ?*lua.lua_State) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    _ = lua.lua_getglobal(L, "Splyra");
    if (lua.lua_istable(L, -1)) {
        const splyra_tbl = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_splyra_plugins);
        lua.lua_setfield(L, splyra_tbl, "plugins");
        lua.lua_pushcfunction(L, l_splyra_load_plugin);
        lua.lua_setfield(L, splyra_tbl, "loadPlugin");
        lua.lua_pushcfunction(L, l_splyra_runtime_mode);
        lua.lua_setfield(L, splyra_tbl, "runtimeMode");
        lua.lua_pushcfunction(L, l_splyra_run_plugin_resets);
        lua.lua_setfield(L, splyra_tbl, "_runPluginResets");
    }
    lua.lua_pop(L, 1);

    _ = lua.lua_getglobal(L, "package");
    if (!lua.lua_istable(L, -1)) return;
    lua.lua_getfield(L, -1, "preload");
    if (!lua.lua_istable(L, -1)) return;
    const preload_idx = lua.lua_gettop(L);

    for (BUILTIN_PLUGIN_NAMES) |name| {
        registerPreloadIfMissing(L, preload_idx, name);
    }

    g_state_lock.lock();
    var pdir_copy: [512]u8 = undefined;
    var ndir_copy: [512]u8 = undefined;
    const pdir_len = copyToBuf(&pdir_copy, g_plugin_dir_buf[0..g_plugin_dir_len]);
    const ndir_len = copyToBuf(&ndir_copy, g_native_lib_dir_buf[0..g_native_lib_dir_len]);
    g_state_lock.unlock();

    if (pdir_len > 0) scanDirForPlugins(L, preload_idx, pdir_copy[0..pdir_len]);
    if (ndir_len > 0) scanDirForPlugins(L, preload_idx, ndir_copy[0..ndir_len]);
}

// ==================== Kotlin 插件管理页 JSON 工具 ====================

fn writeJsonString(out: *std.ArrayList(u8), a: std.mem.Allocator, s: []const u8) !void {
    try out.append(a, '"');
    for (s) |ch| {
        switch (ch) {
            '"' => try out.appendSlice(a, "\\\""),
            '\\' => try out.appendSlice(a, "\\\\"),
            '\n' => try out.appendSlice(a, "\\n"),
            '\r' => try out.appendSlice(a, "\\r"),
            '\t' => try out.appendSlice(a, "\\t"),
            else => {
                if (ch < 0x20) {
                    var buf: [6]u8 = undefined;
                    const esc = std.fmt.bufPrint(&buf, "\\u{x:0>4}", .{ch}) catch "\\u0020";
                    try out.appendSlice(a, esc);
                } else {
                    try out.append(a, ch);
                }
            },
        }
    }
    try out.append(a, '"');
}

fn scanDirNamesOnly(dir_path: []const u8) void {
    if (dir_path.len == 0 or dir_path.len >= 510) return;
    var dir_z: [512:0]u8 = @splat(0);
    @memcpy(dir_z[0..dir_path.len], dir_path);
    dir_z[dir_path.len] = 0;

    const open_rc = std.os.linux.openat(
        std.os.linux.AT.FDCWD,
        @ptrCast(&dir_z),
        .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true },
        0,
    );
    if (std.os.linux.errno(open_rc) != .SUCCESS) return;
    const fd: i32 = @intCast(open_rc);
    defer _ = std.os.linux.close(fd);

    var buf: [4096]u8 align(8) = undefined;
    while (true) {
        const nread = std.os.linux.getdents64(fd, &buf, buf.len);
        const err = std.os.linux.errno(nread);
        if (err != .SUCCESS or nread == 0) break;
        var pos: usize = 0;
        while (pos + @sizeOf(LinuxDirent64Prefix) <= nread) {
            const hdr: *const LinuxDirent64Prefix = @ptrCast(@alignCast(&buf[pos]));
            if (hdr.d_reclen == 0 or pos + hdr.d_reclen > nread) break;
            const name_start = pos + 19;
            if (name_start < pos + hdr.d_reclen) {
                const raw_name = buf[name_start .. pos + hdr.d_reclen];
                const nul = std.mem.indexOfScalar(u8, raw_name, 0) orelse raw_name.len;
                const fname = raw_name[0..nul];
                var mod_buf: [64]u8 = undefined;
                if (parseCustomModNameFromSo(fname, &mod_buf)) |mod_name| {
                    g_state_lock.lock();
                    if (findOrAllocRecordLocked(mod_name)) |rec| {
                        if (!rec.loaded and rec.path_len == 0) {
                            var pbuf: [512]u8 = undefined;
                            if (std.fmt.bufPrint(&pbuf, "{s}/{s}", .{ dir_path, fname })) |full| {
                                rec.path_len = copyToBuf(&rec.path_buf, full);
                            } else |_| {}
                        }
                    }
                    g_state_lock.unlock();
                }
            }
            pos += hdr.d_reclen;
        }
    }
}

pub fn listPluginsJson(a: std.mem.Allocator) []u8 {
    g_state_lock.lock();
    for (BUILTIN_PLUGIN_NAMES) |name| {
        _ = findOrAllocRecordLocked(name);
    }
    var pdir_copy: [512]u8 = undefined;
    var ndir_copy: [512]u8 = undefined;
    const pdir_len = copyToBuf(&pdir_copy, g_plugin_dir_buf[0..g_plugin_dir_len]);
    const ndir_len = copyToBuf(&ndir_copy, g_native_lib_dir_buf[0..g_native_lib_dir_len]);
    g_state_lock.unlock();

    if (pdir_len > 0) scanDirNamesOnly(pdir_copy[0..pdir_len]);
    if (ndir_len > 0) scanDirNamesOnly(ndir_copy[0..ndir_len]);

    g_state_lock.lock();
    var snapshot: [MAX_PLUGINS]PluginRecord = g_plugins;
    g_state_lock.unlock();

    var out: std.ArrayList(u8) = .empty;
    out.append(a, '[') catch return out.toOwnedSlice(a) catch &.{};
    var first = true;
    for (&snapshot) |*rec| {
        if (!rec.in_use) continue;
        // 若磁盘上有未加载的路径，确认其仍存在
        if (!rec.loaded and rec.path_len > 0) {
            var pz: [512:0]u8 = @splat(0);
            const p = rec.path();
            if (p.len < pz.len) {
                @memcpy(pz[0..p.len], p);
                pz[p.len] = 0;
                if (!fileExistsZ(@ptrCast(&pz))) {
                    rec.path_len = 0;
                }
            }
        }
        if (!first) out.append(a, ',') catch {};
        first = false;

        const mod_s = rec.modName();
        const pid_s = if (rec.id_len > 0) rec.pluginId() else mod_s;
        const pdir_s = pdir_copy[0..pdir_len];
        const path_s = rec.path();
        const source_s: []const u8 = if (path_s.len == 0)
            "none"
        else if (pdir_s.len > 0 and std.mem.startsWith(u8, path_s, pdir_s))
            "imported"
        else
            "bundled";

        out.appendSlice(a, "{\"module\":") catch {};
        writeJsonString(&out, a, mod_s) catch {};
        out.appendSlice(a, ",\"pluginId\":") catch {};
        writeJsonString(&out, a, pid_s) catch {};
        out.appendSlice(a, ",\"version\":") catch {};
        writeJsonString(&out, a, rec.version()) catch {};
        out.appendSlice(a, ",\"description\":") catch {};
        writeJsonString(&out, a, rec.description()) catch {};
        var num_buf: [32]u8 = undefined;
        const abi_s = std.fmt.bufPrint(&num_buf, "{d}", .{rec.abi_version}) catch "1";
        out.appendSlice(a, ",\"abiVersion\":") catch {};
        out.appendSlice(a, abi_s) catch {};
        out.appendSlice(a, ",\"loaded\":") catch {};
        out.appendSlice(a, if (rec.loaded) "true" else "false") catch {};
        out.appendSlice(a, ",\"available\":") catch {};
        out.appendSlice(a, if (rec.available) "true" else "false") catch {};
        out.appendSlice(a, ",\"installed\":") catch {};
        out.appendSlice(a, if (rec.loaded or path_s.len > 0) "true" else "false") catch {};
        out.appendSlice(a, ",\"source\":") catch {};
        writeJsonString(&out, a, source_s) catch {};
        out.appendSlice(a, ",\"path\":") catch {};
        writeJsonString(&out, a, path_s) catch {};
        out.appendSlice(a, ",\"error\":") catch {};
        writeJsonString(&out, a, rec.errMsg()) catch {};
        out.append(a, '}') catch {};
    }
    out.append(a, ']') catch {};
    return out.toOwnedSlice(a) catch &.{};
}

pub fn probePluginSoJson(a: std.mem.Allocator, so_path: []const u8) []u8 {
    var out: std.ArrayList(u8) = .empty;
    if (so_path.len == 0 or so_path.len >= 511) {
        out.appendSlice(a, "{\"ok\":false,\"error\":\"invalid path\"}") catch {};
        return out.toOwnedSlice(a) catch &.{};
    }

    var pz: [512:0]u8 = @splat(0);
    @memcpy(pz[0..so_path.len], so_path);
    pz[so_path.len] = 0;

    if (!fileExistsZ(@ptrCast(&pz))) {
        out.appendSlice(a, "{\"ok\":false,\"error\":\"file not found\"}") catch {};
        return out.toOwnedSlice(a) catch &.{};
    }

    const handle = dlopenZ(@ptrCast(&pz)) orelse {
        const dl_err: []const u8 = if (is_android and bionic.dlerror() != null)
            std.mem.span(bionic.dlerror().?)
        else
            "dlopen failed (ABI mismatch or missing dependency)";
        out.appendSlice(a, "{\"ok\":false,\"error\":") catch {};
        writeJsonString(&out, a, dl_err) catch {};
        out.append(a, '}') catch {};
        return out.toOwnedSlice(a) catch &.{};
    };
    defer dlcloseHandle(handle);

    if (dlsymZ(handle, "splyra_plugin_init") == null) {
        out.appendSlice(a, "{\"ok\":false,\"error\":\"missing symbol splyra_plugin_init\"}") catch {};
        return out.toOwnedSlice(a) catch &.{};
    }

    const meta_sym = dlsymZ(handle, "splyra_plugin_meta");
    const meta_ptr: ?*const SplyraPluginMeta = if (meta_sym) |sym|
        @as(PluginMetaFn, @ptrCast(@alignCast(sym)))()
    else
        null;

    if (meta_ptr) |m| {
        if (m.abi_version != ABI_VERSION) {
            out.appendSlice(a, "{\"ok\":false,\"error\":\"incompatible plugin ABI version\"}") catch {};
            return out.toOwnedSlice(a) catch &.{};
        }
    }

    var fallback_mod_buf: [64]u8 = undefined;
    const mod_name: []const u8 = if (meta_ptr) |m|
        (if (m.module_name) |mn| std.mem.span(mn) else "Custom")
    else blk: {
        const slash = std.mem.lastIndexOfScalar(u8, so_path, '/');
        const fname = if (slash) |s| so_path[s + 1 ..] else so_path;
        if (parseCustomModNameFromSo(fname, &fallback_mod_buf)) |parsed| {
            break :blk parsed;
        }
        break :blk "Custom";
    };

    const plugin_id: []const u8 = if (meta_ptr) |m|
        (if (m.plugin_id) |pid| std.mem.span(pid) else mod_name)
    else
        mod_name;
    const version: []const u8 = if (meta_ptr) |m|
        (if (m.version) |v| std.mem.span(v) else "0.1.0")
    else
        "0.1.0";
    const desc: []const u8 = if (meta_ptr) |m|
        (if (m.description) |d| std.mem.span(d) else "")
    else
        "";
    const abi_ver: u32 = if (meta_ptr) |m| m.abi_version else ABI_VERSION;

    out.appendSlice(a, "{\"ok\":true,\"module\":") catch {};
    writeJsonString(&out, a, mod_name) catch {};
    out.appendSlice(a, ",\"pluginId\":") catch {};
    writeJsonString(&out, a, plugin_id) catch {};
    out.appendSlice(a, ",\"version\":") catch {};
    writeJsonString(&out, a, version) catch {};
    out.appendSlice(a, ",\"description\":") catch {};
    writeJsonString(&out, a, desc) catch {};
    var num_buf: [16]u8 = undefined;
    const abi_s = std.fmt.bufPrint(&num_buf, "{d}", .{abi_ver}) catch "1";
    out.appendSlice(a, ",\"abiVersion\":") catch {};
    out.appendSlice(a, abi_s) catch {};
    out.append(a, '}') catch {};
    return out.toOwnedSlice(a) catch &.{};
}

// ==================== 单元测试 ====================

var g_test_reset_counter: u32 = 0;

fn testResetCb(user: ?*anyopaque) callconv(.c) void {
    if (user) |p| {
        const ptr: *u32 = @ptrCast(@alignCast(p));
        ptr.* += 1;
    }
}

test "plugin_loader HostApi size, graceful fallback, and reset callbacks" {
    const builtins = @import("../lua_api/builtins.zig");
    try std.testing.expectEqual(@as(u32, ABI_VERSION), g_host_api.abi_version);
    try std.testing.expectEqual(@as(u32, @sizeOf(SplyraHostApi)), g_host_api.struct_size);

    const L = lua.luaL_newstate() orelse return error.LuaInitFailed;
    defer lua.lua_close(L);
    lua.luaL_openlibs(L);
    builtins.register(L);
    setRuntimeMode(RUNTIME_SANDBOX);
    register(L);

    g_test_reset_counter = 0;
    try std.testing.expectEqual(@as(c_int, 1), g_host_api.register_reset_cb(testResetCb, &g_test_reset_counter));

    const script =
        \\local Emu = require("Emu")
        \\assert(Splyra.runtimeMode() == "sandbox")
        \\assert(Emu.isAvailable() == false)
        \\local r, err = Emu.new("arm64")
        \\assert(r == nil and type(err) == "string" and err:find("unavailable") ~= nil)
        \\local list = Splyra.plugins()
        \\assert(type(list) == "table" and #list >= 3)
        \\Splyra.reset()
        \\assert(require("Emu").isAvailable() == false)
    ;
    if (lua.luaL_loadbuffer(L, script.ptr, script.len, "=plugin_test") != lua.LUA_OK or
        lua.lua_pcall(L, 0, 0, 0) != lua.LUA_OK)
    {
        var err_len: usize = 0;
        const ep = lua.lua_tolstring(L, -1, &err_len);
        std.debug.print("Lua plugin test error: {s}\n", .{if (ep != null) ep[0..err_len] else "?"});
        return error.LuaTestFailed;
    }
    try std.testing.expectEqual(@as(u32, 1), g_test_reset_counter);
}
