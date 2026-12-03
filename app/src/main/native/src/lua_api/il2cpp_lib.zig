//! require("Il2Cpp") 模块：Unity IL2CPP 运行时反射、Hook 快捷方式、Metadata/dump.cs 导出与实例扫描
const std = @import("std");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");
const il2cpp = @import("../il2cpp/mod.zig");
const memory = @import("../memory/mod.zig");
const helpers = @import("helpers.zig");

const TAG: [*:0]const u8 = "Splyra";

fn returnKindStr(k: il2cpp.api.MethodReturnKind) []const u8 {
    return switch (k) {
        .void_type => "void",
        .bool_type => "bool",
        .int8 => "int8",
        .uint8 => "uint8",
        .int16 => "int16",
        .uint16 => "uint16",
        .int32 => "int32",
        .uint32 => "uint32",
        .int64 => "int64",
        .uint64 => "uint64",
        .float32 => "float32",
        .float64 => "float64",
        .string_type => "string",
        .pointer_type => "pointer",
        .object_type => "object",
        .valuetype => "valuetype",
        .unknown => "unknown",
    };
}

fn cstrSpan(ptr: ?[*:0]const u8) []const u8 {
    return if (ptr) |p| std.mem.span(p) else "";
}

fn pushCstrOrEmpty(L: ?*lua.lua_State, ptr: ?[*:0]const u8) void {
    const s = cstrSpan(ptr);
    lua.lua_pushlstring(L, s.ptr, s.len);
}

fn containsCI(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var ok = true;
        for (0..needle.len) |j| {
            if (std.ascii.toLower(haystack[i + j]) != std.ascii.toLower(needle[j])) {
                ok = false;
                break;
            }
        }
        if (ok) return true;
    }
    return false;
}

fn ensureReadyOrError(L: ?*lua.lua_State) *const il2cpp.api.Il2CppApi {
    if (!il2cpp.api.state.ready) {
        _ = il2cpp.api.init(null);
    }
    if (!il2cpp.api.state.ready) {
        _ = lua.luaL_error(L, "IL2CPP runtime is not initialized (call Il2Cpp.init() or Il2Cpp.perform() after libil2cpp.so loads)");
        unreachable;
    }
    il2cpp.api.state.ensureThreadAttached();
    return &il2cpp.api.state;
}

fn pushClassSummary(L: ?*lua.lua_State, st: *const il2cpp.api.Il2CppApi, klass: *anyopaque) void {
    lua.lua_createtable(L, 0, 10);
    const tbl = lua.lua_gettop(L);

    _ = helpers.pushPtrRaw(L, @intFromPtr(klass));
    lua.lua_setfield(L, tbl, "ptr");

    const cname = cstrSpan(if (st.class_get_name) |f| f(klass) else null);
    const cns = cstrSpan(if (st.class_get_namespace) |f| f(klass) else null);
    lua.lua_pushlstring(L, cname.ptr, cname.len);
    lua.lua_setfield(L, tbl, "name");
    lua.lua_pushlstring(L, cns.ptr, cns.len);
    lua.lua_setfield(L, tbl, "namespace");

    if (cns.len > 0) {
        var full_buf: [512]u8 = undefined;
        if (std.fmt.bufPrint(&full_buf, "{s}.{s}", .{ cns, cname })) |full| {
            lua.lua_pushlstring(L, full.ptr, full.len);
        } else |_| {
            lua.lua_pushlstring(L, cname.ptr, cname.len);
        }
    } else {
        lua.lua_pushlstring(L, cname.ptr, cname.len);
    }
    lua.lua_setfield(L, tbl, "fullName");

    if (st.class_get_image) |fn_img| {
        if (fn_img(klass)) |img| {
            pushCstrOrEmpty(L, st.image_get_name.?(img));
        } else {
            lua.lua_pushstring(L, "");
        }
    } else {
        lua.lua_pushstring(L, "");
    }
    lua.lua_setfield(L, tbl, "imageName");

    if (st.class_get_parent) |fn_p| {
        if (fn_p(klass)) |p| {
            _ = helpers.pushPtrRaw(L, @intFromPtr(p));
        } else {
            lua.lua_pushnil(L);
        }
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, tbl, "parentPtr");

    const flags = if (st.class_get_flags) |f| f(klass) else 0;
    lua.lua_pushinteger(L, @intCast(flags));
    lua.lua_setfield(L, tbl, "flags");

    const is_enum = if (st.class_is_enum) |f| f(klass) else false;
    const is_vt = if (st.class_is_valuetype) |f| f(klass) else false;
    const is_iface = if (st.class_is_interface) |f| f(klass) else ((flags & il2cpp.api.TYPE_ATTRIBUTE_INTERFACE) != 0);
    lua.lua_pushboolean(L, if (is_enum) 1 else 0);
    lua.lua_setfield(L, tbl, "isEnum");
    lua.lua_pushboolean(L, if (is_vt) 1 else 0);
    lua.lua_setfield(L, tbl, "isValueType");
    lua.lua_pushboolean(L, if (is_iface) 1 else 0);
    lua.lua_setfield(L, tbl, "isInterface");

    const inst_sz = if (st.class_instance_size) |f| f(klass) else 0;
    lua.lua_pushinteger(L, @intCast(inst_sz));
    lua.lua_setfield(L, tbl, "instanceSize");
}

fn pushMethodInfoTable(L: ?*lua.lua_State, st: *const il2cpp.api.Il2CppApi, method: *anyopaque) void {
    const allocator = std.heap.page_allocator;
    lua.lua_createtable(L, 0, 14);
    const tbl = lua.lua_gettop(L);

    _ = helpers.pushPtrRaw(L, @intFromPtr(method));
    lua.lua_setfield(L, tbl, "ptr");

    const va = il2cpp.api.methodGetPointer(@intFromPtr(method));
    const rva = st.vaToRva(va);
    _ = helpers.pushPtrRaw(L, va);
    lua.lua_setfield(L, tbl, "va");
    lua.lua_pushinteger(L, @intCast(rva));
    lua.lua_setfield(L, tbl, "rva");

    pushCstrOrEmpty(L, if (st.method_get_name) |f| f(method) else null);
    lua.lua_setfield(L, tbl, "name");

    const mflags = if (st.method_get_flags) |f| f(method, null) else 0;
    lua.lua_pushinteger(L, @intCast(mflags));
    lua.lua_setfield(L, tbl, "flags");
    lua.lua_pushboolean(L, if ((mflags & il2cpp.api.METHOD_ATTRIBUTE_STATIC) != 0) 1 else 0);
    lua.lua_setfield(L, tbl, "isStatic");
    lua.lua_pushboolean(L, if ((mflags & il2cpp.api.METHOD_ATTRIBUTE_VIRTUAL) != 0) 1 else 0);
    lua.lua_setfield(L, tbl, "isVirtual");
    lua.lua_pushboolean(L, if ((mflags & il2cpp.api.METHOD_ATTRIBUTE_ABSTRACT) != 0) 1 else 0);
    lua.lua_setfield(L, tbl, "isAbstract");

    const rty = if (st.method_get_return_type) |f| f(method) else null;
    const rkind = st.classifyType(rty);
    const rkind_s = returnKindStr(rkind);
    lua.lua_pushlstring(L, rkind_s.ptr, rkind_s.len);
    lua.lua_setfield(L, tbl, "returnKind");

    const rtype_name = st.readTypeNameAlloc(allocator, rty) catch null;
    if (rtype_name) |rn| {
        defer allocator.free(rn);
        lua.lua_pushlstring(L, rn.ptr, rn.len);
    } else {
        lua.lua_pushstring(L, "void");
    }
    lua.lua_setfield(L, tbl, "returnType");

    var is_ret_enum = false;
    if (rty != null and rkind == .valuetype and st.class_from_type != null and st.class_is_enum != null) {
        if (st.class_from_type.?(rty.?)) |rk| {
            is_ret_enum = st.class_is_enum.?(rk);
        }
    }
    lua.lua_pushboolean(L, if (is_ret_enum) 1 else 0);
    lua.lua_setfield(L, tbl, "isReturnEnum");

    const pcount = if (st.method_get_param_count) |f| f(method) else 0;
    lua.lua_pushinteger(L, @intCast(pcount));
    lua.lua_setfield(L, tbl, "paramCount");

    lua.lua_createtable(L, @intCast(pcount), 0);
    const params_tbl = lua.lua_gettop(L);
    for (0..pcount) |pi| {
        lua.lua_createtable(L, 0, 3);
        const ptbl = lua.lua_gettop(L);

        const pty = if (st.method_get_param) |f| f(method, @intCast(pi)) else null;
        const pk = st.classifyType(pty);
        const pks = returnKindStr(pk);
        lua.lua_pushlstring(L, pks.ptr, pks.len);
        lua.lua_setfield(L, ptbl, "kind");

        const ptname = st.readTypeNameAlloc(allocator, pty) catch null;
        if (ptname) |tn| {
            defer allocator.free(tn);
            lua.lua_pushlstring(L, tn.ptr, tn.len);
        } else {
            lua.lua_pushstring(L, "object");
        }
        lua.lua_setfield(L, ptbl, "type");

        const pname = cstrSpan(if (st.method_get_param_name) |f| f(method, @intCast(pi)) else null);
        if (pname.len > 0) {
            lua.lua_pushlstring(L, pname.ptr, pname.len);
        } else {
            var pbuf: [24]u8 = undefined;
            const auto_n = std.fmt.bufPrint(&pbuf, "p{d}", .{pi}) catch "p";
            lua.lua_pushlstring(L, auto_n.ptr, auto_n.len);
        }
        lua.lua_setfield(L, ptbl, "name");

        lua.lua_rawseti(L, params_tbl, @intCast(pi + 1));
    }
    lua.lua_setfield(L, tbl, "params");
}

