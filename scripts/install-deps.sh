#!/usr/bin/env bash
# ============================================================================
# scripts/install-deps.sh —— 把构建环境准备好（可选，一次就够）
#
#   ./scripts/install-deps.sh           装系统包 + 下载缺失的 NDK / 构建期 JDK
#   ./scripts/install-deps.sh --check   只体检，不安装（缺东西时退出码 1）
#
# 装的东西：
#   1. 基础工具与头文件（构建期需要）：git curl make cmake python3 zip unzip autoconf、
#      X11/xtst/render/xext/xt、fontconfig、elf、systemtap-sdt、alsa 的 dev 包
#      （JRE 的 configure 会去 /usr/include 找它们）
#   2. 原生库 NDK r30 → $HOME/android-ndk-r30
#   3. JRE NDK r28    → work/jre/android-ndk-r28（也可以让 build-jre.sh 自己下）
#   4. 构建期 JDK（需要 javac --release 8）→ work/toolchains/jdk-21*
#
# 已经有对应版本的 NDK/JDK 时不会重复下载。
# ============================================================================
set -euo pipefail
source "$(dirname "$0")/env.sh"

CHECK_ONLY=0
case "${1:-}" in
    --check|-c) CHECK_ONLY=1 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    "") ;;
    *) die "未知参数 $1（--check）" ;;
esac

missing_sys=0

report() { printf '  %-28s %s\n' "$1" "$2"; }
ok()   { [ "$CHECK_ONLY" = 1 ] && report "$1" "✓"; return 0; }
no()   { report "$1" "✗ $2"; missing_sys=1; }

# ---- 1. 基础工具 --------------------------------------------------------------
echo "== 工具"
for t in git curl make cmake python3 zip unzip autoconf sha256sum nproc; do
    if command -v "$t" >/dev/null 2>&1; then ok "$t"; else no "$t" "未安装"; fi
done

echo "== 头文件（JRE configure 用）"
declare -A HEADERS=(
    ["X11"]="/usr/include/X11/Xlib.h"
    ["Xrandr/Xrender/Xext/Xt"]="/usr/include/X11/extensions/Xrandr.h"
    ["fontconfig"]="/usr/include/fontconfig/fontconfig.h"
    ["elf"]="/usr/include/elf.h"
    ["alsa"]="/usr/include/alsa/asoundlib.h"
)
for name in "${!HEADERS[@]}"; do
    if [ -f "${HEADERS[$name]}" ]; then ok "$name"; else no "$name" "缺（apt: dev 包）"; fi
done
# dtrace probes 已经关掉（--with-jvm-features=-dtrace），sys/sdt.h 只是可选加分项
if [ -f /usr/include/sys/sdt.h ]; then ok "systemtap-sdt (可选)"; else report "systemtap-sdt (可选)" "— 不装也能编"; fi

# ---- 2. NDK / JDK -------------------------------------------------------------
echo "== 原生库 NDK（$NATIVES_NDK_VERSION）"
if [ -x "$NDK_NATIVES/toolchains/llvm/prebuilt/$HOST_TAG/bin/aarch64-linux-android${NATIVES_API}-clang" ]; then
    ok "$NDK_NATIVES"
else
    if [ "$CHECK_ONLY" = 1 ]; then
        report "$NDK_NATIVES" "— 缺（make deps 会自动下 ~700 MB）"
    else
        echo "  下载 NDK $NATIVES_NDK_VERSION → $HOME"
        ensure_natives_ndk
        report "$NDK_NATIVES" "✓"
    fi
fi

echo "== JRE NDK（$JRE_NDK_VERSION）"
if [ -x "$NDK_JRE/toolchains/llvm/prebuilt/$HOST_TAG/bin/clang" ]; then
    ok "$NDK_JRE"
else
    if [ "$CHECK_ONLY" = 1 ]; then
        report "$NDK_JRE" "— 缺（build-jre.sh / make deps 会自动下）"
    else
        echo "  下载 NDK $JRE_NDK_VERSION → $JRE_WORK"
        ensure_jre_ndk
        report "$NDK_JRE" "✓"
    fi
fi

echo "== 构建期 JDK（javac --release 8）"
if [ "${HAVE_BUILD_JDK:-0}" = 1 ]; then
    ok "$JAVA_HOME"
else
    if [ "$CHECK_ONLY" = 1 ]; then
        report "JDK" "— 缺（make deps 会自动下 Temurin 21）"
    else
        echo "  下载 Temurin 21 → $WORK/toolchains"
        ensure_build_jdk
        report "$JAVA_HOME" "✓"
    fi
fi

# ---- 3. 系统包 ---------------------------------------------------------------
if [ "$missing_sys" = 1 ] && [ "$CHECK_ONLY" = 0 ]; then
    if command -v apt >/dev/null 2>&1; then
        SUDO=""
        [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1 && SUDO="sudo"
        info "安装系统依赖（apt）"
        $SUDO apt update
        $SUDO apt -y install build-essential autoconf python3 python-is-python3 \
            zip unzip cmake pkg-config systemtap-sdt-dev libxtst-dev libasound2-dev \
            libelf-dev libfontconfig1-dev libx11-dev libxext-dev libxrandr-dev \
            libxrender-dev libxt-dev
    elif command -v dnf >/dev/null 2>&1; then
        SUDO=""
        [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1 && SUDO="sudo"
        info "安装系统依赖（dnf）"
        $SUDO dnf -y install gcc gcc-c++ make cmake git python3 zip unzip autoconf \
            systemtap-sdt-devel libXtst-devel alsa-lib-devel elfutils-libelf-devel \
            fontconfig-devel libX11-devel libXext-devel libXrandr-devel \
            libXrender-devel libXt-devel
    elif command -v pacman >/dev/null 2>&1; then
        info "安装系统依赖（pacman）"
        sudo pacman -S --needed --noconfirm base-devel cmake git python zip unzip \
            autoconf systemtap alsa-lib libelf fontconfig libx11 libxext libxrandr \
            libxrender libxtst
    else
        echo "!! 不认识这个发行版，请手工安装上面标 ✗ 的包。" >&2
    fi
    echo
    echo "装完后复查一遍：./scripts/install-deps.sh --check"
    exit 0
fi

if [ "$missing_sys" = 1 ]; then
    echo
    echo "上面有缺失项。执行 ./scripts/install-deps.sh（不加参数）来安装。"
    exit 1
fi

echo
echo "环境就绪。接下来：make（= JRE + 原生库 + 打包）"
