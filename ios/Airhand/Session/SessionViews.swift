import SwiftUI
import UIKit

/// 画面还没来、断线重连、对方离线、会话结束时盖在画面上的那一层
struct SessionOverlay: View {
    let session: RemoteSession
    let ui: SessionUIState
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(session.phase == .live ? 0.35 : 0.8).ignoresSafeArea()
            VStack(spacing: 18) {
                switch session.phase {
                case .connecting:
                    spinner(L.t("session_connecting", session.hostName))
                    button(L.t("cancel"), close)
                case .live:
                    spinner(L.t("session_waiting_video"))
                case .reconnecting:
                    spinner(L.t("session_reconnecting"))
                    button(L.t("disconnect"), close)
                case .waitingHost:
                    DeviceIcon(os: session.os, size: 64).opacity(0.7)
                    Text(L.t("session_waiting_host", session.hostName)).font(.title3.weight(.semibold)).foregroundStyle(.white)
                    Text(L.t("session_waiting_host_detail")).font(.subheadline).foregroundStyle(Theme.sub)
                    HStack(spacing: 12) {
                        button(L.t("retry")) { session.retryNow() }
                        button(L.t("disconnect"), close)
                    }
                case .ended(let p), .failed(let p):
                    Image(systemName: "bolt.horizontal.circle").font(.system(size: 48)).foregroundStyle(Theme.sub)
                    Text(L.t("session_ended")).font(.title3.weight(.semibold)).foregroundStyle(.white)
                    Text(Messages.problem(p)).font(.subheadline).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
                    button(L.t("close"), close)
                case .closed:
                    EmptyView()
                }
            }
            .padding(32)
            .frame(maxWidth: 460)
        }
        .preferredColorScheme(.dark)
    }

    private func spinner(_ text: String) -> some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large).tint(.white)
            Text(text).font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
        }
    }

    private func button(_ t: String, _ f: @escaping () -> Void) -> some View {
        Button(t, action: f).buttonStyle(SecondaryButtonStyle())
    }
}

/// 画面顶上的提示：被控端的问题（缺权限、采集失败）、只能看、剪贴板来了这类短提示
struct SessionBanner: View {
    let session: RemoteSession
    let app: AppModel
    var onLayoutChange: () -> Void = {}
    @State private var hidden: Set<String> = UserDefaults.standard.bool(forKey: "notice.dismissed.awdl") ? ["awdl"] : []

    private var lines: [(String, String, Color)] {
        var out: [(String, String, Color)] = []
        if session.viewOnly, session.phase == .live { out.append(("viewOnly", L.t("view_only_host"), Theme.sub)) }
        for (k, n) in session.notices.sorted(by: { $0.key < $1.key }) {
            if let text = Messages.notice(n, host: session.os), !text.isEmpty { out.append((k, text, Theme.warn)) }
        }
        if let e = session.audioError, !e.isEmpty { out.append(("audio", L.t("audio_playback_failed", e), Theme.warn)) }
        return out.filter { !hidden.contains($0.0) }
    }

