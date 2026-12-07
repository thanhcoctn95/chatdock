import SwiftUI

struct AddAccountView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var serviceID: String?
    @State private var step = Step.pick
    @State private var name = ""
    @State private var url = ""
    @State private var sleepPolicy: SleepPolicy = .alwaysAwake
    @FocusState private var searchFocused: Bool

    private enum Step { case pick, details }

    private var service: ServiceDefinition? { serviceID.map(ServiceCatalog.find) }
    private var normalizedURL: String? { AddAccountView.normalize(url) }
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 10), count: 3) }

    private var sections: [(group: ServiceGroup, services: [ServiceDefinition])] {
        ServiceGroup.allCases.compactMap { group in
            let items = ServiceCatalog.all.filter { $0.group == group && $0.matches(query) }
            return items.isEmpty ? nil : (group, items)
        }
    }

    var body: some View {
        Group {
            switch step {
            case .pick: picker
            case .details: details
            }
        }
        .padding(24)
        .frame(width: 720)
    }

    // MARK: Step 1

    private var picker: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Thêm dịch vụ").font(.title2.weight(.semibold))

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Tìm dịch vụ", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit(continueFromSearch)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.title3)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.secondary.opacity(0.12)))

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(sections, id: \.group) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(section.group.title)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(section.services) { item in serviceCard(item) }
                            }
                        }
                    }
                    if sections.isEmpty {
                        VStack(spacing: 6) {
                            Text("Không thấy “\(query)”").font(.headline)
                            Text("Bạn vẫn có thể thêm bất kỳ trang nào có bản web bằng địa chỉ của nó.")
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 400)

            Button(action: addByAddress) {
                HStack(spacing: 14) {
                    Image(systemName: "globe").font(.title2).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Thêm bằng địa chỉ web…").font(.body.weight(.medium))
                        Text("Bất kỳ trang nào có bản web").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.secondary.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.18)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack {
                Spacer()
                Button("Huỷ") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Tiếp tục") { goToDetails() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(serviceID == nil)
            }
        }
        .onAppear { searchFocused = true }
    }

    private func serviceCard(_ item: ServiceDefinition) -> some View {
        let selected = serviceID == item.id
        return HStack(spacing: 12) {
            ServiceTile(service: item, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                if item.experimental {
                    Text("Thử nghiệm").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { serviceID = item.id; goToDetails() }
        .onTapGesture { serviceID = item.id }
        .help(item.experimental
              ? "\(item.subtitle) · Thử nghiệm: đếm tin chưa đọc và thông báo chưa được kiểm chứng kỹ"
              : item.subtitle)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(item.name)
    }

    /// Enter in the search box: one match continues with it; a web address adds a custom page.
    private func continueFromSearch() {
        let matches = sections.flatMap(\.services)
        if matches.count == 1 {
            serviceID = matches[0].id
            goToDetails()
        } else if let selected = serviceID, matches.contains(where: { $0.id == selected }) {
            goToDetails()
        } else if query.contains("."), AddAccountView.normalize(query) != nil {
            addByAddress()
        }
    }

    private func addByAddress() {
        if url.isEmpty, query.contains("."), AddAccountView.normalize(query) != nil { url = query }
        serviceID = ServiceCatalog.customID
        goToDetails()
    }

    private func goToDetails() {
        guard serviceID != nil else { return }
        step = .details
    }

    // MARK: Step 2

    @ViewBuilder
    private var details: some View {
        if let service {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ServiceTile(service: service, glyph: service.isCustom ? customGlyph : nil, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(service.isCustom ? "Thêm trang web" : service.name).font(.title2.weight(.semibold))
                        Text(service.isCustom ? "Bất kỳ trang nào có bản web" : service.subtitle)
                            .foregroundStyle(.secondary)
                    }
                }

                Form {
                    if service.isCustom {
                        TextField("Địa chỉ trang web", text: $url, prompt: Text("https://example.com"))
                    }
                    TextField("Tên hiển thị", text: $name, prompt: Text(placeholderName(for: service)))
                    Picker("Chế độ chạy", selection: $sleepPolicy) {
                        ForEach(SleepPolicy.allCases) { Text($0.label).tag($0) }
                    }
                }
                .formStyle(.grouped)
                .scrollDisabled(true)
                .frame(height: service.isCustom ? 170 : 130)

                if service.experimental {
                    Label("Dịch vụ thử nghiệm: trang chạy bình thường, nhưng số tin chưa đọc và thông báo có thể chưa chính xác.",
                          systemImage: "flask")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("Mỗi tài khoản có kho cookie và dữ liệu đăng nhập riêng, nên có thể thêm nhiều tài khoản của cùng một dịch vụ.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Quay lại") { step = .pick }
                    Spacer()
                    Button("Huỷ") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Thêm") {
                        model.addAccount(serviceID: service.id, name: name, customURL: normalizedURL, sleepPolicy: sleepPolicy)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(service.isCustom && normalizedURL == nil)
                }
            }
        }
    }

    private var customGlyph: String {
        let host = normalizedURL.flatMap { URL(string: $0)?.host } ?? ""
        let base = name.isEmpty ? host.replacingOccurrences(of: "www.", with: "") : name
        return base.first.map { String($0).uppercased() } ?? ""
    }

    private func placeholderName(for service: ServiceDefinition) -> String {
        if service.isCustom, let host = normalizedURL.flatMap({ URL(string: $0)?.host }) {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return model.defaultName(for: service)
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
    @State private var useProxy: Bool
    @State private var proxy: ProxySettings
    @State private var proxyPassword = ""
    @State private var portText: String
    /// Normalized PNG chosen in this sheet but not saved yet.
    @State private var iconData: Data?
    @State private var fetchingIcon = false

    init(account: Account) {
        _account = State(initialValue: account)
        _url = State(initialValue: account.customURL ?? "")
        _useProxy = State(initialValue: account.proxy != nil)
        _proxy = State(initialValue: account.proxy ?? ProxySettings())
        _portText = State(initialValue: String(account.proxy?.port ?? 8080))
    }

    private var proxyReady: Bool {
        var candidate = proxy
        candidate.port = Int(portText) ?? 0
        return !useProxy || candidate.isValid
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
                Section {
                    TextField("Tên hiển thị", text: $account.name)
                    if account.service.isCustom {
                        TextField("Địa chỉ trang web", text: $url)
                    }
                    Picker("Nhóm làm việc", selection: $account.workspaceID) {
                        Text("Không thuộc nhóm").tag(UUID?.none)
                        ForEach(model.workspaces) { Text($0.name).tag(UUID?.some($0.id)) }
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

                Section("Nhận diện") {
                    Picker("Màu", selection: $account.color) {
                        Text("Không").tag(AccountColor?.none)
                        ForEach(AccountColor.allCases) { color in
                            Label { Text(color.label) } icon: { Image(nsImage: color.swatch) }
                            .tag(AccountColor?.some(color))
                        }
                    }
                    Picker("Biểu tượng", selection: $account.iconStyle) {
                        ForEach(AccountIconStyle.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if account.iconStyle == .text {
                        TextField("Chữ hoặc emoji", text: $account.iconText, prompt: Text("ví dụ: Z, SH, 🌸"))
                            .onChange(of: account.iconText) {
                                let clean = AccountIcons.clean(account.iconText)
                                if clean != account.iconText { account.iconText = clean }
                            }
                    }
                    if account.iconStyle == .image {
                        HStack(spacing: 10) {
                            AccountTile(account: account, size: 34, preview: iconData.flatMap { NSImage(data: $0) })
                            Button("Chọn ảnh…") { chooseIconImage() }
                            Button("Lấy biểu tượng trang") { fetchPageIcon() }
                                .disabled(!model.awake.contains(account.id) || fetchingIcon)
                                .help(model.awake.contains(account.id) ? "Đọc biểu tượng từ trang đang mở" : "Tài khoản đang ngủ")
                            if fetchingIcon { ProgressView().controlSize(.small) }
                        }
                        .buttonStyle(.borderless)
                    }
                    TextField("Ghi chú", text: $account.note, prompt: Text("ví dụ: shop Hà Nội, số 0901…"), axis: .vertical)
                        .lineLimit(1...3)
                }

                Section {
                    Picker("Giao diện trang", selection: $account.appearance) {
                        ForEach(PageAppearance.allCases) { Text($0.label).tag($0) }
                    }
                    .disabled(account.invertColors)
                    Toggle("Đảo màu (chế độ tối cho trang không có sẵn)", isOn: $account.invertColors)
                    Toggle("Làm mờ nội dung, chỉ hiện khi rê chuột vào", isOn: $account.blurContent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("CSS riêng")
                        TextEditor(text: $account.customCSS)
                            .font(.system(.callout, design: .monospaced))
                            .frame(height: 64)
                            .scrollContentBackground(.hidden)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                    }
                } header: {
                    Text("Hiển thị")
                } footer: {
                    Text("Áp dụng ngay, không cần tải lại. Ví dụ CSS: `.banner { display: none }`")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Section("Âm thanh và thông báo") {
                    Picker("Âm báo tin mới", selection: $account.sound) {
                        Text(NotificationSounds.label(NotificationSounds.standard)).tag(NotificationSounds.standard)
                        Text(NotificationSounds.label(NotificationSounds.none)).tag(NotificationSounds.none)
                        Divider()
                        ForEach(NotificationSounds.system, id: \.self) { Text($0).tag($0) }
                    }
                    .onChange(of: account.sound) { _, name in
                        if NotificationSounds.system.contains(name) { NSSound(named: name)?.play() }
                    }
                    Toggle("Ẩn nội dung trong thông báo (chỉ ghi “Tin nhắn mới”)", isOn: $account.hidePreview)
                    Toggle("Tắt âm thanh của trang (chuông gọi, tiếng báo trong trang)", isOn: $account.muteAudio)
                }

                Section {
                    Toggle("Dùng proxy riêng cho tài khoản này", isOn: $useProxy)
                    if useProxy {
                        Picker("Loại", selection: $proxy.kind) {
                            ForEach(ProxyKind.allCases) { Text($0.label).tag($0) }
                        }
                        TextField("Máy chủ", text: $proxy.host, prompt: Text("ví dụ 203.0.113.5"))
                        TextField("Cổng", text: $portText, prompt: Text("8080"))
                        TextField("Tên đăng nhập", text: $proxy.username, prompt: Text("không bắt buộc"))
                        SecureField("Mật khẩu", text: $proxyPassword, prompt: Text("không bắt buộc"))
                    }
                    Picker("WebRTC (gọi thoại, video)", selection: $account.webRTC) {
                        ForEach(WebRTCPolicy.allCases) { Text($0.label).tag($0) }
                    }
                    if TrackerRules.excludedServices.contains(account.serviceID) {
                        LabeledContent("Chặn tracker") { Text("Không áp dụng cho dịch vụ này").foregroundStyle(.secondary) }
                    } else {
                        Toggle(model.settings.blockTrackers ? "Chặn tracker" : "Chặn tracker (đang tắt trong Cài đặt › Quyền riêng tư)",
                               isOn: $account.blockTrackers)
                            .disabled(!model.settings.blockTrackers)
                    }
                } header: {
                    Text("Mạng")
                } footer: {
                    Text("Proxy không kết nối được thì trang báo lỗi, không tự đi thẳng ra mạng. Mật khẩu lưu trong Chuỗi khoá của macOS. Đổi mục này sẽ tải lại tài khoản.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            .frame(height: 520)

            HStack {
                Button("Đăng xuất…", role: .destructive) { confirmSignOut = true }
                Button("Xoá tài khoản…", role: .destructive) {
                    dismiss()
                    model.pendingDelete = model.account(account.id)
                }
                Spacer()
                Button("Huỷ") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Lưu", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!proxyReady)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear {
            if account.proxy?.username.isEmpty == false {
                proxyPassword = ProxyKeychain.password(for: account.id) ?? ""
            }
        }
        .confirmationDialog("Đăng xuất “\(account.name)”?", isPresented: $confirmSignOut) {
            Button("Đăng xuất và xoá cookie", role: .destructive) {
                model.signOut(account.id)
                dismiss()
            }
        } message: {
            Text("Toàn bộ cookie và dữ liệu trang của riêng tài khoản này bị xoá. Các tài khoản khác không bị ảnh hưởng.")
        }
    }

    private func chooseIconImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Ảnh sẽ được cắt vuông và thu nhỏ còn 128 px."
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url),
              let png = AccountIcons.normalized(data) else { NSSound.beep(); return }
        iconData = png
    }

    private func fetchPageIcon() {
        fetchingIcon = true
        Task {
            let png = await model.currentPageIcon(account.id)
            fetchingIcon = false
            if let png { iconData = png } else { NSSound.beep() }
        }
    }

    private func save() {
        let edited = account
        let newURL = AddAccountView.normalize(url)
        var newProxy: ProxySettings?
        if useProxy {
            var value = proxy
            value.host = value.host.trimmingCharacters(in: .whitespaces)
            value.username = value.username.trimmingCharacters(in: .whitespaces)
            value.port = Int(portText) ?? value.port
            newProxy = value
        }
        let passwordToStore = newProxy?.username.isEmpty == false ? proxyPassword : nil
        let oldPassword = ProxyKeychain.password(for: account.id)
        if passwordToStore != oldPassword, !ProxyKeychain.setPassword(passwordToStore, for: account.id) {
            model.log.write("proxy.keychain.failed", ["account": account.id.uuidString])
        }
        let passwordChanged = (passwordToStore ?? "") != (oldPassword ?? "")
        let before = model.account(account.id)
        model.update(account.id) { stored in
            stored.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stored.name : edited.name
            stored.notificationsEnabled = edited.notificationsEnabled
            stored.showBadge = edited.showBadge
            stored.sleepPolicy = edited.sleepPolicy
            stored.zoom = edited.zoom
            stored.mediaAccess = edited.mediaAccess
            stored.webRTC = edited.webRTC
            stored.proxy = newProxy
            stored.color = edited.color
            stored.note = edited.note.trimmingCharacters(in: .whitespacesAndNewlines)
            stored.appearance = edited.appearance
            stored.invertColors = edited.invertColors
            stored.blurContent = edited.blurContent
            stored.customCSS = edited.customCSS
            stored.sound = edited.sound
            stored.hidePreview = edited.hidePreview
            stored.muteAudio = edited.muteAudio
            stored.blockTrackers = edited.blockTrackers
            if stored.service.isCustom, let newURL { stored.customURL = newURL }
        }
        model.setIcon(account.id, style: edited.iconStyle, text: edited.iconText, picture: iconData)
        if edited.workspaceID != model.account(account.id)?.workspaceID {
            model.setWorkspace(edited.workspaceID, for: account.id)
        }
        // A new password alone does not change the profile, but the page must reconnect with it.
        if passwordChanged, newProxy != nil, let before, let after = model.account(account.id),
           !after.needsNewSession(comparedTo: before) {
            model.restartSessionIfAwake(account.id)
        }
        dismiss()
    }
}
