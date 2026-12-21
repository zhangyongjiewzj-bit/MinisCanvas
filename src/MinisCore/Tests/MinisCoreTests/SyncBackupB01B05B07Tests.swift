import Foundation
import Testing
@testable import MinisCore

/// B05 坏会话文件不能被导出静默跳过；B01 多记忆范围的备份可按当前范围恢复；
/// B07 预演要列出将被替换或清空的供应商。
@Suite("备份恢复 B01/B05/B07", .serialized)
struct SyncBackupB01B05B07Tests {
    private struct Fixture {
        let root: URL
        let manager: SyncManager
        let providers: URL
        let keys: KeychainStore
        let env: EnvVarStore
        let suite: String
        let defaults: UserDefaults

        init(_ label: String) throws {
            let raw = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent("B0107-\(label)-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            root = raw.resolvingSymlinksInPath()
            let chat = root.appendingPathComponent("chat", isDirectory: true)
            let core = root.appendingPathComponent("core", isDirectory: true)
            providers = core.appendingPathComponent("providers", isDirectory: true)
            suite = "b0107.\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suite))
            keys = KeychainStore(backing: InMemoryKeychainBacking())
            env = EnvVarStore(directory: providers, keychain: keys)
            manager = SyncManager(
                sessionStore: SessionStore(directory: chat), memoryStore: MemoryStore(directory: chat),
                skillStore: SkillStore(skillsRoot: core.appendingPathComponent("skills", isDirectory: true)),
                settingsStore: SettingsStore(directory: core),
                providerConfigurationDirectory: providers,
                shortcutRecoveryTarget: ShortcutRecoveryTarget(defaults: defaults, suiteName: suite))
        }
        func close() { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        func saveProvider(_ name: String) -> Bool {
            env.saveProvider(name: name, credential: .replace("synthetic credential"),
                             baseURL: "https://example.invalid/v1", modelNames: ["m"],
                             protocolType: .openaiCompatible)
        }
    }

    @Test func b05ExportRefusesWhenTheSessionsDirectoryCannotBeListed() throws {
        let source = try Fixture("b05dir"); defer { source.close() }
        _ = try source.manager.sessionStore.createSession(id: "good-session", title: "good")
        let sessionsDirectory = source.root.appendingPathComponent("chat/sessions", isDirectory: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sessionsDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sessionsDirectory.path) }
        #expect(throws: SyncExportError.unreadableSessions(["sessions/"])) {
            try source.manager.exportSnapshot(scopes: [.sessions])
        }
    }

    @Test func b05ExportOfAStoreWithoutSessionsDirectoryIsEmptyNotRefused() throws {
        let source = try Fixture("b05none"); defer { source.close() }
        let sessionsDirectory = source.root.appendingPathComponent("chat/sessions", isDirectory: true)
        try? FileManager.default.removeItem(at: sessionsDirectory)
        #expect(source.manager.sessionStore.listSessionsReportingUnreadable().unreadable.isEmpty)
        _ = try source.manager.exportSnapshot(scopes: [.sessions])
    }

