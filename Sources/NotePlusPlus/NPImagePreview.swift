import AppKit
import NotePlusCore

// MARK: - 图片数据

/// 只读图片标签的数据：原图、像素尺寸、文件大小与格式名。
struct NPImageDocument {
    let url: URL
    let image: NSImage
    let pixelSize: NSSize
    let byteSize: Int
    let format: String

    /// 「1920 × 1080」
    var dimensionText: String {
        "\(Int(pixelSize.width.rounded())) × \(Int(pixelSize.height.rounded()))"
    }

    /// 「1.2 MB」
    var byteText: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(byteSize))
    }
}

enum NPImageLoader {
    /// 读取图片；无法解码时返回 nil（调用方提示「无法打开」）。
    static func load(url: URL) -> NPImageDocument? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = NSImage(contentsOf: url) else { return nil }

        var pixelSize = NSSize.zero
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
           let height = properties[kCGImagePropertyPixelHeight] as? NSNumber {
            pixelSize = NSSize(width: width.doubleValue, height: height.doubleValue)
        }
        if pixelSize.width < 1 || pixelSize.height < 1 {
            // 少数格式读不到像素属性时退回图片自身的尺寸
            pixelSize = image.size
        }
        guard pixelSize.width >= 1, pixelSize.height >= 1 else { return nil }

        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attributes?[.size] as? NSNumber)?.intValue ?? 0

        return NPImageDocument(
            url: url,
            image: image,
            pixelSize: pixelSize,
            byteSize: bytes,
            format: formatName(for: url)
        )
    }

    private static func formatName(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "png": return "PNG"
        case "jpg", "jpeg": return "JPEG"
        case "gif": return "GIF"
        case "webp": return "WebP"
        case "bmp": return "BMP"
        case "ico": return "ICO"
        case "avif": return "AVIF"
        default: return url.pathExtension.uppercased()
        }
    }
}

// MARK: - 只读图片预览

/// 图片预览：适应窗口 / 原始大小切换，Ctrl+滚轮（或捏合）缩放，双击在两种模式间切换。
/// 缩放通过 NSScrollView 的 magnification 实现，放大后可正常滚动查看。
final class NPImageView: NSView {
    enum ZoomMode {
        case fit
        case actual
        /// Ctrl+滚轮自由缩放
        case custom
    }

    private let document: NPImageDocument
    private let scroll = NPImageScrollView()
    private let canvas: NPImageCanvas
    private let hud = NSView()
    private let zoomOutButton = NSButton(title: "−", target: nil, action: nil)
    private let zoomInButton = NSButton(title: "+", target: nil, action: nil)
    private let fitButton = NSButton(title: "适应窗口", target: nil, action: nil)
    private let actualButton = NSButton(title: "原始大小", target: nil, action: nil)
    private let percentLabel = NSTextField(labelWithString: "100%")

    private(set) var mode: ZoomMode = .fit
    /// 缩放比例或模式变化时回调（标签用它刷新状态栏）
    var onChange: (() -> Void)?

    private let minZoom: CGFloat = 0.05
    private let maxZoom: CGFloat = 16

    init(document: NPImageDocument) {
        self.document = document
        self.canvas = NPImageCanvas(image: document.image, pixelSize: document.pixelSize)
        super.init(frame: .zero)
        buildUI()
        applyTheme()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: NPTheme.didChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    // MARK: - 状态

    /// 「适应窗口 45%」/「原始大小 100%」
    var statusText: String {
        switch mode {
        case .fit: return "适应窗口 \(zoomPercent)%"
        case .actual: return "原始大小 \(zoomPercent)%"
        case .custom: return "缩放 \(zoomPercent)%"
        }
    }

    var zoomPercent: Int {
        Int((scroll.magnification * 100).rounded())
    }

    // MARK: - 构建

    private func buildUI() {
        wantsLayer = true

        scroll.translatesAutoresizingMaskIntoConstraints = true
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.allowsMagnification = true
        scroll.minMagnification = minZoom
        scroll.maxMagnification = maxZoom
        scroll.onControlScroll = { [weak self] delta in
            self?.zoom(bySteps: delta)
        }
        let clip = NPCenteredClipView()
        clip.drawsBackground = false
        scroll.contentView = clip
        scroll.documentView = canvas
        addSubview(scroll)

        hud.wantsLayer = true
        hud.layer?.cornerRadius = 8
        hud.layer?.borderWidth = 1
        addSubview(hud)

        // 底部居中工具条：− 比例 + 适应窗口 原始大小
        for button in [zoomOutButton, zoomInButton, fitButton, actualButton] {
            button.isBordered = false
            button.target = self
            button.font = NPUI.font(12, .medium)
            hud.addSubview(button)
        }
        zoomOutButton.action = #selector(zoomOut)
        zoomInButton.action = #selector(zoomIn)
        fitButton.action = #selector(fitFromButton)
        actualButton.action = #selector(actualFromButton)

        percentLabel.font = NPUI.font(12, .medium)
        percentLabel.alignment = .center
        percentLabel.isEditable = false
        percentLabel.isSelectable = false
        percentLabel.isBordered = false
        percentLabel.drawsBackground = false
        hud.addSubview(percentLabel)

        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(handleDoubleClick))
        doubleClick.numberOfClicksRequired = 2
        scroll.addGestureRecognizer(doubleClick)
    }

