//! require("Bundle") 模块 + package.loaders 多文件包内 require() 挂载器
const std = @import("std");
const lua = @import("../head/luajit.zig");
const bionic = @import("../head/bionic.zig");
const bundle = @import("../runtime/bundle.zig");
const module_registry = @import("../runtime/module_registry.zig");
const memory_lib = @import("memory_lib.zig");
const sys_lib = @import("sys_lib.zig");
const helpers = @import("helpers.zig");

/// 注册 package.preload["Bundle"]、package.loaders `.sly` 虚拟加载器与多槽位模块加载辅助
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Bundle", luaopen_bundle);
    lua.lua_pushcfunction(L, l_load_slot_module);
    lua.lua_setglobal(L, "__SPLYRA_LOAD_SLOT_MODULE");
    installPackageLoader(L);
}

fn resolveSlot(L: ?*lua.lua_State) usize {
    if (lua.lua_type(L, lua.lua_upvalueindex(1)) == lua.LUA_TNUMBER) {
        const raw = lua.lua_tointeger(L, lua.lua_upvalueindex(1));
        if (raw >= 0) return @intCast(raw);
    }
    return bundle.activeSlot();
}

pub fn pushScopedBundle(L: ?*lua.lua_State, slot_idx: usize) void {
    lua.lua_createtable(L, 0, 8);
    const t = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "read", .func = l_bundle_read },
        .{ .name = "exists", .func = l_bundle_exists },
        .{ .name = "list", .func = l_bundle_list },
        .{ .name = "info", .func = l_bundle_info },
        .{ .name = "extract", .func = l_bundle_extract },
        .{ .name = "loadSo", .func = l_bundle_load_so },
        .{ .name = "loadDex", .func = l_bundle_load_dex },
    };
    for (funcs) |entry| {
        lua.lua_pushinteger(L, @intCast(slot_idx));
        lua.lua_pushcclosure(L, entry.func, 1);
        lua.lua_setfield(L, t, entry.name);
    }
}

pub fn l_load_slot_module(L: ?*lua.lua_State) callconv(.c) c_int {
    const slot_raw = lua.luaL_checkinteger(L, 1);
    const slot_idx: usize = if (slot_raw >= 0) @intCast(slot_raw) else 0;
    var mod_len: usize = 0;
    const mod_ptr = lua.luaL_checklstring(L, 2, &mod_len);
    const mod_name = if (mod_ptr != null) mod_ptr[0..mod_len] else "";

    const entry = bundle.resolveLuaModuleInSlot(slot_idx, mod_name) orelse {
        lua.lua_pushnil(L);
        return 1;
    };

    var chunk_buf: [300:0]u8 = @splat(0);
    const chunk_len = @min(entry.name.len + 1, chunk_buf.len);
    chunk_buf[0] = '@';
    const copy_n = chunk_len - 1;
    if (copy_n > 0) @memcpy(chunk_buf[1..][0..copy_n], entry.name[0..copy_n]);
    chunk_buf[chunk_len] = 0;

    if (lua.luaL_loadbuffer(L, entry.data.ptr, entry.data.len, @ptrCast(&chunk_buf)) != lua.LUA_OK) {
        const err_ptr = lua.lua_tolstring(L, -1, null);
        const err_cstr: [*:0]const u8 = if (err_ptr != null) err_ptr else "syntax/load error";
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, err_cstr);
        return 2;
    }
    return 1;
}

fn installPackageLoader(L: ?*lua.lua_State) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    _ = lua.lua_getglobal(L, "package");
    if (lua.lua_type(L, -1) != lua.LUA_TTABLE) return;
    _ = lua.lua_getfield(L, -1, "loaders");
    if (lua.lua_type(L, -1) != lua.LUA_TTABLE) return;

    const loaders_idx = lua.lua_gettop(L);
    const n: c_int = @intCast(lua.lua_objlen(L, loaders_idx));

    var k: c_int = 1;
    while (k <= n) : (k += 1) {
        lua.lua_rawgeti(L, loaders_idx, k);
        const existing = lua.lua_tocfunction(L, -1);
        lua.lua_pop(L, 1);
        if (existing == l_bundle_loader) return;
    }

    // 第 1 位保留给 package.preload，`.sly` Loader 插在第 2 位
    const insert_at: c_int = if (n >= 1) 2 else 1;
    var i: c_int = n;
    while (i >= insert_at) : (i -= 1) {
        lua.lua_rawgeti(L, loaders_idx, i);
        lua.lua_rawseti(L, loaders_idx, i + 1);
    }
    lua.lua_pushcfunction(L, l_bundle_loader);
    lua.lua_rawseti(L, loaders_idx, insert_at);
}

