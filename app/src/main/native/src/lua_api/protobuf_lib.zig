//! require("Protobuf") 模块：无 Schema Protobuf Wire Format 递归解码与格式化打印
const std = @import("std");
const lua = @import("../head/luajit.zig");
const helpers = @import("helpers.zig");
const wire = @import("../core/protobuf_wire.zig");

const allocator = std.heap.page_allocator;
const HEX_CHARS = "0123456789abcdef";

const DecodeOpts = struct {
    recursive: bool = true,
    max_depth: usize = 8,
    as_map: bool = false,
};

fn parseOpts(L: ?*lua.lua_State, idx: c_int) DecodeOpts {
    var out = DecodeOpts{};
    if (lua.lua_gettop(L) < idx or !lua.lua_istable(L, idx)) return out;

    lua.lua_getfield(L, idx, "recursive");
    if (!lua.lua_isnil(L, -1)) out.recursive = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);

    lua.lua_getfield(L, idx, "asMap");
    if (!lua.lua_isnil(L, -1)) out.as_map = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);

    lua.lua_getfield(L, idx, "maxDepth");
    if (lua.lua_isnumber(L, -1) != 0) {
        const md = lua.lua_tointeger(L, -1);
        if (md >= 0 and md <= 32) out.max_depth = @intCast(md);
    }
    lua.lua_pop(L, 1);

    return out;
}

fn pushHexString(L: ?*lua.lua_State, bytes: []const u8, truncate_at: ?usize) void {
    const cap = if (truncate_at) |t| @min(bytes.len, t) else bytes.len;
    const truncated = bytes.len > cap;
    const out_len = cap * 2 + @as(usize, if (truncated) 3 else 0);
    const buf = allocator.alloc(u8, out_len) catch {
        lua.lua_pushstring(L, "");
        return;
    };
    defer allocator.free(buf);
    for (bytes[0..cap], 0..) |b, i| {
        buf[i * 2] = HEX_CHARS[b >> 4];
        buf[i * 2 + 1] = HEX_CHARS[b & 0x0f];
    }
    if (truncated) {
        buf[cap * 2 ..][0..3].* = "...".*;
    }
    lua.lua_pushlstring(L, buf.ptr, buf.len);
}

fn pushU64Hex(L: ?*lua.lua_State, val: u64) void {
    var buf: [32]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "0x{x}", .{val}) catch "0x0";
    lua.lua_pushlstring(L, s.ptr, s.len);
}

fn insertMapEntry(L: ?*lua.lua_State, map_idx: c_int, field_num: u64) void {
    // stack top has entry table
    const key_int: lua.lua_Integer = if (field_num <= @as(u64, std.math.maxInt(i32)))
        @intCast(field_num)
    else
        return;

    lua.lua_pushinteger(L, key_int);
    lua.lua_rawget(L, map_idx);
    if (lua.lua_isnil(L, -1)) {
        lua.lua_pop(L, 1);
        lua.lua_pushinteger(L, key_int);
        lua.lua_pushvalue(L, -2); // duplicate entry
        lua.lua_rawset(L, map_idx);
        lua.lua_pop(L, 1); // pop original entry
        return;
    }

    // Existing slot: check whether it's already an array (has [1]) or single entry table (has .field)
    const existing_idx = lua.lua_gettop(L);
    lua.lua_getfield(L, existing_idx, "field");
    const is_single_entry = !lua.lua_isnil(L, -1);
    lua.lua_pop(L, 1);

    if (is_single_entry) {
        // Convert single entry into 2-element array { existing, new }
        lua.lua_createtable(L, 2, 0);
        const arr_idx = lua.lua_gettop(L);
        lua.lua_pushvalue(L, existing_idx);
        lua.lua_rawseti(L, arr_idx, 1);
        lua.lua_pushvalue(L, existing_idx - 1); // new entry
        lua.lua_rawseti(L, arr_idx, 2);

        lua.lua_pushinteger(L, key_int);
        lua.lua_pushvalue(L, arr_idx);
        lua.lua_rawset(L, map_idx);
        lua.lua_pop(L, 3); // pop arr, existing, new entry
    } else {
        // Already an array
        const cur_len = lua.lua_objlen(L, existing_idx);
        lua.lua_pushvalue(L, existing_idx - 1);
        lua.lua_rawseti(L, existing_idx, @intCast(cur_len + 1));
        lua.lua_pop(L, 2); // pop existing array, new entry
    }
}

