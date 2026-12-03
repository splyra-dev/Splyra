//! ART JVMTI 按需挂载与堆对象枚举（用于 Java.choose / Java.enumerateClassLoaders）
//!
//! 策略：
//! 1. 先检查 JavaVM->GetEnv 是否已存在 JVMTI 1.2 环境；
//! 2. 若未加载 libopenjdkjvmti.so，则定位 libart.so 中的 `art::Runtime::instance_` 与
//!    `art::Runtime::EnsurePluginLoaded`（支持从 .dynsym 与磁盘 ELF .symtab / .gnu_debugdata XZ 段解析），
//!    懒加载 `libopenjdkjvmti.so`；
//! 3. 启用 `can_tag_objects` 后串行执行 `IterateThroughHeap` + `GetObjectsWithTags` 收集强全局引用，
//!    任何步骤不兼容或失败均安全返回 `error.JvmtiUnavailable` 而不崩溃宿主进程。
const std = @import("std");
const elf = std.elf;
const jni = @import("../head/jni.zig");
const log = @import("../libs/log.zig");
const sync = @import("../core/sync.zig");
const memory = @import("../memory/mod.zig");

const TAG: [*:0]const u8 = "Splyra";

pub const JVMTI_VERSION_1_2: jni.jint = 0x30010200;
pub const ART_JVMTI_VERSION: jni.jint = 0x70010200;
pub const JVMTI_ERROR_NONE: c_int = 0;
pub const JVMTI_VISIT_OBJECTS: jni.jint = 0x100;
pub const JVMTI_VISIT_ABORT: jni.jint = 0x8000;
pub const JVMTI_HEAP_FILTER_CLASS_UNTAGGED: jni.jint = 0x20;

pub const JvmtiError = error{
    JvmtiUnavailable,
    OutOfMemory,
};

pub const JvmtiCapabilities = extern struct {
    bits: [16]u8 = @splat(0),

    pub fn setTagObjects(self: *JvmtiCapabilities) void {
        self.bits[0] |= 0x01;
    }

    pub fn canTagObjects(self: *const JvmtiCapabilities) bool {
        return (self.bits[0] & 0x01) != 0;
    }
};

pub const JvmtiHeapIterationCallback = *const fn (
    class_tag: jni.jlong,
    size: jni.jlong,
    tag_ptr: *jni.jlong,
    length: jni.jint,
    user_data: ?*anyopaque,
) callconv(.c) jni.jint;

pub const JvmtiHeapCallbacks = extern struct {
    heap_iteration_callback: ?JvmtiHeapIterationCallback = null,
    heap_reference_callback: ?*anyopaque = null,
    primitive_field_callback: ?*anyopaque = null,
    array_primitive_value_callback: ?*anyopaque = null,
    string_primitive_value_callback: ?*anyopaque = null,
    reserved5: ?*anyopaque = null,
    reserved6: ?*anyopaque = null,
    reserved7: ?*anyopaque = null,
    reserved8: ?*anyopaque = null,
    reserved9: ?*anyopaque = null,
    reserved10: ?*anyopaque = null,
    reserved11: ?*anyopaque = null,
    reserved12: ?*anyopaque = null,
    reserved13: ?*anyopaque = null,
    reserved14: ?*anyopaque = null,
    reserved15: ?*anyopaque = null,
};

/// jvmtiInterface_1_ 函数指针表（索引已按 JDK jvmti.h 156 槽位严格对齐）
pub const JvmtiInterface = [156]?*anyopaque;
pub const JvmtiEnv = [*c]const JvmtiInterface;

const SLOT_DEALLOCATE: usize = 46;
const SLOT_GET_LOADED_CLASSES: usize = 77;
const SLOT_SET_TAG: usize = 106;
const SLOT_GET_OBJECTS_WITH_TAGS: usize = 113;
const SLOT_ITERATE_THROUGH_HEAP: usize = 115;
const SLOT_GET_POTENTIAL_CAPABILITIES: usize = 139;
const SLOT_ADD_CAPABILITIES: usize = 141;