    var body: some View {
        VStack(spacing: 8) {
            if session.cameraOn && session.phase == .live {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(hex: 0xFF4D6D))
                            .frame(width: 7, height: 7)
                            .shadow(color: Color(hex: 0xFF4D6D).opacity(0.9), radius: 5)
                        Text(L.t("camera_live_banner"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .fixedSize()
                    }
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        session.setCameraPinned(false)
                    } label: {
                        Text(L.t("camera_stop_btn"))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .fixedSize()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Theme.gradient, in: Capsule())
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.92))
                }
                .padding(.leading, 13)
                .padding(.trailing, 7)
                .padding(.vertical, 6)
                .background(ObsidianGlassBackground(cornerRadius: 999, opacity: 0.9))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let t = app.toast {
                HStack(spacing: 10) {
                    Text(t.text)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    if let a = t.action {
                        Button(a) {
                            app.toastAction?()
                            app.toast = nil
                        }
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Theme.c3)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(ObsidianGlassBackground(cornerRadius: 999, opacity: 0.9))
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: t.id) {
                    try? await Task.sleep(for: .seconds(t.action == nil ? 2.4 : 6))
                    if app.toast?.id == t.id { withAnimation { app.toast = nil } }
                }
            }
            ForEach(lines, id: \.0) { k, text, color in
                Button {
                    if k == "awdl" { UserDefaults.standard.set(true, forKey: "notice.dismissed.awdl") }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { _ = hidden.insert(k) }
                    onLayoutChange()
                } label: {
                    HStack(alignment: .center, spacing: 9) {
                        Image(systemName: color == Theme.warn ? "exclamationmark.triangle.fill" : "eye")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(color)
                        Text(text)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.7))
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(0.1), in: Circle())
                    }
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .background(ObsidianGlassBackground(cornerRadius: 15, opacity: 0.9))
                }
                .buttonStyle(TactileButtonStyle(scale: 0.97))
                .task(id: k) {
                    // 非致命 Wi-Fi 隔空投送提示 5 秒后自动收起并记住，不再反复挡画面
                    if k == "awdl" {
                        try? await Task.sleep(for: .seconds(5))
                        UserDefaults.standard.set(true, forKey: "notice.dismissed.awdl")
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { _ = hidden.insert(k) }
                        onLayoutChange()
                    }
                }
            }
        }
        .frame(maxWidth: 520)
        .animation(.spring(duration: 0.3), value: app.toast)
        .onChange(of: lines.map(\.0)) { _, _ in onLayoutChange() }
        .onChange(of: app.toast?.id) { _, _ in onLayoutChange() }
        .onChange(of: session.cameraOn) { _, _ in onLayoutChange() }
        .preferredColorScheme(.dark)
    }
}

/// 控制手机时画面下方的返回 / 主页 / 最近任务
struct NavKeysBar: View {
    let action: (SystemAction) -> Void

