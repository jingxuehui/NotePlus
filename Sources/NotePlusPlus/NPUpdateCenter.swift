import AppKit
import NotePlusCore

/// 更新中心：仿 NotePlus-Plus 桌面端（Tauri 版 `UpdateCenter.vue`）的更新弹窗。
///
/// 覆盖在主窗口内容之上（半透明遮罩 + 居中卡片），结构：
/// 标题「更新中心」+ 可用更新徽标 + 关闭 → 分页「NotePlus+ / 更新日志」→
/// 可滚动正文（版本状态、更新说明、历史版本、各版本日志）→ 底部操作（忽略 / 打开下载页 / 下载并更新）。
final class NPUpdateCenterView: NSView {
    /// 关闭（点 ×、按 Esc、点遮罩空白处）
    var onClose: (() -> Void)?
    /// 拉取到发布列表后回调，外层据此点亮标题栏按钮
    var onReleasesChanged: (([NPUpdater.Release]) -> Void)?

    private enum Tab { case app, changelog }

    private enum Metric {
        static let cardWidth: CGFloat = 700
        static let headerHeight: CGFloat = 66
        static let tabsHeight: CGFloat = 44
        static let footerHeight: CGFloat = 60
        static let padding: CGFloat = 22
        static let radius: CGFloat = 12
    }

    // MARK: - 骨架

