//go:build tools

// gomobile bind 要求模块依赖 golang.org/x/mobile。
package mesh

import _ "golang.org/x/mobile/bind"
