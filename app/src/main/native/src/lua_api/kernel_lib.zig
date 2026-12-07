//! require("Kernel") 模块：通过私有 prctl + Session Token 与常驻 splyra_bridge.kpm 内核模块通信
const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const helpers = @import("helpers.zig");

const SPLYRA_PRCTL_MAGIC: usize = 0x53504C59;
const CMD_PING: usize = 1;
const CMD_HIDE_ADD: usize = 2;
const CMD_HIDE_DEL: usize = 3;
const CMD_CLEAR: usize = 4;
const CMD_LIST: usize = 5;

const CMD_ADMIN_STATUS: usize = 0x100;
const CMD_ADMIN_GRANT: usize = 0x101;
const CMD_ADMIN_REVOKE: usize = 0x102;
const CMD_ADMIN_CLEAR_ALL: usize = 0x103;

const MAX_PATTERN_LEN: usize = 63;
const MAX_OUT_LEN: usize = 512;

var g_session_token: u64 = 0;

pub fn setSessionTokenFromHex(slice: []const u8) bool {
    const trimmed = std.mem.trim(u8, slice, " \t\r\n");
    if (trimmed.len == 0) {
        g_session_token = 0;
        return true;
    }
    const tok = parseHexToken(trimmed) orelse return false;
    g_session_token = tok;
    return true;
}

pub fn adminStatus(out_buf: []u8) ?[]const u8 {
    if (comptime builtin.cpu.arch != .aarch64) return null;
    if (out_buf.len < 2) return null;
    @memset(out_buf, 0);
    const rc = std.os.linux.syscall5(
        .prctl,
        SPLYRA_PRCTL_MAGIC,
        CMD_ADMIN_STATUS,
        0,
        0,
        @intFromPtr(out_buf.ptr),
    );
    if (std.os.linux.errno(rc) != .SUCCESS) return null;
    out_buf[out_buf.len - 1] = 0;
    return std.mem.sliceTo(out_buf, 0);
}

pub fn adminGrant(target_uid: u32, out_buf: []u8) ?[]const u8 {
    if (comptime builtin.cpu.arch != .aarch64) return null;
    if (target_uid == 0 or out_buf.len < 2) return null;
    @memset(out_buf, 0);
    const rc = std.os.linux.syscall5(
        .prctl,
        SPLYRA_PRCTL_MAGIC,
        CMD_ADMIN_GRANT,
        @as(usize, target_uid),
        0,
        @intFromPtr(out_buf.ptr),
    );
    if (std.os.linux.errno(rc) != .SUCCESS) return null;
    out_buf[out_buf.len - 1] = 0;
    return std.mem.sliceTo(out_buf, 0);
}

pub fn adminRevoke(target_uid: u32) bool {
    if (comptime builtin.cpu.arch != .aarch64) return false;
    const rc = std.os.linux.syscall5(
        .prctl,
        SPLYRA_PRCTL_MAGIC,
        CMD_ADMIN_REVOKE,
        @as(usize, target_uid),
        0,
        0,
    );
    return std.os.linux.errno(rc) == .SUCCESS;
}

pub fn adminClearAll() bool {
    if (comptime builtin.cpu.arch != .aarch64) return false;
    const rc = std.os.linux.syscall5(
        .prctl,
        SPLYRA_PRCTL_MAGIC,
        CMD_ADMIN_CLEAR_ALL,
        0,
        0,
        0,
    );
    return std.os.linux.errno(rc) == .SUCCESS;
}

fn callBridgePrctl(cmd: usize, in_ptr: ?[*:0]const u8, out_buf: ?[]u8) union(enum) {
    ok: usize,
    err: [*:0]const u8,
} {
    if (comptime builtin.cpu.arch != .aarch64) {
        return .{ .err = "Kernel bridge currently supports arm64 only" };
    }
    if (g_session_token == 0) {
        return .{ .err = "Kernel session token not set (call Kernel.setToken(hex))" };
    }
    const token_arg: usize = @intCast(g_session_token);
    const in_addr: usize = if (in_ptr) |p| @intFromPtr(p) else 0;
    const out_addr: usize = if (out_buf) |b| @intFromPtr(b.ptr) else 0;

    const rc = std.os.linux.syscall5(.prctl, SPLYRA_PRCTL_MAGIC, cmd, token_arg, in_addr, out_addr);
    const err = std.os.linux.errno(rc);
    if (err != .SUCCESS) {
        return .{ .err = @tagName(err).ptr };
    }
    return .{ .ok = rc };
}

