const std = @import("std");
const jni = @import("head/jni.zig");
const lua = @import("head/luajit.zig");
const lsp = @import("head/lsposed.zig");
const log = @import("libs/log.zig");

const lua_engine = @import("runtime/lua_engine.zig");
const module_registry = @import("runtime/module_registry.zig");
const hook_manager = @import("runtime/hook_manager.zig");
const builtins = @import("lua_api/builtins.zig");
const log_lib = @import("lua_api/log_lib.zig");
const sys_lib = @import("lua_api/sys_lib.zig");
const native_lib = @import("lua_api/native_lib.zig");
const il2cpp_lib = @import("lua_api/il2cpp_lib.zig");
const java_lib = @import("lua_api/java_lib.zig");
const ui_lib = @import("lua_api/ui_lib.zig");
const repl_server = @import("repl/server.zig");
const memory = @import("memory/mod.zig");

const TAG: [*:0]const u8 = "Splyra";

// ==================== 1. JNI 入口（SplyraModule） ====================
export fn Java_com_kulipai_splyra_loader_SplyraModule_nativeStartEngine(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    script_bytes: jni.jbyteArray,
    process_name: jni.jstring,
) callconv(.c) void {
    sys_lib.initJniBridge(env, thiz);
    java_lib.initJniBridge(env, thiz);

    if (process_name != null) {
        if (env.*.*.GetStringUTFChars.?(env, process_name, null)) |c_proc| {
            defer env.*.*.ReleaseStringUTFChars.?(env, process_name, c_proc);
            const proc_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_proc)));
            sys_lib.setProcessNameFallback(proc_slice);
            repl_server.setProcessName(proc_slice);
        }
    }

    lua_engine.lock();
    defer lua_engine.unlock();

    // 创建全局唯一 LuaJIT 实例、注入全局工具与内置模块、启动 REPL
    const L = lua_engine.initStateOnce() orelse return;
    builtins.register(L);
    log_lib.register(L);
    sys_lib.register(L);
    native_lib.register(L);
    il2cpp_lib.register(L);
    java_lib.register(L);
    ui_lib.register(L);
    repl_server.start();

    if (script_bytes == null) return;
    const len = env.*.*.GetArrayLength.?(env, script_bytes);
    if (len <= 0) return;

    const elems = env.*.*.GetByteArrayElements.?(env, script_bytes, null) orelse return;
    // JNI_ABORT (2)：只读不写回 Java 数组，释放效率最高
    defer env.*.*.ReleaseByteArrayElements.?(env, script_bytes, elems, 2);

    const bytes_ptr: [*]const u8 = @ptrCast(elems);
    lua_engine.runStartupScript(L, bytes_ptr[0..@intCast(len)]);
}

export fn Java_com_kulipai_splyra_bridge_JavaBridge_nativeInitLogFile(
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

export fn Java_com_kulipai_splyra_loader_SplyraModule_nativeInvokeMainCallback(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    callback_id: jni.jint,
) callconv(.c) void {
    _ = env;
    _ = cls;
    sys_lib.invokeMainCallback(callback_id);
}

export fn Java_com_kulipai_splyra_bridge_JavaBridge_nativeInvokeHook(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    hook_id: jni.jlong,
    chain_ctx: jni.jobject,
) callconv(.c) jni.jobject {
    _ = cls;
    return java_lib.onNativeInvokeHook(env, hook_id, chain_ctx);
}

export fn Java_com_kulipai_splyra_bridge_JavaBridge_nativeInvokeProxy(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    callback_id: jni.jlong,
    method_name: jni.jstring,
    args: jni.jobjectArray,
) callconv(.c) jni.jobject {
    _ = cls;
    return java_lib.onNativeInvokeProxy(env, callback_id, method_name, args);
}

export fn Java_com_kulipai_splyra_bridge_JavaBridge_nativeReleaseCallback(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    callback_id: jni.jlong,
) callconv(.c) void {
    _ = env;
    _ = cls;
    java_lib.onNativeReleaseCallback(callback_id);
}

export fn Java_com_kulipai_splyra_bridge_JavaBridge_nativeOnPackageLoaded(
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

export fn Java_com_kulipai_splyra_bridge_JavaBridge_nativeOnPackageReady(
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

export fn Java_com_kulipai_splyra_bridge_JavaBridge_nativeOnSystemServerStarting(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    loader: jni.jobject,
) callconv(.c) void {
    _ = cls;
    java_lib.onNativeSystemServerStarting(env, loader);
}

export fn Java_com_kulipai_splyra_bridge_JavaBridge_nativeOnApplicationCreate(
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
export fn Java_com_kulipai_splyra_MainActivity_stringFromZig(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
) callconv(.c) jni.jstring {
    _ = thiz;

    const L = lua.luaL_newstate();
    if (L != null) {
        defer lua.lua_close(L);
        lua.luaL_openlibs(L);

        const script = "return '🔥 [Zig + LuaJIT] Lua 引擎运行成功! 结果: ' .. (1000 + 337)";
        if (lua.luaL_loadstring(L, script) == 0 and lua.lua_pcall(L, 0, 1, 0) == 0) {
            const result_cstr = lua.lua_tolstring(L, -1, null);
            if (result_cstr != null) {
                return env.*.*.NewStringUTF.?(env, result_cstr);
            }
        }
    }

    return env.*.*.NewStringUTF.?(env, "Hello from Pure Zig! (LuaJIT init failed)");
}

// ==================== 4. 聚合全部子模块单元测试 ====================
test {
    _ = @import("core/sync.zig");
    _ = @import("runtime/module_registry.zig");
    _ = @import("runtime/lua_engine.zig");
    _ = @import("repl/eval.zig");
    _ = memory;
    _ = @import("il2cpp/mod.zig");
}
