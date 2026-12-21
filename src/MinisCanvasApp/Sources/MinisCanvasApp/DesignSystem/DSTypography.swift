import SwiftUI
import AppKit
import MinisCore

// MARK: - 字号阶梯（7 级 + 小号等宽）
//
// 不另造缩放机制：基准字号仍由 SettingsCenter.uiBaseFontSize → MinisCore 的
// TypographyTokenSet 唯一映射，这里只是把 7 个角色落到 TypographyTokenSet 上：
//   title B+4 / heading B+2 / body B / label B-1 / caption B-2 / micro B-3 / mono B-1，
// 全部下限 11。B=14 时分别为 18/16/14/13/12/11/13（B=12 时 label/caption/micro/mono
// 都会被顶到 11，靠字重和颜色区分层级）。

/// 文字角色。视图里写角色，不写数字字号。
enum DSTextRole: CaseIterable, Sendable {
    /// 页面/空状态标题、面板大标题、Sheet 标题（semibold）。
    case title
    /// 区块标题、卡片标题、设置分组标题（semibold）。
    case heading
    /// 对话正文、输入框、设置正文。
    case body
    /// 按钮、列表行标题、菜单项、表单标签。
    case label
    /// 次要说明、时间、路径、元数据。
    case caption
    /// 徽标、计数、胶囊、眉标（medium）。
    case micro
    /// 代码、命令、日志。
    case mono
    /// 小号代码/路径。
    case monoSmall

    /// 该角色在给定基准字号（设置里的 12...20）下的字号，下限 11。
    func size(forBaseFontSize base: Int) -> CGFloat {
        let tokens = TypographyTokenSet.forBaseFontSize(base)
        let b = Double(tokens.baseFontSize)
        switch self {
        case .title: return CGFloat(b + 4)
        case .heading: return CGFloat(tokens.headline)
        case .body: return CGFloat(tokens.body)
        case .label: return CGFloat(max(11, b - 1))
        case .caption: return CGFloat(tokens.caption)
        case .micro: return CGFloat(tokens.caption2)
        case .mono: return CGFloat(max(11, b - 1))
        case .monoSmall: return CGFloat(max(11, b - 2))
        }
    }

    var weight: Font.Weight {
        switch self {
        case .title, .heading: .semibold
        case .micro: .medium
        case .body, .label, .caption, .mono, .monoSmall: .regular
        }
    }

    var isMonospaced: Bool {
        switch self {
        case .mono, .monoSmall: true
        default: false
        }
    }

    /// 多行文字的额外行距（单行不受影响）。
    var extraLineSpacing: CGFloat {
        switch self {
        case .body: 4
        case .label, .caption: 2
        case .mono, .monoSmall: 3
        case .title, .heading, .micro: 0
        }
    }

    var nsWeight: NSFont.Weight {
        switch weight {
        case .semibold: .semibold
        case .medium: .medium
        default: .regular
        }
    }
}

extension TypographyTokenProvider {
    /// 角色字号（随用户字号设置变化）。
    func size(_ role: DSTextRole) -> CGFloat {
        role.size(forBaseFontSize: center.uiBaseFontSize)
    }

    /// 角色字体。字重只用 regular/medium/semibold，不用 `.rounded`。
    func font(_ role: DSTextRole) -> Font {
        Font.system(size: size(role), weight: role.weight,
                    design: role.isMonospaced ? .monospaced : .default)
    }

    /// AppKit 版本，给转录格式化器、`NSTextView` 用，与 SwiftUI 同源。
    func nsFont(_ role: DSTextRole) -> NSFont {
        let pointSize = size(role)
        return role.isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: pointSize, weight: role.nsWeight)
            : NSFont.systemFont(ofSize: pointSize, weight: role.nsWeight)
    }
}

/// 没有注入 provider（预览、测试宿主）时按默认基准字号取值。
enum DSTypographyFallback {
    static func font(_ role: DSTextRole) -> Font {
        let size = role.size(forBaseFontSize: TypographySettings.defaultBaseFontSize)
        return Font.system(size: size, weight: role.weight,
                           design: role.isMonospaced ? .monospaced : .default)
    }
}

private struct DSFontModifier: ViewModifier {
    let role: DSTextRole
    @Environment(\.typographyTokens) private var typography

    func body(content: Content) -> some View {
        content.font(typography?.font(role) ?? DSTypographyFallback.font(role))
    }
}

private struct DSTextModifier: ViewModifier {
    let role: DSTextRole
    let tone: DSTone
    @Environment(\.typographyTokens) private var typography
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .font(typography?.font(role) ?? DSTypographyFallback.font(role))
            .lineSpacing(role.extraLineSpacing)
            .foregroundStyle(DSColors.resolve(theme, colorScheme: colorScheme).color(for: tone))
    }
}

extension View {
    /// 只设字体：`.dsFont(.body)`。
    func dsFont(_ role: DSTextRole) -> some View {
        modifier(DSFontModifier(role: role))
    }

    /// 字体 + 行距 + 文字颜色：`.dsText(.caption, .secondary)`。
    func dsText(_ role: DSTextRole, _ tone: DSTone = .primary) -> some View {
        modifier(DSTextModifier(role: role, tone: tone))
    }
}
