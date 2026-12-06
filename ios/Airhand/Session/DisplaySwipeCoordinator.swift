import SwiftUI
import UIKit

/// 类 macOS Spaces 交互式双指跟手切屏与顶部胶囊平滑切屏协调器（支持物理屏与 📷 远程摄像头槽位统一切换）
final class DisplaySwipeCoordinator {
    protocol Host: AnyObject {
        var swipeContainerView: UIView { get }
        var swipeVideoView: VideoView { get }
        var swipeSession: RemoteSession { get }
        var swipeContentRect: CGRect { get }
        func swipeFittedRect(for aspectSize: CGSize?) -> CGRect
        func swipeBringChromeToFront()
        func swipeUpdateCursor()
    }

    private static let displaySwipeGap: CGFloat = 20

    weak var host: Host?
    private var displaySnapshots: [Int: UIImage] = [:]
    private(set) var isActive = false
    private(set) var hasOutgoingOverlay = false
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

    init(host: Host) {
        self.host = host
    }

    func layoutBackdrop(in bounds: CGRect) {
        swipeBackdropView?.frame = bounds
    }

    private func captureCurrentDisplaySnapshot() -> UIImage? {
        guard let host else { return nil }
        let key = host.swipeSession.activeStageIndex
        guard let cg = host.swipeSession.decoder.snapshotImage() else { return displaySnapshots[key] }
        let img = UIImage(cgImage: cg)
        displaySnapshots[key] = img
        return img
    }

    private func neighborDisplay(step: Int) -> (display: DisplayInfo, order: Int, total: Int)? {
        guard let host else { return nil }
        let list = host.swipeSession.stageDisplays
        guard list.count > 1 else { return nil }
        let pos = list.firstIndex { $0.index == host.swipeSession.activeStageIndex } ?? 0
        let next = (pos + step % list.count + list.count) % list.count
        return (list[next], next + 1, list.count)
    }

    private func displaySwipeStride(for target: DisplayInfo?) -> CGFloat {
        guard let host else { return 320 }
        let bw = max(host.swipeContainerView.bounds.width, 1)
        let curRect = host.swipeFittedRect(for: nil).integral
        let dstAspect = target.flatMap { ($0.width > 0 && $0.height > 0) ? CGSize(width: $0.width, height: $0.height) : nil }
        let dstRect = host.swipeFittedRect(for: dstAspect).integral
        let minEdge = min(curRect.minX, dstRect.minX)
        return max(bw - minEdge + 16, curRect.width + Self.displaySwipeGap)
    }

    func cleanup() {
        swipeAnimator?.stopAnimation(true)
        swipeAnimator = nil
        host?.swipeSession.decoder.cancelExpectedDisplayFrame()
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
        hasOutgoingOverlay = false
    }

