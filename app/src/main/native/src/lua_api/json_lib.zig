//! require("Json") 模块：基于 Zig std.json 的零外部依赖 JSON 编解码器
const std = @import("std");
const lua = @import("../head/luajit.zig");
const helpers = @import("helpers.zig");

const NULL_REG_KEY: [*:0]const u8 = "Splyra.JsonNull";
const ARRAY_TAG_REG_KEY: [*:0]const u8 = "Splyra.JsonArrays";
const MAX_DEPTH: usize = 64;

const EncodeError = error{
    OutOfMemory,
    CircularOrTooDeep,
    UnsupportedNumber,
    UnsupportedType,
};

fn ensureNullSentinel(L: ?*lua.lua_State) void {
    lua.lua_getfield(L, lua.LUA_REGISTRYINDEX, NULL_REG_KEY);
    if (!lua.lua_isnil(L, -1)) {
        lua.lua_pop(L, 1);
        return;
    }
    lua.lua_pop(L, 1);

    _ = lua.lua_newuserdata(L, 1);
    lua.lua_createtable(L, 0, 1);
    lua.lua_pushstring(L, "Json.null");
    lua.lua_setfield(L, -2, "__tostring_val");
    lua.lua_pushcfunction(L, l_null_tostring);
    lua.lua_setfield(L, -2, "__tostring");
    _ = lua.lua_setmetatable(L, -2);

    lua.lua_setfield(L, lua.LUA_REGISTRYINDEX, NULL_REG_KEY);
}

fn l_null_tostring(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushstring(L, "Json.null");
    return 1;
}

fn pushNullSentinel(L: ?*lua.lua_State) void {
    ensureNullSentinel(L);
    lua.lua_getfield(L, lua.LUA_REGISTRYINDEX, NULL_REG_KEY);
}

fn isNullSentinel(L: ?*lua.lua_State, idx: c_int) bool {
    const abs_idx = if (idx < 0) lua.lua_gettop(L) + idx + 1 else idx;
    if (lua.lua_type(L, abs_idx) != lua.LUA_TUSERDATA) return false;
    lua.lua_getfield(L, lua.LUA_REGISTRYINDEX, NULL_REG_KEY);
    if (lua.lua_isnil(L, -1)) {
        lua.lua_pop(L, 1);
        return false;
    }
    const eq = lua.lua_rawequal(L, abs_idx, -1) != 0;
    lua.lua_pop(L, 1);
    return eq;
}

fn ensureArrayWeakTable(L: ?*lua.lua_State) void {
    lua.lua_getfield(L, lua.LUA_REGISTRYINDEX, ARRAY_TAG_REG_KEY);
    if (!lua.lua_isnil(L, -1)) {
        lua.lua_pop(L, 1);
        return;
    }
    lua.lua_pop(L, 1);

    lua.lua_createtable(L, 0, 0);
    lua.lua_createtable(L, 0, 1);
    lua.lua_pushstring(L, "k");
    lua.lua_setfield(L, -2, "__mode");
    _ = lua.lua_setmetatable(L, -2);
    lua.lua_setfield(L, lua.LUA_REGISTRYINDEX, ARRAY_TAG_REG_KEY);
}

fn markAsArray(L: ?*lua.lua_State, tbl_idx: c_int) void {
    const abs_idx = if (tbl_idx < 0) lua.lua_gettop(L) + tbl_idx + 1 else tbl_idx;
    ensureArrayWeakTable(L);
    lua.lua_getfield(L, lua.LUA_REGISTRYINDEX, ARRAY_TAG_REG_KEY);
    lua.lua_pushvalue(L, abs_idx);
    lua.lua_pushboolean(L, 1);
    lua.lua_rawset(L, -3);
    lua.lua_pop(L, 1);
}

