import SwiftUI

struct InboxView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var unreadOnly = false
    @State private var entries: [InboxEntry] = []
    @State private var confirmClear = false
    @State private var confirmDeleteRead = false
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
                Menu {
                    Button("Xoá các tin đã đọc…") { confirmDeleteRead = true }
                    Button("Xoá toàn bộ lịch sử…", role: .destructive) { confirmClear = true }
                } label: {
                    Image(systemName: "trash")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Xoá lịch sử")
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
                List {
                    ForEach(Self.groupByDay(entries), id: \.day) { group in
                        Section(Self.dayTitle(group.day)) {
                            ForEach(group.entries) { entry in row(entry) }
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
        .confirmationDialog("Xoá các thông báo đã đọc?", isPresented: $confirmDeleteRead) {
            Button("Xoá tin đã đọc", role: .destructive) {
                model.inbox.deleteRead()
                model.refreshInbox()
            }
        }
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

    private func row(_ entry: InboxEntry) -> some View {
        InboxRow(entry: entry, account: model.account(entry.accountID), showPicture: model.settings.showSenderPictures)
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

    struct DayGroup: Equatable {
        let day: Date
        var entries: [InboxEntry]
    }

    /// Entries arrive newest first; keeps that order and starts a group at each new calendar day.
    static func groupByDay(_ entries: [InboxEntry], calendar: Calendar = .current) -> [DayGroup] {
        var groups: [DayGroup] = []
        for entry in entries {
            let day = calendar.startOfDay(for: entry.time)
            if groups.last?.day == day { groups[groups.count - 1].entries.append(entry) } else { groups.append(DayGroup(day: day, entries: [entry])) }
        }
        return groups
    }

    static func dayTitle(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Hôm nay" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Hôm qua"
        }
        var style = Date.FormatStyle(date: .complete, time: .omitted)
        style.locale = Locale(identifier: "vi_VN")
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        let text = day.formatted(style)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

private struct InboxRow: View {
    let entry: InboxEntry
    let account: Account?
    let showPicture: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showPicture, let data = entry.picture, let picture = NSImage(data: data) {
                Image(nsImage: picture)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 36, height: 36)
                    .clipShape(Circle())
                    .overlay(alignment: .bottomTrailing) { accountTile(size: 16).offset(x: 3, y: 3) }
            } else {
                accountTile(size: 36)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(account?.name ?? "Tài khoản đã xoá")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(entry.time.formatted(date: .omitted, time: .shortened))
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

    @ViewBuilder
    private func accountTile(size: CGFloat) -> some View {
        if let account {
            AccountTile(account: account, size: size)
        } else {
            ServiceTile(service: ServiceCatalog.find(entry.serviceID), size: size).opacity(0.5)
        }
    }
}
