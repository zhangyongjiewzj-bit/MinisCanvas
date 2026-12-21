import Foundation
import Testing
@testable import MinisCanvasApp

/// K02：搜索同时命中消息正文时，侧栏只画消息结果，标题或日期命中的会话就消失了。
@MainActor
struct SidebarSearchTitleMatchesK02Tests {
    @Test func titleMatchesStayVisibleBesideMessageHits() throws {
        let chat = ChatStore()
        let titleOnly = chat.applyNewSession(title: "k02 周报")
        let messageHit = chat.applyNewSession(title: "k02 周报 草稿")
        chat.searchText = "k02 周报"
        let matches = SessionSidebarSearchSections.sessionMatches(
            groups: chat.sessionGroups, excludingMessageHitsIn: [messageHit])
        #expect(matches.map(\.session.id) == [titleOnly])
    }
}
