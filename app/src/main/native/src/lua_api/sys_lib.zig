//! require("Sys") 模块：OS/架构/进程信息、休眠、异步线程与 Android 主线程调度
const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const bionic = @import("../head/bionic.zig");
const jni = @import("../head/jni.zig");
const log = @import("../libs/log.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
const memory = @import("../memory/mod.zig");
const helpers = @import("helpers.zig");

const TAG: [*:0]const u8 = "Splyra";
const is_android = builtin.abi == .android or builtin.abi == .androideabi;

var g_jvm: [*c]jni.JavaVM = null;
var g_module_cls: jni.jclass = null;
var g_post_main_mid: jni.jmethodID = null;

/// 在 SplyraModule.nativeStartEngine 中保存 JavaVM 与 postMainCallback 静态方法 ID
pub fn initJniBridge(env: [*c]jni.JNIEnv, thiz: jni.jobject) void {
    if (g_jvm != null and g_module_cls != null and g_post_main_mid != null) return;

    var vm: [*c]jni.JavaVM = null;
    if (env.*.*.GetJavaVM.?(env, &vm) != jni.JNI_OK or vm == null) return;

    const local_cls = env.*.*.GetObjectClass.?(env, thiz) orelse return;
    const global_cls = env.*.*.NewGlobalRef.?(env, local_cls);
    env.*.*.DeleteLocalRef.?(env, local_cls);
    if (global_cls == null) return;

    const mid = env.*.*.GetStaticMethodID.?(env, global_cls, "postMainCallback", "(I)V");
    if (mid == null) {
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        env.*.*.DeleteGlobalRef.?(env, global_cls);
        return;
    }

    g_jvm = vm;
    g_module_cls = global_cls;
    g_post_main_mid = mid;
}

/// 由 SplyraModule.nativeInvokeMainCallback 在 Android 主线程上回调执行
pub fn invokeMainCallback(cb_ref: c_int) void {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getThreadState() orelse return;
    if (lua.lua_checkstack(L, 16) == 0) return;
    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, cb_ref);
    lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);

    if (!lua.lua_isfunction(L, -1)) {
        lua.lua_pop(L, 1);
        return;
    }
    if (lua.lua_pcall(L, 0, 0, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.e(TAG, "Sys.onMain callback error: {s}", .{err});
        lua.lua_pop(L, 1);
    }
}

/// 注册 require("Sys") 模块
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Sys", luaopen_sys);
}

pub fn luaopen_sys(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 20);
    const t = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "os", .func = l_os },
        .{ .name = "arch", .func = l_arch },
        .{ .name = "abi", .func = l_abi },
        .{ .name = "pointerSize", .func = l_pointer_size },
        .{ .name = "pageSize", .func = l_page_size },
        .{ .name = "pid", .func = l_pid },
        .{ .name = "tid", .func = l_tid },
        .{ .name = "uid", .func = l_uid },
        .{ .name = "processName", .func = l_process_name },
        .{ .name = "packageName", .func = l_package_name },
        .{ .name = "sdkInt", .func = l_sdk_int },
        .{ .name = "prop", .func = l_prop },
        .{ .name = "getenv", .func = l_getenv },
        .{ .name = "timeMs", .func = l_time_ms },
        .{ .name = "timeUs", .func = l_time_us },
        .{ .name = "sleep", .func = l_sleep },
        .{ .name = "async", .func = l_async },
        .{ .name = "setTimeout", .func = l_async },
        .{ .name = "onMain", .func = l_on_main },
        .{ .name = "backtrace", .func = l_backtrace },
        .{ .name = "lastError", .func = l_last_error },
        .{ .name = "_cancelAllAsync", .func = l_cancel_all_async },
    };
    for (funcs) |entry| {
        lua.lua_pushcfunction(L, entry.func);
        lua.lua_setfield(L, t, entry.name);
    }
    return 1;
}

fn l_os(L: ?*lua.lua_State) callconv(.c) c_int {
    const os_name: []const u8 = if (is_android) "android" else @tagName(builtin.os.tag);
    lua.lua_pushlstring(L, os_name.ptr, os_name.len);
    return 1;
}

