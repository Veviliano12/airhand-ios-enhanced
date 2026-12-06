import SwiftUI
import UIKit

/// 统一曜石圆形图标按钮（抽屉关闭、二级页返回/关闭、截图取消、语音浮条操作）
struct ObsidianCircleButton: View {
    let icon: String
    var size: CGFloat = 30
    var iconSize: CGFloat = 12
    var tint: Color = Color.white.opacity(0.84)
    var accent: Bool = false
    var accessibilityLabelText: String? = nil
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(accent ? .white : tint)
                .frame(width: size, height: size)
                .background {
                    if accent {
                        Circle().fill(Theme.gradient)
                    } else {
                        Circle().fill(Color.white.opacity(0.09))
                    }
                }
                .overlay(
                    Circle().stroke(accent ? DesignTokens.Stroke.strong : DesignTokens.Stroke.subtle, lineWidth: 0.7)
                )
        }
        .buttonStyle(TactileButtonStyle(scale: 0.9))
        .accessibilityLabel(accessibilityLabelText ?? icon)
    }
}
