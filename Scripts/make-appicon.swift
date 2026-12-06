import AppKit
import Foundation

// NotePlus+ 应用图标生成器。
//
// 设计语言与标签栏图标保持一致：紫色渐变圆角底（macOS 超椭圆），
// 中间是「折角文档 + 左下角深色圆形加号」——即应用内“新建文件”图标的放大版，
// 让人一眼关联到纯文本编辑器与新建文档。
//
// 用法：swift Scripts/make-appicon.swift <输出目录>
// 产物：<输出目录>/AppIcon.iconset/*.png、<输出目录>/AppIcon.icns、
//       Docs/应用图标预览.png、Docs/AppIcon-1024.png

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1
                 ? CommandLine.arguments[1]
                 : root.appendingPathComponent(".build-local").path)

let fileManager = FileManager.default
let iconsetURL = outDir.appendingPathComponent("AppIcon.iconset")
try? fileManager.removeItem(at: iconsetURL)
try fileManager.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
try fileManager.createDirectory(at: root.appendingPathComponent("Docs"), withIntermediateDirectories: true)

let canvas: CGFloat = 1024

// MARK: - 基础绘制

/// 超椭圆（squircle），比普通圆角矩形更接近 macOS 图标的轮廓。
func squirclePath(rect: NSRect, exponent: CGFloat = 5) -> NSBezierPath {
    let path = NSBezierPath()
    let a = rect.width / 2
    let b = rect.height / 2
    let steps = 720
    let power = 2 / exponent
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let ct = cos(t)
        let st = sin(t)
        let x = rect.midX + a * copysign(pow(abs(ct), power), ct)
        let y = rect.midY + b * copysign(pow(abs(st), power), st)
        if i == 0 { path.move(to: NSPoint(x: x, y: y)) } else { path.line(to: NSPoint(x: x, y: y)) }
    }
    path.close()
    return path
}

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

/// 文档主体：左上/左下/右下圆角，右上折角。
func pagePath(rect: NSRect, radius: CGFloat, fold: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY

    path.move(to: NSPoint(x: minX + radius, y: maxY))
    path.line(to: NSPoint(x: maxX - fold, y: maxY))
    path.line(to: NSPoint(x: maxX, y: maxY - fold))
    path.line(to: NSPoint(x: maxX, y: minY + radius))
    path.appendArc(withCenter: NSPoint(x: maxX - radius, y: minY + radius),
                   radius: radius, startAngle: 0, endAngle: -90, clockwise: true)
    path.line(to: NSPoint(x: minX + radius, y: minY))
    path.appendArc(withCenter: NSPoint(x: minX + radius, y: minY + radius),
                   radius: radius, startAngle: -90, endAngle: -180, clockwise: true)
    path.line(to: NSPoint(x: minX, y: maxY - radius))
    path.appendArc(withCenter: NSPoint(x: minX + radius, y: maxY - radius),
                   radius: radius, startAngle: 180, endAngle: 90, clockwise: true)
    path.close()
    return path
}

