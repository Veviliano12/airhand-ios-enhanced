import SwiftUI
import UIKit

/// 路线 A（微信按住说话 + 松手即决策 + 滑动改字草稿）统一状态模型
@Observable
final class VoiceOverlayState {
    enum Mode: Equatable {
        case hidden
        case holding
        case draft
    }

    var mode: Mode = .hidden
    var holdIntent: VoiceHoldIntent = .send
    var anchorPoint: CGPoint = .zero
    var anchorOnRight: Bool = true
    /// 每次进入改字编辑态递增，确保即使连续两次进编辑也能可靠触发一步到位自动聚焦弹键盘
    var editFocusToken = UUID()
}

/// 路线 A 态 1：按住悬浮球说话时的全屏非阻塞视觉层
/// - 顶部胶囊宽度严格跟随实时文字自然弹性生长（像灵动岛/微信气泡），绝不写死满宽
/// - 说话出字后零说教文案，仅呈现流体声波 + 纯净文字；滑动命中卫星浮标时主次分明
struct VoiceHoldOverlay: View {
    @Bindable var state: VoiceOverlayState
    @Bindable var engine: VoiceInputEngine

    var body: some View {
        GeometryReader { geo in
            if state.mode == .holding {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.16)
                        .ignoresSafeArea()

                    topVoiceBubble
                        .padding(.top, max(geo.safeAreaInsets.top, 12) + 34)
                        .padding(.horizontal, 20)
                        .transition(.move(edge: .top).combined(with: .opacity))

                    satelliteTargets(in: geo.size, safe: geo.safeAreaInsets)
                        .transition(.scale(scale: 0.78).combined(with: .opacity))
                }
                .animation(.spring(response: 0.24, dampingFraction: 0.82), value: state.holdIntent)
            }
        }
        .allowsHitTesting(false)
        .preferredColorScheme(.dark)
    }

    private var rimStroke: AnyShapeStyle {
        switch state.holdIntent {
        case .cancel: return AnyShapeStyle(Theme.bad.opacity(0.78))
        case .edit: return AnyShapeStyle(Theme.gradient.opacity(0.85))
        case .send: return AnyShapeStyle(Theme.gradient.opacity(0.42 + Double(engine.audioLevel) * 0.45))
        }
    }

    private var topVoiceBubble: some View {
        let hasText = !engine.transcript.isEmpty
        let multiLine = engine.transcript.count > 18 || engine.transcript.contains("\n")
        let radius: CGFloat = multiLine ? DesignTokens.Radius.xl : DesignTokens.Radius.pill

        return HStack(alignment: multiLine ? .top : .center, spacing: 10) {
            VoiceWaveformBars(levels: engine.waveLevels, active: engine.isRecording, danger: state.holdIntent == .cancel)
                .padding(.top, multiLine ? 2 : 0)

            if hasText {
                Text(engine.transcript)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else if engine.permissionDenied {
                Text(L.t("voice_permission_needed"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.warn)
                    .fixedSize()
            } else if let err = engine.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.warn)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L.t("voice_listening"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.sub)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, multiLine ? 10 : 9)
        // 关键：background 必须放在 frame(maxWidth:) 里面！这样玻璃胶囊紧贴 HStack 真实文字宽度，从 110pt 紧凑药丸随字数丝滑长到 340pt 上限
        .background {
            ObsidianGlass(cornerRadius: radius, opacity: 0.93)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(rimStroke, lineWidth: 1.0)
                )
        }
        .shadow(
            color: (state.holdIntent == .cancel ? Theme.bad : Theme.c2).opacity(0.22 + Double(engine.audioLevel) * 0.2),
            radius: 18,
            y: 6
        )
        .frame(maxWidth: 340)
        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: engine.transcript)
    }

    @ViewBuilder
    private func satelliteTargets(in size: CGSize, safe: EdgeInsets) -> some View {
        let ax = state.anchorPoint.x
        let ay = state.anchorPoint.y
        let dirX: CGFloat = state.anchorOnRight ? -1 : 1

        let cancelX = min(max(ax, safe.leading + 36), size.width - safe.trailing - 36)
        let cancelY = max(safe.top + 96, ay - 78)

        let editX = min(max(ax + dirX * 82, safe.leading + 44), size.width - safe.trailing - 44)
        let editY = min(max(ay - 4, safe.top + 96), size.height - safe.bottom - 44)

        let cancelActive = state.holdIntent == .cancel
        let editActive = state.holdIntent == .edit

        satellitePill(
            icon: "xmark",
            label: L.t("voice_target_cancel"),
            active: cancelActive,
            dimmed: editActive,
            activeFill: AnyShapeStyle(Theme.bad),
            activeGlow: Theme.bad
        )
        .position(x: cancelX, y: cancelY)

        satellitePill(
            icon: "pencil",
            label: L.t("voice_target_edit"),
            active: editActive,
            dimmed: cancelActive,
            activeFill: AnyShapeStyle(Theme.gradient),
            activeGlow: Theme.c2
        )
        .position(x: editX, y: editY)
    }

    private func satellitePill(icon: String, label: String, active: Bool, dimmed: Bool, activeFill: AnyShapeStyle, activeGlow: Color) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(active ? activeFill : AnyShapeStyle(DesignTokens.Surface.chrome.opacity(0.92)))
                    .frame(width: 46, height: 46)
                    .overlay(
                        Circle().stroke(active ? Color.white.opacity(0.42) : DesignTokens.Stroke.medium, lineWidth: active ? 1.2 : 0.7)
                    )
                    .shadow(color: active ? activeGlow.opacity(0.55) : .black.opacity(0.38), radius: active ? 14 : 8, y: 3)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(active ? .white : Color.white.opacity(0.84))
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(active ? .white : Color.white.opacity(0.78))
                .shadow(color: .black.opacity(0.75), radius: 3, y: 1)
        }
        .scaleEffect(active ? 1.18 : 1.0)
        .opacity(dimmed ? 0.45 : 1.0)
    }
}

