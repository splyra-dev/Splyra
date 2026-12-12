//! Native 模块中的 Ptr / Module 对象与内存/扫描/Patch Lua 绑定（挂载到 require("Native") 表下）
const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const module_registry = @import("../runtime/module_registry.zig");
const arm64_disasm = @import("../core/arm64_disasm.zig");
const memory = @import("../memory/mod.zig");
const helpers = @import("helpers.zig");

const PATCH_MT_NAME: [*:0]const u8 = "Splyra.MemoryPatch";

/// [-0, +0, -] 注册 Ptr / Module / MemoryPatch 元表并将全部函数挂载到 Native 表上
pub fn registerIntoTable(L: ?*lua.lua_State, t: c_int) void {
    ensurePtrMetatable(L);
    ensureModuleMetatable(L);
    ensurePatchMetatable(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        // 指针构造
        .{ .name = "ptr", .func = l_ptr },
        // 模块与映射
        .{ .name = "module", .func = l_module },
        .{ .name = "dumpModule", .func = l_dump_module },
        .{ .name = "base", .func = l_base },
        .{ .name = "modules", .func = l_modules },
        .{ .name = "maps", .func = l_maps },
        // 安全读取
        .{ .name = "readU8", .func = l_read_scalar(u8) },
        .{ .name = "readU16", .func = l_read_scalar(u16) },
        .{ .name = "readU32", .func = l_read_scalar(u32) },
        .{ .name = "readU64", .func = l_read_scalar(u64) },
        .{ .name = "readS32", .func = l_read_scalar(i32) },
        .{ .name = "readS64", .func = l_read_scalar(i64) },
        .{ .name = "readFloat", .func = l_read_scalar(f32) },
        .{ .name = "readDouble", .func = l_read_scalar(f64) },
        .{ .name = "readPtr", .func = l_read_ptr },
        .{ .name = "readBytes", .func = l_read_bytes },
        .{ .name = "readCString", .func = l_read_cstring },
        // 写入与权限
        .{ .name = "writeU8", .func = l_write_scalar(u8) },
        .{ .name = "writeU16", .func = l_write_scalar(u16) },
        .{ .name = "writeU32", .func = l_write_scalar(u32) },
        .{ .name = "writeU64", .func = l_write_scalar(u64) },
        .{ .name = "writeFloat", .func = l_write_scalar(f32) },
        .{ .name = "writeDouble", .func = l_write_scalar(f64) },
        .{ .name = "writeBytes", .func = l_write_bytes },
        .{ .name = "protect", .func = l_protect },
        // 补丁与特征码扫描
        .{ .name = "patchBytes", .func = l_patch_bytes },
        .{ .name = "patchHex", .func = l_patch_hex },
        .{ .name = "nop", .func = l_nop },
        .{ .name = "retBool", .func = l_ret_bool },
        .{ .name = "retInt", .func = l_ret_int },
        .{ .name = "scan", .func = l_scan },
        .{ .name = "scanAll", .func = l_scan_all },
        .{ .name = "scanMask", .func = l_scan_mask },
        .{ .name = "disasm", .func = l_disasm },
    };

    for (funcs) |entry| {
        lua.lua_pushcfunction(L, entry.func);
        lua.lua_setfield(L, t, entry.name);
    }
}

// ==================== Ptr Userdata 与链式方法 ====================
pub fn initPtrMetatable(L: ?*lua.lua_State) void {
    ensurePtrMetatable(L);
}

fn ensurePtrMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, helpers.PTR_MT_NAME) != 0) {
        const mt = lua.lua_gettop(L);

        lua.lua_pushcfunction(L, l_ptr_tostring);
        lua.lua_setfield(L, mt, "__tostring");
        lua.lua_pushcfunction(L, l_ptr_add_op);
        lua.lua_setfield(L, mt, "__add");
        lua.lua_pushcfunction(L, l_ptr_sub_op);
        lua.lua_setfield(L, mt, "__sub");
        lua.lua_pushcfunction(L, l_ptr_eq_op);
        lua.lua_setfield(L, mt, "__eq");

        lua.lua_createtable(L, 0, 32);
        const idx_tbl = lua.lua_gettop(L);
        const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
        const methods = [_]Reg{
            .{ .name = "offset", .func = l_ptr_offset },
            .{ .name = "addr", .func = l_addr },
            .{ .name = "toInt", .func = l_ptr_to_int },
            .{ .name = "isNull", .func = l_ptr_is_null },
            .{ .name = "readU8", .func = l_read_scalar(u8) },
            .{ .name = "readU16", .func = l_read_scalar(u16) },
            .{ .name = "readU32", .func = l_read_scalar(u32) },
            .{ .name = "readU64", .func = l_read_scalar(u64) },
            .{ .name = "readS32", .func = l_read_scalar(i32) },
            .{ .name = "readS64", .func = l_read_scalar(i64) },
            .{ .name = "readFloat", .func = l_read_scalar(f32) },
            .{ .name = "readDouble", .func = l_read_scalar(f64) },
            .{ .name = "readPtr", .func = l_read_ptr },
            .{ .name = "readBytes", .func = l_read_bytes },
            .{ .name = "readCString", .func = l_read_cstring },
            .{ .name = "writeU8", .func = l_write_scalar(u8) },
            .{ .name = "writeU16", .func = l_write_scalar(u16) },
            .{ .name = "writeU32", .func = l_write_scalar(u32) },
            .{ .name = "writeU64", .func = l_write_scalar(u64) },
            .{ .name = "writeFloat", .func = l_write_scalar(f32) },
            .{ .name = "writeDouble", .func = l_write_scalar(f64) },
            .{ .name = "writeBytes", .func = l_write_bytes },
            .{ .name = "protect", .func = l_protect },
            .{ .name = "patchBytes", .func = l_patch_bytes },
            .{ .name = "patchHex", .func = l_patch_hex },
            .{ .name = "nop", .func = l_nop },
            .{ .name = "retBool", .func = l_ret_bool },
            .{ .name = "retInt", .func = l_ret_int },
            .{ .name = "scan", .func = l_scan },
            .{ .name = "scanMask", .func = l_scan_mask },
            .{ .name = "disasm", .func = l_disasm },
        };
        for (methods) |m| {
            lua.lua_pushcfunction(L, m.func);
            lua.lua_setfield(L, idx_tbl, m.name);
        }
        lua.lua_setfield(L, mt, "__index");
    }
    lua.lua_pop(L, 1);
}

fn l_ptr_tostring(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse 0;
    var buf: [32]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "0x{x}", .{addr}) catch return 0;
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

