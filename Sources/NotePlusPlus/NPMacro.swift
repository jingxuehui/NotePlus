import AppKit
import NotePlusCore

/// 宏录制 / 回放。
/// 录制时收集编辑器上报的每一次文本替换；回放时把这些替换整体平移到当前光标位置重放，
/// 因此「录一遍、连着回放」等价于把这段编辑重复到光标处。
final class NPMacroController {
    private(set) var isRecording = false
    /// 录制已暂停：仍处于录制状态，但暂停期间的操作不记录
    private(set) var isPaused = false
    private(set) var isPlaying = false
    /// 已录制的步数（录制过程中实时变化，供菜单/工具栏显示）
    private(set) var recordedStepCount = 0

    private var steps: [MacroEdit] = []
    private var origin = 0
    /// 录制期间正在编辑的标签；切到别的标签时自动停止，避免不同文档的偏移混在一起
    private weak var recordingTab: EditorTabViewController?

    /// 状态变化（菜单 / 工具栏需要刷新）
    var onChange: (() -> Void)?
    /// 给用户看的简短提示（由主窗口弹 toast）
    var onMessage: ((String) -> Void)?

    var hasMacro: Bool {
        MacroStore.shared.lastMacro.map { !$0.steps.isEmpty } ?? false
    }

    var macroDescription: String {
        guard let macro = MacroStore.shared.lastMacro, !macro.steps.isEmpty else { return "未录制" }
        return macro.summary
    }

    // MARK: - 录制

    func startRecording(in tab: EditorTabViewController) {
        guard !tab.isImageTab else { return }
        if isRecording { stopRecording() }
        isRecording = true
        isPaused = false
        isPlaying = false
        steps.removeAll()
        recordedStepCount = 0
        origin = tab.engine.selectedRange.location
        recordingTab = tab
        onMessage?("开始录制宏，编辑操作会被记录")
        onChange?()
    }

    /// 暂停 / 继续录制（暂停期间不记录操作，但仍然算在这一次录制里）
    func togglePause() {
        guard isRecording else { return }
        isPaused.toggle()
        onMessage?(isPaused ? "宏录制已暂停" : "继续录制宏")
        onChange?()
    }

    @discardableResult
    func stopRecording() -> RecordedMacro? {
        guard isRecording else { return nil }
        isRecording = false
        isPaused = false
        recordingTab = nil
        defer { onChange?() }
        guard !steps.isEmpty else {
            onMessage?("没有录制到编辑操作")
            return nil
        }
        let macro = RecordedMacro(steps: steps, origin: origin)
        MacroStore.shared.save(macro)
        onMessage?("已保存宏（\(macro.steps.count) 步）：\(macro.summary)")
        return macro
    }

    /// 录制过程中切换了标签就自动收尾，避免坐标错乱
    func stopIfRecordingSwitched(to tab: EditorTabViewController) {
        guard isRecording, let recordingTab, recordingTab !== tab else { return }
        stopRecording()
        onMessage?("切换标签，宏录制已停止")
    }

    func record(range: NSRange, replacement: String, from tab: EditorTabViewController) {
        guard isRecording, !isPaused, !isPlaying, recordingTab === tab else { return }
        steps.append(MacroEdit(location: range.location, length: range.length, replacement: replacement))
        recordedStepCount = steps.count
        onChange?()
    }

    // MARK: - 回放

    /// 在当前标签的光标处回放；返回实际执行的步数
    @discardableResult
    func play(in tab: EditorTabViewController) -> Int {
        guard !tab.isImageTab, !isPlaying, !isRecording else { return 0 }
        guard let macro = MacroStore.shared.lastMacro, !macro.steps.isEmpty else {
            onMessage?("还没有录制的宏，先录制一段")
            return 0
        }
        let delta = tab.engine.selectedRange.location - macro.origin
        isPlaying = true
        defer { isPlaying = false }
        var applied = 0
        for step in macro.steps {
            let length = (tab.engine.text as NSString).length
            let location = step.location + delta
            guard location >= 0, step.length >= 0,
                  location <= length, location + step.length <= length else { break }
            tab.engine.replace(range: NSRange(location: location, length: step.length),
                               with: step.replacement)
            applied += 1
        }
        onMessage?(applied == 0 ? "当前光标位置无法回放该宏" : "已回放 \(applied) 步")
        return applied
    }

    func clearMacro() {
        MacroStore.shared.clear()
        onMessage?("已清除保存的宏")
        onChange?()
    }
}
