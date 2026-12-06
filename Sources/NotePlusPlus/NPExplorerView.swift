import AppKit

/// 侧边栏资源管理器：展示已打开文件夹的目录树，点击文件在编辑器中打开。
///
/// 结构（自上而下）：
/// - 头部：标题「资源管理器」+ 搜索 / 刷新 / 关闭按钮
/// - 路径行（打开文件夹后）：文件夹数量 / 名称 + 「显示隐藏文件」开关
/// - 内容：目录树（NSOutlineView，懒加载子目录）；可同时打开多个文件夹，
///   每个根文件夹用不同颜色的色条与图标区分；未打开文件夹时显示空状态引导
final class NPExplorerView: NSView {
    // MARK: - 回调

    /// 请求选择文件夹（空状态按钮 / 头部按钮）
    var onRequestOpenFolder: (() -> Void)?
    /// 打开某个文件
    var onOpenFile: ((URL) -> Void)?
    /// 关闭资源管理器
    var onClose: (() -> Void)?

    // MARK: - 状态

    /// 已打开的根文件夹（可多个，每个用不同颜色区分）
    private var roots: [ExplorerNode] = []
    /// 打开/移除文件夹后回调（用于持久化会话）
    var onFoldersChanged: (() -> Void)?
    /// 显示隐藏文件
    private var showsHiddenFiles = false {
        didSet {
            guard showsHiddenFiles != oldValue else { return }
            updateHiddenButton()
            reloadTree()
        }
    }

    // MARK: - 子视图

    private let header = NSView()
    /// 标题行下方的分隔线
    private let headerLine = NSView()
    private let titleLabel = NSTextField(labelWithString: "资源管理器")
    /// 头部图标按钮，从左到右：搜索、打开文件夹、刷新、显示隐藏文件、关闭文件夹
    private let searchButton = NPHandCursorButton(title: "", target: nil, action: nil)
    private let openFolderHeaderButton = NPHandCursorButton(title: "", target: nil, action: nil)
    private let refreshButton = NPHandCursorButton(title: "", target: nil, action: nil)
    private let hiddenButton = NPHandCursorButton(title: "", target: nil, action: nil)
    private let closeButton = NPHandCursorButton(title: "", target: nil, action: nil)

    private let searchRow = NSView()
    /// 搜索框：自绘圆角底 + 放大镜图标 + 输入框 + 清除按钮（原生 NSSearchField 外观与自定义配色不搭）
    private let searchBox = NSView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    /// 搜索框内清除按钮左侧的竖分隔线
    private let searchDivider = NSView()
    private let searchClearButton = NPHandCursorButton(title: "", target: nil, action: nil)

    private let scrollView = NSScrollView()
    private let outlineView = NSOutlineView()

    private let emptyState = NSView()
    private let emptyIcon = NSImageView()
    private let emptyTitle = NSTextField(labelWithString: "打开一个文件夹")
    private let emptyDetail = NSTextField(labelWithString: "在侧边栏浏览并快速打开文件")
    private let openFolderButton = NPHoverTextButton(title: "打开文件夹", isPrimary: true)

    private var rootNodes: [ExplorerNode] = []
    private var isSearching = false
    private var isSearchVisible = false
    /// 由外部（打开文件 / 切标签）同步选中行时置位，避免选中事件反过来再触发打开
    private var isSyncingSelection = false

