#!/bin/sh
# install.sh —— 在 OpenWrt 路由器上部署「mihomo 代理 + 广告拦截 + 网页管理」
#
# 适合：OpenWrt 24.10 / aarch64（如 360T7 / MT7981），内存 ≥ 200MB，overlay 剩余 ≥ 10MB
# 特点：纯 TUN 模式，不依赖 firewall4 / nft 表 inet fw4（老 iptables 固件也能跑）
#
# 用法：
#   sh install.sh --dry-run     # 只打印将要做什么
#   sh install.sh --self-test   # 先跑 dns-chain 单元自测，通过后再部署
#   sh install.sh               # 直接执行
#   （可组合：--self-test --dry-run）
#
# 前置：先把 mihomo 内核放到 /usr/bin/mihomo（可用 /usr/sbin/fetch-mihomo 或见 README）
set -eu

DRY=0
SELFTEST=0
for a in "$@"; do
	case "$a" in
		--dry-run)   DRY=1 ;;
		--self-test) SELFTEST=1 ;;
		*) echo "未知参数: $a（可用 --dry-run / --self-test）"; exit 1 ;;
	esac
done

SRC=$(cd "$(dirname "$0")" && pwd)
# 统一镜像策略（install.sh 与 fetch-mihomo.sh 共用）
[ -f "$SRC/mirror.sh" ] && . "$SRC/mirror.sh"

say() { printf '\033[36m== %s\033[0m\n' "$*"; }
run() { if [ "$DRY" -eq 1 ]; then echo "  [dry] $*"; else "$@"; fi; }

if [ "$SELFTEST" -eq 1 ]; then
	say "self-test. dns-chain 单元自测（不碰真实系统）"
	if [ -f "$SRC/dns-chain-selftest.sh" ]; then
		if sh "$SRC/dns-chain-selftest.sh"; then
			echo "  ✅ dns-chain 自测通过"
		else
			echo "  ❌ dns-chain 自测失败，已中止部署"; exit 1
		fi
	else
		echo "  [warn] 缺少 dns-chain-selftest.sh，跳过自测"
	fi
fi

say "0. 环境检查"
[ -x /usr/bin/mihomo ] || { echo "缺少 /usr/bin/mihomo，请先安装内核（可用 /usr/sbin/fetch-mihomo 或见 README）"; exit 1; }
[ -e /dev/net/tun ] || { echo "缺少 /dev/net/tun（需要 kmod-tun）"; exit 1; }
avail=$(df -m /overlay | awk 'NR==2{print $4}')
if [ "$avail" -lt 10 ]; then
	if [ "$DRY" -eq 1 ]; then
		echo "  [warn] overlay 仅剩 ${avail}MB（真实执行要求 ≥10MB，dry-run 继续）"
	else
		echo "overlay 仅剩 ${avail}MB，请先腾出 10MB 以上"; exit 1
	fi
fi
echo "  mihomo: $(/usr/bin/mihomo -v | head -1)"
echo "  overlay 可用: ${avail}MB"

say "1. 创建目录"
for d in /etc/mihomo /etc/mihomo/providers /etc/mihomo/rules /etc/mihomo/ui \
         /usr/lib/mihomo /www/mihomo /www/cgi-bin /usr/lib/lua/luci/controller /usr/lib/lua/luci/view; do
	run mkdir -p "$d"
done
# GeoIP.dat 是旧版 mihomo / 旧备份 restore 带回来的废弃数据库（v1.19 只用 geoip.metadb），
# 16MB 纯占 overlay，且会让 mihomo 启动时 mmap 它、加剧内存压力 → 一律清掉。
if [ -f /etc/mihomo/GeoIP.dat ]; then
	echo "  清理废弃 GeoIP.dat（16MB，v1.19 只用 geoip.metadb）"
	run rm -f /etc/mihomo/GeoIP.dat
fi

