//! 原生 Hook 跳板池（ARM64 / x86_64）：
//! 在进入 LuaJIT `ffi.cast` 回调之前先获取 `lua_engine` 全局锁并检查 `libc` 防递归守卫，
//! 在回调彻底退出 `lj_ccallback_leave` 之后再释放锁，确保多线程（如 ART JIT 线程池）安全。
const builtin = @import("builtin");
const lua_engine = @import("lua_engine.zig");
const hook_manager = @import("hook_manager.zig");

pub const MAX_HOOK_SLOTS: usize = 64;
pub const use_trampoline = builtin.abi == .android and
    (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .x86_64);

const Slot = struct {
    in_use: bool = false,
    target: usize = 0,
    fake_ptr: ?*anyopaque = null,
    backup_ptr: ?*anyopaque = null,
    use_libc_guard: bool = false,
    soft_disabled: bool = true,
};

pub const SlotInfo = struct {
    slot: usize,
    target: usize,
    enabled: bool,
};

var g_slots: [MAX_HOOK_SLOTS]Slot = @splat(.{});

const RetEntry = struct {
    lr: usize,
    guarded: bool,
};

const OrigRetEntry = struct {
    lr: usize,
    saved_depth: usize,
};

threadlocal var tl_ret_stack: [64]RetEntry = undefined;
threadlocal var tl_ret_top: usize = 0;

threadlocal var tl_orig_stack: [64]OrigRetEntry = undefined;
threadlocal var tl_orig_top: usize = 0;

const PreResult = extern struct {
    target: usize,
    new_lr: usize,
};

pub fn allocSlot(fake_ptr: ?*anyopaque, use_libc_guard: bool) ?usize {
    for (&g_slots, 0..) |*s, idx| {
        if (!s.in_use) {
            s.* = .{
                .in_use = true,
                .fake_ptr = fake_ptr,
                .backup_ptr = null,
                .use_libc_guard = use_libc_guard,
                .soft_disabled = true, // 等 orig cast 完成后再置 false
            };
            return idx;
        }
    }
    return null;
}

pub fn getStubPtr(slot_idx: usize) ?*const anyopaque {
    if (!use_trampoline or slot_idx >= MAX_HOOK_SLOTS) return null;
    return stubs[slot_idx];
}

pub fn getOrigStubPtr(slot_idx: usize) ?*const anyopaque {
    if (!use_trampoline or slot_idx >= MAX_HOOK_SLOTS) return null;
    return orig_stubs[slot_idx];
}

pub fn getBackupSlotPtr(slot_idx: usize) *?*anyopaque {
    return &g_slots[slot_idx].backup_ptr;
}

pub fn setSoftDisabled(slot_idx: usize, disabled: bool) void {
    if (slot_idx >= MAX_HOOK_SLOTS) return;
    @atomicStore(bool, &g_slots[slot_idx].soft_disabled, disabled, .release);
}

pub fn freeSlot(slot_idx: usize) void {
    if (slot_idx >= MAX_HOOK_SLOTS) return;
    g_slots[slot_idx] = .{};
}

pub fn setTargetAddr(slot_idx: usize, target: usize) void {
    if (slot_idx >= MAX_HOOK_SLOTS) return;
    g_slots[slot_idx].target = target;
}

pub fn readSlotInfo(slot_idx: usize) ?SlotInfo {
    if (slot_idx >= MAX_HOOK_SLOTS) return null;
    const s = g_slots[slot_idx];
    if (!s.in_use) return null;
    return .{
        .slot = slot_idx,
        .target = s.target,
        .enabled = !@atomicLoad(bool, &s.soft_disabled, .acquire),
    };
}

fn preHookEnter(slot_idx: usize, orig_lr: usize) callconv(.c) PreResult {
    const s = &g_slots[slot_idx];
    const disabled = @atomicLoad(bool, &s.soft_disabled, .acquire);
    if (disabled or (s.use_libc_guard and hook_manager.isLibcBypassActive())) {
        return .{
            .target = @intFromPtr(s.backup_ptr),
            .new_lr = orig_lr,
        };
    }

    lua_engine.lock();
    if (s.use_libc_guard) hook_manager.enterLibcBypass();

    if (tl_ret_top < tl_ret_stack.len) {
        tl_ret_stack[tl_ret_top] = .{ .lr = orig_lr, .guarded = s.use_libc_guard };
        tl_ret_top += 1;
        return .{
            .target = @intFromPtr(s.fake_ptr),
            .new_lr = @intFromPtr(&commonPostTrampoline),
        };
    }

    // 极端深度保护回退
    if (s.use_libc_guard) hook_manager.leaveLibcBypass();
    lua_engine.unlock();
    return .{
        .target = @intFromPtr(s.backup_ptr),
        .new_lr = orig_lr,
    };
}

