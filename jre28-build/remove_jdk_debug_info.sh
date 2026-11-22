#!/bin/bash
set -e

. set_devkit_path.sh

targetpath=openjdk/build/${JVM_PLATFORM}-${TARGET_JDK}-${JVM_VARIANTS}-${JDK_DEBUG_LEVEL}

rm -rf dizout jreout jdkout dSYM-temp
mkdir -p dizout dSYM-temp/{lib,bin}

cp freetype-$BUILD_FREETYPE_VERSION/build_android-$TARGET_SHORT/lib/libfreetype.so $targetpath/images/jdk/lib/

cp -r $targetpath/images/jdk jdkout

# ---- what goes into the runtime image ---------------------------------------
# PROFILE=full  : the old FCL-style list (everything a JRE-ish image could want)
# PROFILE=safe  : Minecraft-complete, dev/debug tooling removed (default)
#
# There used to be a "min" profile without java.desktop. It is gone: the 26.x
# client imports javax.sound.sampled.AudioFormat in client/sounds and
# blaze3d/audio, and javax.sound lives in java.desktop. A classpath stub cannot
# replace it (platform module packages win), so java.desktop is mandatory.
PROFILE=${PROFILE:-safe}

FULL_MODULES="java.base java.compiler java.datatransfer java.desktop java.instrument java.logging java.management java.management.rmi java.naming java.net.http java.prefs java.rmi java.scripting java.se java.security.jgss java.security.sasl java.sql java.sql.rowset java.transaction.xa java.xml java.xml.crypto jdk.accessibility jdk.charsets jdk.crypto.cryptoki jdk.crypto.ec jdk.dynalink jdk.editpad jdk.httpserver jdk.jdwp.agent jdk.jfr jdk.localedata jdk.management jdk.management.agent jdk.management.jfr jdk.naming.dns jdk.naming.rmi jdk.net jdk.nio.mapmode jdk.sctp jdk.security.auth jdk.security.jgss jdk.unsupported jdk.xml.dom jdk.zipfs jdk.hotspot.agent jdk.incubator.vector"

# java.desktop stays: Tessera's legacy agent needs java.awt (Applet extends Panel,
# Main uses Frame/Window), and the surviving 1.0-1.5.2 clients open AWT windows.
# jdk.compiler + ct.sym, hotspot.agent, jfr, jdwp, jcmd and the jdk.* tool modules
# are not used by a launcher at runtime.
SAFE_MODULES="java.base java.compiler java.datatransfer java.desktop java.instrument java.logging java.management java.naming java.net.http java.prefs java.rmi java.scripting java.security.jgss java.security.sasl java.sql java.sql.rowset java.transaction.xa java.xml java.xml.crypto jdk.charsets jdk.crypto.cryptoki jdk.crypto.ec jdk.localedata jdk.management jdk.naming.dns jdk.naming.rmi jdk.net jdk.nio.mapmode jdk.security.auth jdk.security.jgss jdk.unsupported jdk.xml.dom jdk.zipfs jdk.incubator.vector"


case "$PROFILE" in
  full) MODULE_LIST="$FULL_MODULES" ;;
  safe) MODULE_LIST="$SAFE_MODULES" ;;
  *) echo "unknown PROFILE=$PROFILE (full|safe)"; exit 2 ;;
esac
ADD_MODULES=$(echo "$MODULE_LIST" | tr ' ' ',')

# jdk.localedata is ~30 MB; only the locales a player can pick are worth keeping.
LOCALES_ARG=--include-locales=en,zh

# jlink's own --strip-debug would spawn objcopy; on this host the JDK 28
# spawn helper fails, and tar_jdk.sh strips the .so files anyway.
JLINK_STRIP_ARG=""

echo "jlink profile: $PROFILE"

$targetpath/buildjdk/jdk/bin/jlink \
--module-path=jdkout/jmods \
--add-modules "$ADD_MODULES" \
$LOCALES_ARG \
--output jreout \
$JLINK_STRIP_ARG \
--no-man-pages \
--no-header-files \
--release-info=jdkout/release


cp freetype-$BUILD_FREETYPE_VERSION/build_android-$TARGET_SHORT/lib/libfreetype.so jreout/lib/
# The JRE's .so files are linked against bionic's libc++_shared; it is not part
# of the JDK image, so ship it next to libjvm/libjava.
cp "$TOOLCHAIN/sysroot/usr/lib/$TARGET/libc++_shared.so" jreout/lib/
cp awt_xawt/libawt_xawt.so jreout/lib/

find jdkout -name "*.debuginfo" -exec mv {}   dizout/ \;

find jdkout -name "*.dSYM"  | xargs -- rm -rf