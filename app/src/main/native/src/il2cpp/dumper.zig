const std = @import("std");
const api = @import("api.zig");
const bionic = @import("../head/bionic.zig");

fn containsCaseInsensitive(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var matched = true;
        for (0..needle.len) |j| {
            if (std.ascii.toLower(haystack[i + j]) != std.ascii.toLower(needle[j])) {
                matched = false;
                break;
            }
        }
        if (matched) return true;
    }
    return false;
}

fn cstrSpan(ptr: ?[*:0]const u8) []const u8 {
    return if (ptr) |p| std.mem.span(p) else "";
}

fn appendFmt(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    comptime fmt: []const u8,
    args: anytype,
) !void {
    var stack_buf: [2048]u8 = undefined;
    if (std.fmt.bufPrint(&stack_buf, fmt, args)) |slice| {
        try out.appendSlice(allocator, slice);
    } else |err| switch (err) {
        error.NoSpaceLeft => {
            const dyn = try std.fmt.allocPrint(allocator, fmt, args);
            defer allocator.free(dyn);
            try out.appendSlice(allocator, dyn);
        },
    }
}

pub fn appendClassDumpCs(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    st: *const api.Il2CppApi,
    klass: *anyopaque,
) !void {
    const cls_name = cstrSpan(if (st.class_get_name) |f| f(klass) else null);
    const cls_ns = cstrSpan(if (st.class_get_namespace) |f| f(klass) else null);
    const flags = if (st.class_get_flags) |f| f(klass) else 0;
    const is_enum = if (st.class_is_enum) |f| f(klass) else false;
    const is_valuetype = if (st.class_is_valuetype) |f| f(klass) else false;
    const is_iface = if (st.class_is_interface) |f| f(klass) else ((flags & api.TYPE_ATTRIBUTE_INTERFACE) != 0);

    try appendFmt(allocator, out, "// Namespace: {s}\n", .{cls_ns});

    const vis_mask = flags & 0x07;
    const vis_str: []const u8 = if (vis_mask == api.TYPE_ATTRIBUTE_PUBLIC or vis_mask == api.TYPE_ATTRIBUTE_NESTED_PUBLIC)
        "public "
    else
        "internal ";
    try out.appendSlice(allocator, vis_str);

    if (!is_enum and !is_iface) {
        if ((flags & api.TYPE_ATTRIBUTE_ABSTRACT) != 0 and (flags & api.TYPE_ATTRIBUTE_SEALED) != 0) {
            try out.appendSlice(allocator, "static ");
        } else if ((flags & api.TYPE_ATTRIBUTE_ABSTRACT) != 0) {
            try out.appendSlice(allocator, "abstract ");
        } else if ((flags & api.TYPE_ATTRIBUTE_SEALED) != 0 and !is_valuetype) {
            try out.appendSlice(allocator, "sealed ");
        }
    }

    const kind_str: []const u8 = if (is_enum)
        "enum "
    else if (is_iface)
        "interface "
    else if (is_valuetype)
        "struct "
    else
        "class ";
    try out.appendSlice(allocator, kind_str);
    try out.appendSlice(allocator, cls_name);

    if (st.class_get_parent) |get_parent| {
        if (get_parent(klass)) |parent| {
            const p_ns = cstrSpan(if (st.class_get_namespace) |fn_ns| fn_ns(parent) else null);
            const p_name = cstrSpan(if (st.class_get_name) |fn_n| fn_n(parent) else null);
            if (!is_enum and p_name.len > 0 and !(std.mem.eql(u8, p_ns, "System") and
                (std.mem.eql(u8, p_name, "Object") or std.mem.eql(u8, p_name, "ValueType"))))
            {
                if (p_ns.len > 0) {
                    try appendFmt(allocator, out, " : {s}.{s}", .{ p_ns, p_name });
                } else {
                    try appendFmt(allocator, out, " : {s}", .{p_name});
                }
            }
        }
    }
    try out.appendSlice(allocator, "\n{\n");

    // Fields
    if (st.class_get_fields) |get_fields| {
        var iter: ?*anyopaque = null;
        var has_fields = false;
        while (get_fields(klass, &iter)) |field| {
            if (!has_fields) {
                try out.appendSlice(allocator, "\t// Fields\n");
                has_fields = true;
            }
            const fname = cstrSpan(if (st.field_get_name) |fn_n| fn_n(field) else null);
            const fflags = if (st.field_get_flags) |fn_f| fn_f(field) else 0;
            const foff = if (st.field_get_offset) |fn_o| fn_o(field) else 0;
            const fty = if (st.field_get_type) |fn_t| fn_t(field) else null;
            const tname = try st.readTypeNameAlloc(allocator, fty);
            defer allocator.free(tname);

            const is_static = (fflags & api.FIELD_ATTRIBUTE_STATIC) != 0;
            const is_literal = (fflags & api.FIELD_ATTRIBUTE_LITERAL) != 0;
            const is_readonly = (fflags & api.FIELD_ATTRIBUTE_INIT_ONLY) != 0;

            if (is_enum and is_static) {
                var val_i64: i64 = 0;
                if (st.field_static_get_value) |sget| {
                    sget(field, @ptrCast(&val_i64));
                }
                try appendFmt(allocator, out, "\tpublic const {s} {s} = {d};\n", .{ cls_name, fname, val_i64 });
                continue;
            }

            const faccess: []const u8 = switch (fflags & api.FIELD_ATTRIBUTE_FIELD_ACCESS_MASK) {
                api.FIELD_ATTRIBUTE_PUBLIC => "public ",
                api.FIELD_ATTRIBUTE_FAMILY => "protected ",
                else => "private ",
            };
            try out.appendSlice(allocator, "\t");
            try out.appendSlice(allocator, faccess);
            if (is_literal) {
                try out.appendSlice(allocator, "const ");
            } else {
                if (is_static) try out.appendSlice(allocator, "static ");
                if (is_readonly) try out.appendSlice(allocator, "readonly ");
            }
            try appendFmt(allocator, out, "{s} {s}; // 0x{x}\n", .{ tname, fname, foff });
        }
    }

    // Methods
    if (st.class_get_methods) |get_methods| {
        var iter: ?*anyopaque = null;
        var has_methods = false;
        while (get_methods(klass, &iter)) |method| {
            if (!has_methods) {
                try out.appendSlice(allocator, "\n\t// Methods\n");
                has_methods = true;
            }
            const mname = cstrSpan(if (st.method_get_name) |fn_n| fn_n(method) else null);
            const mflags = if (st.method_get_flags) |fn_f| fn_f(method, null) else 0;
            const rty = if (st.method_get_return_type) |fn_r| fn_r(method) else null;
            const rname = try st.readTypeNameAlloc(allocator, rty);
            defer allocator.free(rname);

            const va = api.methodGetPointer(@intFromPtr(method));
            const rva = st.vaToRva(va);
            try appendFmt(allocator, out, "\t// RVA: 0x{x} VA: 0x{x}\n", .{ rva, va });

            const maccess: []const u8 = switch (mflags & api.METHOD_ATTRIBUTE_MEMBER_ACCESS_MASK) {
                api.METHOD_ATTRIBUTE_PUBLIC => "public ",
                api.METHOD_ATTRIBUTE_FAMILY => "protected ",
                else => "private ",
            };
            try out.appendSlice(allocator, "\t");
            try out.appendSlice(allocator, maccess);
            if ((mflags & api.METHOD_ATTRIBUTE_STATIC) != 0) try out.appendSlice(allocator, "static ");
            if ((mflags & api.METHOD_ATTRIBUTE_ABSTRACT) != 0)
                try out.appendSlice(allocator, "abstract ")
            else if ((mflags & api.METHOD_ATTRIBUTE_VIRTUAL) != 0)
                try out.appendSlice(allocator, "virtual ");

            try appendFmt(allocator, out, "{s} {s}(", .{ rname, mname });
            const pcount = if (st.method_get_param_count) |fn_pc| fn_pc(method) else 0;
            for (0..pcount) |pi| {
                if (pi > 0) try out.appendSlice(allocator, ", ");
                const pty = if (st.method_get_param) |fn_pt| fn_pt(method, @intCast(pi)) else null;
                const ptname = try st.readTypeNameAlloc(allocator, pty);
                defer allocator.free(ptname);
                const pname = cstrSpan(if (st.method_get_param_name) |fn_pn| fn_pn(method, @intCast(pi)) else null);
                if (pname.len > 0) {
                    try appendFmt(allocator, out, "{s} {s}", .{ ptname, pname });
                } else {
                    try appendFmt(allocator, out, "{s} p{d}", .{ ptname, pi });
                }
            }
            try out.appendSlice(allocator, ") { }\n");
        }
    }

    try out.appendSlice(allocator, "}\n\n");
}