fn l_ptr_to_int(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse 0;
    if (addr > @as(u64, @intCast(std.math.maxInt(lua.lua_Integer)))) {
        lua.lua_pushnumber(L, @floatFromInt(addr));
    } else {
        lua.lua_pushinteger(L, @intCast(addr));
    }
    return 1;
}

fn l_ptr_is_null(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse 0;
    lua.lua_pushboolean(L, if (addr == 0) 1 else 0);
    return 1;
}

fn l_ptr_add_op(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.luaL_testudata(L, 1, helpers.PTR_MT_NAME) != null) {
        const base = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid Ptr");
        const off: isize = @intCast(lua.luaL_checkinteger(L, 2));
        const res: usize = if (off >= 0) base +% @as(usize, @intCast(off)) else base -% @as(usize, @intCast(-off));
        return helpers.pushPtrRaw(L, res);
    }
    if (lua.luaL_testudata(L, 2, helpers.PTR_MT_NAME) != null) {
        const off: isize = @intCast(lua.luaL_checkinteger(L, 1));
        const base = helpers.checkAddr(L, 2) orelse return lua.luaL_error(L, "invalid Ptr");
        const res: usize = if (off >= 0) base +% @as(usize, @intCast(off)) else base -% @as(usize, @intCast(-off));
        return helpers.pushPtrRaw(L, res);
    }
    return lua.luaL_error(L, "invalid operands for Ptr addition");
}

fn l_ptr_sub_op(L: ?*lua.lua_State) callconv(.c) c_int {
    const a = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "arg #1 must be Ptr");
    if (lua.luaL_testudata(L, 2, helpers.PTR_MT_NAME) != null) {
        const b = helpers.checkAddr(L, 2) orelse return lua.luaL_error(L, "arg #2 must be Ptr");
        const diff: isize = @bitCast(a -% b);
        lua.lua_pushinteger(L, @intCast(diff));
        return 1;
    }
    const off: isize = @intCast(lua.luaL_checkinteger(L, 2));
    const res: usize = if (off >= 0) a -% @as(usize, @intCast(off)) else a +% @as(usize, @intCast(-off));
    return helpers.pushPtrRaw(L, res);
}

fn l_ptr_eq_op(L: ?*lua.lua_State) callconv(.c) c_int {
    const a = helpers.checkAddr(L, 1) orelse 0;
    const b = helpers.checkAddr(L, 2) orelse 0;
    lua.lua_pushboolean(L, if (a == b) 1 else 0);
    return 1;
}

// ==================== 指针工具函数 ====================
fn l_ptr(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid pointer/address");
    return helpers.pushPtrRaw(L, addr);
}

fn l_ptr_offset(L: ?*lua.lua_State) callconv(.c) c_int {
    const base = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "arg #1 must be pointer");
    const off: isize = @intCast(lua.luaL_checkinteger(L, 2));
    const res: usize = if (off >= 0) base +% @as(usize, @intCast(off)) else base -% @as(usize, @intCast(-off));
    return helpers.pushPtrRaw(L, res);
}

fn l_addr(L: ?*lua.lua_State) callconv(.c) c_int {
    return l_ptr_tostring(L);
}

// ==================== Module 对象 ====================
fn ensureModuleMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, helpers.MODULE_MT_NAME) != 0) {
        const mt = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_mod_tostring);
        lua.lua_setfield(L, mt, "__tostring");

        lua.lua_createtable(L, 0, 8);
        const idx_tbl = lua.lua_gettop(L);
        const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
        const methods = [_]Reg{
            .{ .name = "offset", .func = l_mod_offset },
            .{ .name = "scan", .func = l_mod_scan },
            .{ .name = "scanAll", .func = l_mod_scan_all },
            .{ .name = "symbol", .func = l_mod_symbol },
            .{ .name = "exports", .func = l_mod_exports },
            .{ .name = "imports", .func = l_mod_imports },
            .{ .name = "maps", .func = l_mod_maps },
            .{ .name = "dump", .func = l_dump_module },
        };
        for (methods) |m| {
            lua.lua_pushcfunction(L, m.func);
            lua.lua_setfield(L, idx_tbl, m.name);
        }
        lua.lua_setfield(L, mt, "__index");
    }
    lua.lua_pop(L, 1);
}

fn basenameSlice(path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |idx| {
        if (idx + 1 < path.len) return path[idx + 1 ..];
    }
    return path;
}

/// [-0, +1, -] 构造一个 Module Lua 表压栈（支持 start==0 的 APK 直映兜底场景）
pub fn pushModuleByData(
    L: ?*lua.lua_State,
    path: []const u8,
    start: usize,
    end: usize,
    explicit_handle: ?*anyopaque,
) void {
    ensureModuleMetatable(L);

    lua.lua_createtable(L, 0, 6);
    const tbl = lua.lua_gettop(L);

    const short_name = basenameSlice(path);
    lua.lua_pushlstring(L, short_name.ptr, short_name.len);
    lua.lua_setfield(L, tbl, "name");

    lua.lua_pushlstring(L, path.ptr, path.len);
    lua.lua_setfield(L, tbl, "path");

    if (start != 0) {
        _ = helpers.pushPtr(L, start);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, tbl, "base");

    if (end != 0) {
        _ = helpers.pushPtr(L, end);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, tbl, "endAddr");

    const mod_size = if (start != 0 and end > start) end - start else 0;
    lua.lua_pushinteger(L, @intCast(mod_size));
    lua.lua_setfield(L, tbl, "size");

    const h = explicit_handle orelse module_registry.findCachedHandle(path);
    if (h) |ptr| {
        lua.lua_pushlightuserdata(L, ptr);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, tbl, "handle");

    _ = lua.luaL_getmetatable(L, helpers.MODULE_MT_NAME);
    _ = lua.lua_setmetatable(L, tbl);
}

const ModuleRange = struct {
    path_buf: [256]u8 = undefined,
    path_len: usize = 0,
    start: usize = 0,
    end: usize = 0,
};

fn findModuleRange(query: []const u8) ?ModuleRange {
    if (query.len == 0) return null;

    if (memory.elf.findModule(query)) |m| {
        const p = m.name();
        var res = ModuleRange{ .start = m.start, .end = m.end };
        const copy_len = @min(p.len, res.path_buf.len);
        @memcpy(res.path_buf[0..copy_len], p[p.len - copy_len ..]);
        res.path_len = copy_len;
        return res;
    }

    const Ctx = struct {
        suffix: []const u8,
        min_start: usize = std.math.maxInt(usize),
        max_end: usize = 0,
        path_buf: [256]u8 = undefined,
        path_len: usize = 0,
        found: bool = false,

        fn onMap(self: *@This(), m: memory.maps.ProcMap) bool {
            const p = m.pathname();
            if (p.len > 0 and std.mem.endsWith(u8, p, self.suffix)) {
                self.found = true;
                if (m.start < self.min_start) self.min_start = m.start;
                if (m.end > self.max_end) self.max_end = m.end;
                if (self.path_len == 0) {
                    const copy_len = @min(p.len, self.path_buf.len);
                    @memcpy(self.path_buf[0..copy_len], p[p.len - copy_len ..]);
                    self.path_len = copy_len;
                }
            }
            return true;
        }
    };
    var ctx = Ctx{ .suffix = query };
    memory.maps.forEachMap(&ctx, Ctx.onMap);
    if (!ctx.found) return null;

    return .{
        .path_buf = ctx.path_buf,
        .path_len = ctx.path_len,
        .start = ctx.min_start,
        .end = ctx.max_end,
    };
}

