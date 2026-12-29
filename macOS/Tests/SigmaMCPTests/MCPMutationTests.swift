import AppKit
import Foundation
@testable import SigmaCore
import SigmaMCP
import XCTest
@testable import CraftSigmaTab

@MainActor
final class MCPMutationTests: XCTestCase {
    func testGrantStatusTracksTheSharedSheetAndCurrentRightsWithoutSecrets() throws {
        let workspace = try demo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        XCTAssertNil(workspace.mcpStatus)
        defer { workspace.revokeMCPAccess() }
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: true, canRunGage: true,
                                     canDescribe: true, canGraph: true, canEdit: true,
                                     exportDirectory: FileManager.default.temporaryDirectory)
        let status = try XCTUnwrap(workspace.mcpStatus)
        XCTAssertEqual(status.sheet, sheet.name)
        XCTAssertEqual(status.permissions, "Чтение · Правка ячеек · Экспорт всего проекта · t-тест · Повторные измерения · Описательная статистика · Гистограммы, размах и рассеяние")
        workspace.newWorksheet()
        XCTAssertNotEqual(workspace.activeSheet?.id, sheet.id)
        XCTAssertEqual(workspace.mcpStatus?.sheet, sheet.name)
        workspace.project?.workbook.sheets[0].name = "Новые замеры"
        XCTAssertEqual(workspace.mcpStatus?.sheet, "Новые замеры")
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false)
        XCTAssertEqual(workspace.mcpStatus?.permissions, "Только чтение")
        workspace.revokeMCPAccess()
        XCTAssertNil(workspace.mcpStatus)
    }

    func testExplorationGrantsReachWorkspaceAndSurviveProjectRoundTrip() async throws {
        let workspace = try demo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let scope: [String: Any] = ["projectId": workspace.projectID.uuidString, "sheetId": sheet.id]
        defer { workspace.revokeMCPAccess() }
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false, canDescribe: true)
        let stats = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let before = try await call(stats, "describe_project", scope)
        var args = scope
        args["expectedRevision"] = try XCTUnwrap(before.body["revision"])
        args["column"] = "C1"
        args["mode"] = "summary"
        args["method"] = "describe"
        args["requestId"] = "stats"
        var typo = args
        typo.removeValue(forKey: "mode")
        typo["mod"] = "preview"
        let invalid = try await call(stats, "run_analysis", typo)
        XCTAssertEqual(invalid.body["code"] as? String, "invalid_arguments")
        XCTAssertTrue(workspace.project?.runs.isEmpty == true)
        XCTAssertTrue(workspace.project?.sessionHistory.isEmpty == true)
        let report = try await call(stats, "run_analysis", args)
        XCTAssertEqual(report.body["count"] as? Int, 24)
        XCTAssertEqual(report.body["missing"] as? Int, 0)
        XCTAssertEqual(report.body["minimum"] as? Double, 11)
        XCTAssertEqual(report.body["maximum"] as? Double, 12.7)
        XCTAssertNotNil(report.body["stdev"])
        XCTAssertNotNil(report.body["standardError"])
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false, canGraph: true)
        let expired = try await call(stats, "get_result", scope)
        XCTAssertTrue(expired.wire.isError)
        let graphs = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let snapshot = try await call(graphs, "describe_project", scope)
        args["expectedRevision"] = try XCTUnwrap(snapshot.body["revision"])
        let denied = try await call(graphs, "run_analysis", args)
        XCTAssertEqual(denied.body["code"] as? String, "access_denied")
        args["method"] = "histogram"
        args["requestId"] = "hist"
        let graph = try await call(graphs, "run_analysis", args)
        XCTAssertEqual(graph.body["count"] as? Int, 24)
        let project = try XCTUnwrap(workspace.project)
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened.sessionHistory.compactMap { $0.agentOrigin?.method }, ["describe", "histogram"])
        XCTAssertEqual(reopened.runs.count, 2)
        XCTAssertEqual(reopened.workbook.sheets.first, sheet)
        XCTAssertFalse(try XCTUnwrap(reopened.runs.last).histogram.isEmpty)
    }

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

        var conditional = good
        conditional[1]["expectedValue"] = -999
        let unsupported = base.merging(["cells": conditional]) { _, new in new }
        let refused = try await call(client, "update_cells", unsupported)
        XCTAssertEqual(refused.body["code"] as? String, "invalid_arguments")
        XCTAssertEqual(workspace.activeSheet?.columns[0].values[0], initial.columns[0].values[0])
        XCTAssertEqual(workspace.activeSheet?.columns[1].values[1], initial.columns[1].values[1])
        XCTAssertEqual(workspace.project?.agentOperations.count, 0)
        XCTAssertFalse(workspace.canUndo)
        XCTAssertFalse(workspace.dirty)

        let args = base.merging(["cells": good]) { _, new in new }
        let dryRun = try await call(client, "update_cells", args.merging(["dryRun": true]) { _, new in new })
        XCTAssertEqual(dryRun.body["code"] as? String, "invalid_arguments")
        XCTAssertEqual(workspace.activeSheet, initial)
        XCTAssertFalse(workspace.canUndo)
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
        let changed = try await call(client, "update_cells", unsupported)
        XCTAssertEqual(changed.body["code"] as? String, "invalid_arguments")
        XCTAssertEqual(workspace.project?.agentOperations.count, 1)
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
        let unsupported = args.merging(["onlyVisible": "yes"]) { _, new in new }
        let invalid = try await call(client, "export_copy", unsupported)
        XCTAssertEqual(invalid.body["code"] as? String, "invalid_arguments")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        let copy = try await call(client, "export_copy", args)
        XCTAssertFalse(copy.wire.isError, "\(copy.body)")
        let file = directory.appendingPathComponent("Snapshot.sigmatab")
        let bytes = try Data(contentsOf: file)
        let restored = try SigmaProject.decode(bytes)
        XCTAssertEqual(restored.workbook, workspace.project?.workbook)
        XCTAssertEqual(restored.agentOperations.last?.method, "export_copy")
        let replay = try await call(client, "export_copy", args)
        XCTAssertEqual(replay.wire, copy.wire)
        let changed = try await call(client, "export_copy", unsupported)
        XCTAssertEqual(changed.body["code"] as? String, "invalid_arguments")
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

    func testExportSummarizesImportedWarningsAndKeepsDetailsInTheProject() async throws {
        let workspace = try demo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            workspace.revokeMCPAccess()
            try? FileManager.default.removeItem(at: directory)
        }
        let marker = "Other worksheet title"
        let notices = Array(repeating: String(repeating: marker, count: 40), count: 1024)
        workspace.project?.workbook.unhandled = notices
        workspace.project?.workbook.mpxExportLosses = [marker]
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false, exportDirectory: directory)
        let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let id = workspace.projectID.uuidString
        let info = try await call(client, "describe_project", ["projectId": id])
        var revision = try XCTUnwrap(info.body["revision"] as? String)
        for format in ["mpx", "sigmatab", "mwx"] {
            let args = ["projectId": id, "expectedRevision": revision, "requestId": format,
                        "format": format, "name": "Snapshot"]
            let result = try await call(client, "export_copy", args)
            XCTAssertLessThan(result.wire.body.count, 1500)
            XCTAssertFalse(String(decoding: result.wire.body, as: UTF8.self).contains(marker))
            let target = directory.appendingPathComponent("Snapshot." + format)
            if format == "mpx" {
                XCTAssertEqual(result.body["code"] as? String, "export_blocked")
                XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
                continue
            }
            XCTAssertFalse(result.wire.isError)
            revision = try XCTUnwrap(result.body["revision"] as? String)
            let warnings = try XCTUnwrap(result.body["warnings"] as? [String])
            XCTAssertEqual(warnings.count, format == "mwx" ? 2 : 1)
            XCTAssertTrue(warnings.first?.contains("1024") == true)
            if format == "sigmatab" {
                XCTAssertEqual(try SigmaProject.decode(Data(contentsOf: target)).workbook.unhandled, notices)
            }
            let retry = try await call(client, "export_copy", args)
            XCTAssertEqual(retry.wire, result.wire)
        }
    }

    func testStoredRegressionBlocksNativeExportWithoutDisclosingDataOrWritingFiles() async throws {
        let workspace = try demo()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            workspace.revokeMCPAccess()
            try? FileManager.default.removeItem(at: folder)
        }
        let book = try DelimitedWorkbook.read(Data("PrivateX,Y\n1,4\n2,6\n3,7\n4,10\n5,12\n6,11\n".utf8), name: "Private")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("REGRESS;\nRESPONSE C2;\nCONTINUOUS C1;\nTERMS C1.",
                                                 workbook: book, sheetID: sheet.id)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        workspace.project = project
        workspace.activeSheetID = sheet.id
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false, exportDirectory: folder)
        let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let id = workspace.projectID.uuidString
        for format in ["mwx", "mpx", "sigmatab"] {
            let info = try await call(client, "describe_project", ["projectId": id])
            let args = ["projectId": id, "expectedRevision": try XCTUnwrap(info.body["revision"] as? String),
                        "requestId": "Regression" + format, "format": format, "name": "Regression"]
            let response = try await call(client, "export_copy", args)
            if format == "sigmatab" {
                XCTAssertFalse(response.wire.isError)
                let stored = try WorkbookReading.openProject(folder.appendingPathComponent("Regression.sigmatab"))
                XCTAssertEqual(stored.runs, project.runs)
            } else {
                XCTAssertEqual(response.body["code"] as? String, "export_blocked")
                let message = try XCTUnwrap(response.body["message"] as? String)
                XCTAssertTrue(message.contains("Predict") && message.contains(".sigmatab"))
                XCTAssertFalse(message.contains("Private"))
                XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
                XCTAssertEqual(workspace.project, project)
            }
        }
    }

    func testNativeCopiesWarnOnlyForEmptyTextInExportedSheets() async throws {
        let workspace = try demo()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            workspace.revokeMCPAccess()
            try? FileManager.default.removeItem(at: folder)
        }
        let plain = Worksheet(id: 1, name: "Plain", rowCount: 2, columns: [
            Column(id: "C1", name: "Code", kind: .text, values: [.missing, .text(" ")])
        ])
        let empty = Worksheet(id: 2, name: "Private", rowCount: 4, columns: [
            Column(id: "C1", name: "PrivateCode", kind: .text, values: [.text(""), .missing, .text(" "), .text("")])
        ])
        workspace.project = SigmaProject(workbook: Workbook(name: "Book", sheets: [plain, empty]))
        let id = workspace.projectID.uuidString
        for sheet in [plain, empty] {
            workspace.activeSheetID = sheet.id
            try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false, exportDirectory: folder)
            let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
            for format in ["mwx", "mpx", "sigmatab"] {
                let info = try await call(client, "describe_project", ["projectId": id])
                let name = "Check" + String(sheet.id)
                let args = ["projectId": id, "expectedRevision": try XCTUnwrap(info.body["revision"] as? String),
                            "requestId": name + format, "format": format, "name": name]
                let result = try await call(client, "export_copy", args)
                XCTAssertFalse(result.wire.isError)
                let warnings = try XCTUnwrap(result.body["warnings"] as? [String])
                let lossy = format == "mpx" || (format == "mwx" && sheet.id == empty.id)
                XCTAssertEqual(warnings.filter { $0.contains("Пустые текстовые") }.count, lossy ? 1 : 0)
                XCTAssertFalse(warnings.joined().contains("Private"))
                let url = folder.appendingPathComponent(name + "." + format)
                let saved = try WorkbookReading.openProject(url).workbook.sheets.last
                let expected: [Cell] = lossy ? [.missing, .missing, .text(" "), .missing]
                    : (format == "mwx" ? plain : empty).columns[0].values
                XCTAssertEqual(saved?.columns.first?.values, expected)
            }
            workspace.revokeMCPAccess()
        }
        workspace.runSession("WSAVE \"first\".\nWSAVE \"second\".", execDirectory: folder)
        await workspace.sessionTask?.value
        XCTAssertNil(workspace.sessionIssue)
        let summary = try XCTUnwrap(workspace.sessionSummary)
        XCTAssertTrue(summary.contains("Файлов данных сохранено: 2"))
        XCTAssertEqual(summary.components(separatedBy: "Пустые текстовые").count, 2)
        XCTAssertEqual(workspace.activeSheet?.columns.first?.values, empty.columns[0].values)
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

    func testMPXWarnsOnceForGraphSummariesOnlyInMinitab() async throws {
        let workspace = try demo()
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 8, columns: [
            Column(id: "C1", name: "Part", kind: .numeric, values: [1,1,1,1,2,2,2,2].map(Cell.number)),
            Column(id: "C2", name: "Operator", kind: .numeric, values: [1,2,1,2,1,2,1,2].map(Cell.number)),
            Column(id: "C3", name: "Measurement", kind: .numeric, values: [12,4,10,2,20,7,18,5].map(Cell.number))
        ])
        let result = try SessionCommands.execute("RNGAGE;\nPARTS C1;\nOPERS C2;\nRESPONSE C3.\nMA C3 3.\nPLOT C3 * C1.\nHIST C3.\nBOXPLOT C3.\nTSPLOT C3.\nNOTE PrivateA\nNOTE PrivateB",
                                                 workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 8)
        workspace.project = SigmaProject(workbook: result.workbook, runs: result.reports)
        workspace.activeSheetID = sheet.id
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            workspace.revokeMCPAccess()
            try? FileManager.default.removeItem(at: directory)
        }
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false, exportDirectory: directory)
        let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let id = workspace.projectID.uuidString
        for format in ["mpx", "mwx", "sigmatab"] {
            let info = try await call(client, "describe_project", ["projectId": id])
            let args = ["projectId": id, "expectedRevision": try XCTUnwrap(info.body["revision"] as? String),
                        "requestId": "save-" + format, "format": format, "name": "Study"]
            let exported = try await call(client, "export_copy", args)
            XCTAssertFalse(exported.wire.isError, "\(exported.body)")
            let warnings = try XCTUnwrap(exported.body["warnings"] as? [String])
            XCTAssertEqual(warnings.filter { $0.contains("RNGAGE") && $0.contains("MA") }.count, format == "mpx" ? 1 : 0)
            XCTAssertEqual(warnings.filter { $0.contains("без отдельного отчёта в MPX — 2") }.count,
                           format == "mpx" ? 1 : 0, "\(warnings)")
            XCTAssertFalse(warnings.joined().contains("Private"))
            for command in ["PLOT", "HIST", "BOXPLOT", "TSPLOT"] {
                XCTAssertEqual(warnings.filter { $0.contains(command == "PLOT" ? "для PLOT " : command) }.count,
                               format == "mpx" ? 1 : 0, "\(command) \(warnings)")
            }
            if format == "mpx" {
                let restored = try WorkbookReading.openProject(directory.appendingPathComponent("Study.mpx"))
                XCTAssertEqual(MinitabProjectWriting.graphSummaryWarning(for: restored),
                               MinitabProjectWriting.graphSummaryWarning(for: try XCTUnwrap(workspace.project)))
            }
            let replay = try await call(client, "export_copy", args)
            XCTAssertEqual(replay.body["warnings"] as? [String], warnings)
        }
    }

    func testNativeCopiesWarnWhenTheLatestVariabilityFitIsNotANativeModel() async throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: root).appendingPathComponent("20261125-analysis-components/green-belt-normality/Portion_M-DoeOriginal.MPX")
        var project = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let fit = try SessionCommands.execute("""
            VFACTORIAL;
              RESPONSE C30;
              COUNT C31;
              FACTORS C5 C6 C7 C8 C9;
              TERMS C6 C7 C8 C9 C7*C8;
              LEVELS "Shallow" "Deep" 0.75 1.25 8 12 15 30 3 4;
              MLE.
            """, workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(fit.issue)
        project.runs += fit.reports
        let workspace = try demo()
        workspace.project = project
        workspace.activeSheetID = sheet.id
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            workspace.revokeMCPAccess()
            try? FileManager.default.removeItem(at: folder)
        }
        try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false, exportDirectory: folder)
        let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
        let id = workspace.projectID.uuidString
        for format in ["mwx", "mpx", "sigmatab"] {
            let info = try await call(client, "describe_project", ["projectId": id])
            let result = try await call(client, "export_copy", [
                "projectId": id, "expectedRevision": try XCTUnwrap(info.body["revision"] as? String),
                "requestId": "model-" + format, "name": "Copy", "format": format
            ])
            XCTAssertFalse(result.wire.isError)
            let warnings = try XCTUnwrap(result.body["warnings"] as? [String])
            XCTAssertEqual(warnings.filter { $0.contains("MLE") }.count, format == "sigmatab" ? 0 : 1)
            XCTAssertFalse(warnings.joined().contains("StdDev"))
            let saved = try WorkbookReading.openProject(folder.appendingPathComponent("Copy." + format))
            let models = saved.runs.compactMap(\.factorialPredictionModel)
            XCTAssertTrue(models.contains { $0.responseColumnID == "C32" })
            let current = models.last { $0.responseColumnID == "C30" }
            if format == "mwx" { XCTAssertNil(current) }
            else { XCTAssertEqual(current?.variabilityUsesMLE, true) }
        }
    }

    func testDynamicTaguchiExportsWarnOnlyForIncompleteNativeSettings() async throws {
        _ = NSApplication.shared
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let samples = URL(fileURLWithPath: root).appendingPathComponent("20261207-taguchi-windows-beta/Windows/02-Projects")
        for (name, incomplete) in [("BasilGrowth-storage.MPX", true), ("Taguchi-Dynamic.MPX", false)] {
            let workspace = Workspace()
            let project = try WorkbookReading.openProject(samples.appendingPathComponent(name))
            let sheet = try XCTUnwrap(project.workbook.sheets.first)
            let original = try XCTUnwrap(sheet.minitabIdentity?.taguchiSettings?.document)
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer {
                workspace.revokeMCPAccess()
                try? FileManager.default.removeItem(at: directory)
            }
            workspace.project = project
            workspace.activeSheetID = sheet.id
            try workspace.shareMCPAccess(sheetID: sheet.id, canRun: false, exportDirectory: directory)
            let client = try XCTUnwrap(workspace.mcpGrant?.server.client)
            let id = workspace.projectID.uuidString
            let info = try await call(client, "describe_project", ["projectId": id])
            var revision = try XCTUnwrap(info.body["revision"] as? String)
            for format in ["sigmatab", "mpx", "mwx"] {
                let exported = try await call(client, "export_copy", [
                    "projectId": id, "expectedRevision": revision, "requestId": "export-" + format,
                    "format": format, "name": "Trial"
                ])
                XCTAssertFalse(exported.wire.isError, "\(exported.body)")
                revision = try XCTUnwrap(exported.body["revision"] as? String)
                let warnings = try XCTUnwrap(exported.body["warnings"] as? [String])
                XCTAssertEqual(warnings.filter { $0.contains("Minitab 22.6") }.count,
                               incomplete && format != "sigmatab" ? 1 : 0, "\(name), \(format)")
                let reopened = try WorkbookReading.openProject(directory.appendingPathComponent("Trial." + format))
                let saved = try XCTUnwrap(reopened.workbook.sheets.first?.minitabIdentity?.taguchiSettings?.document)
                XCTAssertEqual(try JSONSerialization.jsonObject(with: saved) as? NSDictionary,
                               try JSONSerialization.jsonObject(with: original) as? NSDictionary)
            }
        }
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
