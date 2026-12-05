#!/usr/bin/env bash
set -e

# 获取 native 根目录
NATIVE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LUAJIT_DIR="$NATIVE_DIR/deps/LuaJIT"
LUAJIT_SRC="$LUAJIT_DIR/src"
LUAJIT_LIBS="$LUAJIT_DIR/libs"

# 1. 寻找 NDK 路径
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
if [ -z "$NDK" ]; then
    SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
    if [ -d "$SDK_DIR/ndk" ]; then
        NDK="$(find "$SDK_DIR/ndk" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)"
    fi
fi
if [ -z "$NDK" ] || [ ! -d "$NDK" ]; then
    echo "❌ 错误: 未找到 Android NDK！请设置 ANDROID_NDK_HOME 或 ANDROID_HOME。"
    exit 1
fi

# 按宿主机探测 NDK 的 prebuilt 工具链目录（linux-x86_64 / darwin-x86_64 / windows-x86_64），
# 不再写死 linux-x86_64，避免在 macOS 上直接失败。
TOOLCHAIN=""
for HOST_TAG in linux-x86_64 darwin-x86_64 windows-x86_64; do
    if [ -d "$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin" ]; then
        TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin"
        break
    fi
done

if [ -z "$TOOLCHAIN" ]; then
    echo "❌ 错误: 未在 $NDK/toolchains/llvm/prebuilt 找到可用工具链！请确认 NDK 路径或设置 ANDROID_NDK_HOME。"
    exit 1
fi

echo "================================================="
echo "  🚀 LuaJIT 一键编译工具 (NDK Clang)"
echo "  NDK 路径: $NDK"
echo "================================================="

build_abi() {
    local ABI="$1"
    local API="26"
    echo ""
    echo ">>> 正在为 [$ABI] 编译 LuaJIT (Android API $API)..."

    mkdir -p "$LUAJIT_LIBS/$ABI"

    local HOST_CC="gcc -m64"
    local TARGET_CC=""
    local EXTRA_CFLAGS=""

    case "$ABI" in
        "arm64-v8a")
            HOST_CC="gcc -m64"
            TARGET_CC="$TOOLCHAIN/aarch64-linux-android${API}-clang"
            # Android ARM64 将 x18 寄存器保留给系统平台 Shadow Call Stack (SCS)，
            # 必须加上 -ffixed-x18 才能防止 FFI 回调/机器码破坏系统堆栈保护导致 Crash！
            EXTRA_CFLAGS="-ffixed-x18"
            ;;
        "armeabi-v7a")
            HOST_CC="gcc -m32"
            TARGET_CC="$TOOLCHAIN/armv7a-linux-androideabi${API}-clang"
            EXTRA_CFLAGS=""
            ;;
        "x86_64")
            HOST_CC="gcc -m64"
            TARGET_CC="$TOOLCHAIN/x86_64-linux-android${API}-clang"
            EXTRA_CFLAGS=""
            ;;
        "x86")
            HOST_CC="gcc -m32"
            TARGET_CC="$TOOLCHAIN/i686-linux-android${API}-clang"
            EXTRA_CFLAGS=""
            ;;
        *)
            echo "❌ 未知架构: $ABI"
            echo "可选架构: arm64-v8a | armeabi-v7a | x86_64 | x86 | all"
            return 1
            ;;
    esac

    cd "$LUAJIT_SRC"
    make clean > /dev/null 2>&1

    make -j"$(nproc)" \
        HOST_CC="$HOST_CC" \
        CROSS="$TOOLCHAIN/llvm-" \
        STATIC_CC="$TARGET_CC $EXTRA_CFLAGS" \
        DYNAMIC_CC="$TARGET_CC $EXTRA_CFLAGS -fPIC" \
        TARGET_LD="$TARGET_CC" \
        TARGET_AR="$TOOLCHAIN/llvm-ar rcus" \
        TARGET_STRIP="$TOOLCHAIN/llvm-strip" \
        TARGET_SYS=Linux

    # 拷贝编译输出到 libs 对应目录
    cp "$LUAJIT_SRC/libluajit.a" "$LUAJIT_LIBS/$ABI/libluajit.a"
    echo "✅ [成功] 已生成: $LUAJIT_LIBS/$ABI/libluajit.a ($(ls -lh "$LUAJIT_LIBS/$ABI/libluajit.a" | awk '{print $5}'))"
}

TARGET_ARCH="${1:-arm64-v8a}"

if [ "$TARGET_ARCH" = "all" ]; then
    build_abi "arm64-v8a"
    build_abi "armeabi-v7a"
    build_abi "x86_64"
    build_abi "x86"
else
    build_abi "$TARGET_ARCH"
fi

echo ""
echo "🎉 全部编译任务完成！输出目录: deps/LuaJIT/libs/"
