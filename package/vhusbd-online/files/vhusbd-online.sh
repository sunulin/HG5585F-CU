#!/bin/sh
# VirtualHere USB Server 在线安装器（GPL-2.0，源自 x-wrt/com.x-wrt）
# 本固件是 OpenWrt main / APK：/usr/bin/wget 为 uclient-fetch 软链，
# 不支持 busybox 的证书忽略参数；优先用真正的 curl（固件自带），wget 仅作回退。
# 绝不把闭源 vhusbd 二进制放进仓库/固件，首次启用时从官网下载。

test -n "$vhusbd_reload" && exit 0
export vhusbd_reload=1

enabled=$(uci get vhusbd.config.enabled 2>/dev/null || echo 0)
[ "$enabled" = "0" ] && {
	/etc/init.d/vhusbd stop 2>/dev/null
	exit 0
}

# 已有本体（overlay 上持久保存）则无需重复下载
test -e /usr/bin/vhusbd && exit 0

# 架构映射：aarch64 -> arm64（官网二进制名 vhusbdarm64）
arch=
uname_m=$(uname -m)
case "$uname_m" in
	arm*)     arch=arm ;;
	aarch64)  arch=arm64 ;;
	x86_64)   arch=x86_64 ;;
	i*86)     arch=i386 ;;
	mips*)
		arch=mips
		grep -qi MediaTek /proc/cpuinfo && arch=mipsel
		;;
esac
[ -n "$arch" ] || {
	logger -t vhusbd-online "unsupported arch: $uname_m"
	exit 0
}

download_url="https://www.virtualhere.com/sites/default/files/usbserver/vhusbd$arch"

avail_size=$(df /overlay/ 2>/dev/null | tail -n1 | awk '{print $4}')
avail_size=$((avail_size + 0))
[ "$avail_size" -lt 1536 ] && {
	logger -t vhusbd-online "possible no free space for vhusbd on /overlay"
}

logger -t vhusbd-online "try download vhusbd from [$download_url]"

rm -f /tmp/vhusbd
if command -v curl >/dev/null 2>&1; then
	timeout 300 curl -kfsSL -o /tmp/vhusbd "$download_url"
else
	timeout 300 wget -q -O /tmp/vhusbd "$download_url"
fi

# 校验：官网 ARM64 二进制约 446 KB，小于 100 KB 一定是错误页/空文件
size=$(wc -c < /tmp/vhusbd 2>/dev/null || echo 0)
if [ "$size" -lt 102400 ]; then
	logger -t vhusbd-online "download failed or too small (${size} bytes)"
	rm -f /tmp/vhusbd
	exit 0
fi

if chmod 0755 /tmp/vhusbd && cp /tmp/vhusbd /usr/bin/vhusbd; then
	logger -t vhusbd-online "download vhusbd success (${size} bytes) -> /usr/bin/vhusbd"
	rm -f /tmp/vhusbd
else
	logger -t vhusbd-online "no rw space on /usr/bin, use /tmp/vhusbd via symlink"
	rm -f /usr/bin/vhusbd
	ln -s /tmp/vhusbd /usr/bin/vhusbd
fi

test -e /usr/bin/vhusbd && {
	logger -t vhusbd-online "vhusbd restart!"
	/etc/init.d/vhusbd restart 2>/dev/null
}

exit 0
