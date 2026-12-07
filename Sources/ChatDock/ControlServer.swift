import Foundation
import Network
import Security

/// The local socket chatdock-mcp talks to. Only this macOS user can open it (0600) and every
/// request must carry the token stored next to it, so other users and web pages cannot reach it.
///
/// Wire format: one JSON object per line each way.
/// Request `{"id": 1, "token": "…", "method": "accounts.list", "params": {…}}`,
/// reply `{"id": 1, "result": …}` or `{"id": 1, "error": {"code": "…", "message": "…"}}`.
enum ControlChannel {
    static let socketName = "control.sock"
    static let tokenName = "control-token"

    /// Reads the token, creating it on first use.
    static func token(in support: URL) -> String {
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
}

/// One request from an AI assistant, as shown in Settings. Holds no message content.
struct ControlActivity: Identifiable, Equatable {
    let id = UUID()
    var time = Date()
    let action: String
    let account: String?
    /// The conversation read or written to, if any.
    let detail: String?
    let outcome: String
    let ok: Bool
}

struct ControlError: Error, Equatable {
    let code: String
    let message: String

    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

final class ControlServer: @unchecked Sendable {
    typealias Handler = @Sendable (_ method: String, _ params: [String: Any]) async throws -> Any

    static let maxLineBytes = 1 << 20

    let socketPath: String
    private let token: Data
    private let handler: Handler
    private let queue = DispatchQueue(label: "vn.chatdock.control")
    private var listener: NWListener?

    init(socketURL: URL, token: String, handler: @escaping Handler) {
        socketPath = socketURL.path
        self.token = Data(token.utf8)
        self.handler = handler
    }

    func start() throws {
        // sockaddr_un.sun_path holds 104 bytes including the terminator.
        guard socketPath.utf8.count < 104 else { throw ControlError("path_too_long", socketPath) }
        unlink(socketPath)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: socketPath)
        let listener = try NWListener(using: parameters)
        let path = socketPath
        listener.stateUpdateHandler = { state in
            if case .ready = state { chmod(path, 0o600) }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        self.listener = listener
        listener.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        unlink(socketPath)
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[buffer.index(after: newline)...])
                if !line.isEmpty { self.handle(line, on: connection) }
            }
            if error != nil || buffer.count > Self.maxLineBytes {
                connection.cancel()
                return
            }
            // A client that half-closes still gets its replies; it just cannot send more.
            if complete { return }
            self.receive(on: connection, buffer: buffer)
        }
    }

    private func handle(_ line: Data, on connection: NWConnection) {
        guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            send(["id": NSNull(), "error": Self.describe(ControlError("bad_request", "Yêu cầu không phải JSON."))], on: connection)
            return
        }
        let id = request["id"] ?? NSNull()
        guard Self.constantTimeEqual(Data(((request["token"] as? String) ?? "").utf8), token) else {
            send(["id": id, "error": Self.describe(ControlError("unauthorized", "Sai mã truy cập ChatDock."))], on: connection)
            return
        }
        guard let method = request["method"] as? String else {
            send(["id": id, "error": Self.describe(ControlError("bad_request", "Thiếu method."))], on: connection)
            return
        }
        let params = request["params"] as? [String: Any] ?? [:]
        let handler = handler
        Task {
            var reply: [String: Any] = ["id": id]
            do {
                reply["result"] = try await handler(method, params)
            } catch let error as ControlError {
                reply["error"] = Self.describe(error)
            } catch {
                reply["error"] = Self.describe(ControlError("internal", error.localizedDescription))
            }
            self.send(reply, on: connection)
        }
    }

    private func send(_ object: [String: Any], on connection: NWConnection) {
        var data: Data
        if JSONSerialization.isValidJSONObject(object),
           let encoded = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) {
            data = encoded
        } else {
            let fallback: [String: Any] = ["id": NSNull(), "error": Self.describe(ControlError("internal", "Kết quả không chuyển được sang JSON."))]
            data = (try? JSONSerialization.data(withJSONObject: fallback)) ?? Data("{}".utf8)
        }
        data.append(0x0A)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private static func describe(_ error: ControlError) -> [String: Any] {
        ["code": error.code, "message": error.message]
    }

    static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for (x, y) in zip(a, b) { difference |= x ^ y }
        return difference == 0
    }
}
