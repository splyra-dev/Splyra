//! 纯 Zig 零拷贝 `.sly` (ZIP STORE) 虚拟文件系统：
//! - 接收 `openRemoteFile` / `Android/media` / `/data/local/tmp` 的文件描述符直接 `mmap` 映射；
//! - 解析 ZIP Central Directory 建立内存只读索引，供 LuaJIT `package.loaders` 和 `require("Bundle")` 使用；
//! - 支持代码包 (`code.sly`) 与资源包 (`res.sly`) 分离挂载。
const std = @import("std");
const builtin = @import("builtin");
const bionic = @import("../head/bionic.zig");
const log = @import("../libs/log.zig");
const sync = @import("../core/sync.zig");
const sys_lib = @import("../lua_api/sys_lib.zig");

const TAG: [*:0]const u8 = "Splyra";
const is_android = builtin.abi == .android or builtin.abi == .androideabi;
const bundle_alloc = std.heap.page_allocator;

fn logWarn(comptime fmt: []const u8, args: anytype) void {
    if (is_android) log.w(TAG, fmt, args);
}

fn logErr(comptime fmt: []const u8, args: anytype) void {
    if (is_android) log.e(TAG, fmt, args);
}

pub const Entry = struct {
    name: []const u8,
    data: []const u8,
};

pub fn normalizePath(raw_path: []const u8) []const u8 {
    var s = raw_path;
    while (true) {
        if (std.mem.startsWith(u8, s, "./")) {
            s = s[2..];
        } else if (s.len > 0 and s[0] == '/') {
            s = s[1..];
        } else {
            break;
        }
    }
    return s;
}

pub const ZipArchive = struct {
    raw: []const u8,
    is_mmap: bool,
    owned_buf: ?[]u8,
    entries: []Entry,

    pub fn parse(alloc: std.mem.Allocator, raw: []const u8, is_mmap: bool, owned_buf: ?[]u8) !ZipArchive {
        if (raw.len < 22) return error.InvalidZip;

        const max_back: usize = @min(raw.len, 22 + 65535);
        const search_start = raw.len - max_back;
        var eocd_opt: ?usize = null;

        var pos: usize = raw.len - 22;
        while (true) {
            if (std.mem.readInt(u32, raw[pos..][0..4], .little) == 0x06054b50) {
                const cmt_len = std.mem.readInt(u16, raw[pos + 20 ..][0..2], .little);
                if (pos + 22 + cmt_len == raw.len) {
                    eocd_opt = pos;
                    break;
                }
            }
            if (pos == search_start) break;
            pos -= 1;
        }

        const eocd_pos = eocd_opt orelse return error.InvalidZip;
        const cd_entries = std.mem.readInt(u16, raw[eocd_pos + 10 ..][0..2], .little);
        const cd_size = std.mem.readInt(u32, raw[eocd_pos + 12 ..][0..4], .little);
        const cd_offset = std.mem.readInt(u32, raw[eocd_pos + 16 ..][0..4], .little);

        if (cd_entries == 0xFFFF) return error.UnsupportedZip64;
        if (@as(u64, cd_offset) + @as(u64, cd_size) > raw.len) return error.InvalidZip;

        var list = try std.ArrayList(Entry).initCapacity(alloc, cd_entries);
        errdefer list.deinit(alloc);

        var cd_pos: usize = cd_offset;
        const cd_end: usize = cd_offset + cd_size;

        var i: u16 = 0;
        while (i < cd_entries and cd_pos + 46 <= cd_end) : (i += 1) {
            if (std.mem.readInt(u32, raw[cd_pos..][0..4], .little) != 0x02014b50) {
                return error.InvalidZip;
            }
            const method = std.mem.readInt(u16, raw[cd_pos + 10 ..][0..2], .little);
            const uncomp_size = std.mem.readInt(u32, raw[cd_pos + 24 ..][0..4], .little);
            const name_len = std.mem.readInt(u16, raw[cd_pos + 28 ..][0..2], .little);
            const extra_len = std.mem.readInt(u16, raw[cd_pos + 30 ..][0..2], .little);
            const cmt_len = std.mem.readInt(u16, raw[cd_pos + 32 ..][0..2], .little);
            const lfh_off = std.mem.readInt(u32, raw[cd_pos + 42 ..][0..4], .little);

            const rec_hdr_end = cd_pos + 46;
            const total_var = @as(usize, name_len) + @as(usize, extra_len) + @as(usize, cmt_len);
            if (rec_hdr_end + total_var > cd_end) return error.InvalidZip;

            const raw_name = raw[rec_hdr_end .. rec_hdr_end + name_len];
            cd_pos = rec_hdr_end + total_var;

            if (raw_name.len == 0 or raw_name[raw_name.len - 1] == '/') continue;
            if (method != 0) {
                logWarn("[Bundle] skipping non-STORE entry '{s}' (method={d})", .{ raw_name, method });
                continue;
            }
            if (@as(u64, lfh_off) + 30 > raw.len) return error.InvalidZip;
            if (std.mem.readInt(u32, raw[lfh_off..][0..4], .little) != 0x04034b50) return error.InvalidZip;

            const lfh_name_len = std.mem.readInt(u16, raw[lfh_off + 26 ..][0..2], .little);
            const lfh_extra_len = std.mem.readInt(u16, raw[lfh_off + 28 ..][0..2], .little);
            const data_off_u64 = @as(u64, lfh_off) + 30 + @as(u64, lfh_name_len) + @as(u64, lfh_extra_len);
            if (data_off_u64 + @as(u64, uncomp_size) > raw.len) return error.InvalidZip;

            const data_off: usize = @intCast(data_off_u64);
            const clean_name = normalizePath(raw_name);
            if (clean_name.len == 0) continue;

            try list.append(alloc, .{
                .name = clean_name,
                .data = raw[data_off .. data_off + uncomp_size],
            });
        }

        return .{
            .raw = raw,
            .is_mmap = is_mmap,
            .owned_buf = owned_buf,
            .entries = try list.toOwnedSlice(alloc),
        };
    }

    pub fn openFd(alloc: std.mem.Allocator, fd: c_int) !ZipArchive {
        defer _ = bionic.close(fd);

        const size_off = bionic.lseek(fd, 0, bionic.SEEK_END);
        if (size_off <= 0) return error.EmptyFile;
        _ = bionic.lseek(fd, 0, bionic.SEEK_SET);

        const size: usize = @intCast(size_off);
        const mapped = bionic.mmap(null, size, bionic.PROT_READ, bionic.MAP_PRIVATE, fd, 0);
        if (mapped == null or mapped == bionic.MAP_FAILED) {
            return error.MmapFailed;
        }

        const slice: [*]const u8 = @ptrCast(mapped.?);
        const raw = slice[0..size];
        return parse(alloc, raw, true, null) catch |err| {
            _ = bionic.munmap(mapped.?, size);
            return err;
        };
    }

    pub fn deinit(self: *ZipArchive, alloc: std.mem.Allocator) void {
        alloc.free(self.entries);
        if (self.is_mmap and self.raw.len > 0) {
            _ = bionic.munmap(@ptrCast(@constCast(self.raw.ptr)), self.raw.len);
        } else if (self.owned_buf) |buf| {
            alloc.free(buf);
        }
        self.raw = &.{};
        self.owned_buf = null;
        self.entries = &.{};
    }

    pub fn find(self: *const ZipArchive, path: []const u8) ?Entry {
        const target = normalizePath(path);
        for (self.entries) |entry| {
            if (std.mem.eql(u8, entry.name, target)) return entry;
        }
        return null;
    }
};

