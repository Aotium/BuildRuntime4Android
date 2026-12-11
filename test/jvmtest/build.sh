#!/usr/bin/env bash
# ============================================================================
# test/jvmtest/build.sh —— 手工打包 JvmTest demo APK（aapt2 → javac → d8 →
# zip → zipalign → apksigner）。没有 Gradle，除依赖本地 SDK/NDK 外不需要联网。
#
# 需要：
#   ANDROID_SDK_ROOT（或 ANDROID_HOME）里有 build-tools、platforms/android-33
#   ANDROID_BUILD_TOOLS=<版本>     覆盖 build-tools 版本（默认取最新）
#   TEST_PLATFORM_API=<api>        覆盖编译用 platform（默认 33）
# 环境变量（NDK/API/JDK）都来自 scripts/env.sh。
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"
source "$(cd ../.. && pwd)/scripts/env.sh"

SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Android/Sdk}}"
[ -d "$SDK" ] || die "找不到 Android SDK：$SDK（设 ANDROID_SDK_ROOT）"

if [ -n "${ANDROID_BUILD_TOOLS:-}" ]; then
    BT="$SDK/build-tools/$ANDROID_BUILD_TOOLS"
else
    BT="$(ls -d "$SDK"/build-tools/*/ 2>/dev/null | sort -V | tail -1)"
    BT="${BT%/}"
fi
[ -x "$BT/aapt2" ] || die "build-tools 不完整：$BT"

PLATFORM_API="${TEST_PLATFORM_API:-33}"
PLATFORM="$SDK/platforms/android-$PLATFORM_API/android.jar"
[ -f "$PLATFORM" ] || die "缺少 $PLATFORM"

NDK="$NDK_NATIVES"
[ -x "$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin/aarch64-linux-android${JRE_API}-clang" ] \
    || die "缺少 NDK（$NDK）里的 aarch64-linux-android${JRE_API}-clang"
HOST_JAVAC="$JAVA_HOME/bin/javac"
HOST_JAR="$JAVA_HOME/bin/jar"

echo "== native"
rm -rf build/lib && mkdir -p build/lib/arm64-v8a
"$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin/aarch64-linux-android${JRE_API}-clang" \
    -shared -fPIC -O2 -Wall -o build/lib/arm64-v8a/libjvmtest.so \
    app/jni/jvmtest.c -llog

echo "== app classes"
rm -rf build/classes && mkdir -p build/classes
"$HOST_JAVAC" -nowarn --release 11 -classpath "$PLATFORM" \
    -d build/classes app/src/com/aotium/jvmtest/*.java

echo "== dex"
rm -rf build/dex && mkdir -p build/dex
"$BT/d8" --min-api "$JRE_API" --lib "$PLATFORM" --output build/dex \
    $(find build/classes -name '*.class')

# 测试 jar 跑在 JRE 里（JDK 28），要能用到 virtual threads 之类的新 API，
# 所以不钉 --release，按构建期 JDK 的默认 target 走（≤ JRE 的版本即可）。
echo "== test jar (runs inside the JRE)"
rm -rf build/testclasses && mkdir -p build/testclasses
"$HOST_JAVAC" -nowarn -d build/testclasses app/test/TestMain.java
mkdir -p assets
"$HOST_JAR" cf assets/test.jar -C build/testclasses .

echo "== agent jar (proves -javaagent works)"
rm -rf build/agentclasses && mkdir -p build/agentclasses
"$HOST_JAVAC" -nowarn -d build/agentclasses app/test/Agent.java
printf 'Manifest-Version: 1.0\nPremain-Class: Agent\n\n' > build/agent.mf
"$HOST_JAR" cfm assets/agent.jar build/agent.mf -C build/agentclasses .

echo "== assets/jre.zip"
if [ ! -f assets/jre.zip ]; then
    [ -d "$JRE_STAGE/lib" ] || die "build/jre/stage 不存在：先跑 make jre（或 scripts/build-jre.sh）"
    bash ./prepare-jre.sh
fi

echo "== aapt2 link"
rm -f build/base.apk
"$BT/aapt2" link -o build/base.apk -I "$PLATFORM" \
    --manifest AndroidManifest.xml -A assets \
    --min-sdk-version "$JRE_API" --target-sdk-version 33

echo "== package"
cp build/base.apk build/unsigned.apk
(cd build/dex && zip -q -X ../unsigned.apk classes.dex)
(cd build && zip -q -X -r unsigned.apk lib)

echo "== align + sign"
if [ ! -f debug.keystore ]; then
    "$JAVA_HOME/bin/keytool" -genkeypair -keystore debug.keystore \
        -storepass android -keypass android -alias androiddebugkey \
        -dname "CN=Android Debug,O=Android,C=US" \
        -keyalg RSA -keysize 2048 -validity 10000 >/dev/null 2>&1
fi
"$BT/zipalign" -f 4 build/unsigned.apk build/aligned.apk
rm -f JvmTest.apk
"$BT/apksigner" sign --ks debug.keystore --ks-pass pass:android --key-pass pass:android \
    --out JvmTest.apk build/aligned.apk
ls -lh JvmTest.apk
