import AppKit
import Carbon.HIToolbox
import Network

// MARK: Do not disturb

enum DoNotDisturbPreset: String, CaseIterable, Identifiable {
    case oneHour, untilMorning, untilOff

    var id: String { rawValue }

    var label: String {
        switch self {
        case .oneHour: "Trong 1 giờ"
        case .untilMorning: "Đến 8:00 sáng"
        case .untilOff: "Cho tới khi tắt"
        }
    }

    /// nil = until turned off.
    func endDate(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .oneHour:
            return now.addingTimeInterval(3600)
        case .untilMorning:
            guard let morning = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now) else { return nil }
            return morning > now ? morning : calendar.date(byAdding: .day, value: 1, to: morning)
        case .untilOff:
            return nil
        }
    }

    /// "Đến 15:30" or "Đến 08:00 ngày mai".
    static func describe(until date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: date)
        if calendar.isDate(date, inSameDayAs: now) { return "Đến \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Đến \(time) ngày mai"
        }
        formatter.dateFormat = "HH:mm dd/MM"
        return "Đến \(formatter.string(from: date))"
    }
}

// MARK: Focus schedules

/// During its hours the listed accounts disappear from the sidebar, the Dock count and the menu
/// bar; their notifications are held and summed up when the schedule ends.
struct FocusSchedule: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = "Giờ làm việc"
    var enabled = true
    /// Minutes after midnight.
    var start = 8 * 60
    var end = 17 * 60 + 30
    /// Calendar weekdays (1 = Sunday … 7 = Saturday) on which the schedule begins.
    var days: Set<Int> = [2, 3, 4, 5, 6]
    var hiddenAccounts: Set<UUID> = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Giờ làm việc"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        start = try c.decodeIfPresent(Int.self, forKey: .start) ?? 8 * 60
        end = try c.decodeIfPresent(Int.self, forKey: .end) ?? 17 * 60 + 30
        days = try c.decodeIfPresent(Set<Int>.self, forKey: .days) ?? [2, 3, 4, 5, 6]
        hiddenAccounts = try c.decodeIfPresent(Set<UUID>.self, forKey: .hiddenAccounts) ?? []
    }

    func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        enabled && !hiddenAccounts.isEmpty
            && AppSettings.isQuiet(at: date, start: start, end: end, days: days, calendar: calendar)
    }

    static func hidden(by schedules: [FocusSchedule], at date: Date, calendar: Calendar = .current) -> Set<UUID> {
        schedules.filter { $0.isActive(at: date, calendar: calendar) }
            .reduce(into: Set<UUID>()) { $0.formUnion($1.hiddenAccounts) }
    }
}

// MARK: Shortcuts

/// Menu commands whose shortcut can be changed in Settings › Phím tắt. ⌘1…⌘9, ⌃⌘0…⌃⌘9 and the
/// standard macOS shortcuts stay fixed.
enum ShortcutAction: String, CaseIterable, Identifiable {
    case addAccount, editAccount, nextUnread, previousAccount, nextAccount
    case palette, toggleSidebar, inbox, doNotDisturb, lock, settings
    case reload, home, back, forward, find

    var id: String { rawValue }

    var title: String {
        switch self {
        case .addAccount: "Thêm dịch vụ"
        case .editAccount: "Cài đặt tài khoản đang mở"
        case .nextUnread: "Tài khoản có tin chưa đọc tiếp theo"
        case .previousAccount: "Tài khoản trước"
        case .nextAccount: "Tài khoản tiếp theo"
        case .palette: "Bảng lệnh"
        case .toggleSidebar: "Thu gọn/mở rộng thanh bên"
        case .inbox: "Hộp thư thông báo"
        case .doNotDisturb: "Bật/tắt Không làm phiền"
        case .lock: "Khoá ChatDock"
        case .settings: "Cài đặt"
        case .reload: "Tải lại trang"
        case .home: "Về trang chủ"
        case .back: "Quay lại"
        case .forward: "Tiến tới"
        case .find: "Tìm trong trang"
        }
    }

    var group: String {
        switch self {
        case .addAccount, .editAccount, .nextUnread, .previousAccount, .nextAccount: "Tài khoản"
        case .palette, .toggleSidebar, .inbox, .doNotDisturb, .lock, .settings: "Cửa sổ"
        case .reload, .home, .back, .forward, .find: "Trang"
        }
    }

