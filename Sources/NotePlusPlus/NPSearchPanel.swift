import AppKit
import NotePlusCore

/// 搜索结果里的一行：文件头（一个文件一条）或该文件里的一处命中。
struct NPSearchRow {
    enum Kind {
        case header
        case match
    }

    let kind: Kind
    let url: URL
    /// 跳转行号（文件头为 1）
    let line: Int
    /// 命中列号（1 基，文件头为 1）
    let column: Int
    let title: String
    let detail: String
}

/// 点选结果后交给主窗口的完整信息：不只是跳转位置，还带上查询词与选项，
/// 这样打开文件后可以按同一套规则重新计算命中并高亮。
struct NPSearchSelection {
    let url: URL
    let line: Int
    let column: Int
    /// true = 点的文件头（整篇命中高亮），false = 点的某一行（只高亮该行命中）
    let isHeader: Bool
    let query: String
    let options: FindOptions
}

/// 单行：主文本（文件名 / 命中预览）+ 右侧灰色说明（命中数 / 行号）。
final class NPSearchRowCell: NSView {
    private let primary = NSTextField(labelWithString: "")
    private let secondary = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        primary.lineBreakMode = .byTruncatingTail
        primary.cell?.usesSingleLineMode = true
        secondary.alignment = .right
        secondary.font = NPUI.font(10.5)
        secondary.lineBreakMode = .byTruncatingTail
        secondary.cell?.usesSingleLineMode = true
        addSubview(primary)
        addSubview(secondary)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func configure(_ row: NPSearchRow) {
        primary.stringValue = row.title
        secondary.stringValue = row.detail
        let palette = NPTheme.palette
        switch row.kind {
        case .header:
            primary.font = NPUI.font(11.5, .semibold)
            primary.textColor = palette.tabText
            secondary.textColor = palette.mutedText
        case .match:
            primary.font = NPUI.font(11)
            primary.textColor = palette.tabText.withAlphaComponent(0.86)
            secondary.textColor = palette.mutedText
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // 右侧说明按需占宽，主文本吃掉剩下的宽度
        let detailWidth: CGFloat = min(max(bounds.width * 0.34, 40), 96)
        secondary.frame = NSRect(x: bounds.width - detailWidth - 8, y: (bounds.height - 14) / 2,
                                 width: detailWidth, height: 14)
        let left: CGFloat = 10
        primary.frame = NSRect(x: left, y: (bounds.height - 15) / 2,
                               width: max(bounds.width - detailWidth - left - 12, 20), height: 15)
    }
}

/// 全局文件搜索面板：顶部搜索框（含 Aa / W / .* 选项），下面是按文件分组的结果列表。
final class NPDockSearchView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    /// 需要发起搜索（已做过输入防抖）
    var onSearch: ((String, FindOptions) -> Void)?
    /// 点了某条结果：打开文件并跳到对应位置
    var onSelect: ((NPSearchSelection) -> Void)?

    /// 当前结果对应的查询词与选项（点选时回传给主窗口，用于重新计算命中高亮）
    private var activeQuery = ""
    private var activeOptions: FindOptions = []