    var body: some View {
        HStack {
            Spacer()
            key("arrowtriangle.backward.fill", .back)
            Spacer()
            key("circle", .home)
            Spacer()
            key("square", .recents)
            Spacer()
        }
        .frame(height: 52)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black)
    }

    private func key(_ icon: String, _ a: SystemAction) -> some View {
        Button { action(a) } label: {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                .frame(width: 64, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(L.t("action_\(a.rawValue)"))
    }
}

/// 统一触感按压样式：精致物理回弹微缩（适用于胶囊按钮、工具栏键帽、抽屉磁贴）
struct TactileButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// 高对比曜石玻璃背景（无论背后的远程电脑画面是纯白网页还是暗色 IDE，始终深邃通透、文字清晰锐利）
private struct ObsidianGlassBackground: View {
    var cornerRadius: CGFloat = 999
    var opacity: Double = 0.86

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(.thinMaterial)
            shape.fill(Color(hex: 0x0B0E17).opacity(opacity))
        }
        .overlay(
            shape.stroke(
                LinearGradient(
                    colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
        )
        .shadow(color: .black.opacity(0.46), radius: 14, y: 5)
    }
}

/// 极致微缩常驻多屏指示胶囊（高仅 20pt、低存在感贴顶居中，一眼知道当前屏且可一键平滑切屏，周围 100% 穿透）
struct DisplayQuickBar: View {
    @Bindable var session: RemoteSession
    @Bindable var ui: SessionUIState
    var onSelectDisplay: (Int) -> Void = { _ in }
    var onHitRectChanged: (CGRect) -> Void = { _ in }
    @Namespace private var activeNS

    private var ordered: [DisplayInfo] { session.stageDisplays }

    var body: some View {
        if ordered.count > 1 {
            ZStack(alignment: .top) {
                Color.clear
                pill
                    .padding(.top, 2)
                    .background(hitRectProbe)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .coordinateSpace(name: "displayBarSpace")
            .preferredColorScheme(.dark)
        }
    }

    private var pill: some View {
        HStack(spacing: 2) {
            ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, d in
                displayDotButton(d, order: idx + 1)
            }
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .fixedSize()
        .background {
            Capsule()
                .fill(Color(hex: 0x0B0E17).opacity(0.74))
                .overlay(
                    Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.6)
                )
        }
        .shadow(color: .black.opacity(0.36), radius: 6, y: 2)
        .animation(.spring(response: 0.30, dampingFraction: 0.82), value: session.activeStageIndex)
    }

    private func displayDotButton(_ d: DisplayInfo, order: Int) -> some View {
        let isCam = d.index == RemoteSession.cameraDisplayIndex
        let selected = d.index == session.activeStageIndex
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onSelectDisplay(d.index)
        } label: {
            HStack(spacing: 2.5) {
                if isCam {
                    Image(systemName: "video.fill")
                        .font(.system(size: 9, weight: .bold))
                    if selected {
                        Circle()
                            .fill(Color(hex: 0xFF4D6D))
                            .frame(width: 4, height: 4)
                    }
                } else {
                    Text("\(order)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .fixedSize()
                    if d.primary {
                        Circle()
                            .fill(selected ? Color.white : Theme.c3)
                            .frame(width: 3, height: 3)
                    }
                }
            }
            .foregroundStyle(selected ? .white : Color.white.opacity(0.58))
            .padding(.horizontal, 7)
            .frame(minWidth: 20, minHeight: 16)
            .background {
                if selected {
                    Capsule()
                        .fill(Theme.gradient)
                        .matchedGeometryEffect(id: "activeDisplayCapsule", in: activeNS)
                }
            }
            .fixedSize()
        }
        .buttonStyle(TactileButtonStyle(scale: 0.9))
        .accessibilityLabel(d.name.isEmpty ? L.t("display_n", order) : d.name)
    }

    private var hitRectProbe: some View {
        GeometryReader { proxy in
            let rect = proxy.frame(in: .named("displayBarSpace"))
            Color.clear
                .onAppear { onHitRectChanged(rect) }
                .onChange(of: rect) { _, newRect in onHitRectChanged(newRect) }
        }
    }
}

/// 切屏时的瞬时 HUD 提示（固定顶部居中舞台，原地缩放淡入淡出，绝不偏移飞移，不拦截触摸）
struct DisplaySwitchHUD: View {
    @Bindable var ui: SessionUIState

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            if let hud = ui.displayHud {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(Theme.softGradient).frame(width: 26, height: 26)
                        Image(systemName: "display")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.c3)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(hud.title)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if hud.primary {
                                Text(L.t("display_primary_short"))
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(Theme.c3)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Theme.c3.opacity(0.18), in: Capsule())
                            }
                        }
                        HStack(spacing: 7) {
                            Text(hud.resolution)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.sub)
                            if hud.total > 1 {
                                HStack(spacing: 4) {
                                    ForEach(0..<hud.total, id: \.self) { i in
                                        Capsule()
                                            .fill(i == hud.order - 1 ? Theme.c3 : Color.white.opacity(0.24))
                                            .frame(width: i == hud.order - 1 ? 12 : 5, height: 4)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 13)
                .padding(.vertical, 7)
                .fixedSize()
                .background(ObsidianGlassBackground(cornerRadius: 999, opacity: 0.88))
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.26, dampingFraction: 0.86), value: ui.displayHud != nil)
        .allowsHitTesting(false)
        .preferredColorScheme(.dark)
    }
}

/// 支持与横向 ScrollView 完美共存的长按连发按键：
/// - 滑动 ScrollView 时系统自动取消点击，绝不误触；
/// - 轻点精确触发一次；按住 360ms 后每 72ms 连发（方向键、退格、Delete）。
private struct RepeatableKeyButton: View {
    let label: String
    let onTap: () -> Void
    let onRepeat: () -> Void
    @State private var didRepeat = false

    var body: some View {
        Button {
            if didRepeat {
                didRepeat = false
            } else {
                onTap()
            }
        } label: {
            Text(label)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(minWidth: 36, minHeight: 32)
                .padding(.horizontal, 6)
                .background(KeycapBackground(style: .normal))
        }
        .buttonStyle(RepeatableKeyStyle(didRepeat: $didRepeat, onRepeat: onRepeat))
    }
}

