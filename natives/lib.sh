#!/usr/bin/env bash
# ============================================================================
# natives/lib.sh —— 原生库（LWJGL / SDL3 / OpenAL / …）构建的公共部分
#
# 版本号和目录布局全部来自 scripts/env.sh（→ config/versions.env），
# 这里只放工具链和编译参数。
# ============================================================================
set -euo pipefail

# shellcheck source=../scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)/env.sh"

# ---- 步骤脚本沿用的短变量名 ---------------------------------------------------
WORK="$NATIVES_WORK"
BUILD="$NATIVES_BUILD"
DIST="$ROOT/dist"
NATIVE_DIR="$BUILD/natives"

API="$NATIVES_API"
NDK="$NDK_NATIVES"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG"
CC="$TOOLCHAIN/bin/aarch64-linux-android${API}-clang"
CXX="$TOOLCHAIN/bin/aarch64-linux-android${API}-clang++"
STRIP="$TOOLCHAIN/bin/llvm-strip"
NM="$TOOLCHAIN/bin/llvm-nm"
READELF="$TOOLCHAIN/bin/llvm-readelf"

# 版本别名（build-*.sh 里用短名）
LWJGL_VERSION="$TARGET_LWJGL_VERSION"
SDL_VERSION="$TARGET_SDL3_VERSION"
SHADERC_VERSION="$TARGET_SHADERC_VERSION"
SPIRV_CROSS_VERSION="$TARGET_SPIRV_CROSS_VERSION"
FREETYPE_VERSION="$TARGET_FREETYPE_VERSION"
OPENAL_VERSION="$TARGET_OPENAL_VERSION"
OBOE_VERSION="$TARGET_OBOE_VERSION"
JNA_VERSION="$TARGET_JNA_VERSION"
JEMALLOC_VERSION="$TARGET_JEMALLOC_VERSION"
LIBFFI_VERSION="$TARGET_LIBFFI_VERSION"

export SDL_VERSION SHADERC_VERSION SPIRV_CROSS_VERSION FREETYPE_VERSION \
       OPENAL_VERSION OBOE_VERSION JNA_VERSION JEMALLOC_VERSION LIBFFI_VERSION \
       LWJGL_VERSION API ABI NATIVE_DIR

check_ndk() {
    [ -x "$CC" ] || {
        echo "Android NDK clang not found: $CC" >&2
        echo "跑 ./scripts/install-deps.sh（会下 NDK ${NATIVES_NDK_VERSION} 到 \$HOME），" >&2
        echo "或 export NATIVES_NDK=/path/to/android-ndk-${NATIVES_NDK_VERSION}" >&2
        exit 1
    }
}

# 只有用到 JNI 头/ javac 的步骤才需要构建期 JDK
check_jdk() {
    require_build_jdk
    [ -f "$JNI_INCLUDE/jni.h" ] || die "JNI headers not found under $JAVA_HOME"
}

clone_if_missing() {
    local url="$1" ref="$2" dir="$3"
    if [ -d "$dir/.git" ]; then
        echo "source cached: $dir"
        return
    fi
    mkdir -p "$(dirname "$dir")"
    echo "clone $url @ $ref"
    git clone --depth 1 --branch "$ref" "$url" "$dir"
}

lwjgl_cflags=(
    -O2 -fPIC -DNDEBUG
    -DLWJGL_LINUX -DLWJGL_arm64
    -D_GNU_SOURCE -D_FILE_OFFSET_BITS=64
    -Wno-everything
    -I"$JNI_INCLUDE" -I"$JNI_PLATFORM_INCLUDE"
)

lwjgl_ldflags=(
    -shared
    -Wl,-z,max-page-size=16384
    -Wl,-z,noexecstack
    -Wl,-z,relro
    -Wl,-z,now
    -Wl,--no-undefined
)

strip_native() {
    "$STRIP" --strip-unneeded "$1"
    "$READELF" -lW "$1" | awk '$1=="LOAD"{print $NF}' | sort -u | grep -x 0x4000 >/dev/null \
        || { echo "16KB LOAD alignment check failed: $1" >&2; exit 1; }
}