pub const MAX_SLOTS: usize = 16;

const BundleSlot = struct {
    code: ZipArchive,
    res: ?ZipArchive = null,
    apk_mmap: ?[]const u8 = null,
    entry_buf: [256]u8 = @splat(0),
    entry_len: usize = 0,
};

var g_lock: sync.SpinLock = .{};
var g_slots: [MAX_SLOTS]?BundleSlot = @splat(null);
var g_slot_count: usize = 0;
var g_active_slot: usize = 0;

fn clearAllLocked() void {
    var i: usize = 0;
    while (i < MAX_SLOTS) : (i += 1) {
        if (g_slots[i]) |*slot| {
            slot.code.deinit(bundle_alloc);
            if (slot.res) |*r| r.deinit(bundle_alloc);
            if (slot.apk_mmap) |m| {
                if (m.len > 0) _ = bionic.munmap(@ptrCast(@constCast(m.ptr)), m.len);
            }
            g_slots[i] = null;
        }
    }
    g_slot_count = 0;
    g_active_slot = 0;
}

pub fn isActive() bool {
    g_lock.lock();
    defer g_lock.unlock();
    return g_slot_count > 0;
}

pub fn slotCount() usize {
    g_lock.lock();
    defer g_lock.unlock();
    return g_slot_count;
}

pub fn activeSlot() usize {
    g_lock.lock();
    defer g_lock.unlock();
    return g_active_slot;
}

pub fn setActiveSlot(slot_idx: usize) void {
    g_lock.lock();
    defer g_lock.unlock();
    if (slot_idx < g_slot_count and g_slots[slot_idx] != null) {
        g_active_slot = slot_idx;
    }
}

pub fn unmountAll() void {
    g_lock.lock();
    defer g_lock.unlock();
    clearAllLocked();
}

pub fn mountFds(code_fd: c_int, res_fd: c_int) bool {
    g_lock.lock();
    clearAllLocked();
    g_lock.unlock();
    return appendFds(code_fd, res_fd) != null;
}

pub fn appendFds(code_fd: c_int, res_fd: c_int) ?usize {
    if (code_fd < 0) {
        if (res_fd >= 0) _ = bionic.close(res_fd);
        return null;
    }

    g_lock.lock();
    const can_append = g_slot_count < MAX_SLOTS;
    g_lock.unlock();
    if (!can_append) {
        _ = bionic.close(code_fd);
        if (res_fd >= 0) _ = bionic.close(res_fd);
        return null;
    }

    var code_arch = ZipArchive.openFd(bundle_alloc, code_fd) catch |err| {
        logErr("[Bundle] failed to mount code.sly: {s}", .{@errorName(err)});
        if (res_fd >= 0) _ = bionic.close(res_fd);
        return null;
    };

    var res_arch: ?ZipArchive = null;
    if (res_fd >= 0) {
        res_arch = ZipArchive.openFd(bundle_alloc, res_fd) catch |err| blk: {
            logWarn("[Bundle] failed to mount res.sly: {s}", .{@errorName(err)});
            break :blk null;
        };
    }

    g_lock.lock();
    defer g_lock.unlock();
    if (g_slot_count >= MAX_SLOTS) {
        code_arch.deinit(bundle_alloc);
        if (res_arch) |*r| r.deinit(bundle_alloc);
        return null;
    }
    const idx = g_slot_count;
    g_slots[idx] = .{
        .code = code_arch,
        .res = res_arch,
    };
    g_slot_count += 1;
    return idx;
}

