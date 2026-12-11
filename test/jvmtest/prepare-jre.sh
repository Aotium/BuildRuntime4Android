#!/usr/bin/env bash
# ============================================================================
# test/jvmtest/prepare-jre.sh —— 把暂存好的 JRE 镜像打成 assets/jre.zip
#
# demo app 首次启动时把它解到 filesDir 再 dlopen libjvm.so。
# 用 scripts/stage-jre.sh 的产物（build/jre/stage），没有就先跑一次。
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"
source "$(cd ../.. && pwd)/scripts/env.sh"

if [ ! -d "$JRE_STAGE/lib" ]; then
    echo "build/jre/stage 不存在，先暂存 JRE 镜像…"
    bash "$ROOT/scripts/stage-jre.sh"
fi

STAGE=build/jre-stage
rm -rf "$STAGE" assets/jre.zip
mkdir -p "$STAGE" assets

cp -a "$JRE_STAGE"/. "$STAGE"/

du -sh "$STAGE"
(cd "$STAGE" && zip -q -r -X ../../assets/jre.zip .)
ls -lh assets/jre.zip
unzip -l assets/jre.zip | tail -3
