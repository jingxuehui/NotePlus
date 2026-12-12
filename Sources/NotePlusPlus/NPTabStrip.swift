import AppKit

/// 标签栏数据项：标题 + 按文件类型生成的图标 + 是否置顶 / 是否有未保存修改。
struct NPTabItem {
    let title: String
    let icon: NSImage
    var isPinned: Bool = false
    var isDirty: Bool = false
}

/// 圆角胶囊标签栏：选中标签白底 + 浅灰描边，未选中浅灰底；每个标签含文件图标、标题、置顶图钉与关闭按钮。
/// 背景一律由 layer 合成，避免异常 dirtyRect 影响绘制。
final class NPTabStrip: NSView {
    var items: [NPTabItem] = [] {
        didSet { rebuildCells() }
    }
    var selectedIndex: Int = 0 {
        didSet { rebuildCells() }
    }
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onPin: ((Int) -> Void)?
    /// 右键标签：外部按需返回菜单（nil 表示不弹）
    var onContextMenu: ((Int, NSEvent) -> NSMenu?)?
    /// 点击「多行平铺」按钮（由外部控制器切换并持久化）
    var onToggleWrap: (() -> Void)?
    /// 标签增删 / 宽度变化后回调：多行平铺所需高度可能变了，外部据此重排界面
    var onItemsChanged: (() -> Void)?

    /// 单行标签栏高度（与普通单行模式一致，随界面缩放变化）
    var singleRowHeight: CGFloat = NPUI.scaled(30)

    /// 多行平铺模式：标签按宽度折行，超出则退回单行横向滚动
    var wrapsRows = false {
        didSet {
            guard wrapsRows != oldValue else { return }
            scrollOffset = 0
            refreshWrapButton()
            relayout()
        }
    }

    /// 标签栏最右的多行平铺开关按钮
    private let wrapButton = NPHandCursorButton(title: "", target: nil, action: nil)
    /// 按钮下方的实心底衬：避免半透明的标签从按钮底下透出来
    private let wrapDock = NSView()
    /// 底衬左侧的分隔线
    private let wrapDockLine = NSView()
    private let wrapButtonWidth: CGFloat = 30
    /// 多行模式下单行的高度与行距
    private let wrapRowHeight: CGFloat = 24
    private let wrapRowGap: CGFloat = 4
    private let wrapVerticalInset: CGFloat = 4
    /// 最多折几行（再多就挤占编辑器太多空间）
    private let maxWrapRows = 6

    private var cells: [NPTabCell] = []
    /// 多行平铺时内容整体居中后的顶部留白（用于让右侧按钮对齐首行）
    private var wrapTopInset: CGFloat = 0
    /// 上下各一条 1pt 细线，把标签栏与工具栏、编辑器分隔开
    private let topLine = NSView()
    private let bottomLine = NSView()
    /// 标签溢出时显示的悬浮滚动条
    private let scrollbar = NPTabScrollbar()

    /// 横向滚动偏移；超出范围时自动钳制
    private var scrollOffset: CGFloat = 0 {
        didSet {
            let clamped = min(max(scrollOffset, 0), overflowAmount())
            if clamped != scrollOffset {
                scrollOffset = clamped
                return
            }
            relayout()
        }
    }

    private let cellInsetY: CGFloat = 2
    /// 标签之间的水平间距（紧凑排布，仅留细缝）
    private let cellGap: CGFloat = 2

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for line in [topLine, bottomLine] {
            line.wantsLayer = true
            addSubview(line)
        }
        addSubview(scrollbar)
        scrollbar.onRatioChange = { [weak self] ratio in
            guard let self else { return }
            self.scrollOffset = ratio * self.overflowAmount()
        }

        wrapDock.wantsLayer = true
        addSubview(wrapDock)
        wrapDockLine.wantsLayer = true
        addSubview(wrapDockLine)

        wrapButton.image = NSImage(systemSymbolName: "rectangle.grid.1x2", accessibilityDescription: "多行平铺")
        wrapButton.bezelStyle = .regularSquare
        wrapButton.isBordered = false
        wrapButton.imagePosition = .imageOnly
        wrapButton.imageScaling = .scaleProportionallyDown
        wrapButton.target = self
        wrapButton.action = #selector(toggleWrapTapped)
        wrapButton.npTooltip = "多行平铺标签"
        wrapButton.hoverCornerRadius = 4
        addSubview(wrapButton)

