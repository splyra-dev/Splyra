const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const bionic = @import("../head/bionic.zig");
const module_registry = @import("../runtime/module_registry.zig");
const memory = @import("../memory/mod.zig");

const LUA_TCDATA: c_int = 10;

pub const PTR_MT_NAME: [*:0]const u8 = "Splyra.Ptr";
pub const MODULE_MT_NAME: [*:0]const u8 = "Splyra.Module";

pub const ByteView = struct {
    data: []const u8,
    owned: ?[]u8 = null,

    pub fn deinit(self: ByteView, alloc: std.mem.Allocator) void {
        if (self.owned) |buf| alloc.free(buf);
    }
};

pub const ExternalBytesExtractor = *const fn (L: ?*lua.lua_State, idx: c_int, alloc: std.mem.Allocator) ?[]u8;
var g_external_bytes_extractor: ?ExternalBytesExtractor = null;

pub fn registerExternalBytesExtractor(cb: ExternalBytesExtractor) void {
    g_external_bytes_extractor = cb;
}

/// 尝试将参数读取为原始字节（支持 Lua string、Java byte[] 与 java.nio.ByteBuffer）；不触发数字转字符串。
pub fn tryBytes(L: ?*lua.lua_State, idx: c_int, alloc: std.mem.Allocator) ?ByteView {
    const abs_idx = if (idx < 0) lua.lua_gettop(L) + idx + 1 else idx;
    if (abs_idx <= 0 or abs_idx > lua.lua_gettop(L)) return null;
    const t = lua.lua_type(L, abs_idx);
    if (t == lua.LUA_TSTRING) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, abs_idx, &len);
        return .{ .data = if (ptr != null and len > 0) ptr[0..len] else "" };
    }
    if (g_external_bytes_extractor) |extract| {
        if (t == lua.LUA_TUSERDATA or t == lua.LUA_TTABLE) {
            if (extract(L, abs_idx, alloc)) |buf| {
                return .{ .data = buf, .owned = buf };
            }
        }
    }
    return null;
}

/// 强制读取原始字节参数（allow_number=true 时兼容数字自动转字符串）；非法类型抛出清晰的 Lua 错误。
pub fn checkBytes(L: ?*lua.lua_State, idx: c_int, alloc: std.mem.Allocator, allow_number: bool) ByteView {
    const abs_idx = if (idx < 0) lua.lua_gettop(L) + idx + 1 else idx;
    if (tryBytes(L, abs_idx, alloc)) |bv| return bv;
    if (allow_number and abs_idx > 0 and abs_idx <= lua.lua_gettop(L) and lua.lua_type(L, abs_idx) == lua.LUA_TNUMBER) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, abs_idx, &len);
        return .{ .data = if (ptr != null and len > 0) ptr[0..len] else "" };
    }
    const tname = lua.lua_typename(L, lua.lua_type(L, abs_idx));
    _ = lua.luaL_error(L, "bad argument #%d (bytes string, Java byte[], or ByteBuffer expected, got %s)", idx, tname);
    unreachable;
}

/// [-0, +0, -] 将模块注册函数挂载到 package.preload[name]
pub fn preloadModule(L: ?*lua.lua_State, name: [*:0]const u8, open_fn: lua.lua_CFunction) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    _ = lua.lua_getglobal(L, "package");
    _ = lua.lua_getfield(L, -1, "preload");
    lua.lua_pushcclosure(L, open_fn, 0);
    lua.lua_setfield(L, -2, name);
}

