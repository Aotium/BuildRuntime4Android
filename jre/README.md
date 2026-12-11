# BuildJRE4Android —— JDK 28 EA 的 Android/bionic 构建 + 可行性验证

把 **OpenJDK 28 EA** 交叉编译到 **Android aarch64（bionic）**，然后在一个**无 root**
的真机上把它**同进程**跑起来（`dlopen libjvm.so` + `JNI_CreateJavaVM`）。

给 [Tessera](https://github.com/Tessera-Launcher) 的 Android 移植做的前期验证。

## 结论

| | 结果 |
|---|---|
| 交叉编译 | ✅ `openjdk/jdk` master（JDK 28，classfile 72）用 NDK r28 编出 Android aarch64 的 JRE |
| 真机运行 | ✅ ZTE 7552N / Android 13 (API 33) / arm64 / **无 root**，同进程创建 JVM |
| Demo 测试 | ✅ **58 项检查 × 5 种模式，0 失败**（Serial / G1 / ZGC / -javaagent / AOT 回放） |
| AOT cache | ✅ record → create → replay 全自动（两个助手进程）；到 `main` **251–265 ms → 80–111 ms**（约 2.8×），3052 个类从缓存映射；缓存失效时优雅退回 |
| 产物体积 | **safe 档**：解包 117 MB（含 `libc++_shared.so`），压缩包 24 MB；Demo APK 40 MB |
| 设备能力探测 | 测试机 Mali-G57：MC 的 Vulkan 必需集缺 3 项，但 **MobileGlues 在 GLES 3.2 上给出了 3.3/4.0/4.6 core**（MC 的 GL 后端正好要 3.3）→ 见 `docs/DEVICE-PROBE.md` |

## 范围（已定）

- **只要现代版本**：Minecraft 26.x（原生 Vulkan 后端 / SDL3 窗口）。1.0–1.5.2 的
  applet/AWT 路径**不在范围内**。
- JRE 只有 **`full` 和 `safe`** 两个档位（`min` 已删除）。原因是 26.x 客户端
  `client/sounds/*`、`blaze3d/audio/*` 引用 `javax.sound.sampled.AudioFormat`，它在
  `java.desktop` 里，而平台模块的包不能被 classpath stub 顶替 —— 所以
  **`java.desktop` 是硬依赖**，`safe` 就是目标产物。
- **只做 arm64-v8a**。不做 x86_64、不做模拟器。
- `minSdk 28`（Android 9）。这是硬下限：JDK 28 的 `ProcessImpl` 无条件编
  `posix_spawn`，而 bionic 的 `posix_spawn` 家族从 **API 28** 才有。

## 下载（GitHub Releases）

二进制不进仓库，只在 Releases 里；启动器取这两个固定名字的 URL 即可：

```
https://github.com/cygbs/BuildJRE4Android/releases/latest/download/jre-manifest.json
https://github.com/cygbs/BuildJRE4Android/releases/latest/download/SHA256SUMS
```

| 资产 | 用途 |
|---|---|
| `jre28-arm64-<date>-safe.zip` | **启动器用**。无根目录（`lib/` `conf/` `legal/` `release`），删了 `bin/`，含 `lib/libc++_shared.so`，直接解到 `files/jre` |
| `jre28-arm64-<date>-release.tar.xz` | 规范构建产物，用于对照构建配方 |
| `jre-manifest.json` | 机器可读清单：版本、ABI、`min_sdk`、每个文件的 sha256/size、装载说明 |
| `SHA256SUMS` / `JvmTest.apk` | 校验清单 / 产生上面那些数字的 Demo |

消费顺序：先取 `jre-manifest.json` → 读 `files.zip.name` 与 `files.zip.sha256` → 下载
`.../releases/download/<id>/<name>` → **校验哈希** → 解压。`targetSdk ≥ 34` 时必须把解出来的
每个文件设为只读再 `dlopen`（Android 14 起的动态代码加载要求）。

## 目录

```
docs/BUILD-LOG.md          # 构建记录：补丁 rebase、13 个 hunk 的处置、4 类修复、体积
LICENSE                    # GPL-3.0-or-later
releases/SHA256SUMS        # 构建产物的哈希（二进制不入库）

probe/                     # 设备图形能力探测（vkcheck.py / glprobe.c）
docs/DEVICE-PROBE.md       # 一台 Mali-G57 的实测：MC 26.x 两条路都不通

jre28-build/               # 构建配方 + 本地工作区（工作区内容被 .gitignore 忽略）
  set_devkit_path.sh       # NDK/API/boot JDK 布局，API=28
  clone_jdk.sh             # openjdk/jdk master
  get_boot_jdk.sh          # Temurin 27（N-1）
  get_libs.sh              # freetype 2.10.0 + cups 2.2.4（只要头）
  build_libs.sh            # freetype（--without-bzip2/brotli）
  build_jdk.sh             # configure + make images
  remove_jdk_debug_info.sh # jlink → jreout，PROFILE=full|safe
  tar_jdk.sh               # termux-elf-cleaner + strip + tar.xz
  repack_jre.sh            # universal + 每 ABI 拆包（FCL 的分发形态）
  patches/jdk28_android.diff   # 合并后的完整补丁（2097 行 / 46 文件）
  patches/jdk25u_android.diff  # 起点：FCL 的 JDK 25 补丁（52 文件）
  awt_xawt/libawt_xawt.so      # FCL 的假实现（safe/full 档才用）
  jre_override/                # 字体等覆盖文件
  REPRODUCE.md                 # 复现步骤

jvmtest/                   # 测试 Demo（无 Gradle，手工 aapt2/d8/apksigner 打包）
  app/jni/jvmtest.c        #   dlopen 顺序、CreateJavaVM、调用 main、stderr 捕获
  app/test/TestMain.java   #   58 项检查（跑在 JRE 里）
  app/test/Agent.java      #   最小 -javaagent
  app/src/...              #   Activity：解包 JRE、选模式、显示报告
  prepare-jre.sh           #   把 safe 档 JRE 变成 assets/jre.zip
  build.sh                 #   APK 打包
  REPORT.md                #   Demo 实测报告（4 个踩到的坑都在这里）
  results/                 #   5 种模式的原始输出 + GC/AOT 日志 + 截图
```

## 快速开始

```sh
# 1. 编 JRE（约 50 分钟 / 4 核；一次性下载 ~1 GB）
cd jre28-build
export TARGET=aarch64-linux-android TARGET_JDK=aarch64 NDK_PREBUILT_ARCH=aarch64
./extract_ndk.sh && ./get_boot_jdk.sh && ./get_libs.sh && ./build_libs.sh
./clone_jdk.sh && (cd openjdk && git apply ../patches/jdk28_android.diff && cd ..)
./build_jdk.sh
PROFILE=min ./remove_jdk_debug_info.sh && ./tar_jdk.sh

# 2. 打包并安装 Demo
cd ../jvmtest
./prepare-jre.sh && ./build.sh
adb install -r JvmTest.apk

# 3. 跑（一次进程只能建一个 VM，靠重启进程切换模式）
adb shell am start -n com.tessera.jvmtest/.MainActivity --es gc serial
adb shell run-as com.tessera.jvmtest cat files/result.txt
```

`--es gc` 支持 `serial | g1 | zgc | agent | aot`。

## 关键结论（细节见 docs/BUILD-LOG.md 与 jvmtest/REPORT.md）

1. **补丁 rebase 很便宜**：FCL 的 JDK 25 补丁 52 个文件里 43 个在 28 上原样通过；
   13 个失败 hunk 中 7 个是 28 已自行解决（`os::jvm_path`、`AltTempDir` 等），
   真正要新写的是 3 处：bionic 的 C 函数都没有 `noexcept`、`dlvsym` 的 API 门限、
   `net_util_md.c` 的半截 `#if`。最终补丁 2097 行 / 46 文件，干净树 `git apply` 通过。
2. **不需要 root**：全部在 `filesDir`，不 `execve`（Android 10+ 禁止）、不写系统分区。
   `bin/` 可以整目录删掉。
3. **dlopen 必须自己排**：app 的 linker namespace 只搜 `nativeLibraryDir`；
   `libc++_shared.so` 要先载，`libinstrument` 依赖 `libjli`（决定 `-javaagent` 能否用），
   其余 `.so` 之间互相依赖，用"多轮重试"最稳。
4. **ZGC 在 Android 上要 `-XX:-UseNUMA`**：否则 NUMA 钩子调 `set_mempolicy`（arm64 syscall 236），
   被 seccomp 以 SIGSYS 杀掉。
5. **JDK 28 的 AOT 是三段式**：`-XX:AOTCacheOutput=X` 只写 `X.config`；
   还要 `-XX:AOTMode=create -XX:AOTConfiguration=X.config -XX:AOTCache=X` 生成 `.aot`；
   再 `-XX:AOTCache=X` 回放。**record 与 create 都要独占进程**（一进程一 VM，
   且 create 结束时会退出进程），demo 用 `:aotrecord` / `:aotcreate` 两个进程串起来。
   缓存按 classpath 的大小+时间戳校验，别重写没变的 jar；缓存失效时 JVM 只警告并
   退回无 AOT 启动（58/58 仍通过）。
6. **裁剪口径**：`--include-locales=en,zh` 把 `jdk.localedata` 从 30 MB 压到 2 MB；
   去掉 `jdk.compiler`+`ct.sym`、`jdk.hotspot.agent`、`jdk.jfr`、`jdk.jdwp.agent` 等。
   `safe` 32 模块 / 117 MB（装好）/ 24 MB（下载）；`full` 是 FCL 的原始清单。
7. **图形不是 JVM 问题**：MC 26.x 的 Vulkan 后端要 Vulkan 1.2 + 5 个扩展 + 9 个 feature
   （含 `VK_KHR_push_descriptor`），Mali 一族普遍缺；但 MC 的 GL 后端只要 GL 3.3 core，
   而 **MobileGlues 能在 GLES 3.2 上提供 3.3/4.0/4.6 core**（实测在此机上可用）。
   设备路由：Adreno/Xclipse → 原生 Vulkan；Mali/其他 GLES3 → GL + MobileGlues。
   见 `docs/DEVICE-PROBE.md`、`probe/`。

## 上游与许可

- 构建配方衍生自 [FCL-Team/Android-OpenJDK-Build](https://github.com/FCL-Team/Android-OpenJDK-Build)
  的 `Build_JRE_25` 分支（GPL-3.0），本仓库为 GPL-3.0-or-later。
- 产出的 JRE 是 OpenJDK 的构建（GPL-2.0-with-Classpath-exception）；分发时需要提供对应源码与补丁。
  因此二进制不作为仓库内容，只在 `releases/SHA256SUMS` 记录哈希。
- `jre28-build/awt_xawt/libawt_xawt.so` 与 `jre_override/` 来自 FCL 仓库。
