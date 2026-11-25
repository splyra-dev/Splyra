//! require("Fs") 模块：基于 Linux 直接系统调用的文件系统操作（完全免疫 libc Hook 递归）
const std = @import("std");
const lua = @import("../head/luajit.zig");
const helpers = @import("helpers.zig");

const allocator = std.heap.page_allocator;
const MAX_PATH_BYTES: usize = 4095;

fn toNullPath(path: []const u8, buf: *[MAX_PATH_BYTES + 1]u8) ?[*:0]const u8 {
    if (path.len == 0 or path.len > MAX_PATH_BYTES) return null;
    if (std.mem.indexOfScalar(u8, path, 0) != null) return null;
    @memcpy(buf[0..path.len], path);
    buf[path.len] = 0;
    return @ptrCast(buf);
}

fn checkPathArg(L: ?*lua.lua_State, idx: c_int, buf: *[MAX_PATH_BYTES + 1]u8) [*:0]const u8 {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, idx, &len);
    const slice = if (len > 0) ptr[0..len] else "";
    return toNullPath(slice, buf) orelse @as([*:0]const u8, @ptrFromInt(blk: {
        _ = lua.luaL_error(L, "invalid file path (empty, too long, or contains NUL)");
        break :blk 1;
    }));
}

fn pushErrno(L: ?*lua.lua_State, ok_val: bool, err: std.os.linux.E) c_int {
    lua.lua_pushboolean(L, if (ok_val) 1 else 0);
    lua.lua_pushstring(L, @tagName(err).ptr);
    return 2;
}

fn statxPath(path_z: [*:0]const u8) ?std.os.linux.Statx {
    var stx: std.os.linux.Statx = std.mem.zeroes(std.os.linux.Statx);
    const mask = std.os.linux.STATX{
        .TYPE = true,
        .MODE = true,
        .SIZE = true,
        .MTIME = true,
    };
    const rc = std.os.linux.statx(std.os.linux.AT.FDCWD, path_z, 0, mask, &stx);
    if (std.os.linux.errno(rc) != .SUCCESS) return null;
    return stx;
}

/// Fs.read(path) / Fs.readBytes(path) -> string | (nil, err)
fn l_read(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const path_z = checkPathArg(L, 1, &path_buf);

    const rc = std.os.linux.openat(std.os.linux.AT.FDCWD, path_z, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    const err = std.os.linux.errno(rc);
    if (err != .SUCCESS) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, @tagName(err).ptr);
        return 2;
    }
    const fd: i32 = @intCast(rc);
    defer _ = std.os.linux.close(fd);

    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(allocator);

    var chunk: [16384]u8 = undefined;
    while (true) {
        const rrc = std.os.linux.read(fd, &chunk, chunk.len);
        const rerr = std.os.linux.errno(rrc);
        if (rerr == .SUCCESS) {
            if (rrc == 0) break;
            data.appendSlice(allocator, chunk[0..rrc]) catch {
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "OutOfMemory");
                return 2;
            };
        } else if (rerr == .INTR) {
            continue;
        } else {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, @tagName(rerr).ptr);
            return 2;
        }
    }

    lua.lua_pushlstring(L, data.items.ptr, data.items.len);
    return 1;
}

