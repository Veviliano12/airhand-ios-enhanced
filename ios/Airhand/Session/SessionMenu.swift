import SwiftUI
import UIKit

struct SessionMenuActions {
    var keyboard: () -> Void
    var screenshot: () -> Void
    var fit: () -> Void
    var rotate: (() -> Void)?
    var files: () -> Void
    var mode: (String) -> Void
    var editGame: (GameLayout) -> Void
    var tips: () -> Void
    var disconnect: () -> Void
    var minimize: () -> Void
    var close: (() -> Void)? = nil
    var onNavDepthChanged: ((Int) -> Void)? = nil
}

private enum MenuRoute: Hashable {
    case shortcuts, quality, clipboard, displays, privacy, batteryAwake, game
}

/// 远程画面的菜单（横屏为右侧滑出抽屉，竖屏为底部半屏弹窗）：顶部是对方状态与多屏快切，下面是常用操作和子页面
struct SessionMenu: View {
    let app: AppModel
    @Bindable var session: RemoteSession
    let ui: SessionUIState
    let actions: SessionMenuActions
    var isDrawer: Bool = false
    @State private var path: [MenuRoute] = []
    @Environment(\.dismiss) private var dismiss

    private var computer: Bool { !session.os.isPhone }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: isDrawer ? 12 : 18) {
                    header
                    tiles
                    pages
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, isDrawer ? 16 : 18)
                .padding(.top, isDrawer ? 14 : 12)
                .padding(.bottom, isDrawer ? 18 : 24)
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .ignoresSafeArea(.container, edges: isDrawer ? .horizontal : [])
            .background(
                ZStack(alignment: .topTrailing) {
                    Theme.bg.ignoresSafeArea()
                    if isDrawer {
                        RadialGradient(
                            colors: [Theme.c1.opacity(0.16), Theme.c3.opacity(0.06), .clear],
                            center: .topTrailing,
                            startRadius: 10,
                            endRadius: 260
                        )
                        .ignoresSafeArea()
                    }
                }
            )
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: MenuRoute.self) { route in
                switch route {
                case .shortcuts:
                    ShortcutsPage(session: session, close: actions.close)
                case .quality:
                    QualityPage(app: app, session: session, close: actions.close)
                case .clipboard:
                    ClipboardPage(app: app, session: session, close: actions.close)
                case .displays:
                    DisplaysPage(session: session, close: actions.close)
                case .privacy:
                    PrivacyPage(session: session, close: actions.close)
                case .batteryAwake:
                    BatteryAwakePage(session: session, close: actions.close)
                case .game:
                    GamePage(app: app, session: session, edit: actions.editGame, close: actions.close)
                }
            }
        }
        .ignoresSafeArea(.container, edges: isDrawer ? .horizontal : [])
        .onChange(of: path.count) { _, count in
            actions.onNavDepthChanged?(count)
        }
        .onAppear {
            actions.onNavDepthChanged?(path.count)
        }
        .preferredColorScheme(.dark)
    }

    // ── 顶部 ──

    private var header: some View {
        HStack(spacing: isDrawer ? 10 : 14) {
            DeviceIcon(os: session.os, size: isDrawer ? 38 : 48)
            VStack(alignment: .leading, spacing: isDrawer ? 3 : 4) {
                HStack(spacing: 6) {
                    Text(session.hostName)
                        .font(isDrawer ? .subheadline.weight(.bold) : .title3.weight(.bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let s = session.stats {
                        Circle()
                            .fill(s.direct ? Theme.good : Theme.warn)
                            .frame(width: 6, height: 6)
                            .shadow(color: (s.direct ? Theme.good : Theme.warn).opacity(0.85), radius: 4)
                    }
                }
                Text(statsLine)
                    .font(.system(size: isDrawer ? 11 : 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.sub)
                    .lineLimit(isDrawer ? 1 : 2)
                if !isDrawer, let s = session.safety {
                    Label(L.t("session_safety", s), systemImage: "checkmark.shield")
                        .font(.caption2)
                        .foregroundStyle(Theme.faint)
                }
            }
            Spacer(minLength: 4)
            if let close = actions.close {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.09), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.7))
                }
                .buttonStyle(TactileButtonStyle(scale: 0.9))
            }
        }
        .padding(.top, isDrawer ? 2 : 8)
    }

    private var statsLine: String {
        var parts: [String] = []
        if let e = session.encoder { parts.append(e.codec.short) }
        if let s = session.stats {
            parts.append("\(Int(s.fps.rounded())) fps")
            if let r = s.rttMs { parts.append(L.t("latency_ms", Int(r.rounded()))) }
            parts.append(s.kbps >= 1000 ? String(format: "%.1f Mbps", s.kbps / 1000) : "\(Int(s.kbps)) kbps")
            if !isDrawer, s.width > 0 { parts.append("\(s.width)×\(s.height)") }
            parts.append(s.direct ? L.t("path_direct") : L.t("path_relayed"))
        }
        return parts.isEmpty ? (session.hostOs.isEmpty ? Code.format(session.code) : session.hostOs) : parts.joined(separator: " · ")
    }

    // ── 常用操作（清晰分区：常用操作 / 设备与画面 / 会话管理） ──

    private func gridColumns(_ count: Int) -> [GridItem] {
        if isDrawer {
            return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
        }
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: min(count, 4))
    }

    private func tileSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: isDrawer ? 10.5 : 11.5, weight: .semibold))
            .foregroundStyle(Theme.faint)
            .padding(.horizontal, 4)
            .padding(.top, isDrawer ? 2 : 4)
    }

    private var tiles: some View {
        VStack(alignment: .leading, spacing: isDrawer ? 10 : 14) {
            // 1. 常用操作：最高频的输入、截图、操控与传文件
            if !session.viewOnly || computer {
                VStack(alignment: .leading, spacing: isDrawer ? 6 : 8) {
                    tileSectionHeader(L.t("menu_sec_quick"))
                    LazyVGrid(columns: gridColumns(4), spacing: isDrawer ? 8 : 10) {
                        if !session.viewOnly {
                            tile("keyboard", L.t("menu_keyboard")) { actions.keyboard() }
                            tile("camera.viewfinder", L.t("menu_screenshot")) { actions.screenshot() }
                        }
                        if computer {
                            tile(ui.effectiveMode == "touch" ? "hand.point.up.left" : "rectangle.and.hand.point.up.left",
                                 ui.effectiveMode == "touch" ? L.t("mode_touch") : L.t("mode_trackpad")) {
                                actions.mode(ui.effectiveMode == "touch" ? "trackpad" : "touch")
                            }
                        }
                        if !session.viewOnly {
                            tile("doc.badge.arrow.up", L.t("menu_files")) { actions.files() }
                        }
                    }
                }
            }

            // 2. 设备与画面：声音、麦克风、摄像头、合盖随身走、锁鼠标、画面适配与旋转
            VStack(alignment: .leading, spacing: isDrawer ? 6 : 8) {
                tileSectionHeader(L.t("menu_sec_device"))
                LazyVGrid(columns: gridColumns(4), spacing: isDrawer ? 8 : 10) {
                    tile(session.audioOn ? "speaker.wave.2.fill" : "speaker.slash", L.t("menu_sound"), on: session.audioOn) {
                        session.setAudio(!session.audioOn)
                    }
                    if let st = session.micState, !session.viewOnly {
                        tile(session.micOn ? "mic.fill" : "mic.slash", L.t("menu_mic"), on: session.micOn, dim: st != "ready" && !session.micOn) {
                            session.setMic(!session.micOn)
                        }
                    }
                    if let cam = session.camera, !session.viewOnly {
                        let active = session.cameraPinned || cam.on
                        tile(active ? "video.fill" : "video", L.t("menu_camera"), on: active, dim: !cam.available && !active) {
                            let next = !active
                            session.setCameraPinned(next)
                            if next {
                                if let close = actions.close { close() } else { dismiss() }
                            }
                        }
                    }
                    if let b = session.batteryAwake, !session.viewOnly {
                        tile(b.on ? "bolt.circle.fill" : "bolt.circle", L.t("battery_awake_short"), on: b.on) {
                            session.setBatteryAwake(!b.on)
                        }
                    }
                    if computer {
                        tile(session.mouseLock ? "lock.fill" : "lock.open", L.t("menu_mouse_lock"), on: session.mouseLock) {
                            session.mouseLock.toggle()
                        }
                    }
                    tile("arrow.down.right.and.arrow.up.left", L.t("menu_fit")) { actions.fit() }
                    if let r = actions.rotate { tile("rotate.right", L.t("menu_rotate"), action: r) }
                }
            }

            // 3. 会话管理：手势说明、回到首页、断开连接（隔离危险操作，避免误触）
            VStack(alignment: .leading, spacing: isDrawer ? 6 : 8) {
                tileSectionHeader(L.t("menu_sec_session"))
                LazyVGrid(columns: gridColumns(3), spacing: isDrawer ? 8 : 10) {
                    tile("hand.raised", L.t("menu_help")) { actions.tips() }
                    tile("rectangle.portrait.and.arrow.forward", L.t("menu_minimize")) { actions.minimize() }
                    tile("xmark.circle.fill", L.t("disconnect"), tint: Theme.bad) { actions.disconnect() }
                }
            }
        }
    }

    private func tile(_ icon: String, _ title: String, on: Bool = false, dim: Bool = false, tint: Color = Theme.text,
                      action: @escaping () -> Void) -> some View {
        let isDanger = (tint == Theme.bad)
        let radius: CGFloat = isDrawer ? 13 : 16
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: isDrawer ? 5 : 8) {
                Image(systemName: icon)
                    .font(.system(size: isDrawer ? 16 : 20, weight: .semibold))
                    .foregroundStyle(on ? .white : tint)
                Text(title)
                    .font(.system(size: isDrawer ? 10.5 : 12, weight: .semibold))
                    .foregroundStyle(on ? .white : (isDanger ? Theme.bad.opacity(0.92) : Theme.sub))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: isDrawer ? 56 : 74)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(
                        on ? AnyShapeStyle(Theme.gradient) :
                            (isDanger ? AnyShapeStyle(Theme.bad.opacity(0.11)) : AnyShapeStyle(Color(hex: 0x161B29)))
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(
                        on ? Color.white.opacity(0.24) :
                            (isDanger ? Theme.bad.opacity(0.26) : Color.white.opacity(0.08)),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: on ? Theme.c2.opacity(0.32) : .clear, radius: 8, y: 3)
            .opacity(dim ? 0.5 : 1)
        }
        .buttonStyle(TactileButtonStyle(scale: 0.93))
    }

    // ── 子页面 ──

    private var pages: some View {
        VStack(spacing: 0) {
            if !session.viewOnly {
                NavigationLink(value: MenuRoute.shortcuts) { row("command", L.t("menu_shortcuts")) }
                Divider().overlay(Theme.stroke).padding(.leading, isDrawer ? 42 : 50)
            }
            NavigationLink(value: MenuRoute.quality) {
                row("sparkles.tv", L.t("menu_quality"), value: Preset.match(session.quality).map { L.t("preset_\($0.rawValue)") })
            }
            if !session.viewOnly {
                Divider().overlay(Theme.stroke).padding(.leading, isDrawer ? 42 : 50)
                NavigationLink(value: MenuRoute.clipboard) { row("doc.on.clipboard", L.t("menu_clipboard")) }
            }
            // 合盖随身走（仅增强版 macOS 被控端显示）
            if let b = session.batteryAwake, !session.viewOnly {
                Divider().overlay(Theme.stroke).padding(.leading, isDrawer ? 42 : 50)
                let pct = b.batteryPct.map { " · \($0)%" } ?? ""
                NavigationLink(value: MenuRoute.batteryAwake) {
                    row(b.on ? "bolt.circle.fill" : "bolt.circle", L.t("battery_awake_title"), value: L.t(b.on ? "on" : "off") + pct)
                }
            }
            // 防窥模式：对方（Windows、Mac）说了它的状态才有；点开是开关和说明（开不了时写着为什么）
            if let p = session.privacyState, !session.viewOnly {
                Divider().overlay(Theme.stroke).padding(.leading, isDrawer ? 42 : 50)
                NavigationLink(value: MenuRoute.privacy) {
                    row(p.active ? "lock.shield.fill" : "lock.shield", L.t("privacy_toggle"), value: L.t(p.active ? "on" : "off"))
                }
            }
            if computer && !session.viewOnly {
                Divider().overlay(Theme.stroke).padding(.leading, isDrawer ? 42 : 50)
                NavigationLink(value: MenuRoute.game) {
                    row("gamecontroller", L.t("menu_game"), value: app.games.pref(session.code).enabled ? L.t("on") : L.t("off"))
                }
            }
        }
        .background(Color(hex: 0x151A28), in: RoundedRectangle(cornerRadius: isDrawer ? 15 : 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: isDrawer ? 15 : 18, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
    }

    private func row(_ icon: String, _ title: String, value: String? = nil) -> some View {
        HStack(spacing: isDrawer ? 11 : 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.c3.opacity(0.13))
                    .frame(width: isDrawer ? 26 : 30, height: isDrawer ? 26 : 30)
                Image(systemName: icon)
                    .font(.system(size: isDrawer ? 13 : 15, weight: .semibold))
                    .foregroundStyle(Theme.c3)
            }
            Text(title)
                .font(isDrawer ? .subheadline.weight(.medium) : .body)
                .foregroundStyle(Theme.text)
            Spacer()
            if let value { Text(value).foregroundStyle(Theme.sub).font(isDrawer ? .caption : .subheadline) }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, isDrawer ? 12 : 16)
        .frame(minHeight: isDrawer ? 45 : 52)
        .contentShape(Rectangle())
    }
}

