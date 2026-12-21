import SwiftUI
import MinisCore

/// The header is only a count chip. Actual lifecycle cards are reached from
/// message-bound nodes inside the transcript, never a second scrolling pane.
@MainActor
struct ChatToolLifecycleView: View {
    let readEvents: () -> [MinisCore.ConversationEvent]

    var body: some View {
        // 外层读一次：投影里的观察信号变化时重算；没有未结束的事件时时钟暂停，空闲不再每 0.5 秒重算。
        let current = readEvents()
        let needsClock = current.contains { !$0.status.isTerminal }
        TimelineView(.animation(minimumInterval: 0.5, paused: !needsClock)) { _ in
            let events = (needsClock ? readEvents() : current).filter { $0.kind == .tool }
            if !events.isEmpty {
                ChatToolCountCapsule(
                    total: events.count,
                    succeeded: events.filter { $0.status == .succeeded }.count,
                    failed: events.filter { $0.status == .failed }.count,
                    inFlight: events.filter { !$0.status.isTerminal }.count)
                    .padding(.vertical, DS.Spacing.s8)
            }
        }
    }
}

/// 工具数量的紧凑胶囊：工具图标 + ✓成功数 + ✗失败数（有进行中的再加一个转圈和数量）。
/// 只读入参、没有自己的状态；读屏文字和原来的“工具 N · 失败 M”一致。
struct ChatToolCountCapsule: View {
    let total: Int
    let succeeded: Int
    let failed: Int
    let inFlight: Int

    var body: some View {
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s8) {
                MinisIconView(.terminal, size: DS.IconSize.xs)
                    .foregroundPalette(ds.fg.secondary)
                stat(.check, succeeded, tint: ds.status.success.icon, ds: ds)
                stat(.close, failed, tint: failed > 0 ? ds.status.danger.icon : ds.fg.tertiary, ds: ds)
                if inFlight > 0 {
                    HStack(spacing: DS.Spacing.s4) {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.6)
                            .frame(width: DS.IconSize.xs, height: DS.IconSize.xs)
                        number(inFlight, ds: ds)
                    }
                }
            }
            .padding(.horizontal, DS.Spacing.s8)
            .padding(.vertical, DS.Spacing.s4)
            .background(Capsule().fill(ds.fill.subtle))
        }
        .help("工具调用 \(total) 次：成功 \(succeeded)，失败 \(failed)"
              + (inFlight > 0 ? "，进行中 \(inFlight)" : ""))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("工具 \(total) · 失败 \(failed)")
        .accessibilityValue("成功 \(succeeded)" + (inFlight > 0 ? "，进行中 \(inFlight)" : ""))
        .accessibilityIdentifier("chat-tool-events-count")
    }

    private func stat(_ icon: MinisIcon, _ value: Int, tint: Color, ds: DSColors) -> some View {
        HStack(spacing: DS.Spacing.s4) {
            MinisIconView(icon, size: DS.IconSize.xs).foregroundPalette(tint)
            number(value, ds: ds)
        }
    }

    private func number(_ value: Int, ds: DSColors) -> some View {
        Text("\(value)")
            .dsText(.micro, .secondary)
            .monospacedDigit()
            .contentTransition(.numericText())
            .minisAnimation(.settle, value: value)
    }
}

/// Legacy/unplaced activity remains a separate, explicitly unpositioned group.
/// A turn or wall clock alone cannot invent an assistant text boundary.
struct ChatTranscriptToolGroup: Identifiable {
    let id: String
    let events: [MinisCore.ConversationEvent]

    var title: String {
        let toolCount = events.filter { $0.kind == .tool }.count
        return toolCount > 0 ? "本轮 \(toolCount) 次工具调用" : "本轮 \(events.count) 项审批活动"
    }

    static func groups(events: [MinisCore.ConversationEvent], sessionID: UUID?) -> [Self] {
        guard let sessionID else { return [] }
        let current = events.filter {
            $0.identity.sessionID == sessionID.uuidString && ($0.kind == .tool || $0.kind == .approval)
        }
        return Dictionary(grouping: current, by: { $0.identity.turnID }).map { turnID, values in
            Self(id: turnID, events: values.sorted {
                if $0.occurredAt != $1.occurredAt { return $0.occurredAt < $1.occurredAt }
                if $0.sequence != $1.sequence { return $0.sequence < $1.sequence }
                return $0.id < $1.id
            })
        }.sorted {
            guard let left = $0.events.first, let right = $1.events.first else { return $0.id < $1.id }
            if left.occurredAt != right.occurredAt { return left.occurredAt < right.occurredAt }
            return $0.id < $1.id
        }
    }
}

