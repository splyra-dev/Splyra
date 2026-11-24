const std = @import("std");
const bionic = @import("../head/bionic.zig");
const memory = @import("../memory/mod.zig");
const log = @import("../libs/log.zig");

const TAG: [*:0]const u8 = "IL2CPP";

pub const Il2CppType = anyopaque;

pub const MethodReturnKind = enum {
    void_type,
    bool_type,
    int8,
    uint8,
    int16,
    uint16,
    int32,
    uint32,
    int64,
    uint64,
    float32,
    float64,
    string_type,
    pointer_type,
    object_type,
    valuetype,
    unknown,
};

pub const FIELD_ATTRIBUTE_FIELD_ACCESS_MASK: c_int = 0x0007;
pub const FIELD_ATTRIBUTE_PRIVATE: c_int = 0x0001;
pub const FIELD_ATTRIBUTE_FAMILY: c_int = 0x0004;
pub const FIELD_ATTRIBUTE_PUBLIC: c_int = 0x0006;
pub const FIELD_ATTRIBUTE_STATIC: c_int = 0x0010;
pub const FIELD_ATTRIBUTE_INIT_ONLY: c_int = 0x0020;
pub const FIELD_ATTRIBUTE_LITERAL: c_int = 0x0040;

pub const METHOD_ATTRIBUTE_MEMBER_ACCESS_MASK: u32 = 0x0007;
pub const METHOD_ATTRIBUTE_PRIVATE: u32 = 0x0001;
pub const METHOD_ATTRIBUTE_FAMILY: u32 = 0x0004;
pub const METHOD_ATTRIBUTE_PUBLIC: u32 = 0x0006;
pub const METHOD_ATTRIBUTE_STATIC: u32 = 0x0010;
pub const METHOD_ATTRIBUTE_VIRTUAL: u32 = 0x0040;
pub const METHOD_ATTRIBUTE_ABSTRACT: u32 = 0x0400;

pub const TYPE_ATTRIBUTE_INTERFACE: c_int = 0x00000020;
pub const TYPE_ATTRIBUTE_ABSTRACT: c_int = 0x00000080;
pub const TYPE_ATTRIBUTE_SEALED: c_int = 0x00000100;
pub const TYPE_ATTRIBUTE_PUBLIC: c_int = 0x00000001;
pub const TYPE_ATTRIBUTE_NESTED_PUBLIC: c_int = 0x00000002;

