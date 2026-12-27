#!/usr/bin/env bash
# 云端构建准备：拉取源码 / 配置 feeds / 注入机型定制 / 内置内核 / 生成 .config
# 由 .github/workflows/build.yml 调用，运行在 GitHub-hosted runner 上。
set -euo pipefail

MODEL="${1:?缺少机型名}"
PROFILE="${2:?缺少 target profile}"
SUBTARGET="${3:-an7581}"
MIHOMO_VERSION="${MIHOMO_VERSION:-v1.19.33}"

REPO="${GITHUB_WORKSPACE:?缺少 GITHUB_WORKSPACE}"
SRC="$REPO/ponwrt"
# CU 定制版开关：由 .github/workflows/build-hg5585f-cu.yml 设置。
# 打开后引入 PassWall feeds、VNT 1.2.16 / EasyTier 源码包，并使用专用 seed。
CU_CUSTOM="${CU_CUSTOM:-0}"
# 默认用正式版种子；测试构建可用 SEED_FILE 指向另一份 .config 种子
if [ "$CU_CUSTOM" = "1" ]; then
  SEED="${SEED_FILE:-$REPO/extra/seed-cu.config}"
else
  SEED="${SEED_FILE:-$REPO/config/seed.config}"
fi

case "$SUBTARGET" in
  an7581|an7583) ;;
  *) echo "::error::不支持的 Airoha 子目标: ${SUBTARGET}"; exit 1 ;;
esac
case "$MODEL:$SUBTARGET" in
  hg5585f-ct:an7581|hg5585f-cu:an7581|xg-040g-md:an7581|xg-140g-md:an7581|xg-040g-mf:an7583|hg5382a:an7581|h3c_hm2004-du:an7581) ;;
  *) echo "::error::机型与 Airoha 子目标不匹配: ${MODEL} / ${SUBTARGET}"; exit 1 ;;
esac

# HG5382A 用户要求：不装 QModem（含短信转发）和打印服务器（p910nd/
# kmod-usb-printer/printer-support）。正式版共用 seed.config，因此在此
# 按机型过滤，不改动 MD/MF 的 QModem/打印功能。
if [ "$MODEL" = "hg5382a" ]; then
  SEED_FILTERED="$(mktemp)"
  grep -vE '^CONFIG_PACKAGE_(.*qmodem.*|.*sms-forwarder.*|.*sms_forwarder.*|.*p910nd.*|.*printer.*|.*qfirehose.*)=' "$SEED" > "$SEED_FILTERED"
  SEED="$SEED_FILTERED"
  echo "HG5382A：已从 seed 过滤 QModem / 短信转发 / 打印服务器"
fi

group(){ echo "::group::$*"; }
endg(){ echo "::endgroup::"; }

# ---------------------------------------------------------------
# 0) 网络抖动防护
# ---------------------------------------------------------------
# 2026-12-27 run 52078167074：runner 到 github.com:443 连接超时 133 秒后
# `fatal: Couldn't connect to server`，主源码 clone 直接终止在第一步，
# 后续所有定制与 Rust 修复都没机会执行。GitHub Actions runner 偶发网络抖动，
# 对主源码 clone 做 3 次重试；失败会留下半成品目录，必须先清掉再试。
cu_git_clone_retry() {
  local url="$1" dst="$2" i
  for i in 1 2 3; do
    echo "git clone 尝试 ${i}/3：${url}"
    if git clone --depth 1 "$url" "$dst"; then
      return 0
    fi
    rm -rf "$dst"
    if [ "$i" -lt 3 ]; then
      echo "::warning::clone 失败，10 秒后重试"
      sleep 10
    fi
  done
  echo "::error::git clone 连续 3 次失败：${url}"
  return 1
}

# ---------------------------------------------------------------
# 1) 主源码
# ---------------------------------------------------------------
# 2026-12-10：切到 qwe-qaq/ponwrt。该 fork 在 pbs05 基线上加入 AN7581 + MT7916
# 的 WED/NPU 硬件加速（内核 990-02 补丁、mt76 130~141、DTS 与 NPU 固件）。
# R09 继续沿用该 pbs05 派生源码，已包含烽火 HG5382A 的 profile、DTS 与升级支持。
# HG5585F 板载 MT7916D，seed.config 需打开 WiFi 包才能真正启用加速。
group "克隆 qwe-qaq/ponwrt（pbs05 派生，含 MT7916 WED/NPU 与 HG5382A）"
cu_git_clone_retry https://github.com/qwe-qaq/ponwrt.git "$SRC"
cd "$SRC"

# R16 版本标识：镜像内 openwrt_release/banner/os-release 的版本从上游
# 默认的 SNAPSHOT 改为本仓库发版号 M-OS R<REVISION>（LuCI 状态页/首页同步生效）
bash "$REPO/scripts/patch-version.sh" "$SRC" "$REPO"

# 出厂默认 LAN IP 写进配置生成器（不使用 uci-defaults）：
#   config_generate 生成固件自带的 /etc/config/network 默认值，新装/重置后
#   LAN 直接就是 192.168.2.1；保留配置升级时 sysupgrade 回写用户的
#   /etc/config/network，config_generate 不参与生成——用户已改的 LAN IP
#   不会被覆盖回默认（修复「升级后网关被重置」）。
CG="$SRC/package/base-files/files/bin/config_generate"
[ -f "$CG" ] || { echo "::error::config_generate 不存在"; exit 1; }
sed -i 's|ipaddr:-"192.168.1.1"|ipaddr:-"192.168.2.1"|' "$CG"
grep -q 'ipaddr:-"192.168.2.1"' "$CG" || {
  echo "::error::config_generate 默认 LAN IP patch 失败"; exit 1; }
echo "config_generate 出厂 LAN IP → 192.168.2.1"

# 编译缓存：dl（源码包）与 ccache（目标文件）放在源码树之外，
# 由 GitHub Actions cache 在构建之间复用。软链给 make 用。
# git clone 出来的目录里没有 dl/.ccache，软链不会覆盖已有内容。
mkdir -p "$REPO/cache/dl" "$REPO/cache/ccache"
[ -e "$SRC/dl" ] || ln -s "$REPO/cache/dl" "$SRC/dl"
[ -e "$SRC/.ccache" ] || ln -s "$REPO/cache/ccache" "$SRC/.ccache"

# 注意：不要改内核 config-6.18 的 CONFIG_WLAN。
# OpenWrt 的无线栈走 package/kernel/mac80211（backports-7.2 独立源码树），
# cfg80211 / mac80211 / mt76 / rtw88 / ath9k 全部 out-of-tree 编译，
# 与 target 内核的 CONFIG_WLAN 无关；官方 ramips 等 target 同样是
# "# CONFIG_WLAN is not set" 却完整支持 USB 无线网卡。
# 强行打开 CONFIG_WLAN 会引入整棵 WLAN_VENDOR_* 新符号，syncconfig
# 在非交互环境下提问失败（ATH5K_PCI (NEW) → Error 1），构建直接中断。
if [ "${KERNEL_WLAN:-0}" = "1" ]; then
  echo "KERNEL_WLAN=1 已废弃：无线驱动由 backports 提供，无需改内核配置，跳过"
fi
endg

# ---------------------------------------------------------------
# 1.5) AES：MF（AN7583）使用 ARMv8 Crypto Extensions 硬件加速；
#      HG5382A / MD（AN7581，Cortex-A53 无 ARMv8 AES CE）使用软件 AES：
#      通用 AES + arm64 AES + NEON/bit-sliced（BS）实现。
#      三者均保留 EIP93 独立加密引擎（由 seed.config 的 kmod 自动选中）。
# ---------------------------------------------------------------
group "配置 AES 加速"
KCFG="target/linux/airoha/${SUBTARGET}/config-6.18"
[ -f "$KCFG" ] || { echo "::error::缺少内核配置 $KCFG"; exit 1; }
set_kconfig(){
  if grep -qE "^# $1 is not set$" "$KCFG"; then
    sed -i "s|^# $1 is not set$|$2|" "$KCFG"
  elif grep -qE "^$1=" "$KCFG"; then
    sed -i "s|^$1=.*|$2|" "$KCFG"
  else
    echo "$2" >> "$KCFG"
  fi
}
if [ "$SUBTARGET" = "an7583" ]; then
  # AN7583: ARMv8 Crypto Extensions 硬件路径 + NEON 软件回退 + XTS 模式。
  for s in CONFIG_CRYPTO_AES_ARM64 CONFIG_CRYPTO_AES_ARM64_BS            CONFIG_CRYPTO_AES_ARM64_CE CONFIG_CRYPTO_AES_ARM64_CE_BLK            CONFIG_CRYPTO_AES_ARM64_CE_CCM CONFIG_CRYPTO_AES_ARM64_NEON_BLK            CONFIG_CRYPTO_GHASH_ARM64_CE CONFIG_CRYPTO_SHA1_ARM64_CE            CONFIG_CRYPTO_SHA256_ARM64 CONFIG_CRYPTO_SHA2_ARM64_CE            CONFIG_CRYPTO_SHA512_ARM64 CONFIG_CRYPTO_XTS; do
    set_kconfig "$s" "${s}=y"
  done
  for s in CONFIG_CRYPTO_AES_ARM64_CE CONFIG_CRYPTO_AES_ARM64_CE_BLK            CONFIG_CRYPTO_AES_ARM64_NEON_BLK CONFIG_CRYPTO_AES_ARM64_BS            CONFIG_CRYPTO_GHASH_ARM64_CE CONFIG_CRYPTO_XTS; do
    grep -qE "^${s}=y$" "$KCFG" || { echo "::error::内核配置未写入 ${s}"; exit 1; }
  done
  echo "MF：ARMv8 Crypto Extensions + NEON 回退 AES 加速已启用"
elif [ "$SUBTARGET" = "an7581" ]; then
  # AN7581: Cortex-A53 有 NEON，但没有 ARMv8 AES Crypto Extensions。
  # 启用 arm64 AES/NEON/BS（比通用 C 快，且 AN7581 可执行），关闭 CE 指令路径。
  for s in CONFIG_CRYPTO_AES CONFIG_CRYPTO_AEAD CONFIG_CRYPTO_AEAD2            CONFIG_CRYPTO_CTR CONFIG_CRYPTO_CCM CONFIG_CRYPTO_GCM            CONFIG_CRYPTO_GHASH CONFIG_CRYPTO_AES_ARM64            CONFIG_CRYPTO_AES_ARM64_NEON_BLK CONFIG_CRYPTO_AES_ARM64_BS            CONFIG_CRYPTO_XTS; do
    set_kconfig "$s" "${s}=y"
  done
  for s in CONFIG_CRYPTO_AES_ARM64_CE CONFIG_CRYPTO_AES_ARM64_CE_BLK            CONFIG_CRYPTO_AES_ARM64_CE_CCM CONFIG_CRYPTO_GHASH_ARM64_CE; do
    set_kconfig "$s" "# ${s} is not set"
    grep -qE "^# ${s} is not set$" "$KCFG" || { echo "::error::HG5382A / MD 软件 AES 配置未写入 ${s}"; exit 1; }
  done
  for s in CONFIG_CRYPTO_AES CONFIG_CRYPTO_AEAD CONFIG_CRYPTO_AES_ARM64            CONFIG_CRYPTO_AES_ARM64_NEON_BLK CONFIG_CRYPTO_AES_ARM64_BS            CONFIG_CRYPTO_XTS; do
    grep -qE "^${s}=y$" "$KCFG" || { echo "::error::HG5382A / MD 缺少软件 AES 配置 ${s}"; exit 1; }
  done
  echo "HG5382A / MD：ARM64/NEON/BS 软件 AES 优化已启用（CE 指令路径关闭）"
fi
grep -E '^CONFIG_CRYPTO_(AES|AEAD|GCM|GHASH|CTR|CCM|XTS)' "$KCFG"
endg

# ---------------------------------------------------------------
# 2) feeds
#    - 标准 feeds 全部沿用官方地址，云端直连即可
#    - ONU 插件用 naoki66/OpenWrt_ONU_CONFIG 取代 pbs05/openwrt-pon-userspace：
#      两者都提供 airoha-ponctl / airoha-pon-daemons / airoha-pon-debug，
#      同时启用会产生同名包冲突
#    - luci-app-openclash / luci-app-cpufreq 由 immortalwrt/luci feed 提供
#    - 正式版不引入 passwall feeds（2026-12-03 移除）；CU 定制版按官方
#      要求把 passwall_packages / passwall_luci 两条 feed 放在顶部，
#      避免 xray-core / sing-box / chinadns-ng 等同名包被 immortalwrt/packages 抢先安装
# ---------------------------------------------------------------
group "写入 feeds.conf"
cat > feeds.conf <<'FEEDS'
src-git packages https://github.com/immortalwrt/packages.git
src-git luci https://github.com/immortalwrt/luci.git
src-git routing https://github.com/openwrt/routing.git
src-git telephony https://github.com/openwrt/telephony.git
src-git video https://github.com/openwrt/video.git
src-git pon_drivers https://github.com/pbs05/openwrt-pon-drivers.git
src-git onu https://github.com/naoki66/OpenWrt_ONU_CONFIG.git;main
src-git qmodem https://github.com/FUjr/QModem.git;main
FEEDS
if [ "$CU_CUSTOM" = "1" ]; then
  sed -i '1i src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main\nsrc-git passwall_luci https://github.com/Openwrt-Passwall/openwrt-passwall.git;main' feeds.conf
  grep -q '^src-git passwall_packages ' feeds.conf && grep -q '^src-git passwall_luci ' feeds.conf || {
    echo "::error::PassWall feeds 写入失败"; exit 1; }
  # Vantage 主题 + 实时仪表盘（anothaDev/luci-theme-vantage 本身就是 OpenWrt feed）
  # 官方支持 "src-git vantage <url>;<tag>" 固定发行版；这里 pin v1.4.0，
  # 与现场已装版本一致，避免每次编译拉到不同版本。无同名包冲突，追加末尾即可。
  cat >> feeds.conf <<'VF'
