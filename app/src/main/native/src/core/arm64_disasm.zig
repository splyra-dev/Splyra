//! 纯 Zig AArch64 (ARM64) 反汇编解码器（零外部依赖，支持全 4 ABI 构建与宿主机 zig test）
const std = @import("std");

pub const DecodedInsn = struct {
    addr: u64 = 0,
    raw: u32 = 0,
    mnemonic_buf: [16]u8 = @splat(0),
    mnemonic_len: usize = 0,
    operands_buf: [96]u8 = @splat(0),
    operands_len: usize = 0,
    branch_target: ?u64 = null,
    is_ret: bool = false,

    pub fn mnemonic(self: *const DecodedInsn) []const u8 {
        return self.mnemonic_buf[0..self.mnemonic_len];
    }

    pub fn operands(self: *const DecodedInsn) []const u8 {
        return self.operands_buf[0..self.operands_len];
    }

    pub fn formatText(self: *const DecodedInsn, buf: []u8) []const u8 {
        if (self.operands_len == 0) {
            return std.fmt.bufPrint(buf, "{s}", .{self.mnemonic()}) catch "";
        }
        return std.fmt.bufPrint(buf, "{s} {s}", .{ self.mnemonic(), self.operands() }) catch "";
    }

    fn setMnemonic(self: *DecodedInsn, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(&self.mnemonic_buf, fmt, args) catch return;
        self.mnemonic_len = s.len;
    }

    fn setOperands(self: *DecodedInsn, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(&self.operands_buf, fmt, args) catch return;
        self.operands_len = s.len;
    }
};

fn signExtend(val: u64, comptime bits: u7) i64 {
    const ShiftT = u6;
    const shift: ShiftT = @intCast(64 - @as(u7, bits));
    const signed: i64 = @bitCast(val << shift);
    return signed >> shift;
}

const REG_X = [32][]const u8{
    "x0",  "x1",  "x2",  "x3",  "x4",  "x5",  "x6",  "x7",
    "x8",  "x9",  "x10", "x11", "x12", "x13", "x14", "x15",
    "x16", "x17", "x18", "x19", "x20", "x21", "x22", "x23",
    "x24", "x25", "x26", "x27", "x28", "x29", "x30", "xzr",
};

const REG_W = [32][]const u8{
    "w0",  "w1",  "w2",  "w3",  "w4",  "w5",  "w6",  "w7",
    "w8",  "w9",  "w10", "w11", "w12", "w13", "w14", "w15",
    "w16", "w17", "w18", "w19", "w20", "w21", "w22", "w23",
    "w24", "w25", "w26", "w27", "w28", "w29", "w30", "wzr",
};

const COND_NAMES = [16][]const u8{
    "eq", "ne", "cs", "cc", "mi", "pl", "vs", "vc",
    "hi", "ls", "ge", "lt", "gt", "le", "al", "nv",
};

const SHIFT_NAMES = [4][]const u8{ "lsl", "lsr", "asr", "ror" };
const EXTEND_NAMES = [8][]const u8{ "uxtb", "uxth", "uxtw", "uxtx", "sxtb", "sxth", "sxtw", "sxtx" };

fn gpr(sf: u1, reg: u5, sp_is_31: bool) []const u8 {
    if (reg == 31 and sp_is_31) return if (sf == 1) "sp" else "wsp";
    return if (sf == 1) REG_X[reg] else REG_W[reg];
}

fn fpReg(buf: *[6]u8, prefix: u8, reg: u5) []const u8 {
    return std.fmt.bufPrint(buf, "{c}{d}", .{ prefix, reg }) catch "v0";
}

fn fmtHexSigned(buf: *[32]u8, v: i64) []const u8 {
    if (v < 0) {
        const mag: u64 = @intCast(-%v);
        return if (mag < 10)
            std.fmt.bufPrint(buf, "#-{d}", .{mag}) catch "#0"
        else
            std.fmt.bufPrint(buf, "#-0x{x}", .{mag}) catch "#0";
    }
    const u: u64 = @intCast(v);
    return if (u < 10)
        std.fmt.bufPrint(buf, "#{d}", .{u}) catch "#0"
    else
        std.fmt.bufPrint(buf, "#0x{x}", .{u}) catch "#0";
}

fn fmtMemBaseOff(out: *DecodedInsn, prefix_ops: []const u8, rn: u5, off: i64, suffix: []const u8) void {
    const base = gpr(1, rn, true);
    if (off == 0) {
        out.setOperands("{s}[{s}]{s}", .{ prefix_ops, base, suffix });
    } else {
        var obuf: [32]u8 = undefined;
        const ostr = fmtHexSigned(&obuf, off);
        out.setOperands("{s}[{s}, {s}]{s}", .{ prefix_ops, base, ostr, suffix });
    }
}

fn decodeLogicalImm(n_bit: u1, immr: u6, imms: u6, sf: u1) ?u64 {
    const combined: u7 = (@as(u7, n_bit) << 6) | (~imms & 0x3f);
    if (combined == 0) return null;
    const raw_len: u5 = @intCast(6 - @clz(combined));
    if (raw_len < 1 or (sf == 0 and raw_len > 5)) return null;
    const len: u3 = @intCast(raw_len);
    const levels: u6 = @intCast((@as(u7, 1) << len) - 1);
    const s = imms & levels;
    const r = immr & levels;
    if (s == levels) return null;
    const esize: u7 = @as(u7, 1) << len;
    const welem: u64 = if (s + 1 >= 64) ~@as(u64, 0) else (@as(u64, 1) << @intCast(s + 1)) - 1;
    var rotated: u64 = if (esize == 64)
        std.math.rotr(u64, welem, @as(u6, @intCast(r)))
    else blk: {
        const mask = (@as(u64, 1) << @intCast(esize)) - 1;
        const sr: u6 = @intCast(r % esize);
        const w = welem & mask;
        const lo = w >> sr;
        const hi = (w << @intCast(esize - sr)) & mask;
        const pat = (hi | lo) & mask;
        var rep: u64 = 0;
        var sh: u7 = 0;
        while (sh < 64) : (sh += esize) {
            rep |= pat << @intCast(sh);
        }
        break :blk rep;
    };
    if (sf == 0) rotated &= 0xffffffff;
    return rotated;
}

