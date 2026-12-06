import Observation
import SwiftUI
import UIKit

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

/// 触摸隔离容器：吞掉未消费的 UIKit 触摸（例如在 SwiftUI 浮条上长按或点空白处），严禁冒泡到下层 SessionCanvas 误触发远程点击或弹起键盘
final class TouchBlockingContainerView: UIView {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

/// 悬浮球按住说话（路线 A：微信式松手决策）时的实时滑动意图
enum VoiceHoldIntent: Equatable {
    case send
    case edit
    case cancel
}

/// 曜石悬浮球（松手自动吸附左右边缘，静置 2.8s 柔和降透明防挡画面）：
/// 轻点打开菜单，双击极速截图批注，按住不放直接语音输入（松手发送 / 往内滑改字 / 往上滑取消）
final class FloatingMenuButton: UIView {
    var onTap: () -> Void = {}
    var onDoubleTap: () -> Void = {}
    var onLongPress: () -> Void = {}
    var onVoiceHoldBegan: (CGPoint, Bool) -> Void = { _, _ in }
    var onVoiceHoldChanged: (VoiceHoldIntent) -> Void = { _ in }
    var onVoiceHoldEnded: (VoiceHoldIntent) -> Void = { _ in }
    private let icon = UIImageView(image: UIImage(systemName: "circle.grid.2x2.fill"))
    private let ringLayer = CAGradientLayer()
    private let ringMask = CAShapeLayer()
    private let coreLayer = CALayer()
    private var right = UserDefaults.standard.object(forKey: "menu.right") as? Bool ?? true
    private var yFraction = UserDefaults.standard.object(forKey: "menu.y") as? CGFloat ?? 0.42
    private var area: CGRect = .zero
    private var dragging = false
    private var longFired = false
    private var holdIntent: VoiceHoldIntent = .send
    private var secondTapActive = false
    private var longWork: DispatchWorkItem?
    private var tapWork: DispatchWorkItem?
    private var idleWork: DispatchWorkItem?
    private var grab = CGPoint.zero
    private var touchStart = CGPoint.zero
    private let selectionHaptic = UISelectionFeedbackGenerator()
    static let size: CGFloat = 46

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.size, height: Self.size))

        coreLayer.backgroundColor = UIColor(DesignTokens.Surface.chrome).withAlphaComponent(0.90).cgColor
        coreLayer.cornerRadius = Self.size / 2
        layer.addSublayer(coreLayer)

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
            pending.cancel()
            tapWork = nil
            secondTapActive = true
        } else {
            secondTapActive = false
            let w = DispatchWorkItem { [weak self] in
                guard let self, !self.dragging else { return }
                self.longFired = true
                self.holdIntent = .send
                self.selectionHaptic.prepare()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                self.pulseRing()
                UIView.animate(withDuration: 0.16, delay: 0, usingSpringWithDamping: 0.65, initialSpringVelocity: 0.5, options: [.allowUserInteraction, .beginFromCurrentState]) {
                    self.transform = CGAffineTransform(scaleX: 1.14, y: 1.14)
                }
                self.onLongPress()
                self.onVoiceHoldBegan(self.center, self.right)
            }
            longWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: w)
        }
        UIView.animate(withDuration: 0.14, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = CGAffineTransform(scaleX: 0.91, y: 0.91)
            self.alpha = 1
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let sv = superview else { return }
        let p = t.location(in: sv)
        if longFired {
            // 按住说话态：手指移动转为微信式滑向意图（上滑取消 / 往屏幕内侧滑改字 / 原地松手直发）
            let dx = p.x - touchStart.x
            let dy = p.y - touchStart.y
            let next: VoiceHoldIntent
            if dy < -52 {
                next = .cancel
            } else if (right && dx < -42) || (!right && dx > 42) {
                next = .edit
            } else {
                next = .send
            }
            if next != holdIntent {
                holdIntent = next
                selectionHaptic.selectionChanged()
                onVoiceHoldChanged(next)
            }
            return
        }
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
            let finalIntent = holdIntent
            longFired = false
            holdIntent = .send
            onVoiceHoldEnded(finalIntent)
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
        let wasHolding = longFired
        dragging = false
        longFired = false
        holdIntent = .send
        secondTapActive = false
        transform = .identity
        layoutIn(area)
        scheduleIdleDim()
        if wasHolding {
            onVoiceHoldEnded(.cancel)
        }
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
