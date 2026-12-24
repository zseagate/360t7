#!/bin/sh
# mirror.sh — GitHub 下载镜像策略（install.sh / fetch-mihomo.sh 共用）
#
# 统一策略：国内镜像优先 → 官方直连；调用方自行校验内容（gzip -t / sha256）。
#   mirror_raw     <dest> <check> <owner/repo> <ref> <path>   仓库文件（jsDelivr → raw）
#   mirror_release <dest> <check> <owner/repo> <tag|latest> <asset>  发布附件（gh-proxy → ghproxy → 直连）
#   check 为对 dest 执行的校验命令字符串，返回 0 表示通过。
#
# 依赖：curl。全部失败返回非 0。

GH_PROXY="https://gh-proxy.com/ https://ghproxy.net/"

mirror_get() { # <dest> <check-cmd> <url>...
	_d=$1; _chk=$2; shift 2
	for _u in "$@"; do
		rm -f "$_d"
		if curl -fsSL -m 300 -o "$_d" "$_u" && [ -s "$_d" ] && sh -c "$_chk"; then
			echo "  下载成功: $_u"
			return 0
		fi
	done
	return 1
}

raw_mirrors() { # <owner/repo> <ref> <path>
	echo "https://cdn.jsdelivr.net/gh/$1@$2/$3"
	echo "https://raw.githubusercontent.com/$1/$2/$3"
}

gh_release_url() { # <owner/repo> <tag|latest> <asset>
	if [ "$2" = "latest" ]; then
		echo "https://github.com/$1/releases/latest/download/$3"
	else
		echo "https://github.com/$1/releases/download/$2/$3"
	fi
}

gh_release_mirrors() { # <owner/repo> <tag|latest> <asset>
	_d=$(gh_release_url "$1" "$2" "$3")
	for _p in $GH_PROXY; do echo "$_p$_d"; done
	echo "$_d"
}

mirror_raw() { # <dest> <check> <owner/repo> <ref> <path>
	_d=$1; _chk=$2; _repo=$3; _ref=$4; _path=$5
	mirror_get "$_d" "$_chk" $(raw_mirrors "$_repo" "$_ref" "$_path")
}

mirror_release() { # <dest> <check> <owner/repo> <tag|latest> <asset>
	_d=$1; _chk=$2; _repo=$3; _tag=$4; _asset=$5
	mirror_get "$_d" "$_chk" $(gh_release_mirrors "$_repo" "$_tag" "$_asset")
}
