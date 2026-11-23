//! 底层内存页权限、缓存刷新与安全读写封装（对标 KittyMemory::memRead / memWrite / memProtect）
const std = @import("std");
const builtin = @import("builtin");
const bionic = @import("../head/bionic.zig");
const maps = @import("maps.zig");

pub const PROT_NONE: c_int = 0x0;
pub const PROT_READ: c_int = maps.PROT_READ;
pub const PROT_WRITE: c_int = maps.PROT_WRITE;
pub const PROT_EXEC: c_int = maps.PROT_EXEC;

pub fn pageSize() usize {
    return std.heap.pageSize();
}

pub fn pageAlignDown(addr: usize, page_size: usize) usize {
    return addr & ~(page_size - 1);
}

/// 跨架构指令缓存刷新：修改 ARM/ARM64 可执行代码页后必须调用，避免 CPU 执行到旧指令缓存
pub fn clearCache(beg: usize, end: usize) void {
    if (beg >= end) return;
    switch (builtin.cpu.arch) {
        .aarch64, .aarch64_be => {
            const ctr = asm ("mrs %[ret], ctr_el0"
                : [ret] "=r" (-> usize),
            );
            const dmin_shift: u6 = @truncate(ctr >> 16);
            const imin_shift: u6 = @truncate(ctr);
            const dline: usize = @as(usize, 4) << @as(u5, @truncate(dmin_shift & 0xf));
            const iline: usize = @as(usize, 4) << @as(u5, @truncate(imin_shift & 0xf));

            var addr = beg & ~(dline - 1);
            while (addr < end) : (addr += dline) {
                asm volatile ("dc cvau, %[a]"
                    :
                    : [a] "r" (addr),
                    : .{ .memory = true });
            }
            asm volatile ("dsb ish" ::: .{ .memory = true });

            addr = beg & ~(iline - 1);
            while (addr < end) : (addr += iline) {
                asm volatile ("ic ivau, %[a]"
                    :
                    : [a] "r" (addr),
                    : .{ .memory = true });
            }
            asm volatile ("dsb ish\n isb" ::: .{ .memory = true });
        },
        .arm, .armeb, .thumb, .thumbeb => {
            _ = asm volatile (
                \\ push {r7}
                \\ mov r7, %[nr]
                \\ svc #0
                \\ pop {r7}
                :
                : [r0] "{r0}" (beg),
                  [r1] "{r1}" (end),
                  [r2] "{r2}" (@as(usize, 0)),
                  [nr] "r" (@as(usize, 0xf0002)),
                : .{ .memory = true }
            );
        },
        else => {},
    }
}

/// 修改指定内存区间所在页的保护权限（自动按页对齐）
pub fn protect(addr: usize, len: usize, prot: c_int) bool {
    if (addr == 0 or len == 0) return false;
    const end_addr = std.math.add(usize, addr, len) catch return false;
    const ps = pageSize();
    const page_start = pageAlignDown(addr, ps);
    if (page_start == 0) return false;
    const page_end = std.mem.alignForward(usize, end_addr, ps);
    return bionic.mprotect(@ptrFromInt(page_start), page_end - page_start, prot) == 0;
}

/// 检查目标地址区间是否已在进程中映射（利用 msync 检测未映射页而不触发 SIGSEGV）
pub fn isMapped(addr: usize, len: usize) bool {
    if (addr == 0 or len == 0) return false;
    const end_addr = std.math.add(usize, addr, len) catch return false;
    const ps = pageSize();
    const page_start = pageAlignDown(addr, ps);
    if (page_start == 0) return false;
    const page_end = std.mem.alignForward(usize, end_addr, ps);
    return bionic.msync(@ptrFromInt(page_start), page_end - page_start, bionic.MS_ASYNC) == 0;
}

/// 校验目标区间不仅已映射，而且拥有可读权限
pub fn isReadable(addr: usize, len: usize) bool {
    if (!isMapped(addr, len)) return false;
    var cursor = addr;
    const end_addr = addr + len;
    while (cursor < end_addr) {
        const m = maps.findMapByAddress(cursor) orelse return false;
        if (!m.isReadable()) return false;
        cursor = m.end;
    }
    return true;
}

/// 直接读取（调用方需确保地址合法，适合已知模块内部高速读）
pub fn readBytes(addr: usize, buf: []u8) bool {
    if (addr == 0 or buf.len == 0) return false;
    const src: [*]const u8 = @ptrFromInt(addr);
    @memcpy(buf, src[0..buf.len]);
    return true;
}

