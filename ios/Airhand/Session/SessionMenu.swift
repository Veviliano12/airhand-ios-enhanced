import SwiftUI
import UIKit

struct SessionMenuActions {
    var keyboard: () -> Void
    var voice: () -> Void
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
    private var hInset: CGFloat {
        isDrawer ? DesignTokens.Layout.drawerInset : DesignTokens.Layout.sheetInset
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                // 置顶固定 52pt 导航信息栏：与全部二级子页共享完全相同的顶栏高度、30pt 关闭圆钮与左右键线，推入零跳变
                pinnedHeader

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: DesignTokens.Layout.sectionGap) {
                        // 外置硬件实时遥测条（电量 / CPU 负载 / 机身热状态一眼直达，无需点进二级页）
                        if let b = session.batteryAwake {
                            telemetryStrip(b)
                        }
                        tiles
                        pages
                        sessionFooterActions
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, hInset)
                    .padding(.top, DesignTokens.Spacing.lg)
                    .padding(.bottom, DesignTokens.Spacing.xxl)
                }
                .contentMargins(.horizontal, 0, for: .scrollContent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    ShortcutsPage(session: session, close: actions.close, isDrawer: isDrawer)
                case .quality:
                    QualityPage(app: app, session: session, close: actions.close, isDrawer: isDrawer)
                case .clipboard:
                    ClipboardPage(app: app, session: session, close: actions.close, isDrawer: isDrawer)
                case .displays:
                    DisplaysPage(session: session, close: actions.close, isDrawer: isDrawer)
                case .privacy:
                    PrivacyPage(session: session, close: actions.close, isDrawer: isDrawer)
                case .batteryAwake:
                    BatteryAwakePage(session: session, close: actions.close, isDrawer: isDrawer)
                case .game:
                    GamePage(app: app, session: session, edit: actions.editGame, close: actions.close, isDrawer: isDrawer)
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

    // ── 顶部固定信息栏（与二级子页导航栏像素级对齐） ──

    private var pinnedHeader: some View {
        HStack(spacing: 10) {
            DeviceIcon(os: session.os, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(session.hostName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let s = session.stats {
                        Circle()
                            .fill(s.direct ? Theme.good : Theme.warn)
                            .frame(width: 6, height: 6)
                            .shadow(color: (s.direct ? Theme.good : Theme.warn).opacity(0.85), radius: 3)
                    }
                }
                Text(statsLine)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.sub)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let close = actions.close {
                ObsidianCircleButton(
                    icon: "xmark",
                    size: DesignTokens.Layout.navButtonSize,
                    iconSize: 11.5,
                    tint: Color.white.opacity(0.78),
                    accessibilityLabelText: L.t("close"),
                    action: close
                )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: DesignTokens.Layout.navBarHeight)
        .padding(.top, isDrawer ? 0 : 6)
        .padding(.horizontal, hInset)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DesignTokens.Stroke.hairline)
                .frame(height: 0.5)
        }
    }

    // ── 外置实时硬件遥测条（电量 / CPU / 热状态，iOS Widget 三栏美学，点击直达合盖随身走） ──

    private func thermalMeta(_ level: Int?) -> (label: String, color: Color, icon: String) {
        switch level {
        case 0: return (L.t("thermal_nominal"), DesignTokens.Semantic.thermalNominal, "thermometer.low")
        case 1: return (L.t("thermal_fair"), DesignTokens.Semantic.thermalFair, "thermometer.medium")
        case 2: return (L.t("thermal_serious"), DesignTokens.Semantic.thermalSerious, "thermometer.high")
        case 3: return (L.t("thermal_critical"), DesignTokens.Semantic.thermalCritical, "flame.fill")
        default: return (L.t("thermal_unknown"), Theme.sub, "thermometer")
        }
    }

    private func cpuTone(_ pct: Int) -> Color {
        if pct >= 85 { return DesignTokens.Semantic.thermalCritical }
        if pct >= 65 { return DesignTokens.Semantic.thermalFair }
        return DesignTokens.Semantic.thermalNominal
    }

    private func telemetryStrip(_ b: BatteryAwakeState) -> some View {
        let thermal = thermalMeta(b.thermalLevel)
        let cpuCol = b.cpuPct.map(cpuTone) ?? Theme.sub
        let battCol: Color = b.onAc ? Theme.good : ((b.batteryPct ?? 100) <= 20 ? Theme.warn : Theme.c3)

        return NavigationLink(value: MenuRoute.batteryAwake) {
            ObsidianCard(cornerRadius: DesignTokens.Radius.lg) {
                HStack(spacing: 0) {
                    // 1. 供电 / 电量
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: b.onAc ? "bolt.fill" : "battery.75")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(battCol)
                            Text(b.batteryPct.map { "\($0)%" } ?? "AC")
                                .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.text)
                        }
                        Text(b.on ? L.t("telemetry_awake_on") : L.t(b.onAc ? "battery_awake_ac" : "battery_awake_batt"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(b.on ? Theme.c3 : Theme.sub)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12)
                    .padding(.trailing, 8)

                    Rectangle().fill(DesignTokens.Stroke.hairline).frame(width: 0.5, height: 28)

                    // 2. 系统 CPU 占用 + 迷你实时条
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Image(systemName: "cpu")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(cpuCol)
                            Text(b.cpuPct.map { "\($0)%" } ?? "—")
                                .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.text)
                        }
                        GeometryReader { geo in
                            let ratio = CGFloat(min(max(b.cpuPct ?? 0, 0), 100)) / 100.0
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.09))
                                Capsule()
                                    .fill(cpuCol)
                                    .frame(width: max(ratio * geo.size.width, ratio > 0 ? 4 : 0))
                            }
                        }
                        .frame(height: 3.5)
                        .animation(DesignTokens.Motion.banner, value: b.cpuPct)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)

                    Rectangle().fill(DesignTokens.Stroke.hairline).frame(width: 0.5, height: 28)

                    // 3. 机身热压力（及可选温度）
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: thermal.icon)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(thermal.color)
                            Text(thermal.label)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(thermal.color)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Text(b.tempC.map { String(format: "%.1f°C", $0) } ?? L.t("telemetry_thermal"))
                            .font(.system(size: 10, weight: .medium, design: b.tempC != nil ? .monospaced : .default))
                            .foregroundStyle(Theme.sub)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 10)
                    .padding(.trailing, 10)
                }
                .padding(.vertical, 11)
            }
        }
        .buttonStyle(TactileButtonStyle(scale: 0.98))
    }

    private var statsLine: String {
        var parts: [String] = []
        if let e = session.encoder { parts.append(e.codec.short) }
        if let s = session.stats {
            parts.append("\(Int(s.fps.rounded()))fps")
            if let r = s.rttMs { parts.append(L.t("latency_ms", Int(r.rounded()))) }
            parts.append(s.direct ? L.t("path_direct") : L.t("path_relayed"))
        }
        return parts.isEmpty ? (session.hostOs.isEmpty ? Code.format(session.code) : session.hostOs) : parts.joined(separator: " · ")
    }

    // ── 宫格快捷区（严格 4 列满排对称，消灭 4+1 孤儿格与 4+3 缺口格） ──

    private func gridColumns(_ count: Int) -> [GridItem] {
        let gap: CGFloat = isDrawer ? DesignTokens.Spacing.sm : 10
        return Array(repeating: GridItem(.flexible(), spacing: gap), count: count)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.sub)
            .padding(.horizontal, 6)
    }

    private var tiles: some View {
        let gap: CGFloat = isDrawer ? DesignTokens.Spacing.sm : 10
        return VStack(alignment: .leading, spacing: DesignTokens.Layout.sectionGap) {
            // 1. 常用操作：严格 4 格满排（键盘 / 语音输入 / 截图批注 / 操控模式），零孤儿格
            if !session.viewOnly || computer {
                VStack(alignment: .leading, spacing: DesignTokens.Layout.sectionHeaderGap) {
                    sectionLabel(L.t("menu_sec_quick"))
                    LazyVGrid(columns: gridColumns(4), spacing: gap) {
                        if !session.viewOnly {
                            tile("keyboard", L.t("menu_keyboard")) { actions.keyboard() }
                            tile("waveform.circle", L.t("menu_voice")) { actions.voice() }
                            tile("camera.viewfinder", L.t("menu_screenshot")) { actions.screenshot() }
                        }
                        if computer {
                            tile(ui.effectiveMode == "touch" ? "hand.point.up.left" : "rectangle.and.hand.point.up.left",
                                 ui.effectiveMode == "touch" ? L.t("mode_touch") : L.t("mode_trackpad")) {
                                actions.mode(ui.effectiveMode == "touch" ? "trackpad" : "touch")
                            }
                        }
                    }
                }
            }

            // 2. 设备与画面：媒体与画面控制 4 列整齐矩阵（iPhone 连 Mac 刚好 4×2 = 8 格满排）
            VStack(alignment: .leading, spacing: DesignTokens.Layout.sectionHeaderGap) {
                sectionLabel(L.t("menu_sec_device"))
                LazyVGrid(columns: gridColumns(4), spacing: gap) {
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
                    tile("arrow.down.right.and.arrow.up.left", L.t("menu_fit")) { actions.fit() }
                    if let r = actions.rotate { tile("rotate.right", L.t("menu_rotate"), action: r) }
                    if computer {
                        tile(session.mouseLock ? "lock.fill" : "lock.open", L.t("menu_mouse_lock"), on: session.mouseLock) {
                            session.mouseLock.toggle()
                        }
                    }
                    if !session.viewOnly {
                        tile("doc.badge.arrow.up", L.t("menu_files")) { actions.files() }
                    }
                }
            }
        }
    }

    private func tile(_ icon: String, _ title: String, on: Bool = false, dim: Bool = false, tint: Color = Theme.text,
                      action: @escaping () -> Void) -> some View {
        ObsidianTile(icon: icon, title: title, isDrawer: isDrawer, on: on, dim: dim, tint: tint, action: action)
    }

    // ── 偏好与高级（对标 iOS 设置 InsetGrouped：28pt 圆角彩标 + 54pt 对齐文字起始线分割线） ──

    private var insetDivider: some View {
        Divider()
            .overlay(DesignTokens.Stroke.hairline)
            .padding(.leading, DesignTokens.Layout.rowDividerInset)
    }

    private var pages: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Layout.sectionHeaderGap) {
            sectionLabel(L.t("menu_sec_more"))
            ObsidianCard(cornerRadius: DesignTokens.Radius.lg) {
                if !session.viewOnly {
                    NavigationLink(value: MenuRoute.shortcuts) { row("command", L.t("menu_shortcuts")) }
                    insetDivider
                }
                NavigationLink(value: MenuRoute.quality) {
                    row("sparkles.tv", L.t("menu_quality"), value: Preset.match(session.quality).map { L.t("preset_\($0.rawValue)") })
                }
                if !session.viewOnly {
                    insetDivider
                    NavigationLink(value: MenuRoute.clipboard) { row("doc.on.clipboard", L.t("menu_clipboard")) }
                }
                if let b = session.batteryAwake, !session.viewOnly {
                    insetDivider
                    NavigationLink(value: MenuRoute.batteryAwake) {
                        row(b.on ? "bolt.circle.fill" : "bolt.circle", L.t("battery_awake_title"), value: L.t(b.on ? "on" : "off"))
                    }
                }
                if let p = session.privacyState, !session.viewOnly {
                    insetDivider
                    NavigationLink(value: MenuRoute.privacy) {
                        row(p.active ? "lock.shield.fill" : "lock.shield", L.t("privacy_toggle"), value: L.t(p.active ? "on" : "off"))
                    }
                }
                if computer && !session.viewOnly {
                    insetDivider
                    NavigationLink(value: MenuRoute.game) {
                        row("gamecontroller", L.t("menu_game"), value: app.games.pref(session.code).enabled ? L.t("on") : L.t("off"))
                    }
                }
                insetDivider
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    actions.tips()
                } label: {
                    row("hand.raised", L.t("menu_help"))
                }
                .buttonStyle(TactileButtonStyle(scale: 0.99))
            }
        }
    }

    // ── 底部会话双胶囊（2 等分中缝精确对齐上方 4 列中轴线，物理隔离危险断开操作） ──

    private var sessionFooterActions: some View {
        HStack(spacing: isDrawer ? DesignTokens.Spacing.sm : 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                actions.minimize()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.portrait.and.arrow.forward")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L.t("menu_minimize"))
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(DesignTokens.Surface.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                        .stroke(DesignTokens.Stroke.hairline, lineWidth: 0.65)
                )
            }
            .buttonStyle(TactileButtonStyle(scale: 0.96))

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                actions.disconnect()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L.t("disconnect"))
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(Theme.bad)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.bad.opacity(0.12), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                        .stroke(Theme.bad.opacity(0.28), lineWidth: 0.65)
                )
            }
            .buttonStyle(TactileButtonStyle(scale: 0.96))
        }
    }

    private func row(_ icon: String, _ title: String, value: String? = nil) -> some View {
        HStack(spacing: DesignTokens.Layout.rowIconGap) {
            ZStack {
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(Theme.c3.opacity(0.13))
                    .frame(width: DesignTokens.Layout.rowIconBox, height: DesignTokens.Layout.rowIconBox)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.c3)
            }
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(Theme.text)
            Spacer()
            if let value {
                Text(value)
                    .foregroundStyle(Theme.sub)
                    .font(.system(size: 13, weight: .regular))
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, DesignTokens.Layout.rowHorizontalPadding)
        .frame(minHeight: isDrawer ? 46 : 50)
        .contentShape(Rectangle())
    }
}

