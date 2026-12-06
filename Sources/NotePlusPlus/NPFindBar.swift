import AppKit
import NotePlusCore

/// 查找/替换栏：浮层圆角卡片。
/// 第一行为「展开替换行 + 查找输入框（内嵌 Aa / W / .* 选项）+ 状态 + 查找全部 + 上一个/下一个 + 关闭」，
/// 第二行为「替换输入框 + 替换 + 全部替换」。
final class FindBarView: NSView, NSTextFieldDelegate {
    private let card = NSView()
    private let disclosureButton = NPHandCursorButton()
    private let queryField = NPFindField(placeholder: "查找", showsOptions: true,
                                        tip: "查找内容：回车跳到下一个匹配")
    private let replaceField = NPFindField(placeholder: "替换", showsOptions: false,
                                          tip: "替换内容：回车替换当前匹配")
    private let statusLabel = NSTextField(labelWithString: "")
    private let selectAllButton = NPHandCursorButton()
    private let prevButton = NPHandCursorButton()
    private let nextButton = NPHandCursorButton()
    private let closeButton = NPHandCursorButton()
    private let replaceButton = NPHandCursorButton(title: "替换", target: nil, action: nil)
    private let replaceAllButton = NPHandCursorButton(title: "全部替换", target: nil, action: nil)

    var onQueryChange: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?
    var onReplace: (() -> Void)?
    var onReplaceAll: (() -> Void)?
    var onSelectAllMatches: (() -> Void)?
    var onClose: (() -> Void)?
    /// 展开/收起替换行后通知外部重新布局
    var onHeightChange: (() -> Void)?

    private(set) var isReplaceVisible = false

    var query: String { queryField.stringValue }
    var replacement: String { replaceField.stringValue }
    var options: FindOptions { queryField.options }

    /// 含卡片外间距的整体高度
    var preferredHeight: CGFloat {
        outerMargin * 2 + cardHeight
    }

    /// 含外间距的卡片宽度：紧凑浮层，贴在编辑器右上角，不铺满整行
    var preferredWidth: CGFloat {
        outerMargin * 2 + cardWidth
    }

    private var cardHeight: CGFloat {
        isReplaceVisible ? padY * 2 + rowHeight * 2 + rowGap : padY * 2 + rowHeight
    }

    /// 卡片内容宽度：容纳「展开 + 输入框 + 状态 + 四个图标」，右侧按钮不挤压
    private let cardWidth: CGFloat = 424

    private let outerMargin: CGFloat = 8
    private let padX: CGFloat = 16
    private let padY: CGFloat = 9
    private let rowHeight: CGFloat = 30
    private let rowGap: CGFloat = 8
    private let iconSize: CGFloat = 22

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        card.wantsLayer = true
        card.layer?.cornerRadius = 10
        card.layer?.borderWidth = 1
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.10
        card.layer?.shadowRadius = 7
        card.layer?.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(card)

