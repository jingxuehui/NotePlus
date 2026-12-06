import AppKit

/// 工具栏「新建/打开/保存」系列自绘线稿图标。
/// 统一 16×16、1.5pt 描边、圆角圆头；作为模板图（isTemplate）由按钮 contentTintColor 着色，
/// 与截图中的灰色线稿风格一致。
enum NPToolBarIcon {
    static let newFile: NSImage = make { drawNewFile() }
    static let openFile: NSImage = make { drawOpenFile() }
    static let openFolder: NSImage = make { drawOpenFolder() }
    static let replace: NSImage = make { drawReplace() }
    static let save: NSImage = make { drawSave() }
    static let saveAs: NSImage = make { drawSaveAs() }
    static let saveAll: NSImage = make { drawSaveAll() }

    private static let lineWidth: CGFloat = 1.5

    private static func make(_ draw: @escaping () -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSColor.black.setStroke()
            draw()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func stroke(_ path: NSBezierPath, width: CGFloat = lineWidth) {
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.stroke()
    }

    private static func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }

    /// 折角纸张：右上角被斜切出一个折角，其余三边圆角。
    private static func foldedPage(_ rect: NSRect, fold: CGFloat, radius r: CGFloat) -> NSBezierPath {
        let minX = rect.minX, maxX = rect.maxX
        let minY = rect.minY, maxY = rect.maxY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: minX, y: minY + r))
        path.appendArc(withCenter: NSPoint(x: minX + r, y: minY + r), radius: r,
                       startAngle: 180, endAngle: 270)
        path.line(to: NSPoint(x: maxX - r, y: minY))
        path.appendArc(withCenter: NSPoint(x: maxX - r, y: minY + r), radius: r,
                       startAngle: 270, endAngle: 360)
        path.line(to: NSPoint(x: maxX, y: maxY - fold))
        path.line(to: NSPoint(x: maxX - fold, y: maxY))
        path.line(to: NSPoint(x: minX + r, y: maxY))
        path.appendArc(withCenter: NSPoint(x: minX + r, y: maxY - r), radius: r,
                       startAngle: 90, endAngle: 180)
        path.close()
        return path
    }

    /// 文件夹轮廓：左上角抬起一个 tab，其余为圆角矩形。
    private static func folderPath(_ rect: NSRect, tabWidth: CGFloat, radius r: CGFloat) -> NSBezierPath {
        let minX = rect.minX, maxX = rect.maxX
        let minY = rect.minY, maxY = rect.maxY
        let bodyTop = maxY - 1.7
        let path = NSBezierPath()
        path.move(to: NSPoint(x: minX, y: minY + r))
        path.appendArc(withCenter: NSPoint(x: minX + r, y: minY + r), radius: r,
                       startAngle: 180, endAngle: 270)
        path.line(to: NSPoint(x: maxX - r, y: minY))
        path.appendArc(withCenter: NSPoint(x: maxX - r, y: minY + r), radius: r,
                       startAngle: 270, endAngle: 360)
        path.line(to: NSPoint(x: maxX, y: bodyTop - r))
        path.appendArc(withCenter: NSPoint(x: maxX - r, y: bodyTop - r), radius: r,
                       startAngle: 0, endAngle: 90)
        path.line(to: NSPoint(x: minX + tabWidth, y: bodyTop))
        path.line(to: NSPoint(x: minX + tabWidth - 1.4, y: maxY))
        path.line(to: NSPoint(x: minX + r, y: maxY))
        path.appendArc(withCenter: NSPoint(x: minX + r, y: maxY - r), radius: r,
                       startAngle: 90, endAngle: 180)
        path.close()
        return path
    }

    /// 只描出露在前页之外的部分：even-odd 裁剪挖掉前页区域，形成"叠页"层次。
    private static func strokeClipped(_ path: NSBezierPath, byFrontPage hole: NSRect, radius: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let clip = NSBezierPath(rect: NSRect(x: 0, y: 0, width: 16, height: 16))
        clip.append(rounded(hole.insetBy(dx: -0.8, dy: -0.8), radius))
        clip.windingRule = .evenOdd
        clip.addClip()
        stroke(path)
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - 新建文件：折角纸张 + 加号

    private static func drawNewFile() {
        stroke(foldedPage(NSRect(x: 2.0, y: 1.4, width: 11.6, height: 13.2), fold: 3.8, radius: 1.8))

        let cx: CGFloat = 7.4
        let cy: CGFloat = 6.4
        let arm: CGFloat = 2.0
        let plus = NSBezierPath()
        plus.move(to: NSPoint(x: cx - arm, y: cy))
        plus.line(to: NSPoint(x: cx + arm, y: cy))
        plus.move(to: NSPoint(x: cx, y: cy - arm))
        plus.line(to: NSPoint(x: cx, y: cy + arm))
        stroke(plus, width: 1.6)
    }

    // MARK: - 打开文件：文件夹轮廓

    private static func drawOpenFile() {
        stroke(folderPath(NSRect(x: 1.8, y: 3.2, width: 12.4, height: 9.6), tabWidth: 4.4, radius: 1.7))
    }

    // MARK: - 打开文件夹：文件夹 + 前翻盖（打开态）

    private static func drawOpenFolder() {
        // 后侧文件夹（抬高，露出"打开"的层次）
        let folder = NSRect(x: 1.8, y: 5.8, width: 11.4, height: 7.8)
        stroke(folderPath(folder, tabWidth: 4.0, radius: 1.6))

        // 前翻盖：上沿贴着文件夹底部，向右下略微外扩的梯形
        let flap = NSBezierPath()
        flap.move(to: NSPoint(x: folder.minX + 0.4, y: folder.minY))
        flap.line(to: NSPoint(x: 13.9, y: folder.minY))
        flap.line(to: NSPoint(x: 12.9, y: 1.9))
        flap.line(to: NSPoint(x: 1.1, y: 1.9))
        flap.close()
        stroke(flap, width: 1.6)
    }

    // MARK: - 替换：上箭头向右、下箭头向左，中间一条竖线分隔

    private static func drawReplace() {
        let divider = NSBezierPath()
        divider.move(to: NSPoint(x: 8.6, y: 3.2))
        divider.line(to: NSPoint(x: 8.6, y: 12.8))
        stroke(divider)

        let top = NSBezierPath()
        top.move(to: NSPoint(x: 1.9, y: 10.6))
        top.line(to: NSPoint(x: 7.2, y: 10.6))
        top.move(to: NSPoint(x: 5.0, y: 12.2))
        top.line(to: NSPoint(x: 7.2, y: 10.6))
        top.line(to: NSPoint(x: 5.0, y: 9.0))
        stroke(top)

        let bottom = NSBezierPath()
        bottom.move(to: NSPoint(x: 14.1, y: 5.4))
        bottom.line(to: NSPoint(x: 8.8, y: 5.4))
        bottom.move(to: NSPoint(x: 11.0, y: 7.0))
        bottom.line(to: NSPoint(x: 8.8, y: 5.4))
        bottom.line(to: NSPoint(x: 11.0, y: 3.8))
        stroke(bottom)
    }

    // MARK: - 保存：软盘（外框 + 顶部读写口 + 底部标签）

    private static func drawSave() {
        stroke(rounded(NSRect(x: 1.7, y: 1.7, width: 12.6, height: 12.6), 2.2))
        stroke(NSBezierPath(rect: NSRect(x: 5.6, y: 10.5, width: 4.8, height: 3.8)))
        stroke(NSBezierPath(rect: NSRect(x: 4.1, y: 1.7, width: 7.8, height: 5.0)))
    }

    // MARK: - 另存为：前页带加号 + 后面叠一张

    private static func drawSaveAs() {
        let front = NSRect(x: 1.7, y: 3.4, width: 10.4, height: 10.9)
        let back = NSRect(x: 5.4, y: 1.7, width: 8.9, height: 10.9)
        strokeClipped(rounded(back, 2.0), byFrontPage: front, radius: 2.0)
        stroke(rounded(front, 2.0))

        let cx = front.midX
        let cy = front.midY
        let arm: CGFloat = 2.4
        let plus = NSBezierPath()
        plus.move(to: NSPoint(x: cx - arm, y: cy))
        plus.line(to: NSPoint(x: cx + arm, y: cy))
        plus.move(to: NSPoint(x: cx, y: cy - arm))
        plus.line(to: NSPoint(x: cx, y: cy + arm))
        stroke(plus, width: 1.6)
    }

    // MARK: - 全部保存：两张叠页

    private static func drawSaveAll() {
        let front = NSRect(x: 1.7, y: 3.4, width: 10.4, height: 10.9)
        let back = NSRect(x: 5.4, y: 1.7, width: 8.9, height: 10.9)
        strokeClipped(rounded(back, 2.0), byFrontPage: front, radius: 2.0)
        stroke(rounded(front, 2.0))
    }
}
