/**
 * NAPI 桥：ArkTS <-> SpektraLab 引擎。
 *
 * 只做参数搬运与错误转换，不含任何算法。引擎的世界是 C ABI + JSON 字符串，
 * ArkTS 的世界是 string/number，这一层就是两者之间的翻译。
 *
 * 命名约定：模块名 "spektra"，ArkTS 侧 `import spk from 'libspektra.so'`。
 */

#include <napi/native_api.h>

#include <hilog/log.h>

#include <chrono>
#include <cstring>
#include <string>

#include "engine_host.h"
#include "grading.h"

#include <vector>
#include "photo_session.h"
#include "test_render.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x3200
#define LOG_TAG "Spektra"

namespace {

/** 从 ArkTS 取一个 utf8 字符串参数。 */
bool get_string(napi_env env, napi_value value, std::string& out) {
  size_t length = 0;
  if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) return false;
  out.resize(length);
  size_t written = 0;
  if (napi_get_value_string_utf8(env, value, out.data(), length + 1, &written) != napi_ok) {
    return false;
  }
  out.resize(written);
  return true;
}

napi_value make_string(napi_env env, const std::string& text) {
  napi_value result = nullptr;
  napi_create_string_utf8(env, text.c_str(), text.size(), &result);
  return result;
}

void throw_error(napi_env env, const std::string& message) {
  napi_throw_error(env, nullptr, message.empty() ? "未知错误" : message.c_str());
}

/** spk_build_info()：引擎的编译期标识。 */
napi_value BuildInfo(napi_env env, napi_callback_info) {
  return make_string(env, spkohos::build_info());
}

/**
 * prepareResources(resMgr, dstDir) -> 本次写入的文件数
 *
 * 把 HAP 里 rawfile/engine 整棵树解压到应用沙箱。首启约 24 MB，之后按大小跳过。
 */
napi_value PrepareResources(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = {nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 2) {
    throw_error(env, "prepareResources 需要 (resourceManager, dstDir) 两个参数");
    return nullptr;
  }

  std::string dst_dir;
  if (!get_string(env, argv[1], dst_dir)) {
    throw_error(env, "dstDir 不是合法字符串");
    return nullptr;
  }

  int count = 0;
  std::string err;
  if (!spkohos::extract_resources(env, argv[0], "engine", dst_dir, &count, err)) {
    OH_LOG_ERROR(LOG_APP, "prepareResources failed: %{public}s", err.c_str());
    throw_error(env, err);
    return nullptr;
  }
  OH_LOG_INFO(LOG_APP, "prepareResources: %{public}d files -> %{public}s", count, dst_dir.c_str());

  napi_value result = nullptr;
  napi_create_int32(env, count, &result);
  return result;
}

/**
 * createEngine(resourcesDir) -> capabilities JSON
 *
 * 这一步会真正创建 Vulkan 设备、跑数学探针、加载 SPIR-V、收缩光谱表。
 * 失败时抛出引擎自己的错误文本（就是 spk_last_error），便于直接在界面上显示。
 */
napi_value CreateEngine(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 1) {
    throw_error(env, "createEngine 需要 resourcesDir");
    return nullptr;
  }
  std::string res_dir;
  if (!get_string(env, argv[0], res_dir)) {
    throw_error(env, "resourcesDir 不是合法字符串");
    return nullptr;
  }

  std::string capabilities;
  std::string err;
  if (!spkohos::create_engine(res_dir, capabilities, err)) {
    OH_LOG_ERROR(LOG_APP, "createEngine failed: %{public}s", err.c_str());
    throw_error(env, err);
    return nullptr;
  }
  OH_LOG_INFO(LOG_APP, "createEngine ok");
  return make_string(env, capabilities);
}

napi_value MemoryReport(napi_env env, napi_callback_info) {
  return make_string(env, spkohos::memory_report());
}

napi_value Capabilities(napi_env env, napi_callback_info) {
  return make_string(env, spkohos::capabilities());
}napi_value LastError(napi_env env, napi_callback_info) {
  return make_string(env, spkohos::last_error());
}

