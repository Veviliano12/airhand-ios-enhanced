import SwiftUI

/// 统一曜石分组卡片：支持可选分组标题与底部说明文字，用于抽屉一级列表及全部二级设置页
struct ObsidianCard<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    var cornerRadius: CGFloat = DesignTokens.Radius.lg
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Layout.sectionHeaderGap) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.sub)
                    .padding(.horizontal, 12)
            }
            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity)
            .background(DesignTokens.Surface.card, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(DesignTokens.Stroke.cardGradient, lineWidth: 0.65)
            )
            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(Theme.faint)
                    .lineSpacing(2)
                    .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