/// 路线 A 态 2：微信同款纯净「文字编辑确认卡」
/// - 进入编辑态一步到位自动激活输入框并弹起系统键盘，卡片自动抬升贴在键盘正上方
/// - 底部只有极简左「×」与右「确认 ✓」，零多余录音按钮干扰
struct VoiceDraftCard: View {
    @Bindable var state: VoiceOverlayState
    @Bindable var engine: VoiceInputEngine
    let onConfirm: (String) -> Void
    let onClose: () -> Void
    var onLayoutChange: () -> Void = {}

    @FocusState private var isEditing: Bool

    private var trimmedText: String {
        engine.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if engine.permissionDenied {
                HStack(spacing: 10) {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.warn)
                    Text(L.t("voice_permission_needed"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.warn)
                    Spacer()
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text(L.t("voice_open_settings"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(Theme.gradient, in: Capsule())
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.94))
                    ObsidianCircleButton(icon: "xmark", size: 28, iconSize: 10.5, tint: Color.white.opacity(0.72), accessibilityLabelText: L.t("close")) {
                        isEditing = false
                        onClose()
                    }
                }
            } else {
                ZStack(alignment: .trailing) {
                    TextField(
                        L.t(engine.isFinalizing ? "voice_finalizing" : "voice_edit_placeholder"),
                        text: $engine.transcript,
                        axis: .vertical
                    )
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .tint(DesignTokens.Semantic.cyanGlow)
                    .lineLimit(1...4)
                    .focused($isEditing)
                    .submitLabel(.done)
                    .onSubmit { triggerConfirm() }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)

                    if engine.isFinalizing && engine.transcript.isEmpty {
                        ProgressView()
                            .controlSize(.small)
                            .tint(DesignTokens.Semantic.cyanGlow)
                            .padding(.trailing, 12)
                    }
                }
                .background(DesignTokens.Surface.input.opacity(0.92), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                        .stroke(
                            isEditing ? DesignTokens.Semantic.cyanGlow.opacity(0.48) : DesignTokens.Stroke.hairline,
                            lineWidth: 0.75
                        )
                )

                HStack {
                    ObsidianCircleButton(
                        icon: "xmark",
                        size: 30,
                        iconSize: 11,
                        tint: Color.white.opacity(0.72),
                        accessibilityLabelText: L.t("close")
                    ) {
                        isEditing = false
                        onClose()
                    }

                    if engine.isRecording {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            engine.finishToDraft()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                isEditing = true
                            }
                        } label: {
                            HStack(spacing: 6) {
                                VoiceWaveformBars(levels: engine.waveLevels, active: true, danger: false)
                                Text(L.t("voice_stop_btn"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DesignTokens.Semantic.cyanGlow)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(Theme.c2.opacity(0.18)))
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.94))
                    }

