#include "engine_host.h"

#include "spektralab/spk_engine.h"

#include <rawfile/raw_dir.h>
#include <rawfile/raw_file.h>
#include <rawfile/raw_file_manager.h>

#include <cstdio>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <vector>

namespace spkohos {
namespace {

std::mutex g_lock;
spk_engine* g_engine = nullptr;
std::string g_last_error;
std::string g_resources_dir;

constexpr const char* kTag = "SpektraLib";

/** 递归复制一棵 rawfile 目录树。rawfile 没有"列目录属性"，用 IsRawDir 判定。 */
bool copy_tree(const NativeResourceManager* mgr, const std::string& raw_path,
               const std::string& fs_path, int* count, std::string& err) {
  RawDir* dir = OH_ResourceManager_OpenRawDir(mgr, raw_path.c_str());
  if (dir == nullptr) {
    err = "打不开 rawfile 目录: " + raw_path;
    return false;
  }
  std::error_code ec;
  std::filesystem::create_directories(fs_path, ec);
  if (ec) {
    OH_ResourceManager_CloseRawDir(dir);
    err = "创建沙箱目录失败: " + fs_path + " (" + ec.message() + ")";
    return false;
  }

  const int n = OH_ResourceManager_GetRawFileCount(dir);
  for (int i = 0; i < n; ++i) {
    const char* name = OH_ResourceManager_GetRawFileName(dir, i);
    if (name == nullptr) continue;
    const std::string child_raw = raw_path + "/" + name;
    const std::string child_fs = fs_path + "/" + name;

    if (OH_ResourceManager_IsRawDir(mgr, child_raw.c_str())) {
      if (!copy_tree(mgr, child_raw, child_fs, count, err)) {
        OH_ResourceManager_CloseRawDir(dir);
        return false;
      }
      continue;
    }

    RawFile* file = OH_ResourceManager_OpenRawFile(mgr, child_raw.c_str());
    if (file == nullptr) {
      err = "打不开 rawfile: " + child_raw;
      OH_ResourceManager_CloseRawDir(dir);
      return false;
    }
    const long size = OH_ResourceManager_GetRawFileSize(file);
    std::vector<char> buffer(size > 0 ? static_cast<size_t>(size) : 1u);
    long read_total = 0;
    while (read_total < size) {
      const int got = OH_ResourceManager_ReadRawFile(
          file, buffer.data() + read_total, static_cast<size_t>(size - read_total));
      if (got <= 0) break;
      read_total += got;
    }
    OH_ResourceManager_CloseRawFile(file);

    if (read_total != size) {
      err = "读取 rawfile 不完整: " + child_raw;
      OH_ResourceManager_CloseRawDir(dir);
      return false;
    }

    // 已存在且大小一致就跳过：首启解压一次，之后启动只做 stat。
    std::error_code size_ec;
    const auto existing = std::filesystem::file_size(child_fs, size_ec);
    if (!size_ec && static_cast<long>(existing) == size) continue;

    std::ofstream out(child_fs, std::ios::binary | std::ios::trunc);
    if (!out) {
      err = "写入沙箱失败: " + child_fs;
      OH_ResourceManager_CloseRawDir(dir);
      return false;
    }
    out.write(buffer.data(), static_cast<std::streamsize>(size));
    out.close();
    if (!out) {
      err = "写入沙箱失败: " + child_fs;
      OH_ResourceManager_CloseRawDir(dir);
      return false;
    }
    if (count != nullptr) ++(*count);
  }
  OH_ResourceManager_CloseRawDir(dir);
  return true;
}

}  // namespace

std::string build_info() {
  const char* info = spk_build_info();
  return info != nullptr ? std::string(info) : std::string("{}");
}

std::string last_error() {
  std::lock_guard<std::mutex> guard(g_lock);
  return g_last_error;
}

bool extract_resources(napi_env env, napi_value js_res_mgr, const std::string& raw_subdir,
                       const std::string& dst_dir, int* count, std::string& err) {
  if (count != nullptr) *count = 0;
  NativeResourceManager* mgr = OH_ResourceManager_InitNativeResourceManager(env, js_res_mgr);
  if (mgr == nullptr) {
    err = "初始化 ResourceManager 失败";
    return false;
  }
  const bool ok = copy_tree(mgr, raw_subdir, dst_dir, count, err);
  OH_ResourceManager_ReleaseNativeResourceManager(mgr);
  return ok;
}

bool create_engine(const std::string& resources_dir, std::string& capabilities, std::string& err) {
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_engine != nullptr) {
    capabilities = spk_capabilities(g_engine);
    return true;
  }
  // device = nullptr：非 Apple 平台走 Vulkan 后端，引擎自行枚举物理设备。
  g_engine = spk_engine_create(resources_dir.c_str(), nullptr);
  if (g_engine == nullptr) {
    const char* why = spk_last_error(nullptr);
    err = why != nullptr ? std::string(why) : std::string("spk_engine_create 返回空");
    g_last_error = err;
    return false;
  }
  g_resources_dir = resources_dir;
  capabilities = spk_capabilities(g_engine);
  g_last_error.clear();
  return true;
}

void destroy_engine() {
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_engine != nullptr) {
    spk_engine_destroy(g_engine);
    g_engine = nullptr;
  }
}

spk_engine* engine_handle() {
  std::lock_guard<std::mutex> guard(g_lock);
  return g_engine;
}

std::string resources_dir() {
  std::lock_guard<std::mutex> guard(g_lock);
  return g_resources_dir;
}

std::string memory_report() {
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_engine == nullptr) return std::string("{}");
  const char* report = spk_memory_report(g_engine);
  return report != nullptr ? std::string(report) : std::string("{}");
}

std::string capabilities() {
  std::lock_guard<std::mutex> guard(g_lock);
  if (g_engine == nullptr) return std::string("{}");
  const char* caps = spk_capabilities(g_engine);
  return caps != nullptr ? std::string(caps) : std::string("{}");
}

}  // namespace spkohos
