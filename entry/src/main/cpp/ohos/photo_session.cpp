#include "photo_session.h"

#include "colour_convert.h"
#include "engine_host.h"
#include "spektralab/spk_engine.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <string>
#include <vector>

namespace spkohos {
namespace {

std::mutex g_lock;
spk_session* g_session = nullptr;
uint32_t g_src_w = 0, g_src_h = 0;
/**
 * 上一次 set_params 让哪一层失效了。
 *
 * 引擎把这件事说得很清楚：`spk_render` 是"强制重跑显影"的路径，即使负片还在
 * 也会丢掉重算；只有 `spk_reprint` 才复用负片、只重印相纸。所以改印相曝光、
 * 滤色片这类印相层参数时必须走 reprint，否则白白多花一倍时间。
 */
bool g_print_only = false;

/** sRGB 8 位 -> 线性值的查表：每像素省下三次 pow()。 */
struct DecodeLut {
  double v[256];
  DecodeLut() {
    for (int i = 0; i < 256; ++i) v[i] = srgb_decode(i / 255.0);
  }
};

const DecodeLut& decode_lut() {
  static const DecodeLut lut;
  return lut;
}

/** 双线性降采样（面积无关，够用且快）。返回新尺寸。 */
void downscale_rgb(const uint8_t* src, uint32_t sw, uint32_t sh, uint32_t channels,
                   uint32_t max_edge, std::vector<uint8_t>& scaled, uint32_t& out_w,
                   uint32_t& out_h) {
  const uint32_t long_edge = std::max(sw, sh);
  if (max_edge == 0 || long_edge <= max_edge) {
    out_w = sw;
    out_h = sh;
    scaled.assign(src, src + static_cast<size_t>(sw) * sh * channels);
    return;
  }
  const double s = static_cast<double>(max_edge) / long_edge;
  out_w = std::max(16u, static_cast<uint32_t>(sw * s + 0.5));
  out_h = std::max(16u, static_cast<uint32_t>(sh * s + 0.5));
  scaled.assign(static_cast<size_t>(out_w) * out_h * channels, 0);
  for (uint32_t y = 0; y < out_h; ++y) {
    const double fy = (y + 0.5) * sh / out_h - 0.5;
    const int y0 = std::max(0, std::min<int>(static_cast<int>(sh) - 1, static_cast<int>(std::floor(fy))));
    const int y1 = std::min<int>(static_cast<int>(sh) - 1, y0 + 1);
    const double wy = std::max(0.0, std::min(1.0, fy - y0));
    for (uint32_t x = 0; x < out_w; ++x) {
      const double fx = (x + 0.5) * sw / out_w - 0.5;
      const int x0 = std::max(0, std::min<int>(static_cast<int>(sw) - 1, static_cast<int>(std::floor(fx))));
      const int x1 = std::min<int>(static_cast<int>(sw) - 1, x0 + 1);
      const double wx = std::max(0.0, std::min(1.0, fx - x0));
      for (uint32_t c = 0; c < channels; ++c) {
        const double a = src[(static_cast<size_t>(y0) * sw + x0) * channels + c];
        const double b = src[(static_cast<size_t>(y0) * sw + x1) * channels + c];
        const double cc = src[(static_cast<size_t>(y1) * sw + x0) * channels + c];
        const double d = src[(static_cast<size_t>(y1) * sw + x1) * channels + c];
        const double top = a + (b - a) * wx;
        const double bot = cc + (d - cc) * wx;
        scaled[(static_cast<size_t>(y) * out_w + x) * channels + c] =
            static_cast<uint8_t>(std::min(255.0, std::max(0.0, top + (bot - top) * wy)) + 0.5);
      }
    }
  }
}

/** 8 位 sRGB -> 线性 ProPhoto float32。 */
void to_linear_prophoto(const std::vector<uint8_t>& src, uint32_t w, uint32_t h, uint32_t channels,
                        std::vector<float>& out) {
  const DecodeLut& lut = decode_lut();
  out.assign(static_cast<size_t>(w) * h * 3, 0.0f);
  for (size_t i = 0, n = static_cast<size_t>(w) * h; i < n; ++i) {
    const double r = lut.v[src[i * channels + 0]];
    const double g = lut.v[src[i * channels + 1]];
    const double b = lut.v[src[i * channels + 2]];
    // 直接用矩阵，跳过 srgb_to_linear_prophoto 里的重复解码
    const double X = 0.4124564 * r + 0.3575761 * g + 0.1804375 * b;
    const double Y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b;
    const double Z = 0.0193339 * r + 0.1191920 * g + 0.9503041 * b;
    const double Xd = 1.0478112 * X + 0.0228866 * Y - 0.0501270 * Z;
    const double Yd = 0.0295424 * X + 0.9904844 * Y - 0.0170491 * Z;
    const double Zd = -0.0092345 * X + 0.0150436 * Y + 0.7521316 * Z;
    out[i * 3 + 0] = static_cast<float>(1.3459433 * Xd - 0.2556075 * Yd - 0.0511118 * Zd);
    out[i * 3 + 1] = static_cast<float>(-0.5445989 * Xd + 1.5081673 * Yd + 0.0205351 * Zd);
    out[i * 3 + 2] = static_cast<float>(1.2118128 * Zd);
  }
}

/** 在 9 个位置采样输入，转回 sRGB 打印，用来确认解码没把通道弄反。 */
std::string probe_input(const std::vector<float>& img, uint32_t w, uint32_t h) {
  std::string json = "[";
  int n = 0;
  for (int gy = 1; gy <= 3; ++gy) {
    for (int gx = 1; gx <= 3; ++gx) {
      const uint32_t x = static_cast<uint32_t>(w * gx / 4.0);
      const uint32_t y = static_cast<uint32_t>(h * gy / 4.0);
      const float* p = &img[(static_cast<size_t>(y) * w + x) * 3];
      double srgb[3];
      linear_prophoto_to_srgb(p, srgb);
      char one[48];
      std::snprintf(one, sizeof one, "%s[%d,%d,%d]", n == 0 ? "" : ",",
                    static_cast<int>(std::min(255.0, std::max(0.0, srgb[0] * 255.0 + 0.5))),
                    static_cast<int>(std::min(255.0, std::max(0.0, srgb[1] * 255.0 + 0.5))),
                    static_cast<int>(std::min(255.0, std::max(0.0, srgb[2] * 255.0 + 0.5))));
      json += one;
      ++n;
    }
  }
  json += "]";
  return json;
}

std::string json_string(const std::string& s) {
  std::string out = "\"";
  for (char c : s) {
    if (c == '"' || c == '\\') out += '\\';
    if (c == '\n') { out += "\\n"; continue; }
    out += c;
  }
  out += '"';
  return out;
}

/** 从 profile JSON 的头部取出一个字符串字段（info 块在前 4 KB 内）。 */
std::string head_field(const std::string& text, const char* key) {
  const std::string needle = std::string("\"") + key + "\":";
  size_t p = text.find(needle);
  if (p == std::string::npos) return {};
  p = text.find('"', p + needle.size());
  if (p == std::string::npos) return {};
  const size_t e = text.find('"', p + 1);
  if (e == std::string::npos) return {};
  return text.substr(p + 1, e - p - 1);
}

}  // namespace

bool has_photo() {
  std::lock_guard<std::mutex> guard(g_lock);
  return g_session != nullptr;
}

bool open_photo(const uint8_t* rgba, uint32_t width, uint32_t height, uint32_t channels,
                uint32_t max_edge, const std::string& params_json, PhotoOpenResult& out,
                std::string& err) {
  if (rgba == nullptr || width < 8 || height < 8) {
    err = "照片数据为空或尺寸过小";
    return false;
  }
  if (channels != 3 && channels != 4) {
    err = "只支持 3 或 4 通道的输入";
    return false;
  }
  spk_engine* engine = engine_handle();
  if (engine == nullptr) {
    err = "引擎尚未创建";
    return false;
  }

  std::lock_guard<std::mutex> guard(g_lock);
  if (g_session != nullptr) {
    spk_session_release(g_session);
    g_session = nullptr;
  }

  const auto t0 = std::chrono::steady_clock::now();
  std::vector<uint8_t> scaled;
  uint32_t w = 0, h = 0;
  downscale_rgb(rgba, width, height, channels, max_edge, scaled, w, h);

  std::vector<float> linear;
  to_linear_prophoto(scaled, w, h, channels, linear);
  out.input_probe = probe_input(linear, w, h);

  spk_image image{};
  image.data = linear.data();
  image.width = w;
  image.height = h;
  image.channels = 3;

  char* reply = nullptr;
  g_session = spk_open(engine, &image, params_json.c_str(), &reply);
  if (g_session == nullptr) {
    err = std::string("打开照片失败: ") + spk_last_error(engine);
    if (reply != nullptr) spk_string_free(reply);
    return false;
  }
  out.width = w;
  out.height = h;
  out.reply_json = reply != nullptr ? std::string(reply) : std::string("{}");
  if (reply != nullptr) spk_string_free(reply);
  g_src_w = w;
  g_src_h = h;
  g_print_only = false;
  out.open_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
  return true;
}

bool update_params(const std::string& delta_json, std::string& reply, std::string& err) {
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_session == nullptr) {
    err = "没有已打开的照片";
    return false;
  }
  char* out = nullptr;
  const spk_status status = spk_set_params(g_session, delta_json.c_str(), &out);
  if (status != SPK_OK) {
    err = std::string("设置参数失败: ") + spk_last_error(engine_handle());
    if (out != nullptr) spk_string_free(out);
    return false;
  }
  reply = out != nullptr ? std::string(out) : std::string("{}");
  if (out != nullptr) spk_string_free(out);
  // 引擎的回复形如 {"invalidated": "shoot"|"print", ...}，空格与否不该影响判断，
  // 所以先定位键，再在它后面的一段里找值。
  // 改预览长边会让 live 档的负片作废（它记录着自己是在哪个分辨率显影的）。
  // 这种情况必须重新显影——用 reprint 会把 480 算出来的负片放大成 900，
  // 看着"很快"，其实是糊的。
  if (delta_json.find("preview_long_edge") != std::string::npos) {
    g_print_only = false;
    return true;
  }

