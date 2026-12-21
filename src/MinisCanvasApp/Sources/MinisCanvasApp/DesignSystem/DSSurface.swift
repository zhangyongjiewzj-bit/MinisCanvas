import SwiftUI

// MARK: - 表面、边框、阴影
//
// 层次靠“亮度阶梯 + 细边 + 柔影”：
//   S0 凹陷（侧栏/信息栏/状态栏） S1 内容底（对话区） S2 卡片/输入框 S3 浮层。
// 规则：每个“面”最多一条边——靠边框或靠阴影，不叠加成三重（描边 + 填充 + 竖条）。
// 浮层先用不透明 S3 底色，不加系统材质，保证文字对比度合同不被透出的桌面破坏。

enum DSSurfaceLevel: Sendable {
    case s0, s1, s2, s3

    /// 无显式半径时的默认圆角：S0/S1 是整块底（0），S2/S3 是卡片/浮层（md）。
    var defaultRadius: CGFloat {
        switch self {
        case .s0, .s1: 0
        case .s2, .s3: DS.Radius.md
        }
    }

    fileprivate var hasBorder: Bool { self == .s2 || self == .s3 }

    fileprivate var shadow: DSShadowLevel? {
        switch self {
        case .s0, .s1: nil
        case .s2: .sm
        case .s3: .md
        }
    }

    fileprivate func fill(in ds: DSColors) -> Color {
        switch self {
        case .s0: ds.surface.sidebar
        case .s1: ds.surface.canvas
        case .s2: ds.surface.card
        case .s3: ds.surface.popover
        }
    }
}

/// 阴影三档，黑色基底，层级越高越柔越长。暗色下阴影更深，但主要靠“更亮的表面 + 边框”表达层级。
enum DSShadowLevel: Sendable {
    /// 卡片、输入卡片（再配边框）。
    case sm
    /// 弹出菜单、悬浮条、Popover。
    case md
    /// 浮动侧栏/面板、Sheet、命令面板。
    case lg

    fileprivate func spec(isDark: Bool) -> (color: Color, radius: CGFloat, y: CGFloat) {
        switch self {
        case .sm: (Color.black.opacity(isDark ? 0.30 : 0.05), 2, 1)
        case .md: (Color.black.opacity(isDark ? 0.40 : 0.08), 12, 4)
        case .lg: (Color.black.opacity(isDark ? 0.50 : 0.12), 24, 8)
        }
    }
}

private struct DSSurfaceModifier: ViewModifier {
    let level: DSSurfaceLevel
    let radius: CGFloat?
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let ds = DSColors.resolve(theme, colorScheme: colorScheme)
        let shape = DS.Radius.shape(radius ?? level.defaultRadius)
        let fill = level.fill(in: ds)
        let shadow = level.shadow?.spec(isDark: ds.isDark)
        content
            .background {
                if let shadow {
                    shape.fill(fill).shadow(color: shadow.color, radius: shadow.radius, x: 0, y: shadow.y)
                } else {
                    shape.fill(fill)
                }
            }
            .overlay {
                if level.hasBorder {
                    shape.strokeBorder(ds.border, lineWidth: 1)
                }
            }
    }
}

private struct DSShadowModifier: ViewModifier {
    let level: DSShadowLevel
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let spec = level.spec(isDark: DSColors.resolve(theme, colorScheme: colorScheme).isDark)
        content.shadow(color: spec.color, radius: spec.radius, x: 0, y: spec.y)
    }
}

/// 列表行背景：悬停 → 悬停填充，选中 → 强调色浅填充（不描边）。填充变化用 `MinisMotion` 的快速淡入淡出。
private struct DSRowBackgroundModifier: ViewModifier {
    enum RowState: Equatable { case idle, hovered, selected }

    let isSelected: Bool
    let isHovered: Bool
    let radius: CGFloat
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let ds = DSColors.resolve(theme, colorScheme: colorScheme)
        let state: RowState = isSelected ? .selected : (isHovered ? .hovered : .idle)
        let fill: Color = switch state {
        case .idle: .clear
        case .hovered: ds.fill.hover
        case .selected: ds.fill.selected
        }
        content.background {
            DS.Radius.shape(radius).fill(fill).minisAnimation(.quick, value: state)
        }
    }
}

private struct DSFocusRingModifier: ViewModifier {
    let isFocused: Bool
    let radius: CGFloat
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let ds = DSColors.resolve(theme, colorScheme: colorScheme)
        content.overlay {
            DS.Radius.shape(radius)
                .strokeBorder(ds.accent.ring, lineWidth: 2)
                .padding(-1)
                .opacity(isFocused ? 1 : 0)
                .minisAnimation(.quick, value: isFocused)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// 背景 + 边框 + 阴影一次到位：`.dsSurface(.s2)`、`.dsSurface(.s3, radius: DS.Radius.lg)`。
    /// 半径不传时 S0/S1 为 0，S2/S3 为 `DS.Radius.md`。
    func dsSurface(_ level: DSSurfaceLevel, radius: CGFloat? = nil) -> some View {
        modifier(DSSurfaceModifier(level: level, radius: radius))
    }

    /// 单独加阴影：`.dsShadow(.md)`。
    func dsShadow(_ level: DSShadowLevel) -> some View {
        modifier(DSShadowModifier(level: level))
    }

    /// 列表行的悬停/选中背景：`.dsRowBackground(isSelected: sel, isHovered: hover)`。
    func dsRowBackground(
        isSelected: Bool, isHovered: Bool, radius: CGFloat = DS.Radius.sm
    ) -> some View {
        modifier(DSRowBackgroundModifier(isSelected: isSelected, isHovered: isHovered, radius: radius))
    }

    /// 焦点环：强调色 45%、2pt、外扩 1pt。
    func dsFocusRing(_ isFocused: Bool, radius: CGFloat = DS.Radius.sm) -> some View {
        modifier(DSFocusRingModifier(isFocused: isFocused, radius: radius))
    }
}

/// 统一分隔线（边框色，1pt），替代 `Divider()`。
struct DSDivider: View {
    var axis: Axis = .horizontal
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = DSColors.resolve(theme, colorScheme: colorScheme).border
        switch axis {
        case .horizontal:
            Rectangle().fill(color).frame(height: 1)
        case .vertical:
            Rectangle().fill(color).frame(width: 1)
        }
    }
}
