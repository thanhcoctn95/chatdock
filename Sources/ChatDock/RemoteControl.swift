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
        // chatdock-mcp polls for new messages every few seconds; only deliveries are worth noting.
        let polling = method == "channel.next"
        if !polling { model.log.write("control", ["method": method]) }
        let account = (params["account"] as? String).flatMap { Self.match($0, in: visibleAccounts(model)) }
        let action = Self.methods[method]?.label ?? method
        do {
            if let error = Self.permissionError(method, model.settings) { throw error }
            let started = Date()
            let result = try await perform(method, params, model)
            // Long polls wait on purpose; their time says nothing about speed.
            if !polling { model.performance.timing("control.\(method)", account: account?.id, seconds: Date().timeIntervalSince(started)) }
            if polling {
                let events = (result as? [String: Any])?["events"] as? [[String: Any]] ?? []
                if !events.isEmpty {
                    model.log.write("control.channel", ["events": events.count])
                    model.recordControl(ControlActivity(
                        action: action, account: Self.distinct(events, "account"), detail: Self.distinct(events, "conversation"),
                        outcome: Self.outcome(method, result), ok: true
                    ))
                }
            } else {
                model.recordControl(ControlActivity(
                    action: action, account: account?.name, detail: Self.conversationName(result), outcome: Self.outcome(method, result), ok: true
                ))
            }
            return result
        } catch {
            let message = (error as? ControlError)?.message ?? error.localizedDescription
            if !polling {
                model.recordControl(ControlActivity(action: action, account: account?.name, detail: nil, outcome: message, ok: false))
            }
            throw error
        }
    }

    // MARK: Methods and permissions

    enum Permission { case read, send, manage }

    /// Every method with its name in the activity list and the permission it needs (none: always allowed).
    nonisolated static let methods: [String: (label: String, permission: Permission?)] = [
        "status": ("Xem trạng thái", nil),
        "accounts.list": ("Xem danh sách tài khoản", nil),
        "account.open": ("Mở tài khoản", .manage),
        "account.wake": ("Đánh thức tài khoản", .manage),
        "account.sleep": ("Cho tài khoản ngủ", .manage),
        "account.reload": ("Tải lại tài khoản", .manage),
        "doNotDisturb.set": ("Đổi Không làm phiền", .manage),
        "notifications.search": ("Tìm thông báo", .read),
        "notifications.markRead": ("Đánh dấu thông báo đã đọc", .manage),
        "conversations.list": ("Xem danh sách hội thoại", .read),
        "messages.read": ("Đọc tin nhắn", .read),
        "messages.send": ("Gửi tin nhắn", .send),
        "channel.next": ("Nhận tin mới", .read),
        "performance.report": ("Xem hiệu năng", nil),
    ]

    nonisolated static func permissionError(_ method: String, _ settings: AppSettings) -> ControlError? {
        guard settings.allowControl else {
            return ControlError("forbidden", "Bạn đã tắt “Cho phép trình AI điều khiển ChatDock” (Cài đặt › Trình AI (MCP)).")
        }
        switch methods[method]?.permission {
        case .read where !settings.controlReadMessages:
            return ControlError("forbidden", "Bạn đã tắt quyền đọc tin nhắn và thông báo cho trình AI (ChatDock › Cài đặt › Trình AI (MCP)).")
        case .send where !settings.controlSendMessages:
            return ControlError("forbidden", "Bạn đã tắt quyền gửi tin nhắn cho trình AI (ChatDock › Cài đặt › Trình AI (MCP)).")
        case .manage where !settings.controlManageApp:
            return ControlError("forbidden", "Bạn đã tắt quyền điều khiển ChatDock (mở, ngủ, tải lại tài khoản, Không làm phiền) cho trình AI.")
        default:
            if method == "channel.next", !settings.channelEnabled {
                return ControlError("channel_off", "Chưa bật “Cho trình AI nhận tin mới của các hội thoại dưới đây” (ChatDock › Cài đặt › Trình AI (MCP) › Tin mới cho trình AI).")
            }
            return nil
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

    private static func conversationName(_ result: Any) -> String? {
        ((result as? [String: Any])?["conversation"] as? [String: Any])?["name"] as? String
    }

    /// The different values of `key` in order, for the activity list.
    nonisolated static func distinct(_ events: [[String: Any]], _ key: String) -> String? {
        var seen: [String] = []
        for case let value as String in events.map({ $0[key] }) where !seen.contains(value) { seen.append(value) }
        return seen.isEmpty ? nil : seen.joined(separator: ", ")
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
        case "channel.next": return "\((object?["events"] as? [Any])?.count ?? 0) tin"
        default: return "Xong"
        }
    }

    // MARK: Perform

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
            if let session = model.session(for: account.id), session.isBusy || session.isControlled {
                throw ControlError("busy", "\(account.name) đang gọi, đang tải tệp hoặc đang có thao tác khác nên không cho ngủ.")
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
            return try searchNotifications(params, in: model)
        case "notifications.markRead":
            markRead(try Self.markReadTarget(params) { try resolve($0, in: model) }, in: model)
            return ["inboxUnread": inboxUnread(model)]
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
            guard result["ready"] as? Bool != false else {
                throw ControlError("not_ready", "Trang \(account.name) chưa hiện danh sách hội thoại (đang tải hoặc chưa đăng nhập).")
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
        case "channel.next":
            return try await channelNext(params, model)
        case "performance.report":
            let hours = min(max((params["hours"] as? NSNumber)?.intValue ?? 24, 1), 168)
            let report = await model.performance.report(hours: hours)
            let accounts = Dictionary(model.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return report.json(hours: hours, hidden: model.settings.controlHiddenAccounts) { id in
                accounts[id].map { (name: $0.name, service: $0.service.name) }
            }
        case "messages.send":
            let account = try resolve(params["account"], in: model)
            let text = (params["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw ControlError("bad_request", "Nội dung tin nhắn đang trống.") }
            guard text.count <= 4000 else { throw ControlError("bad_request", "Tin nhắn dài quá 4000 ký tự.") }
            guard text.split(separator: "\n", omittingEmptySubsequences: false).count <= 200 else {
                throw ControlError("bad_request", "Tin nhắn dài quá 200 dòng.")
            }
            let conversation = (params["conversation"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !conversation.isEmpty else { throw ControlError("bad_request", "Thiếu hội thoại cần gửi tới.") }
            let session = try await prepare(account, in: model)
            return try await exclusive(account) {
                try await session.keepingRendering {
                    try await send(text, to: conversation, account: account, session: session, model: model)
                }
            }
        default:
            throw ControlError("unknown_method", "Không có lệnh \(method).")
        }
    }

    // MARK: Notifications

    enum MarkReadTarget: Equatable {
        case all
        case account(UUID)
        case ids(Set<Int64>)
    }

    /// `account` wins, then `ids` (an empty list marks nothing), and neither means everything visible.
    nonisolated static func markReadTarget(_ params: [String: Any], resolve: (Any) throws -> Account) throws -> MarkReadTarget {
        if let account = params["account"], !(account is NSNull) {
            return .account(try resolve(account).id)
        }
        guard let raw = params["ids"], !(raw is NSNull) else { return .all }
        guard let list = raw as? [Any] else { throw ControlError("bad_request", "ids phải là danh sách số.") }
        var ids = Set<Int64>()
        for value in list {
            if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                ids.insert(number.int64Value)
            } else if let text = value as? String, let number = Int64(text) {
                ids.insert(number)
            } else {
                throw ControlError("bad_request", "ids phải là danh sách số.")
            }
        }
        return .ids(ids)
    }

    private func markRead(_ target: MarkReadTarget, in model: AppModel) {
        let hidden = model.settings.controlHiddenAccounts
        switch target {
        case .account(let id):
            model.inbox.markRead(account: id)
        case .ids(var ids):
            guard !ids.isEmpty else { return }
            if !hidden.isEmpty {
                let visible = model.inbox.list(search: "", unreadOnly: false, limit: 5000).filter { !hidden.contains($0.accountID) }
                ids.formIntersection(visible.map(\.id))
            }
            for id in ids { model.inbox.markRead(id: id) }
        case .all:
            if hidden.isEmpty {
                model.inbox.markAllRead()
            } else {
                for account in visibleAccounts(model) { model.inbox.markRead(account: account.id) }
            }
        }
        model.refreshInbox()
    }

    /// Unread inbox entries of the accounts AI assistants may see.
    private func inboxUnread(_ model: AppModel) -> Int {
        let hidden = model.settings.controlHiddenAccounts
        guard !hidden.isEmpty else { return model.inboxUnread }
        return model.inbox.list(search: "", unreadOnly: true, limit: 10000).filter { !hidden.contains($0.accountID) }.count
    }

    private func searchNotifications(_ params: [String: Any], in model: AppModel) throws -> [[String: Any]] {
        let limit = min(max((params["limit"] as? NSNumber)?.intValue ?? 20, 1), 200)
        var accountID: UUID?
        if let account = params["account"], !(account is NSNull), !((account as? String) ?? "x").trimmingCharacters(in: .whitespaces).isEmpty {
            accountID = try resolve(account, in: model).id
        }
        let hidden = model.settings.controlHiddenAccounts
        let entries = model.inbox.list(
            search: params["query"] as? String ?? "",
            unreadOnly: params["unreadOnly"] as? Bool ?? false,
            limit: accountID == nil && hidden.isEmpty ? limit : 2000
        )
        let names = Dictionary(model.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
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

    // MARK: Channel

    /// New notifications of the chosen conversations since `after`, read from the inbox so nothing is
    /// marked read in the service. Waits up to `wait` seconds for one to arrive. Without `after` it
    /// only returns the current cursor, so a new session starts with messages that come next.
    private func channelNext(_ params: [String: Any], _ model: AppModel) async throws -> [String: Any] {
        func reply(_ cursor: Int64, _ events: [[String: Any]] = []) -> [String: Any] {
            ["cursor": cursor, "events": events, "batchSeconds": max(0, model.settings.channelBatchSeconds), "locked": model.locked]
        }
        let latest = model.inbox.latestID()
        guard let after = (params["after"] as? NSNumber)?.int64Value else { return reply(latest) }
        // A cursor past the newest id means the inbox file was replaced. One from before the feature was
        // last allowed would hand over what arrived while it was off.
        var cursor = max(min(after, latest), min(model.channelFloor, latest))
        let deadline = Date().addingTimeInterval(min(max((params["wait"] as? NSNumber)?.doubleValue ?? 25, 0), 50))
        while true {
            try Task.checkCancellation()
            if let error = Self.permissionError("channel.next", model.settings) { throw error }
            // Held while locked: the cursor stays put, so the messages arrive after unlocking.
            if !model.locked {
                let entries = model.inbox.entries(after: cursor, limit: 200)
                if let last = entries.last { cursor = last.id }
                let events = Self.channelEvents(entries, rules: model.settings.channelRules, accounts: visibleAccounts(model))
                if !events.isEmpty { return reply(cursor, events) }
                if entries.count == 200 {
                    await Task.yield()
                    continue
                }
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return reply(cursor) }
            // Woken by new inbox entries or unlocking; the cap re-checks the settings now and then.
            await waitForInbox(upTo: min(remaining, 5))
        }
    }

    private var inboxWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    /// Wakes every channel.next that is waiting: the inbox got entries or the app was unlocked.
    func inboxChanged() {
        let waiters = inboxWaiters
        inboxWaiters = [:]
        for waiter in waiters.values { waiter.resume() }
    }

    private func waitForInbox(upTo seconds: TimeInterval) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                inboxWaiters[id] = continuation
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    self?.inboxWaiters.removeValue(forKey: id)?.resume()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.inboxWaiters.removeValue(forKey: id)?.resume() }
        }
    }

    /// The entries that belong to a chosen conversation of an account AI assistants may see.
    nonisolated static func channelEvents(_ entries: [InboxEntry], rules: [ChannelRule], accounts: [Account]) -> [[String: Any]] {
        let byID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Folded once per call and per entry: a page can hold 200 entries for many rules.
        let keyed = rules.map { (rule: $0, key: ChannelRule.key($0.conversation)) }.filter { !$0.key.isEmpty }
        return entries.compactMap { entry in
            guard let account = byID[entry.accountID] else { return nil }
            let candidates = keyed.filter { $0.rule.accountID == entry.accountID }
            guard !candidates.isEmpty else { return nil }
            let title = ChannelRule.key(entry.title)
            guard let rule = candidates.first(where: { $0.key == title })?.rule else { return nil }
            return [
                "id": entry.id,
                "rule": rule.id.uuidString,
                "account": account.name,
                "accountId": account.id.uuidString,
                "service": account.service.id,
                "conversation": entry.title,
                "text": entry.body,
                "time": iso(entry.time),
            ]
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
        guard account.service.supportsMessaging else {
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
        // Settings, the account or its page may have changed while the dialog was open.
        if let error = Self.permissionError("messages.send", model.settings) { throw error }
        guard visibleAccounts(model).contains(where: { $0.id == account.id }), model.session(for: account.id) === session else {
            throw ControlError("asleep", "\(account.name) đã bị ẩn, cho ngủ hoặc xoá trong lúc chờ xác nhận nên tin chưa được gửi.")
        }
        try checkUnlocked(model)
        // The user may have switched conversations in the page while the dialog was open.
        _ = try await Messaging.run(.open, service: service, args: ["id": id, "name": name], in: session.webView)
        do {
            _ = try await Messaging.run(.compose, service: service, args: ["text": text, "expectId": id], in: session.webView)
            let result = try await Messaging.run(.submit, service: service, args: ["expectId": id], in: session.webView)
            model.log.write("control.send.done", ["account": account.id.uuidString, "via": result["via"] as? String ?? ""])
            return ["sent": true, "account": account.name, "conversation": target]
        } catch {
            // Only the target's composer: the user may be typing in another conversation by now.
            _ = try? await Messaging.run(.clear, service: service, args: ["expectId": id], in: session.webView)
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
            "inboxUnread": inboxUnread(model),
            "accounts": visible.count,
            "awakeAccounts": visible.filter { model.awake.contains($0.id) }.count,
            "permissions": [
                "readMessages": model.settings.controlReadMessages,
                "sendMessages": model.settings.controlSendMessages,
                "manageApp": model.settings.controlManageApp,
            ],
            "channel": [
                "enabled": Self.permissionError("channel.next", model.settings) == nil,
                "conversations": model.settings.channelRules.filter { rule in visible.contains { $0.id == rule.accountID } }.count,
            ],
            "focusSchedulesActive": model.activeFocusSchedules.map(\.name),
            "hiddenByFocus": visible.filter { model.focusHidden.contains($0.id) }.count,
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
            "messaging": account.service.supportsMessaging,
        ]
        if let workspace = model.workspace(account.workspaceID) { result["workspace"] = workspace.name }
        return result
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

    nonisolated static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
}

extension Array {
    /// The element when there is exactly one.
    var onlyElement: Element? { count == 1 ? first : nil }
}
