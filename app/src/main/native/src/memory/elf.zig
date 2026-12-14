//! 内存 ELF 枚举、基址查找与动态符号表解析（对标 KittyMemory::ElfScanner）
const std = @import("std");
const elf = std.elf;
const bionic = @import("../head/bionic.zig");
const maps = @import("maps.zig");
const io = @import("io.zig");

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

pub fn gnuHash(name: []const u8) u32 {
    var h: u32 = 5381;
    for (name) |c| {
        h = (h << 5) +% h +% c;
    }
    return h;
}

pub fn sysvHash(name: []const u8) u32 {
    var h: u32 = 0;
    for (name) |c| {
        h = (h << 4) +% c;
        const g = h & 0xf0000000;
        if (g != 0) h ^= g >> 24;
        h &= ~g;
    }
    return h;
}

const DynInfo = struct {
    load_bias: usize = 0,
    strtab: usize = 0,
    symtab: usize = 0,
    sysv_hash: usize = 0,
    gnu_hash: usize = 0,
    jmprel: usize = 0,
    pltrelsz: usize = 0,
    pltrel_is_rela: bool = (@sizeOf(usize) == 8),
    rela: usize = 0,
    relasz: usize = 0,
    rel: usize = 0,
    relsz: usize = 0,
};

fn resolveDynPtr(val: usize, load_bias: usize, mod_start: usize, mod_end: usize) usize {
    // glibc 动态链接器会就地重定位 .dynamic 中的 d_val；Android Bionic 保持相对 load_bias 偏移
    if (val >= mod_start and val < mod_end) return val;
    return load_bias +% val;
}

fn extractDynInfo(mod: ElfModule) ?DynInfo {
    const dyn_addr = mod.dynamic_addr orelse return null;
    const dyns: [*]const elf.Dyn = @ptrFromInt(dyn_addr);
    var info = DynInfo{ .load_bias = mod.load_bias };

    var idx: usize = 0;
    while (dyns[idx].d_tag != elf.DT_NULL) : (idx += 1) {
        const tag = dyns[idx].d_tag;
        const val: usize = @intCast(dyns[idx].d_val);
        switch (tag) {
            elf.DT_STRTAB => info.strtab = resolveDynPtr(val, mod.load_bias, mod.start, mod.end),
            elf.DT_SYMTAB => info.symtab = resolveDynPtr(val, mod.load_bias, mod.start, mod.end),
            elf.DT_HASH => info.sysv_hash = resolveDynPtr(val, mod.load_bias, mod.start, mod.end),
            elf.DT_GNU_HASH => info.gnu_hash = resolveDynPtr(val, mod.load_bias, mod.start, mod.end),
            elf.DT_JMPREL => info.jmprel = resolveDynPtr(val, mod.load_bias, mod.start, mod.end),
            elf.DT_PLTRELSZ => info.pltrelsz = val,
            elf.DT_PLTREL => info.pltrel_is_rela = (val == elf.DT_RELA),
            elf.DT_RELA => info.rela = resolveDynPtr(val, mod.load_bias, mod.start, mod.end),
            elf.DT_RELASZ => info.relasz = val,
            elf.DT_REL => info.rel = resolveDynPtr(val, mod.load_bias, mod.start, mod.end),
            elf.DT_RELSZ => info.relsz = val,
            else => {},
        }
    }
    if (info.strtab == 0 or info.symtab == 0) return null;
    return info;
}

fn getDynsymCount(info: DynInfo) usize {
    if (info.sysv_hash != 0) {
        const hdr: [*]const u32 = @ptrFromInt(info.sysv_hash);
        return hdr[1]; // nchain == .dynsym 符号总数
    }
    if (info.gnu_hash != 0) {
        const header: [*]const u32 = @ptrFromInt(info.gnu_hash);
        const nbuckets = header[0];
        const symoffset = header[1];
        const bloom_size = header[2];
        if (nbuckets == 0) return symoffset;

        const bloom_ptr: [*]const usize = @ptrFromInt(info.gnu_hash + 16);
        const buckets: [*]const u32 = @ptrCast(@alignCast(&bloom_ptr[bloom_size]));
        const chains: [*]const u32 = buckets + nbuckets;

        var max_sym: u32 = 0;
        for (0..nbuckets) |b| {
            if (buckets[b] > max_sym) max_sym = buckets[b];
        }
        if (max_sym < symoffset) return symoffset;

        var idx = max_sym;
        while ((chains[idx - symoffset] & 1) == 0) : (idx += 1) {}
        return idx + 1;
    }
    return 0;
}

