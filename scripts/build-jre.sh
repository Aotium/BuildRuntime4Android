#!/usr/bin/env bash
# ============================================================================
# scripts/build-jre.sh —— 交叉编译 JDK/OpenJDK 到 Android aarch64（bionic）
#
#   work/jre/                  工作区（NDK r28、boot JDK 27、openjdk、freetype…）
#   jre/                       recipe：补丁、set_devkit_path.sh、各步骤脚本
#
# 步骤可单独跑（JRE_STEPS 逗号分隔，默认全跑）：
#   deps       下载 NDK r28 + boot JDK 27 + freetype/cups
#   libs       编 freetype（JDK 的图形依赖）
#   jdk        clone openjdk + 打 Android 补丁 + configure + make images
#   image      jlink 出 PROFILE=safe|full 的运行时镜像（jreout/）
#   pack       termux-elf-cleaner + strip → jre28-arm64-<date>-<debug>.tar.xz
#
#   JRE_STEPS=image,pack scripts/build-jre.sh      # 只重做镜像与打包
# ============================================================================
set -euo pipefail
source "$(dirname "$0")/env.sh"

STEPS="${JRE_STEPS:-deps,libs,jdk,image,pack}"
want() { case ",$STEPS," in *,$1,*) return 0 ;; *) return 1 ;; esac; }

require_tool git
require_tool python3

