import AppKit

public struct EditorTheme {
    public let name: String
    public let background: NSColor
    public let foreground: NSColor
    public let keyword: NSColor
    public let string: NSColor
    public let comment: NSColor
    public let number: NSColor
    public let type: NSColor
    public let gutter: NSColor
    /// 行号文字颜色
    public let gutterText: NSColor
    /// 当前光标行在文本区的底色
    public let activeLine: NSColor
    /// 当前光标行在行号栏的底色
    public let activeLineGutter: NSColor
    /// 查找匹配的底色（全部匹配）
    public let searchHighlight: NSColor
    /// 查找当前匹配的底色
    public let searchCurrent: NSColor
    /// 文本选区底色（全选 / 拖选 / 双击选词）
    public let selectionBackground: NSColor

    /// 供 App 侧按配色主题派生编辑器配色（成员合成初始化默认是 internal）
    public init(name: String, background: NSColor, foreground: NSColor,
                keyword: NSColor, string: NSColor, comment: NSColor,
                number: NSColor, type: NSColor,
                gutter: NSColor, gutterText: NSColor,
                activeLine: NSColor, activeLineGutter: NSColor,
                searchHighlight: NSColor = NSColor(calibratedRed: 1.0, green: 0.94, blue: 0.62, alpha: 1),
                searchCurrent: NSColor = NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.28, alpha: 1),
                selectionBackground: NSColor = .selectedTextBackgroundColor) {
        self.name = name
        self.background = background
        self.foreground = foreground
        self.keyword = keyword
        self.string = string
        self.comment = comment
        self.number = number
        self.type = type
        self.gutter = gutter
        self.gutterText = gutterText
        self.activeLine = activeLine
        self.activeLineGutter = activeLineGutter
        self.searchHighlight = searchHighlight
        self.searchCurrent = searchCurrent
        self.selectionBackground = selectionBackground
    }

    public static let light = EditorTheme(
        name: "浅色",
        background: .white,
        foreground: NSColor(calibratedRed: 0.173, green: 0.192, blue: 0.216, alpha: 1),
        keyword: NSColor(calibratedRed: 0.64, green: 0.13, blue: 0.58, alpha: 1),
        string: NSColor(calibratedRed: 0.68, green: 0.32, blue: 0.10, alpha: 1),
        comment: NSColor(calibratedRed: 0.36, green: 0.55, blue: 0.38, alpha: 1),
        number: NSColor(calibratedRed: 0.16, green: 0.36, blue: 0.68, alpha: 1),
        type: NSColor(calibratedRed: 0.10, green: 0.42, blue: 0.48, alpha: 1),
        gutter: NSColor(calibratedRed: 0.902, green: 0.914, blue: 0.937, alpha: 1),
        gutterText: NSColor(calibratedRed: 0.604, green: 0.639, blue: 0.682, alpha: 1),
        activeLine: NSColor(calibratedRed: 0.945, green: 0.941, blue: 1.0, alpha: 1),
        activeLineGutter: NSColor(calibratedRed: 0.929, green: 0.925, blue: 0.980, alpha: 1)
    )

    public static let dark = EditorTheme(
        name: "暗色",
        background: NSColor(calibratedRed: 0.157, green: 0.161, blue: 0.176, alpha: 1),
        foreground: NSColor(calibratedRed: 0.863, green: 0.871, blue: 0.878, alpha: 1),
        keyword: NSColor(calibratedRed: 0.79, green: 0.52, blue: 0.91, alpha: 1),
        string: NSColor(calibratedRed: 0.94, green: 0.65, blue: 0.40, alpha: 1),
        comment: NSColor(calibratedRed: 0.48, green: 0.66, blue: 0.50, alpha: 1),
        number: NSColor(calibratedRed: 0.52, green: 0.72, blue: 0.98, alpha: 1),
        type: NSColor(calibratedRed: 0.40, green: 0.80, blue: 0.86, alpha: 1),
        gutter: NSColor(calibratedRed: 0.118, green: 0.129, blue: 0.153, alpha: 1),
        gutterText: NSColor(calibratedRed: 0.431, green: 0.463, blue: 0.510, alpha: 1),
        activeLine: NSColor(calibratedRed: 0.251, green: 0.251, blue: 0.318, alpha: 1),
        activeLineGutter: NSColor(calibratedRed: 0.306, green: 0.298, blue: 0.424, alpha: 1)
    )

    public static func named(_ name: String) -> EditorTheme {
        name == "暗色" ? .dark : .light
    }
}