/// 在只读 APK/ZIP 内存中静默检索指定的 ZIP_STORED (method=0) 条目切片（零拷贝、不分配内存）
pub fn findStoredEntryInZip(raw: []const u8, target_name: []const u8) ?[]const u8 {
    if (raw.len < 22) return null;
    const norm_target = normalizePath(target_name);
    if (norm_target.len == 0) return null;

    const max_back: usize = @min(raw.len, 22 + 65535);
    const search_start = raw.len - max_back;
    var eocd_opt: ?usize = null;

    var pos: usize = raw.len - 22;
    while (true) {
        if (std.mem.readInt(u32, raw[pos..][0..4], .little) == 0x06054b50) {
            const cmt_len = std.mem.readInt(u16, raw[pos + 20 ..][0..2], .little);
            if (pos + 22 + cmt_len == raw.len) {
                eocd_opt = pos;
                break;
            }
        }
        if (pos == search_start) break;
        pos -= 1;
    }

    const eocd_pos = eocd_opt orelse return null;
    const cd_entries = std.mem.readInt(u16, raw[eocd_pos + 10 ..][0..2], .little);
    const cd_size = std.mem.readInt(u32, raw[eocd_pos + 12 ..][0..4], .little);
    const cd_offset = std.mem.readInt(u32, raw[eocd_pos + 16 ..][0..4], .little);
    if (cd_entries == 0xFFFF or @as(u64, cd_offset) + @as(u64, cd_size) > raw.len) return null;

    var cd_pos: usize = cd_offset;
    const cd_end: usize = cd_offset + cd_size;
    var i: u16 = 0;
    while (i < cd_entries and cd_pos + 46 <= cd_end) : (i += 1) {
        if (std.mem.readInt(u32, raw[cd_pos..][0..4], .little) != 0x02014b50) return null;
        const method = std.mem.readInt(u16, raw[cd_pos + 10 ..][0..2], .little);
        const uncomp_size = std.mem.readInt(u32, raw[cd_pos + 24 ..][0..4], .little);
        const name_len = std.mem.readInt(u16, raw[cd_pos + 28 ..][0..2], .little);
        const extra_len = std.mem.readInt(u16, raw[cd_pos + 30 ..][0..2], .little);
        const cmt_len = std.mem.readInt(u16, raw[cd_pos + 32 ..][0..2], .little);
        const lfh_off = std.mem.readInt(u32, raw[cd_pos + 42 ..][0..4], .little);

        const rec_hdr_end = cd_pos + 46;
        const total_var = @as(usize, name_len) + @as(usize, extra_len) + @as(usize, cmt_len);
        if (rec_hdr_end + total_var > cd_end) return null;

        const raw_name = raw[rec_hdr_end .. rec_hdr_end + name_len];
        cd_pos = rec_hdr_end + total_var;

        if (method != 0) continue;
        if (!std.mem.eql(u8, normalizePath(raw_name), norm_target)) continue;
        if (@as(u64, lfh_off) + 30 > raw.len) return null;
        if (std.mem.readInt(u32, raw[lfh_off..][0..4], .little) != 0x04034b50) return null;

        const lfh_name_len = std.mem.readInt(u16, raw[lfh_off + 26 ..][0..2], .little);
        const lfh_extra_len = std.mem.readInt(u16, raw[lfh_off + 28 ..][0..2], .little);
        const data_off_u64 = @as(u64, lfh_off) + 30 + @as(u64, lfh_name_len) + @as(u64, lfh_extra_len);
        if (data_off_u64 + @as(u64, uncomp_size) > raw.len) return null;

        const data_off: usize = @intCast(data_off_u64);
        return raw[data_off .. data_off + uncomp_size];
    }
    return null;
}

/// 从模块自身 APK fd 单次 mmap 零拷贝挂载内置 `assets/splyra_code.sly` 与 `assets/splyra_res.sly`
pub fn mountEmbeddedFromApkFd(apk_fd: c_int) bool {
    if (apk_fd < 0) return false;
    defer _ = bionic.close(apk_fd);

    const size_off = bionic.lseek(apk_fd, 0, bionic.SEEK_END);
    if (size_off <= 0) return false;
    _ = bionic.lseek(apk_fd, 0, bionic.SEEK_SET);

    const size: usize = @intCast(size_off);
    const mapped = bionic.mmap(null, size, bionic.PROT_READ, bionic.MAP_PRIVATE, apk_fd, 0);
    if (mapped == null or mapped == bionic.MAP_FAILED) {
        logErr("[Bundle] mmap standalone APK failed", .{});
        return false;
    }

    const slice: [*]const u8 = @ptrCast(mapped.?);
    const apk_raw = slice[0..size];

    const code_slice = findStoredEntryInZip(apk_raw, "assets/splyra_code.sly") orelse {
        _ = bionic.munmap(mapped.?, size);
        return false;
    };

    var code_arch = ZipArchive.parse(bundle_alloc, code_slice, false, null) catch |err| {
        logErr("[Bundle] failed to parse embedded splyra_code.sly: {s}", .{@errorName(err)});
        _ = bionic.munmap(mapped.?, size);
        return false;
    };

    var res_arch: ?ZipArchive = null;
    if (findStoredEntryInZip(apk_raw, "assets/splyra_res.sly")) |res_slice| {
        res_arch = ZipArchive.parse(bundle_alloc, res_slice, false, null) catch |err| blk: {
            logWarn("[Bundle] failed to parse embedded splyra_res.sly: {s}", .{@errorName(err)});
            break :blk null;
        };
    }

    g_lock.lock();
    defer g_lock.unlock();
    clearAllLocked();
    g_slots[0] = .{
        .code = code_arch,
        .res = res_arch,
        .apk_mmap = apk_raw,
    };
    g_slot_count = 1;
    g_active_slot = 0;
    // code_arch / res_arch 已接管成功；若上述分支提前 return 均已自行 munmap
    _ = &code_arch;
    return true;
}

