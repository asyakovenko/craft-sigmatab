import Darwin
import Foundation
import SigmaMCP
import XCTest

@MainActor
final class MCPTransportTests: XCTestCase {
    func testProcessRejectsInvalidEncodingAndOversizedLinesThenReadsNextRequest() throws {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("CraftSigmaTabMCP")
        process.arguments = ["/unused-sigmatab-stream-test"]
        process.environment = ["CRAFT_SIGMATAB_MCP_TOKEN": UUID().uuidString]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }

        let ping = Data(#"{"jsonrpc":"2.0","id":9,"method":"ping"}"#.utf8)
        let limit = ping + Data(repeating: 32, count: 65_536 - ping.count)
        let invalid = Data(#"{"jsonrpc":"2.0","id":""#.utf8) + Data([0xff]) + Data(#"","method":"ping"}"#.utf8)
        try input.fileHandleForWriting.write(contentsOf: limit + Data("\r\n".utf8))
        var reply = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        XCTAssertEqual(poll(&reply, 1, 5_000), 1, "The client must receive a reply before closing stdin.")
        try input.fileHandleForWriting.write(contentsOf: limit + Data(" \n".utf8))
        try input.fileHandleForWriting.write(contentsOf: limit + ping + Data([10]) + invalid + Data([10]))
        let utf16 = try XCTUnwrap(String(decoding: ping, as: UTF8.self).data(using: .utf16LittleEndian))
        try input.fileHandleForWriting.write(contentsOf: utf16 + Data([10]) + ping)
        try input.fileHandleForWriting.close()
        let data = try XCTUnwrap(try output.fileHandleForReading.readToEnd())
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let messages = try data.split(separator: 10).map { try XCTUnwrap(try object(Data($0))) }
        XCTAssertEqual(messages.compactMap { $0["id"] as? Int }, [9, 9])
        XCTAssertEqual(messages.compactMap { ($0["error"] as? [String: Any])?["code"] as? Int }, Array(repeating: -32700, count: 4))
        XCTAssertEqual(messages.count, 6)
    }

    func testStatelessToolsNeedMetadataOnEveryRequestAndNeverCacheProjectData() async throws {
        let server = try MCPUnixServer { request, _ in
            XCTAssertEqual(request.name, "list_projects")
            return .init(body: Data(#"{"projects":[]}"#.utf8), isError: false)
        }
        defer { server.stop() }
        let (output, write) = AsyncStream<Data>.makeStream()
        let deadline = Task { try await Task.sleep(for: .seconds(5)); write.finish() }
        defer { deadline.cancel() }
        let session = MCPStdioSession(serverVersion: "1.0.0-beta.2", call: server.client.call) { write.yield($0) }
        var id = 0
        let version = "io.modelcontextprotocol/protocolVersion"
        let capabilities = "io.modelcontextprotocol/clientCapabilities"
        let metadata: [String: Any] = [version: "2026-07-28", capabilities: [String: Any]()]
        func send(_ method: String, _ meta: [String: Any]) async throws -> [String: Any] {
            id += 1
            var params: [String: Any] = ["_meta": meta]
            if method == "tools/call" { params["name"] = "list_projects" }
            let request: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
            await session.receive(try JSONSerialization.data(withJSONObject: request))
            var messages = output.makeAsyncIterator()
            let data = await messages.next()
            let reply = try XCTUnwrap(try object(data))
            XCTAssertEqual(reply["id"] as? Int, id)
            return reply
        }
        let direct = try await send("tools/call", metadata)
        let result = try XCTUnwrap(direct["result"] as? [String: Any])
        XCTAssertEqual(result["resultType"] as? String, "complete")
        XCTAssertEqual(result["isError"] as? Bool, false)
        XCTAssertNil(result["ttlMs"])
        XCTAssertNil(result["cacheScope"])
        for invalid in [[:], [version: "2026-07-28"], [capabilities: [:]], [version: "2026-07-28", capabilities: false]] as [[String: Any]] {
            let reply = try await send("tools/call", invalid)
            XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, -32602)
        }
        let unknown = try await send("server/discover", [version: "2099-01-01", capabilities: [:]])
        let error = try XCTUnwrap(unknown["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? Int, -32022)
        let detail = try XCTUnwrap(error["data"] as? [String: Any])
        XCTAssertEqual(detail["requested"] as? String, "2099-01-01")
        for method in ["server/discover", "tools/list"] {
            let reply = try await send(method, metadata)
            let info = try XCTUnwrap(reply["result"] as? [String: Any])
            XCTAssertEqual(info["resultType"] as? String, "complete")
            XCTAssertEqual(info["cacheScope"] as? String, "private")
            XCTAssertGreaterThan(info["ttlMs"] as? Int ?? 0, 0)
            let meta = try XCTUnwrap(info["_meta"] as? [String: Any])
            XCTAssertEqual((meta["io.modelcontextprotocol/serverInfo"] as? [String: String])?["version"], "1.0.0-beta.2")
            if method == "server/discover" {
                let versions = try XCTUnwrap(info["supportedVersions"] as? [String])
                XCTAssertEqual(versions.first, "2026-07-28")
                XCTAssertEqual(versions, detail["supported"] as? [String])
                XCTAssertNotNil((info["capabilities"] as? [String: Any])?["tools"])
            } else {
                XCTAssertEqual((info["tools"] as? [[String: Any]])?.count, 9)
                XCTAssertLessThanOrEqual(try JSONSerialization.data(withJSONObject: info).count, 5500)
            }
        }
        server.stop()
        let revoked = try await send("tools/call", metadata)
        XCTAssertEqual((revoked["result"] as? [String: Any])?["isError"] as? Bool, true)
        await session.close()
    }

    func testStdioHandshakeAndRealToolResultThroughUnixSocket() async throws {
        let server = try MCPUnixServer { request, _ in
            XCTAssertEqual(request.name, "list_projects")
            XCTAssertEqual(request.arguments, Data("{}".utf8))
            return .init(body: Data(#"{"projects":[]}"#.utf8), isError: false)
        }
        defer { server.stop() }

        let (output, write) = AsyncStream<Data>.makeStream()
        let protocolSession = MCPStdioSession(serverVersion: "1.0.0-beta.1", call: server.client.call) { write.yield($0) }
        var messages = output.makeAsyncIterator()
        await protocolSession.receive(Data("""
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}
            """.utf8))
        let initializedResponse = await messages.next()
        let initialize = try XCTUnwrap(try object(initializedResponse))
        let capabilities = try XCTUnwrap(initialize["result"] as? [String: Any])
        XCTAssertEqual(capabilities["protocolVersion"] as? String, "2025-11-25")
        XCTAssertEqual(capabilities["serverInfo"] as? [String: String],
                       ["name": "craft-sigmatab", "version": "1.0.0-beta.1"])

        await protocolSession.receive(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
        await protocolSession.receive(Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#.utf8))
        let listed = await messages.next()
        let list = try XCTUnwrap(try object(listed)?["result"] as? [String: Any])
        XCTAssertTrue((list["tools"] as? [[String: Any]])?.contains { $0["name"] as? String == "read_range" } == true)

        await protocolSession.receive(Data("""
            {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_projects","arguments":{}}}
            """.utf8))
        let schemaBytes = try JSONSerialization.data(withJSONObject: list).count
        print("tools/list bytes", schemaBytes)
        XCTAssertLessThanOrEqual(schemaBytes, 5500)
        let tools = try XCTUnwrap(list["tools"] as? [[String: Any]])
        XCTAssertTrue(tools.contains { $0["name"] as? String == "profile_columns" })
        let called = await messages.next()
        let result = try XCTUnwrap(try object(called)?["result"] as? [String: Any])
        XCTAssertEqual((result["structuredContent"] as? [String: Any])?["projects"] as? [String], [])
        XCTAssertEqual(result["isError"] as? Bool, false)

        let wrong = MCPUnixClient(path: server.client.path, token: UUID())
        let denied = await wrong.call(.init(name: "list_projects", arguments: Data("{}".utf8)))
        XCTAssertTrue(denied.isError)
        XCTAssertEqual(try object(denied.body)?["code"] as? String, "access_denied")

        let path = server.client.path
        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        let stopped = await server.client.call(.init(name: "list_projects", arguments: Data("{}".utf8)))
        XCTAssertTrue(stopped.isError)
        await protocolSession.close()
    }

    private func object(_ data: Data?) throws -> [String: Any]? {
        try data.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
