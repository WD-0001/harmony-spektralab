# 本目录相对上游源码的改动

引擎源码来自 **SpektraLab v2.3.2**（2026-11-10），GPL-3.0-or-later，
上游作者 Andrea Volpato（源自 spektrafilm）。

本目录 = 上游原始源码 + 下列补丁。GPL-3.0 §5(a) 要求分发时说明改动，本文件即该说明。
补丁由 `tools/apply_patches.py` 在每次 `tools/sync_engine.sh` 后自动重放；
本目录由同步脚本生成，**请勿手工修改**（下一次同步会覆盖）。

| 编号 | 文件 | 改动 |
| --- | --- | --- |
| OHOS-PATCH-001 | `src/core/cam16.cpp` | `std::jthread` 换成 `std::thread` + 显式 `join` |
| OHOS-PATCH-002 | `src/pipeline/engine.cpp` | `Meter` 结构新增 `source` / `source_edge` 缓存字段 |
| OHOS-PATCH-002 | `src/pipeline/engine.cpp` | `meter_frame` 命中缓存时跳过全图降采样（结果与上游逐像素一致） |
| OHOS-PATCH-003 | `src/pipeline/engine.cpp` | 启动自检失败时把显卡型号写进错误信息（仅诊断，不影响渲染） |
| OHOS-PATCH-004 | `src/pipeline/pipeline.cpp` | Vulkan 后端跳过未移植的 `spk_highlight_headroom`（直通，见下） |
| OHOS-PATCH-004 | `src/pipeline/pipeline.cpp` | 补上 004 那段 `#ifdef` 的 `#endif` |

共 6 处。001–003 为平台移植所需，**不改变任何渲染结果**；
004 改变一处渲染结果，且是有意为之，说明如下：

- **001** 只换线程类型，join 时机与 `jthread` 析构时等价；
- **002** 只缓存「原图 → 测光样本」这一步的降采样，源图不变时复用同一张图；
  命中的缓存与重新计算得到的是同一批像素，测光读数不变。
- **003** 只在启动自检失败时多拼一个显卡型号进错误信息，成功路径不经过，
  渲染过程完全不受影响。
- **004** 在 Vulkan 后端跳过 `spk_highlight_headroom`。该内核只有 Metal
  版本，上游未提供对应着色器源码，无法移植。受影响的只有「防光晕层」
  关闭（`back_reflection`）的情形：高光余量提升不做，光晕与胶片肩部
  直接使用录到的帧。这比上游行为少了高光处的辉光，**与上游不同，
  在此明示**；不这样做则该情形整张图渲染失败（上游在本节点缺少守卫）。

临时调试用的日志打点（`SPK_PHASE_LOG` / `SPK_STAGE_LOG`）已全部移除，本节记录的状态即为当前实际状态。
