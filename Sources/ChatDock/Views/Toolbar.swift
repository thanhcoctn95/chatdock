import SwiftUI

/// Toolbar of the main window: account title on the left; palette, downloads, reload and the
/// account menu on the right.
struct MainToolbar: ToolbarContent {
    @ObservedObject var model: AppModel

    var body: some ToolbarContent {
        if model.locked {
            ToolbarItem(placement: .navigation) {
                Label("Đang khoá", systemImage: "lock.fill").labelStyle(.titleAndIcon).foregroundStyle(.secondary)
            }
        } else {
            unlockedItems
        }
    }

    @ToolbarContentBuilder
    private var unlockedItems: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                model.toggleSidebar()
            } label: {
                Image(systemName: "sidebar.left")
            }
            .help(model.withShortcut(model.settings.sidebarExpanded ? "Thu gọn thanh bên" : "Mở rộng thanh bên", .toggleSidebar))
        }
        ToolbarItem(placement: .navigation) {
            ToolbarTitle(model: model)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.showingPalette = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "magnifyingglass")
                    Text(model.shortcutLabel(.palette)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .help(model.withShortcut("Bảng lệnh: chuyển tài khoản, chạy lệnh", .palette))

            DownloadsButton(center: model.downloads, open: $model.showingDownloads)

            Button {
                model.reloadSelected()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help(model.withShortcut("Tải lại trang", .reload))
            .disabled(model.selectedID == nil)

            if let account = model.selectedAccount {
                AccountActionsMenu(model: model, account: account)
            }
        }
    }
}

private struct ToolbarTitle: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            switch model.panel {
            case .inbox:
                Image(systemName: "tray.full")
                Text("Hộp thư thông báo").font(.headline)
            case .web:
                if let account = model.selectedAccount {
                    AccountTile(account: account, size: 20)
                    Text(account.name).font(.headline).lineLimit(1)
                    if model.loading.contains(account.id) {
                        ProgressView().controlSize(.small).help("Đang tải…")
                    }
                } else {
                    Text("ChatDock").font(.headline)
                }
            }
        }
        .padding(.horizontal, 4)
        .fixedSize()
    }
}

struct AccountActionsMenu: View {
    @ObservedObject var model: AppModel
    let account: Account

    var body: some View {
        Menu {
            AccountActionItems(model: model, account: account)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        .help("Tuỳ chọn tài khoản")
    }
}

/// Shared by the toolbar "…" menu and the sidebar context menu.
struct AccountActionItems: View {
    @ObservedObject var model: AppModel
    let account: Account

    var body: some View {
        if model.awake.contains(account.id) {
            Button("Cho ngủ") { model.requestSleep(account.id) }
        } else {
            Button("Đánh thức") { model.wake(account.id) }
        }
        Button("Tải lại") { model.reload(account.id) }
        Divider()
        Button("Về trang chủ") { model.goHome(account.id) }
        Button("Đặt trang này làm trang chủ") { model.setCurrentPageAsHome(account.id) }
            .disabled(!model.awake.contains(account.id))
        if account.homeURL != nil {
            Button("Dùng lại trang chủ mặc định") {
                model.update(account.id) { $0.homeURL = nil }
                model.goHome(account.id)
            }
        }
        Divider()
        WorkspaceMenu(model: model, account: account)
        Button("Nhân bản (đăng nhập tài khoản khác)") { model.duplicate(account.id) }
        Button("Cài đặt tài khoản…") { model.editingAccount = account }
        Button("Xoá khỏi ChatDock…", role: .destructive) { model.pendingDelete = account }
    }
}

/// "Nhóm" submenu: move an account to a workspace.
struct WorkspaceMenu: View {
    @ObservedObject var model: AppModel
    let account: Account

    var body: some View {
        Menu("Nhóm làm việc") {
            Button {
                model.setWorkspace(nil, for: account.id)
            } label: {
                if account.workspaceID == nil || model.workspace(account.workspaceID) == nil {
                    Label("Không thuộc nhóm", systemImage: "checkmark")
                } else {
                    Text("Không thuộc nhóm")
                }
            }
            if !model.workspaces.isEmpty { Divider() }
            ForEach(model.workspaces) { workspace in
                Button {
                    model.setWorkspace(workspace.id, for: account.id)
                } label: {
                    if account.workspaceID == workspace.id {
                        Label(workspace.name, systemImage: "checkmark")
                    } else {
                        Text(workspace.name)
                    }
                }
            }
            Divider()
            Button("Nhóm mới…") { model.promptNewWorkspace(moving: account.id) }
        }
    }
}

// MARK: Downloads

private struct DownloadsButton: View {
    @ObservedObject var center: DownloadCenter
    @Binding var open: Bool