fn decodeIntoLuaTable(
    L: ?*lua.lua_State,
    bytes: []const u8,
    depth: usize,
    opts: DecodeOpts,
) wire.WireError!void {
    if (bytes.len == 0) return error.EmptyInput;

    lua.lua_createtable(L, 0, 8);
    const out_idx = lua.lua_gettop(L);
    errdefer lua.lua_settop(L, out_idx - 1);

    var pos: usize = 0;
    var arr_i: lua.lua_Integer = 1;
    while (pos < bytes.len) {
        const tag = try wire.readVarint(bytes, &pos);
        const wire_t: u3 = @truncate(tag & 0x07);
        const field_num = tag >> 3;
        if (field_num == 0 or field_num > wire.MAX_FIELD_NUMBER) return error.InvalidFieldNumber;

        lua.lua_createtable(L, 0, 6);
        const item_idx = lua.lua_gettop(L);

        lua.lua_pushnumber(L, @floatFromInt(field_num));
        lua.lua_setfield(L, item_idx, "field");
        lua.lua_pushinteger(L, @intCast(wire_t));
        lua.lua_setfield(L, item_idx, "wire");

        switch (wire_t) {
            wire.WIRE_VARINT => {
                const v = try wire.readVarint(bytes, &pos);
                const sv = wire.zigzagDecode64(v);
                lua.lua_pushstring(L, "varint");
                lua.lua_setfield(L, item_idx, "wireName");
                lua.lua_pushnumber(L, @floatFromInt(v));
                lua.lua_setfield(L, item_idx, "value");
                lua.lua_pushnumber(L, @floatFromInt(sv));
                lua.lua_setfield(L, item_idx, "sint");
                pushU64Hex(L, v);
                lua.lua_setfield(L, item_idx, "hex");
                if (v > 9_007_199_254_740_992) {
                    var ubuf: [32]u8 = undefined;
                    const us = std.fmt.bufPrint(&ubuf, "{d}", .{v}) catch "0";
                    lua.lua_pushlstring(L, us.ptr, us.len);
                    lua.lua_setfield(L, item_idx, "u64");
                }
            },
            wire.WIRE_FIXED64 => {
                if (bytes.len - pos < 8) return error.TruncatedPayload;
                const raw8 = bytes[pos..][0..8];
                const u = std.mem.readInt(u64, raw8, .little);
                const f: f64 = @bitCast(u);
                pos += 8;

                lua.lua_pushstring(L, "fixed64");
                lua.lua_setfield(L, item_idx, "wireName");
                lua.lua_pushnumber(L, @floatFromInt(u));
                lua.lua_setfield(L, item_idx, "value");
                lua.lua_pushnumber(L, f);
                lua.lua_setfield(L, item_idx, "f64");
                pushU64Hex(L, u);
                lua.lua_setfield(L, item_idx, "hex");
                lua.lua_pushlstring(L, raw8.ptr, raw8.len);
                lua.lua_setfield(L, item_idx, "raw");
            },
            wire.WIRE_BYTES => {
                const len_u64 = try wire.readVarint(bytes, &pos);
                if (len_u64 > bytes.len - pos) return error.TruncatedPayload;
                const sub_len: usize = @intCast(len_u64);
                const sub = bytes[pos..][0..sub_len];
                pos += sub_len;

                lua.lua_pushstring(L, "bytes");
                lua.lua_setfield(L, item_idx, "wireName");
                lua.lua_pushinteger(L, @intCast(sub_len));
                lua.lua_setfield(L, item_idx, "len");
                lua.lua_pushlstring(L, sub.ptr, sub.len);
                lua.lua_setfield(L, item_idx, "raw");
                pushHexString(L, sub, 256);
                lua.lua_setfield(L, item_idx, "hex");

                if (wire.isLikelyUtf8Text(sub)) {
                    lua.lua_pushlstring(L, sub.ptr, sub.len);
                    lua.lua_setfield(L, item_idx, "utf8");
                } else if (opts.recursive and depth < opts.max_depth and wire.isStrictProtobuf(sub, depth + 1, opts.max_depth)) {
                    try decodeIntoLuaTable(L, sub, depth + 1, opts);
                    lua.lua_setfield(L, item_idx, "message");
                }
            },
            wire.WIRE_FIXED32 => {
                if (bytes.len - pos < 4) return error.TruncatedPayload;
                const raw4 = bytes[pos..][0..4];
                const u = std.mem.readInt(u32, raw4, .little);
                const si: i32 = @bitCast(u);
                const f: f32 = @bitCast(u);
                pos += 4;

                lua.lua_pushstring(L, "fixed32");
                lua.lua_setfield(L, item_idx, "wireName");
                lua.lua_pushnumber(L, @floatFromInt(u));
                lua.lua_setfield(L, item_idx, "value");
                lua.lua_pushinteger(L, @intCast(si));
                lua.lua_setfield(L, item_idx, "i32");
                lua.lua_pushnumber(L, @floatCast(f));
                lua.lua_setfield(L, item_idx, "f32");
                pushU64Hex(L, u);
                lua.lua_setfield(L, item_idx, "hex");
                lua.lua_pushlstring(L, raw4.ptr, raw4.len);
                lua.lua_setfield(L, item_idx, "raw");
            },
            else => return error.UnsupportedWireType,
        }

        if (opts.as_map) {
            insertMapEntry(L, out_idx, field_num);
        } else {
            lua.lua_rawseti(L, out_idx, @intCast(arr_i));
            arr_i += 1;
        }
    }
}

