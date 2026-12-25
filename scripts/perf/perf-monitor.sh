#!/bin/sh
# perf-monitor — 路由器侧性能采样（不写 overlay，全部落 /tmp 内存盘）
#
# 采样项：CPU 使用率、内存、conntrack 数、Wi‑Fi 空口（signal / tx-rx bitrate / retries）。
# 用法：
#   perf-monitor [间隔秒=30] [次数=120] [无线接口=wlan1] [客户端MAC]
# 例：
#   perf-monitor 30 120 wlan1 a4:34:d9:bc:61:5f
# 输出：/tmp/perf-samples.log（每次运行覆盖）
set -u
IV=${1:-30}; N=${2:-120}; IF=${3:-wlan1}; STA=${4:-}
OUT=/tmp/perf-samples.log

# 取 /proc/stat 的 busy / idle 累计值
cpu_snap() { awk '/^cpu /{print $2+$3+$4, $5+$6}' /proc/stat; }

read -r b0 i0 <<EOF
$(cpu_snap)
EOF
echo "ts cpu% mem conntrack wifi" > "$OUT"

i=0
while [ "$i" -lt "$N" ]; do
	sleep "$IV"
	read -r b1 i1 <<EOF
$(cpu_snap)
EOF
	cpu=$(awk -v a="$b0" -v b="$b1" -v c="$i0" -v d="$i1" \
		'BEGIN{t=(b-a)+(d-c); if(t>0) printf "%.0f", (b-a)*100/t; else print 0}')
	mem=$(free -m 2>/dev/null | awk '/Mem:/{print $3"/"$2"MB"}')
	ct=$(wc -l < /proc/net/nf_conntrack 2>/dev/null)
	st=""
	if [ -n "$STA" ] && [ -d "/sys/class/net/$IF" ]; then
		st=$(iw dev "$IF" station get "$STA" 2>/dev/null \
			| grep -E 'signal:|tx bitrate|rx bitrate|tx retries' \
			| tr -s ' \t' ' ' | tr '\n' ';')
	fi
	echo "$(date +%H:%M:%S) ${cpu}% $mem ct=$ct $st" >> "$OUT"
	b0=$b1; i0=$i1; i=$((i + 1))
done