        configureIconButton(
            disclosureButton,
            symbol: "chevron.right",
            fallback: "▸",
            tip: "显示替换",
            action: #selector(toggleReplaceRow)
        )
        configureIconButton(
            selectAllButton,
            symbol: "list.bullet.rectangle",
            fallback: "☰",
            tip: "选择全部匹配",
            action: #selector(selectAllTapped)
        )
        configureIconButton(prevButton, symbol: "chevron.left", fallback: "‹", tip: "上一个", action: #selector(prevTapped))
        configureIconButton(nextButton, symbol: "chevron.right", fallback: "›", tip: "下一个", action: #selector(nextTapped))
        configureIconButton(closeButton, symbol: "xmark", fallback: "✕", tip: "关闭查找（esc）", action: #selector(closeTapped))

        statusLabel.font = NPUI.font(12)
        statusLabel.alignment = .right
        statusLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(statusLabel)

        configureTextButton(replaceButton, action: #selector(replaceTapped))
        configureTextButton(replaceAllButton, action: #selector(replaceAllTapped))
        replaceButton.npTooltip = "替换当前匹配"
        replaceAllButton.npTooltip = "替换全部匹配"


        card.addSubview(queryField)
        card.addSubview(replaceField)
        replaceField.isHidden = true
        replaceButton.isHidden = true
        replaceAllButton.isHidden = true

        queryField.onTextChange = { [weak self] in self?.onQueryChange?() }
        queryField.onReturn = { [weak self] in self?.onNext?() }
        replaceField.onReturn = { [weak self] in self?.onReplace?() }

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
        let palette = NPTheme.palette
        card.layer?.backgroundColor = palette.cardBackground.cgColor
        card.layer?.borderColor = palette.cardStroke.cgColor
        statusLabel.textColor = palette.mutedText
        if #available(macOS 11.0, *) {
            for button in [disclosureButton, selectAllButton, prevButton, nextButton, closeButton] {
                button.contentTintColor = palette.iconButtonTint
            }
        }
        // 「全部替换」是查找栏的主操作，用主题强调色填充；「替换」保持中性
        for button in [replaceButton, replaceAllButton] {
            let isPrimary = button === replaceAllButton
            button.layer?.backgroundColor = (isPrimary ? palette.tabSelectedAccent : palette.textButtonFill).cgColor
            button.layer?.borderColor = (isPrimary ? palette.tabSelectedAccent : palette.textButtonStroke).cgColor
            button.contentTintColor = isPrimary ? palette.menuHoverText : palette.textButtonText
        }
        queryField.applyTheme()
        replaceField.applyTheme()
    }

    private func configureIconButton(_ button: NPHandCursorButton, symbol: String, fallback: String, tip: String, action: Selector) {
        button.isBordered = false
        button.bezelStyle = .inline
        button.imagePosition = .imageOnly
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) {
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            button.image = image.withSymbolConfiguration(config) ?? image
        } else {
            button.title = fallback
            button.font = NPUI.font(13)
        }
        if #available(macOS 11.0, *) {
            button.contentTintColor = NPTheme.palette.iconButtonTint
        }
        button.target = self
        button.action = action
        button.npTooltip = tip
        button.translatesAutoresizingMaskIntoConstraints = true
        card.addSubview(button)
    }

    private func configureTextButton(_ button: NPHandCursorButton, action: Selector) {
        button.isBordered = false
        button.bezelStyle = .inline
        button.font = NPUI.font(12)
        button.wantsLayer = true
        button.layer?.cornerRadius = 7
        button.layer?.borderWidth = 1
        button.layer?.backgroundColor = NPTheme.palette.textButtonFill.cgColor
        button.layer?.borderColor = NPTheme.palette.textButtonStroke.cgColor
        button.contentTintColor = NPTheme.palette.textButtonText
        button.hoverCornerRadius = 7
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = true
        card.addSubview(button)
    }

    override func layout() {
        super.layout()
        let margin = outerMargin
        let cardW = max(bounds.width - margin * 2, 300)
        let cardH = cardHeight
        card.frame = NSRect(x: margin, y: margin, width: cardW, height: cardH)

        let row1Y = cardH - padY - rowHeight
        let row2Y = padY
        let iconY = row1Y + (rowHeight - iconSize) / 2
        let buttonHeight: CGFloat = 28
        let buttonY = row2Y + (rowHeight - buttonHeight) / 2

        // 输入框左边界固定，右侧控件从卡片右边缘依次排开
        let disclosureWidth: CGFloat = 20
        disclosureButton.frame = NSRect(x: padX, y: row1Y + (rowHeight - disclosureWidth) / 2,
                                        width: disclosureWidth, height: disclosureWidth)
        let fieldX = disclosureButton.frame.maxX + 8
        let contentRight = cardW - padX

        // 第一行右侧：关闭 / 下一个 / 上一个 / 全选
        closeButton.frame = NSRect(x: contentRight - iconSize, y: iconY, width: iconSize, height: iconSize)
        nextButton.frame = NSRect(x: closeButton.frame.minX - 8 - iconSize, y: iconY, width: iconSize, height: iconSize)
        prevButton.frame = NSRect(x: nextButton.frame.minX - 4 - iconSize, y: iconY, width: iconSize, height: iconSize)
        selectAllButton.frame = NSRect(x: prevButton.frame.minX - 12 - iconSize, y: iconY, width: iconSize, height: iconSize)
        // 计数标签用较矮的行高并居中，否则 NSTextField 会把单行文字画在框顶（看起来偏上）
        let statusHeight: CGFloat = 17
        statusLabel.frame = NSRect(x: selectAllButton.frame.minX - 60,
                                   y: row1Y + (rowHeight - statusHeight) / 2,
                                   width: 52, height: statusHeight)

        let queryRight = statusLabel.frame.minX - 10
        queryField.frame = NSRect(x: fieldX, y: row1Y, width: max(queryRight - fieldX, 120), height: rowHeight)

        // 第二行：替换 / 全部替换 与卡片右边缘对齐，替换框与查找框等宽
        let replaceAllWidth: CGFloat = 92
        let replaceWidth: CGFloat = 64
        replaceAllButton.frame = NSRect(x: contentRight - replaceAllWidth, y: buttonY,
                                        width: replaceAllWidth, height: buttonHeight)
        replaceButton.frame = NSRect(x: replaceAllButton.frame.minX - 8 - replaceWidth, y: buttonY,
                                     width: replaceWidth, height: buttonHeight)
        let replaceRight = replaceButton.frame.minX - 12
        replaceField.frame = NSRect(x: fieldX, y: row2Y, width: max(replaceRight - fieldX, 120), height: rowHeight)
    }

    // MARK: - 对外接口

    func setQuery(_ text: String) {
        queryField.stringValue = text
    }

    func focusQuery() {
        window?.makeFirstResponder(queryField.textField)
    }

    func focusReplacement() {
        window?.makeFirstResponder(replaceField.textField)
    }

    func setMatchCount(_ count: Int, index: Int? = nil) {
        if count == 0 {
            // 无匹配（含查找框为空）时也展示占位文案，避免右侧留一块空白
            statusLabel.stringValue = "无结果"
            statusLabel.npTooltip = query.isEmpty ? "请输入查找内容" : "没有找到匹配项"
        } else if let index {
            statusLabel.stringValue = "\(index) / \(count)"
            statusLabel.npTooltip = "当前第 \(index) 个匹配，共 \(count) 个"
        } else {
            statusLabel.stringValue = "\(count) 处"
            statusLabel.npTooltip = "共 \(count) 个匹配"
        }
    }

    func setStatus(_ text: String) {
        statusLabel.stringValue = text
        statusLabel.npTooltip = text.isEmpty ? nil : text
    }

    func setReplaceVisible(_ visible: Bool) {        guard isReplaceVisible != visible else { return }
        isReplaceVisible = visible
        replaceField.isHidden = !visible
        replaceButton.isHidden = !visible
        replaceAllButton.isHidden = !visible
        if let image = NSImage(systemSymbolName: visible ? "chevron.down" : "chevron.right",
                               accessibilityDescription: visible ? "隐藏替换" : "显示替换") {
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            disclosureButton.image = image.withSymbolConfiguration(config) ?? image
        }
        disclosureButton.npTooltip = visible ? "隐藏替换" : "显示替换"
        needsLayout = true
        onHeightChange?()
    }

    @objc private func toggleReplaceRow() {
        setReplaceVisible(!isReplaceVisible)
        if isReplaceVisible { focusReplacement() }
    }

    @objc private func selectAllTapped() { onSelectAllMatches?() }
    @objc private func prevTapped() { onPrev?() }
    @objc private func nextTapped() { onNext?() }
    @objc private func replaceTapped() { onReplace?() }
    @objc private func replaceAllTapped() { onReplaceAll?() }
    @objc private func closeTapped() { onClose?() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onNext?()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onClose?()
            return true
        }
        return false
    }
}

