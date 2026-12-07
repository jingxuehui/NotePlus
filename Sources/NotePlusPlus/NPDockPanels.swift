import AppKit
import NotePlusCore

/// 右侧停靠面板种类。数组顺序即打开顺序，也决定从上到下的堆叠顺序。
enum NPDockPanelKind: String, CaseIterable {
    case documentList = "list"
    case outline = "outline"

    var title: String {
        switch self {
        case .documentList: return "文档列表"
        case .outline: return "文档地图"
        }
    }
}

struct NPDockDocumentItem {
    let name: String
    let ext: String
    let icon: NSImage?
    let isDirty: Bool
}

struct NPDockOutlineItem {
    let title: String
    let line: Int
}

// MARK: - 表头通用部件

/// 表头文字标签：不依赖 NSTextField 的绘制规则，按文字实际高度精确垂直居中
final class NPDockHeaderLabel: NSView {
    var title = "" { didSet { needsDisplay = true } }
    var textColor: NSColor = .labelColor { didSet { needsDisplay = true } }
    var font: NSFont = NPUI.font(11) { didSet { needsDisplay = true } }
    var alignment: NSTextAlignment = .left { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = alignment
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: textColor, .paragraphStyle: style
        ]
        let size = (title as NSString).size(withAttributes: attributes)
        let textRect = NSRect(x: 0, y: (bounds.height - size.height) / 2,
                              width: bounds.width, height: size.height)
        (title as NSString).draw(in: textRect, withAttributes: attributes)
    }
}

// MARK: - 单个面板外壳

/// 平面面板：标题栏（标题 + 折叠 / 最大化 / 关闭）+ 内容区，无边框无圆角。
/// 所有配色取当前主题调色板，亮色 / 暗色都可读。
final class NPDockPanelView: NSView {
    static let headerHeight: CGFloat = 26

    /// 停靠面板标题栏 / 文档列表表头的淡色底：强调色叠 10% 透明度，
    /// 跟随配色主题，与工具栏灰、内容区白底都区分开
    static var headerTintColor: NSColor {
        NPTheme.palette.menuHoverFill.withAlphaComponent(0.10)
    }

    let kind: NPDockPanelKind
    var onClose: ((NPDockPanelKind) -> Void)?
    var onCollapse: ((NPDockPanelKind) -> Void)?
    var onMaximize: ((NPDockPanelKind) -> Void)?

    var isCollapsed = false { didSet { needsLayout = true } }
    var isMaximized = false { didSet { applyTheme() } }

    private let header = NSView()
    private let titleLabel = NPDockHeaderLabel()
    private let collapseButton: NPHandCursorButton
    private let maximizeButton: NPHandCursorButton
    private let closeButton: NPHandCursorButton
    private let body: NSView

