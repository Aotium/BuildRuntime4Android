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

---

# 附：`libmobileglues.so` + SFPEW 是怎么组合的，有什么弊端

## 一、接线（FCL 的实际做法）

`FCL/src/main/java/com/tungsten/fclauncher/FCLauncher.java`：

1. **游戏侧只看到包装层。**
   `rebaseArgs()` 把 LWJGL 的 GL 库换成包装层：
   ```java
   String glLibName = RendererPlugin.isSfpewLayerEnabled(config.getRenderer())
       ? FCLPath.NATIVE_LIB_DIR + "/libSimpleFPEWrapper.so"
       : config.getRenderer().getGLPath();
   ```
   SDL 的 `SDL_EGL_LIBRARY` 与 GL 库也一并指向它（包装层导出完整 EGL 面），
   底座渲染器（MobileGlues）只剩 EGL + 驱动。
2. **包装层怎么找到底座。**
   ```java
   envMap.put("SFPEW_LAYER", "1");
   envMap.put("SFPEW_EGL", envMap.get("POJAVEXEC_EGL"));   // 底座的 EGL 绝对路径
   if (relaxed) envMap.put("SFPEW_RELAXED_CONTEXT", "1");  // 放宽版本/profile 检查
   ```
   `SFPEW_EGL` 是文档里的正式开关："非空则用它替代 `libEGL.so` 作为后端 EGL"；
   `SFPEW_RELAXED_CONTEXT` "拉平上下文版本要求"——老客户端请求 2.1/兼容 profile 才能过。
3. **开关规则**（`RendererPlugin.kt`）：
   - 内置 MobileGlues → **默认开**；
   - 自带 FPE/完整 GL 的内置渲染器（NG-GL4ES / GL4ES / VGPU / Zink）→ 硬编码**关**；
   - 插件渲染器 → 默认关，用户在"高级设置"里开；
   - 装了自带 FPE 的 mod（`angelica` / `actinium`）→ **整层跳过**（否则双重模拟）。

## 二、内部结构（SFPEW 文档）

SFPEW 定位是"兼容包装层，不是驱动"（`SFPEW-Docs/README.md`）：

```
application / LWJGL
  -> SFPEW 导出的符号 或 eglGetProcAddress 结果
  -> entry barrier + 上下文本地逻辑状态
  -> 固定管线转换 / shader 翻译 / 有序透传
  -> 从当前 EGL 实现拿到的函数指针
  -> GLES 3 / 桌面 GL 后端
```

- **interposition**：resolver 里有 529 个名字，决定某个调用是被包装还是转发。
- **backend loader**：从 `SFPEW_EGL`（或 `libEGL.so`）的 `eglGetProcAddress` 建函数表，
  不静态链接任何 GL。
- **FFP 模拟**：保留矩阵栈、当前颜色/法线/纹理坐标、enable 位、光照/材质、雾、
  alpha test、clip plane 等；`fpe_shadergen` 按状态生成 shader 变体，把立即模式顶点
  和客户端数组攒进**私有 VAO/VBO**，最后 `glDrawArrays`；显示列表 record/replay，
  可编译的立即几何会预编译。
- **可编程兼容**：GLSL 1.10/1.20 源码翻译；给用户 program 喂兼容 uniform。
- **隔离原则**：用自己 VAO/VBO/program 之后，"在 entry point 返回前恢复应用可见的绑定"。

## 三、弊端（有官方文档背书）

1. **三层翻译，成本叠加。**
   FFP 调用 → SFPEW 生成 shader/VAO/VBO → **MobileGlues 再把 GLSL 翻成 ES**
   （glslang + SPIRV-Cross）→ 驱动。每条 draw 还要切 program/VAO、上传 client memory、
   恢复绑定。文档明说："Client-memory geometry is copied into private buffers for VAO
   isolation … an unavoidable upload cost"。老版本 MC 的立即模式顶点量本来大，
   这层 CPU 开销最直接。
2. **语义覆盖不完整**（`capabilities.md` 的 Explicit limits）：
   - 不是完整 GL 实现，**不承诺 GL 1.x/2.1 一致性**；
   - `glPolygonMode` 的 LINE/POINT 模拟**未实现**；
   - selection/feedback 只接受"可 CPU 读的顶点源"；
   - pixel transfer/raster 行为不等价于老驱动；
   - 用户 program 的 FFP attribute 喂送是**选择性**的；
   - 显示列表是 record/replay（部分可编译），不是原生语义。
3. **后端合同窄**：最低 **ES 3.0 / GL 3.2**；且"ES 路径自动化覆盖最广，桌面 GL 后端
   只有静态 profile 覆盖 + 人工验证"。
4. **调试面变大**：MC、SFPEW、MobileGlues、驱动四层状态都可能是问题来源，
   调试开关也分散（`SFPEW_DUMP_SHADERS`、`SFPEW_DEBUG_PRE`、MG 的 `ignoreError`、
   `customGLVersion`、`SFPEW_RELAXED_CONTEXT`…）。
5. **mod 冲突**：自带 FPE 的 mod（Angelica/Actinium）必须整层关；Sodium/Iris 这类
   modern 管线 mod 走 SFPEW 只有透传开销。这也是 FCL 把开关做成"按渲染器 + 按 mod"的原因。
6. **许可变复杂**：MobileGlues **LGPL-2.1**，SFPEW 源码树 **LGPL-3.0**，且各自捆绑
   glslang/SPIRV-Cross。与 GPL-3.0 的 Tessera 组合必须满足"可重链接 + 提供源码/声明"。
7. **对 26.x 纯属负担**：26.3 里 `glBegin`/`glMatrixMode`/`glOrtho`/`glAlphaFunc` 出现
   次数为 0，SFPEW 只剩透传与额外的符号/状态层。

## 四、对 Tessera 的建议

- **26.x：只开 MobileGlues，不开 SFPEW。** 省掉一层翻译、一层 LGPL-3.0 义务，
  以及"四层状态"的调试成本。
- 只有真的决定支持 1.16- 时才引入 SFPEW（或直接 GL4ES），并接受上面的第 1–6 条。
- 真要引入，最小验证顺序：`SFPEW_RELAXED_CONTEXT=1` 起 2.1 兼容上下文 →
  跑 1.16.5 到主菜单 → 再测 1.12.2（GUI 立即模式最重）。