fn pushWireError(L: ?*lua.lua_State, err: wire.WireError) c_int {
    const msg: [*:0]const u8 = switch (err) {
        error.EmptyInput => "Protobuf input is empty",
        error.TruncatedVarint => "Protobuf truncated varint",
        error.VarintOverflow => "Protobuf varint overflow (>10 bytes)",
        error.InvalidFieldNumber => "Protobuf invalid field number (0 or > 2^29-1)",
        error.UnsupportedWireType => "Protobuf unsupported wire type",
        error.TruncatedPayload => "Protobuf truncated length-delimited or fixed payload",
        error.OutOfMemory => "Protobuf out of memory",
    };
    lua.lua_pushnil(L);
    lua.lua_pushstring(L, msg);
    return 2;
}

/// Protobuf.decodeRaw(bytes, [opts]) -> table | (nil, err)
fn l_decode_raw(L: ?*lua.lua_State) callconv(.c) c_int {
    var blen: usize = 0;
    const bptr = lua.luaL_checklstring(L, 1, &blen);
    const bytes: []const u8 = if (bptr != null and blen > 0) bptr[0..blen] else "";
    const opts = parseOpts(L, 2);

    decodeIntoLuaTable(L, bytes, 0, opts) catch |err| {
        return pushWireError(L, err);
    };
    return 1;
}

/// Protobuf.format(bytes, [opts]) -> formatted string | (nil, err)
fn l_format_raw_c(L: ?*lua.lua_State) callconv(.c) c_int {
    var blen: usize = 0;
    const bptr = lua.luaL_checklstring(L, 1, &blen);
    const bytes: []const u8 = if (bptr != null and blen > 0) bptr[0..blen] else "";
    const opts = parseOpts(L, 2);

    const out = wire.formatRawAlloc(allocator, bytes, opts.recursive, opts.max_depth) catch |err| switch (err) {
        error.EmptyInput,
        error.TruncatedVarint,
        error.VarintOverflow,
        error.InvalidFieldNumber,
        error.UnsupportedWireType,
        error.TruncatedPayload,
        error.OutOfMemory,
        => |we| return pushWireError(L, we),
        else => {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "Protobuf format failed");
            return 2;
        },
    };
    defer allocator.free(out);
    lua.lua_pushlstring(L, out.ptr, out.len);
    return 1;
}

/// Protobuf.isProtobuf(bytes) -> boolean
fn l_is_protobuf(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_type(L, 1) != lua.LUA_TSTRING) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var blen: usize = 0;
    const bptr = lua.lua_tolstring(L, 1, &blen);
    const bytes: []const u8 = if (bptr != null and blen > 0) bptr[0..blen] else "";
    lua.lua_pushboolean(L, if (wire.isProtobufHeuristic(bytes)) 1 else 0);
    return 1;
}