/// [-0, +1, -] 按模块名/后缀查找并压入 Module 表（供 Native.module 与 immediate onLoad 使用）
pub fn pushModuleByQuery(L: ?*lua.lua_State, query: []const u8) bool {
    if (findModuleRange(query)) |r| {
        pushModuleByData(L, r.path_buf[0..r.path_len], r.start, r.end, null);
        return true;
    }
    if (module_registry.findCached(query)) |cached| {
        pushModuleByData(L, cached.path_buf[0..cached.path_len], 0, 0, cached.handle);
        return true;
    }
    return false;
}

/// [-0, +1, -] onLoad 回调专用的 Module 压栈：即使内存映射暂不可见，也确保构造出携带 path/handle 的非 nil Module
pub fn pushModuleForOnLoad(L: ?*lua.lua_State, so_name: []const u8, handle: ?*anyopaque) bool {
    if (findModuleRange(so_name)) |r| {
        pushModuleByData(L, r.path_buf[0..r.path_len], r.start, r.end, handle);
        return true;
    }
    pushModuleByData(L, so_name, 0, 0, handle);
    return true;
}

fn l_mod_tostring(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_getfield(L, 1, "name");
    var nlen: usize = 0;
    const nptr = lua.lua_tolstring(L, -1, &nlen);
    const mod_name = if (nptr != null) nptr[0..nlen] else "unknown";

    lua.lua_getfield(L, 1, "base");
    const base_addr = helpers.checkAddr(L, -1) orelse 0;

    lua.lua_getfield(L, 1, "size");
    const sz: usize = @intCast(@max(0, lua.lua_tointeger(L, -1)));
    lua.lua_pop(L, 3);

    var buf: [192]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "Module({s}, base=0x{x}, size=0x{x})", .{ mod_name, base_addr, sz }) catch return 0;
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

fn l_mod_offset(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "base");
    const base = helpers.checkAddr(L, -1) orelse {
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pop(L, 1);

    const off: isize = @intCast(lua.luaL_checkinteger(L, 2));
    const res: usize = if (off >= 0) base +% @as(usize, @intCast(off)) else base -% @as(usize, @intCast(-off));
    return helpers.pushPtrRaw(L, res);
}

fn getModPathField(L: ?*lua.lua_State, idx: c_int, buf: *[256]u8) ?[]const u8 {
    lua.luaL_checktype(L, idx, lua.LUA_TTABLE);
    lua.lua_getfield(L, idx, "path");
    defer lua.lua_pop(L, 1);
    var plen: usize = 0;
    const pptr = lua.lua_tolstring(L, -1, &plen);
    if (pptr == null or plen == 0) return null;
    const n = @min(plen, buf.len);
    @memcpy(buf[0..n], pptr[0..n]);
    return buf[0..n];
}

fn l_mod_scan(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [256]u8 = undefined;
    const mod_path = getModPathField(L, 1, &path_buf) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    var plen: usize = 0;
    const pptr = lua.luaL_checklstring(L, 2, &plen);
    const found = memory.scanner.findInModule(mod_path, pptr[0..plen]) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtr(L, found);
}

