# jre/ —— OpenJDK 28 EA → Android aarch64 的构建配方

这些是"在 cwd 里下载并编译"的老式脚本（来自 FCL-Team/Android-OpenJDK-Build 的
`Build_JRE_25` 分支，重定向到 JDK 28），**不要直接在仓库根跑**：

- 统一入口：`../scripts/build-jre.sh`（固定 cwd 到 `work/jre/`，并把本目录的
  脚本/补丁/字体以符号链接放进去）
- 镜像暂存：`../scripts/stage-jre.sh`
- 复现细节：`REPRODUCE.md`、`../docs/BUILD-LOG.md`

| 脚本 | 作用 |
|---|---|
| `set_devkit_path.sh` | NDK/API/boot JDK 布局，被其它脚本 source；`API=28` |
| `get_boot_jdk.sh` / `get_libs.sh` | boot JDK 27 / freetype + cups 源码 |
| `build_libs.sh` | freetype（JDK 的图形依赖） |
| `clone_jdk.sh` | clone `openjdk/jdk`，默认钉在 `jdk-28+28`（`OPENJDK_REF`） |
| `build_jdk.sh` | configure + `make images` |
| `remove_jdk_debug_info.sh` | jlink → `jreout/`，`PROFILE=full\|safe` |
| `tar_jdk.sh` | termux-elf-cleaner + strip → `jre28-arm64-<date>-release.tar.xz` |
| `repack_jre.sh` | 旧的"按 ABI 拆包"（只留作参考，本仓库只做 arm64） |
| `patches/jdk28_android.diff` | 合并后的完整 Android 补丁（2097 行 / 46 文件） |
| `patches/jdk25u_android.diff` | 起点：FCL 的 JDK 25 补丁 |
| `awt_xawt/libawt_xawt.so` | FCL 的假实现（headless JRE 的占位） |
| `jre_override/` | 字体等覆盖文件 |
