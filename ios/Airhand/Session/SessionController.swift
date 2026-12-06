import AVFoundation
import GameController
import Observation
import SwiftUI
import UIKit

/// 画面：AVSampleBufferDisplayLayer，大小就是画面显示的区域（放大、移动时改它的 frame）
final class VideoView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        displayLayer.videoGravity = .resize
        isUserInteractionEnabled = false
        backgroundColor = .black
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// 接收触摸的画布：把手指交给控制器
final class SessionCanvas: UIView {
    weak var controller: SessionController?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .black
    }

    required init?(coder: NSCoder) { fatalError() }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { controller?.touches(t, e, .began) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { controller?.touches(t, e, .moved) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { controller?.touches(t, e, .ended) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { controller?.touches(t, e, .cancelled) }
}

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

/// 远程画面：画面、手势、键盘、鼠标、游戏按键，菜单和提示叠在上面
final class SessionController: UIViewController, Gestures.Out, UIPointerInteractionDelegate, UIGestureRecognizerDelegate,
    UIAdaptivePresentationControllerDelegate {
    let app: AppModel
    let session: RemoteSession
    private let canvas = SessionCanvas()
    private let video = VideoView()
    private let cursorHostView = UIView()
    private let cursorLayer = CALayer()
    private let gestures = Gestures(slop: 8)
    private let keyField = KeyField()
    private let keyboard = KeyboardState()
    private let game = GameLayerView()
    private let menuButton = FloatingMenuButton()
    private var menuContainer: UIView?
    private var menuBackdrop: UIView?
    private var menuDrawer: UIView?
    private var menuHost: UIHostingController<SessionMenu>?
    private var menuPan: UIPanGestureRecognizer?
    private var menuNavDepth = 0
    private var overlayHost: UIHostingController<SessionOverlay>!
    private var bannerHost: UIHostingController<SessionBanner>!
    private var displayBarContainer = PassthroughContainerView()
    private var displayBarHost: UIHostingController<DisplayQuickBar>!
    private var displayHudHost: UIHostingController<DisplaySwitchHUD>!
    private var displayHudWork: DispatchWorkItem?
    private var navHost: UIHostingController<NavKeysBar>?
    private var keyboardDockHost: UIHostingController<KeyBar>!
    private weak var composeField: ComposeUITextField?
    private var keyboardRequested = false
    private var pendingComposeFocus = false

    private var zoom: CGFloat = 1
    private var offset: CGPoint = .zero
    /// 键盘弹起时仅当输入框被遮挡才产生的向上微移量，收起键盘时平滑归位（画面绝不缩小）
    private var keyboardShiftY: CGFloat = 0
    private var keyboardHeight: CGFloat = 0
    /// 远端光标是否为 I-Beam 文本输入光标，以及最近左键点击是否激活了文本输入框
    private var cursorIsTextInput = false
    private var textInputActivated = false
    private var pendingAutoKeyboardUntil: Double = 0
    private var lastAnalyzedCursorId: ObjectIdentifier?
    private var lastCursorMoveTime: Double = 0
    private var dismissKeyboardWork: DispatchWorkItem?
    /// 多屏桌面滑动切换状态与各屏最新快照缓存（类 macOS Spaces 1:1 跟手过渡）
    private var displaySnapshots: [Int: UIImage] = [:]
    private var swipeActive = false
    private var swipeBackdropView: UIView?
    private var swipePreviewContainer: UIView?
    private var swipePreviewStep = 0
    private var swipePreviewTarget: DisplayInfo?
    private var swipeOutgoingView: UIView?
    private var swipeHandoffView: UIView?
    private var swipeHandoffTimer: DispatchWorkItem?
    private var swipeAnimator: UIViewPropertyAnimator?
    private var swipeTargetIndex: Int?
    private var swipeSlideDone = false
    private var swipeFrameArrived = false
    private var touchIds: [ObjectIdentifier: Int] = [:]
    private var nextTouchId = 0
    private var activeTouches: [ObjectIdentifier: UITouch] = [:]
    private var deltaRemainder = CGPoint.zero
    private var pressed: Set<String> = []
    private var escDownAt: Double?
    private var hoverPoint: CGPoint?
    private var lockSuspended = false
    private var mice: [GCMouse] = []
    private var mouseButtonDown: String?
    private var orientationPortrait: Bool?
    private var manualOrientation = false
    private var shownFrames = false
    let ui = SessionUIState()

    init(app: AppModel, session: RemoteSession) {
        self.app = app
        self.session = session
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var canBecomeFirstResponder: Bool { true }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        guard UIDevice.current.userInterfaceIdiom == .phone, let p = orientationPortrait else { return .all }
        return p ? .portrait : .landscape
    }

    /// 被控端的光标隐藏了（游戏里转视角）或者锁定了鼠标：发相对移动
    private var relative: Bool {
        guard !session.os.isPhone else { return false }
        if session.mouseLock { return true }
        return !session.cursor.visible && !session.cursor.inFrame && !lockSuspended
    }

    override var prefersPointerLocked: Bool { relative && !mice.isEmpty }

    // ───────────────────────────── 视图 ─────────────────────────────

    override func loadView() {
        canvas.controller = self
        view = canvas
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(video)
        cursorHostView.isUserInteractionEnabled = false
        cursorHostView.backgroundColor = .clear
        view.addSubview(cursorHostView)
        cursorLayer.zPosition = 0
        cursorLayer.isHidden = true
        cursorLayer.magnificationFilter = .nearest
        cursorHostView.layer.addSublayer(cursorLayer)

        game.os = session.os
        game.output.send = { [weak self] e in self?.session.input(e) }
        game.output.look = { [weak self] dx, dy in self?.look(dx, dy) }
        view.addSubview(game)

        keyField.frame = CGRect(x: -100, y: -100, width: 10, height: 10)
        keyboard.send = { [weak self] e in self?.session.input(e) }
        keyboard.onModifiersChanged = { [weak self] in self?.handleModifiersChanged() }
        keyField.onText = { [weak self] t in self?.keyboard.text(t) }
        keyField.onBackspace = { [weak self] in self?.keyboard.press("Backspace") }
        keyField.onEnter = { [weak self] in self?.keyboard.press("Enter") }
        keyField.onComposing = { [weak self] s in
            self?.keyboard.composing = s
            self?.view.setNeedsLayout()
        }
        keyField.onPresses = { [weak self] p, down in self?.hardwareKeys(p, down) ?? false }
        view.addSubview(keyField)

        displayBarHost = UIHostingController(rootView: DisplayQuickBar(
            session: session,
            ui: ui,
            onSelectDisplay: { [weak self] idx in self?.switchDisplayAnimated(to: idx) },
            onHitRectChanged: { [weak self] rect in self?.displayBarContainer.hitRect = rect }
        ))
        displayBarHost.safeAreaRegions = []
        displayBarHost.view.backgroundColor = .clear
        displayBarHost.view.clipsToBounds = false
        displayBarContainer.clipsToBounds = false
        addChild(displayBarHost)
        displayBarContainer.addSubview(displayBarHost.view)
        view.addSubview(displayBarContainer)
        displayBarHost.didMove(toParent: self)

        displayHudHost = UIHostingController(rootView: DisplaySwitchHUD(ui: ui))
        displayHudHost.safeAreaRegions = []
        displayHudHost.view.backgroundColor = .clear
        displayHudHost.view.isUserInteractionEnabled = false
        addChild(displayHudHost)
        view.addSubview(displayHudHost.view)
        displayHudHost.didMove(toParent: self)

        menuButton.onTap = { [weak self] in self?.openMenu() }
        menuButton.onDoubleTap = { [weak self] in self?.openScreenshotEditor() }
        menuButton.onLongPress = { [weak self] in self?.toggleKeyboardForce() }
        view.addSubview(menuButton)

        bannerHost = UIHostingController(rootView: SessionBanner(
            session: session,
            app: app,
            onLayoutChange: { [weak self] in
                DispatchQueue.main.async { self?.view.setNeedsLayout() }
            }
        ))
        bannerHost.safeAreaRegions = []
        bannerHost.view.backgroundColor = .clear
        addChild(bannerHost)
        view.addSubview(bannerHost.view)
        bannerHost.didMove(toParent: self)

        keyboardDockHost = UIHostingController(rootView: KeyBar(
            state: keyboard,
            os: session.os,
            onMountCompose: { [weak self] tf in self?.mountComposeField(tf) },
            onToggleCompose: { [weak self] in self?.toggleComposeMode() },
            onSendCompose: { [weak self] in self?.sendComposeText() },
            onPasteType: { [weak self] in self?.pasteClipboard(type: true) },
            onPasteSync: { [weak self] in self?.pasteClipboard(type: false) },
            hide: { [weak self] in self?.setKeyboard(false) }
        ))
        keyboardDockHost.safeAreaRegions = []
        keyboardDockHost.view.backgroundColor = .clear
        keyboardDockHost.view.isHidden = true
        addChild(keyboardDockHost)
        view.addSubview(keyboardDockHost.view)
        keyboardDockHost.didMove(toParent: self)

        overlayHost = UIHostingController(rootView: SessionOverlay(session: session, ui: ui, close: { [weak self] in self?.disconnect(confirm: false) }))
        overlayHost.view.backgroundColor = .clear
        addChild(overlayHost)
        view.addSubview(overlayHost.view)
        overlayHost.didMove(toParent: self)

        gestures.out = self
        session.decoder.onFirstFrame = { [weak self] in DispatchQueue.main.async { self?.ui.hasVideo = true; self?.updateOverlay() } }
        session.onCursor = { [weak self] c in self?.cursorChanged(c) }
        session.onDisplaySwitched = { [weak self] d in self?.handleDisplaySwitched(d) }

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hover(_:)))
        view.addGestureRecognizer(hover)
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        scroll.cancelsTouchesInView = false
        scroll.delegate = self
        view.addGestureRecognizer(scroll)
        view.addInteraction(UIPointerInteraction(delegate: self))

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardFrame(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(mouseConnected(_:)), name: .GCMouseDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(mouseDisconnected(_:)), name: .GCMouseDidDisconnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resignActive), name: UIApplication.willResignActiveNotification, object: nil)
        GCMouse.mice().forEach(setupMouse)

        observe { [weak self] in self?.sessionChanged() }
        observe { [weak self] in self?.gameChanged() }
        observe { [weak self] in self?.keyboardDockObserved() }
        observe { [weak self] in self?.bannerObserved() }
        cursorChanged(session.cursor)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        session.decoder.setLayer(video.displayLayer)
        becomeFirstResponder()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "AirhandNoTips") { app.settings.tipsShown = true }
        if UserDefaults.standard.bool(forKey: "AirhandSelfTest") { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.selfTest() } }
        if UserDefaults.standard.bool(forKey: "AirhandOpenMenu") { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.openMenu() } }
        if UserDefaults.standard.bool(forKey: "AirhandGame") { app.games.setEnabled(session.code, true) }
        if UserDefaults.standard.bool(forKey: "AirhandKeyboard") { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.setKeyboard(true) } }
        if UserDefaults.standard.bool(forKey: "AirhandEditGame") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if let l = self.app.games.active(self.session.code) { self.editGame(l) } }
        }
        #endif
        if !app.settings.tipsShown {
            app.settings.tipsShown = true
            showTips()
        }
    }

    #if DEBUG
    /// 开发用（-AirhandSelfTest 1）：模拟一串手势、键盘，看被控端收到的输入对不对
    private func selfTest() {
        let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        var t = CACurrentMediaTime() * 1000
        func p(_ id: Int, _ x: CGFloat, _ y: CGFloat) -> Gestures.P { Gestures.P(id: id, x: x, y: y) }
        Log.info("selftest: slide")
        gestures.down(p(1, c.x, c.y), t)
        for i in 1...10 { t += 16; gestures.move([p(1, c.x + CGFloat(i) * 12, c.y + CGFloat(i) * 4)], t) }
        t += 16; gestures.up(p(1, c.x + 120, c.y + 40), t)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            Log.info("selftest: tap")
            var t = CACurrentMediaTime() * 1000
            self.gestures.down(p(2, c.x, c.y), t)
            t += 80; self.gestures.up(p(2, c.x, c.y), t)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            Log.info("selftest: two-finger scroll")
            var t = CACurrentMediaTime() * 1000
            self.gestures.down(p(3, c.x - 40, c.y), t)
            t += 10; self.gestures.pointerDown(p(4, c.x + 40, c.y), [p(3, c.x - 40, c.y), p(4, c.x + 40, c.y)], t)
            for i in 1...8 { t += 16; self.gestures.move([p(3, c.x - 40, c.y + CGFloat(i) * 10), p(4, c.x + 40, c.y + CGFloat(i) * 10)], t) }
            t += 16; self.gestures.pointerUp(p(4, c.x + 40, c.y + 80), remaining: 1, t)
            t += 16; self.gestures.up(p(3, c.x - 40, c.y + 80), t)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            Log.info("selftest: keyboard")
            self.keyboard.text("hello 你好")
            self.keyboard.toggle("ControlLeft")
            self.keyboard.text("c")
            self.keyboard.press("Enter")
        }
    }
    #endif

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        dismissKeyboardWork?.cancel()
        dismissKeyboardWork = nil
        cleanupSwipeOverlays()
        game.releaseAll()
        releaseKeys()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        session.decoder.setLayer(nil)
    }

    /// 观察 RemoteSession / AppModel 的变化（UIKit 里用 Observation）
    private func observe(_ apply: @escaping () -> Void) {
        withObservationTracking(apply) { [weak self] in
            DispatchQueue.main.async { if self != nil { self?.observe(apply) } }
        }
    }

    private func sessionChanged() {
        _ = session.phase
        _ = session.videoSize
        _ = session.mouseLock
        _ = session.hello
        _ = session.displays
        _ = session.currentDisplay
        _ = session.camera
        _ = session.cameraPinned
        _ = app.settings.navKeys
        updateMode()
        updateOrientation()
        updateNavBar()
        updateOverlay()
        if session.cameraOn && keyboardActive {
            setKeyboard(false)
        }
        gestures.canSwipeDisplay = session.stageDisplays.count > 1 && zoom <= 1.05
        view.setNeedsLayout()
        if session.phase != .live {
            game.releaseAll()
            releaseKeys()
        }
    }

    private func keyboardDockObserved() {
        _ = keyboard.composeMode
        _ = keyboard.composing
        _ = keyboard.mods
        _ = keyboard.expandedKeys
        _ = ui.displayHud
        _ = ui.displayBarCollapsed
        view.setNeedsLayout()
    }

    private func bannerObserved() {
        _ = app.toast
        _ = session.notices
        _ = session.audioError
        _ = session.camera
        view.setNeedsLayout()
    }

    private func gameChanged() {
        let l = session.os.isPhone ? nil : app.games.active(session.code)
        game.apply(l)
        gestures.lookGain = l.map { CGFloat($0.lookSpeed) }
    }

    private func updateOverlay() {
        let live = session.phase == .live
        let hide = live && ui.hasVideo
        overlayHost.view.isHidden = hide
        menuButton.isHidden = !live || menuContainer != nil
        displayBarContainer.isHidden = !live || session.stageDisplays.count <= 1 || menuContainer != nil
        updateCursorLayer()
    }

    private var keyboardActive: Bool {
        keyboardRequested || keyField.isFirstResponder || (composeField?.isFirstResponder == true)
    }

    private var keyboardDockHeight: CGFloat {
        guard keyboardActive && session.phase == .live && !session.viewOnly else { return 0 }
        return 44
    }

    private var keyboardOverlayHeight: CGFloat {
        let dockH = keyboardDockHeight
        if dockH > 0 {
            return (keyboardHeight > 0 ? keyboardHeight : view.safeAreaInsets.bottom) + dockH
        }
        return keyboardHeight
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds
        let safe = view.safeAreaInsets
        if keyboard.safeLeft != safe.left { keyboard.safeLeft = safe.left }
        if keyboard.safeRight != safe.right { keyboard.safeRight = safe.right }

        overlayHost.view.frame = b
        cursorHostView.frame = b
        let avail = availableRect()
        game.frame = avail
        game.setNeedsLayout()

        // 键盘增强停靠栏：safeAreaRegions 已清空，直接零缝隙紧贴系统键盘正上方（外接键盘时贴底部安全区上方）
        let dockH = keyboardDockHeight
        let showDock = dockH > 0
        keyboardDockHost.view.isHidden = !showDock
        if showDock {
            let bottomInset = keyboardHeight > 0 ? keyboardHeight : safe.bottom
            keyboardDockHost.view.frame = CGRect(x: 0, y: b.height - bottomInset - dockH, width: b.width, height: dockH + 2)
            view.bringSubviewToFront(keyboardDockHost.view)
        }

        // 悬浮球：限制在可用区域内（键盘弹起时自动上移，不被键盘遮挡）
        let menuArea = CGRect(
            x: safe.left,
            y: safe.top,
            width: max(b.width - safe.left - safe.right, 60),
            height: max(avail.height - safe.top - (keyboardActive ? 8 : safe.bottom), 60)
        )
        menuButton.layoutIn(menuArea)

        // 常驻微缩多屏胶囊（含已挂载的 📷 远程摄像头槽位；周围区域 100% 穿透给画面）
        let showDisplayBar = session.phase == .live && session.stageDisplays.count > 1 && menuContainer == nil
        displayBarContainer.isHidden = !showDisplayBar
        let topBaseY = max(safe.top, 4)
        if showDisplayBar {
            displayBarContainer.frame = CGRect(x: 0, y: topBaseY, width: b.width, height: 34)
            displayBarHost.view.frame = displayBarContainer.bounds
            view.bringSubviewToFront(displayBarContainer)
        }
        let topAnchorY = showDisplayBar ? (topBaseY + 28) : (max(safe.top, 8) + 4)
        let bannerTopY = topAnchorY

        // 切屏瞬时 HUD：永久固定全宽居中舞台，永不在 .zero 与居中 frame 间跳变，彻底根除飞向左侧的问题
        displayHudHost.view.frame = CGRect(x: 0, y: topAnchorY, width: b.width, height: 64)
        view.bringSubviewToFront(displayHudHost.view)
        if let backdrop = swipeBackdropView {
            backdrop.frame = b
        }

        // 用真实可用最大宽度精确测量提示条尺寸，彻底根除从 10pt 宽度测量导致文字被压成 0 宽（只剩 ⚠️ ×）的问题
        let bannerMaxW = min(max(b.width - 32, 120), 520)
        let bannerSize = bannerHost.sizeThatFits(in: CGSize(width: bannerMaxW, height: 260))
        let bw = min(bannerMaxW, max(bannerSize.width, 0))
        let bh = max(bannerSize.height, 0)
        bannerHost.view.isHidden = bh < 2 || bw < 2
        if !bannerHost.view.isHidden {
            bannerHost.view.frame = CGRect(x: (b.width - bw) / 2, y: bannerTopY, width: bw, height: bh)
            view.bringSubviewToFront(bannerHost.view)
        }
        view.bringSubviewToFront(menuButton)
        if showDock { view.bringSubviewToFront(keyboardDockHost.view) }

        if let nav = navHost {
            let h: CGFloat = 52 + safe.bottom
            nav.view.frame = CGRect(x: 0, y: b.height - h - keyboardHeight - dockH, width: b.width, height: h)
        }
        if let container = menuContainer, let backdrop = menuBackdrop, let drawer = menuDrawer, let host = menuHost {
            container.frame = b
            backdrop.frame = b
            if menuPan?.state != .changed && drawer.transform == .identity {
                let df = menuDrawerFrame(in: b)
                drawer.frame = df
                host.view.frame = drawer.bounds
                applyDrawerSafeAreaOverride(host: host, drawerFrame: df, in: b)
            }
            view.bringSubviewToFront(container)
        }
        view.bringSubviewToFront(overlayHost.view)
        if let container = menuContainer { view.bringSubviewToFront(container) }
        layoutVideo()
    }

    /// 画面渲染基准区域：始终保持完整屏幕尺寸（不因键盘弹起而缩小画面！）
    private func baseRect() -> CGRect {
        var r = view.bounds
        if let nav = navHost, !nav.view.isHidden { r.size.height = max(60, r.size.height - (52 + view.safeAreaInsets.bottom)) }
        return r
    }

    /// 键盘上方当前不被遮挡的可视区域
    private func availableRect() -> CGRect {
        var r = view.bounds
        let kbBottom = keyboardOverlayHeight
        r.size.height = max(60, r.size.height - kbBottom)
        if let nav = navHost, !nav.view.isHidden { r.size.height = max(60, r.size.height - (52 + (kbBottom > 0 ? 0 : view.safeAreaInsets.bottom))) }
        return r
    }

    /// 画面按完整屏幕等比适配（键盘弹起时画面尺寸 100% 保持不变，绝不变小）
    private func fittedRect(for aspectSize: CGSize? = nil) -> CGRect {
        let base = baseRect()
        let vs = aspectSize ?? session.videoSize
        guard let vs, vs.width > 0, vs.height > 0 else { return base }
        let s = min(base.width / vs.width, base.height / vs.height)
        let size = CGSize(width: vs.width * s, height: vs.height * s)
        return CGRect(x: base.midX - size.width / 2, y: base.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// 画面现在显示在哪里（放大、移动之后）
    private var contentRect: CGRect {
        let fit = fittedRect()
        let size = CGSize(width: fit.width * zoom, height: fit.height * zoom)
        return CGRect(x: fit.midX - size.width / 2 + offset.x, y: fit.midY - size.height / 2 + offset.y, width: size.width, height: size.height)
    }

    /// 限制偏移边界：水平不留空边；垂直在键盘弹起时允许向上滚动露出底部被键盘遮挡的区域，但不强制推动上半屏
    private func clampOffset() {
        let base = baseRect()
        let avail = availableRect()
        let fit = fittedRect()
        let size = CGSize(width: fit.width * zoom, height: fit.height * zoom)
        func clampAxis(_ o: CGFloat, _ content: CGFloat, _ space: CGFloat, _ fitMid: CGFloat, _ spaceMin: CGFloat) -> CGFloat {
            if content <= space { return (spaceMin + space / 2) - fitMid }
            let minO = spaceMin + space - (fitMid + content / 2)
            let maxO = spaceMin - (fitMid - content / 2)
            return min(max(o, minO), maxO)
        }
        offset.x = clampAxis(offset.x, size.width, base.width, fit.midX, base.minX)
        if keyboardOverlayHeight > 0 {
            if size.height <= avail.height {
                offset.y = (avail.minY + avail.height / 2) - fit.midY
            } else {
                // 允许顶部最下方贴到 base.minY（保持原位不动），最上方可滚到把画面底边露在键盘上方 avail.maxY
                let minO = avail.maxY - (fit.midY + size.height / 2)
                let maxO = base.minY - (fit.midY - size.height / 2)
                offset.y = min(max(offset.y, minO), maxO)
            }
        } else {
            offset.y = clampAxis(offset.y, size.height, base.height, fit.midY, base.minY)
        }
    }

    private func layoutVideo() {
        clampOffset()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let r = contentRect.integral
        if video.transform == .identity {
            video.frame = r
        } else {
            video.bounds = CGRect(origin: .zero, size: r.size)
            video.center = CGPoint(x: r.midX, y: r.midY)
        }
        CATransaction.commit()
        updateCursorLayer()
    }

    // ───────────────────────────── 方向、模式 ─────────────────────────────

    /// 手机上跟着对方的画面横 / 竖（菜单里可以转）
    private func updateOrientation() {
        guard UIDevice.current.userInterfaceIdiom == .phone, !manualOrientation else { return }
        if let vs = session.videoSize, vs.width > 0, vs.height > 0 {
            // 对方转了屏（手机），这边也跟着转
            apply(vs.height > vs.width)
        } else if orientationPortrait == nil, session.os.isPhone {
            apply(true)
        }
    }

    private func apply(_ portrait: Bool) {
        if orientationPortrait == portrait { return }
        orientationPortrait = portrait
        AppDelegate.orientationLock = portrait ? .portrait : .landscape
        setNeedsUpdateOfSupportedInterfaceOrientations()
        view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: portrait ? .portrait : .landscape)) { _ in }
    }

    /// 菜单里的“旋转画面”：之后不再跟着对方的画面自动转
    func rotate() {
        manualOrientation = true
        apply(!(orientationPortrait ?? (view.bounds.height > view.bounds.width)))
    }

    /// 操作方式：手机（能接收触摸就多点触摸，否则直通），电脑按设置（自动 = 触控板）或者菜单里的选择
    private func updateMode() {
        let os = session.os
        if os.isPhone {
            gestures.mode = (session.hello?.touch ?? false) ? .multitouch : .passthrough
        } else {
            let m = ui.mode ?? (app.settings.touchMode == "touch" ? "touch" : "trackpad")
            gestures.mode = m == "touch" ? .touch : .trackpad
        }
        gestures.relative = relative
        ui.effectiveMode = gestures.mode == .touch ? "touch" : (gestures.mode == .trackpad ? "trackpad" : "phone")
        setNeedsUpdateOfPrefersPointerLocked()
        updateCursorLayer()
    }

    func setMode(_ m: String) {
        ui.mode = m
        updateMode()
    }

    private func updateNavBar() {
        let show = session.os.isPhone && session.os != .ios && app.settings.navKeys
            && (session.hello?.actions.contains(.back) ?? false)
        if show, navHost == nil {
            let h = UIHostingController(rootView: NavKeysBar(action: { [weak self] a in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self?.session.system(a)
            }))
            h.view.backgroundColor = .clear
            addChild(h)
            view.addSubview(h.view)
            h.didMove(toParent: self)
            navHost = h
            view.bringSubviewToFront(menuButton)
            view.bringSubviewToFront(overlayHost.view)
        } else if !show, let h = navHost {
            h.willMove(toParent: nil)
            h.view.removeFromSuperview()
            h.removeFromParent()
            navHost = nil
        }
    }

    // ───────────────────────────── 光标 ─────────────────────────────

    private static let defaultCursor: CGImage = {
        let r = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 26))
        let img = r.image { ctx in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 1, y: 1))
            p.addLine(to: CGPoint(x: 1, y: 21))
            p.addLine(to: CGPoint(x: 6, y: 16.5))
            p.addLine(to: CGPoint(x: 9.5, y: 24.5))
            p.addLine(to: CGPoint(x: 12.5, y: 23))
            p.addLine(to: CGPoint(x: 9, y: 15))
            p.addLine(to: CGPoint(x: 15.5, y: 15))
            p.close()
            UIColor.black.setFill()
            p.fill()
            UIColor.white.setStroke()
            p.lineWidth = 1.4
            p.stroke()
        }
        return img.cgImage!
    }()

    private func cursorChanged(_ c: CursorState) {
        let was = gestures.relative
        gestures.relative = relative
        if was != gestures.relative {
            if !gestures.relative { lockSuspended = false }
            setNeedsUpdateOfPrefersPointerLocked()
        }
        if let img = c.image {
            let id = ObjectIdentifier(img)
            if id != lastAnalyzedCursorId {
                lastAnalyzedCursorId = id
                cursorIsTextInput = Self.isIBeamCursor(img, hotX: c.hotX, hotY: c.hotY)
            }
        } else {
            lastAnalyzedCursorId = nil
            cursorIsTextInput = false
        }
        if cursorIsTextInput,
           !keyboardActive,
           !session.viewOnly,
           !session.cameraOn,
           menuContainer == nil,
           presentedViewController == nil,
           CACurrentMediaTime() <= pendingAutoKeyboardUntil {
            pendingAutoKeyboardUntil = 0
            textInputActivated = true
            setKeyboard(true)
        }
        updateCursorLayer()
    }

    /// 识别远端光标是否为 I-Beam（工字型文本输入光标）：热点居中、瘦高竖条且中段极窄
    private static func isIBeamCursor(_ img: CGImage, hotX: Int, hotY: Int) -> Bool {
        let w = img.width, h = img.height
        guard w >= 4, h >= 12, w <= 160, h <= 160 else { return false }
        guard let data = img.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return false }
        let bpp = max(img.bitsPerPixel / 8, 4)
        let bpr = img.bytesPerRow
        let len = CFDataGetLength(data)
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h {
            let row = y * bpr
            for x in 0..<w {
                let idx = row + x * bpp + (bpp - 1)
                if idx < len && ptr[idx] > 120 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return false }
        let bw = maxX - minX + 1
        let bh = maxY - minY + 1
        // 普通箭头热点在左上角，I-Beam 热点接近字形包围盒中心
        let boxMidX = Double(minX + maxX) / 2.0
        let boxMidY = Double(minY + maxY) / 2.0
        guard abs(Double(hotX) - boxMidX) <= max(Double(bw) * 0.45, 4.0),
              abs(Double(hotY) - boxMidY) <= max(Double(bh) * 0.42, 4.0) else { return false }
        // 瘦高型（I-Beam 高宽比通常 > 1.5）
        guard bh >= max(10, Int(Double(bw) * 1.3)) else { return false }
        // 中段细竖线（忽略投影阴影，排除箭头/手掌/十字/双向缩放光标）
        let midY = (minY + maxY) / 2
        var midSpan = 0
        for y in max(minY, midY - 2)...min(maxY, midY + 2) {
            var rMin = w, rMax = -1
            let row = y * bpr
            for x in minX...maxX {
                let idx = row + x * bpp + (bpp - 1)
                if idx < len && ptr[idx] > 120 {
                    if x < rMin { rMin = x }
                    if x > rMax { rMax = x }
                }
            }
            if rMax >= rMin { midSpan = max(midSpan, rMax - rMin + 1) }
        }
        return midSpan > 0 && midSpan <= max(8, Int(Double(bw) * 0.62))
    }

    /// 本机画的光标：触控板模式在指针的位置，鼠标在鼠标的位置；打开侧边栏/弹窗、看摄像头、切屏动画或相对移动时隐藏
    private func updateCursorLayer() {
        let c = session.cursor
        let mouse = hoverPoint != nil
        let show = session.phase == .live && !session.os.isPhone && !session.cameraOn && !relative && c.visible
            && menuContainer == nil && presentedViewController == nil
            && !swipeActive && swipeOutgoingView == nil
            && (gestures.mode == .trackpad || mouse) && (!c.inFrame || app.settings.localCursor)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard show else {
            cursorLayer.isHidden = true
            return
        }
        let rect = contentRect
        let img: CGImage
        let size: CGSize
        let hot: CGPoint
        if let custom = c.image {
            // 光标图像是被控端显示器的像素：按画面显示的比例缩放（画面可能比对方的屏幕小）
            let d = session.displays.first { $0.index == session.currentDisplay }
            let srcW = CGFloat(d?.width ?? Int(session.videoSize?.width ?? CGFloat(custom.width)))
            let scale = max(0.5, min(rect.width / max(srcW, 1), 2.5))
            img = custom
            size = CGSize(width: CGFloat(custom.width) * scale, height: CGFloat(custom.height) * scale)
            hot = CGPoint(x: CGFloat(c.hotX) * scale, y: CGFloat(c.hotY) * scale)
        } else {
            img = Self.defaultCursor
            size = CGSize(width: 18, height: 26)
            hot = CGPoint(x: 1, y: 1)
        }
        let p = mouse ? hoverPoint! : CGPoint(x: rect.minX + rect.width * gestures.cursorX, y: rect.minY + rect.height * gestures.cursorY)
        cursorLayer.contents = img
        cursorLayer.frame = CGRect(x: p.x - hot.x, y: p.y - hot.y, width: size.width, height: size.height)
        cursorLayer.isHidden = false
    }

    // ───────────────────────────── 触摸 ─────────────────────────────

    func touches(_ set: Set<UITouch>, _ event: UIEvent?, _ phase: UITouch.Phase) {
        // 只能看的（对方是 iPhone / iPad）也照样处理手势：双指缩放本机的画面，发出去的输入在会话那里丢掉
        guard session.phase == .live else { return }
        var fingers: [UITouch] = []
        for t in set {
            if t.type == .indirectPointer {
                mouseTouch(t, event, phase)
            } else {
                fingers.append(t)
            }
        }
        guard !fingers.isEmpty else { return }
        let ms = (fingers.first?.timestamp ?? 0) * 1000
        func p(_ t: UITouch) -> Gestures.P {
            let id = touchIds[ObjectIdentifier(t)] ?? 0
            let l = t.location(in: view)
            return Gestures.P(id: id, x: l.x, y: l.y)
        }
        switch phase {
        case .began:
            for t in fingers {
                touchIds[ObjectIdentifier(t)] = nextTouchId
                nextTouchId += 1
                let first = activeTouches.isEmpty
                activeTouches[ObjectIdentifier(t)] = t
                if first {
                    gestures.down(p(t), ms)
                } else {
                    gestures.pointerDown(p(t), activeTouches.values.map(p), ms)
                }
            }
        case .moved:
            gestures.move(activeTouches.values.map(p), ms)
        case .ended:
            for t in fingers {
                activeTouches[ObjectIdentifier(t)] = nil
                let remaining = activeTouches.count
                if remaining == 0 { gestures.up(p(t), ms) } else { gestures.pointerUp(p(t), remaining: remaining, ms) }
                touchIds[ObjectIdentifier(t)] = nil
            }
        default:
            for t in fingers {
                activeTouches[ObjectIdentifier(t)] = nil
                touchIds[ObjectIdentifier(t)] = nil
            }
            if activeTouches.isEmpty { gestures.cancel() }
        }
        if activeTouches.isEmpty { touchIds.removeAll() }
    }

    // ── Gestures.Out ──

    func toRemote(_ p: CGPoint) -> CGPoint? {
        guard session.videoSize != nil else { return nil }
        let r = contentRect
        guard r.width > 0, r.height > 0 else { return nil }
        return CGPoint(x: min(max((p.x - r.minX) / r.width, 0), 1), y: min(max((p.y - r.minY) / r.height, 0), 1))
    }

    func contentSize() -> CGSize { contentRect.size }

    func move(_ nx: CGFloat, _ ny: CGFloat) {
        lastCursorMoveTime = CACurrentMediaTime()
        session.input([Input.move(Double(nx), Double(ny))], now: false)
        if hoverPoint == nil { updateCursorLayer() }
    }

    /// 相对移动：画面宽 / 高的比例 → 对方显示器的像素
    func delta(_ nx: CGFloat, _ ny: CGFloat) {
        let d = session.displays.first { $0.index == session.currentDisplay }
        let w = CGFloat(d?.width ?? Int(session.videoSize?.width ?? 1920))
        let h = CGFloat(d?.height ?? Int(session.videoSize?.height ?? 1080))
        sendDelta(nx * w, ny * h)
    }

    private func sendDelta(_ dx: CGFloat, _ dy: CGFloat) {
        deltaRemainder.x += dx
        deltaRemainder.y += dy
        let ix = Int(deltaRemainder.x.rounded(.towardZero)), iy = Int(deltaRemainder.y.rounded(.towardZero))
        guard ix != 0 || iy != 0 else { return }
        deltaRemainder.x -= CGFloat(ix)
        deltaRemainder.y -= CGFloat(iy)
        session.input([Input.delta(ix, iy)], now: false)
    }

    /// 游戏按键上的拖动（点）→ 转视角
    private func look(_ dx: CGFloat, _ dy: CGFloat) {
        guard relative else { return }
        let size = contentRect.size
        guard size.width > 0, size.height > 0 else { return }
        let g = gestures.lookGain ?? 1
        delta(dx / size.width * g, dy / size.height * g)
    }

    func button(_ b: String, _ down: Bool) {
        if b == "left" && down {
            // 左键点在输入框（I-Beam 光标）上则标记为已激活输入；点在非输入区则取消激活态
            textInputActivated = cursorIsTextInput
        }
        session.input([Input.button(b, down)])
    }
    func wheel(_ dx: Int, _ dy: Int) { session.input([Input.wheel(dx, dy)]) }

    func zoom(_ factor: CGFloat, _ focus: CGPoint) {
        let old = zoom
        zoom = min(max(zoom * factor, 1), 6)
        let f = zoom / old
        // 以手指为中心缩放
        let r = contentRect
        let cx = r.midX, cy = r.midY
        offset.x += (focus.x - cx) * (1 - f)
        offset.y += (focus.y - cy) * (1 - f)
        layoutVideo()
        zoomChanged()
    }

    func pan(_ dx: CGFloat, _ dy: CGFloat) {
        guard zoom > 1 || keyboardOverlayHeight > 0 else { return }
        offset.x += dx
        offset.y += dy
        layoutVideo()
    }

    /// 触控板模式：指针走到边上时画面跟着走（键盘打开时即使未放大也可跟随光标露出底部）
    func follow() {
        guard zoom > 1 || keyboardOverlayHeight > 0 else { updateCursorLayer(); return }
        let r = contentRect
        let rawAvail = availableRect()
        let insetX = min(40, rawAvail.width * 0.15)
        let insetY = min(28, rawAvail.height * 0.18)
        let avail = rawAvail.insetBy(dx: insetX, dy: insetY)
        let p = CGPoint(x: r.minX + r.width * gestures.cursorX, y: r.minY + r.height * gestures.cursorY)
        if p.x < avail.minX { offset.x += avail.minX - p.x }
        if p.x > avail.maxX { offset.x -= p.x - avail.maxX }
        if p.y < avail.minY { offset.y += avail.minY - p.y }
        if p.y > avail.maxY { offset.y -= p.y - avail.maxY }
        layoutVideo()
    }

    private func zoomChanged() {
        gestures.canSwipeDisplay = session.stageDisplays.count > 1 && zoom <= 1.05
        let r = contentRect
        let s = view.window?.screen.scale ?? UIScreen.main.scale
        session.setZoom(zoom > 1.05, shown: CGSize(width: r.width * s, height: r.height * s))
    }

    func fitScreen() {
        zoom = 1
        offset = .zero
        layoutVideo()
        zoomChanged()
    }

    func haptic() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }

    func ripple(_ p: CGPoint) {
        let l = CAShapeLayer()
        l.path = UIBezierPath(ovalIn: CGRect(x: -22, y: -22, width: 44, height: 44)).cgPath
        l.position = p
        l.fillColor = UIColor(white: 1, alpha: 0.28).cgColor
        l.strokeColor = UIColor(white: 1, alpha: 0.6).cgColor
        l.lineWidth = 1.5
        l.zPosition = 20
        view.layer.addSublayer(l)
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.5
        scale.toValue = 1.3
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let g = CAAnimationGroup()
        g.animations = [scale, fade]
        g.duration = 0.35
        g.isRemovedOnCompletion = false
        g.fillMode = .forwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.add(g, forKey: nil)
        CATransaction.commit()
    }

    /// 左键点击反馈：
    /// - 键盘未打开时：点击激活文本输入框（光标为工字型 I-Beam，或点击后 350ms 内远端变为 I-Beam）立即自动唤起键盘，无需三指再点
    /// - 键盘已打开时：轻点屏幕空白处（非文本输入框区域）自动平滑收起键盘
    func didLeftTap(_ p: CGPoint) {
        dismissKeyboardWork?.cancel()
        dismissKeyboardWork = nil

        if !keyboardActive {
            guard !session.viewOnly, !session.cameraOn, menuContainer == nil, presentedViewController == nil,
                  contentRect.contains(p) else { return }
            if cursorIsTextInput {
                pendingAutoKeyboardUntil = 0
                textInputActivated = true
                setKeyboard(true)
            } else {
                // 触屏模式或刚点击才聚焦输入框时，留 350ms 等远端回传最新工字光标形状，一变 I-Beam 立即弹键盘
                pendingAutoKeyboardUntil = CACurrentMediaTime() + 0.35
            }
            return
        }

        if !contentRect.contains(p) {
            textInputActivated = false
            setKeyboard(false)
            return
        }

        if gestures.mode == .trackpad {
            // 1) 当前远端光标已不在输入框（非 I-Beam）：立刻收起
            if !cursorIsTextInput {
                textInputActivated = false
                setKeyboard(false)
                return
            }
            // 2) 打开键盘后未曾移动光标（直接轻点屏幕想关闭键盘），或长时间未移光标且点击在远离光标的空白区域：收起
            let now = CACurrentMediaTime()
            if lastCursorMoveTime == 0 {
                textInputActivated = false
                setKeyboard(false)
                return
            }
            let r = contentRect
            let cursorPt = CGPoint(x: r.minX + r.width * gestures.cursorX, y: r.minY + r.height * gestures.cursorY)
            if now - lastCursorMoveTime > 0.9 && hypot(p.x - cursorPt.x, p.y - cursorPt.y) > 44 {
                textInputActivated = false
                setKeyboard(false)
            }
        } else {
            // 触屏模式：点击已将光标落至点击处，留 140ms 等远端返回最新光标形状；若不是工字光标则收起键盘
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.keyboardActive else { return }
                if !self.cursorIsTextInput {
                    self.textInputActivated = false
                    self.setKeyboard(false)
                }
            }
            dismissKeyboardWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }
    }

    /// 三指点击屏幕：手动呼出或收起键盘（保留作为任意场景下的快捷兜底）
    func toggleKeyboard() {
        guard !session.cameraOn else { return }
        setKeyboard(!keyboardActive)
    }

    /// 悬浮球长按 / 菜单按钮：任何时候都可以手动强制呼出或收起键盘
    func toggleKeyboardForce() {
        setKeyboard(!keyboardActive)
    }

    // ───────────────────────────── 类 macOS Spaces 交互式双指跟手切屏 ─────────────────────────────

    private static let displaySwipeGap: CGFloat = 20

    private func captureCurrentDisplaySnapshot() -> UIImage? {
        let key = session.activeStageIndex
        guard let cg = session.decoder.snapshotImage() else { return displaySnapshots[key] }
        let img = UIImage(cgImage: cg)
        displaySnapshots[key] = img
        return img
    }

    private func neighborDisplay(step: Int) -> (display: DisplayInfo, order: Int, total: Int)? {
        let list = session.stageDisplays
        guard list.count > 1 else { return nil }
        let pos = list.firstIndex { $0.index == session.activeStageIndex } ?? 0
        let next = (pos + step % list.count + list.count) % list.count
        return (list[next], next + 1, list.count)
    }

    private func displaySwipeStride(for target: DisplayInfo?) -> CGFloat {
        let bw = max(view.bounds.width, 1)
        let curRect = fittedRect().integral
        let dstAspect = target.flatMap { ($0.width > 0 && $0.height > 0) ? CGSize(width: $0.width, height: $0.height) : nil }
        let dstRect = fittedRect(for: dstAspect).integral
        let minEdge = min(curRect.minX, dstRect.minX)
        return max(bw - minEdge + 16, curRect.width + Self.displaySwipeGap)
    }

    private func cleanupSwipeOverlays() {
        swipeAnimator?.stopAnimation(true)
        swipeAnimator = nil
        session.decoder.cancelExpectedDisplayFrame()
        swipeHandoffTimer?.cancel()
        swipeHandoffTimer = nil
        swipeBackdropView?.removeFromSuperview()
        swipeBackdropView = nil
        swipePreviewContainer?.removeFromSuperview()
        swipePreviewContainer = nil
        swipeOutgoingView?.removeFromSuperview()
        swipeOutgoingView = nil
        swipeHandoffView?.removeFromSuperview()
        swipeHandoffView = nil
        swipePreviewStep = 0
        swipePreviewTarget = nil
        swipeTargetIndex = nil
        swipeSlideDone = false
        swipeFrameArrived = false
    }

    /// 生成目标屏幕的桌面预览视图（优先展示上次访问的真实画面快照；首次访问展示精致曜石空间卡片）
    private func makeDisplayPreviewCard(for display: DisplayInfo, order: Int, total: Int, showBadge: Bool) -> UIView {
        let container = UIView(frame: view.bounds)
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false

        let aspect = (display.width > 0 && display.height > 0)
            ? CGSize(width: display.width, height: display.height)
            : session.videoSize
        let screenRect = fittedRect(for: aspect).integral

        let card = UIView(frame: screenRect)
        card.tag = 9001
        card.clipsToBounds = true
        card.layer.cornerRadius = 14
        card.layer.cornerCurve = .continuous
        card.backgroundColor = UIColor(red: 0.07, green: 0.09, blue: 0.14, alpha: 1)
        card.layer.borderWidth = 0.75
        card.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor

        let titleText = display.name.isEmpty ? L.t("display_n", order) : display.name
        let resText = "\(display.width)×\(display.height)"

        if let snap = displaySnapshots[display.index] {
            let iv = UIImageView(frame: card.bounds)
            iv.tag = 9003
            iv.image = snap
            iv.contentMode = .scaleAspectFit
            iv.backgroundColor = .black
            iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            card.addSubview(iv)

            if showBadge {
                // 手势拖屏预览时在卡片底部显示轻量提示，落定瞬间淡出不留残留
                let badge = makePreviewBadge(title: titleText, detail: "\(order)/\(total) · \(resText)", primary: display.primary)
                badge.tag = 9002
                badge.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(badge)
                NSLayoutConstraint.activate([
                    badge.centerXAnchor.constraint(equalTo: card.centerXAnchor),
                    badge.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18),
                ])
            }
        } else {
            let grad = CAGradientLayer()
            grad.frame = card.bounds
            grad.colors = [
                UIColor(red: 0.11, green: 0.14, blue: 0.24, alpha: 1).cgColor,
                UIColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1).cgColor,
            ]
            grad.startPoint = CGPoint(x: 0.5, y: 0)
            grad.endPoint = CGPoint(x: 0.5, y: 1)
            card.layer.insertSublayer(grad, at: 0)

            let stack = UIStackView()
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false

            let iconWrap = UIView()
            iconWrap.backgroundColor = UIColor(Theme.c3).withAlphaComponent(0.14)
            iconWrap.layer.cornerRadius = 26
            iconWrap.layer.borderWidth = 0.75
            iconWrap.layer.borderColor = UIColor(Theme.c3).withAlphaComponent(0.32).cgColor
            iconWrap.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconWrap.widthAnchor.constraint(equalToConstant: 52),
                iconWrap.heightAnchor.constraint(equalToConstant: 52),
            ])
            let icon = UIImageView(image: UIImage(systemName: display.index == RemoteSession.cameraDisplayIndex ? "video.fill" : "display"))
            icon.tintColor = UIColor(Theme.c3)
            icon.contentMode = .scaleAspectFit
            icon.translatesAutoresizingMaskIntoConstraints = false
            iconWrap.addSubview(icon)
            NSLayoutConstraint.activate([
                icon.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 26),
                icon.heightAnchor.constraint(equalToConstant: 26),
            ])

            let titleLbl = UILabel()
            titleLbl.text = display.primary ? "\(titleText) · \(L.t("display_primary_short"))" : titleText
            titleLbl.font = .systemFont(ofSize: 17, weight: .bold)
            titleLbl.textColor = .white

            let subLbl = UILabel()
            subLbl.text = "\(order) / \(total)   ·   \(resText)"
            subLbl.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
            subLbl.textColor = UIColor.white.withAlphaComponent(0.6)

            let dots = UIStackView()
            dots.axis = .horizontal
            dots.spacing = 5
            dots.alignment = .center
            for i in 0..<total {
                let d = UIView()
                let active = (i == order - 1)
                d.backgroundColor = active ? UIColor(Theme.c3) : UIColor.white.withAlphaComponent(0.22)
                d.layer.cornerRadius = 2.5
                d.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    d.widthAnchor.constraint(equalToConstant: active ? 16 : 5),
                    d.heightAnchor.constraint(equalToConstant: 5),
                ])
                dots.addArrangedSubview(d)
            }

            stack.addArrangedSubview(iconWrap)
            stack.addArrangedSubview(titleLbl)
            stack.addArrangedSubview(subLbl)
            stack.addArrangedSubview(dots)
            card.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: card.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            ])
        }

        container.addSubview(card)
        return container
    }

    private func makePreviewBadge(title: String, detail: String, primary: Bool) -> UIView {
        let wrap = UIView()
        wrap.backgroundColor = UIColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 0.84)
        wrap.layer.cornerRadius = 15
        wrap.layer.borderWidth = 0.65
        wrap.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor

        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 7
        row.translatesAutoresizingMaskIntoConstraints = false

        let iv = UIImageView(image: UIImage(systemName: "display"))
        iv.tintColor = UIColor(Theme.c3)
        iv.contentMode = .scaleAspectFit
        iv.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iv.widthAnchor.constraint(equalToConstant: 13),
            iv.heightAnchor.constraint(equalToConstant: 13),
        ])

        let tLbl = UILabel()
        tLbl.text = primary ? "\(title) · \(L.t("display_primary_short"))" : title
        tLbl.font = .systemFont(ofSize: 12, weight: .semibold)
        tLbl.textColor = .white

        let dLbl = UILabel()
        dLbl.text = detail
        dLbl.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        dLbl.textColor = UIColor.white.withAlphaComponent(0.66)

        row.addArrangedSubview(iv)
        row.addArrangedSubview(tLbl)
        row.addArrangedSubview(dLbl)
        wrap.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 11),
            row.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -11),
            row.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -6),
        ])
        return wrap
    }

    func displaySwipeBegan() {
        guard session.stageDisplays.count > 1, session.phase == .live else { return }
        cleanupSwipeOverlays()
        _ = captureCurrentDisplaySnapshot()
        swipeActive = true
        video.clipsToBounds = true
        video.layer.cornerCurve = .continuous
        updateCursorLayer()
    }

    func displaySwipeChanged(_ dx: CGFloat) {
        guard swipeActive else { return }
        let step = dx < 0 ? 1 : (dx > 0 ? -1 : 0)

        if step != 0 && (step != swipePreviewStep || swipePreviewContainer == nil) {
            swipePreviewContainer?.removeFromSuperview()
            swipePreviewContainer = nil
            swipePreviewStep = step
            if let info = neighborDisplay(step: step) {
                swipePreviewTarget = info.display
                UIView.performWithoutAnimation {
                    let preview = makeDisplayPreviewCard(for: info.display, order: info.order, total: info.total, showBadge: true)
                    view.insertSubview(preview, aboveSubview: video)
                    preview.layoutIfNeeded()
                    swipePreviewContainer = preview
                }
            }
        }

        let stride = displaySwipeStride(for: swipePreviewTarget)
        let clamped = min(max(dx, -stride), stride)
        let p = min(abs(clamped) / 44, 1)

        // 当前实时画面 1:1 跟手平移，拖离边缘时顺滑浮现桌面圆角
        video.transform = CGAffineTransform(translationX: clamped, y: 0)
        video.layer.cornerRadius = 14 * p

        guard step != 0 else {
            swipePreviewContainer?.isHidden = true
            return
        }
        if let preview = swipePreviewContainer {
            preview.isHidden = false
            let baseX: CGFloat = step > 0 ? stride : -stride
            preview.transform = CGAffineTransform(translationX: baseX + clamped, y: 0)
            if let card = preview.viewWithTag(9001) {
                let nearFull = max(0, (abs(clamped) - stride * 0.78) / max(stride * 0.22, 1))
                card.layer.cornerRadius = 14 * (1 - min(nearFull, 1))
            }
        }
    }

    func displaySwipeEnded(_ dx: CGFloat, velocityX: CGFloat) {
        guard swipeActive else { return }
        swipeActive = false

        let w = max(view.bounds.width, 1)
        let step = swipePreviewStep
        let stride = displaySwipeStride(for: swipePreviewTarget)
        let forwardVel = (step > 0 ? -velocityX : velocityX)
        let progress = abs(dx) / max(stride, 1)

        let shouldCommit: Bool
        if step == 0 || swipePreviewTarget == nil {
            shouldCommit = false
        } else if forwardVel < -260 {
            // 用户中途反悔往回甩：立即弹回当前桌面
            shouldCommit = false
        } else {
            shouldCommit = progress >= 0.24 || (abs(dx) / w >= 0.22) || (forwardVel > 340 && abs(dx) > 18)
        }

        guard shouldCommit, let target = swipePreviewTarget, let preview = swipePreviewContainer else {
            snapBackFromDisplaySwipe(step: step, dx: dx, velocityX: velocityX)
            return
        }

        // 确认切屏：用不透明纯黑遮罩完全隔离底层 video，再由旧屏快照接管滑出动效，绝不透出静止底图
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.75)
        let outgoingImage = captureCurrentDisplaySnapshot()
        let outgoingFrame = contentRect.integral
        let currentTx = video.transform
        let currentRadius = video.layer.cornerRadius

        let backdrop = UIView(frame: view.bounds)
        backdrop.backgroundColor = .black
        backdrop.isUserInteractionEnabled = false

        let outgoingView = UIImageView(frame: outgoingFrame)
        outgoingView.image = outgoingImage
        outgoingView.contentMode = .scaleToFill
        outgoingView.backgroundColor = .black
        outgoingView.clipsToBounds = true
        outgoingView.layer.cornerRadius = currentRadius
        outgoingView.layer.cornerCurve = .continuous

        UIView.performWithoutAnimation {
            view.insertSubview(backdrop, aboveSubview: video)
            outgoingView.transform = currentTx
            view.insertSubview(outgoingView, aboveSubview: backdrop)
            view.insertSubview(preview, aboveSubview: outgoingView)
            preview.layoutIfNeeded()
            // 底层 video 在遮罩后无缝归位，准备承接新屏视频流
            video.transform = .identity
            video.layer.cornerRadius = 0
        }
        swipeBackdropView = backdrop
        swipeOutgoingView = outgoingView
        swipePreviewContainer = nil
        swipeHandoffView = preview
        swipeTargetIndex = target.index
        swipeSlideDone = false
        swipeFrameArrived = false

        // 立刻通知 Mac 切换目标屏幕（或切入/退出远程摄像头），与滑屏动画并行拉取关键帧
        session.decoder.expectNewDisplayFrame { [weak self] in
            self?.handleNewDisplayFrameReady(for: target.index)
        }
        session.selectStageDisplay(target.index)

        // 安全兜底：最多 450ms 后一定淡出预览层露出实时视频
        let fallback = DispatchWorkItem { [weak self] in
            self?.swipeFrameArrived = true
            self?.tryFinishDisplayHandoff()
        }
        swipeHandoffTimer = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: fallback)

        let remaining = max(stride - abs(dx), 1)
        let springVel = min(max(forwardVel / remaining, 0), 3.4)
        let outTargetX: CGFloat = step > 0 ? -stride : stride

        let timing = UISpringTimingParameters(dampingRatio: 0.92, initialVelocity: CGVector(dx: springVel, dy: 0))
        let anim = UIViewPropertyAnimator(duration: 0.34, timingParameters: timing)
        anim.addAnimations {
            outgoingView.transform = CGAffineTransform(translationX: outTargetX, y: 0)
            preview.transform = .identity
            if let card = preview.viewWithTag(9001) {
                card.layer.cornerRadius = 0
                card.layer.borderWidth = 0
            }
            preview.viewWithTag(9002)?.alpha = 0
        }
        anim.addCompletion { [weak self] _ in
            guard let self else { return }
            if self.swipeAnimator === anim { self.swipeAnimator = nil }
            if self.swipeOutgoingView === outgoingView {
                outgoingView.removeFromSuperview()
                self.swipeOutgoingView = nil
            }
            self.swipeSlideDone = true
            self.tryFinishDisplayHandoff()
        }
        swipeAnimator = anim
        anim.startAnimation()
    }

    func displaySwipeCancelled() {
        guard swipeActive else { return }
        swipeActive = false
        snapBackFromDisplaySwipe(step: swipePreviewStep, dx: video.transform.tx, velocityX: 0)
    }

    private func snapBackFromDisplaySwipe(step: Int, dx: CGFloat, velocityX: CGFloat) {
        let stride = displaySwipeStride(for: swipePreviewTarget)
        let preview = swipePreviewContainer
        let backVel = min(max(abs(velocityX) / max(abs(dx), 60), 0), 3.0)
        UIView.animate(
            withDuration: 0.30,
            delay: 0,
            usingSpringWithDamping: 0.90,
            initialSpringVelocity: backVel,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.video.transform = .identity
            self.video.layer.cornerRadius = 0
            if let preview, step != 0 {
                let offX: CGFloat = step > 0 ? stride : -stride
                preview.transform = CGAffineTransform(translationX: offX, y: 0)
            }
        } completion: { [weak self] _ in
            guard let self else { return }
            if self.swipePreviewContainer === preview {
                preview?.removeFromSuperview()
                self.swipePreviewContainer = nil
            } else {
                preview?.removeFromSuperview()
            }
            self.swipePreviewStep = 0
            self.swipePreviewTarget = nil
            self.updateCursorLayer()
        }
    }

    private func handleNewDisplayFrameReady(for targetIndex: Int) {
        guard swipeTargetIndex == targetIndex else { return }
        // 若首次切入某块屏时仍在滑屏途中就收到了真实首帧，立即缓存并柔和淡入滑动卡片，零跳变落地
        if let cg = session.decoder.snapshotImage() {
            let img = UIImage(cgImage: cg)
            displaySnapshots[targetIndex] = img
            if let card = swipeHandoffView?.viewWithTag(9001), card.viewWithTag(9003) == nil {
                let iv = UIImageView(frame: card.bounds)
                iv.tag = 9003
                iv.image = img
                iv.contentMode = .scaleAspectFit
                iv.backgroundColor = .black
                iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                iv.alpha = 0
                card.addSubview(iv)
                UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    iv.alpha = 1
                }
            }
        }
        swipeFrameArrived = true
        tryFinishDisplayHandoff()
    }

    private func tryFinishDisplayHandoff() {
        guard swipeSlideDone && swipeFrameArrived else { return }
        swipeHandoffTimer?.cancel()
        swipeHandoffTimer = nil
        // 先撤掉预览层背后的黑幕，让 live video 在预览卡正下方无缝就位，再柔和淡出预览卡
        swipeBackdropView?.removeFromSuperview()
        swipeBackdropView = nil
        guard let handoff = swipeHandoffView else {
            updateCursorLayer()
            return
        }
        swipeHandoffView = nil
        UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            handoff.alpha = 0
        } completion: { [weak self] _ in
            handoff.removeFromSuperview()
            self?.updateCursorLayer()
        }
    }

    /// 点击顶部微缩多屏胶囊：纯黑隔断底图 + 预先无动画完成 AutoLayout + 临界阻尼空间滑移，支持物理屏与 📷 摄像头无缝互切
    func switchDisplayAnimated(to targetIndex: Int) {
        guard targetIndex != session.activeStageIndex, session.phase == .live else { return }
        let list = session.stageDisplays
        guard let curIdx = list.firstIndex(where: { $0.index == session.activeStageIndex }),
              let dstIdx = list.firstIndex(where: { $0.index == targetIndex }) else {
            session.selectStageDisplay(targetIndex)
            return
        }
        cleanupSwipeOverlays()
        let step = dstIdx > curIdx ? 1 : -1
        let target = list[dstIdx]
        let stride = displaySwipeStride(for: target)

        let outgoingImage = captureCurrentDisplaySnapshot()
        let backdrop = UIView(frame: view.bounds)
        backdrop.backgroundColor = .black
        backdrop.isUserInteractionEnabled = false

        let outgoingView = UIImageView(frame: contentRect.integral)
        outgoingView.image = outgoingImage
        outgoingView.contentMode = .scaleToFill
        outgoingView.backgroundColor = .black
        outgoingView.clipsToBounds = true
        outgoingView.layer.cornerRadius = 0
        outgoingView.layer.cornerCurve = .continuous

        let preview = makeDisplayPreviewCard(for: target, order: dstIdx + 1, total: list.count, showBadge: false)

        // 关键：把遮罩、旧屏、新屏挂载和所有 AutoLayout 约束都在 performWithoutAnimation 里先定格到精确起点
        UIView.performWithoutAnimation {
            view.insertSubview(backdrop, aboveSubview: video)
            view.insertSubview(outgoingView, aboveSubview: backdrop)
            view.insertSubview(preview, aboveSubview: outgoingView)
            preview.layoutIfNeeded()
            preview.transform = CGAffineTransform(translationX: step > 0 ? stride : -stride, y: 0).scaledBy(x: 0.965, y: 0.965)
            preview.alpha = 0.88
            view.bringSubviewToFront(displayBarContainer)
            view.bringSubviewToFront(displayHudHost.view)
            view.bringSubviewToFront(bannerHost.view)
            view.bringSubviewToFront(menuButton)
        }

        swipeBackdropView = backdrop
        swipeOutgoingView = outgoingView
        swipeHandoffView = preview
        swipeTargetIndex = targetIndex
        swipeSlideDone = false
        swipeFrameArrived = false
        updateCursorLayer()

        session.decoder.expectNewDisplayFrame { [weak self] in
            self?.handleNewDisplayFrameReady(for: targetIndex)
        }
        session.selectStageDisplay(targetIndex)

        let fallback = DispatchWorkItem { [weak self] in
            self?.swipeFrameArrived = true
            self?.tryFinishDisplayHandoff()
        }
        swipeHandoffTimer = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: fallback)

        let anim = UIViewPropertyAnimator(duration: 0.38, dampingRatio: 0.94) {
            outgoingView.transform = CGAffineTransform(translationX: step > 0 ? -stride : stride, y: 0).scaledBy(x: 0.965, y: 0.965)
            outgoingView.layer.cornerRadius = 12
            outgoingView.alpha = 0.72
            preview.transform = .identity
            preview.alpha = 1
            if let card = preview.viewWithTag(9001) {
                card.layer.cornerRadius = 0
                card.layer.borderWidth = 0
            }
        }
        anim.addCompletion { [weak self] _ in
            guard let self else { return }
            if self.swipeAnimator === anim { self.swipeAnimator = nil }
            if self.swipeOutgoingView === outgoingView {
                outgoingView.removeFromSuperview()
                self.swipeOutgoingView = nil
            }
            self.swipeSlideDone = true
            self.tryFinishDisplayHandoff()
        }
        swipeAnimator = anim
        anim.startAnimation()
    }

    func touch(_ id: Int, _ phase: String, _ nx: CGFloat, _ ny: CGFloat) {
        session.input([Input.touch(id, phase, Double(nx), Double(ny))], now: phase != "move")
    }

    // ───────────────────────────── 多屏切换反馈 ─────────────────────────────

    private func handleDisplaySwitched(_ d: DisplayInfo) {
        textInputActivated = false
        let ordered = session.orderedDisplays
        let order = (ordered.firstIndex { $0.index == d.index } ?? 0) + 1
        let title = d.name.isEmpty ? L.t("display_n", order) : d.name
        let hud = DisplayHudInfo(title: title, resolution: "\(d.width)×\(d.height)", order: order, total: ordered.count, primary: d.primary)
        ui.displayHud = hud
        displayHudWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            if self?.ui.displayHud?.id == hud.id {
                self?.ui.displayHud = nil
            }
        }
        displayHudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)

        // 切屏后重置缩放偏移
        zoom = 1
        offset = .zero
        keyboardShiftY = 0
        layoutVideo()
        zoomChanged()
        view.setNeedsLayout()
    }

    // ───────────────────────────── 键盘 ─────────────────────────────

    func setKeyboard(_ on: Bool) {
        guard !session.viewOnly || !on else { return }
        if on {
            game.releaseAll()
            dismissKeyboardWork?.cancel()
            dismissKeyboardWork = nil
            lastCursorMoveTime = 0
            keyboardRequested = true
            view.setNeedsLayout()
            view.layoutIfNeeded()
            if keyboard.composeMode {
                if let cf = composeField {
                    pendingComposeFocus = false
                    cf.becomeFirstResponder()
                } else {
                    pendingComposeFocus = true
                    keyField.becomeFirstResponder()
                }
            } else {
                pendingComposeFocus = false
                keyField.becomeFirstResponder()
            }
        } else {
            keyboardRequested = false
            pendingComposeFocus = false
            keyboard.clearModifiers()
            keyboard.composing = ""
            keyField.asciiOverride = false
            composeField?.resignFirstResponder()
            keyField.resignFirstResponder()
            becomeFirstResponder()
            restoreKeyboardShift(animated: true)
            view.setNeedsLayout()
        }
    }

    private func mountComposeField(_ tf: ComposeUITextField) {
        composeField = tf
        if pendingComposeFocus && keyboardRequested && keyboard.composeMode {
            pendingComposeFocus = false
            tf.becomeFirstResponder()
        }
    }

    private func toggleComposeMode() {
        let next = !keyboard.composeMode
        keyboard.setComposeMode(next)
        if next {
            keyboard.clearModifiers()
            keyField.asciiOverride = false
            view.setNeedsLayout()
            view.layoutIfNeeded()
            if let cf = composeField {
                pendingComposeFocus = false
                cf.becomeFirstResponder()
            } else {
                pendingComposeFocus = true
            }
        } else {
            pendingComposeFocus = false
            keyField.becomeFirstResponder()
        }
        view.setNeedsLayout()
    }

    private func sendComposeText() {
        let text = keyboard.composeText
        if text.isEmpty {
            keyboard.press("Enter")
            return
        }
        session.typeText(text)
        if keyboard.autoEnter {
            keyboard.press("Enter")
        }
        keyboard.composeText = ""
        composeField?.text = ""
    }

    private func pasteClipboard(type: Bool) {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            app.show(L.t("clipboard_empty"))
            return
        }
        if type {
            session.typeText(text)
            app.show(L.t("kb_pasted_toast"))
        } else {
            session.sendClipboard(text)
            app.show(L.t("clipboard_sent"))
        }
    }

    private func handleModifiersChanged() {
        let hasMod = keyboard.hasNonShiftModifier
        keyField.asciiOverride = hasMod
        // 若在单行输入条模式下点亮了 Ctrl/Alt/⌘，自动切到直通键盘让下一个按键直接触发组合键
        if hasMod && keyboard.composeMode && keyboardActive {
            keyboard.setComposeMode(false)
            pendingComposeFocus = false
            keyField.becomeFirstResponder()
        }
        view.setNeedsLayout()
    }

    /// 键盘作为浮层盖在画面下方：保持当前画面大小与位置完全不变；
    /// 只有当光标（激活的输入框）正好落在了键盘遮挡区里，才向上温柔平移刚好露出输入框的距离。
    private func ensureCursorVisibleAboveKeyboard() {
        guard keyboardOverlayHeight > 0 else { return }
        let visible = availableRect()
        let r = contentRect
        let cursorScreenY = r.minY + r.height * gestures.cursorY
        let safeBottom = visible.maxY - 26
        guard cursorScreenY > safeBottom else { return }
        let shift = cursorScreenY - safeBottom
        keyboardShiftY += shift
        offset.y -= shift
        layoutVideo()
    }

    private func restoreKeyboardShift(animated: Bool) {
        guard keyboardShiftY != 0 else { return }
        let delta = keyboardShiftY
        keyboardShiftY = 0
        let block = {
            self.offset.y += delta
            self.layoutVideo()
        }
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: block)
        } else {
            block()
        }
    }

    @objc private func keyboardFrame(_ n: Notification) {
        // 避免系统弹窗（文件选择器、重命名等）的键盘影响远程画面与停靠栏
        guard presentedViewController == nil else { return }
        var h: CGFloat = 0
        if n.name != UIResponder.keyboardWillHideNotification, let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
            let local = view.convert(f, from: nil)
            h = max(0, view.bounds.maxY - local.minY)
        }
        if h > 0 && !keyboardActive { return }
        if h == keyboardHeight && (h > 0 || !keyboardRequested) { return }
        keyboardHeight = h
        if h == 0 && !keyField.isFirstResponder && composeField?.isFirstResponder != true {
            keyboardRequested = false
        }
        // 打字的时候游戏按键收起来
        game.isHidden = keyboardActive

        let duration = (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curveRaw = (n.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        let options = UIView.AnimationOptions(rawValue: (curveRaw << 16) | UIView.AnimationOptions.beginFromCurrentState.rawValue)

        UIView.animate(withDuration: duration, delay: 0, options: options) {
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
            if h > 0 {
                self.ensureCursorVisibleAboveKeyboard()
            } else if !self.keyboardRequested {
                self.restoreKeyboardShift(animated: false)
            }
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let toLandscape = size.width > size.height
        let wasSheetMenu = (presentedViewController is UIHostingController<SessionMenu>)
        coordinator.animate(alongsideTransition: { _ in
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }, completion: { [weak self] _ in
            // 竖屏底部 Sheet 转成横屏时自动切换成右侧抽屉，横屏绝不出现难用的全屏 Sheet
            if wasSheetMenu && toLandscape {
                self?.closeMenu(animated: false) {
                    self?.openMenu()
                }
            }
        })
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !hardwareKeys(presses, true) { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !hardwareKeys(presses, false) { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !hardwareKeys(presses, false) { super.pressesCancelled(presses, with: event) }
    }

    /// 外接键盘：按物理键发（游戏要按下 / 松开）；长按 Esc 放开锁定的鼠标
    private func hardwareKeys(_ presses: Set<UIPress>, _ down: Bool) -> Bool {
        guard session.phase == .live, !session.viewOnly else { return false }
        var handled = false
        for p in presses {
            guard let key = p.key, let code = KeyMap.code(hid: key.keyCode.rawValue) else { continue }
            handled = true
            if down {
                if pressed.contains(code) { continue }
                pressed.insert(code)
            } else {
                guard pressed.remove(code) != nil else { continue }
            }
            session.input([Input.key(code, down)])
            if code == "Escape" {
                if down {
                    escDownAt = CACurrentMediaTime()
                } else if let t = escDownAt, CACurrentMediaTime() - t > 0.6, relative {
                    releasePointer()
                }
            }
        }
        return handled
    }

    private func releaseKeys() {
        if !pressed.isEmpty {
            session.input(pressed.map { Input.key($0, false) })
            pressed.removeAll()
        }
    }

    private func releasePointer() {
        session.mouseLock = false
        lockSuspended = true
        gestures.relative = relative
        setNeedsUpdateOfPrefersPointerLocked()
        updateCursorLayer()
    }

    @objc private func resignActive() {
        game.releaseAll()
        releaseKeys()
        session.input([Input.releaseAll()])
    }

    // ───────────────────────────── 鼠标 ─────────────────────────────

    @objc private func mouseConnected(_ n: Notification) {
        if let m = n.object as? GCMouse { setupMouse(m) }
    }

    @objc private func mouseDisconnected(_ n: Notification) {
        mice.removeAll { $0 === n.object as? GCMouse }
        setNeedsUpdateOfPrefersPointerLocked()
    }

    private func setupMouse(_ m: GCMouse) {
        guard !mice.contains(where: { $0 === m }), let input = m.mouseInput else { return }
        mice.append(m)
        input.mouseMovedHandler = { [weak self] _, dx, dy in
            guard let self, self.session.phase == .live, self.relative else { return }
            self.sendDelta(CGFloat(dx), CGFloat(-dy))
        }
        let buttons: [(GCControllerButtonInput?, String)] = [
            (input.leftButton, "left"), (input.rightButton, "right"), (input.middleButton, "middle"),
            (input.auxiliaryButtons?.first, "back"), (input.auxiliaryButtons?.dropFirst().first, "forward"),
        ]
        for (b, name) in buttons {
            b?.pressedChangedHandler = { [weak self] _, _, down in
                guard let self, self.session.phase == .live, !self.session.viewOnly else { return }
                if down { self.lockSuspended = false; self.setNeedsUpdateOfPrefersPointerLocked() }
                if !self.relative, let p = self.hoverPoint, let r = self.toRemote(p) { self.session.input([Input.move(r.x, r.y)]) }
                self.session.input([Input.button(name, down)])
            }
        }
        setNeedsUpdateOfPrefersPointerLocked()
    }

    /// 没有 GameController 的鼠标时（例如模拟器）：鼠标按下也是一种触摸
    private func mouseTouch(_ t: UITouch, _ e: UIEvent?, _ phase: UITouch.Phase) {
        let p = t.location(in: view)
        hoverPoint = p
        if !relative, let r = toRemote(p) { session.input([Input.move(r.x, r.y)], now: phase != .moved) }
        updateCursorLayer()
        guard mice.isEmpty, !session.viewOnly else { return }
        switch phase {
        case .began:
            let b = (e?.buttonMask.contains(.secondary) ?? false) ? "right" : "left"
            mouseButtonDown = b
            session.input([Input.button(b, true)])
        case .ended, .cancelled:
            if let b = mouseButtonDown { session.input([Input.button(b, false)]) }
            mouseButtonDown = nil
        default: break
        }
    }

    @objc private func hover(_ g: UIHoverGestureRecognizer) {
        switch g.state {
        case .began, .changed:
            let p = g.location(in: view)
            hoverPoint = p
            if session.phase == .live, !relative, !session.viewOnly, let r = toRemote(p) {
                session.input([Input.move(r.x, r.y)], now: false)
            }
        default:
            hoverPoint = nil
        }
        updateCursorLayer()
    }

    @objc private func scroll(_ g: UIPanGestureRecognizer) {
        guard session.phase == .live, !session.viewOnly else { return }
        let t = g.translation(in: view)
        g.setTranslation(.zero, in: view)
        let dx = Int(-t.x * Gestures.wheelPerPx), dy = Int(t.y * Gestures.wheelPerPx)
        if dx != 0 || dy != 0 { session.input([Input.wheel(dx, dy)], now: false) }
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === menuPan, let pan = menuPan, let drawer = menuDrawer {
            // 在抽屉子页面时，右滑让给 NavigationStack 的原生侧滑返回手势，不误关抽屉
            if menuNavDepth > 0 { return false }
            let vel = pan.velocity(in: drawer)
            return vel.x > 0 && abs(vel.x) > abs(vel.y) * 1.2
        }
        return true
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if g === menuPan || other === menuPan { return false }
        return true
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        session.phase == .live && !session.os.isPhone ? .hidden() : nil
    }

    // ───────────────────────────── 菜单 ─────────────────────────────

    private var isLandscape: Bool { view.bounds.width > view.bounds.height }

    /// 灵动岛是否位于横屏右侧（iOS landscapeLeft 时顶部听筒/灵动岛在右侧，landscapeRight 时在左侧）
    private var isDynamicIslandOnRight: Bool {
        view.safeAreaInsets.right > 20 && view.window?.windowScene?.interfaceOrientation == .landscapeLeft
    }

    private func menuDrawerFrame(in bounds: CGRect) -> CGRect {
        if bounds.width > bounds.height {
            // 横屏浮空曜石抽屉：避开灵动岛与圆角，四边圆角、内部清空安全区，保证标题与全部卡片 100% 绝对居中对称
            let rightGap: CGFloat = isDynamicIslandOnRight ? max(view.safeAreaInsets.right - 14, 42) : 12
            let vMargin: CGFloat = 10
            let width = min(max(bounds.width * 0.43, 336), min(392, bounds.width - rightGap - 84))
            return CGRect(x: bounds.width - rightGap - width, y: vMargin, width: width, height: max(bounds.height - vMargin * 2, 240))
        } else {
            let width = min(max(bounds.width * 0.78, 280), min(340, bounds.width - 56))
            return CGRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
        }
    }

    /// 抵消 UIWindow 在横屏右侧注入的 59pt 对称安全区：确保浮空抽屉内 UIScrollView / NavigationStack 卡片严格左右对称
    private func applyDrawerSafeAreaOverride(host: UIHostingController<SessionMenu>, drawerFrame: CGRect, in bounds: CGRect) {
        let safe = view.safeAreaInsets
        let overlapLeft = max(0, safe.left - drawerFrame.minX)
        let overlapRight = max(0, safe.right - (bounds.width - drawerFrame.maxX))
        let overlapTop = max(0, safe.top - drawerFrame.minY)
        let overlapBottom = max(0, safe.bottom - (bounds.height - drawerFrame.maxY))
        host.additionalSafeAreaInsets = UIEdgeInsets(
            top: -overlapTop,
            left: -overlapLeft,
            bottom: -overlapBottom,
            right: -overlapRight
        )
    }

    private func openMenu() {
        if menuContainer != nil {
            closeMenu()
            return
        }
        if keyboardActive { setKeyboard(false) }
        game.releaseAll()
        releaseKeys()

        let landscape = isLandscape
        let actions = SessionMenuActions(
            keyboard: { [weak self] in self?.dismissThen { self?.setKeyboard(true) } },
            screenshot: { [weak self] in self?.dismissThen { self?.openScreenshotEditor() } },
            fit: { [weak self] in self?.dismissThen { self?.fitScreen() } },
            rotate: UIDevice.current.userInterfaceIdiom == .phone ? { [weak self] in self?.dismissThen { self?.rotate() } } : nil,
            files: { [weak self] in self?.dismissThen { self?.pickFiles() } },
            mode: { [weak self] m in self?.setMode(m) },
            editGame: { [weak self] l in self?.dismissThen { self?.editGame(l) } },
            tips: { [weak self] in self?.dismissThen { self?.showTips() } },
            disconnect: { [weak self] in self?.dismissThen { self?.disconnect(confirm: true) } },
            minimize: { [weak self] in self?.dismissThen { self?.app.showingSession = false } },
            close: { [weak self] in self?.closeMenu() },
            onNavDepthChanged: { [weak self] depth in self?.menuNavDepth = depth }
        )

        // 竖屏：原生底部半屏弹窗（符合 iPhone 单手习惯）
        if !landscape {
            let menu = SessionMenu(app: app, session: session, ui: ui, actions: actions, isDrawer: false)
            let host = UIHostingController(rootView: menu)
            host.view.backgroundColor = UIColor(Theme.bg)
            host.overrideUserInterfaceStyle = .dark
            if let sheet = host.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
                sheet.prefersScrollingExpandsWhenScrolledToEdge = true
                sheet.preferredCornerRadius = 24
            }
            host.presentationController?.delegate = self
            present(host, animated: true) { [weak self] in
                self?.updateCursorLayer()
            }
            updateCursorLayer()
            return
        }

        // 横屏：右侧滑出抽屉（左侧远程画面半透直视，支持点遮罩 / 右滑 / 右上角 × 关闭）
        menuNavDepth = 0
        let menu = SessionMenu(app: app, session: session, ui: ui, actions: actions, isDrawer: true)
        let b = view.bounds
        let container = UIView(frame: b)
        container.backgroundColor = .clear

        let backdrop = UIView(frame: b)
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        backdrop.alpha = 0
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleMenuBackdropTap)))
        container.addSubview(backdrop)

        let drawerFrame = menuDrawerFrame(in: b)
        let drawer = UIView(frame: drawerFrame)
        drawer.backgroundColor = UIColor(Theme.bg)
        drawer.layer.cornerRadius = 24
        drawer.layer.cornerCurve = .continuous
        drawer.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        drawer.layer.borderWidth = 1 / UIScreen.main.scale
        drawer.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        drawer.layer.shadowColor = UIColor.black.cgColor
        drawer.layer.shadowOpacity = 0.55
        drawer.layer.shadowRadius = 26
        drawer.layer.shadowOffset = CGSize(width: -6, height: 4)

        let host = UIHostingController(rootView: menu)
        // 清空系统左右安全区注入 + 抵消窗口右侧对称安全区，彻底消除 ScrollView 右侧大块留白
        host.safeAreaRegions = []
        host.view.insetsLayoutMarginsFromSafeArea = false
        applyDrawerSafeAreaOverride(host: host, drawerFrame: drawerFrame, in: b)
        host.view.backgroundColor = UIColor(Theme.bg)
        host.overrideUserInterfaceStyle = .dark
        host.view.frame = drawer.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.layer.cornerRadius = 24
        host.view.layer.cornerCurve = .continuous
        host.view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        host.view.clipsToBounds = true
        addChild(host)
        drawer.addSubview(host.view)
        host.didMove(toParent: self)

        // 左侧边缘轻提示竖条（视觉暗示可向右划关闭抽屉）
        let grabber = UIView(frame: CGRect(x: 4.5, y: (drawer.bounds.height - 36) / 2, width: 3.5, height: 36))
        grabber.backgroundColor = UIColor.white.withAlphaComponent(0.22)
        grabber.layer.cornerRadius = 1.75
        grabber.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin]
        grabber.isUserInteractionEnabled = false
        drawer.addSubview(grabber)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleMenuPan(_:)))
        pan.delegate = self
        drawer.addGestureRecognizer(pan)
        container.addSubview(drawer)

        view.addSubview(container)
        menuContainer = container
        menuBackdrop = backdrop
        menuDrawer = drawer
        menuHost = host
        menuPan = pan
        menuButton.isHidden = true
        displayBarContainer.isHidden = true
        updateCursorLayer()

        let slideDistance = b.width - drawerFrame.minX + 20
        drawer.transform = CGAffineTransform(translationX: slideDistance, y: 0)
        UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.55, options: [.allowUserInteraction, .curveEaseOut]) {
            backdrop.alpha = 1
            drawer.transform = .identity
        }
    }

    @objc private func handleMenuBackdropTap() {
        closeMenu()
    }

    @objc private func handleMenuPan(_ g: UIPanGestureRecognizer) {
        guard let container = menuContainer, let backdrop = menuBackdrop, let drawer = menuDrawer else { return }
        let width = max(drawer.bounds.width, 1)
        let rawTx = g.translation(in: container).x
        // 向左过拖带克制橡皮筋阻尼，向右拖动线性跟手
        let tx = rawTx < 0 ? rawTx * 0.14 : rawTx
        switch g.state {
        case .changed:
            drawer.transform = CGAffineTransform(translationX: tx, y: 0)
            backdrop.alpha = max(0, min(1, 1 - max(0, tx) / width))
        case .ended, .cancelled:
            let vx = g.velocity(in: container).x
            if tx > width * 0.24 || vx > 420 {
                closeMenu()
            } else {
                UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.4, options: [.allowUserInteraction]) {
                    drawer.transform = .identity
                    backdrop.alpha = 1
                }
            }
        default:
            break
        }
    }

    private func closeMenu(animated: Bool = true, completion: (() -> Void)? = nil) {
        if let container = menuContainer, let backdrop = menuBackdrop, let drawer = menuDrawer, let host = menuHost {
            menuContainer = nil
            menuBackdrop = nil
            menuDrawer = nil
            menuHost = nil
            menuPan = nil
            menuNavDepth = 0

            let finish = { [weak self] in
                host.willMove(toParent: nil)
                host.view.removeFromSuperview()
                host.removeFromParent()
                container.removeFromSuperview()
                if let self {
                    self.updateOverlay()
                    self.view.setNeedsLayout()
                    if !self.keyboardActive { self.becomeFirstResponder() }
                }
                completion?()
            }

            if animated {
                let tx = max(view.bounds.width - drawer.frame.minX + 24, 340)
                UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
                    drawer.transform = CGAffineTransform(translationX: tx, y: 0)
                    backdrop.alpha = 0
                } completion: { _ in
                    finish()
                }
            } else {
                finish()
            }
        } else if let p = presentedViewController {
            p.dismiss(animated: animated) { [weak self] in
                self?.updateCursorLayer()
                if self?.keyboardActive == false { self?.becomeFirstResponder() }
                completion?()
            }
        } else {
            completion?()
        }
    }

    /// 菜单被拖下去关掉了：键盘焦点回到画面（外接键盘接着能用）
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        updateCursorLayer()
        if !keyboardActive { becomeFirstResponder() }
    }

    private func dismissThen(_ f: @escaping () -> Void) {
        if menuContainer != nil || presentedViewController != nil {
            closeMenu(animated: true, completion: f)
        } else {
            f()
        }
    }

    /// 双击悬浮球或点击菜单「截图批注」：0 延迟定格当前高清画面，手指直接裁剪/画圈/箭头并一键发进 Mac 剪贴板或 ⌘V 粘贴
    private func openScreenshotEditor() {
        guard session.phase == .live, !session.viewOnly, presentedViewController == nil else { return }
        if menuContainer != nil { closeMenu(animated: false) }
        if keyboardActive { setKeyboard(false) }
        guard let cg = session.decoder.snapshotImage() else {
            app.show(L.t("shot_unavailable"))
            return
        }
        let shot = UIImage(cgImage: cg)
        let editor = ScreenshotEditor(
            image: shot,
            onSend: { [weak self] png, autoPaste in
                guard let self else { return }
                self.session.sendClipboardImage(png, autoPaste: autoPaste)
                self.dismiss(animated: true) {
                    self.updateCursorLayer()
                    self.app.show(L.t("shot_smart_toast"))
                }
            },
            onCancel: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.updateCursorLayer()
                }
            }
        )
        let host = UIHostingController(rootView: editor)
        host.modalPresentationStyle = .overFullScreen
        host.view.backgroundColor = .black
        host.overrideUserInterfaceStyle = .dark
        present(host, animated: true) { [weak self] in
            self?.updateCursorLayer()
        }
        updateCursorLayer()
    }

    private func pickFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = filePickerDelegate
        present(picker, animated: true)
    }

    private lazy var filePickerDelegate = FilePickerDelegate { [weak self] urls in
        guard let self else { return }
        ClipFiles.offer(urls, to: self.session)
    }

    private func editGame(_ layout: GameLayout) {
        game.isHidden = true
        let editor = GameEditor(app: app, original: layout, os: session.os, done: { [weak self] in
            guard let self else { return }
            self.dismiss(animated: true)
            self.game.isHidden = self.keyboardHeight > 0
        })
        let host = UIHostingController(rootView: editor)
        host.modalPresentationStyle = .overFullScreen
        host.view.backgroundColor = .clear
        host.overrideUserInterfaceStyle = .dark
        present(host, animated: true)
    }

    private func showTips() {
        let mode: Gestures.Mode = gestures.mode
        let host = UIHostingController(rootView: GestureTips(mode: mode, os: session.os))
        host.overrideUserInterfaceStyle = .dark
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    func disconnect(confirm: Bool) {
        guard confirm, session.phase == .live else {
            close()
            return
        }
        let a = UIAlertController(title: L.t("disconnect_title"), message: L.t("disconnect_text", session.hostName), preferredStyle: .alert)
        a.addAction(UIAlertAction(title: L.t("cancel"), style: .cancel))
        a.addAction(UIAlertAction(title: L.t("disconnect"), style: .destructive) { [weak self] _ in self?.close() })
        present(a, animated: true)
    }

    private func close() {
        game.releaseAll()
        releaseKeys()
        app.closeSession()
    }
}