/// 精致实体微浮感键帽底板（深邃高对比，彻底杜绝浅色背景发白看不清的问题）
private struct KeycapBackground: View {
    enum Style { case normal, combo, activeOnce, activeLocked, accent, subtle }
    let style: Style

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)
        Group {
            switch style {
            case .normal:
                shape.fill(Color(hex: 0x262C3D))
                    .overlay(shape.stroke(Color.white.opacity(0.11), lineWidth: 0.6))
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
            case .subtle:
                shape.fill(Color(hex: 0x1E2332))
                    .overlay(shape.stroke(Color.white.opacity(0.09), lineWidth: 0.6))
            case .combo:
                shape.fill(Color(hex: 0x1A2945))
                    .overlay(shape.stroke(Theme.c3.opacity(0.38), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.32), radius: 1, y: 1)
            case .activeOnce:
                shape.fill(Theme.c2.opacity(0.72))
                    .overlay(shape.stroke(Color.white.opacity(0.28), lineWidth: 0.75))
            case .activeLocked:
                shape.fill(Theme.gradient)
                    .overlay(shape.stroke(Color.white.opacity(0.34), lineWidth: 0.75))
                    .shadow(color: Theme.c2.opacity(0.45), radius: 6, y: 1)
            case .accent:
                shape.fill(Theme.gradient)
                    .overlay(shape.stroke(Color.white.opacity(0.25), lineWidth: 0.7))
            }
        }
    }
}

private struct RepeatableKeyStyle: ButtonStyle {
    @Binding var didRepeat: Bool
    let onRepeat: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        RepeatableKeyWrapper(isPressed: configuration.isPressed, didRepeat: $didRepeat, onRepeat: onRepeat) {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .brightness(configuration.isPressed ? 0.14 : 0)
                .animation(.spring(response: 0.18, dampingFraction: 0.75), value: configuration.isPressed)
        }
    }
}

private struct RepeatableKeyWrapper<Content: View>: View {
    let isPressed: Bool
    @Binding var didRepeat: Bool
    let onRepeat: () -> Void
    @ViewBuilder let content: Content
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        content
            .onChange(of: isPressed) { _, pressed in
                if pressed {
                    didRepeat = false
                    repeatTask?.cancel()
                    repeatTask = Task {
                        try? await Task.sleep(for: .milliseconds(360))
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            didRepeat = true
                            onRepeat()
                        }
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .milliseconds(72))
                            guard !Task.isCancelled else { break }
                            await MainActor.run { onRepeat() }
                        }
                    }
                } else {
                    repeatTask?.cancel()
                    repeatTask = nil
                }
            }
            .onDisappear {
                repeatTask?.cancel()
                repeatTask = nil
            }
    }
}

/// 原生可见缓冲输入框：完整支持中文拼音联想、九宫格、语音听写、第三方输入法与光标回改，并与直通 KeyField 无缝切换焦点
final class ComposeUITextField: UITextField {
    var onEmptyBackspace: () -> Void = {}

    override func deleteBackward() {
        if (text ?? "").isEmpty {
            onEmptyBackspace()
        } else {
            super.deleteBackward()
        }
    }
}

struct ComposeTextFieldRepresentable: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onMount: (ComposeUITextField) -> Void
    let onSubmit: () -> Void
    let onEmptyBackspace: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ComposeUITextField {
        let tf = ComposeUITextField()
        tf.delegate = context.coordinator
        tf.keyboardAppearance = .dark
        tf.returnKeyType = .send
        tf.enablesReturnKeyAutomatically = false
        tf.autocorrectionType = .default
        tf.autocapitalizationType = .sentences
        tf.spellCheckingType = .default
        tf.font = .systemFont(ofSize: 14.5, weight: .regular)
        tf.textColor = .white
        tf.tintColor = UIColor(Theme.c3)
        tf.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: UIColor(Theme.sub).withAlphaComponent(0.65)]
        )
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.inputAssistantItem.leadingBarButtonGroups = []
        tf.inputAssistantItem.trailingBarButtonGroups = []
        tf.onEmptyBackspace = onEmptyBackspace
        tf.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        DispatchQueue.main.async { onMount(tf) }
        return tf
    }

    func updateUIView(_ uiView: ComposeUITextField, context: Context) {
        context.coordinator.parent = self
        uiView.onEmptyBackspace = onEmptyBackspace
        if uiView.markedTextRange == nil && uiView.text != text {
            uiView.text = text
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: ComposeTextFieldRepresentable
        init(_ parent: ComposeTextFieldRepresentable) { self.parent = parent }

        @objc func changed(_ tf: UITextField) {
            if tf.markedTextRange != nil { return }
            let val = tf.text ?? ""
            if parent.text != val { parent.text = val }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if textField.markedTextRange == nil {
                let val = textField.text ?? ""
                if parent.text != val { parent.text = val }
                parent.onSubmit()
            }
            return false
        }
    }
}