pub fn generateDumpCsAlloc(
    allocator: std.mem.Allocator,
    st: *const api.Il2CppApi,
    filter_opt: ?[]const u8,
) ![]u8 {
    st.ensureThreadAttached();
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    const dom = st.domain_get.?() orelse return out.toOwnedSlice(allocator);
    var asm_count: usize = 0;
    const asms = st.domain_get_assemblies.?(dom, &asm_count) orelse return out.toOwnedSlice(allocator);

    for (0..asm_count) |ai| {
        const assembly = asms[ai] orelse continue;
        const image = st.assembly_get_image.?(assembly) orelse continue;
        const img_name = cstrSpan(st.image_get_name.?(image));
        const cls_count = if (st.image_get_class_count) |cc| cc(image) else 0;

        const img_matched = if (filter_opt) |flt| containsCaseInsensitive(img_name, flt) else true;
        if (filter_opt == null or img_matched) {
            try appendFmt(allocator, &out, "// Image {d}: {s} - {d}\n", .{ ai, img_name, cls_count });
        }

        const get_cls = st.image_get_class orelse continue;
        for (0..cls_count) |ci| {
            const klass = get_cls(image, ci) orelse continue;
            if (filter_opt) |flt| {
                if (!img_matched) {
                    const cn = cstrSpan(if (st.class_get_name) |f| f(klass) else null);
                    const ns = cstrSpan(if (st.class_get_namespace) |f| f(klass) else null);
                    if (!containsCaseInsensitive(cn, flt) and !containsCaseInsensitive(ns, flt)) {
                        continue;
                    }
                }
            }
            try appendClassDumpCs(allocator, &out, st, klass);
        }
    }

    return out.toOwnedSlice(allocator);
}

pub fn writeTextFile(out_path: []const u8, data: []const u8) bool {
    if (out_path.len == 0 or out_path.len >= 512) return false;
    var path_buf: [512]u8 = undefined;
    @memcpy(path_buf[0..out_path.len], out_path);
    path_buf[out_path.len] = 0;

    const fd = bionic.open(
        @ptrCast(&path_buf),
        bionic.O_WRONLY | bionic.O_CREAT | bionic.O_TRUNC,
        @as(c_uint, 0o644),
    );
    if (fd < 0) return false;
    defer _ = bionic.close(fd);

    var written: usize = 0;
    while (written < data.len) {
        const w = bionic.write(fd, @ptrCast(&data[written]), data.len - written);
        if (w <= 0) return false;
        written += @intCast(w);
    }
    return true;
}
