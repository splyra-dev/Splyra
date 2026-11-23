const std = @import("std");
const lua = @import("../head/luajit.zig");
const bionic = @import("../head/bionic.zig");
const module_registry = @import("../runtime/module_registry.zig");
const memory = @import("../memory/mod.zig");

const LUA_TCDATA: c_int = 10;

pub const PTR_MT_NAME: [*:0]const u8 = "Splyra.Ptr";
pub const MODULE_MT_NAME: [*:0]const u8 = "Splyra.Module";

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
