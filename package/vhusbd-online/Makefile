#
# VirtualHere USB Server (online installer)
#
# 基于 x-wrt/com.x-wrt 的 vhusbd-online（GPL-2.0），按本固件（OpenWrt main /
# APK / aarch64_cortex-a53）适配：仓库只放 GPL 脚本与配置，绝不内嵌闭源
# vhusbd 二进制 —— VirtualHere 官方对 GitHub 上的 luci-app-virtualhere
# 发起过覆盖 342 个仓库网络的 DMCA 下架，直接提交二进制有法律风险。
# 首次启用时由 /usr/bin/vhusbd-online 从官网下载对应架构的二进制到 overlay。
#
# Copyright (C) 2017-2019 Chen Minqiang <ptpt52@gmail.com>
# Copyright (C) 2019 X-WRT <dev@x-wrt.com>
# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk

PKG_NAME:=vhusbd-online
PKG_VERSION:=1.0.0
PKG_RELEASE:=1

PKG_MAINTAINER:=sunulin
PKG_LICENSE:=GPL-2.0-only

PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/vhusbd-online
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=VirtualHere USB Server (online installer)
  URL:=https://www.virtualhere.com/
  DEPENDS:=+curl +coreutils-timeout
endef

define Package/vhusbd-online/description
  Installs the init script, UCI config and an online downloader for the
  VirtualHere USB server (vhusbd). The closed-source vhusbd binary is NOT
  shipped in this package or in the firmware image; on first enable the
  downloader fetches the matching build from virtualhere.com into /usr/bin.
  Disabled by default (vhusbd.config.enabled=0).
endef

define Package/vhusbd-online/conffiles
/etc/vhusbd.conf
/etc/config/vhusbd
endef

define Package/vhusbd-online/install
	$(INSTALL_DIR) $(1)/etc
	$(INSTALL_DATA) ./files/vhusbd.conf $(1)/etc/vhusbd.conf
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_DATA) ./files/vhusbd.config $(1)/etc/config/vhusbd
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/vhusbd.init $(1)/etc/init.d/vhusbd
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) ./files/vhusbd-online.sh $(1)/usr/bin/vhusbd-online
endef

define Build/Configure
endef

define Build/Prepare
endef

define Build/Compile
endef

$(eval $(call BuildPackage,vhusbd-online))