fn l_mod_scan_all(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [256]u8 = undefined;
    const mod_path = getModPathField(L, 1, &path_buf) orelse {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    var plen: usize = 0;
    const pptr = lua.luaL_checklstring(L, 2, &plen);

    const allocator = std.heap.page_allocator;
    const addrs = memory.scanner.findAllInModule(allocator, mod_path, pptr[0..plen]) catch {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    defer allocator.free(addrs);

    lua.lua_createtable(L, @intCast(addrs.len), 0);
    const tbl = lua.lua_gettop(L);
    for (addrs, 0..) |a, idx| {
        _ = helpers.pushPtr(L, a);
        lua.lua_rawseti(L, tbl, @intCast(idx + 1));
    }
    return 1;
}

fn l_mod_symbol(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    var slen: usize = 0;
    const sptr = lua.luaL_checklstring(L, 2, &slen);
    const sym_cstr: [*:0]const u8 = @ptrCast(sptr);

    lua.lua_getfield(L, 1, "handle");
    const cached_handle = lua.lua_touserdata(L, -1);
    lua.lua_pop(L, 1);

    var path_buf: [256]u8 = undefined;
    const mod_path = getModPathField(L, 1, &path_buf);

    const addr = helpers.resolveSymbolAddress(mod_path, cached_handle, sptr[0..slen], sym_cstr) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtr(L, addr);
}

fn l_mod_maps(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [256]u8 = undefined;
    const mod_path = getModPathField(L, 1, &path_buf) orelse {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    return pushMapsTable(L, mod_path);
}

fn readOptionalFilter(L: ?*lua.lua_State, idx: c_int) ?[]const u8 {
    if (lua.lua_isnoneornil(L, idx)) return null;
    var flen: usize = 0;
    const fptr = lua.luaL_checklstring(L, idx, &flen);
    return if (flen > 0) fptr[0..flen] else null;
}

fn l_mod_exports(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [256]u8 = undefined;
    const mod_path = getModPathField(L, 1, &path_buf) orelse {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    const filter = readOptionalFilter(L, 2);

    const allocator = std.heap.page_allocator;
    const items = memory.elf.enumerateExports(allocator, mod_path) catch {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    defer allocator.free(items);

    lua.lua_createtable(L, 0, 0);
    const arr = lua.lua_gettop(L);
    var out_idx: lua.lua_Integer = 1;
    for (items) |it| {
        const sname = it.name();
        if (filter) |f| {
            if (std.mem.indexOf(u8, sname, f) == null) continue;
        }
        lua.lua_createtable(L, 0, 3);
        const row = lua.lua_gettop(L);
        lua.lua_pushlstring(L, sname.ptr, sname.len);
        lua.lua_setfield(L, row, "name");
        _ = helpers.pushPtr(L, it.addr);
        lua.lua_setfield(L, row, "addr");
        lua.lua_pushinteger(L, @intCast(it.size));
        lua.lua_setfield(L, row, "size");
        lua.lua_rawseti(L, arr, @intCast(out_idx));
        out_idx += 1;
    }
    return 1;
}

fn l_mod_imports(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [256]u8 = undefined;
    const mod_path = getModPathField(L, 1, &path_buf) orelse {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    const filter = readOptionalFilter(L, 2);

    const allocator = std.heap.page_allocator;
    const items = memory.elf.enumerateImports(allocator, mod_path) catch {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    defer allocator.free(items);

    lua.lua_createtable(L, 0, 0);
    const arr = lua.lua_gettop(L);
    var out_idx: lua.lua_Integer = 1;
    for (items) |it| {
        const sname = it.name();
        if (filter) |f| {
            if (std.mem.indexOf(u8, sname, f) == null) continue;
        }
        lua.lua_createtable(L, 0, 3);
        const row = lua.lua_gettop(L);
        lua.lua_pushlstring(L, sname.ptr, sname.len);
        lua.lua_setfield(L, row, "name");
        _ = helpers.pushPtr(L, it.got_addr);
        lua.lua_setfield(L, row, "got");
        _ = helpers.pushPtr(L, it.target_addr);
        lua.lua_setfield(L, row, "target");
        lua.lua_rawseti(L, arr, @intCast(out_idx));
        out_idx += 1;
    }
    return 1;
}

// ==================== Native 模块查询入口 ====================
/// Native.module("libxxx.so") -> Module 对象或 nil
fn l_module(L: ?*lua.lua_State) callconv(.c) c_int {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    if (!pushModuleByQuery(L, ptr[0..len])) {
        lua.lua_pushnil(L);
    }
    return 1;
}

fn pushDumpError(L: ?*lua.lua_State, err: memory.elf.DumpError) c_int {
    const msg: [*:0]const u8 = switch (err) {
        error.ModuleNotFound => "module not found",
        error.EmptyRange => "module has empty memory range",
        error.TooLargeForMemory => "module too large (>64MB); pass an output path",
        error.OpenFailed => "failed to open file",
        error.WriteFailed => "failed to write output file",
        error.ReadFailed => "failed to read source file",
        error.OutOfMemory => "out of memory",
    };
    lua.lua_pushnil(L);
    lua.lua_pushstring(L, msg);
    return 2;
}

/// Native.dumpModule(nameOrModule, [outPathOrOpts]) / mod:dump([outPathOrOpts])
fn l_dump_module(L: ?*lua.lua_State) callconv(.c) c_int {
    var range: ModuleRange = .{};
    var has_range = false;

    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var len: usize = 0;
        const ptr = lua.luaL_checklstring(L, 1, &len);
        if (findModuleRange(ptr[0..len])) |r| {
            range = r;
            has_range = true;
        }
    } else if (lua.lua_istable(L, 1)) {
        var path_buf: [256]u8 = undefined;
        const path_slice = getModPathField(L, 1, &path_buf);
        if (path_slice) |ps| {
            const copy_len = @min(ps.len, range.path_buf.len);
            @memcpy(range.path_buf[0..copy_len], ps[0..copy_len]);
            range.path_len = copy_len;
        }

        lua.lua_getfield(L, 1, "base");
        const base = helpers.checkAddr(L, -1) orelse 0;
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 1, "endAddr");
        var end_addr = helpers.checkAddr(L, -1) orelse 0;
        lua.lua_pop(L, 1);

        if (end_addr == 0 and base != 0) {
            lua.lua_getfield(L, 1, "size");
            const sz: usize = @intCast(@max(0, lua.lua_tointeger(L, -1)));
            lua.lua_pop(L, 1);
            if (sz > 0) end_addr = base +% sz;
        }

        if (base != 0 and end_addr > base) {
            range.start = base;
            range.end = end_addr;
            has_range = true;
        } else if (path_slice) |ps| {
            if (findModuleRange(ps)) |r| {
                range = r;
                has_range = true;
            }
        }
    } else {
        return lua.luaL_error(L, "usage: Native.dumpModule(nameOrModule, [outPathOrOpts])");
    }

    if (!has_range) {
        return pushDumpError(L, error.ModuleNotFound);
    }

    var out_path: ?[]const u8 = null;
    var fix_elf = true;
    var from_disk = false;

    if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) {
        if (lua.lua_type(L, 2) == lua.LUA_TSTRING) {
            var olen: usize = 0;
            const optr = lua.luaL_checklstring(L, 2, &olen);
            if (olen > 0) out_path = optr[0..olen];
        } else if (lua.lua_istable(L, 2)) {
            lua.lua_getfield(L, 2, "path");
            if (lua.lua_isstring(L, -1) != 0) {
                var olen: usize = 0;
                const optr = lua.lua_tolstring(L, -1, &olen);
                if (optr != null and olen > 0) out_path = optr[0..olen];
            }
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "fixElf");
            if (!lua.lua_isnil(L, -1)) fix_elf = lua.lua_toboolean(L, -1) != 0;
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "fromDisk");
            if (!lua.lua_isnil(L, -1)) from_disk = lua.lua_toboolean(L, -1) != 0;
            lua.lua_pop(L, 1);
        } else {
            return lua.luaL_error(L, "arg #2 must be output path string or options table");
        }
    }

    const allocator = std.heap.page_allocator;
    const mod_path = range.path_buf[0..range.path_len];
    const mod_short = basenameSlice(mod_path);

    if (out_path) |op| {
        const op_z = memory.elf.dupeZ(allocator, op) catch return pushDumpError(L, error.OutOfMemory);
        defer allocator.free(op_z);

        const info = memory.elf.dumpRangeToFile(
            allocator,
            range.start,
            range.end,
            if (mod_path.len > 0) mod_path else null,
            op_z.ptr,
            fix_elf,
            from_disk,
        ) catch |err| return pushDumpError(L, err);

        lua.lua_createtable(L, 0, 7);
        const t = lua.lua_gettop(L);
        lua.lua_pushboolean(L, 1);
        lua.lua_setfield(L, t, "ok");
        lua.lua_pushlstring(L, op.ptr, op.len);
        lua.lua_setfield(L, t, "path");
        lua.lua_pushlstring(L, mod_short.ptr, mod_short.len);
        lua.lua_setfield(L, t, "module");
        if (info.base != 0) _ = helpers.pushPtr(L, info.base) else lua.lua_pushnil(L);
        lua.lua_setfield(L, t, "base");
        lua.lua_pushnumber(L, @floatFromInt(info.size));
        lua.lua_setfield(L, t, "size");
        lua.lua_pushnumber(L, @floatFromInt(info.readable_bytes));
        lua.lua_setfield(L, t, "readableBytes");
        lua.lua_pushboolean(L, if (info.fixed_elf) 1 else 0);
        lua.lua_setfield(L, t, "fixedElf");
        return 1;
    }

    const res = memory.elf.dumpRangeToBuffer(
        allocator,
        range.start,
        range.end,
        if (mod_path.len > 0) mod_path else null,
        fix_elf,
        from_disk,
    ) catch |err| return pushDumpError(L, err);
    defer allocator.free(res.data);

    lua.lua_pushlstring(L, res.data.ptr, res.data.len);
    lua.lua_createtable(L, 0, 6);
    const t = lua.lua_gettop(L);
    lua.lua_pushboolean(L, 1);
    lua.lua_setfield(L, t, "ok");
    lua.lua_pushlstring(L, mod_short.ptr, mod_short.len);
    lua.lua_setfield(L, t, "module");
    if (res.info.base != 0) _ = helpers.pushPtr(L, res.info.base) else lua.lua_pushnil(L);
    lua.lua_setfield(L, t, "base");
    lua.lua_pushnumber(L, @floatFromInt(res.info.size));
    lua.lua_setfield(L, t, "size");
    lua.lua_pushnumber(L, @floatFromInt(res.info.readable_bytes));
    lua.lua_setfield(L, t, "readableBytes");
    lua.lua_pushboolean(L, if (res.info.fixed_elf) 1 else 0);
    lua.lua_setfield(L, t, "fixedElf");
    return 2;
}

/// Native.base("libxxx.so", [offset])
fn l_base(L: ?*lua.lua_State) callconv(.c) c_int {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const name = ptr[0..len];
    const base = memory.elf.findModuleBase(name) orelse memory.maps.getLibraryBase(name) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) {
        const off: isize = @intCast(lua.luaL_checkinteger(L, 2));
        const res: usize = if (off >= 0) base +% @as(usize, @intCast(off)) else base -% @as(usize, @intCast(-off));
        return helpers.pushPtr(L, res);
    }
    return helpers.pushPtr(L, base);
}

fn l_modules(L: ?*lua.lua_State) callconv(.c) c_int {
    var filter: ?[]const u8 = null;
    if (!lua.lua_isnoneornil(L, 1)) {
        var flen: usize = 0;
        const fptr = lua.luaL_checklstring(L, 1, &flen);
        filter = fptr[0..flen];
    }

    const allocator = std.heap.page_allocator;
    const mods = memory.elf.enumerateModules(allocator, filter) catch {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    defer allocator.free(mods);

    lua.lua_createtable(L, @intCast(mods.len), 0);
    const arr = lua.lua_gettop(L);
    for (mods, 0..) |m, idx| {
        pushModuleByData(L, m.name(), m.start, m.end, null);
        lua.lua_rawseti(L, arr, @intCast(idx + 1));
    }
    return 1;
}

fn pushMapsTable(L: ?*lua.lua_State, filter: ?[]const u8) c_int {
    const allocator = std.heap.page_allocator;
    const list = memory.maps.getMaps(allocator, filter) catch {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    defer allocator.free(list);

    lua.lua_createtable(L, @intCast(list.len), 0);
    const arr = lua.lua_gettop(L);
    for (list, 0..) |m, idx| {
        lua.lua_createtable(L, 0, 5);
        const item = lua.lua_gettop(L);

        _ = helpers.pushPtr(L, m.start);
        lua.lua_setfield(L, item, "start");

        _ = helpers.pushPtr(L, m.end);
        lua.lua_setfield(L, item, "endAddr");

        lua.lua_pushinteger(L, @intCast(m.length()));
        lua.lua_setfield(L, item, "size");

        lua.lua_pushlstring(L, &m.perms, 4);
        lua.lua_setfield(L, item, "perms");

        const p = m.pathname();
        lua.lua_pushlstring(L, p.ptr, p.len);
        lua.lua_setfield(L, item, "path");

        lua.lua_rawseti(L, arr, @intCast(idx + 1));
    }
    return 1;
}

fn l_maps(L: ?*lua.lua_State) callconv(.c) c_int {
    var filter: ?[]const u8 = null;
    if (!lua.lua_isnoneornil(L, 1)) {
        var flen: usize = 0;
        const fptr = lua.luaL_checklstring(L, 1, &flen);
        filter = fptr[0..flen];
    }
    return pushMapsTable(L, filter);
}

// ==================== 安全读写与权限 ====================
fn l_read_scalar(comptime T: type) lua.lua_CFunction {
    return struct {
        fn call(L: ?*lua.lua_State) callconv(.c) c_int {
            const addr = helpers.checkAddr(L, 1) orelse {
                lua.lua_pushnil(L);
                return 1;
            };
            const val = memory.io.readVal(T, addr) orelse {
                lua.lua_pushnil(L);
                return 1;
            };
            switch (@typeInfo(T)) {
                .float => lua.lua_pushnumber(L, @floatCast(val)),
                .int => |info| {
                    if (info.signedness == .unsigned and @as(u64, val) > @as(u64, @intCast(std.math.maxInt(lua.lua_Integer)))) {
                        lua.lua_pushnumber(L, @floatFromInt(val));
                    } else {
                        lua.lua_pushinteger(L, @intCast(val));
                    }
                },
                else => unreachable,
            }
            return 1;
        }
    }.call;
}

fn l_read_ptr(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const val = memory.io.readVal(usize, addr) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtr(L, val);
}

fn l_read_bytes(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse return lua.luaL_error(L, "invalid address");
    const len_int = lua.luaL_checkinteger(L, 2);
    if (len_int <= 0 or len_int > 64 * 1024) {
        return lua.luaL_error(L, "length must be 1..65536");
    }
    const len: usize = @intCast(len_int);
    const allocator = std.heap.page_allocator;
    const buf = allocator.alloc(u8, len) catch return lua.luaL_error(L, "out of memory");
    defer allocator.free(buf);

    if (!memory.io.readBytesSafe(addr, buf)) {
        lua.lua_pushnil(L);
        return 1;
    }
    lua.lua_pushlstring(L, buf.ptr, buf.len);
    return 1;
}

fn l_read_cstring(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const max_len: usize = if (lua.lua_gettop(L) >= 2) blk: {
        const n = lua.luaL_checkinteger(L, 2);
        break :blk if (n > 0 and n <= 4096) @intCast(n) else 4096;
    } else 512;

    var buf: [4096]u8 = undefined;
    const s = memory.io.readCString(addr, buf[0..max_len]) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

fn l_write_scalar(comptime T: type) lua.lua_CFunction {
    return struct {
        fn call(L: ?*lua.lua_State) callconv(.c) c_int {
            const addr = helpers.checkAddr(L, 1) orelse {
                lua.lua_pushboolean(L, 0);
                return 1;
            };
            const val: T = switch (@typeInfo(T)) {
                .float => @floatCast(lua.luaL_checknumber(L, 2)),
                .int => |info| blk: {
                    const n = lua.luaL_checknumber(L, 2);
                    if (info.signedness == .unsigned and n < 0) {
                        return lua.luaL_error(L, "negative value for unsigned write");
                    }
                    break :blk @intFromFloat(n);
                },
                else => unreachable,
            };
            lua.lua_pushboolean(L, if (memory.io.writeVal(T, addr, val)) 1 else 0);
            return 1;
        }
    }.call;
}

fn l_write_bytes(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    const alloc = std.heap.page_allocator;
    const bv = helpers.checkBytes(L, 2, alloc, false);
    defer bv.deinit(alloc);
    lua.lua_pushboolean(L, if (memory.io.writeBytes(addr, bv.data)) 1 else 0);
    return 1;
}

fn parseProtArg(L: ?*lua.lua_State, idx: c_int) c_int {
    if (lua.lua_type(L, idx) == lua.LUA_TSTRING) {
        var len: usize = 0;
        const p = lua.luaL_checklstring(L, idx, &len);
        var prot: c_int = 0;
        for (p[0..len]) |ch| {
            switch (ch) {
                'r', 'R' => prot |= memory.io.PROT_READ,
                'w', 'W' => prot |= memory.io.PROT_WRITE,
                'x', 'X' => prot |= memory.io.PROT_EXEC,
                else => {},
            }
        }
        return prot;
    }
    return @intCast(lua.luaL_checkinteger(L, idx));
}

fn l_protect(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    const len_int = lua.luaL_checkinteger(L, 2);
    if (len_int <= 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    const prot = parseProtArg(L, 3);
    lua.lua_pushboolean(L, if (memory.io.protect(addr, @intCast(len_int), prot)) 1 else 0);
    return 1;
}

// ==================== MemoryPatch 与快捷汇编 Patch ====================
fn ensurePatchMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, PATCH_MT_NAME) != 0) {
        lua.lua_createtable(L, 0, 3);
        const idx_tbl = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_patch_modify);
        lua.lua_setfield(L, idx_tbl, "modify");
        lua.lua_pushcfunction(L, l_patch_restore);
        lua.lua_setfield(L, idx_tbl, "restore");
        lua.lua_pushcfunction(L, l_patch_is_applied);
        lua.lua_setfield(L, idx_tbl, "isApplied");
        lua.lua_setfield(L, -2, "__index");
    }
    lua.lua_pop(L, 1);
}

fn pushPatchUserdata(L: ?*lua.lua_State, patch_val: memory.patch.MemoryPatch) c_int {
    const raw = lua.lua_newuserdata(L, @sizeOf(memory.patch.MemoryPatch)) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const ud: *memory.patch.MemoryPatch = @ptrCast(@alignCast(raw));
    ud.* = patch_val;
    _ = lua.luaL_getmetatable(L, PATCH_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    var addr_buf: [24]u8 = undefined;
    const label = std.fmt.bufPrint(&addr_buf, "0x{x}", .{patch_val.address}) catch "0x0";
    helpers.registerSessionResource(L, "memory_patch", -1, label);
    return 1;
}

fn checkPatchUserdata(L: ?*lua.lua_State) ?*memory.patch.MemoryPatch {
    const raw = lua.luaL_checkudata(L, 1, PATCH_MT_NAME) orelse return null;
    return @ptrCast(@alignCast(raw));
}

fn l_patch_bytes(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const alloc = std.heap.page_allocator;
    const bv = helpers.checkBytes(L, 2, alloc, false);
    defer bv.deinit(alloc);
    const auto_apply = if (lua.lua_gettop(L) >= 3 and !lua.lua_isnil(L, 3))
        lua.lua_toboolean(L, 3) != 0
    else
        true;
    var p = memory.patch.MemoryPatch.createWithBytes(addr, bv.data) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    if (auto_apply and !p.modify()) {
        lua.lua_pushnil(L);
        return 1;
    }
    return pushPatchUserdata(L, p);
}

fn l_patch_hex(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 2, &len);
    const auto_apply = if (lua.lua_gettop(L) >= 3 and !lua.lua_isnil(L, 3))
        lua.lua_toboolean(L, 3) != 0
    else
        true;
    var p = memory.patch.MemoryPatch.createWithHex(addr, ptr[0..len]) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    if (auto_apply and !p.modify()) {
        lua.lua_pushnil(L);
        return 1;
    }
    return pushPatchUserdata(L, p);
}

fn applyAndPushPatch(L: ?*lua.lua_State, addr: usize, code: []const u8) c_int {
    var p = memory.patch.MemoryPatch.createWithBytes(addr, code) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    if (!p.modify()) {
        lua.lua_pushnil(L);
        return 1;
    }
    return pushPatchUserdata(L, p);
}

/// p:nop([count=1]) -> 写入并应用 NOP 指令，返回 MemoryPatch（支持 :restore()）
fn l_nop(L: ?*lua.lua_State) callconv(.c) c_int {
    const raw_addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const count_raw: isize = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2))
        @intCast(lua.luaL_checkinteger(L, 2))
    else
        1;
    if (count_raw <= 0) {
        lua.lua_pushnil(L);
        return 1;
    }

    var buf: [memory.patch.MAX_PATCH_SIZE]u8 = undefined;
    var total_len: usize = 0;
    var patch_addr = raw_addr;

    switch (builtin.cpu.arch) {
        .aarch64, .aarch64_be => {
            const nop_bytes = [4]u8{ 0x1f, 0x20, 0x03, 0xd5 };
            const n = @min(@as(usize, @intCast(count_raw)), buf.len / 4);
            for (0..n) |_| {
                @memcpy(buf[total_len..][0..4], &nop_bytes);
                total_len += 4;
            }
        },
        .arm, .armeb, .thumb, .thumbeb => {
            const is_thumb = (raw_addr & 1) != 0;
            patch_addr = raw_addr & ~@as(usize, 1);
            if (is_thumb) {
                const nop_t = [2]u8{ 0x00, 0xbf };
                const n = @min(@as(usize, @intCast(count_raw)), buf.len / 2);
                for (0..n) |_| {
                    @memcpy(buf[total_len..][0..2], &nop_t);
                    total_len += 2;
                }
            } else {
                const nop_a = [4]u8{ 0x00, 0xf0, 0x20, 0xe3 };
                const n = @min(@as(usize, @intCast(count_raw)), buf.len / 4);
                for (0..n) |_| {
                    @memcpy(buf[total_len..][0..4], &nop_a);
                    total_len += 4;
                }
            }
        },
        else => {
            const n = @min(@as(usize, @intCast(count_raw)), buf.len);
            @memset(buf[0..n], 0x90);
            total_len = n;
        },
    }

    return applyAndPushPatch(L, patch_addr, buf[0..total_len]);
}

