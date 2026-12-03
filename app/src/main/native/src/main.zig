const std = @import("std");
const jni = @import("head/jni.zig");
const lua = @import("head/luajit.zig");
const lsp = @import("head/lsposed.zig");
const bionic = @import("head/bionic.zig");
const log = @import("libs/log.zig");

const lua_engine = @import("runtime/lua_engine.zig");
const module_registry = @import("runtime/module_registry.zig");
const hook_manager = @import("runtime/hook_manager.zig");
const bundle = @import("runtime/bundle.zig");
const builtins = @import("lua_api/builtins.zig");
const log_lib = @import("lua_api/log_lib.zig");
const sys_lib = @import("lua_api/sys_lib.zig");
const native_lib = @import("lua_api/native_lib.zig");
const il2cpp_lib = @import("lua_api/il2cpp_lib.zig");
const java_lib = @import("lua_api/java_lib.zig");
const ui_lib = @import("lua_api/ui_lib.zig");
const dex_lib = @import("lua_api/dex_lib.zig");
const json_lib = @import("lua_api/json_lib.zig");
const crypto_lib = @import("lua_api/crypto_lib.zig");
const protobuf_lib = @import("lua_api/protobuf_lib.zig");
const fs_lib = @import("lua_api/fs_lib.zig");
const bundle_lib = @import("lua_api/bundle_lib.zig");
const repl_server = @import("repl/server.zig");
const memory = @import("memory/mod.zig");

const TAG: [*:0]const u8 = "Splyra";
const FLAG_ENABLE_REPL: jni.jint = 1;

// ==================== 1. JNI 入口（SplyraModule / JavaBridge） ====================
fn initEngineLocked(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    process_name: jni.jstring,
    enable_repl: bool,
) ?*lua.lua_State {
    sys_lib.initJniBridge(env, thiz);
    java_lib.initJniBridge(env, thiz);
    native_lib.initJniRegisterNatives(env);

    if (process_name != null) {
        if (env.*.*.GetStringUTFChars.?(env, process_name, null)) |c_proc| {
            defer env.*.*.ReleaseStringUTFChars.?(env, process_name, c_proc);
            const proc_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_proc)));
            sys_lib.setProcessNameFallback(proc_slice);
            repl_server.setProcessName(proc_slice);
        }
    }

    // 创建全局唯一 LuaJIT 实例、注入全局工具与内置模块；Standalone 默认按 flags 决定是否开放 REPL
    const L = lua_engine.initStateOnce() orelse return null;
    builtins.register(L);
    log_lib.register(L);
    sys_lib.register(L);
    native_lib.register(L);
    il2cpp_lib.register(L);
    java_lib.register(L);
    ui_lib.register(L);
    dex_lib.register(L);
    json_lib.register(L);
    crypto_lib.register(L);
    protobuf_lib.register(L);
    fs_lib.register(L);
    bundle_lib.register(L);
    if (enable_repl) {
        repl_server.start();
    }
    return L;
}

fn runBundleEntryLocked(L: ?*lua.lua_State, entry: bundle.Entry) void {
    var chunk_buf: [280:0]u8 = @splat(0);
    const copy_n = @min(entry.name.len, chunk_buf.len - 2);
    chunk_buf[0] = '@';
    if (copy_n > 0) @memcpy(chunk_buf[1..][0..copy_n], entry.name[0..copy_n]);
    chunk_buf[1 + copy_n] = 0;

    lua_engine.runStartupScriptNamed(L, entry.data, @ptrCast(&chunk_buf));
}

fn runMountedBundleLocked(L: ?*lua.lua_State) void {
    const entry = bundle.resolveEntryScript() orelse {
        log.e(TAG, "No entry script found inside .sly bundle (expected src/main.lua or manifest entry)", .{});
        return;
    };
    runBundleEntryLocked(L, entry);
}