    private let dimView = NSView()
    /// 阴影容器：卡片自身要 masksToBounds 裁圆角，阴影放在外层
    private let cardShadow = NSView()
    private let card = NPUpdateCardView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "更新中心")
    /// 标题下方的小字：当前版本 + 更新源，给头部补充一点信息层次
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private let closeButton = NPHandCursorButton()
    private let headerLine = NSView()
    private let tabUnderline = NSView()
    private let appTab = NPUpdateTabButton(title: "NotePlus+")
    private let logTab = NPUpdateTabButton(title: "更新日志")
    private let scroll = NSScrollView()
    private let document = NPFlippedView()
    private let footer = NSView()
    private let footerLine = NSView()
    private let footerHint = NSTextField(labelWithString: "")
    private let ignoreButton = NPPillButton()
    private let pageButton = NPPillButton()
    private let primaryButton = NPPillButton()
    private let progressBar = NSProgressIndicator()
    private let progressLabel = NSTextField(labelWithString: "")

    // MARK: - 状态

    private var tab: Tab = .app
    /// 当前更新源（Gitee / GitHub，选择写回会话）
    private var source: NPUpdateSource = NPUpdateSource(rawValue: SessionStore.shared.updateSource) ?? .gitee
    private var releases: [NPUpdater.Release] = []
    private var isLoading = false
    private var loadError = ""
    private var expandedTags: Set<String> = []
    private var historyOpen = false
    private var logVisibleCount = 5
    private var downloading = false
    private var progress: Double = 0
    private var downloadedURL: URL?

    private var ignoredTag: String? { SessionStore.shared.ignoredUpdateVersion }
    private var currentVersion: String { NPUpdater.currentVersion }
    /// 最新正式版（没有正式版时取最新一条）
    private var newest: NPUpdater.Release? {
        releases.first { !$0.isPrerelease } ?? releases.first
    }
    private var hasUpdate: Bool {
        guard let newest else { return false }
        return NPUpdater.isNewer(newest.version, than: currentVersion) && newest.tag != ignoredTag
    }

    // MARK: - 初始化

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        buildCard()
        applyDim()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func buildCard() {
        dimView.wantsLayer = true
        addSubview(dimView)
        cardShadow.wantsLayer = true
        addSubview(cardShadow)
        cardShadow.addSubview(card)

        card.wantsLayer = true
        card.layer?.cornerRadius = NPUI.scaled(Metric.radius + 2)
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        card.layer?.borderWidth = 1

        // 卡片阴影：大范围低透明度，营造浮层质感
        cardShadow.layer?.shadowColor = NSColor.black.cgColor
        cardShadow.layer?.shadowOpacity = 0.32
        cardShadow.layer?.shadowRadius = NPUI.scaled(34)
        cardShadow.layer?.shadowOffset = CGSize(width: 0, height: NPUI.scaled(-12))

        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        if iconView.image == nil {
            iconView.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
            iconView.contentTintColor = NPTheme.palette.tabSelectedAccent
        }

        titleLabel.font = NPUI.font(15.5, .semibold)
        subtitleLabel.font = NPUI.font(11)
        subtitleLabel.textColor = NPTheme.palette.mutedText
        badgeLabel.cell = NPUpdatePillCell(textCell: "")
        badgeLabel.font = NPUI.font(10.5, .medium)
        badgeLabel.alignment = .center
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.cornerRadius = NPUI.scaled(8)

        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: NPUI.scaled(11), weight: .medium))
        closeButton.imageScaling = .scaleProportionallyDown
        closeButton.hoverCornerRadius = NPUI.scaled(14)
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.npTooltip = "关闭"

        headerLine.wantsLayer = true

        appTab.onSelect = { [weak self] in self?.select(tab: .app) }
        logTab.onSelect = { [weak self] in self?.select(tab: .changelog) }

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = document

        footer.wantsLayer = true
        footerLine.wantsLayer = true

        configureFooterButton(ignoreButton, title: "忽略此版本", role: .ghost)
        configureFooterButton(pageButton, title: "打开下载页", role: .neutral)
        configureFooterButton(primaryButton, title: "下载并更新", role: .primary)
        ignoreButton.onSelect = { [weak self] in self?.ignoreCurrent() }
        pageButton.onSelect = { [weak self] in self?.openDownloadPage() }
        primaryButton.onSelect = { [weak self] in self?.primaryAction() }

        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.controlSize = .small
        progressLabel.font = NPUI.font(11.5)
        footerHint.font = NPUI.font(11)
        footerHint.textColor = NPTheme.palette.mutedText
        footerHint.lineBreakMode = .byTruncatingTail

        tabUnderline.wantsLayer = true
        tabUnderline.layer?.cornerRadius = 1
        for view in [iconView, titleLabel, subtitleLabel, badgeLabel, closeButton, headerLine,
                     appTab, logTab, tabUnderline, scroll, footer, footerLine] {
            card.addSubview(view)
        }
        // 底部按钮与下载进度都挂在 footer 上，随底栏一起显隐
        for view in [footerHint, ignoreButton, pageButton, primaryButton, progressBar, progressLabel] {
            footer.addSubview(view)
        }
        applyPalette()
    }

    private enum ButtonRole { case ghost, neutral, primary }

    private func configureFooterButton(_ button: NPPillButton, title: String, role: ButtonRole) {
        button.font = NPUI.font(12)
        button.title = title
        button.isNeutral = role == .neutral
        button.isOn = role == .primary
    }

    // MARK: - 主题

    @objc private func themeChanged() {
        applyPalette()
        render()
    }

    private func applyPalette() {
        let palette = NPTheme.palette
        card.layer?.backgroundColor = palette.cardBackground.cgColor
        card.layer?.borderColor = palette.cardStroke.cgColor
        titleLabel.textColor = palette.fieldText
        subtitleLabel.textColor = palette.mutedText
        closeButton.contentTintColor = palette.mutedText
        headerLine.layer?.backgroundColor = palette.cardStroke.cgColor
        footerLine.layer?.backgroundColor = palette.cardStroke.cgColor
        footer.layer?.backgroundColor = palette.cardBackground.cgColor
        progressLabel.textColor = palette.mutedText
        footerHint.textColor = palette.mutedText
        badgeLabel.textColor = palette.tabSelectedAccent
        badgeLabel.layer?.backgroundColor = palette.tabSelectedAccent.withAlphaComponent(0.13).cgColor
        appTab.isOn = tab == .app
        logTab.isOn = tab == .changelog
        tabUnderline.layer?.backgroundColor = palette.tabSelectedAccent.cgColor
        needsDisplay = true
    }

    // MARK: - 打开 / 刷新

    /// 打开时调用：先渲染「正在检查更新」，再拉发布列表
    func load() {
        guard !isLoading else { return }
        isLoading = true
        loadError = ""
        render()
        NPUpdater.shared.fetchReleases(from: source) { [weak self] result in
            guard let self else { return }
            self.isLoading = false
            switch result {
            case .success(let list):
                self.releases = list
                self.loadError = ""
            case .failure(let error):
                self.loadError = error.localizedDescription
            }
            self.render()
            self.onReleasesChanged?(self.releases)
        }
    }

    private func select(tab newTab: Tab) {
        guard newTab != tab else { return }
        tab = newTab
        applyPalette()
        render()
    }

    /// 打开时的淡入，避免弹层生硬地跳出来
    func animateIn() {
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    // MARK: - 布局

    private var cardWidth: CGFloat {
        min(NPUI.scaled(Metric.cardWidth), max(bounds.width - NPUI.scaled(60), NPUI.scaled(320)))
    }

    private var contentWidth: CGFloat { cardWidth - NPUI.scaled(Metric.padding) * 2 }

    override func layout() {
        super.layout()
        applyDim()
        dimView.frame = bounds
        guard cardShadow.superview === self else { return }
        let inset = max(NPUI.scaled(24), (bounds.height - NPUI.scaled(720)) / 2)
        let width = cardWidth
        let headerHeight = NPUI.scaled(Metric.headerHeight)
        let tabsHeight = NPUI.scaled(Metric.tabsHeight)
        let footerHeight = tab == .app ? NPUI.scaled(Metric.footerHeight) : 0

        let chrome = headerHeight + tabsHeight + footerHeight
        let natural = max(document.frame.height, 1)
        let maxCard = max(bounds.height - inset * 2, NPUI.scaled(240))
        let bodyHeight = min(natural, max(maxCard - chrome, NPUI.scaled(120)))
        let cardHeight = min(chrome + bodyHeight, maxCard)

        cardShadow.frame = NSRect(x: (bounds.width - width) / 2, y: bounds.maxY - inset - cardHeight,
                                  width: width, height: cardHeight)
        card.frame = cardShadow.bounds

        let iconSide = NPUI.scaled(30)
        let headerPad = NPUI.scaled(Metric.padding)
        iconView.frame = NSRect(x: headerPad, y: (headerHeight - iconSide) / 2,
                                width: iconSide, height: iconSide)

        titleLabel.sizeToFit()
        subtitleLabel.sizeToFit()
        let textX = iconView.frame.maxX + NPUI.scaled(11)
        let stackHeight = titleLabel.frame.height + NPUI.scaled(1) + subtitleLabel.frame.height
        let stackTop = (headerHeight - stackHeight) / 2
        titleLabel.frame.origin = NSPoint(x: textX, y: stackTop)
        subtitleLabel.frame.origin = NSPoint(x: textX, y: titleLabel.frame.maxY + NPUI.scaled(1))
        var badgeX = titleLabel.frame.maxX + NPUI.scaled(9)
        if !badgeLabel.isHidden {
            let badgeWidth = max(badgeLabel.intrinsicContentSize.width + NPUI.scaled(16), NPUI.scaled(24))
            badgeLabel.frame = NSRect(x: badgeX,
                                      y: titleLabel.frame.midY - NPUI.scaled(9),
                                      width: badgeWidth, height: NPUI.scaled(18))
            badgeX += badgeWidth
        }
        let closeSide = NPUI.scaled(28)
        closeButton.frame = NSRect(x: width - headerPad + NPUI.scaled(4) - closeSide,
                                   y: (headerHeight - closeSide) / 2, width: closeSide, height: closeSide)
        headerLine.frame = NSRect(x: 0, y: headerHeight - 1, width: width, height: 1)

        let tabHeight = NPUI.scaled(36)
        let tabY = headerHeight + (tabsHeight - tabHeight) / 2
        var tabX = headerPad - NPUI.scaled(10)
        for (button, badge) in [(appTab, hasUpdate ? 1 : 0), (logTab, 0)] {
            button.badge = badge
            let tabWidth = button.preferredWidth()
            button.frame = NSRect(x: tabX, y: tabY, width: tabWidth, height: tabHeight)
            if (button === appTab && tab == .app) || (button === logTab && tab == .changelog) {
                let textWidth = NSAttributedString(string: button.title,
                                                   attributes: [.font: NPUI.font(13, .medium)]).size().width
                let textX = tabX + (tabWidth - textWidth - (button.badge > 0 ? NPUI.scaled(24) : 0)) / 2
                tabUnderline.frame = NSRect(x: textX - NPUI.scaled(3),
                                            y: tabY + tabHeight - NPUI.scaled(9),
                                            width: textWidth + NPUI.scaled(6), height: NPUI.scaled(2.5))
            }
            tabX += tabWidth
        }

        scroll.frame = NSRect(x: NPUI.scaled(Metric.padding), y: headerHeight + tabsHeight,
                              width: contentWidth, height: bodyHeight)
        document.frame = NSRect(x: 0, y: 0, width: contentWidth, height: natural)

        footer.isHidden = tab != .app
        footer.frame = NSRect(x: 0, y: headerHeight + tabsHeight + bodyHeight, width: width, height: footerHeight)
        footerLine.frame = NSRect(x: 0, y: footer.frame.minY, width: width, height: 1)
        layoutFooter()
    }

    private func layoutFooter() {
        guard tab == .app else { return }
        let side = NPUI.scaled(Metric.padding)
        let height = NPUI.scaled(28)
        let y = (NPUI.scaled(Metric.footerHeight) - height) / 2
        var right = cardWidth - side

        // 下载中：进度条 + 百分比顶替主按钮的位置
        if downloading {
            progressBar.isHidden = false
            progressLabel.isHidden = false
            progressLabel.stringValue = "\(Int(progress * 100))%"
            progressLabel.sizeToFit()
            let trackWidth = NPUI.scaled(130)
            let blockWidth = trackWidth + NPUI.scaled(8) + progressLabel.frame.width
            let blockX = right - blockWidth
            progressBar.frame = NSRect(x: blockX, y: y + (height - NPUI.scaled(6)) / 2,
                                       width: trackWidth, height: NPUI.scaled(6))
            progressLabel.frame.origin = NSPoint(x: blockX + trackWidth + NPUI.scaled(8),
                                                 y: y + (height - progressLabel.frame.height) / 2)
            right = blockX - NPUI.scaled(12)
        } else {
            progressBar.isHidden = true
            progressLabel.isHidden = true
        }

        primaryButton.isHidden = !hasUpdate || downloading
        ignoreButton.isHidden = !hasUpdate
        pageButton.isHidden = false
        if downloadedURL != nil {
            primaryButton.title = "打开安装镜像"
            primaryButton.isDisabled = false
        } else if newest?.dmgURL == nil {
            primaryButton.title = "前往下载"
            primaryButton.isDisabled = false
        } else {
            primaryButton.title = "下载并更新"
            primaryButton.isDisabled = false
        }

        // 从右往左依次摆：主按钮 → 打开下载页 → 忽略此版本
        for button in [primaryButton, pageButton, ignoreButton] where !button.isHidden {
            let width = footerButtonWidth(button)
            button.frame = NSRect(x: right - width, y: y, width: width, height: height)
            right -= width + NPUI.scaled(8)
        }

        // 左侧留白处补一条说明，避免底栏显得空旷
        if downloading {
            footerHint.stringValue = "正在下载，完成后自动替换应用并重启。"
        } else if downloadedURL != nil {
            footerHint.stringValue = "自动安装未启动，可打开镜像手动安装。"
        } else if hasUpdate, let newest {
            footerHint.stringValue = NPAppInstaller.isAvailable
                ? "最新版 \(newest.tag) · 下载后自动重启完成更新"
                : "最新版 \(newest.tag) · 先安装到「应用程序」才能一键更新"
        } else {
            footerHint.stringValue = "打开更新中心时才会检查新版本"
        }
        footerHint.sizeToFit()
        let hintHeight = footerHint.frame.height
        footerHint.frame = NSRect(x: side,
                                  y: (NPUI.scaled(Metric.footerHeight) - hintHeight) / 2,
                                  width: max(min(footerHint.frame.width, right - side - NPUI.scaled(10)), 0),
                                  height: hintHeight)
    }

    private func footerButtonWidth(_ button: NPPillButton) -> CGFloat {
        let textWidth = NSAttributedString(string: button.title, attributes: [.font: NPUI.font(12)]).size().width
        return max(textWidth + NPUI.scaled(24), NPUI.scaled(66))
    }

    // MARK: - 渲染

    private func render() {
        applyPalette()
        subtitleLabel.stringValue = "当前版本 \(currentVersion) · \(source.title)"
        subtitleLabel.sizeToFit()
        badgeLabel.isHidden = !hasUpdate
        badgeLabel.stringValue = hasUpdate ? "1 项可用更新" : ""
        rebuildBody()
        layoutSubtreeIfNeeded()
        needsLayout = true
    }

    private func rebuildBody() {
        document.subviews.forEach { $0.removeFromSuperview() }
        let width = contentWidth
        var y: CGFloat = NPUI.scaled(18)
        switch tab {
        case .app:
            y = buildAppPanel(width: width, startY: y)
        case .changelog:
            y = buildChangelogPanel(width: width, startY: y)
        }
        document.frame = NSRect(x: 0, y: 0, width: width, height: max(y + NPUI.scaled(16), 1))
    }

    // MARK: - NotePlus+ 分页

    private func buildAppPanel(width: CGFloat, startY: CGFloat) -> CGFloat {
        let palette = NPTheme.palette
        var y = startY

        if !loadError.isEmpty && releases.isEmpty {
            y = appendLabel("获取失败：\(loadError)", size: 12.5, weight: .regular,
                            color: palette.mutedText, width: width, y: y)
            let retry = makeLink("重试") { [weak self] in self?.load() }
            place(retry, x: 0, y: y + NPUI.scaled(2))
            return y + NPUI.scaled(24)
        }

        if releases.isEmpty {
            if isLoading {
                let spinner = makeSpinner()
                place(spinner, x: 0, y: y + NPUI.scaled(1))
                y = appendLabel("正在检查更新…", size: 12.5, weight: .regular,
                                color: palette.mutedText, width: width - NPUI.scaled(22),
                                x: NPUI.scaled(22), y: y)
            } else {
                y = appendLabel("暂无发布记录。", size: 12.5, weight: .regular,
                                color: palette.mutedText, width: width, y: y)
            }
            return y
        }

        // 状态行
        if hasUpdate, let newest {
            y = appendLabel("NotePlus+ \(newest.tag) 已发布，当前版本为 \(currentVersion)。",
                            size: 13, weight: .regular, color: palette.fieldText, width: width, y: y)
            if newest.isPrerelease {
                let tag = makeBadge("预览版", accent: true)
                place(tag, x: 0, y: y + NPUI.scaled(2))
                y += NPUI.scaled(24)
            }
        } else if let ignored = ignoredTag {
            y = appendLabel("已忽略 NotePlus+ \(ignored)。", size: 13, weight: .regular,
                            color: palette.mutedText, width: width, y: y)
            let link = makeLink("不再忽略") { [weak self] in self?.restoreIgnored() }
            place(link, x: 0, y: y + NPUI.scaled(2))
            y += NPUI.scaled(24)
        } else {
            y = appendLabel("NotePlus+ 已是最新版本 (\(currentVersion))。", size: 13, weight: .regular,
                            color: palette.mutedText, width: width, y: y)
        }

        // 更新说明：只有存在待更新版本时才展开，放进带描边的分组卡片
        let notes = hasUpdate ? (newest?.notes ?? "") : ""
        let blocks = Self.blocks(from: notes)
        if blocks.isEmpty {
            y = appendLabel("详见发布页。", size: 12.5, weight: .regular,
                            color: palette.mutedText, width: width, y: y)
        } else {
            y += NPUI.scaled(8)
            let caption = NSTextField(labelWithString: "更新说明")
            caption.font = NPUI.font(11.5, .medium)
            caption.textColor = palette.mutedText
            caption.sizeToFit()
            caption.frame.origin = NSPoint(x: 0, y: y)
            document.addSubview(caption)
            y += caption.frame.height + NPUI.scaled(7)

            let panel = makePanel()
            let innerPad = NPUI.scaled(16)
            let innerY = appendBlocks(blocks, width: width - innerPad * 2, x: innerPad,
                                      y: NPUI.scaled(12), in: panel)
            panel.frame = NSRect(x: 0, y: y, width: width, height: innerY + NPUI.scaled(10))
            document.addSubview(panel)
            y += panel.frame.height + NPUI.scaled(12)
        }

        if isLoading {
            let spinner = makeSpinner()
            place(spinner, x: 0, y: y + NPUI.scaled(4))
            y = appendLabel("正在检查更新…", size: 12, weight: .regular, color: palette.mutedText,
                            width: width - NPUI.scaled(22), x: NPUI.scaled(22), y: y + NPUI.scaled(3))
        }

        // 下载状态
        if downloading {
            y = appendLabel("下载中… \(Int(progress * 100))%", size: 12.5, weight: .regular,
                            color: palette.tabSelectedAccent, width: width, y: y + NPUI.scaled(4))
        } else if let url = downloadedURL {
            y = appendLabel("已下载到「下载」文件夹：\(url.lastPathComponent)", size: 12.5, weight: .regular,
                            color: palette.mutedText, width: width, y: y + NPUI.scaled(4))
        }

        // 历史版本
        if releases.count > 1 {
            y += NPUI.scaled(6)
            y = buildHistory(width: width, startY: y)
        }
        return y
    }

    private func buildHistory(width: CGFloat, startY: CGFloat) -> CGFloat {
        let palette = NPTheme.palette
        var y = startY
        // 与上方更新说明之间拉一条分割线
        let divider = NSView(frame: NSRect(x: 0, y: y, width: width, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = palette.cardStroke.cgColor
        document.addSubview(divider)
        y += NPUI.scaled(12)
        let headerHeight = NPUI.scaled(30)
        let row = NPUpdateClickRow()
        row.drawsCard = false
        row.showsHover = false
        row.frame = NSRect(x: 0, y: y, width: width, height: headerHeight)
        let label = NSTextField(labelWithString: "历史版本")
        label.font = NPUI.font(12.5, .semibold)
        label.textColor = palette.fieldText
        label.sizeToFit()
        label.frame.origin = NSPoint(x: NPUI.scaled(2), y: (headerHeight - label.frame.height) / 2)
        row.addSubview(label)
        // 箭头放在行尾，作为展开/收起的提示
        let chevron = makeChevron(historyOpen ? "chevron.down" : "chevron.right", color: palette.mutedText)
        chevron.frame.origin = NSPoint(x: width - NPUI.scaled(4) - chevron.frame.width,
                                       y: (headerHeight - chevron.frame.height) / 2)
        row.addSubview(chevron)
        row.onClick = { [weak self] in
            guard let self else { return }
            self.historyOpen.toggle()
            self.render()
        }
        document.addSubview(row)
        y += headerHeight

        guard historyOpen else { return y }

        y = appendLabel("回退到旧版本前请先备份数据；旧版本可能无法读取新版本创建的数据或凭据。",
                        size: 11.5, weight: .regular, color: palette.mutedText,
                        width: width, x: NPUI.scaled(2), y: y, gap: 10)
        let older = Array(releases.dropFirst()).prefix(5)
        for release in older {
            let height = NPUI.scaled(44)
            let line = NPUpdateClickRow()
            line.frame = NSRect(x: 0, y: y, width: width, height: height)
            let pad = NPUI.scaled(14)
            let tag = makeBadge(release.tag, accent: false)
            place(tag, x: pad, y: (height - NPUI.scaled(20)) / 2, in: line)
            let date = NSTextField(labelWithString: Self.dateText(release.publishedAt, fallback: release.tag))
            date.font = NPUI.font(11.5)
            date.textColor = palette.mutedText
            date.sizeToFit()
            date.frame.origin = NSPoint(x: tag.frame.maxX + NPUI.scaled(10),
                                        y: (height - date.frame.height) / 2)
            line.addSubview(date)
            let open = makeLink("打开下载页") { NSWorkspace.shared.open(release.pageURL) }
            place(open, x: width - pad - open.frame.width,
                  y: (height - open.frame.height) / 2, in: line)
            line.onClick = { NSWorkspace.shared.open(release.pageURL) }
            document.addSubview(line)
            y += height + NPUI.scaled(8)
        }
        return y
    }

    // MARK: - 更新日志分页

    private func buildChangelogPanel(width: CGFloat, startY: CGFloat) -> CGFloat {
        let palette = NPTheme.palette
        var y = startY

        if releases.isEmpty {
            if isLoading {
                let spinner = makeSpinner()
                place(spinner, x: 0, y: y + NPUI.scaled(1))
                y = appendLabel("正在加载更新日志…", size: 12.5, weight: .regular,
                                color: palette.mutedText, width: width - NPUI.scaled(22),
                                x: NPUI.scaled(22), y: y)
            } else if !loadError.isEmpty {
                y = appendLabel("获取失败：\(loadError)", size: 12.5, weight: .regular,
                                color: palette.mutedText, width: width, y: y)
                let retry = makeLink("重试") { [weak self] in self?.load() }
                place(retry, x: 0, y: y + NPUI.scaled(2))
                y += NPUI.scaled(24)
            } else {
                y = appendLabel("暂无发布记录。", size: 12.5, weight: .regular,
                                color: palette.mutedText, width: width, y: y)
            }
            return y
        }

        // 整块日志区共用一个外层描边容器：信息头 + 版本行 + 加载更多都在里面
        let actions: [(String, Bool, () -> Void)] = [
            ("在官网查看", false, { [weak self] in
                guard let self else { return }
                NSWorkspace.shared.open(self.source.repoURL)
            }),
            ("检查更新", false, { [weak self] in self?.load() }),
            ("GitHub", source == .github, { [weak self] in self?.select(source: .github) }),
            ("Gitee", source == .gitee, { [weak self] in self?.select(source: .gitee) })
        ]
        var actionButtons: [(button: NPPillButton, width: CGFloat)] = []
        for (title, active, action) in actions {
            let button = NPPillButton()
            button.font = NPUI.font(12)
            button.title = title
            button.isNeutral = !active
            button.isOn = active
            button.onSelect = action
            actionButtons.append((button, footerButtonWidth(button)))
        }
        let pad = NPUI.scaled(16)
        let innerWidth = width - pad * 2
        let actionsWidth = actionButtons.reduce(0) { $0 + $1.width }
            + CGFloat(max(actionButtons.count - 1, 0)) * NPUI.scaled(6)
        // 容器变窄时按钮会挤到文案上，改成第二行右对齐
        let stacked = actionsWidth > innerWidth - NPUI.scaled(190)
        let headerHeight = stacked ? NPUI.scaled(100) : NPUI.scaled(62)

        let outer = makePanel(radius: 12, fill: palette.fieldBackground)
        var innerY = pad

        let headTitle = NSTextField(labelWithString: "更新日志")
        headTitle.font = NPUI.font(13.5, .semibold)
        headTitle.textColor = palette.fieldText
        headTitle.sizeToFit()
        headTitle.frame.origin = NSPoint(x: pad, y: innerY + NPUI.scaled(1))
        outer.addSubview(headTitle)

        let countLabel = makePillLabel("共 \(releases.count) 个版本",
                                       font: NPUI.font(10.5, .medium),
                                       color: palette.mutedText)
        countLabel.wantsLayer = true
        countLabel.layer?.cornerRadius = NPUI.scaled(9)
        countLabel.layer?.backgroundColor = palette.cardBackground.cgColor
        countLabel.sizeToFit()
        countLabel.frame = NSRect(x: headTitle.frame.maxX + NPUI.scaled(8),
                                  y: headTitle.frame.midY - NPUI.scaled(9),
                                  width: countLabel.frame.width + NPUI.scaled(14), height: NPUI.scaled(18))
        outer.addSubview(countLabel)

        let desc = NSTextField(labelWithString: "查看各版本的更新内容，展开可读全文。")
        desc.font = NPUI.font(11.5)
        desc.textColor = palette.mutedText
        desc.lineBreakMode = .byTruncatingTail
        desc.sizeToFit()
        // 右侧按钮占位时要收窄，避免文字压到按钮上
        let descLimit = width - pad * 2 - (stacked ? 0 : actionsWidth + NPUI.scaled(14))
        desc.frame.size.width = min(desc.frame.width, max(descLimit, NPUI.scaled(120)))
        desc.frame.origin = NSPoint(x: pad, y: headTitle.frame.maxY + NPUI.scaled(4))
        outer.addSubview(desc)

        // 右上：更新源切换 + 检查更新 + 在官网查看（从右往左摆）
        var buttonX = width - pad
        let buttonY = stacked ? innerY + headerHeight - NPUI.scaled(26 + 10)
                               : innerY + (headerHeight - NPUI.scaled(26)) / 2
        for (button, buttonWidth) in actionButtons {
            buttonX -= buttonWidth
            button.frame = NSRect(x: buttonX, y: buttonY,
                                  width: buttonWidth, height: NPUI.scaled(26))
            outer.addSubview(button)
            buttonX -= NPUI.scaled(6)
        }
        innerY += headerHeight

        for release in releases.prefix(logVisibleCount) {
            innerY = buildLogRow(release, width: innerWidth, x: pad,
                                 startY: innerY, in: outer)
        }
        if releases.count > logVisibleCount {
            let more = NPPillButton()
            more.font = NPUI.font(12)
            more.title = "加载更多"
            more.alignment = .center
            more.isNeutral = true
            more.layer?.cornerRadius = NPUI.scaled(9)
            more.onSelect = { [weak self] in
                guard let self else { return }
                self.logVisibleCount += 5
                self.render()
            }
            more.frame = NSRect(x: pad, y: innerY, width: innerWidth, height: NPUI.scaled(40))
            outer.addSubview(more)
            innerY += NPUI.scaled(40)
        }

        outer.frame = NSRect(x: 0, y: y, width: width, height: innerY + pad)
        document.addSubview(outer)
        return outer.frame.maxY
    }

    private func buildLogRow(_ release: NPUpdater.Release, width: CGFloat, x: CGFloat,
                             startY: CGFloat, in parent: NSView) -> CGFloat {
        let palette = NPTheme.palette
        let row = NPUpdateClickRow()
        row.cornerRadius = 9
        let pad = NPUI.scaled(14)
        let headerHeight = NPUI.scaled(46)
        row.headerHeight = headerHeight
        let expanded = expandedTags.contains(release.tag)

        let tag = makeBadge(release.version, accent: false)
        tag.frame.origin = NSPoint(x: pad, y: (headerHeight - NPUI.scaled(20)) / 2)
        row.addSubview(tag)
        if release.tag == releases.first?.tag {
            let newBadge = makeBadge("NEW", accent: true)
            newBadge.frame.origin = NSPoint(x: tag.frame.maxX + NPUI.scaled(8),
                                            y: (headerHeight - NPUI.scaled(20)) / 2)
            row.addSubview(newBadge)
        }
        let chevron = makeChevron(expanded ? "chevron.down" : "chevron.right", color: palette.mutedText)
        chevron.frame.origin = NSPoint(x: width - pad - chevron.frame.width,
                                       y: (headerHeight - chevron.frame.height) / 2)
        row.addSubview(chevron)
        let date = NSTextField(labelWithString: Self.dateText(release.publishedAt, fallback: ""))
        date.font = NPUI.font(11.5)
        date.textColor = palette.mutedText
        date.sizeToFit()
        date.frame.origin = NSPoint(x: chevron.frame.minX - NPUI.scaled(10) - date.frame.width,
                                    y: (headerHeight - date.frame.height) / 2)
        row.addSubview(date)

        var height = headerHeight
        if expanded {
            let divider = NSView(frame: NSRect(x: pad, y: headerHeight,
                                               width: width - pad * 2, height: 1))
            divider.wantsLayer = true
            divider.layer?.backgroundColor = palette.cardStroke.cgColor
            row.addSubview(divider)

            var innerY = headerHeight + NPUI.scaled(12)
            let blocks = Self.blocks(from: release.notes)
            if blocks.isEmpty {
                innerY = appendLabel("详见发布页。", size: 12, weight: .regular, color: palette.mutedText,
                                     width: width - pad * 2, x: pad, y: innerY, in: row)
            } else {
                innerY = appendBlocks(blocks, width: width - pad * 2, x: pad,
                                      y: innerY, in: row)
            }
            let open = makeLink("打开下载页") { NSWorkspace.shared.open(release.pageURL) }
            open.frame.origin = NSPoint(x: pad, y: innerY + NPUI.scaled(2))
            row.addSubview(open)
            height = innerY + NPUI.scaled(34)
        }

        row.onClick = { [weak self] in
            guard let self else { return }
            if self.expandedTags.contains(release.tag) {
                self.expandedTags.remove(release.tag)
            } else {
                self.expandedTags.insert(release.tag)
            }
            self.render()
        }
        row.frame = NSRect(x: x, y: startY, width: width, height: height)
        parent.addSubview(row)
        return startY + height + NPUI.scaled(8)
    }

    // MARK: - 乐高积木

    private func place(_ view: NSView, x: CGFloat, y: CGFloat,
                       in parent: NSView? = nil, relative: Bool = false) {
        view.frame.origin = NSPoint(x: x, y: relative ? y - (parent?.frame.minY ?? 0) : y)
        (parent ?? document).addSubview(view)
    }

    /// 统一的分组卡片：细描边 + 圆角容器（翻转为自上而下排版）
    private func makePanel(radius: CGFloat = 10, fill: NSColor? = nil) -> NPFlippedView {
        let palette = NPTheme.palette
        let panel = NPFlippedView()
        panel.wantsLayer = true
        panel.layer?.cornerRadius = NPUI.scaled(radius)
        panel.layer?.cornerCurve = .continuous
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = palette.cardStroke.cgColor
        panel.layer?.backgroundColor = (fill ?? palette.cardBackground).cgColor
        return panel
    }

    @discardableResult
    private func appendLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor,
                             width: CGFloat, x: CGFloat = 0, y: CGFloat,
                             lineSpacing: CGFloat = 3.5, gap: CGFloat = 6,
                             in parent: NSView? = nil) -> CGFloat {
        let font = NPUI.font(size, weight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = NPUI.scaled(lineSpacing)
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
        let height = ceil(attributed.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height) + NPUI.scaled(2)
        let label = NSTextField(wrappingLabelWithString: text)
        label.attributedStringValue = attributed
        label.preferredMaxLayoutWidth = width
        label.frame = NSRect(x: x, y: y, width: width, height: height)
        (parent ?? document).addSubview(label)
        return y + height + NPUI.scaled(gap)
    }

    private func appendBlocks(_ blocks: [Block], width: CGFloat, x: CGFloat = 0,
                              y startY: CGFloat, in parent: NSView? = nil) -> CGFloat {
        let palette = NPTheme.palette
        var y = startY
        for block in blocks {
            switch block {
            case .heading(let text):
                // 小标题前多留一点空，和上一段拉开层次
                y += NPUI.scaled(11)
                y = appendLabel(text, size: 13, weight: .semibold, color: palette.fieldText,
                                width: width, x: x, y: y, gap: 4, in: parent)
            case .item(let text):
                let bullet = NSTextField(labelWithString: "•")
                bullet.font = NPUI.font(12.5)
                bullet.textColor = palette.mutedText
                bullet.sizeToFit()
                bullet.frame.origin = NSPoint(x: x + NPUI.scaled(2), y: y + NPUI.scaled(1))
                (parent ?? document).addSubview(bullet)
                y = appendLabel(text, size: 12.5, weight: .regular, color: palette.fieldText,
                                width: width - NPUI.scaled(16), x: x + NPUI.scaled(16), y: y,
                                gap: 7, in: parent)
            case .text(let text):
                y = appendLabel(text, size: 12.5, weight: .regular, color: palette.fieldText,
                                width: width, x: x, y: y, gap: 7, in: parent)
            }
        }
        return y
    }

    /// 版本徽标：普通版为强调色淡底 + 正文色文字，NEW 为强调色实底
    private func makeBadge(_ text: String, accent: Bool) -> NSTextField {
        let palette = NPTheme.palette
        let label = makePillLabel(text,
                                  font: NPUI.font(10.5, .medium),
                                  color: accent ? palette.menuHoverText : palette.fieldText)
        label.wantsLayer = true
        label.layer?.cornerCurve = .continuous
        label.layer?.cornerRadius = NPUI.scaled(10)
        label.layer?.borderWidth = accent ? 0 : 1
        label.layer?.borderColor = palette.tabSelectedAccent.withAlphaComponent(palette.isDark ? 0.26 : 0.18).cgColor
        label.layer?.backgroundColor = (accent
            ? palette.tabSelectedAccent
            : palette.tabSelectedAccent.withAlphaComponent(palette.isDark ? 0.16 : 0.09)).cgColor
        label.sizeToFit()
        label.frame.size = NSSize(width: label.frame.width + NPUI.scaled(16), height: NPUI.scaled(20))
        return label
    }

    /// 定高胶囊里的文字要在竖直方向居中：NSTextField 默认贴顶绘制
    private func makePillLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.cell = NPUpdatePillCell(textCell: text)
        label.font = font
        label.textColor = color
        label.alignment = .center
        return label
    }

    private func makeChevron(_ symbol: String, color: NSColor) -> NSImageView {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: NPUI.scaled(10), weight: .medium))
        let view = NSImageView()
        view.image = image
        view.contentTintColor = color
        view.frame.size = NSSize(width: NPUI.scaled(12), height: NPUI.scaled(12))
        return view
    }

    private func makeSpinner() -> NSProgressIndicator {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.frame.size = NSSize(width: NPUI.scaled(14), height: NPUI.scaled(14))
        spinner.startAnimation(nil)
        return spinner
    }

    private func makeLink(_ title: String, action: @escaping () -> Void) -> NPUpdateLinkButton {
        let button = NPUpdateLinkButton(title: title)
        button.onSelect = action
        return button
    }

    // MARK: - 底部动作

    private func primaryAction() {
        guard let release = newest else { return }
        if let url = downloadedURL {
            NSWorkspace.shared.open(url)
            return
        }
        // 这个版本没有 dmg（例如只有 CHANGELOG 记录），直接打开发布页
        guard release.dmgURL != nil else {
            NSWorkspace.shared.open(release.pageURL)
            return
        }
        guard !downloading else { return }
        guard NPAppInstaller.isAvailable else {
            presentCannotInstallInPlace()
            return
        }
        confirmInstall(release)
    }

    /// 更新会替换当前应用包并重启，先让用户确认一次
    private func confirmInstall(_ release: NPUpdater.Release) {
        let alert = NSAlert()
        alert.messageText = "更新到 \(release.version) 并重新启动？"
        let target = NPAppInstaller.currentAppURL?.path ?? "当前应用"
        alert.informativeText = """
        \(release.tag) 会下载到「下载」文件夹，随后自动替换应用并重新启动，不用再手动打开 dmg。

        安装位置：\(target)
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "下载并更新")
        alert.addButton(withTitle: "取消")
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.downloadAndInstall(release)
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    private func downloadAndInstall(_ release: NPUpdater.Release) {
        downloading = true
        progress = 0
        downloadedURL = nil
        render()
        NPUpdater.shared.download(release, progress: { [weak self] value in
            guard let self else { return }
            self.progress = value
            self.updateProgress()
        }, completion: { [weak self] result in
            guard let self else { return }
            self.downloading = false
            switch result {
            case .success(let url):
                do {
                    // 脚本会等本进程退出后替换应用包，所以这里直接退出即可
                    try NPAppInstaller.start(dmgURL: url)
                    NSApp.terminate(nil)
                } catch {
                    // 自动安装没起来：保留已下载的镜像，按钮变成「打开安装镜像」手动兜底
                    self.downloadedURL = url
                    self.render()
                    self.present(error: error.localizedDescription)
                }
            case .failure(let error):
                self.render()
                self.present(error: error.localizedDescription)
            }
        })
    }

    /// 裸可执行文件或目录不可写时，退回手动安装
    private func presentCannotInstallInPlace() {
        let alert = NSAlert()
        alert.messageText = "当前无法自动更新"
        alert.informativeText = """
        自动更新需要以 .app 方式运行，且所在目录可写。请先用 dmg 把 NotePlus+ 安装到「应用程序」，之后就能一键更新。
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "打开下载页")
        alert.addButton(withTitle: "取消")
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            NSWorkspace.shared.open(self.source.releasesPageURL)
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    /// 下载进度只刷新进度条与底栏，避免整页重建造成闪烁
    private func updateProgress() {
        progressBar.doubleValue = progress
        progressLabel.stringValue = "\(Int(progress * 100))%"
        layoutFooter()
    }

    private func ignoreCurrent() {
        guard let newest else { return }
        SessionStore.shared.setIgnoredUpdateVersion(newest.tag)
        render()
    }

    private func restoreIgnored() {
        SessionStore.shared.setIgnoredUpdateVersion(nil)
        render()
    }

    private func openDownloadPage() {
        NSWorkspace.shared.open(source.releasesPageURL)
    }

    /// 切换更新源：记住选择并重新拉取
    private func select(source newSource: NPUpdateSource) {
        guard newSource != source else { return }
        source = newSource
        SessionStore.shared.setUpdateSource(newSource.rawValue)
        releases = []
        expandedTags = []
        logVisibleCount = 5
        loadError = ""
        load()
    }

    private func present(error message: String) {
        let alert = NSAlert()
        alert.messageText = "更新失败"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "好")
        if let window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    @objc private func closeTapped() { onClose?() }

    // MARK: - 鼠标 / 键盘

    /// 遮罩底色：独立视图铺满，进入窗口层级后再着色，避免 layer 尚未创建时设置失效
    private func applyDim() {
        dimView.wantsLayer = true
        dimView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !cardShadow.frame.contains(point) { onClose?() }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Markdown 粗解析

    enum Block {
        case heading(String)
        case item(String)
        case text(String)
    }

    static func blocks(from body: String) -> [Block] {
        var result: [Block] = []
        for raw in body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line == "---" { continue }
            if line.hasPrefix("#") {
                let text = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { result.append(.heading(stripMarkdown(text))) }
                continue
            }
            if let item = itemText(line) {
                result.append(.item(item))
                continue
            }
            let stripped = stripMarkdown(line)
            // 缩进续行属于上一条（Keep a Changelog 里长条目会这样折行），合并而不是另起段落
            let isIndented = raw.first.map { $0 == " " || $0 == "\t" } ?? false
            if isIndented, let last = result.last {
                switch last {
                case .item(let prev): result[result.count - 1] = .item(joinText(prev, stripped))
                case .text(let prev): result[result.count - 1] = .text(joinText(prev, stripped))
                case .heading: result.append(.text(stripped))
                }
                continue
            }
            result.append(.text(stripped))
        }
        return result
    }

    /// 拼接折行文本：两侧都是 ASCII 字母/数字时补一个空格，中文直接相连
    private static func joinText(_ head: String, _ tail: String) -> String {
        guard let a = head.unicodeScalars.last, let b = tail.unicodeScalars.first else { return head + tail }
        let needsSpace = a.isASCII && b.isASCII && !a.properties.isWhitespace && !b.properties.isWhitespace
        return needsSpace ? head + " " + tail : head + tail
    }

    private static func itemText(_ line: String) -> String? {
        for prefix in ["- ", "* ", "+ "] where line.hasPrefix(prefix) {
            return stripMarkdown(String(line.dropFirst(prefix.count)))
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty {
            let rest = line.dropFirst(digits.count)
            for separator in [". ", "、"] where rest.hasPrefix(separator) {
                return stripMarkdown(String(rest.dropFirst(separator.count)))
            }
        }
        return nil
    }

    private static func stripMarkdown(_ text: String) -> String {
        var result = text
        if let regex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^)]+\\)") {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1")
        }
        for token in ["**", "__", "`", "*", "_"] {
            result = result.replacingOccurrences(of: token, with: "")
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func dateText(_ date: Date?, fallback: String) -> String {
        guard let date else { return fallback }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return "发布于 " + formatter.string(from: date)
    }
}