private struct DrawerCloseToolbar: ViewModifier {
    let close: (() -> Void)?
    func body(content: Content) -> some View {
        content.toolbar {
            if let close {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.85))
                    }
                    .accessibilityLabel(L.t("close"))
                }
            }
        }
    }
}

private extension View {
    func drawerCloseButton(_ close: (() -> Void)?) -> some View {
        modifier(DrawerCloseToolbar(close: close))
    }
}

/// 统一的二级页面容器：自定义零跳变顶部栏（彻底避免系统 NavigationBar 从 hidden→visible 时的位置跳变）+ 绝对居中对称卡片
private struct SubpageShell<Content: View>: View {
    let title: String
    let close: (() -> Void)?
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // 固定高度自定义顶栏：与一级页面同样隐藏系统 NavigationBar，推入动画从第 1 帧就像素锁死，绝不跳变
            HStack(spacing: 10) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.09), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.7))
                }
                .buttonStyle(TactileButtonStyle(scale: 0.9))

                Spacer(minLength: 4)

                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let close {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.75))
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.09), in: Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.7))
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.9))
                    .accessibilityLabel(L.t("close"))
                } else {
                    Color.clear.frame(width: 30, height: 30)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    content
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 22)
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .ignoresSafeArea(.container, edges: .horizontal)
        }
        .background(
            ZStack(alignment: .topTrailing) {
                Theme.bg.ignoresSafeArea()
                RadialGradient(
                    colors: [Theme.c1.opacity(0.12), Theme.c3.opacity(0.05), .clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 240
                )
                .ignoresSafeArea()
            }
        )
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(.dark)
    }
}

