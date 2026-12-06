import AppKit
import NotePlusCore

/// 应用外观模式：亮色 / 暗色 / 跟随系统。
enum NPThemeMode: String, CaseIterable {
    case light
    case dark
    case system

    var title: String {
        switch self {
        case .light: return "亮"
        case .dark: return "暗"
        case .system: return "跟随系统"
        }
    }

    /// 标题栏按钮与菜单里使用的 SF Symbol（跟随系统用自绘图标，这里返回空）
    var symbol: String {
        switch self {
        case .light: return "sun.max"
        case .dark: return "moon"
        case .system: return ""
        }
    }

    /// 标题栏按钮图标：亮/暗用 SF Symbol，跟随系统用自绘「月亮 + 太阳光芒」
    var titleBarIcon: NSImage? {
        switch self {
        case .light, .dark:
            guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) else { return nil }
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
            return image.withSymbolConfiguration(config) ?? image
        case .system:
            return NPThemeIcon.systemMode
        }
    }
}

/// 自绘主题图标。
enum NPThemeIcon {
    /// 跟随系统：左下弯月 + 右上三道太阳光芒（模板图，跟随文字颜色）
    static let systemMode: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ -> Bool in
            NSColor.black.setStroke()

            // 弯月：外圆弧 + 内圆弧围成的月牙轮廓
            let moon = NSBezierPath()
            moon.appendArc(withCenter: NSPoint(x: 6.2, y: 7.6), radius: 4.4,
                           startAngle: 104.5, endAngle: 340)
            moon.appendArc(withCenter: NSPoint(x: 8.4, y: 9.6), radius: 4.0,
                           startAngle: 299, endAngle: 145.6, clockwise: true)
            moon.close()
            moon.lineWidth = 1.5
            moon.lineJoinStyle = .round
            moon.stroke()

            // 太阳光芒
            func ray(_ from: NSPoint, _ to: NSPoint) {
                let path = NSBezierPath()
                path.move(to: from)
                path.line(to: to)
                path.lineWidth = 1.6
                path.lineCapStyle = .round
                path.stroke()
            }
            ray(NSPoint(x: 11.8, y: 15.0), NSPoint(x: 11.8, y: 13.6))
            ray(NSPoint(x: 13.4, y: 14.4), NSPoint(x: 14.4, y: 13.4))
            ray(NSPoint(x: 14.0, y: 11.6), NSPoint(x: 15.4, y: 11.6))

            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// 参考设计稿取样的十六进制色（sRGB）。
func npHex(_ value: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255.0,
            green: CGFloat((value >> 8) & 0xFF) / 255.0,
            blue: CGFloat(value & 0xFF) / 255.0,
            alpha: 1)
}

/// 配色主题：设置窗口「配色主题」下拉里的选项（强调色 + 菜单里的色点）。
struct NPColorTheme {
    let id: String
    let title: String
    /// 菜单里展示的色点
    let dotColor: NSColor
    /// 亮色模式下的强调色
    let lightAccent: NSColor
    /// 暗色模式下的强调色
    let darkAccent: NSColor