say "2. 安装脚本与页面"
run cp "$SRC/gen-config.sh"          /etc/mihomo/gen-config.sh
run cp "$SRC/regions.conf"           /etc/mihomo/regions.conf
run cp "$SRC/mihomo.init"            /etc/init.d/mihomo
run cp "$SRC/dns-chain.sh"           /usr/lib/mihomo/dns-chain.sh
run cp "$SRC/mirror.sh"              /usr/lib/mihomo/mirror.sh
run cp "$SRC/adblock-update.sh"      /usr/sbin/adblock-update
run cp "$SRC/mihomo-backup.sh"       /usr/sbin/mihomo-backup
run cp "$SRC/mihomo-switch.sh"       /usr/sbin/mihomo-switch
run cp "$SRC/chinaip-update.sh"      /usr/sbin/chinaip-update
run cp "$SRC/fetch-mihomo.sh"        /usr/sbin/fetch-mihomo
run cp "$SRC/purge-bundled.sh"       /usr/sbin/purge-bundled
run cp "$SRC/wan-watchdog.sh"        /usr/bin/wan-watchdog.sh
run cp "$SRC/apply-ui-patch.sh"      /usr/sbin/apply-ui-patch.sh
run cp "$SRC/www/cgi-bin/mihomo-sub" /www/cgi-bin/mihomo-sub
run cp "$SRC/www/mihomo/index.html"  /www/mihomo/index.html
run cp "$SRC/luci/controller/mihomo_ui.lua" /usr/lib/lua/luci/controller/mihomo_ui.lua
run cp "$SRC/luci/view/mihomo_ui.htm"       /usr/lib/lua/luci/view/mihomo_ui.htm
[ -f "$SRC/pre-upgrade-backup.sh" ] && run cp "$SRC/pre-upgrade-backup.sh" /usr/sbin/pre-upgrade-backup
[ -f "$SRC/upgrade-check.sh" ]     && run cp "$SRC/upgrade-check.sh"     /usr/sbin/upgrade-check
# 升级后自动清理：首启自检 init（purge-bundled 已在上面安装）
run cp "$SRC/postupgrade.init"       /etc/init.d/bleachwrt-postupgrade

run chmod 755 /etc/mihomo/gen-config.sh /etc/init.d/mihomo \
	/usr/lib/mihomo/dns-chain.sh \
	/usr/lib/mihomo/mirror.sh \
	/usr/sbin/adblock-update /usr/sbin/mihomo-backup \
	/usr/sbin/mihomo-switch /usr/sbin/chinaip-update /usr/sbin/fetch-mihomo \
	/usr/sbin/purge-bundled /etc/init.d/bleachwrt-postupgrade \
	/usr/bin/wan-watchdog.sh /usr/sbin/apply-ui-patch.sh \
	/www/cgi-bin/mihomo-sub \
	/usr/sbin/pre-upgrade-backup /usr/sbin/upgrade-check

say "3. 初始化凭据与订阅列表"
if [ -s /etc/mihomo/.secret ]; then
	echo "  secret 已存在，保留"
else
	run sh -c 'openssl rand -hex 12 > /etc/mihomo/.secret'
	run chmod 600 /etc/mihomo/.secret
	echo "  已生成新 secret: $(cat /etc/mihomo/.secret 2>/dev/null || echo '(dry-run)')"
fi
[ -f /etc/mihomo/subs.list ] || run sh -c ': > /tmp/subs.list && cp /tmp/subs.list /etc/mihomo/subs.list'

say "4. 生成配置（此时还没有订阅，先跑通直连）"
run /etc/mihomo/gen-config.sh