/// 定高胶囊里的文字竖直居中：NSTextField 默认从顶部开始绘制
private final class NPUpdatePillCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var result = super.drawingRect(forBounds: rect)
        let textHeight = cellSize(forBounds: rect).height
        result.origin.y = rect.midY - textHeight / 2
        result.size.height = textHeight
        return result
    }
}

/// 可点击的整行：默认画成细描边卡片，悬停时只给「标题区」铺一层很淡的底色；
/// drawsCard = false 时退化为平铺标题行，只在悬停时给一层浅底。
private final class NPUpdateClickRow: NSView {
    var onClick: (() -> Void)?
    var drawsCard = true { didSet { refreshAppearance() } }
    /// 是否响应悬停高亮（历史版本标题行不需要）
    var showsHover = true
    var cornerRadius: CGFloat = 10
    /// 可悬停 / 可点击的范围（从卡片顶部算起）；为 0 时整行都响应。
    /// 展开后的版本行只让标题条响应，说明文字区域不高亮。
    var headerHeight: CGFloat = 0 { didSet { needsDisplay = true } }

    /// 翻转：展开内容按自上而下排布，标题区居中计算不受影响
    override var isFlipped: Bool { true }

    private var isHovered = false {
        didSet { if isHovered != oldValue { refreshAppearance() } }
    }