fn nativeStartEngine(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    script_bytes: jni.jbyteArray,
    process_name: jni.jstring,
) callconv(.c) void {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = initEngineLocked(env, thiz, process_name, true) orelse return;
    if (script_bytes == null) return;
    const len = env.*.*.GetArrayLength.?(env, script_bytes);
    if (len <= 0) return;

    const elems = env.*.*.GetByteArrayElements.?(env, script_bytes, null) orelse return;
    // JNI_ABORT (2)：只读不写回 Java 数组，释放效率最高
    defer env.*.*.ReleaseByteArrayElements.?(env, script_bytes, elems, 2);

    const bytes_ptr: [*]const u8 = @ptrCast(elems);
    lua_engine.runStartupScript(L, bytes_ptr[0..@intCast(len)]);
}

fn nativeStartEngineBundle(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    code_fd: jni.jint,
    res_fd: jni.jint,
    process_name: jni.jstring,
) callconv(.c) void {
    const mounted = bundle.mountFds(@intCast(code_fd), @intCast(res_fd));

    lua_engine.lock();
    defer lua_engine.unlock();

    const L = initEngineLocked(env, thiz, process_name, true) orelse return;
    if (!mounted) {
        log.e(TAG, "Bundle mount failed; skipping startup script", .{});
        return;
    }

    runMountedBundleLocked(L);
}

fn nativeStartEngineEmbeddedApk(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    apk_fd: jni.jint,
    process_name: jni.jstring,
    flags: jni.jint,
) callconv(.c) jni.jboolean {
    if (!bundle.mountEmbeddedFromApkFd(@intCast(apk_fd))) {
        return 0;
    }

    lua_engine.lock();
    defer lua_engine.unlock();

    const enable_repl = (flags & FLAG_ENABLE_REPL) != 0;
    const L = initEngineLocked(env, thiz, process_name, enable_repl) orelse return 0;
    runMountedBundleLocked(L);
    return 1;
}

fn startPageAfterMountLocked(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    process_name: jni.jstring,
    activity: jni.jobject,
) jni.jboolean {
    const entry = bundle.resolvePageScript() orelse {
        bundle.unmountAll();
        return 0;
    };

    {
        lua_engine.lock();
        defer lua_engine.unlock();

        const L = initEngineLocked(env, thiz, process_name, false) orelse return 0;
        runBundleEntryLocked(L, entry);
    }
    java_lib.onNativePageEvent(env, "onPageCreate", activity);
    return 1;
}

fn nativeStartPageEngine(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    apk_fd: jni.jint,
    process_name: jni.jstring,
    activity: jni.jobject,
) callconv(.c) jni.jboolean {
    if (!bundle.mountEmbeddedFromApkFd(@intCast(apk_fd))) {
        return 0;
    }
    return startPageAfterMountLocked(env, thiz, process_name, activity);
}

fn nativeStartPageEngineBytes(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    code_bytes: jni.jbyteArray,
    res_bytes: jni.jbyteArray,
    process_name: jni.jstring,
    activity: jni.jobject,
) callconv(.c) jni.jboolean {
    if (code_bytes == null) return 0;
    const code_len = env.*.*.GetArrayLength.?(env, code_bytes);
    if (code_len <= 0) return 0;

    const code_elems = env.*.*.GetByteArrayElements.?(env, code_bytes, null) orelse return 0;
    defer env.*.*.ReleaseByteArrayElements.?(env, code_bytes, code_elems, 2);
    const code_ptr: [*]const u8 = @ptrCast(code_elems);
    const code_slice = code_ptr[0..@intCast(code_len)];

    var res_elems: [*c]jni.jbyte = null;
    var res_slice: ?[]const u8 = null;
    if (res_bytes != null) {
        const res_len = env.*.*.GetArrayLength.?(env, res_bytes);
        if (res_len > 0) {
            if (env.*.*.GetByteArrayElements.?(env, res_bytes, null)) |elems| {
                res_elems = elems;
                const res_ptr: [*]const u8 = @ptrCast(elems);
                res_slice = res_ptr[0..@intCast(res_len)];
            }
        }
    }
    defer if (res_elems != null) env.*.*.ReleaseByteArrayElements.?(env, res_bytes, res_elems, 2);

    if (!bundle.mountBytes(code_slice, res_slice)) {
        return 0;
    }
    return startPageAfterMountLocked(env, thiz, process_name, activity);
}

