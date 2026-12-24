import AppKit
import Foundation
@testable import SigmaCore
import SigmaMCP
import XCTest
@testable import CraftSigmaTab

@MainActor
final class MCPMutationTests: XCTestCase {
    func testReplacingWriteGrantWithReadOnlyThenRevokingOnSameSheet() async throws {
        let workspace = try demo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let scope = ["projectId": workspace.projectID.uuidString]
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: true, canEdit: true)
        defer { workspace.revokeMCPAccess() }
        let writer = try XCTUnwrap(workspace.mcpGrant)
        let before = try await call(writer.server.client, "describe_project", scope)
        XCTAssertEqual(before.body["canEditCells"] as? Bool, true)

        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false)
        let reader = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let expired = try await call(writer.server.client, "describe_project", scope)
        XCTAssertTrue(expired.wire.isError)
        let oldAccess = await writer.access.call(.init(name: "list_projects", arguments: Data("{}".utf8)))
        XCTAssertTrue(oldAccess.isError)
        let current = try await call(reader, "describe_project", scope)
        XCTAssertEqual(current.body["canEditCells"] as? Bool, false)
        XCTAssertEqual(current.body["canRunAnalysis"] as? Bool, false)
        let denied = try await call(reader, "update_cells", [
            "projectId": workspace.projectID.uuidString, "sheetId": sheet.id,
            "expectedRevision": try XCTUnwrap(current.body["revision"] as? String),
            "requestId": "read-only", "cells": [["row": 1, "column": "C1", "value": 999]]
        ])
        XCTAssertEqual(denied.body["code"] as? String, "access_denied")
        workspace.revokeMCPAccess()
        XCTAssertNil(workspace.mcpGrant)
        let revoked = try await call(reader, "describe_project", scope)
        XCTAssertTrue(revoked.wire.isError)
        XCTAssertEqual(workspace.activeSheet, sheet)
        XCTAssertFalse(workspace.dirty)
        XCTAssertFalse(workspace.canUndo)
    }

    func testBatchRollbackFormulaRefreshUndoAndReplay() async throws {
        let workspace = try demo()
        let sheetID = try XCTUnwrap(workspace.activeSheet?.id)
        let projectID = workspace.projectID.uuidString
        let formula = try SessionCommands.execute("LET C3 = C1 * 2\nFORMULA C3 = C1 * 2", workbook: try XCTUnwrap(workspace.project?.workbook),
                                                  sheetID: sheetID)
        XCTAssertNil(formula.issue)
        XCTAssertNotNil(formula.workbook.sheets[0].formulas?["C3"])
        workspace.project?.workbook = formula.workbook
        try workspace.shareMCPAccess(sheetID: sheetID, canRun: false, canEdit: true)
        defer { workspace.revokeMCPAccess() }
        let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let info = try await call(client, "describe_project", ["projectId": projectID])
        let revision = try XCTUnwrap(info.body["revision"] as? String)
        let initial = try XCTUnwrap(workspace.activeSheet)
        let base: [String: Any] = ["projectId": projectID, "sheetId": sheetID, "expectedRevision": revision,
                                   "requestId": "update-operation"]
        let good: [[String: Any]] = [["row": 1, "column": "C1", "value": 15],
                                     ["row": 2, "column": "C2", "value": NSNull()]]
        let bad = good + [["row": 2, "column": "C3", "value": 17]]
        let rejected = try await call(client, "update_cells", base.merging(["cells": bad]) { _, new in new })
        XCTAssertEqual(rejected.body["code"] as? String, "invalid_cell")
        XCTAssertEqual(workspace.activeSheet, initial)
        XCTAssertFalse(workspace.canUndo)
        XCTAssertFalse(workspace.dirty)

        let args = base.merging(["cells": good]) { _, new in new }
        let edited = try await call(client, "update_cells", args)
        XCTAssertFalse(edited.wire.isError, "\(edited.body)")
        XCTAssertEqual(edited.body["applied"] as? Int, 2)
        XCTAssertEqual(workspace.activeSheet?.columns[0].values[0], .number(15))
        XCTAssertEqual(workspace.activeSheet?.columns[1].values[1], .missing)
        XCTAssertEqual(workspace.activeSheet?.columns[2].values[0], .number(30))
        let project = try XCTUnwrap(workspace.project)
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened.agentOperations.map(\.method), ["update_cells"])

        let repeated = try await call(client, "update_cells", args)
        XCTAssertEqual(repeated.wire, edited.wire)
        let reused = try await call(client, "update_cells", base.merging(["cells": good.reversed().map { $0 }]) { _, new in new })
        XCTAssertEqual(reused.body["code"] as? String, "request_id_conflict")
        let stale = try await call(client, "update_cells", args.merging(["requestId": "stale"]) { _, new in new })
        XCTAssertEqual(stale.body["code"] as? String, "revision_conflict")
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, initial)
        XCTAssertFalse(workspace.canUndo)
    }

    func testExportRequiresSeparateGrantAndPreservesExistingFilesAndFormatChecks() async throws {
        let workspace = try demo()
        let sheetID = try XCTUnwrap(workspace.activeSheet?.id)
        let projectID = workspace.projectID.uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            workspace.revokeMCPAccess()
            try? FileManager.default.removeItem(at: directory)
        }
        try workspace.shareMCPAccess(sheetID: sheetID, canRun: false)
        let readOnly = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let denied = try await call(readOnly, "export_copy", ["projectId": projectID])
        XCTAssertEqual(denied.body["code"] as? String, "access_denied")
        let deniedEdit = try await call(readOnly, "update_cells", ["projectId": projectID])
        XCTAssertEqual(deniedEdit.body["code"] as? String, "access_denied")

        try workspace.shareMCPAccess(sheetID: sheetID, canRun: false, exportDirectory: directory)
        let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let info = try await call(client, "describe_project", ["projectId": projectID])
        let exportID = try XCTUnwrap(info.body["revision"] as? String)
        let args = ["projectId": projectID, "expectedRevision": exportID, "requestId": "export-native",
                    "format": "sigmatab", "name": "Snapshot"]
        let copy = try await call(client, "export_copy", args)
        XCTAssertFalse(copy.wire.isError, "\(copy.body)")
        let file = directory.appendingPathComponent("Snapshot.sigmatab")
        let bytes = try Data(contentsOf: file)
        let restored = try SigmaProject.decode(bytes)
        XCTAssertEqual(restored.workbook, workspace.project?.workbook)
        XCTAssertEqual(restored.agentOperations.last?.method, "export_copy")
        let replay = try await call(client, "export_copy", args)
        XCTAssertEqual(replay.wire, copy.wire)
        let nextRevision = try XCTUnwrap(copy.body["revision"] as? String)
        let next = args.merging(["expectedRevision": nextRevision, "requestId": "different-key"]) { _, new in new }
        let collision = try await call(client, "export_copy", next)
        XCTAssertEqual(collision.body["code"] as? String, "file_exists")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let link = directory.appendingPathComponent("Reserved.sigmatab")
        let absent = directory.appendingPathComponent("Absent.sigmatab")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: absent)
        let reserved = try await call(client, "export_copy", next.merging(["name": "Reserved"]) { _, new in new })
        XCTAssertEqual(reserved.body["code"] as? String, "file_exists")
        XCTAssertFalse(FileManager.default.fileExists(atPath: absent.path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), absent.path)
        try FileManager.default.removeItem(at: link)
        let traversal = try await call(client, "export_copy", next.merging(["name": "../outside"]) { _, new in new })
        XCTAssertEqual(traversal.body["code"] as? String, "invalid_arguments")

        var revision = nextRevision
        for format in ["mpx", "mwx"] {
            let exported = try await call(client, "export_copy", next.merging([
                "expectedRevision": revision, "requestId": "export-" + format,
                "format": format, "name": "Allowed"
            ]) { _, new in new })
            XCTAssertFalse(exported.wire.isError, "\(exported.body)")
            revision = try XCTUnwrap(exported.body["revision"] as? String)
            let restored = try WorkbookReading.openProject(directory.appendingPathComponent("Allowed." + format))
            XCTAssertEqual(restored.workbook.sheets[0].columns[0].values, workspace.activeSheet?.columns[0].values)
        }

        workspace.project?.workbook.unhandled = [Workbook.unsupportedReports]
        let refreshed = try await call(client, "describe_project", ["projectId": projectID])
        let blocked = try await call(client, "export_copy", next.merging([
            "expectedRevision": try XCTUnwrap(refreshed.body["revision"] as? String),
            "requestId": "mpx-unsupported", "format": "mpx", "name": "Unsupported"
        ]) { _, new in new })
        XCTAssertEqual(blocked.body["code"] as? String, "export_blocked")
        XCTAssertTrue((blocked.body["message"] as? String)?.contains("Экспорт MPX остановлен") == true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(),
                       ["Allowed.mpx", "Allowed.mwx", "Snapshot.sigmatab"])
    }

    func testExportKeepsProtectionOnNativeCopy() async throws {
        let workspace = try demo()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            workspace.revokeMCPAccess()
            try? FileManager.default.removeItem(at: directory)
        }
        let password = "FixtureCase"
        let projectID = workspace.projectID.uuidString
        let sheetID = try XCTUnwrap(workspace.activeSheet?.id)
        try workspace.setFileProtection(ProjectFileProtection(password: password), for: workspace.projectID)
        try workspace.shareMCPAccess(sheetID: sheetID, canRun: false, exportDirectory: directory)
        let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let info = try await call(client, "describe_project", ["projectId": projectID])
        let revision = try XCTUnwrap(info.body["revision"] as? String)

        let blocked = try await call(client, "export_copy", [
            "projectId": projectID, "expectedRevision": revision, "requestId": "plain",
            "format": "mpx", "name": "Plain"
        ])
        XCTAssertEqual(blocked.body["code"] as? String, "export_blocked")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Plain.mpx").path))

        let exported = try await call(client, "export_copy", [
            "projectId": projectID, "expectedRevision": revision, "requestId": "encrypted",
            "format": "sigmatab", "name": "Protected"
        ])
        XCTAssertFalse(exported.wire.isError, "\(exported.body)")
        let copy = directory.appendingPathComponent("Protected.sigmatab")
        XCTAssertThrowsError(try WorkbookReading.openProject(copy))
        XCTAssertEqual(try WorkbookReading.openProject(copy, password: password).workbook, workspace.project?.workbook)

        try workspace.setFileProtection(nil, for: workspace.projectID)
        XCTAssertNil(workspace.mcpGrant)
    }

    private func demo() throws -> Workspace {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        _ = try XCTUnwrap(workspace.project)
        return workspace
    }

    private func call(_ client: MCPUnixClient, _ name: String, _ arguments: [String: Any]) async throws
        -> (wire: MCPToolResult, body: [String: Any]) {
        let wire = await client.call(MCPToolCall(name: name, arguments: try JSONSerialization.data(withJSONObject: arguments)))
        return (wire, try XCTUnwrap(JSONSerialization.jsonObject(with: wire.body) as? [String: Any]))
    }
}