    private var headerRect: NSRect {
        guard headerHeight > 0 else { return bounds }
        return NSRect(x: 0, y: 0, width: bounds.width, height: min(headerHeight, bounds.height))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard headerRect.contains(point) else { return }
        onClick?()
    }

    override func resetCursorRects() {
        addCursorRect(headerRect, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: headerRect,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        guard showsHover else { return }
        isHovered = true
    }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, isHovered { isHovered = false }
    }

    private func refreshAppearance() {
        needsDisplay = true
        guard drawsCard else {
            layer?.borderWidth = 0
            layer?.backgroundColor = NSColor.clear.cgColor
            return
        }
        let palette = NPTheme.palette
        layer?.cornerRadius = NPUI.scaled(cornerRadius)
        layer?.borderWidth = 1
        layer?.borderColor = palette.cardStroke.cgColor
        layer?.backgroundColor = palette.cardBackground.cgColor
    }

    override func draw(_ dirtyRect: NSRect) {
        let palette = NPTheme.palette
        if isHovered, drawsCard {
            // 裁到卡片圆角再铺标题区底色，展开行也不会把说明区一起染色
            let clip = NSBezierPath(roundedRect: bounds,
                                    xRadius: NPUI.scaled(cornerRadius),
                                    yRadius: NPUI.scaled(cornerRadius))
            clip.addClip()
            palette.tabSelectedAccent.withAlphaComponent(palette.isDark ? 0.16 : 0.08).setFill()
            headerRect.fill()
        } else if isHovered, !drawsCard {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: -NPUI.scaled(6), dy: NPUI.scaled(2)),
                                    xRadius: NPUI.scaled(6), yRadius: NPUI.scaled(6))
            palette.hoverHighlight.setFill()
            path.fill()
        }
        super.draw(dirtyRect)
    }
}

