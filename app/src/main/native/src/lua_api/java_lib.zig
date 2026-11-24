//! require("Java") 模块：基于 LibXposed API 102 + JNI + Kotlin JavaBridge 的完整 Java 反射、拦截器 Hook 与 Luaj++ 语法糖引擎
const std = @import("std");
const lua = @import("../head/luajit.zig");
const jni = @import("../head/jni.zig");
const log = @import("../libs/log.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
const helpers = @import("helpers.zig");

const TAG: [*:0]const u8 = "Splyra";
const JAVA_REF_MT_NAME: [*:0]const u8 = "Splyra.JavaRef";
const JNI_VERSION_1_6: jni.jint = 0x00010006;

const JavaRefUd = struct {
    ref: jni.jobject,
};

// ==================== 全局 JNI 状态与方法 ID 缓存 ====================

var g_jvm: [*c]jni.JavaVM = null;
var g_bridge_cls: jni.jclass = null;
var g_chain_cls: jni.jclass = null;

var g_cls_object: jni.jclass = null;
var g_cls_string: jni.jclass = null;
var g_cls_boolean: jni.jclass = null;
var g_cls_byte: jni.jclass = null;
var g_cls_short: jni.jclass = null;
var g_cls_character: jni.jclass = null;
var g_cls_integer: jni.jclass = null;
var g_cls_long: jni.jclass = null;
var g_cls_float: jni.jclass = null;
var g_cls_double: jni.jclass = null;
var g_cls_number: jni.jclass = null;
var g_cls_arraylist: jni.jclass = null;
var g_cls_hashmap: jni.jclass = null;
var g_cls_fnref: jni.jclass = null;
var g_cls_throwable: jni.jclass = null;
var g_cls_runtime_exc: jni.jclass = null;
var g_cls_string_arr_elem: jni.jclass = null;

var mid_bool_val: jni.jmethodID = null;
var mid_char_val: jni.jmethodID = null;
var mid_long_val: jni.jmethodID = null;
var mid_double_val: jni.jmethodID = null;
var mid_bool_valueof: jni.jmethodID = null;
var mid_long_valueof: jni.jmethodID = null;
var mid_double_valueof: jni.jmethodID = null;
var mid_throwable_tostring: jni.jmethodID = null;
var mid_throwable_getmsg: jni.jmethodID = null;

var mid_arraylist_init: jni.jmethodID = null;
var mid_arraylist_add: jni.jmethodID = null;
var mid_hashmap_init: jni.jmethodID = null;
var mid_hashmap_put: jni.jmethodID = null;
var mid_fnref_init: jni.jmethodID = null;

// JavaBridge static method IDs
var mid_is_package_ready: jni.jmethodID = null;
var mid_get_app_loader: jni.jmethodID = null;
var mid_set_app_loader: jni.jmethodID = null;
var mid_load_dex: jni.jmethodID = null;
var mid_get_application: jni.jmethodID = null;
var mid_get_top_activity: jni.jmethodID = null;
var mid_find_class: jni.jmethodID = null;
var mid_try_find_class: jni.jmethodID = null;
var mid_has_method_named: jni.jmethodID = null;
var mid_find_field: jni.jmethodID = null;
var mid_find_nested_class: jni.jmethodID = null;
var mid_get_class_methods: jni.jmethodID = null;
var mid_get_class_ctors: jni.jmethodID = null;
var mid_get_class_fields: jni.jmethodID = null;
var mid_resolve_overload: jni.jmethodID = null;
var mid_new_instance: jni.jmethodID = null;
var mid_invoke_method: jni.jmethodID = null;
var mid_invoke_exact: jni.jmethodID = null;
var mid_get_field_val: jni.jmethodID = null;
var mid_set_field_val: jni.jmethodID = null;
var mid_dump_fields: jni.jmethodID = null;
var mid_describe_exec: jni.jmethodID = null;
var mid_describe_field: jni.jmethodID = null;
var mid_new_array: jni.jmethodID = null;
var mid_array_length: jni.jmethodID = null;
var mid_collection_get: jni.jmethodID = null;
var mid_collection_set: jni.jmethodID = null;
var mid_create_proxy: jni.jmethodID = null;
var mid_get_backtrace: jni.jmethodID = null;
var mid_backtrace_log: jni.jmethodID = null;
var mid_xposed_info: jni.jmethodID = null;
var mid_hook_exec: jni.jmethodID = null;
var mid_unhook_handle: jni.jmethodID = null;
var mid_replace_hook_handle: jni.jmethodID = null;
var mid_deoptimize_exec: jni.jmethodID = null;
var mid_invoke_origin: jni.jmethodID = null;
var mid_new_typed_val: jni.jmethodID = null;
var mid_is_instance: jni.jmethodID = null;
var mid_object_tostring: jni.jmethodID = null;

// ChainContext instance method IDs
var mid_chain_exec: jni.jmethodID = null;
var mid_chain_this: jni.jmethodID = null;
var mid_chain_args: jni.jmethodID = null;
var mid_chain_arg: jni.jmethodID = null;
var mid_chain_proceed: jni.jmethodID = null;
var mid_chain_proceed_args: jni.jmethodID = null;
var mid_chain_proceed_with: jni.jmethodID = null;

fn findGlobalClass(env: [*c]jni.JNIEnv, name: [*:0]const u8) jni.jclass {
    const local = env.*.*.FindClass.?(env, name);
    if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
    if (local == null) return null;
    defer env.*.*.DeleteLocalRef.?(env, local);
    return env.*.*.NewGlobalRef.?(env, local);
}

fn findGlobalClassViaLoader(env: [*c]jni.JNIEnv, module_obj: jni.jobject, dot_name: [*:0]const u8, slash_name: [*:0]const u8) jni.jclass {
    if (env.*.*.FindClass.?(env, slash_name)) |direct| {
        defer env.*.*.DeleteLocalRef.?(env, direct);
        return env.*.*.NewGlobalRef.?(env, direct);
    }
    if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
    if (module_obj == null) return null;

    const mod_cls = env.*.*.GetObjectClass.?(env, module_obj) orelse return null;
    defer env.*.*.DeleteLocalRef.?(env, mod_cls);
    const cls_cls = env.*.*.FindClass.?(env, "java/lang/Class") orelse return null;
    defer env.*.*.DeleteLocalRef.?(env, cls_cls);
    const mid_get_cl = env.*.*.GetMethodID.?(env, cls_cls, "getClassLoader", "()Ljava/lang/ClassLoader;") orelse return null;
    const loader = env.*.*.CallObjectMethod.?(env, mod_cls, mid_get_cl) orelse return null;
    defer env.*.*.DeleteLocalRef.?(env, loader);

    const cl_cls = env.*.*.FindClass.?(env, "java/lang/ClassLoader") orelse return null;
    defer env.*.*.DeleteLocalRef.?(env, cl_cls);
    const mid_load = env.*.*.GetMethodID.?(env, cl_cls, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;") orelse return null;
    const jname = env.*.*.NewStringUTF.?(env, dot_name) orelse return null;
    defer env.*.*.DeleteLocalRef.?(env, jname);

    const found = env.*.*.CallObjectMethod.?(env, loader, mid_load, jname);
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        env.*.*.ExceptionClear.?(env);
        return null;
    }
    if (found == null) return null;
    defer env.*.*.DeleteLocalRef.?(env, found);
    return env.*.*.NewGlobalRef.?(env, found);
}

fn getMid(env: [*c]jni.JNIEnv, cls: jni.jclass, name: [*:0]const u8, sig: [*:0]const u8) jni.jmethodID {
    const mid = env.*.*.GetMethodID.?(env, cls, name, sig);
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        env.*.*.ExceptionClear.?(env);
        log.e(TAG, "JNI GetMethodID failed: {s}{s}", .{ std.mem.span(name), std.mem.span(sig) });
        return null;
    }
    return mid;
}

fn getStaticMid(env: [*c]jni.JNIEnv, cls: jni.jclass, name: [*:0]const u8, sig: [*:0]const u8) jni.jmethodID {
    const mid = env.*.*.GetStaticMethodID.?(env, cls, name, sig);
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        env.*.*.ExceptionClear.?(env);
        log.e(TAG, "JNI GetStaticMethodID failed: {s}{s}", .{ std.mem.span(name), std.mem.span(sig) });
        return null;
    }
    return mid;
}

