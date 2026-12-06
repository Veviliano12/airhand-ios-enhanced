import Observation
import UIKit

/// 软键盘的输入框（直通模式，看不见）：输入法组字时等它组完再发；删除键在框是空的时候也收得到；
/// 粘滞修饰键激活时自动临时切换英文键盘，避免中文输入法拦截 ⌘+C / Ctrl+C 等组合键。
final class KeyField: UITextField, UITextFieldDelegate {
    var onText: (String) -> Void = { _ in }
    var onBackspace: () -> Void = {}
    var onEnter: () -> Void = {}
    var onComposing: (String) -> Void = { _ in }
    var onPresses: (Set<UIPress>, Bool) -> Bool = { _, _ in false }
    private var isFlushing = false

    /// 粘滞修饰键（Ctrl/Alt/⌘）激活时切到英文键盘，防止拼音输入法劫持快捷键
    var asciiOverride = false {
        didSet {
            guard asciiOverride != oldValue else { return }
            keyboardType = asciiOverride ? .asciiCapable : .default
            if isFirstResponder { reloadInputViews() }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        autocorrectionType = .no
        autocapitalizationType = .none
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        keyboardType = .default
        returnKeyType = .default
        keyboardAppearance = .dark
        textColor = .clear
        tintColor = .clear
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        delegate = self
        addTarget(self, action: #selector(changed), for: .editingChanged)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func changed() {
        if isFlushing { return }
        if markedTextRange != nil {
            onComposing(text ?? "")
            return
        }
        onComposing("")
        if let t = text, !t.isEmpty {
            isFlushing = true
            text = ""
            isFlushing = false
            onText(t)
        }
    }

    override func deleteBackward() {
        if (text ?? "").isEmpty { onBackspace() } else { super.deleteBackward() }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if markedTextRange == nil { onEnter() }
        return false
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !onPresses(presses, true) { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !onPresses(presses, false) { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !onPresses(presses, false) { super.pressesCancelled(presses, with: event) }
    }
}

/// 软键盘停靠栏与双模式输入的状态：
/// - 支持「缓冲输入条」（中文/语音/长文本零丢失可见输入）与「直通键盘」无缝切换
/// - 修饰键粘滞：点一次单次生效、再点锁定、再点取消；激活时自动通知键盘切英文
@Observable
final class KeyboardState {
    enum Sticky { case off, once, locked }
    static let mods = ["ControlLeft", "AltLeft", "ShiftLeft", "MetaLeft"]
    var mods: [String: Sticky] = [:]
    var composing = ""
    var composeMode: Bool = UserDefaults.standard.object(forKey: "kb.composeMode.v2") as? Bool ?? false
    var composeText = ""
    var autoEnter: Bool = UserDefaults.standard.object(forKey: "kb.autoEnter") as? Bool ?? false
    var expandedKeys = false
    var safeLeft: CGFloat = 0
    var safeRight: CGFloat = 0
    @ObservationIgnored var send: ([JSON]) -> Void = { _ in }
    @ObservationIgnored var onModifiersChanged: (() -> Void)?

    func state(_ m: String) -> Sticky { mods[m] ?? .off }

    /// 是否有非 Shift 的修饰键处于激活态（Ctrl / Alt / ⌘）
    var hasNonShiftModifier: Bool {
        ["ControlLeft", "AltLeft", "MetaLeft"].contains { state($0) != .off }
    }

    func activeModifierLabels(os: OsKind) -> [String] {
        Self.mods.compactMap { m in
            switch state(m) {
            case .off: return nil
            case .once: return KeyMap.label(m, os: os)
            case .locked: return KeyMap.label(m, os: os) + "🔒"
            }
        }
    }

    func setComposeMode(_ on: Bool) {
        composeMode = on
        UserDefaults.standard.set(on, forKey: "kb.composeMode.v2")
    }

    func setAutoEnter(_ on: Bool) {
        autoEnter = on
        UserDefaults.standard.set(on, forKey: "kb.autoEnter")
    }

    func toggle(_ m: String) {
        switch state(m) {
        case .off: mods[m] = .once
        case .once: mods[m] = .locked
        case .locked: mods[m] = .off
        }
        onModifiersChanged?()
    }

    func clearModifiers() {
        guard !mods.isEmpty else { return }
        mods.removeAll()
        onModifiersChanged?()
    }

    private var active: [String] { Self.mods.filter { state($0) != .off } }

    private func consumeOnce() {
        var changed = false
        for m in Self.mods where state(m) == .once {
            mods[m] = .off
            changed = true
        }
        if changed { onModifiersChanged?() }
    }

    /// 按一个键（带上按着的修饰键）
    func press(_ code: String, shift: Bool = false) {
        var chord = active
        if shift && !chord.contains("ShiftLeft") { chord.append("ShiftLeft") }
        send(Input.chord(chord + [code]))
        consumeOnce()
    }

    func chord(_ codes: [String]) { send(Input.chord(codes)) }

    /// 软键盘打的字：没有修饰键时按文字发（输入法打的中文也行），有修饰键时按键发（Ctrl + C 这样的）
    func text(_ s: String) {
        let mods = active
        if mods.isEmpty || mods == ["ShiftLeft"] && s.count > 1 {
            send([Input.text(s)])
            consumeOnce()
            return
        }
        for ch in s {
            if let (code, shift) = KeyMap.forChar(ch) { press(code, shift: shift) } else { send([Input.text(String(ch))]) }
        }
    }
}