fn patchReturnInt(L: ?*lua.lua_State, raw_addr: usize, val: u32) c_int {
    var buf: [16]u8 = undefined;
    var total_len: usize = 0;
    var patch_addr = raw_addr;

    switch (builtin.cpu.arch) {
        .aarch64, .aarch64_be => {
            const lo16: u32 = val & 0xffff;
            const hi16: u32 = (val >> 16) & 0xffff;
            const movz_insn: u32 = 0x52800000 | (lo16 << 5);
            std.mem.writeInt(u32, buf[0..4], movz_insn, .little);
            total_len = 4;
            if (hi16 != 0) {
                const movk_insn: u32 = 0x72a00000 | (hi16 << 5);
                std.mem.writeInt(u32, buf[4..8], movk_insn, .little);
                total_len = 8;
            }
            const ret_insn: u32 = 0xd65f03c0;
            std.mem.writeInt(u32, buf[total_len..][0..4], ret_insn, .little);
            total_len += 4;
        },
        .arm, .armeb, .thumb, .thumbeb => {
            if (val > 255) {
                lua.lua_pushnil(L);
                return 1;
            }
            const is_thumb = (raw_addr & 1) != 0;
            patch_addr = raw_addr & ~@as(usize, 1);
            if (is_thumb) {
                const movs_insn: u16 = @intCast(0x2000 | val);
                std.mem.writeInt(u16, buf[0..2], movs_insn, .little);
                std.mem.writeInt(u16, buf[2..4], 0x4770, .little); // bx lr
                total_len = 4;
            } else {
                const mov_insn: u32 = 0xe3a00000 | val;
                std.mem.writeInt(u32, buf[0..4], mov_insn, .little);
                std.mem.writeInt(u32, buf[4..8], 0xe12fff1e, .little); // bx lr
                total_len = 8;
            }
        },
        else => {
            if (val == 0) {
                buf[0] = 0x31; // xor eax, eax
                buf[1] = 0xc0;
                buf[2] = 0xc3; // ret
                total_len = 3;
            } else {
                buf[0] = 0xb8; // mov eax, imm32
                std.mem.writeInt(u32, buf[1..5], val, .little);
                buf[5] = 0xc3; // ret
                total_len = 6;
            }
        },
    }

    return applyAndPushPatch(L, patch_addr, buf[0..total_len]);
}

