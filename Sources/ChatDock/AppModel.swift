import AppKit
import ChatDockShared
import Combine
import LocalAuthentication
import Network
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum Panel {
    case web, inbox
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var accounts: [Account] = []
    @Published var settings = AppSettings() {
        didSet {
            if !settings.doNotDisturb, settings.doNotDisturbUntil != nil { settings.doNotDisturbUntil = nil }
            guard settings != oldValue else { return }
            saveProfile()
            if settings.focusSchedules != oldValue.focusSchedules { refreshFocus() }
            if settings.doNotDisturb != oldValue.doNotDisturb || settings.doNotDisturbUntil != oldValue.doNotDisturbUntil {
                log.write("doNotDisturb", ["on": settings.doNotDisturb, "timed": settings.doNotDisturbUntil != nil])
                if !isQuiet { summarizeAllHeld() }
            }
            applyDockBadge()
            if settings.inboxKeepDays != oldValue.inboxKeepDays { inbox.prune(keepDays: settings.inboxKeepDays); refreshInbox() }
            if settings.quietHoursEnabled != oldValue.quietHoursEnabled || settings.quietStart != oldValue.quietStart
                || settings.quietEnd != oldValue.quietEnd || settings.quietDays != oldValue.quietDays {
                refreshQuietHours()
            }
            if !settings.lockEnabled, locked { setLocked(false) }
            if settings.blurWhenInactive != oldValue.blurWhenInactive { updateActivity() }
            if settings.globalHotKey != oldValue.globalHotKey { registerHotKey() }
            if settings.blockTrackers != oldValue.blockTrackers { applyTrackerRules() }
            if settings.awakeLimit != oldValue.awakeLimit { enforceAwakeLimit() }
            if settings.cacheLimitMB != oldValue.cacheLimitMB { Task { await trimCacheIfNeeded() } }
            if settings.appAppearance != oldValue.appAppearance { NSApp.appearance = settings.appAppearance.nsAppearance }
            if settings.allowControl != oldValue.allowControl { applyControlSetting() }
            if RemoteControl.permissionError("channel.next", settings) == nil,
               RemoteControl.permissionError("channel.next", oldValue) != nil {
                channelFloor = inbox.latestID()
            }
        }
    }
    @Published private(set) var workspaces: [Workspace] = []
    /// nil = every account.
    @Published private(set) var currentWorkspaceID: UUID?
    /// Set when the global shortcut could not be registered (another app owns it).
    @Published private(set) var hotKeyConflict = false
    @Published var findVisible = false
    @Published var findQuery = ""
    /// Result of the last search: nil before searching.
    @Published private(set) var findMatched: Bool?
    /// Bumped to move keyboard focus into the find field.
    @Published private(set) var findFocusRequest = 0
    @Published private(set) var selectedID: UUID?
    @Published var panel: Panel = .web {
        didSet {
            guard panel != oldValue else { return }
            if panel != .web { findVisible = false; findMatched = nil }
            updateActivity()
            if panel == .web { markSelectedRead() }
        }
    }
    @Published private(set) var unread: [UUID: Int] = [:]
    /// Accounts with unread messages the page shows without a number (Discord servers where
    /// nobody mentioned you). Not counted in any total.
    @Published private(set) var unreadDot: Set<UUID> = []
    /// What each page itself reports; `unread` may add the inbox for pages that report nothing.
    private var pageUnread: [UUID: Int] = [:]
    /// Pages that have shown an unread count this session, so their own count is trusted.
    private var pageShowsCount: Set<UUID> = []
    @Published private(set) var inboxUnreadByAccount: [UUID: Int] = [:]
    /// Highest recent unread count per page, so a count that dips and comes back is not news.
    private var unreadPeak: [UUID: (count: Int, at: Date)] = [:]
    private var lastPageNotification: [UUID: Date] = [:]
    /// From a new document until its first count: what the page showed before (nil when unknown).
    private var loadBaselines: [UUID: (since: Date, before: Int?)] = [:]
    /// A notification for a rising count waiting to see whether the page notifies by itself; later
    /// rises join it, counted from `reference`.
    private var pendingRise: [UUID: (reference: Int, token: UUID)] = [:]
    @Published private(set) var awake: Set<UUID> = []
    @Published private(set) var loading: Set<UUID> = []
    @Published private(set) var inboxUnread = 0
    @Published private(set) var inboxRevision = 0
    @Published var showingAddAccount = false
    @Published var showingPalette = false
    @Published var sidebarVisibility = NavigationSplitViewVisibility.all
    /// Width while the user drags the sidebar's edge; saved once the drag ends.
    @Published var sidebarDragWidth: CGFloat?
    @Published var editingAccount: Account? {
        didSet { if editingAccount != nil, oldValue == nil { dialogsInSettings = settingsWindow.isKey } }
    }
    /// The account editor and the delete question open over the window they were asked from.
    @Published private(set) var dialogsInSettings = false
    @Published var showingDownloads = false
    /// Inside the scheduled quiet hours right now.
    @Published private(set) var quietNow = false
    /// Accounts hidden right now by a focus schedule.
    @Published private(set) var focusHidden: Set<UUID> = []
    /// Awake accounts whose proxy did not answer the last check.
    @Published private(set) var proxyDown: Set<UUID> = []
    /// Awake accounts whose page has stopped responding.
    @Published private(set) var unresponsive: Set<UUID> = []
    @Published private(set) var locked = false
    @Published private(set) var appActive = true
    @Published var settingsSection = SettingsSection.general
    @Published var pendingDelete: Account? {
        didSet { if pendingDelete != nil, oldValue == nil { dialogsInSettings = settingsWindow.isKey } }
    }

    let stack = WebStackHostView()
    let paths = AppPaths()
    let notifier = Notifier()
    let downloads = DownloadCenter()
    let log: DiagnosticsLog
    let inbox: InboxStore
    let performance: PerformanceMonitor
    weak var window: NSWindow?
    private(set) lazy var settingsWindow = SettingsWindowController(model: self)

    private var sessions: [UUID: WebSession] = [:]
    private var sleepTimer: Timer?
    private var recentNotifications: [String: Date] = [:]
    private var observers: [NSObjectProtocol] = []
    private var pendingStoreRemovals: [UUID] = []
    private var lastInteraction = Date()
    private var interactionMonitor: Any?
    private var unlocking = false
    private var hotKey: GlobalHotKey?
    private var trackerRules: WKContentRuleList?
    private var sleptAt: [UUID: Date] = [:]
    private let launchedAt = Date()
    private var awakeAtLastQuit: [UUID] = []
    private var lastCacheTrim = Date.distantPast
    /// Custom pages whose own icon was already looked for in this run.
    private var pageIconTried = Set<UUID>()
    /// Notifications not shown because a focus schedule hid their account.
    private var heldDuringFocus: [UUID: Int] = [:]
    private let pathMonitor = NWPathMonitor()
    private(set) var networkOnline = true
    private var offlineSince: Date?
    private var lastProxyCheck = Date.distantPast
    private var checkingProxies = false

    private struct SleepCheckRun {
        let id: UUID
        let previousUnread: Int
        /// The page sent its own notification during the check, so no summary is needed.
        var pageNotified = false
    }

    private var checking: SleepCheckRun?
    private var lastCheckStarted = Date.distantPast

    private init() {
        log = DiagnosticsLog(url: paths.diagnostics)
        inbox = InboxStore(url: paths.inbox)
        performance = PerformanceMonitor(url: paths.metrics, log: log)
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
        refreshFocus()
        if let id = selectedID, focusHidden.contains(id), let first = visibleAccounts.first { selectedID = first.id }
        if let selectedID { wake(selectedID) }
        var delay = 0.0
        for id in accountsToWakeOnLaunch() {
            delay += 0.7
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.wake(id) }
        }
        Task {
            trackerRules = await TrackerRules.load()
            if trackerRules == nil { log.write("trackers.compile.failed") }
            applyTrackerRules()
        }

        if settings.lockEnabled { setLocked(true) }
        refreshQuietHours()
        hotKey = GlobalHotKey { [weak self] in self?.toggleFromHotKey() }
        registerHotKey()
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let previous = self?.performance.beginOperation("timer")
                defer { self?.performance.endOperation(previous) }
                self?.sleepIdleAccounts()
                self?.enforceAwakeLimit()
                self?.checkSleepingAccounts()
                self?.trimCacheIfDue()
                self?.refreshQuietHours()
                self?.autoLockIfIdle()
                self?.watchConnections()
                self?.checkProxiesIfDue()
                self?.guardMemory()
            }
        }
        performance.start { [weak self] in
            self?.sessions.map { (account: $0.key, pid: $0.value.processID) } ?? []
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.networkChanged(online: online) } }
        }
        pathMonitor.start(queue: .global(qos: .utility))
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.appActive = NSApp.isActive
                    self?.updateActivity()
                    self?.markSelectedRead()
                }
            })
        }
        let lockNow: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.lockWithScreen else { return }
                self.lock()
            }
        }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: lockNow
        ))
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lockNow
        ))
        interactionMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            let responder = event.window?.firstResponder as? NSView
            let blocked = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                self.lastInteraction = Date()
                return self.locked && responder?.isDescendant(of: self.stack) == true
            }
            return blocked ? nil : event
        }
        appActive = NSApp.isActive
        updateActivity()
        applyControlSetting()
    }

    func shutdown() {
        controlServer?.stop()
        performance.stop()
        saveProfile()
        log.write("quit")
    }

    // MARK: Control socket (chatdock-mcp)

    @Published private var controlServer: ControlServer?
    private(set) lazy var remoteControl = RemoteControl(model: self)
    /// The inbox's newest id when AI assistants last got access to new messages; channel.next never
    /// hands over anything older, so turning the feature off and on again skips what came meanwhile.
    private(set) var channelFloor: Int64 = 0
    var controlSocketURL: URL { paths.support.appendingPathComponent(ControlChannel.socketName) }
    var controlActive: Bool { controlServer != nil }
    /// What AI assistants did recently, newest first; kept in memory only.
    @Published private(set) var controlActivity: [ControlActivity] = []

    func recordControl(_ activity: ControlActivity) {
        controlActivity.insert(activity, at: 0)
        if controlActivity.count > 50 { controlActivity.removeLast(controlActivity.count - 50) }
    }

    func clearControlActivity() { controlActivity = [] }
    /// The MCP helper sits next to the app's executable (Contents/MacOS in the bundle).
    var controlHelperURL: URL {
        (Bundle.main.executableURL ?? Bundle.main.bundleURL).deletingLastPathComponent().appendingPathComponent("chatdock-mcp")
    }

    private func applyControlSetting() {
        if !settings.allowControl {
            controlServer?.stop()
            controlServer = nil
            ControlChannel.removeToken(in: paths.support)
            return
        }
        guard controlServer == nil else { return }
        let control = remoteControl
        let server = ControlServer(
            socketURL: controlSocketURL, token: ControlChannel.token(in: paths.support),
            onFailure: { [weak self] error in Task { @MainActor in self?.controlFailed(error) } }
        ) { method, params in
            try await control.handle(method, params)
        }
        do {
            try server.start()
            controlServer = server
        } catch {
            log.write("control.failed", ["error": String(describing: error)])
        }
    }

    private func controlFailed(_ error: String) {
        controlServer?.stop()
        controlServer = nil
        log.write("control.failed", ["error": error])
    }

    // MARK: Accounts

    var selectedAccount: Account? { selectedID.flatMap(account) }
    var selectedSession: WebSession? { selectedID.flatMap { sessions[$0] } }
    /// The inbox button's count, leaving out accounts a focus schedule hides.
    var inboxBadge: Int {
        inboxUnreadByAccount.reduce(0) { $0 + (focusHidden.contains($1.key) ? 0 : $1.value) }
    }

    var totalUnread: Int {
        accounts.filter { $0.showBadge && !focusHidden.contains($0.id) }.reduce(0) { $0 + (unread[$1.id] ?? 0) }
    }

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
        if sessions[id] != nil, updated.needsNewSession(comparedTo: old) {
            restartSession(id)
        } else if let session = sessions[id] {
            session.mediaAccess = updated.mediaAccess
            session.allowedDomains = updated.allowedDomains
            if updated.zoom != old.zoom { session.setZoom(updated.zoom) }
            session.apply(updated)
            session.setTrackerRules(blocksTrackers(updated) ? trackerRules : nil)
            if updated.defaultURL != old.defaultURL { session.load(updated.startURL) }
        }
        if updated.workspaceID != old.workspaceID { arrangeStack() }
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
        performance.delete(account: id)
        realtimeAccounts.remove(id)
        notifier.removeAll(accountID: id)
        AccountIcons.remove(id)
        ProxyKeychain.setPassword(nil, for: id)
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
            clearUnread(id)
            applyDockBadge()
        }
    }

    // MARK: Selection & sessions

    func select(_ id: UUID) {
        let previousOperation = performance.beginOperation("switch")
        defer { performance.endOperation(previousOperation) }
        guard let account = account(id) else { return }
        if !focusHidden.contains(id), !visibleAccounts.contains(where: { $0.id == id }) {
            currentWorkspaceID = workspaces.contains { $0.id == account.workspaceID } ? account.workspaceID : nil
        }
        if let previous = selectedID, previous != id { sessions[previous]?.lastActive = Date() }
        if selectedID != id { closeFind() }
        // Opening an account mid-check keeps it awake like any other open account.
        if checking?.id == id { checking = nil }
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

    /// Position in the sidebar of the current workspace (⌘1…⌘9).
    func select(index: Int) {
        let visible = visibleAccounts
        guard visible.indices.contains(index) else { return }
        select(visible[index].id)
    }

    func selectNeighbor(_ offset: Int) {
        let visible = visibleAccounts
        guard !visible.isEmpty else { return }
        let current = selectedID.flatMap { id in visible.firstIndex { $0.id == id } } ?? 0
        select(index: (current + offset + visible.count) % visible.count)
    }

    func restartSessionIfAwake(_ id: UUID) {
        if sessions[id] != nil { restartSession(id) }
    }

    /// Tears the web view down and builds a new one, for options WebKit only reads at creation.
    private func restartSession(_ id: UUID) {
        let wasSelected = selectedID == id
        sleep(id)
        wake(id)
        if wasSelected { arrangeStack(); updateActivity() }
        log.write("account.restarted", ["account": id.uuidString])
    }

    // MARK: Workspaces

    var visibleAccounts: [Account] {
        Profile.accounts(accounts, in: currentWorkspaceID, of: workspaces).filter { !focusHidden.contains($0.id) }
    }
    var currentWorkspace: Workspace? { workspaces.first { $0.id == currentWorkspaceID } }

    func workspace(_ id: UUID?) -> Workspace? { workspaces.first { $0.id == id } }

    func unread(inWorkspace id: UUID?) -> Int {
        Profile.accounts(accounts, in: id, of: workspaces)
            .filter { $0.showBadge && !focusHidden.contains($0.id) }
            .reduce(0) { $0 + (unread[$1.id] ?? 0) }
    }

    func selectWorkspace(_ id: UUID?) {
        currentWorkspaceID = workspaces.contains { $0.id == id } ? id : nil
        saveProfile()
        let visible = visibleAccounts
        if let first = visible.first, !visible.contains(where: { $0.id == selectedID }) {
            select(first.id)
        }
    }

    @discardableResult
    func addWorkspace(name: String, symbol: String = "square.grid.2x2") -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let workspace = Workspace(name: trimmed.isEmpty ? "Nhóm \(workspaces.count + 1)" : trimmed, symbol: symbol)
        workspaces.append(workspace)
        saveProfile()
        return workspace.id
    }

    func updateWorkspace(_ id: UUID, _ change: (inout Workspace) -> Void) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return }
        change(&workspaces[index])
        if workspaces[index].name.trimmingCharacters(in: .whitespaces).isEmpty { workspaces[index].name = "Nhóm" }
        saveProfile()
    }

    /// The accounts stay; they just no longer belong to a workspace.
    func removeWorkspace(_ id: UUID) {
        workspaces.removeAll { $0.id == id }
        for index in accounts.indices where accounts[index].workspaceID == id { accounts[index].workspaceID = nil }
        if currentWorkspaceID == id { currentWorkspaceID = nil }
        saveProfile()
    }

    func moveWorkspace(_ id: UUID, by offset: Int) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }), workspaces.indices.contains(index + offset) else { return }
        workspaces.swapAt(index, index + offset)
        saveProfile()
    }

    /// Asks for a name, creates the workspace and optionally moves an account into it.
    func promptNewWorkspace(moving accountID: UUID? = nil) {
        let alert = NSAlert()
        alert.messageText = "Nhóm làm việc mới"
        alert.informativeText = "Ví dụ: Bán hàng, Công việc, Gia đình."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Tên nhóm"
        alert.accessoryView = field
        alert.addButton(withTitle: "Tạo")
        alert.addButton(withTitle: "Huỷ")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let id = addWorkspace(name: field.stringValue)
        if let accountID { setWorkspace(id, for: accountID) }
    }

    /// Moves an account up or down among the accounts shown in the current workspace.
    func moveVisible(_ id: UUID, by offset: Int) {
        let visible = visibleAccounts
        guard let position = visible.firstIndex(where: { $0.id == id }), visible.indices.contains(position + offset),
              let from = accounts.firstIndex(where: { $0.id == id }),
              let to = accounts.firstIndex(where: { $0.id == visible[position + offset].id })
        else { return }
        accounts.swapAt(from, to)
        saveProfile()
        arrangeStack()
    }

    /// Puts a dragged account where `target` is, or after the last shown account when `target` is
    /// nil (dropped on the add button).
    func moveAccount(_ id: UUID, to target: UUID?) {
        guard let anchor = target ?? visibleAccounts.last?.id else { return }
        let moved = Self.reordered(accounts, moving: id, to: anchor, after: target == nil)
        guard moved != accounts else { return }
        accounts = moved
        saveProfile()
        arrangeStack()
    }

    /// `id` taken out and put in `anchor`'s place: before it when coming from below, after it when
    /// coming from above (or always after it with `after`), as a list reorders under the pointer.
    nonisolated static func reordered(_ accounts: [Account], moving id: UUID, to anchor: UUID, after: Bool = false) -> [Account] {
        guard id != anchor, let from = accounts.firstIndex(where: { $0.id == id }),
              var to = accounts.firstIndex(where: { $0.id == anchor }) else { return accounts }
        if after, to < from { to += 1 }
        var result = accounts
        result.insert(result.remove(at: from), at: to)
        return result
    }

    func setWorkspace(_ workspaceID: UUID?, for accountID: UUID) {
        update(accountID) { $0.workspaceID = workspaceID }
        // Moving the open account out of the shown workspace follows it there.
        if selectedID == accountID, currentWorkspaceID != nil, currentWorkspaceID != workspaceID {
            currentWorkspaceID = workspaceID
            saveProfile()
        }
    }

    // MARK: Global shortcut

    private func registerHotKey() {
        guard let hotKey else { return }
        hotKeyConflict = !hotKey.register(settings.globalHotKey)
        if hotKeyConflict { log.write("hotkey.conflict", ["key": settings.globalHotKey?.display ?? ""]) }
    }

    private func toggleFromHotKey() {
        if NSApp.isActive, let window, window.isVisible, window.isKeyWindow, !window.isMiniaturized {
            NSApp.hide(nil)
        } else {
            if window?.isMiniaturized == true { window?.deminiaturize(nil) }
            showMainWindow()
        }
    }

    // MARK: Find in page

    func showFind() {
        guard panel == .web, !locked, selectedSession != nil else { NSSound.beep(); return }
        findVisible = true
        findFocusRequest += 1
    }

    func find(backwards: Bool = false) {
        guard let webView = selectedSession?.webView, !findQuery.isEmpty else {
            findMatched = nil
            return
        }
        if !findVisible { findVisible = true }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.caseSensitive = false
        configuration.wraps = true
        let query = findQuery
        webView.find(query, configuration: configuration) { [weak self] result in
            guard let self, self.findQuery == query else { return }
            self.findMatched = result.matchFound
        }
    }

    func closeFind() {
        guard findVisible || findMatched != nil else { return }
        findVisible = false
        findMatched = nil
        focusSelected()
    }

    func findQueryChanged() {
        if findQuery.isEmpty { findMatched = nil } else { find() }
    }

    func wake(_ id: UUID) {
        guard sessions[id] == nil, let account = account(id) else { return }
        let previousOperation = performance.beginOperation("wake")
        defer { performance.endOperation(previousOperation) }
        let session = WebSession(account: account, model: self, trackerRules: blocksTrackers(account) ? trackerRules : nil)
        sessions[id] = session
        awake.insert(id)
        log.write("account.wake", ["account": id.uuidString, "service": account.serviceID])
        arrangeStack()
        updateActivity()
        enforceAwakeLimit()
    }

    /// `keepUnread` leaves the last count on the sidebar, for an account just checked while asleep.
    func sleep(_ id: UUID, keepUnread: Bool = false) {
        guard let session = sessions.removeValue(forKey: id) else { return }
        session.teardown()
        awake.remove(id)
        loading.remove(id)
        sleptAt[id] = Date()
        if checking?.id == id, !keepUnread { checking = nil }
        if !keepUnread { clearUnread(id) }
        proxyDown.remove(id)
        unresponsive.remove(id)
        log.write("account.sleep", ["account": id.uuidString])
        applyDockBadge()
        arrangeStack()
    }

    // MARK: Awake limit & checks while asleep

    /// Always-awake accounts, then the ones awake at the last quit (most recent first) that still
    /// fit under the awake limit.
    private func accountsToWakeOnLaunch() -> [UUID] {
        let always = accounts.filter { $0.id != selectedID && $0.sleepPolicy == .alwaysAwake }.map(\.id)
        guard settings.reopenAwakeAccounts else { return always }
        var restore = awakeAtLastQuit.filter { id in
            id != selectedID && account(id)?.sleepPolicy == .smart
        }
        if settings.awakeLimit > 0 {
            restore = Array(restore.prefix(max(0, settings.awakeLimit - 1 - always.count)))
        }
        return always + restore
    }

    private func enforceAwakeLimit() {
        guard settings.awakeLimit > 0 else { return }
        let candidates = sessions.compactMap { id, session -> AwakeLimit.Candidate? in
            guard id != checking?.id, let account = account(id) else { return nil }
            let canSleep = id != selectedID && account.sleepPolicy != .alwaysAwake && !session.isBusy && !session.isControlled && !session.hasPopups
            return AwakeLimit.Candidate(id: id, lastActive: session.lastActive, canSleep: canSleep)
        }
        for id in AwakeLimit.toSleep(candidates, limit: settings.awakeLimit) {
            log.write("account.sleep.limit", ["account": id.uuidString, "limit": settings.awakeLimit])
            sleep(id)
        }
    }

    /// Loads one sleeping account in the background for a short while to read its unread count.
    private func checkSleepingAccounts() {
        guard settings.checkWhileAsleep, checking == nil,
              Date().timeIntervalSince(lastCheckStarted) >= SleepCheck.spacing else { return }
        let asleep = accounts
            .filter { sessions[$0.id] == nil && SleepCheck.eligible($0) }
            .map { (id: $0.id, since: sleptAt[$0.id] ?? launchedAt) }
        let interval = Double(max(settings.checkIntervalMinutes, 5)) * 60
        guard let id = SleepCheck.next(asleep: asleep, interval: interval, now: Date()) else { return }
        lastCheckStarted = Date()
        checking = SleepCheckRun(id: id, previousUnread: pageUnread[id] ?? 0)
        log.write("account.check", ["account": id.uuidString])
        wake(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + SleepCheck.duration) { [weak self] in
            self?.finishCheck(id)
        }
    }

    private func finishCheck(_ id: UUID) {
        guard let run = checking, run.id == id else { return }
        checking = nil
        guard let session = sessions[id], let account = account(id) else { return }
        // The page's own count: one taken from the inbox would announce notifications already there.
        let count = pageUnread[id] ?? 0
        log.write("account.check.done", ["account": id.uuidString, "count": count])
        if count > run.previousUnread, !run.pageNotified {
            let added = count - run.previousUnread
            deliverNotification(
                account, notificationID: "", title: account.name, body: "\(added) tin nhắn mới",
                picture: nil, viewing: false, silent: false
            )
        }
        guard !session.isBusy, !session.isControlled, !session.hasPopups else { return }
        sleep(id, keepUnread: true)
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
        guard let session = sessions[id] else { return wake(id) }
        if unresponsive.contains(id) {
            session.forceReload()
        } else if session.stuckReloads > 0, !session.hadSocket {
            session.forceReload(reason: "stuck")
        } else {
            session.reload()
        }
    }

    func setUnresponsive(_ id: UUID, _ value: Bool) {
        if value, sessions[id] != nil { unresponsive.insert(id) } else { unresponsive.remove(id) }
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
        // Every option carries over except the identity and the page chosen as home.
        var copy = source
        copy.id = UUID()
        copy.homeURL = nil
        if source.proxy != nil, let password = ProxyKeychain.password(for: source.id) {
            ProxyKeychain.setPassword(password, for: copy.id)
        }
        AccountIcons.copy(from: source.id, to: copy.id)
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

    /// `-debugSnapshot <folder>`: a PNG and page state of every awake account, for QA without clicking.
    func debugSnapshot(to folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var report: [[String: Any]] = []
        for account in accounts {
            guard let session = sessions[account.id] else {
                report.append(["name": account.name, "awake": false])
                continue
            }
            let webView = session.webView
            let file = folder.appendingPathComponent("\(account.id.uuidString.prefix(8)).png")
            let configuration = WKSnapshotConfiguration()
            configuration.afterScreenUpdates = false
            if let image = try? await webView.takeSnapshot(configuration: configuration),
               let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: file)
            }
            let state = try? await webView.evaluateJavaScript(
                "JSON.stringify({host: location.host, path: location.pathname, title: document.title, ready: document.readyState, hidden: document.hidden, width: innerWidth})",
                in: nil, contentWorld: .defaultClient
            )
            report.append([
                "name": account.name, "service": account.serviceID, "awake": true, "file": file.lastPathComponent,
                "unread": unread[account.id] ?? -1, "page": state as? String ?? "", "loading": loading.contains(account.id),
            ])
        }
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: folder.appendingPathComponent("report.json"))
        }
    }

    // MARK: Account icons

    /// A custom page gets its own icon instead of a letter, once, the first time it loads.
    func pageFinishedLoading(_ id: UUID) {
        guard let account = account(id), account.service.isCustom, account.iconStyle == .service,
              !account.pageIconFetched, !pageIconTried.contains(id), let session = sessions[id],
              let url = session.webView.url, WebSession.isWebScheme(url)
        else { return }
        pageIconTried.insert(id)
        Task {
            // Many pages add their icon links after the first render.
            try? await Task.sleep(for: .seconds(2))
            guard let current = sessions[id],
                  let png = await AccountIcons.fetchPageIcon(from: current.webView, allowNetwork: account.proxy == nil, minimumSide: 32)
            else {
                log.write("account.icon.notFound", ["account": id.uuidString])
                return
            }
            guard let latest = self.account(id), latest.iconStyle == .service, !latest.pageIconFetched,
                  AccountIcons.save(png, for: id) else { return }
            update(id) {
                $0.iconStyle = .image
                $0.iconRevision += 1
                $0.pageIconFetched = true
            }
            log.write("account.icon.fetched", ["account": id.uuidString])
        }
    }

    /// The open page's own icon as a PNG, for the account editor.
    func currentPageIcon(_ id: UUID) async -> Data? {
        guard let session = sessions[id], let account = account(id) else { return nil }
        return await AccountIcons.fetchPageIcon(from: session.webView, allowNetwork: account.proxy == nil, minimumSide: 0)
    }

    /// Saves (or with nil removes) the picture and switches the account to it.
    func setIcon(_ id: UUID, style: AccountIconStyle, text: String, picture: Data?) {
        if let picture, !AccountIcons.save(picture, for: id) { NSSound.beep(); return }
        update(id) {
            $0.iconStyle = style == .image && picture == nil && !AccountIcons.exists(id) ? .service : style
            $0.iconText = AccountIcons.clean(text)
            if picture != nil { $0.iconRevision += 1 }
            // A choice made by hand is never replaced by the automatic page icon.
            $0.pageIconFetched = true
        }
        if style != .image { AccountIcons.remove(id) }
    }

    // MARK: Settings window & downloads

    func showSettings(_ section: SettingsSection? = nil) {
        guard !locked else { NSSound.beep(); return }
        if let section { settingsSection = section }
        showingPalette = false
        settingsWindow.show()
    }

    /// Opens the folder with the newest file downloaded there in this run selected.
    func openDownloadsFolder() {
        let folder = settings.downloadsURL
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let latest = downloads.items.first { item in
            guard item.state == .finished, let file = item.destination else { return false }
            return file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL
                && FileManager.default.fileExists(atPath: file.path)
        }
        if let file = latest?.destination {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            NSWorkspace.shared.open(folder)
        }
    }

    func chooseDownloadFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.downloadsURL
        panel.prompt = "Chọn"
        panel.message = "Tệp tải về từ mọi tài khoản sẽ được lưu vào thư mục này."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.downloadFolder = url.standardizedFileURL == AppSettings.systemDownloads.standardizedFileURL ? nil : url.path
    }

    func downloadStarted() {
        // Like a browser's download bubble: shows what is being saved, without taking focus.
        if let window, window.isVisible, !window.isMiniaturized, !locked { showingDownloads = true }
    }

    /// Navigates every page away before quitting, so services that allow one open tab (Zalo,
    /// WhatsApp) see this one close instead of finding it still "open" next time. Returns false
    /// when there is nothing to wait for.
    func unloadPagesBeforeQuit(_ done: @escaping () -> Void) -> Bool {
        guard !sessions.isEmpty else { return false }
        saveProfile()
        for session in sessions.values { session.unloadForQuit() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { done() }
        return true
    }

    func toggleSidebar() {
        sidebarVisibility = .all
        withAnimation(.easeInOut(duration: 0.18)) { settings.sidebarExpanded.toggle() }
    }

    var sidebarWidth: CGFloat {
        if let sidebarDragWidth { return sidebarDragWidth }
        let expanded = settings.sidebarExpanded
        return SidebarLayout.clamp(expanded ? settings.sidebarExpandedWidth : settings.sidebarWidth, expanded: expanded)
    }

    /// Switches between the narrow and wide sidebar and, with a width, sets that one's width.
    func setSidebar(expanded: Bool, width: CGFloat?) {
        sidebarVisibility = .all
        sidebarDragWidth = nil
        var changed = settings
        changed.sidebarExpanded = expanded
        if let width {
            let value = Double(SidebarLayout.clamp(width, expanded: expanded).rounded())
            if expanded { changed.sidebarExpandedWidth = value } else { changed.sidebarWidth = value }
        }
        withAnimation(.easeInOut(duration: 0.18)) { settings = changed }
    }

    /// The narrow sidebar's grid, also while the wide sidebar is shown.
    var sidebarLayout: SidebarLayout {
        let width = settings.sidebarExpanded ? SidebarLayout.clamp(settings.sidebarWidth, expanded: false) : sidebarWidth
        return SidebarLayout(width: width, icon: settings.sidebarIconSize, names: settings.sidebarNames)
    }

    /// Changes the narrow sidebar's grid and sets the width that fits it; what is not given stays.
    func setSidebarGrid(columns: Int? = nil, icon: CGFloat? = nil, names: Bool? = nil) {
        let columns = columns ?? sidebarLayout.columns
        let icon = min(max(icon ?? settings.sidebarIconSize, SidebarLayout.iconSizes.lowerBound), SidebarLayout.iconSizes.upperBound)
        let names = names ?? settings.sidebarNames
        if icon != settings.sidebarIconSize { settings.sidebarIconSize = icon.rounded() }
        if names != settings.sidebarNames { settings.sidebarNames = names }
        setSidebar(expanded: false, width: SidebarLayout.width(columns: columns, icon: icon, names: names))
    }

    func reloadSelected() { selectedID.map(reload) }
    func goBack() { selectedSession?.webView.goBack() }
    func goForward() { selectedSession?.webView.goForward() }

    func zoom(by step: Double?) {
        guard let id = selectedID, let current = account(id)?.zoom else { return }
        let next = step.map { min(max(current + $0, 0.5), 2.5) } ?? 1
        update(id) { $0.zoom = (next * 100).rounded() / 100 }
    }

    /// Deep-sleep accounts go back to sleep this long after you switch away from them.
    static let deepSleepAfter: TimeInterval = 60

    private func sleepIdleAccounts() {
        let smartLimit = Double(max(settings.sleepAfterMinutes, 1)) * 60
        for account in accounts where account.sleepPolicy != .alwaysAwake && account.id != selectedID && account.id != checking?.id {
            let limit = account.sleepPolicy == .deep ? Self.deepSleepAfter : smartLimit
            if let session = sessions[account.id], !session.isBusy, !session.isControlled, !session.hasPopups,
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
        guard panel == .web, !locked, let webView = selectedSession?.webView else { return }
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(webView)
        }
    }

    /// Same meaning as a browser tab's visibility: on screen, whether or not the app has focus.
    private func isOnScreen(_ id: UUID) -> Bool {
        guard !locked, let window, window.isVisible, !window.isMiniaturized else { return false }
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

    func setUnread(accountID: UUID, count: Int, dot: Bool = false) {
        let showDot = dot && count == 0
        if showDot != unreadDot.contains(accountID) {
            if showDot { unreadDot.insert(accountID) } else { unreadDot.remove(accountID) }
        }
        let previous = pageUnread[accountID] ?? 0
        pageUnread[accountID] = count
        if count > 0 { pageShowsCount.insert(accountID) }
        applyUnread(accountID)
        noticeUnreadRise(accountID, from: previous, to: count)
    }

    /// Many pages count unread messages but never call the Notification API (Messenger, TikTok,
    /// Discord… unless notifications are turned on inside the service), so new messages would only
    /// show as a number. When a page's count goes up and the page has not notified within a few
    /// seconds, ChatDock notifies by itself, as the sleep check does.
    private func noticeUnreadRise(_ id: UUID, from previous: Int, to count: Int) {
        let now = Date()
        let peak = unreadPeak[id].flatMap { now.timeIntervalSince($0.at) < UnreadRise.flickerWindow ? $0.count : nil } ?? 0
        if count >= peak { unreadPeak[id] = (count, now) }
        var reference = max(previous, peak)
        // A page shows 0 until its list is drawn, which can take longer than `settleAfterLoad`: its
        // first count is measured against the one before the load, or taken as is when unknown.
        if let baseline = loadBaselines[id] {
            if now.timeIntervalSince(baseline.since) >= UnreadRise.firstCountWindow {
                loadBaselines[id] = nil
            } else {
                guard count > 0 else { return }
                loadBaselines[id] = nil
                guard let before = baseline.before else { return }
                reference = max(reference, before)
            }
        }
        guard count > reference, checking?.id != id, !isViewing(id),
              // The first counts after a load are what was already unread, not new messages.
              let loaded = sessions[id]?.finishedAt, now.timeIntervalSince(loaded) >= UnreadRise.settleAfterLoad
        else { return }
        let token = UUID()
        let base = pendingRise[id]?.reference ?? reference
        pendingRise[id] = (base, token)
        DispatchQueue.main.asyncAfter(deadline: .now() + UnreadRise.pageNotificationWait) { [weak self] in
            guard let self, self.pendingRise[id]?.token == token else { return }
            self.pendingRise[id] = nil
            let current = self.pageUnread[id] ?? 0
            guard let account = self.account(id), current > base, !self.isViewing(id),
                  (self.lastPageNotification[id] ?? .distantPast) < now.addingTimeInterval(-UnreadRise.pageNotificationWait)
            else { return }
            let added = current - base
            self.log.write("notification.fromCount", ["account": id.uuidString, "added": added])
            self.deliverNotification(account, notificationID: "", title: account.name, body: "\(added) tin nhắn mới",
                                     picture: nil, viewing: false, silent: false)
        }
    }

    /// A new document starts its unread count over; see `noticeUnreadRise`.
    func pageCommitted(_ id: UUID) {
        loadBaselines[id] = (Date(), pageUnread[id])
    }

    /// A custom service's page may show no unread count ChatDock can read (Tammi keeps its title
    /// as is); until it does, its unread notifications in the inbox stand in for one.
    private func countsFromInbox(_ id: UUID) -> Bool {
        !pageShowsCount.contains(id) && account(id)?.service.isCustom == true
    }

    private func applyUnread(_ id: UUID) {
        let page = pageUnread[id] ?? 0
        let count = countsFromInbox(id) ? max(page, inboxUnreadByAccount[id] ?? 0) : page
        guard unread[id] != count else { return }
        unread[id] = count
        log.write("unread", ["account": id.uuidString, "count": count])
        applyDockBadge()
    }

    /// What the page showed is dropped; a count kept in the inbox stays until read there.
    private func clearUnread(_ id: UUID) {
        unread[id] = nil
        pageUnread[id] = nil
        unreadPeak[id] = nil
        loadBaselines[id] = nil
        unreadDot.remove(id)
        if countsFromInbox(id) { applyUnread(id) }
    }

    private func applyDockBadge() {
        let total = totalUnread
        NSApp.dockTile.badgeLabel = settings.dockBadge && total > 0 ? (total > 999 ? "999+" : "\(total)") : nil
    }

    // MARK: Notifications & inbox

    func handleNotification(
        accountID: UUID, notificationID: String, title: String, body: String, tag: String, icon: String = "", silent: Bool
    ) {
        guard let account = account(accountID) else { return }
        let previousOperation = performance.beginOperation("notification")
        defer { performance.endOperation(previousOperation) }
        let now = Date()
        lastPageNotification[accountID] = now
        recentNotifications = recentNotifications.filter { now.timeIntervalSince($0.value) < 10 }
        if checking?.id == accountID { checking?.pageNotified = true }
        let key = "\(accountID.uuidString)|\(tag)|\(title)|\(body)"
        if let seen = recentNotifications[key], now.timeIntervalSince(seen) < 4 { return }
        recentNotifications[key] = now

        let viewing = isViewing(accountID)
        guard settings.showSenderPictures, !icon.isEmpty else {
            deliverNotification(account, notificationID: notificationID, title: title, body: body,
                                picture: nil, viewing: viewing, silent: silent)
            return
        }
        Task {
            let picture = await SenderPicture.load(icon, allowNetwork: account.proxy == nil)
            self.deliverNotification(account, notificationID: notificationID, title: title, body: body,
                                     picture: picture, viewing: viewing, silent: silent)
        }
    }

    private func deliverNotification(
        _ account: Account, notificationID: String, title: String, body: String, picture: Data?, viewing: Bool, silent: Bool
    ) {
        let account = self.account(account.id) ?? account
        let entryID = inbox.insert(
            accountID: account.id, serviceID: account.serviceID, title: title,
            body: settings.inboxSaveText ? body : "", notificationID: notificationID, isRead: viewing, picture: picture
        )
        refreshInbox()
        let held = focusHidden.contains(account.id)
        let muted = !settings.notificationsEnabled || isQuiet || !account.notificationsEnabled || held
        log.write("notification", [
            "account": account.id.uuidString, "viewing": viewing, "muted": muted, "held": held,
            "titleLength": title.count, "bodyLength": body.count, "picture": picture != nil,
        ])
        if held, !viewing { heldDuringFocus[account.id, default: 0] += 1 }
        guard !viewing, !muted else { return }
        if settings.bounceDock, !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        let reveal = settings.notificationPreview && !locked && !account.hidePreview
        let wantsSound = settings.playSound && !silent && account.sound != NotificationSounds.none
        let systemSound = account.sound == NotificationSounds.standard
        notifier.post(
            account: account, notificationID: notificationID, entryID: entryID,
            title: reveal ? title : "", body: reveal ? body : "Tin nhắn mới",
            sound: wantsSound && systemSound, picture: reveal ? picture : nil
        )
        if wantsSound, !systemSound { NSSound(named: account.sound)?.play() }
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
        unreadPeak[id] = nil
        inbox.markRead(account: id)
        notifier.removeAll(accountID: id)
        refreshInbox()
    }

    func refreshInbox() {
        let byAccount = inbox.unreadCounts()
        inboxUnread = byAccount.values.reduce(0, +)
        if byAccount != inboxUnreadByAccount {
            inboxUnreadByAccount = byAccount
            for account in accounts where countsFromInbox(account.id) { applyUnread(account.id) }
        }
        inboxRevision += 1
        remoteControl.inboxChanged()
    }

    func downloadFinished(accountID: UUID, file: URL?) {
        log.write("download.finished", ["account": accountID.uuidString])
        guard settings.notificationsEnabled, !isQuiet else { return }
        let reveal = settings.notificationPreview && !locked
        notifier.postInfo(
            title: "Đã tải xong", body: reveal ? (file?.lastPathComponent ?? "Tệp đã được lưu.") : "Tệp đã được lưu.", file: file
        )
    }

    // MARK: Focus & lock

    /// Notifications are kept in the inbox but not shown.
    var isQuiet: Bool { settings.doNotDisturb || quietNow }

    func refreshQuietHours() {
        let now = settings.isQuiet()
        if now != quietNow {
            quietNow = now
            log.write("quietHours", ["active": now])
            if !isQuiet { summarizeAllHeld() }
        }
        if settings.doNotDisturb, let until = settings.doNotDisturbUntil, until <= Date() {
            settings.doNotDisturb = false
        }
        refreshFocus()
    }

    /// nil turns Do Not Disturb off.
    func setDoNotDisturb(_ preset: DoNotDisturbPreset?) {
        guard let preset else {
            settings.doNotDisturb = false
            return
        }
        var changed = settings
        changed.doNotDisturb = true
        changed.doNotDisturbUntil = preset.endDate(from: Date())
        settings = changed
    }

    /// What the shortcut for `action` shows as, "" when it has none.
    func shortcutLabel(_ action: ShortcutAction) -> String { settings.shortcut(action)?.display ?? "" }

    /// "Tải lại trang (⌘R)", or just the text when the shortcut was removed.
    func withShortcut(_ text: String, _ action: ShortcutAction) -> String {
        let label = shortcutLabel(action)
        return label.isEmpty ? text : "\(text) (\(label))"
    }

    /// "Đến 15:30", "Cho tới khi tắt", or nil when Do Not Disturb is off.
    var doNotDisturbStatus: String? {
        guard settings.doNotDisturb else { return nil }
        guard let until = settings.doNotDisturbUntil else { return "Cho tới khi tắt" }
        return DoNotDisturbPreset.describe(until: until)
    }

    /// Schedules on right now that hide at least one existing account.
    var activeFocusSchedules: [FocusSchedule] {
        let ids = Set(accounts.map(\.id))
        return settings.focusSchedules.filter { $0.isActive(at: Date()) && !$0.hiddenAccounts.isDisjoint(with: ids) }
    }

    func refreshFocus() {
        let hidden = FocusSchedule.hidden(by: settings.focusSchedules, at: Date()).intersection(accounts.map(\.id))
        guard hidden != focusHidden else { return }
        let released = focusHidden.subtracting(hidden)
        focusHidden = hidden
        log.write("focus", ["hidden": hidden.count])
        for id in released { summarizeHeld(id) }
        applyDockBadge()
        if let id = selectedID, hidden.contains(id), panel == .web, let first = visibleAccounts.first {
            select(first.id)
        }
    }

    /// One notification per account for what arrived while a focus schedule hid it.
    /// Waits while Do Not Disturb or quiet hours are on; `summarizeAllHeld` runs when they end.
    private func summarizeHeld(_ id: UUID) {
        guard !isQuiet, !focusHidden.contains(id) else { return }
        guard let count = heldDuringFocus.removeValue(forKey: id), count > 0, let account = account(id),
              settings.notificationsEnabled, account.notificationsEnabled
        else { return }
        log.write("focus.summary", ["account": id.uuidString, "count": count])
        notifier.post(
            account: account, notificationID: "focus-\(UUID().uuidString)", entryID: 0,
            title: account.name, body: "\(count) thông báo trong giờ tập trung", sound: false
        )
    }

    private func summarizeAllHeld() {
        for id in heldDuringFocus.keys { summarizeHeld(id) }
    }

    // MARK: Connection watch

    private func networkChanged(online: Bool) {
        guard online != networkOnline else { return }
        networkOnline = online
        if !online {
            offlineSince = Date()
            log.write("network.offline")
            return
        }
        let outage = offlineSince.map { Date().timeIntervalSince($0) } ?? 0
        offlineSince = nil
        log.write("network.online", ["seconds": Int(outage)])
        guard settings.autoReconnect else { return }
        // Give DNS and the proxy a moment before the pages try again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.reconnectAfterOutage(outage)
        }
    }

    /// Failed pages always reload; after a long outage background pages reload too, since their
    /// live connections are usually gone. The page being looked at is left alone unless it failed.
    private func reconnectAfterOutage(_ outage: TimeInterval) {
        guard networkOnline else { return }
        var delay = 0.0
        var count = 0
        // Failed pages first. A page whose WebSocket is open again got through the outage by itself.
        let ordered = accounts.compactMap { account in sessions[account.id].map { (account.id, $0) } }
            .sorted { ($0.1.loadFailedAt != nil) && ($1.1.loadFailedAt == nil) }
        for (id, session) in ordered where Self.mayAutoReload(session) {
            let failed = session.loadFailedAt != nil
            guard failed || (outage >= ConnectionWatch.longOutage && !isViewing(id) && session.openSockets == 0) else { continue }
            count += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.autoReload(id, reason: failed ? "network.failed" : "network.outage")
            }
            delay += ConnectionWatch.reconnectSpacing
        }
        if count > 0 { log.write("network.reconnect", ["accounts": count, "seconds": Int(outage)]) }
    }

    /// A call, a download, an AI assistant at work or a popup (a sign-in window shares the page's
    /// process) would be cut off by a reload.
    private static func mayAutoReload(_ session: WebSession) -> Bool {
        !session.isBusy && !session.isControlled && !session.hasPopups
    }

    private func autoReload(_ id: UUID, reason: String) {
        guard let session = sessions[id], let account = account(id) else { return }
        let stuck = reason == "stuck"
        var fields: [String: Any] = ["account": id.uuidString, "reason": reason]
        if stuck { fields["attempt"] = session.stuckReloads + 1 }
        log.write("page.autoReload", fields)
        performance.record(PerfEvent(kind: .reload, account: id, name: reason))
        session.autoReload(fallback: account.startURL, reason: reason, stuck: stuck, retry: reason == "retry",
                           fromOrigin: reason == "cache", freshProcess: reason == "memory" || reason == "refresh")
    }

    private var memoryReloads: [UUID: Date] = [:]

    /// Every 30 s: reloads a page nobody is looking at that holds too much memory (`MemoryGuard`).
    /// One refresh per round, so long-running pages are not all reloaded at once.
    private func guardMemory() {
        let now = Date()
        let limits = MemoryGuard.Limits.current
        var refreshed = false
        for (id, session) in sessions where Self.mayAutoReload(session) && !isViewing(id) && checking?.id != id {
            guard let usage = ProcessUsage.read(session.processID) else { continue }
            let action = MemoryGuard.action(
                footprint: usage.footprint, loadedAt: session.committedAt, lastSeen: session.lastActive,
                lastReload: memoryReloads[id], now: now, limits: limits
            )
            guard action == .limit || (action == .refresh && !refreshed && networkOnline) else { continue }
            if action == .refresh { refreshed = true }
            memoryReloads[id] = now
            log.write("memory.reload", ["account": id.uuidString, "mb": Int(usage.footprint >> 20)])
            autoReload(id, reason: action == .limit ? "memory" : "refresh")
        }
    }

    private var cacheRepairs: [UUID: Date] = [:]

    /// A page whose script came cut off from the cache: clears the account's cache (cookies and
    /// sign-in stay) and reloads from the server.
    func repairCache(_ id: UUID) {
        let now = Date()
        guard sessions[id] != nil, CacheRepair.mayRepair(last: cacheRepairs[id], now: now) else { return }
        cacheRepairs[id] = now
        Task {
            await clearCache(id)
            // The cleared cache still fixes the next load if this one has to wait.
            guard let session = sessions[id], Self.mayAutoReload(session) else { return }
            autoReload(id, reason: "cache")
        }
    }

    /// Accounts whose page has opened a WebSocket at some point, kept across launches: for them a
    /// page without one after loading is stuck. Pages that talk from a worker never show up here.
    private var realtimeAccounts: Set<UUID> = []
    /// Where older versions kept `realtimeAccounts`; read until the profile has been saved once.
    private static let legacyRealtimeKey = "realtimeAccounts"

    func noteRealtime(_ id: UUID) {
        guard accounts.contains(where: { $0.id == id }), realtimeAccounts.insert(id).inserted else { return }
        saveProfile()
    }

    /// Every 30 s: retries pages whose load failed and reloads pages whose live connection died.
    private func watchConnections() {
        guard settings.autoReconnect, networkOnline else { return }
        let now = Date()
        for (id, session) in sessions where Self.mayAutoReload(session) && !proxyDown.contains(id) {
            if let failedAt = session.loadFailedAt {
                if now.timeIntervalSince(failedAt) >= ConnectionWatch.failedRetry,
                   ConnectionWatch.mayReload(lastReload: session.lastAutoReload, now: now, cooldown: ConnectionWatch.failedRetry) {
                    autoReload(id, reason: "retry")
                }
                continue
            }
            // A page being looked at is left alone: it may be a sign-in form someone is filling in.
            if realtimeAccounts.contains(id), !isViewing(id),
               ConnectionWatch.stuck(finishedAt: session.finishedAt ?? session.committedAt, lastReload: session.lastAutoReload,
                                     hadSocket: session.hadSocket, attempts: session.stuckReloads, now: now) {
                if session.stuckReloads >= ConnectionWatch.forgetAfterStuckReloads {
                    session.forgetStuck()
                    realtimeAccounts.remove(id)
                    saveProfile()
                    log.write("realtime.forget", ["account": id.uuidString])
                } else {
                    autoReload(id, reason: "stuck")
                }
                continue
            }
            guard ConnectionWatch.realtimeLost(
                hadSocket: session.hadSocket, openSockets: session.openSockets,
                closedSince: session.socketsClosedSince, now: now
            ), ConnectionWatch.mayReload(lastReload: session.lastAutoReload, now: now), !isViewing(id) else { continue }
            autoReload(id, reason: "realtime")
        }
    }

    /// Once a minute, asks each awake account's proxy whether it still answers.
    private func checkProxiesIfDue() {
        guard !checkingProxies, Date().timeIntervalSince(lastProxyCheck) >= 60 else { return }
        let targets = accounts.compactMap { account -> (UUID, ProxySettings)? in
            guard sessions[account.id] != nil, let proxy = account.proxy, proxy.isValid else { return nil }
            return (account.id, proxy)
        }
        let stale = proxyDown.subtracting(targets.map(\.0))
        if !stale.isEmpty { proxyDown.subtract(stale) }
        guard !targets.isEmpty, networkOnline else { return }
        checkingProxies = true
        lastProxyCheck = Date()
        Task {
            var results: [UUID: Bool] = [:]
            for (id, proxy) in targets {
                results[id] = await ProxyProbe.reachable(host: proxy.host, port: proxy.port)
            }
            checkingProxies = false
            applyProxyResults(results)
        }
    }

    private func applyProxyResults(_ results: [UUID: Bool]) {
        for (id, reachable) in results {
            if reachable {
                guard proxyDown.remove(id) != nil else { continue }
                log.write("proxy.up", ["account": id.uuidString])
                if settings.autoReconnect, let session = sessions[id], Self.mayAutoReload(session) {
                    autoReload(id, reason: "proxy")
                }
            } else if sessions[id] != nil, proxyDown.insert(id).inserted {
                log.write("proxy.down", ["account": id.uuidString])
            }
        }
    }

    func lock() {
        guard settings.lockEnabled, !locked else { return }
        setLocked(true)
    }

    private func setLocked(_ value: Bool) {
        locked = value
        stack.concealed = value
        if value {
            showingPalette = false
            showingAddAccount = false
            showingDownloads = false
            editingAccount = nil
            pendingDelete = nil
            settingsWindow.close()
            window?.makeFirstResponder(nil)
        } else {
            lastInteraction = Date()
            remoteControl.inboxChanged()
        }
        log.write(value ? "app.locked" : "app.unlocked")
        updateActivity()
    }

    /// Touch ID, Apple Watch or the Mac's login password, whichever the system offers.
    func unlock() {
        guard locked, !unlocking else { return }
        unlocking = true
        let context = LAContext()
        context.localizedFallbackTitle = "Dùng mật khẩu máy"
        Task {
            defer { unlocking = false }
            do {
                let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "mở khoá ChatDock")
                if ok { setLocked(false); focusSelected(); markSelectedRead() }
            } catch {
                log.write("unlock.failed", ["code": (error as NSError).code])
            }
        }
    }

    /// Turning the lock on also requires proving you can unlock it.
    func enableLock(_ enabled: Bool) {
        guard enabled else { settings.lockEnabled = false; return }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            let alert = NSAlert()
            alert.messageText = "Không bật được khoá app"
            alert.informativeText = "Máy chưa đặt mật khẩu đăng nhập hoặc Touch ID."
            alert.runModal()
            return
        }
        Task {
            if (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "bật khoá ChatDock")) == true {
                settings.lockEnabled = true
            }
        }
    }

    static var biometryName: String? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        return context.biometryType == .touchID ? "Touch ID" : "Sinh trắc học"
    }

    private func autoLockIfIdle() {
        guard settings.lockEnabled, !locked, settings.autoLockMinutes > 0 else { return }
        if Date().timeIntervalSince(lastInteraction) > Double(settings.autoLockMinutes) * 60 { lock() }
    }

    /// Next account (after the selected one, wrapping) that has unread messages.
    func selectNextUnread() {
        guard !accounts.isEmpty else { return }
        let start = selectedID.flatMap { id in accounts.firstIndex { $0.id == id } } ?? -1
        for step in 1...accounts.count {
            let account = accounts[(start + step + accounts.count) % accounts.count]
            if focusHidden.contains(account.id) { continue }
            if (unread[account.id] ?? 0) > 0 || unreadDot.contains(account.id), account.id != selectedID || panel != .web {
                showMainWindow()
                select(account.id)
                return
            }
        }
        NSSound.beep()
    }

    // MARK: Storage

    func clearCache(_ id: UUID) async {
        let store = sessions[id]?.webView.configuration.websiteDataStore ?? WKWebsiteDataStore(forIdentifier: id)
        await store.removeData(
            ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache], modifiedSince: .distantPast
        )
        log.write("cache.cleared", ["account": id.uuidString])
    }

    func clearInboxHistory() {
        inbox.deleteAll()
        refreshInbox()
    }

    private func trimCacheIfDue() {
        // First run a minute after launch, then every six hours.
        guard settings.cacheLimitMB > 0, Date().timeIntervalSince(launchedAt) > 60,
              Date().timeIntervalSince(lastCacheTrim) > 6 * 3600 else { return }
        Task { await trimCacheIfNeeded() }
    }

    /// Above the limit, clears caches of the accounts asleep longest first, then of background
    /// accounts unused longest. The open account is never cleared.
    func trimCacheIfNeeded() async {
        let limit = Int64(settings.cacheLimitMB) * 1_000_000
        guard limit > 0 else { return }
        lastCacheTrim = Date()
        let usage = await StorageMeter.measure(accounts.map(\.id))
        let asleep = accounts.filter { sessions[$0.id] == nil }
            .sorted { (sleptAt[$0.id] ?? .distantPast) < (sleptAt[$1.id] ?? .distantPast) }
            .map(\.id)
        let background = sessions.filter { $0.key != selectedID }
            .sorted { $0.value.lastActive < $1.value.lastActive }
            .map(\.key)
        let plan = CacheTrimmer.plan(cache: usage.mapValues(\.cache), order: asleep + background, limit: limit)
        guard !plan.isEmpty else { return }
        for id in plan { await clearCache(id) }
        log.write("cache.trimmed", ["accounts": plan.count, "limitMB": settings.cacheLimitMB])
    }

    // MARK: Trackers & links

    private func blocksTrackers(_ account: Account) -> Bool {
        TrackerRules.applies(to: account, enabled: settings.blockTrackers)
    }

    private func applyTrackerRules() {
        for (id, session) in sessions {
            guard let account = account(id) else { continue }
            session.setTrackerRules(blocksTrackers(account) ? trackerRules : nil)
        }
    }

    func openExternally(_ url: URL) {
        BrowserChoice.open(url, with: settings.browserBundleID)
    }

    // MARK: Backup

    private static func fileDate() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: Date())
    }

    private func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ChatDock cài đặt \(Self.fileDate()).json"
        panel.allowedContentTypes = [.json]
        panel.message = "Tệp gồm tài khoản, nhóm và cài đặt. Không có phiên đăng nhập, mật khẩu hay nội dung tin nhắn."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let backup = SettingsBackup(
            appVersion: Bundle.main.shortVersion, exportedAt: Date(),
            accounts: accounts, workspaces: workspaces, settings: settings
        )
        do {
            try backup.encoded().write(to: url, options: .atomic)
            log.write("settings.exported", ["accounts": accounts.count, "workspaces": workspaces.count])
        } catch {
            showError("Không xuất được cài đặt", error.localizedDescription)
        }
    }

    func exportPerformance(_ report: PerformanceReport, hours: Int) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ChatDock hiệu năng \(Self.fileDate()).json"
        panel.allowedContentTypes = [.json]
        panel.message = "Tệp gồm số đo RAM, CPU, sự cố và tốc độ kèm tên tài khoản. Không có nội dung tin nhắn."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try JSONSerialization.data(
                withJSONObject: report.json(hours: hours, accounts: accounts),
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            try data.write(to: url, options: .atomic)
            log.write("performance.exported", ["hours": hours])
        } catch {
            showError("Không xuất được báo cáo hiệu năng", error.localizedDescription)
        }
    }

    func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Chọn tệp cài đặt đã xuất từ ChatDock."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let backup: SettingsBackup
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= SettingsBackup.maxFileSize else { throw SettingsBackup.ImportError.tooLarge }
            backup = try SettingsBackup.decode(Data(contentsOf: url))
        } catch {
            showError("Không nhập được tệp này", error.localizedDescription)
            return
        }
        let plan = backup.plan(existing: accounts, workspaces: workspaces, reserved: Set(pendingStoreRemovals))
        var lines = [plan.accounts.isEmpty ? "Không có tài khoản mới." : "\(plan.accounts.count) tài khoản mới, cần đăng nhập lại sau khi nhập."]
        if !plan.workspaces.isEmpty { lines.append("\(plan.workspaces.count) nhóm làm việc mới.") }
        if plan.alreadyPresent > 0 { lines.append("\(plan.alreadyPresent) tài khoản đã có sẵn, giữ nguyên.") }
        if plan.invalid > 0 { lines.append("\(plan.invalid) tài khoản bị bỏ qua vì dịch vụ hoặc địa chỉ không hợp lệ.") }
        lines.append("Khoá app, phím tắt, quyền riêng tư, trình duyệt và giới hạn cache của máy này được giữ nguyên.")
        let alert = NSAlert()
        alert.messageText = "Nhập cài đặt từ “\(url.lastPathComponent)”?"
        alert.informativeText = lines.joined(separator: "\n")
        let useSettings = NSButton(checkboxWithTitle: "Dùng cả cài đặt chung trong tệp", target: nil, action: nil)
        useSettings.state = .on
        useSettings.sizeToFit()
        alert.accessoryView = useSettings
        alert.addButton(withTitle: "Nhập")
        alert.addButton(withTitle: "Huỷ")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        workspaces.append(contentsOf: plan.workspaces)
        accounts.append(contentsOf: plan.accounts)
        if useSettings.state == .on { settings = settings.importing(backup.settings) }
        saveProfile()
        log.write("settings.imported", [
            "accounts": plan.accounts.count, "workspaces": plan.workspaces.count,
            "skipped": plan.alreadyPresent + plan.invalid, "settings": useSettings.state == .on,
        ])
        if selectedID == nil, let first = plan.accounts.first { select(first.id) }
        var delay = 0.0
        for account in plan.accounts where account.sleepPolicy == .alwaysAwake {
            delay += 0.7
            let id = account.id
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.wake(id) }
        }
    }

    func resetSettings() {
        let alert = NSAlert()
        alert.messageText = "Đặt lại cài đặt về mặc định?"
        alert.informativeText = "Tài khoản, phiên đăng nhập và khoá app được giữ lại. Không hoàn tác được: muốn giữ bản sao, hãy bấm Huỷ rồi xuất cài đặt trước."
        alert.addButton(withTitle: "Đặt lại")
        alert.addButton(withTitle: "Huỷ")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        settings = settings.resetToDefaults()
        log.write("settings.reset")
    }

    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ChatDock nhật ký \(Self.fileDate()).txt"
        panel.allowedContentTypes = [.plainText]
        panel.message = "Nhật ký chỉ có thời điểm và số liệu kỹ thuật, không có nội dung tin nhắn hay tên người."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let header = [
            "ChatDock \(Bundle.main.shortVersion) (\(build))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Xuất lúc \(ISO8601DateFormatter().string(from: Date()))",
            "Tài khoản: \(accounts.count), đang chạy: \(sessions.count)",
            "Dịch vụ: \(Set(accounts.map(\.serviceID)).sorted().joined(separator: ", "))",
        ]
        do {
            try DiagnosticsExport.text(log: paths.diagnostics, header: header).write(to: url, atomically: true, encoding: .utf8)
            log.write("diagnostics.exported")
        } catch {
            showError("Không xuất được nhật ký", error.localizedDescription)
        }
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

    /// Setting `settings` saves the profile; while loading, that would write the fields not read yet
    /// (selection, workspaces, watched accounts…) back as empty.
    private var loadingProfile = false

    private func loadProfile() {
        guard let data = try? Data(contentsOf: paths.profile) else { return }
        loadingProfile = true
        defer { loadingProfile = false }
        do {
            let profile = try JSONDecoder().decode(Profile.self, from: data)
            accounts = profile.accounts
            settings = profile.settings
            // Loading is not the user allowing access just now: what was held while locked still goes out.
            channelFloor = 0
            selectedID = profile.selectedID
            pendingStoreRemovals = profile.pendingStoreRemovals
            workspaces = profile.workspaces
            currentWorkspaceID = workspaces.contains { $0.id == profile.currentWorkspaceID } ? profile.currentWorkspaceID : nil
            awakeAtLastQuit = profile.awakeAccountIDs
            let legacy = (UserDefaults.standard.stringArray(forKey: Self.legacyRealtimeKey) ?? []).compactMap(UUID.init(uuidString:))
            let known = Set(accounts.map(\.id))
            realtimeAccounts = Set(profile.realtimeAccountIDs + legacy).intersection(known)
        } catch {
            log.write("profile.decode.failed", ["error": "\(error)"])
            try? FileManager.default.copyItem(at: paths.profile, to: paths.profile.appendingPathExtension("broken"))
        }
    }

    func saveProfile() {
        guard !loadingProfile else { return }
        var profile = Profile()
        profile.accounts = accounts
        profile.settings = settings
        profile.selectedID = selectedID
        profile.pendingStoreRemovals = pendingStoreRemovals
        profile.workspaces = workspaces
        profile.currentWorkspaceID = currentWorkspaceID
        profile.awakeAccountIDs = sessions.filter { $0.key != checking?.id }
            .sorted { $0.value.lastActive > $1.value.lastActive }
            .map(\.key)
        profile.realtimeAccountIDs = realtimeAccounts.sorted { $0.uuidString < $1.uuidString }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(profile), (try? data.write(to: paths.profile, options: .atomic)) != nil else { return }
        UserDefaults.standard.removeObject(forKey: Self.legacyRealtimeKey)
    }
}

/// Holds every awake account's web view. All stay in the window so background accounts keep
/// running at full speed; only the selected one is visible and receives mouse events.
final class WebStackHostView: NSView {
    private weak var selectedView: NSView?

    /// Hides every page and blocks mouse input while ChatDock is locked. Unlike `isHidden` this
    /// keeps the pages running at full speed, so locked accounts still count and notify.
    var concealed = false {
        didSet { alphaValue = concealed ? 0 : 1 }
    }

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
        guard !concealed, let selectedView, selectedView.superview === self else { return nil }
        return selectedView.hitTest(convert(point, from: superview))
    }
}

extension Bundle {
    var shortVersion: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }
}
