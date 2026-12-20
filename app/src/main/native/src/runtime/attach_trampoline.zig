//! Frida 风格无签名 Native.attach 跳板池（ARM64 / x86_64）：
//! - 进入原函数前保存参数寄存器，短暂加锁运行 Lua onEnter(args, ctx) 并解锁；
//! - 原函数在全局 LuaJIT 锁外全速运行，不阻塞其他线程；
//! - 若设置了 onLeave，则在返回路径拦截返回值并加锁运行 onLeave(retval, ctx)。
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const lua_engine = @import("lua_engine.zig");
const hook_manager = @import("hook_manager.zig");

pub const MAX_ATTACH_SLOTS: usize = 64;
pub const supported = builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .x86_64;

pub const EnterFrame = switch (builtin.cpu.arch) {
    .aarch64 => extern struct {
        x: [31]usize, // x0..x30 (0x00..0xf0, x[29]=fp, x[30]=lr)
        orig_sp: usize, // 进入前 sp (0xf8)
        qregs: [8]u128, // q0..q7 (0x100..0x170) -> 0x180
    },
    else => extern struct {
        regs: [6]usize, // rdi, rsi, rdx, rcx, r8, r9 (0x00..0x28)
        rax: usize, // rax (0x30)
        orig_sp: usize, // 进入前 rsp (0x38)
        orig_lr: usize, // [orig_sp] (0x40)
        orig_fp: usize = 0, // rbp 调用者栈帧 (0x48)
        xmm: [8]u128, // xmm0..xmm7 (0x50..0xc0) -> 0xd0
    },
};

pub const LeaveFrame = switch (builtin.cpu.arch) {
    .aarch64 => extern struct {
        x: [31]usize, // x0..x30 (0x00..0xf0, 保全 Dart x15/x22/x26/x27/x28 及返回现场)
        orig_sp: usize, // 返回前 sp (0xf8)
        qret: [8]u128, // q0..q7 (0x100..0x170) -> 0x180
    },
    else => extern struct {
        ret: [2]usize, // rax, rdx (0x00..0x08)
        xmm: [2]u128, // xmm0, xmm1 (0x10..0x20)
        _pad: [2]usize = .{ 0, 0 }, // (0x30..0x38) -> 0x40
    },
};

comptime {
    if (builtin.cpu.arch == .aarch64) {
        if (@offsetOf(EnterFrame, "x") != 0x00) @compileError("aarch64 EnterFrame.x offset");
        if (@offsetOf(EnterFrame, "orig_sp") != 0xf8) @compileError("aarch64 EnterFrame.orig_sp offset");
        if (@offsetOf(EnterFrame, "qregs") != 0x100) @compileError("aarch64 EnterFrame.qregs offset");
        if (@sizeOf(EnterFrame) != 0x180) @compileError("aarch64 EnterFrame size");
        if (@offsetOf(LeaveFrame, "x") != 0x00) @compileError("aarch64 LeaveFrame.x offset");
        if (@offsetOf(LeaveFrame, "orig_sp") != 0xf8) @compileError("aarch64 LeaveFrame.orig_sp offset");
        if (@offsetOf(LeaveFrame, "qret") != 0x100) @compileError("aarch64 LeaveFrame.qret offset");
        if (@sizeOf(LeaveFrame) != 0x180) @compileError("aarch64 LeaveFrame size");
    } else if (builtin.cpu.arch == .x86_64) {
        if (@offsetOf(EnterFrame, "regs") != 0x00) @compileError("x86_64 EnterFrame.regs offset");
        if (@offsetOf(EnterFrame, "rax") != 0x30) @compileError("x86_64 EnterFrame.rax offset");
        if (@offsetOf(EnterFrame, "orig_sp") != 0x38) @compileError("x86_64 EnterFrame.orig_sp offset");
        if (@offsetOf(EnterFrame, "orig_lr") != 0x40) @compileError("x86_64 EnterFrame.orig_lr offset");
        if (@offsetOf(EnterFrame, "xmm") != 0x50) @compileError("x86_64 EnterFrame.xmm offset");
        if (@sizeOf(EnterFrame) != 0xd0) @compileError("x86_64 EnterFrame size");
        if (@sizeOf(LeaveFrame) != 0x40) @compileError("x86_64 LeaveFrame size");
    }
}

