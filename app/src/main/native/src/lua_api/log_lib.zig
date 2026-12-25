//! require("Log") 模块：分级 Logcat 输出、dump 与 Hexdump 工具
const std = @import("std");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");
const hook_manager = @import("../runtime/hook_manager.zig");
const crash_capture = @import("../runtime/crash_capture.zig");
const repl_eval = @import("../repl/eval.zig");
const memory = @import("../memory/mod.zig");
const helpers = @import("helpers.zig");

var g_tag_buf: [64]u8 = blk: {
    var b: [64]u8 = @splat(0);
    @memcpy(b[0..6], "Splyra");
    break :blk b;
};

fn currentTag() [*:0]const u8 {
    return @ptrCast(&g_tag_buf);
}

/// 注册 require("Log") 模块
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Log", luaopen_log);
}

pub fn luaopen_log(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 12);
    const t = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "v", .func = l_log_level(log.PRIO_VERBOSE) },
        .{ .name = "d", .func = l_log_level(log.PRIO_DEBUG) },
        .{ .name = "i", .func = l_log_level(log.PRIO_INFO) },
        .{ .name = "w", .func = l_log_level(log.PRIO_WARN) },
        .{ .name = "e", .func = l_log_level(log.PRIO_ERROR) },
        .{ .name = "setTag", .func = l_set_tag },
        .{ .name = "getTag", .func = l_get_tag },
        .{ .name = "getFile", .func = l_get_file },
        .{ .name = "setFile", .func = l_set_file },
        .{ .name = "dump", .func = l_log_dump },
        .{ .name = "hex", .func = l_hex },
        .{ .name = "hexdump", .func = l_hex },
        .{ .name = "hexString", .func = l_hex_string },
        .{ .name = "enableCrashCapture", .func = l_enable_crash_capture },
        .{ .name = "disableCrashCapture", .func = l_disable_crash_capture },
        .{ .name = "isCrashCaptureEnabled", .func = l_is_crash_capture_enabled },
    };
    for (funcs) |entry| {
        lua.lua_pushcfunction(L, entry.func);
        lua.lua_setfield(L, t, entry.name);
    }
    return 1;
}

fn emitMessage(prio: c_int, msg: []const u8) void {
    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    log.printRaw(prio, currentTag(), msg);
    repl_eval.capturePrint(msg);
}

fn l_log_level(comptime prio: c_int) lua.lua_CFunction {
    return struct {
        fn call(L: ?*lua.lua_State) callconv(.c) c_int {
            const allocator = std.heap.page_allocator;
            var out: std.ArrayList(u8) = .empty;
            defer out.deinit(allocator);

            const n: c_int = lua.lua_gettop(L);
            _ = lua.lua_getglobal(L, "tostring");
            const tos_idx = lua.lua_gettop(L);

            var i: c_int = 1;
            while (i <= n) : (i += 1) {
                lua.lua_pushvalue(L, tos_idx);
                lua.lua_pushvalue(L, i);
                if (lua.lua_pcall(L, 1, 1, 0) == lua.LUA_OK) {
                    var slen: usize = 0;
                    const sptr = lua.lua_tolstring(L, -1, &slen);
                    if (sptr != null) {
                        out.appendSlice(allocator, sptr[0..slen]) catch {};
                    }
                } else {
                    out.appendSlice(allocator, "<non-string>") catch {};
                }
                lua.lua_pop(L, 1);
                if (i < n) out.append(allocator, ' ') catch {};
            }
            lua.lua_pop(L, 1);

            emitMessage(prio, out.items);
            return 0;
        }
    }.call;
}

fn l_set_tag(L: ?*lua.lua_State) callconv(.c) c_int {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    if (len == 0 or len >= g_tag_buf.len) {
        return lua.luaL_error(L, "Log.setTag length must be 1..63");
    }
    @memcpy(g_tag_buf[0..len], ptr[0..len]);
    g_tag_buf[len] = 0;
    return 0;
}

fn l_get_tag(L: ?*lua.lua_State) callconv(.c) c_int {
    const span = std.mem.sliceTo(&g_tag_buf, 0);
    lua.lua_pushlstring(L, span.ptr, span.len);
    return 1;
}

fn l_get_file(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [512]u8 = undefined;
    const path = log.getFileSinkPath(&path_buf);
    if (path.len == 0) {
        lua.lua_pushnil(L);
    } else {
        lua.lua_pushlstring(L, path.ptr, path.len);
    }
    return 1;
}

fn l_set_file(L: ?*lua.lua_State) callconv(.c) c_int {
    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    if (lua.lua_gettop(L) == 0 or lua.lua_isnil(L, 1) or
        (lua.lua_type(L, 1) == lua.LUA_TBOOLEAN and lua.lua_toboolean(L, 1) == 0))
    {
        lua.lua_pushboolean(L, if (log.setFileSink(null)) 1 else 0);
        return 1;
    }

    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const ok = if (ptr == null or len == 0)
        log.setFileSink(null)
    else
        log.setFileSink(ptr[0..len]);
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    return 1;
}