    var body: some View {
        Button {
            open.toggle()
        } label: {
            // The ring is always there, only hidden: the popover is anchored to this label, and a
            // label that changes structure while the popover opens (a download that starts and
            // ends at once) makes SwiftUI drop the popover.
            let fraction = center.activeFraction
            ZStack {
                Image(systemName: "arrow.down")
                Circle().stroke(Color.secondary.opacity(0.3), lineWidth: 2).frame(width: 20, height: 20)
                    .opacity(fraction == nil ? 0 : 1)
                Circle().trim(from: 0, to: max(0.04, fraction ?? 0))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 20, height: 20)
                    .opacity(fraction == nil ? 0 : 1)
            }
            .frame(width: 20, height: 20)
            .overlay(alignment: .topTrailing) {
                if center.activeCount > 1 {
                    Text("\(center.activeCount)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .frame(minWidth: 13, minHeight: 13)
                        .background(Capsule().fill(Color.accentColor))
                        .offset(x: 7, y: -5)
                }
            }
        }
        .help(center.activeCount > 0 ? "Đang tải \(center.activeCount) tệp" : "Tải xuống")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            DownloadsPanel(center: center)
        }
    }
}

private struct DownloadsPanel: View {
    @ObservedObject var center: DownloadCenter
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tải xuống").font(.headline)
                Spacer()
                Button("Mở thư mục") { model.openDownloadsFolder() }
                    .help(model.settings.downloadsURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                Button("Xoá danh sách") { center.clearFinished() }
                    .disabled(center.items.allSatisfy(\.isActive))
            }
            .padding(12)
            Divider()
            if center.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle").font(.system(size: 26)).foregroundStyle(.tertiary)
                    Text("Chưa có tệp nào được tải trong lần mở app này.")
                    Text("Tệp tải từ mọi tài khoản sẽ hiện ở đây và lưu vào \(folderName).")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(center.items) { item in
                            DownloadRow(item: item, account: model.account(item.accountID))
                            Divider().padding(.leading, 52)
                        }
                    }
                }
                .frame(maxHeight: 340)
            }
        }
        .frame(width: 380)
    }

    private var folderName: String {
        model.settings.downloadFolder == nil ? "thư mục Tải về" : "“\(model.settings.downloadsURL.lastPathComponent)”"
    }
}

private struct DownloadRow: View {
    @ObservedObject var item: DownloadItem
    let account: Account?

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: (item.filename as NSString).pathExtension) ?? .data))
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.filename).lineLimit(1).truncationMode(.middle)
                if item.isActive {
                    ProgressView(value: item.fraction).controlSize(.small)
                }
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if item.isActive {
                Button { item.cancel() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Huỷ tải")
            } else if item.state == .finished {
                Button { item.reveal() } label: { Image(systemName: "magnifyingglass.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Hiện trong Finder")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { item.open() }
    }

    private var status: String {
        let source = account?.name ?? "Tài khoản đã xoá"
        let size = item.totalBytes > 0 ? ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file) : nil
        switch item.state {
        case .starting: return "Đang chuẩn bị · \(source)"
        case .running: return "\(Int(item.fraction * 100))%\(size.map { " của \($0)" } ?? "") · \(source)"
        case .finished: return [size, source, item.started.relativeVietnamese].compactMap { $0 }.joined(separator: " · ")
        case .failed: return "Lỗi tải · \(source)"
        case .cancelled: return "Đã huỷ · \(source)"
        }
    }
}

// MARK: Command palette

