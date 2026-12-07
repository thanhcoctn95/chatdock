import AppKit
import WebKit

/// Carries out requests that arrive on the control socket (chatdock-mcp). Never shows message
/// content in the diagnostics log; sending always goes through the user's confirmation.
@MainActor
final class RemoteControl {
    private weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
    }

    func handle(_ method: String, _ params: [String: Any]) async throws -> Any {
        guard let model else { throw ControlError("unavailable", "ChatDock đang đóng.") }
        model.log.write("control", ["method": method])
        guard !method.hasPrefix("debug.") else { return try await perform(method, params, model) }
        let account = (params["account"] as? String).flatMap { Self.match($0, in: visibleAccounts(model)) }
        let action = Self.actionNames[method] ?? method
        do {
            try checkPermission(method, model)
            let result = try await perform(method, params, model)
            model.recordControl(ControlActivity(
                action: action, account: account?.name, detail: Self.conversationName(result), outcome: Self.outcome(method, result), ok: true
            ))
            return result
        } catch let error as ControlError {
            model.recordControl(ControlActivity(action: action, account: account?.name, detail: nil, outcome: error.message, ok: false))
            throw error
        }
    }

    // MARK: Permissions

    enum Permission { case read, send, manage }

    nonisolated static let permissions: [String: Permission] = [
        "notifications.search": .read, "conversations.list": .read, "messages.read": .read,
        "messages.send": .send,
        "account.open": .manage, "account.wake": .manage, "account.sleep": .manage, "account.reload": .manage,
        "doNotDisturb.set": .manage, "notifications.markRead": .manage,
    ]

    private func checkPermission(_ method: String, _ model: AppModel) throws {
        if let error = Self.permissionError(method, model.settings) { throw error }
    }

    nonisolated static func permissionError(_ method: String, _ settings: AppSettings) -> ControlError? {
        switch permissions[method] {
        case .read where !settings.controlReadMessages:
            return ControlError("forbidden", "Bạn đã tắt quyền đọc tin nhắn và thông báo cho trình AI (ChatDock › Cài đặt › Trình AI (MCP)).")
        case .send where !settings.controlSendMessages:
            return ControlError("forbidden", "Bạn đã tắt quyền gửi tin nhắn cho trình AI (ChatDock › Cài đặt › Trình AI (MCP)).")
        case .manage where !settings.controlManageApp:
            return ControlError("forbidden", "Bạn đã tắt quyền điều khiển ChatDock (mở, ngủ, tải lại tài khoản, Không làm phiền) cho trình AI.")
        default: return nil
        }
    }

    /// Accounts the user lets AI assistants see.
    func visibleAccounts(_ model: AppModel) -> [Account] {
        Self.visible(model.accounts, hidden: model.settings.controlHiddenAccounts)
    }

    nonisolated static func visible(_ accounts: [Account], hidden: Set<UUID>) -> [Account] {
        accounts.filter { !hidden.contains($0.id) }
    }

    // MARK: Activity

    static let actionNames: [String: String] = [
        "status": "Xem trạng thái", "accounts.list": "Xem danh sách tài khoản",
        "account.open": "Mở tài khoản", "account.wake": "Đánh thức tài khoản", "account.sleep": "Cho tài khoản ngủ",
        "account.reload": "Tải lại tài khoản", "doNotDisturb.set": "Đổi Không làm phiền",
        "notifications.search": "Tìm thông báo", "notifications.markRead": "Đánh dấu thông báo đã đọc",
        "conversations.list": "Xem danh sách hội thoại", "messages.read": "Đọc tin nhắn", "messages.send": "Gửi tin nhắn",
    ]

    private static func conversationName(_ result: Any) -> String? {
        ((result as? [String: Any])?["conversation"] as? [String: Any])?["name"] as? String
    }

    /// A short result for the activity list; never message content.
    nonisolated static func outcome(_ method: String, _ result: Any) -> String {
        let object = result as? [String: Any]
        switch method {
        case "messages.send": return object?["sent"] as? Bool == true ? "Đã gửi" : "Bạn đã huỷ hoặc không xác nhận"
        case "messages.read": return "\((object?["messages"] as? [Any])?.count ?? 0) tin"
        case "conversations.list": return "\((object?["conversations"] as? [Any])?.count ?? 0) hội thoại"
        case "notifications.search": return "\((result as? [Any])?.count ?? 0) thông báo"
        case "accounts.list": return "\((result as? [Any])?.count ?? 0) tài khoản"
        default: return "Xong"
        }
    }

    // MARK: Methods

    private func perform(_ method: String, _ params: [String: Any], _ model: AppModel) async throws -> Any {
        switch method {
        case "status": return status(model)
        case "accounts.list": return visibleAccounts(model).map { describe($0, in: model) }
        case "account.open":
            let account = try resolve(params["account"], in: model)
            try checkUnlocked(model)
            model.select(account.id)
            if params["bringToFront"] as? Bool == true { model.showMainWindow() }
            return describe(account, in: model)
        case "account.wake":
            let account = try resolve(params["account"], in: model)
            model.wake(account.id)
            return describe(account, in: model)
        case "account.sleep":
            let account = try resolve(params["account"], in: model)
            if let session = model.session(for: account.id), session.isBusy {
                throw ControlError("busy", "\(account.name) đang gọi hoặc đang tải tệp nên không cho ngủ.")
            }
            model.sleep(account.id)
            return describe(account, in: model)
        case "account.reload":
            let account = try resolve(params["account"], in: model)
            model.reload(account.id)
            return describe(account, in: model)
        case "doNotDisturb.set":
            let mode = params["mode"] as? String ?? ""
            switch mode {
            case "off": model.setDoNotDisturb(nil)
            case "one_hour": model.setDoNotDisturb(.oneHour)
            case "until_morning": model.setDoNotDisturb(.untilMorning)
            case "on": model.setDoNotDisturb(.untilOff)
            default: throw ControlError("bad_request", "mode phải là off, one_hour, until_morning hoặc on.")
            }
            return status(model)
        case "notifications.search":
            try checkUnlocked(model)
            return searchNotifications(params, in: model)
        case "notifications.markRead":
            let hidden = model.settings.controlHiddenAccounts
            if let account = params["account"], !(account is NSNull) {
                let account = try resolve(account, in: model)
                model.inbox.markRead(account: account.id)
            } else if let ids = params["ids"] as? [NSNumber], !ids.isEmpty {
                var allowed = Set(ids.map(\.int64Value))
                if !hidden.isEmpty {
                    let visible = model.inbox.list(search: "", unreadOnly: false, limit: 5000).filter { !hidden.contains($0.accountID) }
                    allowed.formIntersection(visible.map(\.id))
                }
                for id in allowed { model.inbox.markRead(id: id) }
            } else if hidden.isEmpty {
                model.inbox.markAllRead()
            } else {
                for account in visibleAccounts(model) { model.inbox.markRead(account: account.id) }
            }
            model.refreshInbox()
            return ["inboxUnread": model.inboxUnread]
        case "conversations.list":
            let account = try resolve(params["account"], in: model)
            let session = try await prepare(account, in: model)
            let limit = min(max((params["limit"] as? NSNumber)?.intValue ?? 30, 1), 200)
            let result = try await exclusive(account) {
                try await session.keepingRendering {
                    try await Messaging.run(.list, service: account.service.id,
                                            args: ["limit": limit, "unreadOnly": params["unreadOnly"] as? Bool ?? false, "wait": true],
                                            in: session.webView)
                }
            }
            return ["account": account.name, "conversations": result["conversations"] ?? [], "note": Self.listNote]
        case "messages.read":
            let account = try resolve(params["account"], in: model)
            let session = try await prepare(account, in: model)
            let limit = min(max((params["limit"] as? NSNumber)?.intValue ?? 20, 1), 200)
            let conversation = (params["conversation"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let result = try await exclusive(account) {
                try await session.keepingRendering {
                    if !conversation.isEmpty {
                        _ = try await Messaging.run(.open, service: account.service.id,
                                                    args: ["id": conversation, "name": conversation], in: session.webView)
                    }
                    return try await Messaging.run(.read, service: account.service.id, args: ["limit": limit], in: session.webView)
                }
            }
            model.log.write("control.read", ["account": account.id.uuidString, "messages": (result["messages"] as? [Any])?.count ?? 0])
            return ["account": account.name, "conversation": result["conversation"] ?? NSNull(), "messages": result["messages"] ?? []]
        case "messages.send":
            let account = try resolve(params["account"], in: model)
            let text = (params["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw ControlError("bad_request", "Nội dung tin nhắn đang trống.") }
            guard text.count <= 4000 else { throw ControlError("bad_request", "Tin nhắn dài quá 4000 ký tự.") }
            let conversation = (params["conversation"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !conversation.isEmpty else { throw ControlError("bad_request", "Thiếu hội thoại cần gửi tới.") }
            let session = try await prepare(account, in: model)
            return try await exclusive(account) {
                try await session.keepingRendering {
                    try await send(text, to: conversation, account: account, session: session, model: model)
                }
            }
        case "debug.messaging":
            // Runs one raw page operation (compose/clear included) without the confirmation; development only.
            guard UserDefaults.standard.bool(forKey: "debugControlEval") else { throw ControlError("unknown_method", method) }
            let account = try resolve(params["account"], in: model)
            let session = try await prepare(account, in: model)
            guard let op = Messaging.Op(rawValue: params["op"] as? String ?? ""), op != .submit else {
                throw ControlError("bad_request", "op không hợp lệ.")
            }
            return try await session.keepingRendering {
                try await Messaging.run(op, service: account.service.id, args: params["args"] as? [String: Any] ?? [:], in: session.webView)
            }
        case "debug.eval":
            // Development aid only, off unless `defaults write vn.chatdock.ChatDock debugControlEval -bool YES`.
            guard UserDefaults.standard.bool(forKey: "debugControlEval") else { throw ControlError("unknown_method", method) }
            let account = try resolve(params["account"], in: model)
            guard let session = model.session(for: account.id) else { throw ControlError("asleep", "\(account.name) đang ngủ.") }
            let world: WKContentWorld = params["world"] as? String == "page" ? .page : .defaultClient
            let result = try await session.keepingRendering {
                try await session.webView.callAsyncJavaScript(params["js"] as? String ?? "", arguments: [:], in: nil, contentWorld: world)
            }
            return ["result": Self.jsonSafe(result)]
        default:
            throw ControlError("unknown_method", "Không có lệnh \(method).")
        }
    }

    // MARK: Messaging

    static let listNote = "Chỉ gồm các hội thoại đang hiện trong danh sách gần đây của trang."

    private var busy = Set<UUID>()

    /// One page operation per account at a time: two of them would fight over the open conversation.
    private func exclusive<T>(_ account: Account, _ body: () async throws -> T) async throws -> T {
        guard !busy.contains(account.id) else {
            throw ControlError("busy", "\(account.name) đang thực hiện một thao tác khác, thử lại sau.")
        }
        busy.insert(account.id)
        defer { busy.remove(account.id) }
        return try await body()
    }

    /// The account's page, woken and loaded if it was asleep.
    private func prepare(_ account: Account, in model: AppModel) async throws -> WebSession {
        try checkUnlocked(model)
        guard Messaging.supports(account.service.id) else {
            throw ControlError("unsupported", "\(account.service.name) chưa hỗ trợ đọc/gửi tin (chỉ Zalo, Telegram, Messenger, WhatsApp).")
        }
        if model.session(for: account.id) == nil {
            model.wake(account.id)
            model.log.write("control.wake", ["account": account.id.uuidString])
        }
        let deadline = Date().addingTimeInterval(30)
        while model.loading.contains(account.id), Date() < deadline {
            try await Task.sleep(for: .milliseconds(300))
        }
        guard let session = model.session(for: account.id) else { throw ControlError("asleep", "Không đánh thức được \(account.name).") }
        return session
    }

    private func send(_ text: String, to conversation: String, account: Account, session: WebSession, model: AppModel) async throws -> [String: Any] {
        let service = account.service.id
        let opened = try await Messaging.run(.open, service: service, args: ["id": conversation, "name": conversation], in: session.webView)
        guard let target = opened["conversation"] as? [String: Any], let id = target["id"], let name = target["name"] as? String else {
            throw ControlError("open_failed", "Không mở được hội thoại.")
        }
        model.log.write("control.send.ask", ["account": account.id.uuidString, "length": text.count])
        let approved = await SendConfirmation.ask(.init(
            accountName: account.name, serviceName: account.service.name, conversation: name, text: text
        ))
        guard approved else {
            model.log.write("control.send.cancelled", ["account": account.id.uuidString])
            return ["sent": false, "account": account.name, "conversation": target, "reason": "Người dùng đã huỷ hoặc không xác nhận trong 2 phút."]
        }
        // The user may have switched conversations in the page while the dialog was open.
        _ = try await Messaging.run(.open, service: service, args: ["id": id, "name": name], in: session.webView)
        do {
            _ = try await Messaging.run(.compose, service: service, args: ["text": text, "expectId": id], in: session.webView)
            let result = try await Messaging.run(.submit, service: service, args: ["expectId": id], in: session.webView)
            model.log.write("control.send.done", ["account": account.id.uuidString, "via": result["via"] as? String ?? ""])
            return ["sent": true, "account": account.name, "conversation": target]
        } catch {
            _ = try? await Messaging.run(.clear, service: service, in: session.webView)
            model.log.write("control.send.failed", ["account": account.id.uuidString, "error": (error as? ControlError)?.code ?? "error"])
            throw error
        }
    }

    // MARK: Pieces

    private func status(_ model: AppModel) -> [String: Any] {
        let visible = visibleAccounts(model)
        var result: [String: Any] = [
            "version": Bundle.main.shortVersion,
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            "locked": model.locked,
            "doNotDisturb": model.settings.doNotDisturb,
            "quietHoursNow": model.quietNow,
            "totalUnread": visible.filter { $0.showBadge && !model.focusHidden.contains($0.id) }.reduce(0) { $0 + (model.unread[$1.id] ?? 0) },
            "inboxUnread": model.inboxUnread,
            "accounts": visible.count,
            "awakeAccounts": visible.filter { model.awake.contains($0.id) }.count,
            "permissions": [
                "readMessages": model.settings.controlReadMessages,
                "sendMessages": model.settings.controlSendMessages,
                "manageApp": model.settings.controlManageApp,
            ],
            "focusSchedulesActive": model.activeFocusSchedules.map(\.name),
            "hiddenByFocus": model.focusHidden.count,
        ]
        if let until = model.settings.doNotDisturbUntil { result["doNotDisturbUntil"] = Self.iso(until) }
        if let selected = model.selectedAccount, visible.contains(where: { $0.id == selected.id }) { result["selectedAccount"] = selected.name }
        return result
    }

    private func describe(_ account: Account, in model: AppModel) -> [String: Any] {
        var result: [String: Any] = [
            "id": account.id.uuidString,
            "name": account.name,
            "service": account.service.id,
            "serviceName": account.service.name,
            "awake": model.awake.contains(account.id),
            "loading": model.loading.contains(account.id),
            "unread": model.unread[account.id] ?? 0,
            "selected": model.selectedID == account.id,
            "sleepPolicy": account.sleepPolicy.rawValue,
            "notificationsEnabled": account.notificationsEnabled,
            "hiddenByFocus": model.focusHidden.contains(account.id),
            "messaging": Messaging.supports(account.service.id),
        ]
        if let workspace = model.workspace(account.workspaceID) { result["workspace"] = workspace.name }
        return result
    }

    private func searchNotifications(_ params: [String: Any], in model: AppModel) -> [[String: Any]] {
        let limit = min(max((params["limit"] as? NSNumber)?.intValue ?? 20, 1), 200)
        let accountID = (try? resolve(params["account"], in: model))?.id
        let entries = model.inbox.list(
            search: params["query"] as? String ?? "",
            unreadOnly: params["unreadOnly"] as? Bool ?? false,
            limit: accountID == nil && model.settings.controlHiddenAccounts.isEmpty ? limit : 2000
        )
        let names = Dictionary(model.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let hidden = model.settings.controlHiddenAccounts
        return entries
            .filter { !hidden.contains($0.accountID) && (accountID == nil || $0.accountID == accountID) }
            .prefix(limit)
            .map { entry in
                [
                    "id": entry.id,
                    "account": names[entry.accountID] ?? entry.accountID.uuidString,
                    "accountId": entry.accountID.uuidString,
                    "service": entry.serviceID,
                    "time": Self.iso(entry.time),
                    "title": entry.title,
                    "body": entry.body,
                    "read": entry.isRead,
                ]
            }
    }

    private func checkUnlocked(_ model: AppModel) throws {
        if model.locked { throw ControlError("locked", "ChatDock đang khoá. Mở khoá app rồi thử lại.") }
    }

    /// An account by id (or its first 8 characters) or by name, ignoring case and accents.
    func resolve(_ value: Any?, in model: AppModel) throws -> Account {
        guard let raw = (value as? String)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            throw ControlError("bad_request", "Thiếu tài khoản (tên hoặc id).")
        }
        let accounts = visibleAccounts(model)
        if let account = Self.match(raw, in: accounts) { return account }
        let names = accounts.map(\.name).joined(separator: ", ")
        throw ControlError("not_found", "Không có tài khoản \"\(raw)\". Các tài khoản: \(names).")
    }

    nonisolated static func match(_ raw: String, in accounts: [Account]) -> Account? {
        let upper = raw.uppercased()
        if let exact = accounts.first(where: { $0.id.uuidString == upper }) { return exact }
        if upper.count >= 8, let prefixed = accounts.filter({ $0.id.uuidString.hasPrefix(upper) }).onlyElement { return prefixed }
        let folded = InboxStore.fold(raw)
        if let named = accounts.filter({ InboxStore.fold($0.name) == folded }).onlyElement { return named }
        if let partial = accounts.filter({ InboxStore.fold($0.name).contains(folded) }).onlyElement { return partial }
        return accounts.filter { InboxStore.fold($0.service.name) == folded }.onlyElement
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    /// WebKit returns NSNumber/NSString/NSArray/NSDictionary/NSNull; anything else becomes text.
    static func jsonSafe(_ value: Any?) -> Any {
        guard let value else { return NSNull() }
        if value is NSNull || value is String || value is NSNumber { return value }
        if let array = value as? [Any] { return array.map { jsonSafe($0) } }
        if let dictionary = value as? [String: Any] { return dictionary.mapValues { jsonSafe($0) } }
        return String(describing: value)
    }
}

extension Array {
    /// The element when there is exactly one.
    var onlyElement: Element? { count == 1 ? first : nil }
}
