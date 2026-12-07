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
const CMD_REDIRECT_ADD: usize = 6;
const CMD_REDIRECT_DEL: usize = 7;
const CMD_MAPS_ADD: usize = 8;
const CMD_MAPS_DEL: usize = 9;
const CMD_POLICY_SET: usize = 10;
const CMD_POLICY_GET: usize = 11;

const CMD_ADMIN_STATUS: usize = 0x100;
const CMD_ADMIN_GRANT: usize = 0x101;
const CMD_ADMIN_REVOKE: usize = 0x102;
const CMD_ADMIN_CLEAR_ALL: usize = 0x103;

const POLICY_ENABLE_BIT: usize = 0x100;
const POLICY_HIDE_TRACER_PID: usize = 1 << 0;
const POLICY_BLOCK_PTRACE: usize = 1 << 1;
const POLICY_BLOCK_SELF_KILL: usize = 1 << 2;
const POLICY_BLOCK_EXIT_GRP: usize = 1 << 3;

const MAX_PATTERN_LEN: usize = 63;
const MAX_REDIRECT_TO_LEN: usize = 191;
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

fn callAdminPrctl(cmd: usize, arg2: usize, arg3: usize, out_buf: ?[]u8) ?[]const u8 {
    if (comptime builtin.cpu.arch != .aarch64) return null;
    if (out_buf) |b| {
        if (b.len < 2) return null;
        @memset(b, 0);
        const rc = std.os.linux.syscall5(.prctl, SPLYRA_PRCTL_MAGIC, cmd, arg2, arg3, @intFromPtr(b.ptr));
        if (std.os.linux.errno(rc) != .SUCCESS) return null;
        b[b.len - 1] = 0;
        return std.mem.sliceTo(b, 0);
    } else {
        const rc = std.os.linux.syscall5(.prctl, SPLYRA_PRCTL_MAGIC, cmd, arg2, arg3, 0);
        if (std.os.linux.errno(rc) != .SUCCESS) return null;
        return "";
    }
}

pub fn adminStatus(out_buf: []u8) ?[]const u8 {
    return callAdminPrctl(CMD_ADMIN_STATUS, 0, 0, out_buf);
}

pub fn adminGrant(target_uid: u32, out_buf: []u8) ?[]const u8 {
    if (target_uid == 0) return null;
    return callAdminPrctl(CMD_ADMIN_GRANT, @as(usize, target_uid), 0, out_buf);
}

pub fn adminRevoke(target_uid: u32) bool {
    return callAdminPrctl(CMD_ADMIN_REVOKE, @as(usize, target_uid), 0, null) != null;
}

pub fn adminClearAll() bool {
    return callAdminPrctl(CMD_ADMIN_CLEAR_ALL, 0, 0, null) != null;
}

const PrctlResult = union(enum) {
    ok: usize,
    err: [*:0]const u8,
};

fn callBridgePrctlRaw(cmd: usize, in_val: usize, out_val: usize) PrctlResult {
    if (comptime builtin.cpu.arch != .aarch64) {
        return .{ .err = "Kernel bridge currently supports arm64 only" };
    }
    if (g_session_token == 0) {
        return .{ .err = "Kernel session token not set (call Kernel.setToken(hex))" };
    }
    const token_arg: usize = @intCast(g_session_token);
    const rc = std.os.linux.syscall5(.prctl, SPLYRA_PRCTL_MAGIC, cmd, token_arg, in_val, out_val);
    const err = std.os.linux.errno(rc);
    if (err != .SUCCESS) {
        return .{ .err = @tagName(err).ptr };
    }
    return .{ .ok = rc };
}

fn callBridgePrctl(cmd: usize, in_ptr: ?[*:0]const u8, out_buf: ?[]u8) PrctlResult {
    const in_addr: usize = if (in_ptr) |p| @intFromPtr(p) else 0;
    const out_addr: usize = if (out_buf) |b| @intFromPtr(b.ptr) else 0;
    return callBridgePrctlRaw(cmd, in_addr, out_addr);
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

fn copyBoundedZ(slice: []const u8, comptime max_len: usize, buf: *[max_len + 1]u8, reject_tab: bool) ?[*:0]const u8 {
    if (slice.len == 0 or slice.len > max_len) return null;
    if (std.mem.indexOfScalar(u8, slice, 0) != null) return null;
    if (reject_tab and std.mem.indexOfScalar(u8, slice, '\t') != null) return null;
    @memcpy(buf[0..slice.len], slice);
    buf[slice.len] = 0;
    return @ptrCast(buf);
}

fn checkPatternBuf(L: ?*lua.lua_State, idx: c_int, buf: *[MAX_PATTERN_LEN + 1]u8) ?[*:0]const u8 {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, idx, &len);
    const slice = if (ptr != null and len > 0) ptr[0..len] else "";
    return copyBoundedZ(slice, MAX_PATTERN_LEN, buf, false);
}