fn isMarkedArray(L: ?*lua.lua_State, tbl_idx: c_int) bool {
    const abs_idx = if (tbl_idx < 0) lua.lua_gettop(L) + tbl_idx + 1 else tbl_idx;
    lua.lua_getfield(L, lua.LUA_REGISTRYINDEX, ARRAY_TAG_REG_KEY);
    if (lua.lua_isnil(L, -1)) {
        lua.lua_pop(L, 1);
        return false;
    }
    lua.lua_pushvalue(L, abs_idx);
    lua.lua_rawget(L, -2);
    const marked = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 2);
    return marked;
}

fn writeJsonString(out: *std.ArrayList(u8), alloc: std.mem.Allocator, s: []const u8) !void {
    try out.append(alloc, '"');
    for (s) |c| {
        switch (c) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\x08' => try out.appendSlice(alloc, "\\b"),
            '\x0c' => try out.appendSlice(alloc, "\\f"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            0x00...0x07, 0x0b, 0x0e...0x1f => {
                var buf: [6]u8 = undefined;
                const esc = std.fmt.bufPrint(&buf, "\\u00{x:0>2}", .{c}) catch unreachable;
                try out.appendSlice(alloc, esc);
            },
            else => try out.append(alloc, c),
        }
    }
    try out.append(alloc, '"');
}

fn appendIndent(out: *std.ArrayList(u8), alloc: std.mem.Allocator, depth: usize, indent: usize) !void {
    if (indent == 0) return;
    try out.append(alloc, '\n');
    const spaces = depth * indent;
    try out.appendNTimes(alloc, ' ', spaces);
}

const TableInspect = struct {
    is_array: bool,
    arr_len: usize,
};

fn inspectTableKind(L: ?*lua.lua_State, abs_idx: c_int) TableInspect {
    const marked = isMarkedArray(L, abs_idx);
    var max_idx: usize = 0;
    var count: usize = 0;
    var all_pos_int = true;

    lua.lua_pushnil(L);
    while (lua.lua_next(L, abs_idx) != 0) {
        lua.lua_pop(L, 1); // pop value, keep key
        count += 1;
        if (all_pos_int and lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const n = lua.lua_tonumber(L, -1);
            if (n >= 1 and @floor(n) == n and n <= 1_000_000_000.0) {
                const idx_u: usize = @intFromFloat(n);
                if (idx_u > max_idx) max_idx = idx_u;
            } else {
                all_pos_int = false;
            }
        } else {
            all_pos_int = false;
        }
    }

    if (count == 0) {
        return .{ .is_array = marked, .arr_len = 0 };
    }
    if (all_pos_int and max_idx == count) {
        return .{ .is_array = true, .arr_len = count };
    }
    return .{ .is_array = false, .arr_len = 0 };
}

