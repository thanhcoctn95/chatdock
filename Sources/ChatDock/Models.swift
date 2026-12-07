import Foundation
import SwiftUI

enum UnreadProbe: String {
    case zalo, messenger, telegram, whatsapp, title
}

struct ServiceDefinition: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitle: String
    let url: String
    let glyph: String
    let symbol: String?
    let gradient: [UInt32]
    let domains: [String]
    let probe: UnreadProbe

    var colors: [Color] { gradient.map(Color.init(hex:)) }
    var isCustom: Bool { id == ServiceCatalog.customID }
}

enum ServiceCatalog {
    static let customID = "custom"

    static let all: [ServiceDefinition] = [
        ServiceDefinition(
            id: "zalo", name: "Zalo", subtitle: "chat.zalo.me",
            url: "https://chat.zalo.me/", glyph: "Zalo", symbol: nil,
            gradient: [0x0A8CFF, 0x0061E0],
            domains: ["zalo.me", "zaloapp.com", "zadn.vn", "zdn.vn", "zaloweb.me"],
            probe: .zalo
        ),
        ServiceDefinition(
            id: "messenger", name: "Messenger", subtitle: "facebook.com/messages",
            url: "https://www.facebook.com/messages/", glyph: "", symbol: "bubble.left.fill",
            gradient: [0x00B2FF, 0x9B36FF],
            domains: ["facebook.com", "messenger.com", "fbcdn.net", "fbsbx.com", "facebook.net"],
            probe: .messenger
        ),
        ServiceDefinition(
            id: "telegram", name: "Telegram", subtitle: "web.telegram.org",
            url: "https://web.telegram.org/a/", glyph: "", symbol: "paperplane.fill",
            gradient: [0x37BBFE, 0x007DBB],
            domains: ["telegram.org", "t.me"],
            probe: .telegram
        ),
        ServiceDefinition(
            id: "whatsapp", name: "WhatsApp", subtitle: "web.whatsapp.com",
            url: "https://web.whatsapp.com/", glyph: "", symbol: "phone.bubble.fill",
            gradient: [0x5FFC7B, 0x1EA951],
            domains: ["whatsapp.com", "whatsapp.net"],
            probe: .whatsapp
        ),
        ServiceDefinition(
            id: "instagram", name: "Instagram", subtitle: "Tin nhắn Instagram",
            url: "https://www.instagram.com/direct/inbox/", glyph: "", symbol: "camera.fill",
            gradient: [0xFEDA75, 0xD62976, 0x4F5BD5],
            domains: ["instagram.com", "cdninstagram.com", "facebook.com"],
            probe: .title
        ),
        ServiceDefinition(
            id: "discord", name: "Discord", subtitle: "discord.com",
            url: "https://discord.com/app", glyph: "", symbol: "gamecontroller.fill",
            gradient: [0x7983F5, 0x4752C4],
            domains: ["discord.com", "discord.gg", "discordapp.com", "discordapp.net"],
            probe: .title
        ),
        ServiceDefinition(
            id: customID, name: "Trang tuỳ chỉnh", subtitle: "Bất kỳ trang web nào",
            url: "", glyph: "", symbol: "globe",
            gradient: [0x8E8E93, 0x48484A],
            domains: [],
            probe: .title
        ),
    ]

    static func find(_ id: String) -> ServiceDefinition {
        all.first { $0.id == id } ?? all.last!
    }
}

enum SleepPolicy: String, Codable, CaseIterable, Identifiable {
    case alwaysAwake
    case smart

    var id: String { rawValue }

    var label: String {
        switch self {
        case .alwaysAwake: "Luôn chạy (nhận thông báo liên tục)"
        case .smart: "Ngủ khi không dùng (tiết kiệm RAM)"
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

    init(
        id: UUID = UUID(), serviceID: String, name: String, customURL: String? = nil,
        notificationsEnabled: Bool = true, showBadge: Bool = true,
        sleepPolicy: SleepPolicy = .alwaysAwake, zoom: Double = 1, mediaAccess: MediaAccess = .ask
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
    }

    var service: ServiceDefinition { ServiceCatalog.find(serviceID) }

    var startURL: URL {
        if service.isCustom {
            return customURL.flatMap(URL.init(string:)) ?? URL(string: "about:blank")!
        }
        return URL(string: service.url)!
    }

    var allowedDomains: [String] {
        if service.isCustom, let host = startURL.host?.lowercased() {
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

struct AppSettings: Codable, Equatable {
    var notificationsEnabled = true
    var playSound = true
    var doNotDisturb = false
    var dockBadge = true
    var sleepAfterMinutes = 30
    var inboxKeepDays = 30
    var askDownloadLocation = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        playSound = try c.decodeIfPresent(Bool.self, forKey: .playSound) ?? true
        doNotDisturb = try c.decodeIfPresent(Bool.self, forKey: .doNotDisturb) ?? false
        dockBadge = try c.decodeIfPresent(Bool.self, forKey: .dockBadge) ?? true
        sleepAfterMinutes = try c.decodeIfPresent(Int.self, forKey: .sleepAfterMinutes) ?? 30
        inboxKeepDays = try c.decodeIfPresent(Int.self, forKey: .inboxKeepDays) ?? 30
        askDownloadLocation = try c.decodeIfPresent(Bool.self, forKey: .askDownloadLocation) ?? false
    }
}

struct Profile: Codable {
    var accounts: [Account] = []
    var settings = AppSettings()
    var selectedID: UUID?
    /// Data stores of deleted accounts that WebKit refused to remove while still in use.
    var pendingStoreRemovals: [UUID] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try c.decodeIfPresent([Account].self, forKey: .accounts) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        selectedID = try c.decodeIfPresent(UUID.self, forKey: .selectedID)
        pendingStoreRemovals = try c.decodeIfPresent([UUID].self, forKey: .pendingStoreRemovals) ?? []
    }
}

struct AppPaths {
    let support: URL
    var profile: URL { support.appendingPathComponent("profile.json") }
    var inbox: URL { support.appendingPathComponent("inbox.sqlite") }
    var diagnostics: URL { support.appendingPathComponent("diagnostics.jsonl") }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        support = base.appendingPathComponent("ChatDock", isDirectory: true)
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