fn readStringFieldZ(
    L: ?*lua.lua_State,
    table_idx: c_int,
    field: [*:0]const u8,
    comptime max_len: usize,
    buf: *[max_len + 1]u8,
) ?[*:0]const u8 {
    lua.lua_getfield(L, table_idx, field);
    defer lua.lua_pop(L, 1);
    if (lua.lua_type(L, -1) != lua.LUA_TSTRING) return null;
    var len: usize = 0;
    const ptr = lua.lua_tolstring(L, -1, &len);
    const slice = if (ptr != null and len > 0) ptr[0..len] else "";
    return copyBoundedZ(slice, max_len, buf, false);
}

fn pushRuleHandleCommon(
    L: ?*lua.lua_State,
    primary_key: [*:0]const u8,
    primary_val: []const u8,
    secondary_key: ?[*:0]const u8,
    secondary_val: []const u8,
    slot: usize,
    unhook_fn: lua.lua_CFunction,
    session_kind: [*:0]const u8,
) c_int {
    lua.lua_createtable(L, 0, 7);
    const h = lua.lua_gettop(L);
    lua.lua_pushlstring(L, primary_val.ptr, primary_val.len);
    lua.lua_setfield(L, h, primary_key);
    if (secondary_key) |sk| {
        lua.lua_pushlstring(L, secondary_val.ptr, secondary_val.len);
        lua.lua_setfield(L, h, sk);
    }
    lua.lua_pushinteger(L, @intCast(slot));
    lua.lua_setfield(L, h, "slot");
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, h, "_unhooked");
    lua.lua_pushcfunction(L, unhook_fn);
    lua.lua_setfield(L, h, "unhook");
    lua.lua_pushcfunction(L, unhook_fn);
    lua.lua_setfield(L, h, "remove");
    lua.lua_pushcfunction(L, l_rule_is_unhooked);
    lua.lua_setfield(L, h, "isUnhooked");
    helpers.registerSessionResource(L, session_kind, h, primary_val);
    return 1;
}

fn l_rule_is_unhooked(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const res = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    lua.lua_pushboolean(L, if (res) 1 else 0);
    return 1;
}

fn checkAndUnmarkHandle(L: ?*lua.lua_State) bool {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const already = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    return already;
}