pub fn mountBytes(code_bytes: []const u8, res_bytes: ?[]const u8) bool {
    g_lock.lock();
    clearAllLocked();
    g_lock.unlock();
    return appendBytes(code_bytes, res_bytes) != null;
}

pub fn appendBytes(code_bytes: []const u8, res_bytes: ?[]const u8) ?usize {
    g_lock.lock();
    const can_append = g_slot_count < MAX_SLOTS;
    g_lock.unlock();
    if (!can_append) return null;

    const code_copy = bundle_alloc.dupe(u8, code_bytes) catch return null;
    var code_arch = ZipArchive.parse(bundle_alloc, code_copy, false, code_copy) catch {
        bundle_alloc.free(code_copy);
        return null;
    };

    var res_arch: ?ZipArchive = null;
    if (res_bytes) |rb| {
        if (rb.len > 0) {
            if (bundle_alloc.dupe(u8, rb)) |res_copy| {
                res_arch = ZipArchive.parse(bundle_alloc, res_copy, false, res_copy) catch blk: {
                    bundle_alloc.free(res_copy);
                    break :blk null;
                };
            } else |_| {}
        }
    }

    g_lock.lock();
    defer g_lock.unlock();
    if (g_slot_count >= MAX_SLOTS) {
        code_arch.deinit(bundle_alloc);
        if (res_arch) |*r| r.deinit(bundle_alloc);
        return null;
    }
    const idx = g_slot_count;
    g_slots[idx] = .{
        .code = code_arch,
        .res = res_arch,
    };
    g_slot_count += 1;
    return idx;
}

fn slotPtrLocked(slot_idx: usize) ?*BundleSlot {
    if (slot_idx >= MAX_SLOTS) return null;
    return if (g_slots[slot_idx]) |*s| s else null;
}

fn findEntryLocked(slot_idx: usize, path: []const u8) ?Entry {
    const slot = slotPtrLocked(slot_idx) orelse return null;
    if (slot.code.find(path)) |e| return e;
    if (slot.res) |*r| {
        if (r.find(path)) |e| return e;
    }
    return null;
}

pub fn findEntryInSlot(slot_idx: usize, path: []const u8) ?Entry {
    g_lock.lock();
    defer g_lock.unlock();
    return findEntryLocked(slot_idx, path);
}

pub fn findEntry(path: []const u8) ?Entry {
    g_lock.lock();
    defer g_lock.unlock();
    return findEntryLocked(g_active_slot, path);
}

pub fn findFileInSlot(slot_idx: usize, path: []const u8) ?[]const u8 {
    return if (findEntryInSlot(slot_idx, path)) |e| e.data else null;
}

pub fn findFile(path: []const u8) ?[]const u8 {
    return if (findEntry(path)) |e| e.data else null;
}

pub fn findSoEntryInSlot(slot_idx: usize, name_or_path: []const u8) ?Entry {
    if (name_or_path.len == 0 or name_or_path.len > 220) return null;
    if (std.mem.indexOf(u8, name_or_path, "..") != null) return null;
    const raw = normalizePath(name_or_path);
    if (raw.len == 0) return null;

    const abi = sys_lib.currentAbi();
    g_lock.lock();
    defer g_lock.unlock();

    if (findEntryLocked(slot_idx, raw)) |e| return e;

    var buf: [320]u8 = undefined;
    if (std.fmt.bufPrint(&buf, "libs/{s}/{s}", .{ abi, raw })) |p| {
        if (findEntryLocked(slot_idx, p)) |e| return e;
    } else |_| {}

    const has_so = std.mem.endsWith(u8, raw, ".so");
    const has_lib_prefix = std.mem.startsWith(u8, raw, "lib");
    if (!has_lib_prefix and !has_so) {
        if (std.fmt.bufPrint(&buf, "libs/{s}/lib{s}.so", .{ abi, raw })) |p| {
            if (findEntryLocked(slot_idx, p)) |e| return e;
        } else |_| {}
    }
    if (!has_so) {
        if (std.fmt.bufPrint(&buf, "libs/{s}/{s}.so", .{ abi, raw })) |p| {
            if (findEntryLocked(slot_idx, p)) |e| return e;
        } else |_| {}
    }

    if (std.fmt.bufPrint(&buf, "jni/{s}/{s}", .{ abi, raw })) |p| {
        if (findEntryLocked(slot_idx, p)) |e| return e;
    } else |_| {}
    if (!has_lib_prefix and !has_so) {
        if (std.fmt.bufPrint(&buf, "jni/{s}/lib{s}.so", .{ abi, raw })) |p| {
            if (findEntryLocked(slot_idx, p)) |e| return e;
        } else |_| {}
    }
    return null;
}

pub fn findSoEntry(name_or_path: []const u8) ?Entry {
    return findSoEntryInSlot(activeSlot(), name_or_path);
}

pub fn findDexEntryInSlot(slot_idx: usize, name_or_path: []const u8) ?Entry {
    if (name_or_path.len == 0 or name_or_path.len > 220) return null;
    if (std.mem.indexOf(u8, name_or_path, "..") != null) return null;
    const raw = normalizePath(name_or_path);
    if (raw.len == 0) return null;

    g_lock.lock();
    defer g_lock.unlock();

    if (findEntryLocked(slot_idx, raw)) |e| return e;

    var buf: [320]u8 = undefined;
    if (std.fmt.bufPrint(&buf, "dex/{s}", .{raw})) |p| {
        if (findEntryLocked(slot_idx, p)) |e| return e;
    } else |_| {}

    const has_ext = std.mem.endsWith(u8, raw, ".dex") or
        std.mem.endsWith(u8, raw, ".jar") or
        std.mem.endsWith(u8, raw, ".apk");
    if (!has_ext) {
        if (std.fmt.bufPrint(&buf, "dex/{s}.dex", .{raw})) |p| {
            if (findEntryLocked(slot_idx, p)) |e| return e;
        } else |_| {}
    }
    return null;
}

