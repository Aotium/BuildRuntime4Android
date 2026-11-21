# JvmTest —— JDK 28 EA / Android 测试 Demo

一个 30 MB 的 APK，用来回答一个问题：**"FCL 那条流水线编出来的 JDK 28，能不能在
无 root 的手机上、同进程里跑起来？"**

答案：**能**。设备实测（ZTE 7552N，Android 13 / API 33，arm64-v8a，无 root、未开
开发者特殊权限），`dlopen` + `JNI_CreateJavaVM` + 完整测试负载全部通过。

```
serial  OK=58 FAIL=0  VM 启动 100–107 ms   main 入口 251–265 ms
g1      OK=58 FAIL=0  VM 启动 102 ms       main 入口 256 ms
zgc     OK=58 FAIL=0  VM 启动 141 ms       main 入口 304 ms
agent   OK=58 FAIL=0  VM 启动 270 ms       main 入口 311 ms   (-javaagent / Instrumentation)
aot     OK=58 FAIL=0  VM 启动 74–106 ms    main 入口  80–111 ms (回放；java.vm.info="mixed mode, aot production")
```

> 下表是在早先的 `min` 档上测的。`min` 已删除（26.x 需要 `java.desktop`），换成
> `safe` 后复测一次：58/58 通过，`java.desktop=true`、`java.awt.Panel` 存在，
> `main` 入口 241 ms，JRE 装好 117 MB。原始输出见 `results/safe-profile.txt`。

## AOT 实测（这一版的重点）

JDK 28 的 AOT 是**三段式**，而且两段都需要独立进程（一个进程只能建一个 VM；
`AOTMode=create` 完成时会主动结束进程）。Demo 里用一个 app 启动把它们串起来：

```
主进程 (MainActivity)
  ├─ 1/3 record   → :aotrecord 进程   -XX:AOTCacheOutput=…   写 app.aot.config（27.8 MB，15.6 s）
  ├─ 2/3 create   → :aotcreate 进程   -XX:AOTMode=create      写 app.aot（29–32 MB，4.0 s，进程自行退出）
  └─ 3/3 replay   → 主进程            -XX:AOTCache=…          正常跑测试
```

实测（3 次重复）：

| | VM 创建 | main 入口 | java.vm.info |
|---|---|---|---|
| 基线（serial，无 AOT） | 100 / 104 / 107 ms | 251 / 265 / 263 ms | `mixed mode` |
| AOT 回放 | 80 / 74 / 106 ms | **85 / 80 / 111 ms** | `mixed mode, aot production` |

- **到 main 的时间从 ~260 ms 降到 ~90 ms（约 2.8×）**。VM 创建本身没快多少
  （映射缓存也有成本），收益在类加载/链接阶段。
- 缓存确实在用：`-Xlog:class+load` 显示回放时 **3052 个类来自 `shared objects file`**，
  而基线是 0（其中 2735 个从 `jrt:/java.base` 现场解析定义）；`-Xlog:aot` 里有
  `Opened AOT cache` / `Using AOT-linked classes: true`。
- **失效是优雅的**：把 `test.jar` 改 1 字节后再回放，JVM 打印
  `shared class paths mismatch` / `Unable to map shared spaces`，但**照常启动**，
  58 项检查全过，`java.vm.info` 退回 `mixed mode`，耗时回到基线（300 ms）。
  这正是启动器需要的失败模式（mod 换了不该崩）。
- 缓存按 classpath 的**大小+时间戳**校验，所以启动器不能在两次启动之间重写没变的 jar
  （demo 里改成"大小变了才复制"）。

证据在 `results/aot/`：`replay-*.txt`、`baseline-*.txt`、`classload-{aot,baseline}.log`、
`invalidated-{aot.log,result.txt}`。

## 它做了什么

1. 首次启动把 `assets/jre.zip`（**safe 档**，121 MB / 240 文件）解到 `files/jre`。
2. 原生层把 JRE 的 `.so` 逐个 `dlopen`（绝对路径 + `RTLD_GLOBAL`），再 `dlopen
   lib/server/libjvm.so`，用 `dlsym` 拿 `JNI_CreateJavaVM`。
