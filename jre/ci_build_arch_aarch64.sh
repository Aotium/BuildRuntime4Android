#!/bin/bash
# 保留旧入口名；仓库现在只做 aarch64，直接转给统一 CI 脚本。
set -e
cd "$(dirname "$0")"
exec bash ci_build_global.sh
