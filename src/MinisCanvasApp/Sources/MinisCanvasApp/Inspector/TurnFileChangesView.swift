import SwiftUI

struct TurnFileChangesView: View {
    let changes: [TurnFileChange]
    let canSendComment: Bool
    let onSendComment: (String) async -> Bool
    let onReviewRecovery: (String) -> Void
    var onReviewChildRecovery: ((String, String) -> Void)? = nil
    /// 会话工作目录；提供时多出只读的“工作区改动”页（git status + git diff HEAD）。
    var workspaceDirectory: String? = nil
    @State private var selectedTurn: Int?
    @State private var showsWorkspace = false

    private var turns: [Int] { Array(Set(changes.map(\.turnID))).sorted() }
    private var effectiveTurn: Int? {
        selectedTurn.flatMap { turns.contains($0) ? $0 : nil } ?? turns.last
    }

    var body: some View {
        if showsWorkspace && workspaceDirectory != nil {
            VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                pagePicker
                WorkspaceChangesView(directory: workspaceDirectory)
            }
            .padding(DS.Spacing.s12)
        } else {
            turnChangesBody
        }
    }

    @ViewBuilder
    private var pagePicker: some View {
        if workspaceDirectory != nil {
            Picker("改动来源", selection: $showsWorkspace) {
                Text("本会话文件工具").tag(false)
                Text("工作区改动").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("changes.page-picker")
        }
    }

    private var turnChangesBody: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s12) {
            pagePicker
            Picker("回合", selection: Binding(get: { effectiveTurn }, set: { selectedTurn = $0 })) {
                ForEach(turns, id: \.self) { turn in
                    Text("T\(turn)").tag(Optional(turn))
                }
            }
            .accessibilityIdentifier("changes.turn-picker")
            Text("本页仅包含成功文件工具的账本记录；shell 命令造成的改动请看“工作区改动”页。账本保留范围外的历史不显示；源载荷已截断的内容无法展开恢复。成功事实仅来自当前 engine 内存，重启后缺少匹配事实的旧记录不显示。")
                .dsText(.caption, .secondary)
            if !canSendComment {
                Text("评论会通过普通输入框发送；请先处理输入草稿、附件或编辑中的消息。")
                    .dsText(.caption, .secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Spacing.s12) {
                    ForEach(ChildTaskFileReviewGroup.capture(changes, turnID: effectiveTurn)) { group in
                        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                            Text(group.title).dsText(.label, .primary).fontWeight(.semibold)
                            ForEach(group.changes) { change in
                                TurnFileDiffView(change: change, canSendComment: canSendComment,
                                    onSendComment: onSendComment, onReviewRecovery: onReviewRecovery,
                                    onReviewChildRecovery: onReviewChildRecovery)
                            }
                        }
                        .padding(DS.Spacing.s12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .dsSurface(.s2)
                        .accessibilityIdentifier("changes.group.\(group.id)")
                    }
                    if changes.isEmpty {
                        Text("当前会话暂无可归属回合的文件改动。")
                            .dsText(.label, .secondary)
                    }
                }
            }
        }
        .padding(DS.Spacing.s12)
        .accessibilityIdentifier("changes.panel")
    }
}

private struct TurnFileDiffView: View {
    let change: TurnFileChange
    let canSendComment: Bool
    let onSendComment: (String) async -> Bool
    let onReviewRecovery: (String) -> Void
    let onReviewChildRecovery: ((String, String) -> Void)?
    @State private var expanded = false
    @State private var expandedText = false
    @State private var selectedLine: DiffReviewLine?
    @State private var comment = ""
    @State private var feedback: String?
    @State private var pendingCommentSubmission: UUID?
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var ds: DSColors { DSColors.resolve(theme, colorScheme: colorScheme) }

