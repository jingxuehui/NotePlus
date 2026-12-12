import Foundation

/// 宏里的一步：在文档某个位置做一次文本替换（输入、删除、粘贴都归一成这种操作）。
public struct MacroEdit: Codable, Equatable {
    /// 相对文档开头的 UTF-16 偏移（录制时的绝对位置）
    public var location: Int
    /// 被替换的长度，纯输入为 0
    public var length: Int
    /// 替换成的文本，删除为空串
    public var replacement: String

    public init(location: Int, length: Int, replacement: String) {
        self.location = location
        self.length = length
        self.replacement = replacement
    }
}

/// 录制下来的一串编辑操作。回放时整体平移到当前光标处执行，
/// 所以「录一遍、连续回放」相当于把这段编辑重复到光标所在位置。
public struct RecordedMacro: Codable, Equatable {
    public var steps: [MacroEdit]
    /// 录制开始时的光标位置，回放时用它换算平移量
    public var origin: Int
    public var recordedAt: Date
    /// 供菜单 / 提示展示的简短摘要
    public var summary: String

    public init(steps: [MacroEdit], origin: Int, recordedAt: Date = Date()) {
        self.steps = steps
        self.origin = origin
        self.recordedAt = recordedAt
        self.summary = RecordedMacro.makeSummary(for: steps)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        steps = try container.decodeIfPresent([MacroEdit].self, forKey: .steps) ?? []
        origin = try container.decodeIfPresent(Int.self, forKey: .origin) ?? 0
        recordedAt = try container.decodeIfPresent(Date.self, forKey: .recordedAt) ?? Date()
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
            ?? RecordedMacro.makeSummary(for: steps)
    }

    /// 摘要：把录进去的文字拼起来，换行显示成 ⏎，过长截断
    private static func makeSummary(for steps: [MacroEdit]) -> String {
        let typed = steps.map { $0.replacement }.joined()
        guard !typed.isEmpty else { return "（\(steps.count) 步编辑）" }
        var text = typed
            .replacingOccurrences(of: "\r\n", with: "⏎")
            .replacingOccurrences(of: "\n", with: "⏎")
            .replacingOccurrences(of: "\r", with: "⏎")
            .replacingOccurrences(of: "\t", with: "⇥")
        if text.count > 42 { text = String(text.prefix(42)) + "…" }
        return text
    }
}

/// 宏的持久化：只保留最近一次录制的宏，存在应用支持目录里。
public final class MacroStore {
    public static let shared = MacroStore()

    private var cached: RecordedMacro?
    private var didLoad = false
    private let fileManager = FileManager.default

    private var macroURL: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("NotePlusPlus/macro.json")
    }

    public init() {}

    public var lastMacro: RecordedMacro? {
        if !didLoad { load() }
        return cached
    }

    public func save(_ macro: RecordedMacro) {
        cached = macro
        didLoad = true
        do {
            try fileManager.createDirectory(at: macroURL.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(macro).write(to: macroURL, options: .atomic)
        } catch {
            NSLog("宏保存失败: \(error)")
        }
    }

    public func clear() {
        cached = nil
        didLoad = true
        try? fileManager.removeItem(at: macroURL)
    }

    private func load() {
        didLoad = true
        guard let data = try? Data(contentsOf: macroURL),
              let decoded = try? JSONDecoder().decode(RecordedMacro.self, from: data) else { return }
        cached = decoded
    }
}