    static let all: [NPColorTheme] = [
        // 系统默认：跟随 macOS「系统设置 → 外观 → 强调色」，亮暗模式由系统自动适配
        NPColorTheme(id: "system", title: "系统默认", dotColor: .controlAccentColor, lightAccent: .controlAccentColor, darkAccent: .controlAccentColor),
        NPColorTheme(id: "pearl", title: "珍珠", dotColor: npHex(0xFFFFFF), lightAccent: npHex(0x97A1B0), darkAccent: npHex(0xAEB8C6)),
        NPColorTheme(id: "mist", title: "薄雾", dotColor: npHex(0xDCE3EC), lightAccent: npHex(0x7E93AC), darkAccent: npHex(0x9DB0C6)),
        NPColorTheme(id: "graphite", title: "石墨", dotColor: npHex(0xB4B9C0), lightAccent: npHex(0x808A97), darkAccent: npHex(0x9AA5B1)),
        NPColorTheme(id: "cobalt", title: "钴蓝", dotColor: npHex(0xA9C6F2), lightAccent: npHex(0x5B8DD9), darkAccent: npHex(0x7CA6E8)),
        NPColorTheme(id: "sage", title: "鼠尾草", dotColor: npHex(0xCBDCC0), lightAccent: npHex(0x7FA26C), darkAccent: npHex(0x9BBE88)),
        NPColorTheme(id: "amber", title: "琥珀", dotColor: npHex(0xF0D48A), lightAccent: npHex(0xC79A3A), darkAccent: npHex(0xDDB45E)),
        NPColorTheme(id: "pink", title: "粉色", dotColor: npHex(0xF6C6D0), lightAccent: npHex(0xD9798F), darkAccent: npHex(0xE796A9)),
        NPColorTheme(id: "vscode", title: "VS Code", dotColor: npHex(0x23A9F2), lightAccent: npHex(0x1E90D2), darkAccent: npHex(0x45AEE8)),
        NPColorTheme(id: "idea", title: "IntelliJ IDEA", dotColor: npHex(0x4C6FA5), lightAccent: npHex(0x4C6FA5), darkAccent: npHex(0x6E8FC2)),
        NPColorTheme(id: "xcode", title: "Xcode", dotColor: npHex(0x147EFB), lightAccent: npHex(0x147EFB), darkAccent: npHex(0x4C9DFB)),
        NPColorTheme(id: "jetbrains", title: "JetBrains", dotColor: npHex(0x7C70F2), lightAccent: npHex(0x8F7DFF), darkAccent: npHex(0xC0B3FE)),
        NPColorTheme(id: "cursor", title: "Cursor", dotColor: npHex(0x59A8F5), lightAccent: npHex(0x3E8EE0), darkAccent: npHex(0x64A8EC)),
        NPColorTheme(id: "claude", title: "Claude", dotColor: npHex(0xD97757), lightAccent: npHex(0xC96A4A), darkAccent: npHex(0xDE8A6C))
    ]

    static func by(id: String) -> NPColorTheme? {
        all.first { $0.id == id }
    }

    /// 当前明暗模式下应使用的强调色
    func accent(forDark isDark: Bool) -> NSColor {
        isDark ? darkAccent : lightAccent
    }
}

extension NPPalette {
    /// 在基础灰阶配色上叠加配色主题的强调色：
    /// 1. 强调元素（菜单悬停、选中标签、悬停高亮）由强调色派生；
    /// 2. 大面积表面（窗口 / 菜单栏 / 工具栏 / 状态栏 / 标签栏 / 卡片 / 输入框）
    ///    与描边轻染主题色，切换配色主题时整个软件都有可感知的变化。
    func themed(with theme: NPColorTheme) -> NPPalette {
        var palette = self
        let accent = theme.accent(forDark: isDark)
        // 强调色过浅时（珍珠/薄雾等中性主题）悬停文字改用深色，保证对比度
        palette.menuHoverText = accent.isLightColor ? npHex(0x2C3138) : .white
        palette.menuHoverFill = isDark ? accent.withAlphaComponent(0.85) : accent
        palette.tabSelectedFill = accent.withAlphaComponent(isDark ? 0.28 : 0.14)
        palette.tabSelectedStroke = accent.withAlphaComponent(isDark ? 0.60 : 0.45)
        palette.tabSelectedAccent = isDark ? accent.withAlphaComponent(0.92) : accent
        palette.hoverHighlight = accent.withAlphaComponent(isDark ? 0.26 : 0.16)

        // 表面轻染主题色：暗色需要更高的混合比例才看得出来，亮色保持通透
        func tint(_ color: NSColor, _ fraction: CGFloat) -> NSColor {
            color.blended(withFraction: fraction, of: accent) ?? color
        }
        let base: CGFloat = isDark ? 0.09 : 0.045
        palette.windowBackground = tint(palette.windowBackground, base)
        palette.menuBarBackground = tint(palette.menuBarBackground, base * 1.2)
        palette.toolBarBackground = tint(palette.toolBarBackground, base * 1.2)
        palette.statusBackground = tint(palette.statusBackground, base * 1.2)
        palette.tabStripBackground = tint(palette.tabStripBackground, base)
        palette.cardBackground = tint(palette.cardBackground, base)
        palette.fieldBackground = tint(palette.fieldBackground, base * 1.3)
        palette.tabIdleFill = tint(palette.tabIdleFill, base * 1.6)
        palette.tabHoverFill = tint(palette.tabHoverFill, base * 2.0)
        palette.textButtonFill = tint(palette.textButtonFill, base * 1.6)
        // 描边带一点主题色：卡片 / 输入框 / 工具栏分组的轮廓随主题变化
        palette.cardStroke = tint(palette.cardStroke, base * 2.2)
        palette.fieldStroke = tint(palette.fieldStroke, base * 2.2)
        palette.textButtonStroke = tint(palette.textButtonStroke, base * 2.2)
        palette.toolBarSeparator = tint(palette.toolBarSeparator, base * 2.2)
        palette.menuBarLine = tint(palette.menuBarLine, base * 2.0)
        palette.statusLine = tint(palette.statusLine, base * 2.0)
        palette.tabStripLine = tint(palette.tabStripLine, base * 1.6)
        // 状态栏文件名略偏主题色，整条状态栏随主题联动
        palette.statusNameText = tint(palette.statusNameText, isDark ? 0.45 : 0.35)
        return palette
    }
}

