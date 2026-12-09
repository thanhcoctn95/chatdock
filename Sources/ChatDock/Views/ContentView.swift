import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView(columnVisibility: $model.sidebarVisibility) {
            let width = model.sidebarWidth
            SidebarView()
                .navigationSplitViewColumnWidth(min: width, ideal: width, max: width)
        } detail: {
            ZStack(alignment: .top) {
                WebStackView(host: model.stack)

                if model.accounts.isEmpty {
                    WelcomeView()
                } else if let account = model.selectedAccount, !model.awake.contains(account.id) {
                    SleepingView(account: account)
                }

                if model.panel == .inbox { InboxView() }

                if model.panel == .web, let account = model.selectedAccount, model.unresponsive.contains(account.id) {
                    UnresponsiveBar(account: account).padding(.top, 8)
                }

                if model.findVisible, model.panel == .web {
                    HStack {
                        Spacer()
                        FindBar()
                    }
                    .padding(.top, 8)
                    .padding(.trailing, 14)
                }

                if model.settings.blurWhenInactive, !model.appActive, !model.locked {
                    PrivacyCover()
                }

                if model.showingPalette {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()
                        .onTapGesture { model.showingPalette = false }
                    CommandPalette().padding(.top, 60)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar { MainToolbar(model: model) }
        }
        .overlay { if model.locked { LockScreen() } }
        .frame(minWidth: 720, minHeight: 480)
        .sheet(isPresented: $model.showingAddAccount) {
            AddAccountView().environmentObject(model)
        }
        .sheet(item: Binding(
            get: { model.dialogsInSettings ? nil : model.editingAccount },
            set: { model.editingAccount = $0 }
        )) { account in
            AccountEditView(account: account).environmentObject(model)
        }
        .alert(
            "Xoá tài khoản?",
            isPresented: Binding(
                get: { !model.dialogsInSettings && model.pendingDelete != nil },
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

struct WebStackView: NSViewRepresentable {
    let host: WebStackHostView

    func makeNSView(context: Context) -> WebStackHostView { host }
    func updateNSView(_ nsView: WebStackHostView, context: Context) {}
}

private struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: -10) {
                ForEach(ServiceCatalog.all.prefix(4)) { service in
                    ServiceTile(service: service, size: 64)
                }
            }
            Text("Chào mừng đến ChatDock").font(.largeTitle.weight(.semibold))
            Text("Gom Zalo, Messenger, Telegram, WhatsApp… vào một cửa sổ.\nMỗi tài khoản đăng nhập riêng, nên bạn có thể dùng nhiều tài khoản Zalo cùng lúc.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button {
                model.showingAddAccount = true
            } label: {
                Label("Thêm tài khoản đầu tiên", systemImage: "plus")
                    .padding(.horizontal, 8)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct SleepingView: View {
    @EnvironmentObject private var model: AppModel
    let account: Account

    var body: some View {
        VStack(spacing: 16) {
            AccountTile(account: account, size: 72)
            Text("\(account.name) đang ngủ").font(.title2.weight(.semibold))
            Text("Tài khoản ngủ không nhận thông báo. Đánh thức để tiếp tục.")
                .foregroundStyle(.secondary)
            Button("Đánh thức") { model.select(account.id) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Covers everything, including the sidebar, while the app is locked.
private struct LockScreen: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("ChatDock đang khoá").font(.title.weight(.semibold))
            if model.totalUnread > 0 {
                Text("\(model.totalUnread) tin chưa đọc").foregroundStyle(.secondary)
            }
            Button {
                model.unlock()
            } label: {
                Label("Mở khoá", systemImage: AppModel.biometryName == nil ? "key.fill" : "touchid")
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .contentShape(Rectangle())
        .onAppear { if NSApp.isActive { model.unlock() } }
    }
}

/// ⌘F: searches the open page with WebKit's own find, which highlights and scrolls to the match.
private struct FindBar: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Tìm trong trang", text: $model.findQuery)
                .textFieldStyle(.plain)
                .frame(width: 200)
                .focused($focused)
                .onSubmit { model.find(backwards: NSEvent.modifierFlags.contains(.shift)) }
                .onChange(of: model.findQuery) { model.findQueryChanged() }
            if model.findMatched == false {
                Text("Không thấy").font(.caption).foregroundStyle(.red)
            }
            Divider().frame(height: 16)
            Button { model.find(backwards: true) } label: { Image(systemName: "chevron.up") }
                .help("Kết quả trước (⇧⌘G)")
                .disabled(model.findQuery.isEmpty)
            Button { model.find() } label: { Image(systemName: "chevron.down") }
                .help("Kết quả tiếp theo (⌘G)")
                .disabled(model.findQuery.isEmpty)
            Button { model.closeFind() } label: { Image(systemName: "xmark") }
                .help("Đóng (Esc)")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
        .onAppear { focused = true }
        .onChange(of: model.findFocusRequest) { focused = true }
        .onKeyPress(.escape) { model.closeFind(); return .handled }
    }
}

/// Shown over a page whose process stopped answering; Tải lại ends the process and reloads.
private struct UnresponsiveBar: View {
    @EnvironmentObject private var model: AppModel
    let account: Account

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(account.name) không phản hồi").fontWeight(.medium)
                Text("Đợi thêm hoặc tải lại trang.").font(.caption).foregroundStyle(.secondary)
            }
            Button("Tải lại") { model.reload(account.id) }
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    }
}

/// Hides page content while another app is in front.
private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.thickMaterial)
            Color(nsColor: .windowBackgroundColor).opacity(0.55)
            VStack(spacing: 8) {
                Image(systemName: "eye.slash").font(.system(size: 30))
                Text("Nội dung được ẩn khi bạn dùng ứng dụng khác").font(.callout)
            }
            .foregroundStyle(.secondary)
        }
        .allowsHitTesting(false)
    }
}