/// 在 SplyraModule.nativeStartEngine 中缓存 JavaVM、JavaBridge 与常用反射方法 ID
pub fn initJniBridge(env: [*c]jni.JNIEnv, thiz: jni.jobject) void {
    if (g_bridge_cls != null) return;

    var vm: [*c]jni.JavaVM = null;
    if (env.*.*.GetJavaVM.?(env, &vm) != jni.JNI_OK or vm == null) return;
    g_jvm = vm;

    g_cls_object = findGlobalClass(env, "java/lang/Object");
    g_cls_string = findGlobalClass(env, "java/lang/String");
    g_cls_string_arr_elem = g_cls_string;
    g_cls_boolean = findGlobalClass(env, "java/lang/Boolean");
    g_cls_byte = findGlobalClass(env, "java/lang/Byte");
    g_cls_short = findGlobalClass(env, "java/lang/Short");
    g_cls_character = findGlobalClass(env, "java/lang/Character");
    g_cls_integer = findGlobalClass(env, "java/lang/Integer");
    g_cls_long = findGlobalClass(env, "java/lang/Long");
    g_cls_float = findGlobalClass(env, "java/lang/Float");
    g_cls_double = findGlobalClass(env, "java/lang/Double");
    g_cls_number = findGlobalClass(env, "java/lang/Number");
    g_cls_arraylist = findGlobalClass(env, "java/util/ArrayList");
    g_cls_hashmap = findGlobalClass(env, "java/util/HashMap");
    g_cls_throwable = findGlobalClass(env, "java/lang/Throwable");
    g_cls_runtime_exc = findGlobalClass(env, "java/lang/RuntimeException");

    if (g_cls_boolean != null) {
        mid_bool_val = env.*.*.GetMethodID.?(env, g_cls_boolean, "booleanValue", "()Z");
        mid_bool_valueof = env.*.*.GetStaticMethodID.?(env, g_cls_boolean, "valueOf", "(Z)Ljava/lang/Boolean;");
    }
    if (g_cls_character != null) {
        mid_char_val = env.*.*.GetMethodID.?(env, g_cls_character, "charValue", "()C");
    }
    if (g_cls_number != null) {
        mid_long_val = env.*.*.GetMethodID.?(env, g_cls_number, "longValue", "()J");
        mid_double_val = env.*.*.GetMethodID.?(env, g_cls_number, "doubleValue", "()D");
    }
    if (g_cls_long != null) {
        mid_long_valueof = env.*.*.GetStaticMethodID.?(env, g_cls_long, "valueOf", "(J)Ljava/lang/Long;");
    }
    if (g_cls_double != null) {
        mid_double_valueof = env.*.*.GetStaticMethodID.?(env, g_cls_double, "valueOf", "(D)Ljava/lang/Double;");
    }
    if (g_cls_throwable != null) {
        mid_throwable_tostring = env.*.*.GetMethodID.?(env, g_cls_throwable, "toString", "()Ljava/lang/String;");
        mid_throwable_getmsg = env.*.*.GetMethodID.?(env, g_cls_throwable, "getMessage", "()Ljava/lang/String;");
    }
    if (g_cls_arraylist != null) {
        mid_arraylist_init = env.*.*.GetMethodID.?(env, g_cls_arraylist, "<init>", "(I)V");
        mid_arraylist_add = env.*.*.GetMethodID.?(env, g_cls_arraylist, "add", "(Ljava/lang/Object;)Z");
    }
    if (g_cls_hashmap != null) {
        mid_hashmap_init = env.*.*.GetMethodID.?(env, g_cls_hashmap, "<init>", "()V");
        mid_hashmap_put = env.*.*.GetMethodID.?(env, g_cls_hashmap, "put", "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;");
    }

    g_cls_fnref = findGlobalClassViaLoader(env, thiz, "com.kulipai.splyra.bridge.LuaFunctionRef", "com/kulipai/splyra/bridge/LuaFunctionRef");
    if (g_cls_fnref != null) {
        mid_fnref_init = getMid(env, g_cls_fnref, "<init>", "(J)V");
    }

    g_chain_cls = findGlobalClassViaLoader(env, thiz, "com.kulipai.splyra.bridge.ChainContext", "com/kulipai/splyra/bridge/ChainContext");
    if (g_chain_cls != null) {
        mid_chain_exec = getMid(env, g_chain_cls, "getExecutable", "()Ljava/lang/reflect/Executable;");
        mid_chain_this = getMid(env, g_chain_cls, "getThisObject", "()Ljava/lang/Object;");
        mid_chain_args = getMid(env, g_chain_cls, "getArgs", "()[Ljava/lang/Object;");
        mid_chain_arg = getMid(env, g_chain_cls, "getArg", "(I)Ljava/lang/Object;");
        mid_chain_proceed = getMid(env, g_chain_cls, "proceed", "()Ljava/lang/Object;");
        mid_chain_proceed_args = getMid(env, g_chain_cls, "proceedArgs", "([Ljava/lang/Object;)Ljava/lang/Object;");
        mid_chain_proceed_with = getMid(env, g_chain_cls, "proceedWith", "(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;");
    }

    g_bridge_cls = findGlobalClassViaLoader(env, thiz, "com.kulipai.splyra.bridge.JavaBridge", "com/kulipai/splyra/bridge/JavaBridge");
    if (g_bridge_cls != null) {
        const b = g_bridge_cls;
        mid_is_package_ready = getStaticMid(env, b, "isPackageReady", "()Z");
        mid_get_app_loader = getStaticMid(env, b, "getAppClassLoader", "()Ljava/lang/ClassLoader;");
        mid_set_app_loader = getStaticMid(env, b, "setAppClassLoader", "(Ljava/lang/ClassLoader;)V");
        mid_load_dex = getStaticMid(env, b, "loadDex", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/ClassLoader;");
        mid_get_application = getStaticMid(env, b, "getApplication", "()Landroid/app/Application;");
        mid_get_top_activity = getStaticMid(env, b, "getTopActivity", "()Landroid/app/Activity;");
        mid_find_class = getStaticMid(env, b, "findClass", "(Ljava/lang/String;Ljava/lang/ClassLoader;)Ljava/lang/Class;");
        mid_try_find_class = getStaticMid(env, b, "tryFindClass", "(Ljava/lang/String;Ljava/lang/ClassLoader;)Ljava/lang/Class;");
        mid_has_method_named = getStaticMid(env, b, "hasMethodNamed", "(Ljava/lang/Class;Ljava/lang/String;)Z");
        mid_find_field = getStaticMid(env, b, "findField", "(Ljava/lang/Class;Ljava/lang/String;)Ljava/lang/reflect/Field;");
        mid_find_nested_class = getStaticMid(env, b, "findNestedClass", "(Ljava/lang/Class;Ljava/lang/String;)Ljava/lang/Class;");
        mid_get_class_methods = getStaticMid(env, b, "getClassMethods", "(Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;II)[Ljava/lang/reflect/Method;");
        mid_get_class_ctors = getStaticMid(env, b, "getClassConstructors", "(Ljava/lang/Class;)[Ljava/lang/reflect/Constructor;");
        mid_get_class_fields = getStaticMid(env, b, "getClassFields", "(Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;I)[Ljava/lang/reflect/Field;");
        mid_resolve_overload = getStaticMid(env, b, "resolveMethodOverload", "(Ljava/lang/Class;Ljava/lang/String;[Ljava/lang/String;Ljava/lang/ClassLoader;)Ljava/lang/reflect/Executable;");
        mid_new_instance = getStaticMid(env, b, "newInstance", "(Ljava/lang/Class;[Ljava/lang/Object;)Ljava/lang/Object;");
        mid_invoke_method = getStaticMid(env, b, "invokeMethod", "(Ljava/lang/Object;Ljava/lang/Class;Ljava/lang/String;[Ljava/lang/Object;Z)Ljava/lang/Object;");
        mid_invoke_exact = getStaticMid(env, b, "invokeExactMethod", "(Ljava/lang/reflect/Executable;Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;");
        mid_get_field_val = getStaticMid(env, b, "getFieldValue", "(Ljava/lang/reflect/Field;Ljava/lang/Object;)Ljava/lang/Object;");
        mid_set_field_val = getStaticMid(env, b, "setFieldValue", "(Ljava/lang/reflect/Field;Ljava/lang/Object;Ljava/lang/Object;)V");
        mid_dump_fields = getStaticMid(env, b, "dumpFields", "(Ljava/lang/Object;)[Ljava/lang/Object;");
        mid_describe_exec = getStaticMid(env, b, "describeExecutable", "(Ljava/lang/reflect/Executable;)[Ljava/lang/Object;");
        mid_describe_field = getStaticMid(env, b, "describeField", "(Ljava/lang/reflect/Field;)[Ljava/lang/Object;");
        mid_new_array = getStaticMid(env, b, "newArray", "(Ljava/lang/String;I[Ljava/lang/Object;)Ljava/lang/Object;");
        mid_array_length = getStaticMid(env, b, "arrayLength", "(Ljava/lang/Object;)I");
        mid_collection_get = getStaticMid(env, b, "collectionGet", "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;");
        mid_collection_set = getStaticMid(env, b, "collectionSet", "(Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/Object;)V");
        mid_create_proxy = getStaticMid(env, b, "createProxy", "(Ljava/lang/ClassLoader;[Ljava/lang/String;[Ljava/lang/String;[Lcom/kulipai/splyra/bridge/LuaFunctionRef;Lcom/kulipai/splyra/bridge/LuaFunctionRef;)Ljava/lang/Object;");
        mid_get_backtrace = getStaticMid(env, b, "getBacktrace", "()[Ljava/lang/String;");
        mid_backtrace_log = getStaticMid(env, b, "backtraceLog", "(Ljava/lang/String;)V");
        mid_xposed_info = getStaticMid(env, b, "xposedInfo", "()[Ljava/lang/Object;");
        // 注意：LSPosed 运行时会随机重命名 io.github.libxposed.api 包名，故 JNI 边界统一使用 Ljava/lang/Object; 传递 HookHandle
        mid_hook_exec = getStaticMid(env, b, "hookExecutable", "(Ljava/lang/reflect/Executable;JILjava/lang/String;Ljava/lang/String;)Ljava/lang/Object;");
        mid_unhook_handle = getStaticMid(env, b, "unhookHandle", "(Ljava/lang/Object;)V");
        mid_replace_hook_handle = getStaticMid(env, b, "replaceHookHandle", "(Ljava/lang/Object;J)Ljava/lang/Object;");
        mid_deoptimize_exec = getStaticMid(env, b, "deoptimizeExecutable", "(Ljava/lang/reflect/Executable;)Z");
        mid_invoke_origin = getStaticMid(env, b, "invokeOrigin", "(Ljava/lang/reflect/Executable;Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;");
        mid_new_typed_val = getStaticMid(env, b, "newTypedValue", "(Ljava/lang/String;Ljava/lang/Object;)Lcom/kulipai/splyra/bridge/TypedValue;");
        mid_is_instance = getStaticMid(env, b, "isInstance", "(Ljava/lang/Class;Ljava/lang/Object;)Z");
        mid_object_tostring = getStaticMid(env, b, "objectToString", "(Ljava/lang/Object;)Ljava/lang/String;");
    }
}

fn acquireEnv() [*c]jni.JNIEnv {
    const jvm = g_jvm;
    if (jvm == null) return null;
    var env_raw: ?*anyopaque = null;
    const rc = jvm.*.*.GetEnv.?(jvm, &env_raw, JNI_VERSION_1_6);
    if (rc == jni.JNI_OK and env_raw != null) {
        return @as([*c]jni.JNIEnv, @ptrCast(@alignCast(env_raw.?)));
    }
    var env_attached: [*c]jni.JNIEnv = null;
    if (jvm.*.*.AttachCurrentThreadAsDaemon.?(jvm, &env_attached, null) == jni.JNI_OK and env_attached != null) {
        return env_attached;
    }
    return null;
}

fn requireBridge(L: ?*lua.lua_State) [*c]jni.JNIEnv {
    const env = acquireEnv();
    if (env == null) {
        _ = lua.luaL_error(L, "JVM not attached (Java module requires Android runtime)");
        unreachable;
    }
    if (g_bridge_cls == null) {
        _ = lua.luaL_error(L, "JavaBridge class not initialized");
        unreachable;
    }
    return env;
}

fn raiseJavaExceptionIfAny(L: ?*lua.lua_State, env: [*c]jni.JNIEnv) void {
    if (env.*.*.ExceptionCheck.?(env) == 0) return;
    const thr = env.*.*.ExceptionOccurred.?(env);
    env.*.*.ExceptionClear.?(env);
    if (thr != null and mid_throwable_tostring != null) {
        defer env.*.*.DeleteLocalRef.?(env, thr);
        const jstr: jni.jstring = env.*.*.CallObjectMethod.?(env, thr, mid_throwable_tostring);
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        if (jstr != null) {
            defer env.*.*.DeleteLocalRef.?(env, jstr);
            if (env.*.*.GetStringUTFChars.?(env, jstr, null)) |cstr| {
                defer env.*.*.ReleaseStringUTFChars.?(env, jstr, cstr);
                _ = lua.luaL_error(L, "%s", cstr);
                return;
            }
        }
    }
    _ = lua.luaL_error(L, "Java exception thrown");
}

// ==================== JavaRef Userdata 与 __gc ====================

fn checkJavaRefUd(L: ?*lua.lua_State, idx: c_int) ?*JavaRefUd {
    const raw = lua.luaL_testudata(L, idx, JAVA_REF_MT_NAME) orelse return null;
    return @ptrCast(@alignCast(raw));
}

fn extractJavaRef(L: ?*lua.lua_State, idx: c_int) jni.jobject {
    if (checkJavaRefUd(L, idx)) |ud| return ud.ref;
    const t = lua.lua_type(L, idx);
    if (t == lua.LUA_TUSERDATA) {
        lua.lua_getfenv(L, idx);
        if (lua.lua_istable(L, -1)) {
            lua.lua_getfield(L, -1, "_ref");
            const r = if (checkJavaRefUd(L, -1)) |ud| ud.ref else null;
            lua.lua_pop(L, 2);
            return r;
        }
        lua.lua_pop(L, 1);
        return null;
    }
    if (t == lua.LUA_TTABLE) {
        lua.lua_getfield(L, idx, "_ref");
        const r = if (checkJavaRefUd(L, -1)) |ud| ud.ref else null;
        lua.lua_pop(L, 1);
        return r;
    }
    return null;
}

/// Java._newProxy(mt, stateTbl) -> 0-byte userdata（用于让 #instance 在 LuaJIT 2.1 下稳定触发 __len）
fn l_new_proxy(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    const has_env = !lua.lua_isnoneornil(L, 2);
    _ = lua.lua_newuserdata(L, 0) orelse return lua.luaL_error(L, "out of memory");
    const ud_idx = lua.lua_gettop(L);
    lua.lua_pushvalue(L, 1);
    _ = lua.lua_setmetatable(L, ud_idx);
    if (has_env) {
        lua.lua_pushvalue(L, 2);
        _ = lua.lua_setfenv(L, ud_idx);
    }
    return 1;
}

fn l_javaref_gc(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkJavaRefUd(L, 1) orelse return 0;
    if (ud.ref != null) {
        const env = acquireEnv();
        if (env != null) {
            env.*.*.DeleteGlobalRef.?(env, ud.ref);
        }
        ud.ref = null;
    }
    return 0;
}

fn l_javaref_eq(L: ?*lua.lua_State) callconv(.c) c_int {
    const a = extractJavaRef(L, 1);
    const b = extractJavaRef(L, 2);
    if (a == null or b == null) {
        lua.lua_pushboolean(L, if (a == null and b == null) 1 else 0);
        return 1;
    }
    const env = acquireEnv();
    if (env == null) {
        lua.lua_pushboolean(L, if (a == b) 1 else 0);
        return 1;
    }
    const same = env.*.*.IsSameObject.?(env, a, b) != 0;
    lua.lua_pushboolean(L, if (same) 1 else 0);
    return 1;
}

fn ensureJavaRefMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, JAVA_REF_MT_NAME) != 0) {
        const mt = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_javaref_gc);
        lua.lua_setfield(L, mt, "__gc");
        lua.lua_pushcfunction(L, l_javaref_eq);
        lua.lua_setfield(L, mt, "__eq");
    }
    lua.lua_pop(L, 1);
}

