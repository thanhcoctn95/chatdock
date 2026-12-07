import AppKit
import SwiftUI
import WebKit

/// Pictures chosen as account icons, kept as 128 px PNGs next to the profile.
enum AccountIcons {
    static let side: CGFloat = 128
    static let folder = AppPaths().support.appendingPathComponent("Icons", isDirectory: true)

    @MainActor private static var cache: [String: NSImage] = [:]

    static func url(for id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString + ".png")
    }

    @MainActor static func image(for account: Account) -> NSImage? {
        let key = "\(account.id.uuidString)-\(account.iconRevision)"
        if let hit = cache[key] { return hit }
        guard var data = try? Data(contentsOf: url(for: account.id)) else { return nil }
        // Icons saved before margins were trimmed are repaired in place on first use.
        if let fixed = trimmed(data), save(fixed, for: account.id) { data = fixed }
        guard let image = NSImage(data: data) else { return nil }
        cache[key] = image
        return image
    }

    /// Square, center-cropped PNG of any image file or data the user picked.
    static func normalized(_ data: Data) -> Data? {
        guard let png = SenderPicture.thumbnail(data, side: side) else { return nil }
        return trimmed(png) ?? png
    }

    /// Crops transparent borders so a small logo on a large transparent canvas fills its tile.
    /// Returns nil when the picture already fills (most of) the square or is fully transparent.
    static func trimmed(_ png: Data) -> Data? {
        guard let cg = NSBitmapImageRep(data: png)?.cgImage else { return nil }
        let width = cg.width, height = cg.height
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // Bitmap rows run top to bottom, matching CGImage.cropping(to:).
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 8 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        let boxWidth = maxX - minX + 1, boxHeight = maxY - minY + 1
        guard max(boxWidth, boxHeight) < min(width, height) * 85 / 100,
              let crop = cg.cropping(to: CGRect(x: minX, y: minY, width: boxWidth, height: boxHeight))
        else { return nil }
        let out = Int(side)
        guard let canvas = CGContext(data: nil, width: out, height: out, bitsPerComponent: 8, bytesPerRow: out * 4,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        canvas.interpolationQuality = .high
        let scale = CGFloat(out) / CGFloat(max(boxWidth, boxHeight))
        let drawWidth = CGFloat(boxWidth) * scale, drawHeight = CGFloat(boxHeight) * scale
        canvas.draw(crop, in: CGRect(x: (CGFloat(out) - drawWidth) / 2, y: (CGFloat(out) - drawHeight) / 2, width: drawWidth, height: drawHeight))
        guard let result = canvas.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:])
    }

    static func save(_ png: Data, for id: UUID) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? png.write(to: url(for: id), options: .atomic)) != nil
    }

    static func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(for: id))
    }

    static func copy(from source: UUID, to target: UUID) {
        guard let data = try? Data(contentsOf: url(for: source)) else { return }
        _ = save(data, for: target)
    }

    static func exists(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: url(for: id).path)
    }

    /// Text shown on a letters/emoji icon: up to two characters, so an emoji with modifiers stays whole.
    static func clean(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2))
    }

    /// Runs in the isolated world. Prefers the largest declared icon; tries to read it from the
    /// page itself (same cookies, same proxy) and otherwise returns the candidate addresses.
    static let pageIconScript = #"""
    const links = [...document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"], link[rel="apple-touch-icon-precomposed"], link[rel="shortcut icon"]')];
    const size = (link) => {
      const rel = (link.getAttribute('rel') || '').toLowerCase();
      const sizes = (link.getAttribute('sizes') || '').split(/\s+/).map((s) => parseInt(s, 10) || 0);
      return Math.max(0, ...sizes) + (rel.includes('apple-touch') ? 180 : 0) + (/\.svg(\?|$)/i.test(link.href) ? -500 : 0);
    };
    const urls = links.sort((a, b) => size(b) - size(a)).map((link) => link.href).filter((href) => /^https?:/i.test(href));
    urls.push(new URL('/favicon.ico', location.href).href);
    const read = (blob) => new Promise((resolve) => {
      const reader = new FileReader();
      reader.onload = () => resolve(String(reader.result || ''));
      reader.onerror = () => resolve('');
      reader.readAsDataURL(blob);
    });
    // NSImage cannot draw SVG, so it is rasterized through the page's own renderer.
    const rasterize = (blob) => new Promise((resolve) => {
      const objectURL = URL.createObjectURL(blob);
      const img = new Image();
      img.onload = () => {
        try {
          const canvas = document.createElement('canvas');
          canvas.width = canvas.height = 256;
          // No upper bound: SVG stays sharp at any size, and small intrinsic sizes (32 px) are common.
          const scale = Math.min(256 / (img.naturalWidth || 256), 256 / (img.naturalHeight || 256));
          const w = (img.naturalWidth || 256) * scale, h = (img.naturalHeight || 256) * scale;
          canvas.getContext('2d').drawImage(img, (256 - w) / 2, (256 - h) / 2, w, h);
          URL.revokeObjectURL(objectURL);
          resolve(canvas.toDataURL('image/png'));
        } catch (_) { resolve(''); }
      };
      img.onerror = () => { URL.revokeObjectURL(objectURL); resolve(''); };
      img.src = objectURL;
    });
    for (const url of urls.slice(0, 4)) {
      try {
        const response = await fetch(url, { credentials: 'include' });
        if (!response.ok) continue;
        const blob = await response.blob();
        if (blob.size === 0 || blob.size > 2000000) continue;
        if (/^image\/(?!svg)/.test(blob.type)) return { data: await read(blob), urls };
        if (blob.type === 'image/svg+xml') {
          const png = await rasterize(blob);
          if (png) return { data: png, urls };
        }
      } catch (_) {}
    }
    return { data: '', urls };
    """#

    /// Largest pixel size among the image's representations (an .ico holds several).
    static func pixelSide(_ data: Data) -> Int {
        guard let image = NSImage(data: data) else { return 0 }
        return image.representations.map { min($0.pixelsWide, $0.pixelsHigh) }.max() ?? 0
    }

    /// PNG of the page's own icon, or nil. Icons smaller than `minimumSide` pixels would look
    /// blurry when enlarged and are skipped. Addresses are only fetched directly without a proxy,
    /// which would otherwise reveal this Mac's IP.
    @MainActor static func fetchPageIcon(from webView: WKWebView, allowNetwork: Bool, minimumSide: Int) async -> Data? {
        let result = try? await webView.callAsyncJavaScript(pageIconScript, arguments: [:], in: nil, contentWorld: .defaultClient)
        let object = result as? [String: Any]
        if let data = object?["data"] as? String, let raw = SenderPicture.decodeDataURL(data),
           pixelSide(raw) >= minimumSide, let png = normalized(raw) {
            return png
        }
        guard allowNetwork else { return nil }
        for case let string as String in (object?["urls"] as? [Any] ?? []).prefix(3) {
            guard let url = URL(string: string), WebSession.isWebScheme(url) else { continue }
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.httpShouldHandleCookies = false
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
                  data.count < 2_000_000, pixelSide(data) >= minimumSide, let png = normalized(data)
            else { continue }
            return png
        }
        return nil
    }
}

/// Letters or an emoji on the account colour (or the service colours).
struct TextIconTile: View {
    let text: String
    let colors: [Color]
    var size: CGFloat = 44

    var body: some View {
        let isEmoji = text.unicodeScalars.contains { $0.properties.isEmojiPresentation }
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
            Text(text)
                .font(.system(size: size * (isEmoji ? 0.56 : text.count > 1 ? 0.4 : 0.48), weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(.horizontal, size * 0.06)
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
    }
}

struct PictureTile: View {
    let image: NSImage
    var size: CGFloat = 44

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
    }
}
