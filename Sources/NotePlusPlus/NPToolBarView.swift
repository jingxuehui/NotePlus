import AppKit

/// Notepad++ 风格工具栏：紧凑图标按钮、分组分隔线。
/// 工具栏嵌在主窗格卡片内部，背景交给卡片，不再单独绘制背景与底部线。
final class NPToolBarView: NSView {
    struct Item {
        let symbol: String
        let tooltip: String
        let action: Selector
        let targetsFirstResponder: Bool
        let separated: Bool
        /// 自定义图标（如保存/另存为/全部保存的线稿图）；为 nil 时用 SF Symbol
        let image: NSImage?
        /// 开关型按钮的开启状态：开启时图标与底色用强调色高亮
        let isActive: Bool

        init(_ symbol: String, _ tooltip: String, _ action: Selector,
             responder: Bool = false, separated: Bool = false, image: NSImage? = nil,
             active: Bool = false) {
            self.symbol = symbol
            self.tooltip = tooltip
            self.action = action
            self.targetsFirstResponder = responder
            self.separated = separated
            self.image = image
            self.isActive = active
        }
    }

    var items: [Item] = [] {
        didSet { rebuild() }
    }
    weak var target: AnyObject?

    private var buttons: [NSButton] = []
    private var separators: [NSView?] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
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
        layer?.backgroundColor = palette.toolBarBackground.cgColor
        for separator in separators.compactMap({ $0 }) {
            separator.layer?.backgroundColor = palette.toolBarSeparator.cgColor
        }
        for (index, button) in buttons.enumerated() {
            let active = items.indices.contains(index) && items[index].isActive
            button.contentTintColor = active ? palette.tabSelectedAccent : palette.toolBarIcon
            // 开启状态：浅强调色底块，与未开启的图标按钮区分
            button.wantsLayer = true
            button.layer?.cornerRadius = 5
            button.layer?.backgroundColor = active ? palette.tabSelectedFill.cgColor : NSColor.clear.cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func relayout() {
        // 按钮尺寸随界面缩放因子变化
        let buttonWidth: CGFloat = NPUI.scaled(28)
        let buttonHeight: CGFloat = NPUI.scaled(24)
        let y = max((bounds.height - buttonHeight) / 2, 0)
        var x: CGFloat = NPUI.scaled(8)

        for (index, item) in items.enumerated() {
            if item.separated, let separator = separators[index] {
                separator.frame = NSRect(x: x + 2, y: (bounds.height - NPUI.scaled(18)) / 2, width: 1, height: NPUI.scaled(18))
                x += NPUI.scaled(12)
            }
            if index < buttons.count {
                buttons[index].frame = NSRect(x: x, y: y, width: buttonWidth, height: buttonHeight)
            }
            x += buttonWidth + NPUI.scaled(3)
        }
    }

    override func layout() {
        super.layout()
        relayout()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout()
    }

    private func rebuild() {
        buttons.forEach { $0.removeFromSuperview() }
        separators.forEach { $0?.removeFromSuperview() }
        buttons = []
        separators = []

        for item in items {
            if item.separated {
                let separator = NSView()
                separator.wantsLayer = true
                separator.layer?.backgroundColor = NPTheme.palette.toolBarSeparator.cgColor
                addSubview(separator)
                separators.append(separator)
            } else {
                separators.append(nil)
            }

            let button = NPHandCursorButton(
                title: "",
                target: item.targetsFirstResponder ? nil : target,
                action: item.action
            )
            button.image = item.image ?? NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.tooltip)
            button.bezelStyle = .rounded
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            if #available(macOS 11.0, *) {
                button.contentTintColor = NPTheme.palette.toolBarIcon
            }
            button.npTooltip = item.tooltip
            button.hoverInsetDx = 2
            button.hoverInsetDy = 2
            addSubview(button)
            buttons.append(button)
        }
        // 应用开关型按钮的高亮状态（重建后同样需要刷新）
        applyTheme()
        relayout()
    }
}
