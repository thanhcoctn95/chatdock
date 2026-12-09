import ChatDockShared
import Foundation
import SwiftUI

enum UnreadProbe: String {
    case zalo, messenger, telegram, whatsapp, discord, title
}

enum ServiceGroup: String, CaseIterable, Identifiable {
    case popular, selling, work, social

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popular: "Phổ biến"
        case .selling: "Bán hàng"
        case .work: "Công việc"
        case .social: "Mạng xã hội"
        }
    }
}

/// Hides elements matching `selector` whose text matches `pattern` (case-insensitive regex).
struct TextHideRule: Hashable {
    let selector: String
    let pattern: String
}

/// A button whose visible text matches the pattern is clicked when it appears (e.g. Zalo's
/// "Kích hoạt" dialog that locks the page when the account is open elsewhere).
typealias TextClickRule = TextHideRule

struct ServiceDefinition: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitle: String
    let url: String
    var glyph = ""
    var symbol: String?
    let gradient: [UInt32]
    let domains: [String]
    var probe: UnreadProbe = .title
    var group: ServiceGroup?
    /// Unread counting and notifications have not been verified with a real account yet.
    var experimental = false
    /// Logo has transparent edges, so it is drawn on a white rounded plate.
    var iconPlate = false
    var keywords = ""
    var css = ""
    var hideByText: [TextHideRule] = []
    var autoClick: [TextClickRule] = []
    /// localStorage keys removed before the page's own scripts run. Each account has exactly one
    /// tab of the site, so any value already there was left behind by a page that died without
    /// cleaning up (e.g. Zalo's single-tab lock, which otherwise locks a hidden page forever).
    var staleStorageKeys: [String] = []
    /// Keep animation frames running while the ChatDock window is covered by other windows.
    /// WebKit pauses them for occluded windows, and Zalo never gets past its loading screen
    /// without them (it also reloads itself when idle, so it would sit there until opened).
    var keepsRenderingWhenCovered = false
    /// AI assistants can list conversations, read and send here; `Messaging.script` has an adapter for it.
    var supportsMessaging = false

    var colors: [Color] { gradient.map(Color.init(hex:)) }
    var isCustom: Bool { id == ServiceCatalog.customID }

    func matches(_ query: String) -> Bool {
        let needle = InboxStore.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return true }
        let haystack = InboxStore.fold([name, subtitle, keywords, group?.title ?? ""].joined(separator: " "))
        return needle.split(separator: " ").allSatisfy { haystack.contains($0) }
    }
}

enum ServiceCatalog {
    static let customID = "custom"

    private static let google = ["google.com", "gstatic.com", "googleusercontent.com", "googleapis.com", "google.com.vn"]
    private static let meta = ["facebook.com", "fbcdn.net", "fbsbx.com", "facebook.net", "messenger.com"]
    private static let microsoft = [
        "microsoft.com", "microsoftonline.com", "live.com", "office.com", "office.net", "office365.com",
        "outlook.com", "cloud.microsoft", "msauth.net", "msftauth.net", "skype.com", "sharepoint.com",
        "static.microsoft", "microsoft365.com",
    ]
    private static let tiktok = ["tiktok.com", "tiktokcdn.com", "tiktokv.com", "ttwstatic.com", "byteoversea.com", "ibytedtos.com", "oecstatic.com"]
    private static let zalo = ["zalo.me", "zaloapp.com", "zadn.vn", "zdn.vn", "zaloweb.me"]

