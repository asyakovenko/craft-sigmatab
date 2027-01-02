import Foundation
import SigmaCore
import XCTest
import SigmaMCP
import SigmaMCPWorkspace

@MainActor
final class MCPProjectAccessTests: XCTestCase {
    func testCompactDiscoveryAndProfileDoNotDiscloseValues() async throws {
        var hidden = Column(id: "C2", name: "Secret", kind: .numeric, values: [.number(99)])
        hidden.isHidden = true
        let columns = [Column(id: "C1", name: "X", kind: .numeric, values: [.number(-1), .missing, .number(5)]),
                       hidden, Column(id: "C3", name: "Y", kind: .text, values: [.text("Private value")])]
        let sheet = Worksheet(id: 1, name: "Data", rowCount: 4, columns: columns)
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        let id = UUID()
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: false) {
            (id, project)
        } publish: { _, _ in XCTFail("Read only") }
        var args: [String: Any] = ["projectId": id.uuidString, "sheetId": 1]
        args["columnLimit"] = 1
        let first = await access.call(try call("describe_project", args))
        let page = try XCTUnwrap((try object(first.body)["sheets"] as? [[String: Any]])?.first)
        XCTAssertEqual(page["nextOffset"] as? Int, 1)
        XCTAssertEqual((page["columns"] as? [[String: Any]])?.count, 1)
        args["columnOffset"] = 1
        let last = await access.call(try call("describe_project", args))
        let final = try XCTUnwrap((try object(last.body)["sheets"] as? [[String: Any]])?.first)
        XCTAssertEqual((final["columns"] as? [[String: Any]])?.first?["id"] as? String, "C3")
        XCTAssertTrue(final["nextOffset"] is NSNull)
        args["columnOffset"] = Int.max
        let bad = await access.call(try call("describe_project", args))
        XCTAssertTrue(bad.isError)
        args = ["projectId": id.uuidString, "sheetId": 1, "columns": ["C1", "C3"]]
        let reply = await access.call(try call("profile_columns", args))
        let profiles = try XCTUnwrap(try object(reply.body)["columns"] as? [[String: Any]])
        XCTAssertEqual(profiles[0]["missing"] as? Int, 2)
        XCTAssertEqual(profiles[0]["min"] as? Int, -1)
        XCTAssertEqual(profiles[0]["max"] as? Int, 5)
        XCTAssertEqual(profiles[1]["missing"] as? Int, 3)
        XCTAssertNil(profiles[1]["min"])
        XCTAssertFalse(String(decoding: reply.body, as: UTF8.self).contains("Private"))
        XCTAssertLessThan(reply.body.count, 1024)
        for ids in [[], ["C2"], ["C1", "C1"], ["C1", "C2"]] {
            args["columns"] = ids
            let rejected = await access.call(try call("profile_columns", args))
            XCTAssertTrue(rejected.isError)
        }
        access.revoke()
        args["columns"] = ["C1"]
        let denied = await access.call(try call("profile_columns", args))
        XCTAssertTrue(denied.isError)
    }

    func testProfileLengthsMatchColumnsWithStoredAndUnstoredBlanks() async throws {
        let id = UUID()
        let empty = Array(repeating: Cell.missing, count: 8)
        let columns = [
            Column(id: "C1", name: "Blank", kind: .numeric, values: empty),
            Column(id: "C2", name: "Recorded", kind: .numeric, values: empty, storedRowCount: 6),
            Column(id: "C3", name: "Empty text", kind: .text, values: [.text("")] + empty.dropLast()),
            Column(id: "C4", name: "Time", kind: .dateSerial, values: empty.dropLast() + [.number(0.5)],
                   storedRowCount: 3, dateDisplay: .elapsedHours)
        ]
        let sheet = Worksheet(id: 1, name: "Sparse", rowCount: 8, columns: columns)
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: false) {
            (id, project)
        } publish: { _, _ in XCTFail("Read only") }
        let reply = await access.call(try call("profile_columns", [
            "projectId": id.uuidString, "sheetId": 1, "columns": columns.map(\.id)
        ]))
        let profiles = try XCTUnwrap(try object(reply.body)["columns"] as? [[String: Any]])
        XCTAssertEqual(profiles.compactMap { $0["dataRowCount"] as? Int }, columns.map(\.dataRowCount))
        XCTAssertEqual(profiles.compactMap { $0["missing"] as? Int }, [8, 8, 7, 7])
        XCTAssertTrue(profiles.allSatisfy { $0["min"] == nil && $0["max"] == nil })
    }

    func testCheckDistinguishesShortColumnsFromExplicitMissingValues() async throws {
        let id = UUID()
        let x: [Cell] = [.number(1), .number(2), .missing]
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 3, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [4,5,6].map(Cell.number)),
            Column(id: "C2", name: "Short", kind: .numeric, values: x),
            Column(id: "C3", name: "Explicit", kind: .numeric, values: x, storedRowCount: 3),
            Column(id: "C4", name: "Operator", kind: .text, values: [.text("A"), .text("A"), .text("B")])
        ])
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: false, canRunGage: true, canGraph: true) {
            (id, project)
        } publish: { _, _ in XCTFail("No changes during validation or preview") }
        var args: [String: Any] = ["projectId": id.uuidString, "sheetId": 1, "columns": ["C1", "C2", "C3"]]
        let profile = await access.call(try call("profile_columns", args))
        let body = try object(profile.body)
        let columns = try XCTUnwrap(body["columns"] as? [[String: Any]])
        XCTAssertEqual(columns.compactMap { $0["missing"] as? Int }, [0, 1, 1])
        XCTAssertEqual(columns.compactMap { $0["dataRowCount"] as? Int }, [3, 2, 3])
        args.removeValue(forKey: "columns")
        args["expectedRevision"] = body["revision"]
        args["column"] = "C1"
        args["mode"] = "check"
        for (index, test) in [
            (["xColumn": "C2"], false),
            (["xColumn": "C3"], true),
            (["partColumn": "C3", "operatorColumn": "C4", "trialColumn": "C2"], false),
            (["partColumn": "C1", "operatorColumn": "C4"], false),
            (["partColumn": "C3", "operatorColumn": "C4"], true)
        ].enumerated() {
            var input = args.merging(test.0) { _, rhs in rhs }
            input["method"] = test.0["xColumn"] != nil ? "scatterplot" : "gage_run_chart"
            input["requestId"] = "check-\(index)"
            let result = await access.call(try call("run_analysis", input))
            if test.1 {
                XCTAssertEqual(try object(result.body)["parametersValid"] as? Bool, true)
            } else {
                XCTAssertEqual(try object(result.body)["code"] as? String, "invalid_arguments")
            }
        }
        let preview = await access.call(try call("run_analysis", args.merging([
            "method": "scatterplot", "mode": "preview", "xColumn": "C3", "requestId": "pairs"
        ]) { _, rhs in rhs }))
        XCTAssertEqual(try object(preview.body)["count"] as? Int, 2)
    }

    func testDiscoveryBudgetAndSummaryReplay() async throws {
        let columns = (1...100).map {
            Column(id: "C\($0)", name: "Measurement \($0)", kind: .numeric,
                   values: (1...100).map { Cell.number(Double($0)) })
        }
        let sheet = Worksheet(id: 1, name: "Sheet", rowCount: 100, columns: columns)
        var project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        let id = UUID()
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: true) {
            (id, project)
        } publish: { run, _ in project.runs.append(run) }
        let scope: [String: Any] = ["projectId": id.uuidString, "sheetId": 1]
        let all = await access.call(try call("describe_project", scope))
        let page = await access.call(try call("describe_project", scope.merging(["columnLimit": 10]) { _, b in b }))
        XCTAssertLessThan(page.body.count, 2048)
        XCTAssertLessThan(page.body.count * 4, all.body.count)
        let args = scope.merging(["columns": ["C1", "C2"]]) { _, b in b }
        let profile = await access.call(try call("profile_columns", args))
        let rows = await access.call(try call("read_range", args.merging(["startRow": 1, "rowCount": 100]) { _, b in b }))
        XCTAssertFalse(rows.isError)
        XCTAssertFalse(profile.isError)
        XCTAssertLessThan(profile.body.count * 3, rows.body.count)
        var analysis = scope
        analysis["method"] = "one_sample_t"
        analysis["column"] = "C1"
        analysis["nullMean"] = 50
        analysis["expectedRevision"] = try XCTUnwrap(try object(profile.body)["revision"])
        analysis["requestId"] = "trial"
        analysis["mode"] = NSNull()
        let malformed = await access.call(try call("run_analysis", analysis))
        XCTAssertTrue(malformed.isError)
        XCTAssertTrue(project.runs.isEmpty)
        analysis["mode"] = "check"
        let check = await access.call(try call("run_analysis", analysis))
        XCTAssertEqual(try object(check.body)["parametersValid"] as? Bool, true)
        XCTAssertTrue(project.runs.isEmpty)
        analysis["column"] = "C999"
        let invalid = await access.call(try call("run_analysis", analysis))
        XCTAssertTrue(invalid.isError)
        analysis["column"] = "C1"
        analysis["mode"] = "summary"
        let key = String(repeating: "é", count: 50)
        analysis["requestId"] = key
        let request = try call("run_analysis", analysis)
        let brief = await access.call(request)
        let result = try object(brief.body)
        XCTAssertNil(result["tables"])
        XCTAssertNotNil(result["warnings"])
        XCTAssertEqual(result["mean"] as? Double, 50.5)
        let replay = await access.call(request)
        XCTAssertEqual(brief, replay)
        // The same 50 characters in decomposed form occupy 150 UTF-8 bytes.
        analysis["requestId"] = key.decomposedStringWithCanonicalMapping
        let oversized = await access.call(try call("run_analysis", analysis))
        XCTAssertEqual(try object(oversized.body)["code"] as? String, "invalid_arguments")
        XCTAssertEqual(project.runs.count, 1)
        let full = await access.call(try call("get_result", [
            "projectId": id.uuidString, "resultId": try XCTUnwrap(result["resultId"])
        ]))
        XCTAssertNotNil(try object(full.body)["tables"])
        XCTAssertLessThan(brief.body.count, full.body.count)
        print("JSON bytes schema", all.body.count, page.body.count, "rows/profile", rows.body.count,
              profile.body.count, "report/summary", full.body.count, brief.body.count)
    }

    func testExplorationUsesGrantedCommandsAndVisiblePairs() async throws {
        let id = UUID()
        var hidden = Column(id: "C3", name: "hidden", kind: .numeric, values: [.number(99)])
        hidden.isHidden = true
        let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: [1,2,3,4,5,6,7,8,9,10].map(Cell.number)),
                       Column(id: "C2", name: "X", kind: .numeric, values: [.missing] + (2...10).map { Cell.number(Double($0 * 2)) }),
                       hidden]
        let sheet = Worksheet(id: 1, name: "Data", rowCount: 10, columns: columns)
        var project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        func grant(_ stats: Bool, _ graphs: Bool) -> MCPProjectAccess {
            MCPProjectAccess(projectID: id, sheetID: 1, canRun: false, canDescribe: stats, canGraph: graphs) {
                (id, project)
            } publish: { run, records in
                project.runs.append(run)
                project.sessionHistory += records
            }
        }
        let stats = grant(true, false)
        let graphs = grant(false, true)
        let scope: [String: Any] = ["projectId": id.uuidString, "sheetId": 1]
        for (access, expected) in [(stats, ["describe"]), (graphs, ["histogram", "boxplot", "scatterplot"])] {
            let catalog = await access.call(try call("list_analyses", scope))
            let methods = try XCTUnwrap(try object(catalog.body)["analyses"] as? [[String: Any]])
            XCTAssertEqual(methods.compactMap { $0["id"] as? String }, expected)
        }
        let lookup = scope.merging(["method": "boxplot"]) { _, b in b }
        let one = await graphs.call(try call("list_analyses", lookup))
        let found = try XCTUnwrap(try object(one.body)["analyses"] as? [[String: Any]])
        XCTAssertEqual(found.compactMap { $0["id"] as? String }, ["boxplot"])
        let none = await stats.call(try call("list_analyses", lookup))
        XCTAssertEqual((try object(none.body)["analyses"] as? [Any])?.count, 0)
        for (method, command) in [("describe", "DESCRIBE C1."), ("histogram", "HIST C1."),
                                  ("boxplot", "BOXPLOT C1."), ("scatterplot", "PLOT C1*C2.")] {
            let access = method == "describe" ? stats : graphs
            let other = method == "describe" ? graphs : stats
            let snapshot = await access.call(try call("describe_project", scope))
            var args = scope
            args["expectedRevision"] = try object(snapshot.body)["revision"]
            args["column"] = "C1"
            args["requestId"] = method
            args["method"] = method
            args["mode"] = "summary"
            args["xColumn"] = "C3"
            let invalid = await access.call(try call("run_analysis", args))
            XCTAssertTrue(invalid.isError)
            args["xColumn"] = method == "scatterplot" ? "C2" : nil
            args["mode"] = "preview"
            let before = project
            let attempt = try call("run_analysis", args)
            let forbidden = await other.call(attempt)
            XCTAssertEqual(try object(forbidden.body)["code"] as? String, "access_denied")
            let preview = await access.call(attempt)
            let projected = try object(preview.body)
            XCTAssertEqual(projected["preview"] as? Bool, true)
            XCTAssertNil(projected["resultId"])
            XCTAssertEqual(projected["revision"] as? String, args["expectedRevision"] as? String)
            XCTAssertTrue(project == before)
            args["mode"] = "summary"
            let request = try call("run_analysis", args)
            let denied = await other.call(request)
            XCTAssertEqual(try object(denied.body)["code"] as? String, "access_denied")
            let reply = await access.call(request)
            XCTAssertFalse(reply.isError, String(decoding: reply.body, as: UTF8.self))
            let result = try object(reply.body)
            let report = try XCTUnwrap(project.runs.last)
            let direct = try XCTUnwrap(SessionCommands.execute(command, workbook: project.workbook, sheetID: 1).reports.first)
            XCTAssertEqual(report.minitabTables, direct.minitabTables)
            XCTAssertEqual(report.histogram, direct.histogram)
            if method == "scatterplot" {
                let full = await access.call(try call("get_result", [
                    "projectId": id.uuidString, "resultId": try XCTUnwrap(result["resultId"])
                ]))
                XCTAssertEqual((try object(full.body)["tables"] as? [Any])?.count, 0)
                XCTAssertEqual(result["xColumn"] as? String, "C2")
                XCTAssertEqual(MarginalPlot(tables: report.minitabTables ?? [])?.points.first?.x, 4)
            }
            XCTAssertEqual(report.minitabGraphs?.first?.boxplots, direct.minitabGraphs?.first?.boxplots)
            XCTAssertEqual(projected["count"] as? Int, result["count"] as? Int)
            XCTAssertEqual(projected["mean"] as? Double, result["mean"] as? Double)
            XCTAssertEqual(result["count"] as? Int, method == "scatterplot" ? 9 : 10)
            if method == "describe" { XCTAssertEqual(result["mean"] as? Double, 5.5) }
            if method == "boxplot" { XCTAssertEqual(result["median"] as? Double, 5.5) }
            let replay = await access.call(request)
            XCTAssertEqual(reply, replay)
        }
        XCTAssertEqual(project.runs.count, 4)
        XCTAssertEqual(project.sessionHistory.count, 4)
    }

    func testOneSamplePreviewDistinguishesAdjacentNullsWithoutPublishing() async throws {
        let values = [Cell.number(-1), .missing, .number(0), .number(1)]
        let column = Column(id: "C1", name: "Reading", kind: .numeric, values: values)
        let sheet = Worksheet(id: 1, name: "T", rowCount: 4, columns: [column])
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        let id = UUID()
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: true, canDescribe: true) {
            (id, project)
        } publish: { _, _ in XCTFail("Preview must not publish") }
        var args: [String: Any] = ["projectId": id.uuidString, "sheetId": 1]
        let snapshot = await access.call(try call("describe_project", args))
        args["expectedRevision"] = try object(snapshot.body)["revision"]
        args["mode"] = "preview"
        args["method"] = "one_sample_t"
        args["column"] = "C1"
        let bound = 2.484137711750331
        for (i, mu) in [bound.nextDown, bound].enumerated() {
            args["requestId"] = "boundary-\(i)"
            args["nullMean"] = -mu
            let reply = await access.call(try call("run_analysis", args))
            XCTAssertFalse(reply.isError)
            // NSDecimalNumber.doubleValue can collapse the previous binary64
            // neighbour onto 0.05. Check the actual numeric tokens on the wire.
            struct Preview: Decodable { let pValue, lower: Double }
            let result = try JSONDecoder().decode(Preview.self, from: reply.body)
            XCTAssertEqual(result.pValue < 0.05, i == 1)
            if i == 1 { XCTAssertEqual(result.pValue, (0.05).nextDown) }
            XCTAssertEqual(result.lower, -bound)
        }
    }

    func testShiftedDataRetainsVariationAndSignificanceInPreview() async throws {
        let shift = Double(1 << 40)
        let values = (0..<16).map { Cell.number($0 < 9 ? shift : shift.nextUp) }
        let column = Column(id: "C1", name: "Reading", kind: .numeric, values: values)
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: 16, columns: [column])
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]))
        let id = UUID()
        let access = MCPProjectAccess(projectID: id, sheetID: 1, canRun: true, canDescribe: true) {
            (id, project)
        } publish: { _, _ in XCTFail("Preview must not publish") }
        var args: [String: Any] = ["projectId": id.uuidString, "sheetId": 1]
        let snapshot = await access.call(try call("describe_project", args))
        args["expectedRevision"] = try object(snapshot.body)["revision"]
        args["mode"] = "preview"
        args["column"] = "C1"
        args["requestId"] = "summary"
        args["method"] = "describe"
        let summary = await access.call(try call("run_analysis", args))
        XCTAssertEqual(try XCTUnwrap(object(summary.body)["stdev"] as? Double), 0.00012508484821728026, accuracy: 1e-18)
        args["requestId"] = "test"
        args["method"] = "one_sample_t"
        args["nullMean"] = shift
        let test = await access.call(try call("run_analysis", args))
        XCTAssertEqual(try XCTUnwrap(object(test.body)["pValue"] as? Double), 0.003832702287830592, accuracy: 1e-14)
    }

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
