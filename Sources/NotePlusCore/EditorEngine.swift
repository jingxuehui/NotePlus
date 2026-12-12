import AppKit

public struct FindOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let caseSensitive = FindOptions(rawValue: 1 << 0)
    public static let wholeWord = FindOptions(rawValue: 1 << 1)
    public static let regularExpression = FindOptions(rawValue: 1 << 2)

    public var nsRegularExpressionOptions: NSRegularExpression.Options {
        var options: NSRegularExpression.Options = []
        if !contains(.caseSensitive) { options.insert(.caseInsensitive) }
        return options
    }
}

public protocol EditorEngine: AnyObject {
    var view: NSView { get }
    var text: String { get set }
    var theme: EditorTheme { get set }
    var font: NSFont { get set }
    var language: Language { get set }
    var selectedRange: NSRange { get set }

    var onTextChange: ((String) -> Void)? { get set }
    var onCursorChange: ((Int, Int) -> Void)? { get set }

    func lineAndColumn(at location: Int) -> (line: Int, column: Int)
    /// 当前可视区域覆盖的行范围（1 基，含首尾），供文档地图画视口框
    func visibleLineRange() -> (first: Int, last: Int)
    func scrollToLine(_ line: Int)
    /// 只滚动到指定范围可见，不改变选区、不抢焦点（查找时保持光标留在查找框）
    func scrollToRange(_ range: NSRange)
    func findAll(_ query: String, options: FindOptions) -> [NSRange]
    func replaceAll(_ query: String, with replacement: String, options: FindOptions) -> Int
    func insertText(_ text: String)
    func focus()
}

public extension EditorEngine {
    func lineAndColumn(_ range: NSRange) -> (line: Int, column: Int) {
        lineAndColumn(at: range.location)
    }
}

public func lineAndColumn(in text: String, at location: Int) -> (line: Int, column: Int) {
    let index = text.index(text.startIndex, offsetBy: min(max(location, 0), text.count))
    let prefix = text[text.startIndex..<index]
    let line = prefix.filter { $0 == "\n" }.count + 1
    let lastNewline = prefix.lastIndex(of: "\n")
    let column: Int
    if let lastNewline {
        column = prefix.distance(from: prefix.index(after: lastNewline), to: prefix.endIndex) + 1
    } else {
        column = prefix.count + 1
    }
    return (line, column)
}

public func lineStartLocations(in text: String) -> [Int] {
    // 用 NSString 按行推进比逐字符遍历快得多（大文件下差别是数量级）
    let ns = text as NSString
    var starts = [0]
    var location = 0
    while location < ns.length {
        let range = ns.lineRange(for: NSRange(location: location, length: 0))
        let next = NSMaxRange(range)
        guard next > location else { break }
        if next < ns.length {
            starts.append(next)
        } else {
            let last = ns.character(at: ns.length - 1)
            if last == 10 || last == 13 { starts.append(next) }
        }
        location = next
    }
    return starts
}

/// 行统计：每行起始 UTF-16 偏移，以及每行按「ASCII 记 1 列、全角字符记 2 列」折算的列数。
///
/// 大文件（几十 MB、开自动换行）下，文档总高度只能靠估算：`ensureLayout` / `usedRect`
/// 会强制整篇排版（实测 80 MB 需要 23 秒），而按行统计外推只要几百毫秒，误差约 2%。
public struct TextLineProfile: Sendable {
    public let lineStarts: [Int]
    public let lineColumns: [Int32]

    public init(lineStarts: [Int], lineColumns: [Int32]) {
        self.lineStarts = lineStarts
        self.lineColumns = lineColumns
    }

    public var lineCount: Int { max(lineStarts.count, 1) }
}

/// 求出行首偏移与每行列数；供后台线程调用。
///
/// 行首靠 `NSString.lineRange` 逐行推进（只跟行数有关，跟字节数无关），
/// 每行列数用「行长度 × 抽样得到的列宽系数」估算，避免为了统计宽度把整篇 80 MB 逐字符扫一遍。
public func textLineProfile(in text: String) -> TextLineProfile {
    let ns = text as NSString
    let length = ns.length
    guard length > 0 else { return TextLineProfile(lineStarts: [0], lineColumns: [0]) }

    let starts = lineStartLocations(in: text)
    let scale = sampledColumnScale(in: ns)
    var columns: [Int32] = []
    columns.reserveCapacity(starts.count)
    for index in starts.indices {
        let start = starts[index]
        let end = index + 1 < starts.count ? starts[index + 1] : length
        var content = max(end - start, 0)
        // 去掉行尾换行符（CRLF 两个字符）
        while content > 0 {
            let last = ns.character(at: start + content - 1)
            if last == 10 || last == 13 { content -= 1 } else { break }
        }
        columns.append(Int32(min(Double(content) * scale, 4_000_000)))
    }
    return TextLineProfile(lineStarts: starts, lineColumns: columns)
}

/// 抽样估算「每个 UTF-16 单元折算多少列」：半角 1 列、全角 2 列、tab 4 列。
/// 只在文件里均匀取几小段，几十 MB 的文本也只要几毫秒。
private func sampledColumnScale(in ns: NSString) -> Double {
    let length = ns.length
    let sampleSize = 1 << 18
    let chunks = max(min(8, length / max(sampleSize, 1)), 1)
    var buffer = [unichar](repeating: 0, count: min(sampleSize, length))
    var units = 0
    var columns = 0
    for chunk in 0..<chunks {
        let span = max(length - sampleSize, 0)
        let location = chunks > 1 ? span * chunk / (chunks - 1) : 0
        let count = min(sampleSize, length - location)
        guard count > 0 else { continue }
        ns.getCharacters(&buffer, range: NSRange(location: location, length: count))
        for offset in 0..<count {
            let scalar = buffer[offset]
            units += 1
            if scalar == 9 {
                columns += 4
            } else if scalar < 0x1100 {
                columns += 1
            } else {
                columns += isWideCharacter(scalar) ? 2 : 1
            }
        }
    }
    guard units > 0 else { return 1 }
    return min(max(Double(columns) / Double(units), 1), 2)
}