fn l_bundle_loader(L: ?*lua.lua_State) callconv(.c) c_int {
    var mod_len: usize = 0;
    const mod_ptr = lua.luaL_checklstring(L, 1, &mod_len);
    const mod_name = if (mod_ptr != null) mod_ptr[0..mod_len] else "";

    const entry = bundle.resolveLuaModule(mod_name) orelse {
        var msg_buf: [320]u8 = undefined;
        const msg = std.fmt.bufPrint(&msg_buf, "\n\tno module '{s}' in .sly bundle", .{mod_name}) catch
            "\n\tno module in .sly bundle";
        lua.lua_pushlstring(L, msg.ptr, msg.len);
        return 1;
    };

    var chunk_buf: [300:0]u8 = @splat(0);
    const chunk_len = @min(entry.name.len + 1, chunk_buf.len);
    chunk_buf[0] = '@';
    const copy_n = chunk_len - 1;
    if (copy_n > 0) @memcpy(chunk_buf[1..][0..copy_n], entry.name[0..copy_n]);
    chunk_buf[chunk_len] = 0;

    if (lua.luaL_loadbuffer(L, entry.data.ptr, entry.data.len, @ptrCast(&chunk_buf)) != lua.LUA_OK) {
        const err_ptr = lua.lua_tolstring(L, -1, null);
        const err_cstr: [*:0]const u8 = if (err_ptr != null) err_ptr else "syntax/load error";
        return lua.luaL_error(L, "error loading module '%s' from bundle '@%s':\n\t%s", mod_ptr, @as([*:0]const u8, @ptrCast(&chunk_buf)) + 1, err_cstr);
    }
    return 1;
}

pub fn luaopen_bundle(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 8);
    const t = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "read", .func = l_bundle_read },
        .{ .name = "exists", .func = l_bundle_exists },
        .{ .name = "list", .func = l_bundle_list },
        .{ .name = "info", .func = l_bundle_info },
        .{ .name = "extract", .func = l_bundle_extract },
        .{ .name = "loadSo", .func = l_bundle_load_so },
        .{ .name = "loadDex", .func = l_bundle_load_dex },
    };
    for (funcs) |entry| {
        lua.lua_pushcfunction(L, entry.func);
        lua.lua_setfield(L, t, entry.name);
    }
    return 1;
}

fn l_bundle_read(L: ?*lua.lua_State) callconv(.c) c_int {
    const slot = resolveSlot(L);
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const path = if (ptr != null) ptr[0..len] else "";
    const data = bundle.findFileInSlot(slot, path) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlstring(L, data.ptr, data.len);
    return 1;
}

fn l_bundle_exists(L: ?*lua.lua_State) callconv(.c) c_int {
    const slot = resolveSlot(L);
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const path = if (ptr != null) ptr[0..len] else "";
    lua.lua_pushboolean(L, if (bundle.findFileInSlot(slot, path) != null) 1 else 0);
    return 1;
}

fn containsSlice(list: []const []const u8, item: []const u8) bool {
    for (list) |it| {
        if (std.mem.eql(u8, it, item)) return true;
    }
    return false;
}

fn l_bundle_list(L: ?*lua.lua_State) callconv(.c) c_int {
    const slot = resolveSlot(L);
    var prefix: []const u8 = "";
    if (lua.lua_gettop(L) >= 1 and !lua.lua_isnil(L, 1)) {
        var plen: usize = 0;
        const pptr = lua.luaL_checklstring(L, 1, &plen);
        if (pptr != null) prefix = bundle.normalizePath(pptr[0..plen]);
    }

    lua.lua_newtable(L);
    const tbl_idx = lua.lua_gettop(L);

    const alloc = std.heap.page_allocator;
    var seen: std.ArrayList([]const u8) = .empty;
    defer seen.deinit(alloc);

    var out_idx: c_int = 1;
    const sources = [_][]const bundle.Entry{ bundle.codeEntriesInSlot(slot), bundle.resEntriesInSlot(slot) };
    for (sources) |entries| {
        for (entries) |e| {
            if (prefix.len > 0 and !std.mem.startsWith(u8, e.name, prefix)) continue;
            if (containsSlice(seen.items, e.name)) continue;
            seen.append(alloc, e.name) catch {};
            lua.lua_pushlstring(L, e.name.ptr, e.name.len);
            lua.lua_rawseti(L, tbl_idx, out_idx);
            out_idx += 1;
        }
    }
    return 1;
}

