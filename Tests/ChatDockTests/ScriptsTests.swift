import Network
import WebKit
import XCTest
@testable import ChatDock

/// Loads fixture pages into a real WKWebView with the same scripts the app injects.
@MainActor
final class ScriptsTests: XCTestCase {
    private final class Recorder: NSObject, WKScriptMessageHandler {
        var messages: [(handler: String, mainFrame: Bool, body: [String: Any])] = []

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            messages.append((message.name, message.frameInfo.isMainFrame, message.body as? [String: Any] ?? [:]))
        }

        func last(_ type: String) -> [String: Any]? {
            messages.last { $0.body["type"] as? String == type }?.body
        }
    }

    private func makeWebView(probe: UnreadProbe) -> (WKWebView, Recorder) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let controller = config.userContentController
        controller.addUserScript(WKUserScript(
            source: Scripts.pageShim, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page
        ))
        controller.addUserScript(WKUserScript(
            source: Scripts.probe(probe), injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        let recorder = Recorder()
        controller.add(recorder, contentWorld: .page, name: "chatdock")
        controller.add(recorder, contentWorld: .defaultClient, name: "chatdockProbe")
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        // Like the app, keep the page in a window: WebKit throttles timers of pages that are not.
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFrontRegardless()
        windows.append(window)
        return (webView, recorder)
    }

    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.close() }
        windows.removeAll()
    }

    private func waitForPage(_ webView: WKWebView, _ expression: String, timeout: TimeInterval = 10) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (try? await webView.evaluateJavaScript(expression, in: nil, contentWorld: .page) as? Bool) == true { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func wait(timeout: TimeInterval = 10, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func unread(_ recorder: Recorder) -> Int? {
        (recorder.last("unread")?["count"] as? NSNumber)?.intValue
    }

    func testAutoClickReportsMatchAndAppClicks() async throws {
        let rules = [TextClickRule(selector: "button", pattern: #"^\s*kích hoạt\s*$"#)]
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let controller = config.userContentController
        let cleanup = try XCTUnwrap(Scripts.cleanup(css: "", hideByText: [], autoClick: rules))
        controller.addUserScript(WKUserScript(
            source: cleanup, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        let recorder = Recorder()
        controller.add(recorder, contentWorld: .defaultClient, name: "chatdockProbe")
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFrontRegardless()
        windows.append(window)

        webView.loadHTMLString("""
            <button onclick="window.__clicked = (window.__clicked || 0) + 1">Kích hoạt</button>
            <button onclick="window.__other = 1">Đăng xuất</button>
            """, baseURL: URL(string: "https://chat.zalo.me/"))
        await wait { recorder.last("autoclick") != nil }
        // The page script only reports; it must never click on its own.
        let before = try await webView.evaluateJavaScript("window.__clicked || 0", in: nil, contentWorld: .page) as? Int
        XCTAssertEqual(before, 0)
        XCTAssertEqual(recorder.last("autoclick")?["text"] as? String, "Kích hoạt")

        // The app performs the click in the same isolated world.
        let clickJS = try XCTUnwrap(Scripts.autoClickJS(rules))
        let clicked = try await webView.evaluateJavaScript(clickJS, in: nil, contentWorld: .defaultClient) as? Bool
        XCTAssertEqual(clicked, true)
        let clicks = try await webView.evaluateJavaScript("window.__clicked || 0", in: nil, contentWorld: .page) as? Int
        let other = try await webView.evaluateJavaScript("window.__other || 0", in: nil, contentWorld: .page) as? Int
        XCTAssertEqual(clicks, 1, "the matching button is clicked exactly once")
        XCTAssertEqual(other, 0, "other buttons are left alone")

        // Once the dialog is gone there is nothing to click.
        _ = try await webView.evaluateJavaScript("document.querySelector('button').remove()", in: nil, contentWorld: .page)
        let again = try await webView.evaluateJavaScript(clickJS, in: nil, contentWorld: .defaultClient) as? Bool
        XCTAssertEqual(again, false)
    }

    func testStaleStorageKeysAreClearedBeforePageScripts() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let clear = try XCTUnwrap(Scripts.clearStaleStorage(["sh_singleton_web_app"]))
        config.userContentController.addUserScript(WKUserScript(
            source: clear, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient
        ))
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        let page = """
            <script>
            window.__seen = localStorage.getItem('sh_singleton_web_app');
            window.__kept = localStorage.getItem('other');
            localStorage.setItem('sh_singleton_web_app', 'lock-from-this-page');
            localStorage.setItem('other', 'keep');
            </script>
            """
        let base = URL(string: "https://chat.zalo.me/")
        webView.loadHTMLString(page, baseURL: base)
        await waitForPage(webView, "window.__seen === null")

        // A second load (reload, relaunch) must not see the lock the previous page left behind.
        webView.loadHTMLString(page + "<script>window.__second = 1</script>", baseURL: base)
        await waitForPage(webView, "window.__second === 1")
        let seen = try await webView.evaluateJavaScript("String(window.__seen)", in: nil, contentWorld: .page) as? String
        let kept = try await webView.evaluateJavaScript("String(window.__kept)", in: nil, contentWorld: .page) as? String
        XCTAssertEqual(seen, "null", "the leftover lock is gone before the page reads it")
        XCTAssertEqual(kept, "keep", "other keys are untouched")
    }

    func testShimStartsHiddenAndForwardsNotifications() async throws {
        let (webView, recorder) = makeWebView(probe: .title)
        webView.loadHTMLString("<title>x</title><p>hi</p>", baseURL: URL(string: "https://chat.zalo.me/")!)
        await wait { recorder.last("hello") != nil }
        XCTAssertNotNil(recorder.last("hello"))

        // Until the app says otherwise the account is treated as a background tab.
        let hidden = try await webView.evaluateJavaScript("[document.hidden, document.visibilityState, Notification.permission].join()")
        XCTAssertEqual(hidden as? String, "true,hidden,granted")
        // Without a window WebKit itself reports "hidden", so check that switching fires the event.
        let events = try await webView.evaluateJavaScript("""
            window.__events = 0;
            document.addEventListener('visibilitychange', () => window.__events++);
            window.__chatdock.setActive(true); window.__chatdock.setActive(true); window.__chatdock.setActive(false);
            [window.__events, document.visibilityState].join()
            """)
        XCTAssertEqual(events as? String, "2,hidden")

        _ = try await webView.evaluateJavaScript("new Notification('Lan', { body: 'Chào bạn', tag: 't1' }); 0")
        await wait { recorder.last("notify") != nil }
        let notify = try XCTUnwrap(recorder.last("notify"))
        XCTAssertEqual(notify["title"] as? String, "Lan")
        XCTAssertEqual(notify["body"] as? String, "Chào bạn")
        XCTAssertEqual(notify["tag"] as? String, "t1")
        XCTAssertEqual(recorder.messages.last { $0.body["type"] as? String == "notify" }?.mainFrame, true)
    }

    /// The handler is reachable from iframes even without the shim, so the app must check the
    /// frame (WebSession.trusts); here we confirm such messages really arrive marked as sub-frame.
    func testIframeMessagesAreMarkedAsSubFrame() async throws {
        let (webView, recorder) = makeWebView(probe: .title)
        let html = """
            <iframe srcdoc="<script>window.webkit.messageHandlers.chatdock.postMessage({type:'notify',title:'fake'})</script>"></iframe>
            """
        webView.loadHTMLString(html, baseURL: URL(string: "https://chat.zalo.me/")!)
        await wait { recorder.messages.contains { $0.body["title"] as? String == "fake" } }
        let fake = try XCTUnwrap(recorder.messages.first { $0.body["title"] as? String == "fake" })
        XCTAssertFalse(fake.mainFrame)
    }

    /// The shim's WebSocket stays a real WebSocket for the page and reports how many are open.
    func testShimCountsOpenWebSockets() async throws {
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        let listener = try NWListener(using: parameters, on: .any)
        listener.newConnectionHandler = { $0.start(queue: .global()) }
        listener.start(queue: .global())
        defer { listener.cancel() }
        var port = 0
        for _ in 0..<100 {
            if let value = listener.port?.rawValue, value != 0 { port = Int(value); break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotEqual(port, 0)

        let (webView, recorder) = makeWebView(probe: .title)
        webView.loadHTMLString("<title>x</title>", baseURL: URL(string: "http://localhost/")!)
        await wait { recorder.last("hello") != nil }
        let shape = try await webView.evaluateJavaScript("""
            window.__ws = new WebSocket('ws://127.0.0.1:\(port)/');
            [window.__ws instanceof WebSocket, WebSocket.OPEN, WebSocket.name, typeof window.__ws.send].join()
            """)
        XCTAssertEqual(shape as? String, "true,1,WebSocket,function")
        await wait { (recorder.last("realtime")?["open"] as? NSNumber)?.intValue == 1 }
        XCTAssertEqual((recorder.last("realtime")?["open"] as? NSNumber)?.intValue, 1)

        _ = try await webView.evaluateJavaScript("window.__ws.close(); 0")
        await wait { (recorder.last("realtime")?["open"] as? NSNumber)?.intValue == 0 }
        XCTAssertEqual((recorder.last("realtime")?["open"] as? NSNumber)?.intValue, 0)

        // A socket that never opens is not counted.
        let before = recorder.messages.count { $0.body["type"] as? String == "realtime" }
        _ = try await webView.evaluateJavaScript("new WebSocket('ws://127.0.0.1:1/'); 0")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(recorder.messages.count { $0.body["type"] as? String == "realtime" }, before)
    }

    func testMessengerCountsUnreadConversationsNotTitle() async {
        let (webView, recorder) = makeWebView(probe: .messenger)
        let html = """
            <title>(9) Facebook</title>
            <div role="grid">
              <div role="row"><a role="link" href="/messages/t/111/"><span>Lan</span></a><div aria-label="Unread message"></div></div>
              <div role="row"><a role="link" href="/messages/t/222/" aria-label="Chưa đọc: Bình"><span>Bình</span></a></div>
              <div role="row"><a role="link" href="/messages/t/222/"><span>Bình (dup)</span></a></div>
              <div role="row"><a role="link" href="/messages/t/333/"><span>Đã đọc</span></a><div aria-label="Seen"></div></div>
            </div>
            """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.facebook.com/messages/")!)
        await wait { self.unread(recorder) != nil }
        XCTAssertEqual(unread(recorder), 2)
    }

    func testMessengerCountsBoldRowsWithoutUnreadLabels() async {
        let (webView, recorder) = makeWebView(probe: .messenger)
        let html = """
            <title>(2) Messenger | Facebook</title>
            <div role="grid">
              <div role="row"><a role="link" href="/messages/e2ee/t/111/"><span style="font-weight:700">Em <img alt="🥰"></span><span style="font-weight:600">Đang ôn đây</span></a><div aria-label="2 phút trước"></div></div>
              <div role="row"><a role="link" href="/messages/t/222/"><span style="font-weight:500">Nguyễn Hùng</span><span style="font-weight:400">Bạn: ăn khoá tn à</span></a><div aria-label="19 giờ trước"></div></div>
              <div role="row"><a role="link" href="/messages/t/333/"><span style="font-weight:500">Nhóm</span><span><span style="font-weight:400">Giang đã thêm Hồ</span></span></a></div>
            </div>
            """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.facebook.com/messages/")!)
        await wait { self.unread(recorder) != nil }
        XCTAssertEqual(unread(recorder), 1)
    }

    func testMessengerWithoutListReportsZeroOnFacebook() async {
        let (webView, recorder) = makeWebView(probe: .messenger)
        webView.loadHTMLString("<title>(4) Facebook</title>", baseURL: URL(string: "https://www.facebook.com/messages/")!)
        await wait { self.unread(recorder) != nil }
        XCTAssertEqual(unread(recorder), 0)
    }

    func testWhatsAppIgnoresMutedArchivedButCountsExpiredMutes() async throws {
        let (webView, recorder) = makeWebView(probe: .whatsapp)
        let now = Int(Date().timeIntervalSince1970)
        let html = """
            <title>WhatsApp</title>
            <script>
            const open = indexedDB.open('model-storage', 1);
            open.onupgradeneeded = () => open.result.createObjectStore('chat', { keyPath: 'id' });
            open.onsuccess = () => {
              const store = open.result.transaction('chat', 'readwrite').objectStore('chat');
              store.put({ id: 'a', unreadCount: 2, muteExpiration: 0 });
              store.put({ id: 'b', unreadCount: 5, muteExpiration: \(now + 3600) });
              store.put({ id: 'c', unreadCount: 7, muteExpiration: -1 });
              store.put({ id: 'd', unreadCount: 3, muteExpiration: \(now - 3600) });
              store.put({ id: 'e', unreadCount: 4, archive: true });
              store.put({ id: 'f', unreadCount: 6, isAutoMuted: true });
              store.put({ id: 'g', unreadCount: 0 });
              open.result.close();
            };
            </script>
            """
        webView.loadHTMLString(html, baseURL: URL(string: "https://web.whatsapp.com/")!)
        // Well under the 15 s cache: an early read of a still-empty store must not stick.
        await wait(timeout: 8) { self.unread(recorder) == 5 }
        XCTAssertEqual(unread(recorder), 5)

        // A new chat arriving without a title change is picked up because the row count changes.
        _ = try await webView.callAsyncJavaScript("""
            await new Promise((done) => {
              const open = indexedDB.open('model-storage');
              open.onsuccess = () => {
                const tx = open.result.transaction('chat', 'readwrite');
                tx.objectStore('chat').put({ id: 'h', unreadCount: 1, muteExpiration: 0 });
                tx.oncomplete = () => { open.result.close(); done(); };
              };
            });
            """, contentWorld: .page)
        await wait(timeout: 8) { self.unread(recorder) == 6 }
        XCTAssertEqual(unread(recorder), 6)
    }

    func testDiscordCountsMentionBadgesAndDotsOtherUnread() async throws {
        let (webView, recorder) = makeWebView(probe: .discord)
        let html = """
            <title>• Discord | #chung | Nhóm</title>
            <nav>
              <div class="listItem_abc"><div class="lowerBadge_x1"><div class="numberBadge_y2">2</div></div></div>
              <div class="listItem_abc"><div class="lowerBadge_x1"><div class="numberBadge_y2">1</div></div></div>
            </nav>
            """
        webView.loadHTMLString(html, baseURL: URL(string: "https://discord.com/channels/@me")!)
        await wait { self.unread(recorder) != nil }
        XCTAssertEqual(unread(recorder), 3)
        XCTAssertEqual(recorder.last("unread")?["indirect"] as? Bool, false)

        // Only servers with messages that do not mention you: no number, a dot.
        _ = try await webView.evaluateJavaScript("document.querySelector('nav').remove()", in: nil, contentWorld: .page)
        await wait { self.unread(recorder) == 0 }
        XCTAssertEqual(unread(recorder), 0)
        XCTAssertEqual(recorder.last("unread")?["indirect"] as? Bool, true)

        _ = try await webView.evaluateJavaScript("document.title = 'Discord | #chung | Nhóm'", in: nil, contentWorld: .page)
        await wait { recorder.last("unread")?["indirect"] as? Bool == false }
        XCTAssertEqual(recorder.last("unread")?["indirect"] as? Bool, false)
        XCTAssertEqual(unread(recorder), 0)
    }

    func testTitleFallback() async {
        let (webView, recorder) = makeWebView(probe: .title)
        webView.loadHTMLString("<title>(12) Discord</title>", baseURL: URL(string: "https://discord.com/app")!)
        await wait { self.unread(recorder) != nil }
        XCTAssertEqual(unread(recorder), 12)
    }
}
