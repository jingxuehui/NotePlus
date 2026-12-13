import AppKit

/// Windows Notepad++ 风格的窗口内菜单栏：文字菜单、悬停高亮、原生下拉菜单。
///
/// 背景与分隔线由 layer 合成，不依赖 `draw(_:)`：AppKit 在窗口布局阶段可能传入
/// 父视图坐标系的异常 dirtyRect，导致自绘背景落在可见区域之外。layer 由窗口服务器
/// 直接合成，只要视图在层级中且 frame 正确就一定可见。
final class NPMenuBarView: NSView {
    struct MenuSpec {
        let title: String
        /// 下拉菜单；为 nil 时按钮只执行 onTap
        let menu: NSMenu?
        /// 菜单标题前的小图标（SF Symbol 名称），为 nil 时只显示文字
        let symbol: String?
        /// 只显示图标、不显示文字（如最右侧的设置按钮）
        let iconOnly: Bool
        /// 自定义图标（优先于 symbol），如跟随系统的自绘图
        let image: NSImage?
        /// 开关型图标按钮的开启状态：开启时用强调色高亮（如标题栏的资源管理器按钮）
        let active: Bool
        /// 强调胶囊样式：强调色填充、白色图标与文字（如「有可用更新」按钮）
        let prominent: Bool
        /// 强调胶囊按钮上显示的简短文字（如「更新」），为空时回退到 title
        let badgeTitle: String?
        /// 直接点击执行的闭包（不弹菜单），如主题循环切换
        let onTap: (() -> Void)?

        init(_ title: String, _ menu: NSMenu? = nil, symbol: String? = nil, iconOnly: Bool = false,
             image: NSImage? = nil, active: Bool = false, prominent: Bool = false,
             badgeTitle: String? = nil, onTap: (() -> Void)? = nil) {
            self.title = title
            self.menu = menu
            self.symbol = symbol
            self.iconOnly = iconOnly
            self.image = image
            self.active = active
            self.prominent = prominent
            self.badgeTitle = badgeTitle
            self.onTap = onTap
        }
    }

    var menus: [MenuSpec] = [] {
        didSet { rebuildButtons() }
    }

    /// 左侧留白：菜单栏并入标题栏后需要避开红黄绿按钮
    var leadingInset: CGFloat = 4 {
        didSet { relayout() }
    }

    private var buttons: [NPMenuButton] = []
    private let bottomLine = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        bottomLine.wantsLayer = true
        addSubview(bottomLine)
        applyTheme()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )
    }

    @objc private func themeChanged() { applyTheme() }

    private func applyTheme() {
        let palette = NPTheme.palette
        layer?.backgroundColor = palette.menuBarBackground.cgColor
        bottomLine.layer?.backgroundColor = palette.menuBarLine.cgColor
        for button in buttons {
            button.applyPalette(palette)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    /// 控制器在 frame 确定后显式调用，保证子视图按最新 bounds 排布。
    /// 尺寸随界面缩放因子变化（主题 / 缩放设置变更后由控制器调用）。
    func relayout() {
        bottomLine.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        let font = NPUI.font(13)
        let buttonHeight = NPUI.scaled(22)
        let y = max((bounds.height - buttonHeight) / 2, 0)
        let textWidth: (NPMenuButton) -> CGFloat = { button in
            NSAttributedString(string: button.title, attributes: [.font: font]).size().width
        }

        // 普通菜单从左往右排；纯图标菜单（设置）贴到最右侧
        var x: CGFloat = leadingInset
        for button in buttons where !button.isIconOnly {
            let width = textWidth(button) + (button.hasIcon ? NPUI.scaled(32) : NPUI.scaled(20))
            button.frame = NSRect(x: x, y: y, width: width, height: buttonHeight)
            x += width
        }

        var right = bounds.width - 8
        for button in buttons.reversed() where button.isIconOnly {
            let width = button.preferredIconWidth
            right -= width
            button.frame = NSRect(x: right, y: y, width: width, height: buttonHeight)
            right -= 4
        }
    }

    override func layout() {
        super.layout()
        relayout()
    }

    /// 菜单栏并入标题栏后，空白处按下即拖动窗口（按钮会自行处理点击）
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout()
    }

    private func rebuildButtons() {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        for (index, spec) in menus.enumerated() {
            let button = NPMenuButton(title: spec.title, symbol: spec.symbol,
                                      iconOnly: spec.iconOnly, image: spec.image,
                                      active: spec.active, prominent: spec.prominent,
                                      badgeTitle: spec.badgeTitle)
            button.tag = index
            button.target = self
            button.action = #selector(handleButtonTap(_:))
            button.npTooltip = spec.title
            button.applyPalette(NPTheme.palette)
            addSubview(button)
            buttons.append(button)
        }
        relayout()
    }

    @objc private func handleButtonTap(_ sender: NSButton) {
        guard menus.indices.contains(sender.tag) else { return }
        let spec = menus[sender.tag]
        if let onTap = spec.onTap {
            onTap()
            return
        }
        guard let menu = spec.menu else { return }
        let origin = NSPoint(x: sender.frame.minX, y: sender.frame.minY - 2)
        menu.popUp(positioning: nil, at: origin, in: self)
    }
}