public enum SyntaxHighlighter {
    private static let keywords: [Language: [String]] = [
        .swift: ["func", "let", "var", "class", "struct", "enum", "protocol", "extension", "import", "if", "else", "for", "while", "return", "guard", "switch", "case", "default", "init", "deinit", "throw", "throws", "try", "catch", "in", "as", "is", "nil", "true", "false", "self", "super", "static", "private", "public", "internal", "final", "override", "lazy", "mutating", "some", "async", "await"],
        .objc: ["@interface", "@implementation", "@property", "@end", "if", "else", "for", "while", "return", "nil", "YES", "NO", "self", "super", "void", "int", "float", "double", "BOOL", "NSString", "NSArray", "NSDictionary"],
        .c: ["if", "else", "for", "while", "return", "switch", "case", "default", "break", "continue", "void", "int", "char", "float", "double", "struct", "typedef", "const", "static", "sizeof", "NULL"],
        .cpp: ["if", "else", "for", "while", "return", "class", "struct", "namespace", "template", "typename", "virtual", "override", "const", "auto", "nullptr", "std", "vector", "string", "void", "int", "bool"],
        .javascript: ["const", "let", "var", "function", "return", "if", "else", "for", "while", "class", "new", "this", "null", "undefined", "true", "false", "async", "await", "import", "export", "from", "default", "try", "catch"],
        .typescript: ["const", "let", "var", "function", "return", "if", "else", "for", "while", "class", "interface", "type", "enum", "new", "this", "null", "undefined", "true", "false", "async", "await", "import", "export", "from", "readonly", "public", "private"],
        .python: ["def", "class", "if", "elif", "else", "for", "while", "return", "import", "from", "as", "with", "try", "except", "finally", "lambda", "None", "True", "False", "self", "yield", "pass", "raise"],
        .json: ["true", "false", "null"],
        .shell: ["if", "then", "else", "fi", "for", "in", "do", "done", "while", "case", "esac", "function", "return", "export", "local", "echo"],
        .html: ["html", "head", "body", "div", "span", "p", "a", "script", "style", "meta", "link", "title"],
        .css: ["color", "background", "margin", "padding", "border", "font", "display", "flex", "position", "width", "height"],
        .xml: ["xml", "plist", "dict", "array", "string", "key", "true", "false"],
        .yaml: ["true", "false", "null", "yes", "no"],
        .markdown: [],
        .plainText: [],
        .java: ["public", "private", "protected", "class", "interface", "enum", "record", "extends", "implements", "static", "final", "abstract", "void", "int", "long", "double", "float", "boolean", "char", "byte", "short", "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "new", "this", "super", "try", "catch", "finally", "throw", "throws", "import", "package", "instanceof", "null", "true", "false"],
        .kotlin: ["fun", "val", "var", "class", "object", "interface", "data", "sealed", "enum", "companion", "override", "open", "abstract", "private", "public", "protected", "internal", "suspend", "inline", "lateinit", "if", "else", "when", "for", "while", "do", "return", "try", "catch", "finally", "throw", "import", "package", "init", "constructor", "this", "super", "null", "true", "false", "is", "as", "in", "typealias"],
        .go: ["package", "import", "func", "var", "const", "type", "struct", "interface", "map", "chan", "go", "defer", "return", "if", "else", "for", "range", "switch", "case", "default", "break", "continue", "fallthrough", "select", "nil", "true", "false", "iota", "make", "new", "len", "cap", "append", "copy", "delete", "panic", "recover"],
        .rust: ["fn", "let", "mut", "const", "static", "struct", "enum", "trait", "impl", "for", "while", "loop", "match", "if", "else", "return", "use", "mod", "pub", "crate", "self", "super", "where", "async", "await", "move", "dyn", "ref", "unsafe", "as", "in", "break", "continue", "type"],
        .php: ["function", "class", "interface", "trait", "extends", "implements", "public", "private", "protected", "static", "abstract", "final", "const", "new", "echo", "print", "return", "if", "else", "elseif", "for", "foreach", "while", "do", "switch", "case", "break", "continue", "namespace", "use", "require", "include", "try", "catch", "throw", "null", "true", "false", "array", "isset", "unset"],
        .ruby: ["def", "end", "class", "module", "if", "elsif", "else", "unless", "while", "until", "for", "in", "do", "return", "yield", "require", "include", "extend", "attr_accessor", "attr_reader", "attr_writer", "new", "self", "nil", "true", "false", "begin", "rescue", "ensure", "raise", "lambda", "proc"],
        .sql: ["SELECT", "FROM", "WHERE", "INSERT", "INTO", "UPDATE", "DELETE", "CREATE", "TABLE", "ALTER", "DROP", "INDEX", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "ON", "GROUP", "BY", "ORDER", "HAVING", "LIMIT", "OFFSET", "UNION", "ALL", "DISTINCT", "AS", "SET", "VALUES", "AND", "OR", "NOT", "NULL", "IS", "IN", "LIKE", "BETWEEN", "EXISTS", "CASE", "WHEN", "THEN", "ELSE", "END", "PRIMARY", "KEY", "FOREIGN", "REFERENCES", "DEFAULT"],
        .csharp: ["using", "namespace", "class", "struct", "interface", "enum", "public", "private", "protected", "internal", "static", "readonly", "const", "void", "int", "string", "bool", "double", "float", "decimal", "var", "new", "if", "else", "for", "foreach", "while", "do", "switch", "case", "default", "break", "continue", "return", "try", "catch", "finally", "throw", "this", "base", "null", "true", "false", "async", "await", "override", "virtual", "abstract", "sealed", "partial", "record"],
        .perl: ["my", "our", "local", "sub", "if", "elsif", "else", "unless", "while", "for", "foreach", "return", "use", "require", "package", "print", "say", "chomp", "chop", "defined", "undef", "scalar", "die", "warn", "eval", "last", "next", "redo"],
        .lua: ["function", "local", "if", "then", "elseif", "else", "end", "for", "while", "do", "repeat", "until", "return", "break", "nil", "true", "false", "and", "or", "not", "in", "pairs", "ipairs", "require"],
        .r: ["function", "if", "else", "for", "while", "repeat", "return", "break", "next", "library", "require", "TRUE", "FALSE", "NULL", "NA", "NaN", "Inf", "list", "factor"],
        .dart: ["class", "extends", "implements", "with", "mixin", "abstract", "final", "const", "var", "late", "static", "void", "int", "double", "String", "bool", "List", "Map", "Set", "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "try", "catch", "finally", "throw", "new", "this", "super", "null", "true", "false", "async", "await", "yield", "import", "export", "library", "part"],
        .scala: ["def", "val", "var", "class", "object", "trait", "case", "match", "if", "else", "for", "while", "do", "return", "import", "package", "extends", "with", "override", "final", "sealed", "abstract", "implicit", "lazy", "new", "this", "super", "null", "true", "false", "type", "yield"],
        .groovy: ["def", "class", "interface", "enum", "trait", "extends", "implements", "public", "private", "protected", "static", "final", "void", "int", "String", "if", "else", "for", "while", "switch", "case", "default", "break", "continue", "return", "try", "catch", "finally", "throw", "new", "this", "super", "null", "true", "false", "println", "import", "package"],
        .powershell: ["function", "param", "if", "elseif", "else", "foreach", "for", "while", "do", "switch", "return", "begin", "process", "end", "try", "catch", "finally", "throw", "filter", "in", "break", "continue", "Write-Host", "Get-ChildItem", "Set-Item", "New-Item", "Remove-Item"],
        .batch: ["if", "else", "for", "in", "do", "goto", "call", "exit", "echo", "rem", "set", "shift", "exist", "not", "defined", "errorlevel"],
        .makefile: ["ifeq", "ifneq", "ifdef", "ifndef", "else", "endif", "include", "define", "endef", "export", "unexport", "override", "all", "clean", "install"],
        .ini: ["true", "false", "yes", "no"],
        .toml: ["true", "false"],
        .diff: [],
        .assembly: ["mov", "add", "sub", "mul", "div", "push", "pop", "call", "ret", "jmp", "je", "jne", "jz", "jnz", "cmp", "inc", "dec", "lea", "xor", "and", "or", "not", "shl", "shr", "int", "nop"]
    ]

    /// 字符串引号字符：SQL 用单引号包字符串（双引号是标识符），其余语言用双引号。
    private static let stringQuotes: [Language: [unichar]] = [
        .sql: [unichar(UInt8(ascii: "'"))]
    ]

    private static let commentPrefixes: [Language: [String]] = [
        .swift: ["//"], .objc: ["//"], .c: ["//"], .cpp: ["//"],
        .javascript: ["//"], .typescript: ["//"], .json: ["//"],
        .python: ["#"], .shell: ["#"], .yaml: ["#"],
        .html: ["<!--"], .xml: ["<!--"], .css: ["/*"], .markdown: [],
        .java: ["//"], .kotlin: ["//"], .go: ["//"], .rust: ["//"],
        .php: ["//"], .ruby: ["#"], .sql: ["--"], .csharp: ["//"],
        .perl: ["#"], .lua: ["--"], .r: ["#"], .dart: ["//"],
        .scala: ["//"], .groovy: ["//"], .powershell: ["#"], .batch: ["::"],
        .makefile: ["#"], .ini: [";"], .toml: ["#"], .diff: [], .assembly: [";"]
    ]

    /// 整篇着色（小文件）：把结果写进 textStorage 的属性。
    public static func highlight(_ storage: NSTextStorage, language: Language, theme: EditorTheme, font: NSFont) {
        let full = NSRange(location: 0, length: storage.length)
        guard full.length > 0 else { return }

        storage.beginEditing()
        storage.addAttribute(.font, value: font, range: full)
        storage.addAttribute(.foregroundColor, value: theme.foreground, range: full)
        highlight(in: storage.string, range: full, language: language, theme: theme) { range, color in
            storage.addAttribute(.foregroundColor, value: color, range: range)
        }
        storage.endEditing()
    }

    /// 只对给定范围计算高亮颜色，通过 `emit` 回调交给调用方。
    ///
    /// 大文件按可视区域着色时用这个入口：调用方把颜色写成 layout manager 的临时属性，
    /// 既不污染 textStorage，也不会触发整篇重排；扫描量只跟可视区域的字符数有关。
    public static func highlight(
        in text: String,
        range: NSRange,
        language: Language,
        theme: EditorTheme,
        emit: (_ range: NSRange, _ color: NSColor) -> Void
    ) {
        let ns = text as NSString
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: ns.length))
        guard clipped.length > 0 else { return }

        // 先铺默认前景色：大文件切换主题时正文颜色也靠它刷新
        emit(clipped, theme.foreground)

        let prefixes = commentPrefixes[language] ?? []
        let end = NSMaxRange(clipped)
        let backslash = unichar(UInt8(ascii: "\\"))
        let quote = unichar(UInt8(ascii: "\""))
        let quotes = stringQuotes[language] ?? [quote]
        var buffer = [unichar]()

        // 注释与字符串内部不允许被关键字/数字/类型二次着色，先记录这些保护区。
        var protected: [NSRange] = []

        // 注释与字符串按行处理，避免把跨行内容误判为代码。
        var location = clipped.location
        while location < end {
            var lineStart = 0
            var lineEnd = 0
            var contentsEnd = 0
            ns.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd,
                            for: NSRange(location: location, length: 0))
            let start = max(lineStart, clipped.location)
            let stop = min(contentsEnd, end)
            guard stop > start else {
                if lineEnd <= location { break }
                location = lineEnd
                continue
            }
            let lineRange = NSRange(location: start, length: stop - start)

            var commentStart = Int.max
            for prefix in prefixes {
                let found = ns.range(of: prefix, options: [], range: lineRange)
                if found.location != NSNotFound {
                    commentStart = min(commentStart, found.location)
                }
            }
            if commentStart != Int.max, commentStart < stop {
                let commentRange = NSRange(location: commentStart, length: stop - commentStart)
                emit(commentRange, theme.comment)
                protected.append(commentRange)
            }

            // 字符串：逐字符扫描本行，只统计双引号，遇到注释起点提前结束
            let count = lineRange.length
            if buffer.count < count { buffer = [unichar](repeating: 0, count: count) }
            ns.getCharacters(&buffer, range: lineRange)
            var inString = false
            var stringStart = 0
            var escaped = false
            for offset in 0..<count {
                let position = start + offset
                if position >= commentStart { break }
                let scalar = buffer[offset]
                if escaped { escaped = false; continue }
                if scalar == backslash { escaped = true; continue }
                guard quotes.contains(scalar) else { continue }
                if inString {
                    let stringRange = NSRange(location: stringStart, length: position - stringStart + 1)
                    emit(stringRange, theme.string)
                    protected.append(stringRange)
                    inString = false
                } else {
                    stringStart = position
                    inString = true
                }
            }

            if lineEnd <= location { break }
            location = lineEnd
        }

