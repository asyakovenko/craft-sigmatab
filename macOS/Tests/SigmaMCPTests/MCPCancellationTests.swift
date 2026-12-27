import Foundation
import SigmaCore
import SigmaMCP
import SigmaMCPWorkspace
import XCTest

@MainActor
final class MCPCancellationTests: XCTestCase {
    func testStdioCancellationStopsExportBeforeCommitAndAllowsIdenticalRetry() async throws {
        try await checkCancelledExport(stateless: false)
    }

    func testStatelessCancellationStopsExportBeforeCommitAndAllowsIdenticalRetry() async throws {
        try await checkCancelledExport(stateless: true)
    }

    private func checkCancelledExport(stateless: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let projectID = UUID()
        let sheet = Worksheet(id: 0, name: "Trial", rowCount: 0, columns: [])
        var project = SigmaProject(workbook: Workbook(name: "Trial", sheets: [sheet]))
        let access = MCPProjectAccess(projectID: projectID, sheetID: 0, canRun: false, exportDirectory: directory,
                                      commit: { _, origin in project.agentOperations.append(origin) },
                                      project: { (projectID, project) }, publish: { _, _ in })
        let (ended, finish) = AsyncStream<MCPToolResult>.makeStream()
        let server = try MCPUnixServer { request, progress in
            let result = await access.call(request) { stage in
                try await progress(stage)
                if stage.progress == stage.total {
                    try await Task.sleep(for: .seconds(5))
                }
            }
            if request.name == "export_copy" { finish.yield(result) }
            return result
        }
        defer { server.stop() }

        let (output, write) = AsyncStream<Data>.makeStream()
        let session = MCPStdioSession(call: server.client.call) { write.yield($0) }
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(10)) }
            catch { return }
            finish.finish()
            write.finish()
        }
        defer { deadline.cancel() }
        var messages = output.makeAsyncIterator()
        func send(_ json: String) async { await session.receive(Data(json.utf8)) }
        let fields = stateless ? #""io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}"# : ""
        if !stateless {
            await send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#)
            _ = try object(await messages.next())
            await send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        }
        func checkAlive(_ id: Int) async throws {
            let method = stateless ? "server/discover" : "ping"
            await send("""
                {"jsonrpc":"2.0","id":\(id),"method":"\(method)","params":{"_meta":{\(fields)}}}
                """)
            var responses = output.makeAsyncIterator()
            let reply = try object(await responses.next())
            XCTAssertEqual(reply["id"] as? Int, id)
            XCTAssertNotNil(reply["result"])
        }

        await send("""
            {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"_meta":{\(fields)},"name":"describe_project","arguments":{"projectId":"\(projectID)"}}}
            """)
        let description = try object(await messages.next())
        let result = try XCTUnwrap(description["result"] as? [String: Any])
        let data = try XCTUnwrap(result["structuredContent"] as? [String: Any])
        let revision = try XCTUnwrap(data["revision"] as? String)
        let arguments = """
            {"projectId":"\(projectID)","expectedRevision":"\(revision)","requestId":"export-1","format":"sigmatab","name":"Cancelled"}
            """
        await send("""
            {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"export_copy","arguments":\(arguments),"_meta":{\(stateless ? fields + "," : "")"progressToken":91}}}
            """)
        for phase in 1...2 {
            let message = try object(await messages.next())
            XCTAssertEqual(message["method"] as? String, "notifications/progress")
            let params = try XCTUnwrap(message["params"] as? [String: Any])
            XCTAssertEqual(params["progressToken"] as? Int, 91)
            XCTAssertEqual(params["progress"] as? Int, phase)
        }
        await send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"3"}}"#)
        try await checkAlive(4)
        await send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":3}}"#)
        var terminal = ended.makeAsyncIterator()
        let endedResult = await terminal.next()
        let cancelled = try XCTUnwrap(endedResult)
        XCTAssertEqual(try object(cancelled.body)["code"] as? String, "cancelled")
        XCTAssertTrue(project.agentOperations.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])

        try await checkAlive(5)
        let retry = await access.call(.init(name: "export_copy", arguments: Data(arguments.utf8)))
        XCTAssertFalse(retry.isError)
        XCTAssertEqual(project.agentOperations.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["Cancelled.sigmatab"])
        await session.close()
    }

    func testCancellationAtPreparedStageLeavesAnalysisAndCellsUnpublished() async throws {
        let projectID = UUID()
        let original = Worksheet(id: 0, name: "Trial", rowCount: 4, columns: [
            Column(id: "C1", name: "Measurements", kind: .numeric, values: [2, 4, 5, 7].map(Cell.number))
        ])
        let project = SigmaProject(workbook: Workbook(name: "Trial", sheets: [original]))
        let access = MCPProjectAccess(projectID: projectID, sheetID: 0, canRun: true, canEdit: true,
                                      commit: { _, _ in XCTFail("Cancelled edit was published") },
                                      project: { (projectID, project) },
                                      publish: { _, _ in XCTFail("Cancelled report was published") })
        let description = await access.call(.init(name: "describe_project", arguments: Data("""
            {"projectId":"\(projectID)"}
            """.utf8)))
        let revision = try XCTUnwrap(object(description.body)["revision"] as? String)
        let scope = """
            "projectId":"\(projectID)","sheetId":0,"expectedRevision":"\(revision)"
            """
        let calls = [
            MCPToolCall(name: "run_analysis", arguments: Data("""
                {\(scope),"requestId":"run","method":"one_sample_t","column":"C1","nullMean":0}
                """.utf8)),
            MCPToolCall(name: "update_cells", arguments: Data("""
                {\(scope),"requestId":"edit","cells":[{"row":1,"column":"C1","value":99}]}
                """.utf8))
        ]
        for call in calls {
            let result = await access.call(call) { progress in
                if progress.progress == 2 { throw CancellationError() }
            }
            XCTAssertEqual(try object(result.body)["code"] as? String, "cancelled")
        }
    }

    private func object(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
    }
}
