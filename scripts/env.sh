#!/usr/bin/env bash
# ============================================================================
# scripts/env.sh —— 统一构建环境（路径、工具链、版本）
#
# 所有脚本的第一行都是：
#     source "$(dirname "$0")/env.sh"        # scripts/ 里的入口
#     source "$(dirname "$0")/lib.sh"        # natives/ 里的步骤（内部会 source 本文件）
# 不要在别处再定义 ROOT / WORK / 版本号。
# ============================================================================
set -euo pipefail

ENV_SH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ENV_SH/.." && pwd)"
export ROOT

# ---- 版本真源 -----------------------------------------------------------------
set -a
# shellcheck source=../config/versions.env
. "$ROOT/config/versions.env"
set +a

ABI="$TARGET_ABI"

# ---- 目录布局 -----------------------------------------------------------------
WORK="$ROOT/work"
NATIVES_WORK="$WORK/natives"      # 原生库源码缓存 + 中间对象
JRE_WORK="$WORK/jre"             # JDK/NDK/boot JDK 工作区（jre/ 里的脚本在此 cwd 运行）
BUILD="$ROOT/build"
NATIVES_BUILD="$BUILD/natives"    # 原生库输出（java/ 与 natives/）
JRE_BUILD="$BUILD/jre"            # JRE 暂存镜像
DIST="$ROOT/dist"                 # 对外产物
JRE_RECIPE="$ROOT/jre"
NATIVES_RECIPE="$ROOT/natives"
JRE_STAGE="$JRE_BUILD/stage"
NATIVES_STAGE="$NATIVES_BUILD/stage"

JOBS="${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}"

# 统一 locale，但必须是 UTF-8：JDK 用 sun.jnu.encoding 解析路径，在
# LC_ALL=C 下遇到非 ASCII 的 cwd（比如 /home/xxx/桌面/…）会把相对路径解析成
# "file not found"。C.UTF-8 在 glibc 2.35+ 自带，退化时才用 C。
if locale -a 2>/dev/null | tr 'A-Z' 'a-z' | grep -qxE 'c\.utf-?8'; then
    export LC_ALL=C.UTF-8 LANG=C.UTF-8
else
    export LC_ALL=C LANG=C
fi

case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)          HOST_TAG=linux-x86_64 ;;
    Linux-aarch64)         HOST_TAG=linux-x86_64 ;;   # NDK 只发 x86_64 host 包
    Darwin-arm64)          HOST_TAG=darwin-x86_64 ;;
    Darwin-x86_64)         HOST_TAG=darwin-x86_64 ;;
    *)                     HOST_TAG=linux-x86_64 ;;
esac

# ---- NDK ---------------------------------------------------------------------
# 原生库用 r30，JRE 用 r28（见 config/versions.env 的说明）。
# 覆盖方式：NATIVES_NDK=/path/to/ndk  JRE_NDK=/path/to/ndk
NDK_NATIVES="${NATIVES_NDK:-${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-$HOME/android-ndk-$NATIVES_NDK_VERSION}}}"
NDK_JRE="${JRE_NDK:-$JRE_WORK/android-ndk-$JRE_NDK_VERSION}"