src-git vantage https://github.com/anothaDev/luci-theme-vantage.git;v1.4.0
VF
  grep -q '^src-git vantage .*;v1\.4\.0$' feeds.conf || {
    echo "::error::Vantage feed 写入失败"; exit 1; }
  # Lucky 3.5.0（gdy666/luci-app-lucky 本身就是标准 OpenWrt feed，
  # 含 lucky 与 luci-app-lucky 两个包目录；编译期从 gdy666/lucky releases
  # 下载架构二进制，仓库不内嵌）。无同名包冲突，追加末尾即可。
  cat >> feeds.conf <<'LF'
src-git lucky https://github.com/gdy666/luci-app-lucky.git;main
LF
  grep -q '^src-git lucky .*;main$' feeds.conf || {
    echo "::error::Lucky feed 写入失败"; exit 1; }
fi
cat feeds.conf
./scripts/feeds update -a
./scripts/feeds install -a
endg

# ---------------------------------------------------------------
# 2.1) CU 定制版：VNT 1.2.16 / EasyTier 源码包注入
#   - VNT 用 lmq8267/luci-app-vnt 的 1.2.16 tag（luci-app-vnt 与 vnt 均 1.2.16）
#   - EasyTier 用官方 EasyTier/luci-app-easytier（version.mk 当前 2.7.0）
#   - 两者都是「下载预编译二进制」型 Makefile，架构为 aarch64，
#     需 kmod-tun（CU seed 已选），LuCI 走 feeds/luci/luci.mk
# ---------------------------------------------------------------
if [ "$CU_CUSTOM" = "1" ]; then
group "集成 VNT 1.2.16 / EasyTier 源码包（CU 定制版）"
VNT_TAG="1.2.16"
ET_VER="2.7.0"
rm -rf /tmp/luci-app-vnt-src /tmp/luci-app-easytier-src
git clone --depth 1 --branch "$VNT_TAG" \
  https://github.com/lmq8267/luci-app-vnt.git /tmp/luci-app-vnt-src || {
  echo "::error::lmq8267/luci-app-vnt tag ${VNT_TAG} 克隆失败"; exit 1; }
git clone --depth 1 https://github.com/EasyTier/luci-app-easytier.git \
  /tmp/luci-app-easytier-src || {
  echo "::error::EasyTier/luci-app-easytier 克隆失败"; exit 1; }

for p in luci-app-vnt vnt; do
  [ -d "/tmp/luci-app-vnt-src/$p" ] || {
    echo "::error::VNT 源码缺少包目录 $p"; exit 1; }
  rm -rf "$SRC/package/$p"
  cp -a "/tmp/luci-app-vnt-src/$p" "$SRC/package/$p"
done
for p in luci-app-easytier easytier; do
  [ -d "/tmp/luci-app-easytier-src/$p" ] || {
    echo "::error::EasyTier 源码缺少包目录 $p"; exit 1; }
  rm -rf "$SRC/package/$p"
  cp -a "/tmp/luci-app-easytier-src/$p" "$SRC/package/$p"
done
# EasyTier 两个 Makefile 都 -include ../version.mk，需放到 package/ 根
cp /tmp/luci-app-easytier-src/version.mk "$SRC/package/version.mk"
grep -q "^EASYTIER_VERSION=${ET_VER}$" "$SRC/package/version.mk" || {
  echo "::warning::EasyTier version.mk 版本已变化（预期 ${ET_VER}），请核对" ; }

# VNT 1.2.16 tag 的 vnt/Makefile 下载路径仍然是老命名：
#   releases/download/1.2.16/vnt-aarch64-unknown-linux-musl-1.2.16.tar.gz（404）
# 官方实际 tag 为 v1.2.16、资产名带 v 前缀，这里精确修正为：
#   releases/download/v1.2.16/vnt-aarch64-unknown-linux-musl-v1.2.16.tar.gz
VNTMK="$SRC/package/vnt/Makefile"
grep -q "^PKG_VERSION:=${VNT_TAG}$" "$VNTMK" || {
  echo "::error::VNT 客户端包版本不是 ${VNT_TAG}"; exit 1; }
python3 - "$VNTMK" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()
old = "releases/download/$(PKG_VERSION)/$(PKG_NAME)-$(APP_ARCH)-$(PKG_VERSION).tar.gz"
new = "releases/download/v$(PKG_VERSION)/$(PKG_NAME)-$(APP_ARCH)-v$(PKG_VERSION).tar.gz"
if old not in t:
    sys.exit("VNT Makefile 下载路径与预期不符，拒绝盲目 patch")
p.write_text(t.replace(old, new))
PY
[ $? -eq 0 ] || { echo "::error::VNT Makefile 下载路径修正失败"; exit 1; }
grep -Fq 'releases/download/v$(PKG_VERSION)/' "$VNTMK" || {
  echo "::error::VNT Makefile 未写入带 v 前缀的下载地址"; exit 1; }

# 编译期下载的两个二进制提前探测，避免白跑数小时后才 404
VNT_URL="https://github.com/vnt-dev/vnt/releases/download/v${VNT_TAG}/vnt-aarch64-unknown-linux-musl-v${VNT_TAG}.tar.gz"
ET_URL="https://github.com/EasyTier/EasyTier/releases/download/v${ET_VER}/easytier-linux-aarch64-v${ET_VER}.zip"
for u in "$VNT_URL" "$ET_URL"; do
  curl -fsIL --retry 2 --connect-timeout 15 "$u" >/dev/null || {
    echo "::error::定制包二进制不可达: $u"; exit 1; }
  echo "可达: $u"
done
rm -rf /tmp/luci-app-vnt-src /tmp/luci-app-easytier-src
[ -f "$SRC/package/luci-app-vnt/Makefile" ] && [ -f "$SRC/package/vnt/Makefile" ] && \
[ -f "$SRC/package/luci-app-easytier/Makefile" ] && [ -f "$SRC/package/easytier/Makefile" ] || {
  echo "::error::定制包源码未复制完整"; exit 1; }
echo "VNT ${VNT_TAG} / EasyTier ${ET_VER} 源码包已注入并校验下载源"
endg
fi

# ---------------------------------------------------------------
# 2.2) CU 定制：luci-app-tailscale（asvow，luci2 图形界面）
#   - 官方 immortalwrt/luci 无此包。第三方 asvow/luci-app-tailscale 的仓库
#     根目录就是包目录（Makefile 在根），不是 feeds.conf 的 src-git 结构：
#     若强行写成 src-git，feeds update 的 include/scan.mk 会把 <feed>/Makefile
#     按 feed 名扫描成一个包，与 immortalwrt/packages 的 net/tailscale 撞名，
#     且 feeds install 只认 <feed>/<pkg>/Makefile。故按上游 README 的构建说明
#     clone 到 package/luci-app-tailscale（与 2.1 段 VNT/EasyTier 同一注入方式），
#     效果等同于「加 feed」，但不会污染 feeds.conf 与 DEAD_FEEDS 清单。
#   - 上游 README 第 1 步要求：先删掉 net/tailscale Makefile 自带的
#     /etc/init.d/tailscale 与 /etc/config/tailscale 安装项（含 conffiles 声明），
#     改用 luci-app 的 root/ 下同名文件，否则 APK/IPK 打包时两包文件冲突。
# ---------------------------------------------------------------
if [ "$CU_CUSTOM" = "1" ]; then
group "集成 luci-app-tailscale（CU 定制版）"
TSL_TAG="v1.2.6"
TSL_SHA="534eb3f3acba24dac4e6fee9fa33049b004ef121"
rm -rf /tmp/luci-app-tailscale-src
git clone --depth 1 --branch "$TSL_TAG" \
  https://github.com/asvow/luci-app-tailscale.git /tmp/luci-app-tailscale-src || {
  echo "::error::asvow/luci-app-tailscale tag ${TSL_TAG} 克隆失败"; exit 1; }
[ "$(git -C /tmp/luci-app-tailscale-src rev-parse HEAD)" = "$TSL_SHA" ] || {
  echo "::error::luci-app-tailscale tag ${TSL_TAG} 内容已变化，请核对后更新 pin"; exit 1; }
[ -f /tmp/luci-app-tailscale-src/Makefile ] || {
  echo "::error::luci-app-tailscale 源码缺少根 Makefile"; exit 1; }
rm -rf "$SRC/package/luci-app-tailscale"
cp -a /tmp/luci-app-tailscale-src "$SRC/package/luci-app-tailscale"
rm -rf "$SRC/package/luci-app-tailscale/.git"
grep -q "^LUCI_DEPENDS:=+tailscale$" "$SRC/package/luci-app-tailscale/Makefile" || {
  echo "::error::luci-app-tailscale 依赖声明变化，请核对"; exit 1; }
# 让位：net/tailscale 不再安装自带的 init.d / config，由 luci-app 提供
TSMK="$SRC/feeds/packages/net/tailscale/Makefile"
[ -f "$TSMK" ] || { echo "::error::找不到 immortalwrt net/tailscale Makefile"; exit 1; }
python3 - "$TSMK" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
lines = p.read_text().splitlines(True)
drop = [l for l in lines if "/etc/init.d/tailscale" in l or "/etc/config/tailscale" in l]
# 预期 3 行：conffiles 声明、init.d 安装、config 安装
if len(drop) != 3:
    sys.exit("预期剔除 3 行 init.d/config 冲突项，实际 %d 行，拒绝盲目 patch" % len(drop))
p.write_text("".join(l for l in lines if l not in drop))
PY
[ $? -eq 0 ] || { echo "::error::net/tailscale init.d/config 冲突项清理失败"; exit 1; }
! grep -q "/etc/init.d/tailscale" "$TSMK" || { echo "::error::init.d 冲突项仍在"; exit 1; }
! grep -q "/etc/config/tailscale" "$TSMK" || { echo "::error::config 冲突项仍在"; exit 1; }
[ -f "$SRC/package/luci-app-tailscale/root/etc/init.d/tailscale" ] && \
[ -f "$SRC/package/luci-app-tailscale/root/etc/config/tailscale" ] || {
  echo "::error::luci-app-tailscale 缺少替代的 init.d/config"; exit 1; }
echo "luci-app-tailscale ${TSL_TAG} 已注入，net/tailscale 自带 init.d/config 已让位"
rm -rf /tmp/luci-app-tailscale-src
endg
fi

# ---------------------------------------------------------------
# 2.4) OAF：把应用端源码和独立特征库复制进构建树
#   - package/OpenAppFilter：appfilter / luci-app-oaf / kmod-oaf
#   - package/oaf-feature：独立 feature.bin（不塞进 appfilter 包）
#   三个机型（HG5382A/an7581、MD/an7581、MF/an7583）共用，内核模块按各自 target 重新编译
# ---------------------------------------------------------------
group "集成 OAF 源码与独立特征库"
# PonWrt/onu feed 自带旧版 appfilter（6.x/v2.0），会与本地 7.0.3 冲突。
# 注意：feed 里的目录名是 open-app-filter，但 Makefile 的 PKG_NAME 是 appfilter；
# 只按 appfilter 名字删会漏掉它，导致固件装进旧版 oafd（没有 import_feature）。
# 三个名字都清理，并复查 feed 中不再存在这些包目录/符号链接。
for name in appfilter open-app-filter luci-app-oaf; do
  find "$SRC/package/feeds" -maxdepth 4 -name "$name" -prune -exec rm -rf {} + 2>/dev/null || true
done
if find "$SRC/package/feeds" -maxdepth 4 \
    \( -name appfilter -o -name open-app-filter -o -name luci-app-oaf \) \
    -print -quit | grep -q .; then
  echo "::error::feed 中仍有旧 OAF 包（appfilter/open-app-filter/luci-app-oaf）"; exit 1
fi

for p in OpenAppFilter oaf-feature luci-theme-myos-new; do
  [ -d "$REPO/package/$p" ] || { echo "::error::仓库缺少 package/$p"; exit 1; }
  rm -rf "$SRC/package/$p"
  cp -a "$REPO/package/$p" "$SRC/package/$p"
done

grep -q '^PKG_VERSION:=7.0.3$' "$SRC/package/OpenAppFilter/open-app-filter/Makefile" || {
  echo "::error::本地 appfilter 不是 7.0.3"; exit 1; }
grep -q '^PKG_RELEASE:=11$' "$SRC/package/OpenAppFilter/open-app-filter/Makefile" || {
  echo "::error::本地 appfilter 不是 r11"; exit 1; }
[ -f "$SRC/package/luci-theme-myos-new/Makefile" ] || {
  echo "::error::MYOS-NEW 主题源码未复制完整"; exit 1; }
[ -f "$SRC/package/OpenAppFilter/oaf/src/fwx_client.c" ] || {
  echo "::error::OAF 内核源码未复制完整"; exit 1; }
grep -q 'fwx_is_lan_dev' "$SRC/package/OpenAppFilter/oaf/src/fwx_client.c" || {
  echo "::error::OAF 内核模块缺少 FORWARD 方向修复"; exit 1; }
python3 "$REPO/scripts/check-oaf-interface.py" \
  "$SRC/package/OpenAppFilter/open-app-filter/src/fwx_ubus.c" \
  "$SRC/package/OpenAppFilter/luci-app-oaf/luasrc/controller/oaf_feature.lua"
if grep -q 'libcurl' "$SRC/package/OpenAppFilter/open-app-filter/Makefile"; then
  echo "::error::appfilter 仍依赖 libcurl（应离线导入特征库）"; exit 1
fi
[ ! -e "$SRC/package/OpenAppFilter/open-app-filter/files/feature.bin" ] || {
  echo "::error::appfilter 包不应内嵌 feature.bin"; exit 1; }
grep -q 'data-tab="tab-import"' "$SRC/package/OpenAppFilter/luci-app-oaf/luasrc/view/oaf/feature.htm" || {
  echo "::error::LuCI 缺少导入特征库标签"; exit 1; }
