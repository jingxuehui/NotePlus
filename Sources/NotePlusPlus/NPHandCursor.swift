import AppKit

/// 悬停时显示小手光标（pointing hand）的按钮。
/// 通过 resetCursorRects 声明光标矩形：移出后自动恢复箭头，无需手动 push/pop。
///
/// 同时负责鼠标悬停时的浅灰底色块（截图样式：圆角浅紫灰填充 + 图标不变色），
/// 所有图标/文字按钮都继承本类，因此悬停反馈统一在此维护。
class NPHandCursorButton: NSButton {
    /// 自定义悬停底色；为 nil 时使用当前主题的默认悬停色
    private var customHoverColor: NSColor?

    /// 悬停底色（跟随主题）
    var hoverHighlightColor: NSColor? {
        get { customHoverColor ?? NPTheme.palette.hoverHighlight }
        set { customHoverColor = newValue }
    }
    /// 是否绘制悬停底色（纯文字分页等不需要底色时置 false）
    var showsHoverHighlight = true
    /// 悬停底色圆角
    var hoverCornerRadius: CGFloat = 6
    /// 高亮块相对按钮 frame 的内缩（工具栏图标按钮留 2pt 边距更接近参考图的小方块）
    var hoverInsetDx: CGFloat = 0
    var hoverInsetDy: CGFloat = 0

    private var hoverArea: NSTrackingArea?
    private var isHovered = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: NPTheme.didChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func themeDidChange() {
        needsDisplay = true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // 只重建自己的悬停区域，保留其它（例如提示气泡）挂在本视图上的 tracking area
        if let hoverArea {
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard showsHoverHighlight, isEnabled, hoverHighlightColor != nil else { return }
        if !isHovered {
            isHovered = true
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered, showsHoverHighlight, isEnabled, let color = hoverHighlightColor {
            let palette = NPTheme.palette
            let rect = bounds.insetBy(dx: hoverInsetDx, dy: hoverInsetDy)
            let path = NSBezierPath(roundedRect: rect, xRadius: hoverCornerRadius, yRadius: hoverCornerRadius)
            color.setFill()
            path.fill()
            // 半透明填充在深色底上偏弱，再加一圈细描边让高亮块边界更清楚
            palette.tabSelectedAccent.withAlphaComponent(palette.isDark ? 0.32 : 0.24).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        super.draw(dirtyRect)
    }
}