fn pushFieldInfoTable(
    L: ?*lua.lua_State,
    st: *const il2cpp.api.Il2CppApi,
    field: *anyopaque,
    is_enum_cls: bool,
) void {
    const allocator = std.heap.page_allocator;
    lua.lua_createtable(L, 0, 10);
    const tbl = lua.lua_gettop(L);

    _ = helpers.pushPtrRaw(L, @intFromPtr(field));
    lua.lua_setfield(L, tbl, "ptr");

    pushCstrOrEmpty(L, if (st.field_get_name) |f| f(field) else null);
    lua.lua_setfield(L, tbl, "name");

    const fflags = if (st.field_get_flags) |f| f(field) else 0;
    const foff = if (st.field_get_offset) |f| f(field) else 0;
    const is_static = (fflags & il2cpp.api.FIELD_ATTRIBUTE_STATIC) != 0;
    const is_literal = (fflags & il2cpp.api.FIELD_ATTRIBUTE_LITERAL) != 0;
    const is_readonly = (fflags & il2cpp.api.FIELD_ATTRIBUTE_INIT_ONLY) != 0;

    lua.lua_pushinteger(L, @intCast(fflags));
    lua.lua_setfield(L, tbl, "flags");
    lua.lua_pushinteger(L, @intCast(foff));
    lua.lua_setfield(L, tbl, "offset");
    lua.lua_pushboolean(L, if (is_static) 1 else 0);
    lua.lua_setfield(L, tbl, "isStatic");
    lua.lua_pushboolean(L, if (is_literal) 1 else 0);
    lua.lua_setfield(L, tbl, "isLiteral");
    lua.lua_pushboolean(L, if (is_readonly) 1 else 0);
    lua.lua_setfield(L, tbl, "isReadOnly");

    const fty = if (st.field_get_type) |f| f(field) else null;
    const fkind = st.classifyType(fty);
    const fks = returnKindStr(fkind);
    lua.lua_pushlstring(L, fks.ptr, fks.len);
    lua.lua_setfield(L, tbl, "kind");

    const ftname = st.readTypeNameAlloc(allocator, fty) catch null;
    if (ftname) |tn| {
        defer allocator.free(tn);
        lua.lua_pushlstring(L, tn.ptr, tn.len);
    } else {
        lua.lua_pushstring(L, "object");
    }
    lua.lua_setfield(L, tbl, "type");

    if (is_enum_cls and is_static) {
        var ev: i64 = 0;
        if (st.field_static_get_value) |sget| {
            sget(field, @ptrCast(&ev));
        }
        lua.lua_pushinteger(L, @intCast(ev));
        lua.lua_setfield(L, tbl, "enumValue");
    }
}

// ==================== C 导出原语 ====================

/// Il2Cpp.init([lib_name = "libil2cpp.so"]) -> bool
fn l_init(L: ?*lua.lua_State) callconv(.c) c_int {
    var lib_name: ?[]const u8 = null;
    if (!lua.lua_isnoneornil(L, 1)) {
        var len: usize = 0;
        const ptr = lua.luaL_checklstring(L, 1, &len);
        lib_name = ptr[0..len];
    }
    const ok = il2cpp.api.init(lib_name);
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    return 1;
}

fn l_is_ready(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushboolean(L, if (il2cpp.api.state.ready) 1 else 0);
    return 1;
}

