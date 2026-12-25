const std = @import("std");
const jni = @import("head/jni.zig");
const lua = @import("head/luajit.zig");
const lsp = @import("head/lsposed.zig");
const bionic = @import("head/bionic.zig");
const log = @import("libs/log.zig");

const lua_engine = @import("runtime/lua_engine.zig");
const plugin_loader = @import("runtime/plugin_loader.zig");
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
const kernel_lib = @import("lua_api/kernel_lib.zig");
const syscall_lib = @import("lua_api/syscall_lib.zig");
const memory_lib = @import("lua_api/memory_lib.zig");
const repl_server = @import("repl/server.zig");
const memory = @import("memory/mod.zig");
const sync = @import("core/sync.zig");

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
    kernel_lib.register(L);
    syscall_lib.register(L);
    plugin_loader.setRuntimeMode(plugin_loader.RUNTIME_INJECT);
    plugin_loader.register(L);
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

const CREATE_PROJECT_ENV_LUA: [*:0]const u8 =
    \\function __SPLYRA_CREATE_PROJECT_ENV(slotIdx, slotId, scopedBundle)
    \\    local env = setmetatable({}, { __index = _G })
    \\    local localLoaded = {}
    \\    env.Bundle = scopedBundle
    \\    env.require = function(modName)
    \\        if modName == "Bundle" then
    \\            return scopedBundle
    \\        end
    \\        local cached = localLoaded[modName]
    \\        if cached ~= nil then
    \\            return cached
    \\        end
    \\        local loader, err = __SPLYRA_LOAD_SLOT_MODULE(slotIdx, modName)
    \\        if err ~= nil then
    \\            error(err)
    \\        end
    \\        if type(loader) == "function" then
    \\            setfenv(loader, env)
    \\            local res = loader(modName)
    \\            if res == nil then res = true end
    \\            localLoaded[modName] = res
    \\            return res
    \\        end
    \\        return _G.require(modName)
    \\    end
    \\    local envs = rawget(_G, "__SPLYRA_PROJECT_ENVS")
    \\    if type(envs) ~= "table" then
    \\        envs = {}
    \\        rawset(_G, "__SPLYRA_PROJECT_ENVS", envs)
    \\    end
    \\    table.insert(envs, { id = slotId, slot = slotIdx, env = env })
    \\    return env
    \\end
;

fn ensureScopedEnvHelperLocked(L: ?*lua.lua_State) bool {
    _ = lua.lua_getglobal(L, "__SPLYRA_CREATE_PROJECT_ENV");
    const exists = lua.lua_isfunction(L, -1);
    lua.lua_pop(L, 1);
    if (exists) return true;

    if (lua.luaL_loadstring(L, CREATE_PROJECT_ENV_LUA) != lua.LUA_OK or
        lua.lua_pcall(L, 0, 0, 0) != lua.LUA_OK)
    {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.e(TAG, "Failed to install __SPLYRA_CREATE_PROJECT_ENV: {s}", .{err});
        lua.lua_pop(L, 1);
        return false;
    }
    return true;
}

