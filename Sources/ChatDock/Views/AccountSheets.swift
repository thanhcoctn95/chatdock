import SwiftUI

struct AddAccountView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var serviceID = "zalo"
    @State private var name = ""
    @State private var url = ""
    @State private var sleepPolicy: SleepPolicy = .alwaysAwake

    private var service: ServiceDefinition { ServiceCatalog.find(serviceID) }
    private var normalizedURL: String? { AddAccountView.normalize(url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Thêm tài khoản").font(.title2.weight(.semibold))

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(ServiceCatalog.all) { item in
                    Button {
                        serviceID = item.id
                    } label: {
                        VStack(spacing: 6) {
                            ServiceTile(service: item, size: 40)
                            Text(item.name).font(.callout.weight(.medium)).lineLimit(1)
                            Text(item.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(serviceID == item.id ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(serviceID == item.id ? Color.accentColor : .clear, lineWidth: 2)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Form {
                TextField("Tên hiển thị", text: $name, prompt: Text(model.defaultName(for: service)))
                if service.isCustom {
                    TextField("Địa chỉ trang web", text: $url, prompt: Text("https://example.com"))
                }
                Picker("Chế độ chạy", selection: $sleepPolicy) {
                    ForEach(SleepPolicy.allCases) { Text($0.label).tag($0) }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: service.isCustom ? 160 : 120)

            Text("Mỗi tài khoản có kho cookie và dữ liệu đăng nhập riêng, nên có thể thêm nhiều tài khoản của cùng một dịch vụ.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Huỷ") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Thêm") {
                    model.addAccount(serviceID: serviceID, name: name, customURL: normalizedURL, sleepPolicy: sleepPolicy)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(service.isCustom && normalizedURL == nil)
            }
        }
        .padding(24)
        .frame(width: 600)
    }

    static func normalize(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty else { return nil }
        return url.absoluteString
    }
}

struct AccountEditView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var account: Account
    @State private var url: String
    @State private var confirmSignOut = false

    init(account: Account) {
        _account = State(initialValue: account)
        _url = State(initialValue: account.customURL ?? "")
    }

    private var zoomLevels: [Double] { [0.75, 0.85, 0.9, 1, 1.1, 1.25, 1.5] }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AccountTile(account: account, size: 44)
                VStack(alignment: .leading) {
                    Text(account.name.isEmpty ? "Tài khoản" : account.name).font(.title2.weight(.semibold))
                    Text(account.service.name).foregroundStyle(.secondary)
                }
            }

            Form {
                TextField("Tên hiển thị", text: $account.name)
                if account.service.isCustom {
                    TextField("Địa chỉ trang web", text: $url)
                }
                Toggle("Thông báo", isOn: $account.notificationsEnabled)
                Toggle("Hiện số tin chưa đọc", isOn: $account.showBadge)
                Picker("Chế độ chạy", selection: $account.sleepPolicy) {
                    ForEach(SleepPolicy.allCases) { Text($0.label).tag($0) }
                }
                Picker("Camera và micro", selection: $account.mediaAccess) {
                    ForEach(MediaAccess.allCases) { Text($0.label).tag($0) }
                }
                Picker("Cỡ chữ trang", selection: $account.zoom) {
                    ForEach(zoomLevels, id: \.self) { Text("\(Int(($0 * 100).rounded()))%").tag($0) }
                    if !zoomLevels.contains(account.zoom) {
                        Text("\(Int((account.zoom * 100).rounded()))%").tag(account.zoom)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: account.service.isCustom ? 340 : 300)

            HStack {
                Button("Đăng xuất…", role: .destructive) { confirmSignOut = true }
                Button("Xoá tài khoản…", role: .destructive) {
                    dismiss()
                    model.pendingDelete = model.account(account.id)
                }
                Spacer()
                Button("Huỷ") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Lưu") {
                    let edited = account
                    let newURL = AddAccountView.normalize(url)
                    model.update(account.id) { stored in
                        stored.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stored.name : edited.name
                        stored.notificationsEnabled = edited.notificationsEnabled
                        stored.showBadge = edited.showBadge
                        stored.sleepPolicy = edited.sleepPolicy
                        stored.zoom = edited.zoom
                        stored.mediaAccess = edited.mediaAccess
                        if stored.service.isCustom, let newURL { stored.customURL = newURL }
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .confirmationDialog("Đăng xuất “\(account.name)”?", isPresented: $confirmSignOut) {
            Button("Đăng xuất và xoá cookie", role: .destructive) {
                model.signOut(account.id)
                dismiss()
            }
        } message: {
            Text("Toàn bộ cookie và dữ liệu trang của riêng tài khoản này bị xoá. Các tài khoản khác không bị ảnh hưởng.")
        }
    }
}
