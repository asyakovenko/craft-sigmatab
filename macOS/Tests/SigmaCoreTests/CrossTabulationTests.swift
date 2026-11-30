import XCTest
@testable import SigmaCore

final class CrossTabulationTests: XCTestCase {
    func testVoteChiSquareFromSummarizedCountsSurvivesMPX() throws {
        let sheet = Worksheet(id: 1, name: "Vote", rowCount: 2, columns: [
            Column(id: "C1", name: "Group", kind: .text, values: [.text("Males"), .text("Females")]),
            Column(id: "C2", name: "Democrat", kind: .numeric, values: [.number(56), .number(44)]),
            Column(id: "C3", name: "Republican", kind: .numeric, values: [.number(36), .number(54)]),
            Column(id: "C4", name: "Other", kind: .numeric, values: [.number(18), .number(12)])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            XTABS;
              UNSTACKED C2-C4;
              RLEVELS C1;
              COUNTS;
              EXPECTED;
              XRESIDUALS;
              CHISQUARE.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables.count, 4)
        XCTAssertEqual(tables[0].rows[0], [.text("Males"), .number(56), .number(36), .number(18), .number(110)])
        XCTAssertEqual(tables[1].rows[0], [.text("Males"), .number(50), .number(45), .number(15)])
        XCTAssertEqual(tables[2].rows[0], [.text("Males"), .number(0.72), .number(1.8), .number(0.6)])
        XCTAssertEqual(try XCTUnwrap(tables[3].rows[0][1].number), 6.24, accuracy: 1e-12)
        XCTAssertEqual(tables[3].rows[0][2], .number(2))
        XCTAssertEqual(try XCTUnwrap(tables[3].rows[0][3].number), exp(-3.12), accuracy: 1e-12)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report])).write(to: file)
        let saved = try WorkbookReading.openProject(file)
        XCTAssertEqual(saved.runs.first?.minitabTables, tables)
        XCTAssertEqual(saved.runs.first?.inputs, report.inputs)
        XCTAssertEqual(saved.runs.first?.worksheetID, saved.workbook.sheets.first?.id)
        XCTAssertEqual(saved.runs.first?.minitabSourceColumns, ["C2", "C3", "C4", "C1"])
    }

    func testWeightedCategoriesOmitMissingAndSuppressPForSmallExpectations() throws {
        let rows: [Cell] = [.text("B"), .text("B"), .text("A"), .text("A"), .missing, .text("C")]
        let columns: [Cell] = [.text("X"), .text("Y"), .text("X"), .text("Y"), .text("Z"), .text("Y")]
        var rowColumn = Column(id: "C1", name: "Rows", kind: .text, values: rows)
        rowColumn.levelOrder = [.text("B"), .text("A")]
        let sheet = Worksheet(id: 1, name: "Counts", rowCount: 6, columns: [
            rowColumn,
            Column(id: "C2", name: "Columns", kind: .text, values: columns),
            Column(id: "C3", name: "Frequency", kind: .numeric, values: [1, 1, 1, 20, 100, 0].map(Cell.number))
        ])
        let outcome = try SessionCommands.execute("""
            XTABS C1 C2;
              FREQUENCIES C3;
              LAYOUT 1,1;
              COUNTS;
              ROWPERCENTS;
              CHISQUARE.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let tables = try XCTUnwrap(outcome.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows, [
            [.text("B"), .number(1), .number(1), .number(2)],
            [.text("A"), .number(1), .number(20), .number(21)],
            [.text("Всего"), .number(2), .number(21), .number(23)]
        ])
        XCTAssertEqual(tables[1].rows[0], [.text("B"), .number(50), .number(50), .number(100)])
        XCTAssertEqual(tables[2].rows.map { $0[3] }, [.missing, .missing])
        XCTAssertEqual(tables[3].rows.last, [.text("Меньше 1"), .number(1)])
    }
}
