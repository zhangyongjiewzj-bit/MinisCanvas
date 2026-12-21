import Foundation
import Testing
@testable import MinisCanvasApp
@testable import MinisCore

/// Q02：启动时只恢复了删除事务，会话移动（归档/恢复）留下的标记没人处理，
/// 之后所有归档、恢复都被 recoveryRequired 拒绝，而且不会自愈。
@MainActor
struct SessionMoveBootstrapRecoveryQ02Tests {
    @Test func bootstrapResolvesProvenSessionMoveMarker() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MinisApp-Q02-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SessionStore(directory: dir)
        let badges = SessionBadgeStore(directory: dir)
        let session = try store.createSession(id: UUID().uuidString)
        let source = store.sessionsDirectory.appendingPathComponent("\(session.id).json")
        let data = try Data(contentsOf: source)
        let operationID = UUID()
        let marker = store.sessionsDirectory.appendingPathComponent(".session-move-\(operationID.uuidString).pending.json")
        let object: [String: String] = [
            "operationID": operationID.uuidString, "targetID": session.id,
            "scopeID": "session:\(session.id):active", "sourceLocation": "active",
            "destinationLocation": "archive", "payloadDigest": DeletionGate.fingerprint(data), "phase": "prepared",
        ]
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: marker)

        let chat = ChatStore()
        #expect(chat.attachPersistence(store, badgeStore: badges))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        try SessionManager(store: store, badgeStore: badges).archive(sessionID: session.id)
        #expect(SessionManager(store: store, badgeStore: badges).archivedSessions().map(\.id) == [session.id])
    }
}
