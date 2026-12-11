# 合并说明：两个仓库 → 一个仓库

`BuildJRE4Android`（编 JRE）和 `BuildNatives4Android`（编原生库）本来就是同一条链上的
两半：JRE 供原生库那套 LWJGL/SDL3 跑在 Android 上。合成一个仓库后，一次
`make` 就能同时产出两者，并且打包成一个启动器可直接消费的产物。

两个仓库的 git 历史都完整保留：分别以 `jre/`、`natives/` 为前缀并入，
`git log --follow jre/build_jdk.sh` 之类仍能看到原始提交。

> 迁移验证（合并提交之后做过）：`jre/main` 的 11 个提交、`natives/main` 的 5 个提交都在
> 本仓库历史里；两边共 99 个文件中 79 个 blob 与原文逐字节一致，其余 20 个是本文件下面
> 列出的有意改动/删除。原仓库 `BuildJRE4Android`（已转到 Aotium 组织）与
> `BuildNatives4Android` 在迁移完成后即可删除。

## 路径对照

| 旧位置 | 新位置 |
|---|---|
| `BuildJRE4Android/jre28-build/*` | `jre/*`（`set_devkit_path.sh`、`build_jdk.sh`、`patches/`、`jre_override/`、`awt_xawt/`…） |
| `BuildJRE4Android/docs/*` | `docs/*` |
| `BuildJRE4Android/jvmtest/` | `test/jvmtest/` |
| `BuildJRE4Android/probe/` | `tools/probe/` |
| `BuildJRE4Android/releases/SHA256SUMS` | `releases/SHA256SUMS` |
| `BuildNatives4Android/scripts/*.sh` | `natives/*.sh`（`package.sh` → `natives/stage.sh` + `scripts/package.sh`） |
| `BuildNatives4Android/scripts/patch-sdl-android.py` | `natives/patch-sdl-android.py` |
| `BuildNatives4Android/java/` | `java/` |
| `BuildNatives4Android/scripts/lib.sh` 里的版本号 | `config/versions.env`（唯一真源） |
| `BuildNatives4Android` 的 `work/ build/ dist/` | 仓库根的 `work/natives/`、`build/natives/`、`dist/` |
| JRE 的工作区（`jre28-build/android-ndk-r28`、`openjdk/`、`jdk-27*/`、`freetype-*/`…） | `work/jre/`（每次构建自动把 `jre/` 的脚本链进去） |

## 行为变化

1. **一条命令**：`make` = JRE + 原生库 + 合并打包；`make natives` / `make jre` / `make package`
   仍能只做一半，和以前单仓库时等价。
2. **产物合并**：以前是两个 zip（`tessera-runtime-<lwjgl>-arm64-v8a.zip` 与
   `jre28-arm64-<date>-safe.zip`）。现在默认一个是 `tessera-runtime-<date>-arm64-v8a.zip`，
   JRE 在包内 `jre/` 子目录；`./scripts/package.sh natives|jre` 仍可单独出旧的两种形态。
3. **manifest 版本升到 schema 2**：多了 `min_sdk`（28）、`jre`（java 版本、profile、
   tar 与镜像的 sha256）、`api`/`ndk` 分项、`install.jre*` 装载说明。
   `files.zip.{name,sha256,size}` 字段名不变，老启动器的取包逻辑不用改。
4. **NDK 不再共用同一个变量**：原生库用 `NATIVES_NDK`（默认 `$HOME/android-ndk-r30`），
   JRE 用 `JRE_NDK`（默认 `work/jre/android-ndk-r28`，缺失时自动下载）。
   `ANDROID_NDK_HOME` 仍被当作原生库 NDK 的候选值。
5. **构建期 JDK 自动挑**：`scripts/env.sh` 逐个试 `BUILD_JDK`、`JAVA_HOME`、sdkman 下的
   JDK 21/25/current，用 `javac --release 8` 实际编译一次探测。LWJGL 补丁类要按 8 编，
   所以这个检查是硬门槛。
6. **JRE 脚本不再依赖 cwd**：仍是"在 cwd 里下载/编译"的老写法，但 cwd 由
   `scripts/build-jre.sh` 固定成 `work/jre/`，recipe 文件以符号链接出现在那里，
   因此可以在仓库根直接跑 `make jre`。
7. **JRE 暂存步骤独立**：`scripts/stage-jre.sh` 顶替了 `jvmtest/prepare-jre.sh` 里那段
   "解 tar + 补 libc++_shared + 删 bin"的逻辑，并把元数据写进 `build/jre/info.json`
   供打包使用。`test/jvmtest/prepare-jre.sh` 现在只负责把它变成 `assets/jre.zip`。
8. **demo 打包脚本去掉了硬编码路径**：`test/jvmtest/build.sh` 从 `ANDROID_SDK_ROOT`/
   `ANDROID_HOME` 找 SDK（`ANDROID_BUILD_TOOLS`、`TEST_PLATFORM_API` 可覆盖），
   NDK 用 `NDK_NATIVES`，JDK 用 `JAVA_HOME`。

9. **JRE 源码钉了 tag**：`clone_jdk.sh` 现在是 `OPENJDK_REF`（默认 `jdk-28+28`），
   不再是浮动 master。上游 master 已经变成 29-internal，而补丁集与版本字符串都按 28 写的。
   想跟上游就 `OPENJDK_REF=master make jre`。
10. **`libc++_shared.so` 不再依赖手工放置**：`natives/stage.sh` 直接从 NDK sysroot 取；
   以前它要求 `build/natives/natives/libc++_shared.so` 事先存在（原 package.sh 会硬失败）。
11. **修了 OpenAL 的 clone ref**：原来拉 `openal-soft-1.25.2` 分支（上游不存在，
   空白环境必挂），改成 tag `1.25.2`。

12. **环境也可以一条命令准备**：新增 `scripts/install-deps.sh`（`make deps`）——
   系统 dev 包 + NDK r30/r28 + 构建期 JDK；`make deps-check` 只体检。
   `make natives` 在缺 NDK 时会自己下载，不再要求事先摆好 `$HOME/android-ndk-r30`。
   `scripts/env.sh` 不再因为找不到 JDK 就直接退出（否则 `make deps` 没法自救），
   改成 `require_build_jdk` 在真正用 javac 的步骤里报错。

## 没有改动的东西

- JDK 的 Android 补丁（`jre/patches/jdk28_android.diff`、`jdk25u_android.diff`）与
  `set_devkit_path.sh` 的编译参数原样保留（`API=28`、wrapped clang、boot JDK 目录名）。
- 各原生库的构建参数、版本、16 KB page 对齐检查、32 字节固定行为都没变。
- `docs/` 里的历史记录是当时的事实记录，路径仍按旧布局书写；本文件是它们的对照表。
