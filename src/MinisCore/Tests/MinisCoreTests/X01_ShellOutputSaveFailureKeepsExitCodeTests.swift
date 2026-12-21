import Foundation
import Testing
@testable import MinisCore

/// X01：命令已经执行，完整输出落盘失败时，不能把命令结果报成工具失败；
/// 要保留真实退出码，退回截断的内联输出并说明。
@Suite("X01 输出落盘失败保留退出码")
struct X01_ShellOutputSaveFailureKeepsExitCodeTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func parse(_ raw: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
    }

    @Test func missingSessionScopeKeepsNonZeroExitCode() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let executor = BuiltinToolExecutor(allowedRoot: root)
        let raw = try ToolOutputArtifactSessionScope.$current.withValue(nil) {
            try executor.shellResult(command: "make", exitCode: 7,
                stdout: "", stderr: String(repeating: "e", count: 40_000))
        }
        let object = try parse(raw)
        #expect(object["exit_code"] as? Int == 7)
        #expect((object["stderr"] as? String)?.count == 30_000)
        #expect(object["output_saved"] as? Bool == false)
        #expect((object["note"] as? String)?.contains("命令已执行") == true)
    }

    @Test func unwritableSessionDirectoryKeepsExitCode() throws {
        let root = try makeRoot()
        let storageRoot = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: storageRoot) }
        // A plain file blocks the private output directory, so persisting must fail.
        try Data("not a directory".utf8).write(to: storageRoot.appendingPathComponent("tool-output"))
        let executor = BuiltinToolExecutor(allowedRoot: root)
        let session = ToolOutputArtifactSessionScope(sessionStorageRoot: storageRoot, sessionID: UUID())
        let raw = try ToolOutputArtifactSessionScope.$current.withValue(session) {
            try executor.shellResult(command: "make", exitCode: 2,
                stdout: String(repeating: "o", count: 31_000), stderr: "boom")
        }
        let object = try parse(raw)
        #expect(object["exit_code"] as? Int == 2)
        #expect(object["stderr"] as? String == "boom")
        #expect((object["stdout"] as? String)?.count == 30_000)
        #expect(object["output_saved"] as? Bool == false)
    }

    @Test func smallOutputHasNoNote() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let executor = BuiltinToolExecutor(allowedRoot: root)
        let raw = try executor.shellResult(command: "echo hi", exitCode: 0, stdout: "hi", stderr: "")
        let object = try parse(raw)
        #expect(object["output_saved"] == nil)
        #expect(object["note"] == nil)
    }
}
