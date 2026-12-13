// 生成 App 图标：swiftc -O -o /tmp/make-icon scripts/make-icon.swift && /tmp/make-icon MeshNet/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import AppKit
import CoreGraphics

let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let S = CGFloat(size)
// 背景：青蓝对角渐变（与 AccentColor 同色系），不透明
let grad = CGGradient(colorsSpace: cs, colors: [
    CGColor(srgbRed: 0.16, green: 0.62, blue: 0.78, alpha: 1),
    CGColor(srgbRed: 0.00, green: 0.36, blue: 0.50, alpha: 1),
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: S), end: CGPoint(x: S, y: 0), options: [])

// 三个节点组成的网络（坐标原点在左下）
let a = CGPoint(x: S * 0.28, y: S * 0.64)
let b = CGPoint(x: S * 0.72, y: S * 0.64)
let c = CGPoint(x: S * 0.50, y: S * 0.27)
let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let soft = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.55)

// 连线：两条实线 + 一条虚线（中继 / 直连的意象）
ctx.setLineCap(.round)
ctx.setLineWidth(S * 0.035)
ctx.setStrokeColor(soft)
ctx.move(to: a); ctx.addLine(to: c); ctx.strokePath()
ctx.move(to: b); ctx.addLine(to: c); ctx.strokePath()
ctx.setStrokeColor(white)
ctx.setLineDash(phase: 0, lengths: [S * 0.001, S * 0.07])
ctx.setLineWidth(S * 0.045)
ctx.move(to: CGPoint(x: a.x + S * 0.12, y: a.y)); ctx.addLine(to: CGPoint(x: b.x - S * 0.10, y: b.y)); ctx.strokePath()
ctx.setLineDash(phase: 0, lengths: [])

// 节点：白色圆环 + 实心圆心
for p in [a, b, c] {
    let r = S * 0.105
    ctx.setFillColor(white)
    ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    let r2 = S * 0.062
    ctx.setFillColor(CGColor(srgbRed: 0.02, green: 0.42, blue: 0.56, alpha: 1))
    ctx.fillEllipse(in: CGRect(x: p.x - r2, y: p.y - r2, width: 2 * r2, height: 2 * r2))
    let r3 = S * 0.03
    ctx.setFillColor(white)
    ctx.fillEllipse(in: CGRect(x: p.x - r3, y: p.y - r3, width: 2 * r3, height: 2 * r3))
}

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
