#!/usr/bin/env bash
# 维护者专用：把上游的 Vulkan 计算着色器预编译成 SPIR-V。
#
# 普通构建**不需要**跑这个脚本 —— 34 个 .spv 已经随仓库提供
# （entry/src/main/resources/rawfile/engine/vulkan/）。
#
# SPIR-V 与平台无关：一次性在构建机上生成，随 HAP 打包，设备端零 shader 编译。
# glslang 用 DevEco Studio 自带的 glslang_validator，不需要装 Vulkan SDK。
#
# 用法:
#   bash tools/build_shaders.sh
#   GLSLANG=/path/to/glslangValidator bash tools/build_shaders.sh
#   SPEKTRA_UPSTREAM=/path/to/SpektraLab bash tools/build_shaders.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM="${SPEKTRA_UPSTREAM:-$ROOT/../SpektraLab-main}"
ENGINE="$UPSTREAM/engine"
OUT="${OUT_DIR:-$ROOT/entry/src/main/resources/rawfile/engine/vulkan}"

echo "上游: $UPSTREAM"
echo "输出: $OUT"

# ---- 找 glslang_validator ----
# glslang 随 DevEco Studio 提供，位置解析见 tools/_deveco.sh
source "$ROOT/tools/_deveco.sh"

if [[ -z "${GLSLANG:-}" ]]; then
  for cand in \
    "${DEVECO_HOME:-}/sdk/default/openharmony/toolchains/glslang_validator.exe" \
    "${DEVECO_HOME:-}/sdk/default/openharmony/toolchains/glslang_validator"; do
    [[ -x "$cand" ]] && { GLSLANG="$cand"; break; }
  done
fi
if [[ -z "${GLSLANG:-}" ]]; then
  echo "找不到 glslang_validator。" >&2
  echo "它随 DevEco Studio 提供，通常在 <DEVECO_HOME>/sdk/default/openharmony/toolchains/ 下。" >&2
  echo "可以设置 GLSLANG 环境变量指向任意一份 glslangValidator，" >&2
  echo "或把 DevEco 安装路径写进仓库根目录的 .deveco-home（该文件不进仓库）。" >&2
  exit 1
fi
echo "glslang: $GLSLANG"

SRC="$ENGINE/src/shaders/vulkan"
[[ -d "$SRC" ]] || { echo "找不到着色器目录: $SRC" >&2; exit 1; }
mkdir -p "$OUT"

n=0
fail=0
for comp in "$SRC"/*.comp; do
  name="$(basename "$comp" .comp)"
  if "$GLSLANG" -V --target-env vulkan1.0 "-I$SRC" -o "$OUT/$name.spv" "$comp" >/dev/null 2>"$OUT/$name.log"; then
    rm -f "$OUT/$name.log"
    n=$((n + 1))
  else
    echo "FAILED: $name"
    cat "$OUT/$name.log"
    fail=$((fail + 1))
  fi
done

echo "OK: $n 个 SPIR-V 已生成 -> $OUT"
[[ $fail -eq 0 ]] || { echo "有 $fail 个失败" >&2; exit 1; }
