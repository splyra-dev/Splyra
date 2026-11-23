//! /proc/self/maps 流式解析与查询（对标 KittyMemory::ProcMap / getMapsByName）
const std = @import("std");
const bionic = @import("../head/bionic.zig");

pub const PROT_READ: c_int = 0x1;
pub const PROT_WRITE: c_int = 0x2;
pub const PROT_EXEC: c_int = 0x4;

pub const ProcMap = struct {
    start: usize = 0,
    end: usize = 0,
    perms: [4]u8 = .{ '-', '-', '-', '-' },
    offset: usize = 0,
    inode: usize = 0,
    pathname_buf: [256]u8 = undefined,
    pathname_len: usize = 0,

    pub fn pathname(self: *const ProcMap) []const u8 {
        return self.pathname_buf[0..self.pathname_len];
    }

    pub fn length(self: *const ProcMap) usize {
        return self.end - self.start;
    }

    pub fn isReadable(self: *const ProcMap) bool {
        return self.perms[0] == 'r';
    }

    pub fn isWritable(self: *const ProcMap) bool {
        return self.perms[1] == 'w';
    }

    pub fn isExecutable(self: *const ProcMap) bool {
        return self.perms[2] == 'x';
    }

    pub fn isShared(self: *const ProcMap) bool {
        return self.perms[3] == 's';
    }

    pub fn toProt(self: *const ProcMap) c_int {
        var prot: c_int = 0;
        if (self.isReadable()) prot |= PROT_READ;
        if (self.isWritable()) prot |= PROT_WRITE;
        if (self.isExecutable()) prot |= PROT_EXEC;
        return prot;
    }
};

/// 解析 /proc/self/maps 的单行文本（定长拷贝路径，零堆分配）
pub fn parseLine(line: []const u8) ?ProcMap {
    const trimmed = std.mem.trim(u8, line, " \t\r\n");
    if (trimmed.len == 0) return null;

    var it = std.mem.tokenizeScalar(u8, trimmed, ' ');
    const range_str = it.next() orelse return null;
    const perms_str = it.next() orelse return null;
    const offset_str = it.next() orelse return null;
    _ = it.next() orelse return null; // dev
    const inode_str = it.next() orelse return null;

    const dash = std.mem.indexOfScalar(u8, range_str, '-') orelse return null;
    const start = std.fmt.parseInt(usize, range_str[0..dash], 16) catch return null;
    const end = std.fmt.parseInt(usize, range_str[dash + 1 ..], 16) catch return null;
    if (perms_str.len < 4) return null;
    const offset = std.fmt.parseInt(usize, offset_str, 16) catch return null;
    const inode = std.fmt.parseInt(usize, inode_str, 10) catch 0;

    var map = ProcMap{
        .start = start,
        .end = end,
        .perms = perms_str[0..4].*,
        .offset = offset,
        .inode = inode,
    };

    const rest = std.mem.trimStart(u8, it.rest(), " \t");
    if (rest.len > 0) {
        const copy_len = @min(rest.len, map.pathname_buf.len);
        const src_start = rest.len - copy_len; // 超长时保留末尾（含文件名）
        @memcpy(map.pathname_buf[0..copy_len], rest[src_start..]);
        map.pathname_len = copy_len;
    }
    return map;
}

