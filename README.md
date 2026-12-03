# SpektraDark

HarmonyOS NEXT 上的光谱胶片暗房 —— 银盐工艺的数字实现。把光送进胶片的染料层，
再透过相纸显影：不是 LUT 滤镜，是一条真实的物理光路。

应用名 **SpektraDark**，包名 `com.spektradark.app`。本仓库是它的完整源码
（工程目录名沿用 `HarmonySpektraLab`）。

> **基于开源项目 [SpektraLab](https://github.com/JamesQiu2005/SpektraLab)（非官方移植）。**
> 引擎与胶片/相纸数据来自 SpektraLab（GPL-3.0-or-later），其上游是
> [spektrafilm](https://github.com/andreavolpato/spektrafilm)（Andrea Volpato）。
> 本项目与上述项目均无隶属关系，也不代表其认可。

---

## 现在能做什么

| 能力 | 说明 |
|---|---|
| 导入 | 相册选图或包内示例图；EXIF 方向自动转正；长边上限 4096 |
| 胶片 / 相纸 | 24 种胶片 + 9 种相纸，从资源目录自动列出 |
| 参数 | 曝光、光晕、DIR 耦合剂、显影 γ、印相曝光、黄 Y、品红 M |
| 预览 | 900 长边（印相层约 166 ms / 拍摄层约 574 ms），Worker 渲染不阻塞界面 |
| 精细预览 | 3400 长边 |
| 导出 | JPEG / PNG，导出后自动回读校验 |
| 保存 | SaveButton 写入系统图库，或系统"另存为" |
| 配方 | 保存 / 应用 / 跨重启保留 |

---

## 架构

```
ArkTS 界面（entry/src/main/ets/pages）
        │  postMessage
        ▼
渲染 Worker（entry/src/main/ets/workers/RenderWorker.ets）
        │  import libspektra.so
        ▼
NAPI 桥（entry/src/main/cpp/ohos）
        │  spk_* C ABI
        ▼
SpektraLab 引擎（entry/src/main/cpp/engine，C++20 + Vulkan 计算着色器）
        │  dlopen libvulkan.so
        ▼
Maleoon / Mali / Adreno GPU
```

几条硬约定：

- **引擎源码是镜像，不是副本**：`cpp/engine/` 由 `tools/sync_engine.sh` 从上游生成，
  每次同步后由 `tools/apply_patches.py` 施加最小补丁（目前 4 个补丁、6 处改动，
  清单见 `cpp/engine/PATCHES.md`）。**不要手改这个目录**。
- **平台适配只在 `cpp/ohos/`**：资源解压、色彩转换、会话管理、NAPI 导出。
- **渲染只在 Worker 里**：引擎是进程级单例，主线程一律不碰，避免线程争用。
- **PixelMap 的缓冲区是 BGRA**：即使 `InitializationOptions` 写 `RGBA_8888`，
  鸿蒙仍按 BGRA 解释数据。交付前必须换序，否则红蓝互换（踩过）。

---

## 构建

前置：DevEco Studio 6.x（自带 SDK/NDK/glslang），一台 HarmonyOS NEXT 真机。
**模拟器不支持 Vulkan，跑不起来。**

```bash
# 1. 生成签名配置（仓库里没有这个文件，它存着证书密码）
cp build-profile.example.json5 build-profile.json5
#    填 material 里的六项，或在 DevEco 里 Project Structure > 签名配置 填一遍

# 2. 打包
bash tools/build.sh            # debug HAP，装到设备上看效果
bash tools/build.sh release    # release APP（.app），上架用
```

`DEVECO_HOME` 用来指定 DevEco Studio 的安装目录；也可以把路径写进仓库根目录的
`.deveco-home`（一行，该文件不进仓库），不设则按常见安装路径猜。

**克隆下来就能编译。** 仓库里已经带了编译所需的一切：引擎源码
（`entry/src/main/cpp/engine/`）、34 个预编译 SPIR-V（`rawfile/engine/vulkan/`）、
24 MB 烘焙数据与 34 个胶片/相纸 profile（`rawfile/engine/`）。
不需要上游 SpektraLab 源码，也不需要跑下面任何同步脚本。

只有想**跟进上游新版本**时才需要另外 clone 一份
[SpektraLab](https://github.com/JamesQiu2005/SpektraLab)，然后：

```bash
SPEKTRA_UPSTREAM=/path/to/SpektraLab bash tools/sync_upstream.sh
```

单独步骤：

| 脚本 | 作用 | 需要上游 |
|---|---|---|
| `tools/build.sh` | hvigor 打包（唯一构建入口） | 否 |
| `tools/apply_patches.py` | 补丁清单本身，由 `sync_engine.sh` 调用 | 否 |
| `tools/sync_engine.sh` | 镜像 `core`/`pipeline`/`gpu`/`include`/`volk` 并重放补丁 | 是 |
| `tools/build_shaders.sh` | 34 个 GLSL 计算着色器 → SPIR-V（用 DevEco 自带 glslang） | 是 |
| `tools/sync_resources.sh` | 烘焙数据 + profile + 许可证文本进 rawfile | 是 |
| `tools/sync_upstream.sh` | 上面三个串起来 | 是 |

细节见 [`tools/README.md`](tools/README.md)。

---

## 目录

```
entry/src/main/
├── cpp/
│   ├── CMakeLists.txt          引擎 + NAPI 的构建定义
│   ├── engine/                 上游镜像（生成，勿改）
│   ├── ohos/                   平台适配
│   │   ├── napi_init.cpp       11 个 NAPI 方法
│   │   ├── engine_host.cpp     资源解压、引擎生命周期
│   │   ├── photo_session.cpp   照片会话、重印/重显影选择、库存清单
│   │   ├── test_render.cpp     测试图渲染（诊断用）
│   │   └── colour_convert.h    sRGB ↔ 线性 ProPhoto
│   └── types/libspektra/       ArkTS 类型声明
├── ets/
│   ├── pages/Index.ets         暗房界面
│   └── workers/RenderWorker.ets 渲染线程
└── resources/rawfile/
    ├── engine/                 24 MB 烘焙数据 + 34 个 .spv + 许可证
    └── sample/colorchart.jpg   示例图

tools/                          构建与同步脚本，见 tools/README.md
build-profile.example.json5     签名配置模板（复制成 build-profile.json5 后填）
LICENSE                         GPL-3.0 全文，未修改
NOTICE.md                       GPL-3.0 §5(a) 修改声明
```

---

## 已知限制

- 导入长边上限 4096（引擎纹理上限 8192，float32 源图 12 MP 已占 144 MB）
- 拍摄层参数改动需重新显影（约 574 ms @ 900 长边），印相层只重印（约 166 ms）
- 片边齿孔、日期背印、对比度蒙版、场景宽容度尚未实现（上游在非 Apple 平台也拒绝）
- 导出仅 sRGB / 8 位；16 位 TIFF 与 Display P3 待做
- 导出不含 EXIF 拍摄信息（方向已烘焙进像素）

---

## 许可证

| 组件 | 许可证 |
|---|---|
| 本应用与引擎 | **GPL-3.0-or-later** |
| 胶片/相纸 profile、印相 LUT | **CC BY-SA 4.0**（Andrea Volpato / spektrafilm） |
| volk | MIT |
| HarmonyOS SDK 运行库 | 华为许可 |

- 许可证全文：[`LICENSE`](LICENSE)（GPL-3.0，未修改）
- 修改声明（GPL-3.0 §5(a)）：[`NOTICE.md`](NOTICE.md) —— 写明引擎的四处
  `OHOS-PATCH`、平台移植改动、以及哪些部分未修改
- 随应用分发的原件：`entry/src/main/resources/rawfile/engine/Licenses/`
- 应用内入口：「关于与开源许可」页（手机在取景器「⋯」菜单，平板在顶栏）

分发要求：保留版权声明、标注修改、**提供完整对应源代码**、给 profile 数据署名。
**名称与图标不在开源许可内**，对外发布须使用本项目自己的名称与图标。
