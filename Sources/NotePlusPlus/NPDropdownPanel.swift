import AppKit

/// 下拉弹层的选项
struct NPDropdownOption {
    let title: String
    /// 左侧国旗 emoji（如 🇨🇳），为 nil 不显示
    var flag: String?
    /// 左侧强调色圆点（如配色主题预览），为 nil 不显示
    var dotColor: NSColor?
    /// 禁用项置灰、不可选（如「敬请期待」的语言）
    var isEnabled: Bool
    /// 关联值（提交时原样回调给调用方）
    var value: String?

    init(title: String, flag: String? = nil, dotColor: NSColor? = nil,
         isEnabled: Bool = true, value: String? = nil) {
        self.title = title
        self.flag = flag
        self.dotColor = dotColor
        self.isEnabled = isEnabled
        self.value = value
    }
}

/// 自绘下拉弹层：悬停实时预览、点击提交、Esc / 点击外部关闭。
/// 不用 NSMenu——原生菜单无法做「悬停预览」与自绘色点行。
@MainActor
final class NPDropdownPanel: NSPanel {
    private let options: [NPDropdownOption]
    private var selectedIndex: Int
    private var committed = false

    private let rowHeight: CGFloat = 28
    private let onSelect: (Int) -> Void
    /// 悬停某行时回调（行索引）；离开列表 / 关闭还原时回调 nil
    private let onPreview: (Int?) -> Void

    private var rows: [NPDropdownRow] = []
    private var eventMonitors: [Any] = []
    /// 应用/宿主窗口通知观察者（切到其他应用、宿主窗口失焦或移动时自动关闭）
    private var observers: [NSObjectProtocol] = []

    /// 在锚点控件下方弹出。返回面板实例（供调用方在必要时提前关闭）。
    @discardableResult
    static func show(anchor: NSView,
                     options: [NPDropdownOption],
                     selectedIndex: Int,
                     rowWidth: CGFloat = 150,
                     onSelect: @escaping (Int) -> Void,
                     onPreview: @escaping (Int?) -> Void) -> NPDropdownPanel {
        let panel = NPDropdownPanel(
            options: options,
            selectedIndex: selectedIndex,
            width: max(rowWidth, 120),
            onSelect: onSelect,
            onPreview: onPreview
        )
        panel.positionBelow(anchor: anchor)
        panel.orderFront(nil)
        panel.makeKey()
        panel.beginMonitoring(anchorWindow: anchor.window)
        return panel
    }

    private init(options: [NPDropdownOption], selectedIndex: Int, width: CGFloat,
                 onSelect: @escaping (Int) -> Void, onPreview: @escaping (Int?) -> Void) {
        self.options = options
        self.selectedIndex = min(max(selectedIndex, 0), max(options.count - 1, 0))
        self.onSelect = onSelect
        self.onPreview = onPreview
        let height = CGFloat(options.count) * rowHeight + 12
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // 作为设置窗口的一部分使用：应用切到后台时随窗口一起隐藏 / 关闭，
        // 不能像独立浮窗一样留在屏幕上
        hidesOnDeactivate = true
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        buildContent()
    }

    private func buildContent() {
        let palette = NPTheme.palette
        let container = NSView(frame: NSRect(origin: .zero, size: contentView!.bounds.size))
        container.wantsLayer = true
        container.layer?.backgroundColor = palette.cardBackground.cgColor
        container.layer?.cornerRadius = 10
        container.layer?.borderWidth = 1
        container.layer?.borderColor = palette.cardStroke.cgColor
        container.layer?.masksToBounds = true
        contentView = container

        for (index, option) in options.enumerated() {
            let row = NPDropdownRow(option: option,
                                    isSelected: index == selectedIndex,
                                    rowHeight: rowHeight)
            row.frame = NSRect(x: 0, y: container.bounds.height - rowHeight - CGFloat(index) * rowHeight,
                               width: container.bounds.width, height: rowHeight)
            row.onHover = { [weak self] hovering in
                guard let self else { return }
                self.onPreview(hovering && self.options[index].isEnabled ? index : nil)
            }
            row.onClicked = { [weak self] in
                guard let self, self.options[index].isEnabled else { return }
                self.committed = true
                self.selectedIndex = index
                self.onSelect(index)
                self.closePanel()
            }
            container.addSubview(row)
            rows.append(row)
        }
    }

    /// 锚点控件正下方弹出（翻转坐标系换算），放不下时向上翻
    private func positionBelow(anchor: NSView) {
        guard let window = anchor.window, let content = contentView else { return }
        let anchorRectInWindow = anchor.convert(anchor.bounds, to: nil)
        guard let screenFrame = NSScreen.main?.visibleFrame else { return }
        let panelSize = content.bounds.size

        // 面板出现在锚点正下方：面板顶边 = 锚点底边 - 4（AppKit 窗口坐标 y 向上）
        let panelTopInWindow = anchorRectInWindow.minY - 4
        var originY = window.frame.minY + panelTopInWindow - panelSize.height

        let anchorScreenX = window.frame.minX + anchorRectInWindow.midX
        var originX = anchorScreenX - panelSize.width / 2
        originX = min(max(originX, screenFrame.minX + 8), screenFrame.maxX - panelSize.width - 8)
        originY = min(max(originY, screenFrame.minY + 8), screenFrame.maxY - panelSize.height - 8)
        setFrameOrigin(NSPoint(x: originX, y: originY))
    }