napi_value DestroyEngine(napi_env env, napi_callback_info) {
  spkohos::destroy_engine();
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

/**
 * 把一次渲染结果封成 ArkTS 对象。`renderTest` 与 `renderPhoto` 共用。
 * `data` 是 BGRA8 的 ArrayBuffer，可直接交给 image.createPixelMap。
 */
napi_value make_render_object(napi_env env, const spkohos::RenderOutput& out, double total_ms) {
  napi_value object = nullptr;
  napi_create_object(env, &object);
  napi_value v = nullptr;
  napi_create_uint32(env, out.width, &v);
  napi_set_named_property(env, object, "width", v);
  napi_create_uint32(env, out.height, &v);
  napi_set_named_property(env, object, "height", v);
  napi_create_double(env, out.elapsed_ms, &v);
  napi_set_named_property(env, object, "elapsedMs", v);
  napi_create_double(env, out.wall_ms, &v);
  napi_set_named_property(env, object, "wallMs", v);
  napi_create_double(env, total_ms, &v);
  napi_set_named_property(env, object, "totalMs", v);
  napi_create_int32(env, out.reprint ? 1 : 0, &v);
  napi_set_named_property(env, object, "reprint", v);
  napi_create_int32(env, out.print_only ? 1 : 0, &v);
  napi_set_named_property(env, object, "printOnly", v);
  // 测光表给的补偿（EV）。`hasAutoExposureEv` 为 0 时 `autoExposureEv` 无意义，
  // 界面据此决定画不画「自动补偿 …」那行提示。
  napi_create_int32(env, out.has_ae_ev ? 1 : 0, &v);
  napi_set_named_property(env, object, "hasAutoExposureEv", v);
  napi_create_double(env, out.ae_ev, &v);
  napi_set_named_property(env, object, "autoExposureEv", v);
  napi_set_named_property(env, object, "stats", make_string(env, out.stats_json));

  void* buffer = nullptr;
  napi_value array_buffer = nullptr;
  napi_create_arraybuffer(env, out.rgba8.size(), &buffer, &array_buffer);
  if (buffer != nullptr && !out.rgba8.empty()) {
    std::memcpy(buffer, out.rgba8.data(), out.rgba8.size());
  }
  napi_set_named_property(env, object, "data", array_buffer);

  // 直方图：768 个 uint32（R/G/B 各 256 个 bin），交给 ArkTS 画图
  void* hist_buffer = nullptr;
  napi_value hist_array = nullptr;
  napi_create_arraybuffer(env, out.histogram.size() * sizeof(uint32_t), &hist_buffer, &hist_array);
  if (hist_buffer != nullptr && !out.histogram.empty()) {
    std::memcpy(hist_buffer, out.histogram.data(), out.histogram.size() * sizeof(uint32_t));
  }
  napi_set_named_property(env, object, "histogram", hist_array);
  return object;
}

/**
 * renderTest(width, height, tier, film, print) -> {width, height, data, ...}
 *
 * `data` 是一份 RGBA8 的 ArrayBuffer，可直接交给 image.createPixelMap 显示。
 * 这里刻意做成"一次性"接口：P1 只为验证正确性与耗时，正式管线会有会话与
 * 增量参数（spk_set_params / spk_reprint）那一套。
 */
napi_value RenderTest(napi_env env, napi_callback_info info) {
  size_t argc = 5;
  napi_value argv[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 3) {
    throw_error(env, "renderTest 需要 (width, height, tier, [film], [print])");
    return nullptr;
  }

  int32_t width = 0, height = 0;
  napi_get_value_int32(env, argv[0], &width);
  napi_get_value_int32(env, argv[1], &height);
  std::string tier, film, print;
  if (!get_string(env, argv[2], tier)) tier = "live";
  if (argc > 3) get_string(env, argv[3], film);
  if (argc > 4) get_string(env, argv[4], print);

  spkohos::RenderOutput out;
  std::string err;
  const auto started = std::chrono::steady_clock::now();
  if (!spkohos::render_test(static_cast<uint32_t>(width), static_cast<uint32_t>(height), tier, film,
                            print, out, err)) {
    OH_LOG_ERROR(LOG_APP, "renderTest failed: %{public}s", err.c_str());
    throw_error(env, err);
    return nullptr;
  }
  const double total_ms = std::chrono::duration<double, std::milli>(
                              std::chrono::steady_clock::now() - started).count();
  OH_LOG_INFO(LOG_APP, "renderTest %{public}s %{public}ux%{public}u in %.1f ms", tier.c_str(),
              out.width, out.height, total_ms);
  return make_render_object(env, out, total_ms);
}

/**
 * openPhoto(buffer, width, height, channels, maxEdge, paramsJson) -> 会话信息
 *
 * buffer 是 sRGB 编码的 8 位像素（ArkTS 侧从 PixelMap 读出来的）。原生侧负责
 * 降采样、sRGB -> 线性 ProPhoto、以及调用 spk_open。
 */
napi_value OpenPhoto(napi_env env, napi_callback_info info) {
  size_t argc = 6;
  napi_value argv[6] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 6) {
    throw_error(env, "openPhoto 需要 (buffer, width, height, channels, maxEdge, paramsJson)");
    return nullptr;
  }
  void* data = nullptr;
  size_t length = 0;
  if (napi_get_arraybuffer_info(env, argv[0], &data, &length) != napi_ok || data == nullptr) {
    throw_error(env, "openPhoto: 第一个参数必须是 ArrayBuffer");
    return nullptr;
  }
  int32_t width = 0, height = 0, channels = 4, max_edge = 4096;
  napi_get_value_int32(env, argv[1], &width);
  napi_get_value_int32(env, argv[2], &height);
  napi_get_value_int32(env, argv[3], &channels);
  napi_get_value_int32(env, argv[4], &max_edge);
  std::string params;
  get_string(env, argv[5], params);

  const size_t expect = static_cast<size_t>(width) * height * channels;
  if (length < expect) {
    throw_error(env, "openPhoto: 缓冲区小于 width*height*channels");
    return nullptr;
  }

  spkohos::PhotoOpenResult out;
  std::string err;
  if (!spkohos::open_photo(static_cast<const uint8_t*>(data), static_cast<uint32_t>(width),
                           static_cast<uint32_t>(height), static_cast<uint32_t>(channels),
                           static_cast<uint32_t>(max_edge), params, out, err)) {
    OH_LOG_ERROR(LOG_APP, "openPhoto failed: %{public}s", err.c_str());
    throw_error(env, err);
    return nullptr;
  }
  OH_LOG_INFO(LOG_APP, "openPhoto %{public}ux%{public}u in %.1f ms", out.width, out.height,
              out.open_ms);

  napi_value object = nullptr;
  napi_create_object(env, &object);
  napi_value v = nullptr;
  napi_create_uint32(env, out.width, &v);
  napi_set_named_property(env, object, "width", v);
  napi_create_uint32(env, out.height, &v);
  napi_set_named_property(env, object, "height", v);
  napi_create_double(env, out.open_ms, &v);
  napi_set_named_property(env, object, "openMs", v);
  napi_set_named_property(env, object, "inputProbe", make_string(env, out.input_probe));
  napi_set_named_property(env, object, "reply", make_string(env, out.reply_json));
  return object;
}


