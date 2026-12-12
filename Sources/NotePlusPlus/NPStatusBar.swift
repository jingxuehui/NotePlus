import AppKit

/// Notepad++ 风格底部状态栏。
///
/// 左侧显示当前文件名（未保存）或完整路径（已保存，点击可复制），右侧从右往左依次排列：
/// 「行 N，列 M」「N 行」「N 字符」「LF / CRLF」「UTF-8」「纯文本」。
/// 其中编码项可点击，点击后由标签控制器弹出编码菜单。
/// 背景用 layer 合成，文本用 label，避免自绘 dirtyRect 问题；
/// 顶部不再画分隔线，让编辑器区域与状态栏直接贴合。
final class NPStatusBar: NSView {
    private let nameLabel = NPStatusClickLabel()
    private let positionLabel = NSTextField(labelWithString: "")
    private let linesLabel = NSTextField(labelWithString: "")
    private let charsLabel = NSTextField(labelWithString: "")
    private let endingLabel = NPStatusClickLabel()
    private let encodingLabel = NPStatusClickLabel()
    private let languageLabel = NPStatusClickLabel()

    /// 点击编码项时通知外部（标签控制器负责弹出编码列表）
    var onEncodingClick: (() -> Void)?
    /// 点击换行符项时通知外部（主窗口负责弹出换行符列表）
    var onLineEndingClick: (() -> Void)?
    /// 点击语言项时通知外部（主窗口负责弹出语言列表）
    var onLanguageClick: (() -> Void)?
    /// 路径已复制到剪贴板时通知外部（主窗口负责显示「已复制」提示）
    var onPathCopied: (() -> Void)?

    private var infoLabels: [NSTextField] {
        [positionLabel, linesLabel, charsLabel, endingLabel, encodingLabel, languageLabel]
    }

    private let sidePadding: CGFloat = 14
    private let itemGap: CGFloat = 20