fn pushJavaGlobalRef(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, local_obj: jni.jobject) c_int {
    if (local_obj == null) {
        lua.lua_pushnil(L);
        return 1;
    }
    const gref = env.*.*.NewGlobalRef.?(env, local_obj);
    if (gref == null) {
        lua.lua_pushnil(L);
        return 1;
    }
    const raw = lua.lua_newuserdata(L, @sizeOf(JavaRefUd)) orelse {
        env.*.*.DeleteGlobalRef.?(env, gref);
        return lua.luaL_error(L, "out of memory allocating JavaRef");
    };
    const ud: *JavaRefUd = @ptrCast(@alignCast(raw));
    ud.* = .{ .ref = gref };
    _ = lua.luaL_getmetatable(L, JAVA_REF_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    return 1;
}

fn pushJStringToLua(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, jstr: jni.jstring) void {
    if (jstr == null) {
        lua.lua_pushnil(L);
        return;
    }
    if (env.*.*.GetStringUTFChars.?(env, jstr, null)) |cstr| {
        defer env.*.*.ReleaseStringUTFChars.?(env, jstr, cstr);
        const span = std.mem.span(@as([*:0]const u8, @ptrCast(cstr)));
        lua.lua_pushlstring(L, span.ptr, span.len);
    } else {
        lua.lua_pushnil(L);
    }
}

fn pushI64AsLuaNumber(L: ?*lua.lua_State, val: i64) void {
    const min_int: i64 = @intCast(std.math.minInt(lua.lua_Integer));
    const max_int: i64 = @intCast(std.math.maxInt(lua.lua_Integer));
    if (val >= min_int and val <= max_int) {
        lua.lua_pushinteger(L, @intCast(val));
    } else {
        lua.lua_pushnumber(L, @floatFromInt(val));
    }
}

/// 将任意 Java Object 转为 Lua 原语（String/Boolean/Number）或 JavaRef userdata（供 Lua OO 层包装为 Instance）
fn pushJavaObject(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, obj: jni.jobject, force_ref: bool) c_int {
    if (obj == null) {
        lua.lua_pushnil(L);
        return 1;
    }
    if (!force_ref) {
        if (g_cls_string != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_string) != 0) {
            pushJStringToLua(L, env, obj);
            return 1;
        }
        if (g_cls_boolean != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_boolean) != 0) {
            const b = env.*.*.CallBooleanMethod.?(env, obj, mid_bool_val);
            lua.lua_pushboolean(L, if (b != 0) 1 else 0);
            return 1;
        }
        if (g_cls_character != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_character) != 0) {
            const c = env.*.*.CallCharMethod.?(env, obj, mid_char_val);
            lua.lua_pushinteger(L, @intCast(c));
            return 1;
        }
        if ((g_cls_byte != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_byte) != 0) or
            (g_cls_short != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_short) != 0) or
            (g_cls_integer != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_integer) != 0) or
            (g_cls_long != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_long) != 0))
        {
            const v = env.*.*.CallLongMethod.?(env, obj, mid_long_val);
            pushI64AsLuaNumber(L, v);
            return 1;
        }
        if ((g_cls_float != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_float) != 0) or
            (g_cls_double != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_double) != 0))
        {
            const d = env.*.*.CallDoubleMethod.?(env, obj, mid_double_val);
            lua.lua_pushnumber(L, d);
            return 1;
        }
    }
    return pushJavaGlobalRef(L, env, obj);
}

fn luaToJObject(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, idx_in: c_int, depth: u8) jni.jobject {
    const abs_idx = if (idx_in < 0) lua.lua_gettop(L) + idx_in + 1 else idx_in;
    const t = lua.lua_type(L, abs_idx);
    switch (t) {
        lua.LUA_TNIL, lua.LUA_TNONE => return null,
        lua.LUA_TBOOLEAN => {
            if (g_cls_boolean == null or mid_bool_valueof == null) return null;
            const b: jni.jboolean = if (lua.lua_toboolean(L, abs_idx) != 0) 1 else 0;
            return env.*.*.CallStaticObjectMethod.?(env, g_cls_boolean, mid_bool_valueof, b);
        },
        lua.LUA_TSTRING => {
            const ptr = lua.lua_tolstring(L, abs_idx, null);
            return if (ptr != null) env.*.*.NewStringUTF.?(env, ptr) else null;
        },
        lua.LUA_TNUMBER => {
            const num = lua.lua_tonumber(L, abs_idx);
            const i_min: f64 = -9007199254740992.0; // -2^53
            const i_max: f64 = 9007199254740992.0; // +2^53
            if (num >= i_min and num <= i_max) {
                const as_i64: i64 = @intFromFloat(num);
                if (@as(f64, @floatFromInt(as_i64)) == num) {
                    if (g_cls_long != null and mid_long_valueof != null) {
                        return env.*.*.CallStaticObjectMethod.?(env, g_cls_long, mid_long_valueof, as_i64);
                    }
                }
            }
            if (g_cls_double != null and mid_double_valueof != null) {
                return env.*.*.CallStaticObjectMethod.?(env, g_cls_double, mid_double_valueof, num);
            }
            return null;
        },
        lua.LUA_TUSERDATA => {
            if (checkJavaRefUd(L, abs_idx)) |ud| {
                return if (ud.ref != null) env.*.*.NewLocalRef.?(env, ud.ref) else null;
            }
            if (extractJavaRef(L, abs_idx)) |gref| {
                return env.*.*.NewLocalRef.?(env, gref);
            }
            return null;
        },
        lua.LUA_TFUNCTION => {
            if (g_cls_fnref == null or mid_fnref_init == null) return null;
            lua.lua_pushvalue(L, abs_idx);
            const ref_id = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
            const args = [1]jni.jvalue{.{ .j = @intCast(ref_id) }};
            return env.*.*.NewObjectA.?(env, g_cls_fnref, mid_fnref_init, &args);
        },
        lua.LUA_TTABLE => {
            // 若是 Splyra Java 包装表（含 _ref 字段），直接提取底层 GlobalRef
            lua.lua_getfield(L, abs_idx, "_ref");
            if (checkJavaRefUd(L, -1)) |ud| {
                const gref = ud.ref;
                lua.lua_pop(L, 1);
                return if (gref != null) env.*.*.NewLocalRef.?(env, gref) else null;
            }
            lua.lua_pop(L, 1);

            if (depth >= 12) return null;

            // 判断纯顺序数组还是键值表 / 回调映射表
            var arr_len = lua.lua_objlen(L, abs_idx);
            var is_array = arr_len > 0;
            if (is_array) {
                lua.lua_pushnil(L);
                while (lua.lua_next(L, abs_idx) != 0) {
                    lua.lua_pop(L, 1); // pop value, keep key
                    if (lua.lua_type(L, -1) != lua.LUA_TNUMBER) {
                        is_array = false;
                        lua.lua_pop(L, 1);
                        break;
                    }
                    const kv = lua.lua_tonumber(L, -1);
                    const ki: usize = @intFromFloat(@max(0.0, kv));
                    if (@as(f64, @floatFromInt(ki)) != kv or ki < 1 or ki > arr_len) {
                        is_array = false;
                        lua.lua_pop(L, 1);
                        break;
                    }
                }
            }

            if (is_array and g_cls_arraylist != null and mid_arraylist_init != null) {
                const init_args = [1]jni.jvalue{.{ .i = @intCast(arr_len) }};
                const list = env.*.*.NewObjectA.?(env, g_cls_arraylist, mid_arraylist_init, &init_args) orelse return null;
                var i: c_int = 1;
                while (i <= @as(c_int, @intCast(arr_len))) : (i += 1) {
                    lua.lua_rawgeti(L, abs_idx, i);
                    const elem = luaToJObject(L, env, -1, depth + 1);
                    lua.lua_pop(L, 1);
                    _ = env.*.*.CallBooleanMethod.?(env, list, mid_arraylist_add, elem);
                    if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
                }
                return list;
            }

            // 空表也检查一下是否有 key，真正空表转为 ArrayList(0) 或 HashMap
            arr_len = 0;
            if (g_cls_hashmap != null and mid_hashmap_init != null) {
                const map = env.*.*.NewObjectA.?(env, g_cls_hashmap, mid_hashmap_init, null) orelse return null;
                lua.lua_pushnil(L);
                while (lua.lua_next(L, abs_idx) != 0) {
                    const jval = luaToJObject(L, env, -1, depth + 1);
                    const jkey = luaToJObject(L, env, -2, depth + 1);
                    _ = env.*.*.CallObjectMethod.?(env, map, mid_hashmap_put, jkey, jval);
                    if (jval != null) env.*.*.DeleteLocalRef.?(env, jval);
                    if (jkey != null) env.*.*.DeleteLocalRef.?(env, jkey);
                    lua.lua_pop(L, 1);
                }
                return map;
            }
            return null;
        },
        else => return null,
    }
}

fn luaTableToObjectArray(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, tbl_idx: c_int) jni.jobjectArray {
    if (lua.lua_isnoneornil(L, tbl_idx)) return null;
    const abs_idx = if (tbl_idx < 0) lua.lua_gettop(L) + tbl_idx + 1 else tbl_idx;
    if (!lua.lua_istable(L, abs_idx)) return null;

    const len: jni.jsize = @intCast(lua.lua_objlen(L, abs_idx));
    const arr = env.*.*.NewObjectArray.?(env, len, g_cls_object, null) orelse return null;
    var i: jni.jsize = 0;
    while (i < len) : (i += 1) {
        lua.lua_rawgeti(L, abs_idx, @intCast(i + 1));
        const obj = luaToJObject(L, env, -1, 0);
        lua.lua_pop(L, 1);
        env.*.*.SetObjectArrayElement.?(env, arr, i, obj);
        if (obj != null) env.*.*.DeleteLocalRef.?(env, obj);
    }
    return arr;
}

fn luaTableToStringArray(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, tbl_idx: c_int) jni.jobjectArray {
    if (lua.lua_isnoneornil(L, tbl_idx)) return null;
    const abs_idx = if (tbl_idx < 0) lua.lua_gettop(L) + tbl_idx + 1 else tbl_idx;
    if (!lua.lua_istable(L, abs_idx)) return null;

    const len: jni.jsize = @intCast(lua.lua_objlen(L, abs_idx));
    const arr = env.*.*.NewObjectArray.?(env, len, g_cls_string_arr_elem, null) orelse return null;
    var i: jni.jsize = 0;
    while (i < len) : (i += 1) {
        lua.lua_rawgeti(L, abs_idx, @intCast(i + 1));
        const sptr = lua.lua_tolstring(L, -1, null);
        const js = if (sptr != null) env.*.*.NewStringUTF.?(env, sptr) else null;
        lua.lua_pop(L, 1);
        env.*.*.SetObjectArrayElement.?(env, arr, i, js);
        if (js != null) env.*.*.DeleteLocalRef.?(env, js);
    }
    return arr;
}

fn pushJObjectArrayToLua(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, arr: jni.jobjectArray, force_ref: bool) c_int {
    if (arr == null) {
        lua.lua_createtable(L, 0, 0);
        return 1;
    }
    const len = env.*.*.GetArrayLength.?(env, arr);
    lua.lua_createtable(L, len, 0);
    const tbl = lua.lua_gettop(L);
    var i: jni.jsize = 0;
    while (i < len) : (i += 1) {
        const elem = env.*.*.GetObjectArrayElement.?(env, arr, i);
        _ = pushJavaObject(L, env, elem, force_ref);
        if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
        lua.lua_rawseti(L, tbl, @intCast(i + 1));
    }
    return 1;
}

fn optJString(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, idx: c_int) jni.jstring {
    if (lua.lua_isnoneornil(L, idx)) return null;
    const p = lua.lua_tolstring(L, idx, null);
    if (p == null) return null;
    return env.*.*.NewStringUTF.?(env, p);
}

// ==================== 供 Kotlin JavaBridge 回调进 Lua 的导出实现 ====================

pub fn onNativeInvokeHook(env: [*c]jni.JNIEnv, hook_id: i64, chain_ctx: jni.jobject) jni.jobject {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getState() orelse return null;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    _ = env.*.*.PushLocalFrame.?(env, 32);

    _ = lua.lua_getglobal(L, "__SPLYRA_JAVA_ON_HOOK");
    if (!lua.lua_isfunction(L, -1)) {
        _ = env.*.*.PopLocalFrame.?(env, null);
        log.e(TAG, "__SPLYRA_JAVA_ON_HOOK dispatcher missing", .{});
        return null;
    }

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, @intCast(hook_id));
    _ = pushJavaGlobalRef(L, env, chain_ctx);

    if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
        const eptr = lua.lua_tolstring(L, -1, null);
        const emsg: [*:0]const u8 = if (eptr != null) @ptrCast(eptr) else "Lua hook error";
        log.e(TAG, "Java hook error: {s}", .{std.mem.span(emsg)});
        _ = env.*.*.PopLocalFrame.?(env, null);
        if (g_cls_runtime_exc != null) {
            _ = env.*.*.ThrowNew.?(env, g_cls_runtime_exc, emsg);
        }
        return null;
    }

    const res_local = luaToJObject(L, env, -1, 0);
    return env.*.*.PopLocalFrame.?(env, res_local);
}

pub fn onNativeInvokeProxy(env: [*c]jni.JNIEnv, callback_id: i64, jmethod_name: jni.jstring, jargs: jni.jobjectArray) jni.jobject {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getState() orelse return null;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    _ = env.*.*.PushLocalFrame.?(env, 32);

    _ = lua.lua_getglobal(L, "__SPLYRA_JAVA_ON_PROXY");
    if (!lua.lua_isfunction(L, -1)) {
        _ = env.*.*.PopLocalFrame.?(env, null);
        return null;
    }

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, @intCast(callback_id));
    pushJStringToLua(L, env, jmethod_name);
    _ = pushJObjectArrayToLua(L, env, jargs, false);

    if (lua.lua_pcall(L, 3, 1, 0) != lua.LUA_OK) {
        const eptr = lua.lua_tolstring(L, -1, null);
        const emsg: [*:0]const u8 = if (eptr != null) @ptrCast(eptr) else "Lua proxy error";
        log.e(TAG, "Java proxy error: {s}", .{std.mem.span(emsg)});
        _ = env.*.*.PopLocalFrame.?(env, null);
        if (g_cls_runtime_exc != null) {
            _ = env.*.*.ThrowNew.?(env, g_cls_runtime_exc, emsg);
        }
        return null;
    }

    const res_local = luaToJObject(L, env, -1, 0);
    return env.*.*.PopLocalFrame.?(env, res_local);
}