pub fn readArg(frame: *const EnterFrame, idx: usize) usize {
    if (builtin.cpu.arch == .aarch64) {
        if (idx < 8) return frame.x[idx];
        if (idx >= 16 or frame.orig_sp == 0) return 0;
        const addr = frame.orig_sp + (idx - 8) * @sizeOf(usize);
        return @as(*const usize, @ptrFromInt(addr)).*;
    }
    if (idx < frame.regs.len) {
        return frame.regs[idx];
    }
    if (idx >= 16 or frame.orig_sp == 0) return 0;
    const skip: usize = @sizeOf(usize);
    const stack_idx = idx - frame.regs.len;
    const addr = frame.orig_sp + skip + stack_idx * @sizeOf(usize);
    return @as(*const usize, @ptrFromInt(addr)).*;
}

pub fn writeArg(frame: *EnterFrame, idx: usize, val: usize) void {
    if (builtin.cpu.arch == .aarch64) {
        if (idx < 8) {
            frame.x[idx] = val;
            return;
        }
        if (idx >= 16 or frame.orig_sp == 0) return;
        const addr = frame.orig_sp + (idx - 8) * @sizeOf(usize);
        @as(*usize, @ptrFromInt(addr)).* = val;
        return;
    }
    if (idx < frame.regs.len) {
        frame.regs[idx] = val;
        return;
    }
    if (idx >= 16 or frame.orig_sp == 0) return;
    const skip: usize = @sizeOf(usize);
    const stack_idx = idx - frame.regs.len;
    const addr = frame.orig_sp + skip + stack_idx * @sizeOf(usize);
    @as(*usize, @ptrFromInt(addr)).* = val;
}

pub fn setReturnInEnterFrame(frame: *EnterFrame, val: usize) void {
    if (builtin.cpu.arch == .aarch64) {
        frame.x[0] = val;
    } else {
        frame.rax = val;
    }
}

pub fn getOrigLr(frame: *const EnterFrame) usize {
    return if (builtin.cpu.arch == .aarch64) frame.x[30] else frame.orig_lr;
}

pub fn getOrigFp(frame: *const EnterFrame) usize {
    return if (builtin.cpu.arch == .aarch64) frame.x[29] else frame.orig_fp;
}

pub fn readLeaveRet0(frame: *const LeaveFrame) usize {
    return if (builtin.cpu.arch == .aarch64) frame.x[0] else frame.ret[0];
}

pub fn writeLeaveRet0(frame: *LeaveFrame, val: usize) void {
    if (builtin.cpu.arch == .aarch64) {
        frame.x[0] = val;
    } else {
        frame.ret[0] = val;
    }
}

pub fn readReg(frame: *const EnterFrame, idx: usize) ?usize {
    if (builtin.cpu.arch != .aarch64) return null;
    if (idx <= 30) return frame.x[idx];
    if (idx == 31) return frame.orig_sp;
    return null;
}

pub fn writeReg(frame: *EnterFrame, idx: usize, val: usize) bool {
    if (builtin.cpu.arch != .aarch64) return false;
    // x16/x17 被跳板 stub 用作跳转中转，sp 只读
    if (idx == 16 or idx == 17 or idx >= 31) return false;
    frame.x[idx] = val;
    return true;
}

pub fn readLeaveReg(frame: *const LeaveFrame, idx: usize) ?usize {
    if (builtin.cpu.arch != .aarch64) return null;
    if (idx <= 30) return frame.x[idx];
    if (idx == 31) return frame.orig_sp;
    return null;
}

pub fn writeLeaveReg(frame: *LeaveFrame, idx: usize, val: usize) bool {
    if (builtin.cpu.arch != .aarch64) return false;
    // commonAttachLeave 出口使用 x16 暂存 orig_lr 并还原 x30，不允许修改 x16/x17/x30/sp
    if (idx == 16 or idx == 17 or idx >= 30) return false;
    frame.x[idx] = val;
    return true;
}

