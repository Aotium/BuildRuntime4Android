# BuildRuntime4Android

一个仓库，一条命令，编出 **Android（arm64-v8a / bionic）上跑 Minecraft 26.x 所需的整套运行时**：

- **JRE**：OpenJDK 28 EA 交叉编译到 Android（`libjvm.so` 同进程 `dlopen` + `JNI_CreateJavaVM`，
  无 root，GC/AOT/-javaagent 全部验证过）
- **原生库**：LWJGL 3.4.3（含 Android 输入桥）、SDL3、shaderc、SPIRV-Cross、FreeType、
  OpenAL Soft（Oboe/OpenSL）、jemalloc、JNA dispatch
- **Java 侧补丁**：LWJGL 的 `lwjgl-sdl` / `lwjgl-glfw` 的 Android 钩子
- **打包**：目录树 + zip + 发布用 manifest + SHA256SUMS，启动器直接取

前身是两个仓库（`BuildJRE4Android` 与 `BuildNatives4Android`），这里合并成一个：
两边的 git 历史都保留在 `jre/` 与 `natives/` 前缀下，旧路径对照见
[`docs/PORTING-MAP.md`](docs/PORTING-MAP.md)。

```sh
make deps            # 一次性：系统 dev 包 + NDK r30/r28 + 构建期 JDK（已有的跳过）
make                 # 之后只有这一条：JRE + 原生库 + 合并打包
```

其余入口（都是一条命令、幂等、可反复跑）：

```
make                 # 全量：JRE + 原生库 + 合并打包（约 1 小时 / 4 核，JRE 占大头）
make natives         # 只编原生库并打包（约 10 分钟）
make jre             # 只编 JRE 并打包（约 50 分钟）
make package         # 只打包（复用 build/ 里的产物）
make test-apk        # 用编好的 JRE 打 demo APK（真机跑 58 项检查）
make deps            # 准备环境：系统 dev 包 + NDK r30/r28 + 构建期 JDK
make deps-check      # 只体检环境，不安装
make versions        # 打印最终生效的版本与工具链
```

**“一键”的边界**：`make` 自己要的东西（NDK、boot JDK、源码、freetype/cups）都会自己下，
不需要先手工摆文件；但**系统层的包**（`cmake`、X11/fontconfig/alsa 的 dev 头、`autoconf` …）
需要 root，所以单独放在 `make deps` 里，跑一次即可，之后才算真正一键。

## 依赖

| 项 | 要求 / 获取方式 |
|---|---|
| 系统 | Linux x86_64（macOS 也能跑原生库那半边；JRE 那半边按 Linux 验证过） |
| 工具 | `git` `curl` `make` `cmake` `python3` `zip` `unzip` `sha256sum` `nproc`（`make deps` 装） |
| 系统 dev 包 | `autoconf`、X11/xtst/render/xext/xt、fontconfig、elf、alsa 头（`make deps` 装） |
| 构建期 JDK | 需支持 `javac --release 8`；`env.sh` 自动挑选，缺失时 `make deps` 下 Temurin 21 到 `work/toolchains/`（`BUILD_JDK` 可覆盖） |
| 原生库 NDK | **r30**，缺时自动下载到 `$HOME/android-ndk-r30`（`NATIVES_NDK` 可指定现成的） |
| JRE NDK | **r28**，缺时自动下载到 `work/jre/android-ndk-r28`（`JRE_NDK` 可指定现成的） |
| Boot JDK | Temurin **27.0.1.1+4**，`build-jre.sh` 自动下载到 `work/jre/` |
| JRE 源码 | `openjdk/jdk` 的 tag **`jdk-28+28`**（`OPENJDK_REF` 可改；上游 master 已是 29-internal） |

版本只有一处真源：[`config/versions.env`](config/versions.env)。改版本改那里。
`systemtap-sdt-dev` 装不装都行：dtrace probes 已关（`--with-jvm-features=-dtrace`）。

## 产物

```text
dist/
├── aotium-runtime-<date>-arm64-v8a/          完整运行时（启动器用这一份）
│   ├── jre/                                   lib/ conf/ legal/ release（无 bin/）
│   ├── lwjgl/3.4.3/
│   │   ├── lwjgl*.jar                         12 个模块 + Android 补丁类
│   │   └── natives/arm64-v8a/                 liblwjgl*.so + libfreetype.so
│   ├── native/arm64-v8a/                      libSDL3 libshaderc libspirv-cross
│   │                                          libopenal libjemalloc libc++_shared
│   ├── jna/5.17.0/libjnidispatch.so
│   ├── licenses/
│   ├── manifest.json                          每个文件的 sha256/size
│   └── SHA256SUMS
├── aotium-runtime-<date>-arm64-v8a.zip
├── aotium-runtime-manifest.json              发布清单：files.zip.{name,sha256,size}
├── aotium-natives-3.4.3-arm64-v8a.zip        `make package` 的 natives 模式
├── aotium-jre-<date>-arm64-v8a.zip           `make package` 的 jre 模式
└── SHA256SUMS
```

### Release 里的资产名是固定的

