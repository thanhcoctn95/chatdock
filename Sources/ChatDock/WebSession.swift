import AppKit
import WebKit

@MainActor
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WebSession?

    init(_ target: WebSession) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.receive(message)
    }
}

/// One signed-in account: a web view backed by its own persistent website data store.
@MainActor
final class WebSession: NSObject {
    let accountID: UUID
    let webView: WKWebView
    var lastActive = Date()
    var allowedDomains: [String]
    var mediaAccess: MediaAccess

    private weak var model: AppModel?
    private var activeState: Bool?
    private var popups: [PopupWindow] = []
    private var activeDownloads: [ObjectIdentifier: DownloadItem] = [:]
    /// Downloads started by a sub-frame (ads, embeds) rather than the service itself; always confirmed.
    private var untrustedDownloads = Set<ObjectIdentifier>()
    private var lastAutoClick = Date.distantPast
    private var autoClickJS: String?

    /// When the last main-frame load failed (offline, proxy down…); nil once a load succeeds.
    private(set) var loadFailedAt: Date?
    private(set) var lastAutoReload = Date.distantPast
    /// WebSockets the page has open right now, as reported by the page shim.
    private(set) var openSockets = 0
    /// The current document has had a live WebSocket at some point.
    private(set) var hadSocket = false
    /// Since when the page has had no open WebSocket after having had one.
    private(set) var socketsClosedSince: Date?
    /// When the current document finished loading.
    private(set) var finishedAt: Date?
    /// When the current document replaced the previous one, finished loading or not.
    private(set) var committedAt: Date?
    /// Reloads in a row because the page never came to life; reset once a WebSocket opens.
    private(set) var stuckReloads = 0
    /// Retries in a row of a page whose load failed; reset once a load finishes.
    private var failedRetries = 0
    /// The last navigation ChatDock or the user started, as opposed to one the page started.
    private var ownNavigation: WKNavigation?
    private var keepsRenderingWhenCovered = false
    /// When the main frame started loading, to time the load.
    private var navigationStartedAt: Date?
    /// Script errors reported by the current document, kept to `maxScriptErrors` even if the page
    /// posts them itself.
    private var scriptErrors = 0
    private static let maxScriptErrors = 10
    /// Since when WebKit has reported the page's process as not answering.
    private(set) var unresponsiveSince: Date?
    /// ChatDock ended the page's process itself, so its termination is not a crash.
    private var endedProcess = false