/**
 * applyGrading(buffer, width, height, params) -> undefined
 *
 * 在已渲染的 BGRA8 缓冲上就地做 Layer 2 调色。params 是 8 个数字：
 * 曝光/对比度/亮度/饱和/高光/阴影/黑场/白场。
 * 全部为 0 时直接返回，不做任何像素运算。
 */
napi_value ApplyGrading(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value argv[4] = {nullptr, nullptr, nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 4) {
    throw_error(env, "applyGrading 需要 (buffer, width, height, params)");
    return nullptr;
  }
  void* data = nullptr;
  size_t length = 0;
  if (napi_get_arraybuffer_info(env, argv[0], &data, &length) != napi_ok || data == nullptr) {
    throw_error(env, "applyGrading: 第一个参数必须是 ArrayBuffer");
    return nullptr;
  }
  int32_t width = 0, height = 0;
  napi_get_value_int32(env, argv[1], &width);
  napi_get_value_int32(env, argv[2], &height);
  if (width <= 0 || height <= 0 ||
      length < static_cast<size_t>(width) * height * 4) {
    throw_error(env, "applyGrading: 缓冲区与尺寸不匹配");
    return nullptr;
  }

  spkohos::Grade grade;
  uint32_t count = 0;
  napi_get_array_length(env, argv[3], &count);
  std::vector<double> wire(count, 0.0);
  for (uint32_t i = 0; i < count; ++i) {
    napi_value e = nullptr;
    double v = 0.0;
    if (napi_get_element(env, argv[3], i, &e) == napi_ok &&
        napi_get_value_double(env, e, &v) == napi_ok) {
      wire[i] = v;
    }
  }
  grade = spkohos::grade_from_wire(wire.data(), static_cast<int>(count));

  spkohos::apply_grade(static_cast<uint8_t*>(data), static_cast<uint32_t>(width),
                       static_cast<uint32_t>(height), grade);
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}


/**
 * makeThumb(buffer, width, height, targetLongEdge) -> ArrayBuffer
 * 面积平均降采样，给胶片条用。返回新缓冲（BGRA8）。
 */
