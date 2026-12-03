#ifndef SPK_OHOS_TEST_RENDER_H
#define SPK_OHOS_TEST_RENDER_H

/**
 * P1 验证用的最小渲染通路。
 *
 * 目的不是做功能，而是回答三个问题：
 *   1. 引擎能不能在真机上真正跑完一条渲染管线（34 个内核全部执行）；
 *   2. 结果在视觉上是不是"胶片该有的样子"；
 *   3. 三档 tier 各自的耗时与内存代价是多少。
 *
 * 测试图是程序生成的确定性图案（灰阶 + 色块 + 高光点 + 细节线），
 * 每次渲染结果应当完全一致，因此也是后续回归比对的基准。
 */

#include <cstdint>
#include <string>
#include <vector>

#include "spektralab/spk_engine.h"

namespace spkohos {

struct RenderOutput {
  uint32_t width = 0;
  uint32_t height = 0;
  std::vector<uint8_t> rgba8;      // 展示用：sRGB 编码、**BGRA_8888** 字节序（PixelMap 的缓冲区约定）
  double elapsed_ms = 0.0;         // 引擎自己报的渲染耗时
  double wall_ms = 0.0;            // 含 open + render 的墙钟耗时
  bool reprint = false;            // 是否复用了已算好的负片
  bool print_only = false;         // 本次改动是否只动印相层
  /// 测光表这一次给的曝光补偿（EV）。只有 `auto_exposure` 开着、引擎在这一次
  /// 渲染里真的跑了自动曝光节点时才有值 —— 关表时为 false，界面据此不画提示行。
  bool has_ae_ev = false;
  double ae_ev = 0.0;
  std::string stats_json;          // 均值、高光/暗部裁切比例、校验和
  /// 直方图：256 个 bin × 3 通道（R、G、B 依次排列）。
  /// 在已经把每个像素过一遍的那次循环里顺手统计，不额外走一遍内存。
  std::vector<uint32_t> histogram;
};

/**
 * 把引擎的 16 位结果转成可直接上屏的 BGRA8，并算出统计值。
 *
 * 两个调用方（测试图渲染、真实照片渲染）共用这一条转换，避免 BGRA 的
 * 约定在两处各写一遍而慢慢走样。
 */
void finalize_result(const spk_result& result, RenderOutput& out);

/**
 * 跑一次测试渲染。
 *
 * @param width/height 测试图尺寸（引擎会把长边压到 tier 的上限）
 * @param tier         "live" | "preview" | "full"
 * @param film/print   胶片与相纸 stock 名（留空用默认 Portra 400 + Endura）
 */
bool render_test(uint32_t width, uint32_t height, const std::string& tier,
                 const std::string& film, const std::string& print,
                 RenderOutput& out, std::string& err);

}  // namespace spkohos

#endif  // SPK_OHOS_TEST_RENDER_H
