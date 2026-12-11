#!/usr/bin/env bash
# ============================================================================
# natives/stage.sh —— 把原生库构建产物整理成可发布的目录树
#
#   build/natives/stage/
#   ├── lwjgl/<ver>/           lwjgl*.jar + version
#   │   └── natives/<abi>/     liblwjgl*.so + libfreetype.so
#   ├── native/<abi>/          libSDL3/libshaderc/libspirv-cross/libopenal/libjemalloc/libc++_shared
#   ├── jna/<ver>/             libjnidispatch.so
#   └── licenses/
#
# 打包（zip + manifest + SHA256SUMS）由 scripts/package.sh 统一做。
# ============================================================================
set -euo pipefail
source "$(dirname "$0")/lib.sh"

STAGE="$NATIVES_STAGE"
LWJGL_ROOT="$STAGE/lwjgl/$LWJGL_VERSION"
LWJGL_OUT="$LWJGL_ROOT/natives/$ABI"
JAVA_OUT="$BUILD/java/lwjgl/$LWJGL_VERSION"
JNA_OUT="$STAGE/jna/$JNA_VERSION"
NATIVE_OUT="$STAGE/native/$ABI"
LICENSE_OUT="$STAGE/licenses"

required=(
    "$JAVA_OUT/lwjgl.jar"
    "$JAVA_OUT/lwjgl-sdl.jar"
    "$JAVA_OUT/lwjgl-glfw.jar"
    "$NATIVE_DIR/liblwjgl.so"
    "$NATIVE_DIR/liblwjgl_stb.so"
    "$NATIVE_DIR/liblwjgl_opengl.so"
    "$NATIVE_DIR/liblwjgl_vma.so"
    "$NATIVE_DIR/libSDL3.so"
    "$NATIVE_DIR/libshaderc.so"
    "$NATIVE_DIR/libspirv-cross.so"
    "$NATIVE_DIR/libfreetype.so"
    "$NATIVE_DIR/libopenal.so"
    "$NATIVE_DIR/libjemalloc.so"
    "$NATIVE_DIR/jna/$JNA_VERSION/libjnidispatch.so"
)
missing=0
for f in "${required[@]}"; do
    [ -f "$f" ] || { echo "missing build output: $f" >&2; missing=1; }
done
[ "$missing" -eq 0 ] || { echo "先跑 ./natives/build-all.sh（或 make natives）" >&2; exit 1; }

rm -rf "$STAGE"
mkdir -p "$LWJGL_OUT" "$NATIVE_OUT" "$LICENSE_OUT" "$JNA_OUT"

cp "$JAVA_OUT"/*.jar "$LWJGL_ROOT"/
cp "$JAVA_OUT/version" "$LWJGL_ROOT/version"
cp "$NATIVE_DIR"/liblwjgl*.so "$LWJGL_OUT"/
cp "$NATIVE_DIR/libfreetype.so" "$LWJGL_OUT"/
cp "$NATIVE_DIR/libSDL3.so" "$NATIVE_OUT"/
cp "$NATIVE_DIR/libshaderc.so" "$NATIVE_OUT"/
cp "$NATIVE_DIR/libspirv-cross.so" "$NATIVE_OUT"/
cp "$NATIVE_DIR/libopenal.so" "$NATIVE_OUT"/
cp "$NATIVE_DIR/libjemalloc.so" "$NATIVE_OUT"/

# libc++_shared.so 是 NDK 的运行库，原生库和 JRE 镜像自己都不带，打包时补上。
# （以前这一步靠手工把文件放进 NATIVE_DIR，缺了会直接打包失败）
CXX_SHARED="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so"
if [ -f "$NATIVE_DIR/libc++_shared.so" ]; then
    cp "$NATIVE_DIR/libc++_shared.so" "$NATIVE_OUT"/
elif [ -f "$CXX_SHARED" ]; then
    cp "$CXX_SHARED" "$NATIVE_OUT"/
else
    die "找不到 libc++_shared.so（NDK=$NDK），打包会缺这个运行库"
fi
cp "$NATIVE_DIR/jna/$JNA_VERSION/libjnidispatch.so" "$JNA_OUT"/

copy_license() {
    local src="$1" dst="$2"
    [ -f "$src" ] && cp "$src" "$LICENSE_OUT/$dst"
    return 0
}
copy_license "$WORK/lwjgl3/LICENSE.md" "LWJGL-BSD-3-Clause.txt"
copy_license "$WORK/libffi/LICENSE" "libffi-MIT.txt"
copy_license "$WORK/SDL/LICENSE.txt" "SDL3-Zlib.txt"
copy_license "$WORK/shaderc/LICENSE" "shaderc-Apache-2.0.txt"
copy_license "$WORK/SPIRV-Cross/LICENSE" "SPIRV-Cross-Apache-2.0.txt"
copy_license "$WORK/freetype/docs/FTL.TXT" "FreeType-FTL.txt"
copy_license "$WORK/freetype/docs/GPLv2.TXT" "FreeType-GPLv2.txt"
copy_license "$WORK/openal/COPYING" "OpenAL-Soft-LGPL-2.1.txt"
copy_license "$WORK/jemalloc/COPYING" "jemalloc-2-Clause-BSD.txt"
copy_license "$NDK/NOTICE" "libc++-NDK-NOTICE.txt"

echo "原生库已暂存：$STAGE"
(cd "$STAGE" && find . -type f | sed 's/^\.\///' | sort)