napi_value MakeThumb(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value argv[4] = {nullptr, nullptr, nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 4) {
    throw_error(env, "makeThumb 需要 (buffer, width, height, target)");
    return nullptr;
  }
  void* data = nullptr;
  size_t length = 0;
  if (napi_get_arraybuffer_info(env, argv[0], &data, &length) != napi_ok || data == nullptr) {
    throw_error(env, "makeThumb: 第一个参数必须是 ArrayBuffer");
    return nullptr;
  }
  int32_t width = 0, height = 0, target = 0;
  napi_get_value_int32(env, argv[1], &width);
  napi_get_value_int32(env, argv[2], &height);
  napi_get_value_int32(env, argv[3], &target);
  if (width <= 0 || height <= 0 || target <= 0) {
    throw_error(env, "makeThumb: 参数不合法");
    return nullptr;
  }
  std::vector<uint8_t> thumb = spkohos::downscale_bgra(
      static_cast<const uint8_t*>(data), static_cast<uint32_t>(width),
      static_cast<uint32_t>(height), static_cast<uint32_t>(target));
  void* out = nullptr;
  napi_value buffer = nullptr;
  napi_create_arraybuffer(env, thumb.size(), &out, &buffer);
  if (out != nullptr && !thumb.empty()) {
    std::memcpy(out, thumb.data(), thumb.size());
  }
  return buffer;
}

/// setParams(deltaJson) -> 引擎的 {"invalidated":..,"params":{..}}
napi_value SetParams(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  std::string delta;
  if (argc < 1 || !get_string(env, argv[0], delta)) {
    throw_error(env, "setParams 需要一个 JSON 字符串");
    return nullptr;
  }
  std::string reply, err;
  if (!spkohos::update_params(delta, reply, err)) {
    throw_error(env, err);
    return nullptr;
  }
  return make_string(env, reply);
}

/// renderPhoto(tier) -> 与 renderTest 同结构
napi_value RenderPhoto(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  std::string tier = "live";
  if (argc > 0) get_string(env, argv[0], tier);

  spkohos::RenderOutput out;
  std::string err;
  const auto started = std::chrono::steady_clock::now();
  if (!spkohos::render_photo(tier, out, err)) {
    throw_error(env, err);
    return nullptr;
  }
  const double total_ms = std::chrono::duration<double, std::milli>(
                              std::chrono::steady_clock::now() - started).count();
  return make_render_object(env, out, total_ms);
}

/// solvePhoto(target) -> {"solved_params":{...},"exposure_ev_by_method":{...}}
napi_value SolvePhoto(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  std::string target = "both";
  if (argc > 0) get_string(env, argv[0], target);
  std::string reply;
  std::string err;
  if (!spkohos::solve_photo(target, reply, err)) {
    throw_error(env, err);
    return nullptr;
  }
  return make_string(env, reply);
}

/// sceneLatitude(request) -> {"medium":{...},"scene":{...},"suggested":{...},"fit":{...}}
napi_value SceneLatitude(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  std::string request;
  if (argc > 0) get_string(env, argv[0], request);
  std::string reply;
  std::string err;
  if (!spkohos::scene_latitude(request, reply, err)) {
    throw_error(env, err);
    return nullptr;
  }
  return make_string(env, reply);
}

napi_value ClosePhoto(napi_env env, napi_callback_info) {
  spkohos::close_photo();
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

/// listStocks() -> [{stock,name,stage,type}, ...]
napi_value ListStocks(napi_env env, napi_callback_info) {
  std::string json, err;
  if (!spkohos::list_stocks(json, err)) {
    throw_error(env, err);
    return nullptr;
  }
  return make_string(env, json);
}

}  // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor desc[] = {
      {"buildInfo", nullptr, BuildInfo, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"prepareResources", nullptr, PrepareResources, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"createEngine", nullptr, CreateEngine, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"renderTest", nullptr, RenderTest, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"openPhoto", nullptr, OpenPhoto, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"setParams", nullptr, SetParams, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"applyGrading", nullptr, ApplyGrading, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"makeThumb", nullptr, MakeThumb, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"renderPhoto", nullptr, RenderPhoto, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"solvePhoto", nullptr, SolvePhoto, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"sceneLatitude", nullptr, SceneLatitude, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"closePhoto", nullptr, ClosePhoto, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"listStocks", nullptr, ListStocks, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"memoryReport", nullptr, MemoryReport, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"capabilities", nullptr, Capabilities, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"lastError", nullptr, LastError, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"destroyEngine", nullptr, DestroyEngine, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
  return exports;
}
EXTERN_C_END

static napi_module g_module = {
    1,
    0,
    nullptr,
    Init,
    "spektra",
    nullptr,
    {0},
};

extern "C" __attribute__((constructor)) void RegisterSpektraModule(void) {
  napi_module_register(&g_module);
}
