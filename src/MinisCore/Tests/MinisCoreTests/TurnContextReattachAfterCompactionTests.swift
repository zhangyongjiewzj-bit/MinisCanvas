import Foundation
import Testing
@testable import MinisCore

/// A canonical in-turn compaction rebuilds the request history from the stored transcript, which
/// never carries the App's per-turn context block; the loop attaches it again to the latest
/// real user message so the rest of the turn keeps memory, skills and environment.
@Suite("回合中途压缩后接回本轮附加内容")
struct TurnContextReattachAfterCompactionTests {
    private let block = "\n\n<turn_context>\nsynthetic context\n</turn_context>"

    @Test func attachesToTheLatestUserMessageAfterCompaction() {
        let compacted = [
            LLMMessage(role: .user, content: "summary of earlier turns"),
            LLMMessage(role: .assistant, content: "ok"),
            LLMMessage(role: .user, content: "current request"),
            LLMMessage(role: .assistant, content: "", toolCalls: [LLMToolCall(id: "c1", name: "read", rawArguments: "{}", arguments: [:])]),
            LLMMessage(role: .tool, content: "result", toolCallID: "c1"),
        ]
        let result = AgentLoop.reattachingTurnContext(compacted, suffix: block)
        #expect(result[2].content == "current request" + block)
        #expect(result.enumerated().allSatisfy { $0.offset == 2 || $0.element == compacted[$0.offset] })
    }

    @Test func skipsATrailingReminderAndNeverAttachesTwice() {
        let messages = [
            LLMMessage(role: .user, content: "current request"),
            LLMMessage(role: .user, content: "<system_reminder>\nnotice\n</system_reminder>"),
        ]
        let once = AgentLoop.reattachingTurnContext(messages, suffix: block)
        #expect(once[0].content == "current request" + block)
        #expect(once[1] == messages[1])
        #expect(AgentLoop.reattachingTurnContext(once, suffix: block) == once)
    }

    @Test func withoutAContextBlockNothingChanges() {
        let messages = [LLMMessage(role: .user, content: "current request")]
        #expect(AgentLoop.reattachingTurnContext(messages, suffix: nil) == messages)
        #expect(AgentLoop.reattachingTurnContext(messages, suffix: "") == messages)
    }
}