fn encodeValue(
    L: ?*lua.lua_State,
    idx: c_int,
    out: *std.ArrayList(u8),
    alloc: std.mem.Allocator,
    depth: usize,
    indent: usize,
) EncodeError!void {
    const abs_idx = if (idx < 0) lua.lua_gettop(L) + idx + 1 else idx;
    if (depth >= MAX_DEPTH) return error.CircularOrTooDeep;

    if (isNullSentinel(L, abs_idx)) {
        try out.appendSlice(alloc, "null");
        return;
    }

    const t = lua.lua_type(L, abs_idx);
    switch (t) {
        lua.LUA_TNIL => try out.appendSlice(alloc, "null"),
        lua.LUA_TBOOLEAN => {
            if (lua.lua_toboolean(L, abs_idx) != 0) {
                try out.appendSlice(alloc, "true");
            } else {
                try out.appendSlice(alloc, "false");
            }
        },
        lua.LUA_TNUMBER => {
            const n = lua.lua_tonumber(L, abs_idx);
            if (std.math.isNan(n) or std.math.isInf(n)) return error.UnsupportedNumber;
            var num_buf: [64]u8 = undefined;
            if (@floor(n) == n and n >= -9007199254740992.0 and n <= 9007199254740992.0) {
                const iv: i64 = @intFromFloat(n);
                const s = std.fmt.bufPrint(&num_buf, "{d}", .{iv}) catch unreachable;
                try out.appendSlice(alloc, s);
            } else {
                const s = std.fmt.bufPrint(&num_buf, "{d}", .{n}) catch return error.UnsupportedNumber;
                try out.appendSlice(alloc, s);
            }
        },
        lua.LUA_TSTRING => {
            var slen: usize = 0;
            const sptr = lua.lua_tolstring(L, abs_idx, &slen);
            const slice = if (sptr != null and slen > 0) sptr[0..slen] else "";
            try writeJsonString(out, alloc, slice);
        },
        lua.LUA_TTABLE => {
            if (lua.lua_checkstack(L, 12) == 0) return error.CircularOrTooDeep;
            const info = inspectTableKind(L, abs_idx);
            if (info.is_array) {
                if (info.arr_len == 0) {
                    try out.appendSlice(alloc, "[]");
                    return;
                }
                try out.append(alloc, '[');
                var i: usize = 1;
                while (i <= info.arr_len) : (i += 1) {
                    if (i > 1) try out.append(alloc, ',');
                    if (indent > 0) try appendIndent(out, alloc, depth + 1, indent);
                    lua.lua_rawgeti(L, abs_idx, @intCast(i));
                    try encodeValue(L, -1, out, alloc, depth + 1, indent);
                    lua.lua_pop(L, 1);
                }
                if (indent > 0) try appendIndent(out, alloc, depth, indent);
                try out.append(alloc, ']');
                return;
            }

            // Object: collect & sort keys for deterministic output
            var keys: std.ArrayList([]const u8) = .empty;
            defer {
                for (keys.items) |k| alloc.free(k);
                keys.deinit(alloc);
            }

            lua.lua_pushnil(L);
            while (lua.lua_next(L, abs_idx) != 0) {
                lua.lua_pop(L, 1); // keep key
                const kt = lua.lua_type(L, -1);
                if (kt == lua.LUA_TSTRING) {
                    var klen: usize = 0;
                    const kptr = lua.lua_tolstring(L, -1, &klen);
                    const kslice = if (kptr != null and klen > 0) kptr[0..klen] else "";
                    try keys.append(alloc, try alloc.dupe(u8, kslice));
                } else if (kt == lua.LUA_TNUMBER) {
                    var kb: [64]u8 = undefined;
                    const kn = lua.lua_tonumber(L, -1);
                    const kstr = if (@floor(kn) == kn and kn >= -9007199254740992.0 and kn <= 9007199254740992.0)
                        std.fmt.bufPrint(&kb, "{d}", .{@as(i64, @intFromFloat(kn))}) catch "0"
                    else
                        std.fmt.bufPrint(&kb, "{d}", .{kn}) catch "0";
                    try keys.append(alloc, try alloc.dupe(u8, kstr));
                }
            }

            if (keys.items.len == 0) {
                try out.appendSlice(alloc, "{}");
                return;
            }

            std.mem.sort([]const u8, keys.items, {}, struct {
                fn lessThan(_: void, a: []const u8, b: []const u8) bool {
                    return std.mem.order(u8, a, b) == .lt;
                }
            }.lessThan);

            try out.append(alloc, '{');
            var first = true;
            for (keys.items) |k| {
                lua.lua_pushlstring(L, k.ptr, k.len);
                lua.lua_rawget(L, abs_idx);
                if (lua.lua_isnil(L, -1)) {
                    // May happen when key came from numeric slot; try rawget integer fallback
                    lua.lua_pop(L, 1);
                    if (std.fmt.parseInt(lua.lua_Integer, k, 10)) |ik| {
                        lua.lua_pushinteger(L, ik);
                        lua.lua_rawget(L, abs_idx);
                    } else |_| {
                        lua.lua_pushnil(L);
                    }
                }
                if (lua.lua_isnil(L, -1)) {
                    lua.lua_pop(L, 1);
                    continue;
                }

                if (!first) try out.append(alloc, ',');
                first = false;
                if (indent > 0) try appendIndent(out, alloc, depth + 1, indent);
                try writeJsonString(out, alloc, k);
                try out.appendSlice(alloc, if (indent > 0) ": " else ":");
                try encodeValue(L, -1, out, alloc, depth + 1, indent);
                lua.lua_pop(L, 1);
            }
            if (!first and indent > 0) try appendIndent(out, alloc, depth, indent);
            try out.append(alloc, '}');
        },
        else => return error.UnsupportedType,
    }
}