    init(kind: NPDockPanelKind, body: NSView) {
        self.kind = kind
        self.body = body
        self.collapseButton = NPDockPanelView.makeButton("minus", fallback: "–", tip: "折叠/展开", action: #selector(NPDockPanelView.collapseTapped))
        self.maximizeButton = NPDockPanelView.makeButton("square", fallback: "□", tip: "最大化/还原", action: #selector(NPDockPanelView.maximizeTapped))
        self.closeButton = NPDockPanelView.makeButton("xmark", fallback: "✕", tip: "关闭面板", action: #selector(NPDockPanelView.closeTapped))
        super.init(frame: .zero)
        wantsLayer = true

        titleLabel.title = kind.title
        titleLabel.font = NPUI.font(11.5, .semibold)
        header.wantsLayer = true
        header.addSubview(titleLabel)
        for button in [collapseButton, maximizeButton, closeButton] {
            button.target = self
            header.addSubview(button)
        }
        addSubview(header)
        addSubview(body)
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private static func makeButton(_ symbol: String, fallback: String, tip: String, action: Selector) -> NPHandCursorButton {
        let button = NPHandCursorButton(title: "", target: nil, action: action)
        button.isBordered = false
        button.bezelStyle = .inline
        button.imagePosition = .imageOnly
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) {
            let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .medium)
            button.image = image.withSymbolConfiguration(config) ?? image
        } else {
            button.title = fallback
            button.font = NPUI.font(11)
        }
        button.npTooltip = tip
        button.hoverCornerRadius = 4
        return button
    }

    func applyTheme() {
        let palette = NPTheme.palette
        layer?.backgroundColor = palette.cardBackground.cgColor
        // 标题栏用强调色淡底，与工具栏和下方内容区都区分开
        header.layer?.backgroundColor = Self.headerTintColor.cgColor
        titleLabel.textColor = isMaximized ? palette.tabSelectedAccent : palette.menuText
        for button in [collapseButton, maximizeButton, closeButton] {
            button.contentTintColor = palette.iconButtonTint
        }
    }

    @objc private func collapseTapped() { onCollapse?(kind) }
    @objc private func maximizeTapped() { onMaximize?(kind) }
    @objc private func closeTapped() { onClose?(kind) }

    /// 顶部 1pt 分隔线：与上方工具栏（首个面板）或上一个面板分隔
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NPTheme.palette.cardStroke.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    override func layout() {
        super.layout()
        let h = NPDockPanelView.headerHeight
        header.frame = NSRect(x: 0, y: bounds.height - h, width: bounds.width, height: h)

        let size: CGFloat = 16
        var right = bounds.width - 6
        for button in [closeButton, maximizeButton, collapseButton] {
            button.frame = NSRect(x: right - size, y: (h - size) / 2, width: size, height: size)
            right -= size + 2
        }
        titleLabel.frame = NSRect(x: 8, y: 0, width: max(right - 12, 40), height: h)

        body.isHidden = isCollapsed
        body.frame = NSRect(x: 0, y: 0, width: bounds.width,
                            height: max(bounds.height - h, 0))
    }
}

// MARK: - 文档列表

/// 扩展名列起点（从面板左缘算起的固定位置，表头与行内容共用）。
/// 列按「名称 | 扩展名」从左往右固定排布，窗口变窄时右侧被裁掉，
/// 不做右对齐式的贴边浮动，避免拖动宽度时列位来回跳。
private let npDockExtColumnX: CGFloat = 160
/// 两列文字距各自分栏起点的留白
private let npDockColumnInset: CGFloat = 8
/// 名称列起点（表头与行内容共用，从面板左缘算起）
private let npDockNameColumnX: CGFloat = 22

/// 一行文档：图标 + 名称（左）、扩展名（右列起点，靠左对齐）。
/// 用「单列 + 单元格内分栏」实现：NSTableView 默认会自动拉伸最后一列并可能预留滚动条，
/// 若按 column.width 或右对齐排布，扩展名会被挤出可视区裁掉。分栏坐标由外层传入，
/// 保证表头与每一行严格对齐。
final class NPDockDocumentCellView: NSTableCellView {
    /// 扩展名列起点（与表头共用同一个值）
    var extColumnX: CGFloat = 0 { didSet { needsLayout = true } }

    private let iconView = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private let extField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        nameField.font = NPUI.font(11)
        nameField.lineBreakMode = .byTruncatingTail
        extField.font = NPUI.font(11)
        extField.alignment = .left
        extField.lineBreakMode = .byTruncatingTail
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)
        addSubview(nameField)
        addSubview(extField)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func configure(_ item: NPDockDocumentItem) {
        iconView.image = item.icon
        nameField.stringValue = item.name + (item.isDirty ? " *" : "")
        extField.stringValue = item.ext
        let textColor = NPTheme.palette.tabText
        nameField.textColor = textColor
        extField.textColor = textColor
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let textX = extColumnX + npDockColumnInset
        // 面板太窄放不下扩展名列时整列隐藏，避免文字画到可视区外
        let extFits = extColumnX + 40 <= bounds.width
        extField.isHidden = !extFits
        extField.frame = NSRect(x: textX, y: 3,
                                width: max(bounds.width - textX - 12, 20), height: 16)
        iconView.frame = NSRect(x: 8, y: 3, width: 16, height: 16)
        // 名称文字与表头左对齐；列放不下时名称占满整行
        let nameWidth = extFits
            ? max(extColumnX - npDockNameColumnX - 6, 20)
            : max(bounds.width - npDockNameColumnX - 8, 20)
        nameField.frame = NSRect(x: npDockNameColumnX, y: 3, width: nameWidth, height: 16)
    }
}

/// 列出所有打开的标签（名称 / 扩展名），点击行切换标签。
final class NPDocumentListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var items: [NPDockDocumentItem] = [] { didSet { tableView.reloadData() } }
    var selectedIndex: Int = -1 {
        didSet {
            guard selectedIndex != oldValue else { return }
            isSyncingSelection = true
            if selectedIndex >= 0, selectedIndex < items.count {
                tableView.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
            isSyncingSelection = false
        }
    }
    var onSelect: ((Int) -> Void)?

    private let header = NSView()
    private let nameLabel = NPDockHeaderLabel()
    private let extLabel = NPDockHeaderLabel()
    /// 表头里「名称 | 扩展名」之间的竖分隔线
    private let columnDivider = NSView()
    private let separator = NSView()
    private let scroll = NSScrollView()
    private let tableView = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("npDockDocuments"))
    private var isSyncingSelection = false
    /// 扩展名列起点，表头与每一行共用
    private var extColumnX: CGFloat = 0
    /// 单元格相对表格左缘的内缩（AppKit 按表格样式自动加），表头据此校正
    private var rowInset: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        header.wantsLayer = true
        header.layer?.masksToBounds = true
        nameLabel.title = "名称"
        nameLabel.font = NPUI.font(13, .semibold)
        extLabel.title = "扩展名"
        extLabel.font = NPUI.font(13, .semibold)
        extLabel.alignment = .left
        header.addSubview(nameLabel)
        header.addSubview(extLabel)
        columnDivider.wantsLayer = true
        header.addSubview(columnDivider)
        addSubview(header)

