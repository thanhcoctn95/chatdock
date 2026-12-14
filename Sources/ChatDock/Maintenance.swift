import AppKit
import WebKit

/// Requests to well-known ad and analytics servers, blocked with a WebKit content rule list.
enum TrackerRules {
    /// Bump the suffix whenever `domains` changes: WebKit keeps compiled lists by identifier.
    static let identifier = "chatdock-trackers-1"
    /// Pages of these services break or show errors when their analytics calls fail.
    static let excludedServices: Set<String> = ["zalo", "zalo-oa", "youtube"]

    static let domains = [
        "google-analytics.com", "googletagmanager.com", "googleadservices.com", "googlesyndication.com",
        "doubleclick.net", "adservice.google.com", "scorecardresearch.com", "quantserve.com",
        "hotjar.com", "hotjar.io", "mixpanel.com", "amplitude.com", "segment.io", "cdn.segment.com",
        "fullstory.com", "mouseflow.com", "crazyegg.com", "clarity.ms", "bat.bing.com",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com", "adnxs.com", "rubiconproject.com",
        "pubmatic.com", "openx.net", "casalemedia.com", "moatads.com", "smartadserver.com",
        "amazon-adsystem.com", "ads-twitter.com", "analytics.twitter.com", "px.ads.linkedin.com",
        "analytics.tiktok.com", "mc.yandex.ru", "nr-data.net", "adroll.com", "demdex.net",
        "omtrdc.net", "chartbeat.com", "chartbeat.net", "heapanalytics.com", "branch.io",
    ]

    /// Only third-party loads are blocked, so a service's own pages never lose their own requests.
    static var json: String {
        let rules: [[String: Any]] = domains.map { domain in
            let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
            return [
                "trigger": ["url-filter": "^[^:]+://+([^:/]+\\.)?\(escaped)[:/]", "load-type": ["third-party"]],
                "action": ["type": "block"],
            ]
        }
        let data = (try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func applies(to account: Account, enabled: Bool) -> Bool {
        enabled && account.blockTrackers && !excludedServices.contains(account.serviceID)
    }

    @MainActor
    static func load(from custom: WKContentRuleListStore? = nil) async -> WKContentRuleList? {
        guard let store = custom ?? WKContentRuleListStore.default() else { return nil }
        let existing: WKContentRuleList? = await withCheckedContinuation { done in
            store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in done.resume(returning: list) }
        }
        if let existing { return existing }
        return await withCheckedContinuation { done in
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, _ in
                done.resume(returning: list)
            }
        }
    }
}

enum CacheTrimmer {
    /// Accounts whose cache gets cleared, taken in `order`, until the total fits under `limit`.
    static func plan(cache: [UUID: Int64], order: [UUID], limit: Int64) -> [UUID] {
        var total = cache.values.reduce(0, +)
        var result: [UUID] = []
        for id in order {
            guard total > limit else { break }
            guard let size = cache[id], size > 0 else { continue }
            result.append(id)
            total -= size
        }
        return result
    }
}

enum AwakeLimit {
    struct Candidate {
        let id: UUID
        let lastActive: Date
        /// False for the open account, Always-awake accounts and ones on a call or downloading.
        let canSleep: Bool
    }

    /// Background accounts to put to sleep, unused longest first. Accounts that cannot sleep still
    /// count, so at times more than `limit` stay awake.
    static func toSleep(_ awake: [Candidate], limit: Int) -> [UUID] {
        guard limit > 0, awake.count > limit else { return [] }
        return awake.filter(\.canSleep)
            .sorted { $0.lastActive < $1.lastActive }
            .prefix(awake.count - limit)
            .map(\.id)
    }
}

/// A script WebKit cached half-downloaded breaks its page on every load: the cache keeps serving
/// the cut-off copy, so the page stays blank until the account's cache is cleared.
enum CacheRepair {
    /// At most one repair per account in this time, so a site that really ships a broken script
    /// does not get its cache cleared on every load.
    static let cooldown: TimeInterval = 6 * 3600

