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

    private weak var model: AppModel?
    private var activeState: Bool?
    private var popups: [PopupWindow] = []

    init(account: Account, model: AppModel) {
        accountID = account.id
        allowedDomains = account.allowedDomains
        self.model = model

        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: account.id)
        config.applicationNameForUserAgent = Scripts.applicationNameForUserAgent
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.isElementFullscreenEnabled = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let controller = config.userContentController
        controller.addUserScript(WKUserScript(
            source: Scripts.pageShim, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page
        ))
        controller.addUserScript(WKUserScript(
            source: Scripts.probe(account.service.probe), injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: .defaultClient
        ))

        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        let proxy = ScriptMessageProxy(self)
        controller.add(proxy, contentWorld: .page, name: "chatdock")
        controller.add(proxy, contentWorld: .defaultClient, name: "chatdockProbe")

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.isInspectable = true
        webView.pageZoom = account.zoom
        webView.underPageBackgroundColor = .windowBackgroundColor
        webView.load(URLRequest(url: account.startURL))
    }

    func teardown() {
        for popup in popups { popup.close() }
        popups.removeAll()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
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

    func load(_ url: URL) { webView.load(URLRequest(url: url)) }
    func reload() { webView.reload() }
    func setZoom(_ zoom: Double) { webView.pageZoom = zoom }

    func clearWebsiteData() async {
        let store = webView.configuration.websiteDataStore
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "notify":
            model?.handleNotification(
                accountID: accountID,
                notificationID: body["id"] as? String ?? UUID().uuidString,
                title: body["title"] as? String ?? "",
                body: body["body"] as? String ?? "",
                tag: body["tag"] as? String ?? "",
                silent: body["silent"] as? Bool ?? false
            )
        case "close":
            if let id = body["id"] as? String {
                model?.notifier.remove(accountID: accountID, notificationID: id)
            }
        case "unread":
            let count = (body["count"] as? NSNumber)?.intValue ?? 0
            model?.setUnread(accountID: accountID, count: count, title: body["title"] as? String ?? "")
        default:
            break
        }
    }

    fileprivate func popupClosed(_ popup: PopupWindow) {
        popups.removeAll { $0 === popup }
    }

    /// Facebook wraps outbound links in l.facebook.com/l.php?u=<target>.
    static func unwrapRedirect(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased(), host.hasPrefix("l."), url.path == "/l.php",
              let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "u" })?.value
        else { return nil }
        return URL(string: target)
    }

    static func isWebScheme(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    static func isInternalScheme(_ url: URL) -> Bool {
        ["about", "blob", "data", "javascript"].contains(url.scheme?.lowercased() ?? "")
    }

    static func openExternally(_ url: URL) {
        NSWorkspace.shared.open(unwrapRedirect(url) ?? url)
    }

    static func uniqueDownloadURL(for filename: String) -> URL {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let clean = filename.replacingOccurrences(of: "/", with: "-")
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
}

extension WebSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload { return .download }
        guard let url = navigationAction.request.url else { return .allow }
        if Self.isInternalScheme(url) { return .allow }
        if !Self.isWebScheme(url) {
            NSWorkspace.shared.open(url)
            return .cancel
        }
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if mainFrame, navigationAction.navigationType == .linkActivated,
           Self.unwrapRedirect(url) != nil || !url.belongs(to: allowedDomains) {
            Self.openExternally(url)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        model?.setLoading(accountID: accountID, true)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        activeState = nil
        model?.refreshActivity(of: self)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        model?.setLoading(accountID: accountID, false)
        activeState = nil
        model?.refreshActivity(of: self)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        model?.setLoading(accountID: accountID, false)
        logFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        model?.setLoading(accountID: accountID, false)
        logFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        model?.log.write("webcontent.terminated", ["account": accountID.uuidString])
        webView.reload()
    }

    private func logFailure(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return }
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
        if let url = navigationAction.request.url, Self.isWebScheme(url) {
            if Self.unwrapRedirect(url) != nil || !url.belongs(to: allowedDomains) {
                Self.openExternally(url)
                return nil
            }
        } else if let url = navigationAction.request.url, !Self.isInternalScheme(url), url.absoluteString != "" {
            NSWorkspace.shared.open(url)
            return nil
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
        let host = origin.host.lowercased()
        return allowedDomains.contains { host == $0 || host.hasSuffix("." + $0) } ? .grant : .prompt
    }

    private func present(_ alert: NSAlert, in webView: WKWebView) async -> NSApplication.ModalResponse {
        guard let window = webView.window else { return alert.runModal() }
        return await alert.beginSheetModal(for: window)
    }
}

extension WebSession: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let destination = Self.uniqueDownloadURL(for: suggestedFilename)
        model?.log.write("download.started", ["account": accountID.uuidString])
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        model?.downloadFinished(accountID: accountID)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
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
    }

    func close() { window.close() }

    private func showIfNeeded() {
        guard !shown else { return }
        shown = true
        window.makeKeyAndOrderFront(nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        if navigationAction.shouldPerformDownload, let owner {
            owner.webView.startDownload(using: navigationAction.request) { $0.delegate = owner }
            if !shown { close() }
            return .cancel
        }
        if WebSession.isInternalScheme(url) { return .allow }
        let domains = owner?.allowedDomains ?? []
        if !WebSession.isWebScheme(url) || WebSession.unwrapRedirect(url) != nil || (!shown && !url.belongs(to: domains)) {
            WebSession.openExternally(url)
            if !shown { close() }
            return .cancel
        }
        showIfNeeded()
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        window.title = webView.title?.isEmpty == false ? webView.title! : (webView.url?.host ?? "")
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) { close() }

    func windowWillClose(_ notification: Notification) {
        webView.stopLoading()
        owner?.popupClosed(self)
    }
}