const FnDeallocate = *const fn (*JvmtiEnv, ?*anyopaque) callconv(.c) c_int;
const FnGetLoadedClasses = *const fn (*JvmtiEnv, *jni.jint, *[*c]jni.jclass) callconv(.c) c_int;
const FnSetTag = *const fn (*JvmtiEnv, jni.jobject, jni.jlong) callconv(.c) c_int;
const FnGetObjectsWithTags = *const fn (
    *JvmtiEnv,
    jni.jint,
    [*c]const jni.jlong,
    *jni.jint,
    *[*c]jni.jobject,
    [*c][*c]jni.jlong,
) callconv(.c) c_int;
const FnIterateThroughHeap = *const fn (
    *JvmtiEnv,
    jni.jint,
    jni.jclass,
    *const JvmtiHeapCallbacks,
    ?*const anyopaque,
) callconv(.c) c_int;
const FnGetPotentialCaps = *const fn (*JvmtiEnv, *JvmtiCapabilities) callconv(.c) c_int;
const FnAddCaps = *const fn (*JvmtiEnv, *const JvmtiCapabilities) callconv(.c) c_int;

var g_init_lock: sync.RecursiveMutex = .{};
var g_walk_lock: sync.RecursiveMutex = .{};
var g_jvmti_env: ?*JvmtiEnv = null;
var g_init_attempted: bool = false;
var g_next_tag: std.atomic.Value(u32) = .init(0x5350_0001);

fn slotFn(comptime FnT: type, jvmti: *JvmtiEnv, idx: usize) ?FnT {
    const raw = jvmti.*.*[idx] orelse return null;
    return @ptrCast(@alignCast(raw));
}

// ==================== 直接系统调用读取磁盘 ELF / .gnu_debugdata (XZ) ====================

fn preadExact(fd: i32, buf: []u8, offset: u64) bool {
    var done: usize = 0;
    while (done < buf.len) {
        const off: std.os.linux.off_t = @intCast(offset + done);
        const rc = std.os.linux.pread(fd, buf[done..].ptr, buf.len - done, off);
        const err = std.os.linux.errno(rc);
        if (err == .SUCCESS) {
            if (rc == 0) return false;
            done += rc;
        } else if (err == .INTR) {
            continue;
        } else {
            return false;
        }
    }
    return true;
}

fn cstrAt(table: []const u8, off: usize) []const u8 {
    if (off >= table.len) return "";
    const tail = table[off..];
    const nul = std.mem.indexOfScalar(u8, tail, 0) orelse tail.len;
    return tail[0..nul];
}

fn matchSymName(name: []const u8, exact_name: []const u8, substr_fallback: ?[]const u8) enum { none, exact, partial } {
    if (std.mem.eql(u8, name, exact_name)) return .exact;
    if (substr_fallback) |sub| {
        if (sub.len > 0 and std.mem.indexOf(u8, name, sub) != null) return .partial;
    }
    return .none;
}