fn l_bundle_info(L: ?*lua.lua_State) callconv(.c) c_int {
    const slot = resolveSlot(L);
    const code_entries = bundle.codeEntriesInSlot(slot);
    const res_entries = bundle.resEntriesInSlot(slot);
    const active = code_entries.len > 0 or bundle.isActive();

    lua.lua_createtable(L, 0, 5);
    lua.lua_pushboolean(L, if (active) 1 else 0);
    lua.lua_setfield(L, -2, "active");

    lua.lua_pushinteger(L, @intCast(code_entries.len));
    lua.lua_setfield(L, -2, "codeCount");

    lua.lua_pushinteger(L, @intCast(res_entries.len));
    lua.lua_setfield(L, -2, "resCount");

    const entry_name = bundle.entryNameInSlot(slot);
    if (entry_name.len > 0) {
        lua.lua_pushlstring(L, entry_name.ptr, entry_name.len);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, -2, "entry");

    if (bundle.findFileInSlot(slot, "splyra.json")) |mf| {
        lua.lua_pushlstring(L, mf.ptr, mf.len);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, -2, "manifest");
    return 1;
}

fn luaGetOptString(L: ?*lua.lua_State, idx: c_int, key: [*:0]const u8, buf: *[512]u8) ?[]const u8 {
    lua.lua_getfield(L, idx, key);
    defer lua.lua_pop(L, 1);
    if (lua.lua_type(L, -1) != lua.LUA_TSTRING) return null;
    var slen: usize = 0;
    const sptr = lua.lua_tolstring(L, -1, &slen);
    if (sptr == null or slen == 0 or slen > buf.len) return null;
    @memcpy(buf[0..slen], sptr[0..slen]);
    return buf[0..slen];
}

fn l_bundle_extract(L: ?*lua.lua_State) callconv(.c) c_int {
    const slot = resolveSlot(L);
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const path = if (ptr != null) ptr[0..len] else "";

    const entry = bundle.findEntryInSlot(slot, path) orelse {
        lua.lua_pushnil(L);
        var msg_buf: [300]u8 = undefined;
        const msg = std.fmt.bufPrint(&msg_buf, "entry not found in bundle: {s}", .{path}) catch "entry not found in bundle";
        lua.lua_pushlstring(L, msg.ptr, msg.len);
        return 2;
    };

    var dest_buf: [512]u8 = undefined;
    var base_buf: [512]u8 = undefined;
    var opts: bundle.ExtractOpts = .{};

    if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) {
        const arg2_type = lua.lua_type(L, 2);
        if (arg2_type == lua.LUA_TSTRING) {
            var dlen: usize = 0;
            const dptr = lua.lua_tolstring(L, 2, &dlen);
            if (dptr != null and dlen > 0 and dlen <= dest_buf.len) {
                @memcpy(dest_buf[0..dlen], dptr[0..dlen]);
                opts.dest_path = dest_buf[0..dlen];
            }
        } else if (arg2_type == lua.LUA_TTABLE) {
            opts.dest_path = luaGetOptString(L, 2, "dest", &dest_buf);
            opts.base_dir = luaGetOptString(L, 2, "baseDir", &base_buf);

            lua.lua_getfield(L, 2, "force");
            opts.force = lua.lua_toboolean(L, -1) != 0;
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "mode");
            if (lua.lua_isnumber(L, -1) != 0) {
                opts.mode = @intCast(@max(0, lua.lua_tointeger(L, -1)));
            }
            lua.lua_pop(L, 1);

            if (opts.mode == null) {
                lua.lua_getfield(L, 2, "readonly");
                const ro = lua.lua_toboolean(L, -1) != 0;
                lua.lua_pop(L, 1);
                if (ro) {
                    opts.mode = 0o444;
                } else {
                    lua.lua_getfield(L, 2, "executable");
                    const exec = lua.lua_toboolean(L, -1) != 0;
                    lua.lua_pop(L, 1);
                    if (exec) opts.mode = 0o755;
                }
            }
        } else {
            return lua.luaL_error(L, "usage: Bundle.extract(path, [destOrOpts])");
        }
    }

    var out_buf: [1024]u8 = undefined;
    const extracted = bundle.extractEntry(entry, opts, &out_buf) catch |err| {
        lua.lua_pushnil(L);
        const ename = @errorName(err);
        lua.lua_pushlstring(L, ename.ptr, ename.len);
        return 2;
    };
    lua.lua_pushlstring(L, extracted.ptr, extracted.len);
    return 1;
}