    static let all: [ServiceDefinition] = [
        // Popular
        ServiceDefinition(
            id: "zalo", name: "Zalo", subtitle: "chat.zalo.me", url: "https://chat.zalo.me/", glyph: "Zalo",
            gradient: [0x0A8CFF, 0x0061E0], domains: zalo, probe: .zalo, group: .popular,
            keywords: "nhan tin chat",
            css: ".web-change-device-banner { display: none !important; }",
            hideByText: [TextHideRule(selector: ".system-banner__container", pattern: "Zalo PC|Zalo for desktop|Zalo cho máy tính")],
            autoClick: [TextClickRule(selector: ".z--btn--v2, button", pattern: "^\\s*kích hoạt\\s*$")],
            staleStorageKeys: ["sh_singleton_web_app"],
            keepsRenderingWhenCovered: true, supportsMessaging: true
        ),
        ServiceDefinition(
            id: "messenger", name: "Messenger", subtitle: "facebook.com/messages",
            url: "https://www.facebook.com/messages/", symbol: "bubble.left.fill",
            gradient: [0x00B2FF, 0x9B36FF], domains: meta, probe: .messenger, group: .popular,
            keywords: "facebook fb mess", supportsMessaging: true
        ),
        ServiceDefinition(
            id: "instagram", name: "Instagram", subtitle: "Tin nhắn Instagram",
            url: "https://www.instagram.com/direct/inbox/", symbol: "camera.fill",
            gradient: [0xFEDA75, 0xD62976, 0x4F5BD5], domains: ["instagram.com", "cdninstagram.com"] + meta,
            group: .popular, keywords: "ig insta direct"
        ),
        ServiceDefinition(
            id: "discord", name: "Discord", subtitle: "discord.com", url: "https://discord.com/app",
            symbol: "gamecontroller.fill", gradient: [0x7983F5, 0x4752C4],
            domains: ["discord.com", "discord.gg", "discordapp.com", "discordapp.net"], probe: .discord, group: .popular
        ),
        ServiceDefinition(
            id: "whatsapp", name: "WhatsApp", subtitle: "web.whatsapp.com", url: "https://web.whatsapp.com/",
            symbol: "phone.bubble.fill", gradient: [0x5FFC7B, 0x1EA951],
            domains: ["whatsapp.com", "whatsapp.net"], probe: .whatsapp, group: .popular, iconPlate: true,
            supportsMessaging: true
        ),
        ServiceDefinition(
            id: "telegram", name: "Telegram", subtitle: "web.telegram.org", url: "https://web.telegram.org/a/",
            symbol: "paperplane.fill", gradient: [0x37BBFE, 0x007DBB],
            domains: ["telegram.org", "t.me"], probe: .telegram, group: .popular,
            supportsMessaging: true
        ),

        // Selling
        ServiceDefinition(
            id: "shopee-seller", name: "Shopee Seller Centre", subtitle: "banhang.shopee.vn",
            url: "https://banhang.shopee.vn/", glyph: "S", gradient: [0xF6582E, 0xEE4D2D],
            domains: ["shopee.vn", "shopee.com", "shopeemobile.com", "susercontent.com", "shopee.io"],
            group: .selling, experimental: true, iconPlate: true, keywords: "ban hang kenh nguoi ban"
        ),
        ServiceDefinition(
            id: "tiktok-shop", name: "TikTok Shop", subtitle: "seller-vn.tiktok.com",
            url: "https://seller-vn.tiktok.com/", symbol: "bag.fill", gradient: [0x2B2B2B, 0x000000],
            domains: tiktok + ["tiktokshop.com", "tiktokglobalshop.com"], group: .selling, experimental: true,
            keywords: "ban hang seller center"
        ),
        ServiceDefinition(
            id: "meta-business", name: "Meta Business Suite", subtitle: "business.facebook.com",
            url: "https://business.facebook.com/latest/inbox/", symbol: "infinity", gradient: [0x0081FB, 0x0064E0],
            domains: meta + ["instagram.com", "cdninstagram.com"], group: .selling, experimental: true,
            iconPlate: true, keywords: "facebook page fanpage hop thu ban hang"
        ),
        ServiceDefinition(
            id: "zalo-oa", name: "Zalo OA", subtitle: "oa.zalo.me", url: "https://oa.zalo.me/manage/oa",
            glyph: "OA", gradient: [0x2A5BD7, 0x1A44B8], domains: zalo, group: .selling, experimental: true,
            keywords: "official account ban hang",
            autoClick: [TextClickRule(selector: ".z--btn--v2, button", pattern: "^\\s*kích hoạt\\s*$")],
            staleStorageKeys: ["sh_singleton_web_app"],
            keepsRenderingWhenCovered: true
        ),
        ServiceDefinition(
            id: "lazada-seller", name: "Lazada Seller Center", subtitle: "sellercenter.lazada.vn",
            url: "https://sellercenter.lazada.vn/", glyph: "Laz", gradient: [0xF5317F, 0x1A1CE8],
            domains: ["lazada.vn", "lazada.com", "alicdn.com", "lazcdn.com", "slatic.net", "alibaba.com"],
            group: .selling, experimental: true, keywords: "ban hang"
        ),
        ServiceDefinition(
            id: "pancake", name: "Pancake", subtitle: "pancake.vn", url: "https://pancake.vn/", glyph: "P",
            gradient: [0x3D7CF4, 0x1F5FE0], domains: ["pancake.vn", "pages.fm", "pancake.biz"],
            group: .selling, experimental: true, keywords: "pos quan ly page ban hang"
        ),

        // Work
        ServiceDefinition(
            id: "gmail", name: "Gmail", subtitle: "mail.google.com", url: "https://mail.google.com/mail/",
            symbol: "envelope.fill", gradient: [0xEA4335, 0xC5221F], domains: google, group: .work,
            experimental: true, iconPlate: true, keywords: "email thu google"
        ),
        ServiceDefinition(
            id: "slack", name: "Slack", subtitle: "app.slack.com", url: "https://app.slack.com/client",
            symbol: "number", gradient: [0x611F69, 0x4A154B],
            domains: ["slack.com", "slack-edge.com", "slack-imgs.com", "slackb.com"], group: .work,
            experimental: true, iconPlate: true
        ),
        ServiceDefinition(
            id: "teams", name: "Microsoft Teams", subtitle: "teams.microsoft.com", url: "https://teams.microsoft.com/v2/",
            symbol: "person.3.fill", gradient: [0x7B83EB, 0x4B53BC], domains: microsoft, group: .work,
            experimental: true, keywords: "ms hop hoc"
        ),
        ServiceDefinition(
            id: "lark", name: "Lark", subtitle: "larksuite.com", url: "https://www.larksuite.com/messenger/",
            symbol: "bird.fill", gradient: [0x3370FF, 0x00D6B9],
            domains: ["larksuite.com", "larksuitecdn.com", "larkoffice.com", "feishu.cn", "larksuite-boe.com"],
            group: .work, experimental: true, keywords: "feishu"
        ),
        ServiceDefinition(
            id: "outlook", name: "Outlook", subtitle: "outlook.live.com", url: "https://outlook.live.com/mail/",
            symbol: "envelope.fill", gradient: [0x28A8EA, 0x0364B8], domains: microsoft, group: .work,
            experimental: true, keywords: "email hotmail microsoft"
        ),
        ServiceDefinition(
            id: "google-calendar", name: "Google Calendar", subtitle: "calendar.google.com",
            url: "https://calendar.google.com/", symbol: "calendar", gradient: [0x4285F4, 0x1967D2],
            domains: google, group: .work, experimental: true, iconPlate: true, keywords: "lich"
        ),

        // Social
        ServiceDefinition(
            id: "facebook", name: "Facebook", subtitle: "facebook.com", url: "https://www.facebook.com/",
            glyph: "f", gradient: [0x1877F2, 0x0866FF], domains: meta, group: .social, keywords: "fb"
        ),
        ServiceDefinition(
            id: "linkedin", name: "LinkedIn", subtitle: "linkedin.com", url: "https://www.linkedin.com/messaging/",
            glyph: "in", gradient: [0x0A66C2, 0x004182], domains: ["linkedin.com", "licdn.com"],
            group: .social, experimental: true
        ),
        ServiceDefinition(
            id: "threads", name: "Threads", subtitle: "threads.com", url: "https://www.threads.com/",
            glyph: "@", gradient: [0x2B2B2B, 0x000000],
            domains: ["threads.com", "threads.net", "instagram.com", "cdninstagram.com"] + meta,
            group: .social, experimental: true
        ),
        ServiceDefinition(
            id: "x", name: "X (Twitter)", subtitle: "x.com", url: "https://x.com/messages", glyph: "X",
            gradient: [0x2B2B2B, 0x000000], domains: ["x.com", "twitter.com", "twimg.com"],
            group: .social, experimental: true, keywords: "twitter"
        ),
        ServiceDefinition(
            id: "youtube", name: "YouTube", subtitle: "youtube.com", url: "https://www.youtube.com/",
            symbol: "play.rectangle.fill", gradient: [0xFF3D3D, 0xE00000],
            domains: ["youtube.com", "ytimg.com", "ggpht.com", "googlevideo.com", "youtu.be"] + google,
            group: .social, experimental: true
        ),
        ServiceDefinition(
            id: "tiktok", name: "TikTok", subtitle: "tiktok.com", url: "https://www.tiktok.com/messages",
            symbol: "music.note", gradient: [0x2B2B2B, 0x000000], domains: tiktok,
            group: .social, experimental: true
        ),

        ServiceDefinition(
            id: customID, name: "Trang tuỳ chỉnh", subtitle: "Bất kỳ trang web nào", url: "",
            symbol: "globe", gradient: [0x8E8E93, 0x48484A], domains: []
        ),
    ]