FEATURE_SHA="$(sha256sum "$SRC/package/oaf-feature/files/feature.bin" | awk '{print $1}')"
[ "$FEATURE_SHA" = "35510fdf74824200b57865299705ac37b18b0d0a5998704d3b938dc10f9bd865" ] || {
  echo "::error::特征库 SHA256 不匹配: $FEATURE_SHA"; exit 1; }
echo "OAF 源码已注入；特征库 887 应用，sha256=$FEATURE_SHA"
endg

# ---------------------------------------------------------------
# 2.4b) VirtualHere USB Server 在线版（CU 定制专属）
#   自建 GPL 包 package/vhusbd-online/：Makefile + init + UCI + 在线下载器。
#   仓库与固件均不含闭源 vhusbd 二进制（VirtualHere 官方对 GitHub 上
#   luci-app-virtualhere 发起过覆盖 342 个仓库网络的 DMCA 下架）；
#   首次启用时 /usr/bin/vhusbd-online 从官网下载 vhusbdarm64 到 /usr/bin。
#   出厂默认 enabled=0，不下载、不监听 7575、不预置防火墙放行。
# ---------------------------------------------------------------
if [ "$CU_CUSTOM" = "1" ]; then
group "集成 VirtualHere USB Server 在线版"
VH="vhusbd-online"
[ -d "$REPO/package/$VH" ] || { echo "::error::仓库缺少 package/$VH"; exit 1; }
rm -rf "$SRC/package/$VH"
cp -a "$REPO/package/$VH" "$SRC/package/$VH"
[ -f "$SRC/package/$VH/Makefile" ] || { echo "::error::vhusbd-online Makefile 未复制"; exit 1; }
for f in vhusbd.conf vhusbd.config vhusbd.init vhusbd-online.sh; do
  [ -f "$SRC/package/$VH/files/$f" ] || { echo "::error::vhusbd-online 缺少 files/$f"; exit 1; }
done
# 严禁把闭源二进制带进构建树/固件
if find "$SRC/package/$VH" -type f -size +100k -print -quit | grep -q .; then
  echo "::error::vhusbd-online 不应内嵌大文件（闭源二进制）"; exit 1
fi
grep -q '^PKG_NAME:=vhusbd-online$' "$SRC/package/$VH/Makefile" || {
  echo "::error::vhusbd-online 包名不符"; exit 1; }
grep -q 'virtualhere.com/sites/default/files/usbserver/vhusbd\$arch' \
  "$SRC/package/$VH/files/vhusbd-online.sh" || {
  echo "::error::vhusbd-online 官网下载地址缺失"; exit 1; }
grep -q "^	option enabled '0'$" "$SRC/package/$VH/files/vhusbd.config" || {
  echo "::error::vhusbd-online 出厂默认应为禁用"; exit 1; }
sh -n "$SRC/package/$VH/files/vhusbd-online.sh" || {
  echo "::error::vhusbd-online.sh 语法错误"; exit 1; }
sh -n "$SRC/package/$VH/files/vhusbd.init" || {
  echo "::error::vhusbd.init 语法错误"; exit 1; }
echo "VirtualHere 在线版已注入（默认禁用，不含闭源二进制）"
endg
fi

# ---------------------------------------------------------------
# 2.4c) PassWall feed 的 Rust 包机制回退（CU 定制专属，2026-12-22）
#   openwrt-passwall-packages 提交 c64fa3fe（"Ensure compatibility with
#   upstream Rust settings", 2026-12-21）把 shadowsocks-rust 从
#     immortalwrt: feeds/packages/lang/rust/rust-package.mk
#       （强制 --offline；要求源码自带 vendor/ + .cargo/config.toml）
#   但该包 Makefile 仍用上游 codeload 源码 tarball（不含 vendor/），
#   于是 cargo --offline --locked 报
#     error: no matching package named `aes` found
#   → package_compile Error 2 → world Error 2（run 50927553991 失败）。
#   12-22 修法是把 include 回退到 immortalwrt 旧
#   feeds/packages/lang/rust/rust-package.mk（cargo 在线拉 crates，
#   CARGO_HOME=dl/cargo），run 50978665736 成功。
#   但 12-20 / 12-23 immortalwrt/packages 上游 3a9f8b5d42
#   「rust: remove the Rust toolchain」与 ea985e8066「Merge Official Source」
#   删除了整个 lang/rust/ 目录（7 个文件），12-27 编译 run 52068862360
#   在旧文件校验处直接失败。现改为：不动 include 路径（主树新版机制），
#   只在**这一个包**的 Makefile 里覆盖 CARGO_PKG_ARGS，去掉 --offline、
#   保留 --locked，让 cargo 在线拉 crates，效果与 12-19/12-22 成功版一致；
#   不动 feed 版本（sing-box 等更新照常保留），不影响其他 Rust 包。
# ---------------------------------------------------------------
if [ "$CU_CUSTOM" = "1" ]; then
group "修复 PassWall shadowsocks-rust 的 Rust 离线编译"
SS="$SRC/feeds/passwall_packages/shadowsocks-rust/Makefile"
[ -f "$SS" ] || { echo "::error::找不到 $SS"; exit 1; }
[ -f "$SRC/include/rust-package.mk" ] || {
  echo "::error::主源码树缺少 include/rust-package.mk"; exit 1; }
python3 - "$SS" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
anchor = "include $(RUST_MK_DIR)/rust-package.mk"
fix = "CARGO_PKG_ARGS = --locked"
if fix in s:
    print("已修复，跳过")
    sys.exit(0)
if anchor not in s:
    print("feed 未使用 rust-package.mk，跳过（可能上游已修复）")
    sys.exit(0)
# include/rust-package.mk 里 CARGO_PKG_ARGS 用递归展开 (=)，
# 且只在 Build/Compile/Cargo/Default 的 recipe 中求值，故包 Makefile
# 在 include 之后重新赋值即可覆盖掉 --offline。
s = s.replace(
    anchor,
    anchor + "\n# CU 定制：上游源码 tarball 无 vendor/，去掉主树的 --offline\n" + fix,
    1)
open(p, "w", encoding="utf-8").write(s)
print("已覆盖 CARGO_PKG_ARGS（去掉 --offline，保留 --locked）")
PY
grep -qxF 'CARGO_PKG_ARGS = --locked' "$SS" || {
  echo "::error::shadowsocks-rust 未覆盖 CARGO_PKG_ARGS"; exit 1; }
grep -qF 'include $(RUST_MK_DIR)/rust-package.mk' "$SS" || {
  echo "::error::shadowsocks-rust 的 rust-package.mk include 丢失"; exit 1; }
echo "shadowsocks-rust 已改为在线拉 crates（幂等，仅此一包）"
endg
fi

# ---------------------------------------------------------------
# 2.4d) onu feed 的 Rust 包同样去掉 --offline（CU 定制专属，2026-12-27）
#   run 52079838184 编译 58 分钟后唯一失败点：
#     package/feeds/onu/airoha-pon-daemons/compile Error 101
#     cargo install ... --offline --locked
#     error: no matching package named `cmac` found
#     note: offline mode (via `--offline`) ... retry without `--offline`
#   该包 Build/Prepare 只 cp Cargo.toml/Cargo.lock/LICENSE/src，没有
#   vendor/ 与 .cargo/config.toml；主树 include/rust-package.mk 第 43 行
#   `CARGO_PKG_ARGS = $(if $(PKG_SKIP_DOWNLOAD),,--offline)` 仍强制离线。
#   同轮 shadowsocks-rust（2.4c 已修成 --locked）、Rust 工具链、
#   airoha-ponctl 都编过了，故只给这一个包同样覆盖，不动全局机制，
#   也不影响 airoha-ponctl 等离线模式本就能编的包。
# ---------------------------------------------------------------
if [ "$CU_CUSTOM" = "1" ]; then
group "修复 onu feed airoha-pon-daemons 的 Rust 离线编译"
PON="$SRC/feeds/onu/airoha-pon-daemons/Makefile"
[ -f "$PON" ] || { echo "::error::找不到 $PON"; exit 1; }
[ -f "$SRC/include/rust-package.mk" ] || {
  echo "::error::主源码树缺少 include/rust-package.mk"; exit 1; }
python3 - "$PON" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
anchor = "include $(INCLUDE_DIR)/rust-package.mk"
fix = "CARGO_PKG_ARGS = --locked"
if fix in s:
    print("已修复，跳过")
    sys.exit(0)
if anchor not in s:
    print("feed 未使用 rust-package.mk，跳过（可能上游已修复）")
    sys.exit(0)
# 与 2.4c 同理：include 里 CARGO_PKG_ARGS 是递归展开 (=)，
# 包 Makefile 在 include 之后重新赋值即可覆盖掉 --offline。
s = s.replace(
    anchor,
    anchor + "\n# CU 定制：源码无 vendor/，去掉主树的 --offline\n" + fix,
    1)
open(p, "w", encoding="utf-8").write(s)
print("已覆盖 CARGO_PKG_ARGS（去掉 --offline，保留 --locked）")
PY
grep -qxF 'CARGO_PKG_ARGS = --locked' "$PON" || {
  echo "::error::airoha-pon-daemons 未覆盖 CARGO_PKG_ARGS"; exit 1; }
grep -qF 'include $(INCLUDE_DIR)/rust-package.mk' "$PON" || {
  echo "::error::airoha-pon-daemons 的 rust-package.mk include 丢失"; exit 1; }
echo "airoha-pon-daemons 已改为在线拉 crates（幂等，仅此一包）"
endg
fi

# ---------------------------------------------------------------
# 2.5a) 主题策略（R12）：移植 MYOS-NEW 通用 UI 面板，作为默认主题；
#       Argon 保留为回退（不删除 feed 包）。MYOS-NEW 的 99-myos-new
#       uci-defaults 会在首启注册并选中 /luci-static/myos-new。
# ---------------------------------------------------------------
group "主题策略：默认 MYOS-NEW UI 面板（Argon 回退）"
grep -q "CONFIG_PACKAGE_luci-theme-argon=y" "$SEED" || {
  echo "::error::seed 缺少 luci-theme-argon（回退主题包）"; exit 1; }
grep -q "CONFIG_PACKAGE_luci-theme-myos-new=y" "$SEED" || {
  echo "::error::seed 缺少 luci-theme-myos-new（MYOS UI 面板）"; exit 1; }
echo "默认主题：MYOS-NEW；Argon 回退"
endg

# ---------------------------------------------------------------
# 2.5b) ddnsto 内网穿透已按用户要求移除（2026-12-03）：
#       不再下载离线 ipk，不再生成首启安装脚本。
# ---------------------------------------------------------------

# ---------------------------------------------------------------
# 2.5c) 上网时间控制（luci-app-accesscontrol）与微信推送（wechatpush）
#       已按用户要求移除（2026-12-03）：不再 clone 拷入 accesscontrol，
#       wechatpush 虽在 immortalwrt/luci feed 中但不再选中。
# ---------------------------------------------------------------

# ---------------------------------------------------------------
# 2.7) luci-app-airoha-npu 覆盖为 rchen14b 版（带 CPU PLL 超频）
#      feeds 里的同名包为 naoki66 版，CPU 超频能力不明；rchen14b 版
#      （v1.0.1）明确带 AIROHA_OC_MAX_MHZ 上限配置 + devmem PLL 直写
#      （500-1600MHz，与 ATF BL31 en7523_armpll_set 同法），
#      AN7581/AN7583 双 SoC 检测（compatible 优先，chip-id 回退），
#      与个人版同源。package/ 目录优先级高于 feeds，直接同名覆盖。
# ---------------------------------------------------------------
group "覆盖 luci-app-airoha-npu 为 rchen14b 版 (PLL 超频)"
NPU_DIR="$SRC/package/luci-app-airoha-npu"
rm -rf /tmp/airoha-npu-src "$NPU_DIR"
git clone --depth 1 https://github.com/rchen14b/luci-app-airoha-npu.git /tmp/airoha-npu-src || {
  echo "::error::rchen14b/luci-app-airoha-npu 克隆失败"; exit 1; }
mkdir -p "$NPU_DIR"
cp -a /tmp/airoha-npu-src/. "$NPU_DIR/"
rm -rf /tmp/airoha-npu-src
# 确认后端带超频实现（AIROHA_OC_MAX_MHZ 上限配置 + devmem PLL 写入）
grep -q 'AIROHA_OC_MAX_MHZ' "$NPU_DIR/root/usr/libexec/rpcd/luci.airoha_npu" || {
  echo "::error::该版本不含 CPU 超频实现（AIROHA_OC_MAX_MHZ），请检查仓库"
  exit 1
}
grep -q 'devmem' "$NPU_DIR/root/usr/libexec/rpcd/luci.airoha_npu" || {
  echo "::error::该版本后端缺 devmem 超频路径，请检查仓库"
  exit 1
}
echo "luci-app-airoha-npu 已覆盖为 rchen14b 版（含 PLL 超频 500-1600MHz）"
# 注入中文翻译（rchen14b 上游只有西语 po）：po/zh_Hans 使构建系统生成
# luci-i18n-airoha-npu-zh-cn 包（seed 显式 =y，与 wol/smartdns 同模式）。
mkdir -p "$NPU_DIR/po/zh_Hans" "$NPU_DIR/luci-app-airoha-npu/po/zh_Hans"
cp "$REPO/extra/files/npu-zh.po" "$NPU_DIR/po/zh_Hans/luci-app-airoha-npu.po"
cp "$REPO/extra/files/npu-zh.po" "$NPU_DIR/luci-app-airoha-npu/po/zh_Hans/luci-app-airoha-npu.po"
grep -q 'msgstr "CPU 频率"' "$NPU_DIR/po/zh_Hans/luci-app-airoha-npu.po" || {
  echo "::error::npu 中文 po 注入失败"; exit 1; }
echo "luci-app-airoha-npu 中文翻译已注入"
endg

