import WebKit
import XCTest
@testable import ChatDock

@MainActor
final class PageOptionsTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.close() }
        windows.removeAll()
    }

    private final class Recorder: NSObject, WKScriptMessageHandler {
        var bodies: [[String: Any]] = []
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            bodies.append(message.body as? [String: Any] ?? [:])
        }
    }

    private func makeWebView(_ scripts: [WKUserScript], recorder: Recorder? = nil) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        scripts.forEach(config.userContentController.addUserScript)
        if let recorder { config.userContentController.add(recorder, contentWorld: .page, name: "chatdock") }
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFrontRegardless()
        windows.append(window)
        return webView
    }

    private func load(_ webView: WKWebView, _ html: String) async {
        webView.loadHTMLString(html, baseURL: URL(string: "https://chat.zalo.me/")!)
        for _ in 0..<100 {
            try? await Task.sleep(for: .milliseconds(30))
            let state = try? await webView.evaluateJavaScript("location.href + ' ' + document.readyState") as? String
            if state == "https://chat.zalo.me/ complete" { break }
        }
    }

    func testUserStyleAppliesAndUpdatesLive() async throws {
        let webView = makeWebView([WKUserScript(
            source: Scripts.userStyle("#x { color: rgb(255, 0, 0) }"), injectionTime: .atDocumentStart,
            forMainFrameOnly: true, in: .defaultClient
        )])
        await load(webView, "<p id=x>hi</p>")
        let probe = "getComputedStyle(document.getElementById('x')).color"
        var color = try await webView.evaluateJavaScript(probe) as? String
        XCTAssertEqual(color, "rgb(255, 0, 0)")
        _ = try await webView.evaluateJavaScript(Scripts.applyStyleCall("#x { color: rgb(0, 0, 255) }"), in: nil, contentWorld: .defaultClient)
        color = try await webView.evaluateJavaScript(probe) as? String
        XCTAssertEqual(color, "rgb(0, 0, 255)")
        _ = try await webView.evaluateJavaScript(Scripts.applyStyleCall(""), in: nil, contentWorld: .defaultClient)
        let left = try await webView.evaluateJavaScript("document.getElementById('__chatdock_user_style') === null") as? Bool
        XCTAssertEqual(left, true)
    }

    func testMuteKeepsMediaMutedAndCanBeLifted() async throws {
        let webView = makeWebView([WKUserScript(
            source: Scripts.muteAudio(true), injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page
        )])
        await load(webView, "<audio id=a></audio>")
        let first = try await webView.evaluateJavaScript("""
            const a = document.getElementById('a'); a.muted = false; a.play().catch(() => {});
            const ctx = new AudioContext();
            String(a.muted) + ',' + (ctx instanceof AudioContext)
            """) as? String
        XCTAssertEqual(first, "true,true")
        _ = try await webView.evaluateJavaScript(Scripts.muteCall(false), in: nil, contentWorld: .page)
        let lifted = try await webView.evaluateJavaScript("String(document.getElementById('a').muted)") as? String
        XCTAssertEqual(lifted, "false", "the page's own choice comes back")
        _ = try await webView.evaluateJavaScript(Scripts.muteCall(true), in: nil, contentWorld: .page)
        let again = try await webView.evaluateJavaScript("String(document.getElementById('a').muted)") as? String
        XCTAssertEqual(again, "true")
    }

    func testShimSendsBlobIconsAsDataURLs() async throws {
        let recorder = Recorder()
        let webView = makeWebView([WKUserScript(
            source: Scripts.pageShim, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page
        )], recorder: recorder)
        await load(webView, "<p>x</p>")
        // 1x1 red PNG.
        _ = try await webView.evaluateJavaScript("""
            const bytes = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=='), (c) => c.charCodeAt(0));
            const url = URL.createObjectURL(new Blob([bytes], { type: 'image/png' }));
            new Notification('Lan', { body: 'hi', icon: url });
            new Notification('Bình', { body: 'yo', icon: 'https://cdn.example/a.png' });
            0
            """)
        for _ in 0..<60 where recorder.bodies.filter({ $0["type"] as? String == "notify" }).count < 2 {
            try await Task.sleep(for: .milliseconds(50))
        }
        let notes = recorder.bodies.filter { $0["type"] as? String == "notify" }
        let lan = try XCTUnwrap(notes.first { $0["title"] as? String == "Lan" })
        let icon = try XCTUnwrap(lan["icon"] as? String)
        XCTAssertTrue(icon.hasPrefix("data:image/png;base64,"), icon)
        let data = try XCTUnwrap(SenderPicture.decodeDataURL(icon))
        let thumb = try XCTUnwrap(SenderPicture.thumbnail(data))
        XCTAssertEqual(NSBitmapImageRep(data: thumb)?.pixelsWide, Int(SenderPicture.side))
        XCTAssertEqual(notes.first { $0["title"] as? String == "Bình" }?["icon"] as? String, "https://cdn.example/a.png")
    }

    func testSenderPictureRules() async {
        XCTAssertNil(SenderPicture.decodeDataURL("data:text/html;base64,PGI+"))
        XCTAssertNil(SenderPicture.decodeDataURL("data:image/png,raw"))
        let none = await SenderPicture.load("https://127.0.0.1:1/a.png", allowNetwork: false)
        XCTAssertNil(none, "no network for proxied accounts")
        let empty = await SenderPicture.load("", allowNetwork: true)
        XCTAssertNil(empty)
    }
}

