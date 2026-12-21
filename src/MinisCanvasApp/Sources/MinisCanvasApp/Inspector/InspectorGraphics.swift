import SwiftUI
import MinisCore

// 右栏的图形件：指标块、环、条、时间线。全部是纯值视图，不读任何会话或消息存储；
// 每个图形的数值与状态都写进读屏文字，原句进悬停提示。

/// 右栏数字的短写法（图形里放不下整句）。
enum InspectorFormat {
    /// 1.5k / 128k / 2m。
    static func tokens(_ count: Int) -> String {
        let value = max(0, count)
        if value >= 1_000_000 {
            let v = Double(value) / 1_000_000
            return v == v.rounded() ? "\(Int(v))m" : String(format: "%.1fm", v)
        }
        if value >= 1_000 {
            let v = Double(value) / 1_000
            return v == v.rounded() ? "\(Int(v))k" : String(format: "%.1fk", v)
        }
        return "\(value)"
    }

    /// 331ms / 2.0s / 1m5s。
    static func shortElapsed(milliseconds: Int) -> String {
        let ms = max(0, milliseconds)
        if ms < 1000 { return "\(ms)ms" }
        let seconds = Double(ms) / 1000
        if seconds < 60 { return String(format: "%.1fs", seconds) }
        let total = Int(seconds.rounded())
        return "\(total / 60)m\(total % 60)s"
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 9.99) * 100).rounded()))%"
    }

    /// 从“已用 12.5k / 100k tokens”这类用量句里还原比例；无上限或解析不了返回 nil。
    static func usageFraction(fromLabel label: String) -> Double? {
        guard let range = label.range(
            of: #"已用\s*([0-9.]+)([km]?)\s*/\s*([0-9.]+)([km]?)\s*tokens"#,
            options: .regularExpression) else { return nil }
        let pieces = label[range]
            .replacingOccurrences(of: "已用", with: "")
            .replacingOccurrences(of: "tokens", with: "")
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard pieces.count == 2, let used = scaled(pieces[0]), let cap = scaled(pieces[1]),
              cap > 0 else { return nil }
        return used / cap
    }

    private static func scaled(_ text: String) -> Double? {
        var digits = text
        var factor = 1.0
        if digits.hasSuffix("k") { factor = 1_000; digits.removeLast() }
        else if digits.hasSuffix("m") { factor = 1_000_000; digits.removeLast() }
        return Double(digits).map { $0 * factor }
    }
}

// MARK: - 指标块

/// 图标 + 大数字 + 小标签。读屏读“标签 数值”（`detail` 给出时读它）。
struct InspectorMetricTile: View {
    let icon: MinisIcon
    let value: String
    let label: String
    var tone: DSTone = .primary
    var detail: String? = nil

    var body: some View {
        DSColorReader { ds in
            VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                HStack(spacing: DS.Spacing.s4) {
                    MinisIconView(icon, size: DS.IconSize.sm)
                        .foregroundPalette(tone == .primary ? ds.fg.tertiary : ds.color(for: tone))
                    Text(value)
                        .monospacedDigit()
                        .dsText(.heading, tone)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .minisAnimation(.settle, value: value)
                }
                Text(label).dsText(.micro, .tertiary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(detail ?? value)
            .help(detail.map { "\(label)：\($0)" } ?? "\(label)：\(value)")
        }
    }
}

// MARK: - 环

struct InspectorRingSegment: Equatable {
    let fraction: Double
    let color: Color
}

/// 环形进度：可以由多段（成功/失败…）组成，余下是底轨。中间放百分比或数字。
struct InspectorRing<Center: View>: View {
    let segments: [InspectorRingSegment]
    var diameter: CGFloat = 40
    var lineWidth: CGFloat = 4
    private let center: () -> Center

    init(
        segments: [InspectorRingSegment],
        diameter: CGFloat = 40,
        lineWidth: CGFloat = 4,
        @ViewBuilder center: @escaping () -> Center
    ) {
        self.segments = segments
        self.diameter = diameter
        self.lineWidth = lineWidth
        self.center = center
    }

    private func start(of index: Int) -> Double {
        segments[..<index].reduce(0) { $0 + max(0, $1.fraction) }
    }

