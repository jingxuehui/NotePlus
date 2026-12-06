import AppKit
import NotePlusCore

/// 标签页文件类型图标。
///
/// - 新建（尚未保存）文档与 `.txt` / `.text` 纯文本文件：使用深灰圆角「TXT」徽章。
/// - 其他文件类型：圆角字母徽章，按扩展名 / 语言区分缩写与低饱和配色。
///
/// 两类图标都用矢量绘制，16×16pt，在 Retina 与放大预览下保持清晰。
enum NPTabIcon {
    private enum Style {
        case badge(text: String, color: NSColor)
        case newFile
    }

    struct Spec {
        let text: String
        let color: NSColor
    }

    static func image(for document: EditorDocument) -> NSImage {
        switch style(for: document) {
        case .newFile:
            return newFileImage()
        case .badge(let text, let color):
            return badgeImage(text: text, color: color)
        }
    }

    /// 图标选择规则：
    /// - 未关联文件（`fileURL == nil`）即新建文档：新建文件图标
    /// - `.txt` / `.text`：新建文件图标（纯文本）
    /// - 有扩展名：按扩展名映射的字母徽章
    /// - 无扩展名文件：按当前语言映射，切换语法时图标同步刷新
    private static func style(for document: EditorDocument) -> Style {
        let ext = document.fileURL?.pathExtension.lowercased() ?? ""
        if document.fileURL == nil || ext == "txt" || ext == "text" {
            return .newFile
        }
        if !ext.isEmpty {
            if let mapped = byExtension(ext) {
                return .badge(text: mapped.text, color: mapped.color)
            }
            return .badge(text: String(ext.prefix(3)).uppercased(), color: rgb(0.43, 0.48, 0.55))
        }
        let spec = byLanguage(document.language)
        return .badge(text: spec.text, color: spec.color)
    }

    // MARK: - 新建文件 / 纯文本图标

    /// 深灰圆角方块 + 白色「TXT」字样，与参考图一致。
    private static func newFileImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ -> Bool in
            let rect = NSRect(x: 0.6, y: 0.6, width: 14.8, height: 14.8)
            let body = NSBezierPath(roundedRect: rect, xRadius: 4.2, yRadius: 4.2)
            NSColor(calibratedRed: 0.302, green: 0.333, blue: 0.365, alpha: 1).setFill()
            body.fill()

