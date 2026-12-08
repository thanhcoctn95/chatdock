import ChatDockShared
import WebKit
import XCTest
@testable import ChatDock

final class ControlServerTests: XCTestCase {
    private var server: ControlServer?
    private var socketPath = ""

    override func setUp() async throws {
        // sockaddr_un paths are short, so not under the long per-user temporary directory.
        socketPath = "/tmp/cd-test-\(UUID().uuidString.prefix(8)).sock"
        let server = ControlServer(socketURL: URL(fileURLWithPath: socketPath), token: "secret-token") { method, params in
            switch method {
            case "echo": return params
            case "fail": throw ControlError("not_found", "Không thấy.")
            default: throw ControlError("unknown_method", method)
            }
        }
        try server.start()
        self.server = server
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: socketPath) {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(100))
    }

    override func tearDown() async throws {
        server?.stop()
    }

    /// Sends raw lines on one connection and returns one decoded reply per line.
    private func exchange(_ lines: [String]) throws -> [[String: Any]] {
        let fd = connectClient()
        defer { close(fd) }
        let payload = Data(lines.map { $0 + "\n" }.joined().utf8)
        _ = payload.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while received.filter({ $0 == 0x0A }).count < lines.count {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            received.append(contentsOf: chunk[0..<n])
        }
        return try received.split(separator: 0x0A).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
    }

    /// A connected socket that gives up reading after 5 seconds.
    private func connectClient() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(connected, 0)
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        return fd
    }

    /// Reads until the server closes the connection; nil if it is still open after the timeout.
    private func readToEnd(_ fd: Int32) -> Data? {
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n == 0 { return received }
            if n < 0 { return nil }
            received.append(contentsOf: chunk[0..<n])
        }
    }

    private func request(_ id: Int, _ method: String, token: String = "secret-token", params: [String: Any] = [:]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "token": token, "method": method, "params": params])
        return String(decoding: data, as: UTF8.self)
    }

    func testSocketIsPrivateToTheUser() throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: socketPath)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testAnswersAuthorizedRequestsInOrderOnOneConnection() throws {
        let replies = try exchange([
            request(1, "echo", params: ["text": "xin chào"]),
            request(2, "fail"),
        ])
        XCTAssertEqual(replies.count, 2)
        let byID = Dictionary(uniqueKeysWithValues: replies.map { (($0["id"] as? Int) ?? -1, $0) })
        XCTAssertEqual((byID[1]?["result"] as? [String: Any])?["text"] as? String, "xin chào")
        let error = try XCTUnwrap(byID[2]?["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? String, "not_found")
        XCTAssertEqual(error["message"] as? String, "Không thấy.")
    }

    func testRejectsWrongTokenAndBadJSON() throws {
        let replies = try exchange([request(7, "echo", token: "secret-tokeX"), "not json"])
        let unauthorized = try XCTUnwrap(replies.first { $0["id"] as? Int == 7 })
        XCTAssertEqual((unauthorized["error"] as? [String: Any])?["code"] as? String, "unauthorized")
        XCTAssertNil(unauthorized["result"])
        let bad = try XCTUnwrap(replies.first { $0["id"] is NSNull })
        XCTAssertEqual((bad["error"] as? [String: Any])?["code"] as? String, "bad_request")
    }

    func testClosesConnectionAfterAnsweringAHalfClosedClient() throws {
        let fd = connectClient()
        defer { close(fd) }
        let line = Data((try request(3, "echo", params: ["a": 1]) + "\n").utf8)
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
        shutdown(fd, SHUT_WR)
        let received = try XCTUnwrap(readToEnd(fd), "the server kept the connection open")
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(received.split(separator: 0x0A)[0])) as? [String: Any])
        XCTAssertEqual(reply["id"] as? Int, 3)
    }

    func testStopClosesOpenConnections() throws {
        let fd = connectClient()
        defer { close(fd) }
        Thread.sleep(forTimeInterval: 0.2)
        server?.stop()
        XCTAssertNotNil(readToEnd(fd), "a connection stayed open after stop()")
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))
    }

    func testConstantTimeCompare() {
        XCTAssertTrue(ControlServer.constantTimeEqual(Data("abc".utf8), Data("abc".utf8)))
        XCTAssertFalse(ControlServer.constantTimeEqual(Data("abc".utf8), Data("abd".utf8)))
        XCTAssertFalse(ControlServer.constantTimeEqual(Data("abc".utf8), Data("abcd".utf8)))
    }

    func testTokenIsCreatedOncePrivately() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cd-token-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let token = ControlChannel.token(in: folder)
        XCTAssertEqual(token.count, 64)
        XCTAssertEqual(ControlChannel.token(in: folder), token)
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(ControlChannel.tokenName).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }
}