    var body: some View {
        DSColorReader { ds in
            ZStack {
                Circle()
                    .stroke(ds.fill.hover, lineWidth: lineWidth)
                    .padding(lineWidth / 2)
                ForEach(Array(segments.enumerated()), id: \.offset) { item in
                    let from = min(1, start(of: item.offset))
                    let to = min(1, from + max(0, item.element.fraction))
                    Circle()
                        .trim(from: from, to: to)
                        .stroke(item.element.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                        .padding(lineWidth / 2)
                }
                center()
            }
            .frame(width: diameter, height: diameter)
            .minisAnimation(.settle, value: segments)
        }
    }
}

/// 单色进度环，中间是百分比（或自定义文字）。
struct InspectorProgressRing: View {
    let fraction: Double
    let color: Color
    var diameter: CGFloat = 40
    var lineWidth: CGFloat = 4
    var centerText: String? = nil

    var body: some View {
        InspectorRing(
            segments: [InspectorRingSegment(fraction: min(max(fraction, 0), 1), color: color)],
            diameter: diameter, lineWidth: lineWidth,
            center: {
            Text(centerText ?? InspectorFormat.percent(fraction))
                .dsText(.micro, .primary)
                .monospacedDigit()
                .lineLimit(1)
                .contentTransition(.numericText())
            })
    }
}

// MARK: - 条

/// 细进度条：用量比例（预算、占用）。颜色由调用方按状态决定。
struct InspectorUsageBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4

    var body: some View {
        DSColorReader { ds in
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(ds.fill.hover)
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
            .frame(height: height)
            .minisAnimation(.settle, value: fraction)
            .accessibilityHidden(true)
        }
    }
}

/// 分段横条：各段占总量的份额（来源占比、子任务状态分布）。段之间留 1 点缝。
struct InspectorSegmentedBar: View {
    struct Segment: Equatable, Identifiable {
        let id: String
        let value: Double
        let color: Color
    }

    let segments: [Segment]
    var height: CGFloat = 6

