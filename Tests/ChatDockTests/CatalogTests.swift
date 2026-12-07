import WebKit
import XCTest
@testable import ChatDock

final class CatalogTests: XCTestCase {
    private var iconFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/ServiceIcons")
    }

    func testCatalogShape() {
        let ids = ServiceCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate ids")
        XCTAssertEqual(ServiceCatalog.all.filter { $0.group != nil }.count, 24)
        XCTAssertEqual(ServiceCatalog.all.filter { $0.group == .popular }.map(\.id),
                       ["zalo", "messenger", "instagram", "discord", "whatsapp", "telegram"])
        XCTAssertTrue(ServiceCatalog.all.filter { $0.group == .popular }.allSatisfy { !$0.experimental })
        XCTAssertEqual(ServiceCatalog.find("nope").id, ServiceCatalog.customID)

        for service in ServiceCatalog.all where !service.isCustom {
            let url = URL(string: service.url)
            XCTAssertEqual(url?.scheme, "https", service.id)
            XCTAssertTrue(url?.belongs(to: service.domains) ?? false, "\(service.id) start page outside its domains")
            XCTAssertFalse(service.glyph.isEmpty && service.symbol == nil, "\(service.id) has no fallback tile")
        }
    }

    func testEveryServiceWithoutDrawnLogoHasAnIcon() {
        let drawnOnly: Set = ["tiktok-shop", "linkedin"]
        for service in ServiceCatalog.all where !service.isCustom && !drawnOnly.contains(service.id) {
            let file = iconFolder.appendingPathComponent(service.id + ".png")
            XCTAssertNotNil(NSImage(contentsOf: file), "missing icon \(service.id)")
        }
    }

    func testSearchIgnoresAccentsAndMatchesKeywords() {
        func ids(_ query: String) -> [String] { ServiceCatalog.all.filter { $0.matches(query) }.map(\.id) }
        XCTAssertTrue(ids("zalo").contains("zalo-oa"))
        XCTAssertTrue(ids("BÁN HÀNG").contains("shopee-seller"))
        XCTAssertTrue(ids("ban hang").contains("pancake"))
        XCTAssertEqual(ids("twitter"), ["x"])
        XCTAssertTrue(ids("email").contains("gmail"))
        XCTAssertTrue(ids("lich").contains("google-calendar"))
        XCTAssertTrue(ids("mạng xã hội").contains("tiktok"))
        XCTAssertTrue(ids("khong co dich vu nay").isEmpty)
        XCTAssertEqual(ids("").count, ServiceCatalog.all.count)
    }

    func testSignInPagesStayInApp() {
        for url in [
            "https://accounts.google.com/o/oauth2/v2/auth?client_id=1",
            "https://login.microsoftonline.com/common/oauth2/authorize",
            "https://www.facebook.com/v19.0/dialog/oauth?client_id=1",
            "https://www.facebook.com/login.php",
            "https://appleid.apple.com/auth/authorize",
            "https://id.zalo.me/account?continue=x",
        ] {
            XCTAssertTrue(ServiceCatalog.isSignInPage(URL(string: url)!), url)
        }
        for url in [
            "https://www.facebook.com/somepage",
            "https://google.com/search?q=1",
            "https://evilaccounts.google.com.example.com/",
            "https://example.com/login",
        ] {
            XCTAssertFalse(ServiceCatalog.isSignInPage(URL(string: url)!), url)
        }
    }

    func testHomePageOverridesStartButNotDomains() throws {
        var account = Account(serviceID: "custom", name: "Shop", customURL: "https://www.tammi.vn/")
        XCTAssertEqual(account.allowedDomains, ["tammi.vn"])
        account.homeURL = "https://www.tammi.vn/inbox?tab=2"
        XCTAssertEqual(account.startURL.absoluteString, "https://www.tammi.vn/inbox?tab=2")
        XCTAssertEqual(account.defaultURL.absoluteString, "https://www.tammi.vn/")
        XCTAssertEqual(account.allowedDomains, ["tammi.vn"])
        let decoded = try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(account))
        XCTAssertEqual(decoded.homeURL, account.homeURL)

        var zalo = Account(serviceID: "zalo", name: "Zalo")
        XCTAssertEqual(zalo.startURL.absoluteString, "https://chat.zalo.me/")
        zalo.homeURL = "https://chat.zalo.me/?c=1"
        XCTAssertEqual(zalo.startURL.absoluteString, "https://chat.zalo.me/?c=1")
    }

    func testCustomAddressNormalization() {
        XCTAssertEqual(AddAccountView.normalize("tammi.vn"), "https://tammi.vn")
        XCTAssertEqual(AddAccountView.normalize(" http://a.b/c "), "http://a.b/c")
        XCTAssertNil(AddAccountView.normalize("ftp://a.b"))
        XCTAssertNil(AddAccountView.normalize("   "))
    }

    @MainActor
    func testZaloCleanupHidesOnlyDownloadBanners() async throws {
        let zalo = ServiceCatalog.find("zalo")
        let script = try XCTUnwrap(Scripts.cleanup(css: zalo.css, hideByText: zalo.hideByText))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(
            source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let html = """
            <div class="web-change-device-banner" id="a">Tải Zalo PC để xem đầy đủ tin nhắn</div>
            <div class="system-banner__container" id="b">Tải Zalo PC để có trải nghiệm hoàn chỉnh hơn</div>
            <div class="system-banner__container" id="c">Mất kết nối mạng</div>
            <script>
              setTimeout(() => {
                const late = document.createElement('div');
                late.className = 'system-banner__container'; late.id = 'd'; late.textContent = 'Zalo PC';
                document.body.appendChild(late);
              }, 200);
            </script>
            """
        webView.loadHTMLString(html, baseURL: URL(string: "https://chat.zalo.me/")!)
        let probe = "['a','b','c','d'].map((id) => { const e = document.getElementById(id); return e ? getComputedStyle(e).display : 'missing'; }).join()"
        var result = ""
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(100))
            result = (try? await webView.evaluateJavaScript(probe) as? String) ?? ""
            if result == "none,none,block,none" { break }
        }
        XCTAssertEqual(result, "none,none,block,none")
    }
}
