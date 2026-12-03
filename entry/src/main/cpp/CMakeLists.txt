# HarmonyOS NEXT 原生模块：SpektraLab 引擎 + NAPI 桥
#
# 引擎部分（engine/）是上游 GPL-3.0-or-later 源码的镜像，由 tools/sync_engine.sh 生成，
# 原则上不修改。平台适配只允许放在 ohos/ 目录。
#
# 只编译渲染真正需要的部分：
#   core/     数学、色彩、光谱、曲线、LUT
#   pipeline/ 节点编排、会话、C ABI 实现（windows_unported.cpp 作为非 Apple 功能降级桩）
#   gpu/      gpu.hpp 抽象 + vulkan_gpu.cpp 后端（Metal 后端整个不参与）
cmake_minimum_required(VERSION 3.20)
project(spektra CXX C)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(SPK_BUILD_NAPI "构建 NAPI 动态库 libspektra.so" ON)

set(ENGINE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/engine")
set(SPK_FLAGS -O2 -fexceptions -frtti -fvisibility=hidden -ffunction-sections -fdata-sections)

# ---------------------------------------------------------------- volk
# Vulkan 加载器：volk 在运行时 dlopen（先 libvulkan.so.1，回退 libvulkan.so），
# 鸿蒙提供的是后者，volk 自带这个回退，无需改动。
# 头文件直接用 NDK sysroot 里的 vulkan/vulkan.h，不额外引入 Vulkan-Headers。
add_library(spk_volk STATIC "${ENGINE_DIR}/third_party/volk/volk.c")
target_include_directories(spk_volk PUBLIC "${ENGINE_DIR}/third_party/volk")
set_target_properties(spk_volk PROPERTIES POSITION_INDEPENDENT_CODE ON LINKER_LANGUAGE C)
if(NOT OHOS)
  target_link_libraries(spk_volk PUBLIC ${CMAKE_DL_LIBS})
endif()

# ---------------------------------------------------------------- core
file(GLOB SPK_CORE_SOURCES "${ENGINE_DIR}/src/core/*.cpp")
add_library(spektralab_core STATIC ${SPK_CORE_SOURCES})
target_compile_options(spektralab_core PRIVATE ${SPK_FLAGS})
target_include_directories(spektralab_core PUBLIC "${ENGINE_DIR}/src/core")
target_link_libraries(spektralab_core PUBLIC spk_volk)
set_target_properties(spektralab_core PROPERTIES POSITION_INDEPENDENT_CODE ON)

# ---------------------------------------------------------------- pipeline
# 非 Apple 平台编译 windows_unported.cpp：它是上游为"没有 CoreText/CoreGraphics
# 的平台"准备的显式降级桩（片边、齿孔、日期背印、对比度蒙版、场景宽容度）。
add_library(spektralab_pipeline OBJECT
  "${ENGINE_DIR}/src/pipeline/blur.cpp"
  "${ENGINE_DIR}/src/pipeline/disk_checkpoint.cpp"
  "${ENGINE_DIR}/src/pipeline/engine.cpp"
  "${ENGINE_DIR}/src/pipeline/pipeline.cpp"
  "${ENGINE_DIR}/src/pipeline/scene_latitude.cpp"
  "${ENGINE_DIR}/src/pipeline/windows_unported.cpp"
)
target_compile_options(spektralab_pipeline PRIVATE ${SPK_FLAGS})
target_include_directories(spektralab_pipeline PRIVATE
  "${ENGINE_DIR}/include"
  "${ENGINE_DIR}/src"
)
target_link_libraries(spektralab_pipeline PRIVATE spektralab_core)

# ---------------------------------------------------------------- engine
add_library(spektralab_engine STATIC
  $<TARGET_OBJECTS:spektralab_pipeline>
  "${ENGINE_DIR}/src/gpu/vulkan_gpu.cpp"
)
target_compile_options(spektralab_engine PRIVATE ${SPK_FLAGS})
target_include_directories(spektralab_engine PUBLIC
  "${ENGINE_DIR}/include"
  "${ENGINE_DIR}/src"
)
target_link_libraries(spektralab_engine PUBLIC spektralab_core)

# ---------------------------------------------------------------- NAPI 桥
if(SPK_BUILD_NAPI)
  add_library(spektra SHARED
    ohos/napi_init.cpp
    ohos/engine_host.cpp
    ohos/test_render.cpp
    ohos/photo_session.cpp
  )
  target_compile_options(spektra PRIVATE ${SPK_FLAGS})
  target_include_directories(spektra PRIVATE
    "${ENGINE_DIR}/include"
    "${ENGINE_DIR}/src"
    "${CMAKE_CURRENT_SOURCE_DIR}/ohos"
  )
  target_link_libraries(spektra PRIVATE
    spektralab_engine
    libace_napi.z.so
    libhilog_ndk.z.so
    librawfile.z.so
  )
  # 引擎导出的 C ABI 必须可见，其余一律隐藏
  set_target_properties(spektra PROPERTIES
    OUTPUT_NAME spektra
    PREFIX "lib"
    LINK_FLAGS "-Wl,--gc-sections -Wl,--exclude-libs,ALL"
  )
endif()

message(STATUS "SpektraLab: core=${SPK_CORE_SOURCES}")