        separator.wantsLayer = true
        addSubview(separator)

        column.title = "名称"
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 22
        // plain 样式不加内缩：automatic/sourceList 会把单元格整体右移 16pt，
        // 导致行内容和右侧表头对不齐
        tableView.style = .fullWidth
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.target = self
        tableView.action = #selector(rowClicked)
        scroll.documentView = tableView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        addSubview(scroll)
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func applyTheme() {
        let palette = NPTheme.palette
        // 名称/扩展名表头：mutedText 叠透明度压出明显灰底，比文件行深、与标题栏的强调色淡底区分
        header.layer?.backgroundColor = palette.mutedText
            .withAlphaComponent(palette.isDark ? 0.20 : 0.14).cgColor
        nameLabel.textColor = palette.mutedText
        extLabel.textColor = palette.mutedText
        columnDivider.layer?.backgroundColor = palette.cardStroke.cgColor
        separator.layer?.backgroundColor = palette.cardStroke.cgColor
        tableView.backgroundColor = .clear
        scroll.backgroundColor = .clear
    }

    /// 主题切换后刷新行文字色
    func reloadRows() { tableView.reloadData() }

    override func layout() {
        super.layout()
        let headerH: CGFloat = 22
        let separatorH: CGFloat = 1
        header.frame = NSRect(x: 0, y: bounds.height - headerH, width: bounds.width, height: headerH)
        // 列从左往右固定排布：名称列定宽，扩展名列从固定位置开始，
        // 窗口变窄时右侧内容被裁切，列位不做浮动
        extColumnX = npDockExtColumnX
        // NSTableView 会给单元格加一点左内缩（随样式而定），表头按实际单元格偏移校正，
        // 否则表头会系统性地比行内容偏左几个点
        if let first = tableView.view(atColumn: 0, row: 0, makeIfNecessary: false) {
            rowInset = first.frame.minX
        }
        // 自定义标签按文字实际高度精确垂直居中；名称列起点与行内容共用
        nameLabel.frame = NSRect(x: npDockNameColumnX + rowInset, y: 0,
                                 width: max(extColumnX - npDockNameColumnX - 14, 40), height: headerH)
        extLabel.frame = NSRect(x: extColumnX + npDockColumnInset + rowInset, y: 0,
                                width: max(bounds.width - extColumnX - npDockColumnInset, 40), height: headerH)
        // 列间竖分隔线（表头内），与参考样式一致；面板太窄放不下时整列隐藏
        let extColumnFits = extColumnX + rowInset + 40 <= bounds.width
        columnDivider.isHidden = !extColumnFits
        extLabel.isHidden = !extColumnFits
        columnDivider.frame = NSRect(x: extColumnX + rowInset - 4, y: (headerH - 12) / 2,
                                     width: 1, height: 12)
        separator.frame = NSRect(x: 0, y: bounds.height - headerH - separatorH,
                                 width: bounds.width, height: separatorH)
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width,
                              height: max(bounds.height - headerH - separatorH, 0))
        column.width = max(bounds.width, 40)
        // 表格自身宽度也要跟着面板走：NSTableView 会按内容自行撑宽，
        // 面板拖窄后表格比可视区宽，行内容就会被裁切/错位
        if abs(tableView.frame.width - bounds.width) > 0.5 {
            tableView.setFrameSize(NSSize(width: bounds.width, height: tableView.frame.height))
        }
        // 拖动左缘分隔线 / 缩放窗口后，表头已按新宽度重排，
        // 已有行的分栏坐标必须同步刷新，否则表头与行内容各自停在原位而错位
        syncColumnsToRows()
    }

    /// 把当前分栏坐标推给所有已存在的行视图
    private func syncColumnsToRows() {
        let rows = tableView.numberOfRows
        guard rows > 0 else { return }
        for row in 0..<rows {
            guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false)
                    as? NPDockDocumentCellView else { continue }
            if cell.extColumnX != extColumnX { cell.extColumnX = extColumnX }
        }
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        if row >= 0 { onSelect?(row) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row) else { return nil }
        let cell = NPDockDocumentCellView(frame: NSRect(x: 0, y: 0, width: tableView.frame.width, height: 22))
        cell.extColumnX = extColumnX
        cell.configure(items[row])
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        DockDocumentTableRowView()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        let row = tableView.selectedRow
        if row >= 0 { onSelect?(row) }
    }
}

