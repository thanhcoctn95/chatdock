import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if !model.workspaces.isEmpty {
                WorkspaceSwitcher()
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                Divider().padding(.horizontal, 14)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    let visible = model.visibleAccounts
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, account in
                        SidebarAccountButton(account: account, index: index, count: visible.count)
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
                    symbol: model.settings.doNotDisturb ? "moon.fill" : model.quietNow ? "moon.zzz.fill" : "moon",
                    help: model.settings.doNotDisturb ? "Đang tắt thông báo — bấm để bật lại"
                        : model.quietNow ? "Đang trong giờ yên lặng (Cài đặt › Tập trung)" : "Không làm phiền",
                    active: model.isQuiet, badge: 0
                ) {
                    model.settings.doNotDisturb.toggle()
                }
                if model.settings.lockEnabled {
                    SidebarToolButton(symbol: "lock", help: "Khoá ngay (⌃⌘L)", active: false, badge: 0) { model.lock() }
                }
                SidebarToolButton(symbol: "gearshape", help: "Cài đặt (⌘,)", active: model.panel == .settings, badge: 0) {
                    model.panel = model.panel == .settings ? .web : .settings
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity)
        .toolbar(removing: .sidebarToggle)
    }
}

/// Top of the sidebar: which workspace's accounts are shown, with a dot when another
/// workspace has unread messages.
private struct WorkspaceSwitcher: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let current = model.currentWorkspace
        let elsewhere = model.totalUnread - model.unread(inWorkspace: model.currentWorkspaceID)
        Menu {
            Button {
                model.selectWorkspace(nil)
            } label: {
                Label(label("Tất cả tài khoản", unread: model.totalUnread), systemImage: current == nil ? "checkmark" : "square.stack")
            }
            Divider()
            ForEach(model.workspaces) { workspace in
                Button {
                    model.selectWorkspace(workspace.id)
                } label: {
                    Label(label(workspace.name, unread: model.unread(inWorkspace: workspace.id)),
                          systemImage: current?.id == workspace.id ? "checkmark" : workspace.symbol)
                }
            }
            Divider()
            Button("Quản lý nhóm…") {
                model.settingsSection = .accounts
                model.panel = .settings
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: current?.symbol ?? "square.stack")
                    .font(.system(size: 15, weight: .medium))
                    .overlay(alignment: .topTrailing) {
                        if elsewhere > 0 {
                            Circle().fill(Color.red).frame(width: 7, height: 7).offset(x: 6, y: -3)
                        }
                    }
                Text(current?.name ?? "Tất cả")
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: 70)
            }
            .foregroundStyle(.secondary)
            .frame(width: 72, height: 40)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(elsewhere > 0 ? "Nhóm làm việc · nhóm khác có \(elsewhere) tin chưa đọc" : "Nhóm làm việc (⌃⌘0…⌃⌘9)")
    }

    private func label(_ name: String, unread: Int) -> String {
        unread > 0 ? "\(name) (\(unread))" : name
    }
}

private struct SidebarAccountButton: View {
    @EnvironmentObject private var model: AppModel
    let account: Account
    let index: Int
    let count: Int

    var body: some View {
        let selected = model.selectedID == account.id && model.panel == .web
        let asleep = !model.awake.contains(account.id)
        let badge = account.showBadge ? (model.unread[account.id] ?? 0) : 0

        Button {
            model.select(account.id)
        } label: {
            VStack(spacing: 4) {
                AccountTile(account: account)
                    .opacity(asleep ? 0.45 : 1)
                    .saturation(asleep ? 0.3 : 1)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 { CountBadge(count: badge).offset(x: 8, y: -7) }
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
        let note = account.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return parts.joined(separator: " · ") + (note.isEmpty ? "" : "\n" + note)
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
        Divider()
        Toggle("Thông báo", isOn: Binding(
            get: { account.notificationsEnabled },
            set: { value in model.update(account.id) { $0.notificationsEnabled = value } }
        ))
        Toggle("Hiện số tin chưa đọc", isOn: Binding(
            get: { account.showBadge },
            set: { value in model.update(account.id) { $0.showBadge = value } }
        ))
        Divider()
        Button("Di chuyển lên") { model.moveVisible(account.id, by: -1) }
            .disabled(index == 0)
        Button("Di chuyển xuống") { model.moveVisible(account.id, by: 1) }
            .disabled(index == count - 1)
        Divider()
        AccountActionItems(model: model, account: account)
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