fn l_mod_base(L: ?*lua.lua_State) callconv(.c) c_int {
    if (!il2cpp.api.state.ready or il2cpp.api.state.mod_base == 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    return helpers.pushPtrRaw(L, il2cpp.api.state.mod_base);
}

fn l_raw_assemblies(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const dom = st.domain_get.?() orelse {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    var count: usize = 0;
    const asms = st.domain_get_assemblies.?(dom, &count) orelse {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };

    lua.lua_createtable(L, @intCast(count), 0);
    const arr = lua.lua_gettop(L);
    var out_idx: c_int = 1;
    for (0..count) |i| {
        const assembly = asms[i] orelse continue;
        const image = st.assembly_get_image.?(assembly) orelse continue;
        lua.lua_createtable(L, 0, 5);
        const item = lua.lua_gettop(L);

        pushCstrOrEmpty(L, st.image_get_name.?(image));
        lua.lua_setfield(L, item, "name");

        if (st.image_get_filename) |fn_f| {
            pushCstrOrEmpty(L, fn_f(image));
        } else {
            lua.lua_pushstring(L, "");
        }
        lua.lua_setfield(L, item, "filename");

        _ = helpers.pushPtrRaw(L, @intFromPtr(assembly));
        lua.lua_setfield(L, item, "assembly");

        _ = helpers.pushPtrRaw(L, @intFromPtr(image));
        lua.lua_setfield(L, item, "image");

        const cc = if (st.image_get_class_count) |fn_cc| fn_cc(image) else 0;
        lua.lua_pushinteger(L, @intCast(cc));
        lua.lua_setfield(L, item, "classCount");

        lua.lua_rawseti(L, arr, out_idx);
        out_idx += 1;
    }
    return 1;
}

fn matchImageName(img_name: []const u8, query: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(img_name, query)) return true;
    // 支持不带 .dll 后缀匹配（如 "Assembly-CSharp" 匹配 "Assembly-CSharp.dll"）
    const stem = if (std.mem.endsWith(u8, img_name, ".dll")) img_name[0 .. img_name.len - 4] else img_name;
    return std.ascii.eqlIgnoreCase(stem, query);
}

fn findImageByName(st: *const il2cpp.api.Il2CppApi, query: []const u8) ?*anyopaque {
    const dom = st.domain_get.?() orelse return null;
    var count: usize = 0;
    const asms = st.domain_get_assemblies.?(dom, &count) orelse return null;
    for (0..count) |i| {
        const a = asms[i] orelse continue;
        const img = st.assembly_get_image.?(a) orelse continue;
        const iname = cstrSpan(st.image_get_name.?(img));
        if (matchImageName(iname, query)) return img;
    }
    return null;
}

fn dupeCstr(allocator: std.mem.Allocator, s: []const u8) ![:0]u8 {
    const buf = try allocator.allocSentinel(u8, s.len, 0);
    @memcpy(buf[0..s.len], s);
    return buf;
}

/// Il2Cpp._findClass(ns, name, [image_name]) -> Ptr | nil
fn l_find_class(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const fn_cfn = st.class_from_name orelse {
        lua.lua_pushnil(L);
        return 1;
    };

    var ns_len: usize = 0;
    const ns_ptr = lua.luaL_checklstring(L, 1, &ns_len);
    var name_len: usize = 0;
    const name_ptr = lua.luaL_checklstring(L, 2, &name_len);

    const allocator = std.heap.page_allocator;
    const c_ns = dupeCstr(allocator, ns_ptr[0..ns_len]) catch {
        lua.lua_pushnil(L);
        return 1;
    };
    defer allocator.free(c_ns);
    const c_name = dupeCstr(allocator, name_ptr[0..name_len]) catch {
        lua.lua_pushnil(L);
        return 1;
    };
    defer allocator.free(c_name);

    if (!lua.lua_isnoneornil(L, 3)) {
        var ilen: usize = 0;
        const iptr = lua.luaL_checklstring(L, 3, &ilen);
        const img = findImageByName(st, iptr[0..ilen]) orelse {
            lua.lua_pushnil(L);
            return 1;
        };
        if (fn_cfn(img, c_ns.ptr, c_name.ptr)) |klass| {
            return helpers.pushPtrRaw(L, @intFromPtr(klass));
        }
        lua.lua_pushnil(L);
        return 1;
    }

    const dom = st.domain_get.?() orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    var count: usize = 0;
    const asms = st.domain_get_assemblies.?(dom, &count) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    for (0..count) |i| {
        const a = asms[i] orelse continue;
        const img = st.assembly_get_image.?(a) orelse continue;
        if (fn_cfn(img, c_ns.ptr, c_name.ptr)) |klass| {
            return helpers.pushPtrRaw(L, @intFromPtr(klass));
        }
    }
    lua.lua_pushnil(L);
    return 1;
}

/// Il2Cpp._classInfo(cls_ptr) -> table
fn l_class_info(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    if (!memory.io.isMapped(addr, @sizeOf(usize))) {
        lua.lua_pushnil(L);
        return 1;
    }
    pushClassSummary(L, st, @ptrFromInt(addr));
    return 1;
}

/// Il2Cpp._enumClasses([image_or_filter]) -> { summary_tbl, ... }
fn l_enum_classes(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    var filter: ?[]const u8 = null;
    if (!lua.lua_isnoneornil(L, 1)) {
        var flen: usize = 0;
        const fptr = lua.luaL_checklstring(L, 1, &flen);
        if (flen > 0) filter = fptr[0..flen];
    }

    lua.lua_createtable(L, 0, 0);
    const arr = lua.lua_gettop(L);

    const get_count = st.image_get_class_count orelse return 1;
    const get_cls = st.image_get_class orelse return 1;
    const dom = st.domain_get.?() orelse return 1;
    var acount: usize = 0;
    const asms = st.domain_get_assemblies.?(dom, &acount) orelse return 1;

    var exact_img: ?*anyopaque = null;
    if (filter) |flt| {
        exact_img = findImageByName(st, flt);
    }

    var out_idx: c_int = 1;
    for (0..acount) |ai| {
        const a = asms[ai] orelse continue;
        const img = st.assembly_get_image.?(a) orelse continue;
        if (exact_img != null and exact_img.? != img) continue;

        const img_name = cstrSpan(st.image_get_name.?(img));
        const img_sub = if (filter) |flt| containsCI(img_name, flt) else true;
        const cc = get_count(img);
        for (0..cc) |ci| {
            const klass = get_cls(img, ci) orelse continue;
            if (exact_img == null and filter != null and !img_sub) {
                const flt = filter.?;
                const cn = cstrSpan(if (st.class_get_name) |f| f(klass) else null);
                const cns = cstrSpan(if (st.class_get_namespace) |f| f(klass) else null);
                if (!containsCI(cn, flt) and !containsCI(cns, flt)) continue;
            }
            pushClassSummary(L, st, klass);
            lua.lua_rawseti(L, arr, out_idx);
            out_idx += 1;
        }
    }
    return 1;
}

/// Il2Cpp._classMethods(cls_ptr) -> { method_tbl, ... }
fn l_class_methods(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid class ptr");
    const klass: *anyopaque = @ptrFromInt(addr);

    lua.lua_createtable(L, 0, 0);
    const arr = lua.lua_gettop(L);
    const get_methods = st.class_get_methods orelse return 1;

    var iter: ?*anyopaque = null;
    var out_idx: c_int = 1;
    while (get_methods(klass, &iter)) |method| {
        pushMethodInfoTable(L, st, method);
        lua.lua_rawseti(L, arr, out_idx);
        out_idx += 1;
    }
    return 1;
}

/// Il2Cpp._classMethod(cls_ptr, name, [argc = -1]) -> method_tbl | nil
fn l_class_method(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid class ptr");
    const klass: *anyopaque = @ptrFromInt(addr);
    var mlen: usize = 0;
    const mptr = lua.luaL_checklstring(L, 2, &mlen);
    const target_name = mptr[0..mlen];
    const argc: i32 = if (!lua.lua_isnoneornil(L, 3)) @intCast(lua.luaL_checkinteger(L, 3)) else -1;

    if (st.class_get_method_from_name) |fn_gmn| {
        const allocator = std.heap.page_allocator;
        const c_mname = dupeCstr(allocator, target_name) catch {
            lua.lua_pushnil(L);
            return 1;
        };
        defer allocator.free(c_mname);
        if (fn_gmn(klass, c_mname.ptr, argc)) |m| {
            pushMethodInfoTable(L, st, m);
            return 1;
        }
    }

    if (st.class_get_methods) |get_methods| {
        var iter: ?*anyopaque = null;
        while (get_methods(klass, &iter)) |m| {
            const mn = cstrSpan(if (st.method_get_name) |f| f(m) else null);
            if (!std.mem.eql(u8, mn, target_name)) continue;
            if (argc >= 0) {
                const pc = if (st.method_get_param_count) |f| f(m) else 0;
                if (@as(i32, @intCast(pc)) != argc) continue;
            }
            pushMethodInfoTable(L, st, m);
            return 1;
        }
    }
    lua.lua_pushnil(L);
    return 1;
}

/// Il2Cpp._classFields(cls_ptr) -> { field_tbl, ... }
fn l_class_fields(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid class ptr");
    const klass: *anyopaque = @ptrFromInt(addr);

    lua.lua_createtable(L, 0, 0);
    const arr = lua.lua_gettop(L);
    const get_fields = st.class_get_fields orelse return 1;
    const is_enum = if (st.class_is_enum) |f| f(klass) else false;

    var iter: ?*anyopaque = null;
    var out_idx: c_int = 1;
    while (get_fields(klass, &iter)) |field| {
        pushFieldInfoTable(L, st, field, is_enum);
        lua.lua_rawseti(L, arr, out_idx);
        out_idx += 1;
    }
    return 1;
}

/// Il2Cpp._classField(cls_ptr, name) -> field_tbl | nil
fn l_class_field(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid class ptr");
    const klass: *anyopaque = @ptrFromInt(addr);
    var flen: usize = 0;
    const fptr = lua.luaL_checklstring(L, 2, &flen);
    const target_name = fptr[0..flen];
    const is_enum = if (st.class_is_enum) |f| f(klass) else false;

    if (st.class_get_field_from_name) |fn_gffn| {
        const allocator = std.heap.page_allocator;
        const c_fname = dupeCstr(allocator, target_name) catch {
            lua.lua_pushnil(L);
            return 1;
        };
        defer allocator.free(c_fname);
        if (fn_gffn(klass, c_fname.ptr)) |fld| {
            pushFieldInfoTable(L, st, fld, is_enum);
            return 1;
        }
    }

    if (st.class_get_fields) |get_fields| {
        var iter: ?*anyopaque = null;
        while (get_fields(klass, &iter)) |fld| {
            const fname = cstrSpan(if (st.field_get_name) |f| f(fld) else null);
            if (std.mem.eql(u8, fname, target_name)) {
                pushFieldInfoTable(L, st, fld, is_enum);
                return 1;
            }
        }
    }
    lua.lua_pushnil(L);
    return 1;
}

fn pushTypedRawValue(
    L: ?*lua.lua_State,
    st: *const il2cpp.api.Il2CppApi,
    kind: []const u8,
    raw_bytes: *const [8]u8,
) void {
    if (std.mem.eql(u8, kind, "bool")) {
        lua.lua_pushboolean(L, if (raw_bytes[0] != 0) 1 else 0);
    } else if (std.mem.eql(u8, kind, "int8")) {
        const v: i8 = @bitCast(raw_bytes[0]);
        lua.lua_pushinteger(L, @intCast(v));
    } else if (std.mem.eql(u8, kind, "uint8")) {
        lua.lua_pushinteger(L, @intCast(raw_bytes[0]));
    } else if (std.mem.eql(u8, kind, "int16")) {
        const v = std.mem.readInt(i16, raw_bytes[0..2], .little);
        lua.lua_pushinteger(L, @intCast(v));
    } else if (std.mem.eql(u8, kind, "uint16")) {
        const v = std.mem.readInt(u16, raw_bytes[0..2], .little);
        lua.lua_pushinteger(L, @intCast(v));
    } else if (std.mem.eql(u8, kind, "int32")) {
        const v = std.mem.readInt(i32, raw_bytes[0..4], .little);
        lua.lua_pushinteger(L, @intCast(v));
    } else if (std.mem.eql(u8, kind, "uint32")) {
        const v = std.mem.readInt(u32, raw_bytes[0..4], .little);
        lua.lua_pushinteger(L, @intCast(v));
    } else if (std.mem.eql(u8, kind, "int64")) {
        const v = std.mem.readInt(i64, raw_bytes[0..8], .little);
        lua.lua_pushinteger(L, @intCast(v));
    } else if (std.mem.eql(u8, kind, "uint64")) {
        const v = std.mem.readInt(u64, raw_bytes[0..8], .little);
        if (v > @as(u64, @intCast(std.math.maxInt(lua.lua_Integer)))) {
            lua.lua_pushnumber(L, @floatFromInt(v));
        } else {
            lua.lua_pushinteger(L, @intCast(v));
        }
    } else if (std.mem.eql(u8, kind, "float32")) {
        const bits = std.mem.readInt(u32, raw_bytes[0..4], .little);
        const f: f32 = @bitCast(bits);
        lua.lua_pushnumber(L, @floatCast(f));
    } else if (std.mem.eql(u8, kind, "float64")) {
        const bits = std.mem.readInt(u64, raw_bytes[0..8], .little);
        const d: f64 = @bitCast(bits);
        lua.lua_pushnumber(L, d);
    } else if (std.mem.eql(u8, kind, "string")) {
        const ptr_val: usize = @truncate(std.mem.readInt(u64, raw_bytes[0..8], .little));
        if (ptr_val == 0) {
            lua.lua_pushnil(L);
            return;
        }
        const allocator = std.heap.page_allocator;
        if (st.readManagedStringAlloc(allocator, ptr_val) catch null) |utf8| {
            defer allocator.free(utf8);
            lua.lua_pushlstring(L, utf8.ptr, utf8.len);
        } else {
            lua.lua_pushnil(L);
        }
    } else {
        const ptr_val: usize = @truncate(std.mem.readInt(u64, raw_bytes[0..8], .little));
        _ = helpers.pushPtrRaw(L, ptr_val);
    }
}

fn luaArgToRawBytes(
    L: ?*lua.lua_State,
    st: *const il2cpp.api.Il2CppApi,
    idx: c_int,
    kind: []const u8,
) [8]u8 {
    var out: [8]u8 = @splat(0);
    if (std.mem.eql(u8, kind, "bool")) {
        const b: u8 = if (lua.lua_isboolean(L, idx))
            (if (lua.lua_toboolean(L, idx) != 0) 1 else 0)
        else
            (if (lua.lua_tointeger(L, idx) != 0) 1 else 0);
        out[0] = b;
    } else if (std.mem.eql(u8, kind, "float32")) {
        const f: f32 = @floatCast(lua.luaL_checknumber(L, idx));
        const bits: u32 = @bitCast(f);
        std.mem.writeInt(u32, out[0..4], bits, .little);
    } else if (std.mem.eql(u8, kind, "float64")) {
        const d: f64 = lua.luaL_checknumber(L, idx);
        const bits: u64 = @bitCast(d);
        std.mem.writeInt(u64, out[0..8], bits, .little);
    } else if (std.mem.eql(u8, kind, "string")) {
        var ptr_val: usize = 0;
        if (lua.lua_type(L, idx) == lua.LUA_TSTRING) {
            if (st.string_new) |fn_sn| {
                var slen: usize = 0;
                const sptr = lua.lua_tolstring(L, idx, &slen);
                const allocator = std.heap.page_allocator;
                if (dupeCstr(allocator, sptr[0..slen])) |cs| {
                    defer allocator.free(cs);
                    if (fn_sn(cs.ptr)) |il_str| {
                        ptr_val = @intFromPtr(il_str);
                    }
                } else |_| {}
            }
        } else if (!lua.lua_isnil(L, idx)) {
            ptr_val = helpers.checkAddr(L, idx) orelse 0;
        }
        std.mem.writeInt(u64, out[0..8], @intCast(ptr_val), .little);
    } else if (std.mem.eql(u8, kind, "int8") or std.mem.eql(u8, kind, "int16") or std.mem.eql(u8, kind, "int32") or std.mem.eql(u8, kind, "int64")) {
        const iv: i64 = @intCast(lua.luaL_checkinteger(L, idx));
        std.mem.writeInt(i64, out[0..8], iv, .little);
    } else if (std.mem.eql(u8, kind, "uint8") or std.mem.eql(u8, kind, "uint16") or std.mem.eql(u8, kind, "uint32") or std.mem.eql(u8, kind, "uint64")) {
        const n = lua.luaL_checknumber(L, idx);
        const uv: u64 = if (n < 0) @bitCast(@as(i64, @intFromFloat(n))) else @intFromFloat(n);
        std.mem.writeInt(u64, out[0..8], uv, .little);
    } else {
        const ptr_val = helpers.checkAddr(L, idx) orelse 0;
        std.mem.writeInt(u64, out[0..8], @intCast(ptr_val), .little);
    }
    return out;
}

/// Il2Cpp._fieldGet(field_ptr, obj_ptr_or_nil, kind_str) -> value
fn l_field_get(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const fld_addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid field ptr");
    const field: *anyopaque = @ptrFromInt(fld_addr);
    const obj_addr = if (lua.lua_isnoneornil(L, 2)) 0 else (helpers.checkAddr(L, 2) orelse 0);
    var klen: usize = 0;
    const kptr = lua.luaL_checklstring(L, 3, &klen);
    const kind = kptr[0..klen];

    var buf: [8]u8 = @splat(0);
    if (obj_addr == 0) {
        const sget = st.field_static_get_value orelse return lua.luaL_error(L, "il2cpp_field_static_get_value unavailable");
        sget(field, @ptrCast(&buf));
    } else {
        if (st.field_get_value) |fget| {
            fget(@ptrFromInt(obj_addr), field, @ptrCast(&buf));
        } else if (st.field_get_offset) |foff| {
            const off = foff(field);
            _ = memory.io.readBytesSafe(obj_addr + off, &buf);
        } else {
            return lua.luaL_error(L, "il2cpp_field_get_value unavailable");
        }
    }
    pushTypedRawValue(L, st, kind, &buf);
    return 1;
}

/// Il2Cpp._fieldSet(field_ptr, obj_ptr_or_nil, val, kind_str) -> void
fn l_field_set(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const fld_addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid field ptr");
    const field: *anyopaque = @ptrFromInt(fld_addr);
    const obj_addr = if (lua.lua_isnoneornil(L, 2)) 0 else (helpers.checkAddr(L, 2) orelse 0);
    var klen: usize = 0;
    const kptr = lua.luaL_checklstring(L, 4, &klen);
    const kind = kptr[0..klen];

    var raw = luaArgToRawBytes(L, st, 3, kind);
    // 注意 il2cpp_field_set_value 对引用类型要求传入 *Il2CppObject（即 ptr 本身），对值类型传入 &val
    const is_ref = std.mem.eql(u8, kind, "string") or std.mem.eql(u8, kind, "object");
    const value_arg: *anyopaque = if (is_ref) blk: {
        const p: usize = @truncate(std.mem.readInt(u64, raw[0..8], .little));
        if (p == 0) return lua.luaL_error(L, "cannot set null reference via value helper");
        break :blk @ptrFromInt(p);
    } else @ptrCast(&raw);

    if (obj_addr == 0) {
        const sset = st.field_static_set_value orelse return lua.luaL_error(L, "il2cpp_field_static_set_value unavailable");
        sset(field, value_arg);
    } else {
        if (st.field_set_value) |fset| {
            fset(@ptrFromInt(obj_addr), field, value_arg);
        } else if (st.field_get_offset) |foff| {
            const off = foff(field);
            const write_sz: usize = if (std.mem.eql(u8, kind, "bool") or std.mem.eql(u8, kind, "int8") or std.mem.eql(u8, kind, "uint8"))
                1
            else if (std.mem.eql(u8, kind, "int16") or std.mem.eql(u8, kind, "uint16"))
                2
            else if (std.mem.eql(u8, kind, "int32") or std.mem.eql(u8, kind, "uint32") or std.mem.eql(u8, kind, "float32"))
                4
            else
                @sizeOf(usize);
            _ = memory.io.writeBytes(obj_addr + off, raw[0..write_sz]);
        } else {
            return lua.luaL_error(L, "il2cpp_field_set_value unavailable");
        }
    }
    return 0;
}

/// Il2Cpp._invoke(method_ptr, obj_ptr_or_nil, return_kind, param_kinds_tbl, args_tbl)
fn l_invoke(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const fn_inv = st.runtime_invoke orelse return lua.luaL_error(L, "il2cpp_runtime_invoke unavailable");
    const m_addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid method ptr");
    const method: *anyopaque = @ptrFromInt(m_addr);
    const obj: ?*anyopaque = if (lua.lua_isnoneornil(L, 2))
        null
    else if (helpers.checkAddr(L, 2)) |oa|
        (if (oa == 0) null else @ptrFromInt(oa))
    else
        null;

    var rklen: usize = 0;
    const rkptr = lua.luaL_checklstring(L, 3, &rklen);
    const ret_kind = rkptr[0..rklen];

    lua.luaL_checktype(L, 4, lua.LUA_TTABLE);
    lua.luaL_checktype(L, 5, lua.LUA_TTABLE);

    const pcount = lua.lua_objlen(L, 4);
    if (pcount > 16) return lua.luaL_error(L, "too many arguments (max 16)");

    var storage: [16][8]u8 = @splat(@splat(0));
    var param_ptrs: [16]?*anyopaque = @splat(null);

    for (0..pcount) |pi| {
        lua.lua_rawgeti(L, 4, @intCast(pi + 1));
        var pklen: usize = 0;
        const pkptr = lua.lua_tolstring(L, -1, &pklen);
        const pkind = if (pkptr != null) pkptr[0..pklen] else "pointer";

        lua.lua_rawgeti(L, 5, @intCast(pi + 1));
        storage[pi] = luaArgToRawBytes(L, st, lua.lua_gettop(L), pkind);

        if (std.mem.eql(u8, pkind, "string") or std.mem.eql(u8, pkind, "object")) {
            const pval: usize = @truncate(std.mem.readInt(u64, storage[pi][0..8], .little));
            param_ptrs[pi] = if (pval == 0) null else @ptrFromInt(pval);
        } else {
            param_ptrs[pi] = @ptrCast(&storage[pi]);
        }
        lua.lua_pop(L, 2);
    }

    var exc: ?*anyopaque = null;
    const params_arg: ?[*]?*anyopaque = if (pcount > 0) @ptrCast(&param_ptrs) else null;
    const ret = fn_inv(method, obj, params_arg, &exc);

    if (exc) |e| {
        var msg_buf: [512]u8 = @splat(0);
        if (st.format_exception) |fe| {
            fe(e, &msg_buf, @intCast(msg_buf.len - 1));
            const end = std.mem.indexOfScalar(u8, &msg_buf, 0) orelse msg_buf.len - 1;
            if (end > 0) {
                return lua.luaL_error(L, "IL2CPP exception: %s", @as([*:0]const u8, @ptrCast(&msg_buf)));
            }
        }
        return lua.luaL_error(L, "IL2CPP runtime exception at 0x%llx", @as(u64, @intFromPtr(e)));
    }

    if (std.mem.eql(u8, ret_kind, "void") or ret == null) {
        lua.lua_pushnil(L);
        return 1;
    }

    if (std.mem.eql(u8, ret_kind, "string")) {
        const allocator = std.heap.page_allocator;
        if (st.readManagedStringAlloc(allocator, @intFromPtr(ret.?)) catch null) |utf8| {
            defer allocator.free(utf8);
            lua.lua_pushlstring(L, utf8.ptr, utf8.len);
        } else {
            lua.lua_pushnil(L);
        }
        return 1;
    }

    if (std.mem.eql(u8, ret_kind, "object")) {
        return helpers.pushPtrRaw(L, @intFromPtr(ret.?));
    }

    // 基本类型由 il2cpp_runtime_invoke 装箱返回，先 unbox 再按类型解码
    const unboxed_ptr: ?*anyopaque = if (st.object_unbox) |ub|
        ub(ret.?)
    else
        @ptrFromInt(@intFromPtr(ret.?) + @sizeOf(usize) * 2);

    if (unboxed_ptr == null) {
        return helpers.pushPtrRaw(L, @intFromPtr(ret.?));
    }

    var raw_ret: [8]u8 = @splat(0);
    _ = memory.io.readBytesSafe(@intFromPtr(unboxed_ptr.?), &raw_ret);
    if (std.mem.eql(u8, ret_kind, "valuetype")) {
        // 未标注细分类型时也默认返 Ptr（枚举由 Lua 层按需转 int 或调用 unbox）
        return helpers.pushPtrRaw(L, @intFromPtr(ret.?));
    }
    pushTypedRawValue(L, st, ret_kind, &raw_ret);
    return 1;
}

/// Il2Cpp.string(utf8) -> Ptr(Il2CppString*)
fn l_string_new(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const fn_sn = st.string_new orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    var len: usize = 0;
    const sptr = lua.luaL_checklstring(L, 1, &len);
    const allocator = std.heap.page_allocator;
    const cs = dupeCstr(allocator, sptr[0..len]) catch {
        lua.lua_pushnil(L);
        return 1;
    };
    defer allocator.free(cs);
    const il_str = fn_sn(cs.ptr) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtrRaw(L, @intFromPtr(il_str));
}

/// Il2Cpp.readString(ptr) -> string | nil
fn l_read_string(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = &il2cpp.api.state;
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const allocator = std.heap.page_allocator;
    if (st.readManagedStringAlloc(allocator, addr) catch null) |utf8| {
        defer allocator.free(utf8);
        lua.lua_pushlstring(L, utf8.ptr, utf8.len);
        return 1;
    }
    lua.lua_pushnil(L);
    return 1;
}

/// Il2Cpp.objectNew(cls_ptr) -> Ptr
fn l_object_new(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const fn_on = st.object_new orelse return lua.luaL_error(L, "il2cpp_object_new unavailable");
    const addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid class ptr");
    const obj = fn_on(@ptrFromInt(addr)) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtrRaw(L, @intFromPtr(obj));
}

fn l_object_class(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = &il2cpp.api.state;
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    if (!memory.io.isMapped(addr, @sizeOf(usize))) {
        lua.lua_pushnil(L);
        return 1;
    }
    if (st.ready) {
        if (st.object_get_class) |ogc| {
            if (ogc(@ptrFromInt(addr))) |k| {
                return helpers.pushPtrRaw(L, @intFromPtr(k));
            }
        }
    }
    const kptr = memory.io.readVal(usize, addr) orelse 0;
    if (kptr == 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    return helpers.pushPtrRaw(L, kptr);
}

fn l_set_method_pointer(L: ?*lua.lua_State) callconv(.c) c_int {
    const m_addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid method ptr");
    const new_ptr = helpers.checkAddr(L, 2) orelse return lua.luaL_error(L, "invalid new pointer");
    const old_ptr = il2cpp.api.methodGetPointer(m_addr);
    const ok = il2cpp.api.methodSetPointer(m_addr, new_ptr);
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    _ = helpers.pushPtrRaw(L, old_ptr);
    return 2;
}

fn l_patch_vtable(L: ?*lua.lua_State) callconv(.c) c_int {
    const k_addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid class ptr");
    const m_addr = helpers.checkAddr(L, 2) orelse return lua.luaL_error(L, "invalid method ptr");
    const old_ptr = if (lua.lua_isnoneornil(L, 3)) il2cpp.api.methodGetPointer(m_addr) else (helpers.checkAddr(L, 3) orelse 0);
    const new_ptr = helpers.checkAddr(L, 4) orelse return lua.luaL_error(L, "invalid new pointer");

    const slot = il2cpp.api.classPatchVTable(k_addr, m_addr, old_ptr, new_ptr);
    if (slot == 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    return helpers.pushPtrRaw(L, slot);
}

fn l_find_metadata(L: ?*lua.lua_State) callconv(.c) c_int {
    const info = il2cpp.metadata.findMetadata() orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_createtable(L, 0, 4);
    const tbl = lua.lua_gettop(L);
    _ = helpers.pushPtrRaw(L, info.addr);
    lua.lua_setfield(L, tbl, "addr");
    lua.lua_pushinteger(L, @intCast(info.size));
    lua.lua_setfield(L, tbl, "size");
    lua.lua_pushinteger(L, @intCast(info.version));
    lua.lua_setfield(L, tbl, "version");
    const hint = info.pathHint();
    lua.lua_pushlstring(L, hint.ptr, hint.len);
    lua.lua_setfield(L, tbl, "pathHint");
    return 1;
}

/// Il2Cpp.dumpMetadata(out_path) -> table | (nil, err)
fn l_dump_metadata(L: ?*lua.lua_State) callconv(.c) c_int {
    var plen: usize = 0;
    const pptr = lua.luaL_checklstring(L, 1, &plen);
    const out_path = pptr[0..plen];

    const info = il2cpp.metadata.findMetadata() orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "decrypted global-metadata header (0xFAB11BAF) not found in memory");
        return 2;
    };
    if (!il2cpp.metadata.writeBytesToFile(out_path, info.addr, info.size)) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "failed to write metadata file");
        return 2;
    }

    lua.lua_createtable(L, 0, 5);
    const tbl = lua.lua_gettop(L);
    _ = helpers.pushPtrRaw(L, info.addr);
    lua.lua_setfield(L, tbl, "addr");
    lua.lua_pushinteger(L, @intCast(info.size));
    lua.lua_setfield(L, tbl, "size");
    lua.lua_pushinteger(L, @intCast(info.version));
    lua.lua_setfield(L, tbl, "version");
    const hint = info.pathHint();
    lua.lua_pushlstring(L, hint.ptr, hint.len);
    lua.lua_setfield(L, tbl, "pathHint");
    lua.lua_pushlstring(L, out_path.ptr, out_path.len);
    lua.lua_setfield(L, tbl, "outPath");
    return 1;
}