extension NPColorTheme {
    /// 编辑器配色跟随配色主题：
    /// 背景 / 行号栏 / 当前行随主题染色，关键字用主题强调色；
    /// 与编辑器同名的主题（VS Code / IntelliJ IDEA / Xcode / JetBrains / Cursor / Claude）使用各自的经典语法色。
    func editorTheme(isDark: Bool) -> EditorTheme {
        let base: EditorTheme = isDark ? .dark : .light
        let accent = accent(forDark: isDark)
        let background = base.background.blended(withFraction: isDark ? 0.10 : 0.05, of: accent) ?? base.background
        let gutter = base.gutter.blended(withFraction: isDark ? 0.12 : 0.07, of: accent) ?? base.gutter
        let activeLine = background.blended(withFraction: isDark ? 0.16 : 0.10, of: accent) ?? background
        let activeLineGutter = gutter.blended(withFraction: isDark ? 0.18 : 0.12, of: accent) ?? gutter
        let syntax = syntaxColors(forDark: isDark, accent: accent, base: base)
        // 查找高亮跟随主题强调色：全部匹配浅染、当前匹配深染，
        // 亮色下浅底深字、暗色下深底亮字都能保证匹配文字可读
        let searchHighlight = background.blended(withFraction: isDark ? 0.38 : 0.30, of: accent) ?? background
        let searchCurrent = background.blended(withFraction: isDark ? 0.90 : 0.84, of: accent) ?? background
        // 选区底色：系统默认的 selectedTextBackgroundColor 偏淡，用强调色半透明更醒目；
        // 半透明是为了让语法色文字透出来，亮色 40% / 暗色 50%
        let selectionBackground = accent.withAlphaComponent(isDark ? 0.65 : 0.55)
        return EditorTheme(
            name: title,
            background: background,
            foreground: base.foreground,
            keyword: syntax.keyword,
            string: syntax.string,
            comment: syntax.comment,
            number: syntax.number,
            type: syntax.type,
            gutter: gutter,
            gutterText: base.gutterText,
            activeLine: activeLine,
            activeLineGutter: activeLineGutter,
            searchHighlight: searchHighlight,
            searchCurrent: searchCurrent,
            selectionBackground: selectionBackground
        )
    }

    private func syntaxColors(forDark isDark: Bool, accent: NSColor, base: EditorTheme)
        -> (keyword: NSColor, string: NSColor, comment: NSColor, number: NSColor, type: NSColor) {
        switch id {
        case "vscode":
            return isDark
                ? (npHex(0x569CD6), npHex(0xCE9178), npHex(0x6A9955), npHex(0xB5CEA8), npHex(0x4EC9B0))
                : (npHex(0x0000FF), npHex(0xA31515), npHex(0x008000), npHex(0x098658), npHex(0x267F99))
        case "idea":
            return isDark
                ? (npHex(0xCC7832), npHex(0x6A8759), npHex(0x808080), npHex(0x6897BB), npHex(0xA9B7C6))
                : (npHex(0x0033B3), npHex(0x067D17), npHex(0x8C8C8C), npHex(0x1750EB), npHex(0x00627A))
        case "xcode":
            return isDark
                ? (npHex(0xFC5FA3), npHex(0xFC6A5D), npHex(0x7F8C98), npHex(0xD0BF69), npHex(0x5DD8FF))
                : (npHex(0xAD3DA4), npHex(0xC41A16), npHex(0x707F8C), npHex(0x1C00CF), npHex(0x0F68A0))
        case "jetbrains":
            return isDark
                ? (npHex(0xCF8EF4), npHex(0x6A8759), npHex(0x7A7A7A), npHex(0x6897BB), npHex(0xFFC66D))
                : (npHex(0x8F2FB8), npHex(0x067D17), npHex(0x8C8C8C), npHex(0x1750EB), npHex(0x94558D))
        case "cursor":
            return isDark
                ? (npHex(0xC586C0), npHex(0xCE9178), npHex(0x6A9955), npHex(0xB5CEA8), npHex(0x4EC9B0))
                : (npHex(0xAF00DB), npHex(0xA31515), npHex(0x008000), npHex(0x098658), npHex(0x267F99))
        case "claude":
            return isDark
                ? (npHex(0xE5A88B), npHex(0xE0C07A), npHex(0x8A8578), npHex(0xD4A373), npHex(0xA5C0A0))
                : (npHex(0xC1553B), npHex(0x8A6D1F), npHex(0x7A7467), npHex(0x9A5B2A), npHex(0x3F6B5A))
        default:
            // 色彩主题（珍珠 / 薄雾 / 石墨 / 钴蓝 / 鼠尾草 / 琥珀 / 粉色）：
            // 关键字用主题强调色，字符串 / 注释 / 数字 / 类型沿用基础语法色
            return (accent, base.string, base.comment, base.number, base.type)
        }
    }
}