/// 统一的二级页面曜石居中卡片
private struct SubpageCard<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.sub)
                    .padding(.horizontal, 6)
            }
            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity)
            .background(Color(hex: 0x151A28), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            )
            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.caption2)
                    .foregroundStyle(Theme.faint)
                    .padding(.horizontal, 6)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private var subpageDivider: some View {
    Divider().overlay(Color.white.opacity(0.07)).padding(.leading, 14)
}

// ───────────────────────────── 快捷键 ─────────────────────────────

struct ShortcutsPage: View {
    let session: RemoteSession
    var close: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    private var combos: [(String, [String])] {
        switch session.os {
        case .mac:
            return [("combo_cmd_tab", ["MetaLeft", "Tab"]), ("combo_spotlight", ["MetaLeft", "Space"]),
                    ("combo_mission_control", ["ControlLeft", "ArrowUp"]), ("combo_cmd_w", ["MetaLeft", "KeyW"]),
                    ("combo_cmd_q", ["MetaLeft", "KeyQ"]), ("combo_force_quit", ["MetaLeft", "AltLeft", "Escape"]),
                    ("combo_lock_mac", ["ControlLeft", "MetaLeft", "KeyQ"]), ("combo_screenshot_mac", ["MetaLeft", "ShiftLeft", "Digit5"]),
                    ("combo_copy_mac", ["MetaLeft", "KeyC"]), ("combo_paste_mac", ["MetaLeft", "KeyV"]), ("combo_undo_mac", ["MetaLeft", "KeyZ"])]
        case .android, .ios:
            return []
        default:
            return [("combo_ctrl_alt_del", ["ControlLeft", "AltLeft", "Delete"]), ("combo_alt_tab", ["AltLeft", "Tab"]),
                    ("combo_win", ["MetaLeft"]), ("combo_win_d", ["MetaLeft", "KeyD"]), ("combo_win_e", ["MetaLeft", "KeyE"]),
                    ("combo_win_l", ["MetaLeft", "KeyL"]), ("combo_alt_f4", ["AltLeft", "F4"]),
                    ("combo_task_manager", ["ControlLeft", "ShiftLeft", "Escape"]), ("combo_copy", ["ControlLeft", "KeyC"]),
                    ("combo_paste", ["ControlLeft", "KeyV"]), ("combo_undo", ["ControlLeft", "KeyZ"]), ("combo_print_screen", ["PrintScreen"])]
        }
    }

