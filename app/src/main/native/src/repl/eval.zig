const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");

const is_android = builtin.abi == .android or builtin.abi == .androideabi;

fn logErr(comptime fmt: []const u8, args: anytype) void {
    if (is_android) log.e("Splyra", fmt, args);
}

fn appendOut(out: *std.ArrayList(u8), alloc: std.mem.Allocator, data: []const u8) void {
    out.appendSlice(alloc, data) catch logErr("[REPL] evalLuaCode output buffer append failed (OOM, len={d})", .{data.len});
}

fn finishOut(out: *std.ArrayList(u8), alloc: std.mem.Allocator) []u8 {
    return out.toOwnedSlice(alloc) catch blk: {
        logErr("[REPL] evalLuaCode output toOwnedSlice failed (OOM)", .{});
        break :blk &.{};
    };
}

fn isLuaJitBytecode(code: []const u8) bool {
    return code.len >= 3 and code[0] == 0x1b and code[1] == 'L' and code[2] == 'J';
}

const EVAL_HOOK_STEP: c_int = 1_000_000;
const EVAL_MAX_TICKS: u32 = 200;
threadlocal var tl_eval_ticks: u32 = 0;

fn evalWatchdogHook(L: ?*lua.lua_State, _: [*c]lua.lua_Debug) callconv(.c) void {
    tl_eval_ticks +%= 1;
    if (tl_eval_ticks >= EVAL_MAX_TICKS) {
        _ = lua.luaL_error(L, "eval aborted: exceeded 200M Lua VM instructions (possible infinite loop)");
    }
}

// 只收集“当前正在执行 REPL 命令的线程”里产生的 print() 输出，
// 避免后台其他线程触发的 Hook 日志混进命令行终端里。
threadlocal var tl_capture_buf: ?*std.ArrayList(u8) = null;
threadlocal var tl_capture_alloc: std.mem.Allocator = undefined;

/// 供 lua_engine 的 print 实现调用
pub fn capturePrint(msg: []const u8) void {
    const buf = tl_capture_buf orelse return;
    buf.appendSlice(tl_capture_alloc, msg) catch {
        logErr("[REPL] capturePrint buffer append failed (OOM, len={d})", .{msg.len});
        return;
    };
    buf.append(tl_capture_alloc, '\n') catch {
        logErr("[REPL] capturePrint newline append failed (OOM)", .{});
        return;
    };
}

pub const EvalResult = struct {
    status: u8,
    output: []u8,
};