fn nativeDispatchPageLifecycle(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    j_event: jni.jstring,
    activity: jni.jobject,
) callconv(.c) void {
    _ = cls;
    if (j_event == null) return;
    const c_event = env.*.*.GetStringUTFChars.?(env, j_event, null) orelse return;
    defer env.*.*.ReleaseStringUTFChars.?(env, j_event, c_event);
    java_lib.onNativePageEvent(env, @ptrCast(c_event), activity);
}

fn nativeStartEngineBundleBytes(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    code_bytes: jni.jbyteArray,
    res_bytes: jni.jbyteArray,
    process_name: jni.jstring,
    flags: jni.jint,
) callconv(.c) jni.jboolean {
    if (code_bytes == null) return 0;
    const code_len = env.*.*.GetArrayLength.?(env, code_bytes);
    if (code_len <= 0) return 0;

    const code_elems = env.*.*.GetByteArrayElements.?(env, code_bytes, null) orelse return 0;
    defer env.*.*.ReleaseByteArrayElements.?(env, code_bytes, code_elems, 2);
    const code_ptr: [*]const u8 = @ptrCast(code_elems);
    const code_slice = code_ptr[0..@intCast(code_len)];

    var res_elems: [*c]jni.jbyte = null;
    var res_slice: ?[]const u8 = null;
    if (res_bytes != null) {
        const res_len = env.*.*.GetArrayLength.?(env, res_bytes);
        if (res_len > 0) {
            if (env.*.*.GetByteArrayElements.?(env, res_bytes, null)) |re| {
                res_elems = re;
                const rptr: [*]const u8 = @ptrCast(re);
                res_slice = rptr[0..@intCast(res_len)];
            }
        }
    }
    defer if (res_elems != null) {
        env.*.*.ReleaseByteArrayElements.?(env, res_bytes, res_elems, 2);
    };

    if (!bundle.mountBytes(code_slice, res_slice)) {
        return 0;
    }

    lua_engine.lock();
    defer lua_engine.unlock();

    const enable_repl = (flags & FLAG_ENABLE_REPL) != 0;
    const L = initEngineLocked(env, thiz, process_name, enable_repl) orelse return 0;
    runMountedBundleLocked(L);
    return 1;
}

fn nativeInitLogFile(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    jpath: jni.jstring,
    tz_offset_sec: jni.jint,
) callconv(.c) jni.jboolean {
    _ = cls;
    if (jpath == null) return 0;
    const c_path = env.*.*.GetStringUTFChars.?(env, jpath, null) orelse return 0;
    defer env.*.*.ReleaseStringUTFChars.?(env, jpath, c_path);

    const path_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_path)));
    if (log.initAutoFileSink(path_slice, @intCast(tz_offset_sec))) {
        log.i(TAG, "Session log file: {s}", .{path_slice});
        return 1;
    }
    return 0;
}

fn nativeInvokeMainCallback(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    callback_id: jni.jint,
) callconv(.c) void {
    _ = env;
    _ = cls;
    sys_lib.invokeMainCallback(callback_id);
}

fn nativeInvokeHook(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    hook_id: jni.jlong,
    chain_ctx: jni.jobject,
) callconv(.c) jni.jobject {
    _ = cls;
    return java_lib.onNativeInvokeHook(env, hook_id, chain_ctx);
}