            let label = "TXT" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 6.4, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let size = label.size(withAttributes: attributes)
            label.draw(
                at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 + 0.3),
                withAttributes: attributes
            )
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: - 字母徽章

    private static func badgeImage(text: String, color: NSColor) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect -> Bool in
            let path = NSBezierPath(
                roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                xRadius: 3.5,
                yRadius: 3.5
            )
            color.setFill()
            path.fill()

            let stroke = color.blended(withFraction: 0.22, of: .black) ?? color
            stroke.setStroke()
            path.lineWidth = 0.8
            path.stroke()

            let count = text.count
            // 3 字符缩写需更小字号 + 轻微负字距，确保完整落在 16pt 徽章内
            let fontSize: CGFloat = count >= 3 ? 6.5 : (count == 2 ? 8.5 : 10)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            var attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: fontSize),
                .foregroundColor: NSColor.white,
                .paragraphStyle: style
            ]
            if count >= 3 { attributes[.kern] = -0.3 }
            let textRect = NSRect(
                x: -1,
                y: (rect.height - fontSize) / 2 - 1.5,
                width: rect.width + 2,
                height: fontSize + 3
            )
            (text as NSString).draw(in: textRect, withAttributes: attributes)
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: - 扩展名 / 语言映射

    private static func byExtension(_ ext: String) -> Spec? {
        switch ext {
        // 图片：只读预览标签，用一眼能认出的格式徽章
        case "png":              return Spec(text: "PNG", color: rgb(0.26, 0.60, 0.45))
        case "jpg", "jpeg":      return Spec(text: "JPG", color: rgb(0.82, 0.55, 0.24))
        case "gif":              return Spec(text: "GIF", color: rgb(0.58, 0.42, 0.72))
        case "webp":             return Spec(text: "WEB", color: rgb(0.24, 0.58, 0.62))
        case "bmp":              return Spec(text: "BMP", color: rgb(0.44, 0.52, 0.62))
        case "ico":              return Spec(text: "ICO", color: rgb(0.56, 0.46, 0.36))
        case "avif":             return Spec(text: "AVF", color: rgb(0.32, 0.46, 0.72))
        case "swift":            return Spec(text: "SW",  color: rgb(0.86, 0.44, 0.20))
        case "m", "mm":          return Spec(text: "OC",  color: rgb(0.34, 0.50, 0.68))
        case "c", "h":           return Spec(text: "C",   color: rgb(0.40, 0.52, 0.66))
        case "cc", "cpp", "cxx", "hpp":
                                  return Spec(text: "C+",  color: rgb(0.28, 0.45, 0.68))
        case "js", "jsx", "mjs": return Spec(text: "JS",  color: rgb(0.82, 0.65, 0.24))
        case "ts", "tsx":        return Spec(text: "TS",  color: rgb(0.28, 0.45, 0.72))
        case "py":               return Spec(text: "PY",  color: rgb(0.30, 0.55, 0.62))
        case "json", "jsonc":    return Spec(text: "{}",  color: rgb(0.36, 0.60, 0.42))
        case "md", "markdown":   return Spec(text: "MD",  color: rgb(0.50, 0.42, 0.66))
        case "sh", "zsh", "bash":return Spec(text: "SH",  color: rgb(0.36, 0.40, 0.45))
        case "html", "htm":      return Spec(text: "<>",  color: rgb(0.80, 0.42, 0.32))
        case "css":              return Spec(text: "CSS", color: rgb(0.42, 0.44, 0.72))
        case "xml", "plist":     return Spec(text: "XML", color: rgb(0.38, 0.58, 0.48))
        case "yml", "yaml":      return Spec(text: "YML", color: rgb(0.40, 0.56, 0.52))
        case "log":              return Spec(text: "LOG", color: rgb(0.50, 0.53, 0.57))
        case "csv", "tsv":       return Spec(text: "CSV", color: rgb(0.44, 0.55, 0.52))
        case "ini", "conf", "config", "toml":
                                  return Spec(text: "CFG", color: rgb(0.48, 0.50, 0.56))
        case "go":               return Spec(text: "GO",  color: rgb(0.30, 0.56, 0.62))
        case "rs":               return Spec(text: "RS",  color: rgb(0.52, 0.42, 0.36))
        case "java":             return Spec(text: "JV",  color: rgb(0.72, 0.40, 0.34))
        case "rb":               return Spec(text: "RB",  color: rgb(0.70, 0.36, 0.36))
        case "php":              return Spec(text: "PHP", color: rgb(0.46, 0.46, 0.66))
        case "sql":              return Spec(text: "SQL", color: rgb(0.40, 0.52, 0.62))
        case "kt", "kts":        return Spec(text: "KT",  color: rgb(0.66, 0.48, 0.90))
        case "cs":               return Spec(text: "C#",  color: rgb(0.55, 0.40, 0.62))
        case "pl", "pm":         return Spec(text: "PL",  color: rgb(0.42, 0.46, 0.60))
        case "lua":              return Spec(text: "LUA", color: rgb(0.32, 0.42, 0.70))
        case "r":                return Spec(text: "R",   color: rgb(0.40, 0.55, 0.70))
        case "dart":             return Spec(text: "DA",  color: rgb(0.25, 0.62, 0.76))
        case "scala", "sc":      return Spec(text: "SC",  color: rgb(0.74, 0.35, 0.28))
        case "groovy", "gradle": return Spec(text: "GR",  color: rgb(0.42, 0.55, 0.66))
        case "ps1", "psm1":      return Spec(text: "PS",  color: rgb(0.25, 0.45, 0.72))
        case "bat", "cmd":       return Spec(text: "BAT", color: rgb(0.45, 0.48, 0.52))
        case "mk", "makefile":   return Spec(text: "MK",  color: rgb(0.48, 0.50, 0.44))
        case "diff", "patch":    return Spec(text: "±",   color: rgb(0.46, 0.52, 0.46))
        case "asm", "s":         return Spec(text: "ASM", color: rgb(0.50, 0.44, 0.36))
        default:                 return nil
        }
    }

    /// 仅用于「有文件路径但无扩展名」的文档（如 Makefile、README）。
    private static func byLanguage(_ language: Language) -> Spec {
        switch language {
        case .plainText:   return Spec(text: "•",   color: rgb(0.55, 0.58, 0.62))
        case .swift:       return Spec(text: "SW",  color: rgb(0.86, 0.44, 0.20))
        case .objc:        return Spec(text: "OC",  color: rgb(0.34, 0.50, 0.68))
        case .c:           return Spec(text: "C",   color: rgb(0.40, 0.52, 0.66))
        case .cpp:         return Spec(text: "C+",  color: rgb(0.28, 0.45, 0.68))
        case .javascript:  return Spec(text: "JS",  color: rgb(0.82, 0.65, 0.24))
        case .typescript:  return Spec(text: "TS",  color: rgb(0.28, 0.45, 0.72))
        case .python:      return Spec(text: "PY",  color: rgb(0.30, 0.55, 0.62))
        case .json:        return Spec(text: "{}",  color: rgb(0.36, 0.60, 0.42))
        case .markdown:    return Spec(text: "MD",  color: rgb(0.50, 0.42, 0.66))
        case .shell:       return Spec(text: "SH",  color: rgb(0.36, 0.40, 0.45))
        case .html:        return Spec(text: "<>",  color: rgb(0.80, 0.42, 0.32))
        case .css:         return Spec(text: "CSS", color: rgb(0.42, 0.44, 0.72))
        case .xml:         return Spec(text: "XML", color: rgb(0.38, 0.58, 0.48))
        case .yaml:        return Spec(text: "YML", color: rgb(0.40, 0.56, 0.52))
        case .java:        return Spec(text: "JV",  color: rgb(0.72, 0.40, 0.34))
        case .kotlin:      return Spec(text: "KT",  color: rgb(0.66, 0.48, 0.90))
        case .go:          return Spec(text: "GO",  color: rgb(0.30, 0.56, 0.62))
        case .rust:        return Spec(text: "RS",  color: rgb(0.52, 0.42, 0.36))
        case .php:         return Spec(text: "PHP", color: rgb(0.46, 0.46, 0.66))
        case .ruby:        return Spec(text: "RB",  color: rgb(0.70, 0.36, 0.36))
        case .sql:         return Spec(text: "SQL", color: rgb(0.40, 0.52, 0.62))
        case .csharp:      return Spec(text: "C#",  color: rgb(0.55, 0.40, 0.62))
        case .perl:        return Spec(text: "PL",  color: rgb(0.42, 0.46, 0.60))
        case .lua:         return Spec(text: "LUA", color: rgb(0.32, 0.42, 0.70))
        case .r:           return Spec(text: "R",   color: rgb(0.40, 0.55, 0.70))
        case .dart:        return Spec(text: "DA",  color: rgb(0.25, 0.62, 0.76))
        case .scala:       return Spec(text: "SC",  color: rgb(0.74, 0.35, 0.28))
        case .groovy:      return Spec(text: "GR",  color: rgb(0.42, 0.55, 0.66))
        case .powershell:  return Spec(text: "PS",  color: rgb(0.25, 0.45, 0.72))
        case .batch:       return Spec(text: "BAT", color: rgb(0.45, 0.48, 0.52))
        case .makefile:    return Spec(text: "MK",  color: rgb(0.48, 0.50, 0.44))
        case .ini:         return Spec(text: "INI", color: rgb(0.48, 0.50, 0.56))
        case .toml:        return Spec(text: "TML", color: rgb(0.50, 0.46, 0.42))
        case .diff:        return Spec(text: "±",   color: rgb(0.46, 0.52, 0.46))
        case .assembly:    return Spec(text: "ASM", color: rgb(0.50, 0.44, 0.36))
        }
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
    }
}
