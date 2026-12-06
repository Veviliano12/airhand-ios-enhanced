import SwiftUI

/// 统一的二级页面容器：
/// - 置顶固定 52pt 导航栏，ZStack 几何居中标题，左 `<` 右 `×` 严格对齐内容卡片左右键线
/// - 最外层容器与 ScrollView 统一忽略水平安全区，彻底消除横屏 NavigationStack 推入时右侧按钮向内偏移/跳变
struct ObsidianSubpageShell<Content: View>: View {
    let title: String
    let close: (() -> Void)?
    var isDrawer: Bool = true
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    private var hInset: CGFloat {
        isDrawer ? DesignTokens.Layout.drawerInset : DesignTokens.Layout.sheetInset
    }

    var body: some View {
        VStack(spacing: 0) {
            // 置顶 52pt 导航栏：与主菜单顶栏共享同一高度、圆钮规格(30pt)与水平键线，推入零跳变
            ZStack {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .padding(.horizontal, 44)

                HStack {
                    ObsidianCircleButton(
                        icon: "chevron.left",
                        size: DesignTokens.Layout.navButtonSize,
                        iconSize: 12.5,
                        tint: Color.white.opacity(0.88),
                        accessibilityLabelText: L.t("back")
                    ) {
                        dismiss()
                    }

                    Spacer()

                    if let close {
                        ObsidianCircleButton(
                            icon: "xmark",
                            size: DesignTokens.Layout.navButtonSize,
                            iconSize: 11.5,
                            tint: Color.white.opacity(0.78),
                            accessibilityLabelText: L.t("close"),
                            action: close
                        )
                    } else {
                        Color.clear.frame(
                            width: DesignTokens.Layout.navButtonSize,
                            height: DesignTokens.Layout.navButtonSize
                        )
                    }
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

            ScrollView(showsIndicators: false) {
                VStack(spacing: DesignTokens.Layout.subpageCardGap) {
                    content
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