/// 带悬停高亮的菜单文字按钮（可带标题前的小图标）。
private final class NPMenuButton: NSButton {
    private var palette = NPTheme.palette
    private var isHovered = false

    var hasIcon: Bool { image != nil }
    /// 纯图标模式：不显示文字，只保留图标（悬停提示仍显示菜单名）
    let isIconOnly: Bool
    /// 开关型按钮是否处于开启状态
    var isActive: Bool
    /// 强调胶囊样式（强调色底 + 白字）
    let isProminent: Bool

    /// 纯图标按钮占位宽度；强调胶囊按图标 + 文字实际宽度撑开
    var preferredIconWidth: CGFloat {
        guard isProminent else { return NPUI.scaled(26) }
        let textWidth = NSAttributedString(string: title, attributes: [.font: NPUI.font(13)]).size().width
        return NPUI.scaled(26) + textWidth + NPUI.scaled(6)
    }

    /// 主题变化时换色
    func applyPalette(_ palette: NPPalette) {
        self.palette = palette
        applyStyle(highlighted: isHovered)
    }

    init(title: String, symbol: String?, iconOnly: Bool = false, image customImage: NSImage? = nil,
         active: Bool = false, prominent: Bool = false, badgeTitle: String? = nil) {
        self.isIconOnly = iconOnly
        self.isActive = active
        self.isProminent = prominent
        super.init(frame: .zero)
        self.title = prominent ? (badgeTitle ?? title) : (iconOnly ? "" : title)
        font = NPUI.font(13)
        bezelStyle = .inline
        isBordered = false
        alignment = .center
        wantsLayer = true
        layer?.cornerRadius = prominent ? NPUI.scaled(5) : 3
        if let customImage {
            image = customImage
            imagePosition = iconOnly && !prominent ? .imageOnly : .imageLeading
            imageScaling = .scaleProportionallyDown
            imageHugsTitle = true
        } else if let symbol, let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let config = NSImage.SymbolConfiguration(pointSize: iconOnly ? 12 : 11, weight: .regular)
            image = icon.withSymbolConfiguration(config) ?? icon
            imagePosition = iconOnly && !prominent ? .imageOnly : .imageLeading
            imageScaling = .scaleProportionallyDown
            // 收紧图标与文字间距
            imageHugsTitle = true
        }
        if iconOnly {
            npTooltip = title
        }
        applyStyle(highlighted: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func applyStyle(highlighted: Bool) {
        if isProminent {
            // 强调胶囊：强调色填充 + 高对比文字，悬停时略加深
            let fill = highlighted
                ? palette.menuHoverFill.blended(withFraction: 0.16, of: .black) ?? palette.menuHoverFill
                : palette.menuHoverFill
            layer?.backgroundColor = fill.cgColor
            let color = palette.menuHoverText
            attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: color,
                .font: NPUI.font(13, .medium)
            ])
            contentTintColor = color
            return
        }

        let color: NSColor
        if highlighted {
            color = palette.menuHoverText
        } else if isActive {
            color = palette.tabSelectedAccent
        } else {
            color = palette.menuText
        }
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: color,
            .font: NPUI.font(13)
        ])
        // 模板图标跟随文字颜色（悬停时变白）
        contentTintColor = color
        if highlighted {
            layer?.backgroundColor = palette.menuHoverFill.cgColor
        } else if isActive {
            layer?.backgroundColor = palette.tabSelectedFill.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyStyle(highlighted: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyStyle(highlighted: false)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