/// 圆角浅灰输入框，可在右侧内嵌选项切换按钮。
final class NPFindField: NSView, NSTextFieldDelegate {
    let textField = NSTextField()
    var onTextChange: (() -> Void)?
    var onReturn: (() -> Void)?

    private var chips: [NPFindChip] = []
    private let showsOptions: Bool

    var stringValue: String {
        get { textField.stringValue }
        set { textField.stringValue = newValue }
    }

    var options: FindOptions {
        var opts: FindOptions = []
        for chip in chips where chip.isOn {
            switch chip.kind {
            case .caseSensitive: opts.insert(.caseSensitive)
            case .wholeWord: opts.insert(.wholeWord)
            case .regularExpression: opts.insert(.regularExpression)
            }
        }
        return opts
    }

    init(placeholder: String, showsOptions: Bool, tip: String? = nil) {
        self.showsOptions = showsOptions
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1

        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = NPUI.font(12.5)
        textField.placeholderString = placeholder
        textField.delegate = self
        textField.cell?.usesSingleLineMode = true
        // 提示同时挂在容器与内部 NSTextField：鼠标命中的是后者
        textField.npTooltip = tip
        npTooltip = tip
        addSubview(textField)

        if showsOptions {
            chips = [
                NPFindChip(title: "Aa", kind: .caseSensitive, tip: "区分大小写", width: 26),
                NPFindChip(title: "W", kind: .wholeWord, tip: "全字匹配", width: 20),
                NPFindChip(title: ".*", kind: .regularExpression, tip: "正则表达式", width: 24)
            ]
            for chip in chips {
                chip.onChange = { [weak self] in self?.onTextChange?() }
                addSubview(chip)
            }
        }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    /// 按当前主题刷新输入框与内嵌选项配色
    func applyTheme() {
        let palette = NPTheme.palette
        layer?.backgroundColor = palette.fieldBackground.cgColor
        layer?.borderColor = palette.fieldStroke.cgColor
        textField.textColor = palette.fieldText
        for chip in chips {
            chip.applyTheme()
        }
    }

    override func layout() {
        super.layout()
        let chipHeight: CGFloat = 20
        var right = bounds.width - 8
        for chip in chips.reversed() {
            let width = chip.chipWidth
            chip.frame = NSRect(x: right - width, y: (bounds.height - chipHeight) / 2, width: width, height: chipHeight)
            right -= width + 2
        }
        let textLeft: CGFloat = 10
        let textRight = chips.isEmpty ? bounds.width - 10 : right - 4
        textField.frame = NSRect(x: textLeft, y: (bounds.height - 18) / 2,
                                 width: max(textRight - textLeft, 40), height: 18)
    }

    @objc private func textChanged() {
        onTextChange?()
    }

    func controlTextDidChange(_ obj: Notification) {
        onTextChange?()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onReturn?()
            return true
        }
        return false
    }
}

