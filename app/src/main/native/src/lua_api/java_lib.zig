//! require("Java") 模块：基于 LibXposed API 102 + JNI + Kotlin JavaBridge 的完整 Java 反射、拦截器 Hook 与 Luaj++ 语法糖引擎
const std = @import("std");
const lua = @import("../head/luajit.zig");
const jni = @import("../head/jni.zig");
const log = @import("../libs/log.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
const art_jvmti = @import("../runtime/art_jvmti.zig");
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
var g_cls_classloader: jni.jclass = null;
var g_cls_string_arr_elem: jni.jclass = null;
var g_cls_byte_array: jni.jclass = null;
var g_cls_byte_buffer: jni.jclass = null;

var mid_bool_val: jni.jmethodID = null;
var mid_char_val: jni.jmethodID = null;
var mid_long_val: jni.jmethodID = null;
var mid_float_val: jni.jmethodID = null;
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
var mid_load_dex_ext: jni.jmethodID = null;
var mid_load_dex_bytes: jni.jmethodID = null;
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
var mid_get_methods_in_scope: jni.jmethodID = null;
var mid_get_fields_in_scope: jni.jmethodID = null;
var mid_get_super_chain: jni.jmethodID = null;
var mid_get_interfaces: jni.jmethodID = null;
var mid_get_annotations: jni.jmethodID = null;
var mid_regex_matches: jni.jmethodID = null;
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
var mid_resolve_super_call: jni.jmethodID = null;
var mid_prepare_exact_nonvirtual: jni.jmethodID = null;
var mid_dump_view_tree: jni.jmethodID = null;
var mid_collect_fallback_loaders: jni.jmethodID = null;
var mid_bb_remaining: jni.jmethodID = null;
var mid_copy_bb_bytes: jni.jmethodID = null;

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
    g_cls_classloader = findGlobalClass(env, "java/lang/ClassLoader");
    g_cls_byte_array = findGlobalClass(env, "[B");
    g_cls_byte_buffer = findGlobalClass(env, "java/nio/ByteBuffer");

    if (g_cls_boolean != null) {
        mid_bool_val = env.*.*.GetMethodID.?(env, g_cls_boolean, "booleanValue", "()Z");
        mid_bool_valueof = env.*.*.GetStaticMethodID.?(env, g_cls_boolean, "valueOf", "(Z)Ljava/lang/Boolean;");
    }
    if (g_cls_character != null) {
        mid_char_val = env.*.*.GetMethodID.?(env, g_cls_character, "charValue", "()C");
    }
    if (g_cls_number != null) {
        mid_long_val = env.*.*.GetMethodID.?(env, g_cls_number, "longValue", "()J");
        mid_float_val = env.*.*.GetMethodID.?(env, g_cls_number, "floatValue", "()F");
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
        mid_load_dex_ext = getStaticMid(env, b, "loadDexWithParent", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/ClassLoader;)Ljava/lang/ClassLoader;");
        mid_load_dex_bytes = getStaticMid(env, b, "loadDexBytes", "([BLjava/lang/ClassLoader;)Ljava/lang/ClassLoader;");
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
        mid_get_methods_in_scope = getStaticMid(env, b, "getClassMethodsInScope", "(Ljava/lang/Class;I)[Ljava/lang/reflect/Method;");
        mid_get_fields_in_scope = getStaticMid(env, b, "getClassFieldsInScope", "(Ljava/lang/Class;I)[Ljava/lang/reflect/Field;");
        mid_get_super_chain = getStaticMid(env, b, "getClassSuperChain", "(Ljava/lang/Class;)[Ljava/lang/Class;");
        mid_get_interfaces = getStaticMid(env, b, "getClassInterfaces", "(Ljava/lang/Class;)[Ljava/lang/Class;");
        mid_get_annotations = getStaticMid(env, b, "getAnnotations", "(Ljava/lang/reflect/AnnotatedElement;)[Ljava/lang/String;");
        mid_regex_matches = getStaticMid(env, b, "regexMatches", "(Ljava/lang/String;Ljava/lang/String;)Z");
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
        mid_resolve_super_call = getStaticMid(env, b, "resolveSuperCall", "(Ljava/lang/Object;Ljava/lang/Class;Ljava/lang/String;[Ljava/lang/Object;)[Ljava/lang/Object;");
        mid_prepare_exact_nonvirtual = getStaticMid(env, b, "prepareExactNonvirtualCall", "(Ljava/lang/reflect/Executable;Ljava/lang/Object;[Ljava/lang/Object;)[Ljava/lang/Object;");
        mid_dump_view_tree = getStaticMid(env, b, "dumpViewTree", "(Ljava/lang/Object;IZZZLjava/lang/String;)Ljava/lang/String;");
        mid_collect_fallback_loaders = getStaticMid(env, b, "collectFallbackClassLoaders", "()[Ljava/lang/ClassLoader;");
        mid_bb_remaining = getStaticMid(env, b, "byteBufferRemaining", "(Ljava/nio/ByteBuffer;)I");
        mid_copy_bb_bytes = getStaticMid(env, b, "copyByteBufferBytes", "(Ljava/nio/ByteBuffer;II)[B");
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

fn extractPendingJavaExceptionMsg(env: [*c]jni.JNIEnv, buf: *[512]u8) [*:0]const u8 {
    const thr = env.*.*.ExceptionOccurred.?(env);
    env.*.*.ExceptionClear.?(env);
    if (thr != null and mid_throwable_tostring != null) {
        const jstr: jni.jstring = env.*.*.CallObjectMethod.?(env, thr, mid_throwable_tostring);
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        if (jstr != null) {
            if (env.*.*.GetStringUTFChars.?(env, jstr, null)) |cstr| {
                const span = std.mem.span(@as([*:0]const u8, @ptrCast(cstr)));
                const n = @min(span.len, buf.len - 1);
                if (n > 0) @memcpy(buf[0..n], span[0..n]);
                buf[n] = 0;
                env.*.*.ReleaseStringUTFChars.?(env, jstr, cstr);
                env.*.*.DeleteLocalRef.?(env, jstr);
                env.*.*.DeleteLocalRef.?(env, thr);
                return @ptrCast(buf);
            }
            env.*.*.DeleteLocalRef.?(env, jstr);
        }
        env.*.*.DeleteLocalRef.?(env, thr);
    } else if (thr != null) {
        env.*.*.DeleteLocalRef.?(env, thr);
    }
    return "Java exception thrown";
}

fn pushLocalFrameOrErr(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, capacity: jni.jint) void {
    if (env.*.*.PushLocalFrame.?(env, capacity) != jni.JNI_OK) {
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        _ = lua.luaL_error(L, "JNI PushLocalFrame failed");
        unreachable;
    }
}

fn failWithPopFrame(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, msg: [*:0]const u8) c_int {
    _ = env.*.*.PopLocalFrame.?(env, null);
    return lua.luaL_error(L, "%s", msg);
}

fn raiseJavaExceptionIfAny(L: ?*lua.lua_State, env: [*c]jni.JNIEnv) void {
    if (env.*.*.ExceptionCheck.?(env) == 0) return;
    var msg_buf: [512]u8 = undefined;
    const msg = extractPendingJavaExceptionMsg(env, &msg_buf);
    _ = lua.luaL_error(L, "%s", msg);
    unreachable;
}

fn raiseJavaExceptionIfAnyPopFrame(L: ?*lua.lua_State, env: [*c]jni.JNIEnv) void {
    if (env.*.*.ExceptionCheck.?(env) == 0) return;
    var msg_buf: [512]u8 = undefined;
    const msg = extractPendingJavaExceptionMsg(env, &msg_buf);
    _ = env.*.*.PopLocalFrame.?(env, null);
    _ = lua.luaL_error(L, "%s", msg);
    unreachable;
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

fn pushJavaGlobalRefTracked(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, local_obj: jni.jobject) ?*JavaRefUd {
    if (local_obj == null) {
        lua.lua_pushnil(L);
        return null;
    }
    const gref = env.*.*.NewGlobalRef.?(env, local_obj);
    if (gref == null) {
        lua.lua_pushnil(L);
        return null;
    }
    const raw = lua.lua_newuserdata(L, @sizeOf(JavaRefUd)) orelse {
        env.*.*.DeleteGlobalRef.?(env, gref);
        lua.lua_pushnil(L);
        return null;
    };
    const ud: *JavaRefUd = @ptrCast(@alignCast(raw));
    ud.* = .{ .ref = gref };
    _ = lua.luaL_getmetatable(L, JAVA_REF_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    return ud;
}

fn releaseJavaRefUd(env: [*c]jni.JNIEnv, maybe_ud: ?*JavaRefUd) void {
    const ud = maybe_ud orelse return;
    if (ud.ref != null) {
        env.*.*.DeleteGlobalRef.?(env, ud.ref);
        ud.ref = null;
    }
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

    var len_i: usize = lua.lua_objlen(L, abs_idx);
    lua.lua_getfield(L, abs_idx, "n");
    if (lua.lua_isnumber(L, -1) != 0) {
        const n_num = lua.lua_tointeger(L, -1);
        if (n_num >= 0) {
            len_i = @intCast(n_num);
        }
    }
    lua.lua_pop(L, 1);

    const len: jni.jsize = @intCast(len_i);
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

    const L = lua_engine.getThreadState() orelse return null;
    if (lua.lua_checkstack(L, 16) == 0) {
        log.eThrottled(TAG, "Java hook error", "Lua stack overflow");
        return null;
    }
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    if (env.*.*.PushLocalFrame.?(env, 32) != jni.JNI_OK) {
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        log.eThrottled(TAG, "Java hook error", "JNI PushLocalFrame failed");
        return null;
    }

    _ = lua.lua_getglobal(L, "__SPLYRA_JAVA_ON_HOOK");
    if (!lua.lua_isfunction(L, -1)) {
        _ = env.*.*.PopLocalFrame.?(env, null);
        log.e(TAG, "__SPLYRA_JAVA_ON_HOOK dispatcher missing", .{});
        return null;
    }

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, @intCast(hook_id));
    const chain_ud = pushJavaGlobalRefTracked(L, env, chain_ctx);
    if (chain_ctx != null and chain_ud == null) {
        _ = env.*.*.PopLocalFrame.?(env, null);
        log.eThrottled(TAG, "Java hook error", "failed to allocate ChainContext GlobalRef");
        return null;
    }
    // ChainContext 在 nativeInvokeHook 返回后即失效，立即显式释放 GlobalRef 避免依赖懒惰 __gc 导致堆积
    defer releaseJavaRefUd(env, chain_ud);

    if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "Lua hook error";
        const cmsg: [*:0]const u8 = if (eptr != null) @ptrCast(eptr) else "Lua hook error";
        log.eThrottled(TAG, "Java hook error", emsg);
        _ = env.*.*.PopLocalFrame.?(env, null);
        if (g_cls_runtime_exc != null) {
            _ = env.*.*.ThrowNew.?(env, g_cls_runtime_exc, cmsg);
        }
        return null;
    }

    const res_local = luaToJObject(L, env, -1, 0);
    return env.*.*.PopLocalFrame.?(env, res_local);
}

pub fn onNativeInvokeProxy(env: [*c]jni.JNIEnv, callback_id: i64, jmethod_name: jni.jstring, jargs: jni.jobjectArray) jni.jobject {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getThreadState() orelse return null;
    if (lua.lua_checkstack(L, 16) == 0) {
        log.eThrottled(TAG, "Java proxy error", "Lua stack overflow");
        return null;
    }
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    if (env.*.*.PushLocalFrame.?(env, 32) != jni.JNI_OK) {
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        log.eThrottled(TAG, "Java proxy error", "JNI PushLocalFrame failed");
        return null;
    }

    _ = lua.lua_getglobal(L, "__SPLYRA_JAVA_ON_PROXY");
    if (!lua.lua_isfunction(L, -1)) {
        _ = env.*.*.PopLocalFrame.?(env, null);
        return null;
    }

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, @intCast(callback_id));
    pushJStringToLua(L, env, jmethod_name);
    _ = pushJObjectArrayToLua(L, env, jargs, false);

    if (lua.lua_pcall(L, 3, 1, 0) != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "Lua proxy error";
        const cmsg: [*:0]const u8 = if (eptr != null) @ptrCast(eptr) else "Lua proxy error";
        log.eThrottled(TAG, "Java proxy error", emsg);
        _ = env.*.*.PopLocalFrame.?(env, null);
        if (g_cls_runtime_exc != null) {
            _ = env.*.*.ThrowNew.?(env, g_cls_runtime_exc, cmsg);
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

fn hasAnyLifecycleListener(L: ?*lua.lua_State, name: [*:0]const u8) bool {
    if (hasGlobalFn(L, name)) return true;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    _ = lua.lua_getglobal(L, "__SPLYRA_PROJECT_ENVS");
    if (lua.lua_type(L, -1) != lua.LUA_TTABLE) return false;
    const envs_idx = lua.lua_gettop(L);
    const n: c_int = @intCast(lua.lua_objlen(L, envs_idx));
    var i: c_int = 1;
    while (i <= n) : (i += 1) {
        lua.lua_rawgeti(L, envs_idx, i);
        if (lua.lua_type(L, -1) == lua.LUA_TTABLE) {
            _ = lua.lua_getfield(L, -1, "env");
            if (lua.lua_type(L, -1) == lua.LUA_TTABLE) {
                lua.lua_pushstring(L, name);
                lua.lua_rawget(L, -2);
                if (lua.lua_isfunction(L, -1)) return true;
            }
        }
        lua.lua_settop(L, envs_idx);
    }
    return false;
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

    const L = lua_engine.getThreadState() orelse return;
    if (lua.lua_checkstack(L, 16) == 0) return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    const event_name: [*:0]const u8 = if (is_first) "onPackageLoaded" else "onSubPackageLoaded";
    if (!hasAnyLifecycleListener(L, event_name)) return;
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

    const L = lua_engine.getThreadState() orelse return;
    if (lua.lua_checkstack(L, 16) == 0) return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    const event_name: [*:0]const u8 = if (is_first) "onPackageReady" else "onSubPackageReady";
    const has_user_cb = hasAnyLifecycleListener(L, event_name);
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

    const L = lua_engine.getThreadState() orelse return;
    if (lua.lua_checkstack(L, 16) == 0) return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    const has_user_cb = hasAnyLifecycleListener(L, "onSystemServerStarting");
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

    const L = lua_engine.getThreadState() orelse return;
    if (lua.lua_checkstack(L, 16) == 0) return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    if (!hasAnyLifecycleListener(L, "onApplicationCreate")) return;
    if (!ensureJavaModuleLoaded(L)) return;

    _ = pushJavaGlobalRef(L, env, app);
    dispatchLifecycle(L, "onApplicationCreate", -1);
}

pub fn onNativePageEvent(env: [*c]jni.JNIEnv, event_name: [*:0]const u8, activity: jni.jobject) void {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getThreadState() orelse return;
    if (lua.lua_checkstack(L, 16) == 0) return;
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    if (!hasGlobalFn(L, event_name)) return;
    if (!ensureJavaModuleLoaded(L)) return;

    if (activity != null) {
        _ = pushJavaGlobalRef(L, env, activity);
    } else {
        lua.lua_pushnil(L);
    }
    dispatchLifecycle(L, event_name, -1);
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
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const loader = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_app_loader);
    raiseJavaExceptionIfAnyPopFrame(L, env);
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
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jp = optJString(L, env, 1) orelse return failWithPopFrame(L, env, "dexPath string required");
    const jopt = optJString(L, env, 2);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_load_dex, jp, jopt);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_load_dex_ext(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jp = optJString(L, env, 1) orelse return failWithPopFrame(L, env, "dexPath string required");
    const jopt = optJString(L, env, 2);
    const jlib = optJString(L, env, 3);
    const jparent = extractJavaRef(L, 4);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_load_dex_ext, jp, jopt, jlib, jparent);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn copyJObjectBytesAlloc(
    env: [*c]jni.JNIEnv,
    obj: jni.jobject,
    alloc: std.mem.Allocator,
    offset: usize,
    req_len: ?usize,
) ?[]u8 {
    if (obj == null) return null;
    if (g_cls_byte_array != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_byte_array) != 0) {
        const jarr: jni.jbyteArray = @ptrCast(obj);
        const total_raw = env.*.*.GetArrayLength.?(env, jarr);
        if (env.*.*.ExceptionCheck.?(env) != 0) {
            env.*.*.ExceptionClear.?(env);
            return null;
        }
        const total: usize = if (total_raw > 0) @intCast(total_raw) else 0;
        const start = @min(offset, total);
        const avail = total - start;
        const count = if (req_len) |rl| @min(rl, avail) else avail;
        const buf = alloc.alloc(u8, count) catch return null;
        if (count > 0) {
            env.*.*.GetByteArrayRegion.?(env, jarr, @intCast(start), @intCast(count), @ptrCast(buf.ptr));
            if (env.*.*.ExceptionCheck.?(env) != 0) {
                env.*.*.ExceptionClear.?(env);
                alloc.free(buf);
                return null;
            }
        }
        return buf;
    }

    if (g_cls_byte_buffer != null and
        g_bridge_cls != null and
        mid_copy_bb_bytes != null and
        env.*.*.IsInstanceOf.?(env, obj, g_cls_byte_buffer) != 0)
    {
        if (env.*.*.PushLocalFrame.?(env, 8) != jni.JNI_OK) return null;
        defer _ = env.*.*.PopLocalFrame.?(env, null);

        const joff: jni.jint = @intCast(@min(offset, @as(usize, std.math.maxInt(jni.jint))));
        const jlen: jni.jint = if (req_len) |rl|
            @intCast(@min(rl, @as(usize, std.math.maxInt(jni.jint))))
        else
            -1;
        const jres = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_copy_bb_bytes, obj, joff, jlen);
        if (env.*.*.ExceptionCheck.?(env) != 0) {
            env.*.*.ExceptionClear.?(env);
            return null;
        }
        if (jres == null) return null;

        const jarr: jni.jbyteArray = @ptrCast(jres);
        const total_raw = env.*.*.GetArrayLength.?(env, jarr);
        if (env.*.*.ExceptionCheck.?(env) != 0) {
            env.*.*.ExceptionClear.?(env);
            return null;
        }
        const count: usize = if (total_raw > 0) @intCast(total_raw) else 0;
        const buf = alloc.alloc(u8, count) catch return null;
        if (count > 0) {
            env.*.*.GetByteArrayRegion.?(env, jarr, 0, @intCast(count), @ptrCast(buf.ptr));
            if (env.*.*.ExceptionCheck.?(env) != 0) {
                env.*.*.ExceptionClear.?(env);
                alloc.free(buf);
                return null;
            }
        }
        return buf;
    }

    return null;
}

fn extractJavaBytesForHelpers(L: ?*lua.lua_State, idx: c_int, alloc: std.mem.Allocator) ?[]u8 {
    const obj = extractJavaRef(L, idx) orelse return null;
    const env = acquireEnv() orelse return null;
    return copyJObjectBytesAlloc(env, obj, alloc, 0, null);
}

fn l_load_dex_bytes(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    const alloc = std.heap.page_allocator;
    const bv = helpers.checkBytes(L, 1, alloc, false);
    if (bv.data.len == 0) {
        bv.deinit(alloc);
        return lua.luaL_error(L, "dexBytes string or byte[] required");
    }
    defer bv.deinit(alloc);

    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jparent = extractJavaRef(L, 2);
    const jlen: jni.jsize = @intCast(bv.data.len);
    const jarr = env.*.*.NewByteArray.?(env, jlen) orelse {
        bv.deinit(alloc);
        return failWithPopFrame(L, env, "NewByteArray failed");
    };
    env.*.*.SetByteArrayRegion.?(env, jarr, 0, jlen, @ptrCast(bv.data.ptr));
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_load_dex_bytes, jarr, jparent);
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        bv.deinit(alloc);
        raiseJavaExceptionIfAnyPopFrame(L, env);
    }
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_to_bytes(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_isnoneornil(L, 1)) {
        lua.lua_pushnil(L);
        return 1;
    }
    const offset: usize = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) blk: {
        const o = lua.luaL_checkinteger(L, 2);
        break :blk if (o > 0) @intCast(o) else 0;
    } else 0;
    const req_len: ?usize = if (lua.lua_gettop(L) >= 3 and !lua.lua_isnil(L, 3)) blk: {
        const l = lua.luaL_checkinteger(L, 3);
        break :blk if (l >= 0) @as(usize, @intCast(l)) else null;
    } else null;

    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var slen: usize = 0;
        const sptr = lua.lua_tolstring(L, 1, &slen);
        const s = if (sptr != null and slen > 0) sptr[0..slen] else "";
        const start = @min(offset, s.len);
        const avail = s.len - start;
        const count = if (req_len) |rl| @min(rl, avail) else avail;
        lua.lua_pushlstring(L, s[start..].ptr, count);
        return 1;
    }

    const jref = extractJavaRef(L, 1) orelse
        return lua.luaL_error(L, "Java.toBytes expects Java byte[], ByteBuffer, or Lua string");
    const env = requireBridge(L);
    const alloc = std.heap.page_allocator;
    const buf = copyJObjectBytesAlloc(env, jref, alloc, offset, req_len) orelse
        return lua.luaL_error(L, "Java.toBytes expects Java byte[], ByteBuffer, or Lua string");
    defer alloc.free(buf);
    lua.lua_pushlstring(L, buf.ptr, buf.len);
    return 1;
}

