#!/usr/bin/env bash
# 维护者专用：把上游 SpektraLab 重新同步进本工程（引擎源码 + 着色器 + 烘焙数据）。
#
# 普通构建**不需要**跑这个脚本。仓库里已经带了同步后的结果，克隆即可编译。
# 它只在「上游发版了，我想跟进」时用 —— 跑完之后记得看一眼 git diff，
# 因为上游的行为变化会直接改变渲染结果。
#
# 前置：一份上游 SpektraLab 源码树，默认 ../SpektraLab-main，
#       可用 SPEKTRA_UPSTREAM 指定。
#
# 用法: bash tools/sync_upstream.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM="${SPEKTRA_UPSTREAM:-$ROOT/../SpektraLab-main}"
export SPEKTRA_UPSTREAM="$UPSTREAM"

[[ -d "$UPSTREAM/engine" ]] || {
  echo "找不到上游: $UPSTREAM" >&2
  echo "请先 clone https://github.com/JamesQiu2005/SpektraLab，或用 SPEKTRA_UPSTREAM 指定路径。" >&2
  exit 1
}

echo "== 1/3 镜像引擎源码 + 打补丁 =="
bash "$ROOT/tools/sync_engine.sh"

echo
echo "== 2/3 编译 Vulkan 计算着色器 =="
bash "$ROOT/tools/build_shaders.sh"

echo
echo "== 3/3 同步烘焙数据与许可证 =="
bash "$ROOT/tools/sync_resources.sh"

echo
echo "同步完成。接下来务必检查改动："
echo "  git status --short"
echo "  git diff --stat"
echo
echo "注意：本脚本不会更新 NOTICE.md 里的补丁清单表格，"
echo "      若 apply_patches.py 里的补丁有增删，记得同步改 NOTICE.md。"