pub fn findDexEntry(name_or_path: []const u8) ?Entry {
    return findDexEntryInSlot(activeSlot(), name_or_path);
}

pub fn defaultModeForPath(path: []const u8) u32 {
    if (std.mem.endsWith(u8, path, ".so")) return 0o755;
    if (std.mem.endsWith(u8, path, ".dex") or
        std.mem.endsWith(u8, path, ".jar") or
        std.mem.endsWith(u8, path, ".apk"))
    {
        return 0o444;
    }
    return 0o644;
}

pub const ExtractOpts = struct {
    dest_path: ?[]const u8 = null,
    base_dir: ?[]const u8 = null,
    mode: ?u32 = null,
    force: bool = false,
};

fn mkdirs(dir_path: []const u8, mode: c_uint) bool {
    if (dir_path.len == 0 or dir_path.len >= 1020) return false;
    var buf: [1024:0]u8 = @splat(0);
    @memcpy(buf[0..dir_path.len], dir_path);
    buf[dir_path.len] = 0;

    var i: usize = 0;
    if (buf[0] == '/') i = 1;
    while (i < dir_path.len) : (i += 1) {
        if (buf[i] == '/') {
            buf[i] = 0;
            _ = bionic.mkdir(&buf, mode);
            buf[i] = '/';
        }
    }
    _ = bionic.mkdir(&buf, mode);
    return bionic.access(&buf, bionic.W_OK | bionic.X_OK) == 0;
}

fn resolvePrivateCacheBase(out_buf: *[512]u8, explicit_base: ?[]const u8) ![]const u8 {
    if (explicit_base) |eb| {
        if (eb.len > 0) {
            if (eb.len >= out_buf.len) return error.PathTooLong;
            var trimmed = eb;
            while (trimmed.len > 0 and trimmed[trimmed.len - 1] == '/') {
                trimmed = trimmed[0 .. trimmed.len - 1];
            }
            if (trimmed.len == 0) return error.InvalidPath;
            @memcpy(out_buf[0..trimmed.len], trimmed);
            const slice = out_buf[0..trimmed.len];
            if (!mkdirs(slice, 0o755)) return error.MkdirFailed;
            return slice;
        }
    }

    if (!is_android) {
        const host_dir = "/tmp/splyra_bundle_test";
        @memcpy(out_buf[0..host_dir.len], host_dir);
        const slice = out_buf[0..host_dir.len];
        if (!mkdirs(slice, 0o755)) return error.MkdirFailed;
        return slice;
    }

    var pkg_buf: [512]u8 = undefined;
    const pkg = sys_lib.currentPackageName(&pkg_buf);
    if (pkg.len == 0 or std.mem.eql(u8, pkg, "<pre-initialized>")) {
        return error.NoPackageName;
    }

    const uid = bionic.getuid();
    const user_id = uid / 100000;

    // user 0 上内核 maps / Bionic realpath 规范化为 /data/data/<pkg>，优先使用以匹配 Module.base
    if (user_id == 0) {
        if (std.fmt.bufPrint(out_buf, "/data/data/{s}/code_cache/splyra_bundle", .{pkg})) |p| {
            if (mkdirs(p, 0o755)) return p;
        } else |_| {}
        if (std.fmt.bufPrint(out_buf, "/data/data/{s}/cache/splyra_bundle", .{pkg})) |p| {
            if (mkdirs(p, 0o755)) return p;
        } else |_| {}
    }

    if (std.fmt.bufPrint(out_buf, "/data/user/{d}/{s}/code_cache/splyra_bundle", .{ user_id, pkg })) |p| {
        if (mkdirs(p, 0o755)) return p;
    } else |_| {}
    if (std.fmt.bufPrint(out_buf, "/data/user/{d}/{s}/cache/splyra_bundle", .{ user_id, pkg })) |p| {
        if (mkdirs(p, 0o755)) return p;
    } else |_| {}
    if (user_id != 0) {
        if (std.fmt.bufPrint(out_buf, "/data/data/{s}/code_cache/splyra_bundle", .{pkg})) |p| {
            if (mkdirs(p, 0o755)) return p;
        } else |_| {}
        if (std.fmt.bufPrint(out_buf, "/data/data/{s}/cache/splyra_bundle", .{pkg})) |p| {
            if (mkdirs(p, 0o755)) return p;
        } else |_| {}
    }
    return error.NoWritableCacheDir;
}

