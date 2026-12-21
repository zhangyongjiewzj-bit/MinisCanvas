import SwiftUI
import AppKit

// MARK: - 动效令牌（时长、曲线、减少动态效果退化）
//
// 所有动画只从这里取时长和曲线，不再在视图里写裸的 `withAnimation(.easeInOut…)`。
//
// 时长：快 120 / 标准 200 / 慢 320 毫秒；退出比进入快（进入标准 200，退出快 120）。
// 曲线：出现用缓出，消失用缓入；位移和尺寸变化用不回弹的弹簧（response 0.32, damping 0.86）。
// 系统开了“减少动态效果”时：去掉位移、缩放、弹簧，只留 ≤120ms 的淡入淡出；尺寸/位移动画瞬切。
//
// 明确不加动画的地方（会卡或会出错，不要往这里加）：流式文字逐字淡入、转录区跟随滚到底、
// 转录区里的展开收起、拖拽调分栏宽度、任何对 NSSplitView 的动画、NSTextView 本身。
// 这些地方需要关闭外层传下来的动画时用 `.minisInstant()`。

enum MinisMotion {
    /// 时长（秒）。
    enum Duration {
        static let fast: Double = 0.12
        static let standard: Double = 0.20
        static let slow: Double = 0.32
    }

    /// 动画令牌。视图里用 `.minisAnimation(token, value:)`；非视图代码用 `MinisMotion.animate`。
    enum Token: Sendable {
        /// 出现：缓出，标准时长。
        case appear
        /// 消失：缓入，快速。
        case disappear
        /// 悬停、按下、选中色、图标态切换：缓出，快速。
        case quick
        /// 位移和尺寸变化（面板滑入、卡片高度变化）：弹簧，无回弹。
        case settle
        /// 按下/松开的缩放：短弹簧。
        case tap

        /// 不考虑“减少动态效果”时的动画。
        var base: Animation {
            switch self {
            case .appear: MinisMotion.enter(Duration.standard)
            case .disappear: MinisMotion.exit(Duration.fast)
            case .quick: MinisMotion.enter(Duration.fast)
            case .settle: .spring(response: 0.32, dampingFraction: 0.86)
            case .tap: .spring(response: 0.18, dampingFraction: 0.9)
            }
        }

        /// 驱动位移/尺寸/缩放的令牌：减少动态效果时直接瞬切（返回 nil）。
        var movesGeometry: Bool {
            switch self {
            case .settle, .tap: true
            case .appear, .disappear, .quick: false
            }
        }

        /// 生效的动画。减少动态效果时：透明度/颜色类令牌压成 ≤120ms 淡入淡出，几何类令牌为 nil。
        func animation(reduceMotion: Bool) -> Animation? {
            guard reduceMotion else { return base }
            return movesGeometry ? nil : MinisMotion.enter(Duration.fast)
        }
    }

    /// 缓出（起步快、收尾柔）：所有进入、出现。
    static func enter(_ duration: Double = Duration.standard) -> Animation {
        .timingCurve(0.2, 0, 0, 1, duration: duration)
    }

    /// 缓入：所有退出、消失。
    static func exit(_ duration: Double = Duration.fast) -> Animation {
        .timingCurve(0.4, 0, 1, 1, duration: duration)
    }

    // 便捷取值（不考虑减少动态效果；视图里优先用 `.minisAnimation`，它会读环境）。
    static var appear: Animation { Token.appear.base }
    static var disappear: Animation { Token.disappear.base }
    static var quick: Animation { Token.quick.base }
    static var settle: Animation { Token.settle.base }
    static var tap: Animation { Token.tap.base }

    /// 系统当前是否开了“减少动态效果”。给不能读 SwiftUI 环境的代码（AppKit 回调、静态函数）用。
    @MainActor
    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// `withAnimation` 的替代：按令牌取动画并自动处理减少动态效果。
    @MainActor
    static func animate<Result>(_ token: Token, _ body: () throws -> Result) rethrows -> Result {
        try withAnimation(token.animation(reduceMotion: reduceMotion), body)
    }
}