  g_print_only = false;
  const size_t key = reply.find("\"invalidated\"");
  if (key != std::string::npos) {
    const std::string tail = reply.substr(key, 48);
    const size_t shoot_at = tail.find("shoot");
    const size_t print_at = tail.find("print");
    g_print_only = print_at != std::string::npos &&
                   (shoot_at == std::string::npos || print_at < shoot_at);
  }
  return true;
}

bool scene_latitude(const std::string& request_json, std::string& reply, std::string& err) {
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_session == nullptr) {
    err = "没有已打开的照片";
    return false;
  }
  char* out = nullptr;
  // 空串要传 nullptr，不能传 "" —— 引擎是按"给没给这个键"判的，
  // 空字符串会被当成一段非法的 JSON 去解析。
  const spk_status status = spk_scene_latitude(
      g_session, request_json.empty() ? nullptr : request_json.c_str(), &out);
  if (status != SPK_OK) {
    err = std::string("宽容度分析失败: ") + spk_last_error(engine_handle());
    if (out != nullptr) spk_string_free(out);
    return false;
  }
  reply = out != nullptr ? std::string(out) : std::string("{}");
  if (out != nullptr) spk_string_free(out);
  return true;
}

bool solve_photo(const std::string& target, std::string& reply, std::string& err) {
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_session == nullptr) {
    err = "没有已打开的照片";
    return false;
  }
  char* out = nullptr;
  const std::string want = target.empty() ? std::string("both") : target;
  const spk_status status = spk_solve(g_session, want.c_str(), &out);
  if (status != SPK_OK) {
    err = std::string("配光失败: ") + spk_last_error(engine_handle());
    if (out != nullptr) spk_string_free(out);
    return false;
  }
  reply = out != nullptr ? std::string(out) : std::string("{}");
  if (out != nullptr) spk_string_free(out);
  return true;
}

