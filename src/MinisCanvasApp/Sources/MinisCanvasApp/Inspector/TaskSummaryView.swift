import SwiftUI
import MinisCore

/// Read-only task and child projection for the chat inspector.
/// Lifecycle facts remain owned by AgentTaskStore and Task Center.
struct TaskSummaryView: View {
    let currentTaskID: String?
    var viewerSessionID: String? = nil
    let taskSnapshots: [AgentTaskSnapshot]
    let receiptRows: [TaskCenterReceiptRow]
    /// Producer-side seam for child-transcript reachability (H3): this view
    /// only exposes the child row as an operable element carrying the public
    /// `TaskCenterChildSessionNavigation` identity already defined at head.
    /// The jump consumer is a separate lane and injects the handler here;
    /// until then the affordance stays exposed and the press is inert.
    /// Defaulted so the existing value-only call site compiles unchanged.
    var onOpenChildSession: ((TaskCenterChildSessionNavigation) -> Void)? = nil

    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var ds: DSColors { DSColors.resolve(theme, colorScheme: colorScheme) }

    private var currentTask: AgentTaskSnapshot? {
        guard let currentTaskID else { return nil }
        return taskSnapshots.first { $0.taskID == currentTaskID }
    }

    private var currentReceipt: TaskCenterReceiptRow? {
        guard let currentTaskID else { return nil }
        return receiptRows.first { $0.taskID == currentTaskID }
    }

    private var childProjection: TaskSummaryChildProjection {
        TaskSummaryChildProjection(currentTaskID: currentTaskID, receiptRows: receiptRows,
            viewerSessionID: viewerSessionID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s12) {
            currentTaskSection
            childSection
        }
    }

