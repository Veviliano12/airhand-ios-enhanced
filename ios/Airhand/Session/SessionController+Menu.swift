import SwiftUI
import UIKit

/// 会话菜单抽屉（横屏浮空曜石抽屉 / 竖屏原生半屏 Sheet）、截图编辑器与系统辅助弹窗
extension SessionController {
    var isLandscape: Bool { view.bounds.width > view.bounds.height }

    /// 灵动岛是否位于横屏右侧（iOS landscapeLeft 时顶部听筒/灵动岛在右侧，landscapeRight 时在左侧）
    var isDynamicIslandOnRight: Bool {
        view.safeAreaInsets.right > 20 && view.window?.windowScene?.interfaceOrientation == .landscapeLeft
    }

    func menuDrawerFrame(in bounds: CGRect) -> CGRect {
        if bounds.width > bounds.height {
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
    func applyDrawerSafeAreaOverride(host: UIHostingController<SessionMenu>, drawerFrame: CGRect, in bounds: CGRect) {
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

    func openMenu() {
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
            voice: { [weak self] in self?.dismissThen { self?.openVoiceInput() } },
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

        if !landscape {
            let menu = SessionMenu(app: app, session: session, ui: ui, actions: actions, isDrawer: false)
            let host = UIHostingController(rootView: menu)
            host.view.backgroundColor = UIColor(Theme.bg)
            host.overrideUserInterfaceStyle = .dark
            if let sheet = host.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
                sheet.prefersScrollingExpandsWhenScrolledToEdge = true
                sheet.preferredCornerRadius = DesignTokens.Radius.drawer
            }
            host.presentationController?.delegate = self
            present(host, animated: true) { [weak self] in
                self?.updateCursorLayer()
            }
            updateCursorLayer()
            return
        }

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
        drawer.layer.cornerRadius = DesignTokens.Radius.drawer
        drawer.layer.cornerCurve = .continuous
        drawer.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        drawer.layer.borderWidth = 1 / UIScreen.main.scale
        drawer.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        drawer.layer.shadowColor = UIColor.black.cgColor
        drawer.layer.shadowOpacity = 0.55
        drawer.layer.shadowRadius = 26
        drawer.layer.shadowOffset = CGSize(width: -6, height: 4)

        let host = UIHostingController(rootView: menu)
        host.safeAreaRegions = []
        host.view.insetsLayoutMarginsFromSafeArea = false
        applyDrawerSafeAreaOverride(host: host, drawerFrame: drawerFrame, in: b)
        host.view.backgroundColor = UIColor(Theme.bg)
        host.overrideUserInterfaceStyle = .dark
        host.view.frame = drawer.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.layer.cornerRadius = DesignTokens.Radius.drawer
        host.view.layer.cornerCurve = .continuous
        host.view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        host.view.clipsToBounds = true
        addChild(host)
        drawer.addSubview(host.view)
        host.didMove(toParent: self)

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

    @objc func handleMenuBackdropTap() {
        closeMenu()
    }

    @objc func handleMenuPan(_ g: UIPanGestureRecognizer) {
        guard let container = menuContainer, let backdrop = menuBackdrop, let drawer = menuDrawer else { return }
        let width = max(drawer.bounds.width, 1)
        let rawTx = g.translation(in: container).x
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

    func closeMenu(animated: Bool = true, completion: (() -> Void)? = nil) {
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

    func dismissThen(_ f: @escaping () -> Void) {
        if menuContainer != nil || presentedViewController != nil {
            closeMenu(animated: true, completion: f)
        } else {
            f()
        }
    }

    /// 双击悬浮球或点击菜单「截图批注」：0 延迟定格当前高清画面，手指直接裁剪/画圈/箭头并一键智能复制/粘贴
    func openScreenshotEditor() {
        guard session.phase == .live, !session.viewOnly, presentedViewController == nil else { return }
        if menuContainer != nil { closeMenu(animated: false) }
        if keyboardActive { setKeyboard(false) }
        closeVoiceInput()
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

    func pickFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = filePickerDelegate
        present(picker, animated: true)
    }

    func editGame(_ layout: GameLayout) {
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

    func showTips() {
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

    func close() {
        closeVoiceInput()
        game.releaseAll()
        releaseKeys()
        app.closeSession()
    }

    // ───────────────────────────── 路线 A：按住说话与微信式编辑确认 ─────────────────────────────

    /// 按住悬浮球立即进入说话态（顶部弹性声波气泡 + 悬浮球旁双卫星目标，绝不挡底部输入框）
    func voiceHoldBegan(anchor: CGPoint, onRight: Bool) {
        guard session.phase == .live, !session.viewOnly, !session.cameraOn else { return }
        if menuContainer != nil { closeMenu(animated: false) }
        if keyboardActive { setKeyboard(false) }
        if session.micOn {
            session.setMic(false)
            app.show(L.t("voice_mic_paused_toast"))
        }
        voiceState.anchorPoint = anchor
        voiceState.anchorOnRight = onRight
        voiceState.holdIntent = .send
        voiceState.mode = .holding
        view.setNeedsLayout()
        view.layoutIfNeeded()
        voiceEngine.start()
    }

    /// 松手即决策（原地松手直发 / 内滑进编辑并一步到位弹键盘 / 上滑取消）
    func voiceHoldEnded(_ intent: VoiceHoldIntent) {
        guard voiceState.mode == .holding else { return }
        switch intent {
        case .cancel:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            closeVoiceInput()
        case .edit:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            voiceEngine.finishToDraft()
            voiceState.mode = .draft
            voiceState.editFocusToken = UUID()
            view.setNeedsLayout()
            view.layoutIfNeeded()
        case .send:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            voiceState.mode = .hidden
            view.setNeedsLayout()
            voiceEngine.finishForSend { [weak self] finalText in
                guard let self else { return }
                if finalText.isEmpty {
                    self.app.show(L.t("voice_empty_toast"))
                } else {
                    self.sendVoiceText(finalText)
                }
            }
        }
    }

    /// 菜单「语音输入」或键盘栏麦克风键：打开卡片并开始聆听
    func openVoiceInput() {
        guard session.phase == .live, !session.viewOnly, !session.cameraOn else { return }
        if menuContainer != nil { closeMenu(animated: false) }
        if keyboardActive { setKeyboard(false) }
        if session.micOn {
            session.setMic(false)
            app.show(L.t("voice_mic_paused_toast"))
        }
        voiceState.mode = .draft
        view.setNeedsLayout()
        view.layoutIfNeeded()
        voiceEngine.start()
    }

    func closeVoiceInput() {
        voiceEngine.stop(clearText: true)
        if voiceKeyboardHeight > 0 {
            voiceKeyboardHeight = 0
            view.endEditing(true)
            becomeFirstResponder()
        }
        guard voiceState.mode != .hidden else { return }
        voiceState.mode = .hidden
        voiceState.holdIntent = .send
        view.setNeedsLayout()
    }

    func sendVoiceText(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        // 永远同步写入 Mac 与本机剪贴板，绝不丢字；若当前已聚焦 Mac 输入框则直接输入，未聚焦则稳稳留在剪贴板随时 ⌘V 粘贴
        UIPasteboard.general.string = clean
        session.sendClipboard(clean)
        let inputFocused = textInputActivated || cursorIsTextInput
        if inputFocused {
            session.typeText(clean)
            app.show(L.t("voice_sent_toast"))
        } else {
            app.show(L.t("voice_copied_toast"))
        }
        closeVoiceInput()
    }
}
