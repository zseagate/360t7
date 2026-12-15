#!/bin/sh
# chinaip-update — 自动更新 mihomo 的国内 IP 旁路表（china_ip_list.txt，v4+v6）
#
# 背景：mihomo TUN 模式把国内流量也压到 ~136Mbps。为了在国内直连全速，
# config.yaml 的 tun.route-exclude-address 里列出了中国 IP 段（不送 TUN）。
# 该列表要定期更新，否则新增的中国 IP 段仍会被送进 TUN（变慢）。
#
# 来源（两段独立下载，合并去重后写入）：
#   v4 段：17mon/china_ip_list（jsdelivr / gh-proxy / ghproxy 三源兜底）
#   v6 段：gaoyifan/china-operator-ip@ip-lists/china6.txt（jsdelivr / gh-proxy 两源兜底）
#
# 用法:
#   chinaip-update            下载→合并(v4+v6)→校验→落盘→重生成 config→重启 mihomo
#   chinaip-update --check    只检查 v4/v6 各源是否可用，不落盘
#   chinaip-update --status   显示当前列表状态
#
# 由 cron 每周一 04:50 调用（见 /etc/crontabs/root）：
#   50 4 * * 1 /usr/sbin/chinaip-update >/dev/null 2>&1

set -u
TARGET=/etc/mihomo/china_ip_list.txt
TMP=/tmp/.china_ip_list.txt
MIN_V4=5000            # v4 段少于这个数视为下载不完整，放弃本次更新
MIN_V6=1000            # v6 段少于这个数视为下载不完整，放弃本次更新
STATE=/etc/mihomo/chinaip.state

# 记录最近一次运行结果：时间|状态|条数|来源|说明
set_state() {
	printf '%s|%s|%s|%s|%s\n' "$(date '+%F %T')" "$1" "${2:-0}" "${3:-}" "${4:-}" > "$STATE" 2>/dev/null
}

V4_SOURCES="
https://cdn.jsdelivr.net/gh/17mon/china_ip_list@master/china_ip_list.txt
https://gh-proxy.com/https://raw.githubusercontent.com/17mon/china_ip_list/master/china_ip_list.txt
https://ghproxy.net/https://raw.githubusercontent.com/17mon/china_ip_list/master/china_ip_list.txt
"
V6_SOURCES="
https://cdn.jsdelivr.net/gh/gaoyifan/china-operator-ip@ip-lists/china6.txt
https://gh-proxy.com/https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china6.txt
"

# fetch_ok <url> <out> <行正则> <最少条数>：下载并校验格式/条数
fetch_ok() {
	curl -m 90 -sSL --retry 2 --retry-delay 2 -o "$2" "$1" 2>/dev/null || return 1
	[ -s "$2" ] || return 1
	lines=$(grep -cE "$3" "$2" 2>/dev/null || echo 0)
	[ "$lines" -ge "$4" ] || return 1
	return 0
}

# fetch_first <源列表> <out> <行正则> <最少条数>：按顺序取第一个可用源
fetch_first() {
	for u in $1; do
		if fetch_ok "$u" "$2" "$3" "$4"; then
			echo "  源可用: $u" >&2
			return 0
		fi
		echo "  源不可用: $u" >&2
	done
	return 1
}

V4_RE='^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$'
V6_RE='^[0-9a-fA-F:]+/[0-9]+$'

case "${1:-}" in
--check)
	echo "  -- v4 源 --"
	for u in $V4_SOURCES; do
		if fetch_ok "$u" "$TMP" "$V4_RE" "$MIN_V4"; then
			echo "  可用: $u （$(grep -cE "$V4_RE" "$TMP") 条）"
			rm -f "$TMP"
		else
			echo "  不可用: $u"
		fi
	done
	echo "  -- v6 源 --"
	for u in $V6_SOURCES; do
		if fetch_ok "$u" "$TMP" "$V6_RE" "$MIN_V6"; then
			echo "  可用: $u （$(grep -cE "$V6_RE" "$TMP") 条）"
			rm -f "$TMP"
		else
			echo "  不可用: $u"
		fi
	done
	exit 0
	;;
--status)
	if [ -f "$TARGET" ]; then
		echo "  当前列表: $(wc -l < "$TARGET") 条  ($(wc -c < "$TARGET") 字节)"
	else
		echo "  当前列表: 不存在"
	fi
	[ -f "$STATE" ] && echo "  上次结果: $(cat "$STATE")"
	;;
*)
	V4=/tmp/.china_ip_v4.txt
	V6=/tmp/.china_ip_v6.txt
	fetch_first "$V4_SOURCES" "$V4" "$V4_RE" "$MIN_V4" || { set_state fail 0 none "v4 源均不可用"; echo "失败：v4 源均不可用"; exit 1; }
	fetch_first "$V6_SOURCES" "$V6" "$V6_RE" "$MIN_V6" || { set_state fail 0 none "v6 源均不可用"; echo "失败：v6 源均不可用"; exit 1; }

	# 合并去重（v4 段 + v6 段），空行剔除
	cat "$V4" "$V6" | grep -v '^[[:space:]]*$' | sort -u > "$TMP"
	rm -f "$V4" "$V6"

	# 内容完全相同则跳过（避免无谓的 mihomo 重启）
	if [ -f "$TARGET" ] && cmp -s "$TARGET" "$TMP"; then
		lines=$(wc -l < "$TMP")
		rm -f "$TMP"
		set_state skip "$lines" same "内容无变化，未重启"
		echo "已跳过（内容无变化，$(wc -l < "$TARGET") 条）"
		exit 0
	fi

	mv "$TMP" "$TARGET"
	lines=$(wc -l < "$TARGET")

	# 重生成 config 并重启（route-exclude-address 是启动时读取的，需重启）
	if /etc/mihomo/gen-config.sh >/dev/null 2>&1; then
		/etc/init.d/mihomo restart >/dev/null 2>&1
		set_state ok "$lines" v4+v6 "已更新并重启"
		echo "已更新（$lines 条，v4+v6 合并去重）并重启 mihomo"
	else
		set_state fail "$lines" v4+v6 "gen-config 失败，已保留旧列表"
		echo "gen-config 失败，未重启（保留旧列表）"
		exit 1
	fi
	;;
esac