/// 曜石高对比单行键盘停靠栏（始终单行 44pt，严丝合缝衔接系统暗色键盘；任何浅色/深色远程画面上都极度清晰）
struct KeyBar: View {
    @Bindable var state: KeyboardState
    let os: OsKind
    let onMountCompose: (ComposeUITextField) -> Void
    let onToggleCompose: () -> Void
    let onSendCompose: () -> Void
    let onPasteType: () -> Void
    let onPasteSync: () -> Void
    let hide: () -> Void

    private var isMac: Bool { os == .mac }

    private var quickCombos: [(String, [String])] {
        if isMac {
            return [
                ("⌘C", ["MetaLeft", "KeyC"]),
                ("⌘V", ["MetaLeft", "KeyV"]),
                ("⌘Z", ["MetaLeft", "KeyZ"]),
                ("⌘A", ["MetaLeft", "KeyA"]),
            ]
        }
        return [
            ("^C", ["ControlLeft", "KeyC"]),
            ("^V", ["ControlLeft", "KeyV"]),
            ("^Z", ["ControlLeft", "KeyZ"]),
            ("^A", ["ControlLeft", "KeyA"]),
        ]
    }

    private var extraCombos: [(String, [String])] {
        if isMac {
            return [
                ("⌘Space", ["MetaLeft", "Space"]),
                ("⌘Tab", ["MetaLeft", "Tab"]),
                ("⌘W", ["MetaLeft", "KeyW"]),
                ("⌃↑", ["ControlLeft", "ArrowUp"]),
            ]
        }
        return [
            ("Alt+Tab", ["AltLeft", "Tab"]),
            ("Win", ["MetaLeft"]),
            ("Win+D", ["MetaLeft", "KeyD"]),
            ("C+A+Del", ["ControlLeft", "AltLeft", "Delete"]),
        ]
    }

    private let navKeys: [String] = ["ArrowLeft", "ArrowUp", "ArrowDown", "ArrowRight"]
    private let extNavKeys: [String] = ["Home", "End", "PageUp", "PageDown", "Insert", "PrintScreen"]
    private let fnKeys: [String] = (1...12).map { "F\($0)" }

    var body: some View {
        // 永远恒定 44pt 极简单行：彻底去掉多余的拼音蓝胶囊，打中文时不跳动，自然衔接系统暗色键盘
        ZStack {
            if state.composeMode {
                composeStrip
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                toolbarStrip
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: state.composeMode)
        .background(
            ZStack {
                Color(hex: 0x1A1C23).opacity(0.96)
                LinearGradient(
                    colors: [Color.white.opacity(0.05), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        )
        .overlay(alignment: .top) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.08), Color.white.opacity(0.22), Color.white.opacity(0.08)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 0.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .preferredColorScheme(.dark)
    }

    private var divider: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(Color.white.opacity(0.12))
            .frame(width: 1, height: 20)
            .padding(.horizontal, 2)
    }

    private var composeStrip: some View {
        HStack(spacing: 6) {
            // 切回快捷键栏
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onToggleCompose()
            } label: {
                Image(systemName: "command")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 32)
                    .background(KeycapBackground(style: .normal))
            }
            .buttonStyle(TactileButtonStyle())
            .accessibilityLabel(L.t("kb_mode_direct"))

            HStack(spacing: 6) {
                ComposeTextFieldRepresentable(
                    text: $state.composeText,
                    placeholder: L.t("kb_compose_placeholder"),
                    onMount: onMountCompose,
                    onSubmit: onSendCompose,
                    onEmptyBackspace: {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        state.press("Backspace")
                    }
                )
                .frame(height: 30)

                if !state.composeText.isEmpty {
                    Button {
                        state.composeText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.sub)
                    }
                    .buttonStyle(TactileButtonStyle())
                }
            }
            .padding(.horizontal, 10)
            .background(Color(hex: 0x090B12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Theme.c3.opacity(0.32), lineWidth: 0.85)
            )

            // 发送后自动回车开关
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                state.setAutoEnter(!state.autoEnter)
            } label: {
                Image(systemName: "return")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(state.autoEnter ? .white : Theme.sub)
                    .frame(width: 32, height: 32)
                    .background(KeycapBackground(style: state.autoEnter ? .activeOnce : .subtle))
            }
            .buttonStyle(TactileButtonStyle())
            .accessibilityLabel(L.t("kb_auto_enter"))

