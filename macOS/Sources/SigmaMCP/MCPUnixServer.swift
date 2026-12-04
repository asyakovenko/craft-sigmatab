import Foundation
import Network
import os

private struct Envelope: Codable {
    let token: UUID
    let request: MCPToolCall
}

public struct MCPUnixClient: Sendable {
    public let path: String
    public let token: UUID

    public init(path: String, token: UUID) {
        self.path = path
        self.token = token
    }

    public func call(_ request: MCPToolCall) async -> MCPToolResult {
        // Validate before passing the path to the system socket API.
        guard path.hasPrefix("/"), !path.utf8.contains(0), path.utf8.count < 104 else {
            return .failure("connection_unavailable", "The local socket path is invalid.")
        }
        let connection = NWConnection(to: .unix(path: path), using: .tcp)
        return await withTaskCancellationHandler {
            LocalFrame.start(connection, cancelIfWaiting: true)
            defer { connection.cancel() }
            do {
                let packet = try JSONEncoder().encode(Envelope(token: token, request: request))
                try await LocalFrame.send(packet, over: connection)
                let body = try await LocalFrame.receive(over: connection)
                return try JSONDecoder().decode(MCPToolResult.self, from: body)
            } catch {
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

    public init(handle: @escaping @Sendable (MCPToolCall) async -> MCPToolResult) throws {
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
        listener.newConnectionHandler = { connection in
            LocalFrame.start(connection)
            Task {
                defer { connection.cancel() }
                do {
                    let bytes = try await LocalFrame.receive(over: connection)
                    let envelope = try JSONDecoder().decode(Envelope.self, from: bytes)
                    let result: MCPToolResult
                    if envelope.token == token {
                        result = await handle(envelope.request)
                    } else {
                        result = .failure("access_denied", "The connection does not have a valid grant.")
                    }
                    try await LocalFrame.send(JSONEncoder().encode(result), over: connection)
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
        listener.cancel()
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
        queue.asyncAfter(deadline: .now() + 20) { [weak connection] in connection?.cancel() }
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