fn writeImpl(L: ?*lua.lua_State, append_mode: bool) c_int {
    var path_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const path_z = checkPathArg(L, 1, &path_buf);
    var dlen: usize = 0;
    const dptr = lua.luaL_checklstring(L, 2, &dlen);
    const payload = if (dlen > 0) dptr[0..dlen] else "";

    const flags = std.os.linux.O{
        .ACCMODE = .WRONLY,
        .CREAT = true,
        .TRUNC = !append_mode,
        .APPEND = append_mode,
        .CLOEXEC = true,
    };
    const rc = std.os.linux.openat(std.os.linux.AT.FDCWD, path_z, flags, 0o664);
    const err = std.os.linux.errno(rc);
    if (err != .SUCCESS) return pushErrno(L, false, err);

    const fd: i32 = @intCast(rc);
    defer _ = std.os.linux.close(fd);

    var written: usize = 0;
    while (written < payload.len) {
        const wrc = std.os.linux.write(fd, payload[written..].ptr, payload.len - written);
        const werr = std.os.linux.errno(wrc);
        if (werr == .SUCCESS) {
            if (wrc == 0) break;
            written += wrc;
        } else if (werr == .INTR) {
            continue;
        } else {
            return pushErrno(L, false, werr);
        }
    }

    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_write(L: ?*lua.lua_State) callconv(.c) c_int {
    return writeImpl(L, false);
}

fn l_append(L: ?*lua.lua_State) callconv(.c) c_int {
    return writeImpl(L, true);
}

fn l_exists(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const path_z = checkPathArg(L, 1, &path_buf);
    lua.lua_pushboolean(L, if (statxPath(path_z) != null) 1 else 0);
    return 1;
}

fn l_is_file(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const path_z = checkPathArg(L, 1, &path_buf);
    if (statxPath(path_z)) |stx| {
        lua.lua_pushboolean(L, if ((stx.mode & std.os.linux.S.IFMT) == std.os.linux.S.IFREG) 1 else 0);
    } else {
        lua.lua_pushboolean(L, 0);
    }
    return 1;
}

fn l_is_dir(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const path_z = checkPathArg(L, 1, &path_buf);
    if (statxPath(path_z)) |stx| {
        lua.lua_pushboolean(L, if ((stx.mode & std.os.linux.S.IFMT) == std.os.linux.S.IFDIR) 1 else 0);
    } else {
        lua.lua_pushboolean(L, 0);
    }
    return 1;
}

fn l_stat(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const path_z = checkPathArg(L, 1, &path_buf);
    const stx = statxPath(path_z) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_createtable(L, 0, 5);
    const tbl = lua.lua_gettop(L);
    lua.lua_pushnumber(L, @floatFromInt(stx.size));
    lua.lua_setfield(L, tbl, "size");
    lua.lua_pushnumber(L, @floatFromInt(stx.mtime.sec));
    lua.lua_setfield(L, tbl, "mtime");
    lua.lua_pushinteger(L, @intCast(stx.mode & 0o7777));
    lua.lua_setfield(L, tbl, "mode");
    lua.lua_pushboolean(L, if ((stx.mode & std.os.linux.S.IFMT) == std.os.linux.S.IFREG) 1 else 0);
    lua.lua_setfield(L, tbl, "isFile");
    lua.lua_pushboolean(L, if ((stx.mode & std.os.linux.S.IFMT) == std.os.linux.S.IFDIR) 1 else 0);
    lua.lua_setfield(L, tbl, "isDir");
    return 1;
}

fn mkdirSingle(path: []const u8) std.os.linux.E {
    var buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const pz = toNullPath(path, &buf) orelse return .NAMETOOLONG;
    const rc = std.os.linux.mkdirat(std.os.linux.AT.FDCWD, pz, 0o775);
    return std.os.linux.errno(rc);
}

/// Fs.mkdir(path, [recursive=true]) -> true | (false, err)
fn l_mkdir(L: ?*lua.lua_State) callconv(.c) c_int {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const path = if (len > 0) ptr[0..len] else "";
    if (path.len == 0 or path.len > MAX_PATH_BYTES) {
        return lua.luaL_error(L, "invalid directory path");
    }
    const recursive = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2))
        lua.lua_toboolean(L, 2) != 0
    else
        true;

    if (!recursive) {
        const err = mkdirSingle(path);
        if (err == .SUCCESS or err == .EXIST) {
            lua.lua_pushboolean(L, 1);
            return 1;
        }
        return pushErrno(L, false, err);
    }

    var idx: usize = if (path[0] == '/') 1 else 0;
    while (idx <= path.len) : (idx += 1) {
        if (idx == path.len or path[idx] == '/') {
            const sub = path[0..idx];
            if (sub.len > 0) {
                const err = mkdirSingle(sub);
                if (err != .SUCCESS and err != .EXIST) {
                    return pushErrno(L, false, err);
                }
            }
        }
    }
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_remove(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const path_z = checkPathArg(L, 1, &path_buf);

    var rc = std.os.linux.unlinkat(std.os.linux.AT.FDCWD, path_z, 0);
    var err = std.os.linux.errno(rc);
    if (err == .ISDIR or err == .PERM) {
        // Fallback AT_REMOVEDIR (0x200) for empty directories
        rc = std.os.linux.unlinkat(std.os.linux.AT.FDCWD, path_z, 0x200);
        err = std.os.linux.errno(rc);
    }
    if (err != .SUCCESS) return pushErrno(L, false, err);
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_rename(L: ?*lua.lua_State) callconv(.c) c_int {
    var old_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    var new_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const old_z = checkPathArg(L, 1, &old_buf);
    const new_z = checkPathArg(L, 2, &new_buf);

    const rc = std.os.linux.renameat(std.os.linux.AT.FDCWD, old_z, std.os.linux.AT.FDCWD, new_z);
    const err = std.os.linux.errno(rc);
    if (err != .SUCCESS) return pushErrno(L, false, err);
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_list(L: ?*lua.lua_State) callconv(.c) c_int {
    var path_buf: [MAX_PATH_BYTES + 1]u8 = undefined;
    const path_z = checkPathArg(L, 1, &path_buf);

    const flags = std.os.linux.O{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true };
    const rc = std.os.linux.openat(std.os.linux.AT.FDCWD, path_z, flags, 0);
    const err = std.os.linux.errno(rc);
    if (err != .SUCCESS) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, @tagName(err).ptr);
        return 2;
    }
    const fd: i32 = @intCast(rc);
    defer _ = std.os.linux.close(fd);

    lua.lua_createtable(L, 0, 0);
    const arr_idx = lua.lua_gettop(L);
    var out_i: c_int = 1;

    var buf: [8192]u8 align(@alignOf(std.os.linux.dirent64)) = undefined;
    while (true) {
        const nread = std.os.linux.getdents64(fd, &buf, buf.len);
        const derr = std.os.linux.errno(nread);
        if (derr != .SUCCESS) {
            if (derr == .INTR) continue;
            lua.lua_pop(L, 1);
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, @tagName(derr).ptr);
            return 2;
        }
        if (nread == 0) break;

        var pos: usize = 0;
        while (pos < nread) {
            const ent: *const std.os.linux.dirent64 = @ptrCast(@alignCast(&buf[pos]));
            if (ent.reclen == 0) break;
            const name_ptr: [*:0]const u8 = @ptrCast(&ent.name);
            const name = std.mem.span(name_ptr);
            if (!std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..")) {
                lua.lua_pushlstring(L, name.ptr, name.len);
                lua.lua_rawseti(L, arr_idx, out_i);
                out_i += 1;
            }
            pos += ent.reclen;
        }
    }

    return 1;
}

pub fn luaopen_fs(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 12);
    const t = lua.lua_gettop(L);

    const reg = struct {
        fn add(state: ?*lua.lua_State, tbl: c_int, name: [*:0]const u8, f: lua.lua_CFunction) void {
            lua.lua_pushcfunction(state, f);
            lua.lua_setfield(state, tbl, name);
        }
    };

    reg.add(L, t, "read", l_read);
    reg.add(L, t, "readBytes", l_read);
    reg.add(L, t, "write", l_write);
    reg.add(L, t, "append", l_append);
    reg.add(L, t, "exists", l_exists);
    reg.add(L, t, "isFile", l_is_file);
    reg.add(L, t, "isDir", l_is_dir);
    reg.add(L, t, "stat", l_stat);
    reg.add(L, t, "mkdir", l_mkdir);
    reg.add(L, t, "remove", l_remove);
    reg.add(L, t, "rename", l_rename);
    reg.add(L, t, "list", l_list);

    return 1;
}

pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Fs", luaopen_fs);
}
