import Foundation

public enum Language: String, Codable, CaseIterable, Identifiable {
    case plainText = "纯文本"
    case swift = "Swift"
    case objc = "Objective-C"
    case c = "C"
    case cpp = "C++"
    case javascript = "JavaScript"
    case typescript = "TypeScript"
    case python = "Python"
    case json = "JSON"
    case markdown = "Markdown"
    case shell = "Shell"
    case html = "HTML"
    case css = "CSS"
    case xml = "XML"
    case yaml = "YAML"
    // 常见语言扩充
    case java = "Java"
    case kotlin = "Kotlin"
    case go = "Go"
    case rust = "Rust"
    case php = "PHP"
    case ruby = "Ruby"
    case sql = "SQL"
    case csharp = "C#"
    case perl = "Perl"
    case lua = "Lua"
    case r = "R"
    case dart = "Dart"
    case scala = "Scala"
    case groovy = "Groovy"
    case powershell = "PowerShell"
    case batch = "Batch"
    case makefile = "Makefile"
    case ini = "INI"
    case toml = "TOML"
    case diff = "Diff"
    case assembly = "Assembly"

    public var id: String { rawValue }

    public static func detect(fileURL: URL?) -> Language {
        guard let ext = fileURL?.pathExtension.lowercased() else { return .plainText }
        switch ext {
        case "swift": return .swift
        case "m", "mm": return .objc
        case "c", "h": return .c
        case "cc", "cpp", "cxx", "hpp": return .cpp
        case "js", "jsx", "mjs": return .javascript
        case "ts", "tsx": return .typescript
        case "py": return .python
        case "json", "jsonc": return .json
        case "md", "markdown": return .markdown
        case "sh", "zsh", "bash": return .shell
        case "html", "htm": return .html
        case "css": return .css
        case "xml", "plist": return .xml
        case "yml", "yaml": return .yaml
        case "java": return .java
        case "kt", "kts": return .kotlin
        case "go": return .go
        case "rs": return .rust
        case "php": return .php
        case "rb", "rake", "gemspec": return .ruby
        case "sql": return .sql
        case "cs": return .csharp
        case "pl", "pm": return .perl
        case "lua": return .lua
        case "r": return .r
        case "dart": return .dart
        case "scala", "sc": return .scala
        case "groovy", "gradle": return .groovy
        case "ps1", "psm1": return .powershell
        case "bat", "cmd": return .batch
        case "mk", "make", "makefile": return .makefile
        case "ini", "cfg", "conf": return .ini
        case "toml": return .toml
        case "diff", "patch": return .diff
        case "asm", "s", "S": return .assembly
        default: return .plainText
        }
    }
}

public struct EditorDocument: Equatable {
    public var id: UUID
    public var fileURL: URL?
    public var displayName: String
    public var encoding: String.Encoding
    public var lineEnding: LineEnding
    public var isDirty: Bool
    public var language: Language
    public var bookmarks: Set<Int>
    public var lastSavedHash: String
    public var cursorLine: Int
    public var cursorColumn: Int

    public init(
        id: UUID = UUID(),
        fileURL: URL? = nil,
        displayName: String = "未命名",
        encoding: String.Encoding = .utf8,
        lineEnding: LineEnding = .lf,
        isDirty: Bool = false,
        language: Language = .plainText,
        bookmarks: Set<Int> = [],
        lastSavedHash: String = "",
        cursorLine: Int = 1,
        cursorColumn: Int = 1
    ) {
        self.id = id
        self.fileURL = fileURL
        self.displayName = displayName
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.isDirty = isDirty
        self.language = language
        self.bookmarks = bookmarks
        self.lastSavedHash = lastSavedHash
        self.cursorLine = cursorLine
        self.cursorColumn = cursorColumn
    }

    public var title: String {
        displayName
    }
}

public enum DocumentError: LocalizedError {
    case cannotRepresent(String.Encoding)
    case fileChangedOnDisk
    case noFileURL
    /// 二进制文件（压缩包、可执行文件、音视频……）不能按文本解码
    case binaryFile
    /// 图片文件需要以只读预览方式打开
    case imageFile

    public var errorDescription: String? {
        switch self {
        case .binaryFile:
            return "这是二进制文件，无法以文本方式打开，请使用对应的应用查看。"
        case .imageFile:
            return "图片文件以只读预览方式打开，不能按文本编辑。"
        case .cannotRepresent(let encoding):
            return "当前内容无法用 \(EncodingDetector.displayName(encoding)) 表示，请改用其他编码保存，避免字符丢失。"
        case .fileChangedOnDisk:
            return "文件在磁盘上已被其他程序修改。请选择重新载入、保留当前内容或另存为。"
        case .noFileURL:
            return "该文档尚未关联文件，请使用“另存为”。"
        }
    }
}