pub fn extractEntry(entry: Entry, opts: ExtractOpts, out_buf: *[1024]u8) ![]const u8 {
    const rel = normalizePath(entry.name);
    if (rel.len == 0 or std.mem.indexOf(u8, rel, "..") != null or std.mem.indexOfScalar(u8, rel, 0) != null) {
        return error.InvalidEntryPath;
    }

    const mode: c_uint = @intCast(opts.mode orelse defaultModeForPath(rel));
    var target_len: usize = 0;

    if (opts.dest_path) |dp| {
        if (dp.len == 0 or dp.len + 1 >= out_buf.len or std.mem.indexOfScalar(u8, dp, 0) != null) {
            return error.InvalidDestPath;
        }
        @memcpy(out_buf[0..dp.len], dp);
        target_len = dp.len;
    } else {
        var base_buf: [512]u8 = undefined;
        const base = try resolvePrivateCacheBase(&base_buf, opts.base_dir);

        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(entry.data, &digest, .{});
        const hex_chars = "0123456789abcdef";
        var hash16: [16]u8 = undefined;
        for (digest[0..8], 0..) |b, idx| {
            hash16[idx * 2] = hex_chars[b >> 4];
            hash16[idx * 2 + 1] = hex_chars[b & 0x0f];
        }

        const formatted = std.fmt.bufPrint(out_buf[0 .. out_buf.len - 1], "{s}/{s}/{s}", .{ base, hash16, rel }) catch {
            return error.PathTooLong;
        };
        target_len = formatted.len;
    }

    out_buf[target_len] = 0;
    const target_slice = out_buf[0..target_len];
    const target_z: [*:0]const u8 = @ptrCast(out_buf[0..target_len :0]);

    if (std.mem.lastIndexOfScalar(u8, target_slice, '/')) |slash| {
        if (slash > 0) {
            if (!mkdirs(target_slice[0..slash], 0o755)) return error.MkdirFailed;
        }
    }

    if (!opts.force) {
        const existing_fd = bionic.open(target_z, bionic.O_RDONLY);
        if (existing_fd >= 0) {
            const sz = bionic.lseek(existing_fd, 0, bionic.SEEK_END);
            _ = bionic.close(existing_fd);
            if (sz >= 0 and @as(usize, @intCast(sz)) == entry.data.len) {
                _ = bionic.chmod(target_z, mode);
                return target_slice;
            }
        }
    }

    var tmp_buf: [1088:0]u8 = @splat(0);
    const tid: c_int = if (is_android or builtin.os.tag == .linux) @intCast(std.os.linux.gettid()) else 0;
    const tmp_slice = std.fmt.bufPrint(&tmp_buf, "{s}.tmp.{d}.{d}", .{ target_slice, bionic.getpid(), tid }) catch {
        return error.PathTooLong;
    };
    tmp_buf[tmp_slice.len] = 0;
    const tmp_z: [*:0]const u8 = @ptrCast(tmp_buf[0..tmp_slice.len :0]);

    const fd = bionic.open(tmp_z, bionic.O_WRONLY | bionic.O_CREAT | bionic.O_TRUNC, @as(c_uint, 0o600));
    if (fd < 0) return error.OpenFailed;

    var written: usize = 0;
    while (written < entry.data.len) {
        const n = bionic.write(fd, entry.data[written..].ptr, entry.data.len - written);
        if (n <= 0) {
            _ = bionic.close(fd);
            _ = bionic.unlink(tmp_z);
            return error.WriteFailed;
        }
        written += @intCast(n);
    }

    // Rename 前先设为目标权限（例如 .dex 必须 0444 只读，满足 Android 14+ DCL 校验）
    _ = bionic.fchmod(fd, mode);
    _ = bionic.close(fd);

    if (bionic.rename(tmp_z, target_z) != 0) {
        _ = bionic.unlink(tmp_z);
        return error.RenameFailed;
    }
    return target_slice;
}

pub fn codeEntriesInSlot(slot_idx: usize) []const Entry {
    g_lock.lock();
    defer g_lock.unlock();
    const slot = slotPtrLocked(slot_idx) orelse return &.{};
    return slot.code.entries;
}

pub fn codeEntries() []const Entry {
    return codeEntriesInSlot(activeSlot());
}

pub fn resEntriesInSlot(slot_idx: usize) []const Entry {
    g_lock.lock();
    defer g_lock.unlock();
    const slot = slotPtrLocked(slot_idx) orelse return &.{};
    return if (slot.res) |r| r.entries else &.{};
}

pub fn resEntries() []const Entry {
    return resEntriesInSlot(activeSlot());
}

pub fn entryNameInSlot(slot_idx: usize) []const u8 {
    g_lock.lock();
    defer g_lock.unlock();
    const slot = slotPtrLocked(slot_idx) orelse return "";
    return slot.entry_buf[0..slot.entry_len];
}

pub fn entryName() []const u8 {
    return entryNameInSlot(activeSlot());
}

fn extractJsonStringField(json_bytes: []const u8, key_quoted: []const u8) ?[]const u8 {
    var search_from: usize = 0;
    while (std.mem.indexOfPos(u8, json_bytes, search_from, key_quoted)) |idx| {
        var i = idx + key_quoted.len;
        while (i < json_bytes.len and (json_bytes[i] == ' ' or json_bytes[i] == '\t' or json_bytes[i] == '\r' or json_bytes[i] == '\n')) : (i += 1) {}
        if (i >= json_bytes.len or json_bytes[i] != ':') {
            search_from = idx + key_quoted.len;
            continue;
        }
        i += 1;
        while (i < json_bytes.len and (json_bytes[i] == ' ' or json_bytes[i] == '\t' or json_bytes[i] == '\r' or json_bytes[i] == '\n')) : (i += 1) {}
        if (i >= json_bytes.len or json_bytes[i] != '"') {
            search_from = idx + key_quoted.len;
            continue;
        }
        i += 1;
        const start = i;
        while (i < json_bytes.len) : (i += 1) {
            if (json_bytes[i] == '\\') {
                i += 1;
                continue;
            }
            if (json_bytes[i] == '"') {
                return normalizePath(json_bytes[start..i]);
            }
        }
        return null;
    }
    return null;
}

fn setResolvedEntryName(slot: *BundleSlot, name: []const u8) void {
    const n = @min(name.len, slot.entry_buf.len);
    if (n > 0) @memcpy(slot.entry_buf[0..n], name[0..n]);
    slot.entry_len = n;
}