/// 安全读取（先校验映射与可读权限，适合 CLI/REPL 交互输入任意地址）
pub fn readBytesSafe(addr: usize, buf: []u8) bool {
    if (!isReadable(addr, buf.len)) return false;
    return readBytes(addr, buf);
}

/// 安全读取基础标量类型（u8/u16/u32/u64/i32/i64/f32/f64/usize 等）
pub fn readVal(comptime T: type, addr: usize) ?T {
    var bytes: [@sizeOf(T)]u8 = undefined;
    if (!readBytesSafe(addr, &bytes)) return null;
    return std.mem.bytesToValue(T, &bytes);
}

/// 安全读取 C 风格以 '\0' 结尾的字符串（逐字节检查所在页可读边界，避免跨页触发段错误）
pub fn readCString(addr: usize, out_buf: []u8) ?[]const u8 {
    if (addr == 0 or out_buf.len == 0) return null;
    var cur_map = maps.findMapByAddress(addr) orelse return null;
    if (!cur_map.isReadable()) return null;

    var i: usize = 0;
    while (i < out_buf.len) : (i += 1) {
        const p = addr + i;
        if (p >= cur_map.end) {
            cur_map = maps.findMapByAddress(p) orelse break;
            if (!cur_map.isReadable()) break;
        }
        const b = @as(*const u8, @ptrFromInt(p)).*;
        if (b == 0) break;
        out_buf[i] = b;
    }
    return out_buf[0..i];
}

/// 高速读取 C 字符串（仅在首字节与跨页边界处用 msync 校验映射，不扫 /proc/self/maps，适合高频 Hook）
pub fn readCStringFast(addr: usize, out_buf: []u8) ?[]const u8 {
    const ps = pageSize();
    if (addr < ps or out_buf.len == 0) return null;
    if (!isMapped(addr, 1)) return null;

    var i: usize = 0;
    while (i < out_buf.len) : (i += 1) {
        const p = addr + i;
        if (i > 0 and (p & (ps - 1)) == 0) {
            if (!isMapped(p, 1)) break;
        }
        const b = @as(*const u8, @ptrFromInt(p)).*;
        if (b == 0) break;
        out_buf[i] = b;
    }
    return out_buf[0..i];
}

/// 写任意内存（先记录原权限 -> 加写权限 -> 写入 -> 若原本可执行则刷 I-Cache -> 恢复原权限）
pub fn writeBytes(addr: usize, data: []const u8) bool {
    if (addr == 0 or data.len == 0) return false;
    if (!isMapped(addr, data.len)) return false;

    var orig_prot: c_int = PROT_READ | PROT_EXEC;
    var need_icache_flush = true;
    if (maps.findMapByAddress(addr)) |m| {
        orig_prot = m.toProt();
        need_icache_flush = m.isExecutable();
    }

    const need_protect = (orig_prot & PROT_WRITE) == 0;
    if (need_protect) {
        if (!protect(addr, data.len, orig_prot | PROT_READ | PROT_WRITE)) return false;
    }

    const dst: [*]u8 = @ptrFromInt(addr);
    @memcpy(dst[0..data.len], data);

    if (need_icache_flush) {
        clearCache(addr, addr + data.len);
    }
    if (need_protect) {
        _ = protect(addr, data.len, orig_prot);
    }
    return true;
}

pub fn writeVal(comptime T: type, addr: usize, val: T) bool {
    const bytes = std.mem.toBytes(val);
    return writeBytes(addr, &bytes);
}

test "memory.io safe read/write/protect" {
    try std.testing.expectEqual(@as(usize, 0x1000), pageAlignDown(0x1234, 0x1000));
    try std.testing.expect(!isReadable(0x1000, 4));
    try std.testing.expectEqual(@as(?u32, null), readVal(u32, 0x1000));

    var x: u32 = 0x11223344;
    const addr = @intFromPtr(&x);
    try std.testing.expectEqual(@as(?u32, 0x11223344), readVal(u32, addr));
    try std.testing.expect(writeVal(u32, addr, 0xAABBCCDD));
    try std.testing.expectEqual(@as(u32, 0xAABBCCDD), x);

    const s: [*:0]const u8 = "Splyra!";
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("Splyra!", readCString(@intFromPtr(s), &buf).?);
}
