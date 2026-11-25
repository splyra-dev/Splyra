const std = @import("std");
const bionic = @import("../head/bionic.zig");
const log = @import("../libs/log.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
const eval = @import("eval.zig");

const TAG: [*:0]const u8 = "Splyra";

/// 默认全局兼容抽象命名空间 Unix Socket（仅主进程尝试，防与其它 App 互抢或被抓端口）
pub const ABSTRACT_SOCK_NAME = "splyra_repl";
/// 按进程名隔离的抽象命名空间 Unix Socket 前缀：@splyra_ipc_<processName>
/// 彻底关闭 TCP 27042 监听，避免 libanogs/ACE 等扫 27042 Frida 默认端口导致闪退
pub const ABSTRACT_SOCK_PREFIX = "splyra_ipc_";
/// 单次最大允许接收 2MB Lua 脚本
const MAX_REQ_BYTES: usize = 2 * 1024 * 1024;

var g_started = std.atomic.Value(bool).init(false);
var g_proc_buf: [92]u8 = @splat(0);
var g_proc_len: usize = 0;

pub fn setProcessName(proc: []const u8) void {
    const n = @min(proc.len, g_proc_buf.len - 1);
    if (n > 0) @memcpy(g_proc_buf[0..n], proc[0..n]);
    g_proc_buf[n] = 0;
    g_proc_len = n;
}

/// 启动后台 REPL 监听线程（幂等，重复调用安全）
/// 注：通过 Bionic libc.so 的 pthread_create 创建线程，避免 Zig std.Thread.spawn 在无 link_libc 的 .so 中触发 area_desc UB。
pub fn start() void {
    if (g_started.swap(true, .acq_rel)) return;

    const proc = g_proc_buf[0..g_proc_len];

    // 线程 A：按包名/进程名隔离的抽象域 Unix Socket（@splyra_ipc_<proc>）
    if (proc.len > 0) {
        var ipc_tid: usize = 0;
        const ipc_rc = bionic.pthread_create(&ipc_tid, null, perProcessUnixThread, null);
        if (ipc_rc == 0) {
            _ = bionic.pthread_detach(ipc_tid);
        } else {
            log.e(TAG, "Failed to spawn per-process Unix REPL thread: errno={d}", .{ipc_rc});
        }
    }

    // 线程 B：仅主进程尝试绑定兼容全局名 @splyra_repl；子进程不抢占，且失败静默忽略
    if (std.mem.indexOfScalar(u8, proc, ':') == null) {
        var unix_tid: usize = 0;
        if (bionic.pthread_create(&unix_tid, null, legacyUnixThread, null) == 0) {
            _ = bionic.pthread_detach(unix_tid);
        }
    }
}

fn perProcessUnixThread(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    const allocator = std.heap.page_allocator;
    var threaded: std.Io.Threaded = .init_single_threaded;
    const io = threaded.io();

    var name_buf: [106]u8 = undefined;
    const proc = g_proc_buf[0..g_proc_len];
    const sock_name = std.fmt.bufPrint(&name_buf, "{s}{s}", .{ ABSTRACT_SOCK_PREFIX, proc }) catch {
        log.e(TAG, "REPL Unix socket name too long for proc: {s}", .{proc});
        return null;
    };

    var server = listenAbstractUnix(sock_name) catch |err| {
        log.w(TAG, "REPL Unix @{s} bind failed: {s}", .{ sock_name, @errorName(err) });
        return null;
    };
    defer server.deinit(io);

    log.i(TAG, "REPL Unix Socket listening on @{s}", .{sock_name});
    acceptLoop(&server, io, allocator);
    return null;
}

fn legacyUnixThread(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    const allocator = std.heap.page_allocator;
    var threaded: std.Io.Threaded = .init_single_threaded;
    const io = threaded.io();

    var server = listenAbstractUnix(ABSTRACT_SOCK_NAME) catch |err| {
        log.d(TAG, "REPL legacy @{s} skipped ({s})", .{ ABSTRACT_SOCK_NAME, @errorName(err) });
        return null;
    };
    defer server.deinit(io);

    log.i(TAG, "REPL Unix Socket listening on @{s} (No INTERNET permission required)", .{ABSTRACT_SOCK_NAME});
    acceptLoop(&server, io, allocator);
    return null;
}

/// 直接用 POSIX socket/bind/listen 绑定精确长度的抽象命名空间 Unix Socket，
/// 避免 Zig 0.17.1 UnixAddress.addressUnixToPosix 额外追加 '\0' 导致无法匹配 adb localabstract。
fn listenAbstractUnix(raw_name: []const u8) !std.Io.net.Server {
    const clean_name = if (raw_name.len > 0 and raw_name[0] == 0) raw_name[1..] else raw_name;
    const fd = bionic.socket(
        @intCast(std.os.linux.AF.UNIX),
        @intCast(std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC),
        0,
    );
    if (fd < 0) return error.SocketFailed;
    errdefer _ = bionic.close(fd);

    var un: std.posix.sockaddr.un = std.mem.zeroes(std.posix.sockaddr.un);
    un.family = @intCast(std.os.linux.AF.UNIX);
    if (1 + clean_name.len > un.path.len) return error.NameTooLong;
    un.path[0] = 0;
    @memcpy(un.path[1..][0..clean_name.len], clean_name);

    const addr_len: u32 = @intCast(@offsetOf(std.posix.sockaddr.un, "path") + 1 + clean_name.len);
    if (bionic.bind(fd, &un, addr_len) < 0) return error.BindFailed;
    if (bionic.listen(fd, 128) < 0) return error.ListenFailed;

    return .{
        .socket = .{
            .handle = fd,
            .address = .{ .ip4 = .loopback(0) },
        },
        .options = if (std.Io.net.Server.AcceptOptions != void) .{ .mode = .stream, .protocol = null },
    };
}

// 协议格式（与 Python CLI splyra 严格一致）：
//   请求: [4B u32 小端长度] + [UTF-8 Lua 源码]
//   响应: [1B status: 0=OK, 1=ERR] + [4B u32 小端长度] + [UTF-8 输出文本]
fn acceptLoop(server: *std.Io.net.Server, io: std.Io, allocator: std.mem.Allocator) void {
    while (true) {
        const conn = server.accept(io) catch |err| {
            log.e(TAG, "REPL accept error: {s}", .{@errorName(err)});
            continue;
        };
        handleClient(conn, io, allocator);
    }
}

fn handleClient(conn: std.Io.net.Stream, io: std.Io, allocator: std.mem.Allocator) void {
    defer conn.close(io);

    // 设置收发超时，防止半开/异常客户端长时间占用 REPL 循环
    const tv = bionic.Timeval{ .tv_sec = 5, .tv_usec = 0 };
    _ = bionic.setsockopt(conn.socket.handle, bionic.SOL_SOCKET, bionic.SO_RCVTIMEO, &tv, @sizeOf(bionic.Timeval));
    _ = bionic.setsockopt(conn.socket.handle, bionic.SOL_SOCKET, bionic.SO_SNDTIMEO, &tv, @sizeOf(bionic.Timeval));

    var rbuf: [4096]u8 = undefined;
    var wbuf: [4096]u8 = undefined;
    var reader = conn.reader(io, &rbuf);
    var writer = conn.writer(io, &wbuf);

    const req_len = reader.interface.takeInt(u32, .little) catch return;
    if (req_len == 0) return;
    if (req_len > MAX_REQ_BYTES) {
        log.w(TAG, "[REPL] request rejected: {d}B exceeds max {d}B", .{ req_len, MAX_REQ_BYTES });
        return;
    }

    const code = allocator.alloc(u8, req_len) catch {
        log.e(TAG, "[REPL] failed to allocate {d}B request buffer (OOM)", .{req_len});
        return;
    };
    defer allocator.free(code);
    reader.interface.readSliceAll(code) catch return;

    const result = evalWithLock(allocator, code);
    defer if (result.output.len > 0) allocator.free(result.output);

    writer.interface.writeByte(result.status) catch return;
    writer.interface.writeInt(u32, @intCast(result.output.len), .little) catch return;
    if (result.output.len > 0) {
        writer.interface.writeAll(result.output) catch return;
    }
    writer.interface.flush() catch return;
}

fn evalWithLock(allocator: std.mem.Allocator, code: []const u8) eval.EvalResult {
    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getState() orelse {
        const msg = allocator.dupe(u8, "LuaJIT state is not initialized") catch return .{ .status = 1, .output = &.{} };
        return .{ .status = 1, .output = msg };
    };

    return eval.evalLuaCode(L, allocator, code);
}
