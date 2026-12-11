# ============================================================================
# BuildRuntime4Android —— 一个仓库编出 Android 运行时（JRE）+ 原生库
#
#   make             全量：JRE + 原生库 + 合并打包（约 1 小时，JRE 占大头）
#   make natives     只编原生库并打包
#   make jre         只编 JRE 并打包
#   make package     只打包（用 build/ 里的现有产物）
#   make test-apk    用编好的 JRE 打 JvmTest demo APK（会跑 dlopen + CreateJavaVM）
#   make deps        准备构建环境（系统 dev 包 + NDK + 构建期 JDK），一次就够
#   make deps-check  只体检环境，不安装
#   make clean       删 build/ dist/（保留源码缓存 work/）
#   make distclean   连 work/ 一起删（下次重新下载 NDK/JDK/源码）
# ============================================================================
SHELL := /bin/bash
.DEFAULT_GOAL := all
.PHONY: all runtime jre natives package test-apk deps deps-check clean distclean versions help

all: runtime

runtime:
	@./scripts/build-all.sh all

jre:
	@./scripts/build-all.sh jre

natives:
	@./scripts/build-all.sh natives

package:
	@./scripts/build-all.sh package

test-apk:
	@./test/jvmtest/build.sh

deps:
	@./scripts/install-deps.sh

deps-check:
	@./scripts/install-deps.sh --check

clean:
	rm -rf build dist

distclean: clean
	rm -rf work

# 打印最终生效的版本/工具链，排查环境问题用
versions:
	@source scripts/env.sh && printf '%s\n' \
	    "ABI              = $$ABI" \
	    "min_sdk          = $$MIN_SDK" \
	    "natives API/NDK  = $$NATIVES_API / $$NDK_NATIVES ($$NATIVES_NDK_VERSION)" \
	    "JRE     API/NDK  = $$JRE_API / $$NDK_JRE ($$JRE_NDK_VERSION)" \
	    "JRE profile      = $$JRE_PROFILE" \
	    "build JDK        = $$JAVA_HOME" \
	    "LWJGL            = $$TARGET_LWJGL_VERSION" \
	    "SDL3             = $$TARGET_SDL3_VERSION" \
	    "shaderc          = $$TARGET_SHADERC_VERSION" \
	    "SPIRV-Cross      = $$TARGET_SPIRV_CROSS_VERSION" \
	    "FreeType         = $$TARGET_FREETYPE_VERSION" \
	    "OpenAL Soft      = $$TARGET_OPENAL_VERSION" \
	    "Oboe             = $$TARGET_OBOE_VERSION" \
	    "jemalloc         = $$TARGET_JEMALLOC_VERSION" \
	    "JNA              = $$TARGET_JNA_VERSION" \
	    "libffi           = $$TARGET_LIBFFI_VERSION"

help:
	@sed -n '2,18p' Makefile