    // MARK: - 初始化

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        buildSubviews()
        applyTheme()
        NotificationCenter.default.addObserver(
            self, selector: #selector(themeChanged),
            name: NPTheme.didChange, object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func layout() {
        super.layout()
        relayout()
    }

    // MARK: - 对外接口

    /// 当前已打开文件夹的路径（按打开顺序）
    var folderPaths: [String] { roots.map { $0.url.path } }

    /// 追加一个根文件夹（已打开或属于已打开目录的子目录则忽略）
    func addFolder(_ url: URL) {
        let target = url.standardizedFileURL
        guard !roots.contains(where: { $0.url.standardizedFileURL.path == target.path }) else { return }
        let node = ExplorerNode(url: target, isDirectory: true, isRoot: true,
                                tintIndex: nextTintIndex())
        roots.append(node)
        reloadTree()
        // 新打开的文件夹默认收起；只选中它，让用户知道加在了哪
        if !isSearching { setSelectedNode(node) }
        needsLayout = true
        relayout()
        onFoldersChanged?()
    }

    /// 移除一个根文件夹
    func removeFolder(_ node: ExplorerNode) {
        guard node.isRoot, let index = roots.firstIndex(of: node) else { return }
        roots.remove(at: index)
        // 后面的根重新分配颜色，保持颜色与位置稳定对应
        rebuildRootColors()
        reloadTree()
        needsLayout = true
        relayout()
        onFoldersChanged?()
    }

    /// 取下一个可用颜色：优先用未被占用的色号
    private func nextTintIndex() -> Int {
        let used = Set(roots.compactMap { $0.tintIndex })
        var index = 0
        while used.contains(index), index < 64 { index += 1 }
        return index
    }

    /// 移除后按顺序重排色号（让「第几个文件夹 → 第几种颜色」保持稳定）
    private func rebuildRootColors() {
        roots = roots.enumerated().map { index, node in
            ExplorerNode(url: node.url, isDirectory: true, isRoot: true, tintIndex: index)
        }
    }

    /// 在树中展开并选中某个文件（打开文件 / 切换标签时调用）
    func revealFile(_ url: URL) {
        guard !isSearchVisible else { return }
        let target = url.standardizedFileURL
        guard let root = roots.first(where: {
            let rootPath = $0.url.standardizedFileURL.path
            return target.path == rootPath || target.path.hasPrefix(rootPath + "/")
        }) else {
            setSelectedNode(nil)
            return
        }
        var node = root
        outlineView.expandItem(node)
        let rootPath = root.url.standardizedFileURL.path
        for name in target.path.dropFirst(rootPath.count).split(separator: "/") {
            guard let next = node.children(includeHidden: showsHiddenFiles)
                .first(where: { $0.name == String(name) }) else {
                setSelectedNode(nil)
                return
            }
            node = next
            if next.isDirectory { outlineView.expandItem(next) }
        }
        setSelectedNode(node)
    }

    /// 选中并滚动到某一行（不触发打开文件）
    private func setSelectedNode(_ node: ExplorerNode?) {
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        guard let node else {
            outlineView.deselectAll(nil)
            return
        }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else {
            outlineView.deselectAll(nil)
            return
        }
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
    }

    /// 刷新目录树（保留展开状态尽量简单：整体重载）
    func refresh() {
        reloadTree()
    }

    // MARK: - 构建

    private func buildSubviews() {
        addSubview(header)
        header.wantsLayer = true
        titleLabel.font = NPUI.font(12.5, .semibold)
        header.addSubview(titleLabel)

        configureIconButton(searchButton, symbol: "magnifyingglass", tooltip: "搜索", action: #selector(toggleSearch))
        configureIconButton(openFolderHeaderButton, symbol: "folder.badge.plus", tooltip: "打开文件夹", action: #selector(openFolderHeaderClicked))
        configureIconButton(refreshButton, symbol: "arrow.clockwise", tooltip: "刷新", action: #selector(refreshClicked))
        configureIconButton(hiddenButton, symbol: "line.3.horizontal.decrease", tooltip: "显示隐藏文件", action: #selector(toggleHiddenClicked))
        configureIconButton(closeButton, symbol: "xmark", tooltip: "关闭全部文件夹", action: #selector(closeClicked))
        header.addSubview(searchButton)
        header.addSubview(openFolderHeaderButton)
        header.addSubview(refreshButton)
        header.addSubview(hiddenButton)
        header.addSubview(closeButton)

        addSubview(searchRow)
        searchRow.wantsLayer = true

        searchBox.wantsLayer = true
        searchBox.layer?.cornerRadius = 6
        searchBox.layer?.borderWidth = 1
        searchRow.addSubview(searchBox)

        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.imageScaling = .scaleProportionallyDown
        searchBox.addSubview(searchIcon)

        searchField.font = NPUI.font(12)
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.lineBreakMode = .byTruncatingTail
        searchField.delegate = self
        searchBox.addSubview(searchField)

        searchDivider.wantsLayer = true
        searchBox.addSubview(searchDivider)

        searchClearButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭搜索")
        searchClearButton.bezelStyle = .regularSquare
        searchClearButton.isBordered = false
        searchClearButton.imagePosition = .imageOnly
        searchClearButton.imageScaling = .scaleProportionallyDown
        searchClearButton.target = self
        searchClearButton.action = #selector(clearSearchClicked)
        searchClearButton.npTooltip = "清除并关闭搜索"
        searchClearButton.hoverCornerRadius = 5
        searchBox.addSubview(searchClearButton)

        // 分隔线放在搜索行之后加入，保证搜索展开时也压在搜索框下方不被遮住
        headerLine.wantsLayer = true
        addSubview(headerLine)

        outlineView.headerView = nil
        outlineView.rowHeight = 26
        outlineView.indentationPerLevel = 14
        // 自己画选中底色（圆角浅底），仍需 .regular 才会触发 drawSelection
        outlineView.selectionHighlightStyle = .regular
        outlineView.backgroundColor = .clear
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.allowsEmptySelection = true
        outlineView.floatsGroupRows = false
        outlineView.target = self
        outlineView.doubleAction = #selector(rowDoubleClicked)

        // 右键根文件夹：在访达中显示 / 从资源管理器移除
        let rootMenu = NSMenu()
        rootMenu.delegate = self
        let revealItem = NSMenuItem(title: "在访达中显示", action: #selector(revealRootInFinder), keyEquivalent: "")
        revealItem.target = self
        rootMenu.addItem(revealItem)
        let removeItem = NSMenuItem(title: "从资源管理器移除", action: #selector(removeRootClicked), keyEquivalent: "")
        removeItem.target = self
        rootMenu.addItem(removeItem)
        outlineView.menu = rootMenu
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        addSubview(scrollView)

        addSubview(emptyState)
        emptyIcon.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        emptyIcon.imageScaling = .scaleProportionallyUpOrDown
        emptyState.addSubview(emptyIcon)
        emptyTitle.font = NPUI.font(13)
        emptyTitle.alignment = .center
        emptyState.addSubview(emptyTitle)
        emptyDetail.font = NPUI.font(11.5)
        emptyDetail.alignment = .center
        emptyState.addSubview(emptyDetail)
        openFolderButton.onClick = { [weak self] in self?.onRequestOpenFolder?() }
        emptyState.addSubview(openFolderButton)
    }

    private func configureIconButton(_ button: NPHandCursorButton, symbol: String, tooltip: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.target = self
        button.action = action
        button.npTooltip = tooltip
        button.hoverCornerRadius = 5
    }

    // MARK: - 布局

    private func relayout() {
        let width = bounds.width
        let headerHeight: CGFloat = 36
        header.frame = NSRect(x: 0, y: bounds.height - headerHeight, width: width, height: headerHeight)

        // 右侧五个图标按钮（数组第一个排最右），所以视觉顺序是：搜索、打开文件夹、刷新、隐藏文件、关闭
        let iconButtons = [closeButton, hiddenButton, refreshButton, openFolderHeaderButton, searchButton]
        let buttonSize: CGFloat = 20
        let buttonGap: CGFloat = 6
        var buttonX = width - 8 - buttonSize
        for button in iconButtons {
            button.frame = NSRect(x: buttonX, y: (headerHeight - buttonSize) / 2, width: buttonSize, height: buttonSize)
            buttonX -= buttonSize + buttonGap
        }
        let titleWidth = max(buttonX - 16, 0)
        titleLabel.frame = NSRect(x: 10, y: (headerHeight - 16) / 2, width: titleWidth, height: 16)
        // 搜索展开时搜索框占用标题行；侧栏太窄放不下标题时也隐藏，避免出现省略号
        titleLabel.isHidden = isSearchVisible || titleWidth < 56
        for button in iconButtons { button.isHidden = isSearchVisible }

        headerLine.frame = NSRect(x: 0, y: header.frame.minY, width: width, height: 1)
        let contentTop = header.frame.minY
        let hasRoot = !roots.isEmpty

        // 搜索框：点放大镜后直接占据标题行位置（不额外占树的高度）
        searchRow.isHidden = !isSearchVisible
        if isSearchVisible {
            let searchHeight = headerHeight
            searchRow.frame = NSRect(x: 0, y: header.frame.minY, width: width, height: searchHeight)
            let boxWidth = max(width - 16, 40)
            let boxHeight: CGFloat = 26
            searchBox.frame = NSRect(x: 8, y: (searchHeight - boxHeight) / 2, width: boxWidth, height: boxHeight)
            searchIcon.frame = NSRect(x: 8, y: (boxHeight - 13) / 2, width: 13, height: 13)
            let clearSide: CGFloat = 20
            searchClearButton.frame = NSRect(x: boxWidth - clearSide - 3, y: (boxHeight - clearSide) / 2,
                                             width: clearSide, height: clearSide)
            let dividerX = searchClearButton.frame.minX - 7
            searchDivider.frame = NSRect(x: dividerX, y: 5, width: 1, height: boxHeight - 10)
            searchField.frame = NSRect(x: 27, y: (boxHeight - 17) / 2,
                                       width: max(dividerX - 27 - 6, 20), height: 17)
        }

        let contentRect = NSRect(x: 0, y: 0, width: width, height: max(contentTop, 0))
        scrollView.frame = contentRect
        emptyState.frame = contentRect
        scrollView.isHidden = !hasRoot
        emptyState.isHidden = hasRoot

        // 空状态居中排布
        let midX = contentRect.midX
        let centerY = contentRect.midY
        emptyIcon.frame = NSRect(x: midX - 22, y: centerY + 34, width: 44, height: 38)
        emptyTitle.frame = NSRect(x: 12, y: centerY + 4, width: width - 24, height: 18)
        emptyDetail.frame = NSRect(x: 12, y: centerY - 18, width: width - 24, height: 16)
        let buttonWidth: CGFloat = 112
        openFolderButton.frame = NSRect(x: midX - buttonWidth / 2, y: centerY - 62, width: buttonWidth, height: 30)
    }

    // MARK: - 主题

    @objc private func themeChanged() {
        applyTheme()
        outlineView.reloadData()
    }

    private func applyTheme() {
        let palette = NPTheme.palette
        layer?.backgroundColor = palette.menuBarBackground.cgColor
        header.layer?.backgroundColor = palette.menuBarBackground.cgColor
        headerLine.layer?.backgroundColor = palette.menuBarLine.cgColor
        searchRow.layer?.backgroundColor = palette.menuBarBackground.cgColor
        titleLabel.textColor = palette.menuText
        emptyIcon.contentTintColor = palette.mutedText
        emptyTitle.textColor = palette.menuText
        emptyDetail.textColor = palette.mutedText
        searchField.textColor = palette.fieldText
        searchField.placeholderAttributedString = NSAttributedString(
            string: "搜索文件…",
            attributes: [.foregroundColor: palette.mutedText, .font: NPUI.font(12)]
        )
        searchBox.layer?.backgroundColor = palette.fieldBackground.cgColor
        searchBox.layer?.borderColor = palette.fieldStroke.cgColor
        searchDivider.layer?.backgroundColor = palette.fieldStroke.cgColor
        searchIcon.contentTintColor = palette.mutedText
        searchClearButton.contentTintColor = palette.mutedText
        for button in [searchButton, openFolderHeaderButton, refreshButton, closeButton] {
            button.contentTintColor = palette.mutedText
        }
        updateHiddenButton()
        outlineView.reloadData()
    }

    /// 「显示隐藏文件」开关按钮：开启时用强调色高亮
    private func updateHiddenButton() {
        let palette = NPTheme.palette
        hiddenButton.wantsLayer = true
        hiddenButton.layer?.cornerRadius = 5
        hiddenButton.contentTintColor = showsHiddenFiles ? palette.tabSelectedAccent : palette.mutedText
        hiddenButton.layer?.backgroundColor = showsHiddenFiles
            ? palette.tabSelectedFill.cgColor
            : NSColor.clear.cgColor
    }

    // MARK: - 数据

    /// 当前搜索词：编辑中必须读字段编辑器，`stringValue` 在编辑态是旧值
    private var searchKeyword: String {
        let raw = searchField.currentEditor()?.string ?? searchField.stringValue
        return raw.trimmingCharacters(in: .whitespaces)
    }

    private func reloadTree() {
        guard !roots.isEmpty else {
            rootNodes = []
            outlineView.reloadData()
            relayout()
            return
        }
        let keyword = searchKeyword
        isSearching = !keyword.isEmpty
        if isSearching {
            // 搜索结果：在所有已打开文件夹里递归匹配文件名，最多 200 条
            var matches: [ExplorerNode] = []
            for root in roots {
                collectMatches(in: root.url, keyword: keyword.lowercased(), into: &matches, limit: 200)
            }
            rootNodes = matches.sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
        } else {
            rootNodes = roots
        }
        // 重载会丢掉展开状态：先记住原先展开的目录，重载后原样恢复（新文件夹保持收起）
        let expandedPaths = expandedDirectoryPaths()
        outlineView.reloadData()
        if isSearching {
            for node in rootNodes { outlineView.expandItem(node) }
        } else {
            restoreExpanded(expandedPaths)
        }
        relayout()
    }

    /// 当前处于展开状态的目录路径集合
    private func expandedDirectoryPaths() -> Set<String> {
        var paths: Set<String> = []
        for row in 0..<outlineView.numberOfRows {
            guard let node = outlineView.item(atRow: row) as? ExplorerNode,
                  node.isDirectory,
                  outlineView.isItemExpanded(node) else { continue }
            paths.insert(node.url.standardizedFileURL.path)
        }
        return paths
    }

    /// 重载后只恢复原先展开的目录
    private func restoreExpanded(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        func walk(_ node: ExplorerNode) {
            guard paths.contains(node.url.standardizedFileURL.path) else { return }
            outlineView.expandItem(node)
            for child in node.children(includeHidden: showsHiddenFiles) where child.isDirectory {
                walk(child)
            }
        }
        for root in roots { walk(root) }
    }

    private func collectMatches(in dir: URL, keyword: String, into result: inout [ExplorerNode], limit: Int) {
        guard result.count < limit else { return }
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                options: showsHiddenFiles ? [.skipsSubdirectoryDescendants] : [.skipsHiddenFiles, .skipsSubdirectoryDescendants])) ?? []
        for url in urls {
            guard result.count < limit else { return }
            let name = url.lastPathComponent
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if name.lowercased().contains(keyword) {
                result.append(ExplorerNode(url: url, isDirectory: isDir))
            }
            if isDir {
                collectMatches(in: url, keyword: keyword, into: &result, limit: limit)
            }
        }
    }

    // MARK: - 动作

    /// 双击：目录展开 / 收起，文件直接打开
    @objc private func rowDoubleClicked() {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? ExplorerNode else { return }
        if node.isDirectory {
            if outlineView.isItemExpanded(node) {
                outlineView.collapseItem(node)
            } else {
                outlineView.expandItem(node)
            }
        } else {
            onOpenFile?(node.url)
        }
    }

    @objc private func refreshClicked() { reloadTree() }

    /// 当前右键选中的根节点
    private func clickedRootNode() -> ExplorerNode? {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? ExplorerNode, node.isRoot else { return nil }
        return node
    }

    @objc private func revealRootInFinder() {
        guard let node = clickedRootNode() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    @objc private func removeRootClicked() {
        guard let node = clickedRootNode() else { return }
        confirmCloseFolder(node)
    }

    /// 关闭文件夹前弹确认（不影响已打开的文件标签）
    private func confirmCloseFolder(_ node: ExplorerNode) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定要关闭文件夹「\(node.name)」吗？"
        alert.informativeText = "只会从资源管理器中移除该文件夹，已打开的文件标签不受影响。"
        alert.addButton(withTitle: "关闭文件夹")
        alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true

        if let window {
            alert.beginSheetModal(for: window) { [weak self] response in
                guard response == .alertFirstButtonReturn else { return }
                self?.removeFolder(node)
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            removeFolder(node)
        }
    }

    /// 头部 ✕：关闭全部已打开文件夹（带确认），不关闭侧栏
    @objc private func closeClicked() {
        confirmCloseAllFolders()
    }

    /// 关闭全部文件夹前的确认
    private func confirmCloseAllFolders() {
        guard let first = roots.first else {
            NSSound.beep()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = roots.count == 1
            ? "确定要关闭文件夹「\(first.name)」吗？"
            : "确定要关闭全部 \(roots.count) 个文件夹吗？"
        alert.informativeText = "只会从资源管理器中移除文件夹，已打开的文件标签不受影响。"
        alert.addButton(withTitle: "关闭全部")
        alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true

        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.removeAllFolders()
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(alert.runModal())
        }
    }

    /// 移除所有根文件夹
    private func removeAllFolders() {
        guard !roots.isEmpty else { return }
        roots = []
        reloadTree()
        needsLayout = true
        relayout()
        onFoldersChanged?()
    }

    @objc private func openFolderHeaderClicked() { onRequestOpenFolder?() }

    @objc private func toggleHiddenClicked() { showsHiddenFiles.toggle() }

    /// 当前选中行所属的根节点（选中子项时向上找父级）
    private func selectedRootNode() -> ExplorerNode? {
        var item = outlineView.selectedRow >= 0 ? outlineView.item(atRow: outlineView.selectedRow) : nil
        var guardCount = 0
        while let node = item as? ExplorerNode, guardCount < 64 {
            guardCount += 1
            if node.isRoot { return node }
            item = outlineView.parent(forItem: node)
        }
        return nil
    }

    @objc private func toggleSearch() {
        isSearchVisible.toggle()
        if !isSearchVisible {
            // 收起：先结束字段编辑，否则字段编辑器里的残留文字不会被清掉，树也恢复不了
            window?.makeFirstResponder(outlineView)
            searchField.stringValue = ""
            needsLayout = true
            relayout()
            reloadTree()
        } else {
            // 先完成布局让搜索框可见，否则隐藏视图无法成为第一响应者（输入会落到编辑器）
            needsLayout = true
            relayout()
            window?.makeFirstResponder(searchField)
        }
    }

    /// 清除搜索：有内容时先清空，已空则收起搜索
    @objc private func clearSearchClicked() {
        if searchKeyword.isEmpty {
            if isSearchVisible { toggleSearch() }
            return
        }
        searchField.currentEditor()?.string = ""
        searchField.stringValue = ""
        reloadTree()
    }
}

// MARK: - 树节点

/// 多个根文件夹的标识色：按打开顺序取用，亮 / 暗主题下都能分辨
enum NPExplorerTint {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 0.36, green: 0.50, blue: 0.96, alpha: 1),
        NSColor(srgbRed: 0.62, green: 0.42, blue: 0.94, alpha: 1),
        NSColor(srgbRed: 0.91, green: 0.55, blue: 0.22, alpha: 1),
        NSColor(srgbRed: 0.24, green: 0.67, blue: 0.42, alpha: 1),
        NSColor(srgbRed: 0.86, green: 0.33, blue: 0.55, alpha: 1),
        NSColor(srgbRed: 0.20, green: 0.64, blue: 0.77, alpha: 1)
    ]

    static func color(at index: Int) -> NSColor {
        colors[((index % colors.count) + colors.count) % colors.count]
    }
}

/// 资源管理器节点：目录懒加载子项
final class ExplorerNode: NSObject {
    let url: URL
    let isDirectory: Bool
    /// 顶层根节点（一个已打开文件夹）
    let isRoot: Bool
    /// 根节点的标识色序号（子节点为 nil）
    let tintIndex: Int?
    private var cachedChildren: [ExplorerNode]?
    /// 缓存对应的「是否含隐藏文件」设置：开关切换后必须失效重读
    private var cachedIncludeHidden: Bool?

    init(url: URL, isDirectory: Bool, isRoot: Bool = false, tintIndex: Int? = nil) {
        self.url = url
        self.isDirectory = isDirectory
        self.isRoot = isRoot
        self.tintIndex = tintIndex
    }

    /// 根节点的标识色
    var tintColor: NSColor? {
        tintIndex.map { NPExplorerTint.color(at: $0) }
    }

    var name: String { url.lastPathComponent }

    func children(includeHidden: Bool) -> [ExplorerNode] {
        guard isDirectory else { return [] }
        if let cachedChildren, cachedIncludeHidden == includeHidden { return cachedChildren }
        let nodes = Self.children(of: url, includeHidden: includeHidden)
        cachedChildren = nodes
        cachedIncludeHidden = includeHidden
        return nodes
    }

    /// 读取目录下条目：目录在前、按名称排序
    static func children(of url: URL, includeHidden: Bool) -> [ExplorerNode] {
        let fm = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = includeHidden
            ? [.skipsSubdirectoryDescendants]
            : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        let urls = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: options)) ?? []
        let nodes = urls.compactMap { child -> ExplorerNode? in
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return ExplorerNode(url: child, isDirectory: isDir)
        }
        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

// MARK: - 目录树数据源 / 代理

extension NPExplorerView: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? ExplorerNode else { return rootNodes.count }
        return node.children(includeHidden: showsHiddenFiles).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? ExplorerNode else { return rootNodes[index] }
        return node.children(includeHidden: showsHiddenFiles)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? ExplorerNode)?.isDirectory ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? ExplorerNode else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("ExplorerRow")
        let row: ExplorerRowView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? ExplorerRowView {
            row = reused
        } else {
            row = ExplorerRowView()
            row.identifier = identifier
        }
        row.configure(with: node)
        return row
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let rowView = ExplorerTableRowView()
        if let node = item as? ExplorerNode {
            // 关闭按钮挂在行视图上（整行宽度），展开/收起时位置不会跟着缩进变化
            rowView.configureClose(isRoot: node.isRoot) { [weak self] in
                self?.confirmCloseFolder(node)
            }
        }
        return rowView
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        let row = outlineView.selectedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? ExplorerNode, !node.isDirectory else { return }
        onOpenFile?(node.url)
    }
}

extension NPExplorerView: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = outlineView.clickedRow
        let node = row >= 0 ? outlineView.item(atRow: row) as? ExplorerNode : nil
        guard node?.isRoot == true else {
            menu.items.forEach { $0.isEnabled = false }
            return
        }
        menu.items.forEach { $0.isEnabled = true }
    }
}

