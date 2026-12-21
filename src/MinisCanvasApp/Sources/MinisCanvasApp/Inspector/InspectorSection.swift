import SwiftUI

/// 右栏的可折叠卡片：S2 卡片 + 细边框，标题行高 `DS.Row.compact`。
/// It owns presentation state only; all facts arrive as value projections.
/// 展开收起走 `MinisMotion`（弹簧，减少动态效果时瞬切），内容淡入淡出。
struct InspectorSection<Content: View>: View {
    let identifier: String
    let title: String
    let icon: String
    let catalogIcon: MinisIcon?
    let summary: String?
    private let content: () -> Content
    private let defaultExpanded: Bool
    /// 用户手动展开/收起的记忆：0 = 未操作（跟随“是否有内容”），1 = 展开，2 = 收起。
    /// 只读写自己这一个键，不依赖任何会话或消息数据。
    @AppStorage private var storedChoice: Int

    init(
        identifier: String,
        title: String,
        icon: String,
        catalogIcon: MinisIcon? = nil,
        summary: String? = nil,
        initiallyExpanded: Bool = true,
        hasContent: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.identifier = identifier
        self.title = title
        self.icon = icon
        self.catalogIcon = catalogIcon
        self.summary = summary
        self.content = content
        // 没有内容的区块默认收起；用户没手动操作过时，内容从无到有会自动展开。
        defaultExpanded = initiallyExpanded && hasContent
        _storedChoice = AppStorage(wrappedValue: 0, "inspector.section.expanded.\(identifier)")
    }

    private var isExpanded: Bool {
        switch storedChoice {
        case 1: return true
        case 2: return false
        default: return defaultExpanded
        }
    }

    var body: some View {
        let expanded = isExpanded
        VStack(alignment: .leading, spacing: 0) {
            Button {
                let next = !expanded
                MinisMotion.animate(.settle) { storedChoice = next ? 1 : 2 }
            } label: {
                InspectorSectionHeader(
                    title: title, icon: icon, catalogIcon: catalogIcon,
                    summary: summary, isExpanded: expanded)
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .accessibilityHint(expanded ? "收起\(title)" : "展开\(title)")
            if expanded {
                VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DS.Spacing.s12)
                .padding(.bottom, DS.Spacing.s12)
                .minisTransition(.fade)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface(.s2)
        .accessibilityIdentifier(identifier)
    }
}

/// 卡片标题行（不读任何会话数据；悬停淡入填充由 `minisHoverFill` 自己持有状态）。
private struct InspectorSectionHeader: View {
    let title: String
    let icon: String
    let catalogIcon: MinisIcon?
    let summary: String?
    let isExpanded: Bool

    var body: some View {
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s8) {
                MinisIconView(.caretRight, size: DS.IconSize.xs)
                    .foregroundPalette(ds.fg.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .minisAnimation(.settle, value: isExpanded)
                    .accessibilityHidden(true)
                if let catalogIcon {
                    MinisIconView(catalogIcon, size: DS.IconSize.xs)
                        .foregroundPalette(ds.fg.tertiary)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: icon)
                        .dsFont(.caption)
                        .foregroundStyle(ds.fg.tertiary)
                        // Decorative: the title follows; never announce the symbol name.
                        .accessibilityHidden(true)
                }
                Text(title)
                    .dsText(.caption, .secondary)
                    .fontWeight(.semibold)
                Spacer(minLength: DS.Spacing.s4)
                if let summary, !summary.isEmpty {
                    Text(summary)
                        .dsText(.micro, .tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, DS.Spacing.s12)
            .frame(minHeight: DS.Row.compact)
            .contentShape(Rectangle())
            .minisHoverFill(radius: DS.Radius.md)
        }
    }
}

/// 不可折叠的 S2 卡片：概览里的“会话”“预算提示”“空状态”等用。
struct InspectorCard<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            content()
        }
        .padding(DS.Spacing.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface(.s2)
    }
}

/// 状态小圆点：颜色一律取 `ds.status.*.icon`。
struct InspectorStatusDot: View {
    let color: Color
    var diameter: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}

/// A stable key/value row shared by inspector sections.
struct InspectorValueRow: View {
    let label: String
    let value: String
    var tint: Color?

    init(_ label: String, _ value: String, tint: Color? = nil) {
        self.label = label
        self.value = value
        self.tint = tint
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.s8) {
            Text(label)
                .dsText(.caption, .tertiary)
                .frame(width: 72, alignment: .leading)
            if let tint {
                Text(value)
                    .dsFont(.label)
                    .foregroundStyle(tint)
                    .lineLimit(3)
                    .textSelection(.enabled)
            } else {
                Text(value)
                    .dsText(.label, .primary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: DS.Row.compact, alignment: .leading)
    }
}

struct InspectorEmptyState: View {
    let text: String

    var body: some View {
        Text(text)
            .dsText(.caption, .tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, DS.Spacing.s4)
    }
}