fn nativeInvokeProxy(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    callback_id: jni.jlong,
    method_name: jni.jstring,
    args: jni.jobjectArray,
) callconv(.c) jni.jobject {
    _ = cls;
    return java_lib.onNativeInvokeProxy(env, callback_id, method_name, args);
}

fn nativeReleaseCallback(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    callback_id: jni.jlong,
) callconv(.c) void {
    _ = env;
    _ = cls;
    java_lib.onNativeReleaseCallback(callback_id);
}

fn nativeOnPackageLoaded(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    pkg_name: jni.jstring,
    is_first: jni.jboolean,
    default_loader: jni.jobject,
    app_info: jni.jobject,
) callconv(.c) void {
    _ = cls;
    java_lib.onNativePackageLoaded(env, pkg_name, is_first != 0, default_loader, app_info);
}

fn nativeOnPackageReady(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    pkg_name: jni.jstring,
    is_first: jni.jboolean,
    loader: jni.jobject,
    default_loader: jni.jobject,
    app_info: jni.jobject,
    app_component_factory: jni.jobject,
) callconv(.c) void {
    _ = cls;
    java_lib.onNativePackageReady(env, pkg_name, is_first != 0, loader, default_loader, app_info, app_component_factory);
}

fn nativeOnSystemServerStarting(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    loader: jni.jobject,
) callconv(.c) void {
    _ = cls;
    java_lib.onNativeSystemServerStarting(env, loader);
}

fn nativeOnApplicationCreate(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    app: jni.jobject,
) callconv(.c) void {
    _ = cls;
    java_lib.onNativeApplicationCreate(env, app);
}

// ==================== 2. LSPosed Native 入口 ====================
fn on_library_loaded(cname: ?[*:0]const u8, handle: ?*anyopaque) callconv(.c) void {
    const c_str = cname orelse return;
    const so_name = std.mem.span(c_str);

    // 无论是否注册 Native.onLoad，先缓存 (so_name, handle) 供 REPL 事后 dlopen 查找
    module_registry.recordLoadedModule(so_name, handle);

    // 未注册监听器时直接返回，避免无谓抢锁
    if (!hook_manager.hasOnLoadListeners()) return;

    lua_engine.lock();
    defer lua_engine.unlock();
    const L = lua_engine.getState() orelse return;
    hook_manager.dispatchSoLoaded(L, so_name, handle);
}

export fn native_init(entries: ?*const lsp.NativeAPIEntries) callconv(.c) lsp.NativeOnModuleLoaded {
    const e = entries orelse return null;
    lsp.hook_func = e.hook_func;
    lsp.unhook_func = e.unhook_func;
    return on_library_loaded;
}

// ==================== 3. MainActivity 演示接口 ====================
fn mainActivityStringFromZig(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
) callconv(.c) jni.jstring {
    _ = thiz;

    const L = lua.luaL_newstate();
    if (L != null) {
        defer lua.lua_close(L);
        lua.luaL_openlibs(L);

        const script = "return 'Lua 引擎运行成功! 结果: ' .. (1000 + 337)";
        if (lua.luaL_loadstring(L, script) == 0 and lua.lua_pcall(L, 0, 1, 0) == 0) {
            const result_cstr = lua.lua_tolstring(L, -1, null);
            if (result_cstr != null) {
                return env.*.*.NewStringUTF.?(env, result_cstr);
            }
        }
    }

    return env.*.*.NewStringUTF.?(env, "Hello from Pure Zig! (LuaJIT init failed)");
}

