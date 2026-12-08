import Foundation
import Security

/// What ChatDock and chatdock-mcp agree on to find each other: a socket in ChatDock's profile
/// folder that only this macOS user can open (0600), and a token every request must carry.
///
/// Wire format: one JSON object per line each way.
/// Request `{"id": 1, "token": "…", "method": "accounts.list", "params": {…}}`,
/// reply `{"id": 1, "result": …}` or `{"id": 1, "error": {"code": "…", "message": "…"}}`.
public enum ControlChannel {
    public static let socketName = "control.sock"
    /// Present only while AI control is turned on, so chatdock-mcp knows whether starting
    /// ChatDock would help.
    public static let tokenName = "control-token"
    public static let appBundleID = "vn.chatdock.ChatDock"
    /// Points chatdock-mcp at the profile of a ChatDock started with `-debugSupportDir`.
    public static let supportDirectoryVariable = "CHATDOCK_SUPPORT_DIR"

    public static var defaultSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ChatDock", isDirectory: true)
    }

    /// Reads the token, creating it on first use.
    public static func token(in support: URL) -> String {
        let url = support.appendingPathComponent(tokenName)
        if let existing = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           existing.count >= 32 {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        FileManager.default.createFile(atPath: url.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
        return token
    }

    public static func removeToken(in support: URL) {
        try? FileManager.default.removeItem(at: support.appendingPathComponent(tokenName))
    }
}
