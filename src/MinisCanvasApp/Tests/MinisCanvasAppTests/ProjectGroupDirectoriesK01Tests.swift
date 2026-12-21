import Foundation
import Testing
@testable import MinisCanvasApp

/// K01：项目 ID 就是项目名。两个不同目录的同名项目会合成一组，
/// 组头“新建会话”不能只拿组里第一条会话的目录，要能看出目录不唯一。
@MainActor
struct ProjectGroupDirectoriesK01Tests {
    @Test func sameNamedProjectsInDifferentFoldersExposeBothDirectories() throws {
        let chat = ChatStore()
        chat.newSession(projectID: "demo", projectName: "demo", workingDirectory: "/tmp/k01-a/demo")
        chat.newSession(projectID: "demo", projectName: "demo", workingDirectory: "/tmp/k01-b/demo")
        let group = try #require(chat.sessionGroups.first { $0.kind == .project("demo") })
        #expect(group.items.count == 2)
        #expect(Set(group.workingDirectories) == ["/tmp/k01-a/demo", "/tmp/k01-b/demo"])
    }
}