// ==================== 4. JNI 动态注册入口 (JNI_OnLoad) ====================
const splyra_module_methods = [_]jni.JNINativeMethod{
    .{
        .name = "nativeStartEngine",
        .signature = "([BLjava/lang/String;)V",
        .fnPtr = @ptrCast(@constCast(&nativeStartEngine)),
    },
    .{
        .name = "nativeStartEngineBundle",
        .signature = "(IILjava/lang/String;)V",
        .fnPtr = @ptrCast(@constCast(&nativeStartEngineBundle)),
    },
    .{
        .name = "nativeStartEngineEmbeddedApk",
        .signature = "(ILjava/lang/String;I)Z",
        .fnPtr = @ptrCast(@constCast(&nativeStartEngineEmbeddedApk)),
    },
    .{
        .name = "nativeStartEngineBundleBytes",
        .signature = "([B[BLjava/lang/String;I)Z",
        .fnPtr = @ptrCast(@constCast(&nativeStartEngineBundleBytes)),
    },
    .{
        .name = "nativeInvokeMainCallback",
        .signature = "(I)V",
        .fnPtr = @ptrCast(@constCast(&nativeInvokeMainCallback)),
    },
};

const java_bridge_methods = [_]jni.JNINativeMethod{
    .{
        .name = "nativeInitLogFile",
        .signature = "(Ljava/lang/String;I)Z",
        .fnPtr = @ptrCast(@constCast(&nativeInitLogFile)),
    },
    .{
        .name = "nativeInvokeMainCallback",
        .signature = "(I)V",
        .fnPtr = @ptrCast(@constCast(&nativeInvokeMainCallback)),
    },
    .{
        .name = "nativeInvokeHook",
        .signature = "(JLcom/kulipai/splyra/bridge/ChainContext;)Ljava/lang/Object;",
        .fnPtr = @ptrCast(@constCast(&nativeInvokeHook)),
    },
    .{
        .name = "nativeInvokeProxy",
        .signature = "(JLjava/lang/String;[Ljava/lang/Object;)Ljava/lang/Object;",
        .fnPtr = @ptrCast(@constCast(&nativeInvokeProxy)),
    },
    .{
        .name = "nativeReleaseCallback",
        .signature = "(J)V",
        .fnPtr = @ptrCast(@constCast(&nativeReleaseCallback)),
    },
    .{
        .name = "nativeOnPackageLoaded",
        .signature = "(Ljava/lang/String;ZLjava/lang/ClassLoader;Landroid/content/pm/ApplicationInfo;)V",
        .fnPtr = @ptrCast(@constCast(&nativeOnPackageLoaded)),
    },
    .{
        .name = "nativeOnPackageReady",
        .signature = "(Ljava/lang/String;ZLjava/lang/ClassLoader;Ljava/lang/ClassLoader;Landroid/content/pm/ApplicationInfo;Ljava/lang/Object;)V",
        .fnPtr = @ptrCast(@constCast(&nativeOnPackageReady)),
    },
    .{
        .name = "nativeOnSystemServerStarting",
        .signature = "(Ljava/lang/ClassLoader;)V",
        .fnPtr = @ptrCast(@constCast(&nativeOnSystemServerStarting)),
    },
    .{
        .name = "nativeOnApplicationCreate",
        .signature = "(Landroid/app/Application;)V",
        .fnPtr = @ptrCast(@constCast(&nativeOnApplicationCreate)),
    },
    .{
        .name = "nativeStartPageEngine",
        .signature = "(ILjava/lang/String;Landroid/app/Activity;)Z",
        .fnPtr = @ptrCast(@constCast(&nativeStartPageEngine)),
    },
    .{
        .name = "nativeStartPageEngineBytes",
        .signature = "([B[BLjava/lang/String;Landroid/app/Activity;)Z",
        .fnPtr = @ptrCast(@constCast(&nativeStartPageEngineBytes)),
    },
    .{
        .name = "nativeDispatchPageLifecycle",
        .signature = "(Ljava/lang/String;Landroid/app/Activity;)V",
        .fnPtr = @ptrCast(@constCast(&nativeDispatchPageLifecycle)),
    },
};

const main_activity_methods = [_]jni.JNINativeMethod{
    .{
        .name = "stringFromZig",
        .signature = "()Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&mainActivityStringFromZig)),
    },
};

