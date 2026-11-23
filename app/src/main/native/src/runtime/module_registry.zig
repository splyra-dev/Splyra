const std = @import("std");
const sync = @import("../core/sync.zig");

pub const LoadedModule = struct {
    path_buf: [256]u8 = undefined,
    path_len: usize = 0,
    handle: ?*anyopaque = null,
};

var g_modules: [256]?LoadedModule = @splat(null);
var g_module_count: usize = 0;
var g_lock: sync.SpinLock = .{};

/// 在 on_library_loaded 中记录所有加载过的 .so 及其命名空间句柄（线程安全、复制路径避免悬空指针）
pub fn recordLoadedModule(path: []const u8, handle: ?*anyopaque) void {
    if (path.len == 0 or handle == null) return;

    g_lock.lock();
    defer g_lock.unlock();

    if (g_module_count >= g_modules.len) return;

    var item = LoadedModule{ .handle = handle };
    const copy_len = @min(path.len, item.path_buf.len);
    const start = path.len - copy_len; // 路径超长时保留末尾（含 .so 文件名）以支持后缀匹配
    @memcpy(item.path_buf[0..copy_len], path[start..]);
    item.path_len = copy_len;

    g_modules[g_module_count] = item;
    g_module_count += 1;
}

/// 按后缀匹配查找已缓存的模块完整条目（含复制后的路径与 handle）
pub fn findCached(name: []const u8) ?LoadedModule {
    if (name.len == 0) return null;

    g_lock.lock();
    defer g_lock.unlock();

    for (0..g_module_count) |i| {
        const lm = g_modules[i] orelse continue;
        const saved_path = lm.path_buf[0..lm.path_len];
        if (std.mem.endsWith(u8, saved_path, name)) {
            return lm;
        }
    }
    return null;
}

/// 按后缀匹配查找已缓存的 .so handle（解决 isolated namespace 下 dlopen 找不到目标 App 私有库的问题）
pub fn findCachedHandle(name: []const u8) ?*anyopaque {
    const lm = findCached(name) orelse return null;
    return lm.handle;
}

test "module_registry record and suffix lookup" {
    var dummy: u8 = 1;
    recordLoadedModule("/data/app/~~abc/com.ad2001.a0x9/lib/arm64/liba0x9.so", &dummy);
    try std.testing.expectEqual(@as(?*anyopaque, &dummy), findCachedHandle("liba0x9.so"));
    try std.testing.expectEqual(@as(?*anyopaque, null), findCachedHandle(""));
    try std.testing.expectEqual(@as(?*anyopaque, null), findCachedHandle("not_exist.so"));
}
