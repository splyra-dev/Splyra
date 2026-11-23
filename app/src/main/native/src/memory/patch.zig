//! 内存补丁对象（对标 KittyMemory::MemoryPatch）
const std = @import("std");
const mem_io = @import("io.zig");

pub const MAX_PATCH_SIZE: usize = 64;

/// 解析十六进制字符串（支持空格、逗号、0x 前缀、大小写，如 "20 00 80 D2 C0 03 5F D6" 或 "0x20, 0x00"）
pub fn parseHex(hex_str: []const u8, out_buf: []u8) ?usize {
    var count: usize = 0;
    var i: usize = 0;

    while (i < hex_str.len) {
        const c = hex_str[i];
        if (c == ' ' or c == '\t' or c == '\r' or c == '\n' or c == ',') {
            i += 1;
            continue;
        }
        if (c == '0' and i + 1 < hex_str.len and (hex_str[i + 1] == 'x' or hex_str[i + 1] == 'X')) {
            i += 2;
            continue;
        }
        if (i + 1 >= hex_str.len) return null; // 必须成对出现
        if (count >= out_buf.len) return null;

        out_buf[count] = std.fmt.parseInt(u8, hex_str[i .. i + 2], 16) catch return null;
        count += 1;
        i += 2;
    }

    return if (count > 0) count else null;
}

pub const MemoryPatch = struct {
    address: usize = 0,
    size: usize = 0,
    applied: bool = false,
    orig_code: [MAX_PATCH_SIZE]u8 = undefined,
    patch_code: [MAX_PATCH_SIZE]u8 = undefined,

    pub fn createWithBytes(addr: usize, bytes: []const u8) ?MemoryPatch {
        if (addr == 0 or bytes.len == 0 or bytes.len > MAX_PATCH_SIZE) return null;

        var p = MemoryPatch{
            .address = addr,
            .size = bytes.len,
        };
        if (!mem_io.readBytesSafe(addr, p.orig_code[0..bytes.len])) return null;
        @memcpy(p.patch_code[0..bytes.len], bytes);
        return p;
    }

    pub fn createWithHex(addr: usize, hex_str: []const u8) ?MemoryPatch {
        var buf: [MAX_PATCH_SIZE]u8 = undefined;
        const len = parseHex(hex_str, &buf) orelse return null;
        return createWithBytes(addr, buf[0..len]);
    }

    pub fn isValid(self: *const MemoryPatch) bool {
        return self.address != 0 and self.size > 0 and self.size <= MAX_PATCH_SIZE;
    }

    pub fn isApplied(self: *const MemoryPatch) bool {
        return self.applied;
    }

    pub fn modify(self: *MemoryPatch) bool {
        if (!self.isValid()) return false;
        if (!mem_io.writeBytes(self.address, self.patch_code[0..self.size])) return false;
        self.applied = true;
        return true;
    }

    pub fn restore(self: *MemoryPatch) bool {
        if (!self.isValid()) return false;
        if (!mem_io.writeBytes(self.address, self.orig_code[0..self.size])) return false;
        self.applied = false;
        return true;
    }
};

test "memory.patch hex parse and modify/restore" {
    var target = [_]u8{ 0x01, 0x02, 0x03, 0x04 };
    var p = MemoryPatch.createWithHex(@intFromPtr(&target), "0xAA 0xBB, ccdd").?;
    try std.testing.expect(p.isValid());
    try std.testing.expect(!p.isApplied());

    try std.testing.expect(p.modify());
    try std.testing.expect(p.isApplied());
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0xAA, 0xBB, 0xCC, 0xDD }, &target);

    try std.testing.expect(p.restore());
    try std.testing.expect(!p.isApplied());
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x01, 0x02, 0x03, 0x04 }, &target);
}