    @Test func b05ExportRefusesWhenASessionFileIsUnreadableAndLeavesItUntouched() throws {
        let source = try Fixture("b05"); defer { source.close() }
        _ = try source.manager.sessionStore.createSession(id: "good-session", title: "good")
        let sessionsDirectory = source.root.appendingPathComponent("chat/sessions", isDirectory: true)
        let bad = sessionsDirectory.appendingPathComponent("bad-session.json")
        let badBytes = Data("{ this is not a session".utf8)
        try badBytes.write(to: bad)
        #expect(throws: SyncExportError.unreadableSessions(["bad-session.json"])) {
            try source.manager.exportSnapshot(scopes: [.sessions])
        }
        #expect(try Data(contentsOf: bad) == badBytes)
        let target = source.root.appendingPathComponent("out.minissync")
        #expect(throws: SyncExportError.unreadableSessions(["bad-session.json"])) {
            try source.manager.exportSnapshotFile(scopes: [.sessions], to: target)
        }
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func b01MixedScopeBackupRestoresOnlyTheCurrentScopeAndDisclosesTheRest() throws {
        let source = try Fixture("b01-source"); defer { source.close() }
        let target = try Fixture("b01-target"); defer { target.close() }
        let scopeA = MemoryScope(sessionID: "b01-session-a", projectID: "b01-project")
        let scopeB = MemoryScope(sessionID: "b01-session-b", projectID: "b01-project")
        _ = try source.manager.memoryStore.addFact("source fact A", sourceSessionID: scopeA.sessionID, memoryScope: scopeA)
        _ = try source.manager.memoryStore.addFact("source fact B", sourceSessionID: scopeB.sessionID, memoryScope: scopeB)
        _ = try target.manager.memoryStore.addFact("target old A", sourceSessionID: scopeA.sessionID, memoryScope: scopeA)
        _ = try target.manager.memoryStore.addFact("target keep B", sourceSessionID: scopeB.sessionID, memoryScope: scopeB)
        let snapshot = try source.manager.exportSnapshot(scopes: [.memories])
        let importer = try SyncAtomicImport(manager: target.manager)
        let preview = try importer.preview(snapshot, selecting: [.memories], memoryScope: scopeA)
        let domain = try #require(preview.domains.first { $0.scope == .memories })
        #expect(domain.incomingCount == 1)
        #expect(domain.skippedForeignScopeCount == 1)
        _ = try importer.confirm(preview, snapshot: snapshot, confirmation: .init(preview: preview))
        // 导入提交后进程内的存储要求重新打开才能读，这里直接看磁盘上的记忆文件内容。
        let disk = try Self.allText(under: target.root.appendingPathComponent("chat", isDirectory: true))
        #expect(disk.contains("source fact A"))
        #expect(!disk.contains("target old A"))
        #expect(disk.contains("target keep B"))
        #expect(!disk.contains("source fact B"))
    }

    private static func allText(under root: URL) throws -> String {
        var text = ""
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        while let url = enumerator.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
               let data = try? Data(contentsOf: url) { text += String(decoding: data, as: UTF8.self) }
        }
        return text
    }

    @Test func b07PreviewListsProvidersThatWillBeReplacedOrCleared() throws {
        let source = try Fixture("b07-source"); defer { source.close() }
        let target = try Fixture("b07-target"); defer { target.close() }
        #expect(source.saveProvider("INCOMING07"))
        #expect(target.saveProvider("TARGET_ONE07"))
        #expect(target.saveProvider("TARGET_TWO07"))
        let attachment = try SettingsRecoveryAttachment(
            providers: source.env.providerRecoveryMetadata(), shortcutOverrides: [])
        let snapshot = try source.manager.exportSnapshot(scopes: [.settings], settingsRecovery: attachment)
        let plan = ShortcutRecoveryPlan(suiteName: target.suite, beforeData: nil, afterData: Data("shortcut".utf8))
        let importer = try SyncAtomicImport(manager: target.manager)
        let preview = try importer.preview(snapshot, selecting: [.settings], shortcutPlan: plan)
        let domain = try #require(preview.domains.first { $0.scope == .settings })
        #expect(domain.replacedProviderNames == ["TARGET_ONE07", "TARGET_TWO07"])
        #expect(domain.incomingProviderNames == ["INCOMING07"])

        let emptyAttachment = try SettingsRecoveryAttachment(providers: [], shortcutOverrides: [])
        let emptySnapshot = try source.manager.exportSnapshot(scopes: [.settings], settingsRecovery: emptyAttachment)
        let emptyPreview = try importer.preview(emptySnapshot, selecting: [.settings], shortcutPlan: plan)
        let emptyDomain = try #require(emptyPreview.domains.first { $0.scope == .settings })
        #expect(emptyDomain.replacedProviderNames == ["TARGET_ONE07", "TARGET_TWO07"])
        #expect(emptyDomain.incomingProviderNames.isEmpty)
    }
}