fn pushDecodedNumber(L: ?*lua.lua_State, raw: []const u8) !void {
    if (std.mem.indexOfAny(u8, raw, ".eE") == null) {
        if (std.fmt.parseInt(i64, raw, 10)) |iv| {
            if (iv >= -9007199254740992 and iv <= 9007199254740992) {
                lua.lua_pushinteger(L, @intCast(iv));
                return;
            }
        } else |_| {}
    }
    const fv = std.fmt.parseFloat(f64, raw) catch return error.InvalidNumber;
    lua.lua_pushnumber(L, fv);
}

fn decodeIntoLua(
    L: ?*lua.lua_State,
    scanner: *std.json.Scanner,
    alloc: std.mem.Allocator,
    keep_null: bool,
    depth: usize,
) !void {
    if (depth >= MAX_DEPTH) return error.TooDeep;
    if (lua.lua_checkstack(L, 16) == 0) return error.TooDeep;

    const tok = try scanner.nextAlloc(alloc, .alloc_if_needed);
    switch (tok) {
        .null => {
            if (keep_null) pushNullSentinel(L) else lua.lua_pushnil(L);
        },
        .true => lua.lua_pushboolean(L, 1),
        .false => lua.lua_pushboolean(L, 0),
        .number => |s| try pushDecodedNumber(L, s),
        .allocated_number => |s| {
            defer alloc.free(s);
            try pushDecodedNumber(L, s);
        },
        .string => |s| lua.lua_pushlstring(L, s.ptr, s.len),
        .allocated_string => |s| {
            defer alloc.free(s);
            lua.lua_pushlstring(L, s.ptr, s.len);
        },
        .array_begin => {
            lua.lua_createtable(L, 0, 0);
            const arr_idx = lua.lua_gettop(L);
            markAsArray(L, arr_idx);
            var out_i: c_int = 1;
            while (true) {
                const next_tt = try scanner.peekNextTokenType();
                if (next_tt == .array_end) {
                    _ = try scanner.next();
                    break;
                }
                try decodeIntoLua(L, scanner, alloc, keep_null, depth + 1);
                lua.lua_rawseti(L, arr_idx, out_i);
                out_i += 1;
            }
        },
        .object_begin => {
            lua.lua_createtable(L, 0, 0);
            const obj_idx = lua.lua_gettop(L);
            while (true) {
                const next_tt = try scanner.peekNextTokenType();
                if (next_tt == .object_end) {
                    _ = try scanner.next();
                    break;
                }
                const key_tok = try scanner.nextAlloc(alloc, .alloc_if_needed);
                switch (key_tok) {
                    .string => |ks| lua.lua_pushlstring(L, ks.ptr, ks.len),
                    .allocated_string => |ks| {
                        defer alloc.free(ks);
                        lua.lua_pushlstring(L, ks.ptr, ks.len);
                    },
                    else => return error.SyntaxError,
                }
                try decodeIntoLua(L, scanner, alloc, keep_null, depth + 1);
                lua.lua_rawset(L, obj_idx);
            }
        },
        else => return error.SyntaxError,
    }
}