final class AccountOptionsTests: XCTestCase {
    func testOldAccountGetsDefaultOptions() throws {
        let json = #"{"id":"B293574B-FC61-46B1-A2ED-64905D1BC1DE","serviceID":"telegram","name":"Telegram"}"#
        let account = try JSONDecoder().decode(Account.self, from: Data(json.utf8))
        XCTAssertNil(account.color)
        XCTAssertEqual(account.note, "")
        XCTAssertEqual(account.appearance, .system)
        XCTAssertFalse(account.invertColors || account.blurContent || account.muteAudio || account.hidePreview)
        XCTAssertEqual(account.sound, NotificationSounds.standard)
        XCTAssertEqual(account.pageCSS, "")

        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(settings.inboxSaveText)
        XCTAssertTrue(settings.showSenderPictures)
    }

    func testPageCSSCombinesOptions() throws {
        var account = Account(serviceID: "zalo", name: "Z")
        account.invertColors = true
        account.blurContent = true
        account.customCSS = "  .ad { display: none }  "
        let css = account.pageCSS
        XCTAssertTrue(css.contains("invert(1)"))
        XCTAssertTrue(css.contains("blur("))
        XCTAssertTrue(css.hasSuffix(".ad { display: none }"))
        account.color = .teal
        account.sound = "Glass"
        XCTAssertEqual(try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(account)), account)
        XCTAssertFalse(account.needsNewSession(comparedTo: Account(id: account.id, serviceID: "zalo", name: "Z")))
        for name in NotificationSounds.system { XCTAssertNotNil(NSSound(named: name), name) }
    }

    func testInboxPicturesAndDeleteRead() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = InboxStore(url: url)
        let account = UUID()
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        store.insert(accountID: account, serviceID: "zalo", title: "Lan", body: "a", notificationID: "1", isRead: true, picture: png)
        store.insert(accountID: account, serviceID: "zalo", title: "Bình", body: "b", notificationID: "2", isRead: false)
        let all = store.list(search: "", unreadOnly: false)
        XCTAssertEqual(all.first { $0.title == "Lan" }?.picture, png)
        XCTAssertNil(all.first { $0.title == "Bình" }?.picture)
        store.deleteRead()
        XCTAssertEqual(store.list(search: "", unreadOnly: false).map(\.title), ["Bình"])

        // A database from before the picture column still opens and gains it.
        let reopened = InboxStore(url: url)
        XCTAssertEqual(reopened.list(search: "binh", unreadOnly: false).count, 1)
    }

    func testOldInboxDatabaseIsMigrated() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-old-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [url.path, """
            CREATE TABLE entries (id INTEGER PRIMARY KEY AUTOINCREMENT, account_id TEXT NOT NULL, service_id TEXT NOT NULL,
              time REAL NOT NULL, title TEXT NOT NULL DEFAULT '', body TEXT NOT NULL DEFAULT '', folded TEXT NOT NULL DEFAULT '',
              notification_id TEXT NOT NULL DEFAULT '', is_read INTEGER NOT NULL DEFAULT 0);
            INSERT INTO entries (account_id, service_id, time, title, body, folded) VALUES ('\(UUID().uuidString)', 'zalo', 1, 'Cũ', '', 'cu');
            """]
        try process.run()
        process.waitUntilExit()
        let store = InboxStore(url: url)
        XCTAssertEqual(store.list(search: "", unreadOnly: false).map(\.title), ["Cũ"])
        store.insert(accountID: UUID(), serviceID: "zalo", title: "Mới", body: "", notificationID: "", isRead: false, picture: Data([1]))
        XCTAssertEqual(store.list(search: "", unreadOnly: false).first?.picture, Data([1]))
    }

    func testGroupByDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        func at(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2024, month: 6, day: day, hour: hour))!
        }
        func entry(_ id: Int64, _ time: Date) -> InboxEntry {
            InboxEntry(id: id, accountID: UUID(), serviceID: "zalo", time: time, title: "\(id)", body: "", notificationID: "", isRead: false)
        }
        let groups = InboxView.groupByDay([entry(1, at(5, 23)), entry(2, at(5, 1)), entry(3, at(4, 22)), entry(4, at(1, 9))], calendar: calendar)
        XCTAssertEqual(groups.map { $0.entries.map(\.id) }, [[1, 2], [3], [4]])
        let now = at(5, 12)
        XCTAssertEqual(InboxView.dayTitle(groups[0].day, now: now, calendar: calendar), "Hôm nay")
        XCTAssertEqual(InboxView.dayTitle(groups[1].day, now: now, calendar: calendar), "Hôm qua")
        let older = InboxView.dayTitle(groups[2].day, now: now, calendar: calendar)
        XCTAssertTrue(older.contains("2024") && older.first?.isUppercase == true, older)
    }
}
