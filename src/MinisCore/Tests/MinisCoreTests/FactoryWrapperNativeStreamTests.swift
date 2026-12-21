import Foundation
import Testing
@testable import MinisCore

/// 工厂给 Anthropic 等包了一层身份包装。不设思考级别时，包装层也要转发底层的原生流，
/// 让回复一段段出来，而不是等整段写完才一次性给出。
private final class NativeStreamProbe: AssistantStreamingLLMProvider, @unchecked Sendable {
    let name = "native-stream-probe"
    var model = LLMModel(id: "probe", displayName: "Probe", provider: "test")
    let capabilities: Set<ProviderCapability> = []
    private let lock = NSLock()
    private var buffered = 0
    var bufferedCalls: Int { lock.withLock { buffered } }

    func sendMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                     temperature: Double?) async throws -> LLMResponse {
        lock.withLock { buffered += 1 }
        return LLMResponse(text: "abc", stopReason: "end_turn", usage: nil)
    }
    func streamMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                       temperature: Double?) async throws -> AsyncThrowingStream<LLMStreamChunk, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func streamAssistantMessage(messages: [LLMMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                maxTokens: Int, temperature: Double?) async throws -> AsyncThrowingStream<LLMAssistantStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            for piece in ["a", "b", "c"] { continuation.yield(.textDelta(piece)) }
            continuation.yield(.completed(LLMResponse(text: "abc", stopReason: "end_turn", usage: nil)))
            continuation.finish()
        }
    }
}

@Suite("工厂包装层转发原生流")
struct FactoryWrapperNativeStreamTests {
    private func collect(_ stream: AsyncThrowingStream<LLMAssistantStreamEvent, Error>) async throws
        -> (deltas: [String], completed: String?) {
        var deltas: [String] = []
        var completed: String?
        for try await event in stream {
            switch event {
            case .textDelta(let text): deltas.append(text)
            case .thinkingDelta: break
            case .completed(let response): completed = response.text
            }
        }
        return (deltas, completed)
    }

    @Test func streamWithoutThinkingLevelForwardsDeltas() async throws {
        let probe = NativeStreamProbe()
        let wrapper = FactoryRuntimeIdentityProvider(base: probe, runtimeProviderID: "anthropic")
        let result = try await collect(wrapper.streamAssistantMessage(
            messages: [.init(role: .user, content: "hi")], systemPrompt: nil, tools: [],
            maxTokens: 64, temperature: nil))
        #expect(result.deltas == ["a", "b", "c"])
        #expect(result.completed == "abc")
        #expect(probe.bufferedCalls == 0)
    }

    @Test func streamWithNilThinkingLevelForwardsDeltas() async throws {
        let probe = NativeStreamProbe()
        let wrapper = FactoryRuntimeIdentityProvider(base: probe, runtimeProviderID: "anthropic")
        let result = try await collect(wrapper.streamAssistantMessage(
            messages: [.init(role: .user, content: "hi")], systemPrompt: nil, tools: [],
            maxTokens: 64, temperature: nil, thinkingLevel: nil))
        #expect(result.deltas == ["a", "b", "c"])
        #expect(probe.bufferedCalls == 0)
    }
}
