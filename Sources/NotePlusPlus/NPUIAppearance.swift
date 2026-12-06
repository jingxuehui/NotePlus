import AppKit

/// 全局界面外观（供设置窗口即时调整）：
/// - 界面缩放：统一乘到界面字号与行高
/// - 界面字体：nil = 系统默认，否则按字体名取（取不到时回退系统字体）
///
/// 缩放 / 字体变化复用 `NPTheme.didChange` 广播：主窗口与设置窗口都在监听，
/// 收到后重排布局并刷新配色，天然支持「悬停预览 → 关闭还原」。
@MainActor
enum NPUI {
    /// 界面缩放可选档位（与设置窗口下拉一致）
    static let availableScales: [Double] = [0.75, 0.9, 0.95, 1.0, 1.05, 1.1, 1.15, 1.2, 1.25, 1.5, 1.75]

    /// 界面字体可选档位（name 为 nil 表示系统默认）
    static let availableFonts: [(name: String?, title: String)] = [
        (nil, "系统默认"),
        ("PingFang SC", "苹方-简 PingFang SC"),
        ("Songti SC", "宋体-简 Songti SC"),
        ("Kaiti SC", "楷体-简 Kaiti SC"),
        ("Hiragino Sans GB", "冬青黑体 Hiragino Sans GB"),
        ("Menlo", "等宽 Menlo"),
        ("Monaco", "等宽 Monaco")
    ]

    private(set) static var scale: CGFloat = 1
    private(set) static var fontName: String?

    /// 按当前缩放因子放大尺寸
    static func scaled(_ value: CGFloat) -> CGFloat { value * scale }

    /// 界面统一字体：按当前缩放取字号 + 自定义字体族
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let scaledSize = size * scale
        if let fontName, let custom = NSFont(name: fontName, size: scaledSize) {
            return custom
        }
        return .systemFont(ofSize: scaledSize, weight: weight)
    }

    /// 应用界面缩放（0.75–1.75，越界自动收敛）
    static func setScale(_ value: Double, notify: Bool = true) {
        scale = CGFloat(min(max(value, 0.75), 1.75))
        if notify { NotificationCenter.default.post(name: NPTheme.didChange, object: nil) }
    }

    /// 应用界面字体（nil = 系统默认）
    static func setFontName(_ name: String?, notify: Bool = true) {
        fontName = (name?.isEmpty == false) ? name : nil
        if notify { NotificationCenter.default.post(name: NPTheme.didChange, object: nil) }
    }

    /// 启动时从会话恢复（不广播）
    static func restore(scale: Double, fontName: String?) {
        setScale(scale, notify: false)
        setFontName(fontName, notify: false)
    }
}
