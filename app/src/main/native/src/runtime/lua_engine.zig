const std = @import("std");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");
const sync = @import("../core/sync.zig");
const hook_manager = @import("hook_manager.zig");
const repl_eval = @import("../repl/eval.zig");

const TAG: [*:0]const u8 = "Splyra";

var g_lua_lock: sync.RecursiveMutex = .{};
var g_L: ?*lua.struct_lua_State = null;
var g_last_init_error_buf: [512]u8 = @splat(0);
var g_last_init_error_len: usize = 0;

fn setLastInitError(err: []const u8) void {
    const n = @min(err.len, g_last_init_error_buf.len);
    if (n > 0) @memcpy(g_last_init_error_buf[0..n], err[0..n]);
    g_last_init_error_len = n;
}

pub fn getLastInitError() []const u8 {
    return g_last_init_error_buf[0..g_last_init_error_len];
}

pub fn lock() void {
    g_lua_lock.lock();
}

pub fn unlock() void {
    g_lua_lock.unlock();
}

pub fn getState() ?*lua.lua_State {
    return g_L;
}

/// 必须在持有 lock() 时调用；幂等创建全局唯一 LuaJIT 实例并绑定内置 print
pub fn initStateOnce() ?*lua.lua_State {
    if (g_L != null) return null;

    const L = lua.luaL_newstate() orelse return null;
    lua.luaL_openlibs(L);
    lua.lua_pushcfunction(L, luaPrint);
    lua.lua_setglobal(L, "print");
    g_L = L;
    return L;
}

/// 在持有 lock() 时加载并执行入口脚本，完成后若存在 onNativeInit() 则触发
pub fn runStartupScript(L: ?*lua.lua_State, script: []const u8) void {
    runStartupScriptNamed(L, script, "main.lua");
}

pub fn runStartupScriptNamed(L: ?*lua.lua_State, script: []const u8, chunk_name: [*:0]const u8) void {
    g_last_init_error_len = 0;
    if (script.len == 0) return;

    if (lua.luaL_loadbuffer(L, script.ptr, script.len, chunk_name) != lua.LUA_OK or
        lua.lua_pcall(L, 0, lua.LUA_MULTRET, 0) != lua.LUA_OK)
    {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        setLastInitError(err);
        log.e(TAG, "Lua init error: {s}", .{err});
        lua.lua_pop(L, 1);
        return;
    }

    _ = lua.lua_getglobal(L, "onNativeInit");
    if (lua.lua_isfunction(L, -1)) {
        if (lua.lua_pcall(L, 0, 0, 0) != lua.LUA_OK) {
            var err_len: usize = 0;
            const err_ptr = lua.lua_tolstring(L, -1, &err_len);
            const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
            setLastInitError(err);
            log.e(TAG, "onNativeInit error: {s}", .{err});
            lua.lua_pop(L, 1);
        }
    } else {
        lua.lua_pop(L, 1);
    }
}

/// 替换 Lua 全局 print()，同时输出到 Android Logcat 与当前线程的 REPL 捕获缓冲区
fn luaPrint(L: ?*lua.struct_lua_State) callconv(.c) c_int {
    // print() 内部会调用 __android_log_print / std.Io.Writer，防止在已 Hook libc 函数（如 strcmp/strlen）时无限递归
    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    var buffer: [4096]u8 = undefined;
    var pos: usize = 0;
    var truncated = false;

    const n: usize = @intCast(lua.lua_gettop(L) + 1);
    _ = lua.lua_getglobal(L, "tostring");

    for (1..n) |i| {
        lua.lua_pushvalue(L, -1);
        lua.lua_pushvalue(L, @intCast(i));
        _ = lua.lua_pcall(L, 1, 1, 0);

        var len: usize = 0;
        const str = lua.lua_tolstring(L, -1, &len);
        // 固定缓冲区写满时截断并标记，绝不能提前 break：否则下方的栈清理会错位（double-pop）
        const piece: []const u8 = if (str != null) str[0..len] else "<non-string>";
        const space = buffer.len - pos;
        if (piece.len <= space) {
            if (piece.len > 0) {
                @memcpy(buffer[pos..][0..piece.len], piece);
                pos += piece.len;
            }
        } else {
            if (space > 0) {
                @memcpy(buffer[pos..][0..space], piece[0..space]);
                pos = buffer.len;
            }
            truncated = true;
        }
        if (i + 1 < n) {
            if (pos < buffer.len) {
                buffer[pos] = ' ';
                pos += 1;
            } else {
                truncated = true;
            }
        }

        lua.lua_pop(L, 1);
    }

    lua.lua_pop(L, 1);
    if (truncated) {
        const suf = "... [truncated]";
        if (pos >= suf.len) {
            @memcpy(buffer[pos - suf.len .. pos], suf);
        }
    }
    const msg = buffer[0..pos];
    log.d(TAG, "{s}", .{msg});
    repl_eval.capturePrint(msg);
    return 0;
}

test "lua_engine basic evaluation" {
    const L = lua.luaL_newstate() orelse return error.LuaInitFailed;
    defer lua.lua_close(L);
    lua.luaL_openlibs(L);

    const code = "return 1000 + 337";
    try std.testing.expectEqual(@as(c_int, 0), lua.luaL_loadstring(L, code));
    try std.testing.expectEqual(@as(c_int, 0), lua.lua_pcall(L, 0, 1, 0));

    const result = lua.lua_tointeger(L, -1);
    try std.testing.expectEqual(@as(isize, 1337), @as(isize, @intCast(result)));
}
