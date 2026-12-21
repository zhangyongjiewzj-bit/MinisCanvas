import Foundation
import Testing
@testable import MinisCanvasApp

@Suite("D02 外部文档保存不得静默覆盖其他程序的新内容")
struct D02ExternalDocumentOverwriteTests {
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("d02-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func text(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    @Test func saveRefusesWhenAnotherProgramChangedTheFileAfterOpen() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sessionID = UUID()
        let sourceURL = directory.appendingPathComponent("外部稿.md")
        try Data("A 打开时".utf8).write(to: sourceURL, options: .atomic)
        let store = SessionDocumentStore(directory: directory)
        let tab = try store.openDocument(sessionID: sessionID, fileURL: sourceURL)
        _ = try store.updateText(sessionID: sessionID, tabID: tab.id, text: "B 用户草稿")
        try Data("C 别的程序写入".utf8).write(to: sourceURL, options: .atomic)

        var thrown: Error?
        do { _ = try store.save(sessionID: sessionID, tabID: tab.id) } catch { thrown = error }
        #expect(thrown != nil, "外部文件已被改写，保存必须拒绝")
        if case .externallyModified? = thrown as? SessionDocumentStoreError {} else {
            Issue.record("expected externallyModified, got \(String(describing: thrown))")
        }
        #expect(try text(sourceURL) == "C 别的程序写入", "别的程序的内容不得被覆盖")
        let kept = try #require(store.tab(sessionID: sessionID, tabID: tab.id))
        #expect(kept.text == "B 用户草稿")
        #expect(kept.isDirty, "草稿必须保留为未保存")
    }

    @Test func closeWithSaveRefusesAndKeepsTheTabWhenFileChangedExternally() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sessionID = UUID()
        let sourceURL = directory.appendingPathComponent("外部稿.md")
        try Data("A".utf8).write(to: sourceURL, options: .atomic)
        let store = SessionDocumentStore(directory: directory)
        let tab = try store.openDocument(sessionID: sessionID, fileURL: sourceURL)
        _ = try store.updateText(sessionID: sessionID, tabID: tab.id, text: "B")
        try Data("C".utf8).write(to: sourceURL, options: .atomic)

        var thrown: Error?
        do { _ = try store.closeTab(sessionID: sessionID, tabID: tab.id, decision: .save) } catch { thrown = error }
        #expect(thrown != nil)
        if case .externallyModified? = thrown as? SessionDocumentStoreError {} else {
            Issue.record("expected externallyModified, got \(String(describing: thrown))")
        }
        #expect(try text(sourceURL) == "C")
        #expect(store.tab(sessionID: sessionID, tabID: tab.id)?.text == "B", "关闭保存失败时 Tab 与草稿必须还在")
    }

    @Test func saveStillWorksWhenNobodyElseTouchedTheFile() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sessionID = UUID()
        let sourceURL = directory.appendingPathComponent("外部稿.md")
        try Data("A".utf8).write(to: sourceURL, options: .atomic)
        let store = SessionDocumentStore(directory: directory)
        let tab = try store.openDocument(sessionID: sessionID, fileURL: sourceURL)
        _ = try store.updateText(sessionID: sessionID, tabID: tab.id, text: "B")
        _ = try store.save(sessionID: sessionID, tabID: tab.id)
        #expect(try text(sourceURL) == "B")
        _ = try store.updateText(sessionID: sessionID, tabID: tab.id, text: "B2")
        _ = try store.save(sessionID: sessionID, tabID: tab.id)
        #expect(try text(sourceURL) == "B2", "自己保存后指纹要更新，连续保存不应误报冲突")
    }
}