# ---------------------------------------------------------------
# 3) 机型定制（OpenWrt files/ overlay，直接编进 rootfs）
# ---------------------------------------------------------------
group "注入机型定制 ($MODEL)"
OVL="$SRC/files"
mkdir -p "$OVL/etc/uci-defaults" "$OVL/etc/config"

# ---------------------------------------------------------------
# 3.0 静态配置文件化：原 uci-defaults 里的纯配置项（luci 主题语言 / 时区 /
#     NPU 卸载 / dnsmasq 缓存）改为从源树复制包默认 config 后增量修改，
#     以 files 覆盖进 rootfs —— 首启即终态，彻底消除 uci-defaults 并行
#     commit race；运行时逻辑类脚本（wifi/zte-wan/lan25g/qmodem/smsf）
#     仍保留 uci-defaults。每步带校验，失败即中断构建。
# ---------------------------------------------------------------
group "静态配置文件化（luci / system / firewall / dhcp）"

# 3.0.1 LuCI：简体中文 + MYOS-NEW 默认主题（Argon 保留为回退）
LCFG="$SRC/feeds/luci/modules/luci-base/root/etc/config/luci"
[ -f "$LCFG" ] || { echo "::error::luci-base 默认 config 未找到"; exit 1; }
cp "$LCFG" "$OVL/etc/config/luci"
sed -i "s|option lang 'auto'|option lang 'zh_cn'|; s|option mediaurlbase .*|option mediaurlbase '/luci-static/myos-new'|" "$OVL/etc/config/luci"
grep -q "option lang 'zh_cn'" "$OVL/etc/config/luci" && \
grep -q "mediaurlbase '/luci-static/myos-new'" "$OVL/etc/config/luci" || {
  echo "::error::luci 静态配置生成失败"; exit 1; }

# 3.0.1b CU 定制：出厂默认主题设为 Vantage（静态配置化，首启即终态）
#   Vantage 官方 30_luci-theme-vantage 只在 luci.themes.Vantage 为空时才选中
#   自己，且 uci-defaults 按字母序执行，排序靠后的脚本可能抢占主题（官方
#   INSTALL.md 明确警告）。这里沿用本库 3.0 的静态配置文件化路线：直接把
#   /etc/config/luci 写成终态（mediaurlbase + themes.Vantage 注册），既消除
#   uci-defaults 竞态，也让官方脚本因 new=0 而不再改动。
if [ "$CU_CUSTOM" = "1" ]; then
python3 - "$OVL/etc/config/luci" <<'PY'
import re, sys
p = sys.argv[1]
t = open(p).read()
t, n = re.subn(r"(\toption mediaurlbase ).*", r"\1'/luci-static/vantage'", t, count=1)
if n != 1:
    sys.exit("::error::luci 静态配置 mediaurlbase 替换失败")
if "option Vantage '/luci-static/vantage'" not in t:
    m = re.search(r"config internal 'themes'\n", t)
    if not m:
        sys.exit("::error::luci 静态配置缺少 themes 段")
    t = t[:m.end()] + "\toption Vantage '/luci-static/vantage'\n" + t[m.end():]
open(p, "w").write(t)
PY
[ $? -eq 0 ] || { echo "::error::Vantage 出厂主题静态配置 patch 失败"; exit 1; }
grep -q "option mediaurlbase '/luci-static/vantage'" "$OVL/etc/config/luci" && \
grep -q "option Vantage '/luci-static/vantage'" "$OVL/etc/config/luci" || {
  echo "::error::Vantage 出厂主题静态配置校验失败"; exit 1; }
fi

# 3.0.2 system：Asia/Shanghai + 国内 NTP + hostname 固化机型名（替代 99-timezone）
#   源树没有静态 system config——它和 network 一样由 config_generate 在
#   构建 rootfs 时生成，因此这里直接 patch config_generate 的出厂默认值
#   （与 LAN IP 的 patch 方案同构），出厂即终态。
CGF="$SRC/package/base-files/files/bin/config_generate"
[ -f "$CGF" ] || { echo "::error::config_generate 未找到"; exit 1; }
sed -i \
  -e "s|set system.@system\[-1\].hostname='ponwrt'|set system.@system[-1].hostname='$MODEL'|" \
  -e "s|set system.@system\[-1\].timezone='GMT0'|set system.@system[-1].timezone='CST-8'|" \
  -e "s|set system.@system\[-1\].zonename='UTC'|set system.@system[-1].zonename='Asia/Shanghai'|" \
  -e "s|add_list system.ntp.server='time.apple.com'|add_list system.ntp.server='ntp.aliyun.com'|" \
  -e "s|add_list system.ntp.server='time1.google.com'|add_list system.ntp.server='ntp.tencent.com'|" \
  -e "s|add_list system.ntp.server='time.cloudflare.com'|add_list system.ntp.server='cn.pool.ntp.org'|" \
  -e "s|add_list system.ntp.server='pool.ntp.org'|add_list system.ntp.server='time.ustc.edu.cn'|" \
  "$CGF"
grep -q "hostname='$MODEL'" "$CGF" && grep -q "timezone='CST-8'" "$CGF" && \
grep -q "zonename='Asia/Shanghai'" "$CGF" && grep -q "ntp.aliyun.com" "$CGF" || {
  echo "::error::config_generate system 默认值 patch 失败"; exit 1; }

# 3.0.3 firewall：NPU 硬件流卸载默认开启（替代 95-npu-offload）
#   上游 firewall.config 已自带 flow_offloading=1（软件卸载默认开），只补
#   硬件卸载开关；真实源文件是 files/firewall.config（由包 Makefile 拷成
#   /etc/config/firewall），files 覆盖同名文件即生效。
FWF="$SRC/package/network/config/firewall/files/firewall.config"
[ -f "$FWF" ] || { echo "::error::firewall 默认 config 未找到"; exit 1; }
python3 - "$FWF" "$OVL/etc/config/firewall" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
if "flow_offloading_hw" in t:
    open(sys.argv[2], "w").write(t)
    sys.exit(0)
t2, n = re.subn(r"(\toption flow_offloading\t1\n)",
                "\\1\toption flow_offloading_hw\t1\n", t, count=1)
if n != 1:
    sys.exit(1)
open(sys.argv[2], "w").write(t2)
PY
[ $? -eq 0 ] || { echo "::error::firewall 静态配置生成失败"; exit 1; }
grep -q "flow_offloading_hw" "$OVL/etc/config/firewall" || {
  echo "::error::firewall flow_offloading_hw 校验失败"; exit 1; }

# 3.0.3b CU 定制：LAN4 从 LAN 桥移出，改为第二 WAN（pon0 保留为第一 WAN）
#   上游 02_network 的 fiberhome,hg5585f-cu 分支把 4 个电口全给 LAN、pon0 给 WAN：
#     ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" "pon0"
#   本定制版改成 "lan1 lan2 lan3" "pon0"，再用 ucidef_set_interface 追加
#   wan2(lan4, dhcp, metric 20)。config_generate 会遍历 board.json 的 network
#   对象生成 /etc/config/network（dhcp 分支会自动带出 wan26 dhcpv6），与 3.0
#   的「静态配置文件化 / 首启即终态」一致；不动 DTS 与 01_leds，lan4 面板灯
#   仍绑 netdev "lan4"，照常亮，只是变成第二 WAN 的链路灯。
#   metric 20 让 wan(pon0) 保持主默认路由，避免两条同 metric 默认路由冲突。
NWF="$SRC/target/linux/airoha/an7581/base-files/etc/board.d/02_network"
[ -f "$NWF" ] || { echo "::error::02_network 未找到"; exit 1; }
python3 - "$NWF" <<'PY'
import sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines(keepends=True)
# 只在 fiberhome,hg5585f-cu) case 块内替换，避免误伤 CT/HG5382A 的同名接口行
start = next((i for i, l in enumerate(lines) if l.strip() == "fiberhome,hg5585f-cu)"), None)
if start is None:
    sys.exit("::error::02_network 缺少 CU case 块")
# CU 分支内还有 case "$VARIANT" 的内层 ";;"，必须先越过 esac 再找外层 ";;"
esac = next((i for i in range(start + 1, len(lines)) if lines[i].strip() == "esac"), None)
if esac is None:
    sys.exit("::error::CU case 块缺少内层 esac")
end = next((i for i in range(esac + 1, len(lines)) if lines[i].strip() == ";;"), None)
if end is None:
    sys.exit("::error::CU case 块未闭合")
block = lines[start:end]
old_std = 'ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" "pon0"'
old_sfp = 'ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4 lan5 lan6" "pon0"'
if sum(old_std in l for l in block) != 1 or sum(old_sfp in l for l in block) != 1:
    sys.exit("::error::CU case 块接口行数量异常")
add = '\t\t\t\tucidef_set_interface "wan2" device "lan4" protocol "dhcp" metric "20"\n'
out = []
for l in block:
    if old_std in l:
        out.append(l.replace('"lan1 lan2 lan3 lan4"', '"lan1 lan2 lan3"'))
        out.append(add)
    elif old_sfp in l:
        out.append(l.replace('"lan1 lan2 lan3 lan4 lan5 lan6"', '"lan1 lan2 lan3 lan5 lan6"'))
        out.append(add)
    else:
        out.append(l)
text = "".join(lines[:start] + out + lines[end:])
if text.count('ucidef_set_interface "wan2" device "lan4"') != 2:
    sys.exit("::error::wan2 注入数量异常")
# CT/HG5382A 的标准分支仍在，确认没有误改其它机型
if old_std not in text:
    sys.exit("::error::其它机型接口行被误改")
open(p, "w", encoding="utf-8").write(text)
PY
[ $? -eq 0 ] || { echo "::error::02_network CU 双 WAN patch 失败"; exit 1; }
grep -c 'ucidef_set_interface "wan2" device "lan4"' "$NWF" | grep -qx 2 || {
  echo "::error::wan2 注入数量校验失败"; exit 1; }
echo "CU 双 WAN：LAN=lan1 lan2 lan3 / wan=pon0 / wan2=lan4(dhcp,metric 20)"

# 把 wan2 与 dhcpv6 自动生成的 wan26 并入 wan zone（否则第二 WAN 无 masq/转发）
FWOUT="$OVL/etc/config/firewall"
python3 - "$FWOUT" <<'PY'
import re, sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
if "'wan2'" in t:
    sys.exit(0)  # 幂等
m = re.search(r"(\tlist\s+network\s+'wan6'\n)", t)
if not m:
    sys.exit("::error::firewall wan zone 缺少 wan6 锚点")
add = "\tlist   network\t\t'wan2'\n\tlist   network\t\t'wan26'\n"
open(p, "w", encoding="utf-8").write(t[:m.end()] + add + t[m.end():])
PY
[ $? -eq 0 ] || { echo "::error::firewall wan2/wan26 注入失败"; exit 1; }
grep -q "'wan2'" "$FWOUT" && grep -q "'wan26'" "$FWOUT" || {
  echo "::error::firewall wan2/wan26 校验失败"; exit 1; }

# 3.0.3c CU 定制：把 WiFi EEPROM 公版编进 rootfs（无线修补）
#   刷机后 iw phy 无输出 / LuCI 无「无线」页的根因是缺
#   /lib/firmware/mediatek/mt7916_eeprom.bin。wifi/mt7916_eeprom.bin 由 5 份
#   同平台逐台校准数据生成（最典型样本 + 13 字节设备唯一字段清零），详见
#   wifi/README.md。通过 OpenWrt files/ overlay 覆盖进 rootfs，首启即存在；
#   带来源 / 大小 / magic / SHA256 与落地后二次校验，防止错误产物编进固件。
EEPROM_SRC="$REPO/wifi/mt7916_eeprom.bin"
EEPROM_DST="$OVL/lib/firmware/mediatek/mt7916_eeprom.bin"
EEPROM_SHA="2d390674714ff3aaa9b5ff7c3c0b22a20b08f9416be0207ad177a6e93304dabe"
[ -f "$EEPROM_SRC" ] || { echo "::error::WiFi EEPROM 公版缺失: $EEPROM_SRC"; exit 1; }
python3 - "$EEPROM_SRC" "$EEPROM_SHA" <<'PY'
import hashlib, struct, sys
p, want = sys.argv[1], sys.argv[2]
d = open(p, "rb").read()
if len(d) != 4096:
    sys.exit("::error::WiFi EEPROM 公版大小不是 4096 B")
if struct.unpack_from("<H", d)[0] != 0x7916:
    sys.exit("::error::WiFi EEPROM 公版 magic 不是 0x7916")
got = hashlib.sha256(d).hexdigest()
if got != want:
    sys.exit("::error::WiFi EEPROM 公版 SHA256 不匹配: " + got)
PY
[ $? -eq 0 ] || { echo "::error::WiFi EEPROM 公版校验失败"; exit 1; }
mkdir -p "$(dirname "$EEPROM_DST")"
install -m 0644 "$EEPROM_SRC" "$EEPROM_DST"
python3 - "$EEPROM_DST" "$EEPROM_SHA" <<'PY'
import hashlib, sys
if hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest() != sys.argv[2]:
    sys.exit("::error::overlay 内 WiFi EEPROM 公版 SHA256 校验失败")
PY
[ $? -eq 0 ] || { echo "::error::WiFi EEPROM 公版 overlay 注入校验失败"; exit 1; }
echo "WiFi EEPROM 公版已注入 $EEPROM_DST (4096 B, sha256 ${EEPROM_SHA:0:12}…)"

# 3.0.4 dhcp：无需注入——上游 dnsmasq 默认 dhcp.conf 已自带 cachesize 8000
#   （比原 98-dns-cache 配方 2000 更大），保持上游值，不再 files 覆盖。

# ---------------------------------------------------------------
# 3.0.2' 时区/NTP：已由 3.0.2 patch config_generate 实现（出厂默认值），
#       原配方见 99-timezone 删除记录；开机 uci-defaults 不再涉及时区。
# ---------------------------------------------------------------