fn l_arch(L: ?*lua.lua_State) callconv(.c) c_int {
    const arch_name: []const u8 = switch (builtin.cpu.arch) {
        .aarch64, .aarch64_be => "arm64",
        .arm, .armeb, .thumb, .thumbeb => "arm",
        .x86_64 => "x64",
        .x86 => "ia32",
        else => @tagName(builtin.cpu.arch),
    };
    lua.lua_pushlstring(L, arch_name.ptr, arch_name.len);
    return 1;
}

pub fn currentAbi() []const u8 {
    return switch (builtin.cpu.arch) {
        .aarch64, .aarch64_be => "arm64-v8a",
        .arm, .armeb, .thumb, .thumbeb => "armeabi-v7a",
        .x86_64 => "x86_64",
        .x86 => "x86",
        else => @tagName(builtin.cpu.arch),
    };
}

fn l_abi(L: ?*lua.lua_State) callconv(.c) c_int {
    const abi_name = currentAbi();
    lua.lua_pushlstring(L, abi_name.ptr, abi_name.len);
    return 1;
}

fn l_pointer_size(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushinteger(L, @intCast(@sizeOf(usize)));
    return 1;
}

fn l_page_size(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushinteger(L, @intCast(memory.io.pageSize()));
    return 1;
}

fn l_pid(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushinteger(L, @intCast(bionic.getpid()));
    return 1;
}

fn l_tid(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushinteger(L, @intCast(std.os.linux.gettid()));
    return 1;
}

fn l_uid(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushinteger(L, @intCast(bionic.getuid()));
    return 1;
}

var g_fallback_proc_buf: [256]u8 = @splat(0);
var g_fallback_proc_len: usize = 0;

/// 在早期 onModuleLoaded 尚未完成 setArgV0（cmdline 还是 `<pre-initialized>`）时提供真实进程名兜底
pub fn setProcessNameFallback(name: []const u8) void {
    const n = @min(name.len, g_fallback_proc_buf.len);
    if (n == 0) return;
    @memcpy(g_fallback_proc_buf[0..n], name[0..n]);
    g_fallback_proc_len = n;
}

fn readProcCmdline(buf: *[512]u8) []const u8 {
    const fd = bionic.open("/proc/self/cmdline", bionic.O_RDONLY);
    if (fd < 0) return "";
    defer _ = bionic.close(fd);

    const n = bionic.read(fd, buf, buf.len);
    if (n <= 0) return "";
    const slice = buf[0..@intCast(n)];
    if (std.mem.indexOfScalar(u8, slice, 0)) |nul| {
        return slice[0..nul];
    }
    return slice;
}

fn resolveProcessName(buf: *[512]u8) []const u8 {
    const cmdline = readProcCmdline(buf);
    if (cmdline.len > 0 and !std.mem.eql(u8, cmdline, "<pre-initialized>")) {
        return cmdline;
    }
    if (g_fallback_proc_len > 0) {
        return g_fallback_proc_buf[0..g_fallback_proc_len];
    }
    return cmdline;
}

fn l_process_name(L: ?*lua.lua_State) callconv(.c) c_int {
    var buf: [512]u8 = undefined;
    const name = resolveProcessName(&buf);
    lua.lua_pushlstring(L, name.ptr, name.len);
    return 1;
}

pub fn currentPackageName(buf: *[512]u8) []const u8 {
    const proc = resolveProcessName(buf);
    return if (std.mem.indexOfScalar(u8, proc, ':')) |colon| proc[0..colon] else proc;
}

fn l_package_name(L: ?*lua.lua_State) callconv(.c) c_int {
    var buf: [512]u8 = undefined;
    const pkg = currentPackageName(&buf);
    lua.lua_pushlstring(L, pkg.ptr, pkg.len);
    return 1;
}

fn getAndroidProp(key: [*:0]const u8, out_buf: *[128]u8) ?[]const u8 {
    if (!is_android) return null;
    const len = bionic.__system_property_get(key, out_buf);
    if (len <= 0) return null;
    const n: usize = @min(@as(usize, @intCast(len)), out_buf.len);
    return out_buf[0..n];
}

fn l_prop(L: ?*lua.lua_State) callconv(.c) c_int {
    var klen: usize = 0;
    const kptr = lua.luaL_checklstring(L, 1, &klen);
    var buf: [128]u8 = undefined;
    if (getAndroidProp(@ptrCast(kptr), &buf)) |val| {
        lua.lua_pushlstring(L, val.ptr, val.len);
        return 1;
    }
    if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) {
        lua.lua_pushvalue(L, 2);
        return 1;
    }
    lua.lua_pushlstring(L, "", 0);
    return 1;
}

