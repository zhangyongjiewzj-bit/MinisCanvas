import Foundation
import Testing
@testable import MinisCore

/// 明文备份导出与导入用同一个大小上限：导入只收 64 MiB 以内的明文，
/// 导出就不能写出更大的文件还报成功，否则用户留着一份恢复不了的备份。
@Suite("明文备份导出大小上限", .serialized)
struct SyncExportSizeLimitTests {
    private func manager(_ directory: URL) -> SyncManager {
        SyncManager(
            sessionStore: SessionStore(directory: directory),
            memoryStore: MemoryStore(directory: directory),
            skillStore: SkillStore(skillsRoot: directory.appendingPathComponent("skills", isDirectory: true)),
            settingsStore: SettingsStore(directory: directory),
            deviceName: "SizeLimitTestMac"
        )
    }

    @Test func oversizedPlaintextExportIsRefusedAndExistingFileKept() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MinisCore-ExportLimit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = manager(directory)
        try source.sessionStore.createSession(id: "big-session", title: "big")
        let chunk = String(repeating: "x", count: 4 * 1024 * 1024)
        for _ in 0..<17 {
            try source.sessionStore.saveMessage(LLMMessage(role: .user, content: chunk), sessionID: "big-session")
        }
        let target = directory.appendingPathComponent("backup.minissync")
        let previous = Data("previous backup".utf8)
        try previous.write(to: target)
        source.markDirty(.sessions)

        #expect(throws: SyncProtectionError.resourceLimit) {
            try source.exportSnapshotFile(scopes: [.sessions], to: target)
        }
        #expect(try Data(contentsOf: target) == previous)
        // Nothing was written, so the change still counts as not yet exported.
        #expect(source.dirtyScopes.contains(.sessions))
    }

    @Test func successfulPlaintextExportConsumesDirtyMark() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MinisCore-ExportDirty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = manager(directory)
        try source.sessionStore.createSession(id: "small-session", title: "small")
        source.markDirty(.sessions)
        try source.exportSnapshotFile(scopes: [.sessions], to: directory.appendingPathComponent("backup.minissync"))
        #expect(!source.dirtyScopes.contains(.sessions))
    }

    @Test func plaintextExportUnderLimitStillImports() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MinisCore-ExportLimitOK-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceDirectory = directory.appendingPathComponent("src", isDirectory: true)
        let destinationDirectory = directory.appendingPathComponent("dst", isDirectory: true)
        for item in [sourceDirectory, destinationDirectory] {
            try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        }
        let source = manager(sourceDirectory)
        try source.sessionStore.createSession(id: "small-session", title: "small")
        let target = directory.appendingPathComponent("backup.minissync")
        try source.exportSnapshotFile(scopes: [.sessions], to: target)

        let destination = manager(destinationDirectory)
        _ = try destination.importSnapshotFile(from: target, restoring: [.sessions])
        #expect(destination.sessionStore.loadSession(id: "small-session")?.title == "small")
    }
}
