#!/bin/bash
# CI：装好 JRE 构建需要的系统依赖，然后交给统一入口。
# 实际流程在 ../scripts/build-jre.sh（NDK/boot JDK/源码都在 work/jre/ 里）。
set -e
cd "$(dirname "$0")"

if [ "$(id -u)" -eq 0 ] && command -v apt >/dev/null; then
  apt update
  apt -y install autoconf python3 python-is-python3 unzip zip systemtap-sdt-dev \
      libxtst-dev libasound2-dev libelf-dev libfontconfig1-dev libx11-dev \
      libxext-dev libxrandr-dev libxrender-dev libxt-dev
fi

exec bash ../scripts/build-jre.sh
