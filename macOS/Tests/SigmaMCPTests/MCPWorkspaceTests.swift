import AppKit
import Foundation
import SigmaCore
import SigmaMCP
import XCTest
@testable import CraftSigmaTab

@MainActor
final class MCPWorkspaceTests: XCTestCase {
    func testPackagedProcessPublishesIntoTheOpenWorkspaceAndLosesAccessWhenRevoked() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: true)
        defer { workspace.revokeMCPAccess() }

        let projectID = workspace.projectID.uuidString
        let grant = try XCTUnwrap(workspace.mcpGrant)
        let client = grant.server.client
        let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("CraftSigmaTabMCP")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: binary.path))
        let sheetID = sheet.id
        let resultID = try await Task.detached { [binary, client, projectID, sheetID] in
            try MCPWorkspaceTests.runClient(binary: binary, client: client, projectID: projectID, sheetID: sheetID)
        }.value

        XCTAssertEqual(workspace.project?.runs.first?.id, resultID)
        XCTAssertEqual(workspace.project?.runs.count, 1)
        XCTAssertEqual(workspace.selection, .result(resultID))
        XCTAssertTrue(workspace.dirty)
        XCTAssertEqual(workspace.project?.sessionHistory.first?.agentOrigin?.resultId, resultID)

        workspace.dirty = false
        workspace.openDemo()
        XCTAssertNil(workspace.mcpGrant)
        let denied = await client.call(.init(name: "list_projects", arguments: Data("{}".utf8)))
        XCTAssertTrue(denied.isError)
    }

    private nonisolated static func runClient(binary: URL, client: MCPUnixClient, projectID: String, sheetID: Int) throws -> UUID {
        let process = Process()
        let toServer = Pipe()
        let fromServer = Pipe()
        process.executableURL = binary
        process.arguments = [client.path]
        process.environment = ["CRAFT_SIGMATAB_MCP_TOKEN": client.token.uuidString]
        process.standardInput = toServer
        process.standardOutput = fromServer
        try process.run()
        defer {
            try? toServer.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }

        func send(_ message: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: message) + Data([0x0A])
            try toServer.fileHandleForWriting.write(contentsOf: data)
        }

        func reply() throws -> [String: Any] {
            var line = Data()
            while let byte = try fromServer.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte != Data([0x0A]) {
                line.append(byte)
            }
            let message = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
            return try XCTUnwrap(message["result"] as? [String: Any])
        }

        func tool(_ id: Int, _ name: String, _ arguments: [String: Any]) throws -> [String: Any] {
            try send(["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": name, "arguments": arguments]])
            let result = try reply()
            XCTAssertEqual(result["isError"] as? Bool, false, "\(result)")
            return try XCTUnwrap(result["structuredContent"] as? [String: Any])
        }

        try send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [
            "protocolVersion": "2025-11-25", "capabilities": [:] as [String: Any],
            "clientInfo": ["name": "Workspace test", "version": "1"]
        ]])
        XCTAssertEqual(try reply()["protocolVersion"] as? String, "2025-11-25")
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        let read = try tool(2, "read_range", [
            "projectId": projectID, "sheetId": sheetID, "columns": ["C1", "C2"], "startRow": 1, "rowCount": 1
        ])
        let rows = try XCTUnwrap(read["rows"] as? [[Any]])
        XCTAssertEqual(rows.first?.first as? Double, 12.1)
        XCTAssertEqual(rows.first?.last as? String, "А")
        let arguments: [String: Any] = [
            "projectId": projectID, "sheetId": sheetID, "column": "C1", "method": "one_sample_t", "nullMean": 12,
            "expectedRevision": try XCTUnwrap(read["revision"] as? String), "requestId": "workspace-test"
        ]
        let run = try tool(3, "run_analysis", arguments)
        let id = try XCTUnwrap(run["resultId"] as? String)
        XCTAssertEqual(try tool(4, "run_analysis", arguments)["resultId"] as? String, id)
        return try XCTUnwrap(UUID(uuidString: id))
    }
}