fn runScopedBundleLocked(L: ?*lua.lua_State, slot_idx: usize, slot_id: []const u8) void {
    const entry = bundle.resolveEntryScriptInSlot(slot_idx) orelse {
        log.e(TAG, "[{s}] No entry script found inside .sly bundle", .{slot_id});
        return;
    };
    if (!ensureScopedEnvHelperLocked(L)) return;

    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    bundle.setActiveSlot(slot_idx);

    _ = lua.lua_getglobal(L, "__SPLYRA_CREATE_PROJECT_ENV");
    lua.lua_pushinteger(L, @intCast(slot_idx));
    lua.lua_pushlstring(L, slot_id.ptr, slot_id.len);
    bundle_lib.pushScopedBundle(L, slot_idx);
    if (lua.lua_pcall(L, 3, 1, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.e(TAG, "[{s}] create env error: {s}", .{ slot_id, err });
        return;
    }
    const env_idx = lua.lua_gettop(L);

    var chunk_buf: [320:0]u8 = @splat(0);
    const chunk_prefix = std.fmt.bufPrint(&chunk_buf, "@{s}/{s}", .{ slot_id, entry.name }) catch "@bundle";
    const c_len = @min(chunk_prefix.len, chunk_buf.len - 1);
    chunk_buf[c_len] = 0;

    if (lua.luaL_loadbuffer(L, entry.data.ptr, entry.data.len, @ptrCast(&chunk_buf)) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.e(TAG, "[{s}] Lua load error: {s}", .{ slot_id, err });
        return;
    }

    lua.lua_pushvalue(L, env_idx);
    _ = lua.lua_setfenv(L, -2);
    if (lua.lua_pcall(L, 0, lua.LUA_MULTRET, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.e(TAG, "[{s}] Lua init error: {s}", .{ slot_id, err });
        return;
    }

    lua.lua_pushstring(L, "onNativeInit");
    lua.lua_rawget(L, env_idx);
    if (lua.lua_isfunction(L, -1)) {
        if (lua.lua_pcall(L, 0, 0, 0) != lua.LUA_OK) {
            var err_len: usize = 0;
            const err_ptr = lua.lua_tolstring(L, -1, &err_len);
            const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
            log.e(TAG, "[{s}] onNativeInit error: {s}", .{ slot_id, err });
        }
    }
}

fn nativeStartEngineMultiBundle(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    code_fds: jni.jintArray,
    res_fds: jni.jintArray,
    slot_ids: jni.jobjectArray,
    process_name: jni.jstring,
) callconv(.c) void {
    if (code_fds == null or res_fds == null or slot_ids == null) return;
    const get_len = env.*.*.GetArrayLength orelse return;
    const raw_len = get_len(env, code_fds);
    if (raw_len <= 0) return;

    const get_int_elems = env.*.*.GetIntArrayElements orelse return;
    const rel_int_elems = env.*.*.ReleaseIntArrayElements orelse return;
    const code_ptr = get_int_elems(env, code_fds, null) orelse return;
    defer rel_int_elems(env, code_fds, code_ptr, 2);

    const res_len = get_len(env, res_fds);
    const res_ptr = get_int_elems(env, res_fds, null);
    defer if (res_ptr != null) rel_int_elems(env, res_fds, res_ptr, 2);

    const id_len = get_len(env, slot_ids);
    const total: usize = @intCast(raw_len);
    const mounted_cap: usize = @min(total, bundle.MAX_SLOTS);

    bundle.unmountAll();
    const MountedMeta = struct {
        slot_idx: usize = 0,
        id_buf: [64]u8 = @splat(0),
        id_len: usize = 0,
    };
    var mounted: [bundle.MAX_SLOTS]MountedMeta = @splat(.{});
    var mounted_n: usize = 0;

    var i: usize = 0;
    while (i < total) : (i += 1) {
        const cfd: c_int = @intCast(code_ptr[i]);
        const rfd: c_int = if (res_ptr != null and i < @as(usize, @intCast(res_len))) @intCast(res_ptr[i]) else -1;
        if (i >= mounted_cap) {
            if (cfd >= 0) _ = bionic.close(cfd);
            if (rfd >= 0) _ = bionic.close(rfd);
            continue;
        }
        if (bundle.appendFds(cfd, rfd)) |slot_idx| {
            var meta: MountedMeta = .{ .slot_idx = slot_idx };
            var resolved = false;
            if (i < @as(usize, @intCast(id_len))) {
                if (env.*.*.GetObjectArrayElement) |get_obj| {
                    if (get_obj(env, slot_ids, @intCast(i))) |obj| {
                        defer if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, obj);
                        const jstr: jni.jstring = @ptrCast(obj);
                        if (env.*.*.GetStringUTFChars.?(env, jstr, null)) |cstr| {
                            defer env.*.*.ReleaseStringUTFChars.?(env, jstr, cstr);
                            const span = std.mem.span(@as([*:0]const u8, @ptrCast(cstr)));
                            const cn = @min(span.len, meta.id_buf.len);
                            if (cn > 0) @memcpy(meta.id_buf[0..cn], span[0..cn]);
                            meta.id_len = cn;
                            resolved = cn > 0;
                        }
                    }
                }
            }
            if (!resolved) {
                const fb = std.fmt.bufPrint(&meta.id_buf, "slot_{d}", .{slot_idx}) catch "slot";
                meta.id_len = fb.len;
            }
            mounted[mounted_n] = meta;
            mounted_n += 1;
        }
    }

    lua_engine.lock();
    defer lua_engine.unlock();

    const L = initEngineLocked(env, thiz, process_name, true) orelse return;
    if (mounted_n == 0) {
        log.e(TAG, "Multi-bundle mount failed; skipping startup scripts", .{});
        return;
    }

    var k: usize = 0;
    while (k < mounted_n) : (k += 1) {
        runScopedBundleLocked(L, mounted[k].slot_idx, mounted[k].id_buf[0..mounted[k].id_len]);
    }
    bundle.setActiveSlot(0);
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

fn nativeWriteEmergencyLog(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    jtag: jni.jstring,
    jtext: jni.jstring,
) callconv(.c) void {
    _ = cls;
    if (jtext == null) return;
    const c_text = env.*.*.GetStringUTFChars.?(env, jtext, null) orelse return;
    defer env.*.*.ReleaseStringUTFChars.?(env, jtext, c_text);
    const text_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_text)));

    if (jtag != null) {
        if (env.*.*.GetStringUTFChars.?(env, jtag, null)) |c_tag| {
            defer env.*.*.ReleaseStringUTFChars.?(env, jtag, c_tag);
            const tag_ptr: [*:0]const u8 = @ptrCast(c_tag);
            log.writeEmergencyBlock(tag_ptr, text_slice);
            return;
        }
    }
    log.writeEmergencyBlock("SplyraCrash", text_slice);
}

