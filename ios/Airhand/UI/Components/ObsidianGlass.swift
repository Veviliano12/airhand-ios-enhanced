import SwiftUI

/// 统一触感按压样式：精致物理回弹微缩（适用于胶囊按钮、工具栏键帽、抽屉磁贴与圆形按钮）
struct TactileButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .animation(DesignTokens.Motion.tactile, value: configuration.isPressed)
    }
}

/// 高对比曜石玻璃底板：无论背后远程画面是纯白网页还是深色 IDE，文字与边界始终清晰锐利
struct ObsidianGlass: View {
    var cornerRadius: CGFloat = DesignTokens.Radius.pill
    var opacity: Double = 0.86

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(.thinMaterial)
            shape.fill(DesignTokens.Surface.chrome.opacity(opacity))
        }
        .overlay(
            shape.stroke(DesignTokens.Stroke.glassGradient, lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.46), radius: 14, y: 5)
    }
}