        applyTheme()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )
    }

    @objc private func themeChanged() {
        applyTheme()
        rebuildCells()
    }

    @objc private func toggleWrapTapped() { onToggleWrap?() }

    /// 多行平铺按钮的开关态配色
    private func refreshWrapButton() {
        let palette = NPTheme.palette
        wrapButton.contentTintColor = wrapsRows ? palette.tabSelectedAccent : palette.toolBarIcon
        wrapButton.layer?.backgroundColor = wrapsRows
            ? palette.tabSelectedFill.cgColor
            : NSColor.clear.cgColor
        wrapButton.wantsLayer = true
    }

    private func applyTheme() {
        let palette = NPTheme.palette
        layer?.backgroundColor = palette.tabStripBackground.cgColor
        // 滚动后溢出可视区域的标签靠这里裁剪
        layer?.masksToBounds = true
        // 顶部线与工具栏相接，用更实的颜色才能看清分隔效果
        topLine.layer?.backgroundColor = palette.toolBarSeparator.cgColor
        bottomLine.layer?.backgroundColor = palette.tabStripLine.cgColor
        // 底衬用标签栏自身的实色，标签滚到下面也不会透出来
        wrapDock.layer?.backgroundColor = palette.tabStripBackground.cgColor
        wrapDockLine.layer?.backgroundColor = palette.toolBarSeparator.cgColor
        refreshWrapButton()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    /// 所有标签首尾相接后的总宽度（含左右 6pt 边距）
    private func contentWidth() -> CGFloat {
        guard !cells.isEmpty else { return 0 }
        let total = cells.reduce(0) { $0 + $1.preferredWidth }
        return total + cellGap * CGFloat(cells.count - 1) + 12
    }

    /// 去掉右侧多行按钮后可用于摆放标签的宽度
    private var usableWidth: CGFloat {
        max(bounds.width - wrapButtonWidth, 24)
    }

    /// 内容超出可视宽度的部分（滚动条出现与钳制的依据）
    private func overflowAmount() -> CGFloat {
        max(contentWidth() - usableWidth, 0)
    }

    /// 多行平铺模式所需高度；单行模式返回 nil
    func preferredHeight(forWidth width: CGFloat) -> CGFloat? {
        guard wrapsRows else { return nil }
        let rows = wrappedRowCount(availableWidth: max(width - wrapButtonWidth - 6, 60))
        // 只占一行时保持与普通标签栏等高：切换平铺开关不会让标签栏突然变高
        guard rows > 1 else { return singleRowHeight }
        return CGFloat(rows) * wrapRowHeight + CGFloat(rows - 1) * wrapRowGap + wrapVerticalInset * 2 + 1
    }

    /// 按可用宽度贪心折行，返回行数（至少 1 行，最多 maxWrapRows）
    private func wrappedRowCount(availableWidth: CGFloat) -> Int {
        var rows = 1
        var x: CGFloat = 0
        for cell in cells {
            let width = cell.preferredWidth
            if x > 0, x + width > availableWidth {
                rows += 1
                x = width + cellGap
            } else {
                x += width + cellGap
            }
            if rows >= maxWrapRows { break }
        }
        return min(rows, maxWrapRows)
    }

    func relayout() {
        topLine.frame = NSRect(x: 0, y: max(bounds.height - 1, 0), width: bounds.width, height: 1)
        bottomLine.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        if wrapsRows {
            relayoutWrapped()
        } else {
            relayoutSingleRow()
        }
        // 上下各留 1pt 给分隔线，避免底衬把细线覆盖掉
        let dockHeight = max(bounds.height - 2, 0)
        wrapDock.frame = NSRect(x: bounds.width - wrapButtonWidth, y: 1,
                                width: wrapButtonWidth, height: dockHeight)
        wrapDockLine.frame = NSRect(x: wrapDock.frame.minX, y: 1, width: 1, height: dockHeight)
        // 多行平铺时按钮对齐第一行，避免悬在几行中间
        let buttonSide: CGFloat = 22
        let buttonY = wrapsRows
            ? max(bounds.height - wrapTopInset - wrapRowHeight + (wrapRowHeight - buttonSide) / 2, 0)
            : (bounds.height - buttonSide) / 2
        wrapButton.frame = NSRect(x: bounds.width - wrapButtonWidth + 4,
                                  y: buttonY, width: buttonSide, height: buttonSide)
    }

    private func relayoutSingleRow() {
        let height = max(bounds.height - cellInsetY * 2 - 1, 18)
        var x: CGFloat = 6 - scrollOffset
        for cell in cells {
            let width = cell.preferredWidth
            cell.frame = NSRect(x: x, y: cellInsetY + 1, width: width, height: height)
            x += width + cellGap
        }
        layoutScrollbar()
    }

    /// 多行平铺：从顶部往下逐行摆放，超过可用宽度就换行
    private func relayoutWrapped() {
        scrollbar.isHidden = true
        let available = max(usableWidth - 6, 60)
        // 整块内容在标签栏里垂直居中：只有一行时与普通单行模式一样居中
        let rows = CGFloat(wrappedRowCount(availableWidth: available))
        let totalHeight = rows * wrapRowHeight + max(rows - 1, 0) * wrapRowGap
        let topInset = max((bounds.height - totalHeight) / 2, 0)
        wrapTopInset = topInset
        var row = 0
        var x: CGFloat = 6
        for cell in cells {
            let width = cell.preferredWidth
            if x > 6, x + width > available + 6 {
                row = min(row + 1, maxWrapRows - 1)
                x = 6
            }
            let y = bounds.height - topInset - CGFloat(row + 1) * wrapRowHeight - CGFloat(row) * wrapRowGap
            cell.frame = NSRect(x: x, y: y, width: width, height: wrapRowHeight)
            x += width + cellGap
        }
    }

    /// 轨迹板横扫 / 鼠标滚轮都能滚动标签条。
    /// AppKit 的 scrollingDelta 以「内容移动方向」为正，取负号才符合
    /// macOS 自然滚动手势：手指往左扫，内容跟手往左、露出右侧标签。
    override func scrollWheel(with event: NSEvent) {
        // 多行平铺时全部标签可见，不需要横向滚动
        guard !wrapsRows else { return }
        let delta = event.scrollingDeltaX + event.scrollingDeltaY
        guard delta != 0 else { return }
        scrollOffset -= delta
    }

    /// 确保选中的标签完整出现在可视区域内（单行模式）
    private func revealSelected() {
        guard !wrapsRows, selectedIndex < cells.count, usableWidth > 24 else { return }
        var x: CGFloat = 6
        for index in 0..<selectedIndex {
            x += cells[index].preferredWidth + cellGap
        }
        let selectedWidth = cells[selectedIndex].preferredWidth
        if x - scrollOffset < 0 {
            scrollOffset = x - 6
        } else if x + selectedWidth - scrollOffset > usableWidth - 6 {
            scrollOffset = x + selectedWidth + 6 - usableWidth
        }
    }

    private func layoutScrollbar() {
        let overflow = overflowAmount()
        guard overflow > 1, bounds.width > 24 else {
            scrollbar.isHidden = true
            return
        }
        scrollbar.isHidden = false
        scrollbar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 3)
        let thumbLength = max(bounds.width * bounds.width / (bounds.width + overflow), 44)
        scrollbar.configure(thumbLength: thumbLength, offsetRatio: scrollOffset / overflow)
    }

    override func layout() {
        super.layout()
        relayout()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout()
    }

    private func rebuildCells() {
        cells.forEach { $0.removeFromSuperview() }
        cells = []
        for (index, item) in items.enumerated() {
            let cell = NPTabCell(
                item: item,
                index: index,
                isSelected: index == selectedIndex,
                onSelect: { [weak self] in self?.onSelect?(index) },
                onClose: { [weak self] in self?.onClose?(index) },
                onPin: { [weak self] in self?.onPin?(index) }
            )
            cell.onContextMenu = { [weak self, weak cell] event in
                guard let self, let cell, let menu = self.onContextMenu?(index, event) else { return }
                NSMenu.popUpContextMenu(menu, with: event, for: cell)
            }
            addSubview(cell)
            cells.append(cell)
        }
        // 标签视图是后加的，这里把底衬 / 分隔线 / 多行按钮 / 滚动条重新提到最上层
        for view in [wrapDock, wrapDockLine, topLine, bottomLine, wrapButton, scrollbar] {
            addSubview(view, positioned: .above, relativeTo: nil)
        }
        revealSelected()
        relayout()
        onItemsChanged?()
    }
}

