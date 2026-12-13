import Foundation

public struct SessionRecord: Codable {
    public var fileURL: URL
    public var cursorLine: Int
    public var cursorColumn: Int
    public var bookmarks: [Int]
    public var modificationDate: Date?
    /// 标签是否置顶（置顶标签恢复后仍排在左侧）
    public var isPinned: Bool
    /// 标签显示名：未关联文件的新文档靠它恢复「新文件 N.txt」这类名称
    public var displayName: String?
    /// 文档编码 rawValue（String.Encoding.rawValue），恢复用户手动选择的编码
    public var encodingRawValue: UInt?
    /// 行尾符（LF / CRLF / CR），恢复用户手动选择的换行格式
    public var lineEnding: String?
    /// 未保存内容快照文件名（位于会话目录的 unsaved 子目录）
    public var snapshotFile: String?
    /// 快照内容是否为未保存修改（恢复后仍显示未保存标记）
    public var hasUnsavedChanges: Bool?

    public init(fileURL: URL, cursorLine: Int = 1, cursorColumn: Int = 1, bookmarks: [Int] = [], modificationDate: Date? = nil, isPinned: Bool = false, displayName: String? = nil, encodingRawValue: UInt? = nil, lineEnding: String? = nil, snapshotFile: String? = nil, hasUnsavedChanges: Bool? = nil) {
        self.fileURL = fileURL
        self.cursorLine = cursorLine
        self.cursorColumn = cursorColumn
        self.bookmarks = bookmarks
        self.modificationDate = modificationDate
        self.isPinned = isPinned
        self.displayName = displayName
        self.encodingRawValue = encodingRawValue
        self.lineEnding = lineEnding
        self.snapshotFile = snapshotFile
        self.hasUnsavedChanges = hasUnsavedChanges
    }

    // 旧版 session.json 缺字段时按默认值处理，保证会话文件可向前兼容
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fileURL = try container.decode(URL.self, forKey: .fileURL)
        cursorLine = try container.decodeIfPresent(Int.self, forKey: .cursorLine) ?? 1
        cursorColumn = try container.decodeIfPresent(Int.self, forKey: .cursorColumn) ?? 1
        bookmarks = try container.decodeIfPresent([Int].self, forKey: .bookmarks) ?? []
        modificationDate = try container.decodeIfPresent(Date.self, forKey: .modificationDate)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        encodingRawValue = try container.decodeIfPresent(UInt.self, forKey: .encodingRawValue)
        lineEnding = try container.decodeIfPresent(String.self, forKey: .lineEnding)
        snapshotFile = try container.decodeIfPresent(String.self, forKey: .snapshotFile)
        hasUnsavedChanges = try container.decodeIfPresent(Bool.self, forKey: .hasUnsavedChanges)
    }
}

public struct SessionSnapshot: Codable {
    public var records: [SessionRecord]
    public var activeIndex: Int
    public var themeName: String
    public var fontSize: Double
    public var tabWidth: Int
    /// 可选：旧会话文件里没有该字段，缺省视为开启
    public var indentGuides: Bool?
    /// 应用外观模式：light / dark / system（旧文件缺省为跟随系统）
    public var appearanceMode: String?
    /// 卡片圆角半径（旧文件缺省 8）
    public var cornerRadius: Double?
    /// 关闭最后一个窗口时是否彻底退出程序（缺省 true；false 时隐藏到 Dock）
    public var quitOnClose: Bool?
    /// 编辑器自动换行（缺省 true）
    public var editorWrap: Bool?
    /// 字体平滑（缺省 true；当前仅记录偏好）
    public var fontSmooth: Bool?
    /// 配色主题 id（NPColorTheme.id，缺省 jetbrains）
    public var colorTheme: String?
    /// 界面缩放（0.75–1.75，缺省 1）
    public var uiScale: Double?
    /// 界面字体名（缺省 nil = 系统默认）
    public var uiFontName: String?
    /// 界面语言（缺省 zh-CN）
    public var language: String?
    /// 资源管理器当前打开的文件夹（缺省 nil = 未打开）
    public var explorerPath: String?
    /// 资源管理器是否显示
    public var showExplorer: Bool?
    /// 资源管理器侧栏宽度（180–480，缺省 230）
    public var explorerWidth: Double?
    /// 标签栏多行平铺（缺省 false = 单行横向滚动）
    public var tabWrap: Bool?
    /// 右侧停靠面板打开顺序（逗号分隔的 NPDockPanelKind.rawValue，缺省为空 = 都关闭）
    public var dockPanels: String?
    /// 右侧停靠区宽度（160–480，缺省 250）
    public var dockWidth: Double?
    /// 窗口位置与大小 [x, y, width, height]
    public var windowFrame: [Double]?
    /// 更新中心里「忽略此版本」记住的版本号（tag，缺省为空 = 不忽略）
    public var ignoredUpdateVersion: String? = nil
    /// 更新中心的更新源（gitee / github，缺省 gitee）
    public var updateSource: String? = nil

