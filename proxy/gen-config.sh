#!/bin/sh
# 根据 /etc/mihomo/subs.list 与 /etc/mihomo/regions.conf 生成 /etc/mihomo/config.yaml
# subs.list 每行：名称|订阅URL|启用(0/1)
# regions.conf 每行：显示名|节点名正则
CONF=/etc/mihomo/config.yaml
SUBS=/etc/mihomo/subs.list
REGIONS=/etc/mihomo/regions.conf
PROVDIR=/etc/mihomo/providers
SECRET=$(cat /etc/mihomo/.secret 2>/dev/null)

[ -f "$SUBS" ] || : > "$SUBS"

sanitize() { printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '_' | cut -c1-40; }

# 排除机场的"剩余流量/到期/官网"这类假节点
#
# 另外排除「延迟低但吞吐极差」的中转节点：url-test 只能用延迟（gstatic 204）排序，
# 这类节点的 RTT 很漂亮、实际带宽只有 100~500 KB/s，会被自动选成"最快"，
# 表现为"延迟 20ms 但下载 0.1MB/s"。实测（2026-11-12 晚高峰，单连接）：
#   HK Telecom 01/02 ≈ 0.1~0.5 MB/s，HK 03~06 ≈ 4.4~4.6 MB/s；
#   SG Katong / US California ≈ 0.0~0.1 MB/s。
# 需要时可从这里删掉再 gen-config.sh + 重启。
EXCLUDE_FILTER='(?i)(剩余流量|距离下次|套餐到期|官网|到期时间|expire|traffic left|自动选择|节点选择|故障转移|负载均衡|Direct|REJECT|HK ?Telecom|SG ?Katong|US ?California)'