# 3.4 概览页数据脚本 + 自定义系统块（覆盖 luci-mod-status 10_system.js）
#     数据脚本：cpuinfo（架构+频率，rpcd getCPUInfo）/ cpufreq_real（PLL 直读）/
#     ppeinfo（PPE FOE 表占用）/ tempinfo（CPU 温度——2026-11-28 恢复独立行，
#     只显示一遍；架构行不再拼温度，用户确认保留温度显示）。
#     新增：PPE 行（硬件转发引擎表占用）、CPU 频率行、固件编译时间行（注入）；
#     缺失数据的行动态隐藏，不显示 ?。与个人版 3.1b 同款。
mkdir -p "$OVL/sbin" "$OVL/www/luci-static/resources/view/status/include"
install -m 0755 "$REPO/config/overlay/sbin/cpuinfo"      "$OVL/sbin/cpuinfo"
install -m 0755 "$REPO/config/overlay/sbin/cpufreq_real" "$OVL/sbin/cpufreq_real"
install -m 0755 "$REPO/config/overlay/sbin/ppeinfo"      "$OVL/sbin/ppeinfo"
install -m 0755 "$REPO/config/overlay/sbin/tempinfo"     "$OVL/sbin/tempinfo"
# 全机型 CPU 温度优化（R16a）：cpu-thermal-tuning + 4 档温控守护 + rc.d 自启软链
# 统一由 scripts/install-tuning.sh 安装，见 3.5。

# 3.4a rpcd file ACL 授权：新版 rpcd 的 file 对象按「路径白名单」授权
#     （fnmatch 通配，且先 realpath 解析符号链接再查），LuCI 概览页的
#     fs.read（thermal/PPE/cpufreq sysfs）与 fs.exec（/bin/sh、cpufreq_real）
#     依赖本文件授权；缺失则全部 PermissionError——温度/PPE/频率行不显示的根因。
#     /bin/sh 是 busybox 符号链接，realpath 后为 /bin/busybox，两者都要授权。
mkdir -p "$OVL/usr/share/rpcd/acl.d"
install -m 0644 "$REPO/config/overlay/usr/share/rpcd/acl.d/pon-status.json" \
                "$OVL/usr/share/rpcd/acl.d/pon-status.json"

# 覆盖上游分类，把打印机服务器放到“服务”菜单。
# HG5382A 不装打印服务器，不能把 p910nd 菜单/ACL 覆盖进 rootfs。
if [ "$MODEL" != "hg5382a" ]; then
  mkdir -p "$OVL/usr/share/luci/menu.d"
  install -m 0644 "$REPO/config/overlay/usr/share/luci/menu.d/luci-app-p910nd.json" \
                  "$OVL/usr/share/luci/menu.d/luci-app-p910nd.json"
fi

BUILD_TIME="$(TZ='Asia/Shanghai' date '+%Y-%m-%d %H:%M')"
cat > "$OVL/www/luci-static/resources/view/status/include/10_system.js" <<'JSEOF'
'use strict';
'require baseclass';
'require fs';
'require rpc';
'require uci';

var callGetUnixtime = rpc.declare({
	object: 'luci',
	method: 'getUnixtime',
	expect: { result: 0 }
});

var callLuciVersion = rpc.declare({
	object: 'luci',
	method: 'getVersion'
});

var callSystemBoard = rpc.declare({
	object: 'system',
	method: 'board'
});

var callSystemInfo = rpc.declare({
	object: 'system',
	method: 'info'
});

var callCPUBench = rpc.declare({
	object: 'luci',
	method: 'getCPUBench'
});

var callCPUInfo = rpc.declare({
	object: 'luci',
	method: 'getCPUInfo'
});

var callCPUUsage = rpc.declare({
	object: 'luci',
	method: 'getCPUUsage'
});

var FW_BUILD_TIME = '__BUILD_TIME__';

/* PPE FOE 表解析（逻辑对齐 /sbin/ppeinfo）：
   每行 "<hex idx> <BND|UNB|FIN|INV> ..."，idx 按十六进制解析，
   <8192 → PPE0，<16384 → PPE1（仅 AN7581 双引擎），≥16384 → 共享 DRAM；
   返回形如 "PPE0: 1/37, DRAM: 4/5"（空切片不显示，全空输出 PPE0: 0/0） */
function parsePpeEntries(text) {
	var p0b = 0, p0t = 0, p1b = 0, p1t = 0, db = 0, dt = 0, any = false;
	var lines = String(text || '').split('\n');

	for (var i = 0; i < lines.length; i++) {
		var m = lines[i].trim().match(/^([0-9a-fA-F]+)\s+(BND|UNB|FIN|INV)(\s|$)/);
		if (!m) continue;

		var idx = parseInt(m[1], 16);
		if (isNaN(idx) || idx < 0) continue;

		any = true;
		if (idx < 8192)       { p0t++; if (m[2] == 'BND') p0b++; }
		else if (idx < 16384) { p1t++; if (m[2] == 'BND') p1b++; }
		else                  { dt++;  if (m[2] == 'BND') db++;  }
	}

	/* 表为空但文件可读：对齐脚本行为，报告引擎可用（PPE0: 0/0） */
	if (!any) return 'PPE0: 0/0';

	var parts = [];
	if (p0t > 0) parts.push('PPE0: ' + p0b + '/' + p0t);
	if (p1t > 0) parts.push('PPE1: ' + p1b + '/' + p1t);
	if (dt > 0)  parts.push('DRAM: ' + db + '/' + dt);

	return parts.length ? parts.join(', ') : 'PPE0: 0/0';
}

return baseclass.extend({
	title: _('System'),

	load: function() {
		return Promise.all([
			L.resolveDefault(callSystemBoard(), {}),
			L.resolveDefault(callSystemInfo(), {}),
			L.resolveDefault(callCPUBench(), {}),
			L.resolveDefault(callCPUInfo(), {}),
			L.resolveDefault(callCPUUsage(), {}),
			L.resolveDefault(callLuciVersion(), { revision: _('unknown version'), branch: 'LuCI' }),
			L.resolveDefault(callGetUnixtime(), 0),
			L.resolveDefault(fs.read('/sys/devices/system/cpu/cpufreq/policy0/cpuinfo_cur_freq'), ''),
			L.resolveDefault(fs.read('/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq'), ''),
			L.resolveDefault(fs.read('/sys/devices/system/cpu/cpufreq/cpu0/cpuinfo_cur_freq'), ''),
			L.resolveDefault(fs.exec('/bin/sh', ['-c', '/sbin/cpufreq_real 2>/dev/null']), {}),
			L.resolveDefault(fs.read('/sys/class/thermal/thermal_zone0/temp'), ''),
			L.resolveDefault(fs.read('/sys/kernel/debug/ppe/entries'), ''),
			uci.load('system')
		]);
	},

	render: function(data) {
		var boardinfo   = data[0],
		    systeminfo  = data[1],
		    cpubench    = data[2],
		    cpuinfo     = data[3],
		    cpuusage    = data[4],
		    luciversion = data[5],
		    unixtime    = data[6],
		    freqk1      = parseInt(data[7], 10),
		    freqk2      = parseInt(data[8], 10),
		    freqk3      = parseInt(data[9], 10),
		    freqk0      = (L.isObject(data[10]) && typeof data[10].stdout == 'string') ? parseInt(data[10].stdout, 10) : 0,
		    tempk       = parseInt(data[11], 10) || 0,
		    ppeRaw      = (typeof data[12] == 'string') ? data[12] : '';

		luciversion = luciversion.branch + ' ' + luciversion.revision;

		var datestr = null;

		if (unixtime) {
			var date = new Date(unixtime * 1000),
				zn = uci.get('system', '@system[0]', 'zonename')?.replaceAll(' ', '_') || 'UTC',
				ts = uci.get('system', '@system[0]', 'clock_timestyle') || 0,
				hc = uci.get('system', '@system[0]', 'clock_hourcycle') || 0;

			datestr = new Intl.DateTimeFormat(undefined, {
				dateStyle: 'medium',
				timeStyle: (ts == 0) ? 'long' : 'full',
				hourCycle: (hc == 0) ? undefined : hc,
				timeZone: zn
			}).format(date);
		}

		/* CPU 频率：优先 /sbin/cpufreq_real（PLL 寄存器直读真值——含 NPU 页的
		   PLL 直写超频，cpufreq sysfs 感知不到），sysfs 兜底，再兜底 cpuinfo
		   输出解析（格式 "…x 4 (1300MHz)"，rpcd 产物，必有） */
		var freqk = freqk0 || freqk1 || freqk2 || freqk3 || 0,
		    freqstr = null;

		if (freqk > 0) {
			freqstr = (freqk >= 1000000) ? '%.2f GHz'.format(freqk / 1000000) : '%d MHz'.format(Math.round(freqk / 1000));
		} else {
			var mf = (typeof cpuinfo.cpuinfo == 'string' ? cpuinfo.cpuinfo : '').match(/\((\d+)\s*MHz/);

			if (mf && parseInt(mf[1], 10) > 0)
				freqstr = (parseInt(mf[1], 10) >= 1000) ? '%.2f GHz'.format(parseInt(mf[1], 10) / 1000) : '%d MHz'.format(mf[1]);
		}

		/* PPE：直读 debugfs FOE 表（fs.read 通道走 ACL 路径白名单授权），
		   前端解析统计。fs.read 失败时 resolveDefault 兜底为空串——空串
		   一律视为读失败隐藏该行，不渲染 0/0 误报（真空表读出的也是空串） */
		var ppestr = ppeRaw ? parsePpeEntries(ppeRaw) : null;

		/* 温度：直读 thermal_zone0（毫摄氏度，cpu-thermal 区）走 fs.read
		   通道，独立一行只显示一遍，架构行不带温度；无效读数整行隐藏 */
		var tempstr = (tempk > 0 && tempk < 150000) ? 'CPU: ' + (tempk / 1000).toFixed(1) + '°C' : null;

		/* 固件编译时间：编译时注入（占位符用 indexOf 检测，避免 sed 误伤本行） */
		var buildstr = (FW_BUILD_TIME && FW_BUILD_TIME.indexOf('BUILD') < 0) ? FW_BUILD_TIME : null;

		var fields = [
			_('Hostname'),         boardinfo.hostname,
			_('Model'),            boardinfo.model + (cpubench.cpubench || ''),
			_('Architecture'),     cpuinfo.cpuinfo || boardinfo.system,
			(tempstr != null) ? _('CPU 温度') : null, tempstr,
			_('Target Platform'),  (L.isObject(boardinfo.release) ? boardinfo.release.target : ''),
			_('Firmware Version'), (L.isObject(boardinfo.release) ? boardinfo.release.description + ' / ' : '') + (luciversion || ''),
			(buildstr != null) ? _('固件编译时间') : null, buildstr,
			_('Kernel Version'),   boardinfo.kernel,
			(freqstr != null) ? _('CPU 频率') : null, freqstr,
			_('Local Time'),       datestr,
			_('Uptime'),           systeminfo.uptime ? '%t'.format(systeminfo.uptime) : null,
			_('Load Average'),     Array.isArray(systeminfo.load) ? '%.2f, %.2f, %.2f'.format(
				systeminfo.load[0] / 65535.0,
				systeminfo.load[1] / 65535.0,
				systeminfo.load[2] / 65535.0
			) : null,
			_('CPU usage (%)'),    cpuusage.cpuusage,
			(ppestr != null) ? _('PPE') : null, ppestr
		];

		/* 行序靠 fields 内联顺序保证（编译时间紧跟固件版本、频率紧跟内核、
		   PPE 殿后），不用 splice——splice 落在奇数位会把 label/value 配对
		   劈开导致整表错位（2026-11-28 修复）；渲染时 value 为 null 的行
		   整行隐藏（缺失数据不显示 ?） */
		var table = E('table', { 'class': 'table' });

		for (var i = 0; i < fields.length; i += 2) {
			if (fields[i + 1] == null)
				continue;

			table.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '33%' }, [ fields[i] ]),
				E('td', { 'class': 'td left' }, [ fields[i + 1] ])
			]));
		}

		return table;
	}
});
JSEOF
# 只替换定义行（^var FW_BUILD_TIME），避免误伤其他引用占位符的逻辑行
sed -i "/^var FW_BUILD_TIME = /s|__BUILD_TIME__|$BUILD_TIME|" "$OVL/www/luci-static/resources/view/status/include/10_system.js"
# 自检：构建日志打印注入结果，未替换或仍含占位符则报错
INJECTED="$(grep -o "FW_BUILD_TIME = '[^']*'" "$OVL/www/luci-static/resources/view/status/include/10_system.js" | head -1)"
echo "BUILD_TIME 注入结果: $INJECTED"
echo "$INJECTED" | grep -q "FW_BUILD_TIME = '20" || { echo "::error::固件编译时间注入失败"; exit 1; }
grep -q "thermal_zone0" "$OVL/www/luci-static/resources/view/status/include/10_system.js" || {
  echo "::error::10_system.js 缺少温度数据源"; exit 1; }
grep -q "debug/ppe/entries" "$OVL/www/luci-static/resources/view/status/include/10_system.js" || {
  echo "::error::10_system.js 缺少 PPE 数据源"; exit 1; }
grep -q "parsePpeEntries" "$OVL/www/luci-static/resources/view/status/include/10_system.js" || {
  echo "::error::10_system.js 缺少 PPE 解析函数"; exit 1; }

# 3.5 / 3.6 R16a 统一调优（CPU 温控 + 网络转发）：
#     - CPU：cpu-thermal-tuning（1.0GHz 限频 + ondemand 保守参数）+ 温控守护
#            4 档压频（0.9/0.8GHz + >=85°C 降到最低可用频点）
#     - 网络：RPS/RFS（动态在线 CPU 掩码、65536 流表）+ XPS + NAPI 预算
#             + conntrack/TCP 缓冲/端口范围 + PPE bind_rate
#     - 全部带 /etc/rc.d 自启软链（修复 R15 前覆盖进 rootfs 但未 enable、开机不生效）
#     - BBR 由 kmod-tcp-bbr 自带 sysctl 落地，fq pacing 由 kmod-sched（sch_fq）提供，
#       net-forward-tuning 在 START=95 二次确认 BBR/fq 并扩 conntrack 哈希桶
bash "$REPO/scripts/install-tuning.sh" "$OVL" "$REPO"