    /// 生成目标屏幕的桌面预览视图（优先展示上次访问的真实画面快照；首次访问展示精致曜石空间卡片）
    private func makeDisplayPreviewCard(for display: DisplayInfo, order: Int, total: Int, showBadge: Bool) -> UIView {
        guard let host else { return UIView() }
        let container = UIView(frame: host.swipeContainerView.bounds)
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false

        let aspect = (display.width > 0 && display.height > 0)
            ? CGSize(width: display.width, height: display.height)
            : host.swipeSession.videoSize
        let screenRect = host.swipeFittedRect(for: aspect).integral

        let card = UIView(frame: screenRect)
        card.tag = 9001
        card.clipsToBounds = true
        card.layer.cornerRadius = 14
        card.layer.cornerCurve = .continuous
        card.backgroundColor = UIColor(DesignTokens.Surface.card)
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
                UIColor(DesignTokens.Surface.keyAccent).cgColor,
                UIColor(DesignTokens.Surface.chrome).cgColor,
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
        wrap.backgroundColor = UIColor(DesignTokens.Surface.chrome).withAlphaComponent(0.86)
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

    func began() {
        guard let host, host.swipeSession.stageDisplays.count > 1, host.swipeSession.phase == .live else { return }
        cleanup()
        _ = captureCurrentDisplaySnapshot()
        isActive = true
        host.swipeVideoView.clipsToBounds = true
        host.swipeVideoView.layer.cornerCurve = .continuous
        host.swipeUpdateCursor()
    }

    func changed(_ dx: CGFloat) {
        guard isActive, let host else { return }
        let step = dx < 0 ? 1 : (dx > 0 ? -1 : 0)

        if step != 0 && (step != swipePreviewStep || swipePreviewContainer == nil) {
            swipePreviewContainer?.removeFromSuperview()
            swipePreviewContainer = nil
            swipePreviewStep = step
            if let info = neighborDisplay(step: step) {
                swipePreviewTarget = info.display
                UIView.performWithoutAnimation {
                    let preview = makeDisplayPreviewCard(for: info.display, order: info.order, total: info.total, showBadge: true)
                    host.swipeContainerView.insertSubview(preview, aboveSubview: host.swipeVideoView)
                    preview.layoutIfNeeded()
                    swipePreviewContainer = preview
                }
            }
        }

        let stride = displaySwipeStride(for: swipePreviewTarget)
        let clamped = min(max(dx, -stride), stride)
        let p = min(abs(clamped) / 44, 1)

        host.swipeVideoView.transform = CGAffineTransform(translationX: clamped, y: 0)
        host.swipeVideoView.layer.cornerRadius = 14 * p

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

    func ended(_ dx: CGFloat, velocityX: CGFloat) {
        guard isActive, let host else { return }
        isActive = false

        let view = host.swipeContainerView
        let video = host.swipeVideoView
        let w = max(view.bounds.width, 1)
        let step = swipePreviewStep
        let stride = displaySwipeStride(for: swipePreviewTarget)
        let forwardVel = (step > 0 ? -velocityX : velocityX)
        let progress = abs(dx) / max(stride, 1)

        let shouldCommit: Bool
        if step == 0 || swipePreviewTarget == nil {
            shouldCommit = false
        } else if forwardVel < -260 {
            shouldCommit = false
        } else {
            shouldCommit = progress >= 0.24 || (abs(dx) / w >= 0.22) || (forwardVel > 340 && abs(dx) > 18)
        }

        guard shouldCommit, let target = swipePreviewTarget, let preview = swipePreviewContainer else {
            snapBack(step: step, dx: dx, velocityX: velocityX)
            return
        }

        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.75)
        let outgoingImage = captureCurrentDisplaySnapshot()
        let outgoingFrame = host.swipeContentRect.integral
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
            video.transform = .identity
            video.layer.cornerRadius = 0
        }
        swipeBackdropView = backdrop
        swipeOutgoingView = outgoingView
        hasOutgoingOverlay = true
        swipePreviewContainer = nil
        swipeHandoffView = preview
        swipeTargetIndex = target.index
        swipeSlideDone = false
        swipeFrameArrived = false

        host.swipeSession.decoder.expectNewDisplayFrame { [weak self] in
            self?.handleNewDisplayFrameReady(for: target.index)
        }
        host.swipeSession.selectStageDisplay(target.index)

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
                self.hasOutgoingOverlay = false
            }
            self.swipeSlideDone = true
            self.tryFinishDisplayHandoff()
        }
        swipeAnimator = anim
        anim.startAnimation()
    }

    func cancelled() {
        guard isActive, let host else { return }
        isActive = false
        snapBack(step: swipePreviewStep, dx: host.swipeVideoView.transform.tx, velocityX: 0)
    }

    private func snapBack(step: Int, dx: CGFloat, velocityX: CGFloat) {
        guard let host else { return }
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
            host.swipeVideoView.transform = .identity
            host.swipeVideoView.layer.cornerRadius = 0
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
            self.host?.swipeUpdateCursor()
        }
    }

    private func handleNewDisplayFrameReady(for targetIndex: Int) {
        guard swipeTargetIndex == targetIndex, let host else { return }
        if let cg = host.swipeSession.decoder.snapshotImage() {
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
        swipeBackdropView?.removeFromSuperview()
        swipeBackdropView = nil
        guard let handoff = swipeHandoffView else {
            host?.swipeUpdateCursor()
            return
        }
        swipeHandoffView = nil
        UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            handoff.alpha = 0
        } completion: { [weak self] _ in
            handoff.removeFromSuperview()
            self?.host?.swipeUpdateCursor()
        }
    }

    /// 点击顶部微缩多屏胶囊：纯黑隔断底图 + 预先无动画完成 AutoLayout + 临界阻尼空间滑移
    func switchDisplayAnimated(to targetIndex: Int) {
        guard let host else { return }
        let session = host.swipeSession
        guard targetIndex != session.activeStageIndex, session.phase == .live else { return }
        let list = session.stageDisplays
        guard let curIdx = list.firstIndex(where: { $0.index == session.activeStageIndex }),
              let dstIdx = list.firstIndex(where: { $0.index == targetIndex }) else {
            session.selectStageDisplay(targetIndex)
            return
        }
        cleanup()
        let step = dstIdx > curIdx ? 1 : -1
        let target = list[dstIdx]
        let stride = displaySwipeStride(for: target)
        let view = host.swipeContainerView
        let video = host.swipeVideoView

        let outgoingImage = captureCurrentDisplaySnapshot()
        let backdrop = UIView(frame: view.bounds)
        backdrop.backgroundColor = .black
        backdrop.isUserInteractionEnabled = false

        let outgoingView = UIImageView(frame: host.swipeContentRect.integral)
        outgoingView.image = outgoingImage
        outgoingView.contentMode = .scaleToFill
        outgoingView.backgroundColor = .black
        outgoingView.clipsToBounds = true
        outgoingView.layer.cornerRadius = 0
        outgoingView.layer.cornerCurve = .continuous

        let preview = makeDisplayPreviewCard(for: target, order: dstIdx + 1, total: list.count, showBadge: false)

        UIView.performWithoutAnimation {
            view.insertSubview(backdrop, aboveSubview: video)
            view.insertSubview(outgoingView, aboveSubview: backdrop)
            view.insertSubview(preview, aboveSubview: outgoingView)
            preview.layoutIfNeeded()
            preview.transform = CGAffineTransform(translationX: step > 0 ? stride : -stride, y: 0).scaledBy(x: 0.965, y: 0.965)
            preview.alpha = 0.88
            host.swipeBringChromeToFront()
        }

        swipeBackdropView = backdrop
        swipeOutgoingView = outgoingView
        hasOutgoingOverlay = true
        swipeHandoffView = preview
        swipeTargetIndex = targetIndex
        swipeSlideDone = false
        swipeFrameArrived = false
        host.swipeUpdateCursor()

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
                self.hasOutgoingOverlay = false
            }
            self.swipeSlideDone = true
            self.tryFinishDisplayHandoff()
        }
        swipeAnimator = anim
        anim.startAnimation()
    }
}
