#!/bin/bash
set -e
. set_devkit_path.sh

# Boot JDK follows the N-1 rule: JDK 28 needs JDK 27. This is Temurin (Adoptium)
# used as a build-time tool only -- it is not part of the shipped image.
# The extracted directory must match BOOT_JDK in build_jdk.sh.
wget -O jdk27.tar.gz \
  'https://github.com/adoptium/temurin27-binaries/releases/download/jdk-27.0.1.1%2B4/OpenJDK27U-jdk_x64_linux_hotspot_27.0.1.1_4.tar.gz'
tar xf jdk27.tar.gz
rm jdk27.tar.gz
