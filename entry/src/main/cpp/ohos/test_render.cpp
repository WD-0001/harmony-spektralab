#include "test_render.h"

#include "colour_convert.h"
#include "engine_host.h"
#include "spektralab/spk_engine.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <mutex>
#include <string>
#include <utility>

namespace spkohos {
namespace {

/// 渲染是重活，且引擎的 session 不是线程安全的：串行化。
std::mutex g_render_lock;

/**
 * sRGB 编码值 -> 线性 ProPhoto RGB。
 *
 * 引擎的输入契约是**线性 ProPhoto RGB 的 float32**，所以测试图必须走同一条
 * 转换，否则颜色会整体偏掉。实现见 colour_convert.h（与导入真实照片共用）。
 */
void put_pixel(std::vector<float>& img, uint32_t w, uint32_t x, uint32_t y, const float rgb[3]) {
  const size_t i = (static_cast<size_t>(y) * w + x) * 3;
  img[i + 0] = rgb[0];
  img[i + 1] = rgb[1];
  img[i + 2] = rgb[2];
}

/**
 * 确定性测试图。
 *
 * 分区（自上而下）：
 *   1. 11 级中性灰阶        —— 看密度曲线的趾部/肩部是否自然
 *   2. 8 个色块             —— 看染料串色与 DIR 耦合剂的方向是否正确
 *   3. 连续渐变             —— 看是否出现色带（量化/精度问题）
 *   4. 黑底白色圆点 + 细线  —— 看光晕（halation）与镜头/扫描锐化
 *   5. 高频棋盘             —— 看颗粒与扫描模糊
 */
void build_test_pattern(uint32_t w, uint32_t h, std::vector<float>& img) {
  img.assign(static_cast<size_t>(w) * h * 3, 0.0f);

  const double patches[8][3] = {
      {1.00, 1.00, 1.00},  // 白
      {0.55, 0.55, 0.55},  // 中灰
      {0.75, 0.12, 0.10},  // 红
      {0.85, 0.55, 0.10},  // 橙（肤色方向）
      {0.15, 0.55, 0.20},  // 绿
      {0.10, 0.35, 0.75},  // 蓝
      {0.10, 0.60, 0.70},  // 青
      {0.02, 0.02, 0.02},  // 近黑
  };

  for (uint32_t y = 0; y < h; ++y) {
    const double fy = static_cast<double>(y) / std::max(1u, h - 1);
    for (uint32_t x = 0; x < w; ++x) {
      const double fx = static_cast<double>(x) / std::max(1u, w - 1);
      double srgb[3];
      if (fy < 0.18) {
        // 1. 灰阶
        const int step = std::min(10, static_cast<int>(fx * 11.0));
        const double v = step / 10.0;
        srgb[0] = srgb[1] = srgb[2] = v;
      } else if (fy < 0.36) {
        // 2. 色块
        const int idx = std::min(7, static_cast<int>(fx * 8.0));
        srgb[0] = patches[idx][0];
        srgb[1] = patches[idx][1];
        srgb[2] = patches[idx][2];
      } else if (fy < 0.58) {
        // 3. 渐变
        srgb[0] = srgb[1] = srgb[2] = fx;
      } else if (fy < 0.80) {
        // 4. 黑底白点 + 细线：光晕与锐化的观察区
        const double cy = (fy - 0.58) / 0.22;
        const double dx = (fx - 0.5) * static_cast<double>(w) / std::max(1.0, h * 0.22);
        const double dist = std::sqrt(dx * dx + (cy - 0.5) * (cy - 0.5) * 1.0);
        double v = dist < 0.18 ? 1.0 : 0.0;
        // 右侧竖条纹：每 3 像素一条，用来观察高频是否被糊掉
        if (fx > 0.78 && fx < 0.96) {
          v = (static_cast<int>(x) % 6 < 3) ? 0.9 : 0.02;
        }
        srgb[0] = srgb[1] = srgb[2] = v;
      } else {
        // 5. 高频棋盘：颗粒与扫描模糊
        const bool on = ((x / 2) + (y / 2)) % 2 == 0;
        const double v = on ? 0.62 : 0.38;
        srgb[0] = srgb[1] = srgb[2] = v;
      }
      float rgb[3];
      srgb_to_linear_prophoto(srgb, rgb);
      put_pixel(img, w, x, y, rgb);
    }
  }
}

}  // namespace

void finalize_result(const spk_result& result, RenderOutput& out) {
  out.width = result.width;
  out.height = result.height;
  out.rgba8.assign(static_cast<size_t>(result.width) * result.height * 4, 255);
  out.histogram.assign(256 * 3, 0);

  // rgba16 -> rgba8。渲染已按 output_color_space 编码，直接量化即可。
  double sum = 0.0;
  uint64_t hi = 0, lo = 0;
  const float inv = 255.0f / 65535.0f;
  for (uint32_t y = 0; y < result.height; ++y) {
    const uint16_t* row = result.rgba16 + static_cast<size_t>(y) * result.row_stride_px * 4;
    uint8_t* dst = out.rgba8.data() + static_cast<size_t>(y) * result.width * 4;
    for (uint32_t x = 0; x < result.width; ++x) {
      for (int c = 0; c < 3; ++c) {
        const uint16_t v = row[x * 4 + c];
        const uint8_t q = static_cast<uint8_t>(std::min(255, std::max(0, static_cast<int>(v * inv + 0.5f))));
        dst[x * 4 + c] = q;
        sum += q;
        ++out.histogram[c * 256 + q];
        if (q >= 254) ++hi;
        if (q <= 1) ++lo;
      }
      dst[x * 4 + 3] = 255;
    }
  }

  // HarmonyOS 的 PixelMap 在“从 ArrayBuffer 建图”这条路径上按 **BGRA_8888**
  // 解释数据（与 `OH_PixelmapNative_CreatePixelmap` 的文档默认一致），即使
  // InitializationOptions 里写的是 RGBA_8888。实测：按 RGBA 交付时红色块会
  // 显示成蓝色、绿色正常 —— 典型的 R/B 互换。所以交付前换一次序，
  // 而不是依赖 PixelMap 不认识的那个字段。
  uint8_t* base = out.rgba8.data();
  const size_t pixel_count = static_cast<size_t>(out.width) * out.height;
  for (size_t i = 0; i < pixel_count; ++i) {
    std::swap(base[i * 4 + 0], base[i * 4 + 2]);
  }

  const double samples = std::max<double>(1.0, static_cast<double>(result.width) * result.height * 3.0);
  char stats[256];
  std::snprintf(stats, sizeof stats,
                "{\"mean\":%.2f,\"clip_high\":%.3f,\"clip_low\":%.3f,\"px\":%u}",
                sum / samples, static_cast<double>(hi) / samples, static_cast<double>(lo) / samples,
                result.width * result.height);
  out.stats_json = stats;
}

bool render_test(uint32_t width, uint32_t height, const std::string& tier,
                 const std::string& film, const std::string& print,
                 RenderOutput& out, std::string& err) {
  spk_engine* engine = engine_handle();
  if (engine == nullptr) {
    err = "引擎尚未创建";
    return false;
  }
  if (width < 16 || height < 16) {
    err = "测试图尺寸太小";
    return false;
  }
  std::lock_guard<std::mutex> guard(g_render_lock);
  const auto t_wall = std::chrono::steady_clock::now();

  std::vector<float> pixels;
  build_test_pattern(width, height, pixels);

  // 直接渲染到 sRGB：省掉一次额外的色彩转换，也让预览所见即所得。
  // 导出时会改成按目标色彩空间渲染，这里只为"看得对"。
  std::string params = "{\"output_color_space\":\"sRGB\"";
  if (!film.empty()) params += ",\"film_stock\":\"" + film + "\"";
  if (!print.empty()) params += ",\"print_stock\":\"" + print + "\"";
  params += "}";

  spk_image image{};
  image.data = pixels.data();
  image.width = width;
  image.height = height;
  image.channels = 3;

  char* open_json = nullptr;
  spk_session* session = spk_open(engine, &image, params.c_str(), &open_json);
  if (open_json != nullptr) spk_string_free(open_json);
  if (session == nullptr) {
    err = std::string("spk_open 失败: ") + spk_last_error(engine);
    return false;
  }

  spk_result result{};
  const spk_status status = spk_render(session, tier.c_str(), &result);
  if (status != SPK_OK) {
    err = std::string("spk_render 失败: ") + spk_last_error(engine);
    spk_session_release(session);
    return false;
  }

  out.width = result.width;
  out.height = result.height;
  out.elapsed_ms = result.elapsed_ms;
  out.reprint = result.reprint != 0;
  finalize_result(result, out);

  spk_result_free(&result);
  spk_session_release(session);
  out.wall_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t_wall).count();
  return true;
}

}  // namespace spkohos