struct CommandPalette: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private struct Command: Identifiable {
        let id: String
        let title: String
        var detail = ""
        var shortcut = ""
        var symbol: String?
        var account: Account?
        var badge = 0
        let run: () -> Void
    }

    private var commands: [Command] {
        let visible = model.visibleAccounts
        var list: [Command] = model.accounts.filter { !model.focusHidden.contains($0.id) }.map { account in
            let index = visible.firstIndex { $0.id == account.id }
            var detail = account.service.isCustom ? (account.defaultURL.host ?? "") : account.service.name
            if let workspace = model.workspace(account.workspaceID) { detail += " · \(workspace.name)" }
            return Command(
                id: "account-\(account.id)", title: account.name, detail: detail,
                shortcut: index.map { $0 < 9 ? "⌘\($0 + 1)" : "" } ?? "", account: account,
                badge: account.showBadge ? model.unread[account.id] ?? 0 : 0
            ) { model.showMainWindow(); model.select(account.id) }
        }
        if !model.workspaces.isEmpty {
            list.append(Command(id: "workspace-all", title: "Nhóm: Tất cả tài khoản", shortcut: "⌃⌘0", symbol: "square.stack",
                                badge: model.totalUnread) { model.selectWorkspace(nil) })
            for (index, workspace) in model.workspaces.enumerated() {
                list.append(Command(
                    id: "workspace-\(workspace.id)", title: "Nhóm: \(workspace.name)",
                    shortcut: index < 9 ? "⌃⌘\(index + 1)" : "", symbol: workspace.symbol,
                    badge: model.unread(inWorkspace: workspace.id)
                ) { model.selectWorkspace(workspace.id) })
            }
        }
        list.append(Command(id: "workspace-new", title: "Tạo nhóm làm việc…", symbol: "folder.badge.plus") {
            model.promptNewWorkspace(moving: nil)
        })
        list.append(Command(id: "add", title: "Thêm dịch vụ…", shortcut: model.shortcutLabel(.addAccount), symbol: "plus") { model.showingAddAccount = true })
        list.append(Command(id: "inbox", title: "Hộp thư thông báo", shortcut: model.shortcutLabel(.inbox), symbol: "tray.full") { model.panel = .inbox })
        list.append(Command(
            id: "dnd", title: model.settings.doNotDisturb ? "Tắt Không làm phiền" : "Bật Không làm phiền",
            detail: model.doNotDisturbStatus ?? "", shortcut: model.shortcutLabel(.doNotDisturb), symbol: "moon"
        ) { model.setDoNotDisturb(model.settings.doNotDisturb ? nil : .untilOff) })
        for preset in DoNotDisturbPreset.allCases where preset != .untilOff {
            list.append(Command(id: "dnd-\(preset.rawValue)", title: "Không làm phiền: \(preset.label.lowercased())", symbol: "moon.zzz") {
                model.setDoNotDisturb(preset)
            })
        }
        list.append(Command(id: "settings", title: "Cài đặt", shortcut: model.shortcutLabel(.settings), symbol: "gearshape") { model.showSettings() })
        if model.totalUnread > 0 {
            list.insert(Command(id: "next-unread", title: "Tin chưa đọc tiếp theo", shortcut: model.shortcutLabel(.nextUnread), symbol: "envelope.badge") {
                model.selectNextUnread()
            }, at: list.firstIndex { !$0.id.hasPrefix("account-") } ?? list.count)
        }
        if model.settings.lockEnabled {
            list.append(Command(id: "lock", title: "Khoá ChatDock", shortcut: model.shortcutLabel(.lock), symbol: "lock") { model.lock() })
        }
        for section in SettingsSection.allCases {
            list.append(Command(id: "settings-\(section.rawValue)", title: "Cài đặt › \(section.title)", symbol: section.symbol) {
                model.showSettings(section)
            })
        }
        if let account = model.selectedAccount {
            let name = account.name
            list.append(Command(id: "reload", title: "Tải lại \(name)", shortcut: model.shortcutLabel(.reload), symbol: "arrow.clockwise") { model.reload(account.id) })
            if model.awake.contains(account.id) {
                list.append(Command(id: "find", title: "Tìm trong trang \(name)", shortcut: model.shortcutLabel(.find), symbol: "text.magnifyingglass") { model.showFind() })
            }
            list.append(Command(id: "home", title: "Về trang chủ của \(name)", symbol: "house") { model.goHome(account.id) })
            if model.awake.contains(account.id) {
                list.append(Command(id: "sleep", title: "Cho \(name) ngủ", symbol: "moon.zzz") { model.requestSleep(account.id) })
            }
            list.append(Command(id: "duplicate", title: "Nhân bản \(name)", symbol: "plus.square.on.square") { model.duplicate(account.id) })
            list.append(Command(id: "edit", title: "Cài đặt tài khoản \(name)…", shortcut: model.shortcutLabel(.editAccount), symbol: "slider.horizontal.3") { model.editingAccount = account })
        }
        list.append(Command(id: "downloads", title: "Tải xuống", symbol: "arrow.down.circle") { model.showingDownloads = true })
        list.append(Command(id: "downloads-folder", title: "Mở thư mục lưu tệp tải về", symbol: "folder") { model.openDownloadsFolder() })
        let needle = InboxStore.fold(query.trimmingCharacters(in: .whitespaces))
        guard !needle.isEmpty else { return list }
        return list.filter { command in
            let haystack = InboxStore.fold(command.title + " " + command.detail)
            return needle.split(separator: " ").allSatisfy { haystack.contains($0) }
        }
    }

    var body: some View {
        let items = commands
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Tìm tài khoản hoặc lệnh", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { run(items) }
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, command in
                            row(command, selected: index == highlighted)
                                .id(command.id)
                                .onTapGesture { highlighted = index; run(items) }
                        }
                        if items.isEmpty {
                            Text("Không có kết quả").foregroundStyle(.secondary).padding(20)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 360)
                .onChange(of: highlighted) { _, value in
                    if items.indices.contains(value) { proxy.scrollTo(items[value].id) }
                }
            }
        }
        .frame(width: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
        .onAppear { focused = true; highlighted = 0 }
        .onChange(of: query) { highlighted = 0 }
        .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, max(items.count - 1, 0)); return .handled }
        .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
        .onKeyPress(.escape) { model.showingPalette = false; return .handled }
    }

    private func row(_ command: Command, selected: Bool) -> some View {
        HStack(spacing: 10) {
            if let account = command.account {
                AccountTile(account: account, size: 24)
            } else {
                Image(systemName: command.symbol ?? "command")
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.secondary)
            }
            Text(command.title).lineLimit(1)
            if !command.detail.isEmpty, command.detail != command.title {
                Text(command.detail).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if command.badge > 0 { CountBadge(count: command.badge) }
            if !command.shortcut.isEmpty {
                Text(command.shortcut).font(.callout.monospaced()).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor.opacity(0.25) : .clear))
        .contentShape(Rectangle())
    }

    private func run(_ items: [Command]) {
        guard items.indices.contains(highlighted) else { return }
        let command = items[highlighted]
        model.showingPalette = false
        DispatchQueue.main.async { command.run() }
    }
}
