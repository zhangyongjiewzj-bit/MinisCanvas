import AppKit
import SwiftUI
import MinisCore

/// Bounded source metadata projected from one accepted ContextManifest entry.
/// It deliberately contains no source content and does not discover files.
struct ChatInspectorSourceItem: Sendable, Equatable, Hashable, Identifiable {
    let identifier: String
    let provenance: String
    let tokenCost: Int
    let required: Bool
    let level: ContextItem.Level
    let scope: String

    var id: String {
        "\(identifier)|\(provenance)|\(tokenCost)|\(required)"
    }

    init(entry: ContextManifest.Entry) {
        identifier = entry.identifier
        provenance = entry.provenance
        tokenCost = entry.tokenCost
        required = entry.required
        level = entry.level
        scope = entry.scope
    }
}

/// A bounded construction summary, never prompt or dialog content. The values
/// come from the same immutable manifest/receipt, not current Settings or model.
struct ChatInspectorContextSummary: Sendable, Equatable {
    let runID: String
    let turnID: Int
    let snapshot: ConversationContextSnapshotV1
    let entries: [ContextManifest.Entry]
    let receipt: ContextManifestReceipt
}

/// Immutable chat-only view model assembled by the production composition root.
/// After capture it holds only value projections and no mutable store reference.
enum ChatInspectorListPresentation {
    static func summary(count: Int, limit: Int, unit: String) -> String {
        count == limit ? "最近 \(limit) 项（上限）" : "\(count) \(unit)"
    }

    /// 工具耗时的短写法：毫秒 / 秒（一位小数）/ 分秒。
    static func elapsedText(milliseconds: Int) -> String {
        if milliseconds < 1000 { return "\(milliseconds) 毫秒" }
        let seconds = Double(milliseconds) / 1000
        if seconds < 60 { return String(format: "%.1f 秒", seconds) }
        let total = Int(seconds.rounded())
        return "\(total / 60) 分 \(total % 60) 秒"
    }

    static func pathParts(_ path: String) -> (fileName: String, parent: String) {
        let parts = path.split(separator: "/").map(String.init)
        let fileName = parts.last ?? path
        let parents = Array(parts.dropLast())
        let parent = path.hasPrefix("/") && !parents.isEmpty
            ? "…/" + parents.suffix(2).joined(separator: "/")
            : parents.joined(separator: "/")
        return (fileName, parent)
    }
}

struct ChatInspectorSnapshot: Sendable, Equatable {
    static let maxActivityRows = 40
    static let maxToolRows = 40
    static let maxFileChangeRows = 40

    let sessionID: String?
    let providerLabel: String
    let modelLabel: String
    let engineLabel: String
    let messageCount: Int
    let activeSessionCount: Int
    let archivedSessionCount: Int
    let tokenUsageLabel: String
    let budgetIsWarning: Bool
    let budgetIsOverLimit: Bool
    /// 预算用量比例（0...1+）。调用方没给时，从 `tokenUsageLabel` 还原。
    let budgetUsageFraction: Double?
    let currentTaskID: String?
    let taskSnapshots: [AgentTaskSnapshot]
    let receiptRows: [TaskCenterReceiptRow]
    let sourceItems: [ChatInspectorSourceItem]
    let contextSummary: ChatInspectorContextSummary?
    /// D-OUTPUT-01：canonical 工具生命周期事件本体；呈现由 ToolEventCard 的
    /// 可折叠摘要卡负责（展开面经 ConversationEventProjection.display 脱敏）。
    let toolEvents: [MinisCore.ConversationEvent]
    let omittedToolEventCount: Int
    struct ActivityRow: Equatable, Sendable {
        let display: ConversationEventDisplayProjection
        let occurredAt: Date
        let actionLabel: String?
    }
    let activityEvents: [ActivityRow]
    let omittedActivityEventCount: Int
    /// D-OUTPUT-02：智能体 file_write/file_edit 成功事实（可展开变更列表 +
    /// 逐文件有界脱敏 Diff），由 RecordingToolExecutor 缝产出，纯值消费。
    let fileChanges: [AgentFileChangeRecord]
    let turnFileChanges: [TurnFileChange]
    /// Exact successful write attempts projected from the production ledger
    /// and canonical terminal facts; old or failed calls are absent.
    let fileArtifacts: [ProducedFileArtifactEvidence]
    let artifactPersistenceUnavailable: Bool
    /// shell 命令文本里出现且命令结束后存在的新文件（命令生成，未经写入验证）；与已证实产物分开显示。
    let commandGeneratedPaths: [String]
    let persistence: SessionCompactProjection