/// Il2Cpp.dumpCs([out_path], [filter]) -> string | (true, len) | (nil, err)
fn l_dump_cs(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    var out_path: ?[]const u8 = null;
    if (!lua.lua_isnoneornil(L, 1)) {
        var plen: usize = 0;
        const pptr = lua.luaL_checklstring(L, 1, &plen);
        if (plen > 0) out_path = pptr[0..plen];
    }
    var filter: ?[]const u8 = null;
    if (!lua.lua_isnoneornil(L, 2)) {
        var flen: usize = 0;
        const fptr = lua.luaL_checklstring(L, 2, &flen);
        if (flen > 0) filter = fptr[0..flen];
    }

    const allocator = std.heap.page_allocator;
    const cs = il2cpp.dumper.generateDumpCsAlloc(allocator, st, filter) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "out of memory generating dump.cs");
        return 2;
    };
    defer allocator.free(cs);

    if (out_path) |path| {
        if (!il2cpp.dumper.writeTextFile(path, cs)) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "failed to write dump.cs file");
            return 2;
        }
        lua.lua_pushboolean(L, 1);
        lua.lua_pushinteger(L, @intCast(cs.len));
        return 2;
    }

    lua.lua_pushlstring(L, cs.ptr, cs.len);
    return 1;
}

/// Il2Cpp._classDumpCs(cls_ptr) -> string
fn l_class_dump_cs(L: ?*lua.lua_State) callconv(.c) c_int {
    const st = ensureReadyOrError(L);
    const addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid class ptr");
    const allocator = std.heap.page_allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);

    il2cpp.dumper.appendClassDumpCs(allocator, &out, st, @ptrFromInt(addr)) catch {
        lua.lua_pushstring(L, "");
        return 1;
    };
    lua.lua_pushlstring(L, out.items.ptr, out.items.len);
    return 1;
}