private func isWideCharacter(_ scalar: unichar) -> Bool {
    switch scalar {
    case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF,
         0x4E00...0x9FFF, 0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF,
         0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6:
        return true
    default:
        return false
    }
}

public final class NativeTextEditorEngine: NSObject, EditorEngine, NSTextViewDelegate, NSTextStorageDelegate,
                                           NSMenuItemValidation {
    public let scrollView: NSScrollView
    private let textView: NPEditorTextView
    private let ruler: LineNumberRuler

    public var onTextChange: ((String) -> Void)?
    public var onCursorChange: ((Int, Int) -> Void)?
    /// 每一次用户编辑（输入 / 删除 / 粘贴 …）都按「范围 + 替换文本」上报，供宏录制使用
    public var onUserEdit: ((NSRange, String) -> Void)?

    /// 从 Finder 拖入文件时转发给主窗口打开（返回 true 表示已处理）
    public var onFileDrop: (([URL]) -> Bool)? {
        get { textView.onFileDrop }
        set { textView.onFileDrop = newValue }
    }
    /// 拖入 / 拖离编辑器时通知外部刷新高亮框（true 进入 / false 离开）
    public var onFileDragHover: ((Bool) -> Void)? {
        get { textView.onFileDragHover }
        set { textView.onFileDragHover = newValue }
    }

    public var theme: EditorTheme {
        didSet { applyTheme() }
    }
    public var font: NSFont {
        didSet { applyTheme(); highlightNow() }
    }
    public var language: Language {
        didSet { highlightNow() }
    }

    private var isHighlighting = false
    private var highlightWorkItem: DispatchWorkItem?
    private var bookmarkLines: Set<Int> = []
    private var lineStarts: [Int] = [0]
    /// 每行列数（仅大文件模式使用），用于估算文档总高度
    private var lineColumns: [Int32] = []
    /// 大文件模式下最近一次按可视区域着色的范围（临时属性，不进 textStorage）
    private var tempHighlightRange: NSRange?
    private var visibleHighlightWorkItem: DispatchWorkItem?

    public var view: NSView { scrollView }

    public var text: String {
        get { textView.string }
        set {
            // 灌入文本时 NSTextView 会重设选区并触发选择回调，
            // 此时行首缓存还是旧的，大文件下会退化成整篇扫描而卡死，这里先屏蔽。
            replaceAllContent(with: newValue)
            scheduleLineStartsRebuild()
            highlightNow()
            onTextChange?(newValue)
        }
    }

    /// 载入大文件文本：行首缓存可由后台算好一并传入，避免主线程整篇扫一遍
    public func loadText(_ text: String, lineStarts starts: [Int]?) {
        replaceAllContent(with: text)
        lineStartsGeneration &+= 1
        if let starts, !starts.isEmpty {
            applyLineStarts(starts)
        } else {
            // 直接用刚灌入的字符串做快照，避免再从 textView 拷一份几十 MB 的文本
            scheduleLineStartsRebuild(snapshot: text)
        }
        applyEstimatedDocumentSize()
        highlightNow()
        onTextChange?(text)
    }

    /// 整篇替换文本；大文件一次性替换不宜进撤销栈（几百 MB 的历史记录既慢又占内存）
    private func replaceAllContent(with newValue: String) {
        let undo = textView.undoManager
        undo?.disableUndoRegistration()
        isReplacingText = true
        textView.replaceCharacters(in: NSRange(location: 0, length: (textView.string as NSString).length), with: newValue)
        isReplacingText = false
        undo?.enableUndoRegistration()
        textView.breakUndoCoalescing()
    }

    /// 正在整篇替换文本（此时跳过选择回调里的行列计算）
    private var isReplacingText = false

    /// 行首缓存（行数）更新完成的通知，供状态栏刷新
    public var onLineStartsUpdated: (() -> Void)?

    /// 行首缓存代次：后台重算完成时用它校验文本是否已被改动
    private var lineStartsGeneration = 0
    private var lineStartsWorkItem: DispatchWorkItem?

    /// 重建行首缓存：大文件在后台算（几万行要几百毫秒，不能占着主线程）
    private func scheduleLineStartsRebuild(snapshot provided: String? = nil) {
        lineStartsGeneration &+= 1
        let generation = lineStartsGeneration
        lineStartsWorkItem?.cancel()

        guard avoidsFullLayout else {
            rebuildLineStarts()
            return
        }
        let snapshot = provided ?? textView.string
        let item = DispatchWorkItem { [weak self] in
            let profile = textLineProfile(in: snapshot)
            DispatchQueue.main.async {
                guard let self, self.lineStartsGeneration == generation else { return }
                self.applyProfile(profile)
            }
        }
        lineStartsWorkItem = item
        DispatchQueue.global(qos: .userInitiated).async(execute: item)
    }

    private func applyLineStarts(_ starts: [Int]) {
        lineStarts = starts
        if lineColumns.count != starts.count {
            lineColumns = []
        }
        ruler.lineStarts = starts
        textView.needsDisplay = true
        onLineStartsUpdated?()
    }

    /// 后台算好的行统计：行首 + 每行列数一起落地，然后按列数重估文档高度
    private func applyProfile(_ profile: TextLineProfile) {
        lineStarts = profile.lineStarts
        lineColumns = profile.lineColumns
        ruler.lineStarts = lineStarts
        applyEstimatedDocumentSize()
        textView.needsDisplay = true
        onLineStartsUpdated?()
    }

    public var selectedRange: NSRange {
        get { textView.selectedRange() }
        set { textView.setSelectedRange(newValue) }
    }

    /// 是否启用语法高亮。大文件下同样开启，只是改为「按可视区域用临时属性着色」，
    /// 不再把整篇文本重新设一遍属性（那样会触发全量重排）。
    public var syntaxHighlightingEnabled = true

    /// 大文件模式：不追求精确总高度，排版完全交给可视区域按需触发。
    ///
    /// 关闭后：
    /// - 开启非连续排版，只排当前可见区域；
    /// - 文本视图改为手动定高（`isVerticallyResizable = false`），
    ///   避免 NSTextView 为了自适应高度调用 `usedRect` 把整篇文本排一遍（80 MB 需 20 秒以上）；
    /// - 文档高度按行统计估算，误差约 2%；
    /// - 语法高亮只作用于可视区域，通过 layout manager 的临时属性实现。
    public var avoidsFullLayout = false {
        didSet {
            guard avoidsFullLayout != oldValue else { return }
            // 非连续排版：只排当前可见区域，几十 MB 的文档也不会被后台逐行预排到 100% CPU
            textView.layoutManager?.allowsNonContiguousLayout = avoidsFullLayout
            // 自适应高度会去问 layout manager 要文档总高度，等于整篇排版，大文件必须关掉
            textView.isVerticallyResizable = !avoidsFullLayout
            setSelectionGesturesEnabled(!avoidsFullLayout)
            if avoidsFullLayout {
                applyEstimatedDocumentSize()
            } else {
                textView.isHorizontallyResizable = false
                textView.autoresizingMask = [.width]
            }
        }
    }

    /// 是否显示缩进参考线
    public var showsIndentGuides: Bool {
        get { textView.showsIndentGuides }
        set { textView.showsIndentGuides = newValue }
    }

    /// 自动换行：开启时长行按可视宽度折行；关闭后长行水平展开并出现横向滚动条。
    /// 注意不能用 `!isHorizontallyResizable` 反推：大文件模式无论换行与否都手动定宽，
    /// 反推会把「已关换行」误判成折行，导致大文件在关掉换行时仍然折行。
    public var wrapsText = true {
        didSet {
            guard let container = textView.textContainer,
                  let layout = textView.layoutManager else { return }
            let clip = scrollView.contentSize
            let inset = textView.textContainerInset

            // 大文件：宽度和高度都靠估算，绝不调用 ensureLayout / usedRect
            if avoidsFullLayout {
                if wrapsText {
                    textView.isHorizontallyResizable = false
                    textView.autoresizingMask = [.width]
                    container.widthTracksTextView = true
                    scrollView.hasHorizontalScroller = false
                    container.containerSize = NSSize(width: max(clip.width, 1),
                                                     height: CGFloat.greatestFiniteMagnitude)
                } else {
                    textView.isHorizontallyResizable = false
                    textView.autoresizingMask = []
                    container.widthTracksTextView = false
                    container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                     height: CGFloat.greatestFiniteMagnitude)
                    scrollView.hasHorizontalScroller = true
                }
                applyEstimatedDocumentSize()
                scrollView.reflectScrolledClipView(scrollView.contentView)
                textView.needsDisplay = true
                ruler.needsDisplay = true
                return
            }

            if wrapsText {
                textView.isHorizontallyResizable = false
                textView.autoresizingMask = [.width]
                container.widthTracksTextView = true
                scrollView.hasHorizontalScroller = false
                // 关键：先把宽度收回到可视宽度，容器宽度随文本视图跟踪，
                // 长行才会按窗口宽度折行（否则宽度停留在内容宽度，既不折行也无法横向滚动）
                let width = max(clip.width, 1)
                container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
                layout.ensureLayout(for: container)
                let wrappedHeight = layout.usedRect(for: container).height
                textView.frame = NSRect(x: 0, y: 0,
                                        width: width,
                                        height: max(ceil(wrappedHeight + inset.height * 2), clip.height))
            } else {
                textView.isHorizontallyResizable = true
                textView.autoresizingMask = []
                container.widthTracksTextView = false
                container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                 height: CGFloat.greatestFiniteMagnitude)
                scrollView.hasHorizontalScroller = true
                // 按内容实际宽度展开文本视图，长行可横向滚动查看
                layout.ensureLayout(for: container)
                let used = layout.usedRect(for: container)
                textView.frame = NSRect(x: 0, y: 0,
                                        width: max(ceil(used.width + inset.width * 2 + 2), clip.width),
                                        height: max(ceil(used.height + inset.height * 2), clip.height))
            }
            scrollView.reflectScrolledClipView(scrollView.contentView)
            textView.needsDisplay = true
            ruler.needsDisplay = true
        }
    }

    /// 换行模式下列宽变化后重新折算文本视图高度（窗口缩放后仍能滚动看到尾部内容）
    public func refitWrappedLayoutIfNeeded() {
        guard wrapsText,
              let container = textView.textContainer,
              let layout = textView.layoutManager else { return }
        let clip = scrollView.contentSize
        let width = max(clip.width, 1)
        guard abs(width - textView.frame.width) > 0.5 else { return }
        guard !avoidsFullLayout else {
            applyEstimatedDocumentSize()
            return
        }
        textView.frame.size.width = width
        container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let inset = textView.textContainerInset
        let height = max(ceil(layout.usedRect(for: container).height + inset.height * 2), clip.height)
        textView.frame.size.height = height
        textView.needsDisplay = true
        ruler.needsDisplay = true
    }

    // MARK: - 大文件：文档尺寸估算

    /// 估算文档尺寸并套到文本视图上（大文件专用，不做任何实际排版）。
    ///
    /// 滚动视图需要文档高度才能滚动，而精确高度只能靠整篇排版拿到。
    /// 高度优先取 layout manager 自己的估值：非连续排版下它按内部估算定位尚未排版的区域，
    /// 文档高度跟它对齐，滚到底部才正好停在文件末尾；行统计估算只在拿不到估值时兜底。
    private func applyEstimatedDocumentSize() {
        guard avoidsFullLayout, let container = textView.textContainer else { return }
        let clip = scrollView.contentSize
        let width = max(clip.width, 80)
        let size: NSSize
        if wrapsText {
            container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            let height = textKitEstimatedHeight() ?? estimatedHeight(forWidth: width)
            size = NSSize(width: width, height: max(height, clip.height))
        } else {
            let contentWidth = estimatedContentWidth()
            let height = textKitEstimatedHeight() ?? estimatedHeight(forWidth: CGFloat.greatestFiniteMagnitude)
            size = NSSize(width: max(contentWidth, clip.width), height: max(height, clip.height))
        }
        guard textView.frame.size != size else { return }
        textView.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        textView.needsDisplay = true
        ruler.needsDisplay = true
    }

    /// layout manager 对整篇文档高度的估值（O(1)：只问最后一个字形的位置，不触发整篇排版）。
    ///
    /// 非连续排版时，尚未排版的区域在 layout manager 内部是按估值定位的；
    /// 若我们自己另算一个高度，滚到底部就会落在真实内容之外，文件末尾再也看不到。
    private func textKitEstimatedHeight() -> CGFloat? {
        guard let layout = textView.layoutManager, layout.numberOfGlyphs > 0 else { return nil }
        let lastGlyph = layout.numberOfGlyphs - 1
        let rect = layout.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil)
        guard rect.maxY > 0 else { return nil }
        // 末尾留两行余量，保证最后一行完整可见
        return rect.maxY + textView.textContainerInset.height * 2 + effectiveLineHeight * 2
    }

    /// 单个 ASCII 字符的宽度（等宽字体下所有半角字符同宽）
    private var monospaceCharacterWidth: CGFloat {
        let measured = ("0" as NSString).size(withAttributes: [.font: font]).width
        return max(measured, 1)
    }

    /// 行高：优先用真实行片段高度。
    /// `defaultLineHeight(for:)` 含 leading，比实际片段高 2pt 左右，直接用会把总高估高 14%。
    private var effectiveLineHeight: CGFloat {
        guard let layout = textView.layoutManager, layout.numberOfGlyphs > 0 else {
            return textView.layoutManager?.defaultLineHeight(for: font) ?? (font.pointSize * 1.3)
        }
        // 只排最前面一行：拿到真实片段高度，代价可以忽略
        if let container = textView.textContainer {
            layout.ensureLayout(forBoundingRect: NSRect(x: 0, y: 0, width: max(container.size.width, 1), height: 40),
                                in: container)
        }
        let height = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).height
        return height > 1 ? height : layout.defaultLineHeight(for: font)
    }

    /// 文本容器里一行能放下多少列（宽度可能传入无穷大表示「不换行」，这里做上限钳制避免溢出）
    private func columnsPerLine(forWidth width: CGFloat) -> Int {
        let padding = (textView.textContainer?.lineFragmentPadding ?? 0) * 2
        let inset = textView.textContainerInset.width * 2
        let unitWidth = monospaceCharacterWidth
        let usable = min(max(width - padding - inset, unitWidth * 8), unitWidth * 100_000)
        return max(Int(usable / unitWidth), 1)
    }

    /// 折行后每一行能塞满多少列。
    /// 折行会在空格处断开，除第一行外每行都会剩下半截词的空白（实测约 14% 放不满），
    /// 不修正的话长行（压缩成一行的 JSON）总高度会估矮十几个百分点。
    private func continuationColumns(forWidth width: CGFloat) -> Int {
        max(Int(Double(columnsPerLine(forWidth: width)) * 0.86), 1)
    }

    /// 估算文档总高度：逐行把列数折算成视觉行数（等宽字体下实测误差 1% 以内）
    private func estimatedHeight(forWidth width: CGFloat) -> CGFloat {
        let inset = textView.textContainerInset
        let lineHeight = effectiveLineHeight
        let firstLine = columnsPerLine(forWidth: width)
        let laterLines = continuationColumns(forWidth: width)
        var visualLines = 0
        if lineColumns.count == lineStarts.count, !lineColumns.isEmpty {
            for columns in lineColumns {
                let columnCount = Int(columns)
                if columnCount <= firstLine {
                    visualLines += 1
                } else {
                    visualLines += 1 + (columnCount - firstLine + laterLines - 1) / laterLines
                }
            }
        } else {
            // 列数还没算好：先按字符总数粗估，等后台的行统计回来再校正
            let length = (textView.string as NSString).length
            visualLines = max(1 + (length + laterLines - 1) / laterLines, 1)
        }
        // 留 1% 余量：估矮了会导致文档末尾滚不到
        return ceil(CGFloat(visualLines) * lineHeight * 1.02) + inset.height * 2 + lineHeight * 2
    }

    /// 不换行时的内容宽度（最长一行）
    private func estimatedContentWidth() -> CGFloat {
        let inset = textView.textContainerInset
        let longest = lineColumns.reduce(Int32(0)) { max($0, $1) }
        let columns = longest > 0 ? Int(longest) : columnsPerLine(forWidth: scrollView.contentSize.width)
        return ceil(CGFloat(columns) * monospaceCharacterWidth) + inset.width * 2 + 20
    }

    /// 供查找栏浮层使用：把文本整体下移，避免第一条内容被浮层挡住
    public var extraTopInset: CGFloat = 0 {
        didSet {
            guard extraTopInset != oldValue else { return }
            textView.textContainerInset = NSSize(width: 0, height: extraTopInset)
            applyEstimatedDocumentSize()
            ruler.needsDisplay = true
        }
    }

    public init(theme: EditorTheme = .light, font: NSFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular), language: Language = .plainText) {
        self.theme = theme
        self.font = font
        self.language = language

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)

        textView = NPEditorTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: container)
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = true
        textView.allowsUndo = true
        textView.usesFindBar = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = font
        textView.textColor = theme.foreground
        textView.insertionPointColor = theme.foreground
        textView.selectedTextAttributes = [.backgroundColor: theme.selectionBackground]
        // 宽度跟随滚动视图，长行按可视宽度折行（否则文本视图停在初始 800pt 宽）
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        // 文本按可视宽度折行，不需要横向滚动；滚动条自动隐藏，避免底部/右侧留下灰色轨道
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = theme.background

        ruler = LineNumberRuler(scrollView: scrollView, bookmarks: bookmarkLines)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        super.init()
        // 右键菜单：编辑动作走响应链，查找 / 替换 / 书签转发给标签控制器
        textView.contextMenuProvider = { [weak self] in self?.contextMenu }
        storage.delegate = self
        textView.delegate = self
        applyTheme()

        // 大文件只给可视区域着色，滚动后要重新着色
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(visibleBoundsDidChange),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - 右键菜单

    /// 编辑器右键菜单（懒建后缓存，右键时直接弹出）
    private lazy var contextMenu: NSMenu = makeContextMenu()

    /// 编辑器右键菜单：撤销 / 重做走本引擎（可校验可用性），剪切 / 复制 / 粘贴 / 删除 / 全选
    /// 走响应链交给 NSTextView 处理，查找 / 替换 / 书签由标签控制器的同名 @objc 方法接收。
    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        // 不追加系统「查询 / 翻译 / 搜索」等上下文菜单插件，保持菜单简洁
        menu.allowsContextMenuPlugIns = false
        // 菜单项设置快捷键只是为了显示提示，上下文菜单不会参与全局快捷键分发
        func add(_ title: String, _ action: Selector, target: AnyObject? = nil,
                 key: String = "", modifiers: NSEvent.ModifierFlags = [.command]) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            menu.addItem(item)
        }

        add("撤销", #selector(undoEdit), target: self, key: "z")
        add("重做", #selector(redoEdit), target: self, key: "Z", modifiers: [.command, .shift])
        menu.addItem(.separator())
        add("剪切", #selector(NSText.cut(_:)), key: "x")
        add("复制", #selector(NSText.copy(_:)), key: "c")
        add("粘贴", #selector(NSText.paste(_:)), key: "v")
        add("删除", #selector(NSText.delete(_:)))
        menu.addItem(.separator())
        add("全选", #selector(NSText.selectAll(_:)), key: "a")
        menu.addItem(.separator())
        add("查找…", NSSelectorFromString("contextMenuFind"), key: "f")
        add("替换…", NSSelectorFromString("contextMenuReplace"), key: "f", modifiers: [.command, .option])
        menu.addItem(.separator())
        add("添加/移除书签", NSSelectorFromString("contextMenuToggleBookmark"), key: "b")
        return menu
    }

    @objc private func undoEdit() { textView.undoManager?.undo() }
    @objc private func redoEdit() { textView.undoManager?.redo() }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undoEdit): return textView.undoManager?.canUndo ?? false
        case #selector(redoEdit): return textView.undoManager?.canRedo ?? false
        default: return true
        }
    }

    @objc private func visibleBoundsDidChange() {
        guard avoidsFullLayout else { return }
        visibleHighlightWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // 排版推进后 layout manager 的高度估值会变，跟着校正文档高度，
            // 否则滚到最底部会停在文件末尾之外
            self.applyEstimatedDocumentSize()
            self.refreshVisibleHighlight()
        }
        visibleHighlightWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: item)
    }

    /// 缓存的行数（大文件下用它填状态栏，避免再扫一遍全文）
    public var lineCountFromCache: Int { max(lineStarts.count, 1) }

    /// 大文件下禁用文本视图上的手势识别器。
    ///
    /// macOS 的 NSTextView 在每次 mouseDown 时都会先让手势识别器过一遍，
    /// 其中 `NSTextSelectionManager._textAtPointIsSelected` 要枚举视觉行判断「这个点是否在选区内」，
    /// 它走的 `_NSFastFillAllLayoutHolesForGlyphRange` 会把非连续排版留下的所有空洞全部填满——
    /// 对 81 MB 文档等于整篇重排（实测 20 秒以上），双击直接转圈。
    /// 禁掉后单击/双击/拖选仍由 mouseDown 自身的跟踪逻辑处理，只失去按住查询词典这类次要手势。
    private func setSelectionGesturesEnabled(_ enabled: Bool) {
        textView.suppressesSelectionGestures = !enabled
        for recognizer in textView.gestureRecognizers where recognizer.isEnabled != enabled {
            recognizer.isEnabled = enabled
        }
    }

    /// UTF-16 长度（NSString.length，O(1)）
    public var utf16Length: Int { (textView.string as NSString).length }

    public func setBookmarks(_ lines: Set<Int>) {
        bookmarkLines = lines
        ruler.bookmarks = lines
        ruler.needsDisplay = true
    }

    public func visibleLineRange() -> (first: Int, last: Int) {
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return (1, 1) }
        let total = (textView.string as NSString).length
        guard total > 0 else { return (1, 1) }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect
        let rect = NSRect(x: visible.minX - origin.x,
                          y: visible.minY - origin.y,
                          width: max(visible.width, 1),
                          height: max(visible.height, 1))
        // 只保证可见区域完成排版，大文件下 avoid 整篇 ensureLayout
        layout.ensureLayout(forBoundingRect: rect, in: container)
        let glyphs = layout.glyphRange(forBoundingRect: rect, in: container)
        guard glyphs.length > 0 else { return (1, 1) }
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let first = lineAndColumn(at: chars.location).line
        let last = lineAndColumn(at: max(NSMaxRange(chars) - 1, chars.location)).line
        return (first, max(last, first))
    }

    public func lineAndColumn(at location: Int) -> (line: Int, column: Int) {
        // 用行首缓存二分定位：大文件里逐字符数换行会在每次移动光标时卡一下
        let ns = textView.string as NSString
        guard lineStarts.count > 1 else {
            // 缓存还没建好时，大文件绝不退化成全文扫描
            guard ns.length < 200_000 else { return (1, 1) }
            return NotePlusCore.lineAndColumn(in: text, at: location)
        }
        let clamped = min(max(location, 0), ns.length)
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= clamped { low = mid } else { high = mid - 1 }
        }
        let lineStart = lineStarts[low]
        let prefix = ns.substring(with: NSRange(location: lineStart, length: max(clamped - lineStart, 0)))
        return (low + 1, prefix.count + 1)
    }

    public func scrollToLine(_ line: Int) {
        // 优先用已建好的行首缓存；大文件下现算一遍行首会卡住主线程
        let starts: [Int]
        if lineStarts.count > 1 {
            starts = lineStarts
        } else if utf16Length < 200_000 {
            starts = lineStartLocations(in: text)
        } else {
            return
        }
        guard line >= 1, line <= starts.count else { return }
        let location = starts[line - 1]
        selectedRange = NSRange(location: location, length: 0)
        textView.scrollRangeToVisible(selectedRange)
        focus()
    }

    public func scrollToRange(_ range: NSRange) {
        let total = (textView.string as NSString).length
        guard range.location != NSNotFound, range.location <= total, NSMaxRange(range) <= total else { return }
        // 只滚动，不动选区也不抢焦点，避免查找时编辑器里冒出光标
        textView.scrollRangeToVisible(range)
    }

    public func focus() {
        NSApp.keyWindow?.makeFirstResponder(textView)
    }

    /// 查找结果高亮：全部匹配与当前匹配的底色都来自编辑器主题（跟随配色主题）。
    /// 用 layout manager 的临时属性实现，不污染 textStorage 的语法高亮结果，也不进撤销栈。
    public func setSearchHighlights(_ ranges: [NSRange], current: NSRange?) {
        guard let layoutManager = textView.layoutManager else { return }
        let total = (textView.string as NSString).length
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: total))

        guard !ranges.isEmpty, total > 0 else { return }

        for range in ranges where range.length > 0 && range.location != NSNotFound && NSMaxRange(range) <= total {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: theme.searchHighlight, forCharacterRange: range)
        }
        if let current, current.length > 0, current.location != NSNotFound, NSMaxRange(current) <= total {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: theme.searchCurrent, forCharacterRange: current)
        }
    }

    public func clearSearchHighlights() {
        guard let layoutManager = textView.layoutManager else { return }
        let total = (textView.string as NSString).length
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: total))
    }

    public func findAll(_ query: String, options: FindOptions) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let source = text as NSString
        let full = NSRange(location: 0, length: source.length)

        if options.contains(.regularExpression) {
            guard let regex = try? NSRegularExpression(pattern: query, options: options.nsRegularExpressionOptions) else { return [] }
            return regex.matches(in: text, options: [], range: full).map { $0.range }
        }

        // 全程用 UTF-16 偏移：NSTextView / NSRange 按 UTF-16 计位，而 Swift String 的
        // Character 索引遇到 emoji（代理对）会少 1，导致其后所有匹配高亮整体左移。
        // 也不要先 lowercased 再换算索引：部分字符小写化后长度会变，同样会错位。
        var compareOptions: NSString.CompareOptions = []
        if !options.contains(.caseSensitive) { compareOptions.insert(.caseInsensitive) }

        var results: [NSRange] = []
        var searchRange = full
        while searchRange.location < source.length {
            let found = source.range(of: query, options: compareOptions, range: searchRange)
            if found.location == NSNotFound { break }

            if options.contains(.wholeWord),
               isWordCharacter(source, at: found.location - 1) ||
               isWordCharacter(source, at: NSMaxRange(found)) {
                // 前后仍是字母：不算完整单词，跳过继续往后找
            } else {
                results.append(found)
            }
            let next = NSMaxRange(found)
            if next <= found.location { break }
            searchRange = NSRange(location: next, length: source.length - next)
        }
        return results
    }

    /// 全字匹配：按 UTF-16 单元判断相邻字符是否为字母；代理对的一半不算字母。
    private func isWordCharacter(_ source: NSString, at index: Int) -> Bool {
        guard index >= 0, index < source.length else { return false }
        let unit = UInt32(source.character(at: index))
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.letters.contains(scalar)
    }

    public func replaceAll(_ query: String, with replacement: String, options: FindOptions) -> Int {
        let matches = findAll(query, options: options).sorted { $0.location > $1.location }
        guard !matches.isEmpty else { return 0 }
        textView.textStorage?.beginEditing()
        for range in matches {
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
        }
        textView.textStorage?.endEditing()
        highlightNow()
        onTextChange?(text)
        return matches.count
    }

    /// 替换指定范围（走 NSTextView 的编辑流程以保留撤销栈）
    public func replace(range: NSRange, with replacement: String) {
        let length = (text as NSString).length
        guard range.location != NSNotFound, range.location <= length, NSMaxRange(range) <= length else { return }
        guard textView.shouldChangeText(in: range, replacementString: replacement) else { return }
        textView.textStorage?.replaceCharacters(in: range, with: replacement)
        textView.didChangeText()
        selectedRange = NSRange(location: range.location + (replacement as NSString).length, length: 0)
    }

    public func insertText(_ value: String) {
        let range = selectedRange
        textView.textStorage?.replaceCharacters(in: range, with: value)
        selectedRange = NSRange(location: range.location + value.utf16.count, length: 0)
    }

    /// 用户编辑（键盘输入 / 删除 / 粘贴 / 菜单替换）都会先走这里：
    /// 把「范围 + 替换文本」上报给宏录制器；整体灌入文本时 isReplacingText 为 true，不上报。
    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                         replacementString: String?) -> Bool {
        if let replacement = replacementString, !isReplacingText {
            onUserEdit?(affectedCharRange, replacement)
        }
        return true
    }

    public func textStorage(_ textStorage: NSTextStorage, willProcessEditing editMask: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
        guard !isHighlighting else { return }
        // 文本变了，之前那段可视区域着色的位置已失效，先清掉再重新着色
        clearTemporaryHighlight()
        scheduleHighlight()
    }

    public func textDidChange(_ notification: Notification) {
        // 整篇替换由 text /loadText 自己处理行首缓存，这里不重复算
        guard !isReplacingText else { return }
        scheduleLineStartsRebuild()
        // 大文件的高度是估算值，行数变了要跟着重算，否则末尾内容滚不到
        applyEstimatedDocumentSize()
        onTextChange?(text)
        ruler.needsDisplay = true
    }

    /// 维护每行起始偏移缓存，行号栏据此二分定位可见行，避免大文件滚动时从头遍历。
    private func rebuildLineStarts() {
        let ns = textView.string as NSString
        var starts = [0]
        var location = 0
        while location < ns.length {
            let range = ns.lineRange(for: NSRange(location: location, length: 0))
            let next = NSMaxRange(range)
            guard next > location else { break }
            if next < ns.length {
                starts.append(next)
            } else {
                // 文本以换行结尾时，末尾空行也算一行
                let last = ns.character(at: ns.length - 1)
                if last == 10 || last == 13 { starts.append(next) }
            }
            location = next
        }
        lineStarts = starts
        if lineColumns.count != starts.count { lineColumns = [] }
        ruler.lineStarts = starts
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        guard !isReplacingText else { return }
        let pos = lineAndColumn(at: selectedRange.location)
        onCursorChange?(pos.line, pos.column)
        // 当前行高亮跟随光标：文本区与行号栏都要重绘
        textView.needsDisplay = true
        ruler.needsDisplay = true
    }

    private func scheduleHighlight() {
        highlightWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.highlightNow()
        }
        highlightWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    private func highlightNow() {
        guard syntaxHighlightingEnabled else {
            clearTemporaryHighlight()
            return
        }
        // 大文件：只给可视区域上临时属性，绝不重设整篇文本属性（会触发全量重排）
        if avoidsFullLayout {
            refreshVisibleHighlight()
            return
        }
        guard let storage = textView.textStorage else { return }
        isHighlighting = true
        storage.delegate = nil
        SyntaxHighlighter.highlight(storage, language: language, theme: theme, font: font)
        storage.delegate = self
        isHighlighting = false
        ruler.needsDisplay = true
    }

    // MARK: - 大文件：可视区域着色

    /// 用 layout manager 的临时属性给当前可视区域着色：不进 textStorage、不进撤销栈，
    /// 也不会触发整篇重排。滚动/编辑后由 `visibleBoundsDidChange` 重新触发。
    private func refreshVisibleHighlight() {
        guard syntaxHighlightingEnabled,
              avoidsFullLayout,
              let layout = textView.layoutManager,
              let container = textView.textContainer else { return }

        let content = textView.string
        let ns = content as NSString
        let length = ns.length
        clearTemporaryHighlight()
        guard length > 0 else { return }

        // 可视范围上下各多排一屏，滚动时不至于先看到一片未着色的文字
        let visible = textView.visibleRect
        let origin = textView.textContainerOrigin
        let rect = NSRect(x: 0,
                          y: max(visible.minY - origin.y - visible.height, 0),
                          width: max(container.size.width, 1),
                          height: visible.height * 3)
        layout.ensureLayout(forBoundingRect: rect, in: container)
        let glyphRange = layout.glyphRange(forBoundingRect: rect, in: container)
        var charRange = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard charRange.length > 0 else { return }
        // 扩到整行，避免行内颜色被截断；超长行（压缩成一行的 JSON）不扩，防止一次着色几 MB
        if charRange.length <= 200_000 {
            charRange = ns.lineRange(for: charRange)
        }
        charRange = NSIntersectionRange(charRange, NSRange(location: 0, length: length))
        guard charRange.length > 0, charRange.length <= 400_000 else { return }

        tempHighlightRange = charRange
        SyntaxHighlighter.highlight(
            in: content,
            range: charRange,
            language: language,
            theme: theme
        ) { range, color in
            layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
        }
        ruler.needsDisplay = true
    }

    private func clearTemporaryHighlight() {
        guard let range = tempHighlightRange, let layout = textView.layoutManager else { return }
        tempHighlightRange = nil
        let length = (textView.string as NSString).length
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: length))
        guard clamped.length > 0 else { return }
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: clamped)
    }

    private func applyTheme() {
        scrollView.backgroundColor = theme.background
        textView.backgroundColor = theme.background
        // 关闭语法高亮时正文颜色走 textColor，也要跟随主题
        textView.textColor = theme.foreground
        textView.insertionPointColor = theme.foreground
        // 选区底色跟随主题（全选 / 拖选 / 双击选词共用）
        textView.selectedTextAttributes = [.backgroundColor: theme.selectionBackground]
        // 给 NSTextView 设字体会重刷整篇文本属性，超大文档下会卡死主线程：
        // 字体没变时直接跳过，文档过大时只影响后续输入（不重刷已有内容）
        if textView.font != font {
            if utf16Length <= 2_000_000 {
                textView.font = font
            } else {
                textView.typingAttributes[.font] = font
            }
        }
        // 缩进参考线：浅色主题用淡灰、深色主题用淡白；宽度按当前字体的空格宽度算（4 空格一级）
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        textView.indentUnitWidth = spaceWidth * 4
        let backgroundBrightness = theme.background.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1
        textView.indentGuideColor = backgroundBrightness < 0.5
            ? NSColor(calibratedWhite: 1.0, alpha: 0.16)
            : NSColor(calibratedWhite: 0.0, alpha: 0.20)
        ruler.gutterColor = theme.gutter
        ruler.numberColor = theme.gutterText
        ruler.separatorColor = backgroundBrightness < 0.5
            ? NSColor(calibratedWhite: 0.26, alpha: 1)
            : NSColor(calibratedWhite: 0.86, alpha: 1)
        ruler.activeGutterColor = theme.activeLineGutter
        textView.activeLineColor = theme.activeLine
        ruler.needsDisplay = true
        // 换主题后必须重新着色：小文件重刷 textStorage 的整篇属性，大文件重刷可视区域临时属性。
        // 否则正文会留着旧主题的前景/语法色（暗色切亮色后白底浅灰字几乎看不见）。
        if syntaxHighlightingEnabled {
            highlightNow()
        } else {
            clearTemporaryHighlight()
            if let storage = textView.textStorage, storage.length > 0 {
                let full = NSRange(location: 0, length: storage.length)
                isHighlighting = true
                storage.delegate = nil
                storage.removeAttribute(.foregroundColor, range: full)
                storage.delegate = self
                isHighlighting = false
            }
        }
    }
}

