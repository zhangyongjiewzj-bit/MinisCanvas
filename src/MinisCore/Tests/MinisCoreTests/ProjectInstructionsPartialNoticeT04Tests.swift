import Foundation
import Testing
@testable import MinisCore

/// T04：部分指令文件加载了、部分没加载时，模型会收到一行说明，用户却什么都看不到。
struct ProjectInstructionsPartialNoticeT04Tests {
    private func root() throws -> URL {
        guard let paths = try FormalTestIsolationPaths.resolveCurrentProcess() else {
            throw FormalTestIsolationPaths.IsolationError.missingContract
        }
        let root = paths.rootDirectory.appendingPathComponent("T04-synthetic-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func partiallyLoadedInstructionsProduceUserNotice() throws {
        let root = try root()
        let home = try self.root()
        let block = String(repeating: "x", count: TrustedProjectInstructions.maxBytes - 16)
        // Three 64 KB files plus a truncated import use up the 200 KB total, so the last
        // import (an existing file) no longer fits and is reported as skipped.
        let files = [
            "AGENTS.md": "AGENTS\n" + block, "CLAUDE.md": "CLAUDE\n" + block, ".claude/CLAUDE.md": "NESTED\n" + block,
            "CLAUDE.local.md": "@extra.md\nlocal", "extra.md": "@extra2.md\n" + block, "extra2.md": "extra2",
        ]
        for (name, text) in files {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let report = try TrustedProjectInstructions.loadReport(atTrustedRoot: root, userHome: home)
        #expect(report.snapshot != nil)
        #expect(!report.skipped.isEmpty)
        #expect(report.unavailableReason == nil)
        let notice = try #require(report.partialNotice)
        #expect(notice.contains("部分项目指令文件没能加载"))
    }
}
