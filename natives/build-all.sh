#!/usr/bin/env bash
# ============================================================================
# natives/build-all.sh —— 顺序执行原生库的全部构建步骤
# 产物：build/natives/natives/*.so、build/natives/java/lwjgl/<ver>/*.jar
# 之后由 scripts/package.sh 负责暂存与打包。
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"

STEPS=(
    build-lwjgl.sh
    build-java.sh
    build-sdl3.sh
    build-shaderc.sh
    build-spirv-cross.sh
    build-freetype.sh
    build-jemalloc.sh
    build-openal.sh
    fetch-jna.sh
)

for step in "${STEPS[@]}"; do
    printf '\n########## %s ##########\n' "$step" >&2
    bash "$step"
done

echo
echo "原生库构建完成：$(dirname "$0")/../build/natives"
