import AppKit

/// 设置窗口与主窗口之间的桥：读取当前值、写入新值（即时生效并持久化）
protocol NPSettingsCoordinator: AnyObject {
    var currentThemeMode: NPThemeMode { get }
    var editorFontSize: Double { get }
    var cardCornerRadius: CGFloat { get }
    var quitOnCloseEnabled: Bool { get }
    var editorWraps: Bool { get }
    var showsIndentGuides: Bool { get }
    var fontSmoothEnabled: Bool { get }
    /// 标签栏是否多行平铺（false = 单行横向滚动）
    var tabWrapEnabled: Bool { get }
    var colorThemeId: String { get }
    var uiScaleValue: Double { get }
    var uiFontFamilyName: String? { get }
    var languageId: String { get }
    func settingsSetTheme(_ mode: NPThemeMode)
    func settingsSetFontSize(_ size: Double)
    func settingsSetCornerRadius(_ radius: CGFloat)
    func settingsSetQuitOnClose(_ on: Bool)
    func settingsSetEditorWrap(_ on: Bool)
    func settingsSetIndentGuides(_ on: Bool)
    func settingsSetFontSmooth(_ on: Bool)
    func settingsSetTabWrap(_ on: Bool)
    /// 配色主题：悬停预览（nil = 还原），确认后提交
    func settingsPreviewColorTheme(_ id: String?)
    func settingsSetColorTheme(_ id: String)
    /// 界面缩放：悬停预览（nil = 还原），确认后提交
    func settingsPreviewUIScale(_ scale: Double?)
    func settingsSetUIScale(_ scale: Double)
    /// 界面字体：悬停预览（nil = 还原），确认后提交
    func settingsPreviewUIFont(_ name: String?)
    func settingsSetUIFont(_ name: String?)
    /// 界面语言（当前仅简体中文可选，其余占位）
    func settingsSetLanguage(_ id: String)
    func settingsRestoreDefaults()
}

/// 设置窗口：左侧分类 + 右侧卡片式设置项，配色跟随全局主题。
/// 参考「设置」弹窗设计：外观页含主题、编辑器字号、圆角样式、界面布局与标签栏溢出。
final class NPSettingsWindowController: NSWindowController {
    private enum Page: String, CaseIterable {
        case appearance = "外观"
        case updates = "更新管理"
        case about = "关于我们"
    }

    private weak var coordinator: NPSettingsCoordinator?
    private var currentPage: Page = .appearance

    /// 侧栏条目（页面切换用）
    private var sidebarHost: NSView?
    private var sidebarRows: [(Page, NSView, NSTextField)] = []
    /// 侧栏与内容区之间的竖分隔线
    private var sidebarDivider: NSView?
    /// 内容区滚动容器
    private var contentScroll: NSScrollView?
    private var contentHost: NSView?
    private var searchField: NSTextField?
    /// 搜索框的自绘圆角容器（细描边 + 深色底）
    private var searchContainer: NSView?
    /// 容器左侧的放大镜图标
    private var searchIcon: NSImageView?
    /// 页脚上缘的水平分隔线
    private var footerDivider: NSView?
    /// 当前页的卡片列表（搜索过滤用）
    private var cards: [(view: NSView, keywords: String)] = []
    /// 需要随主题刷新配色的部件
    private var themeObserver: NSObjectProtocol?

    /// 字号步进范围（与主窗口 9–28 一致）
    private let fontSizeRange = (9.0, 28.0)

    init(coordinator: NPSettingsCoordinator) {
        self.coordinator = coordinator
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "设置"
        window.isReleasedWhenClosed = false
        // 默认不把键盘焦点交给搜索框：避免一打开设置就出现输入光标
        window.initialFirstResponder = nil
        window.center()
        super.init(window: window)

        buildUI()
        rebuildContent()
        themeObserver = NotificationCenter.default.addObserver(
            forName: NPTheme.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.rebuildAll()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    deinit {
        if let themeObserver {
            NotificationCenter.default.removeObserver(themeObserver)
        }
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        // 打开设置窗口时不自动聚焦搜索框（无闪烁输入光标），点击搜索框后才出现光标
        window?.makeFirstResponder(nil)
    }

    // MARK: - 骨架

    private func buildUI() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true
        // 侧栏 / 内容区 / 页脚统一用同一底色：内容视图先铺底，
        // 避免滚动区右侧与搜索框上方的留白露出系统窗口色（与两侧不一致）
        content.layer?.backgroundColor = NPTheme.palette.windowBackground.cgColor

        let sidebar = NSView()
        sidebar.wantsLayer = true
        content.addSubview(sidebar)
        sidebarHost = sidebar

        // 侧栏与内容区之间的竖分隔线
        let divider = NSView()
        divider.wantsLayer = true
        content.addSubview(divider)
        sidebarDivider = divider

        let scroll = NSScrollView(frame: .zero)
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        content.addSubview(scroll)
        contentScroll = scroll

        // 搜索框：自绘圆角容器 + 左侧放大镜 + 无边框输入框（细描边、深色底、灰色占位）
        let searchBox = NSView()
        searchBox.wantsLayer = true
        content.addSubview(searchBox)
        searchContainer = searchBox

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "搜索")
        if #available(macOS 11.0, *) { icon.contentTintColor = NPTheme.palette.mutedText }
        searchBox.addSubview(icon)
        searchIcon = icon

        let search = NSTextField()
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = NPUI.font(13)
        search.isEditable = true
        search.usesSingleLineMode = true
        search.lineBreakMode = .byTruncatingTail
        search.target = self
        search.action = #selector(searchChanged)
        search.delegate = self
        searchBox.addSubview(search)
        searchField = search

        let footer = NSView()
        footer.wantsLayer = true
        content.addSubview(footer)
        footerHost = footer

        // 页脚上缘的水平分隔线
        let footerDivider = NSView()
        footerDivider.wantsLayer = true
        content.addSubview(footerDivider)
        self.footerDivider = footerDivider

        rebuildSidebar(in: sidebar)
        relayout()
    }

    private var footerHost: NSView?

    /// 主题切换 / 数值变化后整体重建（保留页面与搜索词）
    /// resetScroll：切换分类或恢复默认时回顶，页内设置切换保持滚动位置
    private func rebuildAll(resetScroll: Bool = false) {
        if let sidebar = sidebarHost {
            rebuildSidebar(in: sidebar)
            sidebar.needsLayout = true
        }
        rebuildContent(resetScroll: resetScroll)
        relayout()
    }

    // MARK: - 侧栏

