# R16a 网络转发调优公共函数：RPS/RFS 多核分发 + XPS 发送队列绑定
# 由 /etc/init.d/net-forward-tuning（开机）与 /etc/hotplug.d/net/20-rps（网卡上线）共用。

# 在线 CPU 列表（空格分隔）
online_cpu_ids() {
	for d in /sys/devices/system/cpu/cpu[0-9]*; do
		[ -d "$d" ] || continue
		c="${d##*/cpu}"
		if [ "$c" = "0" ] || [ "$(cat "$d/online" 2>/dev/null)" = "1" ]; then
			printf '%s ' "$c"
		fi
	done
}

# 所有在线 CPU 的十六进制掩码：2 核→3，4 核→f
rps_mask() {
	mask=0
	for c in $(online_cpu_ids); do
		mask=$(( mask | (1 << c) ))
	done
	[ "$mask" -gt 0 ] 2>/dev/null || mask=1
	printf '%x' "$mask"
}

# 虚拟/隧道/容器接口不参与 RPS，避免无意义的队列写入
is_virtual_iface() {
	case "$1" in
		''|lo|sit*|ip6tnl*|ip6gre*|gre*|erspan*|tun*|tap*|wg*|br-*|docker*|veth*|ifb*|dummy*|ppp*|pppoe*|wwan*|rmnet*|usb*|bat*|bond*|nlmon|ip_vti*|ip6_vti*) return 0 ;;
	esac
	return 1
}

tune_iface() {
	dev="$1"
	[ -n "$dev" ] || return 0
	[ -d "/sys/class/net/$dev/queues" ] || return 0
	is_virtual_iface "$dev" && return 0

	mask="$(rps_mask)"

	# RX 队列数 → 每队列 RFS 流表项（总和 ≈ net.core.rps_sock_flow_entries=65536）
	nq=0
	for q in /sys/class/net/"$dev"/queues/rx-*; do
		[ -d "$q" ] && nq=$((nq + 1))
	done
	[ "$nq" -gt 0 ] || nq=1
	flow=$(( 65536 / nq ))
	[ "$flow" -gt 32768 ] && flow=32768
	[ "$flow" -lt 1024 ] && flow=1024

	for q in /sys/class/net/"$dev"/queues/rx-*/rps_cpus; do
		[ -w "$q" ] && echo "$mask" > "$q" 2>/dev/null
	done
	for q in /sys/class/net/"$dev"/queues/rx-*/rps_flow_cnt; do
		[ -w "$q" ] && echo "$flow" > "$q" 2>/dev/null
	done

	# XPS：多发送队列时按 CPU 轮询绑定队列，减少转发路径 TX 锁竞争
	ntx=0
	for q in /sys/class/net/"$dev"/queues/tx-*; do
		[ -d "$q" ] && ntx=$((ntx + 1))
	done
	[ "$ntx" -gt 1 ] || return 0

	cpus="$(online_cpu_ids)"
	# shellcheck disable=SC2086
	set -- $cpus
	ncpu=$#
	[ "$ncpu" -gt 0 ] || ncpu=1
	idx=0
	for q in /sys/class/net/"$dev"/queues/tx-*/xps_cpus; do
		[ -w "$q" ] || continue
		pos=$(( idx % ncpu + 1 ))
		eval "cpu=\${$pos}"
		printf '%x' "$(( 1 << cpu ))" > "$q" 2>/dev/null
		idx=$((idx + 1))
	done
	return 0
}
