//! 纯 Zig DEFLATE / Zlib / Gzip 编解码辅助层（基于 std.compress.flate，零 C 依赖）
const std = @import("std");
const flate = std.compress.flate;

pub const DEFAULT_MAX_DECOMPRESS_BYTES: usize = 64 * 1024 * 1024;

pub const CodecError = error{
    DecompressedTooLarge,
    DecompressFailed,
    CompressFailed,
    OutOfMemory,
};

pub fn flateLevelOpts(level: i64) flate.Compress.Options {
    return switch (level) {
        1 => .level_1,
        2 => .level_2,
        3 => .level_3,
        4 => .level_4,
        5 => .level_5,
        6 => .level_6,
        7 => .level_7,
        8 => .level_8,
        9 => .level_9,
        else => .default,
    };
}

/// 压缩数据到指定容器（.gzip / .zlib / .raw）
pub fn compressFlateAlloc(
    alloc: std.mem.Allocator,
    data: []const u8,
    container: flate.Container,
    level: i64,
) ![]u8 {
    const window_buf = try alloc.alloc(u8, flate.max_window_len);
    defer alloc.free(window_buf);

    var aw: std.Io.Writer.Allocating = try .initCapacity(alloc, @max(@as(usize, 4096), data.len / 2 + 64));
    errdefer aw.deinit();

    var comp = try flate.Compress.init(&aw.writer, window_buf, container, flateLevelOpts(level));
    try comp.writer.writeAll(data);
    try comp.finish();

    return try aw.toOwnedSlice();
}

/// 从指定容器解压数据（带解压上限防护）
pub fn decompressFlateAlloc(
    alloc: std.mem.Allocator,
    data: []const u8,
    container: flate.Container,
    max_bytes: usize,
) ![]u8 {
    const window_buf = try alloc.alloc(u8, flate.max_window_len);
    defer alloc.free(window_buf);

    var in_reader: std.Io.Reader = .fixed(data);
    var aw: std.Io.Writer.Allocating = .init(alloc);
    errdefer aw.deinit();

    var dec: flate.Decompress = .init(&in_reader, container, window_buf);
    while (true) {
        _ = dec.reader.stream(&aw.writer, .limited(65536)) catch |err| switch (err) {
            error.EndOfStream => break,
            else => {
                if (dec.err) |d_err| return d_err;
                return err;
            },
        };
        if (aw.written().len > max_bytes) {
            return error.DecompressedTooLarge;
        }
    }
    if (dec.err) |d_err| return d_err;
    if (aw.written().len > max_bytes) {
        return error.DecompressedTooLarge;
    }

    return try aw.toOwnedSlice();
}

/// inflate 自动探测：优先尝试 zlib (RFC 1950)，失败后自动回退 raw deflate (RFC 1951)
pub fn inflateAutoAlloc(alloc: std.mem.Allocator, data: []const u8, max_bytes: usize) ![]u8 {
    return decompressFlateAlloc(alloc, data, .zlib, max_bytes) catch |err| switch (err) {
        error.DecompressedTooLarge, error.OutOfMemory => return err,
        else => return decompressFlateAlloc(alloc, data, .raw, max_bytes),
    };
}

test "flate gzip / gunzip roundtrip and malformed input" {
    const alloc = std.testing.allocator;
    const unit = "Splyra phase3 gzip payload! ";
    var sample_buf: [unit.len * 32]u8 = undefined;
    for (0..32) |i| {
        @memcpy(sample_buf[i * unit.len ..][0..unit.len], unit);
    }
    const sample: []const u8 = &sample_buf;

    const gz = try compressFlateAlloc(alloc, sample, .gzip, 6);
    defer alloc.free(gz);
    try std.testing.expect(gz.len >= 18);
    try std.testing.expectEqual(@as(u8, 0x1f), gz[0]);
    try std.testing.expectEqual(@as(u8, 0x8b), gz[1]);

    const plain = try decompressFlateAlloc(alloc, gz, .gzip, DEFAULT_MAX_DECOMPRESS_BYTES);
    defer alloc.free(plain);
    try std.testing.expectEqualStrings(sample, plain);

    // empty input roundtrip
    const gz_empty = try compressFlateAlloc(alloc, "", .gzip, 1);
    defer alloc.free(gz_empty);
    const plain_empty = try decompressFlateAlloc(alloc, gz_empty, .gzip, DEFAULT_MAX_DECOMPRESS_BYTES);
    defer alloc.free(plain_empty);
    try std.testing.expectEqual(@as(usize, 0), plain_empty.len);

    // truncated & bad gzip magic
    try std.testing.expectError(error.EndOfStream, decompressFlateAlloc(alloc, "short", .gzip, 1024));
    try std.testing.expectError(error.BadGzipHeader, decompressFlateAlloc(alloc, "not a valid gzip header!!", .gzip, 1024));
}

test "flate deflate / inflate zlib, raw, auto-fallback, and zip-bomb cap" {
    const alloc = std.testing.allocator;
    const unit = "inflate-auto-fallback-test-string-";
    var sample_buf: [unit.len * 20]u8 = undefined;
    for (0..20) |i| {
        @memcpy(sample_buf[i * unit.len ..][0..unit.len], unit);
    }
    const sample: []const u8 = &sample_buf;

    // zlib mode
    const z = try compressFlateAlloc(alloc, sample, .zlib, 9);
    defer alloc.free(z);
    const out_z = try inflateAutoAlloc(alloc, z, DEFAULT_MAX_DECOMPRESS_BYTES);
    defer alloc.free(out_z);
    try std.testing.expectEqualStrings(sample, out_z);

    // raw mode + auto fallback
    const r = try compressFlateAlloc(alloc, sample, .raw, 3);
    defer alloc.free(r);
    const out_r = try inflateAutoAlloc(alloc, r, DEFAULT_MAX_DECOMPRESS_BYTES);
    defer alloc.free(out_r);
    try std.testing.expectEqualStrings(sample, out_r);

    // decompressed size guard
    try std.testing.expectError(error.DecompressedTooLarge, decompressFlateAlloc(alloc, z, .zlib, 64));
}