/// 标签溢出时显示在标签栏底部的悬浮滚动条：拇指长度按内容比例，可拖动。
private final class NPTabScrollbar: NSView {
    /// 拖动时回调新的偏移比例（0...1）
    var onRatioChange: ((CGFloat) -> Void)?

    private let thumb = NSView()
    private var thumbLength: CGFloat = 44
    private var ratio: CGFloat = 0
    private var dragStartX: CGFloat = 0
    private var dragStartRatio: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        thumb.wantsLayer = true
        addSubview(thumb)
        applyTheme()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func themeChanged() { applyTheme() }

    private func applyTheme() {
        let dark = NPTheme.palette.isDark
        thumb.layer?.backgroundColor = (dark
            ? NSColor.white.withAlphaComponent(0.28)
            : NSColor.black.withAlphaComponent(0.22)).cgColor
    }

    func configure(thumbLength: CGFloat, offsetRatio: CGFloat) {
        self.thumbLength = thumbLength
        self.ratio = min(max(offsetRatio, 0), 1)
        needsLayout = true
        layoutThumb()
    }

    private func layoutThumb() {
        guard bounds.width > 0 else { return }
        let height = max(bounds.height - 1, 2)
        thumb.layer?.cornerRadius = height / 2
        thumb.frame = NSRect(x: ratio * max(bounds.width - thumbLength, 0),
                             y: (bounds.height - height) / 2,
                             width: thumbLength,
                             height: height)
    }

