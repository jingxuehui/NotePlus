import Foundation

/// 一条跨文件搜索命中：文件 + 行号 + 列号 + 该行预览。
public struct FileSearchMatch {
    public let url: URL
    /// 1 基行号
    public let line: Int
    /// 1 基列号
    public let column: Int
    /// 命中行的预览文本（过长时截取命中附近）
    public let preview: String

    public init(url: URL, line: Int, column: Int, preview: String) {
        self.url = url
        self.line = line
        self.column = column
        self.preview = preview
    }
}

/// 一次跨文件搜索的汇总结果。
public struct FileSearchSummary {
    public let matches: [FileSearchMatch]
    public let searchedFiles: Int
    public let hitFiles: Int
    public let elapsed: TimeInterval
    /// 命中数达到上限被截断
    public let isTruncated: Bool

    public init(matches: [FileSearchMatch], searchedFiles: Int, hitFiles: Int,
                elapsed: TimeInterval, isTruncated: Bool) {
        self.matches = matches
        self.searchedFiles = searchedFiles
        self.hitFiles = hitFiles
        self.elapsed = elapsed
        self.isTruncated = isTruncated
    }
}

/// 全局文件搜索：在若干根目录下递归扫描文本文件，按行返回命中位置。
/// 纯同步实现，调用方负责放到后台线程执行。
public enum FileSearch {
    /// 明显不是源码 / 文本的目录直接剪枝，避免扫 node_modules 这类巨型目录
    public static let skippedDirectories: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", ".build", ".build-local",
        "build", "DerivedData", "Pods", "vendor", "dist", "target",
        ".next", ".nuxt", ".idea", ".vscode", "__pycache__", ".venv", "venv"
    ]

    /// 单个文件超过该大小直接跳过（避免把超大日志整个读进内存）
    public static let maxFileBytes = 2 * 1024 * 1024
    /// 单次搜索命中的默认上限
    public static let defaultMaxResults = 400
    /// 同一条命中行只保留第一条匹配，单文件最多收集这么多行
    private static let maxMatchesPerFile = 20
    /// 预览截取长度
    private static let previewLimit = 200
    /// 单次搜索最多检查的文件数
    private static let maxScannedFiles = 20000

    public static func search(query: String,
                              options: FindOptions,
                              roots: [URL],
                              maxResults: Int = defaultMaxResults) -> FileSearchSummary {
        let start = Date()
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty, !roots.isEmpty,
              let regex = makeRegex(query: trimmedQuery, options: options) else {
            return FileSearchSummary(matches: [], searchedFiles: 0, hitFiles: 0,
                                     elapsed: 0, isTruncated: false)
        }

        var collected: [FileSearchMatch] = []
        var searchedFiles = 0
        var hitFiles = 0
        var isTruncated = false

        outer: for root in roots {
            for file in textFiles(in: root) {
                if searchedFiles >= maxScannedFiles { isTruncated = true; break outer }
                searchedFiles += 1
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                      data.count <= maxFileBytes,
                      !FileKind.looksBinary(data),
                      let text = decode(data) else { continue }
                let matched = fileMatches(in: text, url: file, regex: regex)
                guard !matched.isEmpty else { continue }
                hitFiles += 1
                collected.append(contentsOf: matched)
                if collected.count >= maxResults {
                    isTruncated = true
                    if collected.count > maxResults {
                        collected.removeLast(collected.count - maxResults)
                    }
                    break outer
                }
            }
        }

        return FileSearchSummary(matches: collected, searchedFiles: searchedFiles, hitFiles: hitFiles,
                                 elapsed: Date().timeIntervalSince(start), isTruncated: isTruncated)
    }

    // MARK: - 正则

    private static func makeRegex(query: String, options: FindOptions) -> NSRegularExpression? {
        var pattern: String
        if options.contains(.regularExpression) {
            pattern = query
        } else {
            pattern = NSRegularExpression.escapedPattern(for: query)
            if options.contains(.wholeWord) {
                // 全字匹配：两侧不能是字母 / 数字 / 下划线
                pattern = "(?<![A-Za-z0-9_])" + pattern + "(?![A-Za-z0-9_])"
            }
        }
        var regexOptions: NSRegularExpression.Options = []
        if !options.contains(.caseSensitive) { regexOptions.insert(.caseInsensitive) }
        return try? NSRegularExpression(pattern: pattern, options: regexOptions)
    }

    // MARK: - 文件遍历

    /// 递归列出根目录下的候选文本文件（跳过隐藏项、包内资源、黑名单目录）
    private static func textFiles(in root: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        let keySet = Set(keys)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var result: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: keySet)
            if values?.isDirectory == true {
                if skippedDirectories.contains(url.lastPathComponent.lowercased()) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            if let size = values?.fileSize, size > maxFileBytes { continue }
            if FileKind.isImageExtension(url.pathExtension) { continue }
            result.append(url)
            if result.count >= maxScannedFiles { break }
        }
        return result
    }

    private static func decode(_ data: Data) -> String? {
        let encoding = EncodingDetector.detect(data).encoding
        if let text = EncodingDetector.decode(data, encoding: encoding) { return text }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - 单文件匹配

    private static func fileMatches(in text: String, url: URL, regex: NSRegularExpression) -> [FileSearchMatch] {
        let ns = text as NSString
        guard ns.length > 0 else { return [] }
        let starts = lineStartLocations(in: text)
        guard !starts.isEmpty else { return [] }

        let found = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard !found.isEmpty else { return [] }

        var result: [FileSearchMatch] = []
        var lastLine = -1
        for match in found {
            let location = match.range.location
            if location == NSNotFound { continue }
            let lineIndex = lineIndex(for: location, starts: starts)
            // 同一行只留一条结果，避免压缩成一行的文件刷屏
            if lineIndex == lastLine { continue }
            lastLine = lineIndex

            let lineRange = lineRangeFor(index: lineIndex, starts: starts, length: ns.length, text: ns)
            let column = location - lineRange.location + 1
            let preview = makePreview(line: ns.substring(with: lineRange),
                                      offsetInLine: location - lineRange.location)
            result.append(FileSearchMatch(url: url, line: lineIndex + 1,
                                          column: max(column, 1), preview: preview))
            if result.count >= maxMatchesPerFile { break }
        }
        return result
    }

    /// 二分找命中所在行（starts 为每行行首偏移，升序）
    private static func lineIndex(for location: Int, starts: [Int]) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low
    }

    private static func lineRangeFor(index: Int, starts: [Int], length: Int, text: NSString) -> NSRange {
        let location = starts[index]
        guard location < length else { return NSRange(location: length, length: 0) }
        return text.lineRange(for: NSRange(location: location, length: 0))
    }

    /// 预览：去掉首尾空白；超长行只截取命中附近的一段
    private static func makePreview(line: String, offsetInLine: Int) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
        guard trimmed.length > 0 else { return "" }
        guard trimmed.length > previewLimit else { return trimmed as String }

        let offset = min(max(offsetInLine, 0), trimmed.length)
        let windowStart = max(0, min(offset - 40, trimmed.length - previewLimit))
        let window = trimmed.substring(with: NSRange(location: windowStart,
                                                     length: min(previewLimit, trimmed.length - windowStart)))
        let prefix = windowStart > 0 ? "…" : ""
        let suffix = windowStart + previewLimit < trimmed.length ? "…" : ""
        return prefix + window + suffix
    }
}
