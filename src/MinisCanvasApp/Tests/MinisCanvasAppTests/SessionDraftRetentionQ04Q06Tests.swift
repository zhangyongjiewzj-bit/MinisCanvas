import Foundation
import MinisCore
import Testing
@testable import MinisCanvasApp

@Suite("归档保留粘贴卡、删除清掉草稿（Q04/Q06）", .serialized)
@MainActor
struct SessionDraftRetentionQ04Q06Tests {
    private func makeRoot(_ name: String) throws -> URL {
        let paths = try #require(try FormalTestIsolationPaths.resolveCurrentProcess())
        let root = paths.rootDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        return root
    }

    /// Q04：归档会话里没发出去的粘贴卡，别的会话一粘贴、或者重启，就被过滤掉了。
    @Test func archivedSessionKeepsPasteCardAcrossOtherPasteAndRestart() throws {
        let root = try makeRoot("q04")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(directory: root.appendingPathComponent("sessions"))
        let chat = ChatStore()
        try #require(chat.attachPersistence(store))
        let archivedID = try #require(chat.activeSessionID)
        chat.appendUser("q04 archived")
        let card = PastedTextDraft(id: UUID(), text: "q04 unsent paste", source: .pasteboard)
        #expect(chat.setPastedTextDraft(card))
        let otherID = chat.applyNewSession(title: "q04 other")
        chat.appendUser("q04 other")
        #expect(chat.archiveSession(id: archivedID))
        chat.switchSession(id: otherID)
        #expect(chat.setPastedTextDraft(PastedTextDraft(id: UUID(), text: "q04 other paste", source: .pasteboard)))

        let reopened = ChatStore()
        try #require(reopened.attachPersistence(SessionStore(directory: root.appendingPathComponent("sessions"))))
        reopened.restoreSession(id: archivedID, activating: true)
        #expect(reopened.activeSessionID == archivedID)
        #expect(reopened.activePastedTextDrafts.map(\.text) == ["q04 unsent paste"])
    }

    /// Q06：永久删除一个不在前台的会话后，它的文字草稿文件还留在磁盘上。
    @Test func deletingInactiveSessionClearsItsTextDraft() throws {
        let root = try makeRoot("q06")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(directory: root.appendingPathComponent("sessions"))
        let drafts = DraftStore(directory: root.appendingPathComponent("drafts-root"))
        let chat = ChatStore()
        chat.attachDraftStore(drafts)
        try #require(chat.attachPersistence(store))
        let target = try #require(chat.activeSessionID)
        chat.appendUser("q06 target")
        chat.draftText = "q06 leftover draft"
        let other = chat.applyNewSession(title: "q06 other")
        chat.appendUser("q06 other")
        try #require(chat.activeSessionID == other)
        #expect(drafts.flushAll())
        let key = DraftStore.chatDraftKey(sessionID: target)
        try #require(drafts.hasDraft(key: key))

        let preview = try chat.previewCurrentDeletion(id: target)
        let intent = preview.intent.withFirstConfirmation("已核对这份预览").withSecondConfirmation("移入回收站")
        _ = try chat.deleteSession(id: target, intent: intent)
        #expect(!drafts.hasDraft(key: key))
    }
}