# 若已有 provider 缓存，则判断该正则能否匹配到节点（避免生成空分组）
region_has_nodes() {
	regex=$(printf '%s' "$1" | sed 's/^(?i)//')
	[ -d "$PROVDIR" ] || return 0          # 没有缓存时先都生成
	ls "$PROVDIR"/*.yaml >/dev/null 2>&1 || return 0
	grep -hE '^[[:space:]]*-?[[:space:]]*name:' "$PROVDIR"/*.yaml 2>/dev/null | grep -qiE "$regex" 2>/dev/null
}

# 收集启用的订阅
subs_tmp=/tmp/.subs.enabled
: > "$subs_tmp"
while IFS='|' read -r name url en; do
	[ -z "$name" ] && continue
	case "$name" in \#*) continue;; esac
	[ -z "$url" ] && continue
	[ "${en:-1}" = "0" ] && continue
	printf '%s|%s\n' "$(sanitize "$name")" "$url" >> "$subs_tmp"
done < "$SUBS"
n=$(wc -l < "$subs_tmp")

{
cat <<'STATIC'
mixed-port: 7890
allow-lan: true
bind-address: '*'
mode: rule
log-level: warning
ipv6: true
unified-delay: true
tcp-concurrent: true
find-process-mode: 'off'
external-controller: 0.0.0.0:9090
external-ui: ui
STATIC
[ -n "$SECRET" ] && echo "secret: \"$SECRET\""
cat <<'STATIC2'
profile:
  store-selected: true
sniffer:
  enable: true
  sniff:
    HTTP:
      ports: [80, 8080-8880]
      override-destination: true
    TLS:
      ports: [443, 8443]
    QUIC:
      ports: [443, 8443]
  skip-domain:
    - '+.push.apple.com'
tun:
  enable: true
  stack: system
  device: mihomo0
  auto-route: true
  auto-detect-interface: true
  dns-hijack:
    - 'any:53'
  strict-route: false
  mtu: 1400
  # 国内 IP 旁路：不把中国流量送进 TUN，直接走 WAN（全速），
  # 只让境外流量进 TUN 走代理。列表见 /etc/mihomo/china_ip_list.txt。
  # 效果：代理开时国内下载从 ~136Mbps 提升到线路满速（实测 476Mbps）。
  route-exclude-address:
STATIC2
# 引号 heredoc 不执行命令替换，所以中国 IP 旁路列表单独用循环输出
if [ -s /etc/mihomo/china_ip_list.txt ]; then
  while read -r cidr; do
    [ -n "$cidr" ] && echo "    - '$cidr'"
  done < /etc/mihomo/china_ip_list.txt
else
  echo "    - '0.0.0.0/32'"
fi
cat <<'STATIC3'
dns:
  enable: true
  listen: 0.0.0.0:1053
  # 2026-12-28 关掉：境外 IPv6 不通（机场不支持 v6），但 iOS/客户端是 v6 优先，
  # 每次新连接先试 v6 超时再回落 v4 → 体感慢。关掉后 DNS 不再返回 AAAA，客户端直接走 v4。
  # 代价：国内 IPv6（baidu 等）也不再有 AAAA。
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-filter:
    - '*.lan'
    - '*.local'
    - '*.direct'
    - '*.localhost'
    - '+.push.apple.com'
    # 关键：国内域名必须返回真实 IP，否则 tun.route-exclude-address 永远不命中
    # （fake-ip 下客户端只拿到 198.18.x.x，按真实 IP 的国内旁路形同虚设，
    #   全部流量灌进 TUN，实测国内只有 111Mbps）。2026-12-22 补。
    - 'geosite:cn'
    # 微信/视频号/腾讯 CDN：显式返回真实 IP，配合国内旁路直连（避免偶发 IP 不在表内时进 TUN/代理）
    - '+.qq.com'
    - '+.qpic.cn'
    - '+.gtimg.com'
    - '+.tdnsv5.com'
    - '+.dnsv1.com'
    - '+.qcloudcdn.com'
    - '+.myqcloud.com'
    - '+.tencentcs.com'
    - '+.tencent-cloud.net'
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
  nameserver:
    - https://doh.pub/dns-query
    - https://dns.alidns.com/dns-query
  proxy-server-nameserver:
    - https://doh.pub/dns-query
    - https://dns.alidns.com/dns-query
STATIC3

# ---- 订阅 (proxy-providers) ----
echo "proxy-providers:"
if [ "$n" -gt 0 ]; then
	while IFS='|' read -r name url; do
		echo "  $name:"
		echo "    type: http"
		echo "    url: \"$url\""
		echo "    interval: 3600"
		echo "    path: ./providers/$name.yaml"
		echo "    health-check:"
		echo "      enable: true"
		echo "      url: https://www.gstatic.com/generate_204"
		echo "      interval: 300"
	done < "$subs_tmp"
else
	echo "  {}"
fi

# ---- 策略组 ----
# 设计原则（避免风控）：
#   默认出口 = 第一个可用地区分组（同地区内切换，出口国家不变）
#   Auto     = 跨地区最快，仅作备选，不设为默认
#   Proxy 组同时挂出所有节点（use），可手动钉死某一个节点，选择会持久化
echo "proxy-groups:"

REG_LIST=/tmp/.regions.avail
: > "$REG_LIST"
if [ -f "$REGIONS" ]; then
	while IFS='|' read -r label regex; do
		[ -z "$label" ] && continue
		case "$label" in \#*) continue;; esac
		[ -z "$regex" ] && continue
		region_has_nodes "$regex" || continue
		printf '%s|%s\n' "$label" "$regex" >> "$REG_LIST"
	done < "$REGIONS"
fi
first_region=$(head -1 "$REG_LIST" 2>/dev/null | cut -d'|' -f1)

echo "  - name: Proxy"
echo "    type: select"
echo "    proxies:"
[ -n "$first_region" ] && echo "      - $first_region"
echo "      - Auto"
echo "      - DIRECT"
if [ -s "$REG_LIST" ]; then
	tail -n +2 "$REG_LIST" | while IFS='|' read -r label regex; do
		echo "      - $label"
	done
fi
if [ "$n" -gt 0 ]; then
	while IFS='|' read -r name url; do
		echo "      - sub-$name"
	done < "$subs_tmp"
	echo "    exclude-filter: \"$EXCLUDE_FILTER\""
	echo "    use:"
	while IFS='|' read -r name url; do echo "      - $name"; done < "$subs_tmp"
fi

echo "  - name: Auto"
echo "    type: url-test"
echo "    url: https://www.gstatic.com/generate_204"
echo "    interval: 300"
echo "    tolerance: 80"
echo "    proxies:"
echo "      - DIRECT"
if [ "$n" -gt 0 ]; then
	echo "    exclude-filter: \"$EXCLUDE_FILTER\""
	echo "    use:"
	while IFS='|' read -r name url; do echo "      - $name"; done < "$subs_tmp"
fi

# 地区分组：同地区内自动选最快（tolerance 放宽，减少无谓切换）
if [ -s "$REG_LIST" ]; then
	while IFS='|' read -r label regex; do
		echo "  - name: $label"
		echo "    type: url-test"
		echo "    url: https://www.gstatic.com/generate_204"
		echo "    interval: 300"
		echo "    tolerance: 80"
		echo "    proxies:"
		echo "      - DIRECT"
		if [ "$n" -gt 0 ]; then
			echo "    filter: \"$regex\""
			echo "    exclude-filter: \"$EXCLUDE_FILTER\""
			echo "    use:"
			while IFS='|' read -r name url; do echo "      - $name"; done < "$subs_tmp"
		fi
	done < "$REG_LIST"
fi

# 每个订阅一个分组
if [ "$n" -gt 0 ]; then
	while IFS='|' read -r name url; do
		echo "  - name: sub-$name"
		echo "    type: select"
		echo "    proxies:"
		echo "      - DIRECT"
		echo "    exclude-filter: \"$EXCLUDE_FILTER\""
		echo "    use:"
		echo "      - $name"
	done < "$subs_tmp"
fi

# ---- 规则 ----
# 广告拦截开关：/etc/mihomo/adblock.enabled（1=启用，0=停用），缺省视为启用
ADB=1
[ -f /etc/mihomo/adblock.enabled ] && ADB=$(cat /etc/mihomo/adblock.enabled 2>/dev/null)
case "$ADB" in 0) ;; *) ADB=1 ;; esac

if [ "$ADB" = "1" ]; then
	# 广告拦截用 mihomo 内置 GEOSITE（GeoSite.dat 里的 category-ads-all）。
	# 为什么不用 anti-ad 的 RULE-SET：mihomo v1.19.35 上 file 型 rule-provider
	# 匹配失效（旧内核正常）；改内联显式规则又能匹配但 97k 条占用 ~107MB，
	# 232MB 设备会 OOM。GEOSITE 用紧凑二进制匹配器，实测 RSS ~58MB、拦截正常。
	GS=/etc/mihomo/GeoSite.dat
	[ -f "$GS" ] || GS=/etc/mihomo/geosite.dat
	if [ -f "$GS" ]; then
		echo "rules:"
		echo "  - GEOSITE,category-ads-all,REJECT"
	else
		echo "rules:"
	fi
else
	echo "rules:"
fi

GEOSITE_FILE=/etc/mihomo/GeoSite.dat
[ -f "$GEOSITE_FILE" ] || GEOSITE_FILE=/etc/mihomo/geosite.dat
[ -f "$GEOSITE_FILE" ] && echo "  - GEOSITE,cn,DIRECT"
cat <<'RULES'
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve
  - IP-CIDR6,fc00::/7,DIRECT,no-resolve
  - IP-CIDR6,fe80::/10,DIRECT,no-resolve
  # 微信/视频号/腾讯 CDN 强制直连（兜底：即使 IP 未被 GEOIP,CN 命中也不走代理）
  - DOMAIN-SUFFIX,qq.com,DIRECT
  - DOMAIN-SUFFIX,qpic.cn,DIRECT
  - DOMAIN-SUFFIX,gtimg.com,DIRECT
  - DOMAIN-SUFFIX,tdnsv5.com,DIRECT
  - DOMAIN-SUFFIX,dnsv1.com,DIRECT
  - DOMAIN-SUFFIX,qcloudcdn.com,DIRECT
  - DOMAIN-SUFFIX,myqcloud.com,DIRECT
  - DOMAIN-SUFFIX,tencentcs.com,DIRECT
  - DOMAIN-SUFFIX,tencent-cloud.net,DIRECT
  # Apple 服务强制直连（2026-12-28 排查 iPhone XR 慢时加：此前无 Apple 规则，
  # iCloud/推送/App Store 全落到 MATCH 走代理，免费机场只有 20-30Mbps + 100ms RTT）
  - DOMAIN-SUFFIX,apple.com,DIRECT
  - DOMAIN-SUFFIX,icloud.com,DIRECT
  - DOMAIN-SUFFIX,mzstatic.com,DIRECT
  - DOMAIN-SUFFIX,cdn-apple.com,DIRECT
  - DOMAIN-SUFFIX,aaplimg.com,DIRECT
  - DOMAIN-SUFFIX,itunes.com,DIRECT
  - DOMAIN-SUFFIX,me.com,DIRECT
  - DOMAIN-SUFFIX,icloud-content.com,DIRECT
  - DOMAIN-SUFFIX,apple-cloudkit.com,DIRECT
  - DOMAIN-SUFFIX,appstore.com,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,Proxy
RULES
} > "$CONF.tmp"

if /usr/bin/mihomo -t -d /etc/mihomo -f "$CONF.tmp" >/tmp/mihomo-check.log 2>&1; then
	mv "$CONF.tmp" "$CONF"
	rm -f "$subs_tmp" "$REG_LIST"
	echo "config OK -> $CONF"
else
	echo "config INVALID, keep old:"; tail -5 /tmp/mihomo-check.log
	rm -f "$CONF.tmp" "$subs_tmp" "$REG_LIST"
	exit 1
fi