// MARK: - 转场

/// 转场种类。通过 `.minisTransition(_:)` 使用，内部读“减少动态效果”：开启时一律退化为纯淡入淡出。
enum MinisTransitionKind: Sendable {
    /// 淡入淡出。
    case fade
    /// 卡片（审批卡、子任务卡、待办卡、排队消息、提示条）：进 = 淡入 + 自下上移 6pt，出 = 淡出。
    case card
    /// 覆盖式面板：从指定边缘滑入，出 = 淡出。
    case panel(Edge)

    func transition(reduceMotion: Bool) -> AnyTransition {
        let fadeIn = AnyTransition.opacity.animation(MinisMotion.Token.appear.animation(reduceMotion: reduceMotion))
        let fadeOut = AnyTransition.opacity.animation(MinisMotion.Token.disappear.animation(reduceMotion: reduceMotion))
        if reduceMotion {
            return .asymmetric(insertion: fadeIn, removal: fadeOut)
        }
        switch self {
        case .fade:
            return .asymmetric(insertion: fadeIn, removal: fadeOut)
        case .card:
            return .asymmetric(
                insertion: AnyTransition.opacity.combined(with: .offset(y: 6))
                    .animation(MinisMotion.Token.appear.base),
                removal: fadeOut)
        case .panel(let edge):
            return .asymmetric(
                insertion: AnyTransition.move(edge: edge).combined(with: .opacity)
                    .animation(MinisMotion.Token.settle.base),
                removal: fadeOut)
        }
    }
}

private struct MinisTransitionModifier: ViewModifier {
    let kind: MinisTransitionKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(kind.transition(reduceMotion: reduceMotion))
    }
}

// MARK: - 修饰器与样式

private struct MinisAnimationModifier<Value: Equatable>: ViewModifier {
    let token: MinisMotion.Token
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(token.animation(reduceMotion: reduceMotion), value: value)
    }
}

/// 悬停背景：鼠标移上去淡入 `fill.hover`，快速过渡。作用域只在 background，不带动内容。
private struct MinisHoverFillModifier: ViewModifier {
    let radius: CGFloat
    @State private var isHovered = false
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let ds = DSColors.resolve(theme, colorScheme: colorScheme)
        content
            .background {
                DS.Radius.shape(radius)
                    .fill(isHovered ? ds.fill.hover : Color.clear)
                    .minisAnimation(.quick, value: isHovered)
            }
            .onHover { isHovered = $0 }
    }
}

/// 按下反馈：缩放 0.97 + 透明度 0.85；减少动态效果时只留透明度。
struct MinisPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(MinisMotion.Token.tap.animation(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == MinisPressStyle {
    /// `.buttonStyle(.minisPress)`。
    static var minisPress: MinisPressStyle { MinisPressStyle() }
}

extension View {
    /// 按令牌给 `value` 的变化加动画，自动读“减少动态效果”：`.minisAnimation(.quick, value: isHovered)`。
    func minisAnimation<Value: Equatable>(_ token: MinisMotion.Token, value: Value) -> some View {
        modifier(MinisAnimationModifier(token: token, value: value))
    }

    /// 出现/消失转场：`.minisTransition(.card)`。状态变化仍需用 `MinisMotion.animate` 或 `.minisAnimation` 触发。
    func minisTransition(_ kind: MinisTransitionKind) -> some View {
        modifier(MinisTransitionModifier(kind: kind))
    }

    /// 悬停淡入背景：`.minisHoverFill(radius: DS.Radius.sm)`。
    func minisHoverFill(radius: CGFloat = DS.Radius.sm) -> some View {
        modifier(MinisHoverFillModifier(radius: radius))
    }

    /// 切断外层传下来的动画（转录内展开收起、跟随到底、拖拽等“不加动画”的地方）。
    func minisInstant(_ isInstant: Bool = true) -> some View {
        transaction { transaction in
            if isInstant {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}
