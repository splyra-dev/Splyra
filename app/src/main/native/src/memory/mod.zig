//! KittyMemory 纯 Zig 重写模块总入口（按职责拆分到同目录各子文件）
pub const io = @import("io.zig");
pub const maps = @import("maps.zig");
pub const patch = @import("patch.zig");
pub const scanner = @import("scanner.zig");
pub const elf = @import("elf.zig");

test {
    _ = io;
    _ = maps;
    _ = patch;
    _ = scanner;
    _ = elf;
}
