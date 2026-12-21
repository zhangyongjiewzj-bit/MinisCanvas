import Foundation
import Testing
@testable import MinisCanvasApp

/// Q03：失败媒体的“移除后重写 / 改为文件引用”会把原消息填回输入框。
/// 输入框里已有草稿时，必须和“编辑消息”一样先确认，不能直接覆盖。
@MainActor
struct FailedMediaDraftConfirmationQ03Tests {
    @Test func existingDraftNeedsConfirmationBeforeFailedMediaRefill() throws {
        let chat = ChatStore()
        chat.appendUser("原消息")
        let messageID = try #require(chat.messages.last(where: { $0.role == .user })?.id)
        chat.draftText = "正在写的草稿"

        let request = ComposerMessageEditRequest.prepareFailedMedia(
            chat: chat, messageID: messageID, attachmentID: UUID(), asFileReference: false)

        let pending = try #require(request)
        #expect(pending.failedMedia?.asFileReference == false)
        #expect(chat.draftText == "正在写的草稿")
        #expect(chat.editingMessageID == nil)
    }
}