fn findDeclaredOrFallback(
    slot: *BundleSlot,
    json_key: []const u8,
    fallbacks: []const []const u8,
) ?Entry {
    const code = &slot.code;
    if (code.find("splyra.json")) |mf| {
        if (extractJsonStringField(mf.data, json_key)) |declared| {
            if (std.mem.endsWith(u8, declared, ".lua")) {
                var luac_buf: [260]u8 = undefined;
                if (declared.len + 1 <= luac_buf.len) {
                    @memcpy(luac_buf[0..declared.len], declared);
                    luac_buf[declared.len] = 'c';
                    if (code.find(luac_buf[0 .. declared.len + 1])) |e| {
                        setResolvedEntryName(slot, e.name);
                        return e;
                    }
                }
            }
            if (code.find(declared)) |e| {
                setResolvedEntryName(slot, e.name);
                return e;
            }
        }
    }

    for (fallbacks) |cand| {
        if (code.find(cand)) |e| {
            setResolvedEntryName(slot, e.name);
            return e;
        }
    }
    return null;
}

pub fn resolveEntryScriptInSlot(slot_idx: usize) ?Entry {
    g_lock.lock();
    defer g_lock.unlock();
    const slot = slotPtrLocked(slot_idx) orelse return null;
    const fallbacks = [_][]const u8{
        "src/main.luac",
        "src/main.lua",
        "main.luac",
        "main.lua",
    };
    return findDeclaredOrFallback(slot, "\"entry\"", &fallbacks);
}

pub fn resolveEntryScript() ?Entry {
    return resolveEntryScriptInSlot(activeSlot());
}

pub fn resolvePageScriptInSlot(slot_idx: usize) ?Entry {
    g_lock.lock();
    defer g_lock.unlock();
    const slot = slotPtrLocked(slot_idx) orelse return null;
    const fallbacks = [_][]const u8{
        "src/page.luac",
        "src/page.lua",
        "page.luac",
        "page.lua",
    };
    return findDeclaredOrFallback(slot, "\"page\"", &fallbacks);
}

pub fn resolvePageScript() ?Entry {
    return resolvePageScriptInSlot(activeSlot());
}

pub fn resolveLuaModuleInSlot(slot_idx: usize, mod_name: []const u8) ?Entry {
    if (mod_name.len == 0 or mod_name.len > 220) return null;
    if (std.mem.indexOf(u8, mod_name, "..") != null) return null;

    var rel_buf: [256]u8 = undefined;
    var rel_len: usize = 0;
    for (mod_name) |ch| {
        if (ch == '\\') return null;
        rel_buf[rel_len] = if (ch == '.') '/' else ch;
        rel_len += 1;
    }
    const rel = normalizePath(rel_buf[0..rel_len]);
    if (rel.len == 0) return null;

    g_lock.lock();
    defer g_lock.unlock();
    const slot = slotPtrLocked(slot_idx) orelse return null;
    const code = &slot.code;

    const prefixes = [_][]const u8{ "src/", "" };
    const suffixes = [_][]const u8{ ".luac", ".lua", "/init.luac", "/init.lua" };

    var cand_buf: [280]u8 = undefined;
    for (prefixes) |pre| {
        for (suffixes) |suf| {
            const need = pre.len + rel.len + suf.len;
            if (need > cand_buf.len) continue;
            @memcpy(cand_buf[0..pre.len], pre);
            @memcpy(cand_buf[pre.len..][0..rel.len], rel);
            @memcpy(cand_buf[pre.len + rel.len ..][0..suf.len], suf);
            if (code.find(cand_buf[0..need])) |e| return e;
        }
    }
    return null;
}

pub fn resolveLuaModule(mod_name: []const u8) ?Entry {
    return resolveLuaModuleInSlot(activeSlot(), mod_name);
}

// ==================== 单元测试辅助：内存构造 ZIP STORE 包 ====================

pub fn buildTestStoreZip(alloc: std.mem.Allocator, items: []const Entry) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);

    const OffsetRec = struct { name: []const u8, data: []const u8, lfh_off: u32 };
    var recs = try std.ArrayList(OffsetRec).initCapacity(alloc, items.len);
    defer recs.deinit(alloc);

    for (items) |it| {
        const lfh_off: u32 = @intCast(out.items.len);
        try out.appendSlice(alloc, &[_]u8{ 'P', 'K', 3, 4 }); // LFH sig
        try out.appendSlice(alloc, &[_]u8{ 20, 0, 0, 0, 0, 0 }); // ver, flags, method=STORE
        try out.appendSlice(alloc, &[_]u8{ 0, 0, 0, 0, 0, 0, 0, 0 }); // time, date, crc=0
        var sz_buf: [4]u8 = undefined;
        std.mem.writeInt(u32, &sz_buf, @intCast(it.data.len), .little);
        try out.appendSlice(alloc, &sz_buf); // comp
        try out.appendSlice(alloc, &sz_buf); // uncomp
        var nl_buf: [2]u8 = undefined;
        std.mem.writeInt(u16, &nl_buf, @intCast(it.name.len), .little);
        try out.appendSlice(alloc, &nl_buf);
        try out.appendSlice(alloc, &[_]u8{ 0, 0 }); // extra len
        try out.appendSlice(alloc, it.name);
        try out.appendSlice(alloc, it.data);
        try recs.append(alloc, .{ .name = it.name, .data = it.data, .lfh_off = lfh_off });
    }

    const cd_offset: u32 = @intCast(out.items.len);
    for (recs.items) |r| {
        try out.appendSlice(alloc, &[_]u8{ 'P', 'K', 1, 2 }); // CD sig
        try out.appendSlice(alloc, &[_]u8{ 20, 0, 20, 0, 0, 0, 0, 0 }); // ver made/need, flags, method=STORE
        try out.appendSlice(alloc, &[_]u8{ 0, 0, 0, 0, 0, 0, 0, 0 }); // time, date, crc=0
        var sz_buf: [4]u8 = undefined;
        std.mem.writeInt(u32, &sz_buf, @intCast(r.data.len), .little);
        try out.appendSlice(alloc, &sz_buf);
        try out.appendSlice(alloc, &sz_buf);
        var nl_buf: [2]u8 = undefined;
        std.mem.writeInt(u16, &nl_buf, @intCast(r.name.len), .little);
        try out.appendSlice(alloc, &nl_buf);
        try out.appendSlice(alloc, &[_]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }); // extra, cmt, disk, attrs
        var off_buf: [4]u8 = undefined;
        std.mem.writeInt(u32, &off_buf, r.lfh_off, .little);
        try out.appendSlice(alloc, &off_buf);
        try out.appendSlice(alloc, r.name);
    }

    const cd_size: u32 = @intCast(out.items.len - cd_offset);
    try out.appendSlice(alloc, &[_]u8{ 'P', 'K', 5, 6, 0, 0, 0, 0 });
    var cnt_buf: [2]u8 = undefined;
    std.mem.writeInt(u16, &cnt_buf, @intCast(recs.items.len), .little);
    try out.appendSlice(alloc, &cnt_buf);
    try out.appendSlice(alloc, &cnt_buf);
    var u32_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &u32_buf, cd_size, .little);
    try out.appendSlice(alloc, &u32_buf);
    std.mem.writeInt(u32, &u32_buf, cd_offset, .little);
    try out.appendSlice(alloc, &u32_buf);
    try out.appendSlice(alloc, &[_]u8{ 0, 0 }); // comment len=0

    return out.toOwnedSlice(alloc);
}

