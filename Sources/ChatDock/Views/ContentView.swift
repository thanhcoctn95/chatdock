import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
            Divider()
            ZStack(alignment: .topTrailing) {
                WebStackView(host: model.stack)

                if model.accounts.isEmpty {
                    WelcomeView()
                } else if let account = model.selectedAccount, !model.awake.contains(account.id) {
                    SleepingView(account: account)
                }

                if let id = model.selectedID, model.loading.contains(id), model.panel == .web {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Đang tải…").font(.caption)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(12)
                    .allowsHitTesting(false)
                }

                switch model.panel {
                case .inbox: InboxView()
                case .settings: SettingsView()
                case .web: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 720, minHeight: 480)
        .sheet(isPresented: $model.showingAddAccount) {
            AddAccountView().environmentObject(model)
        }
        .sheet(item: $model.editingAccount) { account in
            AccountEditView(account: account).environmentObject(model)
        }
        .alert(
            "Xoá tài khoản?",
            isPresented: Binding(get: { model.pendingDelete != nil }, set: { if !$0 { model.pendingDelete = nil } }),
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