/// p:retBool([val=true]) -> 立刻将函数首部 Patch 为 return true/false
fn l_ret_bool(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const b = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2))
        lua.lua_toboolean(L, 2) != 0
    else
        true;
    return patchReturnInt(L, addr, if (b) 1 else 0);
}

/// p:retInt(val) -> 立刻将函数首部 Patch 为 return <int>
fn l_ret_int(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const v = lua.luaL_checkinteger(L, 2);
    const uval: u32 = @bitCast(@as(i32, @truncate(v)));
    return patchReturnInt(L, addr, uval);
}

fn l_patch_modify(L: ?*lua.lua_State) callconv(.c) c_int {
    const p = checkPatchUserdata(L) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    lua.lua_pushboolean(L, if (p.modify()) 1 else 0);
    return 1;
}

fn l_patch_restore(L: ?*lua.lua_State) callconv(.c) c_int {
    const p = checkPatchUserdata(L) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    lua.lua_pushboolean(L, if (p.restore()) 1 else 0);
    return 1;
}

fn l_patch_is_applied(L: ?*lua.lua_State) callconv(.c) c_int {
    const p = checkPatchUserdata(L) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    lua.lua_pushboolean(L, if (p.isApplied()) 1 else 0);
    return 1;
}

// ==================== 特征码扫描 ====================
/// Native.scan("libxxx.so", pattern) 或 Native.scan(ptr, size, pattern) / ptr:scan(size, pattern)
fn l_scan(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var mlen: usize = 0;
        const mptr = lua.luaL_checklstring(L, 1, &mlen);
        var plen: usize = 0;
        const pptr = lua.luaL_checklstring(L, 2, &plen);
        const found = memory.scanner.findInModule(mptr[0..mlen], pptr[0..plen]) orelse {
            lua.lua_pushnil(L);
            return 1;
        };
        return helpers.pushPtr(L, found);
    }

    const start = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const size_int = lua.luaL_checkinteger(L, 2);
    if (size_int <= 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    var plen: usize = 0;
    const pptr = lua.luaL_checklstring(L, 3, &plen);
    const end = start +% @as(usize, @intCast(size_int));
    const found = memory.scanner.findIdaPatternFirst(start, end, pptr[0..plen]) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtr(L, found);
}

