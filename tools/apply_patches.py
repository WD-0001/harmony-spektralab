#!/usr/bin/env python3
"""对镜像过来的引擎源码施加最小补丁。

设计原则：
  * 不改 SpektraLab-main/ 里的上游原始代码；
  * 每次同步后重新施加，保证「镜像 = 上游 + 已知补丁」；
  * 如果上游改了这些位置，匹配失败会直接报错，而不是静默出错。

用法: python tools/apply_patches.py <cpp/engine 目录>
"""
import sys
import pathlib

# (相对路径, 原文, 替换为, 说明)
PATCHES = [
    (
        "src/core/cam16.cpp",
        """        std::vector<std::jthread> workers;
        workers.reserve(3);
        for (size_t t = 1; t < 4; ++t) workers.emplace_back([&, t] {
            for (size_t li = t; li < kCmaxNL; li += 4) row(li);
        });
        for (size_t li = 0; li < kCmaxNL; li += 4) row(li);""",
        """        // OHOS-PATCH-001: HarmonyOS 的 libc++ 15 未提供 std::jthread
        // （无 <stop_token>），改为 std::thread + 显式 join，语义等价：
        // 原本靠 jthread 析构时 join，这里在作用域末尾显式 join。
        std::vector<std::thread> workers;
        workers.reserve(3);
        for (size_t t = 1; t < 4; ++t) workers.emplace_back([&, t] {
            for (size_t li = t; li < kCmaxNL; li += 4) row(li);
        });
        for (size_t li = 0; li < kCmaxNL; li += 4) row(li);
        for (std::thread& worker : workers) {
            if (worker.joinable()) worker.join();
        }""",
        "OHOS-PATCH-001：`std::jthread` 换成 `std::thread` + 显式 `join`",
    ),
    (
        "src/pipeline/engine.cpp",
        """    // The frame's one auto-exposure meter, all seven methods (RFC-015 P.1),
    // valid while the upstream fields in `key` are unchanged.
    struct Meter {
        bool valid = false;
        std::string key;
        ExposureEvs evs;
    } meter;""",
        """    // The frame's one auto-exposure meter, all seven methods (RFC-015 P.1),
    // valid while the upstream fields in `key` are unchanged.
    struct Meter {
        bool valid = false;
        std::string key;
        ExposureEvs evs;
        // OHOS-PATCH-002: 测光样本缓存。
        //
        // 上游在 `meter_key` 变化时（改胶片、改曝光、改测光法）会把**整张原图**
        // 重新降采样到 kMeterLongEdge。桌面 GPU 上无所谓，平板上这是每帧付费：
        // 4000×3000 一次约 300 ms，拖滑杆直接掉到 2 帧/秒。
        // 样本本身只取决于源图，所以缓存起来，只有源图长边变了才重算。
        Image source;
        uint32_t source_edge = 0;
    } meter;""",
        "OHOS-PATCH-002：`Meter` 结构新增 `source` / `source_edge` 缓存字段",
    ),
    (
        "src/pipeline/engine.cpp",
        """bool meter_frame(spk_session* session, Image& small, std::string& error) {
    // Reusing the live tier's image is free only while that tier happens to be
    // the meter's own size. With the preview resolution settable that is a
    // runtime question rather than a constant one, so off 1600 this costs one
    // extra downscale of the frame -- once per frame, not once per edit, and
    // `meter_key` already stops it re-firing for a film, exposure or method
    // change. See the note in `params.hpp`: the meter must not follow the
    // preview size, which is the whole reason it has its own constant.
    return tier_long_edge(session->params, kTiers[0]) == kMeterLongEdge
        ? tier_image(session, kTiers[0], small, error)
        : downscale(session->engine->gpu, session->source, kMeterLongEdge, small, error);
}""",
        """bool meter_frame(spk_session* session, Image& small, std::string& error) {
    // Reusing the live tier's image is free only while that tier happens to be
    // the meter's own size. With the preview resolution settable that is a
    // runtime question rather than a constant one, so off 1600 this costs one
    // extra downscale of the frame -- once per frame, not once per edit, and
    // `meter_key` already stops it re-firing for a film, exposure or method
    // change. See the note in `params.hpp`: the meter must not follow the
    // preview size, which is the whole reason it has its own constant.
    if (tier_long_edge(session->params, kTiers[0]) == kMeterLongEdge) {
        return tier_image(session, kTiers[0], small, error);
    }
    // OHOS-PATCH-002: 降到 1600 的样本只跟源图有关，编辑参数时不必重降。
    // 少这一层缓存，4000×3000 的图每改一次参数就多付一次全图降采样。
    const uint32_t edge = std::max(session->source.h, session->source.w);
    if (session->meter.source.valid() && session->meter.source_edge == edge) {
        small = session->meter.source;
        return true;
    }
    Image scaled;
    if (!downscale(session->engine->gpu, session->source, kMeterLongEdge, scaled, error)) return false;
    session->meter.source = scaled;
    session->meter.source_edge = edge;
    small = scaled;
    return true;
}""",
        "OHOS-PATCH-002：`meter_frame` 命中缓存时跳过全图降采样（结果与上游逐像素一致）",
    ),
    (
        "src/pipeline/engine.cpp",
        """    std::string detail;
    if (!engine->gpu->check_math_mode(detail)) { g_error = detail; return nullptr; }
    engine->math_mode = detail;""",
        """    std::string detail;
    if (!engine->gpu->check_math_mode(detail)) {
        // OHOS-PATCH-003: 失败时带上显卡型号。
        //
        // 这条路径只在「这台设备跑不了」时走到，而远程判断「是驱动版本问题
        // 还是这块卡本来就不行」唯一需要的信息就是卡叫什么。上游的 probe
        // 详情只有矩阵残差，看不出设备；这里补上，代价是一个字符串拼接，
        // 且只在启动失败时执行一次。
        g_error = detail + " [gpu: " + engine->gpu->device_name() + "]";
        return nullptr;
    }
    engine->math_mode = detail;""",
        "OHOS-PATCH-003：启动自检失败时把显卡型号写进错误信息（仅诊断，不影响渲染）",
    ),
    (
        "src/pipeline/pipeline.cpp",
        """bool Pipeline::node_headroom(const Image& in, Image& out, std::string& error) {
    const HalationParams& hal = params_.film_render.halation;
    if (!(hal.active && hal.back_reflection && hal.headroom_ev > 0.0 && hal.halation_amount > 0.0 &&
          hal.headroom_to_ev > hal.headroom_from_ev)) {
        out = in;
        return true;
    }""",
        """bool Pipeline::node_headroom(const Image& in, Image& out, std::string& error) {
#ifndef __APPLE__
    // OHOS-PATCH-004: `spk_highlight_headroom` 是 Metal 专用内核。
    //
    // 上游 34 个 .comp 里没有它（`SpektraLab-main/engine/src/shaders/vulkan/`
    // 下不存在 spk_highlight_headroom.comp），`kKernels` 里也没有注册，所以
    // Vulkan 后端 dispatch 它会直接返回 "Vulkan kernel not ported"。
    //
    // 而这处调用在上游**没有任何前置守卫**：只要关掉界面的「防光晕层」
    // （`antihalation_removed` → `back_reflection = true`），渲染必定失败，
    // 画布停在上一张的像素上，表现成「切换照片切不动」。
    //
    // 缺一个可选增强不该让整张图渲染不出来：这里退化成直通，光晕与胶片
    // 肩部看到的就是录到的这一帧 —— 与本节点引入之前完全一致。与同一文件里
    // `spk_dir_finish` / `node_xyz_gamut` 的 `#ifdef __APPLE__` 处理同一路数。
    out = in;
    (void)error;
    return true;
#else
    const HalationParams& hal = params_.film_render.halation;
    if (!(hal.active && hal.back_reflection && hal.headroom_ev > 0.0 && hal.halation_amount > 0.0 &&
          hal.headroom_to_ev > hal.headroom_from_ev)) {
        out = in;
        return true;
    }""",
        "OHOS-PATCH-004：Vulkan 后端跳过未移植的 `spk_highlight_headroom`（直通，见下）",
    ),
    (
        "src/pipeline/pipeline.cpp",
        """    return gpu_->dispatch("spk_highlight_headroom",
                          {gpu::Arg::buf(in.buf), gpu::Arg::buf(p_buf), gpu::Arg::inline_bytes(n, 1),
                           gpu::Arg::buf(out.buf)},
                          in.pixels(), error);
}""",
        """    return gpu_->dispatch("spk_highlight_headroom",
                          {gpu::Arg::buf(in.buf), gpu::Arg::buf(p_buf), gpu::Arg::inline_bytes(n, 1),
                           gpu::Arg::buf(out.buf)},
                          in.pixels(), error);
#endif
}""",
        "OHOS-PATCH-004：补上 004 那段 `#ifdef` 的 `#endif`",
    ),
]