/// Json.encode(val, [opts]) -> jsonString
fn l_encode(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_gettop(L) < 1) {
        return lua.luaL_error(L, "usage: Json.encode(value, [opts])");
    }

    var indent: usize = 0;
    if (lua.lua_gettop(L) >= 2 and lua.lua_istable(L, 2)) {
        lua.lua_getfield(L, 2, "pretty");
        const pretty = lua.lua_toboolean(L, -1) != 0;
        lua.lua_pop(L, 1);
        if (pretty) indent = 2;
        lua.lua_getfield(L, 2, "indent");
        if (lua.lua_isnumber(L, -1) != 0) {
            const iv = lua.lua_tointeger(L, -1);
            if (iv > 0) indent = @intCast(@min(iv, 16));
        }
        lua.lua_pop(L, 1);
    }

    const alloc = std.heap.page_allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);

    encodeValue(L, 1, &out, alloc, 0, indent) catch |err| {
        return lua.luaL_error(L, "Json.encode failed: %s", @errorName(err).ptr);
    };

    lua.lua_pushlstring(L, out.items.ptr, out.items.len);
    return 1;
}

fn decodeImpl(L: ?*lua.lua_State, throw_on_err: bool) c_int {
    const alloc = std.heap.page_allocator;
    const bv = helpers.tryBytes(L, 1, alloc) orelse {
        if (throw_on_err) {
            return lua.luaL_error(L, "Json.decode expects string, Java byte[], or ByteBuffer");
        }
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "InvalidInputType");
        return 2;
    };
    defer bv.deinit(alloc);
    const input = bv.data;

    var keep_null = false;
    if (lua.lua_gettop(L) >= 2 and lua.lua_istable(L, 2)) {
        lua.lua_getfield(L, 2, "keepNull");
        keep_null = lua.lua_toboolean(L, -1) != 0;
        lua.lua_pop(L, 1);
    }

    var scanner = std.json.Scanner.initCompleteInput(alloc, input);
    defer scanner.deinit();

    const base_top = lua.lua_gettop(L);
    decodeIntoLua(L, &scanner, alloc, keep_null, 0) catch |err| {
        lua.lua_settop(L, base_top);
        if (throw_on_err) {
            return lua.luaL_error(L, "Json.decode failed: %s", @errorName(err).ptr);
        }
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, @errorName(err).ptr);
        return 2;
    };

    const tail = scanner.peekNextTokenType() catch |err| {
        lua.lua_settop(L, base_top);
        if (throw_on_err) {
            return lua.luaL_error(L, "Json.decode trailing tokens: %s", @errorName(err).ptr);
        }
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, @errorName(err).ptr);
        return 2;
    };
    if (tail != .end_of_document) {
        lua.lua_settop(L, base_top);
        if (throw_on_err) {
            return lua.luaL_error(L, "Json.decode failed: unexpected trailing tokens");
        }
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "unexpected trailing tokens");
        return 2;
    }

    return 1;
}

fn l_decode(L: ?*lua.lua_State) callconv(.c) c_int {
    return decodeImpl(L, true);
}

fn l_try_decode(L: ?*lua.lua_State) callconv(.c) c_int {
    return decodeImpl(L, false);
}

/// Json.array([tbl]) -> tbl (marked as JSON array even when empty)
fn l_array(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_gettop(L) >= 1 and !lua.lua_isnil(L, 1)) {
        lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
        lua.lua_pushvalue(L, 1);
    } else {
        lua.lua_createtable(L, 0, 0);
    }
    markAsArray(L, -1);
    return 1;
}

pub fn luaopen_json(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 6);
    const t = lua.lua_gettop(L);

    lua.lua_pushcfunction(L, l_encode);
    lua.lua_setfield(L, t, "encode");
    lua.lua_pushcfunction(L, l_decode);
    lua.lua_setfield(L, t, "decode");
    lua.lua_pushcfunction(L, l_try_decode);
    lua.lua_setfield(L, t, "tryDecode");
    lua.lua_pushcfunction(L, l_array);
    lua.lua_setfield(L, t, "array");

    pushNullSentinel(L);
    lua.lua_setfield(L, t, "null");

    return 1;
}

pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Json", luaopen_json);
}
