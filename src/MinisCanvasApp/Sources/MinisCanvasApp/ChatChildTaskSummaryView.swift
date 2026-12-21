import SwiftUI
import MinisCore

/// Mounted observations only; every action retains the canonical receipt row.
@MainActor
struct ChatChildTaskSummaryView: View {
    var onOpen: ((TaskCenterChildSessionNavigation) -> Void)? = nil
    var onStop: ((TaskCenterReceiptRow) throws -> Void)? = nil
    let readProjection: () -> TaskSummaryChildProjection
    @FocusState private var focusedRowID: String?
    @State private var actionError: String?

    var body: some View {
        // 外层读一次投影：读取里的观察信号（toolLifecyclePresentationRevision）变化时重算；
        // 没有进行中/状态待更新的子任务时时钟暂停，空闲不再每 0.5 秒重算。
        // 没有子任务时不挂任何视图：底部区域按“有几张卡”排版，空的 TimelineView 也会占一份卡片间距。
        let current = readProjection()
        let needsClock = current.rows.contains { $0.cancelAvailable || $0.isStale }
        Group {
            if !current.rows.isEmpty {
                TimelineView(.animation(minimumInterval: 0.5, paused: !needsClock)) { _ in
                    let projection = needsClock ? readProjection() : current
                    if !projection.rows.isEmpty {
                        // 一张卡：标题 + 各行；行与行之间只用细分隔线，不再每行套一层底色。
                        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                            Text(projection.summaryTitle)
                                .dsText(.label, .primary)
                                .fontWeight(.semibold)
                                .accessibilityIdentifier("chat-child-summary-counts")
                            ForEach(Array(projection.rows.enumerated()), id: \.element.id) { index, row in
                                if index > 0 { DSDivider() }
                                taskRow(row, projection: projection)
                            }
                            if let actionError {
                                Text(actionError).dsText(.caption, .warning)
                            }
                        }
                        .padding(DS.Spacing.s12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .dsSurface(.s2)
                        // 与审批卡、输入卡片同一条 760 的列。
                        .chatDockColumn()
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("chat-child-summary")
                        .minisTransition(.card)
                    }
                }
            }
        }
        .minisAnimation(.settle, value: current.rows.map(\.stableID))
    }

    private func taskRow(_ row: TaskCenterReceiptRow, projection: TaskSummaryChildProjection) -> some View {
        rowContent(row, projection: projection)
            .accessibilityElement(children: .contain)
            .focusedValue(\.chatStopAction, projection.allowsCurrentTaskNavigation(row) ? focusedStopAction(for: row) : nil)
            .onKeyPress(.return) {
                projection.allowsCurrentTaskNavigation(row) ? handleOpenKey(row: row) : .ignored
            }
            .onKeyPress(.upArrow) { handleFocusKey(-1, rows: projection.rows) }
            .onKeyPress(.downArrow) { handleFocusKey(1, rows: projection.rows) }
            .onKeyPress(KeyEquivalent("."), phases: [.down, .repeat]) { key in
                projection.allowsCurrentTaskNavigation(row) ? handleStopKey(key, row: row) : .ignored
            }
    }

