import SwiftUI
import UserNotifications

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, accounts, storage, notifications, focus, shortcuts, privacy, lock, license, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "Chung"
        case .accounts: "Tài khoản & dịch vụ"
        case .storage: "Lưu trữ"
        case .notifications: "Thông báo"
        case .focus: "Tập trung"
        case .shortcuts: "Phím tắt"
        case .privacy: "Quyền riêng tư"
        case .lock: "Khoá app"
        case .license: "Giấy phép"
        case .about: "Giới thiệu"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .accounts: "person.2"
        case .storage: "internaldrive"
        case .notifications: "bell.badge"
        case .focus: "moon"
        case .shortcuts: "keyboard"
        case .privacy: "hand.raised"
        case .lock: "lock"
        case .license: "checkmark.seal"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { model.settingsSection }, set: { if let value = $0 { model.settingsSection = value } })) {
                ForEach(SettingsSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol).tag(section)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 210, max: 210)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.settingsSection.title)
                        .font(.system(size: 26, weight: .bold))
                        .padding(.horizontal, 30)
                        .padding(.top, 6)
                        .padding(.bottom, 2)
                    Group {
                        switch model.settingsSection {
                        case .general: GeneralSettings()
                        case .accounts: AccountsSettings()
                        case .storage: StorageSettings()
                        case .notifications: NotificationSettings()
                        case .focus: FocusSettings()
                        case .shortcuts: ShortcutsSettings()
                        case .privacy: PrivacySettings()
                        case .lock: LockSettings()
                        case .license: LicenseSettings()
                        case .about: AboutSettings()
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 24)
            }
            .id(model.settingsSection)
        }
        .frame(minWidth: 720, minHeight: 480)
        .sheet(item: Binding(
            get: { model.dialogsInSettings ? model.editingAccount : nil },
            set: { model.editingAccount = $0 }
        )) { account in
            AccountEditView(account: account).environmentObject(model)
        }
        .alert(
            "Xoá tài khoản?",
            isPresented: Binding(
                get: { model.dialogsInSettings && model.pendingDelete != nil },
                set: { if !$0 { model.pendingDelete = nil } }
            ),
            presenting: model.pendingDelete
        ) { account in
            Button("Xoá", role: .destructive) { model.removeAccount(account.id) }
            Button("Huỷ", role: .cancel) {}
        } message: { account in
            Text("“\(account.name)” cùng dữ liệu đăng nhập và lịch sử thông báo của tài khoản này sẽ bị xoá khỏi máy.")
        }
    }
}

