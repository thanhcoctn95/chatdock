import ChatDockShared
import SwiftUI
import UserNotifications

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, accounts, storage, performance, notifications, focus, shortcuts, privacy, lock, ai, license, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "Chung"
        case .accounts: "Tài khoản & dịch vụ"
        case .storage: "Lưu trữ"
        case .performance: "Hiệu năng"
        case .notifications: "Thông báo"
        case .focus: "Tập trung"
        case .shortcuts: "Phím tắt"
        case .privacy: "Quyền riêng tư"
        case .lock: "Khoá app"
        case .ai: "Trình AI (MCP)"
        case .license: "Giấy phép"
        case .about: "Giới thiệu"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .accounts: "person.2"
        case .storage: "internaldrive"
        case .performance: "gauge.with.dots.needle.33percent"
        case .notifications: "bell.badge"
        case .focus: "moon"
        case .shortcuts: "keyboard"
        case .privacy: "hand.raised"
        case .lock: "lock"
        case .ai: "sparkles"
        case .license: "checkmark.seal"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        // A fixed sidebar instead of NavigationSplitView: its NSSplitView restored a narrow column
        // after resizing and the sidebar rows collapsed to bare icons.
        HStack(spacing: 0) {
            SettingsSidebar(selection: $model.settingsSection)
                .frame(width: 210)
            Divider()
                .ignoresSafeArea()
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
                        case .performance: PerformanceSettings()
                        case .notifications: NotificationSettings()
                        case .focus: FocusSettings()
                        case .shortcuts: ShortcutsSettings()
                        case .privacy: PrivacySettings()
                        case .lock: LockSettings()
                        case .ai: ControlSettings()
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

private struct SettingsSidebar: View {
    @Binding var selection: SettingsSection

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsSection.allCases) { section in
                    SettingsSidebarRow(section: section, selected: section == selection) {
                        selection = section
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6).ignoresSafeArea())
        .background(.ultraThinMaterial)
    }
}