    /// A cut-off script fails to parse with whichever error matches where it was cut ("Unexpected
    /// end of script", "Multiline comment was not closed properly"…), so any parse error of a
    /// script from the service's own domains counts. `source` is "host/path" from the page shim.
    /// JSON.parse and RegExp throw SyntaxError too, at run time, for bad data rather than a bad file.
    static func isBrokenScript(message: String, source: String, domains: [String]) -> Bool {
        guard message.hasPrefix("SyntaxError"), !message.contains("JSON Parse error"),
              !message.contains("Invalid regular expression"),
              let host = source.split(separator: "/").first else { return false }
        return WebSession.host(String(host).split(separator: ":").first.map(String.init) ?? "", belongsTo: domains)
    }

    static func mayRepair(last: Date?, now: Date) -> Bool {
        last.map { now.timeIntervalSince($0) >= cooldown } ?? true
    }
}

/// Chat pages left open for days only grow (WhatsApp from 1.3 to 2.2 GB in four days, Meta Business
/// Suite once to 18 GB in half an hour), so a page nobody is looking at is reloaded in a fresh
/// process when it holds too much. A reload keeps the sign-in.
enum MemoryGuard {
    enum Action: Equatable { case none, limit, refresh }

    struct Limits {
        /// Past this a page is running away and is reloaded as soon as nobody looks at it.
        var limit: UInt64 = 3 << 30
        /// A page loaded this long ago that has grown past `refreshSize` is refreshed.
        var refreshAge: TimeInterval = 12 * 3600
        var refreshSize: UInt64 = 1536 << 20
        /// How long the page must have gone unseen before a refresh, so nobody is reading or typing.
        var refreshIdle: TimeInterval = 30 * 60
        /// At most one memory reload per page in this time, in case a page grows straight back.
        var cooldown: TimeInterval = 30 * 60

        /// `-debugMemoryLimitMB`, `-debugRefreshSizeMB` and `-debugRefreshAgeSeconds` shrink the
        /// limits to try them on a throwaway profile.
        static var current: Limits {
            var limits = Limits()
            let defaults = UserDefaults.standard
            if defaults.integer(forKey: "debugMemoryLimitMB") > 0 {
                limits.limit = UInt64(defaults.integer(forKey: "debugMemoryLimitMB")) << 20
            }
            if defaults.integer(forKey: "debugRefreshSizeMB") > 0 {
                limits.refreshSize = UInt64(defaults.integer(forKey: "debugRefreshSizeMB")) << 20
            }
            if defaults.double(forKey: "debugRefreshAgeSeconds") > 0 {
                limits.refreshAge = defaults.double(forKey: "debugRefreshAgeSeconds")
                limits.refreshIdle = min(limits.refreshIdle, limits.refreshAge)
                limits.cooldown = min(limits.cooldown, limits.refreshAge)
            }
            return limits
        }
    }

    static func action(footprint: UInt64, loadedAt: Date?, lastSeen: Date, lastReload: Date?, now: Date,
                       limits: Limits = Limits()) -> Action {
        if let lastReload, now.timeIntervalSince(lastReload) < limits.cooldown { return .none }
        if footprint >= limits.limit { return .limit }
        guard let loadedAt, now.timeIntervalSince(loadedAt) >= limits.refreshAge, footprint >= limits.refreshSize,
              now.timeIntervalSince(lastSeen) >= limits.refreshIdle else { return .none }
        return .refresh
    }
}

/// When a rising unread count stands in for a notification the page did not send.
enum UnreadRise {
    /// A page's own notification usually comes with the new count; wait this long for it.
    static let pageNotificationWait: TimeInterval = 6
    /// Counts reported this soon after a load are messages that were already unread.
    static let settleAfterLoad: TimeInterval = 30
    /// A count that drops and comes back within this time (a list being redrawn) is not new. Kept
    /// short: messages read on another device lower the count for good, and the next one is news.
    static let flickerWindow: TimeInterval = 20
    /// How long after a new document its first count is still what was unread before.
    static let firstCountWindow: TimeInterval = 120
}

