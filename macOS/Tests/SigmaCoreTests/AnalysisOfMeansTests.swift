import XCTest
@testable import SigmaCore

final class AnalysisOfMeansTests: XCTestCase {
    func testNormalDecisionLimitsForBalancedAndUnequalGroups() throws {
        let y = [4,18,8,10,23,15,21,13,16,27,23,14,6,4,13,7,2,6,8,12,20,15,8,17]
        var book = Workbook(name: "RoadConditions", sheets: [])
        let id = try book.addSheet(name: "RoadConditions", columns: [
            Column(id: "C1", name: "Experience", kind: .text, values: y.indices.map { .text($0 < 12 ? "Beginner" : "Advanced") }),
            Column(id: "C2", name: "RoadType", kind: .text, values: y.indices.map { .text(["Paved", "Gravel", "Dirt"][($0 / 4) % 3]) }),
            Column(id: "C3", name: "Correction Time", kind: .numeric, values: y.map { .number(Double($0)) })
        ])
        let result = try SessionCommands.execute("ANOM C3;\nNORMAL C1 C2.", workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables.count, 3)
        for (table, bounds) in zip(tables, [[-3.82707207362, 3.82707207362], [10.75580898771, 15.07752434562], [9.19633549929, 16.63699783405]]) {
            XCTAssertTrue(AnalysisOfMeans.isPlotTable(table))
            XCTAssertEqual(try XCTUnwrap(table.rows.first?[3].number), bounds[0], accuracy: 1e-8)
            XCTAssertEqual(try XCTUnwrap(table.rows.first?[4].number), bounds[1], accuracy: 1e-8)
        }
        book.sheets[0].columns[2].values[0] = .missing
        let unequal = try SessionCommands.execute("ANOM C3;\nNORMAL C2.", workbook: book, sheetID: id)
        XCTAssertNil(unequal.issue)
        let rows = try XCTUnwrap(unequal.reports.first?.minitabTables?.first?.rows)
        XCTAssertEqual(rows.count, 3)
        XCTAssertGreaterThan(try XCTUnwrap(rows[2][4].number), try XCTUnwrap(rows[0][4].number))
        let invalid = try SessionCommands.execute("ANOM C3;\nNORMAL C1 C2.", workbook: book, sheetID: id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    func testPublishedCountExamplesAndMPX() throws {
        var book = Workbook(name: "ANOM", sheets: [])
        let weld = [3, 6, 8, 14, 6, 1, 8, 1, 8, 10, 1]
        let packing = [5, 7, 6, 5, 5, 3, 4, 4, 5, 3, 0, 7, 5, 13, 5, 4, 6, 7, 7, 5]
        let id = try book.addSheet(name: "Примеры", columns: [
            Column(id: "C1", name: "WeldRejects", kind: .numeric, values: weld.map { .number(Double($0)) } + Array(repeating: .missing, count: packing.count - weld.count)),
            Column(id: "C2", name: "Overfilled", kind: .numeric, values: packing.map { .number(Double($0)) })
        ])
        let result = try SessionCommands.execute("ANOM C1;\nBINOMIAL 80.\nANOM C2;\nPOISSON;\nALPHA 5.", workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports)).write(to: file)
        let saved = try WorkbookReading.openProject(file)
        for (i, run) in saved.runs.enumerated() {
            let table = try XCTUnwrap(run.minitabTables?.first)
            XCTAssertTrue(AnalysisOfMeans.isPlotTable(table))
            XCTAssertEqual(table.rows[0][2].number!, [0.075, 5.3][i], accuracy: 1e-12)
            XCTAssertEqual(table.rows[0][3].number, 0)
            XCTAssertEqual(table.rows[0][4].number!, [0.154672943977105, 12.084017104737][i], accuracy: 1e-10)
            XCTAssertEqual(table.rows.filter { $0[5].number == 1 }.map { $0[0].number! }, [[4], [11, 14]][i])
        }
        XCTAssertEqual(saved.runs.count, 2)
        let invalid = try SessionCommands.execute("ANOM C1;\nBINOMIAL 3.", workbook: book, sheetID: id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }
}
