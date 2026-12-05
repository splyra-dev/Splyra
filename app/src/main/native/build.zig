const std = @import("std");
const builtin = @import("builtin");
const cross = @import("cross");

// 定义 Android 支持的 4 大架构与 ABI
const TargetInfo = struct {
    abi: []const u8,
    arch: std.Target.Cpu.Arch,
    abi_tag: std.Target.Abi,
};

const targets = [_]TargetInfo{
    .{ .abi = "arm64-v8a", .arch = .aarch64, .abi_tag = .android },
    .{ .abi = "armeabi-v7a", .arch = .arm, .abi_tag = .androideabi },
    .{ .abi = "x86_64", .arch = .x86_64, .abi_tag = .android },
    .{ .abi = "x86", .arch = .x86, .abi_tag = .android },
};

/// LuaJIT 静态库（tool/build_luajit.sh）统一按 API 26 交叉编译，
/// 这里必须保持一致：cross 会用目标 API 级别去 NDK 里找 `lib/<triple>/<api>` 目录。
const android_api_level: u32 = 26;

fn hostOsName() []const u8 {
    return switch (builtin.os.tag) {
        .windows => "windows",
        .linux => "linux",
        .macos => "darwin",
        else => "",
    };
}

fn hostArchName() []const u8 {
    return switch (builtin.cpu.arch) {
        .x86_64 => "x86_64",
        .aarch64 => "aarch64",
        else => "",
    };
}

/// 把 `-Dndk` 传入的 NDK 根目录换算成 cross 需要的 sysroot。
///
/// NDK 的预编译目录按宿主平台命名（windows-x86_64 / linux-x86_64 / darwin-x86_64），
/// 此前 build.zig 直接写死 `linux-x86_64`，导致 Windows 上必然找不到工具链。
/// 这里按宿主机三元组探测，并保留 darwin-x86_64 兜底（Apple Silicon 上 NDK 仍提供 x86_64 包）。
fn resolveAndroidSysroot(b: *std.Build, ndk_root: []const u8) ![]const u8 {
    if (!std.fs.path.isAbsolute(ndk_root)) {
        std.log.err("build.zig: -Dndk must be an absolute path, got '{s}'", .{ndk_root});
        return error.InvalidNdkPath;
    }

    const os_name = hostOsName();
    const arch_name = hostArchName();
    if (os_name.len == 0 or arch_name.len == 0) {
        std.log.err(
            "build.zig: unsupported host {s}/{s}; pass ANDROID_NDK_HOME with a manually prepared sysroot instead",
            .{ @tagName(builtin.os.tag), @tagName(builtin.cpu.arch) },
        );
        return error.UnsupportedHost;
    }

    const prebuilt_root = b.pathJoin(&.{ ndk_root, "toolchains", "llvm", "prebuilt" });
    const candidates = [_][]const u8{
        b.fmt("{s}-{s}", .{ os_name, arch_name }),
        "darwin-x86_64",
    };
    for (candidates) |candidate| {
        const sysroot = b.pathJoin(&.{ prebuilt_root, candidate, "sysroot" });
        if (cross.platform.dirExists(b.graph.io, sysroot)) return sysroot;
    }

    std.log.err(
        "build.zig: no usable Android NDK sysroot under '{s}'\n" ++
            "  expected '{s}-{s}/sysroot' (host triple); check that -Dndk points at an NDK root, not at a subdirectory",
        .{ prebuilt_root, os_name, arch_name },
    );
    return error.SysrootNotFound;
}

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const strip = b.option(bool, "strip", "Strip debug info and symbol table (default: true for non-Debug)") orelse
        (optimize != .debug);

    // NDK 来源：优先 -Dndk（Gradle 传入绝对路径），否则由 cross 读取 ANDROID_NDK_HOME / ANDROID_NDK_ROOT。
    const ndk_option = b.option([]const u8, "ndk", "Android NDK root (default: $ANDROID_NDK_HOME)");
    // 兼容旧调用：clang 版本目录现在由 cross 自动探测最新版本，该选项仅被接受并忽略。
    _ = b.option([]const u8, "ndk_clang_ver", "Deprecated: NDK clang version is detected automatically");

    const android_sysroot: ?[]const u8 = if (ndk_option) |ndk| blk: {
        break :blk resolveAndroidSysroot(b, ndk) catch |err| {
            std.log.err("build.zig: unable to use -Dndk='{s}': {s}", .{ ndk, @errorName(err) });
            @panic("invalid -Dndk (see error above)");
        };
    } else null;

    // 1. Android 4 大架构库编译与安装
    for (targets) |t| {
        const target = b.resolveTargetQuery(.{
            .cpu_arch = t.arch,
            .os_tag = .linux,
            .abi = t.abi_tag,
            .android_api_level = android_api_level,
        });

        const root_mod = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            // 使用交叉工具链的 libc（由 cross 生成的 libc.conf 指定路径），
            // 不再手工 addObjectFile(libc.so)。
            .link_libc = true,
        });

        // 静态链接对应架构的 libluajit.a；缺失时给出可操作的提示，而不是 lld 的模糊报错。
        const luajit_lib_path = b.fmt("deps/LuaJIT/libs/{s}/libluajit.a", .{t.abi});
        const luajit_abs = b.root.joinString(b.allocator, luajit_lib_path) catch @panic("OOM");
        if (!cross.platform.pathExists(b.graph.io, luajit_abs)) {
            std.log.err(
                "build.zig: LuaJIT static library missing for {s}: {s}\n" ++
                    "  build it first:\n" ++
                    "    Linux/macOS: bash app/src/main/native/tool/build_luajit.sh {s}\n" ++
                    "    Windows:     powershell -ExecutionPolicy Bypass -File app/src/main/native/tool/build_luajit.ps1 {s}",
                .{ t.abi, luajit_abs, t.abi, t.abi },
            );
            @panic("missing libluajit.a (see error above)");
        }
        root_mod.addObjectFile(b.path(luajit_lib_path));

        // m / log / dl 是 Android 必备系统库；库搜索路径、crt 与编译器运行时由 cross 注入。
        root_mod.linkSystemLibrary("m", .{ .use_pkg_config = .no });
        root_mod.linkSystemLibrary("log", .{ .use_pkg_config = .no });
        root_mod.linkSystemLibrary("dl", .{ .use_pkg_config = .no });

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

        // 由 cross 按宿主机三元组定位 NDK、生成 android-libc.conf、
        // 合并 NDK 分散的 crt / libc.a / libunwind.a / libbuiltins.a，
        // 并注入 __ANDROID_API__ 等宏与 -lunwind/-lbuiltins。
        const config = cross.TargetConfig.init(b, target, .{ .android_sysroot = android_sysroot }) catch |err| {
            std.log.err(
                "build.zig: unable to configure the Android NDK for {s}: {s}\n" ++
                    "  pass -Dndk=<NDK root> or set ANDROID_NDK_HOME",
                .{ t.abi, @errorName(err) },
            );
            @panic("Android NDK configuration failed (see error above)");
        };
        config.configureCompile(lib);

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