    var body: some View {
        SubpageShell(title: L.t("menu_shortcuts"), close: close) {
            if let actions = session.hello?.actions, !actions.isEmpty {
                SubpageCard {
                    ForEach(Array(actions.enumerated()), id: \.element) { idx, a in
                        if idx > 0 { subpageDivider }
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            session.system(a)
                            dismiss()
                        } label: {
                            HStack {
                                Text(L.t("action_\(a.rawValue)"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "paperplane.fill")
                                    .font(.caption)
                                    .foregroundStyle(Theme.c3)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.98))
                    }
                }
            }
            if !combos.isEmpty {
                SubpageCard {
                    ForEach(Array(combos.enumerated()), id: \.element.0) { idx, item in
                        if idx > 0 { subpageDivider }
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            session.input(Input.chord(item.1))
                        } label: {
                            HStack {
                                Text(L.t(item.0))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.c3.opacity(0.85))
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.98))
                    }
                }
            }
        }
    }
}

// ───────────────────────────── 画质 ─────────────────────────────

struct QualityPage: View {
    let app: AppModel
    let session: RemoteSession
    var close: (() -> Void)? = nil

    var body: some View {
        SubpageShell(title: L.t("menu_quality"), close: close) {
            SubpageCard {
                ForEach(Array(Preset.allCases.enumerated()), id: \.element.id) { idx, p in
                    if idx > 0 { subpageDivider }
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        session.setQuality(p.quality(session.quality.codec))
                        app.settings.preset = p.rawValue
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L.t("preset_\(p.rawValue)"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.text)
                                Text(L.t("preset_\(p.rawValue)_desc"))
                                    .font(.caption)
                                    .foregroundStyle(Theme.sub)
                            }
                            Spacer()
                            if Preset.match(session.quality) == p {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.c3)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.98))
                }
            }

            let usable = session.usableCodecs
            let auto = app.settings.codec.isEmpty || !usable.contains(where: { $0.wire == app.settings.codec })
            let encNote = session.encoder.map { e in
                L.t("encoder_info", e.codec.label, e.width, e.height, e.name, e.hardware ? L.t("hardware") : L.t("software"))
            }
            SubpageCard(title: L.t("codec"), footer: encNote) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    session.setCodec(nil)
                } label: {
                    HStack {
                        Text(L.t("codec_auto_value", usable.first?.short ?? "H.264"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        if auto { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.c3) }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle(scale: 0.98))

                ForEach(usable) { c in
                    subpageDivider
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        session.setCodec(c)
                    } label: {
                        HStack {
                            Text(c.label)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            if !auto && session.quality.codec == c {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.c3)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.98))
                }
            }

            SubpageCard {
                Toggle(isOn: Binding(get: { session.avSyncOn }, set: { session.setAvSync($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("av_sync"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.text)
                        Text(L.t("av_sync_desc"))
                            .font(.caption)
                            .foregroundStyle(Theme.sub)
                    }
                }
                .tint(Theme.c2)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
        }
    }
}

