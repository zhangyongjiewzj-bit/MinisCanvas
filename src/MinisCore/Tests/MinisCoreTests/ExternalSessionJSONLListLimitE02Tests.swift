import Foundation
import Testing
@testable import MinisCore

/// E02：外部会话目录超过数量或大小上限时，列表返回能列出的部分并说明，不再整体失败。
@Suite("外部会话列表上限 E02")
struct ExternalSessionJSONLListLimitE02Tests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MinisCore-E02-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func line(_ id: String) -> String {
        "{\"type\":\"user\",\"sessionId\":\"\(id)\",\"cwd\":\"/synthetic/project\",\"version\":\"2.1.0\",\"timestamp\":\"2026-10-01T00:00:00Z\",\"message\":{\"role\":\"user\",\"content\":\"hi\"}}\n"
    }

    @discardableResult
    private static func writeSessions(_ count: Int, in root: URL) throws -> [String] {
        let project = root.appendingPathComponent("-synthetic-project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        var ids: [String] = []
        for index in 0..<count {
            let id = UUID().uuidString.lowercased()
            let url = project.appendingPathComponent("\(id).jsonl")
            try Data(line(id).utf8).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))], ofItemAtPath: url.path)
            ids.append(id)
        }
        return ids
    }

    private static func adapter(_ root: URL) async throws
        -> (ExternalSessionClaudeCodeReadAdapter, ExternalSessionReadGrantV1, ExternalSessionSourceID) {
        let source = ExternalSessionSourceID(rawValue: "e02-claude")
        let profile = ExternalSessionProfileID(rawValue: "e02-profile")
        let ledger = ExternalSessionAuthorizationLedgerV1()
        let adapter = ExternalSessionClaudeCodeReadAdapter(sourceID: source, profileID: profile,
            hostID: "synthetic-host", rootURL: root, authorizationLedger: ledger, clock: { now })
        let grant = try await ledger.issueReadGrant(
            authorizationID: ExternalSessionAuthorizationID(rawValue: UUID().uuidString),
            sourceID: source, profileID: profile, target: .source(source), scopes: [.metadata, .messages],
            issuedAt: now.addingTimeInterval(-10), lifetime: 100)
        return (adapter, grant, source)
    }

    @Test func moreThan512SessionsListsNewest512WithNotice() async throws {
        let root = try Self.makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let ids = try Self.writeSessions(520, in: root)
        let (adapter, grant, source) = try await Self.adapter(root)
        var cursor = ExternalSessionCursorV1.beginning
        var total = 0
        var listed: Set<String> = []
        var notice: String?
        repeat {
            let page = try await adapter.listThreads(
                query: ExternalSessionThreadQueryV1(sourceID: source, cursor: cursor, limit: 50), readGrant: grant)
            total += page.threads.count
            listed.formUnion(page.threads.map(\.threadID.rawValue))
            notice = notice ?? page.truncationNotice
            cursor = page.nextCursor ?? .beginning
            if page.nextCursor == nil { break }
        } while true
        #expect(total == 512)
        #expect(notice?.contains("512") == true)
        // Newest 512 by modification time: the 8 oldest are the ones left out.
        #expect(listed == Set(ids.dropFirst(8)), "listed=\(listed.count)")
    }

    @Test func moreThan2048DirectoryEntriesDoesNotFailTheWholeList() async throws {
        let root = try Self.makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        try Self.writeSessions(2_100, in: root)
        let (adapter, grant, source) = try await Self.adapter(root)
        let page = try await adapter.listThreads(
            query: ExternalSessionThreadQueryV1(sourceID: source, limit: 50), readGrant: grant)
        #expect(page.threads.count == 50)
        #expect(page.truncationNotice != nil)
    }

    @Test func oversizedFileIsReportedNotSilentlySkipped() async throws {
        let root = try Self.makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let ids = try Self.writeSessions(2, in: root)
        let big = root.appendingPathComponent("-synthetic-project/\(ids[0]).jsonl")
        var data = Data(Self.line(ids[0]).utf8)
        data.append(Data(count: 8_400_000))
        try data.write(to: big)
        let (adapter, grant, source) = try await Self.adapter(root)
        let page = try await adapter.listThreads(
            query: ExternalSessionThreadQueryV1(sourceID: source, limit: 50), readGrant: grant)
        #expect(page.threads.count == 1)
        #expect(page.truncationNotice?.contains("8 MiB") == true)
    }

    @Test func locatingByIDIsNotBoundByTheListingEntryCap() async throws {
        let root = try Self.makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let ids = try Self.writeSessions(3_000, in: root)
        let (adapter, grant, source) = try await Self.adapter(root)
        for id in ids.prefix(12) {
            let page = try await adapter.read(request: ExternalSessionReadRequestV1(
                sourceID: source, threadID: ExternalSessionThreadID(rawValue: id), limit: 10), readGrant: grant)
            #expect(page.events.count == 1)
        }
    }
}