/// 流式遍历 /proc/self/maps 的每一条记录；回调返回 false 时提前停止遍历
pub fn forEachMap(ctx: anytype, comptime cb: fn (@TypeOf(ctx), ProcMap) bool) void {
    const fd = bionic.open("/proc/self/maps", bionic.O_RDONLY, @as(c_int, 0));
    if (fd < 0) return;
    defer _ = bionic.close(fd);

    var buf: [4096]u8 = undefined;
    var filled: usize = 0;

    while (true) {
        if (filled == buf.len) {
            // 单行超过 4KB：丢弃当前超长残片以免死循环
            filled = 0;
        }
        const n_raw = bionic.read(fd, buf[filled..].ptr, buf.len - filled);
        if (n_raw <= 0) break;
        filled += @intCast(n_raw);

        var start: usize = 0;
        while (std.mem.indexOfScalarPos(u8, buf[0..filled], start, '\n')) |nl| {
            const line = buf[start..nl];
            start = nl + 1;
            if (parseLine(line)) |m| {
                if (!cb(ctx, m)) return;
            }
        }

        const rem = filled - start;
        if (rem > 0 and start > 0) {
            std.mem.copyForwards(u8, buf[0..rem], buf[start..filled]);
        }
        filled = rem;
    }

    if (filled > 0) {
        if (parseLine(buf[0..filled])) |m| {
            _ = cb(ctx, m);
        }
    }
}

/// 查找包含指定地址的虚拟内存映射段
pub fn findMapByAddress(addr: usize) ?ProcMap {
    const Ctx = struct {
        target: usize,
        found: ?ProcMap = null,
        fn onMap(self: *@This(), m: ProcMap) bool {
            if (self.target >= m.start and self.target < m.end) {
                self.found = m;
                return false;
            }
            return true;
        }
    };
    var ctx = Ctx{ .target = addr };
    forEachMap(&ctx, Ctx.onMap);
    return ctx.found;
}

/// 通过 /proc/self/maps 获取目标 .so 的加载基址（首个匹配段的最小 start）
pub fn getLibraryBase(name_suffix: []const u8) ?usize {
    if (name_suffix.len == 0) return null;
    const Ctx = struct {
        suffix: []const u8,
        base: ?usize = null,
        fn onMap(self: *@This(), m: ProcMap) bool {
            const p = m.pathname();
            if (p.len > 0 and std.mem.endsWith(u8, p, self.suffix)) {
                if (self.base == null or m.start < self.base.?) {
                    self.base = m.start;
                }
            }
            return true;
        }
    };
    var ctx = Ctx{ .suffix = name_suffix };
    forEachMap(&ctx, Ctx.onMap);
    return ctx.base;
}

/// 收集所有匹配名称（空过滤条件则返回全部）的映射段
pub fn getMaps(allocator: std.mem.Allocator, filter: ?[]const u8) ![]ProcMap {
    const Ctx = struct {
        alloc: std.mem.Allocator,
        filter: ?[]const u8,
        list: std.ArrayList(ProcMap) = .empty,
        oom: bool = false,
        fn onMap(self: *@This(), m: ProcMap) bool {
            if (self.filter) |f| {
                if (f.len > 0 and std.mem.indexOf(u8, m.pathname(), f) == null) {
                    return true;
                }
            }
            self.list.append(self.alloc, m) catch {
                self.oom = true;
                return false;
            };
            return true;
        }
    };
    var ctx = Ctx{ .alloc = allocator, .filter = filter };
    errdefer ctx.list.deinit(allocator);
    forEachMap(&ctx, Ctx.onMap);
    if (ctx.oom) return error.OutOfMemory;
    return try ctx.list.toOwnedSlice(allocator);
}

test "memory.maps parseLine and forEachMap" {
    const line = "7a10000000-7a10020000 r-xp 00001000 fe:01 12345   /data/app/liba0x9.so";
    const m = parseLine(line) orelse return error.ParseFailed;
    try std.testing.expectEqual(@as(usize, 0x7a10000000), m.start);
    try std.testing.expectEqual(@as(usize, 0x7a10020000), m.end);
    try std.testing.expectEqual(@as(usize, 0x20000), m.length());
    try std.testing.expectEqual(@as(usize, 12345), m.inode);
    try std.testing.expect(m.isReadable() and m.isExecutable() and !m.isWritable());
    try std.testing.expectEqualStrings("/data/app/liba0x9.so", m.pathname());

    var local_var: u32 = 0x12345678;
    const found = findMapByAddress(@intFromPtr(&local_var)) orelse return error.SelfMapNotFound;
    try std.testing.expect(found.isReadable() and found.isWritable());
}