fn l_raw_from_bytes(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_isnoneornil(L, 1)) {
        lua.lua_pushnil(L);
        return 1;
    }
    const env = requireBridge(L);
    const alloc = std.heap.page_allocator;

    if (helpers.tryBytes(L, 1, alloc)) |bv| {
        defer bv.deinit(alloc);
        pushLocalFrameOrErr(L, env, 16);
        defer _ = env.*.*.PopLocalFrame.?(env, null);
        const jlen: jni.jsize = @intCast(bv.data.len);
        const jarr = env.*.*.NewByteArray.?(env, jlen) orelse {
            bv.deinit(alloc);
            return failWithPopFrame(L, env, "NewByteArray failed");
        };
        if (bv.data.len > 0) {
            env.*.*.SetByteArrayRegion.?(env, jarr, 0, jlen, @ptrCast(bv.data.ptr));
        }
        return pushJavaGlobalRef(L, env, jarr);
    }

    if (lua.lua_istable(L, 1)) {
        const len = lua.lua_objlen(L, 1);
        const tmp = alloc.alloc(u8, len) catch return lua.luaL_error(L, "out of memory");
        defer alloc.free(tmp);
        var i: usize = 0;
        while (i < len) : (i += 1) {
            lua.lua_rawgeti(L, 1, @intCast(i + 1));
            const iv: i64 = @intCast(lua.lua_tointeger(L, -1));
            lua.lua_pop(L, 1);
            tmp[i] = @truncate(@as(u64, @bitCast(iv)));
        }
        pushLocalFrameOrErr(L, env, 16);
        defer _ = env.*.*.PopLocalFrame.?(env, null);
        const jlen: jni.jsize = @intCast(len);
        const jarr = env.*.*.NewByteArray.?(env, jlen) orelse {
            alloc.free(tmp);
            return failWithPopFrame(L, env, "NewByteArray failed");
        };
        if (len > 0) {
            env.*.*.SetByteArrayRegion.?(env, jarr, 0, jlen, @ptrCast(tmp.ptr));
        }
        return pushJavaGlobalRef(L, env, jarr);
    }

    return lua.luaL_error(L, "Java.fromBytes expects Lua string, byte table, Java byte[], or ByteBuffer");
}

fn pushHexPreviewValues(L: ?*lua.lua_State, kind: [*:0]const u8, total: usize, sample: []const u8) c_int {
    const HEX = "0123456789abcdef";
    var out_buf: [200]u8 = undefined;
    var pos: usize = 0;
    for (sample, 0..) |b, i| {
        if (i > 0) {
            if (pos >= out_buf.len) break;
            out_buf[pos] = ' ';
            pos += 1;
        }
        if (pos + 2 > out_buf.len) break;
        out_buf[pos] = HEX[b >> 4];
        out_buf[pos + 1] = HEX[b & 0x0f];
        pos += 2;
    }
    if (total > sample.len and pos + 4 <= out_buf.len) {
        out_buf[pos..][0..4].* = " ...".*;
        pos += 4;
    }
    lua.lua_pushstring(L, kind);
    lua.lua_pushinteger(L, @intCast(total));
    lua.lua_pushlstring(L, &out_buf, pos);
    return 3;
}

fn l_raw_bytes_preview(L: ?*lua.lua_State) callconv(.c) c_int {
    const obj = extractJavaRef(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const env = acquireEnv() orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const req_max: usize = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) blk: {
        const v = lua.lua_tointeger(L, 2);
        break :blk if (v > 0) @min(@as(usize, @intCast(v)), 64) else 16;
    } else 16;

    if (g_cls_byte_array != null and env.*.*.IsInstanceOf.?(env, obj, g_cls_byte_array) != 0) {
        const jarr: jni.jbyteArray = @ptrCast(obj);
        const total_raw = env.*.*.GetArrayLength.?(env, jarr);
        if (env.*.*.ExceptionCheck.?(env) != 0) {
            env.*.*.ExceptionClear.?(env);
            lua.lua_pushnil(L);
            return 1;
        }
        const total: usize = if (total_raw > 0) @intCast(total_raw) else 0;
        const cap = @min(total, req_max);
        var raw_buf: [64]u8 = undefined;
        if (cap > 0) {
            env.*.*.GetByteArrayRegion.?(env, jarr, 0, @intCast(cap), @ptrCast(&raw_buf));
            if (env.*.*.ExceptionCheck.?(env) != 0) {
                env.*.*.ExceptionClear.?(env);
                lua.lua_pushnil(L);
                return 1;
            }
        }
        return pushHexPreviewValues(L, "byte", total, raw_buf[0..cap]);
    }

    if (g_cls_byte_buffer != null and
        g_bridge_cls != null and
        mid_bb_remaining != null and
        mid_copy_bb_bytes != null and
        env.*.*.IsInstanceOf.?(env, obj, g_cls_byte_buffer) != 0)
    {
        if (env.*.*.PushLocalFrame.?(env, 8) != jni.JNI_OK) {
            lua.lua_pushnil(L);
            return 1;
        }
        defer _ = env.*.*.PopLocalFrame.?(env, null);

        const total_raw = env.*.*.CallStaticIntMethod.?(env, g_bridge_cls, mid_bb_remaining, obj);
        if (env.*.*.ExceptionCheck.?(env) != 0) {
            env.*.*.ExceptionClear.?(env);
            lua.lua_pushnil(L);
            return 1;
        }
        const total: usize = if (total_raw > 0) @intCast(total_raw) else 0;
        const cap = @min(total, req_max);
        var raw_buf: [64]u8 = undefined;
        var got: usize = 0;
        if (cap > 0) {
            const jres = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_copy_bb_bytes, obj, @as(jni.jint, 0), @as(jni.jint, @intCast(cap)));
            if (env.*.*.ExceptionCheck.?(env) != 0) {
                env.*.*.ExceptionClear.?(env);
                lua.lua_pushnil(L);
                return 1;
            }
            if (jres != null) {
                const jarr: jni.jbyteArray = @ptrCast(jres);
                const gl = env.*.*.GetArrayLength.?(env, jarr);
                got = if (gl > 0) @min(@as(usize, @intCast(gl)), cap) else 0;
                if (got > 0) {
                    env.*.*.GetByteArrayRegion.?(env, jarr, 0, @intCast(got), @ptrCast(&raw_buf));
                    if (env.*.*.ExceptionCheck.?(env) != 0) {
                        env.*.*.ExceptionClear.?(env);
                        lua.lua_pushnil(L);
                        return 1;
                    }
                }
            }
        }
        return pushHexPreviewValues(L, "ByteBuffer", total, raw_buf[0..got]);
    }

    lua.lua_pushnil(L);
    return 1;
}

fn l_raw_application(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_application);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_top_activity(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_top_activity);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_find_class(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jname = optJString(L, env, 1) orelse return failWithPopFrame(L, env, "class name string required");
    const jloader = extractJavaRef(L, 2);
    const try_only = lua.lua_toboolean(L, 3) != 0;
    const mid = if (try_only) mid_try_find_class else mid_find_class;
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid, jname, jloader);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_has_method(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const jname = optJString(L, env, 2) orelse return failWithPopFrame(L, env, "method name required");
    const res = env.*.*.CallStaticBooleanMethod.?(env, g_bridge_cls, mid_has_method_named, cls, jname);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    lua.lua_pushboolean(L, if (res != 0) 1 else 0);
    return 1;
}

