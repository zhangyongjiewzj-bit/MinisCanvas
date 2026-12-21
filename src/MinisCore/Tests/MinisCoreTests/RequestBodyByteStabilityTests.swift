import Foundation
import Testing
@testable import MinisCore

/// 同一份请求连发多次，发出去的字节必须一字不差。
/// 字节一变（哪怕只是 JSON 键的顺序），服务端的前缀缓存就对不上，
/// 整段对话每次都要重新计算：多花钱、首字更慢。只用模拟传输，不连真实服务。
@Suite("请求体字节稳定（前缀缓存）", .serialized)
struct RequestBodyByteStabilityTests {
    private static let tools = [
        AgentToolDefinition(name: "shell", description: "run a command", parameters: [
            "command": AgentToolParam(type: .string, description: "command"),
            "timeout": AgentToolParam(type: .integer, description: "seconds"),
            "workdir": AgentToolParam(type: .string, description: "directory"),
            "background": AgentToolParam(type: .boolean, description: "detach"),
        ], required: ["command"]),
        AgentToolDefinition(name: "file_read", description: "read a file", parameters: [
            "path": AgentToolParam(type: .string, description: "path"),
            "offset": AgentToolParam(type: .integer, description: "line"),
            "limit": AgentToolParam(type: .integer, description: "lines"),
        ], required: ["path"]),
    ]

    @Test("OpenAI 兼容接口（DeepSeek 等）同一请求连发 20 次字节相同")
    func openAICompatibleBodyIsByteStable() async throws {
        StableBodyCaptureURLProtocol.reset()
        let provider = OpenAICompatibleProvider(apiKey: "fixture-key", model: .deepSeekV4Flash,
            customBaseURL: "https://api.deepseek.com", appendV1Suffix: false,
            session: StableBodyCaptureURLProtocol.session(), providerName: "DeepSeek")
        let messages = [LLMMessage(role: .user, content: "列出当前目录"),
                        LLMMessage(role: .assistant, content: "好的"),
                        LLMMessage(role: .user, content: "继续")]
        for _ in 0..<20 {
            let stream = try await provider.streamAssistantMessage(messages: messages, systemPrompt: "固定的系统提示",
                tools: Self.tools, maxTokens: 512, temperature: nil)
            do { for try await _ in stream {} } catch {}
        }
        let bodies = StableBodyCaptureURLProtocol.bodies
        #expect(bodies.count == 20)
        #expect(Set(bodies).count == 1, "20 次相同请求发出了 \(Set(bodies).count) 种不同字节")
    }
}

private final class StableBodyCaptureURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var bodies: [Data] = []
    static func reset() { bodies = [] }
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Self.self]
        return URLSession(configuration: configuration)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        Self.bodies.append(data)
        let body = Data("data: {\"choices\":[{\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8)
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200,
            httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
