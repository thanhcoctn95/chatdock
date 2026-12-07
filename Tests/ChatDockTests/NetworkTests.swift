import Carbon.HIToolbox
import Network
import WebKit
import XCTest
@testable import ChatDock

@MainActor
final class NetworkTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.close() }
        windows.removeAll()
    }

    private func makeWebView(store: WKWebsiteDataStore? = nil, scripts: [WKUserScript] = []) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store ?? .nonPersistent()
        for script in scripts { config.userContentController.addUserScript(script) }
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFrontRegardless()
        windows.append(window)
        return webView
    }

    /// A TCP server that records the first bytes each client sends, then hangs up.
    private final class FakeProxy: @unchecked Sendable {
        let listener: NWListener
        private let lock = NSLock()
        private var received: [Data] = []

        init() throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                    if let data { self?.record(data) }
                    connection.cancel()
                }
            }
        }

        private func record(_ data: Data) {
            lock.lock(); received.append(data); lock.unlock()
        }

        var first: Data? {
            lock.lock(); defer { lock.unlock() }
            return received.first
        }

        func start() async throws -> Int {
            listener.start(queue: .global())
            for _ in 0..<100 {
                if let port = listener.port?.rawValue, port != 0 { return Int(port) }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw URLError(.cannotConnectToHost)
        }
    }

    private func firstRequest(through kind: ProxyKind) async throws -> Data? {
        let proxy = try FakeProxy()
        defer { proxy.listener.cancel() }
        let port = try await proxy.start()
        let store = WKWebsiteDataStore.nonPersistent()
        store.proxyConfigurations = ProxyFactory.configurations(
            for: ProxySettings(kind: kind, host: "127.0.0.1", port: port), password: nil
        )
        XCTAssertEqual(store.proxyConfigurations.count, 1)
        let webView = makeWebView(store: store)
        webView.load(URLRequest(url: URL(string: "http://chatdock-proxy-test.example/")!))
        for _ in 0..<100 where proxy.first == nil { try await Task.sleep(for: .milliseconds(50)) }
        return proxy.first
    }

    func testHTTPProxyReceivesTheRequest() async throws {
        let received = try await firstRequest(through: .http)
        let data = try XCTUnwrap(received, "nothing reached the proxy")
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("CONNECT chatdock-proxy-test.example:80"), text)
    }

    func testSOCKS5ProxyReceivesTheGreeting() async throws {
        let received = try await firstRequest(through: .socks5)
        let data = try XCTUnwrap(received, "nothing reached the proxy")
        XCTAssertEqual(data.first, 0x05, "SOCKS version byte")
    }

    func testInvalidProxyIsIgnored() {
        XCTAssertTrue(ProxyFactory.configurations(for: nil, password: nil).isEmpty)
        XCTAssertTrue(ProxyFactory.configurations(for: ProxySettings(host: " ", port: 80), password: nil).isEmpty)
        XCTAssertTrue(ProxyFactory.configurations(for: ProxySettings(host: "a", port: 0), password: nil).isEmpty)
        XCTAssertTrue(ProxyFactory.configurations(for: ProxySettings(host: "a", port: 70_000), password: nil).isEmpty)
        XCTAssertFalse(ProxyFactory.configurations(for: ProxySettings(host: "a", port: 1080), password: nil).isEmpty)
    }

    private func evaluate(_ policy: WebRTCPolicy, _ script: String) async throws -> String? {
        let scripts = Scripts.webRTC(policy).map {
            [WKUserScript(source: $0, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)]
        } ?? []
        let webView = makeWebView(scripts: scripts)
        webView.loadHTMLString("<iframe id=f srcdoc='<p>x</p>'></iframe>", baseURL: URL(string: "https://www.messenger.com/")!)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(50))
            let ready = try? await webView.evaluateJavaScript("document.readyState === 'complete' && !!document.getElementById('f').contentWindow.document.body")
            if ready as? Bool == true { break }
        }
        return try await webView.evaluateJavaScript(script) as? String
    }

    func testWebRTCNormalLeavesPeerConnectionAlone() async throws {
        let result = try await evaluate(.normal, "typeof RTCPeerConnection + ',' + new RTCPeerConnection().getConfiguration().iceTransportPolicy")
        XCTAssertEqual(result, "function,all")
    }

    func testWebRTCRelayOnlyForcesRelay() async throws {
        let result = try await evaluate(.relayOnly, """
            const pc = new RTCPeerConnection({ iceServers: [], iceTransportPolicy: 'all' });
            const first = pc.getConfiguration().iceTransportPolicy;
            pc.setConfiguration({ iceServers: [], iceTransportPolicy: 'all' });
            const second = pc.getConfiguration().iceTransportPolicy;
            const viaConstructor = new pc.constructor().getConfiguration().iceTransportPolicy;
            const leaked = Object.getPrototypeOf(RTCPeerConnection) !== Function.prototype;
            [first, second, viaConstructor, pc instanceof RTCPeerConnection, leaked].join()
            """)
        XCTAssertEqual(result, "relay,relay,relay,true,false")
    }

    func testWebRTCDisabledRemovesPeerConnectionInFramesToo() async throws {
        let result = try await evaluate(.disabled, """
            RTCPeerConnection = function () {};
            [typeof window.RTCPeerConnection, typeof window.webkitRTCPeerConnection,
             typeof document.getElementById('f').contentWindow.RTCPeerConnection].join()
            """)
        XCTAssertEqual(result, "undefined,undefined,undefined")
    }

    func testFindReportsMatches() async throws {
        let webView = makeWebView()
        webView.loadHTMLString("<p>Xin chào Lan, hẹn gặp lúc 9 giờ</p>", baseURL: nil)
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(50))
            if (try? await webView.evaluateJavaScript("document.readyState")) as? String == "complete" { break }
        }
        let configuration = WKFindConfiguration()
        configuration.caseSensitive = false
        // Find only sees laid-out text; the first frame may not be drawn yet.
        var ready = false
        for _ in 0..<60 where !ready {
            ready = try await webView.find("Lan", configuration: configuration).matchFound
            if !ready { try await Task.sleep(for: .milliseconds(50)) }
        }
        XCTAssertTrue(ready)
        for query in ["HẸN GẶP", "hen gap", "chao lan"] {
            let found = try await webView.find(query, configuration: configuration)
            XCTAssertTrue(found.matchFound, query)
        }
        let missing = try await webView.find("không có", configuration: configuration)
        XCTAssertFalse(missing.matchFound)
    }
}