fn l_hide_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const pat_z = readStringFieldZ(L, 1, "pattern", MAX_PATTERN_LEN, &pat_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    switch (callBridgePrctl(CMD_HIDE_DEL, pat_z, null)) {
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
        .ok => |slot| return pushRuleHandleCommon(
            L,
            "pattern",
            pat_slice,
            null,
            "",
            slot,
            l_hide_rule_unhook,
            "kernel_hide",
        ),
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
    switch (callBridgePrctl(CMD_HIDE_DEL, pat_z, null)) {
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

fn l_redirect_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var from_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const from_z = readStringFieldZ(L, 1, "from", MAX_PATTERN_LEN, &from_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    switch (callBridgePrctl(CMD_REDIRECT_DEL, from_z, null)) {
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

/// Kernel.redirectPath(fromPattern, toPath) -> RedirectHandle | (nil, err)
fn l_redirect_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var from_len: usize = 0;
    const from_ptr = lua.luaL_checklstring(L, 1, &from_len);
    const from_slice = if (from_ptr != null and from_len > 0) from_ptr[0..from_len] else "";
    var from_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    if (copyBoundedZ(from_slice, MAX_PATTERN_LEN, &from_buf, true) == null) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "fromPattern must be 1..63 non-NUL non-TAB bytes");
        return 2;
    }

    var to_len: usize = 0;
    const to_ptr = lua.luaL_checklstring(L, 2, &to_len);
    const to_slice = if (to_ptr != null and to_len > 0) to_ptr[0..to_len] else "";
    var to_buf: [MAX_REDIRECT_TO_LEN + 1]u8 = undefined;
    if (copyBoundedZ(to_slice, MAX_REDIRECT_TO_LEN, &to_buf, false) == null) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "toPath must be 1..191 non-NUL bytes");
        return 2;
    }

    var combined: [MAX_PATTERN_LEN + 1 + MAX_REDIRECT_TO_LEN + 1]u8 = undefined;
    @memcpy(combined[0..from_slice.len], from_slice);
    combined[from_slice.len] = '\t';
    @memcpy(combined[from_slice.len + 1 ..][0..to_slice.len], to_slice);
    combined[from_slice.len + 1 + to_slice.len] = 0;
    const combined_z: [*:0]const u8 = @ptrCast(&combined);

    switch (callBridgePrctl(CMD_REDIRECT_ADD, combined_z, null)) {
        .ok => |slot| return pushRuleHandleCommon(
            L,
            "from",
            from_slice,
            "to",
            to_slice,
            slot,
            l_redirect_rule_unhook,
            "kernel_redirect",
        ),
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.unredirectPath(fromPattern) -> count | (nil, err)
fn l_unredirect_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var from_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const from_z = checkPatternBuf(L, 1, &from_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "fromPattern must be 1..63 non-NUL bytes");
        return 2;
    };
    switch (callBridgePrctl(CMD_REDIRECT_DEL, from_z, null)) {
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

fn l_maps_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    lua.lua_getfield(L, 1, "keywords");
    if (lua.lua_type(L, -1) == lua.LUA_TTABLE) {
        const kws_idx = lua.lua_gettop(L);
        const n = lua.lua_objlen(L, kws_idx);
        var removed_any = false;
        var idx: c_int = 1;
        while (idx <= @as(c_int, @intCast(n))) : (idx += 1) {
            lua.lua_rawgeti(L, kws_idx, idx);
            if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
                var klen: usize = 0;
                const kptr = lua.lua_tolstring(L, -1, &klen);
                const kslice = if (kptr != null and klen > 0) kptr[0..klen] else "";
                var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
                if (copyBoundedZ(kslice, MAX_PATTERN_LEN, &kw_buf, false)) |kw_z| {
                    switch (callBridgePrctl(CMD_MAPS_DEL, kw_z, null)) {
                        .ok => |cnt| {
                            if (cnt > 0) removed_any = true;
                        },
                        .err => |msg| {
                            lua.lua_pop(L, 2);
                            lua.lua_pushboolean(L, 0);
                            lua.lua_pushstring(L, msg);
                            return 2;
                        },
                    }
                }
            }
            lua.lua_pop(L, 1);
        }
        lua.lua_pop(L, 1);
        lua.lua_pushboolean(L, 1);
        lua.lua_setfield(L, 1, "_unhooked");
        lua.lua_pushboolean(L, if (removed_any) 1 else 0);
        return 1;
    }
    lua.lua_pop(L, 1);

    var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const kw_z = readStringFieldZ(L, 1, "keyword", MAX_PATTERN_LEN, &kw_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    switch (callBridgePrctl(CMD_MAPS_DEL, kw_z, null)) {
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

/// Kernel.hideMaps(keywordOrList) -> MapsHandle | (nil, err)
fn l_hide_maps(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
        const kw_z = checkPatternBuf(L, 1, &kw_buf) orelse {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "keyword must be 1..63 non-NUL bytes");
            return 2;
        };
        const kw_slice = std.mem.span(kw_z);
        switch (callBridgePrctl(CMD_MAPS_ADD, kw_z, null)) {
            .ok => |slot| return pushRuleHandleCommon(
                L,
                "keyword",
                kw_slice,
                null,
                "",
                slot,
                l_maps_rule_unhook,
                "kernel_maps",
            ),
            .err => |msg| {
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }

    if (lua.lua_type(L, 1) == lua.LUA_TTABLE) {
        const count = lua.lua_objlen(L, 1);
        if (count == 0) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "hideMaps list must not be empty");
            return 2;
        }

        lua.lua_createtable(L, 0, 5);
        const h = lua.lua_gettop(L);
        lua.lua_createtable(L, @intCast(count), 0);
        const kws_tbl = lua.lua_gettop(L);

        var idx: c_int = 1;
        while (idx <= @as(c_int, @intCast(count))) : (idx += 1) {
            lua.lua_rawgeti(L, 1, idx);
            if (lua.lua_type(L, -1) != lua.LUA_TSTRING) {
                lua.lua_pop(L, 3);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "all hideMaps list elements must be strings");
                return 2;
            }
            var klen: usize = 0;
            const kptr = lua.lua_tolstring(L, -1, &klen);
            const kslice = if (kptr != null and klen > 0) kptr[0..klen] else "";
            var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
            const kw_z = copyBoundedZ(kslice, MAX_PATTERN_LEN, &kw_buf, false) orelse {
                lua.lua_pop(L, 3);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "keyword must be 1..63 non-NUL bytes");
                return 2;
            };
            switch (callBridgePrctl(CMD_MAPS_ADD, kw_z, null)) {
                .ok => {
                    lua.lua_rawseti(L, kws_tbl, idx);
                },
                .err => |msg| {
                    // Roll back keywords added in this batch
                    var r: c_int = 1;
                    while (r < idx) : (r += 1) {
                        lua.lua_rawgeti(L, kws_tbl, r);
                        var rklen: usize = 0;
                        const rkptr = lua.lua_tolstring(L, -1, &rklen);
                        const rkslice = if (rkptr != null and rklen > 0) rkptr[0..rklen] else "";
                        var rb: [MAX_PATTERN_LEN + 1]u8 = undefined;
                        if (copyBoundedZ(rkslice, MAX_PATTERN_LEN, &rb, false)) |rz| {
                            _ = callBridgePrctl(CMD_MAPS_DEL, rz, null);
                        }
                        lua.lua_pop(L, 1);
                    }
                    lua.lua_pop(L, 3);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, msg);
                    return 2;
                },
            }
        }

        lua.lua_setfield(L, h, "keywords");
        lua.lua_pushboolean(L, 0);
        lua.lua_setfield(L, h, "_unhooked");
        lua.lua_pushcfunction(L, l_maps_rule_unhook);
        lua.lua_setfield(L, h, "unhook");
        lua.lua_pushcfunction(L, l_maps_rule_unhook);
        lua.lua_setfield(L, h, "remove");
        lua.lua_pushcfunction(L, l_rule_is_unhooked);
        lua.lua_setfield(L, h, "isUnhooked");
        helpers.registerSessionResource(L, "kernel_maps", h, "maps_list");
        return 1;
    }

    lua.lua_pushnil(L);
    lua.lua_pushstring(L, "hideMaps expects string or array of strings");
    return 2;
}