    init(
        sessionID: String?,
        providerLabel: String,
        modelLabel: String,
        engineLabel: String,
        messageCount: Int,
        activeSessionCount: Int,
        archivedSessionCount: Int,
        tokenUsageLabel: String,
        budgetIsWarning: Bool,
        budgetIsOverLimit: Bool,
        budgetUsageFraction: Double? = nil,
        currentTaskID: String?,
        taskSnapshots: [AgentTaskSnapshot],
        receiptRows: [TaskCenterReceiptRow],
        sourceItems: [ChatInspectorSourceItem],
        contextSummary: ChatInspectorContextSummary? = nil,
        toolEvents: [MinisCore.ConversationEvent],
        omittedToolEventCount: Int,
        activityEvents: [ActivityRow],
        omittedActivityEventCount: Int,
        fileChanges: [AgentFileChangeRecord] = [],
        turnFileChanges: [TurnFileChange] = [],
        fileArtifacts: [ProducedFileArtifactEvidence] = [],
        artifactPersistenceUnavailable: Bool = false,
        commandGeneratedPaths: [String] = [],
        persistence: SessionCompactProjection
    ) {
        self.sessionID = sessionID
        self.providerLabel = providerLabel
        self.modelLabel = modelLabel
        self.engineLabel = engineLabel
        self.messageCount = max(0, messageCount)
        self.activeSessionCount = max(0, activeSessionCount)
        self.archivedSessionCount = max(0, archivedSessionCount)
        self.tokenUsageLabel = tokenUsageLabel
        self.budgetIsWarning = budgetIsWarning
        self.budgetIsOverLimit = budgetIsOverLimit
        self.budgetUsageFraction = budgetUsageFraction
        self.currentTaskID = currentTaskID
        self.taskSnapshots = taskSnapshots
        self.receiptRows = receiptRows
        self.sourceItems = sourceItems
        self.contextSummary = contextSummary
        self.toolEvents = toolEvents
        self.omittedToolEventCount = max(0, omittedToolEventCount)
        self.activityEvents = activityEvents
        self.omittedActivityEventCount = max(0, omittedActivityEventCount)
        self.fileChanges = fileChanges
        self.turnFileChanges = turnFileChanges
        self.fileArtifacts = fileArtifacts
        self.artifactPersistenceUnavailable = artifactPersistenceUnavailable
        self.commandGeneratedPaths = commandGeneratedPaths
        self.persistence = persistence
    }

    static let empty = ChatInspectorSnapshot(
        sessionID: nil,
        providerLabel: "未标识",
        modelLabel: "默认",
        engineLabel: "不可用",
        messageCount: 0,
        activeSessionCount: 0,
        archivedSessionCount: 0,
        tokenUsageLabel: "已用 0 / 0 tokens",
        budgetIsWarning: false,
        budgetIsOverLimit: false,
        currentTaskID: nil,
        taskSnapshots: [],
        receiptRows: [],
        sourceItems: [],
        toolEvents: [],
        omittedToolEventCount: 0,
        activityEvents: [],
        omittedActivityEventCount: 0,
        persistence: SessionCompactProjection(sessionID: nil, store: nil)
    )
}

/// A7-A right-side chat inspector（“概览”页）. It is a pure value consumer and never owns
/// chat, bridge, canvas, task, or persistence authority.
///
/// 概览只放：会话摘要、预算提示、工具统计与最近几条、有内容才出现的来源/改动/活动/压缩区块。
/// 完整的工具调用明细在对话区；没有内容的区块不显示空折叠条，统一用一行空状态代替。
struct ChatInspectorView: View {
    /// 概览里只保留最近几条工具事实，完整明细在对话区。
    static let recentToolRows = 3

    let snapshot: ChatInspectorSnapshot
    /// The existing compaction entry remains the sole mutation owner.
    let onCompact: (() -> Void)?
    /// The composition root routes this ledger-bound identity through the
    /// existing Task Center navigation stack. The inspector never changes
    /// the active chat session or reads a child transcript itself.
    let onOpenChildSession: (TaskCenterChildSessionNavigation) -> Void
    let onLoadOlderToolEvents: () -> Void
    let contextOccupancy: ChatContextOccupancy?
    let activeSessionID: String?
    let onReadCompactionSummary: (SessionCompactProjection.CheckpointIdentity) -> String?
    let onUndoCompaction: ((SessionCompactProjection.CheckpointIdentity) -> Void)?
    let budgetResetTarget: SessionBudgetResetTarget?
    let budgetResetBlockedReason: String?
    let onConfirmBudgetReset: ((SessionBudgetResetTarget) -> Void)?
    /// 带压缩指引的压缩；没有给出时检查器里不显示指引输入。
    let onCompactWithHint: ((String) -> Void)?
    @State private var pendingBudgetReset: SessionBudgetResetTarget?
    @State private var compactionHint = ""