            // 发送按钮（文本为空时发送回车）
            let hasText = !state.composeText.isEmpty
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onSendCompose()
            } label: {
                Text(hasText ? L.t("kb_send") : "↵")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, hasText ? 12 : 11)
                    .frame(height: 32)
                    .background(KeycapBackground(style: hasText ? .accent : .normal))
            }
            .buttonStyle(TactileButtonStyle())

            Button(action: hide) {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .frame(width: 34, height: 32)
                    .background(KeycapBackground(style: .subtle))
            }
            .buttonStyle(TactileButtonStyle())
            .accessibilityLabel(L.t("hide_keyboard"))
        }
        .padding(.leading, max(8, state.safeLeft + 4))
        .padding(.trailing, max(8, state.safeRight + 4))
        .frame(height: 44)
    }

    private var toolbarStrip: some View {
        HStack(spacing: 4) {
            // 左侧固定：一键切单行文字输入条 + 一键粘贴
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onToggleCompose()
            } label: {
                Image(systemName: "text.bubble")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 32)
                    .background(KeycapBackground(style: .normal))
            }
            .buttonStyle(TactileButtonStyle())
            .accessibilityLabel(L.t("kb_mode_compose"))

            Menu {
                Button { onPasteType() } label: { Label(L.t("clipboard_type"), systemImage: "keyboard") }
                Button { onPasteSync() } label: { Label(L.t("clipboard_send"), systemImage: "doc.on.clipboard") }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.c3)
                    .frame(width: 32, height: 32)
                    .background(KeycapBackground(style: .subtle))
            } primaryAction: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onPasteType()
            }
            .accessibilityLabel(L.t("kb_paste"))

            divider

            // 中间横向滚动按键区（边缘柔化渐变，清晰提示可左右滑动）
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5.5) {
                    if !state.expandedKeys {
                        ForEach(quickCombos, id: \.0) { label, codes in
                            comboButton(label, codes: codes)
                        }
                        keyButton("Esc", highlight: .off) { tapKey("Escape") }
                        keyButton("Tab", highlight: .off) { tapKey("Tab") }
                        ForEach(navKeys, id: \.self) { k in
                            repeatableKeyButton(KeyMap.label(k, os: os), code: k)
                        }
                        ForEach(KeyboardState.mods, id: \.self) { m in
                            keyButton(KeyMap.label(m, os: os), highlight: state.state(m)) {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                state.toggle(m)
                            }
                        }
                        repeatableKeyButton("⌫", code: "Backspace")
                        repeatableKeyButton("Del", code: "Delete")
                    } else {
                        ForEach(extraCombos, id: \.0) { label, codes in
                            comboButton(label, codes: codes)
                        }
                        ForEach(extNavKeys, id: \.self) { k in
                            keyButton(KeyMap.label(k, os: os), highlight: .off) { tapKey(k) }
                        }
                        ForEach(fnKeys, id: \.self) { k in
                            keyButton(k, highlight: .off) { tapKey(k) }
                        }
                    }
                }
                .padding(.horizontal, 6)
            }
            .mask(
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 8)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 8)
                }
            )

            divider

            // 右侧固定：Fn 切页 + 收起键盘
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { state.expandedKeys.toggle() }
            } label: {
                Text(state.expandedKeys ? "ABC" : "Fn")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(state.expandedKeys ? .white : Color.white.opacity(0.82))
                    .frame(width: 34, height: 32)
                    .background(KeycapBackground(style: state.expandedKeys ? .activeOnce : .subtle))
            }
            .buttonStyle(TactileButtonStyle())
            .accessibilityLabel(L.t("kb_more_keys"))

            Button(action: hide) {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .frame(width: 34, height: 32)
                    .background(KeycapBackground(style: .subtle))
            }
            .buttonStyle(TactileButtonStyle())
            .accessibilityLabel(L.t("hide_keyboard"))
        }
        .padding(.leading, max(8, state.safeLeft + 4))
        .padding(.trailing, max(8, state.safeRight + 4))
        .frame(height: 44)
    }

    private func tapKey(_ code: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        state.press(code)
    }

    private func keyButton(_ label: String, highlight: KeyboardState.Sticky, _ f: @escaping () -> Void) -> some View {
        let style: KeycapBackground.Style = highlight == .off ? .normal : (highlight == .locked ? .activeLocked : .activeOnce)
        return Button(action: f) {
            Text(label)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(minWidth: 36, minHeight: 32)
                .padding(.horizontal, 6)
                .background(KeycapBackground(style: style))
                .overlay(alignment: .bottom) {
                    if highlight == .locked {
                        Capsule().fill(.white).frame(width: 14, height: 2).padding(.bottom, 3)
                    }
                }
        }
        .buttonStyle(TactileButtonStyle(scale: 0.92))
    }

    private func repeatableKeyButton(_ label: String, code: String) -> some View {
        RepeatableKeyButton(
            label: label,
            onTap: { tapKey(code) },
            onRepeat: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.35)
                state.press(code)
            }
        )
    }

    private func comboButton(_ label: String, codes: [String]) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
            state.chord(codes)
        } label: {
            Text(label)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(Color(hex: 0x5CE1FF))
                .frame(minWidth: 38, minHeight: 32)
                .padding(.horizontal, 7)
                .background(KeycapBackground(style: .combo))
        }
        .buttonStyle(TactileButtonStyle(scale: 0.92))
    }
}

