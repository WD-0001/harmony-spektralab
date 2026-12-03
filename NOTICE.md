# NOTICE — 修改声明与授权说明

本文件是 **GNU General Public License v3.0 第 5(a) 条**要求的「修改声明」：它说明
HarmonySpektraLab 基于什么、改了什么、什么时候改的。

许可证全文见同目录的 [`LICENSE`](LICENSE)（GPL-3.0，未作任何修改）。

---

## 1. 这是什么

**HarmonySpektraLab** 是 **SpektraLab** 的 HarmonyOS NEXT 移植版。
它发布为应用 **SpektraDark**（包名 `com.spektradark.app`），源码即本仓库
（`harmony-spektralab`）。

SpektraLab 是一个胶片模拟暗房，它的引擎是 **spektrafilm** 的 C++ 重写。
本应用把那个引擎编译到 HarmonyOS（arm64），并用 ArkUI/ArkTS 重写了整个界面。

授权链是单向向下的，每一环都继承上一环的 GPL-3.0：

```
spektrafilm            Andrea Volpato        GPL-3.0-or-later
      │                                      数据另按 CC BY-SA 4.0
      ▼  C++/Metal 重写
SpektraLab             引擎 + macOS 应用      GPL-3.0-or-later
      │
      ▼  HarmonyOS 移植
HarmonySpektraLab      本应用                 GPL-3.0-or-later
```

三个项目之间**没有隶属或背书关系**。SpektraLab 未获 spektrafilm 项目背书；
本应用同样未获两者背书。

---

## 2. 各部分的授权

| 部分 | 位置 | 授权 |
|---|---|---|
| 本应用的全部代码（ArkTS 界面、NAPI 桥、构建脚本） | `entry/src/main/ets/`、`entry/src/main/cpp/ohos/`、`*.json5`、`CMakeLists.txt` | **GPL-3.0-or-later** |
| 引擎源码（派生自 SpektraLab，进而派生自 spektrafilm） | `entry/src/main/cpp/engine/` | **GPL-3.0-or-later** |
| spektrafilm 的 28 个胶片/相纸 profile | `entry/src/main/resources/rawfile/engine/profiles/`（其中 28 个） | **CC BY-SA 4.0** |
| 由上述 profile 烘焙的打印 LUT 与小型冲印机参数表 | `rawfile/engine/spektralab_constants.bin`、`print_luts.json`、`minilab/` | **CC BY-SA 4.0** |
| 本产品自建的 6 个 profile（黑白片等） | `rawfile/engine/profiles/`（`kodak_tri_x_400` 等 6 个） | 见 `rawfile/engine/PRODUCT_PROFILES_NOTICE.md` |
| volk（Vulkan 加载器） | `entry/src/main/cpp/engine/third_party/volk/` | **MIT**，© 2018-2026 Arseny Kapoulkine |

许可证全文随应用一起分发在 `entry/src/main/resources/rawfile/engine/Licenses/`，
并且可以在应用的「关于与开源许可」页面里直接打开阅读。

### 关于 spektrafilm 数据（CC BY-SA 4.0）

胶片与相纸 profile、以及由它们编码出的 LUT，作者是 **Andrea Volpato**，
来源 <https://github.com/andreavolpato/spektrafilm>，按 CC BY-SA 4.0 授权。

这些文件**未经修改**地取自上游。它们的衍生品（打印 LUT、冲印机参数表）
同样以 CC BY-SA 4.0 提供。

> 你拍摄和冲洗出来的照片、导出的图片，**不**受 CC BY-SA 约束，完全属于你。
> 分享相同方式只作用于这些 profile / LUT 文件本身。

---

## 3. 引擎源码的修改

引擎共 **57 个源文件**，取自 SpektraLab 的 `engine/src/`。
其中只有 **3 个文件**被改动，共 **4 个补丁（6 处改动）**，全部以 `OHOS-PATCH-NNN`
标注在原处。逐处清单另见 `entry/src/main/cpp/engine/PATCHES.md`（由同步脚本生成）。