/// Il2Cpp._choose(cls_ptr, [limit = 64]) -> { Ptr, ... }
fn l_choose(L: ?*lua.lua_State) callconv(.c) c_int {
    const kaddr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid class ptr");
    const limit: usize = if (!lua.lua_isnoneornil(L, 2))
        @intCast(@max(@as(isize, 1), @as(isize, @intCast(lua.luaL_checkinteger(L, 2)))))
    else
        64;

    const allocator = std.heap.page_allocator;
    const list = il2cpp.instances.findInstancesAlloc(allocator, kaddr, limit) catch {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    defer allocator.free(list);

    lua.lua_createtable(L, @intCast(list.len), 0);
    const arr = lua.lua_gettop(L);
    for (list, 0..) |obj_addr, i| {
        _ = helpers.pushPtrRaw(L, obj_addr);
        lua.lua_rawseti(L, arr, @intCast(i + 1));
    }
    return 1;
}

fn l_light_ptr(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlightuserdata(L, if (addr == 0) null else @ptrFromInt(addr));
    return 1;
}

// ==================== Lua OO 与 libtool 风格快捷包装 ====================

const LUA_IL2CPP_OO_SCRIPT =
    \\local Il2Cpp = ...
    \\local Native = require("Native")
    \\local Log = require("Log")
    \\local Sys = require("Sys")
    \\local ffi = require("ffi")
    \\
    \\local ClassMT = {}
    \\ClassMT.__index = ClassMT
    \\
    \\local MethodMT = {}
    \\MethodMT.__index = MethodMT
    \\
    \\local FieldMT = {}
    \\FieldMT.__index = FieldMT
    \\
    \\local ObjectMT = {}
    \\ObjectMT.__index = ObjectMT
    \\
    \\local ImageMT = {}
    \\ImageMT.__index = ImageMT
    \\
    \\local wrapClass, wrapMethod, wrapField, wrapObject, wrapImage
    \\
    \\local function unwrapPtr(v)
    \\    if v == nil then return nil end
    \\    if type(v) == "table" and v.ptr ~= nil then return v.ptr end
    \\    return v
    \\end
    \\
    \\local function encodeRetvalUsize(kind, val)
    \\    if val == nil then return 0 end
    \\    if kind == "string" and type(val) == "string" then
    \\        local s = Il2Cpp.string(val)
    \\        return s or 0
    \\    end
    \\    if type(val) == "boolean" then
    \\        return val and 1 or 0
    \\    end
    \\    return unwrapPtr(val) or 0
    \\end
    \\
    \\local function decodeAttachRetval(kind, retval)
    \\    if kind == "void" then return nil end
    \\    if kind == "bool" then return retval:toInt32() ~= 0 end
    \\    if kind == "int8" or kind == "int16" or kind == "int32" then return retval:toInt32() end
    \\    if kind == "uint8" or kind == "uint16" or kind == "uint32" or kind == "int64" or kind == "uint64" then return retval:toInt() end
    \\    if kind == "float32" then return retval:toFloat() end
    \\    if kind == "float64" then return retval:toDouble() end
    \\    if kind == "string" then return Il2Cpp.readString(retval:toPtr()) end
    \\    return retval:toPtr()
    \\end
    \\
    \\local function applyLeaveReplace(kind, retval, val)
    \\    if kind == "float32" then
    \\        retval:replaceFloat(tonumber(val) or 0)
    \\    elseif kind == "float64" then
    \\        retval:replaceDouble(tonumber(val) or 0)
    \\    elseif kind == "string" then
    \\        if type(val) == "string" then
    \\            retval:replace(Il2Cpp.string(val) or 0)
    \\        else
    \\            retval:replace(unwrapPtr(val) or 0)
    \\        end
    \\    else
    \\        retval:replace(encodeRetvalUsize(kind, val))
    \\    end
    \\end
    \\
    \\-- -------- Image --------
    \\wrapImage = function(raw)
    \\    if not raw then return nil end
    \\    return setmetatable(raw, ImageMT)
    \\end
    \\
    \\function ImageMT:__tostring()
    \\    return string.format("Il2CppImage<%s>(classes=%d)", self.name or "?", self.classCount or 0)
    \\end
    \\
    \\function ImageMT:class(ns_or_name, name)
    \\    return Il2Cpp.class(ns_or_name, name, self.name)
    \\end
    \\
    \\function ImageMT:classes(filter)
    \\    local list = Il2Cpp._enumClasses(self.name)
    \\    local out = {}
    \\    for _, info in ipairs(list) do
    \\        if not filter or filter == "" or
    \\           info.fullName:lower():find(filter:lower(), 1, true) then
    \\            out[#out + 1] = wrapClass(info)
    \\        end
    \\    end
    \\    return out
    \\end
    \\
    \\-- -------- Field --------
    \\wrapField = function(raw, owner_cls)
    \\    if not raw then return nil end
    \\    raw.class = owner_cls
    \\    return setmetatable(raw, FieldMT)
    \\end
    \\
    \\function FieldMT:__tostring()
    \\    return string.format("Il2CppField<%s %s @ 0x%x>", self.type or "?", self.name or "?", self.offset or 0)
    \\end
    \\
    \\function FieldMT:get(obj)
    \\    if self.isStatic then
    \\        return Il2Cpp._fieldGet(self.ptr, nil, self.kind)
    \\    end
    \\    local ptr = unwrapPtr(obj)
    \\    assert(ptr ~= nil, "instance field:get(obj) requires target object")
    \\    return Il2Cpp._fieldGet(self.ptr, ptr, self.kind)
    \\end
    \\
    \\function FieldMT:set(obj_or_val, val)
    \\    if self.isStatic then
    \\        local v = (val ~= nil) and val or obj_or_val
    \\        Il2Cpp._fieldSet(self.ptr, nil, v, self.kind)
    \\        return
    \\    end
    \\    local ptr = unwrapPtr(obj_or_val)
    \\    assert(ptr ~= nil, "instance field:set(obj, val) requires target object")
    \\    Il2Cpp._fieldSet(self.ptr, ptr, val, self.kind)
    \\end
    \\
    \\-- -------- Method --------
    \\wrapMethod = function(raw, owner_cls)
    \\    if not raw then return nil end
    \\    raw.class = owner_cls
    \\    return setmetatable(raw, MethodMT)
    \\end
    \\
    \\function MethodMT:__tostring()
    \\    local cname = self.class and self.class.name or "?"
    \\    return string.format("Il2CppMethod<%s.%s(%d) @ %s>", cname, self.name or "?", self.paramCount or 0, tostring(self.va))
    \\end
    \\
    \\function MethodMT:_checkVa()
    \\    if not self.va or self.va:isNull() then
    \\        error("method '" .. tostring(self.name) .. "' has null methodPointer (abstract or generic)")
    \\    end
    \\    return self.va
    \\end
    \\
    \\--- 一键静态 Patch 返回 bool（true / false）
    \\function MethodMT:retBool(val)
    \\    local va = self:_checkVa()
    \\    return Native.retBool(va, val ~= false)
    \\end
    \\
    \\--- 一键静态 Patch 返回整数（0..65535 或 u32）
    \\function MethodMT:retInt(val)
    \\    local va = self:_checkVa()
    \\    return Native.retInt(va, tonumber(val) or 0)
    \\end
    \\
    \\--- 一键静态 Patch 让方法立即空返回（RET）
    \\function MethodMT:nop()
    \\    local va = self:_checkVa()
    \\    local arch = Sys.arch()
    \\    local hex = "c0035fd6" -- arm64 RET
    \\    if arch == "x64" or arch == "ia32" or arch == "x86_64" or arch == "x86" then
    \\        hex = "c3"
    \\    elseif arch == "arm" then
    \\        local is_thumb = (va:toInt() % 2) == 1
    \\        hex = is_thumb and "7047" or "1eff2fe1"
    \\        if is_thumb then va = va:sub(1) end
    \\    end
    \\    return Native.patchHex(va, hex, true)
    \\end
    \\
    \\--- 按十六进制机器码直接打补丁（默认立即生效，传 autoApply = false 可延迟 :modify()）
    \\function MethodMT:patchHex(hex, autoApply)
    \\    local va = self:_checkVa()
    \\    return Native.patchHex(va, hex, autoApply)
    \\end
    \\
    \\--- 无 .text 侵入动态篡改返回值 / 回调替换（支持 bool/int/float/double/string/nil 或 callback(args, ctx)）
    \\function MethodMT:mock(val_or_fn)
    \\    local va = self:_checkVa()
    \\    local rkind = self.returnKind or "int32"
    \\
    \\    if type(val_or_fn) == "table" and (val_or_fn.onEnter or val_or_fn.onLeave) then
    \\        return va:attach(val_or_fn)
    \\    end
    \\
    \\    if type(val_or_fn) == "function" then
    \\        if rkind == "void" then
    \\            return va:attach({
    \\                onEnter = function(args, ctx)
    \\                    val_or_fn(args, ctx)
    \\                end,
    \\            })
    \\        end
    \\        return va:attach({
    \\            onLeave = function(retval, ctx)
    \\                local res = val_or_fn(retval, ctx)
    \\                if res ~= nil then
    \\                    applyLeaveReplace(rkind, retval, res)
    \\                end
    \\            end,
    \\        })
    \\    end
    \\
    \\    -- 浮点返回寄存器位于 s0/d0/xmm0，在 onEnter 跳过原体并在 onLeave 写入对应浮点寄存器
    \\    if rkind == "float32" or rkind == "float64" then
    \\        return va:attach({
    \\            onEnter = function(_, ctx)
    \\                ctx:skip(0)
    \\            end,
    \\            onLeave = function(retval)
    \\                applyLeaveReplace(rkind, retval, val_or_fn)
    \\            end,
    \\        })
    \\    end
    \\
    \\    return va:attach({
    \\        onEnter = function(_, ctx)
    \\            ctx:skip(encodeRetvalUsize(rkind, val_or_fn))
    \\        end,
    \\    })
    \\end
    \\
    \\function MethodMT:attach(opts_or_fn)
    \\    return self:_checkVa():attach(opts_or_fn)
    \\end
    \\
    \\function MethodMT:hook(sig, fake)
    \\    return self:_checkVa():hook(sig, fake)
    \\end
    \\
    \\--- 直接替换 MethodInfo->methodPointer（不改 .text、不插跳板）
    \\function MethodMT:setPointer(new_ptr)
    \\    local np = unwrapPtr(new_ptr)
    \\    local ok, old_ptr = Il2Cpp._setMethodPointer(self.ptr, np)
    \\    if ok then
    \\        self._orig_pointer = self._orig_pointer or old_ptr
    \\        self.va = Native.ptr(np)
    \\    end
    \\    return ok, old_ptr
    \\end
    \\
    \\function MethodMT:restorePointer()
    \\    if not self._orig_pointer then return false end
    \\    local ok = Il2Cpp._setMethodPointer(self.ptr, self._orig_pointer)
    \\    if ok then self.va = Native.ptr(self._orig_pointer) end
    \\    return ok
    \\end
    \\
    \\--- 通过修改所属 Il2CppClass 的 VTable 槽位完成多态/虚函数 Hook（绕过函数体与 methodPointer 检查）
    \\function MethodMT:hookVTable(sig, fake_fn)
    \\    assert(self.class ~= nil, "method missing owner class")
    \\    local old_va = self.va
    \\    local orig_cb = old_va and not old_va:isNull() and ffi.cast(sig, Il2Cpp._lightPtr(old_va)) or nil
    \\    local cb_cdata = ffi.cast(sig, function(...)
    \\        return fake_fn(orig_cb, ...)
    \\    end)
    \\    local fake_ptr = Native.ptr(cb_cdata)
    \\    local owner_cls = self.class
    \\    local m_ptr = self.ptr
    \\    local slot = Il2Cpp._patchVTable(owner_cls.ptr, m_ptr, old_va, fake_ptr)
    \\    if not slot then
    \\        cb_cdata:free()
    \\        return nil, "matching vtable slot not found on class"
    \\    end
    \\    local handle = {
    \\        slot = slot,
    \\        orig = orig_cb,
    \\        _cdata = cb_cdata,
    \\        _enabled = true,
    \\        _unhooked = false,
    \\    }
    \\    handle.isEnabled = function()
    \\        return (not handle._unhooked) and handle._enabled
    \\    end
    \\    handle.isUnhooked = function()
    \\        return handle._unhooked
    \\    end
    \\    handle.enable = function(self_or_val, maybe_val)
    \\        local val
    \\        if self_or_val == handle then val = maybe_val else val = self_or_val end
    \\        if val == nil then
    \\            return handle.isEnabled()
    \\        end
    \\        if handle._unhooked then return false end
    \\        local want = not not val
    \\        if want == handle._enabled then return true end
    \\        if want then
    \\            local patched = Il2Cpp._patchVTable(owner_cls.ptr, m_ptr, old_va, fake_ptr)
    \\            if not patched then return false end
    \\            handle.slot = patched
    \\            handle._enabled = true
    \\            return true
    \\        else
    \\            if old_va then
    \\                Il2Cpp._patchVTable(owner_cls.ptr, m_ptr, fake_ptr, old_va)
    \\            end
    \\            handle._enabled = false
    \\            return true
    \\        end
    \\    end
    \\    handle.unhook = function()
    \\        if handle._unhooked then return false end
    \\        if handle._enabled and handle.slot and old_va then
    \\            Il2Cpp._patchVTable(owner_cls.ptr, m_ptr, fake_ptr, old_va)
    \\        end
    \\        handle._enabled = false
    \\        handle._unhooked = true
    \\        if handle._cdata then
    \\            handle._cdata:free()
    \\            handle._cdata = nil
    \\        end
    \\        return true
    \\    end
    \\    if type(Splyra) == "table" and type(Splyra._register) == "function" then
    \\        Splyra._register("il2cpp_vtable", handle, tostring(owner_cls.fullName or owner_cls.name or "?") .. "." .. tostring(self.name or "?"))
    \\    end
    \\    return handle
    \\end
    \\
    \\--- 静态推导返回值所有可能（bool / Enum 全枚举项；其他类型提示配合 :observe() 采样）
    \\function MethodMT:possibleReturns()
    \\    if self.returnKind == "bool" then
    \\        return { kind = "bool", values = { false, true } }
    \\    end
    \\    if self.isReturnEnum and self.returnType then
    \\        local ecls = Il2Cpp.class(self.returnType)
    \\        if ecls then
    \\            return { kind = "enum", type = self.returnType, values = ecls:enumValues() }
    \\        end
    \\    end
    \\    return {
    \\        kind = self.returnKind,
    \\        type = self.returnType,
    \\        values = nil,
    \\        note = "non-finite type; call method:observe() or method:trace() to sample runtime values",
    \\    }
    \\end
    \\
    \\--- 运行时采样器 / 追踪器：统计去重后的全部返回值并可选实时打印调用
    \\function MethodMT:observe(opts)
    \\    opts = opts or {}
    \\    local va = self:_checkVa()
    \\    local rkind = self.returnKind or "unknown"
    \\    local should_log = (opts.log == true)
    \\    local cname = self.class and self.class.name or "?"
    \\    local mname = self.name or "?"
    \\    local seen = {}
    \\    local ordered = {}
    \\    local counts = {}
    \\
    \\    local hook = va:attach({
    \\        onEnter = opts.args and function(args, ctx)
    \\            if not self.isStatic then
    \\                ctx._this = args[0]
    \\            end
    \\        end or nil,
    \\        onLeave = function(retval, ctx)
    \\            local v = decodeAttachRetval(rkind, retval)
    \\            local key = tostring(v)
    \\            if not seen[key] then
    \\                seen[key] = true
    \\                ordered[#ordered + 1] = v
    \\                counts[key] = 1
    \\            else
    \\                counts[key] = counts[key] + 1
    \\            end
    \\            if should_log then
    \\                if ctx._this then
    \\                    Log.i(string.format("[Il2Cpp] %s.%s(this=%s) => %s", cname, mname, tostring(ctx._this), key))
    \\                else
    \\                    Log.i(string.format("[Il2Cpp] %s.%s() => %s", cname, mname, key))
    \\                end
    \\            end
    \\            if type(opts.onValue) == "function" then
    \\                opts.onValue(v, ctx)
    \\            end
    \\        end,
    \\    })
    \\
    \\    local obs = {
    \\        hook = hook,
    \\        values = function()
    \\            local copy = {}
    \\            for i, v in ipairs(ordered) do copy[i] = v end
    \\            return copy
    \\        end,
    \\        counts = function()
    \\            local copy = {}
    \\            for k, c in pairs(counts) do copy[k] = c end
    \\            return copy
    \\        end,
    \\        isEnabled = function()
    \\            return hook:isEnabled()
    \\        end,
    \\        isUnhooked = function()
    \\            return hook:isUnhooked()
    \\        end,
    \\        unhook = function()
    \\            return hook:unhook()
    \\        end,
    \\    }
    \\    obs.enable = function(self_or_val, maybe_val)
    \\        local val
    \\        if self_or_val == obs then val = maybe_val else val = self_or_val end
    \\        return hook:enable(val)
    \\    end
    \\    return obs
    \\end
    \\
    \\function MethodMT:trace(opts)
    \\    opts = opts or {}
    \\    if opts.log == nil then opts.log = true end
    \\    if opts.args == nil then opts.args = true end
    \\    return self:observe(opts)
    \\end
    \\
    \\--- 通过 il2cpp_runtime_invoke 线程安全反射调用（支持实例与静态方法、自动拆箱/string 转换）
    \\function MethodMT:invoke(obj_or_nil, ...)
    \\    local arg_obj = nil
    \\    local args
    \\    if self.isStatic then
    \\        -- 静态方法允许直接传 m:invoke(a, b) 或 m:invoke(nil, a, b)
    \\        if obj_or_nil == nil then
    \\            args = { ... }
    \\        else
    \\            args = { obj_or_nil, ... }
    \\        end
    \\    else
    \\        arg_obj = unwrapPtr(obj_or_nil)
    \\        assert(arg_obj ~= nil, "instance method:invoke(obj, ...) requires target object")
    \\        args = { ... }
    \\    end
    \\
    \\    local pkinds = {}
    \\    for i, p in ipairs(self.params or {}) do
    \\        pkinds[i] = p.kind or "pointer"
    \\    end
    \\    return Il2Cpp._invoke(self.ptr, arg_obj, self.returnKind or "pointer", pkinds, args)
    \\end
    \\
    \\function MethodMT:fn(sig)
    \\    return self:_checkVa():fn(sig)
    \\end
    \\
    \\function MethodMT:call(sig, ...)
    \\    return self:_checkVa():call(sig, ...)
    \\end
    \\
    \\-- -------- Class --------
    \\wrapClass = function(raw)
    \\    if not raw then return nil end
    \\    return setmetatable(raw, ClassMT)
    \\end
    \\
    \\function ClassMT:__tostring()
    \\    return string.format("Il2CppClass<%s>(%s)", self.fullName or self.name or "?", tostring(self.ptr))
    \\end
    \\
    \\function ClassMT:parent()
    \\    if not self.parentPtr then return nil end
    \\    return wrapClass(Il2Cpp._classInfo(self.parentPtr))
    \\end
    \\
    \\function ClassMT:method(name, argc)
    \\    local m = Il2Cpp._classMethod(self.ptr, name, argc)
    \\    if m then return wrapMethod(m, self) end
    \\    return nil
    \\end
    \\
    \\function ClassMT:methods(filter)
    \\    local list = Il2Cpp._classMethods(self.ptr)
    \\    local out = {}
    \\    for _, m in ipairs(list) do
    \\        if not filter or filter == "" or m.name:lower():find(filter:lower(), 1, true) then
    \\            out[#out + 1] = wrapMethod(m, self)
    \\        end
    \\    end
    \\    return out
    \\end
    \\
    \\function ClassMT:field(name)
    \\    local f = Il2Cpp._classField(self.ptr, name)
    \\    if f then return wrapField(f, self) end
    \\    return nil
    \\end
    \\
    \\function ClassMT:fields()
    \\    local list = Il2Cpp._classFields(self.ptr)
    \\    local out = {}
    \\    for i, f in ipairs(list) do
    \\        out[i] = wrapField(f, self)
    \\    end
    \\    return out
    \\end
    \\
    \\function ClassMT:static(name)
    \\    local f = self:field(name)
    \\    if not f then return nil end
    \\    return f:get()
    \\end
    \\
    \\function ClassMT:setStatic(name, val)
    \\    local f = assert(self:field(name), "field not found: " .. tostring(name))
    \\    f:set(val)
    \\end
    \\
    \\function ClassMT:enumValues()
    \\    local out = {}
    \\    for _, f in ipairs(Il2Cpp._classFields(self.ptr)) do
    \\        if f.isStatic and f.enumValue ~= nil then
    \\            out[f.name] = f.enumValue
    \\        end
    \\    end
    \\    return out
    \\end
    \\
    \\function ClassMT:new()
    \\    local ptr = Il2Cpp.objectNew(self.ptr)
    \\    return wrapObject(ptr, self)
    \\end
    \\
    \\function ClassMT:instances(limit)
    \\    return Il2Cpp.choose(self, limit)
    \\end
    \\
    \\function ClassMT:dumpCs()
    \\    return Il2Cpp._classDumpCs(self.ptr)
    \\end
    \\
    \\function ClassMT:info(opts)
    \\    opts = opts or {}
    \\    local limit = tonumber(opts.limit) or 20
    \\    local allFields = Il2Cpp._classFields(self.ptr) or {}
    \\    local allMethods = Il2Cpp._classMethods(self.ptr) or {}
    \\    local fieldsOut, methodsOut = {}, {}
    \\    local fCap = (limit > 0) and math.min(#allFields, limit) or #allFields
    \\    local mCap = (limit > 0) and math.min(#allMethods, limit) or #allMethods
    \\    for i = 1, fCap do
    \\        local f = allFields[i]
    \\        fieldsOut[i] = string.format("%s %s (offset=0x%x)", tostring(f.type), tostring(f.name), f.offset or 0)
    \\    end
    \\    for i = 1, mCap do
    \\        local m = allMethods[i]
    \\        methodsOut[i] = string.format("%s %s (params=%d)", tostring(m.returnType), tostring(m.name), m.paramCount or 0)
    \\    end
    \\    return {
    \\        name = self.name,
    \\        namespace = self.namespace,
    \\        fullName = self.fullName,
    \\        image = self.image,
    \\        parent = self.parent and self.parent.fullName or nil,
    \\        fieldCount = #allFields,
    \\        methodCount = #allMethods,
    \\        fields = fieldsOut,
    \\        methods = methodsOut,
    \\        truncated = (#allFields > fCap) or (#allMethods > mCap),
    \\    }
    \\end
    \\ClassMT.summary = ClassMT.info
    \\
    \\--- 批量追踪类下全部函数（可传入方法名子串过滤）
    \\function ClassMT:trace(opts_or_filter)
    \\    local opts = type(opts_or_filter) == "string" and { filter = opts_or_filter } or (opts_or_filter or {})
    \\    local filter = opts.filter
    \\    local handles = {}
    \\    for _, m in ipairs(self:methods(filter)) do
    \\        if m.va and not m.va:isNull() and not m.isAbstract then
    \\            local ok, h = pcall(function() return m:trace(opts) end)
    \\            if ok and h then
    \\                handles[#handles + 1] = { method = m.name, handle = h }
    \\            end
    \\        end
    \\    end
    \\    local group_unhooked = false
    \\    local th = { handles = handles }
    \\    th.isEnabled = function()
    \\        if group_unhooked then return false end
    \\        for _, item in ipairs(handles) do
    \\            if item.handle:isEnabled() then return true end
    \\        end
    \\        return false
    \\    end
    \\    th.isUnhooked = function()
    \\        if group_unhooked then return true end
    \\        for _, item in ipairs(handles) do
    \\            if not item.handle:isUnhooked() then return false end
    \\        end
    \\        return #handles > 0
    \\    end
    \\    th.enable = function(self_or_val, maybe_val)
    \\        local val
    \\        if self_or_val == th then val = maybe_val else val = self_or_val end
    \\        if val == nil then return th.isEnabled() end
    \\        if group_unhooked then return false end
    \\        local want = not not val
    \\        local allOk = (#handles > 0)
    \\        for _, item in ipairs(handles) do
    \\            if not item.handle:enable(want) then allOk = false end
    \\        end
    \\        return allOk
    \\    end
    \\    th.unhook = function()
    \\        if group_unhooked then return false end
    \\        local any = false
    \\        for _, item in ipairs(handles) do
    \\            if item.handle:unhook() then any = true end
    \\        end
    \\        group_unhooked = true
    \\        return any
    \\    end
    \\    return th
    \\end
    \\
    \\-- -------- Object --------
    \\wrapObject = function(ptr, known_cls)
    \\    if not ptr then return nil end
    \\    local cls = known_cls
    \\    if not cls then
    \\        local kptr = Il2Cpp._objectClass(ptr)
    \\        if kptr then cls = wrapClass(Il2Cpp._classInfo(kptr)) end
    \\    end
    \\    return setmetatable({ ptr = ptr, class = cls }, ObjectMT)
    \\end
    \\
    \\function ObjectMT:__tostring()
    \\    local cname = self.class and self.class.fullName or "?"
    \\    return string.format("Il2CppObject<%s>(%s)", cname, tostring(self.ptr))
    \\end
    \\
    \\function ObjectMT:_findField(name)
    \\    local cur = self.class
    \\    while cur do
    \\        local f = cur:field(name)
    \\        if f then return f end
    \\        cur = cur:parent()
    \\    end
    \\    return nil
    \\end
    \\
    \\function ObjectMT:_findMethod(name, argc)
    \\    local cur = self.class
    \\    while cur do
    \\        local m = cur:method(name, argc)
    \\        if m then return m end
    \\        cur = cur:parent()
    \\    end
    \\    return nil
    \\end
    \\
    \\function ObjectMT:get(field_name)
    \\    local f = assert(self:_findField(field_name), "field not found: " .. tostring(field_name))
    \\    return f:get(self.ptr)
    \\end
    \\
    \\function ObjectMT:set(field_name, val)
    \\    local f = assert(self:_findField(field_name), "field not found: " .. tostring(field_name))
    \\    f:set(self.ptr, val)
    \\end
    \\
    \\function ObjectMT:call(method_name, ...)
    \\    local n = select("#", ...)
    \\    local m = self:_findMethod(method_name, n) or self:_findMethod(method_name, -1)
    \\    assert(m ~= nil, "method not found: " .. tostring(method_name))
    \\    return m:invoke(self.ptr, ...)
    \\end
    \\
    \\-- -------- Il2Cpp 顶层模块方法 --------
    \\function Il2Cpp.assemblies()
    \\    local raw = Il2Cpp._assemblies()
    \\    local out = {}
    \\    for i, item in ipairs(raw) do
    \\        out[i] = wrapImage(item)
    \\    end
    \\    return out
    \\end
    \\
    \\function Il2Cpp.image(name)
    \\    local target = name:lower()
    \\    local target_no_dll = target:gsub("%.dll$", "")
    \\    for _, img in ipairs(Il2Cpp.assemblies()) do
    \\        local n = (img.name or ""):lower()
    \\        local stem = n:gsub("%.dll$", "")
    \\        if n == target or stem == target_no_dll then
    \\            return img
    \\        end
    \\    end
    \\    return nil
    \\end
    \\
    \\function Il2Cpp.classes(image_or_filter)
    \\    local list = Il2Cpp._enumClasses(image_or_filter)
    \\    local out = {}
    \\    for i, info in ipairs(list) do
    \\        out[i] = wrapClass(info)
    \\    end
    \\    return out
    \\end
    \\
    \\function Il2Cpp.class(ns_or_name, name, image_name)
    \\    if type(ns_or_name) == "table" and ns_or_name.ptr then
    \\        return ns_or_name
    \\    end
    \\    local ns, cname = "", ""
    \\    if name == nil then
    \\        local s = tostring(ns_or_name)
    \\        local last_dot = s:match("^.*()%.")
    \\        if last_dot then
    \\            ns = s:sub(1, last_dot - 1)
    \\            cname = s:sub(last_dot + 1)
    \\        else
    \\            cname = s
    \\        end
    \\    else
    \\        ns = tostring(ns_or_name or "")
    \\        cname = tostring(name)
    \\    end
    \\    local kptr = Il2Cpp._findClass(ns, cname, image_name)
    \\    if not kptr then return nil end
    \\    return wrapClass(Il2Cpp._classInfo(kptr))
    \\end
    \\
    \\function Il2Cpp.object(ptr)
    \\    return wrapObject(unwrapPtr(ptr))
    \\end
    \\
    \\function Il2Cpp.choose(cls_or_name, limit)
    \\    local cls = type(cls_or_name) == "string" and Il2Cpp.class(cls_or_name) or cls_or_name
    \\    if not cls then return {} end
    \\    local ptrs = Il2Cpp._choose(unwrapPtr(cls), limit or 64)
    \\    local out = {}
    \\    for i, p in ipairs(ptrs) do
    \\        out[i] = wrapObject(p, cls)
    \\    end
    \\    return out
    \\end
    \\
    \\--- 自动等待 libil2cpp.so 与 RootDomain 初始化完成后再执行回调（锁外定时轮询，绝不阻塞主线程/REPL/其他入口）
    \\function Il2Cpp.perform(fn, opts_or_lib)
    \\    assert(type(fn) == "function", "Il2Cpp.perform requires a callback function")
    \\    local lib_name = nil
    \\    local timeout_ms = 30000
    \\    local interval_ms = 80
    \\    if type(opts_or_lib) == "string" then
    \\        lib_name = opts_or_lib
    \\    elseif type(opts_or_lib) == "table" then
    \\        lib_name = opts_or_lib.lib
    \\        if opts_or_lib.timeoutMs then timeout_ms = tonumber(opts_or_lib.timeoutMs) or timeout_ms end
    \\        if opts_or_lib.intervalMs then interval_ms = math.max(10, tonumber(opts_or_lib.intervalMs) or interval_ms) end
    \\    end
    \\
    \\    if Il2Cpp.init(lib_name) then
    \\        return fn()
    \\    end
    \\
    \\    local elapsed = 0
    \\    local function poll()
    \\        if Il2Cpp.init(lib_name) then
    \\            local ok, err = xpcall(fn, debug.traceback)
    \\            if not ok then
    \\                Log.e("Il2Cpp.perform error:", err)
    \\            end
    \\            return
    \\        end
    \\        elapsed = elapsed + interval_ms
    \\        if elapsed < timeout_ms then
    \\            Sys.setTimeout(interval_ms, poll)
    \\        else
    \\            Log.w("Il2Cpp.perform timed out waiting for", lib_name or "libil2cpp.so")
    \\        end
    \\    end
    \\    Sys.setTimeout(interval_ms, poll)
    \\end
    \\
    \\return Il2Cpp
;

fn luaopen_il2cpp(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 24);
    const t_idx = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const entries = [_]Reg{
        .{ .name = "init", .func = l_init },
        .{ .name = "isReady", .func = l_is_ready },
        .{ .name = "modBase", .func = l_mod_base },
        .{ .name = "string", .func = l_string_new },
        .{ .name = "readString", .func = l_read_string },
        .{ .name = "objectNew", .func = l_object_new },
        .{ .name = "findMetadata", .func = l_find_metadata },
        .{ .name = "dumpMetadata", .func = l_dump_metadata },
        .{ .name = "dumpCs", .func = l_dump_cs },
        .{ .name = "_assemblies", .func = l_raw_assemblies },
        .{ .name = "_findClass", .func = l_find_class },
        .{ .name = "_classInfo", .func = l_class_info },
        .{ .name = "_enumClasses", .func = l_enum_classes },
        .{ .name = "_classMethods", .func = l_class_methods },
        .{ .name = "_classMethod", .func = l_class_method },
        .{ .name = "_classFields", .func = l_class_fields },
        .{ .name = "_classField", .func = l_class_field },
        .{ .name = "_fieldGet", .func = l_field_get },
        .{ .name = "_fieldSet", .func = l_field_set },
        .{ .name = "_invoke", .func = l_invoke },
        .{ .name = "_objectClass", .func = l_object_class },
        .{ .name = "_setMethodPointer", .func = l_set_method_pointer },
        .{ .name = "_patchVTable", .func = l_patch_vtable },
        .{ .name = "_classDumpCs", .func = l_class_dump_cs },
        .{ .name = "_choose", .func = l_choose },
        .{ .name = "_lightPtr", .func = l_light_ptr },
    };

    for (entries) |e| {
        lua.lua_pushcfunction(L, e.func);
        lua.lua_setfield(L, t_idx, e.name);
    }

    if (lua.luaL_loadbuffer(L, LUA_IL2CPP_OO_SCRIPT.ptr, LUA_IL2CPP_OO_SCRIPT.len, "@splyra/il2cpp.lua") == lua.LUA_OK) {
        lua.lua_pushvalue(L, t_idx);
        if (lua.lua_pcall(L, 1, 1, 0) == lua.LUA_OK) {
            lua.lua_replace(L, t_idx);
        } else {
            var elen: usize = 0;
            const eptr = lua.lua_tolstring(L, -1, &elen);
            const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "unknown";
            log.e(TAG, "Lua Il2Cpp wrapper init error: {s}", .{emsg});
            lua.lua_pop(L, 1);
        }
    } else {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const emsg: []const u8 = if (eptr != null) eptr[0..elen] else "unknown";
        log.e(TAG, "Lua Il2Cpp wrapper compile error: {s}", .{emsg});
        lua.lua_pop(L, 1);
    }

    return 1;
}

/// 在 package.preload["Il2Cpp"] 中注册 Il2Cpp 模块
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Il2Cpp", luaopen_il2cpp);
}
