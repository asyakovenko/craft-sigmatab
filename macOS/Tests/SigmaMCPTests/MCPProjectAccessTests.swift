import Foundation
import SigmaCore
import XCTest
import SigmaMCP

@MainActor
final class MCPProjectAccessTests: XCTestCase {
    func testGreenBeltReadRunReplayAndRevisionConflict() async throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("Delivery Time.mwx")
        var project = try WorkbookReading.openProject(file)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let projectID = UUID()
        let access = MCPProjectAccess(projectID: projectID, sheetID: sheet.id, canRun: true) {
            (projectID, project)
        } publish: { run, history in
            project.runs.append(run)
            project.sessionHistory += history
        }

        let identity: [String: Any] = ["projectId": projectID.uuidString, "sheetId": sheet.id]
        let read = await access.call(try call(
            "read_range", identity.merging(["columns": ["C3"], "startRow": 1, "rowCount": 5]) { _, new in new }
        ))
        XCTAssertFalse(read.isError)
        let page = try object(read.body)
        XCTAssertEqual((page["rows"] as? [[Any]])?.count, 5)
        XCTAssertEqual(page["nextRow"] as? Int, 6)
        let revision = try XCTUnwrap(page["revision"] as? String)

        let deniedGage = await access.call(try call("run_analysis", identity.merging([
            "method": "gage_run_chart", "column": "C3", "partColumn": "C1", "operatorColumn": "C2",
            "expectedRevision": revision, "requestId": "without-gage-permission"
        ]) { _, new in new }))
        XCTAssertEqual(try object(deniedGage.body)["code"] as? String, "access_denied")

        let arguments = identity.merging([
            "method": "one_sample_t", "column": "C3", "nullMean": 10,
            "expectedRevision": revision, "requestId": "delivery-time"
        ]) { _, new in new }
        let request = try call("run_analysis", arguments)
        let run = await access.call(request)
        XCTAssertFalse(run.isError)
        let result = try object(run.body)
        XCTAssertEqual(result["count"] as? Int, 63)
        XCTAssertEqual(try XCTUnwrap(result["mean"] as? Double), 10.8730, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(result["pValue"] as? Double), 0.003136, accuracy: 0.0000005)
        XCTAssertEqual(try XCTUnwrap(result["lower"] as? Double), 10.3054, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(result["upper"] as? Double), 11.4407, accuracy: 0.0001)
        let tables = try XCTUnwrap(result["tables"] as? [[String: Any]])
        XCTAssertTrue(tables.contains { ($0["headers"] as? [String])?.contains("N") == true })