fn parseHexToken(s: []const u8) ?u64 {
    var trimmed = std.mem.trim(u8, s, " \t\r\n");
    if (std.mem.startsWith(u8, trimmed, "0x") or std.mem.startsWith(u8, trimmed, "0X")) {
        trimmed = trimmed[2..];
    }
    if (trimmed.len == 0 or trimmed.len > 16) return null;
    const val = std.fmt.parseInt(u64, trimmed, 16) catch return null;
    if (val == 0) return null;
    return val;
}

/// Kernel.setToken(hexStrOrNum) -> boolean, [err]
fn l_set_token(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_isnoneornil(L, 1)) {
        g_session_token = 0;
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, 1, &len);
        const slice = if (ptr != null and len > 0) ptr[0..len] else "";
        const tok = parseHexToken(slice) orelse {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, "invalid non-zero hex token");
            return 2;
        };
        g_session_token = tok;
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    if (lua.lua_type(L, 1) == lua.LUA_TNUMBER) {
        const n = lua.lua_tonumber(L, 1);
        if (n <= 0 or n > 9007199254740992.0) {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, "pass token as 16-char hex string to preserve 64-bit precision");
            return 2;
        }
        g_session_token = @intFromFloat(n);
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    lua.lua_pushboolean(L, 0);
    lua.lua_pushstring(L, "Kernel.setToken expects hex string or positive integer");
    return 2;
}