    /// 已保存文件的完整路径（点击左侧标签时复制），未保存时为 nil
    private var pathToCopy: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        for label in [nameLabel] + infoLabels {
            label.font = NPUI.font(12.5)
            label.isEditable = false
            label.isSelectable = false
            label.isBordered = false
            label.drawsBackground = false
            label.lineBreakMode = .byTruncatingMiddle
            addSubview(label)
        }
        encodingLabel.toolTip = "点击选择编码"
        encodingLabel.onClick = { [weak self] in self?.onEncodingClick?() }
        endingLabel.toolTip = "点击选择换行符"
        endingLabel.onClick = { [weak self] in self?.onLineEndingClick?() }
        languageLabel.toolTip = "点击选择语言"
        languageLabel.onClick = { [weak self] in self?.onLanguageClick?() }
        nameLabel.isClickEnabled = false
        nameLabel.onClick = { [weak self] in self?.copyPath() }
        applyTheme()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )

        update(name: "未命名", path: nil,
               position: "行 1，列 1",
               lines: "1 行",
               chars: "0 字符",
               ending: "LF",
               encoding: "UTF-8",
               language: "纯文本")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    @objc private func themeChanged() { applyTheme() }

    /// 主题 / 界面缩放变化后刷新配色与字体（字号随缩放因子变化）
    func refreshAppearance() {
        for label in [nameLabel] + infoLabels {
            label.font = NPUI.font(12.5)
        }
        applyTheme()
    }

    private func applyTheme() {
        let palette = NPTheme.palette
        layer?.backgroundColor = palette.statusBackground.cgColor
        // 现代分窗：状态栏是独立圆角窗格
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = palette.statusLine.cgColor
        layer?.masksToBounds = true
        for label in infoLabels {
            label.textColor = palette.statusText
        }
        // 文件名略深一点，便于与右侧统计区分
        nameLabel.textColor = palette.statusNameText
    }

    func update(name: String, path: String?, position: String, lines: String, chars: String,
                ending: String, encoding: String, language: String) {
        pathToCopy = path
        // 未保存只显示文件名；已保存显示完整路径，点击可复制
        nameLabel.stringValue = path ?? name
        nameLabel.toolTip = path.map { $0 + "\n点击复制完整路径" }
        nameLabel.isClickEnabled = path != nil
        positionLabel.stringValue = position
        linesLabel.stringValue = lines
        charsLabel.stringValue = chars
        endingLabel.stringValue = ending
        encodingLabel.stringValue = encoding
        languageLabel.stringValue = language
        relayout()
    }

    /// 复制已保存文件的完整路径，提示由主窗口统一展示。
    private func copyPath() {
        guard let path = pathToCopy else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
        onPathCopied?()
    }

    /// 在当前编码文字上方弹出菜单，点击项与编码项左对齐。
    func popUpEncodingMenu(_ menu: NSMenu) {
        let anchor = NSPoint(x: encodingLabel.frame.minX, y: encodingLabel.frame.maxY + 2)
        menu.popUp(positioning: nil, at: anchor, in: self)
    }

    /// 在当前换行符文字上方弹出菜单，点击项与换行符项左对齐。
    func popUpLineEndingMenu(_ menu: NSMenu) {
        let anchor = NSPoint(x: endingLabel.frame.minX, y: endingLabel.frame.maxY + 2)
        menu.popUp(positioning: nil, at: anchor, in: self)
    }

    /// 在当前语言文字上方弹出菜单，点击项与语言项左对齐。
    func popUpLanguageMenu(_ menu: NSMenu) {
        let anchor = NSPoint(x: languageLabel.frame.minX, y: languageLabel.frame.maxY + 2)
        menu.popUp(positioning: nil, at: anchor, in: self)
    }

    override func layout() {
        super.layout()
        relayout()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout()
    }

    func relayout() {
        let height = bounds.height

        // 右侧统计项从右往左排，保证窗口变窄时仍紧贴右边
        var rightEdge = bounds.width - sidePadding
        for label in infoLabels.reversed() {
            label.sizeToFit()
            let size = label.frame.size
            label.frame = NSRect(
                x: rightEdge - size.width,
                y: (height - size.height) / 2,
                width: size.width,
                height: size.height
            )
            rightEdge -= size.width + itemGap
        }

        // 左侧文件名占据剩余空间，过长时中间截断
        let nameLimit = max(rightEdge - sidePadding - 12, 40)
        nameLabel.sizeToFit()
        let nameWidth = min(nameLabel.frame.width, nameLimit)
        nameLabel.frame = NSRect(
            x: sidePadding,
            y: (height - nameLabel.frame.height) / 2,
            width: nameWidth,
            height: nameLabel.frame.height
        )
    }
}

/// 状态栏里可点击的文字项：悬停显示浅色圆角底与手型光标，点击触发回调。
/// 继承 NSTextField 以复用状态栏现有的 sizeToFit 布局逻辑。
final class NPStatusClickLabel: NSTextField {
    var onClick: (() -> Void)?

    /// 关闭后不显示手型光标、悬停高亮，也不响应点击
    var isClickEnabled = true {
        didSet {
            guard isClickEnabled != oldValue else { return }
            if !isClickEnabled { isHovered = false }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    private var hoverArea: NSTrackingArea?
    private var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            needsDisplay = true
        }
    }

    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        lineBreakMode = .byTruncatingTail
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    override func resetCursorRects() {
        guard isClickEnabled else { return }
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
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
        if isClickEnabled { isHovered = true }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { isHovered = false }
    }

    override func mouseDown(with event: NSEvent) {
        // 不调用 super：避免文本编辑框抢焦点，点击直接触发回调
        guard isClickEnabled else { return }
        onClick?()
    }

    override func draw(_ dirtyRect: NSRect) {
        if isClickEnabled && isHovered {
            NPTheme.palette.hoverHighlight.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: -4, dy: -2), xRadius: 4, yRadius: 4).fill()
        }
        super.draw(dirtyRect)
    }
}