fn nativeWriteSessionLog(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    priority: jni.jint,
    jtag: jni.jstring,
    jtext: jni.jstring,
) callconv(.c) void {
    _ = cls;
    if (jtext == null) return;
    const c_text = env.*.*.GetStringUTFChars.?(env, jtext, null) orelse return;
    defer env.*.*.ReleaseStringUTFChars.?(env, jtext, c_text);
    const text_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_text)));

    if (jtag != null) {
        if (env.*.*.GetStringUTFChars.?(env, jtag, null)) |c_tag| {
            defer env.*.*.ReleaseStringUTFChars.?(env, jtag, c_tag);
            const tag_ptr: [*:0]const u8 = @ptrCast(c_tag);
            log.printRaw(@intCast(priority), tag_ptr, text_slice);
            return;
        }
    }
    log.printRaw(@intCast(priority), TAG, text_slice);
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
    const L = lua_engine.getThreadState() orelse return;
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

// ==================== 3.5 Kernel Bridge JNI 入口 ====================
fn nativeSetKernelToken(
    env: [*c]jni.JNIEnv,
    thiz: jni.jobject,
    token_jstr: jni.jstring,
) callconv(.c) jni.jboolean {
    _ = thiz;
    if (token_jstr == null) {
        _ = kernel_lib.setSessionTokenFromHex("");
        return 1;
    }
    const c_tok = env.*.*.GetStringUTFChars.?(env, token_jstr, null) orelse return 0;
    defer env.*.*.ReleaseStringUTFChars.?(env, token_jstr, c_tok);
    const slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_tok)));
    return if (kernel_lib.setSessionTokenFromHex(slice)) 1 else 0;
}

fn kpmNativeAdminStatus(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
) callconv(.c) jni.jstring {
    _ = cls;
    var buf: [512:0]u8 = @splat(0);
    const s = kernel_lib.adminStatus(buf[0..511]) orelse return null;
    if (s.len == 0) return null;
    buf[s.len] = 0;
    return env.*.*.NewStringUTF.?(env, @ptrCast(&buf));
}

fn kpmNativeAdminGrant(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    uid: jni.jint,
) callconv(.c) jni.jstring {
    _ = cls;
    if (uid <= 0) return null;
    var buf: [64:0]u8 = @splat(0);
    const s = kernel_lib.adminGrant(@intCast(uid), buf[0..63]) orelse return null;
    if (s.len == 0) return null;
    buf[s.len] = 0;
    return env.*.*.NewStringUTF.?(env, @ptrCast(&buf));
}

