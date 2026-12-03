#ifndef SPK_OHOS_ENGINE_HOST_H
#define SPK_OHOS_ENGINE_HOST_H

/**
 * 鸿蒙侧的引擎宿主：资源解压、引擎生命周期、体检信息。
 *
 * 这一层刻意保持很薄——所有算法都在 engine/ 里，这里只负责把鸿蒙的资源与
 * 文件系统接到引擎期望的形态上，并把 C ABI 的返回值转成 ArkTS 能用的 JSON。
 */

#include <napi/native_api.h>

#include <string>

#include "spektralab/spk_engine.h"

namespace spkohos {

/// `spk_build_info()`：编译期信息（渲染后端、编译器等）。
std::string build_info();

/**
 * 把 HAP 里 rawfile/<rawSubdir> 整棵目录树解压到 dstDir。
 *
 * 引擎按普通文件路径读取烘焙数据（9.1 MB 常量表 + 34 个 profile + SPIR-V），
 * 而 HAP 内的 rawfile 是压缩包内的条目，没有真实路径，所以必须先落盘一次。
 * 已存在且大小一致的文件会跳过，因此重复调用只付第一次的代价。
 *
 * @param count 输出：本次实际写入的文件数
 * @return 成功与否；失败时 err 写明原因
 */
bool extract_resources(napi_env env, napi_value js_res_mgr, const std::string& raw_subdir,
                       const std::string& dst_dir, int* count, std::string& err);

/**
 * 创建引擎。这是 P0 的真正关卡：它内部会枚举 Vulkan 设备、跑数学探针、
 * 加载 34 个 SPIR-V 并收缩光谱表；任何一步不过都会失败。
 *
 * @param capabilities 输出：引擎的 capabilities JSON（含 math_mode、unsupported_features）
 */
bool create_engine(const std::string& resources_dir, std::string& capabilities, std::string& err);

void destroy_engine();

/// 已创建的引擎句柄（未创建时为 nullptr）。调用方不得释放。
spk_engine* engine_handle();

/// 创建引擎时给的资源目录（未创建时为空串）。
std::string resources_dir();

/// `spk_memory_report()`：引擎当前占用，用于给手机端的内存预算把关。
std::string memory_report();

/// `spk_capabilities()`：后端能力（device、math_mode、unsupported_features…）。
std::string capabilities();

/// 最近一次失败的原始错误（引擎的 spk_last_error 或本轮的错误）。
std::string last_error();

}  // namespace spkohos

#endif  // SPK_OHOS_ENGINE_HOST_H