        // 关键字 / 数字 / 类型名。正则用缓存，滚动时反复着色不必重复编译。
        // 保护区（注释、字符串）内部命中的一律跳过，避免后执行的规则覆盖前色。
        func isProtected(_ range: NSRange) -> Bool {
            protected.contains { NSIntersectionRange($0, range).length > 0 }
        }

        let words = keywords[language] ?? []
        if !words.isEmpty {
            let pattern = "\\b(" + words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + ")\\b"
            // SQL 关键字大小写不敏感（create / CREATE 都要高亮）
            let options: NSRegularExpression.Options = language == .sql ? [.caseInsensitive] : []
            if let regex = HighlightRegexCache.shared.regex(pattern, options: options) {
                for match in regex.matches(in: text, range: clipped) where !isProtected(match.range) {
                    emit(match.range, theme.keyword)
                }
            }
        }
        if let numberRegex = HighlightRegexCache.shared.number {
            for match in numberRegex.matches(in: text, range: clipped) where !isProtected(match.range) {
                emit(match.range, theme.number)
            }
        }
        if let typeRegex = HighlightRegexCache.shared.typeName {
            // SQL 关键字全大写，会被 \b[A-Z]... 的类型名正则误命中并覆盖关键字色，
            // 这里排除关键字词表（大小写不敏感）。
            let sqlKeywords: Set<String>? = language == .sql
                ? Set((keywords[.sql] ?? []).map { $0.lowercased() })
                : nil
            let nsText = text as NSString
            for match in typeRegex.matches(in: text, range: clipped) {
                if isProtected(match.range) { continue }
                if let sqlKeywords,
                   sqlKeywords.contains(nsText.substring(with: match.range).lowercased()) {
                    continue
                }
                emit(match.range, theme.type)
            }
        }
    }
}