| 编号 | 文件 | 改了什么 | 为什么 |
|---|---|---|---|
| `OHOS-PATCH-001` | `src/core/cam16.cpp` | `std::vector<std::jthread>` → `std::vector<std::thread>`，并在作用域末尾显式 `join()` | HarmonyOS 的 libc++ 15 没有 `<stop_token>`，不提供 `std::jthread`。语义等价：原本靠 `jthread` 析构时 join，现在显式 join |
| `OHOS-PATCH-002` | `src/pipeline/engine.cpp` | 缓存降到 1600px 的测光样本，只在源图长边变化时重算 | 上游在 `meter_key` 变化时会把整张原图重新降采样。桌面 GPU 上无所谓，4000×3000 在平板上一次约 300 ms，拖滑杆掉到 2 帧/秒 |
| `OHOS-PATCH-003` | `src/pipeline/engine.cpp` | GPU 自检失败时，错误信息追加 `device_name()` | 上游的 probe 详情只有矩阵残差，远程判断「驱动问题还是这块卡不行」时需要知道显卡型号 |
| `OHOS-PATCH-004` | `src/pipeline/pipeline.cpp` | `spk_highlight_headroom` 在非 Apple 平台退化为直通 | 该内核只有 Metal 版，上游 34 个 `.comp` 里没有对应 Vulkan 实现，且调用处没有前置守卫——关掉「防光晕层」就整张图渲染失败。与同文件 `spk_dir_finish` / `node_xyz_gamut` 的 `#ifdef __APPLE__` 处理方式一致 |

**未修改的部分：**

- `engine/include/` 与上游**逐字节相同**（已逐文件比对）。
- 28 个 spektrafilm profile、打印 LUT、小型冲印机参数表**未修改**。
- 其余 54 个引擎源文件**未修改**。

**未参与编译的部分：** Metal 后端（`gpu/metal_gpu.cpp`、`gpu/metal_impl.cpp`、
`shaders/`）、macOS 平台层（`src/desktop/`、`src/io/`）未纳入本移植的构建。

---

## 4. 平台移植的其他改动（不涉及引擎源码）

| 方面 | SpektraLab（macOS） | HarmonySpektraLab |
|---|---|---|
| 图形后端 | Metal | **Vulkan**（`gpu/vulkan_gpu.cpp` + volk 运行时加载 `libvulkan.so`） |
| 非 Apple 降级 | — | 编译上游的 `pipeline/windows_unported.cpp`（片边、齿孔、日期背印、对比度蒙版、场景宽容度退化为上游自带的显式桩） |
| 对外接口 | C ABI + Swift | 新增 **NAPI 桥**（`cpp/ohos/napi_init.cpp`、`engine_host.cpp`、`photo_session.cpp`、`test_render.cpp`），引擎静态库 `spektralab_engine` 链入 `libspektra.so` |
| 界面 | SwiftUI | 全部重写为 **ArkUI / ArkTS**（`ets/pages/Index.ets`、`ets/components/`） |
| 相机 | AVFoundation | **HarmonyOS CameraKit**（`ets/components/CameraView.ets`） |
| 照片存储 | 文件系统 + 目录 | 应用沙箱 `filesDir/library/`，索引存于 preferences |
| 渲染线程 | 独立线程 | **Worker**（`ets/workers/RenderWorker.ets`） |

**未移植到本版本的功能**（桌面版有、本移植没有）：

- 图库的会话 / 相册 / 评分 / 色标
- Capture One 目录与 session 读取
- Light Table 灯箱
- 半格（half-frame）成对冲洗
- 自动测光与配光（`spk_solve`）的界面入口——引擎里的 `spk_solve` 仍然存在且可用，
  只是本版本界面没有暴露（2026-11-30 移除）
- 场景置位、片边、日期后背、预闪、漏光（引擎参数表里没有这些键）

---

## 5. 源代码

本应用的完整对应源代码（Corresponding Source，GPL-3.0 §1）位于：

> **<https://github.com/WD-0001/harmony-spektralab>**

应用内「关于与开源许可」页面「源代码」一栏显示同一地址，点击可复制。

该仓库包含构建本应用所需的全部源码：ArkTS 界面、NAPI 桥、`CMakeLists.txt`、
引擎源码（`entry/src/main/cpp/engine/`）、构建脚本与全部随包资源。
不包含签名证书、密钥、设备标识等与本作品源代码无关的私有材料。

## 6. 如何构建

见 [`README.md`](README.md)。要点：DevEco Studio / hvigor，`DEVECO_SDK_HOME`
指向 HarmonyOS SDK，`product=default` 出上架包、`product=dev` 出调试包。

---

## 7. 联系

- spektrafilm（上游数据与方法）：<https://github.com/andreavolpato/spektrafilm>
- SpektraLab（引擎与 macOS 应用）：<https://spektralab.app>
- 本移植：daotianyiqi0617@outlook.com