# 3.65 2.5G 口并入 LAN 桥：XG-040G md/mf 的 2.5G RJ45 是独立 GMAC（gdm4），
#     netdev 名为 lan1（EN8811H 2500base-x）。上游 99-default_network 只把
#     eth0（gsw 交换的 1G 口）桥进 br-lan，lan1 未进任何接口 → 有驱动但不通。
#     仅当系统存在 lan1 netdev（即 md/mf）时追加；hg5585f 无 lan1 自动跳过。
cat > "$OVL/etc/uci-defaults/97-lan25g-bridge" <<'LAN25G'
#!/bin/sh
[ -e /sys/class/net/lan1 ] || exit 0
for d in $(uci -q show network | sed -n 's/^network\.\([^.=]*\)=device$/\1/p'); do
  [ "$(uci -q get network.$d.name)" = "br-lan" ] || continue
  case " $(uci -q get network.$d.ports 2>/dev/null) " in
    *" lan1 "*) ;;
    *) uci add_list network.$d.ports='lan1' ;;
  esac
done
uci commit network
exit 0
LAN25G

if [ "$MODEL" != "hg5382a" ]; then
# 3.66 QModem v3.2.0 rpcd 加载链修复：rpcd 分发脚本漏加载 cmds/<vendor>.sh，
#     quectel 专属 cmd_*（型号/制造商/固件版本/温度/电压）函数不存在 →
#     概览页 base_info 只剩 AT端口/连接状态。幂等补丁：已含加载行或 main
#     分支新架构（无 modem_util 引用）自动跳过。
cat > "$OVL/etc/uci-defaults/95-qmodem-rpcd-cmds" <<'RPCDFIX'
RPCD=/usr/libexec/rpcd/qmodem
if [ -f "$RPCD" ] && ! grep -qF 'cmds/${vendor}.sh' "$RPCD"; then
	sed -i 's|^\([[:space:]]*\)\. /usr/share/qmodem/modem_util.sh$|\1. /usr/share/qmodem/modem_util.sh\n\1[ -n "$vendor" ] \&\& [ -f "/usr/share/qmodem/cmds/${vendor}.sh" ] \&\& . "/usr/share/qmodem/cmds/${vendor}.sh"|' "$RPCD"
fi
exit 0
RPCDFIX

# 94.3 短信转发自愈：LuCI 表单对"等于默认值"的选项保存时不写入 UCI
#     （api_type 下拉框 default=webhook，界面显示着但配置里没有），
#     转发器读不到 api_type 就静默跳过实例 → 配了也不转发。
#     开机扫描：启用了但缺 api_type 的实例，按 api_config 特征自动补
#     类型（已有类型的不动，幂等；未启用的示例实例不碰）。
cat > "$OVL/etc/uci-defaults/94-smsf-apitype" <<'SMSF'
#!/bin/sh
[ -f /etc/config/sms_forwarder ] || exit 0
i=0
while uci -q get "sms_forwarder.@sms_forward_instance[$i]" >/dev/null 2>&1; do
  s="sms_forwarder.@sms_forward_instance[$i]"
  if [ "$(uci -q get "$s.enable")" = "1" ] && [ -z "$(uci -q get "$s.api_type")" ]; then
    ac=$(uci -q get "$s.api_config")
    t=""
    case "$ac" in
      *'"bot_token"'*)     t=tgbot ;;
      *'"pushkey"'*)       t=pushdeer ;;
      *'"recipient_uri"'*) t=sip ;;
      *open.feishu.cn*)    t=feishu ;;
      *'"token"'*)         t=serverchan ;;
      *'"webhook_url"'*)   t=webhook ;;
    esac
    [ -n "$t" ] && uci set "$s.api_type=$t"
  fi
  i=$((i+1))
done
uci commit sms_forwarder
exit 0
SMSF
fi

# 3.6 代理/转发 sysctl 与 PPE bind_rate：已由 3.5 的 install-tuning.sh 统一安装
#     （91-net-tuning.conf：TCP 缓冲 16MB / conntrack / NAPI / 端口范围；
#       ppe-tune init：PPE bind_rate 30->2，带 S99 自启软链）。
#     这里只保留 ACL 与调优资产落盘校验。
python3 -m json.tool "$OVL/usr/share/rpcd/acl.d/pon-status.json" >/dev/null 2>&1 || {
  echo "::error::pon-status.json ACL 语法错误"; exit 1; }
grep -q "/sys/kernel/debug/ppe" "$OVL/usr/share/rpcd/acl.d/pon-status.json" || {
  echo "::error::ACL 缺 PPE debugfs 授权"; exit 1; }
grep -q "/bin/busybox" "$OVL/usr/share/rpcd/acl.d/pon-status.json" || {
  echo "::error::ACL 缺 busybox exec 授权"; exit 1; }

# dnsmasq 缓存：上游 dhcp.conf 默认 cachesize 8000（优于旧配方 2000），无需覆盖

# 3.1 登录密码 root（MD5-crypt，失败时用等价的固定 hash 兜底）
ROOT_HASH="$(openssl passwd -1 -salt airoha root 2>/dev/null || true)"
[ -n "$ROOT_HASH" ] || ROOT_HASH='$1$airoha$lzq0xSV6pJiFfzc/JwIoc0'
cat > "$OVL/etc/shadow" <<SHADOW
root:${ROOT_HASH}:0:0:99999:7:::
daemon:*:0:0:99999:7:::
ftp:*:0:0:99999:7:::
network:*:0:0:99999:7:::
nobody:*:0:0:99999:7:::
ntp:*:0:0:99999:7:::
SHADOW

# 3.2 登录 IP 192.168.2.1 —— 已移入 config_generate（clone 段 patch）：
#     出厂默认直接生成在固件 /etc/config/network 里，不再用 uci-defaults；
#     保留配置升级时用户改过的 LAN IP 不会被覆盖回默认。

# 3.3 WiFi：hg5585f 系列与 HM2004-DU，SSID 以机型命名(HG5585F-CT / HM2004-DU ...)，密码八个 8
#     不是 hg5585f/hm2004 的机型(如 xg-040g 系列)则跳过
#     2026-12-27 CU 定制版按用户要求改为 SSID 'Hg100' / 密码 '1%2-3+4×5'：
#     仅 hg5585f-cu 生效，其余机型保持原「机型名 + 八个 8」，不影响正式版 5 机型。
#     密码含 %、+ 与 U+00D7 乘号（UTF-8 两字节），故用 Python 字面替换占位符，
#     不走 sed（避免替换串里的元字符被误解释），落地后再逐项校验。
case "$MODEL" in
  hg5585f-*|h3c_hm2004-du)
    if [ "$MODEL" = "hg5585f-cu" ]; then
      SSID='Hg100'
      WIFI_KEY='1%2-3+4×5'
    else
      SSID="$(printf '%s' "$MODEL" | sed 's/^h3c_hm2004-du$/HM2004-DU/' | tr '[:lower:]' '[:upper:]')"
      WIFI_KEY='88888888'
    fi
cat > "$OVL/etc/uci-defaults/99-wifi" <<'WIFI'
#!/bin/sh
SSID='__SSID__'
WIFI_KEY='__WIFI_KEY__'
[ -s /etc/config/wireless ] || wifi config >/dev/null 2>&1
# 监管域固定 CN（默认 00/US 会让 5G 高信道不可用、EIRP 受限），并解除 radio 禁用
for d in $(uci -q show wireless | sed -n 's/^wireless\.\([^.=]*\)=wifi-device/\1/p'); do
  uci -q set "wireless.$d.country=CN"
  uci -q set "wireless.$d.disabled=0"
done
for s in $(uci -q show wireless | sed -n 's/^wireless\.\([^.=]*\)=wifi-iface/\1/p'); do
  uci -q set "wireless.$s.ssid=$SSID"
  uci -q set "wireless.$s.encryption=psk2"
  uci -q set "wireless.$s.key=$WIFI_KEY"
  uci -q delete "wireless.$s.disabled"
done
if ! uci -q show wireless | grep -q '=wifi-iface'; then
  cat >> /etc/config/wireless <<'UCIWIFI'
config wifi-device 'radio0'
  option type 'mac80211'
  option disabled '0'
config wifi-iface 'default_radio0'
  option device 'radio0'
  option network 'lan'
  option mode 'ap'
  option ssid '__SSID__'
  option encryption 'psk2'
  option key '__WIFI_KEY__'
UCIWIFI
fi
uci -q commit wireless
exit 0
WIFI
    python3 - "$OVL/etc/uci-defaults/99-wifi" "$SSID" "$WIFI_KEY" <<'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
ssid, key = sys.argv[2], sys.argv[3]
s = p.read_text(encoding="utf-8")
assert "__SSID__" in s and "__WIFI_KEY__" in s, "占位符缺失"
s = s.replace("__SSID__", ssid).replace("__WIFI_KEY__", key)
assert "__SSID__" not in s and "__WIFI_KEY__" not in s, "占位符未替换干净"
p.write_text(s, encoding="utf-8")
PY
    grep -q "^SSID='${SSID}'$" "$OVL/etc/uci-defaults/99-wifi" || {
      echo "::error::99-wifi SSID 落地校验失败"; exit 1; }
    grep -qF "WIFI_KEY='${WIFI_KEY}'" "$OVL/etc/uci-defaults/99-wifi" || {
      echo "::error::99-wifi 无线密码落地校验失败"; exit 1; }
    echo "99-wifi 出厂无线：SSID=${SSID} / 密码已按机型落地"
    ;;
esac
# 3.4 默认简体中文 + 默认主题 Argon —— 已由 3.0.1 静态配置文件化
#     （files/etc/config/luci，首启即终态）；Argon 包自带 30- 迁移脚本
#     的写入值与静态文件一致（mediaurlbase=argon），即使后 commit 也幂等，
#     原 99-lang-theme / 30_luci-theme-argon 两个脚本删除，race 根除。
# 3.5 远程访问：ddnsto 已按用户要求移除（2026-12-03），不再生成 99-ddnsto
[ ! -e "$OVL/etc/uci-defaults/99-ddnsto" ] || {
  echo "::error::99-ddnsto 首启脚本不应存在（用户要求不集成 ddnsto）"; exit 1; }

chmod +x "$OVL/etc/uci-defaults/"*
endg

# ---------------------------------------------------------------
# 4) OpenClash 内置核心：Mihomo aarch64 静态二进制 —— 2026-12-27 停用
#    原逻辑：luci-app-openclash 包不含内核，须注入
#    /etc/openclash/core/clash_meta（54.8 MiB 未压缩 / 约 19 MiB 压缩后）。
#    加上 luci-app-openclash 本体 7.95 MiB，共约 27 MiB，是固件超出
#    CU 机型 fit 卷 97.1 MiB 的主要来源之一。
#    CU 定制版按「体积控制」整组移除 OpenClash（代理能力由 PassWall 覆盖），
#    故这里不再下载/注入内核，也省掉一次编译期外网下载。
#    恢复方式：置 INCLUDE_OPENCLASH=1 重跑，并同步加回
#    extra/seed-cu.config 的 CONFIG_PACKAGE_luci-app-openclash=y 与末尾校验循环同名项。
# ---------------------------------------------------------------
group "OpenClash 内核注入（体积控制：默认停用）"
if [ "${INCLUDE_OPENCLASH:-0}" = "1" ]; then
  CORE_URL="https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VERSION}/mihomo-linux-arm64-${MIHOMO_VERSION}.gz"
  if ! curl -fL --retry 3 -o /tmp/mihomo.gz "$CORE_URL"; then
    # 固定版本不可用时，自动从最新 release 里挑选 linux-arm64 的 .gz 资产
    CORE_URL="$(curl -fsSL https://api.github.com/repos/MetaCubeX/mihomo/releases/latest \
      | grep -oE 'https://[^\"]*mihomo-linux-arm64-[^\"]*\.gz' | head -1 || true)"
    if [ -z "$CORE_URL" ]; then
      echo "::error::无法定位 Mihomo arm64 内核"
      exit 1
    fi
    curl -fL --retry 3 -o /tmp/mihomo.gz "$CORE_URL"
  fi
  gunzip -f /tmp/mihomo.gz
  mkdir -p "$OVL/etc/openclash/core"
  install -m 0755 /tmp/mihomo "$OVL/etc/openclash/core/clash_meta"
  file "$OVL/etc/openclash/core/clash_meta"
else
  echo "跳过 Mihomo 内核注入（INCLUDE_OPENCLASH 未开启，固件不含 OpenClash）"
  [ ! -e "$OVL/etc/openclash/core/clash_meta" ] || {
    echo "::error::仍存在 clash_meta，体积控制失效"; exit 1; }
fi
endg

# ---------------------------------------------------------------
# 5) 预置源码包：tools/mkimage 与 uboot-envtools 需要 u-boot 源码，
#    部分上游老站响应很慢，优先直取官方源，失败时回退到项目 GitHub 镜像并重算校验值
# ---------------------------------------------------------------
group "预置 u-boot / openssl 源码"
mkdir -p dl
UB="dl/u-boot-2026.10.tar.bz2"
if ! curl -fL --connect-timeout 15 --max-time 180 --retry 1 \
      "https://git.u-boot-project.org/u-boot/u-boot/-/releases/v2026.10/downloads/u-boot-2026.10.tar.bz2" \
      -o "$UB"; then
  TMP="$(mktemp -d)"
  curl -fL --retry 3 -o "$TMP/src.tar.gz" \
    "https://github.com/u-boot/u-boot/archive/refs/tags/v2026.10.tar.gz"
  TOP="$(tar -tzf "$TMP/src.tar.gz" | head -1 | cut -d/ -f1)"
  tar -xzf "$TMP/src.tar.gz" -C "$TMP"
  tar -cjf "$UB" -C "$TMP" "$TOP"
  rm -rf "$TMP"