enum SleepCheck {
    /// Left out: reloading Zalo in the background has not been shown to be safe for its session.
    static let excludedServices: Set<String> = ["zalo", "zalo-oa"]
    /// How long a sleeping account's page stays loaded to read its unread count.
    static let duration: TimeInterval = 40
    /// Gap between two checks, so only one account loads at a time.
    static let spacing: TimeInterval = 120

    static func eligible(_ account: Account) -> Bool {
        account.sleepPolicy == .smart && !excludedServices.contains(account.serviceID)
    }

    /// The account asleep longest, once it has slept at least `interval`.
    static func next(asleep: [(id: UUID, since: Date)], interval: TimeInterval, now: Date) -> UUID? {
        asleep.filter { now.timeIntervalSince($0.since) >= interval }.min { $0.since < $1.since }?.id
    }
}

/// Accounts, workspaces and settings in a file. Holds no cookies, proxy passwords or messages.
struct SettingsBackup: Codable {
    static let formatName = "chatdock-settings"
    static let currentVersion = 1
    static let maxFileSize = 5_000_000

    var format = SettingsBackup.formatName
    var version = SettingsBackup.currentVersion
    var appVersion: String
    var exportedAt: Date
    var accounts: [Account]
    var workspaces: [Workspace]
    var settings: AppSettings

    enum ImportError: LocalizedError {
        case tooLarge, notBackup, newerVersion

