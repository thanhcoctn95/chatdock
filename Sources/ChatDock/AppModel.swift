import AppKit
import Combine
import ServiceManagement
import SwiftUI
import WebKit

enum Panel {
    case web, inbox, settings
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var accounts: [Account] = []
    @Published var settings = AppSettings() {
        didSet {
            guard settings != oldValue else { return }
            saveProfile()
            applyDockBadge()
            if settings.inboxKeepDays != oldValue.inboxKeepDays { inbox.prune(keepDays: settings.inboxKeepDays); refreshInbox() }
        }
    }
    @Published private(set) var selectedID: UUID?
    @Published var panel: Panel = .web {
        didSet { if panel != oldValue { updateActivity() } }
    }
    @Published private(set) var unread: [UUID: Int] = [:]
    @Published private(set) var awake: Set<UUID> = []
    @Published private(set) var loading: Set<UUID> = []
    @Published private(set) var inboxUnread = 0
    @Published private(set) var inboxRevision = 0
    @Published var showingAddAccount = false
    @Published var showingPalette = false
    @Published var sidebarVisibility = NavigationSplitViewVisibility.all
    @Published var editingAccount: Account?
    @Published var pendingDelete: Account?

    let stack = WebStackHostView()
    let paths = AppPaths()
    let notifier = Notifier()
    let downloads = DownloadCenter()
    let log: DiagnosticsLog
    let inbox: InboxStore
    weak var window: NSWindow?

    private var sessions: [UUID: WebSession] = [:]
    private var sleepTimer: Timer?
    private var recentNotifications: [String: Date] = [:]
    private var observers: [NSObjectProtocol] = []
    private var pendingStoreRemovals: [UUID] = []

    private init() {
        log = DiagnosticsLog(url: paths.diagnostics)
        inbox = InboxStore(url: paths.inbox)
    }

    // MARK: Lifecycle

    func bootstrap() {
        loadProfile()
        log.write("launch", ["accounts": accounts.count, "version": Bundle.main.shortVersion])
        inbox.prune(keepDays: settings.inboxKeepDays)
        refreshInbox()
        // Nothing has opened these stores yet in this process, so WebKit can delete them now.
        let leftovers = pendingStoreRemovals
        Task { for id in leftovers { await removeDataStore(id) } }

        if selectedID == nil || account(selectedID!) == nil { selectedID = accounts.first?.id }
        if let selectedID { wake(selectedID) }
        var delay = 0.0
        for account in accounts where account.id != selectedID && account.sleepPolicy == .alwaysAwake {
            delay += 0.7
            let id = account.id
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.wake(id) }
        }

        sleepTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sleepIdleAccounts() }
        }
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateActivity()
                    self?.markSelectedRead()
                }
            })
        }
        updateActivity()
    }

    func shutdown() {
        saveProfile()
        log.write("quit")
    }

    // MARK: Accounts

    var selectedAccount: Account? { selectedID.flatMap(account) }
    var selectedSession: WebSession? { selectedID.flatMap { sessions[$0] } }
    var totalUnread: Int { accounts.filter(\.showBadge).reduce(0) { $0 + (unread[$1.id] ?? 0) } }

    func account(_ id: UUID) -> Account? { accounts.first { $0.id == id } }

    func defaultName(for service: ServiceDefinition) -> String {
        let count = accounts.filter { $0.serviceID == service.id }.count
        let base = service.isCustom ? "Trang web" : service.name
        return count == 0 ? base : "\(base) \(count + 1)"
    }

    func addAccount(serviceID: String, name: String, customURL: String?, sleepPolicy: SleepPolicy) {
        let service = ServiceCatalog.find(serviceID)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var fallback = defaultName(for: service)
        if service.isCustom, let host = customURL.flatMap(URL.init(string:))?.host {
            fallback = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        let account = Account(
            serviceID: service.id,
            name: trimmed.isEmpty ? fallback : trimmed,
            customURL: service.isCustom ? customURL : nil,
            sleepPolicy: sleepPolicy
        )
        accounts.append(account)
        saveProfile()
        log.write("account.added", ["account": account.id.uuidString, "service": service.id])
        select(account.id)
    }

    func update(_ id: UUID, _ change: (inout Account) -> Void) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let old = accounts[index]
        var updated = old
        change(&updated)
        guard updated != old else { return }
        accounts[index] = updated
        saveProfile()
        if let session = sessions[id] {
            session.mediaAccess = updated.mediaAccess
            session.allowedDomains = updated.allowedDomains
            if updated.zoom != old.zoom { session.setZoom(updated.zoom) }
            if updated.defaultURL != old.defaultURL { session.load(updated.startURL) }
        }
        if !updated.notificationsEnabled { notifier.removeAll(accountID: id) }
        applyDockBadge()
        updateActivity()
    }

    func move(_ id: UUID, by offset: Int) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard accounts.indices.contains(target) else { return }
        accounts.swapAt(index, target)
        saveProfile()
        arrangeStack()
    }

    func removeAccount(_ id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let session = sessions[id]
        accounts.remove(at: index)
        if selectedID == id {
            selectedID = accounts.isEmpty ? nil : accounts[min(index, accounts.count - 1)].id
        }
        inbox.delete(account: id)
        notifier.removeAll(accountID: id)
        saveProfile()
        refreshInbox()
        log.write("account.removed", ["account": id.uuidString])
        if let selectedID { select(selectedID) } else { arrangeStack(); updateActivity() }
        // Recorded before anything else so a crash or quit mid-way still cleans up next launch.
        pendingStoreRemovals.append(id)
        saveProfile()
        Task {
            await session?.clearWebsiteData()
            self.sleep(id)
            // WebKit refuses to delete a store while a web content process still holds it.
            try? await Task.sleep(for: .seconds(3))
            await self.removeDataStore(id)
        }
    }

    private func removeDataStore(_ id: UUID) async {
        // WebKit crashes (null main RunLoop in removeDataStoreWithIdentifierImpl) if this is the
        // first WebKit call in the process; creating any data store initializes it first.
        _ = WKWebsiteDataStore.nonPersistent()
        do {
            try await WKWebsiteDataStore.remove(forIdentifier: id)
            log.write("datastore.removed", ["account": id.uuidString])
        } catch {
            let alreadyGone = await !WKWebsiteDataStore.allDataStoreIdentifiers.contains(id)
            log.write("datastore.remove.failed", [
                "account": id.uuidString, "error": "\(error)", "alreadyGone": alreadyGone,
            ])
            guard alreadyGone else { return }
        }
        pendingStoreRemovals.removeAll { $0 == id }
        saveProfile()
    }

    func signOut(_ id: UUID) {
        guard account(id) != nil else { return }
        log.write("account.signout", ["account": id.uuidString])
        Task {
            if let session = sessions[id] {
                await session.clearWebsiteData()
                session.load(account(id)?.startURL ?? URL(string: "about:blank")!)
            } else {
                await WKWebsiteDataStore(forIdentifier: id)
                    .removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            }
            unread[id] = nil
            applyDockBadge()
        }
    }

    // MARK: Selection & sessions

    func select(_ id: UUID) {
        guard account(id) != nil else { return }
        if let previous = selectedID, previous != id { sessions[previous]?.lastActive = Date() }
        selectedID = id
        panel = .web
        saveProfile()
        wake(id)
        sessions[id]?.lastActive = Date()
        arrangeStack()
        updateActivity()
        focusSelected()
        markSelectedRead()
    }

    func select(index: Int) {
        guard accounts.indices.contains(index) else { return }
        select(accounts[index].id)
    }

    func selectNeighbor(_ offset: Int) {
        guard !accounts.isEmpty else { return }
        let current = selectedID.flatMap { id in accounts.firstIndex { $0.id == id } } ?? 0
        select(index: (current + offset + accounts.count) % accounts.count)
    }

    func wake(_ id: UUID) {
        guard sessions[id] == nil, let account = account(id) else { return }
        let session = WebSession(account: account, model: self)
        sessions[id] = session
        awake.insert(id)
        log.write("account.wake", ["account": id.uuidString, "service": account.serviceID])
        arrangeStack()
        updateActivity()
    }

    func sleep(_ id: UUID) {
        guard let session = sessions.removeValue(forKey: id) else { return }
        session.teardown()
        awake.remove(id)
        loading.remove(id)
        unread[id] = nil
        log.write("account.sleep", ["account": id.uuidString])
        applyDockBadge()
        arrangeStack()
    }

    /// Sleep chosen by the user; asks first when that would end a call or a download.
    func requestSleep(_ id: UUID) {
        guard let session = sessions[id] else { return }
        if session.isBusy {
            let alert = NSAlert()
            alert.messageText = "Tài khoản đang gọi hoặc đang tải tệp"
            alert.informativeText = "Cho ngủ bây giờ sẽ ngắt cuộc gọi và huỷ các tệp đang tải. Vẫn tiếp tục?"
            alert.addButton(withTitle: "Cho ngủ")
            alert.addButton(withTitle: "Huỷ")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        sleep(id)
    }

    func reload(_ id: UUID) {
        if let session = sessions[id] { session.reload() } else { wake(id) }
    }

    func goHome(_ id: UUID) {
        guard let account = account(id) else { return }
        if let session = sessions[id] { session.load(account.startURL) } else { select(id) }
    }

    /// Makes the page currently shown the account's start page. Only pages on the service's own
    /// domains qualify, so a sign-in or external page cannot become the home page by accident.
    func setCurrentPageAsHome(_ id: UUID) {
        guard let account = account(id), let url = sessions[id]?.webView.url,
              WebSession.isWebScheme(url), url.belongs(to: account.allowedDomains)
        else { NSSound.beep(); return }
        update(id) { $0.homeURL = url == $0.defaultURL ? nil : url.absoluteString }
        log.write("account.homeSet", ["account": id.uuidString])
    }

    func canSetCurrentPageAsHome(_ id: UUID) -> Bool {
        guard let account = account(id), let url = sessions[id]?.webView.url else { return false }
        return WebSession.isWebScheme(url) && url.belongs(to: account.allowedDomains) && url != account.startURL
    }

    /// Same service and options, but its own empty cookie store: for signing in a second account.
    func duplicate(_ id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let source = accounts[index]
        var copy = Account(
            serviceID: source.serviceID, name: source.name, customURL: source.customURL,
            notificationsEnabled: source.notificationsEnabled, showBadge: source.showBadge,
            sleepPolicy: source.sleepPolicy, zoom: source.zoom, mediaAccess: source.mediaAccess
        )
        let names = Set(accounts.map(\.name))
        var number = 2
        while names.contains("\(source.name) \(number)") { number += 1 }
        copy.name = "\(source.name) \(number)"
        accounts.insert(copy, at: index + 1)
        saveProfile()
        log.write("account.duplicated", ["account": copy.id.uuidString, "service": copy.serviceID])
        select(copy.id)
    }

    func session(for id: UUID) -> WebSession? { sessions[id] }

    func toggleSidebar() {
        withAnimation { sidebarVisibility = sidebarVisibility == .detailOnly ? .all : .detailOnly }
    }

    func reloadSelected() { selectedID.map(reload) }
    func goBack() { selectedSession?.webView.goBack() }
    func goForward() { selectedSession?.webView.goForward() }

    func zoom(by step: Double?) {
        guard let id = selectedID, let current = account(id)?.zoom else { return }
        let next = step.map { min(max(current + $0, 0.5), 2.5) } ?? 1
        update(id) { $0.zoom = (next * 100).rounded() / 100 }
    }

    private func sleepIdleAccounts() {
        let limit = Double(max(settings.sleepAfterMinutes, 1)) * 60
        for account in accounts where account.sleepPolicy == .smart && account.id != selectedID {
            if let session = sessions[account.id], !session.isBusy,
               Date().timeIntervalSince(session.lastActive) > limit {
                sleep(account.id)
            }
        }
    }

    private func arrangeStack() {
        let views = accounts.compactMap { sessions[$0.id]?.webView }
        stack.arrange(views, selected: selectedSession?.webView)
    }

    private func focusSelected() {
        guard panel == .web, let webView = selectedSession?.webView else { return }
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(webView)
        }
    }

    /// Same meaning as a browser tab's visibility: on screen, whether or not the app has focus.
    private func isOnScreen(_ id: UUID) -> Bool {
        guard let window, window.isVisible, !window.isMiniaturized else { return false }
        return panel == .web && selectedID == id
    }

    /// The user is actually looking at this account, so its notifications are already seen.
    private func isViewing(_ id: UUID) -> Bool {
        NSApp.isActive && (window?.isKeyWindow ?? false) && isOnScreen(id)
    }

    func updateActivity() {
        for (id, session) in sessions { session.setActive(isOnScreen(id)) }
        if panel == .web {
            focusSelected()
        } else if let window, window.firstResponder is WKWebView {
            window.makeFirstResponder(window.contentView)
        }
        // The toolbar draws the account title itself. The window title stays empty (not hidden):
        // hiding it also removes the flexible space that keeps the toolbar buttons on the right.
        window?.title = ""
        window?.setAccessibilityTitle(selectedAccount?.name ?? "ChatDock")
    }

    func refreshActivity(of session: WebSession) {
        session.setActive(isOnScreen(session.accountID), force: true)
    }

    func showMainWindow() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        updateActivity()
    }

    func setLoading(accountID: UUID, _ value: Bool) {
        if value { loading.insert(accountID) } else { loading.remove(accountID) }
    }

    func setUnread(accountID: UUID, count: Int) {
        guard unread[accountID] != count else { return }
        unread[accountID] = count
        log.write("unread", ["account": accountID.uuidString, "count": count])
        applyDockBadge()
    }

    private func applyDockBadge() {
        let total = totalUnread
        NSApp.dockTile.badgeLabel = settings.dockBadge && total > 0 ? (total > 999 ? "999+" : "\(total)") : nil
    }

    // MARK: Notifications & inbox

    func handleNotification(accountID: UUID, notificationID: String, title: String, body: String, tag: String, silent: Bool) {
        guard let account = account(accountID) else { return }
        let now = Date()
        recentNotifications = recentNotifications.filter { now.timeIntervalSince($0.value) < 10 }
        let key = "\(accountID.uuidString)|\(tag)|\(title)|\(body)"
        if let seen = recentNotifications[key], now.timeIntervalSince(seen) < 4 { return }
        recentNotifications[key] = now

        let viewing = isViewing(accountID)
        let entryID = inbox.insert(
            accountID: accountID, serviceID: account.serviceID, title: title, body: body,
            notificationID: notificationID, isRead: viewing
        )
        refreshInbox()
        let muted = !settings.notificationsEnabled || settings.doNotDisturb || !account.notificationsEnabled
        log.write("notification", [
            "account": accountID.uuidString, "viewing": viewing, "muted": muted,
            "titleLength": title.count, "bodyLength": body.count,
        ])
        guard !viewing, !muted else { return }
        notifier.post(
            account: account, notificationID: notificationID, entryID: entryID,
            title: title, body: body, sound: settings.playSound && !silent
        )
    }

    func openFromNotification(accountID: UUID, notificationID: String?, entryID: Int64?) {
        guard account(accountID) != nil else { return }
        showMainWindow()
        select(accountID)
        if let entryID { inbox.markRead(id: entryID); refreshInbox() }
        if let notificationID, !notificationID.isEmpty { sessions[accountID]?.clickNotification(notificationID) }
    }

    func open(_ entry: InboxEntry) {
        inbox.markRead(id: entry.id)
        refreshInbox()
        openFromNotification(accountID: entry.accountID, notificationID: entry.notificationID, entryID: nil)
    }

    func markSelectedRead() {
        guard let id = selectedID, isViewing(id) else { return }
        inbox.markRead(account: id)
        notifier.removeAll(accountID: id)
        refreshInbox()
    }

    func refreshInbox() {
        inboxUnread = inbox.unreadCount()
        inboxRevision += 1
    }

    func downloadFinished(accountID: UUID, filename: String?) {
        log.write("download.finished", ["account": accountID.uuidString])
        guard settings.notificationsEnabled, !settings.doNotDisturb else { return }
        notifier.postInfo(title: "Đã tải xong", body: filename ?? "Tệp đã được lưu.")
    }

    // MARK: Settings

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                log.write("launchAtLogin.failed", ["error": "\(error)"])
            }
        }
    }

    // MARK: Persistence

    private func loadProfile() {
        guard let data = try? Data(contentsOf: paths.profile) else { return }
        do {
            let profile = try JSONDecoder().decode(Profile.self, from: data)
            accounts = profile.accounts
            settings = profile.settings
            selectedID = profile.selectedID
            pendingStoreRemovals = profile.pendingStoreRemovals
        } catch {
            log.write("profile.decode.failed", ["error": "\(error)"])
            try? FileManager.default.copyItem(at: paths.profile, to: paths.profile.appendingPathExtension("broken"))
        }
    }

    func saveProfile() {
        var profile = Profile()
        profile.accounts = accounts
        profile.settings = settings
        profile.selectedID = selectedID
        profile.pendingStoreRemovals = pendingStoreRemovals
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(profile) else { return }
        try? data.write(to: paths.profile, options: .atomic)
    }
}

/// Holds every awake account's web view. All stay in the window so background accounts keep
/// running at full speed; only the selected one is visible and receives mouse events.
final class WebStackHostView: NSView {
    private weak var selectedView: NSView?

    override var isFlipped: Bool { true }

    func arrange(_ views: [NSView], selected: NSView?) {
        for view in subviews where !views.contains(where: { $0 === view }) {
            view.removeFromSuperview()
        }
        for view in views where view.superview !== self {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        selectedView = selected
        // Reordering subviews leaves WebKit's hosted layer showing a stale frame, and isHidden
        // throttles the page, so background accounts are made transparent instead.
        for view in subviews { view.alphaValue = view === selected ? 1 : 0 }
    }

    override func layout() {
        super.layout()
        for view in subviews { view.frame = bounds }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let selectedView, selectedView.superview === self else { return nil }
        return selectedView.hitTest(convert(point, from: superview))
    }
}

extension Bundle {
    var shortVersion: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }
}