say "5. 下发客户端 DNS（option 6）"
# DNS 链（noresolv / server=1053）不在这里设置：由 /etc/init.d/mihomo 在 mihomo
# 启动、确认 1053 就绪后再切；未就绪则回退系统 DNS（见 /usr/lib/mihomo/dns-chain.sh）。
# 这里只显式下发路由器自身作为客户端 DNS。
LANIP=$(uci -q get network.lan.ipaddr 2>/dev/null || true)
[ -n "${LANIP:-}" ] || LANIP=192.168.9.1
run sh -c "uci -q del_list dhcp.lan.dhcp_option='6,$LANIP' 2>/dev/null || true"
run uci add_list dhcp.lan.dhcp_option=6,"$LANIP"
run uci commit dhcp
echo "  客户端 DNS → $LANIP"

say "6. TUN 接口加入 LAN 区域（否则 LAN→tun 转发会被丢）"
# ⚠️ mihomo0 必须在防火墙 zone 里，代理开/关都不可删！
# 清理服务时 NEVER 动 firewall.@zone[0].device 里的 mihomo0
run sh -c "uci -q del_list firewall.@zone[0].device='mihomo0' 2>/dev/null || true"
run uci add_list firewall.@zone[0].device=mihomo0
run uci commit firewall

say "7. 加入 sysupgrade 保留清单"
if [ "$DRY" -eq 0 ]; then
	for f in /etc/mihomo/ /usr/bin/mihomo /etc/init.d/mihomo /usr/lib/mihomo/dns-chain.sh \
	         /usr/lib/mihomo/mirror.sh \
	         /www/mihomo/ /www/cgi-bin/mihomo-sub /usr/sbin/adblock-update /usr/sbin/mihomo-backup \
	         /usr/sbin/mihomo-switch /usr/sbin/chinaip-update /usr/sbin/fetch-mihomo \
	         /usr/sbin/purge-bundled /etc/init.d/bleachwrt-postupgrade /etc/bleachwrt/ \
	         /usr/bin/wan-watchdog.sh /usr/sbin/apply-ui-patch.sh \
	         /usr/lib/lua/luci/controller/mihomo_ui.lua /usr/lib/lua/luci/view/mihomo_ui.htm \
	         /usr/sbin/pre-upgrade-backup /usr/sbin/upgrade-check; do
		grep -qx "$f" /etc/sysupgrade.conf 2>/dev/null || echo "$f" >> /etc/sysupgrade.conf
	done
	echo "  已写入 /etc/sysupgrade.conf"
else
	echo "  [dry] 追加保留条目到 /etc/sysupgrade.conf"
fi

say "8. IPv6 NAT（fw3 不自动生成 masq_i6，手动写 /etc/firewall.user）"
# 源前缀必须取自本机 ULA：恢复出厂/重刷后 ula_prefix 会变（曾出现写死 fd67:…/48、
# 实际是 fd42:…/48 的情况，导致 ULA 侧 IPv6 出网不通）。发现前缀不符要重写而不是跳过。
ULA_PREFIX=$(uci -q get network.globals.ula_prefix)
[ -n "$ULA_PREFIX" ] || ULA_PREFIX=fd00::/48
if [ "$DRY" -eq 0 ]; then
	run sh -c "grep -q -- '-s $ULA_PREFIX -o pppoe-wan -j MASQUERADE' /etc/firewall.user 2>/dev/null || { \
		sed -i '/^# IPv6 NAT/d;/ip6tables -t nat -A POSTROUTING/d' /etc/firewall.user 2>/dev/null; \
		printf '%s\n' '# IPv6 NAT（手动固化，fw3 不自动生成 masq_i6）' \
		'ip6tables -t nat -A POSTROUTING -s $ULA_PREFIX -o pppoe-wan -j MASQUERADE' >> /etc/firewall.user; }"
	run /etc/init.d/firewall reload
else
	echo "  [dry] 追加 IPv6 NAT 到 /etc/firewall.user（前缀取 network.globals.ula_prefix，幂等）"
fi