fn decodeBranchSystem(addr: u64, insn: u32, out: *DecodedInsn) bool {
    // Unconditional branch (immediate): B / BL
    if ((insn & 0x7c00_0000) == 0x1400_0000) {
        const is_bl = (insn >> 31) != 0;
        const imm26: u64 = insn & 0x03ff_ffff;
        const off = signExtend(imm26 << 2, 28);
        const target = addr +% @as(u64, @bitCast(off));
        out.branch_target = target;
        out.setMnemonic("{s}", .{if (is_bl) "bl" else "b"});
        out.setOperands("0x{x}", .{target});
        return true;
    }

    // Conditional branch: B.<cond>
    if ((insn & 0xff00_0010) == 0x5400_0000) {
        const cond: u4 = @truncate(insn & 0xf);
        const imm19: u64 = (insn >> 5) & 0x7ffff;
        const off = signExtend(imm19 << 2, 21);
        const target = addr +% @as(u64, @bitCast(off));
        out.branch_target = target;
        out.setMnemonic("b.{s}", .{COND_NAMES[cond]});
        out.setOperands("0x{x}", .{target});
        return true;
    }

    // Compare & branch: CBZ / CBNZ
    if ((insn & 0x7e00_0000) == 0x3400_0000) {
        const sf: u1 = @truncate(insn >> 31);
        const is_nz = ((insn >> 24) & 1) != 0;
        const imm19: u64 = (insn >> 5) & 0x7ffff;
        const rt: u5 = @truncate(insn & 0x1f);
        const off = signExtend(imm19 << 2, 21);
        const target = addr +% @as(u64, @bitCast(off));
        out.branch_target = target;
        out.setMnemonic("{s}", .{if (is_nz) "cbnz" else "cbz"});
        out.setOperands("{s}, 0x{x}", .{ gpr(sf, rt, false), target });
        return true;
    }

    // Test bit & branch: TBZ / TBNZ
    if ((insn & 0x7e00_0000) == 0x3600_0000) {
        const b5: u6 = @intCast((insn >> 31) & 1);
        const b40: u6 = @intCast((insn >> 19) & 0x1f);
        const bit_num = (b5 << 5) | b40;
        const sf: u1 = if (bit_num >= 32) 1 else 0;
        const is_nz = ((insn >> 24) & 1) != 0;
        const imm14: u64 = (insn >> 5) & 0x3fff;
        const rt: u5 = @truncate(insn & 0x1f);
        const off = signExtend(imm14 << 2, 16);
        const target = addr +% @as(u64, @bitCast(off));
        out.branch_target = target;
        out.setMnemonic("{s}", .{if (is_nz) "tbnz" else "tbz"});
        out.setOperands("{s}, #{d}, 0x{x}", .{ gpr(sf, rt, false), bit_num, target });
        return true;
    }

    // Exception generation: SVC / HVC / SMC / BRK / HLT
    if ((insn & 0xff00_0000) == 0xd400_0000) {
        const imm16: u16 = @truncate((insn >> 5) & 0xffff);
        const opc = (insn >> 21) & 0x7;
        const ll = insn & 0x3;
        if (opc == 0 and ll == 1) {
            out.setMnemonic("svc", .{});
            out.setOperands("#0x{x}", .{imm16});
            return true;
        } else if (opc == 1 and ll == 0) {
            out.setMnemonic("brk", .{});
            out.setOperands("#0x{x}", .{imm16});
            return true;
        } else if (opc == 2 and ll == 0) {
            out.setMnemonic("hlt", .{});
            out.setOperands("#0x{x}", .{imm16});
            return true;
        }
    }

    // Unconditional branch register: BR / BLR / RET / RETAA / RETAB
    if ((insn & 0xff00_0000) == 0xd600_0000) {
        if (insn == 0xd65f_0bff) {
            out.setMnemonic("retaa", .{});
            out.is_ret = true;
            return true;
        }
        if (insn == 0xd65f_0fff) {
            out.setMnemonic("retab", .{});
            out.is_ret = true;
            return true;
        }
        if ((insn & 0xffff_fc1f) == 0xd61f_0000) {
            const rn: u5 = @truncate((insn >> 5) & 0x1f);
            out.setMnemonic("br", .{});
            out.setOperands("{s}", .{gpr(1, rn, false)});
            return true;
        }
        if ((insn & 0xffff_fc1f) == 0xd63f_0000) {
            const rn: u5 = @truncate((insn >> 5) & 0x1f);
            out.setMnemonic("blr", .{});
            out.setOperands("{s}", .{gpr(1, rn, false)});
            return true;
        }
        if ((insn & 0xffff_fc1f) == 0xd65f_0000) {
            const rn: u5 = @truncate((insn >> 5) & 0x1f);
            out.setMnemonic("ret", .{});
            if (rn != 30) out.setOperands("{s}", .{gpr(1, rn, false)});
            out.is_ret = true;
            return true;
        }
    }

    // System instructions (NOP, BTI, PACIASP, DSB, DMB, ISB, MRS, MSR)
    if ((insn & 0xffc0_0000) == 0xd500_0000) {
        switch (insn) {
            0xd503_201f => {
                out.setMnemonic("nop", .{});
                return true;
            },
            0xd503_203f => {
                out.setMnemonic("yield", .{});
                return true;
            },
            0xd503_205f => {
                out.setMnemonic("wfe", .{});
                return true;
            },
            0xd503_207f => {
                out.setMnemonic("wfi", .{});
                return true;
            },
            0xd503_233f => {
                out.setMnemonic("paciasp", .{});
                return true;
            },
            0xd503_237f => {
                out.setMnemonic("pacibsp", .{});
                return true;
            },
            0xd503_23bf => {
                out.setMnemonic("autiasp", .{});
                return true;
            },
            0xd503_23ff => {
                out.setMnemonic("autibsp", .{});
                return true;
            },
            else => {},
        }
        if ((insn & 0xffff_ff3f) == 0xd503_241f) {
            const crm_op2 = (insn >> 5) & 0x7;
            out.setMnemonic("bti", .{});
            switch (crm_op2) {
                2 => out.setOperands("c", .{}),
                4 => out.setOperands("j", .{}),
                6 => out.setOperands("jc", .{}),
                else => {},
            }
            return true;
        }
        if ((insn & 0xffff_f0ff) == 0xd503_309f) {
            out.setMnemonic("dsb", .{});
            out.setOperands("#{d}", .{(insn >> 8) & 0xf});
            return true;
        }
        if ((insn & 0xffff_f0ff) == 0xd503_30bf) {
            out.setMnemonic("dmb", .{});
            out.setOperands("#{d}", .{(insn >> 8) & 0xf});
            return true;
        }
        if ((insn & 0xffff_f0ff) == 0xd503_30df) {
            out.setMnemonic("isb", .{});
            return true;
        }
        if ((insn & 0xfff0_0000) == 0xd530_0000 or (insn & 0xfff0_0000) == 0xd510_0000) {
            const is_mrs = ((insn >> 21) & 1) != 0;
            const rt: u5 = @truncate(insn & 0x1f);
            const sys_id = (insn >> 5) & 0x7fff;
            const sys_name: ?[]const u8 = switch (sys_id) {
                0x5e82 => "tpidr_el0",
                0x5e83 => "tpidrro_el0",
                0x5a10 => "nzcv",
                0x5a20 => "fpcr",
                0x5a21 => "fpsr",
                else => null,
            };
            out.setMnemonic("{s}", .{if (is_mrs) "mrs" else "msr"});
            if (sys_name) |sn| {
                if (is_mrs) out.setOperands("{s}, {s}", .{ gpr(1, rt, false), sn }) else out.setOperands("{s}, {s}", .{ sn, gpr(1, rt, false) });
            } else {
                const s_op0 = 2 + ((insn >> 19) & 1);
                const s_op1 = (insn >> 16) & 7;
                const s_crn = (insn >> 12) & 0xf;
                const s_crm = (insn >> 8) & 0xf;
                const s_op2 = (insn >> 5) & 7;
                if (is_mrs) {
                    out.setOperands("{s}, s{d}_{d}_c{d}_c{d}_{d}", .{ gpr(1, rt, false), s_op0, s_op1, s_crn, s_crm, s_op2 });
                } else {
                    out.setOperands("s{d}_{d}_c{d}_c{d}_{d}, {s}", .{ s_op0, s_op1, s_crn, s_crm, s_op2, gpr(1, rt, false) });
                }
            }
            return true;
        }
    }

    return false;
}

