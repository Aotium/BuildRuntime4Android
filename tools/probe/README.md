# probe —— 设备图形能力探测

两个小工具，用来在**装游戏之前**判断一台 Android 设备能不能跑 MC 26.x。

## `vkcheck.py`：Vulkan 能力对照 MC 的必需集

```sh
adb shell 'cmd gpu vkjson' > vk.json
./vkcheck.py vk.json
```

```sh
./vkcheck.py vk.json --gles 3.2      # GLES 版本可选，用来判断 MobileGlues 路线
```

输出每一项的 OK/MISS，以及结论：

```
A  MC 原生 Vulkan 后端的必需集全部满足
B  Vulkan 不够，但 GLES>=3.0 → MobileGlues 可以给出 OpenGL 3.3+（MC 的 GL 后端）
C  两条路都不行
```

必需集是从 `com.samsung.../renderpearl/backend/vulkan/VulkanFeatureSets.java`
（MC 26.3 反编译）抄的；B 的判定用的是 Mesa 23.x 的 zink **base requirements**
（`logicOp`/`fillModeNonSolid`/`shaderClipDistance` + 几个扩展），只是启发式，
真实 GL 版本要靠 `glprobe` 跑。

## `mgprobe.c`：MobileGlues（GL on GLES）

```sh
# 从 FCL/libs/MobileGlues-release.aar 解出 jni/arm64-v8a/libmobileglues.so
adb push libmobileglues.so mgprobe /data/local/tmp/mg/
echo '{"customGLVersion": 46}' > config.json      # 不写就是默认 4.0
adb push config.json /data/local/tmp/mg/
adb shell 'cd /data/local/tmp/mg && chmod 755 mgprobe *.so &&
  MG_DIR_PATH=/data/local/tmp/mg LD_LIBRARY_PATH=/data/local/tmp/mg ./mgprobe 4 6'
```

它 dlopen MobileGlues（它自带完整 EGL 前端），建 pbuffer + **桌面 core profile**
context，然后打印 `GL_VERSION` / `GL_RENDERER` / `GLSL` / 扩展数。

实测（Mali-G57 / GLES 3.2）：默认 `customGLVersion=40` 时建 3.3/4.0 core 都成功；
写成 `46` 后 `GL_VERSION = 4.6.0 … MobileGlues`。见 `../docs/DEVICE-PROBE.md`。

## `zinkprobe.c`：Zink（GL on Vulkan）

用 FCL 仓库里的 Mesa（`FCL/libs/kopper-zink-release.aar`：

```
libEGL_mesa.so  libglapi.so  libzink_dri.so  libglxshim.so
```

）在设备上拉一个 surfaceless / pbuffer 的 EGL + OpenGL context，打印
`GL_VERSION` / `GL_RENDERER` / `GLSL`。

```sh
NDK=$ANDROID_SDK/ndk/27.2.12479018
$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android28-clang \
    -O2 -o glprobe glprobe.c -ldl

adb push glprobe /data/local/tmp/zink/
# 解 aar 里的 arm64-v8a/*.so 到同一目录，并 cp libzink_dri.so zink_dri.so
adb shell 'cd /data/local/tmp/zink && chmod 755 glprobe *.so &&
  LD_LIBRARY_PATH=/data/local/tmp/zink MESA_LOADER_DRIVER_OVERRIDE=zink \
  GALLIUM_DRIVER=zink LIBGL_DRIVERS_PATH=/data/local/tmp/zink ./glprobe 4 5'
```

参数是想要的 GL 主/次版本；返回 0 表示 context 建成。实测结果见
`../docs/DEVICE-PROBE.md`。