bool render_photo(const std::string& tier, RenderOutput& out, std::string& err) {
  spk_engine* engine = engine_handle();
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_session == nullptr || engine == nullptr) {
    err = "没有已打开的照片";
    return false;
  }
  const auto t0 = std::chrono::steady_clock::now();
  spk_result result{};
  // 印相层改动 -> 只重印（复用负片）；否则重新显影。
  const spk_status status = g_print_only ? spk_reprint(g_session, tier.c_str(), &result)
                                         : spk_render(g_session, tier.c_str(), &result);
  if (status != SPK_OK) {
    err = std::string("渲染失败: ") + spk_last_error(engine);
    return false;
  }
  out.elapsed_ms = result.elapsed_ms;
  out.reprint = result.reprint != 0;
  out.print_only = g_print_only;
  out.has_ae_ev = false;
  out.ae_ev = 0.0;
  // 测光表这一帧给的补偿。引擎只在进度 JSON 里报（`auto_exposure_ev`），
  // `spk_result` 本身没有这个字段，所以渲染完再问一次进度接口。
  // 表关着时它是 null —— 那就保持 has_ae_ev=false，界面不画提示行。
  if (result.progress_id[0] != '\0') {
    char* progress_json = nullptr;
    if (spk_progress(g_session, result.progress_id, &progress_json) == SPK_OK && progress_json != nullptr) {
      const std::string doc(progress_json);
      spk_string_free(progress_json);
      const std::string key = "\"auto_exposure_ev\":";
      const size_t at = doc.find(key);
      if (at != std::string::npos) {
        size_t p = at + key.size();
        while (p < doc.size() && (doc[p] == ' ' || doc[p] == '\t')) p++;
        if (p < doc.size() && doc[p] != 'n') {   // 'n' = null
          const char* begin = doc.c_str() + p;
          char* end = nullptr;
          const double ev = std::strtod(begin, &end);
          if (end != begin) {
            out.has_ae_ev = true;
            out.ae_ev = ev;
          }
        }
      }
    }
  }
  finalize_result(result, out);
  spk_result_free(&result);
  out.wall_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
  return true;
}

