#!/usr/bin/env bash
# 打包。这是本工程唯一的构建入口。
#
# 用法:
#   bash tools/build.sh           # debug HAP，装到设备上看效果
#   bash tools/build.sh release   # release APP（.app），用于上架
#
# 前置条件（第一次跑之前必须做一次）:
#   cp build-profile.example.json5 build-profile.json5
#   然后填里面的签名六项，或在 DevEco 里 File > Project Structure > 签名配置 填一遍。
#   仓库里没有 build-profile.json5，因为它存着证书密码，见 .gitignore。
#
# 环境变量:
#   DEVECO_HOME  DevEco Studio 安装目录；不设则按常见路径猜
#
# 说明：仓库里已经带了同步后的引擎源码（entry/src/main/cpp/engine/）、
# 34 个预编译 SPIR-V（rawfile/engine/vulkan/）和 34 个胶片/相纸 profile，
# 所以**克隆下来就能编译**，不需要上游 SpektraLab 源码。
# 只有想跟进上游时才需要跑 tools/sync_upstream.sh。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-debug}"

case "$MODE" in
  debug|release) ;;
  *) echo "用法: bash tools/build.sh [debug|release]" >&2; exit 2 ;;
esac

# ---- 定位 DevEco Studio ----
# 优先级见 tools/_deveco.sh：DEVECO_HOME > 仓库根 .deveco-home > 常见安装位置
source "$ROOT/tools/_deveco.sh"

[[ -n "${DEVECO_HOME:-}" ]] || {
  echo "找不到 DevEco Studio。任选一种方式指定：" >&2
  echo "  DEVECO_HOME='/c/Program Files/Huawei/DevEco Studio' bash tools/build.sh" >&2
  echo "  或把安装路径写进仓库根目录的 .deveco-home（该文件不进仓库）" >&2
  exit 1
}
[[ -n "$DEVECO_NODE" ]] || { echo "找不到 DevEco 自带的 node: $DEVECO_HOME/tools/node/" >&2; exit 1; }
[[ -n "$DEVECO_HVIGOR" ]] || { echo "找不到 hvigor: $DEVECO_HOME/tools/hvigor/bin/hvigorw.js" >&2; exit 1; }

NODE="$DEVECO_NODE"
HVIGOR="$DEVECO_HVIGOR"
export DEVECO_SDK_HOME="$DEVECO_SDK"

cd "$ROOT"

if [[ ! -f build-profile.json5 ]]; then
  echo "缺少 build-profile.json5（存着签名配置，所以不进仓库）。先执行:" >&2
  echo "  cp build-profile.example.json5 build-profile.json5" >&2
  echo "然后填签名六项，或在 DevEco 里配一遍签名。" >&2
  exit 1
fi

if [[ "$MODE" == "release" ]]; then
  echo "== 打 release APP（上架包）=="
  "$NODE" "$HVIGOR" --mode project -p product=default assembleApp --no-daemon
  echo
  ls -l build/outputs/default/*.app
else
  echo "== 打 debug HAP（装机自测）=="
  "$NODE" "$HVIGOR" --mode module -p product=default -p buildMode=debug \
    assembleHap --no-daemon
  echo
  ls -l entry/build/default/outputs/default/*.hap
fi
