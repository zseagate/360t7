#!/bin/sh
# purge-bundled —— 一次性、模式化地卸载 BleachWrt 固件自带、本方案不需要的服务，
# 以及它们在 LuCI / 文件系统里的一切残留（幂等，可反复执行）。
#
# 用途：
#   - install.sh 手动部署时调用一次；
#   - /etc/init.d/bleachwrt-postupgrade 在「固件版本变化」（sysupgrade 后首启）时自动调用，
#     保证每次升级又被装回来的 PassWall/OAF/DDNS/DDNSTO 等一次清干净。
#
# 清理维度（每个应用名都覆盖）：
#   1) 包：luci-app-* / luci-i18n-* / 后端包（passwall、appfilter、ddns-scripts-*、ddnsto…）
#   2) LuCI：controller(*.lua)、model/cbi、view、i18n(*.lmo)、menu.d、rpcd acl.d、www view/静态
#   3) 配置：/etc/config/*、uci-defaults、hotplug、init.d/rc.d
#   4) 防火墙：firewall include 里 zerotier/miniupnpd/passwall 等
#
# 保留：luci-app-firewall、luci-app-turboacc（BBR 载体）、代理管理（本方案）、mihomo0 绑定。
set -u

# 需要清理的应用关键字（包名后缀 / LuCI 名 / 配置名）
KEYS="arpbind autoreboot ddns ddnsto eqos filetransfer mwan3 oaf appfilter \
passwall passwall_server serverchan syncdial ttyd upnp upnpd zerotier smartdns"

inst() { opkg list-installed 2>/dev/null | awk '{print $1}'; }
have() { inst | grep -qx "$1"; }

# 1) 先停用并禁用 init，避免卸载中被拉起
for s in passwall passwall_server appfilter ddns ddnsto miniupnpd smartdns ttyd haproxy mwan3 zerotier; do
	[ -x "/etc/init.d/$s" ] && { /etc/init.d/$s stop >/dev/null 2>&1; /etc/init.d/$s disable >/dev/null 2>&1; }
done
# 个别进程由 init 之外拉起，兜底结束（幂等）
killall ttyd mwan3track mwan3rtmon 2>/dev/null || true

# 2) 汇总待卸包：显式名单 + 动态匹配（luci-app-*/luci-i18n-*/ddns-scripts-*）
LIST="mwan3 haproxy appfilter kmod-oaf ddns-scripts ddnsto miniupnpd miniupnpd-iptables \
libminiupnpc smartdns ttyd zerotier passwall passwall_server \
shadowsocks-rust-sslocal shadowsocksr-libev-ssr-local shadowsocksr-libev-ssr-redir"
for k in $KEYS; do
	LIST="$LIST luci-app-$k luci-i18n-$k-zh-cn luci-i18n-$k-en"
done
LIST="$LIST $(inst | grep -E '^(ddns-scripts(-|_)|luci-i18n-(arpbind|autoreboot|ddns|ddnsto|eqos|filetransfer|mwan3|oaf|passwall|ttyd|upnp|zerotier|smartdns)-)')"

# 3) 逐个卸载（整包清除，不保留依赖）
for p in $LIST; do
	have "$p" || continue
	opkg remove --force-depends "$p" >/dev/null 2>&1 || true
done

# 4) 模式化清理文件系统残留
for k in $KEYS; do
	rm -rf \
		/usr/lib/lua/luci/controller/${k}.lua \
		/usr/lib/lua/luci/controller/*/${k}.lua \
		/usr/lib/lua/luci/model/cbi/${k} \
		/usr/lib/lua/luci/model/cbi/${k}.lua \
		/usr/lib/lua/luci/model/cbi/*/${k} \
		/usr/lib/lua/luci/view/${k} \
		/usr/lib/lua/luci/view/${k}.htm \
		/usr/lib/lua/luci/i18n/${k}.*.lmo \
		/usr/lib/lua/luci/${k} \
		/usr/share/luci/menu.d/luci-app-${k}.json \
		/usr/share/rpcd/acl.d/luci-app-${k}.json \
		/www/luci-static/resources/view/${k} \
		/www/luci-static/resources/view/${k}.js \
		/www/luci-static/${k} \
		/etc/config/${k} \
		/etc/uci-defaults/*${k}* \
		/etc/hotplug.d/*/*${k}* \
		/etc/init.d/${k} 2>/dev/null
done
# oaf / appfilter 的固定路径
rm -rf /usr/share/oaf /usr/lib/oaf /etc/oaf /usr/share/appfilter /www/luci-static/resources/view/appfilter \
	/usr/lib/lua/luci/model/cbi/appfilter /usr/lib/lua/luci/controller/appfilter.lua 2>/dev/null
# 明确清理已知的 /etc/config 旧名
rm -f /etc/config/arpbind /etc/config/autoreboot /etc/config/ddns /etc/config/ddnsto \
	/etc/config/eqos /etc/config/filetransfer /etc/config/mwan3 /etc/config/oaf \
	/etc/config/passwall /etc/config/passwall_server /etc/config/serverchan \
	/etc/config/syncdial /etc/config/upnpd /etc/config/zerotier /etc/config/smartdns 2>/dev/null

# 5) 防火墙 include 残留
for s in zerotier miniupnpd passwall passwall_server; do uci -q delete firewall.$s; done
uci -q commit firewall 2>/dev/null || true

# 6) 刷新 LuCI 缓存
rm -f /tmp/luci-indexcache /tmp/luci-indexcache.* 2>/dev/null

logger -t bleachwrt "purge-bundled: 固件自带服务已清理（包+LuCI+配置+防火墙）"
exit 0
