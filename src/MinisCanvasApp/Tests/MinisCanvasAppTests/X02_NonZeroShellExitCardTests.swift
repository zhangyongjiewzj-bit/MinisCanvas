import Foundation
import Testing
import MinisCore
@testable import MinisCanvasApp

@Suite("X02 非零退出码命令的工具卡片")
struct X02_NonZeroShellExitCardTests {
    private func event(exitCode: Int, toolName: String = "shell_execute") async throws -> MinisCore.ConversationEvent {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("x02-exit-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let ledger = try ToolExecutionFactLedger(persistenceURL: url)
        let identity = AgentExecutionIdentity(
            turn: AgentTurnIdentity(sessionID: "x02-session", turnID: 3, messageID: "x02-message"),
            operationID: "x02-operation", attempt: 1)
        let receipt = try ledger.mint(toolCallID: "x02-call-\(exitCode)", toolName: toolName,
            attemptID: "x02-attempt", attemptNumber: 1, executionIdentity: identity)
        let output = String(decoding: try JSONSerialization.data(withJSONObject: [
            "exit_code": exitCode, "stdout": "ok\n", "stderr": exitCode == 0 ? "" : "boom\n",
        ]), as: UTF8.self)
        let fact = try #require(try ledger.settle(receipt, status: .succeeded,
            outputSummary: ToolOutputSummary.capture(toolName: toolName, output: output)))
        let consumer = ToolLifecycleConsumer()
        #expect(await consumer.ingestToolExecutionFact(fact, eventID: fact.toolCallID, eventName: fact.toolName,
            taskID: "x02-task", expectedAttemptID: fact.attemptID, scopeID: "x02-scope"))
        return try #require(consumer.toolLifecycleEvents.first)
    }

    @Test func nonZeroExitIsShownAsCommandFailureNotCompletion() async throws {
        let event = try await event(exitCode: 7)
        #expect(event.status == .succeeded, "工具事实仍是已返回，不改失败计数的口径")
        let model = ToolEventCard.displayModel(for: event)
        #expect(model.status != "完成")
        #expect(model.status.contains("退出码 7"))
        #expect(model.accessibilityLabel.contains("退出码 7"))
        #expect(ToolEventCard.nonZeroShellExit(for: event) == 7)
    }

    @Test func zeroExitStillShowsCompletion() async throws {
        let event = try await event(exitCode: 0)
        #expect(ToolEventCard.displayModel(for: event).status == "完成")
        #expect(ToolEventCard.nonZeroShellExit(for: event) == nil)
    }
}
