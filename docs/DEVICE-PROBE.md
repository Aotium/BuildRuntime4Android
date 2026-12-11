# 设备图形能力实测（ZTE 7552N / Unisoc T760 / Mali-G57）

目的：判断一台真实的 Android 13 设备能不能跑 MC 26.3 的两种后端（原生 Vulkan /
OpenGL 3.3 + Zink）。结论先说：**这台机器两条路都不通**。

## 设备

```
SoC      Unisoc T760 (ums9620)，GPU Mali-G57
Android  13 (API 33)
Vulkan   1.3.225（比 MC 要求的 1.2 还高，但版本号不是门槛）
GL      GLES 3.2 v1.r40p0-01eac0（Android 系统只提供 GLES，没有桌面 GL）
```

## 1. MC 26.3 原生 Vulkan 后端：缺 3 项

必需集来自反编译的 `VulkanFeatureSets.REQUIRED_FEATURESET`。

| 项 | 这台设备 |
|---|---|
| `VK_KHR_dynamic_rendering` | ✅ |
| **`VK_KHR_push_descriptor`** | ❌ |
| `VK_KHR_synchronization2` | ✅ |
| **`VK_EXT_vertex_attribute_divisor`** | ❌（`vertexAttributeInstanceRateDivisor` 也没有） |
| `VK_KHR_swapchain` | ✅ |
| **`multiDrawIndirect`** | ❌（= 0） |
| `drawIndirectFirstInstance` / `samplerAnisotropy` / `shaderDrawParameters` | ✅ |
| `timelineSemaphore` / `hostQueryReset` / `synchronization2` / `dynamicRendering` | ✅ |

`push_descriptor` 不是可选项：`VulkanRenderPass.java:363` 直接调用
`KHRPushDescriptor.vkCmdPushDescriptorSetKHR(...)`，没有 fallback。所以
patch 掉 feature 集没用，得重写描述符管理。

`vkcheck.py` 的判定：**VERDICT C**。

## 2. Zink（桌面 GL 的唯一来源）：起不来

- FCL 的 `kopper-zink-release.aar` 里是 **Mesa 23.0.4**（`libzink_dri.so` 里
  `"%s%u.%u%s Mesa 23.0.4 (git-9ea0decb31)"`）。Mesa 23 的 zink 上限是 GL 4.5；
  **GL 4.6 要 Mesa 24+**，所以这台设备无论如何都拿不到 4.6。
- 实测（`probe/glprobe.c`）：

```
MESA-LOADER: failed to retrieve device information
WARNING: selected Vulkan device (Mali-G57) doesn't support base Zink requirements:
         feats.features.logicOp feats.features.fillModeNonSolid feats.features.shaderClipDistance
EGL 1.5 vendor=Mesa Project
pbuffer ok
createContext(4.6 / 4.5 / 4.4 / 4.0 / 3.3) -> 全部 EGL_BAD_MATCH (0x3009)
```

vkjson 里这三个 feature 都是 0：

```
logicOp = 0   fillModeNonSolid = 0   shaderClipDistance = 0
```

也就是说 **Mali-G57 的驱动连 zink 的 base requirements 都不满足**，GL context
根本建不出来。（顺带：这三个 feature 在桌面 GPU 上都是必有项，所以 MC 的
Vulkan 必需集"看起来像桌面"并不意外。）

## 3. MobileGlues（GL on GLES）：**能用**

`MobileGlues`（`MobileGL-Dev/MobileGlues`，LGPL-2.1）的思路正相反：不去碰 Vulkan，
而是在 **GLES 3.x** 上实现一套桌面 GL（glslang + SPIRV-Cross 做 GLSL→ES 转换），
自带完整 EGL 前端把 `eglCreateContext` 映射成「GLES3 后端 + 虚拟桌面 context」。

实测（FCL `MobileGlues-release.aar` 里的 `libmobileglues.so`，MobileGlues 2.0.1·Dev1）：

