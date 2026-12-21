import SwiftUI
import MinisCore

/// 只读的“工作区改动”页：git status + git diff HEAD，含命令行造成的改动。
/// 输出已封顶并脱敏；敏感文件只列名字。不提供任何写入操作。
struct WorkspaceChangesView: View {
    let directory: String?
    @State private var result: WorkspaceGitChanges?
    @State private var isLoading = false
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var ds: DSColors { DSColors.resolve(theme, colorScheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s8) {
            HStack(spacing: DS.Spacing.s8) {
                Text("工作区改动（只读）").dsText(.label, .primary).fontWeight(.semibold)
                Spacer()
                Button(isLoading ? "读取中…" : "刷新") { Task { await reload() } }
                    .disabled(isLoading || directory == nil)
            }
            Text("来自 git status 与 git diff HEAD，包含命令行造成的改动；敏感文件只显示文件名。")
                .dsText(.caption, .secondary)
            if let result {
                if let notice = result.notice {
                    Text(notice).dsText(.caption, .secondary)
                }
                if result.entries.isEmpty, result.notice == nil {
                    Text("工作区干净，没有未提交的改动。")
                        .dsText(.label, .secondary)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DS.Spacing.s8) {
                        ForEach(result.entries) { entry in
                            HStack(alignment: .top, spacing: DS.Spacing.s8) {
                                Text(entry.status).dsText(.monoSmall, .secondary)
                                Text(entry.path).lineLimit(2).truncationMode(.middle)
                                if entry.isSensitive {
                                    Text("敏感文件，内容不显示").dsText(.micro, .secondary)
                                } else if entry.status == "??" {
                                    Text("新文件，内容不在下面的差异里").dsText(.micro, .secondary)
                                }
                            }
                            .dsFont(.caption)
                            .frame(minHeight: DS.Row.compact, alignment: .topLeading)
                        }
                        if !result.diff.isEmpty {
                            DSDivider()
                            ScrollView(.horizontal) {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    let lines = result.diff.split(separator: "\n", omittingEmptySubsequences: false)
                                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                        Text(String(line))
                                            .dsFont(.monoSmall)
                                            .fontWeight(Self.isFileHeader(line) ? .bold : .regular)
                                            .foregroundStyle(lineColor(line))
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                }
                                .textSelection(.enabled)
                            }
                            if result.diffTruncated {
                                Text("输出过长，已截断显示；完整内容请在终端查看 git diff。")
                                    .dsText(.caption, .secondary)
                            }
                        }
                    }
                }
            } else if directory == nil {
                Text("当前会话没有工作目录。").dsText(.label, .secondary)
            }
        }
        .task(id: directory) { await reload() }
        .accessibilityIdentifier("changes.workspace")
    }

    private static func isFileHeader(_ line: Substring) -> Bool { line.hasPrefix("diff --git") }

    private func lineColor(_ line: Substring) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return ds.fg.secondary }
        if line.hasPrefix("+") { return ds.status.success.text }
        if line.hasPrefix("-") { return ds.status.danger.text }
        if line.hasPrefix("@@") { return ds.status.info.text }
        return ds.fg.primary
    }

    private func reload() async {
        guard let directory, !isLoading else { return }
        isLoading = true
        let loaded = await WorkspaceGitChanges.load(directory: directory)
        result = loaded
        isLoading = false
    }
}
