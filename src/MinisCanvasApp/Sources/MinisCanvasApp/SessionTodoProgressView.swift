import SwiftUI
import MinisCore

/// Both the Composer strip and Task Center use SessionTodoProgress.latest;
/// disclosure state belongs to this session's presentation only.
struct SessionTodoProgressView: View {
    let chat: ChatStore

    var body: some View {
        let progress = SessionTodoProgress.latest(in: chat.messages.map { $0.asLLMMessage() })
        let visible = (progress?.todos.isEmpty == false) ? progress : nil
        // 待办卡出现/消失：卡片转场由 InlineInteractionCard 自带，这里用“是否可见”触发动画。
        Group {
            if let visible {
                SessionTodoChecklist(progress: visible)
            }
        }
        .minisAnimation(.settle, value: visible != nil)
    }
}

private struct SessionTodoChecklist: View {
    let progress: SessionTodoProgress
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var ds: DSColors { DSColors.resolve(theme, colorScheme: colorScheme) }
    private var doneCount: Int { progress.todos.filter { $0.status == .completed }.count }

    /// 标题只写当前在做的事；“N/M 已完成”改成下面的分段进度条（文字进读屏）。
    private var headline: String {
        if let current = progress.currentItem { return "正在：" + (current.activeForm ?? current.content) }
        return doneCount == progress.todos.count ? "已完成" : "待办"
    }

    var body: some View {
        InlineInteractionCard(title: ProductRedactionPolicy.redact(headline),
                              sourceLabel: "会话待办", icon: .check) {
            progressBar
            InspectorSection(identifier: "composer.todo.checklist", title: "步骤",
                             icon: "", catalogIcon: .check, initiallyExpanded: false) {
                ForEach(Array(progress.todos.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: DS.Spacing.s8) {
                        statusMark(item.status)
                        Text(ProductRedactionPolicy.redact(item.content))
                            .foregroundStyle(item.status == .completed ? ds.fg.secondary : ds.fg.primary)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                    .dsFont(.caption)
                }
            }
        }
        .accessibilityIdentifier("composer.todo.progress")
    }

    /// 分段进度条：一步一段。已完成和进行中用强调色单色（进行中浅一档），待办是底色；
    /// 读屏读“待办进度：已完成 N/M”和当前一步。
    private var progressBar: some View {
        HStack(spacing: 3) {
            ForEach(Array(progress.todos.enumerated()), id: \.offset) { _, item in
                Capsule()
                    .fill(segmentColor(item.status))
                    .frame(height: 4)
            }
        }
        .minisAnimation(.settle, value: doneCount)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("待办进度")
        .accessibilityValue(ProductRedactionPolicy.redact(progress.summary))
        .accessibilityIdentifier("composer.todo.progress-bar")
        .help("已完成 \(doneCount)/\(progress.todos.count)")
    }

    private func segmentColor(_ status: SessionTodoProgress.Status) -> Color {
        switch status {
        case .completed: ds.accent.base
        case .in_progress: ds.accent.base.opacity(0.45)
        case .pending: ds.fill.pressed
        }
    }

    /// 步骤状态图标（读屏读“完成/进行中/待办”）：完成是对勾，进行中是实心点，待办是空心点。
    @ViewBuilder
    private func statusMark(_ status: SessionTodoProgress.Status) -> some View {
        Group {
            switch status {
            case .completed:
                MinisIconView(.check, size: DS.IconSize.xs)
                    .foregroundPalette(ds.status.success.icon)
            case .in_progress:
                Circle().fill(ds.accent.base).frame(width: 7, height: 7)
            case .pending:
                Circle().stroke(ds.fg.tertiary, lineWidth: 1).frame(width: 7, height: 7)
            }
        }
        .frame(width: DS.IconSize.xs, height: DS.IconSize.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(statusLabel(status))
    }

    private func statusLabel(_ status: SessionTodoProgress.Status) -> String {
        switch status {
        case .pending: return "待办"
        case .in_progress: return "进行中"
        case .completed: return "完成"
        }
    }
}