final class RemoteControlMatchTests: XCTestCase {
    func testMatchesAccountsByIDPrefixNameAndService() {
        let zalo = Account(serviceID: "zalo", name: "Zalo Cửa Hàng")
        let personal = Account(serviceID: "zalo", name: "R-Zalo")
        let telegram = Account(serviceID: "telegram", name: "Telegram")
        let accounts = [zalo, personal, telegram]
        XCTAssertEqual(RemoteControl.match(zalo.id.uuidString.lowercased(), in: accounts)?.id, zalo.id)
        XCTAssertEqual(RemoteControl.match(String(personal.id.uuidString.prefix(8)), in: accounts)?.id, personal.id)
        XCTAssertEqual(RemoteControl.match("zalo cua hang", in: accounts)?.id, zalo.id)
        XCTAssertEqual(RemoteControl.match("cửa", in: accounts)?.id, zalo.id)
        XCTAssertEqual(RemoteControl.match("telegram", in: accounts)?.id, telegram.id)
        // Two Zalo accounts and both names contain "zalo": no guessing.
        XCTAssertNil(RemoteControl.match("zalo", in: accounts))
        XCTAssertNil(RemoteControl.match("discord", in: accounts))
    }

    func testControlIsOffUnlessTurnedOnAndSurvivesImport() throws {
        XCTAssertFalse(AppSettings().allowControl)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(old.allowControl)
        var local = AppSettings()
        local.allowControl = true
        XCTAssertTrue(local.importing(AppSettings()).allowControl)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(local))
        XCTAssertTrue(decoded.allowControl)
    }

    func testPermissionsDefaultOnAndStayLocal() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"allowControl":true}"#.utf8))
        XCTAssertTrue(old.controlReadMessages)
        XCTAssertTrue(old.controlSendMessages)
        XCTAssertTrue(old.controlManageApp)
        XCTAssertTrue(old.controlHiddenAccounts.isEmpty)

        var local = AppSettings()
        local.controlSendMessages = false
        local.controlHiddenAccounts = [UUID()]
        let imported = local.importing(AppSettings())
        XCTAssertFalse(imported.controlSendMessages)
        XCTAssertEqual(imported.controlHiddenAccounts, local.controlHiddenAccounts)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(local)), local)
    }

    func testMasterSwitchRefusesEveryMethod() {
        var settings = AppSettings()
        settings.allowControl = false
        for method in RemoteControl.methods.keys {
            XCTAssertEqual(RemoteControl.permissionError(method, settings)?.code, "forbidden", method)
        }
    }

    func testMarkReadNeverWidensAnEmptyOrBadIDList() throws {
        let shop = Account(serviceID: "zalo", name: "Zalo Shop")
        let resolve: (Any) throws -> Account = { _ in shop }
        XCTAssertEqual(try RemoteControl.markReadTarget([:], resolve: resolve), .all)
        XCTAssertEqual(try RemoteControl.markReadTarget(["ids": NSNull()], resolve: resolve), .all)
        XCTAssertEqual(try RemoteControl.markReadTarget(["ids": []], resolve: resolve), .ids([]))
        XCTAssertEqual(try RemoteControl.markReadTarget(["ids": [NSNumber(value: 3), "12"]], resolve: resolve), .ids([3, 12]))
        XCTAssertEqual(try RemoteControl.markReadTarget(["account": "shop", "ids": [1]], resolve: resolve), .account(shop.id))
        XCTAssertThrowsError(try RemoteControl.markReadTarget(["ids": "1"], resolve: resolve))
        XCTAssertThrowsError(try RemoteControl.markReadTarget(["ids": ["một"]], resolve: resolve))
        XCTAssertThrowsError(try RemoteControl.markReadTarget(["ids": [true]], resolve: resolve))
    }

    func testMessagingServicesAllHaveAPageAdapter() {
        let supported = ServiceCatalog.all.filter(\.supportsMessaging).map(\.id).sorted()
        XCTAssertEqual(supported, ["messenger", "telegram", "whatsapp", "zalo"])
        for id in supported { XCTAssertTrue(Messaging.script.contains("\n  \(id): {"), id) }
    }

    func testEachPermissionGuardsItsMethods() {
        var settings = AppSettings()
        settings.allowControl = true
        for method in ["status", "accounts.list", "messages.read", "messages.send", "account.sleep", "doNotDisturb.set"] {
            XCTAssertNil(RemoteControl.permissionError(method, settings), method)
        }
        settings.controlReadMessages = false
        XCTAssertEqual(RemoteControl.permissionError("messages.read", settings)?.code, "forbidden")
        XCTAssertEqual(RemoteControl.permissionError("conversations.list", settings)?.code, "forbidden")
        XCTAssertEqual(RemoteControl.permissionError("notifications.search", settings)?.code, "forbidden")
        XCTAssertNil(RemoteControl.permissionError("messages.send", settings))
        XCTAssertNil(RemoteControl.permissionError("status", settings))

        settings = AppSettings()
        settings.allowControl = true
        settings.controlSendMessages = false
        XCTAssertEqual(RemoteControl.permissionError("messages.send", settings)?.code, "forbidden")
        XCTAssertNil(RemoteControl.permissionError("messages.read", settings))

        settings = AppSettings()
        settings.allowControl = true
        settings.controlManageApp = false
        for method in ["account.open", "account.wake", "account.sleep", "account.reload", "doNotDisturb.set", "notifications.markRead"] {
            XCTAssertEqual(RemoteControl.permissionError(method, settings)?.code, "forbidden", method)
        }
        XCTAssertNil(RemoteControl.permissionError("accounts.list", settings))
    }

    func testHiddenAccountsCannotBeMatched() {
        let shop = Account(serviceID: "zalo", name: "Zalo Shop")
        let telegram = Account(serviceID: "telegram", name: "Telegram")
        let visible = RemoteControl.visible([shop, telegram], hidden: [shop.id])
        XCTAssertEqual(visible.map(\.id), [telegram.id])
        XCTAssertNil(RemoteControl.match("zalo shop", in: visible))
        XCTAssertNil(RemoteControl.match(shop.id.uuidString, in: visible))
    }

    func testChannelIsOffByDefaultAndStaysLocal() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"allowControl":true}"#.utf8))
        XCTAssertFalse(old.channelEnabled)
        XCTAssertEqual(old.channelBatchSeconds, 30)
        XCTAssertTrue(old.channelRules.isEmpty)

        var local = AppSettings()
        local.channelEnabled = true
        local.channelBatchSeconds = 60
        local.channelRules = [ChannelRule(accountID: UUID(), conversation: "Triển khai SSO")]
        let imported = local.importing(AppSettings())
        XCTAssertTrue(imported.channelEnabled)
        XCTAssertEqual(imported.channelBatchSeconds, 60)
        XCTAssertEqual(imported.channelRules, local.channelRules)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(local)), local)
    }

    func testChannelNeedsItsSwitchAndReadPermission() {
        var settings = AppSettings()
        settings.allowControl = true
        XCTAssertEqual(RemoteControl.permissionError("channel.next", settings)?.code, "channel_off")
        settings.channelEnabled = true
        XCTAssertNil(RemoteControl.permissionError("channel.next", settings))
        settings.controlReadMessages = false
        XCTAssertEqual(RemoteControl.permissionError("channel.next", settings)?.code, "forbidden")
        settings.controlReadMessages = true
        settings.allowControl = false
        XCTAssertEqual(RemoteControl.permissionError("channel.next", settings)?.code, "forbidden")
    }

    func testChannelPushesOnlyChosenConversationsOfVisibleAccounts() {
        let work = Account(serviceID: "zalo", name: "Zalo Công ty")
        let home = Account(serviceID: "zalo", name: "Zalo Nhà")
        let hidden = Account(serviceID: "telegram", name: "Telegram")
        let rules = [
            ChannelRule(accountID: work.id, conversation: "Triển khai SSO-2026 "),
            ChannelRule(accountID: hidden.id, conversation: "Dev"),
            ChannelRule(accountID: home.id, conversation: "  "),
        ]
        func entry(_ id: Int64, _ account: Account, _ title: String) -> InboxEntry {
            InboxEntry(id: id, accountID: account.id, serviceID: account.serviceID, time: Date(timeIntervalSince1970: 1_800_000_000),
                       title: title, body: "Huy: lên UAT nhé", notificationID: "n\(id)", isRead: false)
        }
        let entries = [
            entry(1, work, "trien khai sso-2026"),
            entry(2, work, "Gia đình"),
            entry(3, home, "Triển khai SSO-2026"),
            entry(4, hidden, "Dev"),
            entry(5, home, ""),
        ]
        let visible = RemoteControl.visible([work, home, hidden], hidden: [hidden.id])
        let events = RemoteControl.channelEvents(entries, rules: rules, accounts: visible)
        XCTAssertEqual(events.compactMap { $0["id"] as? Int64 }, [1])
        XCTAssertEqual(events.first?["account"] as? String, "Zalo Công ty")
        XCTAssertEqual(events.first?["conversation"] as? String, "trien khai sso-2026")
        XCTAssertEqual(events.first?["rule"] as? String, rules[0].id.uuidString)
        XCTAssertEqual(events.first?["text"] as? String, "Huy: lên UAT nhé")
        XCTAssertEqual(RemoteControl.outcome("channel.next", ["events": events]), "1 tin")
        XCTAssertEqual(RemoteControl.distinct([["account": "A"], ["account": "B"], ["account": "A"]], "account"), "A, B")

        // Several rules per account: the one whose name matches wins, wherever it is in the list.
        let more = rules + [ChannelRule(accountID: home.id, conversation: "Gia Dinh"), ChannelRule(accountID: work.id, conversation: "Gia đình")]
        let matched = RemoteControl.channelEvents(entries, rules: more, accounts: visible)
        XCTAssertEqual(matched.compactMap { $0["id"] as? Int64 }, [1, 2])
        XCTAssertEqual(matched.last?["rule"] as? String, more[4].id.uuidString)
    }

    func testActivityOutcomeNeverCarriesContent() {
        XCTAssertEqual(RemoteControl.outcome("messages.send", ["sent": true, "conversation": ["name": "Lan"]]), "Đã gửi")
        XCTAssertEqual(RemoteControl.outcome("messages.send", ["sent": false]), "Bạn đã huỷ hoặc không xác nhận")
        XCTAssertEqual(RemoteControl.outcome("messages.read", ["messages": [["text": "bí mật"], ["text": "x"]]]), "2 tin")
        XCTAssertEqual(RemoteControl.outcome("notifications.search", [["body": "bí mật"]]), "1 thông báo")
    }
}

