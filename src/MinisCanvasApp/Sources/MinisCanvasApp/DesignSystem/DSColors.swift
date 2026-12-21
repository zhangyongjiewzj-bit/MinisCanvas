import SwiftUI
import MinisCore

// MARK: - 语义色（亮暗各一套，跟随主题预设）
//
// 数据层仍是 MinisCore 的 `ThemeSemanticTokens` 与 App 侧的 `Aj38Palette`；
// `DSColors` 只是由 `ThemeTokenProvider` 一处组装出来的只读视图层，
// 切换亮暗或主题预设时随 provider 自动更新（读取发生在 View.body 里即被 Observation 追踪）。
// 已批准的定版色值全部沿用；新增的只有：暗色最深一层 S0 #181715、边框加强级、
// 禁用文字色、强调色悬停态，以及由已有色按透明度叠出来的填充。
//
// 表面四层：S0 凹陷（侧栏、信息栏、状态栏）、S1 内容底（对话区）、S2 卡片/输入框、S3 浮层。
// 暗色单调变亮 S0<S1<S2<S3；亮色 S0（略灰）<S1<S2=S3（纯白，靠边框+阴影分）。

/// 文字/图标的语义色阶。
enum DSTone: Sendable {
    case primary, secondary, tertiary, disabled
    case accent, onAccent
    case success, warning, danger, info
}

struct DSColors: Sendable {
    /// 表面四层。命名对应：sidebar = S0，canvas = S1，card = S2，popover = S3。
    struct Surface: Sendable {
        let sidebar: Color
        let canvas: Color
        let card: Color
        let popover: Color
    }

    /// 盖在任意表面上的交互填充（主文字色按透明度叠加），代替 `Color.secondary.opacity(x)` 和 `.quaternary`。
    struct Fill: Sendable {
        let subtle: Color
        let hover: Color
        let pressed: Color
        /// 选中行：强调色浅填充（只填充，不再加描边）。
        let selected: Color
        let scrim: Color
    }

    struct Foreground: Sendable {
        let primary: Color
        let secondary: Color
        let tertiary: Color
        /// 只给禁用态和装饰，不承载必读信息。
        let disabled: Color
        let onAccent: Color
    }

    struct Accent: Sendable {
        let base: Color
        let hover: Color
        /// 强调色浅底（选中、徽标底、用户消息面），已叠在 S2 上的不透明色。
        let subtle: Color
        let ring: Color
    }

    /// 一种状态的四个用途。
    struct StatusTone: Sendable {
        /// 图标、状态点。
        let icon: Color
        /// 小字状态文字（已按对比度修正）。
        let text: Color
        /// 浅底（已叠在 S2 上的不透明色）。
        let subtle: Color
        /// 描边（前景 30%）。
        let border: Color
    }

    struct Status: Sendable {
        let success: StatusTone
        let warning: StatusTone
        let danger: StatusTone
        let info: StatusTone
    }

    let isDark: Bool
    let surface: Surface
    /// 默认细边框（卡片、输入、分隔线）。
    let border: Color
    /// 加强边框（悬停、输入控件）。
    let borderStrong: Color
    let fill: Fill
    let fg: Foreground
    let accent: Accent
    let status: Status

    func color(for tone: DSTone) -> Color {
        switch tone {
        case .primary: fg.primary
        case .secondary: fg.secondary
        case .tertiary: fg.tertiary
        case .disabled: fg.disabled
        case .accent: accent.base
        case .onAccent: fg.onAccent
        case .success: status.success.text
        case .warning: status.warning.text
        case .danger: status.danger.text
        case .info: status.info.text
        }
    }
}

// MARK: - 组装

extension DSColors {
    /// 视图里取当前语义色：`DSColors.resolve(theme, colorScheme: colorScheme)`，
    /// 其中 `theme` 来自 `@Environment(\.themeTokens)`。没有 provider（预览、测试宿主）时
    /// 退回产品主题（第 1 套暖中性 + 陶土橙），按系统明暗取亮/暗。
    @MainActor
    static func resolve(_ theme: ThemeTokenProvider?, colorScheme: ColorScheme) -> DSColors {
        guard let theme else {
            let mode: ThemeMode = colorScheme == .dark ? .dark : .light
            let tokens = AccentTheme.pseudo.semanticTokens(for: mode)
            let accent = (mode == .dark ? Aj38Palette.readableDark : Aj38Palette.readableLight).accent
            return make(tokens: tokens, accent: accent, mode: mode, isNativeSystem: false,
                        statusText: (tokens.statusSuccess, tokens.statusWarning,
                                     tokens.statusDanger, tokens.statusInfo))
        }
        let tokens = theme.tokens
        return make(
            tokens: tokens, accent: theme.aj38.accent, mode: theme.mode,
            isNativeSystem: theme.center.themePreset.current == .system,
            statusText: (theme.readableStatusText(tokens.statusSuccess),
                         theme.readableStatusText(tokens.statusWarning),
                         theme.readableStatusText(tokens.statusDanger),
                         theme.readableStatusText(tokens.statusInfo)))
    }

