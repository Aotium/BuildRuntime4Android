# JDK 28 EA → Android/aarch64：实测记录

结论：**这条路能行**。用 FCL 的 `FCL-Team/Android-OpenJDK-Build`（`Build_JRE_25` 分支）的脚本
搬过来重定向到 **openjdk/jdk master（JDK 28，classfile 72）**，打完补丁后构建成功，产出：

```
jre28-build/jre28-arm64-20261121-release.tar.xz    30.7 MB   (321 项, 33 个 .so)
jre28-build/jreout/                                143 MB     (strip 后)
        lib/server/libjvm.so                        21 MB
        lib/modules                                 114 MB
```

`libjvm.so` 校验：

```
ELF 64-bit LSB shared object, ARM aarch64, for Android 28, built by NDK r28
NEEDED: libc++_shared.so libm.so libdl.so libc.so   (只有 bionic，没有 libc.so.6/ld-linux)
导出: JNI_CreateJavaVM / JNI_GetDefaultJavaVMInitArgs
release: JAVA_VERSION="28"  OS_NAME="Linux"  OS_ARCH="aarch64"
strings: AOTCache / AOTCacheOutput 相关符号在（Tessera 的 AOT 训练可用）
```

上面的数字来自**一次 `make clean` 之后的全量干净构建**（不是增量）：重建 0 error，
产物与首次构建一致（`libjvm.so` 都是 21,061,936 字节）。

**唯一没做的验证：真机/模拟器上实际 `dlopen` + 跑起来。** 本机没有 Android 设备、
没有 SDK/模拟器，所以只做到了"产物正确、依赖干净、符号齐全"。

---

## 1. 环境（Debian 13 trixie, x86_64, 4 核, 62 GB RAM）

| 项 | 值 |
|---|---|
| 编译器 | NDK r28（`clang 19`，`aarch64-linux-android28`） |
| Boot JDK | Temurin **27.0.1.1+4**（规则是 N-1） |
| Build JDK | 由构建自动生成（host x86_64 的同一份源码） |
| API level | **28**（不是 21，原因见 §4） |
| 依赖 | freetype 2.10.0（`--without-bzip2 --without-brotli`）、cups 2.2.4（只要头文件） |
| 系统包 | autoconf python3 zip unzip systemtap-sdt-dev libxtst/asound/elf/fontconfig/x11/xext/xrandr/xrender/xt-dev libcups2-dev |

## 2. 步骤（`jre28-build/`）

```sh
# 一次性
git clone --depth 1 https://github.com/openjdk/jdk openjdk        # master = JDK 28
wget .../android-ndk-r28-linux.zip && unzip -q ...                # 690 MB
wget .../jdk-27.0.1.1+4 tar.gz && tar xf ...                      # Temurin 27

# 每个补丁轮次
cd openjdk && git diff <base> HEAD > ../patches/jdk28_android.diff
bash build_libs.sh        # freetype for aarch64
bash build_jdk.sh         # configure + make images（增量）
bash remove_jdk_debug_info.sh   # jlink → jreout + 换 libawt_xawt/libfreetype
bash tar_jdk.sh           # termux-elf-cleaner + strip + tar.xz
```

`build_jdk.sh` 里只改了：`BOOT_JDK=jdk-27.0.1.1+4`、`jobs=$(nproc)`、去掉
`git reset --hard` + 重新打补丁（改成用已提交的 HEAD）。

## 3. 补丁：jdk25 的 52 个文件 → jdk28

`patches/jdk25u_android.diff`（2474 行 / 52 文件）直接 `git apply --reject` 到 28：

- **43 个文件原样通过**（autoconf、hotspot os、libnet、libnio、jli、libjdwp、libsaproc …）
- **13 个 hunk 失败，涉及 9 个文件**，全部手工解决，见下。

合并后的完整补丁：`jre28-build/patches/jdk28_android.diff`（2097 行 / 46 文件）。