const RegisterResult = enum { registered, not_found, failed };

fn isSelfAppProcess() bool {
    const fd = bionic.open("/proc/self/cmdline", bionic.O_RDONLY);
    if (fd < 0) return false;
    defer _ = bionic.close(fd);

    var buf: [128]u8 = undefined;
    const n = bionic.read(fd, &buf, buf.len);
    if (n <= 0) return false;

    const raw = buf[0..@intCast(n)];
    const name = if (std.mem.indexOfScalar(u8, raw, 0)) |nul| raw[0..nul] else raw;
    return std.mem.eql(u8, name, "com.kulipai.splyra") or std.mem.startsWith(u8, name, "com.kulipai.splyra:");
}

fn registerClass(env: [*c]jni.JNIEnv, class_name: [*:0]const u8, methods: []const jni.JNINativeMethod) RegisterResult {
    const find_class = env.*.*.FindClass orelse return .failed;
    const register_natives = env.*.*.RegisterNatives orelse return .failed;

    const cls = find_class(env, class_name);
    if (cls == null) {
        if (env.*.*.ExceptionCheck) |exc_check| {
            if (exc_check(env) != 0) {
                if (env.*.*.ExceptionClear) |exc_clear| exc_clear(env);
            }
        }
        return .not_found;
    }
    defer if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, cls);

    if (register_natives(env, cls, methods.ptr, @intCast(methods.len)) != jni.JNI_OK) {
        if (env.*.*.ExceptionCheck) |exc_check| {
            if (exc_check(env) != 0) {
                if (env.*.*.ExceptionClear) |exc_clear| exc_clear(env);
            }
        }
        log.e(TAG, "RegisterNatives failed for {s}", .{std.mem.span(class_name)});
        return .failed;
    }
    return .registered;
}

export fn JNI_OnLoad(vm: [*c]jni.JavaVM, reserved: ?*anyopaque) callconv(.c) jni.jint {
    _ = reserved;
    if (vm == null) return jni.JNI_ERR;
    const get_env = vm.*.*.GetEnv orelse return jni.JNI_ERR;

    var raw_env: ?*anyopaque = null;
    if (get_env(vm, &raw_env, jni.JNI_VERSION_1_6) != jni.JNI_OK or raw_env == null) {
        return jni.JNI_ERR;
    }
    const env: [*c]jni.JNIEnv = @ptrCast(@alignCast(raw_env.?));

    const splyra_res = registerClass(env, "com/kulipai/splyra/loader/SplyraModule", &splyra_module_methods);
    if (splyra_res == .failed) return jni.JNI_ERR;

    const bridge_res = registerClass(env, "com/kulipai/splyra/bridge/JavaBridge", &java_bridge_methods);
    if (bridge_res == .failed) return jni.JNI_ERR;
    if (splyra_res == .registered and bridge_res != .registered) {
        log.e(TAG, "JavaBridge registration failed", .{});
        return jni.JNI_ERR;
    }

    if (splyra_res == .not_found or isSelfAppProcess()) {
        const main_res = registerClass(env, "com/kulipai/splyra/MainActivity", &main_activity_methods);
        if (splyra_res == .not_found and bridge_res != .registered and main_res != .registered) {
            log.e(TAG, "MainActivity registration failed", .{});
            return jni.JNI_ERR;
        }
        if (main_res == .failed) return jni.JNI_ERR;
    }

    return jni.JNI_VERSION_1_6;
}

// ==================== 5. 聚合全部子模块单元测试 ====================
test {
    _ = @import("core/sync.zig");
    _ = @import("runtime/module_registry.zig");
    _ = @import("runtime/lua_engine.zig");
    _ = @import("runtime/bundle.zig");
    _ = @import("lua_api/bundle_lib.zig");
    _ = @import("repl/eval.zig");
    _ = memory;
    _ = @import("il2cpp/mod.zig");
}