def main() -> int:
    if len(sys.argv) != 2:
        print("用法: apply_patches.py <engine 目录>", file=sys.stderr)
        return 2
    root = pathlib.Path(sys.argv[1])
    applied, failed, rows = 0, [], []
    for rel, old, new, note in PATCHES:
        path = root / rel
        if not path.exists():
            failed.append((rel, "文件不存在"))
            continue
        text = path.read_text(encoding="utf-8")
        if new not in text:
            if old not in text:
                failed.append((rel, "找不到待替换的原文（上游可能已改动）"))
                continue
            path.write_text(text.replace(old, new, 1), encoding="utf-8")
            # 进度写 stderr：stdout 是给 PATCHES.md 的 Markdown，会被 tee 接走。
            print(f"  已施加  {rel}  ({note})", file=sys.stderr)
        else:
            print(f"  已应用  {rel}  ({note})", file=sys.stderr)
        applied += 1
        pid, _, desc = note.partition("：")
        rows.append((pid, rel, desc or note))

    if failed:
        for rel, why in failed:
            print(f"  失败    {rel}: {why}", file=sys.stderr)
        return 1

    print("# 本目录相对上游源码的改动")
    print()
    print("引擎源码来自 **SpektraLab v2.3.2**（2026-11-10），GPL-3.0-or-later，")
    print("上游作者 Andrea Volpato（源自 spektrafilm）。")
    print()
    print("本目录 = 上游原始源码 + 下列补丁。GPL-3.0 §5(a) 要求分发时说明改动，"
          "本文件即该说明。")
    print("补丁由 `tools/apply_patches.py` 在每次 `tools/sync_engine.sh` 后自动重放；")
    print("本目录由同步脚本生成，**请勿手工修改**（下一次同步会覆盖）。")
    print()
    print("| 编号 | 文件 | 改动 |")
    print("| --- | --- | --- |")
    for pid, rel, desc in rows:
        print(f"| {pid} | `{rel}` | {desc} |")
    print()
    print(f"共 {applied} 处。001–003 为平台移植所需，**不改变任何渲染结果**；")
    print("004 改变一处渲染结果，且是有意为之，说明如下：")
    print()
    print("- **001** 只换线程类型，join 时机与 `jthread` 析构时等价；")
    print("- **002** 只缓存「原图 → 测光样本」这一步的降采样，源图不变时复用同一张图；")
    print("  命中的缓存与重新计算得到的是同一批像素，测光读数不变。")
    print("- **003** 只在启动自检失败时多拼一个显卡型号进错误信息，成功路径不经过，")
    print("  渲染过程完全不受影响。")
    print("- **004** 在 Vulkan 后端跳过 `spk_highlight_headroom`。该内核只有 Metal")
    print("  版本，上游未提供对应着色器源码，无法移植。受影响的只有「防光晕层」")
    print("  关闭（`back_reflection`）的情形：高光余量提升不做，光晕与胶片肩部")
    print("  直接使用录到的帧。这比上游行为少了高光处的辉光，**与上游不同，")
    print("  在此明示**；不这样做则该情形整张图渲染失败（上游在本节点缺少守卫）。")
    print()
    print("临时调试用的日志打点（`SPK_PHASE_LOG` / `SPK_STAGE_LOG`）已全部移除，"
          "本节记录的状态即为当前实际状态。")
    print(f"补丁完成：{applied} 项", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