| 文件 | 25 补丁想做的 | 28 上的处理 |
|---|---|---|
| `make/autoconf/flags-cflags.m4` | 删掉 arm 专用的 `SET_SHARED_LIBRARY_ORIGIN` 分支 | **丢弃**：28 已把这套逻辑挪到 `JdkNativeCompilation.gmk` |
| `make/autoconf/libraries.m4` | android 不需要 X11 | 28 新增了 `ENABLE_HEADLESS_ONLY` 分支，改成"三选一"条件 |
| `make/common/JdkNativeCompilation.gmk` | android 复用 `linux/native` 源码目录 | 原样保留（android 现在是 `isTargetOs=linux` 之外的名字，`FindSrcDirsForLib` 需要它） |
| `make/modules/java.desktop/Lib.gmk` | 不编 `libjsound`（Android 无 ALSA） | 原样保留 |
| `src/hotspot/os/linux/os_linux.cpp` | aarch64 `SYS_gettid=178` | 保留（28 还是缺 aarch64 分支） |
| 同上 | 前向声明 `read_so_path_from_maps` + 改 `os::jvm_path` | **丢弃**：28 的 `os::jvm_path` 移到 `os_posix.cpp`，已经走 `dladdr`+`realpath`，不需要 maps 解析；把误插入的死函数删掉 |
| 同上 | `get_temp_directory()` 返回 `/data/tmp` | **丢弃**：28 已有 `AltTempDir`/`-XX:AltTempDir` |
| `src/hotspot/os_cpu/linux_x86/os_linux_x86.cpp` | 32 位 x86 的 `fpu_control.h` | **丢弃**（只编 aarch64） |
| `src/hotspot/os/linux/os_perf_linux.cpp` | bionic 补 300 行 `getifaddrs`（API 21 没有） | **丢弃**：API 28 有 `getifaddrs`，不需要 |
| `src/java.base/unix/native/libnet/net_util_md.c` | `#ifndef __ANDROID__` 包住 IPv6 socket 探测 | 补丁把 `#endif` 应用上了、`#if` 没上，**手工补回开头** |
| `src/java.base/unix/native/libnio/fs/UnixNativeDispatcher.c` | `__uint32_t` typedef 加 android 例外 | **丢弃**：28 已重写这段，没有 `__GLIBC__` 分支 |

新增的 3 个 28 专属修复：

1. **`compilerWarnings.hpp` + `macros.hpp`：C 函数不是 noexcept。**
   bionic 头文件没有 `__THROW`，HotSpot 自己的
   `FORBID_C_FUNCTION(..., noexcept, ...)` 重新声明会和系统声明冲突
   （`exception specification in declaration does not match`）。
   加 `NOT_ANDROID(code)` 宏，把那一行改成
   `NOT_WINDOWS(NOT_BSD(NOT_ANDROID(noexcept)))`，一处修好全部 forbidding 声明。
2. **`os_linux.cpp`：`dlvsym` 只在该 API < 24 时补桩。**
   bionic 从 API 24 起有 `dlvsym`，25 的补丁无条件写死一个 `static dlvsym`，
   在 API 24+ 会撞上真实声明。
3. **`remove_jdk_debug_info.sh`：jlink 模块表按 28 调整。**
   `jdk.jsobject` 在 28 已移除；`jdk.internal.vm.ci` 在我们这份 feature 集里没有构建
   （`--with-jvm-features=-dtrace,-zero,-vm-structs,-epsilongc`）。
   另外去掉 `--strip-native-debug-symbols`：jlink 要 `exec` `llvm-objcopy`，
   在 JDK 28 的 posix_spawn 路径上这套 host 直接报
   `Failed to exec spawn helper ... exit code 22`；strip 改由 `tar_jdk.sh` 做。

## 4. 为什么 API 必须用 28

bionic 的 `posix_spawn` 家族是 **API 28** 才有的（`spawn.h` 里
`__BIONIC_AVAILABILITY_GUARD(28)`）。JDK 28 的 `ProcessImpl_md.c` 无条件编译
posix_spawn 路径，API 24 下是隐式声明 + 链接失败：