pub fn parseRegName(name: []const u8) ?usize {
    const std = @import("std");
    if (std.ascii.eqlIgnoreCase(name, "fp")) return 29;
    if (std.ascii.eqlIgnoreCase(name, "lr")) return 30;
    if (std.ascii.eqlIgnoreCase(name, "sp")) return 31;
    // Dart AOT / Blutter 常用寄存器别名
    if (std.ascii.eqlIgnoreCase(name, "dart_sp")) return 15;
    if (std.ascii.eqlIgnoreCase(name, "null") or std.ascii.eqlIgnoreCase(name, "dart_null")) return 22;
    if (std.ascii.eqlIgnoreCase(name, "thr")) return 26;
    if (std.ascii.eqlIgnoreCase(name, "pp")) return 27;
    if (std.ascii.eqlIgnoreCase(name, "heap") or std.ascii.eqlIgnoreCase(name, "heap_base")) return 28;
    if (name.len >= 2 and (name[0] == 'x' or name[0] == 'X' or name[0] == 'w' or name[0] == 'W')) {
        const idx = std.fmt.parseInt(usize, name[1..], 10) catch return null;
        if (idx <= 30) return idx;
    }
    return null;
}

pub fn readFloatArg(frame: *const EnterFrame, idx: usize) f32 {
    if (idx >= 8) return 0;
    const raw_q: u128 = if (builtin.cpu.arch == .aarch64) frame.qregs[idx] else frame.xmm[idx];
    const bits: u32 = @truncate(raw_q);
    return @bitCast(bits);
}

pub fn writeFloatArg(frame: *EnterFrame, idx: usize, val: f32) void {
    if (idx >= 8) return;
    const bits: u32 = @bitCast(val);
    if (builtin.cpu.arch == .aarch64) {
        frame.qregs[idx] = bits;
    } else {
        frame.xmm[idx] = bits;
    }
}

pub fn readDoubleArg(frame: *const EnterFrame, idx: usize) f64 {
    if (idx >= 8) return 0;
    const raw_q: u128 = if (builtin.cpu.arch == .aarch64) frame.qregs[idx] else frame.xmm[idx];
    const bits: u64 = @truncate(raw_q);
    return @bitCast(bits);
}

pub fn writeDoubleArg(frame: *EnterFrame, idx: usize, val: f64) void {
    if (idx >= 8) return;
    const bits: u64 = @bitCast(val);
    if (builtin.cpu.arch == .aarch64) {
        frame.qregs[idx] = bits;
    } else {
        frame.xmm[idx] = bits;
    }
}

pub fn readFloatReturn(frame: *const LeaveFrame) f32 {
    const raw_q: u128 = if (builtin.cpu.arch == .aarch64) frame.qret[0] else frame.xmm[0];
    const bits: u32 = @truncate(raw_q);
    return @bitCast(bits);
}

pub fn writeFloatReturn(frame: *LeaveFrame, val: f32) void {
    const bits: u32 = @bitCast(val);
    if (builtin.cpu.arch == .aarch64) {
        frame.qret[0] = bits;
    } else {
        frame.xmm[0] = bits;
    }
}

pub fn readDoubleReturn(frame: *const LeaveFrame) f64 {
    const raw_q: u128 = if (builtin.cpu.arch == .aarch64) frame.qret[0] else frame.xmm[0];
    const bits: u64 = @truncate(raw_q);
    return @bitCast(bits);
}

pub fn writeDoubleReturn(frame: *LeaveFrame, val: f64) void {
    const bits: u64 = @bitCast(val);
    if (builtin.cpu.arch == .aarch64) {
        frame.qret[0] = bits;
    } else {
        frame.xmm[0] = bits;
    }
}

pub const EnterCallbackFn = *const fn (
    L: ?*lua.lua_State,
    slot_ctx_ref: c_int,
    has_enter: bool,
    has_leave: bool,
    frame: *EnterFrame,
    out_inv_ctx_ref: *c_int,
    out_skip: *bool,
    out_skip_ret: *usize,
) void;

pub const LeaveCallbackFn = *const fn (
    L: ?*lua.lua_State,
    slot_ctx_ref: c_int,
    inv_ctx_ref: c_int,
    frame: *LeaveFrame,
) void;

