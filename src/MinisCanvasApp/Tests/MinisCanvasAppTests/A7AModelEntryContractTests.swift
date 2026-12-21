import Foundation
import Testing
@testable import MinisCanvasApp

@Suite("A7-A UI00 interactive model entry contract")
struct A7AModelEntryContractTests {
    @Test("top and companion headers are read-only while Composer owns model selection")
    func modelSelectionHasOneComposerEntry() throws {
        let root = repositoryRoot()
        let contentView = try String(
            contentsOf: root.appendingPathComponent(
                "src/MinisCanvasApp/Sources/MinisCanvasApp/ContentView.swift"
            ),
            encoding: .utf8
        )
        let sidebarView = try String(
            contentsOf: root.appendingPathComponent(
                "src/MinisCanvasApp/Sources/MinisCanvasApp/ChatSidebarView.swift"
            ),
            encoding: .utf8
        )
        let composerView = try String(
            contentsOf: root.appendingPathComponent(
                "src/MinisCanvasApp/Sources/MinisCanvasApp/GlobalComposerView.swift"
            ),
            encoding: .utf8
        )

        let toolbarStart = try #require(contentView.range(of: "private func toolbar(decision:"))
        let toolbar = contentView[toolbarStart.lowerBound...]
        #expect(!toolbar.contains("Text(\"MinisCanvas\")"))
        // 聊天主视图的头部已并进 ContentView 工具栏：ChatMainView 里不再有头部，也不再显示服务商状态。
        let mainStart = try #require(sidebarView.range(of: "struct ChatMainView: View"))
        let mainEnd = try #require(sidebarView.range(of: "// MARK: - 模型选择器", range: mainStart.upperBound..<sidebarView.endIndex))
        let chatMain = sidebarView[mainStart.lowerBound..<mainEnd.lowerBound]
        #expect(!chatMain.contains("private var header: some View"))
        #expect(!chatMain.contains("Text(\"Minis 助手\")"))
        #expect(!chatMain.contains("provider.status.readonly"))

        #expect(!contentView.contains("ChatModelMenu("))
        // 12/7 界面重构：全窗口底部状态栏已去掉，服务商只读状态（含演示模式入口）搬进输入卡片底栏，
        // 仍然只读、仍然沿用 `provider.status.readonly` 标识；ContentView 里不再有第二处服务商显示。
        #expect(!contentView.contains("provider.status.readonly"))
        #expect(composerView.contains("struct ComposerProviderStatusView"))
        #expect(composerView.contains("provider.status.readonly"))
        #expect(composerView.contains("ComposerProviderStatusView(bridge: bridge, chat: chat)"))
        #expect(!sidebarView.contains("ChatModelMenu("))
        #expect(!sidebarView.contains("localModelRow"))
        #expect(!sidebarView.contains("localModelBinding"))
        #expect(!sidebarView.contains("本地模型名（如 qwen2.5）"))
        #expect(sidebarView.contains("ModelMenuButton(chat: chat)"))
        #expect(sidebarView.contains("provider.status.readonly"))
        #expect(composerView.contains("ModelMenuButton(chat: chat)"))
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
