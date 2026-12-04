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

    private func call(_ name: String, _ arguments: [String: Any]) throws -> MCPToolCall {
        MCPToolCall(name: name, arguments: try JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]))
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