/// 高亮用的正则缓存：`NSRegularExpression` 不可变、可并发匹配，重复编译纯属浪费。
private final class HighlightRegexCache {
    static let shared = HighlightRegexCache()

    private let lock = NSLock()
    private var storage: [String: NSRegularExpression] = [:]

    let number = try? NSRegularExpression(pattern: "\\b\\d+(\\.\\d+)?\\b")
    let typeName = try? NSRegularExpression(pattern: "\\b[A-Z][A-Za-z0-9_]{1,}\\b")

    func regex(_ pattern: String, options: NSRegularExpression.Options) -> NSRegularExpression? {
        let key = "\(options.rawValue)|\(pattern)"
        lock.lock()
        if let cached = storage[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        lock.lock()
        if storage.count < 128 { storage[key] = compiled }
        lock.unlock()
        return compiled
    }
}

public struct MapEntry: Identifiable, Equatable {
    public let id = UUID()
    public let title: String
    public let line: Int

    public init(title: String, line: Int) {
        self.title = title
        self.line = line
    }
}

public enum DocumentMap {
    private static let patterns: [Language: String] = [
        .swift: "(class|struct|enum|protocol|extension|func|init)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .objc: "(@interface|@implementation|[-+]\\s*\\([^)]*\\)\\s*)[A-Za-z_][A-Za-z0-9_]*",
        .c: "^\\s*([A-Za-z_][A-Za-z0-9_\\s*]*)\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*\\(",
        .cpp: "(class|struct|namespace|template)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .javascript: "(function|class|const|let|var)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .typescript: "(function|class|interface|type|enum|const|let|var)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .python: "^(class|def)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .shell: "^\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*\\(\\)",
        .markdown: "^#{1,6}\\s+.+$",
        .java: "(class|interface|enum|record)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .kotlin: "(class|object|interface|fun)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .go: "^(func|type)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .rust: "^(pub\\s+)?(fn|struct|enum|trait|impl|mod)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .php: "(function|class|interface|trait)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .ruby: "^\\s*(def|class|module)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .sql: "^(CREATE\\s+(TABLE|VIEW|INDEX)|ALTER\\s+TABLE)\\s+[A-Za-z0-9_.]+",
        .csharp: "(class|struct|interface|enum|record|namespace)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .lua: "^\\s*(function|local\\s+function)\\s+([A-Za-z_][A-Za-z0-9_.]*)",
        .r: "([A-Za-z_][A-Za-z0-9_.]*)\\s*<-\\s*function",
        .dart: "(class|mixin|enum)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .scala: "(class|object|trait|def)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .groovy: "(class|interface|trait|def)\\s+([A-Za-z_][A-Za-z0-9_]*)",
        .powershell: "^\\s*(function|filter)\\s+([A-Za-z_][A-Za-z0-9_-]*)",
        .makefile: "^[A-Za-z0-9_.-]+\\s*:",
        // JSON：取「键名: 后面跟对象/数组」的行作为结构节点，普通键值对不进地图
        .json: "^\\s*\"[^\"]+\"\\s*:\\s*[\\[{]"
    ]

    public static func entries(in text: String, language: Language) -> [MapEntry] {
        guard let pattern = patterns[language],
              let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return []
        }
        // 用 NSString 的行枚举逐行推进：Swift String 索引每行都要重新解析 UTF-8，
        // 大文件上慢一个数量级
        let ns = text as NSString
        var result: [MapEntry] = []
        var line = 1
        var location = 0
        let length = ns.length
        while location < length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            guard lineRange.length > 0 else { break }
            let raw = ns.substring(with: lineRange)
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty,
               let match = regex.firstMatch(in: trimmed, options: [],
                                            range: NSRange(location: 0, length: (trimmed as NSString).length)),
               let r = Range(match.range, in: trimmed) {
                result.append(MapEntry(title: String(trimmed[r]), line: line))
            }
            line += 1
            location = lineRange.upperBound
        }
        return result
    }
}