    private func rowContent(_ row: TaskCenterReceiptRow, projection: TaskSummaryChildProjection) -> some View {
        HStack(spacing: DS.Spacing.s8) {
            Button {
                if let navigation = row.childNavigation { onOpen?(navigation) }
            } label: {
                HStack(alignment: .top, spacing: DS.Spacing.s8) {
                    statusGlyph(row)
                        .frame(height: DS.IconSize.md)
                    VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                        Text(Self.rowTitle(row, projection: projection))
                            .dsFont(.label)
                        // 来源和耗时：时钟图标 + 耗时；“来源：当前会话”放进悬停提示。
                        HStack(spacing: DS.Spacing.s4) {
                            MinisIconView(.schedule, size: DS.IconSize.xs)
                                .foregroundPalette(.tertiary)
                                .accessibilityHidden(true)
                            Text(row.durationTitle())
                                .dsText(.caption, .secondary)
                                .monospacedDigit()
                        }
                        .help("来源：当前会话 · \(row.durationTitle())")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(row.childNavigation == nil || onOpen == nil || !projection.allowsCurrentTaskNavigation(row))
            .help(projection.allowsCurrentTaskNavigation(row)
                ? "查看子任务" : "历史子任务可在任务中心查看")
            .focused($focusedRowID, equals: row.stableID)
            .accessibilityLabel("查看子任务，\(Self.rowTitle(row, projection: projection))")
            .accessibilityIdentifier("chat-child-summary-\(row.stableID)")
            if projection.allowsCurrentTaskNavigation(row), row.cancelAvailable, let onStop {
                Button("停止") {
                    do { try onStop(row); actionError = nil }
                    catch { actionError = "任务状态已变化，请在任务中心重试。" }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("停止子任务 \(Self.title(row))")
                .accessibilityIdentifier("chat-child-stop-\(row.stableID)")
            }
        }
    }

    /// 子任务状态图标：进行中转圈、完成对勾、失败叉、等待审批/输入警示、取消停止。
    @ViewBuilder
    private func statusGlyph(_ row: TaskCenterReceiptRow) -> some View {
        DSColorReader { ds in
            switch row.lifecycleState {
            case .running, .queued, .retrying:
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                    .frame(width: DS.IconSize.md, height: DS.IconSize.md)
            case .completed:
                MinisIconView(.check, size: DS.IconSize.md).foregroundPalette(ds.status.success.icon)
            case .failed:
                MinisIconView(.close, size: DS.IconSize.md).foregroundPalette(ds.status.danger.icon)
            case .approvalRequired, .inputRequired:
                MinisIconView(.warning, size: DS.IconSize.md).foregroundPalette(ds.status.warning.icon)
            case .cancelled:
                MinisIconView(.stop, size: DS.IconSize.md).foregroundPalette(ds.fg.secondary)
            }
        }
        .accessibilityHidden(true)
    }

    private func focusedStopAction(for row: TaskCenterReceiptRow) -> (@MainActor @Sendable () -> Void)? {
        guard row.cancelAvailable, onStop != nil else { return nil }
        return {
            do { try onStop?(row); actionError = nil }
            catch { actionError = "任务状态已变化，请在任务中心重试。" }
        }
    }

    private func handleOpenKey(row: TaskCenterReceiptRow) -> KeyPress.Result {
        guard focusedRowID == row.stableID,
              let navigation = row.childNavigation,
              let onOpen else { return .ignored }
        onOpen(navigation)
        return .handled
    }

    private func handleFocusKey(_ delta: Int, rows: [TaskCenterReceiptRow]) -> KeyPress.Result {
        moveFocus(delta, rows: rows)
        return .handled
    }

    private func handleStopKey(_ key: KeyPress, row: TaskCenterReceiptRow) -> KeyPress.Result {
        guard key.modifiers == EventModifiers.command,
              focusedRowID == row.stableID,
              row.cancelAvailable,
              let onStop else { return .ignored }
        do { try onStop(row); actionError = nil }
        catch { actionError = "任务状态已变化，请在任务中心重试。" }
        return .handled
    }

    private func moveFocus(_ delta: Int, rows: [TaskCenterReceiptRow]) {
        guard !rows.isEmpty else { return }
        let index = rows.firstIndex { $0.stableID == focusedRowID } ?? 0
        focusedRowID = rows[min(max(index + delta, 0), rows.count - 1)].stableID
    }

    static func title(_ row: TaskCenterReceiptRow) -> String {
        TaskCenterRowLabelFormatter.title(row.userTitle, taskID: row.taskID)
    }

    static func rowTitle(_ row: TaskCenterReceiptRow,
                         projection: TaskSummaryChildProjection) -> String {
        let status = row.isStale ? "\(row.statusTitle) · 状态待更新" : row.statusTitle
        let activity = row.childToolActivityTitle.map { " · " + $0 } ?? ""
        return "\(title(row)) · \(status) · 最近：\(row.currentStepTitle) · \(row.resultSummaryTitle)" + activity
    }
}