extension NPExplorerView: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        reloadTree()
    }

    /// Esc：清空并收起搜索
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        if isSearchVisible { toggleSearch() }
        return true
    }
}

// MARK: - 行视图

/// 资源管理器行：展开箭头由 NSOutlineView 自动绘制，这里画图标 + 名称 + 文件大小
private final class ExplorerRowView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    /// 根节点左侧的标识色条：不同文件夹用不同颜色区分
    private let accentBar = NSView()
    private var isRootRow = false

    init() {
        super.init(frame: .zero)
        accentBar.wantsLayer = true
        accentBar.layer?.cornerRadius = 1.5
        accentBar.isHidden = true
        addSubview(accentBar)
        addSubview(iconView)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        nameLabel.font = NPUI.font(12)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(nameLabel)
        sizeLabel.font = NPUI.font(10.5)
        sizeLabel.alignment = .right
        addSubview(sizeLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func configure(with node: ExplorerNode) {
        let palette = NPTheme.palette
        isRootRow = node.isRoot
        let tint = node.tintColor ?? palette.tabSelectedAccent
        if node.isRoot {
            accentBar.isHidden = false
            accentBar.layer?.backgroundColor = tint.cgColor
            iconView.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
            nameLabel.font = NPUI.font(12.5, .semibold)
            nameLabel.textColor = palette.menuText
        } else {
            accentBar.isHidden = true
            iconView.image = NSImage(systemSymbolName: node.isDirectory ? "folder" : "doc.text",
                                     accessibilityDescription: nil)
            nameLabel.font = NPUI.font(12)
            nameLabel.textColor = palette.menuText
        }
        iconView.contentTintColor = node.isDirectory ? tint : palette.mutedText
        nameLabel.stringValue = node.name
        if !node.isDirectory,
           let size = (try? node.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
            sizeLabel.stringValue = Self.formatSize(size)
            sizeLabel.isHidden = false
        } else {
            sizeLabel.stringValue = ""
            sizeLabel.isHidden = true
        }
        sizeLabel.textColor = palette.mutedText
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let iconX: CGFloat = isRootRow ? 8 : 2
        accentBar.frame = NSRect(x: 1, y: (height - 16) / 2, width: 3, height: 16)
        iconView.frame = NSRect(x: iconX, y: (height - 14) / 2, width: 14, height: 14)
        let nameX = iconX + 20
        let sizeWidth: CGFloat = sizeLabel.isHidden ? 0 : 52
        // 根文件夹行右侧给行视图上的关闭按钮留位
        let closeWidth: CGFloat = isRootRow ? 24 : 0
        nameLabel.frame = NSRect(x: nameX, y: (height - 16) / 2,
                                 width: max(bounds.width - nameX - sizeWidth - closeWidth - 6, 20), height: 16)
        sizeLabel.frame = NSRect(x: bounds.width - sizeWidth - 4, y: (height - 14) / 2, width: sizeWidth, height: 14)
    }

    private static func formatSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024
        if kb < 1024 { return String(format: "%.0f KB", kb) }
        return String(format: "%.1f MB", kb / 1024)
    }
}