/// 在完整内存 ELF 镜像（例如解压后的 .gnu_debugdata）中扫描 .symtab 符号虚拟地址
pub fn findSymbolInElfBytes(elf_bytes: []const u8, exact_name: []const u8, substr_fallback: ?[]const u8) ?usize {
    const Ehdr = elf.ElfN.Ehdr;
    const Shdr = elf.ElfN.Shdr;
    const Sym = elf.ElfN.Sym;

    if (elf_bytes.len < @sizeOf(Ehdr)) return null;
    var ehdr: Ehdr = undefined;
    @memcpy(std.mem.asBytes(&ehdr), elf_bytes[0..@sizeOf(Ehdr)]);
    if (!std.mem.eql(u8, &ehdr.ident.magic, elf.MAGIC)) return null;
    if (ehdr.shoff == 0 or ehdr.shnum == 0 or ehdr.shentsize < @sizeOf(Shdr)) return null;

    const sh_table_end = ehdr.shoff + @as(u64, ehdr.shnum) * @as(u64, ehdr.shentsize);
    if (sh_table_end > elf_bytes.len) return null;

    var partial_hit: ?usize = null;
    for (0..ehdr.shnum) |i| {
        const off: usize = @intCast(ehdr.shoff + @as(u64, i) * @as(u64, ehdr.shentsize));
        var sh: Shdr = undefined;
        @memcpy(std.mem.asBytes(&sh), elf_bytes[off .. off + @sizeOf(Shdr)]);
        if (sh.type != .SYMTAB and sh.type != .DYNSYM) continue;
        if (sh.size == 0 or sh.entsize < @sizeOf(Sym)) continue;
        if (sh.link >= ehdr.shnum) continue;

        const str_off: usize = @intCast(ehdr.shoff + @as(u64, sh.link) * @as(u64, ehdr.shentsize));
        var str_sh: Shdr = undefined;
        @memcpy(std.mem.asBytes(&str_sh), elf_bytes[str_off .. str_off + @sizeOf(Shdr)]);

        const sym_start: usize = @intCast(sh.offset);
        const sym_end: usize = @intCast(sh.offset + sh.size);
        const str_start: usize = @intCast(str_sh.offset);
        const str_end: usize = @intCast(str_sh.offset + str_sh.size);
        if (sym_end > elf_bytes.len or str_end > elf_bytes.len) continue;

        const strtab = elf_bytes[str_start..str_end];
        const count: usize = @intCast(sh.size / sh.entsize);
        const step: usize = @intCast(sh.entsize);
        for (0..count) |si| {
            const soff = sym_start + si * step;
            var sym: Sym = undefined;
            @memcpy(std.mem.asBytes(&sym), elf_bytes[soff .. soff + @sizeOf(Sym)]);
            if (sym.value == 0 or sym.name == 0) continue;
            const sname = cstrAt(strtab, sym.name);
            switch (matchSymName(sname, exact_name, substr_fallback)) {
                .exact => return @intCast(sym.value),
                .partial => if (partial_hit == null) {
                    partial_hit = @intCast(sym.value);
                },
                .none => {},
            }
        }
    }
    return partial_hit;
}