    // MARK: - 布局

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let hudWidth: CGFloat = 8 + 24 + 4 + 48 + 4 + 24 + 12 + 72 + 4 + 72 + 8
        let hudHeight: CGFloat = 34
        hud.frame = NSRect(
            x: max((bounds.width - hudWidth) / 2, 0),
            y: 20,
            width: min(hudWidth, bounds.width),
            height: hudHeight
        )
        let y: CGFloat = (hudHeight - 22) / 2
        zoomOutButton.frame = NSRect(x: 8, y: y, width: 24, height: 22)
        percentLabel.frame = NSRect(x: 36, y: (hudHeight - 16) / 2, width: 48, height: 16)
        zoomInButton.frame = NSRect(x: 88, y: y, width: 24, height: 22)
        fitButton.frame = NSRect(x: 124, y: y, width: 72, height: 22)
        actualButton.frame = NSRect(x: 200, y: y, width: 72, height: 22)

        if mode == .fit {
            applyFitZoom()
            updatePercentLabel()
            // 尺寸变化后适应窗口的百分比会变，需要同步状态栏
            onChange?()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.applyMode(self.mode, notify: false)
        }
    }

    // MARK: - 缩放

    /// 适应窗口
    func fitToWindow() {
        applyMode(.fit, notify: true)
    }

    /// 原始大小（100%）
    func actualSize() {
        applyMode(.actual, notify: true)
    }

    private func applyMode(_ newMode: ZoomMode, notify: Bool) {
        mode = newMode
        switch newMode {
        case .fit:
            applyFitZoom()
        case .actual:
            applyZoom(1)
        case .custom:
            break
        }
        updateModeButtons()
        updatePercentLabel()
        if notify { onChange?() }
    }

    private func applyFitZoom() {
        // 先让滚动视图完成排布，拿到的可视区域才是最终尺寸
        scroll.tile()
        let viewport = scroll.contentSize
        guard viewport.width > 1, viewport.height > 1 else { return }
        // 小图不放大，保持「适应窗口」不超过 100%
        let scale = min(viewport.width / document.pixelSize.width,
                        viewport.height / document.pixelSize.height,
                        1)
        applyZoom(scale)
    }

    /// Ctrl+滚轮：按滚动量做指数缩放
    private func zoom(bySteps delta: CGFloat) {
        guard delta != 0 else { return }
        let factor = pow(1.02, min(max(delta, -80), 80))
        mode = .custom
        updateModeButtons()
        applyZoom(scroll.magnification * factor)
        updatePercentLabel()
        onChange?()
    }

    private func applyZoom(_ rawScale: CGFloat) {
        let scale = min(max(rawScale, minZoom), maxZoom)
        scroll.magnification = scale
    }

    /// 工具条缩放：每次点击按 1.25 倍步进，切到自定义模式
    private func zoomByButton(factor: CGFloat) {
        mode = .custom
        updateModeButtons()
        applyZoom(scroll.magnification * factor)
        updatePercentLabel()
        onChange?()
    }

    private func updatePercentLabel() {
        percentLabel.stringValue = "\(zoomPercent)%"
    }

    /// 当前模式对应的按钮用强调色高亮
    private func updateModeButtons() {
        let palette = NPTheme.palette
        fitButton.contentTintColor = mode == .fit ? palette.tabSelectedAccent : palette.fieldText
        actualButton.contentTintColor = mode == .actual ? palette.tabSelectedAccent : palette.fieldText
        zoomOutButton.contentTintColor = palette.fieldText
        zoomInButton.contentTintColor = palette.fieldText
    }

    @objc private func zoomOut() { zoomByButton(factor: 1 / 1.25) }
    @objc private func zoomIn() { zoomByButton(factor: 1.25) }
    @objc private func fitFromButton() { fitToWindow() }
    @objc private func actualFromButton() { actualSize() }

    @objc private func handleDoubleClick() {
        applyMode(mode == .actual ? .fit : .actual, notify: true)
    }

    // MARK: - 主题

    @objc private func themeChanged() { applyTheme() }

    func applyTheme() {
        let palette = NPTheme.palette
        layer?.backgroundColor = palette.cardBackground.cgColor
        scroll.backgroundColor = palette.cardBackground
        canvas.background = palette.cardBackground
        canvas.needsDisplay = true
        hud.layer?.backgroundColor = palette.fieldBackground.cgColor
        hud.layer?.borderColor = palette.fieldStroke.cgColor
        percentLabel.textColor = palette.mutedText
        updateModeButtons()
        updatePercentLabel()
    }
}

// MARK: - 子视图

/// Ctrl+滚轮缩放的滚动容器；其余滚动手势照常交给 NSScrollView。
private final class NPImageScrollView: NSScrollView {
    var onControlScroll: ((CGFloat) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
        if event.modifierFlags.contains(.control), delta != 0 {
            onControlScroll?(delta)
            return
        }
        super.scrollWheel(with: event)
    }
}

/// 图片比可视区域小时把内容居中（NSScrollView 默认贴左下角）。
private final class NPCenteredClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView else { return rect }
        if document.frame.width < rect.width {
            rect.origin.x = (document.frame.width - rect.width) / 2
        }
        if document.frame.height < rect.height {
            rect.origin.y = (document.frame.height - rect.height) / 2
        }
        return rect
    }
}

/// 按图片原始像素尺寸绘制；缩放由外层 NSScrollView 的 magnification 完成。
private final class NPImageCanvas: NSView {
    private let image: NSImage
    private let pixelSize: NSSize
    var background: NSColor = .clear

    init(image: NSImage, pixelSize: NSSize) {
        self.image = image
        self.pixelSize = pixelSize
        super.init(frame: NSRect(origin: .zero, size: pixelSize))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        image.draw(in: NSRect(origin: .zero, size: pixelSize),
                   from: .zero,
                   operation: .sourceOver,
                   fraction: 1)
    }
}
