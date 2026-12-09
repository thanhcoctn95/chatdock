import AppKit
import Combine
import SwiftUI

@main
enum ChatDockMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = AppModel.shared
    private var window: NSWindow!
    private let accountMenu = NSMenu(title: "Tài khoản")
    private var cancellables = Set<AnyCancellable>()
    /// Menu items whose shortcut the user can change, updated when Settings › Phím tắt changes.
    private var shortcutItems: [ShortcutAction: NSMenuItem] = [:]
    private var statusBar: StatusBarController?

    /// The notification delegate must exist before launch finishes, or a click on a banner that
    /// relaunched the app is delivered to nobody.
    func applicationWillFinishLaunching(_ notification: Notification) {
        model.notifier.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.confirmedQuit = true } }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hosting = NSHostingController(rootView: ContentView().environmentObject(model))
        hosting.sizingOptions = []
        // Lets the SwiftUI .toolbar and the split view's sidebar drive the window's real toolbar.
        hosting.sceneBridgingOptions = [.toolbars]
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.contentViewController = hosting
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 1280, height: 820))
        window.minSize = NSSize(width: 720, height: 480)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = ""
        window.isExcludedFromWindowsMenu = true
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("ChatDockMainWindow")
        model.window = window

        buildMainMenu()
        Publishers.CombineLatest4(model.$accounts, model.$workspaces, model.$currentWorkspaceID, model.$focusHidden)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.rebuildAccountMenu(self.model.visibleAccounts)
            }
            .store(in: &cancellables)
        model.$settings
            .map { settings in ShortcutAction.allCases.map { settings.shortcut($0) } }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applyShortcuts() }
            .store(in: &cancellables)

        model.bootstrap()
        statusBar = StatusBarController(model: model)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        openPanelFromLaunchArgument()
    }

    private func debugDrag(_ points: [Double]) {
        guard let window = model.window else { return }
        let height = window.frame.height
        func post(_ type: NSEvent.EventType, _ x: Double, _ y: Double, after delay: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
                ) else { return }
                NSApp.postEvent(event, atStart: false)
            }
        }
        post(.leftMouseDown, points[0], points[1], after: 0)
        for step in 1...30 {
            let t = Double(step) / 30
            post(.leftMouseDragged, points[0] + (points[2] - points[0]) * t, points[1] + (points[3] - points[1]) * t, after: 0.1 + Double(step) * 0.03)
        }
        post(.leftMouseUp, points[2], points[3], after: 1.3)
    }

    /// `open ChatDock.app --args -debugOpen add-service|settings[:section]|inbox|palette|edit-account|find|toggle-sidebar|downloads`
    /// (find also takes `-debugFind <text>`, drag takes `-debugDrag x0,y0,x1,y1`) for screenshots and QA.
    private func openPanelFromLaunchArgument() {
        if let folder = UserDefaults.standard.string(forKey: "debugSnapshot"), !folder.isEmpty {
            let delay = max(UserDefaults.standard.double(forKey: "debugSnapshotDelay"), 5)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [model] in
                Task { await model.debugSnapshot(to: URL(fileURLWithPath: folder, isDirectory: true)) }
            }
        }
        let value = UserDefaults.standard.string(forKey: "debugOpen") ?? ""
        if value.hasPrefix("settings:"), let section = SettingsSection(rawValue: String(value.dropFirst(9))) {
            model.showSettings(section)
            return
        }
        switch value {
        case "add-service": model.showingAddAccount = true
        case "settings": model.showSettings()
        case "downloads":
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [model] in model.showingDownloads = true }
        case "eval":
            let js = UserDefaults.standard.string(forKey: "debugEval") ?? ""
            let requested = UserDefaults.standard.double(forKey: "debugEvalDelay")
            let delay = requested > 0 ? requested : 8
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [model] in
                Task {
                    // The script is an async function body run in the page world (`return`/`await` allowed).
                    let service = UserDefaults.standard.string(forKey: "debugEvalService")
                    var lines: [String] = []
                    for account in model.accounts where service == nil || account.service.id == service {
                        guard let session = model.session(for: account.id) else { continue }
                        let result: Any?
                        do { result = try await session.webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page) }
                        catch { result = "error: \(error.localizedDescription)" }
                        lines.append("== \(account.name): \(result ?? "nil")")
                    }
                    try? lines.joined(separator: "\n").write(toFile: "/tmp/chatdock-debugrun.txt", atomically: true, encoding: .utf8)
                }
            }
        case "test-notification":
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [model] in
                model.notifier.postInfo(title: "Thông báo thử", body: "Nếu bạn thấy khung này, thông báo của ChatDock đã hoạt động.")
            }
        case "inbox": model.panel = .inbox
        case "palette": model.showingPalette = true
        case "edit-account": model.editingAccount = model.selectedAccount
        case "toggle-sidebar":
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [model] in model.toggleSidebar() }
        case "drag":
            // `-debugDrag x0,y0,x1,y1`: a mouse drag inside the main window (points from its top left).
            let points = (UserDefaults.standard.string(forKey: "debugDrag") ?? "").split(separator: ",").compactMap { Double($0) }
            guard points.count == 4 else { break }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.debugDrag(points) }
        case "find":
            model.findQuery = UserDefaults.standard.string(forKey: "debugFind") ?? ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [model] in
                model.showFind()
                model.find()
            }
        default: break
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { model.showMainWindow() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.settings.confirmQuit, !confirmedQuit else { return unloadThenTerminate() }
        let alert = NSAlert()
        alert.messageText = "Thoát ChatDock?"
        alert.informativeText = "Sau khi thoát, bạn sẽ không nhận được thông báo tin nhắn mới."
        alert.addButton(withTitle: "Thoát")
        alert.addButton(withTitle: "Huỷ")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Không hỏi lại"
        NSApp.activate()
        let quit = alert.runModal() == .alertFirstButtonReturn
        if quit, alert.suppressionButton?.state == .on { model.settings.confirmQuit = false }
        return quit ? unloadThenTerminate() : .terminateCancel
    }

    private func unloadThenTerminate() -> NSApplication.TerminateReply {
        model.unloadPagesBeforeQuit { NSApp.reply(toApplicationShouldTerminate: true) } ? .terminateLater : .terminateNow
    }

    /// Logging out or restarting the Mac must not be blocked by the quit question.
    private var confirmedQuit = false

    func applicationWillTerminate(_ notification: Notification) { model.shutdown() }

    func windowDidBecomeKey(_ notification: Notification) { changed() }
    func windowDidResignKey(_ notification: Notification) { changed() }
    func windowDidMiniaturize(_ notification: Notification) { changed() }
    func windowDidDeminiaturize(_ notification: Notification) { changed() }
    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.changed() }
    }

    private func changed() {
        model.updateActivity()
        model.markSelectedRead()
    }

    // MARK: Actions

    @objc func showAbout(_ sender: Any?) {
        let credits = NSAttributedString(
            string: "Gom các ứng dụng nhắn tin vào một cửa sổ, mỗi tài khoản một kho đăng nhập riêng.\n\nCách đếm tin chưa đọc tham khảo ferdium-recipes (MIT).",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        )
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }

    @objc func showSettings(_ sender: Any?) { model.showSettings() }
    @objc func toggleInbox(_ sender: Any?) { model.showMainWindow(); model.panel = model.panel == .inbox ? .web : .inbox }
    @objc func addAccount(_ sender: Any?) { model.showMainWindow(); model.showingAddAccount = true }
    @objc func editAccount(_ sender: Any?) { model.editingAccount = model.selectedAccount }
    @objc func reloadPage(_ sender: Any?) { model.reloadSelected() }
    @objc func goBack(_ sender: Any?) { model.goBack() }
    @objc func goForward(_ sender: Any?) { model.goForward() }
    @objc func zoomIn(_ sender: Any?) { model.zoom(by: 0.1) }
    @objc func zoomOut(_ sender: Any?) { model.zoom(by: -0.1) }
    @objc func zoomReset(_ sender: Any?) { model.zoom(by: nil) }
    @objc func nextAccount(_ sender: Any?) { model.selectNeighbor(1) }
    @objc func previousAccount(_ sender: Any?) { model.selectNeighbor(-1) }
    @objc func sleepAccount(_ sender: Any?) { if let id = model.selectedID { model.requestSleep(id) } }
    @objc func toggleDoNotDisturb(_ sender: Any?) { model.setDoNotDisturb(model.settings.doNotDisturb ? nil : .untilOff) }
    @objc func doNotDisturbPreset(_ sender: NSMenuItem) {
        model.setDoNotDisturb(DoNotDisturbPreset.allCases.first { $0.rawValue == sender.representedObject as? String })
    }
    @objc func showPalette(_ sender: Any?) {
        guard !model.locked else { return }
        model.showMainWindow()
        model.showingPalette.toggle()
    }
    @objc func nextUnread(_ sender: Any?) { if !model.locked { model.selectNextUnread() } }
    @objc func lockApp(_ sender: Any?) {
        if model.settings.lockEnabled {
            model.lock()
        } else {
            model.showSettings(.lock)
        }
    }
    @objc func toggleChatDockSidebar(_ sender: Any?) { model.toggleSidebar() }
    @objc func goHome(_ sender: Any?) { if let id = model.selectedID { model.goHome(id) } }
    @objc func duplicateAccount(_ sender: Any?) { if let id = model.selectedID { model.duplicate(id) } }
    @objc func showMainWindow(_ sender: Any?) { model.showMainWindow() }

    @objc func selectAccount(_ sender: NSMenuItem) {
        model.showMainWindow()
        model.select(index: sender.tag)
    }

    @objc func selectWorkspace(_ sender: NSMenuItem) {
        guard !model.locked else { return }
        model.showMainWindow()
        model.selectWorkspace(model.workspaces.indices.contains(sender.tag) ? model.workspaces[sender.tag].id : nil)
    }

    @objc func showFind(_ sender: Any?) { model.showFind() }
    @objc func findNext(_ sender: Any?) { model.findQuery.isEmpty ? model.showFind() : model.find() }
    @objc func findPrevious(_ sender: Any?) { model.findQuery.isEmpty ? model.showFind() : model.find(backwards: true) }

    // MARK: Menu

    private func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    /// A menu item with the shortcut chosen for `shortcut` in Settings › Phím tắt.
    private func item(_ title: String, _ action: Selector, shortcut: ShortcutAction) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        shortcutItems[shortcut] = item
        apply(model.settings.shortcut(shortcut), to: item)
        return item
    }

    private func apply(_ combo: HotKeyCombo?, to item: NSMenuItem) {
        item.keyEquivalent = combo?.menuKeyEquivalent ?? ""
        item.keyEquivalentModifierMask = combo?.flags ?? []
    }

    private func applyShortcuts() {
        for (action, item) in shortcutItems { apply(model.settings.shortcut(action), to: item) }
    }

    private func buildMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu(title: "ChatDock")
        appMenu.addItem(item("Giới thiệu ChatDock", #selector(showAbout(_:))))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Cài đặt…", #selector(showSettings(_:)), shortcut: .settings))
        appMenu.addItem(item("Khoá ChatDock", #selector(lockApp(_:)), shortcut: .lock))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Ẩn ChatDock", #selector(NSApplication.hide(_:)), "h"))
        appMenu.addItem(item("Ẩn ứng dụng khác", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        appMenu.addItem(item("Hiện tất cả", #selector(NSApplication.unhideAllApplications(_:))))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Thoát ChatDock", #selector(NSApplication.terminate(_:)), "q"))
        add(appMenu, to: main)

        let edit = NSMenu(title: "Sửa")
        edit.addItem(item("Hoàn tác", Selector(("undo:")), "z"))
        edit.addItem(item("Làm lại", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cắt", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Sao chép", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Dán", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Dán và khớp kiểu", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]))
        edit.addItem(item("Chọn tất cả", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())

        let find = NSMenu(title: "Tìm")
        find.addItem(item("Tìm trong trang…", #selector(showFind(_:)), shortcut: .find))
        find.addItem(item("Tìm tiếp", #selector(findNext(_:)), "g"))
        find.addItem(item("Tìm trước", #selector(findPrevious(_:)), "g", [.command, .shift]))
        edit.addItem(submenu(find))

        // Standard AppKit actions: WKWebView answers them for the text field being typed in.
        let spelling = NSMenu(title: "Chính tả và ngữ pháp")
        spelling.addItem(item("Hiện Chính tả và ngữ pháp", #selector(NSText.showGuessPanel(_:)), ":"))
        spelling.addItem(item("Kiểm tra tài liệu ngay", #selector(NSText.checkSpelling(_:)), ";"))
        spelling.addItem(.separator())
        spelling.addItem(item("Kiểm tra chính tả khi nhập", #selector(NSTextView.toggleContinuousSpellChecking(_:))))
        spelling.addItem(item("Kiểm tra ngữ pháp với chính tả", #selector(NSTextView.toggleGrammarChecking(_:))))
        spelling.addItem(item("Tự động sửa lỗi chính tả", #selector(NSTextView.toggleAutomaticSpellingCorrection(_:))))
        edit.addItem(submenu(spelling))

        let substitutions = NSMenu(title: "Thay thế")
        substitutions.addItem(item("Hiện Thay thế", #selector(NSTextView.orderFrontSubstitutionsPanel(_:))))
        substitutions.addItem(.separator())
        substitutions.addItem(item("Ngoặc kép thông minh", #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:))))
        substitutions.addItem(item("Gạch ngang thông minh", #selector(NSTextView.toggleAutomaticDashSubstitution(_:))))
        substitutions.addItem(item("Thay thế văn bản", #selector(NSTextView.toggleAutomaticTextReplacement(_:))))
        edit.addItem(submenu(substitutions))

        edit.addItem(.separator())
        edit.addItem(item("Biểu tượng & Ký hiệu", #selector(NSApplication.orderFrontCharacterPalette(_:)), " ", [.command, .control]))
        add(edit, to: main)

        let view = NSMenu(title: "Xem")
        view.addItem(item("Bảng lệnh…", #selector(showPalette(_:)), shortcut: .palette))
        view.addItem(item("Thu gọn/mở rộng thanh bên", #selector(toggleChatDockSidebar(_:)), shortcut: .toggleSidebar))
        view.addItem(.separator())
        view.addItem(item("Tải lại trang", #selector(reloadPage(_:)), shortcut: .reload))
        view.addItem(item("Về trang chủ", #selector(goHome(_:)), shortcut: .home))
        view.addItem(item("Quay lại", #selector(goBack(_:)), shortcut: .back))
        view.addItem(item("Tiến tới", #selector(goForward(_:)), shortcut: .forward))
        view.addItem(.separator())
        view.addItem(item("Phóng to", #selector(zoomIn(_:)), "="))
        view.addItem(item("Thu nhỏ", #selector(zoomOut(_:)), "-"))
        view.addItem(item("Cỡ thật", #selector(zoomReset(_:)), "0"))
        view.addItem(.separator())
        view.addItem(item("Hộp thư thông báo", #selector(toggleInbox(_:)), shortcut: .inbox))
        view.addItem(item("Không làm phiền", #selector(toggleDoNotDisturb(_:)), shortcut: .doNotDisturb))
        let presets = NSMenu(title: "Không làm phiền trong…")
        for preset in DoNotDisturbPreset.allCases where preset != .untilOff {
            let entry = item(preset.label, #selector(doNotDisturbPreset(_:)))
            entry.representedObject = preset.rawValue
            presets.addItem(entry)
        }
        view.addItem(submenu(presets))
        view.addItem(.separator())
        view.addItem(item("Toàn màn hình", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        add(view, to: main)

        add(accountMenu, to: main)
        rebuildAccountMenu(model.visibleAccounts)

        let windowMenu = NSMenu(title: "Cửa sổ")
        windowMenu.addItem(item("Thu nhỏ", #selector(NSWindow.performMiniaturize(_:)), "m"))
        windowMenu.addItem(item("Thu phóng", #selector(NSWindow.performZoom(_:))))
        windowMenu.addItem(item("Đóng", #selector(NSWindow.performClose(_:)), "w"))
        windowMenu.addItem(.separator())
        windowMenu.addItem(item("Cửa sổ ChatDock", #selector(showMainWindow(_:))))
        add(windowMenu, to: main)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }

    private func add(_ menu: NSMenu, to main: NSMenu) {
        main.addItem(submenu(menu))
    }

    private func submenu(_ menu: NSMenu) -> NSMenuItem {
        let holder = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }

    private func rebuildAccountMenu(_ accounts: [Account]) {
        accountMenu.removeAllItems()
        accountMenu.addItem(item("Thêm tài khoản…", #selector(addAccount(_:)), shortcut: .addAccount))
        accountMenu.addItem(item("Cài đặt tài khoản này…", #selector(editAccount(_:)), shortcut: .editAccount))
        accountMenu.addItem(item("Tin chưa đọc tiếp theo", #selector(nextUnread(_:)), shortcut: .nextUnread))
        accountMenu.addItem(item("Cho tài khoản này ngủ", #selector(sleepAccount(_:))))
        accountMenu.addItem(item("Nhân bản tài khoản này", #selector(duplicateAccount(_:))))
        accountMenu.addItem(.separator())
        accountMenu.addItem(item("Tài khoản trước", #selector(previousAccount(_:)), shortcut: .previousAccount))
        accountMenu.addItem(item("Tài khoản tiếp theo", #selector(nextAccount(_:)), shortcut: .nextAccount))
        if !model.workspaces.isEmpty {
            accountMenu.addItem(.separator())
            let all = item("Tất cả tài khoản", #selector(selectWorkspace(_:)), "0", [.command, .control])
            all.tag = -1
            all.state = model.currentWorkspaceID == nil ? .on : .off
            accountMenu.addItem(all)
            for (index, workspace) in model.workspaces.enumerated() {
                let entry = item("Nhóm: \(workspace.name)", #selector(selectWorkspace(_:)),
                                 index < 9 ? "\(index + 1)" : "", [.command, .control])
                entry.tag = index
                entry.state = model.currentWorkspaceID == workspace.id ? .on : .off
                accountMenu.addItem(entry)
            }
        }
        guard !accounts.isEmpty else { return }
        accountMenu.addItem(.separator())
        for (index, account) in accounts.enumerated() {
            let entry = item(account.name, #selector(selectAccount(_:)), index < 9 ? "\(index + 1)" : "")
            entry.tag = index
            accountMenu.addItem(entry)
        }
    }
}