fn findDiskSymbol(mod: memory.elf.ElfModule, exact_name: []const u8, substr_fallback: ?[]const u8) ?usize {
    const Ehdr = elf.ElfN.Ehdr;
    const Shdr = elf.ElfN.Shdr;
    const Sym = elf.ElfN.Sym;

    const mod_path = mod.name();
    if (mod_path.len == 0 or mod_path.len >= 512) return null;

    var path_z: [512:0]u8 = @splat(0);
    @memcpy(path_z[0..mod_path.len], mod_path);

    const open_rc = std.os.linux.openat(
        std.os.linux.AT.FDCWD,
        @ptrCast(&path_z),
        .{ .ACCMODE = .RDONLY, .CLOEXEC = true },
        0,
    );
    if (std.os.linux.errno(open_rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(open_rc);
    defer _ = std.os.linux.close(fd);

    var ehdr: Ehdr = undefined;
    if (!preadExact(fd, std.mem.asBytes(&ehdr), 0)) return null;
    if (!std.mem.eql(u8, &ehdr.ident.magic, elf.MAGIC)) return null;
    if (ehdr.shoff == 0 or ehdr.shnum == 0 or ehdr.shentsize < @sizeOf(Shdr)) return null;

    const alloc = std.heap.page_allocator;
    const sh_table_bytes = @as(usize, ehdr.shnum) * @as(usize, ehdr.shentsize);
    if (sh_table_bytes > 2 * 1024 * 1024) return null;
    const sh_raw = alloc.alloc(u8, sh_table_bytes) catch return null;
    defer alloc.free(sh_raw);
    if (!preadExact(fd, sh_raw, ehdr.shoff)) return null;

    const readSh = struct {
        fn get(raw: []const u8, shentsize: u16, idx: usize) Shdr {
            const off = idx * @as(usize, shentsize);
            var sh: Shdr = undefined;
            @memcpy(std.mem.asBytes(&sh), raw[off .. off + @sizeOf(Shdr)]);
            return sh;
        }
    }.get;

    // 1. 若磁盘文件未 strip，优先直读 SHT_SYMTAB
    for (0..ehdr.shnum) |i| {
        const sh = readSh(sh_raw, ehdr.shentsize, i);
        if (sh.type != .SYMTAB or sh.size == 0 or sh.entsize < @sizeOf(Sym)) continue;
        if (sh.link >= ehdr.shnum or sh.size > 32 * 1024 * 1024) continue;
        const str_sh = readSh(sh_raw, ehdr.shentsize, sh.link);
        if (str_sh.size == 0 or str_sh.size > 32 * 1024 * 1024) continue;

        const sym_buf = alloc.alloc(u8, @intCast(sh.size)) catch continue;
        defer alloc.free(sym_buf);
        const str_buf = alloc.alloc(u8, @intCast(str_sh.size)) catch continue;
        defer alloc.free(str_buf);
        if (!preadExact(fd, sym_buf, sh.offset) or !preadExact(fd, str_buf, str_sh.offset)) continue;

        var partial_hit: ?usize = null;
        const count: usize = @intCast(sh.size / sh.entsize);
        const step: usize = @intCast(sh.entsize);
        for (0..count) |si| {
            var sym: Sym = undefined;
            @memcpy(std.mem.asBytes(&sym), sym_buf[si * step .. si * step + @sizeOf(Sym)]);
            if (sym.value == 0 or sym.name == 0) continue;
            const sname = cstrAt(str_buf, sym.name);
            switch (matchSymName(sname, exact_name, substr_fallback)) {
                .exact => return mod.load_bias +% @as(usize, @intCast(sym.value)),
                .partial => if (partial_hit == null) {
                    partial_hit = mod.load_bias +% @as(usize, @intCast(sym.value));
                },
                .none => {},
            }
        }
        if (partial_hit) |hit| return hit;
    }

    // 2. Android APEX libart.so 默认将精简符号表压缩存放在 .gnu_debugdata (XZ) 中
    if (ehdr.shstrndx >= ehdr.shnum) return null;
    const shstr_sh = readSh(sh_raw, ehdr.shentsize, ehdr.shstrndx);
    if (shstr_sh.size == 0 or shstr_sh.size > 1024 * 1024) return null;
    const shstr_buf = alloc.alloc(u8, @intCast(shstr_sh.size)) catch return null;
    defer alloc.free(shstr_buf);
    if (!preadExact(fd, shstr_buf, shstr_sh.offset)) return null;

    for (0..ehdr.shnum) |i| {
        const sh = readSh(sh_raw, ehdr.shentsize, i);
        const sec_name = cstrAt(shstr_buf, sh.name);
        if (!std.mem.eql(u8, sec_name, ".gnu_debugdata")) continue;
        if (sh.size == 0 or sh.size > 16 * 1024 * 1024) return null;

        const xz_buf = alloc.alloc(u8, @intCast(sh.size)) catch return null;
        defer alloc.free(xz_buf);
        if (!preadExact(fd, xz_buf, sh.offset)) return null;

        var in_reader = std.Io.Reader.fixed(xz_buf);
        var decompress = std.compress.xz.Decompress.init(&in_reader, alloc, &.{}) catch return null;
        defer decompress.deinit();

        const decompressed = decompress.reader.allocRemaining(alloc, .limited(32 * 1024 * 1024)) catch return null;
        defer alloc.free(decompressed);

        if (findSymbolInElfBytes(decompressed, exact_name, substr_fallback)) |vaddr| {
            return mod.load_bias +% vaddr;
        }
        return null;
    }

    return null;
}

// ==================== JVMTI 环境懒加载与能力开启 ====================

fn tryGetExistingJvmti(vm: [*c]jni.JavaVM) ?*JvmtiEnv {
    const versions = [_]jni.jint{ JVMTI_VERSION_1_2, ART_JVMTI_VERSION };
    for (versions) |ver| {
        var raw: ?*anyopaque = null;
        if (vm.*.*.GetEnv.?(vm, &raw, ver) == jni.JNI_OK and raw != null) {
            return @ptrCast(@alignCast(raw.?));
        }
    }
    return null;
}

fn enableTagCapability(jvmti: *JvmtiEnv) bool {
    if (slotFn(FnGetPotentialCaps, jvmti, SLOT_GET_POTENTIAL_CAPABILITIES)) |get_pot| {
        var pot = JvmtiCapabilities{};
        if (get_pot(jvmti, &pot) == JVMTI_ERROR_NONE and !pot.canTagObjects()) {
            log.w(TAG, "[Java.choose] JVMTI potential capabilities lack can_tag_objects", .{});
        }
    }
    const add_caps = slotFn(FnAddCaps, jvmti, SLOT_ADD_CAPABILITIES) orelse return false;
    var req = JvmtiCapabilities{};
    req.setTagObjects();
    const rc = add_caps(jvmti, &req);
    if (rc != JVMTI_ERROR_NONE) {
        log.w(TAG, "[Java.choose] JVMTI AddCapabilities(can_tag_objects) failed rc={d}", .{rc});
        return false;
    }
    return true;
}

fn ensureJvmtiEnv(vm: [*c]jni.JavaVM) ?*JvmtiEnv {
    g_init_lock.lock();
    defer g_init_lock.unlock();

    if (g_jvmti_env) |cached| return cached;

    if (tryGetExistingJvmti(vm)) |existing| {
        if (enableTagCapability(existing)) {
            g_jvmti_env = existing;
            return existing;
        }
    }

    if (g_init_attempted) return null;
    g_init_attempted = true;

    const mod = memory.elf.findModule("libart.so") orelse {
        log.w(TAG, "[Java.choose] libart.so module not found in process", .{});
        return null;
    };

    const runtime_sym = memory.elf.findSymbol("libart.so", "_ZN3art7Runtime9instance_E") orelse {
        log.w(TAG, "[Java.choose] art::Runtime::instance_ not found in libart.so", .{});
        return null;
    };
    const runtime_ptr = @as(*const ?*anyopaque, @ptrFromInt(runtime_sym)).* orelse {
        log.w(TAG, "[Java.choose] art::Runtime::instance_ is null", .{});
        return null;
    };

    const EXACT_ENSURE_PLUGIN = "_ZN3art7Runtime18EnsurePluginLoadedEPKcPNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE";
    const ensure_addr = memory.elf.findSymbol("libart.so", EXACT_ENSURE_PLUGIN) orelse
        findDiskSymbol(mod, EXACT_ENSURE_PLUGIN, "Runtime18EnsurePluginLoaded") orelse {
        log.w(TAG, "[Java.choose] art::Runtime::EnsurePluginLoaded symbol not found", .{});
        return null;
    };

    const FnEnsurePluginLoaded = *const fn (*anyopaque, [*:0]const u8, *anyopaque) callconv(.c) bool;
    const ensure_fn: FnEnsurePluginLoaded = @ptrFromInt(ensure_addr);

    // 预留零初始化 libc++ std::string 缓冲区（32B >= 32/64 位全部 SSO 布局）
    var err_str_buf: [32]u8 align(8) = @splat(0);
    const loaded = ensure_fn(runtime_ptr, "libopenjdkjvmti.so", @ptrCast(&err_str_buf));
    if (!loaded) {
        log.w(TAG, "[Java.choose] Runtime::EnsurePluginLoaded(\"libopenjdkjvmti.so\") returned false", .{});
        return null;
    }

    const jvmti = tryGetExistingJvmti(vm) orelse {
        log.w(TAG, "[Java.choose] GetEnv(JVMTI) still unavailable after loading libopenjdkjvmti.so", .{});
        return null;
    };

    if (!enableTagCapability(jvmti)) return null;
    g_jvmti_env = jvmti;
    log.i(TAG, "[Java.choose] JVMTI runtime initialized cleanly via libopenjdkjvmti.so", .{});
    return jvmti;
}

pub fn isAvailable(vm: [*c]jni.JavaVM) bool {
    return ensureJvmtiEnv(vm) != null;
}

// ==================== 堆实例遍历（Java.choose / ClassLoader 扫描） ====================

const HeapWalkCtx = struct {
    obj_tag: jni.jlong,
    match_cls_tag: jni.jlong,
    limit: usize,
    matched: usize = 0,
};

fn heapIterCb(
    class_tag: jni.jlong,
    _: jni.jlong,
    tag_ptr: *jni.jlong,
    _: jni.jint,
    user_data: ?*anyopaque,
) callconv(.c) jni.jint {
    const ctx: *HeapWalkCtx = @ptrCast(@alignCast(user_data orelse return JVMTI_VISIT_ABORT));
    if (ctx.matched >= ctx.limit) return JVMTI_VISIT_ABORT;
    if (ctx.match_cls_tag != 0) {
        if (class_tag != ctx.match_cls_tag) return JVMTI_VISIT_OBJECTS;
        // Guard against overwriting a matched java.lang.Class tag during traversal
        // (e.g., when querying java.lang.Object or java.io.Serializable).
        if (tag_ptr.* == ctx.match_cls_tag) return JVMTI_VISIT_OBJECTS;
    }
    tag_ptr.* = ctx.obj_tag;
    ctx.matched += 1;
    return if (ctx.matched >= ctx.limit) JVMTI_VISIT_ABORT else JVMTI_VISIT_OBJECTS;
}

/// 在调用者释放了 lua_engine 锁的情况下遍历 ART 堆，返回强 GlobalRef 数组（由调用者负责转为 Lua 引用或释放）
pub fn chooseInstancesAlloc(
    allocator: std.mem.Allocator,
    vm: [*c]jni.JavaVM,
    env: [*c]jni.JNIEnv,
    target_cls: jni.jclass,
    limit: usize,
    include_subclasses: bool,
) JvmtiError![]jni.jobject {
    const jvmti = ensureJvmtiEnv(vm) orelse return error.JvmtiUnavailable;

    const set_tag = slotFn(FnSetTag, jvmti, SLOT_SET_TAG) orelse return error.JvmtiUnavailable;
    const iter_heap = slotFn(FnIterateThroughHeap, jvmti, SLOT_ITERATE_THROUGH_HEAP) orelse return error.JvmtiUnavailable;
    const get_tagged = slotFn(FnGetObjectsWithTags, jvmti, SLOT_GET_OBJECTS_WITH_TAGS) orelse return error.JvmtiUnavailable;
    const dealloc = slotFn(FnDeallocate, jvmti, SLOT_DEALLOCATE) orelse return error.JvmtiUnavailable;
    const get_loaded_classes = slotFn(FnGetLoadedClasses, jvmti, SLOT_GET_LOADED_CLASSES);

    const cap_limit: usize = if (limit == 0) 64 else @min(limit, 8192);

    g_walk_lock.lock();
    defer g_walk_lock.unlock();

    const frame_ok = env.*.*.PushLocalFrame.?(env, 256) == 0;
    defer if (frame_ok) {
        _ = env.*.*.PopLocalFrame.?(env, null);
    };

    const raw_tag = g_next_tag.fetchAdd(2, .monotonic);
    const base_tag: u32 = if (raw_tag == 0 or raw_tag == std.math.maxInt(u32)) 2 else raw_tag;
    const obj_tag: jni.jlong = @intCast(base_tag);
    const match_cls_tag: jni.jlong = obj_tag + 1;

    var ctx = HeapWalkCtx{
        .obj_tag = obj_tag,
        .match_cls_tag = 0,
        .limit = cap_limit,
    };
    const callbacks = JvmtiHeapCallbacks{
        .heap_iteration_callback = heapIterCb,
    };

    var walk_rc: c_int = JVMTI_ERROR_NONE;
    if (!include_subclasses) {
        walk_rc = iter_heap(jvmti, 0, target_cls, &callbacks, &ctx);
    } else if (get_loaded_classes) |glc| {
        var cls_count: jni.jint = 0;
        var classes_ptr: [*c]jni.jclass = null;
        if (glc(jvmti, &cls_count, &classes_ptr) == JVMTI_ERROR_NONE and classes_ptr != null) {
            defer _ = dealloc(jvmti, @ptrCast(classes_ptr));

            var matched_classes: std.ArrayList(jni.jclass) = .empty;
            var tagged_classes = false;
            defer {
                for (matched_classes.items) |c| {
                    if (tagged_classes) _ = set_tag(jvmti, c, 0);
                    env.*.*.DeleteLocalRef.?(env, c);
                }
                matched_classes.deinit(allocator);
            }

            const total_classes: usize = @intCast(@max(cls_count, 0));
            for (0..total_classes) |i| {
                const c = classes_ptr[i];
                if (c == null) continue;
                const assignable = env.*.*.IsAssignableFrom.?(env, c, target_cls) != 0;
                if (env.*.*.ExceptionCheck.?(env) != 0) {
                    env.*.*.ExceptionClear.?(env);
                }
                if (assignable) {
                    try matched_classes.append(allocator, c);
                } else {
                    env.*.*.DeleteLocalRef.?(env, c);
                }
            }

            if (matched_classes.items.len == 0) {
                return try allocator.alloc(jni.jobject, 0);
            } else if (matched_classes.items.len == 1) {
                walk_rc = iter_heap(jvmti, 0, matched_classes.items[0], &callbacks, &ctx);
            } else {
                tagged_classes = true;
                for (matched_classes.items) |c| {
                    _ = set_tag(jvmti, c, match_cls_tag);
                }
                ctx.match_cls_tag = match_cls_tag;
                walk_rc = iter_heap(jvmti, JVMTI_HEAP_FILTER_CLASS_UNTAGGED, null, &callbacks, &ctx);
            }
        } else {
            walk_rc = iter_heap(jvmti, 0, target_cls, &callbacks, &ctx);
        }
    } else {
        walk_rc = iter_heap(jvmti, 0, target_cls, &callbacks, &ctx);
    }

    if (walk_rc != JVMTI_ERROR_NONE) {
        log.w(TAG, "[Java.choose] IterateThroughHeap failed rc={d}", .{walk_rc});
        return error.JvmtiUnavailable;
    }

    var count: jni.jint = 0;
    var objects_ptr: [*c]jni.jobject = null;
    const get_rc = get_tagged(jvmti, 1, &obj_tag, &count, &objects_ptr, null);
    if (get_rc != JVMTI_ERROR_NONE) {
        log.w(TAG, "[Java.choose] GetObjectsWithTags failed rc={d}", .{get_rc});
        return error.JvmtiUnavailable;
    }
    defer if (objects_ptr != null) {
        _ = dealloc(jvmti, @ptrCast(objects_ptr));
    };

    if (count <= 0 or objects_ptr == null) {
        return try allocator.alloc(jni.jobject, 0);
    }

    const total: usize = @intCast(count);
    const take: usize = @min(total, cap_limit);
    var out: std.ArrayList(jni.jobject) = .empty;
    errdefer {
        for (out.items) |g| env.*.*.DeleteGlobalRef.?(env, g);
        out.deinit(allocator);
    }

    for (0..total) |i| {
        const local_obj = objects_ptr[i];
        if (local_obj == null) continue;
        _ = set_tag(jvmti, local_obj, 0);
        if (i < take) {
            if (env.*.*.NewGlobalRef.?(env, local_obj)) |gref| {
                try out.append(allocator, gref);
            }
        }
        env.*.*.DeleteLocalRef.?(env, local_obj);
    }

    return try out.toOwnedSlice(allocator);
}

test "art_jvmti ABI struct layouts match jvmti.h" {
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(JvmtiCapabilities));
    try std.testing.expectEqual(@as(usize, 16 * @sizeOf(?*anyopaque)), @sizeOf(JvmtiHeapCallbacks));
    try std.testing.expectEqual(@as(usize, 156 * @sizeOf(?*anyopaque)), @sizeOf(JvmtiInterface));

    var caps = JvmtiCapabilities{};
    try std.testing.expect(!caps.canTagObjects());
    caps.setTagObjects();
    try std.testing.expect(caps.canTagObjects());
    try std.testing.expectEqual(@as(u8, 0x01), caps.bits[0]);
}