    init(
        snapshot: ChatInspectorSnapshot,
        onCompact: (() -> Void)? = nil,
        onOpenChildSession: @escaping (TaskCenterChildSessionNavigation) -> Void,
        onLoadOlderToolEvents: @escaping () -> Void = {},
        contextOccupancy: ChatContextOccupancy? = nil,
        activeSessionID: String? = nil,
        onReadCompactionSummary: @escaping (SessionCompactProjection.CheckpointIdentity) -> String? = { _ in nil },
        onUndoCompaction: ((SessionCompactProjection.CheckpointIdentity) -> Void)? = nil,
        budgetResetTarget: SessionBudgetResetTarget? = nil,
        budgetResetBlockedReason: String? = nil,
        onConfirmBudgetReset: ((SessionBudgetResetTarget) -> Void)? = nil,
        onCompactWithHint: ((String) -> Void)? = nil
    ) {
        self.onCompactWithHint = onCompactWithHint
        self.snapshot = snapshot
        self.onCompact = onCompact
        self.onOpenChildSession = onOpenChildSession
        self.onLoadOlderToolEvents = onLoadOlderToolEvents
        self.contextOccupancy = contextOccupancy
        self.activeSessionID = activeSessionID
        self.onReadCompactionSummary = onReadCompactionSummary
        self.onUndoCompaction = onUndoCompaction
        self.budgetResetTarget = budgetResetTarget
        self.budgetResetBlockedReason = budgetResetBlockedReason
        self.onConfirmBudgetReset = onConfirmBudgetReset
    }

    private var hasFileChanges: Bool {
        snapshot.artifactPersistenceUnavailable || !snapshot.fileChanges.isEmpty
            || !snapshot.fileArtifacts.isEmpty || !snapshot.commandGeneratedPaths.isEmpty
    }

    private var hasSources: Bool {
        !snapshot.sourceItems.isEmpty || snapshot.contextSummary != nil
    }

    private var hasPersistenceFacts: Bool {
        snapshot.persistence.checkpointID != nil
            || snapshot.persistence.parentSessionID != nil
            || snapshot.persistence.forkedThroughRevision != nil
    }