/// 文档列表的行视图：选中高亮用主题强调色（不用系统的蓝色），样式与资源管理器一致
private final class DockDocumentTableRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set { }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let palette = NPTheme.palette
        let rect = bounds.insetBy(dx: 6, dy: 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        palette.tabSelectedFill.setFill()
        path.fill()
        // 加一圈强调色描边，暗色主题下选中态才够明显
        palette.tabSelectedAccent.withAlphaComponent(palette.isDark ? 0.55 : 0.35).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

// MARK: - 文档地图

/// 结构列表的一行：文字宽度按单元格自身 bounds 计算，避免列被自动拉伸后溢出裁切。
final class NPDockOutlineCellView: NSTableCellView {
    private let field = NSTextField(labelWithString: "")

    var title: String = "" {
        didSet {
            field.stringValue = title
            field.textColor = NPTheme.palette.tabText
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        field.font = NPUI.font(11)
        field.lineBreakMode = .byTruncatingTail
        field.textColor = NPTheme.palette.tabText
        addSubview(field)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 8, y: 2, width: max(bounds.width - 14, 20), height: 17)
    }
}

/// 顶部缩略条 + 当前文档的符号/结构列表，点击条目跳到对应行。
final class NPDocumentOutlineView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var items: [NPDockOutlineItem] = [] { didSet { tableView.reloadData(); emptyLabel.isHidden = !items.isEmpty } }
    var onSelect: ((Int) -> Void)?

    private let minimap = NPDockMinimapView()
    private let scroll = NSScrollView()
    private let tableView = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("npDockOutline"))
    private let emptyLabel = NSTextField(labelWithString: "（无结构信息）")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        column.title = "结构"
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 21
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.target = self
        tableView.action = #selector(rowClicked)
        scroll.documentView = tableView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        emptyLabel.alignment = .center
        emptyLabel.font = NPUI.font(11)
        addSubview(minimap)
        addSubview(scroll)
        addSubview(emptyLabel)
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func applyTheme() {
        emptyLabel.textColor = NPTheme.palette.mutedText
        tableView.backgroundColor = .clear
        minimap.needsDisplay = true
    }

    /// 主题切换后刷新行文字色
    func reloadRows() { tableView.reloadData() }

    /// 用当前文本刷新结构条目与缩略条；大文件由调用方跳过以免逐行扫描卡顿。
    func update(text: String, language: Language) {
        items = DocumentMap.entries(in: text, language: language).map {
            NPDockOutlineItem(title: $0.title, line: $0.line)
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        minimap.lengths = lines.prefix(80).map { $0.count }
        minimap.needsDisplay = true
    }

    override func layout() {
        super.layout()
        let minimapH: CGFloat = 30
        minimap.frame = NSRect(x: 0, y: bounds.height - minimapH, width: bounds.width, height: minimapH)
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height - minimapH, 0))
        let listHeight = max(bounds.height - minimapH, 0)
        emptyLabel.frame = NSRect(x: 0, y: max(listHeight - 20, 0) / 2,
                                  width: bounds.width, height: 20)
        column.width = max(bounds.width, 40)
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard items.indices.contains(row) else { return }
        onSelect?(items[row].line)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row) else { return nil }
        let cell = NPDockOutlineCellView(frame: NSRect(x: 0, y: 0, width: tableView.frame.width, height: 21))
        cell.title = items[row].title
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard items.indices.contains(row) else { return }
        onSelect?(items[row].line)
    }
}

