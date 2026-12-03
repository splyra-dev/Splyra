const std = @import("std");

/// 基于原子变量的轻量自旋锁，适合极短临界区（如模块表写入/查询）且不依赖 Io 实例
pub const SpinLock = struct {
    state: std.atomic.Value(u8) = .init(0),

    pub fn lock(self: *SpinLock) void {
        while (self.state.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            std.atomic.spinLoopHint();
        }
    }

    pub fn unlock(self: *SpinLock) void {
        self.state.store(0, .release);
    }
};

/// 可重入锁（同一线程重入仅递增 depth，不会死锁），用于保护全局 LuaJIT 状态机
pub const RecursiveMutex = struct {
    io_threaded: std.Io.Threaded = .init_single_threaded,
    mutex: std.Io.Mutex = .init,
    owner: std.atomic.Value(usize) = .init(0),
    depth: usize = 0,

    pub fn lock(self: *RecursiveMutex) void {
        const tid: usize = @intCast(std.Thread.getCurrentId());
        if (self.owner.load(.acquire) == tid) {
            self.depth += 1;
            return;
        }
        self.mutex.lockUncancelable(self.io_threaded.io());
        self.owner.store(tid, .release);
        self.depth = 1;
    }

    pub fn unlock(self: *RecursiveMutex) void {
        self.depth -= 1;
        if (self.depth == 0) {
            self.owner.store(0, .release);
            self.mutex.unlock(self.io_threaded.io());
        }
    }

    /// 释放当前线程持有的全部可重入层并记录深度（供阻塞等待 / 原函数执行前临时放锁）
    pub fn unlockAll(self: *RecursiveMutex) usize {
        const tid: usize = @intCast(std.Thread.getCurrentId());
        if (self.owner.load(.acquire) != tid or self.depth == 0) {
            return 0;
        }
        const saved = self.depth;
        self.depth = 0;
        self.owner.store(0, .release);
        self.mutex.unlock(self.io_threaded.io());
        return saved;
    }

    /// 恢复此前通过 unlockAll() 释放的可重入锁深度
    pub fn relockAll(self: *RecursiveMutex, saved: usize) void {
        if (saved == 0) return;
        const tid: usize = @intCast(std.Thread.getCurrentId());
        self.mutex.lockUncancelable(self.io_threaded.io());
        self.owner.store(tid, .release);
        self.depth = saved;
    }
};

test "RecursiveMutex reentrant lock and unlock" {
    var m: RecursiveMutex = .{};
    m.lock();
    m.lock();
    try std.testing.expectEqual(@as(usize, 2), m.depth);
    m.unlock();
    try std.testing.expectEqual(@as(usize, 1), m.depth);
    m.unlock();
    try std.testing.expectEqual(@as(usize, 0), m.depth);
}

test "RecursiveMutex unlockAll and relockAll across threads" {
    var m: RecursiveMutex = .{};
    m.lock();
    m.lock();
    try std.testing.expectEqual(@as(usize, 2), m.depth);

    const saved = m.unlockAll();
    try std.testing.expectEqual(@as(usize, 2), saved);
    try std.testing.expectEqual(@as(usize, 0), m.depth);

    const Worker = struct {
        fn run(mtx: *RecursiveMutex) void {
            mtx.lock();
            mtx.unlock();
        }
    };
    const th = try std.Thread.spawn(.{}, Worker.run, .{&m});
    th.join();

    m.relockAll(saved);
    try std.testing.expectEqual(@as(usize, 2), m.depth);
    m.unlock();
    try std.testing.expectEqual(@as(usize, 1), m.depth);
    m.unlock();
    try std.testing.expectEqual(@as(usize, 0), m.depth);
}