    static let groups = ["Tài khoản", "Cửa sổ", "Trang"]

    var defaultCombo: HotKeyCombo {
        let command: NSEvent.ModifierFlags = .command
        switch self {
        case .addAccount: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_N), modifiers: command, key: "N")
        case .editAccount: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command, .option], key: "E")
        case .nextUnread: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_J), modifiers: command, key: "J")
        case .previousAccount: return HotKeyCombo(keyCode: UInt16(kVK_UpArrow), modifiers: [.command, .option], key: "↑")
        case .nextAccount: return HotKeyCombo(keyCode: UInt16(kVK_DownArrow), modifiers: [.command, .option], key: "↓")
        case .palette: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: command, key: "K")
        case .toggleSidebar: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_S), modifiers: [.command, .control], key: "S")
        case .inbox: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.command, .shift], key: "I")
        case .doNotDisturb: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.command, .shift], key: "D")
        case .lock: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_L), modifiers: [.command, .control], key: "L")
        case .settings: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_Comma), modifiers: command, key: ",")
        case .reload: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_R), modifiers: command, key: "R")
        case .home: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_H), modifiers: [.command, .shift], key: "H")
        case .back: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_LeftBracket), modifiers: command, key: "[")
        case .forward: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_RightBracket), modifiers: command, key: "]")
        case .find: return HotKeyCombo(keyCode: UInt16(kVK_ANSI_F), modifiers: command, key: "F")
        }
    }

    /// Shortcuts of the menus and of macOS that cannot be reassigned.
    static let reserved: [(HotKeyCombo, String)] = {
        var list: [(HotKeyCombo, String)] = []
        let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (number, code) in digits.enumerated() {
            if number > 0 {
                list.append((HotKeyCombo(keyCode: UInt16(code), modifiers: .command, key: "\(number)"), "Chuyển tới tài khoản \(number)"))
            }
            list.append((HotKeyCombo(keyCode: UInt16(code), modifiers: [.command, .control], key: "\(number)"),
                         number == 0 ? "Tất cả tài khoản" : "Chuyển tới nhóm \(number)"))
        }
        let fixed: [(Int, NSEvent.ModifierFlags, String, String)] = [
            (kVK_ANSI_Q, .command, "Q", "Thoát"), (kVK_ANSI_W, .command, "W", "Đóng cửa sổ"),
            (kVK_ANSI_H, .command, "H", "Ẩn ChatDock"), (kVK_ANSI_H, [.command, .option], "H", "Ẩn ứng dụng khác"),
            (kVK_ANSI_M, .command, "M", "Thu nhỏ cửa sổ"), (kVK_ANSI_C, .command, "C", "Sao chép"),
            (kVK_ANSI_V, .command, "V", "Dán"), (kVK_ANSI_X, .command, "X", "Cắt"), (kVK_ANSI_A, .command, "A", "Chọn tất cả"),
            (kVK_ANSI_Z, .command, "Z", "Hoàn tác"), (kVK_ANSI_Z, [.command, .shift], "Z", "Làm lại"),
            (kVK_ANSI_G, .command, "G", "Tìm tiếp"), (kVK_ANSI_G, [.command, .shift], "G", "Tìm trước"),
            (kVK_ANSI_Equal, .command, "=", "Phóng to"), (kVK_ANSI_Minus, .command, "-", "Thu nhỏ"),
            (kVK_ANSI_0, .command, "0", "Cỡ thật"), (kVK_ANSI_F, [.command, .control], "F", "Toàn màn hình"),
            (kVK_ANSI_Semicolon, .command, ";", "Kiểm tra chính tả"), (kVK_Space, [.command, .control], "Space", "Biểu tượng & Ký hiệu"),
        ]
        for (code, flags, key, name) in fixed {
            list.append((HotKeyCombo(keyCode: UInt16(code), modifiers: flags, key: key), name))
        }
        return list
    }()

    /// Name of whatever already uses `combo`, or nil when it is free for this action.
    static func conflict(_ combo: HotKeyCombo, for action: ShortcutAction, in settings: AppSettings) -> String? {
        if let reserved = reserved.first(where: { $0.0.sameKeys(as: combo) }) { return reserved.1 }
        for other in allCases where other != action {
            if let used = settings.shortcut(other), used.sameKeys(as: combo) { return other.title }
        }
        if let global = settings.globalHotKey, global.sameKeys(as: combo) { return "Hiện/ẩn ChatDock" }
        return nil
    }
}

