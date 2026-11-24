const std = @import("std");
const bionic = @import("../head/bionic.zig");
const memory = @import("../memory/mod.zig");

pub const METADATA_MAGIC: u32 = 0xFAB11BAF;
const MAGIC_BYTES = [_]u8{ 0xAF, 0x1B, 0xB1, 0xFA };

pub const MetadataInfo = struct {
    addr: usize = 0,
    size: usize = 0,
    version: u32 = 0,
    path_hint_buf: [128]u8 = undefined,
    path_hint_len: usize = 0,

    pub fn pathHint(self: *const MetadataInfo) []const u8 {
        return self.path_hint_buf[0..self.path_hint_len];
    }
};

fn validateMetadataHeader(addr: usize, region_end: usize) ?struct { size: usize, version: u32 } {
    if (addr >= region_end) return null;
    const remaining = region_end - addr;
    if (remaining < 0x120 or (addr & 3) != 0) return null;
    if (!memory.io.isMapped(addr, 0x120)) return null;

    const magic = memory.io.readVal(u32, addr) orelse return null;
    if (magic != METADATA_MAGIC) return null;

    const ver = memory.io.readVal(u32, addr + 4) orelse return null;
    if (ver < 16 or ver > 45) return null;

    // Il2CppGlobalMetadataHeader 从 offset 8 起全为 (offset: u32, size: u32) 成对表项
    var min_first_off: usize = @min(remaining, 0x200);
    var max_end: usize = 0;
    var valid_pairs: usize = 0;

    var cursor: usize = 8;
    while (cursor + 8 <= min_first_off) : (cursor += 8) {
        const off: usize = memory.io.readVal(u32, addr + cursor) orelse break;
        const sz: usize = memory.io.readVal(u32, addr + cursor + 4) orelse break;
        if (off == 0 and sz == 0) continue;
        if (off < 0x60 or (off & 3) != 0) return null;
        if (off > remaining or sz > remaining - off) return null;

        if (off < min_first_off) min_first_off = off;
        const end_off = off + sz;
        if (end_off > max_end) max_end = end_off;
        if (sz > 0) valid_pairs += 1;
    }

    if (valid_pairs < 3 or max_end < 0x100) return null;
    return .{ .size = max_end, .version = ver };
}

fn fillHint(info: *MetadataInfo, path: []const u8) void {
    const n = @min(path.len, info.path_hint_buf.len);
    @memcpy(info.path_hint_buf[0..n], path[0..n]);
    info.path_hint_len = n;
}

/// 在当前进程可读非执行内存映射中定位解密后的 global-metadata.dat
pub fn findMetadata() ?MetadataInfo {
    const Ctx = struct {
        best: ?MetadataInfo = null,
        best_score: u8 = 0, // 2=匿名/堆解密副本, 1=普通文件映射
    };
    var ctx = Ctx{};

    const isSkippable = struct {
        fn check(m: memory.maps.ProcMap) bool {
            if (!m.isReadable() or m.isExecutable()) return true;
            if (m.length() < 0x120 or m.length() > 512 * 1024 * 1024) return true;
            const path = m.pathname();
            if (std.mem.startsWith(u8, path, "/dev/") or std.mem.startsWith(u8, path, "[stack")) return true;
            if (std.mem.eql(u8, path, "[vdso]") or std.mem.eql(u8, path, "[vvar]") or std.mem.eql(u8, path, "[vsyscall]")) return true;
            if (std.mem.indexOf(u8, path, "libsplyra.so") != null) return true;

            const is_anon = path.len == 0 or
                std.mem.startsWith(u8, path, "[anon:") or
                std.mem.eql(u8, path, "[heap]");
            const is_meta_file = std.mem.indexOf(u8, path, "metadata") != null or
                std.mem.endsWith(u8, path, ".dat");
            return !(is_anon or is_meta_file);
        }
    }.check;

    // Pass 1: 优先检查各段起始地址（mmap / 独立堆分配通常页对齐，几乎零耗时）
    memory.maps.forEachMap(&ctx, struct {
        fn cb(c: *Ctx, m: memory.maps.ProcMap) bool {
            if (isSkippable(m)) return true;
            if (validateMetadataHeader(m.start, m.end)) |res| {
                const path = m.pathname();
                const is_anon = path.len == 0 or std.mem.startsWith(u8, path, "[anon:") or std.mem.eql(u8, path, "[heap]");
                const score: u8 = if (is_anon) 2 else 1;
                if (score > c.best_score) {
                    var info = MetadataInfo{ .addr = m.start, .size = res.size, .version = res.version };
                    fillHint(&info, path);
                    c.best = info;
                    c.best_score = score;
                    if (score == 2) return false;
                }
            }
            return true;
        }
    }.cb);

    if (ctx.best != null and ctx.best_score == 2) return ctx.best;

    // Pass 2: 若游戏将解密后 metadata 放在大块 malloc / 自定义池内部偏移处，段内扫描魔数
    memory.maps.forEachMap(&ctx, struct {
        fn cb(c: *Ctx, m: memory.maps.ProcMap) bool {
            if (isSkippable(m)) return true;
            const path = m.pathname();
            const is_anon = path.len == 0 or std.mem.startsWith(u8, path, "[anon:") or std.mem.eql(u8, path, "[heap]");
            if (!is_anon and c.best != null) return true;

            var search_from = m.start;
            while (search_from + 0x120 <= m.end) {
                const hit = memory.scanner.findBytesFirst(search_from, m.end, &MAGIC_BYTES) orelse break;
                if (validateMetadataHeader(hit, m.end)) |res| {
                    var info = MetadataInfo{ .addr = hit, .size = res.size, .version = res.version };
                    fillHint(&info, path);
                    c.best = info;
                    return false;
                }
                search_from = hit + 4;
            }
            return true;
        }
    }.cb);

    return ctx.best;
}

pub fn writeBytesToFile(out_path: []const u8, addr: usize, size: usize) bool {
    if (out_path.len == 0 or out_path.len >= 512 or size == 0) return false;
    var path_buf: [512]u8 = undefined;
    @memcpy(path_buf[0..out_path.len], out_path);
    path_buf[out_path.len] = 0;

    const fd = bionic.open(
        @ptrCast(&path_buf),
        bionic.O_WRONLY | bionic.O_CREAT | bionic.O_TRUNC,
        @as(c_uint, 0o644),
    );
    if (fd < 0) return false;
    defer _ = bionic.close(fd);

    var chunk: [16384]u8 = undefined;
    var offset: usize = 0;
    while (offset < size) {
        const to_copy = @min(chunk.len, size - offset);
        if (!memory.io.readBytesSafe(addr + offset, chunk[0..to_copy])) {
            return false;
        }
        var written: usize = 0;
        while (written < to_copy) {
            const w = bionic.write(fd, @ptrCast(&chunk[written]), to_copy - written);
            if (w <= 0) return false;
            written += @intCast(w);
        }
        offset += to_copy;
    }
    return true;
}

pub fn dumpMetadataToFile(out_path: []const u8) ?MetadataInfo {
    const info = findMetadata() orelse return null;
    if (!writeBytesToFile(out_path, info.addr, info.size)) return null;
    return info;
}
