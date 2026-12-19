#!/usr/bin/env bash
# 固件命名规则（以后统一使用）：
#   <前缀>-<机型>-R<NN>-<批次>-<月>-<日>
#   实际示例：arioha-hg5585f-ct-R01-B26-11-11.itb
#
#   - <前缀>  默认 arioha（按用户指定拼写；平台官方名为 airoha）
#             可用环境变量 FW_PREFIX 覆盖
#   - <机型>  如 hg5585f-ct / xg-040g-mf
#   - R<NN>[a-z] 两位版本号 + 可选小写后缀；来自 config/REVISION
#             （如 13 输出 R13，13a 输出 R13a），也可用 FW_REV 临时指定
#   - <批次>  默认 B26，可用 FW_BATCH 覆盖
#   - <月>-<日> 构建当天日期，北京时间 Asia/Shanghai，两位补零
#
# 用法：source 本文件后调用 firmware_basename <机型> <REVISION 文件路径>
firmware_basename() {
  local model="${1:?缺少机型名}"
  local revfile="${2:?缺少 REVISION 文件路径}"
  local prefix batch rev mmdd
  prefix="${FW_PREFIX:-arioha}"
  batch="${FW_BATCH:-B26}"
  rev="${FW_REV:-}"
  if [ -z "$rev" ]; then
    rev="$(tr -d '[:space:]' < "$revfile" 2>/dev/null || true)"
  fi
  [ -n "$rev" ] || rev=1
  # 支持 13 / 13a 这种版本号；保留后缀字母，数字部分两位补零。
  if [[ "$rev" =~ ^([0-9]+)([A-Za-z]*)$ ]]; then
    rev="$(printf '%02d%s' "$((10#${BASH_REMATCH[1]}))" "${BASH_REMATCH[2]}")"
  else
    rev="$(tr -dc '0-9' <<<"$rev")"
    [ -n "$rev" ] || rev=1
    rev="$(printf '%02d' "$((10#$rev))")"
  fi
  mmdd="$(TZ=Asia/Shanghai date +%m-%d)"
  printf '%s-%s-R%s-%s-%s' "$prefix" "$model" "$rev" "$batch" "$mmdd"
}
