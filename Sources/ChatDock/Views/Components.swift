import SwiftUI

struct AccountTile: View {
    let account: Account
    var size: CGFloat = 44
    /// A picture not saved yet (the account editor's preview).
    var preview: NSImage? = nil

    var body: some View {
        base
            .overlay {
                if let color = account.color {
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .strokeBorder(color.color, lineWidth: max(2, size * 0.07))
                }
            }
    }

    @ViewBuilder
    private var base: some View {
        switch account.iconStyle {
        case .image:
            if let image = preview ?? AccountIcons.image(for: account) {
                PictureTile(image: image, size: size)
            } else {
                ServiceTile(service: account.service, glyph: account.glyph, size: size)
            }
        case .text:
            let text = AccountIcons.clean(account.iconText)
            if text.isEmpty {
                ServiceTile(service: account.service, glyph: account.glyph, size: size)
            } else {
                TextIconTile(text: text, colors: account.color.map { [$0.color] } ?? account.service.colors, size: size)
            }
        case .service:
            ServiceTile(service: account.service, glyph: account.glyph, size: size)
        }
    }
}

/// Logos bundled in Resources/ServiceIcons (fetched by scripts/fetch-icons.py).
enum ServiceIcons {
    @MainActor private static var cache: [String: NSImage?] = [:]

    @MainActor static func image(for id: String) -> NSImage? {
        if let hit = cache[id] { return hit }
        let image = Bundle.main.url(forResource: id, withExtension: "png", subdirectory: "ServiceIcons")
            .flatMap(NSImage.init(contentsOf:))
        cache[id] = image
        return image
    }
}

struct ServiceTile: View {
    let service: ServiceDefinition
    var glyph: String? = nil
    var size: CGFloat = 44

    var body: some View {
        if !service.isCustom, let logo = ServiceIcons.image(for: service.id) {
            logoTile(logo)
        } else {
            drawnTile
        }
    }

    private func logoTile(_ logo: NSImage) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        return ZStack {
            if service.iconPlate {
                shape.fill(.white)
                Image(nsImage: logo).resizable().interpolation(.high).scaledToFit().padding(size * 0.14)
            } else {
                Image(nsImage: logo).resizable().interpolation(.high).scaledToFit()
                    .clipShape(shape)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
    }

    private var drawnTile: some View {
        let text = glyph ?? service.glyph
        return ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: service.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: size * (text.count > 2 ? 0.3 : 0.48), weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, size * 0.08)
            } else if let symbol = service.symbol {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
    }
}

struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 10, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 4.5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(Color.red))
            .overlay(Capsule().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
    }
}

/// Unread messages without a number, e.g. Discord servers where nobody mentioned you.
struct UnreadDot: View {
    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 12, height: 12)
            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
    }
}

struct PanelHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.title2.weight(.semibold))
            Spacer()
            trailing
            Button {
                model.panel = .web
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Đóng (Esc)")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
}

extension Date {
    var relativeVietnamese: String {
        var style = Date.RelativeFormatStyle(presentation: .named, unitsStyle: .abbreviated)
        style.locale = Locale(identifier: "vi_VN")
        return formatted(style)
    }
}

/// Click, then press a key combination; Esc cancels, Delete clears.
struct HotKeyRecorder: View {
    @Binding var combo: HotKeyCombo?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Nhấn tổ hợp phím…" : combo?.display ?? "Chưa đặt")
                    .font(combo == nil || recording ? .body : .body.monospaced())
                    .foregroundStyle(recording ? Color.accentColor : combo == nil ? .secondary : .primary)
                    .frame(minWidth: 120)
            }
            if combo != nil, !recording {
                Button {
                    combo = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Xoá phím tắt")
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case 53: // Esc
                stop()
            case 51, 117: // Delete, Forward Delete
                combo = nil
                stop()
            default:
                if let recorded = HotKeyCombo(event: event) {
                    combo = recorded
                    stop()
                } else {
                    NSSound.beep()
                }
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