fi
UB_HASH="$(sha256sum "$UB" | cut -d' ' -f1)"
sed -i -E "s/^PKG_HASH:=.*/PKG_HASH:=${UB_HASH}/" \
  tools/mkimage/Makefile package/boot/uboot-tools/Makefile
echo "u-boot hash: ${UB_HASH}"

if [ ! -f dl/openssl-3.5.9.tar.gz ]; then
  curl -fL --retry 3 -o dl/openssl-3.5.9.tar.gz \
    https://github.com/openssl/openssl/releases/download/openssl-3.5.9/openssl-3.5.9.tar.gz
fi
echo "openssl hash: $(sha256sum dl/openssl-3.5.9.tar.gz | cut -d' ' -f1)"
endg

# ---------------------------------------------------------------
# XG-140G-MD：与 XG-040G-MD 同主板；生成独立 DTS 只改 model/兼容字串，
# compatible 仍以 nokia,xg-040g-md-ubi 为首，保留原有 network/PON/升级
# board_name 映射，同时让 LuCI/ubus 显示 XG-140G-MD 而不是 XG-040G-MD。
if [ "$MODEL" = "xg-140g-md" ]; then
  MK140="target/linux/airoha/image/an7581.mk"
  DTS140="target/linux/airoha/dts/an7581-nokia_xg-140g-md-ubi.dts"
  SRC_DTS140="target/linux/airoha/dts/an7581-nokia_xg-040g-md-ubi.dts"
  [ -f "$MK140" ] || { echo "::error::缺少 AN7581 image 定义: $MK140"; exit 1; }
  [ -f "$SRC_DTS140" ] || { echo "::error::缺少 040G-MD DTS: $SRC_DTS140"; exit 1; }
  if [ ! -f "$DTS140" ]; then
    cp "$SRC_DTS140" "$DTS140"
    sed -i 's|model = "Nokia XG-040G-MD (UBI)";|model = "Nokia XG-140G-MD (UBI)";|; s|compatible = "nokia,xg-040g-md-ubi", "airoha,an7581",|compatible = "nokia,xg-040g-md-ubi", "nokia,xg-140g-md-ubi", "airoha,an7581",|' "$DTS140"
  fi
  grep -q 'model = "Nokia XG-140G-MD (UBI)";' "$DTS140" || {
    echo "::error::XG-140G-MD DTS model 生成失败"; exit 1; }
  grep -q 'nokia,xg-140g-md-ubi' "$DTS140" || {
    echo "::error::XG-140G-MD DTS compatible 生成失败"; exit 1; }
  if ! grep -q '^define Device/nokia_xg-140g-md-ubi$' "$MK140"; then
    cat >> "$MK140" <<'XG140'
define Device/nokia_xg-140g-md-ubi
  $(call Device/nokia_xg-040g-md-common)
  DEVICE_MODEL := XG-140G-MD
  DEVICE_VARIANT := (UBI)
  DEVICE_DTS := an7581-nokia_xg-140g-md-ubi
  SUPPORTED_DEVICES += nokia,xg-140g-md-ubi nokia,xg-040g-md-ubi nokia,xg-040g-md-ubi-usb-sfp
  $(call Device/nokia_xg-040g-md-ubi-images)
endef
TARGET_DEVICES += nokia_xg-140g-md-ubi
XG140
  fi
  grep -q '^define Device/nokia_xg-140g-md-ubi$' "$MK140" || {
    echo "::error::XG-140G-MD profile 生成失败"; exit 1; }
  echo "XG-140G-MD 独立 DTS/profile 已生成（显示 140G，board_name 仍兼容 040G）"
fi

# 6) .config
# ---------------------------------------------------------------
group "生成 .config ($SUBTARGET / $PROFILE)"
# ccache 选项默认带可见性条件（bool "Use ccache" if DEVEL），DEVEL 未开时
# kconfig 视为不可见符号，defconfig 会把它重置回默认值 n，种子里写 y 也无效。
# 这里去掉该条件，让 CONFIG_CCACHE=y 真正生效；不影响其他开发选项。
sed -i 's/^\([[:space:]]*\)bool "Use ccache" if DEVEL$/\1bool "Use ccache"/' config/Config-devel.in
grep -q 'bool "Use ccache"$' config/Config-devel.in || {
  echo "::error::改写 ccache 可见性失败，config/Config-devel.in 结构可能已变"
  exit 1
}
# 单设备模式：设备是 "Target Profile" choice 的成员，符号格式为
#   CONFIG_TARGET_<board>_<subtarget>_DEVICE_<dev>=y
# 这里 board/subtarget = airoha/an7581，dev 即 profile。
# 选中后 CONFIG_TARGET_PROFILE 会自动 default 成 "DEVICE_<dev>"，
# 设备的 DEVICE_PACKAGES（WiFi 驱动、fitblk 等）也随之进入 rootfs。
{
  echo "CONFIG_TARGET_airoha=y"
  echo "CONFIG_TARGET_airoha_${SUBTARGET}=y"
  echo 'CONFIG_TARGET_BOARD="airoha"'
  echo "CONFIG_TARGET_SUBTARGET=\"${SUBTARGET}\""
  echo "CONFIG_TARGET_ROOTFS_SQUASHFS=y"
  # 体积控制：上游 config/Config-images.in 默认 256 KiB（最大可选 1024）。
  # 更大的 xz 压缩块对 Go 静态二进制为主的 rootfs 压缩比更好，
  # 预计再省 3~8%，且不改变功能；运行时每块解压内存约 1 MiB，469 MB 内存无压力。
  echo "CONFIG_TARGET_SQUASHFS_BLOCK_SIZE=1024"
  # Rust 工具链（2026-12-27 第三次修复）：immortalwrt/packages 上游删除
  # lang/rust/ 后，packages feed 不再提供 rust/host；passwall feed 的
  # shadowsocks-rust 改走主树 include/rust-package.mk，但未启用
  # USE_RUST_TOOLCHAIN 时 tools/rust 不构建，cargo 缺失导致
  # `.../host/bin/cargo: No such file or directory` / Error 127
  # （run 52071354659）。这里显式启用预编译 Rust 工具链：
  # tools/rust 下载 rustc/cargo/rust-src/llvm-tools，libstd-rust 从源码
  # 构建目标架构 rust-std，cargo 落在 staging_dir/host/bin/cargo。
  # 同时关掉几个 depends on USE_RUST_TOOLCHAIN 且 default y 的连带项，
  # 否则会额外编 LLVM BPF / bindgen / cbindgen / corrosion，白增数小时。
  echo "CONFIG_RUST_TOOLCHAINOPTS=y"
  echo "CONFIG_RUST_TOOLCHAIN_PREBUILT=y"
  echo "CONFIG_USE_RUST_PREBUILT=y"
  echo "CONFIG_USE_RUST_TOOLCHAIN=y"
  echo "# CONFIG_KERNEL_RUST is not set"
  echo "# CONFIG_BUILD_BINDGEN is not set"
  echo "# CONFIG_USE_CBINDGEN is not set"
  echo "# CONFIG_USE_CORROSION is not set"
  echo "# CONFIG_RUST_PREFER_DYNAMIC is not set"
  cat "$SEED"
  echo "CONFIG_TARGET_airoha_${SUBTARGET}_DEVICE_${PROFILE}=y"
} > .config


if [[ "$MODEL" == "hg5585f-ct" || "$MODEL" == "hg5585f-cu" ]]; then
  cat >> .config <<'MT7916'
CONFIG_PACKAGE_kmod-mt7915e=y
CONFIG_PACKAGE_kmod-mt7916-firmware=y
CONFIG_PACKAGE_airoha-en7581-mt7916-npu-firmware=y
CONFIG_PACKAGE_wpad-openssl=y
MT7916
fi

# QFirehose was explicitly requested for HG5585F CT; keep it model-scoped
# so the XG-040G-MD image does not gain an unnecessary flashing utility.
if [[ "$MODEL" == "hg5585f-ct" ]]; then
  cat >> .config <<'QFIREHOSE'
CONFIG_PACKAGE_qmodem_INCLUDE_ADD_QFIREHOSE_SUPPORT=y
CONFIG_PACKAGE_qfirehose=y
QFIREHOSE
fi
make defconfig

# 体积控制校验：defconfig 若把块大小重置回默认 256，瘦身效果会打折，
# 这里直接失败，避免白跑几小时编译后才发现镜像仍超分区。
grep -q '^CONFIG_TARGET_SQUASHFS_BLOCK_SIZE=1024$' .config || {
  echo "::error::squashfs 块大小被 defconfig 重置（期望 1024），体积控制失效"
  grep -n "SQUASHFS_BLOCK_SIZE" .config || true
  exit 1
}
echo "体积控制：squashfs 块大小 1024 KiB 已生效"

# 体积控制第二阶段：luci-app-passwall 的 INCLUDE_V2ray_Plugin 在 aarch64 下
# default y 且 select PACKAGE_v2ray-plugin，seed 用 "is not set" 显式关闭。
# 若 defconfig 把它重置回 y，固件会多出约 4.64 MiB（压缩后），可能再次超出
# 97.1 MiB 的 fit 卷；这里立即失败，避免白跑几小时编译。
grep -q '^# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_V2ray_Plugin is not set$' .config || {
  echo "::error::PassWall v2ray-plugin 关闭项被 defconfig 重置，体积控制失效"
  grep -n "INCLUDE_V2ray_Plugin\|PACKAGE_v2ray-plugin" .config || true
  exit 1
}
echo "体积控制：PassWall v2ray-plugin 已关闭（约省 4.64 MiB 压缩后）"

# Rust 工具链：defconfig 会把 USE_RUST_* / RUST_TOOLCHAIN_* 这些由 Kconfig
# depends/default 推导的符号重新求值（run 52077037076 实测：写进种子也会被
# 清成隐藏 n，.config 里完全不出现）。但 include/toplevel.mk 是 -include .config，
# tools/Makefile 与 include/rust-values.mk 读的是 make 变量 CONFIG_*，
# 而 make 的 config-check 对 out-of-sync 只 WARNING 不改 .config。
# 所以 defconfig 之后统一「先删旧值、再强制追加」，确保 tools/rust 一定构建。
echo "defconfig 后 Rust 相关符号:"; grep -n "USE_RUST\|RUST_TOOLCHAIN\|BUILD_BINDGEN" .config || true
for sym in RUST_TOOLCHAINOPTS RUST_TOOLCHAIN_PREBUILT USE_RUST_PREBUILT \
           USE_RUST_TOOLCHAIN KERNEL_RUST BUILD_BINDGEN USE_CBINDGEN \
           USE_CORROSION RUST_PREFER_DYNAMIC; do
  sed -i "/^CONFIG_${sym}=/d; /^# CONFIG_${sym} is not set$/d" .config
done
cat >> .config <<'RUSTCFG'
CONFIG_RUST_TOOLCHAINOPTS=y
CONFIG_RUST_TOOLCHAIN_PREBUILT=y
CONFIG_USE_RUST_PREBUILT=y
CONFIG_USE_RUST_TOOLCHAIN=y
# CONFIG_KERNEL_RUST is not set
# CONFIG_BUILD_BINDGEN is not set
# CONFIG_USE_CBINDGEN is not set
# CONFIG_USE_CORROSION is not set
# CONFIG_RUST_PREFER_DYNAMIC is not set
RUSTCFG

grep -q '^CONFIG_USE_RUST_TOOLCHAIN=y$' .config || {
  echo "::error::Rust 工具链开关注入失败，cargo 将缺失"; exit 1; }
grep -q '^CONFIG_USE_RUST_PREBUILT=y$' .config || {
  echo "::error::预编译 Rust 工具链开关注入失败"; exit 1; }
grep -q '^# CONFIG_BUILD_BINDGEN is not set$' .config || {
  echo "::error::BUILD_BINDGEN 未被关闭，会连带编译 LLVM BPF / bindgen"; exit 1; }
echo "Rust 工具链：预编译 rustc/cargo 已启用（LLVM/bindgen 连带项已关闭）"

# ---------------------------------------------------------------
# 6.1) 自建 feed 没有在线 apk 仓库：注释掉 distfeeds.list 里的死链行
#   include/feeds.mk 的 FeedSourcesAppendAPK 按 CONFIG_FEED_<feed> 生成
#   %U/packages/%A/<feed>/packages.adb；值为 y 时正常写，值为 m 时加 "# "
#   前缀（scripts/feeds 的 feed_config 明确写 "Say M to add the feed
#   commented out."）。官方下载站只发布 base/luci/packages/routing/
#   telephony 五个 feed 目录，本库 feeds.conf 里的自建 feed 没有在线仓库，
#   运行时 apk update 会报 "wget: exited with error 8" 与 unavailable；
#   Vantage feed 同理（其在线仓库走 customfeeds.list 的签名仓库，不走官方站），
#   Lucky feed 同理（只有编译期源码 feed，没有在线 apk 仓库）。
#   =m 只影响生成的仓库行是否注释，不影响 feed 包参与编译：feeds.mk 里
#   CONFIG_FEED_* 仅用于 FeedSourcesAppend*，FEEDS_AVAILABLE 与
#   PACKAGE_SUBDIRS 均不读该符号。
# ---------------------------------------------------------------
if grep -q '^CONFIG_PER_FEED_REPO=y$' .config; then
  DEAD_FEEDS="onu passwall_luci passwall_packages pon_drivers qmodem video vantage lucky"
  for feed in $DEAD_FEEDS; do
    k="CONFIG_FEED_${feed}"
    if grep -q "^${k}=y$" .config; then
      sed -i "s|^${k}=y$|${k}=m|" .config
    elif grep -q "^# ${k} is not set$" .config; then
      sed -i "s|^# ${k} is not set$|${k}=m|" .config
    elif ! grep -q "^${k}=m$" .config; then
      echo "提示：feed ${feed} 无对应 CONFIG_FEED 符号，跳过"
    fi
  done
  BAD_FEEDS=""
  for feed in $DEAD_FEEDS; do
    grep -q "^CONFIG_FEED_${feed}=y$" .config && BAD_FEEDS="$BAD_FEEDS $feed"
  done
  [ -z "$BAD_FEEDS" ] || {
    echo "::error::自建 feed 在线源未注释:$BAD_FEEDS（apk update 会有 404 源）"
    exit 1; }
  echo "自建 feed 在线源已注释（CONFIG_FEED_*=m）：$DEAD_FEEDS"
