import Foundation
import MinisCore
import Testing
@testable import MinisCanvasApp

private actor R16PromptLog {
    private(set) var prompts: [String] = []
    func record(_ prompt: String?) { prompts.append(prompt ?? "") }
}

/// 请求在模型给出任何回应之前就失败（或成功回一句话）的离线提供方。
private struct R16Provider: LLMProvider, Sendable {
    let log: R16PromptLog
    let fails: Bool
    let name = "Mock"
    var model = LLMModel(id: "mock-echo", displayName: "R16 fixture", provider: "Mock")
    let capabilities: Set<ProviderCapability> = [.streaming]
    nonisolated(nonsending) func sendMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                                             temperature: Double?) async throws -> LLMResponse {
        throw URLError(.unsupportedURL)
    }
    nonisolated(nonsending) func streamMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                                               temperature: Double?) async throws -> AsyncThrowingStream<LLMStreamChunk, Error> {
        await log.record((systemPrompt ?? "") + "\n" + messages.map(\.content).joined(separator: "\n"))
        if fails { throw URLError(.networkConnectionLost) }
        return AsyncThrowingStream { continuation in
            continuation.yield(.started)
            continuation.yield(.text("r16 synthetic reply"))
            continuation.yield(.finished(stopReason: "end_turn"))
            continuation.finish()
        }
    }
}

@Suite("后台完成通知的投递（R16/C03）", .serialized)
@MainActor
struct BackgroundNoticeDeliveryR16C03Tests {
    private func notice(session: UUID, id: String) -> BackgroundChildResultNotice {
        let task = SubAgentTask(id: id, title: "后台检查 \(id)", instructions: "synthetic")
        let report = SubAgentReport(taskID: id, agentType: .builtin, duration: 1,
            result: .succeeded(output: "done \(id)"), parentID: "parent", runID: "run-" + id, attemptID: "attempt-" + id)
        return BackgroundChildResultNotice(sourceSessionID: session.uuidString,
            executionIdentity: AgentExecutionIdentity(turn: AgentTurnIdentity(
                sessionID: session.uuidString, turnID: 1, messageID: "message-" + id)),
            task: task, parentID: "parent", report: report)
    }

    /// C03：一次编排最多 40 个子任务，超过 16 个时前面的完成通知被静默丢掉。
    @Test func moreThanSixteenNoticesAreAllKept() throws {
        let chat = ChatStore()
        let session = try #require(chat.activeSessionID)
        for index in 0..<20 { chat.receiveBackgroundResult(notice(session: session, id: "c03-\(index)")) }
        #expect(chat.activePendingBackgroundResultCount == 20)
    }

    private func send(_ chat: ChatStore, provider: R16Provider) async throws {
        let facts = ComposerPolicyFactSource(knownCapabilities: [], grantedCapabilities: [],
            allowedWriteRoots: [], workspaceID: chat.composerWorkspaceID,
            revision: "r16", grantEpoch: "r16-epoch", leaseID: "r16-lease", expiresAt: Date().addingTimeInterval(60))
        chat.configureComposerPolicy(facts)
        chat.agentEngine = FallbackChatEngine(composerPolicyFacts: facts)
        chat.streamingProviderOverride = provider
        chat.draftText = "继续"
        chat.sendDraft()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while (chat.isStreaming || chat.messages.last?.role == .user) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!chat.isStreaming)
    }

    /// R16：请求发出后、模型还没回任何内容就断了，完成通知不能就此从队列里消失。
    @Test func noticeStaysQueuedWhenRequestFailsBeforeAnyResponse() async throws {
        let chat = ChatStore()
        let session = try #require(chat.activeSessionID)
        let pending = notice(session: session, id: "r16-fail")
        chat.receiveBackgroundResult(pending)
        let log = R16PromptLog()
        try await send(chat, provider: R16Provider(log: log, fails: true))
        #expect(await log.prompts.contains { $0.contains("r16-fail") })
        #expect(chat.pendingBackgroundResults[session] == [pending])
        // The failed request is over: the notice counts as pending again, not as "in flight".
        #expect(chat.activePendingBackgroundResultCount == 1)
    }

    @Test func noticeIsRemovedOnceTheModelResponds() async throws {
        let chat = ChatStore()
        let session = try #require(chat.activeSessionID)
        chat.receiveBackgroundResult(notice(session: session, id: "r16-ok"))
        let log = R16PromptLog()
        try await send(chat, provider: R16Provider(log: log, fails: false))
        #expect(await log.prompts.contains { $0.contains("r16-ok") })
        #expect((chat.pendingBackgroundResults[session] ?? []).isEmpty)
        #expect(chat.activePendingBackgroundResultCount == 0)
    }
}
