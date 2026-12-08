import AppKit
import Combine
import SwiftUI

/// Menu bar item showing the total unread count; clicking it opens a popover with each account.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopover(close: { [weak self] in self?.popover.performClose(nil) })
                .environmentObject(model)
        )
        model.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        refresh()
    }

    private func refresh() {
        guard model.settings.menuBarIcon else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        let item = self.item ?? makeItem()
        let total = model.settings.menuBarCount ? model.totalUnread : 0
        let symbol = model.locked ? "lock.fill" : model.isQuiet ? "moon.fill" : "bubble.left.and.bubble.right.fill"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "ChatDock")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.imagePosition = total > 0 ? .imageLeading : .imageOnly
        item.button?.title = total > 0 ? (total > 999 ? " 999+" : " \(total)") : ""
        item.button?.toolTip = model.totalUnread > 0 ? "ChatDock: \(model.totalUnread) tin chưa đọc" : "ChatDock"
    }

    private func makeItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        self.item = item
        return item
    }

    @objc private func toggle(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.refreshInbox()
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

private struct MenuBarPopover: View {
    @EnvironmentObject private var model: AppModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("ChatDock").font(.headline)
                Spacer()
                if let status = model.doNotDisturbStatus {
                    Label(status, systemImage: "moon.fill").font(.caption).foregroundStyle(.secondary)
                } else if model.quietNow {
                    Label("Giờ yên lặng", systemImage: "moon.fill").font(.caption).foregroundStyle(.secondary)
                } else if !model.focusHidden.isEmpty {
                    Label("Đang tập trung", systemImage: "eye.slash").font(.caption).foregroundStyle(.secondary)
                }
                Menu {
                    ForEach(DoNotDisturbPreset.allCases) { preset in
                        Button(preset.label) { model.setDoNotDisturb(preset) }
                    }
                    if model.settings.doNotDisturb {
                        Divider()
                        Button("Tắt Không làm phiền") { model.setDoNotDisturb(nil) }
                    }
                } label: {
                    Image(systemName: model.settings.doNotDisturb ? "moon.fill" : "moon")
                } primaryAction: {
                    model.setDoNotDisturb(model.settings.doNotDisturb ? nil : .untilOff)
                }
                .fixedSize()
                .help("Không làm phiền: bấm để bật/tắt, mũi tên để chọn thời gian")
            }
            .padding(12)
            Divider()

            if model.locked {
                VStack(spacing: 8) {
                    Image(systemName: "lock.fill").font(.title)
                    Text("ChatDock đang khoá").font(.headline)
                    if model.totalUnread > 0 {
                        Text("\(model.totalUnread) tin chưa đọc").foregroundStyle(.secondary)
                    }
                    Button("Mở khoá…") { close(); model.showMainWindow(); model.unlock() }
                }
                .frame(maxWidth: .infinity)
                .padding(20)
            } else if model.accounts.isEmpty {
                Text("Chưa có tài khoản nào.").foregroundStyle(.secondary).padding(20)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.accounts.filter { !model.focusHidden.contains($0.id) }) { account in accountRow(account) }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 300)
                recent
            }

            Divider()
            HStack {
                Button("Mở ChatDock") { close(); model.showMainWindow() }
                Button("Tin chưa đọc tiếp theo") { close(); model.selectNextUnread() }
                    .disabled(model.totalUnread == 0 || model.locked)
                Spacer()
                Button("Thoát") { NSApp.terminate(nil) }
            }
            .padding(10)
        }
        .frame(width: 340)
    }

    private func accountRow(_ account: Account) -> some View {
        let count = account.showBadge ? model.unread[account.id] ?? 0 : 0
        let asleep = !model.awake.contains(account.id)
        return Button {
            close()
            model.showMainWindow()
            model.select(account.id)
        } label: {
            HStack(spacing: 10) {
                AccountTile(account: account, size: 26).opacity(asleep ? 0.5 : 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.name).lineLimit(1)
                    if asleep {
                        Text("Đang ngủ").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if count > 0 {
                    CountBadge(count: count)
                } else if account.showBadge && model.unreadDot.contains(account.id) {
                    UnreadDot()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Latest unread notifications, only when previews are allowed.
    @ViewBuilder
    private var recent: some View {
        let _ = model.inboxRevision
        let entries = model.settings.notificationPreview
            ? model.inbox.list(search: "", unreadOnly: true, limit: 8).filter { !model.focusHidden.contains($0.accountID) }.prefix(4).map { $0 }
            : []
        if !entries.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Thông báo mới").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(entries) { entry in
                    Button {
                        close()
                        model.open(entry)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title.isEmpty ? (model.account(entry.accountID)?.name ?? "") : entry.title)
                                .font(.callout.weight(.medium)).lineLimit(1)
                            Text(entry.body).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
    }
}
