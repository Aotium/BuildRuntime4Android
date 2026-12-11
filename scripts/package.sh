#!/usr/bin/env bash
# ============================================================================
# scripts/package.sh —— 打包对外产物
#
#   scripts/package.sh           完整运行时（JRE + 原生库 + Java jar），启动器的默认产物
#   scripts/package.sh natives   只有原生库（旧 BuildNatives4Android 的产物）
#   scripts/package.sh jre       只有 JRE 镜像（旧 BuildJRE4Android 的产物）
#
# 产物全部落在 dist/：目录树 + .zip + 发布用 manifest + SHA256SUMS
#   完整  dist/tessera-runtime-<date>-arm64-v8a{,.zip}
#         dist/tessera-runtime-manifest.json
#   原生  dist/tessera-natives-<lwjgl>-arm64-v8a{,.zip}
#         dist/tessera-natives-manifest.json
#   JRE   dist/tessera-jre-<date>-arm64-v8a{,.zip}
#         dist/tessera-jre-manifest.json
# ============================================================================
set -euo pipefail
source "$(dirname "$0")/env.sh"

MODE="${1:-full}"
case "$MODE" in
    full|natives|jre) ;;
    -h|--help|help) sed -n '2,20p' "$0"; exit 0 ;;
    *) die "未知模式 $MODE（full | natives | jre）" ;;
esac

require_tool python3
require_tool zip
require_tool sha256sum

RUNTIME_DATE="${RUNTIME_DATE:-$(date -u +%Y%m%d)}"
mkdir -p "$DIST"

# ---- 1. 准备好两个暂存区 ------------------------------------------------------
need_jre=0
case "$MODE" in full|jre) need_jre=1 ;; esac

if [ "$MODE" != "jre" ]; then
    if [ ! -d "$NATIVES_STAGE/lwjgl" ]; then
        info "暂存原生库"
        bash "$NATIVES_RECIPE/stage.sh"
    fi
fi
if [ "$need_jre" -eq 1 ]; then
    if [ ! -d "$JRE_STAGE/lib" ]; then
        info "暂存 JRE"
        bash "$(dirname "$0")/stage-jre.sh"
    fi
fi

# ---- 2. 组装产物目录 ----------------------------------------------------------
case "$MODE" in
    full)    STAGE="$DIST/tessera-runtime-$RUNTIME_DATE-$ABI"
             ZIP="$DIST/tessera-runtime-$RUNTIME_DATE-$ABI.zip"
             RELEASE_MANIFEST="$DIST/tessera-runtime-manifest.json" ;;
    natives) STAGE="$DIST/tessera-natives-$TARGET_LWJGL_VERSION-$ABI"
             ZIP="$DIST/tessera-natives-$TARGET_LWJGL_VERSION-$ABI.zip"
             RELEASE_MANIFEST="$DIST/tessera-natives-manifest.json" ;;
    jre)     STAGE="$DIST/tessera-jre-$RUNTIME_DATE-$ABI"
             ZIP="$DIST/tessera-jre-$RUNTIME_DATE-$ABI.zip"
             RELEASE_MANIFEST="$DIST/tessera-jre-manifest.json" ;;
esac
rm -rf "$STAGE" "$ZIP" "$ZIP.sha256"
mkdir -p "$STAGE"

copy_tree() {  # copy_tree <src> <dst>
    mkdir -p "$2"
    ( cd "$1" && find . -mindepth 1 -maxdepth 1 -exec cp -a {} "$2"/ \; )
}

case "$MODE" in
    full)
        copy_tree "$NATIVES_STAGE" "$STAGE"
        copy_tree "$JRE_STAGE" "$STAGE/jre"
        ;;
    natives) copy_tree "$NATIVES_STAGE" "$STAGE" ;;
    jre)     copy_tree "$JRE_STAGE" "$STAGE" ;;
esac

# ---- 3. 每个文件一条 sha256 + manifest ----------------------------------------
( cd "$STAGE" && find . -type f ! -name SHA256SUMS ! -name manifest.json -print0 \
    | sort -z | xargs -0 sha256sum > SHA256SUMS )

JRE_INFO_JSON="$([ -f "$JRE_BUILD/info.json" ] && cat "$JRE_BUILD/info.json" || echo null)"

python3 - "$STAGE" "$MODE" "$RUNTIME_DATE" "$ABI" "$MIN_SDK" "$NATIVES_API" "$JRE_API" \
         "$NATIVES_NDK_VERSION" "$JRE_NDK_VERSION" "$JRE_INFO_JSON" <<'PY'
import hashlib, json, os, sys
from pathlib import Path

(stage, mode, date, abi, min_sdk, natives_api, jre_api,
 ndk_natives, ndk_jre, jre_info_raw) = sys.argv[1:]
root = Path(stage)
jre_info = json.loads(jre_info_raw) if jre_info_raw.strip() not in ('', 'null') else None

files = []
for p in sorted(root.rglob('*')):
    if not p.is_file() or p.name in {'SHA256SUMS', 'manifest.json'}:
        continue
    files.append({'path': p.relative_to(root).as_posix(),
                  'size': p.stat().st_size,
                  'sha256': hashlib.sha256(p.read_bytes()).hexdigest()})

