import SwiftUI

struct InboxView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var unreadOnly = false
    @State private var entries: [InboxEntry] = []
    @State private var confirmClear = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Hộp thư thông báo") {
                Toggle("Chỉ chưa đọc", isOn: $unreadOnly)
                    .toggleStyle(.checkbox)
                Button("Đánh dấu đã đọc hết") {
                    model.inbox.markAllRead()
                    model.refreshInbox()
                }
                .disabled(model.inboxUnread == 0)
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Image(systemName: "trash")
                }
                .help("Xoá toàn bộ lịch sử")
                .disabled(entries.isEmpty && search.isEmpty)
            }

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Tìm theo người gửi hoặc nội dung (không cần dấu)", text: $search)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.6)))
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            Divider()

            if entries.isEmpty {
                ContentUnavailableView(
                    search.isEmpty ? "Chưa có thông báo" : "Không tìm thấy",
                    systemImage: search.isEmpty ? "tray" : "magnifyingglass",
                    description: Text(search.isEmpty
                        ? "Tin nhắn mới từ mọi tài khoản sẽ được lưu ở đây \(model.settings.inboxKeepDays) ngày."
                        : "Thử từ khoá khác.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(entries) { entry in
                    InboxRow(entry: entry, account: model.account(entry.accountID))
                        .contentShape(Rectangle())
                        .onTapGesture { model.open(entry) }
                        .contextMenu {
                            Button("Mở cuộc trò chuyện") { model.open(entry) }
                            if !entry.isRead {
                                Button("Đánh dấu đã đọc") {
                                    model.inbox.markRead(id: entry.id)
                                    model.refreshInbox()
                                }
                            }
                            Button("Xoá", role: .destructive) {
                                model.inbox.delete(id: entry.id)
                                model.refreshInbox()
                            }
                        }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            reload()
            DispatchQueue.main.async { searchFocused = true }
        }
        .onChange(of: search) { reload() }
        .onChange(of: unreadOnly) { reload() }
        .onChange(of: model.inboxRevision) { reload() }
        .confirmationDialog("Xoá toàn bộ lịch sử thông báo?", isPresented: $confirmClear) {
            Button("Xoá hết", role: .destructive) {
                model.inbox.deleteAll()
                model.refreshInbox()
            }
        }
    }

    private func reload() {
        entries = model.inbox.list(search: search, unreadOnly: unreadOnly)
    }
}

private struct InboxRow: View {
    let entry: InboxEntry
    let account: Account?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let account {
                AccountTile(account: account, size: 32)
            } else {
                ServiceTile(service: ServiceCatalog.find(entry.serviceID), size: 32).opacity(0.5)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(account?.name ?? "Tài khoản đã xoá")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(entry.time.relativeVietnamese)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(entry.title.isEmpty ? "(không tiêu đề)" : entry.title)
                    .fontWeight(entry.isRead ? .regular : .semibold)
                    .lineLimit(1)
                if !entry.body.isEmpty {
                    Text(entry.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            Circle()
                .fill(entry.isRead ? Color.clear : Color.accentColor)
                .frame(width: 8, height: 8)
                .padding(.top, 20)
        }
        .padding(.vertical, 4)
    }
}