/// 输入框内的小选项开关（Aa / W / .*），选中时底色与文字变为紫色。
enum NPFindChipKind {
    case caseSensitive
    case wholeWord
    case regularExpression
}

final class NPFindChip: NPHandCursorButton {
    let kind: NPFindChipKind
    let chipWidth: CGFloat
    var onChange: (() -> Void)?

    /// 已开启时的文字 / 底色 / 悬停底色（跟随主题）
    private var onColor: NSColor {
        NPTheme.palette.isDark
            ? NSColor(calibratedRed: 0.741, green: 0.686, blue: 1.0, alpha: 1)
            : NSColor(calibratedRed: 0.427, green: 0.310, blue: 0.847, alpha: 1)
    }
    private var onFill: NSColor {
        NPTheme.palette.isDark
            ? NSColor(calibratedRed: 0.286, green: 0.251, blue: 0.435, alpha: 1)
            : NSColor(calibratedRed: 0.894, green: 0.855, blue: 1.0, alpha: 1)
    }
    /// 已开启时的悬停底色：在 onFill 上加深一点，保持"开启"状态可辨识
    private var onHoverFill: NSColor {
        NPTheme.palette.isDark
            ? NSColor(calibratedRed: 0.353, green: 0.310, blue: 0.525, alpha: 1)
            : NSColor(calibratedRed: 0.851, green: 0.800, blue: 1.0, alpha: 1)
    }

    init(title: String, kind: NPFindChipKind, tip: String, width: CGFloat) {
        self.kind = kind
        self.chipWidth = width
        super.init(frame: .zero)
        self.title = title
        setButtonType(.toggle)
        isBordered = false
        bezelStyle = .inline
        font = NPUI.font(11.5, .semibold)
        npTooltip = tip
        wantsLayer = true
        layer?.cornerRadius = 4
        target = self
        action = #selector(toggled)
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    var isOn: Bool { state == .on }

    @objc private func toggled() {
        refreshAppearance()
        onChange?()
    }

    /// 主题切换后刷新
    func applyTheme() {
        refreshAppearance()
    }

    private func refreshAppearance() {
        let color = isOn ? onColor : NPTheme.palette.mutedText
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .foregroundColor: color,
                .font: NPUI.font(11.5, .semibold)
            ]
        )
        layer?.backgroundColor = (isOn ? onFill : NSColor.clear).cgColor
        hoverHighlightColor = isOn ? onHoverFill : nil
        hoverCornerRadius = 4
    }
}
