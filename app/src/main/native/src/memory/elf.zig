//! 内存 ELF 枚举、基址查找与动态符号表解析（对标 KittyMemory::ElfScanner）
const std = @import("std");
const elf = std.elf;
const bionic = @import("../head/bionic.zig");

pub const ElfModule = struct {
    name_buf: [256]u8 = undefined,
    name_len: usize = 0,
    load_bias: usize = 0,
    start: usize = 0,
    end: usize = 0,
    dynamic_addr: ?usize = null,

    pub fn name(self: *const ElfModule) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    pub fn size(self: *const ElfModule) usize {
        return if (self.end > self.start) self.end - self.start else 0;
    }
};

fn buildModuleFromPhdr(info: *const bionic.DlPhdrInfo, cname: [*:0]const u8) ElfModule {
    const raw_name = std.mem.span(cname);
    var mod = ElfModule{ .load_bias = info.dlpi_addr };
    const copy_len = @min(raw_name.len, mod.name_buf.len);
    const name_start = raw_name.len - copy_len;
    @memcpy(mod.name_buf[0..copy_len], raw_name[name_start..]);
    mod.name_len = copy_len;

    if (info.dlpi_phdr) |phdr_raw| {
        const phdrs: [*]const elf.ElfN.Phdr = @ptrCast(@alignCast(phdr_raw));
        var min_va: usize = std.math.maxInt(usize);
        var max_va: usize = 0;

        for (0..info.dlpi_phnum) |i| {
            const ph = phdrs[i];
            if (ph.type == .LOAD) {
                const s = info.dlpi_addr +% ph.vaddr;
                const e = s +% ph.memsz;
                if (s < min_va) min_va = s;
                if (e > max_va) max_va = e;
            } else if (ph.type == .DYNAMIC) {
                mod.dynamic_addr = info.dlpi_addr +% ph.vaddr;
            }
        }
        if (max_va > min_va) {
            mod.start = min_va;
            mod.end = max_va;
        } else {
            mod.start = info.dlpi_addr;
            mod.end = info.dlpi_addr;
        }
    }
    return mod;
}

/// 跨命名空间查找指定后缀的已加载 ELF 模块信息
pub fn findModule(suffix: []const u8) ?ElfModule {
    if (suffix.len == 0) return null;
    const Ctx = struct {
        target: []const u8,
        found: ?ElfModule = null,
        fn cb(info: *bionic.DlPhdrInfo, _: usize, raw: ?*anyopaque) callconv(.c) c_int {
            const self: *@This() = @ptrCast(@alignCast(raw orelse return 0));
            const cname = info.dlpi_name orelse return 0;
            if (std.mem.endsWith(u8, std.mem.span(cname), self.target)) {
                self.found = buildModuleFromPhdr(info, cname);
                return 1;
            }
            return 0;
        }
    };
    var ctx = Ctx{ .target = suffix };
    _ = bionic.dl_iterate_phdr(Ctx.cb, &ctx);
    return ctx.found;
}

/// 跨命名空间查找任意已加载 .so 的加载基址（优先返回最低 PT_LOAD 起始地址）
pub fn findModuleBase(suffix: []const u8) ?usize {
    const mod = findModule(suffix) orelse return null;
    return if (mod.start != 0) mod.start else mod.load_bias;
}

/// 枚举当前进程全部已加载 ELF 模块
pub fn enumerateModules(allocator: std.mem.Allocator, filter: ?[]const u8) ![]ElfModule {
    const Ctx = struct {
        alloc: std.mem.Allocator,
        filter: ?[]const u8,
        list: std.ArrayList(ElfModule) = .empty,
        oom: bool = false,
        fn cb(info: *bionic.DlPhdrInfo, _: usize, raw: ?*anyopaque) callconv(.c) c_int {
            const self: *@This() = @ptrCast(@alignCast(raw orelse return 0));
            const cname = info.dlpi_name orelse return 0;
            const mod_name = std.mem.span(cname);
            if (mod_name.len == 0) return 0;
            if (self.filter) |f| {
                if (f.len > 0 and std.mem.indexOf(u8, mod_name, f) == null) return 0;
            }
            self.list.append(self.alloc, buildModuleFromPhdr(info, cname)) catch {
                self.oom = true;
                return 1;
            };
            return 0;
        }
    };
    var ctx = Ctx{ .alloc = allocator, .filter = filter };
    errdefer ctx.list.deinit(allocator);
    _ = bionic.dl_iterate_phdr(Ctx.cb, &ctx);
    if (ctx.oom) return error.OutOfMemory;
    return try ctx.list.toOwnedSlice(allocator);
}

fn gnuHash(name: []const u8) u32 {
    var h: u32 = 5381;
    for (name) |c| {
        h = (h << 5) +% h +% c;
    }
    return h;
}

fn sysvHash(name: []const u8) u32 {
    var h: u32 = 0;
    for (name) |c| {
        h = (h << 4) +% c;
        const g = h & 0xf0000000;
        if (g != 0) h ^= g >> 24;
        h &= ~g;
    }
    return h;
}