pub const Il2CppApi = struct {
    ready: bool = false,
    mod_base: usize = 0,
    mod_end: usize = 0,
    lib_name_buf: [128]u8 = undefined,
    lib_name_len: usize = 0,

    // Domain & Thread
    domain_get: ?*const fn () callconv(.c) ?*anyopaque = null,
    domain_get_assemblies: ?*const fn (domain: *anyopaque, size: *usize) callconv(.c) ?[*]?*anyopaque = null,
    thread_attach: ?*const fn (domain: *anyopaque) callconv(.c) ?*anyopaque = null,
    thread_detach: ?*const fn (thread: *anyopaque) callconv(.c) void = null,
    thread_current: ?*const fn () callconv(.c) ?*anyopaque = null,

    // Assembly & Image
    assembly_get_image: ?*const fn (assembly: *anyopaque) callconv(.c) ?*anyopaque = null,
    image_get_name: ?*const fn (image: *anyopaque) callconv(.c) ?[*:0]const u8 = null,
    image_get_filename: ?*const fn (image: *anyopaque) callconv(.c) ?[*:0]const u8 = null,
    image_get_class_count: ?*const fn (image: *anyopaque) callconv(.c) usize = null,
    image_get_class: ?*const fn (image: *anyopaque, index: usize) callconv(.c) ?*anyopaque = null,

    // Class
    class_from_name: ?*const fn (image: *anyopaque, ns: [*:0]const u8, name: [*:0]const u8) callconv(.c) ?*anyopaque = null,
    class_get_name: ?*const fn (klass: *anyopaque) callconv(.c) ?[*:0]const u8 = null,
    class_get_namespace: ?*const fn (klass: *anyopaque) callconv(.c) ?[*:0]const u8 = null,
    class_get_parent: ?*const fn (klass: *anyopaque) callconv(.c) ?*anyopaque = null,
    class_get_flags: ?*const fn (klass: *anyopaque) callconv(.c) c_int = null,
    class_get_image: ?*const fn (klass: *anyopaque) callconv(.c) ?*anyopaque = null,
    class_get_type: ?*const fn (klass: *anyopaque) callconv(.c) ?*const Il2CppType = null,
    class_is_valuetype: ?*const fn (klass: *anyopaque) callconv(.c) bool = null,
    class_is_enum: ?*const fn (klass: *anyopaque) callconv(.c) bool = null,
    class_is_interface: ?*const fn (klass: *anyopaque) callconv(.c) bool = null,
    class_from_type: ?*const fn (ty: *const Il2CppType) callconv(.c) ?*anyopaque = null,
    class_get_interfaces: ?*const fn (klass: *anyopaque, iter: *?*anyopaque) callconv(.c) ?*anyopaque = null,
    class_get_nested_types: ?*const fn (klass: *anyopaque, iter: *?*anyopaque) callconv(.c) ?*anyopaque = null,
    class_get_methods: ?*const fn (klass: *anyopaque, iter: *?*anyopaque) callconv(.c) ?*anyopaque = null,
    class_get_method_from_name: ?*const fn (klass: *anyopaque, name: [*:0]const u8, args_count: c_int) callconv(.c) ?*anyopaque = null,
    class_get_fields: ?*const fn (klass: *anyopaque, iter: *?*anyopaque) callconv(.c) ?*anyopaque = null,
    class_get_field_from_name: ?*const fn (klass: *anyopaque, name: [*:0]const u8) callconv(.c) ?*anyopaque = null,
    class_instance_size: ?*const fn (klass: *anyopaque) callconv(.c) c_int = null,

    // Method
    method_get_name: ?*const fn (method: *anyopaque) callconv(.c) ?[*:0]const u8 = null,
    method_get_flags: ?*const fn (method: *anyopaque, iflags: ?*u32) callconv(.c) u32 = null,
    method_get_return_type: ?*const fn (method: *anyopaque) callconv(.c) ?*const Il2CppType = null,
    method_get_param_count: ?*const fn (method: *anyopaque) callconv(.c) u32 = null,
    method_get_param: ?*const fn (method: *anyopaque, index: u32) callconv(.c) ?*const Il2CppType = null,
    method_get_param_name: ?*const fn (method: *anyopaque, index: u32) callconv(.c) ?[*:0]const u8 = null,
    method_get_declaring_type: ?*const fn (method: *anyopaque) callconv(.c) ?*anyopaque = null,
    method_is_generic: ?*const fn (method: *anyopaque) callconv(.c) bool = null,
    method_is_inflated: ?*const fn (method: *anyopaque) callconv(.c) bool = null,
    runtime_invoke: ?*const fn (method: *anyopaque, obj: ?*anyopaque, params: ?[*]?*anyopaque, exc: *?*anyopaque) callconv(.c) ?*anyopaque = null,

    // Field
    field_get_name: ?*const fn (field: *anyopaque) callconv(.c) ?[*:0]const u8 = null,
    field_get_type: ?*const fn (field: *anyopaque) callconv(.c) ?*const Il2CppType = null,
    field_get_flags: ?*const fn (field: *anyopaque) callconv(.c) c_int = null,
    field_get_offset: ?*const fn (field: *anyopaque) callconv(.c) usize = null,
    field_get_value: ?*const fn (obj: *anyopaque, field: *anyopaque, value: *anyopaque) callconv(.c) void = null,
    field_set_value: ?*const fn (obj: *anyopaque, field: *anyopaque, value: *anyopaque) callconv(.c) void = null,
    field_static_get_value: ?*const fn (field: *anyopaque, value: *anyopaque) callconv(.c) void = null,
    field_static_set_value: ?*const fn (field: *anyopaque, value: *anyopaque) callconv(.c) void = null,

    // Type
    type_get_name: ?*const fn (ty: *const Il2CppType) callconv(.c) ?[*:0]u8 = null,
    type_get_type: ?*const fn (ty: *const Il2CppType) callconv(.c) c_int = null,
    type_is_byref: ?*const fn (ty: *const Il2CppType) callconv(.c) bool = null,
    free_fn: ?*const fn (ptr: *anyopaque) callconv(.c) void = null,

    // Object & String
    object_new: ?*const fn (klass: *anyopaque) callconv(.c) ?*anyopaque = null,
    object_unbox: ?*const fn (obj: *anyopaque) callconv(.c) ?*anyopaque = null,
    value_box: ?*const fn (klass: *anyopaque, data: *anyopaque) callconv(.c) ?*anyopaque = null,
    object_get_class: ?*const fn (obj: *anyopaque) callconv(.c) ?*anyopaque = null,
    string_new: ?*const fn (str: [*:0]const u8) callconv(.c) ?*anyopaque = null,
    string_chars: ?*const fn (str: *anyopaque) callconv(.c) ?[*]const u16 = null,
    string_length: ?*const fn (str: *anyopaque) callconv(.c) i32 = null,
    format_exception: ?*const fn (ex: *anyopaque, message: [*]u8, message_size: c_int) callconv(.c) void = null,
    gc_collect: ?*const fn (max_generations: c_int) callconv(.c) void = null,
    array_length: ?*const fn (array: *anyopaque) callconv(.c) u32 = null,

    pub fn libName(self: *const Il2CppApi) []const u8 {
        return self.lib_name_buf[0..self.lib_name_len];
    }

    pub fn reset(self: *Il2CppApi) void {
        self.* = .{};
    }

    /// 确保当前线程已附加到 IL2CPP Domain（REPL / Sys.async 子线程安全调用 reflection/invoke 的前提）
    pub fn ensureThreadAttached(self: *const Il2CppApi) void {
        const dg = self.domain_get orelse return;
        const ta = self.thread_attach orelse return;
        if (self.thread_current) |tc| {
            if (tc() != null) return;
        }
        const dom = dg() orelse return;
        _ = ta(dom);
    }

    pub fn freeIl2CppMem(self: *const Il2CppApi, ptr: *anyopaque) void {
        if (self.free_fn) |f| {
            f(ptr);
        }
    }

    pub fn vaToRva(self: *const Il2CppApi, va: usize) usize {
        if (va == 0 or self.mod_base == 0 or va < self.mod_base) return 0;
        if (self.mod_end != 0 and va >= self.mod_end) return 0;
        return va - self.mod_base;
    }

    pub fn readTypeNameAlloc(self: *const Il2CppApi, allocator: std.mem.Allocator, ty: ?*const Il2CppType) ![]u8 {
        const t = ty orelse return allocator.dupe(u8, "void");
        if (self.type_get_name) |tgn| {
            if (tgn(t)) |cptr| {
                defer self.freeIl2CppMem(@ptrCast(cptr));
                const raw = std.mem.span(cptr);
                return formatCSharpTypeAlloc(allocator, raw);
            }
        }
        return allocator.dupe(u8, "object");
    }

    pub fn classifyType(self: *const Il2CppApi, ty: ?*const Il2CppType) MethodReturnKind {
        const t = ty orelse return .unknown;
        if (self.type_get_type) |tgt| {
            const code = tgt(t);
            return switch (code) {
                0x01 => .void_type, // IL2CPP_TYPE_VOID
                0x02 => .bool_type, // IL2CPP_TYPE_BOOLEAN
                0x03 => .uint16, // IL2CPP_TYPE_CHAR
                0x04 => .int8, // IL2CPP_TYPE_I1
                0x05 => .uint8, // IL2CPP_TYPE_U1
                0x06 => .int16, // IL2CPP_TYPE_I2
                0x07 => .uint16, // IL2CPP_TYPE_U2
                0x08 => .int32, // IL2CPP_TYPE_I4
                0x09 => .uint32, // IL2CPP_TYPE_U4
                0x0a => .int64, // IL2CPP_TYPE_I8
                0x0b => .uint64, // IL2CPP_TYPE_U8
                0x0c => .float32, // IL2CPP_TYPE_R4
                0x0d => .float64, // IL2CPP_TYPE_R8
                0x0e => .string_type, // IL2CPP_TYPE_STRING
                0x0f, 0x18, 0x19 => .pointer_type, // PTR / I / U
                0x11 => .valuetype, // VALUETYPE
                0x12, 0x1c, 0x1d, 0x14, 0x15 => .object_type, // CLASS / OBJECT / SZARRAY / ARRAY / GENERICINST
                else => .unknown,
            };
        }

        if (self.type_get_name) |tgn| {
            if (tgn(t)) |cptr| {
                defer self.freeIl2CppMem(@ptrCast(cptr));
                const s = std.mem.span(cptr);
                if (std.mem.eql(u8, s, "System.Void")) return .void_type;
                if (std.mem.eql(u8, s, "System.Boolean")) return .bool_type;
                if (std.mem.eql(u8, s, "System.Int32")) return .int32;
                if (std.mem.eql(u8, s, "System.UInt32")) return .uint32;
                if (std.mem.eql(u8, s, "System.Int64")) return .int64;
                if (std.mem.eql(u8, s, "System.UInt64")) return .uint64;
                if (std.mem.eql(u8, s, "System.Single")) return .float32;
                if (std.mem.eql(u8, s, "System.Double")) return .float64;
                if (std.mem.eql(u8, s, "System.String")) return .string_type;
                if (std.mem.eql(u8, s, "System.IntPtr") or std.mem.eql(u8, s, "System.UIntPtr")) return .pointer_type;
                return .object_type;
            }
        }
        return .unknown;
    }

    pub fn readManagedStringAlloc(self: *const Il2CppApi, allocator: std.mem.Allocator, str_addr: usize) !?[]u8 {
        if (str_addr == 0 or !memory.io.isMapped(str_addr, @sizeOf(usize) * 3)) return null;

        if (self.string_chars != null and self.string_length != null) {
            const len_i = self.string_length.?(@ptrFromInt(str_addr));
            if (len_i < 0 or len_i > 1_048_576) return null;
            if (len_i == 0) return try allocator.dupe(u8, "");
            const chars = self.string_chars.?(@ptrFromInt(str_addr)) orelse return null;
            return try utf16ToUtf8Alloc(allocator, chars[0..@intCast(len_i)]);
        }

        // 无导出 string_chars 时的标准布局兜底（Object header + length:i32 + chars:u16[]）
        const len_off: usize = @sizeOf(usize) * 2;
        const chars_off: usize = len_off + 4;
        const len_i = memory.io.readVal(i32, str_addr + len_off) orelse return null;
        if (len_i < 0 or len_i > 1_048_576) return null;
        if (len_i == 0) return try allocator.dupe(u8, "");
        const ulen: usize = @intCast(len_i);
        if (!memory.io.isMapped(str_addr + chars_off, ulen * 2)) return null;
        const chars: [*]const u16 = @ptrFromInt(str_addr + chars_off);
        return try utf16ToUtf8Alloc(allocator, chars[0..ulen]);
    }
};

