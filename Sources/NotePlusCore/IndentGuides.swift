import AppKit

/// 支持缩进参考线的文本视图：按每行前导空白在各级缩进列上画浅色竖线。
final class NPEditorTextView: NSTextView {
    /// 是否显示缩进参考线
    var showsIndentGuides = false {
        didSet {
            guard showsIndentGuides != oldValue else { return }
            needsDisplay = true
        }
    }

    /// 一级缩进（4 个空格）对应的宽度，随字号更新
    var indentUnitWidth: CGFloat = 0

    var indentGuideColor: NSColor = NSColor(calibratedWhite: 0.5, alpha: 0.16) {
        didSet { needsDisplay = true }
    }

    /// 当前光标行底色（nil 表示不高亮）
    var activeLineColor: NSColor? {
        didSet { needsDisplay = true }
    }

    // MARK: - 右键菜单

    /// 右键菜单提供者：返回 nil 时退回系统默认处理
    var contextMenuProvider: (() -> NSMenu?)?

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = contextMenuProvider?() else {
            super.rightMouseDown(with: event)
            return
        }
        // 右键点在选区外时把插入点移到点击处（与主流编辑器一致），点在选区内则保留选区
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        if index != NSNotFound, !NSLocationInRange(index, selectedRange()) {
            setSelectedRange(NSRange(location: index, length: 0))
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    /// 每级缩进的列数
    private static let indentSize = 4

    /// 大文件模式：抑制自带手势识别器。
    ///
    /// NSTextView 每次收到 mouseDown 都会让手势识别器先过一遍，其中
    /// `NSTextSelectionManager._textAtPointIsSelected` 会枚举视觉行并触发
    /// `_NSFastFillAllLayoutHolesForGlyphRange`，把非连续排版留下的空洞全部填满——
    /// 对几十 MB 的文档等于整篇重排，双击直接转圈。
    /// 这些识别器在视图进窗口、文本变化时才陆续补建，所以除了清点现有识别器，
    /// 还要拦住 `addGestureRecognizer`。单击/双击/拖选仍由 mouseDown 自己处理。
    var suppressesSelectionGestures = false {
        didSet { if suppressesSelectionGestures { applyGestureSuppression() } }
    }

    override func addGestureRecognizer(_ gestureRecognizer: NSGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        if suppressesSelectionGestures {
            gestureRecognizer.isEnabled = false
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyGestureSuppression()
        // 追加注册文件类型（registerForDraggedTypes 会整体替换，需合并保留文本/图片等默认类型）
        let types = Set(registeredDraggedTypes).union([.fileURL])
        registerForDraggedTypes(Array(types))
    }

    // MARK: - 从 Finder 拖入文件

    /// NSTextView 自带拖放处理，会把「拖到编辑器上」的文件事件拦在自己这里，
    /// 导致窗口根视图的拖放逻辑收不到；这里注册文件类型并转发给外部打开。
    var onFileDrop: (([URL]) -> Bool)?
    /// 拖入 / 拖离编辑器时通知外部刷新高亮框（true 进入 / false 离开）
    var onFileDragHover: ((Bool) -> Void)?

    private func fileURLs(in sender: NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard
            .readObjects(forClasses: [NSURL.self],
                         options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = fileURLs(in: sender)
        if !urls.isEmpty, onFileDrop != nil {
            onFileDragHover?(true)
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = fileURLs(in: sender)
        if !urls.isEmpty, onFileDrop != nil { return .copy }
        return super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onFileDragHover?(false)
        super.draggingExited(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(in: sender)
        if !urls.isEmpty, let onFileDrop {
            onFileDragHover?(false)
            return onFileDrop(urls.filter { !$0.hasDirectoryPath })
        }
        return super.performDragOperation(sender)
    }

    private func applyGestureSuppression() {
        guard suppressesSelectionGestures else { return }
        for recognizer in gestureRecognizers where recognizer.isEnabled {
            recognizer.isEnabled = false
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawActiveLineBackground()
        drawIndentGuides()
    }

    /// 光标所在行铺满整行宽的底色
    private func drawActiveLineBackground() {
        guard let color = activeLineColor, let layoutManager else { return }
        let origin = textContainerOrigin
        let length = (string as NSString).length
        let caret = min(selectedRange().location, length)

        var rowRect: NSRect
        if length == 0 {
            rowRect = .zero
        } else if caret == length {
            // 光标在文档末尾：只有文本以换行结尾时 extraLineFragmentRect 才有效
            //（此时光标在末尾的空行上）；文本不以换行结尾时它高度为 0，
            // 直接取最后一个字符所在的行片段，否则会退回 y=0 把第一行高亮
            let extra = layoutManager.extraLineFragmentRect
            if extra.height > 0 {
                rowRect = extra
            } else {
                let glyph = layoutManager.glyphIndexForCharacter(at: length - 1)
                rowRect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            }
        } else {
            let glyph = layoutManager.glyphIndexForCharacter(at: caret)
            rowRect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }

        let fillRect = NSRect(x: 0,
                              y: rowRect.minY + origin.y,
                              width: bounds.width,
                              height: rowRect.height)
        guard fillRect.height > 0 else { return }
        color.setFill()
        fillRect.fill()
    }

    private func drawIndentGuides() {
        guard showsIndentGuides, indentUnitWidth > 0,
              let layoutManager, let textContainer else { return }

        let origin = textContainerOrigin
        // visibleRect 是视图坐标，换算成文本容器坐标后再取可见字符范围
        let containerRect = visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: containerRect, in: textContainer)
        guard glyphRange.length > 0 else { return }
        let content = string as NSString
        let path = NSBezierPath()
        path.lineWidth = 1

        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, lineGlyphRange, _ in
            let charRange = layoutManager.characterRange(forGlyphRange: lineGlyphRange, actualGlyphRange: nil)
            guard charRange.length > 0, NSMaxRange(charRange) <= content.length else { return }
            let lineText = content.substring(with: charRange)
            let columns = Self.indentColumns(of: lineText)
            let levels = columns / Self.indentSize
            guard levels > 0 else { return }

            let y0 = usedRect.minY + origin.y
            let y1 = y0 + usedRect.height
            for level in 1...levels {
                let x = origin.x + CGFloat(level) * self.indentUnitWidth - 0.5
                path.move(to: NSPoint(x: x, y: y0))
                path.line(to: NSPoint(x: x, y: y1))
            }
        }

        guard !path.isEmpty else { return }
        indentGuideColor.setStroke()
        path.stroke()
    }

    /// 前缀空白折算的列数（tab 对齐到下一个缩进列）
    static func indentColumns(of line: String) -> Int {
        var columns = 0
        for character in line {
            if character == " " {
                columns += 1
            } else if character == "\t" {
                columns += indentSize - (columns % indentSize)
            } else {
                break
            }
        }
        return columns
    }
}
