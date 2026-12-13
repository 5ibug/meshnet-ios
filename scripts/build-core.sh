#!/bin/sh
# 从 Go 仓库构建 MeshNet 网络核心 Mesh.xcframework，放到 Frameworks/（只链接进 Packet Tunnel 扩展）。
#
# 前提：Go 仓库已有门面包 ./mobile（见 docs/design.md 第 7 章），并安装了 gomobile：
#   GOPROXY=https://goproxy.cn,direct go install golang.org/x/mobile/cmd/gomobile@latest && gomobile init
#
# 用法：scripts/build-core.sh [Go 仓库路径，默认 ../meshnet]
set -eu
cd "$(dirname "$0")/.."
GO_REPO=${1:-../meshnet}
OUT="$PWD/Frameworks/Mesh.xcframework"
VERSION=$(cat "$GO_REPO/VERSION")

command -v gomobile >/dev/null || { echo "未找到 gomobile，安装方法见脚本开头" >&2; exit 1; }
[ -d "$GO_REPO/mobile" ] || { echo "$GO_REPO/mobile 不存在：Go 仓库还没有手机门面包" >&2; exit 1; }

mkdir -p Frameworks
rm -rf "$OUT"
cd "$GO_REPO"
GOPROXY=${GOPROXY:-https://goproxy.cn,direct} gomobile bind \
	-target=ios,iossimulator -iosversion 16 \
	-trimpath -ldflags "-s -w -X github.com/5ibug/meshnet/mobile.version=$VERSION" \
	-o "$OUT" ./mobile
echo "已生成 $OUT（核心版本 $VERSION）"