components = {
    'lwjgl': os.environ.get('TARGET_LWJGL_VERSION'),
    'libffi': os.environ.get('TARGET_LIBFFI_VERSION'),
    'sdl3': os.environ.get('TARGET_SDL3_VERSION'),
    'shaderc': os.environ.get('TARGET_SHADERC_VERSION'),
    'spirv_cross': os.environ.get('TARGET_SPIRV_CROSS_VERSION'),
    'freetype': os.environ.get('TARGET_FREETYPE_VERSION'),
    'openal_soft': os.environ.get('TARGET_OPENAL_VERSION'),
    'oboe': os.environ.get('TARGET_OBOE_VERSION'),
    'jemalloc': os.environ.get('TARGET_JEMALLOC_VERSION'),
    'jna': os.environ.get('TARGET_JNA_VERSION'),
    'openjdk': jre_info['java_version'] if jre_info else None,
}

install = {
    'extract': 'unzip; 顶层没有额外目录',
    'classpath': 'lwjgl/<ver>/*.jar',
    'natives': 'lwjgl/<ver>/natives/<abi>, native/<abi>, jna/<ver>',
    'openal_driver': 'ALSOFT_DRIVERS=opensl 是默认推荐值；oboe 需先验证路由切换',
}
if mode in ('full', 'jre'):
    install['jre'] = ('解到 files/jre（jre/ 或 zip 根），保留 lib/ conf/ legal/ release；'
                      'targetSdk>=34 时必须把每个文件设为只读后再 dlopen')
    install['jre_dlopen'] = ('先 libc++_shared.so，再 lib/server/libjvm.so；'
                             '其余 .so 互相依赖，用多轮重试')

bundle = {'full': 'tessera-runtime', 'natives': 'tessera-natives', 'jre': 'tessera-jre'}[mode]
manifest = {
    'schema': 2,
    'name': bundle,
    'id': f'{bundle}-{date}-{abi}',
    'vendor': 'Tessera',
    'os': 'android',
    'libc': 'bionic',
    'abi': abi,
    'min_sdk': int(min_sdk),
    'api': {'natives': int(natives_api), 'jre': int(jre_api)},
    'ndk': {'natives': ndk_natives, 'jre': ndk_jre},
    'kind': mode,
    'lwjgl': os.environ.get('TARGET_LWJGL_VERSION'),
    'jre': jre_info,
    'components': components,
    'layout': ('jre/, lwjgl/<ver>/*.jar, lwjgl/<ver>/natives/<abi>/*.so, native/<abi>/*.so, '
               'jna/<ver>/libjnidispatch.so, licenses/'),
    'install': install,
    'files': files,
    'source': 'https://github.com/Aotium/BuildRuntime4Android',
    'license': 'GPL-3.0-or-later；随包组件保留各自许可证（见 licenses/）',
}
(root / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
print(f"manifest.json: {len(files)} files, kind={mode}")
PY

# ---- 4. zip + 发布用 manifest ------------------------------------------------
( cd "$STAGE" && zip -qr "$ZIP" . )
sha256sum "$ZIP" > "$ZIP.sha256"

python3 - "$ZIP" "$RELEASE_MANIFEST" "$STAGE/manifest.json" <<'PY'
import hashlib, json, sys
from pathlib import Path

zip_path, out_path, stage_manifest = (Path(a) for a in sys.argv[1:])
inner = json.loads(stage_manifest.read_text())
data = zip_path.read_bytes()
release = {
    'schema': 2,
    'id': inner['id'],
    'name': inner['name'],
    'kind': inner['kind'],
    'vendor': inner['vendor'],
    'os': inner['os'],
    'libc': inner['libc'],
    'abi': inner['abi'],
    'min_sdk': inner['min_sdk'],
    'api': inner['api'],
    'ndk': inner['ndk'],
    'components': inner['components'],
    'jre': inner.get('jre'),
    'layout': inner['layout'],
    'install': inner['install'],
    'files': {
        'zip': {
            'name': zip_path.name,
            'sha256': hashlib.sha256(data).hexdigest(),
            'size': len(data),
            'unpacked_size': sum(f['size'] for f in inner['files']),
            'count': len(inner['files']),
        },
        'manifest_inside': 'manifest.json',
        'sums_inside': 'SHA256SUMS',
    },
    'source': inner['source'],
    'license': inner['license'],
}
out_path.write_text(json.dumps(release, indent=2) + '\n')
print(f"release manifest: {out_path.name}  ({len(data)/1e6:.1f} MB zip)")
PY

( cd "$DIST" && sha256sum "$(basename "$ZIP")" "$(basename "$RELEASE_MANIFEST")" > SHA256SUMS )

echo
echo "产物：$STAGE"
echo "      $ZIP"
echo "      $RELEASE_MANIFEST"
echo "      $DIST/SHA256SUMS"
du -sh "$ZIP"
cat "$ZIP.sha256"