/// 由 lua_api/native_lib 注入，保持 runtime -> lua_api 单向依赖
pub var enter_handler_fn: ?EnterCallbackFn = null;
pub var leave_handler_fn: ?LeaveCallbackFn = null;

const Slot = struct {
    in_use: bool = false,
    target: usize = 0,
    has_enter: bool = false,
    has_leave: bool = false,
    slot_ctx_ref: c_int = lua.LUA_NOREF,
    backup_ptr: ?*anyopaque = null,
    use_libc_guard: bool = false,
    soft_disabled: bool = true,
};

pub const SlotInfo = struct {
    slot: usize,
    target: usize,
    enabled: bool,
};

var g_slots: [MAX_ATTACH_SLOTS]Slot = @splat(.{});

const RetEntry = struct {
    orig_lr: usize,
    caller_sp: usize = 0,
    slot_ctx_ref: c_int,
    inv_ctx_ref: c_int,
    guarded: bool,
};

threadlocal var tl_ret_stack: [64]RetEntry = undefined;
threadlocal var tl_ret_top: usize = 0;

fn pruneStaleRetEntries(cur_sp: usize, min_keep: usize) void {
    if (builtin.cpu.arch != .aarch64 or cur_sp == 0) return;
    while (tl_ret_top > min_keep) {
        const top = &tl_ret_stack[tl_ret_top - 1];
        if (top.caller_sp == 0 or top.caller_sp >= cur_sp) break;
        const stale_ref = top.inv_ctx_ref;
        tl_ret_top -= 1;
        if (stale_ref != lua.LUA_NOREF) {
            lua_engine.lock();
            defer lua_engine.unlock();
            if (lua_engine.getState()) |L| {
                lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, stale_ref);
            }
        }
    }
}

const EnterDecision = extern struct {
    jump_target: usize,
    new_lr: usize,
};

pub fn allocSlot(
    slot_ctx_ref: c_int,
    has_enter: bool,
    has_leave: bool,
    use_libc_guard: bool,
) ?usize {
    for (&g_slots, 0..) |*s, idx| {
        if (!s.in_use) {
            s.* = .{
                .in_use = true,
                .has_enter = has_enter,
                .has_leave = has_leave,
                .slot_ctx_ref = slot_ctx_ref,
                .backup_ptr = null,
                .use_libc_guard = use_libc_guard,
                .soft_disabled = true,
            };
            return idx;
        }
    }
    return null;
}

pub fn getStubPtr(slot_idx: usize) ?*const anyopaque {
    if (!supported or slot_idx >= MAX_ATTACH_SLOTS) return null;
    return stubs[slot_idx];
}

pub fn getBackupSlotPtr(slot_idx: usize) *?*anyopaque {
    return &g_slots[slot_idx].backup_ptr;
}

pub fn setSoftDisabled(slot_idx: usize, disabled: bool) void {
    if (slot_idx >= MAX_ATTACH_SLOTS) return;
    @atomicStore(bool, &g_slots[slot_idx].soft_disabled, disabled, .release);
}

pub fn freeSlot(slot_idx: usize) void {
    if (slot_idx >= MAX_ATTACH_SLOTS) return;
    g_slots[slot_idx] = .{};
}

pub fn setTargetAddr(slot_idx: usize, target: usize) void {
    if (slot_idx >= MAX_ATTACH_SLOTS) return;
    g_slots[slot_idx].target = target;
}

pub fn readSlotInfo(slot_idx: usize) ?SlotInfo {
    if (slot_idx >= MAX_ATTACH_SLOTS) return null;
    const s = g_slots[slot_idx];
    if (!s.in_use) return null;
    return .{
        .slot = slot_idx,
        .target = s.target,
        .enabled = !@atomicLoad(bool, &s.soft_disabled, .acquire),
    };
}