        var errorDescription: String? {
            switch self {
            case .tooLarge: "Tệp quá lớn để là tệp cài đặt ChatDock."
            case .notBackup: "Đây không phải tệp cài đặt xuất từ ChatDock, hoặc tệp đã bị hỏng."
            case .newerVersion: "Tệp được xuất từ phiên bản ChatDock mới hơn. Hãy cập nhật ChatDock rồi thử lại."
            }
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> SettingsBackup {
        guard data.count <= maxFileSize else { throw ImportError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(SettingsBackup.self, from: data), backup.format == formatName else {
            throw ImportError.notBackup
        }
        guard backup.version <= currentVersion else { throw ImportError.newerVersion }
        return backup
    }

    struct Plan {
        var accounts: [Account] = []
        var workspaces: [Workspace] = []
        /// Already in ChatDock (same account id); left as they are.
        var alreadyPresent = 0
        /// Unknown service or unusable web address.
        var invalid = 0
    }

    /// What importing adds. `reserved` are ids whose old data store may still exist on disk.
    func plan(existing: [Account], workspaces local: [Workspace], reserved: Set<UUID> = []) -> Plan {
        var plan = Plan()
        var knownWorkspaces = Set(local.map(\.id))
        for workspace in workspaces where !knownWorkspaces.contains(workspace.id) {
            var clean = workspace
            clean.name = String(clean.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            if clean.name.isEmpty { clean.name = "Nhóm" }
            if !Workspace.symbols.contains(clean.symbol) { clean.symbol = Workspace.symbols[0] }
            plan.workspaces.append(clean)
            knownWorkspaces.insert(clean.id)
        }
        let existingIDs = Set(existing.map(\.id))
        var taken = existingIDs.union(reserved)
        for account in accounts {
            if existingIDs.contains(account.id) { plan.alreadyPresent += 1; continue }
            guard var clean = Self.sanitize(account) else { plan.invalid += 1; continue }
            if taken.contains(clean.id) { clean.id = UUID() }
            taken.insert(clean.id)
            if let workspace = clean.workspaceID, !knownWorkspaces.contains(workspace) { clean.workspaceID = nil }
            plan.accounts.append(clean)
        }
        return plan
    }

    /// A hand-edited or damaged file must not smuggle in a non-web start page or absurd values.
    static func sanitize(_ account: Account) -> Account? {
        var clean = account
        guard ServiceCatalog.all.contains(where: { $0.id == clean.serviceID }) else { return nil }
        if clean.service.isCustom {
            guard let raw = clean.customURL, let url = URL(string: raw), WebSession.isWebScheme(url),
                  url.host?.isEmpty == false else { return nil }
        } else {
            clean.customURL = nil
        }
        if let home = clean.homeURL {
            let url = URL(string: home)
            if url == nil || !WebSession.isWebScheme(url!) || !url!.belongs(to: clean.allowedDomains) { clean.homeURL = nil }
        }
        clean.name = String(clean.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        if clean.name.isEmpty { clean.name = clean.service.isCustom ? (clean.defaultURL.host ?? "Trang web") : clean.service.name }
        clean.note = String(clean.note.prefix(500))
        clean.customCSS = String(clean.customCSS.prefix(20_000))
        clean.zoom = min(max(clean.zoom, 0.5), 2.5)
        if let proxy = clean.proxy, !proxy.isValid { clean.proxy = nil }
        let sounds = [NotificationSounds.standard, NotificationSounds.none] + NotificationSounds.system
        if !sounds.contains(clean.sound) { clean.sound = NotificationSounds.standard }
        clean.iconText = AccountIcons.clean(clean.iconText)
        // Pictures are not in the backup; a custom page fetches its own icon again.
        if clean.iconStyle == .image { clean.iconStyle = .service }
        clean.pageIconFetched = false
        clean.iconRevision = 0
        return clean
    }
}

struct BrowserApp: Identifiable, Hashable {
    let id: String
    let name: String
    let url: URL
}

enum BrowserChoice {
    /// Apps that open https links, ChatDock itself excluded.
    static func installed() -> [BrowserApp] {
        var seen = Set<String>()
        let own = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
            .compactMap { url -> BrowserApp? in
                guard let id = Bundle(url: url)?.bundleIdentifier, id != own, seen.insert(id).inserted else { return nil }
                return BrowserApp(id: id, name: url.deletingPathExtension().lastPathComponent, url: url)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Falls back to the default browser when the chosen one was removed.
    static func open(_ url: URL, with bundleID: String?) {
        if let bundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

enum DiagnosticsExport {
    /// The rotated log first, then the current one, under a `#` header.
    static func text(log: URL, header: [String]) -> String {
        var parts = header.map { "# " + $0 }
        for url in [log.appendingPathExtension("old"), log] {
            if let content = try? String(contentsOf: url, encoding: .utf8) {
                let trimmed = content.trimmingCharacters(in: .newlines)
                if !trimmed.isEmpty { parts.append(trimmed) }
            }
        }
        return parts.joined(separator: "\n") + "\n"
    }
}

struct VersionNote: Identifiable {
    let version: String
    let date: String
    let changes: [String]
    var id: String { version }
}

enum VersionHistory {
    /// Newest first. The first entry must match CFBundleShortVersionString.
    static let all: [VersionNote] = [
        VersionNote(version: "0.3.0", date: "07/12/2026", changes: [
            "Cài đặt mở thành cửa sổ riêng (⌘,), không che trang đang xem.",
            "Đổi biểu tượng từng tài khoản: logo dịch vụ, chữ hoặc emoji, ảnh tự chọn; trang tuỳ chỉnh tự lấy biểu tượng của trang (logo nhỏ có viền trong suốt được phóng cho vừa ô).",
            "Bấm liên kết tệp (tài liệu, nén, nhạc, phim…) tải thẳng trong app; danh sách Tải xuống tự hiện khi bắt đầu tải, chọn được thư mục lưu tệp.",
            "Giao diện sáng/tối cho ChatDock, nhấp nháy Dock khi có tin mới, tuỳ chọn ẩn số tin trên thanh menu, trạng thái quyền thông báo và nút gửi thông báo thử trong Cài đặt.",
            "Thoát app đóng hẳn các phiên đăng nhập để lần mở sau Zalo không báo đang mở ở tab khác.",
            "Zalo không còn kẹt ở hộp thoại \"đang mở Zalo trên một Tab khác\" hay màn \"Đang đăng nhập...\" khi cửa sổ ChatDock bị cửa sổ khác che, kể cả sau khi app bị tắt đột ngột.",
            "Messenger đếm lại đúng số hội thoại chưa đọc (trên Dock, thanh bên, thanh menu) sau khi Facebook đổi giao diện danh sách tin.",
            "Tự tải lại khi mất kết nối: trang lỗi được thử lại khi mạng có lại, trang mất kết nối trực tiếp (WebSocket) quá 2 phút được tải lại; proxy được kiểm tra mỗi phút, báo màu cam khi không kết nối được và tải lại trang khi proxy hoạt động trở lại.",
            "Không làm phiền nhanh: trong 1 giờ, đến 8:00 sáng hoặc cho tới khi tắt, từ thanh menu, menu chuột phải thanh bên, menu Cửa sổ và Cài đặt.",
            "Đổi hoặc xoá phím tắt của các lệnh trong Cài đặt › Phím tắt, có cảnh báo khi trùng phím.",
            "Chế độ Ngủ sâu cho tài khoản: chỉ tải khi mở, ngủ lại sau 1 phút chuyển đi.",
            "Lịch tập trung: ẩn các tài khoản đã chọn theo khung giờ và ngày trong tuần (khỏi thanh bên, Dock, thanh menu); thông báo trong giờ tập trung được gộp lại báo một lần khi hết giờ.",
            "Điều khiển bằng AI (MCP): trình AI bất kỳ (Claude, ChatGPT, Cursor, Codex, Droid…) xem tài khoản, bật Không làm phiền, tìm thông báo, đọc và gửi tin Zalo, Telegram, Messenger, WhatsApp; mỗi tin gửi đi đều cần bạn bấm Gửi trong hộp xác nhận. Bật, chọn quyền (đọc, gửi, điều khiển app) và tài khoản được dùng, xem hướng dẫn từng trình AI trong Cài đặt › Trình AI (MCP).",
            "Discord báo đúng tin chưa đọc: số tin nhắc tên và tin riêng, cùng chấm đỏ khi các server chỉ có tin mới không nhắc tên bạn.",
            "Thanh bên đổi được bố cục: nút lưới ở cuối thanh bên (hoặc Cài đặt › Chung, chuột phải vào thanh bên) chọn 1 đến 4 biểu tượng mỗi hàng, cỡ biểu tượng và có hiện tên hay không; kéo mép phải để đổi độ rộng, thanh bên mở rộng cũng kéo được. Kéo thả biểu tượng tài khoản để đổi thứ tự.",
            "Trang hiệu năng (Cài đặt › Hiệu năng): RAM, CPU của từng tài khoản và tiến trình WebKit dùng chung đo mỗi phút, lần giao diện bị treo, crash, trang bị dừng, lỗi tải trang, lỗi script, lần tự tải lại, thời gian mở app và tải trang; chỉ lưu trên máy, xuất được báo cáo, trình AI xem bằng công cụ get_performance_report.",
            "Trang kẹt ở màn chờ (ví dụ Messenger chỉ hiện logo Facebook) được tự tải lại sau 90 giây, rồi giãn dần; từ lần thứ hai (và khi bấm Tải lại trên trang đang kẹt) trang được mở lại trong tiến trình mới, sửa trường hợp mở máy sau khi khoá hay gập máy mà tải lại bao nhiêu cũng không lên; sau 3 lần mà trang vẫn không mở kết nối trực tiếp (trang vẫn dùng được, như TikTok) thì thôi theo dõi tài khoản đó cho tới khi có kết nối lại; trang bạn đang xem không bị tự tải lại.",
            "Trang trắng vì bộ nhớ đệm giữ một tệp script tải dở (từng gặp ở Discord) được tự sửa: xoá bộ nhớ đệm của tài khoản (không đăng xuất) và tải lại từ máy chủ, tối đa một lần mỗi 6 giờ.",
            "Trang bị treo (ví dụ Messenger khi mở video, do WebKit dựng khung xem video quá chậm) hiện thanh báo \"không phản hồi\" với nút Tải lại; Tải lại (⌘R) dừng hẳn trang treo rồi mở lại, và mỗi lần treo được ghi vào Cài đặt › Hiệu năng.",
            "Trang tuỳ chỉnh không tự hiện số tin chưa đọc (ví dụ Tammi) giờ có số trên thanh bên, Dock và thanh menu, đếm theo thông báo chưa đọc trong hộp thư; mở tài khoản hoặc đánh dấu đã đọc là hết.",
            "Trang chỉ tăng số tin chưa đọc mà không gửi thông báo (Messenger, TikTok, Discord… khi chưa bật thông báo bên trong dịch vụ) giờ vẫn có thông báo \"N tin nhắn mới\" và vào hộp thư; tin cũ hiện ra sau khi trang tải chậm không bị báo lại, nhiều tin liền nhau gộp thành một thông báo.",
            "Giữ RAM gọn: trang không ai xem mà dùng quá 3 GB được mở lại trong tiến trình mới (không đăng xuất); trang chạy liền 12 giờ và đã quá 1,5 GB được làm mới khi 30 phút không ai xem, mỗi lần một trang. Khi có mạng lại, các trang được tải lại cách nhau 4 giây, trang lỗi trước, trang vẫn còn kết nối thì để yên.",
            "Trang tải hỏng (mất mạng, sau khi mở máy) được thử lại trong tiến trình mới từ lần thứ hai; tự tải lại không cắt ngang cuộc gọi, tệp đang tải, cửa sổ đăng nhập hay trình AI đang thao tác.",
            "Tin mới cho trình AI: chọn các hội thoại cần theo dõi, mọi trình AI lấy tin mới của chúng bằng công cụ get_new_messages hoặc đăng ký tài nguyên chatdock://messages/new để được báo khi có tin; Claude Code còn tự hiện tin trong phiên đang mở (Channels). Không đánh dấu đã đọc bên dịch vụ.",
        ]),
        VersionNote(version: "0.2.0", date: "07/12/2026", changes: [
            "Cài đặt chia mục, trang Lưu trữ, biểu tượng thanh menu, giờ yên lặng và khoá app.",
            "Nhóm làm việc, proxy HTTP/SOCKS5 và chế độ WebRTC riêng từng tài khoản, phím tắt toàn cục, tìm trong trang.",
            "Màu, ghi chú, giao diện, đảo màu, CSS riêng, tắt tiếng và âm báo riêng từng tài khoản.",
            "Hộp thư chia theo ngày, ảnh người gửi, xoá tin đã đọc.",
            "Chặn tracker, tự xoá cache, giới hạn số tài khoản thức, kiểm tra tin mới khi ngủ, mở lại tài khoản đang chạy.",
            "Chọn trình duyệt mở liên kết, xuất/nhập và đặt lại cài đặt, xuất nhật ký chẩn đoán.",
        ]),
        VersionNote(version: "0.1.0", date: "07/12/2026", changes: [
            "Bản đầu tiên: nhiều tài khoản mỗi dịch vụ, mỗi tài khoản một kho cookie riêng.",
            "24 dịch vụ (Zalo, Messenger, Telegram, WhatsApp, kênh bán hàng, công cụ làm việc…) và trang tuỳ chỉnh.",
            "Thông báo macOS, hộp thư thông báo tìm không dấu, số tin chưa đọc trên Dock.",
            "Thanh công cụ, bảng lệnh ⌘K, tải tệp, chế độ ngủ tiết kiệm RAM.",
        ]),
    ]
}
