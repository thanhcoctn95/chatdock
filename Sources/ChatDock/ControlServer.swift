import ChatDockShared
import Foundation
import Network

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

/// The local socket chatdock-mcp talks to (see `ControlChannel` for the wire format). Only this
/// macOS user can open it and every request must carry the token, so other users and web pages
/// cannot reach it.
final class ControlServer: @unchecked Sendable {
    typealias Handler = @Sendable (_ method: String, _ params: [String: Any]) async throws -> Any

    static let maxLineBytes = 1 << 20

    let socketPath: String
    private let token: Data
    private let handler: Handler
    /// Called when the listener stops working after it started.
    private let onFailure: @Sendable (String) -> Void
    /// Owns `listener` and `clients`.
    private let queue = DispatchQueue(label: "vn.chatdock.control")
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]

    /// Only touched on `queue`.
    private final class Client: @unchecked Sendable {
        let connection: NWConnection
        /// Requests still running plus replies not yet handed to the socket.
        var pending = 0
        /// The peer has closed its side and will send nothing more.
        var finished = false
        /// Running channel.next long polls, stopped when the peer goes away.
        var polls: [UUID: Task<Void, Never>] = [:]

        func stopPolls() {
            for poll in polls.values { poll.cancel() }
            polls.removeAll()
        }

        init(_ connection: NWConnection) {
            self.connection = connection
        }
    }

    init(socketURL: URL, token: String, onFailure: @escaping @Sendable (String) -> Void = { _ in }, handler: @escaping Handler) {
        socketPath = socketURL.path
        self.token = Data(token.utf8)
        self.onFailure = onFailure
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
        let onFailure = onFailure
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: chmod(path, 0o600)
            case .failed(let error): onFailure(String(describing: error))
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        queue.sync { self.listener = listener }
        listener.start(queue: queue)
    }

    /// Closes the socket and every open connection; requests already running cannot reply.
    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            for client in clients.values {
                client.stopPolls()
                client.connection.cancel()
            }
            clients.removeAll()
        }
        unlink(socketPath)
    }

    private func accept(_ connection: NWConnection) {
        let client = Client(connection)
        let key = ObjectIdentifier(connection)
        clients[key] = client
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed:
                connection.cancel()
            case .cancelled:
                connection.stateUpdateHandler = nil
                self?.clients[key]?.stopPolls()
                self?.clients[key] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        receive(client, buffer: Data())
    }

    private func receive(_ client: Client, buffer: Data) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[buffer.index(after: newline)...])
                if !line.isEmpty { self.handle(line, from: client) }
            }
            if error != nil || buffer.count > Self.maxLineBytes {
                client.connection.cancel()
                return
            }
            if complete {
                // A client that half-closes still gets its replies; the connection closes after the last one.
                // chatdock-mcp never half-closes, so an end of input during a long poll means it is gone, and
                // the poll would only keep checking the inbox for nobody.
                client.finished = true
                client.stopPolls()
                self.closeIfDone(client)
                return
            }
            self.receive(client, buffer: buffer)
        }
    }

    private func handle(_ line: Data, from client: Client) {
        guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            reply(["id": NSNull(), "error": Self.describe(ControlError("bad_request", "Yêu cầu không phải JSON."))], to: client)
            return
        }
        let id = request["id"] ?? NSNull()
        guard Self.constantTimeEqual(Data(((request["token"] as? String) ?? "").utf8), token) else {
            reply(["id": id, "error": Self.describe(ControlError("unauthorized", "Sai mã truy cập ChatDock."))], to: client)
            return
        }
        guard let method = request["method"] as? String else {
            reply(["id": id, "error": Self.describe(ControlError("bad_request", "Thiếu method."))], to: client)
            return
        }
        let params = request["params"] as? [String: Any] ?? [:]
        let handler = handler
        client.pending += 1
        let poll = UUID()
        let task = Task {
            var result: [String: Any] = ["id": id]
            do {
                result["result"] = try await handler(method, params)
            } catch let error as ControlError {
                result["error"] = Self.describe(error)
            } catch {
                result["error"] = Self.describe(ControlError("internal", error.localizedDescription))
            }
            let reply = result
            self.queue.async {
                client.polls[poll] = nil
                self.reply(reply, to: client)
                client.pending -= 1
                self.closeIfDone(client)
            }
        }
        // Only long polls: a send may already be waiting for the user's confirmation and must finish.
        if method == "channel.next" { client.polls[poll] = task }
    }

    /// Runs on `queue`.
    private func reply(_ object: [String: Any], to client: Client) {
        var data: Data
        if JSONSerialization.isValidJSONObject(object),
           let encoded = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) {
            data = encoded
        } else {
            let fallback: [String: Any] = ["id": NSNull(), "error": Self.describe(ControlError("internal", "Kết quả không chuyển được sang JSON."))]
            data = (try? JSONSerialization.data(withJSONObject: fallback)) ?? Data("{}".utf8)
        }
        data.append(0x0A)
        client.pending += 1
        client.connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            client.pending -= 1
            self?.closeIfDone(client)
        })
    }

    private func closeIfDone(_ client: Client) {
        if client.finished && client.pending == 0 { client.connection.cancel() }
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
