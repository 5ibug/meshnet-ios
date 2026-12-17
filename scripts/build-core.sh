#!/bin/sh
# 构建 MeshNet 网络核心 Mesh.xcframework，放到 Frameworks/（只链接进 Packet Tunnel 扩展）。
#
# 核心是 Go 仓库（默认 ../meshnet）里 iOS 和 Android 共用的门面包 mobile/
# （github.com/5ibug/meshnet/mobile，iOS 的宿主接口在 mobile/host_ios.go）。
#
# 版本固定：
#   - Go 核心：本仓库的 MESHNET_COMMIT 记着发版用的 Go 仓库提交（发版时改成对应 tag 的提交）。
#     ../meshnet 检出的不是这个提交、或有未提交的改动时给出提示，仍然继续构建（方便本地调试）。
#   - gomobile / gobind：必须与 Go 仓库 go.mod 里 golang.org/x/mobile 的版本一致，不一致时停止并给出安装命令：
#       GOPROXY=https://goproxy.cn,direct go install golang.org/x/mobile/cmd/gomobile@<版本> golang.org/x/mobile/cmd/gobind@<版本>
#
# 环境变量：GO_REPO（Go 仓库路径）、PKG_DIR（门面包路径，默认 $GO_REPO/mobile）。
set -eu
cd "$(dirname "$0")/.."
ROOT=$PWD
GO_REPO=$(cd "${GO_REPO:-$ROOT/../meshnet}" && pwd)
PKG_DIR=${PKG_DIR:-$GO_REPO/mobile}
OUT=$ROOT/Frameworks/Mesh.xcframework
GOBIN_DIR=$(go env GOPATH)/bin
export PATH="$GOBIN_DIR:$PATH"
export GOPROXY=${GOPROXY:-https://goproxy.cn,direct}

[ -d "$PKG_DIR" ] || { echo "找不到门面包 $PKG_DIR（Go 仓库应在 $GO_REPO）" >&2; exit 1; }

# Go 核心版本
WANT=$(tr -d ' \n' < "$ROOT/MESHNET_COMMIT")
HAVE=$(git -C "$GO_REPO" rev-parse HEAD)
if [ "$HAVE" != "$WANT" ]; then
	echo "提示：$GO_REPO 检出的是 $(git -C "$GO_REPO" log -1 --format='%h %s' HEAD)，" >&2
	echo "      MESHNET_COMMIT 要求 $WANT。发版前请检出该提交：git -C $GO_REPO checkout $WANT" >&2
fi
if [ -n "$(git -C "$GO_REPO" status --porcelain)" ]; then
	echo "提示：$GO_REPO 有未提交的改动，构建结果与 MESHNET_COMMIT 不完全对应" >&2
fi

# gomobile 版本
MOBILE_VER=$(cd "$GO_REPO" && go list -m -f '{{.Version}}' golang.org/x/mobile)
for tool in gomobile gobind; do
	got=$(go version -m "$GOBIN_DIR/$tool" 2>/dev/null | awk '$1 == "mod" && $2 == "golang.org/x/mobile" { print $3 }')
	if [ "$got" != "$MOBILE_VER" ]; then
		echo "$GOBIN_DIR/$tool 的版本是 ${got:-（未安装）}，Go 仓库要求 golang.org/x/mobile $MOBILE_VER。安装：" >&2
		echo "  GOPROXY=$GOPROXY go install golang.org/x/mobile/cmd/gomobile@$MOBILE_VER golang.org/x/mobile/cmd/gobind@$MOBILE_VER" >&2
		exit 1
	fi
done

VERSION=$(cat "$GO_REPO/VERSION" 2>/dev/null || echo dev)
mkdir -p "$ROOT/Frameworks"
rm -rf "$OUT"
cd "$PKG_DIR"
gomobile bind -target=ios,iossimulator -iosversion 16 -trimpath -ldflags "-s -w" -o "$OUT" .
echo "已生成 $OUT（Go 核心 $VERSION，$(git -C "$GO_REPO" log -1 --format=%h HEAD)，gomobile $MOBILE_VER）"