fn l_log_dump(L: ?*lua.lua_State) callconv(.c) c_int {
    _ = lua.lua_getglobal(L, "dump");
    if (!lua.lua_isfunction(L, -1)) {
        lua.lua_pop(L, 1);
        return lua.luaL_error(L, "global dump() is not available");
    }
    lua.lua_pushvalue(L, 1);
    const argc: c_int = if (lua.lua_gettop(L) >= 4) blk: {
        lua.lua_pushvalue(L, 2);
        break :blk 2;
    } else 1;

    if (lua.lua_pcall(L, argc, 1, 0) != lua.LUA_OK) {
        return lua.luaL_error(L, "Log.dump failed: %s", lua.lua_tolstring(L, -1, null));
    }

    var len: usize = 0;
    const ptr = lua.lua_tolstring(L, -1, &len);
    if (ptr != null) {
        emitMessage(log.PRIO_DEBUG, ptr[0..len]);
    }
    lua.lua_pop(L, 1);
    return 0;
}

fn formatHexdump(allocator: std.mem.Allocator, base_addr: usize, bytes: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    const hex_chars = "0123456789abcdef";
    var offset: usize = 0;
    while (offset < bytes.len) : (offset += 16) {
        if (offset > 0) try out.append(allocator, '\n');

        const line_addr = base_addr +% offset;
        var addr_buf: [32]u8 = undefined;
        const addr_str = std.fmt.bufPrint(&addr_buf, "0x{x:0>8}  ", .{line_addr}) catch unreachable;
        try out.appendSlice(allocator, addr_str);

        const line_len = @min(@as(usize, 16), bytes.len - offset);
        for (0..16) |i| {
            if (i < line_len) {
                const b = bytes[offset + i];
                try out.append(allocator, hex_chars[b >> 4]);
                try out.append(allocator, hex_chars[b & 0x0f]);
                try out.append(allocator, ' ');
            } else {
                try out.appendSlice(allocator, "   ");
            }
            if (i == 7) try out.append(allocator, ' ');
        }

        try out.appendSlice(allocator, " |");
        for (0..line_len) |i| {
            const c = bytes[offset + i];
            try out.append(allocator, if (c >= 0x20 and c <= 0x7e) c else '.');
        }
        try out.append(allocator, '|');
    }
    return out.toOwnedSlice(allocator);
}

fn buildHexDumpFromArgs(L: ?*lua.lua_State, allocator: std.mem.Allocator) ?[]u8 {
    // 若第 1 个参数是字符串，优先识别是否为 "0x..." 十六进制地址；否则按原始字节流处理；
    // 若第 1 个参数是 Java byte[] 或 ByteBuffer，也直接按字节流转储。
    var raw_view: ?helpers.ByteView = null;
    defer if (raw_view) |v| v.deinit(allocator);
    var base_addr: usize = 0;

    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var slen: usize = 0;
        const sptr = lua.lua_tolstring(L, 1, &slen);
        const s = if (sptr != null) sptr[0..slen] else "";
        if (std.mem.startsWith(u8, s, "0x") or std.mem.startsWith(u8, s, "0X")) {
            base_addr = helpers.checkAddr(L, 1) orelse return null;
        } else {
            raw_view = .{ .data = s };
        }
    } else if (helpers.tryBytes(L, 1, allocator)) |bv| {
        raw_view = bv;
    } else {
        base_addr = helpers.checkAddr(L, 1) orelse return null;
    }

    if (raw_view) |bv| {
        const bytes = bv.data;
        const dump_len: usize = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) blk: {
            const req = lua.luaL_checkinteger(L, 2);
            if (req <= 0) return allocator.dupe(u8, "") catch null;
            break :blk @min(@as(usize, @intCast(req)), bytes.len);
        } else bytes.len;
        if (dump_len == 0) return allocator.dupe(u8, "") catch null;
        return formatHexdump(allocator, 0, bytes[0..dump_len]) catch null;
    }

    if (base_addr == 0) return null;
    const req_len: isize = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2))
        @intCast(lua.luaL_checkinteger(L, 2))
    else
        64;
    if (req_len <= 0 or req_len > 64 * 1024) return null;
    const len: usize = @intCast(req_len);

    const buf = allocator.alloc(u8, len) catch return null;
    defer allocator.free(buf);

    if (!memory.io.readBytesSafe(base_addr, buf)) {
        return null;
    }
    return formatHexdump(allocator, base_addr, buf) catch null;
}