fn l_sdk_int(L: ?*lua.lua_State) callconv(.c) c_int {
    var buf: [128]u8 = undefined;
    const sdk: lua.lua_Integer = if (getAndroidProp("ro.build.version.sdk", &buf)) |val|
        std.fmt.parseInt(lua.lua_Integer, val, 10) catch 0
    else
        0;
    lua.lua_pushinteger(L, sdk);
    return 1;
}

fn l_getenv(L: ?*lua.lua_State) callconv(.c) c_int {
    const name: [*:0]const u8 = @ptrCast(lua.luaL_checklstring(L, 1, null));
    const val = bionic.getenv(name) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const slice = std.mem.span(val);
    lua.lua_pushlstring(L, slice.ptr, slice.len);
    return 1;
}

fn l_time_ms(L: ?*lua.lua_State) callconv(.c) c_int {
    var ts: bionic.Timespec = undefined;
    if (bionic.clock_gettime(bionic.CLOCK_MONOTONIC, &ts) != 0) {
        lua.lua_pushinteger(L, 0);
        return 1;
    }
    const ms: i64 = @as(i64, @intCast(ts.tv_sec)) * 1000 + @divFloor(@as(i64, @intCast(ts.tv_nsec)), 1_000_000);
    lua.lua_pushinteger(L, @intCast(ms));
    return 1;
}

fn l_time_us(L: ?*lua.lua_State) callconv(.c) c_int {
    var ts: bionic.Timespec = undefined;
    if (bionic.clock_gettime(bionic.CLOCK_MONOTONIC, &ts) != 0) {
        lua.lua_pushnumber(L, 0);
        return 1;
    }
    const us: i64 = @as(i64, @intCast(ts.tv_sec)) * 1_000_000 + @divFloor(@as(i64, @intCast(ts.tv_nsec)), 1000);
    lua.lua_pushnumber(L, @floatFromInt(us));
    return 1;
}

fn sleepMs(ms: i64) void {
    if (ms <= 0) return;
    var req = bionic.Timespec{
        .tv_sec = @intCast(@divFloor(ms, 1000)),
        .tv_nsec = @intCast(@mod(ms, 1000) * 1_000_000),
    };
    while (bionic.nanosleep(&req, &req) != 0) {
        // EINTR 时用剩余时间继续休眠
        if (req.tv_sec == 0 and req.tv_nsec == 0) break;
    }
}

fn l_sleep(L: ?*lua.lua_State) callconv(.c) c_int {
    const ms: i64 = @intCast(lua.luaL_checkinteger(L, 1));
    if (ms <= 0) return 0;
    // 休眠期间释放全局 Lua 锁，避免阻塞其他线程的 Hook 与 REPL
    const saved_depth = lua_engine.unlockAll();
    defer lua_engine.relockAll(saved_depth);
    sleepMs(ms);
    return 0;
}

var g_async_epoch = std.atomic.Value(u32).init(0);

const AsyncTask = struct {
    cb_ref: c_int,
    delay_ms: i64,
    epoch: u32,
};

fn l_cancel_all_async(L: ?*lua.lua_State) callconv(.c) c_int {
    _ = g_async_epoch.fetchAdd(1, .acq_rel);
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn asyncWorker(raw: ?*anyopaque) callconv(.c) ?*anyopaque {
    const task: *AsyncTask = @ptrCast(@alignCast(raw orelse return null));
    const cb_ref = task.cb_ref;
    const delay_ms = task.delay_ms;
    const epoch = task.epoch;
    std.heap.page_allocator.destroy(task);

    // 延迟阶段在锁外休眠，避免阻塞 Hook 与 REPL
    if (delay_ms > 0) sleepMs(delay_ms);

    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getThreadState() orelse return null;
    if (epoch != g_async_epoch.load(.acquire)) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
        return null;
    }
    if (lua.lua_checkstack(L, 16) == 0) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
        return null;
    }
    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, cb_ref);
    lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);

    if (!lua.lua_isfunction(L, -1)) {
        lua.lua_pop(L, 1);
        return null;
    }
    if (lua.lua_pcall(L, 0, 0, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.e(TAG, "Sys.async callback error: {s}", .{err});
        lua.lua_pop(L, 1);
    }
    return null;
}

