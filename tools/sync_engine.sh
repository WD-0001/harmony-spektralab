#!/usr/bin/env bash
# 维护者专用：把上游 SpektraLab 的引擎源码镜像进本工程，并施加平台补丁。
#
# 普通构建**不需要**跑这个脚本 —— 仓库里已经带了镜像后的结果
# （entry/src/main/cpp/engine/）。它只在「上游发版了，我想跟进」时才用。
#
# 前置：另有一份上游 SpektraLab 源码树。默认找 ../SpektraLab-main，
#       也可用 SPEKTRA_UPSTREAM 指定：
#         SPEKTRA_UPSTREAM=/path/to/SpektraLab bash tools/sync_engine.sh
#       上游：https://github.com/JamesQiu2005/SpektraLab
#
# 为什么是「镜像」而不是直接引用外部目录：
#   1) DevEco/hvigor 的构建沙箱对工程外路径支持不稳定；
#   2) GPL-3.0 要求分发「对应源代码」，工程内自带一份最清晰。
#
# 用法: bash tools/sync_engine.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM="${SPEKTRA_UPSTREAM:-$ROOT/../SpektraLab-main}"
SRC="$UPSTREAM/engine"
DST="$ROOT/entry/src/main/cpp/engine"

echo "上游: $UPSTREAM"
echo "目标: $DST"

[[ -d "$SRC" ]] || {
  echo "找不到上游引擎源码: $SRC" >&2
  echo "请先 clone https://github.com/JamesQiu2005/SpektraLab，或用 SPEKTRA_UPSTREAM 指定路径。" >&2
  exit 1
}

# python 在 Windows 上可能叫 python，在 macOS/Linux 上叫 python3
PY="${PYTHON:-}"
if [[ -z "$PY" ]]; then
  if command -v python3 >/dev/null 2>&1; then PY=python3; else PY=python; fi
fi
command -v "$PY" >/dev/null 2>&1 || { echo "找不到 python" >&2; exit 1; }

# 只镜像渲染必需的部分：core / pipeline / gpu 抽象 + vulkan 后端 / 公共头 / volk
rm -rf "$DST"
mkdir -p "$DST/src" "$DST/include" "$DST/third_party"

cp -r "$SRC/src/core"     "$DST/src/core"
cp -r "$SRC/src/pipeline" "$DST/src/pipeline"
mkdir -p "$DST/src/gpu"
cp "$SRC/src/gpu/gpu.hpp"        "$DST/src/gpu/"
cp "$SRC/src/gpu/vulkan_gpu.cpp" "$DST/src/gpu/"
cp -r "$SRC/include/spektralab"  "$DST/include/"
cp -r "$SRC/third_party/volk"    "$DST/third_party/"

# 记录上游版本，便于日后比对
cat > "$DST/SYNCED-FROM.md" <<'EOF'
# 本目录由 tools/sync_engine.sh 自动生成，请勿手工修改。

上游：SpektraLab v2.3.2（2026-11-10），GPL-3.0-or-later，源自 spektrafilm（Andrea Volpato）。

本目录内容 = 上游原始源码 + tools/apply_patches.py 里的最小补丁。
修改清单见 PATCHES.md（由同步脚本生成），这是 GPL-3.0 §5(a) 要求的「改动说明」。
EOF

# 施加平台补丁（std::jthread -> std::thread 等）
"$PY" "$ROOT/tools/apply_patches.py" "$DST" | tee "$DST/PATCHES.md"

echo "已同步到 $DST"
echo "文件数: $(find "$DST" -type f | wc -l)"
