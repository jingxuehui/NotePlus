import AppKit

/// 标题栏（窗口内菜单栏）图标。
///
/// 标题栏图标此前直接使用 11pt regular 的 SF Symbol，描边比 13pt 文字细一档，
/// 图标也偏小，整行看起来发虚、不够精致。这里统一处理：
/// - 字号提到与文字同档（13pt），字重改用 medium，描边和文字视觉重量一致；
/// - 按 SF Symbol 的对齐矩形（而非含上下留白的整块图）垂直居中，圆形图标不会偏高偏低；
/// - 图标高度统一、宽度贴合字形，图标与文字的间距在整行菜单里保持恒定；
/// - 尺寸随界面缩放因子放大，界面缩放后图标与文字仍保持同一比例。
@MainActor
enum NPTitleBarIcon {
    /// 菜单文字左侧的小图标
    static func inline(_ symbolName: String) -> NSImage? {
        make(symbolName, pointSize: 13, weight: .medium, canvasHeight: 22)
    }

    /// 标题栏右侧的纯图标按钮（更新 / 资源管理器 / 主题 / 设置）
    static func standalone(_ symbolName: String) -> NSImage? {
        make(symbolName, pointSize: 14, weight: .medium, canvasHeight: 22)
    }

    /// `canvasHeight` 只决定图标在按钮内的垂直占位（保证同一行图标居中对齐），
    /// 宽度沿用符号自身宽度，避免左右留白把图标和文字撑开。
    private static func make(_ symbolName: String, pointSize: CGFloat,
                             weight: NSFont.Weight, canvasHeight: CGFloat) -> NSImage? {
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else { return nil }
        let scale = NPUI.scale
        let config = NSImage.SymbolConfiguration(pointSize: pointSize * scale, weight: weight)
        guard let symbol = base.withSymbolConfiguration(config) else { return nil }

        let height = canvasHeight * scale
        let size = symbol.size
        let image = NSImage(size: NSSize(width: size.width, height: height), flipped: false) { _ in
            let alignment = symbol.alignmentRect
            let rect = NSRect(
                x: 0,
                y: (height - size.height) / 2 + (size.height / 2 - alignment.midY),
                width: size.width,
                height: size.height
            )
            symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = true
        return image
    }
}