    /// 纯函数组装：给定一套语义 token 就能得到完整语义色。
    /// `isNativeSystem` = 「跟随系统」预设：表面与边框沿用系统原生色阶，不套产品主题的新增常量。
    static func make(
        tokens: ThemeSemanticTokens,
        accent: ThemeColor,
        mode: ThemeMode,
        isNativeSystem: Bool,
        statusText: (success: ThemeColor, warning: ThemeColor, danger: ThemeColor, info: ThemeColor)
    ) -> DSColors {
        let isDark = mode == .dark

        // 表面：暗色侧栏比主区更暗（S0 新增 #181715），卡片取现有 sidebarBackground（#262522），
        // 浮层取现有 surfaceRaised（#2D2C29）；亮色侧栏浅灰、卡片与浮层纯白。
        let s0: ThemeColor
        let s2: ThemeColor
        let s3: ThemeColor
        if isDark && !isNativeSystem {
            s0 = ThemeColor(hex: 0x181715)
            s2 = tokens.sidebarBackground
            s3 = tokens.surfaceRaised
        } else {
            s0 = tokens.sidebarBackground
            s2 = tokens.surfaceRaised
            s3 = tokens.surfaceRaised
        }

        let primary = tokens.textPrimary
        func fillOverlay(_ light: Double, _ dark: Double) -> Color {
            primary.swiftUIColor.opacity(isDark ? dark : light)
        }

        let accentHover = ThemeColor(hex: isDark ? 0xEBA07F : 0x8F3F20)
        let accentSubtleAlpha = isDark ? 0.14 : 0.10
        let statusSubtleAlpha = accentSubtleAlpha

        func tone(_ icon: ThemeColor, _ text: ThemeColor) -> StatusTone {
            StatusTone(
                icon: icon.swiftUIColor,
                text: text.swiftUIColor,
                subtle: blend(icon, over: s2, alpha: statusSubtleAlpha).swiftUIColor,
                border: icon.swiftUIColor.opacity(0.30))
        }

        return DSColors(
            isDark: isDark,
            surface: Surface(
                sidebar: s0.swiftUIColor, canvas: tokens.background.swiftUIColor,
                card: s2.swiftUIColor, popover: s3.swiftUIColor),
            border: tokens.stroke.swiftUIColor,
            borderStrong: (isNativeSystem
                ? blend(primary, over: tokens.stroke, alpha: 0.25)
                : ThemeColor(hex: isDark ? 0x4A4944 : 0xD3CFC3)).swiftUIColor,
            fill: Fill(
                subtle: fillOverlay(0.04, 0.06),
                hover: fillOverlay(0.06, 0.08),
                pressed: fillOverlay(0.10, 0.12),
                selected: accent.swiftUIColor.opacity(accentSubtleAlpha),
                scrim: Color.black.opacity(isDark ? 0.45 : 0.20)),
            fg: Foreground(
                primary: primary.swiftUIColor,
                secondary: tokens.textSecondary.swiftUIColor,
                tertiary: tokens.textTertiary.swiftUIColor,
                disabled: (isNativeSystem
                    ? tokens.disabled
                    : ThemeColor(hex: isDark ? 0x6B6963 : 0xA5A299)).swiftUIColor,
                onAccent: ThemeColor(hex: isDark ? 0x1F1E1C : 0xFFFFFF).swiftUIColor),
            accent: Accent(
                base: accent.swiftUIColor, hover: accentHover.swiftUIColor,
                subtle: blend(accent, over: s2, alpha: accentSubtleAlpha).swiftUIColor,
                ring: accent.swiftUIColor.opacity(0.45)),
            status: Status(
                success: tone(tokens.statusSuccess, statusText.success),
                warning: tone(tokens.statusWarning, statusText.warning),
                danger: tone(tokens.statusDanger, statusText.danger),
                info: tone(tokens.statusInfo, statusText.info)))
    }

    /// `top` 以 `alpha` 叠在 `bottom` 上的不透明结果。
    private static func blend(_ top: ThemeColor, over bottom: ThemeColor, alpha: Double) -> ThemeColor {
        ThemeColor(
            r: top.r * alpha + bottom.r * (1 - alpha),
            g: top.g * alpha + bottom.g * (1 - alpha),
            b: top.b * alpha + bottom.b * (1 - alpha))
    }
}

// MARK: - 在视图里取用

/// 需要在 `body` 里直接用语义色（而不是用 `.dsText` / `.dsSurface`）时：
/// `DSColorReader { ds in Text("x").foregroundStyle(ds.fg.secondary) }`。
struct DSColorReader<Content: View>: View {
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private let content: (DSColors) -> Content

    init(@ViewBuilder content: @escaping (DSColors) -> Content) {
        self.content = content
    }

    var body: some View {
        content(DSColors.resolve(theme, colorScheme: colorScheme))
    }
}
