//! 纯 Zig 无 Schema Protobuf Wire Format 解析与判定核心
const std = @import("std");

pub const MAX_FIELD_NUMBER: u64 = 536_870_911; // (1 << 29) - 1
pub const WIRE_VARINT: u3 = 0;
pub const WIRE_FIXED64: u3 = 1;
pub const WIRE_BYTES: u3 = 2;
pub const WIRE_FIXED32: u3 = 5;

pub const WireError = error{
    EmptyInput,
    TruncatedVarint,
    VarintOverflow,
    InvalidFieldNumber,
    UnsupportedWireType,
    TruncatedPayload,
    OutOfMemory,
};

pub fn readVarint(bytes: []const u8, pos: *usize) WireError!u64 {
    var result: u64 = 0;
    var shift: u6 = 0;
    var count: usize = 0;
    while (pos.* < bytes.len) {
        const b = bytes[pos.*];
        pos.* += 1;
        count += 1;
        if (count == 10 and b > 0x01) {
            return error.VarintOverflow;
        }
        result |= @as(u64, b & 0x7f) << shift;
        if ((b & 0x80) == 0) return result;
        if (shift >= 57 and count >= 10) return error.VarintOverflow;
        shift = if (shift <= 56) shift + 7 else 63;
    }
    return error.TruncatedVarint;
}

pub fn zigzagDecode64(v: u64) i64 {
    return @bitCast((v >> 1) ^ -%(v & 1));
}

pub fn isLikelyUtf8Text(slice: []const u8) bool {
    if (slice.len == 0) return false;
    if (!std.unicode.utf8ValidateSlice(slice)) return false;
    for (slice) |b| {
        if (b < 0x20) {
            if (b != '\t' and b != '\n' and b != '\r') return false;
        } else if (b == 0x7f) {
            return false;
        }
    }
    return true;
}

pub fn isStrictProtobuf(bytes: []const u8, depth: usize, max_depth: usize) bool {
    if (bytes.len < 2 or depth > max_depth) return false;
    var pos: usize = 0;
    var fields: usize = 0;
    while (pos < bytes.len) {
        const tag = readVarint(bytes, &pos) catch return false;
        const wire: u3 = @truncate(tag & 0x07);
        const field_num = tag >> 3;
        if (field_num == 0 or field_num > MAX_FIELD_NUMBER) return false;
        switch (wire) {
            WIRE_VARINT => {
                _ = readVarint(bytes, &pos) catch return false;
            },
            WIRE_FIXED64 => {
                if (bytes.len - pos < 8) return false;
                pos += 8;
            },
            WIRE_BYTES => {
                const len_u64 = readVarint(bytes, &pos) catch return false;
                if (len_u64 > bytes.len - pos) return false;
                const len: usize = @intCast(len_u64);
                pos += len;
            },
            WIRE_FIXED32 => {
                if (bytes.len - pos < 4) return false;
                pos += 4;
            },
            else => return false,
        }
        fields += 1;
    }
    return pos == bytes.len and fields >= 1;
}

pub fn isProtobufHeuristic(bytes: []const u8) bool {
    if (bytes.len < 2) return false;
    if (isLikelyUtf8Text(bytes)) return false;
    return isStrictProtobuf(bytes, 0, 4);
}

pub fn appendHex(writer: anytype, slice: []const u8) !void {
    const HEX = "0123456789abcdef";
    for (slice) |b| {
        try writer.writeByte(HEX[b >> 4]);
        try writer.writeByte(HEX[b & 0x0f]);
    }
}

pub fn formatRawAlloc(
    alloc: std.mem.Allocator,
    bytes: []const u8,
    recursive: bool,
    max_depth: usize,
) ![]u8 {
    var aw: std.Io.Writer.Allocating = .init(alloc);
    errdefer aw.deinit();
    try formatIntoWriter(&aw.writer, bytes, 0, recursive, max_depth);
    return try aw.toOwnedSlice();
}

fn writeIndent(w: anytype, depth: usize) !void {
    for (0..depth) |_| {
        try w.writeAll("  ");
    }
}