/// Log.hex(ptr_or_bytes, [len=64])：安全读取内存并按 16 字节经典十六进制+ASCII 打印到 Logcat 与 REPL
pub fn l_hex(L: ?*lua.lua_State) callconv(.c) c_int {
    const allocator = std.heap.page_allocator;
    const formatted = buildHexDumpFromArgs(L, allocator) orelse {
        var err_buf: [96]u8 = undefined;
        if (helpers.checkAddr(L, 1)) |addr| {
            const msg = std.fmt.bufPrint(&err_buf, "[Log.hex] unreadable address: 0x{x}", .{addr}) catch "[Log.hex] unreadable";
            emitMessage(log.PRIO_WARN, msg);
        } else {
            emitMessage(log.PRIO_WARN, "[Log.hex] invalid pointer or length");
        }
        return 0;
    };
    defer allocator.free(formatted);

    // 逐块/整段输出，避免超长文本被 Android Logcat 单条截断
    var it = std.mem.splitScalar(u8, formatted, '\n');
    while (it.next()) |line| {
        if (line.len > 0) {
            hook_manager.enterLibcBypass();
            log.printRaw(log.PRIO_DEBUG, currentTag(), line);
            hook_manager.leaveLibcBypass();
        }
    }
    repl_eval.capturePrint(formatted);
    return 0;
}

/// Log.hexString(ptr_or_bytes, [len=64]) -> string | nil
fn l_hex_string(L: ?*lua.lua_State) callconv(.c) c_int {
    const allocator = std.heap.page_allocator;
    const formatted = buildHexDumpFromArgs(L, allocator) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    defer allocator.free(formatted);
    lua.lua_pushlstring(L, formatted.ptr, formatted.len);
    return 1;
}

/// Log.enableCrashCapture([opts]) -> boolean, err?
/// opts = { signals?: (string|integer)[], trap?: boolean, maxFrames?: integer (0..16, default 8) }
fn l_enable_crash_capture(L: ?*lua.lua_State) callconv(.c) c_int {
    var cfg: crash_capture.Config = .{};
    if (lua.lua_gettop(L) >= 1 and !lua.lua_isnil(L, 1)) {
        if (!lua.lua_istable(L, 1)) {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, "Log.enableCrashCapture expects an optional opts table");
            return 2;
        }

        lua.lua_getfield(L, 1, "trap");
        if (!lua.lua_isnil(L, -1) and lua.lua_toboolean(L, -1) != 0) {
            cfg.mask |= crash_capture.MASK_SIGTRAP;
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 1, "maxFrames");
        if (!lua.lua_isnil(L, -1)) {
            if (lua.lua_type(L, -1) != lua.LUA_TNUMBER) {
                lua.lua_pop(L, 1);
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, "opts.maxFrames must be an integer between 0 and 16");
                return 2;
            }
            const mf = lua.lua_tointeger(L, -1);
            if (mf < 0 or mf > crash_capture.MAX_BACKTRACE_FRAMES) {
                lua.lua_pop(L, 1);
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, "opts.maxFrames must be an integer between 0 and 16");
                return 2;
            }
            cfg.max_frames = @intCast(mf);
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 1, "signals");
        if (!lua.lua_isnil(L, -1)) {
            if (!lua.lua_istable(L, -1)) {
                lua.lua_pop(L, 1);
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, "opts.signals must be an array of signal names or numbers");
                return 2;
            }
            const sig_tbl = lua.lua_gettop(L);
            const n = lua.lua_objlen(L, sig_tbl);
            var mask: u32 = 0;
            var idx: usize = 1;
            while (idx <= n) : (idx += 1) {
                lua.lua_rawgeti(L, sig_tbl, @intCast(idx));
                const ty = lua.lua_type(L, -1);
                const bit: ?u32 = if (ty == lua.LUA_TSTRING) blk: {
                    var slen: usize = 0;
                    const sptr = lua.lua_tolstring(L, -1, &slen);
                    break :blk if (sptr != null) crash_capture.signalBitForName(sptr[0..slen]) else null;
                } else if (ty == lua.LUA_TNUMBER) blk: {
                    const num = lua.lua_tointeger(L, -1);
                    break :blk crash_capture.signalBitForNumber(@intCast(num));
                } else null;
                lua.lua_pop(L, 1);
                if (bit) |b| {
                    mask |= b;
                } else {
                    lua.lua_pop(L, 1);
                    lua.lua_pushboolean(L, 0);
                    lua.lua_pushstring(L, "unsupported signal in opts.signals (allowed: SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGFPE, SIGTRAP)");
                    return 2;
                }
            }
            cfg.mask = mask;
        }
        lua.lua_pop(L, 1);
    }

    crash_capture.enable(cfg) catch |err| {
        const msg: [*:0]const u8 = switch (err) {
            error.EmptySignalSet => "signal set cannot be empty",
            error.SigactionFailed => "sigaction failed while installing crash capture",
        };
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, msg);
        return 2;
    };
    lua.lua_pushboolean(L, 1);
    return 1;
}

/// Log.disableCrashCapture() -> boolean
fn l_disable_crash_capture(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushboolean(L, if (crash_capture.disable()) 1 else 0);
    return 1;
}

/// Log.isCrashCaptureEnabled() -> boolean
fn l_is_crash_capture_enabled(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushboolean(L, if (crash_capture.isEnabled()) 1 else 0);
    return 1;
}