    private var currentTaskSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            if let currentReceipt {
                HStack(spacing: DS.Spacing.s8) {
                    stateGlyph(
                        currentReceipt.lifecycleState,
                        fraction: TaskSummaryChildProjection.progressFraction(for: currentReceipt),
                        diameter: 32,
                        progressText: currentReceipt.isStale ? "进度未知" : currentReceipt.eventProgressTitle)
                    Text(currentReceipt.statusTitle)
                        .dsText(.label, .primary)
                        .fontWeight(.medium)
                    if currentReceipt.isStale {
                        Text("陈旧观测")
                            .dsText(.micro, .danger)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: DS.Row.regular)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("当前任务，状态：\(currentReceipt.statusTitle)")

                DisclosureGroup("内部 identity") {
                    InspectorValueRow("Task", currentReceipt.taskID)
                    InspectorValueRow("Parent", currentReceipt.parentID)
                    InspectorValueRow("Run", currentReceipt.runID ?? "未创建")
                    InspectorValueRow("Attempt", currentReceipt.attemptID ?? "未创建")
                    InspectorValueRow("Receipt", currentReceipt.receiptID)
                }
                .dsFont(.caption)
            } else if let currentTask {
                HStack(spacing: DS.Spacing.s8) {
                    InspectorStatusDot(color: statusColor(currentTask.status))
                    Text(statusTitle(currentTask.status))
                        .dsText(.label, .primary)
                        .fontWeight(.medium)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: DS.Row.compact)
                DisclosureGroup("内部 identity") {
                    InspectorValueRow("Task", currentTask.taskID)
                    InspectorValueRow("Parent", currentTask.parentID)
                }
                .dsFont(.caption)
            } else if taskSnapshots.isEmpty {
                InspectorEmptyState(text: "当前会话暂无任务事实")
            } else {
                InspectorEmptyState(text: "当前任务尚未产生可读回执")
            }

            if !taskSnapshots.isEmpty {
                Text("当前会话 \(taskSnapshots.count) 个任务投影")
                    .dsText(.micro, .tertiary)
            }
        }
    }

    private var childSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            Text("子智能体")
                .dsText(.micro, .secondary)
            if childProjection.rows.isEmpty {
                InspectorEmptyState(text: "暂无子任务投影")
            } else {
                childCountsBar
                LazyVStack(alignment: .leading, spacing: DS.Spacing.s8) {
                    ForEach(childProjection.rows) { row in
                        VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                            HStack(spacing: DS.Spacing.s8) {
                                stateGlyph(
                                    row.lifecycleState,
                                    fraction: TaskSummaryChildProjection.progressFraction(for: row),
                                    diameter: 28,
                                    progressText: childProjection.progressTitle(for: row))
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(row.isStale ? "\(row.statusTitle) · 陈旧观测" : row.statusTitle)
                                        .dsText(.label, .primary)
                                        .lineLimit(1)
                                    Text(row.currentStepTitle)
                                        .dsText(.micro, .tertiary)
                                        .lineLimit(1)
                                }
                                .help("步骤：\(row.currentStepTitle) · \(childProjection.progressTitle(for: row))")
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: DS.Row.regular)
                            DisclosureGroup("子任务详情") {
                                InspectorValueRow("Task", row.taskID)
                                InspectorValueRow("Parent", row.parentID)
                                InspectorValueRow("Run", row.runID ?? "未创建")
                                InspectorValueRow("Attempt", row.attemptID ?? "未创建")
                                InspectorValueRow("结果", row.resultSummaryTitle)
                                if let childSessionID = row.childSessionID {
                                    Button {
                                        if childProjection.allowsCurrentTaskNavigation(row),
                                           let navigation = row.childNavigation {
                                            onOpenChildSession?(navigation)
                                        }
                                    } label: {
                                        InspectorValueRow("子会话", childSessionID)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!childProjection.allowsCurrentTaskNavigation(row) || onOpenChildSession == nil)
                                    .help(childProjection.allowsCurrentTaskNavigation(row)
                                        ? "查看子会话" : "历史子任务可在任务中心查看")
                                    // Single-element AX recipe converged by the
                                    // 161/190 gate: combine first, then declare
                                    // traits/label/default action/identifier on
                                    // the projected element (declared ≠ exposed).
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityLabel(
                                        row.childNavigation?.accessibilityLabel
                                            ?? "打开子会话 \(childSessionID)"
                                    )
                                    .accessibilityValue("打开并保留父任务位置")
                                    .accessibilityAction {
                                        if childProjection.allowsCurrentTaskNavigation(row),
                                           let navigation = row.childNavigation {
                                            onOpenChildSession?(navigation)
                                        }
                                    }
                                    .accessibilityIdentifier("task-summary-child-session-\(childSessionID)")
                                }
                                if let failureReason = row.failureReason {
                                    InspectorValueRow("原因", failureReason, tint: ds.status.danger.text)
                                }
                            }
                            .dsFont(.caption)
                        }
                        .padding(.vertical, DS.Spacing.s4)
                    }
                }
            }
        }
    }

    /// 子智能体状态分布：分段横条 + 只列非零状态的圆点计数。原句进读屏与悬停。
    private var childCountsBar: some View {
        let projection = childProjection
        let items = [
            ChildCountItem(id: "running", label: "运行", count: projection.runningCount,
                           color: statusColor(TaskCenterReceiptState.running)),
            ChildCountItem(id: "approval", label: "待审批", count: projection.approvalCount,
                           color: statusColor(TaskCenterReceiptState.approvalRequired)),
            ChildCountItem(id: "failed", label: "失败", count: projection.failedCount,
                           color: statusColor(TaskCenterReceiptState.failed)),
            ChildCountItem(id: "completed", label: "完成", count: projection.completedCount,
                           color: statusColor(TaskCenterReceiptState.completed)),
            ChildCountItem(id: "other", label: "其他", count: projection.otherCount, color: ds.fg.tertiary),
            ChildCountItem(id: "stale", label: "观测待核", count: projection.staleCount, color: ds.fg.disabled)
        ].filter { $0.count > 0 }
        return VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            InspectorSegmentedBar(
                segments: items.map {
                    InspectorSegmentedBar.Segment(id: $0.id, value: Double($0.count), color: $0.color)
                })
            HStack(spacing: DS.Spacing.s12) {
                Text("\(projection.rows.count) 个")
                    .dsText(.caption, .secondary)
                    .fontWeight(.medium)
                ForEach(items, id: \.id) { item in
                    HStack(spacing: DS.Spacing.s4) {
                        InspectorStatusDot(color: item.color)
                        Text("\(item.label) \(item.count)")
                            .dsText(.micro, .secondary)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(projection.summaryTitle)
        .accessibilityIdentifier("child-agent-counts")
        .help(projection.summaryTitle)
    }

    /// 任务进度环：环按已完成比例填充（没有可证实的比例就只有底轨），中间是状态图标。
    private func stateGlyph(
        _ state: TaskCenterReceiptState, fraction: Double?, diameter: CGFloat, progressText: String?
    ) -> some View {
        let glyph = receiptIcon(state)
        return InspectorRing(
            segments: [InspectorRingSegment(fraction: fraction ?? 0, color: statusColor(state))],
            diameter: diameter, lineWidth: 3,
            center: {
                MinisIconView(glyph.icon, state: glyph.state, size: DS.IconSize.xs)
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("进度")
            .accessibilityValue(progressText ?? "进度未知")
            .help(progressText ?? "进度未知")
    }

    private func receiptIcon(_ state: TaskCenterReceiptState) -> (icon: MinisIcon, state: MinisIconState) {
        switch state {
        case .completed: return (.check, .success)
        case .failed: return (.close, .danger)
        case .running, .retrying: return (.spinner, .active)
        case .approvalRequired, .inputRequired: return (.handOpen, .normal)
        case .queued: return (.schedule, .normal)
        case .cancelled: return (.stop, .disabled)
        }
    }

    private func statusTitle(_ status: AgentTaskStatus) -> String {
        switch status {
        case .queued: return "排队"
        case .running: return "运行中"
        case .succeeded: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }

    private func statusColor(_ status: AgentTaskStatus) -> Color {
        switch status {
        case .queued: return ds.status.info.icon
        case .running: return ds.status.warning.icon
        case .succeeded: return ds.status.success.icon
        case .failed: return ds.status.danger.icon
        case .cancelled: return ds.fg.tertiary
        }
    }

    private func statusColor(_ status: TaskCenterReceiptState) -> Color {
        switch status {
        case .queued, .inputRequired: return ds.status.info.icon
        case .running, .approvalRequired, .retrying: return ds.status.warning.icon
        case .completed: return ds.status.success.icon
        case .failed: return ds.status.danger.icon
        case .cancelled: return ds.fg.tertiary
        }
    }
}

private struct ChildCountItem: Identifiable {
    let id: String
    let label: String
    let count: Int
    let color: Color
}

/// A value-only summary of the already scoped Task Center receipt rows.
/// Unknown or stale event progress never becomes a fabricated percentage.
struct TaskSummaryChildProjection {
    let rows: [TaskCenterReceiptRow]
    private let currentTaskID: String?

    init(currentTaskID: String?, receiptRows: [TaskCenterReceiptRow], viewerSessionID: String? = nil) {
        self.currentTaskID = currentTaskID
        guard let currentTaskID else {
            // Only a validated canonical locator proves historical ownership.
            // Absence of a current run is not evidence that its children vanished.
            rows = receiptRows.filter { row in
                guard let viewerSessionID, let navigation = row.childNavigation else { return false }
                return navigation.locator != nil && navigation.parentSessionID == viewerSessionID
            }
            return
        }
        rows = receiptRows.filter {
            $0.parentID == currentTaskID && $0.taskID != currentTaskID
        }
    }

    func allowsCurrentTaskNavigation(_ row: TaskCenterReceiptRow) -> Bool {
        guard let currentTaskID else { return false }
        return row.parentID == currentTaskID && row.taskID != currentTaskID
    }

    private var currentRows: [TaskCenterReceiptRow] { rows.filter { !$0.isStale } }
    var runningCount: Int { currentRows.filter { $0.lifecycleState == .running }.count }
    var approvalCount: Int { currentRows.filter { $0.lifecycleState == .approvalRequired }.count }
    var failedCount: Int { currentRows.filter { $0.lifecycleState == .failed }.count }
    var completedCount: Int { currentRows.filter { $0.lifecycleState == .completed }.count }
    var staleCount: Int { rows.count - currentRows.count }
    var otherCount: Int {
        currentRows.count - runningCount - approvalCount - failedCount - completedCount
    }

    var summaryTitle: String {
        var parts = [
            "子智能体 \(rows.count) 个",
            "运行 \(runningCount)",
            "待审批 \(approvalCount)",
            "失败 \(failedCount)",
            "完成 \(completedCount)"
        ]
        if otherCount > 0 { parts.append("其他状态 \(otherCount)") }
        if staleCount > 0 { parts.append("观测待核 \(staleCount)") }
        return parts.joined(separator: " · ")
    }

    /// 只用已证实的事实：已完成 = 1；有待办清单时按完成项占比；其余不给比例。
    static func progressFraction(for row: TaskCenterReceiptRow) -> Double? {
        guard !row.isStale else { return nil }
        if row.lifecycleState == .completed { return 1 }
        guard let todos = row.todoProgress?.todos, !todos.isEmpty else { return nil }
        return Double(todos.filter { $0.status == .completed }.count) / Double(todos.count)
    }

    func progressTitle(for row: TaskCenterReceiptRow) -> String {
        guard !row.isStale, let eventProgressTitle = row.eventProgressTitle else {
            return "进度未知"
        }
        return "进度：\(eventProgressTitle)"
    }
}