/// Sys.async(fn, [delay_ms=0]) | Sys.setTimeout(fn_or_ms, ms_or_fn) -> boolean
fn l_async(L: ?*lua.lua_State) callconv(.c) c_int {
    var fn_idx: c_int = 1;
    var delay_ms: i64 = 0;
    if (lua.lua_isfunction(L, 1)) {
        fn_idx = 1;
        if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) {
            delay_ms = @intCast(lua.luaL_checkinteger(L, 2));
        }
    } else if (lua.lua_type(L, 1) == lua.LUA_TNUMBER and lua.lua_isfunction(L, 2)) {
        delay_ms = @intCast(lua.luaL_checkinteger(L, 1));
        fn_idx = 2;
    } else {
        return lua.luaL_error(L, "usage: Sys.async(fn, [delay_ms])");
    }

    lua.lua_pushvalue(L, fn_idx);
    const cb_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);

    const task = std.heap.page_allocator.create(AsyncTask) catch {
        log.e(TAG, "[Sys.async] failed to allocate AsyncTask (OOM)", .{});
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    task.* = .{
        .cb_ref = cb_ref,
        .delay_ms = delay_ms,
        .epoch = g_async_epoch.load(.acquire),
    };

    var tid: usize = 0;
    const rc = bionic.pthread_create(&tid, null, asyncWorker, task);
    if (rc != 0) {
        log.e(TAG, "[Sys.async] pthread_create failed: errno={d}", .{rc});
        std.heap.page_allocator.destroy(task);
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    _ = bionic.pthread_detach(tid);
    lua.lua_pushboolean(L, 1);
    return 1;
}

/// Sys.onMain(fn) -> true | (false, err)
fn l_on_main(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TFUNCTION);

    const vm = g_jvm;
    const cls = g_module_cls;
    const mid = g_post_main_mid;
    if (vm == null or cls == null or mid == null) {
        log.e(TAG, "[Sys.onMain] JNI main bridge unavailable", .{});
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, "JNI main bridge unavailable");
        return 2;
    }

    lua.lua_pushvalue(L, 1);
    const cb_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);

    var raw_env: ?*anyopaque = null;
    var need_detach = false;
    var env_rc = vm.*.*.GetEnv.?(vm, &raw_env, jni.JNI_VERSION_1_6);
    var env: [*c]jni.JNIEnv = null;
    if (env_rc == jni.JNI_EDETACHED) {
        env_rc = vm.*.*.AttachCurrentThread.?(vm, &env, null);
        if (env_rc != jni.JNI_OK or env == null) {
            log.e(TAG, "[Sys.onMain] AttachCurrentThread failed: rc={d}", .{env_rc});
            lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, "AttachCurrentThread failed");
            return 2;
        }
        need_detach = true;
    } else if (env_rc == jni.JNI_OK and raw_env != null) {
        env = @ptrCast(@alignCast(raw_env));
    } else {
        log.e(TAG, "[Sys.onMain] GetEnv failed: rc={d}", .{env_rc});
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, "GetEnv failed");
        return 2;
    }
    defer if (need_detach) {
        _ = vm.*.*.DetachCurrentThread.?(vm);
    };

    const args = [1]jni.jvalue{.{ .i = cb_ref }};
    env.*.*.CallStaticVoidMethodA.?(env, cls, mid, &args);
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        env.*.*.ExceptionClear.?(env);
        log.e(TAG, "[Sys.onMain] Java exception in postMainCallback", .{});
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, "Java exception in postMainCallback");
        return 2;
    }

    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_backtrace(L: ?*lua.lua_State) callconv(.c) c_int {
    const req: usize = if (lua.lua_gettop(L) >= 1 and !lua.lua_isnil(L, 1))
        @intCast(@max(1, @min(64, lua.luaL_checkinteger(L, 1))))
    else
        16;
    var pcs: [64]usize = undefined;
    const count = helpers.walkFramePointerBacktrace(0, @frameAddress(), pcs[0..req]);
    return helpers.pushBacktraceTable(L, pcs[0..count]);
}

fn l_last_error(L: ?*lua.lua_State) callconv(.c) c_int {
    const err = lua_engine.getLastInitError();
    if (err.len == 0) {
        lua.lua_pushnil(L);
    } else {
        lua.lua_pushlstring(L, err.ptr, err.len);
    }
    return 1;
}
