#!/bin/sh
# dns-chain-selftest — dns-chain.sh 的单元自测
#
# 用桩程序替换 uci / netstat / logger，并覆盖 DNSMASQ_RESTART，
# 不触碰真实系统即可验证：
#   1) dns_wait_ready：1053 监听/未监听
#   2) 就绪 → dns_chain_align 切到 mihomo（noresolv=1 + server=1053）
#   3) 未就绪 → 回退系统 DNS（noresolv=0 + 移除 server）
#
# 用法：sh dns-chain-selftest.sh        # 退出码 0=全过
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d /tmp/dns-chain-test.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
export UCI_LOG="$T/uci.log"
export STATE="$T/noresolv"
: > "$UCI_LOG"; : > "$STATE"

# 桩：uci —— 记录调用 + 模拟 noresolv 读写（show 返回空，走“未对齐”分支）
cat > "$T/bin/uci" <<'EOF'
#!/bin/sh
[ "${1:-}" = "-q" ] && shift
echo "$*" >> "$UCI_LOG"
case "$1" in
	get) case "$2" in dhcp.@dnsmasq[0].noresolv) cat "$STATE" 2>/dev/null || echo 0 ;; esac ;;
	set) echo "${2#*=}" > "$STATE" ;;
esac
exit 0
EOF
# 桩：netstat —— NETSTAT_MODE=1 表示 1053 在监听
cat > "$T/bin/netstat" <<'EOF'
#!/bin/sh
[ "${NETSTAT_MODE:-0}" = "1" ] && echo "udp 0 0 0.0.0.0:1053 0.0.0.0:*"
exit 0
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
chmod +x "$T/bin/uci" "$T/bin/netstat" "$T/bin/logger"

export PATH="$T/bin:$PATH"
export DNSMASQ_RESTART=:   # 不真的重启 dnsmasq

. "$HERE/dns-chain.sh"

PASS=0; FAIL=0
ok()  { printf '  ✅ %s\n' "$1"; PASS=$((PASS+1)); }
bad() { printf '  ❌ %s\n' "$1"; FAIL=$((FAIL+1)); }

echo "== 1. dns_wait_ready =="
NETSTAT_MODE=1 dns_wait_ready 2 && ok "1053 监听 → 就绪" || bad "1053 监听却未就绪"
NETSTAT_MODE=0 dns_wait_ready 1 && bad "未监听却判定就绪" || ok "未监听 → 超时"

echo "== 2. 就绪 → 切到 mihomo =="
: > "$UCI_LOG"; echo 0 > "$STATE"
NETSTAT_MODE=1 dns_chain_align 2
grep -q 'set dhcp.@dnsmasq\[0\].noresolv=1' "$UCI_LOG" && ok "noresolv=1" || bad "未设 noresolv=1"
grep -q 'add_list dhcp.@dnsmasq\[0\].server=127.0.0.1#1053' "$UCI_LOG" && ok "加入 server=1053" || bad "未加入 server=1053"

echo "== 3. 未就绪 → 回退系统 DNS =="
: > "$UCI_LOG"; echo 1 > "$STATE"
NETSTAT_MODE=0 dns_chain_align 1
grep -q 'set dhcp.@dnsmasq\[0\].noresolv=0' "$UCI_LOG" && ok "回退 noresolv=0" || bad "未回退 noresolv=0"
grep -q 'del_list dhcp.@dnsmasq\[0\].server=127.0.0.1#1053' "$UCI_LOG" && ok "移除 server=1053" || bad "未移除 server=1053"

echo
echo "结果: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