    /// The WebContent process drawing this page (WebKit SPI); 0 when unknown.
    var processID: pid_t {
        guard webView.responds(to: NSSelectorFromString("_webProcessIdentifier")) else { return 0 }
        return (webView.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0
    }

    init(account: Account, model: AppModel, trackerRules: WKContentRuleList? = nil) {
        accountID = account.id
        autoClickJS = Scripts.autoClickJS(account.service.autoClick)
        allowedDomains = account.allowedDomains
        mediaAccess = account.mediaAccess
        self.model = model

        let config = WKWebViewConfiguration()
        let store = WKWebsiteDataStore(forIdentifier: account.id)
        store.proxyConfigurations = ProxyFactory.configurations(
            for: account.proxy, password: account.proxy?.username.isEmpty == false ? ProxyKeychain.password(for: account.id) : nil
        )
        config.websiteDataStore = store
        config.applicationNameForUserAgent = Scripts.applicationNameForUserAgent
        // Leaves WebKit's popup blocker on: window.open only works from a real click.
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.isElementFullscreenEnabled = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let controller = config.userContentController
        Self.installScripts(in: controller, for: account)
        if let trackerRules { controller.add(trackerRules) }

        webView = WKWebView(frame: .zero, configuration: config)
        appliedOptions = PageOptions(account)
        appliedTrackerRules = trackerRules
        super.init()

        let proxy = ScriptMessageProxy(self)
        controller.add(proxy, contentWorld: .page, name: "chatdock")
        controller.add(proxy, contentWorld: .defaultClient, name: "chatdockProbe")

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.isInspectable = true
        keepsRenderingWhenCovered = account.service.keepsRenderingWhenCovered
        if keepsRenderingWhenCovered { Self.setOcclusionDetection(webView, enabled: false) }
        webView.pageZoom = account.zoom
        webView.underPageBackgroundColor = .windowBackgroundColor
        webView.appearance = account.effectiveAppearance.nsAppearance
        webView.load(URLRequest(url: account.startURL))
    }

    /// Options that can change while the page is open.
    struct PageOptions: Equatable {
        var css: String
        var muted: Bool
        var appearance: PageAppearance

        init(_ account: Account) {
            css = account.pageCSS
            muted = account.muteAudio
            appearance = account.effectiveAppearance
        }
    }

    private var appliedOptions: PageOptions
    private var appliedTrackerRules: WKContentRuleList?

    /// Takes effect for the page's next requests; already loaded resources stay.
    func setTrackerRules(_ list: WKContentRuleList?) {
        guard list !== appliedTrackerRules else { return }
        let controller = webView.configuration.userContentController
        if let old = appliedTrackerRules { controller.remove(old) }
        if let list { controller.add(list) }
        appliedTrackerRules = list
    }

    /// A sign-in or other popup window is open.
    var hasPopups: Bool { !popups.isEmpty }

    /// WebKit SPI (macOS): with detection off the page counts as visible while its window is merely
    /// covered. Minimised or closed windows still count as hidden.
    private static func setOcclusionDetection(_ webView: WKWebView, enabled: Bool) {
        let selector = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        guard webView.responds(to: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(webView.method(for: selector), to: Setter.self)(webView, selector, enabled)
    }

    private var renderingHolds = 0

    /// An AI assistant is working in the page or waiting for the user to confirm a send, so it must stay awake.
    var isControlled: Bool { renderingHolds > 0 }

    /// Runs `body` with the page rendering even while the ChatDock window is covered. Pages that
    /// draw through animation frames (Telegram) otherwise never react to anything done to them
    /// in the background.
    func keepingRendering<T>(_ body: () async throws -> T) async rethrows -> T {
        renderingHolds += 1
        if renderingHolds == 1, !keepsRenderingWhenCovered { Self.setOcclusionDetection(webView, enabled: false) }
        defer {
            renderingHolds -= 1
            if renderingHolds == 0, !keepsRenderingWhenCovered { Self.setOcclusionDetection(webView, enabled: true) }
        }
        return try await body()
    }

    private static func installScripts(in controller: WKUserContentController, for account: Account) {
        if let webRTC = Scripts.webRTC(account.webRTC) {
            controller.addUserScript(WKUserScript(
                source: webRTC, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page
            ))
        }
        controller.addUserScript(WKUserScript(
            source: Scripts.muteAudio(account.muteAudio), injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page
        ))
        if UserDefaults.standard.bool(forKey: "debugCaptureErrors") {
            controller.addUserScript(WKUserScript(source: """
                window.__errs = [];
                addEventListener('error', (e) => __errs.push('E ' + (e.message || e.type) + ' @' + (e.filename || (e.target && (e.target.src || e.target.href)) || '') + ':' + (e.lineno || '')), true);
                addEventListener('unhandledrejection', (e) => __errs.push('R ' + String(e.reason && (e.reason.stack || e.reason.message) || e.reason).slice(0, 300)));
                const ce = console.error, cw = console.warn;
                console.error = function (...a) { __errs.push('C ' + a.map(String).join(' ').slice(0, 300)); return ce.apply(this, a); };
                console.warn = function (...a) { __errs.push('W ' + a.map(String).join(' ').slice(0, 200)); return cw.apply(this, a); };
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        if let clear = Scripts.clearStaleStorage(account.service.staleStorageKeys) {
            controller.addUserScript(WKUserScript(
                source: clear, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient
            ))
        }
        controller.addUserScript(WKUserScript(
            source: Scripts.pageShim, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page
        ))
        controller.addUserScript(WKUserScript(
            source: Scripts.userStyle(account.pageCSS), injectionTime: .atDocumentStart,
            forMainFrameOnly: true, in: .defaultClient
        ))
        controller.addUserScript(WKUserScript(
            source: Scripts.probe(account.service.probe), injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: .defaultClient
        ))
        if let cleanup = Scripts.cleanup(css: account.service.css, hideByText: account.service.hideByText, autoClick: account.service.autoClick) {
            controller.addUserScript(WKUserScript(
                source: cleanup, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
            ))
        }
    }

    /// Applies appearance, CSS and mute to the open page, and to later page loads.
    func apply(_ account: Account) {
        let options = PageOptions(account)
        guard options != appliedOptions else { return }
        let old = appliedOptions
        appliedOptions = options
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        Self.installScripts(in: controller, for: account)
        if options.appearance != old.appearance { webView.appearance = options.appearance.nsAppearance }
        if options.css != old.css {
            webView.evaluateJavaScript(Scripts.applyStyleCall(options.css), in: nil, in: .defaultClient)
        }
        if options.muted != old.muted {
            webView.evaluateJavaScript(Scripts.muteCall(options.muted), in: nil, in: .page)
        }
    }

    /// On a call, sharing the camera/mic, or downloading: putting it to sleep would cut that off.
    var isBusy: Bool {
        !activeDownloads.isEmpty
            || webView.cameraCaptureState != .none
            || webView.microphoneCaptureState != .none
    }

    func teardown() {
        for popup in popups { popup.close() }
        popups.removeAll()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.configuration.userContentController.removeAllUserScripts()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    func setActive(_ active: Bool, force: Bool = false) {
        guard force || activeState != active else { return }
        activeState = active
        webView.evaluateJavaScript("window.__chatdock && window.__chatdock.setActive(\(active))")
        if active { lastActive = Date() }
    }

    func clickNotification(_ id: String) {
        guard let literal = try? String(data: JSONEncoder().encode(id), encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.__chatdock && window.__chatdock.click(\(literal))")
    }

    func load(_ url: URL) { ownNavigation = webView.load(URLRequest(url: url)) }

    /// Leaving the page runs its unload handlers, which is how a site learns the tab closed.
    func unloadForQuit() {
        for popup in popups { popup.close() }
        webView.load(URLRequest(url: URL(string: "about:blank")!))
    }
    func reload() { ownNavigation = webView.reload() }

    /// A hung page never handles a reload request, and a process that went through sleep can keep
    /// failing every reload, so the process is ended instead; WebKit then reports it terminated
    /// and `webViewWebContentProcessDidTerminate` loads the page again in a fresh one.
    func forceReload(reason: String = "hang") {
        if !restartProcess(reason: reason) { reload() }
    }

    private func restartProcess(reason: String) -> Bool {
        let pid = processID
        guard pid > 0, Darwin.kill(pid, SIGKILL) == 0 else { return false }
        endedProcess = true
        model?.log.write("webcontent.killed", ["account": accountID.uuidString, "reason": reason])
        return true
    }

    private func endUnresponsive(_ outcome: String) {
        guard let since = unresponsiveSince else { return }
        unresponsiveSince = nil
        model?.log.write("webcontent.responsive", ["account": accountID.uuidString, "outcome": outcome])
        model?.performance.record(PerfEvent(
            kind: .webHang, account: accountID, duration: Date().timeIntervalSince(since), detail: outcome
        ))
        model?.setUnresponsive(accountID, false)
    }

    /// Reload started by ChatDock rather than the user: reloads the page, or loads `fallback`
    /// when nothing usable was ever shown (the very first load failed).
    /// `fromOrigin` skips the cache for the page itself.
    /// `retry`: the page's last load failed. `freshProcess`: only a new process gives all of its
    /// memory back. A popup shares the page's process, so a page with one open is only reloaded.
    func autoReload(fallback: URL, reason: String, stuck: Bool = false, retry: Bool = false,
                    fromOrigin: Bool = false, freshProcess: Bool = false) {
        lastAutoReload = Date()
        if stuck { stuckReloads += 1 }
        if retry { failedRetries += 1 }
        resetRealtime()
        guard let url = webView.url, Self.isWebScheme(url) else { return load(fallback) }
        let attempt = stuck ? stuckReloads : retry ? failedRetries : 0
        if freshProcess || ConnectionWatch.restartsProcess(attempt: attempt), !hasPopups,
           restartProcess(reason: reason) { return }
        ownNavigation = fromOrigin ? webView.reloadFromOrigin() : webView.reload()
    }

    /// The page stopped being watched for staying without a socket, so a reload by hand no longer
    /// needs a fresh process.
    func forgetStuck() { stuckReloads = 0 }

    private func resetRealtime() {
        openSockets = 0
        hadSocket = false
        socketsClosedSince = nil
    }
    func setZoom(_ zoom: Double) { webView.pageZoom = zoom }

    func clearWebsiteData() async {
        let store = webView.configuration.websiteDataStore
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// Only the service's own top-level page may talk to the app. Iframes (ads, embeds) and
    /// popup windows share the same message handlers, so they are rejected here.
    private func isTrusted(_ message: WKScriptMessage) -> Bool {
        guard message.webView === webView else { return false }
        let origin = message.frameInfo.securityOrigin
        return Self.trusts(
            isMainFrame: message.frameInfo.isMainFrame, scheme: origin.protocol, host: origin.host,
            domains: allowedDomains
        )
    }

    nonisolated static func trusts(isMainFrame: Bool, scheme: String, host: String, domains: [String]) -> Bool {
        guard isMainFrame, ["http", "https"].contains(scheme.lowercased()) else { return false }
        return Self.host(host, belongsTo: domains)
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard isTrusted(message) else {
            model?.log.write("message.rejected", [
                "account": accountID.uuidString,
                "mainFrame": message.frameInfo.isMainFrame,
                "ownView": message.webView === webView,
            ])
            return
        }
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "hello":
            activeState = nil
            resetRealtime()
            model?.refreshActivity(of: self)
        case "realtime":
            let open = max(0, (body["open"] as? NSNumber)?.intValue ?? 0)
            openSockets = open
            if open > 0 {
                if !hadSocket { model?.noteRealtime(accountID) }
                hadSocket = true
                stuckReloads = 0
                socketsClosedSince = nil
            } else if hadSocket, socketsClosedSince == nil {
                socketsClosedSince = Date()
            }
        case "notify":
            // Which option names the page filled in (never their values): tells apart a page that
            // sends no text from one that hides it somewhere the shim does not read.
            model?.log.write("notify.shape", [
                "account": accountID.uuidString, "fields": body["fields"] as? String ?? "",
                "bodyType": body["bodyType"] as? String ?? "",
            ])
            model?.handleNotification(
                accountID: accountID,
                notificationID: body["id"] as? String ?? UUID().uuidString,
                title: body["title"] as? String ?? "",
                body: body["body"] as? String ?? "",
                tag: body["tag"] as? String ?? "",
                icon: body["icon"] as? String ?? "",
                silent: body["silent"] as? Bool ?? false
            )
        case "scriptError":
            let message = String((body["message"] as? String ?? "").prefix(300))
            let source = String((body["source"] as? String ?? "").prefix(200))
            if CacheRepair.isBrokenScript(message: message, source: source, domains: allowedDomains) {
                model?.repairCache(accountID)
            }
            guard scriptErrors < Self.maxScriptErrors else { return }
            scriptErrors += 1
            let line = (body["line"] as? NSNumber)?.intValue ?? 0
            model?.performance.record(PerfEvent(
                kind: .scriptError, account: accountID, name: message,
                detail: source.isEmpty ? "" : line > 0 ? "\(source):\(line)" : source
            ))
        case "close":
            if let id = body["id"] as? String {
                model?.notifier.remove(accountID: accountID, notificationID: id)
            }
        case "unread":
            let count = (body["count"] as? NSNumber)?.intValue ?? 0
            model?.setUnread(accountID: accountID, count: max(0, count), dot: body["indirect"] as? Bool ?? false)
        case "autoclick":
            // The page only detects; the app clicks. The cooldown lives here because the
            // page reloads after "Kích hoạt" (fresh JS world) and isolated-world storage
            // does not persist, so any page-local throttle turns into a click storm.
            guard Date().timeIntervalSince(lastAutoClick) >= 45,
                  let js = autoClickJS else { return }
            let text = body["text"] as? String ?? ""
            Task { [weak self] in
                guard let self else { return }
                let clicked = (try? await self.webView.evaluateJavaScript(js, in: nil, contentWorld: .defaultClient)) as? Bool
                guard clicked == true else { return }
                self.lastAutoClick = Date()
                self.model?.log.write("page.autoclick", ["account": self.accountID.uuidString, "text": text])
            }
        default:
            break
        }
    }

    fileprivate func popupClosed(_ popup: PopupWindow) {
        popups.removeAll { $0 === popup }
    }

    fileprivate func adopt(_ download: WKDownload, untrusted: Bool) {
        download.delegate = self
        let key = ObjectIdentifier(download)
        activeDownloads[key] = model?.downloads.track(download, accountID: accountID)
        if untrusted { untrustedDownloads.insert(key) }
    }

    @discardableResult
    private func finish(_ download: WKDownload) -> DownloadItem? {
        untrustedDownloads.remove(ObjectIdentifier(download))
        return activeDownloads.removeValue(forKey: ObjectIdentifier(download))
    }

    nonisolated static func host(_ host: String, belongsTo domains: [String]) -> Bool {
        let host = host.lowercased()
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Facebook wraps outbound links in l.facebook.com/l.php?u=<target>.
    nonisolated static func unwrapRedirect(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased(), host.hasPrefix("l."), url.path == "/l.php",
              let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "u" })?.value,
              let unwrapped = URL(string: target), isWebScheme(unwrapped)
        else { return nil }
        return unwrapped
    }

    nonisolated static func isWebScheme(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    nonisolated static func isInternalScheme(_ url: URL) -> Bool {
        ["about", "blob", "data", "javascript"].contains(url.scheme?.lowercased() ?? "")
    }

    /// Schemes a page must never hand to macOS, even on a click.
    nonisolated static func isBlockedScheme(_ url: URL) -> Bool {
        ["file", "x-apple.systempreferences", "applescript", "javascript", "vbscript"]
            .contains(url.scheme?.lowercased() ?? "")
    }

    static func openExternally(_ url: URL) {
        AppModel.shared.openExternally(unwrapRedirect(url) ?? url)
    }

    /// File types a chat attachment link is downloaded as, rather than opened in the browser.
    /// Pictures and plain web pages are left out: those are meant to be looked at.
    nonisolated static let downloadExtensions: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "xlsm", "ppt", "pptx", "csv", "rtf", "odt", "ods", "odp",
        "pages", "numbers", "key", "epub", "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz",
        "dmg", "pkg", "iso", "apk", "ipa", "exe", "msi", "mp3", "m4a", "wav", "aac", "flac", "ogg",
        "mp4", "mov", "m4v", "avi", "mkv", "webm", "psd", "ai", "sketch", "fig", "heic", "raw", "svg", "eps",
    ]

    /// A link to a file rather than a page: a known file extension, or a query asking for a download.
    nonisolated static func looksLikeFile(_ url: URL) -> Bool {
        guard isWebScheme(url) else { return false }
        if downloadExtensions.contains(url.pathExtension.lowercased()) { return true }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.contains { item in
            let name = item.name.lowercased()
            let value = (item.value ?? "").lowercased()
            return (name == "dl" && value == "1") || (name == "download" && ["1", "true", ""].contains(value))
                || (name == "response-content-disposition" && value.hasPrefix("attachment"))
        }
    }

    /// `sourceFrame` is imported as non-optional but WebKit sometimes leaves it nil; reading it
    /// through KVC avoids the crash. Unknown counts as not the page itself.
    static func cameFromMainFrame(_ action: WKNavigationAction) -> Bool {
        (action.value(forKey: "sourceFrame") as? WKFrameInfo)?.isMainFrame ?? false
    }

    /// Starts a download in this account (its cookies, its proxy) and lists it under Downloads.
    fileprivate func startDownload(_ url: URL, untrusted: Bool) {
        webView.startDownload(using: URLRequest(url: url)) { [weak self] download in
            self?.adopt(download, untrusted: untrusted)
        }
    }

    nonisolated static func uniqueDownloadURL(for filename: String, in folder: URL? = nil) -> URL {
        let folder = folder ?? AppSettings.systemDownloads
        let clean = filename
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        let name = clean.isEmpty ? "download" : clean
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = folder.appendingPathComponent(numbered)
            index += 1
        }
        return candidate
    }

    /// Shared by the account view and its popups.
    static func responsePolicy(for response: WKNavigationResponse) -> WKNavigationResponsePolicy {
        if let http = response.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        return response.canShowMIMEType ? .allow : .download
    }
}

extension WebSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload { return .download }
        guard let url = navigationAction.request.url else { return .allow }
        if Self.isBlockedScheme(url) { return .cancel }
        if Self.isInternalScheme(url) { return .allow }
        let clicked = navigationAction.navigationType == .linkActivated
        if !Self.isWebScheme(url) {
            // tel:, mailto:, zalo:, tg:… are only handed to macOS when the user clicked them.
            if clicked { NSWorkspace.shared.open(url) }
            return .cancel
        }
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if mainFrame, clicked, !ServiceCatalog.isSignInPage(url),
           Self.unwrapRedirect(url) != nil || !url.belongs(to: allowedDomains) {
            let target = Self.unwrapRedirect(url) ?? url
            if Self.looksLikeFile(target) {
                startDownload(target, untrusted: false)
            } else {
                Self.openExternally(target)
            }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        Self.responsePolicy(for: navigationResponse)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        adopt(download, untrusted: !(navigationAction.targetFrame?.isMainFrame ?? true))
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        adopt(download, untrusted: !navigationResponse.isForMainFrame)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        model?.setLoading(accountID: accountID, true)
        navigationStartedAt = Date()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        activeState = nil
        scriptErrors = 0
        finishedAt = nil
        committedAt = Date()
        model?.pageCommitted(accountID)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        model?.setLoading(accountID: accountID, false)
        if let started = navigationStartedAt {
            navigationStartedAt = nil
            model?.performance.pageLoaded(accountID, seconds: Date().timeIntervalSince(started))
        }
        loadFailedAt = nil
        failedRetries = 0
        finishedAt = Date()
        activeState = nil
        model?.refreshActivity(of: self)
        model?.pageFinishedLoading(accountID)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        model?.setLoading(accountID: accountID, false)
        logFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        model?.setLoading(accountID: accountID, false)
        // A link or redirect the page started that never got through leaves the loaded page as it
        // was; only a load ChatDock or the user asked for leaves nothing usable behind.
        logFailure(error, pageStillShown: finishedAt != nil && navigation !== ownNavigation)
    }

    // WKNavigationDelegatePrivate: WebKit calls these when the page's process stops answering
    // (about 3 s without a reply, usually while input is waiting) and when it answers again.
    @objc(_webViewWebProcessDidBecomeUnresponsive:)
    func webViewWebProcessDidBecomeUnresponsive(_ webView: WKWebView) {
        guard unresponsiveSince == nil else { return }
        unresponsiveSince = Date()
        model?.log.write("webcontent.unresponsive", ["account": accountID.uuidString])
        model?.setUnresponsive(accountID, true)
    }

    @objc(_webViewWebProcessDidBecomeResponsive:)
    func webViewWebProcessDidBecomeResponsive(_ webView: WKWebView) {
        endUnresponsive("tự hết")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        endUnresponsive("đã tải lại")
        model?.log.write("webcontent.terminated", ["account": accountID.uuidString])
        // Ending a hung page is already recorded as webHang, and a stuck one as a reload.
        if endedProcess { endedProcess = false } else {
            model?.performance.record(PerfEvent(kind: .webCrash, account: accountID))
        }
        reload()
    }

    private func logFailure(_ error: Error, pageStillShown: Bool = false) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return }
        if !pageStillShown { loadFailedAt = Date() }
        navigationStartedAt = nil
        model?.performance.record(PerfEvent(
            kind: .pageError, account: accountID, name: "\(nsError.domain) \(nsError.code)", detail: nsError.localizedDescription
        ))
        model?.log.write("navigation.failed", [
            "account": accountID.uuidString, "domain": nsError.domain, "code": nsError.code,
        ])
    }
}

extension WebSession: WKUIDelegate {
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if Self.isBlockedScheme(url) { return nil }
            let fromPage = Self.cameFromMainFrame(navigationAction)
            if navigationAction.shouldPerformDownload, Self.isWebScheme(url) || url.scheme?.lowercased() == "blob" {
                startDownload(url, untrusted: !fromPage)
                return nil
            }
            if Self.isWebScheme(url) {
                if !ServiceCatalog.isSignInPage(url), Self.unwrapRedirect(url) != nil || !url.belongs(to: allowedDomains) {
                    let target = Self.unwrapRedirect(url) ?? url
                    if Self.looksLikeFile(target) {
                        startDownload(target, untrusted: !fromPage)
                    } else {
                        Self.openExternally(target)
                    }
                    return nil
                }
            } else if !Self.isInternalScheme(url), !url.absoluteString.isEmpty {
                NSWorkspace.shared.open(url)
                return nil
            }
        }
        let popup = PopupWindow(configuration: configuration, features: windowFeatures, owner: self)
        popups.append(popup)
        return popup.webView
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        _ = await present(alert, in: webView)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Huỷ")
        return await present(alert, in: webView) == .alertFirstButtonReturn
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host
        alert.informativeText = prompt
        let field = NSTextField(string: defaultText ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Huỷ")
        return await present(alert, in: webView) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        let response: NSApplication.ModalResponse
        if let window = webView.window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }
        return response == .OK ? panel.urls : nil
    }

    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        guard frame.isMainFrame || Self.host(frame.securityOrigin.host, belongsTo: allowedDomains),
              Self.host(origin.host, belongsTo: allowedDomains)
        else { return .deny }
        switch mediaAccess {
        case .allow: return .grant
        case .deny: return .deny
        case .ask: return .prompt
        }
    }

    private func present(_ alert: NSAlert, in webView: WKWebView) async -> NSApplication.ModalResponse {
        guard let window = webView.window else { return alert.runModal() }
        return await alert.beginSheetModal(for: window)
    }
}

extension WebSession: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let untrusted = untrustedDownloads.contains(ObjectIdentifier(download))
        let ask = untrusted || (model?.settings.askDownloadLocation ?? false)
        let item = activeDownloads[ObjectIdentifier(download)]
        let folder = model?.settings.downloadsURL ?? AppSettings.systemDownloads
        guard ask else {
            model?.log.write("download.started", ["account": accountID.uuidString])
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = Self.uniqueDownloadURL(for: suggestedFilename, in: folder)
            item?.begin(at: url)
            model?.downloadStarted()
            return url
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.uniqueDownloadURL(for: suggestedFilename, in: folder).lastPathComponent
        panel.directoryURL = folder
        if untrusted {
            panel.message = "Một khung nhúng trong trang muốn tải tệp này về. Chỉ lưu nếu bạn tin nguồn này."
        }
        NSApp.activate()
        let response = await panel.begin()
        guard response == .OK, let url = panel.url else {
            if let item = finish(download) { model?.downloads.discard(item) }
            return nil
        }
        if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.removeItem(at: url) }
        model?.log.write("download.started", ["account": accountID.uuidString, "asked": true])
        item?.begin(at: url)
        model?.downloadStarted()
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        let item = finish(download)
        item?.finish()
        model?.downloadFinished(accountID: accountID, file: item?.destination)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let nsError = error as NSError
        finish(download)?.fail(cancelled: nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
        model?.log.write("download.failed", ["account": accountID.uuidString, "code": (error as NSError).code])
    }
}

/// Window opened by `window.open` / `target=_blank` for links that stay on the account's own site.
@MainActor
final class PopupWindow: NSObject, NSWindowDelegate, WKUIDelegate, WKNavigationDelegate {
    let webView: WKWebView
    private let window: NSWindow
    private weak var owner: WebSession?
    private var shown = false

    init(configuration: WKWebViewConfiguration, features: WKWindowFeatures, owner: WebSession) {
        self.owner = owner
        webView = WKWebView(frame: .zero, configuration: configuration)
        let width = features.width?.doubleValue ?? 1000
        let height = features.height?.doubleValue ?? 760
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: max(width, 420), height: max(height, 320)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: true
        )
        super.init()
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.isInspectable = true
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.title = "Đang tải…"
        window.center()
        // A popup that never navigates anywhere visible (e.g. about:blank used as a handle) is
        // closed instead of lingering invisibly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, !self.shown else { return }
            self.close()
        }
    }

    func close() { window.close() }

    private func showIfNeeded() {
        guard !shown else { return }
        shown = true
        window.makeKeyAndOrderFront(nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        if navigationAction.shouldPerformDownload { return .download }
        if WebSession.isBlockedScheme(url) { return .cancel }
        if WebSession.isInternalScheme(url) { return .allow }
        let domains = owner?.allowedDomains ?? []
        if !WebSession.isWebScheme(url) {
            if navigationAction.navigationType == .linkActivated || !shown { NSWorkspace.shared.open(url) }
            if !shown { close() }
            return .cancel
        }
        if WebSession.unwrapRedirect(url) != nil
            || (!shown && !url.belongs(to: domains) && !ServiceCatalog.isSignInPage(url)) {
            let target = WebSession.unwrapRedirect(url) ?? url
            if WebSession.looksLikeFile(target), let owner {
                owner.startDownload(target, untrusted: !WebSession.cameFromMainFrame(navigationAction))
            } else {
                WebSession.openExternally(target)
            }
            if !shown { close() }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let policy = WebSession.responsePolicy(for: navigationResponse)
        if policy == .allow, navigationResponse.isForMainFrame { showIfNeeded() }
        return policy
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        owner?.adopt(download, untrusted: !(navigationAction.targetFrame?.isMainFrame ?? true))
        if !shown { close() }
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        owner?.adopt(download, untrusted: !navigationResponse.isForMainFrame)
        if !shown { close() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        window.title = webView.title?.isEmpty == false ? webView.title! : (webView.url?.host ?? "")
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url, !WebSession.isBlockedScheme(url) {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) { close() }

    func windowWillClose(_ notification: Notification) {
        webView.stopLoading()
        owner?.popupClosed(self)
    }
}
