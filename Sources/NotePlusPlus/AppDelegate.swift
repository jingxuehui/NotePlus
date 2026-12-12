import AppKit
import NotePlusCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindow: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyApplicationIcon()
        NPTheme.startObservingSystemAppearance()
        buildMainMenu()
        let window = MainWindowController()
        mainWindow = window
        window.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 设置 Dock / 关于面板图标。
    ///
    /// `.app` 包内由 Info.plist 的 `CFBundleIconFile` 负责，无需干预；
    /// 直接用 `Scripts/build-local.sh` 产出的裸可执行文件启动时没有 bundle 元数据，
    /// 这里从可执行文件同目录读取 `AppIcon.icns` 兜底，保证开发期也能看到图标。
    private func applyApplicationIcon() {
        let executableDir = URL(fileURLWithPath: CommandLine.arguments[0])
            .standardizedFileURL
            .deletingLastPathComponent()
        let candidates = [
            Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
            Bundle.main.resourceURL?.appendingPathComponent("AppIcon.icns"),
            Bundle.main.bundleURL.appendingPathComponent("AppIcon.icns"),
            executableDir.appendingPathComponent("AppIcon.icns")
        ].compactMap { $0 }

        for url in candidates {
            if let image = NSImage(contentsOf: url) {
                NSApp.applicationIconImage = image
                return
            }
        }
    }

    /// 关闭最后一个窗口是否退出程序，可在设置里改为「隐藏到 Dock」
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        SessionStore.shared.quitOnClose
    }

    /// 隐藏到 Dock 后点 Dock 图标重新打开主窗口
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindow?.showWindow(nil)
            mainWindow?.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 兜底保存会话（窗口未触发 close 时也不会丢标签）
        mainWindow?.persistSession()
    }

    private var frontWindow: MainWindowController? {
        NSApp.keyWindow?.windowController as? MainWindowController ?? mainWindow
    }

    // MARK: - 菜单

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 NotePlus+", action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "隐藏 NotePlus+", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 NotePlus+", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let file = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "新建", action: #selector(newDoc), keyEquivalent: "n").target = self
        fileMenu.addItem(withTitle: "打开…", action: #selector(openDoc), keyEquivalent: "o").target = self
        fileMenu.addItem(withTitle: "打开文件夹…", action: #selector(openFolderDoc), keyEquivalent: "O").target = self
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: "保存", action: #selector(saveDoc), keyEquivalent: "s").target = self
        fileMenu.addItem(withTitle: "另存为…", action: #selector(saveAsDoc), keyEquivalent: "S").target = self
        let saveAllItem = fileMenu.addItem(withTitle: "全部保存", action: #selector(saveAllDocs), keyEquivalent: "s")
        saveAllItem.target = self
        saveAllItem.keyEquivalentModifierMask = [.command, .option]
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: "关闭标签", action: #selector(closeTab), keyEquivalent: "w").target = self
        file.submenu = fileMenu
        main.addItem(file)

        let edit = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: NSSelectorFromString("redo:"), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: NSSelectorFromString("cut:"), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: NSSelectorFromString("paste:"), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: NSSelectorFromString("selectAll:"), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "查找", action: #selector(find), keyEquivalent: "f").target = self
        let replaceItem = editMenu.addItem(withTitle: "替换", action: #selector(replaceDoc), keyEquivalent: "f")
        replaceItem.target = self
        replaceItem.keyEquivalentModifierMask = [.command, .option]
        editMenu.addItem(withTitle: "书签", action: #selector(bookmark), keyEquivalent: "b").target = self
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "行排序", action: #selector(sortLines), keyEquivalent: "").target = self
        editMenu.addItem(withTitle: "增加缩进", action: #selector(indentLines), keyEquivalent: "").target = self
        editMenu.addItem(NSMenuItem.separator())
        let recordItem = editMenu.addItem(withTitle: "录制宏", action: #selector(toggleMacroRecording),
                                          keyEquivalent: "m")
        recordItem.target = self
        recordItem.keyEquivalentModifierMask = [.command, .shift]
        let playItem = editMenu.addItem(withTitle: "回放宏", action: #selector(playMacro), keyEquivalent: "p")
        playItem.target = self
        playItem.keyEquivalentModifierMask = [.command, .shift]
        edit.submenu = editMenu
        main.addItem(edit)

        let search = NSMenuItem()
        let searchMenu = NSMenu(title: "搜索")
        searchMenu.addItem(withTitle: "查找", action: #selector(find), keyEquivalent: "f").target = self
        let inFilesItem = searchMenu.addItem(withTitle: "在文件中搜索…",
                                            action: #selector(searchInFiles), keyEquivalent: "f")
        inFilesItem.target = self
        inFilesItem.keyEquivalentModifierMask = [.command, .shift]
        search.submenu = searchMenu
        main.addItem(search)

        let view = NSMenuItem()
        let viewMenu = NSMenu(title: "视图")
        viewMenu.addItem(withTitle: "资源管理器", action: #selector(toggleExplorerDoc), keyEquivalent: "E").target = self
        let themeMenu = NSMenu(title: "主题")
        for mode in NPThemeMode.allCases {
            let item = themeMenu.addItem(withTitle: mode.title, action: #selector(setThemeModeFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
        }
        let themeItem = NSMenuItem()
        themeItem.title = "主题"
        themeItem.submenu = themeMenu
        viewMenu.addItem(themeItem)
        viewMenu.addItem(withTitle: "放大字体", action: #selector(biggerFont), keyEquivalent: "+").target = self
        viewMenu.addItem(withTitle: "缩小字体", action: #selector(smallerFont), keyEquivalent: "-").target = self
        viewMenu.addItem(NSMenuItem.separator())
        viewMenu.addItem(withTitle: "显示缩进参考线", action: #selector(toggleIndentGuides), keyEquivalent: "").target = self
        viewMenu.addItem(withTitle: "分屏编辑", action: #selector(toggleSplitPane), keyEquivalent: "\\").target = self
        view.submenu = viewMenu
        main.addItem(view)

        let format = NSMenuItem()
        let formatMenu = NSMenu(title: "格式")
        let languageItem = NSMenuItem(title: "语法", action: nil, keyEquivalent: "")
        let languageMenu = NSMenu()
        for language in Language.allCases {
            let item = NSMenuItem(title: language.rawValue, action: #selector(setLanguage(_:)), keyEquivalent: "")
            item.representedObject = language.rawValue
            item.target = self
            languageMenu.addItem(item)
        }
        languageItem.submenu = languageMenu
        formatMenu.addItem(languageItem)

        let encodingItem = NSMenuItem(title: "编码", action: nil, keyEquivalent: "")
        let encodingMenu = NSMenu()
        for encoding in EncodingDetector.allSupported() {
            let item = NSMenuItem(title: EncodingDetector.displayName(encoding), action: #selector(setEncoding(_:)), keyEquivalent: "")
            item.representedObject = encoding.rawValue
            item.target = self
            encodingMenu.addItem(item)
        }
        encodingItem.submenu = encodingMenu
        formatMenu.addItem(encodingItem)

        let lineEndingItem = NSMenuItem(title: "换行符", action: nil, keyEquivalent: "")
        let lineEndingMenu = NSMenu()
        for ending in LineEnding.allCases {
            let item = NSMenuItem(title: ending.symbol, action: #selector(setLineEnding(_:)), keyEquivalent: "")
            item.representedObject = ending.rawValue
            item.target = self
            lineEndingMenu.addItem(item)
        }
        lineEndingItem.submenu = lineEndingMenu
        formatMenu.addItem(lineEndingItem)
        format.submenu = formatMenu
        main.addItem(format)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "前置全部窗口", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Actions

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "NotePlus+"
        alert.informativeText = "原生 macOS 轻量文本/代码编辑器。"
        alert.runModal()
    }

    @objc private func newDoc() { frontWindow?.newDocument() }
    @objc private func openDoc() { frontWindow?.openDocument() }
    @objc private func openFolderDoc() { frontWindow?.openFolder() }
    @objc private func saveDoc() { frontWindow?.saveDocument() }
    @objc private func saveAsDoc() { frontWindow?.saveDocument(saveAs: true) }
    @objc private func saveAllDocs() { frontWindow?.saveAllDocuments() }
    @objc private func closeTab() { frontWindow?.closeCurrentTab() }
    @objc private func find() { frontWindow?.toggleFind() }
    @objc private func replaceDoc() { frontWindow?.showFindBarWithReplace() }
    @objc private func sortLines() { frontWindow?.sortSelectedLines() }
    @objc private func indentLines() { frontWindow?.indentSelectedLines() }
    @objc private func bookmark() { frontWindow?.toggleBookmark() }
    @objc private func toggleExplorerDoc() { frontWindow?.toggleExplorer() }
    @objc private func toggleIndentGuides() { frontWindow?.toggleIndentGuides() }
    @objc private func searchInFiles() { frontWindow?.openGlobalSearch() }
    @objc private func toggleSplitPane() { frontWindow?.toggleSplit() }
    @objc private func toggleMacroRecording() { frontWindow?.toggleMacroRecording() }
    @objc private func playMacro() { frontWindow?.playMacro() }
    @objc private func setThemeModeFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = NPThemeMode(rawValue: raw) else { return }
        frontWindow?.setThemeMode(mode)
    }
    @objc private func biggerFont() { frontWindow?.increaseFontSize(1) }
    @objc private func smallerFont() { frontWindow?.increaseFontSize(-1) }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let language = Language(rawValue: raw) else { return }
        frontWindow?.setLanguage(language)
    }

    @objc private func setEncoding(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? UInt else { return }
        frontWindow?.setEncoding(String.Encoding(rawValue: raw))
    }

    @objc private func setLineEnding(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let ending = LineEnding(rawValue: raw) else { return }
        frontWindow?.setLineEnding(ending)
    }
}