fn formatIntoWriter(
    w: anytype,
    bytes: []const u8,
    depth: usize,
    recursive: bool,
    max_depth: usize,
) anyerror!void {
    if (bytes.len == 0) return error.EmptyInput;
    var pos: usize = 0;
    while (pos < bytes.len) {
        const tag = try readVarint(bytes, &pos);
        const wire: u3 = @truncate(tag & 0x07);
        const field_num = tag >> 3;
        if (field_num == 0 or field_num > MAX_FIELD_NUMBER) return error.InvalidFieldNumber;

        switch (wire) {
            WIRE_VARINT => {
                const v = try readVarint(bytes, &pos);
                const sv = zigzagDecode64(v);
                try writeIndent(w, depth);
                if (sv != @as(i64, @bitCast(v)) and v <= @as(u64, std.math.maxInt(i64))) {
                    try w.print("{d}: {d} (sint={d}, hex=0x{x})\n", .{ field_num, v, sv, v });
                } else {
                    try w.print("{d}: {d} (hex=0x{x})\n", .{ field_num, v, v });
                }
            },
            WIRE_FIXED64 => {
                if (bytes.len - pos < 8) return error.TruncatedPayload;
                const u = std.mem.readInt(u64, bytes[pos..][0..8], .little);
                const f: f64 = @bitCast(u);
                pos += 8;
                try writeIndent(w, depth);
                try w.print("{d}: 0x{x:0>16} (f64={d})\n", .{ field_num, u, f });
            },
            WIRE_BYTES => {
                const len_u64 = try readVarint(bytes, &pos);
                if (len_u64 > bytes.len - pos) return error.TruncatedPayload;
                const len: usize = @intCast(len_u64);
                const sub = bytes[pos..][0..len];
                pos += len;

                if (isLikelyUtf8Text(sub)) {
                    try writeIndent(w, depth);
                    try w.print("{d}: \"", .{field_num});
                    for (sub) |c| {
                        switch (c) {
                            '"' => try w.writeAll("\\\""),
                            '\\' => try w.writeAll("\\\\"),
                            '\n' => try w.writeAll("\\n"),
                            '\r' => try w.writeAll("\\r"),
                            '\t' => try w.writeAll("\\t"),
                            else => try w.writeByte(c),
                        }
                    }
                    try w.writeAll("\"\n");
                } else if (recursive and depth < max_depth and isStrictProtobuf(sub, depth + 1, max_depth)) {
                    try writeIndent(w, depth);
                    try w.print("{d} {{\n", .{field_num});
                    try formatIntoWriter(w, sub, depth + 1, recursive, max_depth);
                    try writeIndent(w, depth);
                    try w.writeAll("}\n");
                } else {
                    const preview_len = @min(sub.len, 64);
                    try writeIndent(w, depth);
                    try w.print("{d}: <bytes len={d} hex=", .{ field_num, sub.len });
                    try appendHex(w, sub[0..preview_len]);
                    if (sub.len > preview_len) try w.writeAll("...");
                    try w.writeAll(">\n");
                }
            },
            WIRE_FIXED32 => {
                if (bytes.len - pos < 4) return error.TruncatedPayload;
                const u = std.mem.readInt(u32, bytes[pos..][0..4], .little);
                const f: f32 = @bitCast(u);
                pos += 4;
                try writeIndent(w, depth);
                try w.print("{d}: 0x{x:0>8} (u32={d}, f32={d})\n", .{ field_num, u, u, f });
            },
            else => return error.UnsupportedWireType,
        }
    }
}

test "protobuf varint, zigzag, strict validation, and nested formatting" {
    const alloc = std.testing.allocator;

    // 1: varint 150 (08 96 01)
    // 2: string "hello" (12 05 68 65 6c 6c 6f)
    // 3: nested { 1: fixed32 0x3f800000 (1.0f) } (1a 05 0d 00 00 80 3f)
    // 4: fixed64 0x4000000000000000 (2.0) (21 00 00 00 00 00 00 00 40)
    const msg = [_]u8{
        0x08, 0x96, 0x01,
        0x12, 0x05, 'h',
        'e',  'l',  'l',
        'o',  0x1a, 0x05,
        0x0d, 0x00, 0x00,
        0x80, 0x3f, 0x21,
        0x00, 0x00, 0x00,
        0x00, 0x00, 0x00,
        0x00, 0x40,
    };

    try std.testing.expect(isProtobufHeuristic(&msg));
    try std.testing.expect(!isProtobufHeuristic("plain ASCII string 123"));

    try std.testing.expectEqual(@as(i64, 0), zigzagDecode64(0));
    try std.testing.expectEqual(@as(i64, -1), zigzagDecode64(1));
    try std.testing.expectEqual(@as(i64, 1), zigzagDecode64(2));
    try std.testing.expectEqual(@as(i64, -2), zigzagDecode64(3));

    const formatted = try formatRawAlloc(alloc, &msg, true, 8);
    defer alloc.free(formatted);
    try std.testing.expect(std.mem.indexOf(u8, formatted, "1: 150") != null);
    try std.testing.expect(std.mem.indexOf(u8, formatted, "2: \"hello\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, formatted, "3 {\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, formatted, "f32=1") != null);
    try std.testing.expect(std.mem.indexOf(u8, formatted, "f64=2") != null);

    // Truncated payload should fail
    try std.testing.expectError(error.TruncatedPayload, formatRawAlloc(alloc, &[_]u8{ 0x12, 0x05, 'a', 'b' }, true, 8));
    // Unsupported wire type 3
    try std.testing.expect(!isStrictProtobuf(&[_]u8{ 0x0b, 0x01 }, 0, 4));
}
