import WebKit
import XCTest
@testable import ChatDock

final class MaintenanceTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID()

    func testCacheTrimClearsInOrderUntilUnderLimit() {
        let cache: [UUID: Int64] = [a: 400, b: 300, c: 200]
        XCTAssertEqual(CacheTrimmer.plan(cache: cache, order: [c, a, b], limit: 500), [c, a])
        XCTAssertEqual(CacheTrimmer.plan(cache: cache, order: [a, b, c], limit: 900), [])
        XCTAssertEqual(CacheTrimmer.plan(cache: cache, order: [b], limit: 100), [b], "only accounts in order are touched")
        XCTAssertEqual(CacheTrimmer.plan(cache: [a: 0, b: 900], order: [a, b], limit: 500), [b], "empty caches are skipped")
    }

    func testMemoryGuardReloadsRunawayAndLongRunningPages() {
        let now = Date()
        let gb: UInt64 = 1 << 30
        func action(_ footprint: UInt64, loadedHoursAgo: Double = 1, seenMinutesAgo: Double = 60,
                    reloadedMinutesAgo: Double? = nil) -> MemoryGuard.Action {
            MemoryGuard.action(
                footprint: footprint, loadedAt: now.addingTimeInterval(-loadedHoursAgo * 3600),
                lastSeen: now.addingTimeInterval(-seenMinutesAgo * 60),
                lastReload: reloadedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }, now: now
            )
        }
        XCTAssertEqual(action(1 * gb), .none)
        XCTAssertEqual(action(3 * gb), .limit, "runaway page, however recently loaded")
        XCTAssertEqual(action(18 * gb, seenMinutesAgo: 0), .limit, "being seen is checked by the caller")
        XCTAssertEqual(action(3 * gb, reloadedMinutesAgo: 10), .none, "a page that grows straight back waits")
        XCTAssertEqual(action(3 * gb, reloadedMinutesAgo: 31), .limit)
        XCTAssertEqual(action(2 * gb, loadedHoursAgo: 13), .refresh)
        XCTAssertEqual(action(2 * gb, loadedHoursAgo: 11), .none, "not running long enough")
        XCTAssertEqual(action(1 * gb, loadedHoursAgo: 48), .none, "still small")
        XCTAssertEqual(action(2 * gb, loadedHoursAgo: 13, seenMinutesAgo: 5), .none, "looked at a moment ago")
        XCTAssertEqual(MemoryGuard.action(footprint: 2 * gb, loadedAt: nil, lastSeen: .distantPast, lastReload: nil, now: now), .none)
    }

    func testCacheRepairSpotsCutOffScriptsOncePerCooldown() {
        let domains = ["discord.com", "127.0.0.1"]
        XCTAssertTrue(CacheRepair.isBrokenScript(
            message: "SyntaxError: Unexpected end of script", source: "discord.com/assets/web.js", domains: domains))
        XCTAssertTrue(CacheRepair.isBrokenScript(
            message: "SyntaxError: Multiline comment was not closed properly", source: "127.0.0.1:18766/app.js", domains: domains))
        XCTAssertFalse(CacheRepair.isBrokenScript(
            message: "TypeError: undefined is not an object", source: "discord.com/assets/web.js", domains: domains))
        XCTAssertFalse(CacheRepair.isBrokenScript(
            message: "SyntaxError: Unexpected end of script", source: "ads.example.com/x.js", domains: domains),
            "other sites' scripts are not ours to repair")
        XCTAssertFalse(CacheRepair.isBrokenScript(message: "SyntaxError: x", source: "", domains: domains))
        XCTAssertFalse(CacheRepair.isBrokenScript(
            message: "SyntaxError: JSON Parse error: Unexpected EOF", source: "discord.com/assets/web.js", domains: domains),
            "bad data handed to JSON.parse is not a broken file")
        XCTAssertFalse(CacheRepair.isBrokenScript(
            message: "SyntaxError: Invalid regular expression: missing )", source: "discord.com/assets/web.js", domains: domains))
        let now = Date()
        XCTAssertTrue(CacheRepair.mayRepair(last: nil, now: now))
        XCTAssertFalse(CacheRepair.mayRepair(last: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(CacheRepair.mayRepair(last: now.addingTimeInterval(-CacheRepair.cooldown), now: now))
    }

    func testAwakeLimitSleepsLongestUnusedThatCanSleep() {
        let now = Date()
        let d = UUID()
        let awake = [
            AwakeLimit.Candidate(id: a, lastActive: now.addingTimeInterval(-100), canSleep: false),
            AwakeLimit.Candidate(id: b, lastActive: now.addingTimeInterval(-50), canSleep: true),
            AwakeLimit.Candidate(id: c, lastActive: now.addingTimeInterval(-80), canSleep: true),
            AwakeLimit.Candidate(id: d, lastActive: now, canSleep: true),
        ]
        XCTAssertEqual(AwakeLimit.toSleep(awake, limit: 3), [c])
        XCTAssertEqual(AwakeLimit.toSleep(awake, limit: 2), [c, b])
        XCTAssertEqual(AwakeLimit.toSleep(awake, limit: 1), [c, b, d], "accounts that cannot sleep stay over the limit")
        XCTAssertEqual(AwakeLimit.toSleep(awake, limit: 0), [], "0 means no limit")
        XCTAssertEqual(AwakeLimit.toSleep(awake, limit: 4), [])
    }

    func testSleepCheckPicksLongestAsleepPastInterval() {
        let now = Date()
        let asleep = [(id: a, since: now.addingTimeInterval(-600)), (id: b, since: now.addingTimeInterval(-2000)),
                      (id: c, since: now.addingTimeInterval(-60))]
        XCTAssertEqual(SleepCheck.next(asleep: asleep, interval: 300, now: now), b)
        XCTAssertNil(SleepCheck.next(asleep: asleep, interval: 3000, now: now))
        var zalo = Account(serviceID: "zalo", name: "Z", sleepPolicy: .smart)
        XCTAssertFalse(SleepCheck.eligible(zalo))
        zalo.serviceID = "telegram"
        XCTAssertTrue(SleepCheck.eligible(zalo))
        zalo.sleepPolicy = .alwaysAwake
        XCTAssertFalse(SleepCheck.eligible(zalo), "only Smart sleep accounts are checked")
    }

    func testTrackerRulesApplyOnlyWhereAllowed() {
        var account = Account(serviceID: "gmail", name: "G")
        XCTAssertFalse(TrackerRules.applies(to: account, enabled: false))
        XCTAssertTrue(TrackerRules.applies(to: account, enabled: true))
        account.blockTrackers = false
        XCTAssertFalse(TrackerRules.applies(to: account, enabled: true))
        for service in ["zalo", "zalo-oa", "youtube"] {
            XCTAssertFalse(TrackerRules.applies(to: Account(serviceID: service, name: "x"), enabled: true), service)
        }
        let json = try? JSONSerialization.jsonObject(with: Data(TrackerRules.json.utf8)) as? [[String: Any]]
        XCTAssertEqual(json?.count, TrackerRules.domains.count)
        XCTAssertEqual(Set(TrackerRules.domains).count, TrackerRules.domains.count, "no duplicates")
    }

    // MARK: Backup

    private func backup(_ accounts: [Account], workspaces: [Workspace] = [], settings: AppSettings = AppSettings()) -> SettingsBackup {
        SettingsBackup(appVersion: "test", exportedAt: Date(timeIntervalSince1970: 1_700_000_000),
                       accounts: accounts, workspaces: workspaces, settings: settings)
    }

    func testBackupRoundTripKeepsAccountOptions() throws {
        var account = Account(serviceID: "telegram", name: "Shop", sleepPolicy: .smart, zoom: 1.25)
        account.color = .teal
        account.note = "số 0901"
        account.customCSS = ".x{}"
        account.proxy = ProxySettings(kind: .socks5, host: "10.0.0.1", port: 1080, username: "u")
        account.blockTrackers = false
        let workspace = Workspace(name: "Bán hàng")
        account.workspaceID = workspace.id
        var settings = AppSettings()
        settings.awakeLimit = 3
        let data = try backup([account], workspaces: [workspace], settings: settings).encoded()
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.lowercased().contains("password"))
        let decoded = try SettingsBackup.decode(data)
        XCTAssertEqual(decoded.accounts, [account])
        XCTAssertEqual(decoded.workspaces, [workspace])
        XCTAssertEqual(decoded.settings.awakeLimit, 3)
    }

    func testDecodeRejectsOtherFiles() {
        XCTAssertThrowsError(try SettingsBackup.decode(Data("{\"accounts\":[]}".utf8)))
        XCTAssertThrowsError(try SettingsBackup.decode(Data("not json".utf8)))
        var newer = backup([])
        newer.version = 99
        XCTAssertThrowsError(try SettingsBackup.decode(try newer.encoded())) { error in
            XCTAssertEqual(error as? SettingsBackup.ImportError, .newerVersion)
        }
        XCTAssertThrowsError(try SettingsBackup.decode(Data(count: SettingsBackup.maxFileSize + 1))) { error in
            XCTAssertEqual(error as? SettingsBackup.ImportError, .tooLarge)
        }
    }

    func testImportPlanSkipsExistingAndInvalidAndCleansValues() {
        let existing = Account(serviceID: "zalo", name: "Có sẵn")
        let fresh = Account(serviceID: "messenger", name: "  ")
        var unknown = Account(serviceID: "not-a-service", name: "?")
        unknown.customURL = "https://x.test"
        var fileURL = Account(serviceID: ServiceCatalog.customID, name: "F")
        fileURL.customURL = "file:///etc/passwd"
        var custom = Account(serviceID: ServiceCatalog.customID, name: "Web", zoom: 9)
        custom.customURL = "https://shop.example.com/"
        custom.homeURL = "https://evil.test/"
        custom.sound = "../../x"
        custom.proxy = ProxySettings(host: "", port: 0)
        custom.iconStyle = .image
        custom.iconText = "  abc  "
        custom.iconRevision = 3
        custom.pageIconFetched = true
        let ghostWorkspace = UUID()
        custom.workspaceID = ghostWorkspace
        let reserved = Account(serviceID: "telegram", name: "T")

        let plan = backup([existing, fresh, unknown, fileURL, custom, reserved])
            .plan(existing: [existing], workspaces: [], reserved: [reserved.id])
        XCTAssertEqual(plan.alreadyPresent, 1)
        XCTAssertEqual(plan.invalid, 2)
        XCTAssertEqual(plan.accounts.count, 3)
        XCTAssertEqual(plan.accounts[0].name, "Messenger", "blank names get the service name")
        let cleaned = plan.accounts[1]
        XCTAssertNil(cleaned.homeURL, "home page must stay on the account's own site")
        XCTAssertEqual(cleaned.zoom, 2.5)
        XCTAssertEqual(cleaned.sound, NotificationSounds.standard)
        XCTAssertNil(cleaned.proxy)
        XCTAssertNil(cleaned.workspaceID, "unknown workspace is dropped")
        XCTAssertEqual(cleaned.iconStyle, .service, "pictures are not part of a backup")
        XCTAssertEqual(cleaned.iconText, "ab")
        XCTAssertFalse(cleaned.pageIconFetched, "a custom page fetches its icon again after import")
        XCTAssertEqual(cleaned.iconRevision, 0)
        XCTAssertNotEqual(plan.accounts[2].id, reserved.id, "an id whose old data may remain gets a new one")
    }

    func testImportPlanAddsNewWorkspacesAndKeepsMembership() {
        let local = Workspace(name: "Công việc")
        let incoming = Workspace(name: "   ", symbol: "not-a-symbol")
        var account = Account(serviceID: "slack", name: "S")
        account.workspaceID = incoming.id
        var other = Account(serviceID: "slack", name: "S2")
        other.workspaceID = local.id
        let plan = backup([account, other], workspaces: [local, incoming]).plan(existing: [], workspaces: [local])
        XCTAssertEqual(plan.workspaces.map(\.id), [incoming.id])
        XCTAssertEqual(plan.workspaces.first?.name, "Nhóm")
        XCTAssertEqual(plan.workspaces.first?.symbol, Workspace.symbols[0])
        XCTAssertEqual(plan.accounts.map(\.workspaceID), [incoming.id, local.id])
    }

    func testImportingSettingsKeepsThisMacsOwn() {
        var local = AppSettings()
        local.lockEnabled = true
        local.autoLockMinutes = 5
        local.globalHotKey = HotKeyCombo(keyCode: 49, modifiers: [.command, .option], key: "Space")
        local.browserBundleID = "com.google.Chrome"
        local.cacheLimitMB = 1000
        local.blockTrackers = true
        var other = AppSettings()
        other.sleepAfterMinutes = 90
        other.awakeLimit = 5
        other.quietHoursEnabled = true
        other.lockEnabled = false
        other.browserBundleID = "org.mozilla.firefox"
        let merged = local.importing(other)
        XCTAssertEqual(merged.sleepAfterMinutes, 90)
        XCTAssertEqual(merged.awakeLimit, 5)
        XCTAssertTrue(merged.quietHoursEnabled)
        XCTAssertTrue(merged.lockEnabled)
        XCTAssertEqual(merged.autoLockMinutes, 5)
        XCTAssertEqual(merged.globalHotKey, local.globalHotKey)
        XCTAssertEqual(merged.browserBundleID, "com.google.Chrome")
        XCTAssertEqual(merged.cacheLimitMB, 1000)
        XCTAssertTrue(merged.blockTrackers)
    }

    func testResetKeepsOnlyAppLock() {
        var settings = AppSettings()
        settings.lockEnabled = true
        settings.autoLockMinutes = 1
        settings.lockWithScreen = false
        settings.awakeLimit = 3
        settings.doNotDisturb = true
        settings.sidebarExpanded = true
        let reset = settings.resetToDefaults()
        var expected = AppSettings()
        expected.lockEnabled = true
        expected.autoLockMinutes = 1
        expected.lockWithScreen = false
        XCTAssertEqual(reset, expected)
    }

    func testOldProfilesDecodeWithNewDefaults() throws {
        let json = #"{"accounts":[{"id":"B293574B-FC61-46B1-A2ED-64905D1BC1DE","serviceID":"telegram"}],"settings":{"dockBadge":false}}"#
        let profile = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.awakeAccountIDs, [])
        XCTAssertEqual(profile.realtimeAccountIDs, [])
        XCTAssertTrue(profile.accounts[0].blockTrackers)
        XCTAssertFalse(profile.settings.blockTrackers)
        XCTAssertEqual(profile.settings.awakeLimit, 0)
        XCTAssertTrue(profile.settings.reopenAwakeAccounts)
        XCTAssertFalse(profile.settings.sidebarExpanded)
        XCTAssertEqual(profile.settings.sidebarWidth, 84)
        XCTAssertEqual(profile.settings.sidebarExpandedWidth, 224)
        XCTAssertNil(profile.settings.browserBundleID)

        var saved = profile
        saved.realtimeAccountIDs = [profile.accounts[0].id]
        let round = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(round.realtimeAccountIDs, [profile.accounts[0].id])
    }

    // MARK: Diagnostics & versions

    func testDiagnosticsExportJoinsRotatedAndCurrentLog() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("diagnostics.jsonl")
        try "{\"event\":\"old\"}\n".write(to: log.appendingPathExtension("old"), atomically: true, encoding: .utf8)
        try "{\"event\":\"new\"}\n".write(to: log, atomically: true, encoding: .utf8)
        let text = DiagnosticsExport.text(log: log, header: ["ChatDock 1"])
        XCTAssertEqual(text, "# ChatDock 1\n{\"event\":\"old\"}\n{\"event\":\"new\"}\n")
        XCTAssertEqual(DiagnosticsExport.text(log: folder.appendingPathComponent("none"), header: []), "\n")
    }

    func testVersionHistoryMatchesInfoPlist() throws {
        let plist = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Info.plist")
        let info = try XCTUnwrap(NSDictionary(contentsOf: plist))
        XCTAssertEqual(VersionHistory.all.first?.version, info["CFBundleShortVersionString"] as? String)
        XCTAssertEqual(Set(VersionHistory.all.map(\.version)).count, VersionHistory.all.count)
    }
}