// ───────────────────────────── 剪贴板、显示器 ─────────────────────────────

struct ClipboardPage: View {
    let app: AppModel
    let session: RemoteSession
    var close: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SubpageShell(title: L.t("menu_clipboard"), close: close) {
            SubpageCard {
                Button { send(type: false) } label: { item("doc.on.clipboard", "clipboard_send", "clipboard_send_desc") }
                    .buttonStyle(TactileButtonStyle(scale: 0.98))
                subpageDivider
                Button { send(type: true) } label: { item("keyboard.badge.ellipsis", "clipboard_type", "clipboard_type_desc") }
                    .buttonStyle(TactileButtonStyle(scale: 0.98))
            }
        }
    }

    private func item(_ icon: String, _ t: String, _ d: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.c3.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.c3)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(L.t(t)).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text)
                Text(L.t(d)).font(.caption).foregroundStyle(Theme.sub)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func send(type: Bool) {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            app.show(L.t("clipboard_empty"))
            return
        }
        if type {
            session.typeText(text)
        } else {
            session.sendClipboard(text)
            app.show(L.t("clipboard_sent"))
        }
        dismiss()
    }
}

struct DisplaysPage: View {
    let session: RemoteSession
    var close: (() -> Void)? = nil

    var body: some View {
        SubpageShell(title: L.t("menu_displays"), close: close) {
            SubpageCard {
                ForEach(Array(session.orderedDisplays.enumerated()), id: \.element.id) { order, d in
                    if order > 0 { subpageDivider }
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        session.selectDisplay(d.index)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "display").foregroundStyle(Theme.c3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name.isEmpty ? L.t("display_n", order + 1) : d.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.text)
                                Text("\(d.width)×\(d.height)\(d.primary ? " · " + L.t("display_primary") : "")")
                                    .font(.caption)
                                    .foregroundStyle(Theme.sub)
                            }
                            Spacer()
                            if d.index == session.currentDisplay {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.c3)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.98))
                }
            }
        }
    }
}

