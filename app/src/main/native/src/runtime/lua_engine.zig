const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const bionic = @import("../head/bionic.zig");
const log = @import("../libs/log.zig");
const sync = @import("../core/sync.zig");
const hook_manager = @import("hook_manager.zig");
const repl_eval = @import("../repl/eval.zig");

const TAG: [*:0]const u8 = "Splyra";
const is_android = builtin.abi == .android or builtin.abi == .androideabi;
const MAX_PRINT_BYTES: usize = 2 * 1024 * 1024;

var g_lua_lock: sync.RecursiveMutex = .{};
var g_L: ?*lua.struct_lua_State = null;
var g_last_init_error_buf: [512]u8 = @splat(0);
var g_last_init_error_len: usize = 0;

var g_tls_key: bionic.pthread_key_t = 0;
var g_tls_key_ready: bool = false;
var g_retired_lock: sync.SpinLock = .{};
var g_retired_refs: [1024]c_int = @splat(0);
var g_retired_len: usize = 0;
var g_retired_count: usize = 0;

threadlocal var tl_co: ?*lua.lua_State = null;
threadlocal var tl_co_main: ?*lua.lua_State = null;

fn threadExitDestructor(raw: ?*anyopaque) callconv(.c) void {
    tl_co = null;
    tl_co_main = null;
    const ptr = raw orelse return;
    const ref_usize = @intFromPtr(ptr);
    if (ref_usize == 0 or ref_usize > std.math.maxInt(c_int)) return;
    const ref: c_int = @intCast(ref_usize);
    if (ref <= 0) return;

    // 严禁在 pthread 退出析构里获取 g_lua_lock，防止与持有 Lua 锁的线程死锁
    g_retired_lock.lock();
    if (g_retired_len < g_retired_refs.len) {
        g_retired_refs[g_retired_len] = ref;
        g_retired_len += 1;
        @atomicStore(usize, &g_retired_count, g_retired_len, .release);
    }
    g_retired_lock.unlock();
}

fn drainRetiredThreadsLocked(main_L: *lua.lua_State) void {
    if (@atomicLoad(usize, &g_retired_count, .acquire) == 0) return;
    var batch: [64]c_int = undefined;
    while (true) {
        var n: usize = 0;
        g_retired_lock.lock();
        while (g_retired_len > 0 and n < batch.len) {
            g_retired_len -= 1;
            batch[n] = g_retired_refs[g_retired_len];
            n += 1;
        }
        @atomicStore(usize, &g_retired_count, g_retired_len, .release);
        g_retired_lock.unlock();

        if (n == 0) break;
        for (batch[0..n]) |ref| {
            lua.luaL_unref(main_L, lua.LUA_REGISTRYINDEX, ref);
        }
    }
}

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

pub fn unlockAll() usize {
    return g_lua_lock.unlockAll();
}

pub fn relockAll(saved: usize) void {
    g_lua_lock.relockAll(saved);
}

pub fn getState() ?*lua.lua_State {
    return g_L;
}

/// 必须在持有 lock() 时调用；为每个 OS 线程分配独立 LuaJIT 协程，避免跨 unlockAll/relockAll 共享栈与 cframe
pub fn getThreadState() ?*lua.lua_State {
    const main_L = g_L orelse return null;
    drainRetiredThreadsLocked(main_L);

    if (tl_co_main == main_L) {
        if (tl_co) |co| return co;
    }

    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    if (!g_tls_key_ready) {
        g_tls_key_ready = (bionic.pthread_key_create(&g_tls_key, threadExitDestructor) == 0);
    }

    if (lua.lua_checkstack(main_L, 2) == 0) return main_L;
    const co = lua.lua_newthread(main_L) orelse return main_L;
    const ref = lua.luaL_ref(main_L, lua.LUA_REGISTRYINDEX);
    if (ref == lua.LUA_NOREF or ref == lua.LUA_REFNIL) return main_L;

    tl_co = co;
    tl_co_main = main_L;
    if (g_tls_key_ready and ref > 0) {
        _ = bionic.pthread_setspecific(g_tls_key, @ptrFromInt(@as(usize, @intCast(ref))));
    }
    return co;
}

/// 必须在持有 lock() 时调用；幂等创建全局唯一 LuaJIT 实例并绑定内置 print
pub fn initStateOnce() ?*lua.lua_State {
    if (g_L != null) return null;

    const L = lua.luaL_newstate() orelse return null;
    lua.luaL_openlibs(L);
    lua.lua_pushcfunction(L, luaPrint);
    lua.lua_setglobal(L, "print");
    g_L = L;
    if (!g_tls_key_ready) {
        g_tls_key_ready = (bionic.pthread_key_create(&g_tls_key, threadExitDestructor) == 0);
    }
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

/// 替换 Lua 全局 print()，同时输出到 Android Logcat（自动分段）、会话日志文件与当前线程的 REPL 捕获缓冲区
fn luaPrint(L: ?*lua.struct_lua_State) callconv(.c) c_int {
    // print() 内部会调用 __android_log_print / page_allocator，防止在已 Hook libc 函数时无限递归
    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    const allocator = std.heap.page_allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);
    var truncated = false;

    const n: usize = @intCast(lua.lua_gettop(L) + 1);
    _ = lua.lua_getglobal(L, "tostring");

    for (1..n) |i| {
        lua.lua_pushvalue(L, -1);
        lua.lua_pushvalue(L, @intCast(i));
        const call_ok = lua.lua_pcall(L, 1, 1, 0) == lua.LUA_OK;

        var len: usize = 0;
        const str = if (call_ok) lua.lua_tolstring(L, -1, &len) else null;
        // 即使达到安全上限也必须继续完成栈清理，避免 double-pop
        const piece: []const u8 = if (str != null) str[0..len] else "<non-string>";
        if (!truncated) {
            const avail = MAX_PRINT_BYTES -| out.items.len;
            if (piece.len <= avail) {
                out.appendSlice(allocator, piece) catch {
                    truncated = true;
                };
            } else {
                if (avail > 0) {
                    out.appendSlice(allocator, piece[0..avail]) catch {};
                }
                truncated = true;
            }
        }
        if (i + 1 < n and !truncated) {
            if (out.items.len < MAX_PRINT_BYTES) {
                out.append(allocator, ' ') catch {
                    truncated = true;
                };
            } else {
                truncated = true;
            }
        }

        lua.lua_pop(L, 1);
    }

    lua.lua_pop(L, 1);
    if (truncated) {
        out.appendSlice(allocator, "... [truncated at 2MB]") catch {};
    }
    const msg = out.items;
    if (is_android) log.printRaw(log.PRIO_DEBUG, TAG, msg);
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
