import AppKit
import SwiftUI

/// Settings live in their own window, like most Mac apps, so the open account stays visible.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private unowned let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    var isKey: Bool { window?.isKeyWindow == true }
    var isVisible: Bool { window?.isVisible == true }

    func show() {
        let window = self.window ?? makeWindow()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close() {
        window?.close()
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: SettingsView().environmentObject(model))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.contentViewController = hosting
        window.title = "Cài đặt"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.setContentSize(NSSize(width: 860, height: 660))
        window.minSize = NSSize(width: 720, height: 480)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("ChatDockSettingsWindow")
        self.window = window
        return window
    }

    func windowWillClose(_ notification: Notification) {
        // Leaves keyboard focus with the open account again.
        DispatchQueue.main.async { [weak self] in self?.model.updateActivity() }
    }
}
