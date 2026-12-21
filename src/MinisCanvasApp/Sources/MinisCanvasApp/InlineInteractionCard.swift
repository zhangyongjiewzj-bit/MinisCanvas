import SwiftUI

/// Shared visual shell only. The owning feature validates input and resolves
/// its own continuation; rendering this card never grants tool authority.
struct InlineInteractionCard<Content: View>: View {
    let title: String
    let sourceLabel: String?
    let icon: MinisIcon
    private let content: Content

    init(title: String, sourceLabel: String? = nil, icon: MinisIcon = .help,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.sourceLabel = sourceLabel
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        if title.isEmpty {
            // O14 owns its existing visual treatment; the shared shell must not
            // add padding/background/fonts or change VStack's default spacing.
            VStack(alignment: .leading) { content }
        } else {
            decoratedCard
        }
    }

    /// 待办、计划审批、MCP 征询、澄清问题共用的卡片外壳：S2 底色 + 细边框（亮暗都有层次），
    /// 进出用 `.card` 转场（淡入 + 上移 6 点，消失更快）。
    private var decoratedCard: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            HStack(spacing: DS.Spacing.s8) {
                MinisIconView(icon, size: DS.IconSize.md)
                Text(verbatim: title).dsText(.label, .primary).fontWeight(.semibold)
                Spacer(minLength: DS.Spacing.s4)
                if let sourceLabel {
                    Text(verbatim: sourceLabel).dsText(.caption, .tertiary)
                }
            }
            content
                .dsFont(.body)
        }
        .padding(DS.Spacing.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface(.s2)
        .minisTransition(.card)
    }
}