fn kpmNativeAdminGrantProxy(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    controller_uid: jni.jint,
    target_uid: jni.jint,
    controller_tgid: jni.jint,
) callconv(.c) jni.jstring {
    _ = cls;
    if (controller_uid <= 0 or target_uid <= 0 or controller_tgid < 0) return null;
    var buf: [64:0]u8 = @splat(0);
    const s = kernel_lib.adminGrantProxy(
        @intCast(controller_uid),
        @intCast(target_uid),
        @intCast(controller_tgid),
        buf[0..63],
    ) orelse return null;
    if (s.len == 0) return null;
    buf[s.len] = 0;
    return env.*.*.NewStringUTF.?(env, @ptrCast(&buf));
}

fn kpmNativeAdminRevoke(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    uid: jni.jint,
) callconv(.c) jni.jboolean {
    _ = env;
    _ = cls;
    if (uid <= 0) return 0;
    return if (kernel_lib.adminRevoke(@intCast(uid))) 1 else 0;
}

fn kpmNativeAdminClearAll(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
) callconv(.c) jni.jboolean {
    _ = env;
    _ = cls;
    return if (kernel_lib.adminClearAll()) 1 else 0;
}

// ==================== 3.6 Host Sandbox & Plugin Manager JNI 入口 ====================
fn newOwnedJsonJString(env: [*c]jni.JNIEnv, json_slice: []const u8) jni.jstring {
    const a = std.heap.page_allocator;
    const z = a.dupeSentinel(u8, json_slice, 0) catch return null;
    defer a.free(z);
    return env.*.*.NewStringUTF.?(env, z.ptr);
}

fn appendJsonEscaped(out: *std.ArrayList(u8), a: std.mem.Allocator, s: []const u8) !void {
    try out.append(a, '"');
    for (s) |ch| {
        switch (ch) {
            '"' => try out.appendSlice(a, "\\\""),
            '\\' => try out.appendSlice(a, "\\\\"),
            '\n' => try out.appendSlice(a, "\\n"),
            '\r' => try out.appendSlice(a, "\\r"),
            '\t' => try out.appendSlice(a, "\\t"),
            else => {
                if (ch < 0x20) {
                    var b: [6]u8 = undefined;
                    const esc = std.fmt.bufPrint(&b, "\\u{x:0>4}", .{ch}) catch "\\u0020";
                    try out.appendSlice(a, esc);
                } else {
                    try out.append(a, ch);
                }
            },
        }
    }
    try out.append(a, '"');
}

fn buildSandboxResultJson(ok: bool, output: []const u8, err_msg: []const u8) []u8 {
    const a = std.heap.page_allocator;
    var out: std.ArrayList(u8) = .empty;
    out.appendSlice(a, if (ok) "{\"ok\":true,\"output\":" else "{\"ok\":false,\"output\":") catch return out.toOwnedSlice(a) catch &.{};
    appendJsonEscaped(&out, a, output) catch {};
    out.appendSlice(a, ",\"error\":") catch {};
    appendJsonEscaped(&out, a, err_msg) catch {};
    out.append(a, '}') catch {};
    return out.toOwnedSlice(a) catch &.{};
}

fn callSplyraResetLocked(L: ?*lua.lua_State) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);
    _ = lua.lua_getglobal(L, "Splyra");
    if (!lua.lua_istable(L, -1)) return;
    lua.lua_getfield(L, -1, "reset");
    if (!lua.lua_isfunction(L, -1)) return;
    if (lua.lua_pcall(L, 0, 0, 0) != lua.LUA_OK) {
        lua.lua_pop(L, 1);
    }
}

fn initSandboxLocked(plugin_dir: []const u8, native_lib_dir: []const u8) ?*lua.lua_State {
    plugin_loader.setSearchDirs(plugin_dir, native_lib_dir);
    plugin_loader.setRuntimeMode(plugin_loader.RUNTIME_SANDBOX);

    if (lua_engine.getState()) |existing| {
        plugin_loader.register(existing);
        return existing;
    }

    sys_lib.setProcessNameFallback("com.kulipai.splyra");
    const L = lua_engine.initStateOnce() orelse return null;
    builtins.register(L);
    log_lib.register(L);
    sys_lib.register(L);
    memory_lib.initPtrMetatable(L);
    json_lib.register(L);
    crypto_lib.register(L);
    protobuf_lib.register(L);
    fs_lib.register(L);
    bundle_lib.register(L);
    kernel_lib.register(L);
    syscall_lib.register(L);
    plugin_loader.register(L);
    return L;
}