fn decodeDataProcImm(addr: u64, insn: u32, out: *DecodedInsn) bool {
    const op0: u3 = @truncate((insn >> 23) & 0x7);

    // PC-rel addressing: ADR / ADRP
    if ((op0 & 0b110) == 0b000) {
        const is_adrp = (insn >> 31) != 0;
        const immlo: u64 = (insn >> 29) & 0x3;
        const immhi: u64 = (insn >> 5) & 0x7ffff;
        const rd: u5 = @truncate(insn & 0x1f);
        const imm21 = (immhi << 2) | immlo;
        const off = if (is_adrp) signExtend(imm21 << 12, 33) else signExtend(imm21, 21);
        const base = if (is_adrp) (addr & ~@as(u64, 0xfff)) else addr;
        const target = base +% @as(u64, @bitCast(off));
        out.branch_target = target;
        out.setMnemonic("{s}", .{if (is_adrp) "adrp" else "adr"});
        out.setOperands("{s}, 0x{x}", .{ gpr(1, rd, false), target });
        return true;
    }

    // Add / Subtract (immediate)
    if (op0 == 0b010 or op0 == 0b011) {
        const sf: u1 = @truncate(insn >> 31);
        const is_sub = ((insn >> 30) & 1) != 0;
        const s_flag = ((insn >> 29) & 1) != 0;
        const sh = ((insn >> 22) & 1) != 0;
        const imm12: u64 = (insn >> 10) & 0xfff;
        const rn: u5 = @truncate((insn >> 5) & 0x1f);
        const rd: u5 = @truncate(insn & 0x1f);

        if (s_flag and rd == 31) {
            out.setMnemonic("{s}", .{if (is_sub) "cmp" else "cmn"});
            if (sh) {
                out.setOperands("{s}, #0x{x}, lsl #12", .{ gpr(sf, rn, true), imm12 });
            } else {
                out.setOperands("{s}, #0x{x}", .{ gpr(sf, rn, true), imm12 });
            }
            return true;
        }
        if (!is_sub and !s_flag and !sh and imm12 == 0 and (rd == 31 or rn == 31)) {
            out.setMnemonic("mov", .{});
            out.setOperands("{s}, {s}", .{ gpr(sf, rd, true), gpr(sf, rn, true) });
            return true;
        }

        const mnem = switch (@as(u2, @truncate(insn >> 29))) {
            0b00 => "add",
            0b01 => "adds",
            0b10 => "sub",
            0b11 => "subs",
        };
        out.setMnemonic("{s}", .{mnem});
        const dst = gpr(sf, rd, !s_flag);
        const src = gpr(sf, rn, true);
        if (sh) {
            out.setOperands("{s}, {s}, #0x{x}, lsl #12", .{ dst, src, imm12 });
        } else if (imm12 < 10) {
            out.setOperands("{s}, {s}, #{d}", .{ dst, src, imm12 });
        } else {
            out.setOperands("{s}, {s}, #0x{x}", .{ dst, src, imm12 });
        }
        return true;
    }

    // Logical (immediate)
    if (op0 == 0b100) {
        const sf: u1 = @truncate(insn >> 31);
        const opc: u2 = @truncate(insn >> 29);
        const n_bit: u1 = @truncate(insn >> 22);
        const immr: u6 = @truncate(insn >> 16);
        const imms: u6 = @truncate(insn >> 10);
        const rn: u5 = @truncate((insn >> 5) & 0x1f);
        const rd: u5 = @truncate(insn & 0x1f);
        const imm = decodeLogicalImm(n_bit, immr, imms, sf) orelse return false;

        if (opc == 0b11 and rd == 31) {
            out.setMnemonic("tst", .{});
            out.setOperands("{s}, #0x{x}", .{ gpr(sf, rn, false), imm });
            return true;
        }
        if (opc == 0b01 and rn == 31) {
            out.setMnemonic("mov", .{});
            out.setOperands("{s}, #0x{x}", .{ gpr(sf, rd, true), imm });
            return true;
        }
        const mnems = [4][]const u8{ "and", "orr", "eor", "ands" };
        out.setMnemonic("{s}", .{mnems[opc]});
        out.setOperands("{s}, {s}, #0x{x}", .{ gpr(sf, rd, opc != 0b11), gpr(sf, rn, false), imm });
        return true;
    }

    // Move wide (immediate): MOVN / MOVZ / MOVK
    if (op0 == 0b101) {
        const sf: u1 = @truncate(insn >> 31);
        const opc: u2 = @truncate(insn >> 29);
        const hw: u2 = @truncate(insn >> 21);
        const imm16: u64 = (insn >> 5) & 0xffff;
        const rd: u5 = @truncate(insn & 0x1f);
        const shift: u6 = @as(u6, hw) * 16;

        if (opc == 0b10) {
            if (imm16 == 0 and hw != 0) {
                out.setMnemonic("movz", .{});
            } else {
                const val = imm16 << shift;
                out.setMnemonic("mov", .{});
                if (val < 10) out.setOperands("{s}, #{d}", .{ gpr(sf, rd, false), val }) else out.setOperands("{s}, #0x{x}", .{ gpr(sf, rd, false), val });
                return true;
            }
        } else if (opc == 0b00) {
            const val = ~(imm16 << shift);
            const masked = if (sf == 0) val & 0xffff_ffff else val;
            out.setMnemonic("mov", .{});
            out.setOperands("{s}, #0x{x}", .{ gpr(sf, rd, false), masked });
            return true;
        } else if (opc == 0b11) {
            out.setMnemonic("movk", .{});
        } else {
            return false;
        }

        if (shift == 0) {
            out.setOperands("{s}, #0x{x}", .{ gpr(sf, rd, false), imm16 });
        } else {
            out.setOperands("{s}, #0x{x}, lsl #{d}", .{ gpr(sf, rd, false), imm16, shift });
        }
        return true;
    }

    // Bitfield: SBFM / BFM / UBFM
    if (op0 == 0b110) {
        const sf: u1 = @truncate(insn >> 31);
        const opc: u2 = @truncate(insn >> 29);
        const immr: u6 = @truncate(insn >> 16);
        const imms: u6 = @truncate(insn >> 10);
        const rn: u5 = @truncate((insn >> 5) & 0x1f);
        const rd: u5 = @truncate(insn & 0x1f);
        const top_bit: u6 = if (sf == 1) 63 else 31;
        const reg_bits: u7 = if (sf == 1) 64 else 32;

        if (opc == 0b10) {
            if (imms == top_bit) {
                out.setMnemonic("lsr", .{});
                out.setOperands("{s}, {s}, #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), immr });
                return true;
            }
            if (imms + 1 == immr) {
                const lsl_amt = reg_bits - immr;
                out.setMnemonic("lsl", .{});
                out.setOperands("{s}, {s}, #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), lsl_amt });
                return true;
            }
            if (immr == 0 and imms == 7) {
                out.setMnemonic("uxtb", .{});
                out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), gpr(0, rn, false) });
                return true;
            }
            if (immr == 0 and imms == 15) {
                out.setMnemonic("uxth", .{});
                out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), gpr(0, rn, false) });
                return true;
            }
            if (imms >= immr) {
                out.setMnemonic("ubfx", .{});
                out.setOperands("{s}, {s}, #{d}, #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), immr, @as(u7, imms) - immr + 1 });
                return true;
            }
        } else if (opc == 0b00) {
            if (imms == top_bit) {
                out.setMnemonic("asr", .{});
                out.setOperands("{s}, {s}, #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), immr });
                return true;
            }
            if (immr == 0 and imms == 7) {
                out.setMnemonic("sxtb", .{});
                out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), gpr(0, rn, false) });
                return true;
            }
            if (immr == 0 and imms == 15) {
                out.setMnemonic("sxth", .{});
                out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), gpr(0, rn, false) });
                return true;
            }
            if (sf == 1 and immr == 0 and imms == 31) {
                out.setMnemonic("sxtw", .{});
                out.setOperands("{s}, {s}", .{ gpr(1, rd, false), gpr(0, rn, false) });
                return true;
            }
            if (imms >= immr) {
                out.setMnemonic("sbfx", .{});
                out.setOperands("{s}, {s}, #{d}, #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), immr, @as(u7, imms) - immr + 1 });
                return true;
            }
        }
        const bmnems = [3][]const u8{ "sbfm", "bfm", "ubfm" };
        if (opc < 3) {
            out.setMnemonic("{s}", .{bmnems[opc]});
            out.setOperands("{s}, {s}, #{d}, #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), immr, imms });
            return true;
        }
    }

    // Extract: EXTR / ROR
    if (op0 == 0b111) {
        const sf: u1 = @truncate(insn >> 31);
        const rm: u5 = @truncate((insn >> 16) & 0x1f);
        const imms: u6 = @truncate(insn >> 10);
        const rn: u5 = @truncate((insn >> 5) & 0x1f);
        const rd: u5 = @truncate(insn & 0x1f);
        if (rn == rm) {
            out.setMnemonic("ror", .{});
            out.setOperands("{s}, {s}, #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), imms });
        } else {
            out.setMnemonic("extr", .{});
            out.setOperands("{s}, {s}, {s}, #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false), imms });
        }
        return true;
    }

    return false;
}

fn decodeLoadStore(addr: u64, insn: u32, out: *DecodedInsn) bool {
    const op0: u4 = @truncate(insn >> 28);
    const op1: u1 = @truncate(insn >> 26);
    const op2: u2 = @truncate(insn >> 23);

    // Load/Store Exclusive / Ordered (LDXR, STXR, LDAXR, STLXR, LDAR, STLR)
    if ((insn & 0x3f00_0000) == 0x0800_0000) {
        const size: u2 = @truncate(insn >> 30);
        const is_load = ((insn >> 22) & 1) != 0;
        const o2 = ((insn >> 23) & 1) != 0;
        const o1 = ((insn >> 21) & 1) != 0;
        const o0 = ((insn >> 15) & 1) != 0;
        const rs: u5 = @truncate((insn >> 16) & 0x1f);
        const rn: u5 = @truncate((insn >> 5) & 0x1f);
        const rt: u5 = @truncate(insn & 0x1f);
        const sf: u1 = if (size == 3) 1 else 0;
        const sfx: []const u8 = switch (size) {
            0 => "b",
            1 => "h",
            else => "",
        };

        if (!o2 and !o1) {
            const acq_rel = if (o0) (if (is_load) "a" else "l") else "";
            if (is_load) {
                out.setMnemonic("ld{s}xr{s}", .{ acq_rel, sfx });
                out.setOperands("{s}, [{s}]", .{ gpr(sf, rt, false), gpr(1, rn, true) });
            } else {
                out.setMnemonic("st{s}xr{s}", .{ acq_rel, sfx });
                out.setOperands("{s}, {s}, [{s}]", .{ gpr(0, rs, false), gpr(sf, rt, false), gpr(1, rn, true) });
            }
            return true;
        }
        if (o2 and !o1 and o0) {
            out.setMnemonic("{s}{s}", .{ if (is_load) "ldar" else "stlr", sfx });
            out.setOperands("{s}, [{s}]", .{ gpr(sf, rt, false), gpr(1, rn, true) });
            return true;
        }
        return false;
    }

    // Load register (literal)
    if ((op0 & 0b0011) == 0b0001 and (op2 & 0b10) == 0) {
        const opc: u2 = @truncate(insn >> 30);
        const imm19: u64 = (insn >> 5) & 0x7ffff;
        const rt: u5 = @truncate(insn & 0x1f);
        const off = signExtend(imm19 << 2, 21);
        const target = addr +% @as(u64, @bitCast(off));
        out.branch_target = target;
        if (op1 == 0) {
            if (opc == 0b10) {
                out.setMnemonic("ldrsw", .{});
                out.setOperands("{s}, 0x{x}", .{ gpr(1, rt, false), target });
            } else {
                out.setMnemonic("ldr", .{});
                out.setOperands("{s}, 0x{x}", .{ gpr(if (opc == 1) 1 else 0, rt, false), target });
            }
            return true;
        } else {
            const fch: u8 = switch (opc) {
                0 => 's',
                1 => 'd',
                2 => 'q',
                else => return false,
            };
            var rbuf: [6]u8 = undefined;
            out.setMnemonic("ldr", .{});
            out.setOperands("{s}, 0x{x}", .{ fpReg(&rbuf, fch, rt), target });
            return true;
        }
    }

    // Load/Store Pair (STP / LDP)
    if ((op0 & 0b0011) == 0b0010) {
        const opc: u2 = @truncate(insn >> 30);
        const mode: u2 = @truncate((insn >> 23) & 0x3);
        const is_load = ((insn >> 22) & 1) != 0;
        const imm7: u64 = (insn >> 15) & 0x7f;
        const rt2: u5 = @truncate((insn >> 10) & 0x1f);
        const rn: u5 = @truncate((insn >> 5) & 0x1f);
        const rt: u5 = @truncate(insn & 0x1f);
        if (mode == 0) return false;

        var pre_ops_buf: [24]u8 = undefined;
        var scale: i64 = 4;
        if (op1 == 0) {
            const sf: u1 = if (opc == 0b10) 1 else 0;
            scale = if (sf == 1) 8 else 4;
            const mn = if (is_load) (if (opc == 0b01) "ldpsw" else "ldp") else "stp";
            out.setMnemonic("{s}", .{mn});
            const pre = std.fmt.bufPrint(&pre_ops_buf, "{s}, {s}, ", .{ gpr(sf, rt, false), gpr(sf, rt2, false) }) catch return false;
            const off = signExtend(imm7, 7) * scale;
            switch (mode) {
                0b01 => {
                    var ob: [32]u8 = undefined;
                    out.setOperands("{s}[{s}], {s}", .{ pre, gpr(1, rn, true), fmtHexSigned(&ob, off) });
                },
                0b10 => fmtMemBaseOff(out, pre, rn, off, ""),
                0b11 => fmtMemBaseOff(out, pre, rn, off, "!"),
                else => return false,
            }
            return true;
        } else {
            const fch: u8 = switch (opc) {
                0 => 's',
                1 => 'd',
                2 => 'q',
                else => return false,
            };
            scale = switch (opc) {
                0 => 4,
                1 => 8,
                else => 16,
            };
            out.setMnemonic("{s}", .{if (is_load) "ldp" else "stp"});
            var b1: [6]u8 = undefined;
            var b2: [6]u8 = undefined;
            const pre = std.fmt.bufPrint(&pre_ops_buf, "{s}, {s}, ", .{ fpReg(&b1, fch, rt), fpReg(&b2, fch, rt2) }) catch return false;
            const off = signExtend(imm7, 7) * scale;
            switch (mode) {
                0b01 => {
                    var ob: [32]u8 = undefined;
                    out.setOperands("{s}[{s}], {s}", .{ pre, gpr(1, rn, true), fmtHexSigned(&ob, off) });
                },
                0b10 => fmtMemBaseOff(out, pre, rn, off, ""),
                0b11 => fmtMemBaseOff(out, pre, rn, off, "!"),
                else => return false,
            }
            return true;
        }
    }

    // Single register Load/Store: unsigned imm, unscaled, pre/post index, register offset
    if ((op0 & 0b0011) == 0b0011) {
        const size: u2 = @truncate(insn >> 30);
        const opc: u2 = @truncate(insn >> 22);
        const is_unsigned = ((insn >> 24) & 1) != 0;
        const rn: u5 = @truncate((insn >> 5) & 0x1f);
        const rt: u5 = @truncate(insn & 0x1f);

        // Determine mnemonic & target register formatting
        var rt_buf: [6]u8 = undefined;
        var rt_name: []const u8 = "";
        var shift_bytes: u3 = size;
        var is_unscaled_capable = false;
        var base_mnem: []const u8 = "";

        if (op1 == 0) {
            const is_load = opc != 0;
            const is_signed_load = opc >= 2;
            const sf: u1 = if (size == 3 or opc == 2) 1 else 0;
            rt_name = gpr(sf, rt, false);
            is_unscaled_capable = true;
            base_mnem = switch (size) {
                0 => if (!is_load) "strb" else if (is_signed_load) "ldrsb" else "ldrb",
                1 => if (!is_load) "strh" else if (is_signed_load) "ldrsh" else "ldrh",
                2 => if (!is_load) "str" else if (is_signed_load) "ldrsw" else "ldr",
                3 => if (!is_load) "str" else "ldr",
            };
        } else {
            const is_load = (opc & 1) != 0;
            const scale_sel: u3 = if ((opc & 2) != 0 and size == 0) 4 else size;
            shift_bytes = @intCast(scale_sel);
            const fch: u8 = switch (scale_sel) {
                0 => 'b',
                1 => 'h',
                2 => 's',
                3 => 'd',
                else => 'q',
            };
            rt_name = fpReg(&rt_buf, fch, rt);
            base_mnem = if (is_load) "ldr" else "str";
        }

        var pre_buf: [16]u8 = undefined;
        const pre = std.fmt.bufPrint(&pre_buf, "{s}, ", .{rt_name}) catch return false;

        if (is_unsigned) {
            const imm12: u64 = (insn >> 10) & 0xfff;
            const off: i64 = @intCast(imm12 << shift_bytes);
            out.setMnemonic("{s}", .{base_mnem});
            fmtMemBaseOff(out, pre, rn, off, "");
            return true;
        }

        const bit21 = ((insn >> 21) & 1) != 0;
        const low2: u2 = @truncate((insn >> 10) & 0x3);
        if (!bit21) {
            const imm9: u64 = (insn >> 12) & 0x1ff;
            const off = signExtend(imm9, 9);
            switch (low2) {
                0b00 => {
                    if (is_unscaled_capable) {
                        // ldurb/sturb/ldur/stur
                        if (std.mem.eql(u8, base_mnem, "ldr")) out.setMnemonic("ldur", .{}) else if (std.mem.eql(u8, base_mnem, "str")) out.setMnemonic("stur", .{}) else if (std.mem.startsWith(u8, base_mnem, "ldr")) out.setMnemonic("ldur{s}", .{base_mnem[3..]}) else out.setMnemonic("stur{s}", .{base_mnem[3..]});
                    } else {
                        out.setMnemonic("ldur", .{});
                        if (std.mem.eql(u8, base_mnem, "str")) out.setMnemonic("stur", .{});
                    }
                    fmtMemBaseOff(out, pre, rn, off, "");
                    return true;
                },
                0b01 => {
                    var ob: [32]u8 = undefined;
                    out.setMnemonic("{s}", .{base_mnem});
                    out.setOperands("{s}[{s}], {s}", .{ pre, gpr(1, rn, true), fmtHexSigned(&ob, off) });
                    return true;
                },
                0b11 => {
                    out.setMnemonic("{s}", .{base_mnem});
                    fmtMemBaseOff(out, pre, rn, off, "!");
                    return true;
                },
                else => return false,
            }
        } else if (low2 == 0b10) {
            const rm: u5 = @truncate((insn >> 16) & 0x1f);
            const option: u3 = @truncate((insn >> 13) & 0x7);
            const s_bit = ((insn >> 12) & 1) != 0;
            out.setMnemonic("{s}", .{base_mnem});
            const rm_sf: u1 = if ((option & 0b011) == 0b011) 1 else 0;
            const ext_name = if (option == 0b011) "lsl" else EXTEND_NAMES[option];
            if (option == 0b011 and !s_bit) {
                out.setOperands("{s}[{s}, {s}]", .{ pre, gpr(1, rn, true), gpr(1, rm, false) });
            } else {
                const amt: u8 = if (s_bit) shift_bytes else 0;
                out.setOperands("{s}[{s}, {s}, {s} #{d}]", .{ pre, gpr(1, rn, true), gpr(rm_sf, rm, false), ext_name, amt });
            }
            return true;
        }
    }

    return false;
}

fn decodeDataProcReg(insn: u32, out: *DecodedInsn) bool {
    const sf: u1 = @truncate(insn >> 31);
    const op0: u1 = @truncate((insn >> 30) & 1);
    const op1: u1 = @truncate((insn >> 28) & 1);
    const op2: u4 = @truncate((insn >> 21) & 0xf);
    const rm: u5 = @truncate((insn >> 16) & 0x1f);
    const rn: u5 = @truncate((insn >> 5) & 0x1f);
    const rd: u5 = @truncate(insn & 0x1f);

    // Logical (shifted register)
    if (op1 == 0 and (op2 & 0b1000) == 0) {
        const opc: u2 = @truncate(insn >> 29);
        const n_flag = ((insn >> 21) & 1) != 0;
        const shift_t: u2 = @truncate(insn >> 22);
        const imm6: u6 = @truncate((insn >> 10) & 0x3f);

        if (opc == 0b01 and !n_flag and shift_t == 0 and imm6 == 0 and rn == 31) {
            out.setMnemonic("mov", .{});
            out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rm, false) });
            return true;
        }
        if (opc == 0b01 and n_flag and rn == 31) {
            out.setMnemonic("mvn", .{});
            if (imm6 == 0 and shift_t == 0) {
                out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rm, false) });
            } else {
                out.setOperands("{s}, {s}, {s} #{d}", .{ gpr(sf, rd, false), gpr(sf, rm, false), SHIFT_NAMES[shift_t], imm6 });
            }
            return true;
        }
        if (opc == 0b11 and !n_flag and rd == 31) {
            out.setMnemonic("tst", .{});
            if (imm6 == 0 and shift_t == 0) {
                out.setOperands("{s}, {s}", .{ gpr(sf, rn, false), gpr(sf, rm, false) });
            } else {
                out.setOperands("{s}, {s}, {s} #{d}", .{ gpr(sf, rn, false), gpr(sf, rm, false), SHIFT_NAMES[shift_t], imm6 });
            }
            return true;
        }

        const idx = (@as(u3, opc) << 1) | @intFromBool(n_flag);
        const mnems = [8][]const u8{ "and", "bic", "orr", "orn", "eor", "eon", "ands", "bics" };
        out.setMnemonic("{s}", .{mnems[idx]});
        if (imm6 == 0 and shift_t == 0) {
            out.setOperands("{s}, {s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false) });
        } else {
            out.setOperands("{s}, {s}, {s}, {s} #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false), SHIFT_NAMES[shift_t], imm6 });
        }
        return true;
    }

    // Add/Subtract (shifted register)
    if (op1 == 0 and (op2 & 0b1001) == 0b1000) {
        const is_sub = ((insn >> 30) & 1) != 0;
        const s_flag = ((insn >> 29) & 1) != 0;
        const shift_t: u2 = @truncate(insn >> 22);
        const imm6: u6 = @truncate((insn >> 10) & 0x3f);
        if (shift_t == 3) return false;

        if (s_flag and rd == 31) {
            out.setMnemonic("{s}", .{if (is_sub) "cmp" else "cmn"});
            if (imm6 == 0 and shift_t == 0) {
                out.setOperands("{s}, {s}", .{ gpr(sf, rn, false), gpr(sf, rm, false) });
            } else {
                out.setOperands("{s}, {s}, {s} #{d}", .{ gpr(sf, rn, false), gpr(sf, rm, false), SHIFT_NAMES[shift_t], imm6 });
            }
            return true;
        }
        if (is_sub and rn == 31) {
            out.setMnemonic("{s}", .{if (s_flag) "negs" else "neg"});
            if (imm6 == 0 and shift_t == 0) {
                out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rm, false) });
            } else {
                out.setOperands("{s}, {s}, {s} #{d}", .{ gpr(sf, rd, false), gpr(sf, rm, false), SHIFT_NAMES[shift_t], imm6 });
            }
            return true;
        }
        const mn = switch (@as(u2, @truncate(insn >> 29))) {
            0b00 => "add",
            0b01 => "adds",
            0b10 => "sub",
            0b11 => "subs",
        };
        out.setMnemonic("{s}", .{mn});
        if (imm6 == 0 and shift_t == 0) {
            out.setOperands("{s}, {s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false) });
        } else {
            out.setOperands("{s}, {s}, {s}, {s} #{d}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false), SHIFT_NAMES[shift_t], imm6 });
        }
        return true;
    }

    // Add/Subtract (extended register)
    if (op1 == 0 and (op2 & 0b1001) == 0b1001) {
        const is_sub = ((insn >> 30) & 1) != 0;
        const s_flag = ((insn >> 29) & 1) != 0;
        const option: u3 = @truncate((insn >> 13) & 0x7);
        const imm3: u3 = @truncate((insn >> 10) & 0x7);
        if (imm3 > 4) return false;
        const mn = switch (@as(u2, @truncate(insn >> 29))) {
            0b00 => "add",
            0b01 => "adds",
            0b10 => "sub",
            0b11 => "subs",
        };
        const rm_sf: u1 = if ((option & 0b011) == 0b011) sf else 0;
        if (s_flag and rd == 31) {
            out.setMnemonic("{s}", .{if (is_sub) "cmp" else "cmn"});
            if (imm3 == 0) {
                out.setOperands("{s}, {s}, {s}", .{ gpr(sf, rn, true), gpr(rm_sf, rm, false), EXTEND_NAMES[option] });
            } else {
                out.setOperands("{s}, {s}, {s} #{d}", .{ gpr(sf, rn, true), gpr(rm_sf, rm, false), EXTEND_NAMES[option], imm3 });
            }
            return true;
        }
        out.setMnemonic("{s}", .{mn});
        if (imm3 == 0) {
            out.setOperands("{s}, {s}, {s}, {s}", .{ gpr(sf, rd, !s_flag), gpr(sf, rn, true), gpr(rm_sf, rm, false), EXTEND_NAMES[option] });
        } else {
            out.setOperands("{s}, {s}, {s}, {s} #{d}", .{ gpr(sf, rd, !s_flag), gpr(sf, rn, true), gpr(rm_sf, rm, false), EXTEND_NAMES[option], imm3 });
        }
        return true;
    }

    // Data-processing (2 source): UDIV / SDIV / LSLV / LSRV / ASRV / RORV
    if (op1 == 1 and op0 == 0 and op2 == 0b0110) {
        const opcode: u6 = @truncate((insn >> 10) & 0x3f);
        const mn: []const u8 = switch (opcode) {
            0b000010 => "udiv",
            0b000011 => "sdiv",
            0b001000 => "lsl",
            0b001001 => "lsr",
            0b001010 => "asr",
            0b001011 => "ror",
            else => return false,
        };
        out.setMnemonic("{s}", .{mn});
        out.setOperands("{s}, {s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false) });
        return true;
    }

    // Data-processing (1 source): RBIT / REV / CLZ / CLS
    if (op1 == 1 and op0 == 1 and op2 == 0b0110) {
        const opcode: u6 = @truncate((insn >> 10) & 0x3f);
        if (rm != 0) return false;
        const mn: []const u8 = switch (opcode) {
            0b000000 => "rbit",
            0b000001 => "rev16",
            0b000010 => if (sf == 1) "rev32" else "rev",
            0b000011 => if (sf == 1) "rev" else return false,
            0b000100 => "clz",
            0b000101 => "cls",
            else => return false,
        };
        out.setMnemonic("{s}", .{mn});
        out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rn, false) });
        return true;
    }

    // Conditional select: CSEL / CSINC / CSINV / CSNEG (with CSET / CSETM aliases)
    if (op1 == 1 and op2 == 0b0100) {
        const cond: u4 = @truncate((insn >> 12) & 0xf);
        const op2_sel: u2 = @truncate((insn >> 10) & 0x3);
        const is_s = ((insn >> 29) & 1) != 0;
        if (is_s) return false;
        if (op0 == 0 and op2_sel == 0b01 and rn == 31 and rm == 31) {
            out.setMnemonic("cset", .{});
            out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), COND_NAMES[cond ^ 1] });
            return true;
        }
        if (op0 == 1 and op2_sel == 0b00 and rn == 31 and rm == 31) {
            out.setMnemonic("csetm", .{});
            out.setOperands("{s}, {s}", .{ gpr(sf, rd, false), COND_NAMES[cond ^ 1] });
            return true;
        }
        const mn: []const u8 = switch ((@as(u3, op0) << 2) | op2_sel) {
            0b000 => "csel",
            0b001 => "csinc",
            0b100 => "csinv",
            0b101 => "csneg",
            else => return false,
        };
        out.setMnemonic("{s}", .{mn});
        out.setOperands("{s}, {s}, {s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false), COND_NAMES[cond] });
        return true;
    }

    // Data-processing (3 source): MADD / MSUB / MUL / SMADDL / UMADDL
    if (op1 == 1 and (op2 & 0b1000) != 0) {
        const op31: u3 = @truncate((insn >> 21) & 0x7);
        const o0 = ((insn >> 15) & 1) != 0;
        const ra: u5 = @truncate((insn >> 10) & 0x1f);
        if (op31 == 0) {
            if (ra == 31) {
                out.setMnemonic("{s}", .{if (o0) "mneg" else "mul"});
                out.setOperands("{s}, {s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false) });
            } else {
                out.setMnemonic("{s}", .{if (o0) "msub" else "madd"});
                out.setOperands("{s}, {s}, {s}, {s}", .{ gpr(sf, rd, false), gpr(sf, rn, false), gpr(sf, rm, false), gpr(sf, ra, false) });
            }
            return true;
        }
        if (sf == 1 and (op31 == 1 or op31 == 5)) {
            const is_u = op31 == 5;
            if (ra == 31) {
                out.setMnemonic("{s}", .{if (is_u) (if (o0) "umnegl" else "umull") else (if (o0) "smnegl" else "smull")});
                out.setOperands("{s}, {s}, {s}", .{ gpr(1, rd, false), gpr(0, rn, false), gpr(0, rm, false) });
            } else {
                out.setMnemonic("{s}", .{if (is_u) (if (o0) "umsubl" else "umaddl") else (if (o0) "smsubl" else "smaddl")});
                out.setOperands("{s}, {s}, {s}, {s}", .{ gpr(1, rd, false), gpr(0, rn, false), gpr(0, rm, false), gpr(1, ra, false) });
            }
            return true;
        }
    }

    return false;
}

