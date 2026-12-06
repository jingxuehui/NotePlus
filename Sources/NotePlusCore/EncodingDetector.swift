import Foundation
import CoreFoundation

public enum LineEnding: String, Codable, CaseIterable {
    case lf = "LF"
    case crlf = "CRLF"
    case cr = "CR"

    public var symbol: String {
        switch self {
        case .lf: return "LF"
        case .crlf: return "CRLF"
        case .cr: return "CR"
        }
    }
}

public struct EncodingResult {
    public let encoding: String.Encoding
    public let hasBOM: Bool
    public let confidence: String

    public init(encoding: String.Encoding, hasBOM: Bool, confidence: String) {
        self.encoding = encoding
        self.hasBOM = hasBOM
        self.confidence = confidence
    }
}

public enum EncodingDetector {
    private static let bomTable: [(bytes: [UInt8], encoding: String.Encoding, name: String)] = [
        ([0xEF, 0xBB, 0xBF], .utf8, "UTF-8 BOM"),
        ([0xFF, 0xFE, 0x00, 0x00], String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x1c000100))), "UTF-32LE BOM"),
        ([0x00, 0x00, 0xFE, 0xFF], String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x18000100))), "UTF-32BE BOM"),
        ([0xFF, 0xFE], .utf16LittleEndian, "UTF-16LE BOM"),
        ([0xFE, 0xFF], .utf16BigEndian, "UTF-16BE BOM")
    ]

    public static func detect(_ data: Data, preferred: String.Encoding? = nil) -> EncodingResult {
        let bytes = [UInt8](data.prefix(4))

        for entry in bomTable where Array(bytes.prefix(entry.bytes.count)) == entry.bytes {
            return EncodingResult(encoding: entry.encoding, hasBOM: true, confidence: entry.name)
        }

        if isValidUTF8(data) {
            return EncodingResult(encoding: .utf8, hasBOM: false, confidence: "UTF-8 校验通过")
        }

        var detected: String.Encoding = .utf8
        let used = NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: nil, usedLossyConversion: nil)
        if used != 0 {
            detected = String.Encoding(rawValue: used)
        } else if let preferred {
            detected = preferred
        } else {
            detected = gb18030
        }

        return EncodingResult(encoding: detected, hasBOM: false, confidence: "系统检测")
    }

    public static func isValidUTF8(_ data: Data) -> Bool {
        return String(data: data, encoding: .utf8) != nil
    }

    public static func decode(_ data: Data, encoding: String.Encoding) -> String? {
        var clean = data
        if encoding == .utf8, data.starts(with: [0xEF, 0xBB, 0xBF]) {
            clean = data.dropFirst(3)
        }
        return String(data: clean, encoding: encoding)
    }

    public static func detectLineEnding(_ text: String) -> LineEnding {
        if text.contains("\r\n") { return .crlf }
        if text.contains("\r") { return .cr }
        return .lf
    }

    /// 直接按字节判断换行风格（UTF-8 文本用，比 String 查找快得多）。
    ///
    /// 逐字节扫 81 MB 要 0.5 秒，拖慢大文件的打开速度；这里按 8 字节一组
    /// 先做快速筛查（组内没有 \r 就整组跳过），只有含 \r 的组才逐字节确认。
    /// 纯 LF 的日志/JSON 类大文件基本整段跳过，几十 MB 只要几十毫秒。
    public static func detectLineEnding(in data: Data) -> LineEnding {
        var crLocation = -1
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            let count = buffer.count
            let wordEnd = count - (count % 8)
            var index = 0
            while index < wordEnd {
                let word = buffer.loadUnaligned(fromByteOffset: index, as: UInt64.self)
                let probe = word ^ 0x0D0D0D0D0D0D0D0D
                let hasZeroByte = (probe &- 0x0101010101010101) & ~probe & 0x8080808080808080 != 0
                if hasZeroByte {
                    for offset in 0..<8 {
                        let position = index + offset
                        if buffer[position] == 0x0D { crLocation = position; break }
                    }
                    if crLocation >= 0 { return }
                }
                index += 8
            }
            var tail = wordEnd
            while tail < count {
                if buffer[tail] == 0x0D { crLocation = tail; break }
                tail += 1
            }
        }
        guard crLocation >= 0 else { return .lf }
        if crLocation + 1 < data.count, data[data.startIndex + crLocation + 1] == 0x0A { return .crlf }
        return .cr
    }

    public static func normalize(_ text: String, to ending: LineEnding) -> String {
        let unix = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        switch ending {
        case .lf: return unix
        case .crlf: return unix.replacingOccurrences(of: "\n", with: "\r\n")
        case .cr: return unix.replacingOccurrences(of: "\n", with: "\r")
        }
    }

    /// 简体中文：GBK（CFStringEncoding 0x0631）与 GB18030（0x0632）。
    /// GB18030 是 GBK 的超集，两者都能正确读写 GBK 文件。
    public static let gbk = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0631))
    )
    public static let gb18030 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0632))
    )

    public static func displayName(_ encoding: String.Encoding) -> String {
        if encoding == .utf8 { return "UTF-8" }
        if encoding == .utf16 { return "UTF-16" }
        if encoding == .utf16LittleEndian { return "UTF-16LE" }
        if encoding == .utf16BigEndian { return "UTF-16BE" }
        if encoding == .isoLatin1 { return "ISO Latin-1" }
        if encoding == .macOSRoman { return "Mac Roman" }
        if encoding == gbk { return "GBK" }
        if encoding == gb18030 { return "GB18030" }
        return "编码 \(encoding.rawValue)"
    }

    public static func allSupported() -> [String.Encoding] {
        return [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian,
                gbk, gb18030, .isoLatin1, .macOSRoman]
    }
}
