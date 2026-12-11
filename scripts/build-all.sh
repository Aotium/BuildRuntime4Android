#!/usr/bin/env bash
# ============================================================================
# scripts/build-all.sh —— 一条命令编出 Android 运行时 + 原生库 + 产物
#
#   scripts/build-all.sh            全量：JRE → 原生库 → 合并打包
#   scripts/build-all.sh natives    只做原生库（LWJGL/SDL3/OpenAL/…）+ 打包
#   scripts/build-all.sh jre        只做 JRE + 打包
#   scripts/build-all.sh package    只打包（用已有 build/ 产物）
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
HERE="$PWD/scripts"

MODE="${1:-all}"
case "$MODE" in
    all|runtime)
        bash "$HERE/build-jre.sh"
        bash "$HERE/build-natives.sh"
        bash "$HERE/package.sh"
        ;;
    natives)
        bash "$HERE/build-natives.sh"
        bash "$HERE/package.sh" natives
        ;;
    jre)
        bash "$HERE/build-jre.sh"
        bash "$HERE/package.sh" jre
        ;;
    package)
        bash "$HERE/package.sh"
        ;;
    -h|--help|help)
        sed -n '2,12p' "$0"
        ;;
    *)
        echo "未知模式：$MODE（all | natives | jre | package）" >&2
        exit 2
        ;;
esac