/// 结构图顶部的迷你缩略条：按前若干行的长度画细线。
final class NPDockMinimapView: NSView {
    var lengths: [Int] = []

    override func draw(_ dirtyRect: NSRect) {
        let color = NPTheme.palette.mutedText.withAlphaComponent(0.55)
        color.setFill()
        let maxLength = max(lengths.max() ?? 1, 1)
        let rowHeight: CGFloat = 2.4
        let usableWidth = bounds.width - 12
        for (index, length) in lengths.enumerated() {
            let y = bounds.height - CGFloat(index + 1) * rowHeight
            if y < 0 { break }
            let width = min(max(CGFloat(length) / CGFloat(maxLength) * usableWidth, 2), usableWidth)
            NSBezierPath(rect: NSRect(x: 6, y: y, width: width, height: 1)).fill()
        }
    }
}

// MARK: - 停靠容器

/// 管理两个面板的上下堆叠：order 顺序即打开顺序，先打开的在上。
/// 支持折叠（只剩标题栏）与最大化（独占整个停靠区）。
/// 左缘画一条 1pt 实线分隔编辑区，并把它做成拖拽热区用于调整停靠区宽度。
final class NPDockContainerView: NSView {
    let documentListView = NPDocumentListView()
    let outlineView = NPDocumentOutlineView()

    var onClose: ((NPDockPanelKind) -> Void)?
    var onCollapse: ((NPDockPanelKind) -> Void)?
    var onMaximize: ((NPDockPanelKind) -> Void)?
    /// 拖拽中回调（传入期望宽度，控制器负责夹到合法区间）
    var onResize: ((CGFloat) -> Void)?
    /// 拖拽结束回调（用于把宽度写入会话）
    var onResizeEnd: (() -> Void)?
    /// 拖拽起始时的停靠区宽度（转发给左缘拖拽条）
    var currentWidth: CGFloat = 250 {
        didSet { edgeResizer.currentWidth = currentWidth }
    }

