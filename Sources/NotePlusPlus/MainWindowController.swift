import AppKit
import UniformTypeIdentifiers
import NotePlusCore

final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let menuBar = NPMenuBarView()
    private let toolBar = NPToolBarView()
    /// 现代分窗：标签栏与编辑器包在同一张圆角窗格里
    private let editorCard = NSView()
    private let tabStrip = NPTabStrip()
    private let container = NSView()
    /// 卡片外层的阴影承载视图：阴影画在 wrapper 上，卡片自身继续裁剪圆角内容
    private let editorShadow = NSView()
    private let statusShadow = NSView()
    /// 资源管理器侧栏的阴影承载视图（左右布局：左侧独立一列）
    private let explorerShadow = NSView()
    /// 底部独立圆角状态栏（随选中标签刷新）
    private let statusBar = NPStatusBar()
    /// 复制路径后在编辑器底部中央短暂显示的「已复制」提示
    private let copiedToast = NPCopiedToastView()
    private var copiedToastWorkItem: DispatchWorkItem?

    private var tabs: [EditorTabViewController] = []
    /// 启动时创建的空文档，会话恢复成功后会被移除，避免多出一个「未命名」标签
    private var welcomeTab: EditorTabViewController?
    private var selectedIndex = 0
    /// 编辑器配色跟随全局主题
    /// 编辑器配色跟随当前配色主题（背景 / 语法色随主题变化）
    private var theme: EditorTheme { NPTheme.colorTheme.editorTheme(isDark: NPTheme.palette.isDark) }
    private var fontSize: Double
    private var tabWidth: Int
    private var indentGuides: Bool
    /// 卡片圆角（设置窗口可调）
    private var cardRadius: CGFloat
    /// 关闭最后一个窗口时退出程序（false = 隐藏到 Dock）
    private var quitOnClose: Bool
    /// 编辑器自动换行
    private var editorWrap: Bool
    /// 字体平滑（当前仅记录偏好）
    private var fontSmooth: Bool
    /// 编辑过程中的防抖会话保存任务
    private var persistWorkItem: DispatchWorkItem?
    /// 会话恢复过程中不写入会话，避免把还没恢复完的标签列表覆盖掉
    private var isRestoringSession = false

    /// 界面缩放随设置变化，各栏高度按缩放因子计算（标题栏 35pt）
    private var menuHeight: CGFloat { NPUI.scaled(35) }
    private var toolHeight: CGFloat { NPUI.scaled(30) }
    private var tabHeight: CGFloat { NPUI.scaled(30) }
    /// 菜单栏左侧让出红黄绿按钮的宽度（系统按钮不随界面缩放，保持固定）
    private let menuTitleInset: CGFloat = 78
    /// 界面语言（设置窗口选择后记忆；当前仅简体中文可选）
    private var uiLanguage: String = "zh-CN"
    /// 各标签最近一次读写磁盘的修改时间，用于检测「被其他应用修改」
    private var knownModification: [ObjectIdentifier: Date] = [:]
    /// 轮询磁盘修改时间的定时器
    private var externalChangeTimer: Timer?
    /// 正在展示外部修改提示，避免重复弹窗
    private var isPromptingExternalChange = false
    /// 资源管理器侧边栏
    private let explorer = NPExplorerView()
    private var showExplorer = false
    /// 侧栏宽度（可拖拽调整，180–480，持久化到会话）
    private var explorerWidth: CGFloat = 230
    /// 右侧停靠区宽度（拖左缘分隔线调整）
    private var dockPanelWidth: CGFloat = 250
    /// 标签栏多行平铺（否则单行横向滚动）
    private var tabWrap = false
    /// 侧栏与编辑区之间的宽度拖拽条
    private let sidebarResizer = NPSidebarResizer()
    private let sidebarMinWidth: CGFloat = 180
    private let sidebarMaxWidth: CGFloat = 480

    /// 右侧停靠区：文档列表 / 文档结构图
    private let dock = NPDockContainerView()
    /// 面板打开顺序（数组顺序 = 从上到下），先点开的在上
    private var dockOrder: [NPDockPanelKind] = []
    private var dockCollapsed: Set<NPDockPanelKind> = []
    private var dockMaximized: NPDockPanelKind?
    /// 编辑时防抖刷新停靠面板数据
    private var dockRefreshWorkItem: DispatchWorkItem?
    /// 当前标签滚动区域的观察者（文档地图视口框用）
    private var scrollObserver: NSObjectProtocol?
    private weak var observedScrollView: NSScrollView?

    // MARK: - 分屏

    /// 右栏显示的标签下标（nil = 未分屏）
    private var rightIndex: Int?
    /// 当前焦点在哪一栏：状态栏 / 查找 / 保存等操作都作用在这一栏的标签上
    private enum ActivePane {
        case left
        case right
    }
    private var activePane: ActivePane = .left
    /// 右栏外壳：顶部标题条 + 内容区
    private let secondaryPane = NSView()
    private let secondaryHeader = NPPaneHeaderView()
    private let secondaryContent = NSView()
    /// 左右两栏之间的 1pt 分隔线
    private let splitDivider = NSView()
    private var secondaryHeaderHeight: CGFloat { NPUI.scaled(22) }
    /// 点击编辑器判断焦点落在哪一栏（AppKit 没有直接的「哪个分栏获得焦点」回调）
    private var paneClickMonitor: Any?

    // MARK: - 宏

    private let macro = NPMacroController()
    /// 跨文件搜索的请求序号：旧请求晚到时直接丢弃
    private var searchGeneration = 0

    // MARK: - 更新检查

    /// 更新中心覆盖层（打开期间盖在内容区最上层）
    private var updateCenter: NPUpdateCenterView?
    /// 更新中心的 Esc 监听
    private var updateCenterMonitor: Any?
    /// 远端是否存在比当前版本新的正式版（标题栏按钮强调色提示）
    private var updateAvailable = false

    init() {
        let session = SessionStore.shared
        // 恢复上次的外观模式（亮 / 暗 / 跟随系统）
        NPTheme.apply(NPThemeMode(rawValue: session.appearanceMode) ?? .system, notify: false)
        self.fontSize = session.fontSize
        self.tabWidth = session.tabWidth
        self.indentGuides = session.indentGuides
        self.cardRadius = CGFloat(session.cornerRadius)
        self.quitOnClose = session.quitOnClose
        self.editorWrap = session.editorWrap
        self.fontSmooth = session.fontSmooth
        // 恢复配色主题 / 界面缩放 / 界面字体 / 界面语言（不广播，buildUI 完成后统一刷新）
        NPTheme.applyColorTheme(session.colorTheme, notify: false)
        NPUI.restore(scale: session.uiScale, fontName: session.uiFontName)
        uiLanguage = session.language
        showExplorer = session.showExplorer
        explorerWidth = CGFloat(session.explorerWidth)
        tabWrap = session.tabWrap
        // 右侧停靠面板按上次会话的打开顺序恢复
        dockOrder = session.dockPanels.split(separator: ",").compactMap { NPDockPanelKind(rawValue: String($0)) }
        dockPanelWidth = CGFloat(session.dockWidth)
        // 资源管理器文件夹必须在 buildUI / restoreSession 之前取出来：
        // 这期间可能触发 persistSession()，会把 explorerPath 覆盖成空
        let savedExplorerPaths = session.explorerPath

        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 60, width: 1100, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "NotePlus+"
        // 标题栏不再显示文字（标题信息由标签栏与状态栏承载）
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 640, height: 420)
        super.init(window: window)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )

        // 内容延伸到标题栏：窗口内菜单栏并入最上方，与红黄绿按钮同排
        window.titlebarAppearsTransparent = true
        // 根视图换成支持文件拖放的容器：从 Finder / 桌面拖入文件即可打开
        window.contentView = NPFileDropView(frame: NSRect(origin: .zero, size: window.frame.size))
        window.delegate = self
        buildUI()
        restoreWindowFrame()
        restoreSession()
        applyEditorGlobals()
        // 恢复资源管理器上次打开的文件夹（多个以换行分隔，兼容旧版单路径）
        if let raw = savedExplorerPaths, !raw.isEmpty {
            for path in raw.split(separator: "\n") where !path.isEmpty {
                explorer.addFolder(URL(fileURLWithPath: String(path)))
            }
        }
        // 子视图在属性初始化阶段就已创建（早于外观模式设置），这里统一广播一次刷新配色
        NotificationCenter.default.post(name: NPTheme.didChange, object: nil)
        startExternalChangeWatcher()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func buildUI() {
        guard let content = window?.contentView as? NPFileDropView else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = NPTheme.palette.windowBackground.cgColor
        // 拖入文件后逐个打开（已打开的文件会自动切换到对应标签）
        content.onDropFiles = { [weak self] urls in
            for url in urls { self?.openFile(url) }
        }
        content.addSubview(menuBar)
        content.addSubview(explorerShadow)
        content.addSubview(editorShadow)
        content.addSubview(statusShadow)
        // 拖拽条最后加入，保证压在两列之上可被点中
        sidebarResizer.onResize = { [weak self] width in self?.setExplorerWidth(width) }
        sidebarResizer.onResizeEnd = { [weak self] in self?.persistSession() }
        content.addSubview(sidebarResizer)
        copiedToast.isHidden = true
        copiedToast.cornerRadius = cardRadius
        content.addSubview(copiedToast)
        editorShadow.wantsLayer = true
        statusShadow.wantsLayer = true
        explorerShadow.wantsLayer = true
        editorShadow.addSubview(editorCard)
        statusShadow.addSubview(statusBar)
        explorerShadow.addSubview(explorer)

        editorCard.wantsLayer = true
        editorCard.addSubview(toolBar)
        editorCard.addSubview(tabStrip)
        editorCard.addSubview(container)

        // 分屏右栏：顶部一条窄标题栏（显示右栏文件名 / 点开换文档），下面是编辑区
        splitDivider.wantsLayer = true
        splitDivider.isHidden = true
        secondaryPane.isHidden = true
        secondaryHeader.onPick = { [weak self] in self?.showRightPanePicker() }
        secondaryHeader.onClose = { [weak self] in self?.disableSplit() }
        secondaryPane.addSubview(secondaryHeader)
        secondaryPane.addSubview(secondaryContent)
        editorCard.addSubview(splitDivider)
        editorCard.addSubview(secondaryPane)
        explorer.isHidden = !showExplorer
        explorer.onRequestOpenFolder = { [weak self] in self?.openFolder() }
        explorer.onOpenFile = { [weak self] url in self?.openFile(url) }
        explorer.onClose = { [weak self] in self?.setExplorerVisible(false) }
        explorer.onFoldersChanged = { [weak self] in self?.persistSession() }
        applyCardStyle()

        statusBar.onEncodingClick = { [weak self] in
            guard let self, let tab = self.current, !tab.isImageTab else { return }
            self.statusBar.popUpEncodingMenu(tab.makeEncodingMenu())
        }
        statusBar.onLineEndingClick = { [weak self] in
            guard let self, let tab = self.current, !tab.isImageTab else { return }
            self.statusBar.popUpLineEndingMenu(self.makeLineEndingMenu())
        }
        statusBar.onLanguageClick = { [weak self] in
            guard let self, let tab = self.current, !tab.isImageTab else { return }
            self.statusBar.popUpLanguageMenu(self.makeLanguageMenu())
        }
        statusBar.onPathCopied = { [weak self] in
            self?.showCopiedToast()
        }

        menuBar.leadingInset = menuTitleInset
        menuBar.menus = makeMenus()
        toolBar.target = self
        toolBar.items = makeToolItems()

        // 右侧停靠区挂在编辑卡片内、工具栏下方
        editorCard.addSubview(dock)
        dock.isHidden = dockOrder.isEmpty
        configureDockCallbacks()
        refreshDock()

        tabStrip.singleRowHeight = tabHeight
        tabStrip.wrapsRows = tabWrap
        tabStrip.onToggleWrap = { [weak self] in self?.toggleTabWrap() }
        tabStrip.onSelect = { [weak self] index in
            self?.select(index: index)
        }
        tabStrip.onClose = { [weak self] index in
            self?.closeTab(at: index)
        }
        tabStrip.onPin = { [weak self] index in
            self?.togglePin(at: index)
        }
        tabStrip.onContextMenu = { [weak self] index, _ in
            self?.makeTabContextMenu(at: index)
        }
        // 标签增删后行数可能变化，需重算标签栏高度（多行平铺）
        tabStrip.onItemsChanged = { [weak self] in
            self?.syncTabStripHeight()
        }

        // 宏：状态变化刷新菜单/工具栏，提示走 toast
        macro.onMessage = { [weak self] text in self?.showToast(text) }
        macro.onChange = { [weak self] in self?.refreshMacroUI() }
        installPaneClickMonitor()

        layoutChrome(in: content.bounds)
        welcomeTab = newDocument()
    }

    func windowDidResize(_ notification: Notification) {
        guard let content = window?.contentView else { return }
        layoutChrome(in: content.bounds)
        if !isRestoringSession { schedulePersist() }
    }

    func windowDidMove(_ notification: Notification) {
        if !isRestoringSession { schedulePersist() }
    }

    // 全屏时红黄绿按钮隐藏，菜单整体左移贴边；退出全屏后让回按钮宽度
    func windowDidEnterFullScreen(_ notification: Notification) {
        menuBar.leadingInset = 10
        if let content = window?.contentView { layoutChrome(in: content.bounds) }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        menuBar.leadingInset = menuTitleInset
        if let content = window?.contentView { layoutChrome(in: content.bounds) }
    }

    /// 现代分窗样式：主窗格是一张带细边框的圆角卡片（圆角半径跟随设置）
    private func applyCardStyle() {
        let palette = NPTheme.palette
        if let content = window?.contentView as? NPFileDropView {
            content.overlayCornerRadius = cardRadius
            content.refreshOverlayTheme()
        }
        editorCard.layer?.backgroundColor = palette.cardBackground.cgColor
        editorCard.layer?.cornerRadius = cardRadius
        editorCard.layer?.borderWidth = 1
        editorCard.layer?.borderColor = palette.cardStroke.cgColor
        editorCard.layer?.masksToBounds = true
        // 资源管理器同样是独立圆角卡片（左右布局的左侧一列）
        explorer.wantsLayer = true
        explorer.layer?.cornerRadius = cardRadius
        explorer.layer?.borderWidth = 1
        explorer.layer?.borderColor = palette.cardStroke.cgColor
        explorer.layer?.masksToBounds = true
        applyShadow(editorShadow)
        applyShadow(statusShadow)
        applyShadow(explorerShadow)
        // 标签与编辑器所在的容器铺编辑器底色，避免留白处透出窗口灰
        container.wantsLayer = true
        container.layer?.backgroundColor = palette.cardBackground.cgColor
    }

    private func layoutChrome(in bounds: NSRect) {
        let menuTop = bounds.height - menuHeight
        menuBar.frame = NSRect(x: 0, y: menuTop, width: bounds.width, height: menuHeight)

        // 上方左右两列（左：资源管理器；右：工具栏 + 标签栏 + 编辑区），状态栏整条横跨窗口底部
        let inset: CGFloat = NPUI.scaled(8)
        let statusHeight: CGFloat = NPUI.scaled(28)
        let paneGap: CGFloat = 8
        let cardTop = menuTop - inset
        let cardBottom = inset + statusHeight + paneGap
        let cardHeight = max(cardTop - cardBottom, 0)
        // 侧栏宽度：拖拽值夹在 180–480 之间，同时给右侧编辑区至少留 260 宽
        let maxSidebarWidth = max(sidebarMinWidth,
                                  min(sidebarMaxWidth, bounds.width - inset * 2 - paneGap - 260))
        let sidebarWidth = min(max(explorerWidth, sidebarMinWidth), maxSidebarWidth)
        let columnX = inset + (showExplorer ? sidebarWidth + paneGap : 0)
        let columnWidth = max(bounds.width - inset - columnX, 0)

        explorer.isHidden = !showExplorer
        explorerShadow.isHidden = !showExplorer
        explorer.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: cardHeight)
        explorerShadow.frame = NSRect(x: inset, y: cardBottom, width: sidebarWidth, height: cardHeight)

        // 拖拽条正好铺在两列之间的缝隙里，不影响两侧滚动条
        sidebarResizer.isHidden = !showExplorer
        sidebarResizer.currentWidth = sidebarWidth
        sidebarResizer.frame = NSRect(x: inset + sidebarWidth, y: cardBottom,
                                      width: paneGap, height: cardHeight)

        statusShadow.frame = NSRect(x: inset, y: inset,
                                    width: max(bounds.width - inset * 2, 0), height: statusHeight)
        statusBar.frame = statusShadow.bounds
        editorShadow.frame = NSRect(x: columnX, y: cardBottom, width: columnWidth, height: cardHeight)
        editorCard.frame = editorShadow.bounds
        let cardWidth = editorCard.bounds.width
        // 提示气泡严格居中于编辑器卡片（而非按窗口宽度估算）
        let toastSize = copiedToast.preferredSize
        copiedToast.frame = NSRect(
            x: editorShadow.frame.midX - toastSize.width / 2,
            y: statusShadow.frame.maxY + 16,
            width: toastSize.width,
            height: toastSize.height
        )
        applyShadow(editorShadow)
        applyShadow(statusShadow)
        applyShadow(explorerShadow)

        // 右侧停靠区：宽度来自用户拖拽（160–480），并给编辑区至少留 260pt
        let dockWidth = dockOrder.isEmpty
            ? 0
            : min(max(dockPanelWidth, 160), max(min(480, cardWidth - 260), 160))
        let mainWidth = max(cardWidth - dockWidth, 0)
        let toolY = max(cardHeight - toolHeight, 0)
        // 多行平铺时标签栏按需变高（最多 6 行），编辑器相应让出高度；至少给编辑器留 60pt
        let wrappedHeight = tabStrip.preferredHeight(forWidth: mainWidth) ?? tabHeight
        let tabsHeight = tabWrap
            ? max(min(wrappedHeight, toolY - 60), min(tabHeight, max(toolY, 0)))
            : tabHeight
        let tabY = max(toolY - tabsHeight, 0)
        toolBar.frame = NSRect(x: 0, y: toolY, width: cardWidth, height: min(toolHeight, cardHeight))
        tabStrip.frame = NSRect(x: 0, y: tabY, width: mainWidth, height: min(tabsHeight, max(toolY, 0)))

        // 分屏：左右各占一半（中间 1pt 分隔线），右栏顶部留出标题条
        let splitOn = isSplit
        let dividerWidth: CGFloat = splitOn ? 1 : 0
        let leftWidth = splitOn ? max(floor((mainWidth - dividerWidth) / 2), 120) : mainWidth
        container.frame = NSRect(x: 0, y: 0, width: leftWidth, height: tabY)
        splitDivider.isHidden = !splitOn
        splitDivider.layer?.backgroundColor = NPTheme.palette.cardStroke.cgColor
        splitDivider.frame = NSRect(x: leftWidth, y: 0, width: dividerWidth, height: tabY)
        secondaryPane.isHidden = !splitOn
        secondaryPane.frame = NSRect(x: leftWidth + dividerWidth, y: 0,
                                     width: max(mainWidth - leftWidth - dividerWidth, 0), height: tabY)
        let headerHeight = splitOn ? min(secondaryHeaderHeight, secondaryPane.bounds.height) : 0
        secondaryHeader.frame = NSRect(x: 0, y: secondaryPane.bounds.height - headerHeight,
                                       width: secondaryPane.bounds.width, height: headerHeight)
        secondaryContent.frame = NSRect(x: 0, y: 0, width: secondaryPane.bounds.width,
                                        height: max(secondaryPane.bounds.height - headerHeight, 0))

        dock.isHidden = dockOrder.isEmpty
        dock.currentWidth = dockWidth
        dock.frame = NSRect(x: mainWidth, y: 0, width: dockWidth, height: toolY)

        menuBar.relayout()
        toolBar.relayout()
        tabStrip.relayout()
        placeTabViews()
    }

    /// 把每个标签的视图放到它该在的栏里：左栏当前标签、右栏分屏标签，其余隐藏。
    private func placeTabViews() {
        let splitOn = isSplit
        for (index, tab) in tabs.enumerated() {
            var target: NSView?
            if index == selectedIndex {
                target = container
            } else if splitOn, index == rightIndex {
                target = secondaryContent
            }
            tab.view.isHidden = target == nil
            guard let pane = target else { continue }
            if tab.view.superview !== pane {
                pane.addSubview(tab.view)
            }
            tab.view.frame = pane.bounds
        }
        updateSecondaryHeader()
    }

    /// 右栏标题条：显示右栏文档名，并在未分屏时清空
    private func updateSecondaryHeader() {
        guard isSplit, let index = rightIndex, tabs.indices.contains(index) else {
            secondaryHeader.title = ""
            return
        }
        let tab = tabs[index]
        secondaryHeader.title = "右栏 · " + tab.document.title
    }

    /// 卡片投影：暗色下加重保证可见，亮色收得很淡以免把 #FDFDFD 窗口底色压灰
    private func applyShadow(_ view: NSView) {
        guard let layer = view.layer else { return }
        let palette = NPTheme.palette
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = palette.isDark ? 0.40 : 0.05
        layer.shadowRadius = palette.isDark ? 9 : 4
        // AppKit 坐标 y 向上，负值让阴影落在卡片下方
        layer.shadowOffset = NSSize(width: 0, height: palette.isDark ? -3 : -2)
        layer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: view.bounds.size),
                                  cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)
    }

    /// 当前操作目标：分屏时取焦点所在那一栏的标签
    private var current: EditorTabViewController? {
        switch activePane {
        case .left:
            guard tabs.indices.contains(selectedIndex) else { return nil }
            return tabs[selectedIndex]
        case .right:
            guard let index = rightIndex, tabs.indices.contains(index) else { return nil }
            return tabs[index]
        }
    }

    /// 右栏是否处于分屏状态
    private var isSplit: Bool {
        guard let index = rightIndex, tabs.indices.contains(index) else { return false }
        return index != selectedIndex
    }

    /// 新建文档默认命名：新文件 1.txt / 新文件 2.txt …（取当前未被占用的最小编号）
    private func nextUntitledName() -> String {
        let prefix = "新文件 "
        let suffix = ".txt"
        var used: Set<Int> = []
        for tab in tabs where tab.document.fileURL == nil {
            let name = tab.document.displayName
            guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { continue }
            if let number = Int(name.dropFirst(prefix.count).dropLast(suffix.count)) {
                used.insert(number)
            }
        }
        var index = 1
        while used.contains(index) { index += 1 }
        return "\(prefix)\(index)\(suffix)"
    }

    @discardableResult
    func newDocument(text: String = "", document: EditorDocument? = nil, isLargeFile: Bool = false) -> EditorTabViewController {
        let doc: EditorDocument
        if let document {
            doc = document
        } else {
            var fresh = EditorDocument()
            fresh.displayName = nextUntitledName()
            doc = fresh
        }
        let controller = EditorTabViewController(
            document: doc,
            text: text,
            theme: theme,
            fontSize: fontSize,
            tabWidth: tabWidth,
            isLargeFile: isLargeFile
        )
        attach(controller)
        select(index: tabs.count - 1)
        return controller
    }

    /// 接上标题 / 内容 / 状态栏回调与全局外观设置（不挂视图、不入标签列表）
    private func bindTabCallbacks(_ controller: EditorTabViewController) {
        controller.onTitleChange = { [weak self] tab in
            self?.updateTitle(for: tab)
            self?.scheduleDockRefresh()
        }
        controller.onContentChange = { [weak self] _ in
            self?.schedulePersist()
            self?.scheduleDockRefresh()
        }
        controller.onStatusChange = { [weak self] tab in
            guard let self, self.current === tab else { return }
            self.refreshStatusBar()
        }
        controller.setIndentGuides(indentGuides)
        // 全局换行设置只在新标签建立时生效（applyEditorGlobals 只处理已存在的标签）
        if !controller.isImageTab {
            controller.engine.wrapsText = editorWrap
            // 宏录制：编辑器的每一次文本替换都上报
            controller.engine.onUserEdit = { [weak self, weak controller] range, replacement in
                guard let self, let controller else { return }
                self.macro.record(range: range, replacement: replacement, from: controller)
            }
            // 编辑器上的文件拖放与窗口根视图同一套处理：拖入显示高亮框，松手打开
            controller.engine.onFileDragHover = { [weak self] entered in
                guard let self, let drop = self.window?.contentView as? NPFileDropView else { return }
                entered ? drop.showDropOverlay() : drop.hideDropOverlay()
            }
            controller.engine.onFileDrop = { [weak self] urls in
                guard let self else { return false }
                for url in urls { self.openFile(url) }
                return true
            }
        }
    }

    /// 把新建的标签控制器挂进编辑区容器，并接上标题 / 内容 / 状态栏回调
    @discardableResult
    private func attach(_ controller: EditorTabViewController) -> EditorTabViewController {
        bindTabCallbacks(controller)
        controller.view.frame = container.bounds
        controller.view.autoresizingMask = [.width, .height]
        container.addSubview(controller.view)
        tabs.append(controller)
        scheduleDockRefresh()
        return controller
    }

    private func select(index: Int) {
        guard tabs.indices.contains(index) else { return }
        // 惰性恢复：首次切到该标签时才从磁盘 / 快照读内容
        loadPendingContentIfNeeded(for: tabs[index])
        // 加载过程可能移除失效的占位标签，重新校验
        guard tabs.indices.contains(index) else { return }
        let previousLeft = selectedIndex
        selectedIndex = index
        activePane = .left
        // 分屏时两栏不能显示同一个标签：点中的正是右栏那个标签就把两栏内容互换
        // （重复点当前左栏标签不动，避免误触发交换）
        if var right = rightIndex, index != previousLeft {
            if right == index {
                if tabs.indices.contains(previousLeft), previousLeft != index {
                    right = previousLeft
                } else if index + 1 < tabs.count {
                    right = index + 1
                } else if index > 0 {
                    right = index - 1
                }
            }
            rightIndex = (right != index && tabs.indices.contains(right)) ? right : nil
        }
        placeTabViews()
        macro.stopIfRecordingSwitched(to: tabs[index])
        tabStrip.items = tabs.map { tabItem(for: $0) }
        tabStrip.selectedIndex = index
        window?.title = "\(tabs[index].document.title) — NotePlus+"
        window?.makeFirstResponder(tabs[index].focusTarget)
        refreshStatusBar()
        // 资源管理器中同步高亮当前打开的文件（恢复会话时不做，避免启动就展开目录）
        if showExplorer, !isRestoringSession, let url = tabs[index].document.fileURL {
            explorer.revealFile(url)
        }
        // 记住当前选中的标签（恢复会话时定位到同一个标签）
        if !isRestoringSession { schedulePersist() }
        refreshDock()
    }

    /// 用当前标签的数据刷新底部状态栏
    private func refreshStatusBar() {
        guard let tab = current else { return }
        let snapshot = tab.statusSnapshot()
        statusBar.update(
            name: snapshot.name,
            path: snapshot.path,
            position: snapshot.position,
            lines: snapshot.lines,
            chars: snapshot.chars,
            ending: snapshot.ending,
            encoding: snapshot.encoding,
            language: snapshot.language
        )
    }

    /// 复制路径后在编辑器底部中央显示「已复制」，约 1.2 秒后淡出。
    private func showCopiedToast() { showToast("已复制") }

    /// 在编辑器底部中央显示一条简短提示，约 1.2 秒后淡出。
    private func showToast(_ text: String) {
        copiedToastWorkItem?.cancel()
        copiedToast.applyTheme()
        copiedToast.setMessage(text)
        copiedToast.alphaValue = 1
        copiedToast.isHidden = false
        // 文案长度不同，气泡宽度变化后重新居中
        if let content = window?.contentView { layoutChrome(in: content.bounds) }

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                self.copiedToast.animator().alphaValue = 0
            }, completionHandler: {
                self.copiedToast.isHidden = true
                self.copiedToast.alphaValue = 1
            })
        }
        copiedToastWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    private func select(tab: EditorTabViewController) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        select(index: index)
    }

    func openDocument() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.text, .plainText, .sourceCode, .image]
        panel.begin { [weak self] result in
            guard result == .OK, let self else { return }
            for url in panel.urls { self.openFile(url) }
        }
    }

    /// 打开单个文件（已打开则切换过去）；资源管理器中点击文件也走这里
    func openFile(_ url: URL) {
        if let existing = tabs.first(where: { $0.document.fileURL == url }) {
            select(tab: existing)
            return
        }
        // 图片走只读预览标签
        if FileKind.isImageExtension(url.pathExtension) {
            openImageTab(url)
            return
        }
        // 大文件先出标签再后台解码，避免点开时整个应用卡住
        if FileKind.isLargeFile(at: url) {
            let tab = makeLargePlaceholderTab(url: url, isPinned: false)
            startLoadingLargeFile(url: url, into: tab)
            return
        }
        do {
            let loaded = try DocumentStore.shared.load(url: url)
            newDocument(text: loaded.text, document: loaded.document, isLargeFile: loaded.isLarge)
        } catch {
            showError(error, context: "打开 \(url.lastPathComponent) 失败")
        }
    }

    /// 大文件占位标签：先按文件名出标签，文本稍后由后台读入
    private func makeLargePlaceholderTab(url: URL, isPinned: Bool) -> EditorTabViewController {
        let doc = EditorDocument(
            fileURL: url,
            displayName: url.lastPathComponent,
            encoding: .utf8,
            lineEnding: .lf,
            isDirty: false,
            language: Language.detect(fileURL: url),
            bookmarks: [],
            lastSavedHash: ""
        )
        let tab = newDocument(text: "", document: doc, isLargeFile: true)
        tab.isPinned = isPinned
        tab.beginLoadingLargeFile()
        return tab
    }

    /// 后台读取 + 解码 + 算行首，全部就绪后一次性灌进编辑器
    private func startLoadingLargeFile(url: URL, into tab: EditorTabViewController) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let loaded = try DocumentStore.shared.load(url: url)
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard self.tabs.contains(where: { $0 === tab }) else { return }
                    // 先灌文本让内容尽快出来，行首缓存由引擎在后台补算
                    tab.finishLoadingLargeFile(loaded, lineStarts: nil)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard self.tabs.contains(where: { $0 === tab }) else { return }
                    if let index = self.tabs.firstIndex(where: { $0 === tab }) {
                        self.closeTab(at: index)
                    }
                    self.showError(error, context: "打开 \(url.lastPathComponent) 失败")
                }
            }
        }
    }

    /// 以只读预览标签打开图片；解码失败时提示无法打开
    private func openImageTab(_ url: URL) {
        guard let imageDocument = NPImageLoader.load(url: url) else {
            let alert = NSAlert()
            alert.messageText = "无法打开 \(url.lastPathComponent)"
            alert.informativeText = "该图片无法解码，可能是格式不受支持或文件已损坏。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "好")
            alert.runModal()
            return
        }
        let controller = EditorTabViewController(imageDocument: imageDocument, theme: theme)
        attach(controller)
        select(index: tabs.count - 1)
    }

    // MARK: - 资源管理器

    /// 设置侧栏宽度（拖拽回调）：夹到 180–480，并给编辑区留出最小宽度
    private func setExplorerWidth(_ width: CGFloat) {
        guard let content = window?.contentView else { return }
        let inset: CGFloat = NPUI.scaled(8)
        let paneGap: CGFloat = 8
        let maxWidth = max(sidebarMinWidth,
                           min(sidebarMaxWidth, content.bounds.width - inset * 2 - paneGap - 260))
        let clamped = min(max(width, sidebarMinWidth), maxWidth).rounded()
        guard abs(clamped - explorerWidth) > 0.5 else { return }
        explorerWidth = clamped
        layoutChrome(in: content.bounds)
    }

    /// 显示 / 隐藏资源管理器侧边栏
    func setExplorerVisible(_ visible: Bool) {
        guard visible != showExplorer else { return }
        showExplorer = visible
        explorer.isHidden = !visible
        toolBar.items = makeToolItems()
        menuBar.menus = makeMenus()
        if let content = window?.contentView {
            layoutChrome(in: content.bounds)
        }
        persistSession()
    }

    func toggleExplorer() { setExplorerVisible(!showExplorer) }

    /// 切换标签栏「多行平铺 / 单行滚动」
    func toggleTabWrap() { setTabWrap(!tabWrap) }

    /// 设置标签栏溢出方式：true = 多行平铺，false = 单行横向滚动
    func setTabWrap(_ on: Bool) {
        guard on != tabWrap else { return }
        tabWrap = on
        tabStrip.wrapsRows = on
        if let content = window?.contentView { layoutChrome(in: content.bounds) }
        persistSession()
    }

    /// 标签增删 / 标题变化后，多行平铺所需高度可能变了（行数增减），需要时重排界面
    private func syncTabStripHeight() {
        guard tabWrap, let content = window?.contentView else { return }
        let width = tabStrip.frame.width
        guard width > 1 else { return }
        let needed = tabStrip.preferredHeight(forWidth: width) ?? tabHeight
        guard abs(tabStrip.frame.height - needed) > 0.5 else { return }
        layoutChrome(in: content.bounds)
    }

    func saveDocument(saveAs: Bool = false) {
        guard let tab = current else { return }
        // 图片标签是只读预览，禁止保存以免覆盖原图
        guard !tab.isImageTab else {
            showToast("图片为只读预览，不能保存")
            return
        }
        if saveAs || tab.document.fileURL == nil {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = tab.document.displayName
            panel.allowedContentTypes = [.plainText]
            panel.begin { [weak self] result in
                guard result == .OK, let url = panel.url, let self else { return }
                self.performSave(tab: tab, url: url)
            }
            return
        }
        performSave(tab: tab, url: tab.document.fileURL)
    }

    /// 打开文件夹：追加为资源管理器根目录并在侧边栏展示（可一次选多个，点击文件才打开）。
    func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "选择文件夹，在资源管理器中浏览并打开文件（可多选）"
        panel.prompt = "打开"
        panel.begin { [weak self] result in
            guard result == .OK, !panel.urls.isEmpty, let self else { return }
            for url in panel.urls {
                self.explorer.addFolder(url)
            }
            self.setExplorerVisible(true)
        }
    }

    /// 保存全部：已有文件的标签直接写盘；未关联文件的新文档逐个走「另存为」面板。
    func saveAllDocuments() {
        var hasFailure = false
        for tab in tabs where tab.document.fileURL != nil && !tab.isImageTab {
            // 惰性占位标签：无未保存修改时磁盘内容已是最新，跳过；
            // 有快照（可能未保存）则先加载真实内容再保存，避免把空文本写盘
            if tab.isContentPending {
                guard tab.document.isDirty else { continue }
                loadPendingContentIfNeeded(for: tab)
                guard !tab.isContentPending, tabs.contains(where: { $0 === tab }) else { continue }
            }
            do {
                try DocumentStore.shared.save(text: tab.engine.text, document: &tab.document, to: tab.document.fileURL)
                updateTitle(for: tab)
                recordModification(for: tab)
            } catch {
                hasFailure = true
                showError(error, context: "保存 \(tab.document.displayName) 失败")
            }
        }
        if !hasFailure {
            persistSession()
        }
        // 未关联文件的新文档不止当前一个：排队依次保存（取消某个不影响后续）
        let untitled = tabs.filter { $0.document.fileURL == nil && $0.document.isDirty }
        saveUntitledTabs(untitled)
    }

    /// 依次为未关联文件的新文档弹出「另存为」面板
    private func saveUntitledTabs(_ queue: [EditorTabViewController]) {
        guard let tab = queue.first else { return }
        let remaining = Array(queue.dropFirst())
        guard let index = tabs.firstIndex(of: tab) else {
            saveUntitledTabs(remaining)
            return
        }
        select(index: index)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = tab.document.displayName
        panel.allowedContentTypes = [.plainText]
        panel.begin { [weak self] result in
            guard let self else { return }
            if result == .OK, let url = panel.url {
                self.performSave(tab: tab, url: url)
            }
            // 取消也继续处理后面的文档，避免「全部保存」只保存到一个
            self.saveUntitledTabs(remaining)
        }
    }

    private func performSave(tab: EditorTabViewController, url: URL?) {
        do {
            try DocumentStore.shared.save(text: tab.engine.text, document: &tab.document, to: url)
            updateTitle(for: tab)
            // 自己写入后更新基准时间，避免被误判为「外部修改」
            recordModification(for: tab)
            // 保存后立即更新会话：清除未保存快照，避免下次启动恢复成旧状态
            persistSession()
        } catch {
            showError(error, context: "保存失败")
        }
    }

    // MARK: - 外部修改检测

    /// 每 2 秒检查一次已关联文件的标签，发现被其他应用修改后提示是否重新加载
    private func startExternalChangeWatcher() {
        externalChangeTimer?.invalidate()
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.checkExternalChanges()
        }
        // .common 模式：菜单弹出 / 拖动时也继续轮询
        RunLoop.main.add(timer, forMode: .common)
        externalChangeTimer = timer
    }

    private func fileModificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// 记录标签当前对应的磁盘修改时间（保存 / 重新加载后调用）
    private func recordModification(for tab: EditorTabViewController) {
        guard let url = tab.document.fileURL, let date = fileModificationDate(of: url) else { return }
        knownModification[ObjectIdentifier(tab)] = date
    }

    private func checkExternalChanges() {
        guard !isPromptingExternalChange else { return }
        for tab in tabs where !tab.isImageTab {
            guard let url = tab.document.fileURL, let date = fileModificationDate(of: url) else { continue }
            let key = ObjectIdentifier(tab)
            guard let known = knownModification[key] else {
                // 首次见到该标签（打开 / 恢复会话）：以当前磁盘时间为基准
                knownModification[key] = date
                continue
            }
            guard date.timeIntervalSince(known) > 1 else { continue }
            // 已有面板在展示时先跳过，下一轮再提示
            guard window?.attachedSheet == nil else { return }
            promptExternalChange(for: tab, newDate: date)
            return
        }
    }

    private func promptExternalChange(for tab: EditorTabViewController, newDate: Date) {
        isPromptingExternalChange = true
        // 先更新基准，保证用户选择后不会马上再次提示
        knownModification[ObjectIdentifier(tab)] = newDate

        let alert = NSAlert()
        alert.messageText = "“\(tab.document.displayName)”已被其他应用修改"
        alert.informativeText = tab.document.isDirty
            ? "磁盘上的内容已变化，当前标签还有未保存的修改。重新加载会丢弃这些修改。"
            : "磁盘上的内容已变化，是否重新加载最新内容？"
        alert.addButton(withTitle: "重新加载")
        alert.addButton(withTitle: "保留当前内容")

        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.isPromptingExternalChange = false
            guard response == .alertFirstButtonReturn else { return }
            if tab.reloadFromDisk() {
                self.recordModification(for: tab)
                self.updateTitle(for: tab)
                self.persistSession()
            }
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    func closeCurrentTab() {
        closeTab(at: selectedIndex)
    }

    private func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        select(index: index)
        let tab = tabs[index]
        if tab.document.isDirty {
            let alert = NSAlert()
            alert.messageText = "“\(tab.document.displayName)”有未保存的修改"
            alert.informativeText = "是否先保存？"
            alert.addButton(withTitle: "保存")
            alert.addButton(withTitle: "不保存")
            alert.addButton(withTitle: "取消")
            let result = alert.runModal()
            if result == .alertFirstButtonReturn { saveDocument() }
            if result == .alertThirdButtonReturn { return }
        }
        tab.view.removeFromSuperview()
        knownModification.removeValue(forKey: ObjectIdentifier(tab))
        tabs.remove(at: index)
        // 分屏下标随删除左移；被删的正是右栏、或剩不到两个标签时关闭分屏
        if let right = rightIndex {
            if right == index {
                rightIndex = nil
            } else if right > index {
                rightIndex = right - 1
            }
        }
        if tabs.count < 2 { rightIndex = nil }
        if tabs.isEmpty {
            newDocument()
        } else {
            select(index: min(index, tabs.count - 1))
            persistSession()
        }
    }

    // MARK: - 标签右键菜单

    /// 标签栏右键菜单：新建、关闭（可批量）、置顶、复制路径 / 定位文件
    private func makeTabContextMenu(at index: Int) -> NSMenu? {
        guard tabs.indices.contains(index) else { return nil }
        let tab = tabs[index]
        let menu = NSMenu()
        menu.allowsContextMenuPlugIns = false
        // 关闭批量项需要手工控制可用性（无右侧/左侧标签时置灰）
        menu.autoenablesItems = false

        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = index
            item.isEnabled = enabled
            menu.addItem(item)
        }

        add("新建标签页", #selector(contextNewTab))
        menu.addItem(.separator())
        add("关闭", #selector(contextCloseTab(_:)))
        add("关闭其他标签", #selector(contextCloseOtherTabs(_:)), enabled: tabs.count > 1)
        add("关闭右侧标签", #selector(contextCloseRightTabs(_:)), enabled: index < tabs.count - 1)
        add("关闭左侧标签", #selector(contextCloseLeftTabs(_:)), enabled: index > 0)
        menu.addItem(.separator())
        add(tab.isPinned ? "取消置顶" : "置顶标签", #selector(contextTogglePin(_:)))
        add("在右侧打开", #selector(contextOpenInRight(_:)), enabled: tabs.count > 1)
        menu.addItem(.separator())
        let hasFile = tab.document.fileURL != nil
        add("复制文件路径", #selector(contextCopyPath(_:)), enabled: hasFile)
        add("在 Finder 中显示", #selector(contextRevealInFinder(_:)), enabled: hasFile)
        return menu
    }

    /// 菜单项里的行号在弹出期间不会变，直接用 representedObject 取回
    private func contextIndex(of sender: NSMenuItem) -> Int? {
        guard let index = sender.representedObject as? Int, tabs.indices.contains(index) else { return nil }
        return index
    }

    @objc private func contextNewTab() {
        newDocument()
    }

    @objc private func contextCloseTab(_ sender: NSMenuItem) {
        guard let index = contextIndex(of: sender) else { return }
        closeTab(at: index)
    }

    /// 关闭其他标签：从后往前删，索引不会漂移；逐个走 closeTab，遇到「取消」立即停止
    @objc private func contextCloseOtherTabs(_ sender: NSMenuItem) {
        guard let index = contextIndex(of: sender) else { return }
        let keep = tabs[index]
        for i in stride(from: tabs.count - 1, through: 0, by: -1) {
            guard tabs.indices.contains(i), tabs[i] !== keep else { continue }
            let before = tabs.count
            closeTab(at: i)
            if tabs.count == before { return }
        }
    }

    @objc private func contextCloseRightTabs(_ sender: NSMenuItem) {
        guard let index = contextIndex(of: sender) else { return }
        guard tabs.count - 1 > index else { return }
        for i in stride(from: tabs.count - 1, through: index + 1, by: -1) {
            let before = tabs.count
            closeTab(at: i)
            if tabs.count == before { return }
        }
    }

    @objc private func contextCloseLeftTabs(_ sender: NSMenuItem) {
        guard let index = contextIndex(of: sender) else { return }
        guard index > 0 else { return }
        for _ in 0..<index {
            let before = tabs.count
            closeTab(at: 0)
            if tabs.count == before { return }
        }
    }

    @objc private func contextTogglePin(_ sender: NSMenuItem) {
        guard let index = contextIndex(of: sender) else { return }
        togglePin(at: index)
    }

    /// 把该标签放到右栏（点的是左栏那个标签时，左栏换成一个相邻标签）
    @objc private func contextOpenInRight(_ sender: NSMenuItem) {
        guard let index = contextIndex(of: sender), tabs.count > 1 else { return }
        if index != selectedIndex {
            openInRightPane(index: index)
            return
        }
        var other = index + 1 < tabs.count ? index + 1 : index - 1
        if other == index { other = 0 }
        rightIndex = index
        select(index: other)
        rightIndex = index
        activePane = .right
        applySplitLayout()
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard let index = contextIndex(of: sender),
              let url = tabs[index].document.fileURL else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
        showCopiedToast()
    }

    @objc private func contextRevealInFinder(_ sender: NSMenuItem) {
        guard let index = contextIndex(of: sender),
              let url = tabs[index].document.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func toggleFind() { current?.toggleFindBar() }

    /// 打开查找栏并展开替换行
    func showFindBarWithReplace() { current?.showFindBarWithReplace() }

    /// 对选中行（无选区则整篇/当前行）排序
    func sortSelectedLines() { current?.sortSelectedLines() }

    /// 增加选中行的缩进
    func indentSelectedLines() { current?.indentSelectedLines() }

    // MARK: - 分屏编辑

    /// 开 / 关分屏：右栏显示与左栏不同的标签
    func toggleSplit() {
        if isSplit { disableSplit() } else { enableSplit() }
    }

    private func enableSplit() {
        guard !isSplit else { return }
        guard tabs.count > 1 else {
            showToast("至少打开两个标签才能分屏")
            return
        }
        var candidate = selectedIndex + 1
        if candidate >= tabs.count { candidate = 0 }
        if candidate == selectedIndex { candidate = tabs.count - 1 }
        guard candidate != selectedIndex else { return }
        rightIndex = candidate
        activePane = .left
        applySplitLayout()
        if let right = rightIndex, tabs.indices.contains(right) {
            showToast("已分屏，右栏为 \(tabs[right].document.displayName)")
        }
    }

    private func disableSplit() {
        guard rightIndex != nil else { return }
        rightIndex = nil
        activePane = .left
        applySplitLayout()
    }

    /// 把某个已打开的标签放到右栏
    private func openInRightPane(index: Int) {
        guard tabs.indices.contains(index) else { return }
        guard index != selectedIndex else {
            showToast("这个标签已经在左栏了")
            return
        }
        rightIndex = index
        activePane = .right
        applySplitLayout()
    }

    private func applySplitLayout() {
        prepareRightPaneTab()
        if let content = window?.contentView { layoutChrome(in: content.bounds) }
        toolBar.items = makeToolItems()
        menuBar.menus = makeMenus()
        refreshStatusBar()
        refreshDock()
        persistSession()
    }

    /// 点右栏标题：弹出可放到右栏的标签列表
    /// 右栏标签若是会话惰性恢复的占位标签，先读入内容，否则右栏会是一张空白编辑区
    private func prepareRightPaneTab() {
        guard let index = rightIndex, tabs.indices.contains(index) else { return }
        let target = tabs[index]
        guard target.isContentPending else { return }
        let leftTab = tabs.indices.contains(selectedIndex) ? tabs[selectedIndex] : nil
        loadPendingContentIfNeeded(for: target)
        // 大文件会新建占位标签并被 newDocument 选中，这里把左栏的选择恢复回来
        if let leftTab, let leftIndex = tabs.firstIndex(where: { $0 === leftTab }),
           leftIndex != selectedIndex {
            rightIndex = index
            select(index: leftIndex)
        }
        // 占位标签可能已被替换成真实标签（大文件 / 图片），按文件路径重新定位右栏
        if tabs.firstIndex(where: { $0 === target }) == nil {
            if let url = target.document.fileURL,
               let newIndex = tabs.firstIndex(where: { $0.document.fileURL == url }) {
                rightIndex = newIndex
            } else {
                rightIndex = nil
            }
        }
    }

    private func showRightPanePicker() {
        guard isSplit else { return }
        let menu = NSMenu()
        for (index, tab) in tabs.enumerated() where index != selectedIndex {
            let item = NSMenuItem(title: tab.document.title,
                                  action: #selector(pickRightTab(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = index
            item.state = index == rightIndex ? .on : .off
            menu.addItem(item)
        }
        guard !menu.items.isEmpty else { return }
        menu.addItem(.separator())
        let close = NSMenuItem(title: "关闭分屏", action: #selector(menuCloseSplit), keyEquivalent: "")
        close.target = self
        menu.addItem(close)
        let point = NSPoint(x: 8, y: secondaryHeader.bounds.height + 4)
        menu.popUp(positioning: nil, at: point, in: secondaryHeader)
    }

    @objc private func pickRightTab(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int else { return }
        openInRightPane(index: index)
    }

    @objc private func menuToggleSplit() { toggleSplit() }
    @objc private func menuCloseSplit() { disableSplit() }

    /// 分屏时点击编辑器判断焦点落在哪一栏：状态栏 / 查找 / 保存都跟着焦点栏走
    private func installPaneClickMonitor() {
        paneClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            self?.handlePaneClick(event)
            return event
        }
    }

    private func handlePaneClick(_ event: NSEvent) {
        guard isSplit, let window, event.window === window else { return }
        let inSecondary = secondaryContent.convert(event.locationInWindow, from: nil)
        if secondaryContent.bounds.contains(inSecondary) {
            setActivePane(.right)
            return
        }
        let inPrimary = container.convert(event.locationInWindow, from: nil)
        if container.bounds.contains(inPrimary) {
            setActivePane(.left)
        }
    }

    private func setActivePane(_ pane: ActivePane) {
        guard pane != activePane else { return }
        guard pane == .left || isSplit else { return }
        activePane = pane
        refreshStatusBar()
        refreshDock()
        refreshMacroUI()
    }

    // MARK: - 宏

    /// 工具栏 / 菜单的录制按钮：录制中再点一次即停止并保存
    func toggleMacroRecording() {
        guard let tab = current else { return }
        if macro.isRecording {
            macro.stopRecording()
        } else {
            macro.startRecording(in: tab)
        }
        refreshMacroUI()
    }

    /// 在当前光标处回放上次录制的宏
    func playMacro() {
        guard let tab = current else { return }
        macro.play(in: tab)
        refreshMacroUI()
    }

    func clearMacro() {
        macro.clearMacro()
        refreshMacroUI()
    }

    /// 录制状态变化后刷新工具栏高亮与菜单勾选（状态没变时不重复重建）
    private var macroSignature = ""
    private func refreshMacroUI() {
        let signature = "\(macro.isRecording)-\(macro.isPaused)-\(macro.hasMacro)"
        guard signature != macroSignature else { return }
        macroSignature = signature
        toolBar.items = makeToolItems()
        menuBar.menus = makeMenus()
    }

    // MARK: - 全局文件搜索

    /// 打开「搜索结果」面板并聚焦搜索框
    func openGlobalSearch() {
        setDockPanel(.search, visible: true)
        // 结果里带行预览，太窄看不清，最小给到 320
        if dockPanelWidth < 320 { dockPanelWidth = 320 }
        if let content = window?.contentView { layoutChrome(in: content.bounds) }
        dock.searchView.focusField()
        dock.searchView.searchIfNeeded()
        persistSession()
    }

    /// 搜索范围：优先资源管理器里打开的文件夹，否则退回当前文件所在目录
    private func searchRoots() -> [URL] {
        let folders = explorer.folderPaths
        if !folders.isEmpty { return folders.map { URL(fileURLWithPath: $0) } }
        if let tab = current, let url = tab.document.fileURL {
            return [url.deletingLastPathComponent()]
        }
        return []
    }

    private func runGlobalSearch(query: String, options: FindOptions) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchGeneration += 1
        guard !trimmed.isEmpty else {
            dock.searchView.clearResults()
            dock.searchView.setStatus("输入关键词开始搜索")
            return
        }
        let roots = searchRoots()
        guard !roots.isEmpty else {
            dock.searchView.clearResults()
            dock.searchView.setStatus("请先在资源管理器打开文件夹")
            return
        }
        searchGeneration += 1
        let generation = searchGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            let summary = FileSearch.search(query: query, options: options, roots: roots)
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.searchGeneration else { return }
                if summary.searchedFiles == 0 {
                    self.dock.searchView.clearResults()
                    self.dock.searchView.setStatus("这里没有可搜索的文本文件")
                    return
                }
                self.dock.searchView.show(summary, query: query, options: options)
            }
        }
    }

    /// 点击搜索结果：打开文件、跳到命中位置，并按当前查询条件高亮命中
    private func openSearchResult(_ selection: NPSearchSelection) {
        openFile(selection.url)
        guard let tab = tabs.first(where: { $0.document.fileURL == selection.url }) else { return }
        select(tab: tab)
        tab.highlightSearchResults(query: selection.query,
                                    options: selection.options,
                                    line: selection.line,
                                    column: selection.column,
                                    allMatches: selection.isHeader)
        tab.engine.focus()
    }

    // MARK: - 右侧停靠面板（文档列表 / 文档地图 / 搜索结果）

    private func configureDockCallbacks() {
        dock.documentListView.onSelect = { [weak self] index in
            guard let self, index != self.selectedIndex else { return }
            self.select(index: index)
        }
        dock.outlineView.onSelect = { [weak self] line in
            guard let self, let tab = self.current, !tab.isImageTab else { return }
            // scrollToLine 内部已定位光标并获取焦点
            tab.engine.scrollToLine(line)
        }
        dock.onClose = { [weak self] kind in
            self?.setDockPanel(kind, visible: false)
        }
        dock.onCollapse = { [weak self] kind in
            guard let self else { return }
            if self.dockCollapsed.contains(kind) {
                self.dockCollapsed.remove(kind)
            } else {
                self.dockCollapsed.insert(kind)
            }
            self.dock.configure(order: self.dockOrder, collapsed: self.dockCollapsed, maximized: self.dockMaximized)
        }
        dock.onMaximize = { [weak self] kind in
            guard let self else { return }
            self.dockMaximized = self.dockMaximized == kind ? nil : kind
            self.dock.configure(order: self.dockOrder, collapsed: self.dockCollapsed, maximized: self.dockMaximized)
        }
        dock.onResize = { [weak self] width in self?.setDockPanelWidth(width) }
        dock.onResizeEnd = { [weak self] in self?.persistSession() }
        dock.searchView.onSearch = { [weak self] query, options in
            self?.runGlobalSearch(query: query, options: options)
        }
        dock.searchView.onSelect = { [weak self] selection in
            self?.openSearchResult(selection)
        }
    }

    /// 拖动停靠区左缘分隔线调整宽度：160–480，且至少给编辑区留 260pt
    private func setDockPanelWidth(_ width: CGFloat) {
        guard let content = window?.contentView else { return }
        let cardWidth = editorCard.bounds.width
        let upper = max(min(480, cardWidth - 260), 160)
        let clamped = min(max(width, 160), upper)
        guard abs(clamped - dockPanelWidth) > 0.5 else { return }
        dockPanelWidth = clamped
        layoutChrome(in: content.bounds)
    }

    /// 打开时追加到末尾（排在上一个打开的下面），关闭时移除；
    /// 因此「先点文档列表 → 列表在上；先点文档结构图 → 结构图在上」。
    private func setDockPanel(_ kind: NPDockPanelKind, visible: Bool) {
        if visible {
            guard !dockOrder.contains(kind) else { return }
            dockOrder.append(kind)
            dockMaximized = nil
        } else {
            guard dockOrder.contains(kind) else { return }
            dockOrder.removeAll { $0 == kind }
            dockCollapsed.remove(kind)
            if dockMaximized == kind { dockMaximized = nil }
        }
        refreshDock()
        toolBar.items = makeToolItems()
        menuBar.menus = makeMenus()
        if let content = window?.contentView { layoutChrome(in: content.bounds) }
        persistSession()
    }

    private func toggleDockPanel(_ kind: NPDockPanelKind) {
        setDockPanel(kind, visible: !dockOrder.contains(kind))
    }

    /// 只刷新文档列表（标题 / 未保存标记），不重扫文档地图。
    /// 保存、改名等只需更新列表的场景走这里，避免每次保存都逐行扫描全文。
    private func refreshDocumentList() {
        dock.documentListView.items = tabs.map { tab in
            let doc = tab.document
            let ext: String
            if let pathExt = doc.fileURL?.pathExtension, !pathExt.isEmpty {
                ext = pathExt
            } else {
                let parts = doc.displayName.split(separator: ".").map(String.init)
                ext = parts.count > 1 ? (parts.last ?? "") : ""
            }
            return NPDockDocumentItem(name: doc.title, ext: ext,
                                      icon: NPTabIcon.image(for: doc), isDirty: doc.isDirty)
        }
        dock.documentListView.selectedIndex = selectedIndex
    }

    /// 用当前标签与文本刷新两个面板的数据
    private func refreshDock() {
        dock.configure(order: dockOrder, collapsed: dockCollapsed, maximized: dockMaximized)
        refreshDocumentList()
        guard dockOrder.contains(.outline) else { return }
        if let tab = current, !tab.isImageTab, !tab.isLoadingContent {
            let text = tab.engine.text
            if tab.isLargeFile {
                // 大文件整篇逐行扫会卡死，只取开头约 1 MB（按行边界截断）画缩略图
                let ns = text as NSString
                let limit = min(ns.length, 1 << 20)
                let cut = ns.lineRange(for: NSRange(location: 0, length: limit)).upperBound
                dock.outlineView.update(text: ns.substring(with: NSRange(location: 0, length: cut)),
                                        language: tab.document.language)
            } else {
                dock.outlineView.update(text: text, language: tab.document.language)
            }
            observeScrolling(of: tab)
            updateMapViewport()
        } else {
            dock.outlineView.update(text: "", language: .plainText)
        }
    }

    /// 监听当前标签的滚动，把可视行范围同步给文档地图的视口框
    private func observeScrolling(of tab: EditorTabViewController) {
        guard let scrollView = tab.engine.view as? NSScrollView else { return }
        guard observedScrollView !== scrollView else { return }
        if let token = scrollObserver {
            NotificationCenter.default.removeObserver(token)
        }
        observedScrollView = scrollView
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            self?.updateMapViewport()
        }
    }

    /// 把编辑器当前可见行范围推给文档地图
    private func updateMapViewport() {
        guard dockOrder.contains(.outline),
              let tab = current, !tab.isImageTab, !tab.isLoadingContent else { return }
        let range = tab.engine.visibleLineRange()
        dock.outlineView.setVisibleLines(first: range.first, last: range.last)
    }

    /// 编辑时防抖刷新，避免每次按键都逐行扫描全文
    private func scheduleDockRefresh() {
        guard !dockOrder.isEmpty else { return }
        dockRefreshWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refreshDock() }
        dockRefreshWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    /// 标题栏主题按钮：点击按「亮 → 暗 → 跟随系统」循环切换
    func cycleThemeMode() {
        let modes = NPThemeMode.allCases
        let index = modes.firstIndex(of: NPTheme.mode) ?? 0
        setThemeMode(modes[(index + 1) % modes.count])
    }

    /// 切换整个应用的外观模式（亮 / 暗 / 跟随系统）
    func setThemeMode(_ mode: NPThemeMode) {
        guard mode != NPTheme.mode else { return }
        NPTheme.apply(mode)
        persistSession()
    }

    @objc private func themeChanged() { applyAppearance() }

    /// 主题变化后刷新窗口底色、编辑器配色与标题栏主题按钮
    private func applyAppearance() {
        // 界面缩放变化后标签栏单行高度也要跟着变（多行平铺的高度基准）
        tabStrip.singleRowHeight = tabHeight
        if let content = window?.contentView {
            content.layer?.backgroundColor = NPTheme.palette.windowBackground.cgColor
            layoutChrome(in: content.bounds)
        }
        applyCardStyle()
        copiedToast.applyTheme()
        dock.applyTheme()
        let editorTheme = theme
        for tab in tabs { tab.setTheme(editorTheme) }
        menuBar.menus = makeMenus()
        toolBar.relayout()
        statusBar.refreshAppearance()
        // 标签条目按新缩放重建（字体/图标随界面缩放变化）
        tabStrip.items = tabs.map { tabItem(for: $0) }
        tabStrip.selectedIndex = selectedIndex
        tabStrip.relayout()
    }

    /// 显示/隐藏缩进参考线（对所有标签生效并写入会话）
    func toggleIndentGuides() {
        setIndentGuides(!indentGuides)
    }

    /// 切换自动换行（工具栏按钮 / 视图菜单 / 设置开关共用）
    func toggleEditorWrap() {
        setEditorWrap(!editorWrap)
    }

    /// 把编辑器全局设置（换行）应用到所有标签
    private func applyEditorGlobals() {
        for tab in tabs where !tab.isImageTab {
            // 大文件同样按全局设置折行（排版是惰性的，不会因此卡顿）
            tab.engine.wrapsText = editorWrap
        }
    }

    /// 直接设定编辑器全局选项（供设置窗口调用）
    func setIndentGuides(_ visible: Bool) {
        guard visible != indentGuides else { return }
        indentGuides = visible
        for tab in tabs { tab.setIndentGuides(visible) }
        // 工具栏开关高亮与菜单勾选同步
        toolBar.items = makeToolItems()
        menuBar.menus = makeMenus()
        persistSession()
    }

    func setEditorWrap(_ on: Bool) {
        guard on != editorWrap else { return }
        editorWrap = on
        for tab in tabs where !tab.isImageTab {
            tab.engine.wrapsText = on
        }
        // 工具栏开关高亮与菜单勾选同步
        toolBar.items = makeToolItems()
        menuBar.menus = makeMenus()
        persistSession()
    }

    /// 关闭最后一个窗口：true 退出程序，false 隐藏到 Dock
    func setQuitOnClose(_ on: Bool) {
        quitOnClose = on
        persistSession()
    }

    /// 字体平滑偏好（当前仅记录，macOS 已不提供平滑开关）
    func setFontSmooth(_ on: Bool) {
        fontSmooth = on
        persistSession()
    }

    func toggleBookmark() { current?.toggleBookmark() }

    func setLanguage(_ language: Language) { current?.setLanguage(language) }
    func setEncoding(_ encoding: String.Encoding) {
        current?.setEncoding(encoding)
        persistSession()
    }
    func setLineEnding(_ ending: LineEnding) {
        current?.setLineEnding(ending)
        persistSession()
    }

    func increaseFontSize(_ delta: CGFloat) {
        fontSize = min(28, max(9, fontSize + Double(delta)))
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
        for tab in tabs { tab.engine.font = font }
        persistSession()
    }

    // MARK: - 供设置窗口调用的外观设置

    /// 直接设定编辑器字号（9–28pt）
    func setEditorFontSize(_ size: Double) {
        guard size != fontSize else { return }
        increaseFontSize(CGFloat(size - fontSize))
    }

    /// 调整卡片圆角（0 = 无圆角）
    func setCardCornerRadius(_ radius: CGFloat) {
        guard radius != cardRadius else { return }
        cardRadius = radius
        copiedToast.cornerRadius = radius
        applyCardStyle()
        if let content = window?.contentView { layoutChrome(in: content.bounds) }
        persistSession()
    }

    /// 恢复外观默认值：跟随系统主题、13pt 字号、小圆角
    func restoreAppearanceDefaults() {
        setThemeMode(.system)
        setEditorFontSize(13)
        setCardCornerRadius(6)
    }

    private func tabItem(for tab: EditorTabViewController) -> NPTabItem {
        NPTabItem(
            title: tab.document.title,
            icon: NPTabIcon.image(for: tab.document),
            isPinned: tab.isPinned,
            isDirty: tab.document.isDirty
        )
    }

    /// 切换置顶：置顶标签统一排到最左侧（置顶组末尾），取消置顶则回到普通组开头。
    private func togglePin(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        let tab = tabs[index]
        tab.isPinned.toggle()
        tabs.remove(at: index)
        if tab.isPinned {
            let insertAt = tabs.firstIndex(where: { !$0.isPinned }) ?? tabs.count
            tabs.insert(tab, at: insertAt)
        } else {
            let insertAt = tabs.firstIndex(where: { $0.isPinned }).map { $0 + 1 } ?? 0
            tabs.insert(tab, at: min(insertAt, tabs.count))
        }
        let newIndex = tabs.firstIndex(where: { $0 === tab }) ?? 0
        selectedIndex = newIndex
        // 置顶会重排标签顺序，分屏右栏下标跟着新位置走
        if let right = rightIndex, let rightTab = tabs.indices.contains(right) ? tabs[right] : nil {
            rightIndex = tabs.firstIndex(where: { $0 === rightTab })
        }
        placeTabViews()
        tabStrip.items = tabs.map { tabItem(for: $0) }
        tabStrip.selectedIndex = newIndex
        window?.title = "\(tab.document.title) — NotePlus+"
        window?.makeFirstResponder(tab.engine.view)
        persistSession()
    }

    private func updateTitle(for tab: EditorTabViewController) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabStrip.items[index] = tabItem(for: tab)
        tab.refreshStatusBar()
        // 文档列表里的标题与未保存标记跟随标签同步（保存后清除 *）
        refreshDocumentList()
        if current === tab { window?.title = "\(tab.document.title) — NotePlus+" }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let tab = current { window?.title = "\(tab.document.title) — NotePlus+" }
    }

    func windowWillClose(_ notification: Notification) {
        persistSession()
    }

    /// 关闭主窗口：设置里关闭「关闭窗口时退出程序」时改为隐藏到 Dock
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        persistSession()
        guard quitOnClose else {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    /// 恢复上次的窗口位置与大小
    private func restoreWindowFrame() {
        guard let values = SessionStore.shared.windowFrame, values.count == 4 else { return }
        let rect = NSRect(x: values[0], y: values[1], width: values[2], height: values[3])
        guard rect.width >= 320, rect.height >= 240 else { return }
        window?.setFrame(rect, display: false)
    }

    private func restoreSession() {
        let session = SessionStore.shared
        guard !session.records.isEmpty else { return }

        isRestoringSession = true
        defer { isRestoringSession = false }

        var restored: [EditorTabViewController] = []
        for record in session.records {
            if let tab = makePendingTab(from: record) { restored.append(tab) }
        }
        guard !restored.isEmpty else { return }

        // 恢复成功，移除启动时的空白标签
        if let welcome = welcomeTab, let index = tabs.firstIndex(where: { $0 === welcome }) {
            welcome.view.removeFromSuperview()
            tabs.remove(at: index)
        }
        welcomeTab = nil

        // 置顶标签稳定地排在左侧
        if restored.contains(where: { $0.isPinned }) {
            restored = restored.filter { $0.isPinned } + restored.filter { !$0.isPinned }
        }
        tabs = restored
        tabStrip.items = tabs.map { tabItem(for: $0) }

        let activeTab = restored.indices.contains(session.activeIndex) ? restored[session.activeIndex] : restored.first
        if let activeTab {
            select(tab: activeTab)
        } else {
            select(index: 0)
        }
        // 用恢复后的实际标签列表回写会话，清掉已删除文件/失效快照对应的记录
        persistSession()
    }

    /// 惰性恢复：按会话记录创建只含元数据的占位标签（不读文件内容），首次选中时再加载。
    private func makePendingTab(from record: SessionRecord) -> EditorTabViewController? {
        // 无快照且文件已不存在：恢复时直接丢弃该记录（与原行为一致）
        if record.snapshotFile == nil, !FileManager.default.fileExists(atPath: record.fileURL.path) {
            return nil
        }

        let onDisk = FileManager.default.fileExists(atPath: record.fileURL.path)
        let isImage = FileKind.isImageExtension(record.fileURL.pathExtension)
        let doc = EditorDocument(
            fileURL: onDisk ? record.fileURL : nil,
            displayName: record.displayName ?? record.fileURL.lastPathComponent,
            encoding: record.encodingRawValue.map { String.Encoding(rawValue: $0) } ?? .utf8,
            lineEnding: record.lineEnding.flatMap { LineEnding(rawValue: $0) } ?? .lf,
            isDirty: record.hasUnsavedChanges ?? false,
            language: isImage ? .plainText : Language.detect(fileURL: record.fileURL),
            bookmarks: Set(record.bookmarks),
            lastSavedHash: "",
            cursorLine: record.cursorLine,
            cursorColumn: record.cursorColumn
        )
        let controller = EditorTabViewController(
            document: doc, text: "", theme: theme,
            fontSize: fontSize, tabWidth: tabWidth
        )
        attach(controller)
        controller.isPinned = record.isPinned
        controller.beginPendingRestore(record: record)
        return controller
    }

    /// 首次选中惰性占位标签时，从快照 / 磁盘读入内容。
    private func loadPendingContentIfNeeded(for tab: EditorTabViewController) {
        guard tab.isContentPending, let record = tab.pendingSessionRecord else { return }
        tab.clearPendingRestore()

        // 图片：解码成功后整体替换占位标签，失败则移除占位
        if FileKind.isImageExtension(record.fileURL.pathExtension) {
            if let imageDocument = NPImageLoader.load(url: record.fileURL) {
                let controller = EditorTabViewController(imageDocument: imageDocument, theme: theme)
                replacePendingTab(tab, with: controller)
            } else {
                removePendingTab(tab)
            }
            return
        }

        // 大文件：换成「占位 + 后台加载」标签，避免选中时卡住界面
        if record.snapshotFile == nil,
           FileManager.default.fileExists(atPath: record.fileURL.path),
           FileKind.isLargeFile(at: record.fileURL) {
            let newTab = makeLargePlaceholderTab(url: record.fileURL, isPinned: record.isPinned)
            replacePendingTab(tab, with: newTab)
            startLoadingLargeFile(url: record.fileURL, into: newTab)
            return
        }

        // 普通文本：优先未保存内容快照，其次磁盘文件
        let snapshot = record.snapshotFile.flatMap { SessionStore.shared.loadSnapshot(named: $0) }
        let onDisk = FileManager.default.fileExists(atPath: record.fileURL.path)
        let diskLoaded: DocumentStore.LoadResult? = onDisk
            ? try? DocumentStore.shared.load(url: record.fileURL)
            : nil
        guard let text = snapshot ?? diskLoaded?.text else {
            removePendingTab(tab)
            return
        }
        tab.finishPendingRestore(
            text: text,
            savedBaselineHash: diskLoaded.map { DocumentStore.hash($0.text) },
            isLargeFile: false
        )
        // 快照内容与磁盘一致（或新文档无内容）时清除未保存标记，与原恢复行为一致
        if let snapshot {
            let diskText = diskLoaded?.text ?? ""
            tab.document.isDirty = snapshot != diskText
            if snapshot == diskText { tab.document.lastSavedHash = DocumentStore.hash(diskText) }
            updateTitle(for: tab)
        }
    }

    /// 用加载完成的标签替换惰性占位标签（保持原位置与选中状态）
    private func replacePendingTab(_ old: EditorTabViewController, with new: EditorTabViewController) {
        guard let oldIndex = tabs.firstIndex(where: { $0 === old }) else {
            old.view.removeFromSuperview()
            return
        }
        if let newIndex = tabs.firstIndex(where: { $0 === new }) {
            // new 由 makeLargePlaceholderTab 创建（已挂在 tabs 尾部）：挪到 old 的位置再移除 old
            tabs.swapAt(oldIndex, newIndex)
            old.view.removeFromSuperview()
            tabs.remove(at: newIndex)
        } else {
            bindTabCallbacks(new)
            tabs[oldIndex] = new
            old.view.removeFromSuperview()
            new.view.frame = container.bounds
            new.view.autoresizingMask = [.width, .height]
            container.addSubview(new.view)
        }
        tabStrip.items = tabs.map { tabItem(for: $0) }
        updateTitle(for: new)
        placeTabViews()
    }

    /// 惰性加载失败（图片无法解码 / 文件读不到）：静默移除占位标签并回写会话
    private func removePendingTab(_ tab: EditorTabViewController) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.view.removeFromSuperview()
        tabs.remove(at: index)
        if let right = rightIndex {
            if right == index { rightIndex = nil }
            else if right > index { rightIndex = right - 1 }
        }
        if tabs.count < 2 { rightIndex = nil }
        tabStrip.items = tabs.map { tabItem(for: $0) }
        persistSession()
        if tabs.isEmpty {
            newDocument()
        } else if tabs.indices.contains(index) {
            select(index: index)
        } else {
            select(index: tabs.count - 1)
        }
    }

    func persistSession() {
        persistWorkItem?.cancel()
        var records: [SessionRecord] = []
        var snapshotNames: Set<String> = []
        for tab in tabs {
            if var record = tab.pendingSessionRecord {
                // 惰性占位标签：内容尚未读入，沿用恢复时的记录（保留快照引用），只同步置顶状态
                record.isPinned = tab.isPinned
                records.append(record)
                if let name = record.snapshotFile { snapshotNames.insert(name) }
                continue
            }
            var record = tab.sessionRecord()
            if tab.needsSessionSnapshot,
               let name = SessionStore.shared.writeSnapshotIfNeeded(tab.engine.text, for: tab.document.id) {
                record.snapshotFile = name
                snapshotNames.insert(name)
            }
            records.append(record)
        }
        SessionStore.shared.pruneSnapshots(keeping: snapshotNames)

        // 全屏时窗口 frame 是全屏尺寸，不写入，保留退出全屏后的普通窗口尺寸
        let isFullScreen = window?.styleMask.contains(.fullScreen) ?? false
        let frame = (!isFullScreen ? window?.frame : nil).map {
            [Double($0.origin.x), Double($0.origin.y), Double($0.width), Double($0.height)]
        }
        SessionStore.shared.update(
            records: records,
            activeIndex: selectedIndex,
            themeName: theme.name,
            fontSize: fontSize,
            tabWidth: tabWidth,
            indentGuides: indentGuides,
            appearanceMode: NPTheme.mode.rawValue,
            cornerRadius: Double(cardRadius),
            quitOnClose: quitOnClose,
            editorWrap: editorWrap,
            fontSmooth: fontSmooth,
            colorTheme: NPTheme.colorTheme.id,
            uiScale: Double(NPUI.scale),
            uiFontName: NPUI.fontName ?? "",
            language: uiLanguage,
            explorerPath: explorer.folderPaths.joined(separator: "\n"),
            showExplorer: showExplorer,
            explorerWidth: Double(explorerWidth),
            tabWrap: tabWrap,
            dockPanels: dockOrder.map(\.rawValue).joined(separator: ","),
            dockWidth: Double(dockPanelWidth),
            windowFrame: frame
        )
    }

    /// 编辑过程中防抖保存会话，避免强杀/崩溃时丢失标签与未保存内容
    private func schedulePersist() {
        persistWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.persistSession() }
        persistWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    // MARK: - 窗口内自绘菜单

    private func menuItem(
        _ title: String,
        action: Selector? = nil,
        key: String = "",
        target: AnyObject? = nil,
        represented: Any? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        item.representedObject = represented
        return item
    }

    /// 工具栏条目：开关型按钮（自动换行）按当前设置决定是否高亮
    private func makeToolItems() -> [NPToolBarView.Item] {
        [
            NPToolBarView.Item("", "新建文件 (Cmd+N)", #selector(menuNew), image: NPToolBarIcon.newFile),
            NPToolBarView.Item("", "打开文件 (Cmd+O)", #selector(menuOpen), image: NPToolBarIcon.openFile),
            NPToolBarView.Item("", "打开文件夹 (Cmd+Shift+O)", #selector(menuOpenFolder), image: NPToolBarIcon.openFolder),
            NPToolBarView.Item("", "保存 (Cmd+S)", #selector(menuSave), separated: true, image: NPToolBarIcon.save),
            NPToolBarView.Item("", "另存为 (Cmd+Shift+S)", #selector(menuSaveAs), image: NPToolBarIcon.saveAs),
            NPToolBarView.Item("", "全部保存 (Cmd+Option+S)", #selector(menuSaveAll), image: NPToolBarIcon.saveAll),
            NPToolBarView.Item("arrow.uturn.backward", "撤销 (Cmd+Z)", NSSelectorFromString("undo:"), responder: true, separated: true),
            NPToolBarView.Item("arrow.uturn.forward", "重做 (Cmd+Shift+Z)", NSSelectorFromString("redo:"), responder: true),
            NPToolBarView.Item("scissors", "剪切 (Cmd+X)", NSSelectorFromString("cut:"), responder: true, separated: true),
            NPToolBarView.Item("doc.on.doc", "复制 (Cmd+C)", NSSelectorFromString("copy:"), responder: true),
            NPToolBarView.Item("clipboard", "粘贴 (Cmd+V)", NSSelectorFromString("paste:"), responder: true),
            NPToolBarView.Item("magnifyingglass", "查找 (Cmd+F)", #selector(menuFind), separated: true),
            NPToolBarView.Item("", "替换 (Cmd+Option+F)", #selector(menuReplace), image: NPToolBarIcon.replace),
            NPToolBarView.Item("plus.magnifyingglass", "放大字体 (Cmd++)", #selector(menuZoomIn), separated: true),
            NPToolBarView.Item("minus.magnifyingglass", "缩小字体 (Cmd+-)", #selector(menuZoomOut)),
            NPToolBarView.Item("arrow.up.arrow.down", "行排序", #selector(menuSortLines), separated: true),
            NPToolBarView.Item("increase.indent", "显示缩进参考线", #selector(menuIndentGuides), active: indentGuides),
            NPToolBarView.Item("arrow.turn.down.left", "自动换行", #selector(menuToggleEditorWrap), active: editorWrap),
            NPToolBarView.Item("doc.text.magnifyingglass", "在文件中搜索 (Cmd+Shift+F)", #selector(menuToggleSearchPanel), separated: true, active: dockOrder.contains(.search)),
            NPToolBarView.Item("rectangle.split.2x1", "分屏编辑 (Cmd+\\)", #selector(menuToggleSplit), active: isSplit),
            NPToolBarView.Item("list.bullet.rectangle", "文档列表", #selector(menuDockDocumentList), separated: true, active: dockOrder.contains(.documentList)),
            NPToolBarView.Item("list.bullet.indent", "文档地图", #selector(menuDockOutline), active: dockOrder.contains(.outline)),
            NPToolBarView.Item("bookmark", "书签 (Cmd+B)", #selector(menuBookmark))
        ]
    }

    private func makeMenus() -> [NPMenuBarView.MenuSpec] {
        let file = NSMenu(title: "文件")
        file.addItem(menuItem("新建", action: #selector(menuNew), key: "n", target: self))
        file.addItem(menuItem("打开…", action: #selector(menuOpen), key: "o", target: self))
        file.addItem(menuItem("打开文件夹…", action: #selector(menuOpenFolder), key: "O", target: self))
        file.addItem(NSMenuItem.separator())
        file.addItem(menuItem("保存", action: #selector(menuSave), key: "s", target: self))
        file.addItem(menuItem("另存为…", action: #selector(menuSaveAs), key: "S", target: self))
        let saveAllItem = menuItem("全部保存", action: #selector(menuSaveAll), key: "s", target: self)
        saveAllItem.keyEquivalentModifierMask = [.command, .option]
        file.addItem(saveAllItem)
        file.addItem(NSMenuItem.separator())
        file.addItem(menuItem("关闭标签", action: #selector(menuCloseTab), key: "w", target: self))
        file.addItem(NSMenuItem.separator())
        file.addItem(menuItem("退出", action: #selector(menuQuit), key: "q", target: self))

        let edit = NSMenu(title: "编辑")
        edit.addItem(menuItem("撤销", action: NSSelectorFromString("undo:"), key: "z"))
        edit.addItem(menuItem("重做", action: NSSelectorFromString("redo:"), key: "Z"))
        edit.addItem(NSMenuItem.separator())
        edit.addItem(menuItem("剪切", action: NSSelectorFromString("cut:"), key: "x"))
        edit.addItem(menuItem("复制", action: NSSelectorFromString("copy:"), key: "c"))
        edit.addItem(menuItem("粘贴", action: NSSelectorFromString("paste:"), key: "v"))
        edit.addItem(menuItem("全选", action: NSSelectorFromString("selectAll:"), key: "a"))
        edit.addItem(NSMenuItem.separator())
        edit.addItem(menuItem("查找", action: #selector(menuFind), key: "f", target: self))
        let replaceItem = menuItem("替换", action: #selector(menuReplace), key: "f", target: self)
        replaceItem.keyEquivalentModifierMask = [.command, .option]
        edit.addItem(replaceItem)
        edit.addItem(menuItem("书签", action: #selector(menuBookmark), key: "b", target: self))
        edit.addItem(NSMenuItem.separator())
        edit.addItem(menuItem("行排序", action: #selector(menuSortLines), target: self))
        edit.addItem(menuItem("增加缩进", action: #selector(menuIndent), target: self))

        // 宏：录制 / 暂停 / 回放 / 清除（标题栏左侧独立菜单）
        let macroMenu = NSMenu(title: "宏")
        // 关闭自动启用：暂停 / 回放 / 清除按当前状态手动置灰，避免 AppKit 一律启用
        macroMenu.autoenablesItems = false
        let recordItem = menuItem(
            macro.isRecording ? "停止录制宏（已录 \(macro.recordedStepCount) 步）" : "开始录制宏",
            action: #selector(menuToggleMacro),
            key: "m",
            target: self
        )
        recordItem.keyEquivalentModifierMask = [.command, .shift]
        macroMenu.addItem(recordItem)
        let pauseItem = menuItem(
            macro.isPaused ? "继续录制" : "暂停录制",
            action: #selector(menuToggleMacroPause),
            target: self
        )
        pauseItem.isEnabled = macro.isRecording
        macroMenu.addItem(pauseItem)
        macroMenu.addItem(NSMenuItem.separator())
        let playItem = menuItem("回放宏", action: #selector(menuPlayMacro), key: "p", target: self)
        playItem.keyEquivalentModifierMask = [.command, .shift]
        playItem.isEnabled = macro.hasMacro && !macro.isRecording
        macroMenu.addItem(playItem)
        let clearItem = menuItem("清除已保存的宏", action: #selector(menuClearMacro), target: self)
        clearItem.isEnabled = macro.hasMacro && !macro.isRecording
        macroMenu.addItem(clearItem)
        if macro.isRecording {
            macroMenu.addItem(NSMenuItem.separator())
            let stateItem = menuItem(
                macro.isPaused
                    ? "已暂停录制（已录 \(macro.recordedStepCount) 步）"
                    : "录制中（已录 \(macro.recordedStepCount) 步）",
                action: nil,
                target: nil
            )
            stateItem.isEnabled = false
            macroMenu.addItem(stateItem)
        }

        let search = NSMenu(title: "搜索")
        search.addItem(menuItem("查找", action: #selector(menuFind), key: "f", target: self))
        search.addItem(menuItem("查找下一个", action: #selector(menuFindNext), key: "", target: self))
        let inFilesItem = menuItem("在文件中搜索…", action: #selector(menuGlobalSearch), key: "f", target: self)
        inFilesItem.keyEquivalentModifierMask = [.command, .shift]
        search.addItem(inFilesItem)
        search.addItem(NSMenuItem.separator())

        // 主题子菜单：亮 / 暗 / 跟随系统
        let themeMenu = NSMenu(title: "主题")
        for mode in NPThemeMode.allCases {
            let item = menuItem(mode.title, action: #selector(menuThemeMode(_:)), key: "", target: self, represented: mode.rawValue)
            item.state = mode == NPTheme.mode ? .on : .off
            themeMenu.addItem(item)
        }

        let explorerItem = menuItem("资源管理器", action: #selector(menuToggleExplorer), key: "e", target: self)
        explorerItem.keyEquivalentModifierMask = [.command, .shift]
        explorerItem.state = showExplorer ? .on : .off

        let view = NSMenu(title: "视图")
        view.addItem(explorerItem)
        let listItem = menuItem("文档列表", action: #selector(menuDockDocumentList), target: self)
        listItem.state = dockOrder.contains(.documentList) ? .on : .off
        view.addItem(listItem)
        let outlineItem = menuItem("文档地图", action: #selector(menuDockOutline), target: self)
        outlineItem.state = dockOrder.contains(.outline) ? .on : .off
        view.addItem(outlineItem)
        let searchPanelItem = menuItem("搜索结果", action: #selector(menuDockSearch), target: self)
        searchPanelItem.state = dockOrder.contains(.search) ? .on : .off
        view.addItem(searchPanelItem)
        let splitItem = menuItem("分屏编辑", action: #selector(menuToggleSplit), key: "\\", target: self)
        splitItem.state = isSplit ? .on : .off
        view.addItem(splitItem)
        let themeItem = menuItem("主题", key: "t")
        themeItem.submenu = themeMenu
        view.addItem(themeItem)
        view.addItem(NSMenuItem.separator())
        view.addItem(menuItem("放大字体", action: #selector(menuZoomIn), key: "+", target: self))
        view.addItem(menuItem("缩小字体", action: #selector(menuZoomOut), key: "-", target: self))
        view.addItem(NSMenuItem.separator())
        let guidesItem = menuItem("显示缩进参考线", action: #selector(menuIndentGuides), target: self)
        guidesItem.state = indentGuides ? .on : .off
        view.addItem(guidesItem)
        let wrapItem = menuItem("自动换行", action: #selector(menuToggleEditorWrap), target: self)
        wrapItem.state = editorWrap ? .on : .off
        view.addItem(wrapItem)

        let encoding = NSMenu(title: "编码")
        for enc in EncodingDetector.allSupported() {
            encoding.addItem(menuItem(
                EncodingDetector.displayName(enc),
                action: #selector(menuEncoding(_:)),
                target: self,
                represented: enc.rawValue
            ))
        }
        encoding.addItem(NSMenuItem.separator())
        let lineEndingItem = menuItem("换行符")
        lineEndingItem.submenu = makeLineEndingMenu()
        encoding.addItem(lineEndingItem)

        let language = makeLanguageMenu()

        let settings = NSMenu(title: "设置")
        settings.addItem(menuItem("首选项…", action: #selector(menuPreferences), key: ",", target: self))

        let help = NSMenu(title: "帮助")
        help.addItem(menuItem("关于 NotePlus+", action: #selector(menuAbout), target: self))

        return [
            NPMenuBarView.MenuSpec("文件", file, symbol: "folder"),
            NPMenuBarView.MenuSpec("编辑", edit, symbol: "square.and.pencil"),
            NPMenuBarView.MenuSpec("搜索", search, symbol: "magnifyingglass"),
            NPMenuBarView.MenuSpec("视图", view, symbol: "eye"),
            NPMenuBarView.MenuSpec("编码", encoding, symbol: "doc.text"),
            NPMenuBarView.MenuSpec("语言", language, symbol: "curlybraces"),
            NPMenuBarView.MenuSpec(
                macro.isRecording ? (macro.isPaused ? "宏（已暂停）" : "宏（录制中）") : "宏",
                macroMenu,
                symbol: macro.isRecording ? "record.circle.fill" : "record.circle",
                active: macro.isRecording
            ),
            NPMenuBarView.MenuSpec("帮助", help, symbol: "questionmark.circle"),
            NPMenuBarView.MenuSpec(
                updateButtonTitle,
                symbol: "icloud.and.arrow.down",
                iconOnly: true,
                prominent: updateAvailable,
                badgeTitle: updateAvailable ? "更新" : nil,
                onTap: { [weak self] in self?.showUpdateCenter() }
            ),
            NPMenuBarView.MenuSpec(
                "资源管理器 (Cmd+Shift+E)",
                symbol: "sidebar.leading",
                iconOnly: true,
                active: showExplorer,
                onTap: { [weak self] in self?.toggleExplorer() }
            ),
            NPMenuBarView.MenuSpec(
                "主题",
                symbol: NPTheme.mode.symbol.isEmpty ? nil : NPTheme.mode.symbol,
                iconOnly: true,
                image: NPTheme.mode.titleBarIcon,
                onTap: { [weak self] in self?.cycleThemeMode() }
            ),
            NPMenuBarView.MenuSpec(
                "设置",
                settings,
                symbol: "gearshape",
                iconOnly: true,
                onTap: { [weak self] in self?.showSettings() }
            )
        ]
    }

    @objc private func menuNew() { newDocument() }
    @objc private func menuOpen() { openDocument() }
    @objc private func menuOpenFolder() { openFolder() }
    @objc private func menuToggleExplorer() { toggleExplorer() }
    @objc private func menuSave() { saveDocument() }
    @objc private func menuSaveAs() { saveDocument(saveAs: true) }
    @objc private func menuSaveAll() { saveAllDocuments() }
    @objc private func menuCloseTab() { closeCurrentTab() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
    @objc private func menuFind() { toggleFind() }
    @objc private func menuReplace() { current?.showFindBarWithReplace() }
    @objc private func menuSortLines() { current?.sortSelectedLines() }
    @objc private func menuIndent() { current?.indentSelectedLines() }
    @objc private func menuIndentGuides() { toggleIndentGuides() }
    @objc private func menuToggleEditorWrap() { toggleEditorWrap() }
    @objc private func menuFindNext() { current?.findNext() }
    @objc private func menuBookmark() { toggleBookmark() }
    @objc private func menuDockDocumentList() { toggleDockPanel(.documentList) }
    @objc private func menuDockOutline() { toggleDockPanel(.outline) }
    @objc private func menuDockSearch() { toggleDockPanel(.search) }
    @objc private func menuGlobalSearch() { openGlobalSearch() }

    /// 工具栏放大镜按钮：面板已开则关掉，未开则打开并聚焦搜索框（按钮高亮跟随面板状态）
    @objc private func menuToggleSearchPanel() {
        if dockOrder.contains(.search) {
            setDockPanel(.search, visible: false)
        } else {
            openGlobalSearch()
        }
    }
    @objc private func menuToggleMacro() { toggleMacroRecording() }
    @objc private func menuToggleMacroPause() { macro.togglePause() }
    @objc private func menuPlayMacro() { playMacro() }
    @objc private func menuClearMacro() { clearMacro() }
    @objc private func menuThemeMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = NPThemeMode(rawValue: raw) else { return }
        setThemeMode(mode)
    }
    @objc private func menuZoomIn() { increaseFontSize(1) }
    @objc private func menuZoomOut() { increaseFontSize(-1) }

    /// 换行符菜单：LF / CRLF / CR，当前项打勾；标题栏编码菜单与状态栏共用。
    private func makeLineEndingMenu() -> NSMenu {
        let menu = NSMenu(title: "换行符")
        let current = current?.document.lineEnding
        for ending in LineEnding.allCases {
            let item = menuItem(
                ending.symbol,
                action: #selector(menuLineEnding(_:)),
                target: self,
                represented: ending.rawValue
            )
            item.state = ending == current ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    /// 语言菜单：纯文本单独置顶，其余语言按名称首字母归入 A/B/C… 子菜单。
    /// 标题栏菜单与状态栏语言项共用，切换语言后刷新菜单勾选状态。
    private func makeLanguageMenu() -> NSMenu {
        let menu = NSMenu(title: "语言")
        let current = current?.document.language

        func add(_ language: Language, to target: NSMenu) {
            let item = menuItem(
                language.rawValue,
                action: #selector(menuLanguage(_:)),
                target: self,
                represented: language.rawValue
            )
            item.state = language == current ? .on : .off
            target.addItem(item)
        }

        add(.plainText, to: menu)
        menu.addItem(.separator())

        let groups = Dictionary(grouping: Language.allCases.filter { $0 != .plainText }) { language in
            String(language.rawValue.prefix(1)).uppercased()
        }
        for letter in groups.keys.sorted() {
            let submenu = NSMenu(title: letter)
            let languages = (groups[letter] ?? []).sorted {
                $0.rawValue.localizedStandardCompare($1.rawValue) == .orderedAscending
            }
            for language in languages { add(language, to: submenu) }
            let groupItem = NSMenuItem(title: letter, action: nil, keyEquivalent: "")
            groupItem.submenu = submenu
            menu.addItem(groupItem)
        }
        return menu
    }

    @objc private func menuLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let value = Language(rawValue: raw) else { return }
        setLanguage(value)
        // 勾选状态随当前标签语言更新
        menuBar.menus = makeMenus()
    }

    @objc private func menuEncoding(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? UInt else { return }
        setEncoding(String.Encoding(rawValue: raw))
    }

    @objc private func menuLineEnding(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let value = LineEnding(rawValue: raw) else { return }
        setLineEnding(value)
        // 勾选状态随当前标签换行符更新
        menuBar.menus = makeMenus()
    }

    @objc private func menuPreferences() {
        showSettings()
    }

    // MARK: - 设置窗口（外观等设置即时生效）

    private var settingsController: NPSettingsWindowController?

    /// 打开设置窗口（标题栏齿轮 / 设置菜单「首选项…」/ Cmd+,）
    func showSettings() {
        if settingsController == nil {
            settingsController = NPSettingsWindowController(coordinator: self)
        }
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - 更新中心

    /// 标题栏更新按钮的悬停提示
    private var updateButtonTitle: String {
        if updateCenter != nil { return "更新中心（已打开）" }
        return updateAvailable ? "有可用更新（打开更新中心）" : "检查更新"
    }

    /// 打开更新中心：覆盖层自动拉取 Gitee 上的 Release 列表并渲染
    private func showUpdateCenter() {
        guard let content = window?.contentView else { return }
        hideUpdateCenter()
        let view = NPUpdateCenterView(frame: content.bounds)
        view.autoresizingMask = [.width, .height]
        view.onClose = { [weak self] in self?.hideUpdateCenter() }
        view.onReleasesChanged = { [weak self] releases in
            guard let self else { return }
            // 只用真实 Release 判断是否有更新，避免误报
            let latest = releases.first { !$0.isPrerelease } ?? releases.first
            self.updateAvailable = latest.map {
                NPUpdater.isNewer($0.version, than: NPUpdater.currentVersion)
            } ?? false
            self.menuBar.menus = self.makeMenus()
        }
        content.addSubview(view)
        view.animateIn()
        updateCenter = view
        // Esc 关闭（覆盖层不是第一响应者，用本地事件监听兜住）
        updateCenterMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.updateCenter != nil, event.keyCode == 53 else { return event }
            self.hideUpdateCenter()
            return nil
        }
        menuBar.menus = makeMenus()
        view.load()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func hideUpdateCenter() {
        if let monitor = updateCenterMonitor {
            NSEvent.removeMonitor(monitor)
            updateCenterMonitor = nil
        }
        updateCenter?.removeFromSuperview()
        updateCenter = nil
        menuBar.menus = makeMenus()
    }

    @objc private func menuAbout() {
        let alert = NSAlert()
        alert.messageText = "NotePlus+"
        alert.informativeText = "原生 macOS 轻量文本/代码编辑器。"
        alert.runModal()
    }

    private func showError(_ error: Error, context: String) {
        let alert = NSAlert()
        alert.messageText = context
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }


}

/// 设置窗口通过该协议读取/修改主窗口的外观设置（即时生效并持久化）
extension MainWindowController: NPSettingsCoordinator {
    var currentThemeMode: NPThemeMode { NPTheme.mode }
    var editorFontSize: Double { fontSize }
    var cardCornerRadius: CGFloat { cardRadius }
    var quitOnCloseEnabled: Bool { quitOnClose }
    var editorWraps: Bool { editorWrap }
    var showsIndentGuides: Bool { indentGuides }
    var fontSmoothEnabled: Bool { fontSmooth }
    var tabWrapEnabled: Bool { tabWrap }
    var colorThemeId: String { NPTheme.colorTheme.id }
    var uiScaleValue: Double { Double(NPUI.scale) }
    var uiFontFamilyName: String? { NPUI.fontName }
    var languageId: String { uiLanguage }

    func settingsSetTheme(_ mode: NPThemeMode) { setThemeMode(mode) }
    func settingsSetFontSize(_ size: Double) { setEditorFontSize(size) }
    func settingsSetCornerRadius(_ radius: CGFloat) { setCardCornerRadius(radius) }
    func settingsSetQuitOnClose(_ on: Bool) { setQuitOnClose(on) }
    func settingsSetEditorWrap(_ on: Bool) { setEditorWrap(on) }
    func settingsSetIndentGuides(_ on: Bool) { setIndentGuides(on) }
    func settingsSetFontSmooth(_ on: Bool) { setFontSmooth(on) }
    func settingsSetTabWrap(_ on: Bool) { setTabWrap(on) }
    func settingsRestoreDefaults() { restoreAppearanceDefaults() }

    func settingsPreviewColorTheme(_ id: String?) {
        NPTheme.applyColorTheme(id ?? SessionStore.shared.colorTheme)
    }

    func settingsSetColorTheme(_ id: String) {
        NPTheme.applyColorTheme(id)
        persistSession()
    }

    func settingsPreviewUIScale(_ scale: Double?) {
        NPUI.setScale(scale ?? SessionStore.shared.uiScale)
    }

    func settingsSetUIScale(_ scale: Double) {
        NPUI.setScale(scale)
        persistSession()
    }

    func settingsPreviewUIFont(_ name: String?) {
        NPUI.setFontName(name ?? SessionStore.shared.uiFontName)
    }

    func settingsSetUIFont(_ name: String?) {
        NPUI.setFontName(name)
        persistSession()
    }

    func settingsSetLanguage(_ id: String) {
        guard uiLanguage != id else { return }
        uiLanguage = id
        persistSession()
    }
}

/// 复制文件路径后的「已复制」提示气泡，位于编辑器底部中央。
/// 圆角跟随设置（无圆角 / 小圆角 / 大圆角），自行监听主题变化刷新配色；不拦截鼠标事件。
final class NPCopiedToastView: NSView {
    static let height: CGFloat = 30

    private let label = NSTextField(labelWithString: "已复制")
    private var themeObserver: NSObjectProtocol?
    /// 当前提示文案（宽度随之变化）
    private(set) var message = "已复制"

    /// 文字两侧的最小留白
    private static let horizontalPadding: CGFloat = 26

    static func width(for text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        return max(ceil(textWidth) + horizontalPadding, 88)
    }

    var preferredSize: NSSize {
        NSSize(width: Self.width(for: message), height: Self.height)
    }

    /// 切换提示文案并同步气泡宽度
    func setMessage(_ text: String) {
        guard text != message else { return }
        message = text
        label.stringValue = text
        setFrameSize(preferredSize)
        centerLabel()
    }

    /// 对应设置里的圆角档位：0 / 6 / 12
    var cornerRadius: CGFloat = 0 {
        didSet {
            guard cornerRadius != oldValue else { return }
            applyTheme()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: 88, height: Self.height)))
        wantsLayer = true
        label.font = .systemFont(ofSize: 12.5, weight: .medium)
        label.alignment = .center
        label.isEditable = false
        label.isSelectable = false
        label.isBordered = false
        label.drawsBackground = false
        addSubview(label)
        // 气泡尺寸固定，文字只需在创建时算一次居中；
        // 不能在 layout() 里改子视图 frame，否则会在布局周期触发约束更新异常。
        centerLabel()
        themeObserver = NotificationCenter.default.addObserver(
            forName: NPTheme.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.applyTheme()
        }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    deinit {
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
    }

    /// layer 由 AppKit 延迟创建，加入窗口后补刷一次主题色
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyTheme()
    }

    /// 文字严格居中于气泡，不依赖 NSTextField 的绘制内边距
    private func centerLabel() {
        label.sizeToFit()
        label.frame = NSRect(
            x: (bounds.width - label.frame.width) / 2,
            y: (bounds.height - label.frame.height) / 2,
            width: label.frame.width,
            height: label.frame.height
        )
    }

    func applyTheme() {
        guard let layer else { return }
        let palette = NPTheme.palette
        let radius = min(cornerRadius, Self.height / 2)

        // 亮色：浅灰底 + 深字；暗色：略亮于编辑器的填充 + 浅字，避免气泡融进背景
        layer.backgroundColor = (palette.isDark ? palette.textButtonFill : palette.fieldBackground).cgColor
        layer.borderColor = (palette.isDark ? palette.textButtonStroke : palette.fieldStroke).cgColor
        layer.cornerRadius = radius
        layer.borderWidth = 1

        // 主题相关的轻投影，让气泡在白底 / 深底上都能浮起
        layer.masksToBounds = false
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = palette.isDark ? 0.40 : 0.10
        layer.shadowRadius = 6
        layer.shadowOffset = NSSize(width: 0, height: -2)
        layer.shadowPath = CGPath(roundedRect: bounds,
                                  cornerWidth: radius, cornerHeight: radius, transform: nil)

        label.textColor = palette.fieldText
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 窗口根视图：接收从 Finder / 桌面拖入的文件，松手后逐个打开。
/// 拖入期间显示虚线高亮框；不改变任何鼠标交互（正常转发给子视图）。
final class NPFileDropView: NSView {
    /// 松手后通知主窗口打开文件（已过滤掉文件夹）
    var onDropFiles: (([URL]) -> Void)?

    private let overlay = NPFileDropOverlayView()
    /// 高亮框圆角跟随设置（无圆角 / 小圆角 / 大圆角）
    var overlayCornerRadius: CGFloat = 6 {
        didSet {
            guard overlayCornerRadius != oldValue else { return }
            overlay.cornerRadius = overlayCornerRadius
            overlay.needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    /// 主题切换后刷新高亮框配色
    func refreshOverlayTheme() { overlay.applyTheme() }

    /// 编辑器文本视图上的文件拖放也复用同一张高亮框
    func showDropOverlay() { overlay.show(in: bounds) }
    func hideDropOverlay() { overlay.hide() }

    private func fileURLs(in sender: NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard
            .readObjects(forClasses: [NSURL.self],
                         options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        // 文件夹不支持按文本打开，过滤掉
        return urls.filter { !$0.hasDirectoryPath }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = fileURLs(in: sender)
        guard !urls.isEmpty else { return [] }
        overlay.show(in: bounds)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        overlay.hide()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        overlay.hide()
        let urls = fileURLs(in: sender)
        guard !urls.isEmpty else { return false }
        onDropFiles?(urls)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        overlay.hide()
    }
}

/// 拖入文件时的虚线高亮框：铺满窗口，附「松开以打开文件」提示，不拦截鼠标。
final class NPFileDropOverlayView: NSView {
    var cornerRadius: CGFloat = 6

    private let hintLabel = NSTextField(labelWithString: "松开以打开文件")
    private var themeObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        isHidden = true
        hintLabel.font = .systemFont(ofSize: 13, weight: .medium)
        hintLabel.alignment = .center
        hintLabel.isEditable = false
        hintLabel.isSelectable = false
        hintLabel.isBordered = false
        hintLabel.drawsBackground = false
        addSubview(hintLabel)
        themeObserver = NotificationCenter.default.addObserver(
            forName: NPTheme.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.applyTheme()
            self?.needsDisplay = true
        }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    deinit {
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
    }

    func show(in bounds: NSRect) {
        frame = bounds
        centerHint()
        isHidden = false
        applyTheme()
    }

    func hide() { isHidden = true }

    override func layout() {
        super.layout()
        centerHint()
        applyTheme()
    }

    private func centerHint() {
        hintLabel.sizeToFit()
        hintLabel.frame = NSRect(
            x: (bounds.width - hintLabel.frame.width) / 2,
            y: (bounds.height - hintLabel.frame.height) / 2,
            width: hintLabel.frame.width,
            height: hintLabel.frame.height
        )
    }

    func applyTheme() {
        let palette = NPTheme.palette
        // 半透明底让被拖放区域的界面隐约可见
        layer?.backgroundColor = palette.isDark
            ? NSColor.white.withAlphaComponent(0.05).cgColor
            : palette.windowBackground.withAlphaComponent(0.55).cgColor
        hintLabel.textColor = palette.tabSelectedAccent
    }

    /// 虚线边框按主题 accent 色绘制
    override func draw(_ dirtyRect: NSRect) {
        guard !isHidden else { return }
        let palette = NPTheme.palette
        let insetRect = bounds.insetBy(dx: 8, dy: 8)
        let radius = min(max(cornerRadius, 0), min(insetRect.width, insetRect.height) / 2)
        let path = NSBezierPath(roundedRect: insetRect, xRadius: radius, yRadius: radius)
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        palette.tabSelectedAccent.setStroke()
        path.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
