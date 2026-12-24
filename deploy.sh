#!/bin/bash
# 在自己电脑上运行：把 install.sh 和 Xray 一起传到服务器再打开，服务器自己不用连 GitHub
# （没装过＝在这台电脑上下好 Xray 传过去安装；装过＝提示更新脚本，再进管理界面）
# 用法：bash deploy.sh root@服务器IP [安装选项，例如 --port 443]
#      也可以写 ~/.ssh/config 里的别名：bash deploy.sh my-vps
set -e
target=${1:?用法：bash deploy.sh root@服务器IP [安装选项]}
shift
dir=$(cd "$(dirname "$0")" && pwd)

ver='' offline='' prev=''
for a in "$@"; do
	[[ $prev == --xray ]] && ver=${a#v}
	[[ $a == --offline ]] && offline=1 # 离线包已经放在服务器上了，不用再下
	prev=$a
done

tmp=$(mktemp -d /tmp/reality-deploy.XXXXXX)
rdir=''
opts=()
# 几步共用一条连接，密码只问一次（Windows 的 Git Bash 不支持，照旧每步问）
case $(uname -s) in
MINGW* | MSYS* | CYGWIN*) ;;
*) opts=(-o ControlMaster=auto -o "ControlPath=$tmp/ssh" -o ControlPersist=60) ;;
esac
# shellcheck disable=SC2329 # 由下面的 trap 调用
cleanup() {
	# shellcheck disable=SC2029 # 就是要在这边展开
	[[ -z $rdir ]] || ssh "${opts[@]}" "$target" "rm -rf $rdir" || true
	((${#opts[@]} == 0)) || ssh "${opts[@]}" -O exit "$target" 2>/dev/null || true
	rm -rf "$tmp"
}
trap cleanup EXIT

# 服务器上开一个只有自己能进的临时目录，顺便问 CPU 和装没装过
r=$(ssh "${opts[@]}" "$target" 'd=$(mktemp -d /tmp/reality-deploy.XXXXXX) && echo "$d $(uname -m) $(test -f /opt/reality/state.json && echo old || echo new)"' | tail -n1)
read -r d arch state <<<"$r"
[[ $d =~ ^/tmp/reality-deploy\.[A-Za-z0-9]+$ ]] || {
	echo "连不上 ${target}，或在它上面建不了临时目录" >&2
	exit 1
}
rdir=$d
files=("$dir/install.sh")

if [[ $state == new && -z $offline ]]; then
	case $arch in
	x86_64 | amd64) asset=Xray-linux-64.zip ;;
	aarch64 | arm64) asset=Xray-linux-arm64-v8a.zip ;;
	*)
		echo "不支持这种 CPU：${arch}（只支持 x86_64 和 ARM64）" >&2
		exit 1
		;;
	esac
	url=https://github.com/XTLS/Xray-core/releases/latest/download/$asset
	[[ -z $ver ]] || url=https://github.com/XTLS/Xray-core/releases/download/v$ver/$asset
	echo "在这台电脑上下载 Xray ${ver:-最新正式版}（约 15 MB）……"
	for f in "$asset" "$asset.dgst"; do
		# 有的 curl 版本 404 也返回成功，所以再看一眼文件在不在
		{ curl -fsSL --retry 2 --connect-timeout 10 -o "$tmp/$f" "${url%/*}/$f" && [[ -s $tmp/$f ]]; } || {
			echo "下载失败（版本号不对，或这台电脑也连不上 GitHub）" >&2
			exit 1
		}
		files+=("$tmp/$f")
	done
	set -- "$@" --offline "$rdir" # 校验码由 install.sh 在服务器上核对
fi

echo "传到服务器……"
scp -q "${opts[@]}" "${files[@]}" "$target:$rdir/"
args=''
(($#)) && args=$(printf ' %q' "$@")
rc=0
# shellcheck disable=SC2029
ssh -t "${opts[@]}" "$target" "bash $rdir/install.sh$args" || rc=$?
exit "$rc"
