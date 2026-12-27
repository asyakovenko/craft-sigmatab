import Foundation
import Network
import os

public struct MCPToolCall: Codable, Sendable {
    public let name: String
    public let arguments: Data

    public init(name: String, arguments: Data) {
        self.name = name
        self.arguments = arguments
    }
}

public struct MCPToolResult: Codable, Equatable, Sendable {
    public let body: Data
    public let isError: Bool

    public init(body: Data, isError: Bool) {
        self.body = body
        self.isError = isError
    }

    package static func failure(_ code: String, _ message: String) -> Self {
        let data = try? JSONSerialization.data(withJSONObject: ["code": code, "message": message], options: [.sortedKeys])
        return Self(body: data ?? Data(#"{"code":"internal_error"}"#.utf8), isError: true)
    }
}

private struct Envelope: Codable {
    let token: UUID
    let request: MCPToolCall
}

public struct MCPProgress: Codable, Sendable {
    public let progress: Int
    public let total: Int
    public let message: String

    public init(progress: Int, total: Int, message: String) {
        self.progress = progress
        self.total = total
        self.message = message
    }
}

public typealias MCPProgressSink = @Sendable (MCPProgress) async throws -> Void
public typealias MCPToolHandler = @Sendable (MCPToolCall, @escaping MCPProgressSink) async -> MCPToolResult

private enum LocalReply: Codable {
    case progress(MCPProgress)
    case result(MCPToolResult)
}

public struct MCPUnixClient: Sendable {
    public let path: String
    public let token: UUID

    public init(path: String, token: UUID) {
        self.path = path
        self.token = token
    }

    public func call(_ request: MCPToolCall) async -> MCPToolResult {
        await call(request, progress: { _ in })
    }

    public func call(_ request: MCPToolCall, progress: @escaping MCPProgressSink) async -> MCPToolResult {
        // Validate before passing the path to the system socket API.
        guard path.hasPrefix("/"), !path.utf8.contains(0), path.utf8.count < 104 else {
            return .failure("connection_unavailable", "The local socket path is invalid.")
        }
        let connection = NWConnection(to: .unix(path: path), using: .tcp)
        return await withTaskCancellationHandler {
            LocalFrame.start(connection, cancelIfWaiting: true)
            let deadline = LocalFrame.handshakeDeadline(connection)
            defer {
                deadline.cancel()
                connection.cancel()
            }
            do {
                try Task.checkCancellation()
                let packet = try JSONEncoder().encode(Envelope(token: token, request: request))
                try await LocalFrame.send(packet, over: connection)
                deadline.cancel()
                while true {
                    let body = try await LocalFrame.receive(over: connection)
                    try Task.checkCancellation()
                    switch try JSONDecoder().decode(LocalReply.self, from: body) {
                    case .progress(let update): try await progress(update)
                    case .result(let result): return result
                    }
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    return .failure("cancelled", "The operation was cancelled.")
                }
                return .failure("connection_unavailable", "The shared worksheet is unavailable. Check the grant in Craft SigmaTab.")
            }
        } onCancel: {
            connection.cancel()
        }
    }
}

public final class MCPUnixServer: Sendable {
    public let client: MCPUnixClient
    private let listener: NWListener
    private let directory: URL
    private let connections = OSAllocatedUnfairLock(initialState: Connections())

    private struct Connections {
        var accepting = true
        var clients: [ObjectIdentifier: NWConnection] = [:]
    }

    public init(handle: @escaping MCPToolHandler) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sigma-\(UUID().uuidString)", isDirectory: true)
        let path = folder.appendingPathComponent("mcp").path
        guard path.utf8.count < 104 else { throw CocoaError(.fileWriteInvalidFileName) }
        let token = UUID()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        do {
            listener = try NWListener(using: parameters)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        client = MCPUnixClient(path: path, token: token)
        directory = folder
        listener.newConnectionHandler = { [connections] connection in
            let id = ObjectIdentifier(connection)
            let accepted = connections.withLock { state in
                guard state.accepting else { return false }
                state.clients[id] = connection
                return true
            }
            guard accepted else {
                connection.cancel()
                return
            }
            LocalFrame.start(connection)
            let deadline = LocalFrame.handshakeDeadline(connection)
            Task {
                defer {
                    deadline.cancel()
                    connection.cancel()
                    connections.withLock { _ = $0.clients.removeValue(forKey: id) }
                }
                do {
                    let bytes = try await LocalFrame.receive(over: connection)
                    let envelope = try JSONDecoder().decode(Envelope.self, from: bytes)
                    deadline.cancel()
                    guard envelope.token == token else {
                        let denied = MCPToolResult.failure("access_denied", "The connection does not have a valid grant.")
                        try await LocalFrame.send(JSONEncoder().encode(LocalReply.result(denied)), over: connection)
                        return
                    }

                    let operation = Task {
                        await handle(envelope.request) { progress in
                            try Task.checkCancellation()
                            let frame = try JSONEncoder().encode(LocalReply.progress(progress))
                            try await LocalFrame.send(frame, over: connection)
                        }
                    }
                    // Each socket carries one request. Client cancellation closes that socket.
                    let disconnect = Task {
                        await LocalFrame.waitForDisconnect(connection)
                        operation.cancel()
                    }
                    defer {
                        connection.cancel()
                        disconnect.cancel()
                    }
                    let result = await operation.value
                    guard !operation.isCancelled else { return }
                    try await LocalFrame.send(JSONEncoder().encode(LocalReply.result(result)), over: connection)
                } catch {
                    // A broken or oversized frame ends this connection.
                }
            }
        }

        let ready = DispatchSemaphore(value: 0)
        let bound = OSAllocatedUnfairLock(initialState: false)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                bound.withLock { $0 = true }
                ready.signal()
            case .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.start(queue: LocalFrame.queue)
        guard ready.wait(timeout: .now() + 2) == .success, bound.withLock({ $0 }) else {
            stop()
            throw CocoaError(.fileWriteUnknown)
        }
    }

    public func stop() {
        let clients = connections.withLock { state in
            state.accepting = false
            let clients = Array(state.clients.values)
            state.clients.removeAll()
            return clients
        }
        listener.cancel()
        for connection in clients { connection.cancel() }
        try? FileManager.default.removeItem(at: directory)
    }

    deinit { stop() }
}

private enum LocalFrame {
    static let queue = DispatchQueue(label: "app.craft.sigmatab.mcp")
    private static let limit = 1_048_576

    static func start(_ connection: NWConnection, cancelIfWaiting: Bool = false) {
        if cancelIfWaiting {
            connection.stateUpdateHandler = { [weak connection] state in
                if case .waiting = state { connection?.cancel() }
            }
        }
        connection.start(queue: queue)
    }

    static func handshakeDeadline(_ connection: NWConnection) -> DispatchWorkItem {
        let timeout = DispatchWorkItem { [weak connection] in connection?.cancel() }
        queue.asyncAfter(deadline: .now() + 20, execute: timeout)
        return timeout
    }

    static func waitForDisconnect(_ connection: NWConnection) async {
        _ = try? await receive(1, over: connection)
    }

    static func send(_ bytes: Data, over connection: NWConnection) async throws {
        guard (1...limit).contains(bytes.count) else { throw CocoaError(.fileWriteUnknown) }
        var length = UInt32(bytes.count).bigEndian
        var data = withUnsafeBytes(of: &length) { Data($0) }
        data.append(bytes)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    static func receive(over connection: NWConnection) async throws -> Data {
        let header = try await receive(4, over: connection)
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...limit).contains(length) else { throw CocoaError(.fileReadCorruptFile) }
        return try await receive(length, over: connection)
    }

    private static func receive(_ size: Int, over connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: size, maximumLength: size) { data, _, _, error in
                if let error { continuation.resume(throwing: error) }
                else if let data, data.count == size { continuation.resume(returning: data) }
                else { continuation.resume(throwing: CocoaError(.fileReadCorruptFile)) }
            }
        }
    }
}
