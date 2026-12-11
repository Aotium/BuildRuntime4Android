# natives/ —— Android 原生库构建配方

每个 `build-*.sh` 独立可跑（源码缓存在 `work/natives/`，输出在 `build/natives/natives/`）：

```sh
./natives/build-all.sh        # 或 make natives / ../scripts/build-natives.sh
./natives/build-lwjgl.sh      # 单独重建 liblwjgl*.so
./natives/stage.sh            # 整理成 build/natives/stage（打包用）
```

版本号在 `../config/versions.env`；工具链/编译参数在 `lib.sh`。

| 文件 | 产物 |
|---|---|
| `build-lwjgl.sh` | `liblwjgl.so`（静态 libffi）、`liblwjgl_stb/opengl/vma.so` |
| `build-java.sh` | 12 个 LWJGL jar + Android 钩子（`java/org/lwjgl/glfw/CallbackBridge.java`） |
| `build-sdl3.sh` | `libSDL3.so`（含 `patch-sdl-android.py` 的单窗口补丁） |
| `build-shaderc.sh` | `libshaderc.so` |
| `build-spirv-cross.sh` | `libspirv-cross.so` |
| `build-freetype.sh` | `libfreetype.so` |
| `build-jemalloc.sh` | `libjemalloc.so`（≥ 5.4.0，缺 `je_free_sized` 的 5.3.x 不行） |
| `build-openal.sh` | `libopenal.so`（Oboe + OpenSL 后端，Oboe 静态链入） |
| `fetch-jna.sh` | `libjnidispatch.so`（5.17.0） |
| `stage.sh` | 整理 `build/natives/stage`（lwjgl/ native/ jna/ licenses/） |
