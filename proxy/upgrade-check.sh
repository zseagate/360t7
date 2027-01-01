#!/bin/sh
# upgrade-check — sysupgrade 升级后自检（mihomo 全套 + DNS/防火墙/面板/cron/残留）
#
# 检查项输出 ✅/❌/⚠️，可自动修复的（DNS 链对齐、mihomo0 补回 zone、代理开关、废弃 GeoIP.dat）
# 默认自动修；内存/overlay 只报告不给方案外操作（可用内存 <15MB 判 FAIL）。
# --check 只查不修。全部通过退出码 0，有 FAIL 退出码 1。
#
# 用法：sh upgrade-check          # 检查 + 自动修复
#       sh upgrade-check --check  # 只检查

set -u
FIX=1
[ "${1:-}" = "--check" ] && FIX=0
PASS=0; FAIL=0; WARN=0
ok()   { printf '  ✅ %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf '  ❌ %s\n' "$1"; FAIL=$((FAIL+1)); }
warn() { printf '  ⚠️  %s\n' "$1"; WARN=$((WARN+1)); }

echo "== 1. mihomo 内核/配置/订阅 =="
if [ -x /usr/bin/mihomo ]; then
	ok "内核存在（$(/usr/bin/mihomo -v 2>/dev/null | head -1)）"
else
	bad "内核缺失（重跑 install.sh 或按 proxy/README 重装）"
fi
[ -f /etc/mihomo/config.yaml ] && ok "config.yaml 存在" || bad "config.yaml 缺失"
if [ -f /etc/mihomo/subs.list ]; then
	ok "订阅 $(grep -c '|' /etc/mihomo/subs.list) 条"
else
	warn "subs.list 缺失"
fi
if [ -s /etc/mihomo/china_ip_list.txt ]; then
	ok "国内旁路表 $(wc -l < /etc/mihomo/china_ip_list.txt) 条"
else
	warn "旁路表缺失（跑 /usr/sbin/chinaip-update）"
fi
if [ -s /etc/mihomo/GeoSite.dat ]; then
	ok "广告规则 GeoSite.dat（$(du -h /etc/mihomo/GeoSite.dat | cut -f1)）"
else
	warn "广告规则缺失（跑 /usr/sbin/adblock-update）"
fi
[ -x /etc/init.d/mihomo ] && ok "init 脚本存在" || bad "init 脚本缺失（重跑 install.sh）"
[ -f /usr/lib/mihomo/dns-chain.sh ] && ok "DNS 链库存在" || bad "dns-chain.sh 缺失（重跑 install.sh）"
if /etc/init.d/mihomo enabled 2>/dev/null; then ok "开机自启"; else bad "未 enable（install.sh 第 11 步会处理）"; fi

echo "== 2. 运行状态与 DNS 链 =="
if /etc/init.d/mihomo status 2>&1 | grep -q "^running"; then
	ok "mihomo running"
else
	bad "mihomo 未运行（/etc/init.d/mihomo start 后复查）"
fi
st=$(/usr/sbin/mihomo-switch status 2>/dev/null || echo unknown)
if [ "$st" = "on" ]; then
	ok "代理状态 on"
elif [ "$st" = "misaligned" ]; then
	if [ "$FIX" -eq 1 ]; then
		if /usr/sbin/mihomo-switch on >/dev/null 2>&1; then ok "DNS 链未对齐，已自动 mihomo-switch on"; else bad "自动对齐失败，请手动 mihomo-switch on"; fi
	else
		warn "DNS 链未对齐（跑 mihomo-switch on）"
	fi
else
	bad "代理状态异常: $st"
fi
if [ "$(uci -q get dhcp.@dnsmasq[0].noresolv)" = "1" ] && uci -q show dhcp 2>/dev/null | grep -q "server='127.0.0.1#1053'"; then
	ok "DNS 链对齐（noresolv=1 → 127.0.0.1#1053）"
elif [ "$FIX" -eq 1 ]; then
	if /usr/sbin/mihomo-switch on >/dev/null 2>&1; then ok "DNS 链未对齐，已修复"; else bad "DNS 链未对齐且修复失败，请手动 mihomo-switch on"; fi
else
	warn "DNS 链未对齐"
fi

echo "== 3. 防火墙 =="
if uci -q show firewall 2>/dev/null | grep -q "device='mihomo0'"; then
	ok "mihomo0 在 LAN zone"
elif [ "$FIX" -eq 1 ]; then
	uci -q del_list firewall.@zone[0].device='mihomo0' 2>/dev/null || true
	uci add_list firewall.@zone[0].device=mihomo0
	uci -q commit firewall
	/etc/init.d/firewall reload >/dev/null 2>&1
	ok "已补回 mihomo0 并 reload（⚠️ 代理开后客户端断网的元凶就是它）"
else
	bad "mihomo0 不在 zone（代理开后客户端断网！手动补：uci add_list firewall.@zone[0].device=mihomo0 && uci commit firewall && /etc/init.d/firewall reload）"
fi
grep -q "ip6tables -t nat -A POSTROUTING" /etc/firewall.user 2>/dev/null && ok "IPv6 NAT 规则在" || warn "IPv6 NAT 规则缺失（install.sh 第 8 步）"

echo "== 4. 管理页与面板 =="
[ -f /www/mihomo/index.html ] && ok "管理页存在" || bad "管理页缺失（重跑 install.sh）"
[ -x /www/cgi-bin/mihomo-sub ] && ok "CGI 存在" || bad "CGI 缺失（重跑 install.sh）"
if curl -s -m 5 "http://127.0.0.1/cgi-bin/mihomo-sub?info=1" 2>/dev/null | grep -q backend; then
	ok "CGI 响应正常"
else
	bad "CGI 无响应（uhttpd？按 AGENTS.md 故障排查）"
fi
if [ -f /etc/mihomo/ui/index.html ]; then
	if curl -s -o /dev/null -m 5 "http://127.0.0.1:9090/ui/" 2>/dev/null; then ok "面板 :9090/ui/ 200"; else bad "面板 404/超时"; fi
else
	warn "面板未装（install.sh 第 12 步）"
fi

echo "== 5. cron / BBR / 残留 =="
grep -q 'mihomo-backup' /etc/crontabs/root 2>/dev/null && ok "备份 cron" || warn "备份 cron 缺失"
grep -q 'adblock-update' /etc/crontabs/root 2>/dev/null && ok "广告 cron" || warn "广告 cron 缺失"
grep -q 'chinaip-update' /etc/crontabs/root 2>/dev/null && ok "CN IP cron" || warn "CN IP cron 缺失"
grep -q 'wan-watchdog' /etc/crontabs/root 2>/dev/null && ok "WAN 看门狗 cron" || warn "看门狗 cron 缺失"
[ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" = "bbr" ] && ok "BBR 启用" || warn "BBR 未启用（install.sh 第 9 步）"
if ps w 2>/dev/null | grep -qE "[m]wan3|[h]aproxy|[t]tyd|[z]erotier|[s]martdns|[p]asswall"; then
	warn "残留服务进程在跑（opkg remove 清理）"
else
	ok "无残留服务"
fi
# 废弃 GeoIP.dat（旧版 mihomo / 旧备份 restore 带回来，16MB；v1.19 只用 geoip.metadb）
if [ -f /etc/mihomo/GeoIP.dat ]; then
	if [ "$FIX" -eq 1 ]; then
		rm -f /etc/mihomo/GeoIP.dat
		ok "已清理废弃 GeoIP.dat（16MB，v1.19 只用 geoip.metadb）"
	else
		warn "存在废弃 GeoIP.dat（16MB，可删：rm -f /etc/mihomo/GeoIP.dat）"
	fi
else
	ok "无废弃 GeoIP.dat"
fi

echo "== 6. 空间与内存 =="
av=$(df -m /overlay 2>/dev/null | awk 'NR==2{print $4}')
if [ "${av:-0}" -ge 5 ] 2>/dev/null; then
	ok "overlay 可用 ${av}MB"
else
	warn "overlay 紧张（可用 ${av:-0}MB < 5MB）"
fi

# 内存：可用 <15MB 视为必须动手（232MB 设备上 mihomo 常驻 ~70MB，
# 可用内存见底时最先被 OOM 杀的就是它，见 docs/perf/2026-12-25-proxy-perf.md §5）
mem_avail=$(( $(awk '/^MemAvailable:/{print $2}' /proc/meminfo) / 1024 ))
if [ "${mem_avail:-0}" -lt 15 ]; then
	bad "内存可用仅 ${mem_avail}MB（<15MB，随时可能 OOM 杀 mihomo）"
	echo "     ① 先查 /tmp（tmpfs=内存盘）：du -sm /tmp/* | sort -rn | head -3"
	echo "     ② 看 RSS 大户：$(for p in /proc/[0-9]*/status; do awk '/^Name:/{n=$2} /^VmRSS:/{printf "%d %s\n", $2, n}' "$p" 2>/dev/null; done | sort -rn | head -3 | awk '{printf "%s(%dMB) ", $2, $1/1024}')"
	echo "     ③ 重启代理释放 Go 堆：/etc/init.d/mihomo restart（断代理约 20s）"
elif [ "${mem_avail:-0}" -lt 25 ]; then
	warn "内存可用 ${mem_avail}MB（15-25MB 偏低，盯住 /tmp 与 mihomo RSS，跌破 15MB 要动手）"
else
	ok "内存可用 ${mem_avail}MB"
fi
oom_n=$(logread 2>/dev/null | grep -c "Out of memory: Killed process")
if [ "${oom_n:-0}" -gt 0 ]; then
	warn "syslog 里有 ${oom_n} 次 OOM kill（logread | grep 'Out of memory' 看是谁；多半是 /tmp 大文件）"
else
	ok "本次 syslog 无 OOM kill"
fi

echo
echo "结果: PASS=$PASS FAIL=$FAIL WARN=$WARN"
if [ "$FAIL" -eq 0 ]; then
	echo "✅ 自检通过（WARN 项按提示处理即可）"
	exit 0
else
	echo "❌ 有 FAIL 项——配置缺失类跑一遍 install.sh（幂等）即可补齐；内存/空间类按上方提示人工处理"
	exit 1
fi
