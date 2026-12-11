#!/bin/bash
# Build the JvmTest APK by hand: aapt2 → javac → d8 → zip → zipalign → apksigner.
# No Gradle, no network beyond nothing: everything is local.
set -e
cd "$(dirname "$0")"

SDK=/home/ygbs/java/android-sdk
BT=$SDK/build-tools/34.0.0
PLATFORM=$SDK/platforms/android-33/android.jar
NDK=$SDK/ndk/27.2.12479018
HOST_JAVAC=/home/ygbs/桌面/BuildJRE4Android/jre28-build/jdk-27.0.1.1+4/bin/javac
HOST_JAR=/home/ygbs/桌面/BuildJRE4Android/jre28-build/jdk-27.0.1.1+4/bin/jar
API=28

echo "== native"
rm -rf build/lib && mkdir -p build/lib/arm64-v8a
$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android$API-clang \
    -shared -fPIC -O2 -Wall -o build/lib/arm64-v8a/libjvmtest.so \
    app/jni/jvmtest.c -llog

echo "== app classes"
rm -rf build/classes && mkdir -p build/classes
$HOST_JAVAC -nowarn -source 11 -target 11 -classpath "$PLATFORM" \
    -d build/classes app/src/com/tessera/jvmtest/*.java

echo "== dex"
rm -rf build/dex && mkdir -p build/dex
$BT/d8 --min-api $API --lib "$PLATFORM" --output build/dex \
    $(find build/classes -name '*.class')

echo "== test jar (runs inside the JRE)"
rm -rf build/testclasses && mkdir -p build/testclasses
$HOST_JAVAC -nowarn -d build/testclasses app/test/TestMain.java
mkdir -p assets
$HOST_JAR cf assets/test.jar -C build/testclasses .

echo "== agent jar (proves -javaagent works)"
rm -rf build/agentclasses && mkdir -p build/agentclasses
$HOST_JAVAC -nowarn -d build/agentclasses app/test/Agent.java
printf 'Manifest-Version: 1.0\nPremain-Class: Agent\n\n' > build/agent.mf
$HOST_JAR cfm assets/agent.jar build/agent.mf -C build/agentclasses .

echo "== assets/jre.zip"
if [ ! -f assets/jre.zip ]; then
  echo "assets/jre.zip missing — run ./prepare-jre.sh first" >&2
  exit 1
fi

echo "== aapt2 link"
rm -f build/base.apk
$BT/aapt2 link -o build/base.apk -I "$PLATFORM" \
    --manifest AndroidManifest.xml -A assets \
    --min-sdk-version $API --target-sdk-version 33

echo "== package"
cp build/base.apk build/unsigned.apk
(cd build/dex && zip -q -X ../unsigned.apk classes.dex)
(cd build && zip -q -X -r unsigned.apk lib)

echo "== align + sign"
if [ ! -f debug.keystore ]; then
  /home/ygbs/桌面/BuildJRE4Android/jre28-build/jdk-27.0.1.1+4/bin/keytool \
      -genkeypair -keystore debug.keystore -storepass android -keypass android \
      -alias androiddebugkey -dname "CN=Android Debug,O=Android,C=US" \
      -keyalg RSA -keysize 2048 -validity 10000 >/dev/null 2>&1
fi
$BT/zipalign -f 4 build/unsigned.apk build/aligned.apk
rm -f JvmTest.apk
$BT/apksigner sign --ks debug.keystore --ks-pass pass:android --key-pass pass:android \
    --out JvmTest.apk build/aligned.apk
ls -lh JvmTest.apk
