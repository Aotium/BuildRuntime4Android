#!/bin/bash
# Unpack the safe-profile JRE and turn it into assets/jre.zip (the app unzips it
# at first launch). Adds libc++_shared.so, which is a build-toolchain runtime and
# therefore not part of the JDK image itself.
set -e
cd "$(dirname "$0")"

JRE_TAR=../jre28-build/jre28-arm64-20261121-release.tar.xz   # PROFILE=safe
NDK=/home/ygbs/桌面/BuildJRE4Android/jre28-build/android-ndk-r28
STAGE=build/jre-stage

rm -rf "$STAGE" assets/jre.zip
mkdir -p "$STAGE" assets
tar xJf "$JRE_TAR" -C "$STAGE"

# The JRE's libjvm.so links against the NDK's shared libc++; the JDK image does
# not ship it, so the launcher has to.
cp "$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" \
   "$STAGE/lib/"

# bin/ is the native java launcher: useless on Android (no execve of app data)
rm -rf "$STAGE/bin"

# Keep the legal notices, drop the per-module symlink forest.
du -sh "$STAGE"
(cd "$STAGE" && zip -q -r -X ../../assets/jre.zip .)
ls -lh assets/jre.zip
unzip -l assets/jre.zip | tail -3