    var body: some View {
        DSColorReader { ds in
            GeometryReader { proxy in
                let visible = segments.filter { $0.value > 0 }
                let total = visible.reduce(0) { $0 + $1.value }
                let gaps = CGFloat(max(0, visible.count - 1))
                let usable = max(0, proxy.size.width - gaps)
                HStack(spacing: 1) {
                    ForEach(visible) { segment in
                        Rectangle()
                            .fill(segment.color)
                            .frame(width: total > 0 ? usable * CGFloat(segment.value / total) : 0)
                    }
                    if visible.isEmpty { Rectangle().fill(ds.fill.hover) }
                }
            }
            .frame(height: height)
            .clipShape(Capsule())
            .minisAnimation(.settle, value: segments)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - 工具类型与状态图标

enum InspectorToolGlyph {
    /// 工具类型图标：只认内置工具名，MCP 工具统一用插件图标。
    static func icon(forTool name: String?) -> MinisIcon {
        guard let name else { return .activity }
        switch name {
        case "shell_execute": return .terminal
        case "file_read", "skill_read": return .document
        case "file_write", "file_edit", "skill_create", "skill_update": return .edit
        case "file_delete", "skill_delete": return .delete
        case "file_grep", "file_glob": return .documentSearch
        case "browser": return .globe
        case "orchestrate": return .branch
        case "session_create": return .messages
        case "conversation_settings": return .settings
        case "context_compact": return .archive
        default: return name.hasPrefix("mcp_") ? .plugin : .activity
        }
    }

    /// 事件种类图标（活动日志时间线用）。
    static func icon(forKind kind: MinisCore.ConversationEventKind) -> MinisIcon {
        switch kind {
        case .thinking: return .wandSparkles
        case .stop: return .stop
        case .duration: return .schedule
        case .model: return .cpu
        case .tool: return .terminal
        case .approval: return .lock
        case .task: return .task
        }
    }

    /// 状态图标：✓ / ✗ / 转圈 / 停止 / 警告。
    static func status(_ status: MinisCore.ConversationEventStatus) -> (icon: MinisIcon, state: MinisIconState) {
        switch status {
        case .succeeded: return (.check, .success)
        case .failed, .blocked: return (.close, .danger)
        case .queued, .requested, .running, .waiting: return (.spinner, .active)
        case .needsReview: return (.warning, .normal)
        case .cancelled, .stopped: return (.stop, .disabled)
        }
    }
}

/// 最近工具行：类型图标 + 简短目标 + 耗时 + 状态图标；全文进悬停，点开看完整摘要卡。
struct InspectorRecentToolRow<Detail: View>: View {
    let event: MinisCore.ConversationEvent
    private let detail: () -> Detail
    @State private var isExpanded = false

    init(event: MinisCore.ConversationEvent, @ViewBuilder detail: @escaping () -> Detail) {
        self.event = event
        self.detail = detail
    }

    var body: some View {
        let model = ToolEventCard.displayModel(for: event)
        let status = InspectorToolGlyph.status(event.status)
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            Button {
                MinisMotion.animate(.settle) { isExpanded.toggle() }
            } label: {
                DSColorReader { ds in
                    HStack(spacing: DS.Spacing.s8) {
                        MinisIconView(InspectorToolGlyph.icon(forTool: event.toolName), size: DS.IconSize.sm)
                            .foregroundPalette(ds.fg.secondary)
                        Text(event.toolTargetDisplay ?? model.kind)
                            .dsText(.label, .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: DS.Spacing.s4)
                        if let milliseconds = event.elapsedMilliseconds {
                            Text(InspectorFormat.shortElapsed(milliseconds: milliseconds))
                                .dsText(.micro, .tertiary)
                                .monospacedDigit()
                        }
                        MinisIconView(status.icon, state: status.state, size: DS.IconSize.sm)
                    }
                    .padding(.horizontal, DS.Spacing.s8)
                    .frame(minHeight: DS.Row.compact)
                    .contentShape(Rectangle())
                    .minisHoverFill(radius: DS.Radius.sm)
                }
            }
            .buttonStyle(.plain)
            .help(model.accessibilityLabel)
            .accessibilityLabel(model.accessibilityLabel)
            .accessibilityValue(isExpanded ? "已展开" : "已收起")
            .accessibilityHint(isExpanded ? "收起工具明细" : "展开工具明细")
            if isExpanded {
                detail().minisTransition(.fade)
            }
        }
    }
}

// MARK: - 时间线

/// 时间线一行：竖线 + 圆点（内含类型图标）+ 短标签 + 相对时间小字。完整摘要进悬停和读屏。
struct InspectorTimelineRow: View {
    let icon: MinisIcon
    let state: MinisIconState
    let title: String
    let detail: String
    let date: Date
    let isFirst: Bool
    let isLast: Bool

    var body: some View {
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s8) {
                ZStack {
                    VStack(spacing: 0) {
                        Rectangle().fill(isFirst ? Color.clear : ds.border).frame(width: 1)
                        Rectangle().fill(isLast ? Color.clear : ds.border).frame(width: 1)
                    }
                    MinisIconView(icon, state: state, size: DS.IconSize.xs)
                        .padding(DS.Spacing.s4)
                        .background(Circle().fill(ds.surface.card))
                        .overlay(Circle().stroke(ds.border, lineWidth: 1))
                }
                .frame(width: 24)
                Text(title)
                    .dsText(.caption, .secondary)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: DS.Spacing.s4)
                Text(date, style: .relative)
                    .dsText(.micro, .tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .frame(height: DS.Row.regular)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title)，\(detail)")
            .help("\(detail)\n\(date.formatted(date: .abbreviated, time: .standard))")
        }
    }
}

// MARK: - 来源占比

/// 同一来源（provenance）的 token 合计。纯值投影，不接触来源内容。
struct InspectorSourceShare: Equatable, Identifiable {
    let id: String
    let name: String
    let tokens: Int
    let count: Int
    let isOther: Bool