// ───────────────────────────── 防窥模式 ─────────────────────────────

/// 防窥模式：对方所有的显示器黑屏、键盘鼠标不起作用，只有控制端看得到、操作得了（居中对称精致卡片）
struct PrivacyPage: View {
    let session: RemoteSession
    var close: (() -> Void)? = nil

    var body: some View {
        SubpageShell(title: L.t("privacy_toggle"), close: close) {
            if let s = session.privacyState {
                SubpageCard(footer: s.usable ? L.t("privacy_note") : nil) {
                    Toggle(isOn: Binding(get: { session.privacyState?.active ?? false }, set: { session.setPrivacy($0) })) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L.t("privacy_toggle"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            Text(hint(s))
                                .font(.caption)
                                .foregroundStyle(s == .failed ? Theme.bad : Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(Theme.c2)
                    .disabled(!s.usable)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                }
            } else {
                SubpageCard {
                    Text(L.t("session_reconnecting"))
                        .font(.subheadline)
                        .foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity)
                        .padding(16)
                }
            }
        }
    }

    private func hint(_ s: PrivacyState) -> String {
        let mac = session.os == .mac
        switch s {
        case .unavailable: return L.t(mac ? "privacy_unavailable_mac" : "privacy_unavailable")
        case .notAllowed: return L.t("privacy_not_allowed")
        case .starting: return L.t(mac ? "privacy_starting_mac" : "privacy_starting")
        case .on: return L.t("privacy_on")
        case .failed: return L.t("privacy_failed", session.privacyDetail ?? "—")
        case .off: return L.t(mac ? "privacy_off_mac" : "privacy_off")
        }
    }
}

// ───────────────────────────── ★ 电池合盖不休眠（带着走模式） ─────────────────────────────

struct BatteryAwakePage: View {
    let session: RemoteSession
    var close: (() -> Void)? = nil