private final class LineNumberRuler: NSRulerView {
    private weak var textView: NSTextView?
    var bookmarks: Set<Int> = [] {
        didSet { needsDisplay = true }
    }
    /// 每行起始 UTF-16 偏移，由引擎在文本变化时更新
    var lineStarts: [Int] = [0] {
        didSet { needsDisplay = true }
    }
    var gutterColor: NSColor = .controlBackgroundColor {
        didSet { needsDisplay = true }
    }
    var numberColor: NSColor = .secondaryLabelColor {
        didSet { needsDisplay = true }
    }
    /// 当前光标行在行号栏的底色
    var activeGutterColor: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    private let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    var separatorColor: NSColor = NSColor(calibratedWhite: 0.87, alpha: 1) {
        didSet { needsDisplay = true }
    }

    init(scrollView: NSScrollView, bookmarks: Set<Int>) {
        self.bookmarks = bookmarks
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        self.clientView = scrollView.documentView
        self.textView = scrollView.documentView as? NSTextView
        self.ruleThickness = 48

        // 滚动时重绘，让行号跟随文本
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(visibleBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func visibleBoundsChanged() {
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView,
              let layout = textView.layoutManager,
              let container = textView.textContainer else { return }

        gutterColor.setFill()
        bounds.fill()
        separatorColor.setFill()
        NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: numberColor
        ]
        let string = textView.string as NSString
        let starts = lineStarts.isEmpty ? [0] : lineStarts
        let total = string.length
        let origin = textView.textContainerOrigin
        let metrics = layout.defaultLineHeight(for: textView.font ?? numberFont)

        // 由可见区域反查起始行，只绘制可见范围，避免大文件逐帧全量绘制
        let visible = textView.visibleRect
        let containerVisible = NSRect(
            x: visible.minX - origin.x,
            y: visible.minY - origin.y,
            width: visible.width,
            height: visible.height
        )
        // 只保证可见区域完成排版：整篇 ensureLayout 在几十 MB 的文档上会卡死主线程
        layout.ensureLayout(forBoundingRect: containerVisible, in: container)
        let glyphRange = layout.glyphRange(forBoundingRect: containerVisible, in: container)
        let charRange = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let anchor = min(charRange.location, max(total - 1, 0))
        var line = lineIndex(containing: anchor, in: starts)
        let caretLine = lineIndex(containing: min(textView.selectedRange().location, max(total - 1, 0)), in: starts)

        // 文档末尾的空行（文本以换行结尾）没有对应字符，用 extraLineFragment 定位；
        // 早期实现用 lineRange(for:) 反查，会退回上一行，导致最后两行行号重叠。
        var tailTop: CGFloat?
        if let last = starts.last, last >= total {
            let extra = layout.extraLineFragmentRect
            if extra.height > 0 {
                tailTop = extra.minY
            } else if total > 0 {
                let lastGlyph = layout.glyphIndexForCharacter(at: total - 1)
                tailTop = layout.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil).maxY
            } else {
                tailTop = 0
            }
        }

        while line < starts.count {
            let location = min(starts[line], total)
            var fragmentTop: CGFloat
            var lineHeight: CGFloat

            if location >= total, let top = tailTop {
                fragmentTop = top
                lineHeight = metrics
            } else {
                // 取该行第一个字符所在的行片段，折行内容也能对齐到行首
                let glyph = layout.glyphIndexForCharacter(at: location)
                let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                fragmentTop = fragment.minY
                lineHeight = max(fragment.height, metrics)
            }

            let point = textView.convert(NSPoint(x: 0, y: fragmentTop + origin.y), to: self)
            if point.y > bounds.maxY + 20 { break }
            if point.y + lineHeight >= -20 {
                if line == caretLine {
                    activeGutterColor.setFill()
                    NSRect(x: 0, y: point.y, width: bounds.width, height: lineHeight).fill()
                }
                let label = "\(line + 1)" as NSString
                let size = label.size(withAttributes: attributes)
                label.draw(
                    at: NSPoint(
                        x: bounds.width - size.width - 10,
                        y: point.y + (lineHeight - size.height) / 2
                    ),
                    withAttributes: attributes
                )

                if bookmarks.contains(line + 1) {
                    NSColor.systemOrange.setFill()
                    NSBezierPath(
                        ovalIn: NSRect(x: 8, y: point.y + (lineHeight - 6) / 2, width: 6, height: 6)
                    ).fill()
                }
            }
            if location >= total { break }
            line += 1
        }
    }

    private func lineIndex(containing location: Int, in starts: [Int]) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low
    }
}
