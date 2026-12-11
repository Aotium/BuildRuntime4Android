#!/usr/bin/env bash
# ============================================================================
# scripts/build-natives.sh —— 编全部原生库（LWJGL 3.4.3 / SDL3 / shaderc /
# SPIRV-Cross / FreeType / OpenAL Soft / jemalloc / JNA dispatch / Java jar）
# ============================================================================
set -euo pipefail
source "$(dirname "$0")/env.sh"

# NDK 缺失时自动下载（只有默认路径才会下；指定了 NATIVES_NDK 就直接报错）
if [ ! -x "$NDK_NATIVES/toolchains/llvm/prebuilt/$HOST_TAG/bin/aarch64-linux-android${NATIVES_API}-clang" ]; then
    info "原生库 NDK 不在 $NDK_NATIVES，准备下载 $NATIVES_NDK_VERSION"
    ensure_natives_ndk
fi

bash "$NATIVES_RECIPE/build-all.sh"