public final class DocumentStore {
    public static let shared = DocumentStore()

    private let fileManager = FileManager.default

    public init() {}

    public struct LoadResult {
        public let text: String
        public let document: EditorDocument
        /// 超大文本：调用方应以「大文件模式」打开（关闭高亮 / 换行 / 统计），避免主线程卡死
        public let isLarge: Bool
        public init(text: String, document: EditorDocument, isLarge: Bool = false) {
            self.text = text
            self.document = document
            self.isLarge = isLarge
        }
    }

    public func load(url: URL) throws -> LoadResult {
        // 图片走只读预览，二进制文件不再硬按文本解码（否则会显示一堆乱码）
        if FileKind.isImageExtension(url.pathExtension) { throw DocumentError.imageFile }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard !FileKind.looksBinary(data.prefix(8192)) else { throw DocumentError.binaryFile }

        // 先直接按 UTF-8 解一次：成功就不必再走「探测编码 → 再解码」把整份数据解两遍
        let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]
        let payload = data.starts(with: utf8BOM) ? data.dropFirst(3) : data
        let text: String
        let encoding: String.Encoding
        if let plain = String(data: payload, encoding: .utf8) {
            text = plain
            encoding = .utf8
        } else {
            let detected = EncodingDetector.detect(data)
            guard let decoded = EncodingDetector.decode(data, encoding: detected.encoding) else {
                throw DocumentError.cannotRepresent(detected.encoding)
            }
            text = decoded
            encoding = detected.encoding
        }

        // UTF-8 直接从字节判断换行，避免在大文件上做 String 全文查找
        let lineEnding = encoding == .utf8
            ? EncodingDetector.detectLineEnding(in: data)
            : EncodingDetector.detectLineEnding(text)
        let isLarge = FileKind.isLargeText(dataCount: data.count, text: text)
        var doc = EditorDocument(
            fileURL: url,
            displayName: url.lastPathComponent,
            encoding: encoding,
            lineEnding: lineEnding,
            language: Language.detect(fileURL: url),
            // 大文件打开时不算全文哈希（81 MB 要 0.4 秒，白白拖慢显示）：
            // 大文件的未保存判断走「有改动即脏」，保存时会重算哈希
            lastSavedHash: isLarge ? "" : Self.hash(text)
        )
        doc.bookmarks = SessionStore.shared.bookmarks(for: url)
        return LoadResult(text: text, document: doc, isLarge: isLarge)
    }

    public func save(text: String, document: inout EditorDocument, to url: URL? = nil) throws {
        let target = url ?? document.fileURL
        guard let target else { throw DocumentError.noFileURL }

        let normalized = EncodingDetector.normalize(text, to: document.lineEnding)
        guard let data = normalized.data(using: document.encoding, allowLossyConversion: false) else {
            throw DocumentError.cannotRepresent(document.encoding)
        }

        let directory = target.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(".\(target.lastPathComponent).np-\(UUID().uuidString).tmp")
        try data.write(to: temp, options: .atomic)

        if fileManager.fileExists(atPath: target.path) {
            _ = try fileManager.replaceItemAt(target, withItemAt: temp, backupItemName: nil, options: [])
        } else {
            if fileManager.fileExists(atPath: temp.path) {
                try fileManager.moveItem(at: temp, to: target)
            }
        }

        document.fileURL = target
        document.displayName = target.lastPathComponent
        document.language = Language.detect(fileURL: target)
        document.lastSavedHash = Self.hash(text)
        document.isDirty = false
    }

    public func isExternallyModified(_ document: EditorDocument) -> Bool {
        guard let url = document.fileURL,
              let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              let baseline = SessionStore.shared.modificationDate(for: url) else {
            return false
        }
        return modified > baseline.addingTimeInterval(1)
    }

    public static func hash(_ text: String) -> String {
        // 遍历 utf8 视图的迭代器每字节都有边界检查开销，81 MB 要 1.7 秒；
        // 改成对连续内存直接跑 FNV，同样的算法几十 MB 只要 0.1 秒左右
        var hash = UInt64(14695981039346656037)
        let handled = text.utf8.withContiguousStorageIfAvailable { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            let count = bytes.count
            var index = 0
            while index < count {
                hash = (hash ^ UInt64(base[index])) &* 1099511628211
                index += 1
            }
            return true
        } ?? false
        if !handled {
            for byte in text.utf8 {
                hash = (hash ^ UInt64(byte)) &* 1099511628211
            }
        }
        return String(format: "%016llx", hash)
    }
}
