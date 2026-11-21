#!/bin/bash
set -e
. set_devkit_path.sh

export FREETYPE_DIR=$PWD/freetype-$BUILD_FREETYPE_VERSION/build_android-$TARGET_SHORT
export CUPS_DIR=$PWD/cups-2.2.4
export CFLAGS+=" -DLE_STANDALONE"
if [[ "$TARGET_JDK" == "arm" ]]
then
  export CFLAGS+=" -O3 -D__thumb__"
  export CFLAGS+=" -Dfseeko=fseek -Dftello=ftell"
else
  export CFLAGS+=" -O3"
fi

ln -s -f /usr/include/X11 $ANDROID_INCLUDE/
ln -s -f /usr/include/fontconfig $ANDROID_INCLUDE/
platform_args="--with-toolchain-type=gcc \
  --with-freetype-include=$FREETYPE_DIR/include/freetype2 \
  --with-freetype-lib=$FREETYPE_DIR/lib \
  --build=x86_64-unknown-linux-gnu \
  "
AUTOCONF_x11arg="--x-includes=$ANDROID_INCLUDE/X11"
AUTOCONF_EXTRA_ARGS+="OBJCOPY=$OBJCOPY \
  AR=$AR \
  STRIP=$STRIP \
  "

export BOOT_JDK=$PWD/jdk-27.0.1.1+4
export CFLAGS+=" -DANDROID -D__ANDROID__=1 -Wno-int-conversion -Wno-error=implicit-function-declaration"
export LDFLAGS+=" -L$PWD/dummy_libs" 

# Create dummy libraries so we won't have to remove them in OpenJDK makefiles
mkdir -p dummy_libs
ar cru dummy_libs/libpthread.a
ar cru dummy_libs/librt.a
ar cru dummy_libs/libthread_db.a

# fix building libjawt
ln -s -f $CUPS_DIR/cups $ANDROID_INCLUDE/

cd openjdk

# Android patches are already committed on the `android28` HEAD of this clone:
#   git log -1   ->  "android: jdk25 platform patch rebased onto jdk28 + manual fixes"
# (the original queue is ../patches/jdk25u_android.diff, 52 files, 43 applied as-is)
if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "warning: openjdk tree is dirty; the build uses the working tree as-is"
fi

# Vendor identity: this is Tessera's build of OpenJDK 28 plus the Android patch
# set, not an Adoptium/Temurin build. --with-vendor-version-string lands in
# IMPLEMENTOR_VERSION (release file) and java.vendor.version, so a bug report
# points back at the exact patched commit.
VENDOR_VERSION_STRING="28-android-$(git rev-parse --short HEAD)"

bash ./configure \
    --with-boot-jdk=$BOOT_JDK \
    --with-vendor-name="Tessera" \
    --with-vendor-url="https://github.com/Tessera-Launcher" \
    --with-vendor-version-string="$VENDOR_VERSION_STRING" \
    --openjdk-target=$TARGET \
    --with-extra-cflags="$CFLAGS" \
    --with-extra-cxxflags="$CFLAGS" \
    --with-extra-ldflags="$LDFLAGS" \
    --disable-precompiled-headers \
    --disable-warnings-as-errors \
    --enable-option-checking=fatal \
    --enable-headless-only=yes \
    --with-jvm-variants=$JVM_VARIANTS \
    --with-jvm-features=-dtrace,-zero,-vm-structs,-epsilongc \
    --with-cups-include=$CUPS_DIR \
    --with-devkit=$TOOLCHAIN \
    --with-native-debug-symbols=external \
    --with-debug-level=$JDK_DEBUG_LEVEL \
    --with-fontconfig-include=$ANDROID_INCLUDE \
    $AUTOCONF_x11arg $AUTOCONF_EXTRA_ARGS \
    --x-libraries=/usr/lib \
        $platform_args || \
error_code=$?
if [[ "$error_code" -ne 0 ]]; then
  echo "\n\nCONFIGURE ERROR $error_code , config.log:"
  cat config.log
  exit $error_code
fi

jobs=$(nproc)

cd build/${JVM_PLATFORM}-${TARGET_JDK}-${JVM_VARIANTS}-${JDK_DEBUG_LEVEL}
make JOBS=$jobs images || \
error_code=$?
if [[ "$error_code" -ne 0 ]]; then
  echo "Build failure, exited with code $error_code. Trying again."
  make JOBS=$jobs images
fi
