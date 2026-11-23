
// ==================== 1. LSPosed Native API 结构定义 ====================
// 等价于 C++ 的 using HookFunType = int (*)(void *func, void *replace, void **backup);
pub const HookFunType = *const fn (
    func: ?*const anyopaque,
    replace: ?*const anyopaque,
    backup: ?*?*anyopaque,
    ) callconv(.c) c_int;

pub const UnhookFunType = *const fn (func: ?*const anyopaque) callconv(.c) c_int;
pub const NativeOnModuleLoaded = ?*const fn (name: ?[*:0]const u8, handle: ?*anyopaque) callconv(.c) void;

pub const NativeAPIEntries = extern struct {
    version: u32,
    hook_func: ?HookFunType,
    unhook_func: ?UnhookFunType,
};

// static HookFunType hook_func = nullptr;
// 在 Zig 文件顶层定义的 var 就是全局静态变量；? 表示允许为 null
pub var hook_func: ?HookFunType = null;
pub var unhook_func: ?UnhookFunType = null;