/// 解码单条 32 位小端序 AArch64 指令
pub fn decode(addr: u64, insn: u32) DecodedInsn {
    var out = DecodedInsn{ .addr = addr, .raw = insn };
    const op0: u4 = @truncate((insn >> 25) & 0xf);

    const ok = switch (op0) {
        0b1000, 0b1001 => decodeDataProcImm(addr, insn, &out),
        0b1010, 0b1011 => decodeBranchSystem(addr, insn, &out),
        0b0100, 0b0110, 0b1100, 0b1110 => decodeLoadStore(addr, insn, &out),
        0b0101, 0b1101 => decodeDataProcReg(insn, &out),
        else => false,
    };

    if (!ok) {
        out.setMnemonic(".inst", .{});
        out.setOperands("0x{x:0>8}", .{insn});
    }
    return out;
}

test "arm64_disasm representative instructions" {
    const Case = struct {
        addr: u64,
        insn: u32,
        expected: []const u8,
        ret: bool = false,
        target: ?u64 = null,
    };
    const cases = [_]Case{
        .{ .addr = 0x1000, .insn = 0xd503201f, .expected = "nop" },
        .{ .addr = 0x1004, .insn = 0xd65f03c0, .expected = "ret", .ret = true },
        .{ .addr = 0x1008, .insn = 0xa9be7bfd, .expected = "stp x29, x30, [sp, #-0x20]!" },
        .{ .addr = 0x100c, .insn = 0x910003fd, .expected = "mov x29, sp" },
        .{ .addr = 0x1010, .insn = 0xa8c27bfd, .expected = "ldp x29, x30, [sp], #0x20" },
        .{ .addr = 0x1014, .insn = 0x90000080, .expected = "adrp x0, 0x11000", .target = 0x11000 },
        .{ .addr = 0x1018, .insn = 0x91088000, .expected = "add x0, x0, #0x220" },
        .{ .addr = 0x101c, .insn = 0x94000010, .expected = "bl 0x105c", .target = 0x105c },
        .{ .addr = 0x1020, .insn = 0x54000081, .expected = "b.ne 0x1030", .target = 0x1030 },
        .{ .addr = 0x1024, .insn = 0xb4000040, .expected = "cbz x0, 0x102c", .target = 0x102c },
        .{ .addr = 0x1028, .insn = 0x52800020, .expected = "mov w0, #1" },
        .{ .addr = 0x102c, .insn = 0xd2800020, .expected = "mov x0, #1" },
        .{ .addr = 0x1030, .insn = 0xaa0103e0, .expected = "mov x0, x1" },
        .{ .addr = 0x1034, .insn = 0xeb01001f, .expected = "cmp x0, x1" },
        .{ .addr = 0x1038, .insn = 0x1a9f17e0, .expected = "cset w0, eq" },
        .{ .addr = 0x103c, .insn = 0x9b017c00, .expected = "mul x0, x0, x1" },
        .{ .addr = 0x1040, .insn = 0x9ac10800, .expected = "udiv x0, x0, x1" },
        .{ .addr = 0x1044, .insn = 0xf9400401, .expected = "ldr x1, [x0, #8]" },
        .{ .addr = 0x1048, .insn = 0xf90003e0, .expected = "str x0, [sp]" },
        .{ .addr = 0x104c, .insn = 0xd4000001, .expected = "svc #0x0" },
        .{ .addr = 0x1050, .insn = 0xffffffff, .expected = ".inst 0xffffffff" },
    };

    var buf: [128]u8 = undefined;
    for (cases) |c| {
        const d = decode(c.addr, c.insn);
        const text = d.formatText(&buf);
        try std.testing.expectEqualStrings(c.expected, text);
        try std.testing.expectEqual(c.ret, d.is_ret);
        try std.testing.expectEqual(c.target, d.branch_target);
    }
}
