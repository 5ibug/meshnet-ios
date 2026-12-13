#!/bin/sh
# 构建 MeshNet 网络核心 Mesh.xcframework，放到 Frameworks/（只链接进 Packet Tunnel 扩展）。
#
# 门面包目前是本仓库 go/ 目录里的原型（模块 github.com/5ibug/meshnet/mobile，
# 通过 replace 只读引用 ../meshnet）。之后搬进 Go 仓库的 mobile/ 时，把 PKG_DIR 改为那里。
#
# 需要 gomobile：
#   GOPROXY=https://goproxy.cn,direct go install golang.org/x/mobile/cmd/gomobile@latest golang.org/x/mobile/cmd/gobind@latest
set -eu
cd "$(dirname "$0")/.."
ROOT=$PWD
PKG_DIR=${PKG_DIR:-$ROOT/go}
GO_REPO=${GO_REPO:-$ROOT/../meshnet}
OUT=$ROOT/Frameworks/Mesh.xcframework
VERSION=$(cat "$GO_REPO/VERSION" 2>/dev/null || echo dev)
export PATH="$(go env GOPATH)/bin:$PATH"
export GOPROXY=${GOPROXY:-https://goproxy.cn,direct}

command -v gomobile >/dev/null || { echo "未找到 gomobile，安装方法见脚本开头" >&2; exit 1; }

mkdir -p "$ROOT/Frameworks"
rm -rf "$OUT"
cd "$PKG_DIR"
gomobile bind -target=ios,iossimulator -iosversion 16 -trimpath -ldflags "-s -w" -o "$OUT" .
echo "已生成 $OUT（Go 核心 $VERSION）"