else
  echo "::warning::CONFIG_PER_FEED_REPO 未启用，跳过自建 feed 源注释"
fi

# WiFi 机型（HG5585F-CT/CU、H3C HM2004-DU）预检：
#   - 确认 MT7916 WiFi / NPU 固件 / wpad 包未被 defconfig 静默丢弃
#   - airoha-en7581-mt7916-npu-firmware 的 tdma_retry.py 在编译期需用
#     riscv64-unknown-elf-gcc/nm/objcopy 生成 RV32 补丁代码，缺工具链会编译失败
#     （由工作流安装 Ubuntu 包 gcc-riscv64-unknown-elf / binutils-riscv64-unknown-elf）
case "$MODEL" in
  hg5585f-ct|hg5585f-cu|h3c_hm2004-du)
    for p in kmod-mt7915e kmod-mt7916-firmware airoha-en7581-mt7916-npu-firmware wpad-openssl; do
      grep -q "^CONFIG_PACKAGE_${p}=y$" .config || {
        echo "::error::${MODEL} 缺少 WiFi/NPU 包 ${p}（defconfig 未选中）"; exit 1; }
    done
    for tool in riscv64-unknown-elf-gcc riscv64-unknown-elf-nm riscv64-unknown-elf-objcopy; do
      command -v "$tool" >/dev/null 2>&1 || {
        echo "::error::缺少 ${tool}，无法编译 airoha-en7581-mt7916-npu-firmware"
        echo "::error::请安装 Ubuntu 包 gcc-riscv64-unknown-elf 与 binutils-riscv64-unknown-elf"
        exit 1
      }
    done
    echo "WiFi 机型预检通过：MT7916/NPU 包齐全，RISC-V 工具链可用"
    ;;
esac

# HG5382A 反向断言：QModem / 短信转发 / 打印服务器不得因依赖残留被带入
if [ "$MODEL" = "hg5382a" ]; then
  # 只匹配真正的 QModem/打印“包”符号，不能误伤 qmodem_INCLUDE_* /
  # qmodem_USE_* 这类包内 Kconfig 子选项（它们即使未被安装也可能默认为 y）。
  MODEM_PRINTER_RE='^CONFIG_PACKAGE_(luci-app-qmodem[^=]*|qmodem([-_][a-z][^=]*)?|sms-forwarder[^=]*|sms_forwarder[^=]*|p910nd|luci-app-p910nd|luci-i18n-p910nd[^=]*|kmod-usb-printer|printer-support|qfirehose)=y$'
  if grep -Eq "$MODEM_PRINTER_RE" .config; then
    echo "::error::HG5382A 不应包含 QModem / 短信转发 / 打印服务器"
    grep -E "$MODEM_PRINTER_RE" .config || true
    exit 1
  fi
  for p in kmod-usb-printer p910nd luci-app-p910nd luci-i18n-p910nd-zh-cn; do
    grep -q "^CONFIG_PACKAGE_${p}=y$" .config && {
      echo "::error::HG5382A 仍选中 ${p}"; exit 1; }
  done
  echo "HG5382A：QModem / 打印服务器已确认移除"
fi

# ccache 是构建加速项，未生效不阻塞出固件，但要显式告警
if grep -q "^CONFIG_CCACHE=y$" .config; then
  echo "ccache: 已启用"
else
  echo "::warning::CONFIG_CCACHE 未生效，本次构建不会写编译缓存"
fi

# 断言机型设备符号确实被选中，避免编错设备白跑几小时
if ! grep -q "^CONFIG_TARGET_airoha_${SUBTARGET}_DEVICE_${PROFILE}=y$" .config; then
  echo "::error::机型设备未选中: ${SUBTARGET} / ${PROFILE}"
  echo "--- .config 中实际选中的设备符号 ---"
  grep -E "^CONFIG_TARGET_.*_DEVICE_.*=y$" .config | head -20 || true
  echo "--- 含 ${PROFILE} 的所有行 ---"
  grep -n "$PROFILE" .config | head -20 || true
  exit 1
fi
echo "已选设备: $(grep -E '^CONFIG_TARGET_.*_DEVICE_.*=y$' .config | tr '\n' ' ')"
grep -E "^CONFIG_TARGET_PROFILE=" .config || true

# 关闭设备独立 bootloader / ATF / 外部交叉工具链包。
# 这些包产出的是单独烧录的 bootloader artifact，不属于 sysupgrade 固件；
# 且其源码托管在自托管 GitLab（arm / u-boot 域），CI 环境不稳定。
# 依据各设备 image 定义：本工作流仅需要 sysupgrade 固件，不依赖独立 bootloader artifacts。
KEYS="$(grep -E '^CONFIG_PACKAGE_(u-boot-|trusted-firmware-a-|arm-gnu-toolchain)[^=]*=y$' .config | sed 's/=y$//' || true)"
for k in $KEYS; do
  sed -i "s|^${k}=y|# ${k} is not set|" .config
done

# AN7583 的 XG-040G-MF UBI 设备还声明了首次烧录用 BL31/U-Boot 独立产物。
# 本工作流只发布 sysupgrade.itb，且上面已关闭对应 bootloader/ATF 包；
# 移除该临时源码树中的独立 ARTIFACT 规则，避免无关的 fiptool 产物步骤失败。
if [ "$SUBTARGET" = "an7583" ]; then
  MK="target/linux/airoha/image/an7583.mk"
  [ -f "$MK" ] || { echo "::error::缺少 AN7583 image 定义: $MK"; exit 1; }
  grep -q '^define Device/nokia_xg-040g-mf-ubi$' "$MK" || {
    echo "::error::上游未找到 XG-040G-MF UBI profile，停止构建"
    exit 1
  }
  sed -i -E '/^[[:space:]]*ARTIFACT/d' "$MK"
  if grep -qE '^[[:space:]]*ARTIFACT' "$MK"; then
    echo "::error::AN7583 独立 ARTIFACT 规则未能全部移除"
    exit 1
  fi
  echo "AN7583: 已保留 sysupgrade.itb，跳过独立 bootloader artifacts"
fi

# ---------------------------------------------------------------
# sysupgrade 元数据兼容修复：补全 image SUPPORTED_DEVICES
# ---------------------------------------------------------------
group "补全 image supported_devices（恢复系统内保留配置升级）"
# fwtool_check_image（an7581/an7583 subtarget 均 REQUIRE_IMAGE_METADATA=1）
# 用板子 DTS compatible（/tmp/sysinfo/board_name）比对镜像 metadata 的
# supported_devices。上游定义与之错位：
#   - fiberhome/nokia 各变体交叉写了对方的名字（不含自身 compatible）
#   - h3c_hm2004-du 与 an7583 的 mf/mf-ubi 完全未定义 SUPPORTED_DEVICES
#     （append-metadata 因条件为假不写 metadata）
# 结果：系统内（LuCI/sysupgrade）升级一律报
#   「Device not supported by this image」/「Image metadata not present」
# 被拒，只能走 U-Boot/recovery 引导刷写。补全后系统内保留配置升级恢复。
MK1="target/linux/airoha/image/an7581.mk"
MK2="target/linux/airoha/image/an7583.mk"
[ -f "$MK1" ] && [ -f "$MK2" ] || { echo "::error::缺少 airoha image 定义文件"; exit 1; }
# 按设备块精确补全 SUPPORTED_DEVICES（只补缺失项、不产生重复条目，幂等）
python3 "$REPO/scripts/patch-supported-devices.py" "$MK1" "$MK2" --formal
endg

# 严格校验：用户要求的包必须全部入选
REQUIRED_MODEL_PKGS=""
if [ "$MODEL" != "hg5382a" ]; then
  REQUIRED_MODEL_PKGS="luci-app-qmodem-next qmodem sms-forwarder-next"
fi
for p in luci-app-onu luci-app-pon-status airoha-ponctl airoha-pond airoha-pon-debug \
         luci-app-airoha-npu \
         luci-app-cpufreq \
         zoneinfo-core zoneinfo-asia \
         luci-theme-argon luci-theme-myos-new luci-i18n-base-zh-cn \
         usb-modeswitch kmod-usb-net-qmi-wwan chat comgt \
         kmod-usb-serial-sierrawireless kmod-mtk-t7xx \
         autocore kmod-crypto-hw-eip93 kmod-cryptodev openssl-util \
         libopenssl-devcrypto kmod-tcp-bbr kmod-sched \
         smartdns luci-app-smartdns luci-i18n-smartdns-zh-cn \
         luci-app-upnp luci-i18n-upnp-zh-cn \
         sqm-scripts luci-app-sqm luci-i18n-sqm-zh-cn \
         luci-compat \
         appfilter kmod-oaf luci-app-oaf oaf-feature libuci-lua luci-lib-jsonc luci-lua-runtime \
         udpxy luci-app-udpxy luci-i18n-udpxy-zh-cn \
         jq bash ${REQUIRED_MODEL_PKGS} ${EXTRA_REQUIRED_PKGS:-}; do
  if ! grep -q "^CONFIG_PACKAGE_${p}=y$" .config; then
    echo "::error::配置缺少 ${p}"
    exit 1
  fi
done
# QFirehose is mandatory for HG5585F CT only; fail early if feeds/defconfig drop it.
if [[ "$MODEL" == "hg5585f-ct" ]]; then
  grep -Fq "CONFIG_PACKAGE_qmodem_INCLUDE_ADD_QFIREHOSE_SUPPORT=y" .config || {
    echo "::error::HG5585F CT 缺少 QModem QFirehose 支持开关"
    exit 1
  }
  grep -Fq "CONFIG_PACKAGE_qfirehose=y" .config || {
    echo "::error::HG5585F CT 缺少 qfirehose 包"
    exit 1
  }
fi
# 反向校验：正式版用户要求不集成 PassWall（含 PassWall2/Xray/sing-box）、
# 上网时间控制（accesscontrol）、微信推送（wechatpush/serverchan），
# 若 feeds 解析后被依赖残留连带选中则立即失败。
# CU 定制版明确要求集成 PassWall，豁免 passwall 相关项；
# accesscontrol / wechatpush / serverchan 仍然禁止。
if [ "$CU_CUSTOM" = "1" ]; then
  PASSWALL_DENY_RE='^CONFIG_PACKAGE_(luci-app-accesscontrol|luci-app-wechatpush|luci-app-serverchan)=y$'
else
  PASSWALL_DENY_RE='^CONFIG_PACKAGE_(luci-app-passwall|luci-app-passwall2|xray-core|sing-box|luci-app-accesscontrol|luci-app-wechatpush|luci-app-serverchan)=y$'
fi
if grep -Eq "$PASSWALL_DENY_RE" .config; then
  echo "::error::不应被选中的包出现（accesscontrol/wechatpush/serverchan，正式版还含 passwall/xray/sing-box）"
  grep -E '^CONFIG_PACKAGE_.*(passwall|xray|sing-box|accesscontrol|wechatpush|serverchan)' .config || true
  exit 1
fi
# 2026-12-22 按用户要求恢复集成 Tailscale（immortalwrt/packages net/tailscale 1.106.4）。
# 原「远程访问类插件不集成」反向断言已解除；改由 seed 的 CONFIG_PACKAGE_tailscale=y
# 与工作流 EXTRA_REQUIRED_PKGS 正向校验保证编入。ddnsto 仍按原约定移除。
if [[ "$MODEL" == "xg-040g-md" || "$MODEL" == "xg-040g-mf" ]]; then
  if grep -Eq '^CONFIG_PACKAGE_(kmod-mt7915e|kmod-mt7916-firmware|airoha-en7581-mt7916-npu-firmware|wpad-openssl)=y$' .config; then
    echo "::error::MD/MF 不应编入 MT7916 WiFi / WED / NPU 加速包"
    grep -E '^CONFIG_PACKAGE_.*(mt7915e|mt7916|wpad-openssl)' .config || true
    exit 1
  fi
fi
# 反向校验：网络唤醒（wol）、网络带宽监视器（nlbwmon）、硬盘休眠
# 仍按用户要求不集成，若被依赖残留连带选中则立即失败。
# 注：AdGuard Home 已于 2026-12-22 按用户要求恢复集成（seed 显式 =y），
# 故从本断言中移除 adguardhome / luci-app-adguardhome 两项。
if grep -Eq '^CONFIG_PACKAGE_(luci-app-wol|luci-app-nlbwmon|luci-app-hd-idle)=y$' .config; then
  echo "::error::wol/nlbwmon/hd-idle 不应被选中（用户要求不集成）"
  grep -E '^CONFIG_PACKAGE_.*(wol|nlbwmon|hd-idle)' .config || true
  exit 1
fi
# 语言开关是 HIDDEN 中文包能否被选中的前提，必须存在
if ! grep -q "^CONFIG_LUCI_LANG_zh_Hans=y$" .config; then
  echo "::error::缺少 CONFIG_LUCI_LANG_zh_Hans，中文翻译包不会生效"
  exit 1
fi
echo "关键包校验通过（含中文 / Argon 主题）"
grep -E '^CONFIG_TARGET_(BOARD|SUBTARGET|PROFILE)' .config
endg