/// [-0, +1, -] 将原生地址封装为带方法与运算符重载的 Ptr userdata 压栈（addr == 0 时压入 nil，除非 allow_zero）
pub fn pushPtr(L: ?*lua.lua_State, addr: usize) c_int {
    if (addr == 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    return pushPtrRaw(L, addr);
}

/// [-0, +1, -] 强制生成 Ptr userdata（允许 addr == 0）
pub fn pushPtrRaw(L: ?*lua.lua_State, addr: usize) c_int {
    const raw = lua.lua_newuserdata(L, @sizeOf(usize)) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const slot: *usize = @ptrCast(@alignCast(raw));
    slot.* = addr;
    _ = lua.luaL_getmetatable(L, PTR_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    return 1;
}

/// [-0, +0, -] 统一将 Lua 的 Ptr userdata / lightuserdata / cdata / number 转换为原生指针
pub fn toPtr(L: ?*lua.lua_State, idx: c_int) ?*anyopaque {
    const t = lua.lua_type(L, idx);
    return switch (t) {
        lua.LUA_TLIGHTUSERDATA => lua.lua_touserdata(L, idx),
        lua.LUA_TUSERDATA => blk: {
            const raw = lua.luaL_testudata(L, idx, PTR_MT_NAME) orelse break :blk null;
            const slot: *const usize = @ptrCast(@alignCast(raw));
            break :blk if (slot.* != 0) @ptrFromInt(slot.*) else null;
        },
        LUA_TCDATA => blk: {
            const payload = lua.lua_topointer(L, idx) orelse break :blk null;
            const ptr_slot: *const ?*anyopaque = @ptrCast(@alignCast(payload));
            break :blk ptr_slot.*;
        },
        lua.LUA_TNUMBER => blk: {
            const n = lua.lua_tointeger(L, idx);
            if (n <= 0) break :blk null;
            break :blk @ptrFromInt(@as(usize, @intCast(n)));
        },
        else => null,
    };
}

/// [-0, +0, -] 解析地址参数：支持 Ptr / lightuserdata / cdata / number / 十进制或 "0x..." 字符串
pub fn checkAddr(L: ?*lua.lua_State, idx: c_int) ?usize {
    const t = lua.lua_type(L, idx);
    if (t == lua.LUA_TUSERDATA) {
        if (lua.luaL_testudata(L, idx, PTR_MT_NAME)) |raw| {
            return @as(*const usize, @ptrCast(@alignCast(raw))).*;
        }
        return null;
    }
    if (t == lua.LUA_TSTRING) {
        var len: usize = 0;
        const s_ptr = lua.lua_tolstring(L, idx, &len);
        if (s_ptr == null or len == 0) return null;
        var s = s_ptr[0..len];
        if (std.mem.startsWith(u8, s, "0x") or std.mem.startsWith(u8, s, "0X")) {
            s = s[2..];
            return std.fmt.parseInt(usize, s, 16) catch null;
        }
        return std.fmt.parseInt(usize, s, 10) catch null;
    }
    if (t == lua.LUA_TNUMBER) {
        const n = lua.lua_tonumber(L, idx);
        if (n < 0) return null;
        return @intFromFloat(n);
    }
    const p = toPtr(L, idx) orelse return null;
    return @intFromPtr(p);
}

/// 统一符号解析：优先显式 handle -> on_library_loaded 缓存句柄 -> dlopen(RTLD_NOLOAD) -> 纯内存 ELF 符号表
pub fn resolveSymbolAddress(
    mod_name_opt: ?[]const u8,
    handle_opt: ?*anyopaque,
    sym_name: []const u8,
    sym_cstr: [*:0]const u8,
) ?usize {
    if (handle_opt) |h| {
        if (bionic.dlsym(h, sym_cstr)) |ptr| {
            return @intFromPtr(ptr);
        }
    }

    if (mod_name_opt) |mod_name| {
        if (mod_name.len > 0) {
            if (module_registry.findCachedHandle(mod_name)) |cached| {
                if (bionic.dlsym(cached, sym_cstr)) |ptr| {
                    return @intFromPtr(ptr);
                }
            }
            if (mod_name.len < 255) {
                var path_z: [256]u8 = undefined;
                @memcpy(path_z[0..mod_name.len], mod_name);
                path_z[mod_name.len] = 0;
                if (bionic.dlopen(@ptrCast(&path_z), bionic.RTLD_NOLOAD | bionic.RTLD_NOW)) |sys_h| {
                    if (bionic.dlsym(sys_h, sym_cstr)) |ptr| {
                        return @intFromPtr(ptr);
                    }
                }
            }
            if (memory.elf.findSymbol(mod_name, sym_name)) |addr| {
                if (addr != 0) return addr;
            }
            return null;
        }
    }

    if (handle_opt == null) {
        if (bionic.dlsym(bionic.RTLD_DEFAULT, sym_cstr)) |ptr| {
            return @intFromPtr(ptr);
        }
    }
    return null;
}

const RESOLVED_MT_NAME: [*:0]const u8 = "Splyra.ResolvedAddr";

fn l_resolved_tostring(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_getfield(L, 1, "text");
    if (lua.lua_isstring(L, -1) != 0) return 1;
    lua.lua_pop(L, 1);
    lua.lua_pushstring(L, "<unknown>");
    return 1;
}

fn ensureResolvedMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, RESOLVED_MT_NAME) != 0) {
        lua.lua_pushcfunction(L, l_resolved_tostring);
        lua.lua_setfield(L, -2, "__tostring");
    }
    lua.lua_pop(L, 1);
}

