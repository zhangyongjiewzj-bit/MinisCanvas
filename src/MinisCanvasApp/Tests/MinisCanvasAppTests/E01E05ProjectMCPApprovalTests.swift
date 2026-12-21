import Foundation
import Testing
import MinisCore
@testable import MinisCanvasApp

@Suite("E01/E05 项目 MCP 批准与撤销")
@MainActor
struct E01E05ProjectMCPApprovalTests {
    private struct Fixture {
        let center: SettingsCenter
        let store: MCPProjectConfigStore
        let root: URL
        let directory: URL
    }

    private func fixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("E01E05-\(UUID().uuidString)", isDirectory: true)
        let root = directory.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let state = directory.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        let center = SettingsCenter(
            settingsStore: SettingsStore(directory: state),
            envStore: EnvVarStore(directory: state),
            memoryStore: MemoryStore(directory: state),
            sessionStore: SessionStore(directory: state),
            logManager: LogManager(directory: state, ringCapacity: 50),
            mcpManager: MCPServerManager(fileURL: state.appendingPathComponent("mcps.json")))
        return Fixture(center: center, store: MCPProjectConfigStore(directory: state), root: root, directory: directory)
    }

    private func writeConfig(_ names: [String], to root: URL, marker: String = "") throws {
        let servers = names.map { "\"\($0)\": {\"command\": \"/usr/bin/true\", \"args\": [\"\($0)\(marker)\"]}" }
        let text = "{\"mcpServers\": {\(servers.joined(separator: ","))}}"
        try Data(text.utf8).write(to: root.appendingPathComponent(".mcp.json"), options: .atomic)
    }

    @Test func revokeDisablesEveryImportedServerEvenLocallyEditedOrRemovedFromFile() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try writeConfig(["alpha", "beta"], to: f.root)
        let snap = f.store.snapshot(projectRoot: f.root)
        let hash = try #require(snap.contentHash)
        #expect(snap.allServers.count == 2)
        let root = URL(fileURLWithPath: snap.projectRoot, isDirectory: true)
        #expect(f.center.approveProjectMCP(projectRoot: root, expectedHash: hash, toImport: snap.allServers,
            allServers: snap.allServers, store: f.store) == .approved(importedCount: 2))
        let ids = snap.allServers.map(\.id)
        for id in ids { #expect(f.center.setMCPServerAuthorized(id: id, authorized: true)) }
        // 用户在本地改过第一个服务器并重新授权；文件随后删掉了第二个条目。
        var edited = try #require(f.center.mcpServers.first { $0.id == ids[0] })
        edited.args.append("--local-edit")
        #expect(f.center.addMCPServer(edited))
        #expect(f.center.setMCPServerAuthorized(id: ids[0], authorized: true))
        try writeConfig([snap.allServers[0].name], to: f.root)
        #expect(ids.allSatisfy { f.center.isMCPServerAuthorized(id: $0) })

        let result = f.center.revokeProjectMCP(projectRoot: root, store: f.store)
        #expect(result.trustError == nil)
        #expect(result.failed.isEmpty)
        #expect(result.disabled.count == 2)
        for id in ids {
            #expect(f.center.mcpServers.first { $0.id == id }?.enabled == false, "\(id) 必须被停用")
            #expect(!f.center.isMCPServerAuthorized(id: id), "\(id) 的授权必须撤销")
        }
        #expect(f.store.trustedServerIDs(projectRoot: root).isEmpty)
    }

    @Test func approvalRefusesBeforeImportWhenFileChangedAfterReview() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try writeConfig(["alpha"], to: f.root)
        let snap = f.store.snapshot(projectRoot: f.root)
        let hash = try #require(snap.contentHash)
        let root = URL(fileURLWithPath: snap.projectRoot, isDirectory: true)
        var existing = try #require(snap.allServers.first)
        existing.args = ["user-own"]
        #expect(f.center.addMCPServer(existing))
        try writeConfig(["alpha"], to: f.root, marker: "-changed")
        let result = f.center.approveProjectMCP(projectRoot: root, expectedHash: hash, toImport: snap.allServers,
            allServers: snap.allServers, store: f.store)
        guard case .failed = result else { Issue.record("文件审阅后变了，批准必须失败"); return }
        #expect(f.center.mcpServers.first { $0.id == existing.id }?.args == ["user-own"], "用户自己的服务器不得被旧快照覆盖")
        #expect(f.store.trustedServerIDs(projectRoot: root).isEmpty)
    }

    @Test func importIsRolledBackWhenTheTrustRecordCannotBeWritten() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try writeConfig(["alpha", "beta"], to: f.root)
        let snap = f.store.snapshot(projectRoot: f.root)
        let hash = try #require(snap.contentHash)
        let root = URL(fileURLWithPath: snap.projectRoot, isDirectory: true)
        var existing = snap.allServers[0]
        existing.args = ["user-own"]
        #expect(f.center.addMCPServer(existing))
        // 让信任文件的位置是一个目录，写批准记录必然失败。
        let trustPath = f.center.mcpManager.fileURL.deletingLastPathComponent()
            .appendingPathComponent(MCPProjectConfigStore.trustFileName)
        try FileManager.default.createDirectory(at: trustPath, withIntermediateDirectories: true)

        let result = f.center.approveProjectMCP(projectRoot: root, expectedHash: hash, toImport: snap.allServers,
            allServers: snap.allServers, store: f.store)
        guard case .failed = result else { Issue.record("写批准记录失败，批准必须失败"); return }
        #expect(f.center.mcpServers.first { $0.id == existing.id }?.args == ["user-own"], "被覆盖的服务器要恢复旧配置")
        #expect(f.center.mcpServers.first { $0.id == snap.allServers[1].id } == nil, "本次新增的服务器要撤回")
    }
}