    private let field = NPFindField(placeholder: "在文件中搜索", showsOptions: true,
                                   tip: "跨文件搜索：输入后自动搜索，回车立即搜索")
    private let statusLabel = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let tableView = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("npDockSearch"))
    private var rows: [NPSearchRow] = []
    private var debounceItem: DispatchWorkItem?

    var query: String { field.stringValue }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        field.autoresizingMask = [.width]
        field.onTextChange = { [weak self] in self?.scheduleSearch() }
        field.onReturn = { [weak self] in self?.runSearchNow() }
        addSubview(field)

        statusLabel.font = NPUI.font(10.5)
        statusLabel.lineBreakMode = .byTruncatingTail
        addSubview(statusLabel)

        column.title = "结果"
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 24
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func themeChanged() { applyTheme(); tableView.reloadData() }

    func applyTheme() {
        let palette = NPTheme.palette
        field.applyTheme()
        statusLabel.textColor = palette.mutedText
        scroll.backgroundColor = .clear
        tableView.backgroundColor = .clear
    }

    func reloadRows() { tableView.reloadData() }

    func focusField() {
        window?.makeFirstResponder(field.textField)
    }

    /// 搜索框里已有内容时直接重搜（打开面板时用）
    func searchIfNeeded() {
        guard !field.stringValue.isEmpty else { return }
        runSearchNow()
    }

    func setStatus(_ text: String) {
        statusLabel.stringValue = text
    }

    /// 载入一次搜索的结果（按文件分组，文件头 + 命中行）
    func show(_ summary: FileSearchSummary, query: String, options: FindOptions) {
        activeQuery = query
        activeOptions = options
        var built: [NPSearchRow] = []
        var order: [URL] = []
        var grouped: [URL: [FileSearchMatch]] = [:]
        for match in summary.matches {
            if grouped[match.url] == nil { order.append(match.url) }
            grouped[match.url, default: []].append(match)
        }
        let rootPath = commonRootPath(of: order)
        for url in order {
            guard let matches = grouped[url] else { continue }
            let name = url.lastPathComponent
            var detail = "\(matches.count) 处"
            if let rootPath, rootPath.count > 1 {
                let directory = url.deletingLastPathComponent().path
                if directory.hasPrefix(rootPath) {
                    let relative = String(directory.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if !relative.isEmpty { detail = relative }
                }
            }
            built.append(NPSearchRow(kind: .header, url: url, line: 1, column: 1,
                                     title: name, detail: detail))
            for match in matches {
                built.append(NPSearchRow(kind: .match, url: url, line: match.line, column: match.column,
                                         title: match.preview, detail: "行 \(match.line)"))
            }
        }
        rows = built
        tableView.reloadData()
        var status = "\(summary.hitFiles) 个文件 · \(summary.matches.count) 处"
        if summary.isTruncated { status += "（结果已截断）" }
        status += String(format: " · %.2fs", summary.elapsed)
        statusLabel.stringValue = status
    }

    func clearResults() {
        rows.removeAll()
        tableView.reloadData()
        statusLabel.stringValue = ""
    }

    /// 结果分组的相对路径基准：取所有命中的公共父目录
    private func commonRootPath(of urls: [URL]) -> String? {
        guard let first = urls.first?.deletingLastPathComponent().path else { return nil }
        var prefix = first
        for url in urls.dropFirst() {
            let path = url.deletingLastPathComponent().path
            while !path.hasPrefix(prefix) && prefix.count > 1 {
                prefix = (prefix as NSString).deletingLastPathComponent
            }
        }
        return prefix
    }

    // MARK: - 搜索触发

    private func scheduleSearch() {
        debounceItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.runSearchNow() }
        debounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func runSearchNow() {
        debounceItem?.cancel()
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            // 交给控制器统一清空（顺带作废旧请求，避免迟到的结果又冒出来）
            onSearch?("", field.options)
            return
        }
        statusLabel.stringValue = "搜索中…"
        onSearch?(text, field.options)
    }

    // MARK: - 表格

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 24 }
        return rows[row].kind == .header ? 22 : 24
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let item = rows[row]
        let cell = NPSearchRowCell(frame: NSRect(x: 0, y: 0, width: tableView.frame.width, height: 24))
        cell.configure(item)
        return cell
    }

    /// 选中态与文档列表一致：强调色淡底圆角框，不用系统蓝底（蓝底下深色文字几乎看不清）
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        NPDockTableRowView()
    }

    @objc private func rowClicked() {
        let index = tableView.clickedRow
        guard rows.indices.contains(index) else { return }
        let item = rows[index]
        onSelect?(NPSearchSelection(url: item.url,
                                    line: item.line,
                                    column: item.column,
                                    isHeader: item.kind == .header,
                                    query: activeQuery,
                                    options: activeOptions))
    }

    // MARK: - 布局

    override func layout() {
        super.layout()
        let pad: CGFloat = 8
        let fieldHeight: CGFloat = 26
        field.frame = NSRect(x: pad, y: bounds.height - pad - fieldHeight,
                             width: max(bounds.width - pad * 2, 60), height: fieldHeight)
        let statusHeight: CGFloat = 15
        statusLabel.frame = NSRect(x: pad + 2, y: field.frame.minY - statusHeight - 2,
                                   width: max(bounds.width - pad * 2, 60), height: statusHeight)
        let top = statusLabel.frame.minY - 4
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(top, 0))
        column.width = max(bounds.width, 60)
    }
}