fn hostSandboxNativeInit(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    j_plugin_dir: jni.jstring,
    j_native_lib_dir: jni.jstring,
) callconv(.c) jni.jboolean {
    _ = cls;
    var pdir_slice: []const u8 = "";
    var ndir_slice: []const u8 = "";

    var c_pdir: [*c]const u8 = null;
    if (j_plugin_dir != null) {
        c_pdir = env.*.*.GetStringUTFChars.?(env, j_plugin_dir, null);
        if (c_pdir != null) pdir_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_pdir)));
    }
    defer if (c_pdir != null) env.*.*.ReleaseStringUTFChars.?(env, j_plugin_dir, c_pdir);

    var c_ndir: [*c]const u8 = null;
    if (j_native_lib_dir != null) {
        c_ndir = env.*.*.GetStringUTFChars.?(env, j_native_lib_dir, null);
        if (c_ndir != null) ndir_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_ndir)));
    }
    defer if (c_ndir != null) env.*.*.ReleaseStringUTFChars.?(env, j_native_lib_dir, c_ndir);

    lua_engine.lock();
    defer lua_engine.unlock();
    return if (initSandboxLocked(pdir_slice, ndir_slice) != null) 1 else 0;
}

fn hostSandboxNativeRunBundle(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    code_bytes: jni.jbyteArray,
    res_bytes: jni.jbyteArray,
    j_entry_name: jni.jstring,
) callconv(.c) jni.jstring {
    _ = cls;
    const a = std.heap.page_allocator;

    if (code_bytes == null) {
        const res = buildSandboxResultJson(false, "", "missing code bundle");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    }
    const code_len = env.*.*.GetArrayLength.?(env, code_bytes);
    if (code_len <= 0) {
        const res = buildSandboxResultJson(false, "", "empty code bundle");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    }

    const code_elems = env.*.*.GetByteArrayElements.?(env, code_bytes, null) orelse {
        const res = buildSandboxResultJson(false, "", "failed to read code bytes");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    };
    defer env.*.*.ReleaseByteArrayElements.?(env, code_bytes, code_elems, 2);
    const code_slice: []const u8 = @as([*]const u8, @ptrCast(code_elems))[0..@intCast(code_len)];

    var res_elems: [*c]jni.jbyte = null;
    var res_slice: ?[]const u8 = null;
    if (res_bytes != null) {
        const rlen = env.*.*.GetArrayLength.?(env, res_bytes);
        if (rlen > 0) {
            if (env.*.*.GetByteArrayElements.?(env, res_bytes, null)) |re| {
                res_elems = re;
                res_slice = @as([*]const u8, @ptrCast(re))[0..@intCast(rlen)];
            }
        }
    }
    defer if (res_elems != null) env.*.*.ReleaseByteArrayElements.?(env, res_bytes, res_elems, 2);

    var c_entry: [*c]const u8 = null;
    var entry_slice: []const u8 = "";
    if (j_entry_name != null) {
        c_entry = env.*.*.GetStringUTFChars.?(env, j_entry_name, null);
        if (c_entry != null) entry_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_entry)));
    }
    defer if (c_entry != null) env.*.*.ReleaseStringUTFChars.?(env, j_entry_name, c_entry);

    lua_engine.lock();
    defer lua_engine.unlock();

    if (lua_engine.getState() == null) _ = initSandboxLocked("", "");
    const L = lua_engine.getThreadState() orelse lua_engine.getState() orelse {
        const res = buildSandboxResultJson(false, "", "sandbox LuaJIT init failed");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    };

    callSplyraResetLocked(L);
    bundle.unmountAll();
    if (!bundle.mountBytes(code_slice, res_slice)) {
        const res = buildSandboxResultJson(false, "", "failed to mount sandbox .sly bundle");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    }

    const resolved = (if (entry_slice.len > 0) bundle.findEntry(entry_slice) else null) orelse bundle.resolveEntryScript();
    const entry = resolved orelse {
        const res = buildSandboxResultJson(false, "", "entry script not found inside bundle");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    };

    var chunk_buf: [280:0]u8 = @splat(0);
    const cn = @min(entry.name.len, chunk_buf.len - 2);
    chunk_buf[0] = '@';
    if (cn > 0) @memcpy(chunk_buf[1..][0..cn], entry.name[0..cn]);
    chunk_buf[1 + cn] = 0;

    lua_engine.runStartupScriptNamed(L, entry.data, @ptrCast(&chunk_buf));
    const init_err = lua_engine.getLastInitError();
    if (init_err.len > 0) {
        const res = buildSandboxResultJson(false, "", init_err);
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    }

    const ok_res = buildSandboxResultJson(true, "", "");
    defer a.free(ok_res);
    return newOwnedJsonJString(env, ok_res);
}

