const std = @import("std");
const memory = @import("../memory/mod.zig");

/// 扫描当前进程的可读写匿名/堆内存（BoehmGC 与 malloc 堆），按对象头 obj[0] == klass 定位活跃托管实例
/// 不依赖 Unity 主线程（可在 REPL / 后台线程安全执行），兼容所有普通 C# 类与 UnityEngine 对象
pub fn findInstancesAlloc(
    allocator: std.mem.Allocator,
    klass_addr: usize,
    limit: usize,
) ![]usize {
    const cap_limit = if (limit == 0) 64 else @min(limit, 4096);
    var results: std.ArrayList(usize) = .empty;
    errdefer results.deinit(allocator);

    if (klass_addr == 0 or !memory.io.isMapped(klass_addr, @sizeOf(usize))) {
        return results.toOwnedSlice(allocator);
    }

    const Ctx = struct {
        alloc: std.mem.Allocator,
        klass: usize,
        limit: usize,
        out: *std.ArrayList(usize),
    };
    var ctx = Ctx{
        .alloc = allocator,
        .klass = klass_addr,
        .limit = cap_limit,
        .out = &results,
    };

    const ptr_size = @sizeOf(usize);
    const hdr_size = ptr_size * 2;

    memory.maps.forEachMap(&ctx, struct {
        fn cb(c: *Ctx, m: memory.maps.ProcMap) bool {
            if (c.out.items.len >= c.limit) return false;
            if (!m.isReadable() or !m.isWritable() or m.isExecutable()) return true;
            if (m.length() < hdr_size) return true;

            const path = m.pathname();
            const is_heap = path.len == 0 or
                std.mem.startsWith(u8, path, "[anon:") or
                std.mem.eql(u8, path, "[heap]");
            if (!is_heap) return true;
            // 跳过线程栈及巨大保护区（大于 512MB 的单块保留映射通常含大量未提交页）
            if (std.mem.startsWith(u8, path, "[stack") or m.length() > 512 * 1024 * 1024) return true;

            const needle = std.mem.asBytes(&c.klass);
            var cursor = m.start;
            while (cursor + hdr_size <= m.end and c.out.items.len < c.limit) {
                const hit = memory.scanner.findBytesFirst(cursor, m.end - ptr_size, needle) orelse break;
                if ((hit & (ptr_size - 1)) == 0 and hit != c.klass) {
                    const monitor = memory.io.readVal(usize, hit + ptr_size) orelse 0;
                    const monitor_ok = monitor == 0 or
                        (monitor >= 0x10000 and (monitor & (ptr_size - 1)) == 0 and memory.io.isMapped(monitor, ptr_size));
                    if (monitor_ok) {
                        c.out.append(c.alloc, hit) catch return false;
                    }
                }
                cursor = hit + ptr_size;
            }
            return c.out.items.len < c.limit;
        }
    }.cb);

    return results.toOwnedSlice(allocator);
}