    /// 按 token 从多到少取前 `keep` 个来源，其余并成“其他”。
    static func shares(from items: [ChatInspectorSourceItem], keep: Int = 4) -> [InspectorSourceShare] {
        var order: [String] = []
        var tokens: [String: Int] = [:]
        var counts: [String: Int] = [:]
        for item in items {
            let key = item.provenance.isEmpty ? "未标注" : item.provenance
            if tokens[key] == nil { order.append(key) }
            tokens[key, default: 0] += max(0, item.tokenCost)
            counts[key, default: 0] += 1
        }
        let sorted = order.sorted { (tokens[$0] ?? 0) > (tokens[$1] ?? 0) }
        let head = sorted.prefix(keep).map {
            InspectorSourceShare(id: $0, name: $0, tokens: tokens[$0] ?? 0, count: counts[$0] ?? 0, isOther: false)
        }
        let tail = sorted.dropFirst(keep)
        guard !tail.isEmpty else { return Array(head) }
        let other = InspectorSourceShare(
            id: "·other", name: "其他",
            tokens: tail.reduce(0) { $0 + (tokens[$1] ?? 0) },
            count: tail.reduce(0) { $0 + (counts[$1] ?? 0) }, isOther: true)
        return Array(head) + [other]
    }

    /// 同色系（强调色）深浅区分来源；不用状态色。
    static func color(at index: Int, isOther: Bool, ds: DSColors) -> Color {
        if isOther { return ds.accent.base.opacity(0.2) }
        let levels: [Double] = [1.0, 0.7, 0.5, 0.35]
        return ds.accent.base.opacity(levels[min(index, levels.count - 1)])
    }
}

/// 来源占比：横条 + 简短图例。读屏读出每个来源的 token 数。
struct InspectorSourceShareBar: View {
    let shares: [InspectorSourceShare]

    private var total: Int { shares.reduce(0) { $0 + $1.tokens } }

    var body: some View {
        DSColorReader { ds in
            VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                InspectorSegmentedBar(
                    segments: shares.enumerated().map { item in
                        InspectorSegmentedBar.Segment(
                            id: item.element.id,
                            value: Double(item.element.tokens),
                            color: InspectorSourceShare.color(at: item.offset, isOther: item.element.isOther, ds: ds))
                    })
                VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                    ForEach(Array(shares.enumerated()), id: \.element.id) { item in
                        HStack(spacing: DS.Spacing.s8) {
                            Circle()
                                .fill(InspectorSourceShare.color(
                                    at: item.offset, isOther: item.element.isOther, ds: ds))
                                .frame(width: 8, height: 8)
                            Text(item.element.name)
                                .dsText(.caption, .secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: DS.Spacing.s4)
                            Text(InspectorFormat.tokens(item.element.tokens))
                                .dsText(.micro, .tertiary)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("来源占比")
            .accessibilityValue(
                shares.map { "\($0.name) \($0.tokens) tokens" }.joined(separator: "，")
                    + "，共 \(total) tokens")
            .help(shares.map { "\($0.name)：\($0.tokens) tokens · \($0.count) 项" }.joined(separator: "\n"))
        }
    }
}

// MARK: - 上下文占用

/// 最近一回合的上下文占用：环 + “已用 / 窗口”。长句进悬停和读屏。
struct InspectorOccupancyGauge: View {
    let fraction: Double
    let inputTokens: Int
    let windowTokens: Int
    let isEstimate: Bool
    let fullText: String

    var body: some View {
        DSColorReader { ds in
            let color: Color = fraction >= 1 ? ds.status.danger.icon
                : (fraction >= 0.85 ? ds.status.warning.icon : ds.accent.base)
            HStack(spacing: DS.Spacing.s12) {
                InspectorProgressRing(fraction: fraction, color: color, diameter: 40)
                VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                    Text("\(InspectorFormat.tokens(inputTokens)) / \(InspectorFormat.tokens(windowTokens))")
                        .dsText(.label, .primary)
                        .monospacedDigit()
                        .lineLimit(1)
                    HStack(spacing: DS.Spacing.s4) {
                        Text("上下文占用").dsText(.micro, .tertiary)
                        if isEstimate {
                            Text("估算")
                                .dsText(.micro, .secondary)
                                .padding(.horizontal, DS.Spacing.s4)
                                .background(Capsule().fill(ds.fill.subtle))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("最近回合占用")
            .accessibilityValue(fullText)
            .help(fullText)
        }
    }
}
