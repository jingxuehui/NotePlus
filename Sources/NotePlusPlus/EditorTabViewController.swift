import AppKit
import NotePlusCore

final class EditorTabViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    let engine: NativeTextEditorEngine
    var document: EditorDocument
    var onDirtyChange: ((EditorTabViewController) -> Void)?
    var onTitleChange: ((EditorTabViewController) -> Void)?
    /// 文本内容变化（用于自动持久化会话）
    var onContentChange: ((EditorTabViewController) -> Void)?
    /// 状态栏数据变化（状态栏由 MainWindowController 统一摆放）
    var onStatusChange: ((EditorTabViewController) -> Void)?
    /// 置顶标签：始终排在标签栏最左侧
    var isPinned = false

    /// 图片预览标签的数据：非 nil 时本标签不创建文本编辑器，且禁止保存
    private(set) var imageDocument: NPImageDocument?
    private var imageView: NPImageView?

    var isImageTab: Bool { imageDocument != nil }

    /// 大文件模式：只改变排版与高亮的实现方式（按可视区域惰性排版 + 着色），
    /// 语法高亮、自动换行、编辑能力全部保留；文档地图与全文统计仍然跳过。
    private(set) var isLargeFile = false

    /// 大文件异步加载中（后台解码文本期间为 true）
    private(set) var isLoadingContent = false

    /// 会话惰性恢复：占位标签只带元数据，内容在首次选中时由主窗口读入
    private(set) var isContentPending = false
    /// 惰性恢复对应的会话记录（持久化时直接复用，内容加载完成后清空）
    private(set) var pendingSessionRecord: SessionRecord?

    /// 当前标签里可接收键盘焦点的视图（文本编辑器 / 图片预览）
    var focusTarget: NSView { imageView ?? engine.view }

    private let splitView = NSSplitView()
    private let findBar = FindBarView()
    private let mapTableView = NSTableView()
    private let mapContainer = NSView()
    private var mapEntries: [MapEntry] = []
    private var statusLine = 1
    private var statusColumn = 1
    private var cachedLineCount = 1
    private var cachedCharCount = 0
    private var findMatches: [NSRange] = []
    private var findIndex = 0
    /// 文档在查找栏打开期间被编辑过：匹配结果已过期，回车/上下切换前需重新搜索
    private var findResultsDirty = false

    /// 文档地图当前是否展开（NSSplitView 把子视图压到 0 宽时不会标记 collapsed，故用显式状态）
    private var mapExpanded = false
    private let mapWidth: CGFloat = 240

    var isMapVisible: Bool {
        get { mapExpanded }
        set { setMapVisible(newValue) }
    }

    init(document: EditorDocument, text: String, theme: EditorTheme, fontSize: Double, tabWidth: Int, isLargeFile: Bool = false) {
        self.document = document
        self.isLargeFile = isLargeFile
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
        self.engine = NativeTextEditorEngine(theme: theme, font: font, language: document.language)
        super.init(nibName: nil, bundle: nil)
        if isLargeFile {
            // 必须在灌入文本前进入「不做整体排版」模式：否则一旦整篇 ensureLayout，
            // 80 MB 文本要 20 秒以上，主线程会直接卡死。
            // 高亮与自动换行都保留，只是高亮改为只作用于可视区域。
            engine.avoidsFullLayout = true
        }
        self.engine.text = text
        // 以创建时的内容为"已保存基线"：新建文档以此为基准判断是否有未保存修改；
        // 会话恢复出来的未保存内容（isDirty）保留恢复时的基线，继续显示未保存标记
        if !self.document.isDirty, self.document.lastSavedHash.isEmpty {
            self.document.lastSavedHash = DocumentStore.hash(text)
        }
        self.engine.setBookmarks(document.bookmarks)

        // 临时验收钩子（勿提交）：NP_TEST_FIND=关键词 启动后自动展开查找栏
        if let query = ProcessInfo.processInfo.environment["NP_TEST_FIND"] {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.findBar.setQuery(query)
                self.toggleFindBar(true)
            }
        }
    }

    /// 以只读预览方式打开图片：不创建文本编辑器，也不允许保存
    init(imageDocument: NPImageDocument, theme: EditorTheme) {
        self.document = EditorDocument(
            fileURL: imageDocument.url,
            displayName: imageDocument.url.lastPathComponent,
            encoding: .utf8,
            lineEnding: .lf,
            isDirty: false,
            language: .plainText,
            bookmarks: [],
            lastSavedHash: ""
        )
        self.engine = NativeTextEditorEngine(
            theme: theme,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular),
            language: .plainText
        )
        self.imageDocument = imageDocument
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        root.autoresizingMask = [.width, .height]
        view = root

        // 图片标签：只放只读预览视图，不创建编辑器/查找栏/文档地图
        if let imageDocument {
            let viewer = NPImageView(document: imageDocument)
            viewer.frame = root.bounds
            viewer.autoresizingMask = [.width, .height]
            viewer.onChange = { [weak self] in self?.updateStatus() }
            root.addSubview(viewer)
            imageView = viewer
            return
        }

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.autoresizingMask = [.width, .height]
        splitView.frame = NSRect(x: 0, y: 24, width: 900, height: 532)
        splitView.addArrangedSubview(engine.view)
        splitView.addArrangedSubview(mapContainer)
        splitView.setPosition(900, ofDividerAt: 0)
        root.addSubview(splitView)

        findBar.autoresizingMask = [.minXMargin, .minYMargin]
        findBar.isHidden = true
        findBar.onQueryChange = { [weak self] in self?.performFind(resetIndex: true) }
        findBar.onNext = { [weak self] in self?.nextMatch() }
        findBar.onPrev = { [weak self] in self?.previousMatch() }
        findBar.onReplace = { [weak self] in self?.replaceCurrent() }
        findBar.onReplaceAll = { [weak self] in self?.replaceAll() }
        findBar.onSelectAllMatches = { [weak self] in self?.performFind(resetIndex: true) }
        findBar.onClose = { [weak self] in self?.toggleFindBar(false) }
        findBar.onHeightChange = { [weak self] in
            guard let self else { return }
            self.layout(root: self.view)
        }
        root.addSubview(findBar)

        configureMap()
        layout(root: root)

        engine.onTextChange = { [weak self] text in
            guard let self else { return }
            // 大文件不做全文哈希（每次按键都算一遍会卡），有改动即视为未保存
            let dirty = self.isLargeFile || DocumentStore.hash(text) != self.document.lastSavedHash
            if dirty != self.document.isDirty {
                self.document.isDirty = dirty
                self.onDirtyChange?(self)
                self.onTitleChange?(self)
            }
            self.refreshStatistics()
            self.updateStatus()
            self.refreshMap()
            self.onContentChange?(self)
            // 文本变化后旧的匹配位置已失效，先清掉高亮，下次查找时重建
            if !self.findBar.isHidden {
                self.engine.clearSearchHighlights()
                self.findResultsDirty = true
            }
        }
        // 大文件的行首缓存在后台算完后，行数才知道，这里补刷一次状态栏
        engine.onLineStartsUpdated = { [weak self] in
            guard let self, self.isLargeFile else { return }
            self.refreshStatistics()
            self.updateStatus()
        }
        engine.onCursorChange = { [weak self] line, column in
            guard let self else { return }
            self.statusLine = line
            self.statusColumn = column
            self.document.cursorLine = line
            self.document.cursorColumn = column
            self.updateStatus()
        }
        refreshStatistics()
        if !isLargeFile { refreshMap() }
        updateStatus()
    }

    // MARK: - 大文件异步加载

    /// 大文件开始异步加载：先把空标签画到屏幕上，文本随后由后台线程送进来。
    func beginLoadingLargeFile() {
        isLoadingContent = true
        isLargeFile = true
        layout(root: view)
        view.needsDisplay = true
        view.window?.displayIfNeeded()
    }

    /// 解码完成：一次性灌入文本（行首缓存在后台算好后一并传入）
    func finishLoadingLargeFile(_ loaded: DocumentStore.LoadResult, lineStarts: [Int]?) {
        isLoadingContent = false
        isLargeFile = true
        document = loaded.document
        // 大文件同样保留语法高亮与自动换行，只是排版和高亮都只作用于可视区域
        engine.syntaxHighlightingEnabled = true
        engine.avoidsFullLayout = true
        engine.language = loaded.document.language
        // 这一轮 onTextChange 不该把文档标成未保存
        let handler = engine.onTextChange
        engine.onTextChange = nil
        engine.loadText(loaded.text, lineStarts: lineStarts)
        engine.onTextChange = handler
        document.isDirty = false
        cachedCharCount = (loaded.text as NSString).length
        cachedLineCount = max(lineStarts?.count ?? engine.lineCountFromCache, 1)
        onTitleChange?(self)
        updateStatus()
        view.needsDisplay = true
    }

    // MARK: - 会话惰性恢复

    /// 标记为惰性恢复占位：启动时只建标签（元数据），内容稍后加载
    func beginPendingRestore(record: SessionRecord) {
        isContentPending = true
        pendingSessionRecord = record
    }

    /// 结束惰性状态（加载失败移除占位前由主窗口调用）
    func clearPendingRestore() {
        isContentPending = false
        pendingSessionRecord = nil
    }

    /// 首次选中时灌入从磁盘 / 快照读到的内容（灌入过程不触发未保存标记）
    func finishPendingRestore(text: String, savedBaselineHash: String?, isLargeFile: Bool) {
        guard !isImageTab else { return }
        if isLargeFile {
            self.isLargeFile = true
            engine.avoidsFullLayout = true
        }
        let handler = engine.onTextChange
        engine.onTextChange = nil
        engine.text = text
        engine.onTextChange = handler
        engine.setBookmarks(document.bookmarks)
        if !document.isDirty, let savedBaselineHash {
            document.lastSavedHash = savedBaselineHash
        }
        restoreCursor(line: document.cursorLine, column: document.cursorColumn)
        refreshStatistics()
        if !self.isLargeFile { refreshMap() }
        onTitleChange?(self)
        updateStatus()
        view.needsDisplay = true
    }

    private func layout(root: NSView) {
        let findHeight = findBar.preferredHeight
        splitView.frame = NSRect(x: 0, y: 0, width: root.bounds.width, height: root.bounds.height)
        // 查找栏是右上角贴边的紧凑浮层，不再铺满整行
        let findWidth = min(findBar.preferredWidth, max(root.bounds.width - 16, 320))
        findBar.frame = NSRect(x: root.bounds.width - findWidth, y: root.bounds.height - findHeight,
                               width: findWidth, height: findHeight)
        // 查找栏是悬浮层，编辑器内容不为其预留空间，文本仍从顶部开始排版
        engine.extraTopInset = 0
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layout(root: view)
        // 换行模式下宽度变化需要重新折算文本高度（否则尾部内容滚不到）
        engine.refitWrappedLayoutIfNeeded()
    }

    private func configureMap() {
        mapContainer.autoresizingMask = [.height]

        let scroll = NSScrollView(frame: mapContainer.bounds)
        scroll.hasVerticalScroller = true
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = mapTableView

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("symbol"))
        column.title = "文档地图"
        column.width = 260
        mapTableView.addTableColumn(column)
        mapTableView.headerView = nil
        mapTableView.rowHeight = 22
        mapTableView.dataSource = self
        mapTableView.delegate = self
        mapTableView.target = self
        mapTableView.doubleAction = #selector(jumpToSelectedSymbol)
        mapTableView.autoresizingMask = [.width]
        mapContainer.addSubview(scroll)
        setMapVisible(false)
    }

    private func setMapVisible(_ visible: Bool) {
        let width = splitView.frame.width
        // 展开需要给编辑器留出最小宽度，窗口过窄时保持收起
        let expanded = visible && width > mapWidth + 160
        mapExpanded = expanded
        guard width > 0 else { return }
        splitView.setPosition(expanded ? width - mapWidth : width, ofDividerAt: 0)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { mapEntries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("MapCell")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView
            ?? NSTableCellView()
        cell.identifier = id
        let label: NSTextField
        if let existing = cell.textField {
            label = existing
        } else {
            label = NSTextField(labelWithString: "")
            cell.addSubview(label)
            label.autoresizingMask = [.width, .height]
            label.frame = cell.bounds
            cell.textField = label
        }
        label.stringValue = "\(mapEntries[row].line)  \(mapEntries[row].title)"
        label.font = .systemFont(ofSize: 12)
        return cell
    }

    @objc private func jumpToSelectedSymbol() {
        let row = mapTableView.selectedRow
        guard row >= 0, row < mapEntries.count else { return }
        engine.scrollToLine(mapEntries[row].line)
        engine.focus()
    }

    private func refreshMap() {
        // 大文件不扫描符号，文档地图保持为空
        guard !isLargeFile else {
            mapEntries = []
            mapTableView.reloadData()
            return
        }
        mapEntries = DocumentMap.entries(in: engine.text, language: document.language)
        mapTableView.reloadData()
    }

    /// 状态栏展示所需的数据快照
    struct StatusSnapshot {
        let name: String
        /// 已保存文件的完整路径；未保存时为 nil
        let path: String?
        let position: String
        let lines: String
        let chars: String
        let ending: String
        let encoding: String
        let language: String
    }

    func statusSnapshot() -> StatusSnapshot {
        // 图片标签：显示像素尺寸与文件大小（只读预览，不显示行/列/换行符）
        if let image = imageDocument {
            return StatusSnapshot(
                name: image.url.lastPathComponent,
                path: image.url.path,
                position: imageView?.statusText ?? "只读预览",
                lines: image.dimensionText,
                chars: image.byteText,
                ending: "",
                encoding: "只读",
                language: "\(image.format) 图片"
            )
        }
        let encoding = EncodingDetector.displayName(document.encoding)
        let bookmark = document.bookmarks.contains(statusLine) ? "  ● 书签" : ""
        return StatusSnapshot(
            name: document.displayName,
            path: document.fileURL?.path,
            position: "行 \(statusLine)，列 \(statusColumn)",
            lines: "\(cachedLineCount) 行",
            chars: "\(cachedCharCount) 字符",
            ending: document.lineEnding.symbol,
            encoding: encoding,
            language: document.language.rawValue + bookmark
        )
    }

    private func updateStatus() {
        onStatusChange?(self)
    }

    /// 单次扫描统计行数（正确识别 CRLF / CR / LF），字符数按字形计数。
    /// 只在文本变化时调用，避免光标移动时反复扫描大文件。
    private func refreshStatistics() {
        guard !isImageTab else { return }
        // 大文件不做全文统计，直接用缓存的行数 / 长度
        guard !isLargeFile else {
            cachedLineCount = engine.lineCountFromCache
            cachedCharCount = engine.utf16Length
            return
        }
        let text = engine.text
        cachedCharCount = text.count

        var lines = 1
        var previousWasCR = false
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\r":
                lines += 1
                previousWasCR = true
            case "\n":
                if !previousWasCR { lines += 1 }
                previousWasCR = false
            default:
                previousWasCR = false
            }
        }
        cachedLineCount = lines
    }

    /// 保存 / 另存为后刷新状态栏中的文件名与编码信息。
    func refreshStatusBar() {
        updateStatus()
    }

    /// 供菜单调用：必要时先显示查找栏，再跳到下一个匹配。
    func findNext() {
        guard !isImageTab else { return }
        if findBar.isHidden { toggleFindBar(true) }
        nextMatch()
    }

    func setFindQuery(_ text: String) {
        findBar.setQuery(text)
        performFind(resetIndex: true)
    }

    /// 展开替换行（供菜单/工具栏直接进入替换模式）
    func showReplaceRow() {
        guard !isImageTab else { return }
        findBar.setReplaceVisible(true)
        layout(root: view)
    }

    /// 工具栏「替换」：必要时先打开查找栏，再展开替换行并聚焦查找框。
    func showFindBarWithReplace() {
        guard !isImageTab else { return }
        if findBar.isHidden { toggleFindBar(true) }
        showReplaceRow()
        findBar.focusQuery()
    }

    // MARK: - 行操作

    /// 行排序：有选区按选中行排序，无选区整篇排序（升序，忽略大小写与数字序号差异）。
    func sortSelectedLines() {
        guard !isImageTab else { return }
        let full = engine.text as NSString
        let selection = engine.selectedRange
        let lineRange = selection.length > 0
            ? full.lineRange(for: selection)
            : NSRange(location: 0, length: full.length)
        guard lineRange.length > 0 else { return }

        var chunk = full.substring(with: lineRange)
        // 行尾换行不参与排序，原样保留
        var trailing = ""
        if chunk.hasSuffix("\r\n") {
            trailing = "\r\n"
            chunk.removeLast(2)
        } else if chunk.hasSuffix("\n") || chunk.hasSuffix("\r") {
            trailing = String(chunk.removeLast())
        }
        guard !chunk.isEmpty else { return }

        let newline = chunk.contains("\r\n") ? "\r\n" : (chunk.contains("\r") ? "\r" : "\n")
        let normalized = chunk.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let sorted = lines.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let result = sorted.joined(separator: newline) + trailing
        guard result != full.substring(with: lineRange) else { return }

        engine.replace(range: lineRange, with: result)
        engine.selectedRange = NSRange(location: lineRange.location, length: (result as NSString).length)
    }

    /// 增加缩进：选中行（无选区则当前行）整体缩进 4 个空格。
    func indentSelectedLines() {
        guard !isImageTab else { return }
        let indent = "    "
        let full = engine.text as NSString
        let selection = engine.selectedRange
        let lineRange = full.lineRange(for: NSRange(location: selection.location, length: selection.length))
        guard lineRange.length > 0 else { return }

        var chunk = full.substring(with: lineRange)
        var trailing = ""
        if chunk.hasSuffix("\r\n") {
            trailing = "\r\n"
            chunk.removeLast(2)
        } else if chunk.hasSuffix("\n") || chunk.hasSuffix("\r") {
            trailing = String(chunk.removeLast())
        }
        guard !chunk.isEmpty else { return }

        let newline = chunk.contains("\r\n") ? "\r\n" : (chunk.contains("\r") ? "\r" : "\n")
        let lines = chunk.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let result = lines.map { $0.isEmpty ? $0 : indent + $0 }.joined(separator: newline) + trailing

        engine.replace(range: lineRange, with: result)
        engine.selectedRange = NSRange(location: lineRange.location, length: (result as NSString).length)
    }

    func toggleFindBar(_ visible: Bool? = nil) {
        guard !isImageTab else { return }
        let show = visible ?? findBar.isHidden
        findBar.isHidden = !show
        if show {
            // 有单行选区时自动填入查找框
            if findBar.query.isEmpty {
                let selection = engine.selectedRange
                let text = engine.text as NSString
                if selection.length > 0, selection.length <= 200, NSMaxRange(selection) <= text.length {
                    let picked = text.substring(with: selection)
                    if !picked.contains("\n"), !picked.contains("\r") {
                        findBar.setQuery(picked)
                    }
                }
            }
            findBar.focusQuery()
            layout(root: view)
            performFind(resetIndex: true)
        } else {
            engine.clearSearchHighlights()
            layout(root: view)
            engine.focus()
        }
    }

    private func performFind(resetIndex: Bool) {
        let options = findBar.options
        findMatches = engine.findAll(findBar.query, options: options)
        findResultsDirty = false
        if resetIndex { findIndex = 0 }
        if !findMatches.isEmpty {
            let match = findMatches[findIndex % findMatches.count]
            engine.scrollToRange(match)
        }
        refreshFindHighlights()
        findBar.setMatchCount(findMatches.count, index: findMatches.isEmpty ? nil : findIndex + 1)
    }

    /// 全部匹配浅黄高亮 + 当前匹配琥珀色高亮，关闭查找栏时清除
    private func refreshFindHighlights() {
        guard !findBar.isHidden, !findMatches.isEmpty else {
            engine.clearSearchHighlights()
            return
        }
        let current = findMatches[min(findIndex, findMatches.count - 1)]
        engine.setSearchHighlights(findMatches, current: current)
    }

    /// 定位到 findIndex 指向的匹配并同步高亮与计数
    private func applyCurrentMatch() {
        guard !findMatches.isEmpty else { return }
        findIndex = min(findIndex, findMatches.count - 1)
        engine.scrollToRange(findMatches[findIndex])
        refreshFindHighlights()
        findBar.setMatchCount(findMatches.count, index: findIndex + 1)
    }

    private func nextMatch() {
        // 文档在查找期间被编辑过：结果已过期，先按当前文本重新搜索（否则回车看起来毫无反应）
        if findResultsDirty {
            performFind(resetIndex: true)
            return
        }
        guard !findMatches.isEmpty else { return }
        findIndex = (findIndex + 1) % findMatches.count
        applyCurrentMatch()
    }

    private func previousMatch() {
        if findResultsDirty {
            performFind(resetIndex: true)
            // 重新搜索后从最后一个匹配开始往回找
            if findMatches.count > 1 {
                findIndex = findMatches.count - 1
                applyCurrentMatch()
            }
            return
        }
        guard !findMatches.isEmpty else { return }
        findIndex = (findIndex - 1 + findMatches.count) % findMatches.count
        applyCurrentMatch()
    }

    /// 替换当前匹配项，并停留在下一个匹配位置
    private func replaceCurrent() {
        // 结果过期时先重新搜索，避免用失效范围替换错位置
        if findResultsDirty { performFind(resetIndex: true) }
        guard !findMatches.isEmpty else { return }
        let index = min(findIndex, findMatches.count - 1)
        engine.replace(range: findMatches[index], with: findBar.replacement)
        performFind(resetIndex: false)
    }

    private func replaceAll() {
        let count = engine.replaceAll(findBar.query, with: findBar.replacement, options: findBar.options)
        findBar.setStatus("已替换 \(count) 处")
        performFind(resetIndex: true)
    }

    func toggleBookmark() {
        guard !isImageTab else { return }
        if document.bookmarks.contains(statusLine) {
            document.bookmarks.remove(statusLine)
        } else {
            document.bookmarks.insert(statusLine)
        }
        engine.setBookmarks(document.bookmarks)
        updateStatus()
    }

    func setTheme(_ theme: EditorTheme) {
        engine.theme = theme
        imageView?.applyTheme()
        // 查找高亮的底色跟随主题：主题切换后用新主题色重刷
        if !findBar.isHidden {
            refreshFindHighlights()
        }
    }

    /// 显示/隐藏缩进参考线
    func setIndentGuides(_ visible: Bool) {
        guard !isImageTab else { return }
        engine.showsIndentGuides = visible
    }

    func setLanguage(_ language: Language) {
        guard !isImageTab else { return }
        document.language = language
        engine.language = language
        // 大文件不扫符号表，文档地图保持为空
        if !isLargeFile { refreshMap() }
        updateStatus()
        onTitleChange?(self)
    }

    /// 状态栏编码项点击：列出所有支持的编码并勾选当前项。
    func makeEncodingMenu() -> NSMenu {
        // 图片标签是只读预览，没有编码可切换
        guard !isImageTab else { return NSMenu() }
        let menu = NSMenu()
        for encoding in EncodingDetector.allSupported() {
            let item = NSMenuItem(
                title: EncodingDetector.displayName(encoding),
                action: #selector(selectEncoding(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = encoding.rawValue
            item.state = encoding == document.encoding ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func selectEncoding(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? UInt else { return }
        setEncoding(String.Encoding(rawValue: raw))
    }

    /// 切换文档编码。
    /// 已保存到磁盘且没有未保存修改时，按新编码重新读取磁盘内容（修复乱码文件）；
    /// 新文档或已有修改时只改变保存时使用的编码，文本内容保持不变。
    func setEncoding(_ encoding: String.Encoding) {
        guard !isImageTab else { return }
        guard encoding != document.encoding else { return }

        if let url = document.fileURL, !document.isDirty,
           let data = try? Data(contentsOf: url) {
            guard let text = EncodingDetector.decode(data, encoding: encoding) else {
                let alert = NSAlert()
                alert.messageText = "无法用 \(EncodingDetector.displayName(encoding)) 重新解读该文件"
                alert.informativeText = "文件内容与该编码不兼容，已保留原编码。"
                alert.runModal()
                return
            }
            document.encoding = encoding
            document.lineEnding = EncodingDetector.detectLineEnding(text)
            document.lastSavedHash = DocumentStore.hash(text)
            if text != engine.text {
                engine.text = text
                engine.selectedRange = NSRange(location: 0, length: 0)
                engine.scrollToLine(1)
            }
            updateStatus()
            onTitleChange?(self)
            return
        }

        // 只改保存编码：先确认当前内容能用目标编码表示，避免保存时才报错
        guard engine.text.data(using: encoding, allowLossyConversion: false) != nil else {
            let alert = NSAlert()
            alert.messageText = "无法用 \(EncodingDetector.displayName(encoding)) 保存当前内容"
            alert.informativeText = "文档中包含该编码无法表示的字符，已保留原编码。"
            alert.runModal()
            return
        }
        document.encoding = encoding
        updateStatus()
    }

    func setLineEnding(_ ending: LineEnding) {
        guard !isImageTab else { return }
        document.lineEnding = ending
        updateStatus()
    }

    /// 文件被其他应用修改后，从磁盘重新加载（会丢弃当前标签内的未保存修改）
    @discardableResult
    func reloadFromDisk() -> Bool {
        guard !isImageTab else { return false }
        guard let url = document.fileURL,
              let loaded = try? DocumentStore.shared.load(url: url) else { return false }
        document = loaded.document
        document.isDirty = false
        engine.language = document.language
        engine.text = loaded.text
        engine.selectedRange = NSRange(location: 0, length: 0)
        engine.scrollToLine(1)
        updateStatus()
        onTitleChange?(self)
        onContentChange?(self)
        return true
    }

    /// 需要写未保存内容快照：新文档始终需要，关联文件的文档仅在存在未保存修改时需要
    var needsSessionSnapshot: Bool {
        guard !isImageTab else { return false }
        return document.fileURL == nil || document.isDirty
    }

    /// 生成会话记录（含编码、换行符、显示名与未保存状态）
    func sessionRecord() -> SessionRecord {
        var record = SessionRecord(
            fileURL: document.fileURL ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(document.displayName),
            cursorLine: document.cursorLine,
            cursorColumn: document.cursorColumn,
            bookmarks: Array(document.bookmarks),
            modificationDate: nil,
            isPinned: isPinned,
            displayName: document.displayName,
            encodingRawValue: document.encoding.rawValue,
            lineEnding: document.lineEnding.rawValue,
            hasUnsavedChanges: document.isDirty
        )
        if let url = document.fileURL,
           let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let date = attributes[.modificationDate] as? Date {
            record.modificationDate = date
        }
        return record
    }

    /// 恢复光标到指定行列（引擎没有反查 API，这里按行起点遍历文本）
    func restoreCursor(line: Int, column: Int) {
        guard !isImageTab else { return }
        // 大文件不逐个换行定位（会很慢），直接回到开头
        guard !isLargeFile else {
            engine.selectedRange = NSRange(location: 0, length: 0)
            statusLine = 1
            statusColumn = 1
            document.cursorLine = 1
            document.cursorColumn = 1
            updateStatus()
            return
        }
        let text = engine.text as NSString
        var index = 0
        var current = 1
        while current < line, index < text.length {
            index = NSMaxRange(text.lineRange(for: NSRange(location: index, length: 0)))
            current += 1
        }
        guard index <= text.length else { return }
        let lineRange = text.lineRange(for: NSRange(location: index, length: 0))
        var contentEnd = NSMaxRange(lineRange)
        while contentEnd > index {
            let ch = text.character(at: contentEnd - 1)
            if ch == 10 || ch == 13 { contentEnd -= 1 } else { break }
        }
        let offset = min(index + max(0, column - 1), contentEnd)
        engine.selectedRange = NSRange(location: offset, length: 0)
        engine.scrollToLine(line)
        // 直接同步状态栏缓存，避免视图尚未进入窗口时收不到 onCursorChange
        statusLine = line
        statusColumn = column
        document.cursorLine = line
        document.cursorColumn = column
        updateStatus()
    }
}