/// 分页按钮：文字 + 可选计数徽标 + 选中态下划线
private final class NPUpdateTabButton: NPHandCursorButton {
    var isOn = false { didSet { refresh() } }
    var badge: Int = 0 { didSet { refreshBadge() } }
    var onSelect: (() -> Void)?

    private let badgeLabel = NSTextField(labelWithString: "")

    init(title: String) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        bezelStyle = .inline
        wantsLayer = true
        target = self
        action = #selector(tapped)
        badgeLabel.cell = NPUpdatePillCell(textCell: "")
        badgeLabel.font = NPUI.font(10.5, .medium)
        badgeLabel.alignment = .center
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.cornerRadius = NPUI.scaled(5)
        badgeLabel.isHidden = true
        addSubview(badgeLabel)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func preferredWidth() -> CGFloat {
        let textWidth = NSAttributedString(string: title, attributes: [.font: NPUI.font(13, .medium)]).size().width
        return NPUI.scaled(20) + textWidth + (badge > 0 ? NPUI.scaled(24) : 0)
    }

    private func refresh() {
        let palette = NPTheme.palette
        let color = isOn ? palette.fieldText : palette.mutedText
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: color,
            .font: NPUI.font(13, .medium)
        ])
        badgeLabel.textColor = palette.mutedText
        badgeLabel.layer?.backgroundColor = palette.fieldBackground.cgColor
        // 分页只用文字颜色与下划线区分，不给整块悬停底色
        showsHoverHighlight = false
        needsDisplay = true
    }

    private func refreshBadge() {
        badgeLabel.isHidden = badge <= 0
        badgeLabel.stringValue = badge > 0 ? "\(badge)" : ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let textWidth = NSAttributedString(string: title, attributes: [.font: NPUI.font(13, .medium)]).size().width
        let textX = (bounds.width - textWidth - (badge > 0 ? NPUI.scaled(24) : 0)) / 2
        if !badgeLabel.isHidden {
            badgeLabel.frame = NSRect(x: textX + textWidth + NPUI.scaled(6),
                                      y: (bounds.height - NPUI.scaled(16)) / 2,
                                      width: NPUI.scaled(18), height: NPUI.scaled(16))
        }
    }

    @objc private func tapped() { onSelect?() }
}

/// 更新中心卡片：翻转坐标系（自上而下排版），并吞掉点击避免穿透到遮罩被当成「点空白关闭」
private final class NPUpdateCardView: NSView {
    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {}
}

/// 强调色文字链接按钮（重试 / 不再忽略 / 打开下载页）
private final class NPUpdateLinkButton: NPHandCursorButton {
    var onSelect: (() -> Void)?

    init(title: String) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        bezelStyle = .inline
        font = NPUI.font(12)
        target = self
        action = #selector(tapped)
        refresh()
        let width = NSAttributedString(string: title, attributes: [.font: NPUI.font(12)]).size().width
        frame.size = NSSize(width: width + NPUI.scaled(6), height: NPUI.scaled(20))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func refresh() {
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NPTheme.palette.tabSelectedAccent,
            .font: NPUI.font(12)
        ])
    }

    @objc private func tapped() { onSelect?() }
}