    static func find(_ id: String) -> ServiceDefinition {
        all.first { $0.id == id } ?? all.last!
    }

    /// Sign-in pages that services open in a popup or link to; they must stay inside the account's
    /// own cookie store instead of going to the user's browser.
    static func isSignInPage(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let hosts = [
            "accounts.google.com", "login.microsoftonline.com", "login.live.com", "appleid.apple.com",
            "id.zalo.me", "oauth.zaloapp.com", "account.zalo.me",
        ]
        if hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
        if host == "facebook.com" || host.hasSuffix(".facebook.com") {
            let path = url.path.lowercased()
            return path.contains("/dialog/") || path.hasPrefix("/login")
        }
        return false
    }
}

enum SleepPolicy: String, Codable, CaseIterable, Identifiable {
    case alwaysAwake
    case smart
    /// Loads only while open and sleeps again shortly after you switch away.
    case deep

    var id: String { rawValue }

    var label: String {
        switch self {
        case .alwaysAwake: "Luôn chạy (nhận thông báo liên tục)"
        case .smart: "Ngủ khi không dùng (tiết kiệm RAM)"
        case .deep: "Ngủ sâu (chỉ tải khi mở, không nhận thông báo)"
        }
    }
}

enum MediaAccess: String, Codable, CaseIterable, Identifiable {
    case ask, allow, deny

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ask: "Hỏi mỗi lần"
        case .allow: "Luôn cho phép"
        case .deny: "Luôn chặn"
        }
    }
}

enum ProxyKind: String, Codable, CaseIterable, Identifiable {
    case http, socks5

    var id: String { rawValue }

