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

## 3. 结论与影响

| 路线 | 这台设备 | 原因 |
|---|---|---|
| MC 原生 Vulkan | ❌ | 缺 `push_descriptor` / `vertex_attribute_divisor` / `multiDrawIndirect` |
| MC GL 3.3 + Zink | ❌ | 缺 zink base features（`logicOp` 等），无法建 context |
| **OpenGL 4.6** | ❌ | 系统只有 GLES 3.2；Zink 最高 4.5（Mesa 23），且此处更早就失败 |

对 Tessera 的意义：

1. **必须做设备预检**，把"能不能跑"前置到下载之前（`probe/vkcheck.py` 是原型）。
2. **必须准备第二台设备**（Adreno 或 Xclipse）才能验证 Vulkan 路线；Mali 这一族
   （联发科 / 紫光 / 三星中端 / Google Tensor G3+）在 MC 26.x 上基本出局。
3. 如果中端机是目标市场，"只支持 26.x + Vulkan"会把用户面砍得太狠；那时要么
   回到 1.x 时代的 GL 路线，要么等 MC 放宽必需集/更新 Mesa。