fn basenameSlice(path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |idx| {
        if (idx + 1 < path.len) return path[idx + 1 ..];
    }
    return path;
}

/// 解析目标地址的模块与符号简短标注（如 `libc.so!malloc+0x10` 或 `libtarget.so+0x1234`），未命中返回 null
pub fn formatAddrAnnotation(addr: usize, out_buf: []u8) ?[]const u8 {
    if (addr == 0) return null;
    var mod_name: []const u8 = "";
    var base: usize = 0;
    var sym_name: []const u8 = "";
    var sym_off: usize = 0;

    var dl_info: bionic.DlInfo = .{};
    if (bionic.dladdr(@ptrFromInt(addr), &dl_info) != 0) {
        if (dl_info.dli_fname) |cf| mod_name = basenameSlice(std.mem.span(cf));
        if (dl_info.dli_fbase) |fb| base = @intFromPtr(fb);
        if (dl_info.dli_sname) |cs| {
            sym_name = std.mem.span(cs);
            if (dl_info.dli_saddr) |sa| {
                const saddr = @intFromPtr(sa);
                if (addr >= saddr) sym_off = addr - saddr;
            }
        }
    }
    if (mod_name.len == 0) {
        if (memory.maps.findMapByAddress(addr)) |m| {
            const p = m.pathname();
            if (p.len > 0) mod_name = basenameSlice(p);
            base = m.start;
        }
    }

    if (mod_name.len > 0 and sym_name.len > 0) {
        return if (sym_off > 0)
            std.fmt.bufPrint(out_buf, "{s}!{s}+0x{x}", .{ mod_name, sym_name, sym_off }) catch null
        else
            std.fmt.bufPrint(out_buf, "{s}!{s}", .{ mod_name, sym_name }) catch null;
    }
    if (sym_name.len > 0) {
        return if (sym_off > 0)
            std.fmt.bufPrint(out_buf, "{s}+0x{x}", .{ sym_name, sym_off }) catch null
        else
            std.fmt.bufPrint(out_buf, "{s}", .{sym_name}) catch null;
    }
    if (mod_name.len > 0 and base != 0 and addr >= base) {
        return std.fmt.bufPrint(out_buf, "{s}+0x{x}", .{ mod_name, addr - base }) catch null;
    }
    return null;
}