pub var state: Il2CppApi = .{};

fn resolveSym(
    lib_name: []const u8,
    dl_handle: ?*anyopaque,
    sym_name: [:0]const u8,
) usize {
    if (lib_name.len > 0 and !std.mem.eql(u8, lib_name, "self")) {
        if (memory.elf.findSymbol(lib_name, sym_name)) |addr| {
            if (addr != 0) return addr;
        }
    }
    if (dl_handle) |h| {
        if (bionic.dlsym(h, sym_name.ptr)) |p| {
            return @intFromPtr(p);
        }
    }
    return 0;
}

fn assignFn(
    comptime FnPtr: type,
    lib_name: []const u8,
    dl_handle: ?*anyopaque,
    sym_name: [:0]const u8,
) ?FnPtr {
    const addr = resolveSym(lib_name, dl_handle, sym_name);
    if (addr == 0) return null;
    return @ptrFromInt(addr);
}

/// 初始化或重新绑定 libil2cpp.so（支持传自定义 .so 名，或 "self" 用于宿主自身导出符号测试）
pub fn init(lib_name_opt: ?[]const u8) bool {
    const lib_name = lib_name_opt orelse "libil2cpp.so";
    state.reset();

    const copy_len = @min(lib_name.len, state.lib_name_buf.len - 1);
    @memcpy(state.lib_name_buf[0..copy_len], lib_name[0..copy_len]);
    state.lib_name_buf[copy_len] = 0;
    state.lib_name_len = copy_len;

    const is_self = lib_name.len == 0 or std.mem.eql(u8, lib_name, "self");
    var dl_handle: ?*anyopaque = null;
    if (is_self) {
        dl_handle = bionic.dlopen(null, bionic.RTLD_NOW);
    } else {
        // 先检查 /proc/self/maps：目标 .so 尚未加载时直接返回 false，绝不无谓调用 dlopen 抢 linker 锁
        const mod_info = memory.elf.findModule(lib_name) orelse {
            state.reset();
            return false;
        };
        state.mod_base = mod_info.load_bias;
        state.mod_end = mod_info.end;
    }

    state.domain_get = assignFn(*const fn () callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_domain_get");
    state.domain_get_assemblies = assignFn(*const fn (*anyopaque, *usize) callconv(.c) ?[*]?*anyopaque, lib_name, dl_handle, "il2cpp_domain_get_assemblies");
    state.assembly_get_image = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_assembly_get_image");
    state.image_get_name = assignFn(*const fn (*anyopaque) callconv(.c) ?[*:0]const u8, lib_name, dl_handle, "il2cpp_image_get_name");

    // 若内存 ELF 解析缺失核心符号，再使用 RTLD_NOLOAD | RTLD_LAZY 兜底
    if (!is_self and (state.domain_get == null or state.domain_get_assemblies == null or state.assembly_get_image == null or state.image_get_name == null)) {
        const c_lib: [*:0]const u8 = @ptrCast(state.lib_name_buf[0..copy_len :0]);
        dl_handle = bionic.dlopen(c_lib, bionic.RTLD_NOLOAD | bionic.RTLD_LAZY);
        if (dl_handle != null) {
            if (state.domain_get == null) state.domain_get = assignFn(*const fn () callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_domain_get");
            if (state.domain_get_assemblies == null) state.domain_get_assemblies = assignFn(*const fn (*anyopaque, *usize) callconv(.c) ?[*]?*anyopaque, lib_name, dl_handle, "il2cpp_domain_get_assemblies");
            if (state.assembly_get_image == null) state.assembly_get_image = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_assembly_get_image");
            if (state.image_get_name == null) state.image_get_name = assignFn(*const fn (*anyopaque) callconv(.c) ?[*:0]const u8, lib_name, dl_handle, "il2cpp_image_get_name");
        }
    }

    // 核心最小集合校验
    if (state.domain_get == null or state.domain_get_assemblies == null or state.assembly_get_image == null or state.image_get_name == null) {
        state.reset();
        return false;
    }

    state.thread_attach = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_thread_attach");
    state.thread_detach = assignFn(*const fn (*anyopaque) callconv(.c) void, lib_name, dl_handle, "il2cpp_thread_detach");
    state.thread_current = assignFn(*const fn () callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_thread_current");

    state.image_get_filename = assignFn(*const fn (*anyopaque) callconv(.c) ?[*:0]const u8, lib_name, dl_handle, "il2cpp_image_get_filename");
    state.image_get_class_count = assignFn(*const fn (*anyopaque) callconv(.c) usize, lib_name, dl_handle, "il2cpp_image_get_class_count");
    state.image_get_class = assignFn(*const fn (*anyopaque, usize) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_image_get_class");

    state.class_from_name = assignFn(*const fn (*anyopaque, [*:0]const u8, [*:0]const u8) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_from_name");
    state.class_get_name = assignFn(*const fn (*anyopaque) callconv(.c) ?[*:0]const u8, lib_name, dl_handle, "il2cpp_class_get_name");
    state.class_get_namespace = assignFn(*const fn (*anyopaque) callconv(.c) ?[*:0]const u8, lib_name, dl_handle, "il2cpp_class_get_namespace");
    state.class_get_parent = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_get_parent");
    state.class_get_flags = assignFn(*const fn (*anyopaque) callconv(.c) c_int, lib_name, dl_handle, "il2cpp_class_get_flags");
    state.class_get_image = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_get_image");
    state.class_get_type = assignFn(*const fn (*anyopaque) callconv(.c) ?*const Il2CppType, lib_name, dl_handle, "il2cpp_class_get_type");
    state.class_is_valuetype = assignFn(*const fn (*anyopaque) callconv(.c) bool, lib_name, dl_handle, "il2cpp_class_is_valuetype");
    state.class_is_enum = assignFn(*const fn (*anyopaque) callconv(.c) bool, lib_name, dl_handle, "il2cpp_class_is_enum");
    state.class_is_interface = assignFn(*const fn (*anyopaque) callconv(.c) bool, lib_name, dl_handle, "il2cpp_class_is_interface");
    state.class_from_type = assignFn(*const fn (*const Il2CppType) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_from_type");
    state.class_get_interfaces = assignFn(*const fn (*anyopaque, *?*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_get_interfaces");
    state.class_get_nested_types = assignFn(*const fn (*anyopaque, *?*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_get_nested_types");
    state.class_get_methods = assignFn(*const fn (*anyopaque, *?*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_get_methods");
    state.class_get_method_from_name = assignFn(*const fn (*anyopaque, [*:0]const u8, c_int) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_get_method_from_name");
    state.class_get_fields = assignFn(*const fn (*anyopaque, *?*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_get_fields");
    state.class_get_field_from_name = assignFn(*const fn (*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_class_get_field_from_name");
    state.class_instance_size = assignFn(*const fn (*anyopaque) callconv(.c) c_int, lib_name, dl_handle, "il2cpp_class_instance_size");

    state.method_get_name = assignFn(*const fn (*anyopaque) callconv(.c) ?[*:0]const u8, lib_name, dl_handle, "il2cpp_method_get_name");
    state.method_get_flags = assignFn(*const fn (*anyopaque, ?*u32) callconv(.c) u32, lib_name, dl_handle, "il2cpp_method_get_flags");
    state.method_get_return_type = assignFn(*const fn (*anyopaque) callconv(.c) ?*const Il2CppType, lib_name, dl_handle, "il2cpp_method_get_return_type");
    state.method_get_param_count = assignFn(*const fn (*anyopaque) callconv(.c) u32, lib_name, dl_handle, "il2cpp_method_get_param_count");
    state.method_get_param = assignFn(*const fn (*anyopaque, u32) callconv(.c) ?*const Il2CppType, lib_name, dl_handle, "il2cpp_method_get_param");
    state.method_get_param_name = assignFn(*const fn (*anyopaque, u32) callconv(.c) ?[*:0]const u8, lib_name, dl_handle, "il2cpp_method_get_param_name");
    state.method_get_declaring_type = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_method_get_declaring_type");
    state.method_is_generic = assignFn(*const fn (*anyopaque) callconv(.c) bool, lib_name, dl_handle, "il2cpp_method_is_generic");
    state.method_is_inflated = assignFn(*const fn (*anyopaque) callconv(.c) bool, lib_name, dl_handle, "il2cpp_method_is_inflated");
    state.runtime_invoke = assignFn(*const fn (*anyopaque, ?*anyopaque, ?[*]?*anyopaque, *?*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_runtime_invoke");

    state.field_get_name = assignFn(*const fn (*anyopaque) callconv(.c) ?[*:0]const u8, lib_name, dl_handle, "il2cpp_field_get_name");
    state.field_get_type = assignFn(*const fn (*anyopaque) callconv(.c) ?*const Il2CppType, lib_name, dl_handle, "il2cpp_field_get_type");
    state.field_get_flags = assignFn(*const fn (*anyopaque) callconv(.c) c_int, lib_name, dl_handle, "il2cpp_field_get_flags");
    state.field_get_offset = assignFn(*const fn (*anyopaque) callconv(.c) usize, lib_name, dl_handle, "il2cpp_field_get_offset");
    state.field_get_value = assignFn(*const fn (*anyopaque, *anyopaque, *anyopaque) callconv(.c) void, lib_name, dl_handle, "il2cpp_field_get_value");
    state.field_set_value = assignFn(*const fn (*anyopaque, *anyopaque, *anyopaque) callconv(.c) void, lib_name, dl_handle, "il2cpp_field_set_value");
    state.field_static_get_value = assignFn(*const fn (*anyopaque, *anyopaque) callconv(.c) void, lib_name, dl_handle, "il2cpp_field_static_get_value");
    state.field_static_set_value = assignFn(*const fn (*anyopaque, *anyopaque) callconv(.c) void, lib_name, dl_handle, "il2cpp_field_static_set_value");

    state.type_get_name = assignFn(*const fn (*const Il2CppType) callconv(.c) ?[*:0]u8, lib_name, dl_handle, "il2cpp_type_get_name");
    state.type_get_type = assignFn(*const fn (*const Il2CppType) callconv(.c) c_int, lib_name, dl_handle, "il2cpp_type_get_type");
    state.type_is_byref = assignFn(*const fn (*const Il2CppType) callconv(.c) bool, lib_name, dl_handle, "il2cpp_type_is_byref");
    state.free_fn = assignFn(*const fn (*anyopaque) callconv(.c) void, lib_name, dl_handle, "il2cpp_free");

    state.object_new = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_object_new");
    state.object_unbox = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_object_unbox");
    state.value_box = assignFn(*const fn (*anyopaque, *anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_value_box");
    state.object_get_class = assignFn(*const fn (*anyopaque) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_object_get_class");
    state.string_new = assignFn(*const fn ([*:0]const u8) callconv(.c) ?*anyopaque, lib_name, dl_handle, "il2cpp_string_new");
    state.string_chars = assignFn(*const fn (*anyopaque) callconv(.c) ?[*]const u16, lib_name, dl_handle, "il2cpp_string_chars");
    state.string_length = assignFn(*const fn (*anyopaque) callconv(.c) i32, lib_name, dl_handle, "il2cpp_string_length");
    state.format_exception = assignFn(*const fn (*anyopaque, [*]u8, c_int) callconv(.c) void, lib_name, dl_handle, "il2cpp_format_exception");
    state.gc_collect = assignFn(*const fn (c_int) callconv(.c) void, lib_name, dl_handle, "il2cpp_gc_collect");
    state.array_length = assignFn(*const fn (*anyopaque) callconv(.c) u32, lib_name, dl_handle, "il2cpp_array_length");

    // 确认 Domain 与程序集已真正初始化（Unity 初始化早期可能尚未创建 RootDomain 或尚未挂载程序集）
    const dom = state.domain_get.?() orelse {
        log.d(TAG, "il2cpp_domain_get() returned null (runtime not ready yet)", .{});
        state.reset();
        return false;
    };
    var asm_count: usize = 0;
    const asms = state.domain_get_assemblies.?(dom, &asm_count);
    if (asms == null or asm_count == 0) {
        log.d(TAG, "il2cpp_domain_get_assemblies() not populated yet", .{});
        state.reset();
        return false;
    }

    state.ready = true;
    return true;
}

/// 读取 MethodInfo->methodPointer（全版本 Unity 稳定位于 offset 0）
pub fn methodGetPointer(method_addr: usize) usize {
    if (method_addr == 0 or !memory.io.isMapped(method_addr, @sizeOf(usize))) return 0;
    return memory.io.readVal(usize, method_addr) orelse 0;
}

/// 修改 MethodInfo->methodPointer（不改 .text 代码段，可绕过代码段 CRC 检测）
pub fn methodSetPointer(method_addr: usize, new_ptr: usize) bool {
    if (method_addr == 0 or !memory.io.isMapped(method_addr, @sizeOf(usize))) return false;
    _ = memory.io.protect(method_addr, @sizeOf(usize), 1 | 2);
    return memory.io.writeVal(usize, method_addr, new_ptr);
}

/// 在 Il2CppClass 尾部 VirtualInvokeData vtable[] 中按 MethodInfo*（及旧 pointer）定位并替换槽位
/// 返回实际被修改的槽位地址（0 表示未找到）
pub fn classPatchVTable(klass_addr: usize, method_addr: usize, old_ptr: usize, new_ptr: usize) usize {
    if (klass_addr == 0 or method_addr == 0 or !memory.io.isMapped(klass_addr, @sizeOf(usize))) return 0;

    // 各版本 Unity 的 Il2CppClass 头部约 0x80~0x220 字节，随后为 { methodPtr: usize, method: *MethodInfo }[]
    const stride = @sizeOf(usize) * 2;
    const scan_start = klass_addr + 0x40;
    const scan_max = klass_addr + 0x2000;
    var cursor = scan_start;
    while (cursor + stride <= scan_max) : (cursor += @sizeOf(usize)) {
        if (!memory.io.isMapped(cursor, stride)) break;
        const slot_ptr = memory.io.readVal(usize, cursor) orelse break;
        const slot_method = memory.io.readVal(usize, cursor + @sizeOf(usize)) orelse break;
        if (slot_method == method_addr and (old_ptr == 0 or slot_ptr == old_ptr or slot_ptr != 0)) {
            _ = memory.io.protect(cursor, @sizeOf(usize), 1 | 2);
            if (memory.io.writeVal(usize, cursor, new_ptr)) {
                return cursor;
            }
            return 0;
        }
    }
    return 0;
}

pub fn formatCSharpTypeAlloc(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    if (std.mem.eql(u8, raw, "System.Void")) return allocator.dupe(u8, "void");
    if (std.mem.eql(u8, raw, "System.Boolean")) return allocator.dupe(u8, "bool");
    if (std.mem.eql(u8, raw, "System.Byte")) return allocator.dupe(u8, "byte");
    if (std.mem.eql(u8, raw, "System.SByte")) return allocator.dupe(u8, "sbyte");
    if (std.mem.eql(u8, raw, "System.Int16")) return allocator.dupe(u8, "short");
    if (std.mem.eql(u8, raw, "System.UInt16")) return allocator.dupe(u8, "ushort");
    if (std.mem.eql(u8, raw, "System.Int32")) return allocator.dupe(u8, "int");
    if (std.mem.eql(u8, raw, "System.UInt32")) return allocator.dupe(u8, "uint");
    if (std.mem.eql(u8, raw, "System.Int64")) return allocator.dupe(u8, "long");
    if (std.mem.eql(u8, raw, "System.UInt64")) return allocator.dupe(u8, "ulong");
    if (std.mem.eql(u8, raw, "System.Single")) return allocator.dupe(u8, "float");
    if (std.mem.eql(u8, raw, "System.Double")) return allocator.dupe(u8, "double");
    if (std.mem.eql(u8, raw, "System.Char")) return allocator.dupe(u8, "char");
    if (std.mem.eql(u8, raw, "System.String")) return allocator.dupe(u8, "string");
    if (std.mem.eql(u8, raw, "System.Object")) return allocator.dupe(u8, "object");
    return allocator.dupe(u8, raw);
}

pub fn utf16ToUtf8Alloc(allocator: std.mem.Allocator, chars: []const u16) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < chars.len) {
        var cp: u21 = chars[i];
        i += 1;
        if (cp >= 0xD800 and cp <= 0xDBFF and i < chars.len) {
            const low = chars[i];
            if (low >= 0xDC00 and low <= 0xDFFF) {
                cp = 0x10000 + ((@as(u21, cp - 0xD800) << 10) | @as(u21, low - 0xDC00));
                i += 1;
            }
        }
        var enc: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &enc) catch blk: {
            enc[0] = '?';
            break :blk @as(usize, 1);
        };
        try out.appendSlice(allocator, enc[0..n]);
    }
    return out.toOwnedSlice(allocator);
}