fn l_raw_find_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const jname = optJString(L, env, 2) orelse return failWithPopFrame(L, env, "field name required");
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_find_field, cls, jname);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_find_nested_class(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const jname = optJString(L, env, 2) orelse return failWithPopFrame(L, env, "nested class name required");
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_find_nested_class, cls, jname);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, res);
}

fn l_raw_get_methods(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const jname = optJString(L, env, 2);
    const jret = optJString(L, env, 3);
    const pcount: jni.jint = if (lua.lua_isnoneornil(L, 4)) -1 else @intCast(lua.lua_tointeger(L, 4));
    const stat_f: jni.jint = if (lua.lua_isnoneornil(L, 5)) -1 else (if (lua.lua_toboolean(L, 5) != 0) 1 else 0);
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_class_methods, cls, jname, jret, pcount, stat_f);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_ctors(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_class_ctors, cls);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_fields(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const jname = optJString(L, env, 2);
    const jtype = optJString(L, env, 3);
    const stat_f: jni.jint = if (lua.lua_isnoneornil(L, 4)) -1 else (if (lua.lua_toboolean(L, 4) != 0) 1 else 0);
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_class_fields, cls, jname, jtype, stat_f);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_methods_in_scope(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const scope: jni.jint = if (lua.lua_isnoneornil(L, 2)) 0 else @intCast(lua.lua_tointeger(L, 2));
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_methods_in_scope, cls, scope);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_fields_in_scope(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const scope: jni.jint = if (lua.lua_isnoneornil(L, 2)) 0 else @intCast(lua.lua_tointeger(L, 2));
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_fields_in_scope, cls, scope);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_super_chain(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_super_chain, cls);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_interfaces(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_interfaces, cls);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, true);
}

fn l_raw_get_annotations(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const elem = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected AnnotatedElement ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_annotations, elem);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_regex_matches(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jpat = optJString(L, env, 1) orelse return failWithPopFrame(L, env, "regex pattern string required");
    const jin = optJString(L, env, 2) orelse return failWithPopFrame(L, env, "input string required");
    const ok = env.*.*.CallStaticBooleanMethod.?(env, g_bridge_cls, mid_regex_matches, jpat, jin);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    lua.lua_pushboolean(L, if (ok != 0) 1 else 0);
    return 1;
}

fn l_raw_resolve_overload(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const jname = optJString(L, env, 2) orelse return failWithPopFrame(L, env, "method name required");
    const tnames = luaTableToStringArray(L, env, 3) orelse return failWithPopFrame(L, env, "expected type name array");
    const jloader = extractJavaRef(L, 4);
    const exec = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_resolve_overload, cls, jname, tnames, jloader);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, exec);
}

fn l_raw_new_instance(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const jargs = luaTableToObjectArray(L, env, 2);
    const obj = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_new_instance, cls, jargs);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, obj);
}

fn l_raw_invoke_method(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const target = extractJavaRef(L, 1);
    const cls = extractJavaRef(L, 2) orelse return failWithPopFrame(L, env, "expected Class ref");
    const jname = optJString(L, env, 3) orelse return failWithPopFrame(L, env, "method name required");
    const jargs = luaTableToObjectArray(L, env, 4);
    const strict_stat: jni.jboolean = if (lua.lua_toboolean(L, 5) != 0) 1 else 0;
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_invoke_method, target, cls, jname, jargs, strict_stat);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_invoke_exact(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const exec = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Executable ref");
    const target = extractJavaRef(L, 2);
    const jargs = luaTableToObjectArray(L, env, 3);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_invoke_exact, exec, target, jargs);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_get_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const fld = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Field ref");
    const target = extractJavaRef(L, 2);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_field_val, fld, target);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_set_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const fld = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Field ref");
    const target = extractJavaRef(L, 2);
    const val = luaToJObject(L, env, 3, 0);
    env.*.*.CallStaticVoidMethod.?(env, g_bridge_cls, mid_set_field_val, fld, target, val);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return 0;
}

fn l_raw_dump_fields(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const target = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Object ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_dump_fields, target);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_describe_exec(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const exec = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Executable ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_describe_exec, exec);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    // 注意元素 6 ([5] 0-based -> [6] 1-based) 为 declaringClass (java.lang.Class)，其余自动拆箱！
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_describe_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const fld = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Field ref");
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_describe_field, fld);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_object_class(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const obj = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Java instance");
    const cls = env.*.*.GetObjectClass.?(env, obj);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, cls);
}

fn l_raw_object_tostring(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const obj = extractJavaRef(L, 1);
    const jstr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_object_tostring, obj);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    pushJStringToLua(L, env, jstr);
    return 1;
}

fn l_raw_is_instance(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const cls = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Class ref");
    const obj = extractJavaRef(L, 2);
    const ok = env.*.*.CallStaticBooleanMethod.?(env, g_bridge_cls, mid_is_instance, cls, obj);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    lua.lua_pushboolean(L, if (ok != 0) 1 else 0);
    return 1;
}

fn l_raw_new_array(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jtype = optJString(L, env, 1) orelse return failWithPopFrame(L, env, "array element type required");
    const len: jni.jint = @intCast(lua.lua_tointeger(L, 2));
    const init_arr = luaTableToObjectArray(L, env, 3);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_new_array, jtype, len, init_arr);
    raiseJavaExceptionIfAnyPopFrame(L, env);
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
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const obj = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Java array/list/map");
    const jkey = luaToJObject(L, env, 2, 0);
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_collection_get, obj, jkey);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_coll_set(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const obj = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Java array/list/map");
    const jkey = luaToJObject(L, env, 2, 0);
    const jval = luaToJObject(L, env, 3, 0);
    env.*.*.CallStaticVoidMethod.?(env, g_bridge_cls, mid_collection_set, obj, jkey, jval);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return 0;
}

fn l_raw_create_proxy(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jloader = extractJavaRef(L, 1);
    const ifaces = luaTableToStringArray(L, env, 2) orelse return failWithPopFrame(L, env, "interface name array required");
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
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, proxy);
}

fn l_raw_new_typed(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jkind = optJString(L, env, 1) orelse return failWithPopFrame(L, env, "kind required");
    const jval = luaToJObject(L, env, 2, 0);
    const tv = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_new_typed_val, jkind, jval);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaGlobalRef(L, env, tv);
}

fn l_raw_backtrace(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const jtag = if (!lua.lua_isnoneornil(L, 1))
        optJString(L, env, 1)
    else
        env.*.*.NewStringUTF.?(env, TAG);
    env.*.*.CallStaticVoidMethod.?(env, g_bridge_cls, mid_backtrace_log, jtag);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_get_backtrace);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJObjectArrayToLua(L, env, arr, false);
}

fn l_raw_xposed_info(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const arr = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_xposed_info);
    raiseJavaExceptionIfAnyPopFrame(L, env);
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
    lua.luaL_checktype(L, 2, lua.LUA_TFUNCTION);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);

    const exec = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Executable ref");
    const priority: jni.jint = if (lua.lua_isnoneornil(L, 3)) 50 else @intCast(lua.lua_tointeger(L, 3));
    const jmode = optJString(L, env, 4);
    const jid = optJString(L, env, 5);

    lua.lua_pushvalue(L, 2);
    const hook_ref: c_int = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    const handle = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_hook_exec, exec, @as(jni.jlong, @intCast(hook_ref)), priority, jmode, jid);
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, hook_ref);
        raiseJavaExceptionIfAnyPopFrame(L, env);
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
    lua.luaL_checktype(L, 2, lua.LUA_TFUNCTION);
    pushLocalFrameOrErr(L, env, 16);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const handle = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "invalid HookHandle");
    const old_ref_id: c_int = if (!lua.lua_isnoneornil(L, 3)) @intCast(lua.lua_tointeger(L, 3)) else 0;

    lua.lua_pushvalue(L, 2);
    const new_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    const new_handle = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_replace_hook_handle, handle, @as(jni.jlong, @intCast(new_ref)));
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, new_ref);
        raiseJavaExceptionIfAnyPopFrame(L, env);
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
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const exec_g = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Executable ref");
    const target_g = extractJavaRef(L, 2);
    const exec_local = env.*.*.NewLocalRef.?(env, exec_g);
    const target_local = if (target_g != null) env.*.*.NewLocalRef.?(env, target_g) else null;
    const jargs = luaTableToObjectArray(L, env, 3);
    const saved_depth = lua_engine.unlockAll();
    const res = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_invoke_origin, exec_local, target_local, jargs);
    lua_engine.relockAll(saved_depth);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_chain_info(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const chain = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "Chain expired");
    const exec = env.*.*.CallObjectMethod.?(env, chain, mid_chain_exec);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    const this_obj = env.*.*.CallObjectMethod.?(env, chain, mid_chain_this);
    raiseJavaExceptionIfAnyPopFrame(L, env);
    const args_arr = env.*.*.CallObjectMethod.?(env, chain, mid_chain_args);
    raiseJavaExceptionIfAnyPopFrame(L, env);

    _ = pushJavaGlobalRef(L, env, exec);
    _ = pushJavaObject(L, env, this_obj, false);
    const n: c_int = if (args_arr != null) @intCast(env.*.*.GetArrayLength.?(env, args_arr)) else 0;
    _ = pushJObjectArrayToLua(L, env, args_arr, false);
    lua.lua_pushinteger(L, n);
    return 4;
}

fn l_raw_chain_proceed(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const chain_g = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "Chain expired");
    const chain_local = env.*.*.NewLocalRef.?(env, chain_g);

    const has_custom_args = !lua.lua_isnoneornil(L, 2);
    const jargs = if (has_custom_args) luaTableToObjectArray(L, env, 2) else null;

    const saved_depth = lua_engine.unlockAll();
    const res = if (!has_custom_args)
        env.*.*.CallObjectMethod.?(env, chain_local, mid_chain_proceed)
    else
        env.*.*.CallObjectMethod.?(env, chain_local, mid_chain_proceed_args, jargs);
    lua_engine.relockAll(saved_depth);

    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaObject(L, env, res, false);
}

fn l_raw_chain_proceed_with(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);
    const chain_g = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "Chain expired");
    const this_g = extractJavaRef(L, 2) orelse return failWithPopFrame(L, env, "proceedWith requires Java thisObject");
    const chain_local = env.*.*.NewLocalRef.?(env, chain_g);
    const this_local = env.*.*.NewLocalRef.?(env, this_g);
    const jargs = luaTableToObjectArray(L, env, 3);

    const saved_depth = lua_engine.unlockAll();
    const res = env.*.*.CallObjectMethod.?(env, chain_local, mid_chain_proceed_with, this_local, jargs);
    lua_engine.relockAll(saved_depth);

    raiseJavaExceptionIfAnyPopFrame(L, env);
    return pushJavaObject(L, env, res, false);
}

fn executeNonvirtualFromPack(
    L: ?*lua.lua_State,
    env: [*c]jni.JNIEnv,
    target_local: jni.jobject,
    pack_arr: jni.jobjectArray,
) c_int {
    const method_obj = env.*.*.GetObjectArrayElement.?(env, pack_arr, 0);
    const decl_cls: jni.jclass = env.*.*.GetObjectArrayElement.?(env, pack_arr, 1);
    const ret_jstr: jni.jstring = env.*.*.GetObjectArrayElement.?(env, pack_arr, 2);
    const params_jstr: jni.jstring = env.*.*.GetObjectArrayElement.?(env, pack_arr, 3);
    const coerced_arr: jni.jobjectArray = env.*.*.GetObjectArrayElement.?(env, pack_arr, 4);

    if (method_obj == null or decl_cls == null or ret_jstr == null) {
        return failWithPopFrame(L, env, "callSuper resolution returned invalid metadata");
    }
    const mid = env.*.*.FromReflectedMethod.?(env, method_obj) orelse {
        return failWithPopFrame(L, env, "FromReflectedMethod failed for callSuper");
    };

    var ret_code: u8 = 'L';
    if (env.*.*.GetStringUTFChars.?(env, ret_jstr, null)) |rc_ptr| {
        ret_code = rc_ptr[0];
        env.*.*.ReleaseStringUTFChars.?(env, ret_jstr, rc_ptr);
    }

    var param_stack: [64]u8 = undefined;
    var param_len: usize = 0;
    if (params_jstr != null) {
        if (env.*.*.GetStringUTFChars.?(env, params_jstr, null)) |pc_ptr| {
            const span = std.mem.span(@as([*:0]const u8, @ptrCast(pc_ptr)));
            param_len = @min(span.len, param_stack.len);
            if (param_len > 0) @memcpy(param_stack[0..param_len], span[0..param_len]);
            env.*.*.ReleaseStringUTFChars.?(env, params_jstr, pc_ptr);
        }
    }

    const arg_count: usize = if (coerced_arr != null)
        @intCast(env.*.*.GetArrayLength.?(env, coerced_arr))
    else
        0;
    if (arg_count > param_stack.len) {
        return failWithPopFrame(L, env, "callSuper supports at most 64 parameters");
    }

    var jvals_buf: [64]jni.jvalue = undefined;
    for (0..arg_count) |i| {
        const elem = env.*.*.GetObjectArrayElement.?(env, coerced_arr, @intCast(i));
        const code: u8 = if (i < param_len) param_stack[i] else 'L';
        switch (code) {
            'Z' => {
                jvals_buf[i] = .{ .z = if (elem != null and mid_bool_val != null)
                    env.*.*.CallBooleanMethod.?(env, elem, mid_bool_val)
                else
                    0 };
                if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
            },
            'B' => {
                jvals_buf[i] = .{ .b = if (elem != null and mid_long_val != null)
                    @truncate(env.*.*.CallLongMethod.?(env, elem, mid_long_val))
                else
                    0 };
                if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
            },
            'C' => {
                jvals_buf[i] = .{ .c = if (elem != null and mid_char_val != null)
                    env.*.*.CallCharMethod.?(env, elem, mid_char_val)
                else
                    0 };
                if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
            },
            'S' => {
                jvals_buf[i] = .{ .s = if (elem != null and mid_long_val != null)
                    @truncate(env.*.*.CallLongMethod.?(env, elem, mid_long_val))
                else
                    0 };
                if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
            },
            'I' => {
                jvals_buf[i] = .{ .i = if (elem != null and mid_long_val != null)
                    @truncate(env.*.*.CallLongMethod.?(env, elem, mid_long_val))
                else
                    0 };
                if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
            },
            'J' => {
                jvals_buf[i] = .{ .j = if (elem != null and mid_long_val != null)
                    env.*.*.CallLongMethod.?(env, elem, mid_long_val)
                else
                    0 };
                if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
            },
            'F' => {
                jvals_buf[i] = .{ .f = if (elem != null and mid_float_val != null)
                    env.*.*.CallFloatMethod.?(env, elem, mid_float_val)
                else
                    0 };
                if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
            },
            'D' => {
                jvals_buf[i] = .{ .d = if (elem != null and mid_double_val != null)
                    env.*.*.CallDoubleMethod.?(env, elem, mid_double_val)
                else
                    0 };
                if (elem != null) env.*.*.DeleteLocalRef.?(env, elem);
            },
            else => {
                jvals_buf[i] = .{ .l = elem };
            },
        }
    }

    const args_ptr: [*c]const jni.jvalue = if (arg_count > 0) @ptrCast(&jvals_buf) else null;

    var res_z: jni.jboolean = 0;
    var res_i64: i64 = 0;
    var res_f64: f64 = 0;
    var res_obj: jni.jobject = null;

    const saved_depth = lua_engine.unlockAll();
    switch (ret_code) {
        'V' => env.*.*.CallNonvirtualVoidMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        'Z' => res_z = env.*.*.CallNonvirtualBooleanMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        'B' => res_i64 = env.*.*.CallNonvirtualByteMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        'C' => res_i64 = env.*.*.CallNonvirtualCharMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        'S' => res_i64 = env.*.*.CallNonvirtualShortMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        'I' => res_i64 = env.*.*.CallNonvirtualIntMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        'J' => res_i64 = env.*.*.CallNonvirtualLongMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        'F' => res_f64 = env.*.*.CallNonvirtualFloatMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        'D' => res_f64 = env.*.*.CallNonvirtualDoubleMethodA.?(env, target_local, decl_cls, mid, args_ptr),
        else => res_obj = env.*.*.CallNonvirtualObjectMethodA.?(env, target_local, decl_cls, mid, args_ptr),
    }
    lua_engine.relockAll(saved_depth);

    raiseJavaExceptionIfAnyPopFrame(L, env);

    switch (ret_code) {
        'V' => {
            lua.lua_pushnil(L);
            return 1;
        },
        'Z' => {
            lua.lua_pushboolean(L, if (res_z != 0) 1 else 0);
            return 1;
        },
        'B', 'C', 'S', 'I', 'J' => {
            pushI64AsLuaNumber(L, res_i64);
            return 1;
        },
        'F', 'D' => {
            lua.lua_pushnumber(L, res_f64);
            return 1;
        },
        else => return pushJavaObject(L, env, res_obj, false),
    }
}

