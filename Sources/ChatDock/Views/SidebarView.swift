import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                        SidebarAccountButton(account: account, index: index)
                    }
                    Button {
                        model.showingAddAccount = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Thêm tài khoản (⌘N)")
                    .padding(.top, 2)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }

            Divider().padding(.horizontal, 14)

            VStack(spacing: 6) {
                SidebarToolButton(
                    symbol: "tray.full", help: "Hộp thư thông báo (⇧⌘I)",
                    active: model.panel == .inbox, badge: model.inboxUnread
                ) {
                    model.panel = model.panel == .inbox ? .web : .inbox
                }
                SidebarToolButton(
                    symbol: model.settings.doNotDisturb ? "moon.fill" : "moon",
                    help: model.settings.doNotDisturb ? "Đang tắt thông báo — bấm để bật lại" : "Không làm phiền",
                    active: model.settings.doNotDisturb, badge: 0
                ) {
                    model.settings.doNotDisturb.toggle()
                }
                SidebarToolButton(symbol: "gearshape", help: "Cài đặt (⌘,)", active: model.panel == .settings, badge: 0) {
                    model.panel = model.panel == .settings ? .web : .settings
                }
            }
            .padding(.vertical, 10)
        }
        .frame(width: 76)
        .background(.bar)
    }
}

private struct SidebarAccountButton: View {
    @EnvironmentObject private var model: AppModel
    let account: Account
    let index: Int

    var body: some View {
        let selected = model.selectedID == account.id && model.panel == .web
        let asleep = !model.awake.contains(account.id)
        let count = account.showBadge ? (model.unread[account.id] ?? 0) : 0

        Button {
            model.select(account.id)
        } label: {
            VStack(spacing: 4) {
                AccountTile(account: account)
                    .opacity(asleep ? 0.45 : 1)
                    .saturation(asleep ? 0.3 : 1)
                    .overlay(alignment: .topTrailing) {
                        if count > 0 { CountBadge(count: count).offset(x: 8, y: -7) }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if asleep {
                            statusIcon("moon.zzz.fill")
                        } else if !account.notificationsEnabled {
                            statusIcon("bell.slash.fill")
                        }
                    }
                    .padding(3)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2.5)
                    )
                Text(account.name)
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 68)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .contextMenu { menu(asleep: asleep) }
    }

    private var helpText: String {
        var parts = ["\(account.name) — \(account.service.name)"]
        if index < 9 { parts.append("⌘\(index + 1)") }
        if !model.awake.contains(account.id) { parts.append("Đang ngủ") }
        return parts.joined(separator: " · ")
    }

    private func statusIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 17, height: 17)
            .background(Circle().fill(Color.gray))
            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
            .offset(x: 5, y: 5)
    }

    @ViewBuilder
    private func menu(asleep: Bool) -> some View {
        Button("Mở") { model.select(account.id) }
        Button("Tải lại") { model.reload(account.id) }
        if asleep {
            Button("Đánh thức") { model.wake(account.id) }
        } else {
            Button("Cho ngủ ngay") { model.requestSleep(account.id) }
        }
        Divider()
        Toggle("Thông báo", isOn: Binding(
            get: { account.notificationsEnabled },
            set: { value in model.update(account.id) { $0.notificationsEnabled = value } }
        ))
        Toggle("Hiện số tin chưa đọc", isOn: Binding(
            get: { account.showBadge },
            set: { value in model.update(account.id) { $0.showBadge = value } }
        ))
        Button("Cài đặt tài khoản…") { model.editingAccount = account }
        Divider()
        Button("Di chuyển lên") { model.move(account.id, by: -1) }
            .disabled(index == 0)
        Button("Di chuyển xuống") { model.move(account.id, by: 1) }
            .disabled(index == model.accounts.count - 1)
        Divider()
        Button("Xoá tài khoản…", role: .destructive) { model.pendingDelete = account }
    }
}

private struct SidebarToolButton: View {
    let symbol: String
    let help: String
    let active: Bool
    let badge: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : .secondary)
                .frame(width: 40, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.15) : .clear)
                )
                .overlay(alignment: .topTrailing) {
                    if badge > 0 { CountBadge(count: badge).scaleEffect(0.85).offset(x: 6, y: -5) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