const LUA_PROTOBUF_FORMAT =
    \\local Protobuf = ...
    \\local function escapeText(s)
    \\    return (tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t"))
    \\end
    \\local function appendIndent(out, depth, text)
    \\    out[#out + 1] = string.rep("  ", depth) .. text
    \\end
    \\local function formatEntry(out, entry, depth)
    \\    if type(entry) ~= "table" then return end
    \\    local f = tostring(entry.field or "?")
    \\    local w = entry.wire
    \\    if w == 0 then
    \\        local extra = ""
    \\        if entry.sint ~= nil and entry.sint ~= entry.value then
    \\            extra = string.format(" (sint=%s, hex=%s)", tostring(entry.sint), tostring(entry.hex or ""))
    \\        elseif entry.hex then
    \\            extra = string.format(" (hex=%s)", tostring(entry.hex))
    \\        end
    \\        appendIndent(out, depth, string.format("%s: %s%s", f, tostring(entry.u64 or entry.value), extra))
    \\    elseif w == 1 then
    \\        appendIndent(out, depth, string.format("%s: %s (f64=%s)", f, tostring(entry.hex or entry.value), tostring(entry.f64)))
    \\    elseif w == 5 then
    \\        appendIndent(out, depth, string.format("%s: %s (u32=%s, f32=%s)", f, tostring(entry.hex or entry.value), tostring(entry.value), tostring(entry.f32)))
    \\    elseif w == 2 then
    \\        if type(entry.utf8) == "string" then
    \\            appendIndent(out, depth, string.format('%s: "%s"', f, escapeText(entry.utf8)))
    \\        elseif type(entry.message) == "table" then
    \\            appendIndent(out, depth, f .. " {")
    \\            local sub = entry.message
    \\            if #sub > 0 then
    \\                for i = 1, #sub do formatEntry(out, sub[i], depth + 1) end
    \\            else
    \\                local keys = {}
    \\                for k in pairs(sub) do keys[#keys + 1] = k end
    \\                table.sort(keys, function(a, b) return tonumber(a) < tonumber(b) end)
    \\                for _, k in ipairs(keys) do
    \\                    local v = sub[k]
    \\                    if type(v) == "table" and v.field ~= nil then formatEntry(out, v, depth + 1)
    \\                    elseif type(v) == "table" then for _, it in ipairs(v) do formatEntry(out, it, depth + 1) end end
    \\                end
    \\            end
    \\            appendIndent(out, depth, "}")
    \\        else
    \\            appendIndent(out, depth, string.format("%s: <bytes len=%s hex=%s>", f, tostring(entry.len or 0), tostring(entry.hex or "")))
    \\        end
    \\    end
    \\end
    \\function Protobuf.format(bytesOrDecoded, opts)
    \\    if type(bytesOrDecoded) == "string" then
    \\        return Protobuf._formatBytes(bytesOrDecoded, opts)
    \\    end
    \\    if type(bytesOrDecoded) ~= "table" then
    \\        return nil, "Protobuf.format expects raw bytes string or decoded table"
    \\    end
    \\    local out = {}
    \\    if #bytesOrDecoded > 0 then
    \\        for i = 1, #bytesOrDecoded do formatEntry(out, bytesOrDecoded[i], 0) end
    \\    else
    \\        local keys = {}
    \\        for k in pairs(bytesOrDecoded) do keys[#keys + 1] = k end
    \\        table.sort(keys, function(a, b) return (tonumber(a) or 0) < (tonumber(b) or 0) end)
    \\        for _, k in ipairs(keys) do
    \\            local v = bytesOrDecoded[k]
    \\            if type(v) == "table" and v.field ~= nil then
    \\                formatEntry(out, v, 0)
    \\            elseif type(v) == "table" then
    \\                for _, it in ipairs(v) do formatEntry(out, it, 0) end
    \\            end
    \\        end
    \\    end
    \\    return table.concat(out, "\n") .. "\n"
    \\end
    \\Protobuf.dump = Protobuf.format
;

pub fn luaopen_protobuf(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 8);
    const t = lua.lua_gettop(L);

    lua.lua_pushcfunction(L, l_decode_raw);
    lua.lua_setfield(L, t, "decodeRaw");
    lua.lua_pushcfunction(L, l_format_raw_c);
    lua.lua_setfield(L, t, "_formatBytes");
    lua.lua_pushcfunction(L, l_is_protobuf);
    lua.lua_setfield(L, t, "isProtobuf");

    if (lua.luaL_loadbuffer(L, LUA_PROTOBUF_FORMAT.ptr, LUA_PROTOBUF_FORMAT.len, "@splyra/protobuf.lua") == lua.LUA_OK) {
        lua.lua_pushvalue(L, t);
        if (lua.lua_pcall(L, 1, 0, 0) != lua.LUA_OK) {
            return lua.lua_error(L);
        }
    } else {
        return lua.lua_error(L);
    }

    return 1;
}

pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Protobuf", luaopen_protobuf);
}
