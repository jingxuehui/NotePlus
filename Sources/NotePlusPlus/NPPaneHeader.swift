import AppKit

/// 分屏右栏顶部的窄标题栏：显示右栏文档名，点标题弹出标签列表可换文档，右侧 × 结束分屏。
final class NPPaneHeaderView: NSView {
    var title: String = "" { didSet { needsDisplay = true } }
    /// 点标题区域（用于弹出「选择右栏文档」菜单）
    var onPick: (() -> Void)?
    /// 点 × 关闭分屏
    var onClose: (() -> Void)?

    private let closeButton = NPHandCursorButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.imagePosition = .imageOnly
        if let image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭分屏") {
            closeButton.image = image.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 9, weight: .medium)
            )
        } else {
            closeButton.title = "✕"
            closeButton.font = NPUI.font(10)
        }
        closeButton.npTooltip = "关闭右侧分屏"
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        addSubview(closeButton)
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func applyTheme() {
        if #available(macOS 11.0, *) {
            closeButton.contentTintColor = NPTheme.palette.iconButtonTint
        }
        needsDisplay = true
    }

    @objc private func closeTapped() { onClose?() }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if closeButton.frame.contains(point) { return }
        onPick?()
    }

    override func layout() {
        super.layout()
        let size: CGFloat = 18
        closeButton.frame = NSRect(x: bounds.width - size - 6, y: (bounds.height - size) / 2,
                                   width: size, height: size)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let palette = NPTheme.palette
        // 底色比编辑器略深一点，和正文区分开；底部一条细线做分界
        palette.menuBarBackground.withAlphaComponent(0.6).setFill()
        bounds.fill()
        palette.cardStroke.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NPUI.font(11),
            .foregroundColor: palette.mutedText,
            .paragraphStyle: style
        ]
        let text = title as NSString
        let size = text.size(withAttributes: attributes)
        text.draw(in: NSRect(x: 10, y: (bounds.height - size.height) / 2,
                             width: max(bounds.width - 38, 10), height: size.height),
                  withAttributes: attributes)
    }
}
