// 生成 App 图标：swiftc -O -o /tmp/make-icon scripts/make-icon.swift && /tmp/make-icon MeshNet/Assets.xcassets/AppIcon.appiconset/AppIcon.png
//
// 图形与主仓库的 logo（docs/images/logo.svg，40×40）相同：蓝底、白色网络。
// iOS 会自己给图标加圆角，所以这里铺满整个正方形，并且不透明（App Store 不接受带透明通道的图标）。
import AppKit
import CoreGraphics

let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let S = CGFloat(size)

// 背景 #2859ed
ctx.setFillColor(CGColor(srgbRed: 0x28 / 255.0, green: 0x59 / 255.0, blue: 0xed / 255.0, alpha: 1))
ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))

// 改用 SVG 的坐标系：40×40，原点在左上
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: S / 40, y: -S / 40)

let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

// <path d="M20 8 8.8 26l11.2 6 11.2-6L20 8Z M9 26l11-5 11 5M20 8v13" stroke-width="2.2" stroke-linejoin="round"/>
let path = CGMutablePath()
path.move(to: CGPoint(x: 20, y: 8))
path.addLine(to: CGPoint(x: 8.8, y: 26))
path.addLine(to: CGPoint(x: 20, y: 32))
path.addLine(to: CGPoint(x: 31.2, y: 26))
path.closeSubpath()
path.move(to: CGPoint(x: 9, y: 26))
path.addLine(to: CGPoint(x: 20, y: 21))
path.addLine(to: CGPoint(x: 31, y: 26))
path.move(to: CGPoint(x: 20, y: 8))
path.addLine(to: CGPoint(x: 20, y: 21))
ctx.addPath(path)
ctx.setStrokeColor(white)
ctx.setLineWidth(2.2)
ctx.setLineJoin(.round)
ctx.strokePath()

// 节点
ctx.setFillColor(white)
for (x, y, r) in [(20.0, 9.0, 3.6), (9.0, 26.0, 3.6), (31.0, 26.0, 3.6), (20.0, 21.0, 3.0)] {
    ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("已生成 \(out)")
