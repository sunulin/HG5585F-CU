#!/usr/bin/env bash
# 下载全部源码包并编译单机型固件，产物按 subtarget + 机型分目录收集。
set -euo pipefail

MODEL="${1:?缺少机型名}"
PROFILE="${2:?缺少 target profile}"
SUBTARGET="${3:?缺少 subtarget}"
REPO="${GITHUB_WORKSPACE:?缺少 GITHUB_WORKSPACE}"
SRC="$REPO/ponwrt"
BIN="bin/targets/airoha/${SUBTARGET}"
cd "$SRC"

group(){ echo "::group::$*"; }
endg(){ echo "::endgroup::"; }

group "下载源码包"
make -j"$(nproc)" download || make -j1 download
endg

group "编译固件 ($MODEL / $SUBTARGET)"
set +e
make -j"$(nproc)" V=s > "$REPO/build-${MODEL}.log" 2>&1
RC=$?
set -e
tail -n 25 "$REPO/build-${MODEL}.log"
if [ "$RC" -ne 0 ]; then
  echo "::error::编译失败，关键错误："
  grep -nE "Error [0-9]|error:|failed to build|No such file|fatal:|Killed" \
    "$REPO/build-${MODEL}.log" | tail -n 60 || true
  echo "::error::末尾 200 行日志："
  tail -n 200 "$REPO/build-${MODEL}.log"
  exit "$RC"
fi
endg

group "校验固件版本标识（不得含 SNAPSHOT）"
RELFILE="$(find "$SRC/build_dir" -maxdepth 5 -type f -path '*/root-airoha*/etc/openwrt_release' 2>/dev/null | head -1)"
if [ -n "$RELFILE" ]; then
  REV_TAG="R$(tr -d '[:space:]' < "$REPO/config/REVISION")"
  cat "$RELFILE"
  grep -q "^DISTRIB_ID='M-OS'$" "$RELFILE" || { echo "::error::DISTRIB_ID 不是 M-OS"; exit 1; }
  grep -q "^DISTRIB_RELEASE='${REV_TAG}'$" "$RELFILE" || { echo "::error::DISTRIB_RELEASE 不是 ${REV_TAG}"; exit 1; }
  grep -q "^DISTRIB_DESCRIPTION='M-OS ${REV_TAG}" "$RELFILE" || { echo "::error::DISTRIB_DESCRIPTION 未包含 M-OS ${REV_TAG}"; exit 1; }
  if grep -q "SNAPSHOT" "$RELFILE"; then
    echo "::error::固件版本仍含 SNAPSHOT"; exit 1
  fi
  echo "固件版本标识校验通过：M-OS ${REV_TAG}"
else
  echo "::warning::未找到 rootfs 的 openwrt_release，跳过版本标识校验"
fi
endg

group "收集产物并按规则重命名"
OUT="$REPO/output/$MODEL"
mkdir -p "$OUT"
find "$BIN" -maxdepth 1 -type f \
  \( -name "*${PROFILE}*sysupgrade*" -o -name "*${PROFILE}*squashfs*" \) \
  -exec cp -v {} "$OUT/" \;
# 兜底：若 profile 名未出现在文件名里，收集该子目标全部 sysupgrade 固件
if [ -z "$(ls -A "$OUT")" ]; then
  find "$BIN" -maxdepth 1 -type f \
    -name "*sysupgrade*" -exec cp -v {} "$OUT/" \;
fi
if [ -z "$(ls -A "$OUT")" ]; then
  echo "::error::未找到 sysupgrade 固件（查找目录：$BIN）"
  exit 1
fi

# 命名规则：arioha-<机型>-R<NN 递加>-B26-<月>-<日>
source "$REPO/scripts/name-firmware.sh"
FWNAME="$(firmware_basename "$MODEL" "$REPO/config/REVISION")"
MAIN="$(find "$OUT" -maxdepth 1 -type f -name '*sysupgrade*.itb' -print -quit)"
[ -n "$MAIN" ] || MAIN="$(find "$OUT" -maxdepth 1 -type f -name '*sysupgrade*' -print -quit)"
if [ -z "$MAIN" ]; then
  echo "::error::未定位到 sysupgrade 主固件"
  exit 1
fi
mv -v "$MAIN" "$OUT/${FWNAME}.itb"
echo "固件名: ${FWNAME}.itb"

{
  echo "固件名:   ${FWNAME}.itb"
  echo "机型:     $MODEL"
  echo "Profile:  $PROFILE"
  echo "子目标:   airoha/$SUBTARGET"
  echo "原始产物: $(basename "$MAIN")"
  SRC_URL="$(git -C "$SRC" remote get-url origin 2>/dev/null | sed -E 's#^https?://github.com/##; s#\.git$##' || true)"
  SRC_HASH="$(git -C "$SRC" log -1 --format='%h %cd' --date=short 2>/dev/null || true)"
  echo "源码:     ${SRC_URL:-ponwrt} ${SRC_HASH}"
  echo "构建:     GitHub Actions run ${GITHUB_RUN_NUMBER:-local}"
} > "$OUT/${FWNAME}-BUILD-INFO.txt"
# 只保留统一命名后的固件与构建信息，避免旧名产物混进 Release
find "$OUT" -maxdepth 1 -type f \
  ! -name "${FWNAME}.itb" ! -name "${FWNAME}-BUILD-INFO.txt" -delete
ls -lh "$OUT"
endg