fn attachOnEnter(slot_idx: usize, frame: *EnterFrame) callconv(.c) EnterDecision {
    pruneStaleRetEntries(frame.orig_sp, 0);

    const s = &g_slots[slot_idx];
    const backup = @intFromPtr(s.backup_ptr);
    const disabled = @atomicLoad(bool, &s.soft_disabled, .acquire);
    if (disabled or (s.use_libc_guard and hook_manager.isLibcBypassActive())) {
        return .{ .jump_target = backup, .new_lr = getOrigLr(frame) };
    }

    const can_intercept_leave = s.has_leave and (tl_ret_top < tl_ret_stack.len);
    var inv_ctx_ref: c_int = lua.LUA_NOREF;
    var skip_orig = false;
    var skip_ret: usize = 0;

    if (s.has_enter) {
        if (enter_handler_fn) |handler| {
            lua_engine.lock();
            defer lua_engine.unlock();
            if (lua_engine.getThreadState()) |L| {
                if (lua.lua_checkstack(L, 16) != 0) {
                    if (s.use_libc_guard) hook_manager.enterLibcBypass();
                    defer if (s.use_libc_guard) hook_manager.leaveLibcBypass();

                    handler(L, s.slot_ctx_ref, s.has_enter, can_intercept_leave, frame, &inv_ctx_ref, &skip_orig, &skip_ret);
                }
            }
        }
    }

    const orig_lr = getOrigLr(frame);
    const next_target = if (skip_orig) blk: {
        setReturnInEnterFrame(frame, skip_ret);
        break :blk @intFromPtr(&commonRetRelay);
    } else backup;

    if (can_intercept_leave) {
        tl_ret_stack[tl_ret_top] = .{
            .orig_lr = orig_lr,
            .caller_sp = frame.orig_sp,
            .slot_ctx_ref = s.slot_ctx_ref,
            .inv_ctx_ref = inv_ctx_ref,
            .guarded = s.use_libc_guard,
        };
        tl_ret_top += 1;
        return .{
            .jump_target = next_target,
            .new_lr = @intFromPtr(&commonAttachLeave),
        };
    }

    return .{ .jump_target = next_target, .new_lr = orig_lr };
}

fn commonRetRelay() callconv(.naked) void {
    asm volatile ("ret");
}

fn attachOnLeave(frame: *LeaveFrame) callconv(.c) usize {
    if (builtin.cpu.arch == .aarch64) {
        pruneStaleRetEntries(frame.orig_sp, 1);
    }
    if (tl_ret_top == 0) return 0;
    tl_ret_top -= 1;
    const entry = tl_ret_stack[tl_ret_top];

    if (leave_handler_fn) |handler| {
        lua_engine.lock();
        defer lua_engine.unlock();
        if (lua_engine.getThreadState()) |L| {
            if (lua.lua_checkstack(L, 16) != 0) {
                if (entry.guarded) hook_manager.enterLibcBypass();
                defer if (entry.guarded) hook_manager.leaveLibcBypass();

                handler(L, entry.slot_ctx_ref, entry.inv_ctx_ref, frame);
            }
        }
    }
    return entry.orig_lr;
}

