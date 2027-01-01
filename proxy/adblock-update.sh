#!/bin/sh
# adblock-update — 自动更新 mihomo 的广告拦截数据（GeoSite.dat 的 category-ads-all）
#
# 用法:
#   adblock-update            更新 GeoSite.dat 并热重载 mihomo
#   adblock-update --check    只检查各源是否可用，不落盘
#   adblock-update --status   显示当前状态
#
# 由 cron 每日调用（见 /etc/crontabs/root）：
#   30 4 * * * /usr/sbin/adblock-update >/dev/null 2>&1
#
# 背景：mihomo v1.19.35 上 file 型 rule-provider 匹配失效（旧内核正常），
#   内联 97k 显式规则又能匹配但占用 ~107MB，232MB 设备会 OOM。
#   改用内置 GEOSITE（紧凑二进制匹配器，RSS ~58MB，实测拦截正常）。

set -u
TARGET=/etc/mihomo/GeoSite.dat
ALIAS=/etc/mihomo/geosite.dat
TMP=/tmp/.geosite.dat
MIN_BYTES=1000000        # 少于 1MB 视为下载不完整，放弃本次更新
STATE=/etc/mihomo/rules/adblock.state

# 记录最近一次运行结果，供网页/命令查看：时间|状态|条数|来源|说明
set_state() {
	printf '%s|%s|%s|%s|%s\n' "$(date '+%F %T')" "$1" "${2:-0}" "${3:-}" "${4:-}" > "$STATE" 2>/dev/null
}

SOURCES="
https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geosite.dat
https://gh-proxy.com/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat
https://ghproxy.net/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat
"

fetch_ok() {
	# $1=url  $2=输出文件；成功返回 0
	curl -m 180 -sSL --retry 2 --retry-delay 2 -o "$2" "$1" 2>/dev/null || return 1
	[ -s "$2" ] || return 1
	size=$(wc -c < "$2")
	[ "$size" -gt "$MIN_BYTES" ] || return 1
	# 粗校验：GeoSite 是 protobuf 二进制，检查非空且不是 HTML 错误页
	head -c 64 "$2" | grep -q "html" && return 1
	return 0
}

reload_mihomo() {
	SEC=$(cat /etc/mihomo/.secret 2>/dev/null)
	code=$(curl -sS -o /dev/null -w '%{http_code}' -m 30 \
		-X PUT -H "Authorization: Bearer $SEC" -H 'Content-Type: application/json' \
		-d '{"path":"/etc/mihomo/config.yaml"}' \
		'http://127.0.0.1:9090/configs?force=true' 2>/dev/null)
	if [ "$code" = "204" ] || [ "$code" = "200" ]; then
		echo "   已热重载 mihomo（HTTP $code）"
		return 0
	fi
	echo "   热重载失败(HTTP ${code:-timeout})，改为重启服务"
	/etc/init.d/mihomo restart
	return 0
}

status() {
	if [ -f "$TARGET" ]; then
		printf "GeoSite 数据: %s\n" "$TARGET"
		printf "  大小: %s\n" "$(du -h "$TARGET" | cut -f1)"
		printf "  更新于: %s\n" "$(date -r "$TARGET" '+%Y-%m-%d %H:%M')"
	else
		echo "GeoSite 数据不存在: $TARGET"
	fi
	if [ -f "$STATE" ]; then
		echo "最近运行: $(cat "$STATE" | awk -F'|' '{printf "%s  状态=%s", $1,$2}')"
	fi
	SEC=$(cat /etc/mihomo/.secret 2>/dev/null)
	echo "mihomo 侧广告规则:"
	curl -sS -m 10 -H "Authorization: Bearer ${SEC:-}" http://127.0.0.1:9090/rules 2>/dev/null |
		sed 's/},{/}\n{/g' | grep -o '"type":"GeoSite"[^}]*' | head -1
}

case "${1:-update}" in
	--status|status) status; exit 0 ;;
	--check|check)
		for u in $SOURCES; do
			printf "%-100s " "$(echo "$u" | cut -c1-70)"
			curl -m 60 -sSL -o /dev/null -w "%{http_code} %{size_download}B %{time_total}s\n" "$u" 2>&1 | tail -1
		done
		exit 0 ;;
esac

echo "== adblock-update $(date '+%F %T') =="
echo "[1/3] 下载 GeoSite.dat"
got=""
for u in $SOURCES; do
	printf "  尝试 %s ... " "$(echo "$u" | cut -c1-58)"
	if fetch_ok "$u" "$TMP"; then
		echo "OK ($(du -h "$TMP" | cut -f1))"
		got="$u"
		break
	fi
	echo "失败"
done
[ -n "$got" ] || { echo "❌ 所有源均失败，保留旧数据"; rm -f "$TMP"; set_state fail 0 "" "所有源失败"; exit 1; }

echo "[2/3] 校验"
size=$(wc -c < "$TMP")
echo "  大小: $size 字节"
if [ "$size" -lt "$MIN_BYTES" ]; then
	echo "❌ 文件过小，保留旧数据"
	rm -f "$TMP"
	set_state fail 0 "$got" "文件过小"
	exit 1
fi
oldmd5=$(md5sum "$TARGET" 2>/dev/null | cut -d' ' -f1)
newmd5=$(md5sum "$TMP" | cut -d' ' -f1)
if [ -n "$oldmd5" ] && [ "$oldmd5" = "$newmd5" ]; then
	echo "ℹ️ 与现有数据一致，无需更新"
	rm -f "$TMP"
	set_state skip 0 "$got" "内容无变化"
	exit 0
fi

echo "[3/3] 落盘并重载"
mkdir -p "$(dirname "$TARGET")"
if cp "$TMP" "$TARGET.new" && mv "$TARGET.new" "$TARGET"; then
	cp -f "$TARGET" "$ALIAS" 2>/dev/null
	echo "  已更新 GeoSite.dat（$size 字节）"
	# 配置里是 GEOSITE,category-ads-all,REJECT（gen-config 生成），重新生成后热重载
	sh /etc/mihomo/gen-config.sh >/dev/null 2>&1 || echo "  [warn] gen-config 失败，沿用旧配置"
	reload_mihomo
	cnt=$(curl -sS -m 5 -H "Authorization: Bearer $(cat /etc/mihomo/.secret 2>/dev/null)" \
		'http://127.0.0.1:9090/rules' 2>/dev/null |
		tr '}' '\n' | sed -n 's/.*"type":"GeoSite","payload":"category-ads-all".*"size":\([0-9]*\).*/\1/p' | head -1)
	case "${cnt:-}" in ''|*[!0-9]*) cnt=0 ;; esac
	set_state ok "$cnt" "$got" "GeoSite(category-ads-all) 更新成功"
else
	echo "❌ 写入失败"
	rm -f "$TARGET.new"
	set_state fail 0 "$got" "写入失败"
	exit 1
fi
rm -f "$TMP"
echo "✅ 完成"