/// 手势说明（第一次进入远程画面时，菜单里也能打开）
struct GestureTips: View {
    let mode: Gestures.Mode
    let os: OsKind
    @Environment(\.dismiss) private var dismiss

    private var rows: [(String, String, String)] {
        switch mode {
        case .trackpad:
            return [("hand.point.up.left", "g_slide", "g_move_pointer"), ("hand.tap", "g_tap", "g_left_click"),
                    ("hand.point.up.braille", "g_long_press", "g_right_click"), ("hand.draw", "g_tap_then_drag", "g_drag"),
                    ("hand.tap.fill", "g_two_tap", "g_right_click"), ("arrow.up.and.down", "g_two_slide", "g_scroll"),
                    ("arrow.up.left.and.arrow.down.right", "g_pinch", "g_zoom"), ("keyboard", "g_three_tap", "g_keyboard"),
                    ("computermouse", "g_mouse", "g_mouse_desc")]
        case .touch:
            return [("hand.tap", "g_tap", "g_click_there"), ("hand.point.up.braille", "g_long_press", "g_right_click_there"),
                    ("hand.draw", "g_slide", "g_drag"), ("hand.tap.fill", "g_two_tap", "g_right_click"),
                    ("arrow.up.and.down", "g_two_slide", "g_scroll"), ("arrow.up.left.and.arrow.down.right", "g_pinch", "g_zoom_pan"),
                    ("keyboard", "g_three_tap", "g_keyboard"), ("computermouse", "g_mouse", "g_mouse_desc")]
        default:
            return [("hand.tap", "g_tap", "g_same_as_phone"), ("hand.draw", "g_slide", "g_same_as_phone"),
                    ("arrow.up.left.and.arrow.down.right", "g_pinch", "g_same_as_phone"), ("keyboard", "g_three_tap", "g_keyboard")]
        }
    }

    private var title: String {
        switch mode {
        case .trackpad: return L.t("tips_trackpad")
        case .touch: return L.t("tips_touch")
        default: return L.t("tips_phone")
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows, id: \.1) { icon, g, what in
                        HStack(spacing: 14) {
                            Image(systemName: icon).font(.title3).foregroundStyle(Theme.c3).frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L.t(g)).font(.headline)
                                Text(L.t(what)).font(.subheadline).foregroundStyle(Theme.sub)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } footer: {
                    Text(L.t("tips_menu"))
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.t("done")) { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
