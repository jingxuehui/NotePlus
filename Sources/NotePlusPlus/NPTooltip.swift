import AppKit

// MARK: - 自定义鼠标提示（深色圆角气泡 + 小箭头，对齐系统深色提示样式）

/// 全局提示入口：`NPTooltip.show(_:anchor:)` / `NPTooltip.hide()`。
/// 通过给任意 NSView 挂 `npTooltip` 文本即可，展示、定位、显隐均由本组件接管。
@MainActor
enum NPTooltip {
    static func show(_ text: String?, anchor: NSView) {
        guard let text, !text.isEmpty else {
            hide()
            return
        }
        Controller.shared.schedule(text: text, anchor: anchor)
    }

    static func hide() {
        Controller.shared.cancelPending()
        Controller.shared.hideNow()
    }
}

// MARK: - NSView 扩展：挂载提示文本

private var npTooltipAssociatedKey: UInt8 = 0
private var npTooltipTrackerKey: UInt8 = 0

extension NSView {
    /// 自定义深色提示文本；置 nil 移除。替代系统的 `toolTip`，样式见 NPTooltip。
    var npTooltip: String? {
        get { objc_getAssociatedObject(self, &npTooltipAssociatedKey) as? String }
        set {
            objc_setAssociatedObject(self, &npTooltipAssociatedKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            ensureTooltipTracker()
            if NPTooltipControllerHolder.current?.isShowing(for: self) == true {
                NPTooltip.hide()
            }
        }
    }

    private func ensureTooltipTracker() {
        if objc_getAssociatedObject(self, &npTooltipTrackerKey) == nil {
            let tracker = NPTooltipTracker(decorated: self)
            objc_setAssociatedObject(self, &npTooltipTrackerKey, tracker, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

/// 借助 NSTrackingArea 感知鼠标进出，把显隐转交给 NPTooltip。
final class NPTooltipTracker: NSView {
    private weak var decorated: NSView?

    init(decorated: NSView) {
        self.decorated = decorated
        super.init(frame: .zero)
        decorated.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func mouseEntered(with event: NSEvent) {
        guard let decorated else { return }
        NPTooltip.show(decorated.npTooltip, anchor: decorated)
    }

    override func mouseExited(with event: NSEvent) {
        NPTooltip.hide()
    }
}

// MARK: - 展示控制器（气泡窗口 + 延迟显示 + 位置计算）

@MainActor
private final class NPTooltipControllerHolder {
    static weak var current: Controller?
}

@MainActor
private final class Controller {
    static let shared = Controller()

    private var window: NSWindow?
    private var contentView: NPTipContentView?
    private var pendingTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private(set) var anchor: NSView?
    private(set) var text: String?
    private var lastHideTime: TimeInterval = 0

    private init() {
        NPTooltipControllerHolder.current = self
    }

    func isShowing(for view: NSView) -> Bool {
        anchor === view && (window?.isVisible ?? false)
    }

    /// 延迟展示；刚隐藏过的短时间内再次悬停时用更短延迟，手感更跟手。
    func schedule(text: String, anchor: NSView) {
        if isShowing(for: anchor) && self.text == text { return }
        cancelPending()
        self.text = text
        self.anchor = anchor
        let now = ProcessInfo.processInfo.systemUptime
        let delay: TimeInterval = (now - lastHideTime) < 0.5 ? 0.08 : 0.4
        pendingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.present()
        }
    }

    func cancelPending() {
        pendingTask?.cancel()
        pendingTask = nil
    }

    func hideNow() {
        cancelPending()
        watchTask?.cancel()
        watchTask = nil
        anchor = nil
        text = nil
        if let window, window.isVisible {
            window.orderOut(nil)
            lastHideTime = ProcessInfo.processInfo.systemUptime
        }
    }

    // MARK: 展示

    private func present() {
        guard let anchor, let text else { return }
        guard let hostWindow = anchor.window, hostWindow.isVisible else {
            hideNow()
            return
        }

        let content = ensureWindow()

        // 尺寸：文本 + 内边距，另加箭头高度与四周投影留白
        let font = NPUI.font(12)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let bubbleWidth = max(ceil(textSize.width) + 20, 44)
        let bubbleHeight = ceil(textSize.height) + 10
        let tailHeight: CGFloat = 5
        let inset = NPTipContentView.shadowInset
        content.update(text: text,
                       bubbleSize: NSSize(width: bubbleWidth, height: bubbleHeight),
                       tailHeight: tailHeight)

        // 锚点视图在屏幕坐标系中的位置
        let frameInWindow = anchor.convert(anchor.bounds, to: nil)
        let anchorScreenFrame = hostWindow.convertToScreen(frameInWindow)
        let screen = hostWindow.screen ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? anchorScreenFrame

        // 优先在锚点下方展示，放不下则翻转到上方
        let gap: CGFloat = 7
        var tailUp = true
        var windowOriginY = anchorScreenFrame.minY - gap - (bubbleHeight + tailHeight + inset)
        if windowOriginY < visibleFrame.minY {
            tailUp = false
            windowOriginY = anchorScreenFrame.maxY + gap - inset
        }

        let windowSize = NSSize(width: bubbleWidth + inset * 2,
                                height: bubbleHeight + tailHeight + inset * 2)
        let centerScreenX = anchorScreenFrame.midX
        var windowOriginX = centerScreenX - windowSize.width / 2
        windowOriginX = min(max(windowOriginX, visibleFrame.minX + 4),
                            visibleFrame.maxX - windowSize.width - 4)

        let tailX = centerScreenX - windowOriginX
        content.setTail(anchorX: tailX, tailUp: tailUp)

        let windowFrame = NSRect(x: windowOriginX, y: windowOriginY,
                                 width: windowSize.width, height: windowSize.height)
        window?.setFrame(windowFrame, display: true)
        window?.orderFrontRegardless()

        startWatch()
    }

    private func ensureWindow() -> NPTipContentView {
        if let contentView { return contentView }
        let content = NPTipContentView(frame: NSRect(x: 0, y: 0, width: 60, height: 24))
        let win = NSWindow(contentRect: content.frame,
                           styleMask: [.borderless],
                           backing: .buffered,
                           defer: true)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.level = .floating
        win.ignoresMouseEvents = true
        // 投影由视图自绘（带留白），窗口级阴影关闭以免重复叠加
        win.hasShadow = false
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.contentView = content
        window = win
        contentView = content
        return content
    }

    /// 悬浮期间周期检查宿主窗口是否仍然可见（例如查找栏被关闭时），不可见立即隐藏。
    private func startWatch() {
        watchTask?.cancel()
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                guard let self else { return }
                if let anchor = self.anchor, let window = anchor.window, window.isVisible {
                    continue
                }
                self.hideNow()
                return
            }
        }
    }
}

// MARK: - 气泡绘制视图

/// 深色圆角气泡 + 小三角箭头；窗口背景透明，全部由本视图绘制。
final class NPTipContentView: NSView {
    private var text: String = ""
    private var bubbleSize: NSSize = .zero
    private var tailHeight: CGFloat = 5
    private var tailX: CGFloat = 0
    private var tailUp = true

    /// 四周投影留白：投影画在留白内，避免被窗口裁掉
    static let shadowInset: CGFloat = 10

    private static let bubbleColor = NSColor(calibratedWhite: 0.23, alpha: 0.97)
    private static let textColor = NSColor.white
    private static let shadowColor = NSColor.black.withAlphaComponent(0.40)

    override var isFlipped: Bool { false }

    func update(text: String, bubbleSize: NSSize, tailHeight: CGFloat) {
        self.text = text
        self.bubbleSize = bubbleSize
        self.tailHeight = tailHeight
        needsDisplay = true
    }

    func setTail(anchorX: CGFloat, tailUp: Bool) {
        self.tailX = anchorX
        self.tailUp = tailUp
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = 6
        let tailWidth: CGFloat = 12
        let inset = Self.shadowInset

        let bubbleRect: NSRect
        if tailUp {
            bubbleRect = NSRect(x: inset, y: inset, width: bubbleSize.width, height: bubbleSize.height)
        } else {
            bubbleRect = NSRect(x: inset, y: inset + tailHeight, width: bubbleSize.width, height: bubbleSize.height)
        }

        NSColor.clear.setFill()
        bounds.fill()

        // 气泡 + 箭头合成一条路径，整体投一次阴影（避免接缝与重复叠加）
        let shape = NSBezierPath(roundedRect: bubbleRect, xRadius: radius, yRadius: radius)
        let tailX = min(max(self.tailX, bubbleRect.minX + 10), bubbleRect.maxX - 10)
        let tailPath = NSBezierPath()
        if tailUp {
            let baseY = bubbleRect.maxY - 0.5
            tailPath.move(to: NSPoint(x: tailX - tailWidth / 2, y: baseY))
            tailPath.line(to: NSPoint(x: tailX + tailWidth / 2, y: baseY))
            tailPath.line(to: NSPoint(x: tailX, y: baseY + tailHeight + 0.5))
        } else {
            let baseY = bubbleRect.minY + 0.5
            tailPath.move(to: NSPoint(x: tailX - tailWidth / 2, y: baseY))
            tailPath.line(to: NSPoint(x: tailX + tailWidth / 2, y: baseY))
            tailPath.line(to: NSPoint(x: tailX, y: baseY - tailHeight - 0.5))
        }
        tailPath.close()
        shape.append(tailPath)

        // 投影：向下偏移的柔和阴影，让气泡从背景上浮起来
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -2),
                              blur: 9,
                              color: Self.shadowColor.cgColor)
            Self.bubbleColor.setFill()
            shape.fill()
            context.restoreGState()
        } else {
            Self.bubbleColor.setFill()
            shape.fill()
        }

        // 文本
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NPUI.font(12),
            .foregroundColor: Self.textColor,
            .paragraphStyle: paragraph
        ]
        let textRect = NSRect(x: bubbleRect.minX + 10,
                              y: bubbleRect.minY + (bubbleSize.height - 16) / 2,
                              width: bubbleSize.width - 20, height: 16)
        text.draw(in: textRect, withAttributes: attributes)
    }
}