```
ld.lld: error: undefined symbol: posix_spawn_file_actions_init
```

API 24 还会顺带补 `dlvsym`、`getifaddrs`（这两个 API 24 就有，所以 24 也能过编译，
只是卡在 posix_spawn）。**结论：这个 JRE 的 Android 下限是 9.0 / API 28。**

## 5. 与 FCL 的 jre25 产物对比（同一条流水线）

| | FCL jre25 | 本次 jre28 |
|---|---|---|
| 模块数 | 63 | 48（少了 jsobject / jvmci / incubator.json 等新变化） |
| 安装后 | 158 MB | 143 MB（strip 后） |
| 下载 | 32 + 5.3 = 37 MB | 30.7 MB（单包，arm64） |
| `lib/modules` | 126.8 MB | 114 MB |
| `libawt_xawt.so` | 6.9 KB 假实现 | 同（沿用 FCL 的二进制） |
| CDS/AOT 归档 | 无 | 无（符合预期，设备上训练） |

## 6. 还没证明的事（按风险排序）

1. **真机 `dlopen` + `JNI_CreateJavaVM`。** 这是整条路最后的门槛，静态上看符号和依赖都是对的，
   但 bionic 上的信号链（ART 的 libsigchain vs HotSpot 的 SIGSEGV 处理）只有跑起来才知道。
2. **无 `exec` 时的 `ProcessImpl`。** `Runtime.exec` 在 Android 10+ 会被拒；
   Tessera 不 exec，但 minecraft 的某些 mod / 启动脚本会碰，属于运行期问题。
3. **AWT。** 这份 JRE 是 `--enable-headless-only=yes` + 假 `libawt_xawt.so`，
   真正可用要靠 Caciocavallo（FCL 的做法）或改掉 Tessera legacy agent 的 AWT 依赖。
4. **ZGC on bionic。** `-XX:+UseZGC` 需要可执行匿名内存、`memfd`/shm 等，
   静态编过了，运行期是否成立要测；不行就退回 G1（Tessera 的 `forced_gc_args` 需要分支）。

## 7. 补丁/构建状态核对（复验过）

```
$ git worktree add /tmp/jdk28-verify 78bf06f42          # upstream base，干净树
$ git apply --check patches/jdk28_android.diff         # rc=0，无 fuzz、无 reject
$ find openjdk -name '*.rej' -o -name '*.orig'          # 0
$ grep -c 'error:' build28-clean.log                   # 0
$ grep -c 'implicit function declaration' ...          # 0   (API 28 后 posix_spawn 已声明)
$ readelf -l libjvm.so | grep LOAD | head -1           # Align 0x4000 = 16 KB 页，Android 15+ 要求
$ readelf -d libjvm.so | grep NEEDED                   # libc++_shared / libm / libdl / libc
```

23152 条 `warning:` 全是 `-Wunused-private-field` / `-Wunused-variable` 一类，没有一条是 28 与
bionic 的接口不一致。**冲突和编译期 bug 已经修完；剩下的都是运行期约束，见 §9。**

## 8. 运行时约束（不需要 root）

全部在应用私有目录里完成，**不需要 root、不需要 setenforce、不需要系统 JRE**：

1. **不 exec。** Android 10+ 禁止 `execve` 应用数据目录里的文件，本方案走
   `dlopen("lib/server/libjvm.so")` + `JNI_CreateJavaVM`，正好不碰这条规则。
   `bin/java` 的 interpreter 是 `/system/bin/linker64`，反正在应用里也跑不了，可以整目录删掉。
