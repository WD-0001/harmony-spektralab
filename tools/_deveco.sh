#!/usr/bin/env bash
# 被 build.sh 与 build_shaders.sh source，用来定位 DevEco Studio。
# 不单独执行。
#
# 优先级：
#   1. DEVECO_HOME 环境变量
#   2. 仓库根目录的 .deveco-home（本机路径，已被 .gitignore 排除）
#   3. 常见安装位置
#
# 解析结果：DEVECO_HOME（可能为空）、DEVECO_NODE、DEVECO_HVIGOR、DEVECO_SDK
# 调用方负责在 DEVECO_HOME 为空时报错退出。

if [[ -z "${DEVECO_HOME:-}" && -f "$ROOT/.deveco-home" ]]; then
  DEVECO_HOME="$(head -1 "$ROOT/.deveco-home" | tr -d '\r' | sed 's/[[:space:]]*$//')"
fi

if [[ -z "${DEVECO_HOME:-}" ]]; then
  for cand in \
    "/c/Program Files/Huawei/DevEco Studio" \
    "/d/Program Files/Huawei/DevEco Studio" \
    "$HOME/Applications/DevEco Studio" \
    "/Applications/DevEco-Studio.app/Contents"; do
    if [[ -d "$cand/tools/hvigor/bin" ]]; then DEVECO_HOME="$cand"; break; fi
  done
fi

DEVECO_NODE=""
DEVECO_HVIGOR=""
DEVECO_SDK=""
if [[ -n "${DEVECO_HOME:-}" ]]; then
  for n in "$DEVECO_HOME/tools/node/node.exe" \
           "$DEVECO_HOME/tools/node/node" \
           "$DEVECO_HOME/tools/node/bin/node"; do
    [[ -x "$n" ]] && { DEVECO_NODE="$n"; break; }
  done
  [[ -f "$DEVECO_HOME/tools/hvigor/bin/hvigorw.js" ]] && \
    DEVECO_HVIGOR="$DEVECO_HOME/tools/hvigor/bin/hvigorw.js"
  DEVECO_SDK="${DEVECO_SDK_HOME:-$DEVECO_HOME/sdk}"
fi