    private var order: [NPDockPanelKind] = []
    private var collapsed: Set<NPDockPanelKind> = []
    private var maximized: NPDockPanelKind?
    private var panelViews: [NPDockPanelKind: NPDockPanelView] = [:]
    /// 面板之间不留空隙，靠标题栏区分
    private let gap: CGFloat = 0
    /// 左缘分隔实线宽 1pt，拖拽热区做得更宽以便命中
    private let dividerHitWidth: CGFloat = 4
    /// 左缘拖拽条：复用侧栏拖拽条，方向取反（停靠区在右侧，向左拖 = 变宽）
    private let edgeResizer = NPSidebarResizer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        edgeResizer.deltaSign = -1
        edgeResizer.currentWidth = currentWidth
        edgeResizer.onResize = { [weak self] width in self?.onResize?(width) }
        edgeResizer.onResizeEnd = { [weak self] in self?.onResizeEnd?() }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func themeChanged() {
        applyTheme()
        needsDisplay = true
    }

    // MARK: 左缘分隔线

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NPTheme.palette.cardStroke.setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
    }

    func configure(order: [NPDockPanelKind], collapsed: Set<NPDockPanelKind>, maximized: NPDockPanelKind?) {
        let changed = order != self.order || collapsed != self.collapsed || maximized != self.maximized
        self.order = order
        self.collapsed = collapsed
        self.maximized = maximized
        if changed { rebuild() } else { needsLayout = true }
    }

    func applyTheme() {
        for panel in panelViews.values { panel.applyTheme() }
        documentListView.applyTheme()
        outlineView.applyTheme()
        documentListView.reloadRows()
        outlineView.reloadRows()
    }

    private func body(for kind: NPDockPanelKind) -> NSView {
        kind == .documentList ? documentListView : outlineView
    }

    private func rebuild() {
        for view in subviews { view.removeFromSuperview() }
        for kind in order {
            let panel: NPDockPanelView
            if let existing = panelViews[kind] {
                panel = existing
                if panel.superview !== self { addSubview(panel) }
            } else {
                panel = NPDockPanelView(kind: kind, body: body(for: kind))
                panel.onClose = { [weak self] in self?.onClose?($0) }
                panel.onCollapse = { [weak self] in self?.onCollapse?($0) }
                panel.onMaximize = { [weak self] in self?.onMaximize?($0) }
                panelViews[kind] = panel
                addSubview(panel)
            }
            panel.isCollapsed = collapsed.contains(kind)
            panel.isMaximized = maximized == kind
        }
        for (kind, panel) in panelViews where !order.contains(kind) {
            panel.removeFromSuperview()
        }
        // 拖拽条必须放在最上层，否则面板会先吃掉左缘的点击
        addSubview(edgeResizer)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        edgeResizer.frame = NSRect(x: 0, y: 0, width: dividerHitWidth, height: bounds.height)
        let visible = order.filter { maximized == nil || $0 == maximized }
        for (kind, panel) in panelViews {
            panel.isHidden = !visible.contains(kind)
        }
        guard !visible.isEmpty else { return }

        let headerH = NPDockPanelView.headerHeight
        let collapsedCount = visible.filter { collapsed.contains($0) }.count
        let normalCount = visible.count - collapsedCount
        let available = max(bounds.height - gap * CGFloat(max(visible.count - 1, 0)), 0)
        let normalHeight: CGFloat = normalCount > 0
            ? max((available - CGFloat(collapsedCount) * headerH) / CGFloat(normalCount), headerH)
            : headerH

        var y = bounds.height
        for kind in visible {
            guard let panel = panelViews[kind] else { continue }
            let height = collapsed.contains(kind) ? headerH : normalHeight
            y -= height
            // 面板让出左侧 1pt 分隔实线的位置
            panel.frame = NSRect(x: 1, y: y, width: max(bounds.width - 1, 0), height: height)
            y -= gap
        }
    }
}