# ---- 构建期 JDK（javac/jar，只有原生库的 Java 部分用） -------------------------
# 要求支持 `javac --release 8`（LWJGL 打补丁的 Java 类按 8 编）。
resolve_build_jdk() {
    local candidates=() c
    [ -n "${BUILD_JDK:-}" ] && candidates+=("$BUILD_JDK")
    [ -n "${JAVA_HOME:-}" ] && candidates+=("$JAVA_HOME")
    for c in "$WORK"/toolchains/jdk-21*/ "$HOME"/.sdkman/candidates/java/21*/ \
             "$HOME"/.sdkman/candidates/java/25*/ "$HOME"/.sdkman/candidates/java/current/ \
             /usr/lib/jvm/*/; do
        [ -d "$c" ] && candidates+=("${c%/}")
    done
    command -v javac >/dev/null 2>&1 && candidates+=("$(dirname "$(dirname "$(command -v javac)")")")
    local tmp
    tmp="$(mktemp -d)"
    printf 'public class Probe {}\n' > "$tmp/Probe.java"
    for c in "${candidates[@]}"; do
        [ -x "$c/bin/javac" ] || continue
        if "$c/bin/javac" --release 8 -d "$tmp/out" "$tmp/Probe.java" >/dev/null 2>&1; then
            rm -rf "$tmp"
            echo "$c"
            return 0
        fi
    done
    rm -rf "$tmp"
    return 1
}

# 找不到也不在这里退出：install-deps.sh / make deps 需要先能跑起来。
# 真正用 javac 的步骤会调 require_build_jdk。
if JAVA_HOME="$(resolve_build_jdk)"; then
    HAVE_BUILD_JDK=1
else
    JAVA_HOME=""
    HAVE_BUILD_JDK=0
fi
JNI_INCLUDE="${JAVA_HOME:+$JAVA_HOME/include}"
JNI_PLATFORM_INCLUDE="${JAVA_HOME:+$JAVA_HOME/include/linux}"

# ---- 小工具 -------------------------------------------------------------------
require_tool() {
    command -v "$1" >/dev/null || { echo "missing tool: $1" >&2; exit 1; }
}

die() { echo "error: $*" >&2; exit 1; }
info() { printf '\n== %s\n' "$*" >&2; }

require_build_jdk() {
    [ "$HAVE_BUILD_JDK" = 1 ] && return 0
    cat >&2 <<EOF
error: 找不到支持 'javac --release 8' 的构建期 JDK（LWJGL 的补丁类要按 Java 8 编）。

  ./scripts/install-deps.sh        # 会自动下 Temurin 21 到 work/toolchains/
  或 export BUILD_JDK=/path/to/jdk21
EOF
    exit 1
}

# ---- 依赖装到位（可选）：下载缺失的 NDK / 构建期 JDK ---------------------------
# 只在 install-deps.sh 里显式调用；构建脚本不会偷偷下载。
ensure_natives_ndk() {
    require_tool curl
    require_tool unzip
    local ver="$NATIVES_NDK_VERSION"
    local zip="$WORK/android-ndk-$ver-linux.zip"
    local clang="$NDK_NATIVES/toolchains/llvm/prebuilt/$HOST_TAG/bin/aarch64-linux-android${NATIVES_API}-clang"
    [ -x "$clang" ] && return 0
    [ -n "${NATIVES_NDK:-}" ] && die "NATIVES_NDK=$NATIVES_NDK 不可用（缺 $clang）"
    mkdir -p "$WORK"
    [ -f "$zip" ] || curl -fL --retry 3 -o "$zip" \
        "https://dl.google.com/android/repository/android-ndk-$ver-linux.zip"
    unzip -q -o "$zip" -d "$HOME"
    [ -x "$clang" ] || die "NDK 解压后仍找不到 clang：$clang"
}

ensure_jre_ndk() {
    require_tool curl
    require_tool unzip
    local clang="$NDK_JRE/toolchains/llvm/prebuilt/$HOST_TAG/bin/clang"
    [ -x "$clang" ] && return 0
    [ -n "${JRE_NDK:-}" ] && die "JRE_NDK=$JRE_NDK 不可用（缺 $clang）"
    mkdir -p "$JRE_WORK"
    local zip="$WORK/android-ndk-$JRE_NDK_VERSION-linux.zip"
    [ -f "$zip" ] || curl -fL --retry 3 -o "$zip" \
        "https://dl.google.com/android/repository/android-ndk-$JRE_NDK_VERSION-linux.zip"
    unzip -q -o "$zip" -d "$JRE_WORK"
}

ensure_build_jdk() {
    [ "$HAVE_BUILD_JDK" = 1 ] && return 0
    require_tool curl
    require_tool tar
    local dest="$WORK/toolchains"
    mkdir -p "$dest"
    curl -fL --retry 3 -o "$dest/temurin21.tar.gz" \
        'https://api.adoptium.net/v3/binary/latest/21/ga/linux/x64/jdk/hotspot/normal/eclipse'
    tar xzf "$dest/temurin21.tar.gz" -C "$dest"
    rm -f "$dest/temurin21.tar.gz"
    local first
    first="$(ls -d "$dest"/jdk-21*/ | head -1)"
    [ -x "${first}bin/javac" ] || die "Temurin 21 解压后找不到 javac（$dest）"
    JAVA_HOME="${first%/}"
    HAVE_BUILD_JDK=1
    JNI_INCLUDE="$JAVA_HOME/include"
    JNI_PLATFORM_INCLUDE="$JAVA_HOME/include/linux"
}
# 与旧脚本的变量名对齐，避免步骤脚本大改
export ROOT WORK NATIVES_WORK JRE_WORK BUILD NATIVES_BUILD JRE_BUILD DIST \
       JRE_RECIPE NATIVES_RECIPE JRE_STAGE NATIVES_STAGE JOBS HOST_TAG ABI \
       NDK_NATIVES NDK_JRE JAVA_HOME JNI_INCLUDE JNI_PLATFORM_INCLUDE HAVE_BUILD_JDK
