//! 内存特征码与数据扫描（对标 KittyScanner）
const std = @import("std");
const maps = @import("maps.zig");
const mem_io = @import("io.zig");

const MAX_PATTERN_LEN: usize = 128;

pub const ParsedPattern = struct {
    bytes: [MAX_PATTERN_LEN]u8 = undefined,
    mask: [MAX_PATTERN_LEN]bool = undefined,
    len: usize = 0,
};

pub fn parseIdaPattern(ida_pattern: []const u8) ?ParsedPattern {
    var pat = ParsedPattern{};
    var it = std.mem.tokenizeScalar(u8, ida_pattern, ' ');
    while (it.next()) |tok| {
        if (pat.len >= MAX_PATTERN_LEN) return null;
        if (std.mem.eql(u8, tok, "?") or std.mem.eql(u8, tok, "??")) {
            pat.bytes[pat.len] = 0;
            pat.mask[pat.len] = false;
        } else {
            pat.bytes[pat.len] = std.fmt.parseInt(u8, tok, 16) catch return null;
            pat.mask[pat.len] = true;
        }
        pat.len += 1;
    }
    return if (pat.len > 0) pat else null;
}

pub fn scanSliceWithPattern(haystack: []const u8, pat: ParsedPattern) ?usize {
    if (pat.len == 0 or haystack.len < pat.len) return null;
    const limit = haystack.len - pat.len;
    var i: usize = 0;
    outer: while (i <= limit) : (i += 1) {
        for (0..pat.len) |j| {
            if (pat.mask[j] and haystack[i + j] != pat.bytes[j]) {
                continue :outer;
            }
        }
        return i;
    }
    return null;
}

/// 在给定切片内搜索 IDA 风格特征码，返回相对偏移（单元测试或已知切片可用）
pub fn findIdaPattern(haystack: []const u8, ida_pattern: []const u8) ?usize {
    const pat = parseIdaPattern(ida_pattern) orelse return null;
    return scanSliceWithPattern(haystack, pat);
}

/// 在 [start, end) 地址区间内安全搜索 IDA 特征码（先校验可读权限）
pub fn findIdaPatternFirst(start: usize, end: usize, ida_pattern: []const u8) ?usize {
    if (start == 0 or end <= start) return null;
    const pat = parseIdaPattern(ida_pattern) orelse return null;
    if (end - start < pat.len) return null;
    if (!mem_io.isReadable(start, end - start)) return null;

    const slice = @as([*]const u8, @ptrFromInt(start))[0 .. end - start];
    const rel = scanSliceWithPattern(slice, pat) orelse return null;
    return start + rel;
}

/// 在 [start, end) 地址区间内搜索全部匹配地址
pub fn findIdaPatternAll(allocator: std.mem.Allocator, start: usize, end: usize, ida_pattern: []const u8) ![]usize {
    var results: std.ArrayList(usize) = .empty;
    errdefer results.deinit(allocator);

    if (start == 0 or end <= start) return try results.toOwnedSlice(allocator);
    const pat = parseIdaPattern(ida_pattern) orelse return try results.toOwnedSlice(allocator);
    if (end - start < pat.len) return try results.toOwnedSlice(allocator);
    if (!mem_io.isReadable(start, end - start)) return try results.toOwnedSlice(allocator);

    const slice = @as([*]const u8, @ptrFromInt(start))[0 .. end - start];
    var offset: usize = 0;
    while (offset + pat.len <= slice.len) {
        const rel = scanSliceWithPattern(slice[offset..], pat) orelse break;
        const abs = start + offset + rel;
        try results.append(allocator, abs);
        offset += rel + 1;
    }
    return try results.toOwnedSlice(allocator);
}

/// 原始字节串搜索: findBytesFirst(start, end, "\x48\x8b")
pub fn findBytesFirst(start: usize, end: usize, needle: []const u8) ?usize {
    if (start == 0 or end <= start or needle.len == 0) return null;
    if (end - start < needle.len) return null;
    if (!mem_io.isReadable(start, end - start)) return null;

    const slice = @as([*]const u8, @ptrFromInt(start))[0 .. end - start];
    const rel = std.mem.indexOf(u8, slice, needle) orelse return null;
    return start + rel;
}

/// hex + mask 搜索（对标 KittyScanner::findHexFirst，如 bytes="\x48\x8b\x00", mask="xx?"）
pub fn findHexMaskFirst(start: usize, end: usize, bytes: []const u8, mask: []const u8) ?usize {
    if (start == 0 or end <= start or bytes.len == 0 or bytes.len != mask.len or bytes.len > MAX_PATTERN_LEN) return null;
    if (end - start < bytes.len) return null;
    if (!mem_io.isReadable(start, end - start)) return null;

    var pat = ParsedPattern{ .len = bytes.len };
    for (0..bytes.len) |i| {
        pat.bytes[i] = bytes[i];
        pat.mask[i] = mask[i] != '?';
    }
    const slice = @as([*]const u8, @ptrFromInt(start))[0 .. end - start];
    const rel = scanSliceWithPattern(slice, pat) orelse return null;
    return start + rel;
}

