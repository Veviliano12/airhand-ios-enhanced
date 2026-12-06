import SwiftUI
import UIKit

/// 统一曜石宫格磁贴（抽屉与底部菜单快捷操作按钮）
struct ObsidianTile: View {
    let icon: String
    let title: String
    var isDrawer: Bool = true
    var on: Bool = false
    var dim: Bool = false
    var tint: Color = Theme.text
    let action: () -> Void

    var body: some View {
        let isDanger = (tint == Theme.bad)
        let radius: CGFloat = isDrawer ? DesignTokens.Radius.md : DesignTokens.Radius.lg
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: isDrawer ? 6 : 8) {
                Image(systemName: icon)
                    .font(.system(size: isDrawer ? 16.5 : 19.5, weight: .semibold))
                    .foregroundStyle(on ? .white : tint)
                Text(title)
                    .font(.system(size: isDrawer ? 10.5 : 11.5, weight: .medium))
                    .foregroundStyle(on ? .white : (isDanger ? Theme.bad.opacity(0.92) : Theme.text.opacity(0.84)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: isDrawer ? 58 : 70)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(
                        on ? AnyShapeStyle(Theme.gradient) :
                            (isDanger ? AnyShapeStyle(Theme.bad.opacity(0.11)) : AnyShapeStyle(DesignTokens.Surface.tile))
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(
                        on ? DesignTokens.Stroke.strong :
                            (isDanger ? Theme.bad.opacity(0.24) : DesignTokens.Stroke.hairline),
                        lineWidth: 0.65
                    )
            )
            .shadow(color: on ? Theme.c2.opacity(0.28) : .clear, radius: 7, y: 2)
            .opacity(dim ? 0.48 : 1)
        }
        .buttonStyle(TactileButtonStyle(scale: 0.94))
    }
}