    /// 追加事件监控句柄（add*Monitor 返回 Any?，统一在此解包）
    private func appendMonitor(_ token: Any?) {
        if let token {
            eventMonitors.append(token)
        }
    }

    private func beginMonitoring(anchorWindow: NSWindow?) {
        // 点击面板外部：关闭并还原预览
        appendMonitor(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closePanel() }
        })
        appendMonitor(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.window !== self else {
                return event
            }
            self.closePanel()
            return nil
        })
        // Esc / 回车关闭（回车视为未选择，统一走关闭还原）
        appendMonitor(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            self.closePanel()
            return nil
        })

        // 弹层属于设置窗口的一部分：应用切后台、宿主窗口失焦 / 移动 / 缩放时自动关闭并还原
        let center = NotificationCenter.default
        let close: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.closePanel() }
        }
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification,
                                            object: nil, queue: .main, using: close))
        // 注意：不要监听 didResignKey —— 面板自身取得 key 状态时锚点窗口会失焦，
        // 监听它会导致弹层刚打开就被关掉
        if let anchorWindow {
            for name in [NSWindow.didMoveNotification,
                         NSWindow.didResizeNotification,
                         NSWindow.willCloseNotification] {
                observers.append(center.addObserver(forName: name, object: anchorWindow, queue: .main, using: close))
            }
        }
    }

    /// 是否已执行过关闭（应用失活可能先把面板隐藏，此时不能因为 isVisible 为 false 跳过还原）
    private var isClosed = false

    func closePanel() {
        guard !isClosed else { return }
        isClosed = true
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        eventMonitors = []
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        if !committed {
            onPreview(nil)
        }
        orderOut(nil)
        close()
    }
}

/// 弹层内的单行：左侧旗标 / 色点，右侧选中勾
private final class NPDropdownRow: NSView {
    let option: NPDropdownOption
    private var isSelected: Bool
    private let rowHeight: CGFloat
    private var isHovered = false

    var onHover: ((Bool) -> Void)?
    var onClicked: (() -> Void)?

    private let palette = NPTheme.palette
    /// 国旗 / 色点仅在选项带对应内容时创建（无图标的选项不画任何前置装饰）
    private let flagLabel: NSTextField?
    private let dotView: NSView?
    private let titleLabel: NSTextField
    private let checkLabel: NSTextField
    /// 标题的左起点：无前置图标时贴左，有图标时让出图标宽度
    private let titleInset: CGFloat

    init(option: NPDropdownOption, isSelected: Bool, rowHeight: CGFloat) {
        self.option = option
        self.isSelected = isSelected
        self.rowHeight = rowHeight

        let midY = (rowHeight - 16) / 2
        if let flag = option.flag {
            let label = NSTextField(labelWithString: flag)
            label.font = .systemFont(ofSize: 12)
            label.frame = NSRect(x: 12, y: midY, width: 24, height: 16)
            flagLabel = label
            titleInset = 42
        } else {
            flagLabel = nil
            titleInset = option.dotColor == nil ? 14 : 42
        }

        if let color = option.dotColor {
            let dot = NSView(frame: NSRect(x: 14, y: midY + 3, width: 10, height: 10))
            dot.wantsLayer = true
            dot.layer?.backgroundColor = color.cgColor
            dot.layer?.cornerRadius = 5
            dot.layer?.borderWidth = 1
            dot.layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
            dotView = dot
        } else {
            dotView = nil
        }

        titleLabel = NSTextField(labelWithString: option.title)
        titleLabel.font = .systemFont(ofSize: 12.5)
        titleLabel.textColor = option.isEnabled ? palette.fieldText : palette.mutedText.withAlphaComponent(0.7)
        titleLabel.frame = NSRect(x: titleInset, y: midY, width: 160, height: 16)

        checkLabel = NSTextField(labelWithString: "✓")
        checkLabel.font = .systemFont(ofSize: 12, weight: .medium)
        checkLabel.textColor = palette.tabSelectedAccent
        checkLabel.frame = NSRect(x: 0, y: midY, width: 18, height: 16)
        checkLabel.isHidden = !isSelected

        super.init(frame: .zero)
        wantsLayer = true
        if let flagLabel { addSubview(flagLabel) }
        if let dotView { addSubview(dotView) }
        addSubview(titleLabel)
        addSubview(checkLabel)
        if !option.isEnabled { layer?.opacity = 0.55 }
        updateTrackingAreas()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func layout() {
        super.layout()
        checkLabel.frame.origin.x = bounds.width - 26
        titleLabel.frame.size.width = bounds.width - titleInset - 30
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.backgroundColor = palette.hoverHighlight.cgColor
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.backgroundColor = NSColor.clear.cgColor
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {
        onClicked?()
    }

    override func resetCursorRects() {
        if option.isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }
}