fn commonAttachEnter() callconv(.naked) void {
    if (builtin.cpu.arch == .aarch64) {
        asm volatile (
            \\ sub sp, sp, #0x180
            \\ stp x0, x1, [sp, #0x00]
            \\ stp x2, x3, [sp, #0x10]
            \\ stp x4, x5, [sp, #0x20]
            \\ stp x6, x7, [sp, #0x30]
            \\ stp x8, x9, [sp, #0x40]
            \\ stp x10, x11, [sp, #0x50]
            \\ stp x12, x13, [sp, #0x60]
            \\ stp x14, x15, [sp, #0x70]
            \\ stp xzr, xzr, [sp, #0x80]
            \\ stp x18, x19, [sp, #0x90]
            \\ stp x20, x21, [sp, #0xa0]
            \\ stp x22, x23, [sp, #0xb0]
            \\ stp x24, x25, [sp, #0xc0]
            \\ stp x26, x27, [sp, #0xd0]
            \\ stp x28, x29, [sp, #0xe0]
            \\ add x9, sp, #0x180
            \\ stp x30, x9, [sp, #0xf0]
            \\ stp q0, q1, [sp, #0x100]
            \\ stp q2, q3, [sp, #0x120]
            \\ stp q4, q5, [sp, #0x140]
            \\ stp q6, q7, [sp, #0x160]
            \\ mov x0, x16
            \\ mov x1, sp
            \\ bl %[enter]
            \\ mov x17, x0
            \\ mov x16, x1
            \\ ldp q6, q7, [sp, #0x160]
            \\ ldp q4, q5, [sp, #0x140]
            \\ ldp q2, q3, [sp, #0x120]
            \\ ldp q0, q1, [sp, #0x100]
            \\ ldp x28, x29, [sp, #0xe0]
            \\ ldp x26, x27, [sp, #0xd0]
            \\ ldp x24, x25, [sp, #0xc0]
            \\ ldp x22, x23, [sp, #0xb0]
            \\ ldp x20, x21, [sp, #0xa0]
            \\ ldp x18, x19, [sp, #0x90]
            \\ ldp x14, x15, [sp, #0x70]
            \\ ldp x12, x13, [sp, #0x60]
            \\ ldp x10, x11, [sp, #0x50]
            \\ ldp x8, x9, [sp, #0x40]
            \\ ldp x6, x7, [sp, #0x30]
            \\ ldp x4, x5, [sp, #0x20]
            \\ ldp x2, x3, [sp, #0x10]
            \\ ldp x0, x1, [sp, #0x00]
            \\ mov x30, x16
            \\ add sp, sp, #0x180
            \\ br x17
            :
            : [enter] "X" (&attachOnEnter),
        );
    } else if (builtin.cpu.arch == .x86_64) {
        asm volatile (
            \\ sub $0xd8, %%rsp
            \\ movq %%rdi, 0x00(%%rsp)
            \\ movq %%rsi, 0x08(%%rsp)
            \\ movq %%rdx, 0x10(%%rsp)
            \\ movq %%rcx, 0x18(%%rsp)
            \\ movq %%r8,  0x20(%%rsp)
            \\ movq %%r9,  0x28(%%rsp)
            \\ movq %%rax, 0x30(%%rsp)
            \\ lea 0xd8(%%rsp), %%rax
            \\ movq %%rax, 0x38(%%rsp)
            \\ movq 0xd8(%%rsp), %%rax
            \\ movq %%rax, 0x40(%%rsp)
            \\ movq %%rbp, 0x48(%%rsp)
            \\ movups %%xmm0, 0x50(%%rsp)
            \\ movups %%xmm1, 0x60(%%rsp)
            \\ movups %%xmm2, 0x70(%%rsp)
            \\ movups %%xmm3, 0x80(%%rsp)
            \\ movups %%xmm4, 0x90(%%rsp)
            \\ movups %%xmm5, 0xa0(%%rsp)
            \\ movups %%xmm6, 0xb0(%%rsp)
            \\ movups %%xmm7, 0xc0(%%rsp)
            \\ mov %%r10, %%rdi
            \\ mov %%rsp, %%rsi
            \\ call %[enter:P]
            \\ mov %%rax, %%r11
            \\ movq %%rdx, 0xd8(%%rsp)
            \\ movups 0xc0(%%rsp), %%xmm7
            \\ movups 0xb0(%%rsp), %%xmm6
            \\ movups 0xa0(%%rsp), %%xmm5
            \\ movups 0x90(%%rsp), %%xmm4
            \\ movups 0x80(%%rsp), %%xmm3
            \\ movups 0x70(%%rsp), %%xmm2
            \\ movups 0x60(%%rsp), %%xmm1
            \\ movups 0x50(%%rsp), %%xmm0
            \\ movq 0x30(%%rsp), %%rax
            \\ movq 0x28(%%rsp), %%r9
            \\ movq 0x20(%%rsp), %%r8
            \\ movq 0x18(%%rsp), %%rcx
            \\ movq 0x10(%%rsp), %%rdx
            \\ movq 0x08(%%rsp), %%rsi
            \\ movq 0x00(%%rsp), %%rdi
            \\ add $0xd8, %%rsp
            \\ jmp *%%r11
            :
            : [enter] "X" (&attachOnEnter),
        );
    }
}

fn commonAttachLeave() callconv(.naked) void {
    if (builtin.cpu.arch == .aarch64) {
        asm volatile (
            \\ sub sp, sp, #0x180
            \\ stp x0, x1, [sp, #0x00]
            \\ stp x2, x3, [sp, #0x10]
            \\ stp x4, x5, [sp, #0x20]
            \\ stp x6, x7, [sp, #0x30]
            \\ stp x8, x9, [sp, #0x40]
            \\ stp x10, x11, [sp, #0x50]
            \\ stp x12, x13, [sp, #0x60]
            \\ stp x14, x15, [sp, #0x70]
            \\ stp xzr, xzr, [sp, #0x80]
            \\ stp x18, x19, [sp, #0x90]
            \\ stp x20, x21, [sp, #0xa0]
            \\ stp x22, x23, [sp, #0xb0]
            \\ stp x24, x25, [sp, #0xc0]
            \\ stp x26, x27, [sp, #0xd0]
            \\ stp x28, x29, [sp, #0xe0]
            \\ add x9, sp, #0x180
            \\ stp x30, x9, [sp, #0xf0]
            \\ stp q0, q1, [sp, #0x100]
            \\ stp q2, q3, [sp, #0x120]
            \\ stp q4, q5, [sp, #0x140]
            \\ stp q6, q7, [sp, #0x160]
            \\ mov x0, sp
            \\ bl %[leave]
            \\ mov x16, x0
            \\ ldp q6, q7, [sp, #0x160]
            \\ ldp q4, q5, [sp, #0x140]
            \\ ldp q2, q3, [sp, #0x120]
            \\ ldp q0, q1, [sp, #0x100]
            \\ ldp x28, x29, [sp, #0xe0]
            \\ ldp x26, x27, [sp, #0xd0]
            \\ ldp x24, x25, [sp, #0xc0]
            \\ ldp x22, x23, [sp, #0xb0]
            \\ ldp x20, x21, [sp, #0xa0]
            \\ ldp x18, x19, [sp, #0x90]
            \\ ldp x14, x15, [sp, #0x70]
            \\ ldp x12, x13, [sp, #0x60]
            \\ ldp x10, x11, [sp, #0x50]
            \\ ldp x8, x9, [sp, #0x40]
            \\ ldp x6, x7, [sp, #0x30]
            \\ ldp x4, x5, [sp, #0x20]
            \\ ldp x2, x3, [sp, #0x10]
            \\ ldp x0, x1, [sp, #0x00]
            \\ mov x30, x16
            \\ add sp, sp, #0x180
            \\ ret
            :
            : [leave] "X" (&attachOnLeave),
        );
    } else if (builtin.cpu.arch == .x86_64) {
        asm volatile (
            \\ sub $0x40, %%rsp
            \\ movq %%rax, 0x00(%%rsp)
            \\ movq %%rdx, 0x08(%%rsp)
            \\ movups %%xmm0, 0x10(%%rsp)
            \\ movups %%xmm1, 0x20(%%rsp)
            \\ mov %%rsp, %%rdi
            \\ call %[leave:P]
            \\ mov %%rax, %%r11
            \\ movups 0x20(%%rsp), %%xmm1
            \\ movups 0x10(%%rsp), %%xmm0
            \\ movq 0x08(%%rsp), %%rdx
            \\ movq 0x00(%%rsp), %%rax
            \\ add $0x40, %%rsp
            \\ jmp *%%r11
            :
            : [leave] "X" (&attachOnLeave),
        );
    }
}

fn makeStub(comptime slot: usize) *const anyopaque {
    const H = struct {
        fn entry() callconv(.naked) void {
            if (builtin.cpu.arch == .aarch64) {
                asm volatile ("mov x16, %[idx]\n b %[p]"
                    :
                    : [idx] "i" (slot),
                      [p] "X" (&commonAttachEnter),
                );
            } else if (builtin.cpu.arch == .x86_64) {
                asm volatile ("mov %[idx], %%r10d\n jmp %[p:P]"
                    :
                    : [idx] "i" (slot),
                      [p] "X" (&commonAttachEnter),
                );
            }
        }
    };
    return @ptrCast(&H.entry);
}

const stubs: [MAX_ATTACH_SLOTS]*const anyopaque = blk: {
    var arr: [MAX_ATTACH_SLOTS]*const anyopaque = undefined;
    for (0..MAX_ATTACH_SLOTS) |i| {
        arr[i] = makeStub(i);
    }
    break :blk arr;
};