/// Kernel.unhideMaps(keyword) -> count | (nil, err)
fn l_unhide_maps(L: ?*lua.lua_State) callconv(.c) c_int {
    var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const kw_z = checkPatternBuf(L, 1, &kw_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "keyword must be 1..63 non-NUL bytes");
        return 2;
    };
    switch (callBridgePrctl(CMD_MAPS_DEL, kw_z, null)) {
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

fn l_policy_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    lua.lua_getfield(L, 1, "_bits");
    const bits: usize = @intCast(@max(0, lua.lua_tointeger(L, -1)));
    lua.lua_pop(L, 1);
    if (bits == 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    switch (callBridgePrctlRaw(CMD_POLICY_SET, bits, 0)) {
        .ok => {
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, 1, "_unhooked");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => {
            lua.lua_pushboolean(L, 0);
            return 1;
        },
    }
}

fn registerPolicyCleanup(L: ?*lua.lua_State, bits: usize, label: []const u8) void {
    lua.lua_createtable(L, 0, 3);
    const h = lua.lua_gettop(L);
    lua.lua_pushinteger(L, @intCast(bits));
    lua.lua_setfield(L, h, "_bits");
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, h, "_unhooked");
    lua.lua_pushcfunction(L, l_policy_unhook);
    lua.lua_setfield(L, h, "unhook");
    helpers.registerSessionResource(L, "kernel_policy", h, label);
    lua.lua_pop(L, 1);
}