/// 选中行：强调色浅底 + 圆角（不画系统蓝色选中）
private final class ExplorerTableRowView: NSTableRowView {
    /// 根文件夹行的关闭按钮：挂在行视图上（整行宽度），不随展开/收起的缩进移动
    private let closeButton = NPHandCursorButton(title: "", target: nil, action: nil)
    private var onClose: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭文件夹")
        closeButton.bezelStyle = .regularSquare
        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.imageScaling = .scaleProportionallyDown
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.hoverCornerRadius = 4
        closeButton.npTooltip = "关闭该文件夹"
        closeButton.isHidden = true
        addSubview(closeButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func configureClose(isRoot: Bool, onClose: @escaping () -> Void) {
        closeButton.isHidden = !isRoot
        closeButton.contentTintColor = NPTheme.palette.mutedText
        self.onClose = isRoot ? onClose : nil
        needsLayout = true
    }

    @objc private func closeTapped() { onClose?() }

    override func addSubview(_ view: NSView) {
        super.addSubview(view)
        // 单元格视图由 outline view 后加入，这里保证关闭按钮始终在最上层
        guard view !== closeButton, closeButton.superview === self else { return }
        super.addSubview(closeButton, positioned: .above, relativeTo: nil)
    }

    override func layout() {
        super.layout()
        // 贴住可视区右边缘：行视图宽度可能比裁剪区略宽，取两者较小值避免被切掉
        let visibleWidth = enclosingScrollView?.contentView.bounds.width ?? bounds.width
        let edge = min(bounds.width, visibleWidth)
        let side: CGFloat = 16
        closeButton.frame = NSRect(x: edge - side - 6, y: (bounds.height - side) / 2,
                                   width: side, height: side)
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

    override var isEmphasized: Bool {
        get { true }
        set { }
    }
}

// MARK: - 小型胶囊按钮（显示隐藏文件 / 打开文件夹）

/// 轻量胶囊按钮：用于「显示隐藏文件」开关与「打开文件夹」主按钮
final class NPHoverTextButton: NPHandCursorButton {
    var onClick: (() -> Void)?
    let isPrimary: Bool
    var isOn: Bool = false {
        didSet { refresh() }
    }

    init(title: String, isPrimary: Bool = false) {
        self.isPrimary = isPrimary
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .regularSquare
        isBordered = false
        font = NPUI.font(11)
        target = self
        action = #selector(clicked)
        hoverHighlightColor = nil
        refresh()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh),
            name: NPTheme.didChange, object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func clicked() { onClick?() }

    @objc private func refresh() {
        let palette = NPTheme.palette
        wantsLayer = true
        layer?.cornerRadius = 6
        if isPrimary {
            layer?.backgroundColor = palette.tabSelectedAccent.cgColor
            contentTintColor = palette.menuHoverText
            attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: palette.menuHoverText,
                .font: NPUI.font(11, .medium)
            ])
        } else if isOn {
            layer?.backgroundColor = palette.tabSelectedFill.cgColor
            attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: palette.tabSelectedAccent,
                .font: NPUI.font(11, .medium)
            ])
        } else {
            layer?.backgroundColor = palette.fieldBackground.cgColor
            attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: palette.mutedText,
                .font: NPUI.font(11)
            ])
        }
    }
}
