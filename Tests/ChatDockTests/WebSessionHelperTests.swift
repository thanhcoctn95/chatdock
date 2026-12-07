import XCTest
@testable import ChatDock

final class WebSessionHelperTests: XCTestCase {
    private let zalo = ["zalo.me", "zadn.vn"]

    func testOnlyTheServiceMainFrameIsTrusted() {
        XCTAssertTrue(WebSession.trusts(isMainFrame: true, scheme: "https", host: "chat.zalo.me", domains: zalo))
        XCTAssertTrue(WebSession.trusts(isMainFrame: true, scheme: "HTTPS", host: "Zalo.me", domains: zalo))
        XCTAssertFalse(WebSession.trusts(isMainFrame: false, scheme: "https", host: "chat.zalo.me", domains: zalo))
        XCTAssertFalse(WebSession.trusts(isMainFrame: true, scheme: "https", host: "ads.example.com", domains: zalo))
        XCTAssertFalse(WebSession.trusts(isMainFrame: true, scheme: "https", host: "evilzalo.me", domains: zalo))
        XCTAssertFalse(WebSession.trusts(isMainFrame: true, scheme: "https", host: "zalo.me.evil.com", domains: zalo))
        XCTAssertFalse(WebSession.trusts(isMainFrame: true, scheme: "file", host: "", domains: zalo))
        XCTAssertFalse(WebSession.trusts(isMainFrame: true, scheme: "https", host: "", domains: []))
    }

    func testSchemes() {
        XCTAssertTrue(WebSession.isWebScheme(URL(string: "https://a.b")!))
        XCTAssertFalse(WebSession.isWebScheme(URL(string: "zalo://chat")!))
        XCTAssertTrue(WebSession.isInternalScheme(URL(string: "about:blank")!))
        XCTAssertTrue(WebSession.isInternalScheme(URL(string: "blob:https://a.b/1")!))
        for blocked in ["file:///etc/hosts", "x-apple.systempreferences:com.apple.x", "javascript:alert(1)"] {
            XCTAssertTrue(WebSession.isBlockedScheme(URL(string: blocked)!), blocked)
        }
        XCTAssertFalse(WebSession.isBlockedScheme(URL(string: "mailto:a@b.c")!))
        XCTAssertFalse(WebSession.isBlockedScheme(URL(string: "tel:0123")!))
    }

    func testUnwrapsFacebookRedirects() {
        let wrapped = URL(string: "https://l.facebook.com/l.php?u=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1&h=x")!
        XCTAssertEqual(WebSession.unwrapRedirect(wrapped), URL(string: "https://example.com/a?b=1"))
        XCTAssertNil(WebSession.unwrapRedirect(URL(string: "https://l.facebook.com/l.php?u=javascript%3Aalert(1)")!))
        XCTAssertNil(WebSession.unwrapRedirect(URL(string: "https://www.facebook.com/l.php?u=https%3A%2F%2Fa.b")!))
    }

    func testLooksLikeFile() {
        XCTAssertTrue(WebSession.looksLikeFile(URL(string: "https://cdn.example.com/a/bao-cao.PDF")!))
        XCTAssertTrue(WebSession.looksLikeFile(URL(string: "https://example.com/get?id=3&dl=1")!))
        XCTAssertTrue(WebSession.looksLikeFile(URL(string: "https://example.com/get?download=true")!))
        XCTAssertTrue(WebSession.looksLikeFile(URL(string: "https://example.com/x?response-content-disposition=attachment%3B%20f")!))
        XCTAssertFalse(WebSession.looksLikeFile(URL(string: "https://example.com/chat/photo.jpg")!), "pictures open, not download")
        XCTAssertFalse(WebSession.looksLikeFile(URL(string: "https://example.com/page.html")!))
        XCTAssertFalse(WebSession.looksLikeFile(URL(string: "https://example.com/download")!))
        XCTAssertFalse(WebSession.looksLikeFile(URL(string: "zalo://file.pdf")!))
    }

    func testDownloadNamesAreSanitizedAndUnique() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chatdock-dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        XCTAssertEqual(WebSession.uniqueDownloadURL(for: "../../a/b.txt", in: folder).lastPathComponent, "-..-a-b.txt")
        XCTAssertEqual(WebSession.uniqueDownloadURL(for: "  ..  ", in: folder).lastPathComponent, "download")
        let first = WebSession.uniqueDownloadURL(for: "báo cáo.pdf", in: folder)
        XCTAssertEqual(first.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
        try Data().write(to: first)
        XCTAssertEqual(WebSession.uniqueDownloadURL(for: "báo cáo.pdf", in: folder).lastPathComponent, "báo cáo (1).pdf")
    }

    func testOldProfilesDecodeWithNewDefaults() throws {
        let id = UUID()
        let json = """
            {"accounts":[{"id":"\(id.uuidString)","serviceID":"zalo","name":"Zalo"}],"settings":{"playSound":false}}
            """
        let profile = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.accounts.first?.mediaAccess, .ask)
        XCTAssertEqual(profile.accounts.first?.sleepPolicy, .alwaysAwake)
        XCTAssertEqual(profile.settings.playSound, false)
        XCTAssertEqual(profile.settings.askDownloadLocation, false)
        XCTAssertEqual(profile.pendingStoreRemovals, [])

        var updated = profile
        updated.pendingStoreRemovals = [id]
        updated.accounts[0].mediaAccess = .deny
        let round = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(updated))
        XCTAssertEqual(round.pendingStoreRemovals, [id])
        XCTAssertEqual(round.accounts.first?.mediaAccess, .deny)
    }
}
