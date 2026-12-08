import AppKit
import CScintillaBridge
import NotePlusCore

/// Scintilla 引擎接入点。当前构建中桥接层为 stub，外壳层会自动使用
/// NativeTextEditorEngine；拿到 Scintilla/Lexilla 源码并启用桥接后，
/// 将 MainWindowController 中的 engine 类型切换为本类即可，UI 无需改动。
final class ScintillaEngine: EditorEngine {
    var view: NSView { placeholder }

    var text: String {
        get { "" }
        set { _ = newValue }
    }

    var theme: EditorTheme {
        didSet { apply() }
    }

    var font: NSFont {
        didSet { apply() }
    }

    var language: Language {
        didSet { apply() }
    }

    var selectedRange = NSRange(location: 0, length: 0)
    var onTextChange: ((String) -> Void)?
    var onCursorChange: ((Int, Int) -> Void)?

    private let placeholder = NSTextField(labelWithString: "Scintilla 桥接尚未启用")

    init(theme: EditorTheme, font: NSFont, language: Language) {
        self.theme = theme
        self.font = font
        self.language = language
        placeholder.alignment = .center
    }

    static var isAvailable: Bool {
        String(cString: NPBridgeStatus()) == "ready"
    }

    func lineAndColumn(at location: Int) -> (line: Int, column: Int) {
        NotePlusCore.lineAndColumn(in: text, at: location)
    }

    func visibleLineRange() -> (first: Int, last: Int) { (1, 1) }

    func scrollToLine(_ line: Int) {}
    func scrollToRange(_ range: NSRange) {}
    func findAll(_ query: String, options: FindOptions) -> [NSRange] { [] }
    @discardableResult
    func replaceAll(_ query: String, with replacement: String, options: FindOptions) -> Int { 0 }
    func insertText(_ text: String) {}
    func focus() {}

    private func apply() {
        // 通用消息入口：后续直接映射 SCI_SETCODEPAGE / SCI_SETLEXER 等。
        NPBridgeSendCommand(0, 0, 0, 0)
    }
}