private typealias SubpageShell<Content: View> = ObsidianSubpageShell<Content>
private typealias SubpageCard<Content: View> = ObsidianCard<Content>

private var subpageDivider: some View {
    Divider().overlay(Color.white.opacity(0.07)).padding(.leading, 14)
}

// ───────────────────────────── 快捷键 ─────────────────────────────

struct ShortcutsPage: View {
    let session: RemoteSession
    var close: (() -> Void)? = nil
    var isDrawer: Bool = true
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
        SubpageShell(title: L.t("menu_shortcuts"), close: close, isDrawer: isDrawer) {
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
    var isDrawer: Bool = true

    var body: some View {
        SubpageShell(title: L.t("menu_quality"), close: close, isDrawer: isDrawer) {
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
    var isDrawer: Bool = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SubpageShell(title: L.t("menu_clipboard"), close: close, isDrawer: isDrawer) {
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
    var isDrawer: Bool = true

    var body: some View {
        SubpageShell(title: L.t("menu_displays"), close: close, isDrawer: isDrawer) {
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
    var isDrawer: Bool = true

    var body: some View {
        SubpageShell(title: L.t("privacy_toggle"), close: close, isDrawer: isDrawer) {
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
    var isDrawer: Bool = true

    private func thermalInfo(_ level: Int?) -> (label: String, color: Color) {
        switch level {
        case 0: return (L.t("thermal_nominal"), DesignTokens.Semantic.thermalNominal)
        case 1: return (L.t("thermal_fair"), DesignTokens.Semantic.thermalFair)
        case 2: return (L.t("thermal_serious"), DesignTokens.Semantic.thermalSerious)
        case 3: return (L.t("thermal_critical"), DesignTokens.Semantic.thermalCritical)
        default: return (L.t("thermal_unknown"), Theme.sub)
        }
    }

    var body: some View {
        SubpageShell(title: L.t("battery_awake_title"), close: close, isDrawer: isDrawer) {
            if let b = session.batteryAwake {
                let t = thermalInfo(b.thermalLevel)
                ObsidianCard(footer: L.t("battery_awake_note")) {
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
                            if let cpu = b.cpuPct {
                                Text("CPU \(cpu)%")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.sub)
                            }
                            Text(t.label)
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(t.color)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(t.color.opacity(0.14), in: Capsule())
                        }
                        .padding(.horizontal, DesignTokens.Layout.rowHorizontalPadding)
                        .padding(.vertical, 11)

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
                        .padding(.horizontal, DesignTokens.Layout.rowHorizontalPadding)
                        .padding(.vertical, 13)
                    }
                }
            } else {
                ObsidianCard {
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
    var isDrawer: Bool = true
    @State private var newSheet = false
    @State private var renaming: GameLayout?
    @State private var name = ""
    @State private var deleting: GameLayout?

    private var store: GameStore { app.games }

    var body: some View {
        SubpageShell(title: L.t("menu_game"), close: close, isDrawer: isDrawer) {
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
