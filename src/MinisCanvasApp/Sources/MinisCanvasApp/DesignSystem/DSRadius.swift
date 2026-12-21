import SwiftUI

extension DS {
    /// 圆角三级，另有胶囊（用 `Capsule()` / `Circle()`）。一律 `.continuous`。
    /// sm：按钮、输入框、列表行、标签、缩略图；md：卡片、输入卡片、工具卡片、代码块、气泡、菜单；
    /// lg：Sheet、浮动面板、命令面板。
    /// 卡片套卡片时内层半径 = 外层半径 − 内边距，避免不同心。
    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 14

        /// 连续曲率的圆角矩形，例如 `.clipShape(DS.Radius.shape(DS.Radius.md))`。
        static func shape(_ radius: CGFloat) -> RoundedRectangle {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
        }
    }
}
