import Foundation
import Network
import Security

/// Proxy passwords live in the login Keychain, never in profile.json.
enum ProxyKeychain {
    private static let service = "vn.chatdock.ChatDock.proxy"

    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }

    static func password(for id: UUID) -> String? {
        var query = query(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func setPassword(_ password: String?, for id: UUID) -> Bool {
        guard let password, !password.isEmpty else {
            let status = SecItemDelete(query(id) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(password.utf8)
        let update = SecItemUpdate(query(id) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var add = query(id)
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "ChatDock proxy"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

enum ProxyFactory {
    /// Without failover a dead proxy shows a load error instead of silently going direct.
    static func configurations(for proxy: ProxySettings?, password: String?) -> [ProxyConfiguration] {
        guard let proxy, proxy.isValid, let port = NWEndpoint.Port(rawValue: UInt16(proxy.port)) else { return [] }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(proxy.host.trimmingCharacters(in: .whitespaces)), port: port)
        var configuration = switch proxy.kind {
        case .http: ProxyConfiguration(httpCONNECTProxy: endpoint)
        case .socks5: ProxyConfiguration(socksv5Proxy: endpoint)
        }
        configuration.allowFailover = false
        if !proxy.username.isEmpty {
            configuration.applyCredential(username: proxy.username, password: password ?? "")
        }
        return [configuration]
    }
}

extension Scripts {
    /// Runs in every frame before page scripts so that neither the page nor an iframe gets an
    /// unmodified RTCPeerConnection.
    static func webRTC(_ policy: WebRTCPolicy) -> String? {
        switch policy {
        case .normal:
            return nil
        case .disabled:
            return #"""
            (() => {
              for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel', 'RTCIceCandidate']) {
                try { Object.defineProperty(window, name, { value: undefined, configurable: false, writable: false }); } catch (_) {}
              }
            })();
            """#
        case .relayOnly:
            return #"""
            (() => {
              const Native = window.RTCPeerConnection;
              if (!Native) return;
              const relay = (config) => Object.assign({}, config || {}, { iceTransportPolicy: 'relay' });
              const setConfiguration = Native.prototype.setConfiguration;
              if (setConfiguration) {
                Object.defineProperty(Native.prototype, 'setConfiguration', {
                  value: function (config) { return setConfiguration.call(this, relay(config)); },
                  configurable: false, writable: false
                });
              }
              function RTCPeerConnection(config, ...rest) {
                if (!new.target) throw new TypeError("Failed to construct 'RTCPeerConnection'");
                return Reflect.construct(Native, [relay(config), ...rest], new.target);
              }
              RTCPeerConnection.prototype = Native.prototype;
              // Copied rather than inherited: Object.getPrototypeOf would hand out the native constructor.
              if (Native.generateCertificate) RTCPeerConnection.generateCertificate = Native.generateCertificate.bind(Native);
              Object.defineProperty(Native.prototype, 'constructor', { value: RTCPeerConnection, configurable: false, writable: false });
              for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection']) {
                try { Object.defineProperty(window, name, { value: RTCPeerConnection, configurable: false, writable: false }); } catch (_) {}
              }
            })();
            """#
        }
    }
}
