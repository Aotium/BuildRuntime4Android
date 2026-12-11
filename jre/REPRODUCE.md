# jre/ — 复现说明

> 统一入口是仓库根的 `scripts/build-jre.sh`（工作区固定为 `work/jre/`），本文保留原始手动步骤，作为"每一步在干什么"的参考。

从 `FCL-Team/Android-OpenJDK-Build` 的 `Build_JRE_25` 分支搬来，改为编 **JDK 28 EA**
（`openjdk/jdk` master），目标 **aarch64-linux-android / API 28**。

## 一次性准备

```sh
# NDK r28（脚本假定压缩包在当前目录）
wget https://dl.google.com/android/repository/android-ndk-r28-linux.zip
./extract_ndk.sh

# Boot JDK 27（N-1 规则；这里固定成 Temurin 27.0.1.1+4）
wget -O jdk27.tar.gz 'https://github.com/adoptium/temurin27-binaries/releases/download/jdk-27.0.1.1%2B4/OpenJDK27U-jdk_x64_linux_hotspot_27.0.1.1_4.tar.gz'
tar xf jdk27.tar.gz

# freetype 2.10.0 + cups 2.2.4（只要头）
./get_libs.sh

# JDK 28 源码（master 即 28），然后应用补丁
git clone --depth 1 https://github.com/openjdk/jdk openjdk
cd openjdk && git apply ../patches/jdk28_android.diff && cd ..
```

> 注意：`patches/jdk28_android.diff` 是从 upstream base 到"已含 Android 补丁"的完整 diff，
> 在一个干净的 `openjdk/jdk`（同一 commit `78bf06f42` 附近）上 `git apply` 即可；
> 若 upstream 已前进，按 `BUILD-LOG.md` §3 的表逐条处理。

## 构建

```sh
export TARGET=aarch64-linux-android TARGET_JDK=aarch64 NDK_PREBUILT_ARCH=aarch64
bash build_libs.sh              # freetype
bash build_jdk.sh               # configure + make images
PROFILE=safe bash remove_jdk_debug_info.sh   # jlink → jreout（full|safe）
bash tar_jdk.sh                 # elf-cleaner + strip + jre28-arm64-*.tar.xz

# 单个 ABI 的产物，另需拼 universal：参考 repack_jre.sh
```

## 本目录里的关键改动（相对 Build_JRE_25）

- `set_devkit_path.sh`：`API=21` → `API=28`（bionic 的 posix_spawn 家族自 API 28 起）
- `build_jdk.sh`：boot JDK 27、`jobs=$(nproc)`、补丁改为已提交状态（不再 `git reset --hard`）
- `build_libs.sh`：freetype 加 `--without-bzip2 --without-brotli`（避免拉 bzlib 头）
- `remove_jdk_debug_info.sh`：`PROFILE=full|safe`（默认 safe）——
  `jdk.jsobject` 在 28 已移除，`jdk.internal.vm.ci` 在本次 feature 集里没有；
  `--include-locales=en,zh` 把 localedata 从 30 MB 压到 2 MB；
  不用 `--strip-native-debug-symbols`（jlink 需要 exec，host 上 posix_spawn 失败），改由 `tar_jdk.sh` strip
- `openjdk` 里 3 个 commit：25 补丁 rebase + `dlvsym` 门限 + `NOT_ANDROID(noexcept)`

## 产物

| 路径 | 说明 |
|---|---|
| `jreout/` | strip 后的 JRE 镜像（143 MB） |
| `jre28-arm64-20261121-release.tar.xz` | 分发包（30.7 MB） |
| `openjdk/build/linux-aarch64-server-release/images/jdk` | 原始 JDK 镜像（含 jmods/demo/头文件） |
| `patches/jdk28_android.diff` | 合并后的完整补丁 |
| `../docs/BUILD-LOG.md` | 失败点、修法、体积、风险 |

## 尚未验证

真机 `dlopen("lib/server/libjvm.so")` + `JNI_CreateJavaVM`、信号链与 ART 共存、
ZGC on bionic、AWT（当前是 headless + 假 `libawt_xawt.so`）。