打 tag（`v*`）会触发 [`release.yml`](.github/workflows/release.yml)：并行从零编 JRE 与原生库，
合成一份运行时，然后发 Release。启动器按固定名字索引，不需要猜日期：

```text
https://github.com/Aotium/BuildRuntime4Android/releases/latest/download/runtime.zip
https://github.com/Aotium/BuildRuntime4Android/releases/latest/download/sha256sum
https://github.com/Aotium/BuildRuntime4Android/releases/latest/download/manifest.json
```

| 资产 | 内容 |
|---|---|
| `runtime.zip` | 完整运行时（就是上面 `dist/aotium-runtime-<date>-arm64-v8a/` 的内容） |
| `sha256sum` | `sha256sum runtime.zip` 的原样输出，两列：`<hex>  runtime.zip` |
| `manifest.json` | 版本、`min_sdk`、`jre` 档位、每个文件的 sha256/size、安装说明 |

启动器的取包顺序：`sha256sum` → 下 `runtime.zip` → 校验 → 解压；需要更多元数据再读 `manifest.json`。

安装约束（都在 manifest 的 `install` 里）：

- JRE 解到 `files/jre`，`targetSdk ≥ 34` 时**必须把每个文件设为只读**后再 `dlopen`
  （Android 14 起的动态代码加载要求）。
- `dlopen` 顺序：先 `libc++_shared.so`，再 `lib/server/libjvm.so`，其余 `.so` 互相依赖，
  用"多轮重试"最稳。
- OpenAL：`ALSOFT_DRIVERS=opensl` 是默认推荐；`oboe` 需先过路由切换测试。
- 所有 native 的 `LOAD` 段都是 16 KB page 对齐（`-Wl,-z,max-page-size=16384`）。

## 目录

```text
config/versions.env       版本与目标的唯一真源
scripts/
  env.sh                  统一环境（路径、NDK、构建期 JDK）——所有脚本 source 它
  build-all.sh            一条命令的入口（all | natives | jre | package）
  build-jre.sh            JRE 流程（deps → libs → jdk → image → pack）
  build-natives.sh        原生库流程
  stage-jre.sh            JRE tar.xz → build/jre/stage（启动器可直接解压的镜像）
  package.sh              打包（full | natives | jre）
jre/                      JRE recipe：JDK 28 补丁、set_devkit_path.sh、各步骤脚本
natives/                  原生库 recipe：LWJGL/SDL3/shaderc/SPIRV-Cross/FreeType/OpenAL/jemalloc/JNA
java/                     游戏侧 CallbackBridge（打进 lwjgl-glfw.jar）
test/jvmtest/             demo APK：dlopen + CreateJavaVM + 58 项检查（无 Gradle）
tools/probe/              设备图形能力探测（vkcheck.py / glprobe.c / mgprobe.c）
docs/                     构建记录、设备探测、渲染器矩阵、迁移对照
releases/SHA256SUMS       历史发布产物的哈希（二进制不入库）
work/  build/  dist/      工作区与产物（git 忽略）
```

## 关键结论（细节见 `docs/`）

JRE 侧（`docs/BUILD-LOG.md`、`test/jvmtest/REPORT.md`）：

1. **补丁 rebase 很便宜**：FCL 的 JDK 25 补丁 52 个文件里 43 个在 28 上原样通过，
   真正新写的只有 3 处（bionic 的 C 函数没有 `noexcept`、`dlvsym` 的 API 门限、
   `net_util_md.c` 的半截 `#if`）。最终补丁 2097 行 / 46 文件。
2. **API 28 是硬下限**：JDK 28 的 `ProcessImpl` 无条件编 `posix_spawn`，
   而 bionic 的 `posix_spawn` 家族自 API 28 才有。
3. **`java.desktop` 是硬依赖**：MC 26.x 的 `client/sounds`、`blaze3d/audio` 引用
   `javax.sound.sampled.AudioFormat`，而平台模块的包不能被 classpath stub 顶替。
   所以只有 `full` / `safe` 两档，`safe` 是目标产物（117 MB 解包 / 24 MB 下载）。
4. **ZGC 要 `-XX:-UseNUMA`**：否则 NUMA 钩子调 `set_mempolicy`（arm64 syscall 236），
   被 seccomp 以 SIGSYS 杀掉。
5. **AOT 是三段式**：`-XX:AOTCacheOutput=X` 只写 `X.config`；还要
   `-XX:AOTMode=create -XX:AOTConfiguration=X.config -XX:AOTCache=X` 生成 `.aot`；
   再 `-XX:AOTCache=X` 回放。record 与 create 都要独占进程。到 `main` 251–265 ms → 80–111 ms。

原生库侧：

6. **`liblwjgl.so` 静态链 libffi 3.8.0**（与 3.4.3 自带头匹配），jemalloc **必须 ≥ 5.4.0**
   （5.3.x 缺 `je_free_sized`）。
7. **LWJGL 的 Android 钩子**只动三个位置：`SDLInit.SDL_Init` 通知启动器、
   `SDL_SetWindowRelativeMouseMode` 转发 grab 状态、`SDL_GetDisplayName` 返回稳定标签。
   官方 jar 其余字节不变。