extension NSColor {
    /// 近似亮度判断：强调色过浅时需要深色文字而不是白色
    var isLightColor: Bool {
        guard let rgb = usingColorSpace(.sRGB) else { return false }
        let luminance = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
        return luminance > 0.62
    }
}

/// 整个应用（标题栏菜单、工具栏、标签栏、查找栏、状态栏、编辑器）共用的配色表。
struct NPPalette {
    let isDark: Bool

    var windowBackground: NSColor

    var menuBarBackground: NSColor
    var menuBarLine: NSColor
    let menuText: NSColor
    /// 以下强调色相关字段可变：配色主题切换时由 themed(with:) 派生覆盖
    var menuHoverFill: NSColor
    var menuHoverText: NSColor

    var toolBarBackground: NSColor
    let toolBarLine: NSColor
    var toolBarSeparator: NSColor
    let toolBarIcon: NSColor

    var tabStripBackground: NSColor
    var tabStripLine: NSColor
    var tabSelectedFill: NSColor
    var tabSelectedStroke: NSColor
    var tabIdleFill: NSColor
    var tabHoverFill: NSColor
    let tabText: NSColor
    /// 选中标签的标题色与底部高亮条颜色（跟随配色主题）
    let tabSelectedText: NSColor
    var tabSelectedAccent: NSColor
    let pinActiveTint: NSColor
    let pinIdleTint: NSColor
    let closeTint: NSColor

    var statusBackground: NSColor
    var statusLine: NSColor
    let statusText: NSColor
    var statusNameText: NSColor

    var cardBackground: NSColor
    var cardStroke: NSColor
    var fieldBackground: NSColor
    var fieldStroke: NSColor
    let fieldText: NSColor
    let mutedText: NSColor
    let iconButtonTint: NSColor
    var textButtonFill: NSColor
    var textButtonStroke: NSColor
    let textButtonText: NSColor

    var hoverHighlight: NSColor

    /// 亮色：标题栏 / 工具栏 / 状态栏 #EFF1F4，标签栏与编辑器 #FFFFFF，行号栏 #E6E9EF
    static let light = NPPalette(
        isDark: false,
        windowBackground: npHex(0xFDFDFD),
        menuBarBackground: npHex(0xEFF1F4),
        menuBarLine: npHex(0xE1E5EA),
        menuText: npHex(0x3C4147),
        menuHoverFill: npHex(0x8C7BFF),
        menuHoverText: .white,
        toolBarBackground: npHex(0xEFF1F4),
        toolBarLine: npHex(0xEFF1F4),
        toolBarSeparator: npHex(0xD3D8DF),
        toolBarIcon: npHex(0x3C4147),
        tabStripBackground: npHex(0xFFFFFF),
        tabStripLine: npHex(0xE4E8EC),
        tabSelectedFill: npHex(0xEAE7FF),
        tabSelectedStroke: npHex(0xD8D2FF),
        tabIdleFill: npHex(0xF1F2F5),
        tabHoverFill: npHex(0xE7E9EE),
        tabText: npHex(0x5A6068),
        tabSelectedText: npHex(0x33363C),
        tabSelectedAccent: npHex(0x8F7DFF),
        pinActiveTint: npHex(0x3C4147),
        pinIdleTint: npHex(0x8A9098),
        closeTint: npHex(0x6B7078),
        statusBackground: npHex(0xEFF1F4),
        statusLine: npHex(0xE2E5E9),
        statusText: npHex(0x6B7078),
        statusNameText: npHex(0x3C4148),
        cardBackground: npHex(0xFFFFFF),
        cardStroke: npHex(0xE6E9EC),
        fieldBackground: npHex(0xF3F4F7),
        fieldStroke: npHex(0xE0E3E8),
        fieldText: npHex(0x2C3138),
        mutedText: npHex(0x6B7078),
        iconButtonTint: npHex(0x4A5058),
        textButtonFill: npHex(0xF3F4F7),
        textButtonStroke: npHex(0xE0E3E8),
        textButtonText: npHex(0x2C3138),
        hoverHighlight: npHex(0xEAE9FB)
    )