3. **在一个新建的 pthread 上**创建 JVM（不能占用 ART 已经 attach 的主线程）。
4. `FindClass("TestMain")` → `main()`，跑 58 项检查，结果写进 `files/result.txt`。
5. 界面上直接显示报告；`adb shell run-as com.tessera.jvmtest cat files/result.txt` 也能读。

## 58 项检查覆盖了什么

- **VM**：`java.version=28-internal`、`java.vm.info`、`os.arch=aarch64`、
  `java.home`、`sun.jnu.encoding=UTF-8`、`file.encoding=UTF-8`、8 核、512 MB 堆
- **裁剪**：`jdk.compiler`/`jdk.jfr`/`jdk.hotspot.agent` 不存在，
  `java.desktop`/`jdk.charsets`/`jdk.unsupported`/`java.instrument`/`jdk.zipfs`/`jdk.localedata` 存在，
  `java.awt.Panel` → 存在（safe 档；26.x 的 `javax.sound.sampled.AudioFormat` 需要它）
- **字符集/IO**：GBK、GB18030 中文往返、`Files.createTempFile`（落在
  `-XX:AltTempDir`）、mkdir/rename/delete、`BasicFileAttributes`
- **类加载/JIT**：lambda、MethodHandle、自己模块内反射（`java.lang` 内部反射按设计被拒）、
  线程池 2000 万次循环、**虚拟线程**、Stream
- **Unsafe/FFM**：`sun.misc.Unsafe.allocateMemory/putByte/freeMemory`、
  `java.lang.foreign.Linker.nativeLinker()`
- **zip/jar**：`ZipFile` 读 classpath jar
- **内存/GC**：一次 256 MB 分配 + `System.gc()`（日志里能看到真实回收）
- **加密/TLS**：`SUN/SunEC/SunJSSE...` provider、EC 密钥对、AES-GCM、
  **`https://api.adoptium.net` 真连 HTTP 200**（说明 TLS + 证书 + EC 全通）
- **AOT**：训练 → 生成 → 回放，见下

## 踩到的 4 个真问题（都修在 demo 里）

1. **`libc++_shared.so` 找不到。**
   `libjvm.so` 的 `DT_NEEDED` 里有它，但它不是 JDK 镜像的一部分（是 NDK 运行时），
   而且 app 的 linker namespace 不搜 `filesDir`。→ 打包时带进 `lib/`，并且**第一个**
   用绝对路径 `dlopen`。

2. **JRE 内部 `.so` 之间的 soname 依赖。**
   `libjava → libjvm`、`libnio → libnet`、`libzip → libjava`、`libinstrument → libjli`。
   namespace 不搜 `filesDir`，按名字 `dlopen` 必失败。→ 按依赖顺序预加载，并且
   **用"多轮重试直到没有新进展"** 的方式，避免顺序写死。
   `libinstrument` 那条尤其重要：**`-javaagent` 要能用，必须先把 `libjli.so` 载进来**。

3. **ZGC 触发 SIGSYS 被 seccomp 杀掉。**
   tombstone：`seccomp prevented call to disallowed arm64 system call 236`
   （= `set_mempolicy`）。ZGC 会走 HotSpot 的 NUMA 钩子。→ `-XX:-UseNUMA` 后
   ZGC 正常起来并完成 256 MB 分配与回收。
   另外 ZGC 启动会警告 `/proc/sys/vm/max_map_count` 读不到（显示 0），是 Android
   的限制，实测不影响（Android 默认 65530）。

4. **JDK 28 的 AOT 变成三步，不是一步。**
   `-XX:AOTCacheOutput=X` 只写 **`X.config`**（record）；要再跑一次
   `-XX:AOTMode=create -XX:AOTConfiguration=X.config -XX:AOTCache=X` 才生成 `.aot`；
   之后 `-XX:AOTCache=X` 才是回放。
   两个坑：
   - create 那一步会**直接结束进程**（类似 `-Xshare:dump`），所以必须放在
     **独立进程** 里跑（`android:process=":aot"` 或等价物），不能和正常启动同进程；
   - 缓存按 classpath 的**大小+时间戳**校验，我们原来每次启动都重写 `test.jar`，
     直接把缓存判成失效 → 改成"大小变了才复制"。
   Tessera 现在的 `aot.rs` 只插 `-XX:AOTCacheOutput=`，在 28 上只能得到 config，
   这一段需要按上面三步重写。