fn l_raw_call_super(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 128);
    defer _ = env.*.*.PopLocalFrame.?(env, null);

    const target_g = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "Java.callSuper(obj, ...) requires target instance");
    const target_local = env.*.*.NewLocalRef.?(env, target_g);
    const super_g = extractJavaRef(L, 2);
    const super_local: jni.jclass = if (super_g != null) env.*.*.NewLocalRef.?(env, super_g) else null;
    const jname = optJString(L, env, 3) orelse return failWithPopFrame(L, env, "Java.callSuper requires method name");
    const jargs = luaTableToObjectArray(L, env, 4);

    const pack: jni.jobjectArray = env.*.*.CallStaticObjectMethod.?(
        env,
        g_bridge_cls,
        mid_resolve_super_call,
        target_local,
        super_local,
        jname,
        jargs,
    );
    raiseJavaExceptionIfAnyPopFrame(L, env);
    if (pack == null) return failWithPopFrame(L, env, "resolveSuperCall returned null");
    return executeNonvirtualFromPack(L, env, target_local, pack);
}

fn l_raw_call_nonvirtual_exact(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 128);
    defer _ = env.*.*.PopLocalFrame.?(env, null);

    const exec_g = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "expected Executable ref");
    const target_g = extractJavaRef(L, 2) orelse return failWithPopFrame(L, env, "method:callSuper(obj, ...) requires target instance");
    const exec_local = env.*.*.NewLocalRef.?(env, exec_g);
    const target_local = env.*.*.NewLocalRef.?(env, target_g);
    const jargs = luaTableToObjectArray(L, env, 3);

    const pack: jni.jobjectArray = env.*.*.CallStaticObjectMethod.?(
        env,
        g_bridge_cls,
        mid_prepare_exact_nonvirtual,
        exec_local,
        target_local,
        jargs,
    );
    raiseJavaExceptionIfAnyPopFrame(L, env);
    if (pack == null) return failWithPopFrame(L, env, "prepareExactNonvirtualCall returned null");
    return executeNonvirtualFromPack(L, env, target_local, pack);
}

fn l_raw_dump_view_tree(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);

    const target_g = extractJavaRef(L, 1);
    const target_local = if (target_g != null) env.*.*.NewLocalRef.?(env, target_g) else null;
    const max_depth: jni.jint = if (lua.lua_isnoneornil(L, 2)) 0 else @intCast(lua.lua_tointeger(L, 2));
    const visible_only: jni.jboolean = if (!lua.lua_isnoneornil(L, 3) and lua.lua_toboolean(L, 3) != 0) 1 else 0;
    const all_windows: jni.jboolean = if (!lua.lua_isnoneornil(L, 4) and lua.lua_toboolean(L, 4) != 0) 1 else 0;
    const full_names: jni.jboolean = if (!lua.lua_isnoneornil(L, 5) and lua.lua_toboolean(L, 5) != 0) 1 else 0;
    const jfilter = optJString(L, env, 6);

    const saved_depth = lua_engine.unlockAll();
    const res: jni.jstring = env.*.*.CallStaticObjectMethod.?(
        env,
        g_bridge_cls,
        mid_dump_view_tree,
        target_local,
        max_depth,
        visible_only,
        all_windows,
        full_names,
        jfilter,
    );
    lua_engine.relockAll(saved_depth);

    raiseJavaExceptionIfAnyPopFrame(L, env);
    pushJStringToLua(L, env, res);
    return 1;
}

fn pushOwnedGlobalRef(L: ?*lua.lua_State, env: [*c]jni.JNIEnv, gref: jni.jobject) c_int {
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

fn l_raw_choose(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 32);
    defer _ = env.*.*.PopLocalFrame.?(env, null);

    const cls_g = extractJavaRef(L, 1) orelse return failWithPopFrame(L, env, "Java.choose requires JavaClass ref");
    const cls_local: jni.jclass = env.*.*.NewLocalRef.?(env, cls_g);
    const limit_raw = if (lua.lua_isnoneornil(L, 2)) 64 else lua.lua_tointeger(L, 2);
    const limit: usize = if (limit_raw <= 0) 64 else @intCast(limit_raw);
    const include_subclasses: bool = if (lua.lua_isnoneornil(L, 3)) true else (lua.lua_toboolean(L, 3) != 0);

    const alloc = std.heap.page_allocator;
    const saved_depth = lua_engine.unlockAll();
    const res_or_err = art_jvmti.chooseInstancesAlloc(alloc, g_jvm, env, cls_local, limit, include_subclasses);
    lua_engine.relockAll(saved_depth);

    const refs = res_or_err catch |err| {
        lua.lua_pushnil(L);
        if (err == error.JvmtiUnavailable) {
            lua.lua_pushstring(L, "JVMTI unavailable on this process; use Java.trackInstances(cls) as pure-Java fallback");
        } else {
            lua.lua_pushstring(L, "Java.choose out of memory");
        }
        return 2;
    };
    defer alloc.free(refs);

    lua.lua_createtable(L, @intCast(refs.len), 0);
    const tbl = lua.lua_gettop(L);
    for (refs, 0..) |gref, idx| {
        _ = pushOwnedGlobalRef(L, env, gref);
        lua.lua_rawseti(L, tbl, @intCast(idx + 1));
    }
    lua.lua_pushnil(L);
    return 2;
}

fn l_raw_enum_classloaders(L: ?*lua.lua_State) callconv(.c) c_int {
    const env = requireBridge(L);
    pushLocalFrameOrErr(L, env, 64);
    defer _ = env.*.*.PopLocalFrame.?(env, null);

    const alloc = std.heap.page_allocator;
    var merged: std.ArrayList(jni.jobject) = .empty;
    defer merged.deinit(alloc);

    if (mid_collect_fallback_loaders != null) {
        const arr: jni.jobjectArray = env.*.*.CallStaticObjectMethod.?(env, g_bridge_cls, mid_collect_fallback_loaders);
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        if (arr != null) {
            const len = env.*.*.GetArrayLength.?(env, arr);
            var i: jni.jsize = 0;
            while (i < len) : (i += 1) {
                const elem = env.*.*.GetObjectArrayElement.?(env, arr, i);
                if (elem != null) {
                    if (env.*.*.NewGlobalRef.?(env, elem)) |gref| {
                        merged.append(alloc, gref) catch env.*.*.DeleteGlobalRef.?(env, gref);
                    }
                    env.*.*.DeleteLocalRef.?(env, elem);
                }
            }
        }
    }

    if (g_cls_classloader != null) {
        const cl_cls_local: jni.jclass = env.*.*.NewLocalRef.?(env, g_cls_classloader);
        const saved_depth = lua_engine.unlockAll();
        const heap_refs = art_jvmti.chooseInstancesAlloc(alloc, g_jvm, env, cl_cls_local, 512, true) catch &[_]jni.jobject{};
        lua_engine.relockAll(saved_depth);

        if (heap_refs.len > 0) {
            defer alloc.free(heap_refs);
            for (heap_refs) |hg| {
                var dup = false;
                for (merged.items) |existing| {
                    if (env.*.*.IsSameObject.?(env, hg, existing) != 0) {
                        dup = true;
                        break;
                    }
                }
                if (dup) {
                    env.*.*.DeleteGlobalRef.?(env, hg);
                } else {
                    merged.append(alloc, hg) catch env.*.*.DeleteGlobalRef.?(env, hg);
                }
            }
        }
    }

    lua.lua_createtable(L, @intCast(merged.items.len), 0);
    const tbl = lua.lua_gettop(L);
    for (merged.items, 0..) |gref, idx| {
        _ = pushOwnedGlobalRef(L, env, gref);
        lua.lua_rawseti(L, tbl, @intCast(idx + 1));
    }
    return 1;
}

// ==================== Lua OO 与 Luaj++ 糖衣包装脚本 ====================