    override func layout() {
        super.layout()
        layoutThumb()
    }

    override func mouseDown(with event: NSEvent) {
        dragStartX = convert(event.locationInWindow, from: nil).x
        dragStartRatio = ratio
    }

    override func mouseDragged(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        let track = max(bounds.width - thumbLength, 1)
        let ratio = min(max(dragStartRatio + (x - dragStartX) / track, 0), 1)
        onRatioChange?(ratio)
    }
}

private final class NPTabCell: NSView {
    private let titleText: String
    private let isSelected: Bool
    private let isDirty: Bool
    private let onSelect: () -> Void
    private let onClose: () -> Void
    private let onPin: () -> Void
    /// 右键菜单回调（由标签栏注入）
    var onContextMenu: ((NSEvent) -> Void)?

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let accentBar = NSView()
    private let dirtyDot = NSView()
    private let pinButton = NPHandCursorButton()
    private let closeButton = NPHandCursorButton()
    private var hovered = false

    /// 配色跟随全局主题（选中：浅底 + 细描边；未选中：灰底）
    private let palette = NPTheme.palette

    /// 标签字号随界面缩放因子变化
    private var baseFont: NSFont { NPUI.font(12) }
    private var boldFont: NSFont { NPUI.font(12, .medium) }

    var preferredWidth: CGFloat {
        let font = isSelected ? boldFont : baseFont
        let textWidth = (titleText as NSString).size(withAttributes: [.font: font]).width
        // 左内边距 10 + 图标 16 + 间距 6 + 标题 + (未保存圆点 4+7) + 5 + 图钉 13 + 2 + 关闭 18 + 右内边距 8
        // 基础 78 为圆点以外的固定占用，额外留 2pt 余量，避免中文标题被压缩成省略号
        let dotWidth: CGFloat = isDirty ? 11 : 0
        return min(max(ceil(textWidth) + 80 + dotWidth, 104), 280)
    }