say "9. BBR 拥塞控制"
# BBR 由 turboacc 的 bbr_cca=1 启用（本固件 turboacc init 读 bbr_cca 键）；
# sysctl.d 兜底固化，重启后仍生效。
# 注意：本内核不支持运行时改 qdisc（写 fq 静默失败），fq_codel 下 BBR 照常工作
if [ "$DRY" -eq 0 ]; then
	run sh -c 'uci -q get turboacc.config.bbr_cca | grep -q 1 || uci set turboacc.config.bbr_cca=1'
	run sh -c 'uci -q commit turboacc'
	run printf '%s\n' "net.ipv4.tcp_congestion_control=bbr" > /etc/sysctl.d/99-bbr.conf
	run sysctl -w net.ipv4.tcp_congestion_control=bbr
	# 持久化：sysctl.d 文件加入 sysupgrade 保留清单，否则下次升级丢失（turboacc 的 bbr_cca 在 /etc/config 里本就保留）
	run sh -c 'grep -qx /etc/sysctl.d/99-bbr.conf /etc/sysupgrade.conf 2>/dev/null || echo /etc/sysctl.d/99-bbr.conf >> /etc/sysupgrade.conf'
	echo "  tcp_congestion_control = $(sysctl -n net.ipv4.tcp_congestion_control)（应为 bbr）"
else
	echo "  [dry] turboacc bbr_cca=1 + /etc/sysctl.d/99-bbr.conf"
fi

say "10. 清理固件自带服务（purge-bundled）"
# 统一由 purge-bundled 处理：停用/卸载 PassWall、OAF、DDNS、DDNSTO、UPnP、ZeroTier、
# SmartDNS、ttyd、mwan3、haproxy 等，并清掉其 LuCI/配置/防火墙残留。
# 保留：luci-app-firewall、luci-app-turboacc、代理管理、mihomo0 绑定。
# ⚠️ NEVER 动 firewall.@zone[0].device 里的 mihomo0。
if [ "$DRY" -eq 0 ]; then
	run /etc/init.d/bleachwrt-postupgrade enable
	run sh -c '. /etc/openwrt_release 2>/dev/null; mkdir -p /etc/bleachwrt; \
		echo "${DISTRIB_REVISION:-unknown}" > /etc/bleachwrt/fwrev'
	run /usr/sbin/purge-bundled
	run /etc/init.d/uhttpd restart
	echo "  剩余 luci-app: $(opkg list-installed | grep 'luci-app' | awk '{print $1}' | tr '\n' ' ')"
else
	echo "  [dry] 部署/启用升级后自动清理并执行 purge-bundled"
fi

say "11. 启动服务"
run /etc/init.d/mihomo enable
run /etc/init.d/firewall reload
run /etc/init.d/dnsmasq restart
run /etc/init.d/mihomo restart

say "12. 部署 metacubexd 节点面板（:9090/ui/）"
# external-ui: ui 已在 gen-config.sh 里指向 /etc/mihomo/ui；面板装好后 :9090/ui/ 可用
if [ -f /etc/mihomo/ui/index.html ]; then
	echo "  面板已存在，跳过下载"
else
	ok=0
	if mirror_release /tmp/mcd.tgz 'gzip -t /tmp/mcd.tgz' MetaCubeX/metacubexd latest compressed-dist.tgz; then
		ok=1
	fi
	if [ "$ok" -eq 1 ]; then
		run mkdir -p /etc/mihomo/ui
		run tar xzf /tmp/mcd.tgz -C /etc/mihomo/ui
		run rm -f /tmp/mcd.tgz
	else
		# 镜像都失败：重启 mihomo 让内核自带的「UI 目录为空时自动下载」兜底（实测有效）
		echo "  [info] 镜像下载失败，重启 mihomo 让内核自动下载面板…"
		[ -d /etc/mihomo/ui ] || run mkdir -p /etc/mihomo/ui
		run /etc/init.d/mihomo restart
		if [ "$DRY" -eq 0 ]; then
			i=0
			while [ ! -f /etc/mihomo/ui/index.html ] && [ "$i" -lt 60 ]; do
				sleep 1; i=$((i + 1))
			done
		fi
		[ -f /etc/mihomo/ui/index.html ] || echo "  [warn] 面板下载失败，可稍后手动装（见 proxy/README）"
	fi
