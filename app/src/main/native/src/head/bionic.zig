// ==================== 动态链接 (libdl) ====================
pub const RTLD_LOCAL: c_int = 0x00000;
pub const RTLD_NOLOAD: c_int = 0x00004;
pub const RTLD_LAZY: c_int = 0x00001;
pub const RTLD_NOW: c_int = if (@sizeOf(usize) == 8) 0x00002 else 0x00000;
pub const RTLD_DEFAULT: ?*anyopaque = if (@sizeOf(usize) == 8)
    null
else
    @ptrFromInt(0xffffffff);

pub extern fn dlopen(filename: ?[*:0]const u8, flag: c_int) callconv(.c) ?*anyopaque;
pub extern fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) callconv(.c) ?*anyopaque;
pub extern fn dlclose(handle: ?*anyopaque) callconv(.c) c_int;
pub extern fn dlerror() callconv(.c) ?[*:0]const u8;

// ==================== POSIX 线程 (Bionic libc.so) ====================
pub extern fn pthread_create(
    thread: *usize,
    attr: ?*const anyopaque,
    start_routine: *const fn (?*anyopaque) callconv(.c) ?*anyopaque,
    arg: ?*anyopaque,
) callconv(.c) c_int;

pub extern fn pthread_detach(thread: usize) callconv(.c) c_int;

pub const pthread_key_t = c_int;
pub extern fn pthread_key_create(
    key: *pthread_key_t,
    destructor: ?*const fn (?*anyopaque) callconv(.c) void,
) callconv(.c) c_int;
pub extern fn pthread_setspecific(key: pthread_key_t, value: ?*const anyopaque) callconv(.c) c_int;

// ==================== POSIX Socket & File & Memory ====================
pub const O_RDONLY: c_int = 0;
pub const O_WRONLY: c_int = 1;
pub const O_CREAT: c_int = 0o100;
pub const O_TRUNC: c_int = 0o1000;
pub const MS_ASYNC: c_int = 1;
pub const PROT_READ: c_int = 1;
pub const MAP_PRIVATE: c_int = 2;
pub const SEEK_SET: c_int = 0;
pub const SEEK_END: c_int = 2;
pub const MAP_FAILED: ?*anyopaque = @ptrFromInt(~@as(usize, 0));

pub const F_OK: c_int = 0;
pub const X_OK: c_int = 1;
pub const W_OK: c_int = 2;
pub const R_OK: c_int = 4;

pub extern fn socket(domain: c_int, sock_type: c_int, protocol: c_int) callconv(.c) c_int;
pub extern fn bind(sockfd: c_int, addr: *const anyopaque, addrlen: u32) callconv(.c) c_int;
pub extern fn listen(sockfd: c_int, backlog: c_int) callconv(.c) c_int;
pub extern fn open(pathname: [*:0]const u8, flags: c_int, ...) callconv(.c) c_int;
pub extern fn read(fd: c_int, buf: [*]u8, count: usize) callconv(.c) isize;
pub extern fn write(fd: c_int, buf: [*]const u8, count: usize) callconv(.c) isize;
pub extern fn close(fd: c_int) callconv(.c) c_int;

// Bionic dirent ABI (also identical to dirent64 on Android): ino/off are
// always 64-bit, followed by reclen, type, and a 256-byte NUL-terminated name.
pub const DirStream = opaque {};
pub const Dirent = extern struct {
    d_ino: u64,
    d_off: i64,
    d_reclen: u16,
    d_type: u8,
    d_name: [256]u8,
};
pub extern fn opendir(path: [*:0]const u8) callconv(.c) ?*DirStream;
pub extern fn readdir(dir: *DirStream) callconv(.c) ?*Dirent;
pub extern fn closedir(dir: *DirStream) callconv(.c) c_int;
pub extern fn __errno() callconv(.c) *c_int;
pub extern fn lseek(fd: c_int, offset: isize, whence: c_int) callconv(.c) isize;
pub extern fn mmap(addr: ?*anyopaque, len: usize, prot: c_int, flags: c_int, fd: c_int, offset: isize) callconv(.c) ?*anyopaque;
pub extern fn munmap(addr: *anyopaque, len: usize) callconv(.c) c_int;
pub extern fn mprotect(addr: *anyopaque, len: usize, prot: c_int) callconv(.c) c_int;
pub extern fn msync(addr: *anyopaque, len: usize, flags: c_int) callconv(.c) c_int;
pub extern fn mkdir(pathname: [*:0]const u8, mode: c_uint) callconv(.c) c_int;
pub extern fn chmod(pathname: [*:0]const u8, mode: c_uint) callconv(.c) c_int;
pub extern fn fchmod(fd: c_int, mode: c_uint) callconv(.c) c_int;
pub extern fn rename(oldpath: [*:0]const u8, newpath: [*:0]const u8) callconv(.c) c_int;
pub extern fn unlink(pathname: [*:0]const u8) callconv(.c) c_int;
pub extern fn access(pathname: [*:0]const u8, mode: c_int) callconv(.c) c_int;