        let replay = await access.call(request)
        XCTAssertEqual(replay, run)
        XCTAssertEqual(project.runs.count, 1)
        XCTAssertEqual(project.sessionHistory.count, 1)
        let origin = try XCTUnwrap(project.sessionHistory.first?.agentOrigin)
        XCTAssertEqual(origin.method, "one_sample_t")
        XCTAssertEqual(origin.inputRevision.uuidString, revision)
        XCTAssertEqual(origin.resultId, project.runs[0].id)
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened.sessionHistory.first?.agentOrigin, origin)
        let lookup = await access.call(try call("get_result", [
            "projectId": projectID.uuidString, "resultId": try XCTUnwrap(result["resultId"] as? String)
        ]))
        XCTAssertEqual(lookup, run)

        var edited = sheet
        try edited.editCell(row: 0, columnID: "C3", text: "1234")
        try project.workbook.replaceSheet(edited)
        let changed = await access.call(try call(
            "run_analysis", arguments.merging(["requestId": "after-manual-edit"]) { _, new in new }
        ))
        XCTAssertTrue(changed.isError)
        XCTAssertEqual(try object(changed.body)["code"] as? String, "revision_conflict")
        XCTAssertEqual(project.runs.count, 1)
    }

    func testDescribeDistinguishesDatesClocksAndDurationsWithoutChangingSerials() async throws {
        let id = UUID()
        let formats: [Column.DateDisplay?] = [.date, .dateTime, .time, .elapsedMinutes, .elapsedHours, nil]
        var columns = formats.enumerated().map { index, display in
            Column(id: "C\(index + 1)", name: "Date \(index)", kind: .dateSerial, values: [.number(0.5)], dateDisplay: display)
        }
        columns[1].isHidden = true
        columns.append(Column(id: "C7", name: "Number", kind: .numeric, values: [.number(1)]))
        let sheet = Worksheet(id: 1, name: "Sheet", rowCount: 1, columns: columns)
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: false) {
            (id, project)
        } publish: { _, _ in XCTFail("Reading must not publish results") }
        let description = await access.call(try call("describe_project", ["projectId": id.uuidString]))
        let info = try object(description.body)
        let summary = try XCTUnwrap((info["sheets"] as? [[String: Any]])?.first)
        let visible = try XCTUnwrap(summary["columns"] as? [[String: String]])
        let ids = visible.compactMap { $0["id"] }
        XCTAssertEqual(ids, ["C1", "C3", "C4", "C5", "C6", "C7"])
        XCTAssertEqual(visible.map { $0["dateDisplay"] }, ["date", "time", "elapsedMinutes", "elapsedHours", "dateTime", nil])
        let page = await access.call(try call("read_range", [
            "projectId": id.uuidString, "sheetId": 1, "columns": ids, "startRow": 1, "rowCount": 1
        ]))
        let result = try object(page.body)
        XCTAssertEqual(result["rows"] as? [[Double]], [[0.5, 0.5, 0.5, 0.5, 0.5, 1]])
        XCTAssertEqual(result["revision"] as? String, try XCTUnwrap(info["revision"] as? String))
    }

    func testReadRangeLimitsAndHiddenColumns() async throws {
        let id = UUID()
        let names = (1...21).map { "C\($0)" }
        var columns = names.map { Column(id: $0, name: $0, kind: .numeric, values: [.number(1)]) }
        columns[20].isHidden = true
        let text = String(repeating: "я", count: 250_000)
        columns.append(Column(id: "C22", name: "Text", kind: .text, values: [.text(text), .text("x")]))
        let escaped = String(repeating: "\u{1}", count: 120_000)
        columns.append(Column(id: "C23", name: "Escaped", kind: .text, values: [.text(escaped)]))
        let sheet = Worksheet(id: 1, name: "Sheet", rowCount: 101, columns: columns)
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: false) {
            (id, project)
        } publish: { _, _ in XCTFail("Reading must not publish results") }

        func read(_ ids: [String], _ count: Int, start: Int = 1) async throws -> [String: Any] {
            let result = await access.call(try call("read_range", [
                "projectId": id.uuidString, "sheetId": 1, "columns": ids, "startRow": start, "rowCount": count
            ]))
            return try object(result.body)
        }

        let visible = Array(names.prefix(20).reversed())
        let page = try await read(visible, 100)
        XCTAssertEqual(page["columnIds"] as? [String], visible)
        XCTAssertEqual((page["rows"] as? [[Any]])?.count, 100)
        let next = try XCTUnwrap(page["nextRow"] as? Int)
        XCTAssertEqual(next, 101)
        let last = try await read(["C1"], 100, start: next)
        XCTAssertTrue(last["nextRow"] is NSNull)
        XCTAssertTrue((last["rows"] as? [[Any]])?.first?.first is NSNull)

        for (ids, count) in [(visible + ["C22"], 1), (["C1", "C1"], 1), (["C1"], 101)] {
            let error = try await read(ids, count)
            XCTAssertEqual(error["code"] as? String, "invalid_arguments")
        }
        let hidden = try await read(["C1", "C21"], 1)
        XCTAssertEqual(hidden["code"] as? String, "unknown_column")
        XCTAssertNil(hidden["rows"])
        let exact = try await read(["C22"], 1)
        XCTAssertEqual((exact["rows"] as? [[String]])?.first?.first?.utf8.count, 500_000)
        let overflow = try await read(["C22"], 2)
        XCTAssertEqual(overflow["code"] as? String, "response_too_large")
        let encoded = try await read(["C23"], 1)
        XCTAssertEqual(encoded["code"] as? String, "response_too_large")
    }

    func testGrantIsRestrictedToOneSheetAndRevokesAfterProjectChanges() async throws {
        let projectID = UUID()
        var currentID = projectID
        let sheets = [Worksheet(id: 1, name: "Public", rowCount: 0, columns: []),
                      Worksheet(id: 2, name: "Private", rowCount: 0, columns: [])]
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: sheets))
        let access = MCPProjectAccess(projectID: projectID, sheetID: 1, canRun: false) {
            (currentID, project)
        } publish: { _, _ in XCTFail("Read-only access must not publish a result") }

        let describe = try call("describe_project", ["projectId": projectID.uuidString])
        let details = await access.call(describe)
        let visible = try XCTUnwrap(try object(details.body)["sheets"] as? [[String: Any]])
        XCTAssertEqual(visible.compactMap { $0["name"] as? String }, ["Public"])
        let privateSheet = await access.call(try call(
            "read_range", ["projectId": projectID.uuidString, "sheetId": 2, "columns": ["C1"]]
        ))
        XCTAssertEqual(try object(privateSheet.body)["code"] as? String, "access_denied")

        let denied = await access.call(try call("run_analysis", ["projectId": projectID.uuidString]))
        XCTAssertEqual(try object(denied.body)["code"] as? String, "access_denied")
        currentID = UUID()
        let expired = await access.call(describe)
        XCTAssertEqual(try object(expired.body)["code"] as? String, "access_denied")
    }

    func testGageRunChartUsesVisibleStudyColumnsAndPublishesOnce() async throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_GAGE_RR_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/crossed-gage-rr"
        let file = URL(fileURLWithPath: folder).appendingPathComponent("GageData.MWX")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Provide GageData.MWX.") }
        var project = try WorkbookReading.openProject(file)
        let sheetID = try XCTUnwrap(project.workbook.sheets.first?.id)
        var hidden = Column(id: "C99", name: "Private", kind: .numeric, values: [.number(1)])
        hidden.isHidden = true
        project.workbook.sheets[0].columns.append(hidden)
        let projectID = UUID()
        let access = MCPProjectAccess(projectID: projectID, sheetID: sheetID, canRun: false, canRunGage: true) {
            (projectID, project)
        } publish: { run, history in
            project.runs.append(run)
            project.sessionHistory += history
        }

        let identity: [String: Any] = ["projectId": projectID.uuidString, "sheetId": sheetID]
        let catalog = await access.call(try call("list_analyses", identity))
        let methods = try XCTUnwrap(try object(catalog.body)["analyses"] as? [[String: Any]])
        XCTAssertEqual(methods.compactMap { $0["id"] as? String }, ["gage_run_chart"])
        XCTAssertEqual(methods.first?["requiredParameters"] as? [String], ["partColumn", "operatorColumn"])
        let described = await access.call(try call("describe_project", identity))
        var arguments = identity
        arguments["method"] = "gage_run_chart"
        arguments["column"] = "C3"
        arguments["partColumn"] = "C1"
        arguments["operatorColumn"] = "C2"
        arguments["expectedRevision"] = try XCTUnwrap(try object(described.body)["revision"] as? String)
        arguments["requestId"] = "gage-data"
        let forbiddenTrial = await access.call(try call(
            "run_analysis", arguments.merging(["trialColumn": "C99"]) { _, new in new }
        ))
        XCTAssertEqual(try object(forbiddenTrial.body)["code"] as? String, "invalid_arguments")
        let forbiddenTest = await access.call(try call(
            "run_analysis", arguments.merging(["method": "one_sample_t", "nullMean": 0]) { _, new in new }
        ))
        XCTAssertEqual(try object(forbiddenTest.body)["code"] as? String, "access_denied")
        XCTAssertTrue(project.runs.isEmpty)
        let request = try call("run_analysis", arguments)
        let execution = await access.call(request)
        let result = try object(execution.body)
        XCTAssertFalse(execution.isError, "\(result)")
        XCTAssertEqual(result["count"] as? Int, 90)
        XCTAssertEqual(result["partCount"] as? Int, 10)
        XCTAssertEqual(result["operatorCount"] as? Int, 3)
        XCTAssertEqual(try XCTUnwrap(result["center"] as? Double), 0.001444444444444434, accuracy: 1e-13)
        let replay = await access.call(request)
        XCTAssertEqual(replay, execution)
        let resultID = try XCTUnwrap(result["resultId"] as? String)
        let lookup = await access.call(try call("get_result", ["projectId": projectID.uuidString, "resultId": resultID]))
        XCTAssertEqual(lookup, execution)
        XCTAssertEqual(project.runs.count, 1)
        XCTAssertEqual(project.runs.first?.gageRunChart?.panels.first?.series.first?.points.map(\.id), [1, 2, 3])
        XCTAssertEqual(project.sessionHistory.last?.agentOrigin?.method, "gage_run_chart")
    }

    private func call(_ name: String, _ arguments: [String: Any]) throws -> MCPToolCall {
        MCPToolCall(name: name, arguments: try JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]))
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