/// 解析任意代码地址对应的模块名、偏移与符号名（dladdr + /proc/self/maps 兜底）
pub fn pushResolvedAddrTable(L: ?*lua.lua_State, addr: usize) c_int {
    ensureResolvedMetatable(L);

    var path_buf: [256]u8 = undefined;
    var path_len: usize = 0;
    var base: usize = 0;
    var sym_buf: [256]u8 = undefined;
    var sym_len: usize = 0;
    var sym_off: usize = 0;

    if (addr != 0) {
        var dl_info: bionic.DlInfo = .{};
        if (bionic.dladdr(@ptrFromInt(addr), &dl_info) != 0) {
            if (dl_info.dli_fname) |cf| {
                const s = std.mem.span(cf);
                const n = @min(s.len, path_buf.len);
                @memcpy(path_buf[0..n], s[s.len - n ..]);
                path_len = n;
            }
            if (dl_info.dli_fbase) |fb| {
                base = @intFromPtr(fb);
            }
            if (dl_info.dli_sname) |cs| {
                const s = std.mem.span(cs);
                const n = @min(s.len, sym_buf.len);
                @memcpy(sym_buf[0..n], s[0..n]);
                sym_len = n;
                if (dl_info.dli_saddr) |sa| {
                    const saddr = @intFromPtr(sa);
                    if (addr >= saddr) sym_off = addr - saddr;
                }
            }
        }
        if (path_len == 0) {
            if (memory.maps.findMapByAddress(addr)) |m| {
                const p = m.pathname();
                if (p.len > 0) {
                    const n = @min(p.len, path_buf.len);
                    @memcpy(path_buf[0..n], p[p.len - n ..]);
                    path_len = n;
                }
                base = m.start;
            }
        }
    }

    const path = path_buf[0..path_len];
    const mod_name = basenameSlice(path);
    const mod_off = if (base != 0 and addr >= base) addr - base else 0;
    const sym_name = sym_buf[0..sym_len];

    var text_buf: [384]u8 = undefined;
    const text = blk: {
        if (mod_name.len > 0 and sym_name.len > 0) {
            if (sym_off > 0) {
                break :blk std.fmt.bufPrint(&text_buf, "{s}+0x{x} ({s}+0x{x})", .{ mod_name, mod_off, sym_name, sym_off }) catch mod_name;
            }
            break :blk std.fmt.bufPrint(&text_buf, "{s}+0x{x} ({s})", .{ mod_name, mod_off, sym_name }) catch mod_name;
        }
        if (mod_name.len > 0) {
            break :blk std.fmt.bufPrint(&text_buf, "{s}+0x{x}", .{ mod_name, mod_off }) catch mod_name;
        }
        if (sym_name.len > 0) {
            break :blk std.fmt.bufPrint(&text_buf, "{s}+0x{x}", .{ sym_name, sym_off }) catch sym_name;
        }
        break :blk std.fmt.bufPrint(&text_buf, "0x{x}", .{addr}) catch "0x0";
    };

    lua.lua_createtable(L, 0, 8);
    const tbl = lua.lua_gettop(L);

    _ = pushPtrRaw(L, addr);
    lua.lua_setfield(L, tbl, "addr");

    if (mod_name.len > 0) {
        lua.lua_pushlstring(L, mod_name.ptr, mod_name.len);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, tbl, "module");

    if (path.len > 0) {
        lua.lua_pushlstring(L, path.ptr, path.len);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, tbl, "path");

    if (base != 0) {
        _ = pushPtrRaw(L, base);
        lua.lua_setfield(L, tbl, "base");
        lua.lua_pushinteger(L, @intCast(mod_off));
        lua.lua_setfield(L, tbl, "offset");
    } else {
        lua.lua_pushnil(L);
        lua.lua_setfield(L, tbl, "base");
        lua.lua_pushinteger(L, 0);
        lua.lua_setfield(L, tbl, "offset");
    }

    if (sym_name.len > 0) {
        lua.lua_pushlstring(L, sym_name.ptr, sym_name.len);
        lua.lua_setfield(L, tbl, "symbol");
        lua.lua_pushinteger(L, @intCast(sym_off));
        lua.lua_setfield(L, tbl, "symbolOffset");
    } else {
        lua.lua_pushnil(L);
        lua.lua_setfield(L, tbl, "symbol");
        lua.lua_pushinteger(L, 0);
        lua.lua_setfield(L, tbl, "symbolOffset");
    }

    lua.lua_pushlstring(L, text.ptr, text.len);
    lua.lua_setfield(L, tbl, "text");

    _ = lua.luaL_getmetatable(L, RESOLVED_MT_NAME);
    _ = lua.lua_setmetatable(L, tbl);
    return 1;
}