    init(item: NPTabItem, index: Int, isSelected: Bool,
         onSelect: @escaping () -> Void,
         onClose: @escaping () -> Void,
         onPin: @escaping () -> Void) {
        self.titleText = item.title
        self.isSelected = isSelected
        self.isDirty = item.isDirty
        self.onSelect = onSelect
        self.onClose = onClose
        self.onPin = onPin
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = (isSelected ? palette.tabSelectedFill : palette.tabIdleFill).cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = isSelected ? 1 : 0
        layer?.borderColor = isSelected
            ? palette.tabSelectedAccent.withAlphaComponent(0.45).cgColor
            : NSColor.clear.cgColor
        layer?.masksToBounds = true

        // 选中标签：底部一条强调色横条，作为最明确的高亮标识
        if isSelected {
            accentBar.wantsLayer = true
            accentBar.layer?.backgroundColor = palette.tabSelectedAccent.cgColor
            accentBar.translatesAutoresizingMaskIntoConstraints = false
            addSubview(accentBar)
            NSLayoutConstraint.activate([
                accentBar.leadingAnchor.constraint(equalTo: leadingAnchor),
                accentBar.trailingAnchor.constraint(equalTo: trailingAnchor),
                accentBar.bottomAnchor.constraint(equalTo: bottomAnchor),
                accentBar.heightAnchor.constraint(equalToConstant: 2.5)
            ])
        }

        iconView.image = item.icon
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        label.stringValue = item.title
        label.font = isSelected ? boldFont : baseFont
        label.textColor = isSelected ? palette.tabSelectedText : palette.tabText
        label.lineBreakMode = .byTruncatingTail
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        configureIconButton(
            pinButton,
            symbol: item.isPinned ? "pin.fill" : "pin",
            fallback: "⚲",
            tip: item.isPinned ? "取消置顶" : "置顶标签",
            tint: item.isPinned ? palette.pinActiveTint : palette.pinIdleTint,
            action: #selector(pinTapped),
            pointSize: 8.5
        )
        configureIconButton(
            closeButton,
            symbol: "xmark",
            fallback: "×",
            tip: "关闭标签",
            tint: palette.closeTint,
            action: #selector(closeTapped)
        )

        // 未保存标记：标题后的紫色小圆点，位于置顶按钮之前
        let pinLeading: NSLayoutConstraint
        if isDirty {
            dirtyDot.wantsLayer = true
            dirtyDot.layer?.backgroundColor = NSColor(calibratedRed: 0.204, green: 0.780, blue: 0.349, alpha: 1).cgColor
            dirtyDot.layer?.cornerRadius = 3.5
            dirtyDot.translatesAutoresizingMaskIntoConstraints = false
            addSubview(dirtyDot)
            NSLayoutConstraint.activate([
                dirtyDot.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4),
                dirtyDot.centerYAnchor.constraint(equalTo: centerYAnchor),
                dirtyDot.widthAnchor.constraint(equalToConstant: 7),
                dirtyDot.heightAnchor.constraint(equalToConstant: 7)
            ])
            pinLeading = pinButton.leadingAnchor.constraint(equalTo: dirtyDot.trailingAnchor, constant: 5)
        } else {
            pinLeading = pinButton.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4)
        }

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),

            pinLeading,
            pinButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinButton.widthAnchor.constraint(equalToConstant: 13),
            pinButton.heightAnchor.constraint(equalToConstant: 13),

            closeButton.leadingAnchor.constraint(equalTo: pinButton.trailingAnchor, constant: 2),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18)
        ])

        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func configureIconButton(
        _ button: NPHandCursorButton,
        symbol: String,
        fallback: String,
        tip: String,
        tint: NSColor,
        action: Selector,
        pointSize: CGFloat = 11
    ) {
        button.isBordered = false
        button.bezelStyle = .inline
        button.imagePosition = .imageOnly
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) {
            let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            button.image = image.withSymbolConfiguration(config) ?? image
        } else {
            button.title = fallback
            button.font = .systemFont(ofSize: 12)
        }
        if #available(macOS 11.0, *) {
            button.contentTintColor = tint
        }
        button.hoverCornerRadius = 4
        button.target = self
        button.action = action
        button.npTooltip = tip
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
    }

    override func layout() {
        super.layout()
        // 圆角固定 6pt，不再随高度做成胶囊形
        layer?.cornerRadius = 6
    }

    /// 只有图钉与关闭按钮单独响应点击，标题、图标等其余区域都算点击标签本身，
    /// 否则点标题文字会被 NSTextField 吞掉、无法切换标签。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        let local = convert(point, from: superview)
        for button in [pinButton, closeButton] where button.frame.contains(local) {
            return button
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onSelect()
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let onContextMenu else {
            super.rightMouseDown(with: event)
            return
        }
        onContextMenu(event)
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        applyBackground()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        applyBackground()
    }

    // 整个标签可点击，悬停显示小手；内部按钮的光标矩形会覆盖在此之上
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    private func applyBackground() {
        let color: NSColor
        if isSelected {
            color = palette.tabSelectedFill
        } else {
            color = hovered ? palette.tabHoverFill : palette.tabIdleFill
        }
        layer?.backgroundColor = color.cgColor
    }

    @objc private func closeTapped() {
        onClose()
    }

    @objc private func pinTapped() {
        onPin()
    }
}
