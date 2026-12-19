#!/usr/bin/env bash
# 固件版本标识注入（R16c）：把镜像内 /etc/openwrt_release、/etc/banner、
# /usr/lib/os-release 的版本号从上游默认的 SNAPSHOT 改为本仓库的发版号：
#   DISTRIB_ID / VERSION_DIST = M-OS
#   DISTRIB_RELEASE / VERSION_NUMBER = R<config/REVISION>（如 R16c）
#   DISTRIB_DESCRIPTION = M-OS R16c <构建日期>
# 这样 LuCI 状态页、首页/侧栏/页脚、SSH banner、os-release 都显示 M-OS R16c，
# 不再出现 SNAPSHOT。用法：patch-version.sh <源码树> [仓库根目录]
set -euo pipefail

SRC="${1:?缺少源码树目录}"
REPO="${2:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
VMF="$SRC/include/version.mk"
[ -f "$VMF" ] || { echo "::error::缺少 $VMF"; exit 1; }

REV="$(tr -d '[:space:]' < "$REPO/config/REVISION" 2>/dev/null || true)"
[ -n "$REV" ] || REV=16c
REV_TAG="R${REV}"
BUILD_DATE="${FW_BUILD_DATE:-$(TZ=Asia/Shanghai date +%Y%m%d)}"

python3 - "$VMF" "$REV_TAG" "$BUILD_DATE" <<'PY'
import re
import sys

path, rev, date = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()


def sub(pattern, repl, s):
    new, n = re.subn(pattern, repl, s, count=1, flags=re.M)
    if n != 1:
        raise SystemExit(f"版本补丁失败，未匹配: {pattern}")
    return new


# 只在默认值为空时替换，不影响外部通过 CONFIG_VERSION_* 覆盖
text = sub(
    r"^VERSION_NUMBER:=\$\(if \$\(VERSION_NUMBER\),\$\(VERSION_NUMBER\),SNAPSHOT\)$",
    "VERSION_NUMBER:=$(if $(VERSION_NUMBER),$(VERSION_NUMBER)," + rev + ")",
    text,
)
text = sub(
    r"^VERSION_DIST:=\$\(if \$\(VERSION_DIST\),\$\(VERSION_DIST\),PonWrt\)$",
    "VERSION_DIST:=$(if $(VERSION_DIST),$(VERSION_DIST),M-OS)",
    text,
)
text = sub(
    r"^VERSION_CODE:=\$\(if \$\(VERSION_CODE\),\$\(VERSION_CODE\),\$\(REVISION\)\)$",
    "VERSION_CODE:=$(if $(VERSION_CODE),$(VERSION_CODE)," + date + ")",
    text,
)
open(path, "w", encoding="utf-8").write(text)
PY

grep -q "VERSION_NUMBER),${REV_TAG})" "$VMF" || { echo "::error::VERSION_NUMBER 注入失败"; exit 1; }
grep -q "VERSION_DIST),M-OS)" "$VMF" || { echo "::error::VERSION_DIST 注入失败"; exit 1; }
grep -q "VERSION_CODE),${BUILD_DATE})" "$VMF" || { echo "::error::VERSION_CODE 注入失败"; exit 1; }
echo "固件版本标识: M-OS ${REV_TAG} ${BUILD_DATE}（替换 SNAPSHOT）"
