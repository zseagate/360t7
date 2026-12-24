#!/bin/sh
# fetch-mihomo — 国内友好地拉取并校验安装 mihomo 内核
#
# 背景：raw.githubusercontent.com 在部分网络下很慢/不通；这里优先走
# jsDelivr（cdn.jsdelivr.net，国内通常可达，与 adblock-update 用的是同一 CDN），
# 失败再回退 raw.githubusercontent.com。
#
# 用法：
#   sh fetch-mihomo.sh            # 下载 -> 校验 -> 安装到 /usr/bin/mihomo -> 重启服务
#   sh fetch-mihomo.sh --check    # 只校验已安装的 /usr/bin/mihomo，不下载
#
# 可在路由器上直接跑（需联网）。

set -eu

REPO="zseagate/360t7"
REF="master"
GZ="proxy/bin/mihomo-linux-arm64-v1.19.35.gz"
EXPECT_GZ="92512b27b3bdf2afb17bdfbd20a013d68ab978c2affb4e70f5f849cebbb7c803"
EXPECT_BIN="482a2c247334e892356598d956d492067d100cc7cc874145b0e0c96e4529db13"
DEST="/usr/bin/mihomo"

if [ "${1:-}" = "--check" ]; then
	[ -x "$DEST" ] || { echo "❌ $DEST 不存在或不可执行"; exit 1; }
	got=$(sha256sum "$DEST" | cut -d' ' -f1)
	if [ "$got" = "$EXPECT_BIN" ]; then
		echo "✅ 内核校验通过：$("$DEST" -v | head -1)"
		exit 0
	fi
	echo "❌ 内核校验失败（$got ≠ $EXPECT_BIN），建议重跑：sh fetch-mihomo.sh"
	exit 1
fi

TMP="/tmp/mihomo.gz.$$"
trap 'rm -f "$TMP" "${TMP%.gz}"' EXIT

MIRRORS="
https://cdn.jsdelivr.net/gh/$REPO@$REF/$GZ
https://raw.githubusercontent.com/$REPO/$REF/$GZ
"

ok=0
for url in $MIRRORS; do
	echo "→ 尝试 $url"
	if curl -fsSL -m 300 -o "$TMP" "$url"; then
		got=$(sha256sum "$TMP" | cut -d' ' -f1)
		if [ "$got" = "$EXPECT_GZ" ]; then ok=1; break; fi
		echo "  ⚠️  校验不符（$got），换下一个镜像"
	fi
done
[ "$ok" = "1" ] || { echo "❌ 所有镜像下载/校验失败"; exit 1; }

gunzip -c "$TMP" > "${TMP%.gz}"
gotb=$(sha256sum "${TMP%.gz}" | cut -d' ' -f1)
[ "$gotb" = "$EXPECT_BIN" ] || { echo "❌ 解压后校验失败（$gotb）"; exit 1; }

/etc/init.d/mihomo stop 2>/dev/null || true
cp "${TMP%.gz}" "$DEST"
chmod 755 "$DEST"
echo "✅ 已安装 $("$DEST" -v | head -1)"
/etc/init.d/mihomo enable 2>/dev/null || true
/etc/init.d/mihomo start
echo "完成。用 /usr/sbin/upgrade-check --check 复检。"