    private func rebuildSidebar(in sidebar: NSView) {
        sidebarRows.forEach { $0.1.removeFromSuperview() }
        sidebarRows = []
        let palette = NPTheme.palette
        sidebar.layer?.backgroundColor = palette.windowBackground.cgColor

        let symbols: [Page: String] = [
            .appearance: "paintbrush",
            .updates: "arrow.triangle.2.circlepath",
            .about: "info.circle"
        ]
        for page in Page.allCases {
            let selected = page == currentPage
            let row = ClickView()
            row.wantsLayer = true
            row.accessibilityTitle = page.rawValue
            row.onClick = { [weak self] in
                guard let self, self.currentPage != page else { return }
                self.currentPage = page
                self.searchField?.stringValue = ""
                self.rebuildAll(resetScroll: true)
            }

            // SF Symbol 图标颜色随选中态
            let iconView = NSImageView()
            iconView.image = NSImage(
                systemSymbolName: symbols[page] ?? "circle",
                accessibilityDescription: page.rawValue
            )
            if #available(macOS 11.0, *) {
                iconView.contentTintColor = selected ? .white : palette.mutedText
            }
            iconView.frame = NSRect(x: 14, y: 10, width: 16, height: 16)
            row.addSubview(iconView)

            let label = NSTextField(labelWithString: page.rawValue)
            label.font = NPUI.font(13)
            label.isSelectable = false
            row.addSubview(label)

            sidebar.addSubview(row)
            sidebarRows.append((page, row, label))
        }
    }

    // MARK: - 内容区

    /// resetScroll = true 时回到顶部（切换分类 / 恢复默认）；
    /// false 时保持原滚动位置（主题 / 圆角 / 字号等页内切换不应跳动）
    private func rebuildContent(resetScroll: Bool = false) {
        guard let scroll = contentScroll else { return }
        cards = []
        // 在替换 documentView 前记录当前可视位置（document 坐标系）
        let previousOrigin = scroll.contentView.bounds.origin

        let doc = NPFlippedView()
        doc.wantsLayer = true
        scroll.documentView = doc
        contentHost = doc

        let palette = NPTheme.palette
        var y: CGFloat = 0
        let width: CGFloat = 660
        let half = (width - 10) / 2

        switch currentPage {
        case .appearance:
            let third = (width - 20) / 3
            y += 12
            y = addSectionHeader("通用", to: doc, top: y, width: width)
            // 第一行：语言 / 配色主题 / 界面缩放（点击弹出、悬停预览、选中应用）
            let language = card(title: "语言", keywords: "语言 language 中文", width: third, height: 89)
            let languageOptions: [NPDropdownOption] = [
                NPDropdownOption(title: "简体中文", flag: "🇨🇳", value: "zh-CN"),
                NPDropdownOption(title: "繁體中文（敬请期待）", flag: "🇭🇰", isEnabled: false, value: "zh-HK"),
                NPDropdownOption(title: "English（敬请期待）", flag: "🇺🇸", isEnabled: false, value: "en"),
                NPDropdownOption(title: "日本語（敬请期待）", flag: "🇯🇵", isEnabled: false, value: "ja")
            ]
            let languageSelected = max(languageOptions.firstIndex { $0.value == coordinator?.languageId } ?? 0, 0)
            language.addSubview(dropdownField(
                languageOptions[languageSelected].title,
                flag: languageOptions[languageSelected].flag,
                width: third - 32,
                options: languageOptions,
                selectedIndex: languageSelected,
                onSelect: { [weak self] option in
                    self?.coordinator?.settingsSetLanguage(option.value ?? "zh-CN")
                }
            ))
            let colorTheme = card(title: "配色主题", keywords: "配色主题 语法高亮 jetbrains", width: third, height: 89)
            let themeOptions = NPColorTheme.all.map {
                NPDropdownOption(title: $0.title, dotColor: $0.dotColor, value: $0.id)
            }
            let currentThemeId = coordinator?.colorThemeId ?? "jetbrains"
            let themeSelected = max(themeOptions.firstIndex { $0.value == currentThemeId } ?? 0, 0)
            colorTheme.addSubview(dropdownField(
                NPTheme.colorTheme.title,
                dotColor: NPTheme.colorTheme.dotColor,
                width: third - 32,
                options: themeOptions,
                selectedIndex: themeSelected,
                onSelect: { [weak self] option in
                    self?.coordinator?.settingsSetColorTheme(option.value ?? "jetbrains")
                },
                onPreview: { [weak self] option in
                    self?.coordinator?.settingsPreviewColorTheme(option?.value)
                }
            ))
            let uiScale = card(title: "界面缩放", keywords: "界面缩放 zoom scale", width: third, height: 89)
            let scaleOptions: [(Double, NPDropdownOption)] = NPUI.availableScales.map {
                ($0, NPDropdownOption(title: "\(Int($0 * 100))%", value: "\($0)"))
            }
            let currentScale = coordinator?.uiScaleValue ?? 1.0
            let scaleSelected = max(
                scaleOptions.firstIndex { abs($0.0 - currentScale) < 0.001 }
                    ?? scaleOptions.firstIndex { $0.0 == 1.0 } ?? 3,
                0
            )
            uiScale.addSubview(dropdownField(
                "\(Int(currentScale * 100))%",
                width: third - 32,
                options: scaleOptions.map { $0.1 },
                selectedIndex: scaleSelected,
                onSelect: { [weak self] option in
                    self?.coordinator?.settingsSetUIScale(Double(option.value ?? "1") ?? 1.0)
                },
                onPreview: { [weak self] option in
                    self?.coordinator?.settingsPreviewUIScale(option?.value.flatMap(Double.init))
                }
            ))
            addRowThree(language, colorTheme, uiScale, gap: 10, top: y, docWidth: width)
            y += 99

            // 第二行：字体平滑 / 界面字体 / 编辑器字号
            let smooth = switchCard(title: "字体平滑", desc: nil,
                                    isOn: coordinator?.fontSmoothEnabled ?? true,
                                    keywords: "字体平滑 font smoothing",
                                    width: third, height: 89, switchOnRight: true,
                                    onChange: { [weak self] on in
                                        self?.coordinator?.settingsSetFontSmooth(on)
                                    })
            let uiFont = card(title: "界面字体", keywords: "界面字体 ui font", width: third, height: 89)
            let fontOptions: [(String?, NPDropdownOption)] = NPUI.availableFonts.map {
                ($0.name, NPDropdownOption(title: $0.title, value: $0.name ?? ""))
            }
            let currentFontName = coordinator?.uiFontFamilyName
            let fontSelected = max(fontOptions.firstIndex { $0.0 == currentFontName } ?? 0, 0)
            uiFont.addSubview(dropdownField(
                fontOptions[fontSelected].1.title,
                width: third - 32,
                options: fontOptions.map { $0.1 },
                selectedIndex: fontSelected,
                onSelect: { [weak self] option in
                    // "" 表示系统默认（存储层把空串归一为 nil）
                    self?.coordinator?.settingsSetUIFont(option.value)
                },
                onPreview: { [weak self] option in
                    self?.coordinator?.settingsPreviewUIFont(option?.value)
                }
            ))
            let font = card(title: "编辑器字号", keywords: "编辑器字号 字体 font size", width: third, height: 89)
            buildStepper(in: font, width: third)
            addRowThree(smooth, uiFont, font, gap: 10, top: y, docWidth: width)
            y += 99

            y = addSectionHeader("主题", to: doc, top: y, width: width)
            let themeCard = card(title: "主题", keywords: "主题 亮色 暗色 跟随系统 theme", width: half, height: 89)
            buildThemePills(in: themeCard, width: half)
            let radius = card(title: "圆角样式", keywords: "圆角 radius corner", width: half, height: 89)
            buildRadiusPills(in: radius, width: half)
            addRow(themeCard, radius, gap: 10, top: y, docWidth: width)
            y += 99

            // 「界面布局」上方的水平分隔线
            let layoutDivider = NSView(frame: NSRect(x: 0, y: y + 6, width: width, height: 1))
            layoutDivider.wantsLayer = true
            layoutDivider.layer?.backgroundColor = palette.toolBarSeparator.cgColor
            doc.addSubview(layoutDivider)
            y += 17

            y = addSectionHeader("界面布局", to: doc, top: y, width: width)
            let modern = layoutCard(title: "现代分窗", desc: "画块分窗更清晰，标签页为块状样式。",
                                    selected: true, width: half, height: 70)
            let classic = layoutCard(title: "经典紧凑", desc: "暂未开放，敬请期待。",
                                     selected: false, enabled: false, width: half, height: 70)
            addRow(modern, classic, gap: 10, top: y, docWidth: width)
            y += 80

            y = addSectionHeader("标签栏溢出", to: doc, top: y, width: width)
            let wrapped = coordinator?.tabWrapEnabled ?? false
            let scrollbar = layoutChoiceCard(title: "单行滚动",
                                             desc: "标签页超出一行时水平滚动显示。",
                                             selected: !wrapped, width: half, height: 70) { [weak self] in
                self?.coordinator?.settingsSetTabWrap(false)
                self?.rebuildAll()
            }
            let tiled = layoutChoiceCard(title: "多行平铺",
                                         desc: "标签页超出一行时折成多行平铺显示。",
                                         selected: wrapped, width: half, height: 70) { [weak self] in
                self?.coordinator?.settingsSetTabWrap(true)
                self?.rebuildAll()
            }
            addRow(scrollbar, tiled, gap: 10, top: y, docWidth: width)
            y += 80

            y = addSectionHeader("关闭行为", to: doc, top: y, width: width)
            let quitCard = switchCard(title: "关闭窗口时退出程序",
                                      desc: "开启后，点击窗口关闭按钮将彻底退出 NotePlus+，而不是隐藏到 Dock。",
                                      isOn: coordinator?.quitOnCloseEnabled ?? true,
                                      keywords: "关闭窗口 退出 隐藏 dock",
                                      width: width, height: 84, switchOnRight: true,
                                      onChange: { [weak self] on in
                                          self?.coordinator?.settingsSetQuitOnClose(on)
                                      })
            quitCard.frame.origin.y = y
            doc.addSubview(quitCard)
            cards.append((quitCard, "关闭窗口时退出程序 隐藏 dock"))
            y += 94

            // 编辑器分组（自动换行 / 缩进参考线 / 侧边栏）已改为工具栏与菜单入口，设置页不再重复

        case .updates:
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
            y += 24

            // 顶部应用信息卡：图标 + 名称 + 版本徽章 + 检查更新按钮
            let header = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 92))
            header.wantsLayer = true
            header.layer?.backgroundColor = palette.cardBackground.cgColor
            header.layer?.cornerRadius = 10
            header.layer?.borderWidth = 1
            header.layer?.borderColor = palette.cardStroke.cgColor

            let plate = NSView(frame: NSRect(x: 16, y: 22, width: 48, height: 48))
            plate.wantsLayer = true
            plate.layer?.backgroundColor = palette.menuHoverFill.cgColor
            plate.layer?.cornerRadius = 12
            if let img = NSImage(systemSymbolName: "arrow.triangle.2.circlepath",
                                 accessibilityDescription: "检查更新") {
                let conf = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
                let view = NSImageView(frame: plate.bounds.insetBy(dx: 12, dy: 12))
                view.image = img.withSymbolConfiguration(conf)
                view.contentTintColor = .white
                view.imageScaling = .scaleProportionallyDown
                plate.addSubview(view)
            }
            header.addSubview(plate)

            let name = NSTextField(labelWithString: "NotePlus+")
            name.font = NPUI.font(15, .semibold)
            name.textColor = palette.fieldText
            name.frame = NSRect(x: 76, y: 52, width: 120, height: 20)
            header.addSubview(name)

            let pill = pillLabel("v\(version)")
            pill.font = NPUI.font(10, .medium)
            pill.alignment = .center
            pill.textColor = .white
            pill.wantsLayer = true
            pill.layer?.backgroundColor = palette.menuHoverFill.cgColor
            pill.layer?.cornerRadius = 8
            pill.frame = NSRect(x: 200, y: 54, width: 46, height: 16)
            header.addSubview(pill)

            let status = NSTextField(labelWithString: "当前为 稳定版最新构建")
            status.font = NPUI.font(11)
            status.textColor = palette.mutedText
            status.frame = NSRect(x: 76, y: 26, width: width - 200, height: 16)
            header.addSubview(status)

            let checkBtn = NPPillButton()
            checkBtn.title = "检查更新"
            checkBtn.font = NPUI.font(12)
            checkBtn.isNeutral = true
            checkBtn.frame = NSRect(x: width - 100, y: 31, width: 84, height: 30)
            checkBtn.onSelect = {
                let alert = NSAlert()
                alert.messageText = "检查更新"
                alert.informativeText = "当前已是最新版本 v\(version)。"
                alert.addButton(withTitle: "好")
                _ = alert.runModal()
            }
            header.addSubview(checkBtn)
            header.frame.origin.y = y
            doc.addSubview(header)
            cards.append((header, "更新 检查更新 版本"))
            y += 104

            y = addSectionHeader("更新偏好", to: doc, top: y, width: width)

            // 行式偏好：左标题+描述，右控件，行间分隔线
            func prefRow(_ title: String, _ desc: String, keywords: String,
                         rowWidth: CGFloat, control: @escaping (NSView) -> Void) -> NSView {
                let row = NSView(frame: NSRect(x: 0, y: 0, width: rowWidth, height: 68))
                let t = NSTextField(labelWithString: title)
                t.font = NPUI.font(13, .medium)
                t.textColor = palette.fieldText
                t.frame = NSRect(x: 0, y: 36, width: rowWidth - 170, height: 18)
                row.addSubview(t)
                let d = NSTextField(labelWithString: desc)
                d.font = NPUI.font(11)
                d.textColor = palette.mutedText
                d.frame = NSRect(x: 0, y: 14, width: rowWidth - 170, height: 16)
                row.addSubview(d)
                control(row)
                return row
            }

            let row1 = prefRow("自动检查更新", "启动应用时自动检查是否有新版本",
                               keywords: "自动检查更新 update", rowWidth: width) { row in
                let sw = NPToggle()
                sw.isOn = true
                sw.frame = NSRect(x: width - 56, y: 20, width: 44, height: 26)
                row.addSubview(sw)
            }
            row1.frame.origin.y = y
            doc.addSubview(row1)
            cards.append((row1, "自动检查更新 启动应用"))
            y += 68

            for _ in 0..<1 {
                let line = NSView(frame: NSRect(x: 0, y: y - 2, width: width, height: 1))
                line.wantsLayer = true
                line.layer?.backgroundColor = palette.cardStroke.cgColor
                doc.addSubview(line)
                y += 4
            }

            let row2 = prefRow("更新渠道", "预览版包含最新功能，但可能不够稳定",
                               keywords: "更新渠道 stable", rowWidth: width) { row in
                let box = NSView(frame: NSRect(x: width - 146, y: 18, width: 126, height: 32))
                box.wantsLayer = true
                box.layer?.backgroundColor = palette.fieldBackground.cgColor
                box.layer?.cornerRadius = 7
                box.layer?.borderWidth = 1
                box.layer?.borderColor = palette.fieldStroke.cgColor
                let value = NSTextField(labelWithString: "稳定版")
                value.font = NPUI.font(12)
                value.textColor = palette.fieldText
                value.frame = NSRect(x: 12, y: 8, width: 84, height: 16)
                box.addSubview(value)
                let chevron = NSTextField(labelWithString: "⌄")
                chevron.font = NPUI.font(12)
                chevron.textColor = palette.mutedText
                chevron.frame = NSRect(x: 100, y: 8, width: 20, height: 16)
                box.addSubview(chevron)
                row.addSubview(box)
            }
            row2.frame.origin.y = y
            doc.addSubview(row2)
            cards.append((row2, "更新渠道 稳定版 预览版"))
            y += 68

            let line2 = NSView(frame: NSRect(x: 0, y: y - 2, width: width, height: 1))
            line2.wantsLayer = true
            line2.layer?.backgroundColor = palette.cardStroke.cgColor
            doc.addSubview(line2)
            y += 4

            let row3 = prefRow("发布说明", "查看每个版本的变更记录",
                               keywords: "发布说明 变更记录", rowWidth: width) { [weak self] row in
                let view = NPPillButton()
                view.title = "查看"
                view.font = NPUI.font(12)
                view.isNeutral = true
                view.frame = NSRect(x: width - 80, y: 19, width: 64, height: 30)
                view.onSelect = {
                    let alert = NSAlert()
                    alert.messageText = "发布说明"
                    alert.informativeText = "v\(version)：初始公开发布。\n包含多标签会话、语法高亮、主题外观设置等功能。"
                    alert.addButton(withTitle: "好")
                    _ = alert.runModal()
                }
                _ = self
                row.addSubview(view)
            }
            row3.frame.origin.y = y
            doc.addSubview(row3)
            cards.append((row3, "发布说明 变更记录 查看"))
            y += 68

        case .about:
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
            y += 24

            // 居中：应用图标 + 加号徽章
            let iconSize: CGFloat = 76
            let iconX = (width - iconSize) / 2
            let iconView = NSImageView(frame: NSRect(x: iconX, y: y, width: iconSize, height: iconSize))
            iconView.image = NSApp.applicationIconImage
            iconView.imageScaling = .scaleProportionallyUpOrDown
            doc.addSubview(iconView)

            let badge = pillLabel("+")
            badge.alignment = .center
            badge.font = NPUI.font(13, .bold)
            badge.textColor = .white
            badge.wantsLayer = true
            badge.layer?.backgroundColor = palette.menuHoverFill.cgColor
            badge.layer?.cornerRadius = 11
            badge.frame = NSRect(x: iconX + iconSize - 14, y: y + 4, width: 22, height: 22)
            doc.addSubview(badge)
            y += iconSize + 14

            let name = NSTextField(labelWithString: "NotePlus+")
            name.font = NPUI.font(20, .bold)
            name.alignment = .center
            name.textColor = palette.fieldText
            name.frame = NSRect(x: 0, y: y, width: width, height: 26)
            doc.addSubview(name)
            y += 34

            let meta = NSTextField(labelWithString: "v\(version) · macOS")
            meta.font = NPUI.font(12)
            meta.alignment = .center
            meta.textColor = palette.mutedText
            meta.frame = NSRect(x: 0, y: y, width: width, height: 16)
            doc.addSubview(meta)
            y += 24

            let tagline = NSTextField(labelWithString: "轻量级代码编辑器，为高效编辑而生。")
            tagline.font = NPUI.font(12)
            tagline.alignment = .center
            tagline.textColor = palette.fieldText
            tagline.frame = NSRect(x: 0, y: y, width: width, height: 16)
            doc.addSubview(tagline)
            y += 26

            y = addSectionHeader("技术栈", to: doc, top: y, width: width)
            let techs = ["Swift", "AppKit", "Core Text", "Clang", "GCD"]
            let attrs: [NSAttributedString.Key: Any] = [.font: NPUI.font(12)]
            var totalW: CGFloat = 0
            let pillHeights: CGFloat = 26
            let pillGap: CGFloat = 8
            var pillFrames: [(String, CGFloat)] = []
            for tech in techs {
                let w = ceil((tech as NSString).size(withAttributes: attrs).width) + 28
                pillFrames.append((tech, w))
                totalW += w + pillGap
            }
            totalW -= pillGap
            var px = (width - totalW) / 2
            for (tech, w) in pillFrames {
                let p = pillLabel(tech)
                p.font = NPUI.font(12)
                p.alignment = .center
                p.textColor = palette.textButtonText
                p.wantsLayer = true
                p.layer?.backgroundColor = palette.textButtonFill.cgColor
                p.layer?.borderWidth = 1
                p.layer?.borderColor = palette.textButtonStroke.cgColor
                p.layer?.cornerRadius = 13
                p.frame = NSRect(x: px, y: y, width: w, height: pillHeights)
                doc.addSubview(p)
                px += w + pillGap
            }
            cards.append((tagline, "技术栈 Swift AppKit"))
            y += pillHeights + 12

            y = addSectionHeader("版本信息", to: doc, top: y, width: width)
            let infoRows: [(String, String)] = [
                ("应用版本", "\(version) (2026)"),
                ("构建目标", "macOS · Apple Silicon"),
                ("许可协议", "MIT License")
            ]
            for (index, info) in infoRows.enumerated() {
                let label = NSTextField(labelWithString: info.0)
                label.font = NPUI.font(12)
                label.textColor = palette.mutedText
                label.frame = NSRect(x: 0, y: y + 8, width: 160, height: 16)
                doc.addSubview(label)
                let value = NSTextField(labelWithString: info.1)
                value.font = NPUI.font(12)
                value.alignment = .right
                value.textColor = palette.fieldText
                value.frame = NSRect(x: width - 300, y: y + 8, width: 300, height: 16)
                doc.addSubview(value)
                y += 36
                if index < infoRows.count - 1 {
                    let line = NSView(frame: NSRect(x: 0, y: y - 2, width: width, height: 1))
                    line.wantsLayer = true
                    line.layer?.backgroundColor = palette.cardStroke.cgColor
                    doc.addSubview(line)
                    y += 4
                }
            }
            y += 6

            let copyright = NSTextField(labelWithString: "© 2026 NotePlus+ · 使用 Swift 与 AppKit 构建")
            copyright.font = NPUI.font(11)
            copyright.alignment = .center
            copyright.textColor = palette.mutedText
            copyright.frame = NSRect(x: 0, y: y, width: width, height: 16)
            doc.addSubview(copyright)
            cards.append((copyright, "关于我们 版本信息 许可"))
            y += 26
        }

        _ = y
        // 首次构建时没有经过 relayout()，这里主动把 documentView 撑到内容高度，
        // 否则首次打开无法滚动（切到其他分类再切回来才会触发 rebuildAll→relayout）
        layoutContentDocument()
        // 恢复滚动位置：页内切换保持原位，切换分类/重置时回到顶部
        if let scroll = contentScroll {
            let viewport = scroll.contentView.bounds.height
            let maxY = max(0, doc.frame.height - viewport)
            let target: NSPoint
            if resetScroll {
                target = NSPoint(x: 0, y: 0)
            } else {
                // 位置越界（内容变矮）时钳制到有效范围
                target = NSPoint(x: previousOrigin.x,
                                 y: min(max(previousOrigin.y, 0), maxY))
            }
            scroll.contentView.scroll(to: target)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        applySearchFilter(searchField?.stringValue ?? "")
    }

    // MARK: - 卡片部件

    /// 圆角卡片容器：标题 + 内容由调用方补充
    private func card(title: String, keywords: String, width: CGFloat, height: CGFloat) -> NSView {
        let palette = NPTheme.palette
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.wantsLayer = true
        view.layer?.backgroundColor = palette.cardBackground.cgColor
        view.layer?.cornerRadius = 10
        view.layer?.borderWidth = 1
        view.layer?.borderColor = palette.fieldStroke.cgColor

        let label = NSTextField(labelWithString: title)
        label.font = NPUI.font(13, .medium)
        label.textColor = palette.fieldText
        label.frame = NSRect(x: 16, y: height - 30, width: width - 32, height: 18)
        view.addSubview(label)

        cards.append((view, keywords))
        return view
    }

    /// 定高胶囊 / 徽章标签：文字在 frame 内竖直居中（NSTextField 默认贴顶绘制）
    private func pillLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.cell = NPSettingsPillCell(textCell: text)
        return label
    }

    /// 灰底的伪下拉 / 只读值展示
    private func fieldLikeText(_ text: String, disabled: Bool) -> NSView {
        let palette = NPTheme.palette
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = palette.fieldBackground.cgColor
        box.layer?.cornerRadius = 7
        box.layer?.borderWidth = 1
        box.layer?.borderColor = palette.fieldStroke.cgColor
        let label = NSTextField(labelWithString: text)
        label.font = NPUI.font(12)
        label.textColor = disabled ? palette.mutedText : palette.fieldText
        label.frame = NSRect(x: 10, y: (34 - 16) / 2, width: 200, height: 16)
        box.addSubview(label)
        return box
    }

    /// 可交互下拉框：国旗 / 强调色圆点 + 右侧 V 形箭头，点击弹出选项层
    /// （悬停预览 → 提交应用；提交后由调用方触发整体重建刷新显示值）
    private func dropdownField(_ text: String, flag: String? = nil, dotColor: NSColor? = nil,
                               width: CGFloat,
                               options: [NPDropdownOption],
                               selectedIndex: Int,
                               onSelect: @escaping (NPDropdownOption) -> Void,
                               onPreview: ((NPDropdownOption?) -> Void)? = nil) -> NSView {
        let field = NPDropdownFieldView(text: text, flag: flag, dotColor: dotColor, width: width)
        field.onClicked = { [weak field] in
            guard let field else { return }
            let panel = NPDropdownPanel.show(
                anchor: field,
                options: options,
                selectedIndex: selectedIndex,
                rowWidth: max(width, 150)
            ) { index in
                onSelect(options[index])
            } onPreview: { index in
                onPreview?(index.map { options[$0] })
            }
            field.activePanel = panel
        }
        return field
    }

    /// 章节标题（通用 / 主题 / …）
    private func addSectionHeader(_ title: String, to doc: NSView, top: CGFloat, width: CGFloat) -> CGFloat {
        let palette = NPTheme.palette
        let label = NSTextField(labelWithString: title)
        label.font = NPUI.font(13, .semibold)
        label.textColor = palette.fieldText
        let headerHeight: CGFloat = 30
        label.frame = NSRect(x: 0, y: top, width: width, height: headerHeight)
        doc.addSubview(label)
        return top + headerHeight + 4
    }

    /// 两张卡片并排（documentView 已翻转坐标：top 自顶边往下排）
    private func addRow(_ left: NSView, _ right: NSView, gap: CGFloat, top: CGFloat, docWidth: CGFloat) {
        let x0 = (docWidth - left.frame.width - gap - right.frame.width) / 2
        left.frame.origin = NSPoint(x: x0, y: top)
        right.frame.origin = NSPoint(x: x0 + left.frame.width + gap, y: top)
        contentHost?.addSubview(left)
        contentHost?.addSubview(right)
    }

    private func buildThemePills(in card: NSView, width: CGFloat) {
        let modes: [(NPThemeMode, String)] = [(.light, "☀ 亮色"), (.dark, "🌙 暗色"), (.system, "⚙ 跟随系统")]
        let selected = coordinator?.currentThemeMode ?? .system
        let pillWidth = (width - 32 - 12) / 3
        for (index, mode) in modes.enumerated() {
            let pill = pillButton(
                title: mode.1,
                isOn: mode.0 == selected,
                disabled: false
            )
            pill.frame = NSRect(x: 16 + CGFloat(index) * (pillWidth + 6),
                                y: 19, width: pillWidth, height: 36)
            pill.onSelect = { [weak self] in
                self?.coordinator?.settingsSetTheme(mode.0)
                self?.rebuildAll()
            }
            card.addSubview(pill)
        }
    }

    private func buildRadiusPills(in card: NSView, width: CGFloat) {
        let options: [(CGFloat, String)] = [(0, "无圆角"), (6, "小圆角"), (12, "大圆角")]
        let selected = coordinator?.cardCornerRadius ?? 8
        let pillWidth = (width - 32 - 12) / 3
        for (index, option) in options.enumerated() {
            let pill = pillButton(
                title: option.1,
                isOn: abs(selected - option.0) < 1,
                disabled: false
            )
            pill.frame = NSRect(x: 16 + CGFloat(index) * (pillWidth + 6),
                                y: 19, width: pillWidth, height: 36)
            pill.onSelect = { [weak self] in
                self?.coordinator?.settingsSetCornerRadius(option.0)
                self?.rebuildAll()
            }
            card.addSubview(pill)
        }
    }

    private func buildStepper(in card: NSView, width: CGFloat) {
        let palette = NPTheme.palette
        let current = coordinator?.editorFontSize ?? 13

        // 连体分段控件：[− | 数值 | +]，外框统一描边
        let bar = NSView(frame: NSRect(x: 16, y: 20, width: width - 32, height: 34))
        bar.wantsLayer = true
        bar.layer?.backgroundColor = palette.fieldBackground.cgColor
        bar.layer?.cornerRadius = 7
        bar.layer?.borderWidth = 1
        bar.layer?.borderColor = palette.fieldStroke.cgColor
        card.addSubview(bar)

        let barWidth = bar.frame.width
        let buttonWidth: CGFloat = 40

        func stepperButton(_ symbol: String, x: CGFloat, action: @escaping () -> Void,
                           disabled: Bool) {
            let click = ClickView()
            click.frame = NSRect(x: x, y: 0, width: buttonWidth, height: 34)
            click.onClick = action
            let label = NSTextField(labelWithString: symbol)
            label.font = NPUI.font(14, .medium)
            label.textColor = disabled ? palette.mutedText.withAlphaComponent(0.5) : palette.fieldText
            label.alignment = .center
            // NSTextField 单行文字绘制在 frame 顶部，只给一行高的 frame 才能垂直居中
            label.frame = NSRect(x: 0, y: 8, width: buttonWidth, height: 18)
            click.addSubview(label)
            bar.addSubview(click)
        }

        stepperButton("−", x: 0, action: { [weak self] in
            guard let self else { return }
            let value = self.coordinator?.editorFontSize ?? 13
            self.coordinator?.settingsSetFontSize(max(value - 1, self.fontSizeRange.0))
            self.rebuildAll()
        }, disabled: current <= fontSizeRange.0)
        stepperButton("+", x: barWidth - buttonWidth, action: { [weak self] in
            guard let self else { return }
            let value = self.coordinator?.editorFontSize ?? 13
            self.coordinator?.settingsSetFontSize(min(value + 1, self.fontSizeRange.1))
            self.rebuildAll()
        }, disabled: current >= fontSizeRange.1)

        // 两条竖分隔线
        for x in [buttonWidth, barWidth - buttonWidth - 1] {
            let line = NSView(frame: NSRect(x: x, y: 8, width: 1, height: 18))
            line.wantsLayer = true
            line.layer?.backgroundColor = palette.fieldStroke.cgColor
            bar.addSubview(line)
        }

        let label = NSTextField(labelWithString: "\(Int(current))px")
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        label.alignment = .center
        label.textColor = palette.fieldText
        label.frame = NSRect(x: buttonWidth + 1, y: 8, width: barWidth - buttonWidth * 2 - 2, height: 18)
        bar.addSubview(label)
    }

    /// 可点击的布局选择卡：整块卡片都能点，用于在几个互斥布局之间切换
    private func layoutChoiceCard(title: String, desc: String, selected: Bool,
                                  width: CGFloat, height: CGFloat,
                                  onSelect: @escaping () -> Void) -> NSView {
        let view = layoutCard(title: title, desc: desc, selected: selected, width: width, height: height)
        let click = ClickView(frame: view.bounds)
        click.accessibilityTitle = title
        click.onClick = onSelect
        view.addSubview(click)
        return view
    }

    /// 布局选择卡片：选中态淡紫描边，未开放项置灰
    private func layoutCard(title: String, desc: String, selected: Bool, enabled: Bool = true,
                            width: CGFloat, height: CGFloat) -> NSView {
        let palette = NPTheme.palette
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.wantsLayer = true
        if selected {
            view.layer?.backgroundColor = palette.tabSelectedFill.cgColor
            view.layer?.borderColor = palette.tabSelectedAccent.withAlphaComponent(0.55).cgColor
        } else {
            view.layer?.backgroundColor = palette.fieldBackground.cgColor
            view.layer?.borderColor = palette.fieldStroke.cgColor
        }
        view.layer?.cornerRadius = 10
        view.layer?.borderWidth = selected ? 1.5 : 1

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .regular)
        // 可切换但未选中时用正常文字色，未开放的选项才置灰
        titleLabel.textColor = selected ? palette.tabSelectedAccent
            : (enabled ? palette.fieldText : palette.mutedText)
        titleLabel.frame = NSRect(x: 16, y: height - 30, width: width - 32, height: 18)
        view.addSubview(titleLabel)

        let descLabel = NSTextField(wrappingLabelWithString: desc)
        descLabel.font = NPUI.font(11)
        descLabel.textColor = palette.mutedText
        descLabel.frame = NSRect(x: 16, y: 10, width: width - 32, height: max(height - 44, 16))
        view.addSubview(descLabel)

        cards.append((view, "\(title) \(desc)"))
        return view
    }

    /// 带开关的卡片：标题 +（可选）描述；switchOnRight 时开关在右侧垂直居中（整行卡片），否则在标题下方左侧
    private func switchCard(title: String, desc: String?, isOn: Bool, keywords: String,
                            width: CGFloat, height: CGFloat, switchOnRight: Bool = false,
                            onChange: @escaping (Bool) -> Void) -> NSView {
        let palette = NPTheme.palette
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.wantsLayer = true
        view.layer?.backgroundColor = palette.cardBackground.cgColor
        view.layer?.cornerRadius = 10
        view.layer?.borderWidth = 1
        view.layer?.borderColor = palette.fieldStroke.cgColor

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NPUI.font(13, .medium)
        titleLabel.textColor = palette.fieldText
        if switchOnRight {
            if desc == nil {
                // 无描述的整行卡：标题与开关同行、垂直居中
                titleLabel.frame = NSRect(x: 16, y: (height - 20) / 2, width: width - 90, height: 20)
            } else {
                titleLabel.frame = NSRect(x: 16, y: height - 34, width: width - 32, height: 20)
            }
        } else {
            // 三列小卡片：标题 / 开关 /（可选）描述自上而下堆叠
            titleLabel.frame = NSRect(x: 16, y: height - 30, width: width - 32, height: 18)
        }
        view.addSubview(titleLabel)

        if let desc {
            let descLabel = NSTextField(wrappingLabelWithString: desc)
            descLabel.font = NPUI.font(11)
            descLabel.textColor = palette.mutedText
            if switchOnRight {
                descLabel.frame = NSRect(x: 16, y: 14, width: width - 90, height: height - 56)
            } else {
                // 三列小卡片（89pt）：开关下方留一行描述空间
                descLabel.frame = NSRect(x: 16, y: 7, width: width - 32, height: height - 70)
            }
            view.addSubview(descLabel)
        }

        let toggle = NPToggle()
        toggle.isOn = isOn
        toggle.onChange = onChange
        toggle.setAccessibilityLabel(title)
        if switchOnRight {
            toggle.frame = NSRect(x: width - 62, y: (height - 26) / 2, width: 44, height: 26)
        } else {
            toggle.frame = NSRect(x: 16, y: height - 58, width: 44, height: 26)
        }
        view.addSubview(toggle)

        cards.append((view, keywords))
        return view
    }

    /// 三张卡片并排
    private func addRowThree(_ a: NSView, _ b: NSView, _ c: NSView, gap: CGFloat, top: CGFloat, docWidth: CGFloat) {
        let total = a.frame.width + b.frame.width + c.frame.width + gap * 2
        var x = (docWidth - total) / 2
        for view in [a, b, c] {
            view.frame.origin = NSPoint(x: x, y: top)
            contentHost?.addSubview(view)
            x += view.frame.width + gap
        }
    }

    private func pillButton(title: String, isOn: Bool, disabled: Bool) -> NPPillButton {
        let pill = NPPillButton()
        pill.title = title
        pill.font = NPUI.font(12)
        pill.isOn = isOn
        pill.isDisabled = disabled
        return pill
    }

    // MARK: - 底栏

    private func buildFooter(in footer: NSView) {
        let reset = NPPillButton()
        reset.title = "恢复默认"
        reset.font = NPUI.font(12)
        reset.isNeutral = true
        reset.frame = NSRect(x: 12, y: 10, width: 88, height: 30)
        reset.onSelect = { [weak self] in
            self?.coordinator?.settingsRestoreDefaults()
            self?.rebuildAll(resetScroll: true)
        }
        footer.addSubview(reset)

        let close = NPPillButton()
        close.title = "关闭"
        close.font = NPUI.font(12)
        close.isNeutral = true
        close.frame = NSRect(x: footer.frame.width - 200, y: 10, width: 76, height: 30)
        close.onSelect = { [weak self] in self?.window?.performClose(nil) }
        footer.addSubview(close)

        let apply = NPPillButton()
        apply.title = "应用并关闭"
        apply.font = NPUI.font(12, .medium)
        apply.isOn = true
        apply.frame = NSRect(x: footer.frame.width - 116, y: 10, width: 100, height: 30)
        apply.onSelect = { [weak self] in self?.window?.performClose(nil) }
        footer.addSubview(apply)
    }

    // MARK: - 布局

    func relayout() {
        guard let content = window?.contentView,
              let sidebar = sidebarHost,
              let scroll = contentScroll,
              let search = searchField,
              let footer = footerHost else { return }

        let bounds = content.bounds
        // 主题切换后重新统一三块底色（内容视图 / 侧栏 / 内容滚动区 / 页脚）
        content.layer?.backgroundColor = NPTheme.palette.windowBackground.cgColor
        let sidebarWidth: CGFloat = 155
        let footerHeight: CGFloat = 50
        // 内容区统一左缘（搜索框 / 分区标题 / 卡片左对齐到同一条线）
        let contentLeft = sidebarWidth + 1 + 32
        let contentWidth: CGFloat = 660

        sidebar.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: bounds.height)
        if let divider = sidebarDivider {
            divider.frame = NSRect(x: sidebarWidth, y: 0, width: 1, height: bounds.height)
            divider.layer?.backgroundColor = NPTheme.palette.toolBarSeparator.cgColor
        }
        footer.frame = NSRect(x: 0, y: 0,
                              width: bounds.width, height: footerHeight)
        footer.layer?.backgroundColor = NPTheme.palette.windowBackground.cgColor
        buildFooterIfNeeded(in: footer)
        if let footerDivider = footerDivider {
            footerDivider.frame = NSRect(x: 0, y: footerHeight,
                                         width: bounds.width, height: 1)
            footerDivider.layer?.backgroundColor = NPTheme.palette.toolBarSeparator.cgColor
        }

        // 搜索框仅在外观页显示；隐藏时内容区向上补足空间
        let showSearch = currentPage == .appearance
        let searchHeight: CGFloat = 36
        // 搜索框距内容区顶边 26pt
        let searchTopGap: CGFloat = 26
        if let box = searchContainer {
            box.isHidden = !showSearch
            box.frame = NSRect(x: contentLeft, y: bounds.height - searchTopGap - searchHeight,
                               width: contentWidth, height: searchHeight)
            box.layer?.backgroundColor = NPTheme.palette.fieldBackground.cgColor
            box.layer?.cornerRadius = 9
            box.layer?.borderWidth = 1
            box.layer?.borderColor = NPTheme.palette.fieldStroke.cgColor
        }
        search.isHidden = !showSearch
        let topInset: CGFloat = showSearch ? searchTopGap + searchHeight + 10 : 8
        searchIcon?.frame = NSRect(x: 12, y: (searchHeight - 14) / 2, width: 14, height: 14)
        search.frame = NSRect(x: 34, y: (searchHeight - 20) / 2,
                              width: contentWidth - 34 - 14, height: 20)
        scroll.frame = NSRect(x: contentLeft, y: footerHeight + 8,
                              width: contentWidth,
                              height: bounds.height - footerHeight - topInset)
        scroll.backgroundColor = NPTheme.palette.windowBackground

        layoutSidebarRows(in: sidebar)
        layoutContentDocument()
        // 输入文字、图标与占位提示跟随主题配色
        searchField?.textColor = NPTheme.palette.fieldText
        if #available(macOS 11.0, *) { searchIcon?.contentTintColor = NPTheme.palette.mutedText }
        searchField?.placeholderAttributedString = NSAttributedString(
            string: "搜索设置",
            attributes: [
                .foregroundColor: NPTheme.palette.mutedText,
                .font: NPUI.font(13)
            ]
        )
    }

    private var footerBuilt = false

    private func buildFooterIfNeeded(in footer: NSView) {
        guard !footerBuilt else { return }
        footerBuilt = true
        buildFooter(in: footer)
    }

    private func layoutSidebarRows(in sidebar: NSView) {
        let palette = NPTheme.palette
        // 顶部分隔留白（窗口标题栏之下）
        var y = sidebar.bounds.height - 24
        for (page, row, label) in sidebarRows {
            let selected = page == currentPage
            row.frame = NSRect(x: 10, y: y - 40, width: sidebar.bounds.width - 20, height: 36)
            row.layer?.backgroundColor = selected
                ? palette.tabSelectedAccent.cgColor
                : NSColor.clear.cgColor
            row.layer?.cornerRadius = 8
            // 浅色强调主题（珍珠/薄雾等）上用深色文字，保证对比度
            label.textColor = selected ? palette.menuHoverText : palette.fieldText
            label.frame = NSRect(x: 40, y: 9, width: row.frame.width - 50, height: 18)
            y -= 44
        }
    }

    /// 把 documentView 撑到内容实际高度（翻转坐标，内容自顶往下）
    private func layoutContentDocument() {
        guard let doc = contentHost as? NPFlippedView else { return }
        var maxY: CGFloat = 0
        for sub in doc.subviews {
            maxY = max(maxY, sub.frame.maxY)
        }
        let width = max(contentScroll?.contentView.bounds.width ?? 648, 648)
        doc.frame = NSRect(x: 0, y: 0, width: width, height: max(maxY + 16, 400))
    }

    // MARK: - 搜索过滤

    @objc private func searchChanged() {
        applySearchFilter(searchField?.stringValue ?? "")
    }

    private func applySearchFilter(_ query: String) {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        for (view, keywords) in cards {
            view.isHidden = !key.isEmpty && !keywords.localizedCaseInsensitiveContains(key)
        }
    }
}