/// 搜索基础数值（例如搜索内存里的整数/指针）
pub fn findDataFirst(comptime T: type, start: usize, end: usize, val: T) ?usize {
    const bytes = std.mem.toBytes(val);
    return findBytesFirst(start, end, &bytes);
}

/// 按模块名自动遍历其所有可读映射段并查找首个匹配地址（跳过不可读保护页，不会段错误）
pub fn findInModule(mod_suffix: []const u8, ida_pattern: []const u8) ?usize {
    if (mod_suffix.len == 0) return null;
    const pat = parseIdaPattern(ida_pattern) orelse return null;

    const Ctx = struct {
        suffix: []const u8,
        pat: ParsedPattern,
        found: ?usize = null,

        fn onMap(self: *@This(), m: maps.ProcMap) bool {
            if (!m.isReadable()) return true;
            const p = m.pathname();
            if (p.len == 0 or !std.mem.endsWith(u8, p, self.suffix)) return true;
            if (m.length() < self.pat.len) return true;

            const slice = @as([*]const u8, @ptrFromInt(m.start))[0..m.length()];
            if (scanSliceWithPattern(slice, self.pat)) |rel| {
                self.found = m.start + rel;
                return false;
            }
            return true;
        }
    };

    var ctx = Ctx{ .suffix = mod_suffix, .pat = pat };
    maps.forEachMap(&ctx, Ctx.onMap);
    return ctx.found;
}

/// 按模块名遍历所有可读映射段并返回全部匹配地址
pub fn findAllInModule(allocator: std.mem.Allocator, mod_suffix: []const u8, ida_pattern: []const u8) ![]usize {
    var results: std.ArrayList(usize) = .empty;
    errdefer results.deinit(allocator);

    if (mod_suffix.len == 0) return try results.toOwnedSlice(allocator);
    const pat = parseIdaPattern(ida_pattern) orelse return try results.toOwnedSlice(allocator);

    const Ctx = struct {
        alloc: std.mem.Allocator,
        suffix: []const u8,
        pat: ParsedPattern,
        list: *std.ArrayList(usize),
        oom: bool = false,

        fn onMap(self: *@This(), m: maps.ProcMap) bool {
            if (!m.isReadable()) return true;
            const p = m.pathname();
            if (p.len == 0 or !std.mem.endsWith(u8, p, self.suffix)) return true;
            if (m.length() < self.pat.len) return true;

            const slice = @as([*]const u8, @ptrFromInt(m.start))[0..m.length()];
            var offset: usize = 0;
            while (offset + self.pat.len <= slice.len) {
                const rel = scanSliceWithPattern(slice[offset..], self.pat) orelse break;
                self.list.append(self.alloc, m.start + offset + rel) catch {
                    self.oom = true;
                    return false;
                };
                offset += rel + 1;
            }
            return true;
        }
    };

    var ctx = Ctx{
        .alloc = allocator,
        .suffix = mod_suffix,
        .pat = pat,
        .list = &results,
    };
    maps.forEachMap(&ctx, Ctx.onMap);
    if (ctx.oom) return error.OutOfMemory;
    return try results.toOwnedSlice(allocator);
}

test "memory.scanner IDA, bytes, hex-mask and data scan" {
    const data = [_]u8{ 0x10, 0x20, 0x48, 0x8b, 0x99, 0x10, 0x48, 0x8b, 0xaa, 0x10 };
    const start = @intFromPtr(&data);
    const end = start + data.len;

    try std.testing.expectEqual(@as(?usize, 2), findIdaPattern(&data, "48 8B ? 10"));
    try std.testing.expectEqual(@as(?usize, start + 2), findIdaPatternFirst(start, end, "48 8B ?? 10"));
    try std.testing.expectEqual(@as(?usize, start + 2), findHexMaskFirst(start, end, "\x48\x8b\x00\x10", "xx?x"));
    try std.testing.expectEqual(@as(?usize, start + 2), findBytesFirst(start, end, "\x48\x8b"));

    const all = try findIdaPatternAll(std.testing.allocator, start, end, "48 8B ? 10");
    defer std.testing.allocator.free(all);
    try std.testing.expectEqualSlices(usize, &[_]usize{ start + 2, start + 6 }, all);

    var nums = [_]u32{ 111, 222, 0x1337BEEF, 444 };
    const n_start = @intFromPtr(&nums);
    try std.testing.expectEqual(@as(?usize, n_start + 8), findDataFirst(u32, n_start, n_start + 16, 0x1337BEEF));
}
