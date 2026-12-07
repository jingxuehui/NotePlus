import AppKit

/// 侧栏宽度拖拽条：夹在资源管理器与编辑区两列之间的缝隙里，左右拖动调整侧栏宽度。
///
/// 只负责原始鼠标位移与光标变化，宽度夹取与持久化由 `MainWindowController` 处理。
final class NPSidebarResizer: NSView {
    /// 拖拽中回调（传入期望宽度，控制器负责夹到合法区间）
    var onResize: ((CGFloat) -> Void)?
    /// 拖拽结束回调（用于把宽度写入会话）
    var onResizeEnd: (() -> Void)?
    /// 拖拽起始时的侧栏宽度
    var currentWidth: CGFloat = 230
    /// 位移方向系数：侧栏在左侧拖右变宽 (+1)；停靠区在右侧拖左变宽 (-1)
    var deltaSign: CGFloat = 1

    private var startWidth: CGFloat = 0
    private var startX: CGFloat = 0
    private var isHovered = false
    private var hoverTracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !isHovered else { return }
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard isHovered else { return }
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        startWidth = currentWidth
        startX = event.locationInWindow.x
    }

    override func mouseDragged(with event: NSEvent) {
        // 用窗口坐标算位移：本视图自身会随宽度变化而移动，视图内坐标会漂移
        onResize?(startWidth + deltaSign * (event.locationInWindow.x - startX))
    }

    override func mouseUp(with event: NSEvent) {
        onResizeEnd?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isHovered else { return }
        // 悬停时画一条细分隔线，提示这里可以拖拽
        NPTheme.palette.tabSelectedAccent.withAlphaComponent(0.55).setFill()
        let barWidth: CGFloat = 3
        let rect = NSRect(x: (bounds.width - barWidth) / 2, y: 10,
                          width: barWidth, height: max(bounds.height - 20, 0))
        NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
    }
}