fn l_scan_all(L: ?*lua.lua_State) callconv(.c) c_int {
    var mlen: usize = 0;
    const mptr = lua.luaL_checklstring(L, 1, &mlen);
    var plen: usize = 0;
    const pptr = lua.luaL_checklstring(L, 2, &plen);

    const allocator = std.heap.page_allocator;
    const addrs = memory.scanner.findAllInModule(allocator, mptr[0..mlen], pptr[0..plen]) catch {
        lua.lua_createtable(L, 0, 0);
        return 1;
    };
    defer allocator.free(addrs);

    lua.lua_createtable(L, @intCast(addrs.len), 0);
    const tbl = lua.lua_gettop(L);
    for (addrs, 0..) |a, idx| {
        _ = helpers.pushPtr(L, a);
        lua.lua_rawseti(L, tbl, @intCast(idx + 1));
    }
    return 1;
}

/// Native.scanMask(ptr, size, bytes, mask) / ptr:scanMask(size, bytes, mask)
fn l_scan_mask(L: ?*lua.lua_State) callconv(.c) c_int {
    const start = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const size_int = lua.luaL_checkinteger(L, 2);
    if (size_int <= 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    var blen: usize = 0;
    const bptr = lua.luaL_checklstring(L, 3, &blen);
    var mlen: usize = 0;
    const mptr = lua.luaL_checklstring(L, 4, &mlen);

    const end = start +% @as(usize, @intCast(size_int));
    const found = memory.scanner.findHexMaskFirst(start, end, bptr[0..blen], mptr[0..mlen]) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtr(L, found);
}

/// Native.disasm(addr, [countOrOpts]) / ptr:disasm([countOrOpts])
fn l_disasm(L: ?*lua.lua_State) callconv(.c) c_int {
    var count: usize = 16;
    const allocator = std.heap.page_allocator;
    var raw_mode = false;
    var annotate = true;
    var stop_at_ret = false;
    var explicit_bytes_view: ?helpers.ByteView = null;
    defer if (explicit_bytes_view) |v| v.deinit(allocator);
    var explicit_bytes: ?[]const u8 = null;

    if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) {
        if (lua.lua_isnumber(L, 2) != 0) {
            const c = lua.lua_tointeger(L, 2);
            if (c >= 1) count = @min(@as(usize, @intCast(c)), 512);
        } else if (lua.lua_istable(L, 2)) {
            lua.lua_getfield(L, 2, "count");
            if (lua.lua_isnumber(L, -1) != 0) {
                const c = lua.lua_tointeger(L, -1);
                if (c >= 1) count = @min(@as(usize, @intCast(c)), 512);
            }
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "raw");
            if (!lua.lua_isnil(L, -1)) raw_mode = lua.lua_toboolean(L, -1) != 0;
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "annotate");
            if (!lua.lua_isnil(L, -1)) annotate = lua.lua_toboolean(L, -1) != 0;
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "stopAtRet");
            if (!lua.lua_isnil(L, -1)) stop_at_ret = lua.lua_toboolean(L, -1) != 0;
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "bytes");
            if (helpers.tryBytes(L, -1, allocator)) |bv| {
                if (bv.data.len > 0) {
                    explicit_bytes_view = bv;
                    explicit_bytes = bv.data;
                } else {
                    bv.deinit(allocator);
                }
            }
            lua.lua_pop(L, 1);
        } else {
            return lua.luaL_error(L, "usage: Native.disasm(addr, [countOrOpts])");
        }
    }

    const base_addr: u64 = if (explicit_bytes != null and lua.lua_isnoneornil(L, 1))
        0
    else blk: {
        const a = helpers.checkAddr(L, 1) orelse {
            lua.lua_pushnil(L);
            return 1;
        };
        break :blk @intCast(a);
    };

    if (explicit_bytes == null and builtin.cpu.arch != .aarch64) {
        return lua.luaL_error(L, "Native.disasm live memory mode currently supports arm64 only (pass opts.bytes for offline ARM64 bytes)");
    }

    if (raw_mode) {
        lua.lua_createtable(L, 0, 0);
        const arr_idx = lua.lua_gettop(L);
        var out_idx: c_int = 1;

        var i: usize = 0;
        while (i < count) : (i += 1) {
            const cur_addr = base_addr +% @as(u64, i * 4);
            var raw4: [4]u8 = undefined;
            if (explicit_bytes) |bs| {
                const off = i * 4;
                if (off + 4 > bs.len) break;
                raw4 = bs[off..][0..4].*;
            } else {
                if (!memory.io.readBytesSafe(@intCast(cur_addr), &raw4)) break;
            }

            const insn = std.mem.readInt(u32, &raw4, .little);
            const dec = arm64_disasm.decode(cur_addr, insn);
            var text_buf: [128]u8 = undefined;
            const text = dec.formatText(&text_buf);

            var hex_buf: [8]u8 = undefined;
            const hex_str = std.fmt.bufPrint(&hex_buf, "{x:0>8}", .{insn}) catch "00000000";

            lua.lua_createtable(L, 0, 8);
            const row = lua.lua_gettop(L);
            if (@sizeOf(usize) == 8) {
                _ = helpers.pushPtr(L, @intCast(cur_addr));
            } else {
                lua.lua_pushnumber(L, @floatFromInt(cur_addr));
            }
            lua.lua_setfield(L, row, "addr");

            lua.lua_pushlstring(L, hex_str.ptr, hex_str.len);
            lua.lua_setfield(L, row, "bytes");

            lua.lua_pushnumber(L, @floatFromInt(insn));
            lua.lua_setfield(L, row, "insn");

            lua.lua_pushlstring(L, dec.mnemonic().ptr, dec.mnemonic().len);
            lua.lua_setfield(L, row, "mnemonic");

            lua.lua_pushlstring(L, dec.operands().ptr, dec.operands().len);
            lua.lua_setfield(L, row, "operands");

            lua.lua_pushlstring(L, text.ptr, text.len);
            lua.lua_setfield(L, row, "text");

            if (dec.branch_target) |bt| {
                if (@sizeOf(usize) == 8) {
                    _ = helpers.pushPtr(L, @intCast(bt));
                } else {
                    lua.lua_pushnumber(L, @floatFromInt(bt));
                }
                lua.lua_setfield(L, row, "target");

                if (annotate and explicit_bytes == null and bt <= std.math.maxInt(usize)) {
                    var abuf: [256]u8 = undefined;
                    if (helpers.formatAddrAnnotation(@intCast(bt), &abuf)) |sym| {
                        lua.lua_pushlstring(L, sym.ptr, sym.len);
                        lua.lua_setfield(L, row, "symbol");
                    }
                }
            }

            lua.lua_rawseti(L, arr_idx, out_idx);
            out_idx += 1;
            if (stop_at_ret and dec.is_ret) break;
        }
        return 1;
    }

    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();

    var decoded_any = false;
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const cur_addr = base_addr +% @as(u64, i * 4);
        var raw4: [4]u8 = undefined;
        if (explicit_bytes) |bs| {
            const off = i * 4;
            if (off + 4 > bs.len) break;
            raw4 = bs[off..][0..4].*;
        } else {
            if (!memory.io.readBytesSafe(@intCast(cur_addr), &raw4)) break;
        }

        const insn = std.mem.readInt(u32, &raw4, .little);
        const dec = arm64_disasm.decode(cur_addr, insn);
        var text_buf: [128]u8 = undefined;
        const text = dec.formatText(&text_buf);

        if (decoded_any) {
            aw.writer.writeByte('\n') catch return lua.luaL_error(L, "out of memory");
        }
        decoded_any = true;

        var sym_buf: [256]u8 = undefined;
        const sym_opt: ?[]const u8 = if (annotate and explicit_bytes == null) blk: {
            if (dec.branch_target) |bt| {
                if (bt <= std.math.maxInt(usize)) {
                    break :blk helpers.formatAddrAnnotation(@intCast(bt), &sym_buf);
                }
            }
            break :blk null;
        } else null;

        if (sym_opt) |sym| {
            aw.writer.print("0x{x:0>12}:  {x:0>8}  {s:<32} ; {s}", .{ cur_addr, insn, text, sym }) catch return lua.luaL_error(L, "out of memory");
        } else {
            aw.writer.print("0x{x:0>12}:  {x:0>8}  {s}", .{ cur_addr, insn, text }) catch return lua.luaL_error(L, "out of memory");
        }

        if (stop_at_ret and dec.is_ret) break;
    }

    if (!decoded_any) {
        lua.lua_pushnil(L);
        return 1;
    }

    const out_bytes = aw.written();
    lua.lua_pushlstring(L, out_bytes.ptr, out_bytes.len);
    return 1;
}
