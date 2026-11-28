#!/usr/bin/env bash
set -e

# 获取脚本所在目录的上一级（即 native 根目录）
NATIVE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$NATIVE_DIR"

echo ">>> [1/3] 检测并生成 luajit.h..."
if [ ! -f "deps/LuaJIT/src/luajit.h" ]; then
    make -C deps/LuaJIT/src luajit.h
fi

echo ">>> [2/3] 寻找 Android NDK sysroot..."
# 优先使用环境变量，其次按 ANDROID_HOME / ANDROID_SDK_ROOT 探测最新 NDK
NDK_ROOT="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
if [ -z "$NDK_ROOT" ]; then
    SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
    if [ -d "$SDK_DIR/ndk" ]; then
        NDK_ROOT="$(find "$SDK_DIR/ndk" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -V | tail -n 1)"
    fi
fi
if [ -z "$NDK_ROOT" ] || [ ! -d "$NDK_ROOT" ]; then
    echo "错误: 未找到 Android NDK，请设置 ANDROID_NDK_HOME 或 ANDROID_HOME 环境变量！"
    exit 1
fi
SYSROOT="$NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include"

if [ ! -d "$SYSROOT" ]; then
    echo "错误: 未找到 NDK sysroot，请设置 ANDROID_NDK_HOME 环境变量！"
    exit 1
fi

echo ">>> [3/3] 执行 zig translate-c..."
# 1. 翻译 JNI
zig translate-c \
  -I"$SYSROOT" \
  "$SYSROOT/jni.h" > src/head/jni.zig

# 2. 翻译 LuaJIT (注入防手工修改的标识头)
echo "//! ⚠️ 本文件由 tool/gen_bindings.sh 自动生成，请勿手工直接修改！" > src/head/luajit.zig
echo "//! 源文件: deps/LuaJIT/src/" >> src/head/luajit.zig
zig translate-c \
  -Ideps/LuaJIT/src \
  -I"$SYSROOT" \
  src/head/lua_wrapper.h >> src/head/luajit.zig

echo "🎉 绑定代码更新成功：src/head/jni.zig 和 src/head/luajit.zig 已就绪！"