```
EGL initialized successfully
OpenGL ES Version: OpenGL ES 3.2 (320)
EGL 1.4   chooseConfig ok   pbuffer ok
createContext(GL 3.3 core) -> 成功
GL_VERSION   = 4.0.0 MobileGlues 2.0.1·Dev1
GL_RENDERER  = Mali-G57 | OpenGL ES 3.2
GLSL         = 4.60 MobileGlues with glslang and SPIRV-Cross
```

默认 `customGLVersion = 40`（4.0）。把它写进 `$MG_DIR_PATH/config.json` 后：

```json
{"customGLVersion": 46}
```

```
GL_VERSION = 4.6.0 §4§l(4.0.0) MobileGlues 2.0.1·Dev1
GLSL       = 4.60 MobileGlues with glslang and SPIRV-Cross
```

而 MC 26.3 的 GL 后端只要 **3.3 core**（`GlBackend.java:64-68`：

```java
SDL_GL_SetAttribute(17, 3);   // CONTEXT_MAJOR_VERSION = 3
SDL_GL_SetAttribute(18, 3);   // CONTEXT_MINOR_VERSION = 3
SDL_GL_SetAttribute(19, 2);   // PROFILE_MASK = CORE
```

），也就是说 **MobileGlues 恰好提供了 MC GL 后端要的那个东西**——包括 GL 4.6。

## 3.1 一条边界：单件 MobileGlues 只覆盖 1.17+

MobileGlues 的 `gl_stub.cpp` 有 2274 个空实现，固定管线（`glBegin`/`glEnd`/`glMatrixMode`/
`glOrtho`/`glEnableClientState`/`glAlphaFunc`/`glFog*`…）全在里面，`GL_CONTEXT_PROFILE_MASK`
恒为 core。实测请求 GL 2.1 无 profile 时仍返回 core 上下文：

```
context: major=2 minor=1 profile_mask=0x1 (core)
GL_VERSION = 4.6.0 ... MobileGlues
```

所以要跑 ≤1.16 必须叠加固定管线兼容层（FCL 用 `libSimpleFPEWrapper.so`）。详见
`RENDERER-MATRIX.md`。MC 26.x 不用管这件事——26.3 里已经没有任何固定管线调用。

## 4. 结论与影响

| 路线 | 这台设备 | 原因 |
|---|---|---|
| MC 原生 Vulkan | ❌ | 缺 `push_descriptor` / `vertex_attribute_divisor` / `multiDrawIndirect` |
| MC GL 3.3 + Zink | ❌ | 缺 zink base features（`logicOp` 等），建不出 context |
| **MC GL 3.3 + MobileGlues** | **✅** | MobileGlues 在 GLES 3.2 上给出 3.3/4.0/4.6 core，实测建成 |
| OpenGL 4.6 | ✅（经 MobileGlues） | 系统本身只有 GLES 3.2；`customGLVersion=46` 后 MobileGlues 报 4.6 |

于是"手机太低端"这个判断要修正：**这台 Mali-G57 的问题不是性能，而是 MC 的 Vulkan
后端要一套桌面级扩展。** 走 MC 的 GL 后端 + MobileGlues，这台机器是有戏的——
剩下的是真实跑起来之后的兼容/性能问题（GLSL 翻译、draw call 开销、mod 依赖的
GL 扩展），以及 LGPL-2.1 的分发义务。

对 Tessera 的意义：

1. **设备预检**仍然要做（`probe/vkcheck.py`）：A=Vulkan，B=GL+MobileGlues，C=不支持。
2. 渲染器矩阵变成两档：**Adreno/Xclipse → MC 原生 Vulkan**；
   **Mali/其他 GLES3 设备 → MC GL 3.3 + MobileGlues**。Zink 只在两者都不行时才有意义。
3. 下一步应该是**真跑 26.3 到主菜单**：`--graphicsBackend opengl` +
   `-Dorg.lwjgl.opengl.libname=<...>/libmobileglues.so` + SDL 的 GL 3.3 core 窗口。
