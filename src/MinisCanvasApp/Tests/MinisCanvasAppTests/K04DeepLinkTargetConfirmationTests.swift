import Foundation
import Testing
@testable import MinisCanvasApp

@Suite("K04 定向发送深链确认框要显示目标会话", .serialized)
@MainActor
struct K04DeepLinkTargetConfirmationTests {
    private func makeBridge() -> BridgeStore {
        BridgeStore(allowsLegacyCanvasCommandExecutionForTests: true)
    }

    @Test func confirmationNamesTheTargetSessionTitleAndShortID() throws {
        let bridge = makeBridge()
        let targetID = bridge.chat.applyNewSession(title: "季度复盘会话")
        _ = bridge.chat.applyNewSession(title: "当前别的会话")
        let url = try #require(URL(string: "miniscanvas://prompt/hello?session=\(targetID.uuidString)"))
        var asked: String?
        bridge.deepLinkHandler.handleExternal(url: url) { text in asked = text; return false }
        let text = try #require(asked)
        #expect(text.contains("季度复盘会话"))
        #expect(text.contains(String(targetID.uuidString.prefix(8))))
        #expect(!text.contains("指定会话发送"), "不能只写“指定会话”")
    }

    @Test func missingTargetShowsNoticeAndNeverAsksForConfirmation() throws {
        let bridge = makeBridge()
        let url = try #require(URL(string: "miniscanvas://prompt/hello?session=\(UUID().uuidString)"))
        var asked = false
        bridge.deepLinkHandler.handleExternal(url: url) { _ in asked = true; return true }
        #expect(!asked, "找不到目标会话时不应弹确认")
        #expect(bridge.chat.messages.contains { $0.role == .system && $0.content.contains(DeepLinkFailure.sessionMissing.notice) })
        #expect(!bridge.chat.messages.contains { $0.role == .user && $0.content == "hello" })
    }
}