fn postHookLeave() callconv(.c) usize {
    tl_ret_top -= 1;
    const entry = tl_ret_stack[tl_ret_top];
    if (entry.guarded) hook_manager.leaveLibcBypass();
    lua_engine.unlock();
    return entry.lr;
}

fn preOrigEnter(slot_idx: usize, orig_lr: usize) callconv(.c) PreResult {
    const target = @intFromPtr(g_slots[slot_idx].backup_ptr);
    if (tl_orig_top < tl_orig_stack.len) {
        const saved_depth = lua_engine.unlockAll();
        tl_orig_stack[tl_orig_top] = .{
            .lr = orig_lr,
            .saved_depth = saved_depth,
        };
        tl_orig_top += 1;
        return .{
            .target = target,
            .new_lr = @intFromPtr(&commonOrigPostTrampoline),
        };
    }
    return .{
        .target = target,
        .new_lr = orig_lr,
    };
}

fn postOrigLeave() callconv(.c) usize {
    tl_orig_top -= 1;
    const entry = tl_orig_stack[tl_orig_top];
    lua_engine.relockAll(entry.saved_depth);
    return entry.lr;
}

fn commonPreTrampoline() callconv(.naked) void {
    if (builtin.cpu.arch == .aarch64) {
        asm volatile (
            \\ sub sp, sp, #0xd0
            \\ stp x0, x1, [sp, #0x00]
            \\ stp x2, x3, [sp, #0x10]
            \\ stp x4, x5, [sp, #0x20]
            \\ stp x6, x7, [sp, #0x30]
            \\ str x8, [sp, #0x40]
            \\ stp q0, q1, [sp, #0x50]
            \\ stp q2, q3, [sp, #0x70]
            \\ stp q4, q5, [sp, #0x90]
            \\ stp q6, q7, [sp, #0xb0]
            \\ mov x0, x16
            \\ mov x1, x30
            \\ bl %[enter]
            \\ mov x17, x0
            \\ mov x30, x1
            \\ ldp q6, q7, [sp, #0xb0]
            \\ ldp q4, q5, [sp, #0x90]
            \\ ldp q2, q3, [sp, #0x70]
            \\ ldp q0, q1, [sp, #0x50]
            \\ ldr x8, [sp, #0x40]
            \\ ldp x6, x7, [sp, #0x30]
            \\ ldp x4, x5, [sp, #0x20]
            \\ ldp x2, x3, [sp, #0x10]
            \\ ldp x0, x1, [sp, #0x00]
            \\ add sp, sp, #0xd0
            \\ br x17
            :
            : [enter] "X" (&preHookEnter),
        );
    } else if (builtin.cpu.arch == .x86_64) {
        asm volatile (
            \\ sub $0xc8, %%rsp
            \\ movq %%rax, 0x00(%%rsp)
            \\ movq %%rdi, 0x08(%%rsp)
            \\ movq %%rsi, 0x10(%%rsp)
            \\ movq %%rdx, 0x18(%%rsp)
            \\ movq %%rcx, 0x20(%%rsp)
            \\ movq %%r8,  0x28(%%rsp)
            \\ movq %%r9,  0x30(%%rsp)
            \\ movups %%xmm0, 0x40(%%rsp)
            \\ movups %%xmm1, 0x50(%%rsp)
            \\ movups %%xmm2, 0x60(%%rsp)
            \\ movups %%xmm3, 0x70(%%rsp)
            \\ movups %%xmm4, 0x80(%%rsp)
            \\ movups %%xmm5, 0x90(%%rsp)
            \\ movups %%xmm6, 0xa0(%%rsp)
            \\ movups %%xmm7, 0xb0(%%rsp)
            \\ mov %%r10, %%rdi
            \\ movq 0xc8(%%rsp), %%rsi
            \\ call %[enter:P]
            \\ mov %%rax, %%r11
            \\ movq %%rdx, 0xc8(%%rsp)
            \\ movups 0xb0(%%rsp), %%xmm7
            \\ movups 0xa0(%%rsp), %%xmm6
            \\ movups 0x90(%%rsp), %%xmm5
            \\ movups 0x80(%%rsp), %%xmm4
            \\ movups 0x70(%%rsp), %%xmm3
            \\ movups 0x60(%%rsp), %%xmm2
            \\ movups 0x50(%%rsp), %%xmm1
            \\ movups 0x40(%%rsp), %%xmm0
            \\ movq 0x30(%%rsp), %%r9
            \\ movq 0x28(%%rsp), %%r8
            \\ movq 0x20(%%rsp), %%rcx
            \\ movq 0x18(%%rsp), %%rdx
            \\ movq 0x10(%%rsp), %%rsi
            \\ movq 0x08(%%rsp), %%rdi
            \\ movq 0x00(%%rsp), %%rax
            \\ add $0xc8, %%rsp
            \\ jmp *%%r11
            :
            : [enter] "X" (&preHookEnter),
        );
    }
}

fn commonPostTrampoline() callconv(.naked) void {
    if (builtin.cpu.arch == .aarch64) {
        asm volatile (
            \\ sub sp, sp, #0x50
            \\ stp x0, x1, [sp, #0x00]
            \\ stp q0, q1, [sp, #0x10]
            \\ stp q2, q3, [sp, #0x30]
            \\ bl %[leave]
            \\ mov x30, x0
            \\ ldp q2, q3, [sp, #0x30]
            \\ ldp q0, q1, [sp, #0x10]
            \\ ldp x0, x1, [sp, #0x00]
            \\ add sp, sp, #0x50
            \\ ret
            :
            : [leave] "X" (&postHookLeave),
        );
    } else if (builtin.cpu.arch == .x86_64) {
        asm volatile (
            \\ sub $0x40, %%rsp
            \\ movq %%rax, 0x00(%%rsp)
            \\ movq %%rdx, 0x08(%%rsp)
            \\ movups %%xmm0, 0x10(%%rsp)
            \\ movups %%xmm1, 0x20(%%rsp)
            \\ call %[leave:P]
            \\ mov %%rax, %%r11
            \\ movups 0x20(%%rsp), %%xmm1
            \\ movups 0x10(%%rsp), %%xmm0
            \\ movq 0x08(%%rsp), %%rdx
            \\ movq 0x00(%%rsp), %%rax
            \\ add $0x40, %%rsp
            \\ jmp *%%r11
            :
            : [leave] "X" (&postHookLeave),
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
                      [p] "X" (&commonPreTrampoline),
                );
            } else if (builtin.cpu.arch == .x86_64) {
                asm volatile ("mov %[idx], %%r10d\n jmp %[p:P]"
                    :
                    : [idx] "i" (slot),
                      [p] "X" (&commonPreTrampoline),
                );
            }
        }
    };
    return @ptrCast(&H.entry);
}

const stubs: [MAX_HOOK_SLOTS]*const anyopaque = blk: {
    var arr: [MAX_HOOK_SLOTS]*const anyopaque = undefined;
    for (0..MAX_HOOK_SLOTS) |i| {
        arr[i] = makeStub(i);
    }
    break :blk arr;
};

fn commonOrigPreTrampoline() callconv(.naked) void {
    if (builtin.cpu.arch == .aarch64) {
        asm volatile (
            \\ sub sp, sp, #0xd0
            \\ stp x0, x1, [sp, #0x00]
            \\ stp x2, x3, [sp, #0x10]
            \\ stp x4, x5, [sp, #0x20]
            \\ stp x6, x7, [sp, #0x30]
            \\ str x8, [sp, #0x40]
            \\ stp q0, q1, [sp, #0x50]
            \\ stp q2, q3, [sp, #0x70]
            \\ stp q4, q5, [sp, #0x90]
            \\ stp q6, q7, [sp, #0xb0]
            \\ mov x0, x16
            \\ mov x1, x30
            \\ bl %[enter]
            \\ mov x17, x0
            \\ mov x30, x1
            \\ ldp q6, q7, [sp, #0xb0]
            \\ ldp q4, q5, [sp, #0x90]
            \\ ldp q2, q3, [sp, #0x70]
            \\ ldp q0, q1, [sp, #0x50]
            \\ ldr x8, [sp, #0x40]
            \\ ldp x6, x7, [sp, #0x30]
            \\ ldp x4, x5, [sp, #0x20]
            \\ ldp x2, x3, [sp, #0x10]
            \\ ldp x0, x1, [sp, #0x00]
            \\ add sp, sp, #0xd0
            \\ br x17
            :
            : [enter] "X" (&preOrigEnter),
        );
    } else if (builtin.cpu.arch == .x86_64) {
        asm volatile (
            \\ sub $0xc8, %%rsp
            \\ movq %%rax, 0x00(%%rsp)
            \\ movq %%rdi, 0x08(%%rsp)
            \\ movq %%rsi, 0x10(%%rsp)
            \\ movq %%rdx, 0x18(%%rsp)
            \\ movq %%rcx, 0x20(%%rsp)
            \\ movq %%r8,  0x28(%%rsp)
            \\ movq %%r9,  0x30(%%rsp)
            \\ movups %%xmm0, 0x40(%%rsp)
            \\ movups %%xmm1, 0x50(%%rsp)
            \\ movups %%xmm2, 0x60(%%rsp)
            \\ movups %%xmm3, 0x70(%%rsp)
            \\ movups %%xmm4, 0x80(%%rsp)
            \\ movups %%xmm5, 0x90(%%rsp)
            \\ movups %%xmm6, 0xa0(%%rsp)
            \\ movups %%xmm7, 0xb0(%%rsp)
            \\ mov %%r10, %%rdi
            \\ movq 0xc8(%%rsp), %%rsi
            \\ call %[enter:P]
            \\ mov %%rax, %%r11
            \\ movq %%rdx, 0xc8(%%rsp)
            \\ movups 0xb0(%%rsp), %%xmm7
            \\ movups 0xa0(%%rsp), %%xmm6
            \\ movups 0x90(%%rsp), %%xmm5
            \\ movups 0x80(%%rsp), %%xmm4
            \\ movups 0x70(%%rsp), %%xmm3
            \\ movups 0x60(%%rsp), %%xmm2
            \\ movups 0x50(%%rsp), %%xmm1
            \\ movups 0x40(%%rsp), %%xmm0
            \\ movq 0x30(%%rsp), %%r9
            \\ movq 0x28(%%rsp), %%r8
            \\ movq 0x20(%%rsp), %%rcx
            \\ movq 0x18(%%rsp), %%rdx
            \\ movq 0x10(%%rsp), %%rsi
            \\ movq 0x08(%%rsp), %%rdi
            \\ movq 0x00(%%rsp), %%rax
            \\ add $0xc8, %%rsp
            \\ jmp *%%r11
            :
            : [enter] "X" (&preOrigEnter),
        );
    }
}

fn commonOrigPostTrampoline() callconv(.naked) void {
    if (builtin.cpu.arch == .aarch64) {
        asm volatile (
            \\ sub sp, sp, #0x50
            \\ stp x0, x1, [sp, #0x00]
            \\ stp q0, q1, [sp, #0x10]
            \\ stp q2, q3, [sp, #0x30]
            \\ bl %[leave]
            \\ mov x30, x0
            \\ ldp q2, q3, [sp, #0x30]
            \\ ldp q0, q1, [sp, #0x10]
            \\ ldp x0, x1, [sp, #0x00]
            \\ add sp, sp, #0x50
            \\ ret
            :
            : [leave] "X" (&postOrigLeave),
        );
    } else if (builtin.cpu.arch == .x86_64) {
        asm volatile (
            \\ sub $0x40, %%rsp
            \\ movq %%rax, 0x00(%%rsp)
            \\ movq %%rdx, 0x08(%%rsp)
            \\ movups %%xmm0, 0x10(%%rsp)
            \\ movups %%xmm1, 0x20(%%rsp)
            \\ call %[leave:P]
            \\ mov %%rax, %%r11
            \\ movups 0x20(%%rsp), %%xmm1
            \\ movups 0x10(%%rsp), %%xmm0
            \\ movq 0x08(%%rsp), %%rdx
            \\ movq 0x00(%%rsp), %%rax
            \\ add $0x40, %%rsp
            \\ jmp *%%r11
            :
            : [leave] "X" (&postOrigLeave),
        );
    }
}

fn makeOrigStub(comptime slot: usize) *const anyopaque {
    const H = struct {
        fn entry() callconv(.naked) void {
            if (builtin.cpu.arch == .aarch64) {
                asm volatile ("mov x16, %[idx]\n b %[p]"
                    :
                    : [idx] "i" (slot),
                      [p] "X" (&commonOrigPreTrampoline),
                );
            } else if (builtin.cpu.arch == .x86_64) {
                asm volatile ("mov %[idx], %%r10d\n jmp %[p:P]"
                    :
                    : [idx] "i" (slot),
                      [p] "X" (&commonOrigPreTrampoline),
                );
            }
        }
    };
    return @ptrCast(&H.entry);
}

const orig_stubs: [MAX_HOOK_SLOTS]*const anyopaque = blk: {
    var arr: [MAX_HOOK_SLOTS]*const anyopaque = undefined;
    for (0..MAX_HOOK_SLOTS) |i| {
        arr[i] = makeOrigStub(i);
    }
    break :blk arr;
};