pub const ElfSymbol = struct {
    name_buf: [256]u8 = undefined,
    name_len: usize = 0,
    addr: usize = 0,
    size: usize = 0,
    sym_type: u4 = 0,
    bind: u4 = 0,

    pub fn name(self: *const ElfSymbol) []const u8 {
        return self.name_buf[0..self.name_len];
    }
};

pub const ElfImport = struct {
    name_buf: [256]u8 = undefined,
    name_len: usize = 0,
    got_addr: usize = 0,
    target_addr: usize = 0,

    pub fn name(self: *const ElfImport) []const u8 {
        return self.name_buf[0..self.name_len];
    }
};

/// 枚举已加载 ELF 模块的所有动态导出符号
pub fn enumerateExports(allocator: std.mem.Allocator, mod_suffix: []const u8) ![]ElfSymbol {
    var results: std.ArrayList(ElfSymbol) = .empty;
    errdefer results.deinit(allocator);

    const mod = findModule(mod_suffix) orelse return try results.toOwnedSlice(allocator);
    const info = extractDynInfo(mod) orelse return try results.toOwnedSlice(allocator);
    const count = getDynsymCount(info);
    if (count == 0) return try results.toOwnedSlice(allocator);

    const str_ptr: [*:0]const u8 = @ptrFromInt(info.strtab);
    const syms: [*]const elf.Sym = @ptrFromInt(info.symtab);

    for (1..count) |i| {
        const s = syms[i];
        if (s.st_shndx == 0 or s.st_value == 0 or s.st_name == 0) continue;
        const sname = std.mem.span(@as([*:0]const u8, @ptrCast(str_ptr + s.st_name)));
        if (sname.len == 0) continue;

        var item = ElfSymbol{
            .addr = mod.load_bias +% s.st_value,
            .size = @intCast(s.st_size),
            .sym_type = @truncate(s.st_info & 0x0f),
            .bind = @truncate(s.st_info >> 4),
        };
        const copy_len = @min(sname.len, item.name_buf.len);
        @memcpy(item.name_buf[0..copy_len], sname[0..copy_len]);
        item.name_len = copy_len;
        try results.append(allocator, item);
    }
    return try results.toOwnedSlice(allocator);
}

fn isGotRelocType(r_type: u32) bool {
    return switch (@import("builtin").cpu.arch) {
        .aarch64, .aarch64_be => r_type == 1025 or r_type == 1026, // GLOB_DAT / JUMP_SLOT
        .x86_64 => r_type == 6 or r_type == 7, // GLOB_DAT / JUMP_SLOT
        .arm, .armeb, .thumb, .thumbeb => r_type == 21 or r_type == 22, // R_ARM_GLOB_DAT / R_ARM_JUMP_SLOT
        .x86 => r_type == 6 or r_type == 7, // R_386_GLOB_DAT / R_386_JMP_SLOT
        else => false,
    };
}

fn scanRelocTable(
    comptime EntryT: type,
    table_addr: usize,
    table_bytes: usize,
    only_got_types: bool,
    info: DynInfo,
    ctx: anytype,
    comptime cb: fn (@TypeOf(ctx), []const u8, usize) bool,
) bool {
    if (table_addr == 0 or table_bytes < @sizeOf(EntryT)) return true;
    const count = table_bytes / @sizeOf(EntryT);
    const entries: [*]const EntryT = @ptrFromInt(table_addr);
    const syms: [*]const elf.Sym = @ptrFromInt(info.symtab);
    const str_ptr: [*:0]const u8 = @ptrFromInt(info.strtab);

    for (0..count) |i| {
        const rel = entries[i];
        const sym_idx: usize = @intCast(rel.r_sym());
        if (sym_idx == 0) continue;
        if (only_got_types and !isGotRelocType(@intCast(rel.r_type()))) continue;

        const s = syms[sym_idx];
        if (s.st_name == 0) continue;
        const sname = std.mem.span(@as([*:0]const u8, @ptrCast(str_ptr + s.st_name)));
        if (sname.len == 0) continue;

        const got_addr = info.load_bias +% @as(usize, @intCast(rel.r_offset));
        if (!cb(ctx, sname, got_addr)) return false;
    }
    return true;
}

