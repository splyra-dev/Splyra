const std = @import("std");

// 定义 Android 支持的 4 大架构与 ABI
const TargetInfo = struct {
    abi: []const u8,
    arch: std.Target.Cpu.Arch,
    abi_tag: std.Target.Abi,
    triple: []const u8,
};

const targets = [_]TargetInfo{
    .{ .abi = "arm64-v8a", .arch = .aarch64, .abi_tag = .android, .triple = "aarch64-linux-android" },
    .{ .abi = "armeabi-v7a", .arch = .arm, .abi_tag = .androideabi, .triple = "arm-linux-androideabi" },
    .{ .abi = "x86_64", .arch = .x86_64, .abi_tag = .android, .triple = "x86_64-linux-android" },
    .{ .abi = "x86", .arch = .x86, .abi_tag = .android, .triple = "i686-linux-android" },
};

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const strip = b.option(bool, "strip", "Strip debug info and symbol table (default: true for non-Debug)") orelse
        (optimize != .debug);

    // 读取 NDK 路径：优先使用 -Dndk=... 参数，其次读环境变量 ANDROID_NDK_HOME / ANDROID_NDK_ROOT
    const ndk_path = b.option([]const u8, "ndk", "Android NDK path") orelse
        (b.graph.environ_map.get("ANDROID_NDK_HOME") orelse
            (b.graph.environ_map.get("ANDROID_NDK_ROOT") orelse
                @panic("Android NDK not found: pass -Dndk=<path> or set ANDROID_NDK_HOME / ANDROID_NDK_ROOT")));

    const clang_ver = b.option([]const u8, "ndk_clang_ver", "NDK Clang major version (default: 19)") orelse "19";

    // NDK 自带的 clang builtins 运行时目录（提供 __emutls_get_address）
    const clang_rt_dir = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/lib/clang/{s}/lib/linux", .{ ndk_path, clang_ver });

    // 1. Android 4 大架构库编译与安装
    for (targets) |t| {
        const target = b.resolveTargetQuery(.{
            .cpu_arch = t.arch,
            .os_tag = .linux,
            .abi = t.abi_tag,
        });

        const root_mod = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
        });

        // 静态链接对应架构的 libluajit.a
        const luajit_lib_path = b.fmt("deps/LuaJIT/libs/{s}/libluajit.a", .{t.abi});
        root_mod.addObjectFile(b.path(luajit_lib_path));

        // 链接 NDK 的 libclang_rt.builtins-<arch>-android.a 以解决 __emutls_get_address 符号缺失
        const rt_arch = switch (t.arch) {
            .aarch64 => "aarch64",
            .arm => "arm",
            .x86_64 => "x86_64",
            .x86 => "i686",
            else => unreachable,
        };
        const builtins_path = b.fmt("{s}/libclang_rt.builtins-{s}-android.a", .{ clang_rt_dir, rt_arch });
        root_mod.addObjectFile(.{ .cwd_relative = builtins_path });

        // 链接 Android 必备系统库 (libc, libm, liblog, libdl)
        const sysroot_lib_dir = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/{s}/26", .{ ndk_path, t.triple });
        root_mod.addLibraryPath(.{ .cwd_relative = sysroot_lib_dir });

        // 必须用 addObjectFile 链接 NDK 的 libc.so stub，不能用 linkSystemLibrary("c") 否则会触发 Zig 自带 libc 检查失败
        root_mod.addObjectFile(.{ .cwd_relative = b.fmt("{s}/libc.so", .{sysroot_lib_dir}) });
        root_mod.linkSystemLibrary("m", .{});
        root_mod.linkSystemLibrary("log", .{});
        root_mod.linkSystemLibrary("dl", .{});

        const lib = b.addLibrary(.{
            .linkage = .dynamic,
            .name = "splyra",
            .root_module = root_mod,
        });

        lib.bundle_compiler_rt = true;
        lib.setVersionScript(b.path("splyra.map"));
        lib.link_function_sections = true;
        lib.link_data_sections = true;
        lib.link_gc_sections = true;

        if (t.arch == .x86) {
            lib.link_z_notext = true;
        }

        const dest_dir = b.fmt("../../jniLibs/{s}", .{t.abi});
        const install_step = b.addInstallFileWithDir(
            lib.getEmittedBin(),
            .{ .custom = dest_dir },
            "libsplyra.so",
        );
        b.getInstallStep().dependOn(&install_step.step);
    }

    // 2. 本地宿主机单元测试步骤 (zig build test)
    const test_step = b.step("test", "Run unit tests on host machine");
    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    test_mod.linkSystemLibrary("luajit-5.1", .{});
    test_mod.linkSystemLibrary("m", .{});
    test_mod.link_libc = true;

    const unit_tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_unit_tests = b.addRunArtifact(unit_tests);
    test_step.dependOn(&run_unit_tests.step);
}
