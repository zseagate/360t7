#!/bin/sh
# 360T7 Mesh 回程诊断（2.4G → 5G 改造前后都用它取证）
# 用法: 在能 SSH 到两台路由器的机器上运行
#   sh mesh-5g-backhaul.sh                  # 只诊断
#   sh mesh-5g-backhaul.sh <主路由IP> <对端IP> [被观测客户端IP]
#
# 改造步骤见 README §1.1「5G 回程改造实录」；本脚本默认只读，不修改任何配置。

MAIN="${1:-192.168.9.1}"
PEER="${2:-192.168.9.2}"
CLIENT="${3:-}"          # 可选：一台客户端 IP，用来量端到端

say(){ echo ""; echo "=== $* ==="; }

say "1. 回程 station dump（信号/速率/重传）"
for h in "$PEER" "$MAIN"; do
	echo "--- $h"
	ssh "root@$h" 'for i in $(iw dev 2>/dev/null | awk "/type mesh point/{print p} {p=\$2}"); do
		echo "[$i]"; iw dev "$i" station dump 2>/dev/null | grep -E "^Station|signal|tx bitrate|rx bitrate|tx failed|tx retries"
	done' 2>/dev/null
done

say "2. mpath（mesh 邻居表）"
for h in "$PEER" "$MAIN"; do
	echo "--- $h"
	ssh "root@$h" 'for i in $(iw dev 2>/dev/null | awk "/type mesh point/{print p} {p=\$2}"); do iw dev "$i" mpath dump 2>/dev/null; done' 2>/dev/null
done

say "3. 两台互 ping（跨 mesh 延迟/丢包）"
ping -c 10 "$PEER" 2>/dev/null | tail -3

if [ -n "$CLIENT" ]; then
	say "4. 端到端：客户端 $CLIENT"
	ping -c 20 -i 0.2 "$CLIENT" 2>/dev/null | tail -3
fi

say "5. mesh 接口是否在 br-lan（缺它 = plink ESTAB 但 L2 不通）"
ssh "root@$MAIN" 'brctl show br-lan 2>/dev/null | grep -E "wlan|bridge"' 2>/dev/null

echo ""
echo "判读：回程 -45dBm / 1200.9Mbps 双流、tx failed <5%、metric 个位数 = 5G 回程正常；"
echo "      -90dBm 级 + tx failed >20% + metric 两三百 = 还在 2.4G 劣化回程上。"