fn l_bundle_load_so(L: ?*lua.lua_State) callconv(.c) c_int {
    const slot = resolveSlot(L);
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const name_or_path = if (ptr != null) ptr[0..len] else "";

    const entry = bundle.findSoEntryInSlot(slot, name_or_path) orelse {
        const abi = sys_lib.currentAbi();
        var abi_z: [64:0]u8 = @splat(0);
        const acopy = @min(abi.len, abi_z.len - 1);
        @memcpy(abi_z[0..acopy], abi[0..acopy]);
        return lua.luaL_error(L, "Bundle.loadSo: '%s' not found in bundle (abi=%s)", ptr, @as([*:0]const u8, @ptrCast(&abi_z)));
    };

    var dest_buf: [512]u8 = undefined;
    var base_buf: [512]u8 = undefined;
    var lazy = false;
    var force = false;
    var dest: ?[]const u8 = null;
    var base_dir: ?[]const u8 = null;

    if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2)) {
        lua.luaL_checktype(L, 2, lua.LUA_TTABLE);
        dest = luaGetOptString(L, 2, "dest", &dest_buf);
        base_dir = luaGetOptString(L, 2, "baseDir", &base_buf);

        lua.lua_getfield(L, 2, "lazy");
        lazy = lua.lua_toboolean(L, -1) != 0;
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "force");
        force = lua.lua_toboolean(L, -1) != 0;
        lua.lua_pop(L, 1);
    }

    var out_buf: [1024]u8 = undefined;
    const extracted = bundle.extractEntry(entry, .{
        .dest_path = dest,
        .base_dir = base_dir,
        .mode = 0o755,
        .force = force,
    }, &out_buf) catch |err| {
        return lua.luaL_error(L, "Bundle.loadSo: extract failed (%s)", @errorName(err).ptr);
    };

    const path_z: [*:0]const u8 = @ptrCast(out_buf[0..extracted.len :0]);
    const flags: c_int = if (lazy) bionic.RTLD_LAZY else bionic.RTLD_NOW;
    const handle = bionic.dlopen(path_z, flags) orelse {
        const derr = bionic.dlerror();
        const derr_cstr: [*:0]const u8 = if (derr != null) derr.? else "unknown dlopen error";
        return lua.luaL_error(L, "Bundle.loadSo: dlopen('%s') failed: %s", path_z, derr_cstr);
    };

    module_registry.recordLoadedModule(extracted, handle);

    _ = lua.lua_getglobal(L, "require");
    lua.lua_pushstring(L, "Native");
    lua.lua_call(L, 1, 1);
    lua.lua_pop(L, 1);

    _ = memory_lib.pushModuleForOnLoad(L, extracted, handle);
    return 1;
}

