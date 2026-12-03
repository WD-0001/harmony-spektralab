#!/usr/bin/env bash
# 维护者专用：把引擎运行所需的烘焙数据与许可证文本搬进 HAP 的 rawfile。
# （首启时解压到沙箱，再交给引擎。）
#
# 普通构建**不需要**跑这个脚本 —— 仓库里已经带了同步后的结果
# （entry/src/main/resources/rawfile/engine/，24 MB 烘焙数据 + 34 个 profile + 5 份许可证）。
#
# 做法与原项目 build_engine_mac.sh 一致：
#   * resources/profiles 的 28 个 profile + resources_product/profiles 的 6 个自建 profile 合并
#   * 许可证文本一并打包，「关于与开源许可」页要能读到（GPL-3.0 与 CC BY-SA 4.0 的要求）
#
# 注意：本脚本**不会**删除 Licenses/NOTICE-HarmonyOS.md 与 Licenses/volk-MIT.txt，
# 这两个文件是本移植自己加的（前者是 GPL §5(a) 修改声明，后者是 volk 的 MIT 许可）。
#
# 用法: bash tools/sync_resources.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM="${SPEKTRA_UPSTREAM:-$ROOT/../SpektraLab-main}"
ENG="$UPSTREAM/engine"
OUT="$ROOT/entry/src/main/resources/rawfile/engine"

echo "上游: $UPSTREAM"
echo "输出: $OUT"

[[ -d "$ENG" ]] || {
  echo "找不到上游引擎目录: $ENG" >&2
  echo "请先 clone https://github.com/JamesQiu2005/SpektraLab，或用 SPEKTRA_UPSTREAM 指定路径。" >&2
  exit 1
}
mkdir -p "$OUT"

# SPIR-V 由 build_shaders.sh 生成，这里不碰
cp "$ENG/resources/spektralab_constants.bin"   "$OUT/"
cp "$ENG/resources/neutral_print_filters.json" "$OUT/"
cp "$ENG/resources/print_luts.json"            "$OUT/"

for d in cam16 minilab io; do
  rm -rf "$OUT/$d"
  cp -r "$ENG/resources/$d" "$OUT/$d"
done

rm -rf "$OUT/profiles"
mkdir -p "$OUT/profiles"
cp "$ENG/resources/profiles/"*.json "$OUT/profiles/"
if [[ -d "$ENG/resources_product/profiles" ]]; then
  cp "$ENG/resources_product/profiles/"*.json "$OUT/profiles/"
  cp "$ENG/resources_product/NOTICE.md" "$OUT/PRODUCT_PROFILES_NOTICE.md"
fi

# 许可证与出处说明，随应用分发
mkdir -p "$OUT/Licenses"
cp "$UPSTREAM/license/LICENSE"                 "$OUT/Licenses/GPL-3.0.txt"
cp "$UPSTREAM/license/SPEKTRAFILM_LICENSE.txt" "$OUT/Licenses/SPEKTRAFILM-CC-BY-SA-4.0.txt"
cp "$UPSTREAM/license/NOTICE.md"               "$OUT/Licenses/NOTICE.md"

echo "已同步资源到 $OUT"
du -sh "$OUT"
echo "profile 数: $(ls "$OUT/profiles" | wc -l)"