    private var visibleDiff: String {
        expandedText ? change.diff : String(change.diff.prefix(TurnFileChangesProjection.previewCharacters))
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: DS.Spacing.s8) {
                ScrollView(.horizontal) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(DiffReviewLine.parse(visibleDiff)) { line in
                            Button {
                                selectedLine = line
                                feedback = nil
                            } label: {
                                HStack(alignment: .top, spacing: DS.Spacing.s8) {
                                    Text(line.oldLine.map(String.init) ?? "").frame(width: 36, alignment: .trailing)
                                    Text(line.newLine.map(String.init) ?? "").frame(width: 36, alignment: .trailing)
                                    Text(line.text).fixedSize(horizontal: true, vertical: false)
                                }
                                .dsFont(.monoSmall)
                                .foregroundStyle(line.isAddition ? ds.status.success.text
                                    : line.isDeletion ? ds.status.danger.text : ds.fg.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(pendingCommentSubmission != nil || (line.oldLine == nil && line.newLine == nil))
                            .accessibilityLabel("旧行 \(line.oldLine.map(String.init) ?? "无")，新行 \(line.newLine.map(String.init) ?? "无")，\(line.text)")
                        }
                    }
                }
                if let notice = change.sourceTruncationNotice {
                    Text(notice).foregroundStyle(ds.fg.secondary)
                }
                if !expandedText && change.diff.count > TurnFileChangesProjection.previewCharacters {
                    Text("已截断：当前显示前 6000 字符。")
                    Button(change.expansionLabel) { expandedText = true }
                }
                if expandedText && change.exceedsExpandedLimit {
                    Text("已达到 64 KB 上限，Diff 仍不完整。")
                }
                if let line = selectedLine {
                    Text("针对 \(change.path):\(line.newLine ?? line.oldLine ?? 0)\(line.newLine == nil ? "（删除前）" : "")")
                    TextField("修改意见", text: $comment, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .disabled(pendingCommentSubmission != nil)
                    Button(pendingCommentSubmission == nil ? "发送评论" : "正在提交…") { send(line) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(pendingCommentSubmission != nil || !canSendComment || comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let feedback { Text(feedback) }
                if let childTaskID = change.childTaskID {
                    Button("审核子任务文件恢复…") {
                        onReviewChildRecovery?(childTaskID, change.absolutePath)
                    }
                    .disabled(onReviewChildRecovery == nil)
                    Text(onReviewChildRecovery == nil
                         ? "子任务恢复审批入口尚不可用；未执行恢复。"
                         : "将按此子任务与文件筛选检查点，逐文件审核；文件已变化时不能覆盖。")
                        .foregroundStyle(ds.fg.secondary)
                } else {
                    Button("还原此文件改动…") { onReviewRecovery(change.absolutePath) }
                    Text("将打开现有检查点列表，需选择快照；不会自动猜测本条改动对应的快照。")
                        .foregroundStyle(ds.fg.secondary)
                }
            }
            .dsFont(.caption)
        } label: {
            HStack(spacing: DS.Spacing.s8) {
                Text(change.path).lineLimit(2).truncationMode(.middle)
                Spacer(minLength: DS.Spacing.s4)
                Text("+\(change.additions) −\(change.deletions)")
                    .dsText(.micro, .tertiary)
            }
            .dsFont(.label)
            .frame(minHeight: DS.Row.compact)
        }
        .onDisappear {
            // Invalidate only this view's late result; the Composer owns admission.
            pendingCommentSubmission = nil
        }
    }

    private func send(_ line: DiffReviewLine) {
        guard pendingCommentSubmission == nil, canSendComment,
              let message = TurnFileChangesProjection.comment(path: change.path, line: line, text: comment)
        else { return }
        let submittedComment = comment
        let submissionID = UUID()
        pendingCommentSubmission = submissionID
        Task { @MainActor in
            let accepted = await onSendComment(message)
            guard pendingCommentSubmission == submissionID else { return }
            pendingCommentSubmission = nil
            if accepted {
                if comment == submittedComment { comment = "" }
                feedback = "普通消息流程已受理；发送或排队状态请查看聊天区。"
            } else {
                feedback = "未受理，评论已保留。请检查会话与输入区。"
            }
        }
    }
}
