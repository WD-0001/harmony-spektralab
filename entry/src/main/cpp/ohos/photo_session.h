#ifndef SPK_OHOS_PHOTO_SESSION_H
#define SPK_OHOS_PHOTO_SESSION_H

/**
 * 一张照片的会话。
 *
 * 引擎的模型是"打开一张图 -> 会话持有它 -> 后续只发参数增量"：
 * 换相纸、调放大机这类印相层改动只重印负片，不必重新显影；
 * 换胶片、改曝光这类拍摄层改动才重建负片。这个区分是手机上能用的前提。
 */

#include <cstdint>
#include <string>

#include "test_render.h"

namespace spkohos {

struct PhotoOpenResult {
  uint32_t width = 0;          // 交给引擎的尺寸（已按上限裁过）
  uint32_t height = 0;
  std::string reply_json;      // spk_open 的回复（含 resolved params）
  std::string input_probe;     // 输入采样的 sRGB 值，用于确认解码没有把 RGB 弄反
  double open_ms = 0.0;
};

/**
 * 打开一张照片。
 *
 * @param rgba     sRGB 编码的 8 位像素，RGB 或 RGBA 皆可（通道序由 caller 声明）
 * @param channels 3 或 4
 * @param max_edge 长边上限；超过则按面积降采样（引擎单纹理上限 8192，且内存吃紧）
 */
bool open_photo(const uint8_t* rgba, uint32_t width, uint32_t height, uint32_t channels,
                uint32_t max_edge, const std::string& params_json, PhotoOpenResult& out,
                std::string& err);

/// 发参数增量。reply 是引擎的 `{"invalidated":...,"params":{...}}`。
bool update_params(const std::string& delta_json, std::string& reply, std::string& err);

/// 渲染当前会话的一档。
bool render_photo(const std::string& tier, RenderOutput& out, std::string& err);

/**
 * 自动配光（原版顶栏那颗 Process 按钮）。
 *
 * `target` 取 "exposure" / "filter_pack" / "both"。引擎返回
 * `{"solved_params":{exposure_compensation_ev,c_filter_neutral,m_filter_neutral,
 * y_filter_neutral}, "exposure_ev_by_method":{...}}` —— 它只测不写：
 * 曝光由 `camera.auto_exposure` 每次渲染自己套用，中性滤色包由
 * `settings.neutral_print_filters_from_database` 从相纸数据库取，
 * 所以这里拿到的数字是用来**告诉用户**引擎认多少，不是回灌参数。
 */
bool solve_photo(const std::string& target, std::string& reply, std::string& err);

/**
 * 场景宽容度（RFC-023）：只测不渲染，回一段 JSON。
 *
 * `request_json` 可以给 `highlight_pull_back` / `shadow_pull_back`，不给就用
 * 引擎建议的那一对。回复里 `medium` 是相纸这一端能给多少档、`scene.histogram`
 * 是这一帧的分布 —— 界面就靠这两样画那张小直方图。
 */
bool scene_latitude(const std::string& request_json, std::string& reply, std::string& err);

void close_photo();
bool has_photo();

/**
 * 列出可用的胶片与相纸。
 *
 * 直接从资源的 profile JSON 里读名称，不在客户端维护第二份清单 ——
 * 上游加一个胶片，这里自动就有。
 * 输出：[{"stock":"kodak_portra_400","name":"Kodak Portra 400","stage":"filming"}, ...]
 */
bool list_stocks(std::string& json, std::string& err);

}  // namespace spkohos

#endif  // SPK_OHOS_PHOTO_SESSION_H