    var label: String {
        switch self {
        case .http: "HTTP / HTTPS"
        case .socks5: "SOCKS5"
        }
    }
}

/// The password is not stored here but in the Keychain, keyed by the account id.
struct ProxySettings: Codable, Hashable {
    var kind: ProxyKind = .http
    var host = ""
    var port = 8080
    var username = ""

    var isValid: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && (1...65535).contains(port)
    }

    var summary: String { "\(kind == .socks5 ? "SOCKS5" : "HTTP") \(host):\(port)" }
}

enum WebRTCPolicy: String, Codable, CaseIterable, Identifiable {
    case normal
    /// Calls only go through the service's relay servers, so peers never see this Mac's IP.
    case relayOnly
    case disabled

    var id: String { rawValue }

    var label: String {
        switch self {
        case .normal: "Bình thường"
        case .relayOnly: "Chỉ qua máy chủ trung gian (ẩn IP)"
        case .disabled: "Chặn hoàn toàn (không gọi được)"
        }
    }
}

enum AccountColor: String, Codable, CaseIterable, Identifiable {
    case red, orange, yellow, green, teal, blue, purple, pink

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .red: Color(hex: 0xFF453A)
        case .orange: Color(hex: 0xFF9F0A)
        case .yellow: Color(hex: 0xFFD60A)
        case .green: Color(hex: 0x30D158)
        case .teal: Color(hex: 0x40C8E0)
        case .blue: Color(hex: 0x0A84FF)
        case .purple: Color(hex: 0xBF5AF2)
        case .pink: Color(hex: 0xFF375F)
        }
    }

    /// Menus re-tint SF Symbols, so pickers get a pre-drawn, non-template dot.
    var swatch: NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(color).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    var label: String {
        switch self {
        case .red: "Đỏ"
        case .orange: "Cam"
        case .yellow: "Vàng"
        case .green: "Xanh lá"
        case .teal: "Xanh ngọc"
        case .blue: "Xanh dương"
        case .purple: "Tím"
        case .pink: "Hồng"
        }
    }
}

enum AccountIconStyle: String, Codable, CaseIterable, Identifiable {
    /// The service logo, or the first letter of the name for a custom page.
    case service
    /// One or two letters or an emoji on the account colour.
    case text
    /// A picture chosen by the user or taken from the page's own icon.
    case image

    var id: String { rawValue }

    var label: String {
        switch self {
        case .service: "Logo dịch vụ"
        case .text: "Chữ hoặc emoji"
        case .image: "Ảnh"
        }
    }
}

enum PageAppearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Theo hệ thống"
        case .light: "Luôn sáng"
        case .dark: "Luôn tối"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum NotificationSounds {
    static let standard = "default"
    static let none = "none"
    /// Played with NSSound, which finds them in /System/Library/Sounds.
    static let system = ["Glass", "Ping", "Pop", "Purr", "Submarine", "Tink", "Hero", "Funk", "Blow", "Bottle", "Frog", "Morse", "Sosumi", "Basso"]

    static func label(_ name: String) -> String {
        switch name {
        case standard: "Mặc định của macOS"
        case none: "Không có âm thanh"
        default: name
        }
    }
}

struct Workspace: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var symbol = "square.grid.2x2"

    static let symbols = [
        "square.grid.2x2", "briefcase", "house", "cart", "person.2", "star", "heart", "bolt", "leaf", "flag",
    ]
}

struct Account: Codable, Identifiable, Hashable {
    var id: UUID
    var serviceID: String
    var name: String
    var customURL: String?
    var notificationsEnabled: Bool
    var showBadge: Bool
    var sleepPolicy: SleepPolicy
    var zoom: Double
    var mediaAccess: MediaAccess
    /// Replaces the service's start page ("Đặt trang này làm trang chủ").
    var homeURL: String?
    var proxy: ProxySettings?
    var webRTC: WebRTCPolicy = .normal
    var workspaceID: UUID?
    var color: AccountColor?
    /// Free text shown in the tooltip and settings, e.g. which shop or phone number this is.
    var note = ""
    /// Light/dark for pages that follow prefers-color-scheme.
    var appearance: PageAppearance = .system
    /// Forced dark mode for pages without one.
    var invertColors = false
    var customCSS = ""
    /// Silences ringtones and sounds played by the page itself.
    var muteAudio = false
    var sound = NotificationSounds.standard
    /// Notifications from this account say only "Tin nhắn mới".
    var hidePreview = false
    /// Blurs the page until the mouse is over it.
    var blurContent = false
    /// Lets this account opt out while tracker blocking is on in Settings.
    var blockTrackers = true
    var iconStyle: AccountIconStyle = .service
    var iconText = ""
    /// Bumped whenever the picture file changes, so views reload it.
    var iconRevision = 0
    /// The page's own icon was looked up once; later the user's choice is left alone.
    var pageIconFetched = false

