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

/// 远程画面：画面、手势、键盘、鼠标、游戏按键，菜单和提示叠在上面
final class SessionController: UIViewController, Gestures.Out, DisplaySwipeCoordinator.Host, UIPointerInteractionDelegate, UIGestureRecognizerDelegate,
    UIAdaptivePresentationControllerDelegate {
    let app: AppModel
    let session: RemoteSession
    private let canvas = SessionCanvas()
    private let video = VideoView()
    private let cursorHostView = UIView()
    private let cursorLayer = CALayer()
    let gestures = Gestures(slop: 8)
    private let keyField = KeyField()
    private let keyboard = KeyboardState()
    let game = GameLayerView()
    let menuButton = FloatingMenuButton()
    var menuContainer: UIView?
    var menuBackdrop: UIView?
    var menuDrawer: UIView?
    var menuHost: UIHostingController<SessionMenu>?
    var menuPan: UIPanGestureRecognizer?
    var menuNavDepth = 0
    private var overlayHost: UIHostingController<SessionOverlay>!
    private var bannerHost: UIHostingController<SessionBanner>!
    var displayBarContainer = PassthroughContainerView()
    private var displayBarHost: UIHostingController<DisplayQuickBar>!
    private var displayHudHost: UIHostingController<DisplaySwitchHUD>!
    private var displayHudWork: DispatchWorkItem?
    private var navHost: UIHostingController<NavKeysBar>?
    private var keyboardDockHost: UIHostingController<KeyBar>!
    let voiceEngine = VoiceInputEngine()
    let voiceState = VoiceOverlayState()
    private var voiceHoldHost: UIHostingController<VoiceHoldOverlay>!
    private let voiceBarContainer = TouchBlockingContainerView()
    private var voiceBarHost: UIHostingController<VoiceDraftCard>!
    var voiceKeyboardHeight: CGFloat = 0
    var voiceBarVisible: Bool { voiceState.mode != .hidden }
    private weak var composeField: ComposeUITextField?
    private var keyboardRequested = false
    private var pendingComposeFocus = false
    lazy var filePickerDelegate = FilePickerDelegate { [weak self] urls in
        guard let self else { return }
        ClipFiles.offer(urls, to: self.session)
    }

    private var zoom: CGFloat = 1
    private var offset: CGPoint = .zero
    /// 键盘弹起时仅当输入框被遮挡才产生的向上微移量，收起键盘时平滑归位（画面绝不缩小）
    private var keyboardShiftY: CGFloat = 0
    var keyboardHeight: CGFloat = 0
    /// 远端光标是否为 I-Beam 文本输入光标，以及最近左键点击是否激活了文本输入框
    var cursorIsTextInput = false
    var textInputActivated = false
    private var pendingAutoKeyboardUntil: Double = 0
    private var lastAnalyzedCursorId: ObjectIdentifier?
    private var lastCursorMoveTime: Double = 0
    private var dismissKeyboardWork: DispatchWorkItem?
    /// 多屏桌面滑动切换协调器（类 macOS Spaces 1:1 跟手过渡）
    private lazy var displaySwipe = DisplaySwipeCoordinator(host: self)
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
        menuButton.onVoiceHoldBegan = { [weak self] center, onRight in self?.voiceHoldBegan(anchor: center, onRight: onRight) }
        menuButton.onVoiceHoldChanged = { [weak self] intent in self?.voiceState.holdIntent = intent }
        menuButton.onVoiceHoldEnded = { [weak self] intent in self?.voiceHoldEnded(intent) }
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
            onVoice: { [weak self] in self?.openVoiceInput() },
            hide: { [weak self] in self?.setKeyboard(false) }
        ))
        keyboardDockHost.safeAreaRegions = []
        keyboardDockHost.view.backgroundColor = .clear
        keyboardDockHost.view.isHidden = true
        addChild(keyboardDockHost)
        view.addSubview(keyboardDockHost.view)
        keyboardDockHost.didMove(toParent: self)

        voiceHoldHost = UIHostingController(rootView: VoiceHoldOverlay(state: voiceState, engine: voiceEngine))
        voiceHoldHost.safeAreaRegions = []
        voiceHoldHost.view.backgroundColor = .clear
        voiceHoldHost.view.isUserInteractionEnabled = false
        voiceHoldHost.view.isHidden = true
        addChild(voiceHoldHost)
        view.addSubview(voiceHoldHost.view)
        voiceHoldHost.didMove(toParent: self)

        voiceBarHost = UIHostingController(rootView: VoiceDraftCard(
            state: voiceState,
            engine: voiceEngine,
            onConfirm: { [weak self] text in self?.sendVoiceText(text) },
            onClose: { [weak self] in self?.closeVoiceInput() },
            onLayoutChange: { [weak self] in
                DispatchQueue.main.async { self?.view.setNeedsLayout() }
            }
        ))
        voiceBarHost.safeAreaRegions = []
        voiceBarHost.view.backgroundColor = .clear
        voiceBarContainer.backgroundColor = .clear
        voiceBarContainer.isHidden = true
        addChild(voiceBarHost)
        voiceBarContainer.addSubview(voiceBarHost.view)
        view.addSubview(voiceBarContainer)
        voiceBarHost.didMove(toParent: self)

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
        closeVoiceInput()
        displaySwipe.cleanup()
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
        if session.cameraOn || session.phase != .live {
            closeVoiceInput()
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
        _ = session.overheatAlertActive
        view.setNeedsLayout()
    }

    private func gameChanged() {
        let l = session.os.isPhone ? nil : app.games.active(session.code)
        game.apply(l)
        gestures.lookGain = l.map { CGFloat($0.lookSpeed) }
    }

    func updateOverlay() {
        let live = session.phase == .live
        let hide = live && ui.hasVideo
        overlayHost.view.isHidden = hide
        menuButton.isHidden = !live || menuContainer != nil
        displayBarContainer.isHidden = !live || session.stageDisplays.count <= 1 || menuContainer != nil
        updateCursorLayer()
    }

    var keyboardActive: Bool {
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
        displaySwipe.layoutBackdrop(in: b)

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
        let showVoiceHold = voiceState.mode == .holding && session.phase == .live && !session.viewOnly && !session.cameraOn && menuContainer == nil
        voiceHoldHost.view.isHidden = !showVoiceHold
        if showVoiceHold {
            voiceHoldHost.view.frame = b
            view.bringSubviewToFront(voiceHoldHost.view)
            view.bringSubviewToFront(menuButton)
        }
        let showVoiceDraft = voiceState.mode == .draft && session.phase == .live && !session.viewOnly && !session.cameraOn && menuContainer == nil
        voiceBarContainer.isHidden = !showVoiceDraft
        if showVoiceDraft {
            let maxW = min(max(b.width - safe.left - safe.right - 32, 260), 360)
            let fit = voiceBarHost.sizeThatFits(in: CGSize(width: maxW, height: 220))
            let barH = min(max(fit.height, 96), 210)
            let bottomLift = voiceKeyboardHeight > 0 ? (voiceKeyboardHeight + 8) : (max(safe.bottom, 10) + 10)
            let vy = max(safe.top + 44, b.height - bottomLift - barH)
            voiceBarContainer.frame = CGRect(x: (b.width - maxW) / 2, y: vy, width: maxW, height: barH)
            voiceBarHost.view.frame = voiceBarContainer.bounds
            view.bringSubviewToFront(voiceBarContainer)
        }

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
           !voiceBarVisible,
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
    func updateCursorLayer() {
        let c = session.cursor
        let mouse = hoverPoint != nil
        let show = session.phase == .live && !session.os.isPhone && !session.cameraOn && !relative && c.visible
            && menuContainer == nil && presentedViewController == nil
            && !displaySwipe.isActive && !displaySwipe.hasOutgoingOverlay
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
            if voiceState.mode == .draft && voiceKeyboardHeight > 0 {
                view.endEditing(true)
                return
            }
            guard !voiceBarVisible, !session.viewOnly, !session.cameraOn, menuContainer == nil, presentedViewController == nil,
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

    // ───────────────────────────── 类 macOS Spaces 多屏切换委托 ─────────────────────────────

    var swipeContainerView: UIView { view }
    var swipeVideoView: VideoView { video }
    var swipeSession: RemoteSession { session }
    var swipeContentRect: CGRect { contentRect }
    func swipeFittedRect(for aspectSize: CGSize?) -> CGRect { fittedRect(for: aspectSize) }
    func swipeUpdateCursor() { updateCursorLayer() }
    func swipeBringChromeToFront() {
        view.bringSubviewToFront(displayBarContainer)
        view.bringSubviewToFront(displayHudHost.view)
        view.bringSubviewToFront(bannerHost.view)
        view.bringSubviewToFront(menuButton)
    }

    func displaySwipeBegan() { displaySwipe.began() }
    func displaySwipeChanged(_ dx: CGFloat) { displaySwipe.changed(dx) }
    func displaySwipeEnded(_ dx: CGFloat, velocityX: CGFloat) { displaySwipe.ended(dx, velocityX: velocityX) }
    func displaySwipeCancelled() { displaySwipe.cancelled() }
    func switchDisplayAnimated(to targetIndex: Int) { displaySwipe.switchDisplayAnimated(to: targetIndex) }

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
            closeVoiceInput()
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
        if h > 0 && !keyboardActive {
            // 微信式原地改字：语音条内部 TextField 弹起键盘时，只平滑抬高语音条本身，绝不唤起远程 KeyBar
            if voiceBarVisible {
                voiceKeyboardHeight = h
                let duration = (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
                let curveRaw = (n.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
                let options = UIView.AnimationOptions(rawValue: (curveRaw << 16) | UIView.AnimationOptions.beginFromCurrentState.rawValue)
                UIView.animate(withDuration: duration, delay: 0, options: options) {
                    self.view.setNeedsLayout()
                    self.view.layoutIfNeeded()
                }
            }
            return
        }
        if h == 0 && voiceKeyboardHeight > 0 {
            voiceKeyboardHeight = 0
            let duration = (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
            let curveRaw = (n.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
            let options = UIView.AnimationOptions(rawValue: (curveRaw << 16) | UIView.AnimationOptions.beginFromCurrentState.rawValue)
            UIView.animate(withDuration: duration, delay: 0, options: options) {
                self.view.setNeedsLayout()
                self.view.layoutIfNeeded()
            }
        }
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

    func releaseKeys() {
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
        closeVoiceInput()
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
}
