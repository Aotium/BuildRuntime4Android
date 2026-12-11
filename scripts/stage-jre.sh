#!/usr/bin/env bash
# ============================================================================
# scripts/stage-jre.sh —— 把 JRE 的 tar.xz 整理成启动器可直接解压的镜像
#
#   build/jre/stage/       lib/ conf/ legal/ release + lib/libc++_shared.so（无 bin/、无根目录）
#   build/jre/info.json    版本、profile、模块数、sha256（打包时写进 manifest）
#
# 与 jre/REPRODUCE.md 里 repack_jre.sh 的"每 ABI 拆分"不同，这里只留 arm64 一张镜像，
# 并删掉 bin/（Android 上不能 execve 应用私有目录里的程序，java 启动器用不到）。
# ============================================================================
set -euo pipefail
source "$(dirname "$0")/env.sh"

require_tool tar

# 最近一次 build-jre.sh 产出的 tar.xz；也可以用 JRE_TAR=... 指定
if [ -z "${JRE_TAR:-}" ]; then
    JRE_TAR="$(ls -t "$JRE_WORK"/jre28-*-"$JDK_DEBUG_LEVEL".tar.xz 2>/dev/null | head -1 || true)"
fi
[ -n "$JRE_TAR" ] && [ -f "$JRE_TAR" ] || die "找不到 JRE tar.xz，先跑 scripts/build-jre.sh（或设 JRE_TAR=...）"

mkdir -p "$JRE_BUILD"
rm -rf "$JRE_STAGE"
mkdir -p "$JRE_STAGE"

info "解包 $(basename "$JRE_TAR")"
tar xJf "$JRE_TAR" -C "$JRE_STAGE"

# bin/ 只有原生 java/javac 启动器，Android 上用不到，删掉省 ~2 MB
rm -rf "$JRE_STAGE/bin"

# libc++_shared.so：JRE 的 .so 全链在 bionic 的 libc++ 上，JDK 镜像本身不带它。
CXX_SHARED="$NDK_JRE/toolchains/llvm/prebuilt/$HOST_TAG/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so"
if [ -f "$CXX_SHARED" ]; then
    cp -f "$CXX_SHARED" "$JRE_STAGE/lib/libc++_shared.so"
elif [ ! -f "$JRE_STAGE/lib/libc++_shared.so" ]; then
    die "找不到 libc++_shared.so（NDK_JRE=$NDK_JRE）"
fi

# 保险起见再确认一次关键文件都在
for f in lib/server/libjvm.so lib/libjava.so lib/modules release; do
    [ -e "$JRE_STAGE/$f" ] || die "JRE 镜像缺 $f"
done

JAVA_VERSION="$(sed -n 's/^JAVA_VERSION="\(.*\)"/\1/p' "$JRE_STAGE/release" 2>/dev/null | head -1)"
SIZE_UNPACKED="$(du -sb "$JRE_STAGE" | cut -f1)"

python3 - "$JRE_STAGE" "$JRE_BUILD/info.json" "$JRE_TAR" "$JRE_PROFILE" "$MIN_SDK" \
         "$ABI" "$JAVA_VERSION" "$SIZE_UNPACKED" <<'PY'
import hashlib, json, os, sys
from pathlib import Path

stage, out, tar, profile, min_sdk, abi, java_version, size_unpacked = sys.argv[1:]
root = Path(stage)
h = hashlib.sha256()
for p in sorted(root.rglob('*')):
    if p.is_file():
        h.update(p.relative_to(root).as_posix().encode())
        h.update(p.read_bytes())
info = {
    'kind': 'jre',
    'java_version': java_version or '28',
    'profile': profile,
    'abi': abi,
    'min_sdk': int(min_sdk),
    'libc': 'bionic',
    'tar': os.path.basename(tar),
    'tar_sha256': hashlib.sha256(Path(tar).read_bytes()).hexdigest(),
    'image_sha256': h.hexdigest(),
    'size_unpacked': int(size_unpacked),
    'files': sum(1 for p in root.rglob('*') if p.is_file()),
}
Path(out).write_text(json.dumps(info, indent=2) + '\n')
print(f"jre stage: {info['files']} files, {int(size_unpacked)/1e6:.1f} MB, "
      f"java {info['java_version']}, profile {profile}")
PY

echo "JRE 已暂存：$JRE_STAGE（元数据 $JRE_BUILD/info.json）"
du -sh "$JRE_STAGE"