/// Kernel.getToken() -> string | nil
fn l_get_token(L: ?*lua.lua_State) callconv(.c) c_int {
    if (g_session_token == 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    var buf: [20]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "{x:0>16}", .{g_session_token}) catch {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

/// Kernel.isAvailable() -> boolean
fn l_is_available(L: ?*lua.lua_State) callconv(.c) c_int {
    var out_buf: [MAX_OUT_LEN]u8 = @splat(0);
    const ok = switch (callBridgePrctl(CMD_PING, null, &out_buf)) {
        .ok => true,
        .err => false,
    };
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    return 1;
}

/// Kernel.ping() -> string | (nil, err)
fn l_ping(L: ?*lua.lua_State) callconv(.c) c_int {
    var out_buf: [MAX_OUT_LEN]u8 = @splat(0);
    switch (callBridgePrctl(CMD_PING, null, &out_buf)) {
        .ok => {
            const s = std.mem.sliceTo(&out_buf, 0);
            lua.lua_pushlstring(L, s.ptr, s.len);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn checkPatternBuf(L: ?*lua.lua_State, idx: c_int, buf: *[MAX_PATTERN_LEN + 1]u8) ?[*:0]const u8 {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, idx, &len);
    const slice = if (ptr != null and len > 0) ptr[0..len] else "";
    if (slice.len == 0 or slice.len > MAX_PATTERN_LEN or std.mem.indexOfScalar(u8, slice, 0) != null) {
        return null;
    }
    @memcpy(buf[0..slice.len], slice);
    buf[slice.len] = 0;
    return @ptrCast(buf);
}

fn unhideByPattern(pat_z: [*:0]const u8) union(enum) { ok: usize, err: [*:0]const u8 } {
    return switch (callBridgePrctl(CMD_HIDE_DEL, pat_z, null)) {
        .ok => |n| .{ .ok = n },
        .err => |e| .{ .err = e },
    };
}

fn l_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const already = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (already) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    lua.lua_getfield(L, 1, "pattern");
    var len: usize = 0;
    const ptr = lua.lua_tolstring(L, -1, &len);
    const slice = if (ptr != null and len > 0) ptr[0..len] else "";
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    if (slice.len == 0 or slice.len > MAX_PATTERN_LEN) {
        lua.lua_pop(L, 1);
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    @memcpy(pat_buf[0..slice.len], slice);
    pat_buf[slice.len] = 0;
    lua.lua_pop(L, 1);

    switch (unhideByPattern(@ptrCast(&pat_buf))) {
        .ok => |cnt| {
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, 1, "_unhooked");
            lua.lua_pushboolean(L, if (cnt > 0) 1 else 0);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_rule_is_unhooked(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const res = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    lua.lua_pushboolean(L, if (res) 1 else 0);
    return 1;
}

/// Kernel.hidePath(pattern) -> RuleHandle | (nil, err)
fn l_hide_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const pat_z = checkPatternBuf(L, 1, &pat_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "pattern must be 1..63 non-NUL bytes");
        return 2;
    };
    const pat_slice = std.mem.span(pat_z);

    switch (callBridgePrctl(CMD_HIDE_ADD, pat_z, null)) {
        .ok => |slot| {
            lua.lua_createtable(L, 0, 6);
            const h = lua.lua_gettop(L);
            lua.lua_pushlstring(L, pat_slice.ptr, pat_slice.len);
            lua.lua_setfield(L, h, "pattern");
            lua.lua_pushinteger(L, @intCast(slot));
            lua.lua_setfield(L, h, "slot");
            lua.lua_pushboolean(L, 0);
            lua.lua_setfield(L, h, "_unhooked");
            lua.lua_pushcfunction(L, l_rule_unhook);
            lua.lua_setfield(L, h, "unhook");
            lua.lua_pushcfunction(L, l_rule_unhook);
            lua.lua_setfield(L, h, "remove");
            lua.lua_pushcfunction(L, l_rule_is_unhooked);
            lua.lua_setfield(L, h, "isUnhooked");
            helpers.registerSessionResource(L, "kernel_hide", h, pat_slice);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.unhidePath(pattern) -> count | (nil, err)
fn l_unhide_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const pat_z = checkPatternBuf(L, 1, &pat_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "pattern must be 1..63 non-NUL bytes");
        return 2;
    };
    switch (unhideByPattern(pat_z)) {
        .ok => |cnt| {
            lua.lua_pushinteger(L, @intCast(cnt));
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.listRules() -> string | (nil, err)
fn l_list_rules(L: ?*lua.lua_State) callconv(.c) c_int {
    var out_buf: [MAX_OUT_LEN]u8 = @splat(0);
    switch (callBridgePrctl(CMD_LIST, null, &out_buf)) {
        .ok => |len| {
            const bound = @min(len, out_buf.len - 1);
            const slice = out_buf[0..bound];
            const clean = std.mem.trimEnd(u8, std.mem.sliceTo(slice, 0), "\n");
            lua.lua_pushlstring(L, clean.ptr, clean.len);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.clear() -> count | (nil, err)
fn l_clear(L: ?*lua.lua_State) callconv(.c) c_int {
    switch (callBridgePrctl(CMD_CLEAR, null, null)) {
        .ok => |cnt| {
            lua.lua_pushinteger(L, @intCast(cnt));
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

pub fn luaopen_kernel(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 10);
    const t = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "setToken", .func = l_set_token },
        .{ .name = "getToken", .func = l_get_token },
        .{ .name = "isAvailable", .func = l_is_available },
        .{ .name = "ping", .func = l_ping },
        .{ .name = "hidePath", .func = l_hide_path },
        .{ .name = "unhidePath", .func = l_unhide_path },
        .{ .name = "listRules", .func = l_list_rules },
        .{ .name = "clear", .func = l_clear },
    };
    for (funcs) |entry| {
        lua.lua_pushcfunction(L, entry.func);
        lua.lua_setfield(L, t, entry.name);
    }
    return 1;
}

/// 在 package.preload["Kernel"] 中注册 Kernel 模块
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Kernel", luaopen_kernel);
}