/// 在 1024×1024 坐标系下绘制图标。
/// - Parameters:
///   - detail: 小尺寸时关闭纸面横线等细节，避免 16px 糊成一团。
///   - compact: 16/32px 下整体放大，让纸片与加号在 Dock 里仍然可辨认。
func drawIcon(detail: Bool, compact: Bool = false) {
    let cg = NSGraphicsContext.current!.cgContext

    // 底板：紫色渐变 + 顶高光 + 底部压暗 + 投影
    let plate = squirclePath(rect: NSRect(x: 96, y: 96, width: 832, height: 832))
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 40,
                 color: color(0x2A0B5E, alpha: 0.35).cgColor)
    let plateGradient = NSGradient(starting: color(0xB18DFF), ending: color(0x4A1FA8))!
    plateGradient.draw(in: plate, angle: -55)
    cg.restoreGState()

    cg.saveGState()
    plate.addClip()
    // 顶部柔光，制造玻璃质感
    let sheen = NSGradient(starting: color(0xFFFFFF, alpha: 0.30),
                           ending: color(0xFFFFFF, alpha: 0))!
    sheen.draw(in: NSRect(x: 96, y: 620, width: 832, height: 308), angle: -90)
    // 底部轻微压暗，让纸片浮起来
    let depth = NSGradient(starting: color(0x2A0B5E, alpha: 0.22),
                           ending: color(0x2A0B5E, alpha: 0))!
    depth.draw(in: NSRect(x: 96, y: 96, width: 832, height: 300), angle: 90)
    cg.restoreGState()

    // 小尺寸只放大内部图案，底板保持原比例，避免投影被画布裁掉
    if compact {
        cg.saveGState()
        cg.translateBy(x: 512, y: 512)
        cg.scaleBy(x: 1.06, y: 1.06)
        cg.translateBy(x: -512, y: -512)
    }

    // 纸片投影
    let pageRect = NSRect(x: 300, y: 282, width: 456, height: 532)
    let fold: CGFloat = 126
    let page = pagePath(rect: pageRect, radius: 38, fold: fold)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 30,
                 color: color(0x1B0733, alpha: 0.30).cgColor)
    color(0xFFFFFF).setFill()
    page.fill()
    cg.restoreGState()

    // 折角：内三角用淡紫表示翻起的背面，再沿斜边描一道细线把页角交代清楚
    let flap = NSBezierPath()
    flap.move(to: NSPoint(x: pageRect.maxX - fold, y: pageRect.maxY))
    flap.line(to: NSPoint(x: pageRect.maxX - fold, y: pageRect.maxY - fold))
    flap.line(to: NSPoint(x: pageRect.maxX, y: pageRect.maxY - fold))
    flap.close()
    color(0xD6C9F4).setFill()
    flap.fill()

    let foldEdge = NSBezierPath()
    foldEdge.move(to: NSPoint(x: pageRect.maxX - fold, y: pageRect.maxY))
    foldEdge.line(to: NSPoint(x: pageRect.maxX, y: pageRect.maxY - fold))
    color(0xC0B0E9).setStroke()
    foldEdge.lineWidth = 5
    foldEdge.stroke()

    if detail {
        // 纸面横线：靠上排布，给左下角加号留出位置
        let lines: [(CGFloat, CGFloat)] = [(672, 300), (604, 232), (536, 276)]
        color(0xC9C0E4, alpha: 0.9).setFill()
        for (y, w) in lines {
            NSBezierPath(roundedRect: NSRect(x: 348, y: y, width: w, height: 24),
                         xRadius: 12, yRadius: 12).fill()
        }
    }

    // 左下角圆形加号徽标：小尺寸下略微放大，保证 16px 时加号仍能看见
    let badgeSide: CGFloat = compact ? 318 : 286
    let badgeRect = NSRect(x: compact ? 198 : 214, y: compact ? 166 : 178,
                           width: badgeSide, height: badgeSide)
    let badge = NSBezierPath(ovalIn: badgeRect)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 24,
                 color: color(0x1B0733, alpha: 0.40).cgColor)
    let badgeGradient = NSGradient(starting: color(0x453564), ending: color(0x1E1730))!
    badgeGradient.draw(in: badge, angle: -70)
    cg.restoreGState()

    color(0xFFFFFF, alpha: 0.16).setStroke()
    badge.lineWidth = 4
    badge.stroke()

    let plus = NSBezierPath()
    let cx = badgeRect.midX, cy = badgeRect.midY
    let arm: CGFloat = compact ? 92 : 82
    plus.move(to: NSPoint(x: cx - arm, y: cy))
    plus.line(to: NSPoint(x: cx + arm, y: cy))
    plus.move(to: NSPoint(x: cx, y: cy - arm))
    plus.line(to: NSPoint(x: cx, y: cy + arm))
    color(0xFFFFFF).setStroke()
    plus.lineWidth = compact ? 52 : 44
    plus.lineCapStyle = .round
    plus.stroke()

    if compact {
        cg.restoreGState()
    }
}

