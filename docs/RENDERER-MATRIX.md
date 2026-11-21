# 渲染器 × MC 版本矩阵（含"MobileGlues 是否支持 1.17-"的核实）

## 结论

| MC 版本 | 渲染器管线 | MobileGlues（单件） | 备注 |
|---|---|---|---|
| ≤ 1.16.x | **固定管线**（`glBegin/glEnd`、矩阵栈、client arrays、alpha test、fog） | ❌ 不支持 | `gl/gl_stub.cpp` 里这些函数全是 no-op |
| 1.17 – 1.21.x | core profile 3.2+ | ✅ | MC 1.17 起换成 VAO/VBO/GLSL |
| 26.x | core profile **3.3** + 原生 Vulkan 后端 | ✅（GL 后端） | 26.3 里已 grep 不到任何固定管线调用 |

**所以"MobileGlues 不支持 1.17-"这个说法属实**，准确讲是：**单件 `libmobileglues.so`
只覆盖 1.17+**；要跑 ≤1.16 还得叠一层固定管线兼容层（FCL 用的是
`libSimpleFPEWrapper.so`）。

## 证据 1：源码里 2274 个 GL 函数是 stub

`MobileGlues-cpp/gl/gl_stub.cpp`（LGPL-2.1）里有 **2274** 个 `STUB_FUNCTION_HEAD`，
按名字抽查固定管线入口，全是空实现：

```
glBegin             -> STUB      glEnd               -> STUB
glVertex3f          -> STUB      glMatrixMode        -> STUB
glLoadIdentity      -> STUB      glOrtho             -> STUB
glEnableClientState -> STUB      glAlphaFunc         -> STUB
glFogf              -> STUB      glPolygonMode       -> STUB
```

而核心管线的函数是真实现：

```
glDrawArrays / glDrawElements / glGenVertexArrays / glBufferData -> 实现
```

`gl/getter.cpp` 里 `GL_CONTEXT_PROFILE_MASK` 也恒返回 `GL_CONTEXT_CORE_PROFILE_BIT`。

## 证据 2：设备上请求 2.1/兼容 profile 也拿不到兼容上下文

`probe/mgprobe.c` 带 `MG_NO_PROFILE=1`（不带 profile 位）请求 GL 2.1：

```
createContext(GL 2.1) -> 成功
GL_VERSION   = 4.6.0 §4§l(4.0.0) MobileGlues 2.0.1·Dev1
context: major=2 minor=1 profile_mask=0x1 (core=0x1 compat=0x2)
```

即：**它只会给 core profile**，老客户端（依赖 `glBegin` 等）拿到上下文也画不出东西。

## 证据 3：FCL 自己就是"MG + SFPEW"组合

`FCL/src/main/java/com/mio/manager/RendererManager.kt`：

```kotlin
// SFPEW 兼容层对内置 MG 硬编码启用，组合后无 MC 版本下界（旧版固定管线由层补齐），
// 故注册信息不再声明 minMCver（版本门控与列表展示均按无下界处理）
```

`FCL/libs/SimpleFPEWrapper-release.aar` → `libSimpleFPEWrapper.so`（arm64 5.9 MB），
加载在内置渲染器前面；`RendererPlugin.kt` 的注释说明它"默认启用，仅对自带 FPE/完整 GL
的内置渲染器关闭"。

对照 FCL 里各渲染器的版本标注（`RendererManager.kt`，字段语义见代码）：

| 渲染器 | 库 | 标注 |
|---|---|---|
| Holy-GL4ES | `libgl4es_114.so` | `1.21.4` |
| VGPU | `libvgpu.so` | `1.16.5` |
| Zink | `libglxshim.so` + `libEGL_mesa.so` | `26.3-snapshot-3`，`displayMaxMCver = 26.2` |
| Krypton Wrapper (NG-GL4ES) | `libng_gl4es.so` | `26.3-snapshot-3`，`displayMaxMCver = 26.2` |
| MobileGlues | `libmobileglues.so`（+SFPEW） | 无下界 |

## 对 Tessera 的影响

- 目标是 **26.x**：26.3 里 `glBegin`/`glMatrixMode`/`glOrtho`/`glEnableClientState`/
  `glAlphaFunc`/`glFog*` 的出现次数都是 **0**，所以 **只需要 MobileGlues 单件**，
  不需要 SFPEW。
- 如果哪天真要支持 1.16 及更早：加 `SimpleFPEWrapper`（或直接用 GL4ES），但那意味着
  同时维护两条渲染路径，和"只支持现代版本"的决定冲突。
- MobileGlues 是 **LGPL-2.1**（动态链接 + 提供库源码/声明即可），SFPEW 同样要按各自许可处理。