// ==================== dl_iterate_phdr ====================
pub const DlPhdrInfo = extern struct {
    dlpi_addr: usize,
    dlpi_name: ?[*:0]const u8,
    dlpi_phdr: ?*const anyopaque,
    dlpi_phnum: u16,
    dlpi_adds: c_ulonglong,
    dlpi_subs: c_ulonglong,
    dlpi_tls_modid: usize,
    dlpi_tls_data: ?*anyopaque,
};

pub const DlIterateCallback = *const fn (
    info: *DlPhdrInfo,
    size: usize,
    data: ?*anyopaque,
) callconv(.c) c_int;

pub extern fn dl_iterate_phdr(callback: DlIterateCallback, data: ?*anyopaque) callconv(.c) c_int;

pub const DlInfo = extern struct {
    dli_fname: ?[*:0]const u8 = null,
    dli_fbase: ?*anyopaque = null,
    dli_sname: ?[*:0]const u8 = null,
    dli_saddr: ?*anyopaque = null,
};
pub extern fn dladdr(addr: ?*const anyopaque, info: *DlInfo) callconv(.c) c_int;

pub const SOL_SOCKET: c_int = 1;
pub const SO_RCVTIMEO: c_int = 20;
pub const SO_SNDTIMEO: c_int = 21;
pub const Timeval = extern struct {
    tv_sec: c_long,
    tv_usec: c_long,
};
pub extern fn setsockopt(sockfd: c_int, level: c_int, optname: c_int, optval: *const anyopaque, optlen: u32) callconv(.c) c_int;

// ==================== 进程 / 时间 / 系统属性 ====================
pub const CLOCK_MONOTONIC: c_int = 1;
pub const Timespec = extern struct {
    tv_sec: c_long,
    tv_nsec: c_long,
};

pub extern fn getpid() callconv(.c) c_int;
pub extern fn getuid() callconv(.c) c_uint;
pub extern fn gettid() callconv(.c) c_int;
pub extern fn getenv(name: [*:0]const u8) callconv(.c) ?[*:0]const u8;
pub extern fn nanosleep(req: *const Timespec, rem: ?*Timespec) callconv(.c) c_int;
pub extern fn clock_gettime(clk_id: c_int, tp: *Timespec) callconv(.c) c_int;
pub extern fn __system_property_get(name: [*:0]const u8, value: [*]u8) callconv(.c) c_int;

// ==================== POSIX Signals (Bionic sigaction / libsigchain) ====================
pub const SIGILL: c_int = 4;
pub const SIGTRAP: c_int = 5;
pub const SIGABRT: c_int = 6;
pub const SIGBUS: c_int = 7;
pub const SIGFPE: c_int = 8;
pub const SIGSEGV: c_int = 11;
pub const SIGSYS: c_int = 31;
pub const SA_SIGINFO: c_int = 0x00000004;
pub const SA_ONSTACK: c_int = 0x08000000;

pub const Sigaction = if (@sizeOf(usize) == 8) extern struct {
    sa_flags: c_int = 0,
    _pad: c_int = 0,
    sa_action: ?*const anyopaque = null,
    sa_mask: u64 = 0,
    sa_restorer: ?*const anyopaque = null,
} else extern struct {
    sa_action: ?*const anyopaque = null,
    sa_mask: u32 = 0,
    sa_flags: c_int = 0,
    sa_restorer: ?*const anyopaque = null,
};

pub extern fn sigaction(signum: c_int, act: ?*const Sigaction, oldact: ?*Sigaction) callconv(.c) c_int;