fn l_bundle_load_dex(L: ?*lua.lua_State) callconv(.c) c_int {
    const slot = resolveSlot(L);
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const name_or_path = if (ptr != null) ptr[0..len] else "";

    const entry = bundle.findDexEntryInSlot(slot, name_or_path) orelse {
        return lua.luaL_error(L, "Bundle.loadDex: '%s' not found in bundle", ptr);
    };

    var dest_buf: [512]u8 = undefined;
    var base_buf: [512]u8 = undefined;
    var in_memory = false;
    var as_app_loader = false;
    var force = false;
    var dest: ?[]const u8 = null;
    var base_dir: ?[]const u8 = null;
    const has_opts = lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2);

    if (has_opts) {
        lua.luaL_checktype(L, 2, lua.LUA_TTABLE);
        dest = luaGetOptString(L, 2, "dest", &dest_buf);
        base_dir = luaGetOptString(L, 2, "baseDir", &base_buf);

        lua.lua_getfield(L, 2, "inMemory");
        in_memory = lua.lua_toboolean(L, -1) != 0;
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "asAppLoader");
        as_app_loader = lua.lua_toboolean(L, -1) != 0;
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "force");
        force = lua.lua_toboolean(L, -1) != 0;
        lua.lua_pop(L, 1);
    }

    _ = lua.lua_getglobal(L, "require");
    lua.lua_pushstring(L, "Java");
    lua.lua_call(L, 1, 1);
    const java_idx = lua.lua_gettop(L);

    if (in_memory) {
        _ = lua.lua_getfield(L, java_idx, "loadDexBytes");
        lua.lua_pushlstring(L, entry.data.ptr, entry.data.len);
        if (has_opts) {
            lua.lua_getfield(L, 2, "parent");
        } else {
            lua.lua_pushnil(L);
        }
        lua.lua_call(L, 2, 1);

        if (as_app_loader) {
            _ = lua.lua_getfield(L, java_idx, "setClassLoader");
            lua.lua_pushvalue(L, -2);
            lua.lua_call(L, 1, 0);
        }
        lua.lua_pushnil(L);
        return 2;
    }

    var out_buf: [1024]u8 = undefined;
    const extracted = bundle.extractEntry(entry, .{
        .dest_path = dest,
        .base_dir = base_dir,
        .mode = 0o444,
        .force = force,
    }, &out_buf) catch |err| {
        return lua.luaL_error(L, "Bundle.loadDex: extract failed (%s)", @errorName(err).ptr);
    };

    _ = lua.lua_getfield(L, java_idx, "loadDex");
    lua.lua_pushlstring(L, extracted.ptr, extracted.len);
    if (has_opts) {
        lua.lua_pushvalue(L, 2);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_call(L, 2, 1);

    if (as_app_loader) {
        _ = lua.lua_getfield(L, java_idx, "setClassLoader");
        lua.lua_pushvalue(L, -2);
        lua.lua_call(L, 1, 0);
    }
    lua.lua_pushlstring(L, extracted.ptr, extracted.len);
    return 2;
}

test "bundle_lib requires nested modules and reads Bundle assets" {
    const alloc = std.testing.allocator;
    const code_zip = try bundle.buildTestStoreZip(alloc, &.{
        .{ .name = "src/main.lua", .data = "return true" },
        .{ .name = "src/utils/mathx.lua", .data = "return { add = function(a,b) return a+b end }" },
    });
    defer alloc.free(code_zip);
    const res_zip = try bundle.buildTestStoreZip(alloc, &.{
        .{ .name = "assets/hello.txt", .data = "hello sly" },
        .{ .name = "dex/plugin.dex", .data = "dex\n039\x00" },
        .{ .name = "libs/" ++ comptime sys_lib.currentAbi() ++ "/libdemo.so", .data = "\x7fELFdemo" },
    });
    defer alloc.free(res_zip);

    try std.testing.expect(bundle.mountBytes(code_zip, res_zip));
    defer bundle.unmountAll();

    try std.testing.expectEqualStrings("libs/" ++ comptime sys_lib.currentAbi() ++ "/libdemo.so", bundle.findSoEntry("demo").?.name);
    try std.testing.expectEqualStrings("dex/plugin.dex", bundle.findDexEntry("plugin").?.name);

    const L = lua.luaL_newstate() orelse return error.LuaInitFailed;
    defer lua.lua_close(L);
    lua.luaL_openlibs(L);
    register(L);

    const script =
        \\local M = require("utils.mathx")
        \\local B = require("Bundle")
        \\assert(M.add(20, 22) == 42)
        \\assert(B.exists("assets/hello.txt") == true)
        \\assert(B.read("assets/hello.txt") == "hello sly")
        \\local p1 = B.extract("assets/hello.txt")
        \\local p2 = B.extract("assets/hello.txt")
        \\assert(p1 ~= nil and p1 == p2)
        \\local f = assert(io.open(p1, "rb"))
        \\assert(f:read("*a") == "hello sly")
        \\f:close()
        \\local files = B.list("assets/")
        \\assert(#files == 1 and files[1] == "assets/hello.txt")
        \\assert(B.info().active == true and B.info().codeCount == 2 and B.info().resCount == 3)
        \\return true
    ;
    try std.testing.expectEqual(@as(c_int, lua.LUA_OK), lua.luaL_loadbuffer(L, script.ptr, script.len, "test_bundle.lua"));
    try std.testing.expectEqual(@as(c_int, lua.LUA_OK), lua.lua_pcall(L, 0, 1, 0));
    try std.testing.expectEqual(@as(c_int, 1), lua.lua_toboolean(L, -1));
}