void close_photo() {
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_session != nullptr) {
    spk_session_release(g_session);
    g_session = nullptr;
  }
  g_src_w = g_src_h = 0;
}

bool list_stocks(std::string& json, std::string& err) {
  static std::string cached;
  static std::mutex cache_lock;
  std::lock_guard<std::mutex> guard(cache_lock);
  if (!cached.empty()) {
    json = cached;
    return true;
  }

  const std::string dir = resources_dir();
  if (dir.empty()) {
    err = "引擎尚未创建";
    return false;
  }
  const std::filesystem::path profiles = std::filesystem::path(dir) / "profiles";
  std::error_code ec;
  if (!std::filesystem::is_directory(profiles, ec)) {
    err = "找不到 profile 目录: " + profiles.string();
    return false;
  }

  struct Entry {
    std::string stock, name, stage, type, channel_model, target_print, derived_from;
  };
  std::vector<Entry> entries;
  for (const auto& item : std::filesystem::directory_iterator(profiles, ec)) {
    if (!item.is_regular_file() || item.path().extension() != ".json") continue;
    std::ifstream in(item.path(), std::ios::binary);
    if (!in) continue;
    std::string head(4096, '\0');
    in.read(&head[0], static_cast<std::streamsize>(head.size()));
    head.resize(static_cast<size_t>(in.gcount()));
    Entry e;
    e.stock = head_field(head, "stock");
    e.name = head_field(head, "name");
    e.stage = head_field(head, "stage");
    e.type = head_field(head, "type");
    // 黑白片 / 彩色片必须配对同类型相纸，UI 靠这两个字段判断并自动纠正
    e.channel_model = head_field(head, "channel_model");
    e.target_print = head_field(head, "target_print");
    e.derived_from = head_field(head, "derived_from");
    // 继承型 profile 的 info 里不写 stock（CineStill 800T 就是），用文件名兜底：
    // 其余 profile 的文件名和 stock id 完全一致，可以这么推。
    if (e.stock.empty()) {
      e.stock = item.path().stem().string();
    }
    entries.push_back(std::move(e));
  }

  // 补齐继承型 profile。
  //
  // CineStill 800T 的 info 只有 name / use / antihalation 三项 —— 它是
  // Vision3 500T 去掉 rem-jet 的版本，stage 和 type 都靠 `derived_from`
  // 继承。原先这里「stage 为空就 continue」，于是它在 UI 里整款消失，
  // 跟 Windows 版一比就少了一行。
  std::map<std::string, size_t> by_stock;
  for (size_t i = 0; i < entries.size(); ++i) {
    by_stock[entries[i].stock] = i;
  }
  for (auto& e : entries) {
    if (e.derived_from.empty()) continue;
    const auto it = by_stock.find(e.derived_from);
    if (it == by_stock.end()) continue;
    const Entry& base = entries[it->second];
    if (e.stage.empty()) e.stage = base.stage;
    if (e.type.empty()) e.type = base.type;
    if (e.channel_model.empty()) e.channel_model = base.channel_model;
    if (e.target_print.empty()) e.target_print = base.target_print;
  }

  std::vector<Entry> kept;
  for (auto& e : entries) {
    if (e.channel_model.empty()) e.channel_model = "color";
    if (e.stock.empty() || e.name.empty() || e.stage.empty()) continue;
    kept.push_back(std::move(e));
  }
  entries = std::move(kept);
  // 胶片在前、相纸在后，各自按名称排序：UI 里就是两个下拉
  std::sort(entries.begin(), entries.end(), [](const Entry& a, const Entry& b) {
    if (a.stage != b.stage) return a.stage == "filming";
    return a.name < b.name;
  });

  std::string out = "[";
  for (size_t i = 0; i < entries.size(); ++i) {
    if (i != 0) out += ',';
    out += "{\"stock\":" + json_string(entries[i].stock) + ",\"name\":" + json_string(entries[i].name) +
           ",\"stage\":" + json_string(entries[i].stage) + ",\"type\":" + json_string(entries[i].type) +
           ",\"channelModel\":" + json_string(entries[i].channel_model) +
           ",\"targetPrint\":" + json_string(entries[i].target_print) + "}";
  }
  out += "]";
  cached = out;
  json = out;
  return true;
}

}  // namespace spkohos
