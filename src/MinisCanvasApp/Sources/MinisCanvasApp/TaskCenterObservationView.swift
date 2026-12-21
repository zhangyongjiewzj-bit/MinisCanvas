import Foundation
import SwiftUI
import MinisCore

/// Selection follows the Task Center's canonical presentation order. It never
/// creates or changes a task, and a stale selection starts from the current head.
enum TaskCenterNextTaskSelection {
    static func nextID(in rows: [TaskCenterReceiptRow], after selectedID: String?) -> String? {
        guard !rows.isEmpty else { return nil }
        guard let selectedID,
              let index = rows.firstIndex(where: { $0.stableID == selectedID }) else {
            return rows[0].stableID
        }
        return rows[(index + 1) % rows.count].stableID
    }
}

/// Compact labels use existing metadata; filtering continues to use source IDs.
enum TaskCenterRowLabelFormatter {
    static func title(_ userTitle: String?, taskID: String) -> String {
        guard let title = userTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, title != taskID, UUID(uuidString: title) == nil
        else { return "未命名任务" }
        return title
    }

    static func sourceLabels(ids: [String], knownTitles: [String: String]) -> [String: String] {
        let sortedIDs = Array(Set(ids)).sorted()
        let names = sortedIDs.map { id -> String? in
            guard let title = knownTitles[id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty, title != id, UUID(uuidString: title) == nil
            else { return nil }
            return title
        }
        return Dictionary(uniqueKeysWithValues: sortedIDs.enumerated().map { index, id in
            let fallback = "来源会话 \(index + 1)"
            guard let name = names[index] else { return (id, fallback) }
            return (id, names.filter { $0 == name }.count == 1 ? name : "\(name)（\(fallback)）")
        })
    }

    static func blockedAccessibilityLabel(title: String, state: TaskCenterReceiptState) -> String {
        "任务 " + title + "，" + state.title + "，需要处理"
    }

    static func observationAccessibilityLabel(title: String, state: TaskCenterObservationState) -> String {
        "任务 " + title + "，观测状态 " + state.title
    }

    static func controlAccessibilityLabel(title: String, action: TaskCenterControlAction) -> String {
        action.title + "任务 " + title
    }

    static func source(_ sourceID: String?, labels: [String: String]) -> String {
        guard let sourceID else { return "来源未知" }
        return labels[sourceID] ?? "来源会话不可用"
    }

    static func accessibilityLabel(
        title: String, source: String, status: String, step: String,
        progress: String, duration: String, result: String, recovery: String? = nil
    ) -> String {
        var parts = [
            "任务 \(title)", "状态 \(status)", "来源会话 \(source)",
            "当前步骤 \(step)", "进度 \(progress)", "耗时 \(duration)", "结果 \(result)"
        ]
        if let recovery { parts.append(recovery) }
        return parts.joined(separator: "，")
    }

    static func recoveryAccessibilitySummary(for row: TaskCenterReceiptRow?) -> String? {
        row?.recoveryState == .needsUserReview ? "恢复：需要人工复核" : nil
    }
}

/// Task-center surface backed by the canonical AgentTaskStore projection.
/// Observation remains read-only; controls enter only through the Bridge consumer.
struct TaskCenterObservationView: View {
    @State private var ledgerSignature: [UInt64] = []
    @State private var confirmsStopAllBackground = false
    let bridge: BridgeStore
    let initialChildNavigation: TaskCenterChildSessionNavigation?
    let initialTaskStableID: String?
    let isSidebar: Bool
    let onClose: (@MainActor @Sendable () -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.typographyTokens) private var typography
    @State private var showsResidualWorktrees = false
    @FocusState private var panelFocused: Bool
    @State private var controlError: TaskCenterControlConsumerError?
    @State private var selectedFilterStatus: TaskCenterFilterStatus?
    @State private var selectedSourceSessionID: String?
    @State private var showArchivedHistory = false
    @State private var showRecentHistory = false
    @State private var showSystemActivity = false
    @State private var showsInitialChildSession = false
    @State private var didProcessInitialChildNavigation = false
    @State private var selectedTaskStableID: String?

    init(
        bridge: BridgeStore,
        initialChildNavigation: TaskCenterChildSessionNavigation? = nil,
        initialTaskStableID: String? = nil,
        isSidebar: Bool = false,
        onClose: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.bridge = bridge
        self.initialChildNavigation = initialChildNavigation
        self.initialTaskStableID = initialTaskStableID
        self.isSidebar = isSidebar
        self.onClose = onClose
    }

    private func selectNotificationTask(_ stableID: String) {
        guard let row = bridge.taskCenterControlConsumer.receiptRows().first(where: { $0.stableID == stableID }) else {
            selectedTaskStableID = nil
            return
        }
        // Completed targets may be older than the default recent-history cap.
        // Use the existing status/source filter so the exact row is visible.
        selectedSourceSessionID = row.sourceSessionID
        selectedFilterStatus = row.lifecycleState == .completed ? .completed
            : row.lifecycleState == .failed ? .failed : nil
        showArchivedHistory = false
        showRecentHistory = true
        selectedTaskStableID = stableID
    }

    private var nextTaskCommand: PaletteCommand? {
        AppCommandMenuBuilder.command(
            id: "ui.taskcenter.next", registry: bridge.commandRegistry,
            display: bridge.paletteDisplay
        )
    }

    private func consumeNextTaskCommands(from previous: UInt64, to currentCount: UInt64) {
        guard currentCount > previous else { return }
        selectedFilterStatus = nil
        selectedSourceSessionID = nil
        showArchivedHistory = false
        let current = bridge.taskCenterControlConsumer.homeReceiptSections(
            TaskCenterReceiptFilter()
        ).current
        for _ in previous..<currentCount {
            selectedTaskStableID = TaskCenterNextTaskSelection.nextID(
                in: current, after: selectedTaskStableID
            )
        }
    }


    /// Focused field instrumentation seam for NSHosting/AppKit measurement.
    @MainActor
    internal func typographyInstrumentationView() -> AnyView {
        AnyView(self)
    }