fn sanitizeCodeAddr(raw_pc: usize) usize {
    if (builtin.cpu.arch == .aarch64 and (@as(u64, raw_pc) >> 48) != 0) {
        const stripped: usize = @truncate(@as(u64, raw_pc) & 0x0000_ffff_ffff_ffff);
        if (stripped >= memory.io.pageSize() and memory.io.isMapped(stripped, 4)) {
            return stripped;
        }
    }
    return raw_pc;
}

/// 安全沿 FP（帧指针）链收集调用栈返回地址（含 ARM64 PAC 位剥离与页映射校验）
pub fn walkFramePointerBacktrace(start_lr: usize, start_fp: usize, out_pcs: []usize) usize {
    var count: usize = 0;
    const ps = memory.io.pageSize();

    if (start_lr != 0 and out_pcs.len > 0) {
        const pc0 = sanitizeCodeAddr(start_lr);
        if (pc0 >= ps and memory.io.isMapped(pc0, 4)) {
            out_pcs[count] = pc0;
            count += 1;
        }
    }

    var fp = start_fp;
    while (count < out_pcs.len and fp >= ps and (fp & (@sizeOf(usize) - 1)) == 0) {
        if (!memory.io.isMapped(fp, 2 * @sizeOf(usize))) break;
        const frame_ptr: *const [2]usize = @ptrFromInt(fp);
        const next_fp = frame_ptr[0];
        const ret_pc = sanitizeCodeAddr(frame_ptr[1]);

        if (ret_pc < ps or !memory.io.isMapped(ret_pc, 4)) break;
        out_pcs[count] = ret_pc;
        count += 1;

        if (next_fp <= fp or (next_fp - fp) > 1024 * 1024) break;
        fp = next_fp;
    }
    return count;
}

/// 将 PC 地址数组转换为包含 ResolvedAddr 表的 Lua 数组压栈
pub fn pushBacktraceTable(L: ?*lua.lua_State, pcs: []const usize) c_int {
    lua.lua_createtable(L, @intCast(pcs.len), 0);
    const arr = lua.lua_gettop(L);
    for (pcs, 0..) |pc, idx| {
        _ = pushResolvedAddrTable(L, pc);
        lua.lua_rawseti(L, arr, @intCast(idx + 1));
    }
    return 1;
}

/// 将 HookHandle / MemoryPatch 登记到全局 Splyra Session Registry（支持 .hooks / Soft Reset）
pub fn registerSessionResource(L: ?*lua.lua_State, kind: [*:0]const u8, handle_idx: c_int, target: []const u8) void {
    const abs_h = if (handle_idx < 0) lua.lua_gettop(L) + handle_idx + 1 else handle_idx;
    _ = lua.lua_getglobal(L, "Splyra");
    if (!lua.lua_istable(L, -1)) {
        lua.lua_pop(L, 1);
        return;
    }
    lua.lua_getfield(L, -1, "_register");
    if (!lua.lua_isfunction(L, -1)) {
        lua.lua_pop(L, 2);
        return;
    }
    lua.lua_pushstring(L, kind);
    lua.lua_pushvalue(L, abs_h);
    lua.lua_pushlstring(L, target.ptr, target.len);
    if (lua.lua_pcall(L, 3, 0, 0) != lua.LUA_OK) {
        lua.lua_pop(L, 1);
    }
    lua.lua_pop(L, 1);
}
