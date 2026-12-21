import Foundation
import Testing
@testable import MinisCore

/// M02：本地模型提供方要把内部 OpenAI 兼容提供方的原生助手流透传出来，
/// 否则主对话带工具时只能整段返回。
@Suite("M02 本地提供方暴露助手流", .serialized)
struct M02_LocalProviderAssistantStreamTests {
    private func provider(streaming: Bool) -> LocalOpenAIProvider {
        M02StubURLProtocol.reset(streaming: streaming)
        let inner = OpenAICompatibleProvider(
            apiKey: "", model: LLMModel(id: "qwen2.5", displayName: "Qwen", provider: "Local"),
            customBaseURL: "http://127.0.0.1:11434", appendV1Suffix: true,
            session: M02StubURLProtocol.session())
        return LocalOpenAIProvider(wrapping: inner, baseURL: URL(string: "http://127.0.0.1:11434")!)
    }

    @Test func localProviderConformsToAssistantStreaming() throws {
        let streaming = provider(streaming: true) as any LLMProvider
        _ = try #require(streaming as? any AssistantStreamingLLMProvider)
    }

    @Test func deltasArriveBeforeCompletedAndUsageIsKept() async throws {
        let local = try #require(provider(streaming: true) as any LLMProvider as? any AssistantStreamingLLMProvider)
        let stream = try await local.streamAssistantMessage(
            messages: [.init(role: .user, content: "hi")], systemPrompt: nil, tools: [],
            maxTokens: 64, temperature: nil)
        var deltas: [String] = []
        var completed: LLMResponse?
        for try await event in stream {
            switch event {
            case .textDelta(let text): deltas.append(text)
            case .thinkingDelta: break
            case .completed(let response): completed = response
            }
        }
        #expect(deltas == ["a", "b"])
        #expect(completed?.text == "ab")
        #expect(completed?.usage?.inputTokens == 7)
    }

    @Test func thinkingLevelOverloadAlsoStreams() async throws {
        let local = try #require(provider(streaming: true) as any LLMProvider as? any AssistantStreamingLLMProvider)
        let stream = try await local.streamAssistantMessage(
            messages: [.init(role: .user, content: "hi")], systemPrompt: nil, tools: [],
            maxTokens: 64, temperature: nil, thinkingLevel: .high)
        var deltas: [String] = []
        for try await event in stream { if case .textDelta(let t) = event { deltas.append(t) } }
        #expect(deltas == ["a", "b"])
        let request = try #require(M02StubURLProtocol.requests.first)
        let body = try M02StubURLProtocol.body(of: request)
        #expect(body["stream"] as? Bool == true)
    }
}

private final class M02StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) private static var streaming = true

    static func reset(streaming: Bool) { requests = []; self.streaming = streaming }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Self.self]
        return URLSession(configuration: configuration)
    }

    static func body(of request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                bytes.append(buffer, count: count)
            }
            data = bytes
        }
        let object = try JSONSerialization.jsonObject(with: try #require(data))
        return try #require(object as? [String: Any])
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"a\"}}]}\n\n"
            + "data: {\"choices\":[{\"delta\":{\"content\":\"b\"},\"finish_reason\":\"stop\"}]}\n\n"
            + "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":7,\"completion_tokens\":2,\"total_tokens\":9}}\n\n"
            + "data: [DONE]\n\n"
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(sse.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
