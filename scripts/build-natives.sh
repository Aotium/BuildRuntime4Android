#!/usr/bin/env bash
# ============================================================================
# scripts/build-natives.sh —— 编全部原生库（LWJGL 3.4.3 / SDL3 / shaderc /
# SPIRV-Cross / FreeType / OpenAL Soft / jemalloc / JNA dispatch / Java jar）
# ============================================================================
set -euo pipefail
source "$(dirname "$0")/env.sh"

if [ ! -x "$NDK_NATIVES/toolchains/llvm/prebuilt/$HOST_TAG/bin/aarch64-linux-android${NATIVES_API}-clang" ]; then
    cat >&2 <<EOF
找不到原生库用的 Android NDK：$NDK_NATIVES

  wget https://dl.google.com/android/repository/android-ndk-${NATIVES_NDK_VERSION}-linux.zip
  unzip android-ndk-${NATIVES_NDK_VERSION}-linux.zip -d "\$HOME"
  # 或：export NATIVES_NDK=/path/to/android-ndk-${NATIVES_NDK_VERSION}
EOF
    exit 1
fi

bash "$NATIVES_RECIPE/build-all.sh"