fn hostSandboxNativeEval(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    j_code: jni.jstring,
) callconv(.c) jni.jstring {
    _ = cls;
    const a = std.heap.page_allocator;
    if (j_code == null) {
        const res = buildSandboxResultJson(false, "", "empty code");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    }
    const c_code = env.*.*.GetStringUTFChars.?(env, j_code, null) orelse {
        const res = buildSandboxResultJson(false, "", "failed to read code string");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    };
    defer env.*.*.ReleaseStringUTFChars.?(env, j_code, c_code);
    const code = std.mem.span(@as([*:0]const u8, @ptrCast(c_code)));

    lua_engine.lock();
    defer lua_engine.unlock();

    if (lua_engine.getState() == null) _ = initSandboxLocked("", "");
    const L = lua_engine.getThreadState() orelse lua_engine.getState() orelse {
        const res = buildSandboxResultJson(false, "", "sandbox LuaJIT init failed");
        defer a.free(res);
        return newOwnedJsonJString(env, res);
    };

    const eval_mod = @import("repl/eval.zig");
    const ev = eval_mod.evalLuaCode(L, a, code);
    defer a.free(ev.output);

    const json = if (ev.status == 0)
        buildSandboxResultJson(true, ev.output, "")
    else
        buildSandboxResultJson(false, "", ev.output);
    defer a.free(json);
    return newOwnedJsonJString(env, json);
}

fn hostSandboxNativeReset(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
) callconv(.c) jni.jstring {
    _ = cls;
    const a = std.heap.page_allocator;

    lua_engine.lock();
    defer lua_engine.unlock();

    if (lua_engine.getThreadState() orelse lua_engine.getState()) |L| {
        callSplyraResetLocked(L);
    }
    bundle.unmountAll();
    const res = buildSandboxResultJson(true, "Sandbox reset", "");
    defer a.free(res);
    return newOwnedJsonJString(env, res);
}

fn hostSandboxNativePollLogs(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    since_seq: jni.jlong,
) callconv(.c) jni.jstring {
    _ = cls;
    const a = std.heap.page_allocator;
    const seq: u64 = if (since_seq > 0) @intCast(since_seq) else 0;
    const json = log.copyRingJsonSince(a, seq);
    defer a.free(json);
    return newOwnedJsonJString(env, json);
}

fn hostSandboxNativeClearLogs(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
) callconv(.c) void {
    _ = env;
    _ = cls;
    log.clearRing();
}

fn hostSandboxNativeSetKernelToken(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    token_jstr: jni.jstring,
) callconv(.c) jni.jboolean {
    _ = cls;
    if (token_jstr == null) {
        _ = kernel_lib.setSessionTokenFromHex("");
        return 1;
    }
    const c_tok = env.*.*.GetStringUTFChars.?(env, token_jstr, null) orelse return 0;
    defer env.*.*.ReleaseStringUTFChars.?(env, token_jstr, c_tok);
    const slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_tok)));
    return if (kernel_lib.setSessionTokenFromHex(slice)) 1 else 0;
}

fn hostSandboxNativeSetKernelTarget(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    j_pkg: jni.jstring,
    target_uid: jni.jint,
    target_pid: jni.jint,
) callconv(.c) void {
    _ = cls;
    if (j_pkg == null and target_uid <= 0 and target_pid <= 0) {
        kernel_lib.clearTargetContext();
        return;
    }
    var pkg_slice: []const u8 = "";
    var c_pkg: [*c]const u8 = null;
    if (j_pkg != null) {
        c_pkg = env.*.*.GetStringUTFChars.?(env, j_pkg, null);
        if (c_pkg != null) pkg_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_pkg)));
    }
    defer if (c_pkg != null) env.*.*.ReleaseStringUTFChars.?(env, j_pkg, c_pkg);
    const uid_u32: u32 = if (target_uid > 0) @intCast(target_uid) else 0;
    const pid_i32: i32 = if (target_pid > 0) @intCast(target_pid) else 0;
    kernel_lib.setTargetContext(pkg_slice, uid_u32, pid_i32);
}