fn forEachGotReloc(
    mod_suffix: []const u8,
    ctx: anytype,
    comptime cb: fn (@TypeOf(ctx), []const u8, usize) bool,
) void {
    const mod = findModule(mod_suffix) orelse return;
    const info = extractDynInfo(mod) orelse return;

    if (info.jmprel != 0 and info.pltrelsz > 0) {
        const cont = if (info.pltrel_is_rela)
            scanRelocTable(elf.Rela, info.jmprel, info.pltrelsz, false, info, ctx, cb)
        else
            scanRelocTable(elf.Rel, info.jmprel, info.pltrelsz, false, info, ctx, cb);
        if (!cont) return;
    }
    if (info.rela != 0 and info.relasz > 0) {
        if (!scanRelocTable(elf.Rela, info.rela, info.relasz, true, info, ctx, cb)) return;
    }
    if (info.rel != 0 and info.relsz > 0) {
        _ = scanRelocTable(elf.Rel, info.rel, info.relsz, true, info, ctx, cb);
    }
}

/// 枚举模块动态重定位表中的 PLT/GOT 导入符号及其当前解析地址
pub fn enumerateImports(allocator: std.mem.Allocator, mod_suffix: []const u8) ![]ElfImport {
    var results: std.ArrayList(ElfImport) = .empty;
    errdefer results.deinit(allocator);

    const Ctx = struct {
        alloc: std.mem.Allocator,
        list: *std.ArrayList(ElfImport),
        oom: bool = false,

        fn onReloc(self: *@This(), sname: []const u8, got_addr: usize) bool {
            var item = ElfImport{
                .got_addr = got_addr,
                .target_addr = @as(*const usize, @ptrFromInt(got_addr)).*,
            };
            const copy_len = @min(sname.len, item.name_buf.len);
            @memcpy(item.name_buf[0..copy_len], sname[0..copy_len]);
            item.name_len = copy_len;
            self.list.append(self.alloc, item) catch {
                self.oom = true;
                return false;
            };
            return true;
        }
    };

    var ctx = Ctx{ .alloc = allocator, .list = &results };
    forEachGotReloc(mod_suffix, &ctx, Ctx.onReloc);
    if (ctx.oom) return error.OutOfMemory;
    return try results.toOwnedSlice(allocator);
}

/// 查找指定模块内引用目标符号的 GOT 槽位地址列表，返回命中个数
pub fn findGotSlots(mod_suffix: []const u8, symbol_name: []const u8, out_slots: []usize) usize {
    if (mod_suffix.len == 0 or symbol_name.len == 0 or out_slots.len == 0) return 0;

    const Ctx = struct {
        target: []const u8,
        out: []usize,
        count: usize = 0,

        fn onReloc(self: *@This(), sname: []const u8, got_addr: usize) bool {
            if (std.mem.eql(u8, sname, self.target)) {
                self.out[self.count] = got_addr;
                self.count += 1;
                if (self.count >= self.out.len) return false;
            }
            return true;
        }
    };

    var ctx = Ctx{ .target = symbol_name, .out = out_slots };
    forEachGotReloc(mod_suffix, &ctx, Ctx.onReloc);
    return ctx.count;
}