func renderIcon(pixels: Int, detail: Bool) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                              isPlanar: false, colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(pixels) / canvas, y: CGFloat(pixels) / canvas)
    drawIcon(detail: pixels >= 64, compact: pixels <= 32)
    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func pngData(_ rep: NSBitmapImageRep) -> Data {
    rep.representation(using: .png, properties: [:])!
}

// MARK: - iconset

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]

for variant in variants {
    let rep = renderIcon(pixels: variant.pixels, detail: variant.pixels >= 64)
    try pngData(rep).write(to: iconsetURL.appendingPathComponent("\(variant.name).png"))
}

try pngData(renderIcon(pixels: 1024, detail: true))
    .write(to: root.appendingPathComponent("Docs/AppIcon-1024.png"))

// MARK: - 预览图（浅色 / 深色两档）

func makeSheet() -> NSBitmapImageRep {
    let width = 1560, height = 1000
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    // 背景使用中性灰，兼容浅色 / 深色两种面板，避免预览图自带强色偏
    color(0xF2F1F5).setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()

    let icon1024 = renderIcon(pixels: 512, detail: true)
    let big = NSImage(size: NSSize(width: 512, height: 512))
    big.addRepresentation(icon1024)

    // 主图
    big.draw(in: NSRect(x: 90, y: 470, width: 440, height: 440),
             from: NSRect(x: 0, y: 0, width: 512, height: 512),
             operation: .sourceOver, fraction: 1)

    let title = "NotePlus+" as NSString
    title.draw(at: NSPoint(x: 600, y: 780), withAttributes: [
        .font: NSFont.systemFont(ofSize: 64, weight: .bold),
        .foregroundColor: color(0x2A2140)
    ])
    ("纯文本编辑器 · 应用图标" as NSString).draw(at: NSPoint(x: 604, y: 742), withAttributes: [
        .font: NSFont.systemFont(ofSize: 30, weight: .regular),
        .foregroundColor: color(0x7A7390)
    ])

    // 各尺寸
    let sizes: [Int] = [192, 128, 64, 32, 16]
    var x: CGFloat = 604
    for size in sizes {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(renderIcon(pixels: size, detail: size >= 64))
        let drawSize = CGFloat(size)
        image.draw(in: NSRect(x: x, y: 500, width: drawSize, height: drawSize))
        let label = "\(size)px" as NSString
        label.draw(at: NSPoint(x: x, y: 458), withAttributes: [
            .font: NSFont.systemFont(ofSize: 20, weight: .medium),
            .foregroundColor: color(0x8B85A0)
        ])
        x += drawSize + 30
    }

    // 深色底板对比行
    let darkRect = NSRect(x: 80, y: 80, width: 1400, height: 340)
    color(0x201C2B).setFill()
    NSBezierPath(roundedRect: darkRect, xRadius: 44, yRadius: 44).fill()
    var dx: CGFloat = 150
    for size in [256, 128, 64, 32, 16] {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(renderIcon(pixels: size, detail: size >= 64))
        image.draw(in: NSRect(x: dx, y: 80 + (340 - CGFloat(size)) / 2,
                              width: CGFloat(size), height: CGFloat(size)))
        dx += CGFloat(size) + 46
    }
    ("深色背景下的可辨识度" as NSString).draw(at: NSPoint(x: 1130, y: 230), withAttributes: [
        .font: NSFont.systemFont(ofSize: 24, weight: .medium),
        .foregroundColor: color(0xE9E4FF, alpha: 0.75)
    ])

    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

try pngData(makeSheet()).write(to: root.appendingPathComponent("Docs/应用图标预览.png"))

print("已生成 \(variants.count) 个尺寸 -> \(iconsetURL.path)")