fn hostSandboxNativeListPlugins(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
) callconv(.c) jni.jstring {
    _ = cls;
    const a = std.heap.page_allocator;
    const json = plugin_loader.listPluginsJson(a);
    defer a.free(json);
    return newOwnedJsonJString(env, json);
}

fn hostSandboxNativeProbePluginSo(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    j_so_path: jni.jstring,
) callconv(.c) jni.jstring {
    _ = cls;
    const a = std.heap.page_allocator;
    if (j_so_path == null) {
        return newOwnedJsonJString(env, "{\"ok\":false,\"error\":\"null path\"}");
    }
    const c_path = env.*.*.GetStringUTFChars.?(env, j_so_path, null) orelse {
        return newOwnedJsonJString(env, "{\"ok\":false,\"error\":\"invalid path string\"}");
    };
    defer env.*.*.ReleaseStringUTFChars.?(env, j_so_path, c_path);
    const path_slice = std.mem.span(@as([*:0]const u8, @ptrCast(c_path)));
    const json = plugin_loader.probePluginSoJson(a, path_slice);
    defer a.free(json);
    return newOwnedJsonJString(env, json);
}

var g_syntax_check_lock: sync.SpinLock = .{};
var g_syntax_check_L: ?*lua.lua_State = null;

fn hostSandboxNativeCheckLuaSyntax(
    env: [*c]jni.JNIEnv,
    cls: jni.jclass,
    code_bytes: jni.jbyteArray,
) callconv(.c) jni.jbyteArray {
    _ = cls;
    if (code_bytes == null) return null;

    const arr_len = env.*.*.GetArrayLength.?(env, @ptrCast(code_bytes));
    const byte_len: usize = if (arr_len > 0) @intCast(arr_len) else 0;
    const elems = env.*.*.GetByteArrayElements.?(env, code_bytes, null) orelse return null;
    defer env.*.*.ReleaseByteArrayElements.?(env, code_bytes, elems, 2);

    g_syntax_check_lock.lock();
    defer g_syntax_check_lock.unlock();

    if (g_syntax_check_L == null) {
        g_syntax_check_L = lua.luaL_newstate();
    }
    const L = g_syntax_check_L orelse return null;
    lua.lua_settop(L, 0);
    defer lua.lua_settop(L, 0);

    const code_ptr: [*]const u8 = @ptrCast(elems);
    if (lua.luaL_loadbuffer(L, code_ptr, byte_len, "@check") == lua.LUA_OK) {
        return null;
    }

    var err_len: usize = 0;
    const err_ptr = lua.lua_tolstring(L, -1, &err_len);
    if (err_ptr == null or err_len == 0) {
        const fallback = "syntax error";
        const j_arr = env.*.*.NewByteArray.?(env, @intCast(fallback.len)) orelse return null;
        env.*.*.SetByteArrayRegion.?(env, j_arr, 0, @intCast(fallback.len), @ptrCast(fallback.ptr));
        return j_arr;
    }

    const out_len: jni.jsize = @intCast(@min(err_len, 4096));
    const j_arr = env.*.*.NewByteArray.?(env, out_len) orelse return null;
    env.*.*.SetByteArrayRegion.?(env, j_arr, 0, out_len, @ptrCast(err_ptr));
    return j_arr;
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
        .name = "nativeStartEngineMultiBundle",
        .signature = "([I[I[Ljava/lang/String;Ljava/lang/String;)V",
        .fnPtr = @ptrCast(@constCast(&nativeStartEngineMultiBundle)),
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
    .{
        .name = "nativeSetKernelToken",
        .signature = "(Ljava/lang/String;)Z",
        .fnPtr = @ptrCast(@constCast(&nativeSetKernelToken)),
    },
};