                    Spacer()

                    let enabled = !trimmedText.isEmpty
                    Button {
                        triggerConfirm()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11.5, weight: .bold))
                            Text(L.t("voice_confirm"))
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundStyle(enabled ? .white : Theme.faint)
                        .padding(.horizontal, 15)
                        .frame(height: 30)
                        .background {
                            if enabled {
                                Capsule().fill(Theme.gradient)
                            } else {
                                Capsule().fill(Color.white.opacity(0.08))
                            }
                        }
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.94))
                    .disabled(!enabled)
                }
            }
        }
        .padding(12)
        .background {
            ObsidianGlass(cornerRadius: DesignTokens.Radius.xl, opacity: 0.95)
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.xl, style: .continuous)
                        .stroke(DesignTokens.Stroke.subtle, lineWidth: 0.8)
                )
        }
        .shadow(color: .black.opacity(0.48), radius: 18, y: 6)
        .onChange(of: state.editFocusToken) { _, _ in
            // 滑向「改字」进入编辑态：一步到位直接激活输入框并弹出系统键盘
            guard state.mode == .draft, !engine.isRecording, !engine.permissionDenied else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                if state.mode == .draft && !engine.isRecording {
                    isEditing = true
                }
            }
        }
        .onChange(of: state.mode) { _, newMode in
            if newMode != .draft {
                isEditing = false
            }
        }
        .onChange(of: engine.transcript) { _, _ in onLayoutChange() }
        .onChange(of: engine.isFinalizing) { _, _ in onLayoutChange() }
        .onChange(of: isEditing) { _, editing in
            if editing && engine.isRecording {
                engine.finishToDraft()
            }
            onLayoutChange()
        }
        .preferredColorScheme(.dark)
    }

    private func triggerConfirm() {
        let text = trimmedText
        guard !text.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        isEditing = false
        onConfirm(text)
    }
}

/// 复用的 7 柱流体实时声波组件（Typeless / Wispr Flow 风格）
private struct VoiceWaveformBars: View {
    let levels: [CGFloat]
    let active: Bool
    let danger: Bool

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<levels.count, id: \.self) { idx in
                let h: CGFloat = active ? max(4, levels[idx] * 18) : 4
                Capsule()
                    .fill(
                        active
                            ? (danger
                                ? AnyShapeStyle(Theme.bad)
                                : AnyShapeStyle(
                                    LinearGradient(
                                        colors: [DesignTokens.Semantic.cyanGlow, .white],
                                        startPoint: .bottom,
                                        endPoint: .top
                                    )
                                ))
                            : AnyShapeStyle(Color.white.opacity(0.3))
                    )
                    .frame(width: 2.5, height: h)
                    .animation(.interpolatingSpring(stiffness: 320, damping: 24), value: levels[idx])
            }
        }
        .frame(width: 34, height: 22)
    }
}