fn setSinglePolicy(L: ?*lua.lua_State, bits: usize, label: []const u8) c_int {
    const enabled = if (lua.lua_isnoneornil(L, 1)) true else (lua.lua_toboolean(L, 1) != 0);
    const opt: usize = if (enabled) POLICY_ENABLE_BIT else 0;
    switch (callBridgePrctlRaw(CMD_POLICY_SET, bits, opt)) {
        .ok => {
            if (enabled) {
                registerPolicyCleanup(L, bits, label);
            }
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.hideTracerPid([enabled]) -> boolean | (false, err)
fn l_hide_tracer_pid(L: ?*lua.lua_State) callconv(.c) c_int {
    return setSinglePolicy(L, POLICY_HIDE_TRACER_PID, "hideTracerPid");
}

/// Kernel.blockPtrace([enabled]) -> boolean | (false, err)
fn l_block_ptrace(L: ?*lua.lua_State) callconv(.c) c_int {
    return setSinglePolicy(L, POLICY_BLOCK_PTRACE, "blockPtrace");
}

/// Kernel.blockSelfKill([enabled], [opts]) -> boolean | (false, err)
fn l_block_self_kill(L: ?*lua.lua_State) callconv(.c) c_int {
    const enabled = if (lua.lua_isnoneornil(L, 1)) true else (lua.lua_toboolean(L, 1) != 0);
    var block_exit_grp: ?bool = null;
    if (lua.lua_type(L, 2) == lua.LUA_TTABLE) {
        lua.lua_getfield(L, 2, "blockExitGroup");
        if (!lua.lua_isnil(L, -1)) {
            block_exit_grp = lua.lua_toboolean(L, -1) != 0;
        }
        lua.lua_pop(L, 1);
    }

    if (!enabled) {
        switch (callBridgePrctlRaw(CMD_POLICY_SET, POLICY_BLOCK_SELF_KILL | POLICY_BLOCK_EXIT_GRP, 0)) {
            .ok => {
                lua.lua_pushboolean(L, 1);
                return 1;
            },
            .err => |msg| {
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }

    var enable_bits: usize = POLICY_BLOCK_SELF_KILL;
    if (block_exit_grp == true) {
        enable_bits |= POLICY_BLOCK_EXIT_GRP;
    }

    switch (callBridgePrctlRaw(CMD_POLICY_SET, enable_bits, POLICY_ENABLE_BIT)) {
        .ok => {
            if (block_exit_grp == false) {
                _ = callBridgePrctlRaw(CMD_POLICY_SET, POLICY_BLOCK_EXIT_GRP, 0);
            }
            registerPolicyCleanup(L, enable_bits, "blockSelfKill");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.getPolicies() -> table | (nil, err)
fn l_get_policies(L: ?*lua.lua_State) callconv(.c) c_int {
    switch (callBridgePrctlRaw(CMD_POLICY_GET, 0, 0)) {
        .ok => |mask| {
            lua.lua_createtable(L, 0, 4);
            const t = lua.lua_gettop(L);
            lua.lua_pushboolean(L, if ((mask & POLICY_HIDE_TRACER_PID) != 0) 1 else 0);
            lua.lua_setfield(L, t, "hideTracerPid");
            lua.lua_pushboolean(L, if ((mask & POLICY_BLOCK_PTRACE) != 0) 1 else 0);
            lua.lua_setfield(L, t, "blockPtrace");
            lua.lua_pushboolean(L, if ((mask & POLICY_BLOCK_SELF_KILL) != 0) 1 else 0);
            lua.lua_setfield(L, t, "blockSelfKill");
            lua.lua_pushboolean(L, if ((mask & POLICY_BLOCK_EXIT_GRP) != 0) 1 else 0);
            lua.lua_setfield(L, t, "blockExitGroup");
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
    lua.lua_createtable(L, 0, 18);
    const t = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "setToken", .func = l_set_token },
        .{ .name = "getToken", .func = l_get_token },
        .{ .name = "isAvailable", .func = l_is_available },
        .{ .name = "ping", .func = l_ping },
        .{ .name = "hidePath", .func = l_hide_path },
        .{ .name = "unhidePath", .func = l_unhide_path },
        .{ .name = "redirectPath", .func = l_redirect_path },
        .{ .name = "unredirectPath", .func = l_unredirect_path },
        .{ .name = "hideMaps", .func = l_hide_maps },
        .{ .name = "unhideMaps", .func = l_unhide_maps },
        .{ .name = "hideTracerPid", .func = l_hide_tracer_pid },
        .{ .name = "blockPtrace", .func = l_block_ptrace },
        .{ .name = "blockSelfKill", .func = l_block_self_kill },
        .{ .name = "getPolicies", .func = l_get_policies },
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