pub fn onNativeReleaseCallback(callback_id: i64) void {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getState() orelse return;
    lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, @intCast(callback_id));
}

fn hasGlobalFn(L: ?*lua.lua_State, name: [*:0]const u8) bool {
    _ = lua.lua_getglobal(L, name);
    const is_fn = lua.lua_isfunction(L, -1);
    lua.lua_pop(L, 1);
    return is_fn;
}

fn ensureJavaModuleLoaded(L: ?*lua.lua_State) bool {
    if (hasGlobalFn(L, "__SPLYRA_JAVA_ON_LIFECYCLE")) return true;
    _ = lua.lua_getglobal(L, "require");
    if (!lua.lua_isfunction(L, -1)) {
        lua.lua_pop(L, 1);
        return false;
    }
    lua.lua_pushstring(L, "Java");
    if (lua.lua_pcall(L, 1, 0, 0) != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "unknown error";
        log.e(TAG, "lazy require(\"Java\") failed: {s}", .{emsg});
        lua.lua_pop(L, 1);
        return false;
    }
    return hasGlobalFn(L, "__SPLYRA_JAVA_ON_LIFECYCLE");
}

fn dispatchLifecycle(L: ?*lua.lua_State, event_name: [*:0]const u8, param_stack_idx: c_int) void {
    const abs_param = if (param_stack_idx < 0) lua.lua_gettop(L) + param_stack_idx + 1 else param_stack_idx;
    _ = lua.lua_getglobal(L, "__SPLYRA_JAVA_ON_LIFECYCLE");
    if (!lua.lua_isfunction(L, -1)) {
        lua.lua_pop(L, 1);
        return;
    }
    lua.lua_pushstring(L, event_name);
    lua.lua_pushvalue(L, abs_param);
    if (lua.lua_pcall(L, 2, 0, 0) != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "unknown error";
        log.e(TAG, "{s} dispatch error: {s}", .{ std.mem.span(event_name), emsg });
        lua.lua_pop(L, 1);
    }
}

pub fn onNativePackageLoaded(
    env: [*c]jni.JNIEnv,
    jpkg: jni.jstring,
    is_first: bool,
    default_loader: jni.jobject,
    app_info: jni.jobject,
) void {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getState() orelse return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    const event_name: [*:0]const u8 = if (is_first) "onPackageLoaded" else "onSubPackageLoaded";
    if (!hasGlobalFn(L, event_name)) return;
    if (!ensureJavaModuleLoaded(L)) return;

    lua.lua_createtable(L, 0, 5);
    const tbl = lua.lua_gettop(L);
    pushJStringToLua(L, env, jpkg);
    lua.lua_setfield(L, tbl, "packageName");
    lua.lua_pushboolean(L, if (is_first) 1 else 0);
    lua.lua_setfield(L, tbl, "isFirstPackage");
    _ = pushJavaGlobalRef(L, env, default_loader);
    lua.lua_setfield(L, tbl, "defaultClassLoader");
    _ = pushJavaGlobalRef(L, env, default_loader);
    lua.lua_setfield(L, tbl, "classLoader");
    _ = pushJavaGlobalRef(L, env, app_info);
    lua.lua_setfield(L, tbl, "appInfo");

    dispatchLifecycle(L, event_name, tbl);
}

pub fn onNativePackageReady(
    env: [*c]jni.JNIEnv,
    jpkg: jni.jstring,
    is_first: bool,
    loader: jni.jobject,
    default_loader: jni.jobject,
    app_info: jni.jobject,
    app_component_factory: jni.jobject,
) void {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getState() orelse return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    const event_name: [*:0]const u8 = if (is_first) "onPackageReady" else "onSubPackageReady";
    const has_user_cb = hasGlobalFn(L, event_name);
    const has_java_loaded = is_first and hasGlobalFn(L, "__SPLYRA_JAVA_ON_LIFECYCLE");
    if (!has_user_cb and !has_java_loaded) return;
    if (!ensureJavaModuleLoaded(L)) return;

    lua.lua_createtable(L, 0, 6);
    const tbl = lua.lua_gettop(L);
    pushJStringToLua(L, env, jpkg);
    lua.lua_setfield(L, tbl, "packageName");
    lua.lua_pushboolean(L, if (is_first) 1 else 0);
    lua.lua_setfield(L, tbl, "isFirstPackage");
    _ = pushJavaGlobalRef(L, env, loader);
    lua.lua_setfield(L, tbl, "classLoader");
    _ = pushJavaGlobalRef(L, env, default_loader);
    lua.lua_setfield(L, tbl, "defaultClassLoader");
    _ = pushJavaGlobalRef(L, env, app_info);
    lua.lua_setfield(L, tbl, "appInfo");
    _ = pushJavaGlobalRef(L, env, app_component_factory);
    lua.lua_setfield(L, tbl, "appComponentFactory");

    dispatchLifecycle(L, event_name, tbl);
}

pub fn onNativeSystemServerStarting(env: [*c]jni.JNIEnv, loader: jni.jobject) void {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getState() orelse return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    const has_user_cb = hasGlobalFn(L, "onSystemServerStarting");
    const has_java_loaded = hasGlobalFn(L, "__SPLYRA_JAVA_ON_LIFECYCLE");
    if (!has_user_cb and !has_java_loaded) return;
    if (!ensureJavaModuleLoaded(L)) return;

    lua.lua_createtable(L, 0, 2);
    const tbl = lua.lua_gettop(L);
    lua.lua_pushstring(L, "android");
    lua.lua_setfield(L, tbl, "packageName");
    _ = pushJavaGlobalRef(L, env, loader);
    lua.lua_setfield(L, tbl, "classLoader");

    dispatchLifecycle(L, "onSystemServerStarting", tbl);
}

pub fn onNativeApplicationCreate(env: [*c]jni.JNIEnv, app: jni.jobject) void {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getState() orelse return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    if (!hasGlobalFn(L, "onApplicationCreate")) return;
    if (!ensureJavaModuleLoaded(L)) return;

    _ = pushJavaGlobalRef(L, env, app);
    dispatchLifecycle(L, "onApplicationCreate", -1);
}

// ==================== Lua C 绑定原语 ====================

fn l_is_ready(L: ?*lua.lua_State) callconv(.c) c_int {
    if (g_bridge_cls == null or mid_is_package_ready == null) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    const env = acquireEnv();
    if (env == null) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    const r = env.*.*.CallStaticBooleanMethod.?(env, g_bridge_cls, mid_is_package_ready);
    if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
    lua.lua_pushboolean(L, if (r != 0) 1 else 0);
    return 1;
}

fn l_get_class_loader(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const loader = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_app_loader);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, loader);
}

fn l_set_class_loader(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    const loader = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected ClassLoader object");
    env.*.*.CallStaticVoidMethod.?(env, g_bridge_cls, mid_set_app_loader, loader);
    raiseJavaExceptionIfAny(L, env);
    return 0;
}

fn l_load_dex(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jp = optJString(L, env, 1) orelse return lua.luaL_error(L, "dexPath string required");
    const jopt = optJString(L, env, 2);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_load_dex, jp, jopt);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_application(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_application);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_top_activity(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_top_activity);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_find_class(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jname = optJString(L, env, 1) orelse return lua.luaL_error(L, "class name string required");
    const jloader = extractJavaRef(L, 2);
    const try_only = lua.lua_toboolean(L, 3) != 0;
    const mid = if (try_only) mid_try_find_class else mid_find_class;
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid, jname, jloader);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_has_method(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const jname = optJString(L, env, 2) orelse return lua.luaL_error(L, "method name required");
    const res = env.*.*.CallStaticBooleanMethod.?(env, g_bridge_cls, mid_has_method_named, cls, jname);
    raiseJavaExceptionIfAny(L, env);
    lua.lua_pushboolean(L, if (res != 0) 1 else 0);
    return 1;
}

fn l_raw_find_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const jname = optJString(L, env, 2) orelse return lua.luaL_error(L, "field name required");
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_find_field, cls, jname);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_find_nested_class(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const jname = optJString(L, env, 2) orelse return lua.luaL_error(L, "nested class name required");
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_find_nested_class, cls, jname);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_get_methods(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const jname = optJString(L, env, 2);
    const jret = optJString(L, env, 3);
    const pcount: jni.jint = if (lua.lua_isnoneornil(L, 4)) -1 else @intCast(lua.lua_tointeger(L, 4));
    const stat_f: jni.jint = if (lua.lua_isnoneornil(L, 5)) -1 else (if (lua.lua_toboolean(L, 5) != 0) 1 else 0);
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_class_methods, cls, jname, jret, pcount, stat_f);
    raiseJavaExceptionIfAny(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_ctors(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_class_ctors, cls);
    raiseJavaExceptionIfAny(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_fields(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const jname = optJString(L, env, 2);
    const jtype = optJString(L, env, 3);
    const stat_f: jni.jint = if (lua.lua_isnoneornil(L, 4)) -1 else (if (lua.lua_toboolean(L, 4) != 0) 1 else 0);
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_class_fields, cls, jname, jtype, stat_f);
    raiseJavaExceptionIfAny(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_resolve_overload(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const jname = optJString(L, env, 2) orelse return lua.luaL_error(L, "method name required");
    const tnames = luaTableToStringArray(L, env, 3) orelse return lua.luaL_error(L, "expected type name array");
    const jloader = extractJavaRef(L, 4);
    const exec = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_resolve_overload, cls, jname, tnames, jloader);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, exec);
}

fn l_raw_new_instance(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const jargs = luaTableToObjectArray(L, env, 2);
    const obj = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_new_instance, cls, jargs);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, obj);
}

fn l_raw_invoke_method(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const target = extractJavaRef(L, 1);
    const cls = extractJavaRef(L, 2) orelse return lua.luaL_error(L, "expected Class ref");
    const jname = optJString(L, env, 3) orelse return lua.luaL_error(L, "method name required");
    const jargs = luaTableToObjectArray(L, env, 4);
    const strict_stat: jni.jboolean = if (lua.lua_toboolean(L, 5) != 0) 1 else 0;
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_invoke_method, target, cls, jname, jargs, strict_stat);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_invoke_exact(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const exec = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Executable ref");
    const target = extractJavaRef(L, 2);
    const jargs = luaTableToObjectArray(L, env, 3);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_invoke_exact, exec, target, jargs);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_get_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const fld = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Field ref");
    const target = extractJavaRef(L, 2);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_field_val, fld, target);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_set_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const fld = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Field ref");
    const target = extractJavaRef(L, 2);
    const val = luaToJObject(L, env, 3, 0);
    env.*.*.CallStaticVoidMethod.?(env, g_bridge_cls, mid_set_field_val, fld, target, val);
    raiseJavaExceptionIfAny(L, env);
    return 0;
}

fn l_raw_dump_fields(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const target = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Object ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_dump_fields, target);
    raiseJavaExceptionIfAny(L, env);
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_describe_exec(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const exec = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Executable ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_describe_exec, exec);
    raiseJavaExceptionIfAny(L, env);
    // 注意元素 6 ([5] 0-based -> [6] 1-based) 为 declaringClass (java.lang.Class)，其余自动拆箱！
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_describe_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const fld = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Field ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_describe_field, fld);
    raiseJavaExceptionIfAny(L, env);
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_object_class(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const obj = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Java instance");
    const cls = env.*.*.GetObjectClass.?(env, obj);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, cls);
}

fn l_raw_object_tostring(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const obj = extractJavaRef(L, 1);
    const jstr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_object_tostring, obj);
    raiseJavaExceptionIfAny(L, env);
    pushJStringToLua(L, env, jstr);
    return 1;
}

fn l_raw_is_instance(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Class ref");
    const obj = extractJavaRef(L, 2);
    const ok = env.*.*.CallStaticBooleanMethod.?(env, g_bridge_cls, mid_is_instance, cls, obj);
    raiseJavaExceptionIfAny(L, env);
    lua.lua_pushboolean(L, if (ok != 0) 1 else 0);
    return 1;
}

fn l_raw_new_array(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jtype = optJString(L, env, 1) orelse return lua.luaL_error(L, "array element type required");
    const len: jni.jint = @intCast(lua.lua_tointeger(L, 2));
    const init_arr = luaTableToObjectArray(L, env, 3);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_new_array, jtype, len, init_arr);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_array_len(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    const obj = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Java array/collection");
    const len = env.*.*.CallStaticIntMethod.?(env, g_bridge_cls, mid_array_length, obj);
    raiseJavaExceptionIfAny(L, env);
    lua.lua_pushinteger(L, @intCast(len));
    return 1;
}

