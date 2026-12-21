import Foundation
import Testing
@testable import MinisCore

/// Q01：文件已经移到目标位置、标记却还停在 prepared（崩在 moveItem 与写 moved 之间），
/// 恢复要能认出“移动其实已完成”并清掉标记，否则归档和恢复会一直被拒绝。
struct SessionMovePreparedRecoveryQ01Tests {
    @Test func preparedMarkerWithCompletedMoveIsRecovered() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MinisCore-Q01-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SessionStore(directory: dir)
        let manager = SessionManager(store: store, badgeStore: SessionBadgeStore(directory: dir))
        let session = try store.createSession(id: "prepared-but-moved")
        let source = store.sessionsDirectory.appendingPathComponent("\(session.id).json")
        try FileManager.default.createDirectory(at: manager.archiveDirectory, withIntermediateDirectories: true)
        let destination = manager.archiveDirectory.appendingPathComponent("\(session.id).json")
        let data = try Data(contentsOf: source)
        try FileManager.default.moveItem(at: source, to: destination)
        let operationID = UUID()
        let marker = store.sessionsDirectory.appendingPathComponent(".session-move-\(operationID.uuidString).pending.json")
        let object: [String: String] = [
            "operationID": operationID.uuidString, "targetID": session.id,
            "scopeID": "session:\(session.id):active", "sourceLocation": "active",
            "destinationLocation": "archive", "payloadDigest": DeletionGate.fingerprint(data), "phase": "prepared",
        ]
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: marker)

        #expect(try manager.recoverPendingTransactions() == 1)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(try Data(contentsOf: destination) == data)
        try manager.restore(sessionID: session.id)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }
}