/// Cards expand in the space reserved by the same native transcript layout.
/// Geometry preferences report rendered height; there is no fixed tool pane.
struct ChatInlineToolHeightPreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: max)
    }
}

@MainActor
struct ChatTranscriptToolNode: View {
    let group: ChatTranscriptToolGroup
    var insertionAccessibilityLabel: String? = nil
    var sharedExpansion: Binding<Bool>? = nil
    var showsSummary = true
    var summaryTitle: String? = nil
    @State private var showsDetails = false

    private var expansion: Binding<Bool> { sharedExpansion ?? $showsDetails }
    private var concurrentCount: Int {
        group.events.map { ToolEventCard.concurrentRunningCount(for: $0, events: group.events) }.max() ?? 0
    }
    private var visibleSummary: String {
        let title = summaryTitle ?? group.title
        return concurrentCount > 1 ? title + " · 同时 \(concurrentCount) 项" : title
    }

    /// 折叠行：类型图标 + 次数（有并行批次再加 ×N）。完整句子进悬停提示和读屏文字。
    private var summaryChip: some View {
        let title = summaryTitle ?? group.title
        let count = title.split(whereSeparator: { !$0.isNumber }).first.map(String.init)
        let icon: MinisIcon = title.contains("审批") ? .success : .terminal
        return DSColorReader { ds in
            HStack(spacing: DS.Spacing.s4) {
                MinisIconView(icon, size: DS.IconSize.xs).foregroundPalette(ds.fg.secondary)
                if let count {
                    Text(count).dsText(.micro, .secondary).monospacedDigit()
                } else {
                    Text(title).dsText(.caption, .secondary)
                }
                if concurrentCount > 1 {
                    Text("×\(concurrentCount)").dsText(.micro, .secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .help(visibleSummary)
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(group.events) { event in
                ToolEventCard(event: event, concurrentEvents: group.events)
                    .accessibilityIdentifier("chat-tool-event-\(event.id)")
            }
        }
    }

    var body: some View {
        Group {
            if showsSummary {
                DisclosureGroup(isExpanded: expansion) {
                    cards
                } label: {
                    summaryChip
                        .accessibilityLabel(insertionAccessibilityLabel.map {
                            concurrentCount > 1 ? $0 + "，同时 \(concurrentCount) 项" : $0
                        } ?? visibleSummary)
                        .accessibilityIdentifier("chat-tool-turn-\(group.id)")
                }
            } else if expansion.wrappedValue {
                cards
            }
        }
        // 工具调用比正文弱一档：整体右缩进 s12，左侧一条细竖线（与转录文字里的思考块、工具输出块同位置同样式）。
        .padding(.leading, DS.Spacing.s12)
        .overlay(alignment: .leading) { ChatTranscriptQuietRule() }
        // 转录里展开收起不加动画：卡片高度和文字里预留的缺口必须同一帧变化。
        .minisInstant()
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: ChatInlineToolHeightPreferenceKey.self,
                    value: [group.id: geometry.size.height])
            }
        }
    }
}

/// 弱化内容左侧的细竖线（装饰）。颜色取次要文字色的 30%，与转录文字里 `QuietTextBlock` 的竖线一致。
struct ChatTranscriptQuietRule: View {
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        DSColors.resolve(theme, colorScheme: colorScheme).fg.secondary.opacity(0.30)
            .frame(width: QuietTextBlock.ruleWidth)
            .accessibilityHidden(true)
    }
}

/// 转录里的错误/需处理提示条：危险色浅底 + 图标 + 说明，右侧是次按钮。和正文区分开，不抢审批卡的视线。
/// 只读环境、不读 ChatStore，没有自己的状态；按钮由调用方给出。
struct ChatTranscriptNoticeStrip<Actions: View>: View {
    let message: String?
    /// 在转录里使用时与正文阅读列左缘对齐；放在别的容器里（自带边距）时传 false。
    var alignsToReadingColumn = true
    @ViewBuilder let actions: Actions
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let ds = DSColors.resolve(theme, colorScheme: colorScheme)
        let shape = DS.Radius.shape(DS.Radius.sm)
        HStack(spacing: DS.Spacing.s8) {
            MinisIconView(.warning, state: .danger, size: 14)
                .accessibilityHidden(true)
            if let message {
                Text(message)
                    .dsText(.caption, .danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DS.Spacing.s8)
            actions
        }
        .padding(.horizontal, DS.Spacing.s12)
        .padding(.vertical, DS.Spacing.s8)
        .background(shape.fill(ds.status.danger.subtle))
        .overlay(shape.strokeBorder(ds.status.danger.border, lineWidth: 1))
        .padding(.horizontal, alignsToReadingColumn ? ChatReadingLayout.horizontalInset : 0)
    }
}