/// Runs the tracker rule list in a real WKWebView. A custom URL scheme stands in for the network,
/// so the test sees exactly which requests WebKit let through.
@MainActor
final class TrackerBlockingTests: XCTestCase {
    private final class Server: NSObject, WKURLSchemeHandler {
        var hosts: [String] = []

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            let url = task.request.url!
            hosts.append(url.host ?? "")
            let isPage = url.path == "/" || url.path.isEmpty
            let body = isPage ? Data(page.utf8) : Data("ok".utf8)
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": isPage ? "text/html; charset=utf-8" : "text/plain",
                "Access-Control-Allow-Origin": "*",
            ])!)
            task.didReceive(body)
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

        let page = """
        <script>
        Promise.allSettled([
          fetch('trk://www.google-analytics.com/collect'),
          fetch('trk://stats.g.doubleclick.net/x'),
          fetch('trk://cdn.example.org/app.js'),
          fetch('trk://example-google-analytics.com/notatracker'),
        ]).then(r => { window.done = r.map(x => x.status).join(); });
        </script>
        """
    }

    private func run(rules: WKContentRuleList?, pageHost: String) async throws -> (hosts: [String], statuses: String) {
        let server = Server()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(server, forURLScheme: "trk")
        if let rules { config.userContentController.add(rules) }
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        webView.load(URLRequest(url: URL(string: "trk://\(pageHost)/")!))
        var statuses = ""
        let deadline = Date().addingTimeInterval(10)
        while statuses.isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
            statuses = (try? await webView.evaluateJavaScript("window.done || ''")) as? String ?? ""
        }
        return (server.hosts, statuses)
    }

    func testBlocksListedThirdPartyHostsOnly() async throws {
        let store = try XCTUnwrap(WKContentRuleListStore(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("chatdock-rules-\(UUID().uuidString)")))
        let compiled = await TrackerRules.load(from: store)
        let rules = try XCTUnwrap(compiled, "rule list must compile")

        let plain = try await run(rules: nil, pageHost: "shop.example.com")
        XCTAssertTrue(plain.hosts.contains("www.google-analytics.com"), "without rules every request goes out")

        let blocked = try await run(rules: rules, pageHost: "shop.example.com")
        XCTAssertEqual(blocked.statuses, "rejected,rejected,fulfilled,fulfilled")
        XCTAssertFalse(blocked.hosts.contains("www.google-analytics.com"))
        XCTAssertFalse(blocked.hosts.contains("stats.g.doubleclick.net"))
        XCTAssertTrue(blocked.hosts.contains("cdn.example.org"))
        XCTAssertTrue(blocked.hosts.contains("example-google-analytics.com"), "lookalike domains are not blocked")

        // A tracker domain's own pages are first-party and keep working.
        let firstParty = try await run(rules: rules, pageHost: "analytics.google-analytics.com")
        XCTAssertTrue(firstParty.hosts.contains("www.google-analytics.com"))
    }
}