    public init(records: [SessionRecord] = [], activeIndex: Int = 0, themeName: String = "浅色", fontSize: Double = 13, tabWidth: Int = 4, indentGuides: Bool? = true, appearanceMode: String? = "system", cornerRadius: Double? = 6, quitOnClose: Bool? = true, editorWrap: Bool? = true, fontSmooth: Bool? = true, colorTheme: String? = nil, uiScale: Double? = nil, uiFontName: String? = nil, language: String? = nil, windowFrame: [Double]? = nil) {
        self.records = records
        self.activeIndex = activeIndex
        self.themeName = themeName
        self.fontSize = fontSize
        self.tabWidth = tabWidth
        self.indentGuides = indentGuides
        self.appearanceMode = appearanceMode
        self.cornerRadius = cornerRadius
        self.quitOnClose = quitOnClose
        self.editorWrap = editorWrap
        self.fontSmooth = fontSmooth
        self.colorTheme = colorTheme
        self.uiScale = uiScale
        self.uiFontName = uiFontName
        self.language = language
        self.windowFrame = windowFrame
    }
}

public final class SessionStore {
    public static let shared = SessionStore()

    private var snapshot: SessionSnapshot
    private let fileManager = FileManager.default

    private var sessionURL: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("NotePlusPlus/session.json")
    }

    public init() {
        snapshot = SessionSnapshot()
        if let data = try? Data(contentsOf: sessionURL),
           let decoded = try? JSONDecoder().decode(SessionSnapshot.self, from: data) {
            snapshot = decoded
        }
    }

    public var records: [SessionRecord] { snapshot.records }
    public var activeIndex: Int { snapshot.activeIndex }
    public var themeName: String { snapshot.themeName }
    public var fontSize: Double { snapshot.fontSize }
    public var tabWidth: Int { snapshot.tabWidth }
    public var indentGuides: Bool { snapshot.indentGuides ?? true }
    public var appearanceMode: String { snapshot.appearanceMode ?? "system" }
    public var cornerRadius: Double {
        // 旧版默认 8 不在设置档位（0/6/12）里，归一到小圆角
        let value = snapshot.cornerRadius ?? 6
        return value == 8 ? 6 : value
    }
    public var quitOnClose: Bool { snapshot.quitOnClose ?? true }
    public var editorWrap: Bool { snapshot.editorWrap ?? true }
    public var fontSmooth: Bool { snapshot.fontSmooth ?? true }
    public var explorerPath: String? { snapshot.explorerPath }
    public var showExplorer: Bool { snapshot.showExplorer ?? false }
    public var explorerWidth: Double { min(max(snapshot.explorerWidth ?? 230, 180), 480) }
    public var tabWrap: Bool { snapshot.tabWrap ?? false }
    public var dockPanels: String { snapshot.dockPanels ?? "" }
    public var dockWidth: Double { min(max(snapshot.dockWidth ?? 250, 160), 480) }
    public var colorTheme: String { snapshot.colorTheme ?? "jetbrains" }
    public var uiScale: Double { min(max(snapshot.uiScale ?? 1.0, 0.75), 1.75) }
    public var uiFontName: String? {
        let value = snapshot.uiFontName
        return (value?.isEmpty == false) ? value : nil
    }
    public var language: String { snapshot.language ?? "zh-CN" }
    public var windowFrame: [Double]? { snapshot.windowFrame }
    /// 已忽略的更新版本（tag）
    public var ignoredUpdateVersion: String? {
        let value = snapshot.ignoredUpdateVersion
        return (value?.isEmpty == false) ? value : nil
    }

    /// 更新源（gitee / github）
    public var updateSource: String { snapshot.updateSource ?? "gitee" }

    public func setUpdateSource(_ value: String) {
        guard snapshot.updateSource != value else { return }
        snapshot.updateSource = value
        flush()
    }

    /// 记住 / 清除「忽略此版本」
    public func setIgnoredUpdateVersion(_ version: String?) {
        let value = (version?.isEmpty == false) ? version : nil
        guard snapshot.ignoredUpdateVersion != value else { return }
        snapshot.ignoredUpdateVersion = value
        flush()
    }

    public func update(records: [SessionRecord], activeIndex: Int, themeName: String, fontSize: Double, tabWidth: Int, indentGuides: Bool = true, appearanceMode: String = "system", cornerRadius: Double? = nil, quitOnClose: Bool? = nil, editorWrap: Bool? = nil, fontSmooth: Bool? = nil, colorTheme: String? = nil, uiScale: Double? = nil, uiFontName: String? = nil, language: String? = nil, explorerPath: String? = nil, showExplorer: Bool? = nil, explorerWidth: Double? = nil, tabWrap: Bool? = nil, dockPanels: String? = nil, dockWidth: Double? = nil, windowFrame: [Double]? = nil) {
        snapshot.records = records
        snapshot.activeIndex = min(max(activeIndex, 0), max(records.count - 1, 0))
        snapshot.themeName = themeName
        snapshot.fontSize = fontSize
        snapshot.tabWidth = tabWidth
        snapshot.indentGuides = indentGuides
        snapshot.appearanceMode = appearanceMode
        // 传 nil 时保留旧值
        snapshot.cornerRadius = cornerRadius ?? snapshot.cornerRadius
        snapshot.quitOnClose = quitOnClose ?? snapshot.quitOnClose
        snapshot.editorWrap = editorWrap ?? snapshot.editorWrap
        snapshot.fontSmooth = fontSmooth ?? snapshot.fontSmooth
        // 传 nil 时保留旧值（配色主题 / 缩放 / 字体 / 语言）
        snapshot.colorTheme = colorTheme ?? snapshot.colorTheme
        snapshot.uiScale = uiScale ?? snapshot.uiScale
        snapshot.uiFontName = uiFontName ?? snapshot.uiFontName
        snapshot.language = language ?? snapshot.language
        snapshot.explorerPath = explorerPath ?? snapshot.explorerPath
        snapshot.showExplorer = showExplorer ?? snapshot.showExplorer
        snapshot.explorerWidth = explorerWidth ?? snapshot.explorerWidth
        snapshot.tabWrap = tabWrap ?? snapshot.tabWrap
        snapshot.dockPanels = dockPanels ?? snapshot.dockPanels
        snapshot.dockWidth = dockWidth ?? snapshot.dockWidth
        // 传 nil 时保留上次记录的窗口尺寸（例如全屏状态下不覆盖普通窗口 frame）
        snapshot.windowFrame = windowFrame ?? snapshot.windowFrame
        flush()
    }

    // MARK: - 未保存内容快照

    private var unsavedDirectory: URL {
        sessionURL.deletingLastPathComponent().appendingPathComponent("unsaved", isDirectory: true)
    }

    /// 单篇快照上限：超过则跳过，避免大文件编辑时反复整篇落盘
    private let maxSnapshotBytes = 8 * 1024 * 1024
    /// 文件名 → 上次写入内容的哈希，内容未变时不重复写盘
    private var snapshotSignatures: [String: Int] = [:]

    /// 写入未保存内容快照，返回快照文件名；内容与上次一致时直接复用。
    public func writeSnapshotIfNeeded(_ text: String, for id: UUID) -> String? {
        let name = "\(id.uuidString).txt"
        let signature = text.hashValue
        if snapshotSignatures[name] == signature { return name }
        guard text.utf8.count <= maxSnapshotBytes else { return nil }
        do {
            try fileManager.createDirectory(at: unsavedDirectory, withIntermediateDirectories: true)
            try text.write(to: unsavedDirectory.appendingPathComponent(name), atomically: true, encoding: .utf8)
            snapshotSignatures[name] = signature
            return name
        } catch {
            NSLog("会话快照写入失败: \(error)")
            return nil
        }
    }

    public func loadSnapshot(named name: String) -> String? {
        try? String(contentsOf: unsavedDirectory.appendingPathComponent(name), encoding: .utf8)
    }

    /// 清理已不再被任何标签引用的旧快照
    public func pruneSnapshots(keeping names: Set<String>) {
        guard let files = try? fileManager.contentsOfDirectory(atPath: unsavedDirectory.path) else { return }
        for file in files where !names.contains(file) {
            try? fileManager.removeItem(at: unsavedDirectory.appendingPathComponent(file))
            snapshotSignatures[file] = nil
        }
    }

    public func bookmarks(for url: URL) -> Set<Int> {
        let record = snapshot.records.first { $0.fileURL == url }
        return Set(record?.bookmarks ?? [])
    }

    public func modificationDate(for url: URL) -> Date? {
        snapshot.records.first { $0.fileURL == url }?.modificationDate
    }

    public func flush() {
        do {
            try fileManager.createDirectory(at: sessionURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: sessionURL, options: .atomic)
        } catch {
            NSLog("会话保存失败: \(error)")
        }
    }
}