struct DisplayHudInfo: Equatable {
    let id = UUID()
    let title: String
    let resolution: String
    let order: Int
    let total: Int
    let primary: Bool
}

/// 远程画面上界面层的状态（SwiftUI 部分观察）
@Observable
final class SessionUIState {
    var hasVideo = false
    /// 菜单里选的操作方式（电脑）：trackpad / touch；nil = 按设置
    var mode: String?
    var effectiveMode = "trackpad"
    var displayHud: DisplayHudInfo?
    var displayBarCollapsed: Bool = UserDefaults.standard.bool(forKey: "displayBar.collapsed")

    func setDisplayBarCollapsed(_ v: Bool) {
        displayBarCollapsed = v
        UserDefaults.standard.set(v, forKey: "displayBar.collapsed")
    }
}

final class FilePickerDelegate: NSObject, UIDocumentPickerDelegate {
    let picked: ([URL]) -> Void
    init(_ f: @escaping ([URL]) -> Void) { picked = f }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { picked(urls) }
}

/// 透明穿透容器：只让实际悬浮胶囊区域接收触摸，周围大舞台空白 100% 穿透给远程画面，彻底避免外框改尺寸引起的动画截断
final class PassthroughContainerView: UIView {
    var hitRect: CGRect = .zero

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha > 0.01, !hitRect.isEmpty else { return false }
        return hitRect.insetBy(dx: -8, dy: -8).contains(point)
    }
}