private struct SettingsSidebarRow: View {
    let section: SettingsSection
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: section.symbol)
                    .frame(width: 18)
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                Text(section.title)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.06 : 0)))
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension View {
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
            Section {
                Picker("Giao diện ChatDock", selection: $model.settings.appAppearance) {
                    ForEach(PageAppearance.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Biểu tượng trên thanh menu", isOn: $model.settings.menuBarIcon)
                Toggle("Số tin chưa đọc trên thanh menu", isOn: $model.settings.menuBarCount)
                    .disabled(!model.settings.menuBarIcon)
                Toggle("Hiện tổng số tin chưa đọc trên Dock", isOn: $model.settings.dockBadge)
                Toggle("Thanh bên mở rộng (tên và trạng thái tài khoản)", isOn: $model.settings.sidebarExpanded)
                Group {
                    let layout = SidebarLayout(
                        width: model.settings.sidebarWidth, icon: model.settings.sidebarIconSize, names: model.settings.sidebarNames
                    )
                    Picker("Số biểu tượng mỗi hàng", selection: Binding(
                        get: { layout.columns },
                        set: { model.setSidebarGrid(columns: $0) }
                    )) {
                        ForEach(1...SidebarLayout.maxColumns, id: \.self) { Text("\($0) cột").tag($0) }
                    }
                    LabeledContent("Cỡ biểu tượng") {
                        HStack(spacing: 10) {
                            // No step: a stepped Slider draws a tick for every value.
                            Slider(
                                value: Binding(get: { model.settings.sidebarIconSize }, set: { model.setSidebarGrid(icon: $0.rounded()) }),
                                in: Double(SidebarLayout.iconSizes.lowerBound)...Double(SidebarLayout.iconSizes.upperBound)
                            )
                            .frame(width: 170)
                            Text("\(Int(layout.tile)) pt").foregroundStyle(.secondary).monospacedDigit()
                                .frame(width: 50, alignment: .leading)
                        }
                    }
                    Toggle("Hiện tên dưới biểu tượng", isOn: Binding(
                        get: { model.settings.sidebarNames },
                        set: { model.setSidebarGrid(names: $0) }
                    ))
                    LabeledContent("Độ rộng thanh bên thu gọn") {
                        HStack(spacing: 10) {
                            Slider(
                                value: Binding(get: { model.settings.sidebarWidth }, set: { model.settings.sidebarWidth = $0.rounded() }),
                                in: Double(SidebarLayout.narrowWidths.lowerBound)...Double(SidebarLayout.narrowWidths.upperBound)
                            )
                            .frame(width: 170)
                            Text(layout.summary)
                                .foregroundStyle(.secondary)
                                .frame(width: 180, alignment: .leading)
                        }
                    }
                }
                .disabled(model.settings.sidebarExpanded)
            } header: {
                Text("Hiển thị")
            } footer: {
                Text("Nút lưới ở cuối thanh bên cũng mở các tuỳ chọn này. Kéo mép phải thanh bên để đổi độ rộng (nhấp đúp mép để về mặc định), hoặc nhấn chuột phải vào chỗ trống trên thanh bên.")
                    .settingsFooter()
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
                Text("Áp dụng cho tài khoản “Ngủ khi không dùng”. Tài khoản “Ngủ sâu” không mở lúc khởi động, chỉ tải khi bạn bấm vào và ngủ lại khoảng một phút sau khi chuyển sang tài khoản khác. Khi vượt giới hạn, tài khoản nền lâu không dùng nhất sẽ ngủ. Tài khoản đang xem, đang gọi, đang tải tệp, đang mở cửa sổ đăng nhập hoặc đặt “Luôn chạy” không bao giờ bị cho ngủ, nên đôi khi số tài khoản thức vượt giới hạn.")
                    .settingsFooter()
            }
            Section {
                Toggle("Tự tải lại trang khi mất kết nối", isOn: $model.settings.autoReconnect)
            } header: {
                Text("Kết nối")
            } footer: {
                Text("Khi mạng có lại, trang tải lỗi được tải lại ngay; mất mạng từ một phút trở lên thì các trang chạy nền cũng được tải lại. Trang mất kết nối thời gian thực (WebSocket) hơn hai phút được tải lại, mỗi tài khoản tối đa 10 phút một lần. Proxy của tài khoản được kiểm tra mỗi phút; proxy chết hiện dấu chấm than cam, có lại thì trang tự tải lại. Trang đang xem, đang gọi hoặc đang tải tệp không bị tải lại giữa chừng.")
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
        switch account.sleepPolicy {
        case .alwaysAwake: parts.append("Luôn chạy")
        case .smart: parts.append("Tự ngủ")
        case .deep: parts.append("Ngủ sâu")
        }
        if model.proxyDown.contains(account.id) { parts.append("Proxy không kết nối được") }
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

    var body: some View {
        Form {
            Section {
                Toggle("Không làm phiền", isOn: Binding(
                    get: { model.settings.doNotDisturb },
                    set: { model.setDoNotDisturb($0 ? .untilOff : nil) }
                ))
                LabeledContent("Bật trong một khoảng") {
                    HStack {
                        ForEach(DoNotDisturbPreset.allCases.filter { $0 != .untilOff }) { preset in
                            Button(preset.label) { model.setDoNotDisturb(preset) }
                        }
                    }
                }
            } footer: {
                Text((model.doNotDisturbStatus.map { "Đang bật: \($0.prefix(1).lowercased() + $0.dropFirst()). " } ?? "")
                    + "Thông báo vẫn được lưu vào hộp thư, chỉ không hiện lên màn hình. Bật nhanh bằng \(model.shortcutLabel(.doNotDisturb).isEmpty ? "" : model.shortcutLabel(.doNotDisturb) + " hoặc ")nút mặt trăng ở thanh bên (nhấn chuột phải để chọn thời gian).")
                    .settingsFooter()
            }
            Section {
                Toggle("Tự tắt thông báo theo lịch", isOn: $model.settings.quietHoursEnabled)
                if model.settings.quietHoursEnabled {
                    DatePicker("Từ", selection: minutesAsDate($model.settings.quietStart), displayedComponents: .hourAndMinute)
                    DatePicker("Đến", selection: minutesAsDate($model.settings.quietEnd), displayedComponents: .hourAndMinute)
                    LabeledContent("Các ngày") { WeekdayPicker(days: $model.settings.quietDays) }
                }
            } header: {
                Text("Giờ yên lặng")
            } footer: {
                if model.settings.quietHoursEnabled {
                    Text(model.quietNow ? "Đang trong giờ yên lặng." : "Ngoài giờ yên lặng.")
                        .settingsFooter()
                }
            }
            ForEach(model.settings.focusSchedules) { schedule in
                Section {
                    FocusScheduleEditor(id: schedule.id)
                } header: {
                    Text(schedule.name.isEmpty ? "Lịch tập trung" : "Lịch tập trung: \(schedule.name)")
                }
            }
            Section {
                Button("Thêm lịch tập trung") {
                    var schedule = FocusSchedule()
                    if !model.settings.focusSchedules.isEmpty { schedule.name = "Lịch \(model.settings.focusSchedules.count + 1)" }
                    model.settings.focusSchedules.append(schedule)
                }
            } header: {
                if model.settings.focusSchedules.isEmpty { Text("Lịch tập trung") }
            } footer: {
                Text("Trong giờ của lịch, các tài khoản được chọn biến khỏi thanh bên, bảng lệnh, số trên Dock và thanh menu. Trang vẫn chạy; thông báo của chúng không hiện mà được lưu trong hộp thư, rồi gom thành một thông báo cho mỗi tài khoản khi hết giờ. Lịch qua nửa đêm thuộc về ngày bắt đầu.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct WeekdayPicker: View {
    @Binding var days: Set<Int>
    private let weekdays = [(2, "T2"), (3, "T3"), (4, "T4"), (5, "T5"), (6, "T6"), (7, "T7"), (1, "CN")]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(weekdays, id: \.0) { day, label in
                Toggle(label, isOn: Binding(
                    get: { days.contains(day) },
                    set: { on in if on { days.insert(day) } else { days.remove(day) } }
                ))
                .toggleStyle(.button)
            }
        }
    }
}

/// Rows of one focus schedule; edits go straight into Settings.
private struct FocusScheduleEditor: View {
    @EnvironmentObject private var model: AppModel
    let id: UUID
    @State private var confirmDelete = false

    var body: some View {
        let schedule = model.settings.focusSchedules.first { $0.id == id } ?? FocusSchedule()
        TextField("Tên lịch", text: binding(\.name), prompt: Text("Giờ làm việc"))
        Toggle("Bật lịch này", isOn: binding(\.enabled))
        DatePicker("Từ", selection: minutesAsDate(binding(\.start)), displayedComponents: .hourAndMinute)
        DatePicker("Đến", selection: minutesAsDate(binding(\.end)), displayedComponents: .hourAndMinute)
        LabeledContent("Các ngày") { WeekdayPicker(days: binding(\.days)) }
        LabeledContent("Ẩn các tài khoản") {
            Menu {
                ForEach(model.accounts) { account in
                    Toggle(account.name, isOn: Binding(
                        get: { schedule.hiddenAccounts.contains(account.id) },
                        set: { on in
                            var hidden = schedule.hiddenAccounts
                            if on { hidden.insert(account.id) } else { hidden.remove(account.id) }
                            binding(\.hiddenAccounts).wrappedValue = hidden
                        }
                    ))
                }
            } label: {
                Text(summary(schedule))
            }
            .fixedSize()
        }
        HStack {
            Text(status(schedule)).foregroundStyle(.secondary)
            Spacer()
            Button("Xoá lịch…", role: .destructive) { confirmDelete = true }
        }
        .confirmationDialog("Xoá lịch “\(schedule.name)”?", isPresented: $confirmDelete) {
            Button("Xoá lịch", role: .destructive) { model.settings.focusSchedules.removeAll { $0.id == id } }
        }
    }

    private func binding<Value>(_ key: WritableKeyPath<FocusSchedule, Value>) -> Binding<Value> {
        Binding {
            (model.settings.focusSchedules.first { $0.id == id } ?? FocusSchedule())[keyPath: key]
        } set: { value in
            guard let index = model.settings.focusSchedules.firstIndex(where: { $0.id == id }) else { return }
            model.settings.focusSchedules[index][keyPath: key] = value
        }
    }

    private func summary(_ schedule: FocusSchedule) -> String {
        let names = model.accounts.filter { schedule.hiddenAccounts.contains($0.id) }.map(\.name)
        switch names.count {
        case 0: return "Chọn tài khoản…"
        case 1...2: return names.joined(separator: ", ")
        default: return "\(names.count) tài khoản"
        }
    }

    private func status(_ schedule: FocusSchedule) -> String {
        if !schedule.enabled { return "Đang tắt" }
        if !schedule.hiddenAccounts.contains(where: { id in model.accounts.contains { $0.id == id } }) {
            return "Chưa chọn tài khoản nào"
        }
        return schedule.isActive(at: Date()) ? "Đang áp dụng" : "Ngoài giờ của lịch"
    }
}

/// Minutes after midnight as a time of day for a DatePicker.
private func minutesAsDate(_ minutes: Binding<Int>) -> Binding<Date> {
    Binding {
        Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date()
    } set: { date in
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

private struct ShortcutsSettings: View {
    @EnvironmentObject private var model: AppModel
    /// The last shortcut that could not be used, shown under its group.
    @State private var problem: (group: String, text: String)?

    private let fixed: [(String, String)] = [
        ("⌘1 … ⌘9", "Chuyển tới tài khoản 1–9 của nhóm đang xem"),
        ("⌃⌘0", "Tất cả tài khoản"),
        ("⌃⌘1 … ⌃⌘9", "Chuyển tới nhóm 1–9"),
        ("⌃⌘F", "Toàn màn hình"),
        ("⌘= / ⌘- / ⌘0", "Phóng to / Thu nhỏ / Cỡ thật"),
        ("⌘G / ⇧⌘G", "Kết quả tìm tiếp theo / trước"),
        ("⌘;", "Kiểm tra chính tả"),
    ]

    var body: some View {
        Form {
            Section {
                LabeledContent("Hiện/ẩn ChatDock từ mọi ứng dụng") {
                    HotKeyRecorder(combo: globalBinding)
                }
            } header: {
                Text("Phím tắt toàn cục")
            } footer: {
                Group {
                    if let problem, problem.group == "global" {
                        Text(problem.text).foregroundStyle(.red)
                    } else if model.hotKeyConflict, let combo = model.settings.globalHotKey {
                        Text("\(combo.display) đang được ứng dụng khác dùng. Hãy chọn tổ hợp khác.")
                            .foregroundStyle(.red)
                    } else {
                        Text("Bấm ô bên phải rồi nhấn tổ hợp phím có ⌘, ⌥ hoặc ⌃. Esc để huỷ, Delete để xoá.")
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(ShortcutAction.groups, id: \.self) { group in
                Section {
                    ForEach(ShortcutAction.allCases.filter { $0.group == group }) { action in
                        LabeledContent(action.title) {
                            HStack(spacing: 4) {
                                HotKeyRecorder(combo: binding(action))
                                Button {
                                    reset(action)
                                } label: {
                                    Image(systemName: "arrow.counterclockwise")
                                }
                                .buttonStyle(.borderless)
                                .help("Về mặc định (\(action.defaultCombo.display))")
                                .opacity(model.settings.shortcut(action) == action.defaultCombo ? 0 : 1)
                                .disabled(model.settings.shortcut(action) == action.defaultCombo)
                            }
                        }
                    }
                } header: {
                    Text(group)
                } footer: {
                    if let problem, problem.group == group {
                        Text(problem.text).foregroundStyle(.red).settingsFooter()
                    }
                }
            }
            Section {
                ForEach(fixed, id: \.0) { keys, action in
                    LabeledContent(action) {
                        Text(keys).font(.body.monospaced()).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Cố định")
            } footer: {
                HStack {
                    Text("Các phím tắt này và phím tắt chuẩn của macOS (⌘Q, ⌘W, ⌘C…) không đổi được.")
                        .settingsFooter()
                    Button("Khôi phục tất cả mặc định") {
                        problem = nil
                        var settings = model.settings
                        settings.customShortcuts = [:]
                        settings.disabledShortcuts = []
                        model.settings = settings
                    }
                    .disabled(model.settings.customShortcuts.isEmpty && model.settings.disabledShortcuts.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }

    private func binding(_ action: ShortcutAction) -> Binding<HotKeyCombo?> {
        Binding {
            model.settings.shortcut(action)
        } set: { combo in
            var settings = model.settings
            guard let combo else {
                problem = nil
                settings.customShortcuts[action.rawValue] = nil
                settings.disabledShortcuts.insert(action.rawValue)
                model.settings = settings
                return
            }
            if let owner = ShortcutAction.conflict(combo, for: action, in: settings) {
                problem = (action.group, "\(combo.display) đang dùng cho “\(owner)”. Hãy chọn tổ hợp khác.")
                NSSound.beep()
                return
            }
            problem = nil
            settings.disabledShortcuts.remove(action.rawValue)
            settings.customShortcuts[action.rawValue] = combo.sameKeys(as: action.defaultCombo) ? nil : combo
            model.settings = settings
        }
    }

    private var globalBinding: Binding<HotKeyCombo?> {
        Binding {
            model.settings.globalHotKey
        } set: { combo in
            if let combo {
                let owner = ShortcutAction.reserved.first { $0.0.sameKeys(as: combo) }?.1
                    ?? ShortcutAction.allCases.first { model.settings.shortcut($0)?.sameKeys(as: combo) == true }?.title
                if let owner {
                    problem = ("global", "\(combo.display) đang dùng cho “\(owner)” trong ChatDock. Hãy chọn tổ hợp khác.")
                    NSSound.beep()
                    return
                }
            }
            problem = nil
            model.settings.globalHotKey = combo
        }
    }

    private func reset(_ action: ShortcutAction) {
        var settings = model.settings
        settings.customShortcuts[action.rawValue] = nil
        settings.disabledShortcuts.remove(action.rawValue)
        if let owner = ShortcutAction.conflict(action.defaultCombo, for: action, in: settings) {
            problem = (action.group, "Không về mặc định được: \(action.defaultCombo.display) đang dùng cho “\(owner)”.")
            NSSound.beep()
            return
        }
        problem = nil
        model.settings = settings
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
                    Button(model.withShortcut("Khoá ngay", .lock)) { model.lock() }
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

private struct ControlSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var client: MCPClient = .claudeDesktop
    @State private var copied: String?
    @State private var checking = false
    @State private var check: (ok: Bool, text: String)?

    private var command: String { model.controlHelperURL.path }
    private var enabled: Bool { model.settings.allowControl }

    var body: some View {
        Form {
            Section {
                Toggle("Cho phép trình AI điều khiển ChatDock", isOn: $model.settings.allowControl)
                if enabled {
                    LabeledContent("Trạng thái") {
                        Label(model.controlActive ? "Đang chờ trình AI kết nối" : "Không khởi động được",
                              systemImage: model.controlActive ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(model.controlActive ? .green : .orange)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Button(checking ? "Đang kiểm tra…" : "Kiểm tra kết nối") { runCheck() }
                            .disabled(checking)
                        if let check {
                            Label(check.text, systemImage: check.ok ? "checkmark.circle" : "xmark.octagon")
                                .foregroundStyle(check.ok ? .green : .red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } footer: {
                Text("ChatDock có sẵn máy chủ MCP (Model Context Protocol) chuẩn, dùng được với mọi trình AI hỗ trợ MCP: Claude, ChatGPT, Cursor, VS Code, Codex, Droid… Chỉ ứng dụng chạy dưới tài khoản macOS của bạn mới kết nối được. Tắt công tắc là ngắt ngay mọi trình AI.")
                    .settingsFooter()
            }

            Section {
                Toggle("Đọc tin nhắn và thông báo", isOn: $model.settings.controlReadMessages)
                Toggle("Gửi tin nhắn (luôn hỏi bạn trước khi gửi)", isOn: $model.settings.controlSendMessages)
                Toggle("Điều khiển app: mở, đánh thức, cho ngủ, tải lại tài khoản, Không làm phiền", isOn: $model.settings.controlManageApp)
            } header: {
                Text("Trình AI được làm gì")
            } footer: {
                Text("Xem trạng thái và danh sách tài khoản luôn được phép. Mỗi tin trình AI muốn gửi đều hiện hộp xác nhận ghi rõ người nhận và nội dung; tin chỉ đi khi bạn bấm “Gửi”, không bấm trong 2 phút thì tự huỷ.")
                    .settingsFooter()
            }
            .disabled(!enabled)

            Section {
                ForEach(model.accounts) { account in
                    Toggle(isOn: accessBinding(account.id)) {
                        HStack(spacing: 8) {
                            AccountTile(account: account, size: 20)
                            Text(account.name)
                            Text(account.service.name).foregroundStyle(.secondary)
                            if !account.service.supportsMessaging {
                                Text("chỉ thông báo").font(.caption).foregroundStyle(.secondary)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
                            }
                        }
                    }
                }
            } header: {
                Text("Tài khoản trình AI được dùng")
            } footer: {
                Text("Tài khoản bị tắt sẽ ẩn hẳn với trình AI: không có trong danh sách, không đọc được tin hay thông báo. Đọc và gửi tin hỗ trợ Zalo, Telegram, Messenger, WhatsApp; các dịch vụ khác chỉ tìm được trong hộp thư thông báo.")
                    .settingsFooter()
            }
            .disabled(!enabled)

            ChannelSection(copied: copied, copy: copy)

            Section {
                Picker("Trình AI", selection: $client) {
                    ForEach(MCPClient.allCases) { Text($0.title).tag($0) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(client.steps).fixedSize(horizontal: false, vertical: true)
                    CodeBlock(text: client.snippet(command))
                    HStack {
                        Button("Chép") { copy(client.snippet(command), as: client.rawValue) }
                        if let folder = client.configFolder {
                            Button("Mở thư mục cấu hình") { openFolder(folder) }
                        }
                        if copied == client.rawValue {
                            Text("Đã chép").foregroundStyle(.secondary)
                        }
                    }
                    if let note = client.note {
                        Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
                LabeledContent("Lệnh chạy") {
                    HStack {
                        Text(command)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Chép") { copy(command, as: "command") }
                    }
                }
            } header: {
                Text("Kết nối trình AI")
            } footer: {
                Text("Không cần tham số hay biến môi trường. Nếu ChatDock chưa mở mà công tắc đang bật, trình AI gọi tới thì ChatDock tự mở dưới nền.")
                    .settingsFooter()
            }

            Section {
                ForEach(MCPToolDoc.all) { tool in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(tool.names).font(.system(.callout, design: .monospaced)).bold()
                            Text(tool.permission).font(.caption).foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        }
                        Text(tool.summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Công cụ trình AI dùng được")
            } footer: {
                Text("Hội thoại đặc biệt: “saved” là Tin nhắn đã lưu của Telegram, “cloud” là Cloud của tôi trên Zalo. Trình AI chỉ thấy hội thoại đang có trong danh sách gần đây và các tin trang đã tải; mở một hội thoại để đọc sẽ đánh dấu đã đọc bên dịch vụ, như khi bạn mở bằng tay.")
                    .settingsFooter()
            }

            Section("Thử nói với trình AI") {
                ForEach(MCPToolDoc.examples, id: \.self) { example in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "text.bubble").foregroundStyle(.secondary)
                        Text(example).textSelection(.enabled)
                    }
                }
            }

            Section {
                if model.controlActivity.isEmpty {
                    Text("Chưa có yêu cầu nào từ lúc mở ChatDock.").foregroundStyle(.secondary)
                } else {
                    ForEach(model.controlActivity.prefix(12)) { activity in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: activity.ok ? "checkmark.circle" : "xmark.circle")
                                .foregroundStyle(activity.ok ? .green : .red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text([activity.action, activity.account, activity.detail].compactMap { $0 }.joined(separator: " · "))
                                Text(activity.outcome).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Text(activity.time, format: .dateTime.hour().minute().second())
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Hoạt động gần đây")
                    Spacer()
                    if !model.controlActivity.isEmpty {
                        Button("Xoá") { model.clearControlActivity() }.buttonStyle(.link).font(.callout)
                    }
                }
            } footer: {
                Text("Chỉ giữ trong bộ nhớ đến khi thoát ChatDock, không lưu nội dung tin nhắn.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }

    private func accessBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { !model.settings.controlHiddenAccounts.contains(id) },
            set: { allowed in
                if allowed { model.settings.controlHiddenAccounts.remove(id) } else { model.settings.controlHiddenAccounts.insert(id) }
            }
        )
    }

    private func copy(_ text: String, as kind: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = kind
    }

    private func openFolder(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    private func runCheck() {
        checking = true
        check = nil
        let helper = model.controlHelperURL
        let support = model.paths.support.path
        Task.detached {
            let result: (Bool, String)
            let process = Process()
            process.executableURL = helper
            process.arguments = ["--check"]
            var environment = ProcessInfo.processInfo.environment
            environment[ControlChannel.supportDirectoryVariable] = support
            process.environment = environment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                result = (process.terminationStatus == 0, text.isEmpty ? "Không rõ kết quả." : text)
            } catch {
                result = (false, "Không chạy được chatdock-mcp: \(error.localizedDescription)")
            }
            await MainActor.run {
                check = result
                checking = false
            }
        }
    }
}

/// Which conversations' new messages chatdock-mcp hands to AI assistants (get_new_messages, the
/// chatdock://messages/new resource, and Claude Code channels).
private struct ChannelSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var suggestions: [(accountID: UUID, title: String)] = []
    @State private var typing = false
    @State private var typedAccount: UUID?
    @State private var typedName = ""
    let copied: String?
    let copy: (String, String) -> Void

    static let launchCommand = "claude --dangerously-load-development-channels server:chatdock"

    private var settings: AppSettings { model.settings }
    private var usable: Bool { settings.allowControl && settings.controlReadMessages }
    private var visibleAccounts: [Account] { RemoteControl.visible(model.accounts, hidden: settings.controlHiddenAccounts) }

    var body: some View {
        Section {
            Toggle("Cho trình AI nhận tin mới của các hội thoại dưới đây", isOn: $model.settings.channelEnabled)
            if settings.allowControl && !settings.controlReadMessages {
                Label("Cần bật quyền “Đọc tin nhắn và thông báo” ở trên.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Picker("Gom các tin đến gần nhau trong", selection: $model.settings.channelBatchSeconds) {
                Text("15 giây").tag(15)
                Text("30 giây").tag(30)
                Text("1 phút").tag(60)
                Text("2 phút").tag(120)
            }
            if settings.channelRules.isEmpty {
                Text("Chưa chọn hội thoại nào, nên trình AI chưa nhận được tin mới nào.").foregroundStyle(.secondary)
            }
            ForEach(settings.channelRules) { rule in
                row(rule)
            }
            HStack {
                Menu("Thêm hội thoại") { addMenu }
                    .fixedSize()
                Spacer()
            }
            if typing { typedRow }
            VStack(alignment: .leading, spacing: 8) {
                Text("Riêng Claude Code: mở bằng lệnh dưới đây để tin mới tự hiện trong phiên đang mở (thêm máy chủ chatdock vào Claude Code trước, xem mục Kết nối trình AI):")
                    .fixedSize(horizontal: false, vertical: true)
                CodeBlock(text: Self.launchCommand)
                HStack {
                    Button("Chép") { copy(Self.launchCommand, "channel") }
                    if copied == "channel" { Text("Đã chép").foregroundStyle(.secondary) }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Tin mới cho trình AI")
        } footer: {
            Text("Mọi trình AI đã kết nối lấy được tin mới của các hội thoại này bằng công cụ get_new_messages, hoặc đăng ký tài nguyên chatdock://messages/new để được báo khi có tin (gom theo thời gian ở trên). Claude Code mở bằng lệnh trên còn nhận tin ngay trong phiên (tính năng Channels, bản thử nghiệm). Tin lấy từ hộp thư thông báo của ChatDock nên không bị đánh dấu đã đọc. Hội thoại được nhận theo đúng tên hiện trên thông báo. Mọi người trong hội thoại đã chọn đều đưa được chữ tới trình AI, nên chỉ chọn hội thoại bạn tin; tin gửi đi vẫn cần bạn bấm Gửi. Lúc ChatDock khoá, tin được giữ lại đến khi mở khoá.")
                .settingsFooter()
        }
        .disabled(!usable)
        .onAppear(perform: reload)
        .onChange(of: model.inboxRevision) { reload() }
    }

    private func row(_ rule: ChannelRule) -> some View {
        let account = model.account(rule.accountID)
        let hidden = settings.controlHiddenAccounts.contains(rule.accountID)
        return HStack(spacing: 8) {
            if let account { AccountTile(account: account, size: 20) }
            Text(rule.conversation)
            Text(account?.name ?? "Tài khoản đã xoá").foregroundStyle(.secondary)
            if hidden {
                Text("tài khoản đang ẩn với trình AI").font(.caption).foregroundStyle(.orange)
            }
            Spacer()
            Button {
                model.settings.channelRules.removeAll { $0.id == rule.id }
            } label: {
                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Bỏ hội thoại này")
        }
    }

    @ViewBuilder
    private var addMenu: some View {
        let candidates = suggestions.filter { item in
            visibleAccounts.contains { $0.id == item.accountID }
                && !settings.channelRules.contains { $0.matches(accountID: item.accountID, title: item.title) }
        }
        ForEach(visibleAccounts.filter { account in candidates.contains { $0.accountID == account.id } }) { account in
            Section(account.name) {
                ForEach(candidates.filter { $0.accountID == account.id }.prefix(10), id: \.title) { item in
                    Button(item.title) { add(account.id, item.title) }
                }
            }
        }
        if candidates.isEmpty {
            Text("Chưa có thông báo nào để chọn")
        }
        Divider()
        Button("Nhập tên hội thoại…") {
            typedAccount = typedAccount ?? visibleAccounts.first?.id
            typing = true
        }
    }

    private var typedRow: some View {
        HStack {
            Picker("", selection: $typedAccount) {
                ForEach(visibleAccounts) { Text($0.name).tag(Optional($0.id)) }
            }
            .labelsHidden()
            .fixedSize()
            TextField("Tên nhóm hoặc người, đúng như trên thông báo", text: $typedName)
                .onSubmit(addTyped)
            Button("Thêm", action: addTyped)
                .disabled(typedAccount == nil || ChannelRule.key(typedName).isEmpty)
            Button("Huỷ") {
                typing = false
                typedName = ""
            }
        }
    }

    private func addTyped() {
        guard let account = typedAccount, !ChannelRule.key(typedName).isEmpty else { return }
        add(account, typedName.trimmingCharacters(in: .whitespacesAndNewlines))
        typedName = ""
        typing = false
    }

    private func add(_ account: UUID, _ conversation: String) {
        guard !settings.channelRules.contains(where: { $0.matches(accountID: account, title: conversation) }) else { return }
        model.settings.channelRules.append(ChannelRule(accountID: account, conversation: conversation))
    }

    private func reload() {
        suggestions = model.inbox.recentTitles(limit: 200, since: Date().addingTimeInterval(-14 * 86_400))
    }
}

private struct CodeBlock: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.2)))
    }
}

/// How to add chatdock-mcp to the common MCP clients.
private enum MCPClient: String, CaseIterable, Identifiable {
    case claudeDesktop, claudeCode, chatgpt, cursor, vscode, codex, droid, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claudeDesktop: "Claude (ứng dụng)"
        case .claudeCode: "Claude Code"
        case .chatgpt: "ChatGPT (ứng dụng)"
        case .cursor: "Cursor"
        case .vscode: "VS Code (Copilot)"
        case .codex: "Codex"
        case .droid: "Droid (Factory)"
        case .other: "Trình AI khác"
        }
    }

    var steps: String {
        switch self {
        case .claudeDesktop: "Trong Claude: Settings › Developer › Edit Config, mở tệp claude_desktop_config.json và dán phần dưới (nếu tệp đã có mcpServers thì chỉ thêm mục \"chatdock\"). Lưu, thoát hẳn Claude (⌘Q) rồi mở lại."
        case .claudeCode: "Chạy lệnh này trong Terminal một lần, ChatDock sẽ có trong mọi dự án:"
        case .chatgpt: "Ứng dụng ChatGPT bản mới trên máy Mac (gộp Chat và Codex): Settings › MCP servers › Add server, chọn STDIO và dán đường dẫn lệnh bên dưới. Cấu hình này dùng chung với Codex, nên cũng có thể chạy trong Terminal:"
        case .cursor: "Trong Cursor: Cursor Settings › MCP › thêm máy chủ mới (tệp ~/.cursor/mcp.json) và dán:"
        case .vscode: "Chạy lệnh này trong Terminal, rồi dùng Copilot Chat ở chế độ Agent:"
        case .codex: "Chạy lệnh này trong Terminal (hoặc thêm vào ~/.codex/config.toml mục [mcp_servers.chatdock] với command là đường dẫn bên dưới):"
        case .droid: "Chạy lệnh này trong Terminal, hoặc gõ /mcp trong Droid để thêm:"
        case .other: "Thêm một máy chủ MCP kiểu stdio, lệnh chạy là đường dẫn bên dưới, không tham số. Phần lớn trình AI nhận cấu hình dạng:"
        }
    }

    func snippet(_ command: String) -> String {
        let shell = Self.shellQuoted(command)
        let json = """
        {
          "mcpServers": {
            "chatdock": {
              "command": \(Self.jsonString(command))
            }
          }
        }
        """
        switch self {
        case .claudeDesktop, .cursor, .other: return json
        case .claudeCode: return "claude mcp add --scope user chatdock -- \(shell)"
        case .chatgpt, .codex: return "codex mcp add chatdock -- \(shell)"
        case .vscode: return "code --add-mcp \(Self.shellQuoted("{\"name\":\"chatdock\",\"command\":\(Self.jsonString(command))}"))"
        case .droid: return "droid mcp add chatdock \(shell)"
        }
    }

    static func shellQuoted(_ text: String) -> String {
        if !text.isEmpty, text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "/._-+:@%".contains($0)) }) { return text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func jsonString(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }

    var configFolder: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch self {
        case .claudeDesktop: return home.appendingPathComponent("Library/Application Support/Claude")
        case .cursor: return home.appendingPathComponent(".cursor")
        default: return nil
        }
    }

    var note: String? {
        switch self {
        case .claudeDesktop, .cursor: "Sau khi thêm, máy chủ “chatdock” hiện trong danh sách công cụ của trình AI."
        case .claudeCode, .codex, .droid: "Kiểm tra bằng lệnh “… mcp list”; máy chủ chatdock phải ở trạng thái kết nối."
        case .chatgpt: "Bản ChatGPT cũ chỉ nhận máy chủ MCP qua mạng; khi đó hãy dùng Codex với lệnh trên."
        default: nil
        }
    }
}

/// The MCP tools as described to the user.
private struct MCPToolDoc: Identifiable {
    let names: String
    /// A control method behind the tools; it decides the permission shown.
    let method: String
    let summary: String
    var id: String { names }

    var permission: String {
        switch RemoteControl.methods[method]?.permission {
        case .read: "đọc"
        case .send: "gửi"
        case .manage: "điều khiển"
        case nil: "luôn được phép"
        }
    }

    static let all: [MCPToolDoc] = [
        .init(names: "chatdock_status · list_accounts", method: "status",
              summary: "Tổng quan (phiên bản, đang khoá, Không làm phiền, tổng tin chưa đọc) và danh sách tài khoản với số chưa đọc, đang thức hay ngủ."),
        .init(names: "list_conversations", method: "conversations.list",
              summary: "Hội thoại gần đây của một tài khoản Zalo, Telegram, Messenger, WhatsApp: tên, tin cuối, số chưa đọc."),
        .init(names: "read_messages", method: "messages.read",
              summary: "Các tin mới nhất của một hội thoại: ai gửi, nội dung, giờ; ảnh, tệp hiện thành [Hình ảnh], [Tệp]."),
        .init(names: "search_notifications", method: "notifications.search",
              summary: "Tìm trong hộp thư thông báo của ChatDock (mọi dịch vụ), không cần gõ dấu."),
        .init(names: "send_message", method: "messages.send",
              summary: "Gửi tin văn bản (tối đa 4000 ký tự, 200 dòng, giữ xuống dòng) sau khi bạn bấm Gửi trong hộp xác nhận."),
        .init(names: "open_account · wake_account · sleep_account · reload_account", method: "account.open",
              summary: "Chuyển sang tài khoản, đánh thức, cho ngủ, tải lại trang."),
        .init(names: "set_do_not_disturb · mark_notifications_read", method: "doNotDisturb.set",
              summary: "Bật/tắt Không làm phiền (1 giờ, đến 8:00 sáng, đến khi tắt); đánh dấu thông báo đã đọc trong hộp thư ChatDock."),
        .init(names: "get_new_messages", method: "channel.next",
              summary: "Tin mới của các hội thoại chọn ở mục Tin mới cho trình AI; mỗi lần gọi chỉ trả tin mới hơn lần trước, chờ được tới 50 giây khi chưa có tin."),
        .init(names: "get_performance_report", method: "performance.report",
              summary: "Báo cáo hiệu năng của ChatDock (RAM, CPU từng tài khoản, treo, crash, lỗi trang, thời gian tải) như trang Cài đặt › Hiệu năng."),
    ]

    static let examples = [
        "Tóm tắt các tin chưa đọc trên Zalo và Telegram.",
        "Nhóm Gia đình trên WhatsApp đang bàn gì?",
        "Nhắn Lan trên Messenger: tối nay 7 giờ nhé.",
        "Bật Không làm phiền đến sáng mai.",
        "Tìm các thông báo có chữ “đơn hàng” hôm nay.",
        "Nhóm Dự án có tin mới không? Có thì tóm tắt giúp tôi.",
    ]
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
