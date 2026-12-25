#!/bin/sh
# mihomo-switch — 代理总开关（连 DNS 链路一起切，避免关掉代理后全屋断网）
#
# 关掉时：停 mihomo 服务 + 把 dnsmasq 的 DNS 还回运营商/上游
# 打开时：恢复 dnsmasq → mihomo(1053) + 启动 mihomo
# 选择会写 /etc/mihomo/disabled 标记，开机时 /etc/init.d/mihomo 会据此处理
#
# 互斥（两台 360T7）：不允许两台同时开代理（TUN/DNS 会冲突）。
# 开本端前先探测对端 9090（mihomo controller），对端在监听则拒绝并提示。
# 对端经 mesh 可达；mesh 断开时探测失败→允许（两台独立，各服务各的客户端，不冲突）。
#
# 用法：mihomo-switch on|off|status|toggle
set -u
MARK=/etc/mihomo/disabled
UP=127.0.0.1#1053

dns_on() {
	uci set dhcp.@dnsmasq[0].noresolv='1'
	uci -q del_list dhcp.@dnsmasq[0].server="$UP" 2>/dev/null
	uci add_list dhcp.@dnsmasq[0].server="$UP"
	uci commit dhcp
	/etc/init.d/dnsmasq restart >/dev/null 2>&1
}

dns_off() {
	uci -q del_list dhcp.@dnsmasq[0].server="$UP" 2>/dev/null
	uci set dhcp.@dnsmasq[0].noresolv='0'
	uci commit dhcp
	/etc/init.d/dnsmasq restart >/dev/null 2>&1
}

is_running() { /etc/init.d/mihomo status 2>&1 | grep -q "^running"; }

# 互斥：仅当存在 /etc/mihomo/peer-check 标记时才探测对端（单路由环境默认不探测，省 3 秒超时）
# 2026-12-09 起卧室 AP 停用、只有客厅一台，双机互斥已无意义；将来恢复双机时
# 在两台上 `touch /etc/mihomo/peer-check` 即可重新启用。
peer_block() {
	[ -f /etc/mihomo/peer-check ] || return 0
	MYIP=$(uci get network.lan.ipaddr 2>/dev/null)
	# 允许任意网段：x.x.x.1 <-> x.x.x.2 互为对端（2026-12 网段改到 192.168.9.x）
	case "$MYIP" in
		*.*.1) PEER="${MYIP%.1}.2" ;;
		*.*.2) PEER="${MYIP%.2}.1" ;;
		*) return 0 ;;   # 无法确定对端，不拦截
	esac
	code=$(curl -s -o /dev/null -w '%{http_code}' -m 3 "http://$PEER:9090/version" 2>/dev/null)
	case "$code" in
		''|000) return 0 ;;   # 对端未监听/不可达 → 允许
		*) ;;
	esac
	logger -t mihomo-switch "互斥：对端 $PEER 代理已开(HTTP $code)，拒绝本端开启"
	echo "❌ 对端($PEER)的代理已开启，两台不能同时开（TUN/DNS 会冲突）。"
	echo "   请先在对端执行 mihomo-switch off，再开本端。"
	exit 1
}

case "${1:-status}" in
on)
	peer_block
	rm -f "$MARK"
	# 先启动 mihomo（确保 1053 在监听），再对齐 DNS——避免 dnsmasq 指向 1053
	# 但 mihomo 还没起来的窗口期，查询回退运营商 DNS 拿到污染 IP
	/etc/init.d/mihomo start >/dev/null 2>&1
	sleep 2
	dns_on
	logger -t mihomo-switch "代理已开启"
	echo "代理已开启"
	;;
off)
	: > "$MARK"
	/etc/init.d/mihomo stop >/dev/null 2>&1
	dns_off
	# 清 dnsmasq 缓存：关代理后走运营商 DNS，可能缓存了 fake-ip 答案
	# 或拿到运营商污染的 IP（如 Google→127.0.0.1）。重启 dnsmasq 在 dns_off 里已做，
	# 但额外清 /tmp/dnsmasq.d 目录确保不服务旧答案。
	rm -f /tmp/dnsmasq.d/* 2>/dev/null
	logger -t mihomo-switch "代理已关闭（DNS 已切回直连，缓存已清）"
	echo "代理已关闭"
	;;
toggle)
	if [ -f "$MARK" ]; then "$0" on; else "$0" off; fi
	;;
status)
	# 同时检查标记文件和实际 DNS 链——固件升级后 procd 自动启动 mihomo 但 DNS 未对齐
	if [ -f "$MARK" ]; then
		echo "off"
	elif uci get dhcp.@dnsmasq[0].noresolv 2>/dev/null | grep -q '^1$'; then
		echo "on"
	else
		echo "misaligned"  # mihomo 在跑但 DNS 链未对齐，需 mihomo-switch on
	fi
	;;
*)
	echo "用法: $0 on|off|status|toggle"; exit 1 ;;
esac