    init(
        id: UUID = UUID(), serviceID: String, name: String, customURL: String? = nil,
        notificationsEnabled: Bool = true, showBadge: Bool = true,
        sleepPolicy: SleepPolicy = .alwaysAwake, zoom: Double = 1, mediaAccess: MediaAccess = .ask,
        homeURL: String? = nil
    ) {
        self.id = id
        self.serviceID = serviceID
        self.name = name
        self.customURL = customURL
        self.notificationsEnabled = notificationsEnabled
        self.showBadge = showBadge
        self.sleepPolicy = sleepPolicy
        self.zoom = zoom
        self.mediaAccess = mediaAccess
        self.homeURL = homeURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        serviceID = try c.decode(String.self, forKey: .serviceID)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        customURL = try c.decodeIfPresent(String.self, forKey: .customURL)
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        showBadge = try c.decodeIfPresent(Bool.self, forKey: .showBadge) ?? true
        sleepPolicy = try c.decodeIfPresent(SleepPolicy.self, forKey: .sleepPolicy) ?? .alwaysAwake
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        mediaAccess = try c.decodeIfPresent(MediaAccess.self, forKey: .mediaAccess) ?? .ask
        homeURL = try c.decodeIfPresent(String.self, forKey: .homeURL)
        proxy = try c.decodeIfPresent(ProxySettings.self, forKey: .proxy)
        webRTC = try c.decodeIfPresent(WebRTCPolicy.self, forKey: .webRTC) ?? .normal
        workspaceID = try c.decodeIfPresent(UUID.self, forKey: .workspaceID)
        color = try c.decodeIfPresent(AccountColor.self, forKey: .color)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        appearance = try c.decodeIfPresent(PageAppearance.self, forKey: .appearance) ?? .system
        invertColors = try c.decodeIfPresent(Bool.self, forKey: .invertColors) ?? false
        customCSS = try c.decodeIfPresent(String.self, forKey: .customCSS) ?? ""
        muteAudio = try c.decodeIfPresent(Bool.self, forKey: .muteAudio) ?? false
        sound = try c.decodeIfPresent(String.self, forKey: .sound) ?? NotificationSounds.standard
        hidePreview = try c.decodeIfPresent(Bool.self, forKey: .hidePreview) ?? false
        blurContent = try c.decodeIfPresent(Bool.self, forKey: .blurContent) ?? false
        blockTrackers = try c.decodeIfPresent(Bool.self, forKey: .blockTrackers) ?? true
        iconStyle = try c.decodeIfPresent(AccountIconStyle.self, forKey: .iconStyle) ?? .service
        iconText = try c.decodeIfPresent(String.self, forKey: .iconText) ?? ""
        iconRevision = try c.decodeIfPresent(Int.self, forKey: .iconRevision) ?? 0
        pageIconFetched = try c.decodeIfPresent(Bool.self, forKey: .pageIconFetched) ?? false
    }

    /// Inverting a page that already has a dark theme would make it light again, so an
    /// inverted page is always rendered light first.
    var effectiveAppearance: PageAppearance { invertColors ? .light : appearance }

    /// CSS the app adds to every page of this account.
    var pageCSS: String {
        var parts: [String] = []
        if invertColors {
            parts.append("html{filter:invert(1) hue-rotate(180deg)!important;background:#fff!important}"
                + "img,video,picture,canvas,iframe,embed,object,[style*=\"background-image\"]{filter:invert(1) hue-rotate(180deg)!important}")
        }
        if blurContent {
            parts.append("body{filter:blur(16px)!important;transition:filter .12s}html:hover body{filter:none!important}")
        }
        let custom = customCSS.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { parts.append(custom) }
        return parts.joined(separator: "\n")
    }

    /// Changing these needs a fresh web view: WebKit reads them only when the page is created.
    func needsNewSession(comparedTo old: Account) -> Bool {
        proxy != old.proxy || webRTC != old.webRTC
    }

    var service: ServiceDefinition { ServiceCatalog.find(serviceID) }

    var startURL: URL {
        if let homeURL, let url = URL(string: homeURL) { return url }
        return defaultURL
    }

    var defaultURL: URL {
        if service.isCustom {
            return customURL.flatMap(URL.init(string:)) ?? URL(string: "about:blank")!
        }
        return URL(string: service.url)!
    }

    var allowedDomains: [String] {
        if service.isCustom, let host = defaultURL.host?.lowercased() {
            return [host.hasPrefix("www.") ? String(host.dropFirst(4)) : host]
        }
        return service.domains
    }

    var glyph: String {
        if service.isCustom, let first = name.trimmingCharacters(in: .whitespaces).first {
            return String(first).uppercased()
        }
        return service.glyph
    }
}

/// A conversation whose new notifications AI assistants receive through chatdock-mcp. Matched against the
/// notification title, which is the conversation (group or person) name on the chat services.
struct ChannelRule: Codable, Equatable, Hashable, Identifiable {
    var id = UUID()
    var accountID: UUID
    var conversation: String

    func matches(accountID: UUID, title: String) -> Bool {
        accountID == self.accountID && Self.key(title) == Self.key(conversation) && !Self.key(conversation).isEmpty
    }