    var body: some View {
        ScrollView {
            // MC4-047：各区块列表都有上限（最多 40 行），用普通 VStack。外层懒加载列表套
            // 折叠区块、区块里再套懒加载列表时，两次卡死采样都停在懒加载列表反复重排上。
            VStack(alignment: .leading, spacing: DS.Spacing.s12) {
                budgetNotice
                overviewSection
                toolSection
                fileChangesSection
                sourceSection
                activitySection
                persistenceSection
                emptyOverviewHint
            }
            .padding(DS.Spacing.s12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("chat-inspector")
        .sessionBudgetResetConfirmation($pendingBudgetReset) { target in
            onConfirmBudgetReset?(target)
        }
    }

    /// 预算用量比例：优先用调用方给的值；超限时至少显示满条。
    private var budgetFraction: Double? {
        let value = snapshot.budgetUsageFraction
            ?? InspectorFormat.usageFraction(fromLabel: snapshot.tokenUsageLabel)
        if let value { return snapshot.budgetIsOverLimit ? max(value, 1) : value }
        return snapshot.budgetIsOverLimit ? 1 : nil
    }

    /// 预算告警：始终可见的卡片（不随区块折叠），重置入口直接在这里。
    @ViewBuilder
    private var budgetNotice: some View {
        if snapshot.budgetIsOverLimit || snapshot.budgetIsWarning {
            DSColorReader { ds in
                InspectorCard {
                    HStack(spacing: DS.Spacing.s8) {
                        InspectorStatusDot(
                            color: snapshot.budgetIsOverLimit ? ds.status.danger.icon : ds.status.warning.icon)
                        Text(snapshot.budgetIsOverLimit ? "预算已超限" : "用量接近上限")
                            .dsFont(.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(snapshot.budgetIsOverLimit ? ds.status.danger.text : ds.status.warning.text)
                        Spacer(minLength: 0)
                        if let fraction = budgetFraction {
                            Text(InspectorFormat.percent(fraction))
                                .dsFont(.label)
                                .monospacedDigit()
                                .foregroundStyle(snapshot.budgetIsOverLimit ? ds.status.danger.text : ds.status.warning.text)
                        }
                    }
                    if let fraction = budgetFraction {
                        InspectorUsageBar(
                            fraction: fraction,
                            color: snapshot.budgetIsOverLimit ? ds.status.danger.icon : ds.status.warning.icon)
                    }
                    if snapshot.budgetIsOverLimit,
                       let target = budgetResetTarget, let activeSessionID,
                       snapshot.sessionID == activeSessionID, target.sessionID.uuidString == activeSessionID,
                       onConfirmBudgetReset != nil {
                        Button("重置本会话预算") { pendingBudgetReset = target }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityIdentifier("chat-inspector.budget-reset")
                            .disabled(budgetResetBlockedReason != nil)
                        if let reason = budgetResetBlockedReason {
                            Text(reason).dsText(.caption, .secondary)
                        }
                    }
                }
            }
        }
    }

    private var overviewSection: some View {
        InspectorSection(
            identifier: "chat-inspector.overview",
            title: "会话",
            icon: "bubble.left.and.bubble.right",
            catalogIcon: .messages,
            summary: snapshot.sessionID == nil ? "未选择" : "活动"
        ) {
            HStack(alignment: .top, spacing: DS.Spacing.s12) {
                InspectorMetricTile(icon: .message, value: "\(snapshot.messageCount)", label: "消息")
                InspectorMetricTile(
                    icon: .activity, value: "\(snapshot.activeSessionCount)", label: "活动会话")
                InspectorMetricTile(
                    icon: .archive, value: "\(snapshot.archivedSessionCount)", label: "归档")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("会话")
            .accessibilityValue(
                "消息 \(snapshot.messageCount)，\(snapshot.activeSessionCount) 活动，\(snapshot.archivedSessionCount) 归档")
            engineStatusRow
        }
    }

    /// 智能体状态：状态点 + 短词（在线 / 回退 / 不可用）。
    private var engineStatusRow: some View {
        DSColorReader { ds in
            let isOnline = snapshot.engineLabel == "在线"
            let isUnavailable = snapshot.engineLabel == "不可用"
            HStack(spacing: DS.Spacing.s8) {
                MinisIconView(.cpu, size: DS.IconSize.sm)
                    .foregroundPalette(ds.fg.tertiary)
                InspectorStatusDot(
                    color: isOnline ? ds.status.success.icon
                        : (isUnavailable ? ds.status.danger.icon : ds.status.warning.icon))
                Text(snapshot.engineLabel)
                    .dsText(.label, .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: DS.Row.compact)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("智能体")
            .accessibilityValue(snapshot.engineLabel)
            .help("智能体：\(snapshot.engineLabel)")
        }
    }

    @ViewBuilder
    private var sourceSection: some View {
        if hasSources {
            InspectorSection(
                identifier: "chat-inspector.sources",
                title: "来源文件",
                icon: "doc.text",
                catalogIcon: .document,
                summary: "\(snapshot.sourceItems.count) 项"
            ) {
                if let occupancy = contextOccupancy {
                    InspectorOccupancyGauge(
                        fraction: occupancy.fraction,
                        inputTokens: occupancy.inputTokens,
                        windowTokens: occupancy.windowTokens,
                        isEstimate: occupancy.isLocalEstimate || occupancy.windowIsEstimated,
                        fullText: occupancy.display)
                } else {
                    Text("最近回合占用 —")
                        .dsText(.caption, .tertiary)
                        .accessibilityLabel("最近回报占用")
                        .accessibilityValue("—")
                }
                let shares = InspectorSourceShare.shares(from: snapshot.sourceItems)
                if shares.contains(where: { $0.tokens > 0 }) {
                    InspectorSourceShareBar(shares: shares)
                }
                if let context = snapshot.contextSummary {
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        let dropped = context.receipt.droppedEntryIDs.count
                        HStack(alignment: .top, spacing: DS.Spacing.s12) {
                            InspectorMetricTile(
                                icon: .refresh, value: "\(context.turnID)", label: "回合")
                            InspectorMetricTile(
                                icon: .database, value: InspectorFormat.tokens(context.receipt.usedBudget),
                                label: "来源 tokens",
                                detail: "\(context.receipt.usedBudget) tokens（估算）")
                            InspectorMetricTile(
                                icon: .document,
                                value: dropped > 0 ? "\(context.entries.count)/\(context.entries.count + dropped)" : "\(context.entries.count)",
                                label: "已选条目",
                                detail: "\(context.entries.count) 已选 · \(dropped) 未选")
                        }
                        DisclosureGroup("技术详情") {
                            InspectorValueRow("服务商 / 模型", "\(context.snapshot.providerID) / \(context.snapshot.modelID)")
                            InspectorValueRow("配置指纹", context.snapshot.configurationFingerprint)
                        }
                        .dsFont(.caption)
                    }
                    .accessibilityIdentifier("chat-inspector.context-summary")
                } else {
                    Text("还没有本轮上下文记录，发送消息后可在这里查看。")
                        .dsText(.caption, .secondary)
                        .accessibilityIdentifier("chat-inspector.context-summary")
                }
                if snapshot.sourceItems.isEmpty {
                    InspectorEmptyState(text: "当前回合没有可显示的结构化来源")
                } else {
                    // 明细放进展开区：逐项来源、token 与技术详情。
                    DisclosureGroup("来源明细 · \(snapshot.sourceItems.count) 项") {
                        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                            ForEach(Array(snapshot.sourceItems.enumerated()), id: \.offset) { item in
                                let source = item.element
                                VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                                    Text(source.identifier)
                                        .dsText(.label, .primary)
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                    HStack(spacing: DS.Spacing.s8) {
                                        Text(source.provenance)
                                        Text("\(source.tokenCost) tokens")
                                        DisclosureGroup("技术详情") {
                                            Text("\(source.level.rawValue) · \(source.scope)")
                                        }
                                        if source.required { Text("必需") }
                                    }
                                    .dsText(.micro, .tertiary)
                                }
                            }
                        }
                        .padding(.top, DS.Spacing.s4)
                    }
                    .dsFont(.caption)
                }
            }
        }
    }

    /// 工具：概览只给统计（次数、失败数、耗时）和最近几条；完整明细在对话区。
    @ViewBuilder
    private var toolSection: some View {
        if !snapshot.toolEvents.isEmpty {
            let events = snapshot.toolEvents
            let failedCount = events.filter { $0.status == .failed }.count
            let elapsedMilliseconds = events.compactMap(\.elapsedMilliseconds).reduce(0, +)
            let recent = Array(events.suffix(Self.recentToolRows))
            InspectorSection(
                identifier: "chat-inspector.tools",
                title: "工具",
                icon: "wrench.and.screwdriver",
                summary: "\(events.count) 次 · 失败 \(failedCount)"
            ) {
                toolOverview(events: events, failedCount: failedCount, elapsedMilliseconds: elapsedMilliseconds)
                // D-OUTPUT-01：每条工具/子智能体生命周期事实先是一行图标摘要（类型图标 + 目标 +
                // 耗时 + 状态图标，文字进悬停），点开才是可折叠摘要卡（ToolEventCard：
                // 脱敏摘要 + 耗时/Provider/Model/错误类别等详情）。
                VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                    ForEach(recent) { event in
                        InspectorRecentToolRow(event: event) {
                            ToolEventCard(event: event, concurrentEvents: snapshot.toolEvents)
                        }
                    }
                }
                .help("最近 \(recent.count) 条；完整明细在对话区。")
                if snapshot.omittedToolEventCount > 0 {
                    DSColorReader { ds in
                        Button("统计仅含已加载的记录；加载更早的工具事实（尚有 \(snapshot.omittedToolEventCount) 条）") {
                            onLoadOlderToolEvents()
                        }
                        .buttonStyle(.plain)
                        .dsFont(.caption)
                        .foregroundStyle(ds.accent.base)
                        .accessibilityIdentifier("chat-inspector.tools.load-older")
                        .accessibilityHint("按需加载较早的工具事实摘要")
                    }
                }
            }
        }
    }

    /// 成功/失败比例环 + 三个指标块（次数、失败、耗时）。
    private func toolOverview(
        events: [MinisCore.ConversationEvent], failedCount: Int, elapsedMilliseconds: Int
    ) -> some View {
        let total = events.count
        let succeededCount = events.filter { $0.status == .succeeded }.count
        let settled = succeededCount + failedCount
        let elapsed = ChatInspectorListPresentation.elapsedText(milliseconds: elapsedMilliseconds)
        return DSColorReader { ds in
            HStack(alignment: .center, spacing: DS.Spacing.s12) {
                InspectorRing(
                    segments: [
                        InspectorRingSegment(
                            fraction: Double(succeededCount) / Double(max(total, 1)),
                            color: ds.status.success.icon),
                        InspectorRingSegment(
                            fraction: Double(failedCount) / Double(max(total, 1)),
                            color: ds.status.danger.icon)
                    ],
                    diameter: 44,
                    center: {
                        Text(settled > 0 ? InspectorFormat.percent(Double(succeededCount) / Double(settled)) : "—")
                            .dsText(.micro, .primary)
                            .monospacedDigit()
                            .lineLimit(1)
                    })
                InspectorMetricTile(icon: .activity, value: "\(total)", label: "调用")
                InspectorMetricTile(
                    icon: .warning, value: "\(failedCount)", label: "失败",
                    tone: failedCount > 0 ? .danger : .primary)
                InspectorMetricTile(
                    icon: .schedule,
                    value: InspectorFormat.shortElapsed(milliseconds: elapsedMilliseconds),
                    label: "耗时", detail: elapsed)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("工具调用 \(total) 次，失败 \(failedCount) 次，耗时 \(elapsed)")
            .accessibilityValue(settled > 0 ? "成功 \(succeededCount) 次" : "尚无已完成的调用")
            .help("成功 \(succeededCount) · 失败 \(failedCount) · 共 \(total) 次，耗时 \(elapsed)")
        }
    }

    @ViewBuilder
    private var fileChangesSection: some View {
        if hasFileChanges {
            InspectorSection(
                identifier: "chat-inspector.file-changes",
                title: "变更文件",
                icon: "doc.on.doc",
                summary: snapshot.artifactPersistenceUnavailable ? "引用记录不可用" : ChatInspectorListPresentation.summary(count: snapshot.fileChanges.count, limit: ChatInspectorSnapshot.maxFileChangeRows, unit: "项")
            ) {
                if snapshot.artifactPersistenceUnavailable {
                    InspectorEmptyState(text: "产物引用记录读取或保存失败；文件可能已写入，引用暂不可用。原记录未被清空。")
                }
                if !snapshot.fileChanges.isEmpty {
                    // D-OUTPUT-02：可展开变更列表（每文件一行），展开查看逐文件
                    // 有界脱敏 Diff。列表本身是纯值投影，不做任何目录扫描。
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        ForEach(Array(snapshot.fileChanges.enumerated()), id: \.element.id) { _, change in
                            FileChangeRow(change: change)
                        }
                    }
                }
                if !snapshot.fileArtifacts.isEmpty {
                    Text("已证实产物 · \(snapshot.fileArtifacts.count) 项")
                        .dsText(.micro, .secondary)
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        ForEach(Array(snapshot.fileArtifacts.enumerated()), id: \.offset) { _, artifact in
                            FileArtifactEvidenceRow(artifact: artifact)
                        }
                    }
                }
                if !snapshot.commandGeneratedPaths.isEmpty {
                    Text("命令生成 · \(snapshot.commandGeneratedPaths.count) 项（未经写入验证）")
                        .dsText(.micro, .secondary)
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        ForEach(snapshot.commandGeneratedPaths, id: \.self) { path in
                            CommandGeneratedArtifactRow(path: path)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var activitySection: some View {
        if !snapshot.activityEvents.isEmpty {
            InspectorSection(
                identifier: "chat-inspector.activity",
                title: "活动日志",
                icon: "clock.arrow.circlepath",
                summary: ChatInspectorListPresentation.summary(count: snapshot.activityEvents.count, limit: ChatInspectorSnapshot.maxActivityRows, unit: "条"),
                initiallyExpanded: false
            ) {
                // 时间线：竖线 + 圆点（内含类型图标）+ 短标签 + 相对时间；摘要进悬停。
                VStack(alignment: .leading, spacing: 0) {
                    let rows = Array(snapshot.activityEvents.enumerated())
                    ForEach(rows, id: \.offset) { item in
                        let event = item.element.display
                        let status = InspectorToolGlyph.status(event.status)
                        let summary = event.kind == .tool ? event.summary.replacingOccurrences(
                            of: "仅显示统计，结果正文未在此展示；", with: "仅显示统计 · "
                        ) : event.summary
                        InspectorTimelineRow(
                            icon: InspectorToolGlyph.icon(forKind: event.kind),
                            state: status.state == .active ? .normal : status.state,
                            title: item.element.actionLabel ?? event.kindLabel,
                            detail: "\(summary)，\(event.statusLabel)",
                            date: item.element.occurredAt,
                            isFirst: item.offset == 0,
                            isLast: item.offset == rows.count - 1)
                    }
                }
                if snapshot.omittedActivityEventCount > 0 {
                    Text("另有 \(snapshot.omittedActivityEventCount) 条较早活动")
                        .dsText(.micro, .tertiary)
                }
            }
        }
    }

    @ViewBuilder
    private var persistenceSection: some View {
        if hasPersistenceFacts || onCompact != nil {
            InspectorSection(
                identifier: "chat-inspector.persistence",
                title: "压缩与恢复",
                icon: "arrow.clockwise.circle",
                summary: snapshot.persistence.stateLabel,
                // 有检查点、父会话或分叉信息时才默认展开；压缩按钮在展开后可用。
                hasContent: hasPersistenceFacts
            ) {
                if let checkpointID = snapshot.persistence.checkpointID {
                    InspectorValueRow("Checkpoint", String(checkpointID.prefix(12)))
                }
                if let sourceRevision = snapshot.persistence.sourceRevision,
                   let resultRevision = snapshot.persistence.resultRevision {
                    InspectorValueRow("Revision", "\(sourceRevision) → \(resultRevision)")
                }
                if let identity = snapshot.persistence.summaryIdentity,
                   identity.sessionID == activeSessionID {
                    CompactionSummaryDisclosure { onReadCompactionSummary(identity) }
                        .id(identity)
                }
                if let identity = snapshot.persistence.undoIdentity,
                   identity.sessionID == activeSessionID, let onUndoCompaction {
                    Button("撤销压缩") { onUndoCompaction(identity) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("让后续对话使用原始上下文，保留聊天记录、附件和文件。")
                        .accessibilityIdentifier("chat-inspector.compaction-undo")
                }
                if let parentSessionID = snapshot.persistence.parentSessionID {
                    InspectorValueRow("父会话", String(parentSessionID.prefix(12)))
                }
                if let forkedThroughRevision = snapshot.persistence.forkedThroughRevision {
                    InspectorValueRow("分叉边界", "rev \(forkedThroughRevision)")
                }
                if let onCompact {
                    DSDivider()
                    if onCompactWithHint != nil {
                        TextField("压缩指引（可选），例如：保留数据库迁移的决定", text: $compactionHint)
                            .textFieldStyle(.roundedBorder)
                            .dsFont(.caption)
                            .accessibilityIdentifier("chat-inspector.compaction-hint")
                    }
                    DSColorReader { ds in
                        Button(action: {
                            let hint = compactionHint.trimmingCharacters(in: .whitespacesAndNewlines)
                            compactionHint = ""
                            if hint.isEmpty { onCompact() } else if let onCompactWithHint { onCompactWithHint(hint) } else { onCompact() }
                        }) {
                            Label { Text("压缩上下文（保留最近 3 条）") } icon: {
                                MinisIconView(.activity, size: DS.IconSize.sm)
                            }
                            .dsFont(.caption)
                            .fontWeight(.medium)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(
                            snapshot.budgetIsOverLimit
                                ? ds.status.danger.icon
                                : (snapshot.budgetIsWarning ? ds.status.warning.icon : ds.accent.base)
                        )
                        .help("把早前对话折叠成摘要，保留最近 3 条消息；上方可以先写压缩指引，告诉模型摘要里要保留什么")
                    }
                }
            }
        }
    }

    /// 新会话里没有任何可显示的区块时，用一行说明代替一排空折叠条。
    @ViewBuilder
    private var emptyOverviewHint: some View {
        if snapshot.toolEvents.isEmpty && !hasFileChanges && !hasSources
            && snapshot.activityEvents.isEmpty {
            InspectorEmptyState(text: "还没有工具调用、来源或文件改动；开始对话后会显示在这里。")
                .accessibilityIdentifier("chat-inspector.empty-hint")
        }
    }
}

/// “任务”页：当前任务与子智能体摘要 + 调用方给的任务看板。看板内容由调用方提供，
/// 这里只负责版面，不持有任何会话或任务存储。
struct InspectorTasksPage<Board: View>: View {
    let snapshot: ChatInspectorSnapshot
    let onOpenChildSession: (TaskCenterChildSessionNavigation) -> Void
    private let board: () -> Board

    init(
        snapshot: ChatInspectorSnapshot,
        onOpenChildSession: @escaping (TaskCenterChildSessionNavigation) -> Void,
        @ViewBuilder board: @escaping () -> Board
    ) {
        self.snapshot = snapshot
        self.onOpenChildSession = onOpenChildSession
        self.board = board
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.s12) {
                InspectorSection(
                    identifier: "chat-inspector.current-task",
                    title: "当前任务",
                    icon: "checklist",
                    catalogIcon: .task,
                    summary: snapshot.currentTaskID == nil ? "未绑定" : "已绑定",
                    hasContent: snapshot.currentTaskID != nil || !snapshot.taskSnapshots.isEmpty
                        || !snapshot.receiptRows.isEmpty
                ) {
                    TaskSummaryView(
                        currentTaskID: snapshot.currentTaskID,
                        viewerSessionID: snapshot.sessionID,
                        taskSnapshots: snapshot.taskSnapshots,
                        receiptRows: snapshot.receiptRows,
                        onOpenChildSession: onOpenChildSession
                    )
                }
                board()
            }
            .padding(DS.Spacing.s12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("chat-inspector.tasks-page")
    }
}

private struct CompactionSummaryDisclosure: View {
    let readSummary: () -> String?
    @State private var summary: String?

    var body: some View {
        DisclosureGroup("查看摘要", isExpanded: Binding(
            get: { summary != nil },
            set: { expanded in
                summary = expanded ? (readSummary() ?? "摘要不可用") : nil
            }
        )) {
            if let summary {
                Text(verbatim: summary)
                    .dsText(.label, .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("chat-inspector.compaction-summary.text")
            }
        }
        .dsFont(.caption)
        .accessibilityIdentifier("chat-inspector.compaction-summary")
        .onDisappear { summary = nil }
    }
}

struct FileArtifactEvidenceRow: View {
    let artifact: ProducedFileArtifactEvidence
    @State private var isExpanded = false
    @State private var actionFeedback: String?
    @Environment(\.agentArtifactOutputAction) private var onArtifactAction

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                if let onArtifactAction {
                    HStack(spacing: DS.Spacing.s8) {
                        Button("在访达中显示") { actionFeedback = onArtifactAction(artifact, .finderReveal).message }
                        Button("复制路径") { actionFeedback = onArtifactAction(artifact, .copySafePath).message }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Text(actionFeedback ?? "操作前将按台账记录和文件摘要重新核验。")
                        .dsText(.micro, .secondary)
                }
                Text("生成时 SHA-256（写入字节）：\(artifact.outputSHA256)")
                Text("工具：\(artifact.producerToolName)")
                Text("Attempt：\(artifact.producerAttemptID)")
                Text("Receipt：\(artifact.producerReceiptID)")
                Text("Diff：\(artifact.diffID)")
            }
            .dsText(.monoSmall, .secondary)
            .textSelection(.enabled)
        } label: {
            HStack(spacing: DS.Spacing.s8) {
                Text(artifact.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: DS.Spacing.s4)
                if let onArtifactAction {
                    // 常用操作直接放在标题行，不必先展开；折叠时结果也显示在这里。
                    if !isExpanded, let actionFeedback {
                        Text(actionFeedback)
                            .dsText(.micro, .secondary)
                            .lineLimit(1)
                    }
                    Button("预览") { actionFeedback = feedback(onArtifactAction(artifact, .preview)) }
                    Button("系统打开") { actionFeedback = onArtifactAction(artifact, .systemOpen).message }
                } else {
                    Text("已验证产物引用 · 展开查看验证信息")
                        .dsText(.micro, .secondary)
                }
            }
            .dsFont(.caption)
            .frame(minHeight: DS.Row.compact)
        }
    }

    private func feedback(_ outcome: AgentFileOutputOutcome) -> String {
        outcome == .completed ? "已送至右侧预览。" : outcome.message
    }
}

/// shell 命令生成的文件：只表示命令文本里提到了它、且它在命令结束后存在并比命令开始更新，
/// 不是写入证明。操作前仍按文件类型拦截可执行内容。
struct CommandGeneratedArtifactRow: View {
    let path: String
    @State private var feedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s4) {
            HStack(spacing: DS.Spacing.s8) {
                Text(path).lineLimit(1).truncationMode(.middle).help(path)
                Spacer(minLength: DS.Spacing.s4)
                Text(CommandGeneratedArtifacts.statusLabel).dsText(.micro, .secondary)
            }
            .dsFont(.caption)
            .frame(minHeight: DS.Row.compact)
            HStack(spacing: DS.Spacing.s8) {
                Button("系统打开") { openFile() }
                Button("在访达中显示") {
                    feedback = NSWorkspace.shared.selectFile(
                        path, inFileViewerRootedAtPath: (path as NSString).deletingLastPathComponent)
                        ? nil : "文件已不存在或无法显示。"
                }
                Button("复制路径") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                    feedback = "路径已复制。"
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if let feedback {
                Text(feedback).dsText(.micro, .secondary)
            }
        }
    }

    private func openFile() {
        let url = URL(fileURLWithPath: path)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            feedback = "文件已不存在，无法打开。"
            return
        }
        let ok = AgentFileOutputActionConsumer.guardedSystemOpen(
            url, open: { NSWorkspace.shared.open($0) },
            reveal: { NSWorkspace.shared.selectFile($0.path, inFileViewerRootedAtPath: $0.deletingLastPathComponent().path) },
            openText: nil)
        feedback = ok ? nil : "系统未能完成文件操作。"
    }
}

/// One expandable changed-file row with its bounded, redacted per-file diff.
struct FileChangeRow: View {
    let change: AgentFileChangeRecord

    @State private var isExpanded = false
    @State private var actionFeedback: String?
    @Environment(\.agentFileOutputAction) private var onFileOutputAction
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                Text(change.diffText.isEmpty ? "（无逐文件 Diff 可显示）" : change.diffText)
                    .dsText(.monoSmall, .secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, DS.Spacing.s4)
                if let onFileOutputAction {
                    Text("操作前将重新核验文件与授权工作区。")
                        .dsText(.micro, .secondary)
                    HStack(spacing: DS.Spacing.s8) {
                        Button("右侧预览") {
                            let result = onFileOutputAction(change, .preview)
                            actionFeedback = result == .completed ? "已送至右侧预览。" : result.message
                        }
                        Button("系统打开") {
                            actionFeedback = onFileOutputAction(change, .systemOpen).message
                        }
                        Button("在 Finder 中显示") {
                            actionFeedback = onFileOutputAction(change, .finderReveal).message
                        }
                        Button("复制安全路径") {
                            actionFeedback = onFileOutputAction(change, .copySafePath).message
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    if let actionFeedback {
                        Text(actionFeedback)
                            .dsText(.micro, .secondary)
                            .accessibilityIdentifier("chat-inspector.file-output-feedback")
                    }
                }
            }
        } label: {
            let ds = DSColors.resolve(theme, colorScheme: colorScheme)
            HStack(spacing: DS.Spacing.s8) {
                Text(change.kind.label)
                    .dsFont(.micro)
                    .foregroundStyle(change.kind == .created ? ds.status.success.text : ds.fg.secondary)
                VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                    let path = ChatInspectorListPresentation.pathParts(change.path)
                    Text(path.fileName)
                        .dsText(.label, .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !path.parent.isEmpty {
                        Text(path.parent)
                            .dsText(.micro, .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .help(change.path)
                Spacer(minLength: DS.Spacing.s4)
                Text("+\(change.additions) −\(change.deletions)")
                    .dsText(.micro, .tertiary)
                Text(change.timestamp, style: .time)
                    .dsText(.micro, .tertiary)
            }
            .frame(minHeight: DS.Row.compact)
        }
        .dsFont(.caption)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AgentFileChangePresentation.accessibilityLabel(for: change))
    }
}


extension View {
    func sessionBudgetResetConfirmation(
        _ target: Binding<SessionBudgetResetTarget?>,
        onConfirm: @escaping (SessionBudgetResetTarget) -> Void
    ) -> some View {
        confirmationDialog(
            "重置本会话预算？",
            isPresented: Binding(
                get: { target.wrappedValue != nil },
                set: { if !$0 { target.wrappedValue = nil } }
            ),
            titleVisibility: .visible,
            presenting: target.wrappedValue
        ) { target in
            Button("确认重置预算", role: .destructive) { onConfirm(target) }
                .accessibilityIdentifier("chat-inspector.budget-reset.confirm")
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("会清零本会话的预算计数、未完成的请求租约和子任务去重记录。预算上限与用量历史保持不变。")
        }
    }
}