/// Runs the page adapters against small pages shaped like each service's real markup.
@MainActor
final class MessagingTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.close() }
        windows.removeAll()
    }

    private func load(_ body: String, hash: String = "") async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: config)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 1000, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFrontRegardless()
        windows.append(window)
        webView.loadHTMLString("<!doctype html><meta charset=utf-8><body>\(body)</body>", baseURL: URL(string: "https://fixture.test/a/\(hash)"))
        for _ in 0..<100 {
            let ready = "location.hostname === 'fixture.test' && document.readyState === 'complete'"
            if (try? await webView.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        return webView
    }

    private func run(_ op: Messaging.Op, _ service: String, _ args: [String: Any] = [:], in webView: WKWebView) async throws -> [String: Any] {
        try await Messaging.run(op, service: service, args: args, in: webView)
    }

    private func page(_ webView: WKWebView, _ expression: String) async throws -> Any? {
        try await webView.evaluateJavaScript(expression)
    }

    // A tiny composer like the real ones: Shift+Enter breaks the line, the button "sends".
    private let composerScript = """
    <script>
    const box = document.querySelector('[data-composer]');
    box.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && e.shiftKey) { e.preventDefault(); document.execCommand('insertLineBreak'); }
    });
    document.querySelector('[data-send]').addEventListener('click', () => {
      window.sent = (window.sent || []).concat(box.innerText.trim());
      box.innerHTML = '';
    });
    </script>
    """

    func testTelegramListsReadsComposesAndSends() async throws {
        let webView = try await load("""
        <div class="chat-list">
          <div class="ListItem Chat private"><a class="ListItem-button" href="#111"><span class="fullName">Lan Anh</span>
            <div class="last-message">hẹn mai</div><div class="LastMessageMeta"><span class="time">9:41</span></div>
            <div class="ChatBadge unread">3</div></a></div>
          <div class="ListItem Chat group"><a class="ListItem-button" href="#-222"><span class="fullName">Nhóm Bán Hàng</span><i class="icon-muted"></i></a></div>
          <div class="ListItem Chat private"><a class="ListItem-button" href="#333"><span class="fullName">Lan</span></a></div>
        </div>
        <div class="MiddleHeader"><span class="fullName">Lan Anh</span></div>
        <div class="MessageList"><div class="messages-container">
          <div class="message-date-group"><span class="sticky-date">Hôm nay</span>
            <div class="Message" data-message-id="1"><div class="text-content">Chào <img alt="😀"> bạn<span class="MessageMeta">9:40</span></div><span class="message-time">9:40</span></div>
            <div class="Message own" data-message-id="2"><div class="text-content">ok</div><span class="message-time">9:41</span></div>
            <div class="Message" data-message-id="3"><div class="media-inner Photo"></div></div>
          </div>
        </div></div>
        <div class="Composer"><div id="editable-message-text" contenteditable="true" data-composer></div>
          <button class="send" data-send>Send</button></div>
        \(composerScript)
        """, hash: "#111")

        let list = try await run(.list, "telegram", in: webView)
        let rows = try XCTUnwrap(list["conversations"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0]["id"] as? String, "111")
        XCTAssertEqual(rows[0]["unread"] as? Int, 3)
        XCTAssertEqual(rows[1]["group"] as? Bool, true)
        XCTAssertEqual(rows[1]["muted"] as? Bool, true)

        let read = try await run(.read, "telegram", ["limit": 10], in: webView)
        let messages = try XCTUnwrap(read["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["text"] as? String }, ["Chào 😀 bạn", "ok", "[Hình ảnh]"])
        XCTAssertEqual(messages.map { $0["me"] as? Bool }, [false, true, false])
        XCTAssertEqual(messages[0]["from"] as? String, "Lan Anh")
        XCTAssertEqual(messages[1]["from"] as? String, "Tôi")
        XCTAssertEqual(messages[0]["day"] as? String, "Hôm nay")
        XCTAssertEqual(messages[1]["time"] as? String, "9:41")

        let opened = try await run(.open, "telegram", ["name": "Lan Anh"], in: webView)
        XCTAssertEqual(opened["alreadyOpen"] as? Bool, true)

        let composed = try await run(.compose, "telegram", ["text": "Dòng một\nDòng hai 👍", "expectId": "111"], in: webView)
        XCTAssertEqual(composed["sendButton"] as? Bool, true)
        let text = try await page(webView, "document.querySelector('#editable-message-text').innerText") as? String
        XCTAssertEqual(text?.trimmingCharacters(in: .newlines), "Dòng một\nDòng hai 👍")

        let submitted = try await run(.submit, "telegram", ["expectId": "111"], in: webView)
        XCTAssertEqual(submitted["via"] as? String, "button")
        let sent = try await page(webView, "window.sent") as? [String]
        XCTAssertEqual(sent, ["Dòng một\nDòng hai 👍"])

        // "Lan" is one exact name even though "Lan Anh" also contains it.
        let lan = try await run(.open, "telegram", ["id": "Lan", "name": "Lan"], in: webView)
        XCTAssertEqual((lan["conversation"] as? [String: Any])?["id"] as? String, "333")
    }

    func testTelegramSelfAliasIsNotMatchedAsAName() async throws {
        let webView = try await load("""
        <div class="chat-list">
          <div class="ListItem Chat private"><a class="ListItem-button" href="#555"><span class="fullName">Mẹ</span></a></div>
          <div class="ListItem Chat private"><a class="ListItem-button" href="#777"><span class="fullName">Tin nhắn đã lưu</span></a></div>
        </div>
        <div class="MiddleHeader"><span class="fullName">Lan Anh</span></div>
        <script>localStorage.setItem('user_auth', JSON.stringify({ id: 777 }));</script>
        """, hash: "#111")
        let opened = try await run(.open, "telegram", ["id": "me", "name": "me"], in: webView)
        XCTAssertEqual((opened["conversation"] as? [String: Any])?["id"] as? String, "777")
    }

    func testClearLeavesAnotherConversationsDraftAlone() async throws {
        let webView = try await load("""
        <div class="MiddleHeader"><span class="fullName">Lan Anh</span></div>
        <div class="Composer"><div id="editable-message-text" contenteditable="true" data-composer>nháp của tôi</div><button class="send" data-send></button></div>
        \(composerScript)
        """, hash: "#111")
        let skipped = try await run(.clear, "telegram", ["expectId": "999"], in: webView)
        XCTAssertEqual(skipped["skipped"] as? Bool, true)
        let draft = try await page(webView, "document.querySelector('#editable-message-text').innerText") as? String
        XCTAssertEqual(draft?.trimmingCharacters(in: .whitespacesAndNewlines), "nháp của tôi")
        let cleared = try await run(.clear, "telegram", ["expectId": "111"], in: webView)
        XCTAssertEqual(cleared["cleared"] as? Bool, true)
    }

    func testWhatsAppTwinNamesAreNotGuessed() async throws {
        let row = """
        <div role="row"><div data-testid="cell-frame-container"><div data-testid="cell-frame-title"><span title="Gia đình">Gia đình</span></div></div></div>
        """
        let webView = try await load("""
        <div id="pane-side">\(row)\(row)</div>
        <div id="main"><header><span dir="auto" title="Gia đình">Gia đình</span></header></div>
        """)
        do {
            _ = try await run(.open, "whatsapp", ["id": "Gia đình", "name": "Gia đình"], in: webView)
            XCTFail("picked one of two conversations with the same name")
        } catch let error as ControlError {
            XCTAssertEqual(error.code, "ambiguous")
        }
    }

    func testMessengerOpenWaitsForTheNewMessages() async throws {
        let webView = try await load("""
        <a href="/t/1/" role="link"><span dir="auto">Hùng</span></a>
        <a href="/t/2/" role="link" id="second"><span dir="auto">Lan</span></a>
        <div role="main" style="width:1000px"><div role="grid" id="grid">
          <div data-scope="messages_table" aria-roledescription="tin nhắn"><h4>Hùng</h4><div dir="auto">tin cũ</div></div>
        </div></div>
        <script>
        history.replaceState(null, '', '/t/1/');
        document.getElementById('second').addEventListener('click', (e) => {
          e.preventDefault();
          history.pushState(null, '', '/t/2/');
          setTimeout(() => {
            document.getElementById('grid').innerHTML = '<div data-scope="messages_table" aria-roledescription="tin nhắn"><h4>Lan</h4><div dir="auto">tin mới</div></div>';
          }, 1500);
        });
        </script>
        """)
        _ = try await run(.open, "messenger", ["id": "2", "name": "2"], in: webView)
        let read = try await run(.read, "messenger", in: webView)
        let messages = try XCTUnwrap(read["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["text"] as? String }, ["tin mới"])
    }

    func testRefusesToTypeIntoAnotherConversation() async throws {
        let webView = try await load("""
        <div class="MiddleHeader"><span class="fullName">Lan Anh</span></div>
        <div class="Composer"><div id="editable-message-text" contenteditable="true" data-composer></div><button class="send" data-send></button></div>
        \(composerScript)
        """, hash: "#111")
        do {
            _ = try await run(.compose, "telegram", ["text": "x", "expectId": "999"], in: webView)
            XCTFail("composed into the wrong conversation")
        } catch let error as ControlError {
            XCTAssertEqual(error.code, "conversation_changed")
        }
        do {
            _ = try await run(.submit, "telegram", ["expectId": "111"], in: webView)
            XCTFail("sent an empty composer")
        } catch let error as ControlError {
            XCTAssertEqual(error.code, "empty")
        }
    }

    func testAmbiguousConversationNamesAreNotGuessed() async throws {
        let webView = try await load("""
        <div class="chat-list">
          <div class="ListItem Chat private"><a class="ListItem-button" href="#1"><span class="fullName">Minh Shop</span></a></div>
          <div class="ListItem Chat private"><a class="ListItem-button" href="#2"><span class="fullName">Minh Kho</span></a></div>
        </div>
        """)
        do {
            _ = try await run(.open, "telegram", ["name": "minh"], in: webView)
            XCTFail("opened one of two matches")
        } catch let error as ControlError {
            XCTAssertEqual(error.code, "ambiguous")
        }
    }

    func testZaloReadsSendersAndComposesLines() async throws {
        let webView = try await load("""
        <div id="conversationList">
          <div class="msg-item pinned" data-id="div_TabMsg_ThrdChFileXFER"><div class="conv-item"><div class="conv-item-title__name"><span class="truncate">Cloud của tôi</span></div></div></div>
          <div class="msg-item"><div class="conv-item"><img data-ava-uid="g123">
            <div class="conv-item-title__name"><span class="truncate">Nhóm Kho</span></div>
            <div class="z-conv-message__preview-message">ảnh</div><span class="preview-time">5 phút</span>
            <div class="conv-action__unread-v2"><div class="z-noti-badge__content">2</div></div><i class="conv__mute"></i></div></div>
        </div>
        <div id="header"><img data-ava-uid="g123"><div class="header-title">Nhóm Kho</div></div>
        <div id="messageViewScroll">
          <div class="chat-date">Hôm qua</div>
          <div class="chat-item"><div class="message-sender-name-wrapper">Hùng</div>
            <div class="message-frame" data-qid="a1"><div data-component="text-container">Đã giao</div><div class="card-send-time"><span class="card-send-time__sendTime">10:00</span></div></div></div>
          <div class="chat-item"><div class="message-frame" data-qid="a2"><img class="zimg-el"></div></div>
          <div class="chat-item me"><div class="message-frame" data-qid="a3"><div data-component="text-container">Cảm ơn</div></div></div>
        </div>
        <div id="chatInput"><div id="richInput" contenteditable="true" data-composer></div><div data-translate-title="STR_SEND" data-send>Gửi</div></div>
        \(composerScript)
        """)
        let rowsResult = try await run(.list, "zalo", in: webView)
        let rows = try XCTUnwrap(rowsResult["conversations"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["id"] as? String }, ["cloud", "g123"])
        XCTAssertEqual(rows[1]["unread"] as? Int, 2)
        XCTAssertEqual(rows[1]["group"] as? Bool, true)
        XCTAssertEqual(rows[1]["muted"] as? Bool, true)

        let messagesResult = try await run(.read, "zalo", in: webView)
        let messages = try XCTUnwrap(messagesResult["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["text"] as? String }, ["Đã giao", "[Hình ảnh]", "Cảm ơn"])
        XCTAssertEqual(messages.map { $0["from"] as? String }, ["Hùng", "Hùng", "Tôi"])
        XCTAssertEqual(messages[0]["day"] as? String, "Hôm qua")
        XCTAssertEqual(messages[0]["time"] as? String, "10:00")

        _ = try await run(.compose, "zalo", ["text": "a\n\nb"], in: webView)
        let text = try await page(webView, "document.querySelector('#richInput').innerText") as? String
        XCTAssertEqual(text?.trimmingCharacters(in: .newlines), "a\n\nb")
        let cleared = try await run(.clear, "zalo", in: webView)
        XCTAssertEqual(cleared["cleared"] as? Bool, true)
    }

    func testWhatsAppTellsOwnMessagesApart() async throws {
        let webView = try await load("""
        <div id="pane-side"><div role="row"><div data-testid="cell-frame-container">
          <div data-testid="cell-frame-title"><span title="Gia đình">Gia đình</span></div>
          <span data-testid="chat-list-timestamp">08:00</span>
          <div data-testid="cell-frame-secondary"><span data-testid="last-msg-status"><svg><title>wds-ic-read</title></svg><span title="ok">ok</span></span>
            <div role="gridcell"><span>4</span></div></div><svg><title>ic-group-filled</title></svg></div></div></div>
        <div id="main" style="width:1000px">
          <header><span dir="auto" title="Gia đình">Gia đình</span></header>
          <div data-id="m1"><div data-testid="msg-container" style="width:300px">
            <span data-testid="author">Mẹ</span>
            <div data-pre-plain-text="[08:00, 12/7/2026] Mẹ: "><span data-testid="selectable-text">Ăn cơm chưa</span></div></div></div>
          <div data-id="m2"><div data-testid="msg-container" style="width:200px; margin-left:780px">
            <div data-pre-plain-text="[08:01, 12/7/2026] Tôi: "><span data-testid="selectable-text">Rồi ạ</span></div><svg><title>wds-ic-read</title></svg></div></div>
          <div data-id="m3"><div data-testid="msg-notification-container">Bố đã thêm Lan</div></div>
          <footer><div contenteditable="true" role="textbox" data-composer></div><button aria-label="Gửi" data-send></button></footer>
        </div>
        \(composerScript)
        """)
        let rowsResult = try await run(.list, "whatsapp", in: webView)
        let rows = try XCTUnwrap(rowsResult["conversations"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["name"] as? String, "Gia đình")
        XCTAssertEqual(rows.first?["unread"] as? Int, 4)
        XCTAssertEqual(rows.first?["group"] as? Bool, true)

        let messagesResult = try await run(.read, "whatsapp", in: webView)
        let messages = try XCTUnwrap(messagesResult["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["text"] as? String }, ["Ăn cơm chưa", "Rồi ạ", "Bố đã thêm Lan"])
        XCTAssertEqual(messages.map { $0["me"] as? Bool }, [false, true, false])
        XCTAssertEqual(messages[0]["from"] as? String, "Mẹ")
        XCTAssertEqual(messages[0]["time"] as? String, "08:00")
        XCTAssertEqual(messages[0]["day"] as? String, "12/7/2026")
        XCTAssertEqual(messages[2]["system"] as? Bool, true)

        _ = try await run(.compose, "whatsapp", ["text": "một\nhai"], in: webView)
        let submitted = try await run(.submit, "whatsapp", in: webView)
        XCTAssertEqual(submitted["via"] as? String, "button")
        let sent = try await page(webView, "window.sent") as? [String]
        XCTAssertEqual(sent, ["một\nhai"])
    }

    func testMessengerFollowsSenderHeadings() async throws {
        let webView = try await load("""
        <a href="/t/42/" role="link"><span dir="auto">Hùng Trần</span><span dir="auto">Bạn: ok</span><abbr>2 giờ</abbr></a>
        <div role="main" style="width:1000px"><div role="grid">
          <div data-scope="messages_table" aria-roledescription="tin nhắn"><h4>Hùng</h4><div dir="auto">Chào</div></div>
          <div data-scope="messages_table" aria-roledescription="tin nhắn"><div dir="auto">Mai gặp nhé</div></div>
          <div data-scope="messages_table" aria-roledescription="tin nhắn"><h4>Bạn đã gửi</h4><div dir="auto" style="margin-left:800px">Ok</div></div>
          <div data-scope="messages_table" aria-roledescription="tin nhắn"><img src="https://scontent.fbcdn.net/x.jpg"></div>
        </div>
        <div contenteditable="true" role="textbox" data-composer></div><div role="button" aria-label="Nhấn Enter để gửi" data-send style="width:10px;height:10px"></div></div>
        \(composerScript)
        <script>history.replaceState(null, '', '/t/42/');</script>
        """)
        let rowsResult = try await run(.list, "messenger", in: webView)
        let rows = try XCTUnwrap(rowsResult["conversations"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["id"] as? String, "42")
        XCTAssertEqual(rows.first?["name"] as? String, "Hùng Trần")

        let read = try await run(.read, "messenger", in: webView)
        XCTAssertEqual((read["conversation"] as? [String: Any])?["name"] as? String, "Hùng Trần")
        let messages = try XCTUnwrap(read["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["text"] as? String }, ["Chào", "Mai gặp nhé", "Ok", "[Hình ảnh]"])
        XCTAssertEqual(messages.map { $0["me"] as? Bool }, [false, false, true, true])
        XCTAssertEqual(messages.map { $0["from"] as? String }, ["Hùng", "Hùng", "Tôi", "Tôi"])
    }

    func testUnsupportedServiceIsReported() async throws {
        let webView = try await load("<p>x</p>")
        do {
            _ = try await run(.list, "discord", in: webView)
            XCTFail("listed an unsupported service")
        } catch let error as ControlError {
            XCTAssertEqual(error.code, "unsupported")
        }
    }
}