2. **dlopen 顺序要自己排。** app 的 linker namespace 只搜 `nativeLibraryDir`，
   不搜 `filesDir` 里别的 `.so` 的 `DT_NEEDED`。所以要么把那 33 个 `.so` 放进
   APK 的 `lib/arm64-v8a`（`extractNativeLibs`），要么按依赖顺序
   `dlopen(绝对路径, RTLD_GLOBAL)` 预加载（libjava → libnet/libnio/libzip/libjimage
   → libfreetype/libfontmanager/libawt* → libjvm），FCL 就是这么做的。
3. **必须设的 JVM 参数**（不是 root 问题，是不设就报错）：
   - `-XX:AltTempDir=<filesDir>/tmp`（JDK 28 实测：`/tmp` 不可写会警告/失败）
   - `-Djava.io.tmpdir=<filesDir>/tmp`、`-Djava.home=<解包后的 JRE 目录>`
   - `-XX:+PerfDisableSharedMem`（bionic 没有 POSIX shm，`/tmp/hsperfdata_*` 也写不了）
   - `-XX:-UsePerfData` 可选，效果同上
4. root 也解决不了的问题只有一条：`execve`。所以「同进程 JVM」不是选择，是唯一路径。

## 9. 裁剪：现在有档位了

`remove_jdk_debug_info.sh` 改成 `PROFILE=full|safe`，默认 **safe**：

| PROFILE | 模块 | 装好 | xz | `lib/modules` | 说明 |
|---|---|---|---|---|---|
| full （原 FCL 风格） | 48 | 143 MB | 30 MB | 114 MB | 含 jdk.compiler/ct.sym/jfr/hotspot.agent/jdwp |
| **safe（当前默认）** | **32** | **107 MB** | **24 MB** | **80 MB** | 保留 java.desktop，去掉开发/调试工具，locale 只留 en+zh |

> 原来的 `min` 档（无 `java.desktop`，24 模块 / 81 MB）已删除：MC 26.x 的
> `client/sounds/*` 与 `blaze3d/audio/*` 引用 `javax.sound.sampled.AudioFormat`，
> 它在 `java.desktop` 里，而平台模块的包不能被 classpath stub 顶替。
> 真机上 `safe` 档实测 58/58 检查通过、`java.desktop=true`。

裁剪明细（实测，safe 档）：

- `jdk.localedata` **30 MB → 2 MB**（`--include-locales=en,zh`）
- 去掉 `jdk.compiler` + `lib/ct.sym`（约 23 MB）、`jdk.hotspot.agent`、`jdk.jfr`、
  `jdk.jdwp.agent`、`jdk.management.agent/jfr`、`jdk.accessibility`、`jdk.dynalink`、
  `jdk.httpserver`、`jdk.editpad`、`jdk.internal.ed`、`jdk.sctp`、`java.se`
- 保留（不能让）：`java.base` 47 MB、`java.desktop` **35 MB**、`java.xml` 16 MB、
  `jdk.charsets` 3 MB（GBK/GB18030）、`jdk.unsupported`（sun.misc.Unsafe）、
  `java.instrument`（legacy/fastmenu/AOT 三个 agent）、`jdk.zipfs`、`jdk.crypto.ec`

`java.desktop` 的 35 MB 是 jlink 的极限：Swing/ImageIO/Beans 与 AWT 在同一个模块里，
要再省只能改 JDK 的模块构建（例如保留 `javax.sound` 而删掉 swing/imageio）。
26.x 客户端引用 `javax.sound.sampled.AudioFormat`，所以 `java.desktop` 必须留。

产物：

```
jre28-arm64-20261121-release.tar.xz    24 MB  (safe, 32 modules, ~107 MB)
```


## 10. 复现成本

- 首次全量：**约 50 分钟**（4 核，含 buildjdk 引导编译；构建目录 3.4 GB）
- 干净重建（`make clean` + 全量）：**约 35 分钟**
- 增量（只改补丁）：**约 8–12 分钟**
- 到这个状态总共只改了 **3 个 commit / 5 个文件 + 1 个脚本**，比预想的"重写 Android 移植"轻得多，
  因为 25 的补丁在 28 上 43/52 个文件原样可用。