    var body: some View {
        SubpageShell(title: L.t("battery_awake_title"), close: close) {
            if let b = session.batteryAwake {
                SubpageCard(footer: L.t("battery_awake_note")) {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Image(systemName: b.onAc ? "bolt.fill" : "battery.75")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(b.onAc ? Theme.good : Theme.c3)
                            Text(L.t(b.onAc ? "battery_awake_ac" : "battery_awake_batt"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            if let pct = b.batteryPct {
                                Text("\(pct)%")
                                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(pct <= 20 ? Theme.warn : Theme.c3)
                            }
                            Spacer()
                            Text(b.on ? "SleepDisabled = 1" : "SleepDisabled = 0")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.faint)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        subpageDivider

                        Toggle(isOn: Binding(get: { session.batteryAwake?.on ?? false }, set: { session.setBatteryAwake($0) })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L.t("battery_awake_title"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.text)
                                Text(L.t("battery_awake_desc"))
                                    .font(.caption)
                                    .foregroundStyle(Theme.sub)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let err = b.error, !err.isEmpty {
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundStyle(Theme.bad)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .tint(Theme.c2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                    }
                }
            } else {
                SubpageCard {
                    Text(L.t("session_reconnecting"))
                        .font(.subheadline)
                        .foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity)
                        .padding(16)
                }
            }
        }
    }
}

// ───────────────────────────── 游戏按键 ─────────────────────────────

struct GamePage: View {
    let app: AppModel
    let session: RemoteSession
    let edit: (GameLayout) -> Void
    var close: (() -> Void)? = nil
    @State private var newSheet = false
    @State private var renaming: GameLayout?
    @State private var name = ""
    @State private var deleting: GameLayout?

    private var store: GameStore { app.games }

    var body: some View {
        SubpageShell(title: L.t("menu_game"), close: close) {
            SubpageCard(footer: L.t("game_tip")) {
                Toggle(isOn: Binding(get: { store.pref(session.code).enabled }, set: { store.setEnabled(session.code, $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("game_show")).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text)
                        Text(L.t("game_show_desc")).font(.caption).foregroundStyle(Theme.sub)
                    }
                }
                .tint(Theme.c2)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }

            SubpageCard(title: L.t("game_layouts")) {
                if store.layouts.isEmpty {
                    Text(L.t("game_no_layouts"))
                        .font(.subheadline)
                        .foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                ForEach(Array(store.layouts.enumerated()), id: \.element.id) { idx, l in
                    if idx > 0 { subpageDivider }
                    let selected = (store.active(session.code)?.id ?? store.pref(session.code).layout) == l.id
                    HStack(spacing: 10) {
                        Button { store.select(session.code, l.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(selected ? Theme.c3 : Theme.faint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l.name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text)
                                    Text("\(l.items.count)").font(.caption).foregroundStyle(Theme.sub)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Menu {
                            Button { edit(l) } label: { Label(L.t("game_edit"), systemImage: "slider.horizontal.3") }
                            Button { name = l.name; renaming = l } label: { Label(L.t("rename"), systemImage: "pencil") }
                            Button { _ = store.duplicate(l) } label: { Label(L.t("game_duplicate"), systemImage: "plus.square.on.square") }
                            Button(role: .destructive) { deleting = l } label: { Label(L.t("delete"), systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                                .foregroundStyle(Theme.sub)
                                .frame(width: 36, height: 34)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
                subpageDivider
                Button { newSheet = true } label: {
                    Label(L.t("game_new"), systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.c3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle(scale: 0.98))
            }

            if let active = store.active(session.code) {
                SubpageCard {
                    Button { edit(active) } label: {
                        Label(L.t("game_edit"), systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.98))
                }
            }
        }
        .confirmationDialog(L.t("game_new_title"), isPresented: $newSheet, titleVisibility: .visible) {
            Button(L.t("game_tpl_shooter")) { create(GameTemplates.shooter()) }
            Button(L.t("game_tpl_skills")) { create(GameTemplates.skills()) }
            Button(L.t("game_tpl_arrows")) { create(GameTemplates.arrows()) }
            Button(L.t("game_tpl_blank")) { create(GameTemplates.blank()) }
        }
        .alert(L.t("rename"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(L.t("game_layout_name"), text: $name)
            Button(L.t("save")) {
                if var l = renaming, !name.trimmingCharacters(in: .whitespaces).isEmpty {
                    l.name = name.trimmingCharacters(in: .whitespaces)
                    store.update(l)
                }
                renaming = nil
            }
            Button(L.t("cancel"), role: .cancel) { renaming = nil }
        }
        .confirmationDialog(deleting.map { L.t("game_delete_title", $0.name) } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button(L.t("delete"), role: .destructive) {
                if let d = deleting { store.delete(d.id) }
                deleting = nil
            }
        }
    }

    private func create(_ l: GameLayout) {
        let added = store.add(l)
        store.select(session.code, added.id)
        if !store.pref(session.code).enabled { store.setEnabled(session.code, true) }
        if l.items.isEmpty { edit(added) }
    }
}
