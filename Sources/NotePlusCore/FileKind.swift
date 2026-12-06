import Foundation

/// 文件类型：以文本编辑、以图片预览，或无法打开的二进制文件。
public enum FileKind: String, Codable {
    case text
    case image
    case binary

    /// 以只读图片预览方式打开的扩展名
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "ico", "avif"
    ]

    public static func isImageExtension(_ ext: String) -> Bool {
        imageExtensions.contains(ext.lowercased())
    }

    /// 按扩展名 + 文件头判断（会读磁盘，最多读取 8KB）
    public static func detect(url: URL) -> FileKind {
        if isImageExtension(url.pathExtension) { return .image }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .text }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: sniffLength)) ?? Data()
        return looksBinary(head) ? .binary : .text
    }

    /// 嗅探二进制：带文本 BOM 的 UTF-16/32 不算二进制；
    /// 出现 NUL 字节，或控制字符占比超过 5% 时视为二进制。
    public static func looksBinary(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        if hasTextBOM(data) { return false }
        var controlCount = 0
        for byte in data {
            if byte == 0x00 { return true }
            // 允许 \t \n \v \f \r，其余 C0 控制字符与 DEL 计入
            if byte < 0x09 || (byte > 0x0D && byte < 0x20) || byte == 0x7F {
                controlCount += 1
            }
        }
        return controlCount * 100 > data.count * 5
    }

    private static let sniffLength = 8192

    // MARK: - 大文件判定

    /// 超过 8 MB 的文本按「大文件模式」打开（关闭语法高亮 / 自动换行 / 统计）
    public static let largeTextByteThreshold = 8 * 1024 * 1024
    /// 单行超过这么多字符（如压缩成一行的 JSON）同样按大文件处理
    public static let largeTextLineThreshold = 4000

    public static func isLargeText(dataCount: Int, text: String) -> Bool {
        if dataCount >= largeTextByteThreshold { return true }
        return hasExtremelyLongLine(text)
    }

    /// 是否含超长行；只看开头一小段，避免在大文件上全量扫描
    public static func hasExtremelyLongLine(_ text: String) -> Bool {
        var run = 0
        for ch in text.prefix(256 * 1024) {
            if ch == "\n" || ch == "\r" {
                run = 0
            } else {
                run += 1
                if run > largeTextLineThreshold { return true }
            }
        }
        return false
    }

    /// 会话恢复时无法拿到加载结果，用文件大小 + 开头内容判断
    public static func isLargeFile(at url: URL) -> Bool {
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
           size >= largeTextByteThreshold {
            return true
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 256 * 1024)) ?? Data()
        return hasExtremelyLongLine(String(decoding: head, as: UTF8.self))
    }

    private static func hasTextBOM(_ data: Data) -> Bool {
        let prefixes: [[UInt8]] = [
            [0xEF, 0xBB, 0xBF],
            [0xFF, 0xFE, 0x00, 0x00],
            [0x00, 0x00, 0xFE, 0xFF],
            [0xFF, 0xFE],
            [0xFE, 0xFF]
        ]
        return prefixes.contains { data.starts(with: $0) }
    }
}