const LUA_JAVA_OO_SCRIPT =
    \\local Java = ...
    \\local Log = require("Log")
    \\local bit = require("bit")
    \\local _Sys = nil
    \\local function getSys()
    \\    if not _Sys then _Sys = require("Sys") end
    \\    return _Sys
    \\end
    \\
    \\local traceDepthByTid = {}
    \\local traceFormattingByTid = {}
    \\local DEFAULT_TRACE_EXCLUDE = {
    \\    toString = true,
    \\    hashCode = true,
    \\    equals = true,
    \\    finalize = true,
    \\    clone = true,
    \\    getClass = true,
    \\    wait = true,
    \\    notify = true,
    \\    notifyAll = true,
    \\}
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
    \\local annotCache = setmetatable({}, { __mode = "k" })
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
    \\local function shallowCopyList(tbl)
    \\    local out = {}
    \\    for i = 1, #tbl do
    \\        out[i] = tbl[i]
    \\    end
    \\    return out
    \\end
    \\
    \\local function getAnnotationsCached(ref)
    \\    if not ref then return {} end
    \\    local cached = annotCache[ref]
    \\    if cached then return cached end
    \\    local raw = Java._getAnnotations(ref)
    \\    annotCache[ref] = raw
    \\    return raw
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
    \\    local mods = info[3] or 0
    \\    local desc = {
    \\        name = info[1],
    \\        returnType = info[2],
    \\        modifiers = mods,
    \\        isStatic = info[4] == true,
    \\        isConstructor = info[5] == true,
    \\        declaringClass = isJavaRef(declRef) and wrapClass(declRef) or nil,
    \\        paramTypes = params,
    \\        paramCount = #params,
    \\        isPublic = bit.band(mods, 0x0001) ~= 0,
    \\        isPrivate = bit.band(mods, 0x0002) ~= 0,
    \\        isProtected = bit.band(mods, 0x0004) ~= 0,
    \\        isFinal = bit.band(mods, 0x0010) ~= 0,
    \\        isSynchronized = bit.band(mods, 0x0020) ~= 0,
    \\        isBridge = bit.band(mods, 0x0040) ~= 0,
    \\        isVarArgs = bit.band(mods, 0x0080) ~= 0,
    \\        isNative = bit.band(mods, 0x0100) ~= 0,
    \\        isAbstract = bit.band(mods, 0x0400) ~= 0,
    \\        isSynthetic = bit.band(mods, 0x1000) ~= 0,
    \\    }
    \\    execMetaCache[execRef] = desc
    \\    return desc
    \\end
    \\
    \\-- -------- 模糊反射匹配与 KavaRef 风格诊断引擎 --------
    \\local SHORT_TYPE_ALIAS = {
    \\    void = "void",
    \\    boolean = "boolean",
    \\    bool = "boolean",
    \\    byte = "byte",
    \\    short = "short",
    \\    char = "char",
    \\    int = "int",
    \\    long = "long",
    \\    float = "float",
    \\    double = "double",
    \\    String = "java.lang.String",
    \\    string = "java.lang.String",
    \\    Object = "java.lang.Object",
    \\    CharSequence = "java.lang.CharSequence",
    \\    Class = "java.lang.Class",
    \\    Throwable = "java.lang.Throwable",
    \\    Exception = "java.lang.Exception",
    \\    Runnable = "java.lang.Runnable",
    \\    List = "java.util.List",
    \\    ArrayList = "java.util.ArrayList",
    \\    Map = "java.util.Map",
    \\    HashMap = "java.util.HashMap",
    \\    Set = "java.util.Set",
    \\    Integer = "java.lang.Integer",
    \\    Long = "java.lang.Long",
    \\    Float = "java.lang.Float",
    \\    Double = "java.lang.Double",
    \\    Boolean = "java.lang.Boolean",
    \\    Byte = "java.lang.Byte",
    \\    Short = "java.lang.Short",
    \\    Character = "java.lang.Character",
    \\    Context = "android.content.Context",
    \\    Activity = "android.app.Activity",
    \\    Application = "android.app.Application",
    \\    Intent = "android.content.Intent",
    \\    Bundle = "android.os.Bundle",
    \\    Handler = "android.os.Handler",
    \\    Looper = "android.os.Looper",
    \\    View = "android.view.View",
    \\    ViewGroup = "android.view.ViewGroup",
    \\    TextView = "android.widget.TextView",
    \\    Button = "android.widget.Button",
    \\    EditText = "android.widget.EditText",
    \\    Toast = "android.widget.Toast",
    \\    AttributeSet = "android.util.AttributeSet",
    \\}
    \\
    \\local JVM_PRIMITIVE_CODES = {
    \\    Z = "boolean", B = "byte", S = "short", C = "char",
    \\    I = "int", J = "long", F = "float", D = "double", V = "void",
    \\}
    \\
    \\local function jvmNameToCanonical(name)
    \\    if type(name) ~= "string" then return tostring(name) end
    \\    if name:sub(1, 1) ~= "[" then return name end
    \\    local dims = 0
    \\    local i = 1
    \\    while name:sub(i, i) == "[" do
    \\        dims = dims + 1
    \\        i = i + 1
    \\    end
    \\    local rest = name:sub(i)
    \\    local base
    \\    if #rest == 1 and JVM_PRIMITIVE_CODES[rest] then
    \\        base = JVM_PRIMITIVE_CODES[rest]
    \\    elseif rest:sub(1, 1) == "L" and rest:sub(-1) == ";" then
    \\        base = rest:sub(2, -2):gsub("/", ".")
    \\    else
    \\        base = rest
    \\    end
    \\    return base .. string.rep("[]", dims)
    \\end
    \\
    \\local function splitTypeDims(t)
    \\    local b = t
    \\    local dims = ""
    \\    while b:sub(-2) == "[]" do
    \\        dims = dims .. "[]"
    \\        b = b:sub(1, -3)
    \\    end
    \\    return b, dims
    \\end
    \\
    \\local function normalizeUserType(spec)
    \\    if isWrapper(spec, ClassMT) then
    \\        return jvmNameToCanonical(spec.name)
    \\    end
    \\    local s = tostring(spec):match("^%s*(.-)%s*$")
    \\    if s:sub(1, 1) == "[" then
    \\        return jvmNameToCanonical(s)
    \\    end
    \\    local dims = 0
    \\    while s:sub(-2) == "[]" do
    \\        dims = dims + 1
    \\        s = s:sub(1, -3):match("^%s*(.-)%s*$")
    \\    end
    \\    local mapped = SHORT_TYPE_ALIAS[s]
    \\    if mapped then s = mapped end
    \\    if dims > 0 then
    \\        return s .. string.rep("[]", dims)
    \\    end
    \\    return s
    \\end
    \\
    \\local function matchType(actualJvmName, spec)
    \\    if spec == nil or spec == "*" then return true end
    \\    local actualCanon = jvmNameToCanonical(actualJvmName)
    \\    if type(spec) == "function" then
    \\        return not not spec(actualCanon, actualJvmName)
    \\    end
    \\    if isWrapper(spec, ClassMT) then
    \\        return actualCanon == jvmNameToCanonical(spec.name)
    \\    end
    \\    if type(spec) ~= "string" then
    \\        return false
    \\    end
    \\    local s = spec:match("^%s*(.-)%s*$")
    \\    if s == "*" then return true end
    \\    if s:sub(1, 6) == "regex:" then
    \\        return Java._regexMatches(s:sub(7), actualCanon)
    \\    end
    \\    if s:sub(1, 4) == "lua:" then
    \\        return actualCanon:find(s:sub(5)) ~= nil
    \\    end
    \\    local norm = normalizeUserType(s)
    \\    if actualCanon == norm then return true end
    \\    local nBase, nDims = splitTypeDims(norm)
    \\    if not nBase:find("%.", 1, true) then
    \\        local aBase, aDims = splitTypeDims(actualCanon)
    \\        if aDims == nDims then
    \\            if aBase:match("([^.]+)$") == nBase or aBase:match("([^.$]+)$") == nBase then
    \\                return true
    \\            end
    \\        end
    \\    end
    \\    return false
    \\end
    \\
    \\local function matchString(actual, spec)
    \\    if spec == nil then return true end
    \\    if type(spec) == "function" then
    \\        return not not spec(actual)
    \\    end
    \\    if type(spec) ~= "string" then return false end
    \\    if spec:sub(1, 6) == "regex:" then
    \\        return Java._regexMatches(spec:sub(7), actual)
    \\    end
    \\    if spec:sub(1, 4) == "lua:" then
    \\        return actual:find(spec:sub(5)) ~= nil
    \\    end
    \\    return actual == spec
    \\end
    \\
    \\local function matchParams(actualParams, specParams)
    \\    local m = #actualParams
    \\    local n = #specParams
    \\    if n == 0 then return m == 0 end
    \\    local memo = {}
    \\    local function solve(ai, si)
    \\        if si > n then return ai > m end
    \\        local key = ai * (n + 2) + si
    \\        local cached = memo[key]
    \\        if cached ~= nil then return cached end
    \\        local sp = specParams[si]
    \\        local ok = false
    \\        if sp == ".." then
    \\            if solve(ai, si + 1) then
    \\                ok = true
    \\            elseif ai <= m and solve(ai + 1, si) then
    \\                ok = true
    \\            end
    \\        else
    \\            if ai <= m and matchType(actualParams[ai], sp) then
    \\                ok = solve(ai + 1, si + 1)
    \\            end
    \\        end
    \\        memo[key] = ok
    \\        return ok
    \\    end
    \\    return solve(1, 1)
    \\end
    \\
    \\local function matchParamCount(actualCount, spec)
    \\    if type(spec) == "number" then
    \\        return actualCount == spec
    \\    end
    \\    if type(spec) == "table" then
    \\        local lo = spec.min
    \\        if lo == nil then lo = spec[1] end
    \\        local hi = spec.max
    \\        if hi == nil then hi = spec[2] end
    \\        if lo ~= nil and actualCount < lo then return false end
    \\        if hi ~= nil and actualCount > hi then return false end
    \\        return true
    \\    end
    \\    error("invalid paramCount filter: expected number or { min=..., max=... }", 4)
    \\end
    \\
    \\local MOD_TABLES = {
    \\    exec = {
    \\        public = 0x0001, private = 0x0002, protected = 0x0004,
    \\        static = 0x0008, final = 0x0010, synchronized = 0x0020,
    \\        bridge = 0x0040, varargs = 0x0080, native = 0x0100,
    \\        interface = 0x0200, abstract = 0x0400, strict = 0x0800,
    \\        strictfp = 0x0800, synthetic = 0x1000,
    \\    },
    \\    field = {
    \\        public = 0x0001, private = 0x0002, protected = 0x0004,
    \\        static = 0x0008, final = 0x0010, volatile = 0x0040,
    \\        transient = 0x0080, synthetic = 0x1000, enum = 0x4000,
    \\    },
    \\    execOrder = {
    \\        { 0x0001, "public" }, { 0x0002, "private" }, { 0x0004, "protected" },
    \\        { 0x0008, "static" }, { 0x0010, "final" }, { 0x0400, "abstract" },
    \\        { 0x0020, "synchronized" }, { 0x0100, "native" }, { 0x0800, "strictfp" },
    \\        { 0x0040, "[bridge]" }, { 0x0080, "[varargs]" }, { 0x1000, "[synthetic]" },
    \\    },
    \\    fieldOrder = {
    \\        { 0x0001, "public" }, { 0x0002, "private" }, { 0x0004, "protected" },
    \\        { 0x0008, "static" }, { 0x0010, "final" },
    \\        { 0x0040, "volatile" }, { 0x0080, "transient" },
    \\        { 0x4000, "enum" }, { 0x1000, "[synthetic]" },
    \\    },
    \\}
    \\
    \\local function formatModifiers(mods, kind)
    \\    mods = mods or 0
    \\    local order = (kind == "field") and MOD_TABLES.fieldOrder or MOD_TABLES.execOrder
    \\    local parts = {}
    \\    for _, entry in ipairs(order) do
    \\        if bit.band(mods, entry[1]) ~= 0 then
    \\            parts[#parts + 1] = entry[2]
    \\        end
    \\    end
    \\    return table.concat(parts, " ")
    \\end
    \\
    \\local function parseModifiers(spec, kind)
    \\    if type(spec) == "number" then
    \\        return { mask = spec, req = 0, forbid = 0, reqPkg = nil }
    \\    end
    \\    local tokens = {}
    \\    if type(spec) == "string" then
    \\        for tok in spec:gmatch("[^%s,]+") do
    \\            tokens[#tokens + 1] = tok
    \\        end
    \\    elseif type(spec) == "table" then
    \\        for i = 1, #spec do
    \\            tokens[#tokens + 1] = tostring(spec[i])
    \\        end
    \\    else
    \\        error("invalid modifiers filter: expected string, table, or bitmask number", 4)
    \\    end
    \\    local map = (kind == "field") and MOD_TABLES.field or MOD_TABLES.exec
    \\    local req, forbid, reqPkg = 0, 0, nil
    \\    for _, rawTok in ipairs(tokens) do
    \\        local neg = false
    \\        local tok = rawTok
    \\        local firstChar = tok:sub(1, 1)
    \\        if firstChar == "!" or firstChar == "-" then
    \\            neg = true
    \\            tok = tok:sub(2)
    \\        end
    \\        local low = tok:lower()
    \\        if low == "package" or low == "package-private" or low == "package_private" then
    \\            if neg then reqPkg = false else reqPkg = true end
    \\        else
    \\            local bitVal = map[low]
    \\            if not bitVal then
    \\                error("unknown modifier token '" .. rawTok .. "' for " .. tostring(kind), 4)
    \\            end
    \\            if neg then
    \\                forbid = bit.bor(forbid, bitVal)
    \\            else
    \\                req = bit.bor(req, bitVal)
    \\            end
    \\        end
    \\    end
    \\    return { mask = nil, req = req, forbid = forbid, reqPkg = reqPkg }
    \\end
    \\
    \\local function matchModifiers(mods, parsed)
    \\    mods = mods or 0
    \\    if parsed.mask ~= nil then
    \\        return bit.band(mods, parsed.mask) == parsed.mask
    \\    end
    \\    if parsed.req ~= 0 and bit.band(mods, parsed.req) ~= parsed.req then
    \\        return false
    \\    end
    \\    if parsed.forbid ~= 0 and bit.band(mods, parsed.forbid) ~= 0 then
    \\        return false
    \\    end
    \\    if parsed.reqPkg ~= nil then
    \\        local isPkg = (bit.band(mods, 0x0007) == 0)
    \\        if parsed.reqPkg ~= isPkg then return false end
    \\    end
    \\    return true
    \\end
    \\
    \\local function matchAnnotations(ref, annSpec)
    \\    local required
    \\    if type(annSpec) == "string" or isWrapper(annSpec, ClassMT) then
    \\        required = { annSpec }
    \\    elseif type(annSpec) == "table" then
    \\        required = annSpec
    \\    else
    \\        error("invalid annotations filter: expected string, JavaClass, or array", 4)
    \\    end
    \\    if #required == 0 then return true end
    \\    local actuals = getAnnotationsCached(ref)
    \\    for i = 1, #required do
    \\        local reqSpec = required[i]
    \\        local found = false
    \\        for j = 1, #actuals do
    \\            if matchType(actuals[j], reqSpec) then
    \\                found = true
    \\                break
    \\            end
    \\        end
    \\        if not found then return false end
    \\    end
    \\    return true
    \\end
    \\
    \\local function formatFilterVal(v)
    \\    local t = type(v)
    \\    if t == "string" then return string.format("%q", v) end
    \\    if t == "boolean" or t == "number" then return tostring(v) end
    \\    if t == "function" then return "<function>" end
    \\    if isWrapper(v, ClassMT) then return tostring(v.name) end
    \\    if t == "table" then
    \\        if v.min ~= nil or v.max ~= nil then
    \\            local p = {}
    \\            if v.min ~= nil then p[#p + 1] = "min=" .. tostring(v.min) end
    \\            if v.max ~= nil then p[#p + 1] = "max=" .. tostring(v.max) end
    \\            return "{ " .. table.concat(p, ", ") .. " }"
    \\        end
    \\        local parts = {}
    \\        local lim = math.min(#v, 10)
    \\        for i = 1, lim do
    \\            parts[i] = formatFilterVal(v[i])
    \\        end
    \\        if #v > lim then parts[#parts + 1] = "..." end
    \\        return "{ " .. table.concat(parts, ", ") .. " }"
    \\    end
    \\    return tostring(v)
    \\end
    \\
    \\local ALLOWED_FILTER_KEYS = {
    \\    method = {
    \\        name = true, returnType = true, params = true, paramCount = true,
    \\        modifiers = true, isStatic = true, superclass = true, annotations = true,
    \\        where = true, optional = true, index = true, last = true,
    \\    },
    \\    field = {
    \\        name = true, type = true, modifiers = true, isStatic = true,
    \\        superclass = true, annotations = true, where = true, optional = true,
    \\        index = true, last = true,
    \\    },
    \\    constructor = {
    \\        params = true, paramCount = true, modifiers = true, annotations = true,
    \\        where = true, optional = true, index = true, last = true,
    \\    },
    \\}
    \\
    \\local function normalizeAndValidateFilter(kind, rawFilter)
    \\    if rawFilter == nil then return {} end
    \\    if type(rawFilter) == "string" then
    \\        if kind == "constructor" then
    \\            error("findConstructor expects a filter table or param type list", 4)
    \\        end
    \\        return { name = rawFilter }
    \\    end
    \\    if type(rawFilter) ~= "table" then
    \\        error("filter must be a string or table", 4)
    \\    end
    \\    local f = {}
    \\    local allowed = ALLOWED_FILTER_KEYS[kind]
    \\    local arrLen = #rawFilter
    \\    local hasShorthand = (kind == "constructor" and rawFilter[1] ~= nil and rawFilter.params == nil)
    \\    if hasShorthand then
    \\        local p = {}
    \\        for i = 1, arrLen do p[i] = rawFilter[i] end
    \\        f.params = p
    \\    end
    \\    for k, v in pairs(rawFilter) do
    \\        if type(k) == "number" and hasShorthand and k >= 1 and k <= arrLen and k == math.floor(k) then
    \\            -- consumed by constructor shorthand params
    \\        elseif allowed[k] then
    \\            f[k] = v
    \\        else
    \\            error(string.format("unknown filter key '%s' in %s finder", tostring(k), kind), 4)
    \\        end
    \\    end
    \\    return f
    \\end
    \\
    \\local function runMemberFind(cls, kind, rawFilter, mode)
    \\    local filter = normalizeAndValidateFilter(kind, rawFilter)
    \\
    \\    local scope, scopeName = 0, "declared"
    \\    local sc = filter.superclass
    \\    if sc == nil or sc == false then
    \\        scope, scopeName = 0, "declared"
    \\    elseif sc == true then
    \\        scope, scopeName = 1, "superclass"
    \\    elseif sc == "interfaces" or sc == "all" then
    \\        scope, scopeName = 2, "superclass+interfaces"
    \\    else
    \\        error("invalid superclass option (expected false, true, or 'interfaces'): " .. tostring(sc), 4)
    \\    end
    \\
    \\    local candidates = {}
    \\    if kind == "method" then
    \\        local raw = Java._getMethodsInScope(cls._ref, scope)
    \\        for i = 1, #raw do
    \\            local execRef = raw[i]
    \\            candidates[i] = wrapMethod(cls, { execRef }, describeExecCached(execRef).name)
    \\        end
    \\    elseif kind == "field" then
    \\        local raw = Java._getFieldsInScope(cls._ref, scope)
    \\        for i = 1, #raw do
    \\            candidates[i] = wrapField(raw[i])
    \\        end
    \\    else
    \\        local raw = Java._getCtors(cls._ref)
    \\        for i = 1, #raw do
    \\            candidates[i] = wrapMethod(cls, { raw[i] }, "$init")
    \\        end
    \\    end
    \\
    \\    local total = #candidates
    \\    local lastNonEmpty = candidates
    \\    local steps = {}
    \\    local failedStepIdx = nil
    \\
    \\    local function applyStep(label, valStr, matchFn, isWhere)
    \\        local nextList = {}
    \\        local errCount = 0
    \\        local firstErr = nil
    \\        for i = 1, #candidates do
    \\            local item = candidates[i]
    \\            if isWhere then
    \\                local ok, res = pcall(matchFn, item)
    \\                if not ok then
    \\                    errCount = errCount + 1
    \\                    if not firstErr then firstErr = tostring(res) end
    \\                elseif res then
    \\                    nextList[#nextList + 1] = item
    \\                end
    \\            else
    \\                if matchFn(item) then
    \\                    nextList[#nextList + 1] = item
    \\                end
    \\            end
    \\        end
    \\        local note = nil
    \\        if errCount > 0 then
    \\            note = string.format("[!] %d error(s): %s", errCount, firstErr)
    \\        end
    \\        local idx = #steps + 1
    \\        if #candidates > 0 and #nextList == 0 and not failedStepIdx then
    \\            lastNonEmpty = candidates
    \\            failedStepIdx = idx
    \\        end
    \\        steps[idx] = { label = label, val = valStr, count = #nextList, note = note }
    \\        candidates = nextList
    \\    end
    \\
    \\    if kind ~= "constructor" and filter.name ~= nil then
    \\        local pat = filter.name
    \\        applyStep("name", formatFilterVal(pat), function(item)
    \\            return matchString(item.name, pat)
    \\        end, false)
    \\    end
    \\    if kind ~= "constructor" and filter.isStatic ~= nil then
    \\        local wantStat = not not filter.isStatic
    \\        applyStep("isStatic", tostring(wantStat), function(item)
    \\            return item.isStatic == wantStat
    \\        end, false)
    \\    end
    \\    if filter.modifiers ~= nil then
    \\        local modKind = (kind == "field") and "field" or "exec"
    \\        local parsedMod = parseModifiers(filter.modifiers, modKind)
    \\        applyStep("modifiers", formatFilterVal(filter.modifiers), function(item)
    \\            return matchModifiers(item.modifiers, parsedMod)
    \\        end, false)
    \\    end
    \\    if kind == "method" and filter.returnType ~= nil then
    \\        local rtSpec = filter.returnType
    \\        applyStep("returnType", formatFilterVal(rtSpec), function(item)
    \\            return matchType(item.returnType, rtSpec)
    \\        end, false)
    \\    elseif kind == "field" and filter.type ~= nil then
    \\        local tySpec = filter.type
    \\        applyStep("type", formatFilterVal(tySpec), function(item)
    \\            return matchType(item.type, tySpec)
    \\        end, false)
    \\    end
    \\    if kind ~= "field" and filter.paramCount ~= nil then
    \\        local pcSpec = filter.paramCount
    \\        applyStep("paramCount", formatFilterVal(pcSpec), function(item)
    \\            return matchParamCount(item.paramCount, pcSpec)
    \\        end, false)
    \\    end
    \\    if kind ~= "field" and filter.params ~= nil then
    \\        local pSpec = filter.params
    \\        if type(pSpec) ~= "table" then
    \\            error("params filter must be a table of type names or wildcards ('*', '..')", 4)
    \\        end
    \\        applyStep("params", formatFilterVal(pSpec), function(item)
    \\            return matchParams(item.paramTypes, pSpec)
    \\        end, false)
    \\    end
    \\    if filter.annotations ~= nil then
    \\        local aSpec = filter.annotations
    \\        applyStep("annotations", formatFilterVal(aSpec), function(item)
    \\            return matchAnnotations(item._ref, aSpec)
    \\        end, false)
    \\    end
    \\    if filter.where ~= nil then
    \\        if type(filter.where) ~= "function" then
    \\            error("where filter must be a function(member)", 4)
    \\        end
    \\        applyStep("where", "<function>", filter.where, true)
    \\    end
    \\
    \\    if mode == "all" then
    \\        return candidates
    \\    end
    \\
    \\    local pickIdx
    \\    if filter.index ~= nil then
    \\        pickIdx = filter.index
    \\        if pickIdx < 0 then pickIdx = #candidates + pickIdx + 1 end
    \\    elseif filter.last == true then
    \\        pickIdx = #candidates
    \\    else
    \\        pickIdx = 1
    \\    end
    \\    if pickIdx >= 1 and pickIdx <= #candidates then
    \\        return candidates[pickIdx]
    \\    end
    \\    if mode == "try" or filter.optional == true then
    \\        return nil
    \\    end
    \\
    \\    local fnName = "Java.find" .. capitalize(kind)
    \\    local lines = {}
    \\    lines[#lines + 1] = string.format("[%s] No matching %s found on %s (scope=%s, total=%d)", fnName, kind, tostring(cls.name), scopeName, total)
    \\    if #steps > 0 then
    \\        lines[#lines + 1] = "  Filter breakdown:"
    \\        for i, st in ipairs(steps) do
    \\            local mark = (i == failedStepIdx) and " <-- narrowed to 0 here!" or ""
    \\            local noteStr = st.note and (" " .. st.note) or ""
    \\            lines[#lines + 1] = string.format("    - %s = %s -> %d matched%s%s", st.label, st.val, st.count, mark, noteStr)
    \\        end
    \\    end
    \\    if #candidates > 0 and filter.index ~= nil then
    \\        lines[#lines + 1] = string.format("    - index = %d -> out of range (matched %d)", filter.index, #candidates)
    \\        lastNonEmpty = candidates
    \\    end
    \\    if #lastNonEmpty > 0 then
    \\        local maxShow = math.min(#lastNonEmpty, 8)
    \\        lines[#lines + 1] = string.format("  Last non-empty candidates (showing %d of %d):", maxShow, #lastNonEmpty)
    \\        local ownerName = cls.name
    \\        for i = 1, maxShow do
    \\            local it = lastNonEmpty[i]
    \\            local decl = it.declaringClass
    \\            local suffix = ""
    \\            if decl and decl.name ~= ownerName then
    \\                suffix = " [in " .. tostring(decl.simpleName) .. "]"
    \\            end
    \\            lines[#lines + 1] = string.format("    %d. %s%s", i, it:signature(), suffix)
    \\        end
    \\    end
    \\    error(table.concat(lines, "\n"), 4)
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
    \\    if eventName == "onApplicationCreate" or eventName == "onPageCreate" or eventName == "onPageResume" or eventName == "onPageDestroy" then
    \\        param = rawParam ~= nil and wrapResult(rawParam) or nil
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
    \\    local projEnvs = rawget(_G, "__SPLYRA_PROJECT_ENVS")
    \\    if type(projEnvs) == "table" then
    \\        for _, p in ipairs(projEnvs) do
    \\            local pEnv = type(p) == "table" and p.env or nil
    \\            local pFn = type(pEnv) == "table" and rawget(pEnv, eventName) or nil
    \\            if type(pFn) == "function" then
    \\                local ok, err = xpcall(function() pFn(param) end, debug.traceback)
    \\                if not ok then
    \\                    Log.e("[" .. tostring(p.id or p.slot) .. "] " .. eventName .. " error:", err)
    \\                end
    \\            end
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
    \\        local mods = d[3] or 0
    \\        info = {
    \\            name = d[1],
    \\            type = d[2],
    \\            modifiers = mods,
    \\            isStatic = d[4] == true,
    \\            declaringClass = isJavaRef(d[5]) and wrapClass(d[5]) or nil,
    \\            isPublic = bit.band(mods, 0x0001) ~= 0,
    \\            isPrivate = bit.band(mods, 0x0002) ~= 0,
    \\            isProtected = bit.band(mods, 0x0004) ~= 0,
    \\            isFinal = bit.band(mods, 0x0010) ~= 0,
    \\            isVolatile = bit.band(mods, 0x0040) ~= 0,
    \\            isTransient = bit.band(mods, 0x0080) ~= 0,
    \\            isSynthetic = bit.band(mods, 0x1000) ~= 0,
    \\            isEnum = bit.band(mods, 0x4000) ~= 0,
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
    \\function FieldMT:annotations()
    \\    return shallowCopyList(getAnnotationsCached(self._ref))
    \\end
    \\
    \\function FieldMT:signature()
    \\    local modStr = formatModifiers(self.modifiers, "field")
    \\    local prefix = (#modStr > 0) and (modStr .. " ") or ""
    \\    return prefix .. jvmNameToCanonical(self.type) .. " " .. tostring(self.name)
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
    \\            local args = { n = n > 0 and (n - 1) or 0 }
    \\            for i = 2, n do args[i - 1] = select(i, ...) end
    \\            assert(firstArg ~= nil, "调用 Java 实例方法需要传入目标实例作为首参或直接用 instance." .. self._name .. "(...)")
    \\            return wrapResult(Java._invokeExact(execs[1], firstArg, args))
    \\        end
    \\        local args = { n = n }
    \\        for i = 1, n do args[i] = select(i, ...) end
    \\        return wrapResult(Java._invokeExact(execs[1], nil, args))
    \\    end
    \\
    \\    if owner and #execs > 0 then
    \\        local d = describeExecCached(execs[1])
    \\        if d.isConstructor then
    \\            local args = { n = n }
    \\            for i = 1, n do args[i] = select(i, ...) end
    \\            return wrapInstance(Java._newInstance(owner._ref, args))
    \\        elseif not d.isStatic then
    \\            local args = { n = n > 0 and (n - 1) or 0 }
    \\            for i = 2, n do args[i - 1] = select(i, ...) end
    \\            assert(firstArg ~= nil, "调用 Java 实例方法需要传入目标实例作为首参或直接用 instance." .. self._name .. "(...)")
    \\            return wrapResult(Java._invokeMethod(firstArg, owner._ref, self._name, args, false))
    \\        end
    \\        local args = { n = n }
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
    \\    local handle = setmetatable({
    \\        _ref = handleRef,
    \\        _cbRef = cbRef,
    \\        _state = state,
    \\        _unhooked = false,
    \\        _wrapOpts = function(o) return (makeHookCallback(o)) end,
    \\    }, HookHandleMT)
    \\    if type(Splyra) == "table" and type(Splyra._register) == "function" then
    \\        local d = describeExecCached(execRef)
    \\        local cname = d.declaringClass and d.declaringClass.simpleName or "?"
    \\        Splyra._register("java_hook", handle, tostring(cname) .. "." .. tostring(d.name or "?"))
    \\    end
    \\    return handle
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
    \\function MethodMT:callSuper(thisObj, ...)
    \\    local execRef = self:_singleExec()
    \\    local target = getRef(thisObj)
    \\    assert(target ~= nil, "method:callSuper(obj, ...) requires target instance")
    \\    local n = select("#", ...)
    \\    local args = { n = n }
    \\    for i = 1, n do args[i] = select(i, ...) end
    \\    return wrapResult(Java._callNonvirtualExact(execRef, target, args))
    \\end
    \\
    \\local function truncateTraceStr(s, maxLen)
    \\    s = s:gsub("\r", "\\r"):gsub("\n", "\\n")
    \\    if #s > maxLen then
    \\        return s:sub(1, maxLen) .. "..."
    \\    end
    \\    return s
    \\end
    \\
    \\local function formatTraceValue(v, maxLen)
    \\    if v == nil then return "nil" end
    \\    local t = type(v)
    \\    if t == "boolean" or t == "number" then return tostring(v) end
    \\    if t == "string" then return '"' .. truncateTraceStr(v, maxLen) .. '"' end
    \\    if t == "userdata" then
    \\        local kind, total, hex = Java._bytesPreview(v, 16)
    \\        if kind then
    \\            return truncateTraceStr(string.format("%s[%d]{%s}", kind, total, hex), maxLen)
    \\        end
    \\    end
    \\    local ok, str = pcall(tostring, v)
    \\    return truncateTraceStr(ok and tostring(str) or ("<" .. t .. ">"), maxLen)
    \\end
    \\
    \\function MethodMT:trace(opts)
    \\    opts = type(opts) == "table" and opts or {}
    \\    local showArgs = (opts.args ~= false)
    \\    local showRet = (opts.retval ~= false)
    \\    local showTiming = (opts.timing ~= false)
    \\    local showThread = (opts.thread ~= false)
    \\    local showBt = (opts.backtrace == true)
    \\    local btLimit = tonumber(opts.backtraceLimit) or 8
    \\    local doLog = (opts.log ~= false)
    \\    local tag = tostring(opts.tag or "[Trace]")
    \\    local maxLen = tonumber(opts.maxArgLen) or 120
    \\    local filterFn = type(opts.filter) == "function" and opts.filter or nil
    \\    local onEnterFn = type(opts.onEnter) == "function" and opts.onEnter or nil
    \\    local onLeaveFn = type(opts.onLeave) == "function" and opts.onLeave or nil
    \\
    \\    local d = describeExecCached(self._execs[1])
    \\    local clsName = (self._owner and self._owner.simpleName) or (d.declaringClass and d.declaringClass.simpleName) or "?"
    \\    local methodLabel = string.format("%s.%s", clsName, tostring(self._name or d.name or "?"))
    \\
    \\    local tracer = function(chain)
    \\        local sys = getSys()
    \\        local tid = sys.tid()
    \\        if traceFormattingByTid[tid] then
    \\            return chain:proceed()
    \\        end
    \\        if filterFn then
    \\            traceFormattingByTid[tid] = true
    \\            local fOk, fRes = pcall(filterFn, chain)
    \\            traceFormattingByTid[tid] = nil
    \\            if not fOk then
    \\                Log.e(tag .. " filter error:", tostring(fRes))
    \\            elseif not fRes then
    \\                return chain:proceed()
    \\            end
    \\        end
    \\
    \\        local depth = (traceDepthByTid[tid] or 0) + 1
    \\        traceDepthByTid[tid] = depth
    \\        local indent = string.rep("  ", math.min(depth - 1, 16))
    \\        local tidTag = showThread and string.format("[tid=%d] ", tid) or ""
    \\
    \\        if doLog then
    \\            traceFormattingByTid[tid] = true
    \\            local fmtOk, errMsg = pcall(function()
    \\                local argStr = ""
    \\                if showArgs then
    \\                    local parts = {}
    \\                    for i = 1, chain._argc do
    \\                        parts[i] = formatTraceValue(chain.args[i], maxLen)
    \\                    end
    \\                    argStr = table.concat(parts, ", ")
    \\                else
    \\                    argStr = chain._argc > 0 and string.format("<%d args>", chain._argc) or ""
    \\                end
    \\                local prefix = chain.this and (formatTraceValue(chain.this, 48) .. ".") or (clsName .. ".")
    \\                Log.i(string.format("%s %s%s-> %s%s(%s)", tag, tidTag, indent, prefix, tostring(self._name or "?"), argStr))
    \\                if showBt then
    \\                    local frames = Java._backtrace(nil)
    \\                    local nFrames = math.min(#frames, btLimit)
    \\                    for fi = 1, nFrames do
    \\                        Log.i(string.format("%s %s%s   at %s", tag, tidTag, indent, tostring(frames[fi])))
    \\                    end
    \\                end
    \\            end)
    \\            traceFormattingByTid[tid] = nil
    \\            if not fmtOk then
    \\                Log.e(tag .. " format enter error:", tostring(errMsg))
    \\            end
    \\        end
    \\
    \\        if onEnterFn then
    \\            onEnterFn(chain)
    \\        end
    \\
    \\        local t0 = showTiming and sys.timeUs() or 0
    \\        local ok, res = pcall(function() return chain:proceed() end)
    \\        local dtUs = showTiming and (sys.timeUs() - t0) or 0
    \\
    \\        if doLog then
    \\            traceFormattingByTid[tid] = true
    \\            local fmtOk, errMsg = pcall(function()
    \\                local timeStr = showTiming and string.format(" (%.3fms)", dtUs / 1000.0) or ""
    \\                if ok then
    \\                    local retStr = showRet and formatTraceValue(res, maxLen) or "<hidden>"
    \\                    Log.i(string.format("%s %s%s<- %s = %s%s", tag, tidTag, indent, methodLabel, retStr, timeStr))
    \\                else
    \\                    Log.w(string.format("%s %s%s!! %s THREW %s%s", tag, tidTag, indent, methodLabel, tostring(res), timeStr))
    \\                end
    \\            end)
    \\            traceFormattingByTid[tid] = nil
    \\            if not fmtOk then
    \\                Log.e(tag .. " format leave error:", tostring(errMsg))
    \\            end
    \\        end
    \\
    \\        if onLeaveFn then
    \\            onLeaveFn(chain, res, ok, dtUs)
    \\        end
    \\
    \\        if depth <= 1 then
    \\            traceDepthByTid[tid] = nil
    \\        else
    \\            traceDepthByTid[tid] = depth - 1
    \\        end
    \\
    \\        if not ok then
    \\            error(res, 0)
    \\        end
    \\        return res
    \\    end
    \\
    \\    return self:hookAll(tracer, opts)
    \\end
    \\
    \\function MethodMT:annotations()
    \\    local execs = rawget(self, "_execs")
    \\    local first = execs and execs[1]
    \\    if not first then return {} end
    \\    return shallowCopyList(getAnnotationsCached(first))
    \\end
    \\
    \\function MethodMT:signature()
    \\    local execs = rawget(self, "_execs")
    \\    local first = execs and execs[1]
    \\    if not first then return "<empty JavaMethod>" end
    \\    local d = describeExecCached(first)
    \\    local modStr = formatModifiers(d.modifiers, "exec")
    \\    local pList = {}
    \\    for i, pt in ipairs(d.paramTypes) do
    \\        pList[i] = jvmNameToCanonical(pt)
    \\    end
    \\    local prefix = (#modStr > 0) and (modStr .. " ") or ""
    \\    local core
    \\    if d.isConstructor then
    \\        local declName = d.declaringClass and d.declaringClass.simpleName or "$init"
    \\        core = prefix .. declName .. "(" .. table.concat(pList, ", ") .. ")"
    \\    else
    \\        local retCanon = jvmNameToCanonical(d.returnType)
    \\        core = prefix .. retCanon .. " " .. tostring(d.name) .. "(" .. table.concat(pList, ", ") .. ")"
    \\    end
    \\    if #execs > 1 then
    \\        core = core .. string.format(" (+%d overloads)", #execs - 1)
    \\    end
    \\    return core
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
    \\    local n = select("#", ...)
    \\    local args = { n = n }
    \\    for i = 1, n do args[i] = select(i, ...) end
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
    \\    return runMemberFind(self, "method", filter, "all")
    \\end
    \\
    \\function ClassMT:findMethods(filter)
    \\    return runMemberFind(self, "method", filter, "all")
    \\end
    \\
    \\function ClassMT:findMethod(filter)
    \\    return runMemberFind(self, "method", filter, "single")
    \\end
    \\
    \\function ClassMT:tryFindMethod(filter)
    \\    return runMemberFind(self, "method", filter, "try")
    \\end
    \\
    \\function ClassMT:fields(filter)
    \\    return runMemberFind(self, "field", filter, "all")
    \\end
    \\
    \\function ClassMT:findFields(filter)
    \\    return runMemberFind(self, "field", filter, "all")
    \\end
    \\
    \\function ClassMT:findField(filter)
    \\    return runMemberFind(self, "field", filter, "single")
    \\end
    \\
    \\function ClassMT:tryFindField(filter)
    \\    return runMemberFind(self, "field", filter, "try")
    \\end
    \\
    \\function ClassMT:findConstructors(filter)
    \\    return runMemberFind(self, "constructor", filter, "all")
    \\end
    \\
    \\function ClassMT:findConstructor(filter)
    \\    return runMemberFind(self, "constructor", filter, "single")
    \\end
    \\
    \\function ClassMT:tryFindConstructor(filter)
    \\    return runMemberFind(self, "constructor", filter, "try")
    \\end
    \\
    \\function ClassMT:superChain()
    \\    local raw = Java._getSuperChain(self._ref)
    \\    local out = {}
    \\    for i = 1, #raw do
    \\        out[i] = wrapClass(raw[i])
    \\    end
    \\    return out
    \\end
    \\
    \\function ClassMT:interfaces()
    \\    local raw = Java._getInterfaces(self._ref)
    \\    local out = {}
    \\    for i = 1, #raw do
    \\        out[i] = wrapClass(raw[i])
    \\    end
    \\    return out
    \\end
    \\
    \\function ClassMT:annotations()
    \\    return shallowCopyList(getAnnotationsCached(self._ref))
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
    \\function ClassMT:trace(opts_or_filter)
    \\    local opts = type(opts_or_filter) == "string" and { filter = opts_or_filter } or (type(opts_or_filter) == "table" and opts_or_filter or {})
    \\    local nameFilter = opts.filter
    \\    local includeNoise = (opts.includeNoise == true)
    \\    local includeSynthetic = (opts.includeSynthetic == true)
    \\    local includeCtors = (opts.includeConstructors == true)
    \\    local scopeSpec = opts.scope or "declared"
    \\    local excludeSet = {}
    \\    if not includeNoise then
    \\        for k, v in pairs(DEFAULT_TRACE_EXCLUDE) do excludeSet[k] = v end
    \\    end
    \\    if type(opts.exclude) == "table" then
    \\        for k, v in pairs(opts.exclude) do
    \\            if type(k) == "number" then
    \\                excludeSet[tostring(v)] = true
    \\            elseif v then
    \\                excludeSet[tostring(k)] = true
    \\            end
    \\        end
    \\    end
    \\
    \\    local findOpts = {}
    \\    if scopeSpec == "super" or scopeSpec == "superclass" or scopeSpec == true then
    \\        findOpts.superclass = true
    \\    elseif scopeSpec == "all" or scopeSpec == "interfaces" then
    \\        findOpts.superclass = "interfaces"
    \\    end
    \\
    \\    local candidates = self:methods(findOpts)
    \\    if includeCtors then
    \\        for _, ctor in ipairs(self:findConstructors()) do
    \\            candidates[#candidates + 1] = ctor
    \\        end
    \\    end
    \\
    \\    local handles = {}
    \\    for _, m in ipairs(candidates) do
    \\        local mname = tostring(m._name or "")
    \\        local skip = excludeSet[mname] or m.isAbstract or (not includeSynthetic and (m.isSynthetic or m.isBridge))
    \\        if not skip and nameFilter ~= nil then
    \\            if type(nameFilter) == "string" then
    \\                if not mname:lower():find(nameFilter:lower(), 1, true) then skip = true end
    \\            elseif type(nameFilter) == "function" then
    \\                if not nameFilter(m) then skip = true end
    \\            end
    \\        end
    \\        if not skip then
    \\            local ok, h = pcall(function() return m:trace(opts) end)
    \\            if ok and h then
    \\                handles[#handles + 1] = h
    \\            elseif not ok and opts.quiet ~= true then
    \\                Log.w("[Trace] skip " .. tostring(self.simpleName) .. "." .. mname .. ": " .. tostring(h))
    \\            end
    \\        end
    \\    end
    \\    local multi = makeMultiHookHandle(handles)
    \\    multi.count = #handles
    \\    return multi
    \\end
    \\
    \\function ClassMT:inspect(opts)
    \\    return Java.inspect(self, opts)
    \\end
    \\
    \\function ClassMT:choose(opts_or_limit)
    \\    return Java.choose(self, opts_or_limit)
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
    \\            local args = { n = n }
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
    \\        Java._invokeMethod(selfRef, clsRef, setter, { v, n = 1 }, false)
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
    \\function Java.loadDex(dexPath, optDirOrOpts)
    \\    if type(optDirOrOpts) == "table" then
    \\        return wrapInstance(Java._loadDexExt(dexPath, optDirOrOpts.optDir, optDirOrOpts.nativeLibDir, getRef(optDirOrOpts.parent)))
    \\    end
    \\    return wrapInstance(Java._loadDex(dexPath, optDirOrOpts))
    \\end
    \\
    \\function Java.loadDexBytes(dexBytes, parent)
    \\    return wrapInstance(Java._loadDexBytes(dexBytes, getRef(parent)))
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
    \\    local args = { n = n }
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
    \\function Java.callSuper(obj, superClsOrName, methodName, ...)
    \\    local target = getRef(obj)
    \\    assert(target ~= nil, "Java.callSuper(obj, superClsOrName, methodName, ...) requires target instance")
    \\    local superRef = nil
    \\    if type(superClsOrName) == "string" then
    \\        superRef = Java.use(superClsOrName)._ref
    \\    elseif superClsOrName ~= nil then
    \\        superRef = getRef(superClsOrName)
    \\    end
    \\    local n = select("#", ...)
    \\    local args = { n = n }
    \\    for i = 1, n do args[i] = select(i, ...) end
    \\    return wrapResult(Java._callSuper(target, superRef, tostring(methodName), args))
    \\end
    \\
    \\function Java.inspect(target, opts)
    \\    assert(target ~= nil, "Java.inspect(target, [opts]) requires a JavaInstance, JavaClass, or class name")
    \\    opts = type(opts) == "table" and opts or {}
    \\    local maxFields = tonumber(opts.maxFields) or 32
    \\    local maxMethods = tonumber(opts.maxMethods) or 40
    \\    local includeInherited = (opts.includeInherited == true)
    \\    local showValues = (opts.showValues ~= false)
    \\
    \\    local clsObj, instObj
    \\    if type(target) == "string" then
    \\        clsObj = Java.use(target)
    \\    elseif isWrapper(target, ClassMT) then
    \\        clsObj = target
    \\    else
    \\        instObj = target
    \\        clsObj = Java.classOf(target)
    \\    end
    \\
    \\    local superNames = {}
    \\    for i, sc in ipairs(clsObj:superChain()) do
    \\        superNames[i] = sc.name
    \\    end
    \\    local ifaceNames = {}
    \\    for i, ic in ipairs(clsObj:interfaces()) do
    \\        ifaceNames[i] = ic.name
    \\    end
    \\    local annots = clsObj:annotations()
    \\
    \\    local scopeFilter = includeInherited and { superclass = true } or {}
    \\    local allFields = clsObj:fields(scopeFilter)
    \\    local allMethods = clsObj:methods(scopeFilter)
    \\    local ctors = clsObj:findConstructors()
    \\
    \\    local fieldsOut = {}
    \\    local fCap = (maxFields > 0) and math.min(#allFields, maxFields) or #allFields
    \\    for i = 1, fCap do
    \\        local f = allFields[i]
    \\        local entry = {
    \\            name = f.name,
    \\            type = jvmNameToCanonical(f.type),
    \\            modifiers = f.modifiers,
    \\            isStatic = f.isStatic,
    \\            signature = f:signature(),
    \\        }
    \\        if showValues and (f.isStatic or instObj ~= nil) then
    \\            local ok, v = pcall(function() return f:get(f.isStatic and nil or instObj) end)
    \\            entry.valuePreview = ok and formatTraceValue(v, 96) or ("<err: " .. tostring(v) .. ">")
    \\        end
    \\        fieldsOut[i] = entry
    \\    end
    \\
    \\    local methodsOut = {}
    \\    local mCap = (maxMethods > 0) and math.min(#allMethods, maxMethods) or #allMethods
    \\    for i = 1, mCap do
    \\        methodsOut[i] = allMethods[i]:signature()
    \\    end
    \\
    \\    if opts.raw == true then
    \\        return {
    \\            className = clsObj.name,
    \\            isInstance = instObj ~= nil,
    \\            instanceString = instObj and formatTraceValue(instObj, 120) or nil,
    \\            superChain = superNames,
    \\            interfaces = ifaceNames,
    \\            annotations = annots,
    \\            fieldCount = #allFields,
    \\            methodCount = #allMethods,
    \\            constructorCount = #ctors,
    \\            fields = fieldsOut,
    \\            methods = methodsOut,
    \\            truncated = (#allFields > fCap) or (#allMethods > mCap),
    \\        }
    \\    end
    \\
    \\    local lines = {}
    \\    if instObj then
    \\        lines[#lines + 1] = string.format("=== JavaInstance<%s> : %s ===", tostring(clsObj.name), formatTraceValue(instObj, 120))
    \\    else
    \\        lines[#lines + 1] = string.format("=== JavaClass<%s> ===", tostring(clsObj.name))
    \\    end
    \\    if #superNames > 0 then
    \\        lines[#lines + 1] = "Extends: " .. table.concat(superNames, " -> ")
    \\    end
    \\    if #ifaceNames > 0 then
    \\        lines[#lines + 1] = "Implements: " .. table.concat(ifaceNames, ", ")
    \\    end
    \\    if #annots > 0 then
    \\        lines[#lines + 1] = "Annotations: @" .. table.concat(annots, ", @")
    \\    end
    \\    lines[#lines + 1] = string.format("Constructors (%d):", #ctors)
    \\    for i = 1, math.min(#ctors, 12) do
    \\        lines[#lines + 1] = "  " .. ctors[i]:signature()
    \\    end
    \\    lines[#lines + 1] = string.format("Fields (%d%s):", #allFields, (#allFields > fCap) and string.format(", showing %d", fCap) or "")
    \\    for i = 1, #fieldsOut do
    \\        local f = fieldsOut[i]
    \\        if f.valuePreview ~= nil then
    \\            lines[#lines + 1] = string.format("  %s = %s", f.signature, f.valuePreview)
    \\        else
    \\            lines[#lines + 1] = "  " .. f.signature
    \\        end
    \\    end
    \\    lines[#lines + 1] = string.format("Methods (%d%s):", #allMethods, (#allMethods > mCap) and string.format(", showing %d", mCap) or "")
    \\    for i = 1, #methodsOut do
    \\        lines[#lines + 1] = "  " .. methodsOut[i]
    \\    end
    \\    local text = table.concat(lines, "\n")
    \\    if opts.print == true then Log.i(text) end
    \\    return text
    \\end
    \\
    \\function Java.dumpViewTree(target_or_opts, maybe_opts)
    \\    local target = nil
    \\    local opts = {}
    \\    if type(target_or_opts) == "table" and maybe_opts == nil then
    \\        opts = target_or_opts
    \\    else
    \\        target = target_or_opts
    \\        if type(maybe_opts) == "table" then opts = maybe_opts end
    \\    end
    \\    local targetRef = target ~= nil and getRef(target) or nil
    \\    local maxDepth = tonumber(opts.maxDepth) or 0
    \\    local visibleOnly = (opts.visibleOnly == true)
    \\    local allWindows = (opts.allWindows == true)
    \\    local fullNames = (opts.fullNames == true)
    \\    local filter = opts.filter and tostring(opts.filter) or nil
    \\    local res = Java._dumpViewTree(targetRef, maxDepth, visibleOnly, allWindows, fullNames, filter)
    \\    if opts.print == true then Log.i(res) end
    \\    return res
    \\end
    \\
    \\function Java.enumerateClassLoaders()
    \\    local raw = Java._enumerateClassLoaders() or {}
    \\    local out = {}
    \\    for i = 1, #raw do
    \\        out[i] = wrapInstance(raw[i])
    \\    end
    \\    return out
    \\end
    \\
    \\function Java.tryUseAny(className, opts)
    \\    local name = tostring(className)
    \\    local fast = Java.tryUse(name)
    \\    if fast then
    \\        return fast, Java.classLoader()
    \\    end
    \\    opts = type(opts) == "table" and opts or {}
    \\    local loaders = Java.enumerateClassLoaders()
    \\    for _, loader in ipairs(loaders) do
    \\        local cls = Java.tryUse(name, loader)
    \\        if cls then
    \\            if opts.setDefault == true then
    \\                Java.setClassLoader(loader)
    \\            end
    \\            return cls, loader
    \\        end
    \\    end
    \\    return nil, nil
    \\end
    \\
    \\function Java.useAny(className, opts)
    \\    local name = tostring(className)
    \\    local fast = Java.tryUse(name)
    \\    if fast then
    \\        return fast, Java.classLoader()
    \\    end
    \\    opts = type(opts) == "table" and opts or {}
    \\    local loaders = Java.enumerateClassLoaders()
    \\    for _, loader in ipairs(loaders) do
    \\        local cls = Java.tryUse(name, loader)
    \\        if cls then
    \\            if opts.setDefault == true then
    \\                Java.setClassLoader(loader)
    \\            end
    \\            return cls, loader
    \\        end
    \\    end
    \\    error(string.format("Java.useAny: class '%s' not found across %d ClassLoader(s)", name, #loaders), 2)
    \\end
    \\
    \\function Java.choose(cls_or_name, opts_or_limit)
    \\    local cls
    \\    if type(cls_or_name) == "string" then
    \\        cls = Java.tryUseAny(cls_or_name) or Java.use(cls_or_name)
    \\    else
    \\        cls = cls_or_name
    \\    end
    \\    assert(isWrapper(cls, ClassMT), "Java.choose(clsOrName, [opts]) requires a JavaClass or class name")
    \\    local opts = type(opts_or_limit) == "table" and opts_or_limit or {}
    \\    local limit = type(opts_or_limit) == "number" and opts_or_limit or (tonumber(opts.limit) or 64)
    \\    local subclasses = (opts.subclasses ~= false)
    \\    local onMatch = type(opts.onMatch) == "function" and opts.onMatch or nil
    \\    local onComplete = type(opts.onComplete) == "function" and opts.onComplete or nil
    \\
    \\    local rawRefs, err = Java._choose(cls._ref, limit, subclasses)
    \\    if not rawRefs then
    \\        error("[Java.choose] " .. tostring(err), 2)
    \\    end
    \\    local list = {}
    \\    for i = 1, #rawRefs do
    \\        local inst = wrapInstance(rawRefs[i])
    \\        list[i] = inst
    \\        if onMatch then
    \\            local ret = onMatch(inst)
    \\            if ret == "stop" or ret == false then break end
    \\        end
    \\    end
    \\    if onComplete then onComplete(list) end
    \\    return list
    \\end
    \\
    \\function Java.trackInstances(cls_or_name, opts)
    \\    local cls
    \\    if type(cls_or_name) == "string" then
    \\        cls = Java.tryUseAny(cls_or_name) or Java.use(cls_or_name)
    \\    else
    \\        cls = cls_or_name
    \\    end
    \\    assert(isWrapper(cls, ClassMT), "Java.trackInstances(clsOrName, [opts]) requires a JavaClass or class name")
    \\    opts = type(opts) == "table" and opts or {}
    \\    local maxCap = tonumber(opts.max) or 256
    \\    local WeakRefCls = Java.use("java.lang.ref.WeakReference")
    \\    local weakList = {}
    \\    local unhooked = false
    \\
    \\    local function pruneAndCollect()
    \\        local live, kept = {}, {}
    \\        for i = 1, #weakList do
    \\            local wr = weakList[i]
    \\            local ok, obj = pcall(function() return wr.get() end)
    \\            if ok and obj ~= nil then
    \\                kept[#kept + 1] = wr
    \\                live[#live + 1] = obj
    \\            end
    \\        end
    \\        weakList = kept
    \\        return live
    \\    end
    \\
    \\    local ctors = cls:constructors()
    \\    local hookHandle = ctors:hookAll({
    \\        after = function(param)
    \\            local obj = param.this
    \\            if obj == nil then return end
    \\            local ok, wr = pcall(function() return WeakRefCls(obj) end)
    \\            if ok and wr then
    \\                weakList[#weakList + 1] = wr
    \\                if #weakList > maxCap then
    \\                    pruneAndCollect()
    \\                    while #weakList > maxCap do table.remove(weakList, 1) end
    \\                end
    \\            end
    \\        end,
    \\    })
    \\
    \\    local tracker = {}
    \\    function tracker:list() return pruneAndCollect() end
    \\    function tracker:count() return #pruneAndCollect() end
    \\    function tracker:clear() weakList = {} end
    \\    function tracker:isEnabled() return (not unhooked) and hookHandle:isEnabled() end
    \\    function tracker:isUnhooked() return unhooked or hookHandle:isUnhooked() end
    \\    function tracker:enable(v)
    \\        if unhooked then return false end
    \\        return hookHandle:enable(v)
    \\    end
    \\    function tracker:unhook()
    \\        if unhooked then return false end
    \\        unhooked = true
    \\        weakList = {}
    \\        return hookHandle:unhook()
    \\    end
    \\    tracker.stop = tracker.unhook
    \\    return tracker
    \\end
    \\
    \\function Java.toBytes(obj, offset, len)
    \\        if obj == nil then return nil end
    \\        return Java._toBytes(obj, offset, len)
    \\    end
    \\
    \\    function Java.fromBytes(data)
    \\        if data == nil then return nil end
    \\        return wrapInstance(Java._fromBytes(data))
    \\    end
    \\    Java.bytes = Java.fromBytes
    \\
    \\    function Java.array(typeName, len_or_tbl)
    \\        local tn = tostring(typeName)
    \\        if type(len_or_tbl) == "string" and (tn == "byte" or tn == "B") then
    \\            return Java.fromBytes(len_or_tbl)
    \\        end
    \\        if type(len_or_tbl) == "table" then
    \\            return wrapInstance(Java._newArray(tn, #len_or_tbl, len_or_tbl))
    \\        end
    \\        return wrapInstance(Java._newArray(tn, tonumber(len_or_tbl) or 0, nil))
    \\    end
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
    \\function Java._wrapClass(clsObj)
    \\    if clsObj == nil then return nil end
    \\    if isWrapper(clsObj, ClassMT) then return clsObj end
    \\    local ref = getRef(clsObj)
    \\    if not ref then return nil end
    \\    return wrapClass(ref)
    \\end
    \\
    \\function Java._wrapExecutable(execObj)
    \\    if execObj == nil then return nil end
    \\    if isWrapper(execObj, MethodMT) then return execObj end
    \\    local ref = getRef(execObj)
    \\    if not ref then return nil end
    \\    local d = describeExecCached(ref)
    \\    return wrapMethod(d.declaringClass, { ref }, d.name)
    \\end
    \\
    \\function Java._wrapField(fieldObj)
    \\    if fieldObj == nil then return nil end
    \\    if isWrapper(fieldObj, FieldMT) then return fieldObj end
    \\    local ref = getRef(fieldObj)
    \\    if not ref then return nil end
    \\    return wrapField(ref)
    \\end
    \\
    \\setmetatable(Java, {
    \\    __index = function(t, k)
    \\        if k == "dex" then
    \\            local Dex = require("Dex")
    \\            rawset(t, "dex", Dex)
    \\            return Dex
    \\        end
    \\        return nil
    \\    end,
    \\})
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
        .{ .name = "_loadDexExt", .func = l_load_dex_ext },
        .{ .name = "_loadDexBytes", .func = l_load_dex_bytes },
        .{ .name = "_toBytes", .func = l_raw_to_bytes },
        .{ .name = "_fromBytes", .func = l_raw_from_bytes },
        .{ .name = "_bytesPreview", .func = l_raw_bytes_preview },
        .{ .name = "_application", .func = l_raw_application },
        .{ .name = "_topActivity", .func = l_raw_top_activity },
        .{ .name = "_findClass", .func = l_raw_find_class },
        .{ .name = "_hasMethod", .func = l_raw_has_method },
        .{ .name = "_findField", .func = l_raw_find_field },
        .{ .name = "_findNestedClass", .func = l_raw_find_nested_class },
        .{ .name = "_getMethods", .func = l_raw_get_methods },
        .{ .name = "_getCtors", .func = l_raw_get_ctors },
        .{ .name = "_getFields", .func = l_raw_get_fields },
        .{ .name = "_getMethodsInScope", .func = l_raw_get_methods_in_scope },
        .{ .name = "_getFieldsInScope", .func = l_raw_get_fields_in_scope },
        .{ .name = "_getSuperChain", .func = l_raw_get_super_chain },
        .{ .name = "_getInterfaces", .func = l_raw_get_interfaces },
        .{ .name = "_getAnnotations", .func = l_raw_get_annotations },
        .{ .name = "_regexMatches", .func = l_raw_regex_matches },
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
        .{ .name = "_callSuper", .func = l_raw_call_super },
        .{ .name = "_callNonvirtualExact", .func = l_raw_call_nonvirtual_exact },
        .{ .name = "_dumpViewTree", .func = l_raw_dump_view_tree },
        .{ .name = "_choose", .func = l_raw_choose },
        .{ .name = "_enumerateClassLoaders", .func = l_raw_enum_classloaders },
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
    helpers.registerExternalBytesExtractor(&extractJavaBytesForHelpers);
    helpers.preloadModule(L, "Java", luaopen_java);
}