private extension View {
    /// Grouped-form footers on macOS align wrapped lines to the trailing edge; settings notes read better left-aligned.
    func settingsFooter() -> some View {
        foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Sections

private struct GeneralSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var browsers: [BrowserApp] = []

    var body: some View {
        Form {
            Section("Khởi động") {
                Toggle("Mở ChatDock khi đăng nhập máy", isOn: Binding(
                    get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }
                ))
                Toggle("Hỏi trước khi thoát", isOn: $model.settings.confirmQuit)
            }
            Section("Hiển thị") {
                Picker("Giao diện ChatDock", selection: $model.settings.appAppearance) {
                    ForEach(PageAppearance.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Biểu tượng trên thanh menu", isOn: $model.settings.menuBarIcon)
                Toggle("Số tin chưa đọc trên thanh menu", isOn: $model.settings.menuBarCount)
                    .disabled(!model.settings.menuBarIcon)
                Toggle("Hiện tổng số tin chưa đọc trên Dock", isOn: $model.settings.dockBadge)
                Toggle("Thanh bên mở rộng (tên và trạng thái tài khoản)", isOn: $model.settings.sidebarExpanded)
            }
            Section {
                Stepper(value: $model.settings.sleepAfterMinutes, in: 5...240, step: 5) {
                    Text("Cho ngủ sau \(model.settings.sleepAfterMinutes) phút không xem")
                }
                Picker("Số tài khoản thức cùng lúc", selection: $model.settings.awakeLimit) {
                    Text("Không giới hạn").tag(0)
                    ForEach([2, 3, 5, 8, 10], id: \.self) { Text("\($0)").tag($0) }
                }
                Toggle("Mở lại các tài khoản đang chạy khi khởi động", isOn: $model.settings.reopenAwakeAccounts)
            } header: {
                Text("Ngủ và tiết kiệm RAM")
            } footer: {
                Text("Áp dụng cho tài khoản “Ngủ khi không dùng”. Khi vượt giới hạn, tài khoản nền lâu không dùng nhất sẽ ngủ. Tài khoản đang xem, đang gọi, đang tải tệp, đang mở cửa sổ đăng nhập hoặc đặt “Luôn chạy” không bao giờ bị cho ngủ, nên đôi khi số tài khoản thức vượt giới hạn.")
                    .settingsFooter()
            }
            Section {
                Toggle("Kiểm tra tin mới khi đang ngủ", isOn: $model.settings.checkWhileAsleep)
                if model.settings.checkWhileAsleep {
                    Picker("Mỗi tài khoản kiểm tra", selection: $model.settings.checkIntervalMinutes) {
                        Text("15 phút một lần").tag(15)
                        Text("30 phút một lần").tag(30)
                        Text("1 giờ một lần").tag(60)
                        Text("2 giờ một lần").tag(120)
                    }
                }
            } footer: {
                Text("Thỉnh thoảng ChatDock mở trang của một tài khoản đang ngủ khoảng nửa phút để đọc số tin chưa đọc rồi cho ngủ lại. Tin mới được báo là “N tin nhắn mới”, không có nội dung. Mỗi lần một tài khoản, cách nhau vài phút. Không áp dụng cho Zalo và Zalo OA. Trong lúc kiểm tra, dịch vụ có thể hiện bạn đang trực tuyến.")
                    .settingsFooter()
            }
            Section("Liên kết và tải về") {
                Picker("Mở liên kết ra ngoài bằng", selection: $model.settings.browserBundleID) {
                    Text("Trình duyệt mặc định").tag(String?.none)
                    if !browsers.isEmpty { Divider() }
                    ForEach(browsers) { browser in
                        Label { Text(browser.name) } icon: { Image(nsImage: icon(browser)) }
                            .tag(String?.some(browser.id))
                    }
                    if let chosen = model.settings.browserBundleID, !browsers.contains(where: { $0.id == chosen }) {
                        Text("\(chosen) (không tìm thấy)").tag(String?.some(chosen))
                    }
                }
                LabeledContent("Thư mục lưu tệp") {
                    HStack(spacing: 8) {
                        Text(model.settings.downloadFolder == nil ? "Tải về (mặc định)" : model.settings.downloadsURL.lastPathComponent)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Chọn…") { model.chooseDownloadFolder() }
                    }
                }
                Toggle("Hỏi nơi lưu mỗi lần tải tệp", isOn: $model.settings.askDownloadLocation)
                Button("Mở thư mục lưu tệp") { model.openDownloadsFolder() }
            }
            Section {
                HStack {
                    Button("Xuất cài đặt…") { model.exportSettings() }
                    Button("Nhập cài đặt…") { model.importSettings() }
                    Spacer()
                    Button("Đặt lại mặc định…", role: .destructive) { model.resetSettings() }
                }
            } header: {
                Text("Sao lưu và đặt lại")
            } footer: {
                Text("Tệp xuất gồm tài khoản, nhóm làm việc và cài đặt; không có phiên đăng nhập, mật khẩu proxy hay nội dung tin nhắn. Tài khoản nhập vào cần đăng nhập lại. Đặt lại giữ nguyên tài khoản, phiên đăng nhập và khoá app.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .onAppear { browsers = BrowserChoice.installed() }
    }

    private func icon(_ browser: BrowserApp) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: browser.url.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}

private struct AccountsSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                if model.accounts.isEmpty {
                    Text("Chưa có tài khoản nào.").foregroundStyle(.secondary)
                }
                ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                    HStack(spacing: 10) {
                        AccountTile(account: account, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.name)
                            Text(detail(account)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { model.move(account.id, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0).help("Di chuyển lên")
                        Button { model.move(account.id, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == model.accounts.count - 1).help("Di chuyển xuống")
                        Button("Cài đặt…") { model.editingAccount = account }
                        Menu {
                            AccountActionItems(model: model, account: account)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                    .buttonStyle(.borderless)
                }
            } footer: {
                Button("Thêm dịch vụ…") { model.showingAddAccount = true }
            }

            Section {
                if model.workspaces.isEmpty {
                    Text("Chưa có nhóm. Nhóm giúp tách tài khoản công việc, bán hàng, cá nhân… thanh bên chỉ hiện tài khoản của nhóm đang chọn.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(model.workspaces.enumerated()), id: \.element.id) { index, workspace in
                    WorkspaceRow(workspace: workspace, index: index)
                }
            } header: {
                Text("Nhóm làm việc")
            } footer: {
                Button("Thêm nhóm") { model.addWorkspace(name: "") }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }

    private func detail(_ account: Account) -> String {
        var parts = [account.service.isCustom ? (account.defaultURL.host ?? "") : account.service.name]
        if let workspace = model.workspace(account.workspaceID) { parts.append(workspace.name) }
        if let proxy = account.proxy { parts.append("Proxy \(proxy.summary)") }
        parts.append(model.awake.contains(account.id) ? "Đang chạy" : "Đang ngủ")
        parts.append(account.sleepPolicy == .smart ? "Tự ngủ" : "Luôn chạy")
        if !account.notificationsEnabled { parts.append("Tắt thông báo") }
        return parts.joined(separator: " · ")
    }
}

private struct WorkspaceRow: View {
    @EnvironmentObject private var model: AppModel
    let workspace: Workspace
    let index: Int
    @State private var name = ""
    @State private var confirmDelete = false

    var body: some View {
        let members = model.accounts.filter { $0.workspaceID == workspace.id }
        HStack(spacing: 10) {
            Menu {
                ForEach(Workspace.symbols, id: \.self) { symbol in
                    Button { model.updateWorkspace(workspace.id) { $0.symbol = symbol } } label: { Image(systemName: symbol) }
                }
            } label: {
                Image(systemName: workspace.symbol)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Đổi biểu tượng")
            TextField("Tên nhóm", text: $name)
                .textFieldStyle(.plain)
                .onSubmit(commit)
                .onChange(of: name) { commit() }
            Spacer()
            Text(members.isEmpty ? "Trống" : "\(members.count) tài khoản").font(.caption).foregroundStyle(.secondary)
            if index < 9 {
                Text("⌃⌘\(index + 1)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Button { model.moveWorkspace(workspace.id, by: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0).help("Di chuyển lên")
            Button { model.moveWorkspace(workspace.id, by: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(index == model.workspaces.count - 1).help("Di chuyển xuống")
            Button { confirmDelete = true } label: { Image(systemName: "trash") }.help("Xoá nhóm")
        }
        .buttonStyle(.borderless)
        .onAppear { name = workspace.name }
        .confirmationDialog("Xoá nhóm “\(workspace.name)”?", isPresented: $confirmDelete) {
            Button("Xoá nhóm", role: .destructive) { model.removeWorkspace(workspace.id) }
        } message: {
            Text("Các tài khoản trong nhóm vẫn được giữ lại, chỉ không còn thuộc nhóm nào.")
        }
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != workspace.name else { return }
        model.updateWorkspace(workspace.id) { $0.name = trimmed }
    }
}

private struct StorageSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var usage: [UUID: StorageUsage] = [:]
    @State private var inboxBytes: Int64 = 0
    @State private var measuring = false
    @State private var measuredAt: Date?
    @State private var confirmSignOut: Account?
    @State private var confirmClearInbox = false

    private var total: StorageUsage {
        usage.values.reduce(into: StorageUsage()) { $0.data += $1.data; $0.cache += $1.cache }
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(StorageMeter.format(total.total + inboxBytes)).font(.system(size: 28, weight: .semibold))
                        Text("tổng cộng").foregroundStyle(.secondary)
                        Spacer()
                        if measuring { ProgressView().controlSize(.small) }
                        Button("Đo lại") { Task { await measure() } }.disabled(measuring)
                    }
                    UsageBar(data: total.data + inboxBytes, cache: total.cache)
                    HStack(spacing: 16) {
                        legend(.accentColor, "Dữ liệu", total.data + inboxBytes)
                        legend(.orange, "Cache", total.cache)
                        Spacer()
                        if let measuredAt {
                            Text("Đo \(measuredAt.relativeVietnamese)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                Text("Cache là bản sao tạm của trang và ảnh, xoá lúc nào cũng được. Dữ liệu gồm cookie, đăng nhập và tin nhắn lưu ngoại tuyến; xoá dữ liệu sẽ đăng xuất tài khoản.")
                    .settingsFooter()
            }

            Section("Theo tài khoản") {
                ForEach(model.accounts) { account in
                    let item = usage[account.id] ?? StorageUsage()
                    HStack(spacing: 10) {
                        AccountTile(account: account, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.name)
                            Text("Dữ liệu \(StorageMeter.format(item.data)) · Cache \(StorageMeter.format(item.cache))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(StorageMeter.format(item.total)).monospacedDigit()
                        Menu {
                            Button("Xoá cache") {
                                Task { await model.clearCache(account.id); await measure() }
                            }
                            Button("Hiện trong Finder") {
                                let folder = StorageMeter.folder(for: account.id)
                                if FileManager.default.fileExists(atPath: folder.path) {
                                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                                } else {
                                    NSWorkspace.shared.open(StorageMeter.storesFolder)
                                }
                            }
                            Divider()
                            Button("Đăng xuất và xoá dữ liệu…", role: .destructive) { confirmSignOut = account }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .buttonStyle(.borderless)
                    }
                }
                if model.accounts.count > 1 {
                    Button("Xoá cache của tất cả tài khoản") {
                        Task {
                            for account in model.accounts { await model.clearCache(account.id) }
                            await measure()
                        }
                    }
                }
            }

            Section {
                Picker("Tự xoá cache khi vượt quá", selection: $model.settings.cacheLimitMB) {
                    Text("Không tự xoá").tag(0)
                    Text("500 MB").tag(500)
                    Text("1 GB").tag(1000)
                    Text("2 GB").tag(2000)
                    Text("5 GB").tag(5000)
                }
                if model.settings.cacheLimitMB > 0 {
                    Button("Dọn ngay") { Task { await model.trimCacheIfNeeded(); await measure() } }
                }
            } header: {
                Text("Tự dọn cache")
            } footer: {
                Text("Kiểm tra một phút sau khi mở app rồi 6 giờ một lần. Vượt ngưỡng thì xoá cache của tài khoản ngủ lâu nhất trước, không đụng tới tài khoản đang xem. Đăng nhập không bị ảnh hưởng.")
                    .settingsFooter()
            }

            Section("Hộp thư thông báo") {
                LabeledContent("Dung lượng", value: StorageMeter.format(inboxBytes))
                Picker("Giữ lịch sử", selection: $model.settings.inboxKeepDays) {
                    Text("7 ngày").tag(7)
                    Text("30 ngày").tag(30)
                    Text("90 ngày").tag(90)
                    Text("1 năm").tag(365)
                }
                Button("Xoá toàn bộ lịch sử thông báo…", role: .destructive) { confirmClearInbox = true }
            }

            Section("Nơi lưu") {
                LabeledContent("Cài đặt và hộp thư") {
                    Button(model.paths.support.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                        NSWorkspace.shared.open(model.paths.support)
                    }
                    .buttonStyle(.link)
                }
                LabeledContent("Dữ liệu trang web") {
                    Button(StorageMeter.storesFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                        NSWorkspace.shared.open(StorageMeter.storesFolder)
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .task { await measure() }
        .confirmationDialog(
            "Đăng xuất “\(confirmSignOut?.name ?? "")”?",
            isPresented: Binding(get: { confirmSignOut != nil }, set: { if !$0 { confirmSignOut = nil } }),
            presenting: confirmSignOut
        ) { account in
            Button("Đăng xuất và xoá dữ liệu", role: .destructive) {
                model.signOut(account.id)
                Task { try? await Task.sleep(for: .seconds(1)); await measure() }
            }
        } message: { _ in
            Text("Cookie, đăng nhập và dữ liệu trang của riêng tài khoản này bị xoá. Tài khoản vẫn nằm trong ChatDock.")
        }
        .confirmationDialog("Xoá toàn bộ lịch sử thông báo?", isPresented: $confirmClearInbox) {
            Button("Xoá", role: .destructive) {
                model.clearInboxHistory()
                Task { await measure() }
            }
        }
    }

    private func measure() async {
        measuring = true
        let ids = model.accounts.map(\.id)
        let inboxFiles = ["", "-wal", "-shm"].map { URL(fileURLWithPath: model.paths.inbox.path + $0) }
        usage = await StorageMeter.measure(ids)
        inboxBytes = inboxFiles.map(StorageMeter.allocatedSize(of:)).reduce(0, +)
        measuredAt = Date()
        measuring = false
    }

    private func legend(_ color: Color, _ title: String, _ bytes: Int64) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
            Text(StorageMeter.format(bytes)).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.callout)
    }
}

private struct UsageBar: View {
    let data: Int64
    let cache: Int64

    var body: some View {
        GeometryReader { geometry in
            let total = max(Double(data + cache), 1)
            HStack(spacing: 2) {
                Capsule().fill(Color.accentColor).frame(width: max(4, geometry.size.width * Double(data) / total))
                if cache > 0 {
                    Capsule().fill(Color.orange).frame(width: max(4, geometry.size.width * Double(cache) / total - 2))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 10)
        .background(Capsule().fill(Color.secondary.opacity(0.15)))
    }
}

private struct NotificationSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var permission: UNAuthorizationStatus?

    var body: some View {
        Form {
            Section("Thông báo hệ thống") {
                LabeledContent("Quyền thông báo của macOS") {
                    switch permission {
                    case .authorized, .provisional, .ephemeral:
                        Label("Đã bật", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .denied:
                        Text("Đang tắt").foregroundStyle(.red)
                    default:
                        Text("Chưa hỏi").foregroundStyle(.secondary)
                    }
                }
                if permission == .notDetermined {
                    Button("Cho phép thông báo…") {
                        Task { permission = await model.notifier.requestAuthorization() }
                    }
                }
                if permission == .denied {
                    Text("ChatDock không được phép hiện thông báo. Bấm nút dưới, tìm ChatDock và bật “Cho phép thông báo”.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Toggle("Hiện thông báo tin nhắn mới", isOn: $model.settings.notificationsEnabled)
                Toggle("Phát âm thanh", isOn: $model.settings.playSound)
                    .disabled(!model.settings.notificationsEnabled)
                Toggle("Hiện người gửi và nội dung tin nhắn", isOn: $model.settings.notificationPreview)
                    .disabled(!model.settings.notificationsEnabled)
                Toggle("Nhấp nháy biểu tượng Dock khi có tin mới", isOn: $model.settings.bounceDock)
                    .disabled(!model.settings.notificationsEnabled)
                HStack {
                    Button("Gửi thông báo thử") {
                        model.notifier.postInfo(title: "Thông báo thử", body: "Nếu bạn thấy khung này, thông báo của ChatDock đã hoạt động.")
                    }
                    Button("Mở cài đặt Thông báo của macOS…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                }
            }
            Section {
                Toggle("Hiện ảnh người gửi", isOn: $model.settings.showSenderPictures)
                Toggle("Lưu nội dung tin nhắn vào hộp thư", isOn: $model.settings.inboxSaveText)
            } header: {
                Text("Hộp thư thông báo")
            } footer: {
                Text("Khi tắt lưu nội dung, hộp thư chỉ ghi ai đã nhắn và lúc nào. Ảnh người gửi của tài khoản dùng proxy chỉ lấy từ chính trang, không tải trực tiếp.")
                    .settingsFooter()
            }
            Section("Theo tài khoản") {
                ForEach(model.accounts) { account in
                    HStack(spacing: 10) {
                        AccountTile(account: account, size: 24)
                        Text(account.name)
                        Spacer()
                        Text(NotificationSounds.label(account.sound)).font(.caption).foregroundStyle(.secondary)
                        Toggle("Thông báo", isOn: Binding(
                            get: { account.notificationsEnabled },
                            set: { value in model.update(account.id) { $0.notificationsEnabled = value } }
                        ))
                        .toggleStyle(.checkbox)
                        Toggle("Số chưa đọc", isOn: Binding(
                            get: { account.showBadge },
                            set: { value in model.update(account.id) { $0.showBadge = value } }
                        ))
                        .toggleStyle(.checkbox)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .task { permission = await model.notifier.authorizationStatus() }
    }
}

private struct FocusSettings: View {
    @EnvironmentObject private var model: AppModel
    private let weekdays = [(2, "T2"), (3, "T3"), (4, "T4"), (5, "T5"), (6, "T6"), (7, "T7"), (1, "CN")]

    var body: some View {
        Form {
            Section {
                Toggle("Không làm phiền", isOn: $model.settings.doNotDisturb)
            } footer: {
                Text("Thông báo vẫn được lưu vào hộp thư, chỉ không hiện lên màn hình. Bật nhanh bằng ⇧⌘D hoặc nút mặt trăng ở thanh bên.")
                    .settingsFooter()
            }
            Section {
                Toggle("Tự tắt thông báo theo lịch", isOn: $model.settings.quietHoursEnabled)
                if model.settings.quietHoursEnabled {
                    DatePicker("Từ", selection: time(\.quietStart), displayedComponents: .hourAndMinute)
                    DatePicker("Đến", selection: time(\.quietEnd), displayedComponents: .hourAndMinute)
                    LabeledContent("Các ngày") {
                        HStack(spacing: 4) {
                            ForEach(weekdays, id: \.0) { day, label in
                                Toggle(label, isOn: Binding(
                                    get: { model.settings.quietDays.contains(day) },
                                    set: { on in
                                        if on { model.settings.quietDays.insert(day) } else { model.settings.quietDays.remove(day) }
                                    }
                                ))
                                .toggleStyle(.button)
                            }
                        }
                    }
                }
            } header: {
                Text("Giờ yên lặng")
            } footer: {
                if model.settings.quietHoursEnabled {
                    Text(model.quietNow ? "Đang trong giờ yên lặng." : "Ngoài giờ yên lặng.")
                        .settingsFooter()
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }

    private func time(_ key: WritableKeyPath<AppSettings, Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(
                bySettingHour: model.settings[keyPath: key] / 60, minute: model.settings[keyPath: key] % 60,
                second: 0, of: Date()
            ) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            model.settings[keyPath: key] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

private struct ShortcutsSettings: View {
    @EnvironmentObject private var model: AppModel

    private let groups: [(String, [(String, String)])] = [
        ("Tài khoản", [
            ("⌘1 … ⌘9", "Chuyển tới tài khoản 1–9 của nhóm đang xem"),
            ("⌥⌘↑ / ⌥⌘↓", "Tài khoản trước / tiếp theo"),
            ("⌘J", "Tài khoản có tin chưa đọc tiếp theo"),
            ("⌘N", "Thêm dịch vụ"),
            ("⌥⌘E", "Cài đặt tài khoản đang mở"),
        ]),
        ("Nhóm làm việc", [
            ("⌃⌘0", "Tất cả tài khoản"),
            ("⌃⌘1 … ⌃⌘9", "Chuyển tới nhóm 1–9"),
        ]),
        ("Cửa sổ", [
            ("⌘K", "Bảng lệnh"),
            ("⌃⌘S", "Thu gọn/mở rộng thanh bên"),
            ("⇧⌘I", "Hộp thư thông báo"),
            ("⇧⌘D", "Không làm phiền"),
            ("⌃⌘L", "Khoá ChatDock"),
            ("⌘,", "Cài đặt"),
            ("⌃⌘F", "Toàn màn hình"),
        ]),
        ("Trang", [
            ("⌘R", "Tải lại"),
            ("⇧⌘H", "Về trang chủ"),
            ("⌘[ / ⌘]", "Quay lại / Tiến tới"),
            ("⌘= / ⌘- / ⌘0", "Phóng to / Thu nhỏ / Cỡ thật"),
            ("⌘F", "Tìm trong trang"),
            ("⌘G / ⇧⌘G", "Kết quả tiếp theo / trước"),
            ("⌘;", "Kiểm tra chính tả"),
        ]),
    ]

    var body: some View {
        Form {
            Section {
                LabeledContent("Hiện/ẩn ChatDock từ mọi ứng dụng") {
                    HotKeyRecorder(combo: $model.settings.globalHotKey)
                }
            } header: {
                Text("Phím tắt toàn cục")
            } footer: {
                Group {
                    if model.hotKeyConflict, let combo = model.settings.globalHotKey {
                        Text("\(combo.display) đang được ứng dụng khác dùng. Hãy chọn tổ hợp khác.")
                            .foregroundStyle(.red)
                    } else {
                        Text("Bấm ô bên phải rồi nhấn tổ hợp phím có ⌘, ⌥ hoặc ⌃. Esc để huỷ.")
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(groups, id: \.0) { group in
                Section(group.0) {
                    ForEach(group.1, id: \.0) { keys, action in
                        LabeledContent(action) {
                            Text(keys).font(.body.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct PrivacySettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Hiện người gửi và nội dung trong thông báo", isOn: $model.settings.notificationPreview)
                Toggle("Làm mờ nội dung khi chuyển sang ứng dụng khác", isOn: $model.settings.blurWhenInactive)
            } footer: {
                Text("Hữu ích khi chia sẻ màn hình hoặc có người ngồi cạnh. Khi tắt nội dung, thông báo chỉ ghi “Tin nhắn mới”.")
                    .settingsFooter()
            }
            Section {
                Toggle("Chặn tracker trong trang", isOn: $model.settings.blockTrackers)
            } header: {
                Text("Theo dõi")
            } footer: {
                Text("Thử nghiệm: WebKit chặn trang gửi yêu cầu tới các máy chủ quảng cáo và đo lường có trong danh sách của ChatDock (Google Analytics, DoubleClick, Hotjar…). Một số trang có thể hiển thị sai; có thể tắt riêng trong cài đặt từng tài khoản. Không áp dụng cho Zalo, Zalo OA và YouTube. Có hiệu lực với yêu cầu mới, tải lại trang để áp dụng hoàn toàn.")
                    .settingsFooter()
            }
            Section("Tải về") {
                Toggle("Hỏi nơi lưu mỗi lần tải tệp", isOn: $model.settings.askDownloadLocation)
            }
            Section {
                LabeledContent("Camera và micro") {
                    Text("Chỉnh trong Cài đặt từng tài khoản").foregroundStyle(.secondary)
                }
                LabeledContent("Khung nhúng và quảng cáo") {
                    Text("Không thể tạo thông báo, tự tải tệp hay dùng camera").foregroundStyle(.secondary)
                }
            } header: {
                Text("Bảo vệ sẵn có")
            }
            Section {
                HStack {
                    Button("Xuất nhật ký chẩn đoán…") { model.exportDiagnostics() }
                    Button("Hiện trong Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.paths.diagnostics]) }
                }
            } header: {
                Text("Nhật ký chẩn đoán")
            } footer: {
                Text("Nhật ký chỉ ghi thời điểm và số liệu kỹ thuật (mở app, tải trang, ngủ, thức…), không bao giờ có nội dung tin nhắn hay tên người. ChatDock không tự gửi nhật ký đi đâu; khi cần hỗ trợ, bạn xuất tệp và tự gửi.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct LockSettings: View {
    @EnvironmentObject private var model: AppModel
    private let biometry = AppModel.biometryName

    var body: some View {
        Form {
            Section {
                Toggle("Khoá ChatDock", isOn: Binding(
                    get: { model.settings.lockEnabled }, set: { model.enableLock($0) }
                ))
                if model.settings.lockEnabled {
                    Picker("Tự khoá khi không dùng", selection: $model.settings.autoLockMinutes) {
                        Text("Không bao giờ").tag(0)
                        Text("1 phút").tag(1)
                        Text("5 phút").tag(5)
                        Text("15 phút").tag(15)
                        Text("30 phút").tag(30)
                        Text("1 giờ").tag(60)
                    }
                    Toggle("Khoá khi khoá màn hình hoặc máy ngủ", isOn: $model.settings.lockWithScreen)
                    Button("Khoá ngay (⌃⌘L)") { model.lock() }
                }
            } footer: {
                Text("Mở khoá bằng \(biometry.map { "\($0) hoặc " } ?? "")mật khẩu đăng nhập máy Mac. Khi khoá, nội dung bị ẩn và thông báo chỉ ghi “Tin nhắn mới”; tài khoản vẫn nhận tin bình thường.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct LicenseSettings: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 34)).foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Miễn phí").font(.title2.weight(.semibold))
                        Text("Mọi tính năng đều mở, không giới hạn số tài khoản, không cần khoá bản quyền.")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }
            Section("Ghi công") {
                Text("Cách đếm tin chưa đọc tham khảo ferdium-recipes (giấy phép MIT).")
                Text("Logo dịch vụ là nhãn hiệu của các công ty sở hữu, chỉ dùng để nhận diện dịch vụ.")
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct AboutSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ChatDock").font(.title2.weight(.semibold))
                        Text("Phiên bản \(Bundle.main.shortVersion)").foregroundStyle(.secondary)
                        Text("Gom các ứng dụng nhắn tin vào một cửa sổ, mỗi tài khoản một kho đăng nhập riêng.")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }
            Section {
                LabeledContent("Tài khoản", value: "\(model.accounts.count)")
                LabeledContent("Đang chạy", value: "\(model.awake.count)")
                LabeledContent("macOS", value: ProcessInfo.processInfo.operatingSystemVersionString)
                HStack {
                    Button("Mở thư mục dữ liệu") { NSWorkspace.shared.open(model.paths.support) }
                    Button("Xuất nhật ký chẩn đoán…") { model.exportDiagnostics() }
                }
            }
            Section("Lịch sử phiên bản") {
                ForEach(VersionHistory.all) { note in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Phiên bản \(note.version)").font(.headline)
                            if note.version == Bundle.main.shortVersion {
                                Text("đang dùng").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(note.date).font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(note.changes, id: \.self) { change in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("•").foregroundStyle(.secondary)
                                Text(change).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}