    var body: some View {
        let dismissAction = dismiss
        let closePresentation: @MainActor @Sendable () -> Void = { [onClose, dismissAction] in
            if let onClose { onClose() } else { dismissAction() }
        }
        let residualWorktreesPresentation = $showsResidualWorktrees
        let canEnterPanel = initialChildNavigation == nil
        return NavigationStack {
            // 不再用计时器包住整个界面：只在账本数据变化时重算（见下面的 .task），
            // 随时间走的文案（后台命令用时）由 BackgroundCommandsSection 自带时钟。
            Group {
                let _ = ledgerSignature
                let observation = bridge.taskCenterObservation
                let goalProjection = bridge.taskCenterGoalProjection(now: .now)
                let consumer = bridge.taskCenterControlConsumer
                let allReceiptRows = bridge.taskCenterControlConsumer.receiptRowsReusingVersion(includeArchived: true)
                let filter = TaskCenterReceiptFilter(
                    status: selectedFilterStatus,
                    sourceSessionID: selectedSourceSessionID,
                    includeArchived: showArchivedHistory
                )
                let receiptRows = consumer.filteredReceiptRows(filter, now: .now)
                let homeSections = consumer.homeReceiptSections(filter, now: .now)
                let archivedReceiptRows = receiptRows.filter(\.isArchived)
                // “需处理”＝等待审批或等待输入的未归档任务；只是对已有回执行的计数。
                let attentionCount = allReceiptRows.filter {
                    !$0.isArchived && ($0.lifecycleState == .approvalRequired || $0.lifecycleState == .inputRequired)
                }.count
                let sourceSessionIDs = Array(
                    Set(allReceiptRows.compactMap(\.sourceSessionID))
                ).sorted()
                let knownSessionTitles = Dictionary(
                    bridge.chat.sessions.map { ($0.id.uuidString, $0.title) },
                    uniquingKeysWith: { first, _ in first }
                )
                let sourceLabels = TaskCenterRowLabelFormatter.sourceLabels(
                    ids: sourceSessionIDs,
                    knownTitles: knownSessionTitles
                )
                ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Spacing.s16) {
                        summary(consumer.userTaskObservation(), attentionCount: attentionCount)
                        let backgroundCount = consumer.backgroundChildCount()
                        if backgroundCount > 0 {
                            Button("停止全部后台子任务", role: .destructive) {
                                confirmsStopAllBackground = true
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("task-center-stop-all-background")
                            .confirmationDialog("停止全部后台子任务？", isPresented: $confirmsStopAllBackground,
                                                titleVisibility: .visible) {
                                Button("停止全部", role: .destructive) {
                                    Task { await consumer.stopAllBackgroundChildren() }
                                }
                                Button("取消", role: .cancel) {}
                            } message: {
                                Text("会中断所有仍在后台运行的子任务；已经完成的结果不受影响。")
                            }
                        }
                        BackgroundCommandsSection(registry: .shared, sessionTitles: knownSessionTitles)
                        if bridge.approvalCenter.pendingExecutionOrigin.isUnattended,
                           bridge.approvalCenter.pendingRequest != nil {
                            Label {
                                Text("无人值守任务已挂起，等待审批")
                            } icon: {
                                MinisIconView(.pause, size: DS.IconSize.xs)
                            }
                            .dsText(.label, .warning)
                            .accessibilityLabel("无人值守任务已挂起，等待审批")
                            .accessibilityIdentifier("task-center-unattended-approval")
                            Text("可在设置 › 常规 › 通知中开启审批通知。")
                                .dsText(.caption, .secondary)
                        }
                        let queuedApprovals = bridge.approvalCenter.approvalQueue.queuedRequests
                        if !queuedApprovals.isEmpty {
                            DisclosureGroup("排队待审批（\(queuedApprovals.count)）") {
                                Text("先处理当前审批；后续请求按顺序显示。")
                                    .dsText(.caption, .secondary)
                                ForEach(queuedApprovals, id: \.id) { request in
                                    VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                                        Text(request.toolName)
                                            .dsText(.label, .primary)
                                        Text(request.inputSummary)
                                            .dsText(.caption, .secondary)
                                            .textSelection(.enabled)
                                    }
                                    .padding(.vertical, DS.Spacing.s4)
                                }
                            }
                            .dsFont(.label)
                            .accessibilityIdentifier("task-center-queued-approvals")
                        }
                        if let controlError {
                            Text(controlError.userMessage)
                                .dsText(.caption, .danger)
                                .accessibilityIdentifier("task-center-control-error")
                        }
                        filterBar(sourceSessionIDs: sourceSessionIDs, sourceLabels: sourceLabels)
                        if selectedFilterStatus != nil || selectedSourceSessionID != nil || showArchivedHistory {
                            if receiptRows.contains(where: { !$0.isArchived }) { groupTitle("筛选结果") }
                            taskList(observation, goalProjection: goalProjection,
                                     receiptRows: receiptRows.filter { !$0.isArchived }, sourceLabels: sourceLabels)
                        } else {
                            if !homeSections.current.isEmpty { groupTitle("当前任务") }
                            taskList(observation, goalProjection: goalProjection,
                                     receiptRows: homeSections.current, sourceLabels: sourceLabels)
                            if !homeSections.recentHistory.isEmpty {
                                Button { [history = $showRecentHistory] in
                                    MinisMotion.animate(.appear) { history.wrappedValue.toggle() }
                                } label: {
                                    HStack(spacing: DS.Spacing.s4) {
                                        MinisIconView(showRecentHistory ? .caretDown : .caretRight, size: DS.IconSize.xs)
                                            .accessibilityHidden(true)
                                        Text("最近历史（\(homeSections.recentHistory.count) 条，最多 \(TaskCenterControlConsumer.defaultRecentHistoryLimit) 条）")
                                            .dsText(.micro, .secondary)
                                    }
                                    .frame(minHeight: DS.Row.compact, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityValue(showRecentHistory ? "已展开" : "已折叠")
                                .accessibilityIdentifier("tasks-history-toggle")
                                if showRecentHistory {
                                    taskList(observation, goalProjection: goalProjection,
                                             receiptRows: homeSections.recentHistory, sourceLabels: sourceLabels)
                                        .accessibilityIdentifier("tasks-history")
                                        .minisTransition(.fade)
                                }
                            }
                        }
                        if showArchivedHistory {
                            archivedTaskList(rows: archivedReceiptRows, sourceLabels: sourceLabels)
                        }
                        DisclosureGroup("高级与授权") {
                            VStack(alignment: .leading, spacing: DS.Spacing.s12) {
                                childConcurrencySummary(selection: bridge.childConcurrencySelection)
                                goalSummary(goalProjection)
                                if let externalSession = consumer.externalSessionRuntime {
                                    externalSessionSummary(externalSession)
                                }
                                ExternalSessionAuthorizationLedgerView()
                            }
                            .padding(.top, DS.Spacing.s8)
                        }
                        .dsFont(.label)
                        .accessibilityIdentifier("tasks-advanced-authorization")
                        Toggle("高级系统活动", isOn: $showSystemActivity)
                            .toggleStyle(.checkbox)
                            .dsFont(.caption)
                            .accessibilityIdentifier("tasks-diagnostics-toggle")
                        if showSystemActivity {
                            let counts = consumer.sessionActionDiagnosticObservation().counts
                            let activityText = "会话控制：\(counts.total) · 排队 \(counts.queued) · 运行中 \(counts.running) · 已完成 \(counts.succeeded) · 失败 \(counts.failed) · 已取消 \(counts.cancelled)"
                            Text(activityText)
                                .dsText(.caption, .secondary)
                                .accessibilityLabel(activityText)
                                .accessibilityIdentifier("tasks-session-activity")
                        }
                    }
                    .padding(DS.Spacing.s20)
                }
                .background { DSColorReader { ds in ds.surface.canvas } }
                .frame(minWidth: isSidebar ? 320 : 520, minHeight: 420)
                .accessibilityIdentifier("task-center-observation")
                .onAppear {
                    if let initialTaskStableID { selectNotificationTask(initialTaskStableID) }
                }
                .onChange(of: bridge.taskCenterOpenIntent?.id) { _, _ in
                    if let id = bridge.taskCenterOpenIntent?.initialTaskStableID { selectNotificationTask(id) }
                }
                .onChange(of: selectedTaskStableID) { _, selectedID in
                    guard let selectedID else { return }
                    scrollProxy.scrollTo(selectedID, anchor: .top)
                }
                .background {
                    Button("") { [weak bridge] in
                        bridge?.runCommand(id: "ui.taskcenter.next")
                    }
                    .shortcutKey(bridge.shortcutStore.binding(for: .nextTask))
                    .disabled(nextTaskCommand?.isEnabled != true)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
                }
                }
            }
            .task {
                // 每 0.5 秒只比一次廉价签名（账本版本 + 后台子任务数 + 10 秒时间段）；变了才改状态、触发重算。
                while !Task.isCancelled {
                    let current = bridge.taskCenterControlConsumer.observationSignature(now: .now)
                    if current != ledgerSignature {
                        // 账本变化引起的行增删/重排：一次显式事务，只让可见行动，不给列表挂隐式动画。
                        MinisMotion.animate(.settle) { ledgerSignature = current }
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            .navigationTitle("任务中心")
            .sheet(isPresented: $showsResidualWorktrees) {
                P03CleanupAppView(controller: bridge.p03CleanupAppController,
                                  approvalCenter: bridge.approvalCenter, shortcutStore: bridge.shortcutStore)
            }
            .onChange(of: showsResidualWorktrees) { _, shown in
                bridge.p03CleanupAppController.isPanelPresented = shown
            }
            .toolbar {
                ToolbarItem {
                    Button("残留子任务隔离工作树") { [residualWorktreesPresentation, weak bridge] in
                        // Set before the sheet exists so the outer approval sheet
                        // never competes with the panel for even one frame.
                        // Weak: AppKit keeps toolbar items alive after the window closes.
                        bridge?.p03CleanupAppController.isPanelPresented = true
                        residualWorktreesPresentation.wrappedValue = true
                    }
                        .accessibilityIdentifier("task-center.residual-worktrees")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { [closePresentation] in
                        closePresentation()
                    } label: {
                        MinisIconView(
                            .close,
                            size: DS.IconSize.md,
                            accessibilityLabel: "关闭任务中心"
                        )
                    }
                    .help("关闭任务中心")
                    .keyboardShortcut("w", modifiers: .command)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("关闭任务中心")
                    .accessibilityValue("返回当前窗口")
                    .accessibilityAction { [closePresentation] in closePresentation() }
                    .accessibilityIdentifier("task-center-close")
                }
            }
            .navigationDestination(isPresented: $showsInitialChildSession) {
                if let initialChildNavigation {
                    TaskCenterChildSessionView(
                        navigation: initialChildNavigation,
                        consumer: bridge.taskCenterControlConsumer
                    )
                }
            }
            .onAppear {
                guard !didProcessInitialChildNavigation else { return }
                didProcessInitialChildNavigation = true
                guard let initialChildNavigation,
                      bridge.taskCenterControlConsumer.childTranscript(
                          navigation: initialChildNavigation
                      ) != nil else { return }
                showsInitialChildSession = true
            }
        }
        .focusable()
        .focused($panelFocused)
        .background {
            if isSidebar {
                WindowAccessor(
                    purpose: .passiveWindowAccess,
                    canReceiveUnclaimedCancel: { [weak bridge, canEnterPanel] window in
                        guard canEnterPanel, let bridge else { return false }
                        return window.isKeyWindow && window.attachedSheet == nil
                            && !bridge.approvalCenter.isPromptPresented
                            && !bridge.isCommandPalettePresented
                            && !FloatingMenuHost.shared.isPresented
                    },
                    onUnclaimedCancel: closePresentation
                )
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
        }
        .onChange(of: bridge.taskCenterNextCommandCount) { previous, currentCount in
            consumeNextTaskCommands(from: previous, to: currentCount)
        }
        .onExitCommand { [closePresentation] in
            if let input = NSApp.keyWindow?.firstResponder as? ComposerPasteAwareTextView,
               input.cancelMarkedCompositionForEscape() { return }
            closePresentation()
        }
        .escapeShortcut(closeSheet: { [closePresentation] in
            if let input = NSApp.keyWindow?.firstResponder as? ComposerPasteAwareTextView,
               input.cancelMarkedCompositionForEscape() { return true }
            closePresentation()
            return true
        })
        .font(typography?.font(.body) ?? DSTypographyFallback.font(.body))
    }

    /// 分组标题：micro、次要色。
    private func groupTitle(_ title: String) -> some View {
        Text(title)
            .dsText(.micro, .secondary)
            .accessibilityAddTraits(.isHeader)
    }

    /// 指标块：图标 + 大数字 + 小标签（运行中、排队、需处理、已完成、失败），下面一条分布细条。
    /// 状态色只用在图标和分布条上；全部、已取消两个数进读屏值、条的悬停和“共 N”。
    private func summary(_ observation: TaskCenterObservationSnapshot, attentionCount: Int) -> some View {
        let counts = observation.counts
        let spoken = "全部 \(counts.total)，运行中 \(counts.running)，排队 \(counts.queued)，需处理 \(attentionCount)，已完成 \(counts.succeeded)，失败 \(counts.failed)，已取消 \(counts.cancelled)"
        return VStack(alignment: .leading, spacing: DS.Spacing.s12) {
            AdaptiveControlRowLayout(spacing: DS.Spacing.s16) {
                TaskCenterMetric(title: "运行中", value: counts.running, icon: .spinner, tone: .info)
                TaskCenterMetric(title: "排队", value: counts.queued, icon: .schedule, tone: .tertiary)
                TaskCenterMetric(title: "需处理", value: attentionCount, icon: .handOpen, tone: .warning)
                TaskCenterMetric(title: "已完成", value: counts.succeeded, icon: .success, tone: .success)
                TaskCenterMetric(title: "失败", value: counts.failed, icon: .warning, tone: .danger)
            }
            TaskCenterSummaryBar(counts: counts, detail: spoken)
        }
        .padding(DS.Spacing.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface(.s2)
        .accessibilityElement(children: .contain)
        .accessibilityValue(spoken)
        .accessibilityIdentifier("task-center-summary")
    }

    /// P3-CHILD-40 / D-CHILDB「并列展示selected/recommended/effective/actual/
    /// queued与原因」renderer half. The five quantities and their per-stage
    /// reasons come from the ONE value object sealed by lane 178
    /// (`ChildConcurrencySelection.sideBySideProjection` / `sideBySideSummary`);
    /// this row never re-derives a value and never fabricates a cause. While the
    /// reporter (BridgeStore, owned by another lane's serial queue) has not fed a
    /// `RuntimeReport`, the actual/queued stages render 未上报 — deliberately not
    /// the task-ledger tally, which stays visible in `summary(observation)`
    /// above and is a different quantity (see lane 178 receipt spec_block Q1).
    private func childConcurrencySummary(
        selection: ChildConcurrencySelection
    ) -> some View {
        let rows = selection.sideBySideProjection
        return Self.childConcurrencyRowLayout {
            Label {
                Text("子 Agent 并发")
            } icon: {
                MinisIconView(.branch, size: DS.IconSize.sm, accessibilityLabel: "子 Agent 并发")
            }
            ForEach(rows, id: \.stage) { row in
                Text(row.displayText)
                    .dsText(.caption, row.deviations.isEmpty ? .secondary : .warning)
                    .accessibilityIdentifier("task-center-child-concurrency-\(row.stage.rawValue)")
            }
            Text(Self.childConcurrencyCeilingText)
                .dsText(.caption, .secondary)
            Spacer(minLength: 0)
        }
        .dsText(.caption, .secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("task-center-child-concurrency")
        .accessibilityLabel(Self.childConcurrencyAccessibilityLabel(selection: selection))
    }

    /// The five-stage row shares the same allocated-width policy as the task
    /// controls, context tabs, terminal confirmation and browser toolbar.
    static var childConcurrencyRowLayout: AdaptiveControlRowLayout {
        AdaptiveControlRowLayout(spacing: DS.Spacing.s12)
    }

    /// The hard-ceiling chip kept from the pre-D-CHILDB row. Lane 178 receipt
    /// spec_block ambiguity_4 leaves whether it stays part of the row open to C0;
    /// this renderer keeps it byte-identical rather than deleting it on its own.
    static var childConcurrencyCeilingText: String {
        "硬上限 \(ChildConcurrencySelection.hardMaximum)"
    }

    /// The row's visible chip texts in canonical order: the five stage rows
    /// (each already composed as `标题 值（原因；原因）` by the value object)
    /// followed by the ceiling chip. Single source for visual and AX surfaces so
    /// neither can drift from the other.
    static func childConcurrencyRowTexts(selection: ChildConcurrencySelection) -> [String] {
        selection.sideBySideProjection.map(\.displayText) + [childConcurrencyCeilingText]
    }

    /// Full combined-AX label for the row: the same five stages plus the ceiling,
    /// taken verbatim from `sideBySideSummary` per lane 178's sealed delta.
    static func childConcurrencyAccessibilityLabel(selection: ChildConcurrencySelection) -> String {
        "子 Agent 并发，\(selection.sideBySideSummary)，\(childConcurrencyCeilingText)"
    }

    private func goalSummary(_ projection: GoalTaskCenterProjection) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            HStack(spacing: DS.Spacing.s8) {
                Label {
                    Text("任务授权")
                        .accessibilityIdentifier("typography.task.goal-headline")
                } icon: {
                    MinisIconView(.target, size: DS.IconSize.md, accessibilityLabel: "任务授权")
                }
                .dsText(.heading, .primary)
                Spacer()
                Text(bridge.taskCenterControlConsumer.isAvailable ? "生产控制已接入" : "只读投影")
                    .dsText(.caption, .secondary)
            }

            if projection.goals.isEmpty {
                Text(
                    bridge.taskCenterControlConsumer.isAvailable
                        ? "当前没有绑定任务授权的任务（这里不是会话目标）"
                        : "任务授权功能未接入，控制动作保持关闭"
                )
                    .dsText(.caption, .secondary)
            } else {
                ForEach(projection.goals, id: \.goalID) { goal in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.s8) {
                        Text(goal.scopeID)
                            .dsText(.mono, .primary)
                            .lineLimit(1)
                        Spacer()
                        Text("\(goal.budget) · \(leaseTitle(goal.leaseState))")
                            .dsText(.caption, .secondary)
                            .accessibilityLabel(leaseAccessibilityLabel(goal.leaseState))
                            .accessibilityIdentifier(
                                "task-center-lease-state-\(goal.goalID.uuidString)"
                            )
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("task-center-goal-\(goal.goalID.uuidString)")
                }
            }
        }
        .padding(DS.Spacing.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface(.s2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-center-goal-summary")
    }

    private func externalSessionSummary(
        _ projection: TaskCenterExternalSessionProjection
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            Label {
                Text("外部会话")
            } icon: {
                MinisIconView(.branch, size: DS.IconSize.md, accessibilityLabel: "外部会话")
            }
            .dsText(.heading, .primary)
            Text(projection.snapshot.userMessage)
                .dsText(.caption, projection.snapshot.state == .connected ? .secondary : .warning)
            if let backlink = projection.snapshot.lastOutputBacklink {
                Text("最近输出回链：\(backlink.threadID.rawValue) · 第 \(backlink.sequence) 条")
                    .dsText(.micro, .tertiary)
                    .lineLimit(1)
            }
            Text(
                projection.snapshot.recoveryActions.isEmpty
                    ? "恢复动作：无"
                    : "恢复动作：" + projection.snapshot.recoveryActions.map(\.title).joined(separator: "、")
            )
                .dsText(.micro, .secondary)
        }
        .padding(DS.Spacing.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface(.s2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(projection.accessibilityLabel)
        .accessibilityIdentifier("task-center-external-session-recovery")
    }

    private func filterBar(sourceSessionIDs: [String], sourceLabels: [String: String]) -> some View {
        AdaptiveControlRowLayout(spacing: DS.Spacing.s12) {
            Menu {
                Button("全部") { [selection = $selectedFilterStatus] in
                    MinisMotion.animate(.settle) { selection.wrappedValue = nil }
                }
                ForEach(TaskCenterFilterStatus.allCases, id: \.rawValue) { status in
                    Button(status.title) { [selection = $selectedFilterStatus, status] in
                        MinisMotion.animate(.settle) { selection.wrappedValue = status }
                    }
                }
            } label: {
                let icon = TaskCenterFilterIconProjection.status(selectedFilterStatus)
                Label {
                    Text("状态：\(selectedFilterStatus?.title ?? "全部")")
                } icon: {
                    MinisIconView(icon.icon, state: icon.state, size: DS.IconSize.xs)
                        .accessibilityHidden(true)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityIdentifier("task-center-filter-status")

            Menu {
                Button("全部来源") { [selection = $selectedSourceSessionID] in
                    MinisMotion.animate(.settle) { selection.wrappedValue = nil }
                }
                ForEach(sourceSessionIDs, id: \.self) { sourceSessionID in
                    Button(TaskCenterRowLabelFormatter.source(sourceSessionID, labels: sourceLabels)) { [selection = $selectedSourceSessionID, sourceSessionID] in
                        MinisMotion.animate(.settle) { selection.wrappedValue = sourceSessionID }
                    }
                }
            } label: {
                let icon = TaskCenterFilterIconProjection.sourceSession(selectedSourceSessionID)
                Label {
                    Text("来源：\(selectedSourceSessionID.map { TaskCenterRowLabelFormatter.source($0, labels: sourceLabels) } ?? "全部")")
                } icon: {
                    MinisIconView(icon.icon, state: icon.state, size: DS.IconSize.xs)
                        .accessibilityHidden(true)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityIdentifier("task-center-filter-source")

            Toggle("显示已归档", isOn: $showArchivedHistory)
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("task-center-filter-archived")

            Spacer(minLength: 0)
        }
        .dsText(.caption, .secondary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-center-filters")
    }

    @ViewBuilder
    private func archivedTaskList(rows: [TaskCenterReceiptRow], sourceLabels: [String: String]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                Text("已归档记录")
                    .dsText(.micro, .secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(rows) { row in
                    let title = TaskCenterRowLabelFormatter.title(bridge.taskCenterControlConsumer.humanDisplayTitle(for: row), taskID: row.taskID)
                    let source = TaskCenterRowLabelFormatter.source(row.sourceSessionID, labels: sourceLabels)
                    HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.s8) {
                        VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                            Text(title)
                                .dsText(.label, .primary)
                                .lineLimit(1)
                            Text("\(row.statusTitle) · 来源：\(source)")
                                .dsText(.caption, .secondary)
                            // Archive hides the task from current work; it does
                            // not require changing that state to inspect its
                            // still-authorized source or settled result.
                            AdaptiveControlRowLayout(spacing: DS.Spacing.s8) {
                                if let child = row.childNavigation {
                                    NavigationLink("打开子会话") {
                                        TaskCenterChildSessionView(
                                            navigation: child,
                                            consumer: bridge.taskCenterControlConsumer
                                        )
                                    }
                                    .accessibilityIdentifier("archived-child-link-\(row.stableID)")
                                }
                                if let source = bridge.taskCenterControlConsumer.sourceSessionNavigation(for: row) {
                                    NavigationLink("打开来源会话") {
                                        TaskCenterSourceSessionView(
                                            navigation: source,
                                            consumer: bridge.taskCenterControlConsumer
                                        )
                                    }
                                    .accessibilityIdentifier("archived-source-link-\(row.stableID)")
                                }
                                if let result = bridge.taskCenterControlConsumer.resultNavigation(for: row) {
                                    NavigationLink("查看运行结果") {
                                        TaskCenterResultDetailView(
                                            navigation: result,
                                            consumer: bridge.taskCenterControlConsumer
                                        )
                                    }
                                    .accessibilityIdentifier("archived-result-link-\(row.stableID)")
                                }
                                ForEach(bridge.taskCenterControlConsumer.fileArtifactNavigations(for: row)
                                    .filter { bridge.taskCenterControlConsumer.fileArtifactPresentationAuthorized(navigation: $0) }) { file in
                                    NavigationLink("查看文件 · \(file.displayName)") {
                                        TaskCenterFileArtifactView(
                                            navigation: file,
                                            consumer: bridge.taskCenterControlConsumer
                                        )
                                    }
                                    .accessibilityIdentifier("archived-file-link-\(file.id)")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer(minLength: DS.Spacing.s8)
                        Button { [weak bridge, errors = $controlError, taskID = row.taskID, parentID = row.parentID] in
                            guard let bridge else { errors.wrappedValue = .unavailable; return }
                            let request = TaskCenterArchiveRequest(
                                taskID: taskID,
                                parentID: parentID,
                                actorID: "task-center-ui",
                                idempotencyKey: "task-center-restore-ui:\(UUID().uuidString)",
                                action: .restore
                            )
                            do {
                                _ = try bridge.taskCenterControlConsumer.applyArchive(request)
                                errors.wrappedValue = nil
                            } catch let error as TaskCenterControlConsumerError {
                                errors.wrappedValue = error
                            } catch {
                                errors.wrappedValue = .archive(.archiveStateConflict)
                            }
                        } label: {
                            Label {
                                Text("恢复记录")
                            } icon: {
                                MinisIconView(.retry, size: DS.IconSize.sm)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("恢复已归档任务 \(title)")
                        .accessibilityIdentifier("task-center-archive-restore-\(row.taskID)")
                    }
                    .padding(.vertical, DS.Spacing.s8)
                    .frame(minHeight: DS.Row.comfortable)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(TaskCenterRowLabelFormatter.accessibilityLabel(
                        title: title, source: source, status: row.statusTitle,
                        step: row.currentStepTitle, progress: row.eventProgressTitle ?? "未记录",
                        duration: row.durationTitle(), result: row.resultSummaryTitle,
                        recovery: TaskCenterRowLabelFormatter.recoveryAccessibilitySummary(for: row)
                    ))
                    .accessibilityIdentifier("task-center-archived-row-\(row.stableID)")
                }
            }
            .padding(DS.Spacing.s12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurface(.s2)
            .accessibilityIdentifier("task-center-archived-list")
        }
    }

    @ViewBuilder
    private func taskList(
        _ observation: TaskCenterObservationSnapshot,
        goalProjection: GoalTaskCenterProjection,
        receiptRows: [TaskCenterReceiptRow],
        sourceLabels: [String: String]
    ) -> some View {
        let visibleFacts = receiptRows.compactMap { row in
            goalProjection.tasks.first { fact in
                row.taskID == fact.taskID && row.parentID == fact.parentID
            }
        }.enumerated().sorted { left, right in
            func priority(_ fact: GoalTaskCenterTaskFact) -> Int {
                if receiptRows.first(where: { $0.taskID == fact.taskID && $0.parentID == fact.parentID })?.lifecycleState == .approvalRequired { return 0 }
                return fact.status == .running ? 1 : fact.status == .queued ? 2 : 3
            }
            let lhs = priority(left.element), rhs = priority(right.element)
            return lhs == rhs ? left.offset < right.offset : lhs < rhs
        }.map(\.element)
        // 耗时细条相对本组最长的已知耗时。
        let maxDurationSeconds = receiptRows.compactMap(\.observedDurationSeconds).max()
        if receiptRows.isEmpty || visibleFacts.isEmpty {
            ContentUnavailableView {
                Label {
                    Text("暂无任务")
                } icon: {
                    MinisIconView(.task, size: DS.IconSize.xl, accessibilityLabel: "任务")
                }
            } description: {
                Text("任务运行后会显示在这里")
            }
            .frame(maxWidth: .infinity, minHeight: 220)
            .accessibilityIdentifier("task-center-empty")
        } else {
            LazyVStack(alignment: .leading, spacing: DS.Spacing.s4) {
                ForEach(visibleFacts, id: \.taskCenterStableID) { fact in
                    TaskCenterRow(
                        fact: fact,
                        receipt: receiptRows.first {
                            $0.taskID == fact.taskID && $0.parentID == fact.parentID
                        },
                        sourceDisplayTitle: TaskCenterRowLabelFormatter.source(
                            receiptRows.first { $0.taskID == fact.taskID && $0.parentID == fact.parentID }?.sourceSessionID,
                            labels: sourceLabels
                        ),
                        maxDurationSeconds: maxDurationSeconds,
                        childTranscriptConsumer: bridge.taskCenterControlConsumer,
                        approvalCenter: bridge.approvalCenter,
                        controlsEnabled: bridge.taskCenterControlConsumer.isAvailable
                            && fact.isGoalBound,
                        isSelected: selectedTaskStableID == fact.taskCenterStableID,
                        onSelect: { [selection = $selectedTaskStableID, stableID = fact.taskCenterStableID] in
                            selection.wrappedValue = stableID
                        },
                        onArchive: { [weak bridge, errors = $controlError, taskID = fact.taskID, parentID = fact.parentID] in
                            guard let bridge else { errors.wrappedValue = .unavailable; return }
                            let request = TaskCenterArchiveRequest(
                                taskID: taskID,
                                parentID: parentID,
                                actorID: "task-center-ui",
                                idempotencyKey: "task-center-archive-ui:\(UUID().uuidString)",
                                action: .archive
                            )
                            do {
                                _ = try bridge.taskCenterControlConsumer.applyArchive(request)
                                errors.wrappedValue = nil
                            } catch let error as TaskCenterControlConsumerError {
                                errors.wrappedValue = error
                            } catch {
                                errors.wrappedValue = .archive(.archiveStateConflict)
                            }
                        }
                    ) { [weak bridge, errors = $controlError, fact] action in
                        guard let bridge else { errors.wrappedValue = .unavailable; return }
                        let request = TaskCenterControlRequest(
                            taskID: fact.taskID,
                            parentID: fact.parentID,
                            revision: fact.revision,
                            scopeID: fact.scopeID ?? "",
                            actorID: "task-center-ui",
                            idempotencyKey: "task-center-ui:\(UUID().uuidString)",
                            action: action,
                            runID: bridge.taskCenterControlRunID(
                                taskID: fact.taskID,
                                parentID: fact.parentID
                            )
                        )
                        if action == .retry {
                            Task { @MainActor [bridge, errors] in
                                do {
                                    _ = try await bridge.executeTaskCenterRetryFromUserEvent(request)
                                    errors.wrappedValue = nil
                                } catch let error as TaskCenterControlConsumerError {
                                    errors.wrappedValue = error
                                } catch {
                                    errors.wrappedValue = .unavailable
                                }
                            }
                        } else {
                            do {
                                _ = try bridge.executeTaskCenterControl(request)
                                errors.wrappedValue = nil
                            } catch let error as TaskCenterControlConsumerError {
                                errors.wrappedValue = error
                            } catch {
                                errors.wrappedValue = .unavailable
                            }
                        }
                    }
                    .id(fact.taskCenterStableID)
                    .minisTransition(.card)
                }
            }
            .accessibilityIdentifier("task-center-list")
        }
    }

    private func leaseTitle(_ state: GoalTaskCenterLeaseState) -> String {
        switch state {
        case .active: return "授权有效"
        case .expired: return "授权过期"
        case .revoked: return "授权撤销"
        case .invalid: return "授权无效"
        }
    }

    private func leaseAccessibilityLabel(_ state: GoalTaskCenterLeaseState) -> String {
        "任务" + leaseTitle(state)
    }
}

private extension GoalTaskCenterLeaseState {
    var accessibilityLabel: String {
        switch self {
        case .active: return "任务授权有效"
        case .expired: return "任务授权过期"
        case .revoked: return "任务授权撤销"
        case .invalid: return "任务授权无效"
        }
    }
}

private extension TaskCenterReceiptRow {
    /// 与 `durationTitle()` 同一取数口径的秒数：只用已结算的子任务区间，或已取消尝试的区间。
    var observedDurationSeconds: TimeInterval? {
        let seconds: TimeInterval
        if let envelope = childResultEnvelope,
           let startedAt = envelope.startedAt, let finishedAt = envelope.finishedAt {
            seconds = finishedAt.timeIntervalSince(startedAt)
        } else if childResultEnvelope == nil, lifecycleState == .cancelled,
                  let cancelledAttemptDuration {
            seconds = cancelledAttemptDuration
        } else { return nil }
        guard seconds.isFinite, seconds >= 0 else { return nil }
        return seconds
    }
}

/// 指标块：图标 + 大数字 + 小标签。状态色只给图标；数字为 0 时整体弱化。
private struct TaskCenterMetric: View {
    let title: String
    let value: Int
    let icon: MinisIcon
    let tone: DSTone

    var body: some View {
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s8) {
                MinisIconView(icon, size: DS.IconSize.lg)
                    .foregroundPalette(value > 0 ? ds.color(for: tone) : ds.fg.disabled)
                VStack(alignment: .leading, spacing: 0) {
                    Text(value, format: .number)
                        .dsText(.title, value > 0 ? .primary : .tertiary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .minisAnimation(.quick, value: value)
                    Text(title)
                        .dsText(.micro, .secondary)
                }
            }
        }
        .frame(minWidth: 72, alignment: .leading)
        .help("\(title) \(value)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value)")
    }
}

/// 全部任务的状态分布细条（宽度按数量占比，状态色只表示状态）。读屏值和悬停给出完整数字。
private struct TaskCenterSummaryBar: View {
    let counts: TaskCenterProjection.Counts
    let detail: String

    var body: some View {
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s8) {
                GeometryReader { geometry in
                    let segments: [(Int, Color)] = [
                        (counts.running, ds.status.info.icon),
                        (counts.queued, ds.fg.tertiary),
                        (counts.succeeded, ds.status.success.icon),
                        (counts.failed, ds.status.danger.icon),
                        (counts.cancelled, ds.fg.disabled)
                    ]
                    let total = max(1, segments.reduce(0) { $0 + $1.0 })
                    HStack(spacing: 0) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                            if segment.0 > 0 {
                                Rectangle()
                                    .fill(segment.1)
                                    .frame(width: geometry.size.width * CGFloat(segment.0) / CGFloat(total))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(width: geometry.size.width, height: 4, alignment: .leading)
                    .background(ds.fill.subtle)
                    .clipShape(Capsule())
                    .minisAnimation(.settle, value: counts)
                }
                .frame(height: 4)
                Text("共 \(counts.total)")
                    .dsText(.micro, .tertiary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .minisAnimation(.quick, value: counts.total)
            }
        }
        .help(detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("任务状态分布")
        .accessibilityValue(detail)
    }
}

/// 需要处理的状态：只画一个警示色图标，文字在状态胶囊里；悬停和读屏给出完整状态与任务名。
private struct TaskCenterBlockedStateRow: View {
    let lifecycleState: TaskCenterReceiptState
    let taskID: String
    let displayTitle: String

    var body: some View {
        DSColorReader { ds in
            MinisIconView(lifecycleState == .approvalRequired ? .handOpen : .help, size: DS.IconSize.xs)
                .foregroundPalette(ds.status.warning.icon)
        }
            .help(lifecycleState.title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                TaskCenterRowLabelFormatter.blockedAccessibilityLabel(title: displayTitle, state: lifecycleState)
            )
            .accessibilityIdentifier(
                "task-center-blocked-state-" + lifecycleState.rawValue + "-" + taskID
            )
    }

}

/// 观测状态：正常时只是一个弱化的小图标（悬停看文字）；观测过期才用警示色带文字。
private struct TaskCenterObservationStateRow: View {
    let observationState: TaskCenterObservationState
    let isStale: Bool
    let taskID: String
    let displayTitle: String

    var body: some View {
        Group {
            if isStale {
                Label(title, systemImage: systemImage)
                    .dsText(.micro, .warning)
            } else {
                DSColorReader { ds in
                    MinisIconView(.target, size: DS.IconSize.xs)
                        .foregroundPalette(ds.fg.tertiary)
                }
            }
        }
            .help(title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var title: String {
        "观测：" + observationState.title
    }

    private var systemImage: String {
        isStale ? "clock.badge.exclamationmark" : "scope"
    }

    private var accessibilityLabel: String {
        TaskCenterRowLabelFormatter.observationAccessibilityLabel(title: displayTitle, state: observationState)
    }

    private var accessibilityIdentifier: String {
        "task-center-observation-" + observationState.rawValue + "-" + taskID
    }
}

/// Presentation only: recovery is not a terminal task status. The receipt
/// already carries the canonical title and action availability from the store.
enum TaskCenterRecoveryRowText {
    static func visibleTitle(for row: TaskCenterReceiptRow) -> String? {
        guard row.recoveryState == .needsUserReview else { return nil }
        if row.needsChildTerminalReview {
            return "恢复：子任务 \(row.taskID) · 父任务 \(row.parentID) · 运行 \(row.runID ?? "未记录") 的真实终态未记录，需人工复核"
        }
        return "恢复：" + row.recoveryState.title
    }
}

/// Filter labels consume the same catalog semantics as status filtering and
/// source-session navigation. A selected filter uses the existing orange active
/// state; it never changes the filter value or the menu's action.
struct TaskCenterFilterIconProjection {
    let icon: MinisIcon
    let state: MinisIconState

    static func status(_ selection: TaskCenterFilterStatus?) -> Self {
        Self(icon: .filter, state: selection == nil ? .normal : .active)
    }

    static func sourceSession(_ selection: String?) -> Self {
        Self(icon: .messages, state: selection == nil ? .normal : .active)
    }
}

/// Uses the existing receipt/fact precedence; only glyphs with an exact
/// catalog meaning use Keyline. Other lifecycle symbols keep their SF shape.
struct TaskCenterRowIconProjection {
    let systemName: String
    let semantic: (icon: MinisIcon, state: MinisIconState)?

    static func make(
        isStale: Bool,
        lifecycleState: TaskCenterReceiptState?,
        taskStatus: AgentTaskStatus
    ) -> Self {
        let name: String
        if isStale {
            name = "clock.badge.exclamationmark"
        } else {
            switch lifecycleState {
            case .some(.retrying): name = "arrow.clockwise.circle"
            case .some(.completed): name = "checkmark.circle"
            case .some(.failed): name = "exclamationmark.triangle"
            case .some(.cancelled): name = "xmark.circle"
            case .some(.running): name = "arrow.triangle.2.circlepath"
            case .some(.approvalRequired): name = "hand.raised.circle"
            case .some(.inputRequired): name = "questionmark.circle"
            case .some(.queued), .none:
                switch taskStatus {
                case .queued: name = "clock"
                case .running: name = "arrow.triangle.2.circlepath"
                case .succeeded: name = "checkmark.circle"
                case .failed: name = "exclamationmark.triangle"
                case .cancelled: name = "xmark.circle"
                }
            }
        }

        let semantic: (icon: MinisIcon, state: MinisIconState)?
        switch name {
        case "checkmark.circle": semantic = (.success, .success)
        case "exclamationmark.triangle": semantic = (.warning, .danger)
        case "xmark.circle": semantic = (.cancel, .disabled)
        case "questionmark.circle": semantic = (.help, .active)
        case "hand.raised.circle": semantic = (.handOpen, .active)
        case "arrow.clockwise.circle": semantic = (.retry, .active)
        case "arrow.triangle.2.circlepath": semantic = (.spinner, .active)
        case "clock": semantic = (.schedule, .normal)
        default: semantic = nil
        }
        return Self(systemName: name, semantic: semantic)
    }
}

private enum TaskCenterStatusDotKind: Equatable {
    case running, queued, completed, failed, cancelled, attention
}

/// 8pt 状态点。运行中带一圈向外扩散的光晕（1.2 秒一周期，随“减少动态效果”静止成固定光环）。
private struct TaskCenterStatusDot: View {
    let kind: TaskCenterStatusDotKind
    @State private var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isRunning: Bool { kind == .running }
    private var animates: Bool { isRunning && !reduceMotion }

    var body: some View {
        DSColorReader { ds in
            let color = dotColor(ds)
            ZStack {
                if isRunning {
                    Circle()
                        .fill(color.opacity(0.35))
                        .frame(width: 8, height: 8)
                        .scaleEffect(animates ? (pulsing ? 2.2 : 1) : 1.6)
                        .opacity(animates ? (pulsing ? 0 : 1) : 1)
                }
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
            }
        }
        .frame(width: DS.IconSize.md, height: DS.IconSize.md)
        .animation(animates ? .easeOut(duration: 1.2).repeatForever(autoreverses: false) : nil, value: pulsing)
        .onAppear { pulsing = animates }
        .onChange(of: animates) { _, now in pulsing = now }
    }

    private func dotColor(_ ds: DSColors) -> Color {
        switch kind {
        case .running: ds.status.info.icon
        case .queued: ds.fg.tertiary
        case .completed: ds.status.success.icon
        case .failed: ds.status.danger.icon
        case .cancelled: ds.fg.disabled
        case .attention: ds.status.warning.icon
        }
    }
}

private enum TaskCenterPillTone {
    case info, neutral, success, danger, warning, muted

    var textTone: DSTone {
        switch self {
        case .info: .info
        case .neutral: .secondary
        case .success: .success
        case .danger: .danger
        case .warning: .warning
        case .muted: .tertiary
        }
    }

    func iconColor(_ ds: DSColors) -> Color {
        switch self {
        case .info: ds.status.info.icon
        case .neutral: ds.fg.secondary
        case .success: ds.status.success.icon
        case .danger: ds.status.danger.icon
        case .warning: ds.status.warning.icon
        case .muted: ds.fg.disabled
        }
    }

    func background(_ ds: DSColors) -> Color {
        switch self {
        case .info: ds.status.info.subtle
        case .success: ds.status.success.subtle
        case .danger: ds.status.danger.subtle
        case .warning: ds.status.warning.subtle
        case .neutral, .muted: ds.fill.subtle
        }
    }
}

/// 状态胶囊：图标 + 短词。状态色只用在状态上；读屏文字由调用方给出。
private struct TaskCenterStatusPill: View {
    let title: String
    let icon: MinisIcon
    let tone: TaskCenterPillTone
    let spoken: String

    var body: some View {
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s4) {
                MinisIconView(icon, size: DS.IconSize.xs)
                    .foregroundPalette(tone.iconColor(ds))
                Text(title)
                    .dsText(.micro, tone.textTone)
                    .lineLimit(1)
            }
            .padding(.horizontal, DS.Spacing.s8)
            .frame(height: DS.IconSize.lg)
            .background(Capsule().fill(tone.background(ds)))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// 耗时细条：长度是相对本组最长任务的比例，单色（强调色）。
private struct TaskCenterDurationBar: View {
    let seconds: TimeInterval
    let maxSeconds: TimeInterval
    let title: String
    private let trackWidth: CGFloat = 56

    var body: some View {
        let fraction = maxSeconds > 0 ? min(1, max(0, seconds / maxSeconds)) : 0
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s4) {
                MinisIconView(.schedule, size: DS.IconSize.xs)
                    .foregroundPalette(ds.fg.tertiary)
                ZStack(alignment: .leading) {
                    Capsule().fill(ds.fill.subtle)
                    Capsule()
                        .fill(ds.accent.base)
                        .frame(width: fraction > 0 ? max(3, trackWidth * fraction) : 0)
                        .minisAnimation(.settle, value: fraction)
                }
                .frame(width: trackWidth, height: 4)
                Text(title)
                    .dsText(.micro, .secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .help("耗时 \(title)，相对本组最长任务 \(Int((fraction * 100).rounded()))%")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("耗时")
        .accessibilityValue("\(title)，相对本组最长任务 \(Int((fraction * 100).rounded()))%")
    }
}

/// 进度环：任务自带的待办进度（已完成/总数）。没有进度信息的任务不显示。
private struct TaskCenterProgressRing: View {
    let done: Int
    let total: Int
    let detail: String

    var body: some View {
        let fraction = total > 0 ? Double(done) / Double(total) : 0
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s4) {
                ZStack {
                    Circle().stroke(ds.fill.hover, lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(ds.accent.base, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .minisAnimation(.settle, value: fraction)
                }
                .frame(width: DS.IconSize.sm, height: DS.IconSize.sm)
                Text("\(done)/\(total)")
                    .dsText(.micro, .secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .minisAnimation(.quick, value: done)
            }
        }
        .help(detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("进度")
        .accessibilityValue(detail)
    }
}

/// 一个图标加一小段简称；全文放进悬停提示。
private struct TaskCenterMetaChip: View {
    let icon: MinisIcon
    let text: String
    let help: String

    var body: some View {
        DSColorReader { ds in
            HStack(spacing: DS.Spacing.s4) {
                MinisIconView(icon, size: DS.IconSize.xs)
                    .foregroundPalette(ds.fg.tertiary)
                Text(text)
                    .dsText(.micro, .secondary)
                    .lineLimit(1)
            }
        }
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

private enum TaskCenterStageGlyph {
    static func make(_ state: TaskCenterReceiptState) -> (icon: MinisIcon, tone: TaskCenterPillTone) {
        switch state {
        case .queued: return (icon: .schedule, tone: .neutral)
        case .running: return (icon: .spinner, tone: .info)
        case .approvalRequired: return (icon: .handOpen, tone: .warning)
        case .inputRequired: return (icon: .help, tone: .warning)
        case .failed: return (icon: .warning, tone: .danger)
        case .cancelled: return (icon: .cancel, tone: .muted)
        case .retrying: return (icon: .retry, tone: .warning)
        case .completed: return (icon: .success, tone: .success)
        }
    }
}

private struct TaskCenterTimelineStep: Identifiable {
    let id: String
    let title: String
    let state: TaskCenterReceiptState
    let help: String
}

/// 详情时间线：竖线 + 圆点 + 图标。编号放进悬停，完整文字在读屏标签里。
private struct TaskCenterTimeline: View {
    let steps: [TaskCenterTimelineStep]

    var body: some View {
        DSColorReader { ds in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    let glyph = TaskCenterStageGlyph.make(step.state)
                    HStack(spacing: DS.Spacing.s8) {
                        ZStack(alignment: .top) {
                            if index < steps.count - 1 {
                                Rectangle()
                                    .fill(ds.border)
                                    .frame(width: 1, height: DS.Row.compact)
                                    .offset(y: DS.Row.compact / 2)
                            }
                            ZStack {
                                Circle().fill(ds.surface.card)
                                Circle().stroke(ds.border, lineWidth: 1)
                                MinisIconView(glyph.icon, size: DS.IconSize.xs)
                                    .foregroundPalette(glyph.tone.iconColor(ds))
                            }
                            .frame(width: DS.IconSize.lg, height: DS.IconSize.lg)
                            .frame(height: DS.Row.compact)
                        }
                        .frame(width: DS.IconSize.lg, height: DS.Row.compact)
                        Text(step.title)
                            .dsText(.label, .primary)
                        Text(step.state.title)
                            .dsText(.caption, glyph.tone.textTone)
                        Spacer(minLength: 0)
                    }
                    .frame(height: DS.Row.compact)
                    .help(step.help)
                }
            }
        }
    }
}

private struct TaskCenterRow: View {
    let fact: GoalTaskCenterTaskFact
    let receipt: TaskCenterReceiptRow?
    let sourceDisplayTitle: String
    /// 本组任务里已知耗时的最大值（秒），耗时细条按它算比例。
    let maxDurationSeconds: TimeInterval?
    let childTranscriptConsumer: TaskCenterControlConsumer
    let approvalCenter: ApprovalPromptCenter
    let controlsEnabled: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onArchive: (() -> Void)?
    let onControl: (TaskCenterControlAction) -> Void
    @Environment(BridgeStore.self) private var bridge: BridgeStore?
    @State private var showsInternalDetails = false

    private var liveReviewReason: String? {
        guard let bridge, bridge.approvalCenter === approvalCenter,
              let request = approvalCenter.pendingRequest,
              let sessionID = request.sessionID.flatMap(UUID.init(uuidString:)),
              receipt.flatMap({ childTranscriptConsumer.approvalNavigation(for: $0, pendingRequest: request) }) != nil
        else { return nil }
        return bridge.chat.sessionRuntimeReviewReason(for: sessionID, approvalCenter: approvalCenter)
    }

    var body: some View {
        HStack(alignment: .top, spacing: DS.Spacing.s8) {
            Group {
                if let kind = dotKind {
                    TaskCenterStatusDot(kind: kind)
                } else {
                    // 观测过期：保留原有 SF 警示符号，不另造图标。
                    Image(systemName: statusIcon)
                        .dsText(.caption, .warning)
                }
            }
            .frame(width: DS.IconSize.md, height: DS.Row.compact)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                HStack(spacing: DS.Spacing.s8) {
                    Text(humanDisplayTitle)
                        .dsText(.label, .primary)
                        .lineLimit(1)
                        .help(rowHelp)
                        .accessibilityIdentifier("task-center-row-title-\(fact.taskCenterStableID)")
                    TaskCenterStatusPill(
                        title: statusTitle,
                        icon: pillIcon,
                        tone: pillTone,
                        spoken: "状态 \(statusTitle)"
                    )
                    .accessibilityIdentifier("task-center-status-pill-\(fact.taskCenterStableID)")
                    Spacer(minLength: DS.Spacing.s4)
                    Button(isSelected ? "当前任务" : "设为当前") { [onSelect] in
                        onSelect()
                    }
                    .buttonStyle(.borderless)
                    .dsFont(.micro)
                    .disabled(isSelected)
                    .accessibilityIdentifier("task-center-select-\(fact.taskCenterStableID)")
                }
                .frame(minHeight: DS.Row.compact, alignment: .leading)

                // 指标行：耗时细条、进度环、最近步骤、来源、模型、观测与待处理标记。
                // 状态词、来源全称、最近步骤全文都在悬停提示和读屏标签里。
                AdaptiveControlRowLayout(spacing: DS.Spacing.s12) {
                    if let seconds = durationSeconds, let maxSeconds = maxDurationSeconds {
                        TaskCenterDurationBar(
                            seconds: seconds,
                            maxSeconds: maxSeconds,
                            title: receipt?.durationTitle() ?? "未记录"
                        )
                    }
                    if let progress = todoCounts {
                        TaskCenterProgressRing(done: progress.done, total: progress.total, detail: progress.detail)
                    }
                    if let step = receipt?.currentStepTitle, step != statusTitle {
                        TaskCenterMetaChip(icon: .activity, text: step, help: "最近：\(step)")
                    }
                    TaskCenterMetaChip(
                        icon: .messages,
                        text: sourceDisplayTitle,
                        help: "来源：\(sourceDisplayTitle)"
                    )
                    .accessibilityIdentifier("task-center-source-\(receipt?.stableID ?? fact.taskCenterStableID)")
                    if let providerID = fact.providerID {
                        TaskCenterMetaChip(
                            icon: .cpu,
                            text: fact.modelID ?? providerID,
                            help: [providerID, fact.modelID].compactMap { $0 }.joined(separator: " · ")
                        )
                    }
                    if let lifecycleState = receipt?.lifecycleState,
                       lifecycleState == .approvalRequired || lifecycleState == .inputRequired {
                        TaskCenterBlockedStateRow(
                            lifecycleState: lifecycleState,
                            taskID: fact.taskID,
                            displayTitle: humanDisplayTitle
                        )
                    }
                    if let receipt {
                        TaskCenterObservationStateRow(
                            observationState: receipt.observationState,
                            isStale: receipt.isStale,
                            taskID: fact.taskID,
                            displayTitle: humanDisplayTitle
                        )
                    }
                }

                if let receipt,
                   let recoveryTitle = TaskCenterRecoveryRowText.visibleTitle(for: receipt) {
                    HStack(spacing: DS.Spacing.s4) {
                        MinisIconView(.warning, size: 12)
                            .accessibilityHidden(true)
                        Text(recoveryTitle)
                    }
                        .dsText(.micro, .warning)
                        .help(recoveryTitle)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(recoveryTitle)
                        .accessibilityIdentifier("recovery-state-\(receipt.stableID)")
                }

                AdaptiveControlRowLayout(spacing: DS.Spacing.s8) {
                if let childNavigation = receipt?.childNavigation {
                    NavigationLink {
                        TaskCenterChildSessionView(
                            navigation: childNavigation,
                            consumer: childTranscriptConsumer
                        )
                    } label: {
                        Label("打开子会话", systemImage: "arrow.turn.down.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("打开子会话并保留父会话返回位置")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("打开子会话并保留父任务位置")
                    .accessibilityValue("打开并保留父任务位置")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier(
                        "task-center-child-session-\(childNavigation.childSessionID)"
                    )
                }

                if let receipt,
                   let approvalNavigation = childTranscriptConsumer.approvalNavigation(
                       for: receipt,
                       pendingRequest: approvalCenter.pendingRequest
                   ) {
                    NavigationLink {
                        TaskCenterApprovalDetailView(
                            navigation: approvalNavigation,
                            consumer: childTranscriptConsumer,
                            approvalCenter: approvalCenter
                        )
                    } label: {
                        HStack(spacing: DS.Spacing.s4) {
                            Label("查看待审批", systemImage: "hand.raised")
                            if liveReviewReason != nil { Text("需复核") }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(liveReviewReason ?? "只读查看当前待审批请求，返回任务中心")
                    .accessibilityLabel(liveReviewReason.map { "需复核：" + $0 } ?? "查看待审批请求，返回任务中心")
                    .accessibilityIdentifier("approval-detail-link-\(fact.taskCenterStableID)")

                    if approvalCenter.canResumeTaskCenterPresentation(approvalNavigation) {
                        Button("继续审批") {
                            // Revalidate the original canonical mapping; this
                            // row only requests navigation, never a decision.
                            guard childTranscriptConsumer.pendingApproval(
                                navigation: approvalNavigation,
                                pendingRequest: approvalCenter.pendingRequest
                            ) != nil else { return }
                            approvalCenter.requestTaskCenterResume(
                                approvalNavigation, consumer: childTranscriptConsumer
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("返回同一审批请求；不会批准或拒绝")
                        .accessibilityIdentifier("approval-resume-link-\(fact.taskCenterStableID)")
                    }
                }

                if let receipt,
                   let sourceNavigation = childTranscriptConsumer.sourceSessionNavigation(
                       for: receipt
                   ) {
                    NavigationLink {
                        TaskCenterSourceSessionView(
                            navigation: sourceNavigation,
                            consumer: childTranscriptConsumer
                        )
                    } label: {
                        Label {
                            Text("打开来源会话")
                        } icon: {
                            MinisIconView(.messages, size: DS.IconSize.sm)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("只读查看来源会话，返回任务中心")
                    .accessibilityLabel("打开来源会话，返回任务中心")
                    .accessibilityValue("打开并保留原任务位置")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("source-session-link-\(fact.taskCenterStableID)")
                }

                if let receipt,
                   let resultNavigation = childTranscriptConsumer.resultNavigation(
                       for: receipt
                   ) {
                    NavigationLink {
                        TaskCenterResultDetailView(
                            navigation: resultNavigation,
                            consumer: childTranscriptConsumer
                        )
                    } label: {
                        Label {
                            Text("查看运行结果")
                        } icon: {
                            MinisIconView(.documentSearch, size: DS.IconSize.sm)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("只读查看本次运行的结果，返回任务中心")
                    .accessibilityLabel("查看运行结果，返回任务中心")
                    .accessibilityValue("打开并保留原任务位置")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("result-detail-link-\(fact.taskCenterStableID)")
                }

                if let receipt {
                    ForEach(childTranscriptConsumer.fileArtifactNavigations(for: receipt).filter { childTranscriptConsumer.fileArtifactPresentationAuthorized(navigation: $0) }) { file in
                        NavigationLink {
                            TaskCenterFileArtifactView(navigation: file, consumer: childTranscriptConsumer)
                        } label: {
                            Text("查看文件 · \(file.displayName)")
                        }
                        .accessibilityLabel("查看此任务生成的文件")
                        .accessibilityIdentifier("task-file-link-\(file.id)")
                    }
                }

                }

                if let failureReason = receipt?.failureReasonDisplayTitle {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.s4) {
                        DSColorReader { ds in
                            MinisIconView(.warning, size: DS.IconSize.xs)
                                .foregroundPalette(ds.status.danger.icon)
                        }
                        .accessibilityHidden(true)
                        Text("失败原因：\(failureReason)")
                            .dsText(.micro, .danger)
                            .lineLimit(2)
                            .help("失败原因：\(failureReason)")
                            .accessibilityIdentifier("task-center-failure-\(fact.taskID)")
                    }
                }

                DisclosureGroup("展开详情", isExpanded: $showsInternalDetails) {
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                if let receipt {
                    // 尝试与重试用小徽标；完整的运行、尝试、效果编号在时间线的悬停和读屏文字里。
                    AdaptiveControlRowLayout(spacing: DS.Spacing.s8) {
                        TaskCenterStatusPill(
                            title: "尝试 \(receipt.attemptState.title)",
                            icon: .activity,
                            tone: .neutral,
                            spoken: "尝试 \(receipt.attemptState.title)"
                        )
                        if receipt.lifecycleState == .retrying {
                            TaskCenterStatusPill(title: "重试中", icon: .retry, tone: .warning, spoken: "重试中")
                        }
                        if receipt.retryAvailable {
                            TaskCenterStatusPill(title: "可重试", icon: .retry, tone: .neutral, spoken: "可重试")
                        }
                        if receipt.cancelAvailable {
                            TaskCenterStatusPill(title: "可取消", icon: .cancel, tone: .neutral, spoken: "可取消")
                        }
                    }
                    TaskCenterTimeline(steps: timelineSteps(receipt))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(receiptSummary)
                        .accessibilityIdentifier("task-center-receipt-details-\(receipt.stableID)")
                } else {
                    Text(receiptSummary)
                        .accessibilityIdentifier("task-center-receipt-details-\(fact.taskCenterStableID)")
                }

                if fact.isGoalBound && fact.scopeID != nil {
                    HStack(spacing: DS.Spacing.s4) {
                        DSColorReader { ds in
                            MinisIconView(.lock, size: DS.IconSize.xs)
                                .foregroundPalette(ds.fg.tertiary)
                        }
                        .accessibilityHidden(true)
                        Text("任务授权 · \(leaseTitle)")
                            .dsText(.caption, .tertiary)
                            .lineLimit(1)
                            .accessibilityLabel(fact.leaseState.accessibilityLabel)
                            .accessibilityIdentifier(
                                "task-center-lease-state-\(fact.goalID?.uuidString ?? fact.taskCenterStableID)"
                            )
                    }
                } else {
                    HStack(spacing: DS.Spacing.s4) {
                        DSColorReader { ds in
                            MinisIconView(.lock, size: DS.IconSize.xs)
                                .foregroundPalette(ds.fg.tertiary)
                        }
                        .accessibilityHidden(true)
                        Text("未绑定任务授权 · 只读")
                            .dsText(.caption, .tertiary)
                            .lineLimit(1)
                    }
                }

                        VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                            Text("子能力摘要（具体操作仍受审批/安全策略约束）")
                            Text("父任务授权仅表示父级目标与上限，不等于子任务全部有效权限")
                            if let granted = fact.childGrantedCapabilities,
                               let intersection = fact.childCapabilityIntersection {
                                Text("已冻结能力：\(childCapabilityNames(granted))")
                                Text("父级能力上限：\(childCapabilityNames(intersection.parentCapabilities))")
                                Text("子任务请求：\(childCapabilityNames(intersection.requestedCapabilities))")
                                Text("能力目录：\(childCapabilityNames(intersection.catalogCapabilities))")
                                Text("派发策略上限：\(childCapabilityNames(intersection.policyCapabilities))")
                                if let directory = fact.childWorkingDirectory {
                                    Text("派发时工作目录：\(ProductRedactionPolicy.redact(directory, maxLength: 512))")
                                }
                            } else {
                                Text("子能力：未知（未记录子能力边界）")
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("task-center-child-capabilities-\(fact.taskID)")

                        Text("进度：\(receipt?.eventProgressTitle ?? "未记录")")
                        Text("任务 ID：\(fact.taskID)")
                        Text("父会话 ID：\(fact.parentID)")
                        // Only the canonical redacted category is safe to show verbatim.
                        // Unknown legacy failure text may contain credentials and stays hidden.
                        if receipt?.failureReason == "execution-failed" {
                            Text("失败原因：执行失败")
                                .accessibilityIdentifier("task-center-failure-code-\(fact.taskID)")
                        }
                        if let scopeID = fact.scopeID {
                            Text("授权范围：\(scopeID)")
                        }
                        if let succeededBacklink = receipt?.succeededBacklink {
                            VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                                Text("成功回执回链：运行 \(succeededBacklink.runID) · 第 \(succeededBacklink.attemptID) 次尝试 · 终态第 \(succeededBacklink.terminalEventSequence) 条")
                                    .lineLimit(1)
                                if let outputDigest = succeededBacklink.outputDigest {
                                    Text("输出摘要：\(outputDigest)")
                                        .lineLimit(1)
                                }
                            }
                            .dsText(.caption, .secondary)
                            .textSelection(.enabled)
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(succeededBacklink.accessibilityLabel)
                            .accessibilityIdentifier(
                                "task-center-succeeded-backlink-\(succeededBacklink.taskID)"
                            )
                        }

                        if let artifactSummary = receipt?.artifactSummary {
                            VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                                Text("产物：\(artifactSummary.title)")
                                if let outputDigest = artifactSummary.outputDigest {
                                    Text("摘要：\(outputDigest)")
                                        .lineLimit(1)
                                }
                            }
                            .dsText(.caption, .tertiary)
                            .textSelection(.enabled)
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(artifactAccessibilityLabel(artifactSummary))
                            .accessibilityIdentifier(
                                "task-center-artifact-summary-\(receipt?.stableID ?? fact.taskCenterStableID)"
                            )
                        }
                        Text("版本号：\(fact.revision)")
                    }
                    .dsText(.caption, .secondary)
                    .textSelection(.enabled)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(receipt?.accessibilityLabel ?? "任务 \(fact.taskID) 的内部详情")
                    // 详情区是 S2 卡片；展开收起淡入淡出（动画只绑在这一个展开状态上）。
                    .padding(DS.Spacing.s12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .dsSurface(.s2)
                    .padding(.top, DS.Spacing.s8)
                    .minisTransition(.fade)
                }
                .dsFont(.caption)
                .minisAnimation(.appear, value: showsInternalDetails)
                .accessibilityIdentifier("task-center-expanded-details-\(fact.taskCenterStableID)")
            }

            Spacer(minLength: DS.Spacing.s8)

            VStack(alignment: .trailing, spacing: DS.Spacing.s4) {
                if fact.routeReceiptID != nil {
                    MinisIconView(
                        .branch,
                        state: .active,
                        size: DS.IconSize.md,
                        accessibilityLabel: "已有路由回执"
                    )
                        .help("已有路由回执")
                        .accessibilityHidden(true)
                }

                if controlsEnabled {
                    HStack(spacing: DS.Spacing.s8) {
                        ForEach(controlActions, id: \.rawValue) { action in
                            Button { [onControl, action] in
                                onControl(action)
                            } label: {
                                Label {
                                    Text(action.title)
                                } icon: {
                                    MinisIconView(action.keylineIcon, size: DS.IconSize.xs)
                                }
                                .labelStyle(.iconOnly)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(action.title)
                            .accessibilityElement(children: .ignore)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(actionAccessibilityLabel(action))
                            .accessibilityValue("可用")
                            .accessibilityAction { [onControl, action] in onControl(action) }
                            .accessibilityIdentifier(
                                "task-center-control-\(action.rawValue)-\(fact.taskID)"
                            )
                        }
                    }
                    .frame(minHeight: DS.Row.compact)
                }

                if receipt?.archiveAvailable == true {
                    Button { [onArchive] in
                        onArchive?()
                    } label: {
                        Label {
                            Text("归档记录")
                        } icon: {
                            MinisIconView(.archive, size: DS.IconSize.sm)
                                .accessibilityHidden(true)
                        }
                        .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("归档已完成记录")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("归档已完成任务 \(humanDisplayTitle)")
                    .accessibilityValue("可用")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("task-center-archive-\(fact.taskID)")
                }
            }
        }
        .padding(.horizontal, DS.Spacing.s12)
        .padding(.vertical, DS.Spacing.s8)
        // 悬停填充自带状态（只重算自己）；选中是强调色浅填充，不描边，盖在悬停之上。
        .minisHoverFill(radius: DS.Radius.sm)
        .background {
            DSColorReader { ds in
                DS.Radius.shape(DS.Radius.sm)
                    .fill(isSelected ? ds.fill.selected : Color.clear)
                    .minisAnimation(.quick, value: isSelected)
            }
        }
        .contentShape(Rectangle())
        // Keep the row summary and its pause/resume/stop/retry controls as
        // separate VoiceOver children so every visible action is reachable.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TaskCenterRowLabelFormatter.accessibilityLabel(
            title: humanDisplayTitle,
            source: sourceDisplayTitle, status: statusTitle,
            step: receipt?.currentStepTitle ?? statusTitle,
            progress: receipt?.eventProgressTitle ?? "未记录",
            duration: receipt?.durationTitle() ?? "未记录",
            result: receipt?.resultSummaryTitle ?? "尚无结果",
            recovery: TaskCenterRowLabelFormatter.recoveryAccessibilitySummary(for: receipt)
        ))
        .accessibilityIdentifier("task-center-row-\(fact.taskCenterStableID)")
    }

    /// 原来排在状态行里的长说明，现在只在悬停时出现。
    private var rowHelp: String {
        var parts = ["状态：\(statusTitle)", "来源：\(sourceDisplayTitle)"]
        if let receipt {
            parts.append("耗时：\(receipt.durationTitle())")
            parts.append("最近：\(receipt.currentStepTitle)")
        }
        return parts.joined(separator: " · ")
    }

    private var durationSeconds: TimeInterval? { receipt?.observedDurationSeconds }

    private var todoCounts: (done: Int, total: Int, detail: String)? {
        guard let receipt, let todos = receipt.todoProgress?.todos, !todos.isEmpty else { return nil }
        return (
            todos.filter { $0.status == .completed }.count,
            todos.count,
            receipt.eventProgressTitle ?? "\(todos.count) 项"
        )
    }

    private var pillIcon: MinisIcon {
        iconProjection.semantic?.icon ?? .warning
    }

    private var pillTone: TaskCenterPillTone {
        switch dotKind {
        case .some(.running): return .info
        case .some(.queued): return .neutral
        case .some(.completed): return .success
        case .some(.failed): return .danger
        case .some(.cancelled): return .muted
        case .some(.attention), .none: return .warning
        }
    }

    private func timelineSteps(_ receipt: TaskCenterReceiptRow) -> [TaskCenterTimelineStep] {
        [
            TaskCenterTimelineStep(
                id: "task", title: "任务", state: receipt.taskState,
                help: "回执 \(receipt.receiptID) · 会话 \(receipt.sessionID)"
            ),
            TaskCenterTimelineStep(
                id: "run", title: "运行", state: receipt.runState,
                help: "运行 \(receipt.runID ?? "未创建")"
            ),
            TaskCenterTimelineStep(
                id: "attempt", title: "尝试", state: receipt.attemptState,
                help: "尝试 \(receipt.attemptID ?? "未创建")"
            ),
            TaskCenterTimelineStep(
                id: "effect", title: "效果", state: receipt.effectState,
                help: "效果 \(receipt.effectID)"
            )
        ]
    }

    private var humanDisplayTitle: String {
        TaskCenterRowLabelFormatter.title(
            receipt.flatMap { childTranscriptConsumer.humanDisplayTitle(for: $0) },
            taskID: fact.taskID
        )
    }

    private var statusTitle: String {
        if let receipt {
            return receipt.statusTitle
        }
        switch fact.status {
        case .queued: return "排队"
        case .running: return "运行中"
        case .succeeded: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }

    private var iconProjection: TaskCenterRowIconProjection {
        TaskCenterRowIconProjection.make(
            isStale: receipt?.isStale == true,
            lifecycleState: receipt?.lifecycleState,
            taskStatus: fact.status
        )
    }

    private var statusIcon: String { iconProjection.systemName }

    private func artifactAccessibilityLabel(_ summary: TaskCenterArtifactSummary) -> String {
        var label = "任务产物，" + summary.title
        if let outputDigest = summary.outputDigest {
            label += "，摘要 " + outputDigest
        }
        return label
    }

    /// 状态小圆点：运行中信息色、失败危险色、完成成功色；需要处理/重试为警示色。
    /// 观测过期（stale）没有圆点，沿用 SF 警示符号，见 `TaskCenterRowIconProjection`。
    private var dotKind: TaskCenterStatusDotKind? {
        guard iconProjection.semantic != nil else { return nil }
        switch receipt?.lifecycleState {
        case .some(.retrying): return .attention
        case .some(.completed): return .completed
        case .some(.failed): return .failed
        case .some(.cancelled): return .cancelled
        case .some(.running): return .running
        case .some(.approvalRequired), .some(.inputRequired): return .attention
        case .some(.queued), .none: break
        }
        switch fact.status {
        case .queued: return .queued
        case .running: return .running
        case .succeeded: return .completed
        case .failed: return .failed
        case .cancelled: return .cancelled
        }
    }

    private func childCapabilityNames(_ capabilities: Set<ProviderCapability>) -> String {
        let names = capabilities.sorted { $0.rawValue < $1.rawValue }.map { capability in
            switch capability {
            case .streaming: return "流式回复"
            case .tools: return "工具调用"
            case .vision: return "图像理解"
            case .audio: return "音频"
            case .image: return "图像"
            case .video: return "视频"
            }
        }
        return names.isEmpty ? "无" : names.joined(separator: "、")
    }

    private var leaseTitle: String {
        switch fact.leaseState {
        case .active: return "授权有效"
        case .expired: return "授权过期"
        case .revoked: return "授权撤销"
        case .invalid: return "授权无效"
        }
    }

    private var controlActions: [TaskCenterControlAction] {
        switch fact.status {
        case .queued, .running:
            guard receipt?.cancelAvailable == true else { return [] }
            if fact.controlState == .paused {
                return [.resume, fact.status == .queued ? .cancel : .stop]
            }
            return [.pause, fact.status == .queued ? .cancel : .stop]
        case .failed, .cancelled:
            return receipt?.retryAvailable == true ? [.retry] : []
        case .succeeded:
            return []
        }
    }

    private var receiptSummary: String {
        guard let receipt else { return "任务回执未生成" }
        let run = receipt.runID ?? "未创建"
        let attempt = receipt.attemptID ?? "未创建"
        let availableActions = [
            receipt.retryAvailable ? "可重试" : nil,
            receipt.cancelAvailable ? "可取消" : nil
        ].compactMap { $0 }
        let actionSummary = availableActions.isEmpty
            ? "操作 无"
            : "操作 \(availableActions.joined(separator: "、"))"
        return [
            "回执 \(receipt.receiptID)",
            "会话 \(receipt.sessionID)",
            "任务 \(receipt.statusTitle)",
            "运行 \(run)（\(receipt.runState.title)）",
            "尝试 \(attempt)（\(receipt.attemptState.title)）",
            "效果 \(receipt.effectID)（\(receipt.effectState.title)）",
            actionSummary
        ].joined(separator: " · ")
    }

    private func actionAccessibilityLabel(_ action: TaskCenterControlAction) -> String {
        let title = humanDisplayTitle
        return TaskCenterRowLabelFormatter.controlAccessibilityLabel(title: title, action: action)
    }
}

private struct TaskCenterChildSessionView: View {
    let navigation: TaskCenterChildSessionNavigation
    let consumer: TaskCenterControlConsumer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s12) {
            Label("子会话", systemImage: "arrow.turn.down.right")
                .dsText(.heading, .primary)
            Text("任务：\(navigation.taskID)")
            Text("子会话：\(navigation.childSessionID)")
                .dsFont(.mono)
                .textSelection(.enabled)
            Text("父会话：\(navigation.parentSessionID)")
                .dsText(.caption, .secondary)
                .textSelection(.enabled)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let transcript = consumer.childTranscript(navigation: navigation)
                if let transcript {
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        if transcript.truncated {
                            Text("仅显示最近 100 条安全记录")
                                .dsText(.caption, .secondary)
                        }
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: DS.Spacing.s8) {
                                ForEach(transcript.messages) { message in
                                    VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                                        Text(message.roleTitle)
                                            .dsText(.caption, .secondary)
                                        Text(message.content)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                        if consumer.canMoveChildToBackground(navigation: navigation) {
                            Button("转入后台") {
                                Task { _ = await consumer.moveChildToBackground(navigation: navigation) }
                            }
                            .buttonStyle(.bordered)
                            .help("转入后台运行，当前对话可以继续")
                            .accessibilityLabel("把子任务转入后台运行")
                            .accessibilityIdentifier("task-center-background-move-\(navigation.taskID)")
                        }
                        TaskCenterChildInstructionComposer(navigation: navigation, consumer: consumer)
                            .id(navigation.locator)
                    }
                } else {
                    Text("子会话记录已失效或不可读取；返回任务中心查看当前任务。")
                        .dsText(.caption, .secondary)
                }
            }
            Spacer()
        }
        .padding(DS.Spacing.s20)
        .navigationTitle("子会话")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("返回") { dismiss() }
                    .accessibilityLabel("返回任务中心")
                    .accessibilityIdentifier("task-center-child-session-return")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-center-child-session-view-\(navigation.childSessionID)")
    }
}

private struct TaskCenterChildInstructionComposer: View {
    let navigation: TaskCenterChildSessionNavigation
    let consumer: TaskCenterControlConsumer
    @State private var draft = ""
    @State private var feedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            TextField("补充指令", text: $draft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
                .accessibilityIdentifier("task-center-child-instruction-input")
            Button("发送补充指令", action: submit)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("task-center-child-instruction-send")
            if let feedback {
                Text(feedback)
                    .dsText(.caption, .secondary)
                    .accessibilityIdentifier("task-center-child-instruction-feedback")
            }
        }
    }

    private func submit() {
        do {
            try consumer.appendChildInstruction(navigation: navigation, text: draft)
            draft = ""
            feedback = "已排队 · 将在下一步送达"
        } catch ChildInstructionMailboxError.invalidText {
            feedback = "指令为空或太长。请修改后再发送。"
        } catch ChildInstructionMailboxError.full {
            feedback = "待发送队列已满。请等子任务处理后再试。"
        } catch ChildInstructionMailboxError.staleAttempt {
            feedback = "子任务已停止、已结束或此页面已失效。未发送指令，任务不会自动恢复。"
        } catch {
            feedback = "无法确认子任务的当前来源。未发送指令。"
        }
    }
}

private struct TaskCenterApprovalDetailView: View {
    let navigation: TaskCenterApprovalNavigation
    let consumer: TaskCenterControlConsumer
    let approvalCenter: ApprovalPromptCenter
    @Environment(BridgeStore.self) private var bridge: BridgeStore?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s12) {
            Label("待审批请求", systemImage: "hand.raised")
                .dsText(.heading, .primary)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                // Re-read the live prompt and canonical task identity on every
                // refresh. Replaced, expired, or retried requests show no details.
                if let request = consumer.pendingApproval(
                    navigation: navigation,
                    pendingRequest: approvalCenter.pendingRequest
                ) {
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        if let bridge, bridge.approvalCenter === approvalCenter,
                           let sessionID = request.sessionID.flatMap(UUID.init(uuidString:)),
                           let reason = bridge.chat.sessionRuntimeReviewReason(for: sessionID, approvalCenter: approvalCenter) {
                            Text("需复核：" + reason)
                                .accessibilityIdentifier("task-center-approval-needs-review")
                        }
                        Text("工具：\(request.toolName)")
                        Text("输入摘要（已脱敏）：\(request.inputSummary)")
                            .textSelection(.enabled)
                        Text("此页仅供查看。审批操作请使用当前审批提示。")
                            .dsText(.caption, .secondary)
                    }
                } else {
                    Text("待审批请求已失效或不可读取；返回任务中心查看当前任务。")
                        .dsText(.caption, .secondary)
                }
            }
            Spacer()
        }
        .padding(DS.Spacing.s20)
        .navigationTitle("待审批")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("返回") { dismiss() }
                    .accessibilityLabel("返回任务中心")
                    .accessibilityIdentifier("approval-detail-return")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("approval-detail-view")
    }
}

private struct TaskCenterSourceSessionView: View {
    let navigation: TaskCenterSourceSessionNavigation
    let consumer: TaskCenterControlConsumer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s12) {
            Label {
                Text("来源会话")
            } icon: {
                MinisIconView(.messages, size: DS.IconSize.md)
                    .accessibilityHidden(true)
            }
                .dsText(.heading, .primary)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                // Recheck identity on every read. Retry or source changes
                // must stop displaying the transcript opened earlier.
                if let transcript = consumer.sourceTranscript(navigation: navigation) {
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        if transcript.truncated {
                            Text("仅显示最近 100 条安全记录")
                                .dsText(.caption, .secondary)
                        }
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: DS.Spacing.s8) {
                                ForEach(transcript.messages) { message in
                                    VStack(alignment: .leading, spacing: DS.Spacing.s4) {
                                        Text(message.roleTitle)
                                            .dsText(.caption, .secondary)
                                        Text(message.content)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Text("来源会话已失效或不可读取；返回任务中心查看当前任务。")
                        .dsText(.caption, .secondary)
                }
            }
            Spacer()
        }
        .padding(DS.Spacing.s20)
        .navigationTitle("来源会话")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("返回") { dismiss() }
                    .accessibilityLabel("返回任务中心")
                    .accessibilityIdentifier("source-session-return")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("source-session-view")
    }
}

private struct TaskCenterResultDetailView: View {
    let navigation: TaskCenterResultNavigation
    let consumer: TaskCenterControlConsumer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s12) {
            Label {
                Text("运行结果")
            } icon: {
                MinisIconView(.documentSearch, size: DS.IconSize.md)
                    .accessibilityHidden(true)
            }
                .dsText(.heading, .primary)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                // Keep the view bound to the canonical run and attempt.
                // A retry must not leave its earlier result visible.
                if let detail = consumer.resultDetail(navigation: navigation) {
                    VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        Text("状态：\(detail.statusTitle)")
                        Text(detail.durationSeconds.map { "耗时：\(String(format: "%.2f", $0)) 秒" } ?? "耗时：未知")
                        Text(detail.settledToolCalls.map { "已结算工具调用：\($0) 次（含失败与取消）" } ?? "已结算工具调用：未知")
                        if let usage = detail.tokenUsage {
                            Text("Provider 已报告 tokens：输入 \(usage.totalInputTokens ?? usage.inputTokens)，输出 \(usage.outputTokens)；\(usage.reportedCallCount) 次报告")
                        } else { Text("Provider 已报告 tokens：未知") }
                        Text(detail.artifactsComplete ? "产物：\(detail.files.count) 项" : "产物：未知或部分不可访问")
                        ForEach(detail.files.filter { consumer.fileArtifactPresentationAuthorized(navigation: $0) }) { file in
                            NavigationLink("查看文件 · \(file.displayName)") {
                                TaskCenterFileArtifactView(navigation: file, consumer: consumer)
                            }
                        }
                        Text("本页显示本次运行的安全结果摘要；完整答复可从子任务会话查看。")
                            .dsText(.caption, .secondary)
                        if let output = detail.displayOutput {
                            ScrollView {
                                Text(output)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                        } else {
                            Text("此回执没有可展示的结果正文。")
                                .dsText(.caption, .secondary)
                        }
                        if detail.evidenceCount > 0 {
                            Text("附带 \(detail.evidenceCount) 条证据引用。")
                                .dsText(.caption, .secondary)
                        }
                    }
                } else {
                    Text("产物结果已失效或不可读取；返回任务中心查看当前任务。")
                        .dsText(.caption, .secondary)
                }
            }
            Spacer()
        }
        .padding(DS.Spacing.s20)
        .navigationTitle("运行结果")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("返回") { dismiss() }
                    .accessibilityLabel("返回任务中心")
                    .accessibilityIdentifier("result-detail-return")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("result-detail-view")
    }
}

private struct TaskCenterFileArtifactView: View {
    let navigation: TaskCenterFileArtifactNavigation
    let consumer: TaskCenterControlConsumer
    @Environment(\.dismiss) private var dismiss
    @State private var preview: FilePreview?
    @State private var feedback: String?
    @State private var previewTarget: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s12) {
            Text(navigation.displayName).dsText(.heading, .primary)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let admitted = consumer.fileArtifactPresentationAuthorized(navigation: navigation, target: previewTarget)
                VStack(alignment: .leading, spacing: DS.Spacing.s12) {
                if admitted {
                    if let preview {
                        if let error = preview.error { Text(error).dsText(.caption, .secondary) }
                        else {
                            ScrollView { FilePreviewContents(preview: preview, imageCacheKey: "") }
                        }
                    } else {
                        ProgressView("正在核验文件…")
                    }
                    HStack {
                        Button("系统打开") { perform(.systemOpen) }
                        Button("在 Finder 中显示") { perform(.finderReveal) }
                    }
                    .buttonStyle(.bordered)
                    if let feedback { Text(feedback).dsText(.caption, .secondary) }
                } else {
                    Text("此文件结果已失效或无法核验，请返回任务中心。")
                        .dsText(.caption, .secondary)
                }
                }
                .onChange(of: admitted) { _, allowed in
                    if !allowed { preview = nil }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Spacing.s20)
        .navigationTitle("任务文件")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("返回") { dismiss() }
                    .accessibilityLabel("返回任务中心")
                    .accessibilityIdentifier("task-file-return")
            }
        }
        .task(id: navigation.id) {
            preview = nil; previewTarget = nil
            guard consumer.fileArtifactPresentationAuthorized(navigation: navigation),
                  let access = consumer.fileArtifactAccess(navigation: navigation) else { return }
            let loaded = await Task.detached(priority: .userInitiated) {
                let target: URL
                switch AgentFileOutputTargetResolver.resolve(
                    path: access.record.path, workspaceRoot: access.workspaceRoot,
                    probe: AgentFileOutputTargetResolver.fileSystemProbe
                ) {
                case .failure(let failure):
                    return (nil as URL?, FilePreview(kind: .other, text: nil, imageData: nil, videoURL: nil,
                                       sizeText: "", error: failure.message))
                case .success(let url): target = url
                }
                return (Optional(target), FilePreview.loadAgentOutput(
                    url: target,
                    workspaceRoot: URL(fileURLWithPath: navigation.binding.workingDirectory, isDirectory: true),
                    expectedSHA256: navigation.outputSHA256,
                    validateBinding: { consumer.fileArtifactAccess(navigation: navigation) == access },
                    authorizeTarget: { consumer.fileArtifactTargetAuthorized(navigation: navigation, target: $0) }
                ))
            }.value
            guard !Task.isCancelled,
                  consumer.fileArtifactAccess(navigation: navigation) == access,
                  consumer.fileArtifactPresentationAuthorized(navigation: navigation, target: loaded.0) else { return }
            previewTarget = loaded.0
            preview = loaded.1
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-file-view")
    }

    private func perform(_ intent: AgentFileOutputIntent) {
        Task {
            let result = await AgentFileOutputActionConsumer.performTaskArtifactInApp(
                navigation: navigation, consumer: consumer, intent: intent
            )
            guard !Task.isCancelled else { return }
            feedback = result.message
        }
    }
}

private extension GoalTaskCenterTaskFact {
    /// Length-prefixed composite identity avoids delimiter collisions while staying
    /// stable across projection refreshes and safe for accessibility locators.
    var taskCenterStableID: String {
        let key = "\(parentID.count):\(parentID)\(taskID.count):\(taskID)"
        return Data(key.utf8).base64EncodedString()
    }
}
