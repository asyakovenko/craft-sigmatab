import AppKit
import Foundation
import SigmaCore
import SigmaMCP
import SigmaMCPWorkspace
import SwiftUI
import XCTest
@testable import CraftSigmaTab

@MainActor
final class MCPWorkspaceTests: XCTestCase {
    func testPackagedProcessPublishesIntoTheOpenWorkspaceAndLosesAccessWhenRevoked() async throws {
        _ = NSApplication.shared
        let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("CraftSigmaTabMCP")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: binary.path))
        if ProcessInfo.processInfo.environment["SIGMATAB_MCP_DEMO"] == "1" {
            try await exerciseDemo(binary: binary)
        }
        if ProcessInfo.processInfo.environment["SIGMATAB_MCP_BENCH"] == "1" {
            try await benchmarkLargeSheet(binary: binary)
        }
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: true, canEdit: true, exportDirectory: directory)
        defer {
            workspace.revokeMCPAccess()
            try? FileManager.default.removeItem(at: directory)
        }

        let projectID = workspace.projectID.uuidString
        let grant = try XCTUnwrap(workspace.mcpGrant)
        let client = grant.server.client
        let sheetID = sheet.id
        let resultID = try await Task.detached { [binary, client, projectID, sheetID] in
            try MCPWorkspaceTests.runClient(binary: binary, client: client, projectID: projectID, sheetID: sheetID)
        }.value

        XCTAssertNotNil(resultID)
        XCTAssertEqual(workspace.project?.runs.first?.id, resultID)
        XCTAssertEqual(workspace.project?.runs.count, 1)
        XCTAssertEqual(workspace.selection, .result(try XCTUnwrap(resultID)))
        XCTAssertTrue(workspace.dirty)
        XCTAssertEqual(workspace.project?.sessionHistory.first?.agentOrigin?.resultId, resultID)
        XCTAssertEqual(workspace.activeSheet?.columns[1].values[0], .text("Edited by MCP"))
        let copy = try WorkbookReading.openProject(directory.appendingPathComponent("AgentCopy.sigmatab"))
        XCTAssertEqual(copy.runs.first?.id, resultID)
        let savedP = try XCTUnwrap(copy.runs.first?.metrics.first { $0.name == "p-value" }?.value)
        XCTAssertEqual(savedP, 0.01505373994409086, accuracy: 1e-14)
        XCTAssertEqual(copy.sessionHistory.first?.agentOrigin?.resultId, resultID)
        XCTAssertEqual(copy.workbook.sheets[0].columns[1].values[0], .text("Edited by MCP"))
        XCTAssertEqual(copy.agentOperations.map(\.method), ["update_cells", "export_copy"])

        workspace.dirty = false
        workspace.openDemo()
        XCTAssertNil(workspace.mcpGrant)
        let denied = await client.call(.init(name: "list_projects", arguments: Data("{}".utf8)))
        XCTAssertTrue(denied.isError)
    }

    // Opt in from a terminal to exercise the real stdio server with a synthetic sheet.
    private func exerciseDemo(binary: URL) async throws {
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: true, canDescribe: true, canGraph: true)
        defer { workspace.revokeMCPAccess() }
        let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = "Craft SigmaTab · MCP Demo"
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.center()
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        let child = Process()
        child.executableURL = binary
        child.arguments = [client.path]
        child.environment = ["CRAFT_SIGMATAB_MCP_TOKEN": client.token.uuidString]
        child.standardInput = FileHandle.standardInput
        child.standardOutput = FileHandle.standardOutput
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        print("MCP demo ready, window PID", ProcessInfo.processInfo.processIdentifier)
        let deadline = ContinuousClock.now + .seconds(600)
        while child.isRunning && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(child.isRunning, "Demo exceeded ten minutes")
        let project = try XCTUnwrap(workspace.project)
        XCTAssertEqual(project.workbook.sheets.first, sheet)
        XCTAssertEqual(project.sessionHistory.compactMap { $0.agentOrigin?.method }, ["describe", "histogram"])
        XCTAssertEqual(project.runs.count, 2)
        let last = try XCTUnwrap(project.runs.last)
        XCTAssertEqual(workspace.selection, .result(last.id))
        XCTAssertEqual(last.histogram.reduce(0) { $0 + $1.count }, 24)
    }

    private func benchmarkLargeSheet(binary: URL) async throws {
        let count = 10_000
        let ys = (0..<count).map { Cell.number(Double($0 % 100)) }
        let labels = (0..<count).map { Cell.text($0.isMultiple(of: 2) ? "А" : "Б") }
        let large = Worksheet(id: 1, name: "Synthetic", rowCount: count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: ys),
            Column(id: "C2", name: "Group", kind: .text, values: labels)
        ])
        let id = UUID()
        let book = SigmaProject(workbook: Workbook(name: "Bench", sheets: [large]))
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: false) {
            (id, book)
        } publish: { _, _ in XCTFail("Read only") }
        let server = try MCPUnixServer { request, progress in
            await access.call(request, progress: progress)
        }
        defer { server.stop() }
        let client = server.client
        _ = try await Task.detached {
            try MCPWorkspaceTests.runClient(binary: binary, client: client, projectID: id.uuidString,
                                            sheetID: 1, benchmarkRows: count)
        }.value
    }

    private nonisolated static func runClient(binary: URL, client: MCPUnixClient, projectID: String, sheetID: Int, benchmarkRows: Int? = nil) throws -> UUID? {
        let process = Process()
        let toServer = Pipe()
        let fromServer = Pipe()
        process.executableURL = binary
        process.arguments = [client.path]
        process.environment = ["CRAFT_SIGMATAB_MCP_TOKEN": client.token.uuidString]
        process.standardInput = toServer
        process.standardOutput = fromServer
        let started = DispatchTime.now().uptimeNanoseconds
        try process.run()
        defer {
            try? toServer.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }

        var requestBytes = 0
        func send(_ message: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: message) + Data([0x0A])
            try toServer.fileHandleForWriting.write(contentsOf: data)
            requestBytes = data.count
        }

        var replyBytes = 0
        func reply() throws -> [String: Any] {
            var line = Data()
            // One outstanding request, no progress notifications in this client.
            while line.last != 0x0A {
                let chunk = fromServer.fileHandleForReading.availableData
                guard !chunk.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                line.append(chunk)
            }
            replyBytes = line.count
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
        let handshake = try reply()
        XCTAssertEqual(handshake["protocolVersion"] as? String, "2025-11-25")
        XCTAssertEqual((handshake["serverInfo"] as? [String: String])?["version"], "0.0.0-dev")
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        if ProcessInfo.processInfo.environment["SIGMATAB_MCP_BENCH"] == "1" {
            print("MCP launch through initialize (us)", (DispatchTime.now().uptimeNanoseconds - started) / 1000)
            // Cumulative peak of the stdio process, not the workspace or a per-call allocation.
            func logPeak(_ method: String, _ stage: String) {
                var usage = rusage_info_v4()
                let status = withUnsafeMutablePointer(to: &usage) {
                    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                        proc_pid_rusage(process.processIdentifier, RUSAGE_INFO_V4, $0)
                    }
                }
                XCTAssertEqual(status, 0)
                XCTAssertGreaterThan(usage.ri_lifetime_max_phys_footprint, 0)
                print("MCP stdio", method, stage, "peak footprint bytes", usage.ri_lifetime_max_phys_footprint)
            }
            logPeak("initialize", "ready")
            let rowCount = benchmarkRows ?? 24
            print("MCP rows", rowCount)
            let base: [String: Any] = ["projectId": projectID, "sheetId": sheetID, "columns": ["C1", "C2"]]
            var sizes: [Int] = []
            for name in ["read_range", "profile_columns"] {
                var timings: [UInt64] = []
                var sent = 0, received = 0
                let calls = name == "read_range" ? (rowCount + 99) / 100 : 1
                for i in 0...40 {
                    sent = 0
                    received = 0
                    let start = DispatchTime.now().uptimeNanoseconds
                    for page in 0..<calls {
                        var args = base
                        if name == "read_range" {
                            args["startRow"] = 1 + page * 100
                            args["rowCount"] = min(100, rowCount - page * 100)
                        }
                        let response = try tool(100 + i * calls + page, name, args)
                        sent += requestBytes
                        received += replyBytes
                        XCTAssertNotNil(response["revision"])
                        if name == "profile_columns" {
                            XCTAssertEqual(response["rowCount"] as? Int, rowCount)
                        } else {
                            XCTAssertEqual((response["rows"] as? [[Any]])?.count, args["rowCount"] as? Int)
                        }
                    }
                    let micros = (DispatchTime.now().uptimeNanoseconds - start) / 1000
                    if i == 0 {
                        print("MCP", name, "first (us)", micros)
                        logPeak(name, "first")
                    } else { timings.append(micros) }
                }
                logPeak(name, "warm")
                timings.sort()
                print("MCP", name, "calls", calls, "request bytes", sent, "reply bytes", received,
                      "wire bytes", sent + received, "p50/p95 (us)", timings[19], timings[37])
                sizes.append(sent + received)
            }
            if benchmarkRows != nil {
                XCTAssertLessThan(sizes[1] * 100, sizes[0])
                return nil
            }
            XCTAssertLessThan(sizes[1], sizes[0])
        }
        let unavailable = try tool(10, "list_analyses", ["projectId": projectID, "method": "histogram"])
        XCTAssertEqual((unavailable["analyses"] as? [Any])?.count, 0)
        let page = try tool(7, "describe_project", ["projectId": projectID, "columnLimit": 1])
        let first = try XCTUnwrap((page["sheets"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["nextOffset"] as? Int, 1)
        let profile = try tool(8, "profile_columns", [
            "projectId": projectID, "sheetId": sheetID, "columns": ["C1", "C2"]
        ])
        XCTAssertEqual(profile["revision"] as? String, page["revision"] as? String)
        XCTAssertEqual((profile["columns"] as? [[String: Any]])?.count, 2)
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
        let check = try tool(9, "run_analysis", arguments.merging(["mode": "check"]) { _, b in b })
        XCTAssertEqual(check["parametersValid"] as? Bool, true)
        let preview = try tool(11, "run_analysis", arguments.merging(["mode": "preview"]) { _, b in b })
        XCTAssertEqual(preview["revision"] as? String, read["revision"] as? String)
        XCTAssertNil(preview["resultId"])
        // Invert the independent t distribution (exchange.py) on the 24 demo readings.
        // Adjacent null means straddle alpha even though both p-values display as 0.05.
        let boundary = 11.950375499311383
        for (index, mu) in [boundary.nextDown, boundary].enumerated() {
            var probe = arguments
            probe["mode"] = "preview"
            probe["nullMean"] = mu
            probe["requestId"] = "threshold-\(index)"
            let answer = try tool(12 + index, "run_analysis", probe)
            let p = try XCTUnwrap(answer["pValue"] as? Double)
            XCTAssertEqual(p, 0.05, accuracy: 3e-15)
            XCTAssertEqual(p < 0.05, index == 1)
        }
        let run = try tool(3, "run_analysis", arguments)
        XCTAssertEqual(preview["pValue"] as? Double, run["pValue"] as? Double)
        XCTAssertEqual(try XCTUnwrap(run["pValue"] as? Double), 0.01505373994409086, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(run["lower"] as? Double), 11.58295783402195, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(run["upper"] as? Double), boundary, accuracy: 1e-12)
        let id = try XCTUnwrap(run["resultId"] as? String)
        XCTAssertEqual(try tool(4, "run_analysis", arguments)["resultId"] as? String, id)
        let updated = try tool(5, "update_cells", [
            "projectId": projectID, "sheetId": sheetID, "requestId": "workspace-update",
            "expectedRevision": try XCTUnwrap(run["revision"] as? String),
            "cells": [["row": 1, "column": "C2", "value": "Edited by MCP"]]
        ])
        XCTAssertEqual(updated["applied"] as? Int, 1)
        let exported = try tool(6, "export_copy", [
            "projectId": projectID, "requestId": "workspace-export",
            "expectedRevision": try XCTUnwrap(updated["revision"] as? String), "name": "AgentCopy",
            "format": "sigmatab"
        ])
        XCTAssertEqual(exported["format"] as? String, "sigmatab")
        return try XCTUnwrap(UUID(uuidString: id))
    }
}