final class HotKeyAndWorkspaceTests: XCTestCase {
    private func key(_ characters: String, code: Int, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: UInt16(code))!
    }

    func testHotKeyFromEvent() throws {
        let combo = try XCTUnwrap(HotKeyCombo(event: key("m", code: kVK_ANSI_M, [.command, .option])))
        XCTAssertEqual(combo.display, "⌥⌘M")
        XCTAssertEqual(combo.carbonModifiers, UInt32(cmdKey | optionKey))
        XCTAssertEqual(combo.keyCode, UInt16(kVK_ANSI_M))

        let space = try XCTUnwrap(HotKeyCombo(event: key(" ", code: kVK_Space, [.control, .shift, .capsLock])))
        XCTAssertEqual(space.display, "⌃⇧Space")
        XCTAssertEqual(space.carbonModifiers, UInt32(controlKey | shiftKey))

        XCTAssertNil(HotKeyCombo(event: key("m", code: kVK_ANSI_M, [])), "needs a modifier")
        XCTAssertNil(HotKeyCombo(event: key("m", code: kVK_ANSI_M, [.shift])), "shift alone is not enough")
        XCTAssertNil(HotKeyCombo(event: key("\u{1b}", code: kVK_Escape, [.command])))

        let decoded = try JSONDecoder().decode(HotKeyCombo.self, from: JSONEncoder().encode(combo))
        XCTAssertEqual(decoded, combo)
    }

    @MainActor
    func testGlobalHotKeyRegisters() {
        let hotKey = GlobalHotKey {}
        let combo = HotKeyCombo(keyCode: UInt16(kVK_F19), modifiers: [.command, .control, .option, .shift], key: "F19")
        XCTAssertTrue(hotKey.register(combo))
        XCTAssertEqual(hotKey.registered, combo)
        XCTAssertTrue(hotKey.register(nil))
        XCTAssertNil(hotKey.registered)
    }

    func testWorkspaceFiltering() {
        let work = Workspace(name: "Công việc"), shop = Workspace(name: "Bán hàng")
        var a = Account(serviceID: "zalo", name: "A"); a.workspaceID = work.id
        var b = Account(serviceID: "zalo", name: "B"); b.workspaceID = shop.id
        let c = Account(serviceID: "telegram", name: "C")
        var orphan = Account(serviceID: "telegram", name: "D"); orphan.workspaceID = UUID()
        let all = [a, b, c, orphan]
        XCTAssertEqual(Profile.accounts(all, in: nil, of: [work, shop]).map(\.name), ["A", "B", "C", "D"])
        XCTAssertEqual(Profile.accounts(all, in: work.id, of: [work, shop]).map(\.name), ["A"])
        XCTAssertEqual(Profile.accounts(all, in: shop.id, of: [work, shop]).map(\.name), ["B"])
        XCTAssertEqual(Profile.accounts(all, in: UUID(), of: [work, shop]).count, 4, "deleted workspace shows everything")
    }

    func testOldAccountsAndProfilesDecode() throws {
        let json = #"{"accounts":[{"id":"B293574B-FC61-46B1-A2ED-64905D1BC1DE","serviceID":"telegram","name":"Telegram"}]}"#
        let profile = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.accounts.first?.webRTC, .normal)
        XCTAssertNil(profile.accounts.first?.proxy)
        XCTAssertNil(profile.accounts.first?.workspaceID)
        XCTAssertTrue(profile.workspaces.isEmpty)
        XCTAssertNil(profile.currentWorkspaceID)
        XCTAssertNil(profile.settings.globalHotKey)

        var account = try XCTUnwrap(profile.accounts.first)
        account.proxy = ProxySettings(kind: .socks5, host: "10.0.0.1", port: 1080, username: "u")
        account.webRTC = .relayOnly
        account.workspaceID = UUID()
        let encoded = try JSONEncoder().encode(account)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("password"))
        XCTAssertEqual(try JSONDecoder().decode(Account.self, from: encoded), account)
    }

    func testOnlyNetworkChangesNeedANewSession() {
        let base = Account(serviceID: "zalo", name: "Z")
        var renamed = base; renamed.name = "Z2"; renamed.workspaceID = UUID(); renamed.zoom = 1.2
        XCTAssertFalse(renamed.needsNewSession(comparedTo: base))
        var proxied = base; proxied.proxy = ProxySettings(host: "h", port: 1)
        XCTAssertTrue(proxied.needsNewSession(comparedTo: base))
        var webRTC = base; webRTC.webRTC = .disabled
        XCTAssertTrue(webRTC.needsNewSession(comparedTo: base))
    }
}