    /// 暗色（参考暗色设置稿）：标题栏 / 工具栏 / 状态栏 / 侧栏 #1E1E23，
    /// 内容区 #26262B，卡片 #2D2D33，字段 #1F1F25，强调淡紫
    static let dark = NPPalette(
        isDark: true,
        windowBackground: npHex(0x26262B),
        menuBarBackground: npHex(0x1E1E23),
        menuBarLine: npHex(0x35353D),
        menuText: npHex(0xD9D9E0),
        menuHoverFill: npHex(0xA99BF5),
        menuHoverText: .white,
        toolBarBackground: npHex(0x1E1E23),
        toolBarLine: npHex(0x1E1E23),
        toolBarSeparator: npHex(0x3A3A41),
        toolBarIcon: npHex(0xD6D6DC),
        tabStripBackground: npHex(0x232328),
        tabStripLine: npHex(0x17171A),
        tabSelectedFill: npHex(0x4A4162),
        tabSelectedStroke: npHex(0x7A6FB8),
        tabIdleFill: npHex(0x2E2E33),
        tabHoverFill: npHex(0x36363C),
        tabText: npHex(0xB9BAC2),
        tabSelectedText: npHex(0xF2F2F6),
        tabSelectedAccent: npHex(0xC0B3FE),
        pinActiveTint: npHex(0xE6E8EC),
        pinIdleTint: npHex(0x8E9096),
        closeTint: npHex(0xA9ABB2),
        statusBackground: npHex(0x1E1E23),
        statusLine: npHex(0x333339),
        statusText: npHex(0x9B9CA3),
        statusNameText: npHex(0xD9D9E0),
        cardBackground: npHex(0x2D2D33),
        cardStroke: npHex(0x3C3C43),
        fieldBackground: npHex(0x1F1F25),
        fieldStroke: npHex(0x3B3B42),
        fieldText: npHex(0xECECF1),
        mutedText: npHex(0x94949D),
        iconButtonTint: npHex(0xD4D4DB),
        textButtonFill: npHex(0x34343B),
        textButtonStroke: npHex(0x43434A),
        textButtonText: npHex(0xECECF1),
        hoverHighlight: NSColor(calibratedWhite: 1.0, alpha: 0.08)
    )
}

/// 全局主题：维护外观模式、解析出实际明暗、广播变更。
@MainActor
enum NPTheme {
    /// 主题变化通知（亮/暗或系统外观变化）
    static let didChange = Notification.Name("NPThemeDidChange")

    private(set) static var mode: NPThemeMode = .system
    /// 配色主题（强调色），缺省 JetBrains（与旧版淡紫一致）
    private(set) static var colorTheme: NPColorTheme = NPColorTheme.by(id: "jetbrains") ?? NPColorTheme.all[0]

    static var palette: NPPalette {
        (isDark ? NPPalette.dark : NPPalette.light).themed(with: colorTheme)
    }

    /// 应用配色主题（id 为 NPColorTheme.id），广播刷新
    static func applyColorTheme(_ id: String, notify: Bool = true) {
        colorTheme = NPColorTheme.by(id: id) ?? colorTheme
        if notify {
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    static var isDark: Bool {
        switch mode {
        case .light:
            return false
        case .dark:
            return true
        case .system:
            let match = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            return match == .darkAqua
        }
    }

    /// 应用外观模式：设置 App 级 appearance（影响系统控件）、广播刷新
    static func apply(_ mode: NPThemeMode, notify: Bool = true) {
        self.mode = mode
        switch mode {
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system:
            NSApp.appearance = nil
        }
        if notify {
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    /// 跟随系统时，系统切换了外观也需要刷新
    static func startObservingSystemAppearance() {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                guard mode == .system else { return }
                NotificationCenter.default.post(name: didChange, object: nil)
            }
        }
    }
}
