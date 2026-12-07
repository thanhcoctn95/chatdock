import AppKit
import Foundation

extension Scripts {
    private static func jsonLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value), let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return text
    }

    /// Isolated-world script that keeps one `<style>` with the account's CSS in the page and
    /// exposes `__chatdockApplyStyle(css)` so the app can change it without a reload.
    static func userStyle(_ css: String) -> String {
        """
        (() => {
          const id = '__chatdock_user_style';
          let current = \(jsonLiteral(css));
          const place = () => {
            let el = document.getElementById(id);
            if (!current) { if (el) el.remove(); return; }
            const parent = document.head || document.documentElement;
            if (!parent) return;
            if (!el) { el = document.createElement('style'); el.id = id; }
            if (el.textContent !== current) el.textContent = current;
            if (el.parentNode !== parent || el !== parent.lastElementChild) parent.appendChild(el);
          };
          window.__chatdockApplyStyle = (css) => { current = String(css || ''); place(); };
          place();
          document.addEventListener('DOMContentLoaded', place);
          window.addEventListener('load', place);
        })();
        """
    }

    static func applyStyleCall(_ css: String) -> String {
        "window.__chatdockApplyStyle && window.__chatdockApplyStyle(\(jsonLiteral(css)))"
    }

    /// Page-world script: while muted, every audio/video element stays muted and Web Audio
    /// contexts stay suspended. `__chatdockMute(bool)` switches it live.
    static func muteAudio(_ muted: Bool) -> String {
        """
        (() => {
          if (window.__chatdockMute) return;
          let muted = \(muted);
          const proto = HTMLMediaElement.prototype;
          const desc = Object.getOwnPropertyDescriptor(proto, 'muted');
          if (!desc || !desc.set) return;
          const wanted = new WeakMap();
          const elements = new Set();
          const contexts = new Set();
          const track = (el) => { elements.add(new WeakRef(el)); };
          const applyTo = (el) => desc.set.call(el, muted || !!wanted.get(el));
          Object.defineProperty(proto, 'muted', {
            configurable: true, enumerable: true,
            get() { return desc.get.call(this); },
            set(value) { wanted.set(this, !!value); track(this); applyTo(this); }
          });
          const play = proto.play;
          proto.play = function () { track(this); if (muted) desc.set.call(this, true); return play.apply(this, arguments); };
          const Native = window.AudioContext || window.webkitAudioContext;
          if (Native) {
            class ChatDockAudioContext extends Native {
              constructor(...args) {
                super(...args);
                contexts.add(new WeakRef(this));
                if (muted) super.suspend();
              }
              resume() { return muted ? Promise.resolve() : super.resume(); }
            }
            window.AudioContext = ChatDockAudioContext;
            if (window.webkitAudioContext) window.webkitAudioContext = ChatDockAudioContext;
          }
          Object.defineProperty(window, '__chatdockMute', {
            configurable: false, writable: false,
            value: (value) => {
              muted = !!value;
              document.querySelectorAll('audio, video').forEach(track);
              for (const ref of elements) {
                const el = ref.deref();
                if (el) applyTo(el); else elements.delete(ref);
              }
              for (const ref of contexts) {
                const ctx = ref.deref();
                if (!ctx) { contexts.delete(ref); continue; }
                if (muted) Native.prototype.suspend.call(ctx); else Native.prototype.resume.call(ctx);
              }
            }
          });
        })();
        """
    }

    static func muteCall(_ muted: Bool) -> String {
        "window.__chatdockMute && window.__chatdockMute(\(muted))"
    }
}

/// Small square thumbnails of notification icons (usually the sender's avatar).
enum SenderPicture {
    static let side: CGFloat = 96
    private static let maxBytes = 2_000_000

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 4
        return URLSession(configuration: configuration)
    }()

    /// `data:` URLs come from the page itself (it converts blob: avatars). Web addresses are only
    /// fetched when allowed: for an account behind a proxy that would reveal this Mac's IP.
    static func load(_ string: String, allowNetwork: Bool) async -> Data? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var raw: Data?
        if trimmed.lowercased().hasPrefix("data:") {
            raw = decodeDataURL(trimmed)
        } else if allowNetwork, let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            var request = URLRequest(url: url)
            request.httpShouldHandleCookies = false
            if let (data, response) = try? await session.data(for: request),
               (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true {
                raw = data
            }
        }
        guard let raw, raw.count <= maxBytes else { return nil }
        return thumbnail(raw)
    }

    static func decodeDataURL(_ string: String) -> Data? {
        guard let comma = string.firstIndex(of: ",") else { return nil }
        let header = string[..<comma].lowercased()
        guard header.hasPrefix("data:image/"), header.hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(string[string.index(after: comma)...]), options: .ignoreUnknownCharacters)
    }

    /// Center-cropped square PNG.
    static func thumbnail(_ data: Data, side: CGFloat = side) -> Data? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0,
              let rep = NSBitmapImageRep(
                  bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8,
                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                  bytesPerRow: 0, bitsPerPixel: 0
              )
        else { return nil }
        let scale = max(side / image.size.width, side / image.size.height)
        let drawn = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = NSPoint(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: origin, size: drawn), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