extension HotKeyCombo {
    func sameKeys(as other: HotKeyCombo) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    /// NSMenuItem wants a character, not a key code.
    var menuKeyEquivalent: String {
        func function(_ value: Int) -> String { String(Character(UnicodeScalar(value)!)) }
        switch Int(keyCode) {
        case kVK_UpArrow: return function(NSUpArrowFunctionKey)
        case kVK_DownArrow: return function(NSDownArrowFunctionKey)
        case kVK_LeftArrow: return function(NSLeftArrowFunctionKey)
        case kVK_RightArrow: return function(NSRightArrowFunctionKey)
        case kVK_Space: return " "
        case kVK_Return: return "\r"
        case kVK_Tab: return "\t"
        default: break
        }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        if let index = functionKeys.firstIndex(of: Int(keyCode)) { return function(NSF1FunctionKey + index) }
        return key.lowercased()
    }
}

// MARK: Connection watch

enum ConnectionWatch {
    /// A page that had a live WebSocket and has had none for this long is reloaded.
    static let realtimeGrace: TimeInterval = 120
    /// At most one automatic reload per account in this time.
    static let reloadCooldown: TimeInterval = 600
    /// After an outage at least this long every background page is reloaded, not only failed ones.
    static let longOutage: TimeInterval = 60
    /// Gap between the pages reloaded when the network comes back: reloading a dozen pages at
    /// once right after the Mac wakes kept ChatDock frozen for up to a minute.
    static let reconnectSpacing: TimeInterval = 4
    /// A page whose load failed is retried this often while the network is up.
    static let failedRetry: TimeInterval = 120

    static func realtimeLost(hadSocket: Bool, openSockets: Int, closedSince: Date?, now: Date) -> Bool {
        guard hadSocket, openSockets == 0, let closedSince else { return false }
        return now.timeIntervalSince(closedSince) >= realtimeGrace
    }

    /// A page that usually keeps a WebSocket open and has opened none this long after loading is
    /// stuck (a splash screen whose scripts failed after a flaky reconnect).
    static let stuckGrace: TimeInterval = 90
    /// A page still without a socket after this many reloads in a row works without one (signed
    /// out, QR code, a service that moved its connection into a worker): the account stops being
    /// watched until a socket shows up again, instead of being reloaded after every launch.
    static let forgetAfterStuckReloads = 3

    /// Only the first stuck reload reuses the page's process: after the Mac sleeps, a process can
    /// come back unable to load the page however often it reloads, while a fresh one works.
    static func restartsProcess(attempt: Int) -> Bool { attempt >= 2 }

    /// Waits 90 s, then twice as long after each reload in a row (at most 10 minutes). `finishedAt`
    /// is when the page appeared if it never finished loading (a splash screen hung on a request).
    static func stuck(finishedAt: Date?, lastReload: Date, hadSocket: Bool, attempts: Int, now: Date) -> Bool {
        guard let finishedAt, !hadSocket else { return false }
        let wait = min(stuckGrace * pow(2, Double(attempts)), reloadCooldown)
        return now.timeIntervalSince(max(finishedAt, lastReload)) >= wait
    }

    static func mayReload(lastReload: Date, now: Date, cooldown: TimeInterval = reloadCooldown) -> Bool {
        now.timeIntervalSince(lastReload) >= cooldown
    }
}

/// Opens a TCP connection to an account's proxy to tell whether it still answers.
enum ProxyProbe {
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    static func reachable(host: String, port: Int, timeout: TimeInterval = 5) async -> Bool {
        let host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, (1...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "vn.chatdock.proxy-probe")
        let once = Once()
        return await withCheckedContinuation { continuation in
            let finish: @Sendable (Bool) -> Void = { ok in
                guard once.claim() else { return }
                connection.cancel()
                continuation.resume(returning: ok)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                // .waiting is NWConnection retrying after a refusal or with no route.
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
            connection.start(queue: queue)
        }
    }
}