fn l_raw_coll_get(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const obj = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Java array/list/map");
    const jkey = luaToJObject(L, env, 2, 0);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_collection_get, obj, jkey);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_coll_set(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const obj = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Java array/list/map");
    const jkey = luaToJObject(L, env, 2, 0);
    const jval = luaToJObject(L, env, 3, 0);
    env.*.*.CallStaticVoidMethod.?(env, g_bridge_cls, mid_collection_set, obj, jkey, jval);
    raiseJavaExceptionIfAny(L, env);
    return 0;
}

fn l_raw_create_proxy(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jloader = extractJavaRef(L, 1);
    const ifaces = luaTableToStringArray(L, env, 2) orelse return lua.luaL_error(L, "interface name array required");
    const keys = luaTableToStringArray(L, env, 3);

    var fns: jni.jobjectArray = null;
    if (!lua.lua_isnoneornil(L, 4) and lua.lua_istable(L, 4) and g_cls_fnref != null) {
        const flen: jni.jsize = @intCast(lua.lua_objlen(L, 4));
        fns = env.*.*.NewObjectArray.?(env, flen, g_cls_fnref, null);
        var i: jni.jsize = 0;
        while (i < flen) : (i += 1) {
            lua.lua_rawgeti(L, 4, @intCast(i + 1));
            const fn_ref = luaToJObject(L, env, -1, 0);
            lua.lua_pop(L, 1);
            env.*.*.SetObjectArrayElement.?(env, fns, i, fn_ref);
            if (fn_ref != null) env.*.*.DeleteLocalRef.?(env, fn_ref);
        }
    }

    const sam = luaToJObject(L, env, 5, 0);
    const proxy = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_create_proxy, jloader, ifaces, keys, fns, sam);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, proxy);
}

fn l_raw_new_typed(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jkind = optJString(L, env, 1) orelse return lua.luaL_error(L, "kind required");
    const jval = luaToJObject(L, env, 2, 0);
    const tv = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_new_typed_val, jkind, jval);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaGlobalRef(L, env, tv);
}

fn l_raw_backtrace(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jtag = if (!lua.lua_isnoneornil(L, 1))
        optJString(L, env, 1)
    else
        env.*.*.NewStringUTF.?(env, TAG);
    env.*.*.CallStaticVoidMethod.?(env, g_bridge_cls, mid_backtrace_log, jtag);
    raiseJavaExceptionIfAny(L, env);
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_backtrace);
    raiseJavaExceptionIfAny(L, env);
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_xposed_info(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_xposed_info);
    raiseJavaExceptionIfAny(L, env);
    if (arr == null) {
        lua.lua_pushnil(L);
        return 1;
    }
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_synchronized(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    const obj = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "Java.synchronized(obj, fn) requires Java object");
    lua.luaL_checktype(L, 2, lua.LUA_TFUNCTION);

    if (env.*.*.MonitorEnter.?(env, obj) != 0) {
        raiseJavaExceptionIfAny(L, env);
        return lua.luaL_error(L, "MonitorEnter failed");
    }
    const base_top = lua.lua_gettop(L);
    lua.lua_pushvalue(L, 2);
    const rc = lua.lua_pcall(L, 0, lua.LUA_MULTRET, 0);
    _ = env.*.*.MonitorExit.?(env, obj);
    if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
    if (rc != lua.LUA_OK) {
        return lua.lua_error(L);
    }
    return lua.lua_gettop(L) - base_top;
}

// ==================== Hook / Chain 原语 ====================

fn l_raw_hook_exec(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);

    const exec = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Executable ref");
    lua.luaL_checktype(L, 2, lua.LUA_TFUNCTION);
    const priority: jni.jint = if (lua.lua_isnoneornil(L, 3)) 50 else @intCast(lua.lua_tointeger(L, 3));
    const jmode = optJString(L, env, 4);
    const jid = optJString(L, env, 5);

    lua.lua_pushvalue(L, 2);
    const hook_ref: c_int = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    const handle = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_hook_exec, exec, @as(jni.jlong, @intCast(hook_ref)), priority, jmode, jid);
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, hook_ref);
        raiseJavaExceptionIfAny(L, env);
        return 0;
    }
    _ = pushJavaGlobalRef(L, env, handle);
    lua.lua_pushinteger(L, @intCast(hook_ref));
    return 2;
}

fn l_raw_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    const handle = extractJavaRef(L, 1) orelse return 0;
    env.*.*.CallStaticVoidMethod.?(env, g_bridge_cls, mid_unhook_handle, handle);
    raiseJavaExceptionIfAny(L, env);
    if (!lua.lua_isnoneornil(L, 2)) {
        const ref_id: c_int = @intCast(lua.lua_tointeger(L, 2));
        if (ref_id > 0) lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, ref_id);
    }
    return 0;
}

fn l_raw_replace_hook(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const handle = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "invalid HookHandle");
    lua.luaL_checktype(L, 2, lua.LUA_TFUNCTION);
    const old_ref_id: c_int = if (!lua.lua_isnoneornil(L, 3)) @intCast(lua.lua_tointeger(L, 3)) else 0;

    lua.lua_pushvalue(L, 2);
    const new_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    const new_handle = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_replace_hook_handle, handle, @as(jni.jlong, @intCast(new_ref)));
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, new_ref);
        raiseJavaExceptionIfAny(L, env);
        return 0;
    }
    if (old_ref_id > 0) lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, old_ref_id);
    _ = pushJavaGlobalRef(L, env, new_handle);
    lua.lua_pushinteger(L, @intCast(new_ref));
    return 2;
}

fn l_raw_deoptimize(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    const exec = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Executable ref");
    const ok = env.*.*.CallStaticBooleanMethod.?(env, g_bridge_cls, mid_deoptimize_exec, exec);
    raiseJavaExceptionIfAny(L, env);
    lua.lua_pushboolean(L, if (ok != 0) 1 else 0);
    return 1;
}

fn l_raw_invoke_origin(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const exec = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "expected Executable ref");
    const target = extractJavaRef(L, 2);
    const jargs = luaTableToObjectArray(L, env, 3);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_invoke_origin, exec, target, jargs);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_chain_info(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const chain = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "Chain expired");
    const exec = env.*.*.CallObjectMethod.?(env, chain, mid_chain_exec);
    raiseJavaExceptionIfAny(L, env);
    const this_obj = env.*.*.CallObjectMethod.?(env, chain, mid_chain_this);
    raiseJavaExceptionIfAny(L, env);
    const args_arr = env.*.*.CallObjectMethod.?(env, chain, mid_chain_args);
    raiseJavaExceptionIfAny(L, env);

    _ = pushJavaGlobalRef(L, env, exec);
    _ = pushJavaObject(L, env, this_obj, false);
    const n: c_int = if (args_arr != null) @intCast(env.*.*.GetArrayLength.?(env, args_arr)) else 0;
    _ = pushJObjectArrayToLua(L, env, args_arr, false);
    lua.lua_pushinteger(L, n);
    return 4;
}