// MARK: - 开关控件

/// 自绘开关：开启态用配色主题的强调色（系统 NSSwitch 固定系统蓝，无法与主题同步）
private final class NPToggle: NSView {
    var onChange: ((Bool) -> Void)?
    var isOn: Bool = false {
        didSet {
            guard isOn != oldValue else { return }
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        NotificationCenter.default.addObserver(
            self, selector: #selector(themeChanged),
            name: NPTheme.didChange, object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func themeChanged() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let palette = NPTheme.palette
        let trackHeight = min(bounds.height, 24)
        let track = NSRect(x: 0, y: (bounds.height - trackHeight) / 2,
                           width: bounds.width, height: trackHeight)
        let radius = trackHeight / 2
        let path = NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius)
        if isOn {
            palette.tabSelectedAccent.setFill()
            path.fill()
        } else {
            palette.fieldBackground.setFill()
            path.fill()
            palette.fieldStroke.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
        // 白色圆形滑块
        let knobDiameter = trackHeight - 4
        let knob = NSRect(x: isOn ? track.maxX - knobDiameter - 2 : track.minX + 2,
                          y: track.minY + 2, width: knobDiameter, height: knobDiameter)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: knob).fill()
    }

    override func mouseDown(with event: NSEvent) {
        isOn.toggle()
        onChange?(isOn)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityValue() -> Any? { isOn ? 1 : 0 }
    override func accessibilityPerformPress() -> Bool {
        isOn.toggle()
        onChange?(isOn)
        return true
    }
}

// MARK: - 可点击视图（侧栏条目）

/// 翻转坐标的内容文档视图：卡片自顶部往下排列
final class NPFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// 可点击视图（侧栏条目 / 图标选择卡），同时暴露为无障碍按钮
private final class ClickView: NSView {
    var onClick: (() -> Void)?
    /// 无障碍名称（卡片标题 / 页面名）
    var accessibilityTitle: String = ""

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { accessibilityTitle }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

// MARK: - 可交互下拉框控件

/// 设置卡片里的下拉框：灰底圆角 + 左侧旗标/色点 + 右侧 V 形箭头，
/// 点击后由 NPDropdownPanel 弹出选项层（悬停预览 → 提交应用）。
final class NPDropdownFieldView: NSView {
    var onClicked: (() -> Void)?
    /// 当前打开的选项弹层（再次点击时由弹层的事件监控负责关闭）
    weak var activePanel: NPDropdownPanel?

    private let flagLabel: NSTextField?
    private let dotView: NSView?
    private let valueLabel: NSTextField

    init(text: String, flag: String?, dotColor: NSColor?, width: CGFloat) {
        let palette = NPTheme.palette
        var x: CGFloat = 10
        if let flag {
            let label = NSTextField(labelWithString: flag)
            label.font = NPUI.font(13)
            label.isSelectable = false
            label.frame = NSRect(x: x, y: 8, width: 24, height: 18)
            flagLabel = label
            dotView = nil
            x += 28
        } else if let dotColor {
            let dot = NSView(frame: NSRect(x: x + 2, y: 12, width: 10, height: 10))
            dot.wantsLayer = true
            dot.layer?.backgroundColor = dotColor.cgColor
            dot.layer?.cornerRadius = 5
            dot.layer?.borderWidth = 1
            dot.layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
            flagLabel = nil
            dotView = dot
            x += 20
        } else {
            flagLabel = nil
            dotView = nil
        }

        valueLabel = NSTextField(labelWithString: text)
        valueLabel.font = NPUI.font(12)
        valueLabel.textColor = palette.fieldText
        valueLabel.isSelectable = false
        valueLabel.frame = NSRect(x: x, y: 9, width: max(width - x - 26, 20), height: 16)

        super.init(frame: NSRect(x: 16, y: 20, width: width, height: 34))
        wantsLayer = true
        if let flagLabel { addSubview(flagLabel) }
        if let dotView { addSubview(dotView) }
        addSubview(valueLabel)
        if let chevron = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil) {
            let chevronView = NSImageView(frame: NSRect(x: width - 22, y: 10, width: 12, height: 14))
            chevronView.image = chevron
            if #available(macOS 11.0, *) { chevronView.contentTintColor = palette.mutedText }
            addSubview(chevronView)
        }
        applyTheme()
        NotificationCenter.default.addObserver(
            self, selector: #selector(themeChanged),
            name: NPTheme.didChange, object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func themeChanged() { applyTheme() }

    private func applyTheme() {
        let palette = NPTheme.palette
        layer?.backgroundColor = palette.fieldBackground.cgColor
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        layer?.borderColor = palette.fieldStroke.cgColor
        valueLabel.textColor = palette.fieldText
    }

    override func layout() {
        super.layout()
        valueLabel.frame.size.width = bounds.width - valueLabel.frame.minX - 26
    }

    override func mouseDown(with event: NSEvent) {
        onClicked?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    // 子视图不参与命中测试：整块灰底都可点击。
    // 注意 hitTest 的 point 是父视图坐标，必须用 frame 判断（用 bounds 会把命中区错位到下方）
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
}

// MARK: - 胶囊内文字竖直居中

/// 定高胶囊里的文字竖直居中：NSTextField 默认从顶部开始绘制
private final class NPSettingsPillCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var result = super.drawingRect(forBounds: rect)
        let textHeight = cellSize(forBounds: rect).height
        result.origin.y = rect.midY - textHeight / 2
        result.size.height = textHeight
        return result
    }
}

// MARK: - 胶囊按钮（选中态强调色 / 置灰 / 中性）

final class NPPillButton: NPHandCursorButton {
    /// 选中态：强调色底 + 白字
    var isOn: Bool = false { didSet { render() } }
    /// 中性按钮（底栏 / 步进）：浅底描边
    var isNeutral: Bool = false { didSet { render() } }
    var isDisabled: Bool = false { didSet { render() } }
    var onSelect: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        target = self
        action = #selector(tapped)
        setAccessibilityLabel(title)
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func render() {
        // 标题可能晚于 init 赋值，标签在每次渲染时同步，保证 AX/辅助功能可按名称点按
        setAccessibilityLabel(title)
        let palette = NPTheme.palette
        let fill: NSColor
        let stroke: NSColor
        let text: NSColor
        if isDisabled {
            fill = palette.fieldBackground
            stroke = palette.fieldStroke
            text = palette.mutedText
        } else if isOn {
            fill = palette.tabSelectedAccent
            stroke = palette.tabSelectedAccent
            // 浅色强调主题（珍珠/薄雾等）上用深色文字，保证对比度
            text = palette.menuHoverText
        } else if isNeutral {
            fill = palette.textButtonFill
            stroke = palette.textButtonStroke
            text = palette.textButtonText
        } else {
            fill = palette.tabIdleFill
            stroke = palette.fieldStroke
            text = palette.fieldText
        }
        layer?.backgroundColor = fill.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = stroke.cgColor
        contentTintColor = text
        let attr: [NSAttributedString.Key: Any] = [
            .foregroundColor: text,
            .font: font ?? NPUI.font(12)
        ]
        attributedTitle = NSAttributedString(string: title, attributes: attr)
        isEnabled = !isDisabled
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        render()
    }

    @objc private func tapped() {
        guard !isDisabled else { return }
        onSelect?()
    }
}

// MARK: - 搜索框即时过滤

extension NPSettingsWindowController: NSTextFieldDelegate {
    /// 输入过程中即时过滤（自绘 NSTextField 不再有 NSSearchField 的自动触发）
    func controlTextDidChange(_ obj: Notification) {
        searchChanged()
    }
}
