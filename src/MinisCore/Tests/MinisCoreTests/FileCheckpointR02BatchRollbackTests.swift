import Foundation
import Testing
@testable import MinisCore

@Suite("检查点 R02：混合批量回退失败要整批还原，配额回收在成功之后")
struct FileCheckpointR02BatchRollbackTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CheckpointR02-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func change(_ store: FileCheckpointStore, _ file: URL, to text: String, at date: Date) throws {
        let data = Data(text.utf8)
        let id = try store.begin(path: file, sessionID: "s", operation: .edit, expectedAfter: data, now: date)
        try data.write(to: file)
        try store.commit(id, now: date)
    }

    @Test func conflictOverwriteIsRolledBackWhenALaterPlainFileFails() throws {
        let root = try makeRoot()
        let locked = root.appendingPathComponent("locked")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let a = locked.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try Data("a0".utf8).write(to: a); try Data("b0".utf8).write(to: b)
        let store = try FileCheckpointStore(directory: root.appendingPathComponent("cp"), allowedRoots: [root])
        let t0 = Date().addingTimeInterval(-100)
        try change(store, a, to: "a1", at: t0)
        try change(store, b, to: "b1", at: t0.addingTimeInterval(10))
        try Data("b-external".utf8).write(to: b)
        let plan = try store.rewindPlan(before: try #require(store.summaries(sessionID: "s").last).id, sessionID: "s")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        #expect(throws: (any Error).self) {
            try store.restoreBefore(plan, sessionID: "s", overwriteConflicts: true) { _ in true }
        }
        #expect(try String(contentsOf: a, encoding: .utf8) == "a1")
        #expect(try String(contentsOf: b, encoding: .utf8) == "b-external")
    }

    @Test func quotaEvictionDoesNotRunBeforeThePlainPhaseSucceeds() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try Data("a0".utf8).write(to: a); try Data("b0".utf8).write(to: b)
        let directory = root.appendingPathComponent("cp")
        let first = try FileCheckpointStore(directory: directory, allowedRoots: [root])
        let t0 = Date().addingTimeInterval(-100)
        try change(first, a, to: "a1", at: t0)
        try change(first, b, to: "b1", at: t0.addingTimeInterval(10))
        try Data("b-external".utf8).write(to: b)
        let used = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.pathExtension == "json" }
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        // 额度只比现有记录多一点：覆盖阶段新存的“当前版本”检查点一加进去就会超额。
        let tight = try FileCheckpointStore(directory: directory, allowedRoots: [root], totalQuotaBytes: used + 50)
        let plan = try tight.rewindPlan(before: try #require(tight.summaries(sessionID: "s").last).id, sessionID: "s")
        _ = try tight.restoreBefore(plan, sessionID: "s", overwriteConflicts: true) { _ in true }
        #expect(try String(contentsOf: a, encoding: .utf8) == "a0")
        #expect(try String(contentsOf: b, encoding: .utf8) == "b0")
    }
}