    static func key(_ name: String) -> String {
        InboxStore.fold(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

struct AppSettings: Codable, Equatable {
    var notificationsEnabled = true
    var playSound = true
    var doNotDisturb = false
    var dockBadge = true
    var sleepAfterMinutes = 30
    var inboxKeepDays = 30
    var askDownloadLocation = false
    var menuBarIcon = true
    var confirmQuit = false
    /// Show sender and message text in macOS notifications (the inbox always keeps them).
    var notificationPreview = true
    /// Covers the web pages with a blur while ChatDock is not the active app.
    var blurWhenInactive = false
    var quietHoursEnabled = false
    /// Minutes after midnight.
    var quietStart = 22 * 60
    var quietEnd = 7 * 60
    /// Calendar weekdays (1 = Sunday … 7 = Saturday) on which quiet hours begin.
    var quietDays: Set<Int> = Set(1...7)
    var lockEnabled = false
    /// Lock after this many minutes without using ChatDock; 0 = only lock manually.
    var autoLockMinutes = 15
    var lockWithScreen = true
    /// Shows or hides ChatDock from any app; nil = off.
    var globalHotKey: HotKeyCombo?
    /// When off the inbox keeps only who wrote, not the message text.
    var inboxSaveText = true
    var showSenderPictures = true
    var blockTrackers = false
    /// Most accounts awake at once; 0 = no limit.
    var awakeLimit = 0
    var checkWhileAsleep = false
    var checkIntervalMinutes = 30
    /// Wakes the accounts that were awake when ChatDock quit.
    var reopenAwakeAccounts = true
    /// Clears caches above this total, in MB; 0 = never.
    var cacheLimitMB = 0
    /// Browser for links that leave a service; nil = the macOS default.
    var browserBundleID: String?
    /// Wide sidebar with names and a status line; off = narrow, icons with short names.
    var sidebarExpanded = false
    /// Width of the narrow sidebar (see SidebarLayout) and of the wide one.
    var sidebarWidth: Double = 84
    var sidebarExpandedWidth: Double = 224
    /// Icon size of the narrow sidebar; with its width it decides how many icons fit a row.
    var sidebarIconSize: Double = 44
    var sidebarNames = true
    var menuBarCount = true
    /// Light or dark for ChatDock's own windows.
    var appAppearance: PageAppearance = .system
    /// Folder for downloads; nil = the user's Downloads folder.
    var downloadFolder: String?
    /// Bounces the Dock icon once when a message arrives while another app is in front.
    var bounceDock = true
    /// When Do Not Disturb turns itself off; nil = stays on until turned off.
    var doNotDisturbUntil: Date?
    var focusSchedules: [FocusSchedule] = []
    /// Changed menu shortcuts, keyed by `ShortcutAction` raw value.
    var customShortcuts: [String: HotKeyCombo] = [:]
    /// Menu shortcuts the user removed.
    var disabledShortcuts: Set<String> = []
    /// Reloads pages after the network comes back, when their live connection dies, or when
    /// their proxy recovers.
    var autoReconnect = true
    /// Lets AI assistants on this Mac control ChatDock through chatdock-mcp (local socket only).
    var allowControl = false
    /// What AI assistants may do once control is on. Sending is always confirmed by the user.
    var controlReadMessages = true
    var controlSendMessages = true
    var controlManageApp = true
    /// Accounts AI assistants can neither see nor use.
    var controlHiddenAccounts: Set<UUID> = []
    /// Hands new notifications of `channelRules` to AI assistants (get_new_messages, the new-messages
    /// resource, Claude Code channels).
    var channelEnabled = false
    /// Messages arriving within this many seconds of the first one go out as one event.
    var channelBatchSeconds = 30
    var channelRules: [ChannelRule] = []

    init() {}

    func shortcut(_ action: ShortcutAction) -> HotKeyCombo? {
        if disabledShortcuts.contains(action.rawValue) { return nil }
        return customShortcuts[action.rawValue] ?? action.defaultCombo
    }

    static var systemDownloads: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }

    /// A chosen folder that was deleted or is on an unplugged disk falls back to Downloads.
    var downloadsURL: URL {
        var isFolder: ObjCBool = false
        if let downloadFolder, FileManager.default.fileExists(atPath: downloadFolder, isDirectory: &isFolder), isFolder.boolValue {
            return URL(fileURLWithPath: downloadFolder, isDirectory: true)
        }
        return Self.systemDownloads
    }

    /// Whether `date` falls in the quiet window. A window that crosses midnight belongs to the
    /// day it starts on; equal start and end means the whole day.
    static func isQuiet(at date: Date, start: Int, end: Int, days: Set<Int>, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let weekday = parts.weekday ?? 1
        let yesterday = weekday == 1 ? 7 : weekday - 1
        if start == end { return days.contains(weekday) }
        if start < end { return days.contains(weekday) && minute >= start && minute < end }
        if minute >= start { return days.contains(weekday) }
        return minute < end && days.contains(yesterday)
    }

    func isQuiet(at date: Date = Date()) -> Bool {
        quietHoursEnabled && Self.isQuiet(at: date, start: quietStart, end: quietEnd, days: quietDays)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        playSound = try c.decodeIfPresent(Bool.self, forKey: .playSound) ?? true
        doNotDisturb = try c.decodeIfPresent(Bool.self, forKey: .doNotDisturb) ?? false
        dockBadge = try c.decodeIfPresent(Bool.self, forKey: .dockBadge) ?? true
        sleepAfterMinutes = try c.decodeIfPresent(Int.self, forKey: .sleepAfterMinutes) ?? 30
        inboxKeepDays = try c.decodeIfPresent(Int.self, forKey: .inboxKeepDays) ?? 30
        askDownloadLocation = try c.decodeIfPresent(Bool.self, forKey: .askDownloadLocation) ?? false
        menuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .menuBarIcon) ?? true
        confirmQuit = try c.decodeIfPresent(Bool.self, forKey: .confirmQuit) ?? false
        notificationPreview = try c.decodeIfPresent(Bool.self, forKey: .notificationPreview) ?? true
        blurWhenInactive = try c.decodeIfPresent(Bool.self, forKey: .blurWhenInactive) ?? false
        quietHoursEnabled = try c.decodeIfPresent(Bool.self, forKey: .quietHoursEnabled) ?? false
        quietStart = try c.decodeIfPresent(Int.self, forKey: .quietStart) ?? 22 * 60
        quietEnd = try c.decodeIfPresent(Int.self, forKey: .quietEnd) ?? 7 * 60
        quietDays = try c.decodeIfPresent(Set<Int>.self, forKey: .quietDays) ?? Set(1...7)
        lockEnabled = try c.decodeIfPresent(Bool.self, forKey: .lockEnabled) ?? false
        autoLockMinutes = try c.decodeIfPresent(Int.self, forKey: .autoLockMinutes) ?? 15
        lockWithScreen = try c.decodeIfPresent(Bool.self, forKey: .lockWithScreen) ?? true
        globalHotKey = try c.decodeIfPresent(HotKeyCombo.self, forKey: .globalHotKey)
        inboxSaveText = try c.decodeIfPresent(Bool.self, forKey: .inboxSaveText) ?? true
        showSenderPictures = try c.decodeIfPresent(Bool.self, forKey: .showSenderPictures) ?? true
        blockTrackers = try c.decodeIfPresent(Bool.self, forKey: .blockTrackers) ?? false
        awakeLimit = try c.decodeIfPresent(Int.self, forKey: .awakeLimit) ?? 0
        checkWhileAsleep = try c.decodeIfPresent(Bool.self, forKey: .checkWhileAsleep) ?? false
        checkIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .checkIntervalMinutes) ?? 30
        reopenAwakeAccounts = try c.decodeIfPresent(Bool.self, forKey: .reopenAwakeAccounts) ?? true
        cacheLimitMB = try c.decodeIfPresent(Int.self, forKey: .cacheLimitMB) ?? 0
        browserBundleID = try c.decodeIfPresent(String.self, forKey: .browserBundleID)
        sidebarExpanded = try c.decodeIfPresent(Bool.self, forKey: .sidebarExpanded) ?? false
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 84
        sidebarExpandedWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarExpandedWidth) ?? 224
        sidebarIconSize = try c.decodeIfPresent(Double.self, forKey: .sidebarIconSize) ?? 44
        sidebarNames = try c.decodeIfPresent(Bool.self, forKey: .sidebarNames) ?? true
        menuBarCount = try c.decodeIfPresent(Bool.self, forKey: .menuBarCount) ?? true
        appAppearance = try c.decodeIfPresent(PageAppearance.self, forKey: .appAppearance) ?? .system
        downloadFolder = try c.decodeIfPresent(String.self, forKey: .downloadFolder)
        bounceDock = try c.decodeIfPresent(Bool.self, forKey: .bounceDock) ?? true
        doNotDisturbUntil = try c.decodeIfPresent(Date.self, forKey: .doNotDisturbUntil)
        focusSchedules = try c.decodeIfPresent([FocusSchedule].self, forKey: .focusSchedules) ?? []
        customShortcuts = try c.decodeIfPresent([String: HotKeyCombo].self, forKey: .customShortcuts) ?? [:]
        disabledShortcuts = try c.decodeIfPresent(Set<String>.self, forKey: .disabledShortcuts) ?? []
        autoReconnect = try c.decodeIfPresent(Bool.self, forKey: .autoReconnect) ?? true
        allowControl = try c.decodeIfPresent(Bool.self, forKey: .allowControl) ?? false
        controlReadMessages = try c.decodeIfPresent(Bool.self, forKey: .controlReadMessages) ?? true
        controlSendMessages = try c.decodeIfPresent(Bool.self, forKey: .controlSendMessages) ?? true
        controlManageApp = try c.decodeIfPresent(Bool.self, forKey: .controlManageApp) ?? true
        controlHiddenAccounts = try c.decodeIfPresent(Set<UUID>.self, forKey: .controlHiddenAccounts) ?? []
        channelEnabled = try c.decodeIfPresent(Bool.self, forKey: .channelEnabled) ?? false
        channelBatchSeconds = try c.decodeIfPresent(Int.self, forKey: .channelBatchSeconds) ?? 30
        channelRules = try c.decodeIfPresent([ChannelRule].self, forKey: .channelRules) ?? []
    }

    /// Settings taken from a backup, except those that belong to this Mac: app lock, shortcuts,
    /// downloads, privacy, how the inbox keeps notifications, the browser, the cache limit, the
    /// current Do Not Disturb and focus schedules (they name this Mac's accounts), and what AI
    /// assistants may do with it.
    func importing(_ other: AppSettings) -> AppSettings {
        var result = other
        result.lockEnabled = lockEnabled
        result.autoLockMinutes = autoLockMinutes
        result.lockWithScreen = lockWithScreen
        result.globalHotKey = globalHotKey
        result.askDownloadLocation = askDownloadLocation
        result.notificationPreview = notificationPreview
        result.blurWhenInactive = blurWhenInactive
        result.blockTrackers = blockTrackers
        result.inboxKeepDays = inboxKeepDays
        result.inboxSaveText = inboxSaveText
        result.showSenderPictures = showSenderPictures
        result.browserBundleID = browserBundleID
        result.cacheLimitMB = cacheLimitMB
        result.downloadFolder = downloadFolder
        result.customShortcuts = customShortcuts
        result.disabledShortcuts = disabledShortcuts
        result.doNotDisturb = doNotDisturb
        result.doNotDisturbUntil = doNotDisturbUntil
        result.focusSchedules = focusSchedules
        result.allowControl = allowControl
        result.controlReadMessages = controlReadMessages
        result.controlSendMessages = controlSendMessages
        result.controlManageApp = controlManageApp
        result.controlHiddenAccounts = controlHiddenAccounts
        result.channelEnabled = channelEnabled
        result.channelBatchSeconds = channelBatchSeconds
        result.channelRules = channelRules
        return result
    }

    /// Defaults for everything except app lock.
    func resetToDefaults() -> AppSettings {
        var fresh = AppSettings()
        fresh.lockEnabled = lockEnabled
        fresh.autoLockMinutes = autoLockMinutes
        fresh.lockWithScreen = lockWithScreen
        return fresh
    }
}

