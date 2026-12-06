import SwiftUI

/// Airhand iOS 统一设计令牌：集中管理暗色层级底色、边框、圆角、间距、语义色与动效参数。
/// 所有 Session 与 UI 模块只引用此处令牌，禁止散落硬编码 `Color(hex:)`。
enum DesignTokens {
    /// 暗色表面层级（由深到浅）
    enum Surface {
        /// 最底层纯暗背景（截图编辑器、全屏暗幕底）
        static let canvas = Color(hex: 0x06080F)
        /// 曜石玻璃底色（悬浮胶囊、提示条、底部工具栏）
        static let chrome = Color(hex: 0x0B0E17)
        /// 嵌入式输入槽底色（单行文字输入条）
        static let input = Color(hex: 0x090B12)
        /// 一级卡片底色（抽屉列表组、二级页卡片、工具栏分组胶囊）
        static let card = Color(hex: 0x151A28)
        /// 磁贴底色（菜单快捷宫格）
        static let tile = Color(hex: 0x161B29)
        /// 键盘停靠栏底色（紧贴 iOS 深色系统键盘）
        static let dock = Color(hex: 0x1A1C23)
        /// 键帽：标准浅灰暗面
        static let keyNormal = Color(hex: 0x262C3D)
        /// 键帽：功能/次要暗面
        static let keyMuted = Color(hex: 0x1E2332)
        /// 键帽：强调蓝暗面
        static let keyAccent = Color(hex: 0x1A2945)
    }

    /// 语义强调色
    enum Semantic {
        /// 摄像头直播 / 语音录音红点
        static let liveDot = Color(hex: 0xFF4D6D)
        /// 键盘输入条 / 语音识别高亮青
        static let cyanGlow = Color(hex: 0x5CE1FF)
        /// 热压力等级：正常 / 偏温 / 过热 / 严重过热
        static let thermalNominal = Theme.good
        static let thermalFair = Theme.c3
        static let thermalSerious = Theme.warn
        static let thermalCritical = Theme.bad
    }

    /// 边框与高光描边
    enum Stroke {
        static let hairline = Color.white.opacity(0.08)
        static let subtle = Color.white.opacity(0.12)
        static let medium = Color.white.opacity(0.18)
        static let strong = Color.white.opacity(0.24)
        static let glassGradient = LinearGradient(
            colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
            startPoint: .top,
            endPoint: .bottom
        )
        static let cardGradient = LinearGradient(
            colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// 统一圆角尺度
    enum Radius {
        static let xs: CGFloat = 7
        static let sm: CGFloat = 10
        static let md: CGFloat = 13
        static let lg: CGFloat = 15
        static let xl: CGFloat = 18
        static let drawer: CGFloat = 24
        static let pill: CGFloat = 999
    }

    /// 统一间距尺度（遵循 iOS 8pt 网格与格式塔 1:3 组内/组间比例）
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
    }

    /// 统一布局基准线（保证一级菜单与全部二级子页左右键线、顶栏高度、圆钮坐标 100% 重合）
    enum Layout {
        static let navBarHeight: CGFloat = 52
        static let navButtonSize: CGFloat = 30
        static let drawerInset: CGFloat = 16
        static let sheetInset: CGFloat = 20
        static let sectionHeaderGap: CGFloat = 7
        static let sectionGap: CGFloat = 20
        static let subpageCardGap: CGFloat = 16
        static let rowHorizontalPadding: CGFloat = 14
        static let rowIconBox: CGFloat = 28
        static let rowIconGap: CGFloat = 12
        static let rowDividerInset: CGFloat = 54 // 14 + 28 + 12，精准对齐文字起始线（对标 iOS 设置）
    }

    /// 统一动效曲线
    enum Motion {
        static let tactile = Animation.spring(response: 0.22, dampingFraction: 0.72)
        static let pill = Animation.spring(response: 0.30, dampingFraction: 0.82)
        static let banner = Animation.spring(response: 0.28, dampingFraction: 0.85)
    }
}