fn resolveDynPtr(val: usize, load_bias: usize, mod_start: usize, mod_end: usize) usize {
    // glibc 动态链接器会就地重定位 .dynamic 中的 d_val；Android Bionic 保持相对 load_bias 偏移
    if (val >= mod_start and val < mod_end) return val;
    return load_bias +% val;
}

/// 纯内存解析 ELF PT_DYNAMIC（DT_GNU_HASH / DT_HASH）查找导出符号，彻底绕开 Android Linker Namespace 隔离
pub fn findSymbol(mod_suffix: []const u8, symbol_name: []const u8) ?usize {
    if (mod_suffix.len == 0 or symbol_name.len == 0) return null;
    const mod = findModule(mod_suffix) orelse return null;
    const dyn_addr = mod.dynamic_addr orelse return null;

    const dyns: [*]const elf.Dyn = @ptrFromInt(dyn_addr);
    var strtab: usize = 0;
    var symtab: usize = 0;
    var sysv_hash_addr: usize = 0;
    var gnu_hash_addr: usize = 0;

    var idx: usize = 0;
    while (dyns[idx].d_tag != elf.DT_NULL) : (idx += 1) {
        const tag = dyns[idx].d_tag;
        const val: usize = @intCast(dyns[idx].d_val);
        if (tag == elf.DT_STRTAB) strtab = resolveDynPtr(val, mod.load_bias, mod.start, mod.end);
        if (tag == elf.DT_SYMTAB) symtab = resolveDynPtr(val, mod.load_bias, mod.start, mod.end);
        if (tag == elf.DT_HASH) sysv_hash_addr = resolveDynPtr(val, mod.load_bias, mod.start, mod.end);
        if (tag == elf.DT_GNU_HASH) gnu_hash_addr = resolveDynPtr(val, mod.load_bias, mod.start, mod.end);
    }
    if (strtab == 0 or symtab == 0) return null;

    const str_ptr: [*:0]const u8 = @ptrFromInt(strtab);
    const syms: [*]const elf.Sym = @ptrFromInt(symtab);

    if (gnu_hash_addr != 0) {
        const header: [*]const u32 = @ptrFromInt(gnu_hash_addr);
        const nbuckets = header[0];
        const symoffset = header[1];
        const bloom_size = header[2];
        const bloom_shift = header[3];

        if (nbuckets > 0 and bloom_size > 0) {
            const bloom_ptr: [*]const usize = @ptrFromInt(gnu_hash_addr + 16);
            const buckets: [*]const u32 = @ptrCast(@alignCast(&bloom_ptr[bloom_size]));
            const chains: [*]const u32 = buckets + nbuckets;

            const h = gnuHash(symbol_name);
            const ShiftT = std.math.Log2Int(usize);
            const bit1: ShiftT = @truncate(h);
            const bit2: ShiftT = @truncate(h >> @as(u5, @truncate(bloom_shift)));
            const word = bloom_ptr[(h / @bitSizeOf(usize)) % bloom_size];
            const mask = (@as(usize, 1) << bit1) | (@as(usize, 1) << bit2);

            if ((word & mask) == mask) {
                var sym_idx = buckets[h % nbuckets];
                if (sym_idx >= symoffset) {
                    while (true) {
                        const s = syms[sym_idx];
                        const sname = std.mem.span(@as([*:0]const u8, @ptrCast(str_ptr + s.st_name)));
                        const hash_val = chains[sym_idx - symoffset];
                        if ((hash_val | 1) == (h | 1) and std.mem.eql(u8, sname, symbol_name)) {
                            if (s.st_shndx != 0 and s.st_value != 0) {
                                return mod.load_bias +% s.st_value;
                            }
                        }
                        if ((hash_val & 1) != 0) break;
                        sym_idx += 1;
                    }
                }
            }
        }
    }

    if (sysv_hash_addr != 0) {
        const hdr: [*]const u32 = @ptrFromInt(sysv_hash_addr);
        const nbuckets = hdr[0];
        if (nbuckets > 0) {
            const buckets: [*]const u32 = hdr + 2;
            const chains: [*]const u32 = buckets + nbuckets;
            const h = sysvHash(symbol_name);
            var sym_idx = buckets[h % nbuckets];
            while (sym_idx != 0) {
                const s = syms[sym_idx];
                const sname = std.mem.span(@as([*:0]const u8, @ptrCast(str_ptr + s.st_name)));
                if (std.mem.eql(u8, sname, symbol_name)) {
                    if (s.st_shndx != 0 and s.st_value != 0) {
                        return mod.load_bias +% s.st_value;
                    }
                }
                sym_idx = chains[sym_idx];
            }
        }
    }

    return null;
}

test "memory.elf findSymbol on libc" {
    // 兼容 Linux 宿主机 (libc.so.6) 与 Android (libc.so)
    const sym_addr = findSymbol("libc.so.6", "fopen") orelse findSymbol("libc.so", "fopen") orelse return error.LibcSymbolNotFound;
    const expected = @intFromPtr(bionic.dlsym(bionic.RTLD_DEFAULT, "fopen").?);
    try std.testing.expectEqual(expected, sym_addr);
}