## 其它 Android 特有的观察（对 Tessera 有用）

| 现象 | 说明 |
|---|---|
| `TimeZone=GMT` | 没有 `/etc/localtime`，JVM 回落 GMT；要 `-Duser.timezone=Asia/Shanghai` 或从系统属性读 |
| `Locale=en` | bionic 的 locale 支持有限，`LANG` 为空；要 `-Duser.language/region` |
| `sun.misc.Unsafe::allocateMemory` 打 "terminally deprecated" 警告 | JDK 28 行为；可加 `--sun-misc-unsafe-memory-access=allow` 收掉噪音 |
| `file.encoding=UTF-8` | 默认就是 UTF-8，中文路径不需要额外参数 |
| `-Xlog:gc:file=` 可用 | GC 日志正常落盘，Tessera 的日志链路能复用 |
| 512 MB 堆 + 256 MB 单次分配 | 通过（Serial / G1 / ZGC 都通过） |
| `maxMemory` 511 MB | `-Xmx512m` 生效，没有因为 cgroup 被改写 |

## 构建 / 运行

```sh
cd jvmtest
./prepare-jre.sh                 # 从 jre28-build 的 safe tar.xz 生成 assets/jre.zip
./build.sh                       # aapt2 + javac + d8 + zip + zipalign + apksigner
adb install -r JvmTest.apk

# 四种模式（每种都是"一次进程只建一个 VM"，所以靠重启进程切换）
adb shell am start -n com.tessera.jvmtest/.MainActivity --es gc serial
adb shell am start -n com.tessera.jvmtest/.MainActivity --es gc g1
adb shell am start -n com.tessera.jvmtest/.MainActivity --es gc zgc
adb shell am start -n com.tessera.jvmtest/.MainActivity --es gc agent
adb shell am start -n com.tessera.jvmtest/.MainActivity --es gc aot     # 跑三次：record → create → 回放

adb shell run-as com.tessera.jvmtest cat files/result.txt
adb shell run-as com.tessera.jvmtest cat files/gc.log
```

目录：

```
AndroidManifest.xml           minSdk 28 / target 33, extractNativeLibs=true
app/src/.../MainActivity.java 解包 / 选模式 / 显示报告
app/src/.../Native.java       JNI 声明
app/jni/jvmtest.c             dlopen 顺序、CreateJavaVM、调用 main、stderr 捕获
app/test/TestMain.java        58 项检查（跑在 JRE 里）
app/test/Agent.java           最小 java agent（验证 -javaagent）
app/src/.../AotActivity.java  AOT 两阶段助手（record / create 各自独立进程）
build.sh / prepare-jre.sh     手工打包（无 Gradle）
results/                      5 种模式的实测报告与 GC/AOT 日志
```

## 还没做的

- **多 ABI**：只做 arm64-v8a（模拟器不在范围内）。
- AOT 的 record/create 目前是 Activity（`:aotrecord` / `:aotcreate`）；
  正式实现里换成 `NativeActivity`/service 或 Rust 侧起独立进程即可，机制一样。

## 范围

Tessera 的手机版只要求现代版本（26.x，原生 Vulkan / SDL3），1.0–1.5.2 的 applet 路径不在
范围内。**JRE 只有 `full` 和 `safe` 两档，默认 `safe`**——26.x 引用
`javax.sound.sampled.AudioFormat`（在 `java.desktop` 里），所以 `java.desktop` 不能省，
原先的 `min` 档已删除。AWT 的 *窗口* 仍然不需要，所以不用 Caciocavallo、
不用假 `libawt_xawt.so`、不用 `tessera.legacy` 那套依赖。
