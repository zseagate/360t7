#!/bin/bash
# perf-run — 代理平台性能测试复现脚本（在局域网一台 Linux 客户端上运行）
#
# 依赖：curl、dig、ssh 到路由器（root，免密或配合 SSH_ASKPASS）
# 用法：
#   perf-run baseline            # 关代理：国内多流 4/8/16、单流、DNS、ping
#   perf-run proxy               # 开代理：三地区 单流/4/8/16 流、上传、DNS
#   perf-run tune                # 单变量 A/B：MTU / TUN stack（自动回滚）
#   perf-run stability [分钟]     # 混合流稳定性（默认 30 分钟）
#   perf-run all
#
# 说明：
#   - 吞吐用 HTTP 多线程（curl Range / Cloudflare __down）而非 iperf3：
#     公共 iperf3 节点常拒代理或经代理握手失败（control socket closed）。
#   - 国内源：清华 Debian ISO（支持 Range）；境外源：speed.cloudflare.com。
#   - 结果写 $OUT/results.log（默认 /tmp/opencode/perf）。
set -u
OUT=${OUT:-/tmp/opencode/perf}; mkdir -p "$OUT"
SSH="env SSH_ASKPASS=${SSH_ASKPASS:-/tmp/opencode/ap.sh} SSH_ASKPASS_REQUIRE=force setsid ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null ${ROUTER:-root@192.168.9.1}"
S=$($SSH 'cat /etc/mihomo/.secret' </dev/null 2>/dev/null | tr -d '\r\n')
DURL="https://mirrors.tuna.tsinghua.edu.cn/debian-cd/current/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso"
DSIZE=794820608; DCH=$((DSIZE/8))
CF="https://speed.cloudflare.com/__down?bytes=50000000"
log(){ echo "$(date +%H:%M:%S) $*" | tee -a "$OUT/results.log"; }
api(){ curl -s -m 8 -H "Authorization: Bearer $S" "$@"; }
set_node(){ api -X PUT -d "{\"name\":\"$1\"}" http://192.168.9.1:9090/proxies/Proxy >/dev/null; sleep 2; }

# 国内多流（curl Range，n 条并发 12s）
dom_multi(){ local n=${1:-8} t=${2:-12}; local i; for i in $(seq 0 $((n-1))); do local st=$((i*DCH)) en=$((st+DCH-1)); [ $i -eq $((n-1)) ] && en=$((DSIZE-1)); curl -s -m "$t" -r $st-$en -o /dev/null -w '%{size_download}\n' "$DURL" > "$OUT/dm$i.txt" & done; wait; cat "$OUT"/dm*.txt | awk -v t="$t" '{s+=$1} END{printf "%.1f", s*8/t/1000000}'; }
# 代理多流（Cloudflare __down，n 条并发 10s）
proxy_multi(){ local n=${1:-4}; local i; for i in $(seq 1 "$n"); do curl -s -m 10 -o /dev/null -w '%{speed_download}\n' "$CF" > "$OUT/pm$i.txt" & done; wait; cat "$OUT"/pm*.txt | awk '{s+=$1} END{printf "%.1f", s*8/1000000}'; }
proxy_single(){ curl -s -m 10 -o /dev/null -w '%{speed_download}' "$CF" | awk '{printf "%.1f", $1*8/1000000}'; }
dns_p95(){ local dom=${1:-baidu.com}; : > "$OUT/dnsx.txt"; local i; for i in $(seq 1 20); do dig @192.168.9.1 "$dom" +noall +stats 2>/dev/null | sed -n 's/.*Query time: \([0-9]*\) msec.*/\1/p' >> "$OUT/dnsx.txt"; done; sort -n "$OUT/dnsx.txt" | awk '{a[NR]=$1} END{print a[int(NR*0.95)]}'; }

baseline(){
	log "PHASE baseline-off"
	$SSH '/usr/sbin/mihomo-switch off >/dev/null 2>&1; sleep 3' </dev/null 2>&1 | grep -v Permanently
	local s=$(curl -s -m 12 -r 0-$((DSIZE-1)) -o /dev/null -w '%{size_download}' "$DURL" | awk '{printf "%.1f", $1*8/12/1000000}')
	log "OFF domestic single=$s multi4=$(dom_multi 4) multi8=$(dom_multi 8) multi16=$(dom_multi 16)Mbps"
	log "OFF dns_p95=$(dns_p95)ms"
	$SSH 'for ip in 223.5.5.5 1.1.1.1; do ping -c 10 -W 2 $ip 2>&1 | tail -2; done' </dev/null 2>&1 | grep -v Permanently
	$SSH '/usr/sbin/mihomo-switch on >/dev/null 2>&1; sleep 8' </dev/null 2>&1 | grep -v Permanently
}

proxy(){
	log "PHASE proxy-on"
	local r
	for r in 台湾 香港 美国; do
		set_node "$r"
		log "REGION $r single=$(proxy_single) multi4=$(proxy_multi 4) multi8=$(proxy_multi 8) multi16=$(proxy_multi 16)Mbps"
	done
	set_node 台湾
	dd if=/dev/urandom of="$OUT/8MB.bin" bs=1M count=8 2>/dev/null
	local up=$(curl -s -m 15 -o /dev/null -X POST --data-binary @"$OUT/8MB.bin" -w '%{speed_upload}' https://speed.cloudflare.com/__up | awk '{printf "%.1f", $1*8/1000000}')
	log "REGION 台湾 upload8MB=${up}Mbps dns_cn_p95=$(dns_p95 baidu.com)ms dns_oversea_p95=$(dns_p95 google.com)ms"
	log "ON domestic multi8=$(dom_multi 8)Mbps"
}

tune(){
	log "PHASE tune"
	local name mtu stack
	variant(){
		name=$1; mtu=$2; stack=$3
		$SSH "sed -i 's/^  mtu: .*/  mtu: $mtu/; s/^  stack: .*/  stack: $stack/' /etc/mihomo/config.yaml; /etc/init.d/mihomo restart >/dev/null 2>&1; sleep 8" </dev/null 2>&1 | grep -v Permanently
		log "VARIANT $name mtu=$mtu stack=$stack single=$(proxy_single) multi4=$(proxy_multi 4) domestic_multi8=$(dom_multi 8) dns_p95=$(dns_p95)ms"
	}
	variant A_mtu1500 1500 system
	variant B_mtu1400 1400 system
	variant C_mtu1400_mixed 1400 mixed
	variant D_mtu1492 1492 system
	# 回滚到已验证最优：MTU 1400 + system
	$SSH "sed -i 's/^  mtu: .*/  mtu: 1400/; s/^  stack: .*/  stack: system/' /etc/mihomo/config.yaml; /etc/init.d/mihomo restart >/dev/null 2>&1" </dev/null 2>&1 | grep -v Permanently
}

stability(){
	local mins=${1:-30} lg="$OUT/stability.log"
	local end=$((SECONDS + mins * 60)) n=0
	log "PHASE stability start (${mins}min)"
	set_node 台湾
	while [ $SECONDS -lt $end ]; do
		local d p dns ok=0 tt="" k r
		( dom_multi 8 10 > "$OUT/st_dom.txt" ) &
		( proxy_multi 4 > "$OUT/st_prx.txt" ) &
		wait
		d=$(cat "$OUT/st_dom.txt"); p=$(cat "$OUT/st_prx.txt")
		for k in 1 2 3; do
			r=$(curl -s -m 6 -o /dev/null -w '%{http_code}:%{time_starttransfer}' https://www.google.com/generate_204)
			case "$r" in 204:*) ok=$((ok+1)); tt="$tt $(echo "$r" | cut -d: -f2)";; *) tt="$tt FAIL";; esac
		done
		dns=$(dns_p95 baidu.com)
		n=$((n+1))
		log "cycle$n dom=$d prx=$p dns_p95=${dns}ms http_ok=${ok}/3 ttfb=[${tt# }]"
	done
	log "PHASE stability DONE cycles=$n"
}

case "${1:-all}" in
	baseline) baseline ;;
	proxy) proxy ;;
	tune) tune ;;
	stability) stability "${2:-30}" ;;
	all) baseline; proxy; tune; stability 30 ;;
	*) echo "用法: $0 baseline|proxy|tune|stability [分钟]|all"; exit 1 ;;
esac
