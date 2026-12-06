import AppKit
import Foundation

// DMG 安装窗口背景图。660×420pt 的窗口，左侧 .app、右侧「应用程序」替身，中间箭头。
//
// 只输出 1x（660×420px）。实测 Finder 对 .DS_Store 里的背景 TIFF 不认分辨率标签：
// 用 tiffutil 合成的 1x+2x 双页 TIFF 会被按像素尺寸绘制（1320×840pt），窗口里只剩左上角；
// 单张 660×420 的 PNG 则严格按 1:1 绘制。因此这里固定 1x。

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let buildDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NP_BUILD_DIR"]
                   ?? root.appendingPathComponent(".build-local").path)

let width: CGFloat = 660
let height: CGFloat = 420

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

func drawBackground() {
    // 底色：极浅的冷灰，顶部略亮
    let bg = NSGradient(starting: color(0xFBFAFD), ending: color(0xEFEDF4))!
    bg.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

    let title = "NotePlus+" as NSString
    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 30, weight: .bold),
        .foregroundColor: color(0x2A2140)
    ]
    let titleSize = title.size(withAttributes: titleAttrs)
    title.draw(at: NSPoint(x: (width - titleSize.width) / 2, y: height - 74), withAttributes: titleAttrs)

    let subtitle = "版本 1.0 · 轻量文本 / 代码编辑器" as NSString
    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
        .foregroundColor: color(0x8A839E)
    ]
    let subSize = subtitle.size(withAttributes: subAttrs)
    subtitle.draw(at: NSPoint(x: (width - subSize.width) / 2, y: height - 100), withAttributes: subAttrs)

    // 中间箭头：app 中心 170、应用程序中心 490
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 252, y: 210))
    arrow.line(to: NSPoint(x: 396, y: 210))
    arrow.lineWidth = 7
    arrow.lineCapStyle = .round
    color(0xB4A0F0, 0.95).setStroke()
    arrow.stroke()

    let head = NSBezierPath()
    head.move(to: NSPoint(x: 418, y: 210))
    head.line(to: NSPoint(x: 392, y: 199))
    head.line(to: NSPoint(x: 392, y: 221))
    head.close()
    color(0xB4A0F0, 0.95).setFill()
    head.fill()

    let hint = "拖动 NotePlus+ 到「应用程序」文件夹" as NSString
    let hintAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12, weight: .regular),
        .foregroundColor: color(0x9A93AC)
    ]
    let hintSize = hint.size(withAttributes: hintAttrs)
    hint.draw(at: NSPoint(x: (width - hintSize.width) / 2, y: 42), withAttributes: hintAttrs)
}

func render(scale: CGFloat, to url: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    // 逻辑尺寸固定 660×420pt，PNG 里写入对应 dpi，避免 Finder 把像素当点用
    rep.size = NSSize(width: width, height: height)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: scale, y: scale)
    drawBackground()
    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)
try render(scale: 1, to: buildDir.appendingPathComponent("dmg-background.png"))
print("已生成 DMG 背景：\(buildDir.path)/dmg-background.png")