/// Frida 风格求值：先尝试 `"return " ++ code`，syntax error 时再按普通语句执行，并捕获返回值与 print 输出
pub fn evalLuaCode(L: ?*lua.lua_State, allocator: std.mem.Allocator, code: []const u8) EvalResult {
    var out: std.ArrayList(u8) = .empty;
    tl_capture_alloc = allocator;
    tl_capture_buf = &out;
    defer tl_capture_buf = null;

    const top_before = lua.lua_gettop(L);
    defer lua.lua_settop(L, top_before);

    var loaded = false;
    if (!isLuaJitBytecode(code)) {
        if (std.fmt.allocPrint(allocator, "return {s}", .{code})) |expr_code| {
            defer allocator.free(expr_code);
            if (lua.luaL_loadbuffer(L, expr_code.ptr, expr_code.len, "=repl") == lua.LUA_OK) {
                loaded = true;
            } else {
                lua.lua_settop(L, top_before);
            }
        } else |_| {}
    }

    if (!loaded) {
        if (lua.luaL_loadbuffer(L, code.ptr, code.len, "=repl") != lua.LUA_OK) {
            var err_len: usize = 0;
            const err_ptr = lua.lua_tolstring(L, -1, &err_len);
            const msg = if (err_ptr != null) err_ptr[0..err_len] else "syntax error";
            appendOut(&out, allocator, msg);
            return .{ .status = 1, .output = finishOut(&out, allocator) };
        }
    }

    const prev_hook = lua.lua_gethook(L);
    const prev_mask = lua.lua_gethookmask(L);
    const prev_count = lua.lua_gethookcount(L);
    tl_eval_ticks = 0;
    _ = lua.luaJIT_setmode(L, 0, lua.LUAJIT_MODE_ENGINE | lua.LUAJIT_MODE_OFF);
    defer _ = lua.luaJIT_setmode(L, 0, lua.LUAJIT_MODE_ENGINE | lua.LUAJIT_MODE_ON);
    _ = lua.lua_sethook(L, evalWatchdogHook, lua.LUA_MASKCOUNT, EVAL_HOOK_STEP);
    defer _ = lua.lua_sethook(L, prev_hook, prev_mask, prev_count);

    if (lua.lua_pcall(L, 0, lua.LUA_MULTRET, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const msg = if (err_ptr != null) err_ptr[0..err_len] else "runtime error";
        appendOut(&out, allocator, msg);
        return .{ .status = 1, .output = finishOut(&out, allocator) };
    }

    const top_after = lua.lua_gettop(L);
    if (top_after > top_before) {
        _ = lua.lua_getglobal(L, "__SPLYRA_REPL_FORMAT");
        if (!lua.lua_isfunction(L, -1)) {
            lua.lua_pop(L, 1);
            _ = lua.lua_getglobal(L, "tostring");
        }
        const fmt_idx = lua.lua_gettop(L);
        var i: c_int = top_before + 1;
        while (i <= top_after) : (i += 1) {
            if (i > top_before + 1) appendOut(&out, allocator, "\t");
            lua.lua_pushvalue(L, fmt_idx);
            lua.lua_pushvalue(L, i);
            if (lua.lua_pcall(L, 1, 1, 0) == lua.LUA_OK) {
                var rlen: usize = 0;
                const rptr = lua.lua_tolstring(L, -1, &rlen);
                if (rptr != null) appendOut(&out, allocator, rptr[0..rlen]);
            }
            lua.lua_settop(L, fmt_idx);
        }
    }

    while (out.items.len > 0 and out.items[out.items.len - 1] == '\n') {
        _ = out.pop();
    }

    return .{ .status = 0, .output = finishOut(&out, allocator) };
}

test "repl.evalLuaCode expression, statement and print capture" {
    const L = lua.luaL_newstate() orelse return error.LuaInitFailed;
    defer lua.lua_close(L);
    lua.luaL_openlibs(L);

    const alloc = std.testing.allocator;
    const r1 = evalLuaCode(L, alloc, "1 + 2");
    defer alloc.free(r1.output);
    try std.testing.expectEqual(@as(u8, 0), r1.status);
    try std.testing.expectEqualStrings("3", r1.output);

    const r2 = evalLuaCode(L, alloc, "x = 42");
    defer alloc.free(r2.output);
    try std.testing.expectEqual(@as(u8, 0), r2.status);

    const r3 = evalLuaCode(L, alloc, "x * 2");
    defer alloc.free(r3.output);
    try std.testing.expectEqualStrings("84", r3.output);
}

test "repl.evalLuaCode watchdog aborts infinite loop and recovers VM" {
    const L = lua.luaL_newstate() orelse return error.LuaInitFailed;
    defer lua.lua_close(L);
    lua.luaL_openlibs(L);

    const alloc = std.testing.allocator;
    const loop_res = evalLuaCode(L, alloc, "while true do end");
    defer alloc.free(loop_res.output);
    try std.testing.expectEqual(@as(u8, 1), loop_res.status);
    try std.testing.expect(std.mem.indexOf(u8, loop_res.output, "infinite loop") != null);

    const recover_res = evalLuaCode(L, alloc, "2 + 2");
    defer alloc.free(recover_res.output);
    try std.testing.expectEqual(@as(u8, 0), recover_res.status);
    try std.testing.expectEqualStrings("4", recover_res.output);
}