8. **两个跨仓库契约**（改名后跟着变了，宿主启动器要同步）：
   - `CallbackBridge` 里 `System.loadLibrary("aotium_bridge")` —— 启动器侧要提供
     `libaotium_bridge.so`（原来的 `libtessera_bridge.so`）。
   - 产物前缀统一成 `aotium-*`（`dist/aotium-runtime-…`、`aotium-natives-…`、
     `aotium-jre-…`）；Release 的资产名仍是固定的 `runtime.zip` / `sha256sum` / `manifest.json`，
     不受影响。
9. **MTE 风险**：GrapheneOS/Android 17 可能给 native 指针打 tag，LWJGL 3.4.3 + Java 28
   走 FFM 读字符串会拒绝这类指针。启动器需 `android:memtagMode="off"`。

图形不是 JVM 问题：MC 26.x 的 Vulkan 后端要 Vulkan 1.2 + 5 扩展 + 9 feature（含
`VK_KHR_push_descriptor`），Mali 一族普遍缺；但 MC 的 GL 后端只要 GL 3.3 core，
MobileGlues 能在 GLES 3.2 上给出 3.3/4.0/4.6。设备路由与实测见
`docs/DEVICE-PROBE.md`、`docs/RENDERER-MATRIX.md`。

## GitHub Actions

三个 workflow，全部**不用缓存、从零编译**（`debian:trixie` 容器里跑仓库自己的脚本）：

| workflow | 触发 | 内容 | 实测 |
|---|---|---|---|
| `natives.yml` | push 改到 `natives/ java/ scripts/ config/` 或手动 | `make deps` → `make natives`，产物 `natives-dist` | **7–9 分钟**，22 MB 包 |
| `jre.yml` | push 改到 `jre/ scripts/ config/` 或手动 | `make deps` → `make jre`，产物 `jre-dist`（含 stage + tar.xz） | **32 分钟**，40 MB 包 / 121 MB 解包 |
| `runtime.yml` | 手动 | 取两次构建的 artifact → 还原 stage → `scripts/package.sh` | **30 秒**，61 MB 包 / 236 文件 |
| `release.yml` | 打 `v*` tag（或手动给 tag） | 调 `natives.yml` + `jre.yml`（并行）→ 拼包 → 发 Release，资产固定为 `runtime.zip` / `sha256sum` / `manifest.json` | ≈ **35 分钟** |

`runtime.yml` 是"拼包"而不是"再编一遍"：它用 `gh run download` 取 `jre` / `natives`
**最近一次成功**的产物（也可以显式给 run id），把两个 stage 还原到
`build/{natives,jre}/stage`，`scripts/package.sh` 看到 stage 已存在就不再触发构建。

发版：

```sh
git tag v1.0.0 && git push origin v1.0.0      # 触发 release.yml
gh release view v1.0.0 --json assets          # 看资产
```

这套 CI 是"从零"的：没有 `actions/cache`，每次都是干净的 `debian:trixie` + 仓库内容 +
repository 里的脚本；改 `scripts/` 会被当成正常变更重新验证。它已经抓到过两个只在
干净环境里才会暴露的问题（下载 NDK 前没装 `unzip`、JDK configure 需要 `file`/`m4`/`bc`/`cpio`）。

## 单独跑某一步

```sh
# 原生库：指哪打哪
./natives/build-lwjgl.sh        # 只重建 liblwjgl*.so（源码缓存在 work/natives/）
./natives/build-openal.sh
./natives/stage.sh              # 重新暂存 build/natives/stage

# JRE：按步骤
JRE_STEPS=image,pack ./scripts/build-jre.sh    # 只重做 jlink 镜像 + 打包
JRE_PROFILE=full ./scripts/build-jre.sh        # 换 profile
JRE_TAR=work/jre/jre28-arm64-20260101-release.tar.xz ./scripts/stage-jre.sh

# 打包模式
./scripts/package.sh natives    # 只出原生库包
./scripts/package.sh jre        # 只出 JRE 包
```

## 范围

- 只做 **arm64-v8a**，不做 x86_64、不做模拟器。
- 只覆盖 **MC 26.x**（Vulkan/SDL3）。1.0–1.5.2 的 applet/AWT 路径不在范围内。
- `libfcl.so` / `libpojavexec.so` 是宿主启动器的 JNI 库，不在本仓库构建。

## 许可

- 本仓库 GPL-3.0-or-later（见 `LICENSE`）。JRE recipe 衍生自
  [FCL-Team/Android-OpenJDK-Build](https://github.com/FCL-Team/Android-OpenJDK-Build)（GPL-3.0）。
- 产出的 JRE 是 OpenJDK 的构建（GPL-2.0-with-Classpath-exception），分发时需提供
  对应源码与补丁（`jre/patches/`）。
- 随包的原生组件保留各自许可证，打包时会复制到 `dist/**/licenses/`。
- 二进制不入库，只在 `releases/SHA256SUMS` 记录哈希。
