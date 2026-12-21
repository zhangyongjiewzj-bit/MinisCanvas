import SwiftUI

// MARK: - 界面设计令牌：命名空间与间距（2026-12-07 界面重构第 0 批）
//
// 全部是纯常量，不含业务依赖。视图里的间距、行高、图标字号只从这里取，
// 不再直接写数字。字号见 DSTypography.swift，圆角见 DSRadius.swift，
// 颜色见 DSColors.swift，表面/边框/阴影见 DSSurface.swift，动效见 MinisMotion.swift。

/// 设计令牌命名空间：`DS.Spacing.s8`、`DS.Radius.md`、`DS.Row.compact`、`DS.IconSize.md`。
enum DS {
    /// 4 点网格。只允许这 7 个值；旧值 6、7 改 8，10 改 12，14 改 16，1/2/3/5 按位置改 4 或 0。
    enum Spacing {
        static let s4: CGFloat = 4
        static let s8: CGFloat = 8
        static let s12: CGFloat = 12
        static let s16: CGFloat = 16
        static let s20: CGFloat = 20
        static let s24: CGFloat = 24
        static let s32: CGFloat = 32
    }

    /// 固定行高：侧栏条目/菜单项、设置行/表格行、可点击大行/审批项。
    enum Row {
        static let compact: CGFloat = 28
        static let regular: CGFloat = 32
        static let comfortable: CGFloat = 40
    }

    /// 图标字号阶梯（不属于文字阶梯；图标由 `MinisIconView(size:)` 自己决定大小）。
    enum IconSize {
        static let xs: CGFloat = 12
        static let sm: CGFloat = 14
        static let md: CGFloat = 16
        static let lg: CGFloat = 20
        static let xl: CGFloat = 28
        static let hero: CGFloat = 44
    }
}
