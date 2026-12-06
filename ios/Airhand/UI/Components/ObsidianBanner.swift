import SwiftUI
import UIKit

/// 统一悬浮提示/告警胶囊（摄像头直播、过热告警、Toast、权限提醒均复用此组件，文字绝不被压缩为 0 宽）
struct ObsidianBanner: View {
    enum Leading {
        case icon(String, Color)
        case liveDot(Color)
        case none
    }

    let leading: Leading
    let text: String
    var actionTitle: String? = nil
    var actionDestructive: Bool = false
    var onAction: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    var cornerRadius: CGFloat = DesignTokens.Radius.pill
    var lineLimit: Int = 2

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            switch leading {
            case .icon(let name, let color):
                Image(systemName: name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color)
            case .liveDot(let color):
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .shadow(color: color.opacity(0.9), radius: 5)
            case .none:
                EmptyView()
            }

            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(lineLimit)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)

            if let actionTitle, let onAction {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onAction()
                } label: {
                    Text(actionTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            if actionDestructive {
                                Capsule().fill(Theme.bad)
                            } else {
                                Capsule().fill(Theme.gradient)
                            }
                        }
                }
                .buttonStyle(TactileButtonStyle(scale: 0.92))
            }

            if let onDismiss {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.74))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(TactileButtonStyle(scale: 0.9))
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, actionTitle != nil || onDismiss != nil ? 8 : 13)
        .padding(.vertical, 8)
        .background(ObsidianGlass(cornerRadius: cornerRadius, opacity: 0.91))
    }
}
