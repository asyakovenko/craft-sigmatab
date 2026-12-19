import Foundation
import SigmaMCP
import XCTest

@MainActor
final class MCPTransportTests: XCTestCase {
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