test "bundle ZipArchive parse, entry resolution, and module lookup" {
    const alloc = std.testing.allocator;
    const code_zip = try buildTestStoreZip(alloc, &.{
        .{ .name = "splyra.json", .data = "{\"name\":\"demo\",\"entry\":\"src/custom.lua\"}" },
        .{ .name = "src/custom.lua", .data = "return 'custom_entry'" },
        .{ .name = "src/utils/helper.lua", .data = "return { v = 7 }" },
        .{ .name = "src/pkg/init.lua", .data = "return 'pkg_init'" },
    });
    defer alloc.free(code_zip);

    const res_zip = try buildTestStoreZip(alloc, &.{
        .{ .name = "assets/config.json", .data = "{\"ok\":true}" },
    });
    defer alloc.free(res_zip);

    try std.testing.expect(mountBytes(code_zip, res_zip));
    defer unmountAll();

    const entry = resolveEntryScript() orelse return error.MissingEntry;
    try std.testing.expectEqualStrings("src/custom.lua", entry.name);
    try std.testing.expectEqualStrings("return 'custom_entry'", entry.data);

    const m1 = resolveLuaModule("utils.helper") orelse return error.MissingHelper;
    try std.testing.expectEqualStrings("src/utils/helper.lua", m1.name);

    const m2 = resolveLuaModule("pkg") orelse return error.MissingPkgInit;
    try std.testing.expectEqualStrings("src/pkg/init.lua", m2.name);

    try std.testing.expect(resolveLuaModule("../secret") == null);
    try std.testing.expectEqualStrings("{\"ok\":true}", findFile("assets/config.json").?);

    // 模拟内嵌 assets/splyra_code.sly 与 assets/splyra_res.sly 的外层 APK ZIP
    const mock_apk = try buildTestStoreZip(alloc, &.{
        .{ .name = "AndroidManifest.xml", .data = "mock_axml" },
        .{ .name = "assets/splyra_code.sly", .data = code_zip },
        .{ .name = "assets/splyra_res.sly", .data = res_zip },
    });
    defer alloc.free(mock_apk);

    const emb_code = findStoredEntryInZip(mock_apk, "assets/splyra_code.sly") orelse return error.MissingEmbeddedCode;
    const emb_res = findStoredEntryInZip(mock_apk, "assets/splyra_res.sly") orelse return error.MissingEmbeddedRes;
    try std.testing.expectEqualSlices(u8, code_zip, emb_code);
    try std.testing.expectEqualSlices(u8, res_zip, emb_res);
    try std.testing.expect(findStoredEntryInZip(mock_apk, "assets/missing.sly") == null);
    try std.testing.expect(resolvePageScript() == null);

    // 测试 "page" 声明与 src/page.lua 回退解析
    const page_zip_decl = try buildTestStoreZip(alloc, &.{
        .{ .name = "splyra.json", .data = "{\"name\":\"demo\",\"page\":\"src/ui/home.lua\"}" },
        .{ .name = "src/ui/home.lua", .data = "return 'custom_page'" },
        .{ .name = "src/page.lua", .data = "return 'fallback_page'" },
    });
    defer alloc.free(page_zip_decl);
    try std.testing.expect(mountBytes(page_zip_decl, null));
    const page_decl = resolvePageScript() orelse return error.MissingDeclaredPage;
    try std.testing.expectEqualStrings("src/ui/home.lua", page_decl.name);

    const page_zip_fb = try buildTestStoreZip(alloc, &.{
        .{ .name = "src/page.lua", .data = "return 'fallback_page'" },
    });
    defer alloc.free(page_zip_fb);
    try std.testing.expect(mountBytes(page_zip_fb, null));
    const page_fb = resolvePageScript() orelse return error.MissingFallbackPage;
    try std.testing.expectEqualStrings("src/page.lua", page_fb.name);
}