fn l_raw_chain_proceed(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const chain = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "Chain expired");

    const has_custom_args = !lua.lua_isnoneornil(L, 2);
    const res = if (!has_custom_args)
        env.*.*.CallObjectMethod.?(env, chain, mid_chain_proceed)
    else blk: {
        const jargs = luaTableToObjectArray(L, env, 2);
        break :blk env.*.*.CallObjectMethod.?(env, chain, mid_chain_proceed_args, jargs);
    };
    raiseJavaExceptionIfAny(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_chain_proceed_with(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    _ = env.*.*.PushLocalFrame.?(env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const chain = extractJavaRef(L, 1) orelse return lua.luaL_error(L, "Chain expired");
    const this_obj = extractJavaRef(L, 2) orelse return lua.luaL_error(L, "proceedWith requires Java thisObject");
    const jargs = luaTableToObjectArray(L, env, 3);
    const res = env.*.*.CallObjectMethod.?(env, chain, mid_chain_proceed_with, this_obj, jargs);
    raiseJavaExceptionIfAny(L, env);
    return pushJavaObject(L, env, res, false);
}

// ==================== Lua OO 与 Luaj++ 糖衣包装脚本 ====================

const LUA_JAVA_OO_SCRIPT =
    \\local Java = ...
    \\local Log = require("Log")
    \\
    \\local ClassMT = {}
    \\local MethodMT = {}
    \\local FieldMT = {}
    \\local InstanceMT = {}
    \\local HookHandleMT = {}
    \\local ChainMT = {}
    \\local PackageMT = {}
    \\
    \\local wrapClass, wrapMethod, wrapField, wrapInstance, wrapResult
    \\local describeExecCached
    \\
    \\local pendingPerform = {}
    \\local execMetaCache = setmetatable({}, { __mode = "k" })
    \\local instState = setmetatable({}, { __mode = "k" })
    \\
    \\local function isJavaRef(v)
    \\    return type(v) == "userdata" and instState[v] == nil
    \\end
    \\
    \\local function isWrapper(v, mt)
    \\    if mt == InstanceMT then return instState[v] ~= nil end
    \\    return type(v) == "table" and getmetatable(v) == mt
    \\end
    \\
    \\local function getRef(v)
    \\    local st = instState[v]
    \\    if st then return st._ref end
    \\    if type(v) == "table" and v._ref then return v._ref end
    \\    return v
    \\end
    \\
    \\local function unwrapTableArgs(args)
    \\    local out = {}
    \\    for i = 1, #args do
    \\        local a = args[i]
    \\        out[i] = (type(a) == "table" and a._ref) and a._ref or a
    \\    end
    \\    return out
    \\end
    \\
    \\wrapResult = function(v)
    \\    if isJavaRef(v) then
    \\        return wrapInstance(v)
    \\    end
    \\    return v
    \\end
    \\
    \\local function capitalize(s)
    \\    if #s == 0 then return s end
    \\    return s:sub(1, 1):upper() .. s:sub(2)
    \\end
    \\
    \\describeExecCached = function(execRef)
    \\    local cached = execMetaCache[execRef]
    \\    if cached then return cached end
    \\    local info = Java._describeExec(execRef)
    \\    local params = {}
    \\    for i = 7, #info do
    \\        params[#params + 1] = info[i]
    \\    end
    \\    local declRef = info[6]
    \\    local desc = {
    \\        name = info[1],
    \\        returnType = info[2],
    \\        modifiers = info[3],
    \\        isStatic = info[4] == true,
    \\        isConstructor = info[5] == true,
    \\        declaringClass = isJavaRef(declRef) and wrapClass(declRef) or nil,
    \\        paramTypes = params,
    \\    }
    \\    execMetaCache[execRef] = desc
    \\    return desc
    \\end
    \\
    \\-- -------- Chain & HookDispatcher --------
    \\ChainMT.__index = function(self, k)
    \\    local m = rawget(ChainMT, k)
    \\    if m ~= nil then return m end
    \\    return nil
    \\end
    \\
    \\function ChainMT:proceed(...)
    \\    local n = select("#", ...)
    \\    if n == 0 then
    \\        return wrapResult(Java._chainProceed(self._chainRef, nil))
    \\    end
    \\    local args = {}
    \\    for i = 1, n do args[i] = select(i, ...) end
    \\    return wrapResult(Java._chainProceed(self._chainRef, args))
    \\end
    \\
    \\function ChainMT:proceedWith(thisObj, ...)
    \\    local target = getRef(thisObj)
    \\    local n = select("#", ...)
    \\    if n == 0 then
    \\        return wrapResult(Java._chainProceedWith(self._chainRef, target, nil))
    \\    end
    \\    local args = {}
    \\    for i = 1, n do args[i] = select(i, ...) end
    \\    return wrapResult(Java._chainProceedWith(self._chainRef, target, args))
    \\end
    \\
    \\function ChainMT:arg(i)
    \\    return self.args[i]
    \\end
    \\
    \\function __SPLYRA_JAVA_ON_HOOK(cbFn, chainRef)
    \\    local execRef, thisRaw, argsRaw, argc = Java._chainInfo(chainRef)
    \\    local wrappedArgs = {}
    \\    for i = 1, argc do
    \\        wrappedArgs[i] = wrapResult(argsRaw[i])
    \\    end
    \\    local chainObj = setmetatable({
    \\        _chainRef = chainRef,
    \\        executable = wrapMethod(nil, { execRef }, describeExecCached(execRef).name),
    \\        this = wrapResult(thisRaw),
    \\        args = wrappedArgs,
    \\        _argc = argc,
    \\    }, ChainMT)
    \\    local res = cbFn(chainObj)
    \\    return getRef(res)
    \\end
    \\
    \\function __SPLYRA_JAVA_ON_PROXY(cbFn, methodName, argsRaw)
    \\    local wrapped = {}
    \\    local n = argsRaw and #argsRaw or 0
    \\    for i = 1, n do
    \\        wrapped[i] = wrapResult(argsRaw[i])
    \\    end
    \\    local res = cbFn(unpack(wrapped, 1, n))
    \\    return getRef(res)
    \\end
    \\
    \\function __SPLYRA_JAVA_ON_LIFECYCLE(eventName, rawParam)
    \\    local param = rawParam
    \\    if eventName == "onApplicationCreate" then
    \\        param = wrapResult(rawParam)
    \\    elseif type(rawParam) == "table" then
    \\        param = {}
    \\        for k, v in pairs(rawParam) do
    \\            param[k] = wrapResult(v)
    \\        end
    \\    end
    \\
    \\    local userFn = _G[eventName]
    \\    if type(userFn) == "function" then
    \\        local ok, err = xpcall(function() userFn(param) end, debug.traceback)
    \\        if not ok then
    \\            Log.e(eventName .. " error:", err)
    \\        end
    \\    end
    \\
    \\    local shouldFlushPerform = (eventName == "onPackageReady" and type(param) == "table" and param.isFirstPackage ~= false)
    \\        or eventName == "onSystemServerStarting"
    \\    if shouldFlushPerform then
    \\        local q = pendingPerform
    \\        pendingPerform = {}
    \\        for _, fn in ipairs(q) do
    \\            local ok, err = xpcall(function() fn(param.packageName, param) end, debug.traceback)
    \\            if not ok then
    \\                Log.e("Java.perform error:", err)
    \\            end
    \\        end
    \\    end
    \\end
    \\
    \\function __SPLYRA_JAVA_ON_PACKAGE_READY(pkgName)
    \\    __SPLYRA_JAVA_ON_LIFECYCLE("onPackageReady", { packageName = pkgName, isFirstPackage = true })
    \\end
    \\
    \\-- -------- HookHandle --------
    \\HookHandleMT.__index = HookHandleMT
    \\
    \\function HookHandleMT:enable(val)
    \\    if val == nil then
    \\        return (not self._unhooked) and (self._state.enabled == true)
    \\    end
    \\    if self._unhooked then return false end
    \\    self._state.enabled = not not val
    \\    return true
    \\end
    \\
    \\function HookHandleMT:isEnabled()
    \\    return (not self._unhooked) and (self._state.enabled == true)
    \\end
    \\
    \\function HookHandleMT:isUnhooked()
    \\    return self._unhooked == true
    \\end
    \\
    \\function HookHandleMT:unhook()
    \\    if self._unhooked then return false end
    \\    Java._unhook(self._ref, self._cbRef)
    \\    self._cbRef = nil
    \\    self._state.enabled = false
    \\    self._unhooked = true
    \\    return true
    \\end
    \\
    \\function HookHandleMT:replace(fn_or_opts)
    \\    assert(not self._unhooked, "HookHandle already unhooked")
    \\    local fn = (type(fn_or_opts) == "function") and fn_or_opts or self._wrapOpts(fn_or_opts)
    \\    local state = self._state
    \\    local gated = function(chain)
    \\        if not state.enabled then
    \\            return chain:proceed()
    \\        end
    \\        return fn(chain)
    \\    end
    \\    local newHandle, newRef = Java._replaceHook(self._ref, gated, self._cbRef)
    \\    self._ref = newHandle
    \\    self._cbRef = newRef
    \\    return self
    \\end
    \\
    \\local function makeHookCallback(fn_or_opts)
    \\    if type(fn_or_opts) == "function" then
    \\        return fn_or_opts, 50, nil, nil
    \\    end
    \\    assert(type(fn_or_opts) == "table", "hook expects function(chain) or { before=fn, after=fn }")
    \\    local prio = fn_or_opts.priority or 50
    \\    local excMode = fn_or_opts.exceptionMode
    \\    local hookId = fn_or_opts.id
    \\    if type(fn_or_opts.intercept) == "function" then
    \\        return fn_or_opts.intercept, prio, excMode, hookId
    \\    end
    \\    local beforeFn = fn_or_opts.before
    \\    local afterFn = fn_or_opts.after
    \\    return function(chain)
    \\        local skipped = false
    \\        local param = {
    \\            this = chain.this,
    \\            args = chain.args,
    \\            executable = chain.executable,
    \\            method = chain.executable,
    \\            result = nil,
    \\            throwable = nil,
    \\            skip = function(p, val)
    \\                skipped = true
    \\                p.result = val
    \\            end,
    \\        }
    \\        if type(beforeFn) == "function" then
    \\            beforeFn(param)
    \\        end
    \\        if not skipped then
    \\            local ok, res = pcall(function()
    \\                return chain:proceed(unpack(param.args, 1, chain._argc))
    \\            end)
    \\            if ok then
    \\                param.result = res
    \\            else
    \\                param.throwable = res
    \\            end
    \\        end
    \\        if type(afterFn) == "function" then
    \\            afterFn(param)
    \\        end
    \\        if param.throwable ~= nil and not skipped then
    \\            error(param.throwable)
    \\        end
    \\        return param.result
    \\    end, prio, excMode, hookId
    \\end
    \\
    \\-- -------- JavaField --------
    \\FieldMT.__index = function(self, k)
    \\    local m = rawget(FieldMT, k)
    \\    if m ~= nil then return m end
    \\    local info = rawget(self, "_info")
    \\    if not info then
    \\        local d = Java._describeField(self._ref)
    \\        info = {
    \\            name = d[1],
    \\            type = d[2],
    \\            modifiers = d[3],
    \\            isStatic = d[4] == true,
    \\            declaringClass = isJavaRef(d[5]) and wrapClass(d[5]) or nil,
    \\        }
    \\        rawset(self, "_info", info)
    \\    end
    \\    return info[k]
    \\end
    \\
    \\function FieldMT:__tostring()
    \\    return string.format("JavaField<%s %s>", tostring(self.type), tostring(self.name))
    \\end
    \\
    \\function FieldMT:get(obj)
    \\    if self.isStatic and obj == nil then
    \\        return wrapResult(Java._getField(self._ref, nil))
    \\    end
    \\    local target = getRef(obj)
    \\    if not self.isStatic then
    \\        assert(target ~= nil, "instance field:get(obj) requires target object")
    \\    end
    \\    return wrapResult(Java._getField(self._ref, target))
    \\end
    \\
    \\function FieldMT:set(obj_or_val, val)
    \\    if self.isStatic and val == nil then
    \\        Java._setField(self._ref, nil, obj_or_val)
    \\        return
    \\    end
    \\    local target = getRef(obj_or_val)
    \\    if not self.isStatic then
    \\        assert(target ~= nil, "instance field:set(obj, val) requires target object")
    \\    end
    \\    Java._setField(self._ref, target, val)
    \\end
    \\
    \\wrapField = function(ref)
    \\    if not ref then return nil end
    \\    return setmetatable({ _ref = ref }, FieldMT)
    \\end
    \\
    \\-- -------- JavaMethod --------
    \\MethodMT.__index = function(self, k)
    \\    local m = rawget(MethodMT, k)
    \\    if m ~= nil then return m end
    \\    local execs = rawget(self, "_execs")
    \\    local first = execs and execs[1]
    \\    if not first then return nil end
    \\    local d = describeExecCached(first)
    \\    if k == "overloads" then return execs end
    \\    return d[k]
    \\end
    \\
    \\function MethodMT:__tostring()
    \\    local cname = (self._owner and self._owner.name) or (self.declaringClass and self.declaringClass.name) or "?"
    \\    return string.format("JavaMethod<%s.%s (overloads=%d)>", cname, tostring(self._name), #(self._execs or {}))
    \\end
    \\
    \\function MethodMT:__call(...)
    \\    local firstArg = select(1, ...)
    \\    local n = select("#", ...)
    \\    local owner = rawget(self, "_owner")
    \\    -- 防呆检测：若用户把 Cls.staticMethod(arg) 误写成 Cls:staticMethod(arg)
    \\    if isWrapper(firstArg, ClassMT) and owner and firstArg._ref == owner._ref then
    \\        error("[Splyra] 调用 Java 静态方法请使用点号 '.' 而非冒号 ':' (例如 " .. owner.simpleName .. "." .. self._name .. "(...))")
    \\    end
    \\
    \\    local execs = rawget(self, "_execs")
    \\    if #execs == 1 then
    \\        local d = describeExecCached(execs[1])
    \\        if not d.isStatic and not d.isConstructor then
    \\            local args = {}
    \\            for i = 2, n do args[i - 1] = select(i, ...) end
    \\            assert(firstArg ~= nil, "调用 Java 实例方法需要传入目标实例作为首参或直接用 instance." .. self._name .. "(...)")
    \\            return wrapResult(Java._invokeExact(execs[1], firstArg, args))
    \\        end
    \\        local args = {}
    \\        for i = 1, n do args[i] = select(i, ...) end
    \\        return wrapResult(Java._invokeExact(execs[1], nil, args))
    \\    end
    \\
    \\    if owner and #execs > 0 then
    \\        local d = describeExecCached(execs[1])
    \\        if d.isConstructor then
    \\            local args = {}
    \\            for i = 1, n do args[i] = select(i, ...) end
    \\            return wrapInstance(Java._newInstance(owner._ref, args))
    \\        elseif not d.isStatic then
    \\            local args = {}
    \\            for i = 2, n do args[i - 1] = select(i, ...) end
    \\            assert(firstArg ~= nil, "调用 Java 实例方法需要传入目标实例作为首参或直接用 instance." .. self._name .. "(...)")
    \\            return wrapResult(Java._invokeMethod(firstArg, owner._ref, self._name, args, false))
    \\        end
    \\        local args = {}
    \\        for i = 1, n do args[i] = select(i, ...) end
    \\        return wrapResult(Java._invokeMethod(nil, owner._ref, self._name, args, true))
    \\    end
    \\    error("ambiguous multi-overload JavaMethod without owner class; use :overload(...)")
    \\end
    \\
    \\function MethodMT:overload(...)
    \\    local sigs = { ... }
    \\    local owner = rawget(self, "_owner")
    \\    local clsRef = owner and owner._ref or (self.declaringClass and self.declaringClass._ref)
    \\    assert(clsRef ~= nil, "method has no declaring class")
    \\    local loader = self._loader
    \\    local execRef = Java._resolveOverload(clsRef, self._name, sigs, loader)
    \\    return wrapMethod(owner, { execRef }, self._name, loader)
    \\end
    \\
    \\function MethodMT:_singleExec()
    \\    local execs = rawget(self, "_execs")
    \\    if #execs == 0 then
    \\        error("method '" .. tostring(self._name) .. "' not found on class")
    \\    end
    \\    if #execs > 1 then
    \\        error("method '" .. tostring(self._name) .. "' has " .. #execs .. " overloads; call :overload(...) or :hookAll(...)")
    \\    end
    \\    return execs[1]
    \\end
    \\
    \\local function installSingleHook(execRef, cb, prio, excMode, hookId)
    \\    local state = { enabled = true }
    \\    local gated = function(chain)
    \\        if not state.enabled then
    \\            return chain:proceed()
    \\        end
    \\        return cb(chain)
    \\    end
    \\    local handleRef, cbRef = Java._hookExec(execRef, gated, prio, excMode, hookId)
    \\    return setmetatable({
    \\        _ref = handleRef,
    \\        _cbRef = cbRef,
    \\        _state = state,
    \\        _unhooked = false,
    \\        _wrapOpts = function(o) return (makeHookCallback(o)) end,
    \\    }, HookHandleMT)
    \\end
    \\
    \\local function makeMultiHookHandle(handles)
    \\    local obj = { handles = handles }
    \\    obj.enable = function(self_or_val, maybe_val)
    \\        local val
    \\        if self_or_val == obj then val = maybe_val else val = self_or_val end
    \\        if val == nil then
    \\            for _, h in ipairs(handles) do
    \\                if h:isEnabled() then return true end
    \\            end
    \\            return false
    \\        end
    \\        local allOk = (#handles > 0)
    \\        for _, h in ipairs(handles) do
    \\            if not h:enable(val) then allOk = false end
    \\        end
    \\        return allOk
    \\    end
    \\    obj.isEnabled = function()
    \\        for _, h in ipairs(handles) do
    \\            if h:isEnabled() then return true end
    \\        end
    \\        return false
    \\    end
    \\    obj.isUnhooked = function()
    \\        for _, h in ipairs(handles) do
    \\            if not h:isUnhooked() then return false end
    \\        end
    \\        return true
    \\    end
    \\    obj.unhook = function()
    \\        local any = false
    \\        for _, h in ipairs(handles) do
    \\            if h:unhook() then any = true end
    \\        end
    \\        return any
    \\    end
    \\    return obj
    \\end
    \\
    \\function MethodMT:hook(fn_or_opts, opts)
    \\    local execRef = self:_singleExec()
    \\    local cb, prio, excMode, hookId = makeHookCallback(fn_or_opts)
    \\    if type(opts) == "table" then
    \\        if opts.priority ~= nil then prio = opts.priority end
    \\        if opts.exceptionMode ~= nil then excMode = opts.exceptionMode end
    \\        if opts.id ~= nil then hookId = opts.id end
    \\    end
    \\    return installSingleHook(execRef, cb, prio, excMode, hookId)
    \\end
    \\
    \\function MethodMT:hookAll(fn_or_opts, opts)
    \\    local cb, prio, excMode, hookId = makeHookCallback(fn_or_opts)
    \\    if type(opts) == "table" then
    \\        if opts.priority ~= nil then prio = opts.priority end
    \\        if opts.exceptionMode ~= nil then excMode = opts.exceptionMode end
    \\        if opts.id ~= nil then hookId = opts.id end
    \\    end
    \\    local handles = {}
    \\    for _, execRef in ipairs(self._execs) do
    \\        handles[#handles + 1] = installSingleHook(execRef, cb, prio, excMode, hookId)
    \\    end
    \\    return makeMultiHookHandle(handles)
    \\end
    \\
    \\function MethodMT:replaceReturn(val, opts)
    \\    return self:hook(function() return val end, opts)
    \\end
    \\
    \\function MethodMT:nop(opts)
    \\    return self:hook(function() return nil end, opts)
    \\end
    \\
    \\function MethodMT:deoptimize()
    \\    local ok = false
    \\    for _, execRef in ipairs(self._execs) do
    \\        if Java._deoptimize(execRef) then ok = true end
    \\    end
    \\    return ok
    \\end
    \\
    \\function MethodMT:invokeOrigin(thisObj_or_firstArg, ...)
    \\    local execRef = self:_singleExec()
    \\    local d = describeExecCached(execRef)
    \\    local n = select("#", ...)
    \\    if d.isStatic then
    \\        local args = {}
    \\        if thisObj_or_firstArg ~= nil then
    \\            args[1] = thisObj_or_firstArg
    \\            for i = 1, n do args[i + 1] = select(i, ...) end
    \\        else
    \\            for i = 1, n do args[i] = select(i, ...) end
    \\        end
    \\        return wrapResult(Java._invokeOrigin(execRef, nil, args))
    \\    end
    \\    local args = {}
    \\    for i = 1, n do args[i] = select(i, ...) end
    \\    return wrapResult(Java._invokeOrigin(execRef, thisObj_or_firstArg, args))
    \\end
    \\
    \\wrapMethod = function(owner, execs, name, loader)
    \\    return setmetatable({
    \\        _owner = owner,
    \\        _execs = execs or {},
    \\        _name = name,
    \\        _loader = loader,
    \\        _ref = execs and execs[1] or nil,
    \\    }, MethodMT)
    \\end
    \\
    \\-- -------- JavaClass --------
    \\ClassMT.__index = function(self, k)
    \\    local m = rawget(ClassMT, k)
    \\    if m ~= nil then return m end
    \\    if k == "name" then
    \\        return wrapInstance(self._ref).getName()
    \\    elseif k == "simpleName" then
    \\        return wrapInstance(self._ref).getSimpleName()
    \\    elseif k == "superClass" then
    \\        local sc = wrapInstance(self._ref).getSuperclass()
    \\        return sc and wrapClass(getRef(sc)) or nil
    \\    elseif k == "class" then
    \\        return wrapInstance(self._ref)
    \\    elseif k == "$init" then
    \\        return self:constructors()
    \\    end
    \\
    \\    -- 1. 声明方法（支持 Class.methodName:hook / Class.staticMethod(args)）
    \\    local methods = Java._getMethods(self._ref, k, nil, -1, nil)
    \\    if #methods > 0 then
    \\        return wrapMethod(self, methods, k)
    \\    end
    \\
    \\    -- 2. 静态字段直读
    \\    local fld = Java._findField(self._ref, k)
    \\    if fld then
    \\        return wrapResult(Java._getField(fld, nil))
    \\    end
    \\
    \\    -- 3. 嵌套内部类（如 View.OnClickListener）
    \\    local nested = Java._findNestedClass(self._ref, k)
    \\    if nested then
    \\        return wrapClass(nested)
    \\    end
    \\
    \\    return nil
    \\end
    \\
    \\ClassMT.__newindex = function(self, k, v)
    \\    local fld = Java._findField(self._ref, k)
    \\    assert(fld ~= nil, "static field '" .. tostring(k) .. "' not found on " .. tostring(self.name))
    \\    Java._setField(fld, nil, v)
    \\end
    \\
    \\function ClassMT:__tostring()
    \\    return "JavaClass<" .. tostring(self.name) .. ">"
    \\end
    \\
    \\function ClassMT:__call(...)
    \\    local args = { ... }
    \\    -- Luaj++ 简写：若唯一参数是个不含 _ref 的表且匹配接口，或正常构造
    \\    return wrapInstance(Java._newInstance(self._ref, args))
    \\end
    \\
    \\function ClassMT:method(name, ...)
    \\    local sigCount = select("#", ...)
    \\    if name == "$init" then
    \\        if sigCount > 0 then
    \\            local execRef = Java._resolveOverload(self._ref, "$init", { ... }, nil)
    \\            return wrapMethod(self, { execRef }, "$init")
    \\        end
    \\        return self:constructors()
    \\    end
    \\    if sigCount > 0 then
    \\        local execRef = Java._resolveOverload(self._ref, name, { ... }, nil)
    \\        return wrapMethod(self, { execRef }, name)
    \\    end
    \\    local list = Java._getMethods(self._ref, name, nil, -1, nil)
    \\    if #list == 0 then return nil end
    \\    return wrapMethod(self, list, name)
    \\end
    \\
    \\function ClassMT:constructors()
    \\    local ctors = Java._getCtors(self._ref)
    \\    return wrapMethod(self, ctors, "$init")
    \\end
    \\
    \\function ClassMT:field(name)
    \\    local ref = Java._findField(self._ref, name)
    \\    return wrapField(ref)
    \\end
    \\
    \\function ClassMT:methods(filter)
    \\    local nameF, retF, pcF, statF = nil, nil, -1, nil
    \\    if type(filter) == "string" then
    \\        nameF = filter
    \\    elseif type(filter) == "table" then
    \\        nameF = filter.name
    \\        retF = filter.returnType
    \\        if filter.paramCount ~= nil then pcF = filter.paramCount end
    \\        statF = filter.isStatic
    \\    end
    \\    local raw = Java._getMethods(self._ref, nameF, retF, pcF, statF)
    \\    local out = {}
    \\    for i, execRef in ipairs(raw) do
    \\        local d = describeExecCached(execRef)
    \\        out[i] = wrapMethod(self, { execRef }, d.name)
    \\    end
    \\    return out
    \\end
    \\
    \\function ClassMT:fields(filter)
    \\    local nameF, typeF, statF = nil, nil, nil
    \\    if type(filter) == "string" then
    \\        nameF = filter
    \\    elseif type(filter) == "table" then
    \\        nameF = filter.name
    \\        typeF = filter.type
    \\        statF = filter.isStatic
    \\    end
    \\    local raw = Java._getFields(self._ref, nameF, typeF, statF)
    \\    local out = {}
    \\    for i, fldRef in ipairs(raw) do
    \\        out[i] = wrapField(fldRef)
    \\    end
    \\    return out
    \\end
    \\
    \\function ClassMT:deoptimizeAll()
    \\    local count = 0
    \\    for _, m in ipairs(self:methods()) do
    \\        if m:deoptimize() then count = count + 1 end
    \\    end
    \\    return count
    \\end
    \\
    \\function ClassMT:hookAll(name_or_fn, fn_or_nil)
    \\    if type(name_or_fn) == "string" then
    \\        local m = assert(self:method(name_or_fn), "method not found: " .. name_or_fn)
    \\        return m:hookAll(fn_or_nil)
    \\    end
    \\    local handles = {}
    \\    for _, m in ipairs(self:methods()) do
    \\        local ok, h = pcall(function() return m:hook(name_or_fn) end)
    \\        if ok and h then handles[#handles + 1] = h end
    \\    end
    \\    return makeMultiHookHandle(handles)
    \\end
    \\
    \\function ClassMT:array(len_or_tbl)
    \\    return Java.array(self.name, len_or_tbl)
    \\end
    \\
    \\wrapClass = function(ref)
    \\    if not ref then return nil end
    \\    return setmetatable({ _ref = ref }, ClassMT)
    \\end
    \\
    \\-- -------- JavaInstance (userdata + Luaj++ 糖衣 + '.' / ':' 防呆) --------
    \\InstanceMT.__index = function(self, k)
    \\    local st = instState[self]
    \\    local selfRef = st and st._ref
    \\    if type(k) == "number" then
    \\        return wrapResult(Java._collGet(selfRef, k))
    \\    end
    \\    if type(k) ~= "string" then return nil end
    \\
    \\    local clsRef = (st and st._viewCls) or Java._objectClass(selfRef)
    \\
    \\    -- 1. 先检查同名实例方法：返回绑定 closure（若误用 obj:foo() 传了 self 作第 1 参数，自动报错提示改用 '.'）
    \\    if Java._hasMethod(clsRef, k) then
    \\        return function(...)
    \\            local n = select("#", ...)
    \\            local a1 = select(1, ...)
    \\            local args = {}
    \\            for i = 1, n do args[i] = select(i, ...) end
    \\            local ok, res = pcall(Java._invokeMethod, selfRef, clsRef, k, args, false)
    \\            if ok then
    \\                return wrapResult(res)
    \\            end
    \\            if n >= 1 and a1 == self then
    \\                error("[Splyra] 调用 Java 实例方法请使用点号 '.' 而非冒号 ':' (例如 obj." .. k .. "(...), 不要写 obj:" .. k .. "(...))", 2)
    \\            end
    \\            error(res, 2)
    \\        end
    \\    end
    \\
    \\    -- 2. 查找实例字段
    \\    local fld = Java._findField(clsRef, k)
    \\    if fld then
    \\        return wrapResult(Java._getField(fld, selfRef))
    \\    end
    \\
    \\    -- 3. Luaj++ Getter / is 简写糖（view.text -> getText(), view.activated -> isActivated()）
    \\    local cap = capitalize(k)
    \\    local getter = "get" .. cap
    \\    if Java._hasMethod(clsRef, getter) then
    \\        return wrapResult(Java._invokeMethod(selfRef, clsRef, getter, {}, false))
    \\    end
    \\    local iser = "is" .. cap
    \\    if Java._hasMethod(clsRef, iser) then
    \\        return wrapResult(Java._invokeMethod(selfRef, clsRef, iser, {}, false))
    \\    end
    \\
    \\    -- 4. Map 键值对直读兜底
    \\    local ok, mv = pcall(Java._collGet, selfRef, k)
    \\    if ok then return wrapResult(mv) end
    \\    return nil
    \\end
    \\
    \\InstanceMT.__newindex = function(self, k, v)
    \\    local st = instState[self]
    \\    local selfRef = st and st._ref
    \\    if type(k) == "number" then
    \\        Java._collSet(selfRef, k, v)
    \\        return
    \\    end
    \\    local clsRef = (st and st._viewCls) or Java._objectClass(selfRef)
    \\
    \\    -- 1. Luaj++ onClick = fn 事件属性糖 -> setOnClickListener(...)
    \\    if type(k) == "string" and #k >= 3 and k:sub(1, 2) == "on" and (type(v) == "function" or type(v) == "table") then
    \\        local listenerName = "setOn" .. capitalize(k:sub(3)) .. "Listener"
    \\        if Java._hasMethod(clsRef, listenerName) then
    \\            Java._invokeMethod(selfRef, clsRef, listenerName, { v }, false)
    \\            return
    \\        end
    \\    end
    \\
    \\    -- 2. 直接字段赋值
    \\    local fld = Java._findField(clsRef, k)
    \\    if fld then
    \\        Java._setField(fld, selfRef, v)
    \\        return
    \\    end
    \\
    \\    -- 3. Luaj++ Setter 糖（btn.text = "hi" -> setText("hi")）
    \\    local setter = "set" .. capitalize(k)
    \\    if Java._hasMethod(clsRef, setter) then
    \\        Java._invokeMethod(selfRef, clsRef, setter, { v }, false)
    \\        return
    \\    end
    \\
    \\    -- 4. Map.put 兜底
    \\    local ok, err = pcall(Java._collSet, selfRef, k, v)
    \\    if not ok then
    \\        error("cannot set property '" .. tostring(k) .. "' on Java object: " .. tostring(err), 2)
    \\    end
    \\end
    \\
    \\InstanceMT.__len = function(self)
    \\    local st = instState[self]
    \\    return Java._arrayLen(st and st._ref)
    \\end
    \\
    \\--- Luaj++ 批量属性糖：Button(ctx) { text = "确认", enabled = true, onClick = fn }
    \\InstanceMT.__call = function(self, propsTbl)
    \\    assert(type(propsTbl) == "table", "instance{...} batch setter expects a table")
    \\    for k, v in pairs(propsTbl) do
    \\        self[k] = v
    \\    end
    \\    return self
    \\end
    \\
    \\InstanceMT.__eq = function(a, b)
    \\    local sa, sb = instState[a], instState[b]
    \\    if not sa or not sb then return false end
    \\    return sa._ref == sb._ref
    \\end
    \\
    \\InstanceMT.__tostring = function(self)
    \\    local st = instState[self]
    \\    return Java._toString(st and st._ref)
    \\end
    \\
    \\wrapInstance = function(ref, viewClsRef)
    \\    if not ref then return nil end
    \\    local st = { _ref = ref, _viewCls = viewClsRef }
    \\    local ud = Java._newProxy(InstanceMT, st)
    \\    instState[ud] = st
    \\    return ud
    \\end
    \\
    \\-- -------- Java 顶层全局 API --------
    \\PackageMT.__index = function(self, k)
    \\    return Java.use(self._prefix .. "." .. k)
    \\end
    \\
    \\function Java.use(className, classLoader)
    \\    local ref = Java._findClass(tostring(className), getRef(classLoader), false)
    \\    return wrapClass(ref)
    \\end
    \\
    \\function Java.tryUse(className, classLoader)
    \\    local ref = Java._findClass(tostring(className), getRef(classLoader), true)
    \\    return wrapClass(ref)
    \\end
    \\
    \\--- Luaj++ import：支持 Java.import("android.widget.Toast", "android.widget.Button") 与 Java.import("android.widget.*")
    \\function Java.import(...)
    \\    local res = {}
    \\    local n = select("#", ...)
    \\    local env = getfenv and getfenv(2) or _G
    \\    for i = 1, n do
    \\        local spec = tostring(select(i, ...))
    \\        if spec:sub(-2) == ".*" then
    \\            local prefix = spec:sub(1, -3)
    \\            local pkg = setmetatable({ _prefix = prefix }, PackageMT)
    \\            local shortPkg = prefix:match("([^.]+)$")
    \\            if shortPkg and env then env[shortPkg] = pkg end
    \\            res[i] = pkg
    \\        else
    \\            local cls = Java.use(spec)
    \\            local shortName = spec:match("([^.$]+)$")
    \\            if shortName and env then env[shortName] = cls end
    \\            res[i] = cls
    \\        end
    \\    end
    \\    return unpack(res, 1, n)
    \\end
    \\
    \\function Java.perform(fn)
    \\    assert(type(fn) == "function", "Java.perform requires a function")
    \\    if Java.isReady() then
    \\        return fn()
    \\    end
    \\    pendingPerform[#pendingPerform + 1] = fn
    \\end
    \\
    \\function Java.performNow(fn)
    \\    assert(type(fn) == "function", "Java.performNow requires a function")
    \\    return fn()
    \\end
    \\
    \\function Java.classLoader()
    \\    return wrapInstance(Java._getClassLoader())
    \\end
    \\Java.getClassLoader = Java.classLoader
    \\
    \\function Java.setClassLoader(loader)
    \\    Java._setClassLoader(getRef(loader))
    \\end
    \\
    \\function Java.loadDex(dexPath, optDir)
    \\    return wrapInstance(Java._loadDex(dexPath, optDir))
    \\end
    \\
    \\function Java.application()
    \\    return wrapInstance(Java._application())
    \\end
    \\
    \\function Java.topActivity()
    \\    return wrapInstance(Java._topActivity())
    \\end
    \\Java.context = function()
    \\    return Java.topActivity() or Java.application()
    \\end
    \\
    \\function Java.new(cls_or_name, ...)
    \\    local cls = type(cls_or_name) == "string" and Java.use(cls_or_name) or cls_or_name
    \\    return cls(...)
    \\end
    \\
    \\function Java.classOf(obj)
    \\    local ref = getRef(obj)
    \\    assert(instState[obj] ~= nil or isJavaRef(obj), "expected Java instance")
    \\    return wrapClass(Java._objectClass(ref))
    \\end
    \\
    \\function Java.instanceOf(obj, cls_or_name)
    \\    if obj == nil then return false end
    \\    local cls = type(cls_or_name) == "string" and Java.use(cls_or_name) or cls_or_name
    \\    return Java._isInstance(cls._ref, getRef(obj))
    \\end
    \\
    \\function Java.cast(obj, cls_or_name)
    \\    if obj == nil then return nil end
    \\    local cls = type(cls_or_name) == "string" and Java.use(cls_or_name) or cls_or_name
    \\    local ref = getRef(obj)
    \\    assert(Java._isInstance(cls._ref, ref), "cannot cast instance to " .. tostring(cls.name))
    \\    return wrapInstance(ref, cls._ref)
    \\end
    \\
    \\-- 逃生通道：避免与 getter / 方法 / 元方法撞车
    \\function Java.getField(obj, name)
    \\    local isCls = isWrapper(obj, ClassMT)
    \\    local ref = getRef(obj)
    \\    local clsRef = isCls and ref or Java._objectClass(ref)
    \\    local fld = assert(Java._findField(clsRef, name), "field not found: " .. tostring(name))
    \\    return wrapResult(Java._getField(fld, isCls and nil or ref))
    \\end
    \\
    \\function Java.setField(obj, name, val)
    \\    local isCls = isWrapper(obj, ClassMT)
    \\    local ref = getRef(obj)
    \\    local clsRef = isCls and ref or Java._objectClass(ref)
    \\    local fld = assert(Java._findField(clsRef, name), "field not found: " .. tostring(name))
    \\    Java._setField(fld, isCls and nil or ref, val)
    \\end
    \\
    \\function Java.call(obj, name, ...)
    \\    local isCls = isWrapper(obj, ClassMT)
    \\    local ref = getRef(obj)
    \\    local clsRef = isCls and ref or Java._objectClass(ref)
    \\    local n = select("#", ...)
    \\    local args = {}
    \\    for i = 1, n do args[i] = select(i, ...) end
    \\    return wrapResult(Java._invokeMethod(isCls and nil or ref, clsRef, name, args, isCls))
    \\end
    \\
    \\function Java.dumpFields(obj)
    \\    local flat = Java._dumpFields(getRef(obj))
    \\    local map = {}
    \\    for i = 1, #flat, 2 do
    \\        map[flat[i]] = wrapResult(flat[i + 1])
    \\    end
    \\    return map
    \\end
    \\
    \\function Java.array(typeName, len_or_tbl)
    \\    if type(len_or_tbl) == "table" then
    \\        return wrapInstance(Java._newArray(tostring(typeName), #len_or_tbl, len_or_tbl))
    \\    end
    \\    return wrapInstance(Java._newArray(tostring(typeName), tonumber(len_or_tbl) or 0, nil))
    \\end
    \\
    \\function Java.proxy(ifaces, handlers_or_fn, loader)
    \\    local ifaceList = type(ifaces) == "table" and ifaces or { tostring(ifaces) }
    \\    local loaderRef = getRef(loader)
    \\    if type(handlers_or_fn) == "function" then
    \\        return wrapInstance(Java._createProxy(loaderRef, ifaceList, nil, nil, handlers_or_fn))
    \\    end
    \\    assert(type(handlers_or_fn) == "table", "Java.proxy expects handler table or function")
    \\    local keys, fns = {}, {}
    \\    for k, fn in pairs(handlers_or_fn) do
    \\        if type(fn) == "function" then
    \\            keys[#keys + 1] = tostring(k)
    \\            fns[#fns + 1] = fn
    \\        end
    \\    end
    \\    return wrapInstance(Java._createProxy(loaderRef, ifaceList, keys, fns, nil))
    \\end
    \\
    \\function Java.backtrace(tag)
    \\    return Java._backtrace(tag)
    \\end
    \\
    \\function Java.xposedInfo()
    \\    local info = Java._xposedInfo()
    \\    if not info then return nil end
    \\    return {
    \\        apiVersion = info[1],
    \\        frameworkName = info[2],
    \\        frameworkVersion = info[3],
    \\        frameworkVersionCode = info[4],
    \\        properties = info[5],
    \\    }
    \\end
    \\
    \\-- 显式基础类型包装器（消除重载歧义）
    \\function Java.boolean(v) return wrapInstance(Java._newTyped("boolean", v and true or false)) end
    \\function Java.byte(v) return wrapInstance(Java._newTyped("byte", tonumber(v) or 0)) end
    \\function Java.short(v) return wrapInstance(Java._newTyped("short", tonumber(v) or 0)) end
    \\function Java.char(v) return wrapInstance(Java._newTyped("char", v)) end
    \\function Java.int(v) return wrapInstance(Java._newTyped("int", tonumber(v) or 0)) end
    \\function Java.long(v) return wrapInstance(Java._newTyped("long", tonumber(v) or 0)) end
    \\function Java.float(v) return wrapInstance(Java._newTyped("float", tonumber(v) or 0)) end
    \\function Java.double(v) return wrapInstance(Java._newTyped("double", tonumber(v) or 0)) end
    \\
    \\return Java
;

fn luaopen_java(L: ?*lua.lua_State) callconv(.c) c_int {
    ensureJavaRefMetatable(L);

    lua.lua_createtable(L, 0, 32);
    const t_idx = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const entries = [_]Reg{
        .{ .name = "isReady", .func = l_is_ready },
        .{ .name = "synchronized", .func = l_raw_synchronized },
        .{ .name = "_newProxy", .func = l_new_proxy },
        .{ .name = "_getClassLoader", .func = l_get_class_loader },
        .{ .name = "_setClassLoader", .func = l_set_class_loader },
        .{ .name = "_loadDex", .func = l_load_dex },
        .{ .name = "_application", .func = l_raw_application },
        .{ .name = "_topActivity", .func = l_raw_top_activity },
        .{ .name = "_findClass", .func = l_raw_find_class },
        .{ .name = "_hasMethod", .func = l_raw_has_method },
        .{ .name = "_findField", .func = l_raw_find_field },
        .{ .name = "_findNestedClass", .func = l_raw_find_nested_class },
        .{ .name = "_getMethods", .func = l_raw_get_methods },
        .{ .name = "_getCtors", .func = l_raw_get_ctors },
        .{ .name = "_getFields", .func = l_raw_get_fields },
        .{ .name = "_resolveOverload", .func = l_raw_resolve_overload },
        .{ .name = "_newInstance", .func = l_raw_new_instance },
        .{ .name = "_invokeMethod", .func = l_raw_invoke_method },
        .{ .name = "_invokeExact", .func = l_raw_invoke_exact },
        .{ .name = "_getField", .func = l_raw_get_field },
        .{ .name = "_setField", .func = l_raw_set_field },
        .{ .name = "_dumpFields", .func = l_raw_dump_fields },
        .{ .name = "_describeExec", .func = l_raw_describe_exec },
        .{ .name = "_describeField", .func = l_raw_describe_field },
        .{ .name = "_objectClass", .func = l_raw_object_class },
        .{ .name = "_toString", .func = l_raw_object_tostring },
        .{ .name = "_isInstance", .func = l_raw_is_instance },
        .{ .name = "_newArray", .func = l_raw_new_array },
        .{ .name = "_arrayLen", .func = l_raw_array_len },
        .{ .name = "_collGet", .func = l_raw_coll_get },
        .{ .name = "_collSet", .func = l_raw_coll_set },
        .{ .name = "_createProxy", .func = l_raw_create_proxy },
        .{ .name = "_newTyped", .func = l_raw_new_typed },
        .{ .name = "_backtrace", .func = l_raw_backtrace },
        .{ .name = "_xposedInfo", .func = l_raw_xposed_info },
        .{ .name = "_hookExec", .func = l_raw_hook_exec },
        .{ .name = "_unhook", .func = l_raw_unhook },
        .{ .name = "_replaceHook", .func = l_raw_replace_hook },
        .{ .name = "_deoptimize", .func = l_raw_deoptimize },
        .{ .name = "_invokeOrigin", .func = l_raw_invoke_origin },
        .{ .name = "_chainInfo", .func = l_raw_chain_info },
        .{ .name = "_chainProceed", .func = l_raw_chain_proceed },
        .{ .name = "_chainProceedWith", .func = l_raw_chain_proceed_with },
    };

    for (entries) |e| {
        lua.lua_pushcfunction(L, e.func);
        lua.lua_setfield(L, t_idx, e.name);
    }

    if (lua.luaL_loadbuffer(L, LUA_JAVA_OO_SCRIPT.ptr, LUA_JAVA_OO_SCRIPT.len, "@splyra/java.lua") == lua.LUA_OK) {
        lua.lua_pushvalue(L, t_idx);
        if (lua.lua_pcall(L, 1, 1, 0) == lua.LUA_OK) {
            lua.lua_replace(L, t_idx);
        } else {
            var elen: usize = 0;
            const eptr = lua.lua_tolstring(L, -1, &elen);
            const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "unknown";
            log.e(TAG, "Lua Java wrapper init error: {s}", .{emsg});
            lua.lua_pop(L, 1);
        }
    } else {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "unknown";
        log.e(TAG, "Lua Java wrapper compile error: {s}", .{emsg});
        lua.lua_pop(L, 1);
    }

    return 1;
}

/// 在 package.preload["Java"] 中注册 Java 模块
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Java", luaopen_java);
}