/// 纯内存解析 ELF PT_DYNAMIC（DT_GNU_HASH / DT_HASH）查找导出符号，彻底绕开 Android Linker Namespace 隔离
pub fn findSymbol(mod_suffix: []const u8, symbol_name: []const u8) ?usize {
    if (mod_suffix.len == 0 or symbol_name.len == 0) return null;
    const mod = findModule(mod_suffix) orelse return null;
    const info = extractDynInfo(mod) orelse return null;

    const str_ptr: [*:0]const u8 = @ptrFromInt(info.strtab);
    const syms: [*]const elf.Sym = @ptrFromInt(info.symtab);

    if (info.gnu_hash != 0) {
        const header: [*]const u32 = @ptrFromInt(info.gnu_hash);
        const nbuckets = header[0];
        const symoffset = header[1];
        const bloom_size = header[2];
        const bloom_shift = header[3];

        if (nbuckets > 0 and bloom_size > 0) {
            const bloom_ptr: [*]const usize = @ptrFromInt(info.gnu_hash + 16);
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

    if (info.sysv_hash != 0) {
        const hdr: [*]const u32 = @ptrFromInt(info.sysv_hash);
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

pub const MAX_IN_MEMORY_DUMP_SIZE: usize = 64 * 1024 * 1024;

pub const DumpResultInfo = struct {
    base: usize = 0,
    size: usize = 0,
    readable_bytes: usize = 0,
    fixed_elf: bool = false,
};

pub const DumpBufferResult = struct {
    data: []u8,
    info: DumpResultInfo,
};

pub const DumpError = error{
    ModuleNotFound,
    EmptyRange,
    TooLargeForMemory,
    OpenFailed,
    WriteFailed,
    ReadFailed,
    OutOfMemory,
};

const MemRange = struct {
    start: usize,
    end: usize,
};

fn collectReadableRanges(allocator: std.mem.Allocator, mod_start: usize, mod_end: usize) ![]MemRange {
    const Ctx = struct {
        alloc: std.mem.Allocator,
        lo: usize,
        hi: usize,
        list: std.ArrayList(MemRange) = .empty,
        oom: bool = false,

        fn onMap(self: *@This(), m: maps.ProcMap) bool {
            if (!m.isReadable()) return true;
            const s = @max(self.lo, m.start);
            const e = @min(self.hi, m.end);
            if (e > s) {
                self.list.append(self.alloc, .{ .start = s, .end = e }) catch {
                    self.oom = true;
                    return false;
                };
            }
            return true;
        }
    };
    var ctx = Ctx{ .alloc = allocator, .lo = mod_start, .hi = mod_end };
    errdefer ctx.list.deinit(allocator);
    maps.forEachMap(&ctx, Ctx.onMap);
    if (ctx.oom) return error.OutOfMemory;
    return try ctx.list.toOwnedSlice(allocator);
}

fn readSafeChunk(mod_start: usize, offset: usize, dst: []u8, readable: []const MemRange) usize {
    @memset(dst, 0);
    const chunk_start = mod_start +% offset;
    const chunk_end = chunk_start +% dst.len;
    var copied: usize = 0;

    for (readable) |r| {
        if (r.end <= chunk_start or r.start >= chunk_end) continue;
        const s = @max(r.start, chunk_start);
        const e = @min(r.end, chunk_end);
        if (e <= s) continue;
        const len = e - s;
        if (!io.isMapped(s, len)) continue;
        const dst_off = s - chunk_start;
        const src: [*]const u8 = @ptrFromInt(s);
        @memcpy(dst[dst_off..][0..len], src[0..len]);
        copied += len;
    }
    return copied;
}

fn fixMemoryElfTyped(comptime EhdrT: type, comptime PhdrT: type, buf: []u8, total_dump_size: usize) bool {
    if (buf.len < @sizeOf(EhdrT)) return false;
    const ehdr: *align(1) EhdrT = @ptrCast(buf.ptr);
    const phoff: usize = @intCast(ehdr.phoff);
    const phentsize: usize = ehdr.phentsize;
    const phnum: usize = ehdr.phnum;

    // Clear on-disk section table pointers because runtime memory has no section headers
    ehdr.shoff = 0;
    ehdr.shnum = 0;
    ehdr.shstrndx = 0;

    if (phentsize < @sizeOf(PhdrT) or phnum == 0) return true;
    const table_end = std.math.add(usize, phoff, phentsize * phnum) catch return true;
    if (table_end > buf.len) return true;

    var min_vaddr: u64 = std.math.maxInt(u64);
    var has_load = false;
    for (0..phnum) |i| {
        const ph: *align(1) PhdrT = @ptrCast(buf[phoff + i * phentsize ..].ptr);
        if (ph.type == .LOAD and @as(u64, ph.vaddr) < min_vaddr) {
            min_vaddr = @intCast(ph.vaddr);
            has_load = true;
        }
    }
    const base_vaddr: u64 = if (has_load) min_vaddr else 0;
    const total_u64: u64 = @intCast(total_dump_size);

    for (0..phnum) |i| {
        const ph: *align(1) PhdrT = @ptrCast(buf[phoff + i * phentsize ..].ptr);
        if (ph.type == .NULL) continue;
        const vaddr: u64 = @intCast(ph.vaddr);
        const memsz: u64 = @intCast(ph.memsz);
        if (memsz == 0 and vaddr == 0) continue;
        if (vaddr >= base_vaddr) {
            const rel_off = vaddr - base_vaddr;
            if (rel_off < total_u64) {
                ph.offset = @intCast(rel_off);
                const max_avail = total_u64 - rel_off;
                ph.filesz = @intCast(@min(memsz, max_avail));
            }
        }
    }
    return true;
}

/// 修复从内存转储的 ELF 头部与 Program Header（使其可被 readelf / IDA / Ghidra 正常解析）
pub fn fixMemoryElfHeader(buf: []u8, total_dump_size: usize) bool {
    if (buf.len < 20) return false;
    if (!std.mem.eql(u8, buf[0..4], "\x7fELF")) return false;
    return switch (buf[4]) {
        elf.ELFCLASS64 => fixMemoryElfTyped(elf.Elf64.Ehdr, elf.Elf64.Phdr, buf, total_dump_size),
        elf.ELFCLASS32 => fixMemoryElfTyped(elf.Elf32.Ehdr, elf.Elf32.Phdr, buf, total_dump_size),
        else => false,
    };
}

fn writeAllFd(fd: c_int, data: []const u8) bool {
    var written: usize = 0;
    while (written < data.len) {
        const rc = bionic.write(fd, data[written..].ptr, data.len - written);
        if (rc <= 0) return false;
        written += @intCast(rc);
    }
    return true;
}

fn dumpDiskToFile(disk_path_z: [*:0]const u8, out_path_z: [*:0]const u8) DumpError!DumpResultInfo {
    const in_fd = bionic.open(disk_path_z, bionic.O_RDONLY, @as(c_int, 0));
    if (in_fd < 0) return error.OpenFailed;
    defer _ = bionic.close(in_fd);

    const out_fd = bionic.open(out_path_z, bionic.O_WRONLY | bionic.O_CREAT | bionic.O_TRUNC, @as(c_uint, 0o644));
    if (out_fd < 0) return error.OpenFailed;
    defer _ = bionic.close(out_fd);

    var buf: [32768]u8 = undefined;
    var total: usize = 0;
    while (true) {
        const n = bionic.read(in_fd, &buf, buf.len);
        if (n < 0) return error.ReadFailed;
        if (n == 0) break;
        const chunk = buf[0..@intCast(n)];
        if (!writeAllFd(out_fd, chunk)) return error.WriteFailed;
        total += chunk.len;
    }
    return .{ .size = total, .readable_bytes = total, .fixed_elf = false };
}

fn dumpDiskToBuffer(allocator: std.mem.Allocator, disk_path_z: [*:0]const u8) DumpError!DumpBufferResult {
    const in_fd = bionic.open(disk_path_z, bionic.O_RDONLY, @as(c_int, 0));
    if (in_fd < 0) return error.OpenFailed;
    defer _ = bionic.close(in_fd);

    var list: std.ArrayList(u8) = .empty;
    errdefer list.deinit(allocator);
    var buf: [32768]u8 = undefined;
    while (true) {
        const n = bionic.read(in_fd, &buf, buf.len);
        if (n < 0) return error.ReadFailed;
        if (n == 0) break;
        const chunk = buf[0..@intCast(n)];
        if (list.items.len + chunk.len > MAX_IN_MEMORY_DUMP_SIZE) return error.TooLargeForMemory;
        try list.appendSlice(allocator, chunk);
    }
    const owned = try list.toOwnedSlice(allocator);
    return .{
        .data = owned,
        .info = .{ .size = owned.len, .readable_bytes = owned.len, .fixed_elf = false },
    };
}

pub fn dupeZ(allocator: std.mem.Allocator, s: []const u8) ![:0]u8 {
    const out = try allocator.allocSentinel(u8, s.len, 0);
    @memcpy(out[0..s.len], s);
    return out;
}

/// 将 [mod_start, mod_end) 或磁盘原文件安全转储到 out_path_z
pub fn dumpRangeToFile(
    allocator: std.mem.Allocator,
    mod_start: usize,
    mod_end: usize,
    disk_path: ?[]const u8,
    out_path_z: [*:0]const u8,
    fix_elf: bool,
    from_disk: bool,
) DumpError!DumpResultInfo {
    if (from_disk) {
        const dp = disk_path orelse return error.ModuleNotFound;
        if (dp.len == 0) return error.ModuleNotFound;
        const dp_z = try dupeZ(allocator, dp);
        defer allocator.free(dp_z);
        var info = try dumpDiskToFile(dp_z.ptr, out_path_z);
        info.base = mod_start;
        return info;
    }

    if (mod_start == 0 or mod_end <= mod_start) return error.EmptyRange;
    const total_size = mod_end - mod_start;
    const readable = try collectReadableRanges(allocator, mod_start, mod_end);
    defer allocator.free(readable);

    const out_fd = bionic.open(out_path_z, bionic.O_WRONLY | bionic.O_CREAT | bionic.O_TRUNC, @as(c_uint, 0o644));
    if (out_fd < 0) return error.OpenFailed;
    defer _ = bionic.close(out_fd);

    const chunk_buf = try allocator.alloc(u8, 65536);
    defer allocator.free(chunk_buf);

    var off: usize = 0;
    var readable_bytes: usize = 0;
    var fixed = false;
    while (off < total_size) {
        const cur_len = @min(chunk_buf.len, total_size - off);
        const slice = chunk_buf[0..cur_len];
        readable_bytes += readSafeChunk(mod_start, off, slice, readable);
        if (off == 0 and fix_elf) {
            fixed = fixMemoryElfHeader(slice, total_size);
        }
        if (!writeAllFd(out_fd, slice)) return error.WriteFailed;
        off += cur_len;
    }

    return .{
        .base = mod_start,
        .size = total_size,
        .readable_bytes = readable_bytes,
        .fixed_elf = fixed,
    };
}

/// 将 [mod_start, mod_end) 或磁盘原文件安全转储到内存字节切片
pub fn dumpRangeToBuffer(
    allocator: std.mem.Allocator,
    mod_start: usize,
    mod_end: usize,
    disk_path: ?[]const u8,
    fix_elf: bool,
    from_disk: bool,
) DumpError!DumpBufferResult {
    if (from_disk) {
        const dp = disk_path orelse return error.ModuleNotFound;
        if (dp.len == 0) return error.ModuleNotFound;
        const dp_z = try dupeZ(allocator, dp);
        defer allocator.free(dp_z);
        var res = try dumpDiskToBuffer(allocator, dp_z.ptr);
        res.info.base = mod_start;
        return res;
    }

    if (mod_start == 0 or mod_end <= mod_start) return error.EmptyRange;
    const total_size = mod_end - mod_start;
    if (total_size > MAX_IN_MEMORY_DUMP_SIZE) return error.TooLargeForMemory;

    const readable = try collectReadableRanges(allocator, mod_start, mod_end);
    defer allocator.free(readable);

    const buf = try allocator.alloc(u8, total_size);
    errdefer allocator.free(buf);

    const readable_bytes = readSafeChunk(mod_start, 0, buf, readable);
    const fixed = if (fix_elf) fixMemoryElfHeader(buf, total_size) else false;

    return .{
        .data = buf,
        .info = .{
            .base = mod_start,
            .size = total_size,
            .readable_bytes = readable_bytes,
            .fixed_elf = fixed,
        },
    };
}

test "memory.elf findSymbol on libc" {
    try std.testing.expectEqual(@as(u32, 0x0f8d491f), gnuHash("malloc"));
    try std.testing.expectEqual(@as(u32, 0x0748a8e3), sysvHash("malloc"));
    // 兼容 Linux 宿主机 (libc.so.6) 与 Android (libc.so)
    const sym_addr = findSymbol("libc.so.6", "fopen") orelse findSymbol("libc.so", "fopen") orelse return error.LibcSymbolNotFound;
    const expected = @intFromPtr(bionic.dlsym(bionic.RTLD_DEFAULT, "fopen").?);
    try std.testing.expectEqual(expected, sym_addr);
}