fi
# 自定义三件套（幂等：有面板就补齐，与是否刚下载无关）
# ① connect.html 免登录页 ② 版本标签（</body> 前，SW 缓存需硬刷新）③ UI 补丁
if [ -f /etc/mihomo/ui/index.html ]; then
	run cp -f "$SRC/panel-connect.html" /etc/mihomo/ui/connect.html
	if [ -f "$SRC/panel-version-tag.html" ] && grep -q '</body>' /etc/mihomo/ui/index.html 2>/dev/null; then
		if grep -q '版本标识' /etc/mihomo/ui/index.html 2>/dev/null; then
			echo "  版本标签已存在"
		else
			if [ "$DRY" -eq 0 ]; then
				awk -v tf="$SRC/panel-version-tag.html" '
					/<\/body>/ && !ins {
						ins = 1
						while ((getline line < tf) > 0) print line
						close(tf)
					}
					{ print }' /etc/mihomo/ui/index.html > /etc/mihomo/ui/index.html.tmp &&
					mv /etc/mihomo/ui/index.html.tmp /etc/mihomo/ui/index.html
			else
				echo "  [dry] 注入版本标签"
			fi
			echo "  已注入版本标签"
		fi
	fi
	# 免登录由 connect.html 写入 localStorage 端点完成；apply-ui-patch 仅保留给旧版面板手动使用，
	# 不再自动执行（新版 metacubexd 的 JS 模式已变化，自动补丁只会告警）。
	run /etc/init.d/mihomo restart
	echo "  面板就绪: http://<路由器IP>:9090/ui/（connect.html 免登录）"
fi

say "13. 初始化广告规则（需要外网）"
# mihomo 刚重启时 API/DNS 可能还没就绪，失败不阻断后续步骤
run /usr/sbin/adblock-update || echo "  [warn] 广告规则更新失败，保留旧规则"

say "14. 定时任务"
if [ "$DRY" -eq 0 ]; then
	grep -q 'mihomo-backup'   /etc/crontabs/root 2>/dev/null || echo "0 4 * * 1 /usr/sbin/mihomo-backup KEEP=7 >/dev/null 2>&1" >> /etc/crontabs/root
	grep -q 'adblock-update'  /etc/crontabs/root 2>/dev/null || echo "30 4 * * * /usr/sbin/adblock-update >/dev/null 2>&1" >> /etc/crontabs/root
	grep -q 'chinaip-update'  /etc/crontabs/root 2>/dev/null || echo "50 4 * * 1 /usr/sbin/chinaip-update >/dev/null 2>&1" >> /etc/crontabs/root
	grep -q 'wan-watchdog'    /etc/crontabs/root 2>/dev/null || echo "* * * * * /usr/bin/wan-watchdog.sh" >> /etc/crontabs/root
	# 删固件自带 coremark cron 与旧 mesh 时代的 roam-stats cron（单机后已无意义）
	sed -i '/coremark/d; /roam-stats/d' /etc/crontabs/root 2>/dev/null || true
	/etc/init.d/cron restart
	echo "  已添加：周一 4:00 备份（KEEP=7）、每天 4:30 更新广告规则、每周一 4:50 更新 CN IP、每分钟 WAN 看门狗"
fi

say "完成"
cat <<EOF

接下来：
  1) 浏览器打开  http://<路由器IP>/mihomo/   添加订阅（名称 + Clash 订阅链接）
  2) 面板密钥：cat /etc/mihomo/.secret
  3) 面板地址：http://<路由器IP>:9090/ui/
  4) LuCI 菜单：服务 → 代理管理（已通过 iframe 挂载）

提示：默认出口锁定单一地区（香港），避免出口 IP 跨国跳变触发风控。
EOF