const java_bridge_methods = [_]jni.JNINativeMethod{
    .{
        .name = "nativeInitLogFile",
        .signature = "(Ljava/lang/String;I)Z",
        .fnPtr = @ptrCast(@constCast(&nativeInitLogFile)),
    },
    .{
        .name = "nativeWriteEmergencyLog",
        .signature = "(Ljava/lang/String;Ljava/lang/String;)V",
        .fnPtr = @ptrCast(@constCast(&nativeWriteEmergencyLog)),
    },
    .{
        .name = "nativeWriteSessionLog",
        .signature = "(ILjava/lang/String;Ljava/lang/String;)V",
        .fnPtr = @ptrCast(@constCast(&nativeWriteSessionLog)),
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

const kpm_native_methods = [_]jni.JNINativeMethod{
    .{
        .name = "nativeAdminStatus",
        .signature = "()Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&kpmNativeAdminStatus)),
    },
    .{
        .name = "nativeAdminGrant",
        .signature = "(I)Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&kpmNativeAdminGrant)),
    },
    .{
        .name = "nativeAdminGrantProxy",
        .signature = "(III)Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&kpmNativeAdminGrantProxy)),
    },
    .{
        .name = "nativeAdminRevoke",
        .signature = "(I)Z",
        .fnPtr = @ptrCast(@constCast(&kpmNativeAdminRevoke)),
    },
    .{
        .name = "nativeAdminClearAll",
        .signature = "()Z",
        .fnPtr = @ptrCast(@constCast(&kpmNativeAdminClearAll)),
    },
};

const host_sandbox_methods = [_]jni.JNINativeMethod{
    .{
        .name = "nativeInitSandbox",
        .signature = "(Ljava/lang/String;Ljava/lang/String;)Z",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeInit)),
    },
    .{
        .name = "nativeRunSandboxBundle",
        .signature = "([B[BLjava/lang/String;)Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeRunBundle)),
    },
    .{
        .name = "nativeEvalSandbox",
        .signature = "(Ljava/lang/String;)Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeEval)),
    },
    .{
        .name = "nativeResetSandbox",
        .signature = "()Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeReset)),
    },
    .{
        .name = "nativePollSandboxLogs",
        .signature = "(J)Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativePollLogs)),
    },
    .{
        .name = "nativeClearSandboxLogs",
        .signature = "()V",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeClearLogs)),
    },
    .{
        .name = "nativeSetSandboxKernelToken",
        .signature = "(Ljava/lang/String;)Z",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeSetKernelToken)),
    },
    .{
        .name = "nativeSetSandboxKernelTarget",
        .signature = "(Ljava/lang/String;II)V",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeSetKernelTarget)),
    },
    .{
        .name = "nativeListPluginsJson",
        .signature = "()Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeListPlugins)),
    },
    .{
        .name = "nativeProbePluginSo",
        .signature = "(Ljava/lang/String;)Ljava/lang/String;",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeProbePluginSo)),
    },
    .{
        .name = "nativeCheckLuaSyntax",
        .signature = "([B)[B",
        .fnPtr = @ptrCast(@constCast(&hostSandboxNativeCheckLuaSyntax)),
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

    const kpm_res = registerClass(env, "com/kulipai/splyra/runtime/KpmNative", &kpm_native_methods);
    if (kpm_res == .failed) return jni.JNI_ERR;

    const sandbox_res = registerClass(env, "com/kulipai/splyra/runtime/HostSandboxNative", &host_sandbox_methods);
    if (sandbox_res == .failed) return jni.JNI_ERR;

    kernel_lib.initHostJniBridge(vm, env, isSelfAppProcess());

    return jni.JNI_VERSION_1_6;
}

// ==================== 5. 聚合全部子模块单元测试 ====================
test {
    _ = @import("core/sync.zig");
    _ = @import("runtime/module_registry.zig");
    _ = @import("runtime/lua_engine.zig");
    _ = @import("runtime/plugin_loader.zig");
    _ = @import("runtime/seccomp_syscall.zig");
    _ = @import("runtime/bundle.zig");
    _ = @import("lua_api/bundle_lib.zig");
    _ = @import("repl/eval.zig");
    _ = memory;
    _ = @import("il2cpp/mod.zig");
}