struct Profile: Codable {
    var accounts: [Account] = []
    var settings = AppSettings()
    var selectedID: UUID?
    /// Data stores of deleted accounts that WebKit refused to remove while still in use.
    var pendingStoreRemovals: [UUID] = []
    var workspaces: [Workspace] = []
    /// nil = every account.
    var currentWorkspaceID: UUID?
    /// Awake when last saved, most recently used first.
    var awakeAccountIDs: [UUID] = []
    /// Accounts whose page has opened a WebSocket at some point.
    var realtimeAccountIDs: [UUID] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try c.decodeIfPresent([Account].self, forKey: .accounts) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        selectedID = try c.decodeIfPresent(UUID.self, forKey: .selectedID)
        pendingStoreRemovals = try c.decodeIfPresent([UUID].self, forKey: .pendingStoreRemovals) ?? []
        workspaces = try c.decodeIfPresent([Workspace].self, forKey: .workspaces) ?? []
        currentWorkspaceID = try c.decodeIfPresent(UUID.self, forKey: .currentWorkspaceID)
        awakeAccountIDs = try c.decodeIfPresent([UUID].self, forKey: .awakeAccountIDs) ?? []
        realtimeAccountIDs = try c.decodeIfPresent([UUID].self, forKey: .realtimeAccountIDs) ?? []
    }

    /// Accounts shown in the sidebar for a workspace; a missing workspace shows everything.
    static func accounts(_ accounts: [Account], in workspace: UUID?, of workspaces: [Workspace]) -> [Account] {
        guard let workspace, workspaces.contains(where: { $0.id == workspace }) else { return accounts }
        return accounts.filter { $0.workspaceID == workspace }
    }
}

struct AppPaths {
    let support: URL
    var profile: URL { support.appendingPathComponent("profile.json") }
    var inbox: URL { support.appendingPathComponent("inbox.sqlite") }
    var diagnostics: URL { support.appendingPathComponent("diagnostics.jsonl") }
    var metrics: URL { support.appendingPathComponent("metrics.sqlite") }

    init() {
        // `-debugSupportDir /tmp/x` runs QA against a throwaway profile instead of the real one.
        if let debug = UserDefaults.standard.string(forKey: "debugSupportDir"), !debug.isEmpty {
            support = URL(fileURLWithPath: debug, isDirectory: true)
        } else {
            support = ControlChannel.defaultSupportDirectory
        }
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

extension URL {
    func belongs(to domains: [String]) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
