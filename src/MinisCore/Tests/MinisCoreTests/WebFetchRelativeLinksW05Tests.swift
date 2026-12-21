import Foundation
import Testing
@testable import MinisCore

/// W05：抓回来的网页里的相对链接，要按页面最终地址解析成绝对地址，模型才能照着继续读。
@Suite("web_fetch 相对链接 W05")
struct WebFetchRelativeLinksW05Tests {
    private func transport(_ pages: [String: (status: Int, headers: [String: String], body: String)]) -> WebFetchTransport {
        WebFetchTransport(allowedDomains: ["example.test"], load: { url in
            guard let page = pages[url.absoluteString] else { throw WebFetchError.invalidResponse }
            return WebFetchHop(
                response: HTTPURLResponse(url: url, statusCode: page.status, httpVersion: "HTTP/1.1",
                                          headerFields: page.headers)!,
                body: Data(page.body.utf8))
        })
    }

    @Test func relativeLinksBecomeAbsoluteAgainstTheFinalPageURL() async throws {
        let html = """
        <html><body>
        <a href="/doc">root</a> <a href="next.html">sibling</a> <a href="../up">up</a>
        <a href="//cdn.example.test/x">proto</a> <a href="https://other.test/abs">abs</a>
        <a href="mailto:a@b.test">mail</a> <a href="javascript:void(0)">js</a> <a href="#top">frag</a>
        </body></html>
        """
        let fetcher = transport([
            "https://example.test/start": (302, ["Location": "/dir/page"], ""),
            "https://example.test/dir/page": (200, ["Content-Type": "text/html; charset=utf-8"], html)
        ])
        let text = try await fetcher.fetch(URL(string: "https://example.test/start")!)
        #expect(text.contains("[root](https://example.test/doc)"))
        #expect(text.contains("[sibling](https://example.test/dir/next.html)"))
        #expect(text.contains("[up](https://example.test/up)"))
        #expect(text.contains("[proto](https://cdn.example.test/x)"))
        #expect(text.contains("[abs](https://other.test/abs)"))
        #expect(text.contains("[mail](mailto:a@b.test)"))
        #expect(!text.contains("[js]("))
        #expect(!text.contains("[frag]("))
    }

    @Test func baseElementIsHonoured() async throws {
        let html = "<html><head><base href=\"https://example.test/base/\"></head><body><a href=\"rel\">r</a></body></html>"
        let fetcher = transport(["https://example.test/p": (200, ["Content-Type": "text/html"], html)])
        let text = try await fetcher.fetch(URL(string: "https://example.test/p")!)
        #expect(text.contains("[r](https://example.test/base/rel)"))
    }
}