/// 曜石悬浮球（松手自动吸附左右边缘，静置 2.8s 柔和降透明防挡画面）：轻点打开菜单，双击极速截图批注，长按一键呼出 / 收起键盘
final class FloatingMenuButton: UIView {
    var onTap: () -> Void = {}
    var onDoubleTap: () -> Void = {}
    var onLongPress: () -> Void = {}
    private let icon = UIImageView(image: UIImage(systemName: "circle.grid.2x2.fill"))
    private let ringLayer = CAGradientLayer()
    private let ringMask = CAShapeLayer()
    private let coreLayer = CALayer()
    private var right = UserDefaults.standard.object(forKey: "menu.right") as? Bool ?? true
    private var yFraction = UserDefaults.standard.object(forKey: "menu.y") as? CGFloat ?? 0.42
    private var area: CGRect = .zero
    private var dragging = false
    private var longFired = false
    private var secondTapActive = false
    private var longWork: DispatchWorkItem?
    private var tapWork: DispatchWorkItem?
    private var idleWork: DispatchWorkItem?
    private var grab = CGPoint.zero
    private var touchStart = CGPoint.zero
    static let size: CGFloat = 46

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.size, height: Self.size))

        // 深邃曜石内芯
        coreLayer.backgroundColor = UIColor(red: 0.07, green: 0.09, blue: 0.14, alpha: 0.88).cgColor
        coreLayer.cornerRadius = Self.size / 2
        layer.addSublayer(coreLayer)

        // 精致 1.6pt 品牌渐变光环
        ringLayer.colors = [UIColor(Theme.c1).cgColor, UIColor(Theme.c2).cgColor, UIColor(Theme.c3).cgColor]
        ringLayer.startPoint = CGPoint(x: 0, y: 0)
        ringLayer.endPoint = CGPoint(x: 1, y: 1)
        ringMask.fillColor = UIColor.clear.cgColor
        ringMask.strokeColor = UIColor.white.cgColor
        ringMask.lineWidth = 1.6
        ringLayer.mask = ringMask
        layer.addSublayer(ringLayer)

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)

        icon.tintColor = .white
        icon.contentMode = .scaleAspectFit
        addSubview(icon)

        alpha = 0.88
        accessibilityLabel = L.t("menu_more")
        isAccessibilityElement = true
        accessibilityTraits = .button
        scheduleIdleDim()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        coreLayer.frame = bounds
        ringLayer.frame = bounds
        ringMask.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).cgPath
        icon.frame = bounds.insetBy(dx: 13.5, dy: 13.5)
    }

    func layoutIn(_ a: CGRect) {
        area = a
        guard !dragging else { return }
        let x = right ? a.maxX - Self.size - 8 : a.minX + 8
        let y = a.minY + (a.height - Self.size) * min(max(yFraction, 0), 1)
        frame = CGRect(x: x, y: y, width: Self.size, height: Self.size)
    }

    private func scheduleIdleDim() {
        idleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.dragging else { return }
            UIView.animate(withDuration: 0.45, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
                self.alpha = 0.56
            }
        }
        idleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: w)
    }

    private func pulseRing() {
        let pulse = CAShapeLayer()
        pulse.path = UIBezierPath(ovalIn: bounds).cgPath
        pulse.fillColor = UIColor.clear.cgColor
        pulse.strokeColor = UIColor(Theme.c3).withAlphaComponent(0.85).cgColor
        pulse.lineWidth = 2.2
        pulse.frame = bounds
        layer.addSublayer(pulse)

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 1.65
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let g = CAAnimationGroup()
        g.animations = [scale, fade]
        g.duration = 0.36
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        g.isRemovedOnCompletion = false
        g.fillMode = .forwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { pulse.removeFromSuperlayer() }
        pulse.add(g, forKey: nil)
        CATransaction.commit()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        idleWork?.cancel()
        let t = touches.first
        grab = t?.location(in: self) ?? .zero
        touchStart = t?.location(in: superview) ?? center
        dragging = false
        longFired = false
        longWork?.cancel()
        if let pending = tapWork {
            // 第二次按下落在双击窗口内：立刻取消单击待办并锁定为双击（不启动长按）
            pending.cancel()
            tapWork = nil
            secondTapActive = true
        } else {
            secondTapActive = false
            let w = DispatchWorkItem { [weak self] in
                guard let self, !self.dragging else { return }
                self.longFired = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                self.pulseRing()
                UIView.animate(withDuration: 0.16, delay: 0, usingSpringWithDamping: 0.65, initialSpringVelocity: 0.5, options: [.allowUserInteraction, .beginFromCurrentState]) {
                    self.transform = CGAffineTransform(scaleX: 1.1, y: 1.1)
                } completion: { _ in
                    UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
                        self.transform = .identity
                    }
                }
                self.scheduleIdleDim()
                self.onLongPress()
            }
            longWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: w)
        }
        UIView.animate(withDuration: 0.14, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = CGAffineTransform(scaleX: 0.91, y: 0.91)
            self.alpha = 1
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let sv = superview, !longFired else { return }
        let p = t.location(in: sv)
        if !dragging, hypot(p.x - touchStart.x, p.y - touchStart.y) < 12 { return }
        longWork?.cancel()
        tapWork?.cancel()
        tapWork = nil
        secondTapActive = false
        dragging = true
        frame.origin = CGPoint(x: p.x - grab.x, y: p.y - grab.y)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        longWork?.cancel()
        longWork = nil
        UIView.animate(withDuration: 0.18, delay: 0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = .identity
            self.alpha = 0.92
        }
        scheduleIdleDim()
        if longFired {
            longFired = false
            return
        }
        if dragging {
            right = center.x > area.midX
            yFraction = (frame.minY - area.minY) / max(area.height - Self.size, 1)
            UserDefaults.standard.set(right, forKey: "menu.right")
            UserDefaults.standard.set(yFraction, forKey: "menu.y")
            dragging = false
            UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.76, initialSpringVelocity: 0.5, options: [.allowUserInteraction, .beginFromCurrentState]) { self.layoutIn(self.area) }
        } else if secondTapActive {
            secondTapActive = false
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            pulseRing()
            onDoubleTap()
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            let w = DispatchWorkItem { [weak self] in
                self?.tapWork = nil
                self?.onTap()
            }
            tapWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: w)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        longWork?.cancel()
        longWork = nil
        tapWork?.cancel()
        tapWork = nil
        dragging = false
        longFired = false
        secondTapActive = false
        transform = .identity
        layoutIn(area)
        scheduleIdleDim()
    }
}

/// 把远程画面（UIKit）全屏推出来、收回去（AppModel.showingSession 改了就调用）
enum SessionPresenter {
    static func sync(_ app: AppModel) {
        guard let root = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController { top = p }
        let current = findSession(root)
        if app.showingSession, let s = app.session {
            if current?.session === s { return }
            if let current { current.dismiss(animated: false) }
            let vc = SessionController(app: app, session: s)
            var host = root
            while let p = host.presentedViewController, !(p is SessionController) { host = p }
            host.present(vc, animated: true)
        } else if let current, !current.isBeingDismissed {
            current.presentingViewController?.dismiss(animated: true) {
                AppDelegate.orientationLock = .all
                UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.requestGeometryUpdate(.iOS(interfaceOrientations: .all)) { _ in }
            }
        }
    }

    private static func findSession(_ root: UIViewController) -> SessionController? {
        var v: UIViewController? = root
        while let c = v {
            if let s = c as? SessionController { return s }
            v = c.presentedViewController
        }
        return nil
    }
}
