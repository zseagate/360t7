#!/bin/sh
# pre-upgrade-backup — sysupgrade 前一键备份（升级本身保留 overlay，此为"恢复出厂"级保险）
#
# 备份内容：
#   ① mihomo 全套（配置/订阅/密钥/规则/自启脚本/管理页/CGI/LuCI 挂载）→ 走 mihomo-backup
#      （与恢复逻辑一致，排除机场缓存 providers 与 cache.db）
#   ② /etc/config 全套 uci 配置（WiFi/防火墙/dhcp/network/turboacc…）→ preupgrade-*.tgz
#
# 输出：/root/mihomo-backup-*.tgz + /root/preupgrade-YYYYmmdd-HHMMSS.tgz
# ⚠️ 都在路由器 /root（与固件同一块 flash）——升级不丢，但保险起见 scp 一份到电脑。
#
# 用法：sh pre-upgrade-backup.sh

set -eu

echo "== 1. mihomo 备份（mihomo-backup）=="
if [ -x /usr/sbin/mihomo-backup ]; then
	/usr/sbin/mihomo-backup
else
	echo "  [warn] /usr/sbin/mihomo-backup 不存在，跳过（先跑 install.sh）"
fi

echo "== 2. /etc/config 全量备份 =="
STAMP=$(date +%Y%m%d-%H%M%S)
OUT=/root/preupgrade-$STAMP.tgz
EXCL=/tmp/.preupgrade-excl.$$
cat > "$EXCL" <<'EOF'
etc/mihomo/providers
etc/mihomo/cache.db
EOF
tar czf "$OUT" -X "$EXCL" -C / etc/config
rm -f "$EXCL"

echo "== 完成 =="
ls -la /root/mihomo-backup-*.tgz /root/preupgrade-*.tgz 2>/dev/null | tail -4
echo
echo "升级后自检：  /usr/sbin/upgrade-check"
echo "恢复 uci 配置：tar xzf $OUT -C /"
echo "恢复 mihomo ：mihomo-backup restore <最新备份文件>"
echo
echo "⚠️  备份在路由器 /root（同一块 flash）。保险起见拉到电脑："
echo "    scp root@<路由器IP>:/root/preupgrade-$STAMP.tgz ./"
