#!/bin/sh
# dns-chain — dnsmasq ↔ mihomo(127.0.0.1#1053) DNS 链的【唯一实现】
#
# 被 /etc/init.d/mihomo 与 /usr/sbin/mihomo-switch 共同 source，
# 避免同一段「noresolv/server 切换」逻辑在三处各写一份（install.sh / init / switch）。
#
# 原则：只有 mihomo 的 DNS(1053) 真正在监听时才把 dnsmasq 指过去；
#       否则回退系统 DNS，绝不指向死端口（否则整网断 DNS）。
DNS_UP=127.0.0.1#1053

# dns_wait_ready [秒]：等待 1053 端口监听，成功返回 0
dns_wait_ready() {
	_i=0
	_t=${1:-40}
	while [ "$_i" -lt "$_t" ]; do
		if netstat -lnu 2>/dev/null | grep -q ':1053' || \
		   netstat -lnt 2>/dev/null | grep -q ':1053'; then
			return 0
		fi
		sleep 1
		_i=$((_i + 1))
	done
	return 1
}

# dns_chain_on：dnsmasq 的 DNS 交给 mihomo
# DNSMASQ_RESTART 可被测试/调用方覆盖（默认重启 dnsmasq）
dns_chain_on() {
	# 幂等：已对齐（noresolv=1 且 server 恰好一条）则不重复重启 dnsmasq
	if [ "$(uci -q get dhcp.@dnsmasq[0].noresolv)" = "1" ] && \
	   [ "$(uci -q get dhcp.@dnsmasq[0].server 2>/dev/null)" = "$DNS_UP" ]; then
		return 0
	fi
	uci set dhcp.@dnsmasq[0].noresolv='1'
	# 先清空再设单条：del_list 对含 # 的地址在反复开关时会残留，累积重复 server
	# 会让管理页 status=1 严格比对失败（误报「DNS 异常」）
	uci -q delete dhcp.@dnsmasq[0].server
	uci add_list dhcp.@dnsmasq[0].server="$DNS_UP"
	uci commit dhcp
	${DNSMASQ_RESTART:-/etc/init.d/dnsmasq restart} >/dev/null 2>&1
	logger -t mihomo "DNS 链已对齐（noresolv=1, server=$DNS_UP）"
}

# dns_chain_off：dnsmasq 的 DNS 还回系统上游
dns_chain_off() {
	uci -q delete dhcp.@dnsmasq[0].server
	uci set dhcp.@dnsmasq[0].noresolv='0'
	uci commit dhcp
	${DNSMASQ_RESTART:-/etc/init.d/dnsmasq restart} >/dev/null 2>&1
	logger -t mihomo "DNS 已切回系统上游（noresolv=0）"
}

# dns_chain_align [秒]：就绪→切 mihomo，否则→回退系统 DNS
dns_chain_align() {
	if dns_wait_ready "${1:-40}"; then
		dns_chain_on
	else
		dns_chain_off
	fi
}
