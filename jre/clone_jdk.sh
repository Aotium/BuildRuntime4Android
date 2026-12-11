#!/bin/bash
# clone openjdk/jdk 到 ./openjdk
# 默认钉在 jdk-28+28（JDK 28 EA 的 tag，Android 补丁在该 tag 上干净应用）；
# OPENJDK_REF=master 可跟踪上游（当前 master 已经是 29-internal）。
set -e
REF="${OPENJDK_REF:-jdk-28+28}"
git clone --depth 1 --branch "$REF" https://github.com/openjdk/jdk openjdk
