import XCTest
@testable import SigmaCore

final class GeneralFactorialDesignTests: XCTestCase {
    func testPublishedMixedLevelsWithReplicatesAndStorage() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Design")
        let previousRevision = try XCTUnwrap(book.sheets.first).dataRevision
        let result = try SessionCommands.execute("""
            FDESIGN 4 3 2;
              REPS 2;
              RBLOCK;
              LEVELS 10 20 30 40 "Basic" "Pro" "Trial" 0 1;
              DESIGN;
                NAMES "Time" "Product" "Setting";
              BRIEF 3.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let sheet = result.worksheet
        XCTAssertNotEqual(sheet.dataRevision, previousRevision, "Creating a design changes worksheet data")
        XCTAssertEqual(try XCTUnwrap(result.reports.first).worksheetRevision, sheet.dataRevision)
        XCTAssertEqual(sheet.id, id)
        XCTAssertEqual(sheet.rowCount, 48)
        XCTAssertEqual(sheet.columns.map(\.name), ["StdOrder", "RunOrder", "PtType", "Blocks", "Time", "Product", "Setting"])
        guard sheet.columns.count == 7 else { return }
        XCTAssertEqual(sheet.columns[2].values, Array(repeating: .number(1), count: 48))
        XCTAssertEqual(sheet.columns[3].values, Array(repeating: .number(1), count: 24) + Array(repeating: .number(2), count: 24))
        let cells = (0..<sheet.rowCount).map { row in sheet.columns.suffix(3).map { $0.values[row] } }
        XCTAssertEqual(Set(cells.prefix(24)).count, 24)
        XCTAssertEqual(Array(cells.prefix(24)), Array(cells.suffix(24)))
        XCTAssertEqual(cells.first, [.number(10), .text("Basic"), .number(0)])
        XCTAssertEqual(cells[1], [.number(10), .text("Basic"), .number(1)])
        XCTAssertEqual(cells[2], [.number(10), .text("Pro"), .number(0)])
        XCTAssertEqual(cells[6], [.number(20), .text("Basic"), .number(0)])
        XCTAssertEqual(sheet.columns[5].levelOrder, ["Basic", "Pro", "Trial"].map(Cell.text))
        XCTAssertEqual(sheet.factorialLayout?.isGeneralFull, true)
        XCTAssertEqual(sheet.factorialLayout?.levels["C5"], [10, 20, 30, 40].map(Cell.number))
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testSeededBlockOrderAndNumericLevelsFromWorksheet() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let source = try book.addSheet(name: "Levels", columns: [
            Column(id: "C1", name: "Settings", kind: .numeric, values: [10, 20, 30, 5, 7].map(Cell.number))
        ])
        let command = """
            FDESIGN 3 2;
              REPS 3;
              RBLOCK;
              LEVELS C1;
              RANDOMIZE -2;
              BRIEF 3.
            """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: source)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let report = try XCTUnwrap(result.reports.first?.generalFactorialDesign)
        let cols = try XCTUnwrap(report.matrix)
        let order = [14, 13, 15, 17, 16, 18, 6, 4, 3, 2, 1, 5, 7, 12, 11, 8, 9, 10]
        XCTAssertEqual(cols[0].values, order.map { .number(Double($0)) })
        XCTAssertEqual(cols[3].values, order.map { .number(Double(($0 - 1) / 6 + 1)) })
        XCTAssertEqual(cols[4].values, order.map { .number(Double([10, 20, 30][(($0 - 1) % 6) / 2])) })
        let saved = try SessionCommands.execute(
            command.replacingOccurrences(of: "BRIEF 3.", with: "DESIGN;\n  BRIEF 0."),
            workbook: book, sheetID: source
        )
        XCTAssertNil(saved.issue)
        XCTAssertEqual(saved.workbook.sheets.count, 2)
        XCTAssertEqual(saved.workbook.sheets.first, book.sheets.first)
        XCTAssertEqual(saved.worksheet.columns, cols)
        XCTAssertTrue(saved.reports.isEmpty)
    }
}