# ---- 工作区：把 recipe 链进来，脚本按 cwd 工作 ---------------------------------
mkdir -p "$JRE_WORK"
for f in "$JRE_RECIPE"/*.sh "$JRE_RECIPE"/android-wrapped-clang "$JRE_RECIPE"/android-wrapped-clang++ \
         "$JRE_RECIPE"/patches "$JRE_RECIPE"/jre_override "$JRE_RECIPE"/awt_xawt \
         "$JRE_RECIPE"/REPRODUCE.md; do
    ln -sfn "$f" "$JRE_WORK/$(basename "$f")"
done
chmod +x "$JRE_WORK/android-wrapped-clang" "$JRE_WORK/android-wrapped-clang++" 2>/dev/null || true
cd "$JRE_WORK"

export TARGET=aarch64-linux-android
export TARGET_JDK=aarch64
export TARGET_SHORT=arm64

# ---- deps ---------------------------------------------------------------------
if want deps; then
    info "deps: NDK $JRE_NDK_VERSION"
    if [ ! -x "$NDK_JRE/toolchains/llvm/prebuilt/$HOST_TAG/bin/clang" ]; then
        if [ -n "${JRE_NDK:-}" ]; then
            die "JRE_NDK=$JRE_NDK 不是可用的 NDK（缺 toolchains/llvm/prebuilt/$HOST_TAG/bin/clang）"
        fi
        ZIP="$JRE_WORK/android-ndk-$JRE_NDK_VERSION-linux.zip"
        if [ ! -f "$ZIP" ]; then
            echo "下载 NDK $JRE_NDK_VERSION（约 700 MB）…"
            curl -fL --retry 3 -o "$ZIP" \
                "https://dl.google.com/android/repository/android-ndk-$JRE_NDK_VERSION-linux.zip"
        fi
        unzip -q -o "$ZIP" -d "$JRE_WORK"
    else
        echo "NDK 已就绪：$NDK_JRE"
    fi
    export ANDROID_NDK_ROOT="$NDK_JRE"

    if [ ! -d "$JRE_WORK/$BOOT_JDK_DIR" ]; then
        info "deps: boot JDK（N-1 规则，Temurin 27）"
        curl -fL --retry 3 -o "$JRE_WORK/jdk27.tar.gz" "$BOOT_JDK_URL"
        tar xf "$JRE_WORK/jdk27.tar.gz" -C "$JRE_WORK"
        rm -f "$JRE_WORK/jdk27.tar.gz"
    else
        echo "boot JDK 已就绪：$JRE_WORK/$BOOT_JDK_DIR"
    fi

    if [ ! -d "$JRE_WORK/freetype-$BUILD_FREETYPE_VERSION" ] || [ ! -d "$JRE_WORK/cups-$CUPS_VERSION" ]; then
        info "deps: freetype $BUILD_FREETYPE_VERSION + cups $CUPS_VERSION 源码"
        (
          curl -fL --retry 3 -O "https://downloads.sourceforge.net/project/freetype/freetype2/$BUILD_FREETYPE_VERSION/freetype-$BUILD_FREETYPE_VERSION.tar.gz"
          tar xf "freetype-$BUILD_FREETYPE_VERSION.tar.gz"
          curl -fL --retry 3 -O "https://github.com/apple/cups/releases/download/v$CUPS_VERSION/cups-$CUPS_VERSION-source.tar.gz"
          tar xf "cups-$CUPS_VERSION-source.tar.gz"
          rm -f "freetype-$BUILD_FREETYPE_VERSION.tar.gz" "cups-$CUPS_VERSION-source.tar.gz" )
    else
        echo "freetype/cups 源码已就绪"
    fi
fi

# 后续步骤要能自己算出 NDK/CC，这里统一导出
export ANDROID_NDK_ROOT="${ANDROID_NDK_ROOT:-$NDK_JRE}"

# ---- libs ---------------------------------------------------------------------
if want libs; then
    info "libs: freetype（--without-bzip2 --without-brotli）"
    bash ./build_libs.sh
fi

# ---- jdk ----------------------------------------------------------------------
jre_preflight() {
    local missing=()
    for t in autoconf make cmake; do
        command -v "$t" >/dev/null 2>&1 || missing+=("$t")
    done
    local h
    for h in /usr/include/X11/Xlib.h /usr/include/fontconfig/fontconfig.h \
             /usr/include/alsa/asoundlib.h; do
        [ -f "$h" ] || missing+=("${h#/usr/include/}")
    done
    if [ "${#missing[@]}" -ne 0 ]; then
        echo "缺少 JRE configure 需要的组件：${missing[*]}" >&2
        echo "跑 ./scripts/install-deps.sh（或 make deps）补齐。" >&2
        exit 1
    fi
}

if want jdk; then
    jre_preflight
    if [ ! -d openjdk/.git ]; then
        info "jdk: clone openjdk/jdk（master = JDK $JDK_FEATURE）"
        bash ./clone_jdk.sh
        info "jdk: 应用 Android 补丁 patches/jdk28_android.diff"
        ( cd openjdk && git apply ../patches/jdk28_android.diff ) || die \
            "补丁没有干净应用：上游 master 已前进，按 docs/BUILD-LOG.md §3 逐条处理后再继续。"
    else
        echo "openjdk 源码已就绪：$JRE_WORK/openjdk"
        if git -C openjdk apply -R --check patches/jdk28_android.diff >/dev/null 2>&1; then
            echo "Android 补丁已在工作树里"
        else
            echo "注意：$JRE_WORK/openjdk 看起来没打 Android 补丁，构建会直接用当前工作树。" >&2
            echo "      需要补打就：cd $JRE_WORK/openjdk && git apply ../patches/jdk28_android.diff" >&2
        fi
    fi
    info "jdk: configure + make images（约 1 小时 / 4 核）"
    bash ./build_jdk.sh
fi

# ---- image --------------------------------------------------------------------
if want image; then
    info "image: jlink PROFILE=$JRE_PROFILE"
    PROFILE="$JRE_PROFILE" bash ./remove_jdk_debug_info.sh
fi

# ---- pack ---------------------------------------------------------------------
if want pack; then
    info "pack: termux-elf-cleaner + strip + tar.xz"
    bash ./tar_jdk.sh
    ls -lh "$JRE_WORK"/jre28-*-"$JDK_DEBUG_LEVEL".tar.xz
fi

echo
echo "JRE 构建完成。产物在 $JRE_WORK（tar.xz），下一步：scripts/stage-jre.sh